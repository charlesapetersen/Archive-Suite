import XCTest

/// S-355: the scan landing after the sheet opens refreshes the offers; it must not undo an explicit
/// "Original reader" pick.
final class OCRRetrySelectionTests: XCTestCase {
    func testARefreshFillsTheDefaultBeforeThePick() {
        var selection = OCRRetrySelection()
        selection.offerDefault(nil)
        selection.offerDefault("subscription")
        XCTAssertEqual(selection.selectedID, "subscription")
    }

    func testARefreshKeepsAnExplicitOriginalReaderPick() {
        var selection = OCRRetrySelection()
        selection.offerDefault("vision")
        selection.pick(nil)
        selection.offerDefault("subscription")
        XCTAssertNil(selection.selectedID)
    }

    func testARefreshKeepsAnExplicitBackendPick() {
        var selection = OCRRetrySelection()
        selection.offerDefault("vision")
        selection.pick("gemma")
        selection.offerDefault("subscription")
        XCTAssertEqual(selection.selectedID, "gemma")
    }
}
