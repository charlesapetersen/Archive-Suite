// W46.p23-box-folder-coreml-parity — the app's own read path for the parity replay: the same steps as
// `BoxFolderDetector.read` (ImageIO thumbnail at 256 px with the EXIF transform, Core Graphics squash to 224 x 224
// at high interpolation, MLFeatureValue from the model's image constraint, CPU and Neural Engine).
// usage: swift coreml_parity_app.swift <BoxFolderDetector.mlpackage> <data dir> <coreml-parity.json> <out.json>
//        [cpu|ane] [degrees clockwise]
// (run under the heavy lock; coreml_parity.py --app <out.json> scores the result against the other arms; `cpu` reads
// on `.cpuOnly` instead of the app's CPU and Neural Engine, and a turn rotates the thumbnail before the squash as
// `BoxFolderDetector.read(photo:rotation:)` does, W46.p23-box-folder-threshold-batch)
import CoreGraphics
import CoreML
import Foundation
import ImageIO

let args = CommandLine.arguments
let (pkg, data, inJSON, outJSON) = (args[1], args[2], args[3], args[4])
let compiled = try MLModel.compileModel(at: URL(fileURLWithPath: pkg))
let config = MLModelConfiguration()
config.computeUnits = args.count > 5 && args[5] == "cpu" ? .cpuOnly : .cpuAndNeuralEngine
let model = try MLModel(contentsOf: compiled, configuration: config)
let constraint = model.modelDescription.inputDescriptionsByName["image"]!.imageConstraint!
let turn = args.count > 6 ? ((Int(args[6])! % 360) + 360) % 360 : 0

// Quartz's y axis points up, so a clockwise turn is a negative angle (as `ImageEncoding.rotate`).
func rotated(_ image: CGImage, clockwise degrees: Int) -> CGImage? {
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

func oriented(_ url: URL, maxDimension: Int) -> CGImage? {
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

func squash(_ image: CGImage) -> CGImage? {
    guard let context = CGContext(data: nil, width: 224, height: 224, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { return nil }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: 224, height: 224))
    return context.makeImage()
}

let doc = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: inJSON))) as! [String: Any]
let photos = doc["photos"] as! [String: [[String: Any]]]
var out: [String: [Double]] = [:]
for (_, rows) in photos {
    for row in rows {
        let file = row["file"] as! String
        autoreleasepool {
            guard let img = oriented(URL(fileURLWithPath: "\(data)/\(file)"), maxDimension: 256),
                  let upright = rotated(img, clockwise: turn),
                  let sq = squash(upright),
                  let value = try? MLFeatureValue(cgImage: sq, constraint: constraint, options: nil),
                  let provider = try? MLDictionaryFeatureProvider(dictionary: ["image": value]),
                  let res = try? model.prediction(from: provider),
                  let probs = res.featureValue(for: "classLabel_probs")?.dictionaryValue as? [String: Double]
            else { FileHandle.standardError.write("no reading: \(file)\n".data(using: .utf8)!); return }
            out[file] = [probs["document"] ?? 0, probs["folder_label"] ?? 0, probs["box_label"] ?? 0]
        }
    }
}
try JSONSerialization.data(withJSONObject: out).write(to: URL(fileURLWithPath: outJSON))
print("read \(out.count) photos")
