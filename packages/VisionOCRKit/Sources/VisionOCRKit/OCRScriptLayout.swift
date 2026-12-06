import CoreText
import Foundation
import NaturalLanguage

/// Layout for scripts where one fixed advance per grapheme does not track the ink.
/// The embedded font remains glyphless. CoreText supplies direction and relative
/// advances, while the OCR box supplies the final line size.
enum OCRScriptLayout {
    struct Cell {
        let character: Character
        let advance: CGFloat
    }

    static func repeatedCellShare(_ cells: [Cell]) -> CGFloat? {
        var smallest: CGFloat?
        for (first, second) in zip(cells, cells.dropFirst())
            where first.character == second.character && !first.character.isWhitespace {
            let advance = min(first.advance, second.advance)
            smallest = min(advance, smallest ?? advance)
        }
        return smallest.map { $0 / cells.reduce(0) { $0 + $1.advance } }
    }

    static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100...0x11FF, 0x2E80...0x2FFF, 0x3040...0x30FF, 0x3100...0x312F,
             0x31A0...0x31BF, 0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
             0xA960...0xA97F, 0xAC00...0xD7FF, 0xF900...0xFAFF, 0xFF66...0xFF9F,
             0x20000...0x2FA1F, 0x30000...0x323AF: return true
        default: return false
        }
    }

    static func isDevanagari(_ scalar: Unicode.Scalar) -> Bool {
        (0x0900...0x097F).contains(scalar.value) || (0xA8E0...0xA8FF).contains(scalar.value)
    }

    static func isHangul(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100...0x11FF, 0xA960...0xA97F, 0xAC00...0xD7FF: return true
        default: return false
        }
    }

    enum Script: CaseIterable {
        case arabic, hebrew, cjk, devanagari

        func contains(_ scalar: Unicode.Scalar) -> Bool {
            switch self {
            case .arabic:
                switch scalar.value {
                case 0x0600...0x06FF, 0x0750...0x077F, 0x0870...0x08FF,
                     0xFB50...0xFDFF, 0xFE70...0xFEFF: return true
                default: return false
                }
            case .hebrew:
                return (0x0590...0x05FF).contains(scalar.value) || (0xFB1D...0xFB4F).contains(scalar.value)
            case .cjk: return isCJK(scalar)
            case .devanagari: return isDevanagari(scalar)
            }
        }

        func ratio(in text: String) -> Double {
            var matched = 0, letters = 0
            for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
                letters += 1
                if contains(scalar) { matched += 1 }
            }
            return letters == 0 ? 0 : Double(matched) / Double(letters)
        }

        static func predominant(in text: String) -> Self? {
            allCases.first { $0.ratio(in: text) > 0.5 }
        }

        func language(for text: String) -> String {
            switch self {
            case .arabic: return "ar"
            case .hebrew: return "he"
            case .devanagari: return "hi"
            case .cjk:
                let scalars = text.unicodeScalars
                if scalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return "ja" }
                if scalars.contains(where: isHangul) { return "ko" }
                return NLLanguageRecognizer.dominantLanguage(for: text) == .traditionalChinese ? "zh-Hant" : "zh-Hans"
            }
        }
    }

    static func isVertical(_ observation: SearchableWriter.Observation, aspect: Double) -> Bool {
        let box = observation.boundingBox
        let turns = (((observation.quarterTurns ?? 0) % 4) + 4) % 4
        return (turns == 0 || turns == 3) && box.width > 0 && box.height * aspect > 1.5 * box.width
            && observation.text.unicodeScalars.lazy.filter(isCJK).prefix(2).count == 2
            && !observation.text.unicodeScalars.contains(where: Recogniser.isRightToLeft)
    }

    private struct Cluster {
        let character: Character
        let offset: Int
    }

    static func horizontalCells(_ text: String) -> [Cell]? {
        guard text.unicodeScalars.contains(where: {
            Recogniser.isRightToLeft($0) || Recogniser.isBidiControl($0) || isCJK($0) || isDevanagari($0)
        }) else { return nil }

        var offset = 0
        let clusters = text.map { character in
            let cluster = Cluster(character: character, offset: offset)
            offset += String(character).utf16.count
            return cluster
        }
        let font = CTFontCreateUIFontForLanguage(.system, 20, nil)
        let attributes = font.map { [NSAttributedString.Key(kCTFontAttributeName as String): $0] } ?? [:]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var order: [Int] = []
        var seen = Set<Int>()
        var widths = [CGFloat](repeating: 0, count: clusters.count)
        let starts = clusters.map(\.offset)
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let range = CTRunGetStringRange(run)
            let start = starts.partitionIndex(atLeast: range.location)
            let end = starts.partitionIndex(atLeast: range.location + range.length)
            let members = start..<end
            for index in CTRunGetStatus(run).contains(.rightToLeft) ? Array(members.reversed()) : Array(members) {
                if seen.insert(index).inserted { order.append(index) }
            }

            let count = CTRunGetGlyphCount(run)
            var indices = [CFIndex](repeating: 0, count: count)
            var advances = [CGSize](repeating: .zero, count: count)
            CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
            CTRunGetAdvances(run, CFRange(location: 0, length: 0), &advances)
            var byCluster: [Int: CGFloat] = [:]
            for (index, advance) in zip(indices, advances) {
                let cluster = starts.partitionIndex(atLeast: index + 1) - 1
                if cluster >= 0 { byCluster[cluster, default: 0] += advance.width }
            }
            let glyphStarts = byCluster.keys.sorted()
            for (index, next) in zip(glyphStarts, glyphStarts.dropFirst() + [end]) {
                // Ligatures can cover several graphemes and give all their advance
                // to one glyph. Keep each grapheme selectable within that advance.
                let span = index..<max(index + 1, next)
                let share = (byCluster[index] ?? 0) / CGFloat(span.count)
                for member in span { widths[member] += share }
            }
        }
        // Controls guide CoreText's ordering. Emitting them as selectable glyphs
        // would give statements such as embeddings a fictitious patch of ink.
        for index in clusters.indices where seen.insert(index).inserted { order.append(index) }
        return order.compactMap { index in
            let character = clusters[index].character
            guard !character.unicodeScalars.allSatisfy(Recogniser.isBidiControl) else { return nil }
            return Cell(character: character, advance: max(1, widths[index]))
        }
    }
}

private extension Array where Element == Int {
    func partitionIndex(atLeast value: Int) -> Int {
        var lower = 0, upper = count
        while lower < upper {
            let middle = (lower + upper) / 2
            if self[middle] < value { lower = middle + 1 } else { upper = middle }
        }
        return lower
    }
}
