import Foundation

public enum ReviewTool {
    public static func find(_ name: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let search = (environment["PATH"] ?? "").split(separator: ":").map(String.init) + [
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
            environment["GOBIN"], home.appendingPathComponent("go/bin").path,
            home.appendingPathComponent(".local/bin").path
        ].compactMap { $0 }
        func executable(in directories: [String]) -> URL? {
            directories.filter { $0.hasPrefix("/") }.lazy
                .map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
                .first { FileManager.default.isExecutableFile(atPath: $0.path) }
        }
        if let found = executable(in: search) { return found }
        let shell = environment["SHELL"] ?? "/bin/zsh"
        guard ["/bin/zsh", "/bin/bash", "/bin/sh", "/bin/ksh"].contains(shell),
              let output = try? run(URL(fileURLWithPath: shell),
                                    ["-lc", "printf '\n__MARKDOWN_REVIEW_PATH__%s\n' \"$PATH\""],
                                    directory: home, environment: environment, timeout: 3) else { return nil }
        let marker = "__MARKDOWN_REVIEW_PATH__"
        let path = String(decoding: output, as: UTF8.self).components(separatedBy: "\n")
            .last { $0.hasPrefix(marker) }
        return path.flatMap { executable(in: $0.dropFirst(marker.count).split(separator: ":").map(String.init)) }
    }

    public static func run(_ executable: URL, _ arguments: [String], directory: URL? = nil,
                           environment: [String: String] = ProcessInfo.processInfo.environment,
                           input: Data? = nil, timeout: TimeInterval = 90) throws -> Data {
        let files = FileManager.default
        let scratch = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: scratch) }
        let outURL = scratch.appendingPathComponent("out")
        let errorURL = scratch.appendingPathComponent("err")
        try Data().write(to: outURL)
        try Data().write(to: errorURL)
        let out = try FileHandle(forWritingTo: outURL)
        let err = try FileHandle(forWritingTo: errorURL)
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = environment
        process.standardOutput = out
        process.standardError = err
        if let input {
            let inputURL = scratch.appendingPathComponent("in")
            try input.write(to: inputURL)
            process.standardInput = try FileHandle(forReadingFrom: inputURL)
        } else {
            process.standardInput = FileHandle.nullDevice
        }
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            if finished.wait(timeout: .now() + 1) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
            }
            throw PullRequestError("Tempo limite ao executar \(executable.lastPathComponent). Verifique a conexão e tente novamente.")
        }
        guard process.terminationStatus == 0 else {
            let message = String(decoding: (try? Data(contentsOf: errorURL)) ?? Data(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw PullRequestError(message.isEmpty ? "\(executable.lastPathComponent) terminou com código \(process.terminationStatus)." : message)
        }
        return try Data(contentsOf: outURL)
    }
}

public struct PullRequestThread: Identifiable, Sendable {
    public struct Comment: Decodable, Sendable, Identifiable {
        public let id: String
        public let author: Author?
        public let body: String
        public let createdAt: String
        public let pullRequestReview: Review?
        public struct Review: Decodable, Sendable { public let state: String }
        public struct Author: Decodable, Sendable { public let login: String }
    }
    public let id: String
    public let path: String
    public let line: Int?
    public let side: PullRequestDiff.Side
    public let resolved: Bool
    public let comments: [Comment]
}

public struct PullRequestDraft: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public let path: String
    public let start: Int?
    public let line: Int
    public let side: PullRequestDiff.Side?
    public let excerpt: String
    public var body: String

    public init(path: String, start: Int?, line: Int, side: PullRequestDiff.Side?, excerpt: String, body: String = "") {
        self.path = path
        self.start = start
        self.line = line
        self.side = side
        self.excerpt = excerpt
        self.body = body
    }

    public func reconciled(against diff: PullRequestDiff?) -> Self {
        guard let side else { return self }
        let first = start ?? line
        if let diff, diff.allows(side: side, end: line, start: start),
           let hunk = diff.hunks.first(where: { $0.lines.contains { $0.number(on: side) == first } }) {
            let current = hunk.lines.filter {
                $0.number(on: side).map { first ... line ~= $0 } ?? false
            }.map(\.text).joined(separator: "\n")
            if current == excerpt { return self }
        }
        var note = Self(path: path, start: start, line: line, side: nil, excerpt: excerpt, body: body)
        note.id = id
        return note
    }

}

