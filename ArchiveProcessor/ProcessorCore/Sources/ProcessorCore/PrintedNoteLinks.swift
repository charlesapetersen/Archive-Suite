import CoreGraphics
import Foundation

/// Local evidence for printed note references. Rectangles are normalized in reading orientation, with a top-left origin.
public enum PrintedNoteLinks {
    public struct Label: Hashable, Sendable {
        public let value: String

        public init?(_ text: Substring) {
            let s = String(text).precomposedStringWithCompatibilityMapping
            if let n = Int(s), (1...999).contains(n), String(n) == s {
                value = s
            } else if ["*", "†", "‡", "§"].contains(s) {
                value = s
            } else {
                return nil
            }
        }

        public var number: Int? { Int(value) }
    }

    public struct Site: Equatable, Sendable {
        public let label: Label
        public let box: CGRect

        public init(label: Label, box: CGRect) {
            self.label = label
            self.box = box
        }
    }

    public struct Line: Equatable, Sendable {
        public let text: String
        public let box: CGRect

        public init(text: String, box: CGRect) {
            self.text = text
            self.box = box
        }
    }

    public struct Page: Equatable, Sendable {
        public let index: Int
        public let lines: [Line]
        public let markers: [Site]
        public let raisedLabels: [Site]
        public let toPDF: CGAffineTransform
        public var rules: [CGFloat]

        public init(index: Int, lines: [Line], markers: [Site], raisedLabels: [Site],
                    toPDF: CGAffineTransform, rules: [CGFloat] = []) {
            self.index = index
            self.lines = lines
            self.markers = markers
            self.raisedLabels = raisedLabels
            self.toPDF = toPDF
            self.rules = rules
        }

        public var isSingleColumn: Bool {
            // Two independently numbered columns cannot safely share a reading order.
            var splitRows = 0
            for (i, line) in lines.enumerated() where line.box.width >= 0.18 {
                for next in lines.dropFirst(i + 1) {
                    if next.box.minY > line.box.midY { break }
                    let gap = max(line.box.minX - next.box.maxX, next.box.minX - line.box.maxX)
                    if next.box.width >= 0.18, gap >= 0.035 {
                        splitRows += 1
                        if splitRows == 3 { return false }
                        break
                    }
                }
            }
            return true
        }
    }

    public struct Link: Equatable, Sendable {
        public let source: Int
        public let marker: CGRect
        public let target: Int
        public let note: CGRect

        public init(source: Int, marker: CGRect, target: Int, note: CGRect) {
            self.source = source
            self.marker = marker
            self.target = target
            self.note = note
        }
    }

    public static func eligible(pageKind: PageKindName?) -> Bool {
        // W49.note-link-processing-cost: skip handwritten pages (no printed footnote/endnote links).
        pageKind != .handwritten
    }

    public static func find(in pages: [Page], unread: Set<Int> = []) -> [Link] {
        let ordered = pages.sorted { $0.index < $1.index }
        let notes = unread.isEmpty ? endnotes(in: ordered) : competingNotes(in: ordered, unread: unread)
        let body = ordered.prefix { $0.index < (notes?.startsAtPage ?? Int.max) }
        let local = body.flatMap { page in
            footnotes(in: page).compactMap { marker, note -> Link? in
                guard notes?.unknownBackmatter != true,
                      notes?.labelsByBodyPage[page.index]?.contains(marker.label) != true else { return nil }
                return link(marker, page, note, page)
            }
        }
        return local + (notes?.links ?? [])
    }

    /// The complete read's opener rule, applied to the pages that were read. Chapter scopes cannot be trusted
    /// across a gap, so every visible backmatter number competes with every body page, and an unread page
    /// inside the backmatter could hold any number.
    private static func competingNotes(in pages: [Page], unread: Set<Int>) -> Endnotes? {
        let all = Set(pages.map(\.index)).union(unread).sorted()
        let first = max(1, all.count / 2)
        guard all.count > first else { return nil }
        let openers = pages.filter { page in
            page.index >= all[first] && page.lines.indices.filter {
                let line = page.lines[$0]
                return (0.08...0.55).contains(line.box.minY) &&
                    ["notes", "endnotes"].contains(titleKey(line.text)) && isolated($0, in: page.lines)
            }.count == 1
        }
        // Two visible openers make the complete read abstain too. With none visible, an unread page in the
        // second half could still be the opener; that case keeps lower-page links (W49.proc-fix-s074).
        guard openers.count == 1, let start = openers.first?.index else { return nil }
        var result = Endnotes(startsAtPage: start)
        result.unknownBackmatter = unread.contains { $0 >= start }
        let labels = Set(pages.filter { $0.index >= start }.flatMap { page in
            page.lines.compactMap { anchor($0, in: page, allowRaised: false)?.label }
        })
        for page in pages where page.index < start { result.labelsByBodyPage[page.index] = labels }
        return result
    }

