import AppKit
import ArchiveCore
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import ProcessorCore
import UniformTypeIdentifiers
import VisionOCRKit

// Scanned PDFs mode's facing-page spread splitting (W52.proc-pdf-spreads-and-resume; plan
// `execution-plans/scanned-pdf-mode.md` §4 Stage 5). A 2-up scan (two book pages photographed as one PDF page) is found
// with the same detector Archival Photos uses (`PDFToImageConverter.renderPageImage` + `FacingSpread.detectPDFSpread`,
// the steps of `PDFToImageConverter.detectPDFSpreads`), the user approves which to split, and the engine then works on a
// split copy: each approved spread drawn again and cut into its two pages in the chosen order, every other page copied
// from the source by qpdf as it is (same page object, streams and marks). The source is never changed.

/// The spreads a run splits, in the order the pages read.
struct ScannedPDFSpreadPlan: Codable, Equatable, Sendable {
    struct Spread: Codable, Equatable, Sendable {
        /// Zero-based page of the source.
        let sourcePageIndex: Int
        /// The cut, on the page as `PDFToImageConverter.renderPageImage` draws it; its side is the order's first page.
        let crop: FacingSpread.Crop
    }

    let order: FacingSpread.Order
    let spreads: [Spread]
    /// The SHA-256 of the file the spreads were found in; the split refuses a file that has changed since.
    var sourceSHA256: String? = nil

    var isEmpty: Bool { spreads.isEmpty }
    var pageIndices: [Int] { spreads.map(\.sourcePageIndex) }

    /// Only the spreads whose source page is in `approved`.
    func approving(_ approved: Set<Int>) -> ScannedPDFSpreadPlan {
        ScannedPDFSpreadPlan(order: order, spreads: spreads.filter { approved.contains($0.sourcePageIndex) },
                             sourceSHA256: sourceSHA256)
    }
}

enum ScannedPDFSpreads {
    enum Failure: LocalizedError {
        case unreadable
        case needsPassword
        case pageChanged(Int)
        case draw(Int)
        case check(String)

        var errorDescription: String? {
            switch self {
            case .unreadable: return "This file could not be opened as a PDF."
            case .needsPassword: return "This PDF is locked. Enter its password and try again."
            case .pageChanged(let page):
                return page == 0 ? "The file changed after its facing-page spreads were found; nothing was saved. Try again."
                    : "Page \(page) no longer looks as it did when its spread was found; nothing was saved."
            case .draw(let page): return "Page \(page) could not be drawn to split its facing pages; nothing was saved."
            case .check(let why): return "The split pages did not check out (\(why)); nothing was saved."
            }
        }
    }

    /// Every 2-up spread in `url`, a page at a time (only the cut is kept, never the drawing). Nil when the file will
    /// not open or stays locked.
    static func detect(in url: URL, password: String?, order: FacingSpread.Order,
                       isCancelled: () -> Bool = { false }) throws -> ScannedPDFSpreadPlan? {
        guard let doc = PDFDocument(url: url) else { return nil }
        if doc.isLocked, !doc.unlock(withPassword: password ?? "") { return nil }
        var spreads: [ScannedPDFSpreadPlan.Spread] = []
        for index in 0..<doc.pageCount {
            if isCancelled() { throw CancellationError() }
            let crop: FacingSpread.Crop? = autoreleasepool {
                guard let page = doc.page(at: index), let image = PDFToImageConverter.renderPageImage(page) else { return nil }
                return FacingSpread.detectPDFSpread(in: image, quarterTurns: 0, order: order)
            }
            if let crop { spreads.append(.init(sourcePageIndex: index, crop: crop)) }
        }
        let hash = spreads.isEmpty ? nil : try ScannedPDFCheckpointKey.hash(url, isCancelled: isCancelled).sha256
        return ScannedPDFSpreadPlan(order: order, spreads: spreads, sourceSHA256: hash)
    }

    static let workPrefix = "ScannedPDFSplit_NoBackup-"

    /// Deletes split copies a run that never finished left in the temporary folder (they may hold a locked PDF's
    /// pages unlocked). Call only when no run is going.
    static func removeLeftoverWork() {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        for name in (try? fm.contentsOfDirectory(atPath: tmp.path)) ?? [] where name.hasPrefix(workPrefix) {
            try? fm.removeItem(at: tmp.appendingPathComponent(name))
        }
    }

    /// The spread's page as the detector saw it, for the review sheet.
    static func preview(in url: URL, password: String?, pageIndex: Int) -> CGImage? {
        guard let doc = PDFDocument(url: url) else { return nil }
        if doc.isLocked, !doc.unlock(withPassword: password ?? "") { return nil }
        return doc.page(at: pageIndex).flatMap(PDFToImageConverter.renderPageImage)
    }

    /// The resolution a spread is drawn again at: its images' own (the rebuild's), kept between 150 and 400 dpi.
    static func drawDPI(of page: PDFPage) -> Double {
        min(max(CompressedDocument.rebuildDPI(of: page), 150), 400)
    }

