import CryptoKit
import Foundation

public struct PullRequestDraftTransfer: Sendable {
    public let origin: String
    public let commentReceipts: Set<String>
    public let summaryReceipts: Set<String>

    public init(origin: String, commentReceipts: Set<String>, summaryReceipts: Set<String>) {
        self.origin = origin
        self.commentReceipts = commentReceipts
        self.summaryReceipts = summaryReceipts
    }

    public func includes(_ draft: PullRequestDraft) -> Bool {
        commentReceipts.contains(Self.comment(draft, from: origin))
    }

    public func includes(summary: String) -> Bool {
        summaryReceipts.contains(Self.summary(summary, from: origin))
    }

    public static func comment(_ draft: PullRequestDraft, from head: String) -> String {
        let fields = [draft.path, draft.start.map(String.init) ?? "", String(draft.line),
                      draft.side?.rawValue ?? "", draft.excerpt, draft.body]
        let version = fields.map { "\($0.utf8.count):\($0)" }.joined()
        return head + ":" + draft.id.uuidString + ":" + fingerprint(version)
    }

    public static func summary(_ summary: String, from head: String) -> String {
        head + ":" + fingerprint(summary)
    }

    private static func fingerprint(_ content: String) -> String {
        SHA256.hash(data: Data(content.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
