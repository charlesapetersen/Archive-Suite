// Benchmark driver for W52.place-print-vision-hybrid. Build with VisionOCRKit's sources.

import Foundation

/// Fits supplemental runs in the whitespace around Vision's existing lines.
enum GapPlacement {
    private typealias Box = SearchableWriter.BoundingBox
    private typealias Observation = SearchableWriter.Observation

    static func supplement(_ lines: [SearchableWriter.Observation], from words: [String],
                           nearest: Bool) -> [SearchableWriter.Observation] {
        guard !lines.isEmpty, !words.isEmpty,
              lines.allSatisfy({ ($0.quarterTurns ?? 0).isMultiple(of: 4) && $0.region == nil }) else {
            return []
        }
        let model = words.map { String(Recogniser.alignmentKey($0)) }
        var locations: [String: [Int]] = [:]
        for (row, line) in lines.enumerated() {
            for word in line.text.split(whereSeparator: \.isWhitespace) {
                let key = String(Recogniser.alignmentKey(String(word)))
                if !key.isEmpty { locations[key, default: []].append(row) }
            }
        }
        // A shared vocabulary gives evidence on pages where columns came back in a different order.
        let readingKeys = Set(model.filter { $0.count >= 4 })
        let visionKeys = Set(locations.keys.filter { $0.count >= 4 })
        let shared = readingKeys.intersection(visionKeys).count
        guard shared >= 4, 2 * shared >= min(readingKeys.count, visionKeys.count) else { return [] }

        let boxes = lines.map(\.boundingBox)
        guard boxes.allSatisfy({ [$0.x, $0.y, $0.width, $0.height].allSatisfy(\.isFinite) }) else { return [] }
        let heights = boxes.map(\.height).filter { $0 > 0 }.sorted()
        guard !heights.isEmpty else { return [] }
        let height = heights[heights.count / 2]
        let clearance = height * 0.30
        let covered = boxes.map { ($0.y - clearance, $0.y + $0.height + clearance) }.sorted { $0.0 < $1.0 }
        var gaps: [Range<Double>] = []
        var bottom = 0.0
        for (top, end) in covered {
            if min(1, top) - bottom >= height { gaps.append(bottom..<min(1, top)) }
            bottom = max(bottom, end)
        }
        if 1 - bottom >= height { gaps.append(bottom..<1) }
        guard !gaps.isEmpty else { return [] }

        let missing = model.map { !$0.isEmpty && locations[$0] == nil }
        let anchors: [Int?] = model.map { key in
            guard key.count >= 3, let hits = locations[key], hits.count == 1 else { return nil }
            return hits[0]
        }
        var groups = [[String]](repeating: [], count: gaps.count)
        var leftAnchor: Int?
        var start = 0
        while start < words.count {
            guard missing[start] else {
                if let line = anchors[start] { leftAnchor = line }
                start += 1
                continue
            }
            var end = start + 1
            while end < words.count, missing[end] { end += 1 }
            let span = start..<end
            start = end
            let rightAnchor = anchors[end...].prefix(10).compactMap { $0 }.first
            let left = leftAnchor.map { boxes[$0] }
            let right = rightAnchor.map { boxes[$0] }
            guard left != nil || right != nil else { continue }
            let lower = left.map { $0.y + $0.height } ?? 0
            let upper = right?.y ?? 1
            let target = (lower + upper) / 2
            let possible = gaps.indices.filter { nearest || (lower <= gaps[$0].upperBound && gaps[$0].lowerBound <= upper && lower <= upper) }
            guard let best = possible.min(by: { distance(from: target, to: gaps[$0]) < distance(from: target, to: gaps[$1]) }) else { continue }
            groups[best].append(contentsOf: words[span])
        }

        let pageLeft = max(0, boxes.map(\.x).min() ?? 0)
        let pageRight = min(1, boxes.map { $0.x + $0.width }.max() ?? 1)
        return zip(gaps, groups).flatMap { gap, tokens -> [Observation] in
            guard !tokens.isEmpty, pageRight > pageLeft else { return [] }
            let depth = gap.upperBound - gap.lowerBound
            let rows = max(1, min(Int(depth / height), (tokens.count + 9) / 10))
            let pitch = depth / Double(rows)
            return (0..<rows).map { row in
                let from = row * tokens.count / rows
                let to = (row + 1) * tokens.count / rows
                return Observation(boundingBox: Box(x: pageLeft, y: gap.lowerBound + (Double(row) + 0.15) * pitch,
                                                    width: pageRight - pageLeft, height: height * 0.55),
                                   text: tokens[from..<to].joined(separator: " "), confidence: 0)
            }
        }
    }

    private static func distance(from y: Double, to gap: Range<Double>) -> Double {
        max(0, gap.lowerBound - y, y - gap.upperBound)
    }

