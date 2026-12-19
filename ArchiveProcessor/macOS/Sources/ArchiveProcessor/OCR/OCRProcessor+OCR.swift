import Foundation
import ProcessorCore
import UserNotifications
import VisionOCRKit
import os

extension OCRProcessor {
    /// Resolve the settings used by PDF generation. Every production path injects its run's immutable
    /// snapshot; W16.cfg6 replaced the `pdfImageMB`/`textColumns` statics that used to answer otherwise
    /// with a fresh `runSizing()` read, so the no-snapshot case can be *current* but never *stale*.
    /// The read is lazy — an injected config short-circuits it, so the per-file loops never touch
    /// UserDefaults.
    /// W42.int-s5 — the image page's switches as this run's frozen settings hold them (built-in defaults without one).
    var textLayerOptions: PDFGenerator.TextLayerOptions {
        .from(activeResolvedSettings?.values ?? [:])
    }

    nonisolated static func pdfGenerationSettings(
        for runConfig: SessionProcessingConfig?
    ) -> (imageMB: Double, textColumns: Int) {
        guard let runConfig else {
            let sizing = SessionProcessingConfig.runSizing()
            return (sizing.pdfImageMB, sizing.textColumns)
        }
        return (runConfig.pdfImageMB, runConfig.textColumns)
    }

    /// Resolve the bounded worker count for OCR scheduling. Same W16.cfg6 rule as above: injected
    /// snapshot first, then a pure defaults read — never a process-global left over from another run.
    /// W41.app-local-models: a model on this Mac reads one page at a time — one model on one GPU, where parallel
    /// requests only queue in the server and run each page's timeout against the others' time.
    nonisolated static func schedulingWorkerCount(for runConfig: SessionProcessingConfig?,
                                                  gateway: GatewayConfig? = nil,
                                                  localAgent: LocalAgentConfig? = nil) -> Int {
        if let agent = localAgent ?? runConfig?.localAgent {
            return agent.effectiveConcurrencyCap
        }
        if gateway?.isLocalModel == true || runConfig?.gateway?.isLocalModel == true { return 1 }
        return SessionProcessingConfig.clampOCRWorkers(
            runConfig?.ocrWorkerCount ?? SessionProcessingConfig.runSizing().ocrWorkerCount)
    }

    /// The two values `performOCRCall` requires, resolved once from the run's injected snapshot.
    ///
    /// W16.cfg6 made those parameters non-optional, so this is the single place the no-snapshot case is
    /// decided — one seam to audit instead of eleven `?? someStatic` expressions scattered across the
    /// call sites. `nonisolated` so the detached OCR workers can resolve it without hopping actors.
    nonisolated static func ocrCallValues(
        for runConfig: SessionProcessingConfig?
    ) -> (rotationMode: RotationMode, standardImageMB: Double, visionSettings: VisionOCRSettings, cascade: OCRCascade,
          readers: PageReaderPlan, imported: InstitutionalComputeImport?) {
        guard let runConfig else {
            return (SessionProcessingConfig.defaultRotationMode(),
                    SessionProcessingConfig.runSizing().standardImageMB,
                    VisionOCRSettings.fromDefaults(),
                    OCRCascade.fromDefaults(), .empty, nil)
        }
        return (runConfig.rotationMode, runConfig.standardImageMB, runConfig.visionSettings, runConfig.cascade,
                runConfig.pageReaders, runConfig.institutionalComputeImport)
    }

    /// Convert any PDF files in the input list to temporary JPEG images.
    /// Returns a new array where PDF URLs have been replaced with temp JPEG URLs.
    /// Non-PDF files are returned unchanged. The jobs array still references the
    /// original source URLs for display and output naming.
    func convertPDFInputs(_ files: [URL]) -> [URL] {
        var imageURLs = files
        var converted = 0
        for (i, url) in files.enumerated() {
            guard url.pathExtension.lowercased() == "pdf" else { continue }
            let imageURL = PDFToImageConverter.imageURL(for: url)
            if imageURL != url {
                pdfToImageMap[url] = imageURL
                imageURLs[i] = imageURL
                // Update the job's source to the temp image for API calls,
                // but keep the original URL in outputURLMap keyed by temp URL
                converted += 1
            }
        }
        if converted > 0 {
            statusMessage = "Converted \(converted) PDF\(converted == 1 ? "" : "s") to images…"
        }
        return imageURLs
    }
    /// Clean up temporary JPEG files created from PDF inputs.
    func cleanupTempFiles() {
        for (_, tempURL) in pdfToImageMap {
            try? FileManager.default.removeItem(at: tempURL)
        }
        pdfToImageMap = [:]
    }
    func performPreOCRedProcessing(
        files: [URL],
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        outputDirectory: URL,
        enableTagging: Bool,
        enableCollectionSegmentation: Bool,
        confirmCollectionIDs: Bool = false,
        reviewWholeRun: Bool = true,
        customPrompt: String? = nil,
        runConfig: SessionProcessingConfig,
        settings: ResolvedSettingsSnapshot?
    ) async {
        let total = files.count
        let runOutputSettings = lateRunOutputSettings(for: runConfig)
        statusMessage = "Extracting text from \(total) PDFs…"
        stageProgress = .init(.readingPages, completed: 0, total: total)
        defer { stageProgress = nil }

        // Step 1: Extract text from PDFs (no API calls)
        for (index, url) in files.enumerated() {
            guard !Task.isCancelled else { return }
            jobs[index].status = .processing
            let readingPDF: URL
            if let catalogueRun {
                let working = uniqueOutputURL(baseName: url.deletingPathExtension().lastPathComponent,
                                              ext: "pdf", in: outputDirectory, for: url)
                do {
                    try catalogueRun.copyPreOCRSource(url, to: working)
                    readingPDF = working
                } catch {
                    let result = OCRResult(text: nil, classification: nil,
                                           errorMessage: "Could not prepare a working PDF: \(error.localizedDescription)",
                                           errorCode: nil)
                    jobs[index].result = result
                    jobs[index].status = .failed
                    recordFileFailure(for: url, result: result)
                    continue
                }
            } else {
                readingPDF = url
            }
            outputURLMap[url] = readingPDF
            let extraction = PDFTextExtractor.extract(from: readingPDF)
            let result = OCRResult(
                text: extraction.text,
                classification: extraction.classification,
                errorMessage: extraction.text == nil ? "No text found in PDF" : nil,
                errorCode: nil
            )
            jobs[index].result = result
            jobs[index].classification = extraction.classification
            jobs[index].status = extraction.text != nil ? .succeeded : .failed
            if extraction.text == nil {
                recordFileFailure(for: url, result: result)
            } else {
                clearFileFailure(for: url)
            }

            stageProgress = .init(.readingPages, completed: index + 1, total: total)
            progress = Double(index + 1) / Double(total) * 0.3
            statusMessage = "Extracted text \(index + 1)/\(total)"
        }

        guard !Task.isCancelled else { return }

        // Step 2: Classify files that lack classification (text-only LLM calls)
        let needsClassification = ((enableTagging || runConfig.datingEnabled) && !passSourceTags) || enableCollectionSegmentation
        let unclassifiedIndices = jobs.indices.filter {
            jobs[$0].result?.classification == nil && jobs[$0].result?.text != nil
        }

        if needsClassification && !unclassifiedIndices.isEmpty {
            statusMessage = "Classifying \(unclassifiedIndices.count) documents…"
            stageProgress = .init(.classifyingPages, completed: 0, total: unclassifiedIndices.count)
            var previousText: String? = nil

            for (attempt, index) in unclassifiedIndices.enumerated() {
                guard !Task.isCancelled else { return }
                let text = jobs[index].result?.text ?? ""

                let prompt = OCRPrompt.buildClassificationOnly(text: text, previousText: previousText, customPrompt: customPrompt)
                let classification = await classifyViaLLM(
                    prompt: prompt, provider: provider, model: model,
                    thinkingLevel: thinkingLevel, apiKey: apiKey
                )

                guard monthlyStopMessage == nil else { break }
                jobs[index].classification = classification
                jobs[index].result = OCRResult(
                    text: jobs[index].result?.text,
                    classification: classification,
                    errorMessage: jobs[index].result?.errorMessage,
                    errorCode: nil
                )

                // Use this file's text as context for the next
                previousText = String(text.suffix(500))

                stageProgress = .init(.classifyingPages, completed: attempt + 1, total: unclassifiedIndices.count)
                progress = 0.3 + Double(attempt + 1) / Double(unclassifiedIndices.count) * 0.2
                statusMessage = "Classified \(attempt + 1)/\(unclassifiedIndices.count)"
            }
        }

        guard !Task.isCancelled, !stopIfMonthlyReadDeclined() else { return }
        stageProgress = nil
        progress = 0.5

        // Reviews, segmentation, tagging (or the source tags copied) and collection segmentation: the shared stages
        // after OCR (W49.proc-unified-pipeline-1). An input PDF gets none of the generated-output writes.
        let plan = PostOCRPlan(
            origin: .preOCRed, files: files, outputDirectory: outputDirectory, runConfig: runConfig,
            settings: settings,
            text: .init(provider: provider, model: model, thinkingLevel: thinkingLevel, apiKey: apiKey),
            enableTagging: enableTagging,
            enableCollectionSegmentation: enableCollectionSegmentation, confirmCollectionIDs: confirmCollectionIDs,
            reviewWholeRun: reviewWholeRun, rotationReviewMode: .off, phoneGroupsApply: false)
        guard await runPostOCRStages(plan) else { return }

        // Organize into collection folders (after all processing)
        if catalogueRun == nil && enableCollectionSegmentation && !collectionSegments.isEmpty {
            let segmenter2 = CollectionSegmenter()
            statusMessage = "Organizing \(collectionSegments.count) collections into folders…"
            do {
                try segmenter2.organizeOutput(
                    collections: collectionsOutsideTrees,
                    outputDirectory: outputDirectory,
                    outputURLMap: outputURLMapOutsideTrees,
                    moveSiblingImages: runOutputSettings.exportOriginals
                )
                statusMessage = "Collections organized into \(collectionSegments.count) folders."
            } catch {
                statusMessage = "Error organizing collections: \(error.localizedDescription)"
            }
        }
    }

    /// Copy-source pass-through on the pre-OCRed route: an input PDF's own tags are written to its output VERBATIM and
    /// the Finder label is left untouched. `false` is unconditional here, not `taggingMode.stampsUnread` —
    /// `passSourceTags` implies `.copySource` (OCRView.swift), so they agree today, but the verbatim semantics are what
    /// this path requires regardless of the run's mode.
    func copySourceTagsFromInputPDFs(_ files: [URL]) {
        for (index, url) in files.enumerated() {
            guard let outputURL = outputURLMap[url] else { continue }
            do {
                let sourceTags = try MacOSTagger.readTags(from: url)
                recordSourceTagRead(succeeded: true, forSource: url)
                guard !sourceTags.isEmpty else { continue }
                tagOutput(sourceTags, at: outputURL, source: url, stampUnread: false)
                jobs[index].appliedTags = sourceTags
            } catch {
                recordSourceTagRead(succeeded: false, forSource: url)
            }
        }
    }

