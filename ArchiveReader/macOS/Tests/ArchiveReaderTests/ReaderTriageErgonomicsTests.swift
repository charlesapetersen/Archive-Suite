import AppKit
import XCTest
@testable import ArchiveReader

@MainActor
final class ReaderTriageErgonomicsTests: XCTestCase {
    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ReaderTriage-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testOrdinaryOpenRestoresPersistedPairAndScrollButExplicitPageWins() throws {
        let directory = try scratch()
        let database = directory.appendingPathComponent("library.sqlite")
        let url = directory.appendingPathComponent("merged.pdf")
        XCTAssertTrue(TestPDFBuilder.write(pages: ["First scan", "First OCR", "Second scan", "Second OCR"], to: url))
        let selection = DocumentSelection(filePaths: [url.path])
        let store = PageTurnStore(url: database)
        let first = DocumentViewerModel(pageTurns: store)
        first.load(selection)
        first.next()
        XCTAssertEqual(first.pair, 1)
        let viewport = PDFPaneController.Viewport(centre: CGPoint(x: 0.4, y: 0.8), size: CGSize(width: 310, height: 400))
        first.leftController.seedReadingViewport(viewport, for: first.imagePositionKey)
        first.rightController.seedReadingViewport(viewport, for: first.textPositionKey)
        first.recordReadingPlace()
        store.flush()

        let reopened = PageTurnStore(url: database)
        let viewer = DocumentViewerModel(pageTurns: reopened)
        viewer.load(selection)
        XCTAssertEqual(viewer.pair, 1)
        XCTAssertEqual(viewer.imagePositionKey.flatMap(viewer.leftController.rememberedPosition), viewport)
        XCTAssertEqual(viewer.textPositionKey.flatMap(viewer.rightController.rememberedPosition), viewport)
        XCTAssertEqual(reopened.recentlyOpened.map(\.path), [url.path])

        let preview = DocumentViewerModel(persists: false, pageTurns: reopened)
        preview.load(selection)
        XCTAssertEqual(preview.pair, 0)
        let stamp = try XCTUnwrap(PreviewImagePrefetcher.FileStamp.of(url.path))
        XCTAssertEqual(reopened.readingPlace(path: url.path, stamp: stamp)?.pair, 1)

        let linked = DocumentViewerModel(pageTurns: reopened)
        linked.load(DocumentSelection(filePaths: [url.path], initialPage: 1))
        linked.goToPDFPage(1)
        XCTAssertEqual(linked.pair, 0)
    }

    func testRecentDocumentsDeduplicateAndResumeRejectsReplacement() throws {
        let directory = try scratch()
        let store = PageTurnStore(url: directory.appendingPathComponent("library.sqlite"))
        let first = directory.appendingPathComponent("first.pdf")
        let second = directory.appendingPathComponent("second.pdf")
        try Data([1]).write(to: first)
        try Data([2]).write(to: second)
        let stamp = try XCTUnwrap(PreviewImagePrefetcher.FileStamp.of(first.path))
        store.noteOpened(path: first.path, stamp: stamp, at: Date(timeIntervalSince1970: 1))
        store.noteOpened(path: second.path, stamp: try XCTUnwrap(PreviewImagePrefetcher.FileStamp.of(second.path)),
                         at: Date(timeIntervalSince1970: 2))
        store.noteOpened(path: first.path, stamp: stamp, at: Date(timeIntervalSince1970: 3))
        store.rememberReadingPlace(.init(pair: 5), path: first.path, stamp: stamp)
        store.flush()
        let reopened = PageTurnStore(url: directory.appendingPathComponent("library.sqlite"))
        XCTAssertEqual(reopened.recentlyOpened.map(\.path), [first.path, second.path])
        XCTAssertEqual(reopened.readingPlace(path: first.path, stamp: stamp)?.pair, 5)
        try Data([1, 2, 3]).write(to: first, options: .atomic)
        let replacement = try XCTUnwrap(PreviewImagePrefetcher.FileStamp.of(first.path))
        XCTAssertNil(reopened.readingPlace(path: first.path, stamp: replacement))
        XCTAssertTrue(RecentReaderDocuments.canOpen(first.path, root: directory))
        XCTAssertFalse(RecentReaderDocuments.canOpen(first.path, root: directory.appendingPathComponent("other")))
        try FileManager.default.removeItem(at: first)
        XCTAssertFalse(RecentReaderDocuments.canOpen(first.path, root: directory))
    }

