import Foundation
import zlib

/// A PDF's objects read through its own cross-reference data, so the preservation check can compare a stream's
/// bytes as stored instead of Quartz's decoded copy (W49.preservation-check-raw-streams). Quartz offers no way to
/// get a stream's stored bytes: `CGPDFStreamCopyData` decodes every filter but JPEG and JPEG 2000, which made the
/// check decode each scanned page's JBIG2 image and let a recompressed Flate image pass.
///
/// It reads only what it can read exactly: cross-reference tables and streams (with `/Prev`, `/XRefStm`, Flate and
/// PNG predictors), object streams, and each object's header, which must name the object and generation the
/// cross-reference gave. A stream's bytes are its `/Length` from the byte after `stream` and its end of line, and
/// `endstream` must follow them. Anything else gives nil, and the caller falls back to the decoded comparison. It
/// does not repair a broken file, as Quartz may; the check therefore also requires each object it pairs with
/// Quartz's to carry the same keys, and each stream the same `/Length`.
final class RawPDF {
    indirect enum Value {
        case null
        case other                       // a boolean, real or string: never needed here
        case int(Int)
        case name(String)
        case array([Value])
        case dict([String: Value])
        case ref(Int, Int)
        case stream(object: Int, dict: [String: Value])
    }

    private enum Entry { case free, offset(Int, generation: Int), compressed(stream: Int, index: Int) }

    private let bytes: [UInt8]
    private var entries: [Int: Entry] = [:]
    private(set) var trailer: [String: Value] = [:]
    private var objects: [Int: (generation: Int, value: Value)] = [:]
    private var streamRanges: [Int: Range<Int>] = [:]
    private var objectStreams: [Int: (decoded: [UInt8], numbers: [Int], offsets: [Int])] = [:]
    private var resolving = Set<Int>()
    /// What decoding cross-reference and object streams may hold in all, so a hostile file cannot exhaust memory.
    private var decodeBudget = 256 << 20

    init?(_ data: Data) {
        bytes = [UInt8](data)
        guard let start = Self.startXref(bytes) else { return nil }
        var pending: Int? = start
        var visited = Set<Int>()
        var first = true
        while let offset = pending {
            guard visited.insert(offset).inserted, visited.count <= 256, offset >= 0, offset < bytes.count,
                  let section = readSection(at: offset) else { return nil }
            for (number, entry) in section.entries where entries[number] == nil { entries[number] = entry }
            if first { trailer = section.trailer; first = false }
            switch section.trailer["Prev"] {
            case nil: pending = nil
            case .int(let prev)?: pending = prev
            default: return nil
            }
        }
        guard case .ref? = trailer["Root"] else { return nil }
        // Every object the cross-reference places in the file must start where it says. A file that fails this is
        // one Quartz may repair by scanning, and then its objects need not be the ones read here. The one exception
        // is an in-use entry at offset 0, the file's header, which Apple's own PDF writer leaves for unused objects:
        // Quartz reads such an object as missing and repairs nothing (measured 2026-12-02), and so does this.
        for (number, entry) in entries {
            guard case .offset(let offset, let generation) = entry else { continue }
            if offset == 0 { entries[number] = .free; continue }
            var p = Parser(bytes, at: offset)
            guard case .int(number)? = p.token(), case .int(generation)? = p.token(), p.keyword("obj") else { return nil }
        }
    }

    // MARK: Objects

    /// `value` with every reference followed; nil when one cannot be read exactly.
    func resolve(_ value: Value) -> Value? {
        var current = value
        for _ in 0..<32 {
            guard case .ref(let number, let generation) = current else { return current }
            guard let next = object(number, generation: generation) else { return nil }
            current = next
        }
        return nil
    }

    /// The stored bytes of stream object `number`, or nil.
    func streamBytes(_ number: Int) -> ArraySlice<UInt8>? {
        guard let range = streamRanges[number] else { return nil }
        return bytes[range]
    }

