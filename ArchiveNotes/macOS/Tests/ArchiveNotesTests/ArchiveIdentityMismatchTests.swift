// ArchiveIdentityMismatchTests.swift — S-170 (W50.rc2-notes-s170-verify): a saved grant whose folder has since been
// replaced by a different archive must not read that archive's PDFs for a link to the original.
//
// Every root is a temporary Reader-shaped folder with its own marker; nothing outside them is read.

import Testing
import Foundation
import AppKit
import CoreGraphics
import ArchiveCore
@testable import ArchiveNotes
import ArchiveNotesCore

@MainActor
@Suite("A replaced archive folder is refused for the original archive's links (S-170)")
struct ArchiveIdentityMismatchTests {
    private let relative = "Archival Photos/Hoover Institution Archives/Glotzer Papers/Box 17/0002.pdf"

    /// A marked root with one inky PDF and a container file, so preview, thumbnail, location line and
    /// Zotero sources all have something to read.
    private func makeRoot(at root: URL, name: String) throws -> RootMarker {
        let box = root.appendingPathComponent(ContainerLookup.mainDirectoryName, isDirectory: true)
            .appendingPathComponent("Hoover Institution Archives/Glotzer Papers/Box 17", isDirectory: true)
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        let marker = RootMarker(guid: UUID(), name: name, kind: .reader, createdAt: Date())
        try JSONEncoder().encode(marker).write(to: root.appendingPathComponent(RootMarker.filename), options: .atomic)
        let main = root.appendingPathComponent(ContainerLookup.mainDirectoryName, isDirectory: true)
        try ContainerFileStore.writeLevelMap(ContainerLevelMap(levels: [.repository, .collection, .box]), root: main,
                                             expecting: nil)
        try ContainerFileStore.write(ContainerFile(runs: [ContainerRun(start: "0001.pdf", level: .folder, fields:
            ContainerFieldSet([.folder: ContainerValue("Folder 8", source: .user)]))]), directory: box, expecting: nil)
        try writeInkyPDF(to: box.appendingPathComponent("0002.pdf"))
        return marker
    }

    private func writeInkyPDF(to url: URL) throws {
        let page = CGRect(x: 0, y: 0, width: 400, height: 520)
        let data = NSMutableData()
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        var mediaBox = page
        let context = try #require(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        context.beginPDFPage(nil)
        context.setFillColor(NSColor.black.cgColor)
        context.fill(CGRect(x: 80, y: 100, width: 240, height: 320))
        context.endPDFPage()
        context.closePDF()
        try (data as Data).write(to: url, options: .atomic)
    }

    private func scratchDefaults() -> UserDefaults {
        let suite = "ArchiveNotesTests.ArchiveIdentityMismatch.\(UUID().uuidString)"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        return UserDefaults(suiteName: suite)!
    }

    private func anchor(_ marker: RootMarker) -> SourceAnchor {
        SourceAnchor(link: DurableLink.readerReveal(rootGUID: marker.guid, relativePath: relative, page: 1)
            .url.absoluteString, display: "0002.pdf — p. 1", page: 1)
    }

    private struct Reads {
        let exact: FastLinkResolution
        let thumbnail: Data?
        let line: String?
        let sources: [ZoteroSource]?
    }

    /// Every read S-170 names, each from fresh caches so a result from before the swap cannot answer.
    private func readAll(_ store: ReaderRootStore, _ marker: RootMarker, scratch: URL) async -> Reads {
        let resolver = ReaderLinkResolver(rootStore: store)
        let renderer = SourceBlockThumbnailRenderer(
            rootStore: store,
            thumbnailer: PDFThumbnailer(cacheDirectory: scratch.appendingPathComponent("cache-\(UUID())")))
        let info = SourceArchiveInfo(rootStore: store)
        let exact = resolver.resolveExact(rootGUID: marker.guid, relativePath: relative)
        resolver.releaseRootScope()
        return Reads(exact: exact, thumbnail: await renderer.png(for: anchor(marker)),
                     line: await info.containerLine(for: anchor(marker)),
                     sources: await info.zoteroSources(for: anchor(marker)))
    }

