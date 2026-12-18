import Foundation
import ArchiveCore

/// W47.ct-processor-capture — Route A in Process Files: each box or folder label the run classified is read into
/// container fields (as at capture, `ContainerLabelCapture`) and written into the folder its output PDF ended in, as
/// proposals (source `label`) for the operator to confirm in Archive Reader. Process Files has no card to confirm
/// them on during the run.
extension OCRProcessor {
    /// Before page OCR, route the source photos (including sparse marker photos that page OCR might fail).
    /// One Gemma batch handles cache misses. Persist the completed pass with the run before proceeding to OCR.
    func prepareLocalContainerLabels(files: [URL], runConfig: SessionProcessingConfig,
                                     enableCollectionSegmentation: Bool) async {
        guard enableCollectionSegmentation, ContainerLabelCapture.enabled, runConfig.localAgent == nil,
              let gateway = runConfig.gateway, gateway.isLocalModel, !files.isEmpty,
              catalogueRun?.migration == nil, preGroupedBoundaries.count != files.count,
              jobs.map(\.sourceURL) == files else { return }
        let saved = savedPostOCRProgress
        // A run paused in review may already have decisions tied to its original classifications.
        guard saved.detectedContainerLabels == nil, saved.fullSegmentationReview == nil,
              saved.boxFolderConfirmation == nil, saved.manualTagging == nil, saved.manualSegmentAndTag == nil,
              saved.collectionReview == nil, saved.automaticReview == nil, savedWindowAnswers.isEmpty,
              savedWindowReplies.isEmpty else { return }

        let metrics = StageMetrics.current
        containerLabelStageWarning = nil
        let cache = Self.pendingStateDirectoryFromEnvironment.appendingPathComponent("process-files-label-cache-v1")
        let inputs = files.map { (source: $0, photo: pdfToImageMap[$0] ?? $0) }
        let fixed = facingPageURLs
        let rotates = runConfig.rotationMode != .off
        let allTurns = BoxFolderDetector.readsAllTurns
        let threshold = allTurns ? BoxFolderDetector.allTurnsThreshold : BoxFolderDetector.candidateThreshold
        var readings: [String: ContainerLabelGemma.Detection] = [:]
        var candidates: [(source: URL, photo: URL, detector: BoxFolderDetector.Reading?)] = []
        stageProgress = .init(.detectingLabels, completed: 0, total: inputs.count)
        defer {
            stageProgress = nil
            BoxFolderDetector.releaseModel()
        }

        for (index, input) in inputs.enumerated() {
            guard !Task.isCancelled else { return }
            let detector = await Self.readBoxFolderDetector(input.photo, allTurns: allTurns)
            guard !Task.isCancelled else { return }
            if detector != nil {
                metrics?.call("Core ML")
            }
            if BoxFolderDetector.isCandidate(detector, threshold: threshold) {
                candidates.append((input.source, input.photo, detector))
            }
            stageProgress = .init(.detectingLabels, completed: index + 1, total: inputs.count)
        }
        BoxFolderDetector.releaseModel()

        var stageThrew = false
        var readerUnavailableCount = 0
        var failedReadCount = 0
        if !candidates.isEmpty {
            stageProgress = .init(.readingLabels, completed: 0, total: candidates.count)
            // Choose one backend for the whole pass, even if a request fails or discovery's cache expires.
            let server = await ContainerLabelGemma.find(gateway: gateway)
            let identify = { [self] in
                var availableReader: Bool? = server == nil ? nil : true
                var reused: [URL: ContainerLabelGemma.Detection] = [:]
                var attempted = Set<URL>()
                for (index, input) in candidates.enumerated() {
                    guard !Task.isCancelled else { return }
                    let key = input.source.standardizedFileURL.path
                    let orient = rotates && !fixed.contains(input.photo) && !fixed.contains(input.source)
                    let cached = await Self.cachedLabel(for: input.photo, orient: orient, in: cache)
                    if let reading = cached.reading ?? cached.url.flatMap({ reused[$0] }) {
                        readings[key] = Self.withDetectorConfidence(reading, from: input.detector)
                    } else if cached.url.map({ attempted.insert($0).inserted }) ?? true {
                        if availableReader == nil {
                            ManagedGemma.shared.offerIfNeeded()
                            availableReader = ManagedGemma.shared.installed
                        }
                        guard !Task.isCancelled else { return }
                        if availableReader == true {
                            let rotation = orient ? await RotationDetector.detectCorrection(imageURL: input.photo) ?? 0 : 0
                            guard !Task.isCancelled else { return }
                            if var reading = await ContainerLabelGemma.detect(photo: input.photo, rotation: rotation,
                                                                              gateway: gateway, server: server) {
                                if reading.classification != nil {
                                    let reader = PageReaders.visionReader(rotationDegrees: rotation)
                                    let vision = try? await reader.read(.init(imageURL: input.photo)).detail
                                    reading.visionText = vision?.text
                                    reading.confidence = .init(
                                        kindReader: server?.modelID ?? ManagedGemma.model.repo,
                                        reading: vision?.visionLineConfidence
                                    )
                                }
                                guard !Task.isCancelled else { return }
                                // A file replaced during the read cannot supply an entry for its previous bytes.
                                let currentURL = await Self.labelCacheURL(for: input.photo, orient: orient, in: cache)
                                guard !Task.isCancelled else { return }
                                if currentURL == cached.url {
                                    readings[key] = Self.withDetectorConfidence(reading, from: input.detector)
                                    if let url = currentURL {
                                        reused[url] = reading
                                        Self.cacheLabel(reading, at: url)
                                    }
                                }
                            } else if !Task.isCancelled {
                                failedReadCount += 1
                            }
                        } else {
                            readerUnavailableCount += 1
                        }
                    } else {
                        // Same bytes already failed earlier in this pass.
                        failedReadCount += 1
                    }
                    stageProgress = .init(.readingLabels, completed: index + 1, total: candidates.count)
                }
            }
            if server != nil {
                await identify()
            } else {
                do {
                    try await LocalModelSupervisor.serving.withStage(ManagedGemma.model, identify)
                } catch {
                    if !Task.isCancelled {
                        stageThrew = true
                        ProcessorLog.localModels.warning("Container label stage failed to start: \(error.localizedDescription, privacy: .public)")
                    }
                }
            }
        }
        guard !Task.isCancelled else { return }
        let outcome = ContainerDetectionInputs.StageOutcome.evaluate(
            candidateCount: candidates.count,
            stageThrew: stageThrew,
            readerUnavailableCount: readerUnavailableCount,
            failedReadCount: failedReadCount
        )
        if outcome.shouldPersistReadings {
            mutatePostOCRProgress(sources: files) { $0.detectedContainerLabels = readings }
        } else if let warning = outcome.warningMessage {
            containerLabelStageWarning = warning
            ProcessorLog.localModels.warning("prepareLocalContainerLabels incomplete: \(warning, privacy: .public)")
        }
    }