    /// The document's pages in order, walking `/Root`'s page tree; nil when it cannot be walked exactly.
    func pages(limit: Int) -> [Value]? {
        guard let root = trailer["Root"], case .dict(let catalog)? = resolve(root),
              let top = catalog["Pages"] else { return nil }
        var out: [Value] = []
        var visited = Set<Int>()
        func walk(_ node: Value, depth: Int) -> Bool {
            guard depth < 64, out.count <= limit else { return false }
            if case .ref(let n, _) = node, !visited.insert(n).inserted { return false }
            guard case .dict(let d)? = resolve(node) else { return false }
            let type: String? = { if case .name(let t)? = d["Type"] { return t }; return nil }()
            if type == "Page" || (type == nil && d["Kids"] == nil) { out.append(.dict(d)); return true }
            guard type == "Pages" || type == nil, let kids = d["Kids"], case .array(let list)? = resolve(kids) else {
                return false
            }
            return list.allSatisfy { walk($0, depth: depth + 1) }
        }
        return walk(top, depth: 0) ? out : nil
    }

    private func object(_ number: Int, generation: Int) -> Value? {
        if let cached = objects[number] { return cached.generation == generation ? cached.value : nil }
        // A chain of references (a `/Length` naming an object in an object stream whose `/Length` …) is bounded.
        guard resolving.count < 32, resolving.insert(number).inserted else { return nil }
        defer { resolving.remove(number) }
        let value: Value?
        switch entries[number] {
        case .offset(let offset, let gen)? where gen == generation:
            value = readObject(number, generation: gen, at: offset)
        case .compressed(let stream, let index)? where generation == 0:
            value = readCompressed(number, stream: stream, index: index)
        default:
            value = nil
        }
        if let value { objects[number] = (generation, value) }
        return value
    }

    private func readObject(_ number: Int, generation: Int, at offset: Int) -> Value? {
        guard offset >= 0, offset < bytes.count else { return nil }
        var p = Parser(bytes, at: offset)
        guard case .int(number)? = p.token(), case .int(generation)? = p.token(), p.keyword("obj"),
              let value = p.value() else { return nil }
        guard p.keyword("stream") else { return value }
        guard case .dict(let dict) = value else { return nil }
        // The keyword's end of line is CR LF or LF (ISO 32000 7.3.8.1); a lone CR is not read.
        var start = p.index
        if start < bytes.count, bytes[start] == 0x0D { start += 1 }
        guard start < bytes.count, bytes[start] == 0x0A else { return nil }
        start += 1
        guard let lengthValue = dict["Length"], case .int(let length)? = resolve(lengthValue), length >= 0,
              length <= bytes.count - start else { return nil }
        var end = Parser(bytes, at: start + length)
        guard end.keyword("endstream") else { return nil }
        streamRanges[number] = start..<(start + length)
        return .stream(object: number, dict: dict)
    }

    private func readCompressed(_ number: Int, stream: Int, index: Int) -> Value? {
        if objectStreams[stream] == nil {
            guard case .stream(_, let dict)? = object(stream, generation: 0),
                  case .name("ObjStm")? = dict["Type"], case .int(let count)? = dict["N"].flatMap(resolve),
                  case .int(let first)? = dict["First"].flatMap(resolve), count >= 0, count < 1_000_000,
                  let stored = streamBytes(stream), let decoded = decode(Array(stored), dict),
                  first >= 0, first <= decoded.count else { return nil }
            var header = Parser(decoded, at: 0)
            var numbers: [Int] = [], offsets: [Int] = []
            for _ in 0..<count {
                guard case .int(let n)? = header.token(), case .int(let o)? = header.token(),
                      header.index <= first, o >= 0, o < decoded.count - first else { return nil }
                numbers.append(n)
                offsets.append(first + o)
            }
            objectStreams[stream] = (decoded, numbers, offsets)
        }
        // The cross-reference's index and the stream's header must agree on which object this is.
        guard let (decoded, numbers, offsets) = objectStreams[stream], index >= 0, index < numbers.count,
              numbers[index] == number else { return nil }
        let at = offsets[index]
        var p = Parser(decoded, at: at)
        guard let value = p.value() else { return nil }
        if case .stream = value { return nil }
        return value
    }

    // MARK: Cross-reference sections

