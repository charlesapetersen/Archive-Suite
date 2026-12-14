import AppKit
import SwiftUI
import PDFKit
import ArchiveCore
import Combine
import ArchiveNotesCore

/// Shows an NSPopover with a lightweight PDF preview for a source block's
/// archivereader:// link. Resolves the link via `ReaderLinkResolver`, then
/// displays the page (or a degrade message) using `NotesPDFPaneView`.
@MainActor
final class ReaderPreviewPopover {

    private var popover: NSPopover?
    /// Watches the popover on screen for AppKit closing it — a click elsewhere closes a `.transient`
    /// popover without a word to this class (S-173).
    private var closeObserver: NSObjectProtocol?
    /// True while the in-context folder picker is up. The panel takes the transient popover down on its
    /// way up, and that close is the panel's, not the user's: the picker's answer still comes back here.
    private var pickerOpen = false
    private let resolver: ReaderLinkResolver
    private let chooser: ReaderRootChooser

    /// The in-flight basename search, if any. Cancelled on dismiss / re-show (W23.m14).
    private var searchTask: Task<Void, Never>?
    /// The view the current popover is anchored to, so a search that finishes later can
    /// still put its answer in the right place.
    private weak var anchorView: NSView?
    private let searchModel = PreviewSearchModel()

    /// What the popover currently on screen is a preview *of*.
    ///
    /// Kept because the answer to a missing root — "choose the folder" — has to grant and then
    /// resolve *this* link, and the button that does it is built after `show` has finished parsing
    /// (W26.notesabsence-fu2).
    private struct LinkContext {
        let guid: UUID
        let relativePath: String
        let page: Int?
    }
    private var currentLink: LinkContext?

    /// The `.needsRootGrant` message: the longest a message popover shows, so the one its sizing is tested on.
    static let noAccessMessage = "Archive Notes has not been given access to this archive folder.\n"
        + "Granting it in Reader is not enough \u{2014} choose the same folder here."

    /// How a built popover goes on screen. A seam so a unit test can drive the whole flow with nothing
    /// drawn (the unit host shows no windows); the app always takes the default.
    var showPopover: (NSPopover, NSView) -> Void = { pop, anchor in
        pop.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
    }

    /// The basename search behind a missing exact path. A seam so a test can hold it open.
    var searchMissing: (UUID, String, (@MainActor @Sendable (Int) -> Void)?) async -> LinkResolution

    /// The popover on screen now, if any (read by tests).
    var currentPopover: NSPopover? { popover }
    /// The background work the popover is waiting on, if any (read by tests).
    var inFlightTask: Task<Void, Never>? { searchTask }

    init(resolver: ReaderLinkResolver, chooser: ReaderRootChooser) {
        self.resolver = resolver
        self.chooser = chooser
        self.searchMissing = { guid, rel, progress in
            await resolver.resolve(rootGUID: guid, relativePath: rel, progress: progress)
        }
    }

    /// Show a preview popover for the given source anchor, anchored to `view`.
    ///
    /// Returns as soon as the walk-free stage of resolution is done. If the exact path is
    /// missing, the basename search runs off the main actor and fills the popover in when
    /// it lands — clicking a broken link no longer freezes the UI (W23.m14).
    func show(for anchor: SourceAnchor, relativeTo view: NSView) {
        dismiss()
        anchorView = view

        guard let linkStr = anchor.link,
              let url = URL(string: linkStr),
              case .readerReveal(let guid, let rel, let page, _) = DurableLink(url: url) else {
            currentLink = nil
            showMessage("No valid archive link.", relativeTo: view)
            return
        }
        currentLink = LinkContext(guid: guid, relativePath: rel, page: page)

        switch resolver.resolveExact(rootGUID: guid, relativePath: rel) {
        case .decided(let resolution):
            present(resolution, page: page, relativeTo: view)
        case .needsBasenameSearch:
            let search = searchModel.beginSearch()
            showSearching("Original file not found at its recorded path.\nSearching the archive\u{2026}",
                          relativeTo: view)
            searchTask = Task { [weak self] in
                // Dismissed before the task first ran: searching would re-enter the scope just given back.
                guard let self, !Task.isCancelled else { return }
                let resolution = await self.searchMissing(guid, rel) { [weak self] scanned in
                    self?.searchModel.advance(to: scanned, generation: search)
                }
                // A cancelled search's answer is stale by construction — the popover was
                // dismissed or replaced, so it must not reopen one.
                guard !Task.isCancelled else { return }
                // The chip went away while we searched: take the "searching" popover with
                // it rather than leaving it up forever.
                guard let target = self.anchorView, target === view, target.window != nil else {
                    // The preview is over, so its scope goes back too.
                    self.dismiss()
                    return
                }
                self.present(resolution, page: page, relativeTo: target)
            }
        }
    }

