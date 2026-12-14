import Combine
import ArchiveCoreUI
import SwiftUI
import PDFKit
import os
import ArchiveCore

/// Drives the document window: the selected files, the current document, and page cycling.
/// Loads one document at a time (never materializes the whole selection).
///
/// Cycling is two-level: within a document the viewer walks its image/OCR-text **page pairs**
/// (`DocumentPagePairs`), and only past the last pair does it move to the next file. An archival PDF may
/// interleave image, text, image, text, … (`SPEC/tag-format.md` §"Interleaved multi-page variant" —
/// merged multi-page documents and Re-OCR output), so pinning the panes to pages 0/1 made every later
/// scan of such a document unreachable; pairs are what make the whole document readable.
@MainActor
final class DocumentViewerModel: ObservableObject {
    @Published var urls: [URL] = []
    /// Live grant check installed by the window or preview before it loads documents.
    var canReadDocument: ((URL) -> Bool)?
    @Published var index = 0 { didSet { if index != oldValue { loadCurrent() } } }
    /// Which page pair of the current document the two panes show.
    @Published var pair = 0
    /// W44.reocr-reader: counts the times the open file's contents were replaced under it (an Improve OCR
    /// receipt); part of the panes' identity, so a reload builds fresh views on the new pages.
    @Published var contentRevision = 0
    var replacedObserver: AnyCancellable?
    @Published var current: PDFDocument? {
        didSet {
            pagePairs = DocumentPagePairs(document: current)
            preservationIdentity = current?.documentRef.flatMap(CataloguePDFIdentity.identity(in:))
        }
    }
    /// Which page of `current` is which (`DocumentPagePairs`): read once per document, from its XMP when it has
    /// searchable pages (W42.int-s5-searchable), so a searchable page is never shown as another page's text.
    var pagePairs = DocumentPagePairs.empty
    var preservationIdentity: CataloguePDFIdentity?
    @Published var loadError: String?

    enum CloudState: Equatable { case awaitingConsent, downloading, downloadFailed }
    @Published var cloudState: CloudState?
    var downloadTask: Task<Void, Never>?
    var pageAfterDownload: Int?
    var cloudFileTitle: String {
        currentURL?.pathExtension.lowercased() == "pdf" ? "This PDF is in the cloud" : "This file is in the cloud"
    }
    @Published var jpegPartnerPage: PDFPage?
    @Published var jpegPartnerRelativePath: String?
    @Published var imageSource: DocumentImageSource = .pdf
    /// Why the current document has no JPEG original to switch to, in words for the toolbar switch's
    /// tooltip (W40.fix-reader-jpeg-toolbar). `nil` while a partner is available or nothing is loaded.
    @Published var jpegUnavailableReason: String?
    @Published var showingFind = false   // driven by the toolbar and the Document menu
    /// Bumped by every `beginFind()`, so the view puts the caret in the find field even when the bar is
    /// already showing (⌘F again after clicking a pane), where `showingFind` itself does not change.
    @Published var findFocusRequest = 0
    @Published var findQuery = ""        // the find-bar text (bound to the field)
    @Published var findOrdinal: Int?     // 1-based position of the current match ("3 of 12")
    @Published var findTotal = 0         // total matches across ALL open documents

    var findNavigator = FindNavigator()
    /// The query the navigator was last built for (avoids rescanning). Published because the extracted-text
    /// pane's highlight reads it (`extractedTextFind`), and a new search can leave the counts unchanged.
    @Published var lastFoundQuery: String?
    @Published var findSkippedCloudFiles = false

    let leftController: PDFPaneController     // the current pair's image page (PDF page 2·pair)
    let rightController: PDFPaneController   // the current pair's OCR text page (PDF page 2·pair + 1)
    /// The right pane when the pair has no OCR text page but its image page has text (a one-page PDF).
    let textController = ExtractedTextController()

