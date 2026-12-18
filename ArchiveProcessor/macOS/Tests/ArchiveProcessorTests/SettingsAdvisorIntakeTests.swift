import SwiftUI
import XCTest
import ProcessorCore

final class SettingsAdvisorIntakeTests: XCTestCase {
    func testScriptChoicesKeepTheirStoredNamesAndDistinctLabels() {
        let scripts: [(CollectionScript, String, String)] = [
            (.japanese, "japanese", "Japanese (Kana / Kanji)"),
            (.korean, "korean", "Korean (Hangul / Hanja)"),
            (.persianOttomanUrdu, "persianOttomanUrdu", "Persian / Ottoman / Urdu"),
            (.otherHistorical, "otherHistorical", "Other historical script"),
        ]
        for entry in WritingCatalog.script.entries {
            XCTAssertEqual(CollectionScript(rawValue: entry.id)?.label, entry.name)
        }
        for (script, storedName, label) in scripts {
            XCTAssertEqual(CollectionScript(rawValue: storedName), script)
            XCTAssertEqual(script.label, label)
            XCTAssertFalse(script.isLatinForm)
            XCTAssertNil(script.stratum)
        }
        XCTAssertEqual(CollectionScript(rawValue: "chinese")?.stratum, "N5")
        XCTAssertTrue(CollectionScript(rawValue: "fraktur")?.isLatinForm == true)
    }

    func testJapanesePilotSeparatesMeijiPrintFromKuzushiji() {
        let local = caveats([.japanese: 100], staysOnMac: true)
        XCTAssertEqual(local.count, 1)
        XCTAssertTrue(local[0].contains("Qwen3-VL 8B"))
        XCTAssertFalse(local[0].contains("%"), "the withdrawn N7 figures stay out (owner, 2026-12-16)")
        XCTAssertFalse(local[0].contains("N7"))
        XCTAssertTrue(local[0].contains("Pilot older handwriting separately"))
        XCTAssertFalse(local[0].contains("Gemini"))

        let online = caveats([.japanese: 2], staysOnMac: false)
        XCTAssertEqual(online.count, 1)
        XCTAssertTrue(online[0].contains("Gemini 4 Hydrogen Low"))
        XCTAssertFalse(online[0].contains("N7"))
        XCTAssertFalse(online[0].contains("88.07%"))
        XCTAssertTrue(online[0].contains("53.06%"))
        XCTAssertTrue(online[0].contains("E13 earthquake chronicle"))
    }

    func testKoreanPilotChecksBothWritingSystemsAndColumnOrder() {
        let online = caveats([.korean: 33], staysOnMac: false).joined()
        for words in ["five Korean pages", "Hangul and Hanja", "column order", "73.64%", "N9 historical print"] {
            XCTAssertTrue(online.contains(words), words)
        }
        let local = caveats([.korean: 33], staysOnMac: true).joined()
        XCTAssertTrue(local.contains("five Korean pages"))
        XCTAssertFalse(local.contains("GPT-6.2"))
    }

    func testPersianMeasurementIsLimitedToQajarMaterial() {
        let online = caveats([.persianOttomanUrdu: 8], staysOnMac: false).joined()
        for words in ["five pages", "right-to-left", "Qajar Persian print", "93.39%", "36 printed pages", "one handwritten decree"] {
            XCTAssertTrue(online.contains(words), words)
        }
        let local = caveats([.persianOttomanUrdu: 8], staysOnMac: true).joined()
        XCTAssertTrue(local.contains("particular script and hand"))
        XCTAssertFalse(local.contains("Gemini"))
    }

    func testOtherScriptOffersFivePagePilotAtAnyPositiveShare() {
        for staysOnMac in [true, false] {
            let notes = caveats([.otherHistorical: 0.1], staysOnMac: staysOnMac)
            XCTAssertEqual(notes.count, 1)
            XCTAssertTrue(notes[0].contains("five representative pages"))
            XCTAssertTrue(notes[0].contains("original script"))
            XCTAssertFalse(notes[0].contains("Javanese"))
            let javanese = CollectionScript(rawValue: "Java")!
            XCTAssertTrue(caveats([javanese: 20]).joined().contains("7 of 40"))
        }
        XCTAssertTrue(caveats([.otherHistorical: 0, .japanese: -1, .latin: 100]).isEmpty)
    }

