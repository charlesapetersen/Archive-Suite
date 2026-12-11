// W46.p22-newspaper-outside-lines: the outside lines of a saved newspaper plan, with their Vision text, and the
// crops the app would make if those lines were merged into the nearest region. Build with VisionOCRKit's sources:
//
//   ArchiveProcessor/scripts/segbench/newspaper_outside_lines.sh   (compiles, then runs both page sets)
//
//   newspaper-outside-lines <list.tsv> <out-dir>
//   list: one "id<TAB>image<TAB>plan-dir<TAB>photographed(0|1)" a line; plan-dir is the app's plan dump
//   (NewspaperLayoutTestDriver.dumpPlans: plan.json with the detector's raw regions, region-<i>.png, outside-<n>.png).
//
// The app's own steps, copied from NewspaperPagePlan (ArchiveProcessor/OCR/NewspaperPageReader.swift) because its
// driver is frozen for the Closed Beta: the image load (PageKindClassifier.loadImage), the quad for a photograph,
// pixelBox and the covered-box drop on the SAVED raw regions (so the detector is not run again), TextLayer's Vision
// lines (VisionOCRKit, compiled in), owners, groups and the three-character floor. Every region and outside frame is
// checked against the size of the saved image it should equal; a page whose check fails is reported, not used.
// Writes <out-dir>/<id>/outside.json and merged-<i>.png; reads images only.
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

let padding = 0.004
let maximumOutsideCrops = 32

func loadImage(_ url: URL) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int
    else { return nil }
    let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                 kCGImageSourceCreateThumbnailWithTransform: true,
                                 kCGImageSourceThumbnailMaxPixelSize: max(w, h)]
    return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
}

func size(of url: URL) -> [Int]? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int
    else { return nil }
    return [w, h]
}

func quad(_ image: CGImage) -> CGImage? {
    let request = VNDetectDocumentSegmentationRequest()
    guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil,
          let r = request.results?.first, r.confidence >= 0.5 else { return nil }
    let w = Double(image.width), h = Double(image.height)
    func point(_ p: CGPoint) -> CIVector { CIVector(x: p.x * w, y: p.y * h) }
    let corrected = CIImage(cgImage: image).applyingFilter("CIPerspectiveCorrection", parameters: [
        "inputTopLeft": point(r.topLeft), "inputTopRight": point(r.topRight),
        "inputBottomLeft": point(r.bottomLeft), "inputBottomRight": point(r.bottomRight)])
    guard corrected.extent.width > 0, corrected.extent.height > 0,
          corrected.extent.width * corrected.extent.height <= w * h * 2 else { return nil }
    return CIContext().createCGImage(corrected, from: corrected.extent)
}

func pixelBox(_ box: CGRect, width: Int, height: Int) -> CGRect? {
    var x0 = max(0, ((box.minX - padding) * Double(width)).rounded(.toNearestOrEven))
    var y0 = max(0, ((box.minY - padding) * Double(height)).rounded(.toNearestOrEven))
    var x1 = min(Double(width), ((box.maxX + padding) * Double(width)).rounded(.toNearestOrEven))
    var y1 = min(Double(height), ((box.maxY + padding) * Double(height)).rounded(.toNearestOrEven))
    if x1 - x0 < 32 {
        x0 = max(0, ((x0 + x1) / 2 - 16).rounded(.toNearestOrEven)); x1 = min(Double(width), x0 + 32)
        x0 = max(0, x1 - 32)
    }
    if y1 - y0 < 32 {
        y0 = max(0, ((y0 + y1) / 2 - 16).rounded(.toNearestOrEven)); y1 = min(Double(height), y0 + 32)
        y0 = max(0, y1 - 32)
    }
    guard x1 > x0, y1 > y0 else { return nil }
    return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
}

