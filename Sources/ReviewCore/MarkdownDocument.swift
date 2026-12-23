import Foundation
import Markdown

public struct ReviewSnapshot: Codable {
    let path: String
    let bytes: Data
    let localImages: [String: String]
    let references: [String: SourceReference]?
    let plainSource: Bool?
    let inlineTitle: String?
    let format: ReviewInput.Format?
    let language: String?
    let firstLine: Int?
    let blocksRemoteImages: Bool?

    init(url: URL, bytes: Data?, inlineTitle: String?, format: ReviewInput.Format,
         language: String?, firstLine: Int?, imageByteLimit: Int, imageRoot: URL? = nil, blocksRemoteImages: Bool? = nil,
         resolve: (String) -> SourceReference?) throws {
        let input = try MarkdownInput(url: url, bytes: bytes)
        let images = ImageLibrary(directory: url.deletingLastPathComponent(), byteLimit: imageByteLimit, root: imageRoot)
        path = inlineTitle == nil ? url.path : "inline:" + url.deletingPathExtension().lastPathComponent
        self.inlineTitle = inlineTitle
        self.bytes = input.bytes
        var embedded: [String: String] = [:]
        var linked: [String: SourceReference] = [:]
        func record(_ raw: String) {
            if linked[raw] == nil, let reference = resolve(raw) { linked[raw] = reference }
        }
        func collect(_ node: Markup) {
            if let image = node as? Image {
                if imageByteLimit > 0, let path = image.source, let data = images.embed(path) { embedded[path] = data }
                return
            }
            if let link = node as? Link {
                if let destination = link.destination { record(destination) }
                return
            }
            if let code = node as? InlineCode { record(code.code) }
            if let text = node as? Text {
                for range in ReferenceSyntax.pathRanges(in: text.string) {
                    record(String(text.string[range]))
                }
            }
            node.children.forEach(collect)
        }
        if format == .markdown {
            collect(input.document)
        } else if format == .text {
            for range in ReferenceSyntax.pathRanges(in: input.source) {
                record(String(input.source[range]))
            }
        }
        localImages = embedded
        references = linked.isEmpty ? nil : linked
        plainSource = nil
        self.format = format == .markdown ? nil : format
        self.language = language
        self.firstLine = firstLine
        self.blocksRemoteImages = blocksRemoteImages
    }

    public var identity: DocumentIdentity {
        DocumentIdentity(path: path, bytes: bytes, title: inlineTitle, format: format,
                         language: language, firstLine: firstLine)
    }

    /// Creates a document entirely from supplied bytes. The identity is an opaque label.
    public init(agentIdentity: String, title: String, text: String, format: ReviewInput.Format, language: String?) {
        path = agentIdentity
        inlineTitle = title
        bytes = Data(text.utf8)
        localImages = [:]
        references = nil
        plainSource = nil
        self.format = format
        self.language = language
        firstLine = nil
        blocksRemoteImages = true
    }

}

public struct MarkdownDocument {
    public struct Section: Identifiable {
        public let id: String
        public let title: String
        public let slug: String
        public let level: Int
    }

    public let identity: DocumentIdentity
    public let html: String
    public let sections: [Section]
    public let codeReviewItems: [CodeReviewItem]
    public let references: [String: SourceReference]
    public let format: ReviewInput.Format
    private let targets: [String: ReviewTarget]

    public init(snapshot: ReviewSnapshot, codeReview: Bool = false, localLinks: Bool = false) throws {
        let url = snapshot.inlineTitle == nil ? URL(fileURLWithPath: snapshot.path) : URL(fileURLWithPath: "/snapshot")
        let input = try MarkdownInput(url: url, bytes: snapshot.bytes)
        format = snapshot.format ?? (snapshot.plainSource == true ? .code : .markdown)
        identity = snapshot.identity
        let renderer = DocumentRenderer(source: input.source, codeReview: codeReview,
                                        references: snapshot.references ?? [:], localLinks: localLinks,
                                        allowsRemoteImages: snapshot.blocksRemoteImages != true,
                                        localImage: { snapshot.localImages[$0] })
        if format == .markdown {
            let metadata = input.frontMatter.map(renderer.renderFrontMatter) ?? ""
            html = metadata + renderer.render(input.document)
        } else {
            html = renderer.sourceText(input.source, format: format, language: snapshot.language,
                                       firstLine: snapshot.firstLine ?? 1)
        }
        targets = renderer.targets
        sections = renderer.sections
        codeReviewItems = renderer.codeReviewItems
        references = snapshot.references ?? [:]
    }

