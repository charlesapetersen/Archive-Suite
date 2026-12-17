import Foundation
import CryptoKit
import ArchiveCore
import ProcessorCore

/// W49.proc-unified-pipeline-1 — everything a run does after its pages are read, in one place.
///
/// A fresh Process Files run (`startProcessing`), a resumed run (`resumeRun`), a resumed paid batch (`resumeBatch`) and
/// the pre-OCRed PDF route (`performPreOCRedProcessing`) each used to carry their own copy of this tail: reviews,
/// segmentation, tagging, collection segmentation, the late header and quality writes, the dual-output images, merge,
/// and then the filing and the run summary. The copies drifted (a resume never wrote the reviewed `Classification:`
/// line or the phone's Quality, and the pre-OCRed resume's summary dropped every warning). Now each route describes
/// what differs in a `PostOCRPlan` and calls `runPostOCRStages`, then `completeRun`.
/// `scripts/check-pipeline-seam.sh` fails a production call of these stages anywhere else.
extension OCRProcessor {
    /// The stages after OCR, through merge and the temporary-file cleanup. Returns false when the run stopped (Stop,
    /// a declined monthly read, a refused stage); the caller then returns without filing.
    func runPostOCRStages(_ plan: PostOCRPlan) async -> Bool {
        pendingWindowGapRecord = nil
        detectedContainerLabels = nil
        upfrontCollectionExtractions = [:]
        upfrontCollectionClusters = [:]
        let files = plan.files
        let runConfig = plan.runConfig
        let mode = lateRunOutputSettings(for: runConfig).taggingMode
        let tagging = plan.enableTagging && !passSourceTags
        let dating = !passSourceTags && runConfig.datingEnabled && (runConfig.savedDatingEnabled != nil || tagging)
        let preOCRed = plan.origin == .preOCRed
        func stop() -> Bool { cleanupTempFiles(); return false }

        let segPlan = segmentationPlan(tagging: mode, runConfig: runConfig)
        let migration = catalogueRun?.migration
        let preGrouped = migration != nil || (plan.phoneGroupsApply && preGroupedBoundaries.count == files.count && !files.isEmpty)
        if !preGrouped, !preOCRed, plan.enableCollectionSegmentation,
           runConfig.localAgent == nil, let gateway = runConfig.gateway, gateway.isLocalModel {
            applyLocalContainerLabels()
            await prefetchLocalCollectionNames(plan)
            guard !Task.isCancelled, !stopIfMonthlyReadDeclined() else { return stop() }
        }
        let combinedWindow = tagging && (mode == .autoDate || mode == .human)
            && segPlan.combinedWindow(tagging: mode, preGrouped: preGrouped, datingEnabled: dating) != nil
        let reviewPerPage = (segPlan == .perPageReview || segPlan == .noTagging)
            && (tagging || dating || plan.enableCollectionSegmentation)
            && (plan.reviewWholeRun || segPlan == .noTagging)
        // When rotation and page review are adjacent, keep the rotation draft editable across the stage
        // boundary. A paid batch may already have PDFs on disk, so it keeps the standalone pass.
        let inputPaths = files.map { $0.standardizedFileURL.path }
        let savedPageReview = savedPostOCRProgress.fullSegmentationReview.flatMap { $0.filePaths == inputPaths ? $0 : nil }
        // A resume only reopens a review when the saved phase calls for it.
        let reviewMode = plan.origin == .resumedRun && runConfig.rotationMode != .off
            ? runConfig.rotationReviewMode : plan.rotationReviewMode
        let rotationIndices = Set(files.indices.filter { index in
            reviewMode.includes(rotationUnsure: jobs.indices.contains(index) ? jobs[index].result?.rotationUnsure : nil)
        })
        rotationReviewFileIndices = rotationIndices
        defer { rotationReviewFileIndices = nil }
        let startsRotationReview = plan.origin == .fresh && !rotationIndices.isEmpty
        let freshHeldPages = plan.origin == .fresh && savedPageReview == nil && defersOutputWrites
            && outputURLMap.allSatisfy { source, url in deferredOutputs[url]?.request.source == source }
        let canKeepPageDraft = reviewPerPage && !preGrouped
            && (savedPageReview == nil || savedPageReview?.awaitingBoxConfirmation == true)
        let resumesHeldAutomaticReview = plan.origin == .resumedRun && savedPageReview?.collectionPhase != nil
            && savedPageReview?.filePaths == inputPaths
        let allReadingsHaveHeldOutputs = defersOutputWrites && jobs.map(\.sourceURL) == files && jobs.allSatisfy { job in
            guard job.status == .succeeded, let output = outputURLMap[job.sourceURL] else { return false }
            return deferredOutputs[output]?.request.source == job.sourceURL
        }
        let continuingPreparedDraft = savedPageReview?.collectionPhase != nil || savedPageReview?.windowTaggingPhase != nil
        let paidPreparedDraft = !startsRotationReview && (savedPageReview == nil || continuingPreparedDraft)
            && hasPreparedPaidReviewOutputs(files: files, continuingDraft: continuingPreparedDraft)
        let preOCRedPreparedDraft = preOCRed
            && activePendingRun == nil && activePendingBatch == nil
            && hasPreparedPrivateReviewOutputs(files: files)
        let privatePreparedDraft = paidPreparedDraft || preOCRedPreparedDraft
        let canRetainRotation = !startsRotationReview || (freshHeldPages && allReadingsHaveHeldOutputs)
        let savedWindowPhase = savedPageReview?.windowTaggingPhase
        let pendingRunOwnsWindows = (plan.origin == .fresh || plan.origin == .resumedRun)
            && activePendingRun?.fileURLs.map({ $0.standardizedFileURL.path }) == inputPaths
            && (allReadingsHaveHeldOutputs || savedWindowPhase == .frozen)
        let retainWindowTagging: Bool
        if case .windows = segPlan, tagging, mode == .human || mode == .autoDate || mode == .automatic, !preGrouped,
           catalogueRun != nil, jobs.map(\.sourceURL) == files, Set(inputPaths).count == inputPaths.count,
           pendingRunOwnsWindows || privatePreparedDraft {
            retainWindowTagging = savedWindowPhase != nil
                || (savedPageReview == nil && savedPostOCRProgress.manualTagging == nil)
        } else {
            retainWindowTagging = false
        }
        let resumesWindowRotation = plan.origin == .resumedRun && savedWindowPhase?.opensRotation == true
        let retainsWindowRotation = retainWindowTagging
        let rotationReview = (startsRotationReview || resumesWindowRotation) && !preGrouped
            && runConfig.rotationMode != .off
            && (combinedWindow || retainsWindowRotation) && allReadingsHaveHeldOutputs
            ? makeHeldRotationReview(files: files) : nil
        if resumesWindowRotation && (!retainsWindowRotation || rotationReview == nil) {
            stopAfterFrozenReviewMismatch()
            return stop()
        }
        heldRotationReview = rotationReview
        defer {
            if heldRotationReview === rotationReview { heldRotationReview = nil }
        }
        let standardAutomaticDraft = activePendingRun != nil && (freshHeldPages || resumesHeldAutomaticReview)
            && (allReadingsHaveHeldOutputs || (resumesHeldAutomaticReview && savedPageReview?.collectionPhase == .frozenAutomatic))
        let reviewsHeldPagesThroughAutomatic = mode == .automatic && tagging && segPlan == .perPageReview
            && !preGrouped && canRetainRotation && catalogueRun != nil
            && (standardAutomaticDraft || privatePreparedDraft)
        let retainsCollectionNames = mode == .none || mode == .copySource
        let reviewsThroughCollection = retainsCollectionNames && plan.enableCollectionSegmentation && plan.confirmCollectionIDs
            && reviewPerPage && !preGrouped && canRetainRotation && catalogueRun != nil
            && (activePendingRun != nil || privatePreparedDraft)
            && (savedPageReview == nil || savedPageReview?.collectionPhase != nil)
        let pageReview = canKeepPageDraft || reviewsThroughCollection || reviewsHeldPagesThroughAutomatic
            ? EarlyPageReview() : nil
        if preOCRedPreparedDraft && (reviewsHeldPagesThroughAutomatic || reviewsThroughCollection) {
            pageReview?.livePostOCRProgress = PostOCRResumeProgress()
        }
        earlyPageReview = pageReview
        defer {
            if earlyPageReview === pageReview { earlyPageReview = nil }
        }
        let reviewRotationAndSegments = startsRotationReview && canKeepPageDraft && freshHeldPages
        if reviewsHeldPagesThroughAutomatic, let pageReview {
            guard await reviewHeldPagesAndAutomaticTags(plan, review: pageReview,
                                                       startsRotationReview: startsRotationReview) else { return stop() }
        } else if reviewsThroughCollection, let pageReview {
            guard await reviewPagesAndCollectionNames(plan, review: pageReview,
                                                      startsRotationReview: startsRotationReview) else { return stop() }
        }
        let rotatesInsideWindowStage: Bool
        if case .windows = segPlan { rotatesInsideWindowStage = !preGrouped } else { rotatesInsideWindowStage = false }
        if startsRotationReview && !rotatesInsideWindowStage && !reviewsHeldPagesThroughAutomatic && !reviewsThroughCollection {
            await showRotationReview(files: files, runConfig: runConfig,
                                     followedBySegmentation: reviewRotationAndSegments)
            guard !Task.isCancelled else { return stop() }
        }

        // Segmentation: pre-grouped from Live Capture, else the window segmenter and its review, else the
        // per-page review. Resume skips only the whole-run review the user turned off.
        if let migration {
            let starts = Set(migration.groups.compactMap { $0.files.first })
            for index in jobs.indices {
                let classification: DocumentClassification = starts.contains(jobs[index].sourceURL) ? .documentStart : .documentContinuation
                jobs[index].classification = classification
                if let result = jobs[index].result {
                    jobs[index].result = result.with(classification: classification, rotationDegrees: result.rotationDegrees)
                }
            }
            segments = migration.groups.map { DocumentSegment(pdfURLs: $0.files) }
        } else if preGrouped {
            // Groups were defined on the phone — apply them directly, skip LLM segmentation.
            applyPreGroupedClassifications(files: files)
            rebuildSegments(files: files)
        } else if case .windows(let approach) = segPlan {
            @MainActor
            func reviewWindowRotation() async {
                await showRotationReview(files: files, runConfig: runConfig)
            }
            @MainActor
            func reviewTags(_ review: WindowBoundaryReview) async -> RetainedWindowAction {
                if mode == .automatic { return await reviewRetainedWindowAutomaticTags(plan, review: review) }
                return await reviewRetainedWindowManualTags(plan, mode: mode, review: review)
            }
            guard await runWindowSegmentationStage(files: files, approach: approach,
                                                   runConfig: runConfig, outputDirectory: plan.outputDirectory,
                                                   settings: plan.settings,
                                                   reviewWholeRun: plan.reviewWholeRun,
                                                   keepsLivePostOCRProgress: retainWindowTagging && preOCRedPreparedDraft,
                                                   reviewRotation: startsRotationReview || rotationReview != nil
                                                       ? reviewWindowRotation : nil,
                                                   startsWithRotation: startsRotationReview,
                                                   reviewTags: retainWindowTagging ? reviewTags : nil) == .done else {
                return stop()
            }
        } else if case .manualWindow = segPlan {
            // Manual modes: the combined segment+tag window owns rotation, box/folder, and segmentation, so
            // skip the separate review here (it rebuilds segments itself).
        } else if !reviewsThroughCollection && !reviewsHeldPagesThroughAutomatic
                    && (tagging || dating || plan.enableCollectionSegmentation) {
            if plan.reviewWholeRun || segPlan == .noTagging {
                if !reviewRotationAndSegments {
                    await showFullSegmentationReview(files: files, runConfig: runConfig)
                    guard !Task.isCancelled else { return stop() }
                }
                if !enclosureCoverChoices.isEmpty {
                    guard persistWindowSegmentationProgress(covers: enclosureCoverChoices) else { return stop() }
                }
            }
            // Final confirmation of box/folder identifications
            await showBoxFolderConfirmation(files: files, runConfig: runConfig)
            guard !Task.isCancelled else { return stop() }
            // Rebuild segments from user-confirmed classifications (excluding removed files)
            rebuildSegments(files: files)
        }
        if earlyPageReview === pageReview { earlyPageReview = nil }
        guard !Task.isCancelled else { return stop() }

        // W49.proc-unified-pipeline-2 — the reviews above settled each page's rotation and class: write the outputs
        // held back since OCR, each once, before tagging writes their tags. Segment & Tag settles both in its own
        // window and writes them there.
        let collectionsFollowSegmentTag = combinedWindow && !resumeSkips.tagging && catalogueRun != nil
            && plan.enableCollectionSegmentation && plan.confirmCollectionIDs
            && (savedPostOCRProgress.collectionReview == nil || savedPostOCRProgress.collectionReview?.proposal != nil)
        if !combinedWindow && !reviewsHeldPagesThroughAutomatic && !retainWindowTagging {
            await materializeDeferredOutputs()
            guard !Task.isCancelled else { return stop() }
        }

        // Tagging (mode-dependent). The text backend is the run's separately selected LLM in a Vision hybrid and is
        // never passed to an image-OCR function.
        let resumingAutomaticCollectionReview = savedPostOCRProgress.automaticReview?.acceptedForCollection != nil
        let collectionsFollowAutomaticReview = !reviewsHeldPagesThroughAutomatic && tagging && mode == .automatic && !preOCRed
            && segPlan == .perPageReview && !preGrouped
            && plan.enableCollectionSegmentation && plan.confirmCollectionIDs && activePendingRun != nil
            && catalogueRun != nil && jobs.map(\.sourceURL) == files
            && jobs.allSatisfy { $0.status == .succeeded || $0.status == .removed }
            && (resumingAutomaticCollectionReview || savedTaggingProgress.isEmpty)
            && (savedPostOCRProgress.collectionReview == nil || savedPostOCRProgress.collectionReview?.proposal != nil)
        @MainActor
        func reviewAutomaticNames(_ review: AutomaticReview) async -> CollectionReviewAction {
            await reviewAutomaticCollectionNames(plan, review: review)
        }
        let collectionsFollowManualReview = tagging && !resumeSkips.tagging && (mode == .autoDate || mode == .human) && !combinedWindow
            && plan.enableCollectionSegmentation && plan.confirmCollectionIDs && jobs.map(\.sourceURL) == files
            && segments.contains { !$0.isBox && !$0.isFolder }
            && (savedPostOCRProgress.collectionReview == nil || savedPostOCRProgress.collectionReview?.proposal != nil)
        @MainActor
        func reviewManualNames(_ names: CollectionNameReview) async -> CollectionReviewAction {
            await reviewManualCollectionNames(plan, names: names)
        }
        @MainActor
        func reviewSegmentTagNames(_ names: CollectionNameReview) async -> CollectionReviewAction {
            await reviewSegmentTagCollectionNames(plan, names: names)
        }
        if tagging && !reviewsHeldPagesThroughAutomatic && !retainWindowTagging {
            let text = plan.text
            statusMessage = "Found \(segments.count) segments. Tagging…"
            switch mode {
            case .automatic:
                guard case .confirm = await performAutomaticTaggingWithReview(
                    provider: text.provider, model: text.model, thinkingLevel: text.thinkingLevel,
                    apiKey: text.apiKey, outputDirectory: plan.outputDirectory,
                    files: files, runConfig: runConfig,
                    reviewCollections: collectionsFollowAutomaticReview ? reviewAutomaticNames : nil
                ) else { return stop() }
            case .autoDate, .human:
                if let autoDate = segPlan.combinedWindow(tagging: mode, preGrouped: preGrouped, datingEnabled: dating) {
                    let reviewNames: (@MainActor (CollectionNameReview) async -> CollectionReviewAction)?
                        = collectionsFollowSegmentTag ? reviewSegmentTagNames : nil
                    let accepted = await performManualSegmentAndTag(
                        autoDate: autoDate,
                        provider: text.provider, model: text.model, thinkingLevel: text.thinkingLevel,
                        apiKey: text.apiKey, outputDirectory: plan.outputDirectory,
                        preOCRed: preOCRed, files: files,
                        runConfig: runConfig, reviewCollections: reviewNames
                    )
                    guard accepted else { return stop() }
                } else {
                    // The window segmenter (or Live Capture) segmented: the user tags each document.
                    guard await performManualTaggingPhase(
                        mode: mode, provider: text.provider, model: text.model,
                        thinkingLevel: text.thinkingLevel, apiKey: text.apiKey,
                        outputDirectory: plan.outputDirectory,
                        runConfig: runConfig,
                        reviewCollections: collectionsFollowManualReview ? reviewManualNames : nil
                    ) else { return stop() }
                }
            case .none, .copySource:
                break
            }
            guard !Task.isCancelled else { return stop() }
        } else if dating && !tagging {
            await performTaggingPhase(provider: plan.text.provider, model: plan.text.model, apiKey: plan.text.apiKey,
                                      outputDirectory: plan.outputDirectory, runConfig: runConfig,
                                      datesOnly: true, preserveExistingTags: preOCRed)
        } else if passSourceTags && preOCRed {
            copySourceTagsFromInputPDFs(files)
        }

        guard !Task.isCancelled, !stopIfMonthlyReadDeclined() else { return stop() }
        // Anything Segment & Tag did not reach (it returns early with nothing to show).
        await materializeDeferredOutputs()
        guard !Task.isCancelled else { return stop() }

        // Collection segmentation + name review (after the tagging review, the last step before completion).
        // Collection identification is another text-only LLM path; keep Vision on the OCR side.
        if plan.enableCollectionSegmentation {
            if !reviewsThroughCollection && !collectionsFollowAutomaticReview && !collectionsFollowManualReview
                && !collectionsFollowSegmentTag
                // Automatic review still runs `reviewCollections` after `performTaggingPhase` consumes a skip; manual returns early.
                && !(retainWindowTagging && plan.confirmCollectionIDs && (mode == .automatic || skippedTaggingSegmentCount == 0))
                && !(reviewsHeldPagesThroughAutomatic && plan.confirmCollectionIDs) {
                await performCollectionSegmentation(
                    files: files,
                    provider: plan.text.provider, model: plan.text.model, thinkingLevel: plan.text.thinkingLevel,
                    apiKey: plan.text.apiKey, outputDirectory: plan.outputDirectory,
                    confirmBeforeOrganizing: plan.confirmCollectionIDs,
                    runConfig: runConfig)
            }
            applyBoxFolderLabelTags(enableTagging: plan.enableTagging, runConfig: runConfig)
            if (tagging || dating) && !Task.isCancelled { applyChosenCollectionDateOrder(runConfig: runConfig) }
        }

        // An input PDF keeps its own pages, text layer and images: none of the generated-output writes below apply.
        if preOCRed { return !Task.isCancelled }

        guard !Task.isCancelled, !stopIfMonthlyReadDeclined() else { return stop() }

        // Page 2's Classification: every review is done, and merge copies these pages next
        // (W40.fix-processor-review-classification-stale).
        await writeClassificationHeaders(runConfig: runConfig)
        guard !Task.isCancelled else { return stop() }

        // Live Capture: layer per-page phone Quality on top now that the Box/Folder tokens are final, and before merge
        // folds appliedTags into merged PDFs. The companion wire already carries only canonical Q tokens, with an
        // omitted field for Unrated.
        applyCaptureQualityTags(runConfig: runConfig)
        applyCaptureHistoricalDatesWithoutTagging(runConfig: runConfig)

        // Dual output: write each original image next to its PDF (same base + tags), before merge repoints
        // outputURLMap and before organization moves files. No-op unless the run exports originals.
        await exportOriginalImages(runConfig: runConfig)

        let mergeDocuments = migration != nil || lateRunOutputSettings(for: runConfig).mergeDocuments
        guard !Task.isCancelled else { return stop() }

        // Merge multi-page documents (before collection organization moves files).
        if mergeDocuments || catalogueRun?.facingSpreads != nil {
            await performDocumentMerging(files: files, outputDirectory: plan.outputDirectory, runConfig: runConfig,
                                         mergeDocuments: mergeDocuments)
        } else if linksPrintedNotes || linksPrintedNavigation {
            // Legacy Resume can read a new Merge Documents choice after deferring links on the saved outputs.
            await linkRegeneratedStandalones(excluding: [])
        }
        guard !Task.isCancelled else { return false }

        if monthlySpend == nil, activePendingBatch?.keepsPostOCRProgress == true {
            retirePaidBatchJournalIfPollCompleted()
        }
        cleanupTempFiles()
        return true
    }

