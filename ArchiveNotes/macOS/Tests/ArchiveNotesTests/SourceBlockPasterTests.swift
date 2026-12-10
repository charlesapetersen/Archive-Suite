import XCTest
@testable import ArchiveNotes
import ArchiveCore
import ArchiveNotesCore

final class SourceBlockPasterTests: XCTestCase {

    // MARK: - entriesFromPayload (custom UTI path)

    func testPayloadWithPageEntry() {
        let payload = ArchiveLinkPayload(entries: [
            .init(
                link: "archivereader://reveal?root=7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567&rel=Letters/Moore.pdf&jpeg=&page=41",
                display: "Gordon E. Moore Oral History \u{2014} p. 41",
                page: 41,
                thumbPNGBase64: pngBase64Stub
            )
        ])

        let entries = SourceBlockPaster.entriesFromPayload(payload)
        XCTAssertEqual(entries.count, 1)

        let e = entries[0]
        XCTAssertEqual(e.kind, .readerPage)
        XCTAssertEqual(e.anchor.link, payload.entries[0].link)
        XCTAssertEqual(e.anchor.display, "Gordon E. Moore Oral History \u{2014} p. 41")
        XCTAssertEqual(e.anchor.page, 41)
        XCTAssertNotNil(e.thumbnailData, "Base64 thumbnail should decode")
    }

