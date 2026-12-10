import AppKit
import ArchiveCore
import ArchiveNotesCore

// NoteExport.swift — File ▸ Export… and File ▸ Print… for notes and extracts (W49.notes-export-print).
//
// A library is a package whose `.md` files sit in UUID folders, so before this a note could leave the app only
// by copy and paste. Export writes separate or combined documents in a folder the user chooses; Print sends
// the same rendering to the print system.
//
// What it writes and where:
//  * Only NEW files and folders, in the chosen folder. Nothing is ever replaced: a name already there gets
//    " 2", " 3"… (exclusive `openat`/`mkdirat`), so an export cannot overwrite the user's own file, even one
//    made between the check and the write.
//  * Never inside the library or a granted archive folder (`NoteExportDestination.refusal`): the library holds
//    the notes themselves, and the archive corpus is read-only by the app's Core Directive. The checked folder is
//    held open and every write is made relative to it (`ExportDirectory`), after checking that the chosen path
//    still names it and that it is still outside both (S-166): a folder moved or replaced by a link into an
//    archive after the check gets nothing.
//  * The store is only read (`NotesModel.exportSources`). Images are read through `AssetPathResolver`, the
//    inline-image read seam, so a reference that escapes the item's own `assets/` is never followed.
//
// Every format starts from one Markdown text per item (`NoteExportComposer.markdown`): the title, the date and
// the tags, saved Zotero references, the leading prose, then each source block with a visible "Source:" line in place of its
// `<!-- block: -->` header, which other Markdown readers hide and Word would show as raw markup.

/// The formats File ▸ Export… offers.
enum NoteExportFormat: String, CaseIterable, Identifiable, Sendable {
    case markdown, plainText, richText, word, pdf

    var id: String { rawValue }

    var title: String {
        switch self {
        case .markdown: "Markdown, with Images"
        case .plainText: "Plain Text"
        case .richText: "Rich Text (RTF)"
        case .word: "Word Document"
        case .pdf: "PDF"
        }
    }

    var fileExtension: String {
        switch self {
        case .markdown: "md"
        case .plainText: "txt"
        case .richText: "rtf"
        case .word: "docx"
        case .pdf: "pdf"
        }
    }

    /// Where the last choice is remembered.
    static let defaultsKey = "notes.export.format"

    static func remembered(_ defaults: UserDefaults = .standard) -> NoteExportFormat {
        defaults.string(forKey: defaultsKey).flatMap(NoteExportFormat.init(rawValue:)) ?? .markdown
    }
}

enum NoteExportGrouping: String {
    case separate, listOrder, chronological

    func ordered(_ sources: [NoteExportSource]) -> [NoteExportSource] {
        guard self == .chronological else { return sources }
        // Use the list's archival date key (including partial dates), with undated items last.
        // Swift's stable sort preserves list order within the same date.
        return sources.sorted {
            ($0.item.sortDate ?? Int.max) < ($1.item.sortDate ?? Int.max)
        }
    }
}

/// One item as Export and Print read it: the stored item, its folder in the library (the base its `assets/`
/// references resolve against) and the date as the list shows it.
struct NoteExportSource: Sendable {
    let item: Item
    let itemDirectory: URL
    let dateText: String?

    var displayTitle: String {
        let trimmed = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled" : trimmed
    }
}

/// The Markdown text every format starts from. Pure: no file system, no AppKit.
enum NoteExportComposer {

