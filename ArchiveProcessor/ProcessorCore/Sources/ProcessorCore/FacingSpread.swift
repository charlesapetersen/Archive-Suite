import ArchiveCore
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A conservative straight cut for an open book. The local shadow comparison across bands is
/// inspired by Zhnivo's MIT-licensed spread-gutter-locator. Page-edge and ink checks are separate.
public enum FacingSpread {
    public enum Order: String, CaseIterable, Codable, Sendable {
        case leftToRight, rightToLeft

        public var title: String { self == .leftToRight ? "Left to right" : "Right to left" }
        public var first: PreservationCopy.FacingPage.Side { self == .leftToRight ? .left : .right }
    }

    public typealias Crop = PreservationCopy.FacingPage

    public static func orientedImage(_ bytes: Data, quarterTurns: Int) -> CGImage? {
        guard (0..<4).contains(quarterTurns),
              let source = CGImageSourceCreateWithData(bytes as CFData, nil), CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (2...12_000).contains(width), (2...12_000).contains(height), width * height <= 64_000_000,
              (properties[kCGImagePropertyDepth] as? Int ?? 8) <= 8,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: max(width, height)
              ] as CFDictionary) else { return nil }
        guard image.bitsPerComponent == 8 else { return nil }
        guard quarterTurns != 0 else { return image }
        let swaps = quarterTurns % 2 == 1
        let w = swaps ? image.height : image.width
        let h = swaps ? image.width : image.height
        guard let canvas = colorCanvas(width: w, height: h, image: image) else { return nil }
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: w, height: h))
        canvas.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
        canvas.rotate(by: -.pi / 2 * CGFloat(quarterTurns))
        canvas.interpolationQuality = .none
        canvas.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2,
                                     width: CGFloat(image.width), height: CGFloat(image.height)))
        return canvas.makeImage()
    }

    private static func colorCanvas(width: Int, height: Int, image: CGImage) -> CGContext? {
        let info = CGImageAlphaInfo.noneSkipLast.rawValue
        if let space = image.colorSpace, space.model == .rgb,
           let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: info) { return canvas }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                         bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)
    }

    /// A stepped mask assigns every source pixel to exactly one page, without antialiasing across the cut.
    public static func render(_ image: CGImage, crop: Crop) -> CGImage? {
        guard crop.isValid, image.width == crop.width, image.height == crop.height else { return nil }
        let left = crop.side == .left
        let origin = left ? 0 : min(crop.top, crop.bottom)
        let width = left ? max(crop.top, crop.bottom) : image.width - origin
        if crop.top == crop.bottom {
            return image.cropping(to: CGRect(x: origin, y: 0, width: width, height: image.height))
        }
        guard let canvas = colorCanvas(width: width, height: image.height, image: image) else { return nil }
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: image.height))
        let mask = CGMutablePath()
        for y in 0..<image.height {
            let seam = boundary(at: y, crop: crop) - origin
            mask.addRect(CGRect(x: left ? 0 : seam, y: image.height - y - 1,
                                width: left ? seam : width - seam, height: 1))
        }
        canvas.setShouldAntialias(false)
        canvas.interpolationQuality = .none
        canvas.addPath(mask)
        canvas.clip()
        canvas.draw(image, in: CGRect(x: -origin, y: 0, width: image.width, height: image.height))
        return canvas.makeImage()
    }

    public static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(writer, image, nil)
        return CGImageDestinationFinalize(writer) ? data as Data : nil
    }

    private static func boundary(at row: Int, crop: Crop) -> Int {
        Int((Double(crop.top) + Double(crop.bottom - crop.top) * (Double(row) + 0.5) / Double(crop.height)).rounded())
    }

    public static func detect(in image: CGImage, quarterTurns: Int, order: Order) -> Crop? {
        guard image.width >= 480, image.height >= 320,
              (1.13...2.35).contains(Double(image.width) / Double(image.height)) else { return nil }
        let w = 480
        let h = image.height * w / image.width
        guard let preview = Gray(image, width: w, height: h) else { return nil }
        let edges = preview.edges()
        let bands = (0..<9).map { h * (20 + $0 * 7) / 100 }
        // Keep the shadow test local to the proposed line in every band. Slopes are total pixel
        // displacement from the top to the bottom, projected into the preview.
        var candidates: [(top: Int, bottom: Int, score: Double, shadow: Bool)] = []
        for center in stride(from: w * 33 / 100, through: w * 67 / 100, by: 2) {
            for slope in stride(from: -w / 7, through: w / 7, by: 3) {
                let top = center - slope / 2
                let bottom = top + slope
                guard let page = edges.binding(top: top, bottom: bottom, height: h) else { continue }
                let contrast = bands.map { y -> Double in
                    let x = top + slope * y / h
                    let seam = preview.mean(x: x, y: y, radiusX: 2, radiusY: 3)
                    let left = preview.mean(x: x - 12, y: y, radiusX: 4, radiusY: 3)
                    let right = preview.mean(x: x + 12, y: y, radiusX: 4, radiusY: 3)
                    return min(left, right) - seam
                }
                let sorted = contrast.sorted()
                let shadow = sorted[1] >= 7 && sorted[4] >= 13 && (page.notch >= 1 || page.support >= 6)
                let pale = page.notch >= 9 && sorted[2] >= -10 && sorted[6] <= 14
                    && preview.paleCorridor(top: top, slope: slope, rows: bands)
                guard shadow || pale else { continue }
                let score = Double(page.support) + (shadow ? min(30, sorted[4]) : 0)
                candidates.append((top, bottom, score, shadow))
            }
        }
        guard let best = candidates.max(by: { $0.score < $1.score }),
              !candidates.contains(where: {
                  max(abs($0.top - best.top), abs($0.bottom - best.bottom)) > 12 && $0.score >= best.score - 3
              }) else { return nil }
        let crop = Crop(width: image.width, height: image.height, quarterTurns: quarterTurns,
                        top: best.top * image.width / w, bottom: best.bottom * image.width / w, side: order.first)
        guard let bounds = edges.binding(top: best.top, bottom: best.bottom, height: h),
              (!best.shadow || preview.followsShadow(top: best.top, bottom: best.bottom,
                                                     head: bounds.head, foot: bounds.foot)),
              crop.isValid, avoidsInk(image, crop: crop, verifiedShadow: best.shadow && bounds.notch >= 1,
                                      rows: (bounds.head * image.height / h)..<(bounds.foot * image.height / h))
        else { return nil }
        return crop
    }

    // Full resolution. Compare each corridor pixel to its own column above and below, so the
    // continuous fold shadow survives but a crossing stroke or a patch of an illustration vetoes.
    internal static func avoidsInk(_ image: CGImage, crop: Crop, verifiedShadow: Bool, rows: Range<Int>) -> Bool {
        let guardWidth = max(5, image.width / 180)
        let origin = min(crop.top, crop.bottom) - guardWidth
        let width = abs(crop.top - crop.bottom) + 2 * guardWidth + 1
        guard let area = image.cropping(to: CGRect(x: origin, y: 0, width: width, height: image.height)),
              let gray = Gray(area, width: width, height: image.height) else { return false }
        let radius = max(4, image.height / 160)
        let fineRadius = max(2, image.width / 1500)
        var streaks = [Int](repeating: 0, count: 2 * guardWidth + 1)
        for y in rows.clamped(to: radius..<(image.height - radius)) {
            let x = boundary(at: y, crop: crop) - origin
            let above = boundary(at: y - radius, crop: crop) - origin
            let below = boundary(at: y + radius, crop: crop) - origin
            var current = [Int](repeating: 0, count: streaks.count)
            var marks = 0
            for index in current.indices {
                let offset = index - guardWidth
                let column = x + offset
                let previous = gray[above + offset, y - radius]
                let next = gray[below + offset, y + radius]
                let value = gray[column, y]
                let transient = min(previous, next) - value >= 15 || value - max(previous, next) >= 22
                let left = gray[max(0, column - fineRadius), y]
                let right = gray[min(width - 1, column + fineRadius), y]
                // A narrow dark center can be the fold itself, but only where the preview
                // traced the shadow continuously between both physical notches. The
                // vertical check still vetoes a stroke that locally changes that shadow.
                let followsBinding = verifiedShadow && abs(offset) <= fineRadius
                let sharpInk = min(left, right) - value >= 21 && !followsBinding
                if transient || sharpInk {
                    marks += 1
                    // A narrow diagonal or vertical stroke can touch few pixels in any one row.
                    let interval = max(0, index - 2)...min(streaks.count - 1, index + 2)
                    current[index] = 1 + (streaks[interval].max() ?? 0)
                    if current[index] >= 3 { return false }
                }
            }
            if marks >= max(3, guardWidth / 3) { return false }
            streaks = current
        }
        return true
    }

    internal struct Edges {
        let head: [Int?]
        let foot: [Int?]

        /// A folded leaf pair has visible paper boundaries on both sides and a physical notch
        /// where the two edges meet. A column gap or a crease alone has no such outline.
        func binding(top: Int, bottom: Int, height: Int) -> (head: Int, foot: Int, notch: Int, support: Int)? {
            let slope = bottom - top
            let upper = top + slope / 8
            let lower = bottom - slope / 8
            func reference(_ edge: [Int?], _ x: Int, a: Int, b: Int) -> Int? {
                let samples = stride(from: a, through: b, by: 3).compactMap { edge[x + $0] }.sorted()
                return samples.count >= 5 ? samples[samples.count / 2] : nil
            }
            guard let hl = reference(head, upper, a: -33, b: -15),
                  let hr = reference(head, upper, a: 15, b: 33),
                  let fl = reference(foot, lower, a: -33, b: -15),
                  let fr = reference(foot, lower, a: 15, b: 33),
                  abs(hl - hr) < height / 12, abs(fl - fr) < height / 12,
                  (min(fl, fr) - max(hl, hr)) > height / 2 else { return nil }
            let u = top + slope * ((hl + hr) / 2) / height
            let l = top + slope * ((fl + fr) / 2) / height
            let h = head[u - 1...u + 1].compactMap { $0 }.max()
            let f = foot[l - 1...l + 1].compactMap { $0 }.min()
            let hn = h.map { $0 - max(hl, hr) } ?? 0
            let fn = f.map { min(fl, fr) - $0 } ?? 0
            guard min(hn, fn) >= -1, max(hn, fn) >= 4 else { return nil }
            return (min(hl, hr), max(fl, fr), min(hn, fn), min(20, hn) + min(20, fn))
        }
    }

    internal struct Gray {
        let pixels: [UInt8]
        let width: Int
        let height: Int
        subscript(x: Int, y: Int) -> Int { Int(pixels[y * width + x]) }

        init?(_ image: CGImage, width: Int, height: Int) {
            self.width = width
            self.height = height
            var pixels = [UInt8](repeating: 255, count: width * height)
            let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard let canvas = CGContext(data: buffer.baseAddress, width: width, height: height,
                                             bitsPerComponent: 8, bytesPerRow: width,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
                canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard rendered else { return nil }
            self.pixels = pixels
        }

        func mean(x: Int, y: Int, radiusX: Int, radiusY: Int) -> Double {
            var sum = 0
            for row in (y - radiusY)...(y + radiusY) {
                for column in (x - radiusX)...(x + radiusX) { sum += self[column, row] }
            }
            return Double(sum) / Double((radiusX * 2 + 1) * (radiusY * 2 + 1))
        }

        func followsShadow(top: Int, bottom: Int, head: Int, foot: Int) -> Bool {
            let span = foot - head
            for step in 0...12 {
                let y = head + span / 12 + step * (span * 5 / 6) / 12
                let x = top + (bottom - top) * y / height
                let cut = mean(x: x, y: y, radiusX: 1, radiusY: 2)
                let l = mean(x: x - 11, y: y, radiusX: 3, radiusY: 2)
                let r = mean(x: x + 11, y: y, radiusX: 3, radiusY: 2)
                if min(l, r) - cut < 5 { return false }
                for offset in [-8, -5, 5, 8] {
                    if cut - mean(x: x + offset, y: y, radiusX: 1, radiusY: 2) >= 8 { return false }
                }
            }
            return true
        }

        /// A pale cut needs clear paper between two independent content regions and no
        /// displaced dark fold in a neighboring column. This rules out a curved dark spine
        /// masquerading as whitespace beside the fitted line.
        func paleCorridor(top: Int, slope: Int, rows: [Int]) -> Bool {
            var supportedLeft = 0
            var supportedRight = 0
            for y in rows {
                let x = top + slope * y / height
                let paper = mean(x: x, y: y, radiusX: 3, radiusY: 4)
                guard paper >= 170 else { return false }
                for offset in stride(from: -24, through: 24, by: 4) {
                    let nearby = mean(x: x + offset, y: y, radiusX: 2, radiusY: 4)
                    if paper - nearby >= 22 { return false }
                }
                // Look far enough out to sample the content on each page independently.
                for (range, left) in [(-155 ... -31, true), (31...155, false)] {
                    let columns = stride(from: range.lowerBound, through: range.upperBound, by: 3)
                        .map { x + $0 }.filter { (2..<(width - 2)).contains($0) }
                    let ink = columns.contains { column in
                        ((y - 5)...(y + 5)).contains { self[column, $0] < Int(paper) - 48 }
                    }
                    if ink {
                        if left { supportedLeft += 1 } else { supportedRight += 1 }
                    }
                }
            }
            return min(supportedLeft, supportedRight) >= 2
        }

        func edges() -> Edges {
            func find(_ x: Int, fromBottom: Bool) -> Int? {
                func at(_ row: Int) -> Double {
                    mean(x: x, y: fromBottom ? height - 1 - row : row, radiusX: 1, radiusY: 2)
                }
                let start = 7
                let limit = height * 24 / 100
                let brightness = (2...(limit + 8)).map(at)
                let row = (start...limit).first { row in
                    let outside = brightness[row - 6]
                    let inside = brightness[row + 2]
                    guard inside >= 128, inside - outside >= 32, brightness[row + 6] >= 128 else { return false }
                    // A strip of bookstand or tabletop can precede the background immediately
                    // outside the paper. Require a sustained darker margin up to the edge.
                    let margin = brightness[max(0, row - 18)...(row - 6)]
                    return margin.lazy.filter { $0 < inside - 18 }.count * 3 >= margin.count * 2
                }
                guard let row else { return nil }
                return fromBottom ? height - 1 - row : row
            }
            let columns = 0..<width
            return Edges(head: columns.map { (2..<(width - 2)).contains($0) ? find($0, fromBottom: false) : nil },
                         foot: columns.map { (2..<(width - 2)).contains($0) ? find($0, fromBottom: true) : nil })
        }
    }
}