    /// The "re-OCR multi-page PDF" mode: for each input PDF, render EVERY page to an image, OCR each
    /// page image with the LLM, then rebuild ONE output PDF whose pages alternate image, OCR-text,
    /// image, OCR-text, … (each source page → its image page + a selectable OCR-text page). Distinct
    /// from `preOCRedInput`, which extracts the existing embedded text layer instead of re-OCRing the
    /// rendered page. This mode is a pure document transform: it writes only the output PDF and applies
    /// NO Finder tags (tagging/segmentation integration is a deliberate follow-up). The output never
    /// overwrites the input — `uniqueOutputURL` reserves a non-colliding path (`name (2).pdf` when the
    /// output directory coincides with the input's).
    ///
    /// `ocrOverride` is a $0/key-free TEST SEAM (mirrors `MergeSafetyTestDriver`'s injected writer):
    /// when set, it supplies each page's `OCRResult` in place of the live network call, so the whole
    /// render→generate→merge assembly is covered headlessly. Production passes nil.
    func performMultiPagePDFReOCR(
        files: [(jobIndex: Int, url: URL)],
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        outputDirectory: URL,
        customPrompt: String? = nil,
        gatewayConfig: GatewayConfig? = nil,
        localAgent: LocalAgentConfig? = nil,
        runConfig: SessionProcessingConfig? = nil,
        facingSpreadOrder: FacingSpread.Order? = nil,
        reviewSpread: (@MainActor (FacingSpreadProposal) async -> FacingSpreadProposal.Choice)? = nil,
        ocrOverride: (@Sendable (URL) async -> OCRResult)? = nil
    ) async {
        let total = files.count
        guard total > 0 else { return }
        defer { stageProgress = nil }
        // Validate the entire mapping before a PDF is written. A filtered subset's enumerated
        // position is not its slot in `jobs`; using it would report or overwrite the wrong file.
        let indices = files.map(\.jobIndex)
        guard Set(indices).count == total,
              files.allSatisfy({ jobs.indices.contains($0.jobIndex)
                  && jobs[$0.jobIndex].sourceURL == $0.url }) else {
            statusMessage = "The PDF inputs no longer match their jobs. Nothing was re-OCR'd."
            return
        }
        let ocrRun = Self.ocrCallValues(for: runConfig)
        let scanDetector = NewspaperDetector.scans(activeResolvedSettings?.values)
        let newspaperSpend = activeRunHistory?.newspaperSpend
        let pdfSettings = Self.pdfGenerationSettings(for: runConfig)
        let pdfMB = pdfSettings.imageMB
        let txtCols = pdfSettings.textColumns
        let gatewayName = currentGateway?.displayName
        let localAgentDisplayName = localAgent?.provenanceDisplayName
        let localAgentModelName = localAgent?.provenanceModelName
        // W49.proc-stop-saves-inflight: with a recovery record each page's reading is kept as it lands, so a quit or
        // Stop can wait for the page being read rather than lose it (the record would hold it as "may have been
        // billed"). Without one (a PDF-only run) nothing read before the PDF is rebuilt survives a stop, so it does
        // not wait.
        let pass = activePendingMixedPDF != nil ? beginDrainablePass() : nil
        defer { if let pass { endDrainablePass(pass) } }

        // S-306: allocate a fixed monotone slice of [0, 1] per PDF from upfront page counts so the
        // Reading pages bar never drops to a spinner or restarts at 0 across multiple PDFs (even if
        // a 2-up spread splits into extra pages).
        let pageWeights = files.map { max(1, RunHistorySnapshot.directPDFPageCount([$0.url])) }
        let totalWeight = Double(pageWeights.reduce(0, +))
        var cumulativeWeight = 0
        let fileRanges: [(start: Double, span: Double)] = pageWeights.map { weight in
            let start = Double(cumulativeWeight) / totalWeight
            cumulativeWeight += weight
            return (start, Double(weight) / totalWeight)
        }
        stageProgress = .init(.readingPages, fraction: 0)

        for (ordinal, input) in files.enumerated() {
            let fileRange = fileRanges[ordinal]
            let fileEnd = min(1, fileRange.start + fileRange.span)
            guard !Task.isCancelled, !stopIfMonthlyReadDeclined() else { cleanupTempFiles(); return }
            // The PDFs already rebuilt are in the record; the next one would start a new page.
            guard !drainingPages else { cleanupTempFiles(); return }
            let index = input.jobIndex
            let pdfURL = input.url
            if let pending = activePendingMixedPDF,
               Self.mixedPDFSourceDigest(pdfURL) != pending.sourceDigests[String(index)] {
                statusMessage = "The source PDF changed during this run. Processing stopped before another paid request."
                cleanupTempFiles(); return
            }
            if let saved = activePendingMixedPDF?.completedOutcomes.first(where: { $0.originalIndex == index }) {
                jobs[index].result = saved.result
                jobs[index].classification = saved.result.classification
                jobs[index].status = saved.succeeded ? .succeeded : .failed
                jobs[index].pdfLayerLogNotes = saved.pdfLayerLogNotes
                if let previous = saved.outputURL {
                    let output = catalogueResumeOutput(previous, for: pdfURL, in: outputDirectory)
                    if output != previous {
                        let key = String(index)
                        guard Self.mixedPDFSourceDigest(output) == activePendingMixedPDF?.outputDigests[key],
                              persistMixedPDFMutation({ pending in
                                  pending.reservedOutputPaths[key] = output.path
                                  let revised = MixedPDFOutcome(originalIndex: index, sourceURL: pdfURL, result: saved.result,
                                                                succeeded: true, outputURL: output,
                                                                pdfLayerLogNotes: saved.pdfLayerLogNotes)
                                  pending.completedOutcomes.removeAll { $0.originalIndex == index }
                                  pending.completedOutcomes.append(revised)
                              }) else {
                            jobs[index].status = .processing
                            statusMessage = "A saved rebuilt PDF could not be verified in working storage. Its recovery record is kept."
                            cleanupTempFiles()
                            return
                        }
                    }
                    outputURLMap[pdfURL] = output
                    _takenOutputPaths.insert(OutputFileSafety.pathKey(output))
                } else {
                    recordFileFailure(for: pdfURL, result: saved.result)
                }
                progress = Double(ordinal + 1) / Double(total)
                stageProgress = .init(.readingPages, fraction: fileEnd)
                continue
            }
            if monthlySpend != nil, let history = activeRunHistory, history.localAgent == nil {
                // Check enough headroom for the remaining pages. The ledger already includes saved reads.
                let savedPages = activePendingMixedPDF?.pageResults.keys.filter { $0.hasPrefix("\(index):") }.count ?? 0
                let pages = max(0, RunHistorySnapshot.directPDFPageCount([pdfURL]) - savedPages)
                let price = CostEstimator.estimateDirectPDFPages(
                    pageCount: pages, model: model, imageScale: history.imageScale,
                    rotationMode: history.rotationMode, useGateway: gatewayConfig != nil,
                    imageTokenProvider: history.imageTokenProvider,
                    gatewayRotation: LLMRotationDetector.callsGateway(
                        mode: history.rotationMode, gateway: gatewayConfig, usesLocalAgent: false))
                guard reserveMonthlySpend(price.totalStandard, for: "the next PDF") else {
                    cleanupTempFiles()
                    return
                }
            }
            jobs[index].status = .processing
            stageProgress = .init(.readingPages, fraction: fileRange.start)
            statusMessage = "Rendering \(pdfURL.lastPathComponent)…"

            // 1. Render every page to a temp JPEG (splitting genuine 2-up facing spreads into single
            //    pages when facing-spread pre-splitting is enabled, after presenting Keep Whole proposals
            //    matching the photograph path). nil = render failure; renderAllPages fails loud (no partial
            //    set) so we never silently drop an archival page.
            let effectiveSpreadOrder = facingSpreadOrder ?? activePendingMixedPDF?.facingSpreadOrder
            var approvedSplitPages: Set<Int>? = nil
            if let effectiveSpreadOrder {
                let key = String(index)
                if let savedPlan = activePendingMixedPDF?.pdfSpreadPlans?[key] {
                    approvedSplitPages = Set(savedPlan.pages.filter { $0.facingPage != nil }.map(\.sourcePageIndex))
                } else if let reviewSpread {
                    statusMessage = "Checking “\(pdfURL.lastPathComponent)” for facing pages…"
                    let candidates = await PDFGenerator.runWorker(priority: .utility) {
                        PDFToImageConverter.detectPDFSpreads(in: pdfURL, order: effectiveSpreadOrder)
                    }
                    guard !Task.isCancelled, isProcessing else { cleanupTempFiles(); return }
                    if let candidates {
                        var approved = Set<Int>()
                        for candidate in candidates {
                            // The preview is drawn for this proposal alone, not kept for every spread (S-350). A page
                            // whose preview will not draw is kept whole without asking (the safe side: it is still read
                            // whole); the full render below fails the file loudly if the page still will not draw.
                            let page = candidate.sourcePageIndex
                            let preview = await PDFGenerator.runWorker(priority: .utility) {
                                PDFToImageConverter.renderPage(at: page, of: pdfURL)
                            }
                            guard !Task.isCancelled, isProcessing else { cleanupTempFiles(); return }
                            guard let preview else { continue }
                            let proposal = FacingSpreadProposal(
                                name: "\(pdfURL.lastPathComponent) — page \(candidate.sourcePageIndex + 1)",
                                image: preview,
                                crop: candidate.crop,
                                isPDFPage: true
                            )
                            let choice = await reviewSpread(proposal)
                            guard !Task.isCancelled, isProcessing else { cleanupTempFiles(); return }
                            if choice == .split {
                                approved.insert(candidate.sourcePageIndex)
                            }
                        }
                        approvedSplitPages = approved
                    }
                }
            }
            guard let renderedPages = PDFToImageConverter.renderAllPages(
                of: pdfURL,
                facingSpreadOrder: effectiveSpreadOrder,
                approvedSplitPages: approvedSplitPages
            ), !renderedPages.imageURLs.isEmpty else {
                if activePendingMixedPDF?.pageResults.keys.contains(where: { $0.hasPrefix("\(index):") }) == true {
                    statusMessage = "A PDF with saved paid page results could not be rendered. The recovery record was kept for review."
                    cleanupTempFiles(); return
                }
                // Keep a precise reason if a future caller sends a non-PDF here. W22 normally filters
                // those inputs into the standard path; a direct misuse must still fail visibly.
                let isPDF = pdfURL.pathExtension.lowercased() == "pdf"
                let reason = isPDF
                    ? "This PDF could not be rendered, so it was not re-OCR'd. The file may be corrupt, "
                      + "encrypted, or password-protected."
                    : "Skipped: not a PDF. This input reached the multi-page PDF re-OCR transform, which "
                      + "accepts only PDFs. The standard image path must process it."
                let result = OCRResult(text: nil, classification: nil, errorMessage: reason,
                                       errorCode: isPDF ? "pdf_render_failed" : "not_a_pdf_in_reocr_run")
                jobs[index].result = result
                jobs[index].status = .failed
                recordFileFailure(for: pdfURL, result: result)
                statusMessage = isPDF
                    ? "Could not render \(pdfURL.lastPathComponent)."
                    : "Skipped \(pdfURL.lastPathComponent) — not a PDF (multi-page re-OCR run)."
                progress = Double(ordinal + 1) / Double(total)
                stageProgress = .init(.readingPages, fraction: fileEnd)
                if activePendingMixedPDF != nil,
                   let result = jobs[index].result,
                   !persistMixedPDFMutation({ $0.completedOutcomes.append(
                       MixedPDFOutcome(originalIndex: index, sourceURL: pdfURL,
                                       result: result, succeeded: false, outputURL: nil)) }) {
                    jobs[index].status = .processing
                    cleanupTempFiles(); return
                }
                continue
            }
            let pageImages = renderedPages.imageURLs
            // Every plan is kept for resume, one that keeps every spread whole included (S-349): without it a resume
            // asks again, or splits the spreads behind pages already read. Only a plan that splits goes in the
            // catalogue: a page kept whole maps to its source page there without one.
            if let splitPlan = renderedPages.splitPlan {
                let key = String(index)
                if let savedPlan = activePendingMixedPDF?.pdfSpreadPlans?[key], savedPlan != splitPlan {
                    statusMessage = "The saved 2-up PDF split plan no longer matches the source PDF. The recovery record was kept for review."
                    for u in pageImages { try? FileManager.default.removeItem(at: u) }
                    cleanupTempFiles(); return
                }
                if splitPlan.hasSplits, var run = catalogueRun {
                    var plans = run.pdfSpreadPlans ?? [:]
                    if plans[pdfURL] != splitPlan {
                        plans[pdfURL] = splitPlan
                        run.pdfSpreadPlans = plans
                        guard run.validFacingSpreads, (try? run.save(to: Self.pendingCatalogueURL)) != nil else {
                            statusMessage = "Could not save the 2-up PDF split plan. No OCR requests were sent."
                            for u in pageImages { try? FileManager.default.removeItem(at: u) }
                            cleanupTempFiles(); return
                        }
                        catalogueRun = run
                    }
                }
                if activePendingMixedPDF != nil {
                    let digest = catalogueRun?.spreadPlanDigest()
                    guard persistMixedPDFMutation({ pending in
                        var plans = pending.pdfSpreadPlans ?? [:]
                        plans[key] = splitPlan
                        pending.pdfSpreadPlans = plans
                        pending.facingSpreadDigest = digest
                    }) else {
                        for u in pageImages { try? FileManager.default.removeItem(at: u) }
                        cleanupTempFiles(); return
                    }
                }
            }

            // 2. OCR each page image in order (sequential; the prior page's text is carried as light
            //    continuation context, matching the single-image pipeline).
            let unread = pageImages.enumerated().compactMap { page, url -> URL? in
                let key = Self.mixedPDFPageKey(index: index, page: page)
                return activePendingMixedPDF?.pageResults[key] == nil ? url : nil
            }
            guard let prepared = await prepareLocalRotations(ocrOverride == nil ? unread : [],
                    mode: ocrRun.rotationMode, provider: provider, model: model) else {
                for url in pageImages { try? FileManager.default.removeItem(at: url) }
                cleanupTempFiles()
                return
            }
            var pageResults: [OCRResult] = []
            pageResults.reserveCapacity(pageImages.count)
            for (p, img) in pageImages.enumerated() {
                if Task.isCancelled || drainingPages {
                    for u in pageImages { try? FileManager.default.removeItem(at: u) }
                    cleanupTempFiles()
                    return
                }
                let pageStart = fileRange.start + (Double(p) / Double(pageImages.count)) * fileRange.span
                stageProgress = .init(.readingPages, fraction: pageStart)
                statusMessage = "OCR \(pdfURL.lastPathComponent) — page \(p + 1)/\(pageImages.count)…"
                let result: OCRResult
                let pageKey = Self.mixedPDFPageKey(index: index, page: p)
                if let saved = activePendingMixedPDF?.pageResults[pageKey] {
                    result = saved
                } else {
                    if stopForUnavailableOpenRouterModel(provider: provider, model: model) {
                        for u in pageImages { try? FileManager.default.removeItem(at: u) }
                        cleanupTempFiles(); return
                    }
                    if activePendingMixedPDF != nil &&
                       !persistMixedPDFMutation({ $0.inFlightPage = pageKey }) {
                        for u in pageImages { try? FileManager.default.removeItem(at: u) }
                        cleanupTempFiles(); return
                    }
                    if let ocrOverride {
                    result = await ocrOverride(img)
                    } else {
                    result = await Self.performOCRCall(
                        imageURL: img, provider: provider, model: model,
                        thinkingLevel: thinkingLevel, apiKey: apiKey,
                        previousText: pageResults.last?.text, previousImageURL: nil,
                        customPrompt: customPrompt, imageScale: runConfig?.imageScale ?? 1,
                        gatewayConfig: gatewayConfig, localAgent: localAgent, rotationMode: ocrRun.rotationMode,
                        preparedRotation: prepared[img], standardImageMB: ocrRun.standardImageMB,
                        visionSettings: ocrRun.visionSettings, cascade: ocrRun.cascade, readers: ocrRun.readers, imported: ocrRun.imported, newspaperSpend: newspaperSpend, scanDetector: scanDetector
                    )
                    }
                    if monthlyStopMessage != nil, result.text == nil {
                        if activePendingMixedPDF != nil {
                            _ = persistMixedPDFMutation { $0.inFlightPage = nil }
                        }
                        for u in pageImages { try? FileManager.default.removeItem(at: u) }
                        cleanupTempFiles()
                        return
                    }
                    if !Task.isCancelled, result.errorCode == OpenRouterRoute.unavailableModelCode {
                        if activePendingMixedPDF != nil,
                           !persistMixedPDFMutation({ $0.inFlightPage = nil }) {
                            for u in pageImages { try? FileManager.default.removeItem(at: u) }
                            cleanupTempFiles(); return
                        }
                        stopForUnavailableOpenRouterModel(provider: provider, model: model, knownUnavailable: true)
                        for u in pageImages { try? FileManager.default.removeItem(at: u) }
                        cleanupTempFiles(); return
                    }
                    if activePendingMixedPDF != nil &&
                       !persistMixedPDFMutation({ pending in
                           pending.pageResults[pageKey] = result
                           pending.inFlightPage = nil
                       }) {
                        for u in pageImages { try? FileManager.default.removeItem(at: u) }
                        cleanupTempFiles(); return
                    }
                    if Task.isCancelled {
                        for u in pageImages { try? FileManager.default.removeItem(at: u) }
                        cleanupTempFiles(); return
                    }
                }
                pageResults.append(result)
                let pageEnd = fileRange.start + (Double(p + 1) / Double(pageImages.count)) * fileRange.span
                stageProgress = .init(.readingPages, fraction: pageEnd)
                progress = (Double(ordinal) + Double(p + 1) / Double(pageImages.count)) / Double(total)
            }

            if Task.isCancelled {
                for u in pageImages { try? FileManager.default.removeItem(at: u) }
                cleanupTempFiles(); return
            }

            stageProgress = .init(.readingPages, fraction: fileEnd)
            statusMessage = "Writing \(pdfURL.lastPathComponent)…"
            // 3+4. Build a per-page (image + text) PDF for each page, then merge them into ONE
            //    alternating output PDF — off the main actor (CPU-heavy; matches the standard path's
            //    M3 detach). mergeDocumentPDFs interleaves each source's [image, text] pages, so the
            //    result is image1, text1, image2, text2, …. uniqueOutputURL guards against clobbering
            //    the input PDF or another output from this run.
            let baseName = pdfURL.deletingPathExtension().lastPathComponent
            let outputURL: URL
            let reserved = activePendingMixedPDF?.reservedOutputPaths[String(index)].map { URL(fileURLWithPath: $0) }
            let reservedOccupied = reserved.map(Self.workingOutputOccupied) ?? false
            if let reserved, reservedOccupied, catalogueRun?.contains(reserved) != true {
                statusMessage = "A PDF output exists at the reserved path, but its completion was not recorded. Review it before resuming."
                for u in pageImages { try? FileManager.default.removeItem(at: u) }
                cleanupTempFiles(); return
            }
            if let reserved, !reservedOccupied, catalogueRun?.contains(reserved) != false {
                outputURL = reserved
                _takenOutputPaths.insert(OutputFileSafety.pathKey(outputURL))
            } else {
                outputURL = uniqueOutputURL(baseName: baseName, ext: "pdf", in: outputDirectory, for: pdfURL)
                if activePendingMixedPDF != nil &&
                   !persistMixedPDFMutation({ $0.reservedOutputPaths[String(index)] = outputURL.path }) {
                    for u in pageImages { try? FileManager.default.removeItem(at: u) }
                    cleanupTempFiles(); return
                }
            }
            if Self.workingOutputOccupied(outputURL) {
                statusMessage = "The reserved PDF destination is now occupied. The saved page results were kept; review the path before resuming."
                for u in pageImages { try? FileManager.default.removeItem(at: u) }
                cleanupTempFiles(); return
            }
            let originalName = pdfURL.lastPathComponent
            let pageWork: [(image: URL, result: OCRResult)] = Array(zip(pageImages, pageResults))
            let genModel = model
            // W23.h5-fu — also report whether ANY page fell back to the placeholder image page; the
            // merge copies those pages verbatim, so one undecodable page makes the merged output a
            // partially scan-less PDF and the operator has to be told.
            let layerOptions = textLayerOptions
            let linkNotes = linksPrintedNotes
            let linkNavigation = linksPrintedNavigation
            let identity = catalogueWriteIdentity(for: outputURL)
            let assembly: (ok: Bool, anyPlaceholder: Bool, layerNotes: [String], noteLinks: NoteLinkReport)
                = await PDFGenerator.runWorker(priority: .utility) {
                let gen = PDFGenerator()
                let fm = FileManager.default
                var perPagePDFs: [URL] = []
                var scans: [URL: PDFNoteLinkWriter.Scan] = [:]
                var anyPlaceholder = false
                var layerNotes: [String] = []
                defer { for u in perPagePDFs { try? fm.removeItem(at: u) } }
                do {
                    for (pageIndex, page) in pageWork.enumerated() {
                        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
                        let output = try autoreleasepool {
                            try gen.generateOutput(
                                imageURL: page.image, result: page.result, model: genModel,
                                outputURL: tmp, originalFileName: originalName, gatewayDisplayName: gatewayName,
                                localAgentDisplayName: localAgentDisplayName, localAgentModelName: localAgentModelName,
                                pdfImageMB: pdfMB, textColumns: txtCols, textLayer: layerOptions, sourceFormat: "pdf",
                                linkPrintedNotes: linkNotes, linkPrintedNavigation: linkNavigation, deferNoteLinks: true)
                        }
                        scans[tmp] = output.noteScan
                        if output.imagePage.isPlaceholder { anyPlaceholder = true }
                        let notes = output.layerLogNotes
                        if !notes.isEmpty {
                            layerNotes.append("Page \(pageIndex + 1): \(notes.joined(separator: "; "))")
                        }
                        perPagePDFs.append(tmp)
                    }
                    let noteLinks = try gen.mergeDocumentPDFs(sourcePDFs: perPagePDFs, outputURL: outputURL,
                                                               catalogueIdentity: identity, linkPrintedNotes: linkNotes,
                                                               linkPrintedNavigation: linkNavigation,
                                                               firstPageScans: scans)
                    return (true, anyPlaceholder, layerNotes, noteLinks)
                } catch {
                    os_log(.error, "multi-page re-OCR PDF write failed for %{public}@: %{public}@",
                           originalName, error.localizedDescription)
                    return (false, false, [], .init())
                }
            }
            let ok = assembly.ok

            // Page-image temps are consumed either way.
            for u in pageImages { try? FileManager.default.removeItem(at: u) }

            if Task.isCancelled && !ok { return }
            let layerNotes = assembly.layerNotes.isEmpty ? nil : assembly.layerNotes
            jobs[index].pdfLayerLogNotes = layerNotes
            if ok {
                // Map by the original source URL so downstream consumers (log, view-text) find it. Only
                // set on a confirmed write — never a phantom entry pointing at a nonexistent file.
                outputURLMap[pdfURL] = outputURL
                recordImagePage(assembly.anyPlaceholder ? .placeholder : .embedded, forSource: pdfURL)
                recordNoteLinks(assembly.noteLinks, forSource: pdfURL)
                let combinedText = pageResults.compactMap { $0.text }.joined(separator: "\n\n")
                // W50.rc-proc-vertical-cjk-warning: a PDF with a vertical page Vision read nothing of says so: as its
                // message when no page had text, else as its flag.
                let verticalPage = pageResults.contains { $0.errorMessage == VerticalScript.message }
                jobs[index].result = OCRResult(
                    text: combinedText.isEmpty ? nil : combinedText,
                    classification: pageResults.first?.classification,
                    errorMessage: combinedText.isEmpty
                        ? (verticalPage ? VerticalScript.message : "No text returned by model.") : nil,
                    errorCode: nil,
                    // W46.post-read-quality-flag: the PDF read poorly if any of its pages did; the most concerning page's.
                    readPoorly: ReadQualityFlag.worst(pageResults.compactMap(\.readPoorly)
                        + (verticalPage ? [ReadQualityFlag(visionConfidence: nil, verticalScript: true)] : []))
                )
                jobs[index].result?.flaggedPDFPages = FlaggedOCRPage.numbers(in: pageResults)
                jobs[index].classification = pageResults.first?.classification
                jobs[index].status = .succeeded
                clearFileFailure(for: pdfURL)
            } else {
                // The generate/merge threw; the only record used to be an os_log (which is not reliably
                // retrievable) plus a nil errorMessage that the UI mislabels as "No OCR text". Give the
                // operator the real reason — this is an OUTPUT-write failure, not an empty OCR result.
                let result = OCRResult(
                    text: nil, classification: nil,
                    errorMessage: "OCR succeeded but the output PDF could not be written or merged. "
                                + "Check that the output folder exists and is writable, and that there is free disk space.",
                    errorCode: "pdf_write_failed")
                jobs[index].result = result
                jobs[index].status = .failed
                recordFileFailure(for: pdfURL, result: result)
            }
            if activePendingMixedPDF != nil, let result = jobs[index].result {
                let outputDigest = ok ? Self.mixedPDFSourceDigest(outputURL) : nil
                if ok && outputDigest == nil {
                    jobs[index].status = .processing
                    statusMessage = "The rebuilt PDF could not be verified. The recovery record was kept for review."
                    cleanupTempFiles(); return
                }
                if !persistMixedPDFMutation({ pending in
                    if let outputDigest { pending.outputDigests[String(index)] = outputDigest }
                    pending.completedOutcomes.append(
                        MixedPDFOutcome(originalIndex: index, sourceURL: pdfURL,
                                        result: result, succeeded: ok, outputURL: ok ? outputURL : nil,
                                        pdfLayerLogNotes: layerNotes))
                }) {
                    jobs[index].status = .processing
                    cleanupTempFiles(); return
                }
            }
            progress = Double(ordinal + 1) / Double(total)
            stageProgress = .init(.readingPages, fraction: fileEnd)
            statusMessage = "Processed \(ordinal + 1)/\(total) PDF\(total == 1 ? "" : "s")…"
        }
        cleanupTempFiles()
    }

