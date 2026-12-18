import Foundation
import ArchiveCore
import CoreFoundation

/// W47.item-fields-build: the document's own catalogue fields (its kind, title, byline, publication, the printed issue
/// date and where a letter's addressee is), read by one dedicated call per document after the tagging call. The
/// result supplies facts and evidence to the catalogue, and a field
/// fills only where the bench measured this route clearing the fill rule (`ItemFieldPolicy`).
///
/// The call is the bench's image prompt (`segbench/item_fields_retruth.py`, PROMPT; `test_item_fields_app.py` compares
/// the two): Gemini 3.7 Flash on the gateway, every page's image (the first 8 and the last 2 of a longer document, at
/// 1,600 px on the long side) and the pages' text with page marks, temperature 0, low reasoning. Scored with the
/// owner's four sheets folded in (`segbench-results/item-fields-score.md`, "The verdict"). No other route is measured
/// for it, so no other backend makes the call. The on-Mac call reads the first `macHeadPages` instead
/// (W52.proc-mac-item-fields-six-page-cap).
public enum ItemFieldExtractor {
    public static let headPages = 8
    public static let tailPages = 2
    /// W52.proc-mac-item-fields-six-page-cap (owner, 2026-12-18): the on-Mac call sends the first 4 and the last 2 of a
    /// longer document, the gateway keeps 8 + 2. The worker's worst-case peak falls from 10,596 to 9,371 MB and the
    /// longest request from 83 s to 52 s, with no field verdict changed on the 12 documents over six pages
    /// (`segbench-results/item-fields-peak-tradeoff.md`, arm `pages6`).
    public static let macHeadPages = 4
    public static let imageLongSide = 1600
    /// The characters of the marked text the call sends.
    public static let textCap = 16000
    static let kinds: [String] = [
        "letter", "memo", "telegram", "newspaper article", "magazine article", "journal article", "newsletter",
        "clipping", "report", "speech", "press release", "photograph", "other",
    ]
    /// `item_fields.CORRESP`: a letter, memo or telegram has no byline, publication or publication date.
    static let correspondence: Set<String> = ["letter", "memo", "telegram"]
    /// `item_fields.PUBLISHED`: the kinds a byline and a publication date were scored on.
    static let published: Set<String> = [
        "newspaper article", "magazine article", "journal article", "newsletter", "clipping", "report",
    ]

    /// The pages the call sends, in order: all of them, or the first `head` and the last `tailPages`
    /// (`item_fields_retruth.capped`; `item_fields_peak.capped` with `macHeadPages`).
    public static func capped<T>(_ pages: [T], head: Int = headPages) -> [T] {
        guard pages.count > head + tailPages else { return pages }
        return Array(pages.prefix(head)) + Array(pages.suffix(tailPages))
    }

    /// The sent pages' text, each under its page mark, as `item_fields_retruth.doc_text` writes it, cut at `textCap`
    /// Unicode scalars (the bench cuts a Python string).
    public static func markedText(_ texts: [String]) -> String {
        markedText(capped(Array(texts.enumerated())), count: texts.count)
    }

