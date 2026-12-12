import Foundation
import Markdown

public struct ReviewSnapshot: Codable {
    let path: String
    let bytes: Data
    let localImages: [String: String]

    public init(url: URL) throws {
        let input = try MarkdownInput(url: url)
        let images = ImageLibrary(directory: url.deletingLastPathComponent())
        path = url.path
        bytes = input.bytes
        var embedded: [String: String] = [:]
        func collect(_ node: Markup) {
            if let path = (node as? Image)?.source, let data = images.embed(path) {
                embedded[path] = data
            }
            node.children.forEach(collect)
        }
        collect(input.document)
        localImages = embedded
    }
}

public struct MarkdownDocument {
    public let identity: DocumentIdentity
    public let html: String
    private let targets: [String: ReviewTarget]

    public init(url: URL) throws {
        let input = try MarkdownInput(url: url)
        let images = ImageLibrary(directory: url.deletingLastPathComponent())
        self.init(input: input, localImage: images.embed)
    }

    public init(snapshot: ReviewSnapshot) throws {
        let url = URL(fileURLWithPath: snapshot.path)
        let input = try MarkdownInput(url: url, bytes: snapshot.bytes)
        self.init(input: input, localImage: { snapshot.localImages[$0] })
    }

    private init(input: MarkdownInput, localImage: @escaping (String) -> String?) {
        identity = DocumentIdentity(url: input.url, bytes: input.bytes)
        let renderer = DocumentRenderer(source: input.source, localImage: localImage)
        html = renderer.render(input.document)
        targets = renderer.targets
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

    init(url: URL, bytes: Data? = nil) throws {
        self.url = url
        self.bytes = try bytes ?? Data(contentsOf: url)
        guard let source = String(data: self.bytes, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding, userInfo: [NSFilePathErrorKey: url.path])
        }
        self.source = source
    }

    var document: Document { Document(parsing: source, source: url) }
}

private final class DocumentRenderer {
    private let bytes: [UInt8]
    private let lineStarts: [Int]
    private let localImage: (String) -> String?
    private(set) var targets: [String: ReviewTarget] = [:]

    init(source: String, localImage: @escaping (String) -> String?) {
        bytes = Array(source.utf8)
        var offsets = [0]
        for index in bytes.indices {
            if bytes[index] == 10 || (bytes[index] == 13 && (index + 1 == bytes.count || bytes[index + 1] != 10)) {
                offsets.append(index + 1)
            }
        }
        lineStarts = offsets
        self.localImage = localImage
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
            return anchored(code, tag: "pre", kind: "code", text: escape(code.code), prefix: language, textTag: "code")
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
            return "<li\(checkbox == nil ? "" : " class=\"task\"")>\(checkbox ?? "")\(children(item))</li>"
        case is Table:
            return "<div class=\"table-scroll\"><table>\(children(node))</table></div>"
        case is Table.Head:
            return "<thead><tr>\(tableCells(node, tag: "th"))</tr></thead>"
        case is Table.Body:
            return "<tbody>\(children(node))</tbody>"
        case is Table.Row:
            return "<tr>\(tableCells(node, tag: "td"))</tr>"
        case let text as Text:
            return escape(text.string)
        case is Strong:
            return "<strong>\(children(node))</strong>"
        case is Emphasis:
            return "<em>\(children(node))</em>"
        case is Strikethrough:
            return "<del>\(children(node))</del>"
        case let code as InlineCode:
            return "<code>\(escape(code.code))</code>"
        case is SoftBreak:
            return "\n"
        case is LineBreak:
            return "<br>\n"
        case let html as InlineHTML:
            return escape(html.rawHTML)
        case let link as Link:
            return "<span class=\"link\" title=\"\(escape(link.destination ?? ""))\">\(children(link))</span>"
        case let image as Image:
            let alt = image.plainText
            let label = alt.isEmpty ? (image.source ?? "Imagem") : alt
            let markup: String
            if let source = image.source.flatMap(imageURL) {
                markup = "<img src=\"\(escape(source))\" alt=\"\(escape(label))\" referrerpolicy=\"no-referrer\">"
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
        textTag: String = "span", imageAlt: String? = nil, attributes: String = ""
    ) -> String {
        let content = prefix + (text.map { "<\(textTag) data-text>\($0)</\(textTag)>" } ?? "")
        guard let range = node.range,
              let lower = byteOffset(range.lowerBound), let upper = byteOffset(range.upperBound),
              lower <= upper else {
            return "<\(tag)\(attributes)>\(content)</\(tag)>"
        }
        let id = "a\(targets.count)"
        let sourceRange = ReviewTarget.SourceRange(
            start: .init(line: range.lowerBound.line, column: range.lowerBound.column),
            end: .init(line: range.upperBound.line, column: range.upperBound.column)
        )
        let excerpt = String(decoding: bytes[lower..<upper], as: UTF8.self)
        targets[id] = ReviewTarget(
            kind: kind, sourceRange: sourceRange, sourceExcerpt: excerpt, selection: nil, imageAlt: imageAlt
        )
        return """
        <\(tag) id="\(id)" class="anchor" data-kind="\(kind)"\(attributes)>\(content)<button type="button" class="anchor-button" aria-label="Comentar elemento na linha \(range.lowerBound.line)" title="Comentar elemento na linha \(range.lowerBound.line)" data-target="\(id)"></button></\(tag)>
        """
    }

    private func byteOffset(_ location: SourceLocation) -> Int? {
        let line = location.line - 1
        guard lineStarts.indices.contains(line), location.column > 0 else { return nil }
        let limit = line + 1 < lineStarts.count ? lineStarts[line + 1] : bytes.count
        return min(lineStarts[line] + location.column - 1, limit)
    }

    private func imageURL(_ source: String) -> String? {
        if let url = URL(string: source), url.scheme?.lowercased() == "https", url.host != nil {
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
    private var imageCache: [URL: String] = [:]
    private var embeddedImageBytes = 0

    init(directory: URL) {
        self.directory = directory.resolvingSymlinksInPath().standardizedFileURL
    }

    func embed(_ source: String) -> String? {
        guard let relative = URLComponents(string: source), relative.scheme == nil, relative.host == nil,
              !relative.path.hasPrefix("/"), !relative.path.isEmpty else { return nil }
        let file = directory.appendingPathComponent(relative.path).standardizedFileURL.resolvingSymlinksInPath()
        guard file.pathComponents.starts(with: directory.pathComponents) else { return nil }
        if let cached = imageCache[file] { return cached }
        let types = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg",
                     "gif": "image/gif", "webp": "image/webp", "svg": "image/svg+xml"]
        guard let mime = types[file.pathExtension.lowercased()],
              let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize,
              size <= 8_000_000, embeddedImageBytes + size <= 24_000_000,
              let data = try? Data(contentsOf: file), data.count == size else { return nil }
        embeddedImageBytes += size
        let encoded = "data:\(mime);base64,\(data.base64EncodedString())"
        imageCache[file] = encoded
        return encoded
    }

}
