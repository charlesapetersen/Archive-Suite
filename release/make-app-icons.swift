#!/usr/bin/env swift
// make-app-icons.swift — draw the Archive Lab (I1 Cut Corner) app icons (W50.rc-branding-trademark-icons).
// Usage:
//   swift release/make-app-icons.swift sheet <out.png>          preview sheet: all 5 icons at 256 px + Dock sizes
//   swift release/make-app-icons.swift install [repo]           write macOS AppIcons (Processor, Reader, Notebook) + suite icon
//   swift release/make-app-icons.swift android [repo]           write Capture adaptive + legacy icons into Android mipmaps
//   swift release/make-app-icons.swift ios [repo]               write Capture 1024 px icon into iPhone AppIcon
//   swift release/make-app-icons.swift all [repo]               install macOS + Android + iOS + suite icon in one pass
// Offscreen CoreGraphics + ImageIO only: it opens no window, so it is safe unattended.
// Design system: I1 Cut Corner (owner-approved 2026-12-13, W50.rc-branding-trademark-icons).
// Palette: charcoal #242424, parchment #ede4d5, cream #f6f2eb, terracotta #ce4f25, cerulean #229fe2,
//          amber #e8a838, warm highlight #f6e2c2, tan rule #bcb5a7.
import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

let S: CGFloat = 1024   // design canvas; y runs DOWN (context is flipped in render helpers)

enum MacApp: String, CaseIterable {
    case processor = "Processor"
    case reader = "Reader"
    case notes = "Notes"

    var folderName: String { "Archive\(rawValue)" }
    var displayName: String { self == .notes ? "Notebook" : rawValue }
}

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(
        red: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: a
    )
}

// Archive Lab I1 Cut Corner palette
let cCharcoal  = rgb(0x242424)
let cParchment = rgb(0xEDE4D5)
let cCream     = rgb(0xF6F2EB)
let cOrange    = rgb(0xCE4F25)
let cBlue      = rgb(0x229FE2)
let cAmber     = rgb(0xE8A838)
let cHighlight = rgb(0xF6E2C2)
let cTan       = rgb(0xBCB5A7)

// MARK: drawing primitives

