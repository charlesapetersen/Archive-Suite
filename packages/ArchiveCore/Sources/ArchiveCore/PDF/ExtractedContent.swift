import Foundation
import PDFKit

/// The classifier's four measured classes. Unknown is nil, never an inferred printed page.
public enum OCRPageKind: String, CaseIterable, Codable, Sendable {
    case handwritten, typewritten, printed, forms

    public var displayName: String {
        switch self {
        case .handwritten: "Handwritten"
        case .typewritten: "Typewritten"
        case .printed: "Printed"
        case .forms: "Form or table"
        }
    }
}

/// Display provenance only. These strings never authorize an execution route or identify a model ID.
public struct PDFReaderProvenance: Sendable, Equatable {
    public let provider: String
    public let model: String
    public let processingDate: String

    public init(provider: String, model: String, processingDate: String) {
        self.provider = provider
        self.model = model
        self.processingDate = processingDate
    }
}

public enum PDFHeaderDiagnostic: String, Sendable, Equatable {
    case missingProvenance, malformedProvenance, missingKind, invalidKind, repeatedKind, outOfOrderKind
}

public struct PDFPageHeader: Sendable, Equatable {
    public var originalFilename: String?
    public var rawProvenance: String?
    public var provenance: PDFReaderProvenance?
    public var classification: String?
    public var kind: OCRPageKind?
    public var documentDate: String?
    public var sentWith: String?
    /// W46.date-route-header — the evidence behind a non-explicit document date, as one display line.
    public var dateEvidence: String?
    /// W47.item-fields-build — the document's own catalogue fields, as the item-field lines give them.
    public var itemFields = PDFItemFields()
    /// The applied straightening turn in degrees. Positive is counterclockwise.
    public var straightenedDegrees: Double?
    public var diagnostics: [PDFHeaderDiagnostic] = []
}

/// W47.item-fields-build — the item-field lines of a text page's header (SPEC §2-page PDF, "Item fields"): display
/// strings, each one physical line, a list joined with `; `. An output-time snapshot of the Processor's item-field
/// call; the publication date is the printed issue date, never the document's own date.
public struct PDFItemFields: Sendable, Equatable {
    public var documentKind: String?
    public var title: String?
    public var byline: String?
    public var publication: String?
    public var publicationDate: String?
    public var recipientPlace: String?
    public var lowerConfidence: Set<CheckableField> = []

    public init(documentKind: String? = nil, title: String? = nil, byline: String? = nil, publication: String? = nil,
                publicationDate: String? = nil, recipientPlace: String? = nil) {
        self.documentKind = documentKind
        self.title = title
        self.byline = byline
        self.publication = publication
        self.publicationDate = publicationDate
        self.recipientPlace = recipientPlace
    }

    public var isEmpty: Bool { self == PDFItemFields() }

    /// Each line's prefix, in SPEC order, with its value.
    public var lines: [(prefix: String, value: String)] {
        let values = [documentKind, title, byline, publication, publicationDate, recipientPlace]
        return values.enumerated().compactMap { index, value in
            guard let value else { return nil }
            let prefix = lowerConfidence.contains(CheckableField.itemFields[index])
                ? PDFHeaderParser.lowerConfidenceItemFieldPrefixes[index] ?? PDFHeaderParser.itemFieldPrefixes[index]
                : PDFHeaderParser.itemFieldPrefixes[index]
            return (prefix, value)
        }
    }

    /// The header lines, in SPEC order, each with Core's exact prefix.
    public var headerLines: [String] { lines.map { $0.prefix + $0.value } }

    /// A value as a line holds it: control characters and runs of white space one space, the middle dot a comma (it
    /// is the provenance separator), cut to `maxValue` characters with `…`. Nil when nothing is left.
    public static let maxValue = 120
    public static func lineValue(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var s = raw.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }.joined()
        s = s.replacingOccurrences(of: "·", with: ",")
        s = s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !s.isEmpty else { return nil }
        return s.count > maxValue ? String(s.prefix(maxValue - 1)) + "…" : s
    }
}

