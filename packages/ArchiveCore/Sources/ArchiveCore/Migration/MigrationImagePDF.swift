import CoreGraphics
import Foundation
import ImageIO

/// Wrap full-resolution images in their reviewed page order. The original image files are filed
/// separately in Preservation, independently of the PDF's colour representation.
enum MigrationImagePDF {
    static func wrap(_ inputs: [MigrationImport.Input]) throws -> Data {
        let bytes = NSMutableData()
        guard !inputs.isEmpty, let consumer = CGDataConsumer(data: bytes),
              let pdf = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            throw MigrationError.invalid("Could not start an image PDF.")
        }
        do {
            defer { pdf.closePDF() }
            for input in inputs {
                try Task.checkCancellation()
                try autoreleasepool { try append(input, to: pdf) }
            }
        }
        return bytes as Data
    }

    private static func append(_ input: MigrationImport.Input, to pdf: CGContext) throws {
        guard let source = CGImageSourceCreateWithData(try input.bytes() as CFData, nil), CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0,
              width <= 100_000_000 / height,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw MigrationError.invalid("Could not wrap the full-resolution image: \(input.file.path)")
        }

        func dpi(_ key: CFString) -> Double {
            (properties[key] as? Double).flatMap { $0 > 1 && $0 <= 4800 ? $0 : nil } ?? 72
        }
        let orientation = (properties[kCGImagePropertyOrientation] as? Int) ?? 1
        let turns = (5...8).contains(orientation)
        let horizontal = Double(image.width) * 72 / dpi(kCGImagePropertyDPIWidth)
        let vertical = Double(image.height) * 72 / dpi(kCGImagePropertyDPIHeight)
        var box = CGRect(x: 0, y: 0, width: turns ? vertical : horizontal, height: turns ? horizontal : vertical)
        let boxData = withUnsafeBytes(of: &box) { Data($0) }
        pdf.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
        pdf.saveGState()
        pdf.scaleBy(x: box.width, y: box.height)
        pdf.concatenate(transform(orientation))
        pdf.interpolationQuality = .none
        pdf.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        pdf.restoreGState()
        pdf.endPDFPage()
    }

    /// EXIF orientation in the PDF's bottom-left coordinate system, applied to a unit rectangle.
    private static func transform(_ orientation: Int) -> CGAffineTransform {
        switch orientation {
        case 2: .init(a: -1, b: 0, c: 0, d: 1, tx: 1, ty: 0)
        case 3: .init(a: -1, b: 0, c: 0, d: -1, tx: 1, ty: 1)
        case 4: .init(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 1)
        case 5: .init(a: 0, b: -1, c: -1, d: 0, tx: 1, ty: 1)
        case 6: .init(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 1)
        case 7: .init(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case 8: .init(a: 0, b: 1, c: -1, d: 0, tx: 1, ty: 0)
        default: .identity
        }
    }
}
