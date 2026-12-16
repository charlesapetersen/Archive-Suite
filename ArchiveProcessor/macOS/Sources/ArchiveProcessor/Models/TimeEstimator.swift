import Foundation

/// Rough wall-clock estimate of *processing* time for a batch — network + LLM generation only, not
/// any human interaction (review dialogs, tagging cards, naming). Grounded in measured
/// `gemini-2.5-flash-lite` latency: ~0.45 s to first token (incl. image prefill) + ~140 output
/// tokens/s, so per-call time is driven by how much text each call generates (using the same output
/// token estimates as the cost model). Rotation is upload-bound (4 candidate images, 1 letter out)
/// at ~3 s/comparison. Models the pipeline's concurrency: OCR runs 4-wide (sequential if previous-text
/// context is used), tagging 6-wide, and rotation runs concurrently with each page's OCR.
///
/// Assumes interactive (non-batch) processing; batch mode returns asynchronously (minutes–hours).
struct TimeEstimate {
    let ocrSeconds: Double
    let rotationSeconds: Double     // overlaps OCR (shown for reference)
    let taggingSeconds: Double
    let collectionSeconds: Double
    let totalSeconds: Double

    static func fmt(_ s: Double) -> String {
        if s == 0 { return "0 sec" }
        if s < 5 { return "Under 5 sec" }
        if s < 90 { return "~\(Int((s / 5).rounded()) * 5) sec" }
        let min = s / 60
        if min < 90 { return "~\(Int(min.rounded())) min" }
        return "~\(String(format: "%.1f", min / 60)) hr"
    }
    var ocrFormatted: String { Self.fmt(ocrSeconds) }
    var rotationFormatted: String { Self.fmt(rotationSeconds) }
    var taggingFormatted: String { Self.fmt(taggingSeconds) }
    var collectionFormatted: String { Self.fmt(collectionSeconds) }
    var totalFormatted: String { Self.fmt(totalSeconds) }
}

struct TimeEstimator {
    // Measured on gemini-2.5-flash-lite.
    static let ttftSeconds: Double = 0.45            // time to first token, incl. ~2048px image prefill
    static let outputTokensPerSecond: Double = 140   // generation rate
    static let rotationAskSeconds: Double = 3.0      // one 4-image comparison (upload-bound), ~measured
    // Measured via the gateway (W46.rotation-routes), also the estimate for OpenRouter's Gemini 3.7 Flash.
    static let gemini37RotationAskSeconds: Double = 5.79

    static let tagParallelWorkers: Double = 6

    /// Per-LLM-call seconds: first-token latency + generation of `outputTokens`, scaled by model speed.
    static func callSeconds(outputTokens: Double, speed: Double) -> Double {
        ttftSeconds + (outputTokens / outputTokensPerSecond) * speed
    }

    /// Coarse generation-speed factor relative to a flash-lite-class model (bigger models are slower).
    static func speedFactor(for model: LLMModel) -> Double {
        let id = model.id.lowercased()
        if id.contains("lite") { return 1.0 }
        if id.contains("opus") { return 2.8 }
        if id.contains("sonnet") { return 1.6 }
        if id.contains("pro") { return 2.2 }
        if id.contains("flash") { return 1.2 }
        if id.contains("mistral") || id.contains("ocr") { return 1.0 }
        return 1.6
    }

