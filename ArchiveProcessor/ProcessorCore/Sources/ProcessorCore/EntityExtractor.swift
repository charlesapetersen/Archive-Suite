import Foundation
import ArchiveCore

/// W46.ent-feature: who sent a correspondence document, to whom, and from where, each name with the words it was
/// read from or marked inferred (`execution-plans/processing-review/13-stage-rules/09-entities.md`). One dedicated
/// call per document, after the tagging call; the result goes into the sidecar's `entities` object
/// in the catalogue, alongside the source of each name.
///
/// The prompt is the bench's dedicated entity prompt with the sending-place rule (`segbench/ent_feature.py`,
/// `test_ent_feature.py` compares the two), measured on the 138 correspondence documents before it shipped
/// (`segbench-results/ent-feature.md`). It carries only the document's own text: no neighbouring documents, so a
/// name cannot be lifted from them, and the evidence check reads that same text.
public enum EntityExtractor {
    /// The characters of the document a cloud route sends (W47.wh-ent-8k-apply, owner call 18, 2026-11-19): paired
    /// on Gemini 3.8 Flash, the first 8,000 lift the sender +0.107 over the first 3,000, all on the letters that run
    /// past 3,000 (`segbench-results/ent-8k-paired.md`).
    public static let textCap = 8000
    /// The default for other models on this Mac, and the window Apple's name tagger reads.
    public static let macTextCap = 3000
    /// A quote with this many letters or more may be found at edit distance `nearDistance`.
    static let nearLetters = 5
    static let nearDistance = 2