    /// As stored, or (Settings → Processing, on by default) the highest reading over the four turns.
    private nonisolated static func readBoxFolderDetector(_ photo: URL, allTurns: Bool) async -> BoxFolderDetector.Reading? {
        await Task.detached(priority: .utility) {
            allTurns ? BoxFolderDetector.readAllTurns(photo: photo) : BoxFolderDetector.read(photo: photo, rotation: 0)
        }.value
    }

    private nonisolated static func withDetectorConfidence(
        _ detection: ContainerLabelGemma.Detection, from detector: BoxFolderDetector.Reading?
    ) -> ContainerLabelGemma.Detection {
        var detection = detection
        var confidence = detection.confidence ?? BoxFolderReviewConfidence()
        switch detection.classification {
        case .boxLabel: confidence.detection = detector.map { Double($0.boxLabel) }
        case .folderLabel: confidence.detection = detector.map { Double($0.folderLabel) }
        default: return detection
        }
        detection.confidence = confidence
        return detection
    }

    private nonisolated static func labelCacheURL(for photo: URL, orient: Bool, in cache: URL) async -> URL? {
        await Task.detached(priority: .utility) {
            InstitutionalComputeImport.sha256(of: photo).map {
                cache.appendingPathComponent($0 + (orient ? "-upright.json" : "-as-shot.json"))
            }
        }.value
    }

    private nonisolated static func cachedLabel(for photo: URL, orient: Bool, in cache: URL) async
        -> (url: URL?, reading: ContainerLabelGemma.Detection?) {
        let url = await labelCacheURL(for: photo, orient: orient, in: cache)
        let data = url.flatMap { try? Data(contentsOf: $0) }
        return (url, data.flatMap { try? JSONDecoder().decode(ContainerLabelGemma.Detection.self, from: $0) })
    }

    private nonisolated static func cacheLabel(_ reading: ContainerLabelGemma.Detection, at url: URL) {
        guard let data = try? JSONEncoder().encode(reading) else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            // This cache is opportunistic. The current run can still use the reading in its journal.
        }
    }

    func applyLocalContainerLabels() {
        detectedContainerLabels = savedPostOCRProgress.detectedContainerLabels
        for index in jobs.indices {
            let key = jobs[index].sourceURL.standardizedFileURL.path
            guard let kind = detectedContainerLabels?[key]?.classification,
                  ContainerDetectionInputs.isOffered(ocrSucceededWithResult: jobs[index].status == .succeeded
                                                    && jobs[index].result != nil,
                                                    ocrFailed: jobs[index].status == .failed) else { continue }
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
        if let detectedContainerLabels {
            var recoveredFromText = 0
            let markers = labels.map { label in
                let expected: DocumentClassification = label.type == .box ? .boxLabel : .folderLabel
                let detection = detectedContainerLabels[label.source.standardizedFileURL.path].flatMap {
                    $0.classification == expected ? $0 : nil
                }
                if detection == nil { recoveredFromText += 1 }
                let fields = ContainerLabelCapture.labelFields(type: label.type, text: label.text,
                    visionText: detection?.visionText ?? "", model: detection?.fields,
                    modelReader: ContainerLabelReader.localModelReader, liveMarker: label.isPhoneMarker)
                return ContainerLabelCapture.FiledMarker(folder: label.output.deletingLastPathComponent(),
                    fileName: label.output.lastPathComponent, type: label.type, fields: fields,
                    text: label.text, startedByUser: false)
            }
            guard !Task.isCancelled else { return nil }
            let problem = await Task.detached(operation: { ContainerLabelCapture.record(markers) }).value
            let fallbackNote = recoveredFromText == 0 ? nil
                : "Used page text for \(recoveredFromText) box or folder label\(recoveredFromText == 1 ? "" : "s") without a matching photo reading."
            let lines = [problem, skippedNote, fallbackNote].compactMap { $0 }
            return lines.isEmpty ? nil : lines.joined(separator: " ")
        }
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
                let r = await ContainerLabelCapture.readLabel(type: label.type, text: label.text, photo: label.source,
                                                              rotation: label.rotation, gateway: gateway,
                                                              liveMarker: label.isPhoneMarker)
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
