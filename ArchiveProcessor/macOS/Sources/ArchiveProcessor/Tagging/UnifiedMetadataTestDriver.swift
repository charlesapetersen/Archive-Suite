#if DEBUG // a test driver, compiled out of Release
import Foundation
import ArchiveCore

/// W49.proc-metadata-unified-apply — section 7 of `scripts/test-date-route.sh` (run by `DateRouteTestDriver`): the one
/// metadata call's prompt against the bench's own renderings (`segbench/fixtures/metadata-unified-app-cases.json`,
/// written by `test_metadata_unified_app.py write`, path in `UNIFIED_METADATA_CASES`), its window, and what each part
/// of a reply becomes: the tags, the date as a trace with the sent text as its context, the checked names, the item
/// fields with their definitions applied, and the enclosure proposal. Pure: no network, no file but the fixture.
@MainActor
enum UnifiedMetadataTestDriver {
    private static var lines: [String] = []

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        lines.append("\(ok ? "PASS" : "FAIL"): 7 \(name)\(ok || detail.isEmpty ? "" : " — \(detail)")")
    }

    private static func near(_ label: String, _ text: String) -> DateRoute.Neighbour {
        let dist = label.hasPrefix("P") ? Int(label.dropFirst()) ?? 1 : -(Int(label.dropFirst()) ?? 1)
        return DateRoute.Neighbour(label: label, dist: dist, text: text, file: label + ".pdf")
    }

    /// The section's lines, each PASS or FAIL.
    static func run(casesPath: String?) -> [String] {
        lines = []
        cases(casesPath)
        window()
        reply()
        dating()
        enclosure()
        return lines
    }

    private static func cases(_ path: String?) {
        guard let path, let data = FileManager.default.contents(atPath: path),
              let js = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cases = js["cases"] as? [[String: Any]], !cases.isEmpty else {
            check("the bench's rendered prompts are readable", false, path ?? "UNIFIED_METADATA_CASES not set")
            return
        }
        for c in cases {
            let id = c["id"] as? String ?? "?"
            let ns = ((c["near"] as? [[String]]) ?? []).map { near($0[0], $0[1]) }
            let got = UnifiedMetadata.prompt(text: c["text"] as? String ?? "", near: ns,
                                             dayFirst: c["day_first"] as? Bool ?? false)
            let want = c["prompt"] as? String ?? ""
            let at = zip(got.unicodeScalars, want.unicodeScalars).enumerated().first { $0.element.0 != $0.element.1 }?.offset
            check("\(id): prompt byte for byte", got == want,
                  "first difference at \(at.map(String.init) ?? "the end"); lengths \(got.count)/\(want.count)")
        }
    }

    private static func window() {
        let short = String(repeating: "a", count: 8000)
        check("window: 8,000 characters sent whole", UnifiedMetadata.window(short) == short)
        let long = String(repeating: "h", count: 6000) + String(repeating: "m", count: 1) + String(repeating: "t", count: 2000)
        let w = UnifiedMetadata.window(long)
        check("window: 8,001 characters as head 6,000 + marker + tail 2,000",
              w == String(repeating: "h", count: 6000) + UnifiedMetadata.omission + String(repeating: "t", count: 2000))
        let vocab = UnifiedMetadata.prompt(text: "x", near: [], dayFirst: false, vocabulary: ["Budget", "Labor"])
        check("vocabulary: the subject rule names the list, the measured rule is gone",
              vocab.contains("controlled vocabulary: [\"Budget\", \"Labor\"]")
                && !vocab.contains(UnifiedMetadata.subjectRule))
        check("order: a day-first collection reads day before month",
              UnifiedMetadata.prompt(text: "x", near: [], dayFirst: true).contains("this collection reads day before month."))
    }

    static let letter = "ACME WORKS\nBoston, Massachusetts\nMarch 3, 1947\n\nMr. John Smith\n12 Elm Street\nSalem, Oregon\n\n"
        + "Dear Mr. Smith,\nI enclose a copy of the report.\n\nSincerely,\nMary Jones"

    static let fullReply = """
        ```json
        {"kind": "letter", "title": {"value": "Not a title", "quote": null}, "byline": [{"name": "Mary Jones", "quote": "Mary Jones"}],
         "publication": {"value": "The Globe", "quote": null}, "publication_date": {"value": "1947-03-03", "quote": "March 3, 1947"},
         "sender": [{"name": "Mary Jones", "quote": "Mary Jones"}, {"name": "unknown", "quote": null}],
         "recipient": [{"name": "John Smith", "quote": "Mr. John Smlth"}, {"name": "Jane Roe", "quote": "Jane Roe"}],
         "sending_place": [{"name": "Boston, Massachusetts", "quote": "Boston, Massachusetts"}],
         "recipient_place": [{"name": "Salem, Oregon", "quote": "Salem, Oregon"}],
         "date": {"year": 1947, "month": 3, "day": 3, "lo": 1947, "hi": 1947, "date_uncertain": false, "source": "self", "quote": "March 3, 1947"},
         "subject_tags": ["steel production", "OCR Poor", "labor contracts"],
         "enclosure": {"announces": true, "announces_quote": "I enclose a copy of the report", "sent_with_previous": false,
                       "sent_with_quote": null, "confidence": 0.1}}
        ```
        """

    private static func reply() {
        guard let r = UnifiedMetadata.parse("<think>first</think>" + fullReply) else {
            check("a fenced reply after a thinking block parses", false)
            return
        }
        check("a fenced reply after a thinking block parses", true)
        check("no JSON, or JSON with none of the fields, is no reply",
              UnifiedMetadata.parse("sorry") == nil && UnifiedMetadata.parse("{\"error\": \"quota\"}") == nil)
        check("an unknown kind reads as other", UnifiedMetadata.parse("{\"kind\": \"diary\"}")?.kind == "other")

        let t = UnifiedMetadata.tags(r, vocabulary: [])
        check("tags: date, subjects without OCR Poor, kind, names and places",
              t.year == "1947" && t.month == GeneratedTags.monthTag(3) && t.day == "Day 3" && !t.dateUncertain
                && t.subjectTags == ["steel production", "labor contracts"] && t.format == "letter"
                && t.authorName == "Mary Jones" && t.recipientName == "John Smith; Jane Roe"
                && t.authorLocation == "Boston, Massachusetts" && t.recipientLocation == "Salem, Oregon"
                && t.publicationName == "The Globe",
              "\(t.year ?? "-") \(t.month ?? "-") \(t.day ?? "-") \(t.subjectTags) \(t.authorName ?? "-") \(t.recipientName ?? "-")")
        let held = UnifiedMetadata.tags(r, vocabulary: ["Labor Contracts"])
        check("tags: subjects held to the collection's vocabulary", held.subjectTags == ["Labor Contracts"],
              "\(held.subjectTags)")
        let undated = UnifiedMetadata.tags(UnifiedMetadata.parse("{\"kind\": \"memo\", \"date\": {\"year\": null}}")!,
                                           vocabulary: [])
        check("tags: no year is Date Uncertain", undated.year == nil && undated.dateUncertain)

        let names = UnifiedMetadata.names(r, text: letter)
        check("names: the unknown sender dropped, each quote checked in the sent text (one at edit distance 1)",
              names.senders.map(\.name) == ["Mary Jones"] && names.senders.first?.evidence == .quoted(distance: 0)
                && names.recipients.first?.evidence == .quoted(distance: 1)
                && names.recipients.last?.evidence == .inferred(why: EntityExtractor.quoteNotInText),
              "\(names.recipients.map(\.evidence))")
        let longLetter = letter + "\n" + String(repeating: "Body text of the long letter. ", count: 400) + "\nYours,\nPeter Quill"
        let tail = UnifiedMetadata.names(UnifiedMetadata.parse("{\"sender\": [{\"name\": \"Peter Quill\", \"quote\": \"Peter Quill\"}]}")!,
                                         text: longLetter)
        check("names: a signature in the last 2,000 characters of a long letter is quoted",
              tail.senders.first?.evidence == .quoted(distance: 0))

        let f = UnifiedMetadata.itemReading(r)
        check("item fields: a letter keeps no title, byline, publication or issue date; its recipient place stays",
              f.kind == "letter" && f.title == nil && f.byline.isEmpty && f.publication == nil && f.publicationDate == nil
                && f.recipientPlace == ["Salem, Oregon"], "\(f)")
        let article = UnifiedMetadata.parse("""
            {"kind": "newspaper article", "title": {"value": "MILL STRIKE ENDS", "quote": "MILL STRIKE ENDS"},
             "byline": [{"name": "Ann Lee", "quote": "By Ann Lee"}], "publication": {"value": "The Globe", "quote": "THE GLOBE"},
             "publication_date": {"value": "1951-5-2", "quote": "May 2, 1951"}}
            """)!
        let a = ItemFieldResult(route: "r", outcome: .read(UnifiedMetadata.itemReading(article))).filled
        check("item fields: a published piece fills title, byline, publication and issue date through the fill verdicts",
              a?.title == "MILL STRIKE ENDS" && a?.byline == ["Ann Lee"] && a?.publication == "The Globe"
                && a?.publicationDate == "1951-05-02" && a?.quotes["byline"] == "By Ann Lee", "\(String(describing: a))")
    }

    private static func dating() {
        let filler = String(repeating: "Minutes of the meeting continued. ", count: 150)
        let text = filler + "\nSigned at Boston, June 4, 1958."
        let input = DateRoute.Input(text: text, near: [], pages: [])
        let reply = UnifiedMetadata.parse("""
            {"date": {"year": 1958, "month": 6, "day": 4, "lo": 1958, "hi": 1958, "date_uncertain": false, "source": "self",
             "quote": "June 4, 1958"}}
            """)!
        let tr = UnifiedMetadata.trace(reply)
        check("date: the reply's date reads as a trace with its own quote",
              tr.parsed && tr.year == 1958 && !tr.uncertain && tr.evidence?["neighbour"] == "self"
                && tr.evidence?["quote"] == "June 4, 1958")
        let ctx = UnifiedMetadata.context(text: text, near: [])
        let d = DateRoute.decide(text: input.text, near: [], trace: tr, image: nil, imageNote: DateRoute.imageNotNeeded,
                                 context: ctx)
        check("date: a quote past the trace's 3,000 characters is checked against the window this call sent",
              d.check.verdict == "valid" && d.year == 1958 && d.evidenceClass == .text && !d.dateUncertain
                && d.month == 6 && d.day == 4 && d.context == ctx,
              "\(d.check.verdict) \(d.check.reason) \(String(describing: d.year)) \(d.evidenceClass)")
        let without = DateRoute.decide(text: input.text, near: [], trace: tr, image: nil, imageNote: DateRoute.imageNotNeeded)
        check("date: the trace's own context would not hold it", without.check.verdict == "unsupported")

        let ns = [near("P1", "Dear Sir,\nWashington, May 2, 1947\nThe enclosed report.")]
        let est = UnifiedMetadata.parse("""
            {"date": {"year": 1947, "month": null, "lo": 1946, "hi": 1948, "date_uncertain": true, "source": "P1",
             "quote": "May 2, 1947"}}
            """)!
        let e = DateRoute.decide(text: "An undated list of names.", near: ns, trace: UnifiedMetadata.trace(est), image: nil,
                                 imageNote: DateRoute.imageNoRoute,
                                 context: UnifiedMetadata.context(text: "An undated list of names.", near: ns))
        check("date: a neighbour's year with its quote is an estimate, Date Uncertain",
              e.year == 1947 && e.evidenceClass == .estimate && e.dateUncertain && e.sourceFile == "P1.pdf",
              "\(String(describing: e.year)) \(e.evidenceClass) \(e.check.reason)")
        let bad = UnifiedMetadata.parse("""
            {"date": {"year": 1949, "lo": 1949, "hi": 1949, "date_uncertain": true, "source": "P1", "quote": "May 2, 1949"}}
            """)!
        let b = DateRoute.decide(text: "An undated list of names.", near: ns, trace: UnifiedMetadata.trace(bad), image: nil,
                                 imageNote: DateRoute.imageNoRoute,
                                 context: UnifiedMetadata.context(text: "An undated list of names.", near: ns))
        check("date: a quote not in the neighbour gives no year", b.year == nil && b.check.verdict == "unsupported")
    }

    private static func enclosure() {
        let ns = [near("P1", "Dear Dr. Brown,\nI am sending you the budget memo with this letter.\nYours, A. Smith")]
        let text = "MEMORANDUM\nTo: Budget Committee\nSubject: 1952 estimates"
        let sent = UnifiedMetadata.parse("""
            {"enclosure": {"announces": false, "sent_with_previous": true,
             "sent_with_quote": "I am sending you the budget memo with this letter", "confidence": 0.8}}
            """)!
        let p = UnifiedMetadata.enclosure(sent, text: text, near: ns)
        check("enclosure: sent with P1 in P1's words is proposed", p?.proposesSentWithPrevious == true && p?.confidence == 0.8)
        let unquoted = UnifiedMetadata.parse("""
            {"enclosure": {"announces": true, "announces_quote": "I enclose the minutes", "sent_with_previous": true,
             "sent_with_quote": "P1", "confidence": 0.9}}
            """)!
        let u = UnifiedMetadata.enclosure(unquoted, text: text, near: ns)
        check("enclosure: words the texts do not hold propose nothing",
              u?.announces == true && u?.announcesQuoted == false && u?.proposesSentWithPrevious == false)
        let first = UnifiedMetadata.enclosure(sent, text: text, near: [])
        check("enclosure: the first document in a folder is never sent with a previous one",
              first?.proposesSentWithPrevious == false)
        check("enclosure: no object is no proposal",
              UnifiedMetadata.enclosure(UnifiedMetadata.parse("{\"kind\": \"memo\"}")!, text: text, near: ns) == nil)
    }
}
#endif
