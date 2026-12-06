import Foundation
import SQLite3

/// FTS5 indexes search keys but receives byte offsets into the original column text. SQLite's
/// snippet() can therefore mark the original glyphs even when a search key changes length.
/// One instance belongs to one SQLite connection and is used on that connection's serial executor.
public final class ArchiveSearchTokenizer {
    public static let name = "archive_search_v1"
    public static let foldingTitle = "Historical Spelling Folding"
    public static let foldingHelp = "Match forms such as ſ and s, Müller and Mueller, or iustice and justice. "
        + "Also match Greek, Hebrew and Arabic words with or without vowel and accent marks."
    private var historicalSpelling = false
    private var asciiTokenizer = fts5_tokenizer()
    private var asciiInstance: OpaquePointer?

    public init() {}

    deinit {
        if let asciiInstance { asciiTokenizer.xDelete?(asciiInstance) }
    }

    public struct WordKeys {
        public let standard: String
        public let historical: String?
    }

    /// Search keys for a single word whose boundaries the caller has already established.
    public static func wordKeys(_ word: Substring) -> WordKeys? {
        SearchOrthography.wordKeys(word, includeHistorical: true)
    }

    /// Visit the same words and byte ranges SQLite sees. Returning false stops immediately.
    public static func scan(_ text: String, historical: Bool,
                            visit: (WordKeys, Range<Int>) -> Bool) {
        var text = text
        _ = text.withUTF8 { bytes in
            SearchOrthography.tokenize(UnsafeRawBufferPointer(bytes), includeHistorical: historical) { keys, start, end in
                guard keys.standard != SearchOrthography.cjkBoundary else { return SQLITE_OK }
                return visit(keys, Int(start)..<Int(end)) ? SQLITE_OK : SQLITE_DONE
            }
        }
    }

    /// Scope the option to synchronous SQLite work. Inserts, deletes and auxiliary functions
    /// use their own tokenization flags and are independent of the query option.
    public func withHistoricalSpelling<T>(_ enabled: Bool, _ query: () throws -> T) rethrows -> T {
        let previous = historicalSpelling
        historicalSpelling = enabled
        defer { historicalSpelling = previous }
        return try query()
    }

