import Foundation

public enum LiveReview {
    public struct Configuration: Codable {
        public let sourceRoot: URL?

        public init(sourceRoot: URL?) { self.sourceRoot = sourceRoot }
    }

    public struct Feedback: Codable {
        public struct File: Codable {
            public let source: DocumentIdentity
            public let comments: [ReviewComment]

            public init(source: DocumentIdentity, comments: [ReviewComment]) {
                self.source = source
                self.comments = comments
            }
        }

        public let id: UUID
        public let files: [File]
        public let generalComment: String?

        public init(files: [File], generalComment: String?) {
            id = UUID()
            self.files = files
            self.generalComment = generalComment
        }
    }

    public struct Update: Codable {
        public let request: ReviewRequest
        public let message: String?

        public init(reloading request: ReviewRequest, message: String?) throws {
            let inputs = request.snapshots.map {
                ReviewInput(url: URL(fileURLWithPath: $0.path), format: $0.format ?? .markdown, language: $0.language)
            }
            self.request = try ReviewRequest(documents: inputs, sourceRoot: request.live?.sourceRoot)
            self.message = message
        }
    }

    public static func feedbackURL(in directory: URL) -> URL {
        directory.appendingPathComponent("live-feedback.json")
    }

    public static func updateURL(for id: UUID, in directory: URL) -> URL {
        directory.appendingPathComponent("live-update-\(id.uuidString).json")
    }
}
