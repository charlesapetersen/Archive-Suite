#if DEBUG
import Foundation
import ProcessorCore
import VisionOCRKit
import XCTest

/// W49.proc-s342-verify (S-342, S-343): Scanned PDFs offers only the options a run uses, and its reader menu agrees with
/// what a run can resolve (S-343's checks are `SettingsTabsTestDriver` 6p: the reader menu is app-side).
final class ScannedPDFOptionsScopeTests: XCTestCase {
    // `ReaderChoice` tags (the app target's `SettingsReaderPicker.swift`, not compiled here).
    private let appleVision = "appleVision", gateway = "gateway"

    private func fingerprint(_ s: ScannedPDFSettings, pageKindReaders: [String: String] = [:]) -> String {
        ScannedPDFCheckpointKey.fingerprint(settings: s, readerName: "Reader", readerIdentity: "id",
                                            pageKindReaders: pageKindReaders, pageKindVersion: "v1",
                                            spreads: nil, rebuild: true)
    }

    // MARK: S-342

    /// Only the built-in reader uses spelling and context, so turning it off keeps a model reader's journal.
    func testLanguageCorrectionDoesNotCostAModelReadersJournal() {
        var on = ScannedPDFSettings(readerTag: gateway)
        on.languageCorrection = true
        var off = on
        off.languageCorrection = false
        XCTAssertEqual(fingerprint(on), fingerprint(off))
    }

    func testLanguageCorrectionStillKeysABuiltInJournal() {
        var on = ScannedPDFSettings(readerTag: appleVision)
        on.languageCorrection = true
        var off = on
        off.languageCorrection = false
        XCTAssertNotEqual(fingerprint(on), fingerprint(off))
    }

    func testLanguageCorrectionKeysTheJournalWhenAPageKindIsReadBuiltIn() {
        var on = ScannedPDFSettings(readerTag: gateway)
        on.setPageKindReaderTag(appleVision, for: .handwritten)
        on.languageCorrection = true
        var off = on
        off.languageCorrection = false
        let kinds = [PageKindName.handwritten.rawValue: "\(appleVision)|Apple Vision"]
        XCTAssertNotEqual(fingerprint(on, pageKindReaders: kinds), fingerprint(off, pageKindReaders: kinds))
    }

    /// A scanned PDF is never read as a photograph, so no preset reports changing "Photographed pages".
    func testPresetsNeverReportPhotographedPages() {
        for preset in Prefs.Preset.allCases {
            var s = ScannedPDFSettings(readerTag: appleVision)
            XCTAssertFalse(s.apply(preset).contains("Photographed pages"), preset.rawValue)
        }
    }

    /// Extract text writes no PDF, so no preset (each sets only PDF options or spelling and context) is offered.
    func testExtractTextOffersNoPresetsAndNoPDFOptions() {
        var s = ScannedPDFSettings(readerTag: appleVision)
        XCTAssertTrue(s.writesPDF)
        XCTAssertEqual(s.offeredPresets, [.bookScan, .newspaper, .typescript, .photographs])
        s.outputMode = .extractText
        XCTAssertFalse(s.writesPDF)
        XCTAssertEqual(s.offeredPresets, [])
    }

    /// Typescript changes only spelling and context, so it is offered, and applies it, only while the built-in reader
    /// reads a page.
    func testSpellingAndContextFollowsTheBuiltInReader() {
        var s = ScannedPDFSettings(readerTag: gateway)
        XCTAssertFalse(s.readsAnyPageBuiltIn)
        XCTAssertFalse(s.offeredPresets.contains(.typescript))
        XCTAssertEqual(s.apply(.typescript), [])
        XCTAssertTrue(s.languageCorrection, "a hidden setting is not changed")
        s.setPageKindReaderTag(appleVision, for: .typewritten)
        XCTAssertTrue(s.readsAnyPageBuiltIn)
        XCTAssertTrue(s.offeredPresets.contains(.typescript))
        XCTAssertEqual(s.apply(.typescript), ["Use spelling and context to help"])
        XCTAssertFalse(s.languageCorrection)
    }

    /// No migration: an old saved value with `imageDetail` still loads (there is nothing to migrate; owner, 2026-08-01).
    func testAnOldSavedPhotographedPagesValueIsIgnored() throws {
        let data = Data(#"{"readerTag":"appleVision","imageDetail":"half","useJBIG2":false}"#.utf8)
        let s = try JSONDecoder().decode(ScannedPDFSettings.self, from: data)
        XCTAssertFalse(s.useJBIG2)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(s), as: UTF8.self).contains("imageDetail"))
    }
}
#endif