    func dismiss() {
        searchTask?.cancel()
        searchTask = nil
        pickerOpen = false
        closePopover()
        // The preview is what held the Reader root open, so the preview is what gives it back
        // (W26.notesabsence-fu3). `show` calls `dismiss` first, so a second preview of the SAME
        // root re-enters its scope a moment later — cheap, and it keeps this the only release site.
        resolver.releaseRootScope()
    }

    // MARK: - Private

    private func present(_ resolution: LinkResolution, page: Int?, relativeTo view: NSView) {
        switch resolution {
        case .resolved(let fileURL):
            showPDF(fileURL: fileURL, page: page, relativeTo: view)
        case .needsRootGrant:
            // The old wording — "Use File ▸ Choose Archive Folder… in Reader first" — asked for
            // something that cannot work and could not be done anyway (W26.notesabsence-fu2).
            // Notes is sandboxed, so a folder the user grants to *Reader* conveys no access to
            // *Notes*; and until this item, Notes had no chooser of its own to send them to. Both
            // halves are fixed here: the sentence names Notes' own menu item, and the button does
            // it without leaving the popover.
            showMessage(
                Self.noAccessMessage,
                relativeTo: view,
                actionTitle: "Choose Archive Folder\u{2026}",
                action: grantAction(fallbackTo: resolution, relativeTo: view)
            )
        case .renamedCandidate(let candidate):
            showMessage(
                "Original file not found.\nA file with the same name exists at:\n\(candidate.lastPathComponent)",
                relativeTo: view
            )
        case .notFound:
            showMessage("Source file not found in the archive.", relativeTo: view)
        case .searchIncomplete(let scanned):
            // Never report "not found" for a search that did not finish.
            //
            // Says *that* it did not finish, not *how* it stopped (W26.notesabsence). This read
            // "stopped after N items", which was true of the only two ways a search could end
            // early then — cancelled, or hitting its entry bound. It is now also reached by a walk
            // that ran all the way to the end and was DENIED part of the tree, where "stopped
            // after 3,412 items" is exactly the confident-sounding wrong sentence this wave exists
            // to stop an app saying. The count still earns its place — it is what the user watched
            // tick up — but as an amount examined, not as the point where the search gave up.
            showMessage(
                "Original file not found at its recorded path.\n"
                    + "The search of the archive did not finish (\(scanned) items examined), "
                    + "so the file may still be there.",
                relativeTo: view
            )
        case .grantRefused(let refusal):
            // The chosen folder was not adopted. Saying so is the whole point of the case: the
            // silent version of this asked for the same folder again (W26.notesabsence-fu1).
            showMessage(refusal.message, relativeTo: view,
                        actionTitle: "Choose Another Folder\u{2026}",
                        action: grantAction(fallbackTo: resolution, relativeTo: view))
        case .wrongArchive(let picked, _, _):
            // The grant STOOD — that archive is usable in Notes now — it just is not this link's.
            // Repeating "choose the folder" here would be telling them to do what they just did.
            showMessage(
                "“\(picked.lastPathComponent)” is a different archive.\n"
                    + "This source came from another archive folder \u{2014} choose that one to preview it.",
                relativeTo: view,
                actionTitle: "Choose Another Folder\u{2026}",
                action: grantAction(fallbackTo: resolution, relativeTo: view)
            )
        }
    }