    /// Whether the view driven by this model renders a find bar — i.e. whether the user can type a query
    /// at all. The Document menu's `Find…` / `Find Next` / `Find Previous` gate on it, and so do the find
    /// entry points below, so the invariant lives in ONE place rather than in three menu modifiers.
    ///
    /// It exists because of `W26.previewzoom-fu1`: the preview sheet's model is published to the scene (so
    /// zoom / paging / copy / page-link commands reach the sheet — `W26.previewzoom`), which necessarily
    /// enables **every** `.disabled(doc == nil)` item in that menu; but `DocumentWindowView` holds the app's
    /// only `if model.showingFind { findBar }`, so in the preview those three were live-looking and inert.
    ///
    /// Deliberately NOT derived from `persists`. The two co-vary in the one preview we have today, but
    /// "does not write zoom to defaults" and "has no find bar" are different facts about a viewer; a future
    /// non-persisting viewer that DOES render a find bar would silently inherit the wrong answer.
    let supportsFind: Bool
    /// Whether the viewer offers the page views (W40.reader-page-views: the document window and the preview
    /// sheet both do; `false` is kept for tests of a viewer without them).
    let supportsPageOverview: Bool
    /// The contact sheet is showing in place of the reading panes. Every move to a page ends it.
    @Published var showingAllPages = false
    /// Whether file switches feed the DEBUG switch probe: the document window's, which the probe measures.
    let reportsSwitches: Bool
    /// The thumbnail sidebar is showing beside the reading panes. Unlike the contact sheet it stays up while
    /// the reader moves around; the window remembers it.
    @Published var showingThumbnails = false
    /// View ▸ Invert Image Colors (W40.reader-image-invert): the image page and the page tiles are drawn dark,
    /// `DarkPageImages`; the file is untouched. The window remembers it, as it does the thumbnails.
    @Published var invertingImages = false
    /// The page counts of the open files, for the page views.
    let pageCounts = OpenFilePageCounts()

    /// Preview's three page views: the page alone, the thumbnail sidebar (⌥⌘2, `ReaderCommand.showThumbnails`,
    /// which toggles) and the contact sheet (⌥⌘6, `.contactSheet`).
    enum PageView: Sendable, Equatable { case single, thumbnails, contactSheet }

    var pageView: PageView { showingAllPages ? .contactSheet : (showingThumbnails ? .thumbnails : .single) }

    /// The contact sheet is worth showing when there is more than one page to lay out: several files, or a
    /// file with more than one page.
    var canShowAllPages: Bool { supportsPageOverview && (urls.count > 1 || (current?.pageCount ?? 0) > 1) }
    var canShowThumbnails: Bool { supportsPageOverview && !urls.isEmpty }

    func setPageView(_ view: PageView) {
        switch view {
        case .single: showingThumbnails = false; setShowingAllPages(false)
        case .thumbnails:
            guard canShowThumbnails else { return }
            showingThumbnails = true; setShowingAllPages(false)
        case .contactSheet: setShowingAllPages(true)
        }
    }

    /// View ▸ Show/Hide Thumbnails (⌥⌘2) and its toolbar button: hides the sidebar when it is showing, otherwise
    /// shows it, leaving the contact sheet as Preview does (W40.reader-thumbnails-toggle).
    func toggleThumbnails() { setPageView(pageView == .thumbnails ? .single : .thumbnails) }

    func setShowingAllPages(_ show: Bool) {
        showingAllPages = show && canShowAllPages
        if showingAllPages {
            leftController.clearSelection()
            rightController.clearSelection()
            textController.clearSelection()
        }
    }

    /// A tile names a physical PDF page of the file on view, including OCR pages and an odd trailing scan.
    func openTiledPage(_ page: Int) { openTiledPage(file: index, page: page) }

    /// A tile names a physical PDF page of one of the open files. A page past the end of its file changes nothing.
    func openTiledPage(file: Int, page: Int) {
        guard urls.indices.contains(file), page >= 1 else { return }
        let leaving = currentPlace
        defer { recordJump(leaving: leaving) }
        if file != index {
            // Until its count is read, a file shows its first page alone, which can be opened.
            guard page <= (pageCounts.count(urls[file].path) ?? 1) else { return }
            prepareFindForManualCycle()
            index = file                     // didSet → loadCurrent()
        }
        guard let current, page <= current.pageCount else { return }
        prepareFindForManualCycle()
        // Tiles depict PDF pages. Show exactly the clicked page without changing the saved JPEG preference.
        imageSource = .pdf
        goToPDFPage(page)
    }