public enum PullRequestReviewEvent: String, Sendable {
    case comment = "COMMENT", approve = "APPROVE", requestChanges = "REQUEST_CHANGES"
}

public struct PullRequestReviewPayload: Encodable, Sendable {
    public struct InlineComment: Encodable, Sendable {
        public let path: String
        public let start_line: Int?
        public let start_side: PullRequestDiff.Side?
        public let line: Int
        public let side: PullRequestDiff.Side
        public let body: String
    }

    public let commit_id: String
    public let event: PullRequestReviewEvent.RawValue?
    public let body: String?
    public let comments: [InlineComment]

    public init(head: String, event: PullRequestReviewEvent?, summary: String, drafts: [PullRequestDraft]) {
        commit_id = head
        self.event = event?.rawValue
        let parts = [summary] + drafts.filter { $0.side == nil }.map { comment in
            let location = comment.start.map { "\(comment.path):L\($0)–L\(comment.line)" } ?? "\(comment.path):L\(comment.line)"
            let quote = comment.excerpt.components(separatedBy: "\n").map { "> \($0)" }.joined(separator: "\n")
            return "**\(location)**\n\n\(quote)\n\n\(comment.body)"
        }
        body = parts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n").nilIfEmpty
        comments = drafts.compactMap { comment in
            guard let side = comment.side else { return nil }
            return InlineComment(path: comment.path, start_line: comment.start, start_side: comment.start == nil ? nil : side,
                                 line: comment.line, side: side, body: comment.body)
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

public struct PullRequestGitHub: Sendable {
    public let id: PullRequestID
    let executable: URL
    private let environment: [String: String]
    private var endpoint: String { "repos/\(id.slug)/pulls/\(id.number)" }

    public init(id: PullRequestID) throws {
        guard let gh = ReviewTool.find("gh") else {
            throw PullRequestError("Instale o GitHub CLI e execute gh auth login.")
        }
        self.id = id
        self.executable = gh
        var env = ProcessInfo.processInfo.environment
        env["GH_PROMPT_DISABLED"] = "1"
        env["GH_HOST"] = "github.com"
        self.environment = env
        do {
            _ = try api(["user", "--jq", ".login"])
        } catch {
            throw PullRequestError("Verifique a sessão do GitHub CLI com gh auth login. \(error.localizedDescription)")
        }
    }

    public func metadata() throws -> PullRequestMetadata {
        try JSONDecoder().decode(PullRequestMetadata.self, from: api([endpoint]))
    }

    public func files() throws -> [PullRequestFile] {
        try pages(endpoint + "/files?per_page=100", as: PullRequestFile.self)
    }

    public func threads() throws -> [PullRequestThread] {
        struct Page: Decodable {
            let nodes: [Node]
            let pageInfo: Cursor
        }
        struct Cursor: Decodable {
            let endCursor: String?
            let hasNextPage: Bool
        }
        struct Node: Decodable {
            let id: String
            let path: String
            let line: Int?
            let diffSide: PullRequestDiff.Side
            let isResolved: Bool
            let comments: Comments
        }
        struct Comments: Decodable {
            let nodes: [PullRequestThread.Comment]
            let pageInfo: Cursor
        }
        struct ResultPage: Decodable {
            let data: Root
            struct Root: Decodable {
                let repository: Repository
                struct Repository: Decodable {
                    let pullRequest: PR
                    struct PR: Decodable { let reviewThreads: Page }
                }
            }
        }
        struct CommentPage: Decodable {
            let data: Root
            struct Root: Decodable {
                let node: Node
                struct Node: Decodable { let comments: Comments }
            }
        }
        let commentSelection = "nodes{id author{login} body createdAt pullRequestReview{state}} pageInfo{endCursor hasNextPage}"
        let query = """
        query($owner:String!, $repo:String!, $number:Int!, $endCursor:String) {
          repository(owner:$owner,name:$repo) {pullRequest(number:$number) {
            reviewThreads(first:50,after:$endCursor) {nodes {id path line diffSide isResolved
              comments(first:50) {\(commentSelection)}
            } pageInfo{endCursor hasNextPage}}
          }}
        }
        """
        let data = try api(["graphql", "--paginate", "--slurp", "-f", "query=\(query)",
                            "-f", "owner=\(id.owner)", "-f", "repo=\(id.repository)", "-F", "number=\(id.number)"])
        let nodes = try JSONDecoder().decode([ResultPage].self, from: data)
            .flatMap { $0.data.repository.pullRequest.reviewThreads.nodes }
        return try nodes.compactMap { node in
            var comments = node.comments.nodes
            if node.comments.pageInfo.hasNextPage, let cursor = node.comments.pageInfo.endCursor {
                let query = """
                query($id:ID!, $endCursor:String) {node(id:$id) {... on PullRequestReviewThread {
                    comments(first:50,after:$endCursor) {\(commentSelection)}
                }}}
                """
                let pages = try api(["graphql", "--paginate", "--slurp", "-f", "query=\(query)",
                                     "-f", "id=\(node.id)", "-f", "endCursor=\(cursor)"])
                comments += try JSONDecoder().decode([CommentPage].self, from: pages).flatMap { $0.data.node.comments.nodes }
            }
            comments.removeAll { $0.pullRequestReview?.state == "PENDING" }
            guard !comments.isEmpty else { return nil }
            return PullRequestThread(id: node.id, path: node.path, line: node.line, side: node.diffSide,
                                     resolved: node.isResolved, comments: comments)
        }
    }

    public func submit(_ payload: PullRequestReviewPayload, expectedBase: String) throws {
        struct Review: Decodable {
            let state: String
            let user: User?
            struct User: Decodable { let login: String }
        }
        let login = String(decoding: try api(["user", "--jq", ".login"]), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let reviews = try pages(endpoint + "/reviews?per_page=100", as: Review.self)
        guard !reviews.contains(where: { $0.state == "PENDING" && $0.user?.login == login }) else {
            throw PullRequestError("Já existe uma revisão pendente na sua conta. Conclua ou descarte a revisão no GitHub para tentar novamente.")
        }
        let current = try metadata()
        guard current.head.sha == payload.commit_id, current.base.sha == expectedBase else {
            throw PullRequestError("Os commits do Pull Request mudaram. Atualize a sessão e confira as linhas dos comentários.")
        }
        let bytes = try JSONEncoder().encode(payload)
        do {
            _ = try api([endpoint + "/reviews", "--method", "POST", "--input", "-"], input: bytes)
        } catch {
            let message = error.localizedDescription
            if message.contains("HTTP 401") || message.contains("HTTP 403") || message.contains("HTTP 404") || message.contains("HTTP 422") {
                throw error
            }
            throw PullRequestSubmissionUncertain(detail: message)
        }
    }

    private func pages<T: Decodable>(_ path: String, as type: T.Type) throws -> [T] {
        try JSONDecoder().decode([[T]].self, from: api([path, "--paginate", "--slurp"])).flatMap { $0 }
    }

    private func api(_ arguments: [String], input: Data? = nil) throws -> Data {
        try ReviewTool.run(executable, ["api", "--hostname", "github.com"] + arguments,
                           directory: FileManager.default.homeDirectoryForCurrentUser, environment: environment, input: input)
    }
}

public struct PullRequestSubmissionUncertain: LocalizedError, Sendable {
    public let detail: String
    public var errorDescription: String? {
        "Confira o Pull Request no GitHub antes de repetir o envio. \(detail)"
    }
}