    /// Splits a 2-column or 2-up facing-page scan along its vertical gutter so each column can be
    /// linked independently (W49.proc-footnote-links-recovery). Returns `[page]` when single-column,
    /// or `[]` when a multi-column page has no clean 2-column gutter.
    public static func splitColumns(in page: Page) -> [Page] {
        if page.isSingleColumn { return [page] }
        let body = page.lines.filter { $0.box.width >= 0.10 }
        guard body.count >= 6 else { return [] }
        var bestX: CGFloat?
        var bestCrossing = Int.max
        var bestDist = CGFloat.greatestFiniteMagnitude
        for step in 36...64 {
            let x = CGFloat(step) / 100.0
            var left = 0, right = 0, crossing = 0
            for line in body {
                if line.box.maxX <= x + 0.012 { left += 1 }
                else if line.box.minX >= x - 0.012 { right += 1 }
                else { crossing += 1 }
            }
            guard left >= 3, right >= 3, crossing * 5 <= body.count else { continue }
            let dist = abs(x - 0.5)
            if crossing < bestCrossing || (crossing == bestCrossing && dist < bestDist) {
                bestCrossing = crossing
                bestDist = dist
                bestX = x
            }
        }
        guard let splitX = bestX else { return [] }
        func half(_ isLeft: Bool) -> Page {
            let keep: (CGRect) -> Bool = { box in
                // Drop full-width spanning lines (e.g. centered page headers) from column-local matching.
                if box.minX < splitX - 0.02 && box.maxX > splitX + 0.02 && box.width > 0.55 { return false }
                return isLeft ? box.midX < splitX : box.midX >= splitX
            }
            return Page(
                index: page.index,
                lines: page.lines.filter { keep($0.box) },
                markers: page.markers.filter { keep($0.box) },
                raisedLabels: page.raisedLabels.filter { keep($0.box) },
                toPDF: page.toPDF,
                rules: page.rules
            )
        }
        let halves = [half(true), half(false)].filter(\.isSingleColumn)
        return halves.count == 2 ? halves : []
    }

    private static func footnotes(in page: Page) -> [(Site, Site)] {
        guard !page.markers.isEmpty else { return [] }
        return splitColumns(in: page).flatMap { footnotesInColumn(in: $0) }
    }

    private static func footnotesInColumn(in page: Page) -> [(Site, Site)] {
        guard page.isSingleColumn, !page.markers.isEmpty, let i = footnoteStart(in: page) else { return [] }
        let body = page.markers.filter { $0.box.maxY < page.lines[i].box.minY }
        let notes = localAnchors(in: page, from: i, matchingBody: Set(body.map(\.label)))
        guard orderedUnique(notes), !body.isEmpty else { return [] }
        let anchors = Dictionary(uniqueKeysWithValues: notes.map { ($0.label, $0) })
        let matched = body.compactMap { marker -> (Site, Site)? in
            anchors[marker.label].map { (marker, $0) }
        }
        // Accept a partial page only when at least half the recovered candidates have a unique note.
        return matched.count * 2 >= body.count && orderedUnique(matched.map(\.0)) ? matched : []
    }

