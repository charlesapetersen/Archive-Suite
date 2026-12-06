import CoreGraphics
import Foundation

extension PrintedNoteLinks {
    /// A merged segment with multiple writable pages links the assembled PDF once.
    public static func linkPerPage(doMerge: Bool, pageCount: Int) -> Bool {
        !(doMerge && pageCount > 1)
    }

    /// Filters one fast OCR line against the accurate lines. All boxes use normalized top-left coordinates.
    /// The caller supplies character boxes only for the ranges the rules inspect.
    public static func raisedSites(text: String, box line: CGRect, confidence: Float, lines: [Line],
                                   boxForRange: (Range<String.Index>) -> CGRect?) -> (body: [Site], leading: [Site]) {
        guard confidence >= 0.2, line.minY > 0.045, line.maxY < 0.96 else { return ([], []) }
        var body: [Site] = []
        var leading: [Site] = []
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        // Fast OCR can read a double quote as a standalone "11", including with trailing spaces.
        guard trimmed != "11" || confidence >= 0.50 else { return ([], []) }
        // W49.proc-footnote-links-recovery: Vision .fast often isolates tiny superscripts into their
        // own mini-observation (h/obs == 1.0, empty prefix). Compare against the enclosing accurate line.
        if let soloLabel = Label(trimmed[...]) {
            if confidence >= 0.30,
               let hostLine = lines.first(where: { acc in
                   line.midX >= acc.box.minX - 0.015 &&
                   line.midX <= acc.box.maxX + 0.045 &&
                   line.minY >= acc.box.minY - 0.5 * acc.box.height &&
                   line.maxY <= acc.box.minY + 0.72 * acc.box.height &&
                   line.height <= 0.62 * acc.box.height
               }) {
                if line.minX <= hostLine.box.minX + 0.025 {
                    leading.append(Site(label: soloLabel, box: line))
                } else if hostLine.text.contains(where: \.isLetter) {
                    body.append(Site(label: soloLabel, box: line))
                }
                return (body: body, leading: leading)
            }
        }
        // A digit must terminate a token. Splitting a mangled word like "an2lysis" can create
        // a convincing small box over an ordinary letter, particularly in deteriorated scans.
        // Match baseline and superscript digits separately so "1914⁶" can yield label 6.
        for match in text.matches(of: #/[0-9]+|[¹²³⁴⁵⁶⁷⁸⁹⁰]+|[*†‡§]/#) {
            let following = text[match.range.upperBound...].first
            guard let label = Label(match.output), following?.isLetter != true, following?.isNumber != true,
                  let box = boxForRange(match.range) else { continue }
            let isUnicodeSuper = match.output.allSatisfy { "¹²³⁴⁵⁶⁷⁸⁹⁰".contains($0) }
            let isSymbol = label.number == nil
            let maxHeightRatio: CGFloat = (isUnicodeSuper || isSymbol) ? 0.82 : 0.68
            let maxBottomRatio: CGFloat = (isUnicodeSuper || isSymbol) ? 0.80 : 0.68
            guard box.width > 0, box.height > 0,
                  box.height <= maxHeightRatio * line.height,
                  box.maxY <= line.minY + maxBottomRatio * line.height else { continue }
            let prefix = text[..<match.range.lowerBound]
            if prefix.isEmpty {
                if following?.isWhitespace == true || following == "." || following == ")" {
                    leading.append(Site(label: label, box: box))
                }
            } else if let neighbor = prefix.lastIndex(where: { !$0.isWhitespace }) {
                let prevChar = prefix[neighbor]
                // W49.proc-footnote-links-recovery: allow short host words (>= 2 letters) and post-number
                // superscripts (e.g. "1914⁶") when clearly raised above the baseline.
                let letterRun = prevChar.isLetter ? prefix[...neighbor].reversed().prefix(while: \.isLetter).count : 0
                let strictlyRaised = isUnicodeSuper || isSymbol ||
                    (box.height <= 0.65 * line.height && box.maxY <= line.minY + 0.65 * line.height)
                let hostOK: Bool
                if prevChar.isNumber {
                    hostOK = strictlyRaised
                } else if prevChar.isLetter {
                    hostOK = letterRun >= 2
                } else {
                    hostOK = prefix.contains(where: \.isLetter) || isUnicodeSuper || isSymbol
                }
                guard hostOK,
                      let host = boxForRange(neighbor..<text.index(after: neighbor)),
                      box.minX - host.maxX < max(box.width * 1.6, 0.006) else { continue }
                body.append(Site(label: label, box: box))
            }
        }
        return (body: body, leading: leading)
    }
}
