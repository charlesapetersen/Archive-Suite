import CoreGraphics
import XCTest
import zlib
@testable import ArchiveCore

/// The preservation check compares stream bytes as stored, without decoding them
/// (W49.preservation-check-raw-streams). Quartz's `CGPDFStreamCopyData` decodes Flate and JBIG2, so before this a
/// recompressed Flate image or a re-encoded JBIG2 stream that decodes to the same bits passed, and each JBIG2 page
/// image was decoded on every check.
final class ReOCRPreservationRawStreamTests: XCTestCase {
    // MARK: Fixtures

    /// One 64×32 bitmap encoded by jbig2enc 0.30 (`jbig2 -p`), and again with typical prediction (`jbig2 -p -d`):
    /// different bytes, the same decoded bits.
    private static let jbig2Plain = hex("000000003000010000001300000040000000200000000000000000010000000000012600010000003700000040000000200000000000000000000003fffdff02fefefea65eaf2ebf3e0e528fbd4078687dc25a8057ff7f12d1c9f3a3803fffac")
    private static let jbig2Predicted = hex("000000003000010000001300000040000000200000000000000000010000000000012600010000003800000040000000200000000000000000000803fffdff02fefefea5ea73e2121bc00e4e0a7a871d5533ff7f6835bdff7f5893fb2d693effac")
    private static let jbig2Dict = "/Type /XObject /Subtype /Image /Width 64 /Height 32 /ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /JBIG2Decode"

    private static let gray = Data((0..<(32 * 32)).map { UInt8(truncatingIfNeeded: ($0 * 7) ^ ($0 >> 5)) })
    private static let flateDict = "/Type /XObject /Subtype /Image /Width 32 /Height 32 /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode"