    /// The action behind every "choose a folder" button: ask, grant, and re-resolve **this** link.
    ///
    /// `nil` when there is no link in hand (a malformed chip), so the button is simply absent
    /// rather than present and inert.
    ///
    /// - Parameter fallback: what to re-present if the panel is cancelled. A cancel is not a new
    ///   answer — the "Opening the archive…" spinner this puts up while the panel is open has
    ///   nothing to settle into otherwise, and would sit there forever: the panel dismisses the
    ///   popover on its way up (it is `.transient`), so once it closes there is no popover left to
    ///   fall back to except the one this rebuilds.
    ///
    /// The success path puts the answer back on the same anchor, exactly as the basename search
    /// does, and skips it if the chip has gone away in the meantime.
    private func grantAction(fallbackTo fallback: LinkResolution, relativeTo view: NSView) -> (() -> Void)? {
        guard let link = currentLink else { return nil }
        return { [weak self, weak view] in
            guard let self, let view else { return }
            self.searchTask?.cancel()
            let search = self.searchModel.beginSearch()
            // Put up *before* the task starts, so it is what the user finds when the modal panel
            // closes rather than a blank screen for however long a basename walk takes. Truthful in
            // the fast case too — it is opening either way.
            self.showSearching("Opening the archive\u{2026}", relativeTo: view)
            self.pickerOpen = true
            self.searchTask = Task { [weak self] in
                guard let self else { return }
                let outcome = await self.chooser.chooseRootAndResolve(
                    rootGUID: link.guid,
                    relativePath: link.relativePath,
                    progress: { [weak self] scanned in
                        self?.searchModel.advance(to: scanned, generation: search)
                    },
                    onPicked: { [weak self] in
                        guard let self else { return }
                        self.pickerOpen = false
                        // The panel took the spinner down; put it back so the walk can be watched and
                        // dismissed. From here a close is the user's again and cancels it.
                        if self.popover == nil, view.window != nil {
                            self.showSearching("Opening the archive\u{2026}", relativeTo: view)
                        }
                    }
                )
                self.pickerOpen = false
                guard !Task.isCancelled else { return }
                guard let target = self.anchorView, target === view, target.window != nil else {
                    // The preview is over, so its scope goes back too.
                    self.dismiss()
                    return
                }
                // A cancelled panel is not silence: the user is still looking at "Opening the
                // archive…" and needs it replaced with what they were looking at before they
                // pressed the button, not left spinning.
                self.present(outcome ?? fallback, page: link.page, relativeTo: target)
            }
        }
    }

    /// The "Download and Show" button for a cloud placeholder: the one place the preview may download.
    ///
    /// The download runs off the main actor behind a spinner, since it takes as long as the file does, and its
    /// answer goes back on the same anchor as the basename search's. A failed download says so rather than
    /// offering the same button again.
    private func downloadAction(fileURL: URL, page: Int?, relativeTo view: NSView) -> () -> Void {
        { [weak self, weak view] in
            guard let self, let view else { return }
            self.searchTask?.cancel()
            _ = self.searchModel.beginSearch()
            self.showSearching("Downloading \u{201C}\(fileURL.lastPathComponent)\u{201D}\u{2026}", relativeTo: view)
            self.searchTask = Task { [weak self] in
                let downloaded = await Task.detached(priority: .userInitiated) {
                    PreviewCloudFile.download(fileURL)
                }.value
                guard let self, !Task.isCancelled else { return }
                guard let target = self.anchorView, target === view, target.window != nil else {
                    // The preview is over, so its scope goes back too.
                    self.dismiss()
                    return
                }
                if downloaded {
                    self.showPDF(fileURL: fileURL, page: page, relativeTo: target)
                } else {
                    self.showMessage("The PDF could not be downloaded from the cloud.", relativeTo: target)
                }
            }
        }
    }

    private func showSearching(_ headline: String, relativeTo anchor: NSView) {
        let content = PreviewSearchingView(headline: headline, model: searchModel)
        let pop = NSPopover()
        pop.contentSize = NSSize(width: 300, height: 120)
        pop.behavior = .transient
        pop.contentViewController = NSHostingController(rootView: content)
        adopt(pop, relativeTo: anchor)
    }

