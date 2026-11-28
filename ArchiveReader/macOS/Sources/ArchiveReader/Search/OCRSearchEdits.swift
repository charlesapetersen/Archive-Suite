import Foundation

/// Enumerate one-edit spellings for a Latin OCR token. Looking these up in FTS5's vocabulary
/// avoids scoring every word in the index or keeping a second copy of every document.
enum OCRSearchEdits {
    static let maxQueryTerms = 6
    static let alternativesPerTerm = 8
    private static let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789".utf8)
    private static let ocrConfusions = [("rn", "m"), ("cl", "d"), ("vv", "w"), ("li", "h")]

    static func alternatives(for token: Substring) -> [String] {
        let word = token.trimmingCharacters(in: .punctuationCharacters)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let bytes = Array(word.utf8)
        guard (4...24).contains(bytes.count), bytes.allSatisfy({ alphabet.contains($0) }),
              bytes.contains(where: { (97...122).contains($0) }) else { return [] }

        var alternatives: Set<String> = []
        for offset in bytes.indices {
            var edited = bytes
            edited.remove(at: offset)
            alternatives.insert(String(decoding: edited, as: UTF8.self))
            if offset + 1 < bytes.count {
                edited = bytes
                edited.swapAt(offset, offset + 1)
                alternatives.insert(String(decoding: edited, as: UTF8.self))
            }
            edited = bytes
            for letter in alphabet where letter != bytes[offset] {
                edited[offset] = letter
                alternatives.insert(String(decoding: edited, as: UTF8.self))
            }
        }
        for offset in 0...bytes.count {
            var edited = bytes
            edited.insert(0, at: offset)
            for letter in alphabet {
                edited[offset] = letter
                alternatives.insert(String(decoding: edited, as: UTF8.self))
            }
        }

        for (left, right) in ocrConfusions {
            for (source, replacement) in [(left, right), (right, left)] {
                var start = word.startIndex
                while let range = word.range(of: source, range: start..<word.endIndex) {
                    alternatives.insert(word.replacingCharacters(in: range, with: replacement))
                    start = word.index(after: range.lowerBound)
                }
            }
        }
        alternatives.remove(word)
        return alternatives.sorted()
    }
}
