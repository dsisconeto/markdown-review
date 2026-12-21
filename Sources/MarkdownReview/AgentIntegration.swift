import AppKit
import Foundation
import Observation
import ReviewCore
import Security

@MainActor @Observable
final class AgentIntegration {
    enum State { case disabled, starting, active, unavailable }

    static let port: UInt16 = 43120
    static let address = "http://127.0.0.1:\(port)/mcp"
    static let configuration = """
    [mcp_servers.markdown_review]
    url = "\(address)"
    bearer_token_env_var = "MARKDOWN_REVIEW_MCP_TOKEN"
    """

    private static let enabledPreference = "agentMCPEnabled"
    private static let retention: Duration = .seconds(86_400)

    private(set) var state = State.disabled
    private(set) var error: String?
    private var token: String?
    private var generation = UUID()
    private var listener: MCPTransport?
    private struct Session {
        var snapshots: [SnapshotIdentity]
        var expires: ContinuousClock.Instant
        var state: Status
        enum Status {
            case pending((ReviewSession.AgentInterruption) -> Void), completed(Data), cancelled, interrupted, expired
        }
    }
    private struct SnapshotIdentity: Encodable {
        let source: DocumentIdentity
        let mode: String
    }
    private var sessions: [UUID: Session] = [:]
    private var requests: [UUID: UUID] = [:]
    private var expiry: Task<Void, Never>?
    var openReview: ((ReviewRequest, @escaping (ReviewResult?) -> Void) throws -> ((ReviewSession.AgentInterruption) -> Void))?

    func restore() {
        if UserDefaults.standard.bool(forKey: Self.enabledPreference) { setEnabled(true) }
    }

    func setEnabled(_ enable: Bool) {
        UserDefaults.standard.set(enable, forKey: Self.enabledPreference)
        error = nil
        if !enable {
            stop()
            state = .disabled
            return
        }
        guard listener == nil else { return }
        do {
            let token = try token ?? LocalMCPCredential.loadOrCreate()
            self.token = token
            let current = UUID()
            generation = current
            let transport = try MCPTransport(port: Self.port, token: token) { [weak self] body in
                guard let self, self.generation == current, self.state == .active else {
                    return .init("503 Service Unavailable")
                }
                return MCPProtocol.handle(body, start: self.startReview, status: self.reviewStatus)
            }
            listener = transport
            state = .starting
            transport.start { [weak self] ready in
                Task { @MainActor in
                    guard let self, self.generation == current else { return }
                    if ready {
                        self.state = .active
                    } else {
                        self.fail("Não foi possível iniciar o MCP na porta \(Self.port). Libere a porta e tente novamente.")
                    }
                }
            }
        } catch {
            fail("Não foi possível acessar a credencial do MCP nas Chaves. Tente novamente.")
        }
    }

    private func fail(_ explanation: String) {
        UserDefaults.standard.set(false, forKey: Self.enabledPreference)
        stop()
        state = .unavailable
        error = explanation
    }

    func stop() {
        generation = UUID()
        listener?.stop()
        listener = nil
        for id in Array(sessions.keys) {
            guard let session = sessions[id], case .pending(let interrupt) = session.state else { continue }
            setStatus(id, .interrupted)
            interrupt(.disconnected)
        }
    }

    func copyCredential() {
        guard state == .active, let token else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(token, forType: .string)
    }

    func rotateCredential() {
        do {
            let token = try LocalMCPCredential.rotate()
            self.token = token
            listener?.replaceToken(token)
            error = nil
        } catch {
            self.error = "Não foi possível renovar a credencial no Chaves."
        }
    }

