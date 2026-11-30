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
                  let first = document.page(at: index), (1...3000).contains(maxPixels),
                  let image = PDFThumbnailer.boundedImage(page: first, longestEdge: maxPixels) else {
                throw ManualReviewError.unavailableInput(source.relativePath)
            }
            let text = page.physicalIndices.count == 2
                ? document.page(at: page.physicalIndices[1]).map { PDFHeaderParser.parse($0).body }
                : first.string
            return Self(image: image, text: text?.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

}
