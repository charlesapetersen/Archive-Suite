import Foundation
import ProcessorCore
import VisionOCRKit

/// The bounded Process Files pilot from the saved Vision/Ovis photograph replay.
enum VisionPhotoRetry {
    static let limit = 5

    static func supports(_ run: OCRProcessor.PendingRun) -> Bool {
        guard let config = run.runtimeConfig else { return false }
        return run.provider == .appleVision && run.model.id == LLMModel.appleVisionModels[0].id
            && run.gatewayConfig == nil && run.localAgent == nil && !run.preOCRedInput
            && config.visionSettings == .default && config.visionText == nil && !config.postCorrection
    }

    static func validJournal(_ run: OCRProcessor.PendingRun) -> Bool {
        guard let indices = run.visionPhotoRetryIndices else { return true }
        return supports(run) && indices.count <= limit && Set(indices).count == indices.count
            && indices.allSatisfy { run.fileURLs.indices.contains($0) && isImageInput(run.fileURLs[$0]) }
    }

    static func isImageInput(_ url: URL) -> Bool {
        ImageEncoding.acceptedImageExtensions.contains(url.pathExtension.lowercased())
    }

    static func needsRereading(_ reading: OCRResult) -> Bool {
        VisionPhotoRetryEligibility.needsRereading(
            confidence: reading.visionLineConfidence, text: reading.text,
            errorMessage: reading.errorMessage, errorCode: reading.errorCode,
            hasSecondReader: reading.secondReader != nil, isImported: reading.imported != nil,
            hasNewspaperLayout: reading.newspaperLayout != nil)
    }

    static func eligible(_ kind: PageKind) -> Bool {
        VisionPhotoRetryEligibility.eligible(kind: kind.kind, photographed: kind.photographed,
                                             confidence: kind.confidence,
                                             minimumConfidence: PageKindRouting.minimumConfidence)
    }

    static func installedReader() -> GatewayConfig? {
        guard let gateway = PageKindRouting.managedGateway(.ovisOCR3),
              gateway.managedOCR == .ovisOCR3, gateway.modelID == ManagedOCRModel.ovisOCR3.rawValue,
              gateway.isLocalModel, gateway.baseURL == ManagedOCRModel.baseURL else { return nil }
        return gateway
    }

    static func readPhoto(_ imageURL: URL, with gateway: GatewayConfig) async throws -> OCRResult {
        let reader = try PageReaders.reader(
            provider: .appleVision, model: gateway.asLLMModel(), apiKey: LocalModelRoute.placeholderKey,
            thinkingLevel: nil, gateway: gateway, newspaperLayout: false)
        // Ovis receives just this image at its measured input size and its managed literal OCR prompt.
        return try await reader.read(PageReaderInput(imageURL: imageURL)).detail
    }
}

extension OCRProcessor {
    /// Runs in the main OCR result consumer, one optional reread at a time. The reservation survives
    /// interruption even if the page's output was never journaled, and an unsaved reservation sends no image.
    func rereadVisionPhoto(
        _ first: OCRResult, imageURL: URL, index: Int, jobID: OCRJob.ID,
        read: (URL, GatewayConfig) async throws -> OCRResult = VisionPhotoRetry.readPhoto
    ) async -> OCRResult {
        var vision = first
        vision.visionLineConfidence = nil
        func keepingVisionAfterFailure(_ reason: String) -> OCRResult {
            vision.visionPhotoRetryFailed = true
            vision.visionPhotoRetryFailureReason = reason
            return vision
        }
        guard let pending = activePendingRun, let tried = pending.visionPhotoRetryIndices,
              pending.fileURLs.indices.contains(index),
              VisionPhotoRetry.isImageInput(pending.fileURLs[index]),
              pending.fileURLs[index].standardizedFileURL == imageURL.standardizedFileURL,
              !Task.isCancelled, !drainingPages else { return vision }
        if tried.contains(index) {
            guard pending.completedResults[String(index)] == nil else { return vision }
            return keepingVisionAfterFailure("The run stopped before saving the reread result.")
        }
        guard VisionPhotoRetry.needsRereading(first), tried.count < VisionPhotoRetry.limit,
              let gateway = VisionPhotoRetry.installedReader() else { return vision }

        let entry = pending.runtimeConfig?.pageReaders?.entry(for: imageURL)
        guard entry?.choice.reason != .override,
              first.pageReader?.reason.routes != true, first.pageReader?.reason != .localFailed
        else { return vision }

        var kind = entry?.kind
        if kind == nil { kind = await PageKindClassifier.classify(url: imageURL) }
        guard let kind, VisionPhotoRetry.eligible(kind),
              reserveVisionPhotoRetry(index: index, jobID: jobID) else { return vision }

        statusMessage = "Re-reading a photo with OvisOCR3…"
        do {
            let reply = try await read(imageURL, gateway)
            guard !Task.isCancelled else { return vision }
            if let reason = reply.errorMessage ?? reply.errorCode { return keepingVisionAfterFailure(reason) }
            guard let text = reply.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return keepingVisionAfterFailure("OvisOCR3 returned no text.")
            }
            return vision.keepingVisionMetadata(withLocalRereading: text, reader: PageReaderRecord(
                kind: kind.kind.rawValue, confidence: kind.confidence, reason: .lowVisionConfidence,
                provider: gateway.displayName, model: gateway.modelID))
        } catch {
            guard !Task.isCancelled else { return vision }
            return keepingVisionAfterFailure(error.localizedDescription)
        }
    }

    private func reserveVisionPhotoRetry(index: Int, jobID: OCRJob.ID) -> Bool {
        guard !Task.isCancelled, !drainingPages, jobs.indices.contains(index), jobs[index].id == jobID,
              var run = activePendingRun, run.completedResults[String(index)] == nil,
              var tried = run.visionPhotoRetryIndices, tried.count < VisionPhotoRetry.limit,
              !tried.contains(index) else { return false }
        tried.append(index)
        run.visionPhotoRetryIndices = tried
        run.runFingerprint = Self.pendingRunFingerprintV2(run)
        guard run.runFingerprint != nil, Self.savePendingRun(run) else { return false }
        activePendingRun = run
        return true
    }
}
