import ArchiveCore
import Foundation
import PDFKit

extension SegmentPDFExport {
    /// The combined PDF, and how many synthesized note links were left out because the export
    /// does not include the note page they point to.
    static func makePDF(_ pages: [Page], identity: CataloguePDFIdentity, companion: CatalogueRecord) throws
        -> (pdf: Data, strippedNoteLinks: Int) {
        let headers: [String?] = pages.indices.map { index in
            let page = pages[index]
            if let header = page.header, !header.isEmpty { return header }
            // Empty XMP entries describe a pair. Give standalone pages a non-header XMP entry
            // so a scan at a document boundary cannot become the next document's text page.
            if (pages.indices.contains(index + 1) && canPair(page, pages[index + 1]))
                || (index > 0 && canPair(pages[index - 1], page)) {
                return nil
            }
            return " "
        }
        let packet = Data("""
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\
        </rdf:RDF></x:xmpmeta>
        """.utf8)
        guard let withHeaders = PDFHeaderCarrier.adding(pages: headers, to: packet),
              let metadata = identity.adding(to: withHeaders) else { throw Failure.invalidOutput }

        // PDFKit carries forward the seed document's XMP when writing. The seed page is removed.
        // Copy each PDF page instead of drawing it into a new page, which flattens annotations.
        let seed = NSMutableData()
        guard let consumer = CGDataConsumer(data: seed),
              let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { throw Failure.invalidOutput }
        context.addDocumentMetadata(metadata as CFData)
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        guard let merged = PDFDocument(data: seed as Data), merged.pageCount == 1 else { throw Failure.invalidOutput }
        for (index, page) in pages.enumerated() {
            try Task.checkCancellation()
            guard let copy = page.original.copy() as? PDFPage else { throw Failure.pageChanged(page.sourcePath, page.sourceIndex) }
            merged.insert(copy, at: index + 1)
        }
        merged.removePage(at: 0)
        var outputIndices: [SourcePage: Int] = [:]
        for (index, page) in pages.enumerated() {
            guard outputIndices.updateValue(index, forKey: SourcePage(path: UTF8Key(page.sourcePath), index: page.sourceIndex)) == nil
            else { throw Failure.pageChanged(page.sourcePath, page.sourceIndex) }
        }
        var stripped: [Int: Set<Int>] = [:]
        for (index, page) in pages.enumerated() {
            try Task.checkCancellation()
            guard let inserted = merged.page(at: index) else { throw Failure.pageChanged(page.sourcePath, page.sourceIndex) }
            let removed = try rebindLinks(page, inserted, using: outputIndices, in: merged)
            if !removed.isEmpty { stripped[index] = removed }
        }
        guard let bytes = merged.dataRepresentation(), let reloaded = PDFDocument(data: bytes),
              let cg = reloaded.documentRef, let observed = CataloguePDFIdentity.identity(in: cg),
              observed == identity, PDFHeaderCarrier.pages(of: cg) == headers,
              reloaded.pageCount == pages.count else { throw Failure.invalidOutput }
        let occurrence = CatalogueAssociation.Occurrence(rootInstanceID: UUID(), relativePath: "combined.pdf")
        let pdf = CatalogueAssociation.VerifiedPDF(occurrence: occurrence, fileID: observed.fileID,
                                                   contentRevision: observed.contentRevision, pageCount: cg.numberOfPages)
        _ = try CatalogueAssociation.pair(companion, at: occurrence, verifiedBy: pdf)
        for (index, page) in pages.enumerated() {
            try Task.checkCancellation()
            let path = UTF8Key(page.sourcePath)
            guard let actual = reloaded.page(at: index),
                  autoreleasepool(invoking: {
                      samePage(page.original, actual, without: stripped[index] ?? []) {
                          outputIndices[SourcePage(path: path, index: $0)]
                      }
                  }) else { throw Failure.pageChanged(page.sourcePath, page.sourceIndex) }
        }
        return (bytes, stripped.values.reduce(0) { $0 + $1.count })
    }

    static func strippedNoteLinkWarning(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        let links = count == 1 ? "1 note link points" : "\(count) note links point"
        return "\(links) to a page outside this export. The copy leaves \(count == 1 ? "it" : "them") out; the source PDFs keep \(count == 1 ? "it" : "them")."
    }

    private static func canPair(_ image: Page, _ text: Page) -> Bool {
        guard image.document == text.document, image.catalogue["role"] as? String == "image",
              text.catalogue["role"] as? String == "text", image.header == nil, text.header == nil else { return false }
        if image.sourcePath.utf8.elementsEqual(text.sourcePath.utf8), image.sourceIndex + 1 == text.sourceIndex {
            return true
        }
        guard let raw = image.catalogue["sourcePageID"] as? String, let source = UUID(uuidString: raw),
              let paired = text.catalogue["sourcePageID"] as? String else { return false }
        return UUID(uuidString: paired) == source
    }

    private struct SourcePage: Hashable {
        let path: UTF8Key
        let index: Int
    }

