import ArchiveCore
import CryptoKit
import PDFKit
import XCTest
@testable import ArchiveReader

final class SegmentPDFExportTests: XCTestCase {
    func testLegacyExportPreservesHistoricalRangesAndDecadesWithOrphanFacets() throws {
        for (tokens, expected) in [(["Date -43..14"], "-43..14"),
                                   (["1950s", "3 March", "Day 12"], "1950s")] {
            let tags = DocumentTags.parse(raw: tokens, labelNumber: nil)
            let fields = SegmentPDFExport.legacyDocumentFields(tags, itemFields: .init(), corrections: [:])
            let field = try XCTUnwrap(fields["documentDate"] as? [String: Any])
            let date = try XCTUnwrap(field["value"] as? [String: Any])
            XCTAssertEqual(date["date"] as? String, expected)
        }
    }

    func testManualReviewIncludesUntaggedPDFAndRebindsReorderedLinkAfterRestart() throws {
        try withScratch { root, destination in
            let linked = try source("01.pdf", bytes: continuationWithInternalLink(), in: root)
            let sheet = try source("02.pdf", bytes: TestPDFBuilder.textPDFData(pages: ["A loose scan"]), in: root)
            let original = try Data(contentsOf: linked.url)
            let inventory = try ReaderManualReviewIntake.inventory(folder: root, root: root)
            XCTAssertEqual(inventory.used, [linked.name, sheet.name])
            let intake = try ReaderManualReviewIntake.make(root: root, inventory: inventory, reader: nil)
            XCTAssertEqual(intake.state.pages.map(\.physicalIndices), [[0, 1], [0]])

            let input = try XCTUnwrap(intake.sources.first)
            let text = ManualReviewDraft.Page(sourceID: input.id, physicalIndices: [1])
            let image = ManualReviewDraft.Page(sourceID: input.id, physicalIndices: [0])
            var review = ManualReviewDraft(kind: .pdfs, root: root, sources: [input], pages: [text, image])
            try review.apply(.start(text.id))
            try review.apply(.continueDocument(image.id))
            try review.apply(.endDocument)
            review.editCard {
                $0.dateText[.date] = "12 March 1958"
                $0.pendingSubject = "Housing"
            }
            try review.apply(.saveCard)
            let document = try XCTUnwrap(review.state.orderedDocuments.first)
            let prepared = try SegmentPDFExport.prepare(draft: review, selectedDocuments: [document.id], root: root,
                                                        protectedFolders: [root])
            XCTAssertEqual(prepared.ranges.map(\.source), [1..<2, 0..<1])
            let proof = try SegmentExportDestination.freeze(prepared, parent: destination, name: "Manual review")
            let resumed = try JSONDecoder().decode(SegmentExportDestination.PublicationProof.self,
                                                   from: JSONEncoder().encode(proof))
            XCTAssertNil(try SegmentExportDestination.reconcile(resumed, parent: destination))
            let url = try SegmentExportDestination.publishReviewed(prepared, proof: resumed, parent: destination)
            XCTAssertEqual(try SegmentExportDestination.reconcile(resumed, parent: destination), url)
            let pdf = try XCTUnwrap(PDFDocument(url: url))
            let link = try XCTUnwrap(pdf.page(at: 1)?.annotations.first { $0.type == "Link" })
            XCTAssertEqual(pdf.index(for: try XCTUnwrap((link.action as? PDFActionGoTo)?.destination.page)), 0)
            XCTAssertEqual(try Data(contentsOf: linked.url), original)
            let record = try reader(url).facts(at: "Manual review.pdf").file.get().pair.record
            guard case .value(let date) = record.documents.first?.fields?.documentDate?.current,
                  case .value(let subjects) = record.documents.first?.fields?.subjects?.current else {
                return XCTFail("Reviewed metadata is missing from the exported catalogue.")
            }
            XCTAssertEqual(date.date.wireValue, "1958-03-12")
            XCTAssertEqual(subjects, ["Housing"])

            let staleProof = try SegmentExportDestination.freeze(prepared, parent: destination, name: "Stale review")
            try original.write(to: linked.url, options: .atomic)
            XCTAssertThrowsError(try SegmentExportDestination.publishReviewed(prepared, proof: staleProof, parent: destination))
            XCTAssertNil(try SegmentExportDestination.reconcile(staleProof, parent: destination))
        }
    }

    func testManualIntakeLeavesPagesWithoutAPairProofSeparate() throws {
        try withScratch { root, _ in
            let recognized = "Extracted text.\nAnthropic · Claude · 2026-07-10\nClassification: Document Start\n\nOCR."
            let pdf = TestPDFBuilder.textPDFData(pages: ["First image", recognized, "Loose page", "Another loose page"])
            let item = try source("Mixed.pdf", bytes: pdf, in: root)
            let review = try ReaderManualReviewIntake.make(root: root,
                inventory: .init(used: [item.name], skipped: []), reader: nil)
            XCTAssertEqual(review.state.pages.map(\.physicalIndices), [[0, 1], [2], [3]])
        }
    }

