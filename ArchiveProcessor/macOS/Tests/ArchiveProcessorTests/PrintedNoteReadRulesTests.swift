import CoreGraphics
import ProcessorCore
import XCTest

final class PrintedNoteReadRulesTests: XCTestCase {
    private let line = CGRect(x: 0.1, y: 0.3, width: 0.6, height: 0.04)
    private let host = CGRect(x: 0.29, y: 0.3, width: 0.02, height: 0.04)
    private let raised = CGRect(x: 0.311, y: 0.3, width: 0.01, height: 0.019)

    func testRaisedDigitAfterYearGetsItsOwnLabel() {
        let text = "Signed in 1914⁶"
        let sites = PrintedNoteLinks.raisedSites(text: text, box: line, confidence: 0.8, lines: []) { range in
            switch text[range] {
            case "⁶": return self.raised
            case "4": return self.host
            default: return nil
            }
        }
        XCTAssertEqual(sites.body.map(\.label.value), ["6"])
        XCTAssertEqual(sites.body.map(\.box), [raised])
        XCTAssertTrue(sites.leading.isEmpty)
    }

    func testFullHeightOrDetachedDigitAfterYearIsRejected() {
        let text = "Signed in 1914⁶"
        for rejected in [CGRect(x: 0.311, y: 0.3, width: 0.01, height: 0.04),
                         raised.offsetBy(dx: 0.04, dy: 0)] {
            let sites = PrintedNoteLinks.raisedSites(text: text, box: line, confidence: 0.8, lines: []) { range in
                switch text[range] {
                case "⁶": return rejected
                case "4": return self.host
                default: return nil
                }
            }
            XCTAssertTrue(sites.body.isEmpty)
            XCTAssertTrue(sites.leading.isEmpty)
        }
    }

    func testSoloElevenNeedsHigherConfidenceThanOtherSoloDigits() {
        let lines = [PrintedNoteLinks.Line(text: "A host line", box: line)]
        for (text, confidence, accepted) in [("11", Float(0.49), false), ("11", 0.50, true),
                                             ("1", 0.29, false), ("1", 0.30, true)] {
            let sites = PrintedNoteLinks.raisedSites(text: text, box: raised, confidence: confidence, lines: lines) { _ in
                self.raised
            }
            XCTAssertEqual(sites.body.map(\.label.value), accepted ? [text] : [])
            XCTAssertTrue(sites.leading.isEmpty)
        }
    }

    func testLowConfidenceElevenWithTrailingSpaceCannotFallBackToLeadingLabel() {
        let candidate = CGRect(x: 0.11, y: 0.3, width: 0.02, height: 0.03)
        let glyphs = CGRect(x: 0.11, y: 0.3, width: 0.012, height: 0.015)
        let sites = PrintedNoteLinks.raisedSites(text: "11 ", box: candidate, confidence: 0.49, lines: []) { _ in glyphs }
        XCTAssertTrue(sites.body.isEmpty)
        XCTAssertTrue(sites.leading.isEmpty)
    }

    func testSoloDigitAtLeftOfAccurateLineIsALeadingLabel() {
        let box = CGRect(x: 0.11, y: 0.3, width: 0.01, height: 0.019)
        let lines = [PrintedNoteLinks.Line(text: "2. A printed note", box: line)]
        let sites = PrintedNoteLinks.raisedSites(text: "2", box: box, confidence: 0.5, lines: lines) { _ in nil }
        XCTAssertTrue(sites.body.isEmpty)
        XCTAssertEqual(sites.leading.map(\.label.value), ["2"])
    }

    func testRaisedDigitInsideWordIsRejectedWhileRaisedEndOfShortWordIsAccepted() {
        for (text, labels) in [("an2lysis", []), ("an2", ["2"]), ("an2b", []), ("a2", [])] {
            let sites = PrintedNoteLinks.raisedSites(text: text, box: line, confidence: 0.8, lines: []) { range in
                text[range] == "2" ? self.raised : self.host
            }
            XCTAssertEqual(sites.body.map(\.label.value), labels, text)
            XCTAssertTrue(sites.leading.isEmpty)
        }
    }

    func testPerPageLinkingDefersOnlyForMultiPageMerge() {
        for pageCount in [0, 1, 2, 5] {
            XCTAssertTrue(PrintedNoteLinks.linkPerPage(doMerge: false, pageCount: pageCount))
        }
        XCTAssertTrue(PrintedNoteLinks.linkPerPage(doMerge: true, pageCount: 0))
        XCTAssertTrue(PrintedNoteLinks.linkPerPage(doMerge: true, pageCount: 1))
        XCTAssertFalse(PrintedNoteLinks.linkPerPage(doMerge: true, pageCount: 2))
        XCTAssertFalse(PrintedNoteLinks.linkPerPage(doMerge: true, pageCount: 5))
    }

    func testFilingWarningsNameUnreadPagesAndSkipCompleteReads() {
        let complete = NoteLinkReport()
        let unread = NoteLinkReport(unreadPages: [3])
        XCTAssertFalse(complete.hasWarning)
        XCTAssertNil(complete.filingNotice)
        XCTAssertNil(NoteLinkReport.filingWarning([("complete.pdf", complete)]))
        XCTAssertEqual(NoteLinkReport.warningSuffix([]), "")
        XCTAssertTrue(unread.hasWarning)
        XCTAssertEqual(unread.filingNotice,
                       "Note links may be incomplete or go to the wrong note: PDF page 3 could not be read")
        XCTAssertEqual(NoteLinkReport.filingWarning([("00001 Letter.pdf", unread), ("complete.pdf", complete)]),
                       "⚠️ Printed note links may be incomplete or go to the wrong note in 1 output PDF "
                           + "(00001 Letter.pdf: PDF page 3 could not be read). Re-run it to try again.")
    }

    func testFilingWarningLimitsListedFilesAndPagesAndIncludesFailure() {
        let report = NoteLinkReport(unreadPages: [1, 3, 5, 7, 9, 11], failure: .scanTimedOut)
        let outputs = (1...4).map { ("scan\($0).pdf", report) }
        let warning = NoteLinkReport.filingWarning(outputs)
        XCTAssertTrue(warning?.contains("4 output PDFs") == true)
        XCTAssertTrue(warning?.contains("scan1.pdf: PDF pages 1, 3, 5, 7, 9 +1 more could not be read") == true)
        XCTAssertTrue(warning?.contains("the scan for printed notes ran out of time") == true)
        XCTAssertTrue(warning?.contains("scan3.pdf") == true)
        XCTAssertFalse(warning?.contains("scan4.pdf") == true)
        XCTAssertTrue(warning?.hasSuffix("; +1 more). Re-run them to try again.") == true)
        XCTAssertEqual(NoteLinkReport(failure: .patchFailed).filingNotice,
                       "Note links may be incomplete or go to the wrong note: the new links could not be saved and verified")
    }
}
