import ArchiveCore
import CryptoKit
import Foundation

enum ResearchExportFormat: String, CaseIterable, Sendable {
    case csv, tsv, markdown = "md", ris, bibTeX = "bib"

    static let findingAidFormats: [Self] = [.csv, .tsv, .markdown]
    static let referenceFormats: [Self] = [.ris, .bibTeX]

    var label: String {
        switch self {
        case .csv: "CSV"
        case .tsv: "TSV"
        case .markdown: "Markdown"
        case .ris: "RIS"
        case .bibTeX: "BibTeX"
        }
    }

    var isFindingAid: Bool { Self.findingAidFormats.contains(self) }
}

/// A snapshot of the document's archival fields and the file-level facts Reader shows.
struct ResearchExportRow: Sendable {
    let source: ZoteroSource
    var pageCount: Int? = nil
    var readState: ReadState? = nil
    var quality: Int? = nil
    var occurrencePath: String? = nil

    var fields: PDFItemFields { UserItemFields.applied(source.userItemFields, to: source.itemFields) }
    var people: ZoteroPeople { UserItemFields.applied(source.userItemFields, to: source.people) }
    var subjects: [String] { source.tags?.subjects ?? [] }
    var referenceKeywords: [String] {
        subjects.filter { !["ocr failed", DocumentTags.poorOCRTag.lowercased()].contains($0.lowercased()) }
    }

    var authors: [String] {
        guard let byline = fields.byline, !byline.isEmpty else { return people.authors }
        return byline.components(separatedBy: "; ")
    }

    var date: String? {
        guard let tags = source.tags else { return nil }
        if let date = tags.historicalDate { return date.display }
        if let year = tags.year {
            var value = String(format: "%04d", year)
            if let month = tags.month {
                value += String(format: "-%02d", month.number)
                if let day = tags.day { value += String(format: "-%02d", day) }
            }
            return value
        }
        return tags.decadeToken
    }

    /// Reference managers get a CE year when one is known. The full archival date travels in the notes.
    var referenceYear: Int? {
        guard let tags = source.tags else { return nil }
        if let date = tags.ownDate {
            return date.year > 0 && date.precision != .interval && date.precision != .decade ? date.year : nil
        }
        return tags.year
    }

    var referenceDate: String? {
        guard let referenceYear else { return nil }
        if referenceYear < 100 { return source.tags?.ownDate?.wireValue }
        return date
    }

    var findingAidDate: String {
        guard let tags = source.tags else { return "" }
        let parts = [tags.month?.name, tags.day.map(String.init)].compactMap { $0 }
        var value = date ?? parts.joined(separator: " ")
        if tags.year != nil, tags.month == nil, let day = tags.day {
            value += " (day \(day), month unknown)"
        }
        return Self.withUncertainty(value, uncertain: tags.dateUncertain)
    }

    var sentWith: String {
        guard let tags = source.tags, let date = tags.sentWith else { return "" }
        let text = date.requiresWholeDateTag ? date.display : date.wireValue
        return Self.withUncertainty(text, uncertain: tags.sentWithUncertain)
    }

    private static func withUncertainty(_ value: String, uncertain: Bool) -> String {
        value.isEmpty || !uncertain ? value : "\(value) (uncertain)"
    }

    var findingAidValues: [String] {
        let location = ResearchExport.locationFields(source.container)
        return [findingAidDate, sentWith] + location + [
            fields.title ?? "", people.authors.joined(separator: "; "), people.recipients.joined(separator: "; "),
            subjects.joined(separator: "; "), pageCount.map(String.init) ?? "", readState?.rawValue ?? "",
            quality.map { "Q\($0)" } ?? "", source.fileName, source.link ?? "",
        ]
    }

    /// Metadata that reference managers cannot represent consistently as first-class fields.
    var referenceNotes: [String] {
        let kind = fields.documentKind
        let location = ResearchExport.locationFields(source.container)
        let container = source.container
        let values: [(String, String?)] = [
            ("Document kind", kind), ("Repository", location[0]), ("Repository place", container[.place]),
            ("Collection", location[1]), ("Collection subtitle", container[.collectionSubtitle]),
            ("Collection number", container[.collectionNumber]),
            ("Accession", container[.accession]), ("Series", container[.seriesTitle] ?? container[.series]),
            ("Box", location[2]), ("Box title", container[.boxTitle]),
            ("Folder", location[3]), ("Folder title", container[.folderTitle]),
            ("Sender", authors == people.authors ? nil : people.authors.joined(separator: "; ")),
            ("Recipient", people.recipients.joined(separator: "; ")),
            ("Sending place", people.authorPlaces.joined(separator: "; ")), ("Recipient place", fields.recipientPlace),
            ("Publication", fields.publication), ("Publication date", fields.publicationDate),
            ("Document date", findingAidDate), ("Sent with", sentWith),
            ("Catalogue record unavailable", source.catalogueUnavailable), ("Filename", source.fileName),
        ]
        return values.compactMap { label, value in
            guard let value, !value.isEmpty else { return nil }
            return "\(label): \(value)"
        }
    }
}

enum ResearchExport {
    static let headers = [
        "Date", "Sent With", "Repository", "Collection", "Box", "Folder", "Title", "Sender", "Recipient",
        "Subjects", "Page Count", "Read State", "Quality", "Filename", "Archive Link",
    ]

    static func locationFields(_ fields: [ContainerField: String]) -> [String] {
        [fields[.repository] ?? "", fields[.collectionTitle] ?? fields[.collectionNumber] ?? "",
         fields[.container] ?? fields[.boxTitle] ?? "", fields[.folder] ?? fields[.folderTitle] ?? ""]
    }

