#if DEBUG // W40.a5: a test driver/contract, compiled out of Release
import Foundation
import AppKit
import PDFKit
import ProcessorCore

extension LiveCaptureRecoveryTestDriver {
    static func runTrashRefusalTests(tmp: URL, stubModel: LLMModel, check: (String, Bool) -> Void) {
        let root = tmp.appendingPathComponent("s181-backup")
        let fm = RecoveryTestFileManager(fakeTrash: tmp.appendingPathComponent("s181-trash"))
        let bytes = Data("synthetic capture bytes".utf8)
        func ingest(_ session: CaptureSession, seq: Int) -> URL? {
            session.ingest(jpeg: bytes, groupId: "s181-\(seq)", seq: seq, type: .document,
                           quality: nil, year: nil, month: nil, deviceName: "TestPhone")
        }

        let session = CaptureSession(trashFileManager: fm, backupRootOverride: root)
        session.beginStageSessionForTest()
        guard let refused = ingest(session, seq: 1), let sibling = ingest(session, seq: 2),
              let photo = session.photos.first else {
            check("S-181: scratch captures were ingested", false)
            return
        }
        fm.refusedTrashSource = refused
        session.removePhoto(photo)
        check("S-181: Remove Photo reports refusal and keeps the original and roster",
              session.photos.map(\.url) == [refused, sibling] && session.statusMessage.contains("Trash")
              && (try? Data(contentsOf: refused)) == bytes)
        session.removePhotoIfSafe(groupId: photo.groupId, seq: photo.seq)
        check("S-181: reclassification cleanup also keeps the refused original",
              session.photos.map(\.url) == [refused, sibling] && (try? Data(contentsOf: refused)) == bytes)

        let config = SessionProcessingConfig(
            provider: .gemini, model: stubModel, thinkingLevel: .low, apiKey: "",
            taggingMode: .human, rotationMode: .off, mergeDocuments: false,
            outputDirectory: tmp.appendingPathComponent("s181-output"),
            customOCRPrompt: "", imageScale: 1.0, tagVocabulary: [], gateway: nil,
            outputImageFile: false, pdfImageMB: 2.0, exportedImageMB: 3.0, textColumns: 1)
        session.liveProcessor._recoveryTestArm(
            stagingDir: LiveCaptureProcessor.stagingDir(for: session), config: config, staged: [])
        session.liveProcessor.clearSession()
        check("S-181: Clear retires the successful sibling and reports the photo remaining",
              session.photos.map(\.url) == [refused] && session.clearPhase == "committed"
              && session.statusMessage.contains("Trash") && !fm.fileExists(atPath: sibling.path)
              && fm.landedInTrash.contains { (try? Data(contentsOf: $0)) == bytes })
        let resumed = CaptureSession(trashFileManager: fm, backupRootOverride: root)
        check("S-181: relaunch preserves the pending Clear and its refused original",
              resumed.photos.map(\.url) == [refused] && resumed.clearPhase == "committed"
              && resumed.statusMessage.contains("Trash") && (try? Data(contentsOf: refused)) == bytes)
        fm.refusedTrashSource = nil
        resumed.liveProcessor.clearSession()
        check("S-181: retry completes Clear when Trash accepts the remaining original",
              resumed.photos.isEmpty && resumed.clearPhase == nil && !fm.fileExists(atPath: refused.path))

        resumed.beginStageSessionForTest()
        guard let filed = ingest(resumed, seq: 3), let filedSibling = ingest(resumed, seq: 4),
              let unfiled = ingest(resumed, seq: 5) else {
            check("S-181: scratch captures for Finish cleanup were ingested", false)
            return
        }
        fm.refusedTrashSource = filed
        let cleaned = resumed.clearFiled([filed, filedSibling], groupIds: ["s181-3", "s181-4"])
        let finishRelaunch = CaptureSession(trashFileManager: fm, backupRootOverride: root)
        check("S-181: verified Finish preserves the refused original and the filed ledger across relaunch",
              !cleaned && resumed.statusMessage.contains("Trash") && (try? Data(contentsOf: filed)) == bytes
              && finishRelaunch.photos.map(\.url) == [filed, unfiled]
              && finishRelaunch.filedGroupIds == ["s181-3", "s181-4"]
              && !fm.fileExists(atPath: filedSibling.path) && fm.removed.isEmpty)
    }