    @Test("Preview, thumbnail, location line and Zotero sources refuse a different archive at the granted path")
    func replacedArchiveIsRefusedAndReGrantWorks() async throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("ArchiveIdentityMismatch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let path = scratch.appendingPathComponent("Archive", isDirectory: true)
        let original = try makeRoot(at: path, name: "Original")
        let store = ReaderRootStore(defaults: scratchDefaults())
        try #require(store.grantRoot(path).marker?.guid == original.guid)

        // Control: the original archive at its granted location reads normally.
        let before = await readAll(store, original, scratch: scratch)
        #expect(before.exact == .decided(.resolved(path.appendingPathComponent(relative))))
        #expect(before.thumbnail != nil)
        #expect(before.line != nil)
        #expect(before.sources?.isEmpty == false)

        // The original moves away and a differently marked archive takes its former path.
        let moved = scratch.appendingPathComponent("Original moved", isDirectory: true)
        try FileManager.default.moveItem(at: path, to: moved)
        let other = try makeRoot(at: path, name: "Other")
        try #require(other.guid != original.guid)

        let after = await readAll(store, original, scratch: scratch)
        #expect(after.exact == .decided(.needsRootGrant(guid: original.guid)),
                "the preview opened the other archive's PDF: \(after.exact)")
        #expect(after.thumbnail == nil, "the thumbnail was drawn from the other archive")
        #expect(after.line == nil, "the location line was read from the other archive")
        #expect(after.sources == nil, "Zotero sources were gathered from the other archive")

        // The other archive's own links are unaffected once it is granted.
        try #require(store.grantRoot(path).marker?.guid == other.guid)
        #expect(await readAll(store, other, scratch: scratch).exact
                == .decided(.resolved(path.appendingPathComponent(relative))))

        // Re-granting the original at its new location reads it again.
        try #require(store.grantRoot(moved).marker?.guid == original.guid)
        let regranted = await readAll(store, original, scratch: scratch)
        #expect(regranted.exact == .decided(.resolved(moved.appendingPathComponent(relative))))
        #expect(regranted.thumbnail != nil)
        #expect(regranted.line != nil)
        #expect(regranted.sources?.isEmpty == false)
    }

    @Test("A scope started for a replaced folder is given back, and an unmarked folder at the path is refused too")
    func freshScopeOnAReplacedFolderIsStopped() async throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("ArchiveIdentityMismatch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let path = scratch.appendingPathComponent("Archive", isDirectory: true)
        let original = try makeRoot(at: path, name: "Original")
        let store = ReaderRootStore(defaults: scratchDefaults())
        var started: [URL] = [], stopped: [URL] = []
        store.startScope = { started.append($0); return true }
        store.stopScope = { stopped.append($0) }
        try #require(store.grantRoot(path).marker?.guid == original.guid)
        store.stopAccessing(guid: original.guid)
        try #require(stopped.count == 1)

        // An unmarked folder (a plain copy of the documents) takes the path.
        try FileManager.default.moveItem(at: path, to: scratch.appendingPathComponent("Original moved"))
        try FileManager.default.createDirectory(at: path.appendingPathComponent(relative).deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try writeInkyPDF(to: path.appendingPathComponent(relative))

        let resolver = ReaderLinkResolver(rootStore: store)
        #expect(resolver.resolveExact(rootGUID: original.guid, relativePath: relative)
                == .decided(.needsRootGrant(guid: original.guid)))
        #expect(started.count == 2 && stopped.count == 2, "started \(started.count), stopped \(stopped.count)")
        #expect(store.knownRoot(for: original.guid) == path, "the grant itself stays for a later re-grant")
    }
}