    func freezeRetainedWindow(automaticCandidate: SavedAutomaticReview? = nil) async -> Bool {
        guard persistRetainedWindowSelection(.frozen, automaticCandidate: automaticCandidate) else { return false }
        for source in removedSourceURLs {
            outputURLMap[source] = nil
            forgetOutputWarnings(forSources: [source])
        }
        await materializeDeferredOutputs()
        return !Task.isCancelled
    }

    private func reviewManualCollectionNames(_ plan: PostOCRPlan, names: CollectionNameReview) async -> CollectionReviewAction {
        let files = plan.files
        guard jobs.map(\.sourceURL) == files else { return .stop }
        let classes: [DocumentClassification?] = jobs.map { job in
            removedSourceURLs.contains(job.sourceURL) ? nil : job.result?.classification
        }
        let activeIndices = files.indices.filter { !removedSourceURLs.contains(files[$0]) }
        return await reviewStagedCollectionNames(
            plan, classes: classes, activeIndices: activeIndices, names: names,
            resumingFrozenReview: windowBoundaryReview?.retainsTaggingReview == true
                && savedPostOCRProgress.fullSegmentationReview?.windowTaggingPhase == .frozen)
    }

    private func reviewRetainedWindowManualTags(
        _ plan: PostOCRPlan, mode: TaggingMode, review: WindowBoundaryReview
    ) async -> RetainedWindowAction {
        let text = plan.text
        @MainActor
        func reviewNames(_ names: CollectionNameReview) async -> CollectionReviewAction {
            await reviewManualCollectionNames(plan, names: names)
        }
        let accepted = await performManualTaggingPhase(
            mode: mode, provider: text.provider, model: text.model, thinkingLevel: text.thinkingLevel,
            apiKey: text.apiKey, outputDirectory: plan.outputDirectory,
            runConfig: plan.runConfig,
            reviewCollections: plan.enableCollectionSegmentation && plan.confirmCollectionIDs ? reviewNames : nil
        )
        if let rewind = review.rewind { return .reopen(rewind) }
        return accepted ? .accept : .stop
    }

