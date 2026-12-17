import AppKit
import Darwin
import PDFKit
import XCTest

// W40.d2 — the Processor's review dialogs driven by hand. The real Process Files window, the real Start, and every
// review the run opens answered with choices that differ from what was proposed, by the keys and clicks a user has;
// then the output is read back to see that it carries those choices and not the proposals.
//
// The reader is a stand-in `claude` CLI on the Local Agent backend (`scripts/fake_local_agent.py`): no key, no money,
// and it proposes the same thing for every photo (New Document, upright), so every difference in the output is the
// test's hand. Apple Vision cannot read in the VM guest (W40.d1), and it could not open these dialogs anyway.
//
// Run A, Automatic tagging with the Manual approach: the Review rotation pass (photo 3 turned 90°) and the per-page
// segmentation review (photos 1-2 Box, photo 4 Continuation, photo 5 removed), both by their keys as the window opens,
// after a row click and after a radio click (W40.fix-processor-review-keys), the box/folder confirmation
// (photo 2 turned to Folder), and Complete. Run B, Manual tagging (Segment & Tag): photo 1 Box, photo 2 Folder,
// photos 3-4 one document tagged by typing a date, a subject and a quality, photo 5 removed, photo 6 a second
// document with its own date and subject. Rotation is off in B, so its photo 3 is A's photo 3 unturned.
//
// It runs only in `PROCESSOR_JOURNEY=reviews ops/gui/vm-gui-runner.sh processor xcuitest`
// (`ArchiveProcessor/scripts/journey-review-dialogs.sh`), which copies six photos of a rehearsal box into
// TEST_RUNNER_W40D2_DIR/in and the stand-in CLI beside them. Every other run skips it.
@MainActor
final class ReviewDialogsJourneyUITests: XCTestCase {
    private var app: XCUIApplication!
    private var scratchRoot: URL!
    private var dir: URL!