    /// A thumbnail names a page pair (its image page) of one of the open files.
    func openThumbnail(file: Int, pair target: Int) {
        guard urls.indices.contains(file), target >= 0 else { return }
        let leaving = currentPlace
        defer { recordJump(leaving: leaving) }
        showingAllPages = false
        prepareFindForManualCycle()
        if file != index { index = file }    // didSet → loadCurrent() → pair 0
        setPair(target)
    }
    /// Shared renderer for the page-link payload. `nil` is an explicit degradation seam for tests;
    /// production uses the app-owned cache actor below.
    let thumbnailer: PDFThumbnailer?
    /// Makes an older thumbnail task unable to replace the clipboard after a newer archive-page copy.
    var archivePageLinkCopyGeneration = 0
    var archiveLinkTarget: ArchiveLinkTarget?
    var jpegPartnerIndex: JPEGPartnerIndex?
    let imageSourcePreferences: DocumentImageSourcePreferences
    /// Where the image pages' turns are remembered (W40.reader-view-rotate): the Reader's own store, never the file.
    let pageTurns: PageTurnStore
    var resumeNextLoad = false
    var resumeAfterDownload = false
    var tracksReadingPlace: Bool { persistsImageSource && reportsSwitches }
    var extractedTextPosition: CGFloat?

    func recordReadingPlace() {
        guard tracksReadingPlace, let loaded, let stamp = loaded.stamp, current != nil, pairCount > 0 else { return }
        let place = PageTurnStore.ReadingPlace(
            pair: pair, image: imagePositionKey.flatMap(leftController.rememberedPosition),
            text: textPositionKey.flatMap(rightController.rememberedPosition),
            extractedText: extractedTextPosition, imageTurns: imageTurns)
        pageTurns.rememberReadingPlace(place, path: loaded.path, stamp: stamp)
    }

    func startReadingPlace(for url: URL, resume: Bool) {
        extractedTextPosition = nil
        guard tracksReadingPlace, let stamp = loaded?.stamp, pairCount > 0 else { return }
        let saved = pageTurns.readingPlace(path: url.path, stamp: stamp)
        if resume, let saved, (0..<pairCount).contains(saved.pair) {
            pair = saved.pair
            leftController.seedReadingViewport(saved.imageTurns == imageTurns ? saved.image : nil, for: imagePositionKey)
            rightController.seedReadingViewport(saved.text, for: textPositionKey)
            extractedTextPosition = saved.extractedText
        }
        pageTurns.noteOpened(path: url.path, stamp: stamp)
        recordReadingPlace()
    }
    let persistsImageSource: Bool
    let persistsTextScale: Bool
    /// A citation pins the JPEG (including no JPEG) only for the PDF it names.
    var linkedJPEGPDFPath: String?
    var linkedJPEGRelativePath: String?
    /// The files either side of the open one, and their JPEG originals, opened ahead on `prepareQueue`.
    var neighbours = NeighbourCache()
    let prepareQueue = DispatchQueue(label: "ArchiveReader.viewerNeighbours", qos: .userInitiated)
    /// What the queue should still open: an item no longer wanted when its turn comes is skipped, so holding
    /// an arrow key never leaves a backlog of opens ahead of the files now either side.
    let stillWanted = OSAllocatedUnfairLock(initialState: Set<String>())
    /// The document window's image pages drawn ahead, at its image pane's size, for the open file and the
    /// files either side (one per window: two windows of different sizes would wipe each other's).
    let imagePrefetcher = PreviewImagePrefetcher(pixelBox: CGSize(width: 1536, height: 1536), cacheLimit: 4)