    private struct Section { var entries: [Int: Entry]; var trailer: [String: Value] }

    private func readSection(at offset: Int) -> Section? {
        var p = Parser(bytes, at: offset)
        if p.keyword("xref") {
            guard var section = readTable(&p) else { return nil }
            if case .int(let hidden)? = section.trailer["XRefStm"] {
                // A hybrid file: the stream supplies what the table leaves free or missing (ISO 32000 7.5.8.4).
                guard hidden >= 0, hidden < bytes.count, let extra = readXrefStream(at: hidden) else { return nil }
                for (n, e) in extra.entries {
                    switch section.entries[n] { case nil, .free?: section.entries[n] = e; default: break }
                }
            }
            return section
        }
        return readXrefStream(at: offset)
    }

    private func readTable(_ p: inout Parser) -> Section? {
        var out: [Int: Entry] = [:]
        while true {
            if p.keyword("trailer") {
                guard case .dict(let trailer)? = p.value() else { return nil }
                return Section(entries: out, trailer: trailer)
            }
            guard case .int(let start)? = p.token(), case .int(let count)? = p.token(),
                  start >= 0, start < 100_000_000, count >= 0, count < 10_000_000 else { return nil }
            for n in start..<(start + count) {
                guard case .int(let offset)? = p.token(), case .int(let gen)? = p.token() else { return nil }
                let entry: Entry
                if p.keyword("n") { entry = .offset(offset, generation: gen) }
                else if p.keyword("f") { entry = .free }
                else { return nil }
                if out[n] == nil { out[n] = entry }
            }
        }
    }

    private func readXrefStream(at offset: Int) -> Section? {
        var p = Parser(bytes, at: offset)
        guard case .int(let number)? = p.token(), case .int(let gen)? = p.token(),
              case .stream(_, let dict)? = readObject(number, generation: gen, at: offset),
              case .name("XRef")? = dict["Type"], case .array(let w)? = dict["W"],
              case .int(let size)? = dict["Size"], let stored = streamBytes(number),
              let data = decode(Array(stored), dict) else { return nil }
        let widths = w.compactMap { v -> Int? in if case .int(let i) = v, i >= 0, i <= 8 { return i }; return nil }
        guard w.count == 3, widths.count == 3, size >= 0, size < 100_000_000 else { return nil }
        var ranges: [(Int, Int)] = []
        if case .array(let index)? = dict["Index"] {
            guard index.count % 2 == 0 else { return nil }
            for i in stride(from: 0, to: index.count, by: 2) {
                guard case .int(let s) = index[i], case .int(let c) = index[i + 1], s >= 0, s < 100_000_000,
                      c >= 0, c < 100_000_000 else { return nil }
                ranges.append((s, c))
            }
        } else {
            ranges = [(0, size)]
        }
        let rowLength = widths.reduce(0, +)
        guard rowLength > 0 else { return nil }
        var out: [Int: Entry] = [:]
        var at = 0
        func field(_ width: Int) -> Int {
            var v = 0
            for _ in 0..<width { v = v << 8 | Int(data[at]); at += 1 }
            return v
        }
        for (start, count) in ranges {
            guard count <= (data.count - at) / rowLength else { return nil }
            for n in start..<(start + count) {
                let type = widths[0] == 0 ? 1 : field(widths[0])
                let a = field(widths[1]), b = field(widths[2])
                let entry: Entry
                switch type {
                case 0: entry = .free
                case 1: entry = .offset(a, generation: b)
                case 2: entry = .compressed(stream: a, index: b)
                default: continue   // reserved types are treated as references to null (7.5.8.3)
                }
                if out[n] == nil { out[n] = entry }
            }
        }
        return Section(entries: out, trailer: dict)
    }

    private static func startXref(_ b: [UInt8]) -> Int? {
        let needle = Array("startxref".utf8)
        var i = b.count - needle.count
        let floor = max(0, b.count - 4096)
        while i >= floor {
            if b[i] == needle[0], Array(b[i..<(i + needle.count)]) == needle {
                var p = Parser(b, at: i + needle.count)
                if case .int(let offset)? = p.token() { return offset }
                return nil
            }
            i -= 1
        }
        return nil
    }