    /// The item as one Markdown document. Block text is copied verbatim, so nothing the user wrote is changed.
    static func markdown(_ source: NoteExportSource) -> String {
        let item = source.item
        var head = "# \(escapeInline(source.displayTitle))"
        var meta: [String] = []
        if let date = source.dateText, !date.isEmpty { meta.append("Date: \(escapeInline(date))") }
        if !item.tags.isEmpty { meta.append("Tags: \(item.tags.map(escapeInline).joined(separator: ", "))") }
        if !meta.isEmpty { head += "\n\n" + meta.joined(separator: "  \n") }

        var parts = [head]
        if !item.zotero.isEmpty {
            parts.append("## Zotero References\n\n" + item.zotero.map(zoteroReferenceLine).joined(separator: "\n"))
        }
        // A typed line shaped like a block header is held unescaped in memory; escaped again here, as the file
        // writes it, so it stays text instead of becoming a source chip (or a hidden comment in other readers).
        if let leading = trimmedTrailingNewlines(BlockParser.escapingHeaderLines(item.trailingBodyRaw ?? "")),
           !leading.isEmpty {
            parts.append(leading)
        }
        for block in item.blocks {
            if let line = sourceLine(block) { parts.append(line) }
            if let body = trimmedTrailingNewlines(BlockParser.escapingHeaderLines(block.markdown)), !body.isEmpty {
                parts.append(body)
            }
        }
        return parts.joined(separator: "\n\n") + "\n"
    }

    private static func zoteroReferenceLine(_ reference: ZoteroRef) -> String {
        let citation = reference.citation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cachedText = escapeInline(citation)
        if let link = ZoteroSelectLink.parse(reference.selectLink)?.selectLink {
            // The address stays visible on paper and is also a link in formats that support it.
            return cachedText.isEmpty ? "- <\(link)>" : "- \(cachedText) <\(link)>"
        }
        let storedLink = reference.selectLink.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = escapeInline(storedLink.isEmpty ? reference.itemKey : storedLink)
        return cachedText.isEmpty ? "- \(address)" : "- \(cachedText) \(address)"
    }

    /// The visible provenance line that stands in for a block's header: its label, page and link.
    static func sourceLine(_ block: Block) -> String? {
        guard let source = block.source, !block.headerless else { return nil }
        var label = [source.display, source.noteRef, source.link]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? kindLabel(block.kind)
        if let page = source.page { label += ", p. \(page)" }
        var line = "> Source: \(escapeInline(label))"
        if let link = source.link, !link.isEmpty, link != source.display {
            line += "  \n> \(escapeInline(link))"
        }
        if let select = source.zoteroSelect, !select.isEmpty {
            line += "  \n> \(escapeInline(select))"
        }
        return line
    }

    private static func kindLabel(_ kind: Block.Kind) -> String {
        switch kind {
        case .readerPage, .readerDoc: "Archive document"
        case .zoteroItem, .zoteroAttachment: "Zotero"
        case .notePassage: "Note"
        case .freeform: "Source"
        }
    }

    /// Backslash-escape the characters that would turn a title, date or label into styling or a link.
    static func escapeInline(_ text: String) -> String {
        var out = ""
        for ch in text {
            if "\\`*_[]<>#|&~".contains(ch) { out.append("\\") }
            out.append(ch.isNewline ? " " : ch)
        }
        return out
    }

    private static func trimmedTrailingNewlines(_ text: String) -> String? {
        var s = Substring(text)
        while let last = s.last, last == "\n" || last == "\r" { s = s.dropLast() }
        return String(s)
    }

    // Reserve space under the 255-byte filename limit for the last numbered attempt and longest extension.
    private static let stemByteLimit: Int = {
        let extensions = NoteExportFormat.allCases.map(\.fileExtension) + [NoteExportWriter.zoteroFileExtension]
        let extensionBytes = extensions.map { $0.utf8.count }.max() ?? 0
        return 255 - " \(NoteExportWriter.maxAttempts).".utf8.count - extensionBytes
    }()

    /// A filename stem for `title`: no NUL, path separators, colons, or leading dot.
    static func fileName(for title: String) -> String {
        var name = ""
        for character in title where character != "\0" {
            name.append("/:\\".contains(character) || character.isNewline ? "-" : character)
        }
        name = name.trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }

        var remaining = stemByteLimit
        var stem = name.prefix { character in
            remaining -= String(character).utf8.count
            return remaining >= 0
        }
        while let last = stem.last, last.isWhitespace { stem.removeLast() }
        return stem.isEmpty ? "Untitled" : String(stem)
    }
}

/// The attributed text Print, PDF, RTF, Word and plain text are made from.
@MainActor
enum NoteExportRenderer {

