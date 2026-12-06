import Combine
import ArchiveCoreUI
import SwiftUI
import PDFKit
import os
import ArchiveCore

extension DocumentViewerModel {
    // MARK: Tags from the document window (W40.fix-reader-menus-follow-window)

    /// The open file's path, which the Tags menu acts on in the document window (`DocumentTagActions`).
    var currentFilePath: String? { currentURL?.path }
    /// The right-hand Inspector follows the open document.
    /// Whether the find field has the caret. Undo Tag Change (⌘Z) stays off then, so ⌘Z in the field
    /// never undoes a tag change instead of the typing (S-001; `TextUndoGuard` does the same app-wide).
    /// The last tag action's result, shown in the status bar until the next document loads.

    /// "3 of 12" across the open selection, plus " · page 2 of 4" when the current document holds more
    /// than one page pair — so a merged multi-page document says where you are inside it. Single-pair
    /// documents (the overwhelming majority) keep the original label exactly.
    var positionLabel: String {
        guard !urls.isEmpty else { return "" }
        let file = "\(index + 1) of \(urls.count)"
        if showingAllPages { return "\(file) · all \(current?.pageCount ?? 0) PDF pages" }
        guard pairCount > 1 else { return file }
        return "\(file) · page \(pair + 1) of \(pairCount)"
    }

    /// How many image/OCR-text page pairs the loaded document has (1 for a standard 2-page archival PDF).
    var pairCount: Int { pagePairs.count }

    /// Left pane = the current pair's image page. Present for any non-empty PDF.
    var imagePage: PDFPage? { page(at: pagePairs.imagePageIndex(pair: pair)) }
    /// The left pane switches to the linked full-resolution image while the PDF remains loaded for its
    /// OCR text pages, navigation, and page-level citations.
    var displayedImagePage: PDFPage? { imageSource == .jpeg ? jpegPartnerPage : imagePage }
    var hasJPEGPartner: Bool { jpegPartnerPage != nil }
    var isShowingJPEG: Bool { imageSource == .jpeg }
    /// Right pane = the current pair's OCR text page, when the pair has one (a trailing odd image page
    /// has none).
    var textPage: PDFPage? { pagePairs.textPageIndex(pair: pair).flatMap { page(at: $0) } }
    var hasTextPage: Bool { textPage != nil }

    /// W44.reocr-reader: who read this pair's text page and its Kind, from the page's own header
    /// ("Gemini · gemini-3.7-flash · Typewritten"); nil when the header names neither. Display only.
    var textPageReading: String? {
        let key = pageIdentity
        if let cached = readingCache, cached.key == key { return cached.value }
        // A searchable page has no text page; its header is in the document's XMP (W42.int-s5-searchable).
        let header = textPage.map { PDFHeaderParser.parse($0).header } ?? carriedHeader(at: pagePairs.imagePageIndex(pair: pair))
        var parts: [String] = []
        if let p = header?.provenance { parts += [p.provider, p.model] }
        if let k = header?.kind { parts.append(k.displayName) }
        let value = parts.isEmpty ? nil : parts.joined(separator: " · ")
        readingCache = (key, value)
        return value
    }

    /// The XMP's header for a searchable page of `current` (`PDFHeaderCarrier`); nil for any other page.
    func carriedHeader(at pageIndex: Int) -> PDFPageHeader? {
        guard let doc = current, let carried = doc.documentRef.flatMap(PDFHeaderCarrier.pages(of:)),
              carried.count == doc.pageCount, carried.indices.contains(pageIndex), let text = carried[pageIndex] else {
            return nil
        }
        return PDFHeaderParser.parse(text).header
    }

    /// The file's contents were replaced (an Improve OCR receipt): load it again from the disk, on the same
    /// pair where it still exists. Any other window's file is left alone.
    func reloadReplaced(paths: Set<String>) {
        guard let path = currentFilePath, paths.contains(path) else { return }
        let keep = pair
        neighbours = NeighbourCache()
        contentRevision += 1
        loadCurrent()
        setPair(keep)
        tagStatus = "The text of this file was improved in Archive Processor; it is shown now."
    }

