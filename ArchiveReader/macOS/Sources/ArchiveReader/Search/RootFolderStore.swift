import Foundation
import Combine
import ArchiveCore

/// Persists (as a security-scoped bookmark) the archive root folder the user granted, so v1 can
/// search + read within the sandbox across launches. The only access granted is to that folder;
/// `TagWriter`'s metadata-only writes happen within this scope. Non-sandboxed whole-Mac search is a
/// planned switch (see `CLAUDE.md` §Stack & Build — access is meant to sit behind this abstraction).
@MainActor
final class RootFolderStore: ObservableObject {
    /// Mirrored to `ImproveOCRArchive`, which keys the OCR Poor flag records by the primary root (W44.reocr-reader)
    /// and keeps the Improve OCR folder out of every granted root (S-158).
    @Published private(set) var root: URL? {
        didSet {
            if isPrimary { ImproveOCRArchive.shared.rootURL = root }
            ImproveOCRArchive.shared.setGrant(root, for: ObjectIdentifier(self))
        }
    }

    /// The prefix every path a discovery pass reports under `root` is spelled with — computed once
    /// here, at adoption, and `nil` exactly when there is no root.
    ///
    /// **This, not `root.path`, is what a discovered path must be compared against.** The enumerator
    /// hands back fully `realpath`-resolved paths, so under any root whose spelling differs from its
    /// resolved one — a symlinked component, or merely an aliased ancestor like `/var/folders` →
    /// `/private/var/folders` — a comparison against `root.path` rejects every path the walk just
    /// produced. (`W26.symroot-fu1`; the primitive and its measurements are
    /// `CorpusWalker.discoveredPathPrefix`.)
    ///
    /// ⛔ **In-memory only, and for comparison only.** It is never persisted (never near
    /// `archiveRootBookmark` — the 2026-07-11 incident) and never opened: it carries no security
    /// scope, so `root` remains the only URL any I/O may go through.
    @Published private(set) var discoveredPathPrefix: String?

    /// The granted root's link identity, including *why* it is unusable when it is. (W23.m6)
    @Published private(set) var markerState: RootMarkerState = .noRoot

    /// The marker durable links may be minted from — `nil` whenever the identity is degraded, so a
    /// GUID that only exists in memory (or one we failed to read) can never reach a copied link.
    var rootMarker: RootMarker? { markerState.durableMarker }

    /// Container-only identity for display preferences, never used to mint links or validate caches.
    /// Aliases by path and, once available, durable GUID keep choices stable across marker creation/moves.
    @Published private(set) var preferenceGUID: UUID?

    // A successful start is balanced even when the navigation model is destroyed.
    private final class Access {
        let url: URL
        init(_ url: URL) { self.url = url }
        deinit { url.stopAccessingSecurityScopedResource() }
    }

    private var accessing: Access?
    private let key: String
    private var sessionBookmark: Data?
    private var isFixture: Bool {
#if DEBUG
        return defaults.string(forKey: "ARUITestRootPath") != nil
#else
        return false
#endif
    }
    var exclusionIdentity: String? {
        root.map { root in
            ReaderRootIdentity.capture(root)?.key
                ?? Data(root.path.utf8).base64EncodedString()
        }
    }

    var bookmark: Data? { isFixture ? sessionBookmark : defaults.data(forKey: key) }

    private func saveBookmark(_ data: Data?) {
        if isFixture { sessionBookmark = data }
        else if let data { defaults.set(data, forKey: key) }
        else { defaults.removeObject(forKey: key) }
    }
    /// Injected so the adoption path — which WRITES `archiveRootBookmark` — is testable without going
    /// anywhere near the owner's real root (the 2026-07-11 incident). Production always passes
    /// `.standard`; only tests pass a throwaway suite.
    private let defaults: UserDefaults
    private var isPrimary: Bool { key == "archiveRootBookmark" }
    var hasSavedBookmark: Bool { bookmark != nil }

