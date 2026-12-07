import XCTest
@testable import ArchiveCore

/// W40.d11 — the shared contract on real Processor output: the parsers the Reader and Notes read through
/// (`CatalogueSourceFacts.resolve`, `TagReading.readTags`, `PDFHeaderParser.extract`) must give back what the Processor wrote.
///
/// "What it wrote" is stated without these parsers: `ops/verify/cross_app_contract.py expect` decodes each PDF's
/// catalogue JSON or legacy tag xattr, and reads page 2 with pypdf. This test reads the
/// same files through ArchiveCore and compares. Real Processor output is corpus-derived, so it is never committed:
/// the test runs only when `ARCHIVE_CONTRACT_DIR` names a folder holding the PDFs and `ARCHIVE_CONTRACT_EXPECTED`
/// the JSON (`ops/verify/cross-app-contract.sh` sets both), and is skipped otherwise.
final class ProcessorOutputContractTests: XCTestCase {

    private struct Expected: Decodable {
        let count: Int
        let catalogue: Bool?
        let errors: [String]
        let files: [String: File]
        struct File: Decodable {
            let tags: [String]
            let colours: [Int]
            let facets: Facets
            let classification: String?
            let header: [String: String?]
            let pages: Int
        }
        struct Facets: Decodable {
            let year: Int?, month: Int?, day: Int?, decade: Int?, quality: Int?
            let dateUncertain: Bool, sentWithUncertain: Bool
            let readState: String?, itemType: String?, sentWith: String?
            let subjects: [String]
        }
    }

    /// PDFKit reads a U+00A0 back as an ordinary space (W40.fix-processor-evidence-rewrite-name, measured), and
    /// pypdf keeps it, so a name read through the two is compared with that one difference set aside.
    private func spaced(_ s: String?) -> String? { s?.replacingOccurrences(of: "\u{00A0}", with: " ") }