    /// `persists: false` → preview mode: fit-to-pane default, zoom changes don't write to UserDefaults.
    /// `supportsFind: false` → the view renders no find bar, so the find commands stay disabled.
    init(persists: Bool = true, supportsFind: Bool = true, supportsPageOverview: Bool = true, reportsSwitches: Bool = true,
         imageSourcePreferences: DocumentImageSourcePreferences = DocumentImageSourcePreferences(),
         pageTurns: PageTurnStore = .shared,
         thumbnailer: PDFThumbnailer? = ArchiveTestHost.isUnitTestHost ? nil : ArchiveLinkThumbnailer.shared) {
        leftController = PDFPaneController(key: "left", persists: persists)
        rightController = PDFPaneController(key: "right", persists: persists)
        self.supportsFind = supportsFind
        self.supportsPageOverview = supportsPageOverview
        self.reportsSwitches = reportsSwitches
        self.imageSourcePreferences = imageSourcePreferences
        self.pageTurns = pageTurns
        self.persistsImageSource = persists
        self.persistsTextScale = persists
        self.thumbnailer = thumbnailer
        if persists, AppSettings.viewerTextScale > 0 {
            textScale = Self.clampedTextScale(CGFloat(AppSettings.viewerTextScale))
        }
        // Edit ▸ Copy (⌘C) reaching any pane copies the viewer's selection (`ReaderPDFView.copy(_:)`,
        // `ExtractedTextView.copy(_:)`), and a selection the user makes in one pane clears the other's.
        textController.copySelection = { [weak self] in self?.copyForCommandC() }
        replacedObserver = NotificationCenter.default.publisher(for: .readerFileContentsReplaced)
            .sink { [weak self] note in
                guard let paths = note.userInfo?[ReaderFileContentsReplaced.pathsKey] as? [String] else { return }
                Task { @MainActor in self?.reloadReplaced(paths: Set(paths)) }
            }
        textController.canCopySelection = { [weak self] in self?.hasTextSelection ?? false }
        textController.userSelected = { [weak self] in self?.userSelected(in: .right) }
        textController.tookFocus = { [weak self] in self?.paneTookFocus(.right) }
        textController.holdsFocus = { [weak self] in self?.focusedPane == .right }
        // ← / → and a scroll past the edge turn the page from any pane (W40.reader-page-nav).
        let turnPage: (Bool) -> Void = { [weak self] next in if next { self?.next() } else { self?.previous() } }
        textController.turnPage = turnPage
        for controller in [leftController, rightController] {
            controller.copySelection = { [weak self] in self?.copyForCommandC() }
            controller.canCopySelection = { [weak self] in self?.hasTextSelection ?? false }
            let pane: Pane = controller === leftController ? .left : .right
            controller.userSelected = { [weak self] in self?.userSelected(in: pane) }
            controller.tookFocus = { [weak self] in self?.paneTookFocus(pane) }
            controller.holdsFocus = { [weak self] in self?.focusedPane == pane }
            controller.turnPage = turnPage
            controller.followLink = { [weak self] source, index, point in
                self?.followPDFLink(from: source, pane: pane, to: index, point: point)
            }
            // ⌘= / ⌘↑ / ⌘↓ reaching either pane zoom the FOCUSED pane (`ReaderPDFView.performKeyEquivalent`).
            controller.zoomFocused = { [weak self] zoomIn in
                if zoomIn { self?.zoomFocusedIn() } else { self?.zoomFocusedOut() }
            }
            controller.zoomChanged = { [weak self] in self?.objectWillChange.send() }
            controller.readingViewportChanged = { [weak self, weak controller] in
                guard let self, controller?.positionKey == (pane == .left ? imagePositionKey : textPositionKey)
                else { return }
                recordReadingPlace()
            }
        }
        // Right-click on the image page (W40.reader-image-context-menu); the text page keeps PDFKit's menu.
        leftController.copyImage = { [weak self] in self?.copyImage() }
        leftController.revealImageFile = { [weak self] in self?.revealShownImageFile() }
        leftController.hasImage = { [weak self] in
            guard let self else { return false }
            return !self.showingAllPages && self.shownImageFileURL != nil
        }
    }

    /// Which pane keyboard focus / zoom acts on. ⌘↑/⌘↓ zoom this pane; ⌘⌥←/→ switch it.
    enum Pane: Sendable, Equatable { case left, right }
    @Published var focusedPane: Pane = .left
    /// Pane that held focus before Find transiently moved it to highlight a match (S-291).
    /// Restored on `endFind()` unless the user explicitly focused a pane in the meantime.
    var paneBeforeFind: Pane?

