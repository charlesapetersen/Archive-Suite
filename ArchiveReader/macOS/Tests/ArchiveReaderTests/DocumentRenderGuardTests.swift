// DocumentRenderGuardTests.swift — headless "did it actually render?" guards.
//
// These exercise the same rendering path the Reader uses to show archival documents
// (ArchiveCore's `PDFThumbnailer`, which draws a PDF page to a bitmap) and assert on the
// *pixels*, not the accessibility tree. They guard the shared 2-page PDF SPEC — page 0 = the
// scanned image, page 1 = the OCR text layer — which is the one contract that is genuinely
// dangerous to get wrong and which no `app.staticTexts[...].exists` assertion can protect:
// a document viewer that renders a blank grey rectangle passes every accessibility check.
//
// All headless: no app launch, no XCUITest runner, no TCC/Accessibility/automation prompt —
// so this runs in the autonomous health-gate, unlike the XCUITest bundles.

import XCTest
import SwiftUI
import PDFKit
import AppKit
import CoreGraphics
import ArchiveCore
@testable import ArchiveReader

final class DocumentRenderGuardTests: XCTestCase {

    @MainActor
    func testVerifiedPreservationRasterAndSelectedPDFPageRender() async throws {
        let raster = try XCTUnwrap(RenderProbe.jpegData(from: solidCGImage(gray: 0.75, topHalfGray: 0.20)))
        let fixture = try makeTwoPagePDF()
        let sourcePDF = try Data(contentsOf: fixture)
        let original = try XCTUnwrap(PDFDocument(data: sourcePDF))
        let second = try XCTUnwrap(original.page(at: 1))
        let cases: [(Data, PreservationCopy.Format, Int)] = [(raster, .jpeg, 0), (sourcePDF, .pdf, 1)]
        for (bytes, format, index) in cases {
            let page = try XCTUnwrap(PreservationOriginalPage.make(bytes: bytes, format: format, index: index))
            if format == .pdf { XCTAssertEqual(page.string, second.string) }
            let document = PDFDocument()
            document.insert(page, at: 0)
            let dir = makeTempDir("preservation-render")
            let path = dir.appendingPathComponent("page.pdf")
            XCTAssertTrue(document.write(to: path))
            let thumbnailer = PDFThumbnailer(cacheDirectory: dir)
            let rendered = await thumbnailer.png(fileURL: path, page: 1, linkKey: format.rawValue, mtime: Date())
            let png = try XCTUnwrap(rendered)
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = "preservation-\(format.rawValue).png"
            attachment.lifetime = .keepAlways
            add(attachment)
            let cg = try XCTUnwrap(RenderProbe.cgImage(fromPNG: png))
            _ = assertRendersNonBlank(cg, "preservation \(format.rawValue)")
        }
    }

    // MARK: copied Reader page links carry pixels end to end

    @MainActor
    func testDocumentViewerPageLinkEmbedsANonBlankThumbnail() async throws {
        let pdf = try makeTwoPagePDF()
        let root = pdf.deletingLastPathComponent()
        let model = DocumentViewerModel(
            persists: false,
            thumbnailer: PDFThumbnailer(cacheDirectory: makeTempDir("page-link-thumbs"))
        )
        model.load(DocumentSelection(filePaths: [pdf.path]))
        let target = ArchiveLinkTarget(
            rootPath: root.path,
            marker: RootMarker(guid: UUID(), name: "scratch", kind: .reader, createdAt: Date()),
            mainRootPath: root.path
        )

        let generatedItem = await model.archivePageLink(target: target)
        let item = try XCTUnwrap(generatedItem)
        let payloadData = try XCTUnwrap(item.data(forType: NSPasteboard.PasteboardType(ArchiveLinkUTI.type)))
        let payload = try JSONDecoder().decode(ArchiveLinkPayload.self, from: payloadData)
        let base64 = try XCTUnwrap(payload.entries.first?.thumbPNGBase64,
                                   "the production document-viewer link lost its thumbnail")
        let png = try XCTUnwrap(Data(base64Encoded: base64), "thumbnail base64 did not decode")
        writeRenderArtifact(png, named: "w9-b4-document-page-link.png")

        let cg = try XCTUnwrap(RenderProbe.cgImage(fromPNG: png))
        let stats = try XCTUnwrap(assertRendersNonBlank(cg, "document-viewer page-link thumbnail"))
        XCTAssertGreaterThan(stats.nonWhiteFraction, 0.10,
                             "the rich page-link thumbnail is blank despite an inky source page")
    }

