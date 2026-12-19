import ArchiveCore
import CryptoKit
import Foundation
import PDFKit
import ProcessorCore
import AppKit

/// Renders PDF pages to temporary JPEG files for use as OCR input.
struct PDFToImageConverter {

    /// True iff `url` is a PDF with more than one page. Drives the auto-route: a dropped multi-page
    /// PDF is an assembled document, so it goes through the re-OCR transform (render each page → OCR →
    /// one interleaved image/OCR-text PDF) rather than the image/tagging pipeline. Opening the document
    /// reads only its page tree, not page content, so this is cheap enough to call once per input at
    /// run start. A non-PDF, an unreadable PDF, or a single-page PDF returns false.
    static func isMultiPagePDF(_ url: URL) -> Bool {
        multiPagePDFPageCount(url) != nil
    }

    /// The page count of an input `isMultiPagePDF` routes to re-OCR, else nil. Cost estimates need it
    /// because that transform makes one direct model call per page, not one per file.
    static func multiPagePDFPageCount(_ url: URL) -> Int? {
        CloudDrivePolicy.withLocalFile(url) {
            guard url.pathExtension.lowercased() == "pdf",
                  let document = PDFDocument(url: url), document.pageCount > 1 else { return nil }
            return document.pageCount
        }
    }

    /// If the URL points to a PDF, render its first page to a temporary JPEG and return
    /// the temp file URL. For non-PDF files, returns the original URL unchanged.
    static func imageURL(for url: URL) -> URL {
        guard url.pathExtension.lowercased() == "pdf" else { return url }
        guard let jpegURL = renderFirstPage(of: url) else { return url }
        return jpegURL
    }

    /// Render the first page of a PDF to a JPEG file in the temp directory.
    /// Returns the URL of the temporary JPEG, or nil on failure.
    private static func renderFirstPage(of pdfURL: URL) -> URL? {
        CloudDrivePolicy.withLocalFile(pdfURL) {
            guard let document = PDFDocument(url: pdfURL),
                  let page = document.page(at: 0) else { return nil }
            return renderPageToJPEG(page)
        }
    }

    struct RenderedPDFPages {
        let imageURLs: [URL]
        let splitPlan: PDFSpreadSplitPlan?
    }

    /// Render EVERY page of a PDF to a temporary JPEG, preserving page order. Used by the
    /// "re-OCR multi-page PDF" mode, which OCRs each page image then rebuilds an alternating
    /// image / OCR-text PDF. Returns nil if the PDF can't be opened or has no pages, and nil
    /// (fail-loud — never a partial set) if ANY page fails to render, so the caller can't
    /// silently drop an archival page in this no-undo output path. The caller owns the returned
    /// temp files and must delete them.
    static func renderAllPages(of pdfURL: URL) -> [URL]? {
        renderAllPages(of: pdfURL, facingSpreadOrder: nil)?.imageURLs
    }

    /// Renders every page of a PDF to temporary JPEGs, optionally pre-splitting genuine 2-up
    /// facing-page spreads into single pages in `facingSpreadOrder` while leaving portrait pages
    /// and non-spread landscape pages whole. Never modifies `pdfURL` in place.
    static func renderAllPages(of pdfURL: URL, facingSpreadOrder: FacingSpread.Order?) -> RenderedPDFPages? {
        renderAllPages(of: pdfURL, facingSpreadOrder: facingSpreadOrder, approvedSplitPages: nil)
    }