    // MARK: Decoding (cross-reference and object streams only)

    private func decode(_ stored: [UInt8], _ dict: [String: Value]) -> [UInt8]? {
        var filters: [Value] = []
        switch dict["Filter"].flatMap(resolve) {
        case nil: break
        case let name?:
            if case .array(let list) = name { filters = list } else { filters = [name] }
        }
        guard filters.count <= 1 else { return nil }
        guard let filter = filters.first else { return stored }
        guard case .name(let name) = filter, name == "FlateDecode" || name == "Fl" else { return nil }
        guard let inflated = Self.inflate(stored, limit: decodeBudget) else { return nil }
        decodeBudget -= inflated.count
        var parms: [String: Value] = [:]
        switch dict["DecodeParms"].flatMap(resolve) {
        case nil, .null?: break
        case .dict(let d)?: parms = d
        case .array(let list)?:
            if case .dict(let d)? = list.first.flatMap(resolve) { parms = d }
        default: return nil
        }
        func int(_ key: String, _ fallback: Int) -> Int? {
            guard let v = parms[key] else { return fallback }
            if case .int(let i)? = resolve(v) { return i }
            return nil
        }
        guard let predictor = int("Predictor", 1) else { return nil }
        if predictor == 1 { return inflated }
        guard predictor >= 10, let colors = int("Colors", 1), let bits = int("BitsPerComponent", 8),
              let columns = int("Columns", 1), colors > 0, colors <= 32, bits == 8, columns > 0,
              columns <= inflated.count, colors * columns < inflated.count else { return nil }
        return Self.unpredictPNG(inflated, bytesPerPixel: colors, rowLength: colors * columns)
    }

