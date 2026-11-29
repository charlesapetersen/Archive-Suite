// W40.reader-prose-more. Survey isolated selections from scratch PDFs in PDFKit order.
import AppKit
import ArchiveCore
import PDFKit

struct ReviewPage: Codable {
    let id: String
    let path: String
    let pageIndex: Int
    let sourceIndex: Int
    let sourceNumber: Int
    let pane: String
    let kind: String?
    let raw: String
    let rows: [Row]
    let boxes: [[CGFloat]]
    let geometry: Bool
    let labels: [String]
    let guardOK: Bool
    let text: String?
}

private func layoutLines(_ selection: PDFSelection, page: PDFPage, index: Int) -> [CopyTextLine] {
    selection.selectionsByLine().compactMap { line in
        guard line.pages.first === page, let text = line.string else { return nil }
        return CopyTextLine(text: text, box: line.bounds(for: page), page: index)
    }
}

private func displayBox(_ rect: CGRect, on page: PDFPage) -> [CGFloat] {
    let crop = page.bounds(for: .cropBox)
    guard crop.width > 0, crop.height > 0 else { return [] }
    let rotation = (page.rotation % 360 + 360) % 360
    let corners = [rect.minX, rect.maxX].flatMap { px in
        [rect.minY, rect.maxY].map { py -> CGPoint in
            let x = min(max((px - crop.minX) / crop.width, 0), 1)
            let y = min(max((py - crop.minY) / crop.height, 0), 1)
            switch rotation {
            case 90: return CGPoint(x: y, y: x)
            case 180: return CGPoint(x: 1 - x, y: y)
            case 270: return CGPoint(x: 1 - y, y: 1 - x)
            default: return CGPoint(x: x, y: 1 - y)
            }
        }
    }
    guard let x = corners.map(\.x).min(), let right = corners.map(\.x).max(), right > x,
          let y = corners.map(\.y).min(), let bottom = corners.map(\.y).max(), bottom > y
    else { return [] }
    return [x, y, right - x, bottom - y]
}

private func reviewPage(path: String, doc: PDFDocument, index: Int, source: Int, number: Int,
                        role: PDFPageRole, kind: OCRPageKind?) -> ReviewPage? {
    guard let page = doc.page(at: index),
          let whole = page.selection(for: page.bounds(for: .cropBox)) else { return nil }

    // For the printed OCR pane, reproduce a selection of the transcription body where the header
    // parser's body matches a continuous range. Do not pass the metadata through as source prose.
    let selection: PDFSelection
    if role == .text {
        let parsed = PDFHeaderParser.parse(page)
        let body = parsed.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = (page.string ?? "") as NSString
        let range = raw.range(of: body, options: [.literal, .backwards])
        guard parsed.header != nil, body != (raw as String).trimmingCharacters(in: .whitespacesAndNewlines),
              !body.isEmpty, range.location != NSNotFound,
              let selected = page.selection(for: range) else { return nil }
        selection = selected
    } else {
        selection = whole
    }
    guard let raw = selection.string, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    let selectedLines = layoutLines(selection, page: page, index: index)
    let rows = CopyTextCleaner.layoutRows(selectedLines)
    let spacing = CopyTextCleaner.lineSpacing(layoutLines(whole, page: page, index: index))
    let pageSpacing = spacing.map { [index: $0] } ?? [:]
    let units = CopyTextCleaner.structure(rows, columns: true, pageSpacing: pageSpacing)
    let labels = units.flatMap { unit in [label(unit.kind)] + Array(repeating: "C", count: unit.lines.count - 1) }
    let geometry = !rows.isEmpty && words(rows.map(\.text).joined(separator: "\n")) == words(raw)
        && labels.count == rows.count
    let text = geometry ? CopyTextCleaner.assemble(units, raw: raw, options: .init()) : nil
    precondition(text == nil || text == CopyTextCleaner.clean(raw, lines: selectedLines, pageSpacing: pageSpacing))
    return ReviewPage(id: "\(path)#page=\(index + 1)", path: path, pageIndex: index, sourceIndex: source,
                      sourceNumber: number, pane: role.rawValue, kind: kind?.rawValue, raw: raw,
                      rows: rows.map { Row(t: $0.text, x: $0.box.minX, y: $0.box.minY, w: $0.box.width, h: $0.box.height) },
                      boxes: rows.map { displayBox($0.box, on: page) }, geometry: geometry,
                      labels: labels, guardOK: text != nil, text: text)
}

