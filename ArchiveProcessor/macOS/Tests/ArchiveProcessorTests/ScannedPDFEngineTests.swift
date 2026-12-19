#if DEBUG
import CoreGraphics
import CoreText
import Darwin
import Foundation
import PDFKit
import VisionOCRKit
import XCTest

/// W52.proc-pdf-engine: Scanned PDFs mode's whole-file engine on scratch PDFs, with a fake page reader standing in for
/// `PageReaders.reader` (and the real built-in recognition once). Never the real corpus.
final class ScannedPDFEngineTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        try XCTSkipIf(!CompressedPage.missingTools.isEmpty, "jbig2 and qpdf are needed")
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("scanned-pdf-engine-" + UUID().uuidString)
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

    private func scanImage() throws -> CGImage {
        let width = Int(Self.pageSize.width / 72 * 300), height = Int(Self.pageSize.height / 72 * 300)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Times New Roman" as CFString, 60, nil)
        for (index, line) in Self.scanLines.enumerated() {
            let attributed = NSAttributedString(string: line, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)])
            ctx.textPosition = CGPoint(x: 120, y: CGFloat(height) - 120 - CGFloat(index) * 96)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), ctx)
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    /// Page 1 a scan, page 2 born digital (unless `digital` is false: then a second scan). `password` locks it.
    private func document(_ name: String = "book.pdf", in folder: URL? = nil, digital: Bool = true,
                          password: String? = nil) throws -> URL {
        let url = (folder ?? scratch).appendingPathComponent(name)
        var box = CGRect(origin: .zero, size: Self.pageSize)
        var info: [String: Any] = [:]
        if let password {
            info[kCGPDFContextUserPassword as String] = password
            info[kCGPDFContextOwnerPassword as String] = password
        }
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, info as CFDictionary))
        ctx.beginPDFPage(nil)
        ctx.draw(try scanImage(), in: box)
        ctx.endPDFPage()
        ctx.beginPDFPage(nil)
        if digital {
            let frame = CTFramesetterCreateFrame(
                CTFramesetterCreateWithAttributedString(NSAttributedString(string: Self.digitalText, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String):
                        CTFontCreateWithName("Helvetica" as CFString, 14, nil)])),
                CFRange(location: 0, length: 0), CGPath(rect: box.insetBy(dx: 36, dy: 36), transform: nil), nil)
            CTFrameDraw(frame, ctx)
        } else {
            ctx.draw(try scanImage(), in: box)
        }
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var pages: [Int] = []
        func add(_ page: Int) { lock.lock(); pages.append(page); lock.unlock() }
        var all: [Int] { lock.lock(); defer { lock.unlock() }; return pages }
    }

    /// A reader that returns `text` for every page and records which pages it was asked for.
    private func fakeReader(_ calls: Calls, text: String = scanLines.joined(separator: "\n"),
                            handwritten: Bool = false, failure: String? = nil,
                            onRead: (@Sendable (Int) -> Void)? = nil) -> ScannedPDFEngine.PageReader {
        { image, page in
            XCTAssertGreaterThan(image.width, 1000, "rendered at the rebuild's resolution, not a thumbnail")
            calls.add(page)
            onRead?(page)
            return ScannedPDFPageReading(text: text, handwritten: handwritten, failure: failure)
        }
    }

    /// Every page born digital: real text, no scan.
    private func bornDigital(_ name: String) throws -> URL {
        let url = scratch.appendingPathComponent(name)
        var box = CGRect(origin: .zero, size: Self.pageSize)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0..<2 {
            ctx.beginPDFPage(nil)
            drawDigitalText(in: ctx, box: box)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url
    }

    /// A scan OCR'd before (an Internet Archive or Acrobat scan): every page a full-page image under invisible text.
    private func previouslyOCRdScan(_ name: String) throws -> URL {
        let url = scratch.appendingPathComponent(name)
        var box = CGRect(origin: .zero, size: Self.pageSize)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0..<2 {
            ctx.beginPDFPage(nil)
            ctx.draw(try scanImage(), in: box)
            ctx.setTextDrawingMode(.invisible)
            drawDigitalText(in: ctx, box: box)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url
    }

    private func drawDigitalText(in ctx: CGContext, box: CGRect) {
        let frame = CTFramesetterCreateFrame(
            CTFramesetterCreateWithAttributedString(NSAttributedString(string: Self.digitalText, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String):
                    CTFontCreateWithName("Helvetica" as CFString, 14, nil)])),
            CFRange(location: 0, length: 0), CGPath(rect: box.insetBy(dx: 36, dy: 36), transform: nil), nil)
        CTFrameDraw(frame, ctx)
    }

    private func settings(_ change: (inout ScannedPDFSettings) -> Void = { _ in }) -> ScannedPDFSettings {
        var s = ScannedPDFSettings(readerTag: "direct|OpenRouter|some/model")
        change(&s)
        return s
    }

    private func request(_ source: URL, _ s: ScannedPDFSettings, password: String? = nil) -> ScannedPDFEngine.Request {
        var reserved = Set<String>()
        let destination = ScannedPDFDestination.reserve(for: source, settings: s, outputFolder: nil, reserved: &reserved)
        return ScannedPDFEngine.Request(source: source, destination: destination, password: password, settings: s,
                                        readerName: "Test reader")
    }

    private func qdfText(_ url: URL) throws -> String {
        let out = scratch.appendingPathComponent(UUID().uuidString + ".qdf")
        let process = Process()
        process.executableURL = try XCTUnwrap(CompressedPage.qpdf)
        process.arguments = ["--qdf", "--object-streams=disable", url.path, out.path]
        try process.run()
        process.waitUntilExit()
        defer { try? FileManager.default.removeItem(at: out) }
        return String(decoding: try Data(contentsOf: out), as: UTF8.self)
    }

    private func leftovers(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".scannedpdf-") }
    }

    private func hasFinderTags(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.metadata:_kMDItemUserTags", nil, 0, 0, 0) >= 0
    }

    // MARK: - Intake and names

    func testIntakeExpandsFoldersKeepsPDFsOnlyAndListsEachOnce() throws {
        let folder = scratch.appendingPathComponent("drop/inner", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let a = try document("b 10.pdf", in: folder.deletingLastPathComponent())
        let b = try document("b 2.PDF", in: folder.deletingLastPathComponent())
        let c = try document("c.pdf", in: folder)
        let note = folder.appendingPathComponent("notes.txt")
        try Data("x".utf8).write(to: note)
        try Data().write(to: folder.appendingPathComponent(".hidden.pdf"))

        let first = ScannedPDFIntake.collect([folder.deletingLastPathComponent(), a])
        XCTAssertEqual(first.files.map(\.lastPathComponent), ["b 2.PDF", "b 10.pdf", "c.pdf"])
        XCTAssertEqual(first.ignored.map(\.lastPathComponent), ["notes.txt"])
        let again = ScannedPDFIntake.collect([b, c], existing: first.files)
        XCTAssertTrue(again.files.isEmpty)
    }

    func testDestinationNeverTakesATakenNameOrTheSource() throws {
        let source = try document()
        var reserved = Set<String>()
        let s = settings()
        XCTAssertEqual(ScannedPDFDestination.reserve(for: source, settings: s, outputFolder: nil, reserved: &reserved)
            .lastPathComponent, "book.ocr.pdf")
        XCTAssertEqual(ScannedPDFDestination.reserve(for: source, settings: s, outputFolder: nil, reserved: &reserved)
            .lastPathComponent, "book (2).ocr.pdf", "a name reserved earlier in the run is not handed out again")
        try Data("old".utf8).write(to: scratch.appendingPathComponent("book (3).ocr.pdf"))
        XCTAssertEqual(ScannedPDFDestination.reserve(for: source, settings: s, outputFolder: nil, reserved: &reserved)
            .lastPathComponent, "book (4).ocr.pdf", "an existing file is never chosen")
        // An output folder that is the source's own: `book.pdf` would be the source itself.
        var inFolder = s
        inFolder.besideOriginal = false
        var fresh = Set<String>()
        XCTAssertEqual(ScannedPDFDestination.reserve(for: source, settings: inFolder, outputFolder: scratch,
                                                     reserved: &fresh).lastPathComponent, "book (2).pdf")
        var text = s
        text.outputMode = .extractText
        text.textFormat = .jsonl
        XCTAssertEqual(ScannedPDFDestination.reserve(for: source, settings: text, outputFolder: nil, reserved: &fresh)
            .lastPathComponent, "book.jsonl")
    }

    // MARK: - Searchable PDF with a reader

    func testReaderSkipsBornDigitalPagePlacesTextAndLeavesNoReaderArtifacts() async throws {
        let source = try document()
        let before = try Data(contentsOf: source)
        let calls = Calls()
        let outcome = await ScannedPDFEngine.run(request(source, settings()), control: RunControl(),
                                                 reader: fakeReader(calls))
        XCTAssertEqual(outcome.status, .succeeded, outcome.message)
        XCTAssertEqual(calls.all, [1], "the born-digital page is copied through, never read")
        let output = try XCTUnwrap(outcome.output)
        XCTAssertEqual(output.lastPathComponent, "book.ocr.pdf")
        let doc = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(doc.pageCount, 2, "the reading was placed on the scan: no text page")
        XCTAssertTrue((doc.page(at: 0)?.string ?? "").contains("committee"), doc.page(at: 0)?.string ?? "")
        XCTAssertTrue((doc.page(at: 1)?.string ?? "").contains("born digital"))
        XCTAssertNotNil(outcome.notes.first { $0.lowercased().contains("digital") || $0.contains("through") },
                        "the passthrough is reported: \(outcome.notes)")
        XCTAssertEqual(outcome.beforeBytes, Int64(before.count))
        XCTAssertNotNil(outcome.afterBytes)
        // Nothing of Archive Reader's: no PDF/A claim, no Finder tags; the source untouched; no staging left behind.
        XCTAssertFalse(try qdfText(output).contains("pdfaid"))
        XCTAssertFalse(hasFinderTags(output))
        XCTAssertEqual(try Data(contentsOf: source), before)
        XCTAssertEqual(try leftovers(in: scratch), [])
    }

    func testHandwrittenAndUnplacedReadingsFollowTheirPageOnATextPage() async throws {
        let hand = try document("hand.pdf")
        let handOutcome = await ScannedPDFEngine.run(request(hand, settings()), control: RunControl(),
                                                     reader: fakeReader(Calls(), handwritten: true))
        XCTAssertEqual(handOutcome.status, .succeeded, handOutcome.message)
        let handDoc = try XCTUnwrap(PDFDocument(url: try XCTUnwrap(handOutcome.output)))
        XCTAssertEqual(handDoc.pageCount, 3, "scan, its text page, the born-digital page")
        XCTAssertTrue((handDoc.page(at: 1)?.string ?? "").contains("treasurer"))

        let other = try document("other.pdf")
        let words = "Zebras quietly juggle seven xylophones beneath violet umbrellas tonight"
        let otherOutcome = await ScannedPDFEngine.run(request(other, settings()), control: RunControl(),
                                                      reader: fakeReader(Calls(), text: words))
        XCTAssertEqual(otherOutcome.status, .succeeded, otherOutcome.message)
        let otherDoc = try XCTUnwrap(PDFDocument(url: try XCTUnwrap(otherOutcome.output)))
        XCTAssertEqual(otherDoc.pageCount, 3)
        XCTAssertTrue((otherDoc.page(at: 1)?.string ?? "").contains("xylophones"))
        XCTAssertNotNil(otherOutcome.notes.first { $0.hasPrefix("Page 1 could not be matched") }, "\(otherOutcome.notes)")
    }

    // MARK: - Failures publish nothing

    func testUnreadPageCancelAndLockedFilePublishNothing() async throws {
        let source = try document(digital: false)
        let failed = await ScannedPDFEngine.run(request(source, settings()), control: RunControl(),
                                                reader: fakeReader(Calls(), failure: "the model refused the page"))
        XCTAssertEqual(failed.status, .failed)
        XCTAssertTrue(failed.message.contains("Page 1") && failed.message.contains("refused"), failed.message)

        let control = RunControl()
        let calls = Calls()
        let cancelled = await ScannedPDFEngine.run(request(source, settings()), control: control,
                                                   reader: fakeReader(calls, onRead: { _ in control.cancel() }))
        XCTAssertEqual(cancelled.status, .cancelled)
        XCTAssertEqual(calls.all, [1], "no page is read after Cancel")

        let locked = try document("locked.pdf", password: "secret")
        let noPassword = await ScannedPDFEngine.run(request(locked, settings()), control: RunControl(),
                                                    reader: fakeReader(Calls()))
        XCTAssertEqual(noPassword.status, .needsPassword)
        let wrong = await ScannedPDFEngine.run(request(locked, settings(), password: "nope"), control: RunControl(),
                                               reader: fakeReader(Calls()))
        XCTAssertEqual(wrong.status, .needsPassword)

        let outputs = try FileManager.default.contentsOfDirectory(atPath: scratch.path).filter { $0.contains(".ocr.") }
        XCTAssertEqual(outputs, [], "nothing published by a failed, cancelled or locked run")
        XCTAssertEqual(try leftovers(in: scratch), [])

        let opened = await ScannedPDFEngine.run(request(locked, settings(), password: "secret"), control: RunControl(),
                                                reader: fakeReader(Calls()))
        XCTAssertEqual(opened.status, .succeeded, opened.message)
    }

    func testPublishTakesTheNextNameWhenTheReservedOneAppearsAndNeverReplaces() async throws {
        let source = try document()
        let req = request(source, settings())
        // Something else saves a file at the reserved name while the run is reading.
        let intruder = Data("someone else's file".utf8)
        let outcome = await ScannedPDFEngine.run(req, control: RunControl(), reader: fakeReader(Calls(), onRead: { _ in
            try? intruder.write(to: req.destination)
        }))
        XCTAssertEqual(outcome.status, .succeeded, outcome.message)
        XCTAssertEqual(outcome.output?.lastPathComponent, "book (2).ocr.pdf")
        XCTAssertEqual(try Data(contentsOf: req.destination), intruder)
    }

    func testLinkerResultIsWhatIsPublished() async throws {
        let source = try document()
        let s = settings { $0.linkPrintedNotes = true }
        let marker = Calls()
        let linker: ScannedPDFEngine.Linker = { staged in
            marker.add(1)
            let linked = staged.deletingLastPathComponent().appendingPathComponent("with-note-links.pdf")
            try FileManager.default.copyItem(at: staged, to: linked)
            let handle = try FileHandle(forWritingTo: linked)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data("\n% linked\n".utf8))
            try handle.close()
            return (linked, ["Printed links: 2 notes linked"])
        }
        let outcome = await ScannedPDFEngine.run(request(source, s), control: RunControl(), reader: fakeReader(Calls()),
                                                 linker: linker)
        XCTAssertEqual(outcome.status, .succeeded, outcome.message)
        XCTAssertEqual(marker.all, [1])
        XCTAssertTrue(String(decoding: try Data(contentsOf: try XCTUnwrap(outcome.output)), as: UTF8.self)
            .hasSuffix("% linked\n"))
        XCTAssertTrue(outcome.notes.contains("Printed links: 2 notes linked"))
        XCTAssertEqual(try leftovers(in: scratch), [])

        // Off: the linker is never called.
        let off = await ScannedPDFEngine.run(request(source, settings()), control: RunControl(),
                                             reader: fakeReader(Calls()), linker: linker)
        XCTAssertEqual(off.status, .succeeded)
        XCTAssertEqual(marker.all, [1])
    }

    /// W49.proc-s344-verify (S-345): the opened document is dropped once its pages are read, before the searchable PDF
    /// is written and linked.
    func testOpenedDocumentIsReleasedBeforeWritingAndLinking() async throws {
        let source = try document()
        let held = Calls()
        let linker: ScannedPDFEngine.Linker = { staged in
            held.add(ScannedPDFEngine.heldDocuments.withLock { $0 })
            return (staged, [])
        }
        let before = ScannedPDFEngine.heldDocuments.withLock { $0 }
        let outcome = await ScannedPDFEngine.run(request(source, settings { $0.linkPrintedNotes = true }),
                                                 control: RunControl(), reader: fakeReader(Calls()), linker: linker)
        XCTAssertEqual(outcome.status, .succeeded, outcome.message)
        XCTAssertEqual(held.all, [before], "the run still held its PDFDocument while linking")
    }

    // MARK: - Extract text

    func testExtractTextWithAReaderUsesBornDigitalTextAsIs() async throws {
        let source = try document()
        let json = settings { $0.outputMode = .extractText; $0.textFormat = .json }
        let calls = Calls()
        let outcome = await ScannedPDFEngine.run(request(source, json), control: RunControl(), reader: fakeReader(calls))
        XCTAssertEqual(outcome.status, .succeeded, outcome.message)
        XCTAssertEqual(calls.all, [1])
        let output = try XCTUnwrap(outcome.output)
        XCTAssertEqual(output.lastPathComponent, "book.json")
        let pages = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: output)) as? [[String: Any]])
        XCTAssertEqual(pages.map { $0["page"] as? Int }, [1, 2])
        XCTAssertTrue((pages[0]["text"] as? String ?? "").contains("committee"))
        XCTAssertTrue((pages[1]["text"] as? String ?? "").contains("born digital"))
        XCTAssertFalse((pages[0]["observations"] as? [Any] ?? []).isEmpty, "placed lines carry their boxes")

        let txt = settings { $0.outputMode = .extractText; $0.textFormat = .text }
        let plain = await ScannedPDFEngine.run(request(source, txt), control: RunControl(), reader: fakeReader(Calls()))
        let body = try String(contentsOf: try XCTUnwrap(plain.output), encoding: .utf8)
        XCTAssertTrue(body.contains("(page 2/2) <=="), body)

        let jsonl = settings { $0.outputMode = .extractText; $0.textFormat = .jsonl }
        let linesOut = await ScannedPDFEngine.run(request(source, jsonl), control: RunControl(), reader: fakeReader(Calls()))
        XCTAssertEqual(linesOut.status, .succeeded, linesOut.message)
        let linesBody = try String(contentsOf: try XCTUnwrap(linesOut.output), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: true)
        XCTAssertEqual(linesBody.count, 2)
    }

    func testHandwrittenUnalignedPageDoesNotEmitUnplacedWarning() async throws {
        let hand = try document("hand-unaligned.pdf")
        let words = "Zebras quietly juggle seven xylophones beneath violet umbrellas tonight"
        let outcome = await ScannedPDFEngine.run(request(hand, settings()), control: RunControl(),
                                                 reader: fakeReader(Calls(), text: words, handwritten: true))
        XCTAssertEqual(outcome.status, .succeeded, outcome.message)
        let doc = try XCTUnwrap(PDFDocument(url: try XCTUnwrap(outcome.output)))
        XCTAssertEqual(doc.pageCount, 3)
        XCTAssertNil(outcome.notes.first { $0.contains("could not be matched") }, "\(outcome.notes)")
    }

    func testCorruptLinkerOutputFailsWithoutPublishing() async throws {
        let source = try document("badlink.pdf")
        let s = settings { $0.linkPrintedNotes = true }
        let badLinker: ScannedPDFEngine.Linker = { staged in
            let corrupt = staged.deletingLastPathComponent().appendingPathComponent("corrupt.pdf")
            try Data("not a pdf".utf8).write(to: corrupt)
            return (corrupt, [])
        }
        let outcome = await ScannedPDFEngine.run(request(source, s), control: RunControl(), reader: fakeReader(Calls()),
                                                 linker: badLinker)
        XCTAssertEqual(outcome.status, .failed)
        XCTAssertNil(outcome.output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.appendingPathComponent("badlink.ocr.pdf").path))
        XCTAssertEqual(try leftovers(in: scratch), [])
    }

    func testDestinationSkipsDanglingSymlinkAndPublishHandlesNoExtension() throws {
        let source = try document("plain.pdf")
        let linkURL = scratch.appendingPathComponent("plain.ocr.pdf")
        try FileManager.default.createSymbolicLink(atPath: linkURL.path, withDestinationPath: "/nonexistent/target")
        var reserved = Set<String>()
        XCTAssertEqual(ScannedPDFDestination.reserve(for: source, settings: settings(), outputFolder: nil,
                                                     reserved: &reserved).lastPathComponent, "plain (2).ocr.pdf")

        let staged = scratch.appendingPathComponent("staged-noext")
        try Data("hello".utf8).write(to: staged)
        let preferred = scratch.appendingPathComponent("report")
        try Data("existing".utf8).write(to: preferred)
        let published = try ScannedPDFEngine.publish(staged, preferred: preferred, source: source)
        XCTAssertEqual(published.lastPathComponent, "report (2)")
    }

    // MARK: - The built-in reader

    func testBuiltInReaderRecognisesThePagesItself() async throws {
        let source = try document(digital: false)
        let outcome = await ScannedPDFEngine.run(request(source, settings()), control: RunControl(), reader: nil)
        XCTAssertEqual(outcome.status, .succeeded, outcome.message)
        let doc = try XCTUnwrap(PDFDocument(url: try XCTUnwrap(outcome.output)))
        XCTAssertEqual(doc.pageCount, 2)
        XCTAssertTrue((doc.page(at: 0)?.string ?? "").contains("committee"), doc.page(at: 0)?.string ?? "")
        XCTAssertFalse(try qdfText(try XCTUnwrap(outcome.output)).contains("pdfaid"))
    }

    // MARK: - Adversarial & coordinator coverage

    func testIntakeDedupesSymlinkAliasesAndDestinationReservesCaseInsensitively() throws {
        let dirA = scratch.appendingPathComponent("dirA", isDirectory: true)
        let dirB = scratch.appendingPathComponent("dirB", isDirectory: true)
        let outDir = scratch.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let upper = try document("Report.pdf", in: dirA)
        let lower = try document("report.pdf", in: dirB)
        let aliasDir = scratch.appendingPathComponent("aliasA")
        try FileManager.default.createSymbolicLink(at: aliasDir, withDestinationURL: dirA)
        let viaAlias = aliasDir.appendingPathComponent("Report.pdf")

        let intake = ScannedPDFIntake.collect([upper, viaAlias])
        XCTAssertEqual(intake.files.count, 1, "symlink alias of the same file must be deduped")

        var s = settings()
        s.besideOriginal = false
        var reserved = Set<String>()
        let first = ScannedPDFDestination.reserve(for: upper, settings: s, outputFolder: outDir, reserved: &reserved)
        let second = ScannedPDFDestination.reserve(for: lower, settings: s, outputFolder: outDir, reserved: &reserved)
        XCTAssertEqual(first.lastPathComponent, "Report.pdf")
        XCTAssertEqual(second.lastPathComponent, "report (2).pdf",
                       "case-insensitive collision in shared output folder must get a distinct name")
    }

    func testStagingFilenameDoesNotCollideWithNoteLinkWriterName() async throws {
        let outDir = scratch.appendingPathComponent("out-links", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let source = try document("with-note-links.pdf")
        let s = settings { $0.besideOriginal = false; $0.linkPrintedNotes = true }
        var reserved = Set<String>()
        let dest = ScannedPDFDestination.reserve(for: source, settings: s, outputFolder: outDir, reserved: &reserved)
        XCTAssertEqual(dest.lastPathComponent, "with-note-links.pdf")
        let req = ScannedPDFEngine.Request(source: source, destination: dest, password: nil, settings: s,
                                           readerName: "Test reader", destinationSuffix: ".pdf")
        let linker: ScannedPDFEngine.Linker = { staged in
            // Mirrors PDFNoteLinkWriter.append writing `<staging>/with-note-links.pdf`.
            let linked = staged.deletingLastPathComponent().appendingPathComponent("with-note-links.pdf")
            XCTAssertNotEqual(staged.standardizedFileURL.path, linked.standardizedFileURL.path,
                              "staged path must never collide with PDFNoteLinkWriter output")
            try FileManager.default.copyItem(at: staged, to: linked)
            return (linked, ["Printed links: 1 note linked"])
        }
        let outcome = await ScannedPDFEngine.run(req, control: RunControl(), reader: fakeReader(Calls()), linker: linker)
        XCTAssertEqual(outcome.status, .succeeded, outcome.message)
        XCTAssertEqual(outcome.output?.lastPathComponent, "with-note-links.pdf")
        XCTAssertTrue(outcome.notes.contains("Printed links: 1 note linked"))
    }

    func testRebuildOffOnAllBornDigitalDoesNotEmitBlankPageAlarm() async throws {
        let url = scratch.appendingPathComponent("all-digital.pdf")
        var box = CGRect(origin: .zero, size: Self.pageSize)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0..<2 {
            ctx.beginPDFPage(nil)
            let frame = CTFramesetterCreateFrame(
                CTFramesetterCreateWithAttributedString(NSAttributedString(string: Self.digitalText, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String):
                        CTFontCreateWithName("Helvetica" as CFString, 14, nil)])),
                CFRange(location: 0, length: 0), CGPath(rect: box.insetBy(dx: 36, dy: 36), transform: nil), nil)
            CTFrameDraw(frame, ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()

        let calls = Calls()
        let s = settings { $0.rebuildImages = false }
        let outcome = await ScannedPDFEngine.run(request(url, s), control: RunControl(), reader: fakeReader(calls))
        XCTAssertEqual(outcome.status, .succeeded, outcome.message)
        XCTAssertEqual(calls.all, [], "all born-digital pages skipped")
        XCTAssertFalse(outcome.message.lowercased().contains("no text was found"), outcome.message)
        XCTAssertFalse(outcome.message.lowercased().contains("reduced to nothing"), outcome.message)
    }

    func testExtractTextRendersCropBoxAndBuiltInExtractWorks() async throws {
        let cropped = scratch.appendingPathComponent("cropped.pdf")
        var media = CGRect(x: 0, y: 0, width: 720, height: 576)
        let crop = CGRect(x: 180, y: 144, width: 360, height: 288)
        let ctx = try XCTUnwrap(CGContext(cropped as CFURL, mediaBox: &media, nil))
        let pageInfo: [CFString: Any] = [
            kCGPDFContextMediaBox: NSValue(rect: media),
            kCGPDFContextCropBox: NSValue(rect: crop),
        ]
        ctx.beginPDFPage(pageInfo as CFDictionary)
        ctx.draw(try scanImage(), in: crop)
        ctx.endPDFPage()
        ctx.closePDF()

        final class BoxSize: @unchecked Sendable {
            private let lock = NSLock()
            var width = 0
            func set(_ w: Int) { lock.lock(); width = w; lock.unlock() }
        }
        let seen = BoxSize()
        let txt = settings { $0.outputMode = .extractText; $0.textFormat = .text }
        let outcome = await ScannedPDFEngine.run(request(cropped, txt), control: RunControl(), reader: { image, _ in
            seen.set(image.width)
            return ScannedPDFPageReading(text: "cropped text")
        })
        XCTAssertEqual(outcome.status, .succeeded, outcome.message)
        // Crop box is half the mediaBox width (360pt vs 720pt); rendered width should reflect cropBox (~1500px), not mediaBox (~3000px).
        XCTAssertGreaterThan(seen.width, 0)
        XCTAssertLessThan(seen.width, 2200, "extractText must render cropBox rather than uncropped mediaBox")

        // Built-in extractText (`reader: nil`) on a scanned PDF.
        let scanned = try document("builtin-extract.pdf", digital: false)
        let builtInOut = await ScannedPDFEngine.run(request(scanned, txt), control: RunControl(), reader: nil)
        XCTAssertEqual(builtInOut.status, .succeeded, builtInOut.message)
        let body = try String(contentsOf: try XCTUnwrap(builtInOut.output), encoding: .utf8)
        XCTAssertTrue(body.contains("committee"), body)
    }

    func testProgressIsMonotonicAndBlankOrThrowingReaderHandledCleanly() async throws {
        let source = try document("mono.pdf", digital: false)
        final class Fractions: @unchecked Sendable {
            private let lock = NSLock()
            var values: [Double] = []
            func add(_ v: Double) { lock.lock(); values.append(v); lock.unlock() }
            var all: [Double] { lock.lock(); defer { lock.unlock() }; return values }
        }
        let fractions = Fractions()
        let outcome = await ScannedPDFEngine.run(request(source, settings()), control: RunControl(),
                                                 reader: fakeReader(Calls()), progress: { fractions.add($0) })
        XCTAssertEqual(outcome.status, .succeeded, outcome.message)
        let seq = fractions.all
        XCTAssertEqual(seq.last, 1.0)
        for pair in zip(seq, seq.dropFirst()) {
            XCTAssertLessThanOrEqual(pair.0, pair.1 + 1e-9, "progress must not decrease: \(seq)")
        }

        // Blank page succeeds cleanly with no text page added.
        let blankSrc = try document("blank.pdf")
        let blankOut = await ScannedPDFEngine.run(request(blankSrc, settings()), control: RunControl(),
                                                  reader: fakeReader(Calls(), text: "   "))
        XCTAssertEqual(blankOut.status, .succeeded, blankOut.message)
        XCTAssertEqual(PDFDocument(url: try XCTUnwrap(blankOut.output))?.pageCount, 2)

        // Throwing reader fails cleanly without publishing.
        struct Boom: LocalizedError { var errorDescription: String? { "network exploded" } }
        let throwSrc = try document("throw.pdf")
        let throwOut = await ScannedPDFEngine.run(request(throwSrc, settings()), control: RunControl(),
                                                  reader: { _, _ in throw Boom() })
        XCTAssertEqual(throwOut.status, .failed)
        XCTAssertTrue(throwOut.message.contains("network exploded"), throwOut.message)
        XCTAssertNil(throwOut.output)
    }

    // MARK: - ScannedPDFProcessor coordinator tests

    @MainActor
    func testProcessorCancelDoesNotLaunchNextQueuedJob() async throws {
        let first = try document("first.pdf", digital: false)
        let second = try document("second-locked.pdf", digital: false, password: "secret")
        let started = Calls()
        let gate = AsyncStream<Void>.makeStream()
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Fake", builtIn: false, pageReader: nil) },
            runFile: { req, control, _, _, _ in
                started.add(req.source == first ? 1 : 2)
                gate.continuation.yield()
                while !control.isCancelled && !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(10))
                }
                return ScannedPDFEngine.Outcome(status: .cancelled, message: "Cancelled.")
            }
        )
        processor.add([first, second])
        var s = settings()
        s.warnDigitalText = false
        processor.start(settings: s)

        var iter = gate.stream.makeAsyncIterator()
        _ = await iter.next()
        processor.cancel()
        await processor.waitUntilFinished()

        XCTAssertFalse(processor.isRunning)
        XCTAssertEqual(started.all, [1], "second queued job must never start after cancel")
        XCTAssertEqual(processor.jobs[0].status, .cancelled)
        XCTAssertEqual(processor.jobs[1].status, .queued, "cancelled run must not touch or misclassify remaining jobs")
    }

    @MainActor
    func testProcessorDigitalTextPromptProceedSkipAndRemember() async throws {
        let a = try bornDigital("dig-a.pdf")
        let b = try bornDigital("dig-b.pdf")
        let c = try bornDigital("dig-c.pdf")
        let promptCalls = Calls()
        let ranFiles = Calls()
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Fake", builtIn: false, pageReader: nil) },
            runFile: { req, _, _, _, _ in
                ranFiles.add(req.source == a ? 1 : (req.source == b ? 2 : 3))
                return ScannedPDFEngine.Outcome(status: .succeeded, output: req.destination, message: "Done.")
            }
        )
        processor.add([a, b, c])
        processor.digitalTextPrompt = { job in
            promptCalls.add(1)
            return job.source == a ? .proceed : .skipAll
        }
        var s = settings()
        s.warnDigitalText = true
        processor.start(settings: s)
        await processor.waitUntilFinished()

        XCTAssertEqual(promptCalls.all.count, 2, "skipAll on file 2 must be remembered for file 3")
        XCTAssertEqual(ranFiles.all, [1])
        XCTAssertEqual(processor.jobs.map(\.status), [.succeeded, .skipped, .skipped])
    }

    /// W49.proc-s346-verify (S-347): a previously OCR'd scan, or a scan with one born-digital page, is not asked about;
    /// a born-digital file still is.
    @MainActor
    func testDigitalTextPromptAsksOnlyOfBornDigitalFiles() async throws {
        let ocrd = try previouslyOCRdScan("ocrd.pdf")
        let mixed = try document("mixed.pdf", digital: true)
        let born = try bornDigital("born.pdf")
        let asked = Calls()
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Fake", builtIn: false, pageReader: nil) },
            runFile: { req, _, _, _, _ in
                ScannedPDFEngine.Outcome(status: .succeeded, output: req.destination, message: "Done.")
            }
        )
        processor.add([ocrd, mixed, born])
        processor.digitalTextPrompt = { job in
            asked.add(job.source == ocrd ? 1 : (job.source == mixed ? 2 : 3))
            return .proceed
        }
        var s = settings()
        s.warnDigitalText = true
        processor.start(settings: s)
        await processor.waitUntilFinished()
        XCTAssertEqual(asked.all, [3])
        XCTAssertEqual(processor.jobs.map(\.status), [.succeeded, .succeeded, .succeeded])
    }

    /// W49.proc-s346-verify (S-348): every page read as handwriting goes on a text page, and the run does not say no text
    /// was found.
    func testAllHandwrittenReadingsDoNotReportAnEmptyDocument() async throws {
        let source = try document("all-hand.pdf", digital: false)
        for text in [Self.scanLines.joined(separator: "\n"), "Dear Madam, the parcel came today."] {
            let outcome = await ScannedPDFEngine.run(request(source, settings()), control: RunControl(),
                                                     reader: fakeReader(Calls(), text: text, handwritten: true))
            XCTAssertEqual(outcome.status, .succeeded, outcome.message)
            XCTAssertEqual(PDFDocument(url: try XCTUnwrap(outcome.output))?.pageCount, 4, "two pages and two text pages")
            XCTAssertFalse(outcome.message.lowercased().contains("no text was found"), outcome.message)
            if let output = outcome.output { try FileManager.default.removeItem(at: output) }
        }
        // One handwritten page and one blank page: still not an empty document.
        let mixed = await ScannedPDFEngine.run(request(source, settings()), control: RunControl(), reader: { _, page in
            page == 1 ? ScannedPDFPageReading(text: "Dear Madam, the parcel came today.", handwritten: true)
                : ScannedPDFPageReading(text: "")
        })
        XCTAssertEqual(mixed.status, .succeeded, mixed.message)
        XCTAssertFalse(mixed.message.lowercased().contains("no text was found"), mixed.message)
    }

    /// W49.proc-s346-verify (S-348): on the built-in reader a born-digital page's text is its own, as on a reader's
    /// route; a quarter-turned born-digital page reports its shown width and height on a reader's route.
    func testExtractTextKeepsBornDigitalTextAndTurnedSizes() async throws {
        let source = try document("mixed-extract.pdf", digital: true)
        let own = try XCTUnwrap(PDFDocument(url: source)?.page(at: 1)?.string)
        let json = settings { $0.outputMode = .extractText; $0.textFormat = .json }
        let builtIn = await ScannedPDFEngine.run(request(source, json), control: RunControl(), reader: nil)
        XCTAssertEqual(builtIn.status, .succeeded, builtIn.message)
        let pages = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: try XCTUnwrap(builtIn.output)))
            as? [[String: Any]])
        XCTAssertEqual(pages.count, 2)
        XCTAssertEqual(pages[1]["text"] as? String, own)
        XCTAssertEqual((pages[1]["observations"] as? [Any])?.count, 0, "page 2 was not read again")
        XCTAssertEqual(pages.compactMap { ($0["source"] as? [String: Any])?["path"] as? String }, [source.path, source.path])

        let doc = try XCTUnwrap(PDFDocument(url: source))
        doc.page(at: 1)?.rotation = 90
        let turned = scratch.appendingPathComponent("turned.pdf")
        XCTAssertTrue(doc.write(to: turned))
        let read = await ScannedPDFEngine.run(request(turned, json), control: RunControl(), reader: fakeReader(Calls()))
        XCTAssertEqual(read.status, .succeeded, read.message)
        let turnedPages = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: try XCTUnwrap(read.output)))
            as? [[String: Any]])
        XCTAssertEqual(turnedPages[1]["width"] as? Int, Int(Self.pageSize.height))
        XCTAssertEqual(turnedPages[1]["height"] as? Int, Int(Self.pageSize.width))
    }

    @MainActor
    func testProcessorRetryFailedSetPasswordRevealHelperAndMissingBookmark() async throws {
        let a = try document("retry-a.pdf", digital: false)
        let b = try document("retry-b.pdf", digital: false)
        var revealed: [URL] = []
        final class Recorded: @unchecked Sendable {
            private let lock = NSLock()
            var requests: [ScannedPDFEngine.Request] = []
            func add(_ r: ScannedPDFEngine.Request) { lock.lock(); requests.append(r); lock.unlock() }
            var all: [ScannedPDFEngine.Request] { lock.lock(); defer { lock.unlock() }; return requests }
        }
        let recorded = Recorded()
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Apple Vision", builtIn: true, pageReader: nil) },
            runFile: { req, _, _, _, _ in
                recorded.add(req)
                if req.source == b && req.password != "secret" {
                    return ScannedPDFEngine.Outcome(status: .needsPassword, message: "Locked.")
                }
                return ScannedPDFEngine.Outcome(status: .succeeded, output: req.destination, message: "Done.")
            },
            helperAvailable: { true },
            reveal: { revealed += $0 }
        )
        processor.add([a, b])

        // Missing outputFolderBookmark when besideOriginal == false fails cleanly.
        var badFolder = settings()
        badFolder.besideOriginal = false
        badFolder.outputFolderBookmark = nil
        processor.start(settings: badFolder)
        await processor.waitUntilFinished()
        XCTAssertEqual(processor.jobs.map(\.status), [.failed, .failed])
        XCTAssertTrue(processor.hasRetryable)

        // Retry with besideOriginal == true and concurrency > 1: enables helper; file b needs password.
        var s = settings()
        s.warnDigitalText = false
        s.openWhenDone = true
        s.setConcurrency(2)
        processor.retryFailed(settings: s)
        await processor.waitUntilFinished()

        XCTAssertEqual(processor.jobs[0].status, .succeeded)
        XCTAssertEqual(processor.jobs[1].status, .needsPassword)
        XCTAssertEqual(recorded.all.count, 2)
        XCTAssertTrue(recorded.all.allSatisfy(\.useHelper), "multi-file built-in Vision with concurrency > 1 uses helper")
        XCTAssertEqual(revealed.count, 1)

        // Setting empty password keeps nil; setting "secret" unlocks and retryFailed runs only file b.
        let idB = processor.jobs[1].id
        processor.setPassword("", for: idB)
        XCTAssertEqual(processor.jobs[1].status, .needsPassword, "an empty password writes nothing (S-339)")
        XCTAssertNil(processor.password(for: idB), "empty password must store nil, not empty string")

        processor.setPassword("secret", for: idB)
        processor.retryFailed(settings: s)
        await processor.waitUntilFinished()
        XCTAssertEqual(processor.jobs[0].status, .succeeded)
        XCTAssertEqual(processor.jobs[1].status, .succeeded)
        XCTAssertEqual(recorded.all.last?.password, "secret")
        XCTAssertEqual(recorded.all.last?.useHelper, false, "single remaining file does not need helper")
        XCTAssertEqual(revealed.count, 2)
    }

    @MainActor
    func testStartingAnotherWindowKeepsAnActiveSplitCopy() async throws {
        let a = try document("window-a.pdf", digital: false)
        let b = try document("window-b.pdf", digital: false)
        let splitRoot = scratch.appendingPathComponent("split-work")
        let abandoned = splitRoot.appendingPathComponent(ScannedPDFSpreads.workPrefix + "abandoned")
        let active = splitRoot.appendingPathComponent(ScannedPDFSpreads.workPrefix + "active")
        try FileManager.default.createDirectory(at: abandoned, withIntermediateDirectories: true)
        let split = active.appendingPathComponent("split.pdf")
        let entered = expectation(description: "first window holds a split PDF")
        let hold = AsyncStream<Void>.makeStream()
        let first = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Apple Vision", builtIn: true, pageReader: nil) },
            runFile: { _, _, _, _, _ in
                do {
                    try FileManager.default.createDirectory(at: active, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: a, to: split)
                } catch { return .init(status: .failed, message: error.localizedDescription) }
                entered.fulfill()
                for await _ in hold.stream {}
                return .init(status: FileManager.default.fileExists(atPath: split.path) ? .succeeded : .failed)
            }, checkpoints: nil, splitWorkRoot: splitRoot)
        let second = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Apple Vision", builtIn: true, pageReader: nil) },
            runFile: { _, _, _, _, _ in .init(status: .succeeded) },
            checkpoints: nil, splitWorkRoot: splitRoot)
        let s = settings { $0.warnDigitalText = false }
        first.add([a])
        first.start(settings: s)
        await fulfillment(of: [entered], timeout: 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: abandoned.path))
        second.add([b])
        second.start(settings: s)
        await second.waitUntilFinished()
        XCTAssertEqual(second.jobs.map(\.status), [.succeeded])
        hold.continuation.finish()
        await first.waitUntilFinished()
        XCTAssertEqual(first.jobs.map(\.status), [.succeeded], "the second window removed the first window's split PDF")
    }

    @MainActor
    func testBuiltInExtractTextProcessesOneFileAtATimeWithoutHelper() async throws {
        let a = try document("extract-a.pdf", digital: false)
        let b = try document("extract-b.pdf", digital: false)
        let store = ScannedPDFCheckpointStore(root: scratch.appendingPathComponent("checkpoints"))
        let firstStarted = expectation(description: "first text extraction starts")
        let overlap = expectation(description: "second text extraction starts before first is released")
        overlap.isInverted = true
        let hold = AsyncStream<Void>.makeStream()
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Apple Vision", builtIn: true, pageReader: nil) },
            runFile: { request, _, _, _, _ in
                XCTAssertFalse(request.useHelper, "the searchable PDF helper cannot extract text")
                if request.source == a {
                    firstStarted.fulfill()
                    for await _ in hold.stream {}
                } else {
                    if case .enqueued = hold.continuation.yield(()) { overlap.fulfill() }
                }
                return .init(status: .succeeded)
            }, helperAvailable: { true }, checkpoints: store)
        processor.add([a, b])
        processor.start(settings: settings {
            $0.warnDigitalText = false
            $0.outputMode = .extractText
            $0.setConcurrency(2)
        })
        await fulfillment(of: [firstStarted], timeout: 5)
        await fulfillment(of: [overlap], timeout: 0.5)
        hold.continuation.finish()
        await processor.waitUntilFinished()
        XCTAssertEqual(processor.jobs.map(\.status), [.succeeded, .succeeded])
    }

    // MARK: - Page-kind reader overrides (W52.proc-pdf-page-kind-readers)

    @MainActor
    func testPageKindBuiltInRouteHonoursRunControl() async throws {
        let source = try document("cancelled-kind-route.pdf", digital: false)
        let image = try scanImage()
        let processor = ScannedPDFProcessor(
            resolveRoute: { tag in
                ScannedPDFRunRoute(name: tag, builtIn: tag == "vision", pageReader: nil)
            },
            classifyPage: { _ in .handwritten },
            runFile: { _, control, routed, _, _ in
                // Cancel after the coordinator has created the per-page router.
                control.cancel()
                do {
                    let reader = try XCTUnwrap(routed)
                    _ = try await reader(image, 1)
                    XCTFail("The routed Vision read completed after the run was cancelled")
                } catch is CancellationError {
                    return ScannedPDFEngine.Outcome(status: .cancelled)
                } catch {
                    XCTFail("Expected cancellation, got \(error)")
                }
                return ScannedPDFEngine.Outcome(status: .failed)
            },
            checkpoints: nil
        )
        var s = ScannedPDFSettings(readerTag: "other")
        s.warnDigitalText = false
        s.setPageKindReaderTag("vision", for: .handwritten)
        processor.add([source])
        processor.start(settings: s)
        await processor.waitUntilFinished()
        XCTAssertEqual(processor.jobs.first?.status, .cancelled)
    }

    @MainActor
    func testPageKindOverridesResolveEachTagOnceRoutePagesAndKeepOneModelResident() async throws {
        // 4 scanned pages in one PDF.
        let source = scratch.appendingPathComponent("four-kinds.pdf")
        var box = CGRect(origin: .zero, size: Self.pageSize)
        let ctx = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &box, nil))
        for _ in 1...4 {
            ctx.beginPDFPage(nil)
            ctx.draw(try scanImage(), in: box)
            ctx.endPDFPage()
        }
        ctx.closePDF()

        final class Tracker: @unchecked Sendable {
            private let lock = NSLock()
            var resolvedTags: [String] = []
            var classified = 0
            var reads: [(page: Int, reader: String)] = []
            var activeStages = 0
            var maxActiveStages = 0

            func recordResolve(_ tag: String) { lock.lock(); resolvedTags.append(tag); lock.unlock() }
            func nextClassification() -> Int { lock.lock(); defer { lock.unlock() }; classified += 1; return classified }
            func recordRead(page: Int, reader: String) { lock.lock(); reads.append((page, reader)); lock.unlock() }
            func enterStage() {
                lock.lock()
                activeStages += 1
                maxActiveStages = max(maxActiveStages, activeStages)
                lock.unlock()
            }
            func leaveStage() { lock.lock(); activeStages -= 1; lock.unlock() }
        }
        let tracker = Tracker()

        let processor = ScannedPDFProcessor(
            resolveRoute: { tag in
                tracker.recordResolve(tag)
                if tag == "hand-model" {
                    return ScannedPDFRunRoute(
                        name: "Hand Reader", builtIn: false,
                        pageReader: { _, page in
                            tracker.recordRead(page: page, reader: "hand")
                            return ScannedPDFPageReading(text: Self.scanLines.joined(separator: "\n"),
                                                         handwritten: page == 2)
                        },
                        identity: "id-hand",
                        withStage: { body in
                            tracker.enterStage()
                            await body()
                            tracker.leaveStage()
                        }
                    )
                }
                return ScannedPDFRunRoute(
                    name: "Default Reader", builtIn: false,
                    pageReader: { _, page in
                        tracker.recordRead(page: page, reader: "default")
                        return ScannedPDFPageReading(text: Self.scanLines.joined(separator: "\n"))
                    },
                    identity: "id-default",
                    withStage: { body in
                        tracker.enterStage()
                        await body()
                        tracker.leaveStage()
                    }
                )
            },
            classifyPage: { _ in
                switch tracker.nextClassification() {
                case 1: return .printed
                case 2: return .handwritten
                case 3: return .forms
                default: return nil // unclassified or below minimumConfidence
                }
            },
            checkpoints: nil
        )

        var s = ScannedPDFSettings(readerTag: "default-model")
        s.warnDigitalText = false
        // handwritten and forms share one override tag; printed matches default and should be ignored.
        s.setPageKindReaderTag("hand-model", for: .handwritten)
        s.setPageKindReaderTag("hand-model", for: .forms)
        s.setPageKindReaderTag("default-model", for: .printed)
        XCTAssertEqual(s.activePageKindReaderTags, [.handwritten: "hand-model", .forms: "hand-model"])

        processor.add([source])
        processor.start(settings: s)
        await processor.waitUntilFinished()

        XCTAssertEqual(processor.jobs.first?.status, .succeeded, processor.jobs.first?.message ?? "")
        XCTAssertEqual(tracker.resolvedTags, ["default-model", "hand-model"],
                       "each distinct tag must be resolved once")
        XCTAssertEqual(tracker.maxActiveStages, 1,
                       "at most one managed model stage may be active at a time")
        XCTAssertEqual(tracker.reads.map(\.page), [1, 2, 3, 4])
        XCTAssertEqual(tracker.reads.map(\.reader), ["default", "hand", "hand", "default"],
                       "confident handwritten/forms route to override; printed and low-confidence stay on default")
        let output = try XCTUnwrap(processor.jobs.first?.output)
        let pdf = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(pdf.pageCount, 5, "4 scanned pages + 1 handwritten text page for page 2")
        let textPage = pdf.page(at: 2)?.string ?? ""
        XCTAssertTrue(textPage.contains("Hand Reader"),
                      "handwritten text page should name the handwritten override reader: \(textPage)")

        // Without overrides, classifier is never called.
        let noOverrideClassified = Calls()
        let plainSource = try document("plain-no-override.pdf", digital: false)
        let plainProcessor = ScannedPDFProcessor(
            resolveRoute: { _ in
                ScannedPDFRunRoute(name: "Default", builtIn: false,
                                   pageReader: { _, _ in ScannedPDFPageReading(text: Self.scanLines.joined(separator: "\n")) })
            },
            classifyPage: { _ in
                noOverrideClassified.add(1)
                return .handwritten
            },
            checkpoints: nil
        )
        var plainSettings = ScannedPDFSettings(readerTag: "default-model")
        plainSettings.warnDigitalText = false
        plainProcessor.add([plainSource])
        plainProcessor.start(settings: plainSettings)
        await plainProcessor.waitUntilFinished()
        XCTAssertEqual(plainProcessor.jobs.first?.status, .succeeded)
        XCTAssertTrue(noOverrideClassified.all.isEmpty, "classifier must not run when no overrides are configured")
    }

    @MainActor
    func testPageKindOverrideResolutionFailureAndCheckpointFingerprint() async throws {
        let source = try document("override-fail.pdf", digital: false)
        struct MissingKey: LocalizedError { var errorDescription: String? { "No OpenAI key is saved." } }
        let processor = ScannedPDFProcessor(
            resolveRoute: { tag in
                if tag == "missing-key" {
                    throw MissingKey()
                }
                return ScannedPDFRunRoute(name: "Default", builtIn: false,
                                          pageReader: { _, _ in ScannedPDFPageReading(text: "ok") })
            },
            checkpoints: nil
        )
        var s = ScannedPDFSettings(readerTag: "default-model")
        s.warnDigitalText = false
        s.setPageKindReaderTag("missing-key", for: .handwritten)
        processor.add([source])
        processor.start(settings: s)
        await processor.waitUntilFinished()

        XCTAssertEqual(processor.jobs.first?.status, .failed)
        XCTAssertTrue(processor.jobs.first?.message.contains("No OpenAI key") == true)

        let fpNone = ScannedPDFCheckpointKey.fingerprint(settings: s, readerName: "Default", readerIdentity: "id-a",
                                                         pageKindReaders: [:], spreads: nil, rebuild: false)
        let fpHand = ScannedPDFCheckpointKey.fingerprint(settings: s, readerName: "Default", readerIdentity: "id-a",
                                                         pageKindReaders: ["handwritten": "hand-model|id-h"],
                                                         spreads: nil, rebuild: false)
        let fpHandChanged = ScannedPDFCheckpointKey.fingerprint(settings: s, readerName: "Default", readerIdentity: "id-a",
                                                                pageKindReaders: ["handwritten": "hand-model|id-h2"],
                                                                spreads: nil, rebuild: false)
        let fpVersionChanged = ScannedPDFCheckpointKey.fingerprint(settings: s, readerName: "Default", readerIdentity: "id-a",
                                                                   pageKindReaders: ["handwritten": "hand-model|id-h"],
                                                                   pageKindVersion: "v2|0.8",
                                                                   spreads: nil, rebuild: false)
        XCTAssertNotEqual(fpNone, fpHand)
        XCTAssertNotEqual(fpHand, fpHandChanged)
        XCTAssertNotEqual(fpHand, fpVersionChanged)

        // Built-in Apple Vision default with a handwritten override: printed page uses Vision, handwritten uses override.
        let mixedSrc = scratch.appendingPathComponent("vision-plus-override.pdf")
        var box = CGRect(origin: .zero, size: Self.pageSize)
        let ctx = try XCTUnwrap(CGContext(mixedSrc as CFURL, mediaBox: &box, nil))
        for _ in 1...2 {
            ctx.beginPDFPage(nil)
            ctx.draw(try scanImage(), in: box)
            ctx.endPDFPage()
        }
        ctx.closePDF()

        let overrideCalls = Calls()
        let classifyCalls = Calls()
        let visionProcessor = ScannedPDFProcessor(
            resolveRoute: { tag in
                if tag == "hand-override" {
                    return ScannedPDFRunRoute(
                        name: "Hand Override", builtIn: false,
                        pageReader: { _, page in
                            overrideCalls.add(page)
                            return ScannedPDFPageReading(text: "Handwritten note on page \(page)", handwritten: true)
                        },
                        identity: "id-ho"
                    )
                }
                return ScannedPDFRunRoute(name: "Apple Vision", builtIn: true, pageReader: nil, identity: "vision")
            },
            classifyPage: { _ in
                classifyCalls.add(1)
                return classifyCalls.all.count == 2 ? .handwritten : .printed
            },
            checkpoints: nil
        )
        var vs = ScannedPDFSettings(readerTag: "vision")
        vs.warnDigitalText = false
        vs.setPageKindReaderTag("hand-override", for: .handwritten)
        visionProcessor.add([mixedSrc])
        visionProcessor.start(settings: vs)
        await visionProcessor.waitUntilFinished()

        XCTAssertEqual(visionProcessor.jobs.first?.status, .succeeded, visionProcessor.jobs.first?.message ?? "")
        XCTAssertEqual(overrideCalls.all, [2], "only the handwritten page should use the override")
        let outPDF = try XCTUnwrap(PDFDocument(url: try XCTUnwrap(visionProcessor.jobs.first?.output)))
        XCTAssertEqual(outPDF.pageCount, 3, "2 scanned pages + 1 handwritten text page")
        XCTAssertTrue((outPDF.page(at: 0)?.string ?? "").contains("committee"),
                      "page 1 must be read by Apple Vision")
        let handTextPage = outPDF.page(at: 2)?.string ?? ""
        XCTAssertTrue(handTextPage.contains("Hand Override"), handTextPage)
        XCTAssertTrue(handTextPage.contains("Handwritten note on page 2"), handTextPage)

        // Clearing an override removes it from pageKindReaderTags.
        s.setPageKindReaderTag("", for: .handwritten)
        XCTAssertTrue(s.pageKindReaderTags.isEmpty)
    }
}
#endif