    /// Body size for printed and exported text; the editor's 14 pt reads large on paper.
    static let fontSize: CGFloat = 12

    /// Every source, in order, each after the first marked `.exportPageBreak` so print starts it on a new page. With `embedImages`, each image the item owns is drawn
    /// at up to `imageWidth`; without (RTF, Word, plain text, which cannot carry them), and for an image that is
    /// missing or outside the item's `assets/`, an "[Image: alt]" line keeps its place.
    static func attributed(_ sources: [NoteExportSource], embedImages: Bool,
                           imageWidth: CGFloat = 468, imageHeight: CGFloat = .greatestFiniteMagnitude) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (index, source) in sources.enumerated() {
            if index > 0 { out.append(NSAttributedString(string: "\n\n")) }
            let parsed = MarkdownBridge.parse(markdown: NoteExportComposer.markdown(source), fontSize: fontSize)
            let text = NSMutableAttributedString(attributedString: parsed)
            replaceAttachments(in: text, source: source, embedImages: embedImages,
                               imageWidth: imageWidth, imageHeight: imageHeight)
            insertListMarkers(in: text)
            if index > 0, text.length > 0 {
                text.addAttribute(.exportPageBreak, value: true, range: NSRange(location: 0, length: 1))
            }
            out.append(text)
        }
        resolveColorsForPaper(out)
        return out
    }

    private static func replaceAttachments(in text: NSMutableAttributedString, source: NoteExportSource,
                                           embedImages: Bool, imageWidth: CGFloat, imageHeight: CGFloat) {
        var found: [(NSRange, NSTextAttachment)] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let attachment = value as? NSTextAttachment { found.append((range, attachment)) }
        }
        for (range, attachment) in found.reversed() {
            let attrs = text.attributes(at: range.location, effectiveRange: nil)
            let path = attrs[.noteImageRelPath] as? String ?? (attachment as? InlineImageAttachment)?.relativePath
            let alt = (attachment as? InlineImageAttachment)?.altText ?? ""
            var plain = attrs
            plain[.attachment] = nil
            if embedImages, let path,
               case .resolved(let url) = AssetPathResolver.resolve(path, inItemDirectory: source.itemDirectory),
               let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 {
                let picture = NSTextAttachment()
                picture.image = image
                let scale = min(1, imageWidth / image.size.width, imageHeight / image.size.height)
                picture.bounds = NSRect(x: 0, y: 0, width: image.size.width * scale, height: image.size.height * scale)
                let replacement = NSMutableAttributedString(attachment: picture)
                replacement.addAttributes(plain.filter { $0.key == .paragraphStyle },
                                          range: NSRange(location: 0, length: replacement.length))
                text.replaceCharacters(in: range, with: replacement)
            } else if path != nil {
                let label = alt.isEmpty ? "[Image]" : "[Image: \(alt)]"
                text.replaceCharacters(in: range, with: NSAttributedString(string: label, attributes: plain))
            } else {
                // Not an image (a source chip, should one survive the composer's escaping): its label, never nothing.
                let anchor = (attrs[.noteBlockSource] as? SourceAnchorBox)?.anchor
                let label = [anchor?.display, anchor?.link].compactMap { $0 }.first { !$0.isEmpty }
                text.replaceCharacters(in: range, with: NSAttributedString(string: label.map { "[\($0)]" } ?? "[Attachment]",
                                                                           attributes: plain))
            }
        }
    }

    /// The editor draws list bullets and numbers itself (`EditorTextView`, `ListMarkers`); the text holds only the
    /// items. Paper, RTF, Word and plain text get them as characters, numbered as the editor shows them.
    static func insertListMarkers(in text: NSMutableAttributedString) {
        let markers = ListMarkers.markers(in: text, range: NSRange(location: 0, length: text.length))
        for marker in markers.reversed() {
            let attrs = text.attributes(at: marker.location, effectiveRange: nil)
            text.insert(NSAttributedString(string: marker.text + " ", attributes: attrs), at: marker.location)
        }
    }

    /// Plain text: the attributed text's characters, with each link's address after its label when they differ,
    /// since plain text cannot hold the link itself.
    static func plainText(_ sources: [NoteExportSource]) -> String {
        let text = NSMutableAttributedString(attributedString: attributed(sources, embedImages: false))
        var links: [(NSRange, String)] = []
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            let address = (value as? URL)?.absoluteString ?? (value as? String)
            guard let address, !address.isEmpty,
                  (text.string as NSString).substring(with: range) != address else { return }
            links.append((range, address))
        }
        for (range, address) in links.reversed() {
            text.insert(NSAttributedString(string: " (\(address))"), at: NSMaxRange(range))
        }
        return text.string
    }

    /// The editor's colours follow Dark Mode; paper is white. Each colour becomes its fixed light-appearance value,
    /// so white-on-dark text does not print white on white.
    static func resolveColorsForPaper(_ text: NSMutableAttributedString) {
        guard let light = NSAppearance(named: .aqua) else { return }
        let whole = NSRange(location: 0, length: text.length)
        for key in [NSAttributedString.Key.foregroundColor, .backgroundColor, .underlineColor, .strikethroughColor] {
            var changes: [(NSRange, NSColor)] = []
            text.enumerateAttribute(key, in: whole) { value, range, _ in
                guard let color = value as? NSColor else { return }
                var fixed = color
                light.performAsCurrentDrawingAppearance { fixed = color.usingColorSpace(.sRGB) ?? color }
                changes.append((range, fixed))
            }
            for (range, color) in changes { text.addAttribute(key, value: color, range: range) }
        }
        var missing: [NSRange] = []
        text.enumerateAttribute(.foregroundColor, in: whole) { value, range, _ in
            if value == nil { missing.append(range) }
        }
        for range in missing { text.addAttribute(.foregroundColor, value: NSColor.black, range: range) }
    }

    /// A text view laid out at `width` for printing or PDF. TextKit 1, the layout AppKit paginates.
    static func printableView(_ text: NSAttributedString, width: CGFloat) -> ExportTextView {
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.widthTracksTextView = false
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        let view = ExportTextView(frame: NSRect(x: 0, y: 0, width: width, height: 1), textContainer: container)
        view.ownedStorage = storage
        view.isEditable = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.textContainerInset = .zero
        view.drawsBackground = false
        view.appearance = NSAppearance(named: .aqua)
        layout.ensureLayout(for: container)
        let height = ceil(layout.usedRect(for: container).height) + 1
        view.setFrameSize(NSSize(width: width, height: max(height, 1)))
        var breaks: [CGFloat] = []
        text.enumerateAttribute(.exportPageBreak, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard value as? Bool == true else { return }
            let glyph = layout.glyphIndexForCharacter(at: range.location)
            breaks.append(layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY)
        }
        view.pageBreaks = breaks
        return view
    }

    /// The print settings Export's PDF and Print start from: the user's paper, fitted to the page width.
    static func printInfo() -> NSPrintInfo {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        return info
    }

    static func printableWidth(_ info: NSPrintInfo) -> CGFloat {
        max(200, info.paperSize.width - info.leftMargin - info.rightMargin)
    }

    /// Render directly to PDF. AppKit's save-as-PDF print job can leak printer allocations.
    /// Use the same TextKit layout and note breaks as Print, with one glyph range per page.
    static func pdfData(_ sources: [NoteExportSource]) throws -> Data {
        let info = printInfo()
        var paper = CGRect(origin: .zero, size: info.paperSize)
        let printable = CGRect(x: info.leftMargin, y: info.bottomMargin,
                               width: paper.width - info.leftMargin - info.rightMargin,
                               height: paper.height - info.topMargin - info.bottomMargin)
        let width = printableWidth(info)
        let scale = min(info.scalingFactor, printable.width / width)
        guard scale.isFinite, scale > 0, printable.height.isFinite, printable.height > 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        let pageHeight = printable.height / scale
        let text = attributed(sources, embedImages: true, imageWidth: width,
                              imageHeight: max(1, pageHeight - 2 * fontSize))
        let view = printableView(text, width: width)
        let bytes = NSMutableData()
        guard let layout = view.layoutManager, let consumer = CGDataConsumer(data: bytes as CFMutableData),
              let pdf = CGContext(consumer: consumer, mediaBox: &paper, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let noteBreaks = Set(view.pageBreaks)
        var firstGlyph = 0
        var pageTop: CGFloat = 0
        func drawPage(endingBefore end: Int) {
            let glyphs = NSRange(location: firstGlyph, length: end - firstGlyph)
            pdf.beginPDFPage(nil)
            pdf.saveGState()
            pdf.clip(to: printable)
            pdf.translateBy(x: printable.minX, y: printable.maxY + pageTop * scale)
            pdf.scaleBy(x: scale, y: -scale)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: pdf, flipped: true)
            layout.drawBackground(forGlyphRange: glyphs, at: .zero)
            layout.drawGlyphs(forGlyphRange: glyphs, at: .zero)
            NSGraphicsContext.restoreGraphicsState()
            pdf.restoreGState()
            pdf.endPDFPage()
        }
        let glyphCount = layout.numberOfGlyphs
        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: glyphCount)) {
            line, _, _, glyphs, _ in
            guard glyphs.location > firstGlyph,
                  line.maxY - pageTop > pageHeight || noteBreaks.contains(line.minY) else { return }
            drawPage(endingBefore: glyphs.location)
            firstGlyph = glyphs.location
            pageTop = line.minY
        }
        drawPage(endingBefore: glyphCount)
        pdf.closePDF()
        withExtendedLifetime(view) {}   // The view owns the text storage used during drawing.
        return bytes as Data
    }
}

