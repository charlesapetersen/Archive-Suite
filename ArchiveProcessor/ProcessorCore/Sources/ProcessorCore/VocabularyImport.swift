import Foundation

public enum VocabularyImport {
    /// Trim terms and keep the first spelling of each, in source order.
    public static func tags(from text: String, isCSV: Bool) -> [String] {
        let fields: [String]
        if isCSV {
            guard let parsed = csvFields(in: text) else { return [] }
            fields = parsed
        } else {
            fields = text.split { $0 == "," || $0.isNewline }.map(String.init)
        }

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

    private static func csvFields(in text: String) -> [String]? {
        var fields: [String] = []
        var field = ""
        var state: FieldState = .unquoted
        // A combining mark can otherwise form a single Character with a delimiter.
        var input = text.unicodeScalars[...]

        while let scalar = input.popFirst() {
            if scalar == "\r", input.first == "\n" { input.removeFirst() }
            let isNewline = CharacterSet.newlines.contains(scalar)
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
                } else if !field.isEmpty || !CharacterSet.whitespaces.contains(scalar) {
                    field.unicodeScalars.append(scalar)
                }
            case .afterQuote where scalar == "\"":
                field.unicodeScalars.append(scalar)
                state = .quoted
            case .afterQuote, .trailingWhitespace:
                guard CharacterSet.whitespaces.contains(scalar) else { return nil }
                state = .trailingWhitespace
            }
        }

        guard state != .quoted else { return nil }
        fields.append(field)
        return fields
    }
}
