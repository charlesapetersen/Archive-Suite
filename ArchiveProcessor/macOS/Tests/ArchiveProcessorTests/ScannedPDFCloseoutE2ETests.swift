#if DEBUG
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import ProcessorCore
import UniformTypeIdentifiers
import VisionOCRKit
import XCTest

/// W52.proc-pdf-closeout: End-to-end scratch-copy verification of all seven Stage 7 scenarios through
/// `ScannedPDFProcessor` and `ScannedPDFEngine`. Never touches the real corpus.
final class ScannedPDFCloseoutE2ETests: XCTestCase {
    private var scratch: URL!
    private var store: ScannedPDFCheckpointStore!

    override func setUpWithError() throws {
        let requireTools = ProcessInfo.processInfo.environment["CLOSEOUT_REQUIRE_TOOLS"] == "1"
        if requireTools {
            XCTAssertTrue(CompressedPage.missingTools.isEmpty,
                          "jbig2 and qpdf are required when CLOSEOUT_REQUIRE_TOOLS=1: \(CompressedPage.missingTools)")
        } else {
            try XCTSkipIf(!CompressedPage.missingTools.isEmpty, "jbig2 and qpdf are needed")
        }
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("scanned-pdf-closeout-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        store = ScannedPDFCheckpointStore(root: scratch.appendingPathComponent("Checkpoints_NoBackup"))
    }

    override func tearDownWithError() throws {
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    // MARK: - Helpers

    private static let pageSize = CGSize(width: 360, height: 288)
    private static let portrait = CGRect(x: 0, y: 0, width: 420, height: 600)
    private static let spread = CGRect(x: 0, y: 0, width: 840, height: 600)
    private static let scanLines = [
        "The committee met on Tuesday",
        "to consider the annual report",
        "of the treasurer and auditors."
    ]
    private static let digitalText = "This page was born digital: its words are real text, drawn by a "
        + "word processor rather than photographed, and there are well over one hundred and twenty letters on it."

    private func scanImage(lines: [String] = scanLines, size: CGSize = pageSize, fontSize: CGFloat = 54) throws -> CGImage {
        let width = Int(size.width / 72 * 300), height = Int(size.height / 72 * 300)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Times New Roman" as CFString, fontSize, nil)
        let step = max(fontSize * 1.35, 42)
        for (index, line) in lines.enumerated() {
            let y = CGFloat(height) - 100 - CGFloat(index) * step
            guard y > 40 else { break }
            let attributed = NSAttributedString(string: line, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)])
            ctx.textPosition = CGPoint(x: 90, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), ctx)
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    private func qdfText(_ url: URL) throws -> String {
        let out = scratch.appendingPathComponent(UUID().uuidString + ".qdf")
        let process = Process()
        process.executableURL = try XCTUnwrap(CompressedPage.qpdf)
        process.arguments = ["--qdf", "--object-streams=disable", url.path, out.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertTrue([0, 3].contains(process.terminationStatus), "qpdf --qdf exit \(process.terminationStatus)")
        return String(decoding: try Data(contentsOf: out), as: UTF8.self)
    }

    private func qpdfJSON(_ url: URL) throws -> [String: Any] {
        let process = Process()
        process.executableURL = try XCTUnwrap(CompressedPage.qpdf)
        process.arguments = ["--json", url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertTrue([0, 3].contains(process.terminationStatus))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func jbig2Streams(_ url: URL) throws -> Set<String> {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = try XCTUnwrap(CompressedPage.qpdf)
        process.arguments = ["--json=2", "--json-stream-data=inline", "--decode-level=none", url.path]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertTrue([0, 3].contains(process.terminationStatus))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let qpdf = try XCTUnwrap(json["qpdf"] as? [Any])
        let objects = try XCTUnwrap(qpdf.last as? [String: Any])
        var found = Set<String>()
        for case let object as [String: Any] in objects.values {
            guard let stream = object["stream"] as? [String: Any],
                  let dict = stream["dict"] as? [String: Any],
                  dict["/Subtype"] as? String == "/Image",
                  "\(dict["/Filter"] ?? "")".contains("/JBIG2Decode"),
                  let bytes = stream["data"] as? String else { continue }
            found.insert(bytes)
        }
        return found
    }

    /// 1-bit JBIG2-encoded PDF with `/JBIG2Globals` (`jbig2 -s -p`, Internet Archive style).
    private func jbig2SourcePDF(_ name: String = "ia-jbig2.pdf") throws -> URL {
        let encoderPath = try XCTUnwrap(["/opt/homebrew/bin/jbig2", "/usr/local/bin/jbig2", "/opt/local/bin/jbig2"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }, "jbig2")
        let encoder = URL(fileURLWithPath: encoderPath)
        let grey = try scanImage(lines: ["Invoice 98765 Total 420.00"]
                                     + Array(repeating: "Hello OCR World Hello OCR World", count: 14),
                                 fontSize: 36)
        let width = grey.width, height = grey.height
        var pixels = [UInt8](repeating: 255, count: width * height)
        let ctx = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue))
        ctx.draw(grey, in: CGRect(x: 0, y: 0, width: width, height: height))
        for k in pixels.indices { pixels[k] = pixels[k] < 128 ? 0 : 255 }
        let bilevel = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage())
        let png = scratch.appendingPathComponent("bilevel-\(UUID().uuidString).png")
        let sink = try XCTUnwrap(CGImageDestinationCreateWithURL(png as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(sink, bilevel, nil)
        XCTAssertTrue(CGImageDestinationFinalize(sink))

        let base = "jb-\(UUID().uuidString)"
        let process = Process()
        process.executableURL = encoder
        process.arguments = ["-s", "-p", "-b", base, png.path]
        process.currentDirectoryURL = scratch
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let globals = try Data(contentsOf: scratch.appendingPathComponent("\(base).sym"))
        let stream = try Data(contentsOf: scratch.appendingPathComponent("\(base).0000"))

        let w = Self.pageSize.width, h = Self.pageSize.height
        let content = Data("q \(w) 0 0 \(h) 0 0 cm /Im0 Do Q\n".utf8)
        var pdf = Data("%PDF-1.5\n%\u{e2}\u{e3}\n".utf8)
        var offsets: [Int] = []
        func object(_ body: Data) {
            offsets.append(pdf.count)
            pdf.append(Data("\(offsets.count) 0 obj\n".utf8))
            pdf.append(body)
            pdf.append(Data("\nendobj\n".utf8))
        }
        func streamObject(_ dict: String, _ data: Data) -> Data {
            var body = Data("<< \(dict) /Length \(data.count) >>\nstream\n".utf8)
            body.append(data)
            body.append(Data("\nendstream".utf8))
            return body
        }
        object(Data("<< /Type /Catalog /Pages 2 0 R >>".utf8))
        object(Data("<< /Type /Pages /Kids [3 0 R] /Count 1 >>".utf8))
        object(Data(("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(w) \(h)] "
                     + "/Resources << /XObject << /Im0 5 0 R >> >> /Contents 4 0 R >>").utf8))
        object(streamObject("", content))
        object(streamObject("/Type /XObject /Subtype /Image /Width \(width) /Height \(height) "
                            + "/ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /JBIG2Decode "
                            + "/DecodeParms << /JBIG2Globals 6 0 R >>", stream))
        object(streamObject("", globals))
        let xref = pdf.count
        pdf.append(Data("xref\n0 \(offsets.count + 1)\n0000000000 65535 f \n".utf8))
        for offset in offsets { pdf.append(Data(String(format: "%010d 00000 n \n", offset).utf8)) }
        pdf.append(Data("trailer\n<< /Size \(offsets.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8))
        let url = scratch.appendingPathComponent(name)
        try pdf.write(to: url)
        return url
    }

    private func scannedPDF(_ name: String, pages: Int = 1, rotation: Int = 0) throws -> URL {
        let url = scratch.appendingPathComponent(name)
        var box = CGRect(origin: .zero, size: Self.pageSize)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for p in 1...pages {
            ctx.beginPDFPage(nil)
            ctx.draw(try scanImage(lines: Self.scanLines + ["Page marker \(p)"]), in: box)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        if rotation != 0 {
            let doc = try XCTUnwrap(PDFDocument(url: url))
            for i in 0..<doc.pageCount { doc.page(at: i)?.rotation = rotation }
            XCTAssertTrue(doc.write(to: url))
        }
        return url
    }

    /// Mixed 2-page PDF: page 1 scanned with a custom crop box, page 2 born digital, with outline and `/PageLabels`.
    /// Uses CoreGraphics for outline + crop box because `PDFDocument.write(to:)` drops assigned outlines on macOS 27.
    private func mixedDocumentWithLabels(_ name: String = "mixed-labels.pdf") throws -> URL {
        let outlined = scratch.appendingPathComponent("outlined-" + name)
        var box = CGRect(origin: .zero, size: Self.pageSize)
        let ctx = try XCTUnwrap(CGContext(outlined as CFURL, mediaBox: &box, nil))
        var crop = CGRect(x: 10, y: 10, width: 340, height: 268)
        let cropInfo = [kCGPDFContextCropBox as String: Data(bytes: &crop, count: MemoryLayout<CGRect>.size)]
        ctx.beginPDFPage(cropInfo as CFDictionary)
        ctx.draw(try scanImage(), in: box)
        ctx.endPDFPage()
        ctx.beginPDFPage(nil)
        let frame = CTFramesetterCreateFrame(
            CTFramesetterCreateWithAttributedString(NSAttributedString(string: Self.digitalText, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String):
                    CTFontCreateWithName("Helvetica" as CFString, 14, nil)])),
            CFRange(location: 0, length: 0), CGPath(rect: box.insetBy(dx: 36, dy: 36), transform: nil), nil)
        CTFrameDraw(frame, ctx)
        ctx.endPDFPage()
        let children: [[String: Any]] = ["The scan", "The typed page"].enumerated().map { index, label in
            [kCGPDFOutlineTitle as String: label, kCGPDFOutlineDestination as String: index + 1]
        }
        CGPDFContextSetOutline(ctx, [kCGPDFOutlineChildren as String: children] as CFDictionary)
        ctx.closePDF()

        // Inject `/PageLabels` (page 1 = Roman "i", page 2 = Arabic "1") via qpdf --update-from-json.
        let json = try qpdfJSON(outlined)
        let qpdf = try XCTUnwrap(json["qpdf"] as? [Any])
        let objects = try XCTUnwrap(qpdf[1] as? [String: Any])
        let trailer = try XCTUnwrap(objects["trailer"] as? [String: Any])
        let trailerValue = try XCTUnwrap(trailer["value"] as? [String: Any])
        let rootRef = try XCTUnwrap(trailerValue["/Root"] as? String)
        let rootKey = "obj:\(rootRef)"
        let catalogEntry = try XCTUnwrap(objects[rootKey] as? [String: Any])
        var catalogValue = try XCTUnwrap(catalogEntry["value"] as? [String: Any])
        catalogValue["/PageLabels"] = [
            "/Nums": [0, ["/S": "/r"], 1, ["/S": "/D"]]
        ]
        let header = (qpdf.first as? [String: Any]) ?? [:]
        let patchDoc: [String: Any] = [
            "qpdf": [
                ["jsonversion": 2, "pdfversion": header["pdfversion"] ?? "1.4"],
                [rootKey: ["value": catalogValue]]
            ]
        ]
        let patchURL = scratch.appendingPathComponent("labels-patch.json")
        try JSONSerialization.data(withJSONObject: patchDoc).write(to: patchURL)
        let finalURL = scratch.appendingPathComponent(name)
        let qpdfProc = Process()
        qpdfProc.executableURL = try XCTUnwrap(CompressedPage.qpdf)
        qpdfProc.arguments = [outlined.path, "--update-from-json=\(patchURL.path)", finalURL.path]
        try qpdfProc.run()
        qpdfProc.waitUntilExit()
        XCTAssertTrue([0, 3].contains(qpdfProc.terminationStatus))
        return finalURL
    }

    private func pageInfo(_ box: CGRect) -> CFDictionary {
        var rect = box
        return [kCGPDFContextMediaBox as String: Data(bytes: &rect, count: MemoryLayout<CGRect>.size)] as CFDictionary
    }

    private func drawText(_ text: String, at origin: CGPoint, size: CGFloat, in ctx: CGContext) {
        let attributed = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Georgia" as CFString, size, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.05, alpha: 1)])
        ctx.saveGState()
        ctx.textPosition = origin
        CTLineDraw(CTLineCreateWithAttributedString(attributed), ctx)
        ctx.restoreGState()
    }

    /// 3-page scratch book: page 1 portrait, page 2 facing spread, page 3 portrait.
    private func spreadBook(_ name: String = "spread-book.pdf") throws -> URL {
        let url = scratch.appendingPathComponent(name)
        var box = Self.portrait
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(pageInfo(Self.portrait))
        ctx.draw(try scanImage(size: Self.portrait.size), in: Self.portrait)
        ctx.endPDFPage()

        let gutter = Self.spread.width * 0.48
        ctx.beginPDFPage(pageInfo(Self.spread))
        ctx.setFillColor(gray: 0.96, alpha: 1)
        ctx.fill(Self.spread)
        for dx in -10...10 {
            ctx.setFillColor(gray: 0.62 + 0.34 * CGFloat(abs(dx)) / 10, alpha: 1)
            ctx.fill(CGRect(x: gutter + CGFloat(dx), y: 0, width: 1, height: Self.spread.height))
        }
        drawText("Chapter One", at: CGPoint(x: 42, y: 500), size: 22, in: ctx)
        drawText("The archive preserved every ledger", at: CGPoint(x: 42, y: 430), size: 18, in: ctx)
        drawText("Many volumes survived intact across", at: CGPoint(x: 42, y: 345), size: 18, in: ctx)
        drawText("three centuries of municipal care.", at: CGPoint(x: 42, y: 315), size: 18, in: ctx)
        drawText("A second archival claim appears", at: CGPoint(x: gutter + 36, y: 470), size: 18, in: ctx)
        drawText("Clerks indexed each folio by year", at: CGPoint(x: gutter + 36, y: 385), size: 18, in: ctx)
        drawText("and bound them in heavy vellum.", at: CGPoint(x: gutter + 36, y: 355), size: 18, in: ctx)
        ctx.endPDFPage()

        ctx.beginPDFPage(pageInfo(Self.portrait))
        ctx.draw(try scanImage(lines: Self.scanLines + ["Folio Index"], size: Self.portrait.size), in: Self.portrait)
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    @MainActor
    private func builtInProcessor(helperAvailable: @escaping () -> Bool = { CompressedDocument.isHelperAvailable },
                                  checkpoints: ScannedPDFCheckpointStore? = nil) -> ScannedPDFProcessor {
        ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Apple Vision", builtIn: true, pageReader: nil) },
            helperAvailable: helperAvailable,
            checkpoints: checkpoints ?? store
        )
    }

    // MARK: - 1. Pre-compressed JBIG2 PDF (size parity + selectable text)

    @MainActor
    func testE2E1_PreCompressedJBIG2SizeParityAndSelectableText() async throws {
        let source = try jbig2SourcePDF()
        let sourceStreams = try jbig2Streams(source)
        XCTAssertEqual(sourceStreams.count, 1, "fixture must carry a single JBIG2 stream")

        var s = ScannedPDFSettings(readerTag: "appleVision")
        s.rebuildImages = true
        s.useJBIG2 = true
        s.warnDigitalText = false

        let processor = builtInProcessor()
        processor.add([source])
        processor.start(settings: s)
        await processor.waitUntilFinished()

        let job = try XCTUnwrap(processor.jobs.first)
        XCTAssertEqual(job.status, .succeeded, job.message)
        let output = try XCTUnwrap(job.output)
        let beforeBytes = try XCTUnwrap(job.beforeBytes)
        let afterBytes = try XCTUnwrap(job.afterBytes)
        XCTAssertGreaterThan(beforeBytes, 0)
        XCTAssertGreaterThan(afterBytes, 0)

        // C37: source JBIG2 stream is reused byte-for-byte, keeping output near source size (no JPEG blowup).
        let outputStreams = try jbig2Streams(output)
        XCTAssertTrue(sourceStreams.isSubset(of: outputStreams), "C37: source JBIG2 stream must be preserved byte-for-byte")
        XCTAssertLessThan(Double(afterBytes), Double(beforeBytes) * 4.0,
                          "output (\(afterBytes) B) should stay compact relative to tiny 1-page JBIG2 source (\(beforeBytes) B)")

        let doc = try XCTUnwrap(PDFDocument(url: output))
        let text = doc.page(at: 0)?.string ?? ""
        XCTAssertTrue(text.contains("Invoice") || text.contains("Hello"), "selectable text expected: \(text)")
        XCTAssertFalse(try qdfText(output).contains("pdfaid"), "no PDF/A-2b metadata")
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path + ".archivesuite.json"),
                       "no Archive Reader catalogue companion")
    }

    // MARK: - 2. Mixed born-digital + scanned with outline, crop box, printed page numbers, no PDF/A-2b

    @MainActor
    func testE2E2_MixedPassthroughOutlineCropBoxPageLabelsAndNoPDFA() async throws {
        let source = try mixedDocumentWithLabels()
        let sourceDoc = try XCTUnwrap(PDFDocument(url: source))
        XCTAssertEqual(sourceDoc.page(at: 0)?.label, "i")
        XCTAssertEqual(sourceDoc.page(at: 1)?.label, "1")

        var s = ScannedPDFSettings(readerTag: "appleVision")
        s.rebuildImages = true
        s.useJBIG2 = true
        s.warnDigitalText = false

        let processor = builtInProcessor()
        processor.add([source])
        processor.start(settings: s)
        await processor.waitUntilFinished()

        let job = try XCTUnwrap(processor.jobs.first)
        XCTAssertEqual(job.status, .succeeded, job.message)
        let output = try XCTUnwrap(job.output)

        let outDoc = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(outDoc.pageCount, 2)
        XCTAssertTrue((outDoc.page(at: 0)?.string ?? "").contains("committee"),
                      "scanned page 1 should have OCR text")
        XCTAssertTrue((outDoc.page(at: 1)?.string ?? "").contains("born digital"),
                      "born-digital page 2 should pass through")
        XCTAssertTrue(job.notes.joined(separator: " ").localizedCaseInsensitiveContains("already had")
                      || job.notes.joined(separator: " ").localizedCaseInsensitiveContains("copied")
                      || job.notes.joined(separator: " ").localizedCaseInsensitiveContains("passed"),
                      "run notes should mention passthrough: \(job.notes)")

        let outline = try XCTUnwrap(outDoc.outlineRoot)
        XCTAssertEqual((0..<outline.numberOfChildren).compactMap { outline.child(at: $0)?.label },
                       ["The scan", "The typed page"])
        let crop = try XCTUnwrap(outDoc.page(at: 0)).bounds(for: .cropBox)
        XCTAssertEqual(crop.width, 340, accuracy: 0.5)
        XCTAssertEqual(crop.height, 268, accuracy: 0.5)
        XCTAssertEqual(outDoc.page(at: 0)?.label, "i", "printed Roman page label preserved")
        XCTAssertEqual(outDoc.page(at: 1)?.label, "1", "printed Arabic page label preserved")

        let qdf = try qdfText(output)
        XCTAssertTrue(qdf.contains("/PageLabels"), "/PageLabels dictionary preserved")
        XCTAssertFalse(qdf.contains("pdfaid"), "must not stamp PDF/A-2b identification")
        XCTAssertFalse(qdf.contains("archivesuite"), "must not write Archive Reader XMP")
    }

    // MARK: - 3. Annotated PDF (preserve marks + refuse rotated annotated page safely)

    @MainActor
    func testE2E3_AnnotationsPreservedAndRotatedAnnotatedRefusedSafely() async throws {
        // 3a. Upright annotated PDF: highlight + text note preserved with count and bounds.
        let upright = try scannedPDF("annotated.pdf")
        let doc = try XCTUnwrap(PDFDocument(url: upright))
        let page = try XCTUnwrap(doc.page(at: 0))
        let highlightRect = CGRect(x: 36, y: 180, width: 160, height: 22)
        let highlight = PDFAnnotation(bounds: highlightRect, forType: .highlight, withProperties: nil)
        highlight.color = .yellow
        page.addAnnotation(highlight)
        let noteRect = CGRect(x: 220, y: 180, width: 24, height: 24)
        let note = PDFAnnotation(bounds: noteRect, forType: .text, withProperties: nil)
        note.contents = "Check archival citation"
        page.addAnnotation(note)
        XCTAssertTrue(doc.write(to: upright))

        var s = ScannedPDFSettings(readerTag: "appleVision")
        s.preserveAnnotations = true
        s.warnDigitalText = false

        let processor = builtInProcessor()
        processor.add([upright])
        processor.start(settings: s)
        await processor.waitUntilFinished()

        let okJob = try XCTUnwrap(processor.jobs.first)
        XCTAssertEqual(okJob.status, .succeeded, okJob.message)
        let outDoc = try XCTUnwrap(PDFDocument(url: try XCTUnwrap(okJob.output)))
        let outAnnots = try XCTUnwrap(outDoc.page(at: 0)).annotations
        XCTAssertEqual(outAnnots.count, 2, "highlight + note both preserved")
        let outHighlight = try XCTUnwrap(outAnnots.first { $0.type == "Highlight" })
        XCTAssertEqual(outHighlight.bounds.origin.x, highlightRect.origin.x, accuracy: 1.5)
        XCTAssertEqual(outHighlight.bounds.origin.y, highlightRect.origin.y, accuracy: 1.5)
        XCTAssertEqual(outHighlight.bounds.size.width, highlightRect.size.width, accuracy: 1.5)
        XCTAssertTrue((outDoc.page(at: 0)?.string ?? "").contains("committee"))

        // 3b. Rotated (90°) annotated PDF: safely refused rather than misplacing marks.
        let rotated = try scannedPDF("rotated-annotated.pdf", rotation: 90)
        let rotDoc = try XCTUnwrap(PDFDocument(url: rotated))
        let rotPage = try XCTUnwrap(rotDoc.page(at: 0))
        let rotMark = PDFAnnotation(bounds: CGRect(x: 40, y: 120, width: 120, height: 20),
                                    forType: .highlight, withProperties: nil)
        rotMark.color = .yellow
        rotPage.addAnnotation(rotMark)
        XCTAssertTrue(rotDoc.write(to: rotated))

        let rotProcessor = builtInProcessor()
        rotProcessor.add([rotated])
        rotProcessor.start(settings: s)
        await rotProcessor.waitUntilFinished()

        let rotJob = try XCTUnwrap(rotProcessor.jobs.first)
        XCTAssertEqual(rotJob.status, .failed, "rotated annotated page must be refused safely")
        XCTAssertNil(rotJob.output, "refused rotated annotated file must not publish")
        XCTAssertFalse(rotJob.message.isEmpty)
    }

    // MARK: - 4. Multi-file Vision batch invoking bundled visionocr-recognise helper

    @MainActor
    func testE2E4_MultiFileVisionBatchInvokesBundledHelper() async throws {
        // When run with VISIONOCR_HELPER pointing at the built ArchiveProcessor.app/Contents/Resources/visionocr-recognise
        // (or a spy wrapper delegating to it), verify CompressedDocument.isHelperAvailable and real multi-file execution.
        let requireTools = ProcessInfo.processInfo.environment["CLOSEOUT_REQUIRE_TOOLS"] == "1"
        if requireTools {
            XCTAssertTrue(CompressedDocument.isHelperAvailable,
                          "VISIONOCR_HELPER must be runnable when CLOSEOUT_REQUIRE_TOOLS=1")
        } else {
            try XCTSkipIf(!CompressedDocument.isHelperAvailable,
                          "Set VISIONOCR_HELPER to ArchiveProcessor.app/Contents/Resources/visionocr-recognise to test helper invocation")
        }

        let a = try scannedPDF("batch-a.pdf")
        let b = try scannedPDF("batch-b.pdf")

        var s = ScannedPDFSettings(readerTag: "appleVision")
        s.warnDigitalText = false
        s.setConcurrency(2)

        final class Flag: @unchecked Sendable {
            private let lock = NSLock()
            var usedHelper: [Bool] = []
            func record(_ v: Bool) { lock.lock(); usedHelper.append(v); lock.unlock() }
        }
        let flag = Flag()
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Apple Vision", builtIn: true, pageReader: nil) },
            runFile: { req, control, reader, linker, progress in
                flag.record(req.useHelper)
                return await ScannedPDFEngine.run(req, control: control, reader: reader, linker: linker, progress: progress)
            },
            helperAvailable: { CompressedDocument.isHelperAvailable },
            checkpoints: store
        )
        processor.add([a, b])
        processor.start(settings: s)
        await processor.waitUntilFinished()

        XCTAssertEqual(processor.jobs.map(\.status), [.succeeded, .succeeded],
                       processor.jobs.map(\.message).joined(separator: " | "))
        XCTAssertEqual(flag.usedHelper, [true, true], "multi-file built-in Vision batch must invoke the helper")
        for job in processor.jobs {
            let out = try XCTUnwrap(job.output)
            let text = PDFDocument(url: out)?.page(at: 0)?.string ?? ""
            XCTAssertTrue(text.contains("committee"), "helper OCR text missing in \(out.lastPathComponent): \(text)")
        }
        if let markerPath = ProcessInfo.processInfo.environment["CLOSEOUT_HELPER_MARKER"] {
            let lines = (try? String(contentsOfFile: markerPath, encoding: .utf8))?
                .split(separator: "\n") ?? []
            XCTAssertGreaterThanOrEqual(lines.count, 2,
                                        "bundled visionocr-recognise helper must be spawned for both files (saw \(lines.count))")
        }
    }

    // MARK: - 5. Non-Vision PageReader + Archival Photos settings untouched

    @MainActor
    func testE2E5_NonVisionReaderLeavesArchivalPhotosSettingsUntouched() async throws {
        let archivalKeys = ["selectedProvider", "selectedModel", "outputFolderPath", "tagOutput", "useAppleVision"]
        let stdBefore = Dictionary(uniqueKeysWithValues: archivalKeys.map { ($0, UserDefaults.standard.object(forKey: $0) as? String) })
        let (defaults, suiteName) = ThrowawayDefaults.make("ScannedPDFCloseoutE2ETests")
        defer { ThrowawayDefaults.discard(suiteName) }
        let archivalSentinels: [String: String] = [
            "selectedProvider": "Google",
            "selectedModel": "gemini-4-hydrogen",
            "outputFolderPath": "/tmp/archival-photos-sentinel",
            "tagOutput": "enabled"
        ]
        for (k, v) in archivalSentinels { defaults.set(v, forKey: k) }

        var s = ScannedPDFSettingsStore.load(defaults) { "appleVision" }
        s.readerTag = "direct|OpenRouter|qwen/qwen3.6-27b"
        s.warnDigitalText = false
        s.hasCompletedSetup = true
        ScannedPDFSettingsStore.save(s, to: defaults)

        let source = try scannedPDF("non-vision.pdf")
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in
                ScannedPDFRunRoute(name: "Qwen3.6 27B", builtIn: false, pageReader: { _, _ in
                    ScannedPDFPageReading(text: (Self.scanLines + ["Page marker 1"]).joined(separator: "\n"))
                })
            },
            checkpoints: store
        )
        processor.add([source])
        processor.start(settings: ScannedPDFSettingsStore.load(defaults) { "appleVision" })
        await processor.waitUntilFinished()

