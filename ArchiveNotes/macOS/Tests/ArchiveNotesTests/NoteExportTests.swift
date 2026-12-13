import Testing
import AppKit
import PDFKit
@testable import ArchiveNotes
import ArchiveNotesCore
import ArchiveCore

/// W49.notes-export-print — File ▸ Export… and Print…. Every write goes to a scratch folder under the test host's
/// temporary directory; the "library" here is a scratch store made by the test.
@Suite("NoteExportTests — W49.notes-export-print")
@MainActor
struct NoteExportTests {

    private static let png: Data = {
        let image = NSImage(size: NSSize(width: 40, height: 20))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: 40, height: 20).fill()
        image.unlockFocus()
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        return rep.representation(using: .png, properties: [:])!
    }()

    private final class Scratch {
        let root: URL
        let store: URL
        let out: URL
        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("notes-export-\(UUID().uuidString)", isDirectory: true)
            store = root.appendingPathComponent("Library.archivenotes", isDirectory: true)
            out = root.appendingPathComponent("Exported", isDirectory: true)
            try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: root) }

        /// An item folder in the scratch store, with `assets` written into its `assets/`.
        func itemDir(_ id: UUID, assets: [String: Data] = [:]) throws -> URL {
            let dir = NoteStore.itemDir(root: store, id: id)
            let assetsDir = dir.appendingPathComponent("assets", isDirectory: true)
            try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
            for (name, data) in assets { try data.write(to: assetsDir.appendingPathComponent(name)) }
            return dir
        }

        func names(_ folder: URL? = nil) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: (folder ?? out).path)) ?? []).sorted()
        }
    }

    private func item(_ title: String, tags: [String] = [], leading: String? = nil, blocks: [Block] = [],
                      id: UUID = UUID()) -> Item {
        Item(id: id, kind: .note, title: title, date: "1958-03-12", datePrecision: .day, dateUncertain: false,
             quality: nil, tags: tags, zotero: [], roundup: false, created: Date(), modified: Date(), schema: 1,
             blocks: blocks, unknownFrontMatter: [], trailingBodyRaw: leading)
    }

    private func source(_ item: Item, in scratch: Scratch, assets: [String: Data] = [:]) throws -> NoteExportSource {
        NoteExportSource(item: item, itemDirectory: try scratch.itemDir(item.id, assets: assets), dateText: "Mar 12, 1958")
    }

    private func readerBlock(_ text: String) -> Block {
        Block(kind: .readerPage,
              source: SourceAnchor(link: "archivereader://open?guid=abc&path=Box%201/letter.pdf",
                                   display: "Box 1 · letter.pdf", page: 2, thumbRef: nil, zoteroSelect: nil, noteRef: nil),
              markdown: text, unknownHeaderFields: [])
    }

    // MARK: - The Markdown every format starts from

    @Test func composedMarkdownCarriesTheNoteAndItsSourcesWithoutBlockHeaders() {
        let note = item("Letter to *Ike*", tags: ["Budget", "1958"], leading: "Opening prose.\n\n- one\n- two\n",
                        blocks: [readerBlock("Quoted **passage** from the page.\n")])
        let md = NoteExportComposer.markdown(NoteExportSource(item: note, itemDirectory: URL(fileURLWithPath: "/x"),
                                                              dateText: "Mar 12, 1958"))
        #expect(md.hasPrefix("# Letter to \\*Ike\\*\n"), "the title is a heading, its asterisks literal: \(md)")
        #expect(md.contains("Date: Mar 12, 1958"))
        #expect(md.contains("Tags: Budget, 1958"))
        #expect(md.contains("Opening prose.\n\n- one\n- two"), "the leading prose is copied verbatim")
        #expect(md.contains("> Source: Box 1 · letter.pdf, p. 2"), "each block names its source: \(md)")
        #expect(md.contains("archivereader://open?guid=abc"), "the source's link is kept")
        #expect(md.contains("Quoted **passage** from the page."), "block text is copied verbatim")
        #expect(!md.contains("<!--"), "no block header, which other readers hide and Word shows raw")
    }

    @Test func fileNamesAreSafe() {
        #expect(NoteExportComposer.fileName(for: "a/b:c") == "a-b-c")
        #expect(NoteExportComposer.fileName(for: "..hidden") == "hidden")
        #expect(NoteExportComposer.fileName(for: ". .hidden") == " .hidden")
        #expect(NoteExportComposer.fileName(for: "   ") == "Untitled")
        #expect(NoteExportComposer.fileName(for: "\0..a\0b\0") == "ab")
        #expect(NoteExportComposer.fileName(for: " \0 ") == "Untitled")
        #expect(NoteExportComposer.fileName(for: String(repeating: "x", count: 300)).utf8.count == 246)
    }

    @Test func exportOptionsDefaultToSeparateAndOfferBothOrdersForMultipleItems() {
        let single = NoteExportOptions(count: 1, initialFormat: .pdf)
        #expect(!single.combine.isDescendant(of: single))
        #expect(single.format == .pdf)
        #expect(single.grouping == .separate)

        let multiple = NoteExportOptions(count: 2, initialFormat: .markdown)
        #expect(multiple.combine.isDescendant(of: multiple))
        #expect(!multiple.order.isEnabled)
        #expect(multiple.grouping == .separate)
        multiple.combine.performClick(nil)
        #expect(multiple.order.isEnabled)
        #expect(multiple.grouping == .listOrder)
        multiple.order.selectItem(withTitle: "Oldest First")
        #expect(multiple.grouping == .chronological)
        multiple.combine.performClick(nil)
        #expect(!multiple.order.isEnabled)
        #expect(multiple.grouping == .separate)
    }

    @Test func zoteroReferencesAppearInEveryExportFormatAndPrint() throws {
        let scratch = try Scratch()
        var note = item("References", leading: "The note body.")
        let personalLink = "zotero://select/library/items/ABCDEFGH"
        let groupLink = "zotero://select/groups/42/items/1234ABCD"
        note.zotero = [
            ZoteroRef(selectLink: personalLink, itemKey: "ABCDEFGH", library: .user,
                      citation: "Jess Sue [ed.]. *Trade*\r\nPress."),
            ZoteroRef(selectLink: groupLink, itemKey: "1234ABCD", library: .group(42), kind: .attachment,
                      citation: "   "),
        ]
        let src = try source(note, in: scratch)
        let expectedMarkdown = """
            # References

            Date: Mar 12, 1958

            ## Zotero References

            - Jess Sue \\[ed.\\]. \\*Trade\\* Press. <\(personalLink)>
            - <\(groupLink)>

            The note body.

            """
        #expect(NoteExportComposer.markdown(src) == expectedMarkdown)

        for format in NoteExportFormat.allCases {
            let urls = try NoteExportWriter.export([src], as: format, into: scratch.out,
                                                   storeRoot: scratch.store, archiveRoots: [])
            let url = try #require(urls.first)
            let exported = try exportedText(url, as: format)
            if format == .markdown {
                #expect(exported == expectedMarkdown)
            } else {
                for phrase in ["Zotero References", "Jess Sue [ed.]. *Trade* Press.", "ABCDEFGH", "1234ABCD",
                               "The note body."] {
                    #expect(exported.contains(phrase), "\(format) should include \(phrase): \(exported)")
                }
            }
        }
        let print = NoteExportRenderer.attributed([src], embedImages: true)
        #expect(print.string.contains("Jess Sue [ed.]. *Trade* Press."))
        for address in [personalLink, groupLink] {
            let range = (print.string as NSString).range(of: address)
            try #require(range.location != NSNotFound)
            #expect(print.attribute(.link, at: range.location, effectiveRange: nil) as? URL == URL(string: address))
        }
    }

    @Test func zoteroReferenceWithAnEmptyLinkStillShowsItsKey() {
        var note = item("Orphaned")
        note.zotero = [ZoteroRef(selectLink: "", itemKey: "ABCDEFGH", library: .user)]
        let src = NoteExportSource(item: note, itemDirectory: URL(fileURLWithPath: "/unused"), dateText: nil)
        #expect(NoteExportComposer.markdown(src) == "# Orphaned\n\n## Zotero References\n\n- ABCDEFGH\n")
    }

    // MARK: - Writing

    @Test func markdownWithoutImagesIsOneFile() throws {
        let scratch = try Scratch()
        let written = try NoteExportWriter.export([try source(item("Plain", leading: "Body text."), in: scratch)],
                                                  as: .markdown, into: scratch.out, storeRoot: scratch.store, archiveRoots: [])
        #expect(written.map(\.lastPathComponent) == ["Plain.md"])
        #expect(try String(contentsOf: written[0], encoding: .utf8).contains("Body text."))
    }

    @Test(arguments: [("漢", 90, 81), ("कि", 90, 40), ("ש", 130, 122), ("Я", 130, 122)])
    func longMultilingualTitlesExportOnWholeCharacterBoundaries(_ example: (String, Int, Int)) throws {
        let (character, count, fittingCount) = example
        let scratch = try Scratch()
        let text = String(repeating: character, count: count)
        let base = "a" + String(repeating: character, count: fittingCount)
        let original = try source(item("a" + text, leading: "First body."), in: scratch)
        let withNUL = try source(item("a\0" + text, leading: "Second body."), in: scratch)

        let first = try #require(NoteExportWriter.export([original], as: .markdown, into: scratch.out,
                                                        storeRoot: scratch.store, archiveRoots: []).first)
        #expect(first.lastPathComponent.utf8.count <= 255)
        #expect(first.lastPathComponent == "\(base).md")
        #expect(try String(contentsOf: first, encoding: .utf8).contains("First body."))

        let second = try #require(NoteExportWriter.export([withNUL], as: .markdown, into: scratch.out,
                                                         storeRoot: scratch.store, archiveRoots: []).first)
        #expect(second.lastPathComponent == "\(base) 2.md")
        #expect(scratch.names().allSatisfy { $0.utf8.count <= 255 && !$0.utf8.contains(0) })
        #expect(try String(contentsOf: second, encoding: .utf8).contains("Second body."))
    }

    @Test func longMarkdownTitleFitsTheImageFolderAndDocument() throws {
        let scratch = try Scratch()
        let base = String(repeating: "漢", count: 82)
        let note = item(base + "字", leading: "![Red](assets/red.png)")
        let src = try source(note, in: scratch, assets: ["red.png": Self.png])
        let written = try NoteExportWriter.export([src, src], as: .markdown, into: scratch.out,
                                                  storeRoot: scratch.store, archiveRoots: [])
        #expect(written.map(\.lastPathComponent) == [base, "\(base) 2"])
        for folder in written {
            #expect(scratch.names(folder) == ["assets", "\(base).md"])
            #expect(try Data(contentsOf: folder.appendingPathComponent("assets/red.png")) == Self.png)
        }
    }

    @Test func longZoteroExportNameFitsTheLargestCollisionSuffix() throws {
        let scratch = try Scratch()
        let base = String(repeating: "漢", count: 82)
        let folderTitle = base + String(repeating: "字", count: 8)
        let original = Data("[]".utf8)
        for attempt in 1...998 {
            let name = attempt == 1 ? base : "\(base) \(attempt)"
            try original.write(to: scratch.out.appendingPathComponent("\(name).json"))
        }
        let data = Data("[{\"itemType\":\"book\"}]".utf8)
        let saved = try NoteExportWriter.writeZoteroJSON(data, folder: folderTitle, into: scratch.out,
                                                       storeRoot: scratch.store, archiveRoots: [])
        #expect(saved.lastPathComponent == "\(base) 999.json")
        #expect(saved.lastPathComponent.utf8.count == 255)
        #expect(try Data(contentsOf: saved) == data)
        #expect(try Data(contentsOf: scratch.out.appendingPathComponent("\(base) 998.json")) == original)
    }

    @Test func markdownWithImagesIsAFolderWhoseLinksStillWork() throws {
        let scratch = try Scratch()
        let note = item("Pictured", leading: "Before ![A red box](assets/red.png) after.\n\n![gone](assets/missing.png)")
        let written = try NoteExportWriter.export([try source(note, in: scratch, assets: ["red.png": Self.png])],
                                                  as: .markdown, into: scratch.out, storeRoot: scratch.store, archiveRoots: [])
        #expect(written.map(\.lastPathComponent) == ["Pictured"])
        let folder = written[0]
        #expect(scratch.names(folder) == ["Pictured.md", "assets"])
        #expect(scratch.names(folder.appendingPathComponent("assets")) == ["red.png"], "only the image that exists")
        #expect(try Data(contentsOf: folder.appendingPathComponent("assets/red.png")) == Self.png)
        let md = try String(contentsOf: folder.appendingPathComponent("Pictured.md"), encoding: .utf8)
        #expect(md.contains("![A red box](assets/red.png)"), "the link is unchanged and resolves beside the file")
    }

    /// The read seam's two gates hold for Export: a `..` reference and a symlink out of `assets/` are never copied.
    @Test func markdownNeverCopiesAnImageFromOutsideTheItem() throws {
        let scratch = try Scratch()
        let other = try scratch.itemDir(UUID(), assets: ["secret.png": Self.png])
        let note = item("Escape")
        let dir = try scratch.itemDir(note.id)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("assets/link.png"),
                                                   withDestinationURL: other.appendingPathComponent("assets/secret.png"))
        let otherID = other.lastPathComponent
        var escaping = note
        escaping.trailingBodyRaw = "![a](../\(otherID)/assets/secret.png) ![b](assets/link.png) ![c](/etc/hosts)"
        let written = try NoteExportWriter.export(
            [NoteExportSource(item: escaping, itemDirectory: dir, dateText: nil)],
            as: .markdown, into: scratch.out, storeRoot: scratch.store, archiveRoots: [])
        #expect(written.map(\.lastPathComponent) == ["Escape.md"], "no image was the item's own, so no folder")
        #expect(scratch.names() == ["Escape.md"])
    }

    @Test func nothingAlreadyThereIsReplaced() throws {
        let scratch = try Scratch()
        let existing = scratch.out.appendingPathComponent("Same.txt")
        try Data("the user's own file".utf8).write(to: existing)
        try FileManager.default.createDirectory(at: scratch.out.appendingPathComponent("Pictured"),
                                                withIntermediateDirectories: false)
        let sources = [try source(item("Same", leading: "first"), in: scratch),
                       try source(item("Same", leading: "second"), in: scratch)]
        let written = try NoteExportWriter.export(sources, as: .plainText, into: scratch.out,
                                                  storeRoot: scratch.store, archiveRoots: [])
        #expect(written.map(\.lastPathComponent) == ["Same 2.txt", "Same 3.txt"])
        #expect(try String(contentsOf: existing, encoding: .utf8) == "the user's own file")
        #expect(try String(contentsOf: written[0], encoding: .utf8).contains("first"))
        #expect(try String(contentsOf: written[1], encoding: .utf8).contains("second"))

        let pictured = item("Pictured", leading: "![x](assets/red.png)")
        let folder = try NoteExportWriter.export([try source(pictured, in: scratch, assets: ["red.png": Self.png])],
                                                 as: .markdown, into: scratch.out, storeRoot: scratch.store, archiveRoots: [])
        #expect(folder.map(\.lastPathComponent) == ["Pictured 2"], "an existing folder is not written into")
        #expect(scratch.names(scratch.out.appendingPathComponent("Pictured")).isEmpty)
    }

    /// S-166: the folder is checked once, before rendering. A chosen folder that moves away after that check, its
    /// path now leading into a marked or granted archive, gets nothing: no flat file, no Markdown folder, and
    /// nothing in the moved folder either. A folder that stays put, or a link to one, is written as before.
    @Test func aDestinationRedirectedAfterItsCheckGetsNothing() throws {
        let scratch = try Scratch()
        let marked = scratch.root.appendingPathComponent("Marked Archive", isDirectory: true)
        let markedBox = marked.appendingPathComponent("Box 1", isDirectory: true)
        try FileManager.default.createDirectory(at: markedBox, withIntermediateDirectories: true)
        _ = try RootMarker.ensure(at: marked, kind: .reader, name: "marked")
        let granted = scratch.root.appendingPathComponent("Granted Archive", isDirectory: true)
        let grantedBox = granted.appendingPathComponent("Box 2", isDirectory: true)
        try FileManager.default.createDirectory(at: grantedBox, withIntermediateDirectories: true)
        defer { NoteExportWriter.afterDestinationCheckForTesting = nil }

        let flat = [try source(item("Flat", leading: "one"), in: scratch), try source(item("Flat", leading: "two"), in: scratch)]
        let bundle = [try source(item("Pictured", leading: "![x](assets/red.png)"), in: scratch, assets: ["red.png": Self.png])]
        var attempt = 0
        for (format, sources) in [(NoteExportFormat.plainText, flat), (.markdown, bundle)] {
            for (target, roots) in [(markedBox, [URL]()), (grantedBox, [granted])] {
                attempt += 1
                let chosen = scratch.root.appendingPathComponent("Chosen \(attempt)", isDirectory: true)
                let moved = scratch.root.appendingPathComponent("Moved \(attempt)", isDirectory: true)
                try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: false)
                NoteExportWriter.afterDestinationCheckForTesting = { folder in
                    #expect(folder == chosen)
                    do {
                        try FileManager.default.moveItem(at: chosen, to: moved)
                        try FileManager.default.createSymbolicLink(at: chosen, withDestinationURL: target)
                    } catch {
                        Issue.record("could not redirect the chosen folder: \(error)")
                    }
                }
                #expect(throws: NoteExportWriter.ExportError.self, "\(format) into \(target.lastPathComponent)") {
                    try NoteExportWriter.export(sources, as: format, into: chosen, storeRoot: scratch.store,
                                                archiveRoots: roots)
                }
                #expect(scratch.names(target).isEmpty, "nothing is written into the archive")
                #expect(scratch.names(moved).isEmpty, "nor into the folder that moved away")
            }
        }

        // The chosen folder itself moved into the archive, a link left at its old path: the path still names the
        // same folder, but where it now is may not be written.
        for (format, sources) in [(NoteExportFormat.plainText, flat), (.markdown, bundle)] {
            attempt += 1
            let chosen = scratch.root.appendingPathComponent("Chosen \(attempt)", isDirectory: true)
            let inArchive = markedBox.appendingPathComponent("Chosen \(attempt)", isDirectory: true)
            try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: false)
            NoteExportWriter.afterDestinationCheckForTesting = { _ in
                do {
                    try FileManager.default.moveItem(at: chosen, to: inArchive)
                    try FileManager.default.createSymbolicLink(at: chosen, withDestinationURL: inArchive)
                } catch {
                    Issue.record("could not move the chosen folder: \(error)")
                }
            }
            #expect(throws: NoteExportWriter.ExportError.self, "\(format) into a folder moved into the archive") {
                try NoteExportWriter.export(sources, as: format, into: chosen, storeRoot: scratch.store, archiveRoots: [])
            }
            #expect(scratch.names(inArchive).isEmpty, "nothing is written into the moved folder")
        }

        // Controls: an unchanged folder, and a link to one, still get both kinds of export.
        NoteExportWriter.afterDestinationCheckForTesting = nil
        let stays = scratch.root.appendingPathComponent("Stays", isDirectory: true)
        try FileManager.default.createDirectory(at: stays, withIntermediateDirectories: false)
        let link = scratch.root.appendingPathComponent("Link to Stays")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: stays)
        let flatOut = try NoteExportWriter.export(flat, as: .plainText, into: stays, storeRoot: scratch.store,
                                                  archiveRoots: [granted])
        #expect(flatOut.map(\.lastPathComponent) == ["Flat.txt", "Flat 2.txt"])
        let bundleOut = try NoteExportWriter.export(bundle, as: .markdown, into: link, storeRoot: scratch.store,
                                                    archiveRoots: [granted])
        #expect(bundleOut.map(\.lastPathComponent) == ["Pictured"])
        #expect(scratch.names(stays.appendingPathComponent("Pictured")) == ["Pictured.md", "assets"])
        #expect(try Data(contentsOf: stays.appendingPathComponent("Pictured/assets/red.png")) == Self.png)
        #expect(scratch.names(stays) == ["Flat 2.txt", "Flat.txt", "Pictured"])
    }

    /// W50.rc3-bound-write's shared swap regression: at Export's first write through `ApprovedDirectory`, after every
    /// check, the chosen folder is moved aside and its path linked into an archive. Nothing reaches either folder, for
    /// a flat format, a Markdown folder with an image, and Zotero JSON.
    @Test func theSharedParentSwapAtTheFirstWriteReachesNeitherFolder() throws {
        let scratch = try Scratch()
        let archive = scratch.root.appendingPathComponent("Archive", isDirectory: true)
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        _ = try RootMarker.ensure(at: archive, kind: .reader, name: "archive")
        let archiveListing = scratch.names(archive)
        let flat = [try source(item("Flat", leading: "one"), in: scratch)]
        let bundle = [try source(item("Pictured", leading: "![x](assets/red.png)"), in: scratch, assets: ["red.png": Self.png])]
        let routes: [(String, (URL) throws -> Void)] = [
            ("plain", { _ = try NoteExportWriter.export(flat, as: .plainText, into: $0, storeRoot: scratch.store, archiveRoots: []) }),
            ("markdown", { _ = try NoteExportWriter.export(bundle, as: .markdown, into: $0, storeRoot: scratch.store, archiveRoots: []) }),
            ("zotero", { _ = try NoteExportWriter.writeZoteroJSON(Data("[]".utf8), folder: "Box", into: $0,
                                                                  storeRoot: scratch.store, archiveRoots: []) }),
        ]
        for (label, route) in routes {
            let chosen = scratch.root.appendingPathComponent("Chosen \(label)", isDirectory: true)
            let aside = scratch.root.appendingPathComponent("Aside \(label)", isDirectory: true)
            try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: false)
            let fired = ApprovedDirectory.withParentSwapForTesting(chosen: chosen, swap: {
                try? FileManager.default.moveItem(at: chosen, to: aside)
                try? FileManager.default.createSymbolicLink(at: chosen, withDestinationURL: archive)
            }) {
                #expect(throws: (any Error).self, "\(label)") { try route(chosen) }
            }
            #expect(fired, "\(label)")
            #expect(scratch.names(aside).isEmpty, "\(label): nothing in the folder moved aside")
            #expect(scratch.names(archive) == archiveListing, "\(label): nothing in the archive")
        }
    }

    /// S-166: every write is checked, not just the first. A redirect into an archive just before the second file
    /// of a batch, before an image inside a Markdown folder, or before Zotero JSON stops the export there.
    @Test func aDestinationRedirectedMidExportGetsNothingMore() throws {
        let scratch = try Scratch()
        let archive = scratch.root.appendingPathComponent("Archive", isDirectory: true)
        let box = archive.appendingPathComponent("Box 1", isDirectory: true)
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        _ = try RootMarker.ensure(at: archive, kind: .reader, name: "archive")
        defer { ExportDirectory.beforeCreateForTesting = nil }
        var attempt = 0
        /// A fresh chosen folder that is moved away, and its path linked into the archive, just before `name`.
        func chosen(redirectingBefore name: String) throws -> (chosen: URL, moved: URL) {
            attempt += 1
            let chosen = scratch.root.appendingPathComponent("Chosen \(attempt)", isDirectory: true)
            let moved = scratch.root.appendingPathComponent("Moved \(attempt)", isDirectory: true)
            try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: false)
            var done = false
            ExportDirectory.beforeCreateForTesting = { about in
                guard about == name, !done else { return }
                done = true
                do {
                    try FileManager.default.moveItem(at: chosen, to: moved)
                    try FileManager.default.createSymbolicLink(at: chosen, withDestinationURL: box)
                } catch {
                    Issue.record("could not redirect the chosen folder: \(error)")
                }
            }
            return (chosen, moved)
        }

        let flat = [try source(item("Flat", leading: "one"), in: scratch), try source(item("Flat", leading: "two"), in: scratch)]
        let second = try chosen(redirectingBefore: "Flat 2.txt")
        #expect(throws: NoteExportWriter.ExportError.self) {
            try NoteExportWriter.export(flat, as: .plainText, into: second.chosen, storeRoot: scratch.store, archiveRoots: [])
        }
        #expect(scratch.names(second.moved) == ["Flat.txt"], "the first file was written before the move")

        let bundle = [try source(item("Pictured", leading: "![x](assets/red.png)"), in: scratch, assets: ["red.png": Self.png])]
        let image = try chosen(redirectingBefore: "red.png")
        #expect(throws: NoteExportWriter.ExportError.self) {
            try NoteExportWriter.export(bundle, as: .markdown, into: image.chosen, storeRoot: scratch.store, archiveRoots: [])
        }
        #expect(scratch.names(image.moved.appendingPathComponent("Pictured/assets")).isEmpty)

        let zotero = try chosen(redirectingBefore: "Box Sources.json")
        #expect(throws: NoteExportWriter.ExportError.self) {
            try NoteExportWriter.writeZoteroJSON(Data("[]".utf8), folder: "Box", into: zotero.chosen,
                                                 storeRoot: scratch.store, archiveRoots: [])
        }
        #expect(scratch.names(zotero.moved).isEmpty)
        #expect(scratch.names(box).isEmpty, "nothing is ever written into the archive")
    }

    @Test func refusesTheLibraryAndArchiveFolders() throws {
        let scratch = try Scratch()
        let archive = scratch.root.appendingPathComponent("Archive", isDirectory: true)
        try FileManager.default.createDirectory(at: archive.appendingPathComponent("Box 1"), withIntermediateDirectories: true)
        let alias = scratch.root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: scratch.store)
        let sources = [try source(item("Note"), in: scratch)]
        for folder in [scratch.store, scratch.store.appendingPathComponent("items"), alias,
                       archive, archive.appendingPathComponent("Box 1")] {
            #expect(throws: NoteExportWriter.ExportError.self, "\(folder.path) must be refused") {
                try NoteExportWriter.export(sources + sources, as: .plainText, into: folder,
                                            storeRoot: scratch.store, archiveRoots: [archive], grouping: .listOrder)
            }
        }
        #expect(!FileManager.default.fileExists(atPath: archive.appendingPathComponent("Note.txt").path))
        #expect(NoteExportDestination.refusal(for: scratch.out, storeRoot: scratch.store, archiveRoots: [archive]) == nil)
        // A sibling whose name only starts like the library's is not inside it.
        let sibling = scratch.root.appendingPathComponent("Library.archivenotes copy")
        #expect(NoteExportDestination.refusal(for: sibling, storeRoot: scratch.store, archiveRoots: [archive]) == nil)
    }

    @Test func combinesIntoOneDocumentInListOrderInEveryFormat() throws {
        let scratch = try Scratch()
        let sources = [try source(item("Second Title", leading: "Body of the second note."), in: scratch),
                       try source(item("First Title", leading: "Body of the first note."), in: scratch)]
        for format in NoteExportFormat.allCases {
            let urls = try NoteExportWriter.export(sources, as: format, into: scratch.out,
                                                   storeRoot: scratch.store, archiveRoots: [], grouping: .listOrder)
            #expect(urls.map(\.lastPathComponent) == ["Combined Notes.\(format.fileExtension)"])
            let text = try exportedText(try #require(urls.first), as: format)
            let second = try #require(text.range(of: "Body of the second note."))
            let first = try #require(text.range(of: "Body of the first note."))
            #expect(second.lowerBound < first.lowerBound, "\(format) should follow list order")
        }
    }

    @Test func chronologicalExportKeepsDateTiesInListOrderAndPutsUndatedItemsLast() throws {
        let scratch = try Scratch()
        var undated = item("Undated")
        undated.date = nil
        undated.datePrecision = nil
        var old = item("Earliest")
        old.date = "1902"
        old.datePrecision = .year
        let sources = try [undated, item("Tie B"), item("Tie A"), old].map { try source($0, in: scratch) }
        let urls = try NoteExportWriter.export(sources, as: .markdown, into: scratch.out,
                                               storeRoot: scratch.store, archiveRoots: [], grouping: .chronological)
        let markdown = try exportedText(try #require(urls.first), as: .markdown)
        #expect(markdown.split(separator: "\n").filter { $0.hasPrefix("# ") } ==
                ["# Earliest", "# Tie B", "# Tie A", "# Undated"])
    }

    @Test func combinedMarkdownResolvesSameNamedImagesAgainstTheirOwnNotes() throws {
        let scratch = try Scratch()
        let file = "photo (1).png"
        let code = "`![literal](<assets/\(file)>)`"
        let first = item("First", leading: "É \(code) ![First](<assets/\(file)>) ![Repeat](<assets/./\(file)>)")
        let second = item("Second", leading: "![Second](<assets/\(file)>) ![Missing](assets/missing.png)")
        let otherImage = Data("second image fixture".utf8)
        let sources = [try source(first, in: scratch, assets: [file: Self.png]),
                       try source(second, in: scratch, assets: [file: otherImage])]
        let firstExport = try NoteExportWriter.export(sources, as: .markdown, into: scratch.out,
                                                       storeRoot: scratch.store, archiveRoots: [], grouping: .listOrder)
        let secondExport = try NoteExportWriter.export(sources.reversed(), as: .markdown, into: scratch.out,
                                                        storeRoot: scratch.store, archiveRoots: [], grouping: .listOrder)
        #expect(scratch.names() == ["Combined Notes", "Combined Notes 2"])
        for (exports, expected, repeatNote) in [(firstExport, [Self.png, otherImage], 1),
                                               (secondExport, [otherImage, Self.png], 2)] {
            let folder = try #require(exports.first)
            #expect(scratch.names(folder) == ["Combined Notes.md", "assets"])
            let markdown = try exportedText(folder.appendingPathComponent("Combined Notes.md"), as: .markdown)
            #expect(markdown.contains("![Missing](assets/missing.png)"))
            #expect(markdown.contains(code))
            #expect(markdown.contains("![Repeat](<assets/note-\(repeatNote)/1/\(file)>)"))
            for (index, bytes) in expected.enumerated() {
                let path = "assets/note-\(index + 1)/1/\(file)"
                #expect(markdown.contains("(<\(path)>)"))
                #expect(try Data(contentsOf: folder.appendingPathComponent(path)) == bytes)
            }
        }
    }

    // MARK: - The formats

    private func exportedText(_ url: URL, as format: NoteExportFormat) throws -> String {
        switch format {
        case .markdown, .plainText:
            return try String(contentsOf: url, encoding: .utf8)
        case .richText, .word:
            let type: NSAttributedString.DocumentType = format == .word ? .officeOpenXML : .rtf
            return try NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil).string
        case .pdf:
            let pdf = try #require(PDFDocument(url: url))
            return try #require(pdf.string)
        }
    }

    @Test func plainTextRichTextAndWordKeepTheTextAndMarkTheImages() throws {
        let scratch = try Scratch()
        let note = item("Formats", leading: "A **bold** claim. ![Map of Europe](assets/red.png)",
                        blocks: [readerBlock("From the page.")])
        let src = try source(note, in: scratch, assets: ["red.png": Self.png])
        for format in [NoteExportFormat.plainText, .richText, .word] {
            let url = try #require(try NoteExportWriter.export([src], as: format, into: scratch.out,
                                                               storeRoot: scratch.store, archiveRoots: []).first)
            #expect(url.pathExtension == format.fileExtension)
            let text = try exportedText(url, as: format)
            for expected in ["Formats", "A bold claim.", "[Image: Map of Europe]", "Source: Box 1 · letter.pdf, p. 2",
                             "From the page.", "Mar 12, 1958"] {
                #expect(text.contains(expected), "\(format) should contain “\(expected)”: \(text)")
            }
            #expect(!text.contains("**"), "\(format) is styled text, not Markdown")
        }
    }

    @Test func pdfIsPaginatedAndCarriesTheText() throws {
        let scratch = try Scratch()
        let long = (1...200).map { "Paragraph \($0) of a long note." }.joined(separator: "\n\n")
        let src = try source(item("Long Note", leading: long + "\n\n![box](assets/red.png)"), in: scratch,
                             assets: ["red.png": Self.png])
        let url = try #require(try NoteExportWriter.export([src], as: .pdf, into: scratch.out,
                                                           storeRoot: scratch.store, archiveRoots: []).first)
        let pdf = try #require(PDFDocument(url: url))
        #expect(pdf.pageCount > 1, "200 paragraphs need more than one page, got \(pdf.pageCount)")
        let text = pdf.string ?? ""
        #expect(text.contains("Long Note"))
        #expect(text.contains("Paragraph 1 of"))
        #expect(text.contains("Paragraph 200 of"), "nothing is cut off the last page")
        #expect(!text.contains("[Image"), "the PDF draws the image instead of naming it")
    }

    /// Review findings (W49.notes-export-print): list markers, a header-shaped line and a link's address survive.
    @Test func listsHeaderShapedLinesAndLinksSurviveTheTextFormats() throws {
        let scratch = try Scratch()
        let body = "1. Box 4\n2. Box 7\n\n- loose\n\n<!-- block: reader-page -->\n\nSee [the finding aid](https://example.org/aid)."
        let src = try source(item("Lists", leading: body), in: scratch)
        let plain = NoteExportRenderer.plainText([src])
        #expect(plain.contains("1. Box 4"), "numbers are kept: \(plain)")
        #expect(plain.contains("2. Box 7"), "numbers are kept: \(plain)")
        #expect(plain.contains("• loose"), "bullets are kept: \(plain)")
        #expect(plain.contains("<!-- block: reader-page -->"), "a typed header-shaped line stays text: \(plain)")
        #expect(plain.contains("the finding aid (https://example.org/aid)"), "plain text keeps the address: \(plain)")
        let md = NoteExportComposer.markdown(src)
        #expect(md.contains("\\<!-- block: reader-page -->"), "the Markdown export escapes it as the file does: \(md)")
        let url = try #require(try NoteExportWriter.export([src], as: .word, into: scratch.out,
                                                           storeRoot: scratch.store, archiveRoots: []).first)
        let word = try NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML],
                                          documentAttributes: nil).string
        #expect(word.contains("2. Box 7") && word.contains("<!-- block: reader-page -->"), "\(word)")
    }

    @Test func twoSpellingsOfOneImageAreCopiedOnce() throws {
        let scratch = try Scratch()
        let note = item("Twice", leading: "![a](assets/red.png) ![b](assets/./red.png)")
        let written = try NoteExportWriter.export([try source(note, in: scratch, assets: ["red.png": Self.png])],
                                                  as: .markdown, into: scratch.out, storeRoot: scratch.store, archiveRoots: [])
        #expect(scratch.names(written[0].appendingPathComponent("assets")) == ["red.png"])
    }

    @Test func refusesAFolderUnderASuiteRootMarker() throws {
        let scratch = try Scratch()
        let corpus = scratch.root.appendingPathComponent("Ungranted Archive", isDirectory: true)
        try FileManager.default.createDirectory(at: corpus.appendingPathComponent("Box 2"), withIntermediateDirectories: true)
        try Data(#"{"guid":"c07b0700-2000-4000-8000-000000000009","name":"x","kind":"reader","createdAt":"2026-01-01T00:00:00Z"}"#.utf8)
            .write(to: corpus.appendingPathComponent(".archive-suite-root.json"))
        #expect(NoteExportDestination.refusal(for: corpus.appendingPathComponent("Box 2"), storeRoot: nil,
                                              archiveRoots: []) != nil, "a marked archive is refused though never granted")
        #expect(NoteExportDestination.refusal(for: scratch.out, storeRoot: nil, archiveRoots: []) == nil)
    }

    @Test func severalItemsPrintTogetherWithNothingLost() throws {
        let scratch = try Scratch()
        let a = try source(item("Alpha Note", leading: "First body."), in: scratch)
        let b = try source(item("Beta Note", leading: "Second body."), in: scratch)
        let pdf = try #require(PDFDocument(data: try NoteExportRenderer.pdfData([a, b])))
        let text = pdf.string ?? ""
        for needle in ["Alpha Note", "First body.", "Beta Note", "Second body."] {
            #expect(text.contains(needle), "the combined print should hold “\(needle)”: \(text)")
        }
        #expect(pdf.pageCount == 2, "each item starts on its own page, got \(pdf.pageCount)")
    }

    @Test func pdfCarriesEachLineOnceAndRendersTheNoteImage() throws {
        let scratch = try Scratch()
        let lines = (1...80).map { "Unique line \($0) ends here." }
        let body = "![Photo](assets/red.png)\n\n" + lines.joined(separator: "\n\n")
        let long = try source(item("Long Note", leading: body), in: scratch, assets: ["red.png": Self.png])
        let last = try source(item("Next Note", leading: "On a fresh page."), in: scratch)
        let pdf = try #require(PDFDocument(data: try NoteExportRenderer.pdfData([long, last])))
        #expect(pdf.pageCount > 2)
        let text = try #require(pdf.string)
        for line in lines { #expect(text.components(separatedBy: line).count == 2, "\(line) appears once") }
        let lastPage = try #require(pdf.page(at: pdf.pageCount - 1)?.string)
        let lastLine = try #require(lines.last)
        #expect(lastPage.contains("Next Note") && !lastPage.contains(lastLine))

        let page = try #require(pdf.page(at: 0))
        let thumbnail = page.thumbnail(of: NSSize(width: 306, height: 396), for: .mediaBox)
        let tiff = try #require(thumbnail.tiffRepresentation)
        let bitmap = try #require(NSBitmapImageRep(data: tiff))
        let drawsRedImage = stride(from: 0, to: bitmap.pixelsHigh, by: 2).contains { y in
            stride(from: 0, to: bitmap.pixelsWide, by: 2).contains { x in
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                return color.redComponent > 0.65 &&
                    color.redComponent - max(color.greenComponent, color.blueComponent) > 0.35
            }
        }
        #expect(drawsRedImage, "the first page renders the attached image")
    }

    @Test func darkModeColoursPrintDark() throws {
        let text = NSMutableAttributedString(string: "ink", attributes: [.foregroundColor: NSColor.labelColor])
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
            NoteExportRenderer.resolveColorsForPaper(text)
        }
        let color = try #require(text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
        let rgb = try #require(color.usingColorSpace(.sRGB))
        #expect(rgb.brightnessComponent < 0.3, "label text must print dark on paper, got \(rgb)")
    }

    // MARK: - The model's read

    @Test func exportSourcesReadsTheStoredItemsInOrder() async throws {
        let scratch = try Scratch()
        let index = NotesIndex(url: scratch.root.appendingPathComponent("index.db"))
        try await index.open()
        let org = OrganizationStore(index: index)
        try await org.load(storeRoot: scratch.store)
        let store = NoteStore(root: scratch.store)
        let model = NotesModel(organization: org, index: index, noteStore: store)
        var first = item("First", leading: "one")
        first.zotero = [ZoteroRef(selectLink: "zotero://select/library/items/ABCDEFGH", itemKey: "ABCDEFGH",
                                 library: .user, citation: "Saved Zotero citation")]
        let second = item("Second", leading: "two")
        _ = try await store.create(first)
        _ = try await store.create(second)
        let missing = UUID()
        let (sources, failed) = await model.exportSources(for: [second.id, missing, first.id])
        #expect(sources.map(\.item.title) == ["Second", "First"])
        #expect(sources[0].itemDirectory == NoteStore.itemDir(root: scratch.store, id: second.id))
        #expect(sources.last.map(NoteExportComposer.markdown)?.contains("Saved Zotero citation") == true)
        #expect(failed == [missing.uuidString])
        #expect(model.storeRootURL == scratch.store)
        await index.close()
    }

    // MARK: - S-264: Export/Print must not silently output stale saved text when a selected editor fails to save

    private func makeExportFlowHarness(in scratch: Scratch) async throws -> (NotesIndex, NoteStore, NotesModel) {
        let index = NotesIndex(url: scratch.root.appendingPathComponent("index.db"))
        try await index.open()
        let org = OrganizationStore(index: index)
        try await org.load(storeRoot: scratch.store)
        let store = NoteStore(root: scratch.store)
        let model = NotesModel(organization: org, index: index, noteStore: store)
        return (index, store, model)
    }

    @Test("S-264: export and print stop with a warning when a selected editor save is refused")
    func exportAndPrintStopWhenSelectedEditorSaveIsRefused() async throws {
        let scratch = try Scratch()
        let (index, store, model) = try await makeExportFlowHarness(in: scratch)
        defer { Task { await index.close() } }

        let note = item("Draft Note", leading: "SAVED_BODY_MARKER")
        _ = try await store.create(note)

        let editor = NoteBodyEditorModel()
        editor.saveDebounce = .seconds(60)
        editor.load = { id in await model.loadBody(for: id) }
        editor.checkedSave = { _, _, _ in nil } // refuse save while saved body remains readable
        await editor.select(note.id)
        editor.markdown = "PENDING_EDITOR_MARKER"

        let registry = EditorFlushRegistry()
        registry.register(UUID(),
                          flush: { await editor.flushPending() },
                          draft: {
                              guard let d = editor.unsavedDraft else { return nil }
                              return EditorDraft(itemID: d.id, title: "Draft Note", markdown: d.markdown)
                          },
                          editor: editor)

        var alerts: [(message: String, detail: String)] = []
        var destinationChosen = false
        var printStarted = false
        let presentation = NoteExportFlow.Presentation(
            chooseDestination: { _, _ in
                destinationChosen = true
                return (scratch.out, .markdown, .separate)
            },
            alert: { message, detail, _ in alerts.append((message, detail)) },
            runPrint: { _, _ in printStarted = true }
        )

        await NoteExportFlow.export([note.id], model: model, registry: registry, archiveRoots: [],
                                    presentation: presentation)
        #expect(!destinationChosen, "export must stop before prompting for a destination")
        #expect(scratch.names().isEmpty, "stale saved body must not be exported when selected editor failed to save")
        #expect(!(model.statusMessage ?? "").hasPrefix("Exported"),
                "export must not report success when selected editor failed to save")
        #expect(alerts.count == 1)
        #expect(alerts.first?.message.contains("export") == true)
        #expect(alerts.first?.detail.contains("Draft Note") == true)

        alerts.removeAll()
        await NoteExportFlow.print([note.id], model: model, registry: registry, presentation: presentation)
        #expect(!printStarted, "print must not hand stale saved text to NSPrintOperation")
        #expect(alerts.count == 1)
        #expect(alerts.first?.message.contains("print") == true)
        #expect(alerts.first?.detail.contains("Draft Note") == true)
    }

    @Test("S-264 control: successful flush exports and prints the edited body")
    func exportAndPrintIncludeFlushedEditOnSuccess() async throws {
        let scratch = try Scratch()
        let (index, store, model) = try await makeExportFlowHarness(in: scratch)
        defer { Task { await index.close() } }

        let note = item("Flushed Note", leading: "SAVED_BODY_MARKER")
        _ = try await store.create(note)

        let editor = NoteBodyEditorModel()
        editor.saveDebounce = .seconds(60)
        editor.load = { id in await model.loadBody(for: id) }
        editor.checkedSave = { id, markdown, expected in
            await model.saveEditorBody(markdown, basedOn: expected, for: id)
        }
        await editor.select(note.id)
        editor.markdown = "PENDING_EDITOR_MARKER"

        let registry = EditorFlushRegistry()
        registry.register(UUID(),
                          flush: { await editor.flushPending() },
                          draft: {
                              guard let d = editor.unsavedDraft else { return nil }
                              return EditorDraft(itemID: d.id, title: "Flushed Note", markdown: d.markdown)
                          },
                          editor: editor)

        var alerts: [(String, String)] = []
        var printedText: String?
        let presentation = NoteExportFlow.Presentation(
            chooseDestination: { _, _ in (scratch.out, .markdown, .separate) },
            alert: { message, detail, _ in alerts.append((message, detail)) },
            runPrint: { operation, _ in
                printedText = (operation.view as? NSTextView)?.string
            }
        )

        await NoteExportFlow.export([note.id], model: model, registry: registry, archiveRoots: [],
                                    presentation: presentation)
        #expect(alerts.isEmpty)
        #expect(model.statusMessage?.hasPrefix("Exported 1 item") == true)
        let exportedURL = scratch.out.appendingPathComponent("Flushed Note.md")
        let exportedBody = try String(contentsOf: exportedURL, encoding: .utf8)
        #expect(exportedBody.contains("PENDING_EDITOR_MARKER"))
        #expect(!exportedBody.contains("SAVED_BODY_MARKER"))

        await NoteExportFlow.print([note.id], model: model, registry: registry, presentation: presentation)
        #expect(alerts.isEmpty)
        #expect(printedText?.contains("PENDING_EDITOR_MARKER") == true)
        #expect(printedText?.contains("SAVED_BODY_MARKER") == false)
    }

    @Test("S-264 control: failed flush of an unrelated editor does not block exporting or printing another note")
    func exportAndPrintProceedWhenOnlyUnrelatedEditorFailsToSave() async throws {
        let scratch = try Scratch()
        let (index, store, model) = try await makeExportFlowHarness(in: scratch)
        defer { Task { await index.close() } }

        let selected = item("Selected Note", leading: "SELECTED_SAVED_BODY")
        let unrelated = item("Unrelated Note", leading: "UNRELATED_SAVED_BODY")
        _ = try await store.create(selected)
        _ = try await store.create(unrelated)

        let unrelatedEditor = NoteBodyEditorModel()
        unrelatedEditor.saveDebounce = .seconds(60)
        unrelatedEditor.load = { id in await model.loadBody(for: id) }
        unrelatedEditor.checkedSave = { _, _, _ in nil } // refuse unrelated save
        await unrelatedEditor.select(unrelated.id)
        unrelatedEditor.markdown = "UNRELATED_PENDING_EDIT"

        let registry = EditorFlushRegistry()
        registry.register(UUID(),
                          flush: { await unrelatedEditor.flushPending() },
                          draft: {
                              guard let d = unrelatedEditor.unsavedDraft else { return nil }
                              return EditorDraft(itemID: d.id, title: "Unrelated Note", markdown: d.markdown)
                          },
                          editor: unrelatedEditor)

        var alerts: [(String, String)] = []
        var printedText: String?
        let presentation = NoteExportFlow.Presentation(
            chooseDestination: { _, _ in (scratch.out, .markdown, .separate) },
            alert: { message, detail, _ in alerts.append((message, detail)) },
            runPrint: { operation, _ in
                printedText = (operation.view as? NSTextView)?.string
            }
        )

        await NoteExportFlow.export([selected.id], model: model, registry: registry, archiveRoots: [],
                                    presentation: presentation)
        #expect(alerts.isEmpty)
        #expect(model.statusMessage?.hasPrefix("Exported 1 item") == true)
        let exportedBody = try String(contentsOf: scratch.out.appendingPathComponent("Selected Note.md"), encoding: .utf8)
        #expect(exportedBody.contains("SELECTED_SAVED_BODY"))

        await NoteExportFlow.print([selected.id], model: model, registry: registry, presentation: presentation)
        #expect(alerts.isEmpty)
        #expect(printedText?.contains("SELECTED_SAVED_BODY") == true)
    }

    @Test("S-264 control: genuine read failure still alerts and skips export/print")
    func exportAndPrintReportGenuineReadFailure() async throws {
        let scratch = try Scratch()
        let (index, _, model) = try await makeExportFlowHarness(in: scratch)
        defer { Task { await index.close() } }

        let missingID = UUID()
        let registry = EditorFlushRegistry()

        var alerts: [(message: String, detail: String)] = []
        var printStarted = false
        let presentation = NoteExportFlow.Presentation(
            chooseDestination: { _, _ in (scratch.out, .markdown, .separate) },
            alert: { message, detail, _ in alerts.append((message, detail)) },
            runPrint: { _, _ in printStarted = true }
        )

        await NoteExportFlow.export([missingID], model: model, registry: registry, archiveRoots: [],
                                    presentation: presentation)
        #expect(scratch.names().isEmpty)
        #expect(alerts.count == 1)
        #expect(alerts.first?.message.contains("could not be read") == true)

        alerts.removeAll()
        await NoteExportFlow.print([missingID], model: model, registry: registry, presentation: presentation)
        #expect(!printStarted)
        #expect(alerts.count == 1)
        #expect(alerts.first?.message.contains("could not be read") == true)
    }
}