/// Keeps its text storage alive (a TextKit 1 text view does not own the storage behind its container), and ends a
/// printed page where the next item starts, so each item of a combined print begins on a new page.
final class ExportTextView: NSTextView {
    var ownedStorage: NSTextStorage?
    /// The tops, in view coordinates, of the items after the first.
    var pageBreaks: [CGFloat] = []

    override func adjustPageHeightNew(_ newBottom: UnsafeMutablePointer<CGFloat>, top oldTop: CGFloat,
                                      bottom oldBottom: CGFloat, limit bottomLimit: CGFloat) {
        super.adjustPageHeightNew(newBottom, top: oldTop, bottom: oldBottom, limit: bottomLimit)
        if let next = pageBreaks.first(where: { $0 > oldTop + 0.5 && $0 < newBottom.pointee }) {
            newBottom.pointee = next
        }
    }
}

extension NSAttributedString.Key {
    /// Export's mark on the first character of each item after the first (`NoteExportRenderer.attributed`).
    static let exportPageBreak = NSAttributedString.Key("an.exportPageBreak")
}

/// Where Export may write.
enum NoteExportDestination {

    /// Why `folder` is refused, or nil when Export may write there: never inside the library (`storeRoot`) or a
    /// granted archive folder. Paths are compared canonically, component by component, so a symlink or a
    /// `/private/var` spelling cannot slip a folder past the check.
    static func refusal(for folder: URL, storeRoot: URL?, archiveRoots: [URL]) -> String? {
        let target = canonicalComponents(folder)
        if let storeRoot, isWithin(target, canonicalComponents(storeRoot)) {
            return libraryRefusal
        }
        if archiveRoots.contains(where: { isWithin(target, canonicalComponents($0)) }) {
            return archiveRefusal
        }
        // An archive or library this app was never given still carries the suite's root marker: refuse a folder at
        // or below one. Best effort (a folder the sandbox will not show reads as unmarked); the list above is the rule.
        var folderURL = folder.standardizedFileURL.resolvingSymlinksInPath()
        while folderURL.pathComponents.count > 1 {
            let marker = folderURL.appendingPathComponent(RootMarker.filename)
            if FileManager.default.fileExists(atPath: marker.path) {
                return (try? RootMarker.read(at: folderURL))?.kind == .notes ? libraryRefusal : archiveRefusal
            }
            folderURL.deleteLastPathComponent()
        }
        return nil
    }

