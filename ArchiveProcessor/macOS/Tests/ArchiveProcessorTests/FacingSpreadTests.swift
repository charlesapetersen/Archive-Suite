#if DEBUG
import ArchiveCore
import CoreGraphics
import Foundation
import ProcessorCore
import XCTest

final class FacingSpreadTests: XCTestCase {
    func testOffCenterSlopedShadowAndPaleOpenBinding() throws {
        for (top, bottom, pale) in [(480, 480, false), (445, 516, false), (465, 465, true)] {
            let image = FacingSpreadFixture.image(top: top, bottom: bottom, pale: pale)
            let left = try XCTUnwrap(FacingSpread.detect(in: image, quarterTurns: 0, order: .leftToRight),
                                     "Expected a split at \(top), \(bottom), pale=\(pale)")
            let right = try XCTUnwrap(FacingSpread.detect(in: image, quarterTurns: 0, order: .rightToLeft))
            XCTAssertEqual(left.side, .left)
            XCTAssertEqual(right, left.opposite)
            XCTAssertEqual(Double(left.top), Double(top), accuracy: 12)
            XCTAssertEqual(Double(left.bottom), Double(bottom), accuracy: 12)
        }
    }

    func testWholeWhenBindingOrSafeCorridorIsAbsent() {
        for (name, image) in [("single", FacingSpreadFixture.image(shape: .single)),
                              ("crease", FacingSpreadFixture.image(shape: .crease)),
                              ("crossing", FacingSpreadFixture.image(crossing: true)),
                              ("fine diagonal ink", FacingSpreadFixture.image(diagonalInk: true)),
                              ("bowed", FacingSpreadFixture.image(bowed: true))] {
            XCTAssertNil(FacingSpread.detect(in: image, quarterTurns: 0, order: .leftToRight), name)
        }
    }

    func testExifAndReviewTurnsChangeGeometricSides() throws {
        let original = FacingSpreadFixture.image(top: 445, bottom: 516)
        let bytes = try FacingSpreadFixture.encoded(original)
        let rotated = try XCTUnwrap(FacingSpread.orientedImage(bytes, quarterTurns: 2))
        let cut = try XCTUnwrap(FacingSpread.detect(in: rotated, quarterTurns: 2, order: .leftToRight))
        XCTAssertEqual(cut.quarterTurns, 2)
        XCTAssertEqual(Double(cut.top), Double(original.width - 516), accuracy: 12)
        XCTAssertEqual(Double(cut.bottom), Double(original.width - 445), accuracy: 12)

        let sideways = try XCTUnwrap(FacingSpread.orientedImage(bytes, quarterTurns: 1))
        let tagged = try FacingSpreadFixture.encoded(sideways, type: .jpeg, orientation: 8)
        let upright = try XCTUnwrap(FacingSpread.orientedImage(tagged, quarterTurns: 0))
        XCTAssertEqual(upright.width, original.width)
        XCTAssertEqual(upright.height, original.height)
        XCTAssertNotNil(FacingSpread.detect(in: upright, quarterTurns: 0, order: .leftToRight))
    }

    func testHeadlessSlopedMasksPartitionSourcePixelsAndDrawWhite() throws {
        let image = FacingSpreadFixture.image(top: 445, bottom: 516)
        let leftCrop = FacingSpread.Crop(width: image.width, height: image.height, quarterTurns: 0, top: 445,
                                         bottom: 516, side: .left)
        let left = try XCTUnwrap(FacingSpread.render(image, crop: leftCrop))
        let right = try XCTUnwrap(FacingSpread.render(image, crop: leftCrop.opposite))
        XCTAssertEqual(left.width, 516)
        XCTAssertEqual(right.width, image.width - 445)
        let leftPixels = try grayscale(left), rightPixels = try grayscale(right), source = try grayscale(image)
        for y in [0, 96, 316, image.height - 1] {
            let seam = Int((445 + 71 * (Double(y) + 0.5) / Double(image.height)).rounded())
            let sourceRow = y * image.width, leftRow = y * left.width, rightRow = y * right.width
            XCTAssertEqual(Array(leftPixels[leftRow..<(leftRow + seam)]), Array(source[sourceRow..<(sourceRow + seam)]))
            XCTAssertEqual(Array(rightPixels[(rightRow + seam - 445)..<(rightRow + right.width)]),
                           Array(source[(sourceRow + seam)..<(sourceRow + image.width)]))
            XCTAssertTrue(leftPixels[(leftRow + seam)..<(leftRow + left.width)].allSatisfy { $0 == 255 })
            XCTAssertTrue(rightPixels[rightRow..<(rightRow + seam - 445)].allSatisfy { $0 == 255 })
        }
    }

