import ArchiveCore
import Foundation
import ImageIO
import CoreGraphics

/// Shared image→JPEG encoding used by every OCR provider client (single-shot and batch).
/// Centralizes the downscale math and JPEG parameters so all providers upload byte-identical images.
enum ImageEncoding {
    /// Long-edge cap (px) for images sent to OCR APIs (~3 MP). Vision LLMs downsample internally,
    /// so larger just wastes memory/CPU/bandwidth — and full-resolution phone photos otherwise
    /// beachball the app while decoding. The PDF page-1 image and the archived original are produced
    /// separately (PDFGenerator / dual-output copy) and are unaffected. Tunable.
    static let maxOCRDimension = 2048

    /// Canonical set of accepted input image extensions (lowercased). Single source of truth for the
    /// file-intake / test-driver / collection-move sites that filter by extension. Ordered so the
    /// collection-move sibling-image lookup keeps its original iteration order.
    static let acceptedImageExtensions: [String] = ["jpg", "jpeg", "png", "tiff", "tif", "heic"]

    /// The image's long edge in pixels, read from the file header (nil when it cannot be read).
    static func pixelLongEdge(url: URL) -> Int? {
        CloudDrivePolicy.withLocalFile(url) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
            let longEdge = max(props[kCGImagePropertyPixelWidth] as? Int ?? 0, props[kCGImagePropertyPixelHeight] as? Int ?? 0)
            return longEdge > 0 ? longEdge : nil
        }
    }

    /// Whether `loadImageAsJPEG` at full scale sends the file's own bytes: an upright RGB/Gray JPEG within the cap.
    static func sendsOwnBytesAtFullScale(url: URL) -> Bool {
        CloudDrivePolicy.withLocalFile(url) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            return sendsOwnBytes(sourceType: CGImageSourceGetType(source) as? String, props: props)
        } ?? false
    }

    private static func sendsOwnBytes(sourceType: String?, props: [CFString: Any]?,
                                      maxDimension: Int = maxOCRDimension) -> Bool {
        let maxDim = max(props?[kCGImagePropertyPixelWidth] as? Int ?? 0, props?[kCGImagePropertyPixelHeight] as? Int ?? 0)
        let colorModel = props?[kCGImagePropertyColorModel] as? String
        let isRGBorGray = colorModel == (kCGImagePropertyColorModelRGB as String)
            || colorModel == (kCGImagePropertyColorModelGray as String)
        return sourceType == "public.jpeg" && (props?[kCGImagePropertyOrientation] as? Int ?? 1) == 1
            && maxDim > 0 && maxDim <= maxDimension && isRGBorGray
    }

    /// Load an image as JPEG for upload — efficiently. Reads dimensions from the file header and
    /// decodes straight to the target long edge (honoring EXIF orientation) via a thumbnail request,
    /// so the full-resolution bitmap is never materialized. `scale` (0–1) applies the user's
    /// resolution setting; the result is then capped at `maxDimension` (default `maxOCRDimension`; the
    /// segmentation windows pass the bench's 1,600 px). Never upscales.
    static func loadImageAsJPEG(url: URL, scale: Double = 1.0, maxDimension: Int = maxOCRDimension) -> Data? {
        autoreleasepool { loadJPEG(url: url, scale: scale, maxDimension: maxDimension) }
    }

    private static func loadJPEG(url: URL, scale: Double, maxDimension: Int) -> Data? {
        CloudDrivePolicy.withLocalFile(url) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let sourceType = CGImageSourceGetType(source) as? String
            let pixelW = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
            let pixelH = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
            let maxDim = max(pixelW, pixelH)

            // Apply the optional user scale, then cap for OCR. Never upscale.
            let scaledDim = (scale > 0 && scale < 1.0) ? Int(Double(maxDim) * scale) : maxDim
            let target = maxDim > 0 ? min(scaledDim, maxDimension) : maxDimension

            // Fast path: an already-small baseline RGB/Gray JPEG with normal orientation → send raw bytes,
            // no decode. Restricted to RGB/Gray: a CMYK/exotic JPEG is a valid `public.jpeg` but is rejected
            // by the vision APIs, so those must fall through to the re-encode path below (which normalizes
            // to RGB/Gray).
            if sendsOwnBytes(sourceType: sourceType, props: props, maxDimension: maxDimension) && target >= maxDim {
                return try? Data(contentsOf: url)
            }

            // Decode directly to the target long edge — the thumbnail path avoids the full-res buffer
            // and bakes in orientation via kCGImageSourceCreateThumbnailWithTransform.
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceThumbnailMaxPixelSize: target,
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            // If the thumbnail decode fails (some HEIC/TIFF variants) fall back to a full decode — but
            // NEVER return the raw original bytes: a HEIC/TIFF shipped under an `image/jpeg` label is
            // rejected by the APIs with an opaque error. If we can't produce a real JPEG, return nil so
            // the caller reports a clean image-load failure.
            let cg: CGImage
            if let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
                cg = thumb
            } else if let full = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                cg = full
            } else {
                return nil
            }
            let data = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { return nil }
            return data as Data
        }
    }

    // MARK: - Target-size JPEG encoding (independent of the OCR cap)
    //
    // Used to size the PDF-embedded image and the separately-exported image to their OWN target-MB
    // settings — deliberately NOT reusing loadImageAsJPEG / maxOCRDimension (that is the LLM/OCR path).
    // Never upscales; already-small inputs are returned/copied untouched.

    /// Encode a CGImage to JPEG, downscaling toward `targetMB` (0 or negative = no limit / full size).
    /// Uses a single sqrt(target/actual) area→dimension estimate, matching the OCR path's math.
    /// Returns the JPEG bytes plus the final pixel dimensions (needed for PDF embedding).
    static func encodeToTargetMB(_ image: CGImage, targetMB: Double, quality: Double = 0.9) -> (data: Data, width: Int, height: Int)? {
        guard let full = encodeJPEGData(image, quality: quality) else { return nil }
        let targetBytes = targetMB * 1_000_000
        if targetMB <= 0 || Double(full.count) <= targetBytes {
            return (full, image.width, image.height)
        }
        // JPEG size grows ~linearly with pixel AREA, so the linear scale is the square root.
        let ratio = (targetBytes / Double(full.count)).squareRoot()
        let newLong = max(1, Int((Double(max(image.width, image.height)) * ratio).rounded()))
        guard let small = scaled(image, longEdge: newLong),
              let data = encodeJPEGData(small, quality: quality) else {
            return (full, image.width, image.height)
        }
        return (data, small.width, small.height)
    }

    /// Write the image at `url` to `dest` as a JPEG of ~`targetMB`, applying `rotationDegrees` (the app's
    /// clockwise rotation correction, in {0,90,180,270}) so the exported image matches the rotated PDF
    /// page-1 image before straightening: a page-1 image turned level (W42.int-s5, `ReadingCopy`) is the reading
    /// copy, and the exported image stays as photographed, the one copy that keeps the original geometry.
    /// A normal-orientation JPEG that is already at/under the target AND needs no rotation is
    /// copied byte-for-byte (pristine, no re-encode); everything else is decoded (EXIF orientation baked
    /// in), rotated if needed, and re-encoded toward the target. `dest` should be a `.jpg`.
    @discardableResult
    static func writeSizedJPEG(from url: URL, to dest: URL, targetMB: Double, rotationDegrees: Int = 0, quality: Double = 0.9) -> Bool {
        CloudDrivePolicy.withLocalFile(url) {
            let fm = FileManager.default
            // Defense in depth: never destroy the source. Both paths below removeItem(dest) before writing, so
            // if dest resolves to the same file as the source this would delete the original. Treat same-file as
            // a no-op success — the pristine source already is the desired output. (Case-insensitive: APFS/HFS+.)
            if dest.standardizedFileURL.path.compare(url.standardizedFileURL.path, options: .caseInsensitive) == .orderedSame { return true }
            let noRotation = rotationDegrees % 360 == 0
            // Pristine byte-copy fast path — only valid when there is no rotation to bake in.
            if noRotation, targetMB > 0, let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
                let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
                let type = CGImageSourceGetType(src) as? String
                let orientation = props?[kCGImagePropertyOrientation] as? Int ?? 1
                let fileSize = ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? Int.max
                if type == "public.jpeg", orientation == 1, Double(fileSize) <= targetMB * 1_000_000 {
                    try? fm.removeItem(at: dest)
                    if (try? fm.copyItem(at: url, to: dest)) != nil { return true }
                }
            }
            guard let oriented = orientedCGImage(url: url) else { return false }
            let finalImage: CGImage
            if noRotation {
                finalImage = oriented
            } else {
                guard let rotated = rotate(oriented, byDegreesClockwise: rotationDegrees) else { return false }
                finalImage = rotated
            }
            guard let enc = encodeToTargetMB(finalImage, targetMB: targetMB, quality: quality) else { return false }
            try? fm.removeItem(at: dest)
            do { try enc.data.write(to: dest); return true } catch { return false }
        } ?? false
    }

    /// Rotate a CGImage CLOCKWISE by 90/180/270 degrees (0 or a multiple of 360 returns the input
    /// unchanged). Shared by PDFGenerator (PDF page-1 image) and `writeSizedJPEG` (exported original) so
    /// both outputs use an identical rotation convention and never disagree by axis.
    static func rotate(_ image: CGImage, byDegreesClockwise degrees: Int) -> CGImage? {
        let norm = ((degrees % 360) + 360) % 360
        guard norm != 0 else { return image }
        let w = image.width
        let h = image.height
        let radians = -Double(norm) * .pi / 180.0

        let newWidth: Int
        let newHeight: Int
        if norm == 90 || norm == 270 {
            newWidth = h
            newHeight = w
        } else {
            newWidth = w
            newHeight = h
        }

        // Pick a context color space CoreGraphics can actually back. Grayscale → gray+none; RGB →
        // source space + noneSkipLast. Anything else (notably CMYK, whose noneSkipLast context is
        // unsupported and returns nil) is rendered into DeviceRGB — CoreGraphics converts on draw,
        // matching the RGB image the JPEG export path already produces via orientedCGImage.
        let sourceSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let space: CGColorSpace
        let bitmapInfo: UInt32
        if sourceSpace.numberOfComponents == 1 {
            space = sourceSpace
            bitmapInfo = CGImageAlphaInfo.none.rawValue
        } else if sourceSpace.numberOfComponents == 3 {
            space = sourceSpace
            bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
        } else {
            space = CGColorSpaceCreateDeviceRGB()
            bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
        }
        guard let context = CGContext(data: nil, width: newWidth, height: newHeight, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: bitmapInfo) else { return nil }

        context.translateBy(x: CGFloat(newWidth) / 2, y: CGFloat(newHeight) / 2)
        context.rotate(by: radians)
        context.translateBy(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2)
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage()
    }

    /// Decode `url` to a full-resolution, EXIF-oriented CGImage (orientation baked into the pixels).
    static func orientedCGImage(url: URL, maxDimension: Int = .max) -> CGImage? {
        CloudDrivePolicy.withLocalFile(url) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
            let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
            let h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
            let opts: [CFString: Any] = [
                kCGImageSourceThumbnailMaxPixelSize: min(maxDimension, max(w, h) > 0 ? max(w, h) : 100_000),
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        }
    }

    private static func encodeJPEGData(_ image: CGImage, quality: Double) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    /// W46.date-route — the page as the dating image pass sends it: EXIF-oriented, turned upright by the run's
    /// correction, long edge `longEdge` px (never upscaled), JPEG at quality 0.9. nil when the file is not an image.
    static func uprightJPEG(url: URL, rotationDegrees: Int, longEdge: Int) -> Data? {
        // Downsample before turning. Never hold two full-resolution bitmaps to
        // make a small model input. PDF and preservation exports remain full size.
        autoreleasepool {
            guard longEdge > 0, let oriented = orientedCGImage(url: url, maxDimension: longEdge),
                  let upright = rotate(oriented, byDegreesClockwise: rotationDegrees),
                  let small = scaled(upright, longEdge: longEdge) else { return nil }
            return encodeJPEGData(small, quality: 0.9)
        }
    }

    /// W49.proc-gemma-request-verify — the file's own bytes when they are already what `uprightJPEG` would draw: a
    /// single-image 8-bit RGB or grey JPEG with no EXIF turn, no correction from the run and a long edge within `longEdge`.
    /// nil otherwise, so the caller encodes instead. Checked on the bytes read, not the path, so a file replaced
    /// between the check and the read is never sent unchecked.
    static func sourceJPEGIfUpright(url: URL, rotationDegrees: Int, longEdge: Int) -> Data? {
        CloudDrivePolicy.withLocalFile(url) {
            guard ((rotationDegrees % 360) + 360) % 360 == 0,
                  let data = try? Data(contentsOf: url),
                  let src = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetType(src) as String? == "public.jpeg", CGImageSourceGetCount(src) == 1,
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  props[kCGImagePropertyOrientation] == nil || props[kCGImagePropertyOrientation] as? Int == 1,
                  (props[kCGImagePropertyDepth] as? Int ?? 8) == 8,
                  let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
                  w > 0, h > 0, max(w, h) <= longEdge else { return nil }
            let model = props[kCGImagePropertyColorModel] as? String
            guard model == kCGImagePropertyColorModelRGB as String || model == kCGImagePropertyColorModelGray as String
            else { return nil }
            return data
        }
    }

    /// Downscale a CGImage so its long edge is `longEdge` px (never upscales).
    private static func scaled(_ image: CGImage, longEdge: Int) -> CGImage? {
        let w = image.width, h = image.height
        let maxDim = max(w, h)
        guard longEdge > 0, maxDim > longEdge else { return image }
        let ratio = Double(longEdge) / Double(maxDim)
        let nw = max(1, Int((Double(w) * ratio).rounded()))
        let nh = max(1, Int((Double(h) * ratio).rounded()))
        let space = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo: UInt32 = space.numberOfComponents == 1
            ? CGImageAlphaInfo.none.rawValue
            : CGImageAlphaInfo.noneSkipLast.rawValue
        guard let ctx = CGContext(data: nil, width: nw, height: nh, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: bitmapInfo) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        return ctx.makeImage()
    }
}