    func testPayloadWithDocEntry() {
        let payload = ArchiveLinkPayload(entries: [
            .init(
                link: "archivereader://reveal?root=AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE&rel=Reports/Annual.pdf&jpeg=",
                display: "Annual Report"
            )
        ])

        let entries = SourceBlockPaster.entriesFromPayload(payload)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].kind, .readerDoc)
        XCTAssertNil(entries[0].anchor.page)
        XCTAssertNil(entries[0].thumbnailData)
    }

    func testPayloadInvalidLinkRejected() {
        let payload = ArchiveLinkPayload(entries: [
            .init(link: "https://example.com", display: "Not an archive link"),
            .init(
                link: "archivereader://reveal?root=7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567&rel=ok.pdf&jpeg=",
                display: "Valid"
            )
        ])

        let entries = SourceBlockPaster.entriesFromPayload(payload)
        XCTAssertEqual(entries.count, 1, "Invalid link should be filtered out")
        XCTAssertEqual(entries[0].anchor.display, "Valid")
    }

    func testPayloadOversizedThumbnailRejected() {
        let oversized = String(repeating: "A", count: 6_000_000)
        let payload = ArchiveLinkPayload(entries: [
            .init(
                link: "archivereader://reveal?root=7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567&rel=x.pdf&jpeg=&page=1",
                display: "Huge",
                page: 1,
                thumbPNGBase64: oversized
            )
        ])

        let entries = SourceBlockPaster.entriesFromPayload(payload)
        XCTAssertEqual(entries.count, 1, "Entry with valid link is kept even if thumbnail is oversized")
        XCTAssertNil(entries[0].thumbnailData, "Oversized base64 thumbnail should be stripped")
    }

    func testPayloadMultipleEntries() {
        let payload = ArchiveLinkPayload(entries: [
            .init(
                link: "archivereader://reveal?root=7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567&rel=a.pdf&jpeg=&page=1",
                display: "Doc A \u{2014} p. 1", page: 1
            ),
            .init(
                link: "archivereader://reveal?root=7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567&rel=b.pdf&jpeg=",
                display: "Doc B"
            )
        ])

        let entries = SourceBlockPaster.entriesFromPayload(payload)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].kind, .readerPage)
        XCTAssertEqual(entries[1].kind, .readerDoc)
    }

    // MARK: - scanURLs (plain-text fallback)

    func testScanURLsSinglePage() {
        let text = "archivereader://reveal?root=7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567&rel=Letters/Moore.pdf&jpeg=&page=41\n"
        let entries = SourceBlockPaster.scanURLs(in: text)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].kind, .readerPage)
        XCTAssertEqual(entries[0].anchor.page, 41)
        XCTAssertEqual(entries[0].anchor.display, "Moore \u{2014} p. 41")
        XCTAssertNil(entries[0].thumbnailData)
    }

    func testScanURLsDocLevel() {
        let text = "archivereader://reveal?root=AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE&rel=Report.pdf&jpeg=\n"
        let entries = SourceBlockPaster.scanURLs(in: text)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].kind, .readerDoc)
        XCTAssertEqual(entries[0].anchor.display, "Report")
        XCTAssertNil(entries[0].anchor.page)
    }

    func testScanURLsMultipleLines() {
        let text = """
        archivereader://reveal?root=7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567&rel=a.pdf&jpeg=&page=1
        archivereader://reveal?root=7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567&rel=b.pdf&jpeg=
        """
        let entries = SourceBlockPaster.scanURLs(in: text)
        XCTAssertEqual(entries.count, 2)
    }

    func testScanURLsIgnoresNonArchiveLines() {
        let text = """
        https://example.com
        archivereader://reveal?root=7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567&rel=ok.pdf&jpeg=&page=1
        some random text
        """
        let entries = SourceBlockPaster.scanURLs(in: text)
        XCTAssertEqual(entries.count, 1, "Only archive links should be recognized")
    }

    func testScanURLsEmptyText() {
        let entries = SourceBlockPaster.scanURLs(in: "")
        XCTAssertTrue(entries.isEmpty)
    }

    func testScanURLsNonPDFExtension() {
        let text = "archivereader://reveal?root=7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567&rel=Photos/scan.jpg&jpeg=\n"
        let entries = SourceBlockPaster.scanURLs(in: text)
        XCTAssertEqual(entries.count, 1)
        // Non-PDF basename preserved as-is
        XCTAssertEqual(entries[0].anchor.display, "scan.jpg")
    }

    // MARK: - scanURLs line terminators (W3.notes-paste-url-line-split)

    /// The `rel` an entry's anchor actually resolves against — read back out of the stored link string,
    /// because that string is what lands in the note and what a click later re-parses.
    private func relativePath(of entry: SourceBlockPaster.PasteEntry) -> String? {
        guard let link = entry.anchor.link,
              let url = URL(string: link),
              case .readerReveal(_, let rel, _, _) = DurableLink(url: url) else { return nil }
        return rel
    }

    private static let scanRoot = "7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567"

    private func scanLink(_ rel: String, page: Int? = nil) -> String {
        var s = "archivereader://reveal?root=\(Self.scanRoot)&rel=\(rel)&jpeg="
        if let page { s += "&page=\(page)" }
        return s
    }

    /// LF · CR LF · lone CR — every terminator an operator can paste. The LF row passes before the fix,
    /// which is what makes the other two rows the assertion rather than the split.
    private static let lineTerminators: [(name: String, sep: String)] = [
        ("LF", "\n"), ("CRLF", "\r\n"), ("lone CR", "\r")
    ]

    /// Rich-text applications use these as visual row boundaries. They are deliberately PASTE-only:
    /// `BlockParser.splitLines` keeps them as note-body text, while `scanURLs` turns each into a URL-row
    /// boundary before it delegates the resulting CR/LF parsing to that shared authority.
    private static let richTextLineSeparators: [(name: String, sep: String)] = [
        ("VERTICAL TAB", "\u{000B}"), ("FORM FEED", "\u{000C}"),
        ("LINE SEPARATOR", "\u{2028}"), ("PARAGRAPH SEPARATOR", "\u{2029}")
    ]

    func testScanURLsTwoLinksSplitOnEveryLineTerminator() {
        for (name, sep) in Self.lineTerminators {
            let text = scanLink("a.pdf", page: 1) + sep + scanLink("Letters/b.pdf") + sep
            let entries = SourceBlockPaster.scanURLs(in: text)

            XCTAssertEqual(entries.count, 2, "\(name): both links should be recognized")
            guard entries.count == 2 else { continue }
            XCTAssertEqual(relativePath(of: entries[0]), "a.pdf", "\(name): first rel must be clean")
            XCTAssertEqual(relativePath(of: entries[1]), "Letters/b.pdf", "\(name): second rel must be clean")
            XCTAssertEqual(entries[0].kind, .readerPage, "\(name)")
            XCTAssertEqual(entries[0].anchor.page, 1, "\(name)")
            XCTAssertEqual(entries[1].kind, .readerDoc, "\(name)")
            XCTAssertEqual(entries[1].anchor.display, "b", "\(name)")
        }
    }

    /// The issue's two distinct failures need separate rows: page links are dropped when the separator
    /// contaminates `page=`, while doc-level links still return a plausible count with the second URL
    /// swallowed into `rel`. Assert the actual rels in BOTH shapes for every rich-text separator.
    func testScanURLsTwoPageAndDocLinksSplitOnEveryRichTextSeparator() {
        for (name, sep) in Self.richTextLineSeparators {
            let pages = SourceBlockPaster.scanURLs(in: scanLink("a.pdf", page: 1) + sep
                                                    + scanLink("Letters/b.pdf", page: 2))
            XCTAssertEqual(pages.count, 2, "\(name): both page links should be recognized")
            XCTAssertEqual(pages.compactMap(relativePath(of:)), ["a.pdf", "Letters/b.pdf"],
                           "\(name): page-link rels must be clean")
            XCTAssertEqual(pages.compactMap(\.anchor.page), [1, 2], "\(name): pages must survive")

            let docs = SourceBlockPaster.scanURLs(in: scanLink("a.pdf") + sep + scanLink("Letters/b.pdf"))
            XCTAssertEqual(docs.count, 2, "\(name): both doc-level links should be recognized")
            XCTAssertEqual(docs.compactMap(relativePath(of:)), ["a.pdf", "Letters/b.pdf"],
                           "\(name): doc-level rels must be clean")
            XCTAssertTrue(docs.allSatisfy { $0.kind == .readerDoc }, "\(name): doc-level kind")
        }
    }

    /// A single link on its own terminated line. Before the fix: a doc-level link kept the terminator in
    /// `rel` (`"a.pdf\r"`), and a PAGE link — the shape Reader's own formatter emits, `page=` last — was
    /// dropped entirely because `Int("7\r")` is nil.
    func testScanURLsSingleTerminatedLineKeepsRelAndPageClean() {
        for (name, sep) in Self.lineTerminators {
            let doc = SourceBlockPaster.scanURLs(in: scanLink("a.pdf") + sep)
            XCTAssertEqual(doc.count, 1, "\(name): doc-level link")
            XCTAssertEqual(doc.first.flatMap(relativePath(of:)), "a.pdf", "\(name): doc-level rel")

            let page = SourceBlockPaster.scanURLs(in: scanLink("a.pdf", page: 7) + sep)
            XCTAssertEqual(page.count, 1, "\(name): page link must not be dropped")
            XCTAssertEqual(page.first.flatMap(relativePath(of:)), "a.pdf", "\(name): page-link rel")
            XCTAssertEqual(page.first?.anchor.page, 7, "\(name): page number")
        }
    }

    /// Blank lines survive the switch to `splitLines`, which keeps empty subsequences — the old split
    /// omitted them, so this guards the regression the change could have introduced.
    func testScanURLsSkipsBlankAndJunkLinesAroundLinks() {
        let text = "\r\n  \t\(scanLink("a.pdf"))\t \nhttps://example.com\r\n\r\n\(scanLink("b.pdf", page: 2))  \n"
        let entries = SourceBlockPaster.scanURLs(in: text)

        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.compactMap(relativePath(of:)), ["a.pdf", "b.pdf"])
    }

    /// The local scope is the whole point: a rich-text separator is a row boundary for a pasted link list,
    /// not a new line rule for the operator's Markdown. This fails if the tempting global `splitLines`
    /// widening is used instead of the paster-local normalization.
    func testScanURLsKeepsRichTextSeparatorsOutOfTheGlobalLineParser() {
        for (name, sep) in Self.richTextLineSeparators {
            let text = scanLink("a.pdf") + sep + scanLink("b.pdf")
            XCTAssertEqual(BlockParser.splitLines(text).count, 1,
                           "\(name): note parsing must keep its existing line semantics")
            XCTAssertEqual(SourceBlockPaster.scanURLs(in: text).compactMap(relativePath(of:)), ["a.pdf", "b.pdf"],
                           "\(name): the paste seam must split both links locally")
        }
    }

    /// A terminator can also arrive already percent-encoded, where splitting and trimming the pasted TEXT
    /// cannot reach it: `URL(string:)` decodes `%0D` back into `"\r"`. Such a `rel` names a path that
    /// cannot exist, so the link is rejected rather than filed as an anchor that never resolves.
    func testScanURLsRejectsPercentEncodedTerminatorInRel() {
        XCTAssertTrue(SourceBlockPaster.scanURLs(in: scanLink("a.pdf%0D") + "\n").isEmpty,
                      "CR-bearing rel should be rejected")
        XCTAssertTrue(SourceBlockPaster.scanURLs(in: scanLink("a.pdf%0D%0A") + "\n").isEmpty,
                      "CRLF-bearing rel should be rejected")
        XCTAssertTrue(SourceBlockPaster.scanURLs(in: scanLink("a%0Ab.pdf") + "\n").isEmpty,
                      "LF INSIDE a rel should be rejected too, not just a trailing one")
    }

    /// The custom-UTI path treats its payload as untrusted and takes `rel` verbatim, so it needs the same
    /// rule — a terminator-bearing `rel` there would file the same unresolvable anchor.
    func testPayloadRejectsTerminatorBearingRel() {
        let payload = ArchiveLinkPayload(entries: [
            .init(link: scanLink("a.pdf%0D"), display: "Broken"),
            .init(link: scanLink("b.pdf"), display: "Valid")
        ])

        let entries = SourceBlockPaster.entriesFromPayload(payload)
        XCTAssertEqual(entries.count, 1, "Terminator-bearing rel should be filtered out")
        XCTAssertEqual(entries[0].anchor.display, "Valid")
    }

    // MARK: - Page provenance agreement (W50.rc2-notes-s175-verify, S-175)

    /// The durable link is what Preview and Reveal open, so its page is the source's page. A rich entry whose
    /// JSON `page` disagrees with it used to persist that JSON page (and its thumbnail) beside the link's.
    /// Such an entry now falls back to the text codec: the page and display come from the link and the
    /// payload's thumbnail, which belongs to the contradicted page, is dropped (the paste renders the
    /// link's own page instead).
    func testPayloadPageDisagreeingWithLinkUsesTheLinkPage() {
        let link = scanLink("Letters/Moore.pdf", page: 5)
        let payload = ArchiveLinkPayload(entries: [
            .init(link: link, display: "Moore \u{2014} p. 41", page: 41, thumbPNGBase64: pngBase64Stub)
        ])

        let entries = SourceBlockPaster.entriesFromPayload(payload)
        XCTAssertEqual(entries.count, 1)
        let e = entries[0]
        XCTAssertEqual(e.kind, .readerPage)
        XCTAssertEqual(e.anchor.link, link)
        XCTAssertEqual(e.anchor.page, 5, "the saved page must be the page the link opens")
        XCTAssertEqual(e.anchor.display, "Moore \u{2014} p. 5")
        XCTAssertNil(e.thumbnailData, "a thumbnail for the contradicted page must not be filed")

        // The saved block carries one page, the link's.
        let saved = BlockParser.serialize(leadingText: nil, blocks: [
            Block(kind: e.kind, source: e.anchor, markdown: "", unknownHeaderFields: [])
        ])
        XCTAssertTrue(saved.contains("page: 5"), saved)
        XCTAssertFalse(saved.contains("41"), saved)
    }

    func testPayloadPageOnADocumentLinkBecomesADocumentBlock() {
        let link = scanLink("Reports/Annual.pdf")
        let payload = ArchiveLinkPayload(entries: [
            .init(link: link, display: "Annual Report \u{2014} p. 9", page: 9, thumbPNGBase64: pngBase64Stub)
        ])

        let entries = SourceBlockPaster.entriesFromPayload(payload)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].kind, .readerDoc)
        XCTAssertNil(entries[0].anchor.page)
        XCTAssertEqual(entries[0].anchor.display, "Annual")
        XCTAssertNil(entries[0].thumbnailData)
    }

    func testPayloadMissingPageOnAPageLinkUsesTheLinkPage() {
        let link = scanLink("Letters/Moore.pdf", page: 7)
        let payload = ArchiveLinkPayload(entries: [
            .init(link: link, display: "Moore", thumbPNGBase64: pngBase64Stub)
        ])

        let entries = SourceBlockPaster.entriesFromPayload(payload)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].kind, .readerPage)
        XCTAssertEqual(entries[0].anchor.page, 7)
        XCTAssertEqual(entries[0].anchor.display, "Moore \u{2014} p. 7")
        XCTAssertNil(entries[0].thumbnailData)
    }

    /// Agreeing page and document links keep the rich display and thumbnail, through the isolated pasteboard.
    @MainActor
    func testReadPasteboardAgreeingPageKeepsRichEntryAndThumbnail() throws {
        let pb = NSPasteboard(name: .init("test-s175-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        let link = scanLink("Letters/Moore.pdf", page: 41)
        let payload = ArchiveLinkPayload(entries: [
            .init(link: link, display: "Gordon E. Moore Oral History \u{2014} p. 41", page: 41,
                  thumbPNGBase64: pngBase64Stub),
            .init(link: scanLink("Letters/Moore.pdf", page: 2), display: "Moore \u{2014} p. 40", page: 40,
                  thumbPNGBase64: pngBase64Stub),
            // Reader's document copy: no page on either side, page-1 thumbnail kept.
            .init(link: scanLink("Reports/Annual.pdf"), display: "Annual Report", thumbPNGBase64: pngBase64Stub)
        ])
        let item = NSPasteboardItem()
        item.setData(try JSONEncoder().encode(payload), forType: NSPasteboard.PasteboardType(ArchiveLinkUTI.type))
        pb.writeObjects([item])

        let entries = SourceBlockPaster.readPasteboard(from: pb)
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0].anchor.page, 41)
        XCTAssertEqual(entries[0].anchor.display, "Gordon E. Moore Oral History \u{2014} p. 41")
        XCTAssertNotNil(entries[0].thumbnailData)
        XCTAssertEqual(entries[1].anchor.page, 2)
        XCTAssertNil(entries[1].thumbnailData)
        XCTAssertEqual(entries[2].kind, .readerDoc)
        XCTAssertEqual(entries[2].anchor.display, "Annual Report")
        XCTAssertNotNil(entries[2].thumbnailData)
    }

    // MARK: - importThumbnail (asset import)

    @MainActor
    func testImportThumbnailPageEntry() throws {
        let store = ScratchAssetStore()
        let pngData = try XCTUnwrap(Data(base64Encoded: pngBase64Stub))

        let ref = SourceBlockPaster.importThumbnail(pngData, page: 41, assetStore: store)
        XCTAssertEqual(ref, "assets/p41-thumb.png")

        // Verify file exists on disk
        let fileURL = store.root.appendingPathComponent("assets/p41-thumb.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
    }

    @MainActor
    func testImportThumbnailDocEntry() throws {
        let store = ScratchAssetStore()
        let pngData = try XCTUnwrap(Data(base64Encoded: pngBase64Stub))

        let ref = SourceBlockPaster.importThumbnail(pngData, page: nil, assetStore: store)
        XCTAssertEqual(ref, "assets/doc-thumb.png")
    }

    @MainActor
    func testImportThumbnailCollision() throws {
        let store = ScratchAssetStore()
        let pngData = try XCTUnwrap(Data(base64Encoded: pngBase64Stub))

        let ref1 = SourceBlockPaster.importThumbnail(pngData, page: 1, assetStore: store)
        let ref2 = SourceBlockPaster.importThumbnail(pngData, page: 1, assetStore: store)
        XCTAssertEqual(ref1, "assets/p1-thumb.png")
        XCTAssertEqual(ref2, "assets/p1-thumb-1.png", "Second import should disambiguate")
    }

    // MARK: - pasteboardHasArchiveLinks (quick check)

    @MainActor
    func testPasteboardHasArchiveLinksCustomUTI() {
        let pb = NSPasteboard(name: .init("test-has-uti-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }   // a named pasteboard outlives its test otherwise (W40.e2 leaks)
        pb.clearContents()
        let item = NSPasteboardItem()
        let payload = ArchiveLinkPayload(entries: [
            .init(
                link: "archivereader://reveal?root=7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567&rel=x.pdf&jpeg=",
                display: "X"
            )
        ])
        item.setData(try! JSONEncoder().encode(payload),
                     forType: NSPasteboard.PasteboardType(ArchiveLinkUTI.type))
        pb.writeObjects([item])

        XCTAssertTrue(SourceBlockPaster.pasteboardHasArchiveLinks(pb))
    }

    @MainActor
    func testPasteboardHasArchiveLinksPlainText() {
        let pb = NSPasteboard(name: .init("test-has-text-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }   // a named pasteboard outlives its test otherwise (W40.e2 leaks)
        pb.clearContents()
        pb.setString("archivereader://reveal?root=X&rel=y.pdf", forType: .string)

        XCTAssertTrue(SourceBlockPaster.pasteboardHasArchiveLinks(pb))
    }

    @MainActor
    func testPasteboardNoArchiveLinks() {
        let pb = NSPasteboard(name: .init("test-no-links-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }   // a named pasteboard outlives its test otherwise (W40.e2 leaks)
        pb.clearContents()
        pb.setString("Just regular text", forType: .string)

        XCTAssertFalse(SourceBlockPaster.pasteboardHasArchiveLinks(pb))
    }

    // MARK: - readPasteboard (full flow)

    @MainActor
    func testReadPasteboardCustomUTI() {
        let pb = NSPasteboard(name: .init("test-read-uti-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }   // a named pasteboard outlives its test otherwise (W40.e2 leaks)
        pb.clearContents()
        let item = NSPasteboardItem()
        let payload = ArchiveLinkPayload(entries: [
            .init(
                link: "archivereader://reveal?root=7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567&rel=Doc.pdf&jpeg=&page=3",
                display: "Doc \u{2014} p. 3",
                page: 3,
                thumbPNGBase64: pngBase64Stub
            )
        ])
        item.setData(try! JSONEncoder().encode(payload),
                     forType: NSPasteboard.PasteboardType(ArchiveLinkUTI.type))
        pb.writeObjects([item])

        let entries = SourceBlockPaster.readPasteboard(from: pb)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].kind, .readerPage)
        XCTAssertNotNil(entries[0].thumbnailData)
    }

    @MainActor
    func testReadPasteboardPlainTextFallback() {
        let pb = NSPasteboard(name: .init("test-read-text-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }   // a named pasteboard outlives its test otherwise (W40.e2 leaks)
        pb.clearContents()
        pb.setString(
            "archivereader://reveal?root=7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567&rel=Note.pdf&jpeg=&page=2",
            forType: .string
        )

        let entries = SourceBlockPaster.readPasteboard(from: pb)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].kind, .readerPage)
        XCTAssertNil(entries[0].thumbnailData, "Plain text path has no thumbnails")
    }

    @MainActor
    func testReadPasteboardEmpty() {
        let pb = NSPasteboard(name: .init("test-empty-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }   // a named pasteboard outlives its test otherwise (W40.e2 leaks)
        pb.clearContents()

        let entries = SourceBlockPaster.readPasteboard(from: pb)
        XCTAssertTrue(entries.isEmpty)
    }

    // MARK: - Block header serialization (round-trip)

    func testSerializedBlockHeaderMatchesSpec() {
        // Verify that a block built from paste entries serializes to the §6 format
        let anchor = SourceAnchor(
            link: "archivereader://reveal?root=7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567&rel=SV/Business/Moore.pdf&jpeg=&page=41",
            display: "Gordon E. Moore Oral History \u{2014} p. 41",
            page: 41,
            thumbRef: "assets/p41-thumb.png"
        )
        let block = Block(
            kind: .readerPage,
            source: anchor,
            markdown: "Moore says he and Noyce were **responsible** for Intel\u{2019}s early egalitarian culture\u{2026}\n",
            unknownHeaderFields: []
        )
        let serialized = BlockParser.serialize(leadingText: nil, blocks: [block])

        // Header must start with <!-- block: reader-page
        XCTAssertTrue(serialized.hasPrefix("<!-- block: reader-page"), "Header should start with block kind")
        XCTAssertTrue(serialized.contains("link: archivereader://reveal?"), "Should contain link field")
        XCTAssertTrue(serialized.contains("display: \"Gordon E. Moore"), "Should contain quoted display")
        XCTAssertTrue(serialized.contains("page: 41"), "Should contain page field")
        XCTAssertTrue(serialized.contains("thumb: assets/p41-thumb.png"), "Should contain thumb field")
        XCTAssertTrue(serialized.contains("-->"), "Header should close")
        XCTAssertTrue(serialized.contains("Moore says"), "Block body should follow")

        // Round-trip: parse the serialized output
        let (_, parsed) = BlockParser.parse(serialized)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0].kind, .readerPage)
        XCTAssertEqual(parsed[0].source?.link, anchor.link)
        XCTAssertEqual(parsed[0].source?.display, anchor.display)
        XCTAssertEqual(parsed[0].source?.page, 41)
        XCTAssertEqual(parsed[0].source?.thumbRef, "assets/p41-thumb.png")
    }

    // MARK: - Helpers

    /// Minimal valid 1x1 red PNG, base64-encoded.
    private var pngBase64Stub: String {
        // A minimal 1x1 red PNG (67 bytes)
        let pngBytes: [UInt8] = [
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG signature
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, // IHDR chunk
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
            0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, // IDAT chunk
            0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
            0x00, 0x00, 0x02, 0x00, 0x01, 0xE2, 0x21, 0xBC,
            0x33, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, // IEND chunk
            0x44, 0xAE, 0x42, 0x60, 0x82
        ]
        return Data(pngBytes).base64EncodedString()
    }
}
