import Foundation

public struct SourceReference: Codable, Equatable {
    public let path: String
    public let firstLine: Int?
    public let lastLine: Int?

    public init(path: String, firstLine: Int?, lastLine: Int?) {
        self.path = path
        self.firstLine = firstLine
        self.lastLine = lastLine
    }
}

enum ReferenceSyntax {
    private static let plainPath = try? NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_./:@])(?:(?:\.{1,2}/|/)?(?:[\p{L}\p{N}_@.-]+/)+[\p{L}\p{N}_@.-]*[\p{L}\p{N}_@-]|[\p{L}\p{N}_@-][\p{L}\p{N}_@.-]*\.[\p{L}\p{N}]+)(?:#L\d+(?:-L?\d+)?|:\d+(?:-\d+|:\d+)?)?(?![\p{L}\p{N}_/@])"#
    )

    static func pathRanges(in value: String) -> [Range<String.Index>] {
        plainPath?.matches(in: value, range: NSRange(value.startIndex..., in: value))
            .compactMap { Range($0.range, in: value) } ?? []
    }

    static func parse(_ raw: String) -> SourceReference? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let locator = value.wholeMatch(of: #/(.+?)(?:\#L(\d+)(?:-L?(\d+))?|:(\d+)(?:-(\d+)|:\d+)?)/#)
        let rawPath = locator.map { String($0.1) }
            ?? String(value.prefix(while: { $0 != "#" }))
        let localPath: String?
        if rawPath.hasPrefix("file://"), let url = URLComponents(string: rawPath),
           (url.host?.isEmpty != false || url.host == "localhost"),
           url.user == nil, url.password == nil, url.port == nil {
            localPath = url.path
        } else {
            localPath = rawPath.removingPercentEncoding
        }
        guard let path = localPath, !path.isEmpty,
              !path.contains(":"), !path.hasPrefix("//"),
              !path.contains(where: \.isNewline), !path.utf8.contains(0) else { return nil }
        let first = locator.flatMap { ($0.2 ?? $0.4).flatMap { Int($0) } }
        let last = locator.flatMap { ($0.3 ?? $0.5).flatMap { Int($0) } }
        return SourceReference(path: path, firstLine: first, lastLine: last)
    }
}

public extension ReviewRequest {
    init(authorizedFiles: [URL], mode: ReviewInput.Mode) throws {
        guard !authorizedFiles.isEmpty else { throw ReviewInputError.empty }
        let snapshots = try authorizedFiles.map { url in
            let document = ReviewInput(url: url, mode: mode)
            return try ReviewSnapshot(url: url, bytes: nil, inlineTitle: nil, format: document.format,
                                      language: document.language, firstLine: nil, imageByteLimit: 0,
                                      blocksRemoteImages: true) { _ in nil }
        }
        self.init(snapshots: mode == .review ? snapshots : [], readingFiles: mode == .reading ? snapshots : [])
    }

    init(urls: [URL], codeReview: Bool = false, sourceRoot: URL? = nil) throws {
        try self.init(documents: urls.map { ReviewInput(url: $0) }, codeReview: codeReview, sourceRoot: sourceRoot)
    }

