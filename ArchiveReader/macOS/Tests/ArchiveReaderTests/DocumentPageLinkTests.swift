// DocumentPageLinkTests.swift — W23.m4 functional gate.
//
// Page-level durable links (`archivereader://reveal?…&page=N`) were broken at all three ends, so the
// feature could not work at all:
//   1. the command that MAKES one was disabled in the document window (it required a focused
//      `NavigationModel`, which that scene has none of);
//   2. the page it wrote was always the pair's IMAGE page, whichever pane you were reading;
//   3. an incoming link's page was stashed in `pendingRevealPage` and then cleared — never read.
//
// These tests drive the REAL models over REAL on-disk PDFs synthesized into an `mktemp` scratch
// directory. FILE SAFETY: every byte written here (PDFs, the root marker, the `Unread` Finder tag that
// makes a fixture file discoverable) lives inside that scratch directory; nothing touches a corpus, and
// the archive root is pinned with `ARUITestRootPath` in a THROWAWAY defaults suite (`fixtureDefaults`),
// so the owner's real `archiveRootBookmark` is never read or written. This comment used to call that
// domain "volatile"; it was `.standard` — see `W26.fixturehang`.
//
// Non-vacuity, per defect: with the pre-fix rules these are RED —
//   (2) `testLinkCitesTextPageWhenTextPaneFocused` expects page 6 where the old
//       `imagePageIndex(pair:) + 1` produced 5, and `testPageLinkURLCarriesTheFocusedPanePage` asserts
//       that number all the way through the pasteboard URL;
//   (3) both `testRevealWithPageRequestsTheViewerOnThatPage` assertions fail (no request existed), and
//       every `goToPDFPage` test fails to compile against a model that couldn't go to a page at all.

import XCTest
import PDFKit
import AppKit
import ArchiveCore
@testable import ArchiveReader

@MainActor
final class DocumentPageLinkTests: XCTestCase {

    private var scratch: URL?