    static func estimate(
        fileCount: Int,
        model: LLMModel,
        rotationMode: RotationMode = .off,
        sequentialOCR: Bool = false,
        enableTagging: Bool,
        enableCollectionSegmentation: Bool = false,
        preOCRedInput: Bool = false,
        useGateway: Bool = false,
        ocrWorkers: Int = 4,
        localSecondsPerPage: Double? = nil,
        gatewayRotation: Bool = false,
        usesLocalAgent: Bool = false,
        routedLocalSeconds: Double = 0,
        routedLocalPageCount: Int = 0,
        routedVisionPageCount: Int = 0,
        parallelLocalReading: (secondsPerPage: Double, workers: Int)? = nil
    ) -> TimeEstimate {
        let n = Double(fileCount)
        let speed = speedFactor(for: model)
        // W16.cfg6-fu3: clamp BOTH ends, as the pipeline does. `max(1, ocrWorkers)` alone meant a stored
        // 100 divided the ETA by 100 while `schedulingWorkerCount` still ran 12 — an ~8× optimistic quote.
        let maxWorkers = Double(SessionProcessingConfig.clampOCRWorkers(ocrWorkers))

        // OCR (image → full transcription), or text-only classification for pre-OCRed input.
        var ocr = 0.0
        let w = sequentialOCR ? 1.0 : maxWorkers
        if preOCRedInput {
            if enableTagging || enableCollectionSegmentation {
                ocr = ceil(n / w) * callSeconds(outputTokens: CostEstimator.estimatedClassificationOutputTokens, speed: speed)
            }
        } else if let localSecondsPerPage {
            // A managed-reader run reads one page at a time, including when a kind uses a different local reader.
            let defaultCount = max(0, fileCount - routedLocalPageCount - routedVisionPageCount)
            ocr = Double(defaultCount) * localSecondsPerPage + routedLocalSeconds + Double(routedVisionPageCount) * 0.19
        } else {
            // W49.proc-kind-split-mac-fu: local-routed pages run on their own one-worker lane concurrently with
            // Vision's workers, so exclude them from Vision's share and count them once.
            let primaryCount = routedLocalPageCount > 0 ? Double(max(0, fileCount - routedLocalPageCount)) : n
            if let reading = parallelLocalReading {
                ocr = ceil(primaryCount / Double(reading.workers)) * reading.secondsPerPage
            } else {
                ocr = ceil(primaryCount / w) * callSeconds(outputTokens: CostEstimator.estimatedOutputTokens, speed: speed)
            }
        }
        if localSecondsPerPage == nil, routedLocalSeconds > 0 {
            ocr = max(ocr, routedLocalSeconds)
        }

        // Rotation — concurrent with each page's OCR (per image: `orderings` sequential comparisons).
        var rotation = 0.0
        let llmRotation = rotationMode != .off && rotationMode != .localVision
        if !preOCRedInput, gatewayRotation || (!useGateway && model.provider == .openrouter) {
            rotation = ceil(n / w) * CostEstimator.gemini37RotationCalls(rotationMode) * gemini37RotationAskSeconds
        } else if llmRotation, !preOCRedInput, !useGateway, !usesLocalAgent, CostEstimator.rotationModelCost(for: model) != nil {
            // A direct key asks the run's own OCR model, which is not timed: the one comparison's measured seconds. The
            // Local Agent makes no rotation call (`LLMRotationDetector.hasRoute`).
            rotation = ceil(n / w) * CostEstimator.gemini37RotationCalls(rotationMode) * rotationAskSeconds
        }

        // Tagging (text → JSON), 6-wide, ~1 call per 3 files.
        var tagging = 0.0
        if enableTagging {
            let segments = max(1.0, n / 3.0)
            tagging = ceil(segments / tagParallelWorkers) * callSeconds(outputTokens: CostEstimator.estimatedTaggingOutputTokens, speed: speed)
        }

        // Collection ID (box labels + one clustering call).
        var collection = 0.0
        if enableCollectionSegmentation {
            let boxes = max(1.0, n / 7.0)
            collection = ceil(boxes / tagParallelWorkers) * callSeconds(outputTokens: CostEstimator.estimatedCollectionOutputTokens, speed: speed)
                       + callSeconds(outputTokens: CostEstimator.estimatedClusteringOutputTokens, speed: speed)
        }

        // OCR and rotation overlap per page → the phase takes the longer of the two.
        let total = max(ocr, rotation) + tagging + collection
        return TimeEstimate(ocrSeconds: ocr, rotationSeconds: rotation,
                            taggingSeconds: tagging, collectionSeconds: collection, totalSeconds: total)
    }
}
