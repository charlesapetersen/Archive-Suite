import ArchiveCore
import Foundation
import ProcessorCore
import XCTest

final class HistoricalDatesTests: XCTestCase {
    func testExplicitHistoricalDatelinesKeepPrecisionAndRespectCollectionBounds() throws {
        let policy = ArchiveDatePolicy(yearRange: -100...1800)
        try DateRoute.$datePolicy.withValue(policy) {
            for (line, wire) in [("Date: 44 BCE", "-43"), ("14 CE", "14"),
                                 ("Date: 1775..1783", "1775..1783"),
                                 ("3 March 44 BCE .. 14 CE", "-43-03-03..14")] {
                let decision = DateRoute.decide(text: line, near: [], traceRaw: nil, image: nil, imageNote: "")
                XCTAssertEqual(decision.evidenceClass, .text, line)
                XCTAssertEqual(decision.archiveDate?.wireValue, wire, line)
                XCTAssertFalse(decision.dateUncertain, line)
                let encoded = try JSONEncoder().encode(decision)
                XCTAssertEqual(try JSONDecoder().decode(DateRoute.Decision.self, from: encoded), decision)
            }
            XCTAssertTrue(DateRoute.candidates("Date: 1775..1890").isEmpty)
            XCTAssertTrue(DateRoute.candidates("File 14").isEmpty)
        }
        XCTAssertTrue(DateRoute.candidates("Date: 1940 BCE").isEmpty)
        XCTAssertTrue(DateRoute.candidates("Date: 14 CE").isEmpty)
        XCTAssertEqual(DateRoute.candidates("Date: 1958-03..1958-06").first?.historicalDate?.wireValue,
                       "1958-03..1958-06")
    }

    func testAdoptionKeepsWholeDatesAndLegacyDates() throws {
        for wire in ["-43-03-15..14", "14", "1978-06-02"] {
            let date = try XCTUnwrap(ArchiveDate.parse(wireValue: wire))
            let dateTokens = TagEditing.dateTokens(for: date)
            let tags = DocumentTags.parse(raw: dateTokens + ["Sent With -4..14", "Annual accounts"], labelNumber: nil)
            var review: [AdoptionManifest.Reason] = []
            let proposal = AdoptionProposalRules.proposal(from: tags, colours: .redBoxPurpleFolder, review: &review)
            XCTAssertEqual(proposal.documentDate?.value, wire)
            XCTAssertEqual(proposal.documentDate?.evidence, dateTokens.joined(separator: ", "))
            XCTAssertEqual(proposal.sentWith?.value, "-4..14")
            XCTAssertEqual(proposal.subjects, ["Annual accounts"])
            XCTAssertTrue(review.isEmpty)
        }
    }

    func testPublicationDatesAcceptHistoricalValuesAndKeepLegacyNormalization() {
        XCTAssertEqual(ItemFieldExtractor.date("44 BCE"), "-43")
        XCTAssertEqual(ItemFieldExtractor.date("14 CE"), "14")
        XCTAssertEqual(ItemFieldExtractor.date("1958-03..1958-06"), "1958-03..1958-06")
        XCTAssertNil(ItemFieldExtractor.date("1958-06..1958-03"))
        XCTAssertEqual(ItemFieldExtractor.date("1967-5-22"), "1967-05-22")
    }
}
