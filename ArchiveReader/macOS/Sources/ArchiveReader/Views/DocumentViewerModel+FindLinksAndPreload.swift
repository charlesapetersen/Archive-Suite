import Combine
import ArchiveCoreUI
import SwiftUI
import PDFKit
import os
import ArchiveCore

extension DocumentViewerModel {
    // MARK: In-document find (⌘F) — highlight all matches, next/prev across every open PDF

    /// Rebuild the match list for `findQuery` across ALL open documents — every page pair of each, which
    /// is everything the viewer can now navigate to — start on the first match, and reveal it. Scanning
    /// opens each not-currently-loaded PDF once, so this runs on submit / next / prev — not per keystroke.
    /// (A very large multi-document selection therefore pauses briefly on the first search; acceptable
    /// because the viewer opens one document at a time and selections are bounded in practice.)
    func performFind() {
        guard supportsFind else { return }
        showingAllPages = false
        let query = findQuery
        lastFoundQuery = query
        guard !query.isEmpty else {
            findNavigator = FindNavigator()
            refreshFindPublished()
            applyCurrentMatch()
            return
        }
        var perPair: [(doc: Int, pair: Int, hits: [PairHit])] = []
        var skippedCloudFiles = false
        for i in urls.indices {
            let hitsByPair: [[PairHit]] = CorpusWalker.withDatalessMaterializationDisabled {
                let url = urls[i]
                if PreviewImagePrefetcher.FileStamp.of(url.path)?.isDataless == true {
                    skippedCloudFiles = true
                    return []
                }
                if let doc = i == index ? current : PDFDocument(url: url) {
                    return DocumentFindScanner.pairHits(in: doc, query: query)
                }
                if (i == index && cloudState != nil) || PreviewImagePrefetcher.FileStamp.of(url.path)?.isDataless == true {
                    skippedCloudFiles = true
                }
                return []
            }
            for (p, hits) in hitsByPair.enumerated() {
                perPair.append((doc: i, pair: p, hits: hits))
            }
        }
        findSkippedCloudFiles = skippedCloudFiles
        findNavigator = FindNavigator(hits: perPair)
        refreshFindPublished()
        applyCurrentMatch()
    }

    /// Show the find bar and ask the view to focus its field. ⌘F and the toolbar's Find button.
    func beginFind() {
        guard supportsFind else { return }
        showingAllPages = false
        showingFind = true
        findFocusRequest += 1
    }

    /// Move to the next match (wrapping past the last), rebuilding first if the query changed. ⌘G.
    func findNext() {
        guard supportsFind else { return }
        showingAllPages = false
        if findQuery != lastFoundQuery { performFind(); return }
        findNavigator.next()
        refreshFindPublished()
        applyCurrentMatch()
    }

    /// Step to the previous match (wrapping before the first), rebuilding first if the query changed. ⌘⇧G.
    func findPrevious() {
        guard supportsFind else { return }
        showingAllPages = false
        if findQuery != lastFoundQuery { performFind(); return }
        findNavigator.previous()
        refreshFindPublished()
        applyCurrentMatch()
    }

    /// Close the find bar: clear the query, the navigator, and every pane's highlight.
    func endFind() {
        showingFind = false
        findQuery = ""
        lastFoundQuery = nil
        findNavigator = FindNavigator()
        textFindRanges = nil
        refreshFindPublished()
        leftController.clearFind()
        rightController.clearFind()
        if let previousPane = paneBeforeFind {
            paneBeforeFind = nil
            if previousPane == .left || textPage != nil || embeddedText != nil {
                focusedPane = previousPane
            }
        }
    }

    /// Find-bar status: "3 of 12" / "No matches", shown only once the *current* query has been searched
    /// (blank while the user is still typing a new query, before submitting it).
    var findStatusText: String {
        guard !findQuery.isEmpty, findQuery == lastFoundQuery else { return "" }
        let matches = findTotal == 0 ? "No matches" : "\(findOrdinal ?? 1) of \(findTotal)"
        return findSkippedCloudFiles ? matches + " in downloaded files" : matches
    }

