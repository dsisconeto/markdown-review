import Foundation

/// Compare and replace while holding the directory lock, which survives atomic file replacement.
public enum PullRequestDraftStore {
    public static func read(at url: URL) throws -> Data? {
        do {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw PullRequestError("O caminho do rascunho deve ser um arquivo regular.")
            }
            return try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch CocoaError.fileNoSuchFile {
            return nil
        }
    }

    public static func write(_ data: Data, at url: URL, replacing expected: Data?) throws {
        let descriptor = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        defer { flock(descriptor, LOCK_UN) }
        guard try read(at: url) == expected else {
            throw PullRequestError("Outra janela salvou alterações neste rascunho. Reabra a revisão para carregar as alterações.")
        }
        try data.write(to: url, options: .atomic)
    }
}
