import Foundation
import Testing
@testable import ReviewCore

struct PullRequestTests {
    @Test func acceptsCanonicalLinksAndGitHubRemotes() throws {
        let id = try PullRequestID(link: "https://github.com/Org/Repo/pull/42")
        #expect(id.number == 42)
        #expect(id.matches(remote: "git@github.com:org/repo.git"))
        #expect(id.matches(remote: "ssh://git@github.com/Org/Repo"))
        #expect(id.matches(remote: "https://github.com/org/repo.git"))
        #expect(!id.matches(remote: "https://github.com/org/different.git"))
        #expect(!id.matches(remote: "https://github.com.example/org/repo.git"))
        for path in [
            "https://github.com.example/org/repo/pull/42",
            "https://user@github.com/org/repo/pull/42",
            "https://github.com/org%2frepo/repo/pull/42",
            "https://github.com/org/repo/pull/0",
            "https://github.com/org/repo/pull/42/files",
            "https://github.com/org/repo/pull/+1",
            "http://github.com/org/repo/pull/42"
        ] {
            #expect(throws: PullRequestError.self) { try PullRequestID(link: path) }
        }
    }

    @Test func mapsUnifiedHunksAndRejectsRangesAcrossHiddenContext() throws {
        let diff = PullRequestDiff("""
        @@ -1,3 +1,4 @@
         first
        -previous
        +first replacement
        +second replacement
         last
        @@ -10 +11 @@
        -before
        +after
        """)
        #expect(diff.hunks.count == 2)
        let first = try #require(diff.hunks.first)
        #expect(first.lines.map(\.old) == [1, 2, nil, nil, 3])
        #expect(first.lines.map(\.new) == [1, nil, 2, 3, 4])
        #expect(diff.allows(side: .left, end: 2))
        #expect(diff.allows(side: .right, end: 3, start: 2))
        #expect(!diff.allows(side: .right, end: 11, start: 4))
        #expect(!diff.allows(side: .left, end: 4))
    }

    @Test func hunkBoundsAccountForTrailingAdditionsAndRemovalOnlyHunks() throws {
        let diff = PullRequestDiff("""
        @@ -1,2 +1,4 @@
         first
         second
        +inserted
        +inserted again
        @@ -10,2 +11,0 @@
        -removed
        -also removed
        @@ -14 +14 @@
         unchanged
        """)
        let first = try #require(diff.hunks.first)
        #expect(first.oldBefore == 0)
        #expect(first.newBefore == 0)
        #expect(first.oldAfter == 2)
        #expect(first.newAfter == 4)
        let removal = diff.hunks[1]
        #expect(removal.oldBefore == 9)
        #expect(removal.newBefore == 11)
        #expect(removal.oldAfter == 11)
        #expect(removal.newAfter == 11)
        #expect(removal.lines.allSatisfy { $0.new == nil })
    }

    @Test func movedOrEditedAnchorRetainsDraftAsGeneralNote() {
        let original = PullRequestDraft(path: "file.go", start: 2, line: 3, side: .right, excerpt: "one\ntwo", body: "review")
        let old = PullRequestDiff("@@ -1 +1,3 @@\n same\n+one\n+two")
        let shifted = PullRequestDiff("@@ -2 +2,3 @@\n same\n+one\n+two")
        let edited = PullRequestDiff("@@ -1 +1,3 @@\n same\n+one\n+changed")
        #expect(original.reconciled(against: old) == original)
        let note = original.reconciled(against: shifted)
        #expect(note.side == nil)
        #expect(note.id == original.id)
        #expect(note.body == original.body)
        #expect(note.excerpt == original.excerpt)
        #expect(original.reconciled(against: edited) == note)
    }

