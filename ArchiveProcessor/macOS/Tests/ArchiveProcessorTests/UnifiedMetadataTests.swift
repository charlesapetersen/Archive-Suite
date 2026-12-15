import ArchiveCore
import Foundation
import ProcessorCore
import XCTest

final class UnifiedMetadataTests: XCTestCase {
    private struct BenchFixture: Decodable {
        struct Case: Decodable {
            let id: String
            let text: String
            let near: [[String]]
            let day_first: Bool
            let prompt: String
        }

        let cases: [Case]
    }

    private func neighbour(_ label: String, _ text: String) -> DateRoute.Neighbour {
        let offset = Int(label.dropFirst()) ?? 1
        return DateRoute.Neighbour(label: label, dist: label.hasPrefix("P") ? offset : -offset,
                                   text: text, file: label + ".pdf")
    }

    func testPromptsMatchBenchRenderingsByteForByte() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "metadata-unified-app-cases", withExtension: "json", subdirectory: "Fixtures"
        ))
        let fixture = try JSONDecoder().decode(BenchFixture.self, from: Data(contentsOf: url))
        XCTAssertFalse(fixture.cases.isEmpty)
        for sample in fixture.cases {
            let near = try sample.near.map { entry in
                let label = try XCTUnwrap(entry.first, sample.id)
                let text = try XCTUnwrap(entry.dropFirst().first, sample.id)
                return neighbour(label, text)
            }
            let actual = UnifiedMetadata.prompt(text: sample.text, near: near, dayFirst: sample.day_first)
            let difference = zip(actual.utf8, sample.prompt.utf8).enumerated().first { $0.element.0 != $0.element.1 }
            XCTAssertTrue(actual.utf8.elementsEqual(sample.prompt.utf8),
                          "\(sample.id), first differing byte \(difference?.offset ?? min(actual.utf8.count, sample.prompt.utf8.count))")
        }
    }

    func testWindowKeepsAllEightThousandScalarsAndThenKeepsHeadAndTail() {
        let head = String(repeating: "h", count: 6_000)
        let tail = String(repeating: "t", count: 2_000)
        XCTAssertEqual(UnifiedMetadata.window(head + tail), head + tail)
        XCTAssertEqual(UnifiedMetadata.window(head + "m" + tail),
                       head + "\n\n[... middle of document omitted ...]\n\n" + tail)

        let accented = String(repeating: "e\u{301}", count: 3_000)
        XCTAssertEqual(UnifiedMetadata.window(accented + "m" + tail).unicodeScalars.count,
                       8_000 + "\n\n[... middle of document omitted ...]\n\n".unicodeScalars.count)
    }

    func testPromptAppliesVocabularyAndCollectionDateOrder() {
        let prompt = UnifiedMetadata.prompt(text: "x", near: [], dayFirst: true, vocabulary: ["Budget", "Labor"])
        XCTAssertTrue(prompt.contains("controlled vocabulary: [\"Budget\", \"Labor\"]"))
        XCTAssertFalse(prompt.contains("subject tags naming what the document is about"))
        XCTAssertTrue(prompt.contains("this collection reads day before month."))
    }

    func testLocalTaggingPromptAppliesBothNumericDateOrders() {
        let monthFirst = TaggingPrompt.make(text: "04/07/1962 letter", nearbyTexts: [], dayFirst: false)
        let dayFirst = TaggingPrompt.make(text: "04/07/1962 letter", nearbyTexts: [], dayFirst: true)
        XCTAssertTrue(monthFirst.contains("month before day (MM/DD/YYYY)"))
        XCTAssertFalse(monthFirst.contains("day before month (DD/MM/YYYY)"))
        XCTAssertTrue(dayFirst.contains("day before month (DD/MM/YYYY)"))
        XCTAssertFalse(dayFirst.contains("month before day (MM/DD/YYYY)"))
    }

    func testSubjectsOnlyPromptsOmitDocumentDating() {
        let text = "Typed letter"
        let unified = UnifiedMetadata.prompt(text: text, near: [], dayFirst: true, datingEnabled: false)
        let local = TaggingPrompt.make(text: text, nearbyTexts: ["Other text"], dayFirst: false, datingEnabled: false)
        for prompt in [unified, local] {
            XCTAssertTrue(prompt.contains(text))
            XCTAssertTrue(prompt.contains("subject_tags"))
            XCTAssertFalse(prompt.contains("date_uncertain"))
            XCTAssertFalse(prompt.contains("this collection reads"))
        }
        XCTAssertFalse(unified.contains(#""date":"#))
        XCTAssertFalse(local.contains(#""year":"#))
        XCTAssertFalse(local.contains("Other text"))
    }

    func testMalformedRepliesAndUnknownKind() throws {
        XCTAssertNil(UnifiedMetadata.parse(nil))
        XCTAssertNil(UnifiedMetadata.parse("sorry"))
        XCTAssertNil(UnifiedMetadata.parse(#"{"error":"quota"}"#))
        let reply = try XCTUnwrap(UnifiedMetadata.parse(#"{"kind":"diary"}"#))
        XCTAssertEqual(UnifiedMetadata.tags(reply, vocabulary: []).format, "other")
    }

    func testTagsFromFencedReplyExcludeThePoorOCRFlagAndEnforceVocabulary() throws {
        let reply = try XCTUnwrap(UnifiedMetadata.parse("<think>first</think>" + fullReply))
        let tags = UnifiedMetadata.tags(reply, vocabulary: [])
        XCTAssertEqual(tags.year, "1947")
        XCTAssertEqual(tags.month, "3 March")
        XCTAssertEqual(tags.day, "Day 3")
        XCTAssertFalse(tags.dateUncertain)
        XCTAssertEqual(tags.subjectTags, ["steel production", "labor contracts"])
        XCTAssertEqual(tags.format, "letter")
        XCTAssertEqual(tags.authorName, "Mary Jones")
        XCTAssertEqual(tags.recipientName, "John Smith; Jane Roe")
        XCTAssertEqual(tags.authorLocation, "Boston, Massachusetts")
        XCTAssertEqual(tags.recipientLocation, "Salem, Oregon")
        XCTAssertEqual(tags.publicationName, "The Globe")
        XCTAssertEqual(UnifiedMetadata.tags(reply, vocabulary: ["OCR Poor", "Labor Contracts"]).subjectTags,
                       ["Labor Contracts"])

        let undated = try XCTUnwrap(UnifiedMetadata.parse(#"{"kind":"memo","date":{"year":null}}"#))
        let undatedTags = UnifiedMetadata.tags(undated, vocabulary: [])
        XCTAssertNil(undatedTags.year)
        XCTAssertTrue(undatedTags.dateUncertain)
    }

    func testNamesUseExactAndApproximateQuotesFromTheSentWindow() throws {
        let reply = try XCTUnwrap(UnifiedMetadata.parse(fullReply))
        let names = UnifiedMetadata.names(reply, text: letter)
        XCTAssertEqual(names.senders.map(\.name), ["Mary Jones"])
        XCTAssertEqual(names.senders.first?.evidence, .quoted(distance: 0))
        XCTAssertEqual(names.recipients.map(\.evidence),
                       [.quoted(distance: 1), .inferred(why: EntityExtractor.quoteNotInText)])

        let longLetter = letter + "\n" + String(repeating: "Body text of the long letter. ", count: 400) + "\nYours,\nPeter Quill"
        let signature = try XCTUnwrap(UnifiedMetadata.parse(
            #"{"sender":[{"name":"Peter Quill","quote":"Peter Quill"}]}"#
        ))
        XCTAssertEqual(UnifiedMetadata.names(signature, text: longLetter).senders.first?.evidence, .quoted(distance: 0))
    }

    func testCorrespondenceAndArticleFieldsThroughTheFillPolicy() throws {
        let reply = try XCTUnwrap(UnifiedMetadata.parse(fullReply))
        let reading = UnifiedMetadata.itemReading(reply)
        XCTAssertEqual(reading.kind, "letter")
        XCTAssertNil(reading.title)
        XCTAssertTrue(reading.byline.isEmpty)
        XCTAssertNil(reading.publication)
        XCTAssertNil(reading.publicationDate)
        XCTAssertEqual(reading.recipientPlace, ["Salem, Oregon"])

        let article = try XCTUnwrap(UnifiedMetadata.parse("""
            {"kind": "newspaper article", "title": {"value": "MILL STRIKE ENDS", "quote": "MILL STRIKE ENDS"},
             "byline": [{"name": "Ann Lee", "quote": "By Ann Lee"}], "publication": {"value": "The Globe", "quote": "THE GLOBE"},
             "publication_date": {"value": "1951-5-2", "quote": "May 2, 1951"}}
            """))
        let filled = try XCTUnwrap(ItemFieldResult(route: "r", outcome: .read(UnifiedMetadata.itemReading(article))).filled)
        XCTAssertEqual(filled.title, "MILL STRIKE ENDS")
        XCTAssertEqual(filled.byline, ["Ann Lee"])
        XCTAssertEqual(filled.publication, "The Globe")
        XCTAssertEqual(filled.publicationDate, "1951-05-02")
        XCTAssertEqual(filled.quotes["byline"], "By Ann Lee")
    }

    func testDateQuoteUsesFullSentWindowBeyondTheDedicatedTraceLimit() throws {
        let text = String(repeating: "Minutes of the meeting continued. ", count: 150)
            + "\nSigned at Boston, June 4, 1958."
        let reply = try XCTUnwrap(UnifiedMetadata.parse("""
            {"date":{"year":1958,"month":6,"day":4,"lo":1958,"hi":1958,"date_uncertain":false,
                     "source":"self","quote":"June 4, 1958"}}
            """))
        let trace = UnifiedMetadata.trace(reply)
        XCTAssertTrue(trace.parsed)
        XCTAssertEqual(trace.year, 1958)
        XCTAssertFalse(trace.uncertain)
        XCTAssertEqual(trace.evidence, ["neighbour": "self", "quote": "June 4, 1958"])

        let context = UnifiedMetadata.context(text: text, near: [])
        let decision = DateRoute.decide(text: text, near: [], trace: trace, image: nil,
                                        imageNote: DateRoute.imageNotNeeded, context: context)
        XCTAssertEqual(decision.check.verdict, "valid")
        XCTAssertEqual(decision.year, 1958)
        XCTAssertEqual(decision.evidenceClass, .text)
        XCTAssertFalse(decision.dateUncertain)
        XCTAssertEqual(decision.month, 6)
        XCTAssertEqual(decision.day, 4)
        XCTAssertEqual(decision.context, context)

        let dedicated = DateRoute.decide(text: text, near: [], trace: trace, image: nil,
                                         imageNote: DateRoute.imageNotNeeded)
        XCTAssertEqual(dedicated.check.verdict, "unsupported")
    }

    func testNeighbourDateRequiresItsQuoteAndRemainsUncertain() throws {
        let near = [neighbour("P1", "Dear Sir,\nWashington, May 2, 1947\nThe enclosed report.")]
        let text = "An undated list of names."
        let context = UnifiedMetadata.context(text: text, near: near)
        let supported = try XCTUnwrap(UnifiedMetadata.parse("""
            {"date":{"year":1947,"month":null,"lo":1946,"hi":1948,"date_uncertain":true,
                     "source":"P1","quote":"May 2, 1947"}}
            """))
        let estimate = DateRoute.decide(text: text, near: near, trace: UnifiedMetadata.trace(supported), image: nil,
                                        imageNote: DateRoute.imageNoRoute, context: context)
        XCTAssertEqual(estimate.year, 1947)
        XCTAssertEqual(estimate.evidenceClass, .estimate)
        XCTAssertTrue(estimate.dateUncertain)
        XCTAssertEqual(estimate.sourceFile, "P1.pdf")

        let unsupported = try XCTUnwrap(UnifiedMetadata.parse("""
            {"date":{"year":1949,"lo":1949,"hi":1949,"date_uncertain":true,"source":"P1","quote":"May 2, 1949"}}
            """))
        let refused = DateRoute.decide(text: text, near: near, trace: UnifiedMetadata.trace(unsupported), image: nil,
                                       imageNote: DateRoute.imageNoRoute, context: context)
        XCTAssertNil(refused.year)
        XCTAssertEqual(refused.check.verdict, "unsupported")
    }

    func testExplicitNullDateIsAnAnsweredTrace() throws {
        let explicit = try XCTUnwrap(UnifiedMetadata.parse(#"{"kind":"memo","date":null}"#))
        XCTAssertEqual(UnifiedMetadata.trace(explicit), DateRoute.Trace(parsed: true, uncertain: false))
        let omitted = try XCTUnwrap(UnifiedMetadata.parse(#"{"kind":"memo"}"#))
        XCTAssertEqual(UnifiedMetadata.trace(omitted), DateRoute.Trace())
    }

    func testEnclosureNeedsPreviousDocumentAndAQuoteFromItsOpeningOrOwnText() throws {
        let near = [neighbour("P1", "Dear Dr. Brown,\nI am sending you the budget memo with this letter.\nYours, A. Smith")]
        let text = "MEMORANDUM\nTo: Budget Committee\nSubject: 1952 estimates"
        let sent = try XCTUnwrap(UnifiedMetadata.parse("""
            {"enclosure":{"announces":false,"sent_with_previous":true,
             "sent_with_quote":"I am sending you the budget memo with this letter","confidence":0.8}}
            """))
        let proposal = try XCTUnwrap(UnifiedMetadata.enclosure(sent, text: text, near: near))
        XCTAssertTrue(proposal.proposesSentWithPrevious)
        XCTAssertEqual(proposal.confidence, 0.8)
        XCTAssertEqual(UnifiedMetadata.enclosure(sent, text: text, near: [])?.proposesSentWithPrevious, false)

        let unquoted = try XCTUnwrap(UnifiedMetadata.parse("""
            {"enclosure":{"announces":true,"announces_quote":"I enclose the minutes","sent_with_previous":true,
             "sent_with_quote":"P1","confidence":0.9}}
            """))
        let rejected = try XCTUnwrap(UnifiedMetadata.enclosure(unquoted, text: text, near: near))
        XCTAssertTrue(rejected.announces)
        XCTAssertFalse(rejected.announcesQuoted)
        XCTAssertFalse(rejected.proposesSentWithPrevious)

        let noEnclosure = try XCTUnwrap(UnifiedMetadata.parse(#"{"kind":"memo"}"#))
        XCTAssertNil(UnifiedMetadata.enclosure(noEnclosure, text: text, near: near))
    }

    func testEnclosureAnnouncementChecksOwnTextAndRejectsNonBooleanFlags() throws {
        let reply = try XCTUnwrap(UnifiedMetadata.parse(fullReply))
        XCTAssertEqual(UnifiedMetadata.enclosure(reply, text: letter, near: [])?.announcesQuoted, true)

        let invalid = try XCTUnwrap(UnifiedMetadata.parse("""
            {"enclosure":{"announces":1,"announces_quote":"I enclose a copy of the report","confidence":true}}
            """))
        let rejected = try XCTUnwrap(UnifiedMetadata.enclosure(invalid, text: letter, near: []))
        XCTAssertFalse(rejected.announces)
        XCTAssertFalse(rejected.announcesQuoted)
        XCTAssertNil(rejected.confidence)
    }

    private let letter = "ACME WORKS\nBoston, Massachusetts\nMarch 3, 1947\n\nMr. John Smith\n12 Elm Street\nSalem, Oregon\n\n"
        + "Dear Mr. Smith,\nI enclose a copy of the report.\n\nSincerely,\nMary Jones"

    private let fullReply = """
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

}
