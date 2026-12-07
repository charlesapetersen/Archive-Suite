#!/usr/bin/env swift
// make-dmg-background.swift — render the Archive Suite DMG window background.
// Usage: swift make-dmg-background.swift [--notarized] [out.png]   (default: ./dmg-background.png)
// Runs on the dev Mac only (uses AppKit). Matches the 760x520 Finder window layout in
// build-suite-dmg.sh: three apps + arrow + Applications in Row 1, divider + Optional Tools &
// Licensing (Agent Tools, libusb Notice.txt, libusb Relink Kit.zip) in Row 2.
import AppKit

let W: CGFloat = 760, H: CGFloat = 520   // matches the Finder window content size in build-suite-dmg.sh
let args = Array(CommandLine.arguments.dropFirst())
let notarized = args.contains("--notarized")
let out = args.first { !$0.hasPrefix("--") } ?? "dmg-background.png"

let img = NSImage(size: NSSize(width: W, height: H))
img.lockFocus()

// Background: soft vertical gradient (AppKit origin is bottom-left; y increases upward).
NSGradient(colors: [
    NSColor(calibratedRed: 0.968, green: 0.976, blue: 0.996, alpha: 1),
    NSColor(calibratedRed: 0.895, green: 0.922, blue: 0.970, alpha: 1),
])!.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)

func draw(_ s: String, cx: CGFloat, yTop: CGFloat, size: CGFloat, weight: NSFont.Weight, white: CGFloat, alpha: CGFloat = 1) {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: NSColor(calibratedWhite: white, alpha: alpha),
    ]
    let str = NSAttributedString(string: s, attributes: attrs)
    let sz = str.size()
    // yTop is measured from the TOP of the image; convert to AppKit's bottom-left origin.
    str.draw(at: NSPoint(x: cx - sz.width / 2, y: H - yTop - sz.height))
}

// Title + subtitle near the top.
draw("Archive Suite", cx: W/2, yTop: 28, size: 32, weight: .bold, white: 0.13)
draw("Drag all three apps into the Applications folder", cx: W/2, yTop: 72, size: 14.5, weight: .regular, white: 0.30)

// Right-pointing arrow between ArchiveNotes.app (x=410) and Applications (x=645), aligned with Row 1 (yTop=190).
let midY = H - 190
let x0: CGFloat = 486, x1: CGFloat = 574, headW: CGFloat = 20, shaftH: CGFloat = 9
NSColor(calibratedRed: 0.30, green: 0.46, blue: 0.78, alpha: 0.85).setFill()
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: x0, y: midY - shaftH/2))
arrow.line(to: NSPoint(x: x1 - headW, y: midY - shaftH/2))
arrow.line(to: NSPoint(x: x1 - headW, y: midY - shaftH))
arrow.line(to: NSPoint(x: x1, y: midY))
arrow.line(to: NSPoint(x: x1 - headW, y: midY + shaftH))
arrow.line(to: NSPoint(x: x1 - headW, y: midY + shaftH/2))
arrow.line(to: NSPoint(x: x0, y: midY + shaftH/2))
arrow.close()
arrow.fill()

// Subtle hairline divider + calm label separating Row 1 (apps) from Row 2 (extras & licensing).
let dividerY = H - 294
NSColor(calibratedWhite: 0.25, alpha: 0.14).setFill()
NSRect(x: 64, y: dividerY, width: W - 128, height: 1).fill()
draw("Optional Tools & Open-Source Licensing", cx: W/2, yTop: 306, size: 12, weight: .medium, white: 0.36)

// Footer: macOS 15+ Gatekeeper note for unsigned/self-signed builds (omitted for notarized Developer ID DMGs).
if !notarized {
    draw("Unsigned build: open each app, then System Settings ▸ Privacy & Security ▸ Open Anyway",
         cx: W/2, yTop: H - 28, size: 11, weight: .medium, white: 0.38)
}

img.unlockFocus()

guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write("failed to render PNG\n".data(using: .utf8)!); exit(1)
}
try! png.write(to: URL(fileURLWithPath: out))
print("wrote \(out) (\(Int(W))x\(Int(H)))")