    public static func markedText(_ pages: [(Int, String)], count: Int) -> String {
        let marked = pages.map { i, text in
            "[page \(i + 1) of \(count)]\n" + text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return String(String.UnicodeScalarView(marked.joined(separator: "\n\n").unicodeScalars.prefix(textCap)))
    }

    public static func prompt(texts: [String]) -> String {
        template.replacingOccurrences(of: "{text}", with: markedText(texts))
    }

    static let imageOpening = "You get images of the pages of one document (all of them, or for a long "
        + "document the first 8 and the last 2) and the text machine OCR read from them, with page marks "
        + "(it may be noisy). Read the images as well as the text."
    static let textOpening = "You get the text machine OCR read from the pages of one document (all of them, "
        + "or for a long document the first 8 and the last 2), with page marks (it may be noisy). "
        + "No images are given: read the text."

    /// The Mac's prompt: the gateway's, with the text-only opening for the text half, and either opening naming the
    /// Mac's page cap (`item_fields_peak.prompt_of`, arm `pages6`).
    public static func macPrompt(marked: String, images: Bool) -> String {
        let cap = "the first \(headPages) and the last \(tailPages)"
        let macCap = "the first \(macHeadPages) and the last \(tailPages)"
        let opening = (images ? imageOpening : textOpening).replacingOccurrences(of: cap, with: macCap)
        return template.replacingOccurrences(of: imageOpening, with: opening)
            .replacingOccurrences(of: "{text}", with: marked)
    }

    /// `item_fields_retruth.PROMPT`, byte for byte; `{text}` is the marked text.
    static let template = """
        You are labelling catalogue fields for a test set built from a historical archive. You get images of the \
        pages of one document (all of them, or for a long document the first 8 and the last 2) and the text machine OCR read \
        from them, with page marks (it may be noisy). Read the images as well as the text.

        Reply with JSON only, in this form:
        {"kind": one of "letter", "memo", "telegram", "newspaper article", "magazine article", "journal article", \
        "newsletter", "clipping", "report", "speech", "press release", "photograph", "other",
         "title": "..." or null,
         "byline": ["...", ...],
         "publication": "..." or null,
         "publication_date": "YYYY-MM-DD" or "YYYY-MM" or "YYYY" or null,
         "recipient_place": ["...", ...],
         "quotes": {"title": "...", "byline": "...", "publication": "...", "publication_date": "...", \
        "recipient_place": "..."}}

        Definitions.
        - kind: what the document is. "clipping" is a printed cutting whose kind of periodical cannot be told.
        - title: the title or headline the document itself states, OCR errors corrected (a memo's subject line counts; a \
        report's title page). null for a letter, telegram or note, and when no title is printed. A letterhead (the \
        sender's organisation printed at the top) is not a title.
        - byline: the authors credited on a published piece or a report ("By ...", an author line), as "Given Surname" \
        without titles. A report, press release or speech that names no person as its author: the organisation that issued \
        it. An unsigned newspaper or magazine piece: []. [] for correspondence (its sender is not a byline).
        - publication: the newspaper, magazine, journal or newsletter the piece was printed in, as named in its masthead, \
        running head, or a note written on the clipping. null when not stated, or when the document was not printed in one \
        (a letterhead is not a publication; a column's or section's name is not the publication).
        - publication_date: the issue date printed with the piece (masthead, running head, or a note on the clipping). \
        null when not stated, and always null for a letter, memo or telegram (its own date is not a publication date).
        - recipient_place: where the addressee is, from the inside address, a "To:" line or an envelope, on any page, as \
        "City, State" for the United States or "City, Country" elsewhere. [] when not written or not correspondence.
        - quotes: for each field you filled, the words in the OCR text it was read from, copied exactly as the OCR text has \
        them (errors included); null when it is not in the OCR text (read from the image only).
        - Do not guess from general knowledge. Use only this document.

        OCR text:
        ---
        {text}
        ---
        """

    // MARK: The reply

    public struct Reading: Equatable, Sendable, Codable {
        public var kind: String?
        public var title: String?
        public var byline: [String] = []
        public var publication: String?
        /// "YYYY", "YYYY-MM" or "YYYY-MM-DD", as the reply gave it once checked.
        public var publicationDate: String?
        public var recipientPlace: [String] = []
        /// The words each filled field was read from, as the reply quoted them (absent when read from the image only).
        public var quotes: [String: String] = [:]

        public init(kind: String? = nil, title: String? = nil, byline: [String] = [], publication: String? = nil,
                    publicationDate: String? = nil, recipientPlace: [String] = [], quotes: [String: String] = [:]) {
            self.kind = kind
            self.title = title
            self.byline = byline
            self.publication = publication
            self.publicationDate = publicationDate
            self.recipientPlace = recipientPlace
            self.quotes = quotes
        }
    }

    private static let nullWords: Set<String> = ["", "null", "none", "n/a", "unknown", "not stated", "-"]
    private static let entityNullWords: Set<String> = ["", "null", "none", "unknown", "n/a"]
    private static let placeholders: Set<String> = ["city, state", "city, country", "city"]

    /// `item_fields.clean`: a number as its integer's digits, whitespace folded, quotes stripped, null-like words nil.
    public static func clean(_ value: Any?) -> String? {
        var s: String
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
            s = String(n.int64Value)
        } else if let str = value as? String {
            s = str
        } else {
            return nil
        }
        s = s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        return nullWords.contains(s.lowercased()) ? nil : s
    }