    /// The part of the document the call sends and the check reads: the first `cap` Unicode scalars, as the bench
    /// cuts Python strings (a CR LF or an accented letter is one Swift Character but two scalars).
    public static func sent(_ text: String, cap: Int = textCap) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.prefix(cap)))
    }

    public static func prompt(text: String, cap: Int = textCap) -> String {
        """
        You are extracting correspondence metadata from one document in a historical archive: a letter, memo or telegram. The text below was read from a photograph by machine OCR and may contain recognition errors.

        ---
        \(sent(text, cap: cap))
        ---

        Respond with ONLY a JSON object of this shape:
        {"sender": [{"name": "...", "quote": "..."}], "recipient": [{"name": "...", "quote": "..."}], "sending_place": [{"name": "...", "quote": "..."}]}

        Rules:
        - "sender": the person who wrote or signed the document (a signature, a typed name under the closing, a "From:" line). If no person is named as its writer, the organisation it comes from. Typist's initials and enclosures are not senders.
        - "recipient": the person or people it is addressed to (the inside address, a "To:" line, the salutation). List each addressee. Copies ("cc") are not recipients.
        - "sending_place": where it was sent from (the letterhead's or the dateline's city), as "City, State" or "City, Country". Only a place the document writes (a dateline, a letterhead or an address): an empty list when it writes none, never a place inferred from an institution's name, the collection or other documents.
        - "name": the normalised name, as "Given Surname" without titles (no Mr., Dr., Professor, President); correct obvious OCR errors in it.
        - "quote": the name exactly as it is written in the OCR text above, recognition errors included, copied character for character; null when the name is not written in the text (for example only a role is written, such as "Dear Mr. President", and you know who held it).
        - Use an empty list for a field the document does not let you fill. Use only this document.
        """
    }

    // MARK: The evidence check

    public enum Evidence: Equatable, Sendable, Codable {
        /// The quote is in the document's own text, at this edit distance (0, or up to `nearDistance`).
        case quoted(distance: Int)
        /// No quote, or one the text does not hold: the name is written marked inferred (owner, 2026-11-06).
        case inferred(why: String)
    }

    public static let noQuote = "no quote"
    public static let quoteNotInText = "quote not in the text"

    /// Whether `quote` is in the document's text (the part the call sent): whitespace folded, case ignored, exactly,
    /// or at edit distance 2 when the quote has five letters or more. `ent_feature.evidence` is the same rule.
    public static func evidence(quote: String?, in text: String, cap: Int = textCap) -> Evidence {
        let q = fold(quote ?? "")
        guard !q.isEmpty else { return .inferred(why: noQuote) }
        let t = fold(sent(text, cap: cap))
        let d = bestDistance(Array(q.unicodeScalars), in: Array(t.unicodeScalars), cap: nearDistance + 1)
        if d == 0 { return .quoted(distance: 0) }
        if letterCount(q) >= nearLetters, d <= nearDistance { return .quoted(distance: d) }
        return .inferred(why: quoteNotInText)
    }

    static func fold(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
    }

    static func letterCount(_ s: String) -> Int {
        s.unicodeScalars.filter { $0.properties.isAlphabetic }.count
    }

    /// The smallest edit distance between `q` and any stretch of `t` (Sellers' approximate substring match), capped.
    static func bestDistance(_ q: [Unicode.Scalar], in t: [Unicode.Scalar], cap: Int) -> Int {
        guard !q.isEmpty else { return 0 }
        var prev = [Int](repeating: 0, count: t.count + 1)
        var cur = prev
        for i in 1...q.count {
            cur[0] = i
            var rowMin = i
            if !t.isEmpty {
                for j in 1...t.count {
                    cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (q[i - 1] == t[j - 1] ? 0 : 1))
                    rowMin = min(rowMin, cur[j])
                }
            }
            swap(&prev, &cur)
            if rowMin >= cap { return cap }
        }
        return min(prev.min() ?? cap, cap)
    }

    // MARK: The reply

    public struct Name: Equatable, Sendable, Codable {
        public let name: String
        /// The model's quote as it answered it (kept when the check found it; dropped from the sidecar otherwise).
        public let quote: String?
        public let evidence: Evidence

        /// high: quoted exactly; medium: quoted at edit distance 1 or 2; low: inferred.
        public var confidence: String {
            switch evidence {
            case .quoted(let d): return d == 0 ? "high" : "medium"
            case .inferred: return "low"
            }
        }

        public init(name: String, quote: String?, evidence: Evidence) {
            self.name = name
            self.quote = quote
            self.evidence = evidence
        }
    }

    public struct Fields: Equatable, Sendable, Codable {
        public var senders: [Name] = []
        public var recipients: [Name] = []
        public var sendingPlaces: [Name] = []

        public init(senders: [Name] = [], recipients: [Name] = [], sendingPlaces: [Name] = []) {
            self.senders = senders
            self.recipients = recipients
            self.sendingPlaces = sendingPlaces
        }
    }

    private static let unknownWords: Set<String> = ["", "null", "none", "unknown", "n/a"]

    /// The reply's three fields with each name checked against `text`, or nil when the reply is not a JSON object.
    /// A field may come as a list of `{name, quote}`, a list of strings or one string; empty and "Unknown"-like names
    /// are dropped and a repeated name kept once (`ent_feature.names`).
    public static func parse(_ raw: String, documentText text: String, cap: Int = textCap) -> Fields? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = s.firstIndex(of: "{"), let end = s.lastIndex(of: "}"), start <= end {
            s = String(s[start...end])
        } else {
            return nil
        }
        guard let data = s.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func names(_ value: Any?) -> [Name] {
            guard let value, !(value is NSNull) else { return [] }
            let items = (value as? [Any]) ?? [value]
            var out: [Name] = []
            var seen: Set<String> = []
            for item in items {
                var name: String?
                var quote: String?
                if let str = item as? String {
                    name = str
                } else if let obj = item as? [String: Any] {
                    name = obj["name"] as? String
                    quote = obj["quote"] as? String
                }
                let n = (name ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                let key = n.lowercased()
                guard !unknownWords.contains(key), !seen.contains(key) else { continue }
                seen.insert(key)
                out.append(Name(name: n, quote: quote, evidence: evidence(quote: quote, in: text, cap: cap)))
            }
            return out
        }
        return Fields(senders: names(json["sender"]), recipients: names(json["recipient"]),
                      sendingPlaces: names(json["sending_place"]))
    }
}