    // MARK: Back and Forward (W40.reader-back-forward)

    /// A page on view for Go ▸ Back and Forward. Within-PDF links also remember the passage’s pane, zoom and scroll position.
    struct Place: Equatable, Sendable {
        let path: String
        let pair: Int
        var link: LinkLocation? = nil
    }

    struct LinkLocation: Equatable, Sendable {
        let pageNumber: Int
        let position: PDFPaneController.ReadingPosition
    }

    /// This window's page jumps: a thumbnail or contact-sheet tile, a find hit. Stepping a page at a time with
    /// Previous / Next is not a jump, as in Preview.
    @Published var pageHistory = NavigationHistory<Place>()

    var currentPlace: Place? {
        urls.indices.contains(index) ? Place(path: urls[index].path, pair: pair) : nil
    }

    var canGoBack: Bool { pageHistory.back.contains(where: isOpen) }
    var canGoForward: Bool { pageHistory.forward.contains(where: isOpen) }

    func goBack() {
        let fromLink = pageHistory.back.last(where: isOpen)?.link != nil
        guard let here = fromLink ? linkPlace() : currentPlace,
              let place = pageHistory.goBack(from: here, isAvailable: isOpen) else { return }
        show(place)
    }

    func goForward() {
        let fromLink = pageHistory.forward.last(where: isOpen)?.link != nil
        guard let here = fromLink ? linkPlace() : currentPlace,
              let place = pageHistory.goForward(from: here, isAvailable: isOpen) else { return }
        show(place)
    }

    func isOpen(_ place: Place) -> Bool { urls.contains { $0.path == place.path } }

    func show(_ place: Place) {
        guard let file = urls.firstIndex(where: { $0.path == place.path }) else { return }
        showingAllPages = false
        prepareFindForManualCycle()
        if file != index { index = file }    // didSet → loadCurrent() → pair 0
        setPair(place.pair)
        if let link = place.link, let page = page(at: link.pageNumber - 1) {
            goToPDFPage(link.pageNumber)
            if focusedPane == .left { imageSource = .pdf }
            controller(focusedPane).positionLink(on: page, at: .readingPosition(link.position))
            focusPane(focusedPane)
        }
    }

    func linkPlace() -> Place? {
        guard var place = currentPlace else { return nil }
        let pane: Pane = focusedPane == .right && textPage != nil ? .right : .left
        place.link = LinkLocation(pageNumber: focusedPageNumber, position: controller(pane).linkReadingPosition)
        return place
    }

    func followPDFLink(from source: PDFPage, pane: Pane, to index: Int, point: CGPoint) {
        guard let current, source.document === current,
              source === (pane == .left ? displayedImagePage : textPage),
              var leaving = currentPlace else { return }
        leaving.link = LinkLocation(pageNumber: current.index(for: source) + 1,
                                    position: controller(pane).linkReadingPosition)
        jumpToPDFDestination(index: index, point: point, leaving: leaving)
    }

    func jumpToPDFDestination(index: Int, point: CGPoint, leaving: Place?) {
        guard let target = page(at: index) else { return }
        if let leaving { pageHistory.record(leaving: leaving) }
        showingAllPages = false
        prepareFindForManualCycle()
        goToPDFPage(index + 1)
        if focusedPane == .left { imageSource = .pdf }
        controller(focusedPane).positionLink(on: target, at: .destination(point))
        focusPane(focusedPane)
    }

    /// A jump moved the view from `leaving`; a jump to the page already on view is not one.
    func recordJump(leaving: Place?) {
        guard let leaving, leaving != currentPlace else { return }
        pageHistory.record(leaving: leaving)
    }

