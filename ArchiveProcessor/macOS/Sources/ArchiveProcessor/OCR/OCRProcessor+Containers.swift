import Foundation
import ArchiveCore

/// W47.ct-processor-capture — Route A in Process Files: each box or folder label the run classified is read into
/// container fields (as at capture, `ContainerLabelCapture`) and written into the folder its output PDF ended in, as
/// proposals (source `label`) for the operator to confirm in Archive Reader. Process Files has no card to confirm
/// them on during the run.
extension OCRProcessor {
    /// The photos offered to `BoxFolderDetector` and Gemma: every page OCR read, plus every photo whose OCR failed.
    static func containerDetectionJobs(_ jobs: [OCRJob]) -> [OCRJob] {
        jobs.filter {
            ContainerDetectionInputs.isOffered(ocrSucceededWithResult: $0.status == .succeeded && $0.result != nil,
                                               ocrFailed: $0.status == .failed)
        }
    }

    func detectLocalContainerLabels(files: [URL], gateway: GatewayConfig) async {
        guard jobs.map(\.sourceURL) == files else { return }
        let saved = savedPostOCRProgress
        if let detections = saved.detectedContainerLabels {
            detectedContainerLabels = detections
        } else {
            // An older resume may already have decisions tied to its original classifications.
            guard ContainerLabelCapture.enabled, saved.fullSegmentationReview == nil, saved.boxFolderConfirmation == nil,
                  saved.manualTagging == nil, saved.manualSegmentAndTag == nil, saved.collectionReview == nil,
                  saved.automaticReview == nil, savedWindowAnswers.isEmpty, savedWindowReplies.isEmpty else { return }
            // W50.beta2-proc-r5-gaps-before-r6: a sparse label photo whose page OCR failed has no text to classify
            // it, so it is exactly the kind the detector must still see.
            let pages = Self.containerDetectionJobs(jobs)
            guard !pages.isEmpty else { return }
            // W50.beta2-proc-r5-fast-box-folder-detector: a ~20 ms router flags the sparse, label-like photos and
            // Gemma 3 12B (about 14 s a photo) reads only those. A photo the router clears is a document page.
            stageProgress = .init(.detectingLabels, completed: 0, total: pages.count)
            defer { stageProgress = nil; BoxFolderDetector.releaseModel() }
            var candidates: [OCRJob] = []
            for (index, job) in pages.enumerated() {
                guard !Task.isCancelled else { return }
                let photo = pdfToImageMap[job.sourceURL] ?? job.sourceURL
                let reading = BoxFolderDetector.read(photo: photo, rotation: job.result?.rotationDegrees ?? 0)
                if BoxFolderDetector.isCandidate(reading) { candidates.append(job) }
                stageProgress = .init(.detectingLabels, completed: index + 1, total: pages.count)
            }
            guard !candidates.isEmpty else {
                mutatePostOCRProgress(sources: files) { $0.detectedContainerLabels = detectedContainerLabels }
                return
            }
            stageProgress = .init(.detectingLabels, completed: 0, total: candidates.count)
            guard await ContainerLabelGemma.prepare(gateway: gateway), !Task.isCancelled else { return }

            let readPhotos = { [self] in
                for (index, job) in candidates.enumerated() {
                    guard !Task.isCancelled else { return }
                    let photo = pdfToImageMap[job.sourceURL] ?? job.sourceURL
                    let reading = await ContainerLabelGemma.detect(photo: photo,
                                                                  rotation: job.result?.rotationDegrees ?? 0,
                                                                  gateway: gateway)
                    guard !Task.isCancelled else { return }
                    detectedContainerLabels[job.sourceURL.standardizedFileURL.path] = reading
                    stageProgress = .init(.detectingLabels, completed: index + 1, total: candidates.count)
                }
            }
            if await ContainerLabelGemma.find(gateway: gateway) != nil {
                await readPhotos()
            } else {
                // Keep the app-managed model loaded for the entire pass.
                _ = try? await LocalModelSupervisor.serving.withStage(ManagedGemma.model, readPhotos)
            }
            guard !Task.isCancelled else { return }
            mutatePostOCRProgress(sources: files) { $0.detectedContainerLabels = detectedContainerLabels }
        }

        for index in jobs.indices {
            let key = jobs[index].sourceURL.standardizedFileURL.path
            guard let kind = detectedContainerLabels[key]?.classification else { continue }
            if jobs[index].status == .failed {
                // No OCR result to rewrite and no output PDF; the detection is kept for the resume record.
                jobs[index].classification = kind
                continue
            }
            guard jobs[index].status == .succeeded, let result = jobs[index].result else { continue }
            jobs[index].classification = kind
            jobs[index].result = result.with(classification: kind, rotationDegrees: result.rotationDegrees)
        }
    }