    func testReturnIgnoresModifiedKeysAndOtherKeys() throws {
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                           windowNumber: 0, context: nil, characters: "\r",
                                           charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: code))
        }
        XCTAssertTrue(try ContextMenuTableView.isUnmodifiedReturn(key(36)))
        XCTAssertFalse(try ContextMenuTableView.isUnmodifiedReturn(key(36, .command)))
        XCTAssertFalse(try ContextMenuTableView.isUnmodifiedReturn(key(36, .shift)))
        XCTAssertFalse(try ContextMenuTableView.isUnmodifiedReturn(key(76)))
    }

    func testPruningPreservesUndoRedoAndGroupsSpanningSegments() throws {
        let directory = try scratch()
        let archive = directory.appendingPathComponent("archive")
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        let ledger = AuditLedger(fileURL: directory.appendingPathComponent("audit-ledger.jsonl"))
        ledger.segmentByteLimit = 1
        let target = archive.appendingPathComponent("document.pdf")
        func append(_ group: UUID = UUID(), op: AuditLedger.Operation = .apply, undoing: UUID? = nil) {
            var line = AuditLedger.marker(op, group: group)
            line.path = target.path
            line.undoes = undoing
            XCTAssertTrue(ledger.append(line))
        }
        func appendComplete(_ group: UUID = UUID()) {
            append(group)
            XCTAssertTrue(ledger.append(AuditLedger.marker(.actionDone, group: group)))
        }
        for _ in 0..<4 { appendComplete() }
        for _ in 0..<99 { appendComplete() }
        let spanning = UUID()
        XCTAssertTrue(ledger.append(AuditLedger.marker(.actionIntent, group: spanning)))
        append(spanning)
        append(spanning)
        XCTAssertTrue(ledger.append(AuditLedger.marker(.actionDone, group: spanning)))
        let last = UUID()
        appendComplete(last)
        append(op: .undo, undoing: last)
        let undo = ledger.undoGroups(in: archive)
        let redo = ledger.redoGroups(in: archive)
        XCTAssertEqual(undo.last?.count, 2)
        XCTAssertEqual(redo.count, 1)
        XCTAssertEqual(try ledger.pruneClosedSegments(in: [archive]), 8)
        XCTAssertEqual(ledger.undoGroups(in: archive), undo)
        XCTAssertEqual(ledger.redoGroups(in: archive), redo)
        XCTAssertEqual(try ledger.pruneClosedSegments(in: [archive]), 0)
    }

    func testPruningLeavesAnotherArchivesHistoryAndUnreadableSegmentsAlone() throws {
        let directory = try scratch()
        let archive = directory.appendingPathComponent("archive")
        let other = directory.appendingPathComponent("other")
        for root in [archive, other] {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }
        let ledger = AuditLedger(fileURL: directory.appendingPathComponent("audit-ledger.jsonl"))
        ledger.segmentByteLimit = 1
        for i in 0...105 {
            var entry = AuditLedger.marker(.apply, group: UUID())
            entry.path = (i == 0 ? other : archive).appendingPathComponent("file.pdf").path
            XCTAssertTrue(ledger.append(entry))
        }
        let oldest = try XCTUnwrap(AuditLedger.segments(of: ledger.fileURL).first?.url)
        XCTAssertEqual(try ledger.pruneClosedSegments(in: [archive]), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldest.path))
        try Data("torn".utf8).write(to: oldest)
        XCTAssertThrowsError(try ledger.pruneClosedSegments(in: [archive]))
        XCTAssertEqual(try Data(contentsOf: oldest), Data("torn".utf8))
    }
    func testPruningKeepsTheUndoWindowOfANestedArchive() throws {
        let directory = try scratch()
        let archive = directory.appendingPathComponent("archive")
        let nested = archive.appendingPathComponent("box")
        let another = archive.appendingPathComponent("other-box")
        for folder in [nested, another] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let ledger = AuditLedger(fileURL: directory.appendingPathComponent("audit-ledger.jsonl"))
        ledger.segmentByteLimit = 1
        for i in 0...105 {
            var entry = AuditLedger.marker(.apply, group: UUID())
            entry.path = (i == 0 ? nested : another).appendingPathComponent("file.pdf").path
            XCTAssertTrue(ledger.append(entry))
            XCTAssertTrue(ledger.append(AuditLedger.marker(.actionDone, group: entry.group)))
        }
        XCTAssertEqual(ledger.undoGroups(in: nested).count, 1)
        XCTAssertEqual(try ledger.pruneClosedSegments(in: [archive]), 0)
        XCTAssertEqual(ledger.undoGroups(in: nested).count, 1)
    }

}