    /// Register immediately after opening a connection, before any access to the FTS schema.
    public func register(on db: OpaquePointer) -> Int32 {
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(db, "SELECT fts5(?1)", -1, &statement, nil)
        guard prepared == SQLITE_OK else { return prepared }
        defer { sqlite3_finalize(statement) }

        var api: UnsafeMutablePointer<fts5_api>?
        // SQLite retains this type name until the statement is finalized.
        let pointerType: StaticString = "fts5_api_ptr"
        let typeName = UnsafeRawPointer(pointerType.utf8Start).assumingMemoryBound(to: CChar.self)
        return withUnsafeMutablePointer(to: &api) { pointer in
            let bound = sqlite3_bind_pointer(statement, 1, pointer, typeName, nil)
            guard bound == SQLITE_OK else { return bound }
            let stepped = sqlite3_step(statement)
            guard stepped == SQLITE_ROW else { return stepped }
            guard let api = pointer.pointee, let create = api.pointee.xCreateTokenizer else { return SQLITE_ERROR }
            let ascii = prepareASCII(using: api)
            guard ascii == SQLITE_OK else { return ascii }

            var tokenizer = fts5_tokenizer(
                xCreate: { context, _, _, instance in
                    guard let context, let instance else { return SQLITE_ERROR }
                    instance.pointee = OpaquePointer(context)
                    return SQLITE_OK
                },
                xDelete: { _ in },
                xTokenize: { instance, context, flags, bytes, length, emit in
                    guard let instance, let emit else { return SQLITE_ERROR }
                    guard let bytes, length > 0 else { return SQLITE_OK }
                    let tokenizer = Unmanaged<ArchiveSearchTokenizer>
                        .fromOpaque(UnsafeRawPointer(instance)).takeUnretainedValue()
                    let input = UnsafeRawBufferPointer(start: bytes, count: Int(length))
                    let isDocument = flags & FTS5_TOKENIZE_DOCUMENT != 0
                    let historical = flags & FTS5_TOKENIZE_QUERY != 0 && tokenizer.historicalSpelling
                    // SQLite can rescan a long body once per excerpt. Use its native tokenizer
                    // when ASCII needs only the ordinary keys and byte offsets.
                    if !isDocument, !historical, SearchOrthography.isASCII(input),
                       let tokenize = tokenizer.asciiTokenizer.xTokenize {
                        return tokenize(tokenizer.asciiInstance, context, flags, bytes, length, emit)
                    }
                    return SearchOrthography.tokenize(input, includeHistorical: isDocument || historical) { keys, start, end in
                        func send(_ key: String, _ tokenFlags: Int32) -> Int32 {
                            key.withCString { emit(context, tokenFlags, $0, Int32(key.utf8.count), start, end) }
                        }
                        let result = send(keys.standard, 0)
                        guard result == SQLITE_OK, (isDocument || historical), let key = keys.historical else { return result }
                        return send(key, FTS5_TOKEN_COLOCATED)
                    }
                }
            )
            let context = Unmanaged.passRetained(self)
            let result = create(api, Self.name, context.toOpaque(), &tokenizer) { pointer in
                if let pointer { Unmanaged<ArchiveSearchTokenizer>.fromOpaque(pointer).release() }
            }
            if result != SQLITE_OK { context.release() }
            return result
        }
    }
    private func prepareASCII(using api: UnsafeMutablePointer<fts5_api>) -> Int32 {
        if asciiInstance != nil { return SQLITE_OK }
        guard let find = api.pointee.xFindTokenizer else { return SQLITE_ERROR }
        var context: UnsafeMutableRawPointer?
        let result = find(api, "ascii", &context, &asciiTokenizer)
        guard result == SQLITE_OK else { return result }
        guard let create = asciiTokenizer.xCreate else { return SQLITE_ERROR }
        return create(context, nil, 0, &asciiInstance)
    }

}

enum SearchOrthography {
    typealias Keys = ArchiveSearchTokenizer.WordKeys
    // These are reserved keys. Ordinary words always start with a letter or a number.
    static let cjkBoundary = "#"

