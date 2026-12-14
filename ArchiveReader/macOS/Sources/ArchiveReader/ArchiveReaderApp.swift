import SwiftUI
import ArchiveCoreUI
import AppKit
import ArchiveCore

/// Archive Reader — a native macOS app for reading & triaging tagged historical-document PDFs.
///
/// Two kinds of window: a single **navigation** window (Finder-Smart-Folder-like browser) and
/// **document** windows opened with a user-chosen selection of files. Settings via ⌘,.
///
/// SAFETY: this app never deletes, moves, renames, or alters any archive file's bytes/location. It edits
/// macOS Finder tags only through `TagWriter` (routed to `ArchiveCore.CoordinatedTagWriter`; see CLAUDE.md
/// → Safety Protocol), and writes the archive root's `.archive-suite-root.json` identity marker once if absent.
@main
struct ArchiveReaderApp: App {
    @NSApplicationDelegateAdaptor(ReaderAppDelegate.self) private var appDelegate
    // Observed so a size change (persisted on window close) re-evaluates `documentDefaultSize`, and the
    // next document window OPENS at that size — no open-small-then-resize flash (DV-1).
    @AppStorage(SettingsKey.viewerWinW) private var viewerWinW = 0.0
    @AppStorage(SettingsKey.viewerWinH) private var viewerWinH = 0.0

    @StateObject private var deepLinkRouter = DeepLinkRouter()
    /// W23.m4: the granted root + its marker, mirrored out of the navigation window so a DOCUMENT
    /// window (a separate scene, which owns no `NavigationModel`) can publish the focused link target
    /// the "Copy Archive Link to This Page" command needs.
    @StateObject private var linkContext = ArchiveLinkContext()

    /// Demote the process when it is only acting as a unit-test host, so `xcodebuild test
    /// -only-testing:ArchiveReaderTests` never takes the owner's screen (→ `ArchiveTestHost`).
    init() {
        MainActor.assumeIsolated {
            ArchiveTestHost.suppressWindowsIfUnitTestHost()
#if DEBUG
            let appearanceForced = UITestAppearance.applyIfRequested()   // the layout guard's light/dark passes (W40.e9)
            TransientRecorder.startIfRequested()  // the transient-state check (W40.e13)
            ReaderUITestDefaults.clearStoredStateIfUITest()
#else
            let appearanceForced = false
#endif
            // The Appearance setting (W48.appearance-reader), before the first window; a UI test's forced mode wins.
            if !appearanceForced { AppAppearance.follow() }
            TextUndoGuard.install()   // ⌘Z in a text field undoes the typing, not a tag change (S-001)
        }
    }

    var body: some Scene {
        // Under a unit-test host the navigation window renders `HiddenWindowStub` instead of its real
        // content, so nothing reaches the owner's screen (→ `ArchiveTestHost`). The branch has to live
        // here in the `ViewBuilder` rather than around the scenes: `SceneBuilder` has no `buildEither`,
        // so a conditional at scene level doesn't compile. The document `WindowGroup` below needs no
        // guard — it never auto-opens at launch.
        Window("Archive Reader", id: WindowID.navigation) {
            if ArchiveTestHost.isUnitTestHost {
                ArchiveTestHost.HiddenWindowStub()
            } else {
                NavigationWindowView(model: deepLinkRouter.navigationModel())
                    .environmentObject(deepLinkRouter)
                    .environmentObject(linkContext)
                    .task {
                        ReaderShortcutBridge.shared.router = deepLinkRouter
                        ReaderShortcutBridge.shared.flushIfReady()
                    }
                    .onOpenURL { url in
                        NSApp.activate(ignoringOtherApps: true)
                        deepLinkRouter.handle(url)
                    }
            }
        }
        .commands {
            ArchiveReaderCommands(router: deepLinkRouter)
            DiagnosticsCommands(guideAnchor: DiagnosticsCommands.readerGuideAnchor)
            UpdateCheckCommands()
        }

        WindowGroup(id: WindowID.document, for: DocumentSelection.self) { $selection in
            DocumentWindowView(selection: selection)
                .environmentObject(linkContext)   // W23.m4: page links are writable from here too
                .environmentObject(deepLinkRouter)   // its `nav` is what the Tags menu writes through here
        }
        .defaultSize(documentDefaultSize)   // DV-1: open at the remembered size (or the full screen) — no post-show resize flash

        // Window ▸ Tags (W40.tag-window-reader): every tag in the library, with rename, merge and remove.
        Window("Tags", id: WindowID.tags) {
            if ArchiveTestHost.isUnitTestHost {
                ArchiveTestHost.HiddenWindowStub()
            } else {
                ReaderTagsWindow()
                    .environmentObject(deepLinkRouter)
                    .background(WindowAccessor { $0.tabbingMode = .disallowed })
            }
        }
        .defaultSize(width: 560, height: 640)

        Settings {
            OptionsView()
                .environmentObject(deepLinkRouter)   // the navigation window's root, for Excluded folders
                .background(WindowAccessor { $0.tabbingMode = .disallowed })
        }
    }

    /// The document window's initial size: the user's last-remembered size (tracked via @AppStorage so
    /// this re-evaluates when it changes), else the full screen.
    private var documentDefaultSize: CGSize {
        (viewerWinW > 200 && viewerWinH > 200)
            ? CGSize(width: viewerWinW, height: viewerWinH)
            : (NSScreen.main?.visibleFrame.size ?? CGSize(width: 1400, height: 900))
    }
}

enum WindowID {
    static let navigation = "navigation"
    static let document = "document"
    static let tags = "tags"
}

/// The payload that opens a document window: the files the user chose to read together.
/// The user decides grouping (the app never auto-groups). Carries paths for now; will carry
/// stable, security-scoped bookmark identity as the file layer matures.
struct DocumentSelection: Codable, Hashable {
    var filePaths: [String]
    /// The **1-based PDF page** an incoming `archivereader://reveal?…&page=` link cited, so the window
    /// opens on it (W23.m4 defect 3). `nil` for an ordinary open, and **additive**: it decodes as `nil`
    /// from any window value persisted before this field existed, so scene restoration is unaffected.
    var initialPage: Int? = nil
    /// A deep link may pin the exact partner it cited; empty is a pinned no-partner result.
    var jpegRelativePath: String? = nil
    var pinsJPEGPartner: Bool = false
    /// Explicitly opening a second view of a page gives it its own SwiftUI window identity.
    var comparisonID: UUID? = nil

    private enum CodingKeys: String, CodingKey {
        case filePaths, initialPage, jpegRelativePath, pinsJPEGPartner, comparisonID
    }

    init(filePaths: [String], initialPage: Int? = nil, jpegRelativePath: String? = nil,
         pinsJPEGPartner: Bool = false, comparisonID: UUID? = nil) {
        self.filePaths = filePaths
        self.initialPage = initialPage
        self.jpegRelativePath = jpegRelativePath
        self.pinsJPEGPartner = pinsJPEGPartner
        self.comparisonID = comparisonID
    }

    /// Keep scene-restoration payloads written before JPEG links readable.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        filePaths = try values.decode([String].self, forKey: .filePaths)
        initialPage = try values.decodeIfPresent(Int.self, forKey: .initialPage)
        jpegRelativePath = try values.decodeIfPresent(String.self, forKey: .jpegRelativePath)
        pinsJPEGPartner = try values.decodeIfPresent(Bool.self, forKey: .pinsJPEGPartner) ?? false
        comparisonID = try values.decodeIfPresent(UUID.self, forKey: .comparisonID)
    }
}