    private func reviewRetainedWindowAutomaticTags(
        _ plan: PostOCRPlan, review: WindowBoundaryReview
    ) async -> RetainedWindowAction {
        let text = plan.text
        @MainActor
        func reviewNames(_ automatic: AutomaticReview) async -> CollectionReviewAction {
            await reviewAutomaticCollectionNames(plan, review: automatic)
        }
        let action = await performAutomaticTaggingWithReview(
            provider: text.provider, model: text.model, thinkingLevel: text.thinkingLevel,
            apiKey: text.apiKey, outputDirectory: plan.outputDirectory,
            files: plan.files, runConfig: plan.runConfig,
            resumingFrozenReview: savedPostOCRProgress.fullSegmentationReview?.windowTaggingPhase == .frozen,
            reviewCollections: plan.enableCollectionSegmentation && plan.confirmCollectionIDs ? reviewNames : nil
        )
        if let rewind = review.rewind { return .reopen(rewind) }
        guard case .confirm = action, let automaticReview, !Task.isCancelled,
              let selection = frozenAutomaticSelection(automaticReview) else { return .stop }
        installAutomaticClassifications(automaticReview)
        guard await freezeRetainedWindow(automaticCandidate: selection) else { return .stop }
        publishAutomaticTaggingCandidate(automaticReview, runConfig: plan.runConfig)
        return .accept
    }