    /// A per-run output URL for `sourceURL` that never silently overwrites a DIFFERENT source's output.
    /// Two inputs sharing a base filename (common with per-folder archive numbering — e.g. two 00001.jpg
    /// from different boxes) would otherwise both map to <dir>/<base>.pdf and clobber each other, losing
    /// one archival page's OCR with no error. Re-processing the SAME source reuses its already-assigned
    /// path (idempotent on retry). @MainActor-serial (handleOCRResult runs on the collection loop), so the
    /// read-then-reserve needs no locking.
    func uniqueOutputURL(baseName: String, ext: String, in dir: URL, for sourceURL: URL) -> URL {
        if let existing = outputURLMap[sourceURL], catalogueRun?.contains(existing) != false,
           !OutputFileSafety.isFiledCatalogue(at: existing) { return existing }
        // Lazy rebuild after a reset (outputURLMap populated by resume-restore but cache was cleared).
        if _takenOutputPaths.isEmpty && !outputURLMap.isEmpty {
            _takenOutputPaths = Set(outputURLMap.values.map(OutputFileSafety.pathKey))
        }
        // W47.ct-processor-intake: a source from a tree goes in its folder below `dir`.
        let preferred = outputFolder(for: sourceURL, in: catalogueRun?.workingRoot ?? dir)
            .appendingPathComponent(baseName + "." + ext)
        return OutputFileSafety.reserveUniqueDestination(
            preferred: preferred,
            reservedPaths: &_takenOutputPaths
        )
    }

    /// Apply the hybrid's optional judgement pass to Vision output. This function receives an
    /// `OCRResult`, never an image URL/data, and delegates through `LLMTextClient`, so a code review
    /// can verify the cloud boundary from this one small seam.
    nonisolated static func applyingVisionTextClassification(
        to result: OCRResult,
        previousText: String?,
        customPrompt: String?,
        configuration: LLMTextConfiguration?
    ) async -> OCRResult {
        guard let configuration, configuration.isUsable,
              let text = result.text, !text.isEmpty, result.errorMessage == nil else { return result }
        let prompt = OCRPrompt.buildClassificationOnly(
            text: text, previousText: previousText, customPrompt: customPrompt)
        do {
            let response = try await LLMTextClient.complete(
                prompt: prompt, provider: configuration.provider, model: configuration.model,
                thinkingLevel: configuration.thinkingLevel, apiKey: configuration.apiKey,
                gatewayConfig: nil, maxTokens: 64, timeout: 30)
            let (classification, _, _) = OCRPrompt.parseResponse(response)
            return result.with(classification: classification, rotationDegrees: result.rotationDegrees)
        } catch {
            // OCR is still a successful local transcription if the optional judgement call fails. The
            // operator can review/retag it rather than losing the free text or receiving an image retry.
            return result
        }
    }