    @Test func transferReceiptsIdentifyOnlyTheConsumedOriginAndContent() {
        let a = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        let b = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        let note = PullRequestDraft(path: "file.go", start: 2, line: 3, side: .right, excerpt: "one\ntwo", body: "original")
        let commentReceipt = PullRequestDraftTransfer.comment(note, from: a)
        let summaryReceipt = PullRequestDraftTransfer.summary("resumo original", from: a)
        let returningToOrigin = PullRequestDraftTransfer(origin: a, commentReceipts: [commentReceipt],
                                                         summaryReceipts: [summaryReceipt])
        #expect(returningToOrigin.includes(note))
        #expect(returningToOrigin.includes(summary: "resumo original"))
        var edited = note
        edited.body = "alterado"
        #expect(edited.id == note.id)
        #expect(!returningToOrigin.includes(edited))
        #expect(!returningToOrigin.includes(summary: "resumo original alterado"))
        let onOtherHead = PullRequestDraftTransfer(origin: b, commentReceipts: [commentReceipt],
                                                   summaryReceipts: [summaryReceipt])
        #expect(!onOtherHead.includes(note))
        #expect(!onOtherHead.includes(summary: "resumo original"))
        #expect(PullRequestDraftTransfer.comment(note, from: a) == commentReceipt)
    }

    @Test func buildsGitHubPendingAndPublishedPayloads() throws {
        let drafts = [
            PullRequestDraft(path: "main.go", start: 2, line: 3, side: .right, excerpt: "é", body: "ajuste"),
            PullRequestDraft(path: "removed.go", start: nil, line: 9, side: .left, excerpt: "old", body: "remoção"),
            PullRequestDraft(path: "other.go", start: nil, line: 23, side: nil, excerpt: "call()", body: "fora do diff"),
        ]
        let pending = PullRequestReviewPayload(head: "test", event: nil, summary: "Resumo", drafts: drafts)
        let payload = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(pending)) as? [String: Any])
        #expect(payload["event"] == nil)
        #expect(payload["commit_id"] as? String == "test")
        let comments = try #require(payload["comments"] as? [[String: Any]])
        #expect(comments.count == 2)
        #expect(comments[0]["start_line"] as? Int == 2)
        #expect(comments[0]["start_side"] as? String == "RIGHT")
        #expect(comments[1]["side"] as? String == "LEFT")
        #expect(comments[1]["start_line"] == nil)
        #expect(payload["body"] as? String == "Resumo\n\n**other.go:L23**\n\n> call()\n\nfora do diff")
        let published = PullRequestReviewPayload(head: "test", event: .requestChanges, summary: "Resumo", drafts: drafts)
        #expect(published.event == "REQUEST_CHANGES")
    }

    @Test func draftCompareAndReplacePreservesConcurrentWrite() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("draft.json")
        #expect(try PullRequestDraftStore.read(at: file) == nil)
        let first = Data("first".utf8)
        let next = Data("next".utf8)
        try PullRequestDraftStore.write(first, at: file, replacing: nil)
        #expect(throws: PullRequestError.self) { try PullRequestDraftStore.write(next, at: file, replacing: nil) }
        #expect(try PullRequestDraftStore.read(at: file) == first)
        try PullRequestDraftStore.write(next, at: file, replacing: first)
        #expect(try PullRequestDraftStore.read(at: file) == next)
    }

    @Test func validatesResolvedWorkspaceAndDependencyPaths() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = home.appendingPathComponent("checkout")
        let outside = home.appendingPathComponent("checkout-copy")
        let link = root.appendingPathComponent("external")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        #expect(PullRequestWorktree.contains(root.appendingPathComponent("go.mod"), inside: root))
        #expect(!PullRequestWorktree.contains(outside.appendingPathComponent("go.mod"), inside: root))
        #expect(!PullRequestWorktree.contains(link, inside: root))
    }

    @Test func convertsEncodingAtUnicodeScalarBoundaries() {
        let text = "após🙂 cafe\u{0301}"
        let position = LanguagePosition(line: 17, utf8Column: 9, in: text)
        #expect(position?.character == 6)
        #expect(position?.utf8Column(in: text) == 9)
        #expect(LanguagePosition(line: 0, utf8Column: 6, in: text) == nil)
        #expect(LanguagePosition(line: 0, character: 5).utf8Column(in: text) == nil)
        #expect(LanguagePosition(line: 0, utf8Column: 14, in: text)?.character == 11)
    }
}
