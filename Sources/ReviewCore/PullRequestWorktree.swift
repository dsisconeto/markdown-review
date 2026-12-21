import Foundation

public struct PullRequestWorktree: Sendable {
    public let root: URL
    public let base: String
    public let head: String
    private let container: URL
    private let git: URL

    private static var storage: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("markdown-review-worktrees", isDirectory: true)
    }

    public init(project: URL, github: PullRequestGitHub, metadata: PullRequestMetadata) throws {
        guard let git = ReviewTool.find("git") else { throw PullRequestError("Instale o Git para revisar Pull Requests.") }
        self.git = git
        head = metadata.head.sha
        base = metadata.base.sha
        guard [head, base].allSatisfy({ sha in sha.count == 40 && sha.allSatisfy { $0.isASCII && $0.isHexDigit } }) else {
            throw PullRequestError("O GitHub retornou um identificador de commit inválido.")
        }
        let remotes = try Self.run(git, ["config", "--local", "--get-regexp", "^remote\\..*\\.url$"], in: project)
        guard remotes.split(separator: "\n").contains(where: { remote in
            guard let space = remote.firstIndex(where: \.isWhitespace) else { return false }
            return github.id.matches(remote: remote[space...].trimmingCharacters(in: .whitespaces))
        }) else {
            throw PullRequestError("Escolha uma pasta Git do repositório \(github.id.slug).")
        }
        try Self.cleanOrphans(git: git)
        let files = FileManager.default
        container = Self.storage.appendingPathComponent("\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)",
                                                        isDirectory: true)
        root = container.appendingPathComponent("checkout", isDirectory: true)
        let bare = container.appendingPathComponent("repository.git", isDirectory: true)
        try files.createDirectory(at: container, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            _ = try Self.run(git, ["init", "--bare", "--template=", bare.path], in: container)
            let helper = "!" + "'" + github.executable.path.replacingOccurrences(of: "'", with: "'\\''") + "' auth git-credential"
            let remote = "https://github.com/\(github.id.slug).git"
            let access = ["-c", "credential.helper=", "-c", "credential.helper=\(helper)"]
            _ = try Self.run(git, access + ["fetch", "--no-tags", "--no-recurse-submodules", remote,
                                           "refs/pull/\(github.id.number)/head:refs/heads/review", base], in: bare)
            let current = try Self.run(git, ["rev-parse", "refs/heads/review"], in: bare)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard current == head else {
                throw PullRequestError("O Pull Request mudou durante a abertura. Abra novamente para carregar o commit atual.")
            }
            _ = try Self.run(git, ["worktree", "add", "--detach", root.path, head], in: bare)
        } catch {
            try? files.removeItem(at: container)
            throw error
        }
    }

    public func paths() throws -> [String] {
        try Self.run(git, ["ls-tree", "-rz", "--full-tree", head], in: root)
            .split(separator: "\0").compactMap { entry in
                guard entry.hasPrefix("100"), let tab = entry.firstIndex(of: "\t") else { return nil }
                let path = String(entry[entry.index(after: tab)...])
                let ignored = Set([".git", "node_modules", ".build", ".cache", "vendor"])
                return path.split(separator: "/").dropLast().contains { ignored.contains(String($0)) } ? nil : path
            }
    }

    public func file(_ path: String) throws -> URL {
        guard !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else {
            throw PullRequestError("O arquivo está fora da pasta do Pull Request.")
        }
        let url = root.appendingPathComponent(path)
        guard Self.contains(url, inside: root),
              try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]).isRegularFile == true else {
            throw PullRequestError("O arquivo não está disponível no commit do Pull Request.")
        }
        return url
    }

    public static func contains(_ file: URL, inside root: URL) -> Bool {
        guard file.isFileURL && root.isFileURL else { return false }
        let resolved = file.resolvingSymlinksInPath().standardizedFileURL.path
        let directory = root.resolvingSymlinksInPath().standardizedFileURL.path
        return resolved.hasPrefix(directory + "/")
    }

    public func close() throws {
        try Self.remove(container, git: git)
    }

    private static func cleanOrphans(git: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: storage, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for directory in try files.contentsOfDirectory(at: storage, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
            let name = directory.lastPathComponent.split(separator: "-", maxSplits: 1)
            guard name.count == 2, let pid = Int32(name[0]), pid > 1, UUID(uuidString: String(name[1])) != nil,
                  kill(pid, 0) == -1, errno == ESRCH,
                  let values = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true, values.isSymbolicLink != true else { continue }
            try? remove(directory, git: git)
        }
    }

    private static func remove(_ container: URL, git: URL) throws {
        let files = FileManager.default
        if !files.fileExists(atPath: container.path) { return }
        let repo = container.appendingPathComponent("repository.git", isDirectory: true)
        let checkout = container.appendingPathComponent("checkout", isDirectory: true)
        _ = try? run(git, ["worktree", "remove", "--force", checkout.path], in: repo)
        try files.removeItem(at: container)
    }

    private static func run(_ git: URL, _ args: [String], in directory: URL) throws -> String {
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_CONFIG_GLOBAL"] = "/dev/null"
        env["GIT_CONFIG_NOSYSTEM"] = "1"
        env["GIT_ATTR_NOSYSTEM"] = "1"
        let args = ["-c", "core.hooksPath=/dev/null", "-c", "core.autocrlf=false", "-c", "core.attributesFile=/dev/null", "-c", "protocol.ext.allow=never"] + args
        return String(decoding: try ReviewTool.run(git, args, directory: directory, environment: env), as: UTF8.self)
    }
}
