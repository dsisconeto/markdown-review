import Foundation

public enum RenderedTextSearch {
    public struct Match: Equatable, Encodable, Sendable {
        public let block: Int
        public let startUTF16: Int
        public let endUTF16: Int
    }

    public static func matches(_ query: String, in blocks: [String]) -> [Match] {
        guard !query.isEmpty else { return [] }
        return blocks.enumerated().flatMap { block, text -> [Match] in
            let text = text as NSString
            var matches: [Match] = []
            var start = 0
            while start < text.length {
                let range = text.range(of: query, options: .caseInsensitive,
                                       range: NSRange(location: start, length: text.length - start),
                                       locale: Locale(identifier: "en_US_POSIX"))
                guard range.location != NSNotFound, range.length > 0 else { break }
                start = NSMaxRange(range)
                matches.append(Match(block: block, startUTF16: range.location, endUTF16: start))
            }
            return matches
        }
    }
}
