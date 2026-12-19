import CryptoKit
import Foundation

public struct ReviewRequest: Codable {
    public static let directoryPrefix = "markdown-review-"
    public static let filename = "request.mdreview"
    public static let fileExtension = "mdreview"
    public static let responseFilename = "response.json"

    public let snapshots: [ReviewSnapshot]
    public let codeReview: Bool
    public let relatedFiles: [ReviewSnapshot]
    public let readingFiles: [ReviewSnapshot]
    public let interaction: ReviewInteraction?
    public let live: LiveReview.Configuration?

    private enum CodingKeys: String, CodingKey {
        case snapshot, snapshots, codeReviewSnapshots, relatedFiles, readingFiles, content, interactiveContent, live
    }

    private struct Content: Codable {
        let snapshots: [ReviewSnapshot]
        let codeReview: Bool
    }

    private struct InteractiveContent: Codable {
        let snapshots: [ReviewSnapshot]
        let interaction: ReviewInteraction
    }

    public init(snapshots: [ReviewSnapshot], codeReview: Bool = false,
                relatedFiles: [ReviewSnapshot] = [], readingFiles: [ReviewSnapshot] = [],
                interaction: ReviewInteraction? = nil, live: LiveReview.Configuration? = nil) {
        self.snapshots = snapshots
        self.codeReview = codeReview
        self.relatedFiles = relatedFiles
        self.readingFiles = readingFiles
        self.interaction = interaction
        self.live = live
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        live = try container.decodeIfPresent(LiveReview.Configuration.self, forKey: .live)
        relatedFiles = try container.decodeIfPresent([ReviewSnapshot].self, forKey: .relatedFiles) ?? []
        readingFiles = try container.decodeIfPresent([ReviewSnapshot].self, forKey: .readingFiles) ?? []
        if let content = try container.decodeIfPresent(InteractiveContent.self, forKey: .interactiveContent) {
            snapshots = content.snapshots
            interaction = content.interaction
            codeReview = content.interaction.findingActions != nil
            return
        }
        interaction = nil
        if let content = try container.decodeIfPresent(Content.self, forKey: .content) {
            snapshots = content.snapshots
            codeReview = content.codeReview
            return
        }
        if let findings = try container.decodeIfPresent([ReviewSnapshot].self, forKey: .codeReviewSnapshots) {
            snapshots = findings
            codeReview = true
            return
        }
        codeReview = false
        if let snapshots = try container.decodeIfPresent([ReviewSnapshot].self, forKey: .snapshots) {
            self.snapshots = snapshots
        } else {
            snapshots = [try container.decode(ReviewSnapshot.self, forKey: .snapshot)]
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(live, forKey: .live)
        if !relatedFiles.isEmpty {
            try container.encode(relatedFiles, forKey: .relatedFiles)
        }
        if !readingFiles.isEmpty {
            try container.encode(readingFiles, forKey: .readingFiles)
        }
        if let interaction {
            try container.encode(InteractiveContent(snapshots: snapshots, interaction: interaction),
                                 forKey: .interactiveContent)
        } else if !readingFiles.isEmpty || snapshots.contains(where: { $0.inlineTitle != nil || $0.format != nil }) {
            try container.encode(Content(snapshots: snapshots, codeReview: codeReview), forKey: .content)
        } else if codeReview {
            try container.encode(snapshots, forKey: .codeReviewSnapshots)
        } else if snapshots.count == 1 {
            try container.encode(snapshots[0], forKey: .snapshot)
        } else {
            try container.encode(snapshots, forKey: .snapshots)
        }
    }
}

public struct CodeReviewItem {
    public let anchor: CanvasTarget
    public let target: ReviewTarget
    public let title: String
}

public struct CodeReviewResult: Encodable {
    public enum Decision: String, Encodable {
        case approved, dismissed
    }

    public struct Item: Encodable, Equatable {
        public let target: ReviewTarget
        public let decision: Decision
        public let comment: String?

        public init(target: ReviewTarget, decision: Decision, comment: String?) {
            self.target = target
            self.decision = decision
            self.comment = comment
        }
    }

    public struct File: Encodable {
        public let source: DocumentIdentity
        public let items: [Item]
        public let comments: [ReviewComment]?

        public init(source: DocumentIdentity, items: [Item], comments: [ReviewComment] = []) {
            self.source = source
            self.items = items
            self.comments = comments.isEmpty ? nil : comments
        }
    }

    public let schemaVersion = 3
    public let mode = "code_review"
    public let status: ReviewResult.Status
    public let files: [File]
    public let generalComment: String?

    public init(status: ReviewResult.Status, files: [File], generalComment: String? = nil) {
        self.status = status
        self.files = files
        self.generalComment = status == .completed ? generalComment : nil
    }

    public func json() throws -> Data { try encodeReviewJSON(self) }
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
    public let generalComment: String?

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, status, decision, source, comments, files, generalComment, mode
    }

    public init(status: Status, files: [File], generalComment: String? = nil) {
        self.status = status
        self.files = files
        self.generalComment = status == .completed ? generalComment : nil
        decision = status == .completed && !files.isEmpty
            ? Decision(hasComments: generalComment != nil || files.contains { !$0.comments.isEmpty }) : nil
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let single = files.count == 1
        try container.encode(single ? 1 : 2, forKey: .schemaVersion)
        try container.encode(status, forKey: .status)
        if files.isEmpty { try container.encode("reading", forKey: .mode) }
        try container.encodeIfPresent(decision, forKey: .decision)
        try container.encodeIfPresent(generalComment, forKey: .generalComment)
        if single {
            try container.encode(files[0].source, forKey: .source)
            try container.encode(files[0].comments, forKey: .comments)
        } else {
            try container.encode(files, forKey: .files)
        }
    }

    public func json() throws -> Data { try encodeReviewJSON(self) }
}

func encodeReviewJSON(_ result: some Encodable) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    var data = try encoder.encode(result)
    data.append(0x0A)
    return data
}

public struct DocumentIdentity: Codable {
    public let path: String
    public let sha256: String
    public let title: String?
    public let format: ReviewInput.Format?
    public let language: String?
    public let firstLine: Int?

    public init(path: String, bytes: Data, title: String? = nil, format: ReviewInput.Format? = nil,
                language: String? = nil, firstLine: Int? = nil) {
        self.path = path
        self.title = title
        self.format = format
        self.language = language
        self.firstLine = firstLine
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