func survey(_ list: String, _ out: String) {
    let paths = readLines(list)
    guard !paths.isEmpty, Set(paths).count == paths.count else { fail("expected unique PDF paths") }
    let outURL = URL(fileURLWithPath: out)
    guard FileManager.default.createFile(atPath: out, contents: nil),
          let output = try? FileHandle(forWritingTo: outURL) else { fail("cannot create survey output") }
    let encoder = JSONEncoder()
    var readPages = 0
    for (i, path) in paths.enumerated() {
        autoreleasepool {
            guard let doc = PDFDocument(url: URL(fileURLWithPath: path)) else { return }
            let roles = PDFPageRole.roles(of: doc)
            let carrier = doc.documentRef.flatMap(PDFHeaderCarrier.pages(of:))
            let headers = carrier?.count == roles.count ? carrier : nil
            var source = 0
            var number = 0
            for (index, role) in roles.enumerated() {
                if role != .text {
                    source = index
                    number += 1
                }
                let headerIndex = role == .image && index + 1 < roles.count && roles[index + 1] == .text
                    ? index + 1 : index
                let kind: OCRPageKind?
                switch roles[headerIndex] {
                case .text: kind = doc.page(at: headerIndex).flatMap { PDFHeaderParser.parse($0).header?.kind }
                case .searchable: kind = headers?[headerIndex].flatMap { PDFHeaderParser.parse($0).header?.kind }
                case .image: kind = nil
                }
                guard let record = reviewPage(path: path, doc: doc, index: index, source: source,
                                              number: number, role: role, kind: kind) else { continue }
                var bytes = try! encoder.encode(record)
                bytes.append(0x0A)
                try! output.write(contentsOf: bytes)
                readPages += 1
            }
        }
        if (i + 1).isMultiple(of: 250) { print("surveyed \(i + 1) / \(paths.count) PDFs"); fflush(stdout) }
    }
    try! output.close()
    print("surveyed \(paths.count) PDFs, \(readPages) text selections")
}

func renderReview(_ manifest: String, _ dir: String) {
    let pages = readJSONL(manifest, ReviewPage.self)
    for (n, record) in pages.enumerated() {
        autoreleasepool {
            guard let doc = PDFDocument(url: URL(fileURLWithPath: record.path)),
                  let page = doc.page(at: record.pageIndex) else { fail("missing review page \(n + 1)") }
            renderPage(page, to: "\(dir)/\(n).png")
            if record.sourceIndex != record.pageIndex, let source = doc.page(at: record.sourceIndex) {
                renderPage(source, to: "\(dir)/\(n)-source.png")
            }
        }
    }
}

func recheckReview(_ manifest: String, _ output: String) {
    let pages = readJSONL(manifest, ReviewPage.self)
    let checked = pages.map { record in
        autoreleasepool {
            guard let doc = PDFDocument(url: URL(fileURLWithPath: record.path)),
                  let role = PDFPageRole(rawValue: record.pane),
                  let page = reviewPage(path: record.path, doc: doc, index: record.pageIndex,
                                        source: record.sourceIndex, number: record.sourceNumber,
                                        role: role, kind: record.kind.flatMap(OCRPageKind.init(rawValue:))),
                  page.raw == record.raw, page.rows == record.rows, page.boxes == record.boxes,
                  page.geometry == record.geometry else {
                fail("recheck changed the frozen selection")
            }
            return page
        }
    }
    writeJSONL(checked, output)
}

private func renderPage(_ page: PDFPage, to path: String) {
    let b = page.bounds(for: .cropBox)
    guard b.width > 0, b.height > 0 else { fail("empty crop box") }
    let scale = 1700 / max(b.width, b.height)
    let turned = page.rotation / 90 % 2 != 0
    let size = turned ? NSSize(width: b.height * scale, height: b.width * scale)
                      : NSSize(width: b.width * scale, height: b.height * scale)
    let image = page.thumbnail(of: size, for: .cropBox)
    guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { fail("could not render review page") }
    try! png.write(to: URL(fileURLWithPath: path))
}
