import Darwin
import Foundation

public struct LocalMarkdown {
    public struct Node: Identifiable {
        public let url: URL
        public let children: [Node]?
        public var id: URL { url }

        var firstFile: URL { children?.first?.firstFile ?? url }
    }

    public enum Destination {
        case document(URL, section: String?, firstLine: Int?, lastLine: Int?)
        case browser(URL)
        case outside(URL, fragment: String?)
    }

    public enum Failure: LocalizedError {
        case destinationMissing, unsupportedLink, sectionMissing, folderAuthorizationRequired

        public var errorDescription: String? {
            switch self {
            case .destinationMissing: "O arquivo Markdown de destino não foi encontrado."
            case .unsupportedLink: "Este tipo de link não pode ser aberto."
            case .folderAuthorizationRequired: "Use Abrir pasta ou arquivo… para autorizar a pasta e acessar referências ou anotações locais."
            case .sectionMissing: "A seção de destino não foi encontrada."
            }
        }
    }

    private let requiresFolderAuthorization: Bool
    public var permitsNotes: Bool { !requiresFolderAuthorization || root != nil }
    public let root: URL?
    public let nodes: [Node]
    public let initialFile: URL?

    public static func supports(_ url: URL) -> Bool {
        ["md", "markdown", "mdown"].contains(url.pathExtension.lowercased())
    }

    public static func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    public init(folder: URL, restrictToAuthorizedFiles: Bool = false) throws {
        requiresFolderAuthorization = restrictToAuthorizedFiles
        let root = Self.canonical(folder)
        self.root = root
        nodes = try Self.enumerate(root)
        initialFile = Self.landing(in: root, files: nodes.filter { $0.children == nil }.map(\.url))
            ?? nodes.first?.firstFile
    }

    public init(files: [URL], restrictToAuthorizedFiles: Bool = false) {
        requiresFolderAuthorization = restrictToAuthorizedFiles
        root = nil
        var seen = Set<URL>()
        let files = files.map(Self.canonical).filter { seen.insert($0).inserted }
        nodes = files.map { Node(url: $0, children: nil) }
        initialFile = files.first
    }

    public func boundary(for file: URL) -> URL { root ?? file.deletingLastPathComponent() }

    public func read(_ file: URL) throws -> MarkdownDocument {
        let resolved = Self.canonical(file)
        if !permitsNotes, !nodes.contains(where: { $0.url == resolved }) { throw Failure.folderAuthorizationRequired }
        guard Self.contains(resolved, in: boundary(for: file)),
              Self.isMarkdownFile(resolved) else { throw Failure.destinationMissing }
        let snapshot = try ReviewSnapshot(url: resolved, bytes: nil, inlineTitle: nil, format: .markdown,
                                          language: nil, firstLine: nil, imageByteLimit: permitsNotes ? 24_000_000 : 0,
                                          imageRoot: boundary(for: file), blocksRemoteImages: requiresFolderAuthorization) { _ in nil }
        return try MarkdownDocument(snapshot: snapshot, localLinks: true)
    }

