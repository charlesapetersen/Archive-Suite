import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import XCTest
@testable import VisionOCRKit

final class ScriptTextLayerTests: XCTestCase {
    private struct Sample {
        let name: String
        let text: String
        let font: String
        var rtl = false
        var vertical = false
    }

    private let samples: [Sample] = [
        .init(name: "Arabic", text: "مَرْحَبًا بِالْعَالَمِ", font: "Geeza Pro", rtl: true),
        .init(name: "Hebrew", text: "שָׁלוֹם עולם", font: "Arial Hebrew", rtl: true),
        .init(name: "Hebrew with digits", text: "שלום 1234 עולם", font: "Arial Hebrew", rtl: true),
        .init(name: "Ottoman Turkish", text: "دولت عليهٔ عثمانيه", font: "Geeza Pro", rtl: true),
        .init(name: "Persian", text: "نامهٔ تهران", font: "Geeza Pro", rtl: true),
        .init(name: "Latin with Hebrew", text: "alpha שלום beta", font: "Helvetica"),
        .init(name: "Chinese", text: "歷史檔案記錄", font: "PingFang TC"),
        .init(name: "Korean", text: "한국 역사 기록", font: "Apple SD Gothic Neo"),
        .init(name: "Devanagari", text: "देवनागरी हिन्दी", font: "Devanagari Sangam MN"),
        .init(name: "Japanese vertical", text: "日本語の縦書き", font: "Hiragino Sans", vertical: true),
    ]

    private let pageBox = CGRect(x: 0, y: 0, width: 340, height: 290)
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    private struct Scan: Decodable {
        struct Line: Decodable {
            let text: String
            let x, y, width, height: Double
        }
        let name, image: String
        let lines: [Line]
    }

    func testDirectionalAdvancesAndColumnOrder() throws {
        let cells = try XCTUnwrap(OCRScriptLayout.horizontalCells("שלום 1234 עולם"))
        XCTAssertEqual(String(cells.map(\.character)), "םלוע 1234 םולש")
        let lamed = try XCTUnwrap(cells.first { $0.character == "ל" })
        let vav = try XCTUnwrap(cells.first { $0.character == "ו" })
        XCTAssertGreaterThan(lamed.advance, vav.advance)

        let observations = (0..<8).flatMap { row in
            [0.08, 0.56].map { x in
                SearchableWriter.Observation(boundingBox: .init(x: x, y: 0.15 + Double(row) * 0.045,
                                                              width: 0.33, height: 0.021),
                                             text: "שלום עולם \(row)", confidence: 1)
            }
        }
        let ordered = SearchableWriter.columnOrdered(observations, aspect: 1.4)
        XCTAssertEqual(ordered.prefix(8).map(\.boundingBox.x), Array(repeating: 0.56, count: 8))
        XCTAssertEqual(ordered.suffix(8).map(\.boundingBox.x), Array(repeating: 0.08, count: 8))
        XCTAssertTrue(TextLayer.continuousCJKMatches("日本\n語の縦書き", reading: "日本語の縦書き"))
        XCTAssertFalse(TextLayer.continuousCJKMatches("日本語の縦書き A B", reading: "日本語の縦書き AB"))
        XCTAssertFalse(TextLayer.continuousCJKMatches("한국역사기록", reading: "한국 역사 기록"))

        let shortArabic = SearchableWriter.Observation(
            boundingBox: .init(x: 0.4, y: 0.2, width: 0.3, height: 0.03), text: "رسالة قصيرة", confidence: 0.8)
        XCTAssertTrue(Recogniser.withoutStrayScript([shortArabic]).isEmpty)
        XCTAssertEqual(Recogniser.withoutStrayScript([shortArabic], languages: "ar-SA").map(\.text), [shortArabic.text])
    }

