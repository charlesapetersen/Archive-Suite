import CoreGraphics
import Foundation
import Vision

/// Local evidence for printed note references. Rectangles are normalized in reading orientation, with a top-left origin.
enum PrintedNoteLinks {
    struct Label: Hashable {
        let value: String

        init?(_ text: Substring) {
            let s = String(text).precomposedStringWithCompatibilityMapping
            if let n = Int(s), (1...999).contains(n), String(n) == s {
                value = s
            } else if ["*", "†", "‡", "§"].contains(s) {
                value = s
            } else {
                return nil
            }
        }

        var number: Int? { Int(value) }
    }

    struct Site {
        let label: Label
        let box: CGRect
    }

    struct Line {
        let text: String
        let box: CGRect
    }

    struct Page {
        let index: Int
        let lines: [Line]
        let markers: [Site]
        let raisedLabels: [Site]
        let toPDF: CGAffineTransform
        var rules: [CGFloat] = []

        var isSingleColumn: Bool {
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

    struct Link {
        let source: Int
        let marker: CGRect
        let target: Int
        let note: CGRect
    }

    /// Accurate Vision reads headings and note text. Fast Vision alone locates individual characters.
    /// A word-sized box from the accurate request cannot establish that a digit was printed above the line.
    static func read(_ page: CGPDFPage, index: Int) throws -> Page? {
        let crop = page.getBoxRect(.cropBox)
        let turned = page.rotationAngle % 180 != 0
        let size = turned ? CGSize(width: crop.height, height: crop.width) : crop.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        let scale = min(300.0 / 72.0, 3600 / max(size.width, size.height))
        let width = max(1, Int((size.width * scale).rounded())), height = max(1, Int((size.height * scale).rounded()))
        let bitmap = CGRect(x: 0, y: 0, width: width, height: height)
        // Quartz centers a smaller page without enlarging it. Orient the crop in PDF points
        // first, then scale explicitly so Vision sees the scan at the planned density.
        let inPoints = page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size),
                                                rotate: 0, preserveAspectRatio: true)
        let draw = inPoints.concatenating(CGAffineTransform(scaleX: CGFloat(width) / size.width,
                                                            y: CGFloat(height) / size.height))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            return nil
        }
        context.saveGState()
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bitmap)
        context.restoreGState()
        context.concatenate(draw)
        context.clip(to: crop)
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { return nil }
        let normalized = CGAffineTransform(a: CGFloat(width), b: 0, c: 0, d: -CGFloat(height), tx: 0, ty: CGFloat(height))
        return try read(image, index: index, toPDF: normalized.concatenating(draw.inverted()))
    }

    static func read(_ image: CGImage, index: Int, toPDF: CGAffineTransform = .identity) throws -> Page {
        func observations(_ mode: VNRequestTextRecognitionLevel) throws -> [VNRecognizedTextObservation] {
            try Task.checkCancellation()
            let request = VNRecognizeTextRequest()
            request.revision = VNRecognizeTextRequestRevision3
            request.recognitionLevel = mode
            request.automaticallyDetectsLanguage = true
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: image).perform([request])
            return request.results ?? []
        }

        let lines = try observations(.accurate).compactMap { observation -> Line? in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            let box = readingBox(observation.boundingBox)
            guard box.width > 0, box.height > 0 else { return nil }
            return Line(text: text, box: box)
        }.sorted { precedes($0.box, $1.box) }
        guard !lines.isEmpty else { return Page(index: index, lines: [], markers: [], raisedLabels: [], toPDF: toPDF) }

        var body: [Site] = []
        var leading: [Site] = []
        for observation in try observations(.fast) {
            guard let candidate = observation.topCandidates(1).first,
                  observation.confidence >= 0.2,
                  observation.topRight.x > observation.topLeft.x,
                  abs(observation.topRight.y - observation.topLeft.y) < observation.boundingBox.height * 0.5 else { continue }
            let text = candidate.string
            let line = readingBox(observation.boundingBox)
            guard line.minY > 0.045, line.maxY < 0.96 else { continue }
            // A digit must terminate a token. Splitting a mangled word like "an2lysis" can create
            // a convincing small box over an ordinary letter, particularly in deteriorated scans.
            for match in text.matches(of: #/[0-9¹²³⁴⁵⁶⁷⁸⁹⁰]+|[*†‡§]/#) {
                let following = text[match.range.upperBound...].first
                guard let label = Label(match.output), following?.isLetter != true, following?.isNumber != true,
                      let hit = try? candidate.boundingBox(for: match.range)?.boundingBox else { continue }
                let box = readingBox(hit)
                guard box.width > 0, box.height > 0, box.height <= 0.65 * line.height,
                      box.maxY <= line.minY + 0.65 * line.height else { continue }
                let prefix = text[..<match.range.lowerBound]
                if prefix.isEmpty {
                    if following?.isWhitespace == true {
                        leading.append(Site(label: label, box: box))
                    }
                } else if let neighbor = prefix.lastIndex(where: { !$0.isWhitespace }),
                          !prefix[neighbor].isNumber,
                          !prefix[neighbor].isLetter || prefix[...neighbor].reversed().prefix(while: \.isLetter).count >= 4,
                          prefix.contains(where: \.isLetter),
                          let host = try? candidate.boundingBox(for: neighbor..<text.index(after: neighbor))?.boundingBox,
                          hit.minX - host.maxX < hit.width * 1.5 {
                    body.append(Site(label: label, box: box))
                }
            }
        }
        // Group by the accurate line before sorting horizontally: a second marker on the same
        // printed line can sit a few pixels higher even when it comes later in reading order.
        func row(_ site: Site) -> Int {
            lines.firstIndex { $0.box.insetBy(dx: -0.01, dy: -0.005).contains(
                CGPoint(x: site.box.midX, y: site.box.midY)) } ?? lines.count
        }
        let located = body.map { (site: $0, row: row($0)) }.filter { $0.row < lines.count }
        let markers = located.sorted { $0.row != $1.row ? $0.row < $1.row : $0.site.box.minX < $1.site.box.minX }.map(\.site)
        return Page(index: index, lines: lines, markers: markers, raisedLabels: leading, toPDF: toPDF,
                    rules: body.isEmpty ? [] : separatorRows(in: image))
    }

    /// A thin printed rule can be the only break when the preceding page's note continues
    /// beneath it. Require a long continuous stroke, with white space above and below.
    private static func separatorRows(in image: CGImage) -> [CGFloat] {
        let width = min(image.width, 1000)
        let height = max(1, min(1800, image.height * width / image.width))
        guard width >= 64, height >= 30,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        context.setFillColor(gray: 1, alpha: 1)
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.fill(rect)
        context.draw(image, in: rect)
        let stride = context.bytesPerRow
        var rows: [CGFloat] = []
        for y in (height * 34 / 100)..<min(height - 3, height * 94 / 100) {
            var start = 0
            let row = data + y * stride
            for x in width / 20..<width * 19 / 20 {
                if row[x] < 155 {
                    if start == 0 { start = x }
                } else if start != 0 {
                    let length = x - start
                    if length >= width * 6 / 100, length <= width * 85 / 100,
                       (start..<x).filter({ row[$0 - 3 * stride] > 205 && row[$0 + 3 * stride] > 205 }).count * 4 >= length * 3 {
                        let ratio = CGFloat(y) / CGFloat(height)
                        if rows.last.map({ ratio - $0 > 0.006 }) ?? true { rows.append(ratio) }
                        break
                    }
                    start = 0
                }
            }
        }
        return rows
    }

    private static func readingBox(_ box: CGRect) -> CGRect {
        CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }

    private static func precedes(_ a: CGRect, _ b: CGRect) -> Bool {
        a.minY != b.minY ? a.minY < b.minY : a.minX < b.minX
    }

    /// `unread` names the scan pages whose evidence is missing. An incomplete read links no endnotes,
    /// and the backmatter it can still see withholds the lower-page matches a complete read would refuse.
    static func find(in pages: [Page], unread: Set<Int> = []) -> [Link] {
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

    private static func footnotes(in page: Page) -> [(Site, Site)] {
        guard page.isSingleColumn, !page.markers.isEmpty, let i = footnoteStart(in: page) else { return [] }
        let body = page.markers.filter { $0.box.maxY < page.lines[i].box.minY }
        let notes = localAnchors(in: page, from: i)
        guard orderedUnique(notes), !body.isEmpty else { return [] }
        let anchors = Dictionary(uniqueKeysWithValues: notes.map { ($0.label, $0) })
        let matched = body.compactMap { marker -> (Site, Site)? in
            anchors[marker.label].map { (marker, $0) }
        }
        // Accept a partial page only when at least half the recovered candidates have a unique note.
        return matched.count * 2 >= body.count && orderedUnique(matched.map(\.0)) ? matched : []
    }

    private static func localAnchors(in page: Page, from index: Int) -> [Site] {
        page.lines[index...].filter { $0.box.minY < 0.96 }.compactMap { anchor($0, in: page, allowRaised: true) }
    }

    private static func footnoteStart(in page: Page) -> Int? {
        guard let height = medianHeight(page.lines.filter { $0.box.midY > 0.1 && $0.box.midY < 0.55 }) else { return nil }
        let ruled = page.rules.compactMap { y -> Int? in
            guard let i = page.lines.firstIndex(where: { $0.box.midY > y }), i > 0,
                  abs(page.lines[i].box.minY - y) < height * 1.6,
                  page.markers.contains(where: { $0.box.maxY < y }) else { return nil }
            let labels = localAnchors(in: page, from: i)
            return labels.count >= 2 && orderedUnique(labels) ? i : nil
        }
        if !ruled.isEmpty { return Set(ruled).count == 1 ? ruled.first : nil }
        return page.lines.indices.dropFirst().first { i in
            let line = page.lines[i]
            let gap = line.box.minY - page.lines[i - 1].box.maxY
            guard line.box.minY >= 0.55, line.box.minY < 0.95,
                  anchor(line, in: page, allowRaised: true) != nil else { return false }
            // A gap alone also precedes an ordinary numbered list.
            return (gap >= height * 0.3 && raisedLabel(for: line, in: page) != nil) ||
                (gap >= height * 0.45 && line.box.height <= height * 0.92)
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
        let openers = pages.indices.dropFirst(max(1, pages.count / 2)).compactMap { i -> (Int, Int)? in
            let lines = pages[i].lines
            let hits = lines.indices.filter {
                let line = lines[$0]
                return (0.08...0.55).contains(line.box.minY) &&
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
        let blocks = noteBlocks(in: pages, start: start, firstLine: firstLine, chapters: chapters)
        var result = Endnotes(startsAtPage: pages[start].index)
        guard !chapters.isEmpty, chapters.map(\.number) == blocks.map(\.chapter),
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
            guard chapterPages.allSatisfy(\.isSingleColumn), notes.count >= 2,
                  notes.first?.1.label.number == 1, orderedUnique(notes.map(\.1)),
                  let maximum = notes.last?.1.label.number else { continue }
            let markers = chapterPages.flatMap { page -> [(Page, Site)] in
                let cutoff = footnoteStart(in: page).map { page.lines[$0].box.minY } ?? 1
                return page.markers.filter { $0.label.number != nil && $0.box.maxY < cutoff }.map { (page, $0) }
            }
            guard orderedUnique(markers.map(\.1)), (markers.last?.1.label.number ?? Int.max) <= maximum else { continue }
            let targets = Dictionary(uniqueKeysWithValues: notes.map { ($0.1.label, $0) })
            let matched = markers.filter { targets[$0.1.label] != nil }
            // Both the printed chapter boundaries and the sequences must agree. Leave a chapter
            // alone when recognition was too sparse to establish that its numbering lines up.
            if matched.count >= 2, matched.count * 20 >= markers.count * 17, matched.count * 2 >= notes.count {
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

    private static func noteBlocks(in pages: [Page], start: Int, firstLine: Int, chapters: [Chapter]) -> [NoteBlock] {
        var blocks: [NoteBlock] = []
        for i in start..<pages.count {
            let page = pages[i]
            guard page.isSingleColumn else { return [] }
            for j in page.lines.indices.dropFirst(i == start ? firstLine + 1 : 0) {
                let line = page.lines[j]
                guard (0.10...0.96).contains(line.box.midY) else { continue }
                if ["bibliography", "references", "works cited", "index"].contains(titleKey(line.text)),
                   isolated(j, in: page.lines) { return blocks }
                if isolated(j, in: page.lines),
                   let chapter = notesHeading(line.text, chapters: chapters) {
                    blocks.append(NoteBlock(chapter: chapter))
                } else if !blocks.isEmpty, let site = anchor(line, in: page, allowRaised: false) {
                    blocks[blocks.count - 1].sites.append((page, site))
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

    private static func anchor(_ line: Line, in page: Page, allowRaised: Bool) -> Site? {
        let text = line.text.trimmingCharacters(in: .whitespaces)
        if let match = text.prefixMatch(of: #/([1-9][0-9]{0,2})[.)]\s+\S|([*†‡§])\s+\S/#),
           let label = Label(match.1 ?? match.2 ?? "") {
            if allowRaised, let raised = raisedLabel(for: line, in: page), raised.label != label { return nil }
            return Site(label: label, box: line.box)
        }
        guard allowRaised, let raised = raisedLabel(for: line, in: page) else { return nil }
        return Site(label: raised.label, box: line.box.union(raised.box))
    }

    private static func orderedUnique(_ sites: [Site]) -> Bool {
        guard Set(sites.map(\.label)).count == sites.count else { return false }
        let numbers = sites.compactMap(\.label.number)
        return zip(numbers, numbers.dropFirst()).allSatisfy { $0 < $1 }
    }

    private static func link(_ marker: Site, _ source: Page, _ note: Site, _ target: Page) -> Link {
        Link(source: source.index, marker: marker.box.applying(source.toPDF),
             target: target.index, note: note.box.applying(target.toPDF))
    }
}
