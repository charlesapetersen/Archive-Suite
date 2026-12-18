// W46.p23-box-folder-turned-photos — does turning a photo upright with PP-LCNet before the router keep the folder
// labels the router misses when they are turned? For every validation and test photo and each clockwise turn, reads
// the router on the turned photo as stored (the app path in `coreml_parity_app.swift`), asks the app's own
// `RotationLCNet` for the correction, and reads the router again on the corrected photo.
// usage (under the heavy lock):
//   swiftc -parse-as-library -O macOS/Sources/ArchiveProcessor/OCR/VisionQueue.swift \
//     macOS/Sources/ArchiveProcessor/OCR/RotationLCNet.swift \
//     scripts/segbench/box_folder_detector/turned_photos_app.swift -o /tmp/turned-photos
//   /tmp/turned-photos <BoxFolderDetector.mlpackage> <PPLCNetDocOri.mlpackage> <data dir> <coreml-parity.json> <out.json>
// Output: {file: {"<turn>": [LCNet correction, router document probability as stored, after the correction]}}.
// Scored by `turned_photos.py`.
import CoreGraphics
import CoreML
import Foundation
import ImageIO

@main
struct TurnedPhotos {
    static func main() throws {
        let args = CommandLine.arguments
        let (pkg, lcnet, data, inJSON, outJSON) = (args[1], args[2], args[3], args[4], args[5])
        RotationLCNet.modelURLOverride = try MLModel.compileModel(at: URL(fileURLWithPath: lcnet))
        guard RotationLCNet.isAvailable else { fatalError("PP-LCNet did not load") }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        let model = try MLModel(contentsOf: try MLModel.compileModel(at: URL(fileURLWithPath: pkg)), configuration: config)
        let constraint = model.modelDescription.inputDescriptionsByName["image"]!.imageConstraint!

        func document(_ image: CGImage) -> Double? {
            guard let sq = squash(image),
                  let value = try? MLFeatureValue(cgImage: sq, constraint: constraint, options: nil),
                  let provider = try? MLDictionaryFeatureProvider(dictionary: ["image": value]),
                  let res = try? model.prediction(from: provider),
                  let probs = res.featureValue(for: "classLabel_probs")?.dictionaryValue as? [String: Double]
            else { return nil }
            return probs["document"] ?? 0
        }

        let doc = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: inJSON))) as! [String: Any]
        let photos = doc["photos"] as! [String: [[String: Any]]]
        var out: [String: [String: [Double]]] = [:]
        for (_, rows) in photos {
            for row in rows {
                let file = row["file"] as! String
                autoreleasepool {
                    guard let img = oriented(URL(fileURLWithPath: "\(data)/\(file)"), maxDimension: 256) else {
                        FileHandle.standardError.write("no image: \(file)\n".data(using: .utf8)!); return
                    }
                    var turns: [String: [Double]] = [:]
                    for turn in [0, 90, 180, 270] {
                        guard let stored = rotated(img, clockwise: turn), let asStored = document(stored),
                              let input = RotationLCNet.input(from: stored),
                              let p = RotationLCNet.probabilities(for: input),
                              let top = p.indices.max(by: { p[$0] < p[$1] }) else { continue }
                        let correction = (360 - top * 90) % 360
                        guard let upright = rotated(stored, clockwise: correction), let after = document(upright) else { continue }
                        turns["\(turn)"] = [Double(correction), asStored, after]
                    }
                    if turns.count == 4 { out[file] = turns }
                    else { FileHandle.standardError.write("no reading: \(file)\n".data(using: .utf8)!) }
                }
            }
        }
        try JSONSerialization.data(withJSONObject: out).write(to: URL(fileURLWithPath: outJSON))
        print("read \(out.count) photos")
    }

    // As `coreml_parity_app.swift` (and `ImageEncoding.rotate`): Quartz's y axis points up, so clockwise is negative.
    static func rotated(_ image: CGImage, clockwise degrees: Int) -> CGImage? {
        guard degrees != 0 else { return image }
        let (w, h) = (image.width, image.height)
        let (ow, oh) = degrees % 180 == 0 ? (w, h) : (h, w)
        guard let ctx = CGContext(data: nil, width: ow, height: oh, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.translateBy(x: CGFloat(ow) / 2, y: CGFloat(oh) / 2)
        ctx.rotate(by: -Double(degrees) * .pi / 180)
        ctx.draw(image, in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h)))
        return ctx.makeImage()
    }

    static func oriented(_ url: URL, maxDimension: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let opts: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: min(maxDimension, max(w, h) > 0 ? max(w, h) : 100_000),
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    static func squash(_ image: CGImage) -> CGImage? {
        guard let context = CGContext(data: nil, width: 224, height: 224, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: 224, height: 224))
        return context.makeImage()
    }
}
