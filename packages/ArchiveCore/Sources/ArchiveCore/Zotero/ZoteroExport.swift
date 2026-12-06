import Foundation
import PDFKit

// MARK: - The export to Zotero (W47.ct-zotero; `SPEC/containers.md` §Zotero)
//
/// Names and places the catalogue or a user has assigned to a document.
public struct ZoteroPeople: Equatable, Sendable {
    public var authors: [String] = []
    public var recipients: [String] = []
    public var authorPlaces: [String] = []

    public init() {}
}

/// What the apps know about one document.
public struct ZoteroSource: Equatable, Sendable {
    public var fileName: String
    public var tags: DocumentTags?
    /// The catalogue’s item fields, or the page-2 header for an unadopted PDF.
    public var itemFields = PDFItemFields()
    public var people = ZoteroPeople()
    /// A user's item-field correction replaces the header value. An empty string clears the field.
    public var userItemFields: [CheckableField: String] = [:]
    /// The container as the apps show it (`ContainerDisplay.values`).
    public var container: [ContainerField: String] = [:]
    /// A durable `archivereader://` link back to the document, sent as `URL`.
    public var link: String?
    var catalogueFileID: UUID?
    var catalogueDocumentID: UUID?
    var keepsLegacyExportAddress = false
    /// Why the PDF's catalogue record gave no facts (W49.storage-notes-zotero): the item carries only the file, its
    /// container and link, and says so in `note`, rather than an earlier tag, header or correction.
    public var catalogueUnavailable: String?

    public init(fileName: String, tags: DocumentTags? = nil, itemFields: PDFItemFields = PDFItemFields(),
                people: ZoteroPeople = ZoteroPeople(), container: [ContainerField: String] = [:], link: String? = nil) {
        self.fileName = fileName
        self.tags = tags
        self.itemFields = itemFields
        self.people = people
        self.container = container
        self.link = link
    }

    /// Reads the unadopted PDF's tags, header fields, corrections and container through `lookup`.
    /// Call off the main thread.
    public static func gather(pdf: URL, lookup: ContainerLookup?, link: String? = nil) -> ZoteroSource {
        var source = ZoteroSource(fileName: pdf.lastPathComponent, link: link)
        if let lookup { source.container = lookup.shown(for: pdf).mapValues(\.text) }
        source.tags = TagReading.readTags(pdf)
        guard source.tags != nil else {
            source.catalogueUnavailable = "the archive file could not be read"
            return source
        }
        source.itemFields = headerItemFields(pdf: pdf)
        source.userItemFields = UserItemFields.values(besides: pdf)
        return source
    }

    /// The item fields of the first text page whose header has any.
    public static func headerItemFields(pdf: URL) -> PDFItemFields {
        guard let doc = PDFDocument(url: pdf) else { return PDFItemFields() }
        return PDFHeaderParser.textPageHeaders(doc).lazy.compactMap { $0?.itemFields }.first { !$0.isEmpty }
            ?? PDFItemFields()
    }
}

public enum ZoteroExport {
    /// How a document kind travels: the CSL type, the genre it states, and which of the gathered variables the
    /// Zotero type that CSL type imports as has a field for (Zotero 10.0.9's schema).
    struct TypeMap: Equatable {
        var csl: String
        var genre: String?
        /// Zotero's `recipient` creator type (Letter only).
        var recipient = false
        /// `publisher-place`: the place the document was written, on the types whose Place is not a publisher's.
        var authorPlace = false
        /// `container-title`.
        var publication = false
        /// The genre goes into `medium` rather than `genre` (Artwork).
        var genreAsMedium = false
        /// A kind the Zotero type cannot state is written into Extra.
        var kindInExtra = false
        /// The Zotero type has no field for the genre (Document): it goes into Extra as the CSL variable as well.
        var genreInExtra = false
        /// The Zotero type has no archive fields (Presentation): they go into Extra as the CSL variables as well.
        var archiveInExtra = false
    }