    init(defaults: UserDefaults = .standard, bookmarkKey: String = "archiveRootBookmark") {
        self.defaults = defaults
        self.key = bookmarkKey
#if DEBUG
        // XCUITest sets -ARUITestRootPath <path> via launchArguments. The argument domain is
        // volatile (never written to disk), so this can never shadow a normal launch. We set
        // `root` directly without persisting a bookmark and without reading/writing
        // `archiveRootBookmark` — the real root is never touched.
        if bookmarkKey == "archiveRootBookmark",
           let path = defaults.string(forKey: "ARUITestRootPath"), !path.isEmpty {
            adoptTestRoot(URL(fileURLWithPath: path, isDirectory: true))
            return
        }
#endif
        resolveSaved()
    }

    deinit { ImproveOCRArchive.shared.setGrant(nil, for: ObjectIdentifier(self)) }

    /// Why a chosen folder could not be adopted. Returned so the caller can *say so* — until
    /// `W26.symroot-fu1` both failures were an `NSLog` and nothing else, i.e. a pick that left the
    /// window with no root, no scan and no explanation.
    enum RootPickRefusal: Equatable, Sendable {
        /// The folder cannot be opened at all: missing, permission-denied, a dangling symlink, an
        /// `ELOOP` cycle, or not a directory.
        case unreadable(URL)
        /// It opens, but macOS refused to mint a security-scoped bookmark for it, so access could
        /// not survive the launch — adopting it anyway would work until the next one and then not.
        case couldNotBookmark(URL, String)
        /// A File ▸ Open Recent folder whose bookmark no longer opens it: moved, deleted, or on a disk not connected.
        case recentUnavailable(String)
        case overlappingFolder

        var message: String {
            switch self {
            case .overlappingFolder:
                return "That folder is already open or overlaps another open archive folder."
            case let .recentUnavailable(name):
                return "Could not open “\(name)”. It may have been moved, renamed or deleted, "
                    + "or its disk may not be connected."
            case let .unreadable(url):
                return "Could not open “\(url.lastPathComponent)”. "
                    + "Check that the folder still exists and that you have permission to read it."
            case let .couldNotBookmark(url, _):
                return "Could not keep access to “\(url.lastPathComponent)”, so it was not opened."
            }
        }
    }

