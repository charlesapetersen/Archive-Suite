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
        let notes = bookNotes(in: ordered, unread: unread)
        return links(in: ordered, notes: notes)
    }

    private static func links(in ordered: [Page], notes: Endnotes?) -> [Link] {
        let local = footnoteBody(ordered, notes).flatMap { page in
            footnotes(in: page).compactMap { marker, note -> Link? in
                guard notes?.labelsByBodyPage[page.index]?.contains(marker.label) != true else { return nil }
                return link(marker, page, note, page)
            }
        }
        return local + (notes?.links ?? [])
    }

    /// W52.proc-note-link-def-and-router: the note numbers each page's parsed note definitions leave unlinked,
    /// for a marker pass (the optional local model) that should only look where a definition is waiting.
    /// A footnote page offers the note starts it parsed; an endnote section offers each of its unlinked numbers
    /// to the body pages between the links on either side of that number. A page with no parsed definition
    /// offers nothing, so a book without notes is never sent to the marker pass. A page whose footnote block has
    /// note starts but no readable label is offered with an empty set.
    public static func unlinkedTargets(in pages: [Page], unread: Set<Int> = []) -> [Int: Set<Label>] {
        let ordered = pages.sorted { $0.index < $1.index }
        let notes = bookNotes(in: ordered, unread: unread)
        let links = links(in: ordered, notes: notes)
        let byIndex = Dictionary(ordered.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
        var linked: [Int: Set<Label>] = [:]
        for link in links {
            guard let page = byIndex[link.source],
                  let marker = page.markers.first(where: { $0.box.applying(page.toPDF) == link.marker }) else { continue }
            linked[link.source, default: []].insert(marker.label)
        }
        var targets: [Int: Set<Label>] = [:]
        for page in footnoteBody(ordered, notes) {
            for col in splitColumns(in: page) where col.isSingleColumn {
                let parsed: Set<Label>
                if !col.markers.isEmpty, let i = footnoteStart(in: col) {
                    let above = Set(col.markers.filter { $0.box.maxY < col.lines[i].box.minY }.map(\.label))
                    parsed = Set(localAnchors(in: col, from: i, matchingBody: above).map(\.label))
                } else {
                    // OCR found no marker to anchor the footnote block: its labelled note starts still count, and
                    // a block whose labels OCR lost entirely is offered with no labels (an empty set).
                    parsed = Set(lowerNoteStarts(in: col).map(\.label))
                    if parsed.isEmpty, linked[page.index] == nil, labelLessNoteStarts(in: col) != nil {
                        targets[page.index, default: []].formUnion([])
                    }
                }
                let open = parsed
                    .subtracting(notes?.labelsByBodyPage[page.index] ?? [])
                    .subtracting(linked[page.index] ?? [])
                if !open.isEmpty { targets[page.index, default: []].formUnion(open) }
            }
        }
        if let notes, notes.backmatterOpener != nil {
            for (index, labels) in backmatterTargets(notes) {
                targets[index, default: []].formUnion(labels)
            }
            return targets
        }
        // Unscoped layouts still use the existing page-run fallback.
        let sectionPages = ordered.map(\.index).filter { notes?.labelsByBodyPage[$0]?.isEmpty == false }
        var runs: [[Int]] = []
        for index in sectionPages {
            if let last = runs.last?.last, notes?.labelsByBodyPage[last] == notes?.labelsByBodyPage[index] {
                runs[runs.count - 1].append(index)
            } else {
                runs.append([index])
            }
        }
        for run in runs {
            guard let offered = notes?.labelsByBodyPage[run[0]] else { continue }
            let found = run.flatMap { index in (linked[index] ?? []).compactMap { n in n.number.map { (index, $0) } } }
            for label in offered.subtracting(run.reduce(into: Set<Label>()) { $0.formUnion(linked[$1] ?? []) }) {
                guard let n = label.number else { continue }
                let low = found.filter { $0.1 < n }.map(\.0).max() ?? run[0]
                let high = found.filter { $0.1 > n }.map(\.0).min() ?? run[run.count - 1]
                for index in run where low...max(low, high) ~= index { targets[index, default: []].insert(label) }
            }
        }
        return targets
    }

    public struct BackmatterRouting: Sendable {
        public let startsAtPage: Int?
        public let mappedDefinitions: Int
        public let unlinkedTargets: [Int: Set<Label>]
    }

    /// Route numbered endnotes from a back-of-book Notes section. Chapter restarts each have their own scope,
    /// so a link to note 2 in one chapter cannot satisfy note 2 in another.
    public static func backmatterRouting(in pages: [Page], unread: Set<Int> = []) -> BackmatterRouting {
        let notes = bookNotes(in: pages.sorted { $0.index < $1.index }, unread: unread)
        let scopes = notes?.backmatterScopes ?? []
        return BackmatterRouting(startsAtPage: notes?.backmatterOpener,
                                 mappedDefinitions: scopes.reduce(0) { $0 + $1.definitions.count },
                                 unlinkedTargets: notes.map(backmatterTargets) ?? [:])
    }

    private static func backmatterTargets(_ notes: Endnotes) -> [Int: Set<Label>] {
        var targets = scopedTargets(notes.backmatterScopes)
        for (index, labels) in notes.unresolvedBackmatterTargets {
            targets[index, default: []].formUnion(labels)
        }
        return targets
    }

    private static func scopedTargets(_ scopes: [BackmatterScope]) -> [Int: Set<Label>] {
        var targets: [Int: Set<Label>] = [:]
        for scope in scopes {
            guard let first = scope.bodyPages.first, let last = scope.bodyPages.last else { continue }
            let linkedLabels = Set(scope.linked.map(\.label))
            for label in scope.definitions.subtracting(linkedLabels) {
                guard let n = label.number else { continue }
                let low = scope.linked.filter { ($0.label.number ?? n) < n }.map(\.source).max() ?? first
                let high = scope.linked.filter { ($0.label.number ?? n) > n }.map(\.source).min() ?? last
                for index in scope.bodyPages where low...max(low, high) ~= index {
                    targets[index, default: []].insert(label)
                }
            }
        }
        return targets
    }

    /// Labelled note starts in footnote-sized type in the lower part of a column, in increasing order.
    private static func lowerNoteStarts(in col: Page) -> [Site] {
        guard let height = medianHeight(col.lines.filter { $0.box.midY > 0.1 && $0.box.midY < 0.55 }) else { return [] }
        let starts = col.lines.filter { $0.box.minY >= 0.55 && $0.box.midY <= 0.96 && $0.box.height <= height * 0.92 }
            .compactMap { anchor($0, in: col, allowRaised: true, allowBare: false) }
        return orderedUnique(starts) ? starts : []
    }

    private static func bookNotes(in ordered: [Page], unread: Set<Int>) -> Endnotes? {
        guard !unread.isEmpty else { return endnotes(in: ordered) }
        // W49.proc-endnote-neon-fixes (G1): an unread frontmatter/cover page before the first
        // body/content page must not nuke the entire book; only unread pages inside or after
        // body/backmatter trigger conservative competingNotes abstention.
        let firstReadable = ordered.first(where: { !$0.markers.isEmpty || !$0.lines.isEmpty })?.index ?? Int.max
        let relevantUnread = unread.filter { $0 >= firstReadable }
        return relevantUnread.isEmpty ? endnotes(in: ordered) : competingNotes(in: ordered, unread: relevantUnread)
    }

    /// The pages whose own footnotes may link: before any backmatter, outside per-article Notes sections.
    private static func footnoteBody(_ ordered: [Page], _ notes: Endnotes?) -> [Page] {
        guard notes?.unknownBackmatter != true else { return [] }
        return ordered.prefix { $0.index < (notes?.startsAtPage ?? Int.max) }
            .filter { notes?.notesPages.contains($0.index) != true }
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
                    isOpenerHeading(line.text) && isolated($0, in: page.lines)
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
        guard page.isSingleColumn, !page.markers.isEmpty else { return [] }
        guard let i = footnoteStart(in: page) else { return ordinalFootnotes(in: page) }
        let body = page.markers.filter { $0.box.maxY < page.lines[i].box.minY }
        let notes = localAnchors(in: page, from: i, matchingBody: Set(body.map(\.label)))
        guard orderedUnique(notes), !body.isEmpty else { return [] }
        let anchors = Dictionary(uniqueKeysWithValues: notes.map { ($0.label, $0) })
        let matched = body.compactMap { marker -> (Site, Site)? in
            anchors[marker.label].map { (marker, $0) }
        }
        // Accept a partial page only when at least half the recovered candidates have a unique note. A candidate
        // far outside the page's note numbers is OCR noise (a stray "4" or "41" read off a dirty scan), not a
        // missed note, so it does not count against the page (W52.proc-note-link-def-and-router).
        let numbers = notes.compactMap(\.label.number)
        let plausible = body.filter { marker in
            guard let n = marker.label.number else { return notes.contains { $0.label.number == nil } }
            guard let lo = numbers.min(), let hi = numbers.max() else { return true }
            return (lo - 2)...(hi + 2) ~= n
        }
        let enough = matched.count * 2 >= body.count ||
            (matched.count * 2 >= plausible.count && (matched.count >= 2 || plausible.count == 1))
        return !matched.isEmpty && enough && orderedUnique(matched.map(\.0)) ? matched : []
    }

    /// W52.proc-note-link-def-and-router: footnotes whose printed numbers OCR lost altogether (a worn superscript
    /// read as "#" or dropped). A separated block of footnote-sized lines whose first-line indents give exactly as
    /// many note starts as there are body markers above it, numbered consecutively, pairs them in reading order.
    /// Any readable label in the block leaves it to the labelled path, which already refused it.
    private static func ordinalFootnotes(in page: Page) -> [(Site, Site)] {
        guard let (top, starts) = labelLessNoteStarts(in: page) else { return [] }
        let body = sortMarkersInReadingOrder(page.markers.filter { $0.box.maxY < top })
        guard body.count >= 2, body.count == starts.count, let first = body.first?.label.number,
              body.enumerated().allSatisfy({ $0.element.label.number == first + $0.offset }) else { return [] }
        return zip(body, starts).map { ($0, Site(label: $0.label, box: $1.box)) }
    }

    /// The top of a separated block of footnote-sized type with no readable note label, and its indented
    /// note starts; nil when the page has no such block.
    private static func labelLessNoteStarts(in page: Page) -> (top: CGFloat, starts: [Line])? {
        guard let height = medianHeight(page.lines.filter { $0.box.midY > 0.1 && $0.box.midY < 0.55 }) else { return nil }
        let small = height * 0.92
        let lines = page.lines.filter { $0.box.midY < 0.94 }
        guard let start = lines.indices.dropFirst().first(where: { i in
            let line = lines[i], above = lines[i - 1]
            guard line.box.minY >= 0.5, line.box.height <= small, above.box.height > small,
                  lines[i...].allSatisfy({ $0.box.height <= small }) else { return false }
            let ruled = page.rules.contains { $0 <= line.box.minY + height * 0.5 && line.box.minY - $0 < height * 2.0 }
            // Without a rule, a block quote or a caption could look the same: ask for clearly smaller type.
            return ruled || (line.box.minY - above.box.maxY >= height * 0.45 &&
                             lines[i...].allSatisfy { $0.box.height <= height * 0.85 })
        }) else { return nil }
        let zone = Array(lines[start...])
        guard !zone.contains(where: { anchor($0, in: page, allowRaised: true, allowBare: true) != nil }),
              !page.raisedLabels.contains(where: { $0.box.minY >= lines[start].box.minY - height }) else { return nil }
        let bodyX = lines[..<start].filter { $0.text.count > 14 }.map(\.box.minX).sorted()
        guard !bodyX.isEmpty else { return nil }
        let margin = bodyX[bodyX.count / 2]
        let starts = zone.filter { $0.box.minX >= margin + 0.02 }
        return starts.isEmpty ? nil : (lines[start].box.minY, starts)
    }

    private static func localAnchors(in page: Page, from index: Int, matchingBody: Set<Label>? = nil) -> [Site] {
        let strict = page.lines[index...].filter { $0.box.minY < 0.96 }.compactMap {
            anchor($0, in: page, allowRaised: true, allowBare: false, preferring: matchingBody)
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
            anchor($0, in: page, allowRaised: true, allowBare: true, preferring: matchingBody)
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
        let ruled = page.rules.compactMap { y -> (index: Int, matches: Int)? in
            guard let i = page.lines.firstIndex(where: { $0.box.midY > y }), i > 0,
                  abs(page.lines[i].box.minY - y) < height * 2.0 else { return nil }
            let aboveLabels = Set(page.markers.filter { $0.box.maxY < y }.map(\.label))
            guard !aboveLabels.isEmpty else { return nil }
            let labels = localAnchors(in: page, from: i, matchingBody: aboveLabels)
            let matches = labels.filter { aboveLabels.contains($0.label) }.count
            return !labels.isEmpty && orderedUnique(labels) && matches > 0 ? (i, matches) : nil
        }
        if !ruled.isEmpty {
            if Set(ruled.map(\.index)).count == 1 { return ruled.first?.index }
            // W52.proc-note-link-def-and-router: a 2-up spread carries both pages' footnote rules, and the rules have
            // no horizontal extent. In one half its own rule is the one whose notes answer the most markers above,
            // or, when two answer as many, the one that sits above footnote-sized type.
            let best = ruled.map(\.matches).max() ?? 0
            let top = Set(ruled.filter { $0.matches == best }.map(\.index))
            if top.count == 1 { return top.first }
            let small = top.filter { page.lines[$0].box.height <= height * 0.92 }
            return small.count == 1 ? small.first : nil
        }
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

    private enum SectionKey: Hashable {
        case numbered(Int)
        case named(String)
        case appendix(String)
        case titled(String)
    }

    private struct Chapter {
        let key: SectionKey
        let title: String
        let startLogical: Int
        let isBareNumberOpener: Bool
    }

    private struct NoteBlock {
        let key: SectionKey?
        let title: String
        var sites: [(Page, Site)] = []
    }

    private struct BackmatterScope {
        let bodyPages: [Int]
        let definitions: Set<Label>
        let linked: [(source: Int, label: Label)]
    }

    private struct Endnotes {
        let startsAtPage: Int
        var links: [Link] = []
        var labelsByBodyPage: [Int: Set<Label>] = [:]
        var unknownBackmatter = false
        var backmatterOpener: Int?
        var backmatterScopes: [BackmatterScope] = []
        var unresolvedBackmatterTargets: [Int: Set<Label>] = [:]
        /// Pages holding a per-article Notes section; their own numbers are note starts, not footnote markers.
        var notesPages: Set<Int> = []
    }

    private struct LogicalPage {
        let slot: Int
        let page: Page
    }

    /// W49.proc-endnote-neon-fixes (P0.2): uniform logical-page splitter for 1-up and 2-up books,
    /// sorting markers per logical page in stable reading order.
    private static func splitLogicalPages(in pages: [Page]) -> (isTwoUp: Bool, logical: [LogicalPage]) {
        let twoUpCount = pages.filter { splitColumns(in: $0).count == 2 }.count
        let isTwoUp = pages.count >= 4 && twoUpCount * 2 >= max(4, pages.count)
        // Count scans in reading order. Page.index still addresses the physical PDF page,
        // which may be followed by an OCR companion that is absent from this array.
        let logical: [LogicalPage] = pages.enumerated().flatMap { scanSlot, page -> [LogicalPage] in
            guard isTwoUp else {
                return [LogicalPage(slot: scanSlot, page: withSortedMarkers(page))]
            }
            let leftSlot = scanSlot * 2
            let cols = splitColumns(in: page)
            if cols.count == 2 {
                return [
                    LogicalPage(slot: leftSlot, page: withSortedMarkers(cols[0])),
                    LogicalPage(slot: leftSlot + 1, page: withSortedMarkers(cols[1])),
                ]
            }
            let left = Page(
                index: page.index,
                lines: page.lines.filter { $0.box.midX < 0.5 },
                markers: sortMarkersInReadingOrder(page.markers.filter { $0.box.midX < 0.5 }),
                raisedLabels: page.raisedLabels.filter { $0.box.midX < 0.5 },
                toPDF: page.toPDF,
                rules: page.rules
            )
            let right = Page(
                index: page.index,
                lines: page.lines.filter { $0.box.midX >= 0.5 },
                markers: sortMarkersInReadingOrder(page.markers.filter { $0.box.midX >= 0.5 }),
                raisedLabels: page.raisedLabels.filter { $0.box.midX >= 0.5 },
                toPDF: page.toPDF,
                rules: page.rules
            )
            return [
                LogicalPage(slot: leftSlot, page: left),
                LogicalPage(slot: leftSlot + 1, page: right),
            ]
        }
        return (isTwoUp, logical)
    }

    private static func withSortedMarkers(_ page: Page) -> Page {
        guard page.markers.count >= 2 else { return page }
        return Page(
            index: page.index,
            lines: page.lines,
            markers: sortMarkersInReadingOrder(page.markers),
            raisedLabels: page.raisedLabels,
            toPDF: page.toPDF,
            rules: page.rules
        )
    }

    private static func sortMarkersInReadingOrder(_ markers: [Site]) -> [Site] {
        markers.sorted { a, b in
            if abs(a.box.midY - b.box.midY) <= 0.008 {
                return a.box.minX < b.box.minX
            }
            return a.box.midY < b.box.midY
        }
    }

    private static func endnotes(in pages: [Page]) -> Endnotes? {
        let (isTwoUp, logical) = splitLogicalPages(in: pages)
        let ranged = pageRangeEndnotes(in: pages, isTwoUp: isTwoUp, logical: logical)
        if let ranged, !ranged.links.isEmpty {
            return ranged
        }
        if let articles = articleEndnotes(in: pages), !articles.links.isEmpty { return articles }
        guard let opener = findBackmatterOpener(in: logical) else { return ranged }
        let startLogical = opener.logicalIdx
        let openerY = opener.openerY
        let startPageIndex = logical[startLogical].page.index
        let bodyLogical = Array(logical[..<startLogical])

        var chapters = detectBodyChapters(in: bodyLogical)
        if chapters.isEmpty {
            chapters = detectRunningHeaderChapters(in: bodyLogical)
        }

        var result = Endnotes(startsAtPage: startPageIndex)
        result.backmatterOpener = startPageIndex

        // Collect flat backmatter sites and chaptered blocks from logical[startLogical...].
        let backLogical = Array(logical[startLogical...])
        let preferBare = sectionPrefersBareAnchors(in: backLogical, openerY: openerY, isTwoUp: isTwoUp)
        let flatSites = flatNoteSites(in: backLogical, openerY: openerY, isTwoUp: isTwoUp, preferBare: preferBare)

        // Recognizing note starts gives the marker pass something to look for even when the
        // document has too little evidence to assign those starts to a chapter or emit links.
        func routeUnresolved(_ sites: [(Page, Site)], through body: [LogicalPage], in result: inout Endnotes) {
            let labels = Set(sites.map(\.1.label).filter { $0.number != nil })
            guard !labels.isEmpty else { return }
            for lp in body {
                result.labelsByBodyPage[lp.page.index, default: []].formUnion(labels)
                result.unresolvedBackmatterTargets[lp.page.index, default: []].formUnion(labels)
            }
        }

        // Helper for single-sequence / article-wide / continuous-book-wide endnote linking.
        func linkSingleSequence() -> Endnotes {
            var singleResult = result
            let possible = Set(flatSites.map(\.1.label))
            for lp in bodyLogical { singleResult.labelsByBodyPage[lp.page.index, default: []].formUnion(possible) }
            let openerPage = logical[startLogical].page
            let openerMarkers = openerPage.markers.filter { $0.label.number != nil && $0.box.maxY < openerY }
            let openerHasBody = !openerMarkers.isEmpty || openerPage.lines.contains {
                $0.box.minY >= 0.12 && $0.box.maxY < openerY && $0.box.width >= 0.25
            }
            // LIS on backmatter anchors so 1 stray wrapped number ("15 May") never aborts the whole article.
            var singleNotes = longestIncreasingSites(flatSites)
            guard singleNotes.count >= 2,
                  let firstNum = singleNotes.first?.1.label.number, firstNum <= 3,
                  singleNotes.last?.1.label.number != nil else {
                routeUnresolved(flatSites, through: bodyLogical, in: &singleResult)
                if openerHasBody {
                    routeUnresolved(flatSites, through: [logical[startLogical]], in: &singleResult)
                }
                return singleResult
            }
            var markers: [(Page, Site)] = bodyLogical.flatMap { lp -> [(Page, Site)] in
                let cols = isTwoUp ? [lp.page] : splitColumnsSafe(in: lp.page)
                return cols.flatMap { col -> [(Page, Site)] in
                    let cutoff = footnoteStart(in: col).map { col.lines[$0].box.minY } ?? 1
                    return col.markers.filter { $0.label.number != nil && $0.box.maxY < cutoff }.map { (lp.page, $0) }
                }
            }
            // Include markers above the opener heading on the opener logical page itself.
            markers += openerMarkers.map { (openerPage, $0) }

            let bodyNums = Set(markers.compactMap(\.1.label.number))
            singleNotes = interpolateMissingAnchors(in: singleNotes, bodyLabels: bodyNums)
            let targets = Dictionary(singleNotes.map { ($0.1.label, $0) }, uniquingKeysWith: { first, _ in first })
            let inRange = markers.filter { targets[$0.1.label] != nil }
            let matched = resolveBodyMarkersLIS(inRange)
            let accepted = matched.count >= 2 && matched.count * 2 >= inRange.count ? matched : []
            singleResult.links += accepted.compactMap { page, marker -> Link? in
                targets[marker.label].map { link(marker, page, $0.1, $0.0) }
            }
            let bodyPages = bodyLogical.map(\.page.index) + (openerHasBody ? [openerPage.index] : [])
            let scope = BackmatterScope(bodyPages: Set(bodyPages).sorted(),
                                        definitions: Set(targets.keys),
                                        linked: accepted.map { ($0.0.index, $0.1.label) })
            singleResult.backmatterScopes = [scope]
            return singleResult
        }

        if chapters.isEmpty {
            let single = linkSingleSequence()
            return single.links.isEmpty ? ranged ?? single : single
        }

        var blocks = noteBlocks(in: backLogical, openerY: openerY, isTwoUp: isTwoUp, chapters: chapters, preferBare: preferBare)

        // Check for continuous book-wide numbering across chapters (no chapter headings in Notes,
        // or chapter blocks whose numbers continue monotonically instead of restarting at 1).
        if blocks.isEmpty || isContinuousAcrossBlocks(blocks) {
            let singleAttempt = linkSingleSequence()
            if !singleAttempt.links.isEmpty { return singleAttempt }
            if blocks.isEmpty { return ranged ?? singleAttempt }
        }

        // Clean each backmatter block with LIS so 1 OCR glitch never nukes an 80-note chapter.
        for bi in blocks.indices {
            blocks[bi].sites = longestIncreasingSites(blocks[bi].sites)
        }

        chapters = chapters.filter { chapter in
            guard chapter.isBareNumberOpener else { return true }
            // A conflicting bare number can be a folio or a section break. Require positive
            // evidence for a different opener against the very same Notes heading.
            return !blocks.contains { block in
                block.key == chapter.key && !block.title.isEmpty &&
                    titleTokenSimilarity(chapter.title, block.title) == 0 &&
                    chapters.contains { other in
                        other.key == chapter.key && titleTokenSimilarity(other.title, block.title) > 0
                    }
            }
        }

        // Extract body markers per chapter after removing false slice boundaries.
        var bodyMarkersByChapter: [[(Page, Site)]] = []
        var chapterPageSlices: [[LogicalPage]] = []
        for (i, chapter) in chapters.enumerated() {
            let end = i + 1 == chapters.count ? bodyLogical.count : chapters[i + 1].startLogical
            let slice = Array(bodyLogical[chapter.startLogical..<end])
            chapterPageSlices.append(slice)
            let ms = slice.flatMap { lp -> [(Page, Site)] in
                let cols = isTwoUp ? [lp.page] : splitColumnsSafe(in: lp.page)
                return cols.flatMap { col -> [(Page, Site)] in
                    let cutoff = footnoteStart(in: col).map { col.lines[$0].box.minY } ?? 1
                    return col.markers.filter { $0.label.number != nil && $0.box.maxY < cutoff }.map { (lp.page, $0) }
                }
            }
            bodyMarkersByChapter.append(ms)
        }

        // W49.proc-endnote-neon-fixes (P1.5): Needleman-Wunsch Run-DP alignment between body chapters
        // and backmatter blocks (handles skipped 0-note chapters, missed headings, Intro/Appendix/titled).
        // Preserve contrary-chapter-title safety rail: if a backmatter block explicitly names the same
        // section key as a body chapter with a contradicting non-empty title, refuse the whole Notes map.
        let hasContraryTitle = blocks.contains { blk in
            guard let bk = blk.key, !blk.title.isEmpty else { return false }
            return chapters.contains { ch in
                ch.key == bk && !ch.title.isEmpty && titleTokenSimilarity(ch.title, blk.title) == 0
            }
        }
        let aligned = hasContraryTitle ? [] : alignChaptersAndBlocks(
            chapters: chapters,
            blocks: blocks,
            bodyMarkersByChapter: bodyMarkersByChapter
        )

        if aligned.isEmpty {
            routeUnresolved(flatSites + blocks.flatMap(\.sites), through: bodyLogical, in: &result)
            return ranged ?? result
        }

        for (ci, bi) in aligned {
            let slice = chapterPageSlices[ci]
            let markers = bodyMarkersByChapter[ci]
            let bodyNums = Set(markers.compactMap(\.1.label.number))
            let notes = interpolateMissingAnchors(in: blocks[bi].sites, bodyLabels: bodyNums)
            let possible = Set(notes.map(\.1.label))
            for lp in slice { result.labelsByBodyPage[lp.page.index, default: []].formUnion(possible) }
            guard !notes.isEmpty,
                  let firstNum = notes.first?.1.label.number, firstNum <= 3 else {
                routeUnresolved(notes, through: slice, in: &result)
                continue
            }
            let targets = Dictionary(notes.map { ($0.1.label, $0) }, uniquingKeysWith: { first, _ in first })
            let inRange = markers.filter { targets[$0.1.label] != nil }
            let matched = resolveBodyMarkersLIS(inRange)
            let minNeeded = notes.count == 1 ? 1 : 2
            var accepted: [(Page, Site)] = []
            // W49.proc-endnote-neon-fixes (C7): relax 85% -> 55% alignment gate while keeping monotonic LIS.
            if matched.count >= minNeeded, matched.count * 20 >= markers.count * 11 {
                let local = slice.reduce(into: [Int: Set<Label>]()) { byPage, lp in
                    if let index = footnoteStart(in: lp.page) {
                        byPage[lp.page.index, default: []].formUnion(localAnchors(in: lp.page, from: index).map(\.label))
                    }
                }
                accepted = matched.filter { local[$0.0.index]?.contains($0.1.label) != true }
            }
            result.links += accepted.compactMap { page, marker in
                targets[marker.label].map { link(marker, page, $0.1, $0.0) }
            }
            result.backmatterScopes.append(BackmatterScope(bodyPages: Set(slice.map(\.page.index)).sorted(),
                                                          definitions: Set(targets.keys),
                                                          linked: accepted.map { ($0.0.index, $0.1.label) }))
        }
        let alignedChapters = Set(aligned.map(\.0))
        let alignedBlocks = Set(aligned.map(\.1))
        let unmatchedSites = blocks.indices.filter { !alignedBlocks.contains($0) }.flatMap { blocks[$0].sites }
        let unmatchedBody = chapterPageSlices.indices.filter { !alignedChapters.contains($0) }
            .flatMap { chapterPageSlices[$0] }
        routeUnresolved(unmatchedSites, through: unmatchedBody, in: &result)
        return result.links.isEmpty ? ranged ?? result : result
    }

    /// W52.proc-note-link-def-and-router: a journal issue or an edited volume in which each piece ends with its
    /// own Notes heading, often part-way down one column of a 2-column page. Each section's notes link to the
    /// markers between the previous section's last note and its heading. Every later heading must have body
    /// with markers before it, so a backmatter whose chapters each carry a Notes heading keeps the
    /// backmatter path; and a section's body starts after its last restart of the marker numbers, so an
    /// earlier piece whose heading was not read never takes these notes.
    private static func articleEndnotes(in pages: [Page]) -> Endnotes? {
        let columns: [(page: Page, col: Page)] = pages.flatMap { page in splitColumnsSafe(in: page).map { (page, $0) } }
        var headerCounts: [String: Int] = [:]
        for c in columns {
            for key in Set(c.col.lines.filter { $0.box.minY < 0.12 }.map { stripFolioFromHeading($0.text) }) {
                headerCounts[key, default: 0] += 1
            }
        }
        var openers: [(column: Int, line: Int)] = []
        for (ci, c) in columns.enumerated() {
            for j in c.col.lines.indices {
                let line = c.col.lines[j]
                // A contents line ("Notes 245") is not a heading: the heading itself carries no page number.
                guard (0.05...0.92).contains(line.box.minY), isOpenerHeading(line.text),
                      stripFolioFromHeading(line.text) == titleKey(line.text), isolated(j, in: c.col.lines),
                      !(line.box.minY < 0.12 && headerCounts[stripFolioFromHeading(line.text), default: 0] >= 3)
                else { continue }
                openers.append((ci, j))
                break
            }
        }
        guard openers.count >= 2 else { return nil }

        func leftMargin(_ col: Page) -> CGFloat {
            let xs = col.lines.map(\.box.minX).sorted()
            return xs.isEmpty ? 0 : xs[xs.count / 10]
        }
        // Each section's notes run from its heading until a column with no further note start, a stop heading
        // (References, Bibliography) or the next heading.
        struct Section { let opener: (column: Int, line: Int); var sites: [(Page, Site)]; var lastColumn: Int }
        var sections: [Section] = []
        for (k, opener) in openers.enumerated() {
            let limit = k + 1 < openers.count ? openers[k + 1].column : columns.count
            var sites: [(Page, Site)] = []
            var last = opener.column
            scan: for ci in opener.column..<limit {
                let col = columns[ci].col
                let margin = leftMargin(col)
                var found = 0
                for j in col.lines.indices where ci > opener.column || j > opener.line {
                    let line = col.lines[j]
                    guard line.box.midY <= 0.96 else { continue }
                    if isStopSectionHeading(line.text), isolated(j, in: col.lines) { last = ci; break scan }
                    guard let site = anchor(line, in: col, allowRaised: true,
                                            allowBare: line.box.minX <= margin + 0.045) else { continue }
                    if let prev = sites.last?.1.label.number, let n = site.label.number, n <= prev, found == 0,
                       ci > opener.column { break scan }
                    sites.append((columns[ci].page, site))
                    found += 1
                }
                if found == 0 && ci > opener.column { break }
                last = ci
            }
            // One piece numbers its notes once. Notes that start again at 1 are a chaptered backmatter.
            let numbers = sites.compactMap(\.1.label.number)
            if numbers.indices.dropFirst().contains(where: { i in
                numbers[i] <= 3 && numbers[i] < numbers[i - 1] &&
                    numbers.dropFirst(i + 1).prefix(3).contains { $0 == numbers[i] + 1 || $0 == numbers[i] + 2 }
            }) { return nil }
            sections.append(Section(opener: opener, sites: longestIncreasingSites(sites), lastColumn: last))
        }

        var result = Endnotes(startsAtPage: Int.max)
        for section in sections {
            for ci in section.opener.column...section.lastColumn { result.notesPages.insert(columns[ci].page.index) }
        }
        var bodyStart = 0
        for (k, section) in sections.enumerated() {
            defer { bodyStart = section.lastColumn + 1 }
            let openerColumn = section.opener.column
            let openerY = columns[openerColumn].col.lines[section.opener.line].box.minY
            guard bodyStart <= openerColumn else { return nil }
            var markers: [(Page, Site)] = []
            for ci in bodyStart...openerColumn {
                let (page, col) = columns[ci]
                let cutoff = ci == openerColumn ? openerY : (footnoteStart(in: col).map { col.lines[$0].box.minY } ?? 1)
                markers += sortMarkersInReadingOrder(col.markers.filter { $0.label.number != nil && $0.box.maxY < cutoff })
                    .map { (page, $0) }
            }
            // A later heading straight after the previous notes, with no marked body column between, is a chapter
            // heading inside one backmatter.
            if k > 0, bodyStart == openerColumn, markers.count < 2 { return nil }
            // Keep the body after the last restart of the numbering (a piece whose own heading was not read): a
            // drop of four or more (or back to 1 or 2 from a short piece) that the next markers continue from, after
            // which at least two numbers already
            // used come round again. Its first numbers may be unread too; a 2-column page read slightly out of
            // order drops without repeating.
            var runningMax = 0
            var restart = 0
            for (i, item) in markers.enumerated() {
                guard let n = item.1.label.number else { continue }
                if i > restart, n + 4 <= runningMax || (n <= 2 && n + 2 <= runningMax),
                   markers.dropFirst(i + 1).prefix(3).contains(where: {
                    ($0.1.label.number ?? 0) > n && ($0.1.label.number ?? 0) <= n + 3
                }), Set(markers[restart..<i].map(\.1.label)).intersection(markers[i...].map(\.1.label)).count >= 2 {
                    restart = i
                    runningMax = 0
                }
                runningMax = max(runningMax, n)
            }
            markers = Array(markers[restart...])
            let notes = interpolateMissingAnchors(in: section.sites, bodyLabels: Set(markers.compactMap(\.1.label.number)))
            let possible = Set(notes.map(\.1.label))
            for item in markers { result.labelsByBodyPage[item.0.index, default: []].formUnion(possible) }
            guard notes.count >= 2, let firstNum = notes.first?.1.label.number, firstNum <= 3 else { continue }
            let targets = Dictionary(notes.map { ($0.1.label, $0) }, uniquingKeysWith: { first, _ in first })
            let inRange = markers.filter { targets[$0.1.label] != nil }
            let matched = resolveBodyMarkersLIS(inRange)
            guard matched.count >= 2, matched.count * 2 >= inRange.count else { continue }
            result.links += matched.compactMap { page, marker -> Link? in
                targets[marker.label].map { link(marker, page, $0.1, $0.0) }
            }
        }
        return result
    }

    private static func splitColumnsSafe(in page: Page) -> [Page] {
        let cols = splitColumns(in: page)
        return cols.isEmpty ? [page] : cols
    }

    /// W49.proc-endnote-neon-fixes (P0.3): extract longest strictly increasing body markers.
    /// Drops duplicate labels when the duplicate pool is tiny (<= 2 unique labels, preserving
    /// strict ambiguity refusal on tiny 2-note chapters), otherwise lets LIS resolve stray duplicates.
    private static func resolveBodyMarkersLIS(_ inRange: [(Page, Site)]) -> [(Page, Site)] {
        guard !inRange.isEmpty else { return [] }
        var counts: [Label: Int] = [:]
        for (_, site) in inRange { counts[site.label, default: 0] += 1 }
        let uniqueInRange = inRange.filter { counts[$0.1.label] == 1 }
        if uniqueInRange.count == inRange.count {
            return longestIncreasingSites(inRange)
        }
        // If there are <= 2 distinct labels total (e.g. [1, 2, 2] in a 2-note chapter), keep the
        // strict duplicate drop so ambiguous tiny chapters refuse cleanly.
        if counts.count <= 2 {
            return longestIncreasingSites(uniqueInRange)
        }
        let lisAll = longestIncreasingSites(inRange)
        let lisUnique = longestIncreasingSites(uniqueInRange)
        return lisAll.count >= lisUnique.count + 1 ? lisAll : lisUnique
    }

    private static func isContinuousAcrossBlocks(_ blocks: [NoteBlock]) -> Bool {
        let nonEmpty = blocks.filter { !$0.sites.isEmpty }
        guard nonEmpty.count >= 2 else { return false }
        var prevMax = 0
        for b in nonEmpty {
            guard let first = b.sites.first?.1.label.number,
                  let last = b.sites.last?.1.label.number else { return false }
            if prevMax > 0, first <= 2 { return false }
            if prevMax > 0, first < prevMax { return false }
            prevMax = last
        }
        return true
    }

    /// W49.proc-endnote-neon-fixes (P1.4): multi-candidate opener ranker on split logical pages,
    /// starting at 25% of the PDF and filtering repeating running headers ("NOTES" at y < 0.12).
    private static func findBackmatterOpener(in logical: [LogicalPage]) -> (logicalIdx: Int, openerY: CGFloat)? {
        guard logical.count >= 2 else { return nil }
        let startScan = max(1, logical.count / 4)

        // Identify repeating running headers at y < 0.12 across >= 3 logical pages.
        var headerCounts: [String: Int] = [:]
        for lp in logical[startScan...] {
            let keys = Set(lp.page.lines.filter { $0.box.minY < 0.12 }.map { stripFolioFromHeading($0.text) })
            for k in keys where !k.isEmpty { headerCounts[k, default: 0] += 1 }
        }
        let runningHeaders = Set(headerCounts.filter { $0.value >= 3 }.keys)

        struct Candidate {
            let logicalIdx: Int
            let openerY: CGFloat
            let isRunningHeader: Bool
            let hasFollowingAnchors: Bool
        }
        var candidates: [Candidate] = []
        for idx in startScan..<logical.count {
            let lines = logical[idx].page.lines
            let hits = lines.indices.filter { j in
                let line = lines[j]
                guard (0.05...0.65).contains(line.box.minY), isOpenerHeading(line.text) else { return false }
                return isolatedOpener(j, in: lines)
            }
            guard let hitIdx = hits.first else { continue }
            let line = lines[hitIdx]
            let key = stripFolioFromHeading(line.text)
            let isRH = line.box.minY < 0.12 && runningHeaders.contains(key)
            // Check whether anchors appear below this heading or on the next 2 logical pages.
            let samePageHasAnchor = lines[(hitIdx + 1)...].contains {
                anchor($0, in: logical[idx].page, allowRaised: true, allowBare: true) != nil
            }
            let nextPagesHaveAnchor = (idx + 1..<min(logical.count, idx + 3)).contains { ni in
                logical[ni].page.lines.contains {
                    anchor($0, in: logical[ni].page, allowRaised: true, allowBare: true) != nil
                }
            }
            candidates.append(Candidate(
                logicalIdx: idx,
                openerY: line.box.minY,
                isRunningHeader: isRH,
                hasFollowingAnchors: samePageHasAnchor || nextPagesHaveAnchor
            ))
        }
        guard !candidates.isEmpty else { return nil }
        // Prefer non-running-header candidates with following anchors; if multiple exist (e.g. half-title
        // "NOTES" page followed by "NOTES" on the first note page), take the earliest one with anchors
        // (or earliest non-running-header if none have anchors yet).
        let nonRH = candidates.filter { !$0.isRunningHeader }
        if let best = nonRH.first(where: \.hasFollowingAnchors) {
            return (best.logicalIdx, best.openerY)
        }
        if nonRH.count == 1, let only = nonRH.first {
            return (only.logicalIdx, only.openerY)
        }
        if let bestRH = candidates.first(where: \.hasFollowingAnchors) {
            return (bestRH.logicalIdx, bestRH.openerY)
        }
        return nil
    }

    private static func isolatedOpener(_ i: Int, in lines: [Line]) -> Bool {
        let box = lines[i].box
        let before = i == 0 ? box.minY : box.minY - lines[i - 1].box.maxY
        let after = i + 1 == lines.count ? 1 - box.maxY : lines[i + 1].box.minY - box.maxY
        return before >= box.height * 0.45 && after >= box.height * 0.30
    }

    private static func stripFolioFromHeading(_ text: String) -> String {
        var key = titleKey(text)
        key = key.replacing(#/^[0-9]{1,4}\s+/#, with: "")
        key = key.replacing(#/\s+[0-9]{1,4}$/#, with: "")
        return key.trimmingCharacters(in: .whitespaces)
    }

    private static func isOpenerHeading(_ text: String) -> Bool {
        let key = stripFolioFromHeading(text)
        let allowed: Set<String> = [
            "notes", "endnotes", "end notes", "chapter notes", "notes to the text",
            "notes and references", "reference notes", "notes to chapters",
            "annotations", "anmerkungen",
        ]
        return allowed.contains(key)
    }

    private static func isStopSectionHeading(_ text: String) -> Bool {
        let key = stripFolioFromHeading(text)
        let exact: Set<String> = [
            "bibliography", "selected bibliography", "select bibliography",
            "references", "works cited", "works consulted", "index",
            "subject index", "name index", "author index", "general index",
            "glossary", "copyright and use",
        ]
        if exact.contains(key) { return true }
        return key.hasPrefix("index of ") || key.hasPrefix("bibliography of ")
    }

    private static func detectBodyChapters(in bodyLogical: [LogicalPage]) -> [Chapter] {
        bodyLogical.enumerated().compactMap { offset, lp -> Chapter? in
            let lines = lp.page.lines
            let medH = medianHeight(lines)
            for i in lines.indices {
                let line = lines[i]
                guard (0.06...0.52).contains(line.box.minY), isolated(i, in: lines) else { continue }
                if let (key, title) = sectionHeading(line.text), !insideProse(i, in: lines) {
                    let fullTitle = title.isEmpty ? nextTitleLines(after: i, in: lines, medianHeight: medH) : title
                    return Chapter(key: key, title: fullTitle, startLogical: offset, isBareNumberOpener: false)
                }
                // Bare numeral / Roman / word opener ("1", "I", "ONE") directly above a larger-font title line.
                if let bareNum = bareChapterOpener(line.text),
                   let medH,
                   lines.indices.contains(i + 1),
                   lines[i + 1].box.height > medH * 1.15,
                   lines[i + 1].box.minY - line.box.maxY < line.box.height * 3.5 {
                    let fullTitle = nextTitleLines(after: i, in: lines, medianHeight: medH)
                    if !fullTitle.isEmpty {
                        return Chapter(key: .numbered(bareNum), title: fullTitle, startLogical: offset,
                                       isBareNumberOpener: true)
                    }
                }
            }
            return nil
        }
    }

    /// Loose line spacing can make every line of a paragraph pass the isolation test.
    /// A full-width line on the same baseline grid as the prose above and below it
    /// can start with "Chapter Four" while continuing the surrounding paragraph.
    private static func insideProse(_ index: Int, in lines: [Line]) -> Bool {
        guard index >= 2, index + 2 < lines.count else { return false }
        let row = lines[index].box
        let neighbors = [lines[index - 2].box, lines[index - 1].box,
                         lines[index + 1].box, lines[index + 2].box]
        guard row.width >= 0.45,
              neighbors.allSatisfy({ abs($0.minX - row.minX) <= 0.025 }),
              neighbors[1...2].allSatisfy({ abs($0.maxX - row.maxX) <= 0.05 })
        else { return false }
        let step = (neighbors[3].midY - neighbors[0].midY) / 4
        return step > 0 && neighbors.enumerated().allSatisfy { i, box in
            let offset = CGFloat(i < 2 ? i - 2 : i - 1)
            return abs(box.midY - row.midY - offset * step) <= step * 0.22
        }
    }

    private static func nextTitleLines(after i: Int, in lines: [Line], medianHeight: CGFloat?) -> String {
        guard let h = medianHeight else { return "" }
        var parts: [String] = []
        var j = i + 1
        while j < min(lines.count, i + 4) {
            let ln = lines[j]
            if ln.box.height > h * 1.15 {
                let k = titleKey(ln.text)
                if !k.isEmpty { parts.append(k) }
                j += 1
            } else {
                break
            }
        }
        return parts.joined(separator: " ")
    }

    /// W49.proc-endnote-neon-fixes (P1.5): detect title-only chapters from runs of >= 3 consecutive
    /// body pages sharing the same running header (y < 0.12).
    private static func detectRunningHeaderChapters(in bodyLogical: [LogicalPage]) -> [Chapter] {
        guard bodyLogical.count >= 6 else { return [] }
        var runs: [(title: String, start: Int, count: Int)] = []
        for (idx, lp) in bodyLogical.enumerated() {
            let candidates = lp.page.lines
                .filter { $0.box.minY < 0.12 && $0.box.width >= 0.10 }
                .map { stripFolioFromHeading($0.text) }
                .filter { $0.split(separator: " ").count >= 2 && !isOpenerHeading($0) }
            guard let hdr = candidates.first else { continue }
            if let last = runs.last, last.title == hdr {
                runs[runs.count - 1].count += 1
            } else {
                runs.append((hdr, max(0, idx - 1), 1))
            }
        }
        let valid = runs.filter { $0.count >= 3 }
        // Ignore a single book-title running header repeating on all pages.
        let distinctTitles = Set(valid.map(\.title))
        guard distinctTitles.count >= 2 else { return [] }
        return valid.map {
            Chapter(key: .titled($0.title), title: $0.title, startLogical: $0.start, isBareNumberOpener: false)
        }
    }

    /// W49.proc-endnote-neon-fixes (P1.5): O(M*K) Needleman-Wunsch Run-DP chapter aligner.
    private static func alignChaptersAndBlocks(
        chapters: [Chapter],
        blocks: [NoteBlock],
        bodyMarkersByChapter: [[(Page, Site)]]
    ) -> [(Int, Int)] {
        let m = chapters.count
        let k = blocks.count
        guard m > 0, k > 0 else { return [] }
        let negInf = -1e9
        var dp = Array(repeating: Array(repeating: negInf, count: k + 1), count: m + 1)
        var trace = Array(repeating: Array(repeating: 0, count: k + 1), count: m + 1) // 1=diag, 2=skipCh, 3=skipBlk
        dp[0][0] = 0
        for i in 1...m { dp[i][0] = Double(i) * -1.0; trace[i][0] = 2 }
        for j in 1...k { dp[0][j] = Double(j) * -1.0; trace[0][j] = 3 }

        for i in 1...m {
            for j in 1...k {
                let ch = chapters[i - 1]
                let blk = blocks[j - 1]
                let pairScore = chapterBlockScore(ch, blk, bodyMarkers: bodyMarkersByChapter[i - 1])
                var best = dp[i - 1][j] - 1.0
                var dir = 2
                if dp[i][j - 1] - 1.0 > best {
                    best = dp[i][j - 1] - 1.0
                    dir = 3
                }
                if pairScore > negInf / 2, dp[i - 1][j - 1] + pairScore > best {
                    best = dp[i - 1][j - 1] + pairScore
                    dir = 1
                }
                dp[i][j] = best
                trace[i][j] = dir
            }
        }
        var pairs: [(Int, Int)] = []
        var i = m, j = k
        while i > 0 || j > 0 {
            let dir = trace[i][j]
            if dir == 1 {
                pairs.append((i - 1, j - 1))
                i -= 1; j -= 1
            } else if dir == 2 {
                i -= 1
            } else {
                j -= 1
            }
        }
        return pairs.reversed()
    }

    private static func chapterBlockScore(_ ch: Chapter, _ blk: NoteBlock, bodyMarkers: [(Page, Site)]) -> Double {
        let negInf = -1e9
        // Hard conflict: both have explicit numbered keys that disagree.
        if case .numbered(let cn) = ch.key, case .numbered(let bn) = blk.key, cn != bn {
            return negInf
        }
        if case .named(let cn) = ch.key, case .named(let bn) = blk.key, cn != bn {
            return negInf
        }
        if case .appendix(let ca) = ch.key, case .appendix(let ba) = blk.key, ca != ba {
            return negInf
        }
        // Hard conflict: both supply explicit non-empty titles with zero token overlap
        // (preserves contrary-chapter-title safety rail).
        let sim = titleTokenSimilarity(ch.title, blk.title)
        if !ch.title.isEmpty, !blk.title.isEmpty, sim == 0 {
            return negInf
        }
        var score = 0.0
        if let bk = blk.key, bk == ch.key {
            score += 10.0
        } else if sim >= 0.45 {
            score += 6.0 * sim
        } else if blk.key != nil {
            // Incompatible explicit key types (e.g. .numbered vs .appendix) without strong title match.
            return negInf
        }
        let backSet = Set(blk.sites.compactMap(\.1.label.number))
        let bodyNums = bodyMarkers.compactMap(\.1.label.number)
        if !bodyNums.isEmpty, !backSet.isEmpty {
            let hits = bodyNums.filter { backSet.contains($0) }.count
            let ratio = Double(hits) / Double(bodyNums.count)
            score += 4.0 * ratio
            if let bMax = bodyNums.max(), let nMax = backSet.max(), bMax > nMax + 3 {
                score -= 0.5 * Double(bMax - nMax - 3)
            }
        }
        return score > 0 ? score : negInf
    }

    private static func titleTokenSimilarity(_ a: String, _ b: String) -> Double {
        let stop: Set<String> = ["the", "a", "an", "of", "and", "in", "to", "for", "on", "with", "at", "by", "from"]
        let ta = Set(a.split(separator: " ").map(String.init)).subtracting(stop)
        let tb = Set(b.split(separator: " ").map(String.init)).subtracting(stop)
        guard !ta.isEmpty, !tb.isEmpty else { return 0 }
        let inter = Double(ta.intersection(tb).count)
        let denom = Double(min(ta.count, tb.count))
        return inter / denom
    }

    /// W49.proc-endnote-neon-fixes (P2.7): synthesize a single missing anchor k between k-1 and k+1
    /// in the same column when body explicitly carries marker k in sequence.
    private static func interpolateMissingAnchors(
        in sites: [(Page, Site)],
        bodyLabels: Set<Int>
    ) -> [(Page, Site)] {
        guard sites.count >= 2, !bodyLabels.isEmpty else { return sites }
        var out: [(Page, Site)] = []
        out.reserveCapacity(sites.count + 4)
        for idx in sites.indices {
            let cur = sites[idx]
            out.append(cur)
            guard idx + 1 < sites.count else { continue }
            let next = sites[idx + 1]
            guard cur.0.index == next.0.index,
                  let n1 = cur.1.label.number,
                  let n2 = next.1.label.number,
                  n2 == n1 + 2 else { continue }
            let missing = n1 + 1
            guard bodyLabels.contains(missing),
                  let missingLabel = Label(String(missing)[...]) else { continue }
            let b1 = cur.1.box
            let b2 = next.1.box
            guard abs(b1.minX - b2.minX) < 0.08, b2.minY > b1.maxY else { continue }
            // A unique line at both numbered starts' indent can identify the missing note (S-091).
            // With no OCR lines in the gap, keep the geometric fallback.
            let gap = cur.0.lines.filter { ln in
                ln.box.midY > b1.maxY && ln.box.midY < b2.minY && abs(ln.box.minX - b1.minX) < 0.08
            }
            let midLine: Line?
            if gap.isEmpty {
                midLine = nil
            } else {
                let indentTolerance: CGFloat = 0.01
                let starts = gap.filter {
                    abs($0.box.minX - b1.minX) < indentTolerance && abs($0.box.minX - b2.minX) < indentTolerance
                }
                guard starts.count == 1, let start = starts.first else { continue }
                // A later line shifted right may be the missing start after OCR dropped its number.
                // The aligned line could be another paragraph of the preceding note.
                let rightEdgeOfStartIndent = min(b1.minX, b2.minX) + indentTolerance
                guard !gap.contains(where: {
                    $0.box.midY > start.box.midY && $0.box.minX >= rightEdgeOfStartIndent
                }) else { continue }
                midLine = start
            }
            let synthBox: CGRect
            if let midLine {
                synthBox = midLine.box
            } else {
                let midY = (b1.maxY + b2.minY) / 2.0
                let h = max(0.012, min(b1.height, (b2.minY - b1.maxY) * 0.8))
                synthBox = CGRect(x: b1.minX, y: max(b1.maxY, midY - h / 2.0),
                                  width: max(b1.width, 0.25), height: h)
            }
            out.append((cur.0, Site(label: missingLabel, box: synthBox)))
        }
        return out
    }

    /// W49.proc-endnote-links-recovery + W49.proc-endnote-neon-fixes: align backmatter endnotes
    /// organized by running page-range headers ("Notes to pp. 8–11") using per-page folios,
    /// interpolated garbled headers, 2-col backmatter splitting, ±1 folio slack, and gap interpolation.
    private struct RangedNote {
        let logicalIndex: Int
        let range: ClosedRange<Int>
        let page: Page
        let site: Site
        let observed: Bool
    }

    private static func pageRangeEndnotes(
        in pages: [Page],
        isTwoUp: Bool,
        logical: [LogicalPage]
    ) -> Endnotes? {
        guard pages.count >= 6 else { return nil }

        // P0.1: scan from logical.count / 5 (not / 2) so notes starting before 50% are never sliced off.
        let scanStart = max(1, logical.count / 5)
        var rangeByIndex: [Int: ClosedRange<Int>] = [:]
        for idx in scanStart..<logical.count {
            let p = logical[idx].page
            let topLines = p.lines.filter { $0.box.minY < 0.14 }
            if let rng = topLines.compactMap({ notesPageRange($0.text) }).first {
                rangeByIndex[idx] = rng
            }
        }
        let rangedIndices = rangeByIndex.keys.sorted()
        guard rangedIndices.count >= 3, let firstRanged = rangedIndices.first else { return nil }

        func notesHeadingIndex(beforeOrAt first: Int) -> Int? {
            (max(scanStart, first - 2)...first).reversed().first { index in
                let lines = logical[index].page.lines
                return lines.indices.contains { i in
                    let line = lines[i]
                    return line.box.minY >= 0.10 && isOpenerHeading(line.text) && isolatedOpener(i, in: lines)
                }
            }
        }
        let backStart = notesHeadingIndex(beforeOrAt: firstRanged) ?? firstRanged
        let bodyLogical = Array(logical[..<backStart])

        // R1: collect per-page known folios and global fallback offset.
        let printedFolios: [(slot: Int, folio: Int)] = bodyLogical.compactMap { lp in
            pageFolio(in: lp.page).map { (lp.slot, $0) }
        }
        let diffs = printedFolios.map { $0.folio - $0.slot }.sorted()
        guard diffs.count >= 5 else { return nil }
        let globalOffset = diffs[diffs.count / 2]
        let agreeing = diffs.filter { abs($0 - globalOffset) <= 1 }.count
        guard agreeing * 5 >= diffs.count * 2 else { return nil }

        // A misread folio cannot corroborate its own offset. Outside the dominant run,
        // require neighbouring folios to support a local change (for example after a plate).
        let knownFolios = printedFolios.filter { candidate in
            let offset = candidate.folio - candidate.slot
            if abs(offset - globalOffset) <= 2 { return true }
            return printedFolios.filter { other in
                other.slot != candidate.slot && abs(other.slot - candidate.slot) <= 8 &&
                    abs(other.folio - other.slot - offset) <= 1
            }.count >= 2
        }
        func resolvedFolio(for lp: LogicalPage) -> Int {
            let nearest = knownFolios.min { abs($0.slot - lp.slot) < abs($1.slot - lp.slot) }
            return lp.slot + (nearest.map { $0.folio - $0.slot } ?? globalOffset)
        }

        // Collect all body marker numbers for gap interpolation.
        let allBodyMarkerNums = Set(bodyLogical.flatMap { $0.page.markers.compactMap(\.label.number) })

        func section(start: Int) -> Range<Int> {
            let end = logical.indices.dropFirst(start + 1).first { idx in
                let lines = logical[idx].page.lines
                return lines.indices.contains { i in
                    let line = lines[i]
                    return line.box.minY < 0.35 && isStopSectionHeading(line.text) && isolated(i, in: lines)
                } || (rangeByIndex[idx] == nil && notesHeadingIndex(beforeOrAt: idx) == idx)
            } ?? logical.count
            return start..<end
        }

        func anchors(in section: Range<Int>) -> [RangedNote] {
            let indices = rangedIndices.filter { section.contains($0) }
            guard let first = indices.first, let firstRange = rangeByIndex[first] else { return [] }
            let preferBare = sectionPrefersBareAnchors(in: Array(logical[section]), openerY: 0, isTwoUp: isTwoUp)
            return section.flatMap { idx -> [RangedNote] in
                let p = logical[idx].page
                let rng: ClosedRange<Int>
                if let explicit = rangeByIndex[idx] {
                    rng = explicit
                } else if idx < first {
                    rng = 1...firstRange.upperBound
                } else if let prev = indices.last(where: { $0 < idx }).flatMap({ rangeByIndex[$0] }),
                          let next = indices.first(where: { $0 > idx }).flatMap({ rangeByIndex[$0] }),
                          prev.upperBound <= next.lowerBound + 2 {
                    // Interpolate only inside this copy of the section.
                    rng = min(prev.upperBound, next.lowerBound)...max(prev.upperBound, next.lowerBound)
                } else {
                    return []
                }
                let cols = isTwoUp ? [p] : splitColumnsSafe(in: p)
                return cols.flatMap { col in
                    let header = col.lines.first { $0.box.minY < 0.14 && notesPageRange($0.text) != nil }
                    let raw = backmatterAnchors(in: col, fromY: header?.box.maxY ?? 0.08, preferBare: preferBare)
                        .filter { $0.label.number != nil }.map { (p, $0) }
                    return interpolateMissingAnchors(in: raw, bodyLabels: allBodyMarkerNums).map { _, site in
                        RangedNote(logicalIndex: idx, range: rng, page: p, site: site,
                                   observed: raw.contains { $0.1 == site })
                    }
                }
            }
        }

        let original = section(start: backStart)
        let originalRanged = rangedIndices.filter { original.contains($0) }
        guard originalRanged.count >= 3 else { return nil }
        var backAnchors = anchors(in: original)
        // A repeated range alone can be a range shared by adjacent note pages. Require a
        // separate Notes opener, aligned ranges, and matching OCR across the whole copy.
        for index in rangedIndices where index >= original.upperBound && rangeByIndex[index] == rangeByIndex[firstRanged] {
            guard let start = notesHeadingIndex(beforeOrAt: index), start >= original.upperBound,
                  start < index else { continue }
            let copy = section(start: start)
            let offset = start - original.lowerBound
            guard originalRanged.filter({ copy.contains($0 + offset) &&
                      rangeByIndex[$0] == rangeByIndex[$0 + offset] }).count * 5 >= originalRanged.count * 4,
                  equivalentNotesCopies(original, copy, in: logical) else { continue }
            let candidate = anchors(in: copy)
            // Keep one complete reading order. Prefer the copy with more observed note starts.
            func visibleStarts(_ notes: [RangedNote]) -> Int {
                Set(notes.filter(\.observed).map { [$0.logicalIndex, $0.site.label.number ?? 0] }).count
            }
            if visibleStarts(candidate) > visibleStarts(backAnchors) { backAnchors = candidate }
        }
        guard !backAnchors.isEmpty else { return nil }

        var result = Endnotes(startsAtPage: logical[backStart].page.index)
        result.backmatterOpener = result.startsAtPage
        var candidatePages = Array(repeating: Set<Int>(), count: backAnchors.count)
        var pairedPages = Array(repeating: Set<Int>(), count: backAnchors.count)
        var lastPageMaxOrdinal = -1
        for lp in bodyLogical {
            let folio = resolvedFolio(for: lp)
            guard folio >= 1 else { continue }
            var covering = backAnchors.indices.filter { backAnchors[$0].range.contains(folio) }
            if covering.isEmpty {
                // R3: ±1 folio slack when a publisher running-head has a 1-page gap.
                covering = backAnchors.indices.filter {
                    let range = backAnchors[$0].range
                    return (range.lowerBound - 1)...(range.upperBound + 1) ~= folio
                }
            }
            guard !covering.isEmpty else { continue }
            result.labelsByBodyPage[lp.page.index, default: []].formUnion(covering.map { backAnchors[$0].site.label })
            for ordinal in covering { candidatePages[ordinal].insert(lp.page.index) }
            let cutoff = footnoteStart(in: lp.page).map { lp.page.lines[$0].box.minY } ?? 1
            let bodyMarkers = lp.page.markers.filter { $0.label.number != nil && $0.box.maxY < cutoff }
            guard !bodyMarkers.isEmpty else { continue }
            let markersByLabel = Dictionary(grouping: bodyMarkers, by: \.label)
            let definitionsByLabel = Dictionary(grouping: covering) { backAnchors[$0].site.label }

            var candidates: [(marker: Site, page: Page, site: Site, ordinal: Int)] = []
            var runningMinOrd = lastPageMaxOrdinal
            for m in bodyMarkers {
                guard let hits = definitionsByLabel[m.label] else { continue }
                let ordinal: Int?
                if hits.count == 1 {
                    // A single printed definition cannot choose between two plausible glyphs.
                    guard markersByLabel[m.label]?.count == 1 else { continue }
                    ordinal = hits.first
                } else {
                    // R3: disambiguate boundary-folio overlap / mid-page chapter restart by ordinal monotonicity.
                    ordinal = hits.first { $0 > runningMinOrd }
                }
                guard let ordinal else { continue }
                let hit = backAnchors[ordinal]
                candidates.append((m, hit.page, hit.site, ordinal))
                runningMinOrd = max(runningMinOrd, ordinal)
            }
            guard !candidates.isEmpty else { continue }
            // R4: LIS over backmatter ordinal so 1 skewed/misread marker never nukes the whole half-page.
            let kept = longestIncreasingByOrdinal(candidates)
            for item in kept {
                result.links.append(link(item.marker, lp.page, item.site, item.page))
                pairedPages[item.ordinal].insert(lp.page.index)
            }
            if let mx = kept.map(\.ordinal).max() {
                lastPageMaxOrdinal = max(lastPageMaxOrdinal, mx)
            }
        }
        // A range identifies candidate folios, so a click on one folio cannot rule out a
        // missing glyph on the other folios. Keep those candidates available to the router.
        result.backmatterScopes = backAnchors.indices.map { ordinal in
            BackmatterScope(bodyPages: candidatePages[ordinal].subtracting(pairedPages[ordinal]).sorted(),
                            definitions: [backAnchors[ordinal].site.label], linked: [])
        }
        return result
    }

    private static func equivalentNotesCopies(_ original: Range<Int>, _ copy: Range<Int>,
                                              in logical: [LogicalPage]) -> Bool {
        guard abs(original.count - copy.count) <= 1 else { return false }
        func words(in index: Int) -> Set<String> {
            Set(logical[index].page.lines.flatMap { titleKey($0.text).split(separator: " ") }
                .filter { $0.count >= 3 }.map(String.init))
        }
        let pairs = zip(original, copy)
        let corroborated = pairs.filter { first, second in
            let a = words(in: first)
            let b = words(in: second)
            let inCommon = a.intersection(b).count
            return inCommon >= 12 && inCommon * 5 >= max(a.count, b.count) * 3
        }.count
        return corroborated * 5 >= original.count * 4
    }

    private static func longestIncreasingByOrdinal(
        _ items: [(marker: Site, page: Page, site: Site, ordinal: Int)]
    ) -> [(marker: Site, page: Page, site: Site, ordinal: Int)] {
        guard items.count >= 2 else { return items }
        var dp = Array(repeating: 1, count: items.count)
        var prev = Array(repeating: -1, count: items.count)
        var bestIdx = 0
        for i in 0..<items.count {
            for j in 0..<i where items[j].ordinal < items[i].ordinal {
                if dp[j] + 1 > dp[i] {
                    dp[i] = dp[j] + 1
                    prev[i] = j
                }
            }
            if dp[i] > dp[bestIdx] { bestIdx = i }
        }
        var out: [(marker: Site, page: Page, site: Site, ordinal: Int)] = []
        var cur = bestIdx
        while cur >= 0 {
            out.append(items[cur])
            cur = prev[cur]
        }
        return out.reversed()
    }

    private static func notesPageRange(_ text: String) -> ClosedRange<Int>? {
        // R2: substring match tolerating merged folios ("358 Notes to pp. 52-60") and OCR O->0.
        var s = text.lowercased().trimmingCharacters(in: .whitespaces)
        // Normalize digit-adjacent OCR "o" -> "0" (e.g. "52-6o" -> "52-60") without regex lookbehind.
        s = s.replacing(#/([0-9])o/#, with: { "\($0.1)0" })
        s = s.replacing(#/o([0-9])/#, with: { "0\($0.1)" })
        let match = s.firstMatch(of: #/notes\s+(?:to|for|on)\s*p{1,2}\.?\s*([1-9][0-9]{0,3})(?:\s*[-–—]\s*([0-9]{1,4}))?/#)
            ?? s.firstMatch(of: #/notes\s+(?:to|for|on)\s+pages?\s+([1-9][0-9]{0,3})(?:\s*[-–—]\s*([0-9]{1,4}))?/#)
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
        if candidates.count == 1 { return candidates.first }
        guard candidates.isEmpty else { return nil }
        // Vision may keep the folio and the running title in one line. Use only a
        // number at a line edge high on the page, and validate it against the folio run.
        for line in page.lines.prefix(while: { $0.box.minY < 0.14 }) {
            let text = line.text.trimmingCharacters(in: .whitespaces)
            let match = text.wholeMatch(of: #/([1-9][0-9]{0,3})\s+\p{L}[^0-9]*/#)
                ?? text.wholeMatch(of: #/([1-9][0-9]{0,3})\s*[/|]\s*\p{L}[^0-9]*/#)
            if let match, let folio = Int(match.1) { return folio }
            if let match = text.wholeMatch(of: #/[^0-9]*\p{L}\s+(?:[/|]\s*)?([1-9][0-9]{0,3})/#),
               let folio = Int(match.1) { return folio }
        }
        return nil
    }

    /// W49.proc-endnote-neon-fixes (A1): section-level style voting between strict ("1. Text")
    /// and bare ("1 Text") anchors so 1-2 wrapped lines never wipe out a bare-anchor Notes section.
    private static func sectionPrefersBareAnchors(
        in backLogical: [LogicalPage],
        openerY: CGFloat,
        isTwoUp: Bool
    ) -> Bool {
        var strictTotal = 0
        var bareOnlyTotal = 0
        for (i, lp) in backLogical.prefix(12).enumerated() {
            let cols = isTwoUp ? [lp.page] : splitColumnsSafe(in: lp.page)
            for col in cols {
                let minY: CGFloat = (i == 0 && openerY > 0) ? openerY + 0.005 : 0.08
                let slice = col.lines.filter { $0.box.midY >= minY && $0.box.midY <= 0.96 }
                guard !slice.isEmpty else { continue }
                let xs = slice.map(\.box.minX).sorted()
                let leftMargin = xs[xs.count / 10]
                for ln in slice {
                    let s = anchor(ln, in: col, allowRaised: true, allowBare: false)
                    if s != nil {
                        strictTotal += 1
                    } else if ln.box.minX <= leftMargin + 0.045,
                              anchor(ln, in: col, allowRaised: true, allowBare: true) != nil {
                        bareOnlyTotal += 1
                    }
                }
            }
        }
        return bareOnlyTotal > strictTotal
    }

    private static func backmatterAnchors(in page: Page, fromY: CGFloat, preferBare: Bool) -> [Site] {
        let slice = page.lines.filter { $0.box.midY >= fromY && $0.box.midY <= 0.96 }
        guard !slice.isEmpty else { return [] }
        let strict = slice.compactMap { anchor($0, in: page, allowRaised: true, allowBare: false) }
        if !preferBare && strict.count >= 2 { return strict }
        let xs = slice.map(\.box.minX).sorted()
        let leftMargin = xs[xs.count / 10]
        let bare = slice.compactMap { line -> Site? in
            guard line.box.minX <= leftMargin + 0.045 else { return nil }
            return anchor(line, in: page, allowRaised: true, allowBare: true)
        }
        if preferBare { return bare.isEmpty ? strict : bare }
        return bare.count > strict.count ? bare : strict
    }

    private static func flatNoteSites(
        in backLogical: [LogicalPage],
        openerY: CGFloat,
        isTwoUp: Bool,
        preferBare: Bool
    ) -> [(Page, Site)] {
        var sites: [(Page, Site)] = []
        for (i, lp) in backLogical.enumerated() {
            let cols = isTwoUp ? [lp.page] : splitColumnsSafe(in: lp.page)
            for col in cols {
                let minY: CGFloat = (i == 0) ? openerY + 0.005 : 0.08
                let xs = col.lines.map(\.box.minX).sorted()
                let leftMargin = xs.isEmpty ? 0.0 : xs[xs.count / 10]
                var stopped = false
                for j in col.lines.indices {
                    let line = col.lines[j]
                    guard line.box.midY >= minY, line.box.midY <= 0.96 else { continue }
                    if isStopSectionHeading(line.text), isolated(j, in: col.lines) {
                        stopped = true
                        break
                    }
                    let allowBare = preferBare && line.box.minX <= leftMargin + 0.045
                    if let site = anchor(line, in: col, allowRaised: true, allowBare: allowBare) {
                        sites.append((lp.page, site))
                    }
                }
                if stopped { return sites }
            }
        }
        return sites
    }

    private static func noteBlocks(
        in backLogical: [LogicalPage],
        openerY: CGFloat,
        isTwoUp: Bool,
        chapters: [Chapter],
        preferBare: Bool
    ) -> [NoteBlock] {
        var blocks: [NoteBlock] = []
        for (i, lp) in backLogical.enumerated() {
            let cols = isTwoUp ? [lp.page] : splitColumnsSafe(in: lp.page)
            for col in cols {
                let minY: CGFloat = (i == 0) ? openerY + 0.005 : 0.08
                let xs = col.lines.map(\.box.minX).sorted()
                let leftMargin = xs.isEmpty ? 0.0 : xs[xs.count / 10]
                for j in col.lines.indices {
                    let line = col.lines[j]
                    guard line.box.midY >= minY, line.box.midY <= 0.96 else { continue }
                    if isStopSectionHeading(line.text), isolated(j, in: col.lines) { return blocks }
                    if isolated(j, in: col.lines),
                       let (secKey, secTitle) = notesHeading(line.text, chapters: chapters) {
                        blocks.append(NoteBlock(key: secKey, title: secTitle))
                    } else if !blocks.isEmpty {
                        let allowBare = preferBare || line.box.minX <= leftMargin + 0.045
                        if let site = anchor(line, in: col, allowRaised: true, allowBare: allowBare) {
                            blocks[blocks.count - 1].sites.append((lp.page, site))
                        }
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

    private static func notesHeading(_ text: String, chapters: [Chapter]) -> (SectionKey, String)? {
        var cleaned = text.lowercased().trimmingCharacters(in: .whitespaces)
        // Strip leading "Notes to/for/on " and trailing "(pp. 12-45)" page spans.
        cleaned = cleaned.replacing(#/^notes\s+(?:to|for|on)\s+/#, with: "")
        cleaned = cleaned.replacing(#/\s*\(?\s*p{1,2}\.?\s*[0-9]+(?:\s*[-–—]\s*[0-9]+)?\s*\)?$/#, with: "")
        if let (key, title) = sectionHeading(cleaned) {
            return (key, title)
        }
        // Bare numbered heading ("1. Early History") matching a body chapter title.
        if let match = cleaned.wholeMatch(of: #/([1-9][0-9]?)\.\s+(.+)/#), let number = Int(match.1) {
            let title = titleKey(String(match.2))
            if title.split(separator: " ").count >= 2,
               chapters.contains(where: { $0.key == .numbered(number) && titleTokenSimilarity($0.title, title) >= 0.5 }) {
                return (.numbered(number), title)
            }
        }
        // Title-only backmatter heading matching a detected body chapter title.
        let keyTitle = titleKey(cleaned)
        if keyTitle.split(separator: " ").count >= 2,
           let matched = chapters.first(where: { !$0.title.isEmpty && titleTokenSimilarity($0.title, keyTitle) >= 0.6 }) {
            return (matched.key, keyTitle)
        }
        return nil
    }

    private static func sectionHeading(_ text: String) -> (SectionKey, String)? {
        let key = titleKey(text)
        // Numbered chapters: Chapter / Ch. / Chap. / Chapitre / Kapitel
        if let match = key.wholeMatch(of: #/(?:chapter|chap|ch|chapitre|kapitel)\s+([a-z]+|[1-9][0-9]?)(?:\s+(.+))?/#),
           let number = chapterNumber(String(match.1)) {
            return (.numbered(number), match.2.map(String.init) ?? "")
        }
        // Named front/back sections
        let namedKeys = ["introduction", "prologue", "preface", "conclusion", "epilogue", "afterword", "postscript"]
        for name in namedKeys {
            if key == name { return (.named(name), "") }
            if key.hasPrefix(name + " ") {
                return (.named(name), String(key.dropFirst(name.count + 1)))
            }
        }
        // Appendix [A-Z / 1-9]
        if let match = key.wholeMatch(of: #/appendix(?:\s+([a-z]|[1-9][0-9]?))?(?:\s+(.+))?/#) {
            let id = match.1.map(String.init) ?? ""
            return (.appendix(id), match.2.map(String.init) ?? "")
        }
        return nil
    }

    private static func bareChapterOpener(_ text: String) -> Int? {
        let key = titleKey(text)
        guard !key.contains(" ") else { return nil }
        return chapterNumber(key)
    }

    private static func chapterNumber(_ s: String) -> Int? {
        if let n = Int(s), (1...99).contains(n) { return n }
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

    /// `preferring` settles a disagreement between the line's text label and a raised label at its start: when
    /// exactly one of the two is a body marker above (W52.proc-note-link-def-and-router: Vision drops a leading
    /// digit, "6 Mathematically" under a raised 26, or misreads the raised one, 24 over "28 With"), that one wins.
    private static func anchor(_ line: Line, in page: Page, allowRaised: Bool, allowBare: Bool = false,
                               preferring: Set<Label>? = nil) -> Site? {
        let text = line.text.trimmingCharacters(in: .whitespaces)
        func resolved(_ label: Label) -> Site? {
            guard allowRaised, let raised = raisedLabel(for: line, in: page), raised.label != label else {
                return Site(label: label, box: line.box)
            }
            guard let preferring else { return nil }
            // One reading cut short of the other ("2" raised over "25 Derek"): the longer one, if it is marked above.
            let (a, b) = (label.value, raised.label.value)
            if label.number != nil, raised.label.number != nil, a.hasPrefix(b) || a.hasSuffix(b) || b.hasPrefix(a) || b.hasSuffix(a) {
                let longer = a.count > b.count ? label : raised.label
                guard preferring.contains(longer) else { return nil }
                return longer == label ? Site(label: label, box: line.box) : Site(label: raised.label, box: line.box.union(raised.box))
            }
            guard preferring.contains(label) != preferring.contains(raised.label) else { return nil }
            return preferring.contains(label) ? Site(label: label, box: line.box)
                : Site(label: raised.label, box: line.box.union(raised.box))
        }
        // W49.proc-endnote-neon-fixes (A3): tolerate missing space after "."/")" ("18.SE") and ":" separator ("18: Smith").
        if let match = text.prefixMatch(of: #/([1-9][0-9]{0,2})[.)]\s*\S|([1-9][0-9]{0,2}):\s+\S|([*†‡§])\s*\S/#),
           let label = Label(match.1 ?? match.2 ?? match.3 ?? "") {
            return resolved(label)
        }
        if allowBare {
            if let match = text.prefixMatch(of: #/([1-9][0-9]{0,2})\s+[\p{L}"'“‘(\[]/#),
               let label = Label(match.1) {
                return resolved(label)
            }
        }
        guard allowRaised, let raised = raisedLabel(for: line, in: page) else { return nil }
        // A raised number over a line that starts with a different bare number is the same disagreement.
        if preferring != nil, let match = text.prefixMatch(of: #/([1-9][0-9]{0,2})\s+[\p{L}"'“‘(\[]/#),
           let label = Label(match.1), label != raised.label, let settled = resolved(label) {
            return settled
        }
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
