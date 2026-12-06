#if DEBUG // W40.a5: a test driver/contract, compiled out of Release
import ArchiveCore
import Foundation
import PDFKit

/// Headless, $0 measurement of the output forms on a smoke set (W42.int-s5 step 7), gated by `OUTPUT_MEASURE=1` (does
/// nothing in normal use). Run by `scripts/measure-output.sh`. Each image in `OUTPUT_MEASURE_IN` (a scratch copy, never
/// the corpus), and the self-test's drawn memo page, is read by Apple Vision through the app's own client and written
/// three ways: image-plus-text with the layer and straightening (the default), with the layer and no straightening, and
/// with no layer (the output before W42.int-s5). Each is read back through PDFKit (two pages, the text page's first
/// line, text on the image page where it was placed), gets Finder tags written and read back, and the default outputs
/// are merged into one document whose pages are checked in order. W42.int-s5-searchable adds the searchable form: one
/// page, the header read back from the XMP, the layer holding every word of the reading; those outputs are merged too.
/// Writes into `OUTPUT_MEASURE_OUT` only.
@MainActor
enum OutputMeasureTestDriver {
    private static var didRun = false
    private static var lines: [String] = []
    private static var failures = 0

    static func runIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard !didRun, env["OUTPUT_MEASURE"] == "1", let input = env["OUTPUT_MEASURE_IN"],
              let output = env["OUTPUT_MEASURE_OUT"], let report = env["OUTPUT_MEASURE_REPORT"] else { return }
        didRun = true
        Task { @MainActor in
            let input = URL(fileURLWithPath: input, isDirectory: true)
            let output = URL(fileURLWithPath: output, isDirectory: true)
            if env["OUTPUT_MEASURE_NOTE_LINK_MERGE"] == "1" {
                do {
                    lines = try await PDFGenerator.runWorker { try measureNoteLinkMerge(input: input, output: output) }
                } catch {
                    check("note-link merge measurement", false, error.localizedDescription)
                }
            } else {
                await run(input: input, output: output)
            }
            lines.append(failures == 0 ? "ALL PASS" : "FAILURES \(failures)")
            try? lines.joined(separator: "\n").appending("\n").write(toFile: report, atomically: true, encoding: .utf8)
        }
    }

    private static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        if ok { lines.append("PASS \(name)") } else { failures += 1; lines.append("FAIL \(name) \(detail())") }
    }

    private static func size(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? -1
    }

    /// One directory of scratch JPEGs per work, in scan order. Generate the real component PDFs once,
    /// then time only the production merge using the same components for both arms.
    nonisolated private static func measureNoteLinkMerge(input: URL, output: URL) throws -> [String] {
        let fm = FileManager.default
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let works = try fm.contentsOfDirectory(at: input, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !works.isEmpty else { throw PDFError.sourceUnreadable(input) }

        let generator = PDFGenerator()
        let model = LLMModel.appleVisionModels[0]
        let result = OCRResult(text: nil, classification: .documentStart, errorMessage: nil, errorCode: nil)
        let layer = PDFGenerator.TextLayerOptions(straighten: false)
        var report = ["MERGE\twork\tscans\tcached scans\tmode\tseconds"]
        for work in works {
            let images = try fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)
                .filter { ["jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            guard !images.isEmpty else { throw PDFError.sourceUnreadable(work) }
            let staging = try PDFGenerator.stagingDirectory(in: output)
            defer { try? fm.removeItem(at: staging) }
            var scans: [URL: PDFNoteLinkWriter.Scan] = [:]
            let parts = try images.enumerated().map { index, image in
                let pdf = staging.appendingPathComponent("\(index).pdf")
                let written = try autoreleasepool {
                    try generator.generateOutput(
                        imageURL: image, result: result, model: model, outputURL: pdf, pageKind: .printed,
                        textLayer: layer, linkPrintedNotes: true, deferNoteLinks: true)
                }
                guard written.imagePage == .embedded else { throw PDFError.sourceUnreadable(image) }
                scans[pdf] = written.noteScan
                return pdf
            }
            let merged = staging.appendingPathComponent("merged.pdf")
            for (mode, cache) in [("cold", [:]), ("cached", scans)] {
                let start = ProcessInfo.processInfo.systemUptime
                let result = try generator.mergeDocumentPDFs(sourcePDFs: parts, outputURL: merged,
                                                              linkPrintedNotes: true, firstPageScans: cache)
                let seconds = ProcessInfo.processInfo.systemUptime - start
                guard !result.hasWarning, PDFDocument(url: merged)?.pageCount == parts.count * 2 else {
                    throw PDFError.writeFailed
                }
                let line = "MERGE\t\(work.lastPathComponent)\t\(parts.count)\t\(cache.count)\t\(mode)\t"
                    + String(format: "%.2f", seconds)
                report.append(line)
                NSLog("%@", line)
                try fm.removeItem(at: merged)
            }
        }
        return report
    }

    static func run(input: URL, output: URL) async {
        let fm = FileManager.default
        guard (try? fm.createDirectory(at: output, withIntermediateDirectories: true)) != nil else {
            check("output folder", false); return
        }
        let exts: Set<String> = ["jpg", "jpeg", "png", "heic", "tif", "tiff"]
        var inputs = ((try? fm.contentsOfDirectory(at: input, includingPropertiesForKeys: nil)) ?? [])
            .filter { exts.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        if let memo = TextLayerTestDriver.drawPage(TextLayerTestDriver.memo,
                                                   to: output.appendingPathComponent("smoke-memo.jpg"), type: "public.jpeg") {
            inputs.insert(memo, at: 0)
        }
        let model = LLMModel.appleVisionModels[0]
        let forms: [(name: String, options: PDFGenerator.TextLayerOptions?)] = [
            ("layer", .init(placeHandOnImage: true)), ("layer-unstraightened", .init(placeHandOnImage: true, straighten: false)),
            ("plain", nil),
            ("searchable", .init(searchableFor: ["*/*"])),
        ]
        lines.append("MEASURE\tinput\tform\tbytes\tseconds\tlayer\tlines\tstraightened\tinput bytes")
        var merged: [URL] = []
        var searchable: [URL] = []
        for image in inputs {
            let name = image.deletingPathExtension().lastPathComponent
            guard let result = try? await VisionClient(settings: .default).ocr(imageURL: image), result.text?.isEmpty == false else {
                check("\(name) read by Vision", false); continue
            }
            for form in forms {
                let out = output.appendingPathComponent("\(name).\(form.name).pdf")
                let start = Date()
                let written = await Task.detached { () -> PDFGenerator.Output? in
                    try? PDFGenerator().generateOutput(imageURL: image, result: result, model: model, outputURL: out,
                                                       originalFileName: image.lastPathComponent, pdfImageMB: 2.0,
                                                       textLayer: form.options)
                }.value
                let seconds = Date().timeIntervalSince(start)
                guard let written, let doc = PDFDocument(url: out) else { check("\(name) \(form.name) written", false); continue }
                lines.append("MEASURE\t\(name)\t\(form.name)\t\(size(out))\t\(String(format: "%.1f", seconds))\t"
                             + "\(written.layer.route.rawValue)\t\(written.layer.lines)\t"
                             + "\(written.straightenedDegrees.map { String(format: "%.1f", $0) } ?? "-")\t\(size(image))")
                let imageText = (doc.page(at: 0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if form.name == "searchable" {
                    let content = PDFHeaderParser.extract(out)
                    check("\(name) searchable: one page, its header in the XMP", written.form == .searchable && doc.pageCount == 1
                          && content?.pageRoles == [.searchable] && content?.textPages.first?.header?.provenance != nil
                          && content?.textPages.first?.header?.originalFilename == image.lastPathComponent,
                          "\(written.form) \(doc.pageCount) \(String(describing: content?.pageRoles))")
                    check("\(name) searchable: the page holds every word of the reading",
                          OutputForm.holds(imageText, every: result.text ?? ""),
                          "\(written.layer.route.rawValue), missing \(OutputForm.missingWords(imageText, result.text ?? "").prefix(12))")
                    // W42.int-s5-compress: compressed as Vision OCR compresses (its tools are on this Mac).
                    check("\(name) searchable: compressed", written.compression == nil,
                          written.compression ?? "")
                    searchable.append(out)
                } else {
                    check("\(name) \(form.name): two pages, the text page second", doc.pageCount == 2
                          && doc.page(at: 1)?.string?.hasPrefix("Extracted text.") == true)
                    let placed = written.layer.route != .textPage
                    check("\(name) \(form.name): the image page's text is selectable where placed", placed == !imageText.isEmpty,
                          "placed \(placed), \(imageText.count) characters")
                }
                // Finder tags on the output, written as the app writes them and read back from a fresh URL.
                let tagged = (try? CoordinatedTagWriter.write(out) { tags, color in (tags + ["Measure", "1958"], color) }) != nil
                let back = (try? URL(fileURLWithPath: out.path).resourceValues(forKeys: [.tagNamesKey]))?.tagNames ?? []
                check("\(name) \(form.name): Finder tags present", tagged && back.contains("Measure") && back.contains("1958"),
                      "\(back)")
                if form.name == "layer" { merged.append(out) }
            }
        }
        // The default outputs merged into one document: every pair, in order, each text page where it was.
        let document = output.appendingPathComponent("merged.layer.pdf")
        do {
            try PDFGenerator().mergeDocumentPDFs(sourcePDFs: merged, outputURL: document)
            let doc = PDFDocument(url: document)
            let inOrder = merged.enumerated().allSatisfy { i, url in
                PDFDocument(url: url)?.page(at: 1)?.string == doc?.page(at: 2 * i + 1)?.string
                    && PDFDocument(url: url)?.page(at: 0)?.string == doc?.page(at: 2 * i)?.string
            }
            check("merged: every page, each pair in order", doc?.pageCount == 2 * merged.count && inOrder)
            lines.append("MEASURE\tmerged\tlayer\t\(size(document))\t-\t-\t-\t-\t\(merged.map(size).reduce(0, +))")
        } catch { check("merged written", false, "\(error)") }
        // The searchable outputs merged: one page each, in order, each with its own header.
        let searchableDocument = output.appendingPathComponent("merged.searchable.pdf")
        do {
            try PDFGenerator().mergeDocumentPDFs(sourcePDFs: searchable, outputURL: searchableDocument)
            let doc = PDFDocument(url: searchableDocument)
            let content = PDFHeaderParser.extract(searchableDocument)
            let inOrder = searchable.enumerated().allSatisfy { i, url in
                PDFDocument(url: url)?.page(at: 0)?.string == doc?.page(at: i)?.string
                    && PDFHeaderParser.extract(url)?.textPages.first?.header == content.flatMap { $0.textPages.indices.contains(i) ? $0.textPages[i].header : nil }
            }
            check("merged searchable: every page in order, each with its header", doc?.pageCount == searchable.count
                  && content?.pageRoles == Array(repeating: .searchable, count: searchable.count) && inOrder)
            lines.append("MEASURE\tmerged\tsearchable\t\(size(searchableDocument))\t-\t-\t-\t-\t\(searchable.map(size).reduce(0, +))")
        } catch { check("merged searchable written", false, "\(error)") }
    }
}
#endif
