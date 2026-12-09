import AppKit
import ArchiveCore
import XCTest
@testable import ArchiveReader

@MainActor
final class InlineTagEditingTests: XCTestCase {
    func testClickAfterChipAndReturnPreservesExistingTagOnDisk() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let indexer = ContentIndexer(url: root.appendingPathComponent("index.sqlite"))
        addTeardownBlock {
            await indexer.closeForTesting()
            try FileManager.default.removeItem(at: root)
        }
        let url = root.appendingPathComponent("example.pdf")
        let bytes = TestPDFBuilder.textPDFData(pages: ["Scratch PDF"], pairs: false)
        try bytes.write(to: url)
        try (url as NSURL).setResourceValue(["Unread", "Economics"], forKey: .tagNamesKey)
        let savedLedgerURL = AuditLedger.shared.fileURL
        AuditLedger.shared.fileURL = root.appendingPathComponent("audit.jsonl")
        defer { AuditLedger.shared.fileURL = savedLedgerURL }

        let model = NavigationModel(defaults: fixtureDefaults(pinnedTo: root),
                                    indexer: indexer, workspaceCacheDirectory: root)
        model.recompute()
        let (window, table, coordinator, cell) = try makeTable(for: model)
        defer { withExtendedLifetime(coordinator) { window.close() } }
        cell.layoutSubtreeIfNeeded()
        let field = cell.tokenField
        XCTAssertEqual(field.chipTitles, ["Economics"])
        let point = NSPoint(x: field.bounds.maxX - 12, y: field.bounds.midY)
        let chip = try XCTUnwrap(field.chipsLayout(width: field.bounds.width).chips.last)
        XCTAssertGreaterThan(point.x, chip.frame.maxX)
        try click(point, in: field, window: window)

        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView, "the click starts inline editing")
        editor.insertText("Ledger proof", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await pressReturn(in: editor, window: window)
        func tagsOnDisk() throws -> Set<String> {
            Set(try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.tagNamesKey]).tagNames ?? [])
        }
        XCTAssertEqual(try tagsOnDisk(), ["Unread", "Economics", "Ledger proof"])

        // Deliberately select the last token as with Shift-Left, then replace it and commit by leaving the field.
        XCTAssertTrue(field.currentEditor() === editor)
        editor.moveToEndOfDocument(nil)
        editor.moveLeftAndModifySelection(nil)
        XCTAssertEqual(editor.selectedRange().length, 1)
        editor.insertText("History", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(window.makeFirstResponder(table))
        XCTAssertEqual(try tagsOnDisk(), ["Unread", "Economics", "History"])
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    func testRefusedCatalogueReturnKeepsDraftPendingForRetry() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let indexer = ContentIndexer(url: root.appendingPathComponent("index.sqlite"))
        addTeardownBlock {
            await indexer.closeForTesting()
            try FileManager.default.removeItem(at: root)
        }
        let url = root.appendingPathComponent("example.pdf")
        let bytes = TestPDFBuilder.textPDFData(pages: ["Scratch PDF"], pairs: false)
        try bytes.write(to: url)
        let model = NavigationModel(defaults: fixtureDefaults(), indexer: indexer, workspaceCacheDirectory: root)
        defer { model.library.start(scope: nil) }
        XCTAssertNil(model.rootStore.setRoot(root))
        model.setCatalogueMode(true)
        try await waitUntil { model.catalogueReader != nil && model.displayed.count == 1 }
        let (window, table, coordinator, cell) = try makeTable(for: model)
        defer { withExtendedLifetime(coordinator) { window.close() } }
        let field = cell.tokenField
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        let companion = root.appendingPathComponent(CatalogueRecord.companionFilename(forPDFFilename: url.lastPathComponent))
        func subjectsOnDisk() throws -> [String]? {
            let record = try CatalogueRecord(json: Data(contentsOf: companion))
            return NavigationModel.value(record.documents.first?.fields?.subjects)
        }

        editor.insertText("Verified", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await pressReturn(in: editor, window: window)
        try await waitUntil { !model.catalogueEditSaving }
        XCTAssertEqual(try subjectsOnDisk(), ["Verified"])
        XCTAssertEqual(cell.editBase, ["Verified"])
        XCTAssertTrue(field.currentEditor() === editor)

        // The catalogue writer refuses its save when the scratch parent is held by another writer.
        let directory = open(root.path, O_RDONLY | O_DIRECTORY)
        XCTAssertGreaterThanOrEqual(directory, 0)
        defer { close(directory) }
        XCTAssertEqual(flock(directory, LOCK_EX | LOCK_NB), 0)
        editor.insertText("Pending", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await pressReturn(in: editor, window: window)
        XCTAssertTrue(model.catalogueEditSaving, "Return started the catalogue save")
        try await waitUntil { !model.catalogueEditSaving }
        XCTAssertFalse(model.catalogueEditFailures.isEmpty)
        XCTAssertEqual(try subjectsOnDisk(), ["Verified"])
        XCTAssertEqual(field.objectValue as? [String], ["Verified", "Pending"])
        XCTAssertEqual(cell.editBase, ["Verified"], "a refused token must remain outside the saved edit base")
        XCTAssertTrue(field.currentEditor() === editor)

        XCTAssertEqual(flock(directory, LOCK_UN), 0)
        try await pressReturn(in: editor, window: window)
        try await waitUntil { !model.catalogueEditSaving }
        XCTAssertEqual(try subjectsOnDisk(), ["Verified", "Pending"], "Return retries the token without retyping it")
        XCTAssertEqual(cell.editBase, ["Verified", "Pending"])
        let retryEditor = try XCTUnwrap(field.currentEditor())
        XCTAssertTrue(retryEditor === editor)

        // Leaving the cell submits any change made while the previous Return was still saving.
        XCTAssertEqual(flock(directory, LOCK_EX | LOCK_NB), 0)
        editor.insertText("Saving", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await pressReturn(in: editor, window: window)
        XCTAssertTrue(model.catalogueEditSaving)
        editor.insertText("On blur", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(window.makeFirstResponder(table))
        XCTAssertEqual(flock(directory, LOCK_UN), 0)
        try await waitUntil { !model.catalogueEditSaving }
        XCTAssertEqual(try subjectsOnDisk(), ["Verified", "Pending", "Saving", "On blur"])
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    /// S-145: an inline edit is bound to the file it started on. If another PDF is filed under the same path while
    /// the field is open, the commit is refused and neither file's tags change. A Finder edit to an unrelated tag
    /// on the original file is not a replacement: the commit applies and keeps that tag.
    func testInlineEditRefusesAReplacementFiledUnderTheSamePath() async throws {
        for (commitByReturn, typeFirst) in [(true, false), (false, false), (true, true), (false, true)] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let indexer = ContentIndexer(url: root.appendingPathComponent("index.sqlite"))
            let url = root.appendingPathComponent("example.pdf")
            let originalBytes = TestPDFBuilder.textPDFData(pages: ["Original PDF"], pairs: false)
            try originalBytes.write(to: url)
            try (url as NSURL).setResourceValue(["Unread", "Economics"], forKey: .tagNamesKey)
            let savedLedgerURL = AuditLedger.shared.fileURL
            AuditLedger.shared.fileURL = root.appendingPathComponent("audit.jsonl")
            let model = NavigationModel(defaults: fixtureDefaults(pinnedTo: root),
                                        indexer: indexer, workspaceCacheDirectory: root)
            model.recompute()
            let (window, table, coordinator, cell) = try makeTable(for: model)
            let field = cell.tokenField
            XCTAssertTrue(window.makeFirstResponder(field))
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            editor.moveToEndOfDocument(nil)   // focus selects every chip; type after them

            // Typing first begins the edit on the original; otherwise the field is only focused.
            if typeFirst { editor.insertText("Led", replacementRange: NSRange(location: NSNotFound, length: 0)) }
            // While the field is open, the original moves aside and a different PDF is filed at its path.
            let movedOriginal = root.appendingPathComponent("moved-original.pdf")
            try FileManager.default.moveItem(at: url, to: movedOriginal)
            let replacementBytes = TestPDFBuilder.textPDFData(pages: ["Replacement PDF"], pairs: false)
            try replacementBytes.write(to: url)
            try (url as NSURL).setResourceValue(["Unread", "Economics"], forKey: .tagNamesKey)

            editor.insertText(typeFirst ? "ger proof" : "Ledger proof",
                              replacementRange: NSRange(location: NSNotFound, length: 0))
            if commitByReturn {
                try await pressReturn(in: editor, window: window)
            } else {
                XCTAssertTrue(window.makeFirstResponder(table))
            }
            func tags(_ file: URL) throws -> Set<String> {
                Set(try URL(fileURLWithPath: file.path).resourceValues(forKeys: [.tagNamesKey]).tagNames ?? [])
            }
            let route = (commitByReturn ? "Return" : "leaving the field") + (typeFirst ? " after typing" : "")
            XCTAssertEqual(try tags(url), ["Unread", "Economics"], "\(route): the replacement must not take the edit")
            XCTAssertEqual(try tags(movedOriginal), ["Unread", "Economics"], "\(route): the moved original is untouched")
            XCTAssertEqual(try Data(contentsOf: url), replacementBytes)
            XCTAssertEqual(try Data(contentsOf: movedOriginal), originalBytes)
            XCTAssertTrue(AuditLedger.shared.entries().isEmpty, "\(route): nothing was written")
            withExtendedLifetime(coordinator) { window.close() }
            AuditLedger.shared.fileURL = savedLedgerURL
            await indexer.closeForTesting()
            try FileManager.default.removeItem(at: root)
        }
    }

    func testInlineEditKeepsAnUnrelatedFinderTagAddedToTheSameFileDuringTheEdit() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let indexer = ContentIndexer(url: root.appendingPathComponent("index.sqlite"))
        addTeardownBlock {
            await indexer.closeForTesting()
            try FileManager.default.removeItem(at: root)
        }
        let url = root.appendingPathComponent("example.pdf")
        let bytes = TestPDFBuilder.textPDFData(pages: ["Scratch PDF"], pairs: false)
        try bytes.write(to: url)
        try (url as NSURL).setResourceValue(["Unread", "Economics"], forKey: .tagNamesKey)
        let savedLedgerURL = AuditLedger.shared.fileURL
        AuditLedger.shared.fileURL = root.appendingPathComponent("audit.jsonl")
        defer { AuditLedger.shared.fileURL = savedLedgerURL }
        let model = NavigationModel(defaults: fixtureDefaults(pinnedTo: root),
                                    indexer: indexer, workspaceCacheDirectory: root)
        model.recompute()
        let (window, table, coordinator, cell) = try makeTable(for: model)
        defer { withExtendedLifetime(coordinator) { window.close() } }
        let field = cell.tokenField
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.moveToEndOfDocument(nil)   // focus selects every chip; type after them

        // Finder adds a tag to the same file while the field is open.
        try (URL(fileURLWithPath: url.path) as NSURL).setResourceValue(["Unread", "Economics", "Finder"],
                                                                      forKey: .tagNamesKey)
        editor.insertText("Ledger proof", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await pressReturn(in: editor, window: window)
        editor.insertText("History", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(window.makeFirstResponder(table))
        let onDisk = Set(try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.tagNamesKey]).tagNames ?? [])
        XCTAssertEqual(onDisk, ["Unread", "Economics", "Finder", "Ledger proof", "History"])
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    private func makeTable(for model: NavigationModel) throws
        -> (NSWindow, ContextMenuTableView, AppKitTableView.Coordinator, TagTokenCellView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        let scrollView = NSScrollView(frame: window.contentLayoutRect)
        let table = ContextMenuTableView(frame: scrollView.bounds)
        scrollView.documentView = table
        window.contentView = scrollView
        table.rowHeight = 24
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("tags"))
        column.width = 280
        table.addTableColumn(column)
        let coordinator = AppKitTableView.Coordinator(AppKitTableView(
            model: model, selection: .constant([]), fontSize: 13, scrollRequest: 0, scrollTargetID: nil,
            onDoubleClick: {}, buildContextMenu: { _ in nil }))
        coordinator.tableView = table
        table.delegate = coordinator
        table.dataSource = coordinator
        coordinator.showRows(model.displayed)
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        XCTAssertEqual(table.selectedRow, 0)
        XCTAssertTrue(window.makeFirstResponder(table))
        let cell = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? TagTokenCellView)
        return (window, table, coordinator, cell)
    }

    private func pressReturn(in editor: NSTextView, window: NSWindow) async throws {
        let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil,
                                                  characters: "\r", charactersIgnoringModifiers: "\r",
                                                  isARepeat: false, keyCode: 36))
        editor.keyDown(with: enter)
        // The coordinator commits on the next main-queue turn, after the native field tokenizes the text.
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    private func waitUntil(_ predicate: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(20)
        while !predicate(), Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(predicate(), "catalogue operation did not settle")
    }

    private func click(_ point: NSPoint, in field: WrappingTokenField, window: NSWindow) throws {
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: field.convert(point, to: nil), modifierFlags: [],
                                            timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                            clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
        }
        let down = try event(.leftMouseDown)
        let up = try event(.leftMouseUp)
        // The test window never becomes key. Give the clicked field the focus a key window would.
        XCTAssertTrue(window.makeFirstResponder(field))
        // AppKit may consume the up event while tracking the click. Nothing is posted to the desktop.
        NSApp.postEvent(up, atStart: true)
        field.mouseDown(with: down)
        _ = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .eventTracking, dequeue: true)
    }
}
