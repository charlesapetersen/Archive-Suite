import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
// Deliberately not @testable: these checks are what a host app can reach (W52.proc-pdf-kit-surface).
import VisionOCRKit

final class CompressedDocumentTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        try XCTSkipIf(!CompressedPage.missingTools.isEmpty, "jbig2 and qpdf are needed")
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("compressed-document-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    // MARK: - Fixtures

    private static let pageSize = CGSize(width: 360, height: 288)
    private static let scanLines = ["The committee met on Tuesday", "to consider the annual report",
                                    "of the treasurer and auditors."]
    private static let digitalText = "This page was born digital: its words are real text, drawn by a "
        + "word processor rather than photographed, and there are well over one hundred and twenty letters on it."

    /// A 300 DPI greyscale picture of printed lines, as a scanner makes one.
    private func scanImage(lines: [String] = scanLines, size: CGFloat = 60) throws -> CGImage {
        let width = Int(Self.pageSize.width / 72 * 300), height = Int(Self.pageSize.height / 72 * 300)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Times New Roman" as CFString, size, nil)
        for (index, line) in lines.enumerated() {
            let attributed = NSAttributedString(string: line, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)])
            ctx.textPosition = CGPoint(x: 120, y: CGFloat(height) - 2 * size - CGFloat(index) * size * 1.6)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), ctx)
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    /// Page 1 a scan, page 2 born digital; an outline to both and a crop box on page 1. Built by CoreGraphics alone:
    /// on macOS 27.2 `PDFDocument.write(to:)` drops an outline assigned to `outlineRoot` (Tests/main.swift
    /// `authorOutline`).
    private func mixedDocument() throws -> URL {
        let url = scratch.appendingPathComponent("mixed.pdf")
        var box = CGRect(origin: .zero, size: Self.pageSize)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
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
        return url
    }

    /// `url` with every stream uncompressed (bar the images), so its text can be searched.
    private func qdfText(_ url: URL) throws -> String {
        let out = scratch.appendingPathComponent(UUID().uuidString + ".qdf")
        let process = Process()
        process.executableURL = try XCTUnwrap(CompressedPage.qpdf)
        process.arguments = ["--qdf", "--object-streams=disable", url.path, out.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertTrue([0, 3].contains(process.terminationStatus), "qpdf --qdf exited \(process.terminationStatus)")
        return String(decoding: try Data(contentsOf: out), as: UTF8.self)
    }

    /// The raw bytes of every JBIG2-encoded image stream in `url`.
    private func jbig2Streams(_ url: URL) throws -> Set<String> {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = try XCTUnwrap(CompressedPage.qpdf)
        process.arguments = ["--json=2", "--json-stream-data=inline", "--decode-level=none", url.path]
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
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

    private final class Box<T>: @unchecked Sendable {
        var value: T?
    }

    /// `body` on a worker thread, as the engine requires (it asserts it is off the main thread).
    private func offMain<T>(_ body: @escaping @Sendable () throws -> T) throws -> T {
        let box = Box<Result<T, Error>>()
        let done = expectation(description: "off the main thread")
        DispatchQueue.global().async {
            box.value = Result { try body() }
            done.fulfill()
        }
        wait(for: [done], timeout: 300)
        return try XCTUnwrap(box.value).get()
    }

    private func run(_ file: URL, to output: URL, lines: [Int: TextLayer.Lines]? = nil,
                     textPages: [CompressedDocument.TextPage] = []) throws -> CompressedDocument.Result {
        try offMain {
            try CompressedDocument.write(file: file, output: output, options: .defaults, control: RunControl(),
                                         lines: lines, textPages: textPages, textPageReader: "Test reader")
        }
    }

    // MARK: - Checks

    func testWholeDocumentPassesThroughDigitalPageKeepsOutlineAndCropAndWritesNoPDFA() throws {
        let input = try mixedDocument()
        XCTAssertEqual(PDFDocument(url: input)?.outlineRoot?.numberOfChildren, 2, "fixture: the outline")
        XCTAssertTrue(CompressedDocument.hasEmbeddedText(in: input))
        XCTAssertEqual(CompressedDocument.digitalPageRoutes(in: input).passThrough, [2])

        let output = scratch.appendingPathComponent("mixed.ocr.pdf")
        let result = try run(input, to: output)
        XCTAssertEqual(result.outcome, .succeeded, result.message)
        XCTAssertTrue(result.usedJBIG2, "the scan should take the JBIG2 route")
        XCTAssertNotNil(result.passedThroughNote, "C29: the born-digital page is copied through and said so")
        XCTAssertNil(result.digitalTextPageNote)
        XCTAssertNotNil(result.beforeBytes)
        XCTAssertNotNil(result.afterBytes)

        let doc = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(doc.pageCount, 2)
        let scanText = doc.page(at: 0)?.string ?? ""
        XCTAssertTrue(scanText.contains("committee"), "recognised layer: \(scanText)")
        XCTAssertEqual(doc.page(at: 1)?.string?.contains("born digital"), true)
        let outline = try XCTUnwrap(doc.outlineRoot)
        XCTAssertEqual((0..<outline.numberOfChildren).compactMap { outline.child(at: $0)?.label },
                       ["The scan", "The typed page"])
        let crop = try XCTUnwrap(doc.page(at: 0)).bounds(for: .cropBox)
        XCTAssertEqual(crop.width, 340, accuracy: 0.5)
        XCTAssertEqual(crop.height, 268, accuracy: 0.5)
        XCTAssertFalse(try qdfText(output).contains("pdfaid"), "no PDF/A identification")
        // The source is untouched.
        XCTAssertNotNil(PDFDocument(url: input)?.outlineRoot)
    }

    /// A one-page PDF whose page is one 1-bit JBIG2 image, the way ProQuest and JSTOR make theirs: dense with repeated
    /// words and symbol coded against `/JBIG2Globals` (`jbig2 -s -p`), so the same pixels in bytes the engine's own
    /// generic `-p` encoding does not write — a re-encode cannot pass for a kept stream — and fewer of them, which C37
    /// requires before it keeps one (as `Tests/main.swift`'s fixture). Written by hand, offsets and all.
    private func jbig2SourcePage() throws -> URL {
        let encoder = try XCTUnwrap(["/opt/homebrew/bin/jbig2", "/usr/local/bin/jbig2", "/opt/local/bin/jbig2"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }, "jbig2")
        // Strictly two-tone, so the encoder's threshold changes nothing.
        let grey = try scanImage(lines: ["Invoice 98765 Total 420.00"]
                                     + Array(repeating: "Hello OCR World Hello OCR World", count: 15), size: 36)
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
        let png = scratch.appendingPathComponent("bilevel.png")
        let sink = try XCTUnwrap(CGImageDestinationCreateWithURL(png as CFURL, UTType.png.identifier as CFString,
                                                                 1, nil))
        CGImageDestinationAddImage(sink, bilevel, nil)
        XCTAssertTrue(CGImageDestinationFinalize(sink))

        let process = Process()
        process.executableURL = URL(fileURLWithPath: encoder)
        process.arguments = ["-s", "-p", "-b", "root", png.path]
        process.currentDirectoryURL = scratch
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let globals = try Data(contentsOf: scratch.appendingPathComponent("root.sym"))
        let stream = try Data(contentsOf: scratch.appendingPathComponent("root.0000"))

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
        let url = scratch.appendingPathComponent("jbig2-source.pdf")
        try pdf.write(to: url)
        return url
    }

    func testRebuildReusesASourceJBIG2Stream() throws {
        let page = try jbig2SourcePage()
        XCTAssertNotNil(PDFDocument(url: page)?.page(at: 0), "fixture: a readable PDF")
        let source = try jbig2Streams(page)
        XCTAssertEqual(source.count, 1, "fixture: the page carries one JBIG2 stream")

        let output = scratch.appendingPathComponent("jbig2.ocr.pdf")
        let result = try run(page, to: output)
        XCTAssertEqual(result.outcome, .succeeded, result.message)
        XCTAssertTrue(result.usedJBIG2)
        XCTAssertTrue(source.isSubset(of: try jbig2Streams(output)), "C37: the scan's own JBIG2 stream, byte for byte")
        XCTAssertTrue(PDFDocument(url: output)?.page(at: 0)?.string?.contains("Hello") ?? false)
    }

    func testHostLinesAndTextPagesAreWrittenWithoutRecognition() throws {
        let input = try mixedDocument()
        let pdfPage = try XCTUnwrap(PDFDocument(url: input)?.page(at: 0))
        let render = try XCTUnwrap(CompressedDocument.renderPage(pdfPage))
        XCTAssertEqual(Double(render.width), Self.pageSize.width / 72 * CompressedDocument.rebuildDPI(of: pdfPage),
                       accuracy: 1)
        let host = TextLayer.lines([PageLine(text: "zebrafinch quokka", box: CGRect(x: 0.1, y: 0.2, width: 0.7,
                                                                                    height: 0.08),
                                             confidence: 1)])
        let output = scratch.appendingPathComponent("host.ocr.pdf")
        let result = try run(input, to: output, lines: [1: host],
                             textPages: [CompressedDocument.TextPage(page: 1, text: "A reading on its own page")])
        XCTAssertEqual(result.outcome, .succeeded, result.message)
        let doc = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(doc.pageCount, 3, "the text page follows page 1")
        let layer = doc.page(at: 0)?.string ?? ""
        XCTAssertTrue(layer.contains("zebrafinch"), "the host's words: \(layer)")
        XCTAssertFalse(layer.contains("committee"), "nothing was recognised")
        XCTAssertEqual(doc.page(at: 1)?.string?.contains("A reading on its own page"), true)
        XCTAssertEqual(doc.page(at: 2)?.string?.contains("born digital"), true)
    }

    func testHostReadingIsCheckedBeforeAnythingRuns() throws {
        let input = try mixedDocument()
        XCTAssertTrue(CompressedDocument.willRebuild(file: input), "text layer and JBIG2 both rebuild")
        var noJBIG2 = Prefs.Snapshot.defaults
        noJBIG2.useJBIG2 = false
        let scan = scratch.appendingPathComponent("scan-only.pdf")
        var box = CGRect(origin: .zero, size: Self.pageSize)
        let ctx = try XCTUnwrap(CGContext(scan as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        ctx.draw(try scanImage(), in: box)
        ctx.endPDFPage()
        ctx.closePDF()
        XCTAssertFalse(CompressedDocument.willRebuild(file: scan, options: noJBIG2),
                       "no text layer and no JBIG2: the pages are kept, so lines go on the crop box")

        let line = TextLayer.lines([PageLine(text: "word", box: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.05),
                                             confidence: 1)])
        let output = scratch.appendingPathComponent("checked.pdf")
        XCTAssertThrowsError(try run(input, to: output, lines: [0: line]), "a 0-based key") { error in
            guard case CompressedDocument.Failure.linesOutOfRange([0]) = error else {
                return XCTFail("\(error)")
            }
        }
        XCTAssertThrowsError(try run(input, to: output, lines: [1: line],
                                     textPages: [.init(page: 1, text: "a"), .init(page: 1, text: "b")]))
        XCTAssertThrowsError(try run(input, to: output, lines: [1: line], textPages: [.init(page: 3, text: "a")]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "nothing was written")

        // Out of order and with an empty reading: sorted, and the empty one skipped.
        let result = try run(input, to: output, lines: [1: line],
                             textPages: [.init(page: 2, text: "second"), .init(page: 1, text: "  "),
                                         .init(page: 1, text: "first")])
        XCTAssertEqual(result.outcome, .succeeded, result.message)
        XCTAssertEqual(PDFDocument(url: output)?.pageCount, 4)

        // A file it cannot open has no page count: a later page is not "out of range", the engine says why it failed.
        let locked = scratch.appendingPathComponent("locked.pdf")
        let lockedOut = scratch.appendingPathComponent("locked-out.pdf")
        let secret = [kCGPDFContextUserPassword: "pw", kCGPDFContextOwnerPassword: "pw"] as CFDictionary
        let lockedCtx = try XCTUnwrap(CGContext(locked as CFURL, mediaBox: &box, secret))
        lockedCtx.beginPDFPage(nil)
        lockedCtx.draw(try scanImage(), in: box)
        lockedCtx.endPDFPage()
        lockedCtx.closePDF()
        XCTAssertEqual(PDFDocument(url: locked)?.isLocked, true, "fixture: a locked PDF")
        for file in [locked, scratch.appendingPathComponent("missing.pdf")] {
            let failed = try run(file, to: lockedOut, lines: [3: line], textPages: [.init(page: 3, text: "a")])
            XCTAssertEqual(failed.outcome, .failed, file.lastPathComponent)
            XCTAssertFalse(failed.message.isEmpty)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockedOut.path))
    }

    func testExtractTextAndRefusals() throws {
        let input = try mixedDocument()
        let target = scratch.appendingPathComponent("mixed.jsonl")
        let pages = Box<[Int]>()
        let control = RunControl()
        try offMain {
            try CompressedDocument.extractText(from: input, to: target, format: .jsonl, control: control) { done, _ in
                pages.value = (pages.value ?? []) + [done]
            }
        }
        XCTAssertEqual(pages.value, [1, 2])
        let rows = try String(contentsOf: target, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows[0].contains("committee"))

        XCTAssertThrowsError(try offMain {
            try CompressedDocument.extractText(from: input, to: input, format: .text, control: control)
        })
        XCTAssertThrowsError(try offMain { try CompressedDocument.write(file: input, output: input, control: control) },
                             "never writes over the source")
        let link = scratch.appendingPathComponent("hard-link.pdf")
        try FileManager.default.linkItem(at: input, to: link)
        XCTAssertThrowsError(try offMain { try CompressedDocument.write(file: input, output: link, control: control) },
                             "…nor over another name for it")
        // `deep/..` is `sub`, where the link points, not lexically the scratch folder: a different file.
        let sub = scratch.appendingPathComponent("sub/deep", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let pointer = scratch.appendingPathComponent("pointer")
        try FileManager.default.createSymbolicLink(at: pointer, withDestinationURL: sub)
        let dotted = URL(fileURLWithPath: pointer.path + "/../doc.pdf")
        let lexical = scratch.appendingPathComponent("doc.pdf"), real = scratch.appendingPathComponent("sub/doc.pdf")
        let elsewhere = try offMain { try CompressedDocument.write(file: dotted, output: lexical, control: control) }
        XCTAssertEqual(elsewhere.outcome, .failed, "not refused as its own output: sub/doc.pdf is simply missing")
        try FileManager.default.copyItem(at: input, to: real)
        XCTAssertThrowsError(try offMain { try CompressedDocument.write(file: dotted, output: real, control: control) },
                             "the same file reached through the link")

        let cancelled = RunControl()
        cancelled.cancel()
        XCTAssertTrue(cancelled.isCancelled)
        XCTAssertThrowsError(try offMain {
            try CompressedDocument.extractText(from: input, to: target, format: .text, control: cancelled)
        })
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path), "a cancelled run leaves the old output")
    }

    func testSettingsAreValuesNotPreferences() {
        var options = Prefs.Snapshot.defaults
        XCTAssertTrue(options.useJBIG2)
        XCTAssertEqual(options.imageDetail, .sixth)
        options.photoDetail = .maximum
        XCTAssertNotEqual(options, .defaults)
        XCTAssertEqual(Prefs.Preset.photographs.values.imageDetail, .half)
        XCTAssertFalse(Prefs.Preset.typescript.values.languageCorrection)
        XCTAssertEqual(Flattener.Mode.allCases.map(\.id), ["auto", "blackAndWhite", "grayscale"])
        XCTAssertTrue((1...Prefs.maxConcurrency).contains(Prefs.defaultConcurrency))
        _ = CompressedDocument.isHelperAvailable
    }

    /// A page's lines survive a save and read-back whole (W52.proc-pdf-spreads-and-resume's journal).
    func testLinesRoundTripThroughJSON() throws {
        let lines = TextLayer.lines([PageLine(text: "The committee met", box: CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.04),
                                              confidence: 0.9),
                                     PageLine(text: "on Tuesday", box: CGRect(x: 0.1, y: 0.3, width: 0.3, height: 0.04),
                                              confidence: 0.5)])
        let back = try JSONDecoder().decode(TextLayer.Lines.self, from: JSONEncoder().encode(lines))
        XCTAssertEqual(back.lines, lines.lines)
        XCTAssertEqual(back.placement, lines.placement)
    }
}