    /// Close the current popover WITHOUT cancelling the search — used when swapping the
    /// "searching" popover for its result.
    ///
    /// Stops watching it first, so a close this class makes is never mistaken for the user's.
    private func closePopover() {
        let closing = popover
        popover = nil
        stopObservingClose()
        closing?.performClose(nil)
    }

    /// Put a built popover on screen and watch for AppKit closing it.
    private func adopt(_ pop: NSPopover, relativeTo anchor: NSView) {
        closePopover()
        showPopover(pop, anchor)
        popover = pop
        let closed = ObjectIdentifier(pop)
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSPopover.didCloseNotification, object: pop, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.popoverClosedElsewhere(closed) }
        }
    }

    private func stopObservingClose() {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
    }

    /// AppKit closed the popover on screen — a click outside it (S-173). The user has dismissed the
    /// preview, so its work is cancelled and its scope given back, exactly as `dismiss` does; only the
    /// folder picker's own close leaves the work running, since the picker's answer is still wanted.
    private func popoverClosedElsewhere(_ closed: ObjectIdentifier) {
        guard let current = popover, ObjectIdentifier(current) == closed else { return }
        popover = nil
        stopObservingClose()
        guard !pickerOpen else { return }
        dismiss()
    }

    /// The message for a source PDF that is a cloud placeholder (W49.notes-s007-fix).
    static let inCloudMessage = "This PDF is in the cloud and has not been downloaded to this Mac.\n"
        + "Showing it downloads the whole file."

    private func showPDF(fileURL: URL, page: Int?, relativeTo anchorView: NSView) {
        let doc: PDFDocument
        switch PreviewCloudFile.opening(fileURL) {
        case .show(let opened):
            doc = opened
        case .inCloud:
            showMessage(Self.inCloudMessage, relativeTo: anchorView,
                        actionTitle: "Download and Show",
                        action: downloadAction(fileURL: fileURL, page: page, relativeTo: anchorView))
            return
        case .unreadable:
            showMessage("Could not open PDF.", relativeTo: anchorView)
            return
        }

        let targetIndex = NotesPDFPaneController.clampedPageIndex(oneBased: page, pageCount: doc.pageCount)
        let controller = NotesPDFPaneController(initialPageIndex: targetIndex, pageCount: doc.pageCount)
        let content = PreviewContentView(document: doc, controller: controller, fileName: fileURL.lastPathComponent)

        let pop = NSPopover()
        pop.contentSize = NSSize(width: 400, height: 500)
        pop.behavior = .transient
        pop.contentViewController = NSHostingController(rootView: content)
        adopt(pop, relativeTo: anchorView)
    }

    private func showMessage(
        _ text: String,
        relativeTo anchorView: NSView,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        let button: PreviewMessageView.Action? = {
            guard let actionTitle, let action else { return nil }
            return PreviewMessageView.Action(title: actionTitle, perform: action)
        }()
        let content = PreviewMessageView(message: text, action: button)
        let pop = NSPopover()
        pop.behavior = .transient
        // Sized by its content, not a fixed height: in a fixed 300 × 140 the no-access message's last
        // line was truncated to "…not enough — choose…", so it never said which folder to choose
        // (W40.fix-notes-preview-popover-text). The view fixes the width and keeps the text's full
        // wrapped height (`fixedSize`), and the popover takes whatever height that comes to.
        let host = NSHostingController(rootView: content)
        host.sizingOptions = [.preferredContentSize]
        pop.contentViewController = host
        adopt(pop, relativeTo: anchorView)
    }
}

// MARK: - SwiftUI content views

