import Foundation

/// Enumerate one-edit spellings for a Latin, Greek or Cyrillic OCR token. Looking these up in FTS5's vocabulary
/// avoids scoring every word in the index or keeping a second copy of every document.
enum OCRSearchEdits {
    static let maxQueryTerms = 6
    static let alternativesPerTerm = 8
    private static let digits = Set("0123456789")
    // Accents on the ASCII letters fold away. Include common Latin letters unicode61 keeps distinct.
    private static let latin = Set("abcdefghijklmnopqrstuvwxyzæßðđıłŋøœþ")
    private static let greek = letters(in: [0x0370...0x03FF, 0x1F00...0x1FFF])
    private static let cyrillic = letters(in: [0x0400...0x052F])
    private static let ocrConfusions = [("rn", "m"), ("cl", "d"), ("vv", "w"), ("li", "h")]

    static func alternatives(for token: Substring) -> [String] {
        let word = normalize(token.trimmingCharacters(in: .punctuationCharacters))
        let characters = Array(word)
        guard (4...24).contains(characters.count) else { return [] }
        let tokenLetters = Set(characters).subtracting(digits)
        guard !tokenLetters.isEmpty,
              let script = [latin, greek, cyrillic].first(where: { tokenLetters.isSubset(of: $0) })
        else { return [] }
        let alphabet = script.union(digits)

        var alternatives: Set<String> = []
        for offset in characters.indices {
            var edited = characters
            edited.remove(at: offset)
            alternatives.insert(String(edited))
            if offset + 1 < characters.count {
                edited = characters
                edited.swapAt(offset, offset + 1)
                alternatives.insert(String(edited))
            }
            edited = characters
            for letter in alphabet where letter != characters[offset] {
                edited[offset] = letter
                alternatives.insert(String(edited))
            }
        }
        for offset in 0...characters.count {
            var edited = characters
            edited.insert("0", at: offset)
            for letter in alphabet {
                edited[offset] = letter
                alternatives.insert(String(edited))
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

    private static func letters(in ranges: [ClosedRange<UInt32>]) -> Set<Character> {
        Set(ranges.flatMap { range in
            range.compactMap { scalar -> Character? in
                guard let scalar = Unicode.Scalar(scalar) else { return nil }
                let letter = Character(String(scalar))
                guard letter.isLetter else { return nil }
                return normalize(String(letter)).first
            }
        })
    }

    /// Match unicode61's Latin accent folding and its shared spelling for the two lowercase sigmas.
    /// Accented Greek and Cyrillic letters (such as ή and й) stay distinct in the vocabulary.
    private static func normalize(_ token: String) -> String {
        let lowered = token.precomposedStringWithCanonicalMapping.lowercased()
        return String(lowered.map { letter in
            if letter == "ς" { return "σ" }
            let decomposed = String(letter).decomposedStringWithCanonicalMapping
            if let base = decomposed.unicodeScalars.first, (0x61...0x7A).contains(base.value) {
                return Character(String(base))
            }
            return letter
        })
    }
}