    private static func localAnchors(in page: Page, from index: Int, matchingBody: Set<Label>? = nil) -> [Site] {
        let strict = page.lines[index...].filter { $0.box.minY < 0.96 }.compactMap {
            anchor($0, in: page, allowRaised: true, allowBare: false)
        }
        if !strict.isEmpty && orderedUnique(strict) {
            if let matchingBody, !strict.contains(where: { matchingBody.contains($0.label) }) {
                // Fall through to bare-anchor check only if strict/raised anchors didn't match any body marker.
            } else {
                return strict
            }
        }
        // Fallback for bare footnote anchors ("4 Text") while preventing wrapped numeric lines ("2 vols.")
        // from poisoning orderedUnique: keep only bare anchors whose label appears in the body markers above.
        let bare = page.lines[index...].filter { $0.box.minY < 0.96 }.compactMap {
            anchor($0, in: page, allowRaised: true, allowBare: true)
        }
        if let matchingBody {
            let filtered = bare.filter { matchingBody.contains($0.label) }
            if !filtered.isEmpty && orderedUnique(filtered) { return filtered }
        }
        return !strict.isEmpty ? strict : bare
    }

    private static func footnoteStart(in page: Page) -> Int? {
        guard let height = medianHeight(page.lines.filter { $0.box.midY > 0.1 && $0.box.midY < 0.55 })
                ?? medianHeight(page.lines.filter { $0.box.midY > 0.05 && $0.box.midY < 0.75 }) else { return nil }
        let ruled = page.rules.compactMap { y -> Int? in
            guard let i = page.lines.firstIndex(where: { $0.box.midY > y }), i > 0,
                  abs(page.lines[i].box.minY - y) < height * 2.0 else { return nil }
            let aboveLabels = Set(page.markers.filter { $0.box.maxY < y }.map(\.label))
            guard !aboveLabels.isEmpty else { return nil }
            let labels = localAnchors(in: page, from: i, matchingBody: aboveLabels)
            return !labels.isEmpty && orderedUnique(labels) &&
                labels.contains(where: { aboveLabels.contains($0.label) }) ? i : nil
        }
        if !ruled.isEmpty { return Set(ruled).count == 1 ? ruled.first : nil }
        return page.lines.indices.dropFirst().first { i in
            let line = page.lines[i]
            let gap = line.box.minY - page.lines[i - 1].box.maxY
            guard line.box.minY >= 0.30, line.box.minY < 0.95 else { return false }
            let bodyHeight = medianHeight(Array(page.lines[..<i])) ?? height
            let hasDirectAnchor = anchor(line, in: page, allowRaised: true, allowBare: true) != nil
            let hasContinuedAnchor = !hasDirectAnchor && gap >= bodyHeight * 0.45 && line.box.height <= bodyHeight * 0.92 &&
                page.lines[i..<min(page.lines.count, i + 6)].contains {
                    anchor($0, in: page, allowRaised: true, allowBare: true) != nil
                }
            guard hasDirectAnchor || hasContinuedAnchor else { return false }
            // A gap alone also precedes an ordinary numbered list.
            let separated = (gap >= bodyHeight * 0.3 && raisedLabel(for: line, in: page) != nil) ||
                (gap >= bodyHeight * 0.45 && line.box.height <= bodyHeight * 0.92)
            guard separated else { return false }
            let aboveLabels = Set(page.markers.filter { $0.box.maxY < line.box.minY }.map(\.label))
            let notes = localAnchors(in: page, from: i, matchingBody: aboveLabels)
            return !aboveLabels.isEmpty && !notes.isEmpty && orderedUnique(notes) &&
                notes.contains(where: { aboveLabels.contains($0.label) })
        }
    }

    private struct Chapter {
        let number: Int
        let title: String
        let start: Int
    }

    private struct NoteBlock {
        let chapter: Int
        var sites: [(Page, Site)] = []
    }

    private struct Endnotes {
        let startsAtPage: Int
        var links: [Link] = []
        var labelsByBodyPage: [Int: Set<Label>] = [:]
        var unknownBackmatter = false
    }