    /// Set the archive root from a user-selected folder (via an open panel).
    ///
    /// Returns `nil` when the folder was adopted, otherwise why it was refused.
    ///
    /// The folder is adopted as `CorpusWalker.canonicalRoot(url)` rather than as picked, because
    /// `bookmarkData(options: .withSecurityScope)` **cannot open a symbolic link** — measured
    /// 2026-08-06, it throws `NSCocoaErrorDomain 256` "Could not open() the item" for a link to a
    /// perfectly readable directory while succeeding on that same directory. So before this, picking
    /// a symlinked folder threw straight into the `catch` below and the user was told nothing at all.
    /// It differs from the picked URL *only* for a symlinked final component (`canonicalRoot` returns
    /// every other root byte-unchanged), so no root that works today can shift — and the bookmark is
    /// minted for the same URL that is adopted, so the scope belongs to the root we keep.
    @discardableResult
    func setRoot(_ url: URL, allows: (URL) -> Bool = { _ in true }) -> RootPickRefusal? {
        guard let target = CorpusWalker.canonicalRoot(url) else { return .unreadable(url) }
        guard allows(target) else { return .overlappingFolder }
        // `target` is freshly chosen in an open panel (accessible this session). Persist a
        // security-scoped bookmark to regain access on relaunch, then adopt the new scope and release
        // the previous one.
        do {
            let data = try target.bookmarkData(options: .withSecurityScope,
                                               includingResourceValuesForKeys: nil, relativeTo: nil)
            var stale = false
            if let scoped = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil,
                                     bookmarkDataIsStale: &stale), scoped.startAccessingSecurityScopedResource() {
                accessing = Access(scoped)
            } else {
                accessing = target.startAccessingSecurityScopedResource() ? Access(target) : nil
            }
            adopt(target)
            saveBookmark(data)
            // Choosing a folder gives it its archive identity, so Notes accepts the folder the Reader
            // is showing with no further step (owner, W40.root-marker-auto, 2026-11-06). This is the
            // Core Directive's one named write into the archive root. A folder that cannot be written
            // still opens: the state is then `.degraded`, and a link copy says why it is refused.
            ensureMarker()
            return nil
        } catch {
            NSLog("RootFolderStore: could not bookmark \(target.path): \(error)")
            return .couldNotBookmark(target, "\(error)")
        }
    }

    /// Set the archive root from a File ▸ Open Recent bookmark (W49.reader-ux-gaps-small), as `reResolveSavedRoot`
    /// adopts the saved one. Nothing is written unless the folder opens: a dead entry leaves the current root and
    /// `archiveRootBookmark` as they were.
    @discardableResult
    func setRoot(bookmark data: Data, name: String, ensureIdentity: Bool = true,
                 allows: (URL) -> Bool = { _ in true }) -> RootPickRefusal? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else { return .recentUnavailable(name) }
        guard url.startAccessingSecurityScopedResource() else { return .recentUnavailable(name) }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            url.stopAccessingSecurityScopedResource()
            return .recentUnavailable(name)
        }
        guard allows(url) else {
            url.stopAccessingSecurityScopedResource()
            return .overlappingFolder
        }
        // Refreshed while access is held, as `reResolveSavedRoot` does.
        let saved = stale ? (try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil,
                                                   relativeTo: nil)) ?? data : data
        saveBookmark(saved)
        accessing = Access(url)
        adopt(url)
        if ensureIdentity { ensureMarker() }   // as a pick does: the folder chosen gets its archive identity
        return nil
    }

    func clear() {
        saveBookmark(nil)
        disconnect()
    }

    func disconnect() {
        accessing = nil
        root = nil
        discoveredPathPrefix = nil
        preferenceGUID = nil
        markerState = .noRoot
    }

    /// Re-resolve the persisted bookmark after FSEvents reports RootChanged/Mount/Unmount.
    ///
    /// A moved granted directory can resolve to a new path; a removed/ejected one becomes no root
    /// rather than leaving the library watching a dead pathname. The bookmark remains persisted so a
    /// later window activation can retry after the volume is mounted again.
    @discardableResult
    func reResolveSavedRoot(allows: (URL) -> Bool = { _ in true }) -> URL? {
        guard let data = bookmark else {
            disconnect()
            return nil
        }
        var stale = false
        do {
            let url = try URL(resolvingBookmarkData: data, options: .withSecurityScope,
                              relativeTo: nil, bookmarkDataIsStale: &stale)
            // A resolved bookmark MUST have its scope started; if that fails we truly have no access,
            // so leave `root` nil (user re-picks) rather than appearing connected. (Fix)
            guard url.startAccessingSecurityScopedResource() else {
                NSLog("RootFolderStore: saved root is no longer accessible; user must re-pick.")
                disconnect()
                return nil
            }
            guard allows(url) else {
                url.stopAccessingSecurityScopedResource()
                disconnect()
                return nil
            }
            accessing = Access(url)
            adopt(url)
            // Refresh a stale bookmark WHILE access is still held — never drop the scope first. (Fix)
            if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope,
                                                        includingResourceValuesForKeys: nil, relativeTo: nil) {
                saveBookmark(fresh)
            }
            return url
        } catch {
            NSLog("RootFolderStore: could not resolve saved bookmark: \(error)")
            disconnect()
            return nil
        }
    }

    /// The ONE place `root` is set to a usable value, so its comparison spelling can never be
    /// forgotten at one of the three adoption sites (panel pick, bookmark re-resolve, DEBUG fixture).
    ///
    /// `discoveredPathPrefix` deliberately falls back to `url.path` rather than to `nil` if
    /// `realpath` fails: it only fails when the path does not resolve at all, and a root that has
    /// momentarily gone away still needs *a* spelling for the comparisons — the same reasoning that
    /// keeps the primitive from probing openability. Every caller's old behaviour is that fallback.
    private func adopt(_ url: URL) {
        root = url
        discoveredPathPrefix = CorpusWalker.discoveredPathPrefix(for: url) ?? url.path
        markerState = .reading(url)
        updatePreferenceIdentity()
    }

    private func updatePreferenceIdentity(preserving markerlessIdentity: UUID? = nil) {
        guard let url = root else { preferenceGUID = nil; return }
        var identities = defaults.dictionary(forKey: "ar.rootPreferenceIDs") as? [String: String] ?? [:]
        let pathKey = "path:" + Data(url.path.utf8).base64EncodedString()
        let markerKey = rootMarker.map { "marker:" + $0.guid.uuidString }
        // A known durable marker outranks a reused filesystem path. Its alias is recorded when the
        // marker is created, so markerless choices still survive that transition and later moves.
        let identity: UUID
        if let marker = rootMarker, let markerKey {
            identity = identities[markerKey].flatMap(UUID.init(uuidString:)) ?? markerlessIdentity ?? marker.guid
        } else {
            identity = identities[pathKey].flatMap(UUID.init(uuidString:)) ?? UUID()
        }
        preferenceGUID = identity
        identities[pathKey] = identity.uuidString
        if let markerKey { identities[markerKey] = identity.uuidString }
        defaults.set(identities, forKey: "ar.rootPreferenceIDs")
    }

    private func resolveSaved() { _ = reResolveSavedRoot() }

    /// Create the marker if it is absent, else re-read it. The two callers are choosing a folder
    /// (`setRoot`) and an archive-link copy, which still creates one for a root chosen before
    /// W40.root-marker-auto or whose marker was removed while it was open. A relaunch only reads.
    /// Re-read even an already-durable identity: deletion/replacement while open must not mint a
    /// link with a GUID that exists only in memory. Existing damaged/unreadable markers stay intact.
    @discardableResult
    func ensureMarker() -> RootMarker? {
        guard let root else { return nil }
        // Preserve markerless preferences only when the identity was actually absent. A different
        // durable archive substituted while open must retain its own preference namespace.
        let before = RootMarkerState.reading(root)
        let markerlessIdentity = before == .absent ? preferenceGUID : nil
        markerState = .ensuring(root)
        if rootMarker != nil { updatePreferenceIdentity(preserving: markerlessIdentity) }
        return rootMarker
    }

    /// Called after a deliberate archive-link copy has a usable target.
    @discardableResult
    func prepareMarkerForLinkCopy() -> RootMarker? { ensureMarker() }