    /// Optional replay of the local bench pages. The manifest pairs each scan
    /// with externally transcribed lines/columns and normalized top-left boxes.
    func testCachedScans() throws {
        guard let path = ProcessInfo.processInfo.environment["W52_SCRIPT_SCAN_MANIFEST"] else {
            throw XCTSkip("Local RTL/CJK scan manifest unavailable")
        }
        let manifest = URL(fileURLWithPath: path)
        let scans = try JSONDecoder().decode([Scan].self, from: Data(contentsOf: manifest))
        XCTAssertFalse(scans.isEmpty)
        let directory = manifest.deletingLastPathComponent()
        for (index, scan) in scans.enumerated() {
            let imageURL = URL(fileURLWithPath: scan.image, relativeTo: directory).absoluteURL
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(imageURL as CFURL, nil))
            let bitmap = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let input = directory.appendingPathComponent("scan-\(index)-ink.pdf")
            let output = directory.appendingPathComponent("scan-\(index)-layer.pdf")
            let scale = 900 / Double(max(bitmap.width, bitmap.height))
            let media = CGRect(x: 0, y: 0, width: (Double(bitmap.width) * scale).rounded(),
                               height: (Double(bitmap.height) * scale).rounded())
            try writeRaster(bitmap, to: input, in: media)
            let lines = scan.lines.map { line in
                PageLine(text: line.text, box: CGRect(x: line.x, y: line.y, width: line.width, height: line.height),
                         confidence: 1)
            }
            try verifyScan(scan, source: input, output: output, lines: lines)
        }
    }

    private func verifyScan(_ scan: Scan, source: URL, output: URL, lines: [PageLine]) throws {
        XCTAssertEqual(try TextLayer.overlayFirstPage(of: source, lines: TextLayer.lines(lines),
            imageFrame: CGRect(x: 0, y: 0, width: 1, height: 1), to: output), 0, scan.name)
        let doc = try XCTUnwrap(PDFDocument(url: output))
        let page = try XCTUnwrap(doc.page(at: 0))
        let pageBox = page.bounds(for: .mediaBox)
        let original = try XCTUnwrap(CGPDFDocument(source as CFURL)?.page(at: 1))
        XCTAssertEqual(try rendered(original), try rendered(XCTUnwrap(page.pageRef)), scan.name)
        let content = normalized(page.string ?? "")
        for line in lines {
            XCTAssertTrue(content.contains(normalized(line.text)), "\(scan.name) PDFKit copy")
            let box = CGRect(x: line.box.minX * pageBox.width,
                             y: (1 - line.box.maxY) * pageBox.height,
                             width: line.box.width * pageBox.width, height: line.box.height * pageBox.height)
            let vertical = OCRScriptLayout.isVertical(SearchableWriter.Observation(
                boundingBox: .init(x: line.box.minX, y: line.box.minY, width: line.box.width, height: line.box.height),
                text: line.text, confidence: 1), aspect: pageBox.height / pageBox.width)
            let selected = drag(on: page, in: box, rtl: Recogniser.readsRightToLeft(line.text), vertical: vertical)
            XCTAssertEqual(normalized(selected?.string ?? ""), normalized(line.text), "\(scan.name) PDFKit drag")
        }
        try verifyExternalTools(output, label: scan.name, expected: lines.map(\.text), wholePage: false)
    }

    func testMultiscriptCopyDragAndRendering() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        for (index, sample) in samples.enumerated() {
            let input = directory.appendingPathComponent("ink-\(index).pdf")
            let output = directory.appendingPathComponent("layer-\(index).pdf")
            let boxes = try writeVisibleSample(sample, to: input)
            let observations = boxes.map { text, box in
                SearchableWriter.Observation(boundingBox: .init(
                    x: box.minX / pageBox.width, y: (pageBox.maxY - box.maxY) / pageBox.height,
                    width: box.width / pageBox.width, height: box.height / pageBox.height),
                    text: text, confidence: 1)
            }
            var layer = GlyphlessPDF()
            var skipped: [SearchableWriter.Unplaced] = []
            let unordered = sample.vertical ? Array(observations.reversed()) : observations
            let stream = SearchableWriter.content(for: 1, observations: unordered, in: pageBox,
                                                  into: &layer, skipped: &skipped)
            XCTAssertTrue(skipped.isEmpty, sample.name)
            layer.finishPage(stream)
            try layer.write(over: input, to: output, isCancelled: { false })

            let document = try XCTUnwrap(PDFDocument(url: output))
            let page = try XCTUnwrap(document.page(at: 0))
            let source = try XCTUnwrap(CGPDFDocument(input as CFURL)?.page(at: 1))
            let original = try rendered(source)
            XCTAssertTrue(stride(from: 0, to: original.count, by: 4).contains { original[$0] < 127 }, sample.name)
            XCTAssertEqual(original, try rendered(XCTUnwrap(page.pageRef)), sample.name)

            let expected = boxes.map(\.0).joined(separator: "\n")
            XCTAssertEqual(normalized(page.string ?? ""), normalized(expected), "\(sample.name) PDFKit copy")
            for (text, ink) in boxes {
                let selected = drag(on: page, in: ink, rtl: sample.rtl, vertical: sample.vertical)
                XCTAssertEqual(normalized(selected?.string ?? ""), normalized(text), "\(sample.name) PDFKit drag")
                let bounds = selected?.bounds(for: page) ?? .null
                XCTAssertGreaterThan(bounds.intersection(ink).width, ink.width * 0.65, sample.name)
                XCTAssertGreaterThan(bounds.intersection(ink).height, ink.height * 0.65, sample.name)
                if sample.vertical {
                    let pitch = ink.height / CGFloat(text.count)
                    let partial = CGRect(x: ink.minX, y: ink.maxY - 2 * pitch,
                                         width: ink.width, height: 2 * pitch)
                    XCTAssertEqual(drag(on: page, in: partial, rtl: false, vertical: true)?.string,
                                   String(text.prefix(2)), "\(sample.name) partial drag")
                }
            }

            try verifyExternalTools(output, label: sample.name, expected: boxes.map(\.0), wholePage: true)
        }
    }

    private func drag(on page: PDFPage, in box: CGRect, rtl: Bool, vertical: Bool) -> PDFSelection? {
        let margin: CGFloat = 0.3
        // PDFKit's drag endpoints pick insertion positions. A point just inside
        // an RTL run can map to the wrong end of its edge glyph.
        let start = vertical ? CGPoint(x: box.midX, y: box.maxY)
            : CGPoint(x: rtl ? box.maxX + margin : box.minX - margin, y: box.midY)
        let end = vertical ? CGPoint(x: box.midX, y: box.minY)
            : CGPoint(x: rtl ? box.minX - margin : box.maxX + margin, y: box.midY)
        return page.selection(from: start, to: end)
    }

    private func verifyExternalTools(_ output: URL, label: String, expected: [String], wholePage: Bool) throws {
        let directory = output.deletingLastPathComponent()
        for (name, arguments) in [("pdftotext", [output.path, "-"]),
                                  ("mutool", ["draw", "-F", "txt", "-o", "-", output.path])] {
            guard let extractor = tool(name) else { continue }
            let actual = try run(extractor, arguments: arguments, in: directory)
            if wholePage {
                let reading = name == "mutool" && label == "Hebrew with digits" ? "עולם 1234 שלום" : expected.joined()
                XCTAssertEqual(externalLetters(actual, reading: reading), externalLetters(reading, reading: reading),
                               "\(label) \(name)")
                XCTAssertEqual(marksAndPunctuation(actual), marksAndPunctuation(reading), "\(label) \(name) marks and punctuation")
            } else {
                for line in expected {
                    XCTAssertTrue(externalLetters(actual, reading: line).contains(externalLetters(line, reading: line)),
                                  "\(label) \(name) line")
                }
                XCTAssertEqual(marksAndPunctuation(actual), marksAndPunctuation(expected.joined()),
                               "\(label) \(name) marks and punctuation")
            }
        }
        if let validator = tool("verapdf") {
            let report = try run(validator, arguments: ["--flavour", "2b", output.path], in: directory)
            XCTAssertTrue(report.contains("isCompliant=\"true\""), "\(label) PDF/A-2b")
        }
    }

    private func writeVisibleSample(_ sample: Sample, to url: URL) throws -> [(String, CGRect)] {
        let imageContext = try bitmap(in: pageBox)
        imageContext.setFillColor(gray: 1, alpha: 1)
        imageContext.fill(pageBox)
        imageContext.setFillColor(gray: 0, alpha: 1)
        let font = CTFontCreateWithName(sample.font as CFString, 22, nil)
        func line(_ text: String) -> CTLine {
            CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font
            ]))
        }
        var boxes: [(String, CGRect)] = []
        if sample.vertical {
            let columns = [sample.text, "明治時代史料"]
            for (index, text) in columns.enumerated() {
                let x = 242 - CGFloat(index) * 45, top: CGFloat = 260, pitch: CGFloat = 26
                for (position, character) in text.enumerated() {
                    imageContext.textPosition = CGPoint(x: x, y: top - 22 - CGFloat(position) * pitch)
                    CTLineDraw(line(String(character)), imageContext)
                }
                boxes.append((text, CGRect(x: x, y: top - CGFloat(text.count) * pitch,
                                           width: 22, height: CGFloat(text.count) * pitch)))
            }
        } else {
            let shaped = line(sample.text)
            let width = CTLineGetTypographicBounds(shaped, nil, nil, nil)
            imageContext.textPosition = CGPoint(x: 55, y: 136)
            CTLineDraw(shaped, imageContext)
            boxes.append((sample.text, CGRect(x: 55, y: 131, width: width, height: 25)))
        }

        try writeRaster(XCTUnwrap(imageContext.makeImage()), to: url, in: pageBox)
        return boxes
    }

    private func writeRaster(_ image: CGImage, to url: URL, in box: CGRect) throws {
        var media = box
        let pdf = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &media,
                                          [kCGPDFContextCreatePDFA: true] as CFDictionary))
        pdf.beginPDFPage(nil)
        pdf.interpolationQuality = .none
        pdf.draw(image, in: box)
        pdf.endPDFPage()
        pdf.closePDF()
    }

    private func bitmap(in box: CGRect) throws -> CGContext {
        try XCTUnwrap(CGContext(data: nil, width: Int(box.width), height: Int(box.height),
                                bitsPerComponent: 8, bytesPerRow: Int(box.width) * 4,
                                space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    }

    private func rendered(_ page: CGPDFPage) throws -> Data {
        let context = try bitmap(in: page.getBoxRect(.mediaBox))
        context.interpolationQuality = .none
        context.drawPDFPage(page)
        return Data(bytes: try XCTUnwrap(context.data), count: context.height * context.bytesPerRow)
    }

    private func normalized(_ text: String) -> String {
        let scalars = text.unicodeScalars.filter { !$0.properties.isWhitespace && !Recogniser.isBidiControl($0) }
        return String(String.UnicodeScalarView(scalars)).precomposedStringWithCanonicalMapping
    }

    // Poppler and MuPDF reverse RTL scalar sequences, whereas PDFKit reverses
    // whole glyphs. Those tools also give neutral punctuation their own bidi
    // order. Check RTL base order and the mark and punctuation inventory, and
    // verify the full logical text with PDFKit.
    private func externalLetters(_ text: String, reading: String) -> String {
        let content = normalized(text)
        guard Recogniser.readsRightToLeft(reading) else { return content }
        return String(String.UnicodeScalarView(content.decomposedStringWithCanonicalMapping.unicodeScalars
            .filter { !$0.properties.isGraphemeExtend && !CharacterSet.punctuationCharacters.contains($0) }))
    }

    private func marksAndPunctuation(_ text: String) -> [UInt32] {
        text.decomposedStringWithCanonicalMapping.unicodeScalars.filter {
            $0.properties.isGraphemeExtend || CharacterSet.punctuationCharacters.contains($0)
        }.map(\.value).sorted()
    }

    private func tool(_ name: String) -> URL? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let local = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path
        return (path.split(separator: ":").map(String.init) + ["/opt/homebrew/bin", local, "/usr/local/bin"])
            .lazy.map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private func run(_ tool: URL, arguments: [String], in dir: URL) throws -> String {
        let log = dir.appendingPathComponent("tool.log")
        try Data().write(to: log)
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        let output = try String(contentsOf: log, encoding: .utf8)
        XCTAssertEqual(process.terminationStatus, 0, "\(tool.lastPathComponent): \(output)")
        return output
    }
}
