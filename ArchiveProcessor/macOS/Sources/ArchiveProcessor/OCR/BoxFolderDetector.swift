import Foundation
import CoreML
import CoreGraphics

/// W50.beta2-proc-r5-fast-box-folder-detector — a 5 MB Core ML router (MobileNetV3-Small) that says, in about 20 ms
/// on the Neural Engine, whether a photo is a document page, a folder label or a box label. "Identifying box and
/// folder photos" used to ask Gemma 3 12B (about 14 s a photo, 8 GB) about every page of a run; now Gemma reads only
/// the photos this router flags. It is a recall-first filter, never the final word: a flagged photo is still
/// classified and read by Gemma, so a false alarm only costs one Gemma call, while a missed label is lost.
/// Trained by `scripts/segbench/box_folder_detector/train.py` on the Phase 1 corpus; figures in
/// `segbench-results/box-folder-detector.md`. When the model is absent (a build without it) every photo is a
/// candidate, which is the old behaviour.
enum BoxFolderDetector {
    /// Where the compiled model is; the bundle's by default. A harness compiled outside the app sets this first.
    nonisolated(unsafe) static var modelURLOverride: URL?

    /// Flag a photo when its non-document probability is at least this. Chosen on the validation split as the
    /// highest value that keeps container recall at or above 99.5% (`metrics.json`, `candidate_threshold`).
    static let candidateThreshold: Float = 0.04
    private static let side = 224

    struct Reading: Equatable, Sendable {
        let document: Float
        let folderLabel: Float
        let boxLabel: Float
        var nonDocument: Float { 1 - document }
    }

    private final class Loaded: @unchecked Sendable {
        let model: MLModel?
        init() {
            let url = BoxFolderDetector.modelURLOverride
                ?? Bundle.main.url(forResource: "BoxFolderDetector", withExtension: "mlmodelc")
            let config = MLModelConfiguration()
            config.computeUnits = .cpuAndNeuralEngine
            model = url.flatMap { try? MLModel(contentsOf: $0, configuration: config) }
        }
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: Loaded?
    private static var loaded: Loaded {
        lock.withLock {
            if let cached { return cached }
            let value = Loaded()
            cached = value
            return value
        }
    }

    /// Drop the model once the stage is done so it does not sit in memory beside the readers.
    static func releaseModel() { lock.withLock { cached = nil } }

    static var isAvailable: Bool { loaded.model != nil }

    /// The photo as the model was trained on it: upright, whole page squashed to 224 x 224.
    static func read(photo: URL, rotation: Int) -> Reading? {
        autoreleasepool {
            guard let model = loaded.model,
                  let oriented = ImageEncoding.orientedCGImage(url: photo, maxDimension: 256),
                  let upright = ImageEncoding.rotate(oriented, byDegreesClockwise: rotation),
                  let squashed = squash(upright),
                  let constraint = model.modelDescription.inputDescriptionsByName["image"]?.imageConstraint,
                  let value = try? MLFeatureValue(cgImage: squashed, constraint: constraint, options: nil),
                  let provider = try? MLDictionaryFeatureProvider(dictionary: ["image": value]),
                  let out = try? model.prediction(from: provider),
                  let probs = out.featureValue(for: "classLabel_probs")?.dictionaryValue as? [String: Double] else { return nil }
            return Reading(document: Float(probs["document"] ?? 0), folderLabel: Float(probs["folder_label"] ?? 0),
                           boxLabel: Float(probs["box_label"] ?? 0))
        }
    }

    /// Whether Gemma should look at this photo. No reading (model missing, image unreadable) means yes.
    static func isCandidate(_ reading: Reading?, threshold: Float = candidateThreshold) -> Bool {
        guard let reading else { return true }
        return reading.nonDocument >= threshold
    }

    private static func squash(_ image: CGImage) -> CGImage? {
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }
}
