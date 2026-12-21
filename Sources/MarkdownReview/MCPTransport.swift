import Foundation
import Network

/// One HTTP request per connection. The listener and connection state stay on a serial queue.
final class MCPTransport: Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "dev.markdownreview.mcp")
    private let state = Connections()
    private let authority: String
    private let rpc: @MainActor @Sendable (Data) -> MCPHTTPResponse

    init(port: UInt16, token: String, rpc: @escaping @MainActor @Sendable (Data) -> MCPHTTPResponse) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        listener = try NWListener(using: parameters)
        authority = "127.0.0.1:\(port)"
        state.credentials = "Bearer \(token)"
        self.rpc = rpc
    }

    func start(onState: @escaping @Sendable (Bool) -> Void) {
        listener.stateUpdateHandler = { [weak self] status in
            switch status {
            case .ready: onState(true)
            case .failed, .waiting:
                onState(false)
                self?.stop()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self, !state.stopped, state.active.count < 32 else { connection.cancel(); return }
            let id = ObjectIdentifier(connection)
            state.active[id] = connection
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + .seconds(15)) { [weak self, weak connection] in
                guard let connection, self?.state.active[id] != nil else { return }
                self?.close(connection)
            }
            receive(connection, bytes: Data())
        }
        listener.start(queue: queue)
    }

    func replaceToken(_ token: String) {
        queue.sync { state.credentials = "Bearer \(token)" }
    }

    func stop() {
        queue.async { [self] in
            state.stopped = true
            listener.cancel()
            state.active.values.forEach { $0.cancel() }
            state.active.removeAll()
        }
    }

    private func close(_ connection: NWConnection) {
        state.active.removeValue(forKey: ObjectIdentifier(connection))
        connection.cancel()
    }

    private func receive(_ connection: NWConnection, bytes: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32_768) { [self] chunk, _, complete, error in
            guard error == nil, !state.stopped else { close(connection); return }
            var buffer = bytes
            if let chunk { buffer.append(chunk) }
            switch parse(buffer) {
            case .more:
                if complete { send(connection, .init("400 Bad Request")) }
                else { receive(connection, bytes: buffer) }
            case .reject(let status): send(connection, .init(status))
            case .body(let body):
                Task { @MainActor [self] in
                    let response = rpc(body)
                    queue.async { [self] in
                        guard state.active[ObjectIdentifier(connection)] != nil else { return }
                        send(connection, response)
                    }
                }
            }
        }
    }

    private enum ParseResult {
        case more, reject(String), body(Data)
    }

    private func parse(_ data: Data) -> ParseResult {
        let maxHeader = 16_384
        guard let separator = data.range(of: Data("\r\n\r\n".utf8)) else {
            return data.count > maxHeader ? .reject("431 Request Header Fields Too Large") : .more
        }
        guard separator.lowerBound <= maxHeader,
              let header = String(data: data[..<separator.lowerBound], encoding: .ascii) else {
            return .reject("400 Bad Request")
        }
        let lines = header.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard first.count == 3, first[2] == "HTTP/1.1" else { return .reject("400 Bad Request") }
        guard first[1] == "/mcp" else { return .reject("404 Not Found") }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return .reject("400 Bad Request") }
            let name = line[..<colon].lowercased()
            guard !name.isEmpty, name.utf8.allSatisfy({
                (97...122).contains($0) || (48...57).contains($0) || $0 == 45
            }), headers[name] == nil else { return .reject("400 Bad Request") }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["host"] == authority,
              headers["origin"].map({ $0 == "http://\(authority)" }) ?? true else {
            return .reject("403 Forbidden")
        }
        guard headers["authorization"] == state.credentials else { return .reject("401 Unauthorized") }
        guard first[0] == "POST" else { return .reject("405 Method Not Allowed") }
        guard headers["transfer-encoding"] == nil, headers["expect"] == nil,
              let length = headers["content-length"], length.utf8.allSatisfy({ (48...57).contains($0) }),
              let size = Int(length), size > 0 else { return .reject("400 Bad Request") }
        guard headers["content-type"]?.split(separator: ";").first?.lowercased() == "application/json" else {
            return .reject("415 Unsupported Media Type")
        }
        if let version = headers["mcp-protocol-version"], !MCPProtocol.supportedVersions.contains(version) {
            return .reject("400 Bad Request")
        }
        guard size <= 4_194_304 else { return .reject("413 Payload Too Large") }
        let start = separator.upperBound
        guard data.count - start >= size else { return .more }
        guard data.count - start == size else { return .reject("400 Bad Request") }
        return .body(Data(data[start...]))
    }

    private func send(_ connection: NWConnection, _ response: MCPHTTPResponse) {
        let body = response.body
        let extra = response.status.hasPrefix("405") ? "Allow: POST\r\n" : ""
        let head = "HTTP/1.1 \(response.status)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\n\(extra)Connection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { [self] _ in close(connection) })
    }

    private final class Connections: @unchecked Sendable {
        var active: [ObjectIdentifier: NWConnection] = [:]
        var stopped = false
        var credentials = ""
    }
}

struct MCPHTTPResponse: Sendable {
    let status: String
    let body: Data

    init(_ status: String, body: Data = Data()) {
        self.status = status
        self.body = body
    }
}
