import ArchiveCore
import CoreGraphics
import Foundation
import ImageIO
import PDFKit

public struct ManualReviewPageDisplay: Sendable {
    public let image: CGImage
    public let text: String?

    public static func load(page: ManualReviewDraft.Page, source: ManualReviewSource,
                            root: URL, kind: ManualReviewDraft.Kind, maxPixels: Int) throws -> Self {
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        let bytes = try source.bytes(in: root, limit: 128 * 1024 * 1024)
        switch kind {
        case .photos:
            guard let data = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(data, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixels
                  ] as CFDictionary) else { throw ManualReviewError.unavailableInput(source.relativePath) }
            return Self(image: image, text: nil)
        case .pdfs:
            guard let document = PDFDocument(data: bytes), !document.isLocked,
                  let index = page.physicalIndices.first,
                  let first = document.page(at: index), let cg = first.pageRef,
                  let image = render(cg, maxPixels: maxPixels) else {
                throw ManualReviewError.unavailableInput(source.relativePath)
            }
            let text = page.physicalIndices.count == 2
                ? document.page(at: page.physicalIndices[1]).map { PDFHeaderParser.parse($0).body }
                : first.string
            return Self(image: image, text: text?.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private static func render(_ page: CGPDFPage, maxPixels: Int) -> CGImage? {
        let bounds = page.getBoxRect(.cropBox)
        let sideways = abs(page.rotationAngle % 180) == 90
        let size = sideways ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              (1...3000).contains(maxPixels) else { return nil }
        let scale = CGFloat(maxPixels) / max(size.width, size.height)
        let width = max(1, Int(size.width * scale))
        let height = max(1, Int(size.height * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(frame)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: frame, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        return context.makeImage()
    }
}