public struct ParsedPDFTextPage: Sendable, Equatable {
    public let header: PDFPageHeader?
    public let body: String
    internal var headerLineCount: Int = 0
    internal var headerText = ""
}

/// Zero-based physical text slot. Missing headers remain represented, so a summary cannot silently
/// apply the first pair's metadata to an unknown page. This is metadata, not proof of a valid pair.
public struct PDFTextPageMetadata: Sendable, Equatable {
    public let pageIndex: Int
    public let header: PDFPageHeader?
}

public enum PDFMetadataSummary<Value: Sendable & Equatable>: Sendable, Equatable {
    case unknown
    case uniform(Value)
    /// Includes a known value beside an unknown page, as well as two different known values.
    case mixed

    static func summarize(_ values: [Value?]) -> Self {
        guard values.contains(where: { $0 != nil }) else { return .unknown }
        guard let first = values.first, let first else { return .mixed }
        return values.allSatisfy { $0 == first } ? .uniform(first) : .mixed
    }
}

/// Full extraction, the first transcription for display, and the separate search text for the entire PDF.
/// Per-page metadata is separate: never apply the first text page's Kind/reader to a whole merged file.
public struct ExtractedContent: Sendable {
    public var fullBody: String
    public var strippedBody: String
    public var classification: String?
    public var pageCount: Int
    public var textPages: [PDFTextPageMetadata]
    /// What each physical page is (`PDFPageRole.roles(of:)`).
    public var pageRoles: [PDFPageRole]
    /// Text on every physical page, with recognized processing headers removed.
    public let searchBody: String
    public let processingHeader: String

    public var kindSummary: PDFMetadataSummary<OCRPageKind> {
        .summarize(textPages.map { $0.header?.kind })
    }
    public var readerSummary: PDFMetadataSummary<PDFReaderProvenance> {
        .summarize(textPages.map { $0.header?.provenance })
    }

    public init(fullBody: String, strippedBody: String, classification: String?, pageCount: Int,
                textPages: [PDFTextPageMetadata] = [], pageRoles: [PDFPageRole]? = nil,
                searchBody: String? = nil, processingHeader: String = "") {
        self.fullBody = fullBody
        self.strippedBody = strippedBody
        self.classification = classification
        self.pageCount = pageCount
        self.textPages = textPages
        self.pageRoles = pageRoles ?? PDFPageRole.pairs(pageCount)
        self.searchBody = searchBody ?? fullBody
        self.processingHeader = processingHeader
    }
}

/// W42.int-s5-searchable — what one physical page of an output is. With a carrier list (`PDFHeaderCarrier`) that has an
/// entry for every page, a page with a header is a searchable page, and the pages without one pair up in order, image
/// then text (an image left at the end, or before a searchable page, has no text page). Without a list that fits (none,
/// or the file was edited), a file is pairs (even pages images, odd pages text) only when one of its odd pages reads as
/// a SPEC text page, header and all (W40.reader-plain-pdf); otherwise it is an ordinary PDF, not made by the Processor,
/// and every page is its own page with no text page beside it.
public enum PDFPageRole: String, Sendable, Equatable {
    case image, text, searchable

    public static func roles(of document: PDFDocument) -> [PDFPageRole] {
        if let carried = document.documentRef.flatMap(PDFHeaderCarrier.pages(of:)), carried.count == document.pageCount {
            return roles(carried: carried, pageCount: document.pageCount)
        }
        return uncarried(document)
    }

    /// How many odd pages a file with no list is searched for a header. A Processor pair file has one on its first
    /// text page; the bound keeps a long ordinary PDF (a 500-page dissertation) from reading every page's text each
    /// time it opens or is searched.
    static let headerSearchPages = 8