    /// A consumed batch can keep its read-only working derivatives available while decisions are still reversible.
    private func hasPreparedPaidReviewOutputs(files: [URL], continuingDraft: Bool) -> Bool {
        guard activePendingRun == nil, activeBatch == nil, !batchPollInterrupted,
              let batch = activePendingBatch, batch.keepsPostOCRProgress, batch.resultsCollected == true,
              batch.fileURLs == files else { return false }
        return hasPreparedPrivateReviewOutputs(files: files, continuingDraft: continuingDraft)
    }

    private func hasPreparedPrivateReviewOutputs(files: [URL], continuingDraft: Bool = false) -> Bool {
        guard jobs.map(\.sourceURL) == files, !files.isEmpty,
              let run = catalogueRun, run.hasWorkingDirectory else { return false }
        let workingPath = run.workingRoot.resolvingSymlinksInPath().pathComponents
        guard continuingDraft || (savedTaggingProgress.isEmpty && savedPostOCRProgress.collectionReview == nil) else {
            return false
        }
        return jobs.allSatisfy { job in
            guard job.status == .succeeded, let pdf = outputURLMap[job.sourceURL], run.contains(pdf),
                  !OutputFileSafety.isSameFile(pdf, job.sourceURL),
                  let properties = try? pdf.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  properties.isRegularFile == true, properties.isSymbolicLink != true,
                  (properties.fileSize ?? 0) > 0 else { return false }
            let resolved = pdf.resolvingSymlinksInPath().pathComponents
            return resolved.count > workingPath.count && resolved.starts(with: workingPath)
        }
    }