    /// `showing` opens on that file of the selection, if it is one (W40.reader-selection-current); else the first.
    func load(_ selection: DocumentSelection, showing path: String? = nil) {
        resumeNextLoad = selection.initialPage == nil
        openedCatalogueInstance = catalogueNavigation?.library.catalogueInstance
        urls = selection.filePaths.map { URL(fileURLWithPath: $0) }
        // The preview sheet loads each new selection: places in files that are no longer open are forgotten.
        let open = Set(selection.filePaths)
        pageHistory.removeAll { !open.contains($0.path) }
        pageCounts.retain(selection.filePaths)
        let selectedIndex = path.flatMap { selection.filePaths.firstIndex(of: $0) } ?? 0
        linkedJPEGPDFPath = selection.pinsJPEGPartner && urls.indices.contains(selectedIndex)
            ? urls[selectedIndex].path : nil
        linkedJPEGRelativePath = selection.jpegRelativePath
        focusedPane = .left
        if index == selectedIndex {
            loadCurrent()
        } else {
            index = selectedIndex    // didSet → loadCurrent()
        }
    }

    /// Keep a window's selection and reading history when a citation targets a file it already holds.
    func revealPage(_ selection: DocumentSelection) {
        guard let page = selection.initialPage, let path = selection.filePaths.first,
              let file = urls.firstIndex(where: { $0.path == path }) else { return }
        let leaving = currentPlace
        let pinnedPath = selection.pinsJPEGPartner ? path : nil
        let partnerChanged = linkedJPEGPDFPath != pinnedPath || linkedJPEGRelativePath != selection.jpegRelativePath
        linkedJPEGPDFPath = pinnedPath
        linkedJPEGRelativePath = selection.jpegRelativePath
        prepareFindForManualCycle()
        if file != index {
            index = file    // didSet → loadCurrent(), with the new file's JPEG pin
        } else if partnerChanged {
            refreshJPEGPartner()
        }
        goToPDFPage(page)
        recordJump(leaving: leaving)
        // The new page's pane is attached on the next view update.
        let pane = focusedPane
        DispatchQueue.main.async { [weak self] in
            self?.focusPane(pane)
        }
    }

    func newWindowSelection() -> DocumentSelection? {
        guard let path = currentFilePath, imagePage != nil else { return nil }
        let pinsPartner = linkedJPEGPDFPath == path
        return DocumentSelection(filePaths: [path], initialPage: focusedPageNumber,
                                 jpegRelativePath: pinsPartner ? linkedJPEGRelativePath : nil,
                                 pinsJPEGPartner: pinsPartner, comparisonID: UUID())
    }

    /// Step forward one page pair; past the current document's last pair, move to the next file.
    func next() {
        showingAllPages = false
        if pair + 1 < pairCount { prepareFindForManualCycle(); setPair(pair + 1); return }
        guard index < urls.count - 1 else { return }
        prepareFindForManualCycle()
        index += 1                          // didSet → loadCurrent() → pair 0 of the new document
    }

    /// Step back one page pair; before the current document's first pair, move to the previous file and
    /// land on its LAST pair, so walking backwards visits every pair rather than skipping to page 1.
    func previous() {
        showingAllPages = false
        if pair > 0 { prepareFindForManualCycle(); setPair(pair - 1); return }
        guard index > 0 else { return }
        prepareFindForManualCycle()
        index -= 1                          // didSet → loadCurrent() → pair 0 of the previous document…
        setPair(pairCount - 1)              // …then to its last pair (clamped; a load failure gives 0)
    }

    /// Whether `next()` / `previous()` would move at all — either within this document's pairs or across
    /// files. The toolbar/header buttons disable on these, so a multi-pair document stays navigable.
    var canGoNext: Bool { pair + 1 < pairCount || index < urls.count - 1 }
    var canGoPrevious: Bool { pair > 0 || index > 0 }

    /// Move to a pair of the CURRENT document, clamped into range. Keyboard focus follows: a pair with no
    /// OCR text page has no right pane, so leaving focus there would point zoom/scroll at nothing.
    func setPair(_ p: Int) {
        let next = min(max(0, p), max(0, pairCount - 1))
        if next != pair { extractedTextPosition = nil }
        pair = next
        recordReadingPlace()
        if focusedPane == .right, textPage == nil, embeddedText == nil { focusedPane = .left }
    }

    /// When the user manually cycles documents while find is active, keep the query's highlights on the
    /// newly-shown pages but drop the "current match" selection (its ordinal belonged to the old document),
    /// so cycling never selects a spurious match. Find Next/Previous re-establish the current match.
    func prepareFindForManualCycle() {
        guard !findQuery.isEmpty else { return }
        leftController.setFindTarget(query: findQuery, currentIndex: nil)
        rightController.setFindTarget(query: findQuery, currentIndex: nil)
    }