    /// Writes the split copy of `source` to `output` and returns its page count (the source's plus one a spread).
    /// The approved spreads are drawn again at `drawDPI`, cut along their seam and stored as JPEG pages the size of
    /// their half of the sheet; every other page is spliced in by qpdf from the source itself, so it keeps its own
    /// streams, text and marks (the source is qpdf's main input: its outline and labels carry over). The result is
    /// unencrypted. Checked on read-back: every kept page with its size, turn and text, every half where it belongs.
    /// A split page is drawn whole-sheet (its media box), as the rebuild draws every page; its marks are not drawn.
    @discardableResult
    static func writeSplitCopy(of source: URL, password: String?, plan: ScannedPDFSpreadPlan, to output: URL,
                               work: URL, control: RunControl) throws -> Int {
        guard let qpdf = CompressedPage.qpdf else { throw Failure.check("qpdf is not available") }
        // qpdf reads a password file's first line only (see step 2), so refuse one with a line break before any work.
        if let password, password.contains(where: \.isNewline) {
            throw Failure.check("its password contains a line break, which the page splitter cannot pass on")
        }
        guard let doc = PDFDocument(url: source) else { throw Failure.unreadable }
        if doc.isLocked, !doc.unlock(withPassword: password ?? "") { throw Failure.needsPassword }
        let count = doc.pageCount
        let spreads = Dictionary(plan.spreads.map { ($0.sourcePageIndex, $0) }, uniquingKeysWith: { a, _ in a })
        guard !spreads.isEmpty, spreads.keys.allSatisfy({ (0..<count).contains($0) }) else {
            throw Failure.check("a spread is not one of the file's pages")
        }
        if let pinned = plan.sourceSHA256,
           try ScannedPDFCheckpointKey.hash(source, isCancelled: { control.isCancelled }).sha256 != pinned {
            throw Failure.pageChanged(0)
        }

        // 1. The halves, two pages a spread in reading order, in one PDF.
        let halves = work.appendingPathComponent("halves.pdf")
        var firstHalf: [Int: Int] = [:]  // source index → 1-based page of `halves` holding its first half
        var halfSizes: [CGSize] = []
        guard let consumer = CGDataConsumer(url: halves as CFURL),
              let context = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            throw Failure.check("the split pages could not be written")
        }
        for index in spreads.keys.sorted() {
            if control.isCancelled { context.closePDF(); throw CancellationError() }
            let spread = spreads[index]!
            try autoreleasepool {
                guard let page = doc.page(at: index) else { throw Failure.draw(index + 1) }
                // The detector's own drawing, to prove the page still matches the approved cut.
                guard let seen = PDFToImageConverter.renderPageImage(page) else { throw Failure.draw(index + 1) }
                guard seen.width == spread.crop.width, seen.height == spread.crop.height else {
                    throw Failure.pageChanged(index + 1)
                }
                guard let drawn = draw(page, dpi: drawDPI(of: page)) else { throw Failure.draw(index + 1) }
                // Points a pixel, from the size actually drawn (the long-edge cap can lower the resolution asked for).
                let sheet = visibleSize(of: page)
                let pointsPerPixel = Double(sheet.width) / Double(drawn.width)
                let scale = Double(drawn.width) / Double(seen.width)
                let cut = FacingSpread.Crop(width: drawn.width, height: drawn.height, quarterTurns: 0,
                                            top: clamp(Int((Double(spread.crop.top) * scale).rounded()), drawn.width),
                                            bottom: clamp(Int((Double(spread.crop.bottom) * scale).rounded()), drawn.width),
                                            side: plan.order.first)
                firstHalf[index] = halfSizes.count + 1
                for side in [cut, cut.opposite] {
                    guard let half = FacingSpread.render(drawn, crop: side), let jpeg = jpegImage(half) else {
                        throw Failure.draw(index + 1)
                    }
                    var box = CGRect(x: 0, y: 0, width: Double(half.width) * pointsPerPixel,
                                     height: Double(half.height) * pointsPerPixel)
                    context.beginPage(mediaBox: &box)
                    context.interpolationQuality = .high
                    context.draw(jpeg, in: box)
                    context.endPage()
                    halfSizes.append(box.size)
                }
            }
        }
        context.closePDF()

