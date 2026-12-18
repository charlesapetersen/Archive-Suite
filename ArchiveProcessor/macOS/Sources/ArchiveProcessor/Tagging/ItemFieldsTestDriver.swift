#if DEBUG // a test driver, compiled out of Release
import Foundation
import ImageIO
import UniformTypeIdentifiers
import ArchiveCore
import PDFKit
import ProcessorCore

/// Headless, key-free ($0) self-test of the item fields (W47.item-fields-build), gated by `ITEM_FIELDS_TEST=1`
/// (`scripts/test-item-fields.sh`). No real network: every request goes to `NetworkSession.testTransport`, and the
/// driver stops before any call if that seam is not active. No Keychain read, no window, never the corpus: the end to
/// end part writes scratch images, PDFs and catalogue journals under a temporary folder and removes it.
///
///   1. Parsing a reply as the bench does (`item_fields.parse` and `by_definition`), and the marked text.
///   2. The fill policy: which fields fill on which kinds; an all-capitals title in title case on the header.
///   3. Catalogue field values, fallbacks and evidence.
///   4. End to end through `performTaggingPhase` on a remote gateway: the one metadata call
///      (W49.proc-metadata-unified-apply) made with the page images and the measured model, its item fields' eligible
///      values in the catalogue fields, and the PDF headers. A direct provider makes the one call text only and takes
///      no item fields from it; a run without a catalogue record takes none either. A model on this Mac keeps the
///      separate calls and the Mac item-field route.
///   5. The page-2 header lines (SPEC §2-page PDF): written at render time and by the after-the-call rewrite, read
///      back by Core's parser with every other line and the body unchanged.
///   6. The Cost Estimate (W49.proc-fix-s041, suspect S-041): a term for every kind of call part 4's runs made (the
///      date, now from the one call, the image pass, and the item fields, now from the one call on the measured route)
///      and none for a kind they did not, and its figures for W40.d1's runs.
@MainActor
enum ItemFieldsTestDriver {
    nonisolated static let envKey = "ITEM_FIELDS_TEST"
    private static var didRun = false
    private static var lines: [String] = []
    private static var failures = 0