    func updateArchiveContext(target: ArchiveLinkTarget?, index: JPEGPartnerIndex?) {
        archiveLinkTarget = target
        jpegPartnerIndex = index
        refreshJPEGPartner()
        prepareNeighbours()
    }

    /// Whether a document or JPEG original has been opened ahead and is waiting (tests and the switch probe).
    func holdsPrepared(document path: String) -> Bool { neighbours.holds(document: path) }
    var preparedCounts: (documents: Int, jpegs: Int) { (neighbours.documentCount, neighbours.jpegCount) }

    /// The open file and the files either side: the image pages the document window draws ahead.
    var neighbourhoodPaths: [String] {
        [index, index + 1, index - 1].filter { urls.indices.contains($0) }.map { urls[$0].path }
    }

    func toggleImageSource() {
        guard hasJPEGPartner else { return }
        leftController.captureViewport()   // the other image opens on the same region (W40.fix-reader-jpeg-keep-view)
        imageSource = imageSource == .pdf ? .jpeg : .pdf
        guard persistsImageSource,
              let target = archiveLinkTarget,
              let relativePath = relativePDFPath(for: currentURL, rootPath: target.rootPath) else { return }
        imageSourcePreferences.set(imageSource, rootGUID: target.preferenceGUID, relativePath: relativePath)
    }

    /// Bounds-checked page lookup — `pair` can outrun a freshly-loaded shorter document for one
    /// publish cycle, and PDFKit is happier not being asked for a page it doesn't have.
    func page(at pageIndex: Int) -> PDFPage? {
        guard let doc = current, pageIndex >= 0, pageIndex < doc.pageCount else { return nil }
        return doc.page(at: pageIndex)
    }

    /// Identity of the displayed page pair. The panes use it for `.id(…)` so stepping between pairs gives
    /// each a FRESH PDFView (DV-3), exactly as cycling documents does. Required, not cosmetic:
    /// `PDFPaneView.updateNSView`'s reuse fallback compares `page.string`, which is `nil` for both an old
    /// and a new *image* page — so without the pair in the identity the left pane would keep showing the
    /// previous scan.
    var pageIdentity: String { contentRevision == 0 ? "\(index)#\(pair)" : "\(index)#\(pair)#r\(contentRevision)" }
    /// The image pane's identity also covers the PDF / JPEG switch, so the swap always builds a fresh view
    /// that takes the carried zoom and region, rather than leaning on `updateNSView`'s text comparison
    /// (an image page and a JPEG both have no text, so it cannot tell them apart).
    var imagePaneIdentity: String { "\(pageIdentity)#\(imageSource.rawValue)#\(imageTurns)" }
    /// The pages' names for the panes' remembered places (W40.reader-page-position-memory). By file and pair, not
    /// `index`, which a new selection in the window renumbers. The image page's includes its turn, since a place
    /// is held as fractions of the page as shown; PDF and JPEG show the same photograph. The revision
    /// drops viewports after a reload for replaced contents.
    var imagePositionKey: String? { currentFilePath.map { "\($0)#\(contentRevision)#\(pair)#\(imageTurns)" } }
    var textPositionKey: String? { currentFilePath.map { "\($0)#\(contentRevision)#\(pair)" } }

    // MARK: Rotation — a view of the page, the file untouched (W40.reader-view-rotate)


