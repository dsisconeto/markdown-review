import CoreFoundation
import Foundation
import ReviewCore

enum MCPProtocol {
    static let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26"]

    struct Start: Decodable {
        let documents: [Document]
        let requestID: UUID

        enum CodingKeys: String, CodingKey {
            case documents
            case requestID = "request_id"
        }

        struct Document: Decodable {
            let identity: String
            let title: String
            let text: String
            let format: ReviewInput.Format
            let mode: ReviewInput.Mode
            let language: String?

            func snapshot() throws -> ReviewSnapshot {
                guard !identity.isEmpty, identity.utf8.count <= 4_096,
                      !identity.utf8.contains(0), !identity.contains(where: \.isNewline),
                      !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      title.utf8.count <= 512, !title.contains(where: \.isNewline),
                      language.map({ format == .code && $0.utf8.count <= 64 }) ?? true,
                      !text.utf8.contains(0) else {
                    throw ReviewAppError("Each snapshot needs a distinct identity, a one-line title, and a valid format.")
                }
                return ReviewSnapshot(agentIdentity: identity, title: title, text: text, format: format,
                                      language: language ?? (format == .code ? ReviewInput.language(for: title) : nil))
            }
        }

        func reviewRequest() throws -> ReviewRequest {
            guard (1...32).contains(documents.count), Set(documents.map(\.identity)).count == documents.count,
                  documents.reduce(0, { $0 + $1.text.utf8.count }) <= 2_097_152 else {
                throw ReviewAppError("Send 1–32 distinct snapshots with a combined text size of at most 2 MiB.")
            }
            var reviews: [ReviewSnapshot] = []
            var reading: [ReviewSnapshot] = []
            for document in documents {
                let snapshot = try document.snapshot()
                switch document.mode {
                case .review: reviews.append(snapshot)
                case .reading: reading.append(snapshot)
                }
            }
            return ReviewRequest(snapshots: reviews, readingFiles: reading)
        }
    }

    struct Status: Decodable {
        let sessionID: UUID
        enum CodingKeys: String, CodingKey { case sessionID = "session_id" }
    }

    static func handle(_ data: Data, start: (Start) throws -> [String: Any],
                       status: (Status) -> [String: Any]) -> MCPHTTPResponse {
        guard let value = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else {
            return error(nil, -32700, "Parse error.")
        }
        guard let request = value as? [String: Any], request["jsonrpc"] as? String == "2.0",
              let method = request["method"] as? String else {
            return error(nil, -32600, "Invalid request.")
        }
        guard let id = request["id"] else { return .init("202 Accepted") }
        guard id is String || ((id as? NSNumber).map { CFGetTypeID($0) != CFBooleanGetTypeID() } ?? false) || id is NSNull else {
            return error(nil, -32600, "Invalid request id.")
        }
        let params = request["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            guard let proposed = params["protocolVersion"] as? String else {
                return error(id, -32602, "Missing protocolVersion.")
            }
            return reply(id, [
                "protocolVersion": supportedVersions.contains(proposed) ? proposed : supportedVersions[0],
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "markdown-review", "version": "1.0"],
                "instructions": "Keep Markdown Review open. Use review_markdown once, then review_status until terminal. Reuse request_id only to recover the response to the same start call. Keep session_id across reconnection."
            ])
        case "ping":
            return reply(id, [:])
        case "tools/list":
            return reply(id, ["tools": tools])
        case "tools/call":
            guard let name = params["name"] as? String, let args = params["arguments"] as? [String: Any],
                  let input = try? JSONSerialization.data(withJSONObject: args) else {
                return error(id, -32602, "Missing tool name or arguments.")
            }
            do {
                let decoder = JSONDecoder()
                let result: [String: Any]
                switch name {
                case "review_markdown": result = try start(decoder.decode(Start.self, from: input))
                case "review_status": result = try status(decoder.decode(Status.self, from: input))
                default: return error(id, -32602, "Unknown tool.")
                }
                let encoded = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
                return reply(id, ["content": [["type": "text", "text": String(decoding: encoded, as: UTF8.self)]],
                                  "structuredContent": result])
            } catch let error as ReviewAppError {
                return reply(id, ["isError": true, "content": [["type": "text", "text": error.message]]])
            } catch {
                return reply(id, ["isError": true,
                                  "content": [["type": "text", "text": "Invalid arguments. See tools/list."]]])
            }
        default:
            return error(id, -32601, "Method not found.")
        }
    }

    private static func reply(_ id: Any, _ result: [String: Any]) -> MCPHTTPResponse {
        json(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private static func error(_ id: Any?, _ code: Int, _ message: String) -> MCPHTTPResponse {
        json(["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": message]])
    }

    private static func json(_ value: [String: Any]) -> MCPHTTPResponse {
        guard let body = try? JSONSerialization.data(withJSONObject: value) else { return .init("500 Internal Server Error") }
        return .init("200 OK", body: body)
    }

    private static var tools: [[String: Any]] {
        let string = ["type": "string"]
        let uuid = ["type": "string", "format": "uuid"]
        let snapshot: [String: Any] = [
            "type": "object", "required": ["identity", "title", "text", "format", "mode"],
            "additionalProperties": false,
            "properties": [
                "identity": ["type": "string", "description": "Identity of the original, e.g. a workspace-relative path."],
                "title": string, "text": string, "language": string,
                "format": ["type": "string", "enum": ["markdown", "code", "text"]],
                "mode": ["type": "string", "enum": ["review", "reading"]]
            ] as [String: Any]
        ]
        return [
            ["name": "review_markdown", "description": "Open supplied text snapshots and return an opaque session ID immediately. Reuse the same request_id (a client-generated UUID) when retrying the same call after a disconnection.",
             "inputSchema": ["type": "object", "required": ["documents", "request_id"],
                             "additionalProperties": false, "properties": [
                                "documents": ["type": "array", "items": snapshot, "minItems": 1, "maxItems": 32] as [String: Any],
                                "request_id": uuid
                             ] as [String: Any]] as [String: Any]],
            ["name": "review_status", "description": "Check the result by session ID. While pending, wait a few seconds between calls. After a disconnection, reconnect and ask for the same session. Results are kept in the running app for up to 24 hours.",
             "inputSchema": ["type": "object", "required": ["session_id"], "additionalProperties": false,
                             "properties": ["session_id": uuid]] as [String: Any]]
        ]
    }
}
