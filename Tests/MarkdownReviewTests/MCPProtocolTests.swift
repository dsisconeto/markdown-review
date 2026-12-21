import Foundation
import ReviewCore
import XCTest
@testable import MarkdownReview

final class MCPProtocolTests: XCTestCase {
    func testStartPreservesSnapshotIdentityAndKeepsReadOnlySeparate() throws {
        let requestID = UUID().uuidString
        let payload: [String: Any] = [
            "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": [
                "name": "review_markdown", "arguments": [
                    "request_id": requestID, "documents": [
                        ["identity": "/tmp/opaque.md", "title": "Rascunho", "text": "# Olá 🧪\n![image](https://example.invalid/image.png)",
                         "format": "markdown", "mode": "review"],
                        ["identity": "reference.txt", "title": "Referência", "text": "manual",
                         "format": "text", "mode": "reading"]
                    ]
                ]
            ]
        ]
        let input = try JSONSerialization.data(withJSONObject: payload)
        var opened = false
        let response = MCPProtocol.handle(input) { start in
            opened = true
            let request = try start.reviewRequest()
            let snapshot = try XCTUnwrap(request.snapshots.first)
            let document = try MarkdownDocument(snapshot: snapshot)
            XCTAssertEqual(start.requestID.uuidString, requestID)
            XCTAssertEqual(document.identity.sha256, snapshot.identity.sha256)
            XCTAssertEqual(document.identity.path, "/tmp/opaque.md")
            XCTAssertEqual(document.identity.sha256.count, 64)
            XCTAssertTrue(document.html.contains("Olá 🧪"))
            XCTAssertFalse(document.html.contains("https://example.invalid/image.png"))
            XCTAssertEqual(request.readingFiles.map(\.identity.path), ["reference.txt"])
            XCTAssertTrue(request.relatedFiles.isEmpty)
            return ["status": "pending"]
        } status: { _ in
            XCTFail("Unexpected status lookup")
            return [:]
        }
        XCTAssertTrue(opened)
        XCTAssertEqual(response.status, "200 OK")
        let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: response.body) as? [String: Any])
        let result = try XCTUnwrap(envelope["result"] as? [String: Any])
        let structured = try XCTUnwrap(result["structuredContent"] as? [String: Any])
        XCTAssertEqual(structured["status"] as? String, "pending")
    }

    func testStatusIsSeparateFromOpen() throws {
        let uuid = UUID()
        let input = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": "check", "method": "tools/call", "params": [
                "name": "review_status", "arguments": ["session_id": uuid.uuidString]
            ]
        ])
        let response = MCPProtocol.handle(input) { _ in
            XCTFail("Status lookup must never open a session")
            return [:]
        } status: { status in
            XCTAssertEqual(status.sessionID, uuid)
            return ["status": "cancelled", "session_id": uuid.uuidString]
        }
        let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: response.body) as? [String: Any])
        XCTAssertEqual(envelope["id"] as? String, "check")
        let result = try XCTUnwrap(envelope["result"] as? [String: Any])
        let structured = try XCTUnwrap(result["structuredContent"] as? [String: Any])
        XCTAssertEqual(structured["status"] as? String, "cancelled")
        XCTAssertNil(structured["review"])
    }

    func testRejectsDuplicateIdentities() throws {
        let document = ["identity": "same.md", "title": "Fictício", "text": "Text",
                        "format": "markdown", "mode": "review"]
        let input = try JSONSerialization.data(withJSONObject: [
            "request_id": UUID().uuidString, "documents": [document, document]
        ])
        let start = try JSONDecoder().decode(MCPProtocol.Start.self, from: input)
        XCTAssertThrowsError(try start.reviewRequest())
    }
}
