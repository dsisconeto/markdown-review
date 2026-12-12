import CryptoKit
import Foundation

public struct ReviewRequest: Codable {
    public static let directoryPrefix = "markdown-review-"
    public static let filename = "request.mdreview"
    public static let fileExtension = "mdreview"
    public static let responseFilename = "response.json"

    public let snapshots: [ReviewSnapshot]

    private enum CodingKeys: String, CodingKey { case snapshot, snapshots }

    public init(snapshots: [ReviewSnapshot]) {
        self.snapshots = snapshots
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let snapshots = try container.decodeIfPresent([ReviewSnapshot].self, forKey: .snapshots) {
            self.snapshots = snapshots
        } else {
            snapshots = [try container.decode(ReviewSnapshot.self, forKey: .snapshot)]
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if snapshots.count == 1 {
            try container.encode(snapshots[0], forKey: .snapshot)
        } else {
            try container.encode(snapshots, forKey: .snapshots)
        }
    }
}

public struct ReviewResult: Encodable {
    public enum Status: String, Codable { case completed, cancelled }

    public enum Decision: String, Codable {
        case approved
        case changesRequested = "changes_requested"

        public init(hasComments: Bool) {
            self = hasComments ? .changesRequested : .approved
        }
    }

    public struct File: Encodable {
        public let source: DocumentIdentity
        public let comments: [ReviewComment]

        public init(source: DocumentIdentity, comments: [ReviewComment]) {
            self.source = source
            self.comments = comments
        }
    }

    public let status: Status
    public let decision: Decision?
    public let files: [File]

    private enum CodingKeys: String, CodingKey { case schemaVersion, status, decision, source, comments, files }

    public init(status: Status, files: [File]) {
        self.status = status
        self.files = files
        decision = status == .completed ? Decision(hasComments: files.contains { !$0.comments.isEmpty }) : nil
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let single = files.count == 1
        try container.encode(single ? 1 : 2, forKey: .schemaVersion)
        try container.encode(status, forKey: .status)
        try container.encodeIfPresent(decision, forKey: .decision)
        if single {
            try container.encode(files[0].source, forKey: .source)
            try container.encode(files[0].comments, forKey: .comments)
        } else {
            try container.encode(files, forKey: .files)
        }
    }

    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        var data = try encoder.encode(self)
        data.append(0x0A)
        return data
    }
}

public struct DocumentIdentity: Codable {
    public let path: String
    public let sha256: String

    public init(url: URL, bytes: Data) {
        path = url.path
        sha256 = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}

public struct ReviewComment: Codable, Identifiable, Equatable {
    public let id: UUID
    public let body: String
    public let createdAt: Date
    public let targets: [ReviewTarget]

    public init(body: String, targets: [ReviewTarget], id: UUID = UUID(), createdAt: Date = Date()) {
        self.id = id
        self.body = body
        self.targets = targets
        self.createdAt = createdAt
    }
}

public struct ReviewTarget: Codable, Equatable {
    public struct Position: Codable, Equatable {
        public let line: Int
        public let column: Int
    }

    public struct SourceRange: Codable, Equatable {
        public let start: Position
        public let end: Position
    }

    public struct TextSelection: Codable, Equatable {
        public let startUTF16: Int
        public let endUTF16: Int
        public let quote: String
    }

    public let kind: String
    public let sourceRange: SourceRange
    public let sourceExcerpt: String
    public let selection: TextSelection?
    public let imageAlt: String?

    public var lineLabel: String {
        let start = sourceRange.start.line
        let end = sourceRange.end.line
        return start == end ? "L\(start)" : "L\(start)–\(end)"
    }

    public var preview: String { selection?.quote ?? imageAlt ?? sourceExcerpt }
}

public struct CanvasTarget: Codable, Equatable {
    public let id: String
    public let selection: ReviewTarget.TextSelection?
}