    static func tokenize(_ bytes: UnsafeRawBufferPointer, includeHistorical: Bool,
                         emit: (Keys, Int32, Int32) -> Int32) -> Int32 {
        // Most OCR prose is ASCII. Keep this path allocation-free except for the emitted keys.
        if isASCII(bytes) {
            var start = 0
            for (index, byte) in bytes.enumerated() where !isASCIIWord(byte) {
                if index > start {
                    let result = emit(asciiKeys(bytes[start..<index], includeHistorical: includeHistorical), Int32(start), Int32(index))
                    guard result == SQLITE_OK else { return result }
                }
                start = index + 1
            }
            if bytes.count > start {
                return emit(asciiKeys(bytes[start...], includeHistorical: includeHistorical), Int32(start), Int32(bytes.count))
            }
            return SQLITE_OK
        }

        // Replacing an invalid byte sequence could shift the offsets returned to SQLite.
        guard let text = String(bytes: bytes, encoding: .utf8) else { return SQLITE_ERROR }
        var cursor = text.startIndex
        var wordStart = cursor
        var startByte: Int32 = 0
        var byte: Int32 = 0
        var lastCJKEnd: Int32?
        while cursor < text.endIndex {
            var next = text.index(after: cursor)
            let grapheme = text[cursor]
            let scalar = grapheme.unicodeScalars.first!
            if (0xFF66...0xFF9D).contains(scalar.value), next < text.endIndex,
               let mark = text[next].unicodeScalars.first, (0xFF9E...0xFF9F).contains(mark.value) {
                // A halfwidth voiced mark may be a separate Character. Compose it with its kana.
                next = text.index(after: next)
            }
            let cjk = isCJK(scalar)
            let joiner = scalar.value == 0x200C || scalar.value == 0x200D
            let continuesWord = !cjk && (grapheme.isLetter || grapheme.isNumber || joiner
                || scalar.properties.generalCategory == .privateUse)
            let nextByte = byte + Int32(text.utf8.distance(from: cursor, to: next))

            if !continuesWord {
                if cursor > wordStart, let keys = wordKeys(text[wordStart..<cursor], includeHistorical: includeHistorical) {
                    let result = emit(keys, startByte, byte)
                    guard result == SQLITE_OK else { return result }
                    lastCJKEnd = nil
                }
                if cjk {
                    if let lastCJKEnd, lastCJKEnd < byte {
                        // Do not let an unspaced query bridge unrelated runs across punctuation.
                        let boundary = Keys(standard: cjkBoundary, historical: nil)
                        let result = emit(boundary, lastCJKEnd, byte)
                        guard result == SQLITE_OK else { return result }
                    }
                    lastCJKEnd = nextByte
                    // Each CJK grapheme gets a position. A quoted query is a contiguous phrase
                    // and can start inside an unspaced run, including a one-character query.
                    let key = String(text[cursor..<next]).precomposedStringWithCompatibilityMapping
                        .precomposedStringWithCanonicalMapping.unicodeScalars.filter { !isVariationSelector($0) }
                    let result = emit(Keys(standard: String(String.UnicodeScalarView(key)), historical: nil),
                                      byte, nextByte)
                    guard result == SQLITE_OK else { return result }
                }
                wordStart = next
                startByte = nextByte
            }
            cursor = next
            byte = nextByte
        }
        if cursor > wordStart, let keys = wordKeys(text[wordStart..<cursor], includeHistorical: includeHistorical) {
            return emit(keys, startByte, byte)
        }
        return SQLITE_OK
    }

    static func isASCII(_ bytes: UnsafeRawBufferPointer) -> Bool {
        var index = 0
        while index + 8 <= bytes.count {
            let word = bytes.loadUnaligned(fromByteOffset: index, as: UInt64.self)
            if word & 0x8080_8080_8080_8080 != 0 { return false }
            index += 8
        }
        return bytes[index...].allSatisfy { $0 < 128 }
    }

    private static func isASCIIWord(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
    }

    private static func asciiKeys(_ bytes: Slice<UnsafeRawBufferPointer>, includeHistorical: Bool) -> Keys {
        let standard = String(decoding: bytes.lazy.map { (65...90).contains($0) ? $0 + 32 : $0 }, as: UTF8.self)
        return asciiKeys(standard: standard, includeHistorical: includeHistorical)
    }

    private static func asciiKeys(standard: String, includeHistorical: Bool) -> Keys {
        guard includeHistorical else { return Keys(standard: standard, historical: nil) }
        let canHaveVariant = standard.utf8.contains { byte in
            switch byte {
            case 105, 106, 115, 117, 118: true  // i/j, long s, u/v
            default: false
            }
        } || standard.contains("ae") || standard.contains("oe")
        return Keys(standard: standard, historical: canHaveVariant ? "~" + historicalLatin(standard) : nil)
    }

