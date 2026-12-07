#if DEBUG
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum FacingSpreadFixture {
    enum Shape { case spread, crease, single }
    static let width = 960
    static let height = 640

    static func image(shape: Shape = .spread, top: Int = 480, bottom: Int = 480,
                      crossing: Bool = false, diagonalInk: Bool = false, pale: Bool = false, bowed: Bool = false,
                      tilted: Bool = false) -> CGImage {
        let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        func fill(_ rectangle: CGRect, shade: CGFloat) {
            canvas.setFillColor(gray: shade, alpha: 1)
            canvas.fill(rectangle)
        }
        func seam(_ y: Int) -> Int {
            let bow = bowed ? Int(40 * sin(Double(y) / Double(height) * .pi)) : 0
            return top + (bottom - top) * y / height + bow
        }
        fill(CGRect(x: 0, y: 0, width: width, height: height), shade: 0.18)
        let upper = seam(70), lower = seam(570)
        for x in 54..<906 {
            let head = shape == .spread ? max(0, 26 - abs(upper - x) / 2) : 0
            let foot = shape == .spread ? max(0, 26 - abs(lower - x) / 2) : 0
            fill(CGRect(x: x, y: 58 + foot, width: 1, height: 524 - head - foot), shade: 0.94)
        }
        if !pale && shape != .single {
            for y in 75..<565 {
                for dx in -13...13 {
                    let x = seam(y) + dx
                    if y >= 58 + (shape == .spread ? max(0, 26 - abs(upper - x) / 2) : 0),
                       y < 582 - (shape == .spread ? max(0, 26 - abs(lower - x) / 2) : 0) {
                        fill(CGRect(x: x, y: height - y - 1, width: 1, height: 1),
                             shade: 0.51 + 0.43 * CGFloat(abs(dx)) / 13)
                    }
                }
            }
        }

        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 32, nil)
        func title(_ text: String, x: Int) {
            let label = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font
            ])
            canvas.saveGState()
            canvas.translateBy(x: CGFloat(x), y: 442)
            if tilted { canvas.rotate(by: .pi / 75) }
            canvas.textPosition = .zero
            CTLineDraw(CTLineCreateWithAttributedString(label), canvas)
            canvas.restoreGState()
        }
        title("LEFT LEAF", x: 120)
        title("RIGHT LEAF", x: 600)
        for y in stride(from: 190, through: 390, by: 24) {
            fill(CGRect(x: 120, y: y, width: 220 - y % 43, height: 3), shade: 0.15)
            fill(CGRect(x: 600, y: y, width: 190 - y % 31, height: 3), shade: 0.25)
        }
        if crossing { fill(CGRect(x: 370, y: 314, width: 230, height: 4), shade: 0.1) }
        if diagonalInk {
            for y in 279..<351 {
                fill(CGRect(x: seam(height - y) + (y - 315) / 2, y: y, width: 2, height: 1), shade: 0.1)
            }
        }
        return canvas.makeImage()!
    }

    static func encoded(_ image: CGImage, type: UTType = .png, orientation: Int = 1) throws -> Data {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(writer, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }
}
#endif