    private func startReview(_ start: MCPProtocol.Start) throws -> [String: Any] {
        expire()
        if let id = requests[start.requestID] { return response(for: id) }
        guard let openReview else { throw ReviewAppError("Markdown Review is unavailable. Open the app and try again.") }
        let available = sessions.values.filter { if case .expired = $0.state { return false }; return true }
        let active = available.filter { if case .pending = $0.state { return true }; return false }
        guard sessions.count < 4_096, available.count < 128, active.count < 8 else {
            throw ReviewAppError("The app reached its review capacity. Finish an open review or wait for stored results to expire.")
        }
        let request = try start.reviewRequest()
        let id = UUID()
        let interrupt = try openReview(request) { [weak self] review in
            guard let self, let session = sessions[id], case .pending = session.state else { return }
            if let review, let json = try? review.json() {
                setStatus(id, .completed(json))
            } else {
                setStatus(id, .cancelled)
            }
        }
        requests[start.requestID] = id
        let snapshots = request.snapshots.map { SnapshotIdentity(source: $0.identity, mode: "review") }
            + request.readingFiles.map { SnapshotIdentity(source: $0.identity, mode: "reading") }
        sessions[id] = Session(snapshots: snapshots,
                               expires: .now.advanced(by: Self.retention), state: .pending(interrupt))
        scheduleExpiry()
        return response(for: id)
    }

    private func reviewStatus(_ status: MCPProtocol.Status) -> [String: Any] {
        expire()
        return response(for: status.sessionID)
    }

    private func response(for id: UUID) -> [String: Any] {
        var response: [String: Any] = ["session_id": id.uuidString.lowercased()]
        let status: String
        if let session = sessions[id] {
            switch session.state {
            case .pending:
                status = "pending"
                response["poll_after_seconds"] = 5
            case .completed(let bytes):
                status = "completed"
                response["review"] = try? JSONSerialization.jsonObject(with: bytes)
                if let metadata = try? JSONEncoder().encode(session.snapshots) {
                    response["snapshots"] = try? JSONSerialization.jsonObject(with: metadata)
                }
            case .cancelled: status = "cancelled"
            case .interrupted: status = "interrupted"
            case .expired: status = "expired"
            }
        } else {
            status = "ended"
        }
        response["status"] = status
        return response
    }

    private func setStatus(_ id: UUID, _ status: Session.Status) {
        sessions[id]?.state = status
        sessions[id]?.expires = .now.advanced(by: Self.retention)
        scheduleExpiry()
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        let deadlines = sessions.values.compactMap { session -> ContinuousClock.Instant? in
            if case .expired = session.state { return nil }
            return session.expires
        }
        guard let next = deadlines.min() else { expiry = nil; return }
        expiry = Task { [weak self] in
            do {
                try await ContinuousClock().sleep(until: next)
                self?.expire()
                self?.scheduleExpiry()
            } catch { }
        }
    }

    private func expire() {
        let now = ContinuousClock.now
        for id in Array(sessions.keys) {
            guard let session = sessions[id], session.expires <= now else { continue }
            sessions[id]?.state = .expired
            sessions[id]?.snapshots = []
            if case .pending(let interrupt) = session.state { interrupt(.expired) }
        }
    }
}

@MainActor
private enum LocalMCPCredential {
    static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Bundle.main.bundleIdentifier ?? "tech.sisconeto.markdownreview",
        kSecAttrAccount as String: "agent-mcp"
    ]

    static func loadOrCreate() throws -> String {
        var search = query
        search[kSecReturnData as String] = true
        var item: CFTypeRef?
        let result = SecItemCopyMatching(search as CFDictionary, &item)
        if result == errSecItemNotFound { return try rotate() }
        guard result == errSecSuccess, let data = item as? Data,
              let token = String(data: data, encoding: .utf8), !token.isEmpty else {
            throw ReviewAppError("Não foi possível ler a credencial do MCP.")
        }
        return token
    }

    static func rotate() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let count = bytes.count
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else {
            throw ReviewAppError("Não foi possível gerar a credencial do MCP.")
        }
        let token = Data(bytes).base64EncodedString()
        let data = Data(token.utf8)
        let result = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if result == errSecSuccess { return token }
        var item = query
        item[kSecValueData as String] = data
        guard result == errSecItemNotFound, SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
            throw ReviewAppError("Não foi possível gravar a credencial do MCP.")
        }
        return token
    }
}