    /// All readings and output reservations survive a rewind. Only the final accepted draft may reach disk.
    private func reviewHeldPagesAndAutomaticTags(_ plan: PostOCRPlan, review: EarlyPageReview,
                                                startsRotationReview: Bool) async -> Bool {
        let files = plan.files
        let originalJobs = jobs
        let originalRemoved = removedSourceURLs
        review.originalPages = (originalJobs, originalRemoved)
        review.showsWholeRun = plan.reviewWholeRun
        let saved = prepareSavedPageDraft(files: files, review: review, next: .automatic)
        defer {
            finishRetainedPageReview()
            if automaticReview?.history === review.history { automaticReview = nil }
        }
        var phase = saved?.collectionPhase ?? (review.showsWholeRun ? .pages : (startsRotationReview ? .rotation : .labels))
        var startsWithRotation = startsRotationReview && review.showsWholeRun
        @MainActor
        func reviewNames(_ automatic: AutomaticReview) async -> CollectionReviewAction {
            await reviewAutomaticCollectionNames(plan, review: automatic)
        }

        while !Task.isCancelled {
            jobs = review.originalPages?.jobs ?? originalJobs
            removedSourceURLs = originalRemoved
            collectionSegments = []
            if !review.showsWholeRun, phase == .pages { phase = .labels }
            if phase == .rotation || phase == .pages || phase == .labels {
                let showRotation = startsWithRotation
                startsWithRotation = false
                guard await waitForRetainedPageReview(phase, runConfig: plan.runConfig,
                                                      startsWithRotation: showRotation) else { return false }
            }
            installRetainedPageDecisions()
            rebuildSegments(files: files)

            switch await performAutomaticTaggingWithReview(
                provider: plan.text.provider, model: plan.text.model, thinkingLevel: plan.text.thinkingLevel,
                apiKey: plan.text.apiKey, outputDirectory: plan.outputDirectory,
                files: files, runConfig: plan.runConfig,
                resumingFrozenReview: phase == .frozenAutomatic,
                reviewCollections: plan.enableCollectionSegmentation && plan.confirmCollectionIDs ? reviewNames : nil
            ) {
            case .reopen(let target):
                phase = target
                continue
            case .stop, .reopenAutomatic, .reopenManual: return false
            case .confirm: break
            }

            guard let automatic = automaticReview, !Task.isCancelled else { return false }
            guard var pageSelection = savedPostOCRProgress.fullSegmentationReview else {
                stopAfterReviewSaveFailure()
                return false
            }
            pageSelection.collectionPhase = .frozenAutomatic
            guard let automaticSelection = frozenAutomaticSelection(automatic) else { return false }
            guard mutatePostOCRProgress(sources: files, requireSave: true, {
                $0.fullSegmentationReview = pageSelection
                $0.automaticReview = automaticSelection
            }) else {
                stopAfterReviewSaveFailure()
                return false
            }
            installAutomaticClassifications(automatic)
            for source in removedSourceURLs {
                outputURLMap[source] = nil
                forgetOutputWarnings(forSources: [source])
            }
            await materializeDeferredOutputs()
            guard !Task.isCancelled else { return false }
            publishAutomaticTaggingCandidate(automatic, runConfig: plan.runConfig)
            return true
        }
        return false
    }