    /// Follow the library even when a companion-only edit changes no visible list cell.
    func followCatalogueRotation(_ navigation: NavigationModel?) {
        guard catalogueNavigation !== navigation else { return }
        catalogueNavigation = navigation
        catalogueRotationObservation?.cancel()
        catalogueRotationObservation = nil
        guard let navigation else { return }
        usedCatalogueRotation = navigation.library.usesCatalogue
        if current != nil, openedCatalogueInstance == nil {
            openedCatalogueInstance = navigation.library.catalogueInstance
        }
        catalogueRotationObservation = navigation.library.$phase.combineLatest(navigation.$catalogueEditSaving)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak navigation] _ in
                MainActor.assumeIsolated {
                    guard let self, let navigation else { return }
                    self.usedCatalogueRotation = navigation.library.usesCatalogue
                    self.objectWillChange.send()
                }
            }
    }

    var usesCatalogueRotation: Bool {
        openedCatalogueInstance != nil || (catalogueNavigation?.library.usesCatalogue ?? usedCatalogueRotation)
    }

    var pageThumbnailScope: ReaderRootCacheScope? { catalogueNavigation?.indexer.rootCacheScope }

    func cataloguePageFacts(path: String, pageIndex: Int) -> ItemFacts? {
        guard let navigation = catalogueNavigation,
              let file = navigation.libraryFiles(atPaths: [path]).first,
              let facts = navigation.catalogueFacts(for: file, physicalPageIndex: pageIndex),
              let page = facts.page, CatalogueRecord.Page.rotatableRoles.contains(page.role),
              openedCatalogueInstance == nil || openedCatalogueInstance == navigation.library.catalogueInstance
        else { return nil }
        return facts
    }

    var catalogueImageFacts: ItemFacts? {
        guard let path = currentFilePath, imagePage != nil,
              let loadedStamp = loaded?.stamp, loadedStamp == PreviewImagePrefetcher.FileStamp.of(path)
        else { return nil }
        return cataloguePageFacts(path: path, pageIndex: pagePairs.imagePageIndex(pair: pair))
    }

    func pageViewTurns(path: String, page: Int) -> Int {
        if usesCatalogueRotation { return (cataloguePageFacts(path: path, pageIndex: page)?.page?.viewRotation ?? 0) / 90 }
        return pageTurns.turns(path: path, page: page)
    }

    /// Quarter turns clockwise for the displayed image page. Its JPEG original and PDF image draw
    /// with the same turn. The separate OCR text page stays upright.
    var imageTurns: Int {
        guard let path = currentFilePath, imagePage != nil else { return 0 }
        if usesCatalogueRotation { return (catalogueImageFacts?.page?.viewRotation ?? 0) / 90 }
        return pageTurns.turns(path: path, page: pagePairs.imagePageIndex(pair: pair))
    }

    var canRotate: Bool {
        guard imagePage != nil, !showingAllPages else { return false }
        return !usesCatalogueRotation || (catalogueNavigation?.catalogueEditSaving == false && catalogueImageFacts != nil)
    }
    var isRotated: Bool { imageTurns != 0 }

    func rotateLeft() { setImageTurns(imageTurns - 1) }
    func rotateRight() { setImageTurns(imageTurns + 1) }
    func resetRotation() { setImageTurns(0) }

    func setImageTurns(_ turns: Int) {
        guard canRotate, let path = currentFilePath else { return }
        let page = pagePairs.imagePageIndex(pair: pair)
        let before = imageTurns, after = ((turns % 4) + 4) % 4
        guard after != before else { return }   // Reset on an upright page is not an action to undo
        if usesCatalogueRotation {
            guard let observed = catalogueImageFacts else { return }
            catalogueNavigation?.applyCatalogueRotation(path: path, pageIndex: page, turns: after,
                                                        observed: observed) { [weak self] verified in
                guard let self, self.currentFilePath == path else { return }
                if !verified.isEmpty { self.leftController.clearSelection() }
                self.tagStatus = self.catalogueNavigation?.catalogueEditFeedback ?? ""
            }
            return
        }
        writeTurns(after, path: path, page: page)
        turnUndos.append(TurnChange(path: path, page: page, before: before, after: after, date: Date()))
        turnRedos.removeAll()
    }

    func writeTurns(_ turns: Int, path: String, page: Int) {
        objectWillChange.send()
        leftController.clearSelection()   // a selection's place on screen moves with the page; start clean
        pageTurns.set(turns, path: path, page: page)
    }

    // MARK: Rotation on Undo and Redo (W40.reader-rotate-undo)

    /// One turn the reader gave a page in this window: where, from and to, and when it was done (or, on the redo
    /// stack, when it was undone). The date orders it against the tag ledger's changes, whose lines carry theirs,
    /// so Edit's one Undo takes whichever is newest (`ReaderUndoSource`).
    struct TurnChange: Equatable {
        let path: String
        let page: Int
        let before: Int
        let after: Int
        var date: Date
    }

    /// Off while Find has the keyboard, as the tag undo is (`DocumentTagActions.canUndo`).
    var canUndoRotation: Bool { !turnUndos.isEmpty && !findFieldFocused }
    var canRedoRotation: Bool { !turnRedos.isEmpty && !findFieldFocused }
    var nextRotationUndoDate: Date? { canUndoRotation ? turnUndos.last?.date : nil }
    var nextRotationRedoDate: Date? { canRedoRotation ? turnRedos.last?.date : nil }

    func undoRotation() { step(from: \.turnUndos, to: \.turnRedos, applying: \.before, verb: "undone") }
    func redoRotation() { step(from: \.turnRedos, to: \.turnUndos, applying: \.after, verb: "redone") }

    /// Puts the page back to the turn `applying` names and moves the change to the other stack, stamped now, so
    /// a later Redo (or Undo) takes the most recently undone (or redone) first. A page this window no longer
    /// shows is turned all the same, and the status line names its file.
    func step(from source: ReferenceWritableKeyPath<DocumentViewerModel, [TurnChange]>,
                      to destination: ReferenceWritableKeyPath<DocumentViewerModel, [TurnChange]>,
                      applying turns: KeyPath<TurnChange, Int>, verb: String) {
        guard !findFieldFocused, var change = self[keyPath: source].popLast() else { return }
        writeTurns(change[keyPath: turns], path: change.path, page: change.page)
        change.date = Date()
        self[keyPath: destination].append(change)
        let onScreen = change.path == currentFilePath && change.page == pagePairs.imagePageIndex(pair: pair)
        tagStatus = onScreen ? "Rotation \(verb)."
            : "Rotation \(verb) on \(URL(fileURLWithPath: change.path).lastPathComponent)."
    }

    /// The text extracted from the current pair's image page, when that pair has no OCR text page (a
    /// single-page PDF with selectable text, or an odd trailing scan). `nil` when a text page exists or
    /// the image page has no text layer.
    var embeddedText: String? {
        guard textPage == nil, let text = imagePage?.string, !text.isEmpty else { return nil }
        return text
    }

    /// A one-line warning when the current document is non-standard — image-only with no selectable
    /// OCR text anywhere. `nil` for a standard document. (Open failures / empty PDFs are already
    /// surfaced via `loadError`, so this focuses on the no-text-layer case.) Derived from the loaded
    /// `PDFDocument` — no re-read; mirrors `PDFFormatStatus.noTextLayer`.
    var formatNote: String? {
        guard let doc = current, doc.pageCount > 0 else { return nil }
        let hasText = (0..<doc.pageCount).contains { doc.page(at: $0)?.string?.isEmpty == false }
        return hasText ? nil : "No OCR text layer — this document is image-only, so text search and copy won’t work here."
    }

    // MARK: Copy — one live selection (W40.fix-reader-copy-text-pane)

    /// Intelligent copy (prose-cleaned) from the pane that holds the selection — ⇧⌘C, or ⌘C when swapped.
    func copySelection() { copyToPasteboard(cleanedCopyText(AppSettings.copyOptions)) }

    /// Plain/direct copy — the raw selected text, exactly as the pane reports it (no cleaning) — ⌘C, which
    /// is Edit ▸ Copy reaching a pane's `copy:` (W48.reader-copy-shortcut), or ⇧⌘C when Settings swaps them.
    func copyPlainSelection() { copyToPasteboard(plainCopyText) }

    /// Edit ▸ Copy (⌘C) reaching a pane: the exact copy, or the cleaned one when Settings swaps the two keys
    /// (W40.reader-copy-shortcut-swap). A focused text field, the find bar's, answers ⌘C before any pane does.
    func copyForCommandC() { copyToPasteboard(commandCCopyText) }

    /// What ⌘C in a pane puts on the pasteboard.
    var commandCCopyText: String? {
        AppSettings.copyCleanedOnCommandC ? cleanedCopyText(AppSettings.copyOptions) : plainCopyText
    }

    /// What the exact copy puts on the pasteboard (tests read it here rather than from the owner's clipboard).
    var plainCopyText: String? { selectedText(plainSelection(in:)) }

    /// What the cleaned copy puts on the pasteboard.
    func cleanedCopyText(_ opts: CopyTextOptions) -> String? {
        selectedText { pane in
            pane == .left ? leftController.cleanedSelection(opts)
                : hasTextPage ? rightController.cleanedSelection(opts) : textController.cleanedSelection(opts)
        }
    }

    /// Any pane has selected text — what enables Edit ▸ Copy over the viewer.
    var hasTextSelection: Bool { !showingAllPages && (plainSelection(in: .left) != nil || plainSelection(in: .right) != nil) }

    /// The right pane is a PDFView over the OCR text page when the pair has one, else the extracted text.
    func plainSelection(in pane: Pane) -> String? {
        pane == .left ? leftController.plainSelection()
            : hasTextPage ? rightController.plainSelection() : textController.plainSelection()
    }

    /// The focused pane's selection, else the other's. A selection the user makes moves the focus to its
    /// pane and clears the other (`userSelected`), so this is the pane the user selected in; only find,
    /// which selects its hit in both panes of the pair, leaves two, and then the focused pane is the one
    /// that shows the hit.
    func selectedText(_ read: (Pane) -> String?) -> String? {
        guard !showingAllPages else { return nil }
        let other: Pane = focusedPane == .left ? .right : .left
        return read(focusedPane) ?? read(other)
    }

    /// The user selected text in `pane`: it takes the focus border, and the other pane's selection goes, so
    /// it is never ambiguous what a copy or a service takes (owner's Reader session 2, row 12).
    func userSelected(in pane: Pane) {
        focusedPane = pane
        if pane == .left {
            rightController.clearSelection()
            textController.clearSelection()
        } else {
            leftController.clearSelection()
        }
    }

    func copyToPasteboard(_ text: String?) {
        guard let text, !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: The image pane's own menu — Copy Image, Reveal in Finder (W40.reader-image-context-menu)

    /// The image page as the pane shows it: the PDF's image page or its JPEG original, turned as `pageTurns`
    /// says. Drawn from a private copy of the page, so neither the file nor the model's page is turned. A JPEG
    /// original's page is sized in pixels and is drawn one to one; a PDF page, in points, at 300 dpi.
    var shownImage: CGImage? {
        guard !showingAllPages, let page = displayedImagePage else { return nil }
        return PDFPaneController.render(page, turns: imageTurns, scale: isShowingJPEG ? 1 : 300 / 72)
    }

    /// The file the shown image comes from: the JPEG original while it is shown, else the PDF.
    var shownImageFileURL: URL? {
        guard displayedImagePage != nil else { return nil }
        if isShowingJPEG { return loadedPartner.map { URL(fileURLWithPath: $0.path) } }
        return currentURL
    }

    /// Copy Image: the shown image on the pasteboard, as an image other apps paste.
    func copyImage(to pasteboard: NSPasteboard = .general) {
        guard let image = shownImage else { return }
        pasteboard.clearContents()
        pasteboard.writeObjects([NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))])
    }

    /// Reveal in Finder: the shown image's file, selected in a Finder window. Read-only.
    func revealShownImageFile() {
        guard let url = shownImageFileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: Print and Open in Default App (W49.reader-print-open-app)

    /// What File ▸ Print… prints: the JPEG original while it is shown, else the open PDF. The contact sheet's tiles
    /// are PDF pages, so it prints the PDF.
    var printFileURL: URL? { showingAllPages ? currentURL : shownImageFileURL ?? currentURL }

    /// The print panel for `printFileURL`; a file that cannot be printed says why in the status line.
    func printShownFile() {
        guard let url = printFileURL else { return }
        if let refusal = ReaderPrinting.print(url) { tagStatus = refusal }
    }

    /// The open PDF in the app the Mac opens it with (e.g. Preview). Read-only — just opens it.
    func openInDefaultApp() {
        guard let url = currentURL else { return }
        NSWorkspace.shared.open(url)
    }

}
