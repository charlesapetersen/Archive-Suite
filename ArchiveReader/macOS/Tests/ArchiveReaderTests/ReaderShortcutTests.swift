import AppIntents
import ArchiveCore
import XCTest
@testable import ArchiveReader

@MainActor
final class ReaderShortcutTests: XCTestCase {
    func testColdStartRevealsReachTheCitedPagesWhenNavigationAttaches() async throws {
        let root = try scratchFolder()
        let guid = UUID()
        let marker = RootMarker(guid: guid, name: "scratch", kind: .reader, createdAt: Date())
        try JSONEncoder().encode(marker).write(to: root.appendingPathComponent(RootMarker.filename))
        let pdf = root.appendingPathComponent("citation.pdf")
        XCTAssertTrue(TestPDFBuilder.write(pages: ["scratch scan", "scratch transcript"], to: pdf))
        try (pdf as NSURL).setResourceValue(["Unread"], forKey: .tagNamesKey)
        let model = fixtureNavigationModel(pinnedTo: root)
        let discoveredPath = try XCTUnwrap(CorpusWalker.discoveredPathPrefix(for: pdf))
        XCTAssertEqual(model.rootStore.rootMarker?.guid, guid)
        XCTAssertEqual(model.library.files.map(\.path), [discoveredPath])
        let bridge = ReaderShortcutBridge.shared
        bridge.router = nil
        defer { bridge.router = nil }

        let intent = RevealLinkInReaderIntent()
        intent.link = DurableLink.readerReveal(rootGUID: guid, relativePath: "citation.pdf", page: 1)
            .url.absoluteString
        let result = try await intent.perform()
        assertDialog(result, contains: "will try to follow")

        let router = DeepLinkRouter()
        bridge.router = router
        bridge.flushIfReady()
        intent.link = DurableLink.readerReveal(rootGUID: guid, relativePath: "citation.pdf", page: 2)
            .url.absoluteString
        let secondResult = try await intent.perform()
        assertDialog(secondResult, contains: "will try to follow")
        XCTAssertEqual(model.openViewerRequest, 0)
        router.nav = model
        // The router flushes on the next main-queue turn when its navigation model attaches.
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }

        XCTAssertEqual(model.openViewerRequest, 2)
        XCTAssertEqual(model.openViewerSelection?.filePaths, [discoveredPath])
        XCTAssertEqual(model.openViewerSelection?.initialPage, 2)
        bridge.flushIfReady()
        XCTAssertEqual(model.openViewerRequest, 2)

        intent.link = DurableLink.readerReveal(rootGUID: UUID(), relativePath: "citation.pdf", page: 2)
            .url.absoluteString
        let wrongArchiveResult = try await intent.perform()
        assertDialog(wrongArchiveResult, contains: "different archive")
        XCTAssertEqual(model.openViewerRequest, 2)
    }

    func testMalformedReaderLinkReportsFailure() async throws {
        let intent = RevealLinkInReaderIntent()
        intent.link = "archivereader://reveal?root=bad-id&path=citation.pdf"

        let result = try await intent.perform()

        assertDialog(result, contains: "Expected a valid Archive Reader link")
    }

    func testGeneratedMalformedReaderLinkParametersReportFailure() async throws {
        let intent = RevealLinkInReaderIntent()
        let id = UUID(uuidString: "7f3a9c21-4b5e-4a8c-9d3f-1e2a6b7c8d9e")!
        let count = ProcessInfo.processInfo.environment["ARCHIVE_INPUT_FUZZ_LONG"] == "1" ? 2_048 : 64
        let seed: UInt64 = 0x50C3_0531
        var state = seed
        for index in 0..<count {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            let rel = "Box%20\(index)/test.pdf"
            let route = "archivereader://reveal?root=\(id)&rel=\(rel)"
            let malformed = [route, route + "&jpeg=&page=-\(index + 1)", route + "&jpeg=&page=\(Int.max)\(index)",
                             "archivenotes://open?id=\(id)", "archivereader://reveal?rel=\(rel)&jpeg="]
            intent.link = malformed[Int((state >> 32) % UInt64(malformed.count))]
            let response = try await intent.perform()
            assertDialog(response, contains: "Expected a valid Archive Reader link",
                         context: "seed \(seed), case \(index), \(intent.link)")
        }
    }

    func testInvalidFolderReportsRefusal() async throws {
        let root = try scratchFolder()
        let model = fixtureNavigationModel(pinnedTo: root)
        let bridge = ReaderShortcutBridge.shared
        bridge.router = nil
        defer { bridge.router = nil }
        let intent = OpenFolderInReaderIntent()
        intent.folder = IntentFile(fileURL: root.appendingPathComponent("missing"), type: .folder)

        let coldResult = try await intent.perform()
        assertDialog(coldResult, contains: "Could not open")

        let router = DeepLinkRouter()
        router.nav = model
        bridge.router = router
        bridge.flushIfReady()
        XCTAssertTrue(model.statusMessage.isEmpty, "A refused folder should never have been queued")

        let result = try await intent.perform()

        assertDialog(result, contains: "Could not open")
        XCTAssertEqual(model.rootStore.root, root)
    }

    func testBusyArchiveRefusesFolderSwitch() async throws {
        let root = try scratchFolder()
        let other = try scratchFolder()
        let model = fixtureNavigationModel(pinnedTo: root)
        model.catalogueEditSaving = true
        let router = DeepLinkRouter()
        router.nav = model
        ReaderShortcutBridge.shared.router = router
        defer { ReaderShortcutBridge.shared.router = nil }
        let intent = OpenFolderInReaderIntent()
        intent.folder = IntentFile(fileURL: other, type: .folder)

        let result = try await intent.perform()

        assertDialog(result, contains: "Finish the current archive operation")
        XCTAssertEqual(model.rootStore.root, root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.appendingPathComponent(RootMarker.filename).path))
    }

    func testQueuedFolderChecksWhetherTheArchiveIsBusyAtDelivery() async throws {
        let root = try scratchFolder()
        let other = try scratchFolder()
        let model = fixtureNavigationModel(pinnedTo: root)
        let bridge = ReaderShortcutBridge.shared
        bridge.router = nil
        defer { bridge.router = nil }
        let intent = OpenFolderInReaderIntent()
        intent.folder = IntentFile(fileURL: other, type: .folder)
        let result = try await intent.perform()
        assertDialog(result, contains: "will try to open")

        model.catalogueEditSaving = true
        let router = DeepLinkRouter()
        router.nav = model
        bridge.router = router
        bridge.flushIfReady()

        XCTAssertTrue(model.statusMessage.contains("Finish the current archive operation"))
        XCTAssertEqual(model.rootStore.root, root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.appendingPathComponent(RootMarker.filename).path))
    }

    private func scratchFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("ReaderShortcutTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func assertDialog(_ result: some IntentResult & ProvidesDialog, contains text: String, context: String = "",
                              file: StaticString = #filePath, line: UInt = #line) {
        // AppIntents exposes the dialog on the result container, but has no public text accessor.
        let dialog = (result as? IntentResultContainer<Never, Never, Never, IntentDialog>)?.dialog
        let description = String(reflecting: dialog)
        XCTAssertTrue(description.contains(text), "\(context) Expected “\(text)” in \(description)", file: file, line: line)
    }
}