    func refreshFindPublished() {
        findOrdinal = findNavigator.ordinal
        findTotal = findNavigator.total
    }

    /// Push the navigator's current match down to the panes. A move within the displayed pair applies
    /// immediately; a move to another pair or another document sets each pane's target FIRST, then changes
    /// `pair`/`index` so the pane rebuild re-applies it (via `applyToView` → `applyFind`) with no timing
    /// race — the pane's `.id(pageIdentity)` covers a pair change exactly as it covers a document change.
    func applyCurrentMatch() {
        let leaving = currentPlace
        defer { recordJump(leaving: leaving) }
        guard let loc = findNavigator.current else {
            // No current match (empty query or zero matches): clear the current selection but still push
            // the query so any incidental matches on the shown pages stay highlighted.
            leftController.setFindTarget(query: findQuery, currentIndex: nil)
            rightController.setFindTarget(query: findQuery, currentIndex: nil)
            leftController.applyFind()
            rightController.applyFind()
            return
        }
        // The current hit is selected in BOTH panes of its pair, each pane at its own match for it
        // (W40.fix-reader-find-both-panes); a pane without one just highlights its matches.
        leftController.setFindTarget(query: findQuery, currentIndex: loc.left)
        rightController.setFindTarget(query: findQuery, currentIndex: loc.right)
        if loc.doc != index {
            index = loc.doc     // → loadCurrent() (pair 0) + pane rebuild → applyToView() re-applies it
            setPair(loc.pair)
        } else if loc.pair != pair {
            setPair(loc.pair)   // same document, different pair → pane `.id` changes → rebuild re-applies
        } else {
            leftController.applyFind()
            rightController.applyFind()
        }
        // Move the focus border (not keyboard focus — the find field keeps that) only when the focused
        // pane does not show the hit, preferring the text page. Set last: `setPair` pulls focus off a
        // text pane that doesn't exist, and a pane holding the hit always does.
        if !loc.holds(focusedPane) {
            let nextPane: Pane = loc.right != nil ? .right : .left
            if paneBeforeFind == nil, nextPane != focusedPane {
                paneBeforeFind = focusedPane
            }
            focusedPane = nextPane
        }
    }

    /// What the extracted-text pane highlights: the searched query's matches on the image page as PDFKit
    /// makes them (W49.reader-find-text-match-parity), and which of them is the current hit — whatever the
    /// image pane beside it selects, since that pane shows the same text layer (so paging away and back
    /// drops the current hit in both, as `prepareFindForManualCycle` does). `nil` while no query has been
    /// searched. The matches are kept per page and query: SwiftUI reads this on every redraw.
    var extractedTextFind: (ranges: [NSRange], current: Int?)? {
        guard let query = lastFoundQuery, !query.isEmpty, let page = imagePage else { return nil }
        if let cached = textFindRanges, cached.query == query, cached.page === page {
            return (cached.ranges, leftController.findCurrentIndex)
        }
        let ranges = DocumentFindScanner.textMatchRanges(of: query, on: page)
        textFindRanges = (query, page, ranges)
        return (ranges, leftController.findCurrentIndex)
    }

    // MARK: Page-level durable links (W23.m4)

    /// The **1-based PDF page number** a page link should cite: the page shown in the pane that has
    /// focus. Citing the OCR text page while reading it, and the scan while looking at the scan, is what
    /// makes a link round-trip — `goToPDFPage` puts the reader back on exactly that pane.
    ///
    /// Falls back to the pair's image page when the focused pane holds no page at all (a trailing scan
    /// with no OCR text page, or a document that failed to load), so the number always names a page the
    /// document plausibly has rather than one past its end.
    var focusedPageNumber: Int {
        guard focusedPane == .right, textPage != nil, let text = pagePairs.textPageIndex(pair: pair) else {
            return pagePairs.imagePageIndex(pair: pair) + 1
        }
        return text + 1
    }