    /// Detects 2-up facing-page spreads in `pdfURL` without writing any temporary files, returning
    /// each candidate spread's zero-based source page index and proposed crop so the caller can present
    /// a Keep Whole proposal before splitting (S-308). Each page's render is released before the next is
    /// drawn, and none is kept: the proposal draws its own preview with `renderPage(at:of:)` when it is
    /// shown, so a long book never holds every spread's bitmap at once (S-350).
    static func detectPDFSpreads(
        in pdfURL: URL,
        order: FacingSpread.Order
    ) -> [(sourcePageIndex: Int, crop: PreservationCopy.FacingPage)]? {
        CloudDrivePolicy.withLocalFile(pdfURL) {
            guard let document = PDFDocument(url: pdfURL) else { return nil }
            let count = document.pageCount
            guard count > 0 else { return nil }
            var detected: [(sourcePageIndex: Int, crop: PreservationCopy.FacingPage)] = []
            for i in 0..<count {
                let found: (drawn: Bool, crop: PreservationCopy.FacingPage?) = autoreleasepool {
                    guard let page = document.page(at: i), let cgImage = renderPageImage(page) else {
                        return (false, nil)
                    }
                    return (true, FacingSpread.detectPDFSpread(in: cgImage, quarterTurns: 0, order: order))
                }
                guard found.drawn else { return nil }
                if let crop = found.crop { detected.append((sourcePageIndex: i, crop: crop)) }
            }
            return detected
        }
    }

    /// One page of `pdfURL` drawn upright, as `detectPDFSpreads` saw it, for a spread proposal's preview.
    static func renderPage(at index: Int, of pdfURL: URL) -> CGImage? {
        CloudDrivePolicy.withLocalFile(pdfURL) {
            autoreleasepool { PDFDocument(url: pdfURL)?.page(at: index).flatMap(renderPageImage) }
        }
    }

    /// Renders every page of a PDF to temporary JPEGs, optionally pre-splitting genuine 2-up
    /// facing-page spreads into single pages in `facingSpreadOrder` while leaving portrait pages,
    /// non-spread landscape pages, and any page omitted from `approvedSplitPages` whole.
    /// When `approvedSplitPages` is nil, every detected spread is split. Never modifies `pdfURL` in place.
    static func renderAllPages(
        of pdfURL: URL,
        facingSpreadOrder: FacingSpread.Order?,
        approvedSplitPages: Set<Int>?
    ) -> RenderedPDFPages? {
        CloudDrivePolicy.withLocalFile(pdfURL) {
            guard let document = PDFDocument(url: pdfURL) else { return nil }
            let count = document.pageCount
            guard count > 0 else { return nil }

            guard let order = facingSpreadOrder else {
                var urls: [URL] = []
                urls.reserveCapacity(count)
                for i in 0..<count {
                    // One page's bitmap at a time (S-350).
                    let jpegURL: URL? = autoreleasepool { document.page(at: i).flatMap(renderPageToJPEG) }
                    guard let jpegURL else {
                        for u in urls { try? FileManager.default.removeItem(at: u) }
                        return nil
                    }
                    urls.append(jpegURL)
                }
                return RenderedPDFPages(imageURLs: urls, splitPlan: nil)
            }

            guard let fingerprint = sourceFingerprint(of: pdfURL) else { return nil }

            var urls: [URL] = []
            var mappings: [PDFSpreadSplitPlan.PageMapping] = []
            urls.reserveCapacity(count * 2)
            mappings.reserveCapacity(count * 2)

            func cleanup() {
                for u in urls { try? FileManager.default.removeItem(at: u) }
            }

            // Each page's render and halves are released before the next page is drawn (S-350).
            func renderOne(_ i: Int) -> Bool {
                guard let page = document.page(at: i), let cgImage = renderPageImage(page) else { return false }
                let mediaBox = page.bounds(for: .mediaBox)
                let cropBox = page.bounds(for: .cropBox)
                let rotation = page.rotation

                if approvedSplitPages?.contains(i) != false,
                   let firstCrop = FacingSpread.detectPDFSpread(in: cgImage, quarterTurns: 0, order: order) {
                    let crops = [firstCrop, firstCrop.opposite]
                    for crop in crops {
                        guard let half = FacingSpread.render(cgImage, crop: crop),
                              let jpegURL = writeJPEG(half) else { return false }
                        mappings.append(PDFSpreadSplitPlan.PageMapping(
                            destinationPageIndex: urls.count,
                            sourcePageIndex: i,
                            sourceRotation: rotation,
                            mediaBox: mediaBox,
                            cropBox: cropBox,
                            facingPage: crop
                        ))
                        urls.append(jpegURL)
                    }
                } else {
                    guard let jpegURL = writeJPEG(cgImage) else { return false }
                    mappings.append(PDFSpreadSplitPlan.PageMapping(
                        destinationPageIndex: urls.count,
                        sourcePageIndex: i,
                        sourceRotation: rotation,
                        mediaBox: mediaBox,
                        cropBox: cropBox,
                        facingPage: nil
                    ))
                    urls.append(jpegURL)
                }
                return true
            }
            for i in 0..<count {
                guard autoreleasepool(invoking: { renderOne(i) }) else {
                    cleanup()
                    return nil
                }
            }

            let plan = PDFSpreadSplitPlan(
                sourcePDFSHA256: fingerprint.sha256,
                sourceByteCount: fingerprint.byteCount,
                sourcePageCount: count,
                order: order,
                pages: mappings
            )
            guard plan.isValid else {
                cleanup()
                return nil
            }
            return RenderedPDFPages(imageURLs: urls, splitPlan: plan)
        }
    }