    /// File the run (`finishCatalogueRun`), read its container labels, and say how it went. The one end of every
    /// Process Files route.
    func completeRun(_ c: RunCompletion) async {
        defer {
            detectedContainerLabels = nil
            containerLabelStageWarning = nil
            upfrontCollectionExtractions = [:]
            upfrontCollectionClusters = [:]
            stageProgress = nil
        }
        if let decisions = savedPostOCRProgress.boxFolderConfirmation?.reviewDecisions {
            activeRunHistory?.boxFolderReview = decisions.isEmpty ? nil : decisions
        }
        stageProgress = c.preOCRed ? nil : .init(.writingPDFs)
        guard let organizedMoves = await finishCatalogueRun(organizing: c.enableCollectionSegmentation,
                                                            preOCRed: c.preOCRed,
                                                            exportingImages: c.exportingImages,
                                                            stampsUnread: c.stampsUnread) else { return }
        stageProgress = nil
        if let request = pendingWindowGapRecord {
            pendingWindowGapRecord = nil
            Task.detached(priority: .utility) { ReviewCorrections.recordGaps(request) }
        }
        let containerProblem = await recordContainerLabels(   // W47.ct-processor-capture
            moves: organizedMoves, outputDirectory: c.outputDirectory, preOCRedInput: c.preOCRed)
        guard !Task.isCancelled else { return }
        if c.clearsPendingRun {
            activePendingRun = nil
            pendingRunInfo = nil
        }
        writeLogFile(outputDirectory: c.outputDirectory)
        isProcessing = false
        progress = 1.0   // completion summary
        let succeeded = jobs.filter { $0.status == .succeeded }.count
        recordRunHistory(succeeded: succeeded)
        statusMessage = runDoneMessage(succeeded: succeeded, failed: failedFiles.count)
        // W23.m5 / W23.h5-fu — say so when a written output went out untagged, or with a placeholder instead of the
        // scan. Both are silent failures otherwise: the file is there and looks processed, but tag search will not
        // find it / the scan is missing.
        statusMessage += Self.outputWarningSuffix(untagged: untaggedOutputs, placeholders: placeholderOutputs)
        statusMessage += Self.sourceTagReadWarningSuffix(sourceTagReadFailures)
        statusMessage += NoteLinkReport.warningSuffix(namedNoteLinkWarnings)
        statusMessage += Self.tableCSVSuffix(tableCSVFailures)   // W49.proc-table-csv-verify
        statusMessage += treeFallbackSuffix   // W47.ct-processor-intake
        statusMessage += catalogueFilingWarning
        if let note = containerLabelSpendNote { statusMessage += " " + note }   // W47.ct-label-cost
        if let containerProblem { statusMessage += " ⚠️ " + containerProblem }
        else if let stageWarning = containerLabelStageWarning { statusMessage += " ⚠️ " + stageWarning }
        if let spreadNotice = facingSpreadSkipNotice { statusMessage += " " + spreadNotice }
        if c.incrementalSkipped > 0 {
            statusMessage += " \(c.incrementalSkipped) already-processed skipped."
        }
        if c.enableTagging && !passSourceTags {
            statusMessage += Self.taggedSegmentsSuffix(segments: segments.count,
                                                       failures: unrecoveredTaggingFailureNames,
                                                       skipped: skippedTaggingSegmentCount)
            statusMessage += Self.taggingTextFallbackSuffix(taggingTextFallbackNames)
            if let checks = segmentationCheckSummary { statusMessage += " \(checks)."; segmentationCheckSummary = nil }
        }
        if passSourceTags && sourceTagReadFailures.isEmpty && untaggedOutputs.isEmpty {
            statusMessage += " Source tags copied."
        }
        if c.enableCollectionSegmentation && !collectionSegments.isEmpty {
            let count = collectionSegments.count
            statusMessage += " \(count) collection\(count == 1 ? "" : "s") organized."
        }
        completedRunFirstJobID = jobs.first?.id
        postCompletionNotification()
    }

