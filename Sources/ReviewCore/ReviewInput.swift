import Foundation

public struct ReviewInput: Decodable {
    public enum Mode: String, Decodable { case review, reading }
    public enum Format: String, Codable { case markdown, text, code }

    let url: URL?
    let text: String?
    let title: String?
    let format: Format
    let language: String?
    let firstLine: Int?
    public let mode: Mode

    public init(url: URL, mode: Mode = .review, format: Format? = nil, language: String? = nil) {
        self.url = url
        text = nil
        title = nil
        self.mode = mode
        let inferred = Self.language(for: url.lastPathComponent)
        self.format = format ?? ((language ?? inferred) != nil ? .code : Self.fileFormat(url))
        self.language = self.format == .code ? Self.normalizedLanguage(language ?? inferred) : nil
        firstLine = nil
    }

    public init(text: String, title: String, mode: Mode = .review, format: Format? = nil,
                language: String? = nil, firstLine: Int? = nil) throws {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !title.contains(where: \.isNewline),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ReviewInputError.emptyText
        }
        self.title = title
        self.text = text
        self.mode = mode
        url = nil
        let selectedFormat = format ?? (language == nil ? .markdown : .code)
        self.format = selectedFormat
        guard firstLine.map({ (1...1_000_000_000).contains($0) && selectedFormat != .markdown }) ?? true else {
            throw ReviewInputError.invalidFirstLine
        }
        self.firstLine = firstLine
        self.language = self.format == .code ? Self.normalizedLanguage(language ?? Self.language(for: title)) : nil
    }

    private enum CodingKeys: String, CodingKey { case path, text, title, mode, format, language, firstLine }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let mode = try container.decodeIfPresent(Mode.self, forKey: .mode) ?? .review
        let path = try container.decodeIfPresent(String.self, forKey: .path)
        let text = try container.decodeIfPresent(String.self, forKey: .text)
        let format = try container.decodeIfPresent(Format.self, forKey: .format)
        let language = try container.decodeIfPresent(String.self, forKey: .language)
        let firstLine = try container.decodeIfPresent(Int.self, forKey: .firstLine)
        guard language == nil || format == nil || format == .code else { throw ReviewInputError.invalidLanguage }
        switch (path, text) {
        case let (path?, nil) where !path.isEmpty:
            guard firstLine == nil else { throw ReviewInputError.invalidFirstLine }
            self.init(url: URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL,
                      mode: mode, format: format, language: language)
        case let (nil, text?):
            let title = try container.decode(String.self, forKey: .title)
            try self.init(text: text, title: title, mode: mode, format: format, language: language, firstLine: firstLine)
        default:
            throw ReviewInputError.invalidDocument
        }
    }

    private static func fileFormat(_ url: URL) -> Format {
        ["md", "mdown", "markdown"].contains(url.pathExtension.lowercased()) ? .markdown : .text
    }

    private static func normalizedLanguage(_ value: String?) -> String? {
        guard let language = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !language.isEmpty else { return nil }
        return language
    }

    private static func language(for name: String) -> String? {
        let lower = name.lowercased()
        if lower == "makefile" { return "makefile" }
        if lower == "dockerfile" { return "dockerfile" }
        if lower == "cmakelists.txt" { return "cmake" }
        let ext = (lower as NSString).pathExtension
        return languages[ext]
    }

    private static let languages = [
        "swift": "swift", "m": "objectivec", "mm": "objectivec", "c": "c", "h": "c",
        "cc": "cpp", "cpp": "cpp", "cxx": "cpp", "hpp": "cpp", "cs": "csharp",
        "kt": "kotlin", "kts": "kotlin", "java": "java", "go": "go", "rs": "rust",
        "js": "javascript", "mjs": "javascript", "cjs": "javascript", "jsx": "javascript",
        "ts": "typescript", "tsx": "typescript", "py": "python", "rb": "ruby",
        "sh": "bash", "zsh": "bash", "bash": "bash", "ps1": "powershell",
        "html": "xml", "xml": "xml", "svg": "xml", "plist": "xml", "css": "css", "scss": "scss",
        "json": "json", "yaml": "yaml", "yml": "yaml", "toml": "toml", "ini": "ini",
        "sql": "sql", "lua": "lua", "php": "php", "r": "r", "dart": "dart",
        "diff": "diff", "patch": "diff", "glsl": "glsl", "vert": "glsl", "frag": "glsl",
        "graphql": "graphql", "gql": "graphql", "cmake": "cmake"
    ]
}

enum ReviewInputError: LocalizedError {
    case empty, emptyText, duplicatePath, invalidDocument, invalidFirstLine, invalidLanguage

    var errorDescription: String? {
        switch self {
        case .empty: "Inclua pelo menos um texto ou arquivo."
        case .emptyText: "O texto precisa de conteúdo e de um título em uma linha."
        case .duplicatePath: "Passe cada arquivo apenas uma vez."
        case .invalidDocument: "Cada documento precisa ter path ou text com title."
        case .invalidFirstLine: "firstLine precisa ser uma linha inicial válida para um trecho de código ou texto."
        case .invalidLanguage: "language só se aplica ao formato code."
        }
    }
}