    private static func inflate(_ input: [UInt8], limit: Int) -> [UInt8]? {
        var stream = z_stream()
        guard inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&stream) }
        var out: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        var input = input
        var status: Int32 = Z_OK
        input.withUnsafeMutableBufferPointer { inBuf in
            stream.next_in = inBuf.baseAddress
            stream.avail_in = uInt(inBuf.count)
            repeat {
                chunk.withUnsafeMutableBufferPointer { outBuf in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(outBuf.count)
                    status = zlib.inflate(&stream, Z_NO_FLUSH)
                    out.append(contentsOf: outBuf[0..<(outBuf.count - Int(stream.avail_out))])
                }
            } while status == Z_OK && out.count <= limit
        }
        return status == Z_STREAM_END && out.count <= limit ? out : nil
    }

    private static func unpredictPNG(_ data: [UInt8], bytesPerPixel bpp: Int, rowLength: Int) -> [UInt8]? {
        let stride = rowLength + 1
        guard data.count % stride == 0 else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(data.count / stride * rowLength)
        var previous = [UInt8](repeating: 0, count: rowLength)
        for row in 0..<(data.count / stride) {
            let type = data[row * stride]
            var line = Array(data[(row * stride + 1)..<((row + 1) * stride)])
            for i in 0..<rowLength {
                let left = i >= bpp ? Int(line[i - bpp]) : 0
                let up = Int(previous[i])
                let upLeft = i >= bpp ? Int(previous[i - bpp]) : 0
                let add: Int
                switch type {
                case 0: add = 0
                case 1: add = left
                case 2: add = up
                case 3: add = (left + up) / 2
                case 4:
                    let p = left + up - upLeft
                    let pa = abs(p - left), pb = abs(p - up), pc = abs(p - upLeft)
                    add = pa <= pb && pa <= pc ? left : (pb <= pc ? up : upLeft)
                default: return nil
                }
                line[i] = UInt8(truncatingIfNeeded: Int(line[i]) + add)
            }
            out.append(contentsOf: line)
            previous = line
        }
        return out
    }

    // MARK: Syntax

    struct Parser {
        let b: [UInt8]
        var index: Int

        /// A negative start reads as the end, where every read fails.
        init(_ b: [UInt8], at index: Int) { self.b = b; self.index = index >= 0 ? index : b.count }

        private static func isSpace(_ c: UInt8) -> Bool { c == 0 || c == 9 || c == 10 || c == 12 || c == 13 || c == 32 }
        private static func isDelimiter(_ c: UInt8) -> Bool { "()<>[]{}/%".utf8.contains(c) }
        private static func isRegular(_ c: UInt8) -> Bool { !isSpace(c) && !isDelimiter(c) }

        mutating func skipSpace() {
            while index < b.count {
                if Self.isSpace(b[index]) { index += 1 }
                else if b[index] == UInt8(ascii: "%") {
                    while index < b.count, b[index] != 10, b[index] != 13 { index += 1 }
                } else { return }
            }
        }

        /// Consumes `word` if it is the next token in full.
        mutating func keyword(_ word: String) -> Bool {
            skipSpace()
            let w = Array(word.utf8)
            guard index + w.count <= b.count, Array(b[index..<(index + w.count)]) == w,
                  index + w.count == b.count || !Self.isRegular(b[index + w.count]) else { return false }
            index += w.count
            return true
        }

        /// The next number as `.int` (or `.other` for a real); nil and no move otherwise.
        mutating func token() -> Value? {
            skipSpace()
            let start = index
            var end = index
            while end < b.count, Self.isRegular(b[end]) { end += 1 }
            guard end > start, let text = String(bytes: b[start..<end], encoding: .ascii) else { return nil }
            if let i = Int(text) { index = end; return .int(i) }
            if Double(text) != nil { index = end; return .other }
            return nil
        }

        mutating func value(depth: Int = 0) -> Value? {
            guard depth < 100 else { return nil }
            skipSpace()
            guard index < b.count else { return nil }
            switch b[index] {
            case UInt8(ascii: "/"):
                index += 1
                var name: [UInt8] = []
                while index < b.count, Self.isRegular(b[index]) {
                    if b[index] == UInt8(ascii: "#"), index + 2 < b.count,
                       let v = UInt8(String(bytes: b[(index + 1)...(index + 2)], encoding: .ascii) ?? "", radix: 16) {
                        name.append(v); index += 3
                    } else {
                        name.append(b[index]); index += 1
                    }
                }
                return .name(String(decoding: name, as: UTF8.self))
            case UInt8(ascii: "<"):
                if index + 1 < b.count, b[index + 1] == UInt8(ascii: "<") {
                    index += 2
                    var d: [String: Value] = [:]
                    while true {
                        skipSpace()
                        guard index + 1 < b.count else { return nil }
                        if b[index] == UInt8(ascii: ">"), b[index + 1] == UInt8(ascii: ">") { index += 2; return .dict(d) }
                        guard case .name(let key)? = value(depth: depth + 1),
                              let v = value(depth: depth + 1) else { return nil }
                        // A null value is the same as no entry (7.3.7).
                        if case .null = v { d[key] = nil } else { d[key] = v }
                    }
                }
                guard let close = b[index...].firstIndex(of: UInt8(ascii: ">")) else { return nil }
                index = close + 1
                return .other
            case UInt8(ascii: "["):
                index += 1
                var items: [Value] = []
                while true {
                    skipSpace()
                    guard index < b.count else { return nil }
                    if b[index] == UInt8(ascii: "]") { index += 1; return .array(items) }
                    guard let v = value(depth: depth + 1) else { return nil }
                    items.append(v)
                }
            case UInt8(ascii: "("):
                var level = 0
                while index < b.count {
                    let c = b[index]
                    index += 1
                    if c == UInt8(ascii: "\\") { index += 1 }
                    else if c == UInt8(ascii: "(") { level += 1 }
                    else if c == UInt8(ascii: ")") { level -= 1; if level == 0 { return .other } }
                }
                return nil
            default:
                if keyword("null") { return .null }
                if keyword("true") || keyword("false") { return .other }
                guard let number = token() else { return nil }
                guard case .int(let n) = number, n >= 0 else { return number }
                // `N G R` is a reference.
                let save = index
                if case .int(let g)? = token(), g >= 0, keyword("R") { return .ref(n, g) }
                index = save
                return number
            }
        }
    }
}