    static func archivalLocation(_ fields: [ContainerField: String]) -> String {
        var parts = locationFields(fields).map(oneLine)
        if !parts[2].isEmpty, parts[2].first?.isNumber == true { parts[2] = "Box \(parts[2])" }
        if !parts[3].isEmpty, parts[3].first?.isNumber == true { parts[3] = "Folder \(parts[3])" }
        return parts.filter { !$0.isEmpty }.joined(separator: " / ")
    }

    static func render(_ rows: [ResearchExportRow], as format: ResearchExportFormat) -> Data {
        let text: String
        switch format {
        case .csv, .tsv:
            let separator = format == .csv ? "," : "\t"
            text = ([headers] + rows.map(\.findingAidValues)).map { row in
                row.map { delimitedCell($0, separator: separator) }.joined(separator: separator)
            }.joined(separator: "\r\n") + "\r\n"
        case .markdown:
            let rule = Array(repeating: "---", count: headers.count)
            let values = rows.map { row in
                var cells = row.findingAidValues.map(markdownCell)
                if let link = row.source.link { cells[cells.count - 1] = "<\(link)>" }
                return cells
            }
            text = ([headers, rule] + values).map { "| " + $0.joined(separator: " | ") + " |" }
                .joined(separator: "\n") + "\n"
        case .ris:
            text = rows.map(ris).joined(separator: "\r\n")
        case .bibTeX:
            var keyCounts: [String: Int] = [:]
            text = rows.map { row in
                let identity = row.source.link ?? row.occurrencePath ?? row.source.fileName
                let digest = SHA256.hash(data: Data(identity.utf8)).prefix(10)
                    .map { String(format: "%02x", $0) }.joined()
                let key = "archive-" + digest
                keyCounts[key, default: 0] += 1
                let count = keyCounts[key, default: 1]
                return bibTeX(row, key: count == 1 ? key : "\(key)-\(count)")
            }.joined(separator: "\n")
        }
        return Data(text.utf8)
    }

    private static func delimitedCell(_ text: String, separator: String) -> String {
        // Spreadsheet apps may interpret imported cells as formulas even when CSV-quoted.
        var value = text
        if let initial = text.first(where: { !$0.isWhitespace }), "=+-@".contains(initial) {
            value = "'" + text
        }
        guard value.contains(separator) || value.contains("\"") || value.contains(where: \.isNewline)
        else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func markdownCell(_ value: String) -> String {
        value.reduce(into: "") { result, character in
            if character.isNewline { result += "<br>" }
            else if character == "\t" { result += "&#9;" }
            else if let ascii = character.asciiValue, "&<>\\|`*_~[]".contains(character) { result += "&#\(ascii);" }
            else { result.append(character) }
        }
    }

    private static func oneLine(_ value: String) -> String {
        value.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func ris(_ row: ResearchExportRow) -> String {
        let type: String
        switch row.fields.documentKind?.lowercased() {
        case "letter", "telegram", "memo": type = "PCOMM"
        case "journal article": type = "JOUR"
        case "newspaper article", "clipping": type = "NEWS"
        case "magazine article", "newsletter": type = "MGZN"
        case "report": type = "RPRT"
        case "speech": type = "UNPB"
        default: type = "GEN"
        }
        var fields: [(String, String?)] = [("TY", type), ("TI", row.fields.title ?? row.source.fileName)]
        fields += row.authors.map { ("AU", $0) }
        fields += [
            ("PY", row.referenceYear.map(String.init)),
            ("DA", row.referenceDate?.replacingOccurrences(of: "-", with: "/")),
            ("T2", row.fields.publication), ("CN", archivalLocation(row.source.container)),
            ("UR", row.source.link),
        ]
        fields += row.referenceKeywords.map { ("KW", $0) }
        fields += row.referenceNotes.map { ("N1", $0) }
        return fields.compactMap { tag, value in
            value.map(oneLine).flatMap { $0.isEmpty ? nil : "\(tag)  - \($0)\r\n" }
        }.joined() + "ER  - \r\n"
    }

    private static func bibTeX(_ row: ResearchExportRow, key: String) -> String {
        let kind = row.fields.documentKind?.lowercased()
        let type: String
        switch kind {
        case "journal article", "newspaper article", "magazine article", "newsletter", "clipping": type = "article"
        case "letter", "memo", "telegram", "speech": type = "unpublished"
        default: type = "misc"
        }
        // Bracing each literal name preserves the archive's spelling and prevents “and” in a
        // corporate name from becoming another author. URL fields use BibLaTeX's verbatim syntax.
        let authors = row.authors.map { "{\(tex($0))}" }.joined(separator: " and ")
        let fields: [(String, String?)] = [
            ("title", row.fields.title ?? row.source.fileName), ("author", authors),
            ("year", row.referenceYear.map(String.init)), ("date", row.referenceDate),
            ("journal", row.fields.publication), ("organization", row.source.container[.repository]),
            ("keywords", row.referenceKeywords.joined(separator: ", ")), ("url", row.source.link),
            ("note", row.referenceNotes.joined(separator: "; ")),
        ]
        let body = fields.compactMap { field, value -> String? in
            guard let value, !value.isEmpty else { return nil }
            let encoded = field == "author" || field == "url" ? value : tex(value)
            return "  \(field) = {\(encoded)}"
        }.joined(separator: ",\n")
        return "@\(type){\(key),\n\(body)\n}\n"
    }

    private static func tex(_ text: String) -> String {
        oneLine(text).reduce(into: "") { result, character in
            switch character {
            case "\\": result += "\\textbackslash{}"
            case "~": result += "\\textasciitilde{}"
            case "^": result += "\\textasciicircum{}"
            case "{", "}", "$", "&", "#", "%", "_": result += "\\\(character)"
            default: result.append(character)
            }
        }
    }
}