    /// A file with no list that fits: pairs when one of its first odd pages has a SPEC header, else every page alone.
    static func uncarried(_ document: PDFDocument) -> [PDFPageRole] {
        let count = document.pageCount
        let paired = stride(from: 1, to: count, by: 2).prefix(headerSearchPages).contains { index in
            // The sentinel opens every header; a page without it is skipped before the line-order recovery.
            guard let page = document.page(at: index), page.string?.contains("Extracted text.") == true else { return false }
            return PDFHeaderParser.parse(page).header != nil
        }
        return paired ? pairs(count) : Array(repeating: .searchable, count: max(0, count))
    }

    public static func roles(carried: [String?], pageCount: Int) -> [PDFPageRole] {
        guard carried.count == pageCount else { return pairs(pageCount) }
        var roles: [PDFPageRole] = []
        var imageOpen = false
        for entry in carried {
            if entry != nil { roles.append(.searchable); imageOpen = false }
            else if imageOpen { roles.append(.text); imageOpen = false }
            else { roles.append(.image); imageOpen = true }
        }
        return roles
    }

    public static func pairs(_ pageCount: Int) -> [PDFPageRole] {
        (0..<max(0, pageCount)).map { $0 % 2 == 0 ? .image : .text }
    }
}

/// Read-only parsing of the single SPEC header grammar. Stripping and metadata use the same scan.
public enum PDFHeaderParser {
    public static let documentDatePrefix = "Document date: "
    public static let sentWithPrefix = "Sent with: "
    public static let dateEvidencePrefix = "Date evidence: "
    public static let kindPrefix = "Kind: "
    private static let straighteningPrefix = "Image straightened: "

