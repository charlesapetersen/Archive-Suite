import AppKit
import ArchiveCore
import ArchiveNotesCore

/// Reads archive-link payloads from the pasteboard, imports thumbnail assets,
/// and produces source-block entries ready for editor insertion.
///
/// Two recognition paths (tried in order):
/// 1. Custom UTI (`com.archivesuite.archive-links`) — rich JSON from Reader's "Copy Archive Link(s)".
/// 2. Plain-text fallback — scans for `archivereader://` URLs, one per line.
///
/// Thumbnails (base64 in the payload) are imported via the editor's `EditorAssetStore`.
/// When no thumbnail is available (plain-text path, or missing in payload), the block
/// degrades to text-only provenance — link + display are always preserved.
struct SourceBlockPaster {

    /// A parsed paste entry ready for block insertion.
    struct PasteEntry {
        var kind: Block.Kind
        var anchor: SourceAnchor
        var thumbnailData: Data?
    }

    // MARK: - Pasteboard reading

    /// Read the general pasteboard for archive link entries.
    /// Returns entries if recognized, empty array otherwise.
    @MainActor
    static func readPasteboard(from pasteboard: NSPasteboard = .general) -> [PasteEntry] {
        // 1. Custom UTI (preferred — rich payload from Reader)
        let utiType = NSPasteboard.PasteboardType(ArchiveLinkUTI.type)
        if let data = pasteboard.data(forType: utiType),
           let payload = try? JSONDecoder().decode(ArchiveLinkPayload.self, from: data) {
            return entriesFromPayload(payload)
        }
        // 2. Plain text fallback — scan for archivereader:// URLs
        if let text = pasteboard.string(forType: .string) {
            return scanURLs(in: text)
        }
        return []
    }

    /// Check if the pasteboard contains recognizable archive links without fully parsing.
    @MainActor
    static func pasteboardHasArchiveLinks(_ pasteboard: NSPasteboard = .general) -> Bool {
        let utiType = NSPasteboard.PasteboardType(ArchiveLinkUTI.type)
        if pasteboard.data(forType: utiType) != nil { return true }
        if let text = pasteboard.string(forType: .string) {
            return text.contains("archivereader://")
        }
        return false
    }

    // MARK: - Entry extraction

    /// Build entries from a decoded custom-UTI payload.
    static func entriesFromPayload(_ payload: ArchiveLinkPayload) -> [PasteEntry] {
        payload.entries.compactMap { entry in
            // Validate each link via DurableLink (treat payload as untrusted). A `rel` carrying a line
            // terminator can only name a path that does not exist, so the entry is dropped rather than
            // filed as provenance that never resolves — the same rule `scanURLs` applies, because a
            // percent-encoded terminator reaches this path too (W3.notes-paste-url-line-split).
            guard let url = URL(string: entry.link),
                  case .readerReveal(_, let rel, let linkPage, _) = DurableLink(url: url),
                  !BlockParser.containsLineTerminator(rel) else { return nil }

            // The link is what Preview and Reveal open, so its page is the source's page. A JSON `page`
            // that disagrees with it would file a page chip and thumbnail for a different page from the
            // one opened, so such an entry takes the text codec's form instead: page and display from the
            // link, and no payload thumbnail (the paste renders the link's own page) (S-175).
            guard entry.page == linkPage else {
                return textEntry(link: entry.link, rel: rel, page: linkPage)
            }
            let kind: Block.Kind = linkPage != nil ? .readerPage : .readerDoc

            // Size-cap base64 thumbnails (untrusted pasteboard data): reject > 5 MB
            var thumbData: Data?
            if let b64 = entry.thumbPNGBase64, b64.count <= 5_000_000 {
                thumbData = Data(base64Encoded: b64)
            }

            return PasteEntry(
                kind: kind,
                anchor: SourceAnchor(
                    link: entry.link,
                    display: entry.display,
                    page: entry.page
                ),
                thumbnailData: thumbData
            )
        }
    }