func rr(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func poly(_ pts: [(CGFloat, CGFloat)]) -> CGPath {
    let p = CGMutablePath()
    guard let first = pts.first else { return p }
    p.move(to: CGPoint(x: first.0, y: first.1))
    for pt in pts.dropFirst() { p.addLine(to: CGPoint(x: pt.0, y: pt.1)) }
    p.closeSubpath()
    return p
}

func fill(_ c: CGContext, _ path: CGPath, _ color: CGColor, shadow: CGFloat = 0) {
    c.saveGState()
    if shadow > 0 {
        c.setShadow(offset: CGSize(width: 0, height: -shadow * 0.5), blur: shadow, color: rgb(0x000000, 0.28))
    }
    c.addPath(path)
    c.setFillColor(color)
    c.fillPath()
    c.restoreGState()
}

func fillRect(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: CGColor) {
    c.setFillColor(color)
    c.fill(CGRect(x: x, y: y, width: w, height: h))
}

func fillCircle(_ c: CGContext, cx: CGFloat, cy: CGFloat, r: CGFloat, _ color: CGColor) {
    c.setFillColor(color)
    c.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
}

func strokePath(_ c: CGContext, _ path: CGPath, _ color: CGColor, _ w: CGFloat, cap: CGLineCap = .butt, join: CGLineJoin = .miter) {
    c.saveGState()
    c.addPath(path)
    c.setStrokeColor(color)
    c.setLineWidth(w)
    c.setLineCap(cap)
    c.setLineJoin(join)
    c.strokePath()
    c.restoreGState()
}

// MARK: I1 Cut Corner full-bleed 1024x1024 artworks

/// Archive Lab (Suite): three overlapping cut-corner sheets on charcoal.
func drawSuiteArtwork(_ c: CGContext) {
    fillRect(c, 0, 0, S, S, cCharcoal)
    fill(c, poly([(250, 250), (550, 250), (610, 310), (610, 610), (250, 610)]), cBlue)
    fill(c, poly([(330, 330), (630, 330), (690, 390), (690, 690), (330, 690)]), cOrange)
    fill(c, poly([(414, 414), (714, 414), (774, 474), (774, 774), (414, 774)]), cCream)
    fillRect(c, 474, 560, 240, 44, cCharcoal)
    fillRect(c, 474, 650, 150, 44, cOrange)
}

/// Archive Capture background (Android adaptive background layer).
func drawCaptureBackground(_ c: CGContext) {
    fillRect(c, 0, 0, S, S, cOrange)
}

/// Archive Capture foreground: viewfinder brackets + concentric lens (fits inside 66% adaptive safe circle).
func drawCaptureForeground(_ c: CGContext) {
    let corners: [[(CGFloat, CGFloat)]] = [
        [(260, 420), (260, 260), (420, 260)],
        [(604, 260), (764, 260), (764, 420)],
        [(764, 604), (764, 764), (604, 764)],
        [(420, 764), (260, 764), (260, 604)],
    ]
    for pts in corners {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
        p.addLine(to: CGPoint(x: pts[1].0, y: pts[1].1))
        p.addLine(to: CGPoint(x: pts[2].0, y: pts[2].1))
        strokePath(c, p, cCream, 60, cap: .butt, join: .miter)
    }
    fillCircle(c, cx: 512, cy: 512, r: 160, cCharcoal)
    fillCircle(c, cx: 512, cy: 512, r: 108, cCream)
    fillCircle(c, cx: 512, cy: 512, r: 56, cBlue)
    fillRect(c, 560, 440, 36, 36, cCream)
}

func drawCaptureArtwork(_ c: CGContext) {
    drawCaptureBackground(c)
    drawCaptureForeground(c)
}

/// Archive Processor: cut-corner page on cerulean with terracotta OCR scan bar.
func drawProcessorArtwork(_ c: CGContext) {
    fillRect(c, 0, 0, S, S, cBlue)
    fill(c, poly([(330, 212), (594, 212), (694, 312), (694, 812), (330, 812)]), cCream)
    fillRect(c, 384, 300, 170, 40, cCharcoal)
    fillRect(c, 384, 380, 260, 40, cCharcoal)
    fillRect(c, 384, 620, 260, 40, cCharcoal)
    fillRect(c, 384, 700, 200, 40, cCharcoal)
    fillRect(c, 270, 470, 484, 84, cOrange)
}

/// Archive Reader: open book spread on parchment with terracotta magnifier highlighting a line.
func drawReaderArtwork(_ c: CGContext) {
    fillRect(c, 0, 0, S, S, cParchment)
    fillRect(c, 206, 290, 612, 400, cCharcoal)
    fillRect(c, 236, 320, 262, 340, cCream)
    fillRect(c, 526, 320, 262, 340, cCream)
    fillRect(c, 276, 370, 182, 36, cBlue)
    fillRect(c, 276, 440, 182, 36, cTan)
    fillRect(c, 276, 510, 120, 36, cTan)
    fillRect(c, 566, 370, 182, 36, cTan)
    fillRect(c, 566, 440, 120, 36, cTan)
    let handle = CGMutablePath()
    handle.move(to: CGPoint(x: 690, y: 680))
    handle.addLine(to: CGPoint(x: 790, y: 780))
    strokePath(c, handle, cOrange, 72, cap: .butt)
    fillCircle(c, cx: 610, cy: 580, r: 130, cHighlight)
    let lens = CGPath(ellipseIn: CGRect(x: 610 - 130, y: 580 - 130, width: 260, height: 260), transform: nil)
    strokePath(c, lens, cOrange, 52)
    fillRect(c, 540, 560, 140, 36, cBlue)
}

/// Archive Notebook: cut-corner notecard on warm amber with diagonal cerulean pencil.
func drawNotebookArtwork(_ c: CGContext) {
    fillRect(c, 0, 0, S, S, cAmber)
    fill(c, poly([(240, 270), (700, 270), (700, 690), (300, 750), (240, 690)]), cCream)
    fillRect(c, 240, 270, 460, 70, cOrange)
    fillRect(c, 290, 400, 320, 34, cCharcoal)
    fillRect(c, 290, 470, 260, 34, cTan)
    fillRect(c, 290, 540, 300, 34, cTan)
    fillRect(c, 290, 610, 180, 34, cTan)
    c.saveGState()
    c.translateBy(x: 640, y: 610)
    c.rotate(by: -45 * .pi / 180)
    fillRect(c, -110, -48, 270, 96, cBlue)
    fillRect(c, 160, -48, 40, 96, cCharcoal)
    fillRect(c, -110, -48, 30, 96, cCharcoal)
    fill(c, poly([(-110, -48), (-110, 48), (-210, 0)]), cHighlight)
    fill(c, poly([(-174, -16), (-174, 16), (-210, 0)]), cCharcoal)
    c.restoreGState()
}

// MARK: rendering

func context(_ w: Int, _ h: Int, opaque: Bool = false) -> CGContext {
    let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
    return CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue
    )!
}

