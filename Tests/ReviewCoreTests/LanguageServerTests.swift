import Foundation
import Testing
@testable import ReviewCore

struct LanguageServerTests {
    @Test func registersMockProviderAndRoundTripsStdio() async throws {
        guard ReviewTool.find("ruby") != nil else { return }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent("server.rb")
        try """
        require 'json'
        STDOUT.binmode
        STDIN.binmode
        STDOUT.sync = true
        loop do
          header = STDIN.gets
          break unless header
          size = header.split(':', 2).last.to_i
          while (line = STDIN.gets); break if line == "\\r\\n"; end
          msg = JSON.parse(STDIN.read(size))
          case msg['method']
          when 'initialize'
            result = {'capabilities' => {'definitionProvider' => true, 'hoverProvider' => false}}
          when 'textDocument/definition'
            result = msg['params']
          when 'exit'
            break
          when 'shutdown'
            result = nil
          else
            next
          end
          reply = JSON.generate({'jsonrpc'=>'2.0','id'=>msg['id'],'result'=>result})
          STDOUT.write("Content-Length: #{reply.bytesize}\\r\\n\\r\\n#{reply}")
        end
        """
            .write(to: script, atomically: true, encoding: .utf8)
        let spec = LanguageServerSpec(languageID: "fixture", extensions: ["fixture"], markers: ["fixture.toml"],
                                      command: "ruby", arguments: [script.path], help: "ruby")
        let registry = LanguageServerRegistry(specs: LanguageServerRegistry.standard.specs + [spec])
        #expect(registry.provider(paths: ["folder/main.fixture"])?.languageID == "fixture")
        #expect(registry.provider(paths: ["project/go.work"])?.languageID == "go")
        let server = try LanguageServer(spec: spec, root: root)
        do {
            try await server.initialize()
            #expect(await server.features == [.definition])
            let source = root.appendingPathComponent("main.fixture")
            try await server.open(source, text: "exemplo🙂")
            let response = try await server.request(LanguageFeature.definition.method, params: .object(["fixture": .string("é🙂")]))
            #expect(response["fixture"]?.string == "é🙂")
            await #expect(throws: PullRequestError.self) {
                try await server.request("missing", timeout: .milliseconds(70))
            }
            await server.close(source)
            await server.stop()
        } catch {
            await server.stop()
            throw error
        }
    }

    @Test func blockedChildDoesNotBlockRequestDeadlineOrShutdown() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let spec = LanguageServerSpec(languageID: "fixture", extensions: ["fixture"], markers: [],
                                      command: "sleep", arguments: ["20"], help: "sleep")
        let server = try LanguageServer(spec: spec, root: root)
        let start = ContinuousClock.now
        let payload = LanguageValue.string(String(repeating: "a", count: 1024 * 1024))
        await #expect(throws: PullRequestError.self) {
            try await server.request("fixture/request", params: payload, timeout: .milliseconds(100))
        }
        #expect(start.duration(to: .now) < .seconds(1))
        let request = Task { try await server.request("fixture/cancel", params: payload) }
        try await Task.sleep(for: .milliseconds(50))
        request.cancel()
        await #expect(throws: CancellationError.self) { try await request.value }
        await server.stop()
        #expect(start.duration(to: .now) < .seconds(4))
    }
}