    private static func hex(_ s: String) -> Data {
        var out = Data()
        var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            out.append(UInt8(s[i..<j], radix: 16)!)
            i = j
        }
        return out
    }

    private static func deflate(_ data: Data, level: Int32) -> Data {
        var size = compressBound(uLong(data.count))
        var out = [UInt8](repeating: 0, count: Int(size))
        let status = data.withUnsafeBytes { input in
            compress2(&out, &size, input.bindMemory(to: Bytef.self).baseAddress, uLong(data.count), level)
        }
        precondition(status == Z_OK)
        return Data(out[0..<Int(size)])
    }

    private static func stream(_ dict: String, _ bytes: Data) -> Data {
        var d = Data("<< \(dict) /Length \(bytes.count) >>\nstream\n".utf8)
        d.append(bytes)
        d.append(Data("\nendstream".utf8))
        return d
    }

    private static func xrefLine(_ offset: Int) -> String { String(format: "%010d 00000 n \n", offset) }

    /// A whole file with a cross-reference table, objects written in `order` (default ascending), and its xref offset.
    private static func file(_ objects: [Int: Data], order: [Int]? = nil, padding: String = "") -> (Data, Int) {
        var out = Data("%PDF-1.5\n%\u{E2}\u{E3}\u{CF}\u{D3}\n\(padding)".utf8)
        var offsets: [Int: Int] = [:]
        for n in order ?? objects.keys.sorted() {
            offsets[n] = out.count
            out.append(Data("\(n) 0 obj\n".utf8)); out.append(objects[n]!); out.append(Data("\nendobj\n".utf8))
        }
        let size = (objects.keys.max() ?? 0) + 1
        let xref = out.count
        var table = "xref\n0 \(size)\n0000000000 65535 f \n"
        for n in 1..<size { table += offsets[n].map(xrefLine) ?? "0000000000 65535 f \n" }
        table += "trailer\n<< /Size \(size) /Root 1 0 R /Info 20 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        out.append(Data(table.utf8))
        return (out, xref)
    }

    /// The same objects as a cross-reference stream (PNG Up predictor) with every non-stream object packed into a
    /// Flate object stream, as qpdf writes with `--object-streams=generate`.
    /// `swapHeader` lists the first two objects in the object stream's header in the other order from the xref.
    private static func packedFile(_ objects: [Int: Data], swapHeader: Bool = false) -> Data {
        var out = Data("%PDF-1.5\n%\u{E2}\u{E3}\u{CF}\u{D3}\n".utf8)
        let isStream = { (n: Int) in objects[n]!.range(of: Data("\nstream\n".utf8)) != nil }
        let packed = objects.keys.sorted().filter { !isStream($0) }
        let objStm = (objects.keys.max() ?? 0) + 1, xrefObject = objStm + 1
        var bodyOffsets: [Int: Int] = [:], body = Data()
        for n in packed {
            bodyOffsets[n] = body.count
            body.append(objects[n]!); body.append(Data("\n".utf8))
        }
        var headerOrder = packed
        if swapHeader { headerOrder.swapAt(0, 1) }
        let header = headerOrder.map { "\($0) \(bodyOffsets[$0]!) " }.joined()
        var content = Data(header.utf8); content.append(body)
        var entries: [Int: (UInt8, Int, Int)] = [:]
        for (i, n) in packed.enumerated() { entries[n] = (2, objStm, i) }
        for n in objects.keys.sorted() where isStream(n) {
            entries[n] = (1, out.count, 0)
            out.append(Data("\(n) 0 obj\n".utf8)); out.append(objects[n]!); out.append(Data("\nendobj\n".utf8))
        }
        entries[objStm] = (1, out.count, 0)
        out.append(Data("\(objStm) 0 obj\n".utf8))
        out.append(stream("/Type /ObjStm /N \(packed.count) /First \(header.utf8.count) /Filter /FlateDecode",
                          deflate(content, level: 6)))
        out.append(Data("\nendobj\n".utf8))
        let xref = out.count
        entries[xrefObject] = (1, xref, 0)
        let size = xrefObject + 1
        var rows = Data(), previous = [UInt8](repeating: 0, count: 7)
        for n in 0..<size {
            let (type, a, b) = entries[n] ?? (0, 0, n == 0 ? 65535 : 0)
            let row: [UInt8] = [type, UInt8(a >> 24 & 255), UInt8(a >> 16 & 255), UInt8(a >> 8 & 255), UInt8(a & 255),
                                UInt8(b >> 8 & 255), UInt8(b & 255)]
            rows.append(2)   // PNG Up
            rows.append(contentsOf: zip(row, previous).map { $0 &- $1 })
            previous = row
        }
        out.append(Data("\(xrefObject) 0 obj\n".utf8))
        out.append(stream("/Type /XRef /Size \(size) /W [1 4 2] /Root 1 0 R /Info 20 0 R /Filter /FlateDecode "
                          + "/DecodeParms << /Predictor 12 /Columns 7 >>", deflate(rows, level: 6)))
        out.append(Data("\nendobj\nstartxref\n\(xref)\n%%EOF\n".utf8))
        return out
    }

    /// Two image pages (JBIG2, Flate) drawing their images, and a text page to replace; the JBIG2 globals-free
    /// image and the Flate image are what the tests vary.
    private static func objects(jbig2: Data = jbig2Plain, flate: Data = deflate(gray, level: 9)) -> [Int: Data] {
        func page(_ resources: String, _ contents: Int) -> Data {
            Data("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Resources << \(resources) >> /Contents \(contents) 0 R >>".utf8)
        }
        return [
            1: Data("<< /Type /Catalog /Pages 2 0 R >>".utf8),
            2: Data("<< /Type /Pages /Kids [3 0 R 6 0 R 9 0 R] /Count 3 >>".utf8),
            3: page("/XObject << /Im1 5 0 R >>", 4),
            4: stream("", Data("q 128 0 0 64 0 0 cm /Im1 Do Q".utf8)),
            5: stream(jbig2Dict, jbig2),
            6: page("/XObject << /Im2 8 0 R >>", 7),
            7: stream("/Filter /FlateDecode", deflate(Data("q 100 0 0 100 0 0 cm /Im2 Do Q".utf8), level: 9)),
            8: stream(flateDict, flate),
            9: page("/Font << /F1 11 0 R >>", 10),
            10: stream("", Data("BT /F1 12 Tf 20 100 Td (old reading) Tj ET".utf8)),
            11: Data("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>".utf8),
            20: Data("<< /Title (Box 3) /Producer (ABBYY) >>".utf8),
        ]
    }

    /// `base` with one incremental revision defining `objects`.
    private static func revise(_ base: (Data, Int), _ objects: [Int: Data], size: Int) -> Data {
        var out = base.0
        var offsets: [Int: Int] = [:]
        for n in objects.keys.sorted() {
            offsets[n] = out.count
            out.append(Data("\(n) 0 obj\n".utf8)); out.append(objects[n]!); out.append(Data("\nendobj\n".utf8))
        }
        let xref = out.count
        var table = "xref\n"
        for n in objects.keys.sorted() { table += "\(n) 1\n" + xrefLine(offsets[n]!) }
        table += "trailer\n<< /Size \(size) /Root 1 0 R /Info 20 0 R /Prev \(base.1) >>\nstartxref\n\(xref)\n%%EOF\n"
        out.append(Data(table.utf8))
        return out
    }

    private func rewritten(_ original: Data, _ candidate: Data) -> [String] {
        ReOCRPreservationCheck.problems(original: original, candidate: candidate, replacing: [],
                                        requiresOriginalPrefix: false)
    }

    private func decoded(_ data: Data, object path: [String], page: Int) -> Data? {
        guard let page = ReOCRPreservationCheck.document(data)?.page(at: page), var d = page.dictionary else { return nil }
        for key in path.dropLast() {
            var next: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(d, key, &next), let next else { return nil }
            d = next
        }
        var s: CGPDFStreamRef?
        guard CGPDFDictionaryGetStream(d, path.last!, &s), let s else { return nil }
        var format = CGPDFDataFormat.raw
        return CGPDFStreamCopyData(s, &format) as Data?
    }

    // MARK: The reader

    func testRawReaderFindsEveryStreamAsStored() throws {
        let objects = Self.objects()
        for data in [Self.file(objects).0, Self.packedFile(objects)] {
            let raw = try XCTUnwrap(RawPDF(data))
            let pages = try XCTUnwrap(raw.pages(limit: 3))
            XCTAssertEqual(pages.count, 3)
            guard case .dict(let first) = pages[0], case .dict(let resources)? = first["Resources"],
                  case .dict(let xobjects)? = resources["XObject"], let image = xobjects["Im1"],
                  case .stream(let number, let dict)? = raw.resolve(image) else { return XCTFail("page 1's image") }
            XCTAssertEqual(number, 5)
            guard case .name("JBIG2Decode")? = dict["Filter"] else { return XCTFail("its filter") }
            XCTAssertEqual(raw.streamBytes(number).map { Data($0) }, Self.jbig2Plain)
        }
    }

    func testRawReaderRefusesWhatItCannotReadExactly() {
        var objects = Self.objects()
        // A /Length one short of the data leaves no `endstream` where it says.
        objects[5] = Data("<< \(Self.jbig2Dict) /Length \(Self.jbig2Plain.count - 1) >>\nstream\n".utf8)
            + Self.jbig2Plain + Data("\nendstream".utf8)
        let raw = RawPDF(Self.file(objects).0)
        XCTAssertNotNil(raw)
        XCTAssertNil(raw.flatMap { r in r.resolve(.ref(5, 0)) })
        // A cross-reference offset that does not land on its object's header is not followed.
        var shifted = Self.file(Self.objects()).0
        let at = shifted.range(of: Data("5 0 obj".utf8))!.lowerBound
        shifted.replaceSubrange(at..<(at + 1), with: Data("7".utf8))
        XCTAssertNil(RawPDF(shifted)?.resolve(.ref(5, 0)))
        XCTAssertNil(RawPDF(Data("not a pdf".utf8)))
    }

    func testAnInUseEntryAtOffsetZeroReadsAsMissingAsQuartzReadsIt() throws {
        // Apple's PDF writer lists unused objects as in use at offset 0. The rest of the file is still read as stored.
        var objects = Self.objects()
        objects[2] = Data("<< /Type /Pages /Kids [3 0 R 6 0 R 9 0 R] /Count 3 /Unused 13 0 R >>".utf8)
        var (data, _) = Self.file(objects)
        let table = try XCTUnwrap(data.range(of: Data("xref\n0 21\n".utf8)))
        let thirteen = table.upperBound + 13 * 20
        data.replaceSubrange(thirteen..<(thirteen + 20), with: Data("0000000000 00000 n \n".utf8))
        let raw = try XCTUnwrap(RawPDF(data))
        XCTAssertNil(raw.resolve(.ref(13, 0)))
        XCTAssertNotNil(raw.resolve(.ref(5, 0)))
        var reencoded = Self.objects(jbig2: Self.jbig2Predicted)
        reencoded[2] = objects[2]
        let problems = rewritten(data, Self.file(reencoded).0)
        XCTAssertTrue(problems.contains { $0.contains("page 1") && $0.contains("stream bytes changed") }, "\(problems)")
    }

    func testHostileNumbersAreRefusedWithoutTrapping() {
        func trailerFile(_ trailer: String, _ table: String = "xref\n0 1\n0000000000 65535 f \n") -> Data {
            let head = "%PDF-1.5\n1 0 obj\n<< /Type /Catalog >>\nendobj\n"
            return Data((head + table + "trailer\n<< /Size 2 /Root 1 0 R \(trailer) >>\nstartxref\n\(head.utf8.count)\n%%EOF\n").utf8)
        }
        XCTAssertNil(RawPDF(trailerFile("/XRefStm -5")))
        XCTAssertNil(RawPDF(trailerFile("/Prev -5")))
        XCTAssertNil(RawPDF(trailerFile("", "xref\n9223372036854775807 5\n")))
        XCTAssertNil(RawPDF(trailerFile("", "xref\n0 -1\n")))
        var objects = Self.objects()
        objects[5] = Data("<< /Length 9223372036854775807 >>\nstream\nabc\nendstream".utf8)
        XCTAssertNil(RawPDF(Self.file(objects).0)?.resolve(.ref(5, 0)))
        // An xref stream whose predictor row would be a terabyte wide.
        let empty = Self.deflate(Data(), level: 6)
        let xs = "%PDF-1.5\n"
        let body = "1 0 obj\n<< /Type /XRef /Size 2 /W [1 4 2] /Root 1 0 R /Filter /FlateDecode "
            + "/DecodeParms << /Predictor 12 /Columns 1099511627776 >> /Length \(empty.count) >>\nstream\n"
        var huge = Data((xs + body).utf8); huge.append(empty); huge.append(Data("\nendstream\nendobj\nstartxref\n\(xs.utf8.count)\n%%EOF\n".utf8))
        XCTAssertNil(RawPDF(huge))
        XCTAssertNil(RawPDF(Data("startxref".utf8)))
        XCTAssertNil(RawPDF(Data()))
    }

    func testAnObjectStreamWhoseHeaderDisagreesWithTheIndexIsNotRead() throws {
        let objects = Self.objects()
        XCTAssertNotNil(RawPDF(Self.packedFile(objects))?.resolve(.ref(1, 0)))
        let raw = try XCTUnwrap(RawPDF(Self.packedFile(objects, swapHeader: true)))
        // Objects 1 and 2 sit at each other's index; neither is read, and object 3 still is.
        XCTAssertNil(raw.resolve(.ref(1, 0)))
        XCTAssertNil(raw.resolve(.ref(2, 0)))
        XCTAssertNotNil(raw.resolve(.ref(3, 0)))
    }

    func testAnIndirectLengthIsStillReadAsStored() {
        func objects(_ image: Data) -> [Int: Data] {
            var o = Self.objects()
            o[8] = Data("<< \(Self.flateDict) /Length 12 0 R >>\nstream\n".utf8) + image + Data("\nendstream".utf8)
            o[12] = Data("\(image.count)".utf8)
            return o
        }
        let original = Self.file(objects(Self.deflate(Self.gray, level: 9))).0
        XCTAssertEqual(rewritten(original, Self.file(objects(Self.deflate(Self.gray, level: 9)), padding: "%\n").0), [])
        var relabelled = Self.deflate(Self.gray, level: 9)
        relabelled[1] = 0x9C
        let problems = rewritten(original, Self.file(objects(relabelled)).0)
        XCTAssertTrue(problems.contains { $0.contains("stream bytes changed") }, "\(problems)")
    }

    // MARK: The check

    func testAnUntouchedRewritePasses() {
        let objects = Self.objects()
        let original = Self.file(objects).0
        XCTAssertEqual(rewritten(original, original), [])
        // Moved, re-ordered and re-indexed as a full save does; the stream bytes are the same.
        let moved = Self.file(objects, order: objects.keys.sorted().reversed(), padding: "% moved\n").0
        XCTAssertEqual(rewritten(original, moved), [])
        XCTAssertEqual(rewritten(original, Self.packedFile(objects)), [])
    }

    func testARecompressedFlateImageFails() throws {
        let original = Self.file(Self.objects()).0
        let stored = Self.deflate(Self.gray, level: 0)
        XCTAssertNotEqual(stored, Self.deflate(Self.gray, level: 9))
        let candidate = Self.file(Self.objects(flate: stored)).0
        // Quartz decodes both to the same pixels, which is why the decoded comparison let this through.
        XCTAssertEqual(decoded(original, object: ["Resources", "XObject", "Im2"], page: 2), Self.gray)
        XCTAssertEqual(decoded(candidate, object: ["Resources", "XObject", "Im2"], page: 2), Self.gray)
        let problems = rewritten(original, candidate)
        XCTAssertTrue(problems.contains { $0.contains("page 2") && $0.contains("stream bytes changed") }, "\(problems)")
        let packed = rewritten(original, Self.packedFile(Self.objects(flate: stored)))
        XCTAssertTrue(packed.contains { $0.contains("stream bytes changed") }, "\(packed)")
        // The same length, so `/Length` agrees too: only the zlib header's compression-level hint differs (78 DA
        // against 78 9C). The decoded comparison passed this.
        var relabelled = Self.deflate(Self.gray, level: 9)
        XCTAssertEqual(relabelled[1], 0xDA)
        relabelled[1] = 0x9C
        let sameLength = Self.file(Self.objects(flate: relabelled)).0
        XCTAssertEqual(decoded(sameLength, object: ["Resources", "XObject", "Im2"], page: 2), Self.gray)
        let quiet = rewritten(original, sameLength)
        XCTAssertTrue(quiet.contains { $0.contains("page 2") && $0.contains("stream bytes changed") }, "\(quiet)")
    }

    func testAReencodedJBIG2StreamFails() throws {
        let original = Self.file(Self.objects()).0
        let candidate = Self.file(Self.objects(jbig2: Self.jbig2Predicted)).0
        let before = try XCTUnwrap(decoded(original, object: ["Resources", "XObject", "Im1"], page: 1))
        XCTAssertEqual(before, decoded(candidate, object: ["Resources", "XObject", "Im1"], page: 1),
                       "the two encodings decode to the same bits")
        XCTAssertEqual(before.count, 64 / 8 * 32)
        let problems = rewritten(original, candidate)
        XCTAssertTrue(problems.contains { $0.contains("page 1") && $0.contains("stream bytes changed") }, "\(problems)")
    }

    func testAnIncrementalRevisionKeepsItsChecks() {
        let base = Self.file(Self.objects())
        let substitute: [Int: Data] = [
            2: Data("<< /Type /Pages /Kids [3 0 R 6 0 R 21 0 R] /Count 3 >>".utf8),
            21: Data("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Resources << /Font << /F1 11 0 R >> >> /Contents 22 0 R >>".utf8),
            22: Self.stream("", Data("BT /F1 12 Tf 20 100 Td (new reading) Tj ET".utf8)),
        ]
        func check(_ extra: [Int: Data]) -> [String] {
            ReOCRPreservationCheck.problems(original: base.0,
                                            candidate: Self.revise(base, substitute.merging(extra) { $1 }, size: 23),
                                            replacing: [2])
        }
        XCTAssertEqual(check([:]), [])
        XCTAssertEqual(check([5: Self.stream(Self.jbig2Dict, Self.jbig2Plain)]), [], "re-stating an image unchanged")
        let reencoded = check([5: Self.stream(Self.jbig2Dict, Self.jbig2Predicted)])
        XCTAssertTrue(reencoded.contains { $0.contains("page 1") && $0.contains("stream bytes changed") }, "\(reencoded)")
        let recompressed = check([8: Self.stream(Self.flateDict, Self.deflate(Self.gray, level: 1))])
        XCTAssertTrue(recompressed.contains { $0.contains("page 2") && $0.contains("stream bytes changed") }, "\(recompressed)")
    }

    /// Times the check on scratch pairs (`PRESERVATION_BENCH_DIR`: `sample/NNN.pdf` and its qpdf full save in
    /// `candidates/NNN.pdf`); skipped otherwise. Prints the per-file time and any file refused.
    func testBenchOnScratchPairs() throws {
        guard let dir = ProcessInfo.processInfo.environment["PRESERVATION_BENCH_DIR"] else {
            throw XCTSkip("PRESERVATION_BENCH_DIR is not set")
        }
        let root = URL(fileURLWithPath: dir)
        let names = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("sample").path)
            .filter { $0.hasSuffix(".pdf") }.sorted()
        var total = 0.0, refused: [String] = [], raw = 0
        for name in names {
            let original = try Data(contentsOf: root.appendingPathComponent("sample/\(name)"))
            let candidate = try Data(contentsOf: root.appendingPathComponent("candidates/\(name)"))
            if RawPDF(original) != nil, RawPDF(candidate) != nil { raw += 1 }
            let start = Date()
            let problems = rewritten(original, candidate)
            let took = Date().timeIntervalSince(start)
            total += took
            print("BENCH file \(name) \(String(format: "%.3f", took))s \(original.count / 1024) KB")
            if !problems.isEmpty { refused.append("\(name): \(problems.first!)") }
        }
        print("BENCH files=\(names.count) readable-as-stored=\(raw) total=\(String(format: "%.2f", total))s "
              + "per-file=\(String(format: "%.3f", total / Double(max(1, names.count))))s refused=\(refused.count)")
        refused.forEach { print("BENCH refused \($0)") }
    }

    func testAStreamTheReaderCannotReadIsStillComparedDecoded() {
        // A lone CR after `stream` is not read as stored, so this image is compared as Quartz decodes it.
        func objects(_ bytes: Data) -> [Int: Data] {
            var o = Self.objects()
            o[8] = Data("<< \(Self.flateDict) /Length \(bytes.count) >>\nstream\r".utf8) + bytes + Data("\nendstream".utf8)
            return o
        }
        let original = Self.file(objects(Self.deflate(Self.gray, level: 9))).0
        XCTAssertNil(RawPDF(original)?.resolve(.ref(8, 0)))
        XCTAssertEqual(rewritten(original, Self.file(objects(Self.deflate(Self.gray, level: 9)), padding: "%\n").0), [])
        var changed = Self.gray
        changed[0] ^= 0xFF
        let problems = rewritten(original, Self.file(objects(Self.deflate(changed, level: 9))).0)
        XCTAssertFalse(problems.isEmpty)
    }
}