func unionArea(_ rectangles: [CGRect]) -> Double {
    let boxes = rectangles.filter { !$0.isNull && !$0.isInfinite && $0.width > 0 && $0.height > 0 }
    let xs = Array(Set(boxes.flatMap { [$0.minX, $0.maxX] })).sorted()
    guard xs.count > 1 else { return 0 }
    var area = 0.0
    for i in 1..<xs.count {
        let a = xs[i - 1], b = xs[i]
        let ys = boxes.filter { $0.minX < b && $0.maxX > a }.map { ($0.minY, $0.maxY) }.sorted { $0.0 < $1.0 }
        var top = 0.0, bottom = 0.0, span = 0.0
        for (lo, hi) in ys {
            if lo > bottom { span += bottom - top; top = lo; bottom = hi }
            else { bottom = max(bottom, hi) }
        }
        area += (b - a) * (span + bottom - top)
    }
    return area
}

func owners(of lines: [CGRect], boxes: [CGRect]) -> [Int?] {
    lines.map { line in
        var best: (index: Int, area: Double)?
        for (k, box) in boxes.enumerated() {
            let hit = line.intersection(box)
            guard !hit.isNull, hit.width > 0, hit.height > 0 else { continue }
            let owned = hit.width * hit.height - unionArea(boxes.prefix(k).map { hit.intersection($0) })
            if owned > 1e-9, owned > (best?.area ?? 0) { best = (k, owned) }
        }
        return best?.index
    }
}

func groups(_ lines: [CGRect]) -> [[Int]] {
    var parent = Array(lines.indices)
    func root(_ i: Int) -> Int { var i = i; while parent[i] != i { i = parent[i] }; return i }
    for i in lines.indices {
        for j in lines.indices where j > i {
            let a = lines[i], b = lines[j]
            let gap = max(a.minY, b.minY) - min(a.maxY, b.maxY)
            if min(a.maxX, b.maxX) > max(a.minX, b.minX), gap <= max(a.height, b.height) {
                let (ri, rj) = (root(i), root(j))
                if ri != rj { parent[rj] = ri }
            }
        }
    }
    let grouped = Dictionary(grouping: lines.indices, by: root).values.map { $0.sorted() }
    guard grouped.count <= maximumOutsideCrops else { return lines.isEmpty ? [] : [Array(lines.indices)] }
    func top(_ g: [Int]) -> (Double, Double) { (g.map { lines[$0].minY }.min()!, g.map { lines[$0].minX }.min()!) }
    return grouped.sorted { top($0) < top($1) }
}

func overlaps(_ a: [CGRect], _ b: [CGRect]) -> [CGRect] {
    a.flatMap { r in b.map { r.intersection($0) } }.filter { !$0.isNull && $0.width > 0 && $0.height > 0 }
}

func compose(_ image: CGImage, frame: CGRect, keep: [CGRect], erase: [CGRect], restore: [CGRect],
             trim: [CGRect] = []) -> CGImage? {
    let f = frame.integral
    guard f.width >= 1, f.height >= 1,
          let ctx = CGContext(data: nil, width: Int(f.width), height: Int(f.height), bitsPerComponent: 8,
                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: f.width, height: f.height))
    func local(_ r: CGRect) -> CGRect? {
        let clip = r.intersection(f)
        guard !clip.isNull, clip.width > 0, clip.height > 0 else { return nil }
        return clip
    }
    func place(_ r: CGRect) -> CGRect { CGRect(x: r.minX - f.minX, y: f.maxY - r.maxY, width: r.width, height: r.height) }
    func copy(_ rects: [CGRect]) -> Bool {
        for r in rects.compactMap(local) {
            guard let piece = image.cropping(to: r) else { return false }
            ctx.draw(piece, in: place(r))
        }
        return true
    }
    guard copy(keep) else { return nil }
    for r in erase.compactMap(local) { ctx.fill(place(r)) }
    guard copy(restore) else { return nil }
    for r in trim.compactMap(local) { ctx.fill(place(r)) }
    return ctx.makeImage()
}

func write(_ image: CGImage, to url: URL) -> Bool {
    guard let dst = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        return false
    }
    CGImageDestinationAddImage(dst, image, nil)
    return CGImageDestinationFinalize(dst)
}

