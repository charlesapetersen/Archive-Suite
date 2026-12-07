import ArchiveCore
import Foundation
import PDFKit

extension SegmentPDFExport {
    /// The combined PDF and the count of generated links to pages outside the export.
    static func makePDF(_ pages: [Page], identity: CataloguePDFIdentity, companion: CatalogueRecord) throws
        -> (pdf: Data, strippedPrintedLinks: Int) {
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
        guard let copier = SegmentPDFObjectCopy.make() else { throw Failure.invalidOutput }
        var sourceIndices: [UTF8Key: Int] = [:]
        var outputIndices: [SourcePage: Int] = [:]
        var allArchival = true
        for (index, page) in pages.enumerated() {
            try Task.checkCancellation()
            let path = UTF8Key(page.sourcePath)
            let error = Failure.pageChanged(page.sourcePath, page.sourceIndex)
            let sourceIndex: Int
            if let known = sourceIndices[path] {
                sourceIndex = known
            } else {
                guard copier.addSource(page.sourceBytes) else { throw error }
                sourceIndex = sourceIndices.count
                sourceIndices[path] = sourceIndex
                allArchival = allArchival && isPDFA2b(page.original.document?.documentRef)
            }
            guard outputIndices.updateValue(index, forKey: SourcePage(path: path, index: page.sourceIndex)) == nil,
                  copier.appendPage(page.sourceIndex, fromSource: sourceIndex) else { throw error }
        }
        var stripped: [Int: Set<Int>] = [:]
        for (index, page) in pages.enumerated() {
            try Task.checkCancellation()
            let removed = try rebindLinks(page, at: index, using: outputIndices, copier: copier)
            if !removed.isEmpty { stripped[index] = removed }
        }

        // Only carry the PDF/A identification forward when every source declares
        // PDF/A-2b and the export can keep their shared embedded output profile.
        let archival = allArchival && copier.copyCommonArchivalOutputIntent()
        let identification = archival ? """
        <rdf:Description rdf:about="" xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/">
        <pdfaid:part>2</pdfaid:part><pdfaid:conformance>B</pdfaid:conformance>
        </rdf:Description>
        """ : ""
        let packet = Data("""
        <?xpacket begin="\u{FEFF}" id="W5M0MpCehiHzreSzNTczkc9d"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
        \(identification)
        </rdf:RDF></x:xmpmeta>
        <?xpacket end="w"?>
        """.utf8)
        guard let withHeaders = PDFHeaderCarrier.adding(pages: headers, to: packet),
              let metadata = identity.adding(to: withHeaders),
              let bytes = copier.pdf(metadata: metadata), let reloaded = PDFDocument(data: bytes),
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

    static func strippedPrintedLinkWarning(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        let links = count == 1 ? "1 printed link points" : "\(count) printed links point"
        let pronoun = count == 1 ? "it" : "them"
        return "\(links) to a page outside this export. The copy leaves \(pronoun) out. The source PDFs keep \(pronoun)."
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

    /// Resolve the source link with PDFKit and apply it to the copied annotation
    /// after every page has an output object. Return the original positions of stripped links.
    private static func rebindLinks(_ page: Page, at outputIndex: Int, using indices: [SourcePage: Int],
                                    copier: SegmentPDFObjectCopy) throws -> Set<Int> {
        let error = Failure.pageChanged(page.sourcePath, page.sourceIndex)
        let path = UTF8Key(page.sourcePath)
        let annotations = page.original.annotations
        guard copier.prepareAnnotations(onPage: outputIndex, count: annotations.count) else { throw error }
        var removed: Set<Int> = []
        for (position, original) in annotations.enumerated() where original.type == "Link" {
            guard let destination = inlineDestination(original) else { continue }
            guard let source = page.original.document, let destinationPage = destination.page,
                  destinationPage.document === source else { throw error }
            let index = source.index(for: destinationPage)
            guard (0..<source.pageCount).contains(index) else { throw error }
            guard let target = indices[SourcePage(path: path, index: index)] else {
                guard isSynthesizedPrintedLink(original) else {
                    throw Failure.missingLinkTarget(page.sourcePath, page.sourceIndex, index)
                }
                removed.insert(position)
                continue
            }
            guard copier.rebindLink(position, onPage: outputIndex, toPage: target, left: destination.point.x,
                                    top: destination.point.y, zoom: destination.zoom) else { throw error }
        }
        for position in removed.sorted(by: >) {
            guard copier.removeAnnotation(position, onPage: outputIndex) else { throw error }
        }
        return removed
    }

    private static func isPDFA2b(_ document: CGPDFDocument?) -> Bool {
        guard let catalog = document?.catalog else { return false }
        var stream: CGPDFStreamRef?
        var format = CGPDFDataFormat.raw
        guard CGPDFDictionaryGetStream(catalog, "Metadata", &stream), let stream,
              let data = CGPDFStreamCopyData(stream, &format) as Data?,
              let packet = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]) else { return false }
        func identification(_ name: String) -> String? {
            let predicate = "[local-name()='\(name)']"
            let values = try? packet.nodes(forXPath: "//*\(predicate) | //@*\(predicate)")
                .filter { $0.uri == "http://www.aiim.org/pdfa/ns/id/" }
            guard let values, values.count == 1 else { return nil }
            return values[0].stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return identification("part") == "2" && identification("conformance") == "B"
    }

    /// Processor names generated note and book-navigation links with these prefixes.
    static func isSynthesizedPrintedLink(_ annotation: PDFAnnotation) -> Bool {
        guard annotation.type == "Link", let name = annotation.value(forAnnotationKey: .name) as? String else { return false }
        return name.hasPrefix("archivesuite-note-") || name.hasPrefix("archivesuite-navigation-")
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
