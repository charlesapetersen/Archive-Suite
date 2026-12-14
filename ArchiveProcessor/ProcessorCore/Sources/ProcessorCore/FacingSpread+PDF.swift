import ArchiveCore
import CoreGraphics
import CryptoKit
import Foundation

/// Persistent, invertible spread-split page-identity contract for 2-up PDF books.
/// Preserves source PDF SHA-256, physical page ordinal, displayed rotation, crop/media boxes,
/// normalized gutter fraction (`nil` for whole pages), retained side, destination page ordinal,
/// and exact pixel-space `PreservationCopy.FacingPage` crop.
public struct PDFSpreadSplitPlan: Codable, Equatable, Sendable {
    public enum RetainedSide: String, Codable, Equatable, Sendable {
        case left, right, whole
    }

    public struct RectValue: Codable, Equatable, Sendable {
        public let x: Double
        public let y: Double
        public let width: Double
        public let height: Double

        public init(_ rect: CGRect) {
            self.x = Double(rect.origin.x)
            self.y = Double(rect.origin.y)
            self.width = Double(rect.size.width)
            self.height = Double(rect.size.height)
        }

        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }

        public var cgRect: CGRect {
            CGRect(x: x, y: y, width: width, height: height)
        }
    }

    public struct PageMapping: Codable, Equatable, Sendable {
        /// Zero-based ordinal in the split single-page output sequence.
        public let destinationPageIndex: Int
        /// Zero-based physical page ordinal in the original source PDF.
        public let sourcePageIndex: Int
        /// Source PDF page `/Rotate` normalized to `{0, 90, 180, 270}`.
        public let sourceRotation: Int
        /// Source PDF page MediaBox in PDF user space.
        public let mediaBox: RectValue
        /// Source PDF page CropBox in PDF user space.
        public let cropBox: RectValue
        /// Normalized gutter position in displayed reading coordinates (`0..<1`), or `nil` if kept whole.
        public let gutterFraction: Double?
        /// Retained side of the source spread (`left`, `right`, or `whole`).
        public let retainedSide: RetainedSide
        /// Pixel-space crop applied to the rendered upright source page, or `nil` if kept whole.
        public let facingPage: PreservationCopy.FacingPage?
        /// Normalized horizontal bounds `[sourceMinX, sourceMaxX]` of this rendered page inside the source spread.
        public let sourceMinX: Double
        public let sourceMaxX: Double

        public init(
            destinationPageIndex: Int,
            sourcePageIndex: Int,
            sourceRotation: Int,
            mediaBox: CGRect,
            cropBox: CGRect,
            facingPage: PreservationCopy.FacingPage?
        ) {
            self.destinationPageIndex = destinationPageIndex
            self.sourcePageIndex = sourcePageIndex
            self.sourceRotation = ((sourceRotation % 360) + 360) % 360
            self.mediaBox = RectValue(mediaBox)
            self.cropBox = RectValue(cropBox)
            self.facingPage = facingPage
            if let crop = facingPage, crop.width > 0 {
                self.gutterFraction = Double(crop.top + crop.bottom) / (2.0 * Double(crop.width))
                switch crop.side {
                case .left:
                    self.retainedSide = .left
                    self.sourceMinX = 0.0
                    self.sourceMaxX = Double(max(crop.top, crop.bottom)) / Double(crop.width)
                case .right:
                    self.retainedSide = .right
                    self.sourceMinX = Double(min(crop.top, crop.bottom)) / Double(crop.width)
                    self.sourceMaxX = 1.0
                }
            } else {
                self.gutterFraction = nil
                self.retainedSide = .whole
                self.sourceMinX = 0.0
                self.sourceMaxX = 1.0
            }
        }

        /// Maps a normalized point `(x, y)` in `[0, 1] x [0, 1]` on the split page back to
        /// normalized coordinates on the displayed source PDF page.
        public func mapPointToSource(_ point: CGPoint) -> CGPoint {
            let span = sourceMaxX - sourceMinX
            return CGPoint(x: sourceMinX + Double(point.x) * span, y: Double(point.y))
        }

        /// Maps a normalized rect on the split page back to normalized coordinates on the displayed source PDF page.
        public func mapRectToSource(_ rect: CGRect) -> CGRect {
            let span = sourceMaxX - sourceMinX
            return CGRect(
                x: sourceMinX + Double(rect.minX) * span,
                y: Double(rect.minY),
                width: Double(rect.width) * span,
                height: Double(rect.height)
            )
        }

        /// Inverse transform: maps a normalized point on the displayed source PDF page into this split page,
        /// returning `nil` if the point lies outside `[sourceMinX, sourceMaxX]`.
        public func mapPointFromSource(_ point: CGPoint) -> CGPoint? {
            let span = sourceMaxX - sourceMinX
            let x = Double(point.x)
            guard span > 0, x >= sourceMinX - 1e-12, x <= sourceMaxX + 1e-12 else { return nil }
            return CGPoint(x: (x - sourceMinX) / span, y: Double(point.y))
        }

        /// Inverse transform: maps a normalized rect on the displayed source PDF page into this split page,
        /// returning `nil` if the rect does not intersect this half's horizontal span.
        public func mapRectFromSource(_ rect: CGRect) -> CGRect? {
            let span = sourceMaxX - sourceMinX
            guard span > 0 else { return nil }
            let lo = max(Double(rect.minX), sourceMinX)
            let hi = min(Double(rect.maxX), sourceMaxX)
            guard hi > lo else { return nil }
            return CGRect(
                x: (lo - sourceMinX) / span,
                y: Double(rect.minY),
                width: (hi - lo) / span,
                height: Double(rect.height)
            )
        }
    }

    public let sourcePDFSHA256: String
    public let sourceByteCount: Int64
    public let sourcePageCount: Int
    public let order: FacingSpread.Order
    public let pages: [PageMapping]

    public init(
        sourcePDFSHA256: String,
        sourceByteCount: Int64,
        sourcePageCount: Int,
        order: FacingSpread.Order,
        pages: [PageMapping]
    ) {
        self.sourcePDFSHA256 = sourcePDFSHA256
        self.sourceByteCount = sourceByteCount
        self.sourcePageCount = sourcePageCount
        self.order = order
        self.pages = pages
    }

    public var hasSplits: Bool {
        pages.contains { $0.retainedSide != .whole }
    }

    public var splitSourcePageIndices: Set<Int> {
        Set(pages.filter { $0.retainedSide != .whole }.map(\.sourcePageIndex))
    }

    public var isValid: Bool {
        guard sourcePDFSHA256.count == 64, sourcePDFSHA256.allSatisfy(\.isHexDigit),
              sourceByteCount > 0, sourcePageCount > 0, !pages.isEmpty else { return false }
        for (idx, mapping) in pages.enumerated() {
            guard mapping.destinationPageIndex == idx,
                  (0..<sourcePageCount).contains(mapping.sourcePageIndex),
                  mapping.sourceMaxX > mapping.sourceMinX else { return false }
            if mapping.retainedSide == .whole {
                guard mapping.gutterFraction == nil, mapping.facingPage == nil else { return false }
            } else {
                guard let gutter = mapping.gutterFraction, (0.0..<1.0).contains(gutter),
                      let crop = mapping.facingPage, crop.isValid else { return false }
            }
        }
        // Each split physical source page must appear as an adjacent opposite-side pair.
        let grouped = Dictionary(grouping: pages.indices, by: { pages[$0].sourcePageIndex })
        guard grouped.count == sourcePageCount else { return false }
        for (_, indices) in grouped {
            if indices.count == 1 {
                guard pages[indices[0]].retainedSide == .whole else { return false }
            } else if indices.count == 2 {
                guard indices[1] == indices[0] + 1,
                      let first = pages[indices[0]].facingPage,
                      let second = pages[indices[1]].facingPage,
                      first.opposite == second else { return false }
            } else {
                return false
            }
        }
        return true
    }

    public func digest() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self) else { return nil }
        return Data(SHA256.hash(data: data)).base64EncodedString()
    }
}

