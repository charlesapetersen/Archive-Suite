import Foundation

public enum VocabularyImport {
    /// What an imported file gives the Tag Vocabulary sheet: its tags, or why it gives none, in words the sheet shows
    /// under the editor (W49.proc-s223-verify).
    public enum Outcome: Equatable, Sendable {
        case tags([String])
        case refused(String)
    }

    public static func importing(_ data: Data, isCSV: Bool) -> Outcome {
        guard let text = String(data: data, encoding: .utf8) else {
            return .refused("Nothing was imported: this file is not saved as UTF-8 text. Save it as UTF-8 (in Excel, "
                + "CSV UTF-8) and import it again.")
        }
        let fields: [String]
        if isCSV {
            switch csvFields(in: text) {
            case .success(let parsed): fields = parsed
            case .failure(.unclosedQuote(let line)):
                return .refused("Nothing was imported: a quotation mark on line \(line) is never closed. "
                    + "Fix that line and import again.")
            case .failure(.textAfterQuote(let line)):
                return .refused("Nothing was imported: line \(line) has text after a closing quotation mark. "
                    + "Fix that line and import again.")
            }
        } else {
            fields = plainFields(in: text)
        }
        let tags = unique(fields)
        return tags.isEmpty ? .refused("Nothing was imported: the file has no tags in it.") : .tags(tags)
    }

    /// Trim terms and keep the first spelling of each, in source order.
    public static func tags(from text: String, isCSV: Bool) -> [String] {
        let fields: [String]
        if isCSV {
            guard case .success(let parsed) = csvFields(in: text) else { return [] }
            fields = parsed
        } else {
            fields = plainFields(in: text)
        }
        return unique(fields)
    }

    private static func plainFields(in text: String) -> [String] {
        text.split { $0 == "," || $0.isNewline }.map(String.init)
    }

    private static func unique(_ fields: [String]) -> [String] {
        var seen = Set<String>()
        return fields.compactMap { field in
            let tag = field.trimmingCharacters(in: .whitespaces)
            guard !tag.isEmpty, seen.insert(tag.lowercased()).inserted else { return nil }
            return tag
        }
    }

    private enum FieldState {
        case unquoted, quoted, afterQuote, trailingWhitespace
    }

    /// Where a CSV stops parsing, by the file's own line numbers (a quoted line break counts as a line).
    private enum CSVProblem: Error {
        case unclosedQuote(line: Int), textAfterQuote(line: Int)
    }

    private static func csvFields(in text: String) -> Result<[String], CSVProblem> {
        var fields: [String] = []
        var field = ""
        var state: FieldState = .unquoted
        var line = 1, quoteLine = 1
        // A combining mark can otherwise form a single Character with a delimiter.
        var input = text.unicodeScalars[...]

        while let scalar = input.popFirst() {
            if scalar == "\r", input.first == "\n" { input.removeFirst() }
            let isNewline = CharacterSet.newlines.contains(scalar)
            defer { if isNewline { line += 1 } }
            switch state {
            case .quoted:
                if scalar == "\"" {
                    state = .afterQuote
                } else {
                    // The editor and run settings store one term per line.
                    field.unicodeScalars.append(isNewline ? " " : scalar)
                }
            case _ where scalar == "," || isNewline:
                fields.append(field)
                field = ""
                state = .unquoted
            case .unquoted:
                if field.isEmpty && scalar == "\"" {
                    state = .quoted
                    quoteLine = line
                } else if !field.isEmpty || !CharacterSet.whitespaces.contains(scalar) {
                    field.unicodeScalars.append(scalar)
                }
            case .afterQuote where scalar == "\"":
                field.unicodeScalars.append(scalar)
                state = .quoted
            case .afterQuote, .trailingWhitespace:
                guard CharacterSet.whitespaces.contains(scalar) else { return .failure(.textAfterQuote(line: line)) }
                state = .trailingWhitespace
            }
        }

        guard state != .quoted else { return .failure(.unclosedQuote(line: quoteLine)) }
        fields.append(field)
        return .success(fields)
    }
}