    private static func sourceFingerprint(of url: URL) -> (sha256: String, byteCount: Int64)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        var total: Int64 = 0
        do {
            while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                hasher.update(data: chunk)
                total += Int64(chunk.count)
            }
        } catch { return nil }
        guard total > 0 else { return nil }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return (hex, total)
    }

    /// Render one PDF page to a temporary JPEG in the temp directory.
    /// Returns the URL of the temporary JPEG, or nil on failure.
    private static func renderPageToJPEG(_ page: PDFPage) -> URL? {
        guard let cgImage = renderPageImage(page) else { return nil }
        return writeJPEG(cgImage)
    }

    private static func writeJPEG(_ cgImage: CGImage) -> URL? {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".jpg")

        guard let dest = CGImageDestinationCreateWithURL(
            tempURL as CFURL, "public.jpeg" as CFString, 1, nil
        ) else { return nil }

        CGImageDestinationAddImage(dest, cgImage, [
            kCGImageDestinationLossyCompressionQuality: 0.85
        ] as CFDictionary)

        guard CGImageDestinationFinalize(dest) else { return nil }
        return tempURL
    }

    /// One PDF page as the run's OCR sees it, before JPEG encoding: upright, at about 2x, the long edge clamped.
    /// The page-kind measure (W42.int-s3) classifies PDF pages from this.
    static func renderPageImage(_ page: PDFPage) -> CGImage? {
        // Size to the VISIBLE page — the media box is unrotated, so swap W/H when the page's /Rotate
        // is 90/270; otherwise a rotated scan renders with the wrong aspect and gets clipped.
        let pageRect = page.bounds(for: .mediaBox)
        let rotatedQuarter = abs(page.rotation) % 180 == 90
        let visW = rotatedQuarter ? pageRect.height : pageRect.width
        let visH = rotatedQuarter ? pageRect.width : pageRect.height
        guard visW > 0, visH > 0 else { return nil }

        // Render at ~2x for OCR quality, but clamp the long edge so an oversized page can't allocate a
        // multi-GB bitmap (matches the OCR pipeline's max dimension).
        let longEdge = max(visW, visH)
        let scale = min(2.0, CGFloat(ImageEncoding.maxOCRDimension) / longEdge)
        let width = max(1, Int(visW * scale))
        let height = max(1, Int(visH * scale))
        let pixelSize = CGSize(width: width, height: height)

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }

        // White background (JPEG has no alpha), then composite the rotation-aware page thumbnail —
        // `PDFPage.thumbnail(of:for:)` bakes in the page's /Rotate so content stays upright.
        context.setFillColor(CGColor.white)
        context.fill(CGRect(origin: .zero, size: pixelSize))
        let thumb = page.thumbnail(of: pixelSize, for: .mediaBox)
        guard let cgThumb = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        context.draw(cgThumb, in: CGRect(origin: .zero, size: pixelSize))

        return context.makeImage()
    }
}
