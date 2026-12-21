import Foundation

public struct LanguageServerSpec: Sendable {
    public let languageID: String
    public let extensions: Set<String>
    public let markers: Set<String>
    public let command: String
    public let arguments: [String]
    public let environment: [String: String]
    public let methods: Set<LanguageFeature>
    public let help: String
    public let libraryRoots: @Sendable ([String: String]) throws -> [URL]

    public init(languageID: String, extensions: Set<String>, markers: Set<String>, command: String,
                arguments: [String] = [], environment: [String: String] = [:],
                methods: Set<LanguageFeature> = Set(LanguageFeature.allCases),
                help: String, libraryRoots: @escaping @Sendable ([String: String]) throws -> [URL] = { _ in [] }) {
        self.languageID = languageID
        self.extensions = extensions
        self.markers = markers
        self.command = command
        self.arguments = arguments
        self.environment = environment
        self.methods = methods
        self.help = help
        self.libraryRoots = libraryRoots
    }
}

public struct LanguageServerRegistry: Sendable {
    public let specs: [LanguageServerSpec]
    public init(specs: [LanguageServerSpec]) { self.specs = specs }

    public func provider(paths: [String]) -> LanguageServerSpec? {
        specs.first { spec in
            paths.contains { path in
                let leaf = (path as NSString).lastPathComponent
                return spec.markers.contains(leaf) || spec.extensions.contains((leaf as NSString).pathExtension)
            }
        }
    }

    public static let standard = Self(specs: [
        LanguageServerSpec(languageID: "go", extensions: ["go"], markers: ["go.mod", "go.work"],
                           command: "gopls", arguments: ["serve"],
                           environment: ["GOTOOLCHAIN": "local", "GOENV": "off", "CGO_ENABLED": "0",
                                         "GIT_TERMINAL_PROMPT": "0", "GOPROXY": "https://proxy.golang.org",
                                         "GOVCS": "*:off", "GOWORK": "auto"],
                           help: "go install golang.org/x/tools/gopls@latest") { environment in
            guard let go = ReviewTool.find("go") else { return [] }
            let data = try ReviewTool.run(go, ["env", "-json", "GOROOT", "GOMODCACHE"],
                                          directory: FileManager.default.temporaryDirectory, environment: environment)
            let values = try JSONDecoder().decode([String: String].self, from: data)
            return ["GOROOT", "GOMODCACHE"].compactMap { values[$0] }
                .filter { $0.hasPrefix("/") && $0 != "/" }
                .map { URL(fileURLWithPath: $0, isDirectory: true) }
        }
    ])
}

public enum LanguageFeature: String, CaseIterable, Sendable {
    case definition, typeDefinition, implementation, references, hover, documentSymbol, workspaceSymbol, callHierarchy

    public var method: String {
        switch self {
        case .workspaceSymbol: "workspace/symbol"
        case .callHierarchy: "textDocument/prepareCallHierarchy"
        default: "textDocument/" + rawValue
        }
    }
}

public struct LanguagePosition: Codable, Hashable, Sendable {
    public let line: Int
    public let character: Int

    public init(line: Int, character: Int) {
        self.line = line
        self.character = character
    }

    public init?(line: Int, utf8Column: Int, in text: String) {
        guard line >= 0, utf8Column >= 0, utf8Column <= text.utf8.count,
              let boundary = String.Index(text.utf8.index(text.utf8.startIndex, offsetBy: utf8Column), within: text.unicodeScalars),
              let index = boundary.samePosition(in: text.utf16) else { return nil }
        self.init(line: line, character: text.utf16.distance(from: text.utf16.startIndex, to: index))
    }

    public func utf8Column(in text: String) -> Int? {
        guard character >= 0, character <= text.utf16.count,
              let boundary = String.Index(text.utf16.index(text.utf16.startIndex, offsetBy: character), within: text.unicodeScalars),
              let index = boundary.samePosition(in: text.utf8) else { return nil }
        return text.utf8.distance(from: text.utf8.startIndex, to: index)
    }
}