    /// Scan text for `archivereader://` URLs and produce paste entries (no thumbnails).
    ///
    /// The line split goes through `BlockParser.splitLines` and the trim through
    /// `.whitespacesAndNewlines` — both halves are required (W3.notes-paste-url-line-split, the sixth
    /// instance of the `W3.notes-cr-line-start` family). This is the plain-text pasteboard FALLBACK, i.e.
    /// the "operator copied this out of an email, a chat or a Word doc" path, which is exactly where CRLF
    /// comes from; `split(separator: "\n")` did not split a CRLF or lone-CR paste at all, and
    /// `.whitespaces` is space + tab, so the terminator survived into the URL. `URL(string:)` does not
    /// reject a control character — it percent-encodes it — so the failure was silent either way:
    /// measured, a CRLF-separated pair of PAGE links yielded ZERO blocks (the terminator lands on the
    /// trailing `page=` item, `Int("1\r\n")` is nil, the whole link is rejected), and a pair of
    /// doc-level links yielded ONE block whose `relativePath` had swallowed the next link
    /// (`"A.pdf\r\narchivereader://reveal?root=…"`).
    ///
    /// Rich-text paste also uses VT, FF, LINE SEPARATOR and PARAGRAPH SEPARATOR as row boundaries.
    /// Normalize those four *only here*, before asking the canonical parser to split: widening
    /// `BlockParser.splitLines` would rewrite front-matter and note-body semantics. This is intentionally not a wider
    /// `containsLineTerminator` guard — splitting first preserves both links
    /// (W3.notes-paste-url-line-split-fu1).
    static func scanURLs(in text: String) -> [PasteEntry] {
        var entries: [PasteEntry] = []
        for line in BlockParser.splitLines(normalizedPastedText(text)) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: trimmed),
                  case .readerReveal(_, let rel, let page, _) = DurableLink(url: url),
                  !BlockParser.containsLineTerminator(rel) else {
                continue
            }
            entries.append(textEntry(link: trimmed, rel: rel, page: page))
        }
        return entries
    }

    /// The entry a bare link yields: page from the link, display from its file name, no thumbnail.
    private static func textEntry(link: String, rel: String, page: Int?) -> PasteEntry {
        let basename = URL(fileURLWithPath: rel).lastPathComponent
        let name = basename.hasSuffix(".pdf") || basename.hasSuffix(".PDF")
            ? String(basename.dropLast(4)) : basename
        let display = page.map { "\(name) \u{2014} p. \($0)" } ?? name

        return PasteEntry(
            kind: page != nil ? .readerPage : .readerDoc,
            anchor: SourceAnchor(
                link: link,
                display: display,
                page: page
            ),
            thumbnailData: nil
        )
    }

    /// Paste-only line separators. `BlockParser` deliberately does not recognize these: in a note body
    /// they are text, but in a copied Reader-link list they are the same row boundary as a newline.
    private static let pastedTextOnlyLineSeparators = ["\u{000B}", "\u{000C}", "\u{2028}", "\u{2029}"]

    private static func normalizedPastedText(_ text: String) -> String {
        pastedTextOnlyLineSeparators.reduce(text) { partial, separator in
            partial.replacingOccurrences(of: separator, with: "\n")
        }
    }

    // MARK: - Thumbnail import

    /// Import thumbnail PNG data as an asset. Returns the `assets/…` relative path, or nil on failure.
    @MainActor
    static func importThumbnail(
        _ data: Data, page: Int?, assetStore: EditorAssetStore
    ) -> String? {
        let name = page.map { "p\($0)-thumb.png" } ?? "doc-thumb.png"
        return try? assetStore.addAsset(data, preferredName: name)
    }

    /// Whether `relativePath` is a thumbnail `importThumbnail` wrote: `assets/p<N>-thumb.png` or
    /// `assets/doc-thumb.png`, with the `-<n>` an asset store appends to a taken name. The editor draws these
    /// smaller than other images (`InlineImageAttachment.maxSourceThumbnailSize`).
    static func isThumbnailAsset(_ relativePath: String) -> Bool {
        relativePath.wholeMatch(of: /assets\/(p[0-9]+|doc)-thumb(-[0-9]+)?\.png/) != nil
    }
}