    /// Move the panes to a **1-based PDF page number** (what a durable page link carries) and put the
    /// focus border on the pane that page occupies — the inverse of `focusedPageNumber`. Clamped by
    /// `setPair`, so a link whose page is past the end of a since-shortened document lands on the last
    /// pair instead of showing nothing. A cited OCR text page that no longer exists degrades to its
    /// pair's image page rather than focusing an empty pane.
    func goToPDFPage(_ page: Int) {
        showingAllPages = false
        if cloudState != nil {
            pageAfterDownload = page
            return
        }
        let pageIndex = max(1, page) - 1
        setPair(pagePairs.pair(ofPageIndex: pageIndex))
        // Set after `setPair` — which pulls focus off a text pane that doesn't exist — and re-check
        // `textPage`, which is a function of the pair we just moved to.
        focusedPane = (!pagePairs.isImagePage(pageIndex) && textPage != nil) ? .right : .left
    }

    /// Build the pasteboard item for a page link to the page on screen, without touching the pasteboard
    /// — so the *contents* of the link (in particular which page it names) are testable.
    /// `nil` when no document is loaded.
    func archivePageLink(target: ArchiveLinkTarget) async -> NSPasteboardItem? {
        guard urls.indices.contains(index), let marker = target.marker else { return nil }
        return await ArchiveLinkWriter.pageLink(
            fileURL: urls[index], page: focusedPageNumber,
            rootPath: target.rootPath, marker: marker, thumbnailer: thumbnailer,
            mainRootPath: target.mainRootPath, jpegPartnerIndex: jpegPartnerIndex
        )
    }

    /// Copy through the shared focused context, preparing a durable identity only on this deliberate
    /// action. The document window and preview need no focused NavigationModel (W23.m4).

    func copyArchivePageLink(context: ArchiveLinkContext) {
        guard urls.indices.contains(index) else { return }
        guard let target = context.prepareForCopy?(urls[index]) else {
            archiveLinkError = context.copyFailureMessage?() ?? "Choose an archive folder first."
            return
        }
        archiveLinkError = nil
        let index = context.source(for: LibraryIndexPath(urls[index]).value)?.index
        copyArchivePageLink(target: target, partnerIndex: index)
    }

    func copyArchivePageLink(target: ArchiveLinkTarget, partnerIndex: JPEGPartnerIndex? = nil) {
        guard urls.indices.contains(index), let marker = target.marker else { return }
        // Snapshot the page at command time. Rendering is asynchronous, but a later document/page change
        // must not silently turn the user's copied citation into whatever happens to be visible later.
        let fileURL = urls[index]
        let page = focusedPageNumber
        let immediateItem = ArchiveLinkWriter.pageLinkWithoutThumbnail(
            fileURL: fileURL, page: page, rootPath: target.rootPath, marker: marker,
            mainRootPath: target.mainRootPath, jpegPartnerIndex: partnerIndex ?? jpegPartnerIndex
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([immediateItem])
        let expectedChangeCount = NSPasteboard.general.changeCount
        archivePageLinkCopyGeneration &+= 1
        let generation = archivePageLinkCopyGeneration
        Task {
            let item = await ArchiveLinkWriter.pageLink(
                fileURL: fileURL, page: page, rootPath: target.rootPath, marker: marker,
                thumbnailer: thumbnailer, mainRootPath: target.mainRootPath,
                jpegPartnerIndex: partnerIndex ?? jpegPartnerIndex
            )
            guard archivePageLinkCopyGeneration == generation,
                  NSPasteboard.general.changeCount == expectedChangeCount else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([item])
        }
    }

    nonisolated private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "tiff", "tif", "heic", "heif", "bmp", "gif"
    ]

