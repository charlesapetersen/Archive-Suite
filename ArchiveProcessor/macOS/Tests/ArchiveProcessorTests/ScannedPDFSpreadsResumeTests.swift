#if DEBUG
import CoreGraphics
import CoreText
import Foundation
import PDFKit
import ProcessorCore
import VisionOCRKit
import XCTest

/// W52.proc-pdf-spreads-and-resume: Scanned PDFs mode's facing-page spread splitting and mid-book crash-resume, on
/// scratch PDFs with a fake page reader standing in for `PageReaders.reader`. Never the real corpus.
final class ScannedPDFSpreadsResumeTests: XCTestCase {
    private var scratch: URL!
    private var store: ScannedPDFCheckpointStore!

    override func setUpWithError() throws {
        try XCTSkipIf(!CompressedPage.missingTools.isEmpty, "jbig2 and qpdf are needed")
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("scanned-pdf-spreads-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        store = ScannedPDFCheckpointStore(root: scratch.appendingPathComponent("Checkpoints_NoBackup"))
    }

    override func tearDownWithError() throws {
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    // MARK: - Fixtures

    private static let scanLines = ["The committee met on Tuesday", "to consider the annual report",
                                    "of the treasurer and auditors."]
    private static let portrait = CGRect(x: 0, y: 0, width: 420, height: 600)
    private static let spread = CGRect(x: 0, y: 0, width: 840, height: 600)

    /// A grey bitmap of `scanLines` (a scanned page with no text layer), sized for `box` at 300 dpi.
    private func scanImage(_ box: CGRect, label: String = "") throws -> CGImage {
        let width = Int(box.width / 72 * 300), height = Int(box.height / 72 * 300)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Times New Roman" as CFString, 60, nil)
        for (index, line) in (Self.scanLines + (label.isEmpty ? [] : [label])).enumerated() {
            let attributed = NSAttributedString(string: line, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)])
            ctx.textPosition = CGPoint(x: 120, y: CGFloat(height) - 160 - CGFloat(index) * 96)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), ctx)
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    /// `pages` scanned portrait pages.
    private func scans(_ name: String, pages: Int) throws -> URL {
        let url = scratch.appendingPathComponent(name)
        var box = Self.portrait
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for page in 1...pages {
            ctx.beginPDFPage(nil)
            ctx.draw(try scanImage(Self.portrait, label: "Folio \(page)"), in: Self.portrait)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url
    }

    /// Page 1 a portrait scan, page 2 a 2-up spread (gutter at 48 %, so the left page is the narrower), page 3 a
    /// portrait scan carrying a link annotation (proof the page object came across as it was).
    private func book(_ name: String = "book.pdf", password: String? = nil) throws -> URL {
        let url = scratch.appendingPathComponent(name)
        var box = Self.portrait
        let info = password.map { [kCGPDFContextUserPassword as String: $0, kCGPDFContextOwnerPassword as String: $0] }
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, info as CFDictionary?))
        ctx.beginPDFPage(pageInfo(Self.portrait))
        ctx.draw(try scanImage(Self.portrait), in: Self.portrait)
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
        ctx.draw(try scanImage(Self.portrait, label: "Index"), in: Self.portrait)
        ctx.setURL(URL(string: "https://example.org/finding-aid")! as CFURL,
                   for: CGRect(x: 40, y: 40, width: 120, height: 20))
        ctx.endPDFPage()
        ctx.closePDF()
        return url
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