    public func resolve(_ anchors: [CanvasTarget]) -> [ReviewTarget] {
        anchors.compactMap { anchor in
            guard let target = targets[anchor.id] else { return nil }
            return ReviewTarget(
                kind: target.kind, sourceRange: target.sourceRange, sourceExcerpt: target.sourceExcerpt,
                selection: anchor.selection, imageAlt: target.imageAlt
            )
        }
    }
}

private struct MarkdownInput {
    let url: URL
    let bytes: Data
    let source: String
    let frontMatter: YAMLFrontMatter?

    init(url: URL, bytes: Data? = nil) throws {
        self.url = url
        self.bytes = try bytes ?? Data(contentsOf: url)
        guard let source = String(data: self.bytes, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding, userInfo: [NSFilePathErrorKey: url.path])
        }
        self.source = source
        frontMatter = YAMLFrontMatter(source)
    }

    var document: Document {
        // Keep the Markdown AST's line numbers aligned with the original file.
        let markdown = frontMatter.map { String(repeating: "\n", count: $0.endLine) + $0.body } ?? source
        return Document(parsing: markdown, source: url)
    }
}

private struct YAMLFrontMatter {
    let content: Substring
    let excerpt: Substring
    let body: Substring
    let endLine: Int
    let endColumn: Int

    init?(_ source: String) {
        guard source.hasPrefix("---"), let openingEnd = source.firstIndex(where: Self.isLineEnding),
              source[..<openingEnd].trimmingCharacters(in: .whitespaces) == "---" else { return nil }
        let start = source.index(after: openingEnd)
        var lineStart = start
        var lineNumber = 2
        var firstEntry: Substring?

        while lineStart < source.endIndex {
            let newline = source[lineStart...].firstIndex(where: Self.isLineEnding)
            let lineEnd = newline ?? source.endIndex
            let line = source[lineStart..<lineEnd]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if line.first?.isWhitespace == false, trimmed == "---" || trimmed == "..." {
                // An opening rule followed by prose can also form a Setext heading.
                guard let firstEntry, firstEntry.range(
                    of: #"^(?:[\w.-]+|"[^"]+"|'[^']+'):(?:[ \t]|$)"#, options: .regularExpression
                ) != nil else { return nil }
                content = source[start..<lineStart]
                excerpt = source[..<lineEnd]
                body = source[(newline.map { source.index(after: $0) } ?? lineEnd)...]
                endLine = lineNumber
                endColumn = line.utf8.count + 1
                return
            }
            if firstEntry == nil, !trimmed.isEmpty, !trimmed.hasPrefix("#") { firstEntry = line }
            guard let newline else { break }
            lineStart = source.index(after: newline)
            lineNumber += 1
        }
        return nil
    }

    private static func isLineEnding(_ character: Character) -> Bool {
        character == "\n" || character == "\r\n" || character == "\r"
    }
}

private final class DocumentRenderer {
    private let bytes: [UInt8]
    private let lineStarts: [Int]
    private let localImage: (String) -> String?
    private let codeReview: Bool
    private let references: [String: SourceReference]
    private let localLinks: Bool
    private var slugs = MarkdownSectionSlugs()
    private var insideLink = false
    private(set) var targets: [String: ReviewTarget] = [:]
    private(set) var sections: [MarkdownDocument.Section] = []
    private(set) var codeReviewItems: [CodeReviewItem] = []

    private let allowsRemoteImages: Bool

    init(source: String, codeReview: Bool, references: [String: SourceReference], localLinks: Bool,
         allowsRemoteImages: Bool,
         localImage: @escaping (String) -> String?) {
        bytes = Array(source.utf8)
        var offsets = [0]
        for index in bytes.indices {
            if bytes[index] == 10 || (bytes[index] == 13 && (index + 1 == bytes.count || bytes[index + 1] != 10)) {
                offsets.append(index + 1)
            }
        }
        lineStarts = offsets
        self.codeReview = codeReview
        self.references = references
        self.localLinks = localLinks
        self.allowsRemoteImages = allowsRemoteImages
        self.localImage = localImage
    }