    private static let libraryRefusal = "That folder is inside a library. Choose a folder outside it, such as Documents."
    private static let archiveRefusal =
        "That folder is inside an archive folder, which Archive Notes never writes to. Choose another folder."

    private static func canonicalComponents(_ url: URL) -> [String] {
        url.standardizedFileURL.resolvingSymlinksInPath().pathComponents.filter { $0 != "/" }
            .map { $0.precomposedStringWithCanonicalMapping.lowercased() }
    }

    private static func isWithin(_ path: [String], _ base: [String]) -> Bool {
        !base.isEmpty && path.count >= base.count && Array(path.prefix(base.count)) == base
    }
}

/// Writes separate or combined documents. Markdown with images gets a folder with the document and its assets.
@MainActor
enum NoteExportWriter {

    fileprivate nonisolated static let maxAttempts = 999
    fileprivate nonisolated static let zoteroFileExtension = "json"

    enum ExportError: LocalizedError {
        case refused(String)
        case noName(String)

        var errorDescription: String? {
            switch self {
            case .refused(let why): why
            case .noName(let title): "No free file name was found for “\(title)”."
            }
        }
    }

    static func writeZoteroJSON(_ data: Data, folder: String, into destination: URL,
                                storeRoot: URL?, archiveRoots: [URL]) throws -> URL {
        let directory = try ExportDirectory.checked(destination, storeRoot: storeRoot, archiveRoots: archiveRoots)
        let name = NoteExportComposer.fileName(for: "\(folder) Sources")
        return try writeNew(data, base: name, ext: zoteroFileExtension, into: directory)
    }

#if DEBUG
    /// Test seam (S-166): runs once the destination has been checked, before anything is rendered or written.
    static var afterDestinationCheckForTesting: (@MainActor (URL) -> Void)?
#endif