    // MARK: Pane focus + focused-pane zoom (keyboard-driven)

    func controller(_ p: Pane) -> PDFPaneController { p == .left ? leftController : rightController }

    /// Move keyboard focus to a pane (so ↑/↓ scroll it and ⌘↑/⌘↓ zoom it).
    func focusPane(_ p: Pane) {
        paneBeforeFind = nil
        focusedPane = p
        if p == .right, !hasTextPage { textController.focus() } else { controller(p).focus() }
    }
    /// A pane's view became first responder — a click in it, Tab, or `focusPane` — so the focus border and
    /// the zoom keys follow it (owner's Reader session 2, row 7: a click in the text pane left the border on
    /// the image). W40.fix-reader-doc-keys-focus.
    func paneTookFocus(_ p: Pane) {
        paneBeforeFind = nil
        if focusedPane != p { focusedPane = p }
    }
    func zoomFocusedIn()  { focusedPane == .left ? leftController.zoomIn() : zoomTextIn() }
    func zoomFocusedOut() { focusedPane == .left ? leftController.zoomOut() : zoomTextOut() }
    func fitFocused()     { focusedPane == .left ? leftController.fit() : fitText() }

    // MARK: Text pane zoom (W40.fix-reader-text-zoom)

    /// The extracted-text pane's text size, as a multiple of the body size. A pair with an OCR text page
    /// shows it in a PDFView, which `rightController` zooms; a single-page PDF (almost all of the corpus)
    /// has none, so the right pane is plain SwiftUI text that a PDF zoom never reached — Zoom In on it
    /// changed nothing visible. The text pane's zoom commands go through here and size that text instead.
    /// Persists like the panes' zoom (not in preview mode).
    @Published var textScale: CGFloat = 1
    static let textScaleRange: ClosedRange<CGFloat> = 0.5...4

    func zoomTextIn()  { hasTextPage ? rightController.zoomIn()  : setTextScale(ZoomLevels.zoomIn(from: textScale)) }
    func zoomTextOut() { hasTextPage ? rightController.zoomOut() : setTextScale(ZoomLevels.zoomOut(from: textScale)) }
    func fitText()     { hasTextPage ? rightController.fit()     : setTextScale(1) }

    /// Both pages fitted and the text at its normal size: Reset Zoom has nothing to do, so the toolbar shows
    /// it disabled. W40.fix-reader-doc-toolbar: per-pane Fit buttons, live but with no visible effect on a
    /// page already fitted, read to the owner as controls that did nothing.
    var zoomIsDefault: Bool {
        leftController.isFitted && (hasTextPage ? rightController.isFitted : textScale == 1)
    }

    func resetZoom() { leftController.fit(); fitText() }

    func setTextScale(_ s: CGFloat) {
        textScale = Self.clampedTextScale(s)
        if persistsTextScale { AppSettings.setViewerTextScale(textScale == 1 ? 0 : Double(textScale)) }
    }

    static func clampedTextScale(_ s: CGFloat) -> CGFloat {
        min(textScaleRange.upperBound, max(textScaleRange.lowerBound, s))
    }

    var title: String { urls.indices.contains(index) ? urls[index].lastPathComponent : "Document View" }


    // MARK: Extension-backed state (W49.reader-model-split)
    @Published var showingTagEditor = false
    @Published var findFieldFocused = false
    @Published var tagStatus: String?
    var readingCache: (key: String, value: String?)?
    weak var catalogueNavigation: NavigationModel?
    var catalogueRotationObservation: AnyCancellable?
    var usedCatalogueRotation = false
    var openedCatalogueInstance: UUID?
    var turnUndos: [TurnChange] = []
    var turnRedos: [TurnChange] = []
    var textFindRanges: (query: String, page: PDFPage, ranges: [NSRange])?
    @Published var archiveLinkError: String?
    var loaded: NeighbourCache.File?
    var loadedPartner: NeighbourCache.File?
}