    func renderFrontMatter(_ metadata: YAMLFrontMatter) -> String {
        let range = ReviewTarget.SourceRange(start: .init(line: 1, column: 1),
                                             end: .init(line: metadata.endLine, column: metadata.endColumn))
        let target = ReviewTarget(kind: "frontMatter", sourceRange: range, sourceExcerpt: String(metadata.excerpt),
                                  selection: nil, imageAlt: nil)
        let content = """
        <span class="language">Metadados YAML</span><code data-text data-syntax="yaml">\(escape(String(metadata.content)))</code>
        """
        return anchored(target, tag: "pre", content: content)
    }

    func sourceText(_ source: String, format: ReviewInput.Format, language: String?, firstLine: Int) -> String {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        let isCode = format == .code
        let rows = lines.enumerated().map { index, text in
            let line = firstLine + index
            let contents = String(text)
            let id = "a\(targets.count)"
            let sourceRange = ReviewTarget.SourceRange(start: .init(line: line, column: 1),
                                                        end: .init(line: line, column: contents.utf8.count + 1))
            let kind = isCode ? "codeLine" : "textLine"
            targets[id] = ReviewTarget(kind: kind, sourceRange: sourceRange, sourceExcerpt: contents,
                                       selection: nil, imageAlt: nil)
            let gutter = "<span aria-hidden=\"true\" class=\"line-number\">\(line)</span>"
            let value = isCode ? escape(contents) : renderText(contents)
            return """
            <span class="anchor source-line" id="\(id)" data-kind="\(kind)" data-source-line="\(line)">\(gutter)<span data-text>\(value)</span>\(commentButton(id: id, line: line))</span>
            """
        }.joined(separator: "\n")
        if isCode {
            let syntax = escape(language ?? "")
            let label = language.map { "<div class=\"source-language\">\(escape($0))</div>" } ?? ""
            return "\(label)<pre class=\"source-code\"><code data-syntax=\"\(syntax)\" data-numbered>\(rows)</code></pre>"
        }
        return "<div class=\"source-text\">\(rows)</div>"
    }