private struct PreviewContentView: View {
    let document: PDFDocument
    @ObservedObject var controller: NotesPDFPaneController
    let fileName: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(fileName)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                if controller.pageCount > 1 {
                    HStack(spacing: 3) {
                        Button { controller.previousPage() } label: {
                            Image(systemName: "chevron.up")
                        }
                        .buttonStyle(.borderless)
                        .disabled(!controller.canGoPrevious)
                        .help("Previous page")
                        .accessibilityIdentifier("an.preview.prevPage")

                        Text("Page \(controller.currentPageIndex + 1) of \(controller.pageCount)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("an.preview.pageLabel")

                        Button { controller.nextPage() } label: {
                            Image(systemName: "chevron.down")
                        }
                        .buttonStyle(.borderless)
                        .disabled(!controller.canGoNext)
                        .help("Next page")
                        .accessibilityIdentifier("an.preview.nextPage")

                        if !controller.isOnInitialPage {
                            Button { controller.goToInitialPage() } label: {
                                Image(systemName: "arrow.uturn.backward")
                            }
                            .buttonStyle(.borderless)
                            .help("Return to linked page \(controller.clampedInitialPageIndex + 1)")
                            .accessibilityIdentifier("an.preview.returnToLinkedPage")
                        }
                    }
                    Divider().frame(height: 12)
                }
                Button { controller.zoomOut() } label: { Image(systemName: "minus.magnifyingglass") }
                    .buttonStyle(.borderless)
                    .help("Zoom out")
                Button { controller.fit() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .buttonStyle(.borderless)
                    .help("Zoom to fit")
                Button { controller.zoomIn() } label: { Image(systemName: "plus.magnifyingglass") }
                    .buttonStyle(.borderless)
                    .help("Zoom in")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.bar)
            Divider()
            NotesPDFPaneView(document: document, controller: controller)
        }
    }
}

/// Live entry count for an in-flight basename search (W23.m14).
///
/// Ticks are relayed from the scanning thread through the main actor, so they can land
/// out of order — and a finished search's stragglers can land after the next one starts.
/// The generation token drops those; the count itself only ever rises.
@MainActor
final class PreviewSearchModel: ObservableObject {
    @Published private(set) var scanned = 0
    private var generation = 0

    /// Start a new search: zero the readout, and return the token that scopes its ticks.
    func beginSearch() -> Int {
        generation += 1
        scanned = 0
        return generation
    }

    func advance(to count: Int, generation token: Int) {
        guard token == generation, count > scanned else { return }
        scanned = count
    }
}

private struct PreviewSearchingView: View {
    let headline: String
    @ObservedObject var model: PreviewSearchModel

    var body: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            ProgressView().controlSize(.small)
            Text(headline)
                .font(.callout)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
            Text(model.scanned > 0 ? "\(model.scanned) items checked" : " ")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
        .padding(8)
    }
}

struct PreviewMessageView: View {
    struct Action {
        let title: String
        let perform: () -> Void
    }

    /// The popover's width. Its height follows the wrapped message.
    static let width: CGFloat = 300

    let message: String
    var action: Action?

    var body: some View {
        VStack(spacing: 12) {
            Text(message)
                .font(.callout)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal)
            if let action {
                Button(action.title, action: action.perform)
                    .buttonStyle(.bordered)
            }
        }
        .padding(.vertical)
        .frame(width: Self.width)
    }
}

// MARK: - Environment bridge

/// ObservableObject holding the `ReaderPreviewPopover`, passed as `@EnvironmentObject`
/// so `NoteEditorPane` can wire the preview callback without directly depending on the resolver.
@MainActor
final class SourceBlockPreviewState: ObservableObject {
    @Published private(set) var archiveAccessRevision: UInt = 0
    private var archiveAccessChanges: AnyCancellable?
    private let rootStore: ReaderRootStore
    private let preview: ReaderPreviewPopover
    /// Thumbnail generation owns and balances its own short security scope, so it cannot release the
    /// visible popover resolver's scope before that preview is dismissed.
    private let thumbnailRenderer: SourceBlockThumbnailRenderer
    /// Also driven from the File menu (`ArchiveNotesCommands.swift`), with no anchor and no link in
    /// hand — the other of the two entry points `ReaderRootChooser` exists for (W26.notesabsence-fu2).
    private let chooser: ReaderRootChooser