    /// `url` with a highlight added on `page` (1-based), written to a new file.
    private func highlighted(_ url: URL, page: Int) throws -> URL {
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let target = try XCTUnwrap(doc.page(at: page - 1))
        let mark = PDFAnnotation(bounds: CGRect(x: 40, y: 420, width: 200, height: 24), forType: .highlight,
                                 withProperties: nil)
        mark.color = .yellow
        target.addAnnotation(mark)
        let out = scratch.appendingPathComponent("marked-" + url.lastPathComponent)
        XCTAssertTrue(doc.write(to: out))
        return out
    }

    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var pages: [Int] = []
        func add(_ page: Int) { lock.lock(); pages.append(page); lock.unlock() }
        var all: [Int] { lock.lock(); defer { lock.unlock() }; return pages }
    }

    private func reader(_ calls: Calls, onRead: (@Sendable (Int) -> Void)? = nil) -> ScannedPDFEngine.PageReader {
        { _, page in
            calls.add(page)
            onRead?(page)
            return ScannedPDFPageReading(text: Self.scanLines.joined(separator: "\n"))
        }
    }

    private func settings(_ change: (inout ScannedPDFSettings) -> Void = { _ in }) -> ScannedPDFSettings {
        var s = ScannedPDFSettings(readerTag: "direct|OpenRouter|some/model")
        change(&s)
        return s
    }

    private func request(_ source: URL, _ s: ScannedPDFSettings, spreads: ScannedPDFSpreadPlan? = nil,
                         folder: URL? = nil, journal: Bool = true) throws -> ScannedPDFEngine.Request {
        var reserved = Set<String>()
        var s = s
        if let folder {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            s.besideOriginal = false
        }
        let destination = ScannedPDFDestination.reserve(for: source, settings: s, outputFolder: folder, reserved: &reserved)
        return ScannedPDFEngine.Request(source: source, destination: destination, password: nil, settings: s,
                                        readerName: "Test reader", spreads: spreads,
                                        checkpoints: journal ? store : nil)
    }

    private func journals() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: store.root, includingPropertiesForKeys: nil)) ?? [])
            .filter { !$0.lastPathComponent.hasPrefix(".") }
    }

    private func pageTexts(_ url: URL) throws -> [String] {
        let doc = try XCTUnwrap(PDFDocument(url: url))
        return (0..<doc.pageCount).map { doc.page(at: $0)?.string ?? "" }
    }

    // MARK: - (a) Spreads

    func testSpreadSplitsInOrderKeepsOtherPagesAndPublishes() async throws {
        let source = try book()
        let ltr = try XCTUnwrap(ScannedPDFSpreads.detect(in: source, password: nil, order: .leftToRight))
        XCTAssertEqual(ltr.pageIndices, [1], "only the 2-up page is a spread")

        for (order, plan) in [(FacingSpread.Order.leftToRight, ltr),
                              (.rightToLeft, try XCTUnwrap(ScannedPDFSpreads.detect(in: source, password: nil,
                                                                                    order: .rightToLeft)))] {
            let work = scratch.appendingPathComponent("work-\(order.rawValue)", isDirectory: true)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let out = work.appendingPathComponent("split.pdf")
            let count = try ScannedPDFSpreads.writeSplitCopy(of: source, password: nil, plan: plan, to: out, work: work,
                                                             control: RunControl())
            XCTAssertEqual(count, 4)
            let made = try XCTUnwrap(PDFDocument(url: out))
            let original = try XCTUnwrap(PDFDocument(url: source))
            XCTAssertEqual(made.pageCount, 4)
            // Unsplit pages are the source's own: same size and the link annotation still there.
            XCTAssertEqual(made.page(at: 0)?.bounds(for: .mediaBox), original.page(at: 0)?.bounds(for: .mediaBox))
            XCTAssertEqual(made.page(at: 3)?.bounds(for: .mediaBox), original.page(at: 2)?.bounds(for: .mediaBox))
            XCTAssertEqual(made.page(at: 3)?.annotations.count, 1)
            XCTAssertEqual(made.page(at: 3)?.annotations.first?.type, "Link")
            // The halves: the left page is the narrower (gutter at 48 %), so the order shows in their widths.
            let first = try XCTUnwrap(made.page(at: 1)).bounds(for: .mediaBox)
            let second = try XCTUnwrap(made.page(at: 2)).bounds(for: .mediaBox)
            XCTAssertEqual(first.width + second.width, Self.spread.width, accuracy: 4)
            XCTAssertEqual(first.height, Self.spread.height, accuracy: 1)
            if order == .leftToRight {
                XCTAssertLessThan(first.width, second.width, "left page first")
            } else {
                XCTAssertGreaterThan(first.width, second.width, "right page first")
            }
        }

        // Through the engine: four pages published, all four read (the halves are drawn again, so they have no text),
        // the split reported, and nothing left behind.
        let calls = Calls()
        let outcome = await ScannedPDFEngine.run(try request(source, settings(), spreads: ltr, journal: false),
                                                 control: RunControl(), reader: reader(calls))
        XCTAssertEqual(outcome.status, .succeeded, outcome.message)
        XCTAssertEqual(outcome.pageCount, 4)
        XCTAssertEqual(Set(calls.all), [1, 2, 3, 4])
        XCTAssertTrue(outcome.notes.contains { $0.contains("Page 2 was a facing-page spread") }, "\(outcome.notes)")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(PDFDocument(url: try XCTUnwrap(outcome.output))).pageCount, 4)
        let splitLeftovers = try FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory())
            .filter { $0.hasPrefix("ScannedPDFSplit_NoBackup-") }
        XCTAssertTrue(splitLeftovers.isEmpty, "\(splitLeftovers)")
    }

    /// W49.proc-s346-verify (S-346): an unsplit page whose box Quartz reads a hair differently once qpdf respells it
    /// (`636.05]` against `636.05 ]`, W49.storage-pilot) carries over, and a password holding a newline still works.
    func testSplitCopyKeepsAFractionalBoxAndANewlinePassword() throws {
        // Page 1's box respelled tight in place (same length, so the cross-reference offsets still hold).
        let plain = try book("plain.pdf")
        let qdf = scratch.appendingPathComponent("plain-qdf.pdf")
        let tool = Process()
        tool.executableURL = try XCTUnwrap(CompressedPage.qpdf)
        tool.arguments = ["--qdf", "--object-streams=disable", plain.path, qdf.path]
        try tool.run()
        tool.waitUntilExit()
        var bytes = try Data(contentsOf: qdf)
        let pageOne = try XCTUnwrap(bytes.range(of: Data("%% Page 1\n".utf8)))
        let start = try XCTUnwrap(bytes.range(of: Data("/MediaBox [".utf8), in: pageOne.upperBound..<bytes.endIndex))
        let end = try XCTUnwrap(bytes.range(of: Data("]".utf8), in: start.upperBound..<bytes.endIndex))
        let tight = "[0 0.00900 420 636.05]"
        let span = end.upperBound - start.lowerBound
        let replacement = "/MediaBox" + String(repeating: " ", count: span - 9 - tight.count) + tight
        XCTAssertEqual(replacement.utf8.count, span)
        bytes.replaceSubrange(start.lowerBound..<end.upperBound, with: Data(replacement.utf8))
        let fractional = scratch.appendingPathComponent("fractional.pdf")
        try bytes.write(to: fractional)
        XCTAssertEqual(PDFDocument(url: fractional)?.page(at: 0)?.bounds(for: .mediaBox).height ?? 0, 636.041,
                       accuracy: 1e-6)

        let locked = try book("locked.pdf", password: "se cret")
        for (source, password) in [(fractional, nil as String?), (locked, "se cret")] {
            let plan = try XCTUnwrap(ScannedPDFSpreads.detect(in: source, password: password, order: .leftToRight))
            let work = scratch.appendingPathComponent("work-" + source.lastPathComponent, isDirectory: true)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let out = work.appendingPathComponent("split.pdf")
            XCTAssertEqual(try ScannedPDFSpreads.writeSplitCopy(of: source, password: password, plan: plan, to: out,
                                                                work: work, control: RunControl()), 4)
            XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: work.path).contains("qpdf-password"),
                           "the password file is removed")
        }

        // A password with a line break cannot reach qpdf whole: refused by name, nothing written.
        let broken = try book("broken.pdf", password: "two\nlines")
        let plan = try XCTUnwrap(ScannedPDFSpreads.detect(in: broken, password: "two\nlines", order: .leftToRight))
        let work = scratch.appendingPathComponent("work-broken", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let out = work.appendingPathComponent("split.pdf")
        XCTAssertThrowsError(try ScannedPDFSpreads.writeSplitCopy(of: broken, password: "two\nlines", plan: plan, to: out,
                                                                  work: work, control: RunControl())) {
            XCTAssertTrue($0.localizedDescription.contains("line break"), $0.localizedDescription)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
    }

    /// W49.proc-s346-verify (S-348): Extract text on the built-in reader from a split copy names the source, never the
    /// split copy in its scratch folder.
    func testBuiltInExtractTextFromASplitCopyNamesTheSource() async throws {
        let source = try book()
        let plan = try XCTUnwrap(ScannedPDFSpreads.detect(in: source, password: nil, order: .leftToRight))
        let s = settings {
            $0.outputMode = .extractText
            $0.textFormat = .json
        }
        let outcome = await ScannedPDFEngine.run(try request(source, s, spreads: plan, journal: false),
                                                 control: RunControl(), reader: nil)
        XCTAssertEqual(outcome.status, .succeeded, outcome.message)
        let data = try Data(contentsOf: try XCTUnwrap(outcome.output))
        let pages = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(pages.count, 4)
        let paths = Set(pages.compactMap { ($0["source"] as? [String: Any])?["path"] as? String })
        XCTAssertEqual(paths, [source.path])
    }

    func testAnnotatedSpreadIsRefusedWhileKeepingMarksAndSplitsOtherwise() async throws {
        let source = try highlighted(try book(), page: 2)
        let plan = try XCTUnwrap(ScannedPDFSpreads.detect(in: source, password: nil, order: .leftToRight))
        XCTAssertEqual(plan.pageIndices, [1])

        let calls = Calls()
        let keep = try request(source, settings { $0.preserveAnnotations = true }, spreads: plan)
        let refused = await ScannedPDFEngine.run(keep, control: RunControl(), reader: reader(calls))
        XCTAssertEqual(refused.status, .failed)
        XCTAssertTrue(refused.message.contains("highlights or notes"), refused.message)
        XCTAssertTrue(calls.all.isEmpty, "refused before reading anything")
        XCTAssertFalse(FileManager.default.fileExists(atPath: keep.destination.path))

        // A highlight on a page that is not split is no reason to refuse.
        let elsewhere = try highlighted(try book("other.pdf"), page: 1)
        let otherPlan = try XCTUnwrap(ScannedPDFSpreads.detect(in: elsewhere, password: nil, order: .leftToRight))
        let fine = await ScannedPDFEngine.run(try request(elsewhere, settings { $0.preserveAnnotations = true },
                                                          spreads: otherPlan, journal: false),
                                              control: RunControl(), reader: reader(Calls()))
        XCTAssertEqual(fine.status, .succeeded, fine.message)

        // Not keeping marks: the spread is split.
        let split = await ScannedPDFEngine.run(try request(source, settings(), spreads: plan, journal: false),
                                               control: RunControl(), reader: reader(Calls()))
        XCTAssertEqual(split.status, .succeeded, split.message)
        XCTAssertEqual(split.pageCount, 4)
    }

    @MainActor
    func testProcessorAsksWhichSpreadsToSplit() async throws {
        let source = try book()
        final class Seen: @unchecked Sendable {
            private let lock = NSLock()
            private var _requests: [ScannedPDFEngine.Request] = []
            private var _offered: [Int] = []
            func add(_ r: ScannedPDFEngine.Request) { lock.lock(); _requests.append(r); lock.unlock() }
            func offer(_ pages: [Int]) { lock.lock(); _offered = pages; lock.unlock() }
            var requests: [ScannedPDFEngine.Request] { lock.lock(); defer { lock.unlock() }; return _requests }
            var offered: [Int] { lock.lock(); defer { lock.unlock() }; return _offered }
        }
        let seen = Seen()
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Fake", builtIn: false, pageReader: nil) },
            runFile: { request, _, _, _, _ in
                seen.add(request)
                return ScannedPDFEngine.Outcome(status: .failed, message: "not run")
            },
            checkpoints: store)
        processor.spreadReview = { _, plan in
            seen.offer(plan.pageIndices)
            return []
        }
        processor.add([source])
        processor.start(settings: settings { $0.splitFacingSpreads = true; $0.warnDigitalText = false })
        await processor.waitUntilFinished()
        XCTAssertEqual(seen.offered, [1])
        XCTAssertNil(seen.requests.first?.spreads, "kept whole when none is approved")
        XCTAssertTrue(seen.requests.first?.checkpoints === store)

        processor.spreadReview = nil
        processor.retryFailed(settings: settings { $0.splitFacingSpreads = true; $0.warnDigitalText = false })
        await processor.waitUntilFinished()
        XCTAssertEqual(seen.requests.last?.spreads?.pageIndices, [1], "no review: every spread found is split")
    }

    // MARK: - (b) Cancel and resume

    func testCancelledRunResumesWhereItStoppedAndMatchesAnUninterruptedRun() async throws {
        let source = try scans("four.pdf", pages: 4)
        let s = settings()

        // Uninterrupted, for comparison, into its own folder and with no journal.
        let straight = await ScannedPDFEngine.run(try request(source, s, folder: scratch.appendingPathComponent("straight"),
                                                              journal: false),
                                                  control: RunControl(), reader: reader(Calls()))
        XCTAssertEqual(straight.status, .succeeded, straight.message)

        // Cancelled once page 2 is read and journalled.
        let first = Calls()
        let control = RunControl()
        let stopped = await ScannedPDFEngine.run(try request(source, s), control: control,
                                                 reader: reader(first), progress: { _ in
                                                     if first.all.count == 2 { control.cancel() }
                                                 })
        XCTAssertEqual(stopped.status, .cancelled)
        XCTAssertEqual(first.all, [1, 2])
        XCTAssertEqual(journals().count, 1)
        let journal = try XCTUnwrap(journals().first)
        XCTAssertEqual(ScannedPDFCheckpoint.pageNumbers(in: journal), [1, 2])
        XCTAssertEqual(store.unfinished().map(\.pagesRead), [2])
        XCTAssertEqual(store.unfinished().first?.pageCount, 4)

        // Resumed: only pages 3 and 4 are read, and the result is the uninterrupted run's.
        let second = Calls()
        let resumed = await ScannedPDFEngine.run(try request(source, s), control: RunControl(), reader: reader(second))
        XCTAssertEqual(resumed.status, .succeeded, resumed.message)
        XCTAssertEqual(second.all, [3, 4])
        XCTAssertTrue(resumed.notes.contains { $0.contains("Pages 1 and 2 were read in an earlier run") },
                      "\(resumed.notes)")
        XCTAssertEqual(try pageTexts(try XCTUnwrap(resumed.output)), try pageTexts(try XCTUnwrap(straight.output)))
        XCTAssertTrue(journals().isEmpty, "the journal goes once the result is published")

        // Extract text (JSON, with boxes) resumes to the same bytes too.
        let json = settings { $0.outputMode = .extractText; $0.textFormat = .json }
        let jsonStraight = await ScannedPDFEngine.run(try request(source, json, folder: scratch.appendingPathComponent("j1"),
                                                                  journal: false),
                                                      control: RunControl(), reader: reader(Calls()))
        let jsonControl = RunControl()
        let jsonFirst = Calls()
        _ = await ScannedPDFEngine.run(try request(source, json, folder: scratch.appendingPathComponent("j2")),
                                       control: jsonControl,
                                       reader: reader(jsonFirst), progress: { _ in
                                           if jsonFirst.all.count == 2 { jsonControl.cancel() }
                                       })
        let jsonCalls = Calls()
        let jsonResumed = await ScannedPDFEngine.run(try request(source, json, folder: scratch.appendingPathComponent("j2")),
                                                     control: RunControl(), reader: reader(jsonCalls))
        XCTAssertEqual(jsonCalls.all, [3, 4])
        XCTAssertEqual(try Data(contentsOf: try XCTUnwrap(jsonResumed.output)),
                       try Data(contentsOf: try XCTUnwrap(jsonStraight.output)))
    }

    func testPublishingOneCopyKeepsTheOtherCopiesResumeProgress() async throws {
        let original = try scans("original.pdf", pages: 2)
        let copy = scratch.appendingPathComponent("copy.pdf")
        try FileManager.default.copyItem(at: original, to: copy)
        let s = settings { $0.outputMode = .extractText; $0.textFormat = .json }
        let firstRequest = try request(original, s)
        let secondRequest = try request(copy, s)
        let secondEntered = expectation(description: "the copy has opened its checkpoint and is reading page one")
        let hold = AsyncStream<Void>.makeStream()
        let secondControl = RunControl()
        let secondCalls = Calls()
        let secondReader = reader(secondCalls)
        let second = Task {
            await ScannedPDFEngine.run(secondRequest, control: secondControl, reader: { image, page in
                if page == 1 {
                    secondEntered.fulfill()
                    for await _ in hold.stream {}
                }
                return try await secondReader(image, page)
            }, progress: { _ in if secondCalls.all == [1] { secondControl.cancel() } })
        }
        await fulfillment(of: [secondEntered], timeout: 10)
        let first = await ScannedPDFEngine.run(firstRequest, control: RunControl(), reader: reader(Calls()))
        XCTAssertEqual(first.status, .succeeded, first.message)
        hold.continuation.finish()
        let stopped = await second.value
        XCTAssertEqual(stopped.status, .cancelled)
        XCTAssertEqual(store.unfinished().map(\.source), [copy])
        XCTAssertEqual(store.unfinished().map(\.pagesRead), [1])

        let calls = Calls()
        let resumed = await ScannedPDFEngine.run(secondRequest, control: RunControl(), reader: reader(calls))
        XCTAssertEqual(resumed.status, .succeeded, resumed.message)
        XCTAssertEqual(calls.all, [2])
        XCTAssertTrue(journals().isEmpty)
    }

    // MARK: - (c) Invalidation

    func testMovedLegacyJournalResumesAndAnActiveJournalCannotBePrunedOrReopened() throws {
        let original = try scans("legacy-source.pdf", pages: 1)
        let moved = scratch.appendingPathComponent("moved-source.pdf")
        let hashed = try ScannedPDFCheckpointKey.hash(original)
        let key = ScannedPDFCheckpointKey(sourceSHA256: hashed.sha256, sourceBytes: hashed.bytes, fingerprint: "reader")
        let legacyFolder = store.root.appendingPathComponent(key.digest, isDirectory: true)
        let created = Date(timeIntervalSince1970: 0)
        let manifest = ScannedPDFCheckpointStore.Manifest(
            digest: key.digest, sourcePath: original.path, sourceSHA256: hashed.sha256, sourceBytes: hashed.bytes,
            fingerprint: key.fingerprint, pageCount: 1, created: created, updated: created)
        try FileManager.default.createDirectory(at: legacyFolder, withIntermediateDirectories: true)
        try ScannedPDFCheckpointStore.write(manifest, in: legacyFolder)
        try ScannedPDFCheckpoint(folder: legacyFolder, manifest: manifest)
            .save(ScannedPDFRecognisedPage(number: 1, recognition: Data([1])))
        try FileManager.default.moveItem(at: original, to: moved)

        var active: ScannedPDFCheckpoint? = try store.open(key, source: moved, pageCount: 1, now: created)
        XCTAssertEqual(active?.recognised(1)?.recognition, Data([1]))
        XCTAssertEqual(store.unfinished().map(\.source), [moved])
        let otherReader = ScannedPDFCheckpointKey(sourceSHA256: hashed.sha256, sourceBytes: hashed.bytes,
                                                   fingerprint: "changed reader")
        XCTAssertThrowsError(try store.open(otherReader, source: moved, pageCount: 1))
        store.prune()
        XCTAssertEqual(active?.recognised(1)?.recognition, Data([1]))
        active = nil
        store.prune()
        XCTAssertTrue(journals().isEmpty)
    }

    func testChangedSourceOrReaderDropsTheOldJournal() async throws {
        let source = try scans("changing.pdf", pages: 4)
        func stopAfterTwo(_ s: ScannedPDFSettings) async throws {
            let control = RunControl()
            let outcome = await ScannedPDFEngine.run(try request(source, s), control: control,
                                                     reader: reader(Calls(), onRead: { if $0 == 2 { control.cancel() } }))
            XCTAssertEqual(outcome.status, .cancelled)
        }
        try await stopAfterTwo(settings())
        let before = try XCTUnwrap(journals().first)

        // A different reader: nothing is reused, and the old journal is gone.
        try await stopAfterTwo(settings { $0.readerTag = "direct|OpenRouter|other/model" })
        XCTAssertEqual(journals().count, 1)
        XCTAssertNotEqual(journals().first?.lastPathComponent, before.lastPathComponent)
        let afterReader = try XCTUnwrap(journals().first)

        // The source changed (bytes appended after its end): read from the start again.
        let handle = try FileHandle(forWritingTo: source)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n% edited\n".utf8))
        try handle.close()
        let calls = Calls()
        let outcome = await ScannedPDFEngine.run(
            try request(source, settings { $0.readerTag = "direct|OpenRouter|other/model" }),
            control: RunControl(), reader: reader(calls))
        XCTAssertEqual(outcome.status, .succeeded, outcome.message)
        XCTAssertEqual(calls.all, [1, 2, 3, 4])
        XCTAssertFalse(FileManager.default.fileExists(atPath: afterReader.path))
        XCTAssertTrue(journals().isEmpty)
    }

    func testFingerprintFollowsTheModelBehindTheNameAndTheSplitRefusesAChangedFile() throws {
        let s = settings()
        let a = ScannedPDFCheckpointKey.fingerprint(settings: s, readerName: "Gateway", readerIdentity: "gateway|u|model-a",
                                                    spreads: nil, rebuild: true)
        XCTAssertNotEqual(a, ScannedPDFCheckpointKey.fingerprint(settings: s, readerName: "Gateway",
                                                                 readerIdentity: "gateway|u|model-b", spreads: nil,
                                                                 rebuild: true))
        XCTAssertNotEqual(a, ScannedPDFCheckpointKey.fingerprint(settings: s, readerName: "Gateway",
                                                                 readerIdentity: "gateway|u|model-a", spreads: nil,
                                                                 rebuild: false), "drawn whole-sheet or as shown")
        var moved = s
        moved.besideOriginal = false
        moved.useJBIG2.toggle()
        XCTAssertEqual(a, ScannedPDFCheckpointKey.fingerprint(settings: moved, readerName: "Gateway",
                                                              readerIdentity: "gateway|u|model-a", spreads: nil,
                                                              rebuild: true), "the destination is not a reading setting")

        let source = try book("pinned.pdf")
        let plan = try XCTUnwrap(ScannedPDFSpreads.detect(in: source, password: nil, order: .leftToRight))
        XCTAssertNotNil(plan.sourceSHA256)
        let handle = try FileHandle(forWritingTo: source)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n% edited\n".utf8))
        try handle.close()
        let work = scratch.appendingPathComponent("pinned-work", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        XCTAssertThrowsError(try ScannedPDFSpreads.writeSplitCopy(of: source, password: nil, plan: plan,
                                                                  to: work.appendingPathComponent("split.pdf"),
                                                                  work: work, control: RunControl())) {
            XCTAssertTrue("\($0.localizedDescription)".contains("changed after"), "\($0)")
        }
    }

    // MARK: - (d) Removed only after a verified publish

    func testJournalSurvivesAFailedWriteAndGoesOnlyAfterPublish() async throws {
        let source = try scans("kept.pdf", pages: 3)
        var s = settings()
        s.linkPrintedNotes = true
        let broken: ScannedPDFEngine.Linker = { [scratch] _ in
            let bad = scratch!.appendingPathComponent("broken-\(UUID().uuidString).pdf")
            try Data("not a pdf".utf8).write(to: bad)
            return (bad, [])
        }
        let first = Calls()
        let failed = await ScannedPDFEngine.run(try request(source, s), control: RunControl(), reader: reader(first),
                                                linker: broken)
        XCTAssertEqual(failed.status, .failed)
        XCTAssertEqual(first.all, [1, 2, 3])
        let journal = try XCTUnwrap(journals().first)
        XCTAssertEqual(ScannedPDFCheckpoint.pageNumbers(in: journal), [1, 2, 3], "kept: nothing was published")

        let second = Calls()
        let done = await ScannedPDFEngine.run(try request(source, s), control: RunControl(), reader: reader(second),
                                              linker: { ($0, []) })
        XCTAssertEqual(done.status, .succeeded, done.message)
        XCTAssertTrue(second.all.isEmpty, "every page came from the journal")
        XCTAssertTrue(journals().isEmpty)
    }

    func testPruneDropsAbandonedJournalsAndAnUnreadablePageIsReadAgain() async throws {
        let source = try scans("old.pdf", pages: 2)
        let control = RunControl()
        _ = await ScannedPDFEngine.run(try request(source, settings()), control: control,
                                       reader: reader(Calls(), onRead: { if $0 == 2 { control.cancel() } }))
        let journal = try XCTUnwrap(journals().first)
        // A torn page file is not trusted: it is read again.
        try Data("{\"number\": 1".utf8).write(to: ScannedPDFCheckpoint.url(for: 1, in: journal))
        let calls = Calls()
        let cancelAgain = RunControl()
        _ = await ScannedPDFEngine.run(try request(source, settings()), control: cancelAgain,
                                       reader: reader(calls, onRead: { _ in cancelAgain.cancel() }))
        XCTAssertEqual(calls.all, [1])

        store.prune(now: Date().addingTimeInterval(10 * 24 * 3600))
        XCTAssertEqual(journals().count, 1, "ten days is not abandoned")
        store.prune(now: Date().addingTimeInterval(31 * 24 * 3600))
        XCTAssertTrue(journals().isEmpty, "thirty-one days is")
    }

    // MARK: - (c) Built-in reader crash-resume (W52.proc-pdf-resume-builtin)

    func testBuiltInVisionFailureLeavesOnlyTheSuccessfullyReadBlankPageInTheJournal() async throws {
        let source = try scans("vision-failure.pdf", pages: 2)
        let s = settings { $0.outputMode = .extractText; $0.textFormat = .json }
        var req = try request(source, s)
        let calls = Calls()
        req.visionReader = { _, _, _, _, _ in
            calls.add(1)
            // A successful blank page yields empty lines. A thrown Vision read yields nil.
            return calls.all.count == 1 ? TextLayer.lines([]) : nil
        }
        let outcome = await ScannedPDFEngine.run(req, control: RunControl(), reader: nil)
        XCTAssertEqual(calls.all.count, 2)
        XCTAssertEqual(outcome.status, .failed)
        XCTAssertTrue(outcome.message.contains("Page 2 was not read"), outcome.message)
        XCTAssertNil(outcome.output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: req.destination.path))
        let journal = try XCTUnwrap(journals().first)
        XCTAssertEqual(ScannedPDFCheckpoint.pageNumbers(in: journal), [1])

        // Retry with the live Vision reader. Only the failed page should be read again.
        let retried = await ScannedPDFEngine.run(try request(source, s), control: RunControl(), reader: nil)
        XCTAssertEqual(retried.status, .succeeded, retried.message)
        XCTAssertTrue(retried.notes.contains { $0.contains("Page 1 was read in an earlier run") })
        let output = try Data(contentsOf: XCTUnwrap(retried.output))
        let pages = try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? [[String: Any]])
        XCTAssertEqual(pages.first?["text"] as? String, "")
        XCTAssertTrue((pages.last?["text"] as? String ?? "").contains("committee"))
        XCTAssertTrue(journals().isEmpty)
    }

    func testCancellationDuringVisionPlacementLeavesThePageUnjournalled() async throws {
        let source = try scans("cancelled-placement.pdf", pages: 2)
        var req = try request(source, settings())
        let control = RunControl()
        let placements = Calls()
        req.visionReader = { _, _, _, _, isCancelled in
            placements.add(1)
            XCTAssertFalse(isCancelled())
            if placements.all.count == 2 {
                control.cancel()
                XCTAssertTrue(isCancelled(), "Vision's off-thread read must see the run's cancellation")
            }
            return TextLayer.lines([])
        }
        let calls = Calls()
        let stopped = await ScannedPDFEngine.run(req, control: control, reader: reader(calls))
        XCTAssertEqual(calls.all, [1, 2])
        XCTAssertEqual(placements.all.count, 2)
        XCTAssertEqual(stopped.status, .cancelled, stopped.message)
        XCTAssertNil(stopped.output)
        let journal = try XCTUnwrap(journals().first)
        XCTAssertEqual(ScannedPDFCheckpoint.pageNumbers(in: journal), [1])
    }

    func testBuiltInReaderCancelledFourPageRunResumesFromJournal() async throws {
        let source = try scans("builtin-four.pdf", pages: 4)
        var s = ScannedPDFSettings(readerTag: "direct|Apple Vision|apple-vision")
        s.warnDigitalText = false

        // Single-file built-in run (`reader: nil`, `useHelper: false`) with a checkpoint store: the engine recognises
        // in-process and journals each page; cancel once two pages are journalled.
        let cancelAfterTwo = RunControl()
        var req1 = try request(source, s, journal: true)
        req1.readerName = "Apple Vision"
        req1.readerIdentity = "Apple Vision"
        req1.useHelper = false
        let root = store.root
        let stopped = await ScannedPDFEngine.run(req1, control: cancelAfterTwo, reader: nil, progress: { _ in
            let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            if folders.contains(where: { ScannedPDFCheckpoint.pageNumbers(in: $0).count >= 2 }) { cancelAfterTwo.cancel() }
        })
        XCTAssertEqual(stopped.status, .cancelled, stopped.message)
        XCTAssertNil(stopped.output)
        let unfinished = store.unfinished()
        XCTAssertEqual(unfinished.count, 1)
        XCTAssertEqual(unfinished.first?.pageCount, 4)
        let journal = try XCTUnwrap(journals().first)
        let journalled = ScannedPDFCheckpoint.pageNumbers(in: journal)
        XCTAssertEqual(unfinished.first?.pagesRead, journalled.count)
        XCTAssertTrue(journalled.count >= 2 && journalled.count < 4, "\(journalled)")
        XCTAssertEqual(journalled, Array(1...max(journalled.count, 1)))

        // Resume: the journalled pages come back; the rest are recognised; journal deleted on publish.
        var req2 = try request(source, s, journal: true)
        req2.readerName = "Apple Vision"
        req2.readerIdentity = "Apple Vision"
        req2.useHelper = false
        let resumed = await ScannedPDFEngine.run(req2, control: RunControl(), reader: nil)
        XCTAssertEqual(resumed.status, .succeeded, resumed.message)
        XCTAssertTrue(resumed.notes.contains { $0.contains("read in an earlier run that did not finish") },
                      "\(resumed.notes)")
        let outURL = try XCTUnwrap(resumed.output)
        let texts = try pageTexts(outURL)
        XCTAssertEqual(texts.count, 4)
        for (i, text) in texts.enumerated() {
            XCTAssertTrue(text.contains("committee"), "page \(i + 1) missing expected text: \(text)")
            XCTAssertTrue(text.contains("Folio \(i + 1)"), "page \(i + 1) missing folio label: \(text)")
        }
        XCTAssertTrue(journals().isEmpty, "journal must be deleted once published")

        // Multi-file helper run (`useHelper: true`) that finishes: its journal is deleted once published.
        let helperSrc = try scans("builtin-helper.pdf", pages: 1)
        var helperReq = try request(helperSrc, s, journal: true)
        helperReq.readerName = "Apple Vision"
        helperReq.readerIdentity = "Apple Vision"
        helperReq.useHelper = true
        let helperOut = await ScannedPDFEngine.run(helperReq, control: RunControl(), reader: nil)
        XCTAssertEqual(helperOut.status, .succeeded, helperOut.message)
        XCTAssertTrue(journals().isEmpty)
    }

    // MARK: - (d) Multi-file helper run crash-resume (W52.proc-pdf-resume-helper)

    /// The helper the app bundles, beside this test bundle once the app is built; nil: the engine recognises in-process.
    private static func builtHelper() -> String? {
        if let set = ProcessInfo.processInfo.environment["VISIONOCR_HELPER"] { return set }
        let products = Bundle(for: ScannedPDFSpreadsResumeTests.self).bundleURL.deletingLastPathComponent()
        let helper = products.appendingPathComponent("ArchiveProcessor.app/Contents/Resources/visionocr-recognise")
        return FileManager.default.isExecutableFile(atPath: helper.path) ? helper.path : nil
    }

    func testHelperRunCancelledMidFileResumesFromJournalAndJournallingIsCheap() async throws {
        let helper = Self.builtHelper()
        if let helper, ProcessInfo.processInfo.environment["VISIONOCR_HELPER"] == nil {
            setenv("VISIONOCR_HELPER", helper, 1)
        }
        defer { if helper != nil { unsetenv("VISIONOCR_HELPER") } }
        let source = try scans("helper-four.pdf", pages: 4)
        var s = ScannedPDFSettings(readerTag: "direct|Apple Vision|apple-vision")
        s.warnDigitalText = false
        func helperRequest() throws -> ScannedPDFEngine.Request {
            var req = try request(source, s, journal: true)
            req.readerName = "Apple Vision"
            req.readerIdentity = "Apple Vision"
            req.useHelper = true
            return req
        }

        // Cancel once the helper has finished two pages: each is journalled as the helper announces it.
        let stop = RunControl()
        let root = store.root
        let started = Date()
        let stopped = await ScannedPDFEngine.run(try helperRequest(), control: stop, reader: nil, progress: { _ in
            let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            if folders.contains(where: { ScannedPDFCheckpoint.pageNumbers(in: $0).count >= 2 }) { stop.cancel() }
        })
        let firstSeconds = Date().timeIntervalSince(started)
        XCTAssertEqual(stopped.status, .cancelled, stopped.message)
        XCTAssertNil(stopped.output)
        let journal = try XCTUnwrap(journals().first)
        let journalled = ScannedPDFCheckpoint.pageNumbers(in: journal)
        XCTAssertGreaterThanOrEqual(journalled.count, 2, "pages finished before the stop are journalled")
        XCTAssertLessThan(journalled.count, 4, "the stop came before the last page")
        XCTAssertEqual(store.unfinished().first?.pageCount, 4)

        // What a page's journal entry costs, against what reading it costs (the owner's measurement ask).
        let checkpoint = ScannedPDFCheckpoint(folder: journal, manifest: try XCTUnwrap(ScannedPDFCheckpointStore.manifest(in: journal)))
        let sample = try XCTUnwrap(checkpoint.recognised(journalled[0]))
        let scratchJournal = ScannedPDFCheckpoint(folder: scratch.appendingPathComponent("timing"), manifest: checkpoint.manifest)
        try FileManager.default.createDirectory(at: scratchJournal.folder, withIntermediateDirectories: true)
        let writes = 50
        let clock = Date()
        for n in 1...writes { try scratchJournal.save(ScannedPDFRecognisedPage(number: n, recognition: sample.recognition)) }
        let perSave = Date().timeIntervalSince(clock) / Double(writes)
        let perPage = firstSeconds / Double(journalled.count)
        print("MEASURE W52.proc-pdf-resume-helper: helper \(helper != nil ? "used" : "absent (in-process)"); "
              + "journal save \(String(format: "%.2f", perSave * 1000)) ms/page (\(sample.recognition.count) bytes) vs "
              + "\(String(format: "%.0f", perPage * 1000)) ms/page to render and recognise "
              + "(\(String(format: "%.2f", 100 * perSave / perPage))%)")
        XCTAssertLessThan(perSave / perPage, 0.02, "journalling must stay negligible against recognition")

        // Resume: the journalled pages are handed back, only the rest are recognised, and the journal goes on publish.
        let resumed = await ScannedPDFEngine.run(try helperRequest(), control: RunControl(), reader: nil)
        XCTAssertEqual(resumed.status, .succeeded, resumed.message)
        XCTAssertTrue(resumed.notes.contains { $0.contains("read in an earlier run that did not finish") }, "\(resumed.notes)")
        let texts = try pageTexts(try XCTUnwrap(resumed.output))
        XCTAssertEqual(texts.count, 4)
        for (i, text) in texts.enumerated() {
            XCTAssertTrue(text.contains("committee"), "page \(i + 1) missing expected text: \(text)")
            XCTAssertTrue(text.contains("Folio \(i + 1)"), "page \(i + 1) missing folio label: \(text)")
        }
        XCTAssertTrue(journals().isEmpty, "journal must be deleted once published")
    }

    func testFileStoppedInAMultiFileRunResumesAloneFromItsJournal() async throws {
        let source = try scans("helper-alone.pdf", pages: 3)
        var s = ScannedPDFSettings(readerTag: "direct|Apple Vision|apple-vision")
        s.warnDigitalText = false
        func builtIn(helper: Bool) throws -> ScannedPDFEngine.Request {
            var req = try request(source, s, journal: true)
            req.readerName = "Apple Vision"
            req.readerIdentity = "Apple Vision"
            req.useHelper = helper
            return req
        }
        let stop = RunControl()
        let root = store.root
        let stopped = await ScannedPDFEngine.run(try builtIn(helper: true), control: stop, reader: nil, progress: { _ in
            let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            if folders.contains(where: { !ScannedPDFCheckpoint.pageNumbers(in: $0).isEmpty }) { stop.cancel() }
        })
        XCTAssertEqual(stopped.status, .cancelled, stopped.message)
        XCTAssertFalse(ScannedPDFCheckpoint.pageNumbers(in: try XCTUnwrap(journals().first)).isEmpty)
        // "Resume unfinished" queues only this file, so it runs without the helper: the journal still serves.
        let resumed = await ScannedPDFEngine.run(try builtIn(helper: false), control: RunControl(), reader: nil)
        XCTAssertEqual(resumed.status, .succeeded, resumed.message)
        XCTAssertTrue(resumed.notes.contains { $0.contains("read in an earlier run that did not finish") }, "\(resumed.notes)")
        XCTAssertEqual(try pageTexts(try XCTUnwrap(resumed.output)).count, 3)
        XCTAssertTrue(journals().isEmpty)
    }

    func testHelperJournalIsKeptApartFromPageReaderJournals() {
        let s = ScannedPDFSettings(readerTag: "direct|Apple Vision|apple-vision")
        let pageReader = ScannedPDFCheckpointKey.fingerprint(settings: s, readerName: "Apple Vision", spreads: nil,
                                                             rebuild: true)
        let helper = ScannedPDFCheckpointKey.fingerprint(settings: s, readerName: "Apple Vision", spreads: nil,
                                                         rebuild: true, wholeFileRecognition: true)
        XCTAssertNotEqual(pageReader, helper)
        XCTAssertFalse(pageReader.contains("wholeFileRecognition"), "page-reader journal keys are unchanged")
    }
}
#endif