    func render(_ node: Markup) -> String {
        switch node {
        case let heading as Heading:
            return anchored(heading, tag: "h\(heading.level)", kind: "heading", text: children(heading))
        case let paragraph as Paragraph:
            return anchored(paragraph, tag: "p", kind: "paragraph", text: children(paragraph))
        case let code as CodeBlock:
            if code.language?.lowercased() == "mermaid" {
                let preview = "<div data-diagram hidden></div>"
                let fallback = "<figcaption hidden>Não foi possível renderizar o diagrama Mermaid.</figcaption>"
                return anchored(code, tag: "figure", kind: "mermaid", text: escape(code.code),
                                prefix: preview + fallback, textTag: "pre")
            }
            let language = code.language.map { "<span class=\"language\">\(escape($0))</span>" } ?? ""
            let syntax = code.language.map { " data-syntax=\"\(escape($0))\"" } ?? ""
            return anchored(code, tag: "pre", kind: "code", text: escape(code.code), prefix: language,
                            textTag: "code", textAttributes: syntax)
        case let html as HTMLBlock:
            return anchored(html, tag: "pre", kind: "html", text: escape(html.rawHTML), textTag: "code")
        case is ThematicBreak:
            return anchored(node, tag: "div", kind: "separator", prefix: "<hr>")
        case is BlockQuote:
            return "<blockquote>\(children(node))</blockquote>"
        case let list as OrderedList:
            return "<ol start=\"\(list.startIndex)\">\(children(list))</ol>"
        case is UnorderedList:
            return "<ul>\(children(node))</ul>"
        case let item as ListItem:
            let checkbox = item.checkbox.map {
                "<input type=\"checkbox\" disabled\($0 == .checked ? " checked" : "") aria-label=\"Tarefa\">"
            }
            let content = (checkbox ?? "") + children(item)
            if codeReview, item.parent?.parent is Document,
               let target = sourceTarget(item, kind: "listItem") {
                let id = "finding-\(codeReviewItems.count)"
                let title = (item.child(at: 0) as? Paragraph)?.plainText ?? target.sourceExcerpt
                codeReviewItems.append(CodeReviewItem(anchor: CanvasTarget(id: id, selection: nil),
                                                      target: target, title: title))
                let classes = checkbox == nil ? "anchor" : "anchor task"
                return "<li id=\"\(id)\" class=\"\(classes)\">\(content)</li>"
            }
            return "<li\(checkbox == nil ? "" : " class=\"task\"")>\(content)</li>"
        case is Table:
            return "<div class=\"table-scroll\"><table>\(children(node))</table></div>"
        case is Table.Head:
            return "<thead><tr>\(tableCells(node, tag: "th"))</tr></thead>"
        case is Table.Body:
            return "<tbody>\(children(node))</tbody>"
        case is Table.Row:
            return "<tr>\(tableCells(node, tag: "td"))</tr>"
        case let text as Text:
            return renderText(text.string)
        case is Strong:
            return "<strong>\(children(node))</strong>"
        case is Emphasis:
            return "<em>\(children(node))</em>"
        case is Strikethrough:
            return "<del>\(children(node))</del>"
        case let code as InlineCode:
            let content = "<code>\(escape(code.code))</code>"
            return referenceLink(code.code, content: content) ?? localReference(code.code, content: content) ?? content
        case is SoftBreak:
            return "\n"
        case is LineBreak:
            return "<br>\n"
        case let html as InlineHTML:
            return escape(html.rawHTML)
        case let link as Link:
            insideLink = true
            let label = children(link)
            insideLink = false
            let destination = link.destination ?? ""
            if localLinks, !destination.isEmpty {
                return clickableLink(destination, content: label)
            }
            return referenceLink(destination, content: label)
                ?? "<span class=\"link\" title=\"\(escape(destination))\">\(label)</span>"
        case let image as Image:
            let alt = image.plainText
            let label = alt.isEmpty ? (image.source ?? "Imagem") : alt
            let markup: String
            if let source = image.source.flatMap(imageURL) {
                markup = "<img src=\"\(escape(source))\" alt=\"\(escape(label))\" data-viewer-title=\"\(escape(alt))\" referrerpolicy=\"no-referrer\">"
            } else {
                markup = "<span class=\"image-placeholder\">\(escape(label))</span>"
            }
            return anchored(image, tag: "span", kind: "image", prefix: markup, imageAlt: label)
        default:
            return children(node)
        }
    }

    private func children(_ node: Markup) -> String {
        node.children.map(render).joined()
    }

    private func referenceLink(_ raw: String, content: String) -> String? {
        guard !insideLink, references[raw] != nil else { return nil }
        return clickableLink(raw, content: content)
    }

    private func localReference(_ raw: String, content: String) -> String? {
        guard localLinks, !insideLink,
              let reference = ReferenceSyntax.parse(raw), reference.firstLine != nil,
              LocalMarkdown.supports(URL(fileURLWithPath: reference.path)) else { return nil }
        return clickableLink(raw, content: content)
    }

    private func clickableLink(_ raw: String, content: String) -> String {
        "<a href=\"#\" class=\"link\" data-file-reference=\"\(escape(raw))\" title=\"\(escape(raw))\">\(content)</a>"
    }

    private func renderText(_ value: String) -> String {
        guard !insideLink, localLinks || !references.isEmpty else { return escape(value) }
        var result = ""
        var start = value.startIndex
        for range in ReferenceSyntax.pathRanges(in: value) {
            let raw = String(value[range])
            guard let link = referenceLink(raw, content: escape(raw))
                ?? localReference(raw, content: escape(raw)) else { continue }
            result += escape(String(value[start..<range.lowerBound])) + link
            start = range.upperBound
        }
        return result + escape(String(value[start...]))
    }

    private func tableCells(_ row: Markup, tag: String) -> String {
        let table = (row as? Table.Head)?.parent as? Table ?? row.parent?.parent as? Table
        let alignments = table?.columnAlignments ?? []
        return row.children.enumerated().map { index, cell in
            let alignment = index < alignments.count ? alignments[index] : nil
            let style = alignment.map { " data-align=\"\($0)\"" } ?? ""
            return anchored(cell, tag: tag, kind: "tableCell", text: children(cell), attributes: style)
        }.joined()
    }

    private func anchored(
        _ node: Markup, tag: String, kind: String, text: String? = nil, prefix: String = "",
        textTag: String = "span", imageAlt: String? = nil, attributes: String = "", textAttributes: String = ""
    ) -> String {
        let content = prefix + (text.map { "<\(textTag) data-text\(textAttributes)>\($0)</\(textTag)>" } ?? "")
        guard let target = sourceTarget(node, kind: kind, imageAlt: imageAlt) else {
            return "<\(tag)\(attributes)>\(content)</\(tag)>"
        }
        return anchored(target, tag: tag, content: content, attributes: attributes, heading: node as? Heading)
    }

    private func anchored(
        _ target: ReviewTarget, tag: String, content: String, attributes: String = "", heading: Heading? = nil
    ) -> String {
        let id = "a\(targets.count)"
        targets[id] = target
        if let heading {
            let title = sectionTitle(heading).trimmingCharacters(in: .whitespacesAndNewlines)
            sections.append(.init(id: id, title: title.isEmpty ? "Título sem texto" : title,
                                  slug: slugs.next(for: title), level: heading.level))
        }
        let line = target.sourceRange.start.line
        let button = insideLink ? "" : commentButton(id: id, line: line)
        return "<\(tag) id=\"\(id)\" class=\"anchor\" data-kind=\"\(target.kind)\" data-source-line=\"\(line)\"\(attributes)>\(content)\(button)</\(tag)>"
    }

    private func sectionTitle(_ node: Markup) -> String {
        switch node {
        case let code as InlineCode: return code.code
        case is LineBreak: return " "
        case let inline as InlineMarkup where node.childCount == 0: return inline.plainText
        default: return node.children.map(sectionTitle).joined()
        }
    }

    private func commentButton(id: String, line: Int) -> String {
        """
        <button type="button" class="anchor-button" aria-label="Comentar elemento na linha \(line)" title="Comentar elemento na linha \(line)" data-target="\(id)"></button>
        """
    }

    private func sourceTarget(_ node: Markup, kind: String, imageAlt: String? = nil) -> ReviewTarget? {
        guard let range = node.range,
              let lower = byteOffset(range.lowerBound), let upper = byteOffset(range.upperBound),
              lower <= upper else { return nil }
        let sourceRange = ReviewTarget.SourceRange(
            start: .init(line: range.lowerBound.line, column: range.lowerBound.column),
            end: .init(line: range.upperBound.line, column: range.upperBound.column)
        )
        let excerpt = String(decoding: bytes[lower..<upper], as: UTF8.self)
        return ReviewTarget(
            kind: kind, sourceRange: sourceRange, sourceExcerpt: excerpt, selection: nil, imageAlt: imageAlt
        )
    }

    private func byteOffset(_ location: SourceLocation) -> Int? {
        let line = location.line - 1
        guard lineStarts.indices.contains(line), location.column > 0 else { return nil }
        let limit = line + 1 < lineStarts.count ? lineStarts[line + 1] : bytes.count
        return min(lineStarts[line] + location.column - 1, limit)
    }

    private func imageURL(_ source: String) -> String? {
        if allowsRemoteImages, let url = URL(string: source), url.scheme?.lowercased() == "https", url.host != nil {
            return url.absoluteString
        }
        return localImage(source)
    }

    private func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}