    func testLegacySegmentsKeepOCRPageOrderAnnotationsAndSources() throws {
        try withScratch { root, destination in
            let start = "Extracted text.\nAnthropic · Claude · 2026-07-10\nClassification: Document Start\n\nThe first transcription."
            let firstPDF = TestPDFBuilder.textPDF(pages: ["First scan", start])
            let page = try XCTUnwrap(firstPDF.page(at: 0))
            page.rotation = 90
            let note = PDFAnnotation(bounds: CGRect(x: 25, y: 40, width: 60, height: 40), forType: .text, withProperties: nil)
            note.contents = "Scratch annotation"
            page.addAnnotation(note)
            let first = try source("Segment 2.pdf", bytes: XCTUnwrap(firstPDF.dataRepresentation()), in: root)
            let second = try source("Segment 10.pdf", bytes: continuationWithInternalLink(), in: root)
            let searchableHeader = "Extracted text.\nAnthropic · Claude · 2026-07-10\nTitle: An old title\nPublication: Old publication"
            let third = try source("Segment 11.pdf", bytes: TestPDFBuilder.textPDFData(pages: ["Selectable OCR"],
                                                                                     carried: [searchableHeader]), in: root)
            let companions = root.appendingPathComponent(".archivesuite", isDirectory: true)
            try FileManager.default.createDirectory(at: companions, withIntermediateDirectories: false)
            let corrections = UserItemFields(files: [third.name: [.title: "Corrected title", .publication: "", .sender: "A; B"]])
            try JSONEncoder().encode(corrections).write(to: companions.appendingPathComponent(UserItemFields.fileName))
            let rows = [third, second, first]
            let originals = try rows.map { try Data(contentsOf: $0.url) }
            let classifications = try [first, second].map { row in
                PDFHeaderParser.textPageHeaders(try XCTUnwrap(PDFDocument(url: row.url)))
                    .compactMap { $0?.classification }.first
            }
            XCTAssertEqual(classifications, ["Document Start", "Continuation"])
            let draft = try SegmentPDFExport.prepare(rows, within: rows, root: root, adopted: false, protectedFolders: [root])
            XCTAssertEqual(draft.pageCount, 5)
            XCTAssertEqual(draft.documentCount, 2)
            XCTAssertEqual(draft.ranges.map(\.documentNumber), [1, 1, 2])
            XCTAssertEqual(draft.ranges.last?.document, "Corrected title")
            XCTAssertEqual(draft.ranges.map(\.sourcePath), ["Segment 2.pdf", "Segment 10.pdf", "Segment 11.pdf"])
            XCTAssertEqual(draft.ranges.map(\.output), [0..<2, 2..<4, 4..<5])
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [])
            let output = try SegmentExportDestination.publish(draft, parent: destination, name: "Combined")
            let pdf = try XCTUnwrap(PDFDocument(url: output))
            XCTAssertEqual(pdf.pageCount, 5)
            XCTAssertEqual(PDFPageRole.roles(of: pdf), [.image, .text, .image, .text, .searchable])
            XCTAssertTrue(pdf.page(at: 1)?.string?.contains("first transcription") == true)
            XCTAssertTrue(pdf.page(at: 3)?.string?.contains("second transcription") == true)
            XCTAssertTrue(pdf.page(at: 4)?.string?.contains("Selectable OCR") == true)
            XCTAssertEqual(pdf.page(at: 0)?.rotation, 90)
            XCTAssertEqual(pdf.page(at: 0)?.annotations.compactMap(\.contents), ["Scratch annotation"])
            let rebuiltLink = try XCTUnwrap(pdf.page(at: 2)?.annotations.first { $0.type == "Link" })
            let rebuiltTarget = try XCTUnwrap((rebuiltLink.action as? PDFActionGoTo)?.destination.page)
            XCTAssertEqual(pdf.index(for: rebuiltTarget), 3)
            XCTAssertEqual(pdf.documentRef.flatMap(PDFHeaderCarrier.pages(of:))?[4], searchableHeader)
            let snapshot = try reader(output)
            let record = try snapshot.facts(at: "Combined.pdf").file.get().pair.record
            XCTAssertEqual(record.pages.map(\.role), ["image", "text", "image", "text", "searchable"])
            XCTAssertEqual(record.pages[0].documentID, record.pages[3].documentID)
            XCTAssertNotEqual(record.pages[0].documentID, record.pages[4].documentID)
            let fields = try XCTUnwrap(snapshot.facts(at: "Combined.pdf", physicalPageIndex: 4).document.get().document.fields)
            guard case .value("Corrected title") = fields.title?.current,
                  case .cleared = fields.publication?.current,
                  case .value(["A", "B"]) = fields.senders?.current else { return XCTFail("Corrections were lost") }
            let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: record.originalJSON) as? [String: Any])
            let provenance = try XCTUnwrap((raw["pages"] as? [[String: Any]])?.compactMap { $0["segmentSource"] as? [String: Any] })
            XCTAssertEqual(provenance[3]["physicalIndex"] as? Int, 1)
            XCTAssertEqual(provenance[3]["path"] as? String, "Segment 10.pdf")
            XCTAssertEqual(provenance[3]["sha256"] as? String, Data(SHA256.hash(data: originals[1])).base64EncodedString())
            XCTAssertEqual(try rows.map { try Data(contentsOf: $0.url) }, originals)
        }
    }

    func testStandaloneScansWithNoTextKeepTheirDistinctImages() throws {
        try withScratch { root, _ in
            func scan(position: CGFloat) throws -> Data {
                var bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
                let data = NSMutableData()
                let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)),
                                                      mediaBox: &bounds, nil))
                context.beginPDFPage(nil)
                context.fill(CGRect(x: position, y: 5, width: 30, height: 90))
                context.endPDFPage()
                context.closePDF()
                return data as Data
            }
            let first = try source("1.pdf", bytes: scan(position: 5), in: root)
            let second = try source("2.pdf", bytes: scan(position: 65), in: root)
            let draft = try SegmentPDFExport.prepare([second, first], within: [first, second], root: root,
                                                      adopted: false, protectedFolders: [root])
            let output = try XCTUnwrap(PDFDocument(data: draft.pdf))
            XCTAssertEqual(PDFPageRole.roles(of: output), [.searchable, .searchable])
            for (ordinal, source) in [first, second].enumerated() {
                let original = try XCTUnwrap(PDFDocument(url: source.url))
                let originalImage = try XCTUnwrap(original.page(at: 0)).thumbnail(of: CGSize(width: 100, height: 100), for: .mediaBox)
                let savedImage = try XCTUnwrap(output.page(at: ordinal)).thumbnail(of: CGSize(width: 100, height: 100), for: .mediaBox)
                XCTAssertEqual(originalImage.tiffRepresentation, savedImage.tiffRepresentation)
            }
        }
    }

    func testAdoptedSplitOwnerAndSeparateDocumentsRemainCatalogueReadable() throws {
        try withScratch { root, destination in
            let ownerID = UUID()
            let otherID = UUID()
            let splitDocument = UUID()
            let differentDocument = UUID()
            let owner = try catalogued("1.pdf", at: root, fileID: ownerID, documentID: splitDocument,
                                        ownerID: ownerID, title: "Covering letter", role: "searchable", rotation: 90)
            let member = try catalogued("2.pdf", at: root, fileID: UUID(), documentID: splitDocument,
                                         ownerID: ownerID, title: nil, role: "page", rotation: 0)
            let other = try catalogued("3.pdf", at: root, fileID: otherID, documentID: differentDocument,
                                        ownerID: otherID, title: "Enclosure", role: "page", rotation: 270,
                                        enclosing: ["ownerFileID": ownerID.uuidString, "documentID": splitDocument.uuidString])
            let rows = [owner, member, other]
            let paths = rows.flatMap { [$0.url, $0.url.appendingPathExtension("archivesuite.json")] }
            let originals = try paths.map { try Data(contentsOf: $0) }
            let draft = try SegmentPDFExport.prepare(rows, within: rows, root: root, adopted: true, protectedFolders: [root])
            XCTAssertEqual(draft.documentCount, 2)
            XCTAssertEqual(draft.ranges.map(\.document), ["Covering letter", "Covering letter", "Enclosure"])
            let output = try SegmentExportDestination.publish(draft, parent: destination, name: "Pair")
            let snapshot = try reader(output)
            let first = snapshot.facts(at: "Pair.pdf", physicalPageIndex: 0)
            let second = snapshot.facts(at: "Pair.pdf", physicalPageIndex: 1)
            let third = snapshot.facts(at: "Pair.pdf", physicalPageIndex: 2)
            XCTAssertEqual(first.page?.documentID, second.page?.documentID)
            XCTAssertNotEqual(first.page?.documentID, third.page?.documentID)
            XCTAssertEqual(first.page?.viewRotation, 90)
            XCTAssertEqual(third.page?.viewRotation, 270)
            XCTAssertEqual(first.page?.role, "searchable")
            XCTAssertEqual(second.page?.role, "page")
            XCTAssertEqual(try third.enclosure?.get().document.id, first.page?.documentID)
            XCTAssertNotEqual(try first.file.get().pair.record.fileID, ownerID)
            let fields = try XCTUnwrap(third.document.get().document.fields)
            guard case .value("Enclosure") = fields.title?.current else { return XCTFail("Missing enclosure title") }
            XCTAssertEqual(try paths.map { try Data(contentsOf: $0) }, originals)
        }
    }

    func testCollisionCancellationAndArchiveProtectionLeaveNoPartialPair() throws {
        try withScratch { root, destination in
            let bytes = TestPDFBuilder.textPDFData(pages: ["Hello"], pairs: false)
            let rows = try [source("1.pdf", bytes: bytes, in: root), source("2.pdf", bytes: bytes, in: root)]
            let draft = try SegmentPDFExport.prepare(rows, within: rows, root: root, adopted: false, protectedFolders: [root])
            let blocked = destination.appendingPathComponent("Archive alias")
            try FileManager.default.createSymbolicLink(at: blocked, withDestinationURL: root)
            XCTAssertThrowsError(try SegmentExportDestination.publish(draft, parent: blocked, name: "Forbidden"))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), ["1.pdf", "2.pdf"])
            XCTAssertThrowsError(try SegmentExportDestination.publish(draft, parent: destination, name: "Cancelled") {
                throw CancellationError()
            }) { XCTAssertTrue($0 is CancellationError) }
            let existing = destination.appendingPathComponent("Collision")
            let sentinel = Data("Keep this file".utf8)
            XCTAssertThrowsError(try SegmentExportDestination.publish(draft, parent: destination, name: "Collision") {
                try sentinel.write(to: existing, options: .withoutOverwriting)
            }) {
                guard case SegmentPDFExport.Failure.destinationExists = $0 else { return XCTFail("Wrong error \($0)") }
            }
            XCTAssertThrowsError(try SegmentExportDestination.publish(draft, parent: destination, name: "Collision"))
            XCTAssertEqual(try Data(contentsOf: existing), sentinel)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path).sorted(),
                           ["Archive alias", "Collision"])
            XCTAssertNoThrow(try SegmentExportDestination.publish(draft, parent: destination, name: "Retried"))
        }
    }

    /// W50.rc3-bound-write's shared swap regression, for each route through `ApprovedDirectory`: the combined export,
    /// the reviewed export and a research metadata export. At the first write, after every check, the chosen folder is
    /// moved aside and its path linked into the archive. Nothing reaches either folder.
    func testSharedParentSwapAtTheFirstWriteReachesNeitherFolder() throws {
        try withScratch { root, destination in
            let bytes = TestPDFBuilder.textPDFData(pages: ["Hello"], pairs: false)
            let rows = try [source("1.pdf", bytes: bytes, in: root), source("2.pdf", bytes: bytes, in: root)]
            let draft = try SegmentPDFExport.prepare(rows, within: rows, root: root, adopted: false, protectedFolders: [root])
            let manager = FileManager.default
            let archiveListing = try manager.contentsOfDirectory(atPath: root.path).sorted()
            let routes: [(String, (URL) throws -> Void)] = [
                ("combined", { _ = try SegmentExportDestination.publish(draft, parent: $0, name: "Combined") }),
                ("reviewed", { chosen in
                    let proof = try SegmentExportDestination.freeze(draft, parent: chosen, name: "Combined")
                    _ = try SegmentExportDestination.publishReviewed(draft, proof: proof, parent: chosen)
                }),
                ("metadata", {
                    _ = try SegmentExportDestination.publishMetadata(
                        Data("A finding aid".utf8), parent: $0, baseName: "Finding Aid", extension: "csv",
                        protection: SegmentExportDestination.Protection(folders: [root]))
                }),
            ]
            for (label, route) in routes {
                let chosen = destination.appendingPathComponent("Chosen \(label)", isDirectory: true)
                let aside = destination.appendingPathComponent("Aside \(label)", isDirectory: true)
                try manager.createDirectory(at: chosen, withIntermediateDirectories: false)
                let fired = try ApprovedDirectory.withParentSwapForTesting(chosen: chosen, swap: {
                    try? FileManager.default.moveItem(at: chosen, to: aside)
                    try? FileManager.default.createSymbolicLink(at: chosen, withDestinationURL: root)
                }) {
                    XCTAssertThrowsError(try route(chosen), label)
                }
                XCTAssertTrue(fired, label)
                XCTAssertEqual(try manager.contentsOfDirectory(atPath: aside.path), [], label)
                XCTAssertEqual(try manager.contentsOfDirectory(atPath: root.path).sorted(), archiveListing, label)
            }
        }
    }

    /// S-157: a chosen folder moved or replaced before publication is refused, so success never
    /// names a path the pair is not at. An unchanged folder gets exactly one PDF and companion.
    func testMovedOrReplacedDestinationIsRefusedBeforePublication() throws {
        try withScratch { root, destination in
            let bytes = TestPDFBuilder.textPDFData(pages: ["Hello"], pairs: false)
            let rows = try [source("1.pdf", bytes: bytes, in: root), source("2.pdf", bytes: bytes, in: root)]
            let draft = try SegmentPDFExport.prepare(rows, within: rows, root: root, adopted: false, protectedFolders: [root])
            let manager = FileManager.default
            let chosen = destination.appendingPathComponent("Chosen", isDirectory: true)
            let moved = destination.appendingPathComponent("Moved", isDirectory: true)
            try manager.createDirectory(at: chosen, withIntermediateDirectories: false)
            XCTAssertThrowsError(try SegmentExportDestination.publish(draft, parent: chosen, name: "Combined") {
                try manager.moveItem(at: chosen, to: moved)
            }) {
                guard case SegmentPDFExport.Failure.destinationChanged = $0 else { return XCTFail("Wrong error \($0)") }
            }
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: moved.path), [])
            XCTAssertFalse(manager.fileExists(atPath: chosen.path))

            try manager.createDirectory(at: chosen, withIntermediateDirectories: false)
            let replaced = destination.appendingPathComponent("Replaced", isDirectory: true)
            XCTAssertThrowsError(try SegmentExportDestination.publish(draft, parent: chosen, name: "Combined") {
                try manager.moveItem(at: chosen, to: replaced)
                try manager.createDirectory(at: chosen, withIntermediateDirectories: false)
            }) {
                guard case SegmentPDFExport.Failure.destinationChanged = $0 else { return XCTFail("Wrong error \($0)") }
            }
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: replaced.path), [])
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: chosen.path), [])

            let output = try SegmentExportDestination.publish(draft, parent: chosen, name: "Combined")
            let folder = chosen.appendingPathComponent("Combined", isDirectory: true)
            XCTAssertEqual(output.standardizedFileURL, folder.appendingPathComponent("Combined.pdf").standardizedFileURL)
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: chosen.path), ["Combined"])
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path).sorted(),
                           ["Combined.pdf", CatalogueRecord.companionFilename(forPDFFilename: "Combined.pdf")].sorted())
            XCTAssertEqual(try Data(contentsOf: output), draft.pdf)

            // A chosen path that is a link to a folder is the folder the panel opened, not a change.
            let link = destination.appendingPathComponent("Link", isDirectory: true)
            try manager.createSymbolicLink(at: link, withDestinationURL: replaced)
            let linked = try SegmentExportDestination.publish(draft, parent: link, name: "Linked")
            XCTAssertEqual(try Data(contentsOf: linked), draft.pdf)
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: replaced.path), ["Linked"])
        }
    }

    /// A partial-book export drops generated note and navigation links to omitted pages,
    /// and still refuses any other link to a missing page.
    func testPartialExportStripsOutOfRangePrintedLinksOnly() throws {
        try withScratch { root, destination in
            func exportFirstPage(_ name: String, link: String, includesTarget: Bool = false) throws -> SegmentPDFExport.Draft {
                let bytes = twoPagesWithLink(link)
                let book = try source(name, bytes: bytes, in: root)
                let result = try exportReviewedBook(book, in: root, includesNotes: includesTarget)
                XCTAssertEqual(try Data(contentsOf: book.url), bytes)
                return result
            }
            for kind in ["note", "navigation"] {
                let name = "archivesuite-\(kind)-\(UUID().uuidString.lowercased())"
                let link = "/NM (\(name)) /Border [0 0 0] /Dest [4 0 R /XYZ 30 300 null]"
                let draft = try exportFirstPage("Book-\(kind).pdf", link: link)
                XCTAssertEqual(draft.pageCount, 1)
                XCTAssertTrue(draft.warnings.contains(SegmentPDFExport.strippedPrintedLinkWarning(1)!), "\(draft.warnings)")
                let output = try XCTUnwrap(PDFDocument(data: draft.pdf))
                XCTAssertEqual(output.page(at: 0)?.annotations.filter { $0.type == "Link" }.count, 0)
                XCTAssertNoThrow(try SegmentExportDestination.publishReviewed(draft,
                    proof: SegmentExportDestination.freeze(draft, parent: destination, name: "Partial-\(kind)"),
                    parent: destination))
                try FileManager.default.removeItem(at: root.appendingPathComponent("Book-\(kind).pdf"))
            }

            let retained = try exportFirstPage("Complete.pdf",
                link: "/NM (archivesuite-navigation-\(UUID())) /Border [0 0 0] /Dest [4 0 R /XYZ 30 300 null]",
                includesTarget: true)
            XCTAssertFalse(retained.warnings.contains { $0.contains("printed link") })
            let full = try XCTUnwrap(PDFDocument(data: retained.pdf))
            XCTAssertEqual(full.page(at: 0)?.annotations.first?.destination?.page.map(full.index(for:)), 1)
            try FileManager.default.removeItem(at: root.appendingPathComponent("Complete.pdf"))

            XCTAssertThrowsError(try exportFirstPage("Other.pdf", link: "/Border [0 0 0] /Dest [4 0 R /XYZ 30 300 null]")) {
                guard case SegmentPDFExport.Failure.missingLinkTarget(_, 0, 1) = $0 else { return XCTFail("Wrong error \($0)") }
            }
        }
    }

    /// Synthetic Processor-style PDF/A-2b. All nonzero CIDs share one blank glyph, so only
    /// the original ToUnicode map can recover the text. The two pages share a
    /// font and Flate scan. The body links to a local footnote and to the notes page.
    func testGlyphlessOCRSurvivesBodyOnlyAndFullBookExport() throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "glyphless-ocr-book", withExtension: "pdf"))
        let bytes = try Data(contentsOf: fixture)
        try withScratch { root, destination in
            let book = try source("Glyphless.pdf", bytes: bytes, in: root)
            let original = try XCTUnwrap(PDFDocument(data: bytes))
            let expectedText = ["Mortgage 1 and 2", "Notes: 1, 2."]
            XCTAssertEqual((0..<original.pageCount).map { original.page(at: $0)?.string }, expectedText)

            for includesNotes in [false, true] {
                let draft = try exportReviewedBook(book, in: root, includesNotes: includesNotes)
                XCTAssertEqual(draft.warnings, includesNotes ? [] : [try XCTUnwrap(SegmentPDFExport.strippedPrintedLinkWarning(2))])
                let name = includesNotes ? "Glyphless-full" : "Glyphless-body"
                let proof = try SegmentExportDestination.freeze(draft, parent: destination, name: name)
                let published = try SegmentExportDestination.publishReviewed(draft, proof: proof, parent: destination)
                let exported = try Data(contentsOf: published)
                let output = try XCTUnwrap(PDFDocument(data: exported))
                let expectedPages = includesNotes ? 2 : 1
                XCTAssertEqual(output.pageCount, expectedPages)
                for index in 0..<expectedPages {
                    XCTAssertEqual(output.page(at: index)?.string, expectedText[index])
                    let before = try XCTUnwrap(original.page(at: index)?.pageRef)
                    let after = try XCTUnwrap(output.page(at: index)?.pageRef)
                    XCTAssertEqual(try glyphlessStreams(of: before), try glyphlessStreams(of: after))
                }
                let links = try XCTUnwrap(output.page(at: 0)?.annotations)
                XCTAssertEqual(links.compactMap { $0.value(forAnnotationKey: .name) as? String },
                               includesNotes ? ["archivesuite-note-local", "archivesuite-note-end", "archivesuite-navigation-end"]
                                             : ["archivesuite-note-local"])
                let targets = links.compactMap { (($0.action as? PDFActionGoTo)?.destination ?? $0.destination)?.page }
                XCTAssertEqual(targets.map(output.index(for:)), includesNotes ? [0, 1, 1] : [0])
                // Known Flate payload of the fixture image. Quartz's decoded stream view alone
                // could not detect re-encoding that happened to preserve all the pixels.
                let rawScan = try XCTUnwrap(Data(base64Encoded: "eJxTMLV9dWdPTYLfhcMzACUBBmo="))
                XCTAssertNotNil(exported.range(of: rawScan))
                XCTAssertEqual(try archivalProfile(of: original), try archivalProfile(of: output))
                let catalog = try XCTUnwrap(output.documentRef?.catalog)
                var metadata: CGPDFStreamRef?
                XCTAssertTrue(CGPDFDictionaryGetStream(catalog, "Metadata", &metadata))
                let xmp = try streamBytes(XCTUnwrap(metadata))
                let xml = String(decoding: xmp, as: UTF8.self)
                XCTAssertTrue(xml.contains("<pdfaid:part>2</pdfaid:part>"))
                XCTAssertTrue(xml.contains("<pdfaid:conformance>B</pdfaid:conformance>"))
                let attachment = XCTAttachment(data: exported, uniformTypeIdentifier: "com.adobe.pdf")
                attachment.name = name
                attachment.lifetime = .keepAlways
                add(attachment)
            }
            XCTAssertEqual(try Data(contentsOf: book.url), bytes)
        }
    }

    private func exportReviewedBook(_ book: ArchiveFile, in root: URL, includesNotes: Bool) throws -> SegmentPDFExport.Draft {
        let intake = try ReaderManualReviewIntake.make(root: root, inventory: .init(used: [book.name], skipped: []),
                                                       reader: nil)
        let input = try XCTUnwrap(intake.sources.first)
        let body = ManualReviewDraft.Page(sourceID: input.id, physicalIndices: [0])
        let notes = ManualReviewDraft.Page(sourceID: input.id, physicalIndices: [1])
        var review = ManualReviewDraft(kind: .pdfs, root: root, sources: [input], pages: [body, notes])
        try review.apply(.start(body.id))
        if includesNotes { try review.apply(.continueDocument(notes.id)) }
        try review.apply(.endDocument)
        review.editCard { $0.pendingSubject = "Housing" }
        try review.apply(.saveCard)
        let document = try XCTUnwrap(review.state.orderedDocuments.first)
        return try SegmentPDFExport.prepare(draft: review, selectedDocuments: [document.id], root: root,
                                             protectedFolders: [root])
    }

    private func glyphlessStreams(of page: CGPDFPage) throws -> [Data] {
        func dictionary(_ parent: CGPDFDictionaryRef, _ key: String) throws -> CGPDFDictionaryRef {
            var child: CGPDFDictionaryRef?
            XCTAssertTrue(CGPDFDictionaryGetDictionary(parent, key, &child))
            return try XCTUnwrap(child)
        }
        func stream(_ parent: CGPDFDictionaryRef, _ key: String) throws -> CGPDFStreamRef {
            var child: CGPDFStreamRef?
            XCTAssertTrue(CGPDFDictionaryGetStream(parent, key, &child))
            return try XCTUnwrap(child)
        }
        let entries = try XCTUnwrap(page.dictionary)
        var resources: CGPDFDictionaryRef?
        if !CGPDFDictionaryGetDictionary(entries, "Resources", &resources) {
            resources = try dictionary(dictionary(entries, "Parent"), "Resources")
        }
        let pageResources = try XCTUnwrap(resources)
        let font = try dictionary(dictionary(pageResources, "Font"), "ArchiveOCR0")
        var name: UnsafePointer<CChar>?
        XCTAssertTrue(CGPDFDictionaryGetName(font, "BaseFont", &name))
        XCTAssertEqual(name.map { String(cString: $0) }, "ArchiveOCR")
        var descendants: CGPDFArrayRef?
        XCTAssertTrue(CGPDFDictionaryGetArray(font, "DescendantFonts", &descendants))
        var cidFont: CGPDFDictionaryRef?
        XCTAssertTrue(CGPDFArrayGetDictionary(try XCTUnwrap(descendants), 0, &cidFont))
        let descendant = try XCTUnwrap(cidFont)
        let descriptor = try dictionary(descendant, "FontDescriptor")
        let scan = try stream(dictionary(pageResources, "XObject"), "Scan")
        var interpolate = false
        _ = CGPDFDictionaryGetBoolean(try XCTUnwrap(CGPDFStreamGetDictionary(scan)), "Interpolate", &interpolate)
        XCTAssertFalse(interpolate)
        return try [stream(entries, "Contents"), stream(font, "ToUnicode"), stream(descendant, "CIDToGIDMap"),
                    stream(descriptor, "FontFile2"), scan].map(streamBytes)
    }

    private func archivalProfile(of pdf: PDFDocument) throws -> Data {
        let catalog = try XCTUnwrap(pdf.documentRef?.catalog)
        var intents: CGPDFArrayRef?
        XCTAssertTrue(CGPDFDictionaryGetArray(catalog, "OutputIntents", &intents))
        var intent: CGPDFDictionaryRef?
        XCTAssertTrue(CGPDFArrayGetDictionary(try XCTUnwrap(intents), 0, &intent))
        var profile: CGPDFStreamRef?
        XCTAssertTrue(CGPDFDictionaryGetStream(try XCTUnwrap(intent), "DestOutputProfile", &profile))
        return try streamBytes(XCTUnwrap(profile))
    }

    private func streamBytes(_ stream: CGPDFStreamRef) throws -> Data {
        var format = CGPDFDataFormat.raw
        return try XCTUnwrap(CGPDFStreamCopyData(stream, &format)) as Data
    }

    /// W49.reader-segment-export-budget: the list path checks the page and byte budget before
    /// it copies, as Manual Review does.
    func testSegmentListExportEnforcesPageAndByteBudget() throws {
        try withScratch { root, _ in
            let bytes = TestPDFBuilder.textPDFData(pages: ["Hello"], pairs: false)
            let rows = try [source("1.pdf", bytes: bytes, in: root), source("2.pdf", bytes: bytes, in: root)]
            func prepare(pages: Int, bytes: Int64) throws -> SegmentPDFExport.Draft {
                try SegmentPDFExport.prepare(rows, within: rows, root: root, adopted: false, protectedFolders: [root],
                                             budget: .init(pages: pages, bytes: bytes))
            }
            let size = Int64(bytes.count)
            XCTAssertThrowsError(try prepare(pages: 1, bytes: size * 2)) {
                guard case SegmentPDFExport.Failure.reviewBudget(1) = $0 else { return XCTFail("Wrong error \($0)") }
            }
            XCTAssertThrowsError(try prepare(pages: 2, bytes: size * 2 - 1)) {
                guard case SegmentPDFExport.Failure.reviewByteBudget(size * 2 - 1) = $0 else { return XCTFail("Wrong error \($0)") }
            }
            XCTAssertEqual(try prepare(pages: 2, bytes: size * 2).pageCount, 2)
            XCTAssertEqual(SegmentPDFExport.Budget.standard.pages, 1000)
            XCTAssertEqual(SegmentPDFExport.Budget.standard.bytes, 256 * 1024 * 1024)
        }
    }

    /// S-156 (W50.rc2-reader-s156-verify): a Finder-tag edit after discovery leaves a legacy segment's bytes
    /// alone, so the export must take its subjects and dates from the tags on disk, not from the listed row.
    func testLegacyExportUsesFinderTagsOnDiskNotTheListedRow() throws {
        try withScratch { root, _ in
            let bytes = TestPDFBuilder.textPDFData(pages: ["Hello"], pairs: false)
            var rows: [ArchiveFile] = []
            for name in ["1.pdf", "2.pdf"] {
                let url = root.appendingPathComponent(name)
                try bytes.write(to: url, options: .withoutOverwriting)
                try (url as NSURL).setResourceValue(["1965", "Labor"], forKey: .tagNamesKey)
                rows.append(ArchiveFile(url: url, name: name, fileType: "PDF",
                                        tags: try XCTUnwrap(TagReading.readTags(url)), contentModified: nil))
            }
            // After discovery, the second segment is re-dated and re-subjected in Finder.
            try (rows[1].url as NSURL).setResourceValue(["1972", "Strikes"], forKey: .tagNamesKey)
            let draft = try SegmentPDFExport.prepare(rows, within: rows, root: root, adopted: false, protectedFolders: [root])

            let companion = try XCTUnwrap(JSONSerialization.jsonObject(with: draft.companion) as? [String: Any])
            let documents = try XCTUnwrap(companion["documents"] as? [[String: Any]])
            XCTAssertEqual(documents.count, 2)
            func facts(_ document: [String: Any]) throws -> (subjects: [String]?, date: String?) {
                let fields = try XCTUnwrap(document["fields"] as? [String: Any])
                let subjects = (fields["subjects"] as? [String: Any])?["value"] as? [String]
                let date = ((fields["documentDate"] as? [String: Any])?["value"] as? [String: Any])?["date"] as? String
                return (subjects, date)
            }
            let unchanged = try facts(documents[0]), edited = try facts(documents[1])
            XCTAssertEqual(unchanged.subjects, ["Labor"], "the unedited segment keeps its tags")
            XCTAssertEqual(unchanged.date, "1965")
            XCTAssertEqual(edited.subjects, ["Strikes"], "the edited segment's subjects are read from disk")
            XCTAssertEqual(edited.date, "1972", "the edited segment's date is read from disk")
            let pages = try XCTUnwrap(companion["pages"] as? [[String: Any]])
            let origins = pages.compactMap { $0["segmentSource"] as? [String: Any] }
            XCTAssertEqual(origins.map { $0["finderTags"] as? [String] }, [["1965", "Labor"], ["1972", "Strikes"]])
            let hash = Data(SHA256.hash(data: bytes)).base64EncodedString()
            XCTAssertEqual(origins.map { $0["sha256"] as? String }, [hash, hash], "the sources' bytes are unchanged")
            for row in rows { XCTAssertEqual(try Data(contentsOf: row.url), bytes) }

            // A segment typed as a box in Finder after discovery is no longer a segment to combine.
            try (rows[1].url as NSURL).setResourceValue(["1972", "Box"], forKey: .tagNamesKey)
            XCTAssertThrowsError(try SegmentPDFExport.prepare(rows, within: rows, root: root, adopted: false,
                                                              protectedFolders: [root])) {
                guard case SegmentPDFExport.Failure.selection = $0 else { return XCTFail("Wrong error \($0)") }
            }
            for row in rows { XCTAssertEqual(try Data(contentsOf: row.url), bytes) }
        }
    }

    /// S-238 (W50.rc2-reader-s238-verify): a source re-tagged or rewritten while the sheet is open, before
    /// Save, must not be published as the facts the sheet prepared.
    func testPublishRefusesSegmentsChangedAfterPreparation() throws {
        try withScratch { root, destination in
            let bytes = TestPDFBuilder.textPDFData(pages: ["Hello"], pairs: false)
            var rows: [ArchiveFile] = []
            for name in ["1.pdf", "2.pdf"] {
                let url = root.appendingPathComponent(name)
                try bytes.write(to: url, options: .withoutOverwriting)
                try (url as NSURL).setResourceValue(["1965", "Labor"], forKey: .tagNamesKey)
                rows.append(ArchiveFile(url: url, name: name, fileType: "PDF",
                                        tags: try XCTUnwrap(TagReading.readTags(url)), contentModified: nil))
            }
            func prepare() throws -> SegmentPDFExport.Draft {
                try SegmentPDFExport.prepare(rows, within: rows, root: root, adopted: false, protectedFolders: [root])
            }
            func assertRefused(_ draft: SegmentPDFExport.Draft, _ name: String, _ changed: String,
                               line: UInt = #line) {
                XCTAssertThrowsError(try SegmentExportDestination.publish(draft, parent: destination, name: name),
                                     line: line) { error in
                    XCTAssertTrue(error.localizedDescription.contains(changed),
                                  "the refusal names the changed segment: \(error.localizedDescription)", line: line)
                }
                XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [],
                               "nothing is published", line: line)
            }

            // Re-tagged in Finder after the sheet prepared the export.
            let retagged = try prepare()
            try (rows[1].url as NSURL).setResourceValue(["1972", "Strikes"], forKey: .tagNamesKey)
            assertRefused(retagged, "Retagged", "2.pdf")

            // Re-colored: the label is part of the tags the companion records.
            let recolored = try prepare()
            try (rows[0].url as NSURL).setResourceValue(2, forKey: .labelNumberKey)
            assertRefused(recolored, "Recolored", "1.pdf")

            // Rewritten in place with other bytes.
            let rewritten = try prepare()
            let other = TestPDFBuilder.textPDFData(pages: ["Hello again"], pairs: false)
            let handle = try FileHandle(forWritingTo: rows[0].url)
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: other)
            try handle.close()
            assertRefused(rewritten, "Rewritten", "1.pdf")

            // One byte changed in place: same size, same file.
            let flipped = try prepare()
            let flip = try FileHandle(forUpdating: rows[1].url)
            try flip.seek(toOffset: 20)
            let byte = try XCTUnwrap(flip.readData(ofLength: 1).first)
            try flip.seek(toOffset: 20)
            try flip.write(contentsOf: Data([byte ^ 0x20]))
            try flip.close()
            XCTAssertEqual(try Data(contentsOf: rows[1].url).count, bytes.count, "precondition: the size is unchanged")
            assertRefused(flipped, "Flipped", "2.pdf")
            try bytes.write(to: rows[1].url)

            // Re-tagged after the pair was staged, just before it would be published.
            let staged = try prepare()
            XCTAssertThrowsError(try SegmentExportDestination.publish(staged, parent: destination, name: "Staged") {
                try (rows[1].url as NSURL).setResourceValue(["1972", "Strikes", "Late"], forKey: .tagNamesKey)
            }) { XCTAssertTrue($0.localizedDescription.contains("2.pdf"), $0.localizedDescription) }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [],
                           "the staged pair is removed")
            try (rows[1].url as NSURL).setResourceValue(["1972", "Strikes"], forKey: .tagNamesKey)

            // An item-field correction saved for a segment: the companion records corrections too.
            let corrected = try prepare()
            let companions = root.appendingPathComponent(".archivesuite", isDirectory: true)
            try FileManager.default.createDirectory(at: companions, withIntermediateDirectories: false)
            let correctionsURL = companions.appendingPathComponent(UserItemFields.fileName)
            try JSONEncoder().encode(UserItemFields(files: ["2.pdf": [.title: "Corrected title"]])).write(to: correctionsURL)
            assertRefused(corrected, "Corrected", "2.pdf")
            try FileManager.default.removeItem(at: correctionsURL)

            // Unchanged since preparation: published with the current facts.
            let current = try prepare()
            let output = try SegmentExportDestination.publish(current, parent: destination, name: "Current")
            let companionURL = output.deletingLastPathComponent()
                .appendingPathComponent(CatalogueRecord.companionFilename(forPDFFilename: output.lastPathComponent))
            let companion = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: companionURL)) as? [String: Any])
            let pages = try XCTUnwrap(companion["pages"] as? [[String: Any]])
            let origins = pages.compactMap { $0["segmentSource"] as? [String: Any] }
            XCTAssertEqual(origins.map { $0["finderTags"] as? [String] }, [["1965", "Labor"], ["1972", "Strikes"]])
            XCTAssertEqual(try Data(contentsOf: rows[0].url), other)
            XCTAssertEqual(try Data(contentsOf: rows[1].url), bytes)
        }
    }

    /// S-238 for an adopted root: a catalogue record edited after preparation refuses the export.
    func testPublishRefusesCatalogueRecordChangedAfterPreparation() throws {
        try withScratch { root, destination in
            let firstID = UUID(), secondID = UUID()
            let first = try catalogued("1.pdf", at: root, fileID: firstID, documentID: UUID(), ownerID: firstID,
                                       title: "Letter", role: "page", rotation: 0)
            let second = try catalogued("2.pdf", at: root, fileID: secondID, documentID: UUID(), ownerID: secondID,
                                        title: "Reply", role: "page", rotation: 0)
            let rows = [first, second]
            let draft = try SegmentPDFExport.prepare(rows, within: rows, root: root, adopted: true, protectedFolders: [root])
            let companionURL = second.url.appendingPathExtension("archivesuite.json")
            var record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: companionURL)) as? [String: Any])
            var documents = try XCTUnwrap(record["documents"] as? [[String: Any]])
            documents[0]["fields"] = ["title": ["state": "value", "origin": "user", "value": "Edited reply",
                                                "fieldRevision": UUID().uuidString]]
            record["documents"] = documents
            record["revision"] = UUID().uuidString
            try JSONSerialization.data(withJSONObject: record).write(to: companionURL, options: .atomic)
            XCTAssertThrowsError(try SegmentExportDestination.publish(draft, parent: destination, name: "Pair")) {
                XCTAssertTrue($0.localizedDescription.contains("2.pdf"), $0.localizedDescription)
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [])
            let current = try SegmentPDFExport.prepare(rows, within: rows, root: root, adopted: true, protectedFolders: [root])
            XCTAssertEqual(current.ranges.map(\.document), ["Letter", "Edited reply"])
            XCTAssertNoThrow(try SegmentExportDestination.publish(current, parent: destination, name: "Pair"))
        }
    }

    private func twoPagesWithLink(_ link: String) -> Data {
        func stream(_ contents: String) -> String {
            "<< /Length \(contents.utf8.count) >>\nstream\n\(contents)\nendstream"
        }
        return pdf([
            "<< /Type /Catalog /Pages 2 0 R /Outlines 9 0 R >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 400] /Resources 7 0 R /Contents 5 0 R /Annots [8 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 400] /Resources 7 0 R /Contents 6 0 R >>",
            stream("BT /F1 14 Tf 20 360 Td (Body text with a note 1) Tj ET"),
            stream("BT /F1 14 Tf 20 360 Td (1 The note itself.) Tj ET"),
            "<< /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >> >> >>",
            "<< /Type /Annot /Subtype /Link /Rect [100 100 130 130] \(link) >>",
            "<< /Type /Outlines /First 10 0 R /Last 10 0 R /Count 1 >>",
            "<< /Title (Target) /Parent 9 0 R /Dest [4 0 R /XYZ 30 300 null] >>",
        ])
    }

    private func pdf(_ objects: [String]) -> Data {
        var pdf = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let xref = pdf.utf8.count
        pdf += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { pdf += String(format: "%010d 00000 n \n", offset) }
        pdf += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(pdf.utf8)
    }

    /// A conventional GoTo pointing at a real indirect page object. PDFKit's serializer for a
    /// newly created GoTo on a Quartz-built source can emit an unresolved target in this fixture.
    private func continuationWithInternalLink() -> Data {
        let image = "BT /F1 14 Tf 20 360 Td (Second scan) Tj ET"
        let text = """
        BT /F1 14 Tf 20 360 Td
        (Extracted text.) Tj 0 -20 Td
        (Anthropic \\267 Claude \\267 2026-07-10) Tj 0 -20 Td
        (Classification: Continuation) Tj 0 -40 Td
        (The second transcription.) Tj ET
        """
        func stream(_ contents: String) -> String {
            "<< /Length \(contents.utf8.count) >>\nstream\n\(contents)\nendstream"
        }
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 400] /Resources 7 0 R /Contents 5 0 R /Annots [8 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 400] /Resources 7 0 R /Contents 6 0 R >>",
            stream(image), stream(text),
            "<< /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >> >> >>",
            "<< /Type /Annot /Subtype /Link /Rect [100 100 130 130] /A << /S /GoTo /D [4 0 R /XYZ 30 300 null] >> >>",
        ]
        return pdf(objects)
    }

    private func withScratch(_ body: (URL, URL) throws -> Void) throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let root = scratch.appendingPathComponent("Archive", isDirectory: true)
        let destination = scratch.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        try body(root, destination)
    }

    private func source(_ name: String, bytes: Data, in root: URL) throws -> ArchiveFile {
        let url = root.appendingPathComponent(name)
        try bytes.write(to: url, options: .withoutOverwriting)
        return ArchiveFile(url: url, name: name, fileType: "PDF", tags: .parse(raw: ["1965"], labelNumber: nil),
                           contentModified: nil)
    }

    private func catalogued(_ name: String, at root: URL, fileID: UUID, documentID: UUID, ownerID: UUID,
                             title: String?, role: String, rotation: Int, enclosing: [String: String]? = nil) throws -> ArchiveFile {
        let contentRevision = UUID()
        let identity = CataloguePDFIdentity(fileID: fileID, contentRevision: contentRevision)
        let xmp = Data("""
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\
        </rdf:RDF></x:xmpmeta>
        """.utf8)
        let data = NSMutableData()
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: nil, nil))
        context.addDocumentMetadata(try XCTUnwrap(identity.adding(to: xmp)) as CFData)
        context.beginPDFPage(nil)
        context.fill(CGRect(x: 4, y: 5, width: 40, height: 50))
        context.endPDFPage()
        context.closePDF()
        let row = try source(name, bytes: data as Data, in: root)

        var document: [String: Any] = ["id": documentID.uuidString, "ownerFileID": ownerID.uuidString]
        if let title {
            document["fields"] = ["title": ["state": "value", "origin": "user", "value": title,
                                            "fieldRevision": UUID().uuidString]]
        }
        document["enclosedWith"] = enclosing
        let companion = try JSONSerialization.data(withJSONObject: [
            "schema": 1, "fileID": fileID.uuidString, "contentRevision": contentRevision.uuidString,
            "revision": UUID().uuidString, "parents": [], "fileFields": [:], "documents": [document],
            "pages": [["id": UUID().uuidString, "physicalIndex": 0, "documentID": documentID.uuidString,
                       "role": role, "viewRotation": rotation]],
        ])
        try companion.write(to: row.url.appendingPathExtension("archivesuite.json"), options: .withoutOverwriting)
        return row
    }

    private func reader(_ output: URL) throws -> CatalogueReader.Snapshot {
        try CatalogueReader(grantedRoot: output.deletingLastPathComponent(), rootInstanceID: UUID(),
                            mode: .adopted, identifyPDF: CataloguePDFIdentity.identify).discover()
    }
}