    func testProcessorOutputReadsAsWritten() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["ARCHIVE_CONTRACT_DIR"], let json = env["ARCHIVE_CONTRACT_EXPECTED"] else {
            throw XCTSkip("set ARCHIVE_CONTRACT_DIR and ARCHIVE_CONTRACT_EXPECTED (ops/verify/cross-app-contract.sh)")
        }
        let expected = try JSONDecoder().decode(Expected.self, from: Data(contentsOf: URL(fileURLWithPath: json)))
        XCTAssertEqual(expected.errors, [], "the expectation itself reported errors")
        XCTAssertGreaterThan(expected.files.count, 0)
        let folder = URL(fileURLWithPath: dir, isDirectory: true)
        let names = expected.files.keys.sorted()
        let catalogue = expected.catalogue == true
        let resolutions: [CatalogueSourceFacts.Resolution?] = catalogue ? CatalogueSourceFacts.resolve(
            names.map { .init(relativePath: $0, page: 1) },
            grantedRoot: folder, inventoryForForeignOwners: true
        ).map(Optional.some) : names.map { _ in nil }
        var checked = 0, classified = 0, dated = 0
        for (name, resolution) in zip(names, resolutions) {
            let want = try XCTUnwrap(expected.files[name])
            let url = folder.appendingPathComponent(name)
            let f = want.facets
            let source: ZoteroSource
            if catalogue {
                guard case .catalogue(let selections)? = resolution else {
                    XCTFail("\(name): expected resolved catalogue facts")
                    continue
                }
                let facts = try XCTUnwrap(selections.first)
                let file = try facts.file.get().pair.record.fileFields
                let document = try XCTUnwrap(facts.document.get().document.fields)
                let date = value(document.documentDate)
                XCTAssertEqual(date?.date.year, f.year, "\(name): year")
                XCTAssertEqual(date?.date.month, f.month, "\(name): month")
                XCTAssertEqual(date?.date.day, f.day, "\(name): day")
                XCTAssertEqual(date?.uncertain ?? false, f.dateUncertain, "\(name): Date Uncertain")
                XCTAssertEqual(value(file.quality), f.quality, "\(name): quality")
                XCTAssertEqual(value(file.readState), f.readState?.lowercased(), "\(name): read state")
                XCTAssertEqual(value(document.itemType)?.lowercased(), f.itemType?.lowercased(), "\(name): item type")
                XCTAssertEqual(value(document.subjects) ?? [], f.subjects, "\(name): subjects")
                source = ZoteroSource(fileName: name, facts: facts)
                XCTAssertNil(source.catalogueUnavailable, "\(name): Zotero should receive catalogue facts")
            } else {
                try checkLegacyTags(at: url, expected: want)
                source = ZoteroSource.gather(pdf: url, lookup: nil)
            }

            // Page 2's header, through the parser the Reader's index and viewer use.
            let content = try XCTUnwrap(PDFHeaderParser.extract(url), "\(name): the PDF should open")
            XCTAssertEqual(content.pageCount, want.pages, "\(name): pages")
            XCTAssertEqual(content.classification, want.classification, "\(name): classification")
            let header = try XCTUnwrap(content.textPages.first?.header, "\(name): page 2 should have a header")
            let h = want.header
            XCTAssertEqual(spaced(header.originalFilename), spaced(h["originalFilename"] ?? nil), "\(name): source name")
            XCTAssertEqual(header.rawProvenance, h["provenance"] ?? nil, "\(name): provenance line")
            XCTAssertNotNil(header.provenance, "\(name): the provenance line should be well formed")
            // A page with no Kind line reads as unknown with that diagnosis (SPEC, "Kind"); nothing else is diagnosed.
            XCTAssertEqual(header.diagnostics, (h["Kind"] ?? nil) == nil ? [.missingKind] : [],
                           "\(name): header diagnostics")
            XCTAssertEqual(header.kind?.rawValue, h["Kind"] ?? nil, "\(name): Kind")
            XCTAssertEqual(header.documentDate, h["Document date"] ?? nil, "\(name): Document date")
            XCTAssertEqual(header.sentWith, h["Sent with"] ?? nil, "\(name): Sent with")
            XCTAssertEqual(header.dateEvidence, h["Date evidence"] ?? nil, "\(name): Date evidence")
            let fields = header.itemFields
            XCTAssertEqual(fields.documentKind, h["Document kind"] ?? nil, "\(name): Document kind")
            XCTAssertEqual(fields.title, h["Title"] ?? nil, "\(name): Title")
            XCTAssertEqual(fields.byline, h["Byline"] ?? nil, "\(name): Byline")
            XCTAssertEqual(fields.publication, h["Publication"] ?? nil, "\(name): Publication")
            XCTAssertEqual(fields.publicationDate, h["Publication date"] ?? nil, "\(name): Publication date")
            XCTAssertEqual(fields.recipientPlace, h["Recipient place"] ?? nil, "\(name): Recipient place")

            let csl = try JSONSerialization.jsonObject(with: ZoteroExport.export([source]))
            let item = try XCTUnwrap((csl as? [[String: Any]])?.first, "\(name): one CSL item")
            if let year = f.year {
                let parts = ((item["issued"] as? [String: Any])?["date-parts"] as? [[Int]])?.first
                XCTAssertEqual(parts, [year] + (f.month.map { [$0] + (f.day.map { [$0] } ?? []) } ?? []),
                               "\(name): the exported date")
            } else if f.decade == nil {
                XCTAssertNil(item["issued"], "\(name): no date exported for an undated file")
            }
            checked += 1
            if want.classification != nil { classified += 1 }
            if f.year != nil || f.decade != nil { dated += 1 }
        }
        XCTAssertEqual(checked, expected.count)
        print("[d11] ArchiveCore read \(checked) Processor PDFs as written: \(classified) with a classification, "
              + "\(dated) dated")
    }

    private func value<T: Decodable & Sendable>(_ field: CatalogueRecord.Field<T>?) -> T? {
        guard case .value(let value)? = field?.current else { return nil }
        return value
    }

    private func checkLegacyTags(at url: URL, expected want: Expected.File) throws {
        let name = url.lastPathComponent
        let tags = try XCTUnwrap(TagReading.readTags(url), "\(name): the tags should be readable")
        XCTAssertEqual(tags.raw, want.tags, "\(name): raw tags")
        XCTAssertEqual(tags.labelNumber ?? 0, want.colours.last ?? 0, "\(name): colour label")
        let f = want.facets
        XCTAssertEqual(tags.year, f.year, "\(name): year")
        XCTAssertEqual(tags.month?.number, f.month, "\(name): month")
        XCTAssertEqual(tags.day, f.day, "\(name): day")
        XCTAssertEqual(tags.decade, f.decade, "\(name): decade")
        XCTAssertEqual(tags.dateUncertain, f.dateUncertain, "\(name): Date Uncertain")
        XCTAssertEqual(tags.quality, f.quality, "\(name): quality")
        XCTAssertEqual(tags.readState?.rawValue, f.readState, "\(name): read state")
        XCTAssertEqual(tags.itemType?.rawValue, f.itemType, "\(name): item type")
        XCTAssertEqual(tags.itemTypeToken, f.itemType, "\(name): raw item type token")
        XCTAssertEqual(tags.sentWith?.wireValue, f.sentWith, "\(name): sent with")
        XCTAssertEqual(tags.sentWithUncertain, f.sentWithUncertain, "\(name): Sent With Date Uncertain")
        XCTAssertEqual(tags.subjects, f.subjects, "\(name): subjects")
        XCTAssertTrue(tags.dateAmbiguities.isEmpty, "\(name): no date facet is written twice")
    }
}