/// The rectangle gap between two boxes (0 when they touch or overlap), in page pixels.
func gap(_ a: CGRect, _ b: CGRect) -> Double {
    let dx = max(0, b.minX - a.maxX, a.minX - b.maxX), dy = max(0, b.minY - a.maxY, a.minY - b.maxY)
    return (dx * dx + dy * dy).squareRoot()
}

func rect(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.maxX, r.maxY] }

func page(id: String, image url: URL, plan dir: URL, photographed: Bool, out: URL) -> String {
    guard let data = try? Data(contentsOf: dir.appendingPathComponent("plan.json")),
          let plan = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let regions = plan["regions"] as? [[String: Any]], let names = plan["images"] as? [String],
          let pw = plan["width"] as? Int, let ph = plan["height"] as? Int else { return "FAIL \(id): plan" }
    guard let upright = loadImage(url) else { return "FAIL \(id): image" }
    guard let image = photographed ? quad(upright) : upright else { return "FAIL \(id): quad" }
    guard image.width == pw, image.height == ph else {
        return "FAIL \(id): page \(image.width)x\(image.height), plan \(pw)x\(ph)"
    }
    // The plan's regions are the detector's, in its order (NewspaperLayout.Region; box = x0, y0, x1, y1).
    let ordered = regions.sorted { ($0["order"] as? Int ?? 0) < ($1["order"] as? Int ?? 0) }
    let rawBoxes = ordered.compactMap { r -> CGRect? in
        guard let b = r["box"] as? [Double], b.count == 4 else { return nil }
        return pixelBox(CGRect(x: b[0], y: b[1], width: b[2] - b[0], height: b[3] - b[1]), width: pw, height: ph)
    }
    guard rawBoxes.count == regions.count else { return "FAIL \(id): regions" }
    var boxes: [CGRect] = []
    for box in rawBoxes where unionArea(boxes.map { box.intersection($0) }) < box.width * box.height - 0.5 {
        boxes.append(box)
    }
    let full = CGRect(x: 0, y: 0, width: pw, height: ph)
    let vision = TextLayer.visionLines(of: image)?.lines ?? []
    let lines = vision.map { l in
        CGRect(x: l.box.minX * Double(pw), y: l.box.minY * Double(ph),
               width: l.box.width * Double(pw), height: l.box.height * Double(ph)).integral.intersection(full)
    }
    let own = owners(of: lines, boxes: boxes)
    // Region frames, checked against the saved region-<i>.png.
    var frames: [Int: CGRect] = [:], mismatched: [String] = []
    for (i, box) in boxes.enumerated() {
        let owned = lines.indices.filter { own[$0] == i }.map { lines[$0] }
        frames[i] = owned.reduce(box) { $0.union($1) }.intersection(full)
        let name = "region-\(i).png"
        if names.contains(name), let s = size(of: dir.appendingPathComponent(name)),
           s != [Int(frames[i]!.integral.width), Int(frames[i]!.integral.height)] {
            mismatched.append("\(name) \(Int(frames[i]!.integral.width))x\(Int(frames[i]!.integral.height)) saved \(s[0])x\(s[1])")
        }
    }
    let readRegions = boxes.indices.filter { names.contains("region-\($0).png") }
    let leftover = lines.indices.filter { own[$0] == nil && !lines[$0].isNull && lines[$0].width * lines[$0].height > 0 }
    let margin = padding * Double(max(pw, ph))
    var outside: [[String: Any]] = [], merges: [Int: [Int]] = [:]
    // Named by the group's place before the three-character floor, as the app names them (gaps where it skips).
    let kept = groups(leftover.map { lines[$0] }).enumerated().map { ($0.offset, $0.element.map { leftover[$0] }) }
        .filter { $0.1.reduce(0, { $0 + vision[$1].text.filter { $0.isLetter || $0.isNumber }.count }) >= 3 }
    let groupMembers = Dictionary(uniqueKeysWithValues: kept)
    for (n, members) in kept {
        let held = members.map { lines[$0] }
        let frame = held.dropFirst().reduce(held[0]) { $0.union($1) }.insetBy(dx: -margin, dy: -margin)
            .integral.intersection(full)
        let name = "outside-\(n).png"
        let saved = size(of: dir.appendingPathComponent(name))
        if saved != [Int(frame.width), Int(frame.height)] { mismatched.append(name) }
        let extent = held.dropFirst().reduce(held[0]) { $0.union($1) }
        let nearest = readRegions.min { (gap(extent, boxes[$0]), $0) < (gap(extent, boxes[$1]), $1) }
        if let nearest { merges[nearest, default: []].append(n) }
        outside.append(["n": n, "image": name, "frame": rect(frame), "lines": members.count,
                         "text": members.map { vision[$0].text }.joined(separator: "\n"),
                         "nearest": nearest.map { "region-\($0).png" } ?? NSNull(),
                         "gap_px": nearest.map { gap(extent, boxes[$0]) } ?? NSNull()])
    }
    let fills = names.filter { $0.hasPrefix("outside") }.count
    if fills != kept.count { mismatched.append("outside count \(kept.count) against \(fills) saved") }
    // The merged arm: each nearest region also owns its outside lines, everything else as the app composes it.
    let dest = out.appendingPathComponent(id)
    try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
    var merged: [[String: Any]] = []
    for (i, ns) in merges.sorted(by: { $0.key < $1.key }) {
        let extra = Set(ns.flatMap { groupMembers[$0]! })
        let mine = lines.indices.filter { own[$0] == i || extra.contains($0) }
        let owned = mine.map { lines[$0] }
        let others = lines.indices.filter { !mine.contains($0) }.map { lines[$0] }
        let frame = owned.reduce(boxes[i]) { $0.union($1) }.intersection(full)
        let earlier = lines.indices.filter { own[$0].map { $0 < i } ?? false }.map { lines[$0] }
        guard let crop = compose(image, frame: frame, keep: [boxes[i]], erase: Array(boxes.prefix(i)) + others,
                                 restore: owned, trim: overlaps(owned, earlier)) else { return "FAIL \(id): compose" }
        let name = "merged-\(i).png"
        guard write(crop, to: dest.appendingPathComponent(name)) else { return "FAIL \(id): write" }
        merged.append(["region": "region-\(i).png", "image": name, "outside": ns.map { "outside-\($0).png" },
                       "size": [crop.width, crop.height]])
    }
    let record: [String: Any] = ["id": id, "photographed": photographed, "width": pw, "height": ph,
                                 "vision_lines": vision.count, "plan_vision_lines": plan["vision_lines"] ?? NSNull(),
                                 "boxes": boxes.count, "outside": outside, "merged": merged,
                                 "mismatched": mismatched]
    guard let json = try? JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys]),
          (try? json.write(to: dest.appendingPathComponent("outside.json"))) != nil else { return "FAIL \(id): json" }
    return (mismatched.isEmpty ? "OK" : "MISMATCH") + " \(id): \(kept.count) outside groups, \(merged.count) merged regions, "
        + "\(vision.count) Vision lines (plan \(plan["vision_lines"] ?? "?"))"
        + (mismatched.isEmpty ? "" : " — " + mismatched.joined(separator: ", "))
}

let args = CommandLine.arguments
guard args.count == 3, let list = try? String(contentsOfFile: args[1], encoding: .utf8) else {
    FileHandle.standardError.write("usage: newspaper-outside-lines <list.tsv> <out-dir>\n".data(using: .utf8)!)
    exit(2)
}
let out = URL(fileURLWithPath: args[2])
var failed = false
let done = DispatchSemaphore(value: 0)
// TextLayer.visionLines must run off the main thread.
Thread.detachNewThread {
    for line in list.split(separator: "\n") where !line.isEmpty {
        let p = line.split(separator: "\t").map(String.init)
        guard p.count == 4 else { print("FAIL bad line \(line)"); failed = true; continue }
        let result = page(id: p[0], image: URL(fileURLWithPath: p[1]), plan: URL(fileURLWithPath: p[2]),
                          photographed: p[3] == "1", out: out)
        if !result.hasPrefix("OK") { failed = true }
        print(result); fflush(stdout)
    }
    done.signal()
}
done.wait()
exit(failed ? 1 : 0)