    /// When a whole block is missing and the two adjacent lines agree with the
    /// reading, keep the intervening passage intact, including repeated words.
    static func interpolateBlocks(_ lines: [SearchableWriter.Observation], from words: [String])
        -> [SearchableWriter.Observation] {
        guard !words.isEmpty, lines.count >= 2 else { return [] }
        let keys = words.map { String(Recogniser.alignmentKey($0)) }
        var occurrences: [String: [Int]] = [:]
        for (i, key) in keys.enumerated() where key.count >= 4 {
            occurrences[key, default: []].append(i)
        }
        let rows = lines.sorted { $0.boundingBox.y < $1.boundingBox.y }
        let heights = rows.map(\.boundingBox.height).filter { $0.isFinite && $0 > 0 }.sorted()
        guard !heights.isEmpty else { return [] }
        let height = heights[heights.count / 2]
        let ranges = rows.map { row -> Range<Int>? in
            let words = row.text.split(whereSeparator: \.isWhitespace)
            let matches = words.enumerated().compactMap { i, word -> (Int, Int)? in
                let key = String(Recogniser.alignmentKey(String(word)))
                guard let indices = occurrences[key], indices.count == 1 else { return nil }
                return (i, indices[0])
            }
            guard matches.count >= 2, let first = matches.first, let last = matches.last,
                  zip(matches, matches.dropFirst()).allSatisfy({ $0.1.1 > $0.0.1 }),
                  abs((last.1 - first.1) - (last.0 - first.0)) <= 2 else { return nil }
            return max(0, first.1 - first.0)..<min(keys.count, last.1 + words.count - last.0)
        }

        var reconstructed: [Observation] = []
        var coveredBottom = 0.0
        var usedThrough = 0
        for i in rows.indices.dropLast() {
            let before = rows[i].boundingBox, after = rows[i + 1].boundingBox
            coveredBottom = max(coveredBottom, before.y + before.height)
            let gap = after.y - coveredBottom
            let overlap = min(before.x + before.width, after.x + after.width) - max(before.x, after.x)
            guard gap >= 1.5 * height, overlap >= 0.5 * min(before.width, after.width),
                  let first = ranges[i]?.upperBound, let last = ranges[i + 1]?.lowerBound,
                  first >= usedThrough, first < last else { continue }
            let x = max(0, min(before.x, after.x))
            let maxX = min(1, max(before.x + before.width, after.x + after.width))
            let depth = gap - height
            let rowCount = max(1, min(last - first, Int((depth / (1.5 * height)).rounded())))
            let pitch = depth / Double(rowCount)
            guard maxX > x else { continue }
            for row in 0..<rowCount {
                let start = first + row * (last - first) / rowCount
                let end = first + (row + 1) * (last - first) / rowCount
                let box = Box(x: x, y: coveredBottom + 0.5 * height + Double(row) * pitch,
                              width: maxX - x, height: min(height, pitch))
                reconstructed.append(Observation(boundingBox: box, text: words[start..<end].joined(separator: " "),
                                                 confidence: 0))
            }
            usedThrough = last
        }
        return reconstructed
    }
}

struct Job: Decodable {
    struct Line: Decodable { let text: String; let box: [Double] }
    let id: String
    let aspect: Double
    let reading: String
    let lines: [Line]
}

let args = CommandLine.arguments
guard args.count == 3, let data = FileManager.default.contents(atPath: args[1]),
      let jobs = try? JSONDecoder().decode([Job].self, from: data) else {
    FileHandle.standardError.write("usage: place_print_vision_hybrid <jobs.json> <out.json>\n".data(using: .utf8)!)
    exit(2)
}
var out: [[String: Any]] = []
for job in jobs {
    let obs = job.lines.compactMap { l -> SearchableWriter.Observation? in
        guard l.box.count == 4, l.box[2] > 0, l.box[3] > 0 else { return nil }
        return SearchableWriter.Observation(
            boundingBox: .init(x: l.box[0], y: l.box[1], width: l.box[2], height: l.box[3]),
            text: l.text, confidence: 1)
    }
    let words = Recogniser.modelWords(job.reading)
    let aligned = Recogniser.alignedReading(of: obs, from: words, aspect: job.aspect)
    func jsonify(_ xs: [SearchableWriter.Observation]) -> [[String: Any]] {
        xs.map { o in ["text": o.text, "box": [o.boundingBox.x, o.boundingBox.y, o.boundingBox.width, o.boundingBox.height]] }
    }
    out.append(["id": job.id,
                "bracketed": jsonify(GapPlacement.supplement(aligned, from: words, nearest: false)),
                "nearest": jsonify(GapPlacement.supplement(aligned, from: words, nearest: true)),
                "interpolated": jsonify(GapPlacement.interpolateBlocks(aligned, from: words)),
                "lines": jsonify(aligned)])
}
try JSONSerialization.data(withJSONObject: out).write(to: URL(fileURLWithPath: args[2]))
print("{\"jobs\": \(jobs.count)}")
