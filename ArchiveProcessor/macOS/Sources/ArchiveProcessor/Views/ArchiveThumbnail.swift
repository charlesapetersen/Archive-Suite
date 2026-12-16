import ArchiveCore
import SwiftUI
import AppKit
import ImageIO
import PDFKit

/// Reusable thumbnail for review UIs — loads a downscaled image or a selected PDF page,
/// with optional on-screen rotation. Shared by the box/folder confirmation and manual
/// tagging sheets.
struct ArchiveThumbnail: View {
    let url: URL
    var maxSize: Int = 800
    var rotationDegrees: Int = 0
    /// Outline and shadow the image itself, so a white page shows its edge on a white background
    /// (W40.fix-processor-flagged-page-edges). Drawn on the fitted image, not the frame around it.
    var framed: Bool = false
    var pdfPageIndex: Int?
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .overlay {
                        if framed {
                            Rectangle().strokeBorder(Color.primary.opacity(0.35), lineWidth: 1)
                        }
                    }
                    .shadow(color: framed ? .black.opacity(0.25) : .clear, radius: 3, y: 1)
                    .rotationEffect(.degrees(Double(rotationDegrees)))
            } else {
                Rectangle()
                    .fill(Color.secondary.opacity(0.1))
                    .overlay {
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                    }
            }
        }
        // Decode off the main thread so grids/strips of thumbnails never stall the UI.
        .task(id: url) {
            image = await Self.loadAsync(url: url, maxSize: maxSize, pdfPageIndex: pdfPageIndex)
        }
    }

    /// Async loader: decodes the image thumbnail off the main actor (image case) and returns an
    /// NSImage on the caller's actor. The PDF path stays on the caller (rare, small count).
    static func loadAsync(url: URL, maxSize: Int, pdfPageIndex: Int? = nil) async -> NSImage? {
        if url.pathExtension.lowercased() == "pdf" {
            return load(url: url, maxSize: maxSize, pdfPageIndex: pdfPageIndex)
        }
        return await loadImageThumbnail(url: url, maxSize: maxSize)
    }

    /// Decode a raster image to a downscaled thumbnail off the main actor (via a detached task) and
    /// return an NSImage on the caller's actor. Shared by `loadAsync` and the review-row loaders so a
    /// burst of thumbnails never blocks the UI. Callers handle PDFs themselves (page rendering differs).
    /// The decoded bitmap itself crosses back (W50.beta2-proc-r5-interactive-memory-followup): a PNG copy kept beside a
    /// lazily decoded one cost a 3000 px scan about 7 MB more, and re-encoding it took time on every page.
    static func loadImageThumbnail(url: URL, maxSize: Int) async -> NSImage? {
        let decoded: DecodedThumbnail? = await Task.detached(priority: .userInitiated) {
            CloudDrivePolicy.withLocalFile(url) {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                          kCGImageSourceThumbnailMaxPixelSize: maxSize,
                          kCGImageSourceCreateThumbnailFromImageAlways: true,
                          kCGImageSourceCreateThumbnailWithTransform: true,
                          kCGImageSourceShouldCacheImmediately: true
                      ] as CFDictionary) else { return nil }
                return DecodedThumbnail(image: cg)
            }
        }.value
        return decoded.map { NSImage(cgImage: $0.image, size: NSSize(width: $0.image.width, height: $0.image.height)) }
    }

    /// A finished, immutable bitmap handed from the decoding task to the caller's actor.
    private struct DecodedThumbnail: @unchecked Sendable {
        let image: CGImage
    }

    static func load(url: URL, maxSize: Int, pdfPageIndex: Int? = nil) -> NSImage? {
        CloudDrivePolicy.withLocalFile(url) {
            if url.pathExtension.lowercased() == "pdf" {
                guard let doc = PDFDocument(url: url), let page = doc.page(at: pdfPageIndex ?? 0) else { return nil }
                if pdfPageIndex != nil {
                    return page.thumbnail(of: NSSize(width: maxSize, height: maxSize), for: .mediaBox)
                }
                let bounds = page.bounds(for: .mediaBox)
                let scale = CGFloat(maxSize) / max(bounds.width, bounds.height)
                let size = NSSize(width: bounds.width * scale, height: bounds.height * scale)
                let image = NSImage(size: size)
                image.lockFocus()
                if let ctx = NSGraphicsContext.current?.cgContext {
                    ctx.setFillColor(CGColor.white)
                    ctx.fill(CGRect(origin: .zero, size: size))
                    ctx.scaleBy(x: scale, y: scale)
                    page.draw(with: .mediaBox, to: ctx)
                }
                image.unlockFocus()
                return image
            }
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceThumbnailMaxPixelSize: maxSize,
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
    }
}