    /// Write every source into `folder` as `format`. Returns what was written, in order.
    static func export(_ sources: [NoteExportSource], as format: NoteExportFormat, into folder: URL,
                       storeRoot: URL?, archiveRoots: [URL], grouping: NoteExportGrouping = .separate,
                       fileManager: FileManager = .default) throws -> [URL] {
        let directory = try ExportDirectory.checked(folder, storeRoot: storeRoot, archiveRoots: archiveRoots)
#if DEBUG
        afterDestinationCheckForTesting?(folder)
#endif
        if grouping != .separate, sources.count > 1 {
            return [try write(grouping.ordered(sources), as: format, base: "Combined Notes", into: directory)]
        }
        return try sources.map { source in
            let base = NoteExportComposer.fileName(for: source.displayTitle)
            return try write([source], as: format, base: base, into: directory)
        }
    }

    private static func write(_ sources: [NoteExportSource], as format: NoteExportFormat, base: String,
                              into folder: ExportDirectory) throws -> URL {
        let data: Data
        switch format {
        case .markdown:
            return try writeMarkdown(sources, base: base, into: folder)
        case .pdf:
            data = try NoteExportRenderer.pdfData(sources)
        case .plainText:
            data = Data(NoteExportRenderer.plainText(sources).utf8)
        case .richText, .word:
            let text = NoteExportRenderer.attributed(sources, embedImages: false)
            let type: NSAttributedString.DocumentType = format == .word ? .officeOpenXML : .rtf
            data = try text.data(from: NSRange(location: 0, length: text.length),
                                 documentAttributes: [.documentType: type])
        }
        return try writeNew(data, base: base, ext: format.fileExtension, into: folder)
    }

    /// A free name for `base`: "Name.ext", then "Name 2.ext", … The caller's write is what claims it.
    private static func candidate(_ base: String, ext: String?, attempt: Int) -> String {
        let name = attempt == 1 ? base : "\(base) \(attempt)"
        return ext.map { "\(name).\($0)" } ?? name
    }

    /// Write `data` to a new file; a name already taken moves on to the next.
    private static func writeNew(_ data: Data, base: String, ext: String, into folder: ExportDirectory) throws -> URL {
        for attempt in 1...maxAttempts {
            let name = candidate(base, ext: ext, attempt: attempt)
            if try folder.createFile(named: name, data: data) { return folder.url.appendingPathComponent(name) }
        }
        throw ExportError.noName(base)
    }

