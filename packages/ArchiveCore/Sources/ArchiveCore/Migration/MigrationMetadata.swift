import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum MigrationMetadata {
    static func attributes(_ descriptor: Int32, file: inout MigrationInventory.File) throws {
        let length = flistxattr(descriptor, nil, 0, 0)
        guard length >= 0, length <= 1024 * 1024 else { throw badMetadata }
        guard length > 0 else { return }
        var names = [CChar](repeating: 0, count: length)
        guard flistxattr(descriptor, &names, length, 0) == length else { throw badMetadata }
        var finderTags: Data?
        for segment in names.split(separator: 0) {
            guard let name = String(bytes: segment.map(UInt8.init(bitPattern:)), encoding: .utf8) else {
                throw badMetadata
            }
            let size = fgetxattr(descriptor, name, nil, 0, 0, 0)
            guard size >= 0, size <= 16 * 1024 * 1024 else { throw badMetadata }
            var value = Data(count: size)
            if size > 0 {
                let read = value.withUnsafeMutableBytes { fgetxattr(descriptor, name, $0.baseAddress, size, 0, 0) }
                guard read == size else { throw badMetadata }
            }
            file.xattrs[name] = MigrationFiles.digest(value)
            if name == finderTagsXattrName {
                finderTags = value
            } else if name == "com.apple.FinderInfo", value.count >= 10 {
                let label = Int((value[9] & 0x0E) >> 1)
                file.finderColour = FinderLabel(labelNumber: label)?.tokenName.lowercased()
            }
        }
        if let finderTags {
            guard let raw = try PropertyListSerialization.propertyList(from: finderTags, format: nil) as? [String] else {
                throw badMetadata
            }
            file.finderTags = raw.map { tag in
                guard let separator = tag.lastIndex(of: "\n"), tag[tag.index(after: separator)...].count == 1,
                      let label = Int(tag[tag.index(after: separator)...]), (0...7).contains(label) else { return tag }
                return String(tag[..<separator])
            }
        }
    }

    static func inspect(_ data: Data, file: inout MigrationInventory.File,
                        thumbnail: Bool) throws -> MigrationInventory.Table? {
        switch file.format {
        case "pdf": try pdf(data, file: &file, thumbnail: thumbnail)
        case "xmp", "xml": file.metadata = try xmp(data)
        case "csv", "tsv", "json", "jsonld":
            return try table(data, format: file.format, path: file.path)
        default:
            if MigrationInventory.images.contains(file.format) { image(data, file: &file, thumbnail: thumbnail) }
        }
        return nil
    }

    private static func pdf(_ data: Data, file: inout MigrationInventory.File, thumbnail: Bool) throws {
        guard let provider = CGDataProvider(data: data as CFData) else {
            file.issue = "pdf-unreadable"
            return
        }
        try pdf(provider, file: &file, thumbnail: thumbnail ? data : nil)
    }

    /// Inspect a PDF above the metadata buffer limit through its open descriptor, without reading it into memory.
    static func pdf(descriptor: Int32, size: Int64, file: inout MigrationInventory.File) throws {
        let source = DescriptorSource(descriptor: descriptor, size: size)
        var callbacks = CGDataProviderDirectCallbacks(
            version: 0, getBytePointer: nil, releaseBytePointer: nil,
            getBytesAtPosition: { info, buffer, position, count in
                guard let info else { return 0 }
                return Unmanaged<DescriptorSource>.fromOpaque(info).takeUnretainedValue().read(buffer, at: position, count: count)
            },
            releaseInfo: { info in
                if let info { Unmanaged<DescriptorSource>.fromOpaque(info).release() }
            })
        guard let provider = CGDataProvider(directInfo: Unmanaged.passRetained(source).toOpaque(), size: off_t(size),
                                            callbacks: &callbacks) else {
            file.issue = "pdf-unreadable"
            return
        }
        try pdf(provider, file: &file, thumbnail: nil)
        if source.failed {
            // Pages and identity read from part of the file cannot be trusted, so the PDF blocks review.
            file.pages = nil
            file.metadata = [:]
            file.issue = "pdf-unreadable"
        }
    }

    private final class DescriptorSource {
        let descriptor: Int32
        let size: Int64
        var failed = false

        init(descriptor: Int32, size: Int64) {
            self.descriptor = descriptor
            self.size = size
        }

        func read(_ buffer: UnsafeMutableRawPointer, at position: off_t, count: Int) -> Int {
            guard position >= 0, position <= size else { return 0 }
            let wanted = min(count, Int(size - position))
            var done = 0
            while done < wanted {
                let read = pread(descriptor, buffer + done, wanted - done, position + off_t(done))
                if read < 0 && errno == EINTR { continue }
                guard read > 0 else {
                    failed = true
                    break
                }
                done += read
            }
            return done
        }
    }

    private static func pdf(_ provider: CGDataProvider, file: inout MigrationInventory.File, thumbnail data: Data?) throws {
        guard let pdf = CGPDFDocument(provider), !pdf.isEncrypted, pdf.numberOfPages > 0 else {
            file.issue = "pdf-unreadable"
            return
        }
        file.pages = pdf.numberOfPages
        if CataloguePDFIdentity.identity(in: pdf) != nil { file.issue = "already-catalogued" }
        if let data {
            file.thumbnail = PDFThumbnailer.boundedPNG(pdf: data, pageIndex: 0, longestEdge: 440)?.base64EncodedString()
        }
        if let info = pdf.info {
            for key in ["Title", "Author", "Subject", "Keywords", "CreationDate", "ModDate", "Creator", "Producer"] {
                var value: CGPDFStringRef?
                if CGPDFDictionaryGetString(info, key, &value), let value,
                   let string = CGPDFStringCopyTextString(value) {
                    file.metadata["pdf-info." + key] = [string as String]
                }
            }
        }
        if let catalog = pdf.catalog {
            var stream: CGPDFStreamRef?
            if CGPDFDictionaryGetStream(catalog, "Metadata", &stream), let stream {
                var format = CGPDFDataFormat.raw
                if let packet = CGPDFStreamCopyData(stream, &format) {
                    file.metadata.merge(try xmp(packet as Data), uniquingKeysWith: +)
                }
            }
        }
    }

    private static func image(_ data: Data, file: inout MigrationInventory.File, thumbnail: Bool) {
        guard let image = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [String: Any] else {
            file.issue = "image-unreadable"
            return
        }
        for (name, dictionary) in [("exif", kCGImagePropertyExifDictionary), ("iptc", kCGImagePropertyIPTCDictionary),
                                   ("tiff", kCGImagePropertyTIFFDictionary)] {
            if let values = properties[dictionary as String] as? [String: Any] {
                for (key, value) in values {
                    let strings = (value as? [Any] ?? [value]).compactMap(scalar)
                    if !strings.isEmpty { file.metadata[name + "." + key] = strings }
                }
            }
        }
        if let metadata = CGImageSourceCopyMetadataAtIndex(image, 0, nil) {
            file.metadata.merge(xmpFields(metadata), uniquingKeysWith: +)
        }
        file.pages = CGImageSourceGetCount(image)
        guard thumbnail, let preview = CGImageSourceCreateThumbnailAtIndex(image, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 440,
        ] as CFDictionary) else { return }
        let bytes = NSMutableData()
        if let output = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(output, preview, nil)
            if CGImageDestinationFinalize(output) { file.thumbnail = bytes.base64EncodedString() }
        }
    }

    private static func xmp(_ data: Data) throws -> [String: [String]] {
        guard let string = String(data: data, encoding: .utf8),
              !string.localizedCaseInsensitiveContains("<!DOCTYPE"),
              let metadata = CGImageMetadataCreateFromXMPData(data as CFData) else { throw badMetadata }
        return xmpFields(metadata)
    }

    private static func xmpFields(_ metadata: CGImageMetadata) -> [String: [String]] {
        var fields: [String: [String]] = [:]
        let options = [kCGImageMetadataEnumerateRecursively: true] as CFDictionary
        CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, options) { path, tag in
            let key = "xmp." + (path as String)
            // Enumerating children retains each array entry, including language-specific alternatives.
            if let value = CGImageMetadataTagCopyValue(tag) as? String, !value.isEmpty {
                fields[key, default: []].append(value)
            }
            return true
        }
        return fields
    }

    private static func scalar(_ value: Any) -> String? {
        if let text = value as? String { return text }
        return (value as? NSNumber)?.stringValue
    }

    static func profile(_ table: MigrationInventory.Table, joins: [String: Set<String>]) -> MigrationInventory.Table {
        var profiles: [String: MigrationInventory.Column] = [:]
        for column in table.columns {
            let values = table.rows.compactMap { $0[column] }.filter { !$0.isEmpty }
            var counts: [String: Int] = [:]
            var matches: [String: Int] = [:]
            for value in values {
                counts[value, default: 0] += 1
                for (kind, keys) in joins {
                    let key = kind == "stem" ? MigrationInventory.stem(value) : value
                    if keys.contains(key) { matches[kind, default: 0] += 1 }
                }
            }
            profiles[column] = .init(filled: values.count, distinct: counts.count,
                                     commonValues: counts.count <= 20 ? counts : [:], candidateJoins: matches)
        }
        return .init(path: table.path, columns: table.columns, rows: table.rows, profiles: profiles, sourceRows: table.sourceRows)
    }

    static func table(_ data: Data, format: String, path: String,
                      allowSingleObject: Bool = false) throws -> MigrationInventory.Table {
        if format == "json" || format == "jsonld" {
            try CatalogueJSON.check(data, maximumBytes: MigrationInventory.metadataLimit)
            let rows: [Data]
            if data.first(where: { ![9, 10, 13, 32].contains($0) }) == 91 {
                rows = try CatalogueJSON.entries(in: data)
            } else {
                let object = try CatalogueJSON.Object(data)
                if let wrapped = object["@graph"] ?? object["items"] {
                    rows = try CatalogueJSON.entries(in: wrapped)
                } else if allowSingleObject {
                    rows = [data]
                } else {
                    throw badMetadata
                }
            }
            let decoder = JSONDecoder()
            var columns: Set<String> = []
            let converted = try rows.map { row in
                try Task.checkCancellation()
                let object = try CatalogueJSON.Object(row)
                columns.formUnion(object.keys)
                var cells: [String: String] = [:]
                for key in object.keys {
                    guard let raw = object[key], raw != Data("null".utf8) else { continue }
                    cells[key] = raw.first == 34 ? try decoder.decode(String.self, from: raw) : String(decoding: raw, as: UTF8.self)
                }
                return cells
            }
            return .init(path: path, columns: columns.sorted(), rows: converted, profiles: [:])
        }
        guard var string = String(data: data, encoding: .utf8) else { throw badMetadata }
        if string.unicodeScalars.first == "\u{FEFF}" { string.unicodeScalars.removeFirst() }
        let rows = try delimited(string, separator: format == "tsv" ? "\t" : ",")
        guard let columns = rows.first, !columns.isEmpty, Set(columns).count == columns.count,
              columns.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              rows.dropFirst().allSatisfy({ $0.count == columns.count }) else { throw badMetadata }
        return .init(path: path, columns: columns,
                     rows: rows.dropFirst().map { Dictionary(uniqueKeysWithValues: zip(columns, $0)) }, profiles: [:])
    }

    private static func delimited(_ text: String, separator: Unicode.Scalar) throws -> [[String]] {
        enum Field { case start, plain, quoted, afterQuote }
        var state = Field.start
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var skipLF = false
        func endField() {
            row.append(field)
            field = ""
            state = .start
        }
        for scalar in text.unicodeScalars {
            if skipLF {
                skipLF = false
                if scalar == "\n" { continue }
            }
            if state == .quoted {
                if scalar == "\"" { state = .afterQuote }
                else { field.unicodeScalars.append(scalar) }
            } else if scalar == separator {
                endField()
            } else if scalar == "\r" || scalar == "\n" {
                endField()
                try Task.checkCancellation()
                rows.append(row)
                row.removeAll()
                skipLF = scalar == "\r"
            } else if scalar == "\"" {
                guard state != .plain else { throw badMetadata }
                if state == .afterQuote { field.append("\"") }
                state = .quoted
            } else {
                guard state != .afterQuote else { throw badMetadata }
                field.unicodeScalars.append(scalar)
                state = .plain
            }
        }
        guard state != .quoted else { throw badMetadata }
        if state != .start || !row.isEmpty {
            endField()
            rows.append(row)
        }
        return rows
    }

    private static var badMetadata: MigrationError { .invalid("Metadata could not be read without guessing.") }
}