    static func wordKeys(_ word: Substring, includeHistorical: Bool) -> Keys? {
        if word.utf8.allSatisfy({ $0 < 128 }) {
            return asciiKeys(standard: word.lowercased(), includeHistorical: includeHistorical)
        }
        let unformatted = word.unicodeScalars.filter {
            ![0x0640, 0x200C, 0x200D].contains($0.value) && !isVariationSelector($0)
        }
        guard !unformatted.isEmpty else { return nil }

        // Arabic presentation forms are a shaping convention. Limit compatibility normalization
        // to these ranges so the standard key can still distinguish long s from ordinary s.
        let letters = String(String.UnicodeScalarView(unformatted)).map { character in
            character.unicodeScalars.contains {
                (0xFB50...0xFDFF).contains($0.value) || (0xFE70...0xFEFF).contains($0.value)
            } ? String(character).precomposedStringWithCompatibilityMapping : String(character)
        }.joined()
        let lowercase = letters.lowercased().replacingOccurrences(of: "ς", with: "σ")
            .precomposedStringWithCanonicalMapping

        let standard = lowercase.map { character in
            character.unicodeScalars.first.map(isLatin) == true
                ? String(character).folding(options: .diacriticInsensitive, locale: nil)
                : String(character)
        }.joined()
        guard includeHistorical, lowercase.unicodeScalars.contains(where: {
            isLatin($0) || isGreek($0) || (0x0590...0x08FF).contains($0.value)
        }) else { return Keys(standard: standard, historical: nil) }

        let historical = lowercase.map { character -> String in
            guard let base = character.unicodeScalars.first else { return String(character) }
            if isLatin(base) {
                switch character {
                case "ä": return "ae"
                case "ö": return "oe"
                case "ü": return "ue"
                case "ß": return "ss"
                case "ſ": return "s"
                default: return String(character).folding(options: .diacriticInsensitive, locale: nil)
                }
            }
            if isGreek(base) {
                let scalars = String(character).decomposedStringWithCanonicalMapping.unicodeScalars
                return String(String.UnicodeScalarView(scalars.filter { !$0.properties.isDiacritic }))
            }
            // Hebrew points and cantillation, Arabic vowel/recitation marks. Keep the hamza
            // and madda that distinguish letters (e.g. أ and آ) even in historical searches.
            let scalars = character.unicodeScalars.filter {
                !(0x0591...0x05BD).contains($0.value) && !(0x05BF...0x05C7).contains($0.value)
                    && !(0x0610...0x061A).contains($0.value) && !(0x064B...0x0652).contains($0.value)
                    && !(0x0656...0x065F).contains($0.value) && $0.value != 0x0670
                    && !((0x06D6...0x08FF).contains($0.value) && isMark($0))
            }
            return String(String.UnicodeScalarView(scalars))
        }.joined()

        return Keys(standard: standard, historical: "~" + historicalLatin(historical))
    }

    private static func historicalLatin(_ text: String) -> String {
        String(decoding: text.utf8.lazy.map { byte in
            switch byte {
            case 118: 117  // v becomes u
            case 106: 105  // j becomes i
            default: byte
            }
        }, as: UTF8.self)
    }

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: true
        default: false
        }
    }

    private static func isLatin(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0041...0x005A, 0x0061...0x007A, 0x00C0...0x024F, 0x1E00...0x1EFF,
            0x2C60...0x2C7F, 0xA720...0xA7FF, 0xAB30...0xAB6F: true
        default: false
        }
    }

    private static func isGreek(_ scalar: Unicode.Scalar) -> Bool {
        (0x0370...0x03FF).contains(scalar.value) || (0x1F00...0x1FFF).contains(scalar.value)
    }

    static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100...0x11FF, 0x3005...0x3007, 0x3031...0x3035, 0x303B,
            0x3041...0x309F, 0x30A1...0x30FA, 0x30FC...0x30FF, 0x3105...0x312F,
            0x3131...0x318E, 0x31A0...0x31BF, 0x31F0...0x31FF, 0x3400...0x4DBF,
            0x4E00...0x9FFF, 0xA960...0xA97F, 0xAC00...0xD7FF, 0xF900...0xFAFF,
            0xFF66...0xFF9D, 0xFFA0...0xFFDC, 0x16FE2...0x16FE3, 0x1AFF0...0x1AFFF,
            0x1B000...0x1B16F, 0x20000...0x2FA1F, 0x30000...0x33479: true
        default: false
        }
    }

    private static func isVariationSelector(_ scalar: Unicode.Scalar) -> Bool {
        (0xFE00...0xFE0F).contains(scalar.value) || (0xE0100...0xE01EF).contains(scalar.value)
    }
}