    /// A new, empty folder for `base`.
    private static func makeNewFolder(_ base: String, in folder: ExportDirectory) throws -> ExportDirectory {
        for attempt in 1...maxAttempts {
            if let made = try folder.makeDirectory(named: candidate(base, ext: nil, attempt: attempt)) { return made }
        }
        throw ExportError.noName(base)
    }

    private static func writeMarkdown(_ sources: [NoteExportSource], base: String,
                                      into folder: ExportDirectory) throws -> URL {
        let combined = sources.count > 1
        var assets: [(path: String, url: URL)] = []
        let documents = sources.enumerated().map { index, source in
            let original = NoteExportComposer.markdown(source)
            let markdown = NSMutableString(string: original)
            let matches = InlineImageMarkdown.pattern.matches(
                in: original, range: NSRange(location: 0, length: markdown.length))
            let imageOffsets = combined && !matches.isEmpty ? MarkdownSourceExtensions.imageOffsets(in: original) : []
            var targets: Set<String> = []
            var combinedPaths: [URL: String] = [:]
            var replacements: [(NSRange, String)] = []
            for match in matches {
                if combined, !imageOffsets.contains(match.range.location) { continue }
                let range = match.range(at: 2)
                let path = InlineImageMarkdown.decodeDestination(markdown.substring(with: range))
                guard case .resolved(let url) = AssetPathResolver.resolve(path, inItemDirectory: source.itemDirectory),
                      (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                else { continue }
                if !combined {
                    let target = path.split(separator: "/").filter { $0 != "." }.joined(separator: "/")
                    if targets.insert(target.lowercased()).inserted { assets.append((target, url)) }
                } else {
                    // Each note has its own namespace; distinct files with the same name also stay distinct.
                    let target = combinedPaths[url] ??
                        "assets/note-\(index + 1)/\(combinedPaths.count + 1)/\(url.lastPathComponent)"
                    if combinedPaths.updateValue(target, forKey: url) == nil { assets.append((target, url)) }
                    replacements.append((range, InlineImageMarkdown.destination(target)))
                }
            }
            for (range, destination) in replacements.reversed() { markdown.replaceCharacters(in: range, with: destination) }
            return markdown as String
        }
        let markdown = documents.joined(separator: "\n---\n\n")
        guard !assets.isEmpty else {
            return try writeNew(Data(markdown.utf8), base: base, ext: "md", into: folder)
        }
        let noteFolder = try makeNewFolder(base, in: folder)
        for asset in assets {
            var parts = asset.path.split(separator: "/").map(String.init)
            let name = parts.removeLast()
            var target = noteFolder
            for part in parts { target = try target.subdirectory(named: part) }
            guard try target.createFile(named: name, data: try Data(contentsOf: asset.url)) else {
                throw CocoaError(.fileWriteFileExists)
            }
        }
        _ = try writeNew(Data(markdown.utf8), base: base, ext: "md", into: noteFolder)
        return noteFolder.url
    }
}

/// An export folder held from its check to the last write (S-166). Files and folders are made relative to its
/// descriptor, so they land in the folder that was checked; before each one, the chosen path must still name that
/// folder (and each folder Export made inside it), and the folder must still be outside the library and every
/// archive where it now is. A folder moved, or replaced by a link into an archive, after the check gets nothing
/// more, and the export stops with the reason. Each is checked again once made, and a file or folder made in the
/// moment a folder moved is removed again.
@MainActor
final class ExportDirectory {
#if DEBUG
    /// Test seam (S-166): runs with each name just before it is made.
    static var beforeCreateForTesting: (@MainActor (String) -> Void)?
#endif

    /// The path the user chose (or a folder Export made in it), used to name what is written.
    let url: URL
    private let descriptor: Int32
    private let device: dev_t
    private let inode: ino_t
    private let parent: ExportDirectory?
    private let storeRoot: URL?
    private let archiveRoots: [URL]

    static let changedRefusal = "The chosen folder moved or changed during the export, so nothing more was written. "
        + "Choose the folder again."

