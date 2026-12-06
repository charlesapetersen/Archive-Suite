import PDFKit
import SwiftUI

/// Resolve the annotation in the original document. The one-page PDFKit display copies
/// cannot resolve destinations on another page.
struct InternalPDFDestination {
    let pageIndex: Int
    let point: CGPoint

    init?(_ annotation: PDFAnnotation, in document: PDFDocument) {
        guard annotation.type == "Link", annotation.shouldDisplay,
              annotation.action == nil || annotation.action is PDFActionGoTo,
              let destination = (annotation.action as? PDFActionGoTo)?.destination ?? annotation.destination,
              let resolved = Self(destination, in: document) else { return nil }
        self = resolved
    }

    init?(_ destination: PDFDestination, in document: PDFDocument) {
        guard let target = destination.page, target.document === document else { return nil }
        let index = document.index(for: target)
        guard (0..<document.pageCount).contains(index) else { return nil }
        pageIndex = index
        point = destination.point
    }
}

extension DocumentViewerModel {
    struct PageLink: Identifiable {
        let source: PDFPage
        let pane: Pane
        let ordinal: Int
        let annotationBounds: CGRect
        let targetLabel: String
        let destination: InternalPDFDestination

        var id: Int { pane == .left ? ordinal : -ordinal }

        var title: String {
            let text = source.selection(for: annotationBounds)?.string?.split(whereSeparator: \.isWhitespace)
                .joined(separator: " ") ?? ""
            // PDFKit can include the sentence’s full stop in the link’s padded hit area.
            let marker = text.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let label = marker.isEmpty ? "Link \(ordinal)" : String(marker.prefix(60))
            return "\(label) — \(targetLabel)"
        }
    }

    var bookmarkRoot: PDFOutline? {
        guard let root = current?.outlineRoot, root.numberOfChildren > 0 else { return nil }
        return root
    }

    func followPDFBookmark(_ bookmark: PDFOutline) {
        guard let current,
              let destination = (bookmark.action as? PDFActionGoTo)?.destination ?? bookmark.destination,
              let resolved = InternalPDFDestination(destination, in: current) else { return }
        jumpToPDFDestination(index: resolved.pageIndex, point: resolved.point, leaving: linkPlace())
    }

    var pageLinks: [PageLink] {
        guard !showingAllPages, let current else { return [] }
        return links(from: displayedImagePage, in: .left, document: current)
            + links(from: textPage, in: .right, document: current)
    }

    private func links(from page: PDFPage?, in pane: Pane, document: PDFDocument) -> [PageLink] {
        guard let page, page.document === document else { return [] }
        let crop = page.bounds(for: .cropBox)
        let valid = page.annotations.compactMap { annotation -> (CGRect, InternalPDFDestination)? in
            let bounds = annotation.bounds.intersection(crop)
            guard !bounds.isEmpty, let destination = InternalPDFDestination(annotation, in: document) else { return nil }
            return (bounds, destination)
        }
        let sourceIndex = document.index(for: page)
        return valid.enumerated().map { index, link in
            let target = link.1.pageIndex
            let pageNumber = pagePairs.pair(ofPageIndex: target) + 1
            let targetLabel: String
            if target == sourceIndex {
                targetLabel = "This Page"
            } else if pagePairs.isImagePage(target) {
                targetLabel = "Page \(pageNumber)"
            } else {
                targetLabel = "OCR Text on Page \(pageNumber)"
            }
            return PageLink(source: page, pane: pane, ordinal: index + 1, annotationBounds: link.0,
                            targetLabel: targetLabel, destination: link.1)
        }
    }
}

struct PDFPageLinkButtons: View {
    @ObservedObject var model: DocumentViewerModel

    var body: some View {
        ForEach(model.pageLinks) { link in
            Button(link.title) {
                model.followPDFLink(from: link.source, pane: link.pane,
                                    to: link.destination.pageIndex, point: link.destination.point)
            }
        }
    }
}


struct PDFBookmarkButtons: View {
    let parent: PDFOutline
    let model: DocumentViewerModel

    var body: some View {
        ForEach(0..<parent.numberOfChildren, id: \.self) { index in
            if let entry = parent.child(at: index), let title = entry.label, !title.isEmpty {
                if entry.numberOfChildren > 0 {
                    Menu(title) {
                        if entry.destination != nil || entry.action is PDFActionGoTo {
                            Button("Go to \(title)") { model.followPDFBookmark(entry) }
                            Divider()
                        }
                        PDFBookmarkButtons(parent: entry, model: model)
                    }
                } else if entry.destination != nil || entry.action is PDFActionGoTo {
                    Button(title) { model.followPDFBookmark(entry) }
                }
            }
        }
    }
}