    func loadCurrent() {
        let resume = resumeNextLoad
        resumeNextLoad = false
        downloadTask?.cancel()
        downloadTask = nil
        cloudState = nil
        pageAfterDownload = nil
        showingAllPages = false
        paneBeforeFind = nil
        pair = 0   // an ordinary open can restore a saved pair once the page count is known
        tagStatus = nil
        let outgoing = current.map { (document: $0, loaded: loaded, page: jpegPartnerPage, partner: loadedPartner) }
        jpegPartnerPage = nil
        jpegPartnerRelativePath = nil
        imageSource = .pdf
        guard urls.indices.contains(index) else { current = nil; loadError = nil; loaded = nil; return }
        let url = urls[index]
        guard canReadDocument?(url) != false else {
            current = nil
            loaded = nil
            loadError = "This document is no longer available in an open archive."
            return
        }
        #if DEBUG
        if reportsSwitches {   // the document window, not the preview
            ViewerSwitchProbe.shared?.switchStarted(bitmapReady: imagePrefetcher.image(path: url.path, pageIndex: 0) != nil)
        }
        #endif
        // The file just left is often the next one wanted (Previous after Next), so it is kept, already
        // drawn, beside the neighbours being opened.
        if let outgoing, let file = outgoing.loaded, !Self.prefetchDisabled {
            neighbours.keep(document: outgoing.document, file)
            if let page = outgoing.page, let partner = outgoing.partner { neighbours.keep(jpeg: page, partner) }
        }
        ReaderStages.measure("viewer.loadDocument") { loadDocument(url) }
        if let current { pageCounts.set(current.pageCount, pairs: pagePairs, for: url.path) }
        ReaderStages.measure("viewer.jpegPartner") { refreshJPEGPartner() }
        startReadingPlace(for: url, resume: resume)
        resumeAfterDownload = cloudState != nil && resume
        prepareNeighbours()
    }

    /// The file in `current`, and the JPEG original in `jpegPartnerPage`, as they were when opened.

    func loadDocument(_ url: URL) {
        loaded = NeighbourCache.File(url.path)
        let isDataless = loaded?.stamp?.isDataless == true
        // Guard the open and the page metadata read in current's didSet. The file can be evicted even
        // after the fresh stamp; check again on failure to distinguish that from a broken or missing file.
        let isLocked = CorpusWalker.withDatalessMaterializationDisabled {
            let document = isDataless ? nil : neighbours.document(at: url.path) ?? Self.readDocument(url)
            let isLocked = document?.isLocked == true
            current = isLocked ? nil : document
            return isLocked
        }
        if isLocked {
            loadError = "“\(url.lastPathComponent)” is password-protected."
        } else if let current {
            loadError = current.pageCount == 0 ? "“\(url.lastPathComponent)” has no pages." : nil
        } else if isDataless || PreviewImagePrefetcher.FileStamp.of(url.path)?.isDataless == true {
            cloudState = .awaitingConsent
            loadError = nil
        } else {
            loadError = "Could not open “\(url.lastPathComponent)” (missing, corrupt, or unsupported format)."
        }
    }

    /// The explicit action shared by both viewers. File Provider may take time, and moving to another
    /// file while it works must never switch the viewer back when the download finishes.
    func downloadAndShow() {
        guard let url = currentURL, canReadDocument?(url) != false,
              let cloudState, cloudState != .downloading else { return }
        self.cloudState = .downloading
        downloadTask = Task { [weak self] in
            let downloaded = await Task.detached(priority: .userInitiated) { ViewerCloudFile.download(url) }.value
            guard let self, !Task.isCancelled else { return }
            self.downloadTask = nil
            guard downloaded else {
                self.cloudState = .downloadFailed
                return
            }
            let page = self.pageAfterDownload
            if self.findSkippedCloudFiles { self.lastFoundQuery = nil }
            self.resumeNextLoad = self.resumeAfterDownload && page == nil
            self.loadCurrent()
            if let page { self.goToPDFPage(page) }
        }
    }

    var currentURL: URL? { urls.indices.contains(index) ? urls[index] : nil }

    // MARK: Opening the files either side ahead (W40.fix-reader-viewer-switch)