    /// An `mktemp`-style scratch directory, removed at teardown. (Created lazily from the tests rather
    /// than `setUpWithError`, which is nonisolated and so cannot touch this `@MainActor` state.)
    private func scratchDir() throws -> URL {
        if let scratch { return scratch }
        let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("W23m4-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        scratch = dir
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    /// An interleaved archival PDF: image page + OCR text page per scan (`SPEC/tag-format.md`
    /// §"Interleaved multi-page variant"), optionally with a trailing scan that has no text page.
    private func writeInterleaved(scans: Int, named name: String,
                                  extraImagePage: Bool = false) throws -> URL {
        var pages: [String] = []
        for s in 1...scans {
            pages.append("SCAN \(s) image page")
            pages.append("OCR TEXT of scan \(s)")
        }
        if extraImagePage { pages.append("SCAN \(scans + 1) image page with no OCR") }
        let url = try scratchDir().appendingPathComponent(name)
        XCTAssertTrue(TestPDFBuilder.write(pages: pages, to: url), "failed to write scratch PDF \(name)")
        return url
    }

    private func load(_ url: URL) -> DocumentViewerModel {
        let model = DocumentViewerModel(persists: false)   // never write the owner's zoom defaults
        model.load(DocumentSelection(filePaths: [url.path]))
        return model
    }

    private func target(root: URL) -> ArchiveLinkTarget {
        ArchiveLinkTarget(rootPath: root.path,
                          marker: RootMarker(guid: UUID(), name: "scratch", kind: .reader, createdAt: Date()),
                          mainRootPath: root.path)
    }

    func testPageRevealsReuseTheViewerAndReopenAfterItCloses() throws {
        let url = try writeInterleaved(scans: 3, named: "citations.pdf")
        let other = try writeInterleaved(scans: 1, named: "other.pdf")
        let registry = DocumentWindowRegistry()
        let window = RevealWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
        let model = DocumentViewerModel(persists: false)
        model.load(DocumentSelection(filePaths: [other.path, url.path]))
        registry.register(window, viewer: model, selection: nil)

        let page2 = DocumentSelection(filePaths: [url.path], initialPage: 2, pinsJPEGPartner: true)
        let page5 = DocumentSelection(filePaths: [url.path], initialPage: 5, jpegRelativePath: "JPEG/original.jpg",
                                      pinsJPEGPartner: true)
        registry.open(page2) { _ in XCTFail("The cited file is already in the grouped viewer") }
        XCTAssertEqual(model.currentFilePath, url.path)
        XCTAssertEqual(model.focusedPageNumber, 2)
        XCTAssertEqual(model.linkedJPEGPDFPath, url.path)
        XCTAssertNil(model.linkedJPEGRelativePath)
        registry.open(page5) { _ in XCTFail("A different page uses the same window") }
        XCTAssertEqual(model.focusedPageNumber, 5)
        XCTAssertEqual(model.linkedJPEGRelativePath, "JPEG/original.jpg")
        XCTAssertEqual(window.reveals, 2)
        XCTAssertEqual(model.urls.map(\.path), [other.path, url.path])
        model.goBack()
        XCTAssertEqual(model.pair, 0)

        let copy = try XCTUnwrap(model.newWindowSelection())
        XCTAssertEqual(copy.initialPage, model.focusedPageNumber)
        XCTAssertNotEqual(copy.comparisonID, model.newWindowSelection()?.comparisonID)
        registry.open(copy) { XCTAssertEqual($0, copy, "An explicit copy keeps its own identity") }

        registry.unregister(window)
        let scene = DocumentSelection(filePaths: [url.path])
        registry.open(page2) { XCTAssertEqual($0, scene) }
        registry.open(page5) { XCTAssertEqual($0, scene, "The scene identity is stable while opening") }
        XCTAssertEqual(registry.takePendingReveal(for: scene), page5, "The latest citation wins during opening")
        XCTAssertNil(registry.takePendingReveal(for: scene))
        XCTAssertEqual(window.reveals, 2)
    }

    private final class RevealWindow: NSWindow {
        var reveals = 0

        override func makeKeyAndOrderFront(_ sender: Any?) { reveals += 1 }
    }

    // MARK: - Defect 2 — the page a link cites is the page you are reading

    func testLinkCitesImagePageWhenImagePaneFocused() throws {
        let model = load(try writeInterleaved(scans: 3, named: "three-scans.pdf"))
        XCTAssertEqual(model.focusedPageNumber, 1, "pair 0, image pane → PDF page 1")

        model.next(); model.next()                       // → pair 2
        model.focusPane(.left)
        XCTAssertEqual(model.pair, 2)
        XCTAssertEqual(model.focusedPageNumber, 5, "pair 2's image page is the 5th PDF page")
    }

    func testLinkCitesTextPageWhenTextPaneFocused() throws {
        let model = load(try writeInterleaved(scans: 3, named: "three-scans.pdf"))
        model.focusPane(.right)
        XCTAssertEqual(model.focusedPageNumber, 2, "pair 0's OCR text page is the 2nd PDF page")

        model.next(); model.next()                       // → pair 2
        model.focusPane(.right)
        XCTAssertNotNil(model.textPage, "pair 2 has an OCR text page")
        // The whole point of the fix: reading scan 3's OCR text and citing it must name PAGE 6.
        // The old rule cited page 5 (the scan) here, so a quote's citation pointed at the image.
        XCTAssertEqual(model.focusedPageNumber, 6)
    }

    func testLinkFallsBackToImagePageWhenPairHasNoTextPage() throws {
        // 3 scans + a trailing scan with no OCR → 7 pages, so the last pair (3) has no text page.
        let model = load(try writeInterleaved(scans: 3, named: "trailing-scan.pdf", extraImagePage: true))
        XCTAssertEqual(model.pairCount, 4)
        for _ in 0..<3 { model.next() }
        XCTAssertEqual(model.pair, 3)
        XCTAssertNil(model.textPage, "the trailing scan has no OCR text page")
        model.focusPane(.right)
        // Never cite page 8 of a 7-page document, even if focus were somehow on the missing pane.
        XCTAssertEqual(model.focusedPageNumber, 7, "degrades to the pair's image page")
    }

    func testPageLinkURLCarriesTheFocusedPanePage() async throws {
        let root = try scratchDir()
        let url = try writeInterleaved(scans: 3, named: "cite-me.pdf")
        let model = load(url)
        model.next(); model.next()                       // → pair 2
        model.focusPane(.right)

        let t = target(root: root)
        let item = await model.archivePageLink(target: t)
        let text = try XCTUnwrap(item?.string(forType: .string))
        let parsed = DurableLink(url: try XCTUnwrap(URL(string: text)))
        guard case .readerReveal(let guid, let rel, let page, let jpegRel) = parsed else {
            return XCTFail("expected a readerReveal link, got \(String(describing: parsed))")
        }
        XCTAssertEqual(guid, t.marker?.guid, "the link carries the root marker's GUID")
        XCTAssertEqual(rel, "cite-me.pdf", "root-relative path")
        XCTAssertEqual(page, 6, "the link cites the OCR text page being read, not the scan")
        XCTAssertNil(jpegRel)
    }

    func testPageLinkNeedsNoNavigationModel() async throws {
        // Defect 1 in model terms: everything the command needs is a focused viewer + an
        // `ArchiveLinkTarget`. Nothing here constructs a NavigationModel, and the link still resolves.
        let root = try scratchDir()
        let model = load(try writeInterleaved(scans: 1, named: "standalone.pdf"))
        let item = await model.archivePageLink(target: target(root: root))
        XCTAssertEqual(item?.string(forType: .string)?.hasPrefix("archivereader://reveal?"), true)
        XCTAssertNotNil(item?.data(forType: NSPasteboard.PasteboardType(ArchiveLinkUTI.type)),
                        "the rich payload Notes reads on paste is present too")
    }

    func testNoDocumentLoadedYieldsNoLink() async throws {
        let root = try scratchDir()
        let model = DocumentViewerModel(persists: false)
        let item = await model.archivePageLink(target: target(root: root))
        XCTAssertNil(item, "no document → no link (rather than a link to nothing)")
    }

    // MARK: - Defect 3a — a cited page is somewhere the viewer can actually go

    func testGoToPDFPageLandsOnTheCitedTextPageAndPane() throws {
        let model = load(try writeInterleaved(scans: 3, named: "three-scans.pdf"))
        model.goToPDFPage(6)
        XCTAssertEqual(model.pair, 2, "PDF page 6 is pair 2's OCR text page")
        XCTAssertEqual(model.focusedPane, .right, "focus follows the cited page's pane")
        // Prove the PANES actually moved, not just an integer: the right pane holds scan 3's OCR text.
        XCTAssertEqual(model.textPage?.string?.contains("OCR TEXT of scan 3"), true)
        XCTAssertEqual(model.imagePage?.string?.contains("SCAN 3 image page"), true)
    }

    func testGoToPDFPageLandsOnTheCitedImagePage() throws {
        let model = load(try writeInterleaved(scans: 3, named: "three-scans.pdf"))
        model.goToPDFPage(5)
        XCTAssertEqual(model.pair, 2)
        XCTAssertEqual(model.focusedPane, .left, "an image page focuses the image pane")
        XCTAssertEqual(model.imagePage?.string?.contains("SCAN 3 image page"), true)
    }

    func testGoToPDFPageClampsOutOfRangePages() throws {
        let model = load(try writeInterleaved(scans: 2, named: "two-scans.pdf"))
        model.goToPDFPage(Int.max)
        XCTAssertEqual(model.pair, model.pairCount - 1, "clamped to the last pair, not left blank")
        XCTAssertNotNil(model.imagePage)
        model.goToPDFPage(0)                             // a malformed 0/negative page
        XCTAssertEqual(model.pair, 0)
        XCTAssertNotNil(model.imagePage)
    }

    func testGoToPDFPageClampsMinimumIntegerToFirstPage() throws {
        let model = load(try writeInterleaved(scans: 2, named: "two-scans.pdf"))
        model.goToPDFPage(4)
        XCTAssertEqual(model.focusedPageNumber, 4)

        model.goToPDFPage(Int.min)
        XCTAssertEqual(model.focusedPageNumber, 1)
        XCTAssertEqual(model.focusedPane, .left)
    }

    func testGoToPDFPageDegradesWhenTheCitedTextPageIsGone() throws {
        // A link cited page 8 (pair 3's OCR text) but this document's last pair is a text-less scan.
        let model = load(try writeInterleaved(scans: 3, named: "trailing-scan.pdf", extraImagePage: true))
        model.goToPDFPage(8)
        XCTAssertEqual(model.pair, 3)
        XCTAssertNil(model.textPage)
        XCTAssertEqual(model.focusedPane, .left, "never focus a pane that holds no page")
        XCTAssertNotNil(model.imagePage, "the scan itself is still shown")
    }

    func testCopiedPageLinkRoundTripsToTheSamePage() async throws {
        // The end-to-end contract: what you cite is what a reader gets back.
        let root = try scratchDir()
        let url = try writeInterleaved(scans: 4, named: "roundtrip.pdf")
        let source = load(url)
        source.next(); source.next(); source.next()      // → pair 3
        source.focusPane(.right)

        let item = await source.archivePageLink(target: target(root: root))
        let text = try XCTUnwrap(item?.string(forType: .string))
        guard case .readerReveal(_, _, let page, _) = DurableLink(url: try XCTUnwrap(URL(string: text))),
              let citedPage = page else {
            return XCTFail("the copied link carried no page")
        }

        let reopened = load(url)                          // a fresh window, as a reveal would open
        reopened.goToPDFPage(citedPage)
        XCTAssertEqual(reopened.pair, source.pair)
        XCTAssertEqual(reopened.focusedPane, source.focusedPane)
        XCTAssertEqual(reopened.textPage?.string, source.textPage?.string,
                       "the reader lands on the very page that was cited")
        XCTAssertEqual(reopened.focusedPageNumber, citedPage, "and citing it again reproduces the link")
    }

    // MARK: - Defect 3b — reveal asks for the viewer instead of dropping the page

    /// A scratch archive root the navigation model will adopt: a root marker plus one discoverable
    /// (`Unread`-tagged) PDF. Returns the root, the marker GUID and the file's path.
    private func makeScratchRoot(pdfNamed name: String = "cited.pdf",
                                 scans: Int = 3) throws -> (root: URL, guid: UUID, filePath: String) {
        let root = try scratchDir()
        let guid = UUID()
        let marker = RootMarker(guid: guid, name: "scratch", kind: .reader, createdAt: Date())
        try JSONEncoder().encode(marker).write(to: root.appendingPathComponent(RootMarker.filename))
        let pdf = try writeInterleaved(scans: scans, named: name)
        // The library's fixture loader only surfaces files carrying Read/Unread — the production
        // predicate. Scratch file, scratch tag.
        try (pdf as NSURL).setResourceValue(["Unread"], forKey: .tagNamesKey)
        return (root, guid, pdf.path)
    }

    /// A NavigationModel pinned to a scratch root in a throwaway defaults domain (`fixtureDefaults`),
    /// so nothing it persists — the pin included — can reach the owner's app.
    private func navModel(root: URL, _ testName: String = #function) -> NavigationModel {
        fixtureNavigationModel(pinnedTo: root, testName)
    }

    func testRevealWithPageRequestsTheViewerOnThatPage() throws {
        let (root, guid, filePath) = try makeScratchRoot()
        let model = navModel(root: root)
        XCTAssertEqual(model.rootStore.rootMarker?.guid, guid)
        XCTAssertTrue(model.library.files.contains { $0.url.path == filePath },
                      "precondition: the scratch PDF is discoverable")
        XCTAssertEqual(model.openViewerRequest, 0)

        model.revealAndSelect(rootGUID: guid, relativePath: "cited.pdf", page: 6)

        XCTAssertFalse(model.selection.isEmpty, "reveal still selects the row")
        XCTAssertEqual(model.openViewerRequest, 1, "…and now also asks for the viewer")
        XCTAssertEqual(model.openViewerSelection?.filePaths, [filePath])
        XCTAssertEqual(model.openViewerSelection?.initialPage, 6,
                       "the cited page survives the reveal — it used to be cleared unread")
    }

    func testRevealWithoutPageDoesNotOpenAViewer() throws {
        let (root, guid, _) = try makeScratchRoot()
        let model = navModel(root: root)
        model.revealAndSelect(rootGUID: guid, relativePath: "cited.pdf", page: nil)
        XCTAssertFalse(model.selection.isEmpty, "a document-level link still selects the row")
        XCTAssertEqual(model.openViewerRequest, 0, "but opens no window — that is not what it asked for")
    }

    /// All tag writes are allowed below the folder the user granted, including an originals subfolder.
    func testTagWritesStayInsideTheGrantedRoot() throws {
        let root = try scratchDir().appendingPathComponent("dual-root-\(UUID().uuidString)", isDirectory: true)
        let main = root.appendingPathComponent("Documents", isDirectory: true)
        let jpegs = root.appendingPathComponent("Originals", isDirectory: true)
        try FileManager.default.createDirectory(at: main, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: jpegs, withIntermediateDirectories: true)
        let jpegPDF = jpegs.appendingPathComponent("partner-document.pdf")
        XCTAssertTrue(TestPDFBuilder.write(pages: ["scratch partner PDF"], to: jpegPDF))
        try (jpegPDF as NSURL).setResourceValue(["Unread"], forKey: .tagNamesKey)
        let model = navModel(root: root)
        let file = ArchiveFile(url: jpegPDF, name: jpegPDF.lastPathComponent, fileType: "PDF",
                               tags: DocumentTags.parse(raw: ["Unread"], labelNumber: nil),
                               contentModified: nil)

        XCTAssertTrue(model.commitSubjectEdit(from: [], to: ["Escaped"], for: file))
        guard case let .success(tags, _) = TagReading.read(jpegPDF) else {
            return XCTFail("the scratch partner PDF should remain readable")
        }
        XCTAssertEqual(tags, ["Unread", "Escaped"],
                       "the granted root includes its originals subfolder")

        model.setReadStateInline(.read, for: file)
        guard case let .success(readTags, _) = TagReading.read(jpegPDF) else {
            return XCTFail("the scratch partner PDF should remain readable")
        }
        XCTAssertEqual(readTags, ["Escaped", "Read"], "read state may be written below the granted root")
        try (jpegPDF as NSURL).setResourceValue(["Unread"], forKey: .tagNamesKey)

        let jpegRootModel = navModel(root: jpegs)
        jpegRootModel.setReadStateInline(.read, for: file)
        guard case let .success(tagsAfterJPEGRootSelection, _) = TagReading.read(jpegPDF) else {
            return XCTFail("the scratch partner PDF should remain readable")
        }
        XCTAssertEqual(tagsAfterJPEGRootSelection, ["Read"],
                       "a directly selected subfolder is its own granted root")
    }

    func testRevealForTheWrongArchiveRequestsNothing() throws {
        let (root, _, _) = try makeScratchRoot()
        let model = navModel(root: root)
        model.revealAndSelect(rootGUID: UUID(), relativePath: "cited.pdf", page: 6)
        XCTAssertTrue(model.statusMessage.contains("different archive"))
        XCTAssertEqual(model.openViewerRequest, 0, "a mismatched root opens nothing")
    }

    func testRevealOfAnAbsentFileRequestsNothing() throws {
        let (root, guid, _) = try makeScratchRoot()
        let model = navModel(root: root)
        model.revealAndSelect(rootGUID: guid, relativePath: "not-here.pdf", page: 6)
        XCTAssertEqual(model.openViewerRequest, 0, "no target → no viewer")
        XCTAssertTrue(model.selection.isEmpty)
    }

    func testDeepLinkURLReachesTheViewerRequestWithItsPage() throws {
        // The whole incoming path: URL → router → nav → viewer request.
        let (root, guid, filePath) = try makeScratchRoot()
        let model = navModel(root: root)
        let router = DeepLinkRouter()
        router.nav = model
        let link = DurableLink.readerReveal(rootGUID: guid, relativePath: "cited.pdf", page: 4)

        router.handle(link.url)

        XCTAssertEqual(model.openViewerRequest, 1)
        XCTAssertEqual(model.openViewerSelection?.filePaths, [filePath])
        XCTAssertEqual(model.openViewerSelection?.initialPage, 4)
    }

    // MARK: - Defect 1 — the target the command needs, without a NavigationModel

    func testLinkContextPublishesAndClearsTheTarget() {
        let context = ArchiveLinkContext()
        XCTAssertNil(context.target, "no root granted → no target → the command stays disabled")

        let root = URL(fileURLWithPath: "/tmp/W23m4-context", isDirectory: true)
        let marker = RootMarker(guid: UUID(), name: "scratch", kind: .reader, createdAt: Date())
        let jpegRoot = root.appendingPathComponent("Originals", isDirectory: true)
        let cleanIndex = JPEGPartnerIndex(jpegRootPath: jpegRoot.path, candidates: [], isClean: true, filesSeen: 0)
        context.update(rootPath: root.path, marker: marker, mainRootPath: root.path,
                       jpegRootPath: jpegRoot.path, jpegPartnerIndex: cleanIndex)
        XCTAssertEqual(context.target, ArchiveLinkTarget(rootPath: root.path, marker: marker,
                                                          mainRootPath: root.path))

        // A root whose marker could not be read is not linkable — clear rather than go stale.
        context.update(rootPath: root.path, marker: nil, mainRootPath: root.path,
                       jpegRootPath: jpegRoot.path, jpegPartnerIndex: cleanIndex)
        XCTAssertNil(context.target)

        // A root switch replaces the target (never leaves a document window citing the old archive).
        let other = URL(fileURLWithPath: "/tmp/W23m4-other", isDirectory: true)
        let otherMarker = RootMarker(guid: UUID(), name: "other", kind: .reader, createdAt: Date())
        let otherJPEGRoot = other.appendingPathComponent("Originals", isDirectory: true)
        let otherIndex = JPEGPartnerIndex(jpegRootPath: otherJPEGRoot.path, candidates: [], isClean: true, filesSeen: 0)
        context.update(rootPath: other.path, marker: otherMarker, mainRootPath: other.path,
                       jpegRootPath: otherJPEGRoot.path, jpegPartnerIndex: otherIndex)
        XCTAssertEqual(context.target?.rootPath, other.path)
        XCTAssertEqual(context.target?.marker?.guid, otherMarker.guid)
    }

    func testNavigationModelPublishesItsRootAsTheLinkTarget() throws {
        let (root, guid, _) = try makeScratchRoot()
        let model = navModel(root: root)
        let context = ArchiveLinkContext()
        model.attach(linkContext: context)
        let deadline = Date().addingTimeInterval(5)
        while context.target == nil, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        // The store's DISCOVERED spelling, not `root.path`: the target exists to be stripped off
        // discovered file paths, so publishing the caller's spelling made every link under an aliased
        // or symlinked root degrade to a bare filename. (`W26.symroot-fu1`.)
        XCTAssertEqual(context.target?.rootPath, model.rootStore.discoveredPathPrefix,
                       "the document window's target comes from the navigation window's root store")
        XCTAssertNotNil(context.target?.rootPath)
        XCTAssertEqual(context.target?.marker?.guid, guid)
    }

    // MARK: - S-291 — Copy Archive Link after ⌘F dismissal targets the scan page

    func testCopyArchiveLinkAfterFindDismissalTargetsScanPage() async throws {
        let root = try scratchDir()
        let url = root.appendingPathComponent("broadside.pdf")
        // Single-scan processed PDF: page 1 is an image-only scan (no text layer), page 2 is extracted OCR text.
        XCTAssertTrue(TestPDFBuilder.write(pages: ["", "Extracted text.\nGovernment of the people, by the people."], to: url))
        let model = load(url)
        XCTAssertEqual(model.pairCount, 1)
        XCTAssertEqual(model.pair, 0)
        XCTAssertEqual(model.focusedPane, .left)
        XCTAssertEqual(model.focusedPageNumber, 1)

        // ⌘F search hits the extracted text page (moves focus transiently to .right), then user dismisses Find.
        model.beginFind()
        model.findQuery = "people"
        model.performFind()
        XCTAssertEqual(model.findTotal, 2)
        XCTAssertEqual(model.focusedPane, .right, "while Find is active, focus highlights the pane with the match")
        model.endFind()

        // Dismissing Find restores the scan pane so Copy Archive Link to This Page targets PDF page 1 (matching "1 of 1").
        XCTAssertEqual(model.focusedPane, .left, "dismissing Find restores scan-pane focus")
        XCTAssertEqual(model.focusedPageNumber, 1, "Copy Archive Link to This Page must cite scan page 1 after Find dismissal")
        let item = await model.archivePageLink(target: target(root: root))
        let text = try XCTUnwrap(item?.string(forType: .string))
        let parsed = DurableLink(url: try XCTUnwrap(URL(string: text)))
        guard case .readerReveal(_, _, let page, _) = parsed else {
            return XCTFail("expected readerReveal link, got \(String(describing: parsed))")
        }
        XCTAssertEqual(page, 1, "copied link must preview scan page 1, not extracted-text page 2")

        // Control: an explicit user click/focus on the text pane before Find is preserved after Find dismissal.
        model.focusPane(.right)
        model.beginFind()
        model.findQuery = "people"
        model.performFind()
        model.endFind()
        XCTAssertEqual(model.focusedPane, .right, "explicit text-pane focus before Find is preserved")
        XCTAssertEqual(model.focusedPageNumber, 2)

        // Control: an explicit user click/focus on the text pane during Find is preserved after Find dismissal.
        model.focusPane(.left)
        model.beginFind()
        model.findQuery = "people"
        model.performFind()
        model.paneTookFocus(.right)
        model.endFind()
        XCTAssertEqual(model.focusedPane, .right, "explicit text-pane click during Find is preserved")
        XCTAssertEqual(model.focusedPageNumber, 2)
    }
}