    /// The correction applied to the oriented image, in a form readable on the text page as well as in XMP.
    public static func straighteningLine(degrees: Double) -> String? {
        guard (1...90).contains(abs(degrees)) else { return nil }
        let magnitude = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), abs(degrees))
        let direction = degrees > 0 ? "counterclockwise" : "clockwise"
        return "\(straighteningPrefix)\(magnitude) degrees \(direction)"
    }

    private static func straighteningDegrees(_ line: String) -> Double? {
        guard line.hasPrefix(straighteningPrefix) else { return nil }
        let parts = line.dropFirst(straighteningPrefix.count).split(separator: " ")
        guard parts.count == 3, let magnitude = Double(parts[0]) else { return nil }
        let degrees = parts[2] == "clockwise" ? -magnitude : magnitude
        return straighteningLine(degrees: degrees) == line ? degrees : nil
    }
    /// W47.item-fields-build — the item-field lines, after the date-evidence line, in this order.
    public static let documentKindPrefix = "Document kind: "
    public static let titlePrefix = "Title: "
    public static let bylinePrefix = "Byline: "
    public static let publicationPrefix = "Publication: "
    public static let publicationDatePrefix = "Publication date: "
    public static let recipientPlacePrefix = "Recipient place: "
    public static let itemFieldPrefixes = [documentKindPrefix, titlePrefix, bylinePrefix, publicationPrefix,
                                    publicationDatePrefix, recipientPlacePrefix]

    static let lowerConfidenceItemFieldPrefixes: [String?] = [
        "Document kind (lower confidence): ", nil, "Byline (lower confidence): ", nil,
        "Publication date (lower confidence): ", nil,
    ]

    public static func isItemFieldLine(_ line: String) -> Bool { itemFieldLine(line) != nil }

    private static func itemFieldLine(_ line: String) -> (index: Int, value: String, lowerConfidence: Bool)? {
        for (index, prefix) in itemFieldPrefixes.enumerated() {
            if line.hasPrefix(prefix) { return (index, String(line.dropFirst(prefix.count)), false) }
            if let lower = lowerConfidenceItemFieldPrefixes[index], line.hasPrefix(lower) {
                return (index, String(line.dropFirst(lower.count)), true)
            }
        }
        return nil
    }

    public static func extract(_ url: URL) -> ExtractedContent? {
        guard let doc = PDFDocument(url: url), !doc.isLocked else { return nil }
        // A list that does not fit is not read (`PDFPageRole`), so no page takes its header from it.
        let carried = doc.documentRef.flatMap(PDFHeaderCarrier.pages(of:)).flatMap { $0.count == doc.pageCount ? $0 : nil }
        let roles = carried.map { PDFPageRole.roles(carried: $0, pageCount: doc.pageCount) }
            ?? PDFPageRole.uncarried(doc)
        var texts: [String] = []
        var bodies: [String] = []
        var headers: [String] = []
        var textPages: [PDFTextPageMetadata] = []
        var firstTextPage: ParsedPDFTextPage?
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let text = page.string ?? ""
            let carriedText = carried?[i]
            // A merged PDF may contain a processing page outside the paired layout the viewer inferred.
            let inline = carriedText == nil && (roles[i] == .text || text.contains("Extracted text.")) ? parse(page) : nil
            let carriedHeader = carriedText.flatMap { parse($0).header }
            let headerText = carriedHeader == nil ? (inline?.headerText ?? "") : (carriedText ?? "")
            let body = inline.flatMap { $0.headerText.isEmpty ? nil : $0.body } ?? text
            if !body.isEmpty { bodies.append(body) }
            if !headerText.isEmpty { headers.append(headerText) }
            switch roles[i] {
            case .searchable:
                // W42.int-s5-searchable: the header is the carrier's; the page's own text is the layer, all body.
                if carriedHeader != nil, let carriedText { texts.append(carriedText) }
                if !text.isEmpty { texts.append(text) }
                textPages.append(PDFTextPageMetadata(pageIndex: i, header: carriedHeader))
                if firstTextPage == nil {
                    firstTextPage = ParsedPDFTextPage(header: carriedHeader,
                        body: text.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            case .text:
                if !text.isEmpty { texts.append(text) }
                textPages.append(PDFTextPageMetadata(pageIndex: i, header: inline?.header))
                if firstTextPage == nil { firstTextPage = inline }
            case .image:
                if !text.isEmpty { texts.append(text) }
            }
        }
        let fullBody = texts.joined(separator: "\n")
        return ExtractedContent(fullBody: fullBody,
            strippedBody: firstTextPage?.header != nil ? firstTextPage!.body : fullBody,
            classification: firstTextPage?.header?.classification, pageCount: doc.pageCount,
            textPages: textPages, pageRoles: roles,
            searchBody: headers.isEmpty ? fullBody : bodies.joined(separator: "\n"),
            processingHeader: headers.joined(separator: "\n"))
    }

    /// The header of every text page and searchable page of `doc`, in page order (`PDFPageRole`), without the bodies:
    /// for a caller that summarizes Kind or reader across a file.
    public static func textPageHeaders(_ doc: PDFDocument) -> [PDFPageHeader?] {
        // A list that does not fit is not read (`PDFPageRole`), so no page takes its header from it.
        let carried = doc.documentRef.flatMap(PDFHeaderCarrier.pages(of:)).flatMap { $0.count == doc.pageCount ? $0 : nil }
        let roles = PDFPageRole.roles(of: doc)
        return roles.indices.compactMap { i -> PDFPageHeader?? in
            switch roles[i] {
            case .image: return nil
            case .text: return .some(doc.page(at: i).flatMap { parse($0).header })
            case .searchable: return .some(carried?[i].flatMap { parse($0).header })
            }
        }
    }

    /// PDFKit can group short header lines together across a wide provenance line, returning Kind
    /// before provenance in `page.string`. Recover the header's physical order, but remove only its
    /// exact character ranges from the original string: never reorder the transcription or FTS text.
    public static func parse(_ page: PDFPage) -> ParsedPDFTextPage {
        let raw = page.string ?? ""
        guard page.rotation % 360 == 0,
              let selection = page.selection(for: page.bounds(for: .mediaBox)) else { return parse(raw) }
        let lines = selection.selectionsByLine().filter { !($0.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted {
                let a = $0.bounds(for: page), b = $1.bounds(for: page)
                return a.maxY != b.maxY ? a.maxY > b.maxY : a.minX < b.minX
            }
        let rawString = raw as NSString
        var orderedLines: [(text: String, selection: PDFSelection?)] = []
        for line in lines {
            orderedLines.append(((line.string ?? "").trimmingCharacters(in: .newlines), line))
            let ranges = (0..<line.numberOfTextRanges(on: page)).map { line.range(at: $0, on: page) }
            if let end = ranges.filter({ $0.location != NSNotFound && $0.location <= rawString.length
                && $0.length <= rawString.length - $0.location }).map({ $0.location + $0.length }).max(),
               hasBlankSeparator(after: end, in: rawString) {
                orderedLines.append(("", nil))
            }
        }
        let ordered = orderedLines.map(\.text).joined(separator: "\n")
        var parsed = parse(ordered)
        guard parsed.header != nil, parsed.headerLineCount > 0, parsed.headerLineCount <= orderedLines.count else {
            return parse(raw)
        }
        let body = NSMutableString(string: raw)
        var headerRanges = IndexSet()
        for line in orderedLines.prefix(parsed.headerLineCount).compactMap(\.selection) {
            for i in 0..<line.numberOfTextRanges(on: page) {
                let range = line.range(at: i, on: page)
                guard range.location != NSNotFound, range.location <= body.length,
                      range.length <= body.length - range.location else { return parse(raw) }
                headerRanges.insert(integersIn: range.location..<(range.location + range.length))
            }
        }
        for range in headerRanges.rangeView.reversed() {
            body.deleteCharacters(in: NSRange(location: range.lowerBound, length: range.count))
        }
        parsed = ParsedPDFTextPage(header: parsed.header,
            body: (body as String).trimmingCharacters(in: .whitespacesAndNewlines),
            headerLineCount: parsed.headerLineCount, headerText: parsed.headerText)
        return parsed
    }

    /// Preserve a separator PDFKit actually retained. Inspect only the whitespace immediately
    /// following a selected line, so a later blank paragraph cannot change the header boundary.
    static func hasBlankSeparator(after offset: Int, in raw: NSString) -> Bool {
        guard offset >= 0, offset <= raw.length else { return false }
        var end = offset
        while end < raw.length, let scalar = UnicodeScalar(Int(raw.character(at: end))),
              CharacterSet.whitespacesAndNewlines.contains(scalar) { end += 1 }
        let gap = raw.substring(with: NSRange(location: offset, length: end - offset))
            .replacingOccurrences(of: "\r\n", with: "\n")
        return gap.unicodeScalars.filter { CharacterSet.newlines.contains($0) }.count >= 2
    }

    public static func parseClassification(from text: String) -> String? { parse(text).header?.classification }
    public static func stripHeader(from pageText: String) -> String { parse(pageText).body }

    /// Stops at a blank separator or the first non-header line (PDFKit often drops blank lines).
    /// A valid-looking optional field at the very start of the body without that separator is
    /// intrinsically ambiguous in this format; it can be consumed as a header field. No body search.
    public static func parse(_ text: String) -> ParsedPDFTextPage {
        let lines = text.components(separatedBy: .newlines)
        func trimmed(_ index: Int) -> String { lines[index].trimmingCharacters(in: .whitespaces) }
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "Extracted text." else {
            return ParsedPDFTextPage(header: nil, body: lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
        }
        var header = PDFPageHeader()
        // One optional filename precedes provenance. PDFKit can split that filename at an underscore
        // into two extracted lines. Inspect only these prefix slots, never arbitrary body lines.
        let candidates = [1, 2, 3].compactMap { start -> ProvenanceCandidate? in
            guard start < lines.count, (1..<start).allSatisfy({ !trimmed($0).isEmpty }),
                  start < 3 || !isField(trimmed(2)) else { return nil }
            return provenanceCandidate(lines, at: start)
        }
        // Only the first prefix slot can be a dot-containing filename. Once a provenance line
        // occupies the slot after it, keep even a malformed one; never repair it from the body.
        let first = candidates.first
        let selected: ProvenanceCandidate?
        if let first, first.start == 1, !first.complete,
           (first.raw.components(separatedBy: " · ").count < 3 || looksLikeFilename(first.raw)),
           let afterFilename = candidates.first(where: { $0.start == 2 }) {
            selected = afterFilename
        } else { selected = first ?? longFilenameCandidate(lines) }
        guard let meta = selected else {
            header.diagnostics = [.missingProvenance, .missingKind]
            return ParsedPDFTextPage(header: header, body: lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if meta.start > 1 { header.originalFilename = lines[1..<meta.start].joined(separator: "\n") }
        header.rawProvenance = meta.raw
        header.provenance = parseProvenance(meta.raw)
        if header.provenance == nil { header.diagnostics.append(.malformedProvenance) }

        var index = meta.end
        var lastField = -1
        var kinds: [String] = []
        while index < lines.count {
            let line = trimmed(index)
            if line.isEmpty { index += 1; break }
            let field: Int
            let value: String
            var lowerConfidence = false
            var turn: Double?
            if line.hasPrefix("Classification:") {
                field = 0; value = String(line.dropFirst("Classification:".count)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("Kind:") {
                field = 1; value = String(line.dropFirst("Kind:".count)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix(documentDatePrefix) {
                field = 2; value = String(line.dropFirst(documentDatePrefix.count))
            } else if line.hasPrefix(sentWithPrefix) {
                field = 3; value = String(line.dropFirst(sentWithPrefix.count))
            } else if line.hasPrefix(dateEvidencePrefix) {
                field = 4; value = String(line.dropFirst(dateEvidencePrefix.count))
            } else if let item = itemFieldLine(line) {
                field = 5 + item.index
                value = item.value
                lowerConfidence = item.lowerConfidence
            } else if let degrees = straighteningDegrees(line) {
                field = 11; value = ""; turn = degrees
            } else { break }
            // Repeated or late Kind is consumed, diagnosed and never trusted. Other out-of-order
            // fields start the body; this preserves an archival Classification: security marking.
            if field == 1 {
                kinds.append(value)
                if field < lastField { header.diagnostics.append(.outOfOrderKind) }
            } else if field <= lastField { break }
            switch field {
            case 0: header.classification = value.isEmpty ? nil : value
            case 2: header.documentDate = value
            case 3: header.sentWith = value
            case 4: header.dateEvidence = value
            case 5: header.itemFields.documentKind = value
            case 6: header.itemFields.title = value
            case 7: header.itemFields.byline = value
            case 8: header.itemFields.publication = value
            case 9: header.itemFields.publicationDate = value
            case 10: header.itemFields.recipientPlace = value
            case 11: header.straightenedDegrees = turn
            default: break
            }
            if lowerConfidence {
                header.itemFields.lowerConfidence.insert(CheckableField.itemFields[field - 5])
            }
            lastField = max(lastField, field)
            index += 1
        }
        if kinds.isEmpty { header.diagnostics.append(.missingKind) }
        else if kinds.count > 1 { header.diagnostics.append(.repeatedKind) }
        else if let kind = OCRPageKind(rawValue: kinds[0]) { header.kind = kind }
        else { header.diagnostics.append(.invalidKind) }
        if header.diagnostics.contains(.outOfOrderKind) { header.kind = nil }
        return ParsedPDFTextPage(header: header, body: lines.dropFirst(index).joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines), headerLineCount: index,
            headerText: lines.prefix(index).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private struct ProvenanceCandidate {
        let start: Int
        let end: Int
        let raw: String
        let complete: Bool
    }

    private static func provenanceCandidate(_ lines: [String], at start: Int) -> ProvenanceCandidate? {
        guard start < lines.count else { return nil }
        let line = lines[start].trimmingCharacters(in: .whitespaces)
        guard line.contains(" · ") || line.hasSuffix(" ·") else { return nil }
        var raw = line
        var end = start + 1
        // Existing one-line provenance wrap, commonly just the date on a second line. Do not eat
        // body text to repair malformed provenance: join only if the continuation completes a date.
        if !endsWithYear(raw), end < lines.count {
            let next = lines[end].trimmingCharacters(in: .whitespaces)
            if !next.isEmpty, !isField(next), endsWithYear(next) {
                let joined = raw + " " + next
                if parseProvenance(joined) != nil {
                    raw = joined; end += 1
                }
            }
        }
        let count = raw.components(separatedBy: " · ").count
        return ProvenanceCandidate(start: start, end: end, raw: raw, complete: count >= 3 && endsWithYear(raw))
    }

    /// A filename PDFKit reads back as three or more lines (a long name wrapped, or split at
    /// underscores) pushes provenance past the fixed slots. Only when those slots hold no candidate:
    /// the filename lines must be nonempty, not fields, no longer together than one file name
    /// (255 bytes), contain no provenance separator, and end in an extension; the line after them
    /// must be well-formed provenance. Anything else leaves provenance missing, never a body search.
    static let maxFilenameBytes = 255

    private static func longFilenameCandidate(_ lines: [String]) -> ProvenanceCandidate? {
        var bytes = 0
        var start = 1
        while start < lines.count {
            let line = lines[start].trimmingCharacters(in: .whitespaces)
            if start >= 4, let candidate = provenanceCandidate(lines, at: start) {
                let previous = lines[start - 1].trimmingCharacters(in: .whitespaces)
                guard looksLikeFilename(previous), parseProvenance(candidate.raw) != nil else { return nil }
                return candidate
            }
            bytes += line.utf8.count
            guard !line.isEmpty, start == 1 || !isField(line), !line.contains(" · "), !line.hasSuffix(" ·"),
                  bytes <= maxFilenameBytes else { return nil }
            start += 1
        }
        return nil
    }

    private static func looksLikeFilename(_ line: String) -> Bool {
        // An explicit extension disambiguates a filename containing several middle dots from a
        // malformed three-position provenance line. Extensionless provenance lookalikes are ambiguous.
        line.range(of: #"\.[A-Za-z0-9]{1,8}$"#, options: .regularExpression) != nil
    }

    private static func isField(_ line: String) -> Bool {
        ["Classification:", "Kind:", documentDatePrefix, sentWithPrefix, dateEvidencePrefix]
            .contains { line.hasPrefix($0) } || itemFieldLine(line) != nil || straighteningDegrees(line) != nil
    }

    private static func endsWithYear(_ text: String) -> Bool {
        text.range(of: #"[0-9]{4}$"#, options: .regularExpression) != nil
    }

    private static let provenanceMonths: [String: Int] = [
        "January": 1, "February": 2, "March": 3, "April": 4,
        "May": 5, "June": 6, "July": 7, "August": 8,
        "September": 9, "October": 10, "November": 11, "December": 12
    ]

    /// Pure ASCII `d MMMM yyyy` check validated through `GregorianDay` (zero `DateFormatter` allocation per page,
    /// W49.core-header-date-perf).
    static func isValidProvenanceDate(_ raw: String) -> Bool {
        let fields = raw.split(separator: " ", omittingEmptySubsequences: false)
        guard fields.count == 3 else { return false }
        let dayStr = fields[0], monthStr = fields[1], yearStr = fields[2]
        guard (1...2).contains(dayStr.count), dayStr.first != "0",
              dayStr.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
              let day = Int(dayStr) else { return false }
        guard let month = provenanceMonths[String(monthStr)] else { return false }
        guard yearStr.count == 4, yearStr.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
              let year = Int(yearStr), year >= 1 else { return false }
        return GregorianDay.isValidDay(year: year, month: month, day: day)
    }

    private static func parseProvenance(_ raw: String) -> PDFReaderProvenance? {
        let parts = raw.components(separatedBy: " · ").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 3, !parts[0].isEmpty, !parts[1].isEmpty,
              parts.allSatisfy({ !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) }),
              isValidProvenanceDate(parts[2]) else { return nil }
        return PDFReaderProvenance(provider: parts[0], model: parts[1], processingDate: parts[2])
    }
}