    // MARK: page-0 image page renders (the core SPEC guard)

    func testScanImagePageRendersNonBlank() async throws {
        let pdf = try makeTwoPagePDF()
        let thumbnailer = PDFThumbnailer(cacheDirectory: makeTempDir("thumbs"))

        // page: 1 (1-based) == page index 0 == the scanned image page in the 2-page SPEC.
        let rendered = await thumbnailer.png(fileURL: pdf, page: 1,
                                             linkKey: "archivereader://test/two-page", mtime: Date())
        let png = try XCTUnwrap(
            rendered,
            "PDFThumbnailer returned nil for the image page — the render pipeline degraded"
        )
        writeRenderArtifact(png, named: "scan-image-page.png")

        let cg = try XCTUnwrap(RenderProbe.cgImage(fromPNG: png), "thumbnail PNG did not decode")
        let stats = try XCTUnwrap(assertRendersNonBlank(cg, "scan image page (page 0)"))
        // A scanned page fills most of the frame — demand substantial ink, not just a stray pixel.
        XCTAssertGreaterThan(stats.nonWhiteFraction, 0.10,
                             "image page has almost no ink (\(stats.nonWhiteFraction)) — likely a blank/failed render")
    }

    func testLandscapeScanRendersBesidePortraitTextPage() async throws {
        let scan = CGRect(x: 0, y: 0, width: 792, height: 396)
        let pdf = try makeTwoPagePDF(scanRect: scan)
        let thumbnailer = PDFThumbnailer(cacheDirectory: makeTempDir("landscape-thumbs"))
        let linkKey = "archivereader://test/landscape-pair"
        let image = await thumbnailer.png(fileURL: pdf, page: 1, linkKey: linkKey, mtime: Date())
        let text = await thumbnailer.png(fileURL: pdf, page: 2, linkKey: linkKey, mtime: Date())
        let scanPNG = try XCTUnwrap(image)
        let scanPixels = try XCTUnwrap(RenderProbe.cgImage(fromPNG: scanPNG))
        let textPixels = try XCTUnwrap(RenderProbe.cgImage(fromPNG: XCTUnwrap(text)))

        writeRenderArtifact(scanPNG, named: "landscape-scan-page.png")
        _ = assertRendersNonBlank(scanPixels, "landscape scan")
        XCTAssertEqual(Double(scanPixels.width) / Double(scanPixels.height), 2, accuracy: 0.01)
        _ = assertRendersNonBlank(textPixels, "portrait OCR page")
        XCTAssertGreaterThan(textPixels.height, textPixels.width)
    }

    // MARK: page-1 OCR text page renders

    func testOCRTextPageRendersNonBlank() async throws {
        let pdf = try makeTwoPagePDF()
        let thumbnailer = PDFThumbnailer(cacheDirectory: makeTempDir("thumbs"))

        let rendered = await thumbnailer.png(fileURL: pdf, page: 2,
                                             linkKey: "archivereader://test/two-page", mtime: Date())
        let png = try XCTUnwrap(rendered)
        writeRenderArtifact(png, named: "ocr-text-page.png")
        let cg = try XCTUnwrap(RenderProbe.cgImage(fromPNG: png))
        let stats = try XCTUnwrap(assertRendersNonBlank(cg, "OCR text page (page 1)"))
        // A full page of OCR text carries substantial ink — lock in a margin well clear of the
        // 0.01 blank threshold so system-font metric / font-smoothing differences (e.g. a
        // headless AppleFontSmoothing=0 gate) can't spuriously flip the guard.
        XCTAssertGreaterThan(stats.nonWhiteFraction, 0.03,
                             "OCR text page has too little ink (\(stats.nonWhiteFraction)) — fixture or render regressed")
    }

    // MARK: linked JPEG partner renders and the selected source sticks per document

