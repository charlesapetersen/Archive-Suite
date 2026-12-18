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
    /// highest value that keeps container recall at or above 99.5%, read through this file's own path (ImageIO
    /// decode, Core Graphics squash, the bundled package). PyTorch picked 0.04 (`metrics.json`), but this path
    /// reads one validation folder label at 0.032 and missed it there (W46.p23-box-folder-coreml-parity,
    /// `scripts/segbench/box_folder_detector/coreml_parity.py`).
    static let candidateThreshold: Float = 0.03
    /// The threshold for `readAllTurns`: its lowest validation container scores 0.042, so 0.04 keeps every one at every
    /// turn while flagging the fewest documents (W46.p23-box-folder-turned-photos, `box-folder-detector.md`
    /// §"Turned photos"). The four-turn maximum is never lower than the stored reading, so it needs its own cut.
    static let allTurnsThreshold: Float = 0.04
    private static let turns = [0, 90, 180, 270]

    /// Whether Process Files reads each photo at all four turns (Settings → Processing). On unless turned off: a label
    /// stored sideways or upside down can score under the cut as stored (owner, 2026-12-18).
    static var readsAllTurns: Bool {
        UserDefaults.standard.object(forKey: DefaultsKeys.boxFolderAllTurns) as? Bool ?? true
    }
    private static let side = 224

    struct Reading: Equatable, Sendable {
        let document: Float
        let folderLabel: Float
        let boxLabel: Float
        var nonDocument: Float { 1 - document }
    }

    private final class Loaded: @unchecked Sendable {
        let model: MLModel?
        let loadError: String?
        init() {
            let url = BoxFolderDetector.modelURLOverride
                ?? Bundle.main.url(forResource: "BoxFolderDetector", withExtension: "mlmodelc")
            guard let url else {
                model = nil
                loadError = "BoxFolderDetector.mlmodelc was not found in the app bundle."
                ProcessorLog.localModels.warning("BoxFolderDetector load failed: \(self.loadError ?? "", privacy: .public)")
                return
            }
            let config = MLModelConfiguration()
            config.computeUnits = .cpuAndNeuralEngine
            do {
                model = try MLModel(contentsOf: url, configuration: config)
                loadError = nil
            } catch {
                model = nil
                loadError = error.localizedDescription
                ProcessorLog.localModels.warning("BoxFolderDetector load failed at \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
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
    static var loadError: String? { loaded.loadError }

    /// Whole page squashed to 224 x 224. Trained with 0/90/180/270° rotation augmentation, so recall holds at all
    /// four orientations (`W49.proc-s302-verify`: 99.49% held-out container recall at 0°, 90°, 180°, and 270°).
    static func read(photo: URL, rotation: Int) -> Reading? {
        autoreleasepool {
            guard let model = loaded.model,
                  let oriented = ImageEncoding.orientedCGImage(url: photo, maxDimension: 256) else { return nil }
            return predict(oriented, rotation: rotation, model: model, photo: photo)
        }
    }

    /// The reading with the highest non-document score over the photo turned 0°, 90°, 180° and 270°, decoded once.
    /// A photo's four turns are the same four images, so it is flagged alike however it is stored. Use with
    /// `allTurnsThreshold`. Nil if any turn cannot be read, so the photo stays a candidate.
    static func readAllTurns(photo: URL) -> Reading? {
        autoreleasepool {
            guard let model = loaded.model,
                  let oriented = ImageEncoding.orientedCGImage(url: photo, maxDimension: 256) else { return nil }
            var best: Reading?
            for turn in turns {
                guard let reading = predict(oriented, rotation: turn, model: model, photo: photo) else { return nil }
                if best.map({ reading.nonDocument > $0.nonDocument }) ?? true { best = reading }
            }
            return best
        }
    }

    private static func predict(_ oriented: CGImage, rotation: Int, model: MLModel, photo: URL) -> Reading? {
        guard let upright = ImageEncoding.rotate(oriented, byDegreesClockwise: rotation),
              let squashed = squash(upright),
              let constraint = model.modelDescription.inputDescriptionsByName["image"]?.imageConstraint else { return nil }
        do {
            let value = try MLFeatureValue(cgImage: squashed, constraint: constraint, options: nil)
            let provider = try MLDictionaryFeatureProvider(dictionary: ["image": value])
            let out = try model.prediction(from: provider)
            guard let probs = out.featureValue(for: "classLabel_probs")?.dictionaryValue as? [String: Double] else { return nil }
            return Reading(document: Float(probs["document"] ?? 0), folderLabel: Float(probs["folder_label"] ?? 0),
                           boxLabel: Float(probs["box_label"] ?? 0))
        } catch {
            ProcessorLog.localModels.warning("BoxFolderDetector prediction failed for \(photo.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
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