    /// The item-field kinds (SPEC tag-format §Item fields) by the closest type in Zotero 10.0.9's schema: letters,
    /// telegrams and memos as Letter (Letter Type Telegram or Memo), a report as Report, a speech as Presentation
    /// (Presentation Type Speech), the articles as their article types, a clipping or newsletter as a newspaper or
    /// magazine article, a photograph as Artwork. A press release, and anything with no kind, is the generic Document.
    static func typeMap(kind: String?) -> TypeMap {
        switch kind?.lowercased() {
        case "letter": return TypeMap(csl: "personal_communication", recipient: true)
        case "telegram": return TypeMap(csl: "personal_communication", genre: "Telegram", recipient: true)
        case "memo": return TypeMap(csl: "personal_communication", genre: "Memo", recipient: true)
        case "report": return TypeMap(csl: "report", authorPlace: true)
        case "speech": return TypeMap(csl: "speech", genre: "Speech", authorPlace: true, archiveInExtra: true)
        case "press release": return TypeMap(csl: "document", genre: "Press release", genreInExtra: true)
        case "newspaper article": return TypeMap(csl: "article-newspaper", publication: true)
        case "clipping": return TypeMap(csl: "article-newspaper", publication: true, kindInExtra: true)
        case "magazine article": return TypeMap(csl: "article-magazine", publication: true)
        case "newsletter": return TypeMap(csl: "article-magazine", publication: true, kindInExtra: true)
        case "journal article": return TypeMap(csl: "article-journal", publication: true)
        case "photograph": return TypeMap(csl: "graphic", genre: "Photograph", genreAsMedium: true)
        default: return TypeMap(csl: "document")
        }
    }

    /// The item-field kinds (SPEC tag-format §Item fields).
    public static let kinds: Set<String> = ["letter", "memo", "telegram", "newspaper article", "magazine article",
                                            "journal article", "newsletter", "clipping", "report", "speech",
                                            "press release", "photograph", "other"]

    /// Workflow tags that are not subjects of the document.
    static let notSubjects: Set<String> = [DocumentTags.poorOCRTag.lowercased(), "ocr failed"]

    /// The CSL-JSON item for `source`. `id` is the file name, unique within one export (`export` numbers repeats).
    public static func item(_ source: ZoteroSource, id: String? = nil) -> [String: Any] {
        let people = UserItemFields.applied(source.userItemFields, to: source.people)
        let fields = UserItemFields.applied(source.userItemFields, to: source.itemFields)
        let kind = fields.documentKind
        let map = typeMap(kind: kind)
        var item: [String: Any] = ["id": id ?? source.fileName, "type": map.csl]
        var extra: [String] = []

        // The container (`ContainerCSL`); Zotero has no field for the collection or the repository's place, nor
        // Presentation for any archive field, so those go into Extra as well, as the CSL variables Zotero reads there.
        let container = ContainerCSL(shown: source.container)
        for (key, value) in container.variables { item[key] = value }
        if map.archiveInExtra {
            for key in ["archive", "archive_location", "call-number"] {
                if let v = container.variables[key] { extra.append("\(key): \(v)") }
            }
        }
        if let v = container.variables["archive_collection"] { extra.append("archive_collection: \(v)") }
        if let v = container.variables["archive-place"] { extra.append("archive-place: \(v)") }
        extra += container.noteLines

        if let title = fields.title { item["title"] = title }
        if let genre = map.genre { item[map.genreAsMedium ? "medium" : "genre"] = genre }
        if map.genreInExtra, let genre = map.genre { extra.append("genre: \(genre)") }
        if map.kindInExtra, let kind { extra.append("Document kind: \(kind)") }
        // People: a byline names the author of a published piece; otherwise the sender the entity call read.
        let byline = fields.byline.map(splitList) ?? []
        let authors = byline.isEmpty ? people.authors : byline
        if !authors.isEmpty { item["author"] = authors.map { ["literal": $0] } }
        // A sender the byline does not name (a letter to the editor, say) is kept.
        let senders = byline.isEmpty ? [] : people.authors.filter { s in !byline.contains { $0.lowercased() == s.lowercased() } }
        if !senders.isEmpty { extra.append("Sender: \(senders.joined(separator: "; "))") }
        if !people.recipients.isEmpty {
            if map.recipient {
                item["recipient"] = people.recipients.map { ["literal": $0] }
            } else {
                extra.append("Recipient: \(people.recipients.joined(separator: "; "))")
            }
        }

        // Places: the place a document was written fills the Zotero type's Place where it has one (Report,
        // Presentation); a published piece's Place is its publisher's, so its author's place goes into Extra.
        if !people.authorPlaces.isEmpty {
            let places = people.authorPlaces.joined(separator: "; ")
            if map.authorPlace { item["publisher-place"] = places } else { extra.append("Author place: \(places)") }
        }
        let recipientPlaces = fields.recipientPlace.map(splitList) ?? []
        if !recipientPlaces.isEmpty { extra.append("Recipient place: \(recipientPlaces.joined(separator: "; "))") }

        if let publication = fields.publication {
            if map.publication { item["container-title"] = publication } else { extra.append("Publication: \(publication)") }
        }
        // The printed issue date is not the document's date (FLD-6): `issued` comes from the date tags only.
        if let printed = fields.publicationDate { extra.append("Publication date: \(printed)") }

        if let tags = source.tags {
            if let issued = issued(tags) { item["issued"] = issued }
            // A month or day `issued` cannot carry (no year, or a day with no month) is kept as written.
            if let month = tags.month, tags.historicalDate == nil, tags.year == nil { extra.append("Month: \(month.name)") }
            if let day = tags.day, tags.historicalDate == nil, tags.year == nil || tags.month == nil { extra.append("Day: \(day)") }
            if tags.dateUncertain, tags.ownSortDate != nil { extra.append("Date uncertain") }
            if let sent = tags.sentWith {
                let shown = sent.requiresWholeDateTag ? sent.display : sent.wireValue
                extra.append("Sent with: \(shown)\(tags.sentWithUncertain ? " (uncertain)" : "")")
            }
            // Zotero's CSL-JSON importer takes no tags: the subjects travel as `keyword` for other CSL tools and as
            // an Extra line Zotero keeps (Add to Zotero sends them as tags too, `ZoteroConnector`).
            let subjects = Self.subjects(tags)
            if !subjects.isEmpty {
                item["keyword"] = subjects.joined(separator: ", ")
                extra.append("Subjects: \(subjects.joined(separator: "; "))")
            }
        }

        if let link = source.link { item["URL"] = link }
        if let reason = source.catalogueUnavailable { extra.append("Catalogue record unavailable: \(reason)") }
        extra.append("File: \(source.fileName)")
        item["note"] = extra.joined(separator: "\n")
        if let identity = source.exportIdentity {
            let revision = ZoteroExportFields(connectorItem(csl: item, subjects: [])).revision
            let alias = source.legacyExportAlias.map { ["ArchiveSuite-Path-ID: \($0.file)"] } ?? []
            item["note"] = (identity.markerLines + ["ArchiveSuite-Rev: \(revision)"] + alias + extra).joined(separator: "\n")
        }
        return item
    }

