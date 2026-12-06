import Darwin
import Foundation

/// Reads the worksheet cells and the workbook parts needed to interpret them. The system archive
/// reader streams named members to memory and never extracts paths to disk.
enum MigrationWorkbook {
    private static let partLimit = 32 * 1024 * 1024

    private enum DatePrecision { case year, month, day, monthDay }
    private enum CellFormat { case date(DatePrecision), paddedNumber(Int) }

    static func read(_ bytes: Data, name: String?, path: String)
        throws -> (table: MigrationInventory.Table, sheet: String) {
        guard bytes.starts(with: [0x50, 0x4b, 0x03, 0x04]) else { throw invalid }
        let workbook = try xml("xl/workbook.xml", in: bytes)
        let sheets = try workbook.nodes(forXPath: "/*/*[local-name()='sheets']/*[local-name()='sheet']")
            .compactMap { $0 as? XMLElement }
        guard let sheet = (name.map { requested in sheets.first { $0.attribute(forName: "name")?.stringValue == requested } }
                          ?? sheets.first),
              let sheetName = sheet.attribute(forName: "name")?.stringValue,
              let id = sheet.attributes?.first(where: { $0.localName == "id" })?.stringValue else {
            throw MigrationError.invalid("The selected worksheet was not found in the workbook.")
        }
        let relationships = try xml("xl/_rels/workbook.xml.rels", in: bytes).rootElement()?.children?
            .compactMap { $0 as? XMLElement } ?? []
        func part(_ relationship: XMLElement) throws -> XMLDocument {
            guard relationship.attribute(forName: "TargetMode")?.stringValue != "External",
                  let target = relationship.attribute(forName: "Target")?.stringValue else { throw invalid }
            let member = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
            guard member.hasPrefix("xl/"), MigrationFiles.relativePath(member),
                  !member.contains(where: { "*?[]".contains($0) }) else { throw invalid }
            return try xml(member, in: bytes)
        }
        func related(_ kind: String) throws -> XMLDocument? {
            try relationships.first { $0.attribute(forName: "Type")?.stringValue?.hasSuffix("/" + kind) == true }
                .map(part)
        }
        guard let sheetRelationship = relationships.first(where: {
            $0.attribute(forName: "Id")?.stringValue == id &&
                $0.attribute(forName: "Type")?.stringValue?.hasSuffix("/worksheet") == true
        }) else { throw invalid }
        let worksheet = try part(sheetRelationship)
        let strings = try related("sharedStrings")?.nodes(forXPath: "/*/*[local-name()='si']").map(text) ?? []
        let styles = try cellFormats(related("styles"))
        let uses1904 = try workbook.nodes(forXPath: "/*/*[local-name()='workbookPr']/@date1904")
            .first?.stringValue.map { $0 == "1" || $0 == "true" } ?? false

        let rowNodes = try worksheet.nodes(forXPath: "/*/*[local-name()='sheetData']/*[local-name()='row']")
        var header: [Int: String] = [:]
        var columns: [String] = []
        var rows: [[String: String]] = []
        var numbers: [Int] = []
        for (index, row) in rowNodes.enumerated() {
            try Task.checkCancellation()
            let rowNumber = (row as? XMLElement)?.attribute(forName: "r")?.stringValue.flatMap(Int.init) ?? index + 1
            var values: [Int: String] = [:]
            for cell in (row.children ?? []).compactMap({ $0 as? XMLElement }) where cell.localName == "c" {
                let address = cell.attribute(forName: "r")?.stringValue ?? ""
                let letter = address.utf8.prefix(while: { (65...90).contains($0) })
                guard (1...3).contains(letter.count) else { throw invalid }
                let column = letter.reduce(0) { $0 * 26 + Int($1) - 64 }
                guard column <= 16_384 else { throw invalid }
                let raw = cell.children?.first { $0.localName == "v" }?.stringValue ?? ""
                let value: String
                switch cell.attribute(forName: "t")?.stringValue {
                case "s":
                    guard let i = Int(raw), strings.indices.contains(i) else { throw invalid }
                    value = strings[i]
                case "inlineStr":
                    value = try text(cell)
                case "d":
                    value = raw.hasSuffix("T00:00:00.000Z") ? String(raw.prefix(10)) : raw
                case "b":
                    value = raw == "1" ? "true" : "false"
                case nil, "n":
                    let style = cell.attribute(forName: "s")?.stringValue.flatMap(Int.init) ?? 0
                    switch styles[style] {
                    case .date(let precision):
                        value = date(raw, uses1904: uses1904, precision: precision) ?? raw
                    case .paddedNumber(let width):
                        if raw.utf8.allSatisfy({ (48...57).contains($0) }), raw.count < width, !raw.isEmpty {
                            value = String(repeating: "0", count: width - raw.count) + raw
                        } else {
                            value = raw
                        }
                    case nil:
                        value = raw
                    }
                default:
                    value = raw
                }
                guard !value.isEmpty else { continue }
                guard values.updateValue(value, forKey: column) == nil else { throw invalid }
            }
            if values.isEmpty { continue }
            if columns.isEmpty {
                columns = values.keys.sorted().compactMap { values[$0] }
                guard Set(columns).count == columns.count,
                      columns.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                    throw MigrationError.invalid("Use unique, nonblank headings in the first worksheet row.")
                }
                header = values
            } else {
                var cells: [String: String] = [:]
                for (column, value) in values {
                    guard let key = header[column] else {
                        throw MigrationError.invalid("Worksheet row \(rowNumber) contains a cell without a heading.")
                    }
                    cells[key] = value
                }
                rows.append(cells)
                numbers.append(rowNumber)
            }
        }
        guard !columns.isEmpty else { throw MigrationError.invalid("The selected worksheet is empty.") }
        return (.init(path: path, columns: columns, rows: rows, profiles: [:], sourceRows: numbers), sheetName)
    }

    private static func text(_ node: XMLNode) throws -> String {
        try node.nodes(forXPath: "./*[local-name()='t'] | ./*[local-name()='r']/*[local-name()='t'] | " +
            "./*[local-name()='is']/*[local-name()='t'] | ./*[local-name()='is']/*[local-name()='r']/*[local-name()='t']")
            .compactMap(\.stringValue).joined()
    }

    private static func cellFormats(_ xml: XMLDocument?) throws -> [Int: CellFormat] {
        guard let xml else { return [:] }
        let formats = try xml.nodes(forXPath: "/*/*[local-name()='numFmts']/*[local-name()='numFmt']")
            .compactMap { $0 as? XMLElement }
        var byID: [Int: CellFormat] = [14: .date(.day), 15: .date(.day), 16: .date(.monthDay),
                                       17: .date(.month), 22: .date(.day)]
        for format in formats {
            guard let id = format.attribute(forName: "numFmtId")?.stringValue.flatMap(Int.init),
                  let code = format.attribute(forName: "formatCode")?.stringValue?.lowercased() else { continue }
            let unquoted = code.replacingOccurrences(of: #""[^"]*"|\\.|\[[^\]]*\]"#, with: "", options: .regularExpression)
            let datePart = unquoted.split(separator: ";").first ?? ""
            if datePart.contains("y") {
                let precision: DatePrecision = datePart.contains("d") ? .day : (datePart.contains("m") ? .month : .year)
                byID[id] = .date(precision)
            } else if datePart.contains("d"), datePart.contains("m") {
                byID[id] = .date(.monthDay)
            } else if (2...32).contains(code.count), code.allSatisfy({ $0 == "0" }) {
                byID[id] = .paddedNumber(code.count)
            }
        }
        let styles = try xml.nodes(forXPath: "/*/*[local-name()='cellXfs']/*[local-name()='xf']")
        var matched: [Int: CellFormat] = [:]
        for (index, node) in styles.enumerated() {
            guard let id = (node as? XMLElement)?.attribute(forName: "numFmtId")?.stringValue.flatMap(Int.init) else { continue }
            matched[index] = byID[id]
        }
        return matched
    }

    private static func date(_ raw: String, uses1904: Bool, precision: DatePrecision) -> String? {
        guard let value = Double(raw), value >= 0, value < 3_000_000 else { return nil }
        let days = Int(value)
        // Excel's 1900 date system includes a fictitious leap day. Keep that serial as entered.
        guard uses1904 || days != 60 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let epoch = calendar.date(from: .init(year: uses1904 ? 1904 : 1899,
                                                    month: uses1904 ? 1 : 12, day: uses1904 ? 1 : 31)),
              let date = calendar.date(byAdding: .day, value: days - (!uses1904 && days > 60 ? 1 : 0), to: epoch) else {
            return nil
        }
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = components.year, let month = components.month, let day = components.day else { return nil }
        switch precision {
        case .year: return String(format: "%04d", year)
        case .month: return String(format: "%04d-%02d", year, month)
        case .day: return String(format: "%04d-%02d-%02d", year, month, day)
        case .monthDay: return String(format: "%02d-%02d", month, day)
        }
    }

    private static func xml(_ member: String, in bytes: Data) throws -> XMLDocument {
        try Task.checkCancellation()
        let reader = Process()
        reader.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        reader.arguments = ["-xOf", "-", "--", member]
        let input = Pipe()
        let output = Pipe()
        reader.standardInput = input
        reader.standardOutput = output
        reader.standardError = FileHandle.nullDevice
        let writer = input.fileHandleForWriting
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { throw invalid }
        try reader.run()
        let finished = DispatchGroup()
        finished.enter()
        DispatchQueue.global(qos: .utility).async {
            defer { finished.leave() }
            try? writer.write(contentsOf: bytes)
            try? writer.close()
        }
        let handle = output.fileHandleForReading
        defer {
            try? handle.close()
            if reader.isRunning { reader.terminate() }
            reader.waitUntilExit()
            finished.wait()
        }
        var part = Data()
        while let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            guard chunk.count <= partLimit - part.count else { throw invalid }
            part.append(chunk)
        }
        reader.waitUntilExit()
        guard reader.terminationStatus == 0, !part.isEmpty,
              let xml = String(data: part, encoding: .utf8), !xml.contains("<!DOCTYPE") else { throw invalid }
        return try XMLDocument(xmlString: xml, options: [.nodeLoadExternalEntitiesNever])
    }

    private static var invalid: MigrationError {
        .invalid("The worksheet could not be read. Choose a standard .xlsx workbook or export the sheet as CSV or TSV.")
    }
}