/// Render a macOS icon: standard 824x824 rounded-square tile centered in 1024x1024 with Big Sur drop shadow.
func renderMac(px: Int, _ drawArtwork: (CGContext) -> Void) -> CGImage {
    let big = context(1024, 1024)
    big.translateBy(x: 0, y: 1024); big.scaleBy(x: 1, y: -1)
    let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = rr(tileRect, 186)
    fill(big, tilePath, cCharcoal, shadow: 24)
    big.saveGState()
    big.addPath(tilePath)
    big.clip()
    big.translateBy(x: 100, y: 100)
    big.scaleBy(x: 824 / S, y: 824 / S)
    drawArtwork(big)
    big.restoreGState()
    let full = big.makeImage()!
    if px == 1024 { return full }
    let small = context(px, px)
    small.interpolationQuality = .high
    small.draw(full, in: CGRect(x: 0, y: 0, width: px, height: px))
    return small.makeImage()!
}

/// Render an Android adaptive layer (108 dp) or legacy icon (48 dp).
let androidVisible: CGFloat = S * 72 / 108

func renderAndroidLayer(px: Int, _ body: (CGContext) -> Void) -> CGImage {
    let big = context(1024, 1024)
    big.translateBy(x: 0, y: 1024); big.scaleBy(x: 1, y: -1)
    body(big)
    let full = big.makeImage()!
    let small = context(px, px)
    small.interpolationQuality = .high
    small.draw(full, in: CGRect(x: 0, y: 0, width: px, height: px))
    return small.makeImage()!
}

func renderAndroidLegacy(px: Int, round: Bool) -> CGImage {
    renderAndroidLayer(px: px) { c in
        let r = CGRect(x: 0, y: 0, width: S, height: S)
        c.addPath(round ? CGPath(ellipseIn: r, transform: nil) : rr(r, S * 186 / 824))
        c.clip()
        let z = S / androidVisible
        c.translateBy(x: S / 2, y: S / 2); c.scaleBy(x: z, y: z); c.translateBy(x: -S / 2, y: -S / 2)
        drawCaptureArtwork(c)
    }
}

/// Render iPhone App Store icon: 1024x1024 opaque full-bleed square.
func renderIOS() -> CGImage {
    let c = context(1024, 1024, opaque: true)
    c.translateBy(x: 0, y: 1024); c.scaleBy(x: 1, y: -1)
    drawCaptureArtwork(c)
    return c.makeImage()!
}

func writePNG(_ img: CGImage, _ url: URL) {
    let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, img, nil)
    guard CGImageDestinationFinalize(d) else { fatalError("could not write \(url.path)") }
}

func artwork(for app: MacApp) -> (CGContext) -> Void {
    switch app {
    case .processor: return drawProcessorArtwork
    case .reader:    return drawReaderArtwork
    case .notes:     return drawNotebookArtwork
    }
}

// MARK: installers

func installMac(_ repo: URL) {
    for app in MacApp.allCases {
        let dir = repo.appendingPathComponent("\(app.folderName)/macOS/Sources/\(app.folderName)/Assets.xcassets/AppIcon.appiconset")
        guard FileManager.default.fileExists(atPath: dir.path) else { fatalError("no icon set at \(dir.path)") }
        for pt in [16, 32, 128, 256, 512] {
            writePNG(renderMac(px: pt, artwork(for: app)), dir.appendingPathComponent("icon_\(pt)x\(pt).png"))
            writePNG(renderMac(px: pt * 2, artwork(for: app)), dir.appendingPathComponent("icon_\(pt)x\(pt)@2x.png"))
        }
        print("wrote I1 Cut Corner (\(app.displayName)) into \(dir.path)")
    }
    let suiteOut = repo.appendingPathComponent("release/archive-lab-icon.png")
    writePNG(renderMac(px: 1024, drawSuiteArtwork), suiteOut)
    print("wrote Archive Lab suite icon to \(suiteOut.path)")
}