    static func runIfRequested() {
        guard !didRun, ProcessInfo.processInfo.environment[envKey] == "1" else { return }
        didRun = true
        Task { await run() }
    }

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        lines.append("\(ok ? "PASS" : "FAIL"): \(name)\(ok || detail.isEmpty ? "" : " — \(detail)")")
        if !ok { failures += 1 }
    }

    static func run() async {
        parsing()
        policy()
        catalogueFields()
        headerLines()
        await endToEnd()
        estimateFigures()
        lines.append(failures == 0 ? "ALL PASS" : "FAILURES \(failures)")
        let text = lines.joined(separator: "\n") + "\n"
        if let out = ProcessInfo.processInfo.environment["ITEM_FIELDS_TEST_OUT"] {
            try? text.write(toFile: out, atomically: true, encoding: .utf8)
        } else {
            print(text)
        }
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: 1. Parsing

    private static func parsing() {
        typealias X = ItemFieldExtractor
        let article = """
        <think>a newspaper piece</think>```json
        {"kind": "Newspaper Article", "title": "  Senate  Passes \\"Tax\\" Bill ", "byline": "By John Smith",
         "publication": "The New York Times", "publication_date": "1967-5-22",
         "recipient_place": ["City, State"], "quotes": {"title": "Senate Passes", "byline": ["By", "John Smith"],
         "publication": null}}
        ```
        """
        guard let a = X.parse(article) else { check("1 a fenced reply with a think block parses", false); return }
        check("1 kind lowercased, title's whitespace folded", a.kind == "newspaper article"
              && a.title == "Senate Passes \"Tax\" Bill", "\(a.kind ?? "") \(a.title ?? "")")
        check("1 a byline string is a one-name list, the date zero-padded",
              a.byline == ["By John Smith"] && a.publicationDate == "1967-05-22", "\(a.byline) \(a.publicationDate ?? "")")
        check("1 a placeholder place is dropped", a.recipientPlace.isEmpty)
        check("1 quotes kept, a list joined, a null left out",
              a.quotes == ["title": "Senate Passes", "byline": "By John Smith"], "\(a.quotes)")
        let letter = X.parse(#"{"kind": "letter", "title": "Re: budget", "byline": ["A B"], "publication": "Times", "publication_date": "1958", "recipient_place": ["Boston, MA", {"name": "Unknown"}, ""]}"#)
        check("1 a letter has no title, byline, publication or publication date (by_definition)",
              letter?.title == nil && letter?.byline == [] && letter?.publication == nil && letter?.publicationDate == nil)
        check("1 a letter keeps its recipient place, an empty name dropped",
              letter?.recipientPlace == ["Boston, MA", "Unknown"], "\(letter?.recipientPlace ?? [])")
        let memo = X.parse(#"{"kind": "memo", "title": "Budget", "publication": "x"}"#)
        check("1 a memo keeps its subject line as a title", memo?.title == "Budget" && memo?.publication == nil)
        check("1 an unknown kind is other, a missing one nil",
              X.parse(#"{"kind": "pamphlet"}"#)?.kind == "other" && X.parse("{}")?.kind == nil)
        check("1 dates: a bad month drops month and day, a bad day the day, junk nil",
              X.date("1967-13-02") == "1967" && X.date("1967-02-40") == "1967-02" && X.date("May 1967") == nil
              && X.date(1967) == "1967" && X.date("null") == nil && X.date("67") == "67",
              "month=\(X.date("1967-13-02") ?? "-") day=\(X.date("1967-02-40") ?? "-") year=\(X.date("67") ?? "-")")
        check("1 null-like words are nil", X.clean("Not stated") == nil && X.clean(" - ") == nil && X.clean(true) == nil)
        check("1 a reply with no JSON object gives nil", X.parse("I cannot read this.") == nil)

        let texts = (1...12).map { "text \($0)  \n" }
        let marked = X.markedText(texts)
        check("1 a long document sends pages 1-8 and 11-12, each marked of 12",
              marked.hasPrefix("[page 1 of 12]\ntext 1\n\n[page 2 of 12]") && marked.contains("[page 8 of 12]")
              && !marked.contains("[page 9 of 12]") && marked.hasSuffix("[page 12 of 12]\ntext 12"))
        check("1 the pages sent match the text marks", X.capped(Array(1...12)) == [1, 2, 3, 4, 5, 6, 7, 8, 11, 12]
              && X.capped(Array(1...10)) == Array(1...10))
        let long = X.markedText([String(repeating: "é", count: 20000)])
        check("1 the text is cut at 16,000 scalars", long.unicodeScalars.count == X.textCap)
        let p = X.prompt(texts: ["hello"])
        check("1 the prompt carries the marked text where the bench puts it",
              p.hasSuffix("OCR text:\n---\n[page 1 of 1]\nhello\n---") && p.hasPrefix("You are labelling catalogue fields")
              && !p.contains("{text}"))
    }

    // MARK: 2. The fill policy

    private static func policy() {
        typealias P = ItemFieldPolicy
        check("2 kind and publication fill on every kind",
              P.withheld(.kind, kind: nil) == nil && P.withheld(.publication, kind: "speech") == nil)
        check("2 title fills on every kind",
              P.withheld(.title, kind: "newspaper article") == nil && P.withheld(.title, kind: "memo") == nil
              && P.withheld(.title, kind: nil) == nil)
        let cases: [(String, String)] = [
            ("ECONOMICS OF PROGRAMMING PRODUCTION", "Economics of Programming Production"),
            ("ARE OUR UNIVERSITIES LETTING US DOWN?", "Are Our Universities Letting Us Down?"),
            ("THE 100 MOST POWERFUL PEOPLE IN SILICON VALLEY", "The 100 Most Powerful People in Silicon Valley"),
            ("A COLLEGE MYTH: 'PRESTIGE' ISN'T ALWAYS THE KEY", "A College Myth: 'Prestige' Isn't Always the Key"),
            ("ASIAN-AMERICAN RATES AND THE U.S. TV PART II", "Asian-American Rates and the U.S. TV Part II"),
            ("CORPORATE CULTURE: THE HARD VALUES", "Corporate Culture: The Hard Values"),
            ("LETTERS TO THE", "Letters to The"),
            ("How Harvard Finds Freshmen In a Deluge", "How Harvard Finds Freshmen In a Deluge"),
            ("CORPORATE CULTURE The hard-to-change values", "CORPORATE CULTURE The hard-to-change values"),
            ("1979", "1979"),
            ("MCGOVERN AND O'BRIEN ON THE FBI AND AFL-CIO", "McGovern and O'Brien on the FBI and AFL-CIO"),
            ("U.S.-SOVIET TRADE—AND MORE", "U.S.-Soviet Trade—And More"),
            ("MY WAY: MIX", "My Way: Mix"),
            ("", ""), ("- —", "- —"),
        ]
        for (read, shown) in cases {
            let got = ItemFieldResult.titleCased(read)
            check("2 title case: \(read)", got == shown, got)
        }
        check("2 byline and publication date fill on published kinds only",
              P.withheld(.byline, kind: "report") == nil && P.withheld(.publicationDate, kind: "clipping") == nil
              && P.withheld(.byline, kind: "speech") != nil && P.withheld(.publicationDate, kind: nil) != nil)
        check("2 recipient place fills on correspondence only",
              P.withheld(.recipientPlace, kind: "telegram") == nil && P.withheld(.recipientPlace, kind: "report") != nil)
        let gw = GatewayConfig(baseURL: "https://gateway.test/v1", modelID: "m", displayName: "Gateway")
        let mac = GatewayConfig(baseURL: "http://127.0.0.1:1234/v1", modelID: "q", displayName: "Q", localModel: true)
        let agent = LocalAgentConfig(tool: .claude, binaryPath: "/test/claude")
        check("2 remote gateway keeps precedence and its own fill rules",
              P.route(gateway: gw, localAgent: nil, readsCatalogueFacts: true, macEnabled: true)?.isMac == false)
        check("2 a Mac or Local Agent runs local item fields by default",
              P.route(gateway: mac, localAgent: nil, readsCatalogueFacts: true, macEnabled: true)?.isMac == true
              && P.route(gateway: gw, localAgent: agent, readsCatalogueFacts: true, macEnabled: true)?.isMac == true)
        check("2 skip for an ineligible run, Mac opt-out, or a direct provider",
              P.route(gateway: gw, localAgent: nil, readsCatalogueFacts: false, macEnabled: true) == nil
              && P.route(gateway: mac, localAgent: nil, readsCatalogueFacts: true, macEnabled: false) == nil
              && P.route(gateway: nil, localAgent: nil, readsCatalogueFacts: true, macEnabled: true) == nil)
        let image = ItemFieldExtractor.Reading(kind: "speech", title: "Other field", byline: ["Wrong"],
                                               publicationDate: "1950", recipientPlace: ["Wrong"])
        let text = ItemFieldExtractor.Reading(kind: "newsletter", byline: ["Wrong"], publicationDate: "1967")
        func reusable(_ visual: ItemFieldExtractor.Reading?, _ words: ItemFieldExtractor.Reading?) -> Bool {
            let fields = ItemFieldResult(route: ItemFieldExtractor.macRoute, outcome: .mac(image: visual, text: words))
            return OCRProcessor.answeredForResume(names: nil, dating: nil, fields: fields, requiresMacPair: true)
        }
        check("2 only a complete managed pair can skip re-reading on resume",
              reusable(image, text) && !reusable(image, nil) && !reusable(nil, text) && !reusable(nil, nil))
        let mixed = ItemFieldPolicy.macFields(image: image, text: text)
        check("2 the text model's own kind can allow its date even when the image model's kind does not",
              mixed.kind == "speech" && mixed.publicationDate == "1967" && mixed.byline.isEmpty
              && mixed.title == nil && mixed.publication == nil && mixed.recipientPlace.isEmpty)
    }

    // MARK: 3. Catalogue field values, fallbacks and evidence

    private static func catalogueFields() {
        let baseline = GeneratedTags(format: "newspaper article", recipientLocation: "Tagging Place",
                                     publicationName: "Tagging Paper")
        func fields(_ result: ItemFieldResult?) -> ProcessorCatalogueRecord.DocumentFields {
            ProcessorCatalogueRecord.documentFields(tags: baseline, type: nil, dateIsUserSet: false,
                                                     subjectsAreUserSet: false, dating: nil,
                                                     itemFields: result, entities: nil)
        }
        let failedMac = ItemFieldResult(route: ItemFieldExtractor.macRoute, outcome: .mac(image: nil, text: nil))
        check("3 a failed Mac route supplies no fields", failedMac.filled == nil && failedMac.headerFields.isEmpty)
        let route = "Gateway · gemini-3.7-flash"
        var reading = ItemFieldExtractor.Reading(kind: "newspaper article", title: "A Headline", byline: ["John Smith"],
                                                 publication: "The Times", publicationDate: "1967-05",
                                                 recipientPlace: [], quotes: ["title": "A Headline", "byline": "John Smith"])
        let record = fields(ItemFieldResult(route: route, outcome: .read(reading)))
        check("3 the catalogue holds the filled values and their route",
              record.documentKind?.value == "newspaper article" && record.byline?.value == ["John Smith"]
              && record.publication?.value == "The Times" && record.publicationDate?.value?.date.wireValue == "1967-05"
              && record.title?.value == "A Headline" && record.title?.evidence?.first?.route == route)
        check("3 the catalogue holds the given quotes",
              record.title?.evidence?.first?.quote == "A Headline" && record.byline?.evidence?.first?.quote == "John Smith")
        check("3 outside correspondence the tagging call's recipient place stands",
              record.recipientPlaces?.value == ["Tagging Place"])
        reading.kind = "speech"
        let speech = fields(ItemFieldResult(route: route, outcome: .read(reading)))
        check("3 the catalogue omits a withheld byline and publication date",
              speech.byline == nil && speech.publicationDate == nil && speech.publication?.value == "The Times")
        let letter = fields(ItemFieldResult(route: route, outcome: .read(.init(kind: "letter", recipientPlace: ["Boston, MA"]))))
        check("3 the item-field call's recipient place takes precedence on a letter",
              letter.documentKind?.value == "letter" && letter.recipientPlaces?.value == ["Boston, MA"]
              && letter.recipientPlaces?.evidence?.first?.route == route)
        let plain = fields(nil)
        let failed = fields(ItemFieldResult(route: route, outcome: .failed("the call failed")))
        check("3 an absent or failed call keeps the tagging call's fields",
              plain.title == nil && plain.publication?.value == "Tagging Paper" && plain.recipientPlaces?.value == ["Tagging Place"]
              && failed.title == nil && failed.publication?.value == "Tagging Paper" && failed.publication?.evidence == nil)
    }

    // MARK: 5. The page-2 header lines

    private static func headerLines() {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("APItemHeader-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        guard let model = OpenRouterRoute.catalog.first?.model else { check("5 a model", false); return }
        let image = tmp.appendingPathComponent("scan_001.jpg")
        writeJPEG(image)
        let text = "SENATE ACTS\nBy Mary Jones\n\nThe Senate passed the bill."
        let result = OCRResult(text: text, classification: .documentStart, errorMessage: nil, errorCode: nil)
        let pdf = tmp.appendingPathComponent("scan_001.pdf")
        _ = try? PDFGenerator().generate(imageURL: image, result: result, model: model, outputURL: pdf,
                                         originalFileName: "scan_001.jpg",
                                         sourceDates: PDFSourceDates(documentDate: "1967"), pageKind: .printed)
        guard let original = try? Data(contentsOf: pdf),
              let oldHeader = PDFDocument(data: original)?.page(at: 1).map({ PDFHeaderParser.parse($0) })?.header else {
            check("5 a generated pair", false); return
        }
        let fields = ItemFieldResult(route: "g", outcome: .read(.init(
            kind: "newspaper article", title: "SENATE ACTS", byline: ["Mary Jones", "John Smith"], publication: "The Sun",
            publicationDate: "1967-03-02"))).headerFields
        check("5 the header fields: the filled ones, the byline joined, the title in title case",
              fields == PDFItemFields(documentKind: "newspaper article", title: "Senate Acts",
                                      byline: "Mary Jones; John Smith",
                                      publication: "The Sun", publicationDate: "1967-03-02"), "\(fields)")
        let gen = PDFGenerator()
        // W49.storage-drop-dead-copies: no step adds item-field lines to a generated header any more (the catalogue
        // record holds the fields). An older file can still carry them, and a class rewrite must keep them.
        let headerFields = PDFSourceDates(documentDate: "1967", dateEvidence: "image; page 1", itemFields: fields)
        let olderURL = tmp.appendingPathComponent("older.pdf")
        _ = try? gen.generate(imageURL: image, result: result, model: model, outputURL: olderURL,
                              originalFileName: "scan_001.jpg", sourceDates: headerFields, pageKind: .printed)
        guard let added = try? Data(contentsOf: olderURL) else { check("5 an older pair with the lines", false); return }
        let back = PDFDocument(data: added)?.page(at: 1).map { PDFHeaderParser.parse($0) }
        var expected = oldHeader
        expected.dateEvidence = "image; page 1"
        expected.itemFields = fields
        check("5 an older file's lines parse after the evidence line; every other line and the body as generated",
              back?.header == expected && PDFGenerator.squashed(back?.body ?? "") == PDFGenerator.squashed(text)
              && back?.header?.documentDate == "1967", "\(String(describing: back))")
        if case .rewrite(let boxed) = gen.classificationRewrite(of: added, sourceName: "scan_001.jpg", classification: "Box",
                                                                body: text, textColumns: 1) {
            var want = expected
            want.classification = "Box"
            check("5 a class rewrite keeps the older lines",
                  PDFDocument(data: boxed)?.page(at: 1).map { PDFHeaderParser.parse($0) }?.header == want)
        } else { check("5 a class rewrite keeps the older lines", false) }
        let long = PDFItemFields(documentKind: "report", publication: PDFItemFields.lineValue(String(repeating: "Long ", count: 40)))
        let longURL = tmp.appendingPathComponent("long.pdf")
        _ = try? gen.generate(imageURL: image, result: result, model: model, outputURL: longURL, originalFileName: "scan_001.jpg",
                              textColumns: 2, sourceDates: PDFSourceDates(documentDate: "1967", itemFields: long), pageKind: .printed)
        if let longData = try? Data(contentsOf: longURL),
           case .rewrite(let l) = gen.classificationRewrite(of: longData, sourceName: "scan_001.jpg", classification: "Box",
                                                            body: text, textColumns: 2) {
            let lp = PDFDocument(data: l)?.page(at: 1).map { PDFHeaderParser.parse($0) }
            check("5 an older long value is kept fitted to one line and reads back whole (two text columns)",
                  lp?.header?.itemFields == long && PDFGenerator.squashed(lp?.body ?? "") == PDFGenerator.squashed(text),
                  "\(String(describing: lp?.header?.itemFields))")
        } else { check("5 an older long value is kept fitted to one line and reads back whole (two text columns)", false) }
        if case .skipped = gen.classificationRewrite(of: original, sourceName: "scan_002.jpg", classification: "Box",
                                                     body: text, textColumns: 1) {
            check("5 a header that names another file is left alone", true)
        } else { check("5 a header that names another file is left alone", false) }

        // W40.fix-processor-evidence-rewrite-name: a source name with a U+00A0, as the RG 165 photos have. PDFKit reads
        // it back as a space, so the script reads the name's characters with pypdf and checks the file with qpdf
        // (`ITEM_FIELDS_TEST_KEEP`); here, the file is written as `generate` writes one.
        let nbspName = "00009 \u{2014}\u{00A0}RG 165.jpg"
        let nbsp = tmp.appendingPathComponent("nbsp.pdf")
        _ = try? PDFGenerator().generate(imageURL: image, result: result, model: model, outputURL: nbsp,
                                         originalFileName: nbspName,
                                         sourceDates: PDFSourceDates(documentDate: "1918", dateEvidence: "image; page 1",
                                                                     itemFields: fields), pageKind: .printed)
        if let data = try? Data(contentsOf: nbsp),
           case .rewrite(let dated) = gen.classificationRewrite(of: data, sourceName: nbspName, classification: "Box",
                                                                body: text, textColumns: 1) {
            let bytes = String(decoding: dated, as: UTF8.self)
            let back = PDFDocument(data: dated)?.page(at: 1).map { PDFHeaderParser.parse($0) }?.header
            check("5 a U+00A0 name: rewritten keeping both kinds of line, as PDF/A, with no unwritten object",
                  back?.classification == "Box" && back?.dateEvidence == "image; page 1" && back?.itemFields == fields
                  && bytes.contains("<pdfaid:part>2</pdfaid:part>") && !bytes.contains("0000000000 00000 n"),
                  "\(String(describing: back))")
            if let keep = ProcessInfo.processInfo.environment["ITEM_FIELDS_TEST_KEEP"] {
                let dir = URL(fileURLWithPath: keep, isDirectory: true)
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try? data.write(to: dir.appendingPathComponent("nbsp-original.pdf"))
                try? dated.write(to: dir.appendingPathComponent("nbsp-dated.pdf"))
                try? Data(nbspName.utf8).write(to: dir.appendingPathComponent("nbsp-name.txt"))
            }
        } else { check("5 a U+00A0 name: rewritten keeping both kinds of line, as PDF/A, with no unwritten object", false) }

        // At render time (Live Capture's path): the lines after the source dates.
        let live = tmp.appendingPathComponent("live.pdf")
        var dates = PDFSourceDates(documentDate: "1958")
        dates.itemFields = PDFItemFields(documentKind: "letter", recipientPlace: "Boston, MA")
        _ = try? PDFGenerator().generate(imageURL: image, result: result, model: model, outputURL: live,
                                         originalFileName: "scan_001.jpg", sourceDates: dates, pageKind: .typewritten)
        let lh = PDFDocument(url: live)?.page(at: 1).map { PDFHeaderParser.parse($0) }
        check("5 render time: the lines read back after the document date, the body whole",
              lh?.header?.itemFields == dates.itemFields && lh?.header?.documentDate == "1958"
              && PDFGenerator.squashed(lh?.body ?? "") == PDFGenerator.squashed(text), "\(String(describing: lh))")
    }

    // MARK: 4. End to end

    /// Called from up to six concurrent requests, so every access holds the lock.
    private final class Wire: @unchecked Sendable {
        let lock = NSLock()
        var tagging = 0
        /// Per item-field request: the marker, the model, the image count.
        var fields: [(String, String, Int)] = []
        var macRequests: [(model: String, images: Int, ok: Bool)] = []
        var mlxInFlight = 0
        var mlxPeak = 0
        /// W49.proc-metadata-unified-apply: per one-metadata-call request: the marker, the model, the image count.
        var unified: [(marker: String, model: String, images: Int)] = []
        /// The dating route's separate trace call (a model on this Mac only) and its image pass (`DateRoute.run`).
        var trace = 0
        var image = 0
        var other = 0
    }

    /// The stand-in tagging reply for a document, by its marker.
    nonisolated private static func taggingReply(_ marker: String) -> String {
        marker == "DOCA" ? #"{"year": "1967", "format": "newspaper article", "publication_name": "Tagging Paper"}"#
            : #"{"year": "1958", "format": "letter", "recipient_location": "Tagging Place"}"#
    }

    /// The stand-in gateway item-field reply for a document, by its marker.
    nonisolated private static func itemFieldReply(_ marker: String) -> String {
        marker == "DOCA"
            ? #"{"kind": "newspaper article", "title": "SENATE ACTS ON THE BUDGET", "byline": ["Mary Jones"], "publication": "The Sun", "publication_date": "1967-03-02", "recipient_place": []}"#
            : #"{"kind": "letter", "title": null, "byline": [], "publication": null, "publication_date": null, "recipient_place": ["Boston, MA"]}"#
    }

    private static func install(_ wire: Wire) {
        NetworkSession.testTransport = { request in
            let sharesMLX = request.url?.port == 8080
            if sharesMLX {
                wire.lock.withLock {
                    wire.mlxInFlight += 1
                    wire.mlxPeak = max(wire.mlxPeak, wire.mlxInFlight)
                }
            }
            defer { if sharesMLX { wire.lock.withLock { wire.mlxInFlight -= 1 } } }
            if sharesMLX { try await Task.sleep(for: .milliseconds(25)) }
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let message = (body?["messages"] as? [[String: Any]])?.first?["content"]
            let parts = message as? [[String: Any]] ?? []
            let text = (message as? String) ?? (parts.last?["text"] as? String) ?? ""
            let images = parts.filter { $0["type"] as? String == "image_url" }.count
            let marker = ["DOCA", "DOCL"].first { text.contains($0) } ?? ""
            let content: String = wire.lock.withLock {
                // W49.proc-metadata-unified-apply: the one call, identified by its own text only (the part before the
                // neighbours, which name the other document), answered with that document's tagging and item-field
                // replies composed into one, and the old stand-in trace reply.
                if UnifiedMetadataStub.isUnified(message) {
                    let own = text.range(of: "The documents next to it").map { String(text[..<$0.lowerBound]) } ?? text
                    let doc = ["DOCA", "DOCL"].first { own.contains($0) } ?? ""
                    wire.unified.append((marker: doc, model: body?["model"] as? String ?? "",
                                         images: UnifiedMetadataStub.imageCount(message)))
                    return UnifiedMetadataStub.compose(tagging: taggingReply(doc), trace: "{}",
                                                       itemFields: itemFieldReply(doc))
                }
                if text.contains("You are a metadata tagging assistant") {
                    wire.tagging += 1
                    return taggingReply(marker)
                }
                if text.contains("You are labelling catalogue fields") {
                    let model = body?["model"] as? String ?? ""
                    if model == ItemFieldExtractor.macImageModel || model == ItemFieldExtractor.macTextModel {
                        let isImage = model == ItemFieldExtractor.macImageModel
                        let expectedPrompt = ItemFieldExtractor.macPrompt(
                            marked: ItemFieldExtractor.markedText(Array(repeating: "", count: isImage ? images
                                : (text.contains("[page 2 of 2]") ? 2 : 1))), images: isImage)
                        let ok = request.url?.absoluteString == "http://127.0.0.1:8080/v1/chat/completions"
                            && request.value(forHTTPHeaderField: "Authorization") == "Bearer local"
                            && body?["temperature"] as? Int == 0 && body?["max_tokens"] as? Int == 1024
                            && body?["enable_thinking"] as? Bool == false && text == expectedPrompt
                        wire.macRequests.append((model, images, ok))
                        return isImage
                            ? #"{"kind":"report","byline":["Mary Jones"],"title":"Unused","publication":"Unused","publication_date":"1900"}"#
                            : #"{"kind":"newsletter","byline":["Unused"],"publication_date":"1967-03-02"}"#
                    }
                    wire.fields.append((marker, model, images))
                    return itemFieldReply(marker)
                }
                if text.contains("You are dating a document") { wire.trace += 1 }
                else if text.contains("These are the first pages of one archival document") { wire.image += 1 }
                else { wire.other += 1 }
                return "{}"
            }
            let reply = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content],
                                                                                  "finish_reason": "stop"]]])
            return (reply, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    /// A small grey JPEG, so the call has a page image to send.
    private static func writeJPEG(_ url: URL) {
        let w = 40, h = 60
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        ctx.setFillColor(gray: 0.7, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        guard let img = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(dest, img, nil)
        CGImageDestinationFinalize(dest)
    }

    private static func endToEnd() async {
        let fm = FileManager.default
        check("4 seam dormant before install", !NetworkSession.testTransportIsActive)
        let wire = Wire()
        install(wire)
        defer { NetworkSession.testTransport = nil }
        guard NetworkSession.testTransportIsActive else {
            check("4 the injected transport is active", false, "stopping before any request")
            return
        }
        let tmp = fm.temporaryDirectory.appendingPathComponent("APItemFields-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)

        // Exercise the fallback server even on machines with installed weights.
        // ManagedLocalOCRContract covers the installed-worker path separately.
        LocalModelSupervisor.testOverride = .forTest(root: tmp.appendingPathComponent("models"))
        defer { LocalModelSupervisor.testOverride = nil }

        // A: a two-page article · L: a one-page letter.
        let docs: [(String, Int)] = [("A", 2), ("L", 1)]
        func processor(gateway: GatewayConfig?, out: String, keepsCatalogue: Bool = true) -> (OCRProcessor, [String: URL], [String: URL]) {
            let outDir = tmp.appendingPathComponent(out, isDirectory: true)
            try? fm.createDirectory(at: outDir, withIntermediateDirectories: true)
            let p = OCRProcessor()
            p.taggingMode = .automatic
            p.currentGateway = gateway
            var jobs: [OCRJob] = []
            var files: [URL] = []
            var sources: [String: URL] = [:]
            var outputs: [String: URL] = [:]
            var map: [URL: URL] = [:]
            for (name, pages) in docs {
                for page in 0..<pages {
                    let src = tmp.appendingPathComponent("\(out)-\(name)\(page).jpg")
                    writeJPEG(src)
                    files.append(src)
                    var job = OCRJob(sourceURL: src)
                    let cls: DocumentClassification = page == 0 ? .documentStart : .documentContinuation
                    job.result = OCRResult(text: "DOC\(name) page \(page + 1)", classification: cls,
                                           errorMessage: nil, errorCode: nil)
                    job.classification = cls
                    jobs.append(job)
                    let pdf = outDir.appendingPathComponent("\(name)\(page).pdf")
                    // A real pair, so the header lines can be checked on the written file.
                    if let model = OpenRouterRoute.catalog.first?.model, let result = job.result {
                        _ = try? PDFGenerator().generate(imageURL: src, result: result, model: model, outputURL: pdf,
                                                         originalFileName: src.lastPathComponent)
                    }
                    map[src] = pdf
                    if page == 0 {
                        outputs[name] = pdf
                        sources[name] = src
                    }
                }
            }
            p.jobs = jobs
            p.outputURLMap = map
            p.rebuildSegments(files: files)
            if keepsCatalogue {
                do {
                    p.catalogueRun = try ProcessorCatalogueRun.create(outputRoot: outDir, sources: files,
                                                                    journal: outDir.appendingPathComponent("journal.json"),
                                                                    preservationIntake: nil)
                } catch {
                    check("4 \(out): create a scratch catalogue journal", false, String(describing: error))
                }
            }
            return (p, sources, outputs)
        }
        func fields(_ processor: OCRProcessor, _ source: URL?) -> ProcessorCatalogueRecord.DocumentFields? {
            source.flatMap { processor.catalogueDocumentFields[$0] }
        }
        let gw = GatewayConfig(baseURL: "https://gateway.test/v1", modelID: "some-tagging-model", displayName: "Gateway")
        guard let route = OpenRouterRoute.catalog.first else { check("4 an OpenRouter route", false); return }
        let fileCount = docs.reduce(0) { $0 + $1.1 }
        // S-097: Auto Date buys a standalone trace. The standalone dating image pass has its own existing charge.
        let autoDate: TaggingMode = .autoDate
        let autoEstimate = CostEstimator.estimate(
            fileCount: fileCount, model: route.model, enableTagging: autoDate.llmTags || autoDate.legacyDatingEnabled,
            sendPreviousImage: false, contextCharCount: 0, useGateway: true,
            measuredRoute: DateRoute.measuredRoute(gateway: gw, usesLocalAgent: false),
            readsCatalogueFacts: true, oneMetadataCall: UnifiedMetadata.applies(gateway: gw),
            autoDateOnly: autoDate == .autoDate)
        let estimatedDocs = CostEstimator.estimatedDocuments(fileCount)
        let standaloneImage = estimatedDocs * CostEstimator.dateImageShare * CostEstimator.gatewayDateImageCallCost
        let traceOnly = estimatedDocs * CostEstimator.gatewayDateTraceCallCost
        let extra = autoEstimate.taggingCost + autoEstimate.datingCost + autoEstimate.itemFieldCost + autoEstimate.namesCost
        check("6 S-097: Auto Date's metadata estimate equals the standalone trace price",
              abs(extra - standaloneImage - traceOnly) < 1e-12,
              "without the separate dating image pass: \(extra - standaloneImage), expected \(traceOnly)")
        if let mistral = LLMModel.mistralModels.first {
            let directEstimate = CostEstimator.estimate(
                fileCount: fileCount, model: mistral, enableTagging: autoDate.llmTags || autoDate.legacyDatingEnabled,
                sendPreviousImage: false, contextCharCount: 0,
                oneMetadataCall: UnifiedMetadata.applies(gateway: nil), autoDateOnly: autoDate == .autoDate)
            let rates = LLMTextClient.mistralTextRates
            let expected = estimatedDocs * (CostEstimator.estimatedDateTraceInputTokens * rates.input
                + CostEstimator.estimatedDateTraceOutputTokens * rates.output) / 1_000_000
            check("6 S-097: direct Auto Date prices the trace on Mistral's text model",
                  directEstimate.taggingCost == 0 && abs(directEstimate.datingCost - expected) < 1e-12,
                  "estimated \(directEstimate.datingCost), expected \(expected)")
        }
        /// Part 6: the run's calls by kind against the estimate for its settings, then the counts cleared.
        func estimateCovers(_ label: String, gateway: GatewayConfig?, readsCatalogueFacts: Bool) {
            // W49.proc-metadata-unified-apply: the date now comes from the one call (a separate trace call only on a
            // model on this Mac), and on the measured route the one call, read with the page images, also gives the
            // item fields when the run reads catalogue facts. So the calls that gave the date are the trace calls plus
            // the one calls, and those that gave item fields the separate item-field calls plus the measured one calls.
            let (traceCalls, image, fieldCalls, unifiedCalls) = wire.lock.withLock {
                (wire.trace, wire.image, wire.fields.count, wire.unified)
            }
            wire.lock.withLock { wire.trace = 0; wire.image = 0; wire.unified = [] }
            let measuredUnified = unifiedCalls.filter { $0.model == UnifiedMetadata.gatewayModel && $0.images > 0 }.count
            let trace = traceCalls + unifiedCalls.count
            let fields = fieldCalls + (readsCatalogueFacts ? measuredUnified : 0)
            let measured = DateRoute.measuredRoute(gateway: gateway, usesLocalAgent: false)
            let one = UnifiedMetadata.applies(gateway: gateway)
            let e = CostEstimator.estimate(fileCount: fileCount, model: route.model, enableTagging: true,
                                           sendPreviousImage: false, contextCharCount: 0, useGateway: gateway != nil,
                                           measuredRoute: measured, readsCatalogueFacts: readsCatalogueFacts,
                                           oneMetadataCall: one)
            let docs = CostEstimator.estimatedDocuments(fileCount)
            let imageTerm = measured ? docs * CostEstimator.dateImageShare * CostEstimator.gatewayDateImageCallCost : 0
            if one {
                // The one call is priced in the tagging term: on the measured route its page images at the item-field
                // call's per-page price plus the trace call's price for the text; elsewhere by its prompt's tokens.
                let oneTerm = measured
                    ? CostEstimator.unifiedImagePages(fileCount) * CostEstimator.gatewayItemFieldPageCost
                        + docs * CostEstimator.gatewayDateTraceCallCost
                    : docs * (CostEstimator.estimatedUnifiedInputTokens * route.model.inputCostPer1M
                              + CostEstimator.estimatedUnifiedOutputTokens * route.model.outputCostPer1M) / 1_000_000
                check("6 \(label): the one call made (\(unifiedCalls.count)) is priced in the tagging term, no trace call",
                      !unifiedCalls.isEmpty && traceCalls == 0 && oneTerm > 0 && abs(e.taggingCost - oneTerm) < 1e-12,
                      "\(unifiedCalls.count) \(traceCalls) \(e.taggingCost) \(oneTerm)")
                check("6 \(label): an image pass made (\(image)) has its term, the dating term nothing else",
                      (image > 0) == (imageTerm > 0) && abs(e.datingCost - imageTerm) < 1e-12,
                      "\(image) \(e.datingCost) \(imageTerm)")
                check("6 \(label): item fields (\(fields)) cost nothing apart, no separate item-field call",
                      fieldCalls == 0 && e.itemFieldCost == 0, "\(fieldCalls) \(e.itemFieldCost)")
            } else {
                let traceTerm = measured ? docs * CostEstimator.gatewayDateTraceCallCost
                    : docs * (CostEstimator.estimatedDateTraceInputTokens * route.model.inputCostPer1M
                              + CostEstimator.estimatedDateTraceOutputTokens * route.model.outputCostPer1M) / 1_000_000
                check("6 \(label): a trace call made (\(trace)) is priced", trace > 0 && traceTerm > 0, "\(trace) \(traceTerm)")
                check("6 \(label): an image pass made (\(image)) has its term, none where none is made",
                      (image > 0) == (imageTerm > 0) && abs(e.datingCost - traceTerm - imageTerm) < 1e-12,
                      "\(image) \(e.datingCost) \(traceTerm) \(imageTerm)")
                check("6 \(label): an item-field call made (\(fields)) has its term, none where none is made",
                      (fields > 0) == (e.itemFieldCost > 0)
                      && (fields == 0 || abs(e.itemFieldCost - Double(fileCount) * CostEstimator.gatewayItemFieldPageCost) < 1e-12),
                      "\(fields) \(e.itemFieldCost)")
            }
            check("6 \(label): both are in the total", abs(e.totalStandard - e.ocrCost - e.classificationCost - e.taggingCost
                  - e.collectionCost - e.rotationCost - e.datingCost - e.itemFieldCost) < 1e-12)
        }

        let (g, gSources, gOut) = processor(gateway: gw, out: "gateway")
        check("4 two segments", g.segments.count == 2, "\(g.segments.count)")
        await g.performTaggingPhase(provider: .gemini, model: route.model, apiKey: "",
                                    outputDirectory: tmp)
        let (calls, unifiedCalls, gTagging, gTrace) = wire.lock.withLock {
            (wire.fields, wire.unified, wire.tagging, wire.trace)
        }
        estimateCovers("gateway", gateway: gw, readsCatalogueFacts: true)
        // W49.proc-metadata-unified-apply: the one call replaces the tagging, trace and item-field calls on the gateway.
        // Every page's image is sent here because each document is within the call's cap (first 8 + last 2 pages).
        check("4 gateway: one metadata call per document, on the measured model, with every page's image (capped 8+2)",
              unifiedCalls.count == 2 && unifiedCalls.allSatisfy { $0.model == UnifiedMetadata.gatewayModel }
              && unifiedCalls.first { $0.marker == "DOCA" }?.images == 2
              && unifiedCalls.first { $0.marker == "DOCL" }?.images == 1,
              "\(unifiedCalls)")
        check("4 gateway: no separate tagging, trace or item-field call",
              calls.isEmpty && gTagging == 0 && gTrace == 0, "\(calls) \(gTagging) \(gTrace)")
        let article = fields(g, gSources["A"])
        check("4 A: the catalogue holds the article's fields from the one call and its title as read",
              article?.publication?.value == "The Sun" && article?.byline?.value == ["Mary Jones"]
              && article?.publicationDate?.value?.date.wireValue == "1967-03-02"
              && article?.title?.value == "SENATE ACTS ON THE BUDGET"
              && article?.documentKind?.value == "newspaper article"
              && article?.publication?.evidence?.first?.route == "Gateway · " + UnifiedMetadata.gatewayModel,
              "\(String(describing: article))")
        func header(_ name: String) -> PDFPageHeader? {
            guard let u = gOut[name], let page = PDFDocument(url: u)?.page(at: 1) else { return nil }
            return PDFHeaderParser.parse(page).header
        }
        let ah = header("A"), a1 = PDFDocument(url: tmp.appendingPathComponent("gateway/A1.pdf"))?.page(at: 1)
            .flatMap { PDFHeaderParser.parse($0).header }
        // W49.storage-drop-dead-copies: the fields are catalogue facts; no page 2 carries an item-field line.
        check("4 A: neither page 2 carries an item-field or date line",
              ah?.itemFields.isEmpty == true && a1?.itemFields.isEmpty == true && ah?.documentDate == nil
              && a1?.documentDate == nil && ah?.originalFilename == "gateway-A0.jpg",
              "\(String(describing: ah)) \(String(describing: a1))")
        check("4 L: the letter's page 2 carries no item-field line",
              header("L") != nil && header("L")?.itemFields.isEmpty == true)
        let letter = fields(g, gSources["L"])
        check("4 L: the catalogue holds the letter's recipient place",
              letter?.documentKind?.value == "letter" && letter?.recipientPlaces?.value == ["Boston, MA"])
        check("4 gateway: no standalone segment JSON for either document", gOut.values.allSatisfy {
            !fm.fileExists(atPath: $0.deletingPathExtension().appendingPathExtension("json").path)
        })

        // Both a run with no catalogue and a direct provider take no item fields. The stand-in answers the one call
        // with the item-field reply composed in on every route, so these show the run does not take them from it.
        wire.lock.withLock { wire.fields = [] }
        let (off, _, _) = processor(gateway: gw, out: "ineligible", keepsCatalogue: false)
        await off.performTaggingPhase(provider: .gemini, model: route.model, apiKey: "", outputDirectory: tmp)
        let offUnified = wire.lock.withLock { wire.unified }
        check("4 no catalogue: no item-field call; the one call is still made per document on the measured model",
              wire.lock.withLock { wire.fields.isEmpty } && offUnified.count == 2
              && offUnified.allSatisfy { $0.model == UnifiedMetadata.gatewayModel }, "\(offUnified)")
        estimateCovers("no catalogue", gateway: gw, readsCatalogueFacts: false)
        let (key, keySources, _) = processor(gateway: nil, out: "key")
        await key.performTaggingPhase(provider: .openrouter, model: route.model, apiKey: "test-key", outputDirectory: tmp)
        let keyUnified = wire.lock.withLock { wire.unified }
        estimateCovers("a key route", gateway: nil, readsCatalogueFacts: true)
        check("4 a key route: one metadata call per document, text only, on the run's own model",
              keyUnified.count == 2 && keyUnified.allSatisfy { $0.images == 0 && $0.model != UnifiedMetadata.gatewayModel }
              && Set(keyUnified.map(\.marker)) == ["DOCA", "DOCL"], "\(keyUnified)")
        let keyFields = fields(key, keySources["A"])
        let keyHeader = PDFDocument(url: tmp.appendingPathComponent("key/A0.pdf"))?.page(at: 1)
            .flatMap { PDFHeaderParser.parse($0).header }
        check("4 a key route: no item-field lines", keyHeader != nil && keyHeader?.itemFields.isEmpty == true)
        // The one reply's publication reaches the catalogue as a tag fact (no evidence); its title, an item field,
        // does not.
        check("4 a key route: no item-field call or item fields, the one call's publication kept as a tag fact",
              wire.lock.withLock { wire.fields.isEmpty } && keyFields?.title == nil
              && keyFields?.publication?.value == "The Sun" && keyFields?.publication?.evidence == nil,
              "\(String(describing: keyFields))")

        let macGateway = GatewayConfig(baseURL: "http://127.0.0.1:8080/v1", modelID: "tagging-model",
                                       displayName: "Mac", localModel: true)
        let (mac, macSources, _) = processor(gateway: macGateway, out: "mac")
        await mac.performTaggingPhase(provider: .gemini, model: route.model, apiKey: "test-key",
                                      outputDirectory: tmp)
        let (macRequests, mlxPeak, macUnified) = wire.lock.withLock { (wire.macRequests, wire.mlxPeak, wire.unified) }
        check("4 Mac route: a model on this Mac keeps the separate calls, no one metadata call",
              macUnified.isEmpty, "\(macUnified)")
        check("4 the local tagger and item-field models share one server slot", mlxPeak == 1, "\(mlxPeak)")
        // W50.beta2-proc-r6-tagging-model-by-model: every document's image half, then every document's text half.
        check("4 Mac route: two exact loopback requests per document, model by model, Vision text only on 4B",
              macRequests.map(\.model) == [ItemFieldExtractor.macImageModel, ItemFieldExtractor.macImageModel,
                                           ItemFieldExtractor.macTextModel, ItemFieldExtractor.macTextModel]
              && macRequests.map(\.images).sorted() == [0, 0, 1, 2] && macRequests.allSatisfy(\.ok),
              "\(macRequests)")
        let local = fields(mac, macSources["A"])
        let macRoute = ItemFieldExtractor.macRoute
        check("4 Mac route: the catalogue holds the three permitted results with the Mac evidence route",
              local?.documentKind?.value == "report" && local?.byline?.value == ["Mary Jones"]
              && local?.publicationDate?.value?.date.wireValue == "1967-03-02"
              && local?.title == nil && local?.publication?.evidence == nil && local?.recipientPlaces == nil
              && local?.documentKind?.evidence?.first?.route == macRoute
              && local?.byline?.evidence?.first?.route == macRoute
              && local?.publicationDate?.evidence?.first?.route == macRoute)
        let macHeader = PDFDocument(url: tmp.appendingPathComponent("mac/A0.pdf"))?.page(at: 1)
            .flatMap { PDFHeaderParser.parse($0).header }
        check("4 Mac route: page 2 carries no item-field line",
              macHeader != nil && macHeader?.itemFields.isEmpty == true, "\(String(describing: macHeader))")
    }

    // MARK: 6. The Cost Estimate's figures

    /// W40.d1's two runs of the 113-photo RG 165 box (`verification/evidence/processor/W40.d1-bulk-ocr.md`), with the
    /// inputs its `estimate.txt` used. The stand-in run made 57 trace, 57 image and 57 item-field calls that the
    /// estimate had no term for; the paid OpenRouter run made 41 trace calls, metered at most $0.1056 in all.
    private static func estimateFigures() {
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }
        let docs = 113.0 / 3
        // On the measured route the two terms are the bench's per-call figures, whatever the run's own model.
        if let flash = LLMModel.geminiModels.first {
            let g = CostEstimator.estimate(fileCount: 113, model: flash, enableTagging: true, sendPreviousImage: false,
                                           contextCharCount: 0, useGateway: true, imageTokenProvider: .gemini,
                                           measuredRoute: true, readsCatalogueFacts: true)
            check("6 the stand-in run: the dating route's calls, the image pass on 32%",
                  near(g.datingCost, docs * (0.00220 + 0.32 * 0.00284)), g.datingFormatted)
            check("6 the stand-in run: the item fields by the page", near(g.itemFieldCost, 113 * 1.00 / 627),
                  g.itemFieldFormatted)
            check("6 dating and item fields are never batched", near(g.totalBatch - g.batchOcrCost,
                                                                     g.totalStandard - g.ocrCost))
            let every = CostEstimator.estimate(fileCount: 113, model: flash, enableTagging: true, sendPreviousImage: false,
                                               contextCharCount: 0, useGateway: true, measuredRoute: true,
                                               dateImageEveryDocument: true, readsCatalogueFacts: true)
            check("6 image on every document: the image pass on each", near(every.datingCost, docs * (0.00220 + 0.00284)))
            let none = CostEstimator.estimate(fileCount: 113, model: flash, enableTagging: false, sendPreviousImage: false,
                                              contextCharCount: 0, useGateway: true, measuredRoute: true, readsCatalogueFacts: true)
            check("6 no tagging: no dating or item-field call", none.datingCost == 0 && none.itemFieldCost == 0)
        } else {
            check("6 a Gemini model", false)
        }
        guard let qwen = OpenRouterRoute.forModel("qwen/qwen3.8-flash")?.model else {
            check("6 the paid run's model", false); return
        }
        let p = CostEstimator.estimate(fileCount: 113, model: qwen, enableTagging: true, sendPreviousImage: false,
                                       contextCharCount: 0)
        check("6 the paid run: OCR and tagging as its estimate.txt", p.ocrFormatted == "$0.1146"
              && p.taggingFormatted == "$0.0120", "\(p.ocrFormatted) \(p.taggingFormatted)")
        check("6 the paid run: the trace call on its own model, no image pass or item fields",
              near(p.datingCost, docs * (2000 * 0.15 + 300 * 0.47) / 1_000_000) && p.itemFieldCost == 0, p.datingFormatted)
        check("6 the paid run: the estimate stays above the metered $0.1056", p.totalStandard >= 0.1056,
              p.totalStandardFormatted)
    }
}
#endif