private final class ImageLibrary {
    private let directory: URL
    private let readerRoot: URL?
    private let byteLimit: Int
    private var imageCache: [URL: String] = [:]
    private var embeddedImageBytes = 0

    init(directory: URL, byteLimit: Int, root: URL?) {
        self.directory = root == nil ? directory.resolvingSymlinksInPath().standardizedFileURL : directory
        self.readerRoot = root
        self.byteLimit = byteLimit
    }

    func embed(_ source: String) -> String? {
        guard byteLimit > 0, let relative = URLComponents(string: source), relative.scheme == nil, relative.host == nil,
              !relative.path.hasPrefix("/"), !relative.path.isEmpty else { return nil }
        let candidate = directory.appendingPathComponent(relative.path)
        let file = readerRoot == nil ? candidate.standardizedFileURL.resolvingSymlinksInPath()
            : LocalMarkdown.canonical(candidate)
        guard file.pathComponents.starts(with: (readerRoot ?? directory).pathComponents) else { return nil }
        if let cached = imageCache[file] { return cached }
        let types = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg",
                     "gif": "image/gif", "webp": "image/webp", "svg": "image/svg+xml"]
        guard let mime = types[file.pathExtension.lowercased()],
              let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize,
              size <= 8_000_000, embeddedImageBytes + size <= byteLimit,
              let data = try? Data(contentsOf: file), data.count == size else { return nil }
        embeddedImageBytes += size
        let encoded = "data:\(mime);base64,\(data.base64EncodedString())"
        imageCache[file] = encoded
        return encoded
    }

}