    @MainActor
    func testLinkedJPEGPartnerRendersAndPreferenceRestores() throws {
        let parent = makeTempDir("jpeg-partner")
        let mainRoot = parent.appendingPathComponent("Documents", isDirectory: true)
        let jpegRoot = parent.appendingPathComponent("Originals", isDirectory: true)
        try FileManager.default.createDirectory(at: mainRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: jpegRoot, withIntermediateDirectories: true)
        let sourcePDF = try makeTwoPagePDF()
        let pdf = mainRoot.appendingPathComponent("two-page.pdf")
        try FileManager.default.copyItem(at: sourcePDF, to: pdf)
        let jpeg = jpegRoot.appendingPathComponent("two-page.jpg")
        let jpegData = try XCTUnwrap(RenderProbe.jpegData(from: solidCGImage(gray: 0.35, topHalfGray: 0.05)))
        try jpegData.write(to: jpeg)

        let marker = RootMarker(guid: UUID(), name: "scratch", kind: .reader, createdAt: Date())
        let fingerprint = CorpusFileFingerprint(mtime: 1, ctime: 1, size: Int64(jpegData.count),
                                                inode: 1, isDataless: false)
        let candidate = JPEGPartnerCandidate(stem: "two-page", path: jpeg.path,
                                             collectionContext: "", fingerprint: fingerprint)
        let index = JPEGPartnerIndex(jpegRootPath: jpegRoot.path, candidates: [candidate],
                                     isClean: true, filesSeen: 1)
        let target = ArchiveLinkTarget(rootPath: parent.path, marker: marker, mainRootPath: mainRoot.path)
        let suiteName = ThrowawayDefaults.name("JPEGViewer-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { ThrowawayDefaults.discard(suiteName) }
        let preferences = DocumentImageSourcePreferences(defaults: defaults)

        let model = DocumentViewerModel(persists: true, imageSourcePreferences: preferences, thumbnailer: nil)
        model.updateArchiveContext(target: target, index: index)
        model.load(DocumentSelection(filePaths: [pdf.path]))
        XCTAssertTrue(model.hasJPEGPartner)
        XCTAssertFalse(model.isShowingJPEG)
        model.toggleImageSource()
        XCTAssertTrue(model.isShowingJPEG)
        let page = try XCTUnwrap(model.displayedImagePage)
        let image = page.thumbnail(of: CGSize(width: 240, height: 320), for: .mediaBox)
        var proposed = CGRect(origin: .zero, size: image.size)
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: &proposed, context: nil, hints: nil))
        let png = try XCTUnwrap(RenderProbe.pngData(from: cgImage))
        writeRenderArtifact(png, named: "jpeg-partner-viewer.png")
        let pixels = try XCTUnwrap(RenderProbe.cgImage(fromPNG: png))
        let stats = try XCTUnwrap(assertRendersNonBlank(pixels, "linked JPEG image page"))
        XCTAssertGreaterThan(stats.nonWhiteFraction, 0.1)

        let reopened = DocumentViewerModel(persists: true, imageSourcePreferences: preferences, thumbnailer: nil)
        reopened.updateArchiveContext(target: target, index: index)
        reopened.load(DocumentSelection(filePaths: [pdf.path]))
        XCTAssertTrue(reopened.isShowingJPEG, "the per-document JPEG preference should be restored")

