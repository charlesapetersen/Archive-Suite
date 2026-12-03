import ArchiveCore
import Foundation

/// Value-only recovery of an explicit box/folder marker identifier from OCR text (W49.proc-value-rules-unit).
public enum ContainerMarkerNumber {
    // The companion's Box and Folder buttons give us the marker type. Recover a missing identifier
    // only when that type is written beside it, including a line break inserted by OCR. A lone
    // number could be a date or page number. A handwritten Box I might be a letter or a digit.
    private static let boxMarkerNumber = try! NSRegularExpression(
        pattern: #"\b((?i:box|carton))\b\s*(?:(?i:no\.?|number|#)\s*)?([0-9]+[A-Za-z]?)[ \t]*\.?[ \t]*$"#,
        options: [.anchorsMatchLines])
    private static let folderMarkerNumber = try! NSRegularExpression(
        pattern: #"\b((?i:folder|foldr|fldr))\b\s*(?:(?i:no\.?|number|#)\s*)?([0-9]+[A-Za-z]?|[A-Z])[ \t]*\.?[ \t]*$"#,
        options: [.anchorsMatchLines])

    public static func explicitMarkerNumber(in text: String, type: ItemType, reader: String,
                                            at date: Date = Date()) -> ContainerValue? {
        guard type != .folder || !ContainerPatterns.isNoFolderSheet(text) else { return nil }
        let field: ContainerField = type == .box ? .container : .folder
        let pattern = type == .box ? boxMarkerNumber : folderMarkerNumber
        let matches = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        let values = Set(matches.compactMap { match -> String? in
            guard let marker = Range(match.range(at: 1), in: text),
                  let identifier = Range(match.range(at: 2), in: text) else { return nil }
            let number = String(text[identifier])
            if type == .folder, number.count == 1, number.first?.isLetter == true { return number }
            let line = "\(type == .folder ? "Folder" : String(text[marker])) \(number)"
            return ContainerLabelReader.proposals(lines: [line], type: type)[field]?.value
        })
        guard values.count == 1, let value = values.first else { return nil }
        return ContainerValue(value, source: .label, reader: reader, at: date)
    }
}