public extension FacingSpread {
    /// Detects a 2-up facing-page spread on a rendered PDF page image.
    /// First tries the physical open-book photo detector (`detect(in:quarterTurns:order:)`);
    /// if the scan is cropped to white paper (flatbed / book-scanner PDF without a dark tabletop),
    /// falls back to a conservative gutter detector requiring wide aspect ratio (`1.15...2.35`),
    /// either a continuous vertical gutter shadow or a clean ink-free vertical whitespace corridor
    /// separating substantial ink on both halves, and zero crossing ink strokes at full resolution.
    static func detectPDFSpread(in image: CGImage, quarterTurns: Int = 0, order: Order) -> Crop? {
        if let photoCrop = detect(in: image, quarterTurns: quarterTurns, order: order) {
            return photoCrop
        }
        guard image.width >= 480, image.height >= 320,
              (1.15...2.35).contains(Double(image.width) / Double(image.height)) else { return nil }

        let w = 480
        let h = image.height * w / image.width
        guard h >= 160, let preview = Gray(image, width: w, height: h) else { return nil }

        let bands = (0..<9).map { h * (14 + $0 * 9) / 100 }
        let centerMin = w * 35 / 100
        let centerMax = w * 65 / 100
        let maxSlope = min(12, w / 36)

        struct Candidate {
            let center: Int
            let top: Int
            let bottom: Int
            let score: Double
            let shadow: Bool
        }

        var shadowCandidates: [Candidate] = []
        var cleanCorridorCols: [Int] = []

        // 1. Evaluate shadow-gutter candidates (allowing slight scan skew).
        for center in stride(from: centerMin, through: centerMax, by: 2) {
            for slope in stride(from: -maxSlope, through: maxSlope, by: 3) {
                let top = center - slope / 2
                let bottom = top + slope
                guard top >= 20, bottom >= 20, top < w - 20, bottom < w - 20 else { continue }
                let contrast = bands.map { y -> Double in
                    let x = top + slope * y / h
                    let seam = preview.mean(x: x, y: y, radiusX: 2, radiusY: 3)
                    let left = preview.mean(x: x - 12, y: y, radiusX: 4, radiusY: 3)
                    let right = preview.mean(x: x + 12, y: y, radiusX: 4, radiusY: 3)
                    return min(left, right) - seam
                }
                let sorted = contrast.sorted()
                guard sorted[1] >= 5, sorted[4] >= 10 else { continue }
                guard hasBilateralInk(preview, top: top, slope: slope, minRowsPerSide: 6) else { continue }
                let score = sorted[4] + sorted[1] * 0.5 - Double(abs(slope)) * 0.5
                shadowCandidates.append(Candidate(center: center, top: top, bottom: bottom, score: score, shadow: true))
            }
        }

        if let best = shadowCandidates.max(by: { $0.score < $1.score }) {
            let ambiguous = shadowCandidates.contains {
                abs($0.center - best.center) > 20 && $0.score >= best.score - 2.0
            }
            if !ambiguous {
                let crop = Crop(
                    width: image.width,
                    height: image.height,
                    quarterTurns: quarterTurns,
                    top: best.top * image.width / w,
                    bottom: best.bottom * image.width / w,
                    side: order.first
                )
                let rows = (image.height * 6 / 100)..<(image.height * 94 / 100)
                if crop.isValid && avoidsInk(image, crop: crop, verifiedShadow: true, rows: rows) {
                    return crop
                }
            }
        }

        // 2. Clean whitespace gutter (flatbed / crisp digital 2-up scan with no spine shadow).
        for x in centerMin...centerMax {
            if isCleanWhiteColumn(preview, x: x, rows: bands) {
                cleanCorridorCols.append(x)
            }
        }
        // Find the widest contiguous ink-free corridor in the central band.
        var bestRun: (start: Int, end: Int)? = nil
        var runStart: Int? = nil
        var prev: Int? = nil
        for x in cleanCorridorCols {
            if let p = prev, x == p + 1 {
                prev = x
            } else {
                if let s = runStart, let p = prev {
                    if bestRun == nil || (p - s) > (bestRun!.end - bestRun!.start) {
                        bestRun = (s, p)
                    }
                }
                runStart = x
                prev = x
            }
        }
        if let s = runStart, let p = prev {
            if bestRun == nil || (p - s) > (bestRun!.end - bestRun!.start) {
                bestRun = (s, p)
            }
        }
        // Require a clear whitespace gutter at least ~2.5% of spread width (~12 px in 480 px preview).
        guard let run = bestRun, (run.end - run.start + 1) >= 12 else { return nil }
        let mid = (run.start + run.end) / 2
        guard hasBilateralInk(preview, top: mid, slope: 0, minRowsPerSide: 8) else { return nil }
        let cutX = mid * image.width / w
        let crop = Crop(
            width: image.width,
            height: image.height,
            quarterTurns: quarterTurns,
            top: cutX,
            bottom: cutX,
            side: order.first
        )
        let rows = (image.height * 6 / 100)..<(image.height * 94 / 100)
        guard crop.isValid && avoidsInk(image, crop: crop, verifiedShadow: false, rows: rows) else { return nil }
        return crop
    }

