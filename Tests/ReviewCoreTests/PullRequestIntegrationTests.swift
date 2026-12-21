import Foundation
import Testing
@testable import ReviewCore

struct PullRequestIntegrationTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MARKDOWN_REVIEW_PR_TEST_LINK"] != nil))
    func readsFixtureAndUsesGoLanguageServer() async throws {
        let env = ProcessInfo.processInfo.environment
        let id = try PullRequestID(link: #require(env["MARKDOWN_REVIEW_PR_TEST_LINK"]))
        let project = try URL(fileURLWithPath: #require(env["MARKDOWN_REVIEW_PR_TEST_ROOT"]), isDirectory: true)
        let git = try #require(ReviewTool.find("git"))
        let before = try ReviewTool.run(git, ["status", "--porcelain", "--branch"], directory: project)
        let client = try PullRequestGitHub(id: id)
        let metadata = try client.metadata()
        let worktree = try PullRequestWorktree(project: project, github: client, metadata: metadata)
        defer { try? worktree.close() }
        let head = try ReviewTool.run(git, ["rev-parse", "HEAD"], directory: worktree.root)
        #expect(String(decoding: head, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == metadata.head.sha)
        #expect(!(try client.files()).isEmpty)
        let threads = try client.threads()
        #expect(threads.contains { $0.resolved })
        #expect(threads.contains { !$0.resolved })
        let paths = try worktree.paths()
        let spec = try #require(LanguageServerRegistry.standard.provider(paths: paths))
        let server = try LanguageServer(spec: spec, root: worktree.root)
        do {
            try await server.initialize()
            #expect(await server.features.contains(.definition))
            let path = try #require(paths.first { $0.hasSuffix(".go") && !$0.hasSuffix("_test.go") })
            let source = try worktree.file(path)
            let text = try String(contentsOf: source, encoding: .utf8)
            try await server.open(source, text: text)
            let symbols = try await server.request("textDocument/documentSymbol",
                params: .object(["textDocument": .object(["uri": .string(source.absoluteString)])]))
            #expect(!(symbols.array ?? []).isEmpty)
            await server.stop()
        } catch {
            await server.stop()
            throw error
        }
        try worktree.close()
        #expect(!FileManager.default.fileExists(atPath: worktree.root.path))
        #expect(try ReviewTool.run(git, ["status", "--porcelain", "--branch"], directory: project) == before)
    }
}