#if DEBUG
    /// Set root for UI testing without persisting a bookmark. This method does NOT read or write
    /// `archiveRootBookmark` in UserDefaults — the real root bookmark is never touched.
    ///
    /// The fixture path is readable through the UITest-only temporary-exception entitlement, but it
    /// still starts a security scope the way a saved root does: a bookmark minted and resolved in memory,
    /// then `startAccessingSecurityScopedResource()`. Writes made through the exception alone are
    /// stamped `com.apple.quarantine` (flags 0086) even with `user-selected.executable`, while writes
    /// under a held scope are not, so without the scope the UI tests would check a path production
    /// never takes (measured 2026-10-31, W40.fix-reader-tag-quarantine). The scope covers the path,
    /// so `url` itself is adopted unchanged. If either step fails the root is adopted anyway, and the
    /// triage journey's quarantine check then fails.
    private func adoptTestRoot(_ url: URL) {
        var stale = false
        if let data = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil,
                                            relativeTo: nil),
           let scoped = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil,
                                 bookmarkDataIsStale: &stale),
           scoped.startAccessingSecurityScopedResource() {
            accessing = Access(scoped)
        } else {
            NSLog("RootFolderStore: fixture root \(url.path) has no security scope; writes may be quarantined")
        }
        adopt(url)
    }
#endif
}
