import Foundation

public struct PullRequestID: Codable, Hashable, Sendable {
    public let owner: String
    public let repository: String
    public let number: Int

    public init(link: String) throws {
        guard let url = URLComponents(string: link), url.scheme == "https",
              url.host?.lowercased() == "github.com", url.port == nil, url.user == nil,
              url.password == nil, url.query == nil, url.fragment == nil else { throw Self.invalidLink }
        let segments = url.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
        guard segments.count == 5, segments[0].isEmpty, Self.validName(segments[1]),
              Self.validName(segments[2]), segments[3] == "pull",
              segments[4].allSatisfy({ $0.isASCII && $0.isNumber }),
              let number = Int(segments[4]), number > 0 else { throw Self.invalidLink }
        owner = String(segments[1])
        repository = String(segments[2])
        self.number = number
    }

    static let invalidLink = PullRequestError("Informe um link no formato https://github.com/owner/repo/pull/123.")
    public var slug: String { "\(owner)/\(repository)" }
    public var link: String { "https://github.com/\(slug)/pull/\(number)" }

    public func matches(remote candidate: String) -> Bool {
        let path: String
        if candidate.hasPrefix("git@github.com:") {
            path = String(candidate.dropFirst("git@github.com:".count))
        } else if let url = URLComponents(string: candidate), url.host?.lowercased() == "github.com",
                  url.scheme == "https" || url.scheme == "ssh", url.query == nil, url.fragment == nil,
                  url.port == nil {
            path = String(url.percentEncodedPath.dropFirst())
        } else {
            return false
        }
        let trimmed = path.hasSuffix(".git") ? String(path.dropLast(4)) : path
        return trimmed.lowercased() == slug.lowercased()
    }

    private static func validName(_ value: Substring) -> Bool {
        !value.isEmpty && value.first != "-" && value != "." && value != ".." &&
            value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
    }
}

public struct PullRequestError: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public struct PullRequestLaunch: Codable, Sendable {
    public static let filename = "pull-request.mdreview"
    public static let directoryPrefix = "markdown-review-pr-"
    public let link: String
    public let folder: URL

    public init(link: String, folder: URL) throws {
        self.link = try PullRequestID(link: link).link
        self.folder = folder.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard folder.isFileURL,
              FileManager.default.fileExists(atPath: self.folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { throw PullRequestError("Escolha a pasta local do projeto.") }
    }
}

public struct PullRequestMetadata: Decodable, Sendable {
    public struct Revision: Decodable, Sendable {
        public let ref: String
        public let sha: String
    }

    public let title: String
    public let head: Revision
    public let base: Revision
}

public struct PullRequestFile: Decodable, Identifiable, Sendable {
    public let filename: String
    public let status: String
    public let additions: Int
    public let deletions: Int
    public let previous_filename: String?
    public let patch: String?

    public var id: String { filename }
    public var diff: PullRequestDiff { PullRequestDiff(patch ?? "") }
    public var badge: String {
        switch status {
        case "added": "A"
        case "removed": "D"
        case "renamed": "R"
        default: "M"
        }
    }
}

public struct PullRequestDiff: Sendable {
    public enum Side: String, Codable, Sendable { case left = "LEFT", right = "RIGHT" }

    public struct Line: Sendable, Identifiable {
        public enum Kind: String, Sendable { case context, addition, removal, expanded }
        public let id: Int
        public let kind: Kind
        public let old: Int?
        public let new: Int?
        public let text: String

        public init(id: Int, kind: Kind, old: Int?, new: Int?, text: String) {
            self.id = id
            self.kind = kind
            self.old = old
            self.new = new
            self.text = text
        }

        public func number(on side: Side) -> Int? { side == .left ? old : new }
    }

    public struct Hunk: Sendable, Identifiable {
        public let id: Int
        public let header: String
        public let oldBefore: Int
        public let newBefore: Int
        public let oldAfter: Int
        public let newAfter: Int
        public let lines: [Line]
    }

    public let hunks: [Hunk]

    public init(_ patch: String) {
        var hunks: [Hunk] = []
        var header: String?
        var old = 0
        var new = 0
        var oldBefore = 0
        var newBefore = 0
        var oldCount = 0
        var newCount = 0
        var lines: [Line] = []
        func finishHunk() {
            guard let header else { return }
            hunks.append(Hunk(id: hunks.count, header: header, oldBefore: oldBefore, newBefore: newBefore,
                              oldAfter: oldBefore + oldCount, newAfter: newBefore + newCount, lines: lines))
        }
        let pattern = /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/
        for (index, raw) in patch.components(separatedBy: "\n").enumerated() {
            if let match = raw.prefixMatch(of: pattern), let lhs = Int(match.1), let rhs = Int(match.3) {
                finishHunk()
                header = raw
                old = lhs
                new = rhs
                oldCount = match.2.flatMap { Int($0) } ?? 1
                newCount = match.4.flatMap { Int($0) } ?? 1
                oldBefore = max(0, lhs - (oldCount == 0 ? 0 : 1))
                newBefore = max(0, rhs - (newCount == 0 ? 0 : 1))
                lines = []
            } else if header != nil, let prefix = raw.first {
                let body = String(raw.dropFirst())
                switch prefix {
                case " ":
                    lines.append(Line(id: index, kind: .context, old: old, new: new, text: body))
                    old += 1
                    new += 1
                case "+":
                    lines.append(Line(id: index, kind: .addition, old: nil, new: new, text: body))
                    new += 1
                case "-":
                    lines.append(Line(id: index, kind: .removal, old: old, new: nil, text: body))
                    old += 1
                default: break
                }
            }
        }
        finishHunk()
        self.hunks = hunks
    }

    public func allows(side: Side, end: Int, start: Int? = nil) -> Bool {
        let first = start ?? end
        guard first > 0, end >= first else { return false }
        return hunks.contains { hunk in
            let numbers = hunk.lines.compactMap { $0.number(on: side) }
            guard let low = numbers.first, let high = numbers.last, low <= first, high >= end else { return false }
            return numbers.filter { first ... end ~= $0 }.count == end - first + 1
        }
    }
}