    /// `ent_truth.ent_names`: a string, a list of strings or a list of `{name, quote}`; empty and "Unknown"-like out.
    static func names(_ value: Any?) -> [String] {
        guard let value, !(value is NSNull) else { return [] }
        if let s = value as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return entityNullWords.contains(t.lowercased()) ? [] : [t]
        }
        var out: [String] = []
        for item in (value as? [Any]) ?? [value] {
            if item is String {
                out += names(item)
            } else if let obj = item as? [String: Any], let n = obj["name"] as? String {
                let t = n.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { out.append(t) }
            }
        }
        return out
    }

    /// `item_fields.date_of`: a year, then a month only when 1-12, then a day only when 1-31; anything else nil.
    public static func date(_ value: Any?) -> String? {
        guard let v = clean(value) else { return nil }
        if case .date(let date, note: nil) = DateFieldEntry.archiveDate(v), date.requiresWholeDateTag {
            return date.wireValue
        }
        let parts = v.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard (1...3).contains(parts.count), parts[0].count == 4, parts.allSatisfy({ p in
            !p.isEmpty && p.unicodeScalars.allSatisfy { ("0"..."9").contains($0) }
        }), parts.dropFirst().allSatisfy({ $0.count <= 2 }), let year = Int(parts[0]) else { return nil }
        var out = String(format: "%04d", year)
        guard parts.count > 1, let month = Int(parts[1]), (1...12).contains(month) else { return out }
        out += String(format: "-%02d", month)
        guard parts.count > 2, let day = Int(parts[2]), (1...31).contains(day) else { return out }
        return out + String(format: "-%02d", day)
    }

    /// The reply as a reading with the label definitions applied (`item_fields.parse`, then `by_definition`, as every
    /// scored image-prompt reading was), or nil when the reply holds no JSON object.
    public static func parse(_ raw: String) -> Reading? {
        var s = raw
        while let open = s.range(of: "<think>"), let close = s.range(of: "</think>", range: open.upperBound..<s.endIndex) {
            s.removeSubrange(open.lowerBound..<close.upperBound)
        }
        guard let start = s.firstIndex(of: "{"), let end = s.lastIndex(of: "}"), start <= end,
              let data = String(s[start...end]).data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var r = Reading()
        if let k = clean(json["kind"])?.lowercased() { r.kind = kinds.contains(k) ? k : "other" }
        r.title = clean(json["title"])
        r.byline = names(json["byline"])
        r.publication = clean(json["publication"])
        r.publicationDate = date(json["publication_date"])
        r.recipientPlace = names(json["recipient_place"])
        if let q = json["quotes"] as? [String: Any] {
            for (field, v) in q {
                let text = (v as? [Any]).map { $0.map { "\($0)" }.joined(separator: " ") } ?? v
                if let c = clean(text) { r.quotes[field] = c }
            }
        }
        return byDefinition(r)
    }

    /// `item_fields.by_definition`.
    static func byDefinition(_ reading: Reading) -> Reading {
        var r = reading
        if let k = r.kind, correspondence.contains(k) {
            r.byline = []
            r.publication = nil
            r.publicationDate = nil
            if k != "memo" { r.title = nil }
        }
        r.recipientPlace = r.recipientPlace.filter {
            !placeholders.contains($0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        return r
    }
}

/// Which item fields fill, by the bench's fill rule (Wilson lower bound 0.85, point 0.90, 40 owner-checked pairs with a
/// true value) on this route, each on the kinds it was scored on (`item_fields.SCOPE`). A field the reading has but the
/// rule does not fill is left empty, and the sidecar says why rather than giving the value.
public enum ItemFieldPolicy {
    public enum Field: String, CaseIterable, Sendable {
        case kind, title, byline, publication
        case publicationDate = "publication_date"
        case recipientPlace = "recipient_place"
    }

    /// The reason `field` is not filled on a document of `kind`, or nil when it fills. Title fills on every kind since
    /// its last look (W47.item-fields-title: the fourth sheet, 72/76 right, stratified 0.91 [0.86, 0.94]).
    public static func withheld(_ field: Field, kind: String?) -> String? {
        switch field {
        case .kind, .publication, .title:
            return nil
        case .byline, .publicationDate:
            guard let kind, ItemFieldExtractor.published.contains(kind) else {
                return "not measured on this kind"
            }
            return nil
        case .recipientPlace:
            guard let kind, ItemFieldExtractor.correspondence.contains(kind) else {
                return "not measured on this kind"
            }
            return nil
        }
    }

    /// Two independent readings, each scoped by the kind that its own model read. The text model's
    /// kind never fills the item; the image model's kind never gates the publication date.
    public static func macFields(image: ItemFieldExtractor.Reading?, text: ItemFieldExtractor.Reading?) -> ItemFieldExtractor.Reading {
        var filled = ItemFieldExtractor.Reading(kind: image?.kind)
        if filled.kind != nil { filled.quotes["kind"] = image?.quotes["kind"] }
        if let image, withheld(.byline, kind: image.kind) == nil, !image.byline.isEmpty {
            filled.byline = image.byline
            filled.quotes["byline"] = image.quotes["byline"]
        }
        if let text, withheld(.publicationDate, kind: text.kind) == nil, let date = text.publicationDate {
            filled.publicationDate = date
            filled.quotes["publication_date"] = text.quotes["publication_date"]
        }
        return filled
    }
}

/// One document's item fields as the sidecar records them. Codable so Live Capture's staging manifest can keep it.
public struct ItemFieldResult: Equatable, Sendable, Codable {
    public enum Outcome: Equatable, Sendable, Codable {
        case read(ItemFieldExtractor.Reading)
        case mac(image: ItemFieldExtractor.Reading?, text: ItemFieldExtractor.Reading?)
        case failed(String)
    }

    public let route: String
    public let outcome: Outcome

    public init(route: String, outcome: Outcome) {
        self.route = route
        self.outcome = outcome
    }

    /// The filled fields, as the sidecar and the page-2 header give them (nil: not filled).
    public var filled: ItemFieldExtractor.Reading? {
        if case .mac(let image, let text) = outcome {
            guard image != nil || text != nil else { return nil }
            return ItemFieldPolicy.macFields(image: image, text: text)
        }
        guard case .read(let r) = outcome else { return nil }
        var f = ItemFieldExtractor.Reading(kind: r.kind)
        let kind = r.kind
        if ItemFieldPolicy.withheld(.title, kind: kind) == nil { f.title = r.title }
        if ItemFieldPolicy.withheld(.byline, kind: kind) == nil { f.byline = r.byline }
        if ItemFieldPolicy.withheld(.publication, kind: kind) == nil { f.publication = r.publication }
        if ItemFieldPolicy.withheld(.publicationDate, kind: kind) == nil { f.publicationDate = r.publicationDate }
        if ItemFieldPolicy.withheld(.recipientPlace, kind: kind) == nil { f.recipientPlace = r.recipientPlace }
        let kept: Set<String> = Set(ItemFieldPolicy.Field.allCases.filter { field in
            switch field {
            case .kind: return f.kind != nil
            case .title: return f.title != nil
            case .byline: return !f.byline.isEmpty
            case .publication: return f.publication != nil
            case .publicationDate: return f.publicationDate != nil
            case .recipientPlace: return !f.recipientPlace.isEmpty
            }
        }.map(\.rawValue))
        f.quotes = r.quotes.filter { kept.contains($0.key) }
        return f
    }

    /// The filled fields as the page-2 header's item-field lines give them (SPEC §2-page PDF): one display line each,
    /// a list joined with `; `, an all-capitals title in title case. Empty when nothing is filled.
    public var headerFields: PDFItemFields {
        guard let f = filled else { return PDFItemFields() }
        func joined(_ list: [String]) -> String? { list.isEmpty ? nil : list.joined(separator: "; ") }
        var fields = PDFItemFields(documentKind: PDFItemFields.lineValue(f.kind),
                             title: PDFItemFields.lineValue(f.title.map(Self.titleCased)),
                             byline: PDFItemFields.lineValue(joined(f.byline)),
                             publication: PDFItemFields.lineValue(f.publication),
                             publicationDate: PDFItemFields.lineValue(f.publicationDate),
                             recipientPlace: PDFItemFields.lineValue(joined(f.recipientPlace)))
        if case .mac = outcome {
            fields.lowerConfidence = Set(CheckableField.itemFields.filter { $0.value(in: fields) != nil })
        }
        return fields
    }

    /// Small words left lower case inside a title-cased title.
    static let minorWords: Set<String> = ["a", "an", "the", "and", "but", "or", "nor", "for", "so", "yet", "of", "in",
                                          "on", "at", "to", "by", "as", "up", "via", "per", "from", "with", "into"]

    /// Abbreviations that keep their capitals although they have a vowel (the archive's agencies, unions, firms,
    /// schools and states); an all-capitals title gives no other way to tell them from words.
    static let keptAbbreviations: Set<String> = [
        "fbi", "cia", "nasa", "nato", "afl", "cio", "hew", "gop", "ibm", "ucla", "usa", "usia", "ussr", "un", "unesco",
        "iam", "ib", "irs", "rotc", "naacp", "epa", "omb", "hud", "nsf", "nih", "nea", "neh", "aaup", "sri", "parc",
        "ge", "rca", "amd", "ncaa", "ymca", "ywca", "aclu", "opec", "oas", "aec", "ici", "ieee", "aauw", "ny",
        "dod", "doe", "seato", "unicef", "acm", "asuc", "assu", "sat", "gre", "lsat", "mcat", "gmat",
    ]

    /// Roman numerals up to LXXXIX, which leaves the words a longer pattern would catch ("mix", "mid") alone.
    static let romanNumeral = #"^(xl|l?x{0,3})(ix|iv|v?i{0,3})$"#

    /// Whether a word or one hyphenated part of it keeps its capitals: one with a digit, a dotted abbreviation
    /// ("U.S."), a roman numeral of two letters or more, one with no vowel ("TV") or a kept abbreviation.
    static func keepsCapitals(_ part: String) -> Bool {
        let bare = part.filter(\.isLetter).lowercased()
        return part.contains(where: \.isNumber)
            || part.range(of: #"[A-Z]\.[A-Z]"#, options: .regularExpression) != nil
            || (bare.count > 1 && bare.range(of: romanNumeral, options: .regularExpression) != nil)
            || (!bare.isEmpty && !bare.contains { "aeiouy".contains($0) })
            || keptAbbreviations.contains(bare)
    }

    /// One part of a word capitalised: its first letter, and the letter after a leading "Mc" or "O'" ("McGovern",
    /// "O'Brien").
    static func capitalised(_ part: Substring) -> String {
        var chars = Array(part.lowercased())
        guard let first = chars.firstIndex(where: \.isLetter) else { return String(chars) }
        chars[first] = Character(chars[first].uppercased())
        let rest = String(chars[first...])
        let inner = rest.hasPrefix("Mc") && rest.count > 3 ? first + 2
            : (rest.hasPrefix("O'") || rest.hasPrefix("O’")) && rest.count > 3 ? first + 2 : nil
        if let inner, chars[inner].isLetter { chars[inner] = Character(chars[inner].uppercased()) }
        return String(chars)
    }

    /// A title as the header shows it: one printed in capitals throughout ("ECONOMICS OF PROGRAMMING PRODUCTION") in
    /// title case, as the owner's sheet notes ask; any other title as read (the bench's matcher folds case, so this
    /// changes no score). Every word capitalised, each part of a hyphenated one, the small words lower case unless
    /// first, last or after a colon or dash; a part `keepsCapitals` names stays in capitals. An abbreviation not in
    /// the list comes out capitalised ("UNRRA" as "Unrra"); the catalogue keeps the value as read.
    public static func titleCased(_ title: String) -> String {
        guard title.contains(where: \.isUppercase), !title.contains(where: \.isLowercase) else { return title }
        let words = title.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let last = words.lastIndex { $0.contains(where: \.isLetter) }
        var opensClause = true
        var out: [String] = []
        for (i, word) in words.enumerated() {
            if !opensClause, i != last, minorWords.contains(word.filter(\.isLetter).lowercased()),
               !keepsCapitals(word) {
                out.append(word.lowercased())
            } else {
                // Split on hyphens and dashes, keeping them, so each part is judged and capitalised on its own.
                var shown = "", part = ""
                func flush() {
                    shown += keepsCapitals(part) ? part : capitalised(Substring(part))
                    part = ""
                }
                for c in word {
                    if "-—–/".contains(c) { flush(); shown.append(c) } else { part.append(c) }
                }
                flush()
                out.append(shown)
            }
            if !word.isEmpty { opensClause = word.last.map { ":—–".contains($0) } ?? false || word == "-" }
        }
        return out.joined(separator: " ")
    }

}