        // 2. qpdf: the source as main input (`.`), its unsplit runs as they are, each spread's two halves in its place.
        var selection: [String] = []
        var run: ClosedRange<Int>?
        func flush() {
            if let r = run { selection += [".", "\(r.lowerBound + 1)-\(r.upperBound + 1)"] }
            run = nil
        }
        for index in 0..<count {
            if let first = firstHalf[index] {
                flush()
                selection += [halves.path, "\(first)-\(first + 1)"]
            } else if let r = run, r.upperBound == index - 1 {
                run = r.lowerBound...index
            } else {
                flush()
                run = index...index
            }
        }
        flush()
        var arguments = [source.path]
        // The password goes in a private file (`--password-file`, as `JBIG2` does), never on a command line another
        // process can read. qpdf reads only that file's first line, so a password holding a line break (which the
        // single-line password field cannot take) was refused by name above rather than cut short (S-346).
        let passwordFile = work.appendingPathComponent("qpdf-password")
        if let password, !password.isEmpty {
            guard FileManager.default.createFile(atPath: passwordFile.path, contents: Data(password.utf8),
                                                 attributes: [.posixPermissions: 0o600]) else {
                throw Failure.check("qpdf's password could not be written")
            }
            arguments.append("--password-file=" + passwordFile.path)
        }
        defer { try? FileManager.default.removeItem(at: passwordFile) }
        arguments += ["--decrypt", "--pages"] + selection + ["--", output.path]
        let budget = PDFChildBudget(seconds: PDFChildBudget.secondsPerPage * Double(max(count, 1)),
                                    isCancelled: { control.isCancelled })
        let process = Process()
        process.executableURL = qpdf
        process.arguments = arguments
        let message: Data
        do {
            // Adopted on `control`, so Cancel or a quit stops qpdf at once rather than at the budget's next poll (S-341).
            message = try budget.capture(process, adoptingOn: control).err
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Failure.check(error.localizedDescription)
        }
        // Exit 3 is qpdf's "written with warnings"; the read-back below judges the result.
        guard process.terminationReason == .exit, [0, 3].contains(process.terminationStatus) else {
            let text = String(decoding: message, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure.check("qpdf: " + (text.isEmpty ? "exit \(process.terminationStatus)" : String(text.prefix(300))))
        }

        // 3. Read back.
        guard let made = PDFDocument(url: output), !made.isLocked else { throw Failure.check("the split copy does not open") }
        let expected = count + spreads.count
        guard made.pageCount == expected else {
            throw Failure.check("it has \(made.pageCount) pages, not \(expected)")
        }
        var at = 0
        for index in 0..<count {
            if control.isCancelled { throw CancellationError() }
            try autoreleasepool {
                if let first = firstHalf[index] {
                    for k in 0..<2 {
                        guard let page = made.page(at: at + k) else { throw Failure.check("page \(at + k + 1) is missing") }
                        let box = page.bounds(for: .mediaBox).size
                        let want = halfSizes[first - 1 + k]
                        guard abs(box.width - want.width) < 0.5, abs(box.height - want.height) < 0.5 else {
                            throw Failure.check("page \(at + k + 1) is not the half it should be")
                        }
                    }
                    at += 2
                } else {
                    guard let old = doc.page(at: index), let new = made.page(at: at),
                          // Within one part in 10^9: Quartz reads one written real to different doubles by the
                          // byte after it (`636.05]` against qpdf's `636.05 ]`; W49.storage-pilot, S-346).
                          ReOCRPreservationCheck.sameRect(new.bounds(for: .mediaBox), old.bounds(for: .mediaBox)),
                          ReOCRPreservationCheck.sameRect(new.bounds(for: .cropBox), old.bounds(for: .cropBox)),
                          new.rotation == old.rotation, (new.string ?? "") == (old.string ?? ""),
                          new.annotations.count == old.annotations.count else {
                        throw Failure.check("page \(index + 1) did not carry over as it was")
                    }
                    at += 1
                }
            }
        }
        return expected
    }

    /// The media box's size as the page shows it (width and height swapped for a quarter turn).
    static func visibleSize(of page: PDFPage) -> CGSize {
        let box = page.bounds(for: .mediaBox)
        return abs(page.rotation) % 180 == 90 ? CGSize(width: box.height, height: box.width) : box.size
    }

    /// The page's own content upright (its turn applied) on white, in colour, at `dpi`, the long edge held to 12,000
    /// pixels. Drawn as the rebuild draws (`CGContext.drawPDFPage`), so highlights, notes, links and form fields are not
    /// burnt into the pixels.
    static func draw(_ page: PDFPage, dpi: Double) -> CGImage? {
        let visible = visibleSize(of: page)
        let visW = visible.width, visH = visible.height
        guard visW > 0, visH > 0, let cgPage = page.pageRef else { return nil }
        let scale = min(dpi / 72, 12_000 / max(visW, visH))
        let width = max(1, Int((visW * scale).rounded())), height = max(1, Int((visH * scale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(width) / visW, y: CGFloat(height) / visH)
        context.concatenate(cgPage.getDrawingTransform(.mediaBox, rect: CGRect(origin: .zero, size: visible),
                                                       rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(cgPage)
        return context.makeImage()
    }

    /// `image` as a JPEG-backed image, so the PDF stores the JPEG bytes as they are rather than raw pixels.
    private static func jpegImage(_ image: CGImage) -> CGImage? {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(writer),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func clamp(_ x: Int, _ width: Int) -> Int { min(max(x, 1), width - 1) }
}