    /// The tags' subjects, less the workflow tags.
    static func subjects(_ tags: DocumentTags) -> [String] {
        tags.subjects.filter { !notSubjects.contains($0.lowercased()) }
    }

    /// A header list is joined with `; `.
    static func splitList(_ s: String) -> [String] {
        s.components(separatedBy: "; ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The tags' date as CSL `issued`: date-parts to the precision the tags give, a decade as its literal ("1970s"),
    /// `circa` when the date is uncertain. Nil when undated.
    static func issued(_ tags: DocumentTags) -> [String: Any]? {
        var date: [String: Any]
        if let dateValue = tags.historicalDate {
            date = ["literal": dateValue.display]
        } else if let year = tags.year {
            var parts = [year]
            if let month = tags.month?.number {
                parts.append(month)
                if let day = tags.day { parts.append(day) }
            }
            date = ["date-parts": [parts]]
        } else if let token = tags.decadeToken {
            date = ["literal": token]
        } else {
            return nil
        }
        if tags.dateIsSpeculative { date["circa"] = true }
        return date
    }

    /// Folder exports can encounter the same source through multiple notes or pages.
    public static func uniqueSources(_ sources: [ZoteroSource]) -> [ZoteroSource] {
        var seen: Set<ZoteroExportIdentity> = []
        return sources.filter { source in
            guard let identity = source.exportIdentity else { return true }
            return seen.insert(identity).inserted
        }
    }

    /// The CSL-JSON array for `sources`, one item each in order. A repeated file name gets ` (2)`, ` (3)` on its id.
    public static func export(_ sources: [ZoteroSource]) -> Data {
        var seen: [String: Int] = [:]
        let items = sources.map { source -> [String: Any] in
            let n = seen[source.fileName, default: 0] + 1
            seen[source.fileName] = n
            return item(source, id: n == 1 ? source.fileName : "\(source.fileName) (\(n))")
        }
        return (try? JSONSerialization.data(withJSONObject: items,
                                            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]))
            ?? Data("[]".utf8)
    }
}