    override func setUp() async throws {
        continueAfterFailure = false
        guard let path = ProcessInfo.processInfo.environment["W40D2_DIR"], !path.isEmpty else {
            throw XCTSkip("W40.d2 journey: runs only under PROCESSOR_JOURNEY=reviews")
        }
        dir = URL(fileURLWithPath: path, isDirectory: true)
        // The runner is sandboxed: the output goes where it can read it back; the app is not, and writes there.
        scratchRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("w40d2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratchRoot, withIntermediateDirectories: true)
        app = .archiveProcessorUITestApp()
    }

    override func tearDown() async throws {
        app?.terminate()
        app = nil
    }

    /// Page 2's Classification against the choices made: the reviews' answers reach page 2 as well as the tags
    /// (W40.fix-processor-review-classification-stale; this journey found page 2 keeping the reader's proposal).
    private func expectClassifications(_ files: [Int: Output], _ want: [Int: String], run: String) {
        let wrong = want.keys.sorted().filter { files[$0]?.classification != want[$0] }
        guard !wrong.isEmpty else { return }
        print("[w40d2] run \(run) page-2 Classification differs from the choice for photos \(wrong): "
              + wrong.map { "\($0) is '\(files[$0]?.classification ?? "-")', chose '\(want[$0]!)'" }.joined(separator: "; "))
        for n in wrong { XCTAssertEqual(files[n]?.classification, want[n], "photo \(n)'s page 2 Classification") }
    }

    func testReviewDialogsByHand() throws {
        let a = try runA()
        let b = try runB()

        // Photo 3 was turned 90° by hand in A and left in B. The photo and its PDF canvas turn together.
        let a3 = try XCTUnwrap(a[3], "run A wrote photo 3"), b3 = try XCTUnwrap(b[3], "run B wrote photo 3")
        print("[w40d2] photo 3 page 1 image: A \(a3.imageShape), B \(b3.imageShape)")
        let shapeA = a3.imageShape.split(separator: " ").first, shapeB = b3.imageShape.split(separator: " ").first
        XCTAssertNotEqual(shapeA, "unknown")
        XCTAssertNotEqual(shapeB, "unknown")
        XCTAssertNotEqual(shapeA, shapeB, "the 90° chosen in Review rotation is baked into photo 3's PDF")
        XCTAssertEqual(a3.size.width, b3.size.height, accuracy: 1, "page 1 follows the turned photo width")
        XCTAssertEqual(a3.size.height, b3.size.width, accuracy: 1, "page 1 follows the turned photo height")
    }

    func testSegmentationKeysAfterDraggingThumbnailSlider() throws {
        let fixture = try ReviewFixture(photos: 6, width: 800, height: 1200)
        defer { fixture.remove() }
        _ = try launch("slider-focus", [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewDocumentSegmentation", "YES"
        ], input: fixture.input)
        clickStart()
        let review = reviewWindow("Document Segmentation Review", timeout: 90)
        let footer = review.staticTexts.matching(NSPredicate(
            format: "label CONTAINS 'new document' OR value CONTAINS 'new document'"
        )).firstMatch
        let slider = review.sliders.firstMatch
        XCTAssertTrue(slider.isHittable)
        let original = review.staticTexts["400px"]
        XCTAssertTrue(original.exists, "the review opens with 400 px thumbnails")
        let left = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        let thumb = slider.coordinate(withNormalizedOffset: CGVector(dx: (400 - 60) / (800 - 60), dy: 0.5))
        thumb.click(forDuration: 0.1, thenDragTo: left)
        XCTAssertTrue(original.waitForNonExistence(timeout: 3), "the drag changes the displayed thumbnail size")
        press(["3"], footer, reads: "1 box", "after the slider drag, 3 makes the focused row a Box")
        press([.downArrow, "4"], footer, reads: "1 folder", "the next row can still be reached and changed")
        XCTAssertTrue(text(of: footer).contains("1 box"), "the second change applies to a different row")
        shot("round5-slider-keyboard")
    }

    func testBoxFolderReviewClassificationAndConfirmationByKeyboard() throws {
        let fixture = try ReviewFixture(photos: 6, width: 800, height: 1200)
        defer { fixture.remove() }
        _ = try launch("box-folder-keys", [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewDocumentSegmentation", "NO"
        ], collectionID: true, classificationCycle: true, input: fixture.input)
        clickStart()
        let labels = app.windows["Confirm Box & Folder Labels"]
        XCTAssertTrue(labels.staticTexts["1 box, 1 folder"].waitForExistence(timeout: 90))
        let footer = labels.staticTexts.matching(NSPredicate(format: "label MATCHES %@ OR value MATCHES %@",
            #"\d+ box(?:es)?, \d+ folders?"#, #"\d+ box(?:es)?, \d+ folders?"#)).firstMatch
        app.typeKey("d", modifierFlags: [])
        let onlyBox = "1 box, 0 folders"
        let onlyFolder = "0 boxes, 1 folder"
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            [onlyBox, onlyFolder].contains(self.text(of: footer))
        }, object: footer)
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 5), .completed,
                       "D changes the focused label to a document")
        let firstWasFolder = text(of: footer) == onlyBox
        press([.downArrow, firstWasFolder ? "f" : "3"], footer, reads: firstWasFolder ? onlyFolder : onlyBox,
              "Down changes the other label's classification")
        press([.upArrow, firstWasFolder ? "3" : "f"], footer, reads: "1 box, 1 folder",
              "Up restores a label on the first row")
        shot("round5-box-folder-keyboard")
        app.typeKey(.return, modifierFlags: [])
        waitGone(labels, "Return confirms the label review")
    }

    func testSkipTaggingFinishesProcessFiles() throws {
        try verifyStageSkip(stage: "Tagging", resume: false)
    }

    func testSkipTaggingPreservesCompletedMetadataOnFrozenResume() throws {
        let fixture = try ReviewFixture(photos: 12, width: 800, height: 1200)
        defer { fixture.remove() }
        let name = "skip-tagging-frozen-resume"
        let settings = [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewDocumentSegmentation", "YES"
        ]
        let out = try launch(name, settings + ["-APUITestInterruptReviewedWrite"], input: fixture.input, metadataDelay: 8)
        clickStart()
        reviewWindow("Document Segmentation Review", timeout: 120).buttons["Confirm"].click()

        let status = app.staticTexts["ap.ocr.activeStatus"]
        let startedTagging = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.text(of: status).range(of: #"Tagging documents \([1-9][0-9]* of "#,
                                        options: .regularExpression) != nil
        }, object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [startedTagging], timeout: 90), .completed,
                       "at least one document received metadata before Skip Tagging")
        app.buttons["ap.ocr.skipStage"].click()

        let complete = app.buttons["Complete"]
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        let files = app.scrollViews["ap.files.scroll"]
        for _ in 0..<6 where !files.frame.contains(complete.frame) {
            files.scroll(byDeltaX: 0, deltaY: -300)
        }
        XCTAssertTrue(files.frame.contains(complete.frame) && complete.isHittable)
        complete.click()

        let resume = app.descendants(matching: .any)["ap.ocr.resumeRun"]
        XCTAssertTrue(resume.waitForExistence(timeout: 40), "the write stops after saving the accepted review")
        XCTAssertTrue(filedPDFs(in: out).isEmpty)
        let tagCalls = try callCount(name, kind: "tags")

        _ = try launch(name, settings, preservePendingRun: true, input: fixture.input)
        XCTAssertTrue(resume.waitForExistence(timeout: 40))
        resume.click()
        waitForDone(name)
        let filed = filedPDFs(in: out)
        XCTAssertEqual(filed.count, fixture.count)
        XCTAssertEqual(try ocrCallCount(name), fixture.count)
        XCTAssertEqual(try callCount(name, kind: "tags"), tagCalls, "Resume uses the saved metadata")
        let tagged = filed.filter { catalogueTags(of: $0).contains("War Department") }.count
        XCTAssertGreaterThan(tagged, 0, "metadata applied before Skip Tagging survives the interruption")
        XCTAssertLessThan(tagged, fixture.count, "skipped documents stay untagged after Resume")
    }

    func testSkipDatingFinishesProcessFiles() throws {
        try verifyStageSkip(stage: "Dating", resume: false)
    }

    func testSkipTaggingAndResumeFinishesProcessFiles() throws {
        try verifyStageSkip(stage: "Tagging", resume: true)
    }

    func testSkipDatingAndResumeFinishesProcessFiles() throws {
        try verifyStageSkip(stage: "Dating", resume: true)
    }

    private func verifyStageSkip(stage: String, resume: Bool) throws {
        let isTagging = stage == "Tagging"
        let tagging = isTagging ? "automatic" : "none"
        let dating = isTagging ? "NO" : "YES"
        let fixture = try ReviewFixture(photos: 6, width: 800, height: 1200)
        defer { fixture.remove() }
        let name = "skip-\(stage.lowercased())\(resume ? "-resume" : "")"
        let out = try launch(name, [
            "-taggingModeRaw", tagging, "-datingEnabled", dating, "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewDocumentSegmentation", "NO"
        ], input: fixture.input, datedOCR: true, metadataDelay: 8)
        clickStart()
        let skip = app.buttons["ap.ocr.skipStage"]
        XCTAssertTrue(skip.waitForExistence(timeout: 90), "Skip \(stage) appears while the optional stage runs")
        XCTAssertEqual(skip.label, "Skip \(stage)")
        XCTAssertTrue(skip.isHittable)
        if resume {
            app.buttons["ap.ocr.cancelRun"].click()
            let recovery = app.buttons["ap.ocr.skip\(stage)Resume"]
            let enabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                recovery.exists && recovery.isEnabled
            }, object: recovery)
            XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 30), .completed)
            XCTAssertEqual(recovery.label, "Skip \(stage) & Resume")
            shot("round5-\(name)")
            recovery.click()
        } else {
            shot("round5-\(name)")
            skip.click()
        }
        if isTagging {
            let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
            let done = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Done.' OR value BEGINSWITH 'Done.'")).firstMatch
            let finish = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in complete.exists || done.exists }, object: app)
            XCTAssertEqual(XCTWaiter.wait(for: [finish], timeout: 60), .completed)
            if complete.exists {
                let files = app.scrollViews["ap.files.scroll"]
                for _ in 0..<6 where !complete.isHittable { files.scroll(byDeltaX: 0, deltaY: -300) }
                XCTAssertTrue(complete.isHittable)
                complete.click()
            }
        }
        let done = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Done.' OR value BEGINSWITH 'Done.'")).firstMatch
        let reviewSaveError = app.staticTexts.matching(NSPredicate(format:
            "label BEGINSWITH 'Could not save the review.' OR value BEGINSWITH 'Could not save the review.'"
        )).firstMatch
        let result = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in done.exists || reviewSaveError.exists },
                                               object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [result], timeout: 40), .completed, app.debugDescription)
        shot("round5-\(name)-result")
        XCTAssertFalse(reviewSaveError.exists, "the review must save after a stage is skipped")
        XCTAssertTrue(text(of: done).hasPrefix("Done. 6 succeeded, 0 failed."))
        let files = filedPDFs(in: out)
        XCTAssertEqual(files.count, 6, "the skipped stage does not cancel PDF output")
        XCTAssertEqual(try ocrCallCount(name), 6, "each input was read once")
        for file in files {
            XCTAssertNotNil(catalogueRecord(for: file), "each filed PDF has a catalogue record")
            let tags = catalogueTags(of: file)
            XCTAssertFalse(tags.contains("War Department"), "the stand-in subject was skipped")
            XCTAssertFalse(tags.contains("1978"), "the stand-in date was skipped")
        }
    }

    func testStopNowAndDismissReleaseTheCatalogueLock() throws {
        let fixture = try ReviewFixture(photos: 6, width: 800, height: 1200)
        defer { fixture.remove() }
        let out = try launch("stop-now", [
            "-taggingModeRaw", "none", "-datingEnabled", "NO", "-rotationModeRaw", "off"
        ], input: fixture.input, ocrDelay: 20)
        clickStart()
        let cancel = app.buttons["ap.ocr.cancelRun"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 30))
        let lockURL = scratchRoot.appendingPathComponent("state/catalogue-processing.lock")
        let lock = open(lockURL.path, O_RDWR)
        guard lock >= 0 else { return XCTFail("The processing lock file must exist during the run") }
        defer { close(lock) }
        XCTAssertEqual(flock(lock, LOCK_EX | LOCK_NB), -1, "Process Files holds the catalogue lock")
        XCTAssertEqual(errno, EWOULDBLOCK)

        cancel.click()
        let stopNow = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Stop Now'"), object: cancel)
        XCTAssertEqual(XCTWaiter.wait(for: [stopNow], timeout: 5), .completed)
        shot("round5-stop-now")
        cancel.click()
        let dismiss = app.buttons["ap.ocr.dismissRun"]
        XCTAssertTrue(dismiss.waitForExistence(timeout: 10))
        XCTAssertEqual(flock(lock, LOCK_EX | LOCK_NB), 0, "Stop Now releases the catalogue lock")
        XCTAssertEqual(flock(lock, LOCK_UN), 0)
        XCTAssertTrue(filedPDFs(in: out).isEmpty, "the stopped run has published no PDFs")

        dismiss.click()
        XCTAssertTrue(dismiss.waitForNonExistence(timeout: 10))
        XCTAssertEqual(flock(lock, LOCK_EX | LOCK_NB), 0, "Dismiss leaves the catalogue lock available")
        XCTAssertEqual(flock(lock, LOCK_UN), 0)
        let start = app.buttons["ap.ocr.start"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in start.exists && start.isEnabled },
                                              object: start)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed, "the same window can start another run")
        shot("round5-dismissed-run")
    }

    func testAutomaticReviewUndoThroughFiling() throws {
        try automaticClassificationUndo()
        try automaticCollectionNamesUndoAndRedoClassification()
        try automaticReviewRetainsPageRemovalAndReusesMatchingAnswers()
        try rotationUndoFromAutomaticReviewSurvivesResume()
        try resumeFrozenAutomaticReview()
    }

    func testDocumentTagsAppearOnlyOnFirstPhoto() throws {
        // Even when the reader calls its first page a continuation, the segment still has a first photo.
        _ = try launch("tags-on-first-photo", [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewDocumentSegmentation", "NO"
        ], agentClass: "document_continuation")
        clickStart()
        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["Document Segments (1)"].exists)

        let photos = try XCTUnwrap(ProcessInfo.processInfo.environment["W40D2_PHOTOS"]).split(separator: "|")
        XCTAssertGreaterThanOrEqual(photos.count, 2)
        let rows = app.descendants(matching: .any)
        let first = rows["ap.files.row.\(photos[0])"].firstMatch
        let next = rows["ap.files.row.\(photos[1])"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(next.exists)
        let firstTag = first.staticTexts["War Department"]
        XCTAssertTrue(firstTag.exists)
        XCTAssertGreaterThanOrEqual(firstTag.frame.minY, first.staticTexts[String(photos[0])].frame.maxY)
        XCTAssertFalse(next.staticTexts["War Department"].exists)
        shot("w40d2-tags-on-first-photo")
        complete.click()
        waitForDone("tags-on-first-photo")
    }

    private func automaticClassificationUndo() throws {
        let name = "automatic-classification-undo"
        let out = try launch(name, [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewDocumentSegmentation", "NO"
        ])
        clickStart()
        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        let photo = try XCTUnwrap(ProcessInfo.processInfo.environment["W40D2_PHOTOS"]?.split(separator: "|").first)
        let row = app.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", String(photo), String(photo))).firstMatch
        XCTAssertTrue(row.exists)
        row.doubleClick()
        let editor = app.sheets.containing(.staticText, identifier: "Edit Classification").firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.radioButtons.matching(NSPredicate(format: "label CONTAINS 'Folder Label' OR title CONTAINS 'Folder Label'"))
            .firstMatch.click()
        editor.buttons["Apply"].click()

        let undo = app.buttons["ap.review.undo"]
        let redo = app.buttons["ap.review.redo"]
        XCTAssertTrue(undo.isEnabled)
        undo.click()
        XCTAssertTrue(redo.isEnabled)
        redo.click()
        XCTAssertTrue(undo.isEnabled)
        shot(name)
        complete.click()

        waitForDone(name)
        let files = outputs(in: out)
        XCTAssertEqual(files.count, 6)
        expectClassifications(files, [1: "Folder"], run: name)
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    private func automaticCollectionNamesUndoAndRedoClassification() throws {
        let name = "automatic-collection-undo"
        let out = try launch(name, [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewDocumentSegmentation", "YES"
        ], collectionID: true)
        clickStart()
        let pages = reviewWindow("Document Segmentation Review", timeout: 120)
        app.typeKey(.return, modifierFlags: [])
        waitGone(pages, "the page review has been confirmed")

        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        let initialTags = try callCount(name, kind: "tags")
        XCTAssertGreaterThan(initialTags, 0)
        let photo = try XCTUnwrap(ProcessInfo.processInfo.environment["W40D2_PHOTOS"]?.split(separator: "|").first)
        let row = app.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", String(photo), String(photo)))
            .firstMatch
        row.click()
        app.typeKey("3", modifierFlags: [])
        XCTAssertTrue(app.buttons["ap.review.undo"].firstMatch.isEnabled)
        complete.click()

        let names = app.windows["Review Collection Names"]
        let organize = names.buttons["Confirm and Organize"]
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        XCTAssertTrue(names.staticTexts["1 box"].exists, "the pending classification supplies the collection's box")
        let field = names.textFields.firstMatch
        let suggestion = field.value as? String
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeKey(.delete, modifierFlags: [])
        field.typeText("Review Undo Collection")
        field.typeKey(.return, modifierFlags: [])
        let undo = names.buttons["ap.review.undo"]
        undo.click()
        XCTAssertEqual(field.value as? String, suggestion)
        undo.click()

        XCTAssertTrue(complete.waitForExistence(timeout: 60))
        let redo = app.buttons["ap.review.redo"].firstMatch
        redo.click()
        redo.click()
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        XCTAssertEqual(field.value as? String, "Review Undo Collection")
        XCTAssertEqual(try callCount(name, kind: "tags"), initialTags,
                       "moving between the two reviews does not ask the tagger again")
        organize.click()
        waitForDone(name)
        let files = outputs(in: out, organized: true)
        XCTAssertEqual(files.count, 6)
        expectClassifications(files, [1: "Box"], run: name)
        let box = try XCTUnwrap(files[1])
        XCTAssertTrue(box.tags.contains("Box"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: box.pdf.deletingPathExtension().appendingPathExtension("json").path),
                       "the old document candidate's JSON cannot be filed with a box label")
        XCTAssertTrue(files.values.allSatisfy {
            $0.pdf.deletingLastPathComponent().lastPathComponent == "Review Undo Collection"
        })
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    private func automaticReviewRetainsPageRemovalAndReusesMatchingAnswers() throws {
        let name = "automatic-page-undo"
        let out = try launch(name, [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewDocumentSegmentation", "YES"
        ])
        clickStart()

        let heading = "Document Segmentation Review"
        let pages = reviewWindow(heading, timeout: 120)
        let summary = pages.staticTexts.matching(NSPredicate(
            format: "label CONTAINS 'new document' OR value CONTAINS 'new document'"
        )).firstMatch
        press(["x"], summary, reads: "1 removed", "mark the first page for removal")
        app.typeKey(.return, modifierFlags: [])

        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        func waitForAutomaticReview(_ segments: Int) {
            XCTAssertTrue(complete.waitForExistence(timeout: 90))
            XCTAssertTrue(app.staticTexts["Document Segments (\(segments))"].exists)
        }
        waitForAutomaticReview(5)
        let firstTagCount = try callCount(name, kind: "tags")
        XCTAssertGreaterThan(firstTagCount, 0)
        app.buttons["ap.review.undo"].firstMatch.click()
        _ = reviewWindow(heading, timeout: 60)
        XCTAssertFalse(text(of: summary).contains("removed"))
        app.typeKey(.return, modifierFlags: [])
        waitForAutomaticReview(6)
        let restoredTagCount = try callCount(name, kind: "tags")
        XCTAssertGreaterThan(restoredTagCount, firstTagCount, "a restored document needs its own answer")

        app.buttons["ap.review.redo"].firstMatch.click()
        _ = reviewWindow(heading, timeout: 60)
        XCTAssertTrue(text(of: summary).contains("1 removed"))
        app.typeKey(.return, modifierFlags: [])
        waitForAutomaticReview(5)
        XCTAssertEqual(try callCount(name, kind: "tags"), restoredTagCount, "the earlier grouping reuses its answers")
        app.buttons["ap.review.undo"].firstMatch.click()
        _ = reviewWindow(heading, timeout: 60)
        XCTAssertFalse(text(of: summary).contains("removed"))
        app.typeKey(.return, modifierFlags: [])
        waitForAutomaticReview(6)
        XCTAssertEqual(try callCount(name, kind: "tags"), restoredTagCount)
        complete.click()

        waitForDone(name)
        let filed = outputs(in: out)
        XCTAssertEqual(filed.count, 6)
        let restored = try XCTUnwrap(filed[1])
        XCTAssertTrue(restored.tags.contains("War Department"))
        XCTAssertEqual(try ocrCallCount(name), 6, "restoring a page keeps its original reading")
    }

    private func rotationUndoFromAutomaticReviewSurvivesResume() throws {
        let name = "automatic-rotation-undo"
        let settings = [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "localVision", "-reviewRotation", "allPages", "-reviewDocumentSegmentation", "YES"
        ]
        _ = try launch(name, settings)
        clickStart()

        let rotation = reviewWindow("Review Rotation", timeout: 120)
        let turned = rotation.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH '6 page' OR value BEGINSWITH '6 page'"
        )).firstMatch
        press(["]"], turned, reads: "1 rotated", "turn the first page")
        app.typeKey(.return, modifierFlags: [])
        let pageHeading = "Document Segmentation Review"
        _ = reviewWindow(pageHeading, timeout: 60)
        app.typeKey(.return, modifierFlags: [])

        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        app.buttons["ap.review.undo"].firstMatch.click()
        let pages = reviewWindow(pageHeading, timeout: 60)
        pages.buttons["ap.review.redo"].click()
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        app.buttons["ap.review.undo"].firstMatch.click()
        _ = reviewWindow(pageHeading, timeout: 60)

        let out = try launch(name, settings, preservePendingRun: true)
        let resume = app.descendants(matching: .any)["ap.ocr.resumeRun"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30))
        resume.click()
        _ = reviewWindow(pageHeading, timeout: 90)
        XCTAssertFalse(app.windows.containing(.staticText, identifier: "Review Rotation").firstMatch.exists)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        complete.click()

        waitForDone(name)
        let filed = outputs(in: out)
        XCTAssertEqual(filed.count, 6)
        XCTAssertTrue(try XCTUnwrap(filed[1]).imageShape.hasPrefix(originalPhotoShape()))
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    private func resumeFrozenAutomaticReview() throws {
        let name = "automatic-frozen-resume"
        let settings = [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewDocumentSegmentation", "YES"
        ]
        let out = try launch(name, settings + ["-APUITestInterruptReviewedWrite"], collectionID: true)
        clickStart()
        reviewWindow("Document Segmentation Review", timeout: 120).buttons["Confirm"].click()
        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        complete.click()
        let names = app.windows["Review Collection Names"]
        let organize = names.buttons["Confirm and Organize"]
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        let field = names.textFields.firstMatch
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("Frozen Review Papers")
        organize.click()

        let resume = app.descendants(matching: .any)["ap.ocr.resumeRun"]
        XCTAssertTrue(resume.waitForExistence(timeout: 60), "the test interrupts the first working PDF pass")
        XCTAssertTrue(filedPDFs(in: out).isEmpty, "the interrupted writing pass has yet to file")
        let tagCalls = try callCount(name, kind: "tags")

        _ = try launch(name, settings, collectionID: true, preservePendingRun: true)
        XCTAssertTrue(resume.waitForExistence(timeout: 60))
        resume.click()
        waitForDone(name)
        let filed = filedPDFs(in: out)
        XCTAssertEqual(filed.count, 6)
        XCTAssertTrue(filed.allSatisfy { $0.deletingLastPathComponent().lastPathComponent == "Frozen Review Papers" })
        XCTAssertEqual(try callCount(name, kind: "tags"), tagCalls, "Resume uses the frozen tag answers")
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    func testUndoAndRedoReviewDraft() throws {
        let out = try launch("review-undo", [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "localVision", "-reviewRotation", "allPages", "-reviewDocumentSegmentation", "YES"
        ])
        clickStart()
        let rotation = reviewWindow("Review Rotation", timeout: 120)
        let turned = rotation.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH '6 page' OR value BEGINSWITH '6 page'"
        )).firstMatch
        press(["]"], turned, reads: "1 rotated", "turn the first photo")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(text(of: turned), "6 pages")
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertEqual(text(of: turned), "6 pages, 1 rotated")
        app.typeKey(.downArrow, modifierFlags: [])  // leave rotation on photo 2
        app.typeKey(.return, modifierFlags: [])
        waitGone(rotation, "rotation is confirmed")

        let review = reviewWindow("Document Segmentation Review", timeout: 120)
        let undo = review.buttons["ap.review.undo"]
        let redo = review.buttons["ap.review.redo"]
        XCTAssertTrue(undo.isEnabled, "rotation is still undoable in segmentation")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(redo.isEnabled)
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertTrue(undo.isEnabled)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(redo.isEnabled)
        shot("review-undo-rotation-reversed")
        let summary = review.staticTexts.matching(NSPredicate(
            format: "label CONTAINS 'new document' OR value CONTAINS 'new document'"
        )).firstMatch
        press(["x"], summary, reads: "1 removed", "mark the first photo for removal")
        XCTAssertTrue(undo.isEnabled)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(text(of: summary), "6 new documents, 0 continuations")
        XCTAssertTrue(redo.isEnabled)
        press(["3"], summary, reads: "1 box", "make the restored photo a box")
        XCTAssertFalse(redo.isEnabled, "a new decision replaces the redo branch")
        app.typeKey(.downArrow, modifierFlags: [])
        press(["x"], summary, reads: "1 removed", "mark photo 2 for removal")
        app.typeKey(.return, modifierFlags: [])
        waitGone(review, "segmentation is confirmed")

        let labels = app.windows["Confirm Box & Folder Labels"]
        XCTAssertTrue(labels.waitForExistence(timeout: 60))
        app.typeKey("z", modifierFlags: .command)
        _ = reviewWindow("Document Segmentation Review", timeout: 60)
        XCTAssertFalse(text(of: summary).contains("removed"), "undo from labels restores the removed photo")
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertTrue(text(of: summary).contains("1 removed"))
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(text(of: summary).contains("1 box") && !text(of: summary).contains("removed"))
        shot("review-undo-after-labels")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(labels.waitForExistence(timeout: 60))
        let counts = labels.staticTexts.matching(NSPredicate(
            format: "label CONTAINS ', ' OR value CONTAINS ', '"
        )).matching(NSPredicate(format: "label CONTAINS ' box' OR value CONTAINS ' box'")).firstMatch
        XCTAssertEqual(text(of: counts), "1 box, 0 folders")
        XCTAssertTrue(labels.staticTexts["Low confidence"].exists)
        XCTAssertTrue(labels.staticTexts["High confidence"].exists)
        labels.radioButtons.matching(NSPredicate(format: "label == 'Folder' OR title == 'Folder'")).firstMatch.click()
        XCTAssertEqual(text(of: counts), "0 boxes, 1 folder")
        labels.buttons["Back to Segmentation"].click()
        _ = reviewWindow("Document Segmentation Review", timeout: 60)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(labels.waitForExistence(timeout: 60))
        XCTAssertEqual(text(of: counts), "0 boxes, 1 folder", "going back without changes keeps the label choice")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(text(of: counts), "1 box, 0 folders")
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertEqual(text(of: counts), "0 boxes, 1 folder")
        shot("review-undo-labels")
        labels.buttons["Confirm"].click()

        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 120))
        complete.click()
        waitForDone("review-undo")
        let files = outputs(in: out)
        XCTAssertEqual(files.count, 6, "undoing removal kept all six files")
        expectClassifications(files, [1: "Folder"], run: "review-undo")
        XCTAssertTrue(try XCTUnwrap(files[1]).imageShape.hasPrefix(originalPhotoShape()),
                      "undo from segmentation restored the first photo's original orientation")
        try checkRotationUndoSurvivesResume()
    }

    private func checkRotationUndoSurvivesResume() throws {
        let name = "review-undo-resume"
        let settings = [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "localVision", "-reviewRotation", "allPages", "-reviewDocumentSegmentation", "YES"
        ]
        _ = try launch(name, settings)
        clickStart()
        let rotation = reviewWindow("Review Rotation", timeout: 120)
        app.typeKey("]", modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        waitGone(rotation, "rotation is confirmed")

        let review = reviewWindow("Document Segmentation Review", timeout: 120)
        XCTAssertTrue(review.buttons["ap.review.undo"].isEnabled)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(review.buttons["ap.review.redo"].isEnabled)
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey("3", modifierFlags: [])
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey("4", modifierFlags: [])
        app.typeKey("x", modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        let labels = app.windows["Confirm Box & Folder Labels"]
        XCTAssertTrue(labels.waitForExistence(timeout: 60))
        app.typeKey("z", modifierFlags: .command)
        _ = reviewWindow("Document Segmentation Review", timeout: 60)
        app.typeKey("z", modifierFlags: [.command, .shift])
        let summary = review.staticTexts.matching(NSPredicate(
            format: "label CONTAINS 'new document' OR value CONTAINS 'new document'"
        )).firstMatch
        XCTAssertTrue(text(of: summary).contains("1 removed"), "redo the removal before accepting the review again")
        app.typeKey(.return, modifierFlags: [])
        waitGone(review, "the revised page review is confirmed before interruption")
        XCTAssertTrue(labels.waitForExistence(timeout: 60))
        XCTAssertEqual(try ocrCallCount(name), 6)

        let out = try launch(name, settings, preservePendingRun: true)
        let resume = app.descendants(matching: .any)["ap.ocr.resumeRun"]
        XCTAssertTrue(resume.waitForExistence(timeout: 20) && resume.isEnabled)
        resume.click()
        XCTAssertTrue(labels.waitForExistence(timeout: 120), "resume remembers the revised segmentation")
        XCTAssertFalse(rotation.exists, "resume skips rotation")
        XCTAssertFalse(review.exists, "resume keeps the accepted segmentation choices")
        labels.buttons["Back to Segmentation"].click()
        _ = reviewWindow("Document Segmentation Review", timeout: 60)
        XCTAssertTrue(text(of: summary).contains("1 removed"))
        press(["x"], summary, reads: "1 folder", "restore the removed page and its Folder classification on resume")
        XCTAssertFalse(text(of: summary).contains("removed"))
        shot("review-undo-resume-restored-page")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(labels.waitForExistence(timeout: 60))
        labels.buttons["Confirm"].click()

        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 120))
        complete.click()
        waitForDone(name)
        XCTAssertEqual(try ocrCallCount(name), 6, "resume keeps all six readings")
        let files = outputs(in: out)
        XCTAssertEqual(files.count, 6)
        expectClassifications(files, [1: "Folder", 2: "Box"], run: name)
        XCTAssertTrue(try XCTUnwrap(files[1]).imageShape.hasPrefix(originalPhotoShape()), "resume keeps the undone rotation")
    }

    private func originalPhotoShape() throws -> String {
        let photos = (ProcessInfo.processInfo.environment["W40D2_PHOTOS"] ?? "").split(separator: "|")
        let first = try XCTUnwrap(photos.first)
        let url = dir.appendingPathComponent("in").appendingPathComponent(String(first))
        let image = try XCTUnwrap(NSImage(contentsOf: url))
        return image.size.height > image.size.width ? "portrait" : "landscape"
    }

    /// W49.proc-s047-cover-select (owner call 33): the reader marks every photo an enclosure of the one before, so all
    /// six chain to photo 1 as their letter. Making photo 1 a Folder in review changes every later cover, so those
    /// proposals drop and photos 3-6 offer "Sent with:" (photo 2, right after the label, has nothing to be sent with).
    /// Naming photo 2 as photo 3's cover links their catalogue records (and supplies the cover's date when recorded);
    /// no other photo gets a cover.
    func testEnclosureCoverChosenInReview() throws {
        let out = try launch("s047", [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO",
            "-reviewDocumentSegmentation", "YES", "-outputImageFile", "NO"
        ], agentClass: "document_start] [enclosure")
        clickStart()
        let review = reviewWindow("Document Segmentation Review", timeout: 120)
        let pickers = review.descendants(matching: .any).matching(identifier: "enclosureCoverPicker")
        XCTAssertFalse(pickers.firstMatch.waitForExistence(timeout: 3), "no cover is offered while the reader's letter stands")
        shot("s047-review-opened")
        app.typeKey("4", modifierFlags: [])   // the keys act on photo 1 as the window opens: a Folder
        XCTAssertTrue(pickers.firstMatch.waitForExistence(timeout: 5), "the enclosures offer a cover once their letter changes")
        shrinkThumbnails(in: review)
        XCTAssertEqual(pickers.count, 4, "photos 3-6 each offer a cover")
        shot("s047-cover-offered")
        let names = (ProcessInfo.processInfo.environment["W40D2_PHOTOS"] ?? "").components(separatedBy: "|")
        guard names.count >= 6 else { dump(review, "W40D2_PHOTOS names \(names.count) photos, not six"); return }
        pickers.element(boundBy: 0).click()
        let option = app.menuItems[names[1]]
        XCTAssertTrue(option.waitForExistence(timeout: 5), "photo 2 is offered as photo 3's cover")
        XCTAssertFalse(app.menuItems[names[0]].exists, "the folder label is never offered")
        XCTAssertFalse(app.menuItems[names[3]].exists, "a photo after the enclosure is never offered")
        option.click()
        shot("s047-cover-chosen")
        app.typeKey(.return, modifierFlags: [])
        waitGone(review, "the page review has been confirmed")
        let boxConfirmation = app.windows["Confirm Box & Folder Labels"].buttons["Confirm"]
        if boxConfirmation.waitForExistence(timeout: 30) { boxConfirmation.click() }
        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        if complete.waitForExistence(timeout: 120) { complete.click() }
        waitForDone("s047")

        let files = outputs(in: out)
        report("s047", files)
        XCTAssertEqual(files.count, 6)
        func companionAndDocument(_ n: Int) throws -> ([String: Any], [String: Any]) {
            let pdf = try XCTUnwrap(files[n]?.pdf)
            let companion = try XCTUnwrap(catalogueRecord(for: pdf))
            let documents = try XCTUnwrap(companion["documents"] as? [[String: Any]])
            XCTAssertEqual(documents.count, 1)
            return (companion, try XCTUnwrap(documents.first))
        }
        let (cover, coverDocument) = try companionAndDocument(2)
        let (_, enclosure) = try companionAndDocument(3)
        let coverFileID = try XCTUnwrap(cover["fileID"] as? String)
        let coverDocumentID = try XCTUnwrap(coverDocument["id"] as? String)
        let reference = try XCTUnwrap(enclosure["enclosedWith"] as? [String: String])
        XCTAssertEqual(reference["ownerFileID"], coverFileID, "photo 3 points to photo 2's file")
        XCTAssertEqual(reference["documentID"], coverDocumentID, "photo 3 points to photo 2's document")
        for n in [1, 2, 4, 5, 6] {
            let (_, document) = try companionAndDocument(n)
            XCTAssertNil(document["enclosedWith"], "photo \(n) has no cover")
        }
        // The fixture does not attach a date override. The companion preserves the selected relation.
        let fields = try XCTUnwrap(enclosure["fields"] as? [String: Any])
        XCTAssertNil(fields["sentWith"], "choosing a cover does not invent a separate Sent With date")
        print("[w40d2] s047 photo 3's enclosure points to photo 2's file and document")
    }

    /// S-046: an unset preference opens the review. An explicit Off skips it and keeps the later confirmations.
    func testFreshProcessFilesDocumentReviewSetting() throws {
        for enabled in [true, false] {
            let name = enabled ? "s046-default-on" : "s046-off"
            let arguments = [
                "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
                "-rotationModeRaw", "off", "-reviewRotation", "NO"
            ]
            let defaults = enabled ? ["-APUITestUnsetDocumentReview"] : []
            let out = try launch(name, arguments + defaults, collectionID: true, classificationCycle: true)
            let (settings, _, toggle) = try documentReviewSetting()
            XCTAssertEqual(String(describing: toggle.value ?? ""), "1", "the document review defaults to on")
            if !enabled { setDocumentReview(toggle, enabled: false) }
            shot("\(name)-setting")
            settings.typeKey("w", modifierFlags: .command)
            clickStart()

            if enabled {
                let review = reviewWindow("Document Segmentation Review", timeout: 120)
                let counts = review.staticTexts.matching(NSPredicate(
                    format: "label CONTAINS '1 box' OR value CONTAINS '1 box'")).firstMatch
                XCTAssertTrue(text(of: counts).contains("1 folder"))
                shot("\(name)-whole-run")
                app.typeKey(.return, modifierFlags: [])
                waitGone(review, "Return confirms the whole-run review")
            }

            let boxConfirmation = app.windows["Confirm Box & Folder Labels"].buttons["Confirm"]
            XCTAssertTrue(boxConfirmation.waitForExistence(timeout: 120),
                          "a detected box and folder still go through label confirmation")
            shot("\(name)-box-folder")
            boxConfirmation.click()

            let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
            XCTAssertTrue(complete.waitForExistence(timeout: 120))
            shot("\(name)-final-review")
            complete.click()

            let organize = app.windows["Review Collection Names"].buttons["Confirm and Organize"]
            XCTAssertTrue(organize.waitForExistence(timeout: 60))
            shot("\(name)-collection-names")
            organize.click()

            let done = app.staticTexts.matching(NSPredicate(
                format: "label BEGINSWITH 'Done.' OR value BEGINSWITH 'Done.'")).firstMatch
            let review = app.windows.containing(.staticText, identifier: "Document Segmentation Review").firstMatch
            let deadline = Date().addingTimeInterval(60)
            while !done.exists && !review.exists && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            }
            XCTAssertFalse(review.exists, "a fresh run never opens a second document review after tagging")
            XCTAssertTrue(text(of: done).hasPrefix("Done. 6 succeeded, 0 failed."))
            XCTAssertEqual(filedPDFs(in: out).count, 6)
            print("[s046] \(name): whole-run review=\(enabled), box/folder confirmation, final tagging, collection names; \(text(of: done))")
            shot("\(name)-done")
            if !enabled {
                let (settings, _, toggle) = try documentReviewSetting()
                setDocumentReview(toggle, enabled: true)
                settings.typeKey("w", modifierFlags: .command)
            }
        }
    }

    private func searchablePDFUndoReopensPageReviewFromCollectionNames(windowSegmentation: Bool = false) throws {
        let name = windowSegmentation ? "searchable-window-undo" : "searchable-collection-page-undo"
        let pdf = scratchRoot.appendingPathComponent("Searchable page.pdf")
        let page = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        page.string = "Scratch searchable text for collection review."
        let original = page.dataWithPDF(inside: page.bounds)
        try original.write(to: pdf)
        XCTAssertTrue(PDFDocument(url: pdf)?.string?.contains(page.string) == true)
        let segmentation = windowSegmentation
            ? ["-segmentationApproach", "gemini", "-reviewAllProposedBoundaries", "YES", "-APUITestStandInSegmentation", "-APUITestStandInKey", "Gemini"]
            : ["-segmentationApproach", "manual"]
        let out = try launch(name, [
            "-taggingModeRaw", "automatic",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewDocumentSegmentation", "YES"
        ] + segmentation, collectionID: true, searchablePDF: pdf)
        clickStart()

        let heading = "Document Segmentation Review"
        let pages = reviewWindow(heading, timeout: 90)
        let summary = pages.staticTexts.matching(NSPredicate(
            format: "label CONTAINS 'new document' OR value CONTAINS 'new document'"
        )).firstMatch
        press(["3"], summary, reads: "1 box", "mark the searchable PDF as a box")
        app.typeKey(.return, modifierFlags: [])

        if !windowSegmentation {
            let labels = app.windows["Confirm Box & Folder Labels"]
            XCTAssertTrue(labels.waitForExistence(timeout: 60))
            labels.buttons["Confirm"].click()
        }
        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        complete.click()

        let names = app.windows["Review Collection Names"]
        let organize = names.buttons["Confirm and Organize"]
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        XCTAssertTrue(names.staticTexts["1 box"].exists)
        names.buttons["ap.review.undo"].click()

        _ = reviewWindow(heading, timeout: 60)
        XCTAssertTrue(summary.exists)
        XCTAssertFalse(text(of: summary).contains("1 box"), "the confirmed box classification was undone")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        complete.click()
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        XCTAssertTrue(names.staticTexts["No box labels were identified. Enter a name for this collection."].exists)
        organize.click()
        waitForDone(name)

        let filed = filedPDFs(in: out).filter { catalogueRecord(for: $0) != nil }
        XCTAssertEqual(filed.count, 1)
        let readingCopy = try XCTUnwrap(filed.first)
        let tags = catalogueTags(of: readingCopy)
        XCTAssertFalse(tags.contains("Box"))
        XCTAssertTrue(tags.contains("War Department"), "the restored document was tagged")
        XCTAssertTrue(PDFDocument(url: readingCopy)?.string?.contains(page.string) == true)
        XCTAssertEqual(try Data(contentsOf: pdf), original)
    }

    func testFreshSearchablePDFDocumentReviewSetting() throws {
        let pdf = scratchRoot.appendingPathComponent("Searchable page.pdf")
        let page = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        page.string = "Scratch searchable text for the document review test."
        try page.dataWithPDF(inside: page.bounds).write(to: pdf)
        XCTAssertTrue(PDFDocument(url: pdf)?.string?.contains(page.string) == true)

        for enabled in [true, false] {
            let name = enabled ? "s046-searchable-on" : "s046-searchable-off"
            let out = try launch(name, [
                "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
                "-rotationModeRaw", "off", "-reviewRotation", "NO", "-APUITestUnsetDocumentReview"
            ], searchablePDF: pdf)
            let (settings, _, toggle) = try documentReviewSetting()
            XCTAssertEqual(String(describing: toggle.value ?? ""), "1", "the switch is available even with Collection ID off")
            if !enabled { setDocumentReview(toggle, enabled: false) }
            settings.typeKey("w", modifierFlags: .command)
            clickStart()

            if enabled {
                let review = reviewWindow("Document Segmentation Review", timeout: 90)
                app.typeKey(.return, modifierFlags: [])
                waitGone(review, "the searchable input's page review has been confirmed")
            }
            let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
            XCTAssertTrue(complete.waitForExistence(timeout: 90), "the run reaches final tagging review")
            complete.click()

            waitForDone(name)
            let readingCopies = filedPDFs(in: out).filter {
                FileManager.default.fileExists(atPath: $0.appendingPathExtension("archivesuite.json").path)
            }
            XCTAssertEqual(readingCopies.count, 1, "the preservation copy is separate from the filed PDF")
            let readingCopy = try XCTUnwrap(readingCopies.first)
            let originalName = readingCopy.lastPathComponent
            let preservationRoot = readingCopy.deletingLastPathComponent().appendingPathComponent("Preservation")
            let candidate = FileManager.default.enumerator(at: preservationRoot, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.first { $0.lastPathComponent == originalName }
            let original = try XCTUnwrap(candidate, "the preserved PDF has the filed PDF's name in Finder")
            XCTAssertEqual(try Data(contentsOf: original), try Data(contentsOf: pdf))
            if !enabled {
                let (settings, _, toggle) = try documentReviewSetting()
                setDocumentReview(toggle, enabled: true)
                settings.typeKey("w", modifierFlags: .command)
            }
        }
    }

    /// S-050: quit with real OCR results saved, relaunch, click Resume Run, and record the gates that open.
    /// W40.fix-processor-resume-reviews (owner call 30): Resume shows every review that applies and skips only the
    /// whole-run page review the user turned off before Start; the documents are not reviewed a second time later.
    func testOrdinaryResumeReviewGates() throws {
        for enabled in [true, false] {
            let name = enabled ? "s050-review-on" : "s050-review-off"
            let arguments = [
                "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
                "-rotationModeRaw", "off", "-reviewRotation", "NO", "-preOCRedInput", "NO"
            ]
            _ = try launch(name, arguments, collectionID: true, classificationCycle: true)
            let (settings, _, toggle) = try documentReviewSetting()
            // Exercise an actual settings change, including explicitly turning the review off.
            setDocumentReview(toggle, enabled: !enabled)
            setDocumentReview(toggle, enabled: enabled)
            shot("\(name)-saved-setting")
            settings.typeKey("w", modifierFlags: .command)
            clickStart()

            let firstReview = app.windows.containing(.staticText, identifier: "Document Segmentation Review").firstMatch
            let boxSheet = app.windows["Confirm Box & Folder Labels"]
            let interruptionPoint = enabled ? firstReview : boxSheet
            XCTAssertTrue(interruptionPoint.waitForExistence(timeout: 120),
                          "the first applicable review opens after all pages are saved")
            shot("\(name)-before-interruption")
            XCTAssertEqual(try ocrCallCount(name), 6)

            // Terminate while the first review is still open, without answering it. The second launch
            // leaves the app's own recovery record in place and uses the regular Resume Run button.
            _ = try launch(name, arguments, collectionID: true, classificationCycle: true, preservePendingRun: true)
            let resume = app.descendants(matching: .any)["ap.ocr.resumeRun"]
            XCTAssertTrue(resume.waitForExistence(timeout: 20) && resume.isEnabled)
            let saved = app.staticTexts.matching(NSPredicate(
                format: "label CONTAINS 'results saved for 6/6 files' OR value CONTAINS 'results saved for 6/6 files'")).firstMatch
            XCTAssertTrue(saved.exists, "the interrupted-run box reports all six cached pages")
            // Change the live setting after interruption. The late collection review should follow the
            // original run's saved choice even when the setting now asks for the opposite.
            let (relaunchSettings, _, relaunchToggle) = try documentReviewSetting()
            setDocumentReview(relaunchToggle, enabled: !enabled)
            relaunchSettings.typeKey("w", modifierFlags: .command)
            shot("\(name)-interrupted")
            resume.click()

            let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
            let deadline = Date().addingTimeInterval(90)
            var sawPageReview = false
            var sawBoxReview = false
            while !complete.exists && Date() < deadline {
                if !sawPageReview && firstReview.exists {
                    sawPageReview = true
                    shot("\(name)-resumed-page-review")
                    app.typeKey(.return, modifierFlags: [])
                }
                if !sawBoxReview && boxSheet.exists {
                    sawBoxReview = true
                    shot("\(name)-resumed-label-review")
                    boxSheet.buttons["Confirm"].click()
                }
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            }
            XCTAssertTrue(complete.exists, "the resumed run reaches final tagging review")
            XCTAssertEqual(sawPageReview, enabled, "Resume shows the whole-run page review unless it was turned off")
            XCTAssertTrue(sawBoxReview, "Resume shows the box/folder confirmation")
            print("[s050] \(name): whole-run page review=\(sawPageReview), box/folder confirmation=\(sawBoxReview), final tagging review=\(complete.exists)")
            shot("\(name)-final-tagging-review")
            complete.click()

            let organize = app.windows["Review Collection Names"].buttons["Confirm and Organize"]
            XCTAssertTrue(organize.waitForExistence(timeout: 60))
            organize.click()

            let done = app.staticTexts.matching(NSPredicate(
                format: "label BEGINSWITH 'Done.' OR value BEGINSWITH 'Done.'")).firstMatch
            let completionDeadline = Date().addingTimeInterval(60)
            var sawCollectionReview = false
            while !done.exists && Date() < completionDeadline {
                if firstReview.exists {
                    if !sawCollectionReview { shot("\(name)-resumed-collection-review") }
                    sawCollectionReview = true
                    app.typeKey(.return, modifierFlags: [])
                }
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            }
            XCTAssertTrue(text(of: done).hasPrefix("Done. 6 succeeded, 0 failed."),
                          "the resumed run finishes all six files after its remaining reviews")
            XCTAssertFalse(sawCollectionReview, "as on a fresh run, the documents are not reviewed again after tagging")
            XCTAssertEqual(try ocrCallCount(name), 6, "Resume reuses the original six saved readings")
            print("[s050] \(name): per-collection page review=\(sawCollectionReview); \(text(of: done)); OCR calls=6")
        }
    }

    func testManualTaggingWindowScanAndKeyboardEditing() throws {
        let name = "manual-tagging-window"
        let fixture = try ReviewFixture(photos: 6, width: 800, height: 1200)
        defer { fixture.remove() }
        let out = try launch(name, [
            "-taggingModeRaw", "human", "-segmentationApproach", "gemini",
            "-reviewAllProposedBoundaries", "YES",
            "-rotationModeRaw", "off", "-reviewRotation", "NO",
            "-APUITestStandInKey", "Gemini", "-APUITestStandInSegmentation"
        ], collectionID: true, input: fixture.input)
        let main = app.windows.containing(.button, identifier: "ap.ocr.chooseOutputFolder").firstMatch
        XCTAssertTrue(main.exists)
        let mainFrame = main.frame
        clickStart()
        let skim = reviewWindow("Document Segmentation Review", timeout: 90)
        let summary = skim.staticTexts.matching(NSPredicate(
            format: "label CONTAINS 'folder' OR value CONTAINS 'folder'"
        )).firstMatch
        press(["4"], summary, reads: "1 folder", "make the first scan a folder label")
        skim.buttons["Confirm"].click()
        waitGone(skim, "the skim is confirmed before manual tagging")

        let review = app.windows["Manual Tagging Review"]
        XCTAssertTrue(review.waitForExistence(timeout: 60))
        XCTAssertEqual(review.sheets.count, 0)
        let frame = review.frame
        let titleBar = review.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0))
            .withOffset(CGVector(dx: 0, dy: 12))
        titleBar.click(forDuration: 0.1, thenDragTo: titleBar.withOffset(CGVector(dx: 48, dy: 22)))
        XCTAssertNotEqual(review.frame.origin, frame.origin)
        XCTAssertEqual(main.frame, mainFrame)

        let corner = review.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
            .withOffset(CGVector(dx: -3, dy: -3))
        corner.click(forDuration: 0.1, thenDragTo: corner.withOffset(CGVector(dx: -60, dy: -40)))
        XCTAssertLessThan(review.frame.width, frame.width)
        XCTAssertEqual(main.frame, mainFrame)

        let scan = review.descendants(matching: .any)["ap.manual.scan"].firstMatch
        let date = review.textFields["ap.date.own"]
        let form = review.scrollViews.containing(.textField, identifier: "ap.date.own").firstMatch
        XCTAssertTrue(scan.exists)
        XCTAssertTrue(form.exists)
        func expectZoom(_ percent: String) {
            let fit = review.buttons["ap.manual.zoom.fit"]
            let change = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label ENDSWITH %@", percent), object: fit)
            XCTAssertEqual(XCTWaiter.wait(for: [change], timeout: 5), .completed, fit.debugDescription)
        }
        let scanWidth = scan.frame.width
        let formWidth = form.frame.width
        let splitFrame = review.frame
        let divider = review.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
            dx: (scan.frame.maxX + form.frame.minX) / 2 - splitFrame.minX,
            dy: scan.frame.midY - splitFrame.minY))
        divider.click(forDuration: 0.1, thenDragTo: divider.withOffset(CGVector(dx: -65, dy: 0)))
        XCTAssertLessThan(scan.frame.width, scanWidth)
        XCTAssertGreaterThan(form.frame.width, formWidth)
        XCTAssertEqual(review.frame, splitFrame)

        let role = review.staticTexts["ap.manual.scan.role"]
        XCTAssertEqual(text(of: role), "Active document")
        review.buttons["ap.manual.scan.page.0"].click()
        XCTAssertEqual(text(of: role), "Context — previous box/folder (not tagged)")
        XCTAssertTrue(review.staticTexts["Tags for the active document"].exists)
        shot(name + "-context")
        review.buttons["ap.manual.scan.page.1"].click()
        XCTAssertEqual(text(of: role), "Active document")
        expectZoom("100%")
        review.typeKey("=", modifierFlags: .command)
        expectZoom("130%")
        review.buttons["ap.manual.zoom.in"].click()
        let beforePan = scan.screenshot().pngRepresentation
        let grab = scan.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        grab.click(forDuration: 0.1, thenDragTo: grab.withOffset(CGVector(dx: 0, dy: -85)))
        XCTAssertNotEqual(scan.screenshot().pngRepresentation, beforePan, "the scan pixels move when dragged")
        review.typeKey("-", modifierFlags: .command)
        expectZoom("130%")
        review.typeKey("0", modifierFlags: .command)
        expectZoom("100%")

        date.click()
        date.typeText("2/04/58")
        let warning = review.descendants(matching: .any)["ap.date.own.yearOnly"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        XCTAssertTrue(text(of: warning).contains("Year only"))
        date.typeKey("a", modifierFlags: .command)
        date.typeText("1-30-1958")
        XCTAssertTrue(text(of: review.staticTexts["ap.date.own.reads"]).contains("30"))

        let subject = review.textFields["ap.manual.subjects"]
        XCTAssertTrue(subject.isHittable)
        subject.click()
        subject.typeKey(.rightArrow, modifierFlags: .command)
        subject.typeText("Housing")
        subject.typeKey(.return, modifierFlags: [])
        subject.typeText("Commuting")
        subject.typeKey(.tab, modifierFlags: [])
        XCTAssertTrue(review.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Segment 1 of' OR value BEGINSWITH 'Segment 1 of'")).firstMatch.exists,
                      "Return commits a token without advancing the card")

        // From the end, move left twice and right once, then delete the token left of the insertion point.
        subject.click()
        subject.typeKey(.rightArrow, modifierFlags: .command)
        subject.typeKey(.leftArrow, modifierFlags: [])
        subject.typeKey(.leftArrow, modifierFlags: [])
        subject.typeKey(.rightArrow, modifierFlags: [])
        subject.typeKey(.delete, modifierFlags: [])
        shot(name + "-active")
        review.buttons["Next"].click()
        XCTAssertTrue(review.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Segment 2 of' OR value BEGINSWITH 'Segment 2 of'"))
            .firstMatch.waitForExistence(timeout: 5))
        expectZoom("100%")
        subject.click()
        subject.typeKey(.rightArrow, modifierFlags: .command)
        subject.typeText("Hou")
        // The vocabulary learned Housing when Return committed it on the preceding card.
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        subject.typeKey(.tab, modifierFlags: [])
        for _ in 0..<5 where review.buttons["Next"].exists { review.buttons["Next"].click() }
        review.buttons["Finish"].click()
        let organize = app.windows["Review Collection Names"].buttons["Confirm and Organize"]
        XCTAssertTrue(organize.waitForExistence(timeout: 45))
        organize.click()
        waitForDone(name)

        let tags = filedPDFs(in: out).map { catalogueTags(of: $0) }
        let dated = try XCTUnwrap(tags.first { $0.contains("1958-01-30") }, "\(tags)")
        XCTAssertTrue(dated.contains("Commuting"), "\(dated)")
        XCTAssertFalse(dated.contains("Housing"), "\(dated)")
        XCTAssertTrue(tags.contains { $0.contains("Housing") }, "\(tags)")
        let folder = try XCTUnwrap(tags.first { $0.contains("Folder") }, "\(tags)")
        XCTAssertFalse(folder.contains("Commuting"))
    }

    func testManualTaggingUndoAcrossCards() throws {
        let name = "manual-tagging-undo"
        let out = try launch(name, [
            "-taggingModeRaw", "human", "-segmentationApproach", "gemini",
            "-reviewAllProposedBoundaries", "YES",
            "-rotationModeRaw", "off", "-reviewRotation", "NO",
            "-APUITestStandInKey", "Gemini", "-APUITestStandInSegmentation"
        ])
        clickStart()
        let skim = reviewWindow("Document Segmentation Review", timeout: 90)
        skim.typeKey(.return, modifierFlags: [])

        let sheet = app.windows["Manual Tagging Review"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 60))
        let date = sheet.textFields["ap.date.own"]
        let next = sheet.buttons["Next"]
        XCTAssertTrue(next.exists)
        shot("\(name)-first-card")
        revealManualDate(date, in: sheet)
        date.click()
        date.typeText("1968")
        XCTAssertTrue(sheet.staticTexts["ap.date.own.reads"].waitForExistence(timeout: 5))
        next.click()
        func waitForCard(_ number: Int) {
            let title = "Segment \(number) of"
            let heading = sheet.staticTexts.matching(
                NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@", title, title)
            ).firstMatch
            if !heading.waitForExistence(timeout: 5) { dump(sheet, "manual tagging did not reach card \(number)") }
        }
        waitForCard(2)

        sheet.buttons["ap.review.undo"].click()
        waitForCard(1)
        XCTAssertFalse(sheet.staticTexts["ap.date.own.reads"].exists)
        sheet.buttons["ap.review.redo"].click()
        XCTAssertTrue(sheet.staticTexts["ap.date.own.reads"].waitForExistence(timeout: 5))
        XCTAssertTrue(text(of: sheet.staticTexts["ap.date.own.reads"]).contains("1968"))
        shot(name)

        for card in 2...6 {
            XCTAssertTrue(next.exists)
            next.click()
            waitForCard(card)
        }
        sheet.buttons["Finish"].click()
        waitForDone(name)
        let files = outputs(in: out)
        XCTAssertEqual(files.count, 6)
        XCTAssertEqual(files.values.filter { $0.tags.contains("1968") }.count, 1)
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    func testHistoricalDatesFileAsEntered() throws {
        let name = "historical-date-filing"
        let out = try launch(name, [
            "-taggingModeRaw", "human", "-segmentationApproach", "gemini",
            "-reviewAllProposedBoundaries", "YES",
            "-rotationModeRaw", "off", "-reviewRotation", "NO",
            "-APUITestStandInKey", "Gemini", "-APUITestStandInSegmentation"
        ])
        clickStart()
        reviewWindow("Document Segmentation Review", timeout: 90).buttons["Confirm"].click()

        let sheet = app.windows["Manual Tagging Review"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 60))
        let date = sheet.textFields["ap.date.own"]
        let preview = sheet.staticTexts["ap.date.own.reads"]
        let next = sheet.buttons["Next"]
        let dates = [("44 BC", "44 BCE", "-43"), ("14 CE", "14 CE", "14"),
                     ("1958-03..1958-06", "Mar 1958 – Jun 1958", "1958-03..1958-06")]

        for card in 1...6 {
            let heading = "Segment \(card) of"
            XCTAssertTrue(sheet.staticTexts.matching(NSPredicate(
                format: "label BEGINSWITH %@ OR value BEGINSWITH %@", heading, heading
            )).firstMatch.waitForExistence(timeout: 5))
            if card <= dates.count {
                revealManualDate(date, in: sheet)
                date.click()
                if card == dates.count {
                    date.typeText("1958-06..1958-03")
                    XCTAssertTrue(sheet.descendants(matching: .any)["ap.date.own.unreadable"].waitForExistence(timeout: 5))
                    XCTAssertFalse(next.isEnabled)
                    date.typeKey("a", modifierFlags: .command)
                }
                date.typeText(dates[card - 1].0)
                XCTAssertTrue(preview.waitForExistence(timeout: 5))
                XCTAssertTrue(text(of: preview).contains(dates[card - 1].1))
                XCTAssertFalse(sheet.textFields["ap.date.sentWith"].exists)
                if card == dates.count { shot(name) }
            }
            if card < 6 { next.click() }
        }
        sheet.buttons["Finish"].click()
        waitForDone(name)

        let files = outputs(in: out)
        XCTAssertEqual(files.count, 6)
        for (index, expected) in dates.enumerated() {
            let pdf = try XCTUnwrap(files[index + 1]?.pdf)
            let record = try XCTUnwrap(catalogueRecord(for: pdf))
            let document = try XCTUnwrap((record["documents"] as? [[String: Any]])?.first)
            let fields = try XCTUnwrap(document["fields"] as? [String: Any])
            let dateField = try XCTUnwrap(fields["documentDate"] as? [String: Any])
            let value = try XCTUnwrap(dateField["value"] as? [String: Any])
            XCTAssertEqual(value["date"] as? String, expected.2)
            XCTAssertEqual(value["uncertain"] as? Bool, false)
            XCTAssertEqual(dateField["origin"] as? String, "user")
        }
    }

    func testManualReviewUndoThroughFiling() throws {
        try collectionNamesUndoRestoresSavedSegment()
        try collectionNamesUndoReopensManualTaggingCard()
    }

    private func collectionNamesUndoReopensManualTaggingCard() throws {
        let name = "manual-collection-undo"
        let out = try launch(name, [
            "-taggingModeRaw", "human", "-segmentationApproach", "gemini",
            "-reviewAllProposedBoundaries", "YES",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-outputImageFile", "NO",
            "-APUITestStandInKey", "Gemini", "-APUITestStandInSegmentation"
        ], collectionID: true)
        clickStart()
        reviewWindow("Document Segmentation Review", timeout: 90).buttons["Confirm"].click()
        let manual = app.windows["Manual Tagging Review"]
        let date = manual.textFields["ap.date.own"]
        let shownDate = manual.staticTexts["ap.date.own.reads"]
        let next = manual.buttons["Next"]
        func waitForCard(_ number: Int) {
            let title = "Segment \(number) of"
            let heading = manual.staticTexts.matching(
                NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@", title, title)
            ).firstMatch
            XCTAssertTrue(heading.waitForExistence(timeout: 5))
        }
        XCTAssertTrue(next.waitForExistence(timeout: 60))
        next.click()
        waitForCard(2)
        shot("\(name)-second-card")
        revealManualDate(date, in: manual)
        date.click()
        date.typeText("1968")
        XCTAssertTrue(shownDate.waitForExistence(timeout: 5))
        shot("\(name)-date-entered")
        for card in 3...6 {
            next.click()
            waitForCard(card)
        }
        manual.buttons["Finish"].click()

        let names = app.windows["Review Collection Names"]
        let organize = names.buttons["Confirm and Organize"]
        let field = names.textFields.firstMatch
        let undo = names.buttons["ap.review.undo"]
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("Manual Papers")
        field.typeKey(.return, modifierFlags: [])
        XCTAssertEqual(field.value as? String, "Manual Papers")
        undo.click()
        XCTAssertEqual(field.value as? String, "Uncategorized")
        undo.click()

        XCTAssertTrue(manual.waitForExistence(timeout: 30))
        waitForCard(2)
        XCTAssertFalse(shownDate.exists, "The earlier card shows its undone date")
        let redo = manual.buttons["ap.review.redo"]
        redo.click()
        XCTAssertTrue(shownDate.waitForExistence(timeout: 5))
        XCTAssertTrue(text(of: shownDate).contains("1968"))
        redo.click()
        XCTAssertTrue(organize.waitForExistence(timeout: 30))
        XCTAssertEqual(field.value as? String, "Manual Papers")
        organize.click()
        waitForDone(name)

        let filed = filedPDFs(in: out)
        XCTAssertEqual(filed.count, 6)
        XCTAssertTrue(filed.allSatisfy { $0.deletingLastPathComponent().lastPathComponent == "Manual Papers" })
        XCTAssertEqual(filed.filter { catalogueTags(of: $0).contains("1968") }.count, 1)
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    func testRotationAndTaggingReviewUndo() throws {
        try windowLabelUndoReturnsToRotationBeforeResumingLabels()
        try windowRotationUndoReopensPreviewAndSurvivesResumeWithoutSkim()
        try windowRotationRedoPreservesManualTaggingCard()
        try automaticUndoReopensRotationAndLabelsWithoutWholeRunSkim()
    }

    private func windowLabelUndoReturnsToRotationBeforeResumingLabels() throws {
        let name = "window-label-rotation-resume"
        let settings = [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "gemini",
            "-rotationModeRaw", "localVision", "-reviewRotation", "allPages", "-reviewAllProposedBoundaries", "NO",
            "-APUITestStandInSegmentation", "-APUITestStandInKey", "Gemini"
        ]
        let out = try launch(name, settings, classificationCycle: true)
        clickStart()

        let rotation = reviewWindow("Review Rotation", timeout: 120)
        let turned = rotation.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH '6 page' OR value BEGINSWITH '6 page'"
        )).firstMatch
        press(["]"], turned, reads: "1 rotated", "turn the first photo")
        rotation.buttons["Confirm"].click()
        let labels = app.windows["Confirm Box & Folder Labels"]
        XCTAssertTrue(labels.staticTexts["1 box, 1 folder"].waitForExistence(timeout: 60))
        labels.buttons["ap.review.undo"].click()
        _ = reviewWindow("Review Rotation", timeout: 30)
        XCTAssertEqual(text(of: turned), "6 pages")
        rotation.buttons["ap.review.redo"].click()
        XCTAssertEqual(text(of: turned), "6 pages, 1 rotated")
        rotation.buttons["ap.review.undo"].click()
        XCTAssertEqual(text(of: turned), "6 pages")

        _ = try launch(name, settings, classificationCycle: true, preservePendingRun: true)
        let resume = app.descendants(matching: .any)["ap.ocr.resumeRun"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30))
        resume.click()
        _ = reviewWindow("Review Rotation", timeout: 90)
        XCTAssertEqual(text(of: turned), "6 pages")
        rotation.buttons["Confirm"].click()
        XCTAssertTrue(labels.staticTexts["1 box, 1 folder"].waitForExistence(timeout: 30))
        labels.buttons["Confirm"].click()
        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        complete.click()
        waitForDone(name)
        let filed = outputs(in: out)
        XCTAssertEqual(filed.count, 6)
        XCTAssertTrue(try XCTUnwrap(filed[1]).imageShape.hasPrefix(originalPhotoShape()))
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    private func windowRotationUndoReopensPreviewAndSurvivesResumeWithoutSkim() throws {
        let name = "window-rotation-undo"
        let settings = [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "gemini",
            "-rotationModeRaw", "localVision", "-reviewRotation", "allPages", "-reviewAllProposedBoundaries", "NO",
            "-APUITestStandInFlaggedWindow", "-APUITestStandInKey", "Gemini"
        ]
        let out = try launch(name, settings)
        clickStart()

        let rotation = reviewWindow("Review Rotation", timeout: 120)
        let turned = rotation.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH '6 page' OR value BEGINSWITH '6 page'"
        )).firstMatch
        press(["]"], turned, reads: "1 rotated", "turn the first photo")
        rotation.buttons["Confirm"].click()

        let flags = reviewWindow("Check Flagged Boundaries", timeout: 90)
        let allFit = flags.buttons["flaggedReview.zoom.all.fit"]
        flags.buttons["flaggedReview.zoom.all.in"].click()
        XCTAssertTrue(allFit.label.contains("130%"))
        let photoZooms = flags.buttons.matching(NSPredicate(format: "identifier MATCHES %@", #"flaggedReview\.zoom\.\d+\.fit"#))
            .allElementsBoundByIndex.filter(\.isHittable)
        XCTAssertGreaterThanOrEqual(photoZooms.count, 2)
        let photoFit = try XCTUnwrap(photoZooms.first)
        let photoZoomIn = flags.buttons[String(photoFit.identifier.dropLast(".fit".count)) + ".in"]
        photoZoomIn.click()
        XCTAssertTrue(photoFit.label.contains("169%"))
        XCTAssertTrue(photoZooms[1].label.contains("130%"))
        shot("round6-flagged-boundary-zoom")
        allFit.click()
        XCTAssertTrue(photoFit.label.contains("100%"))
        flags.buttons["flaggedReview.split"].click()
        flags.buttons["flaggedReview.done"].click()
        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        app.buttons["ap.review.undo"].firstMatch.click()

        let reopened = reviewWindow("Check Flagged Boundaries", timeout: 30)
        XCTAssertEqual(text(of: reopened.staticTexts["flaggedReview.answered"]), "0 of 1 answered")
        reopened.buttons["ap.review.undo"].click()
        let rotationReplay = reviewWindow("Review Rotation", timeout: 30)
        XCTAssertEqual(text(of: turned), "6 pages")
        rotationReplay.buttons["ap.review.redo"].click()
        XCTAssertEqual(text(of: turned), "6 pages, 1 rotated")
        rotationReplay.buttons["ap.review.undo"].click()
        XCTAssertEqual(text(of: turned), "6 pages")
        XCTAssertTrue(filedPDFs(in: out).isEmpty)

        _ = try launch(name, settings, preservePendingRun: true)
        let resume = app.descendants(matching: .any)["ap.ocr.resumeRun"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30))
        resume.click()
        let resumedRotation = reviewWindow("Review Rotation", timeout: 90)
        XCTAssertEqual(text(of: turned), "6 pages", "Resume restores the selected angle and review")
        resumedRotation.buttons["Confirm"].click()
        let resumedFlags = reviewWindow("Check Flagged Boundaries", timeout: 60)
        resumedFlags.buttons["flaggedReview.split"].click()
        resumedFlags.buttons["flaggedReview.done"].click()
        XCTAssertTrue(complete.waitForExistence(timeout: 90), "the disabled skim stays closed")
        complete.click()
        waitForDone(name)

        let filed = outputs(in: out)
        XCTAssertEqual(filed.count, 6)
        XCTAssertTrue(try XCTUnwrap(filed[1]).imageShape.hasPrefix(originalPhotoShape()))
        expectClassifications(filed, [4: "Document Start"], run: name)
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    private func windowRotationRedoPreservesManualTaggingCard() throws {
        let name = "window-manual-rotation"
        let out = try launch(name, [
            "-taggingModeRaw", "human", "-segmentationApproach", "gemini",
            "-rotationModeRaw", "localVision", "-reviewRotation", "allPages", "-reviewAllProposedBoundaries", "NO",
            "-APUITestStandInSegmentation", "-APUITestStandInKey", "Gemini"
        ])
        clickStart()

        let rotation = reviewWindow("Review Rotation", timeout: 120)
        let turned = rotation.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH '6 page' OR value BEGINSWITH '6 page'"
        )).firstMatch
        press(["]"], turned, reads: "1 rotated", "turn the first photo")
        rotation.buttons["Confirm"].click()

        let manual = app.windows["Manual Tagging Review"]
        let date = manual.textFields["ap.date.own"]
        let shownDate = manual.staticTexts["ap.date.own.reads"]
        let next = manual.buttons["Next"]
        let undo = manual.buttons["ap.review.undo"]
        XCTAssertTrue(date.waitForExistence(timeout: 60))
        revealManualDate(date, in: manual)
        date.click()
        date.typeText("1968")
        XCTAssertTrue(shownDate.waitForExistence(timeout: 5))
        next.click()
        undo.click()
        XCTAssertFalse(shownDate.exists)
        undo.click()

        let reopened = reviewWindow("Review Rotation", timeout: 30)
        XCTAssertEqual(text(of: turned), "6 pages")
        reopened.buttons["Confirm"].click()
        let redo = manual.buttons["ap.review.redo"]
        XCTAssertTrue(redo.waitForExistence(timeout: 60))
        redo.click()
        _ = reviewWindow("Review Rotation", timeout: 30)
        XCTAssertEqual(text(of: turned), "6 pages, 1 rotated")
        reopened.buttons["Confirm"].click()
        XCTAssertTrue(redo.waitForExistence(timeout: 60))
        redo.click()
        XCTAssertTrue(shownDate.waitForExistence(timeout: 5))
        XCTAssertTrue(text(of: shownDate).contains("1968"))
        for card in 2...6 {
            next.click()
            let title = "Segment \(card) of"
            XCTAssertTrue(manual.staticTexts.matching(NSPredicate(
                format: "label BEGINSWITH %@ OR value BEGINSWITH %@", title, title
            )).firstMatch.waitForExistence(timeout: 5))
        }
        manual.buttons["Finish"].click()
        waitForDone(name)

        let filed = outputs(in: out)
        XCTAssertEqual(filed.count, 6)
        let first = try XCTUnwrap(filed[1])
        XCTAssertTrue(first.tags.contains("1968"))
        let rotatedShape = try originalPhotoShape() == "portrait" ? "landscape" : "portrait"
        XCTAssertTrue(first.imageShape.hasPrefix(rotatedShape))
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    private func automaticUndoReopensRotationAndLabelsWithoutWholeRunSkim() throws {
        let name = "automatic-no-skim-undo"
        let runs = [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "localVision", "-reviewRotation", "allPages"
        ]
        _ = try launch(name, runs + ["-reviewDocumentSegmentation", "NO"],
                       collectionID: true, classificationCycle: true)
        clickStart()

        let skim = app.windows.containing(.staticText, identifier: "Document Segmentation Review").firstMatch
        let rotation = reviewWindow("Review Rotation", timeout: 120)
        let turned = rotation.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH '6 page' OR value BEGINSWITH '6 page'"
        )).firstMatch
        press(["]"], turned, reads: "1 rotated", "turn the first photo")
        rotation.buttons["Confirm"].click()

        let labels = app.windows["Confirm Box & Folder Labels"]
        let original = labels.staticTexts["1 box, 1 folder"]
        XCTAssertTrue(original.waitForExistence(timeout: 60))
        XCTAssertFalse(skim.exists)
        XCTAssertFalse(labels.buttons["Back to Segmentation"].exists)
        labels.radioButtons.matching(NSPredicate(
            format: "label CONTAINS 'Not a label' OR title CONTAINS 'Not a label'"
        )).firstMatch.click()
        labels.buttons["Confirm"].click()

        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        complete.click()
        let names = app.windows["Review Collection Names"]
        let organize = names.buttons["Confirm and Organize"]
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        names.buttons["ap.review.undo"].click()
        XCTAssertTrue(original.waitForExistence(timeout: 30), "the initial label change can still be undone")
        labels.buttons["ap.review.undo"].click()
        _ = reviewWindow("Review Rotation", timeout: 30)
        XCTAssertEqual(text(of: turned), "6 pages")
        XCTAssertFalse(skim.exists)

        // Resume uses the interrupted run's saved review choice even if the current setting has changed.
        let out = try launch(name, runs + ["-reviewDocumentSegmentation", "YES"],
                             collectionID: true, classificationCycle: true, preservePendingRun: true)
        let resume = app.descendants(matching: .any)["ap.ocr.resumeRun"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30))
        resume.click()
        _ = reviewWindow("Review Rotation", timeout: 90)
        XCTAssertEqual(text(of: turned), "6 pages")
        rotation.buttons["Confirm"].click()
        XCTAssertTrue(original.waitForExistence(timeout: 30))
        XCTAssertFalse(skim.exists)
        labels.buttons["Confirm"].click()
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        complete.click()
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        organize.click()
        waitForDone(name)
        XCTAssertEqual(filedPDFs(in: out).count, 6)
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    func testManualWindowReviewReplaysDatesAfterEarlierChoices() throws {
        try windowAutoDateOnlyRefreshesChangedInputs()
        try windowRedoRestoresTheSameManualCardAfterAGroupingChange()
        try windowAutoDateReopensAnUnfinishedReviewOnResume()
    }

    private func windowAutoDateOnlyRefreshesChangedInputs() throws {
        let name = "window-auto-date-rotation"
        let out = try launch(name, [
            "-taggingModeRaw", "autoDate", "-segmentationApproach", "gemini",
            "-rotationModeRaw", "localVision", "-reviewRotation", "allPages", "-reviewAllProposedBoundaries", "NO",
            "-APUITestStandInSegmentation", "-APUITestStandInKey", "Gemini"
        ], datedOCR: true)
        clickStart()

        let rotation = reviewWindow("Review Rotation", timeout: 120)
        let rotationSummary = rotation.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH '6 page' OR value BEGINSWITH '6 page'"
        )).firstMatch
        press(["]"], rotationSummary, reads: "1 rotated", "turn the first photo")
        rotation.buttons["Confirm"].click()

        let manual = app.windows["Manual Tagging Review"]
        let date = manual.staticTexts["ap.date.own.reads"]
        let next = manual.buttons["Next"]
        func waitForDate(on card: Int = 1) {
            XCTAssertTrue(manual.staticTexts["Segment \(card) of 6"].waitForExistence(timeout: 30))
            XCTAssertTrue(date.waitForExistence(timeout: 60))
            XCTAssertTrue(text(of: date).contains("1978"))
        }

        waitForDate()
        for card in 2...6 {
            next.click()
            waitForDate(on: card)
        }
        XCTAssertEqual(try callCount(name, kind: "date"), 6)
        for card in (1...5).reversed() {
            manual.buttons["Back"].click()
            waitForDate(on: card)
        }

        manual.buttons["ap.review.undo"].click()
        _ = reviewWindow("Review Rotation", timeout: 30)
        XCTAssertEqual(text(of: rotationSummary), "6 pages")
        rotation.buttons["Confirm"].click()
        waitForDate()
        XCTAssertEqual(try callCount(name, kind: "date"), 7, "only the changed reading has a new dating input")

        manual.buttons["ap.review.redo"].click()
        _ = reviewWindow("Review Rotation", timeout: 30)
        XCTAssertEqual(text(of: rotationSummary), "6 pages, 1 rotated")
        rotation.buttons["Confirm"].click()
        waitForDate()
        for card in 2...6 {
            next.click()
            waitForDate(on: card)
        }
        manual.buttons["Finish"].click()
        waitForDone(name)
        XCTAssertEqual(try callCount(name, kind: "date"), 7, "redo reuses the reading previously made at this angle")
        XCTAssertEqual(try ocrCallCount(name), 6)
        let first = try XCTUnwrap(outputs(in: out)[1])
        XCTAssertTrue(first.tags.contains("1978-03") || first.tags.contains("1978-03-12"),
                      "the filed date keeps its March 1978 precision: \(first.tags)")
        let record = try XCTUnwrap(catalogueRecord(for: first.pdf))
        let document = try XCTUnwrap((record["documents"] as? [[String: Any]])?.first)
        let fields = try XCTUnwrap(document["fields"] as? [String: Any])
        let dateField = try XCTUnwrap(fields["documentDate"] as? [String: Any])
        let evidence = try XCTUnwrap(dateField["evidence"] as? [[String: Any]])
        XCTAssertTrue(evidence.contains { ($0["quote"] as? String)?.contains("1978") == true },
                      "returning to a previously read angle restores the filed model evidence")
        let rotatedShape = try originalPhotoShape() == "portrait" ? "landscape" : "portrait"
        XCTAssertTrue(first.imageShape.hasPrefix(rotatedShape))
    }

    private func windowAutoDateReopensAnUnfinishedReviewOnResume() throws {
        let name = "window-auto-date-unfinished"
        let settings = [
            "-taggingModeRaw", "autoDate", "-segmentationApproach", "gemini",
            "-rotationModeRaw", "localVision", "-reviewRotation", "allPages", "-reviewAllProposedBoundaries", "NO",
            "-APUITestStandInSegmentation", "-APUITestStandInKey", "Gemini"
        ]
        let out = try launch(name, settings, collectionID: true, datedOCR: true)
        clickStart()
        let rotation = reviewWindow("Review Rotation", timeout: 120)
        let turned = rotation.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH '6 page' OR value BEGINSWITH '6 page'"
        )).firstMatch
        press(["]"], turned, reads: "1 rotated", "turn the first photo")
        rotation.buttons["Confirm"].click()

        let manual = app.windows["Manual Tagging Review"]
        let date = manual.staticTexts["ap.date.own.reads"]
        func readAllCards() {
            for card in 1...6 {
                XCTAssertTrue(manual.staticTexts["Segment \(card) of 6"].waitForExistence(timeout: 60))
                XCTAssertTrue(date.waitForExistence(timeout: 30))
                if card < 6 { manual.buttons["Next"].click() }
            }
        }
        readAllCards()
        manual.buttons["Finish"].click()
        let names = app.windows["Review Collection Names"]
        let organize = names.buttons["Confirm and Organize"]
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        names.buttons["ap.review.undo"].click()
        _ = reviewWindow("Review Rotation", timeout: 30)
        XCTAssertEqual(text(of: turned), "6 pages")
        rotation.buttons["Confirm"].click()
        readAllCards()
        manual.buttons["Back"].click()
        XCTAssertTrue(manual.staticTexts["Segment 5 of 6"].waitForExistence(timeout: 20))
        XCTAssertTrue(filedPDFs(in: out).isEmpty)

        _ = try launch(name, settings, collectionID: true, preservePendingRun: true, datedOCR: true)
        let resume = app.descendants(matching: .any)["ap.ocr.resumeRun"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30))
        resume.click()
        readAllCards()
        XCTAssertFalse(organize.exists)
        manual.buttons["Finish"].click()
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        organize.click()
        waitForDone(name)
        XCTAssertEqual(filedPDFs(in: out).count, 6)
        XCTAssertEqual(try callCount(name, kind: "date"), 7)
        XCTAssertEqual(try ocrCallCount(name), 6)
    }


    private func windowRedoRestoresTheSameManualCardAfterAGroupingChange() throws {
        let name = "window-manual-split-redo"
        let out = try launch(name, [
            "-taggingModeRaw", "human", "-segmentationApproach", "gemini",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewAllProposedBoundaries", "YES",
            "-APUITestStandInSegmentation", "-APUITestStandInKey", "Gemini"
        ])
        clickStart()
        let heading = "Document Segmentation Review"
        let skim = reviewWindow(heading, timeout: 120)
        let summary = skim.staticTexts.matching(NSPredicate(
            format: "label CONTAINS 'new documents' OR value CONTAINS 'new documents'"
        )).firstMatch
        press([.downArrow, "2"], summary, reads: "5 new documents", "join the first and second photos")
        skim.buttons["Confirm"].click()

        let manual = app.windows["Manual Tagging Review"]
        let date = manual.textFields["ap.date.own"]
        let shownDate = manual.staticTexts["ap.date.own.reads"]
        let undo = manual.buttons["ap.review.undo"]
        let redo = manual.buttons["ap.review.redo"]
        XCTAssertTrue(date.waitForExistence(timeout: 60))
        revealManualDate(date, in: manual)
        date.click()
        date.typeText("1968")
        XCTAssertTrue(shownDate.waitForExistence(timeout: 5))
        let next = manual.buttons["Next"]
        next.click()
        undo.click()
        XCTAssertFalse(shownDate.exists)
        undo.click()
        _ = reviewWindow(heading, timeout: 30)
        XCTAssertTrue(text(of: summary).contains("6 new documents"))
        skim.buttons["Confirm"].click()
        XCTAssertTrue(redo.waitForExistence(timeout: 60))
        redo.click()
        _ = reviewWindow(heading, timeout: 30)
        XCTAssertTrue(text(of: summary).contains("5 new documents"))
        skim.buttons["Confirm"].click()
        XCTAssertTrue(redo.waitForExistence(timeout: 60))
        redo.click()
        XCTAssertTrue(shownDate.waitForExistence(timeout: 5))
        XCTAssertTrue(text(of: shownDate).contains("1968"))
        for card in 2...5 {
            next.click()
            XCTAssertTrue(manual.staticTexts["Segment \(card) of 5"].waitForExistence(timeout: 5))
        }
        manual.buttons["Finish"].click()
        waitForDone(name)
        let filed = outputs(in: out)
        XCTAssertEqual(filed.count, 6)
        let first = try XCTUnwrap(filed[1])
        let continuation = try XCTUnwrap(filed[2])
        XCTAssertTrue(first.tags.contains("1968"))
        let documentIDs = try [first.pdf, continuation.pdf].map { pdf in
            let record = try XCTUnwrap(catalogueRecord(for: pdf))
            let documents = try XCTUnwrap(record["documents"] as? [[String: Any]])
            return try XCTUnwrap(documents.first?["id"] as? String)
        }
        XCTAssertEqual(documentIDs[0], documentIDs[1], "both photos belong to the redone grouping")
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    func testEarlierWindowAndCombinedReviewUndo() throws {
        try windowSkimUndoReopensInitialLabelsOnResume()
        try segmentAndTagRotationUndoSurvivesResume()
    }

    private func windowSkimUndoReopensInitialLabelsOnResume() throws {
        let name = "window-label-undo"
        let settings = [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "gemini",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewAllProposedBoundaries", "YES",
            "-APUITestStandInKey", "Gemini", "-APUITestStandInSegmentation"
        ]
        _ = try launch(name, settings, classificationCycle: true)
        clickStart()
        let labels = app.windows["Confirm Box & Folder Labels"]
        let originalLabels = labels.staticTexts["1 box, 1 folder"]
        let labelConfirm = labels.buttons["Confirm"]
        XCTAssertTrue(originalLabels.waitForExistence(timeout: 60))
        labels.radioButtons.matching(NSPredicate(
            format: "label CONTAINS 'Not a label' OR title CONTAINS 'Not a label'"
        )).firstMatch.click()
        labelConfirm.click()

        let heading = "Document Segmentation Review"
        let skim = reviewWindow(heading, timeout: 90)
        let expected = NSPredicate(format: "label BEGINSWITH '5 new documents' OR value BEGINSWITH '5 new documents'")
        XCTAssertTrue(skim.staticTexts.matching(expected).firstMatch.waitForExistence(timeout: 5))
        skim.buttons["ap.review.undo"].click()
        XCTAssertTrue(originalLabels.waitForExistence(timeout: 30))
        labels.buttons["ap.review.redo"].click()
        labelConfirm.click()
        let redone = reviewWindow(heading, timeout: 30)
        XCTAssertTrue(redone.staticTexts.matching(expected).firstMatch.waitForExistence(timeout: 5))
        redone.buttons["ap.review.undo"].click()
        XCTAssertTrue(originalLabels.waitForExistence(timeout: 30))

        let out = try launch(name, settings, classificationCycle: true, preservePendingRun: true)
        let resume = app.descendants(matching: .any)["ap.ocr.resumeRun"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30))
        resume.click()
        XCTAssertTrue(originalLabels.waitForExistence(timeout: 90))
        labelConfirm.click()
        reviewWindow(heading, timeout: 30).buttons["Confirm"].click()
        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        complete.click()
        waitForDone(name)
        let files = outputs(in: out)
        XCTAssertEqual(files.count, 6)
        XCTAssertEqual(files.values.filter { $0.classification == "Box" }.count, 1)
        XCTAssertEqual(files.values.filter { $0.classification == "Folder" }.count, 1)
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    private func segmentAndTagRotationUndoSurvivesResume() throws {
        let name = "segment-tag-rotation-undo"
        let settings = [
            "-taggingModeRaw", "human", "-segmentationApproach", "manual",
            "-rotationModeRaw", "localVision", "-reviewRotation", "allPages"
        ]
        let out = try launch(name, settings)
        clickStart()
        let rotation = reviewWindow("Review Rotation", timeout: 120)
        let turned = rotation.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH '6 page' OR value BEGINSWITH '6 page'"
        )).firstMatch
        press(["]"], turned, reads: "1 rotated", "turn the first photo")
        rotation.buttons["Confirm"].click()

        let filmstrip = reviewWindow("Segment & Tag", timeout: 90)
        let undo = filmstrip.buttons["ap.review.undo"]
        let redo = filmstrip.buttons["ap.review.redo"]
        XCTAssertTrue(undo.isEnabled, "the earlier turn remains undoable from the filmstrip")
        undo.click()
        XCTAssertTrue(redo.isEnabled)
        redo.click()
        XCTAssertTrue(undo.isEnabled)
        undo.click()
        XCTAssertTrue(redo.isEnabled)
        XCTAssertTrue(filedPDFs(in: out).isEmpty)

        _ = try launch(name, settings, preservePendingRun: true)
        let resume = app.descendants(matching: .any)["ap.ocr.resumeRun"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30))
        resume.click()
        let resumed = reviewWindow("Segment & Tag", timeout: 90)
        XCTAssertFalse(rotation.exists, "Resume takes the saved orientation into the filmstrip")
        resumed.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4)).click()
        for _ in 0..<5 { app.typeKey(.rightArrow, modifierFlags: []) }
        app.typeKey(.return, modifierFlags: [])
        fillCard(in: resumed, date: "1968", subject: "Scratch Archive", quality: nil, name: name)
        resumed.buttons["Finish ▸"].click()
        waitForDone(name)

        let filed = outputs(in: out)
        XCTAssertEqual(filed.count, 6)
        let first = try XCTUnwrap(filed[1])
        XCTAssertTrue(first.imageShape.hasPrefix(try originalPhotoShape()))
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    func testWindowReviewsRemainReversibleDuringTagging() throws {
        try windowSkimUndoReturnsToFlaggedBoundary()
        try windowFlagUndoWithoutSkim()
        try manualTaggingUndoRestoresWindowSkimRemovalOnResume()
    }

    private func windowFlagUndoWithoutSkim() throws {
        let name = "window-flag-undo-no-skim"
        let out = try launch(name, [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "gemini",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewAllProposedBoundaries", "NO",
            "-APUITestStandInFlaggedWindow", "-APUITestStandInKey", "Gemini"
        ])
        clickStart()

        let flagged = reviewWindow("Check Flagged Boundaries", timeout: 90)
        flagged.buttons["flaggedReview.split"].click()
        flagged.buttons["flaggedReview.done"].click()
        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 60))
        app.buttons["ap.review.undo"].firstMatch.click()
        let reopened = reviewWindow("Check Flagged Boundaries", timeout: 30)
        XCTAssertEqual(text(of: reopened.staticTexts["flaggedReview.answered"]), "0 of 1 answered")
        reopened.buttons["ap.review.redo"].click()
        reopened.buttons["flaggedReview.done"].click()
        XCTAssertTrue(complete.waitForExistence(timeout: 60), "the disabled skim stays closed")
        complete.click()
        waitForDone(name)
        let files = outputs(in: out)
        XCTAssertEqual(files.count, 6)
        expectClassifications(files, [4: "Document Start"], run: name)
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    private func manualTaggingUndoRestoresWindowSkimRemovalOnResume() throws {
        let name = "window-manual-resume"
        let settings = [
            "-taggingModeRaw", "human", "-segmentationApproach", "gemini",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewAllProposedBoundaries", "YES",
            "-APUITestStandInKey", "Gemini", "-APUITestStandInSegmentation"
        ]
        _ = try launch(name, settings)
        clickStart()
        let heading = "Document Segmentation Review"
        let skim = reviewWindow(heading, timeout: 90)
        let summary = skim.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH '5 new documents' OR value BEGINSWITH '5 new documents'"
        )).firstMatch
        skim.typeKey("x", modifierFlags: [])
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        skim.buttons["Confirm"].click()
        let manual = app.windows["Manual Tagging Review"]
        let undo = manual.buttons["ap.review.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 60))
        XCTAssertTrue(undo.isEnabled)
        undo.click()
        let reopened = reviewWindow(heading, timeout: 30)
        XCTAssertTrue(reopened.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH '6 new documents' OR value BEGINSWITH '6 new documents'"
        )).firstMatch.waitForExistence(timeout: 5))

        let out = try launch(name, settings, preservePendingRun: true)
        let resume = app.descendants(matching: .any)["ap.ocr.resumeRun"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30))
        resume.click()
        let resumed = reviewWindow(heading, timeout: 90)
        XCTAssertTrue(resumed.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH '6 new documents' OR value BEGINSWITH '6 new documents'"
        )).firstMatch.waitForExistence(timeout: 5))
        resumed.buttons["Confirm"].click()
        let next = manual.buttons["Next"]
        for card in 2...6 {
            XCTAssertTrue(next.waitForExistence(timeout: 30))
            next.click()
            let title = "Segment \(card) of"
            XCTAssertTrue(manual.staticTexts.matching(NSPredicate(
                format: "label BEGINSWITH %@ OR value BEGINSWITH %@", title, title
            )).firstMatch.waitForExistence(timeout: 5))
        }
        manual.buttons["Finish"].click()
        waitForDone(name)
        XCTAssertEqual(outputs(in: out).count, 6)
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    /// A retired preference takes the same filing path as No tagging, even on inputs with Finder tags.
    func testCollectionMarkersWithSourceTags() throws {
        let input = dir.appendingPathComponent("tagged-in")
        let photos = try FileManager.default.contentsOfDirectory(at: input, includingPropertiesForKeys: nil)
            .filter { ["jpg", "jpeg", "png", "tiff", "tif", "heic"].contains($0.pathExtension.lowercased()) }
        XCTAssertEqual(photos.count, 6)
        let sourceTags = ["1978", "Scratch Subject"]
        for photo in photos {
            XCTAssertEqual(finderTags(of: photo).sorted(), sourceTags)
        }

        for mode in ["none", "copySource"] {
            // Manual segmentation, as in every other journey here: the default window route needs a Gemini
            // key the guest lacks, and since W49.proc-fix-s032 Start refuses it before any read (W40.h2).
            let out = try launch("s034-\(mode)", [
                "-taggingModeRaw", mode, "-segmentationApproach", "manual",
                "-rotationModeRaw", "off", "-reviewRotation", "NO",
                "-reviewDocumentSegmentation", "NO", "-outputImageFile", "NO"
            ], collectionID: true, classificationCycle: true, input: input)
            clickStart()
            confirmLabelReviews()
            let organize = app.windows["Review Collection Names"].buttons["Confirm and Organize"]
            XCTAssertTrue(organize.waitForExistence(timeout: 90))
            organize.click()
            waitForDone("s034-\(mode)")

            let pdfs = filedPDFs(in: out)
            XCTAssertEqual(pdfs.count, 6)
            for pdf in pdfs {
                XCTAssertTrue(finderTags(of: pdf).isEmpty, "filed PDFs must not carry Finder tags: \(pdf.lastPathComponent)")
            }
            let tags = pdfs.map { catalogueTags(of: $0).sorted() }
            print("[s034] \(mode): \(tags)")
            XCTAssertEqual(tags.filter { $0 == ["Box"] }.count, 1)
            XCTAssertEqual(tags.filter { $0 == ["Folder"] }.count, 1)
            XCTAssertEqual(tags.filter(\.isEmpty).count, 4)
            for photo in photos {
                XCTAssertEqual(finderTags(of: photo).sorted(), sourceTags)
            }
        }
    }

    /// Exercise the same review that exposed S-036, including clicking while the field is active.
    func testCollectionNameConfirmedByClick() throws {
        try checkCollectionNameConfirmation(submitWithReturn: false)
        try checkCollectionNameConfirmation(submitWithReturn: true)
    }

    private func checkCollectionNameConfirmation(submitWithReturn: Bool) throws {
        let run = submitWithReturn ? "s036-return" : "s036-click"
        let out = try launch(run, [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO",
            "-reviewDocumentSegmentation", "YES", "-outputImageFile", "NO"
        ], collectionID: true, classificationCycle: true)
        clickStart()
        confirmLabelReviews()
        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        complete.click()

        let organize = app.windows["Review Collection Names"].buttons["Confirm and Organize"]
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        XCTAssertEqual(app.windows["Review Collection Names"].textFields.count, 1, "one box name to edit")
        let field = app.windows["Review Collection Names"].textFields.firstMatch
        func type(_ name: String) {
            field.click()
            field.typeKey("a", modifierFlags: .command)
            field.typeKey(.delete, modifierFlags: [])
            if !name.isEmpty { field.typeText(name) }
        }

        for invalidName in ["a/b", "", "..", "."] {
            type(invalidName)
            if submitWithReturn { field.typeKey(.return, modifierFlags: []) }
            XCTAssertFalse(organize.isEnabled, "the sheet cannot organize with an invalid name (\(invalidName))")
            XCTAssertTrue(app.windows["Review Collection Names"].staticTexts["ap.collectionName.invalid"].exists)
            if !invalidName.isEmpty { XCTAssertEqual(field.value as? String, invalidName) }
        }
        shot("\(run)-invalid")

        let previousName = field.value as? String
        type(" Scratch RG Papers ")
        if submitWithReturn {
            field.typeKey(.return, modifierFlags: [])
            XCTAssertEqual(field.value as? String, "Scratch RG Papers")
            app.windows["Review Collection Names"].buttons["ap.review.undo"].click()
            XCTAssertEqual(field.value as? String, previousName)
            XCTAssertFalse(organize.isEnabled, "undo brings back the earlier name and its validation")
            app.windows["Review Collection Names"].buttons["ap.review.redo"].click()
            XCTAssertEqual(field.value as? String, "Scratch RG Papers")
        }
        XCTAssertTrue(organize.isEnabled)
        organize.click()
        waitForDone(run)
        shot("\(run)-done")

        let filed = filedPDFs(in: out)
        XCTAssertEqual(filed.map { relativePath($0, under: out) }, (1...6).map {
            "Scratch RG Papers/" + String(format: "%06d", $0) + " Scratch RG Papers.pdf"
        })
        XCTAssertTrue(filed.allSatisfy {
            FileManager.default.fileExists(atPath: $0.appendingPathExtension("archivesuite.json").path)
        })
        let parent = try FileManager.default.contentsOfDirectory(at: scratchRoot, includingPropertiesForKeys: nil)
        XCTAssertFalse(parent.contains { $0.pathExtension == "pdf" })
    }

    func testCollectionReviewUndoRestoresAConfirmedRemoval() throws {
        let name = "collection-page-undo"
        let settings = ["-taggingModeRaw", "none", "-segmentationApproach", "manual",
                        "-rotationModeRaw", "off", "-reviewRotation", "NO", "-outputImageFile", "NO"]
        _ = try launch(name, settings, collectionID: true)
        clickStart()

        let heading = "Document Segmentation Review"
        let pages = reviewWindow(heading, timeout: 120)
        let countPattern = "[0-9]+ documents?.*"
        let summary = pages.staticTexts.matching(NSPredicate(
            format: "label MATCHES %@ OR value MATCHES %@", countPattern, countPattern
        )).firstMatch
        app.typeKey(.downArrow, modifierFlags: [])
        press(["4"], summary, reads: "1 folder", "mark photo 2 as a folder")
        app.typeKey(.upArrow, modifierFlags: [])
        press(["3"], summary, reads: "1 box", "mark photo 1 as a box")
        press(["x"], summary, reads: "1 removed", "remove the only box")
        app.typeKey(.return, modifierFlags: [])

        let labels = app.windows["Confirm Box & Folder Labels"]
        XCTAssertTrue(labels.waitForExistence(timeout: 60))
        labels.buttons["Confirm"].click()
        let names = app.windows["Review Collection Names"]
        let organize = names.buttons["Confirm and Organize"]
        let noBoxes = names.staticTexts["No box labels were identified. Enter a name for this collection."]
        let undo = names.buttons["ap.review.undo"]
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        XCTAssertTrue(noBoxes.exists, "the removed box cannot propose a collection")

        let field = names.textFields.firstMatch
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeKey(.delete, modifierFlags: [])
        field.typeText("Without Box")
        field.typeKey(.return, modifierFlags: [])
        undo.click()
        XCTAssertEqual(field.value as? String, "Uncategorized")
        undo.click()

        _ = reviewWindow(heading, timeout: 60)
        XCTAssertTrue(text(of: summary).contains("1 box"))
        XCTAssertFalse(text(of: summary).contains("removed"))
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertTrue(text(of: summary).contains("1 removed"))
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        XCTAssertEqual(field.value as? String, "Without Box", "redo restores the name for the matching proposal")

        undo.click()
        undo.click()
        _ = reviewWindow(heading, timeout: 60)
        XCTAssertTrue(text(of: summary).contains("1 box"))
        let out = try launch(name, settings, collectionID: true, preservePendingRun: true)
        let resume = app.descendants(matching: .any)["ap.ocr.resumeRun"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30))
        resume.click()
        _ = reviewWindow(heading, timeout: 90)
        XCTAssertTrue(text(of: summary).contains("1 box"), "Resume reopens the revised page review")
        XCTAssertFalse(text(of: summary).contains("removed"))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(labels.waitForExistence(timeout: 60))
        labels.buttons["Confirm"].click()
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        XCTAssertFalse(noBoxes.exists)
        XCTAssertNotEqual(field.value as? String, "Without Box")
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeKey(.delete, modifierFlags: [])
        field.typeText("Restored Box Collection")
        organize.click()
        waitForDone(name)
        XCTAssertEqual(try ocrCallCount(name), 6, "rewind and Resume reuse the original OCR readings")
        let filed = outputs(in: out, organized: true)
        XCTAssertEqual(filed.count, 6)
        expectClassifications(filed, [1: "Box", 2: "Folder"], run: name)
        XCTAssertTrue(filed.values.allSatisfy {
            $0.pdf.deletingLastPathComponent().lastPathComponent == "Restored Box Collection"
        })
    }

    /// Relaunch with a completed paid batch on disk and press the actual Resume Batch button.
    /// W40.fix-processor-resume-reviews (owner call 30): the journal kept the whole-run review on, so Resume Batch
    /// shows the reviews a fresh run shows, in the same order. The saved draft can be
    /// revised from the labels sheet even when all six PDFs already exist.

    private func confirmLabelReviews() {
        let review = reviewWindow("Document Segmentation Review", timeout: 90)
        let counts = review.staticTexts.matching(NSPredicate(
            format: "label CONTAINS '1 box' OR value CONTAINS '1 box'")).firstMatch
        XCTAssertTrue(text(of: counts).contains("1 folder"))
        app.typeKey(.return, modifierFlags: [])
        waitGone(review, "the page review has been confirmed")

        let boxConfirmation = app.windows["Confirm Box & Folder Labels"].buttons["Confirm"]
        XCTAssertTrue(boxConfirmation.waitForExistence(timeout: 60))
        boxConfirmation.click()
    }

    /// Relaunch with a completed paid batch on disk and press the actual Resume Batch button.
    /// W40.fix-processor-resume-reviews (owner call 30): the journal kept the whole-run review on, so Resume Batch
    /// shows the reviews a fresh run shows, in the same order. The saved draft can be
    /// revised from the labels sheet even when all six PDFs already exist.
    func testPaidBatchResumeReviewGates() throws {
        let args = [
            "-APUITestPaidBatch", "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-outputImageFile", "NO"
        ]
        let out = try launch("s035-paid", args + ["-APUITestSeedPaidBatch"], collectionID: true)
        let legacy = try Dictionary(uniqueKeysWithValues: filedPDFs(in: out).map { ($0, try Data(contentsOf: $0)) })
        XCTAssertEqual(legacy.count, 6)
        let resume = app.buttons["Resume Batch"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30), "the scratch journal was persisted")
        _ = try launch("s035-paid", args, collectionID: true, preservePendingRun: true)
        XCTAssertTrue(resume.waitForExistence(timeout: 30) && resume.isEnabled)
        let pending = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS '6 files via Gemini' OR value CONTAINS '6 files via Gemini'")).firstMatch
        XCTAssertTrue(pending.exists, "the real pending-batch banner recognizes the saved journal")
        XCTAssertFalse(text(of: pending).contains("Gemini Gemini"))
        XCTAssertFalse(app.staticTexts["ap.ocr.pendingBatchKeyNotice"].exists,
                       "a ready batch does not tell the operator to enter a key")
        shot("s035-paid-resume")
        resume.click()

        let page = app.windows.containing(.staticText, identifier: "Document Segmentation Review").firstMatch
        let boxes = app.windows["Confirm Box & Folder Labels"]
        _ = reviewWindow("Document Segmentation Review", timeout: 90)
        let summary = page.staticTexts.matching(NSPredicate(
            format: "label CONTAINS 'new document' OR value CONTAINS 'new document'"
        )).firstMatch
        press([.downArrow, .downArrow, "x"], summary, reads: "1 removed", "remove one document photo in the paid draft")
        app.typeKey(.return, modifierFlags: [])
        waitGone(page, "page review confirms the removal")
        XCTAssertTrue(boxes.waitForExistence(timeout: 60))
        boxes.buttons["ap.review.undo"].click()
        _ = reviewWindow("Document Segmentation Review", timeout: 60)
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        let restoredSummary = text(of: summary)
        XCTAssertFalse(restoredSummary.contains("removed"))
        shot("s035-paid-removal-undone")

        // Resume reopens the page draft and retains the restored photo after undo.
        _ = try launch("s035-paid", args, collectionID: true, preservePendingRun: true)
        XCTAssertTrue(resume.waitForExistence(timeout: 30) && resume.isEnabled)
        resume.click()

        let tags = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        let names = app.windows["Review Collection Names"].buttons["Confirm and Organize"]
        let done = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH 'Done.' OR value BEGINSWITH 'Done.'")).firstMatch
        let deadline = Date().addingTimeInterval(140)
        var reviews = ["whole-run pages"]
        while !done.exists && Date() < deadline {
            if page.exists {
                reviews.append("restored page draft")
                XCTAssertTrue(summary.waitForExistence(timeout: 5))
                XCTAssertEqual(text(of: summary), restoredSummary, "Resume keeps the restored photo")
                shot("s035-paid-restored-page-draft")
                app.typeKey(.return, modifierFlags: [])
                waitGone(page, "page review confirms")
            } else if names.exists {
                reviews.append("collection names")
                shot("s035-paid-collection-names")
                names.click()
                waitGone(names, "collection names confirm")
            } else if boxes.exists {
                reviews.append("box and folder labels")
                boxes.buttons["Confirm"].click()
                waitGone(boxes, "box and folder review confirms")
            } else if tags.exists {
                reviews.append("final tagging")
                tags.click()
                waitGone(tags, "final tagging review completes")
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        print("[s035] paid Resume: \(reviews); \(text(of: done))")
        if !done.exists { dump(app, "paid Resume did not finish") }
        XCTAssertTrue(text(of: done).hasPrefix("Done. 6 succeeded, 0 failed."))
        XCTAssertEqual(reviews, ["whole-run pages", "restored page draft", "box and folder labels", "final tagging", "collection names"])
        shot("s035-paid-done")
        for (pdf, original) in legacy {
            XCTAssertEqual(try Data(contentsOf: pdf), original)
        }
        let pdfs = filedPDFs(in: out).filter {
            FileManager.default.fileExists(atPath: $0.appendingPathExtension("archivesuite.json").path)
        }
        XCTAssertEqual(pdfs.count, 6)
        XCTAssertTrue(pdfs.allSatisfy { $0.deletingLastPathComponent().lastPathComponent == "Scratch Papers" })
        XCTAssertTrue(pdfs.allSatisfy { finderTags(of: $0).isEmpty }, "filed PDFs must not carry Finder tags")
        XCTAssertTrue(pdfs.allSatisfy { catalogueTags(of: $0).contains("Unread") })
        let documents = try pdfs.map { pdf in
            let record = try XCTUnwrap(catalogueRecord(for: pdf))
            return try XCTUnwrap((record["documents"] as? [[String: Any]])?.first)
        }
        let documentIDs = try documents.map { try XCTUnwrap($0["id"] as? String) }
        let taggedDocuments = Set(pdfs.indices.compactMap { index in
            catalogueTags(of: pdfs[index]).contains("Resume Scratch Subject") ? documentIDs[index] : nil
        })
        // The continuation points to the owner's fields, which are stored once in the document's first PDF.
        XCTAssertEqual(documentIDs[2], documentIDs[3])
        XCTAssertEqual(documentIDs.map(taggedDocuments.contains), [false, false, true, true, true, true])
    }

    func testPreparedWindowReviewUndoThroughFiling() throws {
        try paidBatchUndoRestoresPreparedPageAcrossResume(windowSegmentation: true)
        try searchablePDFUndoReopensPageReviewFromCollectionNames(windowSegmentation: true)
    }

    func testPreparedInputsReviewUndoThroughFiling() throws {
        try paidBatchUndoRestoresPreparedPageAcrossResume()
        try searchablePDFUndoReopensPageReviewFromCollectionNames()
    }

    private func paidBatchUndoRestoresPreparedPageAcrossResume(windowSegmentation: Bool = false) throws {
        let name = "s035-paid"
        let segmentation = windowSegmentation
            ? ["-segmentationApproach", "gemini", "-reviewAllProposedBoundaries", "YES", "-APUITestStandInSegmentation", "-APUITestPaidWindow"]
            : ["-segmentationApproach", "manual"]
        let args = [
            "-APUITestPaidBatch", "-taggingModeRaw", "automatic",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-outputImageFile", "NO"
        ] + segmentation
        let out = try launch(name, args + ["-APUITestSeedPaidBatch"], collectionID: true)
        let prior = try Dictionary(uniqueKeysWithValues: filedPDFs(in: out).map { ($0, try Data(contentsOf: $0)) })
        XCTAssertEqual(prior.count, 6)
        let resume = app.buttons["Resume Batch"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30) && resume.isEnabled)
        resume.click()

        let labels = app.windows["Confirm Box & Folder Labels"]
        if windowSegmentation {
            XCTAssertTrue(labels.waitForExistence(timeout: 90))
            labels.buttons["Confirm"].click()
        }
        let heading = "Document Segmentation Review"
        let pages = reviewWindow(heading, timeout: 120)
        let summary = pages.staticTexts.matching(NSPredicate(
            format: "label CONTAINS 'new document' OR value CONTAINS 'new document'"
        )).firstMatch
        press(["x"], summary, reads: "1 removed", "temporarily remove the box from the consumed batch")
        app.typeKey(.return, modifierFlags: [])
        if !windowSegmentation {
            XCTAssertTrue(labels.waitForExistence(timeout: 60))
            labels.buttons["Confirm"].click()
        }

        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        app.buttons["ap.review.undo"].firstMatch.click()
        _ = reviewWindow(heading, timeout: 60)
        XCTAssertTrue(text(of: summary).contains("1 box"))
        XCTAssertFalse(text(of: summary).contains("removed"))

        _ = try launch(name, args, collectionID: true, preservePendingRun: true)
        XCTAssertTrue(resume.waitForExistence(timeout: 30) && resume.isEnabled)
        resume.click()
        if windowSegmentation {
            reviewWindow(heading, timeout: 90).buttons["Confirm"].click()
        } else {
            confirmLabelReviews()
        }
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        complete.click()
        let organize = app.windows["Review Collection Names"].buttons["Confirm and Organize"]
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        organize.click()
        waitForDone(name)

        for (pdf, original) in prior { XCTAssertEqual(try Data(contentsOf: pdf), original) }
        let filed = filedPDFs(in: out).filter {
            FileManager.default.fileExists(atPath: $0.appendingPathExtension("archivesuite.json").path)
        }
        XCTAssertEqual(filed.count, 6)
        XCTAssertEqual(filed.filter { catalogueTags(of: $0).contains("Box") }.count, 1)
    }

    func testOlderPaidBatchAsksBeforeUsingTheBilledOpenAIAPI() throws {
        let args = [
            "-APUITestPaidBatch", "-APUITestPaidChatGPTWindow", "-APUITestStandInKey", "OpenAI",
            "-segmentationChatGPTRoute", "apiKey", "-taggingModeRaw", "automatic",
            "-rotationModeRaw", "off", "-reviewRotation", "NO"
        ]
        _ = try launch("s035-paid", args + ["-APUITestSeedPaidBatch"], preservePendingRun: true)
        let resume = app.buttons["Resume Batch"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30) && resume.isEnabled)
        resume.click()
        let labels = app.windows["Confirm Box & Folder Labels"]
        XCTAssertTrue(labels.waitForExistence(timeout: 60))
        labels.buttons["Confirm"].click()

        let bill = app.buttons["Use billed OpenAI API"]
        XCTAssertTrue(bill.waitForExistence(timeout: 60))
        XCTAssertTrue(app.buttons["Check the rest myself"].exists)
        shot("s069-confirm-billed-api")
        app.buttons["Stop and resume later"].click()
        XCTAssertTrue(resume.waitForExistence(timeout: 30) && resume.isEnabled)
    }

    /// S-186 (W50.rc2-proc-s186-verify): the three modal reviews a run waits on (Confirm Box & Folder Labels, Review
    /// Collection Names with a name that disables Confirm, Manual Tagging) can each stop the run from the review itself.
    /// The stop leaves the app open with nothing filed and Resume Run on screen, and the resumed run completes through
    /// its reviews on the six readings already saved.
    func testStopFromEachReviewSheet() throws {
        var unreachable: [String] = []
        let automatic = [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewDocumentSegmentation", "NO"
        ]
        let labels = app.windows["Confirm Box & Folder Labels"]
        let names = app.windows["Review Collection Names"]
        let manual = app.windows["Manual Tagging Review"]
        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch

        var name = "s186-labels"
        var out = try launch(name, automatic, collectionID: true, classificationCycle: true)
        clickStart()
        XCTAssertTrue(labels.waitForExistence(timeout: 120))
        if try stopRun(from: labels, name, out: out) { try finishAfterResume(name, out: out) } else {
            unreachable.append("Confirm Box & Folder Labels")
        }

        name = "s186-collection"
        out = try launch(name, automatic, collectionID: true, classificationCycle: true)
        clickStart()
        XCTAssertTrue(labels.waitForExistence(timeout: 120))
        labels.buttons["Confirm"].click()
        XCTAssertTrue(complete.waitForExistence(timeout: 120))
        complete.click()
        XCTAssertTrue(names.waitForExistence(timeout: 60))
        let field = names.textFields.firstMatch
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeKey(.delete, modifierFlags: [])
        let organize = names.buttons["Confirm and Organize"]
        XCTAssertFalse(organize.isEnabled, "an empty collection name disables Confirm")
        if try stopRun(from: names, name, out: out) { try finishAfterResume(name, out: out) } else {
            unreachable.append("Review Collection Names")
        }

        name = "s186-manual"
        out = try launch(name, [
            "-taggingModeRaw", "human", "-segmentationApproach", "gemini",
            "-reviewAllProposedBoundaries", "YES",
            "-rotationModeRaw", "off", "-reviewRotation", "NO",
            "-APUITestStandInKey", "Gemini", "-APUITestStandInSegmentation"
        ])
        clickStart()
        reviewWindow("Document Segmentation Review", timeout: 90).typeKey(.return, modifierFlags: [])
        XCTAssertTrue(manual.waitForExistence(timeout: 60))
        if try stopRun(from: manual, name, out: out) { try finishAfterResume(name, out: out) } else {
            unreachable.append("Manual Tagging")
        }

        XCTAssertEqual(unreachable, [], "S-186: Stop cannot be reached from these reviews")
    }

    /// Tries ⌘. (Processing ▸ Stop Processing) first, as a user would, then the review's own Stop button. Returns
    /// whether the review closed; when it did, the run stopped with the app open, nothing filed and Resume Run shown.
    private func stopRun(from sheet: XCUIElement, _ name: String, out: URL) throws -> Bool {
        let confirmStop = app.buttons["Stop Run"]
        func closed(_ how: String) -> Bool {
            if confirmStop.waitForExistence(timeout: 3) {
                shot("s186-\(name)-confirm-\(how)")
                confirmStop.click()
            }
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sheet)
            let stopped = XCTWaiter.wait(for: [gone], timeout: 5) == .completed
            print("[s186] \(name): \(how) \(stopped ? "stopped the run" : "left the review up")")
            return stopped
        }
        shot("s186-\(name)-review")
        app.typeKey(".", modifierFlags: .command)
        var stopped = closed("⌘.")
        if !stopped {
            let button = sheet.buttons["ap.review.stop"]
            if button.exists {
                button.click()
                stopped = closed("the Stop button")
            } else {
                print("[s186] \(name): the review has no Stop button")
            }
        }
        guard stopped else { shot("s186-\(name)-unreachable"); return false }
        XCTAssertEqual(app.state, .runningForeground, "Stop leaves the app open")
        let resume = app.descendants(matching: .any)["ap.ocr.resumeRun"]
        XCTAssertTrue(resume.waitForExistence(timeout: 20), "Stop keeps the run's recovery record")
        XCTAssertTrue(filedPDFs(in: out).isEmpty, "a run stopped in review files nothing")
        XCTAssertEqual(try ocrCallCount(name), 6)
        shot("s186-\(name)-stopped")
        return true
    }

    /// Resume Run, then answer every review it opens until the run is done.
    private func finishAfterResume(_ name: String, out: URL) throws {
        app.descendants(matching: .any)["ap.ocr.resumeRun"].click()
        let labels = app.windows["Confirm Box & Folder Labels"]
        let names = app.windows["Review Collection Names"]
        let manual = app.windows["Manual Tagging Review"]
        let pages = app.windows.containing(.staticText, identifier: "Document Segmentation Review").firstMatch
        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        let done = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Done.' OR value BEGINSWITH 'Done.'")).firstMatch
        var seen: [String] = []
        let deadline = Date().addingTimeInterval(240)
        while !done.exists && Date() < deadline {
            if pages.exists {
                seen.append("pages"); app.typeKey(.return, modifierFlags: [])
            } else if labels.exists {
                seen.append("labels"); labels.buttons["Confirm"].click()
            } else if names.exists {
                seen.append("names")
                let organize = names.buttons["Confirm and Organize"]
                if !organize.isEnabled {
                    let field = names.textFields.firstMatch
                    field.click()
                    field.typeText("Stopped Papers")
                }
                organize.click()
            } else if manual.exists {
                let finish = manual.buttons["Finish"]
                if finish.exists { seen.append("manual"); finish.click() } else { manual.buttons["Next"].click() }
            } else if complete.exists {
                seen.append("complete"); complete.click()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.7))
        }
        print("[s186] \(name): resumed through \(seen); \(text(of: done))")
        XCTAssertTrue(text(of: done).hasPrefix("Done. 6 succeeded, 0 failed."), "the resumed run completes")
        XCTAssertEqual(filedPDFs(in: out).filter { catalogueRecord(for: $0) != nil }.count, 6)
        XCTAssertEqual(try ocrCallCount(name), 6, "Resume uses the six readings saved before the stop")
        shot("s186-\(name)-done")
    }

    private func filedPDFs(in root: URL) -> [URL] {
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        return (files?.allObjects.compactMap { $0 as? URL } ?? [])
            .filter { $0.pathExtension.lowercased() == "pdf" }
            .sorted { $0.path < $1.path }
    }

    private func relativePath(_ file: URL, under root: URL) -> String {
        let rootParts = root.standardizedFileURL.pathComponents
        return file.standardizedFileURL.pathComponents.dropFirst(rootParts.count).joined(separator: "/")
    }

    private func documentReviewSetting() throws -> (XCUIElement, XCUIElement, XCUIElement) {
        let settings = app.showSettingsWindow()
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let title = "Review document breaks before filing"
        let label = settings.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", title, title))
            .firstMatch
        let scroll = settings.scrollViews.firstMatch
        for _ in 0..<15 where !label.isHittable {
            scroll.scroll(byDeltaX: 0, deltaY: -180)
        }
        XCTAssertTrue(label.isHittable)
        // The grouped Form exposes the title, help button and switch as sibling AX elements.
        let toggle = try XCTUnwrap(settings.switches.allElementsBoundByIndex.first {
            abs($0.frame.midY - label.frame.midY) < 3
        })
        XCTAssertTrue(toggle.isHittable && toggle.isEnabled)
        return (settings, label, toggle)
    }

    private func setDocumentReview(_ toggle: XCUIElement, enabled: Bool) {
        let target = enabled ? "1" : "0"
        if String(describing: toggle.value ?? "") != target { toggle.click() }
        XCTAssertEqual(String(describing: toggle.value ?? ""), target)
    }

    private func ocrCallCount(_ name: String) throws -> Int {
        try callCount(name, kind: "ocr")
    }

    private func callCount(_ name: String, kind: String) throws -> Int {
        let log = scratchRoot.appendingPathComponent("\(name)-agent.log")
        return try String(contentsOf: log, encoding: .utf8).split(separator: "\n")
            .filter { $0.hasPrefix("\(kind)\t") }.count
    }

    // MARK: Run A — rotation review, per-page segmentation review, box/folder confirmation, Complete

    private func runA() throws -> [Int: Output] {
        let out = try launch("a", [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "localVision", "-reviewRotation", "allPages", "-reviewDocumentSegmentation", "YES"
        ])
        clickStart()

        // Review rotation, by the keys the header promises (W40.fix-processor-review-keys), first with no click at all:
        // every photo is proposed upright and photo 3 ends turned 90°. The footer counts the rotated pages.
        let rotation = reviewWindow("Review Rotation", timeout: 300)
        let turned = rotation.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '6 page' OR value BEGINSWITH '6 page'")).firstMatch
        press([.downArrow, .downArrow, "]"], turned, reads: "1 rotated", "rotation, keys as the window opens: ↓ ↓ ] turns photo 3")
        press([.downArrow, .rightArrow], turned, reads: "2 rotated", "rotation: ↓ → turns photo 4")
        press([.upArrow, "["], turned, reads: "1 rotated", "rotation: ↑ [ turns photo 3 back")
        press(["]"], turned, reads: "2 rotated", "rotation: ] turns photo 3 again")
        press([.downArrow, .leftArrow], turned, reads: "1 rotated", "rotation: ↓ ← turns photo 4 back")
        XCTAssertFalse(text(of: turned).contains("2 rotated"))
        shrinkThumbnails(in: rotation)
        // A click on photo 3's 90° radio (already chosen) makes it the row the keys act on.
        let turn = rotation.buttons.matching(NSPredicate(format: "label == '90°'"))
        guard turn.count >= 3 else { dump(rotation, "no 90° radio for photo 3"); return [:] }
        turn.element(boundBy: 2).click()
        press([.downArrow, "]"], turned, reads: "2 rotated", "rotation, keys after a radio click: ↓ ] turns photo 4")
        press(["["], turned, reads: "1 rotated", "rotation: [ turns photo 4 back")
        shot("w40d2-a-rotation-chosen")
        app.typeKey(.return, modifierFlags: [])   // Return confirms, the header says
        waitGone(rotation, "Return confirms the rotation review")

        // Per-page segmentation review, by keys: 3 as the window opens (photo 1 Box), a click on photo 2's row and 3
        // (Box), a click on photo 4's New Document radio and 2 (Continuation), ↓ X (photo 5 removed), ↓ 4 then 1
        // (photo 6 a Folder and back), Escape asks before discarding, Return confirms.
        let review = reviewWindow("Document Segmentation Review", timeout: 120)
        let footer = review.staticTexts.matching(NSPredicate(format: "label CONTAINS 'new document' OR value CONTAINS 'new document'")).firstMatch
        print("[w40d2] segmentation review footer as opened: '\(text(of: footer))'")
        press(["3"], footer, reads: "1 box", "segmentation, keys as the window opens: 3 makes photo 1 a Box")
        shrinkThumbnails(in: review)
        let boxes = review.buttons.matching(NSPredicate(format: "label == '3 Box'"))
        XCTAssertEqual(boxes.count, 6, "every row is drawn at the smallest thumbnail size")
        let names = (ProcessInfo.processInfo.environment["W40D2_PHOTOS"] ?? "").components(separatedBy: "|")
        guard names.count >= 6 else { dump(review, "W40D2_PHOTOS names \(names.count) photos, not six"); return [:] }
        let row2 = review.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", names[1], names[1])).firstMatch
        guard row2.exists else { dump(review, "no file name '\(names.first ?? "")…' to click in photo 2's row"); return [:] }
        row2.click()
        press(["3"], footer, reads: "2 boxes", "segmentation, keys after a row click: 3 makes photo 2 a Box")
        review.buttons.matching(NSPredicate(format: "label == '1 New Document'")).element(boundBy: 3).click()
        press(["2"], footer, reads: "1 continuation", "segmentation, keys after a radio click: 2 makes photo 4 a Continuation")
        press([.downArrow, "x"], footer, reads: "1 removed", "segmentation: ↓ X removes photo 5")
        press([.downArrow, "4"], footer, reads: "1 folder", "segmentation: ↓ 4 makes photo 6 a Folder")
        press(["1"], footer, reads: "2 new documents", "segmentation: 1 makes photo 6 a New Document again")
        XCTAssertFalse(text(of: footer).contains("folder"), "photo 6 is no longer a Folder")
        let chosen = text(of: footer)
        shot("w40d2-a-segmentation-chosen")
        print("[w40d2] segmentation review footer as chosen: '\(chosen)'")
        app.typeKey(.escape, modifierFlags: [])   // Escape asks before discarding the run
        let keep = app.buttons["Keep Working"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5), "Escape asks before discarding the review")
        shot("w40d2-a-segmentation-escape")
        keep.click()
        XCTAssertTrue(review.exists, "Keep Working leaves the review open")
        XCTAssertEqual(text(of: footer), chosen, "and its choices as they were")
        app.typeKey(.return, modifierFlags: [])   // Return confirms, the header says
        waitGone(review, "Return confirms the segmentation review")

        // Box/folder confirmation: both labels arrive as Box; the second is turned to Folder.
        let labels = app.windows["Confirm Box & Folder Labels"]
        XCTAssertTrue(labels.waitForExistence(timeout: 60))
        XCTAssertTrue(labels.staticTexts["Low confidence"].exists)
        let folders = labels.radioButtons.matching(NSPredicate(format: "label == 'Folder' OR title == 'Folder'"))
        guard folders.count == 2 else { dump(labels, "expected two rows with a Folder radio, found \(folders.count)"); return [:] }
        folders.element(boundBy: 1).click()
        shot("w40d2-a-boxfolder-chosen")
        labels.buttons["Confirm"].click()

        // Automatic tagging, then the final review in the main window: Complete.
        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 300), "the final review offers Complete")
        shot("w40d2-a-final-review")
        complete.click()
        waitForDone("a")

        let files = outputs(in: out)
        report("a", files)
        XCTAssertEqual(files.count, 5, "five PDFs: photo 5 was removed in the review")
        XCTAssertNil(files[5], "photo 5, removed by hand, has no output")
        // Page 2's Classification: the confirmation's Folder for photo 2, the review's Continuation for photo 4.
        expectClassifications(files, [1: "Box", 2: "Folder", 3: "Document Start", 4: "Continuation", 6: "Document Start"],
                              run: "a")
        XCTAssertTrue(files[1]?.tags.contains("Box") == true, "photo 1 carries the Box item type")
        XCTAssertTrue(files[2]?.tags.contains("Folder") == true, "photo 2 carries the Folder item type")
        XCTAssertFalse(files[2]?.tags.contains("Box") == true, "and not Box")
        // The stand-in names these subjects. The continuation resolves them from the PDF that starts the document.
        XCTAssertTrue(files[3]?.tags.contains("War Department") == true, "photo 3's document is tagged")
        try expectContinuation(4, of: 3, in: files)
        return files
    }

    // MARK: Run B — Segment & Tag, typed by hand

    private func windowSkimUndoReturnsToFlaggedBoundary() throws {
        let name = "window-skim-undo"
        let out = try launch(name, [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "gemini",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewAllProposedBoundaries", "NO",
            "-APUITestStandInFlaggedWindow", "-APUITestStandInKey", "Gemini"
        ])
        clickStart()
        let flagged = reviewWindow("Check Flagged Boundaries", timeout: 90)
        let answered = flagged.staticTexts["flaggedReview.answered"]
        XCTAssertEqual(text(of: answered), "0 of 1 answered")
        flagged.buttons["flaggedReview.split"].click()
        flagged.buttons["flaggedReview.reviewAllPages"].click()

        let skim = reviewWindow("Document Segmentation Review", timeout: 30)
        skim.buttons["ap.review.undo"].click()
        let reopened = reviewWindow("Check Flagged Boundaries", timeout: 20)
        XCTAssertEqual(text(of: reopened.staticTexts["flaggedReview.answered"]), "0 of 1 answered")
        XCTAssertFalse(reopened.buttons["flaggedReview.done"].isEnabled)
        reopened.buttons["ap.review.redo"].click()
        XCTAssertEqual(text(of: reopened.staticTexts["flaggedReview.answered"]), "1 of 1 answered")
        reopened.buttons["flaggedReview.done"].click()

        let revisited = reviewWindow("Document Segmentation Review", timeout: 20)
        revisited.buttons["Confirm"].click()
        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        app.buttons["ap.review.undo"].firstMatch.click()
        let flagsFromTagging = reviewWindow("Check Flagged Boundaries", timeout: 30)
        XCTAssertEqual(text(of: flagsFromTagging.staticTexts["flaggedReview.answered"]), "0 of 1 answered")
        flagsFromTagging.buttons["ap.review.redo"].click()
        flagsFromTagging.buttons["flaggedReview.done"].click()
        reviewWindow("Document Segmentation Review", timeout: 30).buttons["Confirm"].click()
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        complete.click()
        waitForDone(name)
        let files = outputs(in: out)
        XCTAssertEqual(files.count, 6)
        expectClassifications(files, [4: "Document Start"], run: name)
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    func testSegmentAndTagUndoAcrossSavedCards() throws {
        let name = "segment-tag-undo"
        let out = try launch(name, [
            "-taggingModeRaw", "human", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO"
        ])
        clickStart()
        let window = reviewWindow("Segment & Tag", timeout: 90)
        let finish = window.buttons["Finish ▸"]
        let undo = window.buttons["ap.review.undo"]
        let redo = window.buttons["ap.review.redo"]
        let progress = window.staticTexts["ap.segmentTag.progress"]
        let canvas = window.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4))
        func expectProgress(_ expected: String) {
            let updated = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", expected, expected),
                object: progress)
            if XCTWaiter.wait(for: [updated], timeout: 5) != .completed {
                dump(window, "expected \(expected); progress was \(text(of: progress))")
            }
        }

        canvas.click()
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeKey("x", modifierFlags: [])
        expectProgress("5 pages remaining")
        XCTAssertTrue(undo.isEnabled)
        undo.click()
        expectProgress("6 pages remaining")
        canvas.click()
        app.typeKey("z", modifierFlags: [.command, .shift])
        expectProgress("5 pages remaining")

        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        fillCard(in: window, date: "12 March 1917", subject: "Signal Corps", quality: "2 — Q2", name: name)
        expectProgress("1 document tagged")
        canvas.click()
        app.typeKey("z", modifierFlags: .command)
        expectProgress("0 documents tagged")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(window.staticTexts["ap.date.own.reads"].waitForExistence(timeout: 5))
        XCTAssertTrue(text(of: window.staticTexts["ap.date.own.reads"]).contains("1917"))
        XCTAssertTrue(window.buttons["Remove Signal Corps"].exists)
        window.buttons["◂ Back"].click()
        redo.click()
        expectProgress("1 document tagged")

        canvas.click()
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        fillCard(in: window, date: "1919", subject: "Aviation", quality: nil, name: name)
        XCTAssertTrue(finish.isEnabled, "The last Save leaves the review open")
        XCTAssertTrue(outputs(in: out).isEmpty, "No PDF is written before Finish")

        undo.click()
        expectProgress("1 document tagged")
        canvas.click()
        app.typeKey(.return, modifierFlags: [])
        let date = window.textFields["ap.date.own"]
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        date.click()
        date.typeKey("a", modifierFlags: .command)
        date.typeText("1920")
        window.buttons["Save ▸"].click()
        expectProgress("2 documents tagged")
        XCTAssertFalse(redo.isEnabled, "A new Save closes the old redo branch")
        finish.click()
        waitForDone(name)

        let files = outputs(in: out)
        XCTAssertEqual(files.count, 5)
        XCTAssertNil(files[2], "Redo restored removal of only the second photo")
        let first = try XCTUnwrap(files[1])
        let second = try XCTUnwrap(files[4])
        for tag in ["1917-03-12", "Signal Corps", "Q2"] {
            XCTAssertTrue(first.tags.contains(tag))
        }
        for tag in ["1920", "Aviation"] {
            XCTAssertTrue(second.tags.contains(tag))
        }
        func documentID(_ page: Int) throws -> String {
            let pdf = try XCTUnwrap(files[page]).pdf
            let record = try XCTUnwrap(catalogueRecord(for: pdf))
            let document = try XCTUnwrap((record["documents"] as? [[String: Any]])?.first)
            return try XCTUnwrap(document["id"] as? String)
        }
        let firstID = try documentID(1)
        let secondID = try documentID(4)
        XCTAssertNotEqual(firstID, secondID)
        XCTAssertEqual(try documentID(3), firstID)
        XCTAssertTrue(files[3]?.tags.contains("Q2") == true)
        XCTAssertEqual(try documentID(5), secondID)
        XCTAssertEqual(try documentID(6), secondID)
    }

    private func collectionNamesUndoRestoresSavedSegment() throws {
        let name = "collection-segment-tag-undo"
        let out = try launch(name, [
            "-taggingModeRaw", "human", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO"
        ], collectionID: true)
        clickStart()
        let window = reviewWindow("Segment & Tag", timeout: 90)
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4)).click()
        for _ in 0..<5 { app.typeKey(.rightArrow, modifierFlags: []) }
        app.typeKey(.return, modifierFlags: [])
        fillCard(in: window, date: "1968", subject: "Scratch Archive", quality: nil, name: name)
        window.buttons["Finish ▸"].click()

        let names = app.windows["Review Collection Names"]
        let organize = names.buttons["Confirm and Organize"]
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        XCTAssertTrue(filedPDFs(in: out).isEmpty, "the confirmed card is still a draft while naming the collection")
        let field = names.textFields.firstMatch
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeKey(.delete, modifierFlags: [])
        field.typeText("Reversible Segment Papers")
        field.typeKey(.return, modifierFlags: [])

        let nameUndo = names.buttons["ap.review.undo"]
        XCTAssertTrue(nameUndo.isEnabled)
        nameUndo.click()
        XCTAssertEqual(field.value as? String, "Uncategorized", "Undo first restores the original collection name")
        XCTAssertTrue(nameUndo.isEnabled, "the earlier Segment & Tag save remains in the same history")
        nameUndo.click()
        _ = reviewWindow("Segment & Tag", timeout: 18)
        let progress = window.staticTexts["ap.segmentTag.progress"]
        XCTAssertTrue(text(of: progress).contains("6 pages remaining"))
        let undo = window.buttons["ap.review.undo"]
        let redo = window.buttons["ap.review.redo"]
        let save = window.buttons["Save ▸"]
        undo.click()
        XCTAssertTrue(save.waitForExistence(timeout: 15), "the previous metadata edit opens the exact saved card")
        XCTAssertFalse(window.buttons["Remove Scratch Archive"].exists)
        let shownDate = window.staticTexts["ap.date.own.reads"]
        XCTAssertTrue(shownDate.exists)
        undo.click()
        XCTAssertFalse(shownDate.exists, "the older date edit can also be undone")
        redo.click()
        XCTAssertTrue(text(of: shownDate).contains("1968"))
        redo.click()
        redo.click()
        XCTAssertTrue(text(of: progress).contains("1 document tagged"))
        redo.click()
        XCTAssertTrue(organize.waitForExistence(timeout: 60))
        XCTAssertEqual(field.value as? String, "Reversible Segment Papers")
        organize.click()

        waitForDone(name)
        let files = outputs(in: out, organized: true)
        XCTAssertEqual(files.count, 6)
        XCTAssertTrue(files[1]?.tags.contains("1968") == true)
        XCTAssertTrue(files[1]?.tags.contains("Scratch Archive") == true)
        XCTAssertTrue(files.values.allSatisfy {
            $0.pdf.deletingLastPathComponent().lastPathComponent == "Reversible Segment Papers"
        })
        XCTAssertEqual(try ocrCallCount(name), 6)
    }

    private func runB() throws -> [Int: Output] {
        let out = try launch("b", [
            "-taggingModeRaw", "human", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO"
        ])
        clickStart()

        let window = reviewWindow("Segment & Tag", timeout: 300)
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4)).click()   // the canvas takes the keys
        for key in ["b", .rightArrow, "f", .rightArrow, .rightArrow] as [KeyOrChar] {
            key.type(on: app)
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        shot("w40d2-b-marked")
        app.typeKey(.return, modifierFlags: [])   // end the document at photo 4: photos 3-4
        fillCard(in: window, date: "12 March 1917", subject: "Signal Corps", quality: "2 — Q2", name: "b-card-1")

        // Back on the canvas at photo 5: remove it, then photo 6 is a document of its own.
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4)).click()
        for key in ["x", .rightArrow] as [KeyOrChar] {
            key.type(on: app)
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        app.typeKey(.return, modifierFlags: [])
        fillCard(in: window, date: "1919", subject: "Aviation", quality: nil, name: "b-card-2")

        let finish = window.buttons["Finish ▸"]
        if finish.exists, finish.isEnabled { finish.click() }
        waitForDone("b")

        let files = outputs(in: out)
        report("b", files)
        XCTAssertEqual(files.count, 5, "five PDFs: photo 5 was removed on the canvas")
        XCTAssertNil(files[5], "photo 5, removed by hand, has no output")
        expectClassifications(files, [1: "Box", 2: "Folder", 3: "Document Start", 4: "Continuation", 6: "Document Start"],
                              run: "b")
        let three = try XCTUnwrap(files[3]).tags
        for want in ["1917-03-12", "Signal Corps", "Q2"] {
            XCTAssertTrue(three.contains(want), "photo 3 carries the typed \(want): \(three)")
        }
        XCTAssertFalse(three.contains("War Department"), "no generated subject reached a manual document")
        try expectContinuation(4, of: 3, in: files)
        XCTAssertTrue(files[4]?.tags.contains("Q2") == true, "the continuation retains its file-level quality")
        let six = files[6]?.tags ?? []
        XCTAssertTrue(six.contains("1919") && six.contains("Aviation"), "photo 6 carries its own typed tags: \(six)")
        XCTAssertFalse(six.contains("1917-03-12") || six.contains("Signal Corps"), "and not the first document's: \(six)")
        XCTAssertTrue(files[1]?.tags.contains("Box") == true && files[2]?.tags.contains("Folder") == true)
        return files
    }

    private func fillCard(in window: XCUIElement, date: String, subject: String, quality: String?, name: String) {
        let save = window.buttons["Save ▸"]
        XCTAssertTrue(save.waitForExistence(timeout: 30), "the tag card opens")
        RunLoop.current.run(until: Date().addingTimeInterval(1))   // let the card settle and focus its date field
        let dateField = window.textFields["ap.date.own"]
        XCTAssertTrue(dateField.exists, "the card's Date field")
        dateField.click()
        dateField.typeKey("a", modifierFlags: .command)
        dateField.typeText(date)
        let subjects = window.textFields.matching(NSPredicate(format: "placeholderValue == 'Add subject…'")).firstMatch
        guard subjects.exists else { dump(window, "no subject field on the card"); return }
        subjects.click()
        subjects.typeText(subject)
        subjects.typeKey(.return, modifierFlags: [])   // adds the subject; a second Return would save
        if let quality {
            let picker = window.popUpButtons.matching(NSPredicate(
                format: "label == 'Quality' OR value CONTAINS 'Unrated' OR value BEGINSWITH '0 '")).firstMatch
            guard picker.exists else { dump(window, "no Quality picker on the card"); return }
            picker.click()
            let item = app.menuItems[quality]
            XCTAssertTrue(item.waitForExistence(timeout: 5), "Quality option \(quality)")
            item.click()
        }
        shot("w40d2-\(name)-filled")
        XCTAssertTrue(save.isEnabled, "Save is enabled once the date reads")
        save.click()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: save)
        _ = XCTWaiter.wait(for: [gone], timeout: 10)
    }

    /// Bring Date into view when returning to a card whose metadata pane was scrolled.
    private func revealManualDate(_ field: XCUIElement, in sheet: XCUIElement) {
        let cardScroll = sheet.scrollViews.containing(.textField, identifier: "ap.date.own").firstMatch
        XCTAssertTrue(cardScroll.exists)
        let gutter = cardScroll.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.75))
        for _ in 0..<8 {
            let viewport = cardScroll.frame
            let fieldFrame = field.frame
            if viewport.contains(fieldFrame) && field.isHittable { return }
            gutter.scroll(byDeltaX: 0, deltaY: fieldFrame.maxY > viewport.maxY ? -150 : 150)
        }
        shot("w40d2-date-field-outside-card")
        XCTFail("Date field \(field.frame) could not be scrolled into the visible card \(cardScroll.frame)")
    }

    // MARK: Launch and waiting

    private func launch(_ name: String, _ settings: [String], collectionID: Bool = false,
                        classificationCycle: Bool = false, agentClass: String? = nil,
                        preservePendingRun: Bool = false,
                        input: URL? = nil, searchablePDF: URL? = nil, datedOCR: Bool = false,
                        metadataDelay: Int = 0, ocrDelay: Int = 0) throws -> URL {
        let out = scratchRoot.appendingPathComponent("\(name)-out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        app.terminate()
        let inputs = if let searchablePDF {
            ["-APUITestDroppedPath", searchablePDF.path, "-preOCRedInput", "YES"]
        } else {
            ["-APUITestInputImages", (input ?? dir.appendingPathComponent("in")).path, "-preOCRedInput", "NO"]
        }
        let appearance: [String] = switch ProcessInfo.processInfo.environment["W40D2_APPEARANCE"] {
        case "light": LayoutGuard.lightSettingArguments
        case "dark": LayoutGuard.darkSettingArguments
        default: []
        }
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode", "-APUITestLocalAgent",
            "-APUITestOutputDirectory", out.path, "-outputDirectory", out.path,
            "-localAgentBinaryPath", dir.appendingPathComponent("fake_local_agent.py").path,
            "-useAppleVision", "NO", "-useGateway", "NO", "-batchMode", "NO",
            "-selectedProvider", "Gemini",
            "-mergeDocuments", "NO", "-enableCollectionSegmentation", collectionID ? "YES" : "NO",
            "-confirmCollectionIDs", collectionID ? "YES" : "NO",
            // Keep the journey on its stand-in reader. The separate date and item-field contracts
            // exercise enrichment with offline transports.
            "-macItemFields", "NO", "-tagVocabulary", ""
        ] + inputs + settings + appearance)
        app.launchEnvironment = [
            "ARCHIVEPROC_HEADLESS": "1",   // keychain quiet; the window still draws
            "ARCHIVEPROC_TEST_STATE_ROOT": scratchRoot.appendingPathComponent("state").path,
            "FAKE_AGENT_CLASS_CYCLE": classificationCycle ? "1" : "0",
            "FAKE_AGENT_CLASS": agentClass ?? "document_start",
            "FAKE_AGENT_DATED_OCR": datedOCR ? "1" : "0",
            "FAKE_AGENT_METADATA_DELAY": String(metadataDelay),
            "FAKE_AGENT_OCR_DELAY": String(ocrDelay),
            "FAKE_AGENT_LOG": scratchRoot.appendingPathComponent("\(name)-agent.log").path
        ]
        app.launch()
        app.activate()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20), "the Processor window must appear")
        // An earlier run killed mid-way leaves an Interrupted Run box that holds Start; a user dismisses it.
        if !preservePendingRun, app.descendants(matching: .any)["ap.ocr.resumeRun"].waitForExistence(timeout: 3) {
            shot("w40d2-\(name)-interrupted-run")
            app.buttons["Dismiss"].firstMatch.click()
        }
        print("[w40d2] run \(name) launched; out=\(out.path)")
        return out
    }

    private func clickStart() {
        let start = app.descendants(matching: .any)["ap.ocr.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 30), "Start")
        let deadline = Date().addingTimeInterval(30)
        while !start.isEnabled, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.5)) }
        if !start.isEnabled {
            let why = app.descendants(matching: .any)["ap.ocr.startBlockedReason"]
            shot("w40d2-start-disabled")
            XCTFail("Start stays disabled: \(why.exists ? why.label : "(no reason shown)")")
        }
        shot("w40d2-before-start")
        start.click()
    }

    /// The review windows are bare windows titled like the main one; find the one showing `heading`.
    private func reviewWindow(_ heading: String, timeout: TimeInterval) -> XCUIElement {
        let window = app.windows.containing(.staticText, identifier: heading).firstMatch
        let byLabel = app.windows.containing(NSPredicate(format: "label == %@ OR value == %@", heading, heading)).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if window.exists { break }
            if byLabel.exists { shot("w40d2-\(slug(heading))"); return byLabel }
            if app.sheets.firstMatch.exists, app.sheets.buttons["Retry"].exists || app.staticTexts["Some files failed"].exists {
                dump(app.sheets.firstMatch, "a failure sheet opened instead of \(heading)")
            }
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        if !window.exists { shot("w40d2-missing-\(slug(heading))"); XCTFail("the \(heading) window must open") }
        shot("w40d2-\(slug(heading))")
        return window
    }

    /// Presses `keys` one at a time, then waits for `footer` to read `want`: each review key changes the footer's count.
    private func press(_ keys: [KeyOrChar], _ footer: XCUIElement, reads want: String, _ step: String) {
        for key in keys {
            key.type(on: app)
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        let deadline = Date().addingTimeInterval(3)
        while !text(of: footer).contains(want), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        print("[w40d2] \(step): footer '\(text(of: footer))'")
        if !text(of: footer).contains(want) { shot("w40d2-fail-\(slug(step))") }
        XCTAssertTrue(text(of: footer).contains(want), "\(step): the footer reads '\(want)'")
    }

    private func waitGone(_ window: XCUIElement, _ why: String) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: window)
        if XCTWaiter.wait(for: [gone], timeout: 10) != .completed { shot("w40d2-fail-\(slug(why))") }
        XCTAssertFalse(window.exists, why)
    }

    private func text(of element: XCUIElement) -> String {
        guard element.exists else { return "(absent)" }
        return (element.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? element.label
    }

    private func shrinkThumbnails(in window: XCUIElement) {
        let slider = window.sliders.firstMatch
        // A click at the track's left end, as a user drags it down: `adjust(toNormalizedSliderPosition:)` cannot
        // synthesize its event in the guest (kAXErrorParameterizedAttributeUnsupported, measured 2026-11-19).
        if slider.exists { slider.coordinate(withNormalizedOffset: CGVector(dx: 0.0, dy: 0.5)).click() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }

    private func waitForDone(_ name: String) {
        let done = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Done.' OR value BEGINSWITH 'Done.'")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 300), "run \(name) ends with Done.")
        let text = (done.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? done.label
        print("[w40d2] run \(name): \(text)")
        shot("w40d2-\(name)-done")
        let log = (try? String(contentsOf: scratchRoot.appendingPathComponent("\(name)-agent.log"), encoding: .utf8)) ?? ""
        let kinds = Dictionary(grouping: log.split(separator: "\n"), by: { $0.split(separator: "\t").first.map(String.init) ?? "" })
        print("[w40d2] run \(name) stand-in calls: \(kinds.mapValues(\.count).sorted { $0.key < $1.key })")
    }

    // MARK: Output

    struct Output {
        let pdf: URL
        let classification: String
        let tags: [String]
        let size: CGSize
        let rotation: Int
        /// "portrait" or "landscape": the bounding box of what is drawn on page 1, i.e. the photo as placed.
        let imageShape: String
    }

    /// Every PDF the run wrote, keyed by its photo's place in the input (1-6), by its file name.
    private func outputs(in out: URL, organized: Bool = false) -> [Int: Output] {
        var result: [Int: Output] = [:]
        let e = FileManager.default.enumerator(at: out, includingPropertiesForKeys: nil)
        let pdfs = (e?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension.lowercased() == "pdf" }
        let names = (ProcessInfo.processInfo.environment["W40D2_PHOTOS"] ?? "").components(separatedBy: "|")
        for pdf in pdfs {
            guard let doc = PDFDocument(url: pdf), doc.pageCount == 2, let page1 = doc.page(at: 0),
                  let text = doc.page(at: 1)?.string?.replacingOccurrences(of: "\u{00A0}", with: " ") else {
                XCTFail("\(pdf.lastPathComponent) is not a readable two-page PDF")
                continue
            }
            let stem = pdf.deletingPathExtension().lastPathComponent
            let headerLines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            // The organized journeys file every source into one empty folder in source order.
            let sourceIndex = organized ? Int(stem.prefix(while: \.isNumber)).map { $0 - 1 }
                : names.firstIndex { !$0.isEmpty && ($0 as NSString).deletingPathExtension == stem }
            guard let n = sourceIndex, names.indices.contains(n) else {
                XCTFail("\(pdf.lastPathComponent) matches none of the input photos")
                continue
            }
            print("[w40d2] \(pdf.lastPathComponent) page 2 header: \(text.components(separatedBy: "\n").prefix(6).joined(separator: " / "))")
            let cls = headerLines
                .first { $0.hasPrefix("Classification:") }
                .map { $0.dropFirst("Classification:".count).trimmingCharacters(in: .whitespaces) } ?? "(none)"
            let box = page1.bounds(for: .mediaBox)
            XCTAssertNil(result[n + 1], "photo \(n + 1) has one output")
            XCTAssertTrue(finderTags(of: pdf).isEmpty, "filed PDFs must not carry Finder tags: \(pdf.lastPathComponent)")
            result[n + 1] = Output(pdf: pdf, classification: cls, tags: catalogueTags(of: pdf), size: box.size,
                                   rotation: page1.rotation, imageShape: drawnShape(of: page1))
        }
        return result
    }

    /// The shape of the non-white area of an image page rendered small.
    private func drawnShape(of page: PDFPage) -> String {
        let image = page.thumbnail(of: NSSize(width: 153, height: 198), for: .mediaBox)
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return "unknown" }
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      c.alphaComponent > 0.5, c.redComponent + c.greenComponent + c.blueComponent < 2.85 else { continue }
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX > minX, maxY > minY else { return "unknown" }
        let w = maxX - minX, h = maxY - minY
        return h > w ? "portrait \(w)x\(h)" : "landscape \(w)x\(h)"
    }

    private func report(_ name: String, _ files: [Int: Output]) {
        for n in files.keys.sorted() {
            let f = files[n]!
            print("[w40d2] run \(name) photo \(n): \(f.pdf.lastPathComponent) | \(f.classification) | tags \(f.tags) | "
                  + "page 1 \(Int(f.size.width))x\(Int(f.size.height)) rot \(f.rotation), photo \(f.imageShape)")
        }
    }

    /// The Finder tag names, read from the raw xattr (SPEC/tag-format.md: a binary-plist array of "name\n<colour>").
    private func finderTags(of url: URL) -> [String] {
        let name = "com.apple.metadata:_kMDItemUserTags"
        let size = getxattr(url.path, name, nil, 0, 0, 0)
        guard size > 0 else { return [] }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(url.path, name, $0.baseAddress, size, 0, 0) }
        guard read == size,
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String]
        else { return [] }
        return list.map { $0.components(separatedBy: "\n").first ?? $0 }
    }

    private func catalogueRecord(for pdf: URL) -> [String: Any]? {
        let companion = pdf.appendingPathExtension("archivesuite.json")
        guard let data = try? Data(contentsOf: companion) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func expectContinuation(_ continuation: Int, of owner: Int, in files: [Int: Output]) throws {
        let first = try XCTUnwrap(files[owner])
        let rest = try XCTUnwrap(files[continuation])
        let ownerRecord = try XCTUnwrap(catalogueRecord(for: first.pdf))
        let ownerFileID = try XCTUnwrap(ownerRecord["fileID"] as? String)
        let ownerDocuments = try XCTUnwrap(ownerRecord["documents"] as? [[String: Any]])
        XCTAssertEqual(ownerDocuments.count, 1)
        let owned = try XCTUnwrap(ownerDocuments.first)
        let documentID = try XCTUnwrap(owned["id"] as? String)
        XCTAssertEqual(owned["ownerFileID"] as? String, ownerFileID)
        XCTAssertNotNil(owned["fields"], "the document start supplies the fields")

        let continuationRecord = try XCTUnwrap(catalogueRecord(for: rest.pdf))
        let continuationDocuments = try XCTUnwrap(continuationRecord["documents"] as? [[String: Any]])
        XCTAssertEqual(continuationDocuments.count, 1)
        let linked = try XCTUnwrap(continuationDocuments.first)
        XCTAssertEqual(linked["id"] as? String, documentID)
        XCTAssertEqual(linked["ownerFileID"] as? String, ownerFileID)
        XCTAssertNil(linked["fields"], "the continuation only links to those fields")
        for record in [ownerRecord, continuationRecord] {
            let pages = try XCTUnwrap(record["pages"] as? [[String: Any]])
            XCTAssertEqual(pages.map { $0["documentID"] as? String }, [documentID, documentID],
                           "the image and transcription share the document membership")
        }
    }

    /// The filed PDF's fields read from its adjacent `.archivesuite.json` catalogue companion as tag-style tokens.
    private func catalogueTags(of pdf: URL) -> [String] {
        guard let root = catalogueRecord(for: pdf) else { return [] }
        var out: [String] = []
        if let fileFields = root["fileFields"] as? [String: Any] {
            if let rs = (fileFields["readState"] as? [String: Any])?["value"] as? String {
                out.append(rs.capitalized)
            }
            if let q = (fileFields["quality"] as? [String: Any])?["value"] as? Int {
                out.append("Q\(q)")
            }
        }
        if let docs = root["documents"] as? [[String: Any]],
           let fields = docs.first(where: { $0["fields"] is [String: Any] })?["fields"] as? [String: Any] {
            if let it = (fields["itemType"] as? [String: Any])?["value"] as? String {
                out.append(it.capitalized)
            }
            if let subjects = (fields["subjects"] as? [String: Any])?["value"] as? [String] {
                out.append(contentsOf: subjects)
            }
            if let docDate = (fields["documentDate"] as? [String: Any])?["value"] as? [String: Any],
               let raw = docDate["date"] as? String {
                out.append(raw)
                if docDate["uncertain"] as? Bool == true { out.append("Date Uncertain") }
            }
            if let sentWith = (fields["sentWith"] as? [String: Any])?["value"] as? [String: Any],
               let raw = sentWith["date"] as? String {
                out.append("Sent With \(raw)")
                if sentWith["uncertain"] as? Bool == true { out.append("Sent With Date Uncertain") }
            }
        }
        return out
    }

    // MARK: W49.proc-s305-verify (S-305, S-307, S-309, S-325, S-327, S-328)

    /// S-305: while Manual Tagging Review is up, the main window's mutating controls (Clear, Add Files) are disabled,
    /// Start explains that a review is in progress, Cancel stays visible, and a button brings the review window forward.
    func testS305MainWindowLockedDuringManualTaggingReview() throws {
        let fixture = try ReviewFixture(photos: 4, width: 800, height: 1200)
        defer { fixture.remove() }
        _ = try launch("s305-manual", [
            "-taggingModeRaw", "human", "-segmentationApproach", "gemini",
            "-reviewAllProposedBoundaries", "YES",
            "-rotationModeRaw", "off", "-reviewRotation", "NO",
            "-APUITestStandInKey", "Gemini", "-APUITestStandInSegmentation"
        ], input: fixture.input)
        clickStart()
        reviewWindow("Document Segmentation Review", timeout: 90).typeKey(.return, modifierFlags: [])
        let manual = app.windows["Manual Tagging Review"]
        XCTAssertTrue(manual.waitForExistence(timeout: 60))

        let main = app.windows.matching(NSPredicate(format: "identifier == 'archive-processor-main'")).firstMatch
        XCTAssertTrue(main.exists, "main window exists behind Manual Tagging Review")

        let clear = main.buttons["Clear"]
        XCTAssertFalse(clear.exists && clear.isEnabled, "S-305: Clear must not be enabled during Manual Tagging Review")
        let addFiles = main.buttons["Add Files…"]
        XCTAssertFalse(addFiles.exists && addFiles.isEnabled, "S-305: Add Files… must not be enabled during Manual Tagging Review")
        XCTAssertTrue(main.descendants(matching: .any)["ap.ocr.startBlockedReason"].exists,
                      "S-305: Start must explain why it is disabled while a review window is up")
        XCTAssertTrue(main.buttons["ap.ocr.cancelRun"].exists,
                      "S-305: Cancel must stay visible while a review window is up")
        XCTAssertTrue(main.buttons["ap.ocr.showReviewWindow"].exists,
                      "S-305: main window must provide a way to bring the review window forward")
    }

    /// S-307: handing off from Review Rotation to Document Segmentation Review keeps the same window frame and state
    /// (thumbnail size slider does not reset to 400px).
    func testS307RotationToSegmentationHandoffKeepsWindowFrameAndState() throws {
        let fixture = try ReviewFixture(photos: 4, width: 800, height: 1200)
        defer { fixture.remove() }
        _ = try launch("s307-handoff", [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "on", "-reviewRotation", "YES", "-reviewDocumentSegmentation", "YES"
        ], input: fixture.input)
        clickStart()
        let rotation = reviewWindow("Review Rotation", timeout: 90)
        let slider = rotation.sliders.firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        let original = rotation.staticTexts["400px"]
        XCTAssertTrue(original.exists, "rotation review starts at 400px thumbnails")
        let left = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        let thumb = slider.coordinate(withNormalizedOffset: CGVector(dx: (400 - 60) / (800 - 60), dy: 0.5))
        thumb.click(forDuration: 0.1, thenDragTo: left)
        XCTAssertTrue(original.waitForNonExistence(timeout: 3), "dragging the slider changes thumbnail size")
        let preFrame = rotation.frame

        rotation.typeKey(.return, modifierFlags: [])
        let segmentation = reviewWindow("Document Segmentation Review", timeout: 30)
        XCTAssertFalse(segmentation.staticTexts["400px"].exists,
                       "S-307: thumbnail size state must survive the rotation-to-segmentation handoff")
        XCTAssertEqual(segmentation.frame.origin.x, preFrame.origin.x, accuracy: 2,
                       "S-307: window X must survive handoff")
        XCTAssertEqual(segmentation.frame.origin.y, preFrame.origin.y, accuracy: 2,
                       "S-307: window Y must survive handoff")
        XCTAssertEqual(segmentation.frame.size.width, preFrame.size.width, accuracy: 2,
                       "S-307: window width must survive handoff")
        XCTAssertEqual(segmentation.frame.size.height, preFrame.size.height, accuracy: 2,
                       "S-307: window height must survive handoff")
    }

    /// S-309: Confirm Box & Folder Labels uses the same digit map as Document Segmentation Review (3=Box, 4=Folder, 1=Not a label).
    func testS309BoxFolderConfirmDigitKeysMatchSegmentationReview() throws {
        let fixture = try ReviewFixture(photos: 6, width: 800, height: 1200)
        defer { fixture.remove() }
        _ = try launch("s309-keys", [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewDocumentSegmentation", "NO"
        ], collectionID: true, classificationCycle: true, input: fixture.input)
        clickStart()
        let labels = app.windows["Confirm Box & Folder Labels"]
        XCTAssertTrue(labels.staticTexts["1 box, 1 folder"].waitForExistence(timeout: 90))
        let footer = labels.staticTexts.matching(NSPredicate(format: "label MATCHES %@ OR value MATCHES %@",
            #"\d+ box(?:es)?, \d+ folders?"#, #"\d+ box(?:es)?, \d+ folders?"#)).firstMatch
        // Pressing 1 sets the focused label to Not a label (document), matching 1=New Doc in Segmentation Review.
        app.typeKey("1", modifierFlags: [])
        let onlyBox = "1 box, 0 folders"
        let onlyFolder = "0 boxes, 1 folder"
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            [onlyBox, onlyFolder].contains(self.text(of: footer))
        }, object: footer)
        XCTAssertEqual(XCTWaiter.wait(for: [cleared], timeout: 5), .completed,
                       "S-309: pressing 1 must mark the focused label as Not a label (document)")
        let firstWasFolder = text(of: footer) == onlyBox
        // Pressing 3 sets Box; pressing 4 sets Folder — matching 3=Box, 4=Folder in Segmentation Review.
        press(["3"], footer, reads: firstWasFolder ? "2 boxes, 0 folders" : "1 box, 1 folder",
              "S-309: pressing 3 must mark the focused row as Box")
        press(["4"], footer, reads: firstWasFolder ? "1 box, 1 folder" : "0 boxes, 2 folders",
              "S-309: pressing 4 must mark the focused row as Folder")
    }

    /// S-325: typing an unreadable date in Manual Tagging, clicking Back, then Next keeps the typed text and warning.
    func testS325ManualTaggingBackKeepsUnreadableDateAndWarning() throws {
        let fixture = try ReviewFixture(photos: 4, width: 800, height: 1200)
        defer { fixture.remove() }
        _ = try launch("s325-date", [
            "-taggingModeRaw", "human", "-segmentationApproach", "gemini",
            "-reviewAllProposedBoundaries", "YES",
            "-rotationModeRaw", "off", "-reviewRotation", "NO",
            "-APUITestStandInKey", "Gemini", "-APUITestStandInSegmentation"
        ], input: fixture.input)
        clickStart()
        reviewWindow("Document Segmentation Review", timeout: 90).typeKey(.return, modifierFlags: [])
        let manual = app.windows["Manual Tagging Review"]
        XCTAssertTrue(manual.waitForExistence(timeout: 60))
        XCTAssertTrue(manual.buttons["Next"].waitForExistence(timeout: 5))
        manual.buttons["Next"].click()
        XCTAssertTrue(manual.staticTexts["Segment 2 of 4"].waitForExistence(timeout: 5))

        let dateField = manual.textFields["ap.date.own"]
        XCTAssertTrue(dateField.waitForExistence(timeout: 5))
        dateField.click()
        dateField.typeText("not a date")
        let warning = manual.descendants(matching: .any)["ap.date.own.unreadable"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 5), "unreadable date shows warning")
        XCTAssertFalse(manual.buttons["Next"].isEnabled, "Next is disabled while date is unreadable")

        manual.buttons["Back"].click()
        XCTAssertTrue(manual.staticTexts["Segment 1 of 4"].waitForExistence(timeout: 5))
        manual.buttons["Next"].click()
        XCTAssertTrue(manual.staticTexts["Segment 2 of 4"].waitForExistence(timeout: 5))

        XCTAssertTrue(warning.waitForExistence(timeout: 5),
                      "S-325: unreadable date warning must persist after Back and Next")
        XCTAssertEqual(dateField.value as? String, "not a date",
                       "S-325: unreadable typed text must persist after Back and Next")
        XCTAssertFalse(manual.buttons["Next"].isEnabled,
                       "S-325: Next must stay disabled until the unreadable date is fixed or cleared")
    }

    /// S-327: rotating two pages in Review Rotation, advancing to Labels, then undoing one turn re-enters Review Rotation
    /// with page 1 still rotated 90° — its 0° radio must stay anchored to the original orientation, not the edited 90°.
    func testS327RotationReviewReentryKeepsOriginalBase() throws {
        let fixture = try ReviewFixture(photos: 6, width: 800, height: 1200)
        defer { fixture.remove() }
        _ = try launch("s327-rotbase", [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "gemini",
            "-rotationModeRaw", "localVision", "-reviewRotation", "allPages",
            "-reviewAllProposedBoundaries", "NO",
            "-APUITestStandInKey", "Gemini", "-APUITestStandInSegmentation"
        ], collectionID: true, classificationCycle: true, input: fixture.input)
        clickStart()
        let rotation = reviewWindow("Review Rotation", timeout: 90)
        let first = rotation.descendants(matching: .any)["ap.segmentReview.page.1"].firstMatch
        let second = rotation.descendants(matching: .any)["ap.segmentReview.page.2"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.buttons["0°"].isSelected, "starts at 0°")
        first.buttons["90°"].click()
        XCTAssertTrue(first.buttons["90°"].wait(for: \.isSelected, toEqual: true, timeout: 5))
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey("]", modifierFlags: [])
        XCTAssertTrue(second.buttons["90°"].wait(for: \.isSelected, toEqual: true, timeout: 5))

        rotation.typeKey(.return, modifierFlags: [])
        let labels = app.windows["Confirm Box & Folder Labels"]
        XCTAssertTrue(labels.waitForExistence(timeout: 60), "advances to Confirm Box & Folder Labels")
        labels.buttons["ap.review.undo"].click()

        let rotationAgain = reviewWindow("Review Rotation", timeout: 30)
        let firstAgain = rotationAgain.descendants(matching: .any)["ap.segmentReview.page.1"].firstMatch
        XCTAssertTrue(firstAgain.waitForExistence(timeout: 5))
        XCTAssertTrue(firstAgain.buttons["90°"].isSelected,
                      "S-327: re-entering rotation review must keep page 1's 90° radio selected rather than re-zeroing 0°")
        XCTAssertFalse(firstAgain.buttons["0°"].isSelected,
                       "S-327: 0° must remain anchored to the original orientation")
    }

    /// S-328: a saved review-window frame that hangs off the bottom/right edge of the current display
    /// (titlebar still on-screen, Confirm bar off-screen) is clamped onto the visible screen.
    func testS328SavedReviewWindowFrameClampedOnScreen() throws {
        let fixture = try ReviewFixture(photos: 4, width: 800, height: 1200)
        defer { fixture.remove() }
        _ = try launch("s328-clamp", [
            "-taggingModeRaw", "automatic", "-segmentationApproach", "manual",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-reviewDocumentSegmentation", "YES",
            "-NSWindow Frame Processor Review Document Segmentation Review",
            "1200 -300 900 800 0 0 1920 1200 "
        ], input: fixture.input)
        clickStart()
        let review = reviewWindow("Document Segmentation Review", timeout: 90)
        let confirm = review.buttons["Confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        // The VM display is 1920x1200 (XCUITest uses top-left origin). An unclamped AppKit y=-300 puts maxY=1500.
        XCTAssertLessThanOrEqual(review.frame.maxX, 1920,
                                 "S-328: saved review window right edge must be clamped onto the display")
        XCTAssertLessThanOrEqual(review.frame.maxY, 1200,
                                 "S-328: saved review window bottom edge (Confirm bar) must be clamped onto the display")
        XCTAssertTrue(confirm.isHittable, "S-328: Confirm bar must be on-screen and hittable")
    }

    // MARK: Evidence

    private func dump(_ element: XCUIElement, _ why: String) {
        shot("w40d2-fail-\(slug(why))")
        print("[w40d2] \(why); tree:\n\(element.debugDescription)")
        XCTFail(why)
    }

    private func slug(_ s: String) -> String {
        String(s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.prefix(40))
    }

    private func shot(_ name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let path = scratchRoot.appendingPathComponent("\(name).png")
        if (try? screenshot.pngRepresentation.write(to: path, options: .atomic)) != nil {
            print("[shot] \(name): wrote \(path.path)")
        }
    }
}

/// A key the journey presses: a character, or one of the arrow keys.
private enum KeyOrChar: ExpressibleByStringLiteral {
    case char(String)
    case key(XCUIKeyboardKey)
    static let downArrow = KeyOrChar.key(.downArrow)
    static let upArrow = KeyOrChar.key(.upArrow)
    static let leftArrow = KeyOrChar.key(.leftArrow)
    static let rightArrow = KeyOrChar.key(.rightArrow)
    init(stringLiteral value: String) { self = .char(value) }
    @MainActor func type(on app: XCUIApplication) {
        switch self {
        case .char(let c): app.typeKey(c, modifierFlags: [])
        case .key(let k): app.typeKey(k, modifierFlags: [])
        }
    }
}