    /// PDFKit can retain a source page destination on copy. Resolve it against the exact
    /// approved source-to-output map once every page is in place. A note link the Processor
    /// added (`archivesuite-note-*`) whose note page is not exported is removed from the copy;
    /// any other link to a missing page refuses the export. Returns the removed links' positions
    /// in the source page's annotation list.
    private static func rebindLinks(_ page: Page, _ inserted: PDFPage, using indices: [SourcePage: Int],
                                    in output: PDFDocument) throws -> Set<Int> {
        let originals = page.original.annotations
        let copies = inserted.annotations
        let error = Failure.pageChanged(page.sourcePath, page.sourceIndex)
        guard originals.count == copies.count else { throw error }
        let path = UTF8Key(page.sourcePath)
        var removed: Set<Int> = []
        for (position, (original, copy)) in zip(originals, copies).enumerated() where original.type == "Link" {
            guard let destination = inlineDestination(original) else { continue }
            guard let source = page.original.document, let destinationPage = destination.page,
                  destinationPage.document === source else { throw error }
            let index = source.index(for: destinationPage)
            guard (0..<source.pageCount).contains(index) else { throw error }
            guard let outputIndex = indices[SourcePage(path: path, index: index)], let target = output.page(at: outputIndex)
            else {
                guard isSynthesizedNoteLink(original) else {
                    throw Failure.missingLinkTarget(page.sourcePath, page.sourceIndex, index)
                }
                removed.insert(position)
                continue
            }
            let rebound = PDFDestination(page: target, at: destination.point)
            rebound.zoom = destination.zoom
            if original.action is PDFActionGoTo {
                copy.action = PDFActionGoTo(destination: rebound)
            } else {
                copy.destination = rebound
            }
        }
        for position in removed { inserted.removeAnnotation(copies[position]) }
        return removed
    }

    /// `PDFNoteLinkWriter` names each link it adds `archivesuite-note-<uuid>`.
    static func isSynthesizedNoteLink(_ annotation: PDFAnnotation) -> Bool {
        guard annotation.type == "Link", let name = annotation.value(forAnnotationKey: .name) as? String else { return false }
        return name.hasPrefix("archivesuite-note-")
    }

    private static func inlineDestination(_ annotation: PDFAnnotation) -> PDFDestination? {
        (annotation.action as? PDFActionGoTo)?.destination ?? annotation.destination
    }

    private static func samePage(_ source: PDFPage, _ target: PDFPage, without stripped: Set<Int>,
                                 outputIndex: (Int) -> Int?) -> Bool {
        let boxes: [PDFDisplayBox] = [.mediaBox, .cropBox, .bleedBox, .trimBox, .artBox]
        let kept = source.annotations.enumerated().filter { !stripped.contains($0.offset) }.map(\.element)
        guard source.rotation == target.rotation, source.string == target.string,
              boxes.allSatisfy({ source.bounds(for: $0) == target.bounds(for: $0) }),
              kept.count == target.annotations.count,
              let drawn = render(source), let copied = render(target), sameRaster(drawn, copied) else { return false }
        return zip(kept, target.annotations).allSatisfy { before, after in
            // A form's interactive fields depend on the source catalogue. Page-local annotations
            // and internal links can be verified after copying, including the remapped page index.
            // PDFKit may add an appearance stream. The rendered page must still match.
            guard before.type != "Widget", before.type == after.type, before.bounds == after.bounds,
                  before.contents == after.contents, before.userName == after.userName,
                  sameColorKey(.color, before, after), sameColorKey(.interiorColor, before, after),
                  before.quadrilateralPoints == after.quadrilateralPoints, before.paths?.map(\.cgPath) == after.paths?.map(\.cgPath),
                  before.shouldDisplay == after.shouldDisplay, before.shouldPrint == after.shouldPrint,
                  !before.hasAppearanceStream || after.hasAppearanceStream else { return false }
            if let destination = inlineDestination(before) {
                guard let first = destination.page, let rebuilt = inlineDestination(after), let second = rebuilt.page,
                      let sourceDocument = source.document, let targetDocument = target.document,
                      first.document === sourceDocument, second.document === targetDocument else { return false }
                let index = sourceDocument.index(for: first)
                guard (0..<sourceDocument.pageCount).contains(index), let expected = outputIndex(index) else { return false }
                return targetDocument.index(for: second) == expected
                    && destination.point == rebuilt.point && destination.zoom == rebuilt.zoom
            }
            if let link = before.action as? PDFActionURL {
                return link.url == (after.action as? PDFActionURL)?.url
            }
            return before.action == nil && after.action == nil && before.value(forAnnotationKey: .destination) == nil
        }
    }

    private static func sameRaster(_ original: Data, _ copied: Data) -> Bool {
        if original == copied { return true }
        guard original.count == copied.count else { return false }
        // Font re-encoding can shift a few edge samples without changing the page or its text.
        // Allow only small channel differences in a handful of samples.
        var edgeSamples = 24
        for (a, b) in zip(original, copied) where a != b {
            guard edgeSamples > 0, abs(Int(a) - Int(b)) <= 8 else { return false }
            edgeSamples -= 1
        }
        return true
    }

    private static func sameColorKey(_ key: PDFAnnotationKey, _ before: PDFAnnotation, _ after: PDFAnnotation) -> Bool {
        // An uncoloured link can have no /C entry. PDFKit's non-optional color getter
        // can return nil for that valid PDF, so compare the optional dictionary value.
        guard let original = before.value(forAnnotationKey: key) as? NSObject else { return true }
        return original.isEqual(after.value(forAnnotationKey: key))
    }

    /// Verify the visible page, including page-local annotation appearance, even for scans with no text.
    /// Bounded size keeps the check inexpensive on high-resolution archive pages.
    private static func render(_ page: PDFPage) -> Data? {
        let bounds = page.bounds(for: .cropBox)
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0 else { return nil }
        let rotated = page.rotation % 180 != 0
        let size = rotated ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        let scale = 256 / max(size.width, size.height)
        guard scale.isFinite, scale > 0 else { return nil }
        let width = max(1, Int((size.width * scale).rounded()))
        let height = max(1, Int((size.height * scale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: context)
        return Data(bytes: pixels, count: width * height * 4)
    }
}