    init(documents: [ReviewInput], codeReview: Bool = false, sourceRoot: URL? = nil,
         resolveInlineReferences: Bool = true, interaction: ReviewInteraction? = nil,
         live: LiveReview.Configuration? = nil) throws {
        let urls = documents.compactMap(\.url)
        guard !documents.isEmpty || interaction != nil else { throw ReviewInputError.empty }
        guard Set(urls.map { $0.resolvingSymlinksInPath().standardizedFileURL }).count == urls.count else {
            throw ReviewInputError.duplicatePath
        }
        for url in urls {
            guard (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: url.path])
            }
        }
        var collector = RelatedFileCollector(urls: urls, sourceRoot: sourceRoot)
        var snapshots: [ReviewSnapshot] = []
        var readingFiles: [ReviewSnapshot] = []
        for document in documents {
            let base = sourceRoot ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            let url = document.url ?? base.appendingPathComponent(UUID().uuidString + ".md")
            let root = collector.root(for: url)
            let snapshot = try collector.snapshot(url: url, root: root, related: false,
                                                  bytes: document.text.map { Data($0.utf8) }, title: document.title,
                                                  format: document.format, language: document.language,
                                                  firstLine: document.firstLine,
                                                  resolveLocalFiles: document.url != nil || resolveInlineReferences)
            if document.mode == .reading {
                readingFiles.append(snapshot)
            } else {
                snapshots.append(snapshot)
            }
        }
        var relatedFiles: [ReviewSnapshot] = []
        var index = 0
        while index < collector.pending.count {
            let file = collector.pending[index]
            let input = ReviewInput(url: file.url)
            relatedFiles.append(try collector.snapshot(url: file.url, root: file.root, related: true,
                                                       bytes: file.bytes, format: input.format, language: input.language))
            index += 1
        }
        self.init(snapshots: snapshots, codeReview: codeReview && !snapshots.isEmpty,
                  relatedFiles: relatedFiles, readingFiles: readingFiles, interaction: interaction, live: live)
    }
}

private struct RelatedFileCollector {
    struct PendingFile {
        let url: URL
        let root: URL
        let bytes: Data
    }

    let sourceRoot: URL?
    private var paths: [URL: String]
    private var missing: Set<URL> = []
    private var budget = 12_000_000
    private(set) var pending: [PendingFile] = []

    init(urls: [URL], sourceRoot: URL?) {
        self.sourceRoot = sourceRoot.map { $0.resolvingSymlinksInPath().standardizedFileURL }
        paths = Dictionary(urls.map { ($0.resolvingSymlinksInPath().standardizedFileURL, $0.path) },
                           uniquingKeysWith: { first, _ in first })
    }

    func root(for url: URL) -> URL {
        if let sourceRoot { return sourceRoot }
        let parent = url.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent()
        var current = parent
        while current.path != "/" {
            if FileManager.default.fileExists(atPath: current.appendingPathComponent(".git").path) {
                return current
            }
            current.deleteLastPathComponent()
        }
        return parent
    }

    mutating func snapshot(url: URL, root: URL, related: Bool, bytes: Data? = nil,
                           title: String? = nil, format: ReviewInput.Format, language: String?,
                           firstLine: Int? = nil, resolveLocalFiles: Bool = true) throws -> ReviewSnapshot {
        return try ReviewSnapshot(url: url, bytes: bytes, inlineTitle: title, format: format,
                                  language: language, firstLine: firstLine,
                                  imageByteLimit: resolveLocalFiles ? (related ? 512_000 : 24_000_000) : 0) { raw in
            resolveLocalFiles ? resolve(raw, from: url, inside: root) : nil
        }
    }

    private mutating func resolve(_ raw: String, from document: URL, inside root: URL) -> SourceReference? {
        guard let target = ReferenceSyntax.parse(raw) else { return nil }
        let candidates = target.path.hasPrefix("/") ? [URL(fileURLWithPath: target.path)] : [
            document.deletingLastPathComponent().appendingPathComponent(target.path),
            root.appendingPathComponent(target.path)
        ]
        for candidate in candidates {
            let url = candidate.standardizedFileURL.resolvingSymlinksInPath()
            guard url.pathComponents.starts(with: root.pathComponents),
                  !url.pathComponents.dropFirst(root.pathComponents.count).contains(where: { $0.hasPrefix(".") }),
                  !missing.contains(url) else { continue }
            if paths[url] == nil {
                guard pending.count < 60, budget > 0 else { continue }
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      values.isRegularFile == true, let size = values.fileSize, size <= min(1_000_000, budget),
                      let bytes = try? Data(contentsOf: url), bytes.count == size, !bytes.contains(0),
                      String(data: bytes, encoding: .utf8) != nil else {
                    missing.insert(url)
                    continue
                }
                pending.append(PendingFile(url: url, root: root, bytes: bytes))
                paths[url] = url.path
                budget -= size
            }
            if let path = paths[url] {
                return SourceReference(path: path, firstLine: target.firstLine, lastLine: target.lastLine)
            }
        }
        return nil
    }
}