func installAndroid(_ repo: URL) {
    let res = repo.appendingPathComponent("ArchiveProcessor/ArchiveCapture/app/src/main/res")
    for (dpi, scale) in [("mdpi", 1.0), ("hdpi", 1.5), ("xhdpi", 2.0), ("xxhdpi", 3.0), ("xxxhdpi", 4.0)] {
        let dir = res.appendingPathComponent("mipmap-\(dpi)")
        guard FileManager.default.fileExists(atPath: dir.path) else { fatalError("no mipmap folder at \(dir.path)") }
        let layer = Int(108 * scale), legacy = Int(48 * scale)
        writePNG(renderAndroidLayer(px: layer, drawCaptureBackground), dir.appendingPathComponent("ic_launcher_background.png"))
        writePNG(renderAndroidLayer(px: layer, drawCaptureForeground), dir.appendingPathComponent("ic_launcher_foreground.png"))
        writePNG(renderAndroidLegacy(px: legacy, round: false), dir.appendingPathComponent("ic_launcher.png"))
        writePNG(renderAndroidLegacy(px: legacy, round: true), dir.appendingPathComponent("ic_launcher_round.png"))
    }
    print("wrote I1 Cut Corner Capture launcher icons into \(res.path)")
}

func installIOS(_ repo: URL) {
    let dir = repo.appendingPathComponent("ArchiveProcessor/ArchiveCaptureiOS/Sources/ArchiveCaptureiOS/Assets.xcassets/AppIcon.appiconset")
    guard FileManager.default.fileExists(atPath: dir.path) else { fatalError("no icon set at \(dir.path)") }
    writePNG(renderIOS(), dir.appendingPathComponent("icon_1024.png"))
    print("wrote I1 Cut Corner Capture iOS icon into \(dir.path)")
}

func label(_ c: CGContext, _ s: String, x: CGFloat, y: CGFloat, size: CGFloat, color: CGColor) {
    let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, size, nil)
    let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
    ]))
    c.textPosition = CGPoint(x: x, y: y)
    CTLineDraw(l, c)
}

func sheetImage() -> CGImage {
    let W = 1500, H = 420
    let c = context(W, H, opaque: true)
    c.setFillColor(rgb(0xF4F4F6)); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
    label(c, "Archive Lab — I1 Cut Corner", x: 24, y: CGFloat(H - 44), size: 28, color: rgb(0x222222))
    let items: [(String, (CGContext) -> Void)] = [
        ("Archive Lab", drawSuiteArtwork),
        ("Capture", drawCaptureArtwork),
        ("Processor", drawProcessorArtwork),
        ("Reader", drawReaderArtwork),
        ("Notebook", drawNotebookArtwork),
    ]
    for (j, item) in items.enumerated() {
        let x = CGFloat(24 + j * 290)
        c.draw(renderMac(px: 256, item.1), in: CGRect(x: x, y: 80, width: 256, height: 256))
        label(c, item.0, x: x + 60, y: 44, size: 18, color: rgb(0x444444))
    }
    return c.makeImage()!
}

let args = CommandLine.arguments
let repo = URL(fileURLWithPath: args.count > 2 ? args[2] : FileManager.default.currentDirectoryPath)
switch args.count > 1 ? args[1] : "" {
case "sheet" where args.count == 3:
    writePNG(sheetImage(), URL(fileURLWithPath: args[2]))
case "install":
    installMac(repo)
case "android":
    installAndroid(repo)
case "ios":
    installIOS(repo)
case "all":
    installMac(repo)
    installAndroid(repo)
    installIOS(repo)
default:
    FileHandle.standardError.write("usage: make-app-icons.swift sheet <out.png> | install [repo] | android [repo] | ios [repo] | all [repo]\n".data(using: .utf8)!)
    exit(2)
}