    /// Real photographs are downloaded to a scratch folder and kept outside version control.
    func testPhotographedHoldout() throws {
        guard let path = ProcessInfo.processInfo.environment["ARCHIVE_SPREAD_HOLDOUT"] else {
            throw XCTSkip("Point ARCHIVE_SPREAD_HOLDOUT to the frozen external photograph fixtures.")
        }
        let root = URL(fileURLWithPath: path)
        try FacingSpreadFixture.encoded(FacingSpreadFixture.image(top: 445, bottom: 516, tilted: true))
            .write(to: root.appendingPathComponent("synthetic-spread.png"))
        try FacingSpreadFixture.encoded(FacingSpreadFixture.image(crossing: true))
            .write(to: root.appendingPathComponent("synthetic-ambiguous.png"))
        try FacingSpreadFixture.encoded(FacingSpreadFixture.image(shape: .single))
            .write(to: root.appendingPathComponent("synthetic-single.png"))
        let expected: [(String, ClosedRange<Double>?, ClosedRange<Double>?)] = [
            ("coke", 0.494...0.505, 0.497...0.508), ("lusthof", 0.483...0.494, 0.473...0.486),
            ("gutenberg", 0.493...0.506, 0.494...0.511), ("metz", 0.450...0.462, 0.454...0.466),
            ("rome", 0.508...0.521, 0.506...0.520),
            ("epistole", nil, nil), ("flyleaf", nil, nil), ("open-book", nil, nil),
            ("turning-leaf", nil, nil), ("korin", nil, nil)
        ]
        var detection: [Double] = []
        var rendering: [Double] = []
        func seconds(_ duration: Duration) -> Double {
            Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        }
        for (name, top, bottom) in expected {
            let bytes = try Data(contentsOf: root.appendingPathComponent(name + ".jpg"))
            let image = try XCTUnwrap(FacingSpread.orientedImage(bytes, quarterTurns: 0))
            let start = ContinuousClock.now
            let crop = FacingSpread.detect(in: image, quarterTurns: 0, order: .leftToRight)
            detection.append(seconds(start.duration(to: .now)))
            print("Facing spread photograph \(name): \(String(describing: crop)) in \(start.duration(to: .now))")
            if let top, let bottom, let crop {
                XCTAssertTrue(top.contains(Double(crop.top) / Double(crop.width)), name)
                XCTAssertTrue(bottom.contains(Double(crop.bottom) / Double(crop.width)), name)
                let renderStart = ContinuousClock.now
                XCTAssertNotNil(FacingSpread.render(image, crop: crop).flatMap(FacingSpread.png))
                XCTAssertNotNil(FacingSpread.render(image, crop: crop.opposite).flatMap(FacingSpread.png))
                rendering.append(seconds(renderStart.duration(to: .now)))
            } else if top == nil {
                XCTAssertNil(crop, name)
            }
        }
        func percentile(_ values: [Double], _ p: Double) -> Double? {
            guard !values.isEmpty else { return nil }
            return values.sorted()[max(0, Int(ceil(Double(values.count) * p)) - 1)]
        }
        print("Facing spread detection seconds p50/p95 \(percentile(detection, 0.5)!) / \(percentile(detection, 0.95)!)")
        if let median = percentile(rendering, 0.5), let p95 = percentile(rendering, 0.95) {
            print("Facing spread render + encode seconds p50/p95 \(median) / \(p95), n=\(rendering.count)")
        }
    }

    private func grayscale(_ image: CGImage) throws -> [UInt8] {
        let canvas = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height,
                                            bitsPerComponent: 8, bytesPerRow: image.width,
                                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = try XCTUnwrap(canvas.data)
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self),
                                         count: image.width * image.height))
    }
}
#endif