    public func resolve(_ raw: String, from file: URL) throws -> Destination {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let components = value.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let rawPath = components.first.map(String.init) ?? ""
        let fragment = components.count == 2 ? components[1].removingPercentEncoding : nil
        if components.count == 2 && fragment == nil { throw Failure.unsupportedLink }
        if rawPath.hasPrefix("//") { throw Failure.unsupportedLink }
        // Section-only line links use the current file as their path.
        let reference = ReferenceSyntax.parse(rawPath.isEmpty ? file.lastPathComponent + value : value)
        let line = reference?.firstLine
        let isLocalLine = line != nil && reference.map { Self.supports(URL(fileURLWithPath: $0.path)) } == true
        if !isLocalLine, let scheme = value.prefix(while: { $0 != "/" && $0 != "#" }).firstIndex(of: ":"),
           value[..<scheme].wholeMatch(of: #/[A-Za-z][A-Za-z0-9+.-]*/#) != nil {
            let scheme = value[..<scheme].lowercased()
            guard ["http", "https"].contains(scheme), let url = URL(string: value), url.host != nil else {
                throw Failure.unsupportedLink
            }
            return .browser(url)
        }

        guard let path = isLocalLine && !rawPath.isEmpty ? reference?.path : rawPath.removingPercentEncoding,
              !path.utf8.contains(0), !path.contains(where: \.isNewline),
              !path.hasPrefix("//") else { throw Failure.unsupportedLink }

        let candidate = path.isEmpty ? file : path.hasPrefix("/")
            ? URL(fileURLWithPath: path)
            : file.deletingLastPathComponent().appendingPathComponent(path)
        let resolved = Self.canonical(candidate)
        let target: URL
        if !permitsNotes {
            guard nodes.contains(where: { $0.url == resolved }) else { throw Failure.folderAuthorizationRequired }
            guard Self.isMarkdownFile(resolved) else { throw Failure.destinationMissing }
            target = resolved
        } else {
            let boundary = boundary(for: file)
            let externalFragment: String?
            if isLocalLine, let line {
                let end = reference?.lastLine.map { "-L\($0)" } ?? ""
                externalFragment = "L\(line)\(end)"
            } else {
                externalFragment = fragment
            }
            if !Self.contains(resolved, in: boundary) {
                if requiresFolderAuthorization { throw Failure.folderAuthorizationRequired }
                return .outside(resolved, fragment: externalFragment)
            }
            target = try localFile(at: resolved)
            if !Self.contains(target, in: boundary) {
                if requiresFolderAuthorization { throw Failure.folderAuthorizationRequired }
                return .outside(target, fragment: externalFragment)
            }
        }
        return .document(target, section: isLocalLine ? nil : fragment,
                         firstLine: isLocalLine ? line : nil, lastLine: isLocalLine ? reference?.lastLine : nil)
    }

    public func localFile(at url: URL) throws -> URL {
        let resolved = Self.canonical(url)
        if Self.isMarkdownFile(resolved) { return resolved }
        if Self.isFolder(resolved), let landing = Self.landing(in: resolved) {
            let file = Self.canonical(landing)
            if Self.isMarkdownFile(file) { return file }
        }
        throw Failure.destinationMissing
    }

    public static func contains(_ file: URL, in root: URL) -> Bool {
        file.pathComponents.starts(with: root.pathComponents)
    }

    static func canonical(_ url: URL) -> URL {
        // Foundation can rewrite the /private/var alias differently for a
        // URL built by enumeration and one entered manually. Use the filesystem's
        // real path so both have identical containment and identity semantics.
        if let path = realpath(url.path, nil) {
            defer { free(path) }
            return URL(fileURLWithPath: String(cString: path))
        }
        let parent = url.deletingLastPathComponent()
        guard parent.path != url.path, !parent.path.isEmpty else { return url.standardizedFileURL }
        return canonical(parent).appendingPathComponent(url.lastPathComponent).standardizedFileURL
    }

    private static func isMarkdownFile(_ url: URL) -> Bool {
        supports(url) && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    private static func landing(in folder: URL, files: [URL]? = nil) -> URL? {
        let candidates = files ?? ((try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        )) ?? [])
        return ["readme.md", "index.md"].lazy.compactMap { name in
            candidates.sorted { $0.lastPathComponent < $1.lastPathComponent }
                .first { $0.lastPathComponent.lowercased() == name && isMarkdownFile(canonical($0)) }
        }.first
    }

    private static func enumerate(_ folder: URL) throws -> [Node] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isHiddenKey, .isPackageKey, .isSymbolicLinkKey, .isRegularFileKey]
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                               options: [.skipsHiddenFiles])
        return urls.compactMap { url -> Node? in
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isSymbolicLink != true, values.isHidden != true, values.isPackage != true else { return nil }
            if values.isDirectory == true {
                guard let children = try? enumerate(url), !children.isEmpty else { return nil }
                return Node(url: url, children: children)
            }
            return values.isRegularFile == true && supports(url) ? Node(url: url, children: nil) : nil
        }.sorted { left, right in
            if (left.children != nil) != (right.children != nil) { return left.children != nil }
            let a = left.url.lastPathComponent
            let b = right.url.lastPathComponent
            let order = a.localizedStandardCompare(b)
            return order == .orderedSame ? a < b : order == .orderedAscending
        }
    }
}

public struct MarkdownSectionSlugs {
    private var used = Set<String>()

    public init() {}

    public mutating func next(for title: String) -> String {
        let base = title.precomposedStringWithCanonicalMapping.lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: #"[^\p{L}\p{M}\p{N}\p{Pc}-]"#, with: "", options: .regularExpression)
        var slug = base
        var suffix = 0
        while !used.insert(slug).inserted {
            suffix += 1
            slug = "\(base)-\(suffix)"
        }
        return slug
    }
}
