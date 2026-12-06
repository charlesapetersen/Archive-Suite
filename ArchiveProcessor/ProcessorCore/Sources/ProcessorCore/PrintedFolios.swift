import CoreGraphics
import Foundation

public extension PrintedNavigation {
    struct Folio: Hashable, Sendable {
        public enum Style: Hashable, Sendable { case roman, arabic }

        public let style: Style
        public let number: Int

        public init?(_ text: String) {
            let token = text.precomposedStringWithCompatibilityMapping.lowercased()
            if let value = Int(token), (1...99_999).contains(value), String(value) == token {
                self.init(style: .arabic, number: value)
                return
            }
            let upper = token.uppercased()
            var value = 0
            var remaining = upper[...]
            for (symbol, amount) in Self.romanDigits {
                while remaining.hasPrefix(symbol) {
                    value += amount
                    remaining = remaining.dropFirst(symbol.count)
                }
            }
            guard remaining.isEmpty, (1...3999).contains(value), Self.roman(value) == upper else { return nil }
            self.init(style: .roman, number: value)
        }

        init(style: Style, number: Int) {
            self.style = style
            self.number = number
        }

        public var label: String {
            style == .arabic ? String(number) : Self.roman(number).lowercased()
        }

        private static let romanDigits = [
            ("M", 1000), ("CM", 900), ("D", 500), ("CD", 400), ("C", 100), ("XC", 90),
            ("L", 50), ("XL", 40), ("X", 10), ("IX", 9), ("V", 5), ("IV", 4), ("I", 1),
        ]

        private static func roman(_ number: Int) -> String {
            var remaining = number
            var result = ""
            for (symbol, amount) in romanDigits {
                result += String(repeating: symbol, count: remaining / amount)
                remaining %= amount
            }
            return result
        }
    }

    /// Piecewise offsets supported by at least two observed folios. Only the span between the
    /// first and last agreeing observations is covered. A conflicting page breaks the span.
    struct FolioMap: Sendable {
        private struct Run: Sendable {
            let style: Folio.Style
            let numbers: ClosedRange<Int>
            let offset: Int
        }

        private let runs: [Run]
        private let observations: [Folio: Set<Int>]

        fileprivate init(evidence: [(Int, Set<Folio>)]) {
            var observations: [Folio: Set<Int>] = [:]
            var runs: [Run] = []
            var first: (folio: Folio, offset: Int)?
            var last: Folio?

            func finishRun() {
                if let first, let last, first.folio.number < last.number {
                    runs.append(Run(style: last.style, numbers: first.folio.number...last.number, offset: first.offset))
                }
            }

            for (page, candidates) in evidence {
                for folio in candidates { observations[folio, default: []].insert(page) }
                guard candidates.count == 1, let folio = candidates.first else {
                    finishRun()
                    first = nil
                    last = nil
                    continue
                }
                let offset = page - folio.number
                if first?.folio.style != folio.style || first?.offset != offset {
                    finishRun()
                    first = (folio, offset)
                }
                last = folio
            }
            finishRun()
            self.runs = runs
            self.observations = observations
        }

        /// Returns a zero-based physical page index. Repeated folios and overlapping runs abstain.
        public func pageIndex(for folio: Folio) -> Int? {
            var destination: Int?
            for run in runs where run.style == folio.style && run.numbers.contains(folio.number) {
                let candidate = folio.number + run.offset
                if let destination, destination != candidate { return nil }
                destination = candidate
            }
            if let destination, let seen = observations[folio], seen != [destination] { return nil }
            return destination
        }
    }
}

extension PrintedNavigation {
    static func makeFolioMap(from pages: [Page], excluding navigation: [DraftPage], ambiguousPages: [Int]) -> FolioMap {
        let entryLines = Dictionary(uniqueKeysWithValues: navigation.map {
            ($0.pageIndex, $0.entries.flatMap(\.lines))
        })
        let evidence = pages.compactMap { page -> (Int, Set<Folio>)? in
            let candidates = marginFolios(in: page.lines, excluding: entryLines[page.index] ?? [])
            return candidates.isEmpty ? nil : (page.index, candidates)
        }
        return FolioMap(evidence: (evidence + ambiguousPages.map { ($0, Set<Folio>()) }).sorted { $0.0 < $1.0 })
    }

    private static let folioDecoration = CharacterSet(charactersIn: "[]()—–-").union(.whitespaces)

    private static func marginFolios(in lines: [Line], excluding entryLines: [Line]) -> Set<Folio> {
        guard let first = lines.first, let last = lines.last else { return [] }
        var result: Set<Folio> = []
        for (edge, isTop) in [(first.box.midY, true), (last.box.midY, false)] {
            guard isTop ? edge <= 0.18 : edge >= 0.82 else { continue }
            let margin = lines.filter { abs($0.box.midY - edge) <= max(0.004, $0.box.height * 0.55) }
            let adjacent = isTop ? lines.dropFirst(margin.count).first : lines.dropLast(margin.count).last
            for line in margin where !entryLines.contains(line) {
                let gap = adjacent.map { isTop ? $0.box.minY - line.box.maxY : line.box.minY - $0.box.maxY }
                guard gap.map({ $0 >= max(0.01, line.box.height * 0.55) }) ?? true else { continue }
                let text = line.text.trimmingCharacters(in: .whitespaces)
                let enclosed = (text.hasPrefix("(") && text.hasSuffix(")")) || (text.hasPrefix("[") && text.hasSuffix("]"))
                if line.box.width <= (enclosed ? 0.16 : 0.10), let folio = Folio(text.trimmingCharacters(in: folioDecoration)) {
                    result.insert(folio)
                } else if margin.count == 1 {
                    result.formUnion(runningFolios(in: text))
                }
            }
        }
        return result
    }

    private static func runningFolios(in text: String) -> Set<Folio> {
        func candidate(_ token: Substring, companion: Substring, spaced: Bool) -> Folio? {
            // A terminal number on an ordinary heading or sentence is weak evidence.
            let title = companion.trimmingCharacters(in: .whitespaces)
            let wordCount = title.split(whereSeparator: \.isWhitespace).count
            guard title.count <= 90, title.unicodeScalars.contains(where: CharacterSet.letters.contains),
                  !title.contains("…"), !title.contains(".."), !title.contains(" ."),
                  title.last.map({ !"!?".contains($0) }) == true,
                  !["chapter", "part", "book", "section", "volume", "table"].contains(
                    title.trimmingCharacters(in: .punctuationCharacters).lowercased()),
                  spaced || (wordCount >= 2 && title == title.uppercased() && !title.hasSuffix(".")) else { return nil }
            return Folio(token.trimmingCharacters(in: folioDecoration))
        }
        guard let firstSpace = text.firstIndex(where: \.isWhitespace),
              let lastSpace = text.lastIndex(where: \.isWhitespace) else { return [] }
        let right = text[text.index(after: firstSpace)...]
        let left = text[..<lastSpace]
        return Set([
            candidate(text[..<firstSpace], companion: right, spaced: right.first?.isWhitespace == true),
            candidate(text[text.index(after: lastSpace)...], companion: left, spaced: left.last?.isWhitespace == true),
        ].compactMap { $0 })
    }
}