        // A page link's pinned path remains authoritative even when a later scan sees duplicate stems.
        let collectionA = jpegRoot.appendingPathComponent("Collection A/two-page.jpg")
        let collectionB = jpegRoot.appendingPathComponent("Collection B/two-page.jpg")
        try FileManager.default.createDirectory(at: collectionA.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: collectionB.deletingLastPathComponent(), withIntermediateDirectories: true)
        try jpegData.write(to: collectionA)
        try jpegData.write(to: collectionB)
        let duplicateCandidates = [collectionA, collectionB].map { url in
            JPEGPartnerCandidate(stem: "two-page", path: url.path,
                                 collectionContext: url.deletingLastPathComponent().lastPathComponent,
                                 fingerprint: fingerprint)
        }
        let duplicateIndex = JPEGPartnerIndex(jpegRootPath: jpegRoot.path,
                                              candidates: duplicateCandidates, isClean: true, filesSeen: 2)
        let pinned = DocumentViewerModel(persists: false, thumbnailer: nil)
        pinned.updateArchiveContext(target: target, index: duplicateIndex)
        pinned.load(DocumentSelection(filePaths: [pdf.path],
                                      jpegRelativePath: "Originals/Collection B/two-page.jpg",
                                      pinsJPEGPartner: true))
        XCTAssertTrue(pinned.hasJPEGPartner,
                      "an exact partner in the durable link must survive a globally ambiguous stem")
    }

    // MARK: the guard actually discriminates (a guard that never fails is worthless)

    func testTrulyBlankPageIsFlaggedBlank() async throws {
        let pdf = try makeBlankPDF()
        let thumbnailer = PDFThumbnailer(cacheDirectory: makeTempDir("thumbs"))

        let rendered = await thumbnailer.png(fileURL: pdf, page: 1,
                                             linkKey: "archivereader://test/blank", mtime: Date())
        let png = try XCTUnwrap(rendered)
        let cg = try XCTUnwrap(RenderProbe.cgImage(fromPNG: png))
        let stats = PixelStats.from(cgImage: cg)
        XCTAssertTrue(stats.isEffectivelyBlank(),
                      "an all-white page must be flagged blank; nonWhite=\(stats.nonWhiteFraction)")
    }

    // MARK: a uniform field of ANY colour is blank (the "blank grey/black rectangle" gap)

    func testUniformFieldIsFlaggedBlankRegardlessOfColour() throws {
        // A viewer that degrades to a flat grey/black placeholder is 100% non-white yet drew
        // nothing meaningful. nonWhiteFraction alone can't catch it — luminanceSpread must.
        for gray in [0.0, 0.55, 1.0] {   // black, mid-grey, white
            let stats = PixelStats.from(cgImage: solidCGImage(gray: gray))
            XCTAssertTrue(stats.isEffectivelyBlank(),
                          "uniform field (gray=\(gray)) must be flagged blank; "
                          + "spread=\(stats.luminanceSpread) nonWhite=\(stats.nonWhiteFraction)")
        }
        // Control: a two-tone (high-contrast) image is NOT blank.
        let contrast = PixelStats.from(cgImage: solidCGImage(gray: 0.5, topHalfGray: 0.0))
        XCTAssertFalse(contrast.isEffectivelyBlank(),
                       "a high-contrast image must not be flagged blank; spread=\(contrast.luminanceSpread)")
    }

    // MARK: general SwiftUI-view render path (the reusable "see any view" tool)

    @MainActor
    func testSwiftUIViewRendersViaImageRenderer() throws {
        // A pure colour + shape view: deterministic, no font dependence.
        let view = ZStack {
            Color(red: 0.15, green: 0.35, blue: 0.75)
            Circle().fill(.white).frame(width: 60, height: 60)
        }
        let data = try XCTUnwrap(RenderProbe.pngData(from: view, size: CGSize(width: 200, height: 120)),
                                 "ImageRenderer produced no image")
        writeRenderArtifact(data, named: "swiftui-view.png")
        let cg = try XCTUnwrap(RenderProbe.cgImage(fromPNG: data))
        let stats = try XCTUnwrap(assertRendersNonBlank(cg, "SwiftUI view"))
        XCTAssertGreaterThan(stats.nonWhiteFraction, 0.5,
                             "a mostly-coloured view should be far from white (\(stats.nonWhiteFraction))")
    }

    // MARK: the page stands out from its pane

    /// A white page in the real `PDFPaneView`, hosted offscreen in each appearance: the pane around the page must
    /// differ from the page plainly enough to see its edges. On macOS 27 `windowBackgroundColor` was as white as
    /// the page (W40.fix-reader-pane-background).
    @MainActor
    func testWhitePageStandsOutFromItsPaneInBothAppearances() throws {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let page = PDFPage()
            page.setBounds(CGRect(x: 0, y: 0, width: 300, height: 400), for: .mediaBox)
            let controller = PDFPaneController(key: "left", persists: false)
            let host = NSHostingView(rootView: PDFPaneView(page: page, controller: controller, reference: page))
            host.appearance = NSAppearance(named: name)
            host.frame = CGRect(x: 0, y: 0, width: 800, height: 500)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            let pdfView = try XCTUnwrap(controller.pdfView, "the pane should have made its PDFView")
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            writeRenderArtifact(png, named: "pane-background-\(name.rawValue).png")
            let cg = try XCTUnwrap(bitmap.cgImage)

            let pageRect = pdfView.convert(page.bounds(for: .mediaBox), from: page)
            let inHost = host.convert(pageRect, from: pdfView)
            XCTAssertLessThan(inHost.width, host.bounds.width - 40, "the fitted page should leave pane at its sides")
            let scale = CGFloat(cg.width) / host.bounds.width
            func luminance(at point: CGPoint) throws -> Double {
                // CGImage rows run top-down; the host is not flipped.
                let x = Int(point.x * scale), y = Int((host.bounds.height - point.y) * scale)
                let crop = try XCTUnwrap(cg.cropping(to: CGRect(x: x - 2, y: y - 2, width: 5, height: 5)))
                let lums = InkContrast.relativeLuminances(crop)
                return lums.reduce(0, +) / Double(max(1, lums.count))
            }
            let pane = try luminance(at: CGPoint(x: inHost.minX / 2, y: host.bounds.midY))
            let paper = try luminance(at: CGPoint(x: inHost.midX, y: inHost.midY))
            XCTAssertGreaterThan(paper, 0.9, "\(name.rawValue): the page should draw white (L=\(paper))")
            XCTAssertGreaterThan(InkContrast.ratio(paper, pane), 1.6,
                                 "\(name.rawValue): the pane (L=\(pane)) should stand apart from the page (L=\(paper))")
        }
    }

    // MARK: - Fixtures

    private func makeTempDir(_ prefix: String) -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    /// A 2-page PDF mirroring the SPEC: page 0 = a dense drawn "scan", page 1 = an OCR text layer.
    private func makeTwoPagePDF(scanRect: CGRect? = nil) throws -> URL {
        let pageRect = CGRect(x: 0, y: 0, width: 400, height: 520)
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
        var box = pageRect
        let ctx = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))

        // Page 0 — simulate a scanned image: mid-grey field with black blocks (lots of ink).
        var imageBox = scanRect ?? pageRect
        let imageBoxData = withUnsafeBytes(of: &imageBox) { Data($0) } as CFData
        ctx.beginPDFPage([kCGPDFContextMediaBox: imageBoxData] as CFDictionary)
        ctx.scaleBy(x: imageBox.width / pageRect.width, y: imageBox.height / pageRect.height)
        ctx.setFillColor(NSColor(white: 0.55, alpha: 1).cgColor)
        ctx.fill(pageRect.insetBy(dx: 16, dy: 16))
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(CGRect(x: 48, y: 400, width: 304, height: 44))
        ctx.fill(CGRect(x: 48, y: 90, width: 304, height: 220))
        ctx.endPDFPage()

        // Page 1 — the OCR text layer: a full page of text, representative of a real OCR page and
        // robustly above the blank threshold regardless of system-font metrics / smoothing.
        ctx.beginPDFPage(nil)
        let paragraph = String(repeating: "Sample OCR text — page two of the two-page format. ", count: 14)
        drawText(paragraph, into: ctx, rect: pageRect, fontSize: 18)
        ctx.endPDFPage()

        ctx.closePDF()
        return try writePDF(data, name: "two-page")
    }

    /// A single all-white page — the "rendered nothing" control case.
    private func makeBlankPDF() throws -> URL {
        let pageRect = CGRect(x: 0, y: 0, width: 400, height: 520)
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
        var box = pageRect
        let ctx = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(pageRect)
        ctx.endPDFPage()
        ctx.closePDF()
        return try writePDF(data, name: "blank")
    }

    private func drawText(_ string: String, into ctx: CGContext, rect: CGRect, fontSize: CGFloat = 16) {
        let attr = NSAttributedString(string: string,
                                      attributes: [.font: NSFont.systemFont(ofSize: fontSize)])
        let framesetter = CTFramesetterCreateWithAttributedString(attr)
        let path = CGPath(rect: rect.insetBy(dx: 24, dy: 24), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, 0), path, nil)
        CTFrameDraw(frame, ctx)
    }

    /// A solid (or two-tone) RGBA8 image, built directly — no PDF/thumbnail antialiasing to flake on.
    /// `topHalfGray`, when set, fills the top half a different shade (a deterministic high-contrast control).
    private func solidCGImage(width: Int = 80, height: Int = 100, gray: Double, topHalfGray: Double? = nil) -> CGImage {
        let bytesPerRow = width * 4
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: bytesPerRow, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let base = CGFloat(gray)
        ctx.setFillColor(red: base, green: base, blue: base, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let top = topHalfGray {
            let t = CGFloat(top)
            ctx.setFillColor(red: t, green: t, blue: t, alpha: 1)
            ctx.fill(CGRect(x: 0, y: height / 2, width: width, height: height - height / 2))
        }
        return ctx.makeImage()!
    }

    private func writePDF(_ data: NSData, name: String) throws -> URL {
        let url = makeTempDir("pdf").appendingPathComponent("\(name).pdf")
        try (data as Data).write(to: url, options: .atomic)
        return url
    }
}