    /// Open the next and previous files, and their JPEG originals, on `prepareQueue`, so a file switch
    /// takes a document already open (its text read) instead of opening one on the main actor. Each is
    /// built and read on that queue and handed over only when finished; from then on only the main actor
    /// touches it, and nothing is ever written. The cache holds the open file's neighbours and nothing else.
    func prepareNeighbours() {
        guard !Self.prefetchDisabled else { return }
        let wanted = [index + 1, index - 1].filter { urls.indices.contains($0) }.map { urls[$0] }
            .filter { canReadDocument?($0) != false }
        var partners: [String: URL] = [:]
        for url in wanted { if let partner = jpegPartnerURL(for: url) { partners[url.path] = partner } }
        neighbours.retain(documents: Set(wanted.map(\.path)), jpegs: Set(partners.values.map(\.path)))
        let keys = Set(wanted.map { "d:" + $0.path } + partners.values.map { "j:" + $0.path })
        stillWanted.withLock { $0 = keys }
        let stillWanted = stillWanted
        for url in wanted {
            if let file = neighbours.start(document: url.path) {
                prepareQueue.async { [weak self] in
                    let opened = Handover(stillWanted.withLock { $0.contains("d:" + url.path) } ? Self.openDocument(url) : nil)
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.neighbours.finish(document: opened.value, file) }
                    }
                }
            }
            if let partner = partners[url.path], let file = neighbours.start(jpeg: partner.path) {
                prepareQueue.async { [weak self] in
                    let opened = Handover(stillWanted.withLock { $0.contains("j:" + partner.path) } ? Self.openJPEGPage(partner) : nil)
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.neighbours.finish(jpeg: opened.value, file) }
                    }
                }
            }
        }
    }

    /// Open a file the way `loadDocument` does, off the main actor, and read its pages' text there (the
    /// text pane and the format banner read it on the main actor as the file is shown). Read-only.
    nonisolated private static func openDocument(_ url: URL) -> PDFDocument? {
        CorpusWalker.withDatalessMaterializationDisabled {
            guard let doc = readDocument(url) else { return nil }
            if !doc.isLocked {
                for i in 0..<min(doc.pageCount, 8) { _ = doc.page(at: i)?.string }
            }
            return doc
        }
    }

    /// Caller owns the no-materialisation policy through the open and synchronous reads.
    nonisolated private static func readDocument(_ url: URL) -> PDFDocument? {
        if let pdf = PDFDocument(url: url) { return pdf }
        guard imageExtensions.contains(url.pathExtension.lowercased()),
              let image = NSImage(contentsOf: url), let page = PDFPage(image: image) else { return nil }
        let doc = PDFDocument()
        doc.insert(page, at: 0)
        return doc
    }

    #if DEBUG
    static var prefetchDisabled: Bool { ViewerSwitchProbe.prefetchDisabled }
    #else
    static let prefetchDisabled = false
    #endif

    nonisolated private static func openJPEGPage(_ url: URL) -> PDFPage? {
        CorpusWalker.withDatalessMaterializationDisabled {
            guard let image = NSImage(contentsOf: url) else { return nil }
            return PDFPage(image: image)
        }
    }

    /// A file's JPEG original, by the same checks `refreshJPEGPartner` makes, or nil. Cheap: the index
    /// answers from dictionaries.
    func jpegPartnerURL(for pdfURL: URL) -> URL? {
        guard let target = archiveLinkTarget, let index = jpegPartnerIndex, index.isClean,
              case .match(let url) = resolvedJPEGPartner(pdfURL: pdfURL, target: target, index: index),
              ReaderArchiveLayout.isContained(url, inRootPath: target.rootPath),
              ReaderArchiveLayout.isSupportedImage(url.pathExtension),
              index.candidate(atPath: filesystemPath(url))?.fingerprint.isDataless != true else { return nil }
        return url
    }

    func refreshJPEGPartner() {
        jpegPartnerPage = nil
        loadedPartner = nil
        jpegPartnerRelativePath = nil
        imageSource = .pdf
        jpegUnavailableReason = nil
        guard let pdfURL = currentURL, current != nil else { return }
        let pinsJPEGPartner = linkedJPEGPDFPath == pdfURL.path
        guard let target = archiveLinkTarget else {
            jpegUnavailableReason = "No JPEG original: this file is not inside an open archive."
            return
        }
        guard let index = jpegPartnerIndex else {
            jpegUnavailableReason = "No linked JPEG originals yet, or the original index is still being checked."
            return
        }
        guard index.isClean else {
            jpegUnavailableReason = "JPEG originals are unknown until the JPEG folder is checked again; rescan to retry."
            return
        }
        let partnerURL: URL
        switch resolvedJPEGPartner(pdfURL: pdfURL, target: target, index: index) {
        case .match(let url): partnerURL = url
        case .ambiguous:
            jpegUnavailableReason = "More than one JPEG has this file's name, so the Reader cannot tell which is its original."
            return
        case .unknown:
            jpegUnavailableReason = "No linked JPEG original was found for this file."
            return
        case .none:
            jpegUnavailableReason = pinsJPEGPartner
                ? "No JPEG original: the JPEG this link names is no longer in the JPEG folder."
                : "No JPEG original: the JPEG folder has no file with this file's name."
            return
        }
        guard ReaderArchiveLayout.isContained(partnerURL, inRootPath: target.rootPath),
              ReaderArchiveLayout.isSupportedImage(partnerURL.pathExtension) else {
            jpegUnavailableReason = "No JPEG original: the JPEG folder has no file with this file's name."
            return
        }
        guard index.candidate(atPath: filesystemPath(partnerURL))?.fingerprint.isDataless != true else {
            jpegUnavailableReason = "The JPEG original is not downloaded to this Mac."
            return
        }
        let partnerFile = NeighbourCache.File(partnerURL.path)
        guard partnerFile.stamp?.isDataless != true else {
            jpegUnavailableReason = "The JPEG original is not downloaded to this Mac."
            return
        }
        guard let page = neighbours.jpeg(at: partnerURL.path) ?? Self.openJPEGPage(partnerURL) else {
            jpegUnavailableReason = "The JPEG original “\(partnerURL.lastPathComponent)” could not be opened."
            return
        }
        let partnerRelativePath = relativePDFPath(for: partnerURL, rootPath: target.rootPath)
        if pinsJPEGPartner, linkedJPEGRelativePath != partnerRelativePath {
            jpegUnavailableReason = "No JPEG original: the JPEG this link names is no longer in the JPEG folder."
            return
        }
        jpegPartnerPage = page
        loadedPartner = partnerFile
        jpegPartnerRelativePath = partnerRelativePath
        guard let relativePath = relativePDFPath(for: pdfURL, rootPath: target.rootPath) else { return }
        if persistsImageSource {
            imageSource = imageSourcePreferences.source(rootGUID: target.preferenceGUID,
                                                        relativePath: relativePath)
            if imageSource == .jpeg, jpegPartnerPage == nil { imageSource = .pdf }
        }
    }

    func relativePDFPath(for url: URL?, rootPath: String) -> String? {
        guard let url else { return nil }
        let path = url.withUnsafeFileSystemRepresentation { raw in raw.map(String.init(cString:)) ?? url.path }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard path.hasPrefix(prefix) else { return nil }
        return String(path.dropFirst(prefix.count))
    }

    func resolvedJPEGPartner(pdfURL: URL, target: ArchiveLinkTarget,
                                     index: JPEGPartnerIndex) -> JPEGPartnerResolution {
        if linkedJPEGPDFPath == pdfURL.path {
            guard let relative = linkedJPEGRelativePath, !relative.isEmpty,
                  !relative.hasPrefix("/"),
                  !relative.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
                return .none
            }
            let prefix = target.rootPath.hasSuffix("/") ? target.rootPath : target.rootPath + "/"
            guard let candidate = index.candidate(atPath: prefix + relative) else {
                return .none
            }
            return .match(candidate.path.withCString {
                URL(fileURLWithFileSystemRepresentation: $0, isDirectory: false, relativeTo: nil)
            })
        }
        return index.resolve(pdfURL: pdfURL,
                             mainRoot: URL(fileURLWithPath: target.mainRootPath, isDirectory: true))
    }

    func filesystemPath(_ url: URL) -> String {
        url.withUnsafeFileSystemRepresentation { raw in raw.map(String.init(cString:)) ?? url.path }
    }
}


