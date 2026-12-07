import CoreGraphics

struct RectIn: Codable {
    let x: Double, y: Double, w: Double, h: Double

    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }

    init(_ rect: CGRect) {
        x = rect.minX
        y = rect.minY
        w = rect.width
        h = rect.height
    }
}
struct LineIn: Codable { let text: String; let box: RectIn }
struct SiteIn: Codable { let label: String; let box: RectIn }