    private init(url: URL, descriptor: Int32, parent: ExportDirectory?, storeRoot: URL?, archiveRoots: [URL]) throws {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else {
            let code = errno
            close(descriptor)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        self.url = url
        self.descriptor = descriptor
        self.device = info.st_dev
        self.inode = info.st_ino
        self.parent = parent
        self.storeRoot = storeRoot
        self.archiveRoots = archiveRoots
    }

    deinit { close(descriptor) }

    /// Check the chosen folder and hold it. The path is followed, as the user's choice may be a link to a folder.
    static func checked(_ folder: URL, storeRoot: URL?, archiveRoots: [URL]) throws -> ExportDirectory {
        if let why = NoteExportDestination.refusal(for: folder, storeRoot: storeRoot, archiveRoots: archiveRoots) {
            throw NoteExportWriter.ExportError.refused(why)
        }
        let descriptor = Darwin.open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let directory = try ExportDirectory(url: folder, descriptor: descriptor, parent: nil,
                                            storeRoot: storeRoot, archiveRoots: archiveRoots)
        try directory.verify()   // a change between the check and holding it
        return directory
    }

    /// The chosen path still names this folder, and where the folder now is may still be written.
    func verify() throws {
        try parent?.verify()
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_dev == device, info.st_ino == inode else {
            throw NoteExportWriter.ExportError.refused(Self.changedRefusal)
        }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &buffer) != -1,
              let path = buffer.withUnsafeBufferPointer({ $0.baseAddress.flatMap(String.init(validatingCString:)) })
        else {
            throw NoteExportWriter.ExportError.refused(Self.changedRefusal)
        }
        let actual = URL(fileURLWithPath: path, isDirectory: true)
        if let why = NoteExportDestination.refusal(for: actual, storeRoot: storeRoot, archiveRoots: archiveRoots) {
            throw NoteExportWriter.ExportError.refused(why)
        }
    }

    /// Write `data` to a new file `name` here. False when the name is taken; nothing is ever replaced.
    func createFile(named name: String, data: Data) throws -> Bool {
        try aboutToCreate(name)
        let file = openat(descriptor, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        if file < 0 {
            if errno == EEXIST { return false }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { close(file) }
        var failure: Int32 = 0
        data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let written = Darwin.write(file, bytes.baseAddress! + offset, bytes.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    failure = errno
                    return
                }
                offset += written
            }
        }
        guard failure == 0 else {
            unlinkat(descriptor, name, 0)   // the partial file just made here
            throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
        }
        try checkMade(name, flags: 0)
        return true
    }

    /// Make a new, empty folder `name` here and hold it. Nil when the name is taken.
    func makeDirectory(named name: String) throws -> ExportDirectory? {
        try aboutToCreate(name)
        guard mkdirat(descriptor, name, 0o755) == 0 else {
            if errno == EEXIST { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        try checkMade(name, flags: AT_REMOVEDIR)
        return try child(named: name)
    }

    /// A folder inside one Export made: made if missing, reused if this export already made it. Never a link.
    func subdirectory(named name: String) throws -> ExportDirectory {
        try aboutToCreate(name)
        if mkdirat(descriptor, name, 0o755) == 0 {
            try checkMade(name, flags: AT_REMOVEDIR)
        } else if errno != EEXIST {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return try child(named: name)
    }

    /// One plain name, never a path or a step up, in a folder that is still where it was checked.
    private func aboutToCreate(_ name: String) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
#if DEBUG
        Self.beforeCreateForTesting?(name)
#endif
        try verify()
    }

    /// The folder moved in the moment `name` was made: remove what was just made (a folder only while empty).
    private func checkMade(_ name: String, flags: Int32) throws {
        do {
            try verify()
        } catch {
            unlinkat(descriptor, name, flags)
            throw error
        }
    }

    private func child(named name: String) throws -> ExportDirectory {
        let descriptor = openat(self.descriptor, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return try ExportDirectory(url: url.appendingPathComponent(name, isDirectory: true), descriptor: descriptor,
                                   parent: self, storeRoot: storeRoot, archiveRoots: archiveRoots)
    }
}