/// A PDFKit object built on the viewer's prepare queue, carried to the main actor once finished. Nothing
/// touches it on the queue after the hand-over, so it is never used from two threads at once.
final class Handover<Value>: @unchecked Sendable {
    let value: Value?
    init(_ value: Value?) { self.value = value }
}

/// The documents and JPEG pages opened ahead for the files either side of the open one
/// (W40.fix-reader-viewer-switch). Bounded by what `retain` names: at most two documents and two JPEG
/// pages, plus the file just left until the next `retain`. Each entry carries its file's `stat(2)` stamp
/// from before it was opened, and is served only while the file still has it, so a rewritten file is
/// opened afresh rather than shown as it was.
@MainActor
struct NeighbourCache {
    struct File: Equatable {
        let path: String
        let stamp: PreviewImagePrefetcher.FileStamp?
        init(_ path: String) {
            self.path = path
            stamp = PreviewImagePrefetcher.FileStamp.of(path)
        }
    }

    private var documents: [String: (value: PDFDocument, file: File)] = [:]
    private var jpegs: [String: (value: PDFPage, file: File)] = [:]
    private var pending: Set<String> = []          // "d:" + path or "j:" + path
    private var wantedDocuments: Set<String> = []
    private var wantedJPEGs: Set<String> = []