        let job = try XCTUnwrap(processor.jobs.first)
        XCTAssertEqual(job.status, .succeeded, job.message)
        let out = try XCTUnwrap(job.output)
        let text = PDFDocument(url: out)?.page(at: 0)?.string ?? ""
        XCTAssertTrue(text.contains("committee"), "non-Vision reader text expected: \(text)")
        for (k, expected) in archivalSentinels {
            XCTAssertEqual(defaults.string(forKey: k), expected, "Archival Photos key \(k) must remain untouched")
        }
        XCTAssertNotNil(defaults.object(forKey: ScannedPDFSettingsStore.key),
                        "Scanned PDFs settings must persist only under its own key")
        for key in archivalKeys {
            XCTAssertEqual(UserDefaults.standard.object(forKey: key) as? String, stdBefore[key] ?? nil,
                           "UserDefaults.standard Archival Photos key \(key) must remain untouched")
        }
    }

    // MARK: - 6. Extract text (.txt and .json)

    @MainActor
    func testE2E6_ExtractTextTxtAndJson() async throws {
        let source = try scannedPDF("extract-source.pdf")

        // .txt
        var txtSettings = ScannedPDFSettings(readerTag: "appleVision")
        txtSettings.outputMode = .extractText
        txtSettings.textFormat = .text
        txtSettings.warnDigitalText = false
        let txtProcessor = builtInProcessor()
        txtProcessor.add([source])
        txtProcessor.start(settings: txtSettings)
        await txtProcessor.waitUntilFinished()

        let txtJob = try XCTUnwrap(txtProcessor.jobs.first)
        XCTAssertEqual(txtJob.status, .succeeded, txtJob.message)
        let txtOut = try XCTUnwrap(txtJob.output)
        XCTAssertEqual(txtOut.pathExtension, "txt")
        let txtContent = try String(contentsOf: txtOut, encoding: .utf8)
        XCTAssertTrue(txtContent.contains("committee"), "extracted .txt should contain recognized words: \(txtContent)")

        // .json
        var jsonSettings = txtSettings
        jsonSettings.textFormat = .json
        let jsonProcessor = builtInProcessor()
        jsonProcessor.add([source])
        jsonProcessor.start(settings: jsonSettings)
        await jsonProcessor.waitUntilFinished()

        let jsonJob = try XCTUnwrap(jsonProcessor.jobs.first)
        XCTAssertEqual(jsonJob.status, .succeeded, jsonJob.message)
        let jsonOut = try XCTUnwrap(jsonJob.output)
        XCTAssertEqual(jsonOut.pathExtension, "json")
        let jsonData = try Data(contentsOf: jsonOut)
        let parsed = try JSONSerialization.jsonObject(with: jsonData)
        XCTAssertNotNil(parsed, "extracted .json must be valid JSON")
        let jsonText = String(decoding: jsonData, as: UTF8.self)
        XCTAssertTrue(jsonText.contains("committee"), "extracted .json should contain recognized words")
    }

    // MARK: - 7. Facing-page spread split + mid-book cancel & resume

    @MainActor
    func testE2E7_FacingSpreadSplitWithMidBookCancelAndResume() async throws {
        let source = try spreadBook()
        var s = ScannedPDFSettings(readerTag: "direct|OpenRouter|some/model")
        s.splitFacingSpreads = true
        s.facingSpreadOrder = .leftToRight
        s.warnDigitalText = false

        final class ReadTracker: @unchecked Sendable {
            private let lock = NSLock()
            var pages: [Int] = []
            func record(_ p: Int) -> Int {
                lock.lock(); defer { lock.unlock() }
                pages.append(p)
                return pages.count
            }
            var all: [Int] { lock.lock(); defer { lock.unlock() }; return pages }
        }

        final class CancelBox: @unchecked Sendable {
            private let lock = NSLock()
            private var action: (@MainActor @Sendable () -> Void)?
            func set(_ fn: @escaping @MainActor @Sendable () -> Void) { lock.lock(); action = fn; lock.unlock() }
            private func take() -> (@MainActor @Sendable () -> Void)? { lock.lock(); defer { lock.unlock() }; return action }
            func fire() async {
                if let fn = take() { await MainActor.run { fn() } }
            }
        }

        let expectedPageText: @Sendable (Int) -> String = { page in
            switch page {
            case 1: return Self.scanLines.joined(separator: "\n")
            case 2: return "Chapter One\nThe archive preserved every ledger\nMany volumes survived intact across\nthree centuries of municipal care."
            case 3: return "A second archival claim appears\nClerks indexed each folio by year\nand bound them in heavy vellum."
            default: return (Self.scanLines + ["Folio Index"]).joined(separator: "\n")
            }
        }

        // First run: split 3-page book into 4 pages, cancel synchronously on @MainActor before page 2 returns.
        let firstReads = ReadTracker()
        let cancelBox = CancelBox()
        let firstProcessor = ScannedPDFProcessor(
            resolveRoute: { _ in
                ScannedPDFRunRoute(name: "Test Reader", builtIn: false, pageReader: { _, page in
                    let count = firstReads.record(page)
                    if count == 2 { await cancelBox.fire() }
                    return ScannedPDFPageReading(text: expectedPageText(page))
                })
            },
            checkpoints: store
        )
        cancelBox.set { firstProcessor.cancel() }
        firstProcessor.add([source])
        firstProcessor.start(settings: s)
        await firstProcessor.waitUntilFinished()

        let firstJob = try XCTUnwrap(firstProcessor.jobs.first)
        XCTAssertEqual(firstJob.status, .cancelled, firstJob.message)
        XCTAssertNil(firstJob.output, "cancelled run must not publish partial output")
        XCTAssertEqual(firstReads.all, [1, 2], "first run should stop after page 2")
        let pendingBeforeResume = await firstProcessor.unfinishedRuns()
        XCTAssertEqual(pendingBeforeResume.map(\.pagesRead), [1],
                       "only page 1 was complete when the run stopped")

        // Resume run: reuses page 1, reads pages 2-4, publishes the four-page PDF and removes the checkpoint.
        let resumeReads = ReadTracker()
        let resumeProcessor = ScannedPDFProcessor(
            resolveRoute: { _ in
                ScannedPDFRunRoute(name: "Test Reader", builtIn: false, pageReader: { _, page in
                    _ = resumeReads.record(page)
                    return ScannedPDFPageReading(text: expectedPageText(page))
                })
            },
            checkpoints: store
        )
        resumeProcessor.add([source])
        resumeProcessor.start(settings: s)
        await resumeProcessor.waitUntilFinished()

        let resumedJob = try XCTUnwrap(resumeProcessor.jobs.first)
        XCTAssertEqual(resumedJob.status, .succeeded, resumedJob.message)
        XCTAssertEqual(resumeReads.all, [2, 3, 4], "resume must retry the page interrupted by cancellation")
        let output = try XCTUnwrap(resumedJob.output)
        let outDoc = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(outDoc.pageCount, 4, "3-page book with 1 facing spread becomes 4 pages")
        let expectedKeywords = ["committee", "Chapter One", "archival claim", "Folio Index"]
        for (i, keyword) in expectedKeywords.enumerated() {
            let text = outDoc.page(at: i)?.string ?? ""
            XCTAssertTrue(text.contains(keyword), "page \(i + 1) missing '\(keyword)': \(text)")
        }
        let pendingAfterResume = await resumeProcessor.unfinishedRuns()
        XCTAssertTrue(pendingAfterResume.isEmpty, "checkpoint must be removed after verified publish")
    }
}
#endif