    /// Call once the run's outputs are in their final place. `moves` is what collection organisation moved
    /// (`CollectionSegmenter.organizeOutput`), empty when it did not run. Writes only for an output this run wrote
    /// inside `outputDirectory` (never a source: the pre-OCRed route's outputs are its inputs, so it reads no labels).
    /// Returns a note for the run's summary about unavailable label reading or markers that need review. Stops,
    /// writing nothing, when the run is cancelled.
    /// What the label reads spent goes into the run's history snapshot and `containerLabelSpendNote` (W47.ct-label-cost).
    func recordContainerLabels(moves: [URL: URL], outputDirectory: URL, preOCRedInput: Bool) async -> String? {
        containerLabelSpendNote = nil
        guard ContainerLabelCapture.enabled, !preOCRedInput, !Task.isCancelled else { return nil }
        let root = outputDirectory.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        struct Label {
            let type: ItemType
            let source: URL
            let output: URL
            let text: String
            let rotation: Int
            let isPhoneMarker: Bool
        }
        var labels: [Label] = []
        var seenOutputs = Set<URL>()
        var skipped = 0
        for job in jobs where job.status == .succeeded {
            let type: ItemType
            switch job.classification {
            case .boxLabel?: type = .box
            case .folderLabel?: type = .folder
            default: continue
            }
            guard let written = outputURLMap[job.sourceURL] else { skipped += 1; continue }
            let output = (moves[written] ?? written).standardizedFileURL
            let resolved = output.resolvingSymlinksInPath().standardizedFileURL
            guard output != job.sourceURL.standardizedFileURL,
                  resolved.pathComponents.count > root.count,
                  Array(resolved.pathComponents.prefix(root.count)) == root,
                  FileManager.default.fileExists(atPath: output.path),
                  seenOutputs.insert(output).inserted else { skipped += 1; continue }
            labels.append(Label(type: type, source: job.sourceURL, output: output, text: job.result?.text ?? "",
                                rotation: job.result?.rotationDegrees ?? 0,
                                isPhoneMarker: job.phoneGroupType?.itemType == type))
        }
        let skippedNote = skipped == 0 ? nil
            : "\(skipped) box or folder label\(skipped == 1 ? " was" : "s were") not recorded: \(skipped == 1 ? "its PDF was" : "their PDFs were") not where the run left \(skipped == 1 ? "it" : "them"), or shared one with another label."
        guard !labels.isEmpty else { return skippedNote }
        let gateway = currentGateway
        let estimate = gateway?.isLocalModel == false
            ? Double(labels.count) * ContainerLabelCapture.gatewayDollarsPerLabel : 0
        guard reserveMonthlySpend(estimate, for: "reading the box and folder labels", whileReading: true) else {
            // The main outputs may already have been organised. Preserve the finished run and tell the
            // operator the optional label proposals are missing, so a resume never recreates moved PDFs.
            monthlyStopMessage = nil
            return "The monthly spending limit left box and folder labels unread."
        }
        statusMessage = "Reading box and folder labels…"
        stageProgress = .init(.readingLabels, completed: 0, total: labels.count)
        defer { stageProgress = nil }
        let useQwenBoxFallback = await ContainerLabelCapture.usesQwenBoxFallback(gateway: gateway)
        var markers: [ContainerLabelCapture.FiledMarker] = []
        var calls = 0
        var successfulReads = 0
        var fallbacks: Set<Int> = []
        var dollars = 0.0
        var modelUnavailable = false
        defer {
            containerLabelSpendNote = ContainerLabelCapture.spendNote(
                calls: calls, successfulReads: successfulReads, dollars: dollars)
        }
        var cancelled = false
        let readLabels = { [self] () async -> Void in
            for label in labels {
                guard !Task.isCancelled else { cancelled = true; return }
                let detection = detectedContainerLabels[label.source.standardizedFileURL.path]
                let expected: DocumentClassification = label.type == .box ? .boxLabel : .folderLabel
                let cachedFields = detection.flatMap {
                    $0.classification == expected && $0.rotation == label.rotation ? $0.fields : nil
                }
                let r = await ContainerLabelCapture.readLabel(type: label.type, text: label.text, photo: label.source,
                                                              rotation: label.rotation, gateway: gateway,
                                                              liveMarker: label.isPhoneMarker, detectedFields: cachedFields)
                guard !Task.isCancelled else {
                    if r.gatewayCalled { dollars += r.dollars; calls += 1 }
                    cancelled = true
                    return
                }
                // W47.ct-label-cost: the call is real money: the history also estimates it for the summary.
                if r.gatewayCalled {
                    modelUnavailable = modelUnavailable || r.modelUnavailable
                    calls += 1
                    // A parsed reply can still leave all proposals to the local reader.
                    if r.fields.values.values.contains(where: { $0.reader == ContainerLabelCapture.gatewayReader }) {
                        successfulReads += 1
                    }
                    dollars += r.dollars
                    activeRunHistory?.labelCalls += 1
                    activeRunHistory?.labelDollars += r.dollars
                }
                if r.fallback != nil { fallbacks.insert(markers.count) }
                markers.append(ContainerLabelCapture.FiledMarker(folder: label.output.deletingLastPathComponent(),
                                                                 fileName: label.output.lastPathComponent, type: label.type,
                                                                 fields: r.fields, text: label.text, startedByUser: false))
                stageProgress = .init(.readingLabels, completed: markers.count, total: labels.count)
            }
        }
        // W49.proc-local-model-supervisor: on this Mac the labels are one stage, so the label reader stays loaded
        // from the first label to the last and no other app-managed model is loaded between them.
        if gateway == nil || gateway?.isLocalModel == true {
            do { try await LocalModelSupervisor.serving.withStage(ManagedGemma.model, readLabels) } catch { cancelled = true }
        } else {
            await readLabels()
        }
        guard !cancelled, !Task.isCancelled else { return nil }
        if useQwenBoxFallback, await ContainerLabelCapture.usesQwenBoxFallback(gateway: gateway) {
            let missingBoxes = labels.indices.compactMap { index -> ContainerLabelCapture.BoxPhoto? in
                let label = labels[index]
                guard label.type == .box, markers[index].fields[.container] == nil else { return nil }
                return .init(index: index, source: label.source, rotation: label.rotation)
            }
            if !missingBoxes.isEmpty { stageProgress = .init(.readingLabels) }
            let recovered = await ContainerLabelCapture.readMissingBoxNumbers(missingBoxes)
            guard !Task.isCancelled else { return nil }
            for (index, number) in recovered {
                markers[index].fields[.container] = number
                fallbacks.remove(index)
            }
        }
        guard !Task.isCancelled else { return nil }
        let problem = await Task.detached(operation: { ContainerLabelCapture.record(markers) }).value
        let unavailableNote = modelUnavailable
            ? "The configured gateway reported that GPT 5.6 Luna was unavailable for box and folder label reading."
            : nil
        let fallbackNote = fallbacks.isEmpty ? nil
            : "No model supplied suggestions for \(fallbacks.count) box or folder label\(fallbacks.count == 1 ? "" : "s"). Check the proposals in Archive Reader."
        let limitNote = monthlyStopMessage == nil ? nil
            : "The monthly spending limit stopped model suggestions for some box and folder labels."
        let lines = [limitNote, unavailableNote, fallbackNote, problem, skippedNote].compactMap { $0 }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }
}
