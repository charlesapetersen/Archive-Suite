import ArchiveCore
import CoreGraphics
import Foundation
import ImageIO
import os
import ProcessorCore
import UniformTypeIdentifiers
import XCTest

@MainActor
final class MigrationWizardModelTests: XCTestCase {
    private func makeScratchRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("migration-wizard-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func writePNG(to url: URL, gray: CGFloat = 0.85) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 64, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        ctx.setFillColor(CGColor(gray: gray, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 80))
        let img = try XCTUnwrap(ctx.makeImage())
        let dst = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dst, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dst))
    }

    // MARK: - Preset Detection

    func testPresetDetectionCoversAllSupportedExports() throws {
        let root = try makeScratchRoot()
        let source = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)

        // Folder-only
        XCTAssertEqual(MigrationWizardPresetDetector.detect(sourceFolder: source, metadataFile: nil).preset, .folder)

        // Zotero CSV
        let zotero = root.appendingPathComponent("zotero.csv")
        try Data("Title,Author,File Attachments\nLetter,Jane,a.pdf\n".utf8).write(to: zotero)
        let zoteroResult = MigrationWizardPresetDetector.detect(sourceFolder: source, metadataFile: zotero)
        XCTAssertEqual(zoteroResult.preset, .zotero)
        XCTAssertNotNil(zoteroResult.note)

        // Generic CSV -> spreadsheet
        let sheet = root.appendingPathComponent("register.csv")
        try Data("Title,Date,Folder\nLedger,1892,Box1\n".utf8).write(to: sheet)
        XCTAssertEqual(MigrationWizardPresetDetector.detect(sourceFolder: source, metadataFile: sheet).preset, .spreadsheet)

        // Tropy JSON-LD
        let tropy = root.appendingPathComponent("project.jsonld")
        try Data("{\"@graph\":[]}".utf8).write(to: tropy)
        XCTAssertEqual(MigrationWizardPresetDetector.detect(sourceFolder: source, metadataFile: tropy).preset, .tropy)

        // DEVONthink marker
        try Data("dt".utf8).write(to: source.appendingPathComponent(".DEVONtech_storage"))
        XCTAssertEqual(MigrationWizardPresetDetector.detect(sourceFolder: source, metadataFile: nil).preset, .devonthink)
        let overview = root.appendingPathComponent("overview.tsv")
        try Data("Name\tPath\nDoc\ta.pdf\n".utf8).write(to: overview)
        XCTAssertEqual(MigrationWizardPresetDetector.detect(sourceFolder: source, metadataFile: overview).preset, .devonthink)
    }

    // MARK: - Read-Only & Non-Overlapping Path Guard

    func testDestinationGuardEnforcesReadOnlySourceAndDisjointTrees() throws {
        let root = try makeScratchRoot()
        let source = root.appendingPathComponent("source", isDirectory: true)
        let originals = root.appendingPathComponent("originals", isDirectory: true)
        let state = root.appendingPathComponent("state", isDirectory: true)
        let meta = root.appendingPathComponent("register.csv")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        try Data("a,b\n".utf8).write(to: meta)

        // Same as source
        XCTAssertFalse(MigrationWizardPathGuard.validateDestination(source, source: source, originals: originals, metadataFile: meta, stateDirectory: state).isValid)
        // Inside source
        let insideSource = source.appendingPathComponent("derived", isDirectory: true)
        XCTAssertFalse(MigrationWizardPathGuard.validateDestination(insideSource, source: source, originals: originals, metadataFile: meta, stateDirectory: state).isValid)
        // Parent of source (contains source & metadata)
        XCTAssertFalse(MigrationWizardPathGuard.validateDestination(root, source: source, originals: originals, metadataFile: meta, stateDirectory: state).isValid)
        // Inside originals
        XCTAssertFalse(MigrationWizardPathGuard.validateDestination(originals.appendingPathComponent("out"), source: source, originals: originals, metadataFile: meta, stateDirectory: state).isValid)
        // Inside state
        XCTAssertFalse(MigrationWizardPathGuard.validateDestination(state.appendingPathComponent("out"), source: source, originals: originals, metadataFile: meta, stateDirectory: state).isValid)
        // Disjoint sibling destination (not yet created on disk)
        let cleanDest = root.appendingPathComponent("derived-archive", isDirectory: true)
        XCTAssertTrue(MigrationWizardPathGuard.validateDestination(cleanDest, source: source, originals: originals, metadataFile: meta, stateDirectory: state).isValid)
    }

    // MARK: - Full Wizard Flow (Scan -> Mapping & Triage -> Filing & Receipt -> OCR Handoff)

    func testEndToEndWizardFlowWithSpreadsheetMappingAndOCRHandoff() async throws {
        let root = try makeScratchRoot()
        let source = root.appendingPathComponent("source", isDirectory: true)
        let albumA = source.appendingPathComponent("Box 1/Album A", isDirectory: true)
        let albumB = source.appendingPathComponent("Box 1/Album B", isDirectory: true)
        let img1 = albumA.appendingPathComponent("scan01.png")
        let img2 = albumA.appendingPathComponent("scan02.png")
        let img3 = albumB.appendingPathComponent("scan01.png")
        try writePNG(to: img1, gray: 0.9)
        try writePNG(to: img2, gray: 0.7)
        try writePNG(to: img3, gray: 0.5)
        let originalBytes1 = try Data(contentsOf: img1)
        let originalBytes2 = try Data(contentsOf: img2)

        let register = root.appendingPathComponent("register.csv")
        let csv = """
        Folder path,Title,Date,Notes
        Box 1/Album A,Harbor Ledger,1898-04,Verified
        Box 1/Album B,Port Receipts,1899,Secondary
        """
        try Data(csv.utf8).write(to: register)

        var handedOffFolders: [URL] = []
        let stateRoot = root.appendingPathComponent("wizard-state", isDirectory: true)
        let model = MigrationWizardModel(
            stateRootURL: stateRoot,
            preparePDF: { _, _ in
                XCTFail("Image-only staging should not invoke PDF preparer")
                return Data()
            },
            handoffHandler: { folders in
                handedOffFolders = folders
                return .sent(count: folders.count, message: "Sent \(folders.count) folder to Process Files.")
            }
        )

        // Step 1: Source & Metadata
        XCTAssertEqual(model.step, .source)
        XCTAssertFalse(model.canScan)
        model.selectSourceFolder(source)
        model.selectMetadataFile(register)
        XCTAssertEqual(model.preset, .spreadsheet)
        XCTAssertTrue(model.canScan)

        await model.scanAndPropose()
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.step, .mappingAndReview)
        XCTAssertEqual(model.review?.plan.entries.count, 2)
        XCTAssertEqual(model.imageMode, .stage)

        // Step 2: Visual column mapping edit + refresh preview
        XCTAssertTrue(model.columnRules.contains(where: { $0.field == "title" }))
        model.addColumnRule()
        if let lastID = model.columnRules.last?.id {
            model.removeColumnRule(id: lastID)
        }
        await model.refreshPreviewWithCurrentMapping()
        XCTAssertNil(model.errorMessage)

        // Triage: Approve Album A, Skip Album B
        let entries = try XCTUnwrap(model.review?.plan.entries)
        let entryA = try XCTUnwrap(entries.first(where: { $0.sourceKey == "Box 1/Album A" }))
        let entryB = try XCTUnwrap(entries.first(where: { $0.sourceKey == "Box 1/Album B" }))
        XCTAssertEqual(entryA.documentFields["title"]?.value.display, "Harbor Ledger")
        XCTAssertEqual(entryA.documentFields["documentDate"]?.value.display, "1898-04")

        model.setDecision(.accept, for: entryA.id)
        model.setDecision(.skip, for: entryB.id)
        model.notes[entryA.id] = "Approved for OCR"
        XCTAssertEqual(model.approvedCount, 1)
        XCTAssertEqual(model.skippedCount, 1)
        XCTAssertEqual(model.needsCheckCount, 0)
        XCTAssertTrue(model.canProceedToDestination)

        await model.commitReviewAndContinue()
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.step, .destinationAndFiling)

        // Step 3: Destination guard rejects overlapping source, accepts separate destination
        model.selectDestinationFolder(source)
        XCTAssertFalse(model.canStartFiling)
        XCTAssertFalse(model.destinationValidation.isValid)

        let destination = root.appendingPathComponent("derived-archive", isDirectory: true)
        model.selectDestinationFolder(destination)
        XCTAssertTrue(model.destinationValidation.isValid)
        XCTAssertTrue(model.canStartFiling)

        await model.fileApprovedCopies()
        XCTAssertNil(model.errorMessage)
        let result = try XCTUnwrap(model.filingResult)
        XCTAssertEqual(result.processorIntakeFolders.count, 1)
        XCTAssertFalse(model.receiptText.isEmpty)
        XCTAssertEqual(model.stagedIntakeSummaries.count, 1)
        XCTAssertEqual(model.stagedIntakeSummaries.first?.pageCount, 2)

        // Source remained strictly read-only
        XCTAssertEqual(try Data(contentsOf: img1), originalBytes1)
        XCTAssertEqual(try Data(contentsOf: img2), originalBytes2)

        // Step 4: OCR Queue Handoff
        model.continueToHandoff()
        XCTAssertEqual(model.step, .handoff)
        await model.handoffToOCRQueue()
        XCTAssertEqual(handedOffFolders, result.processorIntakeFolders)
        if case .sent(let count, _) = model.handoffStatus {
            XCTAssertEqual(count, 1)
        } else {
            XCTFail("Expected .sent handoff status, got \(String(describing: model.handoffStatus))")
        }

        // Verify staged folder has valid migration-intake.json readable by ArchiveCore
        let intake = try XCTUnwrap(MigrationIntake.read(in: result.processorIntakeFolders[0]))
        XCTAssertEqual(intake.pages.count, 2)
        XCTAssertEqual(intake.documentFields["title"]?.value.display, "Harbor Ledger")
    }

    func testBackNavigationAndReset() throws {
        let root = try makeScratchRoot()
        let model = MigrationWizardModel(
            stateRootURL: root.appendingPathComponent("state"),
            preparePDF: { data, _ in data },
            handoffHandler: { _ in .sent(count: 0, message: "") }
        )
        model.step = .mappingAndReview
        model.goBack()
        XCTAssertEqual(model.step, .source)

        model.selectSourceFolder(root)
        model.resetForNewMigration()
        XCTAssertNil(model.sourceFolder)
        XCTAssertEqual(model.step, .source)
    }

    func testReopeningInterruptedFilingRestoresApprovedReviewAndDestination() async throws {
        let root = try makeScratchRoot()
        let source = root.appendingPathComponent("source", isDirectory: true)
        try writePNG(to: source.appendingPathComponent("A/scan.png"))
        try writePNG(to: source.appendingPathComponent("B/scan.png"), gray: 0.6)
        try writePNG(to: source.appendingPathComponent("C/scan.png"), gray: 0.4)
        let destination = root.appendingPathComponent("derived", isDirectory: true)
        let stateRoot = root.appendingPathComponent("state", isDirectory: true)

        func interruptFiling() async throws -> (URL, MigrationArtifacts.Review, String, Data) {
            let preparationCount = OSAllocatedUnfairLock(initialState: 0)
            let model = MigrationWizardModel(
                stateRootURL: stateRoot,
                preparePDF: { bytes, identity in
                    let count = preparationCount.withLock { count in
                        count += 1
                        return count
                    }
                    if count == 2 { throw CancellationError() }
                    return try Self.addIdentity(to: bytes, identity: identity)
                },
                handoffHandler: { _ in .sent(count: 0, message: "") }
            )
            model.selectSourceFolder(source)
            model.setImageMode(.wrap)
            await model.scanAndPropose()
            let entries = try XCTUnwrap(model.review?.plan.entries)
            let first = try XCTUnwrap(entries.first { $0.sourceKey == "A" })
            let skipped = try XCTUnwrap(entries.first { $0.sourceKey == "C" })
            model.approveAllReady()
            model.setDecision(.skip, for: skipped.id)
            model.notes[first.id] = "Keep the reviewed date."
            await model.commitReviewAndContinue()
            model.selectDestinationFolder(destination)
            await model.fileApprovedCopies()
            XCTAssertTrue(model.wasInterrupted)
            XCTAssertTrue(model.canStartFiling, "Resume Filing is still available in the original wizard.")
            XCTAssertNil(model.filingResult)
            let state = try XCTUnwrap(model.stateDirectoryURL)
            XCTAssertTrue(FileManager.default.fileExists(atPath: state.appendingPathComponent(MigrationImport.ledgerName).path))
            let approved = try XCTUnwrap(model.approvedReview)
            let firstTarget = try XCTUnwrap(first.target)
            let firstOutput = destination.appendingPathComponent(firstTarget)
            XCTAssertEqual(try filedPDFPaths(in: destination), [firstTarget])
            return (state, approved, firstTarget, try Data(contentsOf: firstOutput))
        }

        // Returning from this scope discards the original model. The next wizard has only the saved files.
        let (state, approved, firstTarget, firstBytes) = try await interruptFiling()
        let firstOutput = destination.appendingPathComponent(firstTarget)
        let ledgerURL = state.appendingPathComponent(MigrationImport.ledgerName)
        let ledgerBeforeReopen = try Data(contentsOf: ledgerURL)
        let retryPreparations = OSAllocatedUnfairLock(initialState: 0)
        let reopened = MigrationWizardModel(
            stateRootURL: stateRoot,
            preparePDF: { bytes, identity in
                retryPreparations.withLock { $0 += 1 }
                return try Self.addIdentity(to: bytes, identity: identity)
            },
            handoffHandler: { _ in .sent(count: 0, message: "") }
        )
        XCTAssertEqual(reopened.step, .source)
        await reopened.findInterruptedFilings()
        XCTAssertEqual(reopened.interruptedFilings.count, 1)
        let saved = try XCTUnwrap(reopened.interruptedFilings.first)
        await reopened.reopenInterruptedFiling(saved)

        XCTAssertEqual(reopened.step, .destinationAndFiling)
        XCTAssertEqual(reopened.stateDirectoryURL?.resolvingSymlinksInPath(), state.resolvingSymlinksInPath())
        XCTAssertEqual(reopened.approvedReview?.manifest, approved.manifest)
        XCTAssertEqual(reopened.destinationFolder?.resolvingSymlinksInPath(), destination.resolvingSymlinksInPath())
        XCTAssertTrue(reopened.isDestinationLocked)
        XCTAssertTrue(reopened.canStartFiling)
        XCTAssertTrue(reopened.wasInterrupted)
        XCTAssertEqual(reopened.imageMode, .wrap)
        XCTAssertEqual(reopened.skippedCount, 1)
        XCTAssertTrue(reopened.notes.values.contains("Keep the reviewed date."))
        XCTAssertEqual(try Data(contentsOf: ledgerURL), ledgerBeforeReopen)
        XCTAssertEqual(try filedPDFPaths(in: destination), [firstTarget])

        reopened.selectDestinationFolder(root.appendingPathComponent("other"))
        XCTAssertEqual(reopened.destinationFolder?.resolvingSymlinksInPath(), destination.resolvingSymlinksInPath())
        reopened.goBack()
        XCTAssertEqual(reopened.step, .destinationAndFiling)

        // A replacement folder at the saved path must not be used as the original destination.
        let displaced = root.appendingPathComponent("displaced", isDirectory: true)
        let files = FileManager.default
        try files.moveItem(at: destination, to: displaced)
        try files.createDirectory(at: destination, withIntermediateDirectories: false)
        await reopened.fileApprovedCopies()
        XCTAssertNotNil(reopened.errorMessage)
        XCTAssertTrue(try files.contentsOfDirectory(atPath: destination.path).isEmpty)
        try files.removeItem(at: destination)
        try files.moveItem(at: displaced, to: destination)

        await reopened.fileApprovedCopies()
        XCTAssertNil(reopened.errorMessage)
        let result = try XCTUnwrap(reopened.filingResult)
        XCTAssertEqual(result.filedPDFs.count, 2)
        XCTAssertNotNil(result.receipt)
        let approvedTargets = approved.plan.entries.filter { $0.decision == .accept }.compactMap(\.target)
        XCTAssertEqual(try filedPDFPaths(in: destination), approvedTargets.sorted())
        XCTAssertEqual(try Data(contentsOf: firstOutput), firstBytes)
        XCTAssertEqual(retryPreparations.withLock { $0 }, 1)

        reopened.resetForNewMigration()
        await reopened.findInterruptedFilings()
        XCTAssertTrue(reopened.interruptedFilings.isEmpty, "A completed job has a receipt and is no longer interrupted.")
    }

    private func filedPDFPaths(in directory: URL) throws -> [String] {
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(atPath: directory.path))
        return enumerator.compactMap { $0 as? String }
            .filter { ($0 as NSString).pathExtension == "pdf" }
            .sorted()
    }

    private nonisolated static func addIdentity(to bytes: Data, identity: CataloguePDFIdentity) throws -> Data {
        let source = try XCTUnwrap(CGDataProvider(data: bytes as CFData).flatMap(CGPDFDocument.init))
        let output = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: output as CFMutableData))
        let page = try XCTUnwrap(source.page(at: 1))
        var bounds = page.getBoxRect(.mediaBox)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        let xmp = Data("""
            <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"></rdf:RDF>
            """.utf8)
        context.addDocumentMetadata(try XCTUnwrap(identity.adding(to: xmp)) as CFData)
        context.beginPDFPage(nil)
        context.drawPDFPage(page)
        context.endPDFPage()
        context.closePDF()
        return output as Data
    }

    // MARK: - Codex Review Regression Tests

    func testScanRefusesStateRootOverlapBeforeCreatingDirectory() async throws {
        let root = try makeScratchRoot()
        let source = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        // State root lives inside source (overlapping!)
        let overlappingStateRoot = source.appendingPathComponent("nested-state", isDirectory: true)

        let model = MigrationWizardModel(
            stateRootURL: overlappingStateRoot,
            preparePDF: { data, _ in data },
            handoffHandler: { _ in .sent(count: 0, message: "") }
        )
        model.selectSourceFolder(source)
        await model.scanAndPropose()

        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.step, .source)
        XCTAssertFalse(model.isBusy)
        // Must NOT have created nested-state inside source!
        XCTAssertFalse(FileManager.default.fileExists(atPath: overlappingStateRoot.path))
    }

    func testUnappliedMappingChangesBlockContinueUntilPreviewUpdated() async throws {
        let root = try makeScratchRoot()
        let source = root.appendingPathComponent("source", isDirectory: true)
        try writePNG(to: source.appendingPathComponent("Box 1/Album A/scan01.png"))
        let register = root.appendingPathComponent("register.csv")
        try Data("Folder path,Title,Date\nBox 1/Album A,Harbor Ledger,1898-04\n".utf8).write(to: register)

        let model = MigrationWizardModel(
            stateRootURL: root.appendingPathComponent("state"),
            preparePDF: { data, _ in data },
            handoffHandler: { _ in .sent(count: 0, message: "") }
        )
        model.selectSourceFolder(source)
        model.selectMetadataFile(register)
        await model.scanAndPropose()

        model.approveAllReady()
        XCTAssertFalse(model.hasUnappliedMappingChanges)
        XCTAssertTrue(model.canProceedToDestination)

        // Mutating a mapping control marks unapplied changes and blocks Continue
        model.setJoinMatchBy(.filename)
        XCTAssertTrue(model.hasUnappliedMappingChanges)
        XCTAssertFalse(model.canProceedToDestination)

        // Refreshing preview clears the flag and re-enables Continue
        await model.refreshPreviewWithCurrentMapping()
        XCTAssertFalse(model.hasUnappliedMappingChanges)
        XCTAssertTrue(model.canProceedToDestination)
    }

    func testCompletedFilingLocksDestinationAndBlocksDuplicateHandoff() async throws {
        let root = try makeScratchRoot()
        let source = root.appendingPathComponent("source", isDirectory: true)
        try writePNG(to: source.appendingPathComponent("Album/scan01.png"))

        var handoffCalls = 0
        let model = MigrationWizardModel(
            stateRootURL: root.appendingPathComponent("state"),
            preparePDF: { data, _ in data },
            handoffHandler: { folders in
                handoffCalls += 1
                return .sent(count: folders.count, message: "Sent")
            }
        )
        model.selectSourceFolder(source)
        await model.scanAndPropose()
        model.approveAllReady()
        await model.commitReviewAndContinue()

        let dest1 = root.appendingPathComponent("dest-1", isDirectory: true)
        let dest2 = root.appendingPathComponent("dest-2", isDirectory: true)
        model.selectDestinationFolder(dest1)
        await model.fileApprovedCopies()

        XCTAssertTrue(model.isDestinationLocked)
        XCTAssertFalse(model.isBusy)

        // Changing destination or going back to Step 2 is blocked once locked
        model.selectDestinationFolder(dest2)
        XCTAssertEqual(model.destinationFolder, dest1)
        XCTAssertNotNil(model.errorMessage)
        model.goBack()
        XCTAssertEqual(model.step, .destinationAndFiling)

        // Handoff runs once and ignores duplicate clicks
        model.continueToHandoff()
        await model.handoffToOCRQueue()
        XCTAssertTrue(model.hasCompletedHandoff)
        await model.handoffToOCRQueue()
        XCTAssertEqual(handoffCalls, 1)
    }

    func testBackgroundPresetDetectionRefinesZoteroCSVOffMainActor() async throws {
        let root = try makeScratchRoot()
        let source = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let zotero = root.appendingPathComponent("zotero.csv")
        try Data("Title,Author,File Attachments\nLetter,Jane,a.pdf\n".utf8).write(to: zotero)

        let model = MigrationWizardModel(
            stateRootURL: root.appendingPathComponent("state"),
            preparePDF: { data, _ in data },
            handoffHandler: { _ in .sent(count: 0, message: "") }
        )
        model.selectSourceFolder(source)
        model.selectMetadataFile(zotero)
        await model.waitForPresetDetection()
        XCTAssertEqual(model.preset, .zotero)
        XCTAssertNotNil(model.detectedPresetNote)
    }
}