    private static func endnotes(in pages: [Page]) -> Endnotes? {
        if let ranged = pageRangeEndnotes(in: pages) { return ranged }
        let openers = pages.indices.dropFirst(max(1, pages.count / 2)).compactMap { i -> (Int, Int)? in
            let lines = pages[i].lines
            let hits = lines.indices.filter {
                let line = lines[$0]
                return (0.08...0.60).contains(line.box.minY) &&
                    ["notes", "endnotes"].contains(titleKey(line.text)) && isolated($0, in: lines)
            }
            return hits.count == 1 ? hits.first.map { (i, $0) } : nil
        }
        guard openers.count == 1, let (start, firstLine) = openers.first else { return nil }
        let body = pages[..<start]
        let chapters = body.enumerated().compactMap { offset, page -> Chapter? in
            let lines = page.lines
            for i in lines.indices {
                let line = lines[i]
                guard (0.08...0.48).contains(line.box.minY), isolated(i, in: lines),
                      let (number, title) = chapterHeading(line.text) else { continue }
                let next: String
                if lines.indices.contains(i + 1), isolated(i + 1, in: lines),
                   let height = medianHeight(lines), lines[i + 1].box.height > height * 1.15 {
                    next = titleKey(lines[i + 1].text)
                } else {
                    next = ""
                }
                return Chapter(number: number, title: title.isEmpty ? next : title, start: offset)
            }
            return nil
        }
        var result = Endnotes(startsAtPage: pages[start].index)
        // W49.proc-endnote-links-recovery: support article-wide / single-sequence endnotes when no
        // chapter headings exist in the body and the Notes section is a single strictly ordered 1..N sequence.
        if chapters.isEmpty {
            let singleNotes = flatNoteSites(in: pages, start: start, firstLine: firstLine)
            let possible = Set(singleNotes.map(\.1.label))
            for page in body { result.labelsByBodyPage[page.index] = possible }
            guard singleNotes.count >= 2,
                  singleNotes.first?.1.label.number == 1,
                  orderedUnique(singleNotes.map(\.1)),
                  singleNotes.last?.1.label.number != nil else {
                return result
            }
            let openerY = pages[start].lines[firstLine].box.minY
            var markers: [(Page, Site)] = body.flatMap { page -> [(Page, Site)] in
                let cutoff = footnoteStart(in: page).map { page.lines[$0].box.minY } ?? 1
                return page.markers.filter { $0.label.number != nil && $0.box.maxY < cutoff }.map { (page, $0) }
            }
            markers += pages[start].markers
                .filter { $0.label.number != nil && $0.box.maxY < openerY }
                .map { (pages[start], $0) }
            let targets = Dictionary(uniqueKeysWithValues: singleNotes.map { ($0.1.label, $0) })
            let inRange = markers.filter { targets[$0.1.label] != nil }
            // Drop any label duplicated in the body (ambiguous which occurrence is real vs OCR misread),
            // then extract the longest strictly increasing subsequence so a single garbled digit
            // (e.g. 34->24) does not abort the entire article's endnotes.
            var counts: [Label: Int] = [:]
            for (_, site) in inRange { counts[site.label, default: 0] += 1 }
            let uniqueInRange = inRange.filter { counts[$0.1.label] == 1 }
            let matched = longestIncreasingSites(uniqueInRange)
            if matched.count >= 2, matched.count * 2 >= inRange.count {
                result.links += matched.compactMap { page, marker -> Link? in
                    targets[marker.label].map { link(marker, page, $0.1, $0.0) }
                }
            }
            return result
        }

        let blocks = noteBlocks(in: pages, start: start, firstLine: firstLine, chapters: chapters)
        guard chapters.map(\.number) == blocks.map(\.chapter),
              zip(chapters, chapters.dropFirst()).allSatisfy({ $0.number + 1 == $1.number }) else {
            // We saw backmatter but could not establish its chapter scopes. Its numbered notes
            // still compete with the same numbers in a purported lower-page footnote block.
            let labels = Set(pages[start...].flatMap { page in
                page.lines.compactMap { anchor($0, in: page, allowRaised: false)?.label }
            })
            for page in body { result.labelsByBodyPage[page.index] = labels }
            return result
        }
        for (i, chapter) in chapters.enumerated() {
            let end = i + 1 == chapters.count ? start : chapters[i + 1].start
            let chapterPages = pages[chapter.start..<end]
            let notes = blocks[i].sites
            let possible = Set(notes.map(\.1.label))
            for page in chapterPages { result.labelsByBodyPage[page.index] = possible }
            guard notes.count >= 2,
                  notes.first?.1.label.number == 1, orderedUnique(notes.map(\.1)),
                  let maximum = notes.last?.1.label.number else { continue }
            let markers = chapterPages.flatMap { page -> [(Page, Site)] in
                let cols = splitColumns(in: page)
                return cols.flatMap { col -> [(Page, Site)] in
                    let cutoff = footnoteStart(in: col).map { col.lines[$0].box.minY } ?? 1
                    return col.markers.filter { $0.label.number != nil && $0.box.maxY < cutoff }.map { (page, $0) }
                }
            }
            guard orderedUnique(markers.map(\.1)), (markers.last?.1.label.number ?? Int.max) <= maximum else { continue }
            let targets = Dictionary(uniqueKeysWithValues: notes.map { ($0.1.label, $0) })
            let matched = markers.filter { targets[$0.1.label] != nil }
            // Drop the contradictory 50% chapter-match gate (W49.proc-endnote-links-recovery):
            // require >= 2 matched markers and >= 85% of recovered markers aligning to backmatter notes.
            if matched.count >= 2, matched.count * 20 >= markers.count * 17 {
                let local = chapterPages.reduce(into: [Int: Set<Label>]()) { byPage, page in
                    if let index = footnoteStart(in: page) {
                        byPage[page.index] = Set(localAnchors(in: page, from: index).map(\.label))
                    }
                }
                result.links += matched.compactMap { page, marker -> Link? in
                    // The same label could refer to the lower-page note or to the one in backmatter.
                    guard local[page.index]?.contains(marker.label) != true else { return nil }
                    return targets[marker.label].map { link(marker, page, $0.1, $0.0) }
                }
            }
        }
        return result
    }

