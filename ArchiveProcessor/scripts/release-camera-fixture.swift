// Feed a real QR and a readable document to the emulator's back camera. The QR contains a
// throwaway test-session bearer, never the owner's saved pairing code.
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let args = CommandLine.arguments
guard args.count == 5, let token = readLine(), !token.isEmpty, let port = Int(args[2]) else {
    fail("Camera fixture requires a document, port, host and output path, with the scratch bearer on stdin.")
}
guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let doc = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fail("Could not load the fixture document.") }

let payload = try JSONSerialization.data(withJSONObject: [
    "host": args[3], "port": port, "token": token, "name": "Release E2E",
])
let filter = CIFilter.qrCodeGenerator()
filter.message = payload
guard let code = filter.outputImage,
      let pixels = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(code, from: code.extent)
else { fail("Could not draw the fixture QR.") }

guard let canvas = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8,
                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
else { fail("Could not allocate the camera frame.") }
canvas.setFillColor(gray: 1, alpha: 1)
canvas.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
canvas.draw(doc, in: CGRect(x: 240, y: 0, width: 763, height: 1080))
// The ap_test36 portrait preview shows the left-middle portion of the camera feed.
// Put the QR beside the bottom of the memo, inside that visible region.
// An integer scale preserves sharp QR edges. The white canvas supplies the quiet zone.
let side = pixels.width * 10
canvas.interpolationQuality = .none
canvas.draw(pixels, in: CGRect(x: 630 - side / 2, y: 90, width: side, height: side))
guard let frame = canvas.makeImage(),
      let output = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[4]) as CFURL,
                                                    UTType.png.identifier as CFString, 1, nil)
else { fail("Could not prepare PNG output.") }
CGImageDestinationAddImage(output, frame, nil)
guard CGImageDestinationFinalize(output) else { fail("Could not write the camera fixture.") }
