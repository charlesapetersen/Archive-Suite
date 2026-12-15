#if DEBUG
import SwiftUI
import XCTest

final class ScanPreviewTests: XCTestCase {
    @MainActor
    func testFitsAndClampsPanAfterZoomAndResize() {
        let viewport = CGSize(width: 300, height: 300)
        let fit = ZoomableImageView.fitSize(CGSize(width: 100, height: 200), in: viewport)
        XCTAssertEqual(fit, CGSize(width: 150, height: 300))
        XCTAssertEqual(ZoomableImageView.clampZoom(0.5), 1)
        XCTAssertEqual(ZoomableImageView.clampZoom(9), 8)

        let pan = PanState()
        pan.update(zoom: 3, fit: fit, viewport: viewport, anchorTop: false)
        pan.setOffset(width: 500, height: -200)
        pan.commit()
        XCTAssertEqual(pan.last, CGSize(width: 75, height: -200))
        pan.update(zoom: 3, fit: fit, viewport: CGSize(width: 500, height: 500), anchorTop: false)
        XCTAssertEqual(pan.offset, CGSize(width: 0, height: -200))
        pan.update(zoom: 1, fit: fit, viewport: viewport, anchorTop: false)
        XCTAssertEqual(pan.offset, .zero)
    }

    @MainActor
    func testScanRendersAtFitAndChangesPixelsWhenPanned() throws {
        let size = CGSize(width: 80, height: 140)
        let fixture = VStack(spacing: 0) { Color.black; Color.white; Color.black }
            .frame(width: size.width, height: size.height)
        let bitmap = try XCTUnwrap(ImageRenderer(content: fixture).cgImage)
        let scan = NSImage(cgImage: bitmap, size: size)

        func render(zoom: CGFloat, offset: CGSize) throws -> NSBitmapImageRep {
            let view = ScanPreviewImage(image: scan, fit: size, zoom: zoom, offset: offset)
                .frame(width: 200, height: 140)
                .background(.gray)
                .clipped()
            return NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: view).cgImage))
        }

        let fit = try render(zoom: 1, offset: .zero)
        XCTAssertEqual(fit.pixelsWide, 200)
        let center = try XCTUnwrap(fit.colorAt(x: 100, y: 70)?.usingColorSpace(.deviceRGB))
        let top = try XCTUnwrap(fit.colorAt(x: 100, y: 10)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(center.redComponent, 0.9)
        XCTAssertLessThan(top.redComponent, 0.1)

        let panned = try render(zoom: 3, offset: CGSize(width: 0, height: -120))
        let shifted = try XCTUnwrap(panned.colorAt(x: 100, y: 70)?.usingColorSpace(.deviceRGB))
        XCTAssertLessThan(shifted.redComponent, 0.1)
    }
}
#endif