    /// The archives Notes can reach now (`ReaderRootStore.reachableRoots`), for the tag change log.
    func reachableArchiveRoots() -> [(guid: UUID, url: URL)] { rootStore.reachableRoots() }

    init() {
        let store = ReaderRootStore(defaults: Self.rootGrantDefaults)
        self.rootStore = store
        SourceArchiveInfo.shared = SourceArchiveInfo(rootStore: store)
        let resolver = ReaderLinkResolver(rootStore: store)
        let chooser = ReaderRootChooser(rootStore: store, resolver: resolver)
#if DEBUG
        // The NSOpenPanel is the one step of the in-app re-grant an XCUITest cannot drive (W9.e2-paste):
        // under the harness, `-ANUITestRootPickPath` stands in for the folder the person would pick.
        // Everything after the pick — marker check, bookmark, re-resolve — is the production path.
        if Self.isUITestHarness,
           let path = UserDefaults.standard.string(forKey: "ANUITestRootPickPath"), !path.isEmpty {
            chooser.pickFolder = { URL(fileURLWithPath: path, isDirectory: true) }
        }
#endif
        self.chooser = chooser
        self.preview = ReaderPreviewPopover(resolver: resolver, chooser: chooser)
        self.thumbnailRenderer = SourceBlockThumbnailRenderer(
            rootStore: store,
            thumbnailer: PDFThumbnailer(cacheDirectory: Self.thumbnailCacheDirectory)
        )
        archiveAccessChanges = store.$knownRoots.dropFirst().sink { [weak self] _ in
            self?.archiveAccessRevision &+= 1
        }
    }

    func show(for anchor: SourceAnchor, relativeTo view: NSView) {
        preview.show(for: anchor, relativeTo: view)
    }

    /// Best-effort image for a pasted page link whose Reader payload had no embedded thumbnail.
    /// Failure stays text-only; a paste never waits for a user grant or an archive-wide search.
    func thumbnail(for anchor: SourceAnchor) async -> Data? {
        await thumbnailRenderer.png(for: anchor)
    }

    func roundupYear(for links: [String]) async -> Int? {
        await RoundupYearSuggestion.commonYear(links: links, roots: rootStore.knownRoots)
    }

    /// What produced the collections a note's linked PDFs sit in, under the roots already granted.
    func collectionRecords(for links: [String]) async -> [CollectionSettingsRecord] {
        await CollectionRecordLookup.records(links: links, roots: rootStore.knownRoots)
    }

    /// The Reader archive folders granted so far. Open Library… refuses any of them, or a folder
    /// inside one, as the notes store (W40.fix-notes-choose-store).
    var grantedArchiveFolders: [URL] { Array(rootStore.knownRoots.values) }

    /// File ▸ Choose Archive Folder… — grant a Reader root with no link in hand.
    func chooseArchiveFolder() {
        Task { @MainActor in _ = await chooser.chooseRootWithCloudCheck() }
    }

    /// Where Reader-root grants persist. A UITest launch gets its own suite, emptied once per launch, so a
    /// grant one test makes is neither inherited by the next nor written into the app's real grants — the
    /// in-memory-only rule `RootFolderStore.adoptTestStore` follows for the Notes store (W9.e2-paste).
    private static let rootGrantDefaults: UserDefaults = {
#if DEBUG
        if isUITestHarness {
            let suite = "com.archivelabapp.notebook.uitest-reader-roots"
            if let defaults = UserDefaults(suiteName: suite) {
                defaults.removePersistentDomain(forName: suite)
                return defaults
            }
        }
#endif
        return .standard
    }()

#if DEBUG
    /// `-ANUITestStorePath`, the gate every UITest seam uses (`NoteEditorPane.isUITestHarness`).
    private static var isUITestHarness: Bool {
        if let p = UserDefaults.standard.string(forKey: "ANUITestStorePath"), !p.isEmpty { return true }
        return false
    }
#endif

    private static let thumbnailCacheDirectory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("ArchiveNotes", isDirectory: true)
            .appendingPathComponent("Thumbnails", isDirectory: true)
    }()
}
