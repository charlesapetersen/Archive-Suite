import ArchiveCore
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ArchiveCoreUI

struct ManualReviewPageDisplayTests {
    @Test func drawsVerifiedPDFAndPhoto() throws {
        let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 160)
        let picture = try #require(CGContext(data: nil, width: 100, height: 160, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        paint(picture, bounds: bounds)
        let image = try #require(picture.makeImage())
        let photo = directory.appendingPathComponent("page.png")
        let encoder = try #require(CGImageDestinationCreateWithURL(photo as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(encoder, image, nil)
        #expect(CGImageDestinationFinalize(encoder))

        let pdf = directory.appendingPathComponent("page.pdf")
        var mediaBox = bounds
        let document = try #require(CGContext(pdf as CFURL, mediaBox: &mediaBox, nil))
        document.beginPDFPage(nil)
        paint(document, bounds: bounds)
        document.endPDFPage()
        document.closePDF()

        for (name, kind) in [("page.png", ManualReviewDraft.Kind.photos), ("page.pdf", .pdfs)] {
            let source = try ManualReviewSource(root: directory, relativePath: name)
            let page = ManualReviewDraft.Page(sourceID: source.id, physicalIndices: [0])
            let display = try ManualReviewPageDisplay.load(page: page, source: source, root: directory, kind: kind,
                                                          maxPixels: 120)
            let pixels = try #require(display.image.dataProvider?.data as Data?)
            #expect(pixels.contains(0))
            #expect(pixels.contains(255))
            #expect(display.image.height > display.image.width)
            let full = try ManualReviewPageDisplay.load(page: page, source: source, root: directory, kind: kind,
                                                       maxPixels: 1100)
            let thumbnailInk = try inkFraction(display.image)
            let fullInk = try inkFraction(full.image)
            #expect((0.15...0.29).contains(fullInk))
            #expect(abs(fullInk - thumbnailInk) < 0.03)
        }
    }

    private func inkFraction(_ image: CGImage) throws -> Double {
        let width = 100
        let height = 160
        var pixels = [UInt8](repeating: 255, count: width * height)
        try pixels.withUnsafeMutableBytes { bytes in
            let context = try #require(CGContext(data: bytes.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return Double(pixels.filter { $0 < 128 }.count) / Double(pixels.count)
    }

    private func paint(_ context: CGContext, bounds: CGRect) {
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(bounds)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 15, y: 29, width: 68, height: 50))
    }
}