    /// W49.proc-endnote-links-recovery: align backmatter endnotes organized by running page-range
    /// headers (e.g. "Notes to pp. 8–11") on 1-up or 2-up facing-page monographs using printed folios.
    private static func pageRangeEndnotes(in pages: [Page]) -> Endnotes? {
        guard pages.count >= 6 else { return nil }
        let twoUpCount = pages.filter { splitColumns(in: $0).count == 2 }.count
        let isTwoUp = twoUpCount * 2 >= max(4, pages.count)
        let logical: [(slot: Int, page: Page)] = pages.flatMap { page -> [(Int, Page)] in
            guard isTwoUp else { return [(page.index, page)] }
            let cols = splitColumns(in: page)
            if cols.count == 2 {
                return [(page.index * 2, cols[0]), (page.index * 2 + 1, cols[1])]
            }
            let left = Page(
                index: page.index,
                lines: page.lines.filter { $0.box.midX < 0.5 },
                markers: page.markers.filter { $0.box.midX < 0.5 },
                raisedLabels: page.raisedLabels.filter { $0.box.midX < 0.5 },
                toPDF: page.toPDF,
                rules: page.rules
            )
            let right = Page(
                index: page.index,
                lines: page.lines.filter { $0.box.midX >= 0.5 },
                markers: page.markers.filter { $0.box.midX >= 0.5 },
                raisedLabels: page.raisedLabels.filter { $0.box.midX >= 0.5 },
                toPDF: page.toPDF,
                rules: page.rules
            )
            return [(page.index * 2, left), (page.index * 2 + 1, right)]
        }

        let halfIdx = max(2, logical.count / 2)
        var rangedPages: [(logicalIdx: Int, range: ClosedRange<Int>)] = []
        for idx in halfIdx..<logical.count {
            let p = logical[idx].page
            let topLines = p.lines.filter { $0.box.minY < 0.14 }
            if let rng = topLines.compactMap({ notesPageRange($0.text) }).first {
                rangedPages.append((idx, rng))
            }
        }
        guard rangedPages.count >= 3, let firstRanged = rangedPages.first else { return nil }
        // Include an immediately preceding Notes opener logical page if present.
        var backStart = firstRanged.logicalIdx
        if backStart > 0 {
            let prev = logical[backStart - 1].page
            if prev.lines.contains(where: { ["notes", "endnotes"].contains(titleKey($0.text)) }) {
                backStart -= 1
            }
        }
        let bodyLogical = logical[..<backStart]
        let diffs = bodyLogical.compactMap { lp -> Int? in
            pageFolio(in: lp.page).map { $0 - lp.slot }
        }.sorted()
        guard diffs.count >= 5 else { return nil }
        let offset = diffs[diffs.count / 2]
        let agreeing = diffs.filter { abs($0 - offset) <= 1 }.count
        guard agreeing * 5 >= diffs.count * 3 else { return nil }

        // Extract backmatter anchors per logical page (supporting bare "18 Text" at the column left margin).
        let rangeByIdx = Dictionary(uniqueKeysWithValues: rangedPages.map { ($0.logicalIdx, $0.range) })
        var backAnchors: [(logicalIdx: Int, range: ClosedRange<Int>, page: Page, site: Site, ordinal: Int)] = []
        var ordinal = 0
        for idx in backStart..<logical.count {
            let p = logical[idx].page
            if idx > backStart, p.lines.contains(where: {
                $0.box.minY < 0.35 && ["bibliography", "references", "works cited", "index"].contains(titleKey($0.text))
            }) {
                break
            }
            let rng: ClosedRange<Int>
            if let explicit = rangeByIdx[idx] {
                rng = explicit
            } else if idx == backStart, let firstRng = rangeByIdx[firstRanged.logicalIdx] {
                rng = 1...firstRng.upperBound
            } else {
                continue
            }
            for site in backmatterAnchors(in: p, from: 0) {
                backAnchors.append((idx, rng, p, site, ordinal))
                ordinal += 1
            }
        }
        guard !backAnchors.isEmpty else { return nil }

        var result = Endnotes(startsAtPage: logical[backStart].page.index)
        for lp in bodyLogical {
            let folio = lp.slot + offset
            guard folio >= 1 else { continue }
            let covering = backAnchors.filter { $0.range.contains(folio) }
            guard !covering.isEmpty else { continue }
            result.labelsByBodyPage[lp.page.index, default: []].formUnion(covering.map(\.site.label))
            let cutoff = footnoteStart(in: lp.page).map { lp.page.lines[$0].box.minY } ?? 1
            let bodyMarkers = lp.page.markers.filter { $0.label.number != nil && $0.box.maxY < cutoff }
            guard !bodyMarkers.isEmpty else { continue }
            var matched: [(marker: Site, page: Page, site: Site, ordinal: Int)] = []
            for m in bodyMarkers {
                let hits = covering.filter { $0.site.label == m.label }
                if hits.count == 1, let hit = hits.first {
                    matched.append((m, hit.page, hit.site, hit.ordinal))
                }
            }
            guard !matched.isEmpty else { continue }
            // Require strictly increasing backmatter ordinal across markers on the same body half-page.
            let monotonic = zip(matched, matched.dropFirst()).allSatisfy { $0.ordinal < $1.ordinal }
            guard monotonic else { continue }
            for item in matched {
                result.links.append(link(item.marker, lp.page, item.site, item.page))
            }
        }
        return result
    }

