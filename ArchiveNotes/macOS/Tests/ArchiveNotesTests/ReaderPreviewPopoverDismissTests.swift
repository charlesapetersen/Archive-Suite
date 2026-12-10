// ReaderPreviewPopoverDismissTests.swift — W50.rc2-notes-s173-verify (S-173)
//
// A source preview the user has dismissed must stay dismissed: the transient "searching" popover can be
// closed by AppKit on an outside click while its basename search or download is still running, and the
// answer used to open a result popover anyway, with the archive's security scope still held.
//
// The popover never goes on screen here (`showPopover` is a no-op), and AppKit's transient close is
// stood in for by the notification it posts, so the whole flow runs with nothing drawn.

import AppKit
import SwiftUI
import Testing
import Foundation
@testable import ArchiveNotes
@testable import ArchiveCore
import ArchiveNotesCore

@MainActor
@Suite("ReaderPreviewPopover dismissal")
struct ReaderPreviewPopoverDismissTests {

    private func makeScratchRoot() throws -> (URL, RootMarker) {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ArchiveNotes-s173-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let marker = RootMarker(guid: UUID(), name: tmp.lastPathComponent, kind: .reader, createdAt: Date())
        try JSONEncoder().encode(marker).write(to: tmp.appendingPathComponent(RootMarker.filename), options: .atomic)
        return (tmp, marker)
    }

    /// A chip view inside a window that is never ordered on screen, so `view.window != nil` holds.
    private func makeAnchor() -> (NSWindow, NSView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                              styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = NSView(frame: NSRect(x: 10, y: 10, width: 40, height: 20))
        window.contentView?.addSubview(view)
        return (window, view)
    }

    private func anchor(_ guid: UUID, _ rel: String) -> SourceAnchor {
        SourceAnchor(link: DurableLink.readerReveal(rootGUID: guid, relativePath: rel, page: 1).url.absoluteString)
    }

    /// What AppKit does when a transient popover is closed by a click elsewhere.
    private func simulateOutsideClick(on pop: NSPopover?) {
        NotificationCenter.default.post(name: NSPopover.didCloseNotification, object: pop)
    }

    @Test("A searching preview dismissed by an outside click opens no result and gives back its scope")
    func dismissedSearchStaysDismissed() async throws {
        let (root, marker) = try makeScratchRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        try await ScratchDefaults.with { defaults in
            let store = ReaderRootStore(defaults: defaults)
            let starts = ScopeCallLog()
            let stops = ScopeCallLog()
            store.startScope = { starts.record($0); return true }
            store.stopScope = { stops.record($0) }
            #expect(store.grantRoot(root).refusal == nil)

            let resolver = ReaderLinkResolver(rootStore: store)
            let preview = ReaderPreviewPopover(resolver: resolver,
                                               chooser: ReaderRootChooser(rootStore: store, resolver: resolver))
            preview.showPopover = { _, _ in }
            let (gate, release) = AsyncStream<Void>.makeStream()
            preview.searchMissing = { guid, rel, progress in
                for await _ in gate { break }
                return await resolver.resolve(rootGUID: guid, relativePath: rel, progress: progress)
            }

            let (window, view) = makeAnchor()
            defer { window.close() }
            preview.show(for: anchor(marker.guid, "gone/missing.pdf"), relativeTo: view)
            let searching = try #require(preview.currentPopover, "the searching popover is up")
            let task = try #require(preview.inFlightTask)

            simulateOutsideClick(on: searching)
            release.yield(())
            release.finish()
            await task.value

            #expect(preview.currentPopover == nil, "a dismissed preview must not reopen with its result")
            #expect(resolver.scopedRootGUID == nil, "the dismissed preview still holds the archive's scope")
            #expect(stops.urls.count == starts.urls.count, "scope starts and stops must balance")
        }
    }

    @Test("Choosing the archive through the preview still shows the result when the picker returns")
    func folderPickerStillPresentsResult() async throws {
        let (root, marker) = try makeScratchRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        try await ScratchDefaults.with { defaults in
            let store = ReaderRootStore(defaults: defaults)
            let starts = ScopeCallLog()
            let stops = ScopeCallLog()
            store.startScope = { starts.record($0); return true }
            store.stopScope = { stops.record($0) }

            let resolver = ReaderLinkResolver(rootStore: store)
            let chooser = ReaderRootChooser(rootStore: store, resolver: resolver)
            let preview = ReaderPreviewPopover(resolver: resolver, chooser: chooser)
            preview.showPopover = { _, _ in }

            let (window, view) = makeAnchor()
            defer { window.close() }
            preview.show(for: anchor(marker.guid, "gone/missing.pdf"), relativeTo: view)
            let host = try #require(preview.currentPopover?.contentViewController
                                    as? NSHostingController<PreviewMessageView>)
            #expect(host.rootView.message == ReaderPreviewPopover.noAccessMessage)
            let choose = try #require(host.rootView.action)
            let noAccess = preview.currentPopover

            // The open panel takes the transient popover down on its way up.
            chooser.pickFolder = { [weak preview] in
                NotificationCenter.default.post(name: NSPopover.didCloseNotification,
                                                object: preview?.currentPopover)
                return root
            }
            chooser.confirmCloudDrive = { _ in true }
            choose.perform()
            let task = try #require(preview.inFlightTask)
            await task.value

            let result = try #require(preview.currentPopover?.contentViewController
                                      as? NSHostingController<PreviewMessageView>,
                                      "the picker's answer must still be shown")
            #expect(result.rootView.message == "Source file not found in the archive.")
            #expect(resolver.scopedRootGUID == marker.guid, "the shown result keeps its scope")

            // A late close of a popover this class already replaced is not the user dismissing the result.
            simulateOutsideClick(on: noAccess)
            #expect(preview.currentPopover?.contentViewController === result)
            #expect(resolver.scopedRootGUID == marker.guid)

            // Dismissing the result gives the scope back.
            simulateOutsideClick(on: preview.currentPopover)
            #expect(preview.currentPopover == nil)
            #expect(resolver.scopedRootGUID == nil)
            #expect(stops.urls.count == starts.urls.count)
        }
    }

    @Test("A preview whose chip goes away while it searches gives back its scope")
    func removedChipReleasesScope() async throws {
        let (root, marker) = try makeScratchRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        try await ScratchDefaults.with { defaults in
            let store = ReaderRootStore(defaults: defaults)
            let starts = ScopeCallLog()
            let stops = ScopeCallLog()
            store.startScope = { starts.record($0); return true }
            store.stopScope = { stops.record($0) }
            #expect(store.grantRoot(root).refusal == nil)

            let resolver = ReaderLinkResolver(rootStore: store)
            let preview = ReaderPreviewPopover(resolver: resolver,
                                               chooser: ReaderRootChooser(rootStore: store, resolver: resolver))
            preview.showPopover = { _, _ in }
            let (gate, release) = AsyncStream<Void>.makeStream()
            preview.searchMissing = { guid, rel, progress in
                for await _ in gate { break }
                return await resolver.resolve(rootGUID: guid, relativePath: rel, progress: progress)
            }

            let (window, view) = makeAnchor()
            defer { window.close() }
            preview.show(for: anchor(marker.guid, "gone/missing.pdf"), relativeTo: view)
            let task = try #require(preview.inFlightTask)

            view.removeFromSuperview()
            release.yield(())
            release.finish()
            await task.value

            #expect(preview.currentPopover == nil)
            #expect(resolver.scopedRootGUID == nil, "the chip is gone, so nothing reads the archive")
            #expect(stops.urls.count == starts.urls.count)
        }
    }
}