    // MARK: - The one output write (W49.proc-unified-pipeline-2)

#if DEBUG
    /// Test hook called in `writeHeldOutputs` right before the generation match check (S-056).
    nonisolated(unsafe) static var deferredWritePassHook: (@MainActor (OCRProcessor) -> Void)?
#endif

    /// Write every output held back since OCR (`handleOCRResult`), once, with the page's settled rotation and class
    /// (its job's current reading), then the last tags a review aimed at it. Called after the reviews and before
    /// tagging; a no-op when nothing is held. A stopped run leaves the rest unwritten: their readings are in the
    /// journal, and its resume holds them back again.
    func materializeDeferredOutputs() async {
        defersOutputWrites = false
        // A Retry that lands during a pass is held again (`handleOCRResult`), so pass until nothing new is held.
        var passes = 0
        while !deferredOutputs.isEmpty, !Task.isCancelled, passes < 3 {
            passes += 1
            await writeHeldOutputs()
        }
        guard !Task.isCancelled else { return }
        // Backstop: an output still held now is never written, so nothing may point at it and its job must fail (S-056).
        let stillHeld = deferredOutputs
        deferredOutputs = [:]
        for (url, held) in stillHeld where outputURLMap[held.request.source] == url
            && !FileManager.default.fileExists(atPath: url.path) {
            let jobIndex = jobs.firstIndex { $0.sourceURL == held.request.source && outputURLMap[$0.sourceURL] == url }
            recordOutputWrite(OutputWriteOutcome(success: false), request: held.request, jobIndex: jobIndex)
        }
    }

