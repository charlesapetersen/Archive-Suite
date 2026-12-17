import Foundation
import CoreML
import CoreGraphics
import ImageIO

/// Indra Tiny's orientation graph, converted to Core ML. Only a confident upright prediction
/// can corroborate Vision. The other four classes include vertical text and all abstain here.
enum RotationIndraTiny {
    private static let side = 768
    private static let uprightThreshold: Float = 0.95
    private static let queue = VisionQueue(name: "ArchiveProcessor.RotationIndraTiny", width: 1)

    // Initialization and all predictions happen on the same serial queue as image preparation.
    nonisolated(unsafe) private static let classifier: MLModel? = {
        guard let url = Bundle.main.url(forResource: "IndraTinyOrientation", withExtension: "mlmodelc") else {
            ProcessorLog.localModels.warning("RotationIndraTiny load failed: IndraTinyOrientation.mlmodelc not found in app bundle.")
            return nil
        }
        return loadModel(at: url)
    }()

    static func confirmsUpright(imageURL: URL) async -> Bool {
        await queue.run {
            guard let classifier,
                  let probabilities = probabilities(imageURL: imageURL, model: classifier)
            else { return false }
            return probabilities[0] > uprightThreshold
        }
    }

    static func loadModel(at url: URL) -> MLModel? {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        do {
            return try MLModel(contentsOf: url, configuration: config)
        } catch {
            ProcessorLog.localModels.warning("RotationIndraTiny load failed at \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    static func probabilities(imageURL: URL, model: MLModel) -> [Float]? {
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600
              ] as CFDictionary),
              let ink = inkMap(preview),
              let input = try? MLDictionaryFeatureProvider(dictionary: ["x": ink]),
              let output = try? model.prediction(from: input),
              let values = output.featureValue(for: "probabilities")?.multiArrayValue,
              values.count == 5 else { return nil }
        let probabilities = (0..<5).map { values[$0].floatValue }
        guard probabilities.allSatisfy({ (0...1).contains($0) }),
              abs(probabilities.reduce(0, +) - 1) < 0.001 else { return nil }
        return probabilities
    }

    /// Resize with aspect ratio preserved, then place the inverted grayscale page at the top left.
    /// Zero ink pads the right and bottom edges, matching the model's input convention.
    private static func inkMap(_ image: CGImage) -> MLMultiArray? {
        let scale = Double(side) / Double(max(image.width, image.height))
        let width = max(1, Int((Double(image.width) * scale).rounded(.toNearestOrEven)))
        let height = max(1, Int((Double(image.height) * scale).rounded(.toNearestOrEven)))
        let bytesPerRow = (width + 15) & ~15
        guard let gray = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                   bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceGray(),
                                   bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let pixels = gray.data?.assumingMemoryBound(to: UInt8.self),
              let ink = try? MLMultiArray(shape: [1, 1, NSNumber(value: side), NSNumber(value: side)],
                                          dataType: .float32) else { return nil }
        gray.setFillColor(gray: 1, alpha: 1)
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        gray.fill(rect)
        gray.interpolationQuality = .high
        gray.draw(image, in: rect)

        let rowStride = ink.strides[2].intValue
        let columnStride = ink.strides[3].intValue
        ink.withUnsafeMutableBufferPointer(ofType: Float.self) { values, _ in
            for y in 0..<side {
                for x in 0..<side {
                    values[y * rowStride + x * columnStride] = x < width && y < height
                        ? 1 - Float(pixels[y * bytesPerRow + x]) / 255
                        : 0
                }
            }
        }
        return ink
    }
}