public enum LanguageValue: Codable, Sendable, Equatable {
    case null, bool(Bool), int(Int), number(Double), string(String), array([Self]), object([String: Self])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let value = try? c.decode(Bool.self) { self = .bool(value) }
        else if let value = try? c.decode(Int.self) { self = .int(value) }
        else if let value = try? c.decode(Double.self) { self = .number(value) }
        else if let value = try? c.decode(String.self) { self = .string(value) }
        else if let value = try? c.decode([Self].self) { self = .array(value) }
        else { self = .object(try c.decode([String: Self].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let value): try c.encode(value)
        case .int(let value): try c.encode(value)
        case .number(let value): try c.encode(value)
        case .string(let value): try c.encode(value)
        case .array(let value): try c.encode(value)
        case .object(let value): try c.encode(value)
        }
    }

    public subscript(key: String) -> Self? {
        if case .object(let values) = self { return values[key] }
        return nil
    }
    public var string: String? { if case .string(let value) = self { value } else { nil } }
    public var int: Int? { if case .int(let value) = self { value } else { nil } }
    public var array: [Self]? { if case .array(let value) = self { value } else { nil } }
}

/// The pipe accepts complete, ordered frames. The actor never waits for the child to read stdin.
private final class LanguageWriter: @unchecked Sendable {
    private let handle: FileHandle
    private let fd: Int32
    private let queue = DispatchQueue(label: "MarkdownReview.LanguageWriter")
    private let lock = NSLock()
    private var queuedBytes = 0
    private var stopping = false

    init(_ handle: FileHandle) throws {
        let fd = handle.fileDescriptor
        let options = fcntl(fd, F_GETFL)
        guard options >= 0, fcntl(fd, F_SETFL, options | O_NONBLOCK) == 0,
              fcntl(fd, F_SETNOSIGPIPE, 1) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        self.handle = handle
        self.fd = fd
    }

    func append(_ frame: Data, onFailure: @escaping @Sendable () -> Void) throws {
        try lock.withLock {
            guard !stopping, queuedBytes + frame.count <= 32 * 1024 * 1024 else {
                throw PullRequestError("O servidor de código não está recebendo mensagens.")
            }
            queuedBytes += frame.count
        }
        queue.async { [self] in
            defer { lock.withLock { queuedBytes -= frame.count } }
            if !write(frame), !lock.withLock({ stopping }) {
                stop()
                onFailure()
            }
        }
    }

    func stopAfterQueuedFrames() {
        queue.async { [self] in stop() }
    }

    func stop() {
        let shouldClose = lock.withLock {
            guard !stopping else { return false }
            stopping = true
            return true
        }
        if shouldClose { queue.async { [handle] in try? handle.close() } }
    }

    private func write(_ frame: Data) -> Bool {
        let limit: DispatchTime = .now() + .seconds(3)
        return frame.withUnsafeBytes { bytes in
            guard let start = bytes.baseAddress else { return true }
            var offset = 0
            while offset < bytes.count {
                guard !lock.withLock({ stopping }), DispatchTime.now() < limit else { return false }
                let count = Darwin.write(fd, start.advanced(by: offset), bytes.count - offset)
                if count > 0 {
                    offset += count
                } else if count < 0 && errno == EAGAIN {
                    var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    if poll(&descriptor, 1, 50) < 0 && errno != EINTR { return false }
                } else if count == 0 || errno != EINTR {
                    return false
                }
            }
            return true
        }
    }
}

