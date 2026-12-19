#if DEBUG
import ArchiveCore
import CoreGraphics
import CoreText
import CryptoKit
import Foundation
import ImageIO
import PDFKit
import ProcessorCore
import Vision
import XCTest

final class PDFSpreadPreSplitTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pdf-spread-presplit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
    }

    func testMixedCoverAndTwoUpBookPreSplitLTRAndRTLWithEndnoteLinking() throws {
        let pdfURL = tempDir.appendingPathComponent("two-up-monograph.pdf")
        try makeSyntheticTwoUpBookPDF(at: pdfURL, gutterFraction: 0.48)
        let originalSHA = try sha256Hex(of: pdfURL)

        // LTR: cover (whole) + spread 1 (left, right) + spread 2 (left, right) = 5 pages
        let ltr = try XCTUnwrap(PDFToImageConverter.renderAllPages(of: pdfURL, facingSpreadOrder: .leftToRight))
        defer { for u in ltr.imageURLs { try? FileManager.default.removeItem(at: u) } }

        XCTAssertEqual(try sha256Hex(of: pdfURL), originalSHA, "Source PDF must never be modified in place")
        XCTAssertEqual(ltr.imageURLs.count, 5)
        let ltrPlan = try XCTUnwrap(ltr.splitPlan)
        XCTAssertTrue(ltrPlan.hasSplits)
        XCTAssertEqual(ltrPlan.sourcePDFSHA256, originalSHA)
        XCTAssertEqual(ltrPlan.sourcePageCount, 3)
        XCTAssertEqual(ltrPlan.order, .leftToRight)
        XCTAssertEqual(ltrPlan.pages.count, 5)
        XCTAssertEqual(ltrPlan.pages.map(\.destinationPageIndex), [0, 1, 2, 3, 4])
        XCTAssertEqual(ltrPlan.pages.map(\.sourcePageIndex), [0, 1, 1, 2, 2])
        XCTAssertEqual(ltrPlan.pages.map(\.retainedSide), [.whole, .left, .right, .left, .right])
        XCTAssertNil(ltrPlan.pages[0].gutterFraction)
        XCTAssertNil(ltrPlan.pages[0].facingPage)
        for idx in 1...4 {
            let gutter = try XCTUnwrap(ltrPlan.pages[idx].gutterFraction)
            XCTAssertEqual(gutter, 0.48, accuracy: 0.04, "Off-center gutter should be detected accurately")
            XCTAssertNotNil(ltrPlan.pages[idx].facingPage)
        }
        XCTAssertEqual(ltrPlan.pages[1].facingPage?.opposite, ltrPlan.pages[2].facingPage)
        XCTAssertEqual(ltrPlan.pages[3].facingPage?.opposite, ltrPlan.pages[4].facingPage)

        // Invertible coordinate transform on every mapping
        for mapping in ltrPlan.pages {
            let samplePoint = CGPoint(x: 0.35, y: 0.62)
            let onSource = mapping.mapPointToSource(samplePoint)
            let roundTripped = try XCTUnwrap(mapping.mapPointFromSource(onSource))
            XCTAssertEqual(roundTripped.x, samplePoint.x, accuracy: 1e-9)
            XCTAssertEqual(roundTripped.y, samplePoint.y, accuracy: 1e-9)

            let sampleRect = CGRect(x: 0.20, y: 0.30, width: 0.45, height: 0.08)
            let rectOnSource = mapping.mapRectToSource(sampleRect)
            let rectRoundTripped = try XCTUnwrap(mapping.mapRectFromSource(rectOnSource))
            XCTAssertEqual(rectRoundTripped.minX, sampleRect.minX, accuracy: 1e-9)
            XCTAssertEqual(rectRoundTripped.minY, sampleRect.minY, accuracy: 1e-9)
            XCTAssertEqual(rectRoundTripped.width, sampleRect.width, accuracy: 1e-9)
            XCTAssertEqual(rectRoundTripped.height, sampleRect.height, accuracy: 1e-9)
        }
        // Points on the opposite side of the gutter must return nil
        XCTAssertNil(ltrPlan.pages[1].mapPointFromSource(CGPoint(x: 0.90, y: 0.50)))
        XCTAssertNil(ltrPlan.pages[2].mapPointFromSource(CGPoint(x: 0.10, y: 0.50)))

        // Codable round-trip & stable digest
        let encoded = try JSONEncoder().encode(ltrPlan)
        let decoded = try JSONDecoder().decode(PDFSpreadSplitPlan.self, from: encoded)
        XCTAssertEqual(decoded, ltrPlan)
        XCTAssertNotNil(ltrPlan.digest())
        XCTAssertEqual(decoded.digest(), ltrPlan.digest())

        // Verify actual rendered text on LTR split pages via Vision OCR and link endnotes across split pages
        let ltrTexts = try ltr.imageURLs.map { try visionText(at: $0) }
        XCTAssertTrue(ltrTexts[0].localizedCaseInsensitiveContains("ARCHIVAL MONOGRAPH"), "Cover page: \(ltrTexts[0])")
        XCTAssertTrue(ltrTexts[1].localizedCaseInsensitiveContains("Chapter One"), "LTR page 1 should be left leaf: \(ltrTexts[1])")
        XCTAssertTrue(ltrTexts[2].localizedCaseInsensitiveContains("second archival claim"), "LTR page 2 should be right leaf: \(ltrTexts[2])")
        XCTAssertTrue(ltrTexts[3].localizedCaseInsensitiveContains("Closing Observations"), "LTR page 3 should be left leaf: \(ltrTexts[3])")
        XCTAssertTrue(ltrTexts[4].localizedCaseInsensitiveContains("Notes"), "LTR page 4 should be right leaf: \(ltrTexts[4])")

        // Endnote linking across the split single pages
        let evidence = try ltr.imageURLs.enumerated().map { index, url in
            try noteLinkPage(at: url, index: index)
        }
        let links = PrintedNoteLinks.find(in: evidence)
        let diag = evidence.map { "p\($0.index): lines=\($0.lines.map(\.text)) markers=\($0.markers.map(\.label))" }.joined(separator: " | ")
        XCTAssertEqual(links.count, 2, "Expected 2 endnote links across split single pages, got \(links) :: \(diag)")
        XCTAssertEqual(links.map(\.source).sorted(), [1, 2], "Markers on split pages 1 and 2 must link")
        XCTAssertTrue(links.allSatisfy { $0.target == 4 }, "Both endnotes must target split Notes page 4")

        // RTL: cover (whole) + spread 1 (right, left) + spread 2 (right, left) = 5 pages
        let rtl = try XCTUnwrap(PDFToImageConverter.renderAllPages(of: pdfURL, facingSpreadOrder: .rightToLeft))
        defer { for u in rtl.imageURLs { try? FileManager.default.removeItem(at: u) } }

        XCTAssertEqual(try sha256Hex(of: pdfURL), originalSHA, "Source PDF must remain untouched after RTL split")
        XCTAssertEqual(rtl.imageURLs.count, 5)
        let rtlPlan = try XCTUnwrap(rtl.splitPlan)
        XCTAssertEqual(rtlPlan.order, .rightToLeft)
        XCTAssertEqual(rtlPlan.pages.map(\.sourcePageIndex), [0, 1, 1, 2, 2])
        XCTAssertEqual(rtlPlan.pages.map(\.retainedSide), [.whole, .right, .left, .right, .left])
        let rtlTexts = try rtl.imageURLs.map { try visionText(at: $0) }
        XCTAssertTrue(rtlTexts[1].localizedCaseInsensitiveContains("second archival claim"), "RTL page 1 should be right leaf: \(rtlTexts[1])")
        XCTAssertTrue(rtlTexts[2].localizedCaseInsensitiveContains("Chapter One"), "RTL page 2 should be left leaf: \(rtlTexts[2])")
        XCTAssertTrue(rtlTexts[3].localizedCaseInsensitiveContains("Notes"), "RTL page 3 should be right leaf: \(rtlTexts[3])")
        XCTAssertTrue(rtlTexts[4].localizedCaseInsensitiveContains("Closing Observations"), "RTL page 4 should be left leaf: \(rtlTexts[4])")

        // Disabled mode leaves all 3 source pages unsplit
        let disabled = try XCTUnwrap(PDFToImageConverter.renderAllPages(of: pdfURL, facingSpreadOrder: nil))
        defer { for u in disabled.imageURLs { try? FileManager.default.removeItem(at: u) } }
        XCTAssertEqual(disabled.imageURLs.count, 3)
        XCTAssertNil(disabled.splitPlan)
    }

    func testPortraitSinglePageControlLeftUnsplit() throws {
        let pdfURL = tempDir.appendingPathComponent("portrait-single.pdf")
        try makePortraitSinglePagePDF(at: pdfURL)
        let originalSHA = try sha256Hex(of: pdfURL)

        let rendered = try XCTUnwrap(PDFToImageConverter.renderAllPages(of: pdfURL, facingSpreadOrder: .leftToRight))
        defer { for u in rendered.imageURLs { try? FileManager.default.removeItem(at: u) } }

        XCTAssertEqual(try sha256Hex(of: pdfURL), originalSHA)
        XCTAssertEqual(rendered.imageURLs.count, 1)
        let plan = try XCTUnwrap(rendered.splitPlan)
        XCTAssertFalse(plan.hasSplits)
        XCTAssertEqual(plan.pages.count, 1)
        XCTAssertEqual(plan.pages[0].retainedSide, .whole)
        XCTAssertNil(plan.pages[0].gutterFraction)
        XCTAssertNil(plan.pages[0].facingPage)
    }

    func testCleanWhitespaceGutterTwoUpBookWithoutShadow() throws {
        let pdfURL = tempDir.appendingPathComponent("two-up-clean-whitespace.pdf")
        try makeCleanWhitespaceTwoUpPDF(at: pdfURL)
        let originalSHA = try sha256Hex(of: pdfURL)

        let rendered = try XCTUnwrap(PDFToImageConverter.renderAllPages(of: pdfURL, facingSpreadOrder: .leftToRight))
        defer { for u in rendered.imageURLs { try? FileManager.default.removeItem(at: u) } }

        XCTAssertEqual(try sha256Hex(of: pdfURL), originalSHA)
        XCTAssertEqual(rendered.imageURLs.count, 2, "Clean white-gutter 2-up scan without spine shadow must split")
        let plan = try XCTUnwrap(rendered.splitPlan)
        XCTAssertTrue(plan.hasSplits)
        XCTAssertEqual(plan.pages.map(\.retainedSide), [.left, .right])
        let gutter = try XCTUnwrap(plan.pages[0].gutterFraction)
        XCTAssertEqual(gutter, 0.50, accuracy: 0.05)
    }

    func testWideLandscapeSinglePageWithCrossingContentLeftUnsplit() throws {
        let pdfURL = tempDir.appendingPathComponent("landscape-wide-table.pdf")
        try makeLandscapeCrossingPDF(at: pdfURL)
        let originalSHA = try sha256Hex(of: pdfURL)

        let rendered = try XCTUnwrap(PDFToImageConverter.renderAllPages(of: pdfURL, facingSpreadOrder: .leftToRight))
        defer { for u in rendered.imageURLs { try? FileManager.default.removeItem(at: u) } }

        XCTAssertEqual(try sha256Hex(of: pdfURL), originalSHA)
        XCTAssertEqual(rendered.imageURLs.count, 1, "Wide single page with crossing text must not split")
        let plan = try XCTUnwrap(rendered.splitPlan)
        XCTAssertFalse(plan.hasSplits)
        XCTAssertEqual(plan.pages[0].retainedSide, .whole)
        XCTAssertNil(plan.pages[0].gutterFraction)
    }

    func testPreservationManifestValidatesSplitTwoUpPDFPages() throws {
        let fileID = UUID()
        let source = PreservationCopy.Source(
            name: "two-up-monograph.pdf",
            format: .pdf,
            fingerprint: PreservationCopy.Fingerprint(bytes: Data("synthetic-pdf".utf8))
        )
        let leftCrop = PreservationCopy.FacingPage(width: 1680, height: 1200, quarterTurns: 0, top: 806, bottom: 806, side: .left)
        let rightCrop = leftCrop.opposite
        let ids = (0..<5).map { _ in UUID() }
        let manifest = PreservationCopy.Manifest(
            fileID: fileID,
            sources: [source],
            pages: [
                .init(id: ids[0], sourceIndex: 0, originalPageIndex: 0, facingPage: nil),
                .init(id: ids[1], sourceIndex: 0, originalPageIndex: 1, facingPage: leftCrop),
                .init(id: ids[2], sourceIndex: 0, originalPageIndex: 1, facingPage: rightCrop),
                .init(id: ids[3], sourceIndex: 0, originalPageIndex: 2, facingPage: leftCrop),
                .init(id: ids[4], sourceIndex: 0, originalPageIndex: 2, facingPage: rightCrop)
            ]
        )
        let docID = UUID()
        let pagesJSON = ids.enumerated().map { idx, id in
            """
            {"id":"\(UUID())","physicalIndex":\(idx),"documentID":"\(docID)","sourcePageID":"\(id)","role":"searchable","viewRotation":0}
            """
        }.joined(separator: ",")
        let recordJSON = Data("""
        {"schema":1,"fileID":"\(fileID)","contentRevision":"\(UUID())","revision":"\(UUID())",
         "parents":[],"pages":[\(pagesJSON)],"documents":[{"id":"\(docID)","ownerFileID":"\(fileID)","fields":{}}],"fileFields":{}}
        """.utf8)
        let record = try CatalogueRecord(json: recordJSON)
        XCTAssertNoThrow(try manifest.validate(against: record))

        // Malformed: unpaired facing page on a split PDF page must fail validation
        let broken = PreservationCopy.Manifest(
            fileID: fileID,
            sources: [source],
            pages: [
                .init(id: ids[0], sourceIndex: 0, originalPageIndex: 0, facingPage: nil),
                .init(id: ids[1], sourceIndex: 0, originalPageIndex: 1, facingPage: leftCrop),
                .init(id: ids[2], sourceIndex: 0, originalPageIndex: 1, facingPage: leftCrop),
                .init(id: ids[3], sourceIndex: 0, originalPageIndex: 2, facingPage: leftCrop),
                .init(id: ids[4], sourceIndex: 0, originalPageIndex: 2, facingPage: rightCrop)
            ]
        )
        XCTAssertThrowsError(try broken.validate(against: record))
    }

    // MARK: - Synthetic PDF builders

    private func makeSyntheticTwoUpBookPDF(at url: URL, gutterFraction: CGFloat) throws {
        var coverBox = CGRect(x: 0, y: 0, width: 420, height: 600)
        let spreadBox = CGRect(x: 0, y: 0, width: 840, height: 600)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &coverBox, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }

        // Page 0: Portrait cover
        ctx.beginPDFPage(pdfPageInfo(coverBox))
        fillWhite(ctx, box: coverBox)
        drawText("ARCHIVAL MONOGRAPH", at: CGPoint(x: 70, y: 420), size: 22, bold: true, in: ctx)
        drawText("A Study of Early Records", at: CGPoint(x: 90, y: 370), size: 15, bold: false, in: ctx)
        ctx.endPDFPage()

        let gutterX = spreadBox.width * gutterFraction

        // Page 1: 2-up spread (Left = Chapter One with endnote 1; Right = continuation with endnote 2)
        ctx.beginPDFPage(pdfPageInfo(spreadBox))
        fillWhite(ctx, box: spreadBox)
        drawGutterShadow(ctx, x: gutterX, height: spreadBox.height)
        // Left page
        drawText("Chapter One", at: CGPoint(x: 42, y: 500), size: 22, bold: true, in: ctx)
        drawText("The archive preserved every ledger", at: CGPoint(x: 42, y: 430), size: 18, bold: false, in: ctx)
        drawText("from early guilds¹", at: CGPoint(x: 42, y: 396), size: 22, bold: false, in: ctx)
        drawText("Many volumes survived intact across", at: CGPoint(x: 42, y: 345), size: 18, bold: false, in: ctx)
        drawText("three centuries of municipal care.", at: CGPoint(x: 42, y: 315), size: 18, bold: false, in: ctx)
        // Right page
        let rx = gutterX + 36
        drawText("A second archival claim appears", at: CGPoint(x: rx, y: 470), size: 18, bold: false, in: ctx)
        drawText("in later series²", at: CGPoint(x: rx, y: 436), size: 22, bold: false, in: ctx)
        drawText("Clerks indexed each folio by year", at: CGPoint(x: rx, y: 385), size: 18, bold: false, in: ctx)
        drawText("and bound them in heavy vellum.", at: CGPoint(x: rx, y: 355), size: 18, bold: false, in: ctx)
        ctx.endPDFPage()

        // Page 2: 2-up spread (Left = continuation body; Right = Notes section with endnotes 1 and 2)
        ctx.beginPDFPage(pdfPageInfo(spreadBox))
        fillWhite(ctx, box: spreadBox)
        drawGutterShadow(ctx, x: gutterX, height: spreadBox.height)
        // Left page
        drawText("Closing Observations", at: CGPoint(x: 50, y: 500), size: 18, bold: true, in: ctx)
        drawText("Subsequent inventories confirmed", at: CGPoint(x: 50, y: 430), size: 13, bold: false, in: ctx)
        drawText("that every register remained whole.", at: CGPoint(x: 50, y: 405), size: 13, bold: false, in: ctx)
        drawText("No folios were missing from the box.", at: CGPoint(x: 50, y: 360), size: 13, bold: false, in: ctx)
        // Right page: Endnotes
        drawText("Notes", at: CGPoint(x: rx, y: 500), size: 18, bold: true, in: ctx)
        drawText("1. Guild Ledger Register, vol. 1, fol. 14.", at: CGPoint(x: rx, y: 440), size: 12, bold: false, in: ctx)
        drawText("2. Municipal Correspondence, box 4, p. 88.", at: CGPoint(x: rx, y: 416), size: 12, bold: false, in: ctx)
        ctx.endPDFPage()

        ctx.closePDF()
    }

    private func makePortraitSinglePagePDF(at url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 420, height: 600)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        ctx.beginPDFPage(pdfPageInfo(box))
        fillWhite(ctx, box: box)
        drawText("Single Portrait Page", at: CGPoint(x: 60, y: 480), size: 18, bold: true, in: ctx)
        drawText("Ordinary archival document text.", at: CGPoint(x: 60, y: 430), size: 13, bold: false, in: ctx)
        ctx.endPDFPage()
        ctx.closePDF()
    }

    private func makeCleanWhitespaceTwoUpPDF(at url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 840, height: 600)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        ctx.beginPDFPage(pdfPageInfo(box))
        fillWhite(ctx, box: box)
        // Two independent text columns separated by a wide clean white gutter around x = 420 (no shadow).
        for row in 0..<10 {
            let y = CGFloat(510 - row * 38)
            drawText("Left page body line number \(row + 1) in clean print.", at: CGPoint(x: 45, y: y), size: 13, bold: false, in: ctx)
            drawText("Right page body line number \(row + 1) in clean print.", at: CGPoint(x: 465, y: y), size: 13, bold: false, in: ctx)
        }
        ctx.endPDFPage()
        ctx.closePDF()
    }

    private func makeLandscapeCrossingPDF(at url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 840, height: 600)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        ctx.beginPDFPage(pdfPageInfo(box))
        fillWhite(ctx, box: box)
        for row in 0..<8 {
            let y = CGFloat(480 - row * 45)
            drawText("Wide landscape ledger line spanning continuously across the full center of the sheet",
                     at: CGPoint(x: 60, y: y), size: 16, bold: false, in: ctx)
        }
        ctx.endPDFPage()
        ctx.closePDF()
    }

    private func pdfPageInfo(_ box: CGRect) -> CFDictionary {
        var rect = box
        let data = Data(bytes: &rect, count: MemoryLayout<CGRect>.size)
        return [kCGPDFContextMediaBox as String: data] as CFDictionary
    }

    private func fillWhite(_ ctx: CGContext, box: CGRect) {
        ctx.setFillColor(gray: 0.96, alpha: 1)
        ctx.fill(box)
    }

    private func drawGutterShadow(_ ctx: CGContext, x: CGFloat, height: CGFloat) {
        for dx in -10...10 {
            let shade = 0.62 + 0.34 * CGFloat(abs(dx)) / 10.0
            ctx.setFillColor(gray: shade, alpha: 1)
            ctx.fill(CGRect(x: x + CGFloat(dx), y: 0, width: 1, height: height))
        }
    }

    private func drawText(_ text: String, at origin: CGPoint, size: CGFloat, bold: Bool, in ctx: CGContext) {
        let font = CTFontCreateWithName((bold ? "Georgia-Bold" : "Georgia") as CFString, size, nil)
        let attr = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.05, alpha: 1)
        ])
        ctx.saveGState()
        ctx.textPosition = origin
        CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        ctx.restoreGState()
    }

    private func sha256Hex(of url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func visionText(at imageURL: URL) throws -> String {
        let handler = VNImageRequestHandler(url: imageURL, options: [:])
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try handler.perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private func noteLinkPage(at imageURL: URL, index: Int) throws -> PrintedNoteLinks.Page {
        let handler = VNImageRequestHandler(url: imageURL, options: [:])
        let accurate = VNRecognizeTextRequest()
        accurate.revision = VNRecognizeTextRequestRevision3
        accurate.recognitionLevel = .accurate
        accurate.usesLanguageCorrection = false
        let fast = VNRecognizeTextRequest()
        fast.revision = VNRecognizeTextRequestRevision3
        fast.recognitionLevel = .fast
        fast.usesLanguageCorrection = false
        try handler.perform([accurate, fast])

        let lines: [PrintedNoteLinks.Line] = (accurate.results ?? []).compactMap { obs in
            guard let top = obs.topCandidates(1).first else { return nil }
            let b = obs.boundingBox
            let topOrigin = CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
            return PrintedNoteLinks.Line(text: top.string, box: topOrigin)
        }.sorted { $0.box.minY == $1.box.minY ? $0.box.minX < $1.box.minX : $0.box.minY < $1.box.minY }
        var markers: [PrintedNoteLinks.Site] = []
        var raisedLabels: [PrintedNoteLinks.Site] = []
        for obs in fast.results ?? [] {
            guard let top = obs.topCandidates(1).first else { continue }
            let b = obs.boundingBox
            let topOrigin = CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
            let sites = PrintedNoteLinks.raisedSites(text: top.string, box: topOrigin,
                                                     confidence: top.confidence, lines: lines) { range in
                guard let rect = try? top.boundingBox(for: range)?.boundingBox else { return nil }
                return CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
            }
            markers.append(contentsOf: sites.body)
            raisedLabels.append(contentsOf: sites.leading)
        }
        // Supplement with word-attached superscript digits read by accurate Vision (mirroring the VLM localizer).
        for obs in accurate.results ?? [] {
            guard let top = obs.topCandidates(1).first else { continue }
            for match in top.string.matches(of: #/[A-Za-z]([0-9]+)\b/#) {
                let digitRange = match.output.1.startIndex..<match.output.1.endIndex
                guard let label = PrintedNoteLinks.Label(match.output.1),
                      !markers.contains(where: { $0.label == label }),
                      let rect = try? top.boundingBox(for: digitRange)?.boundingBox else { continue }
                let box = CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
                markers.append(PrintedNoteLinks.Site(label: label, box: box))
            }
        }
        return PrintedNoteLinks.Page(index: index, lines: lines, markers: markers, raisedLabels: raisedLabels, toPDF: .identity)
    }

    func testDetectPDFSpreadsAndApprovedSplitPagesKeepWhole() throws {
        let pdfURL = tempDir.appendingPathComponent("two-up-selective.pdf")
        try makeSyntheticTwoUpBookPDF(at: pdfURL, gutterFraction: 0.48)

        let detected = try XCTUnwrap(PDFToImageConverter.detectPDFSpreads(in: pdfURL, order: .leftToRight))
        XCTAssertEqual(detected.map(\.sourcePageIndex), [1, 2],
                       "Cover page 0 is portrait; pages 1 and 2 are 2-up spreads")
        // W49.proc-s349-verify (S-350): detection keeps no bitmaps; a proposal's preview is drawn on demand at the
        // size detection saw.
        let preview = try XCTUnwrap(PDFToImageConverter.renderPage(at: 1, of: pdfURL))
        let doc = try XCTUnwrap(PDFDocument(url: pdfURL))
        let seen = try XCTUnwrap(PDFToImageConverter.renderPageImage(try XCTUnwrap(doc.page(at: 1))))
        XCTAssertEqual(preview.width, seen.width)
        XCTAssertEqual(preview.height, seen.height)
        XCTAssertNil(PDFToImageConverter.renderPage(at: 9, of: pdfURL))

        // Keep page 1 whole, split only page 2 -> 1 (cover) + 1 (kept whole) + 2 (split page 2) = 4 pages.
        let selective = try XCTUnwrap(PDFToImageConverter.renderAllPages(
            of: pdfURL, facingSpreadOrder: .leftToRight, approvedSplitPages: [2]
        ))
        defer { for u in selective.imageURLs { try? FileManager.default.removeItem(at: u) } }
        XCTAssertEqual(selective.imageURLs.count, 4)
        let selectivePlan = try XCTUnwrap(selective.splitPlan)
        XCTAssertTrue(selectivePlan.hasSplits)
        XCTAssertEqual(selectivePlan.pages.map(\.sourcePageIndex), [0, 1, 2, 2])
        XCTAssertEqual(selectivePlan.pages.map(\.retainedSide), [.whole, .whole, .left, .right])

        // Keep all spreads whole -> 3 pages, hasSplits == false.
        let keepAll = try XCTUnwrap(PDFToImageConverter.renderAllPages(
            of: pdfURL, facingSpreadOrder: .leftToRight, approvedSplitPages: []
        ))
        defer { for u in keepAll.imageURLs { try? FileManager.default.removeItem(at: u) } }
        XCTAssertEqual(keepAll.imageURLs.count, 3)
        let keepAllPlan = try XCTUnwrap(keepAll.splitPlan)
        XCTAssertFalse(keepAllPlan.hasSplits)
        XCTAssertEqual(keepAllPlan.pages.map(\.retainedSide), [.whole, .whole, .whole])
    }
}
#endif