    /// Classify a document using a text-only LLM call (no image).
    private func classifyViaLLM(
        prompt: String,
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String
    ) async -> DocumentClassification? {
        do {
            let response: String
            // Backend precedence (mirrors the OCR / text seams): the Local Agent CLI wins, then the
            // gateway, then the direct provider path.
            if let localAgent = currentLocalAgent {
                response = try await classifyCallLocalAgent(prompt: prompt, config: localAgent)
            } else if let gateway = currentGateway {
                response = try await classifyCallGateway(prompt: prompt, gateway: gateway)
            } else {
                switch provider {
                case .anthropic:
                    response = try await classifyCallAnthropic(prompt: prompt, model: model, thinkingLevel: thinkingLevel, apiKey: apiKey)
                case .gemini:
                    response = try await classifyCallGemini(prompt: prompt, model: model, thinkingLevel: thinkingLevel, apiKey: apiKey)
                case .mistral:
                    response = try await classifyCallMistral(prompt: prompt, apiKey: apiKey)
                case .openai:
                    response = try await classifyCallOpenAI(prompt: prompt, model: model, apiKey: apiKey)
                case .openrouter:
                    response = try await OpenAICompatibleClient.pinnedOpenRouter(model: model, apiKey: apiKey)
                        .textCompletion(prompt: prompt, maxTokens: 64)
                case .appleVision:
                    throw OCRError.networkError("Apple Vision is transcription-only. Choose an LLM backend for classification.")
                }
            }
            let (classification, _, _) = OCRPrompt.parseResponse(response)
            return classification
        } catch {
            return nil
        }
    }
    private nonisolated func classifyCallGateway(prompt: String, gateway: GatewayConfig) async throws -> String {
        let client = OpenAICompatibleClient.gateway(gateway)
        return try await client.textCompletion(prompt: prompt, maxTokens: 64)
    }
    private nonisolated func classifyCallLocalAgent(prompt: String, config: LocalAgentConfig) async throws -> String {
        try await LocalAgentClient(config: config).textCompletion(prompt: prompt, maxTokens: 64)
    }
    private nonisolated func classifyCallAnthropic(prompt: String, model: LLMModel, thinkingLevel: ThinkingLevel?, apiKey: String) async throws -> String {
        let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
        let body: [String: Any] = [
            "model": model.id, "max_tokens": 64,
            "messages": [["role": "user", "content": prompt]]
        ]
        // No extended thinking on the tiny classification call: a one-word label needs no
        // reasoning, and Anthropic rejects any request where max_tokens (64) <= budget_tokens
        // (which silently disabled all Anthropic classification when thinking was on). This
        // matches the tagging/date calls, which also omit thinking. thinkingLevel is unused here.
        _ = thinkingLevel
        var request = URLRequest(url: endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await NetworkSession.data(for: request, policy: .nonIdempotent)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = json["content"] as? [[String: Any]] else { return "" }
        return content.filter { ($0["type"] as? String) == "text" }.compactMap { $0["text"] as? String }.joined()
    }
    private nonisolated func classifyCallGemini(prompt: String, model: LLMModel, thinkingLevel: ThinkingLevel?, apiKey: String) async throws -> String {
        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(model.id):generateContent?key=\(apiKey)"
        guard let url = URL(string: urlString) else { return "" }
        var body: [String: Any] = ["contents": [["parts": [["text": prompt]]]]]
        if let config = GeminiClient.thinkingConfig(model: model, level: thinkingLevel, purpose: .classification) {
            body["generationConfig"] = ["thinkingConfig": config]
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await NetworkSession.data(for: request, policy: .nonIdempotent)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else { return "" }
        return parts.compactMap { $0["text"] as? String }.joined()
    }
    private nonisolated func classifyCallMistral(prompt: String, apiKey: String) async throws -> String {
        let endpoint = URL(string: "https://api.mistral.ai/v1/chat/completions")!
        let body: [String: Any] = [
            "model": "mistral-small-latest",
            "messages": [["role": "user", "content": prompt]],
            "max_tokens": 64
        ]
        var request = URLRequest(url: endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await NetworkSession.data(for: request, policy: .nonIdempotent)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else { return "" }
        return content
    }
    private nonisolated func classifyCallOpenAI(prompt: String, model: LLMModel, apiKey: String) async throws -> String {
        let client = OpenAICompatibleClient.openAI(model: model, apiKey: apiKey)
        return try await client.textCompletion(prompt: prompt, maxTokens: 64)
    }
    func performBatchOCR(
        fileURLs: [URL],
        originalFiles: [URL],
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        outputDirectory: URL,
        sendPreviousImage: Bool,
        enableTagging: Bool,
        enableCollectionSegmentation: Bool = false,
        confirmCollectionIDs: Bool = false,
        reviewDocumentSegmentation: Bool = false,
        reviewWholeRun: Bool = true,
        customPrompt: String? = nil,
        imageScale: Double = 1.0,
        runConfig: SessionProcessingConfig? = nil,
        mixedPDFOutcomes: [MixedPDFOutcome]? = nil
    ) async {
        let total = fileURLs.count

        StageMetrics.current?.transition(to: "submittingBatch")
        defer { StageMetrics.current?.transition(to: nil) }

        // Find regions before the first irreversible submission. The durable manifest records identities,
        // not scratch paths; the server owns the encoded images once submission has completed.
        let preparationJobs = jobs.map(\.id)
        statusMessage = "Finding newspaper regions…"
        let newspaper: NewspaperBatch.Prepared
        do {
            newspaper = try await NewspaperPageReader.$scanDetector.withValue(NewspaperDetector.scans(activeResolvedSettings?.values)) {
                try await NewspaperBatch.prepare(fileURLs: fileURLs, sendPreviousImage: sendPreviousImage)
            }
        }
        catch {
            guard jobs.map(\.id) == preparationJobs else { return }
            batchPollInterrupted = true
            isProcessing = false
            statusMessage = "Batch preparation stopped. No batch requests were sent."
            return
        }
        defer { newspaper.removeScratch() }
        guard !Task.isCancelled, jobs.map(\.id) == preparationJobs else { return }
        let preparedRequests = newspaper.manifest.hasExpandedPages ? newspaper.requests : nil
        if var history = activeRunHistory {
            history.reserveNewspaperBatch(newspaper.manifest)
            let price = (history.imageEstimate(count: total)?.totalBatch ?? 0) + history.newspaperBatchExtraCost
            guard reserveMonthlySpend(price, for: "the provider batch") else {
                // Admission sent no requests. An earlier poll's flag does not describe this stop.
                batchPollInterrupted = false
                return
            }
            activeRunHistory = history
        }

        // This submission's own money count and cause, cleared before the first create (W16.bat3-fu2).
        // `batchPollInterrupted` is the standing warning about what happens when paid-batch state is left
        // to carry over between runs — a stale total here would put a PREVIOUS batch's jobs into this one's
        // interruption message, which is the same class of lie in the other direction.
        paidJobsCreatedThisSubmission = []
        lastPaidBatchInterruptionReport = nil

        // Mark all as processing
        for i in 0..<total { jobs[i].status = .processing }

        // Submit batch
        statusMessage = "Submitting batch (\(total) files)…"

        // Write a complete recovery journal BEFORE the first irreversible provider request. The server ID
        // list starts empty and is advanced immediately after each create response. If a response is lost,
        // the retained `submissionComplete == false` journal makes that ambiguity visible instead of
        // silently starting a second paid run.
        let submittedAt = Date()
        let immutableFingerprint = Self.runFingerprint(
            files: originalFiles, outputDirectory: outputDirectory, taggingMode: taggingMode,
            enableTagging: enableTagging, batchMode: true, preserveInputOrder: true)
        var initialPendingBatch = PendingBatch(
            batchId: "", provider: provider, model: model,
            thinkingLevel: thinkingLevel, fileURLs: originalFiles,
            outputDirectory: outputDirectory, enableTagging: enableTagging,
            enableCollectionSegmentation: enableCollectionSegmentation,
            sendPreviousImage: sendPreviousImage, submittedAt: submittedAt,
            confirmCollectionIDs: confirmCollectionIDs,
            reviewDocumentSegmentation: reviewDocumentSegmentation,
            customPrompt: customPrompt,
            taggingMode: taggingMode,
            runFingerprint: immutableFingerprint,
            exportOriginals: exportOriginals,
            lifecycleVersion: PendingBatch.currentLifecycleVersion,
            submittedChunkIds: [], consumedChunkIds: [],
            submissionComplete: false, completedResults: [:], completedOutputPaths: [:],
            mixedPDFOutcomes: mixedPDFOutcomes
        )
        initialPendingBatch.savedDatingEnabled = runConfig?.savedDatingEnabled
        if newspaper.manifest.hasExpandedPages || newspaper.manifest.pages.contains(where: { $0.fallback != nil }) {
            initialPendingBatch.newspaperManifest = newspaper.manifest
            initialPendingBatch.newspaperParts = [:]
        }
        // Live Capture already supplies the boundaries, so its batch must not start a window segmenter.
        let preGrouped = preGroupedBoundaries.count == originalFiles.count && !originalFiles.isEmpty
        initialPendingBatch.segmentationApproach = preGrouped
            ? .manual : (runConfig?.segmentationApproach ?? SegmentationApproach.stored())
        if initialPendingBatch.segmentationApproach == .local {
            initialPendingBatch.segmentationPartner = SegmentationApproach.storedLocalPartner()
        }
        initialPendingBatch.chatGPTWindowRoute = activeChatGPTWindowRoute
        initialPendingBatch.claudeWindowRoute = activeClaudeWindowRoute
        initialPendingBatch.localWindowConnection = activeLocalWindowConnection
        initialPendingBatch.cascade = Self.ocrCallValues(for: runConfig).cascade
        initialPendingBatch.outputSubfolders = outputSubfolders.isEmpty ? nil : outputSubfolders   // W47.ct-processor-intake
        initialPendingBatch.resolvedSettings = activeResolvedSettings
        initialPendingBatch.reviewWholeRun = reviewWholeRun
        let logicalSpreads = Set(catalogueRun?.spreadPairs.flatMap { $0 } ?? [])
        guard let sourceIdentities = SourceFileIdentity.captureMap(urls: originalFiles, skipping: logicalSpreads) else {
            statusMessage = "Could not verify source files for the paid-batch journal. No batch requests were sent."
            batchPollInterrupted = true
            isProcessing = false
            return
        }
        initialPendingBatch.sourceIdentities = sourceIdentities
        guard let persistedInitialBatch = Self.savePendingBatch(initialPendingBatch) else {
            statusMessage = "Could not create a safe paid-batch journal. No batch requests were sent."
            batchPollInterrupted = true
            isProcessing = false
            return
        }
        activePendingBatch = persistedInitialBatch
        recordActiveRunInCollection(kind: "batch")
        // This submission owns the journal now, so no previous Stop's address may be consulted again
        // (W16.bat5-fu). The identity check would refuse a stale one anyway; clearing it here means the
        // property never outlives the batch it names.
        closedPaidBatchJournalAddress = nil
        activeBatch = BatchContext(
            batchId: "", apiKey: apiKey, model: model,
            thinkingLevel: thinkingLevel, provider: provider)

        // W49.proc-quit-waits-batch-submit: a create request cut off by a quit or Stop leaves the outcome uncertain (the
        // job may exist, billed, with no ID here), so both can wait for the reply: the pass ends once every job created
        // is journaled and the submission marked complete. Any failure exit drops the wait instead.
        let submitPass = beginDrainablePass(.batchSubmission)
        var submitPassOpen = true
        defer { if submitPassOpen { abandonDrainablePass(submitPass) } }

        // W49.proc-fix-s026: the run's own size target, as the direct path's `performOCRCall` uses (W16.cfg6).
        let batchStandardImageMB = Self.ocrCallValues(for: runConfig).standardImageMB
        let batchId: String
        do {
            switch provider {
            case .anthropic:
                let client = AnthropicBatchClient(apiKey: apiKey, model: model, thinkingLevel: thinkingLevel)
                batchId = try await client.submitBatch(fileURLs: fileURLs, sendPreviousImage: sendPreviousImage, customPrompt: customPrompt, imageScale: imageScale, standardImageMB: batchStandardImageMB, preparedRequests: preparedRequests)
                guard recordSubmittedBatchChunk(batchId) else {
                    throw OCRError.networkError("Could not persist the submitted Anthropic batch ID")
                }
            case .mistral:
                let client = MistralBatchClient(apiKey: apiKey, model: model)
                batchId = try await client.submitBatch(fileURLs: fileURLs, imageScale: imageScale, standardImageMB: batchStandardImageMB, preparedRequests: preparedRequests)
                guard recordSubmittedBatchChunk(batchId) else {
                    throw OCRError.networkError("Could not persist the submitted Mistral batch ID")
                }
            case .gemini:
                let client = GeminiBatchClient(apiKey: apiKey, model: model, thinkingLevel: thinkingLevel)
                batchId = try await client.submitBatch(
                    fileURLs: fileURLs, sendPreviousImage: sendPreviousImage,
                    customPrompt: customPrompt, imageScale: imageScale, standardImageMB: batchStandardImageMB,
                    preparedRequests: preparedRequests
                ) { [weak self] chunkId in
                    guard let self else {
                        throw OCRError.networkError("Batch owner was released during submission")
                    }
                    guard await self.recordSubmittedBatchChunk(chunkId) else {
                        throw OCRError.networkError("Could not persist a submitted Gemini chunk ID")
                    }
                }
            case .openai:
                // Unreachable: `supportsBatch == false` gates OpenAI out of the batch path (Pipeline
                // `batchMode && provider.supportsBatch`). Defensive arm keeps the switch exhaustive;
                // Phase 4 adds a real OpenAIBatchClient. The throw is caught below → jobs marked failed.
                throw OCRError.networkError("OpenAI batch is not supported in this version")
            case .appleVision:
                throw OCRError.networkError("Apple Vision runs on this Mac and does not support batch submission")
            case .openrouter:
                // Unreachable for the same reason as OpenAI: `supportsBatch == false`.
                throw OCRError.networkError("OpenRouter has no batch submission")
            }
            // `performBatchOCR`'s FIFTH interrupted exit (W16.bat3-fu). The batch is PAID by the time
            // control reaches here and every acknowledged chunk ID is already journaled — only the
            // "submission finished" marker failed to persist, or Stop closed the journal out from under it.
            // Back in `processFiles` this exit is judged purely on `batchPollInterrupted`, so say so
            // explicitly rather than inheriting the flag a PREVIOUS run left set (nothing resets it at the
            // start of a run). `markBatchSubmissionComplete()` now reports itself on both of its failure
            // paths; this is the belt that keeps the exit correct if a future edit adds a quiet third.
            guard markBatchSubmissionComplete() else {
                batchPollInterrupted = true
                isProcessing = false
                return
            }
        } catch is ProcessFilesMonthlySpend.ReadingDeclined {
            reportInterruptedBatchSubmission(localRefusal: monthlyStopMessage,
                address: ClosedPaidBatchJournalAddress(persistedInitialBatch))
            return
        } catch let link as PaidRequests.BatchLinkFailure {
            if recordSubmittedBatchChunk(link.jobID, paidAttemptID: link.attemptID) {
                statusMessage = link.localizedDescription
            }
            batchPollInterrupted = true
            isProcessing = false
            checkForPendingBatch()
            return
        } catch {
            NSLog("[ArchiveProcessor] paid-batch submission interrupted: %@", error.localizedDescription)
            reportInterruptedBatchSubmission(
                refusal: error as? BatchCreateRefusal,
                address: ClosedPaidBatchJournalAddress(persistedInitialBatch))
            return
        }

        // `batchId` is retained as the provider client's compatibility return value. The authoritative ID
        // list is the just-persisted journal (and must agree unless a future provider normalizes its ID).
        guard activePendingBatch?.batchId == batchId else {
            statusMessage = "Submitted batch IDs did not match the recovery journal. The journal was kept for review."
            batchPollInterrupted = true
            isProcessing = false
            return
        }
        if activePendingMixedPDF != nil {
            if catalogueRun == nil { Self.deletePendingMixedPDF() }
            activePendingMixedPDF = nil
            pendingMixedPDFInfo = nil
        }
        // A quit or Stop that waited is carried out here: Stop cancels every journaled job, a quit leaves them for Resume.
        submitPassOpen = false
        endDrainablePass(submitPass)
        guard !Task.isCancelled else { batchPollInterrupted = true; return }
        newspaper.removeScratch()
        statusMessage = "Batch submitted. Waiting for results…"

        // Poll for completion
        await pollBatchUntilComplete(
            batchId: batchId, provider: provider, model: model,
            thinkingLevel: thinkingLevel, apiKey: apiKey,
            fileURLs: fileURLs, outputDirectory: outputDirectory,
            runConfig: runConfig
        )

        // Keep the pending batch if polling was interrupted transiently, or while post-OCR stages keep progress.
        if monthlySpend == nil, activePendingBatch?.keepsPostOCRProgress != true {
            retirePaidBatchJournalIfPollCompleted()
        }
        activeBatch = nil
        progress = 0.7
    }
    /// Shared polling loop used by both initial batch processing and resume.
    func pollBatchUntilComplete(
        batchId: String,
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        fileURLs: [URL],
        outputDirectory: URL,
        runConfig: SessionProcessingConfig? = nil,
        /// Test-only override of the wait between status checks (W16.bat7-fu). An ordinary defaulted
        /// parameter rather than a global: production passes nothing and gets the shipped 30s/60s schedule
        /// below, while the headless contract passes ~0 so it can drive the poll's *exits* without spending
        /// 30 seconds per scenario. It cannot change what the poll decides — only how long it waits first.
        pollInterval: Duration? = nil
    ) async {
        var pollCount = 0
        var consecutiveErrors = 0
        var batchComplete = false
        // Assigning `false` here is what makes every silent exit below a *decision*, not an omission: the
        // callers read this one fact to choose between keeping and DELETING the paid batch's recovery
        // journal, so a `return` that leaves it `false` is this run positively asserting "the poll finished
        // cleanly". Four of them used to do exactly that while unwinding from a downstream step that could
        // NOT persist (W16.bat7) — they now all set it, marked `// W16.bat7` at each site. The fourth sits
        // in `sweepJobsWithNoBatchResult`, extracted below so that one can be driven rather than read.
        batchPollInterrupted = false
        // Segmentation can resume from materialized OCR even after the provider's results expire.
        if activePendingBatch?.resultsCollected == true { return }
        stageProgress = .init(.readingPages, completed: 0, total: max(1, fileURLs.count))
        defer { stageProgress = nil }
        var consumedChunkIds = Set(activePendingBatch?.consumedChunkIds ?? [])
        // How many times a chunk has come back terminal-but-empty, and the chunks already given up on
        // (W16.bat1-fu). Poll-session state, deliberately not journaled: the give-up is terminal within
        // the run, so it never has to survive one — and a resume is the operator asking to look again.
        var emptyResultChecks: [String: Int] = [:]
        var emptyChunkIds: Set<String> = []
        let maxPolls = 1500   // safety backstop (~24h at these intervals) so a stuck/unknown state can't poll forever
        while !batchComplete {
            // Stop was pressed. The server-side job is PAID and may still be running, so this exit must
            // report itself INTERRUPTED like every other one: both callers decide the fate of the recovery
            // journal — the only local record of that job — from `batchPollInterrupted`, and a silent
            // `return` here had them delete it while `cancel()` told the operator it was kept (W16.bat3).
            guard !Task.isCancelled else { batchPollInterrupted = true; return }
            if pollCount >= maxPolls {
                statusMessage = "Batch timed out after \(pollCount) status checks — it's kept so you can resume it."
                batchPollInterrupted = true
                break
            }

            // Poll every 30s for the first ~5 min (few batches finish faster), then back off to 60s.
            let interval: Duration = pollInterval ?? (pollCount < 10 ? .seconds(30) : .seconds(60))
            try? await Task.sleep(for: interval)
            pollCount += 1

            // The Stop that arrives during the wait, which is where nearly all of them land: `Task.sleep`
            // returns early on cancellation, so this is the guard a cancelled poll normally leaves through.
            // Same rule as the one at the top of the loop — the journal survives an interruption (W16.bat3).
            guard !Task.isCancelled else { batchPollInterrupted = true; return }

            do {
                switch provider {
                case .anthropic:
                    let client = AnthropicBatchClient(apiKey: apiKey, model: model, thinkingLevel: thinkingLevel)
                    let status = try await client.checkStatus(batchId: batchId)
                    let nextReading = ProcessingStageProgress(.readingPages, completed: status.completed, total: max(1, status.total))
                    if let prev = stageProgress, prev.stage == .readingPages, let prevF = prev.fraction, let nextF = nextReading.fraction {
                        stageProgress = .init(.readingPages, fraction: max(prevF, nextF))
                    } else {
                        stageProgress = nextReading
                    }
                    progress = Double(status.completed) / Double(max(1, status.total)) * 0.7
                    statusMessage = "Batch processing… \(status.completed)/\(status.total) complete"

                    if status.isComplete {
                        if let url = status.resultsURL {
                            stageProgress = .init(.writingPDFs)
                            statusMessage = "Retrieving batch results…"
                            let results = try await client.retrieveResults(resultsURL: url, jobID: batchId,
                                                                             confirmedNoCharge: status.confirmedNoCharge)
                            // W16.bat7 — `processBatchResults` only says no when a result could not be
                            // PERSISTED, which leaves paid pages unwritten. Keep the journal.
                            guard await processBatchResults(
                                results, fileURLs: fileURLs, model: model, apiKey: apiKey,
                                outputDirectory: outputDirectory, runConfig: runConfig)
                            else { batchPollInterrupted = true; return }
                        } else {
                            statusMessage = "Batch completed but no results available"
                            markBatchJobsWithoutResults(reason: statusMessage)
                        }
                        batchComplete = true
                    }

                case .mistral:
                    let client = MistralBatchClient(apiKey: apiKey, model: model)
                    let status = try await client.checkStatus(batchId: batchId)
                    let nextReading = ProcessingStageProgress(.readingPages, completed: status.completedRequests, total: max(1, status.totalRequests))
                    if let prev = stageProgress, prev.stage == .readingPages, let prevF = prev.fraction, let nextF = nextReading.fraction {
                        stageProgress = .init(.readingPages, fraction: max(prevF, nextF))
                    } else {
                        stageProgress = nextReading
                    }
                    progress = Double(status.completedRequests) / Double(max(1, status.totalRequests)) * 0.7
                    statusMessage = "Batch processing… \(status.completedRequests)/\(status.totalRequests) complete"

                    if status.isTerminal {
                        if let fileId = status.outputFileId {
                            stageProgress = .init(.writingPDFs)
                            statusMessage = "Retrieving batch results…"
                            let results = try await client.retrieveResults(outputFileId: fileId, jobID: batchId,
                                                                             confirmedNoCharge: status.confirmedNoCharge)
                            // W16.bat7 — same exit, same reason as the Anthropic arm above.
                            guard await processBatchResults(
                                results, fileURLs: fileURLs, model: model, apiKey: apiKey,
                                outputDirectory: outputDirectory, runConfig: runConfig)
                            else { batchPollInterrupted = true; return }
                        } else {
                            statusMessage = "Batch \(status.status.lowercased())"
                            markBatchJobsWithoutResults(reason: statusMessage)
                        }
                        batchComplete = true
                    }

                case .gemini:
                    let client = GeminiBatchClient(apiKey: apiKey, model: model, thinkingLevel: thinkingLevel)
                    // New journals carry ordered IDs; legacy manifests retain their comma-separated IDs.
                    let geminiBatchIds = activePendingBatch?.effectiveChunkIds
                        ?? PendingBatch.parseChunkIDs(batchId)
                    var allComplete = true
                    var anyFailed = false
                    var stateDisplays: [String] = []

                    for singleBatchId in geminiBatchIds {
                        // Skip chunks whose results were already fetched + turned into PDFs on an earlier
                        // poll — otherwise every ~1-min poll re-downloads and re-processes (re-rotates,
                        // re-PDFs) every finished chunk until the slowest lands, multiplying cost + time.
                        // Count them as complete so allComplete still reflects the whole batch.
                        if consumedChunkIds.contains(singleBatchId) { stateDisplays.append("succeeded"); continue }
                        // Likewise for a chunk already given up on as empty (W16.bat1-fu): re-reading it
                        // every poll while slower chunks finish would just re-download nothing. It counts
                        // as terminal — its files fail in the completion sweep.
                        if emptyChunkIds.contains(singleBatchId) { stateDisplays.append("failed"); continue }
                        let status = try await client.checkStatus(batchName: singleBatchId)
                        let stateDisplay = status.state
                            .replacingOccurrences(of: "BATCH_STATE_", with: "")
                            .replacingOccurrences(of: "JOB_STATE_", with: "")
                            .lowercased()
                        stateDisplays.append(stateDisplay)

                        if !status.isComplete {
                            allComplete = false
                        } else {
                            let succeeded = status.state == "BATCH_STATE_SUCCEEDED" || status.state == "JOB_STATE_SUCCEEDED"
                            if succeeded {
                                // Which arm the pages come from is decided in one pure place, because
                                // *emptiness* is the trap: an empty inline container used to take the
                                // inline arm, suppress the result-file fetch, and mark a paid chunk
                                // consumed with zero pages (W16.bat1-fu).
                                let results: [String: OCRResult]
                                switch GeminiBatchClient.resultsSource(for: status) {
                                case .inline(let inlineResults):
                                    results = inlineResults
                                case .file(let fileName):
                                    results = try await client.retrieveResults(resultFileName: fileName, jobID: singleBatchId,
                                                                                     confirmedNoCharge: status.confirmedNoCharge)
                                case .noneAvailable:
                                    results = [:]
                                }

                                // A finished chunk that hands back nothing is never consumed — the
                                // outcome is decided by a pure, pinned rule rather than inline here.
                                let emptyObservations: Int
                                if results.isEmpty {
                                    emptyObservations = (emptyResultChecks[singleBatchId] ?? 0) + 1
                                    emptyResultChecks[singleBatchId] = emptyObservations
                                } else {
                                    emptyObservations = 0
                                }

                                switch GeminiBatchClient.chunkOutcome(
                                    resultCount: results.count,
                                    emptyObservations: emptyObservations,
                                    limit: GeminiBatchClient.emptyResultCheckLimit
                                ) {
                                case .recheck:
                                    allComplete = false
                                    if !stateDisplays.isEmpty {
                                        stateDisplays[stateDisplays.count - 1] = "succeeded (awaiting results)"
                                    }
                                    continue

                                case .reportEmpty:
                                    // The grace is spent. This chunk is NOT marked consumed — nothing
                                    // was materialized from it — but the batch is still allowed to
                                    // complete: blocking it would strand every page that DID arrive,
                                    // and a chunk that produces nothing has to be terminal rather than
                                    // a run that can never end. The completion sweep below then gives
                                    // each of this chunk's files an explicit `no_result` failure with an
                                    // output record, which the retry pass can act on. Remembered so the
                                    // remaining polls don't re-fetch it while slower chunks finish.
                                    emptyChunkIds.insert(singleBatchId)
                                    statusMessage = "A finished batch chunk returned no pages after \(emptyObservations) checks. Its files are reported as failed; nothing was marked complete for it."
                                    NSLog("[ArchiveProcessor] paid-batch chunk %@ reported %@ with no readable results after %d checks; not consumed, its files fail",
                                          singleBatchId, status.state, emptyObservations)
                                    continue

                                case .materialize:
                                    let materialized = await processBatchResults(
                                        results, fileURLs: fileURLs, model: model, apiKey: apiKey,
                                        outputDirectory: outputDirectory, runConfig: runConfig)
                                    // W16.bat7 — the `markBatchChunkConsumed` half reports itself (its
                                    // mutator ends in `reportInterruptedPaidBatch`); the `materialized`
                                    // half did not. Set it here so BOTH halves keep the journal, rather
                                    // than one of them being safe only because the other happens to run.
                                    guard materialized, markBatchChunkConsumed(singleBatchId)
                                    else { batchPollInterrupted = true; return }
                                    consumedChunkIds.insert(singleBatchId)
                                    emptyResultChecks[singleBatchId] = nil
                                }
                            } else {
                                if case .file(let fileName) = GeminiBatchClient.resultsSource(for: status) {
                                    _ = try await client.retrieveResults(resultFileName: fileName, jobID: singleBatchId,
                                                                         confirmedNoCharge: status.confirmedNoCharge)
                                }
                                anyFailed = true
                            }
                        }
                    }

                    if geminiBatchIds.count > 1 {
                        let completedCount = stateDisplays.filter { $0 == "succeeded" || $0 == "failed" || $0 == "cancelled" || $0 == "expired" }.count
                        statusMessage = "Batch processing… \(completedCount)/\(geminiBatchIds.count) chunks (\(stateDisplays.first ?? "unknown"))"
                    } else {
                        statusMessage = "Batch processing… (\(stateDisplays.first ?? "unknown"))"
                    }

                    if allComplete {
                        if anyFailed {
                            markBatchJobsWithoutResults(reason: "The batch ended without an OCR result for this file.")
                        }
                        batchComplete = true
                    }

                case .openai:
                    // Unreachable: OpenAI never enters the batch path (`supportsBatch == false`, and
                    // submitBatch throws for it). Keeps the switch exhaustive; Phase 4 adds a real poll.
                    batchComplete = true
                case .appleVision, .openrouter:
                    // Neither creates a server-side batch. Treat a malformed/programmatic call as
                    // interrupted so its journal is preserved rather than falsely marked completed.
                    batchPollInterrupted = true
                    return
                }
                consecutiveErrors = 0   // this poll cycle completed without throwing
            } catch {
                consecutiveErrors += 1
                statusMessage = "Error checking batch: \(error.localizedDescription). Retrying… (attempt \(consecutiveErrors))"
                // A persistently-failing status check (e.g. 404 after the batch expired/was deleted,
                // or an unrecognized terminal state) must not poll forever.
                if consecutiveErrors >= 10 {
                    // Likely a transient network outage, not a dead batch — keep it resumable rather than
                    // marking every file failed and letting the caller delete the pending batch (which
                    // would strand a completed, already-paid-for server-side batch with no way back).
                    statusMessage = "Lost the connection while checking the batch (\(consecutiveErrors) tries). It's kept — use Resume pending batch when you're back online."
                    batchPollInterrupted = true
                    break
                }
            }
        }

        // If polling was interrupted transiently (network streak / timeout), leave still-processing jobs
        // as-is (do NOT mark them failed) and return with the pending batch preserved — the caller keeps
        // it resumable. Only sweep to failure on a genuine terminal completion.
        guard !batchPollInterrupted else { return }
        guard await sweepJobsWithNoBatchResult(
            model: model, outputDirectory: outputDirectory, runConfig: runConfig) else { return }
        if let batch = activePendingBatch, batch.keepsPostOCRProgress, batch.submissionComplete,
           batch.completedResults.count == batch.fileURLs.count, !Task.isCancelled {
            persistPendingBatchMutation(
                failureMessage: "Could not record that batch OCR finished. The paid batch was kept for Resume."
            ) { $0.resultsCollected = true }
        }
    }
    /// The completion sweep. The whole batch reached a terminal state, so any job still `.processing` got no
    /// result: give each a proper failure output with a specific reason — in particular, distinguish a
    /// locally-unreadable source image (silently skipped at submit time) from "the provider returned no
    /// result for this file". Done ONCE here (not per-chunk in `processBatchResults`) so multi-chunk Gemini
    /// batches don't falsely fail files whose chunk finished on a later poll.
    ///
    /// Returns `false` when a failure output could not be RECORDED — and in that case it has already set
    /// `batchPollInterrupted`, because a sweep that cannot write has not finished the poll cleanly and the
    /// paid batch's journal must survive (W16.bat7). Extracted from the tail of `pollBatchUntilComplete`
    /// for exactly the reason `retirePaidBatchJournalIfPollCompleted` was: reaching it needs a real paid
    /// submission, so that exit could only be read, never driven (`BatchPollPersistFailureContract`).
    /// The extraction itself changed no behaviour — same loop, same guard, same order, and the caller's
    /// `return` became this function's `false`. The loop has since been re-shaped by W16.bat9 (below), which
    /// is a behaviour change on one input only: a `jobs` array mutated while this is suspended.
    func sweepJobsWithNoBatchResult(
        model: LLMModel,
        outputDirectory: URL,
        runConfig: SessionProcessingConfig? = nil
    ) async -> Bool {
        // W16.bat9 — the list this sweep is FOR, snapshotted before it can suspend. `handleOCRResult` below
        // suspends on a DETACHED PDF write, and a detached task goes on running after this run is cancelled:
        // `cancel()` clears `isProcessing` synchronously (and says so — the run "goes on unwinding
        // afterwards"), which re-enables the **Clear** button, whose action is `jobs = []`. The old
        // `for i in jobs.indices where jobs[i].status == .processing` iterated an index range captured once
        // and re-subscripted the CURRENT array, so one click during a suspension put the next `jobs[i]` out
        // of range: SIGTRAP on the money path, before `handleOCRResult`'s own bounds guard could report
        // anything. Re-validating each slot against the snapshot on arrival covers both ways that goes wrong
        // — the row is gone (out of range), or the row is a different file's. The second is not hypothetical:
        // Stop, Clear, re-drop and Start gives the NEW run's jobs the same indices and the same `.processing`
        // status, and a bounds-only check would let this stale sweep mark them failed and write failure
        // outputs over a live run.
        // W16.bat10 — the slot's identity is the JOB's id, not its source URL: a list cleared and re-dropped
        // with the same file at the same index passes a source comparison and fails this one.
        if let pending = activePendingBatch, let manifest = pending.newspaperManifest {
            var missing: [String: OCRResult] = [:]
            for page in manifest.pages where page.isExpanded && pending.completedResults[String(page.fileIndex)] == nil {
                for key in page.requestIDs where pending.newspaperParts?[key] == nil {
                    missing[key] = OCRResult(text: nil, classification: nil,
                        errorMessage: "The batch returned no result for this region.", errorCode: "no_result")
                }
            }
            if !missing.isEmpty {
                guard await processBatchResults(missing, fileURLs: pending.fileURLs.map { pdfToImageMap[$0] ?? $0 }, model: model,
                    apiKey: activeBatch?.apiKey ?? "", outputDirectory: outputDirectory, runConfig: runConfig) else {
                    batchPollInterrupted = true; return false
                }
            }
        }
        let sweptSlots: [(index: Int, source: URL, jobID: OCRJob.ID)] = jobs.indices
            .filter { jobs[$0].status == .processing }
            .map { (index: $0, source: jobs[$0].sourceURL, jobID: jobs[$0].id) }
        for slot in sweptSlots {
            guard slot.index < jobs.count,
                  jobs[slot.index].id == slot.jobID,
                  jobs[slot.index].status == .processing else { continue }
            let i = slot.index
            let url = slot.source
            let readable = ImageEncoding.loadImageAsJPEG(url: url, scale: 1.0) != nil
            let synthetic = OCRResult(
                text: nil, classification: nil, rotationDegrees: 0,
                errorMessage: readable ? "No result was returned for this file by the batch."
                                       : "Could not read the source image (unsupported or corrupt file).",
                errorCode: readable ? "no_result" : "image_unreadable"
            )
            // W16.bat7 — the one exit of the four with a concretely reachable silent trigger:
            // `handleOCRResult`'s own `guard index >= 0 && index < jobs.count`, which reports nothing.
            // A sweep that could not record its failure outputs has not finished cleanly either.
            guard await handleOCRResult(
                synthetic, index: i, jobID: slot.jobID, url: url, model: model,
                outputDirectory: outputDirectory, runConfig: runConfig)
            else { batchPollInterrupted = true; return false }
        }
        return true
    }
    private func processBatchResults(
        _ results: [String: OCRResult],
        fileURLs: [URL],
        model: LLMModel,
        apiKey: String,
        outputDirectory: URL,
        runConfig: SessionProcessingConfig? = nil
    ) async -> Bool {
        // From the terminal provider response through the per-result journal writes, an output PDF can be
        // on disk without its completion fact yet. Bind that window to this exact journal so Stop keeps it
        // even when the server confirms cancellation before `handleOCRResult` gets back to the main actor.
        // The identity (not a shared Bool) prevents a late old run from changing a newer batch's decision.
        let materializationAddress = ClosedPaidBatchJournalAddress(activePendingBatch)
        if let materializationAddress { batchResultMaterializationAddress = materializationAddress }
        defer {
            if batchResultMaterializationAddress == materializationAddress {
                batchResultMaterializationAddress = nil
            }
        }
        // Persist every region part BEFORE a provider chunk may be marked consumed. Regions from the same
        // page can arrive in different Gemini chunks, including across a quit and Resume.
        var results = results
        if var pending = activePendingBatch, let manifest = pending.newspaperManifest {
            guard ClosedPaidBatchJournalAddress(activePendingBatch) == materializationAddress else { return false }
            let allowed = Set(manifest.pages.flatMap(\.requestIDs))
            var parts = pending.newspaperParts ?? [:]
            for (key, value) in results where allowed.contains(key) { parts[key] = value }
            pending.newspaperParts = parts
            guard let saved = Self.savePendingBatch(pending) else { return false }
            activePendingBatch = saved
            results = NewspaperBatch.aggregate(manifest: manifest, parts: parts)
            for (key, var result) in results {
                if parts[key] == nil, var layout = result.newspaperLayout {
                    layout.estimatedExtraCost = Double(max(0, layout.requests - 1))
                        * PageKindRouting.pagePrice(model, imageScale: Self.liveImageScaleFraction(),
                            sendPreviousImage: pending.sendPreviousImage && (NewspaperBatch.originalIndex(key) ?? 0) > 0,
                            contextCharCount: 0) * model.batchDiscount
                    result.newspaperLayout = layout
                    results[key] = result
                }
            }
        }
        // Parse valid entries upfront so the task group doesn't need to touch fileURLs.
        // A resumed paid batch restores these keys from disk. Skip them before output-path allocation so
        // re-fetching an incompletely acknowledged chunk cannot create duplicate "(2)" PDFs.
        let alreadyCompleted = Set(activePendingBatch?.completedResults.keys.map { $0 } ?? [])
        // W16.bat10 — the job identity is read HERE, on the main actor, before the rotation detection below
        // can suspend: that is the run this chunk's results belong to. It is deliberately optional rather
        // than a filter, because an entry whose index is past `jobs` must keep reporting "not persisted" the
        // way today's bounds guard does (a silent drop would let the poll call the batch clean and retire a
        // paid journal).
        let entries: [(index: Int, url: URL, previousURL: URL?, jobID: OCRJob.ID?, result: OCRResult)]
            = results.compactMap { (customId, result) in
            let indexStr = customId.replacingOccurrences(of: "file-", with: "")
            guard !alreadyCompleted.contains(indexStr),
                  let index = Int(indexStr), index >= 0, index < fileURLs.count else { return nil }
            return (index, fileURLs[index], index > 0 ? fileURLs[index - 1] : nil,
                    jobs.indices.contains(index) ? jobs[index].id : nil, result)
        }
        guard !entries.isEmpty else { return true }
        let priorStage = stageProgress
        stageProgress = .init(.writingPDFs, completed: 0, total: entries.count)
        defer { stageProgress = Task.isCancelled ? nil : priorStage }
        var completed = 0

        // M4 perf fix: detect rotation concurrently (bounded) instead of serially.
        // handleOCRResult runs back on MainActor (serialized) for state updates;
        // its PDF gen is off-MainActor via M3.
        let ocrRun = Self.ocrCallValues(for: runConfig)
        let scanDetector = NewspaperDetector.scans(activeResolvedSettings?.values)
        let newspaperSpend = activeRunHistory?.newspaperSpend
        let rotationMode = ocrRun.rotationMode
        let gateway = currentGateway
        let localAgent = currentLocalAgent
        let maxConcurrent = max(1, ProcessInfo.processInfo.activeProcessorCount - 2)
        // W41.app-ocr-default-fu1 — a page Gemini's batch refused goes to a second reader here, once, as the
        // synchronous path does in `performOCRCall`. The request matches the batch's own: its prompt, its
        // previous-image setting, and the live size fraction a batch resume also uses. A page already in
        // `completedResults` was filtered out above, so a re-fetched chunk never buys a second read twice.
        // W41.app-ocr-cascade: a page the batch's model failed (or disagrees with Vision on) is escalated the same
        // way here, once. Off the direct route (gateway, Local Agent) neither runs.
        let direct = gateway == nil && localAgent == nil
        let batchRoute = ReadQualityDisagreement.Route(provider: model.provider, modelID: model.id)
        let secondReaderFallback = model.provider == .gemini && direct
        let batchCascade = direct ? ocrRun.cascade : .off
        let fallbackPrompt = activePendingBatch?.customPrompt
        let fallbackPreviousImage = activePendingBatch?.sendPreviousImage ?? false
        let fallbackScale = Self.liveImageScaleFraction()
        let batchThinking = activePendingBatch?.thinkingLevel
        let expandedPages = Set(activePendingBatch?.newspaperManifest?.pages.filter(\.isExpanded).map(\.fileIndex) ?? [])
        var allPersisted = true
        await withTaskGroup(of: (Int, URL, OCRJob.ID?, OCRResult, Bool).self) { group in
            var iter = entries.makeIterator()

            func addNext() -> Bool {
                guard let entry = iter.next() else { return false }
                group.addTask {
                    await NewspaperPageReader.$spend.withValue(newspaperSpend) {
                      await NewspaperPageReader.$scanDetector.withValue(scanDetector) {
                        await NewspaperPageReader.$hasBasePageAllowance.withValue(false) {
                            var first = entry.result
                            if first.errorCode == NewspaperBatch.failedRegionCode {
                                let standardCost = PageKindRouting.pagePrice(model, imageScale: fallbackScale,
                                    sendPreviousImage: fallbackPreviousImage && entry.previousURL != nil, contextCharCount: 0)
                                do {
                                    try Task.checkCancellation()
                                    if await newspaperSpend?.allowsExtra(standardCost) == false {
                                        throw ProcessFilesMonthlySpend.ReadingDeclined()
                                    }
                                    let reader = try PageReaders.reader(provider: model.provider, model: model, apiKey: apiKey,
                                                                        thinkingLevel: batchThinking, newspaperLayout: false)
                                    let spendID = UUID()
                                    let countAttempt = await newspaperSpend?.hasMonthlyLimit == true
                                    if countAttempt {
                                        newspaperSpend?.add(standardCost, id: spendID, source: entry.url, baseAllowance: false)
                                    }
                                    var whole = try await reader.read(PageReaderInput(
                                        imageURL: entry.url, previousImageURL: fallbackPreviousImage ? entry.previousURL : nil,
                                        customPrompt: fallbackPrompt, imageScale: fallbackScale)).detail
                                    var note = first.newspaperLayout
                                    let wholeAttempts = max(1, whole.providerRequestCount ?? 1)
                                    let wholeCost = standardCost * Double(wholeAttempts)
                                    let extra = (note?.estimatedExtraCost ?? 0) + wholeCost
                                    note?.estimatedExtraCost = extra
                                    if let n = note {
                                        note = NewspaperLayoutRecord(regions: n.regions, requests: n.requests + wholeAttempts,
                                            coverage: n.coverage, filled: n.filled, fallback: n.fallback,
                                            estimatedExtraCost: n.estimatedExtraCost, standardFallbackCost: wholeCost)
                                    }
                                    if !countAttempt {
                                        newspaperSpend?.add(wholeCost, id: spendID, source: entry.url, baseAllowance: false)
                                    } else if wholeAttempts > 1 {
                                        newspaperSpend?.add(standardCost * Double(wholeAttempts - 1), id: UUID(), source: entry.url, baseAllowance: false)
                                    }
                                    let spendIDs = (note?.spendIDs ?? []) + [spendID]
                                    note?.spendIDs = spendIDs
                                    whole.newspaperLayout = note
                                    // Its regions failed, so the page was read whole: the tile check, not theirs.
                                    whole.newspaperReadWhole = true
                                    first = whole
                                } catch is ProcessFilesMonthlySpend.ReadingDeclined {
                                    return (entry.index, entry.url, entry.jobID, first, true)
                                } catch {
                                    if !Task.isCancelled {
                                        first = OCRResult(text: nil, classification: nil, errorMessage: error.localizedDescription,
                                                          errorCode: NewspaperBatch.failedRegionCode,
                                                          newspaperLayout: first.newspaperLayout)
                                    }
                                }
                            }
                            let read = await OCRCascade.resolve(
                                first, cascade: batchCascade, provider: model.provider, model: model,
                                refusalFallback: secondReaderFallback, imageURL: entry.url, previousText: nil,
                                previousImageURL: fallbackPreviousImage ? entry.previousURL : nil,
                                customPrompt: fallbackPrompt, imageScale: fallbackScale,
                                visionSettings: ocrRun.visionSettings)
                            let verdict = await Self.detectRotation(
                                imageURL: entry.url, provider: model.provider, apiKey: apiKey,
                                mode: rotationMode, gatewayConfig: gateway, localAgent: localAgent, ocrModel: model
                            )
                            // A Stop cancels the routes mid-read, so "every second reader failed" is not true: never
                            // persist that verdict; the kept journal brings the page back on resume. Since
                            // W40.fix-processor-cascade-edges a stopped escalation hands back the batch's own failure, so
                            // any page left without text under a Stop is held back, not only an exhausted one.
                            let merged = Self.mergeRotation(into: read, verdict: verdict)
                            let checked = await ReadQualityDisagreement.addingFlag(
                                to: merged, route: batchRoute, imageURL: entry.url)
                            let abandoned = Task.isCancelled && checked.text == nil
                            return (entry.index, entry.url, entry.jobID, checked, abandoned)
                        }
                      }
                    }
                }
                return true
            }

            for _ in 0..<min(maxConcurrent, entries.count) { _ = addNext() }

            for await (index, url, jobID, resolved, abandoned) in group {
                // No job at that index when the chunk was parsed — the same verdict the bounds guard inside
                // `handleOCRResult` gives today, reached one frame earlier. A second read cut short by Stop is
                // not persisted either (W41.app-ocr-default-fu1).
                defer {
                    if !Task.isCancelled {
                        completed += 1
                        stageProgress = .init(.writingPDFs, completed: completed, total: entries.count)
                    }
                }
                guard let jobID, !abandoned else {
                    allPersisted = false
                    if monthlyStopMessage != nil { continue }
                    group.cancelAll()
                    return
                }
                if monthlyStopMessage != nil, resolved.text == nil {
                    // A declined fallback left this batch result unread. Collect it from the paid journal later.
                    allPersisted = false
                    continue
                }
                if expandedPages.contains(index) {
                    guard persistNewspaperFallback(resolved, index: index, address: materializationAddress) else {
                        allPersisted = false; group.cancelAll(); return
                    }
                }
                guard await handleOCRResult(
                    resolved, index: index, jobID: jobID, url: url, model: model,
                    outputDirectory: outputDirectory, runConfig: runConfig) else {
                    allPersisted = false
                    group.cancelAll()
                    return
                }
                if monthlyStopMessage == nil { _ = addNext() }
            }
        }
        // NOTE: do NOT sweep remaining `.processing` jobs to `.failed` here. For multi-chunk Gemini
        // batches this runs while OTHER chunks are still processing, so it would falsely fail files
        // whose chunk hasn't finished yet. The sweep is done once in pollBatchUntilComplete after the
        // whole batch is complete.
        return allPersisted && monthlyStopMessage == nil
    }
    /// Keep only a verdict and the identity of the file that supplied it. A replaced
    /// page gets a new check at use. Fixed facing pages never need an orientation vote.
    struct PreparedRotation: Sendable {
        let file: PageVisionCache.FileIdentity
        let verdict: RotationVerdict
    }

    func prepareLocalRotations(_ files: [URL], mode: RotationMode, provider: LLMProvider,
                               model: LLMModel) async -> [URL: PreparedRotation]? {
        guard let gateway = currentGateway, gateway.managedOCR != nil, currentLocalAgent == nil,
              mode == .agreement || mode == .localVision, !files.isEmpty else { return [:] }
        let originalJobs = jobs.map(\.id)
        let metrics = StageMetrics.current
        metrics?.transition(to: "orientation")
        defer {
            RotationLCNet.releaseModel()
            malloc_zone_pressure_relief(nil, 0)
            metrics?.transition(to: "readingPages")
        }
        let fixed = facingPageURLs
        var prepared: [URL: PreparedRotation] = [:]
        for (index, url) in files.enumerated() {
            guard !Task.isCancelled, !drainingPages else { break }
            guard !fixed.contains(url), let file = PageVisionCache.FileIdentity(url) else { continue }
            statusMessage = "Checking page orientation (\(index + 1) of \(files.count))…"
            metrics?.call("orientation")
            let verdict = await Self.detectRotation(imageURL: url, provider: provider, apiKey: "",
                mode: mode, gatewayConfig: gateway, ocrModel: model)
            prepared[url] = PreparedRotation(file: file, verdict: verdict)
        }
        guard !Task.isCancelled, !drainingPages, jobs.map(\.id) == originalJobs else { return nil }
        return prepared
    }

    func performOCRPhase(
        fileURLs: [URL],
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        outputDirectory: URL,
        segmentationContext: SegmentationContext,
        runConfig: SessionProcessingConfig? = nil
    ) async {
        let pass = beginDrainablePass()
        stageProgress = .init(.readingPages, completed: 0, total: fileURLs.count)
        defer {
            stageProgress = nil
            endDrainablePass(pass)
        }
        guard !stopForUnavailableOpenRouterModel(provider: provider, model: model) else { return }
        if segmentationContext.previousTextCharCount == 0 {
            // No dependency on prior OCR text — can run in parallel
            await performOCRParallel(
                fileURLs: fileURLs,
                provider: provider,
                model: model,
                thinkingLevel: thinkingLevel,
                apiKey: apiKey,
                outputDirectory: outputDirectory,
                sendPreviousImage: segmentationContext.sendPreviousImage,
                customPrompt: segmentationContext.customPrompt,
                imageScale: segmentationContext.imageScale,
                runConfig: runConfig
            )
        } else {
            // Need prior page's OCR text — must be sequential
            await performOCRSequential(
                fileURLs: fileURLs,
                provider: provider,
                model: model,
                thinkingLevel: thinkingLevel,
                apiKey: apiKey,
                outputDirectory: outputDirectory,
                segmentationContext: segmentationContext,
                runConfig: runConfig
            )
        }
    }
    private func performOCRSequential(
        fileURLs: [URL],
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        outputDirectory: URL,
        segmentationContext: SegmentationContext,
        runConfig: SessionProcessingConfig?
    ) async {
        let total = fileURLs.count
        let gateway = currentGateway
        let localAgent = currentLocalAgent
        let ocrRun = Self.ocrCallValues(for: runConfig)
        let fixedOrientations = facingPageURLs
        guard let prepared = await prepareLocalRotations(fileURLs, mode: ocrRun.rotationMode,
                                                         provider: provider, model: model) else { return }
        let scanDetector = NewspaperDetector.scans(activeResolvedSettings?.values)
        let newspaperSpend = activeRunHistory?.newspaperSpend
        let postCorrection = newspaperSpend == nil ? nil : activePostCorrection
        let visionTextLLM = provider == .appleVision ? runConfig?.visionTextLLM : nil
        var previousText: String? = nil
        var previousImageURL: URL? = nil

        for index in 0..<total {
            guard !Task.isCancelled, !drainingPages,
                  !stopForUnavailableOpenRouterModel(provider: provider, model: model) else { return }
            let url = fileURLs[index]
            guard reserveMonthlyImage(url, runConfig: runConfig) else { return }
            jobs[index].status = .processing
            // W16.bat10 — bound with the index, before the round-trip that gives Stop/Clear/Start its window.
            let jobID = jobs[index].id

            let contextText: String?
            if let prev = previousText, segmentationContext.previousTextCharCount > 0 {
                let charCount = segmentationContext.previousTextCharCount
                contextText = String(prev.suffix(charCount))
            } else {
                contextText = nil
            }
            let contextImageURL = segmentationContext.sendPreviousImage ? previousImageURL : nil

            statusMessage = "OCR \(index + 1)/\(total)…" + Self.rateLimitSuffix
            var result = await Self.performOCRCall(
                imageURL: url,
                provider: provider,
                model: model,
                thinkingLevel: thinkingLevel,
                apiKey: apiKey,
                previousText: contextText,
                previousImageURL: contextImageURL,
                customPrompt: segmentationContext.customPrompt,
                imageScale: segmentationContext.imageScale,
                gatewayConfig: gateway, localAgent: localAgent,
                rotationMode: ocrRun.rotationMode, fixedOrientation: fixedOrientations.contains(url),
                preparedRotation: prepared[url],
                standardImageMB: ocrRun.standardImageMB,
                visionSettings: ocrRun.visionSettings, cascade: ocrRun.cascade, readers: ocrRun.readers, imported: ocrRun.imported, newspaperSpend: newspaperSpend,
                scanDetector: scanDetector, postCorrection: postCorrection
            )

            guard !Task.isCancelled else { return }
            // If timed out, retry once without context
            if Self.isTimeoutError(result), reserveMonthlyImage(url, runConfig: runConfig, retry: true) {
                statusMessage = "OCR \(index + 1)/\(total)… retrying after timeout"
                result = await Self.performOCRCall(
                    imageURL: url,
                    provider: provider,
                    model: model,
                    thinkingLevel: thinkingLevel,
                    apiKey: apiKey,
                    previousText: nil,
                    previousImageURL: nil,
                    customPrompt: segmentationContext.customPrompt,
                    imageScale: segmentationContext.imageScale,
                    gatewayConfig: gateway, localAgent: localAgent,
                    rotationMode: ocrRun.rotationMode, fixedOrientation: fixedOrientations.contains(url),
                    preparedRotation: prepared[url],
                    standardImageMB: ocrRun.standardImageMB,
                    visionSettings: ocrRun.visionSettings, cascade: ocrRun.cascade, readers: ocrRun.readers, imported: ocrRun.imported, newspaperSpend: newspaperSpend,
                    scanDetector: scanDetector, postCorrection: postCorrection
                )
            }

            result = await rereadVisionPhoto(result, imageURL: url, index: index, jobID: jobID)
            guard !Task.isCancelled else { return }
            result = await Self.applyingVisionTextClassification(
                to: result, previousText: contextText,
                customPrompt: segmentationContext.customPrompt, configuration: visionTextLLM)

            guard !Task.isCancelled else { return }
            // A page that Stop cut short (a call cancelled, or one waiting for the Claude plan's window) is not recorded, so
            // Resume reads it in its main pass instead of taking it as already tried (W41.app-claude-plan-reading).
            if monthlyStopMessage != nil && result.text == nil { return }
            if result.errorCode == OpenRouterRoute.unavailableModelCode,
               stopForUnavailableOpenRouterModel(provider: provider, model: model, knownUnavailable: true) { return }
            guard await handleOCRResult(
                result, index: index, jobID: jobID, url: url, model: model,
                outputDirectory: outputDirectory, runConfig: runConfig), !Task.isCancelled else { return }
            previousText = result.text
            previousImageURL = url

            stageProgress = .init(.readingPages, completed: index + 1, total: total)
            progress = Double(index + 1) / Double(total) * 0.7
            statusMessage = "OCR \(index + 1)/\(total) complete"
        }
    }
    func performOCRParallel(
        fileURLs: [URL],
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        outputDirectory: URL,
        sendPreviousImage: Bool,
        customPrompt: String? = nil,
        imageScale: Double = 1.0,
        runConfig: SessionProcessingConfig?
    ) async {
        let total = fileURLs.count
        let gateway = currentGateway
        let localAgent = currentLocalAgent
        let ocrRun = Self.ocrCallValues(for: runConfig)
        let fixedOrientations = facingPageURLs
        guard let prepared = await prepareLocalRotations(fileURLs, mode: ocrRun.rotationMode,
                                                         provider: provider, model: model) else { return }
        let scanDetector = NewspaperDetector.scans(activeResolvedSettings?.values)
        let newspaperSpend = activeRunHistory?.newspaperSpend
        let postCorrection = newspaperSpend == nil ? nil : activePostCorrection
        let visionTextLLM = provider == .appleVision ? runConfig?.visionTextLLM : nil
        let concurrency = model.provider == .appleVision
            ? VisionClient.recommendedConcurrency
            : Self.schedulingWorkerCount(for: runConfig, gateway: gateway, localAgent: localAgent)
        var completed = 0

        // Mark all as processing
        for i in 0..<total { jobs[i].status = .processing }
        // W16.bat10 — the run's job identities, snapshotted HERE and never re-read from the live array. The
        // refill site below runs after a `handleOCRResult` that may have suspended on its detached PDF write,
        // so a `jobs[idx].id` there would be the very unguarded subscript W16.bat9 was filed for.
        let jobIDs: [OCRJob.ID] = (0..<total).map { jobs[$0].id }
        // W49.proc-kind-split-mac-fu: on Apple Vision, handwritten pages routed to a model on this Mac run on their
        // own one-worker lane so typed pages never wait behind slow local-model reads.
        let splitLocalLane = Self.splitsLocalLane(provider: provider, gateway: gateway, localAgent: localAgent)
            && !ocrRun.readers.isEmpty
        var primaryQueue: [Int] = []
        var localQueue: [Int] = []
        primaryQueue.reserveCapacity(total)
        for i in 0..<total {
            if splitLocalLane && ocrRun.readers.routesToLocal(fileURLs[i], runProvider: .appleVision,
                                                              runModelID: gateway?.modelID ?? model.id) {
                localQueue.append(i)
            } else {
                primaryQueue.append(i)
            }
        }
        // W50.beta2-proc-r5-local-pipeline-parity: on a downloaded model each reader loads once. The run's own pages
        // go first, then each other download's pages together, instead of swapping models page by page.
        if localAgent == nil, let own = gateway?.managedOCR?.rawValue, !ocrRun.readers.isEmpty {
            primaryQueue = Self.groupedByLocalReader(primaryQueue, urls: fileURLs, plan: ocrRun.readers, runModelID: own)
        }
        statusMessage = localQueue.isEmpty
            ? "OCR 0/\(total)… (parallel, \(concurrency) workers)"
            : "OCR 0/\(total)… (parallel, \(concurrency) Vision + 1 local)"

        await withTaskGroup(of: (Int, OCRJob.ID, OCRResult, Bool).self) { group in
            var nextPrimary = 0
            var nextLocal = 0

            @MainActor func enqueue(_ index: Int, isLocalLane: Bool) -> Bool {
                let url = fileURLs[index]
                guard reserveMonthlyImage(url, runConfig: runConfig) else { return false }
                let jobID = jobIDs[index]
                let prevImageURL = (sendPreviousImage && index > 0) ? fileURLs[index - 1] : nil
                group.addTask {
                    let ocrResult = await Self.performOCRCall(
                        imageURL: url, provider: provider, model: model,
                        thinkingLevel: thinkingLevel, apiKey: apiKey,
                        previousText: nil, previousImageURL: prevImageURL,
                        customPrompt: customPrompt, imageScale: imageScale,
                        gatewayConfig: gateway, localAgent: localAgent,
                        rotationMode: ocrRun.rotationMode, fixedOrientation: fixedOrientations.contains(url),
                        preparedRotation: prepared[url],
                        standardImageMB: ocrRun.standardImageMB,
                        visionSettings: ocrRun.visionSettings, cascade: ocrRun.cascade, readers: ocrRun.readers, imported: ocrRun.imported, newspaperSpend: newspaperSpend,
                        scanDetector: scanDetector, postCorrection: postCorrection
                    )
                    let result = await Self.applyingVisionTextClassification(
                        to: ocrResult, previousText: nil, customPrompt: customPrompt,
                        configuration: visionTextLLM)
                    return (index, jobID, result, isLocalLane)
                }
                return true
            }

            // Seed initial batch: up to `concurrency` on the primary lane plus at most 1 on the local lane.
            while nextPrimary < min(concurrency, primaryQueue.count) {
                let index = primaryQueue[nextPrimary]
                guard enqueue(index, isLocalLane: false) else { break }
                nextPrimary += 1
            }
            if nextLocal < localQueue.count {
                if enqueue(localQueue[nextLocal], isLocalLane: true) { nextLocal += 1 }
            }

            // Collect results and feed new tasks on the finished task's own lane.
            for await (index, jobID, result, isLocalLane) in group {
                guard !Task.isCancelled else { group.cancelAll(); return }
                if result.errorCode == OpenRouterRoute.unavailableModelCode,
                   stopForUnavailableOpenRouterModel(provider: provider, model: model, knownUnavailable: true) { continue }
                if monthlyStopMessage != nil, result.text == nil { continue }
                let url = fileURLs[index]
                let reading = await rereadVisionPhoto(result, imageURL: url, index: index, jobID: jobID)
                guard !Task.isCancelled else { group.cancelAll(); return }
                guard await handleOCRResult(
                    reading, index: index, jobID: jobID, url: url, model: model,
                    outputDirectory: outputDirectory, runConfig: runConfig), !Task.isCancelled else {
                    group.cancelAll()
                    return
                }

                completed += 1
                stageProgress = .init(.readingPages, completed: completed, total: total)
                progress = Double(completed) / Double(total) * 0.7
                statusMessage = "OCR \(completed)/\(total) complete (parallel)" + Self.rateLimitSuffix

                // Add next task if available; a quit or Stop waiting for the pages in flight starts no new one.
                if nextPrimary < primaryQueue.count || nextLocal < localQueue.count {
                    stopForUnavailableOpenRouterModel(provider: provider, model: model)
                }
                if drainingPages {
                    statusMessage = pageDrainMessage
                } else if isLocalLane {
                    if nextLocal < localQueue.count {
                        let idx = localQueue[nextLocal]
                        nextLocal += 1
                        _ = enqueue(idx, isLocalLane: true)
                    }
                } else if nextPrimary < primaryQueue.count {
                    let idx = primaryQueue[nextPrimary]
                    nextPrimary += 1
                    _ = enqueue(idx, isLocalLane: false)
                }
            }
        }
    }
    /// Record one OCR result against the job it was dispatched for.
    ///
    /// **`jobID` is what makes `index` an address (W16.bat10).** An index alone is not one: every caller
    /// binds its index *before* a network round-trip, and by the time the result lands the operator may have
    /// pressed Stop, then **Clear** (`jobs = []`), re-dropped files and pressed **Start**. The new run's jobs
    /// take the same indices, so the entry bounds guard passes and the stale result lands on a LIVE job —
    /// overwriting its status and text with another file's, and naming the output PDF after the row it
    /// landed on rather than the file that was OCRed. `W16.bat9` closed that for the completion sweep and for
    /// the writes *after* the detached PDF write; this closes it for every caller and for the writes before.
    ///
    /// It is the job's own `id`, not the run's, and not `url`: `OCRJob.id` is a fresh `UUID` per instance, so
    /// a re-dropped list cannot collide with the one it replaced even when it holds the very same files — and
    /// no assignment site has to remember to bump a counter, because the identity travels in the data. `url`
    /// is deliberately NOT the token: `retryOne` legitimately passes a rotated temp image, so a
    /// `jobs[index].sourceURL == url` guard would refuse an honest write.
    ///
    /// It is REQUIRED rather than optional for the reason `rotationMode` is (W16.cfg6): the compiler, not a
    /// code review, is what stops a future call site from silently falling back to bounds-only.
    func handleOCRResult(
        _ result: OCRResult, index: Int, jobID: OCRJob.ID, url: URL, model: LLMModel,
        outputDirectory: URL, runConfig: SessionProcessingConfig? = nil
    ) async -> Bool {
        // Refusing here writes NOTHING and reports "not persisted" — which is the honest answer and the
        // keep-on-doubt one: no PDF has been generated yet at this point, so there is no output on disk for
        // a resume to be told about (that is the distinction from the post-await bail-out `W16.bat9`
        // rejected, where the file *had* been written and skipping the record bought a second paid call).
        // Every reader of `false` treats it as an interruption and therefore KEEPS the paid journal.
        guard index >= 0 && index < jobs.count, jobs[index].id == jobID else { return false }
        let sourceURL = jobs[index].sourceURL
        var result = result
        if let spread = catalogueRun?.facingPages[sourceURL] {
            let classification: DocumentClassification = spread.id == spread.spread.pageIDs[1] ? .documentContinuation
                : result.classification == .documentContinuation ? .documentContinuation : .documentStart
            result = result.with(classification: classification, rotationDegrees: 0)
            result.rotationUnsure = nil
        }
        jobs[index].result = result
        jobs[index].classification = result.classification
        jobs[index].status = result.text != nil ? .succeeded : .failed
        if result.text == nil {
            recordFileFailure(for: sourceURL, result: result)
        } else {
            clearFileFailure(for: sourceURL)
        }
        // Use original source name for output PDF naming
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let outputURL = uniqueOutputURL(baseName: baseName, ext: "pdf", in: outputDirectory, for: sourceURL)
        // Resume regenerates a missing PDF from a saved non-batch reading. Save it before Stop can close
        // the journal during the cancellable write, so stopping the compressor cannot cost a second read.
        let readingSavedBeforeWrite = activePendingRun != nil
        if readingSavedBeforeWrite, !saveResultToPendingRun(index: index, result: result, outputURL: outputURL) {
            return false
        }
        let request = outputWriteRequest(imageURL: url, source: sourceURL, outputURL: outputURL, result: result,
                                         model: model, runConfig: runConfig)
        // W49.proc-unified-pipeline-2 — the reading is in the journal, so the PDF waits for the reviews: the rotation,
        // the class and the tags they write are settled first, and `materializeDeferredOutputs` writes it once. A
        // resume rebuilds an unwritten output from the same reading, so holding it back costs no second read.
        // Only an image that lasts until then: the source, or this run's own page of a PDF input (a retry's own
        // converted page is deleted when the retry returns, so its output is written now).
        // A reading that lands while its output is being written is held too, and written after.
        if readingSavedBeforeWrite, defersOutputWrites || deferredOutputs[outputURL] != nil, catalogueRun != nil,
           url == sourceURL || pdfToImageMap[sourceURL] == url {
            outputURLMap[sourceURL] = outputURL
            deferredOutputs[outputURL] = DeferredOutput(request: request, tags: deferredOutputs[outputURL]?.tags)
            return true
        }
        // Move heavy PDF generation + tag I/O off the main actor (M3 perf fix). The MainActor
        // suspends at the await but is free to service UI events while the work runs on .utility.
        // An immediate write keeps the lease even if Stop releases the image-reading pass's reference.
        let lease = catalogueRunLease
        defer { withExtendedLifetime(lease) {} }
        let written = await PDFGenerator.runWorker(priority: .utility) { Self.writeOutput(request) }
        // W16.bat9 — the same window as the sweep's loop, one frame down. The detached write above is the
        // longest suspension in this function (seconds, for a real page), and `jobs` can be emptied or
        // replaced across it: Stop re-enables **Clear**, whose action is `jobs = []`. The entry guard was
        // passed before all of that. Both halves below are load-bearing — an out-of-range subscript TRAPS
        // the app, and an in-range slot now holding a DIFFERENT file (cleared, then re-dropped) would take
        // this file's result and status, silently, over that file's own.
        //
        // What is guarded is exactly the `jobs[index]` writes, and NOTHING else: `jobs` is the on-screen
        // list, while the output PDF is already on disk and the journal below is what a resume reads. Bailing
        // out with `false` here instead — the first shape of this fix — would have skipped
        // `saveResultToPendingRun`, and on the non-batch path that record is the only thing stopping a resume
        // from OCRing this file a SECOND time, at cost. A vanished row must not buy a second paid call.
        // W16.bat10 — the same identity the entry guard used, re-asked. Was `sourceURL`-based (W16.bat9);
        // the job id is strictly stronger, because a list cleared and re-dropped with the SAME file at the
        // same index compares equal by source and unequal by id.
        let slotIsStillOurs = index < jobs.count && jobs[index].id == jobID
        if Task.isCancelled && !written.success { return readingSavedBeforeWrite }
        recordOutputWrite(written, request: request, jobIndex: slotIsStillOurs ? index : nil)
        // The paid-batch journal advances only after materialization. Non-batch recovery already has
        // the reading and its assigned path, including when this write failed.
        return readingSavedBeforeWrite || saveResultToPendingRun(index: index, result: result, outputURL: outputURL)
    }

    /// The write `handleOCRResult` makes, as values: the provenance is the run snapshot's when there is one, so a
    /// retry's header names the backend that made its reading, not Settings changed since the run began (or the
    /// retry was requested). In particular, a direct retry must not inherit a stale gateway label merely because
    /// the snapshot's gateway is nil.
    func outputWriteRequest(imageURL: URL, source: URL, outputURL: URL, result: OCRResult, model: LLMModel,
                            runConfig: SessionProcessingConfig?) -> OutputWriteRequest {
        let pdfSettings = Self.pdfGenerationSettings(for: runConfig)
        return OutputWriteRequest(
            imageURL: imageURL, source: source, outputURL: outputURL, result: result, model: model,
            gatewayName: runConfig.map { $0.gateway?.displayName } ?? currentGateway?.displayName,
            localAgentDisplayName: runConfig.map { $0.localAgent?.provenanceDisplayName }
                ?? currentLocalAgent?.provenanceDisplayName,
            localAgentModelName: runConfig.map { $0.localAgent?.provenanceModelName }
                ?? currentLocalAgent?.provenanceModelName,
            pdfImageMB: pdfSettings.imageMB, textColumns: pdfSettings.textColumns, textLayer: textLayerOptions,
            copySourceTags: passSourceTags, catalogueIdentity: catalogueWriteIdentity(for: outputURL),
            linkPrintedNotes: linksPrintedNotes, linkPrintedNavigation: linksPrintedNavigation,
            exportTablesAsCSV: exportsTablesAsCSV,
            ownsTableCSV: writtenTableCSVs.contains(TableCSVExporter.csvURL(for: outputURL)),
            physicalSource: catalogueRun?.facingPages[source]?.spread.original)
    }

    /// Use the run's frozen setting, including the snapshot restored before a resume.
    var linksPrintedNavigation: Bool {
        SettingsKey.linksPrintedNavigation(activeResolvedSettings?.values)
    }

    var linksPrintedNotes: Bool {
        SettingsKey.linksPrintedNotes(activeResolvedSettings?.values)
    }

    /// The run's Export tables as CSV setting, as it resolved when the run started (a resume reads the saved one).
    var exportsTablesAsCSV: Bool {
        activeResolvedSettings?.values[SettingsKey.exportTablesAsCSV.rawValue]?.value.bool ?? false
    }

    /// Write one output PDF (and, copying source tags, its tags). Off the main actor.
    /// W23.m5 / W23.h5-fu — it also reports whether the tag write landed and whether the PDF's image page holds
    /// the real scan, so the main actor can record both instead of the old "didn't throw ⇒ everything worked".
    /// `tagWriteOK` is OPTIONAL on purpose: nil means no tag write was ATTEMPTED here (every mode but copy-source
    /// tags later, in the tagging phase). Recording those as successes would let a post-run `retryOne` — which
    /// regenerates the PDF and does not re-tag it — silently clear a real warning.
    nonisolated static func writeOutput(_ r: OutputWriteRequest,
                                       onStage: (PDFGenerator.WriteStage) -> Void = { _ in }) -> OutputWriteOutcome {
        let originalFileName = r.source.lastPathComponent
        let physicalSource = r.physicalSource ?? r.source
        do {
            let output = try PDFGenerator().generateOutput(imageURL: r.imageURL, result: r.result, model: r.model,
                                                          outputURL: r.outputURL,
                                                          originalFileName: originalFileName,
                                                          gatewayDisplayName: r.gatewayName,
                                                          localAgentDisplayName: r.localAgentDisplayName,
                                                          localAgentModelName: r.localAgentModelName,
                                                          pdfImageMB: r.pdfImageMB, textColumns: r.textColumns,
                                                          textLayer: r.textLayer,
                                                          sourceFormat: OutputForm.format(ofExtension: physicalSource.pathExtension),
                                                          // W42.stroke-weight-processor — judged on the source:
                                                          // `imageURL` may be a converted copy without its camera tags.
                                                          photographed: CompressedPage.isCameraPhoto(physicalSource),
                                                          catalogueIdentity: r.catalogueIdentity,
                                                          linkPrintedNotes: r.linkPrintedNotes,
                                                          linkPrintedNavigation: r.linkPrintedNavigation,
                                                          deferNoteLinks: r.deferNoteLinks, onStage: onStage)
            var outcome = OutputWriteOutcome(success: true, imagePage: output.imagePage, layer: output.layer,
                                             formFallback: output.formFallback, compression: output.compression,
                                             compressedNote: output.compressedNote,
                                             noteLinks: output.noteLinks, noteScan: output.noteScan)
            if r.copySourceTags {
                do {
                    let sourceTags = try MacOSTagger.readTags(from: r.source)
                    outcome.sourceTagReadOK = true
                    if !sourceTags.isEmpty {
                        // Copy-source pass-through (verbatim, label untouched) — see the note at the
                        // sibling pre-OCRed site. `copySourceTags` implies `.copySource`.
                        outcome.tagWriteOK = OCRProcessor.writeOutputTags(sourceTags, to: r.outputURL, stampUnread: false)
                        outcome.tags = sourceTags
                    }
                } catch {
                    outcome.sourceTagReadOK = false
                }
            }
            if r.exportTablesAsCSV {
                outcome.tableCSV = writeTableCSV(text: r.result.text, beside: r.outputURL,
                                                 owned: r.catalogueIdentity != nil || r.ownsTableCSV)
            }
            return outcome
        } catch {
            if error is CancellationError { return OutputWriteOutcome() }
            os_log(.error, "PDF write failed for %{public}@: %{public}@",
                   originalFileName, error.localizedDescription)
            return OutputWriteOutcome()
        }
    }

    /// W49.proc-table-csv-verify (S-084, S-085): writes the table in `text`, if it has one, as a CSV beside `pdf`
    /// (`TableCSVExporter.csvURL`). The CSV's name is `owned` when it is this run's: beside a catalogue run's working
    /// PDF (filing carries it to the output folder with its PDF), or a CSV this processor wrote (`writtenTableCSVs`).
    /// An owned CSV from an earlier write is replaced, or removed when the new reading has no table; any other file of
    /// that name is never replaced or removed.
    nonisolated static func writeTableCSV(text: String?, beside pdf: URL, owned: Bool) -> TableCSVWrite {
        guard let text, let table = TableCSVExporter.extract(text: text) else {
            removeStaleTableCSV(beside: pdf, owned: owned)
            return .noTable
        }
        return writeCSV(table.csv, beside: pdf, owned: owned)
    }

    /// Writes `csv` beside `pdf` under the rules of `writeTableCSV`.
    nonisolated static func writeCSV(_ csv: String, beside pdf: URL, owned: Bool) -> TableCSVWrite {
        let fm = FileManager.default
        let csvURL = TableCSVExporter.csvURL(for: pdf)
        var isDirectory: ObjCBool = false
        let exists = fm.fileExists(atPath: csvURL.path, isDirectory: &isDirectory)
        let isLink = (try? fm.destinationOfSymbolicLink(atPath: csvURL.path)) != nil
        if (exists || isLink) && (!owned || isDirectory.boolValue || isLink) {
            return .failed("a file named \(csvURL.lastPathComponent) is already there")
        }
        do {
            try Data(csv.utf8).write(to: csvURL, options: .atomic)
            return .written
        } catch {
            // The earlier CSV, if this run's, no longer matches the PDF.
            removeStaleTableCSV(beside: pdf, owned: owned)
            return .failed(error.localizedDescription)
        }
    }

    /// An owned CSV that no longer matches its PDF is removed, so it is never filed or read with it.
    nonisolated static func removeStaleTableCSV(beside pdf: URL, owned: Bool) {
        guard owned else { return }
        let csvURL = TableCSVExporter.csvURL(for: pdf)
        guard let type = (try? FileManager.default.attributesOfItem(atPath: csvURL.path))?[.type] as? FileAttributeType,
              type == .typeRegular else { return }
        try? FileManager.default.removeItem(at: csvURL)
    }

    /// Record one output write on the main actor. `jobIndex` is the row the write is for, or nil when that row is
    /// no longer the one it was dispatched for (its status and text are then left alone).
    func recordOutputWrite(_ written: OutputWriteOutcome, request r: OutputWriteRequest, jobIndex: Int?) {
        let sourceURL = r.source
        if written.success {
            // Map by original source URL so tagging/collection segmentation can find it.
            // Only set when the PDF was actually written — a failed write must not leave a
            // phantom entry pointing downstream consumers at a nonexistent file (M1 fix).
            outputURLMap[sourceURL] = r.outputURL
            if activeRunConfig?.mergeDocuments ?? mergeDocuments {
                outputNoteScans[r.outputURL] = written.noteScan
            }
            // Written: tags go straight onto it from here on, starting with the last one a review held for it.
            let held = deferredOutputs.removeValue(forKey: r.outputURL)?.tags
            if let tags = written.tags, let jobIndex {
                jobs[jobIndex].appliedTags = tags
            }
            if let sourceTagReadOK = written.sourceTagReadOK {
                recordSourceTagRead(succeeded: sourceTagReadOK, forSource: sourceURL)
            }
            if let tagWriteOK = written.tagWriteOK {
                recordTagWrite(succeeded: tagWriteOK, forSource: sourceURL)
            }
            if let imagePage = written.imagePage { recordImagePage(imagePage, forSource: sourceURL) }
            recordNoteLinks(written.noteLinks, forSource: sourceURL)
            if let csv = written.tableCSV { recordTableCSV(csv, beside: r.outputURL, forSource: sourceURL) }
            if let layer = written.layer {
                recordTextLayer(layer, formFallback: written.formFallback, compression: written.compression,
                                compressedNote: written.compressedNote, forSource: sourceURL)
            }
            if let held {
                tagOutput(held.tags, at: r.outputURL, source: sourceURL, stampUnread: held.stampUnread)
            }
        } else {
            // A held-back output's reserved path was mapped before its write; a failed write maps nothing.
            if outputURLMap[sourceURL] == r.outputURL, !FileManager.default.fileExists(atPath: r.outputURL.path) {
                outputURLMap[sourceURL] = nil
            }
            // The OCR itself SUCCEEDED here — only `PDFGenerator.generate` threw (it throws solely on
            // `PDFDocument.write(to:)` returning false; a bad image yields a placeholder page instead).
            // Previously the reason went only to `os_log`, leaving `result.errorMessage` nil, which the UI
            // renders as "No OCR text" — blaming the model for a failed output WRITE. Keep the OCR text and
            // `rotationDegrees` (all `OCRResult` fields are `let`, so this must be rebuilt, not mutated —
            // dropping rotationDegrees here would silently lose the detected rotation) and add the reason.
            if let jobIndex {
                let result = r.result
                var failure = OCRResult(
                    text: result.text,
                    classification: result.classification,
                    rotationDegrees: result.rotationDegrees,
                    errorMessage: "OCR succeeded but the output PDF could not be written. Check that the "
                                + "output folder exists and is writable, and that there is free disk space.",
                    errorCode: "pdf_write_failed", secondReader: result.secondReader, pageReader: result.pageReader, imported: result.imported,
                    newspaperLayout: result.newspaperLayout)
                failure.newspaperReadWhole = result.newspaperReadWhole
                jobs[jobIndex].result = failure
                jobs[jobIndex].status = .failed
                recordFileFailure(for: sourceURL, result: failure)
            }
        }
    }
    private func markBatchJobsWithoutResults(reason: String) {
        for index in jobs.indices where jobs[index].status == .processing {
            let result = OCRResult(text: nil, classification: nil, errorMessage: reason, errorCode: nil)
            jobs[index].result = result
            jobs[index].status = .failed
            recordFileFailure(for: jobs[index].sourceURL, result: result)
        }
    }

    nonisolated static func isTimeoutError(_ result: OCRResult) -> Bool {
        // A refused page whose second readers failed: re-running would buy the refusal and every reader again.
        if result.errorCode == OCRRefusalFallback.exhaustedCode || result.errorCode == OCRCascade.exhaustedCode {
            return false
        }
        if result.errorMessage?.lowercased().contains("timed out") == true
            || result.errorCode?.lowercased().contains("timeout") == true { return true }
        // Providers also surface timeouts as HTTP 408 (Request Timeout) / 504 (Gateway Timeout)
        // without those words. Excludes 503 (overload) — NetworkSession already retries/backs those off,
        // and this drives a bare one-shot retry (max one extra attempt per file), so no double-counting.
        if let code = result.errorCode, code == "408" || code == "504" { return true }
        return false
    }
    /// Single-image OCR + concurrent rotation detection, merged into one result. Live Capture, Process
    /// Files, resumes, retries, and Tools diagnostics pass immutable run values explicitly — and since
    /// W16.cfg6 `rotationMode` and `standardImageMB` are **required**, so the compiler, not a code
    /// review, is what guarantees no call site silently falls back to a process-global. `checksReading` off skips the
    /// read-poorly check's Vision passes for a route that never shows the flag (`ReadQualityDisagreement.enabled`).
    nonisolated static func performOCRCall(
        imageURL: URL,
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        previousText: String?,
        previousImageURL: URL?,
        customPrompt: String? = nil,
        imageScale: Double = 1.0,
        gatewayConfig: GatewayConfig? = nil,
        localAgent: LocalAgentConfig? = nil,
        rotationMode: RotationMode,
        fixedOrientation: Bool = false,
        preparedRotation: PreparedRotation? = nil,
        standardImageMB: Double,
        visionSettings: VisionOCRSettings = .default,
        cascade: OCRCascade,
        refusalFallback: Bool = true,
        refusalRoutes: [OCRRefusalFallback.Route]? = nil,
        readers: PageReaderPlan = .empty,
        imported: InstitutionalComputeImport? = nil,
        newspaperSpend: NewspaperReadingSpend? = nil,
        scanDetector: NewspaperDetector = .ppDocLayoutV3,
        postCorrection: OCRPostCorrection? = nil,
        checksReading: Bool = true
    ) async -> OCRResult {
        await ReadQualityDisagreement.$enabled.withValue(checksReading) {
            await PaidRequests.$imageScale.withValue(imageScale) {
                await NewspaperPageReader.$spend.withValue(newspaperSpend) {
                    await NewspaperPageReader.$scanDetector.withValue(scanDetector) {
                        var reading = await performOCRCallUntracked(
                            imageURL: imageURL, provider: provider, model: model, thinkingLevel: thinkingLevel, apiKey: apiKey,
                            previousText: previousText, previousImageURL: previousImageURL, customPrompt: customPrompt,
                            imageScale: imageScale, gatewayConfig: gatewayConfig, localAgent: localAgent,
                            rotationMode: fixedOrientation ? .off : rotationMode, preparedRotation: preparedRotation,
                            standardImageMB: standardImageMB, visionSettings: visionSettings,
                            cascade: cascade, refusalFallback: refusalFallback, refusalRoutes: refusalRoutes,
                            readers: readers, imported: imported)
                        if fixedOrientation {
                            reading = reading.with(classification: reading.classification, rotationDegrees: 0)
                            reading.rotationUnsure = nil
                        }
                        // The run decides whether the user's own prompt permits correction before it adds the
                        // language hint. A nonempty reader prompt here may contain only that hint.
                        guard let postCorrection, gatewayConfig == nil, localAgent == nil else { return reading }
                        let scale = targetDimensionScale(forFileAt: imageURL, sizeFraction: imageScale,
                                                         standardImageMB: standardImageMB)
                        return await postCorrection.apply(to: reading, imageURL: imageURL, scale: scale, spend: newspaperSpend)
                    }
                }
            }
        }
    }

    nonisolated private static func performOCRCallUntracked(
        imageURL: URL,
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        previousText: String?,
        previousImageURL: URL?,
        customPrompt: String? = nil,
        imageScale: Double = 1.0,
        gatewayConfig: GatewayConfig? = nil,
        localAgent: LocalAgentConfig? = nil,
        rotationMode: RotationMode,
        preparedRotation: PreparedRotation?,
        standardImageMB: Double,
        visionSettings: VisionOCRSettings = .default,
        cascade: OCRCascade,
        refusalFallback: Bool = true,
        refusalRoutes: [OCRRefusalFallback.Route]? = nil,
        readers: PageReaderPlan = .empty,
        imported: InstitutionalComputeImport? = nil
    ) async -> OCRResult {
        let runModelID = model.id
        // W49.proc-resume-standard-runs: a page moved or deleted since the run began (a resume reads the run's own list)
        // fails here, before any route is asked, so no reader or rotation call is made for a file that is not there.
        guard FileManager.default.fileExists(atPath: imageURL.path) else {
            return OCRResult(text: nil, classification: nil,
                             errorMessage: "The file is no longer where the run found it, so it was not read.",
                             errorCode: "source_missing")
        }
        // A matched cluster page uses only local Vision for rotation, alongside optional text-only classification.
        // Direct providers only, as for the page readers (run start clears the import on other routes).
        if let imported, localAgent == nil, gatewayConfig == nil, provider != .appleVision,
           let reading = imported.result(for: imageURL) {
            async let correction = rotationMode == .off ? nil : RotationDetector.detectCorrection(imageURL: imageURL)
            let configuration = imported.classifyPages
                ? LLMTextConfiguration(provider: provider, model: model, thinkingLevel: thinkingLevel, apiKey: apiKey)
                : nil
            let classified = await applyingVisionTextClassification(
                to: reading, previousText: previousText, customPrompt: customPrompt,
                configuration: configuration)
            let rotated = mergeRotation(into: classified, verdict: RotationVerdict(correction: await correction))
            return await ReadQualityDisagreement.addingFlag(to: rotated, route: nil, imageURL: imageURL)
        }
        // Start rotation detection concurrently with the network OCR call. Both are async, so
        // the extra rotation work overlaps the OCR round-trip and adds little wall-clock time.
        // The detected correction overrides the OCR prompt's own rotation guess.
        async let rotationCorrection = detectRotation(
            imageURL: imageURL, provider: provider, apiKey: apiKey,
            mode: rotationMode,
            gatewayConfig: gatewayConfig, localAgent: localAgent, ocrModel: model, prepared: preparedRotation
        )

        // The incoming `imageScale` is the size-target slider fraction; convert to a per-file
        // dimension scale (larger files reduced more; average/small files left full-res).
        let scale = targetDimensionScale(
            forFileAt: imageURL,
            sizeFraction: imageScale,
            standardImageMB: standardImageMB)

        // W41.app-page-kind: the reader the page's kind chose, on the direct-provider path, on a run through a model
        // downloaded to this Mac, whose handwritten pages go to the strongest other download, and (W50.beta2-proc-r5-
        // page-kind-subscription-gateway) on the other two single routes: a user-configured gateway, whose handwritten
        // pages may go to a download on this Mac, and the AI subscription's Local Agent, whose handwritten pages go to
        // the CLI's handwriting model on the same subscription. Rotation stays on the run's provider above.
        let agentRouted = localAgent.flatMap { agent in
            readers.entry(for: imageURL).map {
                PageKindRouting.reader($0, provider: provider, model: model, apiKey: apiKey, thinkingLevel: thinkingLevel,
                                       imageScale: imageScale, sendPreviousImage: previousImageURL != nil,
                                       contextCharCount: previousText?.count ?? 0, localAgent: agent) }
        }
        let readAgent = agentRouted?.localAgent ?? localAgent
        let localRunModel: LLMModel? = gatewayConfig.flatMap { gateway in
            localAgent == nil ? Self.gatewayRunModel(gateway) : nil
        }
        let routed = localAgent == nil && (gatewayConfig == nil || localRunModel != nil)
            ? readers.entry(for: imageURL).map {
                PageKindRouting.reader($0, provider: localRunModel == nil ? provider : .appleVision,
                                       model: localRunModel ?? model, apiKey: apiKey, thinkingLevel: thinkingLevel,
                                       imageScale: imageScale, sendPreviousImage: previousImageURL != nil,
                                       contextCharCount: previousText?.count ?? 0) }
            : nil
        let runProvider = provider, runModel = model, runKey = apiKey, runThinking = thinkingLevel
        let routedToVision = gatewayConfig?.managedOCR != nil && routed?.record.reason == .kind
            && routed?.model.id == LLMModel.appleVisionModels[0].id
        let pageGateway = routedToVision ? nil : gatewayConfig
        // A run through a gateway keeps its own identity when the page uses its reader.
        let adoptsRoute = localRunModel == nil || routedToVision
        let provider = adoptsRoute ? (routed?.provider ?? provider) : provider
        let model = adoptsRoute ? (routed?.model ?? model) : model
        let apiKey = adoptsRoute ? (routed?.apiKey ?? apiKey) : apiKey
        let thinkingLevel = adoptsRoute ? (routed.map { $0.thinkingLevel } ?? thinkingLevel) : thinkingLevel
        // W49.proc-kind-split-mac: a free run's handwritten page reads through the downloaded model's gateway.
        let localGatewayRoute = routed?.gateway
        var routedRecord = routed?.record ?? agentRouted?.record
        if !adoptsRoute, localGatewayRoute == nil, let record = routedRecord, let gatewayConfig {
            // Kept on the run's own gateway: named as that gateway, not as the placeholder route.
            routedRecord = PageReaderRecord(kind: record.kind, confidence: record.confidence, reason: record.reason,
                                            provider: gatewayConfig.displayName, model: gatewayConfig.modelID,
                                            readingKind: record.readingKind)
        }

        // W50.beta2-proc-r5-local-pipeline-parity: a reader on this Mac gets the page upright. The correction is known
        // before the read (the run's pre-pass, else detected now), so a sideways or upside-down page is not handed over
        // as photographed. The record of the correction for the PDF is unchanged and still comes from the original.
        let readsOnThisMac = localGatewayRoute != nil || gatewayConfig?.isLocalModel == true
        var earlyVerdict: RotationVerdict?
        var readURL = imageURL
        if readsOnThisMac, rotationMode != .off {
            let verdict = await rotationCorrection
            earlyVerdict = verdict
            if let turn = verdict.correction, turn % 360 != 0, let upright = writeUprightCopy(of: imageURL, degrees: turn) {
                readURL = upright
            }
        }
        defer { if readURL != imageURL { try? FileManager.default.removeItem(at: readURL) } }

        var networkResult: OCRResult
        do {
            // W42.int-s2: the one way to read a page. `PageReaders.reader` keeps the backend precedence (the Local
            // Agent CLI, then the gateway, then the direct provider).
            let reader = try PageReaders.reader(
                provider: provider, model: model, apiKey: apiKey, thinkingLevel: thinkingLevel,
                gateway: localGatewayRoute ?? pageGateway, localAgent: readAgent, visionSettings: visionSettings)
            networkResult = try await reader.read(PageReaderInput(
                imageURL: readURL, previousText: previousText, previousImageURL: previousImageURL,
                customPrompt: customPrompt, imageScale: scale, costScale: imageScale)).detail
        } catch where localGatewayRoute != nil {
            networkResult = OCRResult(text: nil, classification: nil, errorMessage: error.localizedDescription, errorCode: nil)
        } catch {
            let code: String?
            if case OCRError.openRouterModelUnavailable(let id) = error, id == runModelID {
                code = OpenRouterRoute.unavailableModelCode
            } else {
                _ = await rotationCorrection
                code = nil
            }
            return OCRResult(text: nil, classification: nil, errorMessage: error.localizedDescription, errorCode: code,
                             pageReader: routedRecord)
        }

        // W50.beta2-proc-r5-page-kind-subscription-gateway: a page a chosen reader failed is not lost to a pick the run
        // never tested. A subscription's page the CLI would not read with the page's model, or a remote gateway's page the
        // download on this Mac failed, is read once more by the run's own route, and the page's record says so.
        if !Task.isCancelled, networkResult.text == nil, let first = routedRecord {
            var again: (any PageReader<OCRResult>)?
            if let agentRouted, let localAgent, agentRouted.localAgent != localAgent {
                again = try? PageReaders.reader(provider: provider, model: model, apiKey: apiKey,
                                                thinkingLevel: thinkingLevel, localAgent: localAgent,
                                                visionSettings: visionSettings)
            } else if localGatewayRoute != nil, let gatewayConfig, !gatewayConfig.isLocalModel {
                again = try? PageReaders.reader(provider: provider, model: model, apiKey: apiKey,
                                                thinkingLevel: thinkingLevel, gateway: gatewayConfig,
                                                visionSettings: visionSettings)
            }
            if let again, let reading = try? await again.read(PageReaderInput(
                imageURL: readURL, previousText: previousText, previousImageURL: previousImageURL,
                customPrompt: customPrompt, imageScale: scale, costScale: imageScale)).detail {
                networkResult = reading
                let own = localAgent.map { ($0.provenanceDisplayName, $0.provenanceModelName) }
                    ?? (gatewayConfig?.displayName ?? "", gatewayConfig?.modelID ?? "")
                routedRecord = PageReaderRecord(kind: first.kind, confidence: first.confidence, reason: .pickFailed,
                                                provider: own.0, model: own.1, readingKind: first.readingKind)
            }
        }

        // A free run keeps every page it can: a page its reader on this Mac failed (a loop, a cut reply, a worker that
        // would not start) is read by the run's own Apple Vision, and its record says so. A run through a downloaded
        // model leaves the failed page for the run's batched fallback pass instead, which tries the other downloads
        // first and reads each model once.
        if adoptsRoute, localGatewayRoute != nil, networkResult.text == nil, !Task.isCancelled, let first = routedRecord {
            NSLog("[OCR] \(imageURL.lastPathComponent): the reader on this Mac failed (\(networkResult.errorMessage ?? "no text")); Apple Vision reads it")
            if let vision = try? PageReaders.reader(provider: runProvider, model: runModel, apiKey: runKey,
                                                    thinkingLevel: runThinking, visionSettings: visionSettings),
               let reading = try? await vision.read(PageReaderInput(
                   imageURL: imageURL, previousText: previousText, previousImageURL: previousImageURL,
                   customPrompt: customPrompt, imageScale: scale, costScale: imageScale)).detail {
                networkResult = reading
                routedRecord = PageReaderRecord(kind: first.kind, confidence: first.confidence, reason: .localFailed,
                                                provider: runProvider.rawValue, model: runModel.displayName,
                                                readingKind: first.readingKind)
            }
        }

        // W41.app-ocr-default: a page Gemini refuses goes to a second reader, never an empty success. W41.app-ocr-
        // cascade: a page the run's own model fails (or, opted in, disagrees with Vision on) goes to the user's
        // escalation route. Direct providers only: the gateway and the Local Agent are the user's single route —
        // except a model on this Mac whose user allowed it (W41.app-local-models): its looped or cut pages need the
        // fallback the measurement asked for. It is never a Gemini refusal, so it goes in as its own model.
        let localGateway = gatewayConfig.flatMap { $0.isLocalModel && $0.localEscalates == true ? $0 : nil }
        let resolved: OCRResult
        if localAgent == nil, gatewayConfig == nil {
            resolved = await OCRCascade.resolve(
                networkResult, cascade: cascade, provider: provider, model: model, refusalFallback: refusalFallback,
                imageURL: imageURL, previousText: previousText, previousImageURL: previousImageURL,
                customPrompt: customPrompt, imageScale: scale, costScale: imageScale,
                visionSettings: visionSettings, refusalRoutes: refusalRoutes)
        } else if localAgent == nil, let localGateway {
            let local = localGateway.asLLMModel()
            resolved = await OCRCascade.resolve(
                networkResult, cascade: cascade, provider: local.provider, model: local, refusalFallback: false,
                imageURL: imageURL, previousText: previousText, previousImageURL: previousImageURL,
                customPrompt: customPrompt, imageScale: scale, costScale: imageScale,
                visionSettings: visionSettings,
                firstReaderLabel: localGateway.displayName)
        } else if refusalFallback, gatewayConfig == nil, !Task.isCancelled,
                  OCRRefusalFallback.isAgentRefusal(networkResult, agent: readAgent) {
            // W52.proc-agy-refusal-fallback: Gemini behind `agy` refused the page as it does on the direct route, so it
            // goes to the user's other readers (other CLIs first) rather than failing at the refusal. A reader on this
            // Mac (the list's only route when there is no cloud one) gets the page upright, as on its own route.
            let routes = refusalRoutes ?? OCRRefusalFallback.agentRefusalRoutes()
            if rotationMode != .off, earlyVerdict == nil, routes.contains(where: { $0.gateway?.isLocalModel == true }) {
                let verdict = await rotationCorrection
                earlyVerdict = verdict
                if let turn = verdict.correction, turn % 360 != 0, let upright = writeUprightCopy(of: imageURL, degrees: turn) {
                    readURL = upright
                }
            }
            resolved = await OCRRefusalFallback.readRefusedPage(
                networkResult, imageURL: readURL, previousText: previousText, previousImageURL: previousImageURL,
                customPrompt: customPrompt, imageScale: scale, costScale: imageScale, available: routes)
        } else {
            resolved = networkResult
        }

        // Override rotation with the detected correction when OCR produced text and a
        // correction was found; otherwise keep the LLM prompt's parsed rotation.
        let finalVerdict: RotationVerdict
        if let earlyVerdict { finalVerdict = earlyVerdict } else { finalVerdict = await rotationCorrection }
        var merged = mergeRotation(into: resolved, verdict: finalVerdict)
        if var routedRecord {
            if merged.secondReader == nil, let count = merged.providerRequestCount, count > 1,
               let singleCost = routedRecord.estimatedCost {
                routedRecord = PageReaderRecord(
                    kind: routedRecord.kind, confidence: routedRecord.confidence, reason: routedRecord.reason,
                    provider: routedRecord.provider, model: routedRecord.model,
                    estimatedCost: singleCost * Double(count), replacedCost: routedRecord.replacedCost,
                    readingKind: routedRecord.readingKind)
            }
            merged.pageReader = routedRecord
        }
        // W47.wh-read-flag-readers: another reader's page is flagged when it disagrees with Vision past its own cut. A
        // page a model on this Mac read is flagged by that model's rule, as on a run through its gateway.
        let fellBack = routedRecord?.reason == .localFailed
        let readGateway = fellBack ? gatewayConfig : localGatewayRoute ?? pageGateway
        let route = localAgent == nil
            ? ReadQualityDisagreement.Route(provider: readGateway.map { $0.asLLMModel().provider } ?? provider,
                                            modelID: readGateway?.modelID ?? (fellBack ? runModel.id : model.id),
                                            gateway: readGateway != nil, local: readGateway?.isLocalModel == true)
            : nil
        return await ReadQualityDisagreement.addingFlag(to: merged, route: route, imageURL: imageURL)
    }
    /// The model a gateway run is read with, named as the page plan's run default: a download or local server by its measured
    /// pick, any other gateway by its own name. Provider Apple Vision, priced at nothing, so a page may go on to a reader on
    /// this Mac (`PageKindRouting.reader`).
    nonisolated static func gatewayRunModel(_ gateway: GatewayConfig) -> LLMModel {
        PageKindRouting.model(PageKindRouting.runCandidate(gateway: gateway))
            ?? LLMModel(id: gateway.modelID, displayName: gateway.displayName, provider: .appleVision,
                        supportsThinking: false, returnsMd: false, inputCostPer1M: 0, outputCostPer1M: 0, batchDiscount: 1)
    }

    /// True when pages routed to a model on this Mac read on their own one-worker lane: an Apple Vision run, and a remote
    /// gateway run whose handwritten pages go to a download (a gateway that is itself on this Mac visits its models in
    /// groups instead).
    nonisolated static func splitsLocalLane(provider: LLMProvider, gateway: GatewayConfig?,
                                            localAgent: LocalAgentConfig?) -> Bool {
        guard localAgent == nil else { return false }
        guard let gateway else { return provider == .appleVision }
        return !gateway.isLocalModel
    }
    /// The pure rule and its verdict live in ProcessorCore (W49.proc-unit-test-target).
    typealias RotationVerdict = ProcessorCore.RotationVerdict

    /// Detect the clockwise correction for an image per the run's rotation mode, with LLM
    /// modes falling back to local Vision when unavailable. Runs off the main actor.
    nonisolated static func detectRotation(
        imageURL: URL,
        provider: LLMProvider,
        apiKey: String,
        mode: RotationMode,
        gatewayConfig: GatewayConfig?,
        localAgent: LocalAgentConfig? = nil,
        ocrModel: LLMModel? = nil,
        prepared: PreparedRotation? = nil
    ) async -> RotationVerdict {
        if mode != .off, let prepared, prepared.file == PageVisionCache.FileIdentity(imageURL) {
            return prepared.verdict
        }
        switch mode {
        case .off:
            return RotationVerdict(correction: nil)
        case .localVision:
            return RotationVerdict(correction: await RotationDetector.detectCorrection(imageURL: imageURL))
        case .agreement:
            async let vision = RotationDetector.detectCorrection(imageURL: imageURL)
            async let lcnet = RotationLCNet.detectCorrection(imageURL: imageURL)
            // Owner, 2026-11-24 (W49.proc-pipeline-prune-ok 6): a disagreement goes to the measured route on a remote
            // gateway or OpenRouter, and to the run's own OCR model on a direct Gemini, Claude or OpenAI key.
            let escalates = LLMRotationDetector.agreementEscalates(
                provider: provider, usesGateway: gatewayConfig != nil, usesLocalAgent: localAgent != nil,
                gatewayIsLocal: gatewayConfig?.isLocalModel == true, ocrModel: ocrModel)
            var cloud: (@Sendable () async -> Int?)?
            if escalates {
                cloud = {
                    await LLMRotationDetector.detectCorrection(
                        imageURL: imageURL, provider: provider, apiKey: apiKey, orderings: 1, gatewayConfig: gatewayConfig,
                        ocrModel: ocrModel)
                }
            }
            let (v, p) = await (vision, lcnet)
            return await RotationAgreement.verdict(vision: v, lcnet: p, cloud: cloud, lcnetLoaded: RotationLCNet.isAvailable) {
                await RotationIndraTiny.confirmsUpright(imageURL: imageURL)
            }
        case .llmSingle, .llmMajority:
            // Backends with no multi-image comparative-rotation path skip straight to local Vision.
            guard LLMRotationDetector.hasRoute(
                provider: provider, usesGateway: gatewayConfig != nil, usesLocalAgent: localAgent != nil,
                gatewayIsLocal: gatewayConfig?.isLocalModel == true
            ) else {
                return RotationVerdict(correction: await RotationDetector.detectCorrection(imageURL: imageURL))
            }
            if let c = await LLMRotationDetector.detectCorrection(
                imageURL: imageURL, provider: provider, apiKey: apiKey,
                orderings: mode.orderings, gatewayConfig: gatewayConfig, ocrModel: ocrModel
            ) {
                return RotationVerdict(correction: c)
            }
            let fallback = await RotationDetector.detectCorrection(imageURL: imageURL)
            return RotationVerdict(correction: fallback, unsure: true, comparativeVoteFailed: true)
        }
    }

    /// `queue` ordered so the pages one downloaded model reads sit together: the run's own model first, then the others
    /// by id, each group in its original order.
    nonisolated static func groupedByLocalReader(_ queue: [Int], urls: [URL], plan: PageReaderPlan,
                                                 runModelID: String) -> [Int] {
        func group(_ i: Int) -> String {
            guard let c = plan.entry(for: urls[i])?.choice, c.reason.routes, c.provider == .appleVision,
                  c.modelID != runModelID else { return "" }
            return c.modelID
        }
        return queue.enumerated().sorted {
            let (a, b) = (group($0.element), group($1.element))
            return a != b ? a < b : $0.offset < $1.offset
        }.map(\.element)
    }

    /// A copy of the page turned upright by `degrees` clockwise, for a reader on this Mac; the caller removes it.
    nonisolated static func writeUprightCopy(of url: URL, degrees: Int) -> URL? {
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("ap-upright-\(UUID().uuidString).jpg")
        return ImageEncoding.writeSizedJPEG(from: url, to: dest, targetMB: 40, rotationDegrees: degrees) ? dest : nil
    }

    /// Record the verdict on a successful read, keeping the OCR rotation when detection abstains.
    nonisolated static func mergeRotation(into result: OCRResult, verdict: RotationVerdict) -> OCRResult {
        guard result.text != nil else { return result }
        var merged = result
        if let correction = verdict.correction {
            merged = result.with(classification: result.classification, rotationDegrees: correction)
        }
        merged.rotationUnsure = verdict.unsure ? true : nil
        merged.comparativeRotationFailed = verdict.comparativeVoteFailed ? true : nil
        return merged
    }
    private func isRetryableError(_ result: OCRResult?) -> Bool {
        guard let result = result, result.text == nil,
              result.errorCode != OCRRefusalFallback.exhaustedCode,
              result.errorCode != OCRCascade.exhaustedCode,
              result.errorCode != OpenRouterRoute.unavailableModelCode else { return false }
        let code = result.errorCode ?? ""
        // No credit or billing: every retry would fail the same way (W40.fix-processor-gemini-402-message).
        if code == "402" { return false }
        let msg = (result.errorMessage ?? "").lowercased()
        return code == "503" || code == "429" || code == "529"
            || msg.contains("high use") || msg.contains("high demand")
            || msg.contains("unavailable") || msg.contains("overloaded")
            || msg.contains("rate limit")
    }
    func retryHighUseFailures(
        fileURLs: [URL],
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        outputDirectory: URL,
        runConfig: SessionProcessingConfig? = nil
    ) async {
        // W16.bat10 — each retried slot's identity, taken with the index. Snapshotted rather than re-read in
        // the loop: this function sleeps 10s and then awaits a network call per file, so the live array is
        // not the one these indices were chosen from by the time each result lands.
        let retrySlots: [(index: Int, jobID: OCRJob.ID)] = jobs.indices
            .filter { isRetryableError(jobs[$0].result) }
            .map { (index: $0, jobID: jobs[$0].id) }
        let retryIndices = retrySlots.map(\.index)
        guard !retryIndices.isEmpty else { return }
        let prompt = runConfig?.customOCRPrompt
        let customPrompt = prompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? prompt : nil
        let gateway = currentGateway
        let localAgent = currentLocalAgent
        let ocrRun = Self.ocrCallValues(for: runConfig)
        let fixedOrientations = facingPageURLs
        let scanDetector = NewspaperDetector.scans(activeResolvedSettings?.values)
        let newspaperSpend = activeRunHistory?.newspaperSpend
        let postCorrection = newspaperSpend == nil ? nil : activePostCorrection

        statusMessage = "Waiting to retry \(retryIndices.count) file\(retryIndices.count == 1 ? "" : "s") (model was busy)…"
        try? await Task.sleep(for: .seconds(10))
        guard !Task.isCancelled else { return }

        stageProgress = .init(.retryingPages, completed: 0, total: retrySlots.count)
        defer { stageProgress = nil }
        for (attempt, slot) in retrySlots.enumerated() {
            guard !Task.isCancelled,
                  !stopForUnavailableOpenRouterModel(provider: provider, model: model) else { return }
            let index = slot.index
            let url = fileURLs[index]
            guard reserveMonthlyImage(url, runConfig: runConfig, retry: true) else { return }
            jobs[index].status = .processing
            statusMessage = "Retrying \(attempt + 1)/\(retryIndices.count): \(url.lastPathComponent)…"

            let result = await Self.performOCRCall(
                imageURL: url,
                provider: provider,
                model: model,
                thinkingLevel: thinkingLevel,
                apiKey: apiKey,
                previousText: nil,
                previousImageURL: nil,
                customPrompt: customPrompt, imageScale: runConfig?.imageScale ?? 1,
                gatewayConfig: gateway, localAgent: localAgent,
                rotationMode: ocrRun.rotationMode, fixedOrientation: fixedOrientations.contains(url),
                standardImageMB: ocrRun.standardImageMB,
                visionSettings: ocrRun.visionSettings, cascade: ocrRun.cascade, readers: ocrRun.readers, imported: ocrRun.imported, newspaperSpend: newspaperSpend,
                scanDetector: scanDetector, postCorrection: postCorrection
            )

            if result.errorCode == OpenRouterRoute.unavailableModelCode, !Task.isCancelled,
               jobs.indices.contains(index), jobs[index].id == slot.jobID {
                jobs[index].status = .failed
                stopForUnavailableOpenRouterModel(provider: provider, model: model, knownUnavailable: true)
                return
            }

            if monthlyStopMessage != nil, result.text == nil { return }

            // W16.bat11 — there is deliberately NO `jobs[index]` read here.
            //
            // This is where the loop used to prune the retried file from `failedFiles`, on the bare index it
            // chose ten seconds and one network call ago. Out of range that subscript TRAPS the app (Stop →
            // Clear (`jobs = []`) → the in-flight call returns with text); in range but re-dropped it pruned
            // the live run's failure entry under the replacement row's path, so that run's own "N failed"
            // summary and `.txt` log under-counted. It is not GUARDED but GONE, because it was redundant:
            // `handleOCRResult` below clears the source path, off the same `(index, jobID)` pair, under the
            // same `result.text != nil` condition, behind the identity guard `W16.bat10` gave it — and
            // nothing observes `failedFiles` in between. Measured, not argued: without this prune all 377
            // checks of `test-batch-resume.sh` are green, and neutering `handleOCRResult`'s reddens the
            // retry's own honest-prune check (`RetryPruneIdentityContract` §1).
            //
            // So the prune has ONE owner. Do not re-read `jobs` here: an index chosen before a suspension is
            // not an address afterwards, which is the whole of W16.bat9/bat10/bat11.
            guard await handleOCRResult(
                result, index: index, jobID: slot.jobID, url: url, model: model,
                outputDirectory: outputDirectory, runConfig: runConfig) else { return }
            stageProgress = .init(.retryingPages, completed: attempt + 1, total: retrySlots.count)
        }
    }
    /// Run a single OCR call at a given image scale for resolution testing. Public so the UI can call it.
    nonisolated static func performResolutionTestCall(
        imageURL: URL, provider: LLMProvider, model: LLMModel,
        thinkingLevel: ThinkingLevel?, apiKey: String,
        imageScale: Double,
        gatewayConfig: GatewayConfig? = nil,
        localAgent: LocalAgentConfig? = nil,
        rotationMode: RotationMode,
        standardImageMB: Double,
        visionSettings: VisionOCRSettings = .default
    ) async -> OCRResult {
        await performOCRCall(
            imageURL: imageURL, provider: provider, model: model,
            thinkingLevel: thinkingLevel, apiKey: apiKey,
            previousText: nil, previousImageURL: nil,
            imageScale: imageScale,
            gatewayConfig: gatewayConfig,
            localAgent: localAgent,
            rotationMode: rotationMode,
            standardImageMB: standardImageMB,
            visionSettings: visionSettings,
            cascade: .off,   // a diagnostic measures the chosen model, as below
            refusalFallback: false   // a diagnostic measures the chosen model; never report a second reader's text as its
        )
    }
}