public actor LanguageServer {
    public let spec: LanguageServerSpec
    public let root: URL
    public nonisolated let libraryRoots: [URL]
    public private(set) var features: Set<LanguageFeature> = []
    private let process: Process
    private let writer: LanguageWriter
    private let output: FileHandle
    private var reader: Task<Void, Never>?
    private var nextID = 0
    private var buffer = Data()
    private var pending: [Int: CheckedContinuation<LanguageValue, Error>] = [:]
    private var openFiles: Set<URL> = []
    private var stopped = false
    private var stopping = false

    public init(spec: LanguageServerSpec, root: URL) throws {
        self.spec = spec
        self.root = root
        guard let executable = ReviewTool.find(spec.command) else {
            throw PullRequestError("Instale \(spec.command) com \(spec.help).")
        }
        let inherited = ProcessInfo.processInfo.environment
        let allowed = Set(["HOME", "TMPDIR", "LANG", "LC_ALL", "USER", "GOPATH", "GOMODCACHE"])
        var env = inherited.filter { allowed.contains($0.key) }
        env["PATH"] = [
            ReviewTool.find("go")?.deletingLastPathComponent().path,
            executable.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"
        ].compactMap { $0 }.joined(separator: ":")
        env.merge(spec.environment) { _, new in new }
        libraryRoots = try spec.libraryRoots(env)

        let incoming = Pipe()
        let outgoing = Pipe()
        writer = try LanguageWriter(incoming.fileHandleForWriting)
        output = outgoing.fileHandleForReading
        process = Process()
        process.executableURL = executable
        process.arguments = spec.arguments
        process.environment = env
        process.currentDirectoryURL = root
        process.standardInput = incoming
        process.standardOutput = outgoing
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    public func initialize() async throws {
        let stream = output
        reader = Task.detached { [weak self] in
            while !Task.isCancelled {
                let data = stream.availableData
                guard !data.isEmpty else { break }
                await self?.receive(data)
            }
            await self?.disconnected()
        }
        let result = try await request("initialize", params: .object([
            "processId": .int(Int(ProcessInfo.processInfo.processIdentifier)),
            "rootUri": .string(root.absoluteString),
            "workspaceFolders": .array([.object(["uri": .string(root.absoluteString), "name": .string(root.lastPathComponent)])]),
            "capabilities": .object([
                "general": .object(["positionEncodings": .array([.string("utf-16")])]),
                "textDocument": .object(["documentSymbol": .object(["hierarchicalDocumentSymbolSupport": .bool(true)])])
            ])
        ]))
        let caps = result["capabilities"]
        if let encoding = caps?["positionEncoding"]?.string, encoding != "utf-16" {
            throw PullRequestError("O servidor não aceitou posições UTF-16.")
        }
        features = spec.methods.filter { feature in
            guard let cap = caps?[feature.rawValue + "Provider"] else { return false }
            return cap != .null && cap != .bool(false)
        }
        try notify("initialized", params: .object([:]))
    }

    public func open(_ url: URL, text: String) throws {
        guard spec.extensions.contains(url.pathExtension), openFiles.insert(url).inserted else { return }
        do {
            try notify("textDocument/didOpen", params: .object(["textDocument": .object([
                "uri": .string(url.absoluteString), "languageId": .string(spec.languageID),
                "version": .int(1), "text": .string(text)
            ])]))
        } catch {
            openFiles.remove(url)
            throw error
        }
    }

    public func close(_ url: URL) {
        guard openFiles.remove(url) != nil else { return }
        try? notify("textDocument/didClose", params: .object(["textDocument": .object(["uri": .string(url.absoluteString)])]))
    }

    public func stop() async {
        guard !stopped, !stopping else { return }
        stopping = true
        for file in Array(openFiles) { close(file) }
        if (try? await request("shutdown", timeout: .seconds(2))) != nil {
            try? notify("exit")
            writer.stopAfterQueuedFrames()
            for _ in 0..<10 {
                if !process.isRunning { break }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
        disconnected()
        if process.isRunning {
            try? await Task.sleep(for: .milliseconds(200))
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    public func request(_ method: String, params: LanguageValue? = nil,
                        timeout: Duration = .seconds(15)) async throws -> LanguageValue {
        try Task.checkCancellation()
        nextID += 1
        let id = nextID
        let deadline = Task { [weak self] in
            do {
                try await Task.sleep(for: timeout)
                await self?.cancel(id, error: PullRequestError("O servidor de código demorou a responder."))
            } catch {}
        }
        defer { deadline.cancel() }
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                pending[id] = continuation
                do {
                    try write(message(method, params, id: .int(id)))
                } catch {
                    pending.removeValue(forKey: id)?.resume(throwing: error)
                }
            }
        }, onCancel: {
            Task { await self.cancel(id, error: CancellationError()) }
        })
    }

    private func cancel(_ id: Int, error: Error) {
        guard let continuation = pending.removeValue(forKey: id) else { return }
        try? notify("$/cancelRequest", params: .object(["id": .int(id)]))
        continuation.resume(throwing: error)
    }

    private func message(_ method: String, _ params: LanguageValue?, id: LanguageValue? = nil) -> [String: LanguageValue] {
        var value: [String: LanguageValue] = ["jsonrpc": .string("2.0"), "method": .string(method)]
        value["params"] = params
        value["id"] = id
        return value
    }

    private func notify(_ method: String, params: LanguageValue? = nil) throws {
        try write(message(method, params))
    }

    private func write(_ value: [String: LanguageValue]) throws {
        guard !stopped else { throw PullRequestError("O servidor de código foi encerrado.") }
        let payload = try JSONEncoder().encode(value)
        var frame = Data("Content-Length: \(payload.count)\r\n\r\n".utf8)
        frame.append(payload)
        try writer.append(frame) { [weak self] in
            Task { await self?.disconnected() }
        }
    }

    private func receive(_ data: Data) {
        buffer.append(data)
        let separator = Data("\r\n\r\n".utf8)
        while let header = buffer.range(of: separator) {
            let fields = String(decoding: buffer[..<header.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let length = fields.first { $0.lowercased().hasPrefix("content-length:") }
                .flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) }
            guard let length, length >= 0, length <= 64 * 1024 * 1024 else { disconnected(); return }
            guard buffer.count - buffer.distance(from: buffer.startIndex, to: header.upperBound) >= length else { return }
            let end = buffer.index(header.upperBound, offsetBy: length)
            let payload = Data(buffer[header.upperBound..<end])
            buffer.removeSubrange(..<end)
            guard let value = try? JSONDecoder().decode(LanguageValue.self, from: payload), let id = value["id"] else { continue }
            if let method = value["method"]?.string {
                respond(to: method, id: id, params: value["params"])
            } else if let id = id.int, let continuation = pending.removeValue(forKey: id) {
                if let error = value["error"]?["message"]?.string {
                    continuation.resume(throwing: PullRequestError(error))
                } else {
                    continuation.resume(returning: value["result"] ?? .null)
                }
            }
        }
        if buffer.count > 64 * 1024 * 1024 { disconnected() }
    }

    private func respond(to method: String, id: LanguageValue, params: LanguageValue?) {
        var reply: [String: LanguageValue] = ["jsonrpc": .string("2.0"), "id": id]
        switch method {
        case "workspace/configuration":
            reply["result"] = .array((params?["items"]?.array ?? []).map { _ in .object([:]) })
        case "window/workDoneProgress/create":
            reply["result"] = .null
        case "workspace/workspaceFolders":
            reply["result"] = .array([.object(["uri": .string(root.absoluteString), "name": .string(root.lastPathComponent)])])
        default:
            reply["error"] = .object(["code": .int(-32601), "message": .string("Method not supported")])
        }
        try? write(reply)
    }

    private func disconnected() {
        guard !stopped else { return }
        stopped = true
        reader?.cancel()
        writer.stop()
        for continuation in pending.values {
            continuation.resume(throwing: PullRequestError("O servidor de código foi encerrado."))
        }
        pending.removeAll()
        if process.isRunning {
            process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(250)) { [process] in
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
    }
}