    /// S-182: a failed publication during a phone retry must not cost the JPEG the Mac already acknowledged.
    static func runIngestReplayPublicationTests(tmp: URL, check: (String, Bool) -> Void) {
        let root = tmp.appendingPathComponent("s182-backup")
        let first = Data("acknowledged capture bytes".utf8)
        let retaken = Data("different capture bytes".utf8)
        func ingest(_ session: CaptureSession, _ bytes: Data) -> URL? {
            session.ingest(jpeg: bytes, groupId: "s182", seq: 1, type: .document,
                           quality: nil, year: nil, month: nil, deviceName: "TestPhone")
        }
        let session = CaptureSession(backupRootOverride: root)
        session.beginStageSessionForTest()
        guard let saved = ingest(session, first) else {
            check("S-182: the scratch capture was ingested", false)
            return
        }
        session.testFailIngestPublication = true
        let replay = ingest(session, first)
        let relaunch = CaptureSession(backupRootOverride: root)
        check("S-182: a failed identical replay keeps the acknowledged JPEG and its relaunch roster",
              replay == nil && (try? Data(contentsOf: saved)) == first
              && relaunch.photos.map(\.url) == [saved])
        session.testFailIngestPublication = true
        let changed = ingest(session, retaken)
        let changedRelaunch = CaptureSession(backupRootOverride: root)
        check("S-182: a failed replacement with new bytes keeps the earlier JPEG",
              changed == nil && (try? Data(contentsOf: saved)) == first
              && changedRelaunch.photos.map(\.url) == [saved])
        let clean = ingest(session, first)
        check("S-182: a clean identical retry still records one page",
              clean == saved && session.photos.count == 1 && (try? Data(contentsOf: saved)) == first)
        let replaced = ingest(session, retaken)
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: saved.deletingLastPathComponent().path))?
            .filter { $0.hasSuffix(".part") } ?? ["?"]
        check("S-182: a successful replacement swaps the bytes in one page with no temporary file left",
              replaced == saved && session.photos.count == 1 && (try? Data(contentsOf: saved)) == retaken
              && leftovers.isEmpty)
    }

    static func runTableCSVTests(tmp: URL, stubModel: LLMModel, jpeg: Data,
                                 check: (String, Bool) -> Void) async {
        let fm = FileManager.default
        let group = "ledger"
        let paper = "| Item | Amount |\n| --- | --- |\n| Paper | 10 |"
        let ink = "<table><tr><th>Item</th><th>Amount</th></tr><tr><td>Ink</td><td>15</td></tr></table>"
        let paperCSV = "Item,Amount\nPaper,10\n"
        let inkCSV = "Item,Amount\nInk,15\n"
        let mergedCSV = paperCSV + "Ink,15\n"
        let prose = "This page has no table."
        let oldStub = LiveCaptureProcessor._recoveryTestOCRStub
        defer { LiveCaptureProcessor._recoveryTestOCRStub = oldStub }

        func reading(_ text: String) -> OCRResult {
            OCRResult(text: text, classification: nil, errorMessage: nil, errorCode: nil)
        }
        func wait(_ condition: () -> Bool) async throws {
            for _ in 0..<400 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(25))
            }
            throw CocoaError(.fileReadUnknown)
        }
        func stage(_ name: String, texts: [String], merge: Bool = false, enabled: Bool = true,
                   blockWriteAt: Int? = nil) async throws
            -> (session: CaptureSession, staging: URL, out: URL, config: SessionProcessingConfig) {
            let backup = tmp.appendingPathComponent("\(name)-backup", isDirectory: true)
            let out = tmp.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: out, withIntermediateDirectories: true)
            var settings = CollectionSettingsDocument(name: name)
            settings.collection.set(.exportTablesAsCSV, .bool(enabled), source: .setByUser(Date()))
            try CollectionSettingsFile.write(settings, in: out)
            let key = "ARCHIVEPROC_TEST_BACKUP_ROOT"
            let saved = ProcessInfo.processInfo.environment[key]
            setenv(key, backup.path, 1)
            let session = CaptureSession()
            session.beginStageSessionForTest()
            if let saved { setenv(key, saved, 1) } else { unsetenv(key) }
            let staging = LiveCaptureProcessor.stagingDir(for: session)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let config = SessionProcessingConfig(
                provider: .gemini, model: stubModel, thinkingLevel: .low, apiKey: "",
                taggingMode: .human, rotationMode: .off, mergeDocuments: merge, outputDirectory: out,
                customOCRPrompt: "", imageScale: 1, tagVocabulary: [], gateway: nil,
                outputImageFile: merge, pdfImageMB: 2, exportedImageMB: 3, textColumns: 1)
            session._recoveryTestBeginLive(config: config, stagingDir: staging)
            for (index, text) in texts.enumerated() {
                LiveCaptureProcessor._recoveryTestOCRStub = reading(text)
                guard let photo = session.ingest(jpeg: jpeg, groupId: group, seq: index + 1,
                                                 type: .document, quality: nil, year: nil, month: nil,
                                                 deviceName: "TestPhone") else { throw CocoaError(.fileWriteUnknown) }
                if index == blockWriteAt {
                    try fm.createDirectory(at: TableCSVExporter.csvURL(for: staging.appendingPathComponent(photo.lastPathComponent)),
                                           withIntermediateDirectories: false)
                }
            }
            session.liveProcessor.segmentResolved(groupId: group)
            try await wait { !session.liveProcessor.staged.isEmpty }
            return (session, staging, out, config)
        }
        func finish(_ proc: LiveCaptureProcessor, in folder: URL) async throws {
            guard let segment = proc.staged.first else { throw CocoaError(.fileReadUnknown) }
            proc.clearFinalizeSummary()
            proc.finalize([.init(id: segment.collectionKey, finalName: folder.lastPathComponent,
                                 existingFolders: [], suggestedFolders: [], chosenExisting: folder,
                                 segmentCount: 1, photoCount: 1)])
            try await wait { !proc.isFinalizing && proc.finalizeSummary != nil }
        }
        func files(_ folder: URL, _ ext: String) -> [URL] {
            ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == ext }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        func csvs(_ folder: URL) -> [String] {
            files(folder, "csv").compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        }
        func matchesPDFs(_ folder: URL) -> Bool {
            let pdfs = Set(files(folder, "pdf").map { TableCSVExporter.csvURL(for: $0).lastPathComponent })
            return files(folder, "csv").allSatisfy { pdfs.contains($0.lastPathComponent) }
        }

        do {
            let separate = try await stage("table-pages", texts: [paper, ink, prose], blockWriteAt: 1)
            let separateProc = separate.session.liveProcessor
            try await finish(separateProc, in: separate.out)
            let warning = separateProc.finalizeSummary ?? ""
            check("Live table CSV: each readable table files beside its numbered PDF and a write collision is named",
                  files(separate.out, "pdf").count == 3 && csvs(separate.out) == [paperCSV]
                    && matchesPDFs(separate.out) && warning.contains("table CSV for 1 output PDF")
                    && warning.contains("000002 table-pages.pdf") && !warning.contains("exported image"))

            let disabled = try await stage("table-disabled", texts: [paper], enabled: false)
            try await finish(disabled.session.liveProcessor, in: disabled.out)
            check("Live table CSV: the disabled setting files a PDF only",
                  files(disabled.out, "pdf").count == 1 && files(disabled.out, "csv").isEmpty)

            let merged = try await stage("table-merged", texts: [paper, ink], merge: true)
            let proc = merged.session.liveProcessor
            check("Live table CSV: only the merged CSV is staged, with rows in page order and one header",
                  files(merged.staging, "pdf").count == 1 && csvs(merged.staging) == [mergedCSV])
            merged.session.manifestWriteOverride = { _, _ in false }
            try await finish(proc, in: merged.out)
            let firstFinish = proc.finalizeSummary?.contains("ledger could not be saved") == true
            merged.session.manifestWriteOverride = nil
            let resumed = LiveCaptureProcessor(session: merged.session)
            resumed._recoveryTestLoadManifest(stagingDir: merged.staging, config: merged.config)
            try await finish(resumed, in: merged.out)
            check("Live table CSV: Finish after a manifest reload accepts the already filed identical CSV",
                  firstFinish && resumed.staged.isEmpty && files(merged.out, "pdf").count == 1
                    && files(merged.out, "jpg").count == 2 && csvs(merged.out) == [mergedCSV]
                    && matchesPDFs(merged.out) && resumed.finalizeSummary?.contains("table CSV") == false)

            let fallback = try await stage("table-merge-fallback", texts: [paper, ink], merge: true)
            let fallbackProc = LiveCaptureProcessor(session: fallback.session)
            guard let mergedPDF = files(fallback.staging, "pdf").first,
                  let photo = fallback.session.photos.first,
                  case .document(var changedSettings) = CollectionSettingsFile.read(in: fallback.out)
            else { throw CocoaError(.fileReadUnknown) }
            changedSettings.collection.set(.exportTablesAsCSV, .bool(false), source: .setByUser(Date()))
            try CollectionSettingsFile.write(changedSettings, in: fallback.out)
            fallbackProc._recoveryTestLoadManifest(stagingDir: fallback.staging, config: fallback.config)
            try fm.removeItem(at: mergedPDF)
            try fm.createDirectory(at: mergedPDF, withIntermediateDirectories: false)
            fallbackProc.rotationReviewPages = [.init(groupId: group, pageIndex: 0, order: 1,
                                                      sourceURL: photo.url, rotationDegrees: 90)]
            fallbackProc.applyRotationReviewAndFinalize()
            try await wait { fallbackProc.showFinalizeSheet && !fallbackProc.isFinalizing }
            check("Live table CSV: rotation regeneration uses the staged setting and a failed merge removes the superseded CSV",
                  fallbackProc.staged.first?.pdfURLs.count == 2
                    && csvs(fallback.staging) == [paperCSV, inkCSV]
                    && !fm.fileExists(atPath: TableCSVExporter.csvURL(for: mergedPDF).path))
            try await finish(fallbackProc, in: fallback.out)
            check("Live table CSV: a failed merge files each page's own CSV beside that page",
                  files(fallback.out, "pdf").count == 2 && csvs(fallback.out) == [paperCSV, inkCSV]
                    && matchesPDFs(fallback.out))

            let collision = try await stage("table-filing-collision", texts: [paper])
            let collisionProc = collision.session.liveProcessor
            guard let stagedPDF = collisionProc.staged.first?.pdfURLs.first else { throw CocoaError(.fileReadUnknown) }
            let hiddenPDF = tmp.appendingPathComponent("held-collision.pdf")
            try fm.moveItem(at: stagedPDF, to: hiddenPDF)
            // Pin the filing name with a failed PDF attempt, then let another file take the CSV name.
            try await finish(collisionProc, in: collision.out)
            let held = collisionProc.staged.count == 1 && files(collision.out, "csv").isEmpty
            try fm.moveItem(at: hiddenPDF, to: stagedPDF)
            let foreignCSV = "Existing,content\n"
            try foreignCSV.write(to: collision.out.appendingPathComponent("000001 table-filing-collision.csv"),
                                 atomically: true, encoding: .utf8)
            try await finish(collisionProc, in: collision.out)
            let collisionWarning = collisionProc.finalizeSummary ?? ""
            check("Live table CSV: filing a PDF preserves a conflicting destination CSV and leaves the staged CSV recoverable",
                  held && collisionProc.staged.isEmpty && files(collision.out, "pdf").count == 1
                    && csvs(collision.out) == [foreignCSV] && csvs(collision.staging) == [paperCSV]
                    && collisionWarning.contains("could not file 000001 table-filing-collision.csv")
                    && !collisionWarning.contains("exported image"))
            let laterGroup = "after-csv-collision"
            LiveCaptureProcessor._recoveryTestOCRStub = reading(prose)
            guard collision.session.ingest(jpeg: jpeg, groupId: laterGroup, seq: 2,
                                           type: .document, quality: nil, year: nil, month: nil,
                                           deviceName: "TestPhone") != nil else { throw CocoaError(.fileWriteUnknown) }
            collisionProc.segmentResolved(groupId: laterGroup)
            try await wait { collisionProc.staged.contains { $0.groupId == laterGroup } }
            try await finish(collisionProc, in: collision.out)
            check("Live table CSV: a later successful Finish keeps the earlier unfiled CSV in the Backup Folder",
                  files(collision.out, "pdf").count == 2 && csvs(collision.staging) == [paperCSV])

            let retry = try await stage("table-retry", texts: [paper])
            let retryProc = retry.session.liveProcessor
            let beforeRetry = csvs(retry.staging) == [paperCSV]
            LiveCaptureProcessor._recoveryTestOCRStub = reading(prose)
            retryProc.retryFailed(groupIds: [group])
            try await wait { !retryProc.staged.isEmpty }
            let removed = files(retry.staging, "csv").isEmpty
            try await finish(retryProc, in: retry.out)
            check("Live table CSV: a retry that finds no table removes the earlier staged CSV",
                  beforeRetry && removed && files(retry.out, "pdf").count == 1 && files(retry.out, "csv").isEmpty)
        } catch {
            check("Live table CSV scratch contract completed (\(error))", false)
        }
    }

    /// Tests 30-32 of `run()`, moved out whole (W46.rotation-majority-fix): with them inside, type-checking and
    /// lowering that one function took a swift-frontend past the heavy job's 10.8 GB memory limit, so no clean
    /// Processor build finished. Each runs only with a scratch backup root (`ARCHIVEPROC_TEST_BACKUP_ROOT`), as
    /// `run()` checks before calling.
    static func runLateDocumentTests(tmp: URL, stubModel: LLMModel, bitmap: NSBitmapImageRep?,
                                     check: (String, Bool) -> Void) async {
        let fm = FileManager.default
        // --- Test 30 (W40.fix-processor-after-finish-not-processed): a document ended AFTER a Finish that
        // filed everything, in the same app run, must still be processed. That Finish moves the spent staging
        // directory to the Trash and leaves the session live; the next segment's PDF and manifest writes went
        // into the missing folder, so it staged with no output and the next Finish blamed the output folder
        // (owner session iphone-1). Driven through the real ingest → finalizeSegment → finalize path, twice. ---
        do {
            if let testRoot = ProcessInfo.processInfo.environment["ARCHIVEPROC_TEST_BACKUP_ROOT"],
               !testRoot.isEmpty {
                let entries = (try? fm.contentsOfDirectory(at: URL(fileURLWithPath: testRoot),
                                                           includingPropertiesForKeys: nil)) ?? []
                for e in entries where CaptureSession.isSessionIdName(e.lastPathComponent) {
                    try? fm.removeItem(at: e)
                }
            }
            let afOut = tmp.appendingPathComponent("after-finish-out", isDirectory: true)
            // Distinctively named, not `_processed`, so the reclaimed folder can be taken back out of the Trash.
            let afStaging = tmp.appendingPathComponent(
                "APStaging-afterfinish-\(String(UUID().uuidString.prefix(8)))", isDirectory: true)
            try? fm.createDirectory(at: afStaging, withIntermediateDirectories: true)
            let afSession = CaptureSession()
            LiveCaptureProcessor._recoveryTestOCRStub =
                OCRResult(text: "after finish page", classification: nil, errorMessage: nil, errorCode: nil)
            LiveCaptureProcessor._recoveryTestOCRStarts = []
            LiveCaptureProcessor._recoveryTestOCRTasks = [:]
            afSession._recoveryTestBeginLive(config: SessionProcessingConfig(
                provider: .gemini, model: stubModel, thinkingLevel: .low, apiKey: "",
                taggingMode: .human, rotationMode: .off, mergeDocuments: false,
                outputDirectory: afOut,
                customOCRPrompt: "", imageScale: 1.0, tagVocabulary: [],
                gateway: nil, outputImageFile: false, pdfImageMB: 2.0, exportedImageMB: 3.0, textColumns: 1),
                stagingDir: afStaging)
            let afProc = afSession.liveProcessor
            func afSettle(_ cond: () -> Bool) async -> Bool {
                for _ in 0..<400 { if cond() { return true }; try? await Task.sleep(nanoseconds: 25_000_000) }
                return cond()
            }
            func afFinish(_ gid: String) async -> Bool {
                let key = afProc.staged.first { $0.groupId == gid }?.collectionKey ?? "__unfiled__"
                afProc.finalize([LiveCaptureProcessor.CollectionDraft(
                    id: key, finalName: afOut.lastPathComponent, existingFolders: [], suggestedFolders: [],
                    chosenExisting: afOut, segmentCount: 1, photoCount: 1)])
                return await afSettle { !afProc.isFinalizing && !afProc.staged.contains { $0.groupId == gid } }
            }
            func afOutPDFs() -> Int {
                ((try? fm.contentsOfDirectory(at: afOut, includingPropertiesForKeys: nil)) ?? [])
                    .filter { $0.pathExtension == "pdf" }.count
            }

            // 1. PREMISE: the first document stages and files, and that Finish reclaims the staging folder.
            afSession.ingest(jpeg: Data("first document page".utf8), groupId: "AF1", seq: 1,
                             type: .document, quality: nil, year: nil, month: nil, deviceName: "TestPhone")
            afProc.segmentResolved(groupId: "AF1")
            let af1Staged = await afSettle {
                afProc.staged.first { $0.groupId == "AF1" }?.pdfURLs.isEmpty == false
            }
            let af1Name = afProc.staged.first { $0.groupId == "AF1" }?.placeholderSources?.first?.lastPathComponent
            let af1Filed = af1Staged ? await afFinish("AF1") : false
            let af1Notes = CollectionSettingsFile.runs(in: afOut).first { $0.kind == "liveCapture" }?.pdfLayerLogNotes
            check("Live Capture's filed session record names the source photo and its missing layer",
                  af1Name.map { af1Notes == ["\($0): no searchable text on the image: the image could not be embedded"] } == true)
            check("after-finish premise: the first document filed and its Finish reclaimed the staging folder",
                  af1Staged && af1Filed && afOutPDFs() == 1 && !fm.fileExists(atPath: afStaging.path)
                      && afSession.processingMode == .live)

            // 2. THE FIX: the next document of the same run is processed into a re-created staging folder.
            afSession.ingest(jpeg: Data("second document page".utf8), groupId: "AF2", seq: 2,
                             type: .document, quality: nil, year: nil, month: nil, deviceName: "TestPhone")
            afProc.segmentResolved(groupId: "AF2")
            let af2Staged = await afSettle { afProc.staged.contains { $0.groupId == "AF2" } }
            let af2Record = afProc.staged.first { $0.groupId == "AF2" }
            let af2Manifest = afStaging.appendingPathComponent("staging-manifest.json")
            check("a document ended after a full Finish is processed: its PDF is staged on disk, not failed",
                  af2Staged && af2Record?.pdfURLs.isEmpty == false
                      && af2Record?.pdfURLs.allSatisfy { fm.fileExists(atPath: $0.path) } == true
                      && !afProc.failedGroupIds.contains("AF2")
                      && afProc.statuses.first { $0.id == "AF2" }?.phase != .failed)
            check("...and its staging record is on disk again, so a relaunch could recover it",
                  ((try? Data(contentsOf: af2Manifest)).map { String(decoding: $0, as: UTF8.self) } ?? "")
                      .contains("\"AF2\""))

            // 3. ...and the next Finish files it, with no "could NOT be filed" warning — while a THIRD document
            //    is held mid-processing (finalized, not yet staged). That Finish must keep the staging folder
            //    the held write is about to use, and the held document must then stage onto disk.
            let afGate = TestGate()
            LiveCaptureProcessor._recoveryTestOCRGate = { await afGate.wait() }
            afSession.ingest(jpeg: Data("third document page".utf8), groupId: "AF3", seq: 3,
                             type: .document, quality: nil, year: nil, month: nil, deviceName: "TestPhone")
            LiveCaptureProcessor._recoveryTestOCRGate = nil   // hold THAT page only
            afProc.segmentResolved(groupId: "AF3")
            let af3Parked = await afSettle { afProc.isFinalized("AF3") }
            let af2Filed = af2Staged ? await afFinish("AF2") : false
            check("...and the next Finish files it without a could-not-be-filed warning",
                  af2Filed && afOutPDFs() == 2
                      && afProc.finalizeSummary?.contains("could NOT be filed") == false)
            check("a Finish that files everything keeps the staging folder while a segment is still processing",
                  af3Parked && !afProc.staged.contains { $0.groupId == "AF3" }
                      && fm.fileExists(atPath: afStaging.path)
                      && afProc.finalizeSummary?.contains("still processing") == true)
            afGate.open()
            let af3Staged = await afSettle { afProc.staged.contains { $0.groupId == "AF3" } }
            let af3Record = afProc.staged.first { $0.groupId == "AF3" }
            check("...and that segment then stages its PDF on disk",
                  af3Staged && af3Record?.pdfURLs.isEmpty == false
                      && af3Record?.pdfURLs.allSatisfy { fm.fileExists(atPath: $0.path) } == true)
            // The first Finish's reclaim went to the real Trash (by design); take every copy of this test's
            // uniquely named folder back out. Best-effort: the assertions never depend on it.
            let trash = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
            for item in (try? fm.contentsOfDirectory(atPath: trash.path)) ?? []
            where item.hasPrefix(afStaging.lastPathComponent) {
                try? fm.removeItem(at: trash.appendingPathComponent(item))
            }

            // 4. A segment that was never processed is named as such at Finish; the output folder is not
            //    blamed for it. Armed directly: one staged record with no PDF, as the bug left behind.
            let unOut = tmp.appendingPathComponent("after-finish-unprocessed-out", isDirectory: true)
            let unStaging = tmp.appendingPathComponent("APStaging-unprocessed", isDirectory: true)
            try? fm.createDirectory(at: unStaging, withIntermediateDirectories: true)
            let unProc = LiveCaptureProcessor(session: afSession)
            unProc._recoveryTestArm(stagingDir: unStaging, config: SessionProcessingConfig(
                provider: .gemini, model: stubModel, thinkingLevel: .low, apiKey: "",
                taggingMode: .human, rotationMode: .off, mergeDocuments: false, outputDirectory: unOut,
                customOCRPrompt: "", imageScale: 1.0, tagVocabulary: [],
                gateway: nil, outputImageFile: false, pdfImageMB: 2.0, exportedImageMB: 3.0, textColumns: 1),
                staged: [LiveCaptureProcessor.StagedSegment(
                    groupId: "UN", type: CaptureGroupType.document.rawValue, collectionKey: "UN", order: 0,
                    pdfURLs: [], imageURLs: [], boxLabelText: nil, pagesComplete: true)])
            unProc.finalize([LiveCaptureProcessor.CollectionDraft(
                id: "UN", finalName: unOut.lastPathComponent, existingFolders: [], suggestedFolders: [],
                chosenExisting: unOut, segmentCount: 1, photoCount: 1)])
            _ = await afSettle { !unProc.isFinalizing && unProc.finalizeSummary != nil }
            let unSummary = unProc.finalizeSummary ?? ""
            check("Finish names a never-processed segment instead of pointing at the output folder",
                  unSummary.contains("could NOT be filed because processing produced no complete output")
                      && !unSummary.contains("Check the output folder")
                      && fm.fileExists(atPath: unStaging.path) && unProc.staged.map(\.groupId) == ["UN"])
            func seg(_ pdfs: [URL], complete: Bool?) -> LiveCaptureProcessor.StagedSegment {
                LiveCaptureProcessor.StagedSegment(
                    groupId: UUID().uuidString, type: CaptureGroupType.document.rawValue, collectionKey: "K",
                    order: 0, pdfURLs: pdfs, imageURLs: [], boxLabelText: nil, pagesComplete: complete)
            }
            let somePDF = URL(fileURLWithPath: "/nonexistent/x.pdf")
            check("...and only no-output or incomplete segments count as never processed",
                  LiveCaptureProcessor.keptUnprocessedCount([
                      seg([], complete: true), seg([somePDF], complete: false),
                      seg([somePDF], complete: true), seg([somePDF], complete: nil)]) == 2)

            LiveCaptureProcessor._recoveryTestOCRStub = nil
            LiveCaptureProcessor._recoveryTestOCRStarts = []
            LiveCaptureProcessor._recoveryTestOCRTasks = [:]
        }

        // --- Test 31 (W40.fix-processor-failed-ocr-filed-image-only): a document whose every page FAILED OCR
        // was labelled image-only, left the retry set and was filed with no text (owner session iphone-1, three
        // pages that each failed with Gemini's 402). A failed page is a failure: the document stays failed,
        // retryable and unfiled. A page that was read and has no text is still filed image-only. Both shapes run
        // through the real ingest → finalizeSegment → finalize path. ---
        do {
            if let testRoot = ProcessInfo.processInfo.environment["ARCHIVEPROC_TEST_BACKUP_ROOT"],
               !testRoot.isEmpty {
                let entries = (try? fm.contentsOfDirectory(at: URL(fileURLWithPath: testRoot),
                                                           includingPropertiesForKeys: nil)) ?? []
                for e in entries where CaptureSession.isSessionIdName(e.lastPathComponent) {
                    try? fm.removeItem(at: e)
                }
            }
            // A real, decodable JPEG: an undecodable one would be labelled placeholder-image first.
            let foBitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
                                            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false,
                                            isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0)
            let foJPEG = foBitmap?.representation(using: .jpeg, properties: [:]) ?? Data()
            func foSettle(_ cond: () -> Bool) async -> Bool {
                for _ in 0..<400 { if cond() { return true }; try? await Task.sleep(nanoseconds: 25_000_000) }
                return cond()
            }
            // A three-page document through a fresh session, optionally reopened or retried before Finish.
            func foRun(_ name: String, stub: OCRResult, previousReading: OCRResult? = nil,
                       siblingReading: OCRResult? = nil, resume: Bool = false, retryWith: OCRResult? = nil) async
                -> (proc: LiveCaptureProcessor, sources: [URL], out: URL, staged: Bool, finished: Bool, canRetry: Bool) {
                let out = tmp.appendingPathComponent("failed-ocr-\(name)-out", isDirectory: true)
                let staging = tmp.appendingPathComponent(
                    "APStaging-failedocr-\(name)-\(String(UUID().uuidString.prefix(8)))", isDirectory: true)
                try? fm.createDirectory(at: staging, withIntermediateDirectories: true)
                let backup = tmp.appendingPathComponent("failed-ocr-\(name)-backup", isDirectory: true)
                func loadSession() -> CaptureSession {
                    let key = "ARCHIVEPROC_TEST_BACKUP_ROOT"
                    let savedRoot = ProcessInfo.processInfo.environment[key]
                    setenv(key, backup.path, 1)
                    defer {
                        if let savedRoot { setenv(key, savedRoot, 1) }
                        else { unsetenv(key) }
                    }
                    return CaptureSession()
                }
                let session = loadSession()
                defer { withExtendedLifetime(session) {} }
                LiveCaptureProcessor._recoveryTestOCRStub = stub
                LiveCaptureProcessor._recoveryTestOCRStarts = []
                LiveCaptureProcessor._recoveryTestOCRTasks = [:]
                let config = SessionProcessingConfig(
                    provider: .gemini, model: stubModel, thinkingLevel: .low, apiKey: "",
                    taggingMode: .human, rotationMode: .off, mergeDocuments: false, outputDirectory: out,
                    customOCRPrompt: "", imageScale: 1.0, tagVocabulary: [],
                    gateway: nil, outputImageFile: false, pdfImageMB: 2.0, exportedImageMB: 3.0, textColumns: 1)
                session._recoveryTestBeginLive(config: config, stagingDir: staging)
                var proc = session.liveProcessor
                for seq in [1, 2, 3] {
                    LiveCaptureProcessor._recoveryTestOCRStub = seq == 2 ? stub : (siblingReading ?? stub)
                    session.ingest(jpeg: foJPEG, groupId: "FO", seq: seq,
                                   type: .document, quality: nil, year: nil, month: nil, deviceName: "TestPhone")
                }
                proc.segmentResolved(groupId: "FO")
                var staged = await foSettle { proc.staged.contains { $0.groupId == "FO" } }
                let sources = session.photos.filter { $0.groupId == "FO" }.map(\.url)
                if let previousReading {
                    staged = staged && proc.staged.first?.pagesComplete == true
                        && proc.staged.first?.pdfURLs.count == 3
                        && proc._recoveryTestPersistPreviousReading(previousReading, groupId: "FO")
                }
                if previousReading != nil || resume {
                    proc = LiveCaptureProcessor(session: session)
                    proc._recoveryTestResume(stagingDir: staging, config: config)
                }
                let canRetry = proc.statuses.first?.phase == .succeededNoText
                    && SegmentItem.actions(for: .succeededNoText, finalizing: false).contains(.retry)
                if let retryWith {
                    LiveCaptureProcessor._recoveryTestOCRStub = retryWith
                    proc.retryFailed(groupIds: ["FO"])
                    staged = await foSettle { proc.staged.contains { $0.groupId == "FO" } }
                        && staged && proc.statuses.first?.phase == .staged
                }
                let key = proc.staged.first { $0.groupId == "FO" }?.collectionKey ?? "__unfiled__"
                proc.finalize([LiveCaptureProcessor.CollectionDraft(
                    id: key, finalName: out.lastPathComponent, existingFolders: [], suggestedFolders: [],
                    chosenExisting: out, segmentCount: 1, photoCount: 3)])
                let finished = await foSettle { !proc.isFinalizing && proc.finalizeSummary != nil }
                // A Finish that files everything reclaims staging to the real Trash; take this test's copy out.
                let trash = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
                for item in (try? fm.contentsOfDirectory(atPath: trash.path)) ?? []
                where item.hasPrefix(staging.lastPathComponent) {
                    try? fm.removeItem(at: trash.appendingPathComponent(item))
                }
                return (proc, sources, out, staged, finished, canRetry)
            }
            func foOutPDFs(_ out: URL) -> Int {
                ((try? fm.contentsOfDirectory(at: out, includingPropertiesForKeys: nil)) ?? [])
                    .filter { $0.pathExtension == "pdf" }.count
            }

            // 1. THE FIX: every page failed (the session's 402). Failed with the provider's error, offered for
            //    retry, nothing written for it, nothing filed, every source kept.
            let failed = await foRun("402", stub: OCRResult(
                text: nil, classification: nil, errorMessage: "Gemini API error (402): payment required",
                errorCode: "402"))
            let failedStatus = failed.proc.statuses.first { $0.id == "FO" }
            let failedRecord = failed.proc.staged.first { $0.groupId == "FO" }
            check("a document whose every page failed OCR is FAILED with the provider error, in the retry set",
                  failed.staged && failedStatus?.phase == .failed && failedStatus?.failureKind == .provider
                      && failedStatus?.errorCode == "402" && failed.proc.failedGroupIds == ["FO"])
            check("...and Finish files none of it and keeps every source photo",
                  failed.finished && failedRecord?.pdfURLs.isEmpty == true
                      && foOutPDFs(failed.out) == 0 && failed.sources.count == 3
                      && failed.sources.allSatisfy { fm.fileExists(atPath: $0.path) })

            // 1b. W40.fix-processor-failed-ocr-wrapped, end to end: every page a Gemini 500 whose only second reader
            //     answered 402 → failed, nothing filed, every source kept.
            let wrapped = await foRun("wrapped", stub: OCRResult(
                text: nil, classification: nil,
                errorMessage: "Gemini API error (500). Second readers failed too — Anthropic: (402)",
                errorCode: OCRRefusalFallback.exhaustedCode, readingCodes: ["500", "402"]))
            let wrappedStatus = wrapped.proc.statuses.first { $0.id == "FO" }
            check("a document whose pages Gemini 500'd and no second reader read is FAILED and files nothing",
                  wrapped.staged && wrappedStatus?.phase == .failed && wrappedStatus?.failureKind == .provider
                      && wrapped.proc.failedGroupIds == ["FO"] && wrapped.finished && foOutPDFs(wrapped.out) == 0
                      && wrapped.sources.allSatisfy { fm.fileExists(atPath: $0.path) })

            let unread = await OCRCascade.resolve(
                OCRResult(text: nil, classification: nil, errorMessage: "Gemini server error", errorCode: "500"),
                cascade: .off, provider: .gemini, model: stubModel, refusalFallback: true,
                imageURL: tmp, previousText: nil, previousImageURL: nil, customPrompt: nil, imageScale: 1,
                visionSettings: .default, refusalRoutes: [])
            let read = OCRResult(text: "Sibling page transcription", classification: nil, errorMessage: nil, errorCode: nil)
            let imageOnly = await foRun("no-reader", stub: unread, siblingReading: read, resume: true)
            let filedPDFs = ((try? fm.contentsOfDirectory(at: imageOnly.out, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "pdf" }
            let transcripts = filedPDFs.compactMap { PDFDocument(url: $0)?.page(at: 1)?.string }
            let runNotes = CollectionSettingsFile.runs(in: imageOnly.out).first { $0.kind == "liveCapture" }?.pdfLayerLogNotes
            check("a mixed document still offers Retry after reopening and Finish files all three pages",
                  imageOnly.staged && imageOnly.canRetry && imageOnly.finished && filedPDFs.count == 3
                      && imageOnly.proc.failedGroupIds.isEmpty
                      && LiveCaptureProcessor._recoveryTestOCRStarts.count == 3)
            check("the filed PDFs preserve both transcriptions and identify the unread page",
                  transcripts.filter { $0.contains("Sibling page transcription") }.count == 2
                      && transcripts.filter { $0.contains("No text returned by model.") }.count == 1)
            check("only the unread page is reported as image-only in the Finish summary and collection run log",
                  imageOnly.proc.finalizeSummary?.contains("1 page was filed image-only") == true
                      && imageOnly.proc.finalizeSummary?.contains("Improve OCR") == true
                      && runNotes?.first?.contains("1 page was filed image-only") == true
                      && runNotes?.filter { $0.contains(": filed image-only") }.count == 1)

            let retried = await foRun("retried-unread", stub: unread, siblingReading: read, retryWith: read)
            check("Retry before Finish can fill the missing text without filing twice or leaving a stale warning",
                  retried.canRetry && retried.staged && retried.finished && foOutPDFs(retried.out) == 3
                      && retried.proc.finalizeSummary?.contains("filed image-only") == false
                      && LiveCaptureProcessor._recoveryTestOCRStarts.count == 6)

            // W49.proc-request-failure-codes: exercise the real Anthropic error parser. An invalid
            // request on its own and an oversized request from a second reader both got no reading.
            for (status, type, wrapped) in [(400, "invalid_request_error", false), (413, "request_too_large", true)] {
                let body = Data("""
                    {"type":"error","error":{"type":"\(type)","message":"Request rejected"}}
                    """.utf8)
                let parsed = AnthropicClient.parseErrorResponse(data: body, statusCode: status)
                let run = await foRun(type, stub: OCRResult(
                    text: nil, classification: nil, errorMessage: parsed.message,
                    errorCode: wrapped ? OCRRefusalFallback.exhaustedCode : parsed.code,
                    readingCodes: wrapped ? ["500", parsed.code] : nil))
                let row = run.proc.statuses.first { $0.id == "FO" }
                check("Anthropic \(type) keeps the document for Retry and Finish leaves every source photo",
                      parsed.code == type && run.staged && row?.phase == .failed && row?.failureKind == .provider
                          && run.proc.failedGroupIds == ["FO"] && run.finished && foOutPDFs(run.out) == 0
                          && run.sources.count == 3 && run.sources.allSatisfy { fm.fileExists(atPath: $0.path) })
            }

            // 2. UNCHANGED: every page was read and has no text — Apple Vision's answer for a blank verso, which
            //    carries an error code and comes back the same on every retry. Image-only, not failed, filed.
            let empty = await foRun("notext", stub: OCRResult(
                text: nil, classification: nil,
                errorMessage: "Apple Vision found no text meeting the confidence threshold.",
                errorCode: "vision_no_text"))
            check("a document whose pages were read with no text is still filed image-only, not failed",
                  empty.staged && empty.finished && foOutPDFs(empty.out) == 3
                      && empty.proc.failedGroupIds.isEmpty
                      && !empty.proc.statuses.contains { $0.id == "FO" && $0.phase == .failed })

            // Simulate a manifest made when invalid_request_error was treated like no text.
            let resumed = await foRun("previous-classification", stub: OCRResult(
                text: nil, classification: nil, errorMessage: "No text", errorCode: "vision_no_text"),
                previousReading: OCRResult(text: nil, classification: nil, errorMessage: "Request rejected",
                                           errorCode: "invalid_request_error"))
            let resumedRecord = resumed.proc.staged.first { $0.groupId == "FO" }
            check("Finish holds a resumed document whose staged image-only PDFs came from request failures",
                  resumed.staged && resumed.proc.failedGroupIds == ["FO"] && resumed.finished
                      && resumedRecord?.pagesComplete == false && resumedRecord?.pdfURLs.count == 3
                      && resumedRecord?.pdfURLs.allSatisfy { fm.fileExists(atPath: $0.path) } == true
                      && foOutPDFs(resumed.out) == 0 && resumed.sources.count == 3
                      && resumed.sources.allSatisfy { fm.fileExists(atPath: $0.path) }
                      && LiveCaptureProcessor._recoveryTestOCRStarts.count == 3)

            // 3. The predicate both halves share: a request that got no reading fails; a reader's verdict on
            //    the page, any text, or no error at all does not.
            func foFails(_ text: String?, _ message: String?, _ code: String?) -> Bool {
                LiveCaptureProcessor.ocrFailed(OCRResult(text: text, classification: nil,
                                                         errorMessage: message, errorCode: code))
            }
            check("a page fails OCR when the request got no reading: an HTTP status, no code, or a silent CLI",
                  foFails(nil, "x", "402") && foFails("", "x", "503") && foFails(nil, "x", nil)
                      && foFails(nil, "x", "cli_timeout") && foFails(nil, "x", "rate_limit_error")
                      && foFails(nil, "x", "authentication_error"))
            check("...and not when the reader answered: a verdict on the page, any text, or no error",
                  !foFails(nil, "x", "vision_no_text") && !foFails(nil, "x", "SAFETY")
                      && !foFails(nil, "x", "Recitation") && !foFails(nil, "x", "GeminiRefused")
                      && !foFails(nil, "x", "unparsable") && !foFails(nil, "x", "cli_bad_response")
                      && !foFails("read", "x", "402") && !foFails(nil, nil, nil))

            for (httpCode, typedCode) in [("400", "invalid_request_error"), ("413", "request_too_large")] {
                check("bare HTTP \(httpCode) and Anthropic \(typedCode) both fail before reading",
                      foFails(nil, "x", httpCode) && foFails(nil, "x", typedCode))
            }

            // 4. W40.fix-processor-failed-ocr-wrapped — a page no reader read is judged by every reading's code.
            func foWrapped(_ code: String, _ codes: [String]?) -> Bool {
                LiveCaptureProcessor.ocrFailed(OCRResult(text: nil, classification: nil, errorMessage: "x",
                                                         errorCode: code, readingCodes: codes))
            }
            check("a GeminiRefused or CascadeExhausted page that no reader read fails OCR",
                  foWrapped("GeminiRefused", ["500"]) && foWrapped("GeminiRefused", ["500", "402"])
                      && foWrapped("GeminiRefused", ["500", "", "billing_error"])
                      && foWrapped("CascadeExhausted", ["500", "402"]) && foWrapped("CascadeExhausted", ["api_error", ""])
                      && foWrapped("CascadeExhausted", ["400", "request_too_large"]))
            check("...and one with a real refusal or verdict among its readings still files image-only",
                  !foWrapped("GeminiRefused", ["SAFETY", "402"]) && !foWrapped("GeminiRefused", ["Recitation"])
                      && !foWrapped("GeminiRefused", ["SAFETY", "invalid_request_error"])
                      && !foWrapped("CascadeExhausted", ["request_too_large", "length"])
                      && !foWrapped("CascadeExhausted", ["length", "402"]) && !foWrapped("CascadeExhausted", ["500", "length"])
                      && !foWrapped("GeminiRefused", nil) && !foWrapped("CascadeExhausted", []))

            LiveCaptureProcessor._recoveryTestOCRStub = nil
            LiveCaptureProcessor._recoveryTestOCRStarts = []
            LiveCaptureProcessor._recoveryTestOCRTasks = [:]
        }

        // --- Test 32 (W40.fix-processor-live-settings-per-run): a route changed in Settings reaches the NEXT
        // session of the same app run. The snapshot used to be taken once per run, so with the gateway switched
        // on, Retry, Clear, Finish and Start all kept using direct Gemini until a relaunch (owner session
        // iphone-1). `recoveryTestSettings` stands in for Settings; the real ingest → finalize → Clear paths
        // run, and the OCR stub records the route each page would have called. ---
        do {
            let psOut = tmp.appendingPathComponent("per-session-out", isDirectory: true)
            let psStaging = tmp.appendingPathComponent(
                "APStaging-persession-\(String(UUID().uuidString.prefix(8)))", isDirectory: true)
            try? fm.createDirectory(at: psStaging, withIntermediateDirectories: true)
            func psConfig(_ gateway: GatewayConfig?) -> SessionProcessingConfig {
                SessionProcessingConfig(
                    provider: .gemini, model: stubModel, thinkingLevel: .low, apiKey: "",
                    taggingMode: .human, rotationMode: .off, mergeDocuments: false, outputDirectory: psOut,
                    customOCRPrompt: "", imageScale: 1.0, tagVocabulary: [],
                    gateway: gateway, outputImageFile: false, pdfImageMB: 2.0, exportedImageMB: 3.0, textColumns: 1)
            }
            let direct = psConfig(nil)
            let viaGateway = psConfig(GatewayConfig(
                baseURL: "https://gateway.invalid/v1", modelID: "test-gateway-model", displayName: "Test Gateway",
                inputCostPer1M: nil, outputCostPer1M: nil))
            LiveCaptureProcessor._recoveryTestOCRStub =
                OCRResult(text: "per-session page", classification: nil, errorMessage: nil, errorCode: nil)
            LiveCaptureProcessor._recoveryTestOCRStarts = []
            LiveCaptureProcessor._recoveryTestOCRRoutes = []
            LiveCaptureProcessor._recoveryTestOCRTasks = [:]
            let psSession = CaptureSession()
            psSession._recoveryTestBeginLive(config: direct, stagingDir: psStaging)
            let psJPEG = bitmap?.representation(using: .jpeg, properties: [:]) ?? Data()
            let psProc = psSession.liveProcessor
            func psSettle(_ cond: () -> Bool) async -> Bool {
                for _ in 0..<400 { if cond() { return true }; try? await Task.sleep(nanoseconds: 25_000_000) }
                return cond()
            }
            func psIngest(_ gid: String, _ seq: Int) {
                // A real JPEG: a placeholder page keeps its source photo (W23.h5), and a kept photo is a session
                // that is not empty, so Finish would rightly keep the snapshot.
                psSession.ingest(jpeg: psJPEG, groupId: gid, seq: seq,
                                 type: .document, quality: nil, year: nil, month: nil, deviceName: "TestPhone")
                psProc.segmentResolved(groupId: gid)
            }
            func psFinish(_ gid: String) async -> Bool {
                guard await psSettle({ psProc.staged.first { $0.groupId == gid }?.pdfURLs.isEmpty == false })
                else { return false }
                let key = psProc.staged.first { $0.groupId == gid }?.collectionKey ?? "__unfiled__"
                psProc.finalize([LiveCaptureProcessor.CollectionDraft(
                    id: key, finalName: psOut.lastPathComponent, existingFolders: [], suggestedFolders: [],
                    chosenExisting: psOut, segmentCount: 1, photoCount: 1)])
                return await psSettle { !psProc.isFinalizing && !psProc.staged.contains { $0.groupId == gid } }
            }
            let directRoute = direct.retryBackendDescription
            let gatewayRoute = viaGateway.retryBackendDescription

            // 1. Session one runs on the route it started with, and its Finish releases the snapshot.
            psIngest("PS1", 1)
            let ps1Filed = await psFinish("PS1")
            check("a Finish that empties the session releases its settings snapshot",
                  ps1Filed && psSession.photos.isEmpty && psSession.processingMode == .undecided
                      && psSession.config == nil && !psSession.settingsLocked
                      && LiveCaptureProcessor._recoveryTestOCRRoutes == [directRoute])

            // 2. Settings change between sessions: the next session's first page snapshots it.
            psSession.recoveryTestSettings = viaGateway
            psIngest("PS2", 2)
            check("the next session in the same run uses the route changed in Settings",
                  psSession.processingMode == .live && psSession.config?.gateway?.modelID == "test-gateway-model"
                      && LiveCaptureProcessor._recoveryTestOCRRoutes.last == gatewayRoute
                      && psSession.config?.summary.hasPrefix("Test Gateway · test-gateway-model") == true)

            // 3. A change while that session still holds pages does NOT reach it (the snapshot is deliberate).
            _ = await psSettle { psProc.staged.contains { $0.groupId == "PS2" } }
            psSession.recoveryTestSettings = direct
            psIngest("PS3", 3)
            _ = await psSettle { psProc.staged.contains { $0.groupId == "PS3" } }
            check("a Settings change mid-session does not reach the running session",
                  psSession.config?.gateway != nil
                      && LiveCaptureProcessor._recoveryTestOCRRoutes.suffix(2) == [gatewayRoute, gatewayRoute])

            // 4. Clear ends the session too: the next page takes the route Settings now hold.
            psProc.clearSession()
            let psCleared = psSession.photos.isEmpty && psSession.processingMode == .undecided
                && psSession.config == nil
            psIngest("PS4", 4)
            check("a Clear releases the snapshot and the next session takes the new route",
                  psCleared && psSession.config?.gateway == nil
                      && LiveCaptureProcessor._recoveryTestOCRRoutes.last == directRoute)

            // 5. A Clear whose LAST capture-manifest write fails keeps its committed marker, so it must keep
            //    the snapshot too: re-activating would read that committed Clear back in `loadStagingManifest`
            //    and finish it again, Trashing the next page (Tier-2 review of this change). The override fails
            //    only the marker-free write `finishPreparedClear` makes; prepare and commit still land.
            _ = await psSettle { psProc.staged.contains { $0.groupId == "PS4" } }
            psSession.manifestWriteOverride = { data, url in
                guard CaptureSession.decodeManifest(data)?.clearPhase != nil else { return false }
                do { try data.write(to: url, options: .atomic); return true } catch { return false }
            }
            psProc.clearSession()
            psSession.manifestWriteOverride = nil
            check("a Clear whose final manifest write failed keeps the session's snapshot",
                  psSession.photos.isEmpty && psSession.clearPhase == "committed"
                      && psSession.processingMode == .live && psSession.config != nil)

            psProc.clearSession()   // tidy: a second Clear with the writes working completes the transaction
            check("...and a Clear that completes then releases it",
                  psSession.clearPhase == nil && psSession.processingMode == .undecided)
            let trash = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
            for item in (try? fm.contentsOfDirectory(atPath: trash.path)) ?? []
            where item.hasPrefix(psStaging.lastPathComponent) {
                try? fm.removeItem(at: trash.appendingPathComponent(item))
            }
            LiveCaptureProcessor._recoveryTestOCRStub = nil
            LiveCaptureProcessor._recoveryTestOCRStarts = []
            LiveCaptureProcessor._recoveryTestOCRRoutes = []
            LiveCaptureProcessor._recoveryTestOCRTasks = [:]
        }
    }
}

#endif
