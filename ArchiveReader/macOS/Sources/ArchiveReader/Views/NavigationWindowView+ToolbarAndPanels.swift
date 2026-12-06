import SwiftUI
import AppKit
import ArchiveCore
import ArchiveCoreUI

extension NavigationWindowView {
    // MARK: Toolbar + status

    @ToolbarContentBuilder
    var toolbarContent: some ToolbarContent {
        // Back and Forward through the folders shown, as in Finder (W40.reader-back-forward). The keys are the
        // Go menu's.
        ToolbarItemGroup(placement: .navigation) {
            Button { model.goBack() } label: { Label(ReaderCommand.goBack.title, systemImage: "chevron.left") }
                .disabled(!model.canGoBack)
                .help(ReaderCommand.goBack.help)
                .accessibilityIdentifier("ar.toolbar.back")
            Button { model.goForward() } label: { Label(ReaderCommand.goForward.title, systemImage: "chevron.right") }
                .disabled(!model.canGoForward)
                .help(ReaderCommand.goForward.help)
                .accessibilityIdentifier("ar.toolbar.forward")
        }
        ToolbarItemGroup {
            Button { showingSidebar.toggle() } label: {
                Label("Sidebar", systemImage: "sidebar.left")
            }
            .help("Show or hide the folder sidebar")
            .accessibilityIdentifier("ar.toolbar.sidebar")

            Button {
                model.chooseRoot()
            } label: { Label(rootLabel, systemImage: "folder") }
                .help("Choose which archive folder to browse")
                .accessibilityIdentifier("ar.toolbar.chooseFolder")

            Menu {
                if model.savedSearches.searches.isEmpty {
                    Text("No saved searches")
                } else {
                    ForEach(model.savedSearches.searches) { s in
                        Button(s.name) { model.applyScope(s) }
                    }
                    Divider()
                    Menu("Delete") {
                        ForEach(model.savedSearches.searches) { s in
                            Button(s.name, role: .destructive) { model.deleteSmartFolder(s.id) }
                        }
                    }
                }
                Divider()
                Button("Advanced Search…") { model.openAdvancedSearch() }
                Button("Save Current Search…") { model.showingSaveDialog = true }
            } label: { Label("Saved", systemImage: "bookmark") }
                .help("Apply, save, or delete a saved search (smart folder)")
                .accessibilityIdentifier("ar.toolbar.saved")

            Button { showingTagCloud.toggle() } label: {
                Label("Tag Cloud", systemImage: "tag.square")
            }
            .help("Show a tag cloud of the visible files — larger tags appear on more files (click to filter)")
            .accessibilityIdentifier("ar.toolbar.tagCloud")

            Button { openSelection() } label: { Label("Open", systemImage: "square.split.2x1") }
                .disabled(model.selectedFiles.isEmpty)
                .help(ReaderCommand.open.help)
                .accessibilityIdentifier("ar.toolbar.open")

            Button { model.showingPreview = true } label: { Label("Preview", systemImage: "eye") }
                .disabled(model.selectedFiles.isEmpty)
                .help(ReaderCommand.preview.help)
                .accessibilityIdentifier("ar.toolbar.preview")

            Button { model.copyLinks() } label: { Label("Copy Links", systemImage: "link") }
                .disabled(model.selectedFiles.isEmpty)
                .help(ReaderCommand.copyLinks.help)
                .accessibilityIdentifier("ar.toolbar.copyLinks")

            Button { model.copyArchiveLinks() } label: { Label("Copy Archive Links", systemImage: "link.badge.plus") }
                .disabled(model.selectedFiles.isEmpty)
                .help(ReaderCommand.copyArchiveLinks.help)
                .accessibilityIdentifier("ar.toolbar.copyArchiveLinks")

            Button { model.mark(.read) } label: { Label("Mark Read", systemImage: "checkmark.circle") }
                .disabled(model.selectedFiles.isEmpty)
                .help(ReaderCommand.markRead.help)
                .accessibilityIdentifier("ar.toolbar.markRead")

            Button { model.mark(.unread) } label: { Label("Mark Unread", systemImage: "circle") }
                .disabled(model.selectedFiles.isEmpty)
                .help(ReaderCommand.markUnread.help)
                .accessibilityIdentifier("ar.toolbar.markUnread")

            Button { model.showingEditor.toggle() } label: { Label("Inspector", systemImage: "sidebar.right") }
                .help(ReaderCommand.showInspector.help)
                .accessibilityIdentifier("ar.toolbar.editTags")

            Button { model.toggleFlagSelection() } label: { Label("Flag", systemImage: "flag") }
                .disabled(model.selectedFiles.isEmpty)
                .help(ReaderCommand.toggleFlag.help)
                .accessibilityIdentifier("ar.toolbar.flag")

            // W49.reader-toolbar-undo: Edit ▸ Undo's route, so a container or catalogue edit is reached too, newest first.
            let route = undoRoute
            Button { undoRoute.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .disabled(!route.canUndo)
                .help(route.canUndo ? route.undoTitle : ReaderCommand.undoTagChange.help)
                .accessibilityIdentifier("ar.toolbar.undo")
        }
    }

    /// The window's Undo, as Edit ▸ Undo routes it. The preview sheet covers the toolbar, so no viewer's turns.
    var undoRoute: ReaderUndoRoute {
        ReaderUndoRoute(nav: model, doc: nil, docTags: nil, windowUndo: undoManager)
    }

    var rootLabel: String {
        model.rootStore.root?.lastPathComponent ?? "Choose Folder…"
    }

    var statusBar: some View {
        HStack {
            if model.library.phase.isScanning {
                ProgressView().controlSize(.small)
                // Identified so a UI test can tell "cached rows, still revalidating" from "settled":
                // rows on screen WITH this label is the revalidating paint, rows on screen WITHOUT it
                // is settled, and a first scan has no rows at all (`W26.verify-fu2`).
                Text("Scanning…").accessibilityIdentifier("ar.status.scanning")
            }
            Text("\(model.displayed.count) shown · \(model.library.files.count) total in \(model.library.scopeDescription)")
                .foregroundStyle(.primary)
            if model.library.jpegPartnerScanStatus == .scanning {
                ProgressView().controlSize(.small)
                Text("Checking JPEG partners…")
                    .accessibilityIdentifier("ar.status.jpegScanning")
            } else if model.library.jpegPartnerScanStatus == .needsCommonParentGrant {
                Label("Choose the common folder to enable JPEG partners", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(ReaderColors.warning).lineLimit(1).truncationMode(.tail)
                    .help("Choose the parent folder containing both Archival Photos and Archival Photos JPEGS.")
                    .accessibilityIdentifier("ar.status.jpegNeedsCommonRoot")
            } else if model.library.jpegPartnerScanStatus == .incomplete {
                Label("JPEG partner status is unknown; rescan to retry", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(ReaderColors.warning).lineLimit(1).truncationMode(.tail)
                    .accessibilityIdentifier("ar.status.jpegIndexIncomplete")
            }
            // Degraded discovery says so here rather than leaving a confident-looking count over a list
            // that is missing whatever the pass could not read (the same treatment as a degraded
            // content index below, W23.m9).
            if let f = model.library.discoveryFailure {
                Label(f.message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(ReaderColors.warning)
                    .lineLimit(1).truncationMode(.tail)
                    .help(f.detail)
                    .accessibilityIdentifier("ar.status.discoveryFailure")
            }
            if model.isIndexing { IndexingProgressLabel(progress: model.indexProgress) }
            // A degraded content index says so here instead of leaving an idle status bar over an
            // empty index, where "no results" is indistinguishable from "no matches" (W23.m9).
            if let f = model.indexFailure {
                Label(f.message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(ReaderColors.warning)
                    .lineLimit(1).truncationMode(.tail)
                    .help(f.detail)
                    .accessibilityIdentifier("ar.status.indexFailure")
            }
            // The quiet indicator for the counts the filter bar no longer shows (W40.fix-reader-health-counts):
            // tinted, with a dot, while a file needs attention, has an ambiguous date or starts a container warning.
            let healthIssues = model.needsAttentionCount > 0 || model.ambiguousDateCount > 0
                || !model.containerCatalog.warnings.isEmpty
            Button { showingHealth = true } label: {
                Image(systemName: healthIssues ? "stethoscope.circle.fill" : "stethoscope")
                    .foregroundStyle(healthIssues ? ReaderColors.warning : .secondary)
            }
                .buttonStyle(.borderless)
                .help(healthIssues ? "Library health: some files need a look" : "Library health")
                .accessibilityLabel("Library health")
                .accessibilityValue(healthIssues ? "some files need a look" : "")
                .accessibilityIdentifier("ar.status.health")
                .popover(isPresented: $showingHealth) {
                    DataQualityView(model: model,
                                    showNeedsAttention: { model.filter.needsAttentionOnly = true; showingHealth = false },
                                    showAmbiguousDates: { model.filter.ambiguousDatesOnly = true; showingHealth = false },
                                    showBothReadStates: { model.filter.bothReadStatesOnly = true; showingHealth = false },
                                    showContainerWarning: { model.showContainerWarning($0); showingHealth = false })
                }
            Spacer()
            // Identified because this is where a REFUSED write reports itself ("Could not verify …"),
            // which is the only on-screen evidence that a cache row was re-verified rather than
            // written blind (`W26.verify-fu2`).
            if let batch = model.tagBatch {
                // A bulk tag change running off the main actor (W49.reader-batch-writes-async).
                ProgressView(value: Double(batch.done), total: Double(max(batch.total, 1)))
                    .frame(width: 120)
                    .accessibilityLabel(batch.title)
                    .accessibilityIdentifier("ar.status.tagBatchProgress")
                Text(batch.cancelling ? "Cancelling…" : "\(batch.title): \(batch.done) of \(batch.total)")
                    .foregroundStyle(.primary).monospacedDigit()
                    .accessibilityIdentifier("ar.status.tagBatch")
                Button("Cancel") { model.cancelTagBatch() }
                    .disabled(batch.cancelling)
                    .help("Stop before the next file; the files already changed stay changed, as one undo step")
                    .accessibilityIdentifier("ar.status.tagBatchCancel")
                // A change refused while the batch runs says why here.
                if !model.statusMessage.isEmpty, model.statusMessage != "\(batch.title)…" {
                    Text(model.statusMessage).foregroundStyle(.primary)
                        .help(model.statusMessage)
                        .accessibilityIdentifier("ar.status.message")
                }
            } else if !model.statusMessage.isEmpty {
                Text(model.statusMessage).foregroundStyle(.primary)
                    .help(model.statusMessage)   // the whole line when a narrow window truncates it
                    .accessibilityIdentifier("ar.status.message")
            }
            if let retry = model.batchRetry {
                Button("Retry Failed", action: retry)
                    .disabled(model.tagBatch != nil || model.catalogueEditSaving)
                    .accessibilityIdentifier("ar.status.retryFailed")
            }
            // Counts what the actions will act on (`selectedFiles`, visible rows only), so the number can
            // never name a file the list does not show (`W40.fix-reader-phantom-selection`).
            if !model.selectedFiles.isEmpty {
                Text("\(model.selectedFiles.count) selected").foregroundStyle(.primary)
                    .accessibilityIdentifier("ar.status.selectedCount")
            }
        }
        .font(.callout)
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    func openSelection() {
        // Always dismiss the preview sheet first, so the single ⌘O owner is this path whether it was
        // triggered by the Selection-menu ⌘O (which stays enabled over the sheet) or the sheet's own
        // Open button — otherwise the menu shortcut opens the doc window but orphans the sheet.
        model.showingPreview = false
        let sel = model.documentSelection()
        guard !sel.filePaths.isEmpty else { return }
        openWindow(id: WindowID.document, value: sel)
    }
}


/// One even background behind the window title (W40.fix-reader-titlebar-gradient; reader-1 row 34). On macOS 27 the
/// title bar is see-through and the sidebar list runs up under it, so the title sat half on the sidebar's material and
/// half on the window's background, with a gradient where they met. This fills the window's top safe-area inset (the
/// title bar) with the window background, over the content and under the title, traffic lights and toolbar. On macOS 26,
/// whose bar is opaque, nothing shows. Checked in the VM by `TitleBarUITests`, with the macOS 27 shape simulated (a
/// full-size, transparent title bar with the sidebar coloured under it): split without this, even with it.
struct TitleBarBackdrop: View {
    var body: some View {
        // The reader respects the safe area, so its proxy reports the inset (one that ignores it reports none); the colour is
        // then drawn that far above the content, over the title bar.
        GeometryReader { g in
            Color(nsColor: .windowBackgroundColor)
                .frame(width: g.size.width, height: g.safeAreaInsets.top)
                .offset(y: -g.safeAreaInsets.top)
        }
        .allowsHitTesting(false)   // the title bar still drags the window
        .accessibilityHidden(true)
    }
}

extension View {
    /// An opaque card under an empty state drawn over the list. Without it, its secondary text sat directly on
    /// the alternating row stripes, which in dark mode left it barely legible (W40.fix-reader-visual-polish).
    /// Sized to its content, not the list, so the column headers stay visible around it.
    func emptyStateBackdrop() -> some View {
        fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 440)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// A small library-health readout (data-quality counts). The three counts that have a list filter carry a Show
/// button for it; the filter bar shows those filters only while they are on (W40.fix-reader-health-counts).
/// Below them, the container warnings of every folder, each with its folder and a Show for the file it starts at
/// (W49.reader-ct-warnings-all); the Inspector lists only the selected file's folder.
struct DataQualityView: View {
    // The presented popover owns its observation; passing counts here freezes a snapshot at opening.
    @ObservedObject var model: NavigationModel
    let showNeedsAttention: () -> Void
    let showAmbiguousDates: () -> Void
    var showBothReadStates: () -> Void = {}
    var showContainerWarning: (ContainerWarningRow) -> Void = { _ in }
    var body: some View {
        let q = model.dataQuality
        VStack(alignment: .leading, spacing: 6) {
            Text("Library health").font(.headline)
            row("Total files", q.total)
            row("No date", q.noDate)
            row("No quality", q.noQuality)
            row("Date uncertain", q.dateUncertain)
            row("Box/folder markers", q.markers)
            // W49.reader-ux-gaps-small: a Show, as the other counts with a list filter have.
            filterRow("Both Read + Unread (corrupt)", q.bothReadUnread,
                      help: "Show only files tagged both Read and Unread, to choose one",
                      id: "ar.health.bothReadStates", action: showBothReadStates)
            filterRow("Non-standard PDFs (need attention)", model.needsAttentionCount,
                      help: "Show only non-standard PDFs — files that couldn't be opened, or have no selectable text",
                      id: "ar.health.needsAttention", action: showNeedsAttention)
            filterRow("Ambiguous dates", model.ambiguousDateCount,
                      help: "Show only files with two tags for one date (two Years, Months, Days, Decades or Sent With dates)",
                      id: "ar.health.ambiguousDates", action: showAmbiguousDates)
            let warnings = model.containerCatalog.warnings
            if !warnings.isEmpty { containerWarnings(warnings) }
        }
        .padding(14)
        .frame(width: model.containerCatalog.warnings.isEmpty ? 300 : 380)
    }

    /// The most container warnings listed; the rest are counted.
    static let maxContainerWarnings = 200

    private func containerWarnings(_ warnings: [ContainerFolderWarning]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider().padding(.vertical, 2)
            row("Container warnings", warnings.count, warn: true)
                .accessibilityIdentifier("ar.health.containerWarnings")
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(warnings.prefix(Self.maxContainerWarnings).enumerated()), id: \.offset) { i, w in
                        HStack(alignment: .firstTextBaseline) {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(w.folderName).font(.caption.bold()).lineLimit(1).truncationMode(.head)
                                    .help(w.folderName)
                                Text(w.row.text).font(.caption).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 6)
                            Button("Show") { showContainerWarning(w.row) }
                                .controlSize(.small)
                                .help("Select “\(w.row.start)” in the list.")
                                .accessibilityIdentifier("ar.health.containerWarning.\(i).show")
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("ar.health.containerWarning.\(i)")
                    }
                    if warnings.count > Self.maxContainerWarnings {
                        Text("and \(warnings.count - Self.maxContainerWarnings) more.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 260)
        }
    }
    private func filterRow(_ label: String, _ value: Int, help: String, id: String,
                           action: @escaping () -> Void) -> some View {
        HStack {
            row(label, value, warn: value > 0)
            Button("Show", action: action)
                .controlSize(.small)
                .disabled(value == 0)
                .help(help)
                .accessibilityLabel("Show \(label.lowercased())")
                .accessibilityIdentifier(id)
        }
    }
    private func row(_ label: String, _ value: Int, warn: Bool = false) -> some View {
        HStack {
            Text(label); Spacer()
            Text("\(value)").foregroundStyle(warn ? .orange : .secondary).monospacedDigit()
        }
    }
}

/// NSObject trampoline for the AppKit context menu — routes `NSMenuItem` actions to
/// W23.m4 — the navigation window's two page-link duties, kept off the main `body` (which is already at
/// the compiler's type-check limit):
///  * publish the `ArchiveLinkTarget` for this scene, so "Copy Archive Link to This Page" is enabled
///    over the preview sheet exactly as it now is in a document window;
///  * turn a `revealAndSelect` page request into an actual `openWindow`, since only a View holds that
///    Environment action. Observing the COUNTER (not the payload) means two links to the same page both
///    open, and the payload carries the 1-based PDF page the link cited.
extension View {
    func archivePageLinkBridge(model: NavigationModel,
                               context: ArchiveLinkContext,
                               openWindow: OpenWindowAction) -> some View {
        focusedSceneValue(\.archiveLinkContext, context)
            .onChange(of: model.openViewerRequest) {
                guard let sel = model.openViewerSelection, !sel.filePaths.isEmpty else { return }
                openWindow(id: WindowID.document, value: sel)
            }
    }
}

/// `NavigationModel` methods. Retained by the `NSMenu` via `objc_setAssociatedObject`.
@MainActor
final class ContextMenuActions: NSObject, NSMenuItemValidation {
    let model: NavigationModel
    let openSelection: () -> Void
    init(model: NavigationModel, openSelection: @escaping () -> Void) {
        self.model = model; self.openSelection = openSelection
    }
    @objc func openInDocView()    { openSelection() }
    @objc func preview()          { model.showingPreview = true }
    @objc func showInAllFiles()   { model.showInAllFiles() }
    @objc func revealInFinder()   { model.revealInFinder() }
    @objc func openInDefaultApp() { model.openInDefaultApp() }
    @objc func copyLinks()        { model.copyLinks() }
    @objc func copyArchiveLinks() { model.copyArchiveLinks() }
    @objc func copyArchivalLocation() { model.copyArchivalLocation() }
    @objc func newNoteInArchiveNotes() { model.newNoteInArchiveNotes() }
    @objc func exportResearch(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let format = ResearchExportFormat(rawValue: value)
        else { return }
        model.exportResearch(format)
    }

    @objc func exportToZotero() { model.exportToZotero() }
    @objc func addToZotero() { model.addToZotero() }
    @objc func exportWithCatalogue() { model.exportWithCatalogue() }
    @objc func exportSharingCopy() { model.exportWithCatalogue(sharing: true) }
    @objc func reviewDocuments() { model.showingManualReview = true }
    @objc func saveCombinedSegments() { model.prepareCombinedSegments() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(saveCombinedSegments): return model.canPrepareCombinedSegments
        case #selector(newNoteInArchiveNotes): return model.selectedFiles.count == 1
        default: return true
        }
    }

    @objc func markRead()         { model.mark(.read) }
    @objc func markUnread()       { model.mark(.unread) }
    @objc func toggleFlag()       { model.toggleFlagSelection() }
    @objc func togglePoorOCR()    { model.togglePoorOCR() }
    @objc func improveOCR()       { model.improveOCR() }
    @objc func editTags()         { model.showingEditor = true }
    @objc func selectDocRun()     { model.extendSelectionToDocumentRun() }
    @objc func setDisplayCalendar(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let calendar = DisplayCalendar(rawValue: raw) else { return }
        model.setDisplayCalendar(calendar)
    }
}

/// The unfiltered cloud sets the range so hiding rare tags does not rescale the slider while dragging.
/// Include a remembered threshold above this scope's counts so opening a smaller folder never changes it.
struct TagCloudThresholdControl: View {
    @Binding var minimumCount: Int
    let maximumCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(minimumCount == 1 ? "Showing every tag" : "On at least \(minimumCount) files")
                .font(.caption).foregroundStyle(.primary)
            Slider(value: Binding(get: { Double(minimumCount) },
                                  set: { minimumCount = Int($0.rounded()) }),
                   in: 1...Double(max(2, maximumCount + 1, minimumCount)), step: 1)
                .controlSize(.small)
                .help("Hide the tags used on fewer files than this")
                .accessibilityLabel("Minimum files per tag")
                .accessibilityValue("\(minimumCount)")
        }
    }
}

struct OCRSearchUnavailableView: View {
    let rescan: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ContentUnavailableView(
                "OCR search unavailable", systemImage: "exclamationmark.triangle",
                description: Text("Reader couldn’t open the search index. Try rescanning the archive folder."))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("ar.empty.ocrSearchUnavailable")
            Button("Rescan", action: rescan)
                .accessibilityIdentifier("ar.empty.rescan")
                .padding(.bottom, 16)
        }
    }
}