    private static func isCleanWhiteColumn(_ preview: Gray, x: Int, rows: [Int]) -> Bool {
        for y in rows {
            let paper = preview.mean(x: x, y: y, radiusX: 2, radiusY: 4)
            guard paper >= 175 else { return false }
            let threshold = Int(paper) - 32
            for row in (y - 6)...(y + 6) where (0..<preview.height).contains(row) {
                if preview[x, row] < threshold { return false }
            }
        }
        return true
    }

    private static func hasBilateralInk(
        _ preview: Gray,
        top: Int,
        slope: Int,
        minRowsPerSide: Int
    ) -> Bool {
        var leftRows = 0
        var rightRows = 0
        let yStart = preview.height * 8 / 100
        let yEnd = preview.height * 92 / 100
        for y in stride(from: yStart, to: yEnd, by: 3) {
            let x = top + slope * y / preview.height
            let leftPaper = preview.mean(x: max(12, x - 14), y: y, radiusX: 3, radiusY: 2)
            let rightPaper = preview.mean(x: min(preview.width - 13, x + 14), y: y, radiusX: 3, radiusY: 2)
            let paper = max(leftPaper, rightPaper)
            guard paper >= 150 else { continue }
            let inkCutoff = Int(paper) - 40

            let leftHasInk = stride(from: max(8, x - 180), through: max(8, x - 20), by: 3).contains { col in
                preview[col, y] < inkCutoff
            }
            let rightHasInk = stride(from: min(preview.width - 9, x + 20), through: min(preview.width - 9, x + 180), by: 3).contains { col in
                preview[col, y] < inkCutoff
            }
            if leftHasInk { leftRows += 1 }
            if rightHasInk { rightRows += 1 }
            if leftRows >= minRowsPerSide && rightRows >= minRowsPerSide {
                return true
            }
        }
        return false
    }
}
