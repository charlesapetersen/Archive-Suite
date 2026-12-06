import CoreGraphics
import Foundation

/// The PDF encoding and content stream for positioned OCR. The source text is
/// recovered through ToUnicode. The font only supplies advances and selection bounds.
struct GlyphlessPDF {
    static let advanceEms: CGFloat = 0.60
    private static let fontName = "ArchiveOCR"
    private static let resourcePrefix = "ArchiveOCR"

    private struct Code {
        let bank: Int
        let cid: UInt16
    }

    private var codes: [[UInt16]: Code] = [:]
    private var banks: [[[UInt16]]] = []
    private var pages: [String] = []

    mutating func append(_ text: String, cells: [OCRScriptLayout.Cell]?, at run: SearchableWriter.Run,
                         transform: CGAffineTransform?, to content: inout String) {
        // The line transform handles the four page orientations. Keep horizontal
        // fitting in Tz so extractors measure the same scaled em as the PDF writer.
        let matrix = CGAffineTransform(translationX: run.left, y: run.baseline)
            .concatenating(transform ?? .identity)
        let position = [matrix.a, matrix.b, matrix.c, matrix.d, matrix.tx, matrix.ty]
            .map(Self.number).joined(separator: " ")
        let size = Self.number(run.size)
        let advance = cells.map { $0.reduce(CGFloat.zero) { $0 + $1.advance } }
        let scalePerUnit = advance.map { 100 * run.advance / (run.size * Self.advanceEms * $0) }
        let positioned = cells ?? text.map { OCRScriptLayout.Cell(character: $0, advance: 1) }
        guard let first = positioned.first else { return }
        func scale(for cell: OCRScriptLayout.Cell) -> CGFloat {
            scalePerUnit.map { $0 * cell.advance } ?? (100 * run.horizontalScale)
        }
        var currentScale = scale(for: first)
        content += "BT 3 Tr \(Self.number(currentScale)) Tz \(position) Tm\n"

        var currentBank: Int?
        for cell in positioned {
            // Use exact UTF-16, including distinct canonically equivalent spellings.
            // One CID per grapheme keeps a base and its combining marks at one position.
            let units = Array(String(cell.character).utf16)
            let code = code(for: units)
            let cellScale = scale(for: cell)
            if currentBank != code.bank || currentScale != cellScale {
                if currentBank != nil { content += "> Tj\n" }
                if currentBank != code.bank { content += "/\(Self.resourcePrefix)\(code.bank) \(size) Tf " }
                if currentScale != cellScale { content += "\(Self.number(cellScale)) Tz " }
                content += "<"
                currentBank = code.bank
                currentScale = cellScale
            }
            content += Self.hex(code.cid)
        }
        if currentBank != nil { content += "> Tj\n" }
        content += "ET\n"
    }

    mutating func finishPage(_ content: String) { pages.append(content) }

    private mutating func code(for units: [UInt16]) -> Code {
        if let code = codes[units] { return code }
        if banks.last?.count ?? Int(UInt16.max) == Int(UInt16.max) {
            banks.append([])
        }
        let bank = banks.count - 1
        banks[bank].append(units)
        let code = Code(bank: bank, cid: UInt16(banks[bank].count))
        codes[units] = code
        return code
    }

