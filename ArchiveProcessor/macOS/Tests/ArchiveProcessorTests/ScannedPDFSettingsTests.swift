#if DEBUG
import Foundation
import ProcessorCore
import VisionOCRKit
import XCTest

/// W52.proc-pdf-settings-wizard: Scanned PDFs mode's own saved choices, on a scratch defaults domain per test.
final class ScannedPDFSettingsTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        let pair = ThrowawayDefaults.make("ScannedPDFSettingsTests")
        defaults = pair.defaults
        suiteName = pair.name
    }

    override func tearDown() {
        ThrowawayDefaults.discard(suiteName)
        defaults = nil
        super.tearDown()
    }

    private func everyFieldChanged() -> ScannedPDFSettings {
        var s = ScannedPDFSettings(readerTag: "direct|OpenRouter|some/model")
        s.pageKindReaderTags = ["handwriting": "localAgent"]
        s.outputMode = .extractText
        s.textFormat = .jsonl
        s.besideOriginal = false
        s.outputFolderBookmark = Data([1, 2, 3])
        s.outputFolderPath = "/tmp/out"
        s.openWhenDone = true
        s.rebuildImages = false
        s.warnDigitalText = false
        s.useJBIG2 = false
        s.photoDetail = .smallest
        s.rebuildMode = .grayscale
        s.joinHyphenated = false
        s.languageCorrection = false
        s.preserveAnnotations = true
        s.linkPrintedNotes = true
        s.linkPrintedNavigation = true
        s.splitFacingSpreads = true
        s.facingSpreadOrder = .rightToLeft
        s.setConcurrency(3)
        s.hasCompletedSetup = true
        return s
    }

    func testFreshSettingsTakeThePlannedDefaults() {
        let s = ScannedPDFSettingsStore.load(defaults) { "managed|x" }
        XCTAssertEqual(s.readerTag, "managed|x")
        XCTAssertEqual(s.outputMode, .searchablePDF)
        XCTAssertEqual(s.textFormat, .text)
        XCTAssertTrue(s.besideOriginal)
        XCTAssertNil(s.outputFolderBookmark)
        XCTAssertFalse(s.openWhenDone)
        XCTAssertTrue(s.rebuildImages)
        XCTAssertTrue(s.warnDigitalText)
        XCTAssertTrue(s.useJBIG2)
        XCTAssertEqual(s.photoDetail, .balanced)
        XCTAssertEqual(s.rebuildMode, .auto)
        XCTAssertTrue(s.joinHyphenated)
        XCTAssertFalse(s.preserveAnnotations)
        XCTAssertFalse(s.linkPrintedNotes)
        XCTAssertFalse(s.linkPrintedNavigation)
        XCTAssertFalse(s.splitFacingSpreads)
        XCTAssertEqual(s.facingSpreadOrder, .leftToRight)
        XCTAssertTrue((1...Prefs.maxConcurrency).contains(s.concurrency))
        XCTAssertFalse(s.hasCompletedSetup)
        XCTAssertNil(defaults.object(forKey: ScannedPDFSettingsStore.key), "loading writes nothing")
    }

    func testMakingAnOverrideTheDefaultDoesNotBringItBackWhenChangingReadersAgain() {
        var settings = ScannedPDFSettings(readerTag: "appleVision")
        let cloudReader = "direct|Gemini|gemini-2.5-flash"
        settings.setPageKindReaderTag(cloudReader, for: .handwritten)
        settings.setPageKindReaderTag(cloudReader, for: .typewritten)
        settings.setPageKindReaderTag("localAgent", for: .forms)

        settings.readerTag = cloudReader
        ScannedPDFSettingsStore.save(settings, to: defaults)
        settings = ScannedPDFSettingsStore.load(defaults) { "appleVision" }
        settings.readerTag = "appleVision"

        XCTAssertEqual(settings.activePageKindReaderTags, [.forms: "localAgent"])
        XCTAssertEqual(settings.pageKindReaderTags, ["forms": "localAgent"])
    }

    func testPreviouslySavedHiddenOverrideDoesNotReturnWhenTheDefaultChanges() {
        let json = #"{"readerTag":"localAgent","pageKindReaderTags":{"handwritten":"localAgent","forms":"onDevice"}}"#
        defaults.set(Data(json.utf8), forKey: ScannedPDFSettingsStore.key)
        var settings = ScannedPDFSettingsStore.load(defaults) { "appleVision" }
        settings.readerTag = "appleVision"

        XCTAssertEqual(settings.activePageKindReaderTags, [.forms: "onDevice"])
    }

    func testRoundTripKeepsEveryField() {
        let s = everyFieldChanged()
        ScannedPDFSettingsStore.save(s, to: defaults)
        let loaded = ScannedPDFSettingsStore.load(defaults) { XCTFail("a saved value needs no fresh reader"); return "" }
        XCTAssertEqual(loaded, s)
    }

    func testMissingAndUnreadableFieldsTakeTheirDefaults() throws {
        let json = #"{"readerTag":"localAgent","outputMode":"somethingNew","useJBIG2":"yes","linkPrintedNotes":true}"#
        defaults.set(Data(json.utf8), forKey: ScannedPDFSettingsStore.key)
        let s = ScannedPDFSettingsStore.load(defaults) { "appleVision" }
        XCTAssertEqual(s.readerTag, "localAgent")
        XCTAssertEqual(s.outputMode, .searchablePDF)
        XCTAssertTrue(s.useJBIG2)
        XCTAssertTrue(s.linkPrintedNotes)
        XCTAssertFalse(s.hasCompletedSetup)
    }

    func testAFolderPathWithoutItsBookmarkReadsAsNoFolder() {
        defaults.set(Data(#"{"readerTag":"appleVision","besideOriginal":false,"outputFolderPath":"/tmp/out"}"#.utf8),
                     forKey: ScannedPDFSettingsStore.key)
        let s = ScannedPDFSettingsStore.load(defaults) { "" }
        XCTAssertFalse(s.besideOriginal)
        XCTAssertNil(s.outputFolderBookmark)
        XCTAssertNil(s.outputFolderPath)
    }

    func testDamagedOrReaderlessValueStartsFresh() {
        defaults.set(Data("not json".utf8), forKey: ScannedPDFSettingsStore.key)
        XCTAssertEqual(ScannedPDFSettingsStore.load(defaults) { "appleVision" }, ScannedPDFSettings(readerTag: "appleVision"))
        defaults.set(Data(#"{"readerTag":"","hasCompletedSetup":true}"#.utf8), forKey: ScannedPDFSettingsStore.key)
        XCTAssertFalse(ScannedPDFSettingsStore.load(defaults) { "appleVision" }.hasCompletedSetup)
    }

    func testConcurrencyIsBounded() throws {
        var s = ScannedPDFSettings(readerTag: "appleVision")
        s.setConcurrency(0)
        XCTAssertEqual(s.concurrency, 1)
        s.setConcurrency(500)
        XCTAssertEqual(s.concurrency, Prefs.maxConcurrency)
        defaults.set(Data(#"{"readerTag":"appleVision","concurrency":99}"#.utf8), forKey: ScannedPDFSettingsStore.key)
        XCTAssertEqual(ScannedPDFSettingsStore.load(defaults) { "" }.concurrency, Prefs.maxConcurrency)
    }

    func testPresetsReportOnlyWhatChanged() {
        var s = ScannedPDFSettings(readerTag: "appleVision")
        XCTAssertEqual(s.apply(.bookScan), [])
        XCTAssertEqual(s.apply(.newspaper), [])
        XCTAssertEqual(s.apply(.photographs), ["Photo detail"])
        XCTAssertEqual(s.photoDetail, .maximum)
        XCTAssertEqual(s.apply(.typescript), ["Photo detail", "Use spelling and context to help"])
        XCTAssertFalse(s.languageCorrection)
        XCTAssertEqual(s.apply(.bookScan), ["Use spelling and context to help"])
        s.useJBIG2 = false
        s.rebuildMode = .blackAndWhite
        s.rebuildImages = false
        s.joinHyphenated = false
        XCTAssertEqual(s.apply(.newspaper), ["Find words broken across two lines", "Make text pages smaller",
                                             "Page appearance", "Replace old selectable text"])
        XCTAssertEqual(Prefs.Preset.typescript.summary(afterChanging: []), "Typescript applied — your settings already matched.")
    }

    func testPresetLeavesTheUsersOwnChoicesAlone() {
        for preset in Prefs.Preset.allCases {
            var s = everyFieldChanged()
            s.apply(preset)
            let v = preset.values
            var expected = everyFieldChanged()
            expected.rebuildImages = v.rebuildImages
            expected.useJBIG2 = v.useJBIG2
            expected.joinHyphenated = v.joinHyphenated
            expected.rebuildMode = v.rebuildMode
            expected.photoDetail = v.photoDetail
            // A model reader: spelling and context is the built-in reader's, so a preset leaves it (S-342).
            XCTAssertFalse(s.readsAnyPageBuiltIn)
            XCTAssertEqual(s, expected, "\(preset) touched a setting it has no reason to set")
        }
    }

    /// The isolation the owner asked for: saving, loading, applying a preset and forgetting Scanned PDFs' settings leaves
    /// every other key, Archival Photos' reader flags and the standalone engine's keys included, exactly as it was.
    func testNeverTouchesArchivalPhotosSettings() throws {
        let archival: [String: Any] = [
            DefaultsKeys.useAppleVision: false, DefaultsKeys.useGateway: true,
            DefaultsKeys.gatewayManagedModel: "some-model", DefaultsKeys.selectedProvider: "Gemini",
            DefaultsKeys.useLocalAgent: false, DefaultsKeys.batchMode: true,
            DefaultsKeys.processingHistory: Data([9]),
            "useJBIG2": false, "photoDetail": "smallest", "rebuildMode": "grayscale", "outputFolder": "/tmp/elsewhere",
        ]
        for (k, v) in archival { defaults.set(v, forKey: k) }
        let before = try XCTUnwrap(defaults.persistentDomain(forName: suiteName)) as NSDictionary

        var s = ScannedPDFSettingsStore.load(defaults) { "appleVision" }
        s.apply(.photographs)
        s.useJBIG2 = true
        ScannedPDFSettingsStore.save(s, to: defaults)
        _ = ScannedPDFSettingsStore.load(defaults) { "" }

        var after = try XCTUnwrap(defaults.persistentDomain(forName: suiteName))
        XCTAssertNotNil(after.removeValue(forKey: ScannedPDFSettingsStore.key))
        XCTAssertEqual(after as NSDictionary, before)

        ScannedPDFSettingsStore.reset(defaults)
        XCTAssertEqual(try XCTUnwrap(defaults.persistentDomain(forName: suiteName)) as NSDictionary, before)
    }

    func testSnapshotCarriesTheModesChoices() {
        let s = everyFieldChanged()
        let snap = s.snapshot
        XCTAssertEqual(snap.mode, .text)
        XCTAssertEqual(snap.textFormat, .jsonl)
        XCTAssertFalse(snap.useJBIG2)
        XCTAssertEqual(snap.photoDetail, .smallest)
        XCTAssertFalse(snap.joinHyphenated)
        XCTAssertFalse(snap.languageCorrection)
        XCTAssertTrue(snap.preserveAnnotations)
        XCTAssertEqual(ScannedPDFSettings(readerTag: "appleVision").snapshot.mode, .searchablePDF)
    }
}
#endif
