import Foundation
import CoreGraphics
import zlib

/// Adds content and font resources to the freshly written PDF from SearchableWriter's
/// CGContext. It handles Quartz's page tree and classic cross-reference table.
/// Source PDFs go through CoreGraphics first, so their byte syntax never reaches this code.
struct QuartzPDFTextOverlay {
    private let sourceURL: URL
    private let bytes: Data
    private let xrefStart: Int
    private let trailer: String
    private let offsets: [Int]
    private let ends: [Int: Int]
    private var replacements: [Int: Data] = [:]
    private var added: [Data] = []

    init(_ quartz: URL) throws {
        let bytes = try Data(contentsOf: quartz, options: .alwaysMapped)
        let tail = String(decoding: bytes.suffix(128), as: UTF8.self)
        guard let start = Self.groups(#"startxref\s+(\d+)\s+%%EOF\s*$"#, in: tail).first.flatMap(Int.init),
              start > 0, start < bytes.count,
              let trailerMarker = bytes[start...].range(of: Data("trailer".utf8)) else {
            throw SearchableWriter.Failure.cannotWrite
        }
        let table = String(decoding: bytes[start..<trailerMarker.lowerBound], as: UTF8.self)
            .split(whereSeparator: \.isWhitespace)
        guard table.count >= 6, table[0] == "xref", table[1] == "0",
              let count = Int(table[2]), count == (table.count - 3) / 3,
              table.count % 3 == 0 else { throw SearchableWriter.Failure.cannotWrite }
        var offsets: [Int] = []
        for i in stride(from: 3, to: table.count, by: 3) {
            guard let offset = Int(table[i]), (0..<start).contains(offset),
                  (table[i + 1] == "00000" && table[i + 2] == "n")
                    || (offset < count && table[i + 2] == "f") else {
                throw SearchableWriter.Failure.cannotWrite
            }
            offsets.append(table[i + 2] == "f" ? 0 : offset)
        }
        let ordered = offsets.filter { $0 > 0 }.sorted()
        guard offsets.first == 0, Set(ordered).count == ordered.count else {
            throw SearchableWriter.Failure.cannotWrite
        }
        sourceURL = quartz
        self.bytes = bytes
        xrefStart = start
        self.offsets = offsets
        ends = Dictionary(uniqueKeysWithValues: zip(ordered, ordered.dropFirst() + [start]))
        let footer = String(decoding: bytes[trailerMarker.lowerBound...], as: UTF8.self)
        guard let trailerEnd = footer.range(of: "startxref", options: .backwards)?.lowerBound else {
            throw SearchableWriter.Failure.cannotWrite
        }
        trailer = String(footer[..<trailerEnd])
        guard !trailer.contains("/Prev"), Self.groups(#"/Size\s+(\d+)"#, in: trailer) == [String(count)] else {
            throw SearchableWriter.Failure.cannotWrite
        }
    }

    mutating func add(_ object: String) -> Int {
        added.append(Data(object.utf8))
        return offsets.count + added.count - 1
    }

    mutating func addStream(_ data: Data, entries: String = "") -> Int {
        let compressed = Self.deflate(data)
        let body = compressed ?? data
        let filter = compressed == nil ? "" : "/Filter /FlateDecode"
        added.append(Data("<< /Length \(body.count) \(entries) \(filter) >>\nstream\n".utf8)
            + body + Data("\nendstream".utf8))
        return offsets.count + added.count - 1
    }

    private static func deflate(_ data: Data) -> Data? {
        guard data.count >= 128 else { return nil }
        var length = compressBound(uLong(data.count))
        var output = Data(count: Int(length))
        let result = output.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compress2(dst.bindMemory(to: UInt8.self).baseAddress, &length,
                          src.bindMemory(to: UInt8.self).baseAddress, uLong(data.count), Z_DEFAULT_COMPRESSION)
            }
        }
        guard result == Z_OK, length < data.count else { return nil }
        return output.prefix(Int(length))
    }

    mutating func overlay(_ pages: [String], fontEntries: String) throws {
        let pageIDs = try pageObjects()
        guard pageIDs.count == pages.count else { throw SearchableWriter.Failure.cannotWrite }

        // Save graphics state before Quartz's page stream. Reset it before the
        // glyphless stream, so the original ink's transforms never move the layer.
        let save = addStream(Data("q\n".utf8))
        var resources = Set<Int>()
        for (index, content) in pages.enumerated() where !content.isEmpty {
            let page = pageIDs[index]
            let dict = try dictionary(page)
            guard let resource = Self.groups(#"/Resources\s+(\d+)\s+0\s+R"#, in: dict).first.flatMap(Int.init),
                  let visible = Self.groups(#"/Contents\s+(\d+\s+0\s+R)"#, in: dict).first else {
                throw SearchableWriter.Failure.cannotWrite
            }
            resources.insert(resource)
            let overlay = addStream(Data("Q\nq\n\(content)Q\n".utf8))
            replace(page, with: dict.replacingOccurrences(of: #"/Contents\s+\d+\s+0\s+R"#,
                with: "/Contents [\(save) 0 R \(visible) \(overlay) 0 R]", options: .regularExpression))
        }
        for resource in resources {
            let dict = try dictionary(resource)
            let merged: String
            if let fonts = dict.range(of: #"/Font\s*<<"#, options: .regularExpression) {
                merged = String(dict[..<fonts.upperBound]) + " " + fontEntries + " " + dict[fonts.upperBound...]
            } else if !dict.contains("/Font"), let start = dict.range(of: "<<") {
                merged = String(dict[..<start.upperBound]) + " /Font << " + fontEntries + " >> " + dict[start.upperBound...]
            } else {
                throw SearchableWriter.Failure.cannotWrite
            }
            replace(resource, with: merged)
        }
    }

    private func pageObjects() throws -> [Int] {
        guard let root = Self.groups(#"/Root\s+(\d+)\s+0\s+R"#, in: trailer).first.flatMap(Int.init),
              let tree = Self.groups(#"/Pages\s+(\d+)\s+0\s+R"#, in: try dictionary(root)).first.flatMap(Int.init) else {
            throw SearchableWriter.Failure.cannotWrite
        }
        var pages: [Int] = []
        var pending = [tree]
        var visited = Set<Int>()
        while let node = pending.popLast() {
            guard visited.insert(node).inserted else { throw SearchableWriter.Failure.cannotWrite }
            let dict = try dictionary(node)
            if let kids = Self.groups(#"/Kids\s*\[([^\]]*)\]"#, in: dict).first {
                let references = kids.split(whereSeparator: \.isWhitespace)
                guard references.count.isMultiple(of: 3) else { throw SearchableWriter.Failure.cannotWrite }
                for i in stride(from: 0, to: references.count, by: 3).reversed() {
                    guard let id = Int(references[i]), references[i + 1] == "0", references[i + 2] == "R" else {
                        throw SearchableWriter.Failure.cannotWrite
                    }
                    pending.append(id)
                }
            } else if dict.range(of: #"/Type\s*/Page\b"#, options: .regularExpression) != nil {
                pages.append(node)
            } else {
                throw SearchableWriter.Failure.cannotWrite
            }
        }
        return pages
    }

    func write(to url: URL, isCancelled: () -> Bool) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw SearchableWriter.Failure.cannotWrite
        }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        let ordered = offsets.indices.dropFirst().filter { offsets[$0] > 0 }.sorted { offsets[$0] < offsets[$1] }
        var revised = offsets
        var position = 0
        func emit(_ data: Data) throws {
            try file.write(contentsOf: data)
            position += data.count
        }
        func copy(_ range: Range<Int>) throws {
            for start in stride(from: range.lowerBound, to: range.upperBound, by: 1_048_576) {
                guard !isCancelled() else { throw CancellationError() }
                try emit(bytes[start..<min(start + 1_048_576, range.upperBound)])
            }
        }
        try copy(0..<(ordered.first.map { offsets[$0] } ?? xrefStart))
        for id in ordered {
            revised[id] = position
            if let object = replacements[id] {
                try emit(object)
            } else if let end = ends[offsets[id]] {
                try copy(offsets[id]..<end)
            }
        }
        for (i, object) in added.enumerated() {
            guard !isCancelled() else { throw CancellationError() }
            revised.append(position)
            try emit(Data("\(offsets.count + i) 0 obj\n".utf8))
            try emit(object)
            try emit(Data("\nendobj\n".utf8))
        }
        let tableStart = position
        var xref = "xref\n0 \(revised.count)\n"
        let free = revised.indices.dropFirst().filter { revised[$0] == 0 }
        let nextFree = Dictionary(uniqueKeysWithValues: zip([0] + free, free + [0]))
        for (id, offset) in revised.enumerated() {
            guard offset < 10_000_000_000 else { throw SearchableWriter.Failure.cannotWrite }
            if let next = nextFree[id] {
                xref += String(format: "%010lld %05d f \n", Int64(next), id == 0 ? 65535 : 1)
            } else {
                xref += String(format: "%010lld 00000 n \n", Int64(offset))
            }
        }
        let footer = trailer.replacingOccurrences(of: #"/Size\s+\d+"#, with: "/Size \(revised.count)", options: .regularExpression)
        try emit(Data((xref + footer + "startxref\n\(tableStart)\n%%EOF\n").utf8))
        try file.close()
        guard let before = CGPDFDocument(sourceURL as CFURL), let after = CGPDFDocument(url as CFURL),
              before.numberOfPages == after.numberOfPages else { throw SearchableWriter.Failure.cannotWrite }
    }

    private func dictionary(_ id: Int) throws -> String {
        guard offsets.indices.contains(id), let end = ends[offsets[id]], end - offsets[id] < 1_048_576 else {
            throw SearchableWriter.Failure.cannotWrite
        }
        let object = String(decoding: bytes[offsets[id]..<end], as: UTF8.self)
        guard let dict = Self.groups(#"(?s)^\d+ 0 obj\s*(<<.*?>>)\s*endobj\s*$"#, in: object).first else {
            throw SearchableWriter.Failure.cannotWrite
        }
        return dict
    }

    private mutating func replace(_ id: Int, with dictionary: String) {
        replacements[id] = Data("\(id) 0 obj\n\(dictionary)\nendobj\n".utf8)
    }

    private static func groups(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return [] }
        return (1..<match.numberOfRanges).compactMap { i in Range(match.range(at: i), in: text).map { String(text[$0]) } }
    }
}