    private static func notesPageRange(_ text: String) -> ClosedRange<Int>? {
        let s = text.lowercased().trimmingCharacters(in: .whitespaces)
        let match = s.wholeMatch(of: #/notes\s+to\s*p{1,2}\.?\s*([1-9][0-9]{0,3})(?:\s*[-–—]\s*([0-9]{1,4}))?/#)
            ?? s.wholeMatch(of: #/notes\s+to\s+pages?\s+([1-9][0-9]{0,3})(?:\s*[-–—]\s*([0-9]{1,4}))?/#)
        guard let match, let lo = Int(match.1) else { return nil }
        guard let hiSub = match.2 else { return lo...lo }
        guard var hi = Int(hiSub) else { return nil }
        if hi < lo {
            let loStr = String(lo)
            let hiStr = String(hiSub)
            if hiStr.count < loStr.count,
               let expanded = Int(loStr.prefix(loStr.count - hiStr.count) + hiStr) {
                hi = expanded
            }
        }
        guard hi >= lo, hi - lo <= 80 else { return nil }
        return lo...hi
    }

    private static func pageFolio(in page: Page) -> Int? {
        let candidates = page.lines.compactMap { line -> Int? in
            guard (line.box.minY < 0.12 || line.box.maxY > 0.90), line.box.width < 0.12 else { return nil }
            let trimmed = line.text.trimmingCharacters(in: .whitespaces)
            guard let n = Int(trimmed), (1...9999).contains(n), String(n) == trimmed else { return nil }
            return n
        }
        return candidates.count == 1 ? candidates.first : nil
    }

    private static func backmatterAnchors(in page: Page, from startLine: Int) -> [Site] {
        let slice = page.lines[startLine...].filter { (0.08...0.96).contains($0.box.midY) }
        guard !slice.isEmpty else { return [] }
        let strict = slice.compactMap { anchor($0, in: page, allowRaised: true, allowBare: false) }
        if strict.count >= 2 { return strict }
        // Column left-margin bare anchor extraction ("18 SE, P, p. 45.")
        let xs = slice.map(\.box.minX).sorted()
        let leftMargin = xs[xs.count / 10]
        let bare = slice.compactMap { line -> Site? in
            guard line.box.minX <= leftMargin + 0.045 else { return nil }
            return anchor(line, in: page, allowRaised: true, allowBare: true)
        }
        return bare.count > strict.count ? bare : strict
    }

    private static func flatNoteSites(in pages: [Page], start: Int, firstLine: Int) -> [(Page, Site)] {
        var sites: [(Page, Site)] = []
        for i in start..<pages.count {
            let page = pages[i]
            let cols = splitColumns(in: page)
            guard !cols.isEmpty else { return [] }
            for (cIdx, col) in cols.enumerated() {
                let drop = (i == start && cIdx == 0) ? firstLine + 1 : 0
                let bodyLines = col.lines.indices.dropFirst(min(drop, col.lines.count))
                var stopped = false
                for j in bodyLines {
                    let line = col.lines[j]
                    guard (0.08...0.96).contains(line.box.midY) else { continue }
                    let key = titleKey(line.text)
                    if ["bibliography", "references", "works cited", "index", "copyright and use"].contains(key),
                       isolated(j, in: col.lines) {
                        stopped = true
                        break
                    }
                    if let site = anchor(line, in: col, allowRaised: true, allowBare: false) {
                        sites.append((page, site))
                    }
                }
                if stopped { return sites }
            }
        }
        return sites
    }

    private static func noteBlocks(in pages: [Page], start: Int, firstLine: Int, chapters: [Chapter]) -> [NoteBlock] {
        var blocks: [NoteBlock] = []
        for i in start..<pages.count {
            let page = pages[i]
            let cols = splitColumns(in: page)
            guard !cols.isEmpty else { return [] }
            for (cIdx, col) in cols.enumerated() {
                let drop = (i == start && cIdx == 0) ? firstLine + 1 : 0
                let xs = col.lines.map(\.box.minX).sorted()
                let leftMargin = xs.isEmpty ? 0.0 : xs[xs.count / 10]
                for j in col.lines.indices.dropFirst(min(drop, col.lines.count)) {
                    let line = col.lines[j]
                    guard (0.08...0.96).contains(line.box.midY) else { continue }
                    if ["bibliography", "references", "works cited", "index"].contains(titleKey(line.text)),
                       isolated(j, in: col.lines) { return blocks }
                    if isolated(j, in: col.lines),
                       let chapter = notesHeading(line.text, chapters: chapters) {
                        blocks.append(NoteBlock(chapter: chapter))
                    } else if !blocks.isEmpty,
                              let site = anchor(line, in: col, allowRaised: true,
                                                allowBare: line.box.minX <= leftMargin + 0.045) {
                        blocks[blocks.count - 1].sites.append((page, site))
                    }
                }
            }
        }
        return blocks
    }

    private static func isolated(_ i: Int, in lines: [Line]) -> Bool {
        let box = lines[i].box
        let before = i == 0 ? box.minY : box.minY - lines[i - 1].box.maxY
        let after = i + 1 == lines.count ? 1 - box.maxY : lines[i + 1].box.minY - box.maxY
        return before >= box.height * 0.65 && after >= box.height * 0.45
    }

    private static func notesHeading(_ text: String, chapters: [Chapter]) -> Int? {
        let lower = text.lowercased().trimmingCharacters(in: .whitespaces)
        if let (number, title) = chapterHeading(lower.hasPrefix("notes to ") ? String(lower.dropFirst(9)) : lower),
           let body = chapters.first(where: { $0.number == number }) {
            guard title.isEmpty || body.title.isEmpty || title == body.title else { return nil }
            return number
        }
        // A bare numbered line could be the note itself. Only treat it as a heading if the
        // printed body chapter independently supplies that exact number and title.
        guard let match = lower.wholeMatch(of: #/([1-9][0-9]?)\.\s+(.+)/#), let number = Int(match.1) else { return nil }
        let title = titleKey(String(match.2))
        return title.split(separator: " ").count >= 2 && chapters.contains { $0.number == number && $0.title == title }
            ? number : nil
    }

    private static func chapterHeading(_ text: String) -> (Int, String)? {
        let key = titleKey(text)
        guard let match = key.wholeMatch(of: #/chapter\s+([a-z]+|[1-9][0-9]?)(?:\s+(.+))?/#),
              let number = chapterNumber(String(match.1)) else { return nil }
        return (number, match.2.map(String.init) ?? "")
    }

    private static func chapterNumber(_ s: String) -> Int? {
        if let n = Int(s), n > 0 { return n }
        let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                     "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
                     "eighteen", "nineteen", "twenty"]
        let romans = ["i", "ii", "iii", "iv", "v", "vi", "vii", "viii", "ix", "x", "xi", "xii",
                      "xiii", "xiv", "xv", "xvi", "xvii", "xviii", "xix", "xx"]
        return (words.firstIndex(of: s) ?? romans.firstIndex(of: s)).map { $0 + 1 }
    }

    private static func titleKey(_ text: String) -> String {
        let key = text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        return key.replacingOccurrences(of: "c h a p t e r ", with: "chapter ")
    }

    private static func medianHeight(_ lines: [Line]) -> CGFloat? {
        let heights = lines.filter { $0.text.count > 14 }.map(\.box.height).sorted()
        return heights.isEmpty ? nil : heights[heights.count / 2]
    }

    private static func raisedLabel(for line: Line, in page: Page) -> Site? {
        let set = page.raisedLabels.filter { candidate in
            abs(candidate.box.minY - line.box.minY) < line.box.height * 0.5 &&
                abs(candidate.box.minX - line.box.minX) < 0.035
        }
        return set.count == 1 ? set.first : nil
    }

    private static func anchor(_ line: Line, in page: Page, allowRaised: Bool, allowBare: Bool = false) -> Site? {
        let text = line.text.trimmingCharacters(in: .whitespaces)
        if let match = text.prefixMatch(of: #/([1-9][0-9]{0,2})[.)]\s+\S|([*†‡§])\s*\S/#),
           let label = Label(match.1 ?? match.2 ?? "") {
            if allowRaised, let raised = raisedLabel(for: line, in: page), raised.label != label { return nil }
            return Site(label: label, box: line.box)
        }
        if allowBare {
            if let match = text.prefixMatch(of: #/([1-9][0-9]{0,2})\s+[\p{L}"'“‘(\[]/#),
               let label = Label(match.1) {
                if allowRaised, let raised = raisedLabel(for: line, in: page), raised.label != label { return nil }
                return Site(label: label, box: line.box)
            }
        }
        guard allowRaised, let raised = raisedLabel(for: line, in: page) else { return nil }
        return Site(label: raised.label, box: line.box.union(raised.box))
    }

    private static func orderedUnique(_ sites: [Site]) -> Bool {
        guard Set(sites.map(\.label)).count == sites.count else { return false }
        let numbers = sites.compactMap(\.label.number)
        return zip(numbers, numbers.dropFirst()).allSatisfy { $0 < $1 }
    }

    private static func longestIncreasingSites(_ items: [(Page, Site)]) -> [(Page, Site)] {
        let nums = items.compactMap { item -> (Page, Site, Int)? in
            item.1.label.number.map { (item.0, item.1, $0) }
        }
        guard !nums.isEmpty else { return [] }
        var dp = Array(repeating: 1, count: nums.count)
        var prev = Array(repeating: -1, count: nums.count)
        var bestIdx = 0
        for i in 0..<nums.count {
            for j in 0..<i where nums[j].2 < nums[i].2 {
                if dp[j] + 1 > dp[i] {
                    dp[i] = dp[j] + 1
                    prev[i] = j
                }
            }
            if dp[i] > dp[bestIdx] { bestIdx = i }
        }
        var out: [(Page, Site)] = []
        var cur = bestIdx
        while cur >= 0 {
            out.append((nums[cur].0, nums[cur].1))
            cur = prev[cur]
        }
        return out.reversed()
    }

    private static func link(_ marker: Site, _ source: Page, _ note: Site, _ target: Page) -> Link {
        Link(source: source.index, marker: marker.box.applying(source.toPDF),
             target: target.index, note: note.box.applying(target.toPDF))
    }
}