    func testCustomAndAdditionalScriptsKeepTheirNamesAndShareOnePilot() throws {
        let tibetan = try XCTUnwrap(CollectionScript(rawValue: "Tibt"))
        let custom = try XCTUnwrap(CollectionScript.stored("custom-Local hand: 甲:37.5"))
        XCTAssertEqual(custom.script.label, "Local hand: 甲")
        XCTAssertEqual(custom.share, 37.5)
        XCTAssertNil(custom.script.stratum)
        XCTAssertNil(tibetan.stratum)
        let notes = caveats([custom.script: 37.5, tibetan: 50, .otherHistorical: 12.5])
        XCTAssertEqual(notes.count, 1)
        XCTAssertTrue(notes[0].contains("original script"))
    }

    func testVerticalLayoutBlocksVisionAndAnyVisionCascadeOnly() {
        let blocker = SettingsAdvisorIntake.verticalReadingBlocker
        XCTAssertNil(blocker(false, "apple-vision", []))
        XCTAssertNil(blocker(true, "apple-fm-27", []))
        XCTAssertNil(blocker(true, "qwen3-vl-8b-mlx4", []))
        XCTAssertNil(blocker(true, "cascade", ["qwen3-vl-8b-mlx4"]))
        let vision = blocker(true, "apple-vision", [])
        XCTAssertTrue(vision?.contains("does not read vertical columns") == true)
        XCTAssertFalse(vision?.contains("%") == true, "the withdrawn N7 Vision figure stays out")
        XCTAssertEqual(blocker(true, "cascade", ["other", "apple-vision"]), vision)

        let notes = caveats(verticalText: true, runsAppleVision: true).joined()
        XCTAssertTrue(notes.contains("column order"))
        let switched = caveats(verticalText: true).joined()
        XCTAssertFalse(switched.contains("Apple Vision"))
        XCTAssertFalse(switched.contains("choose"))
        XCTAssertTrue(switched.contains("column order"))
        XCTAssertTrue(caveats(runsAppleVision: true).isEmpty)
    }

    func testTableCaveatUsesInclusiveCombinedShare() {
        XCTAssertTrue(caveats(kinds: ["forms": 9.9, "registers": 10]).isEmpty)
        for mix in [["forms": 20.0], ["registers": 20], ["forms": 12, "registers": 8], ["registers": 80]] {
            let notes = caveats(kinds: mix)
            XCTAssertEqual(notes.count, 1)
            XCTAssertTrue(notes[0].contains("wrong rows or columns"))
            XCTAssertTrue(notes[0].contains("before exporting"))
        }
    }

    func testDiplomaticCaveatCoexistsWithOtherAdvice() {
        let notes = caveats([.otherHistorical: 100], kinds: ["registers": 20],
                            verticalText: true, diplomaticSpelling: true)
        XCTAssertEqual(notes.count, 4)
        XCTAssertTrue(notes.contains { $0.contains("silently modernize spelling") && $0.contains("original spelling") })
        XCTAssertFalse(caveats(verticalText: true).contains(SettingsAdvisorIntake.diplomaticCaveat))
    }

    @MainActor
    func testGuideTargetsTheTrackedDocumentAndNotesRenderAtSheetWidth() {
        let guide = SettingsAdvisorIntake.guideURL
        XCTAssertEqual(SettingsAdvisorIntake.guideTitle, "Historical OCR Guide")
        XCTAssertEqual(guide.scheme, "https")
        XCTAssertEqual(guide.host, "github.com")
        XCTAssertEqual(guide.path, "/charlesapetersen/Archive-Lab/blob/main/docs/HISTORICAL_OCR_GUIDE.md")

        let linkOnly = ImageRenderer(content: SettingsAdvisorIntakeNotes(caveats: []).frame(width: 560))
        let detailed = ImageRenderer(content: SettingsAdvisorIntakeNotes(caveats: caveats(
            [.japanese: 50, .otherHistorical: 50], kinds: ["forms": 20],
            verticalText: true, diplomaticSpelling: true, runsAppleVision: true
        )).frame(width: 560))
        guard let linkImage = linkOnly.cgImage, let detailedImage = detailed.cgImage else {
            return XCTFail("The Advisor notes did not render")
        }
        XCTAssertEqual(detailedImage.width, 560)
        XCTAssertGreaterThan(detailedImage.height, linkImage.height)
    }

    private func caveats(_ scripts: [CollectionScript: Double] = [:], kinds: [String: Double] = [:],
                         verticalText: Bool = false, diplomaticSpelling: Bool = false, staysOnMac: Bool = true,
                         runsAppleVision: Bool = false) -> [String] {
        SettingsAdvisorIntake.caveats(
            scriptShares: scripts, documentKindShares: kinds, verticalText: verticalText,
            diplomaticSpelling: diplomaticSpelling, staysOnMac: staysOnMac, runsAppleVision: runsAppleVision
        )
    }
}