    func write(over quartz: URL, to destination: URL, isCancelled: () -> Bool) throws {
        guard !isCancelled() else { throw CancellationError() }
        let candidate = destination.deletingLastPathComponent().appendingPathComponent(".ocr-layer-\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: candidate) }
        if banks.isEmpty {
            try FileManager.default.copyItem(at: quartz, to: candidate)
        } else {
            var pdf = try QuartzPDFTextOverlay(quartz)
            let font = Self.font
            let file = pdf.addStream(font, entries: "/Length1 \(font.count)")
            let descriptor = pdf.add("""
                << /Type /FontDescriptor /FontName /\(Self.fontName) /Flags 5
                   /FontBBox [0 -230 600 770] /ItalicAngle 0 /Ascent 770 /Descent -230
                   /CapHeight 770 /StemV 80 /FontFile2 \(file) 0 R >>
                """)
            let fonts = banks.enumerated().map { bank, unicode in
                // CID 0 maps to .notdef. Every other CID maps to the same blank glyph.
                var glyphs = Data(repeating: 0, count: 2 * (unicode.count + 1))
                for i in 1...unicode.count { glyphs[2 * i + 1] = 1 }
                let glyphMap = pdf.addStream(glyphs)
                let cid = pdf.add("""
                    << /Type /Font /Subtype /CIDFontType2 /BaseFont /\(Self.fontName)
                       /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >>
                       /FontDescriptor \(descriptor) 0 R /DW 600 /CIDToGIDMap \(glyphMap) 0 R >>
                    """)
                let map = pdf.addStream(Data(Self.toUnicode(unicode, bank: bank).utf8))
                let font = pdf.add("""
                    << /Type /Font /Subtype /Type0 /BaseFont /\(Self.fontName) /Encoding /Identity-H
                       /DescendantFonts [\(cid) 0 R] /ToUnicode \(map) 0 R >>
                    """)
                return "/\(Self.resourcePrefix)\(bank) \(font) 0 R"
            }
            try pdf.overlay(pages, fontEntries: fonts.joined(separator: " "))
            try pdf.write(to: candidate, isCancelled: isCancelled)
        }
        guard !isCancelled() else { throw CancellationError() }
        guard rename(candidate.path, destination.path) == 0 else { throw SearchableWriter.Failure.cannotWrite }
    }

    static func isPresent(on page: CGPDFPage) -> Bool {
        var visited = Set<CGPDFDictionaryRef>()
        var pending: [CGPDFDictionaryRef] = page.dictionary.map { [$0] } ?? []
        while let dict = pending.popLast() {
            guard visited.insert(dict).inserted else { continue }
            var resources: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(dict, "Resources", &resources), let resources else {
                var parent: CGPDFDictionaryRef?
                if CGPDFDictionaryGetDictionary(dict, "Parent", &parent), let parent { pending.append(parent) }
                continue
            }
            var fonts: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(resources, "Font", &fonts), let fonts {
                var found = false
                CGPDFDictionaryApplyBlock(fonts, { _, object, _ in
                    var font: CGPDFDictionaryRef?
                    var name: UnsafePointer<Int8>?
                    if CGPDFObjectGetValue(object, .dictionary, &font), let font,
                       CGPDFDictionaryGetName(font, "BaseFont", &name), let name, String(cString: name) == fontName {
                        found = true
                    }
                    return !found
                }, nil)
                if found { return true }
            }
            var forms: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(resources, "XObject", &forms), let forms {
                CGPDFDictionaryApplyBlock(forms, { _, object, _ in
                    var stream: CGPDFStreamRef?
                    if CGPDFObjectGetValue(object, .stream, &stream), let stream,
                       let form = CGPDFStreamGetDictionary(stream) { pending.append(form) }
                    return true
                }, nil)
            }
        }
        return false
    }

    private static func toUnicode(_ unicode: [[UInt16]], bank: Int) -> String {
        var cmap = """
            /CIDInit /ProcSet findresource begin
            12 dict begin
            begincmap
            /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def
            /CMapName /\(fontName)-Unicode-\(bank) def
            /CMapType 2 def
            1 begincodespacerange
            <0000> <FFFF>
            endcodespacerange

            """
        // A CMap allows at most 100 entries in each bfchar block.
        for start in stride(from: 0, to: unicode.count, by: 100) {
            let end = min(start + 100, unicode.count)
            cmap += "\(end - start) beginbfchar\n"
            for i in start..<end {
                cmap += "<\(hex(UInt16(i + 1)))> <\(unicode[i].map(hex).joined())>\n"
            }
            cmap += "endbfchar\n"
        }
        return cmap + "endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n"
    }

    private static let hexDigits = Array("0123456789ABCDEF".utf8)
    private static let pdfNumberLocale = Locale(identifier: "en_US_POSIX")

    private static func hex(_ value: UInt16) -> String {
        String(decoding: [12, 8, 4, 0].map { hexDigits[Int((value >> $0) & 0xF)] }, as: UTF8.self)
    }

    private static func number(_ value: CGFloat) -> String {
        // PDF reals use a decimal point and do not accept exponent notation.
        String(format: "%.9f", locale: pdfNumberLocale, Double(value))
    }

    /// Original two-glyph TrueType program, generated by Tools/make-glyphless-font.py.
    /// Embedded here so the SwiftPM library, standalone app and command-line tools
    /// all use the same font without a runtime font lookup or separate bundle.
    private static let font = Data(base64Encoded: """
        AAEAAAAKAIAAAwAgT1MvMkf+Q9gAAAEoAAAAYGNtYXAADABzAAABkAAAADRnbHlm7HX9XQAAAcwAAAAWaGVhZCtvQvwAAACs
        AAAANmhoZWEFXAF0AAAA5AAAACRobXR4AlgAAAAAAYgAAAAGbG9jYQALAAAAAAHEAAAABm1heHAABAAEAAABCAAAACBuYW1l
        Ya6WywAAAeQAAAELcG9zdG1nc84AAALwAAAALAABAAAAAQAAOAd6Hl8PPPUAAwPoAAAAAOUAAAAAAAAA5QAAAAAA/xoCWAMC
        AAAAAwACAAAAAAAAAAEAAAMC/xoAAAJYAAAAAAJYAAEAAAAAAAAAAAAAAAAAAAABAAEAAAACAAIAAQAAAAAAAgAAAAAAAAAA
        AAAAAAAAAAAAAwJYAZAABQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAPz8/PwAA
        ACAAIAMC/xoAAAMCAOYAAAAAAAAAAAAAAwIAAAAgAAACWAAAAAAAAAAAAAIAAAADAAAAFAADAAEAAAAUAAQAIAAAAAQABAAB
        AAAAIP//AAAAIP///+EAAQAAAAAAAAAAAAsAAAABAAD/GgJYAwIAAQAAFQECWOYD6AAAAAAAAAwAlgABAAAAAAABAAsAAAAB
        AAAAAAACAAcACwABAAAAAAADAAoAEgABAAAAAAAEAAsAAAABAAAAAAAFAAsAHAABAAAAAAAGAAoAEgADAAEECQABABYAJwAD
        AAEECQACAA4APQADAAEECQADABQASwADAAEECQAEABYAJwADAAEECQAFABYAXwADAAEECQAGABQAS0FyY2hpdmUgT0NSUmVn
        dWxhckFyY2hpdmVPQ1JWZXJzaW9uIDEuMABBAHIAYwBoAGkAdgBlACAATwBDAFIAUgBlAGcAdQBsAGEAcgBBAHIAYwBoAGkA
        dgBlAE8AQwBSAFYAZQByAHMAaQBvAG4AIAAxAC4AMAAAAgAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAACAAABAgVi
        bGFuaw==
        """, options: .ignoreUnknownCharacters)!
}