    var documentCount: Int { documents.count }
    func holds(document path: String) -> Bool { documents[path] != nil }
    var jpegCount: Int { jpegs.count }

    /// Keep only these; anything else is dropped, and a late arrival for anything else is discarded.
    mutating func retain(documents keep: Set<String>, jpegs keepJPEGs: Set<String>) {
        wantedDocuments = keep
        wantedJPEGs = keepJPEGs
        documents = documents.filter { keep.contains($0.key) }
        jpegs = jpegs.filter { keepJPEGs.contains($0.key) }
    }

    /// The file's stamp now if it needs opening (nothing held for it, nothing on the way), else nil. A file
    /// whose bytes are not on this Mac is not opened ahead: that would download it unasked.
    mutating func start(document path: String) -> File? {
        guard documents[path] == nil, !pending.contains("d:" + path) else { return nil }
        let file = File(path)
        guard file.stamp?.isDataless != true else { return nil }
        pending.insert("d:" + path)
        return file
    }

    mutating func start(jpeg path: String) -> File? {
        guard jpegs[path] == nil, !pending.contains("j:" + path) else { return nil }
        let file = File(path)
        guard file.stamp?.isDataless != true else { return nil }
        pending.insert("j:" + path)
        return file
    }

    mutating func finish(document: PDFDocument?, _ file: File) {
        pending.remove("d:" + file.path)
        if let document, wantedDocuments.contains(file.path) { documents[file.path] = (document, file) }
    }

    mutating func finish(jpeg: PDFPage?, _ file: File) {
        pending.remove("j:" + file.path)
        if let jpeg, wantedJPEGs.contains(file.path) { jpegs[file.path] = (jpeg, file) }
    }

    /// Hold a document already open (the file just left), until the next `retain`.
    mutating func keep(document: PDFDocument, _ file: File) { documents[file.path] = (document, file) }
    mutating func keep(jpeg: PDFPage, _ file: File) { jpegs[file.path] = (jpeg, file) }

    /// Take the document opened for `path`, if the file is unchanged since; it leaves the cache.
    mutating func document(at path: String) -> PDFDocument? {
        guard let entry = documents.removeValue(forKey: path), entry.file == File(path) else { return nil }
        return entry.value
    }

    mutating func jpeg(at path: String) -> PDFPage? {
        guard let entry = jpegs.removeValue(forKey: path), entry.file == File(path) else { return nil }
        return entry.value
    }
}