    /// One pass of `materializeDeferredOutputs`.
    private func writeHeldOutputs() async {
        // In job order, each still mapped from its own source.
        var work: [(output: URL, jobID: OCRJob.ID)] = []
        for job in jobs where job.status != .removed {
            guard let output = outputURLMap[job.sourceURL], deferredOutputs[output]?.request.source == job.sourceURL
            else { continue }
            work.append((output, job.id))
        }
        // A held output no job maps any more (a page removed in a review) is never written.
        let wanted = Set(work.map(\.output))
        for url in deferredOutputs.keys where !wanted.contains(url) { deferredOutputs[url] = nil }
        guard !work.isEmpty else { return }
        // Each PDF prepares its image, assembles searchable text and writes the file.
        let stepsPerPDF = 3
        let totalSteps = work.count * stepsPerPDF
        stageProgress = .init(.writingPDFs, completed: 0, total: totalSteps)
        defer { stageProgress = nil }
        // For known multi-page outputs, resolve the note references once the segment is assembled.
        let mergeFiles = Set(outputMergeSegments(files: jobs.map(\.sourceURL),
                                                  mergeDocuments: lateRunOutputSettings(for: nil).mergeDocuments)
            .flatMap(\.pdfURLs))
        // The layer reads the page with Vision again. On full-size photos, parallel requests can
        // spend much longer waiting for Vision's neural-engine work than a single request at a time.
        for (index, entry) in work.enumerated() {
            guard !Task.isCancelled else { break }
            let completedBeforePDF = index * stepsPerPDF
            defer {
                if !Task.isCancelled {
                    stageProgress = .init(.writingPDFs, completed: completedBeforePDF + stepsPerPDF, total: totalSteps)
                }
            }
            guard let held = deferredOutputs[entry.output], let job = jobs.first(where: { $0.id == entry.jobID }),
                  job.status != .removed, outputURLMap[job.sourceURL] == entry.output else { continue }
            // Use the held reading and the rotation and class the reviews settled, as each write starts.
            var updated = held.request
            updated.deferNoteLinks = mergeFiles.contains(updated.source)
            if let current = job.result {
                updated.result = updated.result.with(classification: current.classification,
                                                    rotationDegrees: current.rotationDegrees)
            }
            let request = updated
            let file = "PDF \(index + 1) of \(work.count) · \(request.source.lastPathComponent)"
            statusMessage = "Preparing image for \(file)"
            // Deliver stages on the main actor in order, and wait for this writer even if Stop ends the stream.
            let (stages, updates) = AsyncStream<PDFGenerator.WriteStage>.makeStream()
            async let write = PDFGenerator.runWorker(priority: .utility) {
                defer { updates.finish() }
                return Self.writeOutput(request) { updates.yield($0) }
            }
            for await stage in stages {
                guard !Task.isCancelled, deferredOutputs[request.outputURL]?.generation == held.generation else { break }
                switch stage {
                case .buildingSearchableText:
                    stageProgress = .init(.writingPDFs, completed: completedBeforePDF + 1, total: totalSteps)
                    statusMessage = "Building searchable text for \(file)"
                case .writingFile:
                    stageProgress = .init(.writingPDFs, completed: completedBeforePDF + 2, total: totalSteps)
                    statusMessage = "Writing \(file)"
                }
            }
            let written = await write
            // Stopped mid-write: a failed write leaves the reading in the journal for resume.
            if Task.isCancelled && !written.success { break }
#if DEBUG
            Self.deferredWritePassHook?(self)
#endif
            // A newer reading was held meanwhile: the next pass writes it over this one.
            guard deferredOutputs[request.outputURL]?.generation == held.generation else { continue }
            let jobIndex = jobs.firstIndex { $0.sourceURL == request.source && outputURLMap[$0.sourceURL] == request.outputURL }
            recordOutputWrite(written, request: request, jobIndex: jobIndex)
            deferredOutputs[request.outputURL] = nil   // a failed write is not tried again
        }
    }

    /// A review turned a page whose output is held back: journal the turned reading now, so a Stop before the write
    /// and the resume after it (which shows no rotation review) still write the page as the user turned it.
    @discardableResult
    func journalHeldRotation(at index: Int) -> Bool {
        guard jobs.indices.contains(index), let rotation = jobs[index].result?.rotationDegrees, activePendingRun != nil,
              let output = outputURLMap[jobs[index].sourceURL], let held = deferredOutputs[output]?.request.result
        else { return true }
        // The held reading with only its rotation changed: a review rebuilds some fields it does not keep.
        var turned = held.with(classification: held.classification, rotationDegrees: rotation)
        turned.rotationUnsure = jobs[index].result?.rotationUnsure   // the user turned it: settled
        guard saveResultToPendingRun(index: index, result: turned, outputURL: output) else { return false }
        deferredOutputs[output]?.request.result = turned
        return true
    }

    // MARK: - Tagging progress (W49.proc-resume-tagging-progress, absorbed here)

    /// What identifies one segment's tagging answers: its pages, their text and kind, the neighbours' text its calls
    /// read (`context`: the tagging call's nearby segments and the dating route's neighbours) and the backend that
    /// answered. A resume whose segment differs in any of these asks again.
    nonisolated static func taggingProgressKey(segment: DocumentSegment, context: [String],
                                               provider: LLMProvider, model: LLMModel) -> String {
        var parts = ["v1", provider.rawValue, model.id, segment.isBox ? "box" : segment.isFolder ? "folder" : "doc"]
        parts += segment.pdfURLs.map { $0.standardizedFileURL.path }
        parts.append(segment.combinedText)
        parts.append("context")
        parts += context
        let digest = SHA256.hash(data: Data(parts.joined(separator: "\u{0}").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
