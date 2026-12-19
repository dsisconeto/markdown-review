import Darwin
import Foundation

public struct LocalNotes {
    public struct Note: Codable, Identifiable, Equatable {
        public var id: UUID { comment.id }
        public let path: String
        public let sha256: String
        public let comment: ReviewComment
        public let anchors: [CanvasTarget]

        public init(path: String, sha256: String, comment: ReviewComment, anchors: [CanvasTarget]) {
            self.path = path
            self.sha256 = sha256
            self.comment = comment
            self.anchors = anchors
        }
    }

    public struct Snapshot {
        fileprivate let bytes: Data?
        public let notes: [Note]

        public func note(_ id: UUID) -> Note? { notes.first { $0.id == id } }
    }

    public enum Failure: LocalizedError {
        case invalid, unsupportedVersion, conflict, unsafeFile

        public var errorDescription: String? {
            switch self {
            case .invalid: "O arquivo de comentários está inválido."
            case .unsupportedVersion: "O arquivo de comentários usa uma versão desconhecida."
            case .conflict: "Outra janela alterou os comentários. Confira as alterações e tente novamente."
            case .unsafeFile: "O caminho dos comentários precisa ser um arquivo regular na pasta aberta."
            }
        }
    }

    private struct Archive: Codable {
        struct Header: Decodable { let version: Int }
        let version: Int
        let notes: [Note]
    }

    public let url: URL

    public init(root: URL) {
        url = root.appendingPathComponent(".markdown-review.json", isDirectory: false)
    }

    public func relativePath(for file: URL) -> String {
        file.pathComponents.dropFirst(url.deletingLastPathComponent().pathComponents.count).joined(separator: "/")
    }

    public func load() throws -> Snapshot {
        try load(from: url)
    }

    private func load(from url: URL) throws -> Snapshot {
        do {
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            guard values.isSymbolicLink != true, values.isRegularFile == true else { throw Failure.unsafeFile }
        } catch CocoaError.fileReadNoSuchFile {
            return Snapshot(bytes: nil, notes: [])
        } catch CocoaError.fileNoSuchFile {
            return Snapshot(bytes: nil, notes: [])
        }
        let bytes = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Archive.Header.self, from: bytes) else { throw Failure.invalid }
        guard header.version == 1 else { throw Failure.unsupportedVersion }
        guard let archive = try? decoder.decode(Archive.self, from: bytes),
              Set(archive.notes.map(\.id)).count == archive.notes.count,
              archive.notes.allSatisfy({ note in
                  !note.path.isEmpty && !note.path.hasPrefix("/")
                      && !note.path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." })
              }) else { throw Failure.invalid }
        return Snapshot(bytes: bytes, notes: archive.notes)
    }

    public func write(_ note: Note?, id: UUID, expected: Snapshot) throws -> Snapshot {
        // Lock the directory, whose inode remains stable when the archive is first
        // created or atomically replaced. All reader windows/processes share this lock.
        let descriptor = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        defer { flock(descriptor, LOCK_UN) }

        let current = try load()
        guard current.bytes == expected.bytes else { throw Failure.conflict }
        var notes = current.notes
        if let index = notes.firstIndex(where: { $0.id == id }) {
            if let note { notes[index] = note }
            else { notes.remove(at: index) }
        } else if let note {
            notes.append(note)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let bytes = try encoder.encode(Archive(version: 1, notes: notes))
        try bytes.write(to: url, options: .atomic)
        return Snapshot(bytes: bytes, notes: notes)
    }
}
