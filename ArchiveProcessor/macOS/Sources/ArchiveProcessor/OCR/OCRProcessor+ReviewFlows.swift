import Foundation
import UserNotifications
import os
import VisionOCRKit

extension OCRProcessor {
    var visibleDocumentReviewIndices: [Int] {
        let indices = documentReviewItems.indices
        guard reviewRotationOnly, let selected = rotationReviewFileIndices else { return Array(indices) }
        return indices.filter { selected.contains(documentReviewItems[$0].fileIndex) }
    }

    /// W37.dual-date — the enclosure-proposal BASELINE for `files` (aligned with `jobs` by index): the
    /// segmentation the OCR model's own classifications imply, over ALL files (nothing removed), reduced
    /// to each proposal's exact cover-page sequence. Every rebuild passes it as `expectedCoverPages`, so a
    /// relation never survives a removal, insertion or boundary change around its cover.
    func enclosureBaseline(files: [URL]) -> [URL: [URL]] {
        let modelClasses: [DocumentClassification?] = files.indices.map {
            $0 < jobs.count ? jobs[$0].result?.ocrClassification : nil
        }
        let flags = files.indices.map { $0 < jobs.count && jobs[$0].result?.ocrEnclosure == true }
        let baseline = DocumentSegmenter().segment(files: files, classifications: modelClasses,
                                                   texts: [], enclosureFlags: flags,
                                                   folderStarts: treeFolderStarts(in: files))
        return DocumentSegmenter.coverPageSequences(baseline)
    }
    /// Rebuild `segments` from current job classifications, excluding user-removed files.
    func rebuildSegments(files: [URL]) {
        segments = currentSegments(files: files)
    }
    /// The segmentation `rebuildSegments` would assign, without assigning it (W37 reconcile reuses it).
    /// `reviewing` previews the open document review instead: its rows' classes and removals stand in for the
    /// jobs' until the review is confirmed (W49.proc-s047-cover-select).
    func currentSegments(files: [URL], reviewing items: [DocumentReviewItem]? = nil,
                         originalPages: (jobs: [OCRJob], removed: Set<URL>)? = nil) -> [DocumentSegment] {
        var rowByIndex: [Int: DocumentReviewItem] = [:]
        for item in items ?? [] { rowByIndex[item.fileIndex] = item }
        let jobs = originalPages?.jobs ?? self.jobs
        var removed = originalPages?.removed ?? removedSourceURLs
        for item in items ?? [] where item.markedForRemoval { removed.insert(item.fileURL) }
        let segmenter = DocumentSegmenter()
        var activeFiles: [URL] = []
        var classifications: [DocumentClassification?] = []
        var texts: [String] = []
        var enclosureFlags: [Bool] = []
        let originalFolderStarts = treeFolderStarts(in: files, excluding: removed)
        var activeFolderStarts = Set<Int>()
        for (i, url) in files.enumerated() {
            if removed.contains(url) { continue }
            if originalFolderStarts.contains(i) { activeFolderStarts.insert(activeFiles.count) }
            activeFiles.append(url)
            let result = i < jobs.count ? jobs[i].result : nil
            let classification = rowByIndex[i].map(\.classification) ?? result?.classification
            classifications.append(classification)
            texts.append(result?.text ?? "")
            // W37: the model judged "enclosure of the PREVIOUS page's letter". If that previous page was
            // removed, the unit now in front of it is not what the model saw — drop the proposal rather
            // than carry it across the gap. A review row that changes the page's class drops its flag, as
            // `OCRResult.with(classification:)` will once the review is applied.
            let previousRemoved = i > 0 && removed.contains(files[i - 1])
            enclosureFlags.append(!previousRemoved && result?.enclosure == true
                                  && classification == result?.classification)
        }
        return segmenter.segment(files: activeFiles, classifications: classifications, texts: texts,
                                 enclosureFlags: enclosureFlags,
                                 expectedCoverPages: enclosureBaseline(files: files),
                                 chosenCovers: effectiveEnclosureCovers.filter { !$0.value.isEmpty },
                                 folderStarts: activeFolderStarts)
    }
    /// W49.proc-s047-cover-select (owner call 33) — the covers named in document review so far, enclosure
    /// first-page path → cover first-page path, with "" for a choice left blank. A resume seeds
    /// `enclosureCoverChoices` from its manifest; a manifest's own choices still count beneath them.
    var effectiveEnclosureCovers: [String: String] {
        if windowBoundaryReview?.retainsTaggingReview == true { return enclosureCoverChoices }
        return (activePendingRun?.enclosureCovers ?? activePendingBatch?.enclosureCovers ?? [:])
            .merging(enclosureCoverChoices) { $1 }
    }
    /// One enclosure the open document review can name a cover for: the enclosure's first page, and the
    /// first page of each document in its collection before it (oldest first).
    struct EnclosureCoverOptions {
        let enclosurePath: String
        let covers: [(path: String, name: String)]
    }
    /// The enclosures in the open whole-run document review whose OCR-proposed cover no longer stands,
    /// keyed by the review row of each enclosure's first page. Empty outside that review.
    func enclosureCoverOptions() -> [Int: EnclosureCoverOptions] {
        // Only a page the OCR marked can lose a proposal: most runs skip the preview entirely.
        guard !documentReviewFiles.isEmpty, jobs.contains(where: { $0.result?.ocrEnclosure == true }) else { return [:] }
        let files = documentReviewFiles
        var indexByPath: [String: Int] = [:]
        for (i, url) in files.enumerated() { indexByPath[url.path] = i }
        let originalPages = earlyPageReview?.originalPages ?? windowBoundaryReview?.boundaryPages
        let preview = currentSegments(files: files, reviewing: documentReviewItems, originalPages: originalPages)
        var out: [Int: EnclosureCoverOptions] = [:]
        for seg in preview where !seg.coverCandidates.isEmpty {
            guard let start = seg.pdfURLs.first, let row = indexByPath[start.path] else { continue }
            let covers = seg.coverCandidates.compactMap { c -> (path: String, name: String)? in
                guard let first = preview[c].pdfURLs.first else { return nil }
                let count = preview[c].pdfURLs.count
                return (first.path, first.lastPathComponent + (count == 1 ? "" : " (\(count) pages)"))
            }
            out[row] = EnclosureCoverOptions(enclosurePath: start.path, covers: covers)
        }
        return out
    }
    /// The cover chosen for an enclosure in review, "" when none is chosen.
    func enclosureCover(for enclosurePath: String) -> String {
        effectiveEnclosureCovers[enclosurePath] ?? ""
    }
    /// Record a review row's cover choice; "" leaves the enclosure without a cover (and without Sent With).
    func setEnclosureCover(_ coverPath: String, for enclosurePath: String) {
        enclosureCoverChoices[enclosurePath] = coverPath
    }
    /// Apply Live-Capture group boundaries/types to job classifications, so segmentation uses
    /// the phone's grouping instead of the LLM. Boundaries → documentStart/continuation;
    /// box/folder types → the corresponding label classification.
    func applyPreGroupedClassifications(files: [URL]) {
        for i in files.indices where i < jobs.count {
            let type = i < preGroupedTypes.count ? preGroupedTypes[i] : .document
            let isStart = i < preGroupedBoundaries.count ? preGroupedBoundaries[i] : true
            let cls = type.classification(isStart: isStart)
            jobs[i].phoneGroupType = type
            jobs[i].classification = cls
            if let r = jobs[i].result {
                jobs[i].result = r.with(classification: cls, rotationDegrees: r.rotationDegrees)
            }
        }
    }
    func performCollectionSegmentation(
        files: [URL],
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        outputDirectory: URL,
        confirmBeforeOrganizing: Bool = false,
        reviewDocumentSegmentation: Bool = false,
        runConfig: SessionProcessingConfig? = nil
    ) async {
        let classifications = jobs.map { $0.result?.classification }
        let texts = jobs.map { $0.result?.text ?? "" }
        collectionSegments = await proposeCollections(files: files, classifications: classifications, texts: texts,
                                                      provider: provider, model: model, thinkingLevel: thinkingLevel,
                                                      apiKey: apiKey)

        guard !collectionSegments.isEmpty, !Task.isCancelled else { return }

        // If confirmation is requested, build review items and wait for user (unless a resumed run already confirmed them).
        if confirmBeforeOrganizing {
            let hasBoxes = classifications.contains(where: { $0 == .boxLabel })
            let filePaths = files.map { $0.standardizedFileURL.path }
            buildReviewItems(files: files, classifications: classifications)
            if !hasBoxes {
                noBoxCollectionName = collectionSegments.first?.collectionName ?? "Uncategorized"
            }

            if let savedReview = savedPostOCRProgress.collectionReview,
               savedReview.filePaths == filePaths,
               savedReview.hasBoxes == hasBoxes {
                if !hasBoxes {
                    noBoxCollectionName = savedReview.noBoxCollectionName ?? noBoxCollectionName
                    collectionSegments = [CollectionSegment(collectionName: noBoxCollectionName, fileURLs: files)]
                } else {
                    for idx in collectionReviewItems.indices {
                        let path = collectionReviewItems[idx].fileURL.standardizedFileURL.path
                        if let cls = savedReview.boxClassifications[path] {
                            collectionReviewItems[idx].classification = cls
                        }
                        if let name = savedReview.boxCollectionNames[path] {
                            collectionReviewItems[idx].collectionName = name
                        }
                    }
                    applyReviewEdits(files: files, runConfig: runConfig)
                }
            } else {
                guard case .confirm = await waitForCollectionReview(), !Task.isCancelled else { return }

                if !hasBoxes {
                    collectionSegments = [CollectionSegment(collectionName: noBoxCollectionName, fileURLs: files)]
                } else {
                    // Apply user edits: rebuild collectionSegments from reviewItems
                    applyReviewEdits(files: files, runConfig: runConfig)
                }
                var boxClassifications: [String: DocumentClassification] = [:]
                var boxCollectionNames: [String: String] = [:]
                for item in collectionReviewItems {
                    let path = item.fileURL.standardizedFileURL.path
                    if let cls = item.classification { boxClassifications[path] = cls }
                    boxCollectionNames[path] = item.collectionName
                }
                persistCollectionReview(
                    SavedCollectionReview(
                        filePaths: filePaths,
                        hasBoxes: hasBoxes,
                        noBoxCollectionName: hasBoxes ? nil : noBoxCollectionName,
                        boxClassifications: boxClassifications,
                        boxCollectionNames: boxCollectionNames
                    ),
                    sources: files
                )
            }
        }

        guard !collectionSegments.isEmpty, !Task.isCancelled else { return }

        // Document segmentation review: present per-collection dialogs sequentially
        if reviewDocumentSegmentation {
            await performDocumentSegmentationReview(
                files: files, outputDirectory: outputDirectory, runConfig: runConfig)
            guard !Task.isCancelled else { return }
        }

    }

    /// Collection names depend on the box photos and their text, so boundary and tag edits can reuse them.
    /// Run the local text calls before opening review. Any newly selected boxes still go through the same stage.
    func prefetchLocalCollectionNames(_ plan: PostOCRPlan) async {
        guard plan.runConfig.textGateway?.isLocalModel == true,
              savedPostOCRProgress.collectionReview == nil else { return }
        let active = jobs.filter { !removedSourceURLs.contains($0.sourceURL) }
        let classes = active.map { $0.result?.classification }
        guard classes.contains(.boxLabel) else { return }
        _ = await proposeCollections(files: active.map(\.sourceURL), classifications: classes,
                                     texts: active.map { $0.result?.text ?? "" },
                                     provider: plan.text.provider, model: plan.text.model,
                                     thinkingLevel: plan.text.thinkingLevel, apiKey: plan.text.apiKey,
                                     prefetching: true)
    }

    private func proposeCollections(files: [URL], classifications: [DocumentClassification?], texts: [String],
                                    provider: LLMProvider, model: LLMModel, thinkingLevel: ThinkingLevel?,
                                    apiKey: String, prefetching: Bool = false) async -> [CollectionSegment] {
        statusMessage = "Identifying collections from box labels…"
        let saved = savedPostOCRProgress
        defer { stageProgress = nil }
        return await CollectionSegmenter().segment(
            files: files, classifications: classifications, texts: texts, provider: provider, model: model,
            thinkingLevel: thinkingLevel, apiKey: apiKey, gatewayConfig: currentGateway, localAgent: currentLocalAgent,
            labelReadings: detectedContainerLabels ?? [:],
            savedExtractions: (saved.collectionExtractions ?? [:]).merging(upfrontCollectionExtractions) { _, new in new },
            savedClusters: (saved.collectionClusters ?? [:]).merging(upfrontCollectionClusters) { _, new in new },
            onExtraction: { [weak self] key, name in
                if prefetching { self?.upfrontCollectionExtractions[key] = name }
                self?.persistCollectionExtraction(name, key: key, sources: files)
            },
            onCluster: { [weak self] key, map in
                if prefetching { self?.upfrontCollectionClusters[key] = map }
                self?.persistCollectionCluster(map, key: key, sources: files)
            },
            onProgress: { [weak self] completed, total in
                self?.stageProgress = .init(.namingCollections, completed: completed, total: total)
            },
            onStatus: { [weak self] message in self?.statusMessage = message }
        )
    }

    private func waitForCollectionReview() async -> CollectionReviewAction {
        statusMessage = "Review collection names before proceeding."
        awaitingCollectionConfirmation = true
        return await withCheckedContinuation { collectionConfirmationContinuation = $0 }
    }

    /// No tagging has no intervening review or output write. Keep the page and label drafts until names settle.
    func reviewPagesAndCollectionNames(_ plan: PostOCRPlan, review: EarlyPageReview,
                                       startsRotationReview: Bool) async -> Bool {
        let files = plan.files
        let names = CollectionNameReview(history: review.history)
        review.collectionNames = names
        let saved = prepareSavedPageDraft(files: files, review: review, next: .collections)
        defer { finishRetainedPageReview() }

        var phase = saved?.collectionPhase ?? .pages
        var startsWithRotation = startsRotationReview
        while !Task.isCancelled {
            if phase != .collections {
                let showRotation = startsWithRotation
                startsWithRotation = false
                guard await waitForRetainedPageReview(phase, runConfig: plan.runConfig,
                                                      startsWithRotation: showRotation) else { return false }
            }

            let classes = retainedPageClassifications()
            let activeIndices = documentReviewItems.indices.filter { !documentReviewItems[$0].markedForRemoval }
            switch await reviewStagedCollectionNames(plan, classes: classes, activeIndices: activeIndices, names: names) {
            case .reopen(let prior):
                phase = prior
                continue
            case .stop, .reopenAutomatic, .reopenManual: return false
            case .confirm: break
            }

            // Filing uses a private working copy. Detach excluded mappings and let normal run cleanup retire the
            // working files. A Stop before filing can still reconstruct the exact input-to-output associations.
            installRetainedPageDecisions()
            for source in removedSourceURLs {
                outputURLMap[source] = nil
                forgetOutputWarnings(forSources: [source])
            }
            rebuildSegments(files: files)
            return true
        }
        return false
    }

    func prepareSavedPageDraft(files: [URL], review: EarlyPageReview,
                               next: CollectionPageReviewPhase) -> SavedFullSegmentationReview? {
        let filePaths = files.map { $0.standardizedFileURL.path }
        let saved = savedPostOCRProgress.fullSegmentationReview.flatMap { $0.filePaths == filePaths ? $0 : nil }
        let removed = Set(saved?.removedPaths ?? [])
        review.nextReview = next
        documentReviewFiles = files
        if let saved { enclosureCoverChoices = saved.enclosureCovers }
        documentReviewItems = files.enumerated().map { index, url in
            let path = filePaths[index]
            let result = jobs.indices.contains(index) ? jobs[index].result : nil
            return DocumentReviewItem(fileIndex: index, fileName: url.lastPathComponent, fileURL: url,
                                      classification: saved?.classifications[path] ?? result?.classification,
                                      rotationDegrees: result?.rotationDegrees ?? 0,
                                      markedForRemoval: removed.contains(path))
        }
        let restoredLabels = saved.flatMap { _ in savedPostOCRProgress.boxFolderConfirmation }
        refreshDraftLabelItems(restored: restoredLabels)

        return saved
    }

    func waitForRetainedPageReview(_ requestedPhase: CollectionPageReviewPhase, runConfig: SessionProcessingConfig,
                                   startsWithRotation: Bool = false) async -> Bool {
        let hasRotationPages = rotationReviewFileIndices?.isEmpty != true
        let opensRotation = hasRotationPages && (startsWithRotation || requestedPhase == .rotation)
        let phase = requestedPhase == .rotation && !opensRotation
            ? (earlyPageReview?.showsWholeRun == false ? .labels : .pages) : requestedPhase
        if opensRotation, pendingRotationReviewBaseline == nil { rememberRotationBaseline() }
        if earlyPageReview?.showsWholeRun == false {
            if phase == .labels, boxFolderConfirmItems.isEmpty {
                return persistDraftPageReview(confirmedLabels: [], collectionPhase: earlyPageReview?.nextReview)
            }
            guard persistDraftPageReview(confirmedLabels: boxFolderConfirmItems, collectionPhase: phase) else {
                return false
            }
        }
        await withCheckedContinuation { continuation in
            documentReviewContinuation = continuation
            if opensRotation {
                prepareRotationReview()
            } else if phase == .labels, !boxFolderConfirmItems.isEmpty {
                awaitingBoxFolderConfirmation = true
                statusMessage = "Confirm box and folder identifications."
            } else {
                prepareFullSegmentationReview(files: documentReviewFiles, runConfig: runConfig)
            }
        }
        return !Task.isCancelled
    }

    func finishRetainedPageReview() {
        documentReviewFiles = []
        pendingRotationReviewBaseline = nil
        reviewRotationOnly = false
    }

    func prepareRetainedWindowSkim(files: [URL], saved: SavedFullSegmentationReview?, preserveRows: Bool) {
        documentReviewFiles = files
        enclosureCoverChoices = saved?.enclosureCovers ?? [:]
        let removed = Set(saved?.removedPaths ?? [])
        if preserveRows {
            for index in documentReviewItems.indices {
                documentReviewItems[index].classification = jobs[index].result?.classification
                documentReviewItems[index].markedForRemoval = false
            }
            return
        }
        documentReviewItems = files.enumerated().map { index, source in
            let path = source.standardizedFileURL.path
            let result = jobs[index].result
            return DocumentReviewItem(fileIndex: index, fileName: source.lastPathComponent, fileURL: source,
                                      classification: saved?.classifications[path] ?? result?.classification,
                                      rotationDegrees: result?.rotationDegrees ?? 0,
                                      markedForRemoval: removed.contains(path))
        }
    }

    private func labelProposal(for source: URL, classification: DocumentClassification) -> BoxFolderLabelProposal {
        let detection = detectedContainerLabels?[source.standardizedFileURL.path]
        let confidence = detection?.classification == classification ? detection?.confidence : nil
        return BoxFolderLabelProposal(classification: classification, confidence: confidence ?? .init())
    }

    private func labelReviewDecisions(_ items: [DocumentReviewItem]) -> [BoxFolderReviewDecision] {
        items.compactMap { item in
            guard let proposal = item.labelProposal else { return nil }
            return BoxFolderReviewDecision(fileIndex: item.fileIndex, section: proposal.confidence.section,
                                          confidence: proposal.confidence, proposed: proposal.classification,
                                          final: item.classification ?? .documentStart)
        }
    }

    func prepareRetainedWindowLabels(files: [URL], saved: SavedBoxFolderConfirmation?) -> Bool {
        boxFolderConfirmItems = files.enumerated().compactMap { index, source in
            guard jobs.indices.contains(index), !removedSourceURLs.contains(source),
                  let result = jobs[index].result, let classification = result.classification,
                  classification == .boxLabel || classification == .folderLabel else { return nil }
            return DocumentReviewItem(fileIndex: index, fileName: source.lastPathComponent, fileURL: source,
                                      classification: classification, rotationDegrees: result.rotationDegrees,
                                      labelProposal: labelProposal(for: source, classification: classification))
        }
        let paths = boxFolderConfirmItems.map { $0.fileURL.standardizedFileURL.path }
        if let saved {
            guard saved.itemPaths == paths else { return false }
            for (index, path) in paths.enumerated() {
                if let classification = saved.classifications[path] {
                    boxFolderConfirmItems[index].classification = classification
                }
            }
            return true
        }
        return paths.isEmpty
    }

    func waitForRetainedWindowLabels() async {
        await withCheckedContinuation { continuation in
            boxFolderConfirmContinuation = continuation
            statusMessage = "Confirm box and folder identifications."
            awaitingBoxFolderConfirmation = true
        }
    }

    /// Use the labels only as candidate classes. The working PDFs and tags are untouched.
    func installRetainedWindowLabels() -> Bool {
        for item in boxFolderConfirmItems {
            guard jobs.indices.contains(item.fileIndex), jobs[item.fileIndex].sourceURL == item.fileURL else {
                stopAfterFrozenReviewMismatch()
                return false
            }
            let index = item.fileIndex
            let classification = item.classification ?? .documentStart
            jobs[index].classification = classification
            if let result = jobs[index].result {
                jobs[index].result = result.with(classification: classification, rotationDegrees: result.rotationDegrees)
            }
        }
        return true
    }

    func setRetainedWindowLabel(_ item: DocumentReviewItem) -> Bool {
        guard let review = windowBoundaryReview, review.retainsTaggingReview,
              let index = boxFolderConfirmItems.firstIndex(where: {
                  $0.id == item.id && $0.fileURL == item.fileURL
              }), boxFolderConfirmItems[index] != item else { return false }
        let fromSkim = review.history.isReplaying && documentReviewContinuation != nil
            && (awaitingFlaggedReview || awaitingDocumentReview)
        let fromTags = isReplayingFromWindowTagging
        guard awaitingBoxFolderConfirmation || fromSkim || fromTags else { return false }
        let previous = boxFolderConfirmItems[index]
        boxFolderConfirmItems[index] = item
        guard persistRetainedWindowSelection(.labels) else {
            boxFolderConfirmItems[index] = previous
            return false
        }
        if fromSkim {
            review.rewind = .labels
            awaitingFlaggedReview = false
            closeDocumentReview()
        } else if fromTags {
            requestRetainedWindowRewind(.labels)
        }
        return true
    }

    func waitForWindowSkim(runConfig: SessionProcessingConfig?, opensFlags: Bool) async {
        await withCheckedContinuation { continuation in
            documentReviewContinuation = continuation
            prepareFullSegmentationReview(files: documentReviewFiles, runConfig: runConfig, showsDocumentClasses: true)
            if opensFlags {
                awaitingDocumentReview = false
                awaitingFlaggedReview = true
                statusMessage = "Check the flagged boundaries."
            }
        }
    }

    func retainedWindowSelection(_ phase: WindowTaggingReviewPhase) -> SavedFullSegmentationReview? {
        guard let review = windowBoundaryReview, let original = review.retainedPages else { return nil }
        let usesSkim = phase != .labels && phase != .flags
        let rows = usesSkim ? documentReviewItems : []
        let paths = original.jobs.map { $0.sourceURL.standardizedFileURL.path }
        let classes = Dictionary(uniqueKeysWithValues: rows.compactMap { row in
            row.classification.map { (row.fileURL.standardizedFileURL.path, $0) }
        })
        return SavedFullSegmentationReview(
            filePaths: paths, classifications: classes,
            removedPaths: rows.filter(\.markedForRemoval).map { $0.fileURL.standardizedFileURL.path },
            enclosureCovers: usesSkim ? enclosureCoverChoices : [:], windowTaggingPhase: phase,
            windowFlaggedProposals: review.answeredProposals
        )
    }

    func persistRetainedWindowSelection(_ phase: WindowTaggingReviewPhase,
                                         automaticCandidate: SavedAutomaticReview? = nil) -> Bool {
        guard let selection = retainedWindowSelection(phase) else { return false }
        let labels = SavedBoxFolderConfirmation(
            itemPaths: boxFolderConfirmItems.map { $0.fileURL.standardizedFileURL.path },
            classifications: Dictionary(uniqueKeysWithValues: boxFolderConfirmItems.compactMap { row in
                row.classification.map { (row.fileURL.standardizedFileURL.path, $0) }
            }),
            reviewDecisions: labelReviewDecisions(boxFolderConfirmItems)
        )
        return persistWindowSegmentationProgress(retainedSelection: selection, automaticCandidate: automaticCandidate,
                                                retainedLabels: labels)
    }

    var isReplayingFromWindowTagging: Bool {
        guard let window = windowBoundaryReview, window.retainsTaggingReview, window.history.isReplaying else {
            return false
        }
        return awaitingManualTagging || awaitingCollectionConfirmation || awaitingFinalReview
    }

    func requestRetainedWindowRewind(_ phase: WindowTaggingReviewPhase) {
        guard let review = windowBoundaryReview else { return }
        review.rewind = phase
        if awaitingManualTagging {
            finishManualTagging()
        } else if awaitingCollectionConfirmation {
            closeCollectionReview(.reopen(.pages))
        } else if awaitingFinalReview {
            closeFinalReview(.reopen(.pages))
        } else if awaitingBoxFolderConfirmation, boxFolderConfirmContinuation != nil {
            confirmBoxFolderReview()
        } else if documentReviewContinuation != nil, awaitingDocumentReview || awaitingFlaggedReview {
            awaitingFlaggedReview = false
            closeDocumentReview()
        }
    }

    func canReplayManualWindowCandidate() -> Bool {
        guard awaitingDocumentReview, let window = windowBoundaryReview, window.retainsTaggingReview,
              window.history.isReplaying, let topology = window.manualTopology else { return false }
        let preview = currentSegments(files: documentReviewFiles, reviewing: documentReviewItems,
                                      originalPages: window.boundaryPages)
        return WindowManualTopology(preview) == topology
    }

    func retainedPageClassifications() -> [DocumentClassification?] {
        let labels = Dictionary(uniqueKeysWithValues: boxFolderConfirmItems.map { ($0.id, $0.classification) })
        return documentReviewItems.map { item in
            item.markedForRemoval ? nil : (labels[item.id] ?? item.classification)
        }
    }

    /// A later action can be redone from page review only against the same page draft it originally used.
    func reopenAutomaticReviewFromPages(_ candidate: SavedAutomaticReview) -> Bool {
        if let window = windowBoundaryReview, window.retainsTaggingReview {
            guard documentReviewContinuation != nil, let baseline = window.boundaryPages else { return false }
            if awaitingFlaggedReview, !returnToWindowSkim() { return false }
            let proposed = currentSegments(files: documentReviewFiles, reviewing: documentReviewItems, originalPages: baseline)
            let classes = documentReviewItems.indices.map { index -> DocumentClassification? in
                let row = documentReviewItems[index]
                return row.markedForRemoval ? baseline.jobs[index].result?.classification : row.classification
            }
            let input = Self.automaticReviewInputs(files: documentReviewFiles, segments: proposed,
                                                   classes: classes, includeCovers: true,
                                                   rotations: documentReviewItems.map(\.rotationDegrees))
            guard candidate.hasSameInputs(as: input),
                  persistRetainedWindowSelection(.tagging, automaticCandidate: candidate) else { return false }
            closeDocumentReview()
            return true
        }
        guard documentReviewContinuation != nil, earlyPageReview?.nextReview == .automatic,
              let originalPages = earlyPageReview?.originalPages else { return false }
        if awaitingDocumentReview { refreshDraftLabelItems() }
        let classes = retainedPageClassifications()
        let rows = documentReviewItems.indices.map { i in
            var row = documentReviewItems[i]
            if !row.markedForRemoval { row.classification = classes[i] }
            return row
        }
        let proposedSegments = currentSegments(files: documentReviewFiles, reviewing: rows, originalPages: originalPages)
        let proposedClasses = rows.indices.map { i in
            let baseline = originalPages.jobs[i]
            return rows[i].markedForRemoval ? (baseline.result?.classification ?? baseline.classification) : classes[i]
        }
        let input = Self.automaticReviewInputs(files: documentReviewFiles, segments: proposedSegments,
                                               classes: proposedClasses, includeCovers: true,
                                               rotations: rows.map(\.rotationDegrees))
        guard candidate.hasSameInputs(as: input),
              persistDraftPageReview(confirmedLabels: boxFolderConfirmItems, collectionPhase: .automatic,
                                     automaticCandidate: candidate) else { return false }
        awaitingBoxFolderConfirmation = false
        if earlyPageReview?.showsWholeRun == false { reviewRotationOnly = false }
        closeDocumentReview()
        return true
    }

    /// Install a review preview while keeping readings and reservations available until filing.
    func installRetainedPageDecisions() {
        enclosureCoverChoices = confirmedReviewCovers()
        let classes = retainedPageClassifications()
        for item in documentReviewItems where jobs.indices.contains(item.fileIndex) {
            let index = item.fileIndex
            if item.markedForRemoval {
                removedSourceURLs.insert(item.fileURL)
                jobs[index].status = .removed
            } else {
                let classification = classes[index]
                jobs[index].classification = classification
                if let result = jobs[index].result {
                    jobs[index].result = result.with(classification: classification,
                                                     rotationDegrees: result.rotationDegrees)
                }
            }
        }
    }

    /// Collection proposals always describe the active candidate. Assign names without changing page classes or files.
    func reviewStagedCollectionNames(_ plan: PostOCRPlan, classes: [DocumentClassification?], activeIndices: [Int],
                                     names: CollectionNameReview,
                                     resumingFrozenReview: Bool = false) async -> CollectionReviewAction {
        let files = plan.files
        let activeFiles = activeIndices.map { files[$0] }
        if resumingFrozenReview {
            collectionSegments = []
            guard !activeFiles.isEmpty else { return .confirm }
            let activePaths = activeFiles.map { $0.standardizedFileURL.path }
            let boxPaths = activeIndices.filter { classes[$0] == .boxLabel }.map { files[$0].standardizedFileURL.path }
            guard let saved = savedPostOCRProgress.collectionReview, let proposal = saved.proposal,
                  saved.filePaths == activePaths, proposal.sourcePaths == activePaths,
                  proposal.boxPaths == boxPaths, saved.hasBoxes == !boxPaths.isEmpty,
                  Set(saved.boxCollectionNames.keys) == Set(boxPaths),
                  saved.boxCollectionNames.values.allSatisfy({ CollectionSegmenter.isFilingName($0) }),
                  saved.hasBoxes || saved.noBoxCollectionName.map({ CollectionSegmenter.isFilingName($0) }) == true else {
                stopAfterFrozenReviewMismatch()
                return .stop
            }
            names.proposal = proposal
            buildReviewItems(files: files, classifications: classes)
            loadSavedCollectionNames(saved)
            assignReviewedCollections(files: files, activeIndices: activeIndices)
            return .confirm
        }
        let activeClasses = activeIndices.map { classes[$0] }
        let texts = activeIndices.map { index in jobs.indices.contains(index) ? jobs[index].result?.text ?? "" : "" }
        let input = CollectionNameReview.Candidate(
            sources: activeFiles.map(\.standardizedFileURL),
            boxes: activeFiles.indices.compactMap { i in
                guard activeClasses[i] == .boxLabel else { return nil }
                return .init(source: activeFiles[i].standardizedFileURL, labelText: String(texts[i].prefix(2000)))
            }
        )
        if let cached = names.proposals[input] {
            collectionSegments = cached
        } else {
            let proposals = await proposeCollections(
                files: activeFiles, classifications: activeClasses, texts: texts,
                provider: plan.text.provider, model: plan.text.model, thinkingLevel: plan.text.thinkingLevel,
                apiKey: plan.text.apiKey
            )
            guard !Task.isCancelled, !stopIfMonthlyReadDeclined() else { return .stop }
            names.proposals[input] = proposals
            collectionSegments = proposals
        }
        buildReviewItems(files: files, classifications: classes)
        noBoxCollectionName = collectionSegments.first?.collectionName ?? "Uncategorized"
        let proposal = CollectionReviewProposal(
            sourcePaths: activeFiles.map { $0.standardizedFileURL.path },
            boxPaths: collectionReviewItems.map { $0.fileURL.standardizedFileURL.path },
            groups: collectionSegments.map {
                .init(name: $0.collectionName, paths: $0.fileURLs.map { $0.standardizedFileURL.path })
            }
        )
        names.proposal = proposal
        let savedNames = savedPostOCRProgress.collectionReview
        if savedNames?.proposal == proposal, let savedNames {
            loadSavedCollectionNames(savedNames)
        } else if !activeFiles.isEmpty {
            if let replay = names.replayedName, replay.proposal == proposal {
                applyCollectionReviewName(replay.name, for: replay.source)
            }
            names.replayedName = nil
            let action = await waitForCollectionReview()
            guard case .confirm = action else { return action }
            guard !Task.isCancelled else { return .stop }
            let selectedNames = Dictionary(collectionReviewItems.map {
                ($0.fileURL.standardizedFileURL.path, $0.collectionName)
            }, uniquingKeysWith: { _, latest in latest })
            let selection = SavedCollectionReview(filePaths: proposal.sourcePaths, hasBoxes: !selectedNames.isEmpty,
                                                  noBoxCollectionName: selectedNames.isEmpty ? noBoxCollectionName : nil,
                                                  boxClassifications: [:], boxCollectionNames: selectedNames,
                                                  proposal: proposal)
            guard mutatePostOCRProgress(sources: files, requireSave: true, { $0.collectionReview = selection }) else {
                stopAfterReviewSaveFailure()
                return .stop
            }
        }

        assignReviewedCollections(files: files, activeIndices: activeIndices)
        return .confirm
    }

    private func loadSavedCollectionNames(_ saved: SavedCollectionReview) {
        noBoxCollectionName = saved.noBoxCollectionName ?? noBoxCollectionName
        for index in collectionReviewItems.indices {
            let path = collectionReviewItems[index].fileURL.standardizedFileURL.path
            if let name = saved.boxCollectionNames[path] { collectionReviewItems[index].collectionName = name }
        }
    }

    private func assignReviewedCollections(files: [URL], activeIndices: [Int]) {
        let namesByIndex = Dictionary(uniqueKeysWithValues: collectionReviewItems.map { ($0.fileIndex, $0.collectionName) })
        var current = collectionReviewItems.first?.collectionName ?? noBoxCollectionName
        var order: [String] = []
        var assignments: [String: [URL]] = [:]
        for i in activeIndices {
            if let name = namesByIndex[i] { current = name }
            if assignments[current] == nil { order.append(current) }
            assignments[current, default: []].append(files[i])
        }
        collectionSegments = order.map { CollectionSegment(collectionName: $0, fileURLs: assignments[$0] ?? []) }
    }

    var collectionNameReview: CollectionNameReview? {
        earlyPageReview?.collectionNames ?? automaticReview?.collectionNames ?? manualTaggingReview?.collectionNames
            ?? segmentTagCollectionReview
            ?? (windowBoundaryReview?.retainsTaggingReview == true ? windowBoundaryReview?.collectionNames : nil)
    }

    func reviewSegmentTagCollectionNames(_ plan: PostOCRPlan, names: CollectionNameReview) async -> CollectionReviewAction {
        var classes: [DocumentClassification?] = Array(repeating: nil, count: jobs.count)
        let active = manualSegImages.indices.compactMap { index -> Int? in
            let photo = manualSegImages[index]
            guard !manualSegRemoved.contains(index), jobs.indices.contains(photo.fileIndex),
                  jobs[photo.fileIndex].sourceURL == photo.url else { return nil }
            switch photo.kind {
            case .box: classes[photo.fileIndex] = .boxLabel
            case .folder: classes[photo.fileIndex] = .folderLabel
            case .document: classes[photo.fileIndex] = .documentStart
            }
            return photo.fileIndex
        }
        return await reviewStagedCollectionNames(plan, classes: classes, activeIndices: active, names: names)
    }

    func reopenSegmentAndTagFromCollection() {
        if awaitingCollectionConfirmation, segmentTagCollectionReview?.history.isReplaying == true {
            closeCollectionReview(.reopenManual)
        }
    }

    func collectionReviewName(for source: URL?) -> String? {
        guard let source else { return noBoxCollectionName }
        return collectionReviewItems.first { $0.fileURL == source }?.collectionName
    }

    func setCollectionReviewName(_ name: String, for source: URL?, proposal: CollectionReviewProposal?,
                                 automaticInput: SavedAutomaticReview?) {
        if awaitingCollectionConfirmation, collectionNameReview?.proposal == proposal {
            applyCollectionReviewName(name, for: source)
            return
        }
        guard let names = collectionNameReview, names.history.isReplaying, let proposal else { return }
        if awaitingFlaggedReview, windowBoundaryReview?.retainsTaggingReview == true,
           windowBoundaryReview?.collectionNames === names {
            guard returnToWindowSkim() else { return }
        }
        if awaitingFinalReview, let automaticReview, automaticReview.collectionNames === names {
            guard persistAutomaticCollectionPhase(automaticReview, files: jobs.map(\.sourceURL)) else { return }
            names.replayedName = (proposal, source, name)
            confirmFinalReview()
        } else if awaitingManualSegTag, segmentTagCollectionReview === names, manualSegCanFinish {
            names.replayedName = (proposal, source, name)
            confirmManualSegTag()
        } else if documentReviewContinuation != nil, let automaticReview, automaticReview.collectionNames === names,
                  var candidate = automaticInput {
            candidate.acceptedForCollection = true
            guard reopenAutomaticReviewFromPages(candidate) else { return }
            automaticReview.choices = candidate
            names.replayedName = (proposal, source, name)
        } else if awaitingManualTagging, manualTaggingReview?.collectionNames === names {
            names.replayedName = (proposal, source, name)
            finishManualTagging()
        } else if windowBoundaryReview?.collectionNames === names, canReplayManualWindowCandidate(),
                  persistRetainedWindowSelection(.tagging) {
            names.replayedName = (proposal, source, name)
            closeDocumentReview()
        } else if documentReviewContinuation != nil, earlyPageReview?.collectionNames === names {
            if awaitingDocumentReview { refreshDraftLabelItems() }
            guard persistDraftPageReview(confirmedLabels: boxFolderConfirmItems, collectionPhase: .collections) else { return }
            names.replayedName = (proposal, source, name)
            awaitingBoxFolderConfirmation = false
            closeDocumentReview()
        }
    }

    private func applyCollectionReviewName(_ name: String, for source: URL?) {
        guard let source else { noBoxCollectionName = name; return }
        guard let index = collectionReviewItems.firstIndex(where: { $0.fileURL == source }) else { return }
        collectionReviewItems[index].collectionName = name
    }
    /// Build review items from current classifications and collection segments.
    /// Only includes box labels — segmentation is already finalized at this point.
    private func buildReviewItems(files: [URL], classifications: [DocumentClassification?]) {
        // Build a map from file URL to collection name using the current segments
        var fileToCollection: [URL: String] = [:]
        for segment in collectionSegments {
            for url in segment.fileURLs {
                fileToCollection[url] = segment.collectionName
            }
        }

        // Only include box labels for collection name review
        collectionReviewItems = files.enumerated().compactMap { (index, url) in
            let cls = index < classifications.count ? classifications[index] : nil
            guard cls == .boxLabel else { return nil }
            let collection = fileToCollection[url] ?? "Uncategorized"
            return CollectionReviewItem(
                fileIndex: index,
                fileName: url.lastPathComponent,
                fileURL: url,
                classification: cls,
                collectionName: collection,
                rotationDegrees: index < jobs.count ? (jobs[index].result?.rotationDegrees ?? 0) : 0
            )
        }
    }
    /// Apply user edits from review items back into collectionSegments.
    /// Rebuilds segmentation from scratch using the confirmed box/folder identifications.
    /// Also updates macOS Finder tags to reflect reclassifications.
    /// Internal rather than private so `ProcessFilesTagWarningTestDriver` can drive the real
    /// reclassification re-tag headlessly; the UI reaches it only through `confirmCollectionReview`.
    func applyReviewEdits(files: [URL], runConfig: SessionProcessingConfig?) {
        let outputSettings = lateRunOutputSettings(for: runConfig)
        // Build a lookup from file index to the reviewed item
        var reviewByIndex: [Int: CollectionReviewItem] = [:]
        for item in collectionReviewItems {
            reviewByIndex[item.fileIndex] = item
        }

        // Update job classifications and re-tag files whose classification changed
        for item in collectionReviewItems {
            if item.fileIndex < jobs.count {
                let oldClassification = Self.taggedClassification(of: jobs[item.fileIndex])
                let newClassification = item.classification
                jobs[item.fileIndex].classification = newClassification
                if let existingResult = jobs[item.fileIndex].result {
                    jobs[item.fileIndex].result = existingResult.with(
                        classification: newClassification,
                        rotationDegrees: existingResult.rotationDegrees
                    )
                }

                // Remove only the old marker token, preserving any matching subject.
                if outputSettings.taggingMode != .copySource, oldClassification != newClassification,
                   let outputURL = outputURLMap[item.fileURL] {
                    let updatedTags = Self.reclassifiedTags(jobs[item.fileIndex].appliedTags,
                                                            from: oldClassification, to: newClassification)
                    tagOutput(updatedTags, at: outputURL, source: item.fileURL,
                              stampUnread: outputSettings.stampUnread)
                    jobs[item.fileIndex].appliedTags = updatedTags
                }
            }
        }
        // W37: a reclassified label/document can invalidate (or move) an enclosure relation.
        reconcileDatesAfterReview(runConfig: runConfig)

        // Find box labels in order (user may have reclassified some)
        let boxIndices = collectionReviewItems
            .filter { $0.classification == .boxLabel }
            .sorted { $0.fileIndex < $1.fileIndex }

        guard !boxIndices.isEmpty else {
            // No boxes left — put everything in one collection
            collectionSegments = [CollectionSegment(collectionName: "Uncategorized", fileURLs: files)]
            return
        }

        // Walk all files, assigning each to the collection of the preceding box label
        var currentCollection = boxIndices[0].collectionName
        var collectionOrder: [String] = []
        var collectionFiles: [String: [URL]] = [:]

        for i in files.indices {
            if let reviewed = reviewByIndex[i], reviewed.classification == .boxLabel {
                currentCollection = reviewed.collectionName
            }
            if collectionFiles[currentCollection] == nil {
                collectionOrder.append(currentCollection)
                collectionFiles[currentCollection] = []
            }
            collectionFiles[currentCollection]!.append(files[i])
        }

        collectionSegments = collectionOrder.map { name in
            CollectionSegment(collectionName: name, fileURLs: collectionFiles[name] ?? [])
        }
    }

    var canConfirmCollectionReview: Bool {
        if collectionReviewItems.isEmpty {
            return CollectionSegmenter.isFilingName(noBoxCollectionName)
        }
        return collectionReviewItems.allSatisfy {
            $0.classification != .boxLabel || CollectionSegmenter.isFilingName($0.collectionName)
        }
    }

    /// Validate the current field bindings even if the user clicked while still editing.
    func confirmCollectionReview() {
        guard canConfirmCollectionReview else { return }
        if collectionReviewItems.isEmpty {
            noBoxCollectionName = noBoxCollectionName.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            for index in collectionReviewItems.indices where collectionReviewItems[index].classification == .boxLabel {
                let name = collectionReviewItems[index].collectionName
                collectionReviewItems[index].collectionName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        closeCollectionReview(.confirm)
    }

    func closeCollectionReview(_ action: CollectionReviewAction) {
        awaitingCollectionConfirmation = false
        let continuation = collectionConfirmationContinuation
        collectionConfirmationContinuation = nil
        continuation?.resume(returning: action)
    }
    /// Present document segmentation review dialogs for each collection sequentially.
    private func performDocumentSegmentationReview(
        files: [URL],
        outputDirectory: URL,
        runConfig: SessionProcessingConfig?
    ) async {
        var needsCollectionRebuild = false

        // Iterate over a snapshot of collections (may change if user reclassifies)
        let collectionsSnapshot = collectionSegments

        for collection in collectionsSnapshot {
            guard !Task.isCancelled else { return }

            let classifications = jobs.map { $0.result?.classification }

            // Build review items for all files in this collection (skip box/folder labels)
            let items: [DocumentReviewItem] = collection.fileURLs.compactMap { url in
                guard let idx = files.firstIndex(of: url) else { return nil }
                let cls = idx < classifications.count ? classifications[idx] : nil
                guard cls != .boxLabel && cls != .folderLabel else { return nil }
                let rot = idx < jobs.count ? (jobs[idx].result?.rotationDegrees ?? 0) : 0
                return DocumentReviewItem(
                    fileIndex: idx,
                    fileName: url.lastPathComponent,
                    fileURL: url,
                    classification: cls,
                    rotationDegrees: rot
                )
            }

            guard !items.isEmpty else { continue }

            documentReviewItems = items.sorted { $0.fileIndex < $1.fileIndex }
            reviewRotationOnly = false
            currentReviewCollectionName = collection.collectionName
            statusMessage = "Review document segmentation for \"\(collection.collectionName)\"."
            awaitingDocumentReview = true

            await withCheckedContinuation { continuation in
                documentReviewContinuation = continuation
            }

            guard !Task.isCancelled else { return }

            // Apply changes from review
            let changed = applyDocumentReviewEdits(runConfig: runConfig)
            if changed { needsCollectionRebuild = true }
        }

        // If any files were reclassified as box/folder, rebuild collection segments
        if needsCollectionRebuild {
            rebuildCollectionSegments(files: files)
        }
    }
    /// Continue the adjacent reviews without releasing the pipeline until the labels are decided.
    func confirmDocumentReview() {
        guard awaitingDocumentReview else { return }
        if reviewRotationOnly, pendingRotationReviewBaseline != nil {
            if let review = earlyPageReview, let next = review.nextReview {
                if !review.showsWholeRun {
                    if presentDraftLabelReview() {
                        reviewRotationOnly = false
                        return
                    }
                    guard persistDraftPageReview(confirmedLabels: [], collectionPhase: next) else { return }
                    reviewRotationOnly = false
                    closeDocumentReview()
                    return
                }
                guard persistDraftPageReview(collectionPhase: .pages) else { return }
                prepareFullSegmentationReview(files: documentReviewFiles, runConfig: activeRunConfig)
                return
            }
            if documentReviewItems.allSatisfy(applyPendingReviewRotation) {
                prepareFullSegmentationReview(files: documentReviewFiles, runConfig: activeRunConfig)
                return
            }
        } else if let earlyPageReview {
            if presentDraftLabelReview() { return }
            if let next = earlyPageReview.nextReview {
                guard persistDraftPageReview(confirmedLabels: [], collectionPhase: next) else { return }
                closeDocumentReview()
                return
            }
            if earlyPageReview.hasShownLabels, !persistDraftPageReview(confirmedLabels: []) { return }
        }
        closeDocumentReview()
    }

    func closeDocumentReview() {
        awaitingDocumentReview = false
        documentReviewContinuation?.resume()
        documentReviewContinuation = nil
    }

    func setDocumentReviewItem(_ item: DocumentReviewItem, at index: Int) {
        if awaitingFlaggedReview, windowBoundaryReview?.history.isReplaying == true {
            guard returnToWindowSkim() else { return }
        }
        let replayFromLater = (awaitingCollectionConfirmation || awaitingFinalReview)
            && earlyPageReview?.nextReview != nil && earlyPageReview?.history.isReplaying == true
        let fromTagging = isReplayingFromWindowTagging
        guard awaitingDocumentReview || replayFromLater || fromTagging
            || (awaitingBoxFolderConfirmation && earlyPageReview?.hasShownLabels == true),
              documentReviewItems.indices.contains(index), documentReviewItems[index].id == item.id,
              jobs.indices.contains(item.fileIndex), jobs[item.fileIndex].sourceURL == item.fileURL else { return }
        let previous = documentReviewItems[index]
        if facingPageURLs.contains(item.fileURL),
           item.rotationDegrees != previous.rotationDegrees || item.markedForRemoval != previous.markedForRemoval
            || item.classification == .boxLabel || item.classification == .folderLabel { return }
        // A rotation undo from segmentation revises the same durable result that Confirm saved.
        if !reviewRotationOnly, earlyPageReview?.nextReview == nil,
           item.rotationDegrees != previous.rotationDegrees, !applyPendingReviewRotation(item) {
            stopAfterReviewSaveFailure()
            return
        }

        documentReviewItems[index] = item
        if let review = earlyPageReview, !review.showsWholeRun, review.history.isReplaying,
           !reviewRotationOnly, item.rotationDegrees != previous.rotationDegrees {
            refreshDraftLabelItems()
            guard persistDraftPageReview(confirmedLabels: boxFolderConfirmItems, collectionPhase: .rotation) else {
                documentReviewItems[index] = previous
                return
            }
            if awaitingCollectionConfirmation {
                closeCollectionReview(.reopen(.rotation))
            } else if awaitingFinalReview {
                closeFinalReview(.reopen(.rotation))
            } else if awaitingBoxFolderConfirmation {
                awaitingBoxFolderConfirmation = false
                prepareRotationReview()
            }
            return
        }
        if fromTagging {
            if persistRetainedWindowSelection(.skim) { requestRetainedWindowRewind(.skim) }
            else { documentReviewItems[index] = previous }
            return
        }
        if windowBoundaryReview?.retainsTaggingReview == true, windowBoundaryReview?.history.isReplaying == true {
            if !persistRetainedWindowSelection(.skim) { documentReviewItems[index] = previous }
            return
        }
        if reviewRotationOnly { return }
        let changesSegmentation = previous.classification != item.classification
            || previous.markedForRemoval != item.markedForRemoval
        if !replaySegmentationDecision(persist: changesSegmentation) { documentReviewItems[index] = previous }
    }

    func setDraftEnclosureCover(_ choice: String?, for path: String) {
        if awaitingFlaggedReview, windowBoundaryReview?.history.isReplaying == true {
            guard returnToWindowSkim() else { return }
        }
        let previous = enclosureCoverChoices[path]
        enclosureCoverChoices[path] = choice
        if isReplayingFromWindowTagging {
            if persistRetainedWindowSelection(.skim) { requestRetainedWindowRewind(.skim) }
            else { enclosureCoverChoices[path] = previous }
            return
        }
        if windowBoundaryReview?.retainsTaggingReview == true, windowBoundaryReview?.history.isReplaying == true {
            if !persistRetainedWindowSelection(.skim) { enclosureCoverChoices[path] = previous }
            return
        }
        if !replaySegmentationDecision() { enclosureCoverChoices[path] = previous }
    }

    private func replaySegmentationDecision(persist: Bool = true) -> Bool {
        guard let review = earlyPageReview, review.history.isReplaying else { return true }
        if review.nextReview != nil {
            refreshDraftLabelItems()
            guard persistDraftPageReview(confirmedLabels: boxFolderConfirmItems, collectionPhase: .pages) else {
                return false
            }
            if awaitingCollectionConfirmation {
                closeCollectionReview(.reopen(.pages))
            } else if awaitingFinalReview {
                closeFinalReview(.reopen(.pages))
            } else {
                showDraftSegmentationReview()
            }
            return true
        }
        guard review.hasShownLabels else { return true }
        // A decision that was already confirmed must survive an interruption after changing it.
        guard !persist || persistDraftPageReview() else { return false }
        reopenSegmentationReview()
        return true
    }

    var canReopenSegmentationReview: Bool {
        awaitingBoxFolderConfirmation && earlyPageReview?.hasShownLabels == true
            && earlyPageReview?.showsWholeRun == true && documentReviewContinuation != nil
    }

    func reopenSegmentationReview() {
        guard canReopenSegmentationReview else { return }
        if earlyPageReview?.nextReview != nil,
           !persistDraftPageReview(confirmedLabels: boxFolderConfirmItems, collectionPhase: .pages) { return }
        showDraftSegmentationReview()
    }

    private func showDraftSegmentationReview() {
        awaitingBoxFolderConfirmation = false
        prepareFullSegmentationReview(files: documentReviewFiles, runConfig: activeRunConfig)
    }

    private func presentDraftLabelReview() -> Bool {
        guard let review = earlyPageReview else { return false }
        refreshDraftLabelItems()
        guard !boxFolderConfirmItems.isEmpty else { return false }
        if review.nextReview != nil {
            guard persistDraftPageReview(confirmedLabels: boxFolderConfirmItems, collectionPhase: .labels) else {
                return true
            }
        } else {
            guard persistDraftPageReview() else { return true }
        }
        statusMessage = "Confirm box and folder identifications."
        awaitingDocumentReview = false
        awaitingBoxFolderConfirmation = true
        return true
    }

    private func refreshDraftLabelItems(restored: SavedBoxFolderConfirmation? = nil) {
        guard let review = earlyPageReview else { return }
        let labels = documentReviewItems.filter {
            !$0.markedForRemoval && jobs.indices.contains($0.fileIndex) && jobs[$0.fileIndex].result != nil
            && ($0.classification == .boxLabel || $0.classification == .folderLabel)
        }
        if !labels.isEmpty { review.hasShownLabels = true }
        let proposals = Dictionary(uniqueKeysWithValues: labels.compactMap { item in
            item.classification.map { (item.id, $0) }
        })
        let displaced = Set(review.labelProposals.keys.filter { review.labelProposals[$0] != proposals[$0] })
        review.history.discardLabelEdits(for: displaced)
        let previousChoices = Dictionary(uniqueKeysWithValues: boxFolderConfirmItems.map { ($0.id, $0) })
        let restored = restored.flatMap { prior in
            prior.itemPaths == labels.map { $0.fileURL.standardizedFileURL.path } ? prior : nil
        }
        boxFolderConfirmItems = labels.map { candidate in
            var retained = candidate
            if let proposal = proposals[candidate.id] {
                retained.labelProposal = labelProposal(for: candidate.fileURL, classification: proposal)
            }
            if let accepted = restored?.classifications[candidate.fileURL.standardizedFileURL.path] {
                retained.classification = accepted
                return retained
            }
            guard review.labelProposals[candidate.id] == candidate.classification,
                  let choice = previousChoices[candidate.id] else { return candidate }
            retained.classification = choice.classification
            return retained
        }
        review.labelProposals = proposals
    }

    /// Save the accepted draft without deleting a PDF or dropping its held reading. A paid batch
    /// can have working PDFs already. Both journals retain the current branch before review advances.
    private func persistDraftPageReview(confirmedLabels: [DocumentReviewItem]? = nil,
                                        collectionPhase: CollectionPageReviewPhase? = nil,
                                        automaticCandidate: SavedAutomaticReview? = nil) -> Bool {
        let filePaths = documentReviewFiles.map { $0.standardizedFileURL.path }
        var classifications: [String: DocumentClassification] = [:]
        var removedPaths: [String] = []
        for item in documentReviewItems {
            let path = item.fileURL.standardizedFileURL.path
            if item.markedForRemoval { removedPaths.append(path) }
            classifications[path] = item.classification
        }
        let pages = SavedFullSegmentationReview(
            filePaths: filePaths,
            classifications: classifications,
            removedPaths: removedPaths,
            enclosureCovers: confirmedReviewCovers(),
            awaitingBoxConfirmation: confirmedLabels == nil ? true : nil,
            collectionPhase: collectionPhase
        )
        let labels = confirmedLabels.map { labels in
            let paths = labels.map { $0.fileURL.standardizedFileURL.path }
            let classes = Dictionary(zip(paths, labels.map { $0.classification ?? .documentStart }),
                                     uniquingKeysWith: { _, latest in latest })
            return SavedBoxFolderConfirmation(itemPaths: paths, classifications: classes,
                                              reviewDecisions: labelReviewDecisions(labels))
        }
        guard let rotations = retainedRotationChanges() else {
            stopAfterReviewSaveFailure()
            return false
        }
        guard mutatePostOCRProgress(sources: documentReviewFiles, requireSave: true, rotatedReadings: rotations, { progress in
            progress.fullSegmentationReview = pages
            progress.boxFolderConfirmation = labels
            if collectionPhase != nil { progress.collectionReview = nil }
            if let automaticCandidate {
                progress.automaticReview = automaticCandidate
            } else if earlyPageReview?.nextReview == .automatic {
                progress.automaticReview?.acceptedForCollection = false
            }
        }) else {
            stopAfterReviewSaveFailure()
            return false
        }
        applyRetainedRotations(rotations)
        return true
    }

    private func retainedRotationChanges() -> [Int: OCRResult]? {
        guard earlyPageReview?.nextReview != nil, let baselines = pendingRotationReviewBaseline else { return [:] }
        var changes: [Int: OCRResult] = [:]
        for item in documentReviewItems {
            let index = item.fileIndex
            guard let baseline = baselines[index], jobs.indices.contains(index), jobs[index].id == baseline.jobID,
                  jobs[index].sourceURL == item.fileURL, let output = outputURLMap[item.fileURL],
                  let held = deferredOutputs[output], held.request.source == item.fileURL else { return nil }
            let previous = held.request.result
            guard previous.rotationDegrees != item.rotationDegrees else { continue }
            var updated = previous.with(classification: previous.classification, rotationDegrees: item.rotationDegrees)
            updated.rotationUnsure = item.rotationDegrees == baseline.degrees ? baseline.unsure : nil
            changes[index] = updated
        }
        return changes
    }

    private func applyRetainedRotations(_ changes: [Int: OCRResult]) {
        for (index, turned) in changes {
            if let output = outputURLMap[jobs[index].sourceURL] { deferredOutputs[output]?.request.result = turned }
            if let current = jobs[index].result {
                var result = current.with(classification: current.classification, rotationDegrees: turned.rotationDegrees)
                result.rotationUnsure = turned.rotationUnsure
                jobs[index].result = result
            }
            // Rewinding an automatic candidate restores its original grouping but keeps the journaled turn.
            earlyPageReview?.originalPages?.jobs[index].result = turned
        }
    }

    func stopAfterReviewSaveFailure() {
        cancel()
        statusMessage = "Could not save the review. Resume the run to continue from its last saved decisions."
    }

    func stopAfterFrozenReviewMismatch() {
        cancel()
        statusMessage = "The saved review no longer matches these readings. The working files and recovery record are kept."
    }

    func setBoxFolderReviewItem(_ item: DocumentReviewItem) {
        let replayFromLater = (awaitingCollectionConfirmation || awaitingFinalReview)
            && earlyPageReview?.nextReview != nil && earlyPageReview?.history.isReplaying == true
        if awaitingDocumentReview, let review = earlyPageReview, review.history.isReplaying,
           !reviewRotationOnly || !review.showsWholeRun {
            guard presentDraftLabelReview() else { return }
            if !review.showsWholeRun { reviewRotationOnly = false }
        }
        guard awaitingBoxFolderConfirmation || replayFromLater,
              let index = boxFolderConfirmItems.firstIndex(where: { $0.id == item.id }) else { return }
        boxFolderConfirmItems[index] = item
        if earlyPageReview?.nextReview != nil, earlyPageReview?.history.isReplaying == true {
            guard persistDraftPageReview(confirmedLabels: boxFolderConfirmItems, collectionPhase: .labels) else { return }
            if replayFromLater {
                if awaitingCollectionConfirmation { closeCollectionReview(.reopen(.labels)) }
                else { closeFinalReview(.reopen(.labels)) }
            }
        }
    }

    private func applyPendingReviewRotation(_ item: DocumentReviewItem) -> Bool {
        let index = item.fileIndex
        guard let baseline = pendingRotationReviewBaseline?[index], jobs.indices.contains(index),
              jobs[index].id == baseline.jobID, let previous = jobs[index].result,
              previous.rotationDegrees != item.rotationDegrees else { return true }
        var result = previous.with(classification: previous.classification, rotationDegrees: item.rotationDegrees)
        result.rotationUnsure = item.rotationDegrees == baseline.degrees ? baseline.unsure : nil
        jobs[index].result = result
        guard journalHeldRotation(at: index) else {
            jobs[index].result = previous
            return false
        }
        return true
    }

    /// Called by the UI when the user completes the final review.
    func confirmFinalReview() {
        closeFinalReview(.complete)
    }
    /// Called by the UI when the user wants to redo segmentation and tagging.
    func redoTagging() {
        closeFinalReview(.redoTagging)
    }

    private func closeFinalReview(_ action: FinalReviewAction) {
        awaitingFinalReview = false
        let continuation = finalReviewContinuation
        finalReviewContinuation = nil
        continuation?.resume(returning: action)
    }
    /// Update classification for a single file (used by inline editing from the file pane).
    func updateClassification(
        at index: Int,
        to newClassification: DocumentClassification,
        runConfig: SessionProcessingConfig? = nil,
        rewriteHeader: Bool = true
    ) {
        guard jobs.indices.contains(index),
              !reOCRSourceURLs.contains(jobs[index].sourceURL) else { return }
        let currentOutput = outputURLMap[jobs[index].sourceURL]
        let filed = currentOutput.map(OutputFileSafety.isFiledCatalogue(at:)) ?? false
        let oldClassification = Self.taggedClassification(of: jobs[index])
        jobs[index].classification = newClassification
        if let existingResult = jobs[index].result {
            jobs[index].result = existingResult.with(
                classification: newClassification,
                rotationDegrees: existingResult.rotationDegrees
            )
        }
        if filed {
            statusMessage = "Classification updated in the working list. The filed PDF still has its saved classification."
            return
        }
        // Page 2's Classification follows the edit (W40.fix-processor-review-classification-stale).
        var mergedHeaderWasSkipped = false
        if rewriteHeader, oldClassification != newClassification,
           case .skipped = writeClassificationHeader(forJobAt: index, runConfig: runConfig),
           let currentOutput {
            let editedSource = jobs[index].sourceURL
            mergedHeaderWasSkipped = outputURLMap.contains { $0.key != editedSource && $0.value == currentOutput }
        }
        // Copy-source reviews update the classification. The collection pass adds its marker once
        // the classification is final, so copied names that look like markers stay intact.
        let outputSettings = lateRunOutputSettings(for: runConfig)
        if outputSettings.taggingMode != .copySource, oldClassification != newClassification,
           let outputURL = outputURLMap[jobs[index].sourceURL] {
            let updatedTags = Self.reclassifiedTags(jobs[index].appliedTags,
                                                    from: oldClassification, to: newClassification)
            tagOutput(updatedTags, at: outputURL, source: jobs[index].sourceURL,
                      stampUnread: outputSettings.stampUnread)
            jobs[index].appliedTags = updatedTags
        }
        // W37: the edit can invalidate (or move) an enclosure relation.
        if oldClassification != newClassification {
            reconcileDatesAfterReview(runConfig: runConfig)
        }
        if mergedHeaderWasSkipped {
            statusMessage = "Classification updated in the working list. The merged PDF's classification header could not be updated."
        }
    }
    /// Keep adjacent reviews on the same held readings as the separate rotation screen.
    func makeHeldRotationReview(files: [URL]) -> HeldRotationReview? {
        guard !files.isEmpty, Set(files.map { $0.standardizedFileURL.path }).count == files.count,
              jobs.map(\.sourceURL) == files, let pending = activePendingRun,
              activePendingBatch == nil, activePendingMixedPDF == nil, !pending.preOCRedInput, pending.fileURLs == files,
              let run = catalogueRun, run.hasWorkingDirectory else { return nil }
        var reservations: [HeldRotationReview.Reservation] = []
        for (index, source) in files.enumerated() {
            guard let output = outputURLMap[source], run.contains(output),
                  !FileManager.default.fileExists(atPath: output.path),
                  pending.completedOutputPaths?[String(index)] == output.path,
                  let held = deferredOutputs[output], held.request.source == source, held.request.outputURL == output,
                  let sealed = pending.completedResults[String(index)], sealed.text != nil,
                  jobs[index].result?.rotationDegrees == sealed.rotationDegrees,
                  held.request.result.rotationDegrees == sealed.rotationDegrees else { return nil }
            reservations.append(.init(source: source, jobID: jobs[index].id, output: output, generation: held.generation))
        }
        return HeldRotationReview(startedAt: pending.startedAt, reservations: reservations)
    }

    func selectHeldRotation(_ item: DocumentReviewItem, at index: Int) {
        guard !facingPageURLs.contains(item.fileURL),
              let review = heldRotationReview, reviewRotationOnly, awaitingDocumentReview,
              review.reservations.indices.contains(index), documentReviewItems.indices.contains(index) else { return }
        let previous = documentReviewItems[index]
        guard previous.id == item.id, previous.rotationDegrees != item.rotationDegrees,
              let reading = deferredOutputs[review.reservations[index].output]?.request.result else { return }
        let apply: (Int, Bool?, Int) -> Bool = { [weak self, weak review] degrees, unsure, expected in
            guard let self, let review else { return false }
            return self.applyHeldRotation(degrees, unsure: unsure, replacing: expected, at: index, review: review)
        }
        guard apply(item.rotationDegrees, nil, previous.rotationDegrees) else { return }
        review.history.recordDecision(
            rotationEdit: true,
            undo: { apply(previous.rotationDegrees, reading.rotationUnsure, item.rotationDegrees) },
            redo: { apply(item.rotationDegrees, nil, previous.rotationDegrees) }
        )
    }

    private func applyHeldRotation(_ degrees: Int, unsure: Bool?, replacing expected: Int,
                                   at index: Int, review: HeldRotationReview) -> Bool {
        let reservation = review.reservations[index]
        guard heldRotationReview === review, defersOutputWrites, !Task.isCancelled,
              activePendingBatch == nil, activePendingMixedPDF == nil,
              let pending = activePendingRun, pending.startedAt == review.startedAt,
              pending.fileURLs.indices.contains(index), pending.fileURLs[index] == reservation.source,
              pending.completedOutputPaths?[String(index)] == reservation.output.path,
              pending.completedResults[String(index)]?.rotationDegrees == expected,
              jobs.indices.contains(index), jobs[index].id == reservation.jobID,
              jobs[index].sourceURL == reservation.source, jobs[index].status == .succeeded,
              let result = jobs[index].result, result.rotationDegrees == expected,
              catalogueRun?.hasWorkingDirectory == true, catalogueRun?.contains(reservation.output) == true,
              outputURLMap[reservation.source] == reservation.output,
              !FileManager.default.fileExists(atPath: reservation.output.path),
              let held = deferredOutputs[reservation.output], held.generation == reservation.generation,
              held.request.source == reservation.source, held.request.outputURL == reservation.output,
              held.request.result.rotationDegrees == expected else { return false }

        var turned = held.request.result.with(classification: held.request.result.classification, rotationDegrees: degrees)
        turned.rotationUnsure = unsure
        let changes = [index: turned]
        var windowRewind: WindowTaggingReviewPhase?
        if reviewRotationOnly && awaitingDocumentReview {
            guard documentReviewContinuation != nil, documentReviewItems.indices.contains(index),
                  documentReviewItems[index].fileURL == reservation.source,
                  documentReviewItems[index].rotationDegrees == expected else { return false }
            guard mutatePostOCRProgress(sources: [reservation.source], requireSave: true, rotatedReadings: changes, { _ in }) else {
                stopAfterReviewSaveFailure()
                return false
            }
            documentReviewItems[index].rotationDegrees = degrees
        } else if let window = windowBoundaryReview, window.history === review.history, window.retainsTaggingReview {
            let fromWindowPreview = documentReviewContinuation != nil && (awaitingDocumentReview || awaitingFlaggedReview)
            let fromLabels = awaitingBoxFolderConfirmation && boxFolderConfirmContinuation != nil
            guard review.history.isReplaying, fromLabels || fromWindowPreview || isReplayingFromWindowTagging,
                  var selection = savedPostOCRProgress.fullSegmentationReview,
                  selection.filePaths.indices.contains(index),
                  selection.filePaths[index] == reservation.source.standardizedFileURL.path,
                  selection.windowTaggingPhase != .frozen else { return false }
            let target: WindowTaggingReviewPhase = fromLabels ? .rotationBeforeLabels : .rotation
            selection.windowTaggingPhase = target
            guard mutatePostOCRProgress(sources: [reservation.source], requireSave: true, rotatedReadings: changes, {
                $0.fullSegmentationReview = selection
                $0.automaticReview?.acceptedForCollection = false
                $0.collectionReview = nil
            }) else {
                stopAfterReviewSaveFailure()
                return false
            }
            windowRewind = target
        } else {
            let reviewingFilmstrip = awaitingManualSegTag && manualSegContinuation != nil && manualSegTaggingRange == nil
            let reviewingNames = awaitingCollectionConfirmation && collectionConfirmationContinuation != nil
                && segmentTagCollectionReview?.history === review.history
            guard review.history.isReplaying, reviewingFilmstrip || reviewingNames,
                  manualSegImages.indices.contains(index), manualSegImages[index].fileIndex == index,
                  manualSegImages[index].url == reservation.source, manualSegImages[index].rotationDegrees == expected,
                  !manualSegConsumed.contains(index), !manualSegRemoved.contains(index) else { return false }
            // Resume reads both the sealed OCR result and the filmstrip draft's selected angle.
            guard persistManualSegmentAndTagProgress(completed: false, segments: manualSegCompleted,
                                                     rotatedReadings: changes) else {
                stopAfterReviewSaveFailure()
                return false
            }
            manualSegImages[index].rotationDegrees = degrees
            manualSegFocus = index
        }
        applyRetainedRotations(changes)
        if let window = windowBoundaryReview, window.history === review.history, window.retainsTaggingReview {
            window.retainedPages?.jobs[index].result = turned
            if let label = boxFolderConfirmItems.firstIndex(where: { $0.fileURL == reservation.source }) {
                boxFolderConfirmItems[label].rotationDegrees = degrees
            }
            if let windowRewind { requestRetainedWindowRewind(windowRewind) }
        } else {
            reopenSegmentAndTagFromCollection()
        }
        return true
    }

    /// Dedicated, standalone rotation-review pass (separate from the tagging/segmentation review).
    /// On confirm, writes the chosen rotations into their jobs
    /// and regenerates the output PDF where it changed, so the exported JPG (written later) matches.
    func showRotationReview(
        files: [URL],
        runConfig: SessionProcessingConfig? = nil,
        followedBySegmentation: Bool = false
    ) async {
        guard rotationReviewFileIndices?.isEmpty != true else { return }
        let retainsHeldTurns = heldRotationReview != nil
        if followedBySegmentation {
            rememberRotationBaseline()
            documentReviewFiles = files
        }
        documentReviewItems = files.enumerated().map { (index, url) in
            let cls = index < jobs.count ? jobs[index].result?.classification : nil
            let rot = index < jobs.count ? (jobs[index].result?.rotationDegrees ?? 0) : 0
            return DocumentReviewItem(
                fileIndex: index,
                fileName: url.lastPathComponent,
                fileURL: url,
                classification: cls,
                rotationDegrees: rot
            )
        }

        prepareRotationReview()

        await withCheckedContinuation { continuation in
            documentReviewContinuation = continuation
        }
        if followedBySegmentation {
            defer {
                pendingRotationReviewBaseline = nil
                documentReviewFiles = []
                reviewRotationOnly = false
            }
            guard !Task.isCancelled, !reviewRotationOnly else { return }
            finishFullSegmentationReview(files: files)
            return
        }
        reviewRotationOnly = false

        guard !Task.isCancelled, !retainsHeldTurns else { return }

        // Apply rotation changes back to jobs and regenerate the affected output PDFs.
        // Each regeneration awaits (its layer reads the page with Vision, W42.int-s5), so the jobs may be cleared or
        // replaced meanwhile: an item is applied only while its job is still the one it was reviewed for.
        // By job id, as the OCR write's own guard (W16.bat10): a list cleared and re-dropped with the same files differs.
        let reviewed = jobs.map(\.id)
        for item in documentReviewItems {
            guard item.fileIndex < jobs.count, jobs.count == reviewed.count,
                  jobs[item.fileIndex].id == reviewed[item.fileIndex] else { continue }
            let newRot = item.rotationDegrees
            let oldRot = jobs[item.fileIndex].result?.rotationDegrees ?? 0
            guard newRot != oldRot, let existingResult = jobs[item.fileIndex].result else { continue }
            jobs[item.fileIndex].result = existingResult.with(
                classification: existingResult.classification,
                rotationDegrees: newRot
            )
            jobs[item.fileIndex].result?.rotationUnsure = nil   // the user turned it: settled (W46.rotation-default)
            guard journalHeldRotation(at: item.fileIndex) else { return }  // kept across a Stop and resume
            // An output not written yet takes the new rotation when it is (W49.proc-unified-pipeline-2).
            if let result = jobs[item.fileIndex].result,
               let outputURL = outputURLMap[jobs[item.fileIndex].sourceURL], deferredOutputs[outputURL] == nil,
               let model = currentModel {
                let pdfGen = PDFGenerator()
                let pdfSettings = lateRunOutputSettings(for: runConfig)
                // Use the temp JPEG if this was a PDF input, otherwise the original file.
                let imageURL = pdfToImageMap[item.fileURL] ?? item.fileURL
                let source = jobs[item.fileIndex].sourceURL
                let appliedTags = jobs[item.fileIndex].appliedTags
                do {
                    // W23.h5-fu — the regenerated PDF re-decides whether the scan is embedded, so its
                    // outcome REPLACES any earlier verdict for this output (a rotation that fixes a
                    // previously undecodable image clears the warning, and vice versa).
                    // Off the main actor: the image page's searchable layer reads it with Vision (W42.int-s5).
                    let (fileName, gatewayName) = (source.lastPathComponent, currentGateway?.displayName)
                    let (agentName, agentModel) = (currentLocalAgent?.provenanceDisplayName, currentLocalAgent?.provenanceModelName)
                    let layerOptions = textLayerOptions
                    let identity = catalogueWriteIdentity(for: outputURL)
                    let linkNotes = linksPrintedNotes
                    let linkNavigation = linksPrintedNavigation
                    let deferNotes = (linkNotes || linkNavigation) && pdfSettings.mergeDocuments
                    if deferNotes { try keepRegeneratedNoteLinkWork([outputURL]) }
                    let output = try await PDFGenerator.runWorker {
                        try pdfGen.generateOutput(
                            imageURL: imageURL,
                            result: result,
                            model: model,
                            outputURL: outputURL,
                            originalFileName: fileName,
                            gatewayDisplayName: gatewayName,
                            localAgentDisplayName: agentName,
                            localAgentModelName: agentModel,
                            pdfImageMB: pdfSettings.pdfImageMB,
                            textColumns: pdfSettings.textColumns,
                            textLayer: layerOptions,
                            sourceFormat: OutputForm.format(ofExtension: source.pathExtension),
                            photographed: CompressedPage.isCameraPhoto(source),   // W42.stroke-weight-processor
                            catalogueIdentity: identity, linkPrintedNotes: linkNotes,
                            linkPrintedNavigation: linkNavigation, deferNoteLinks: deferNotes
                        )
                    }
                    guard !Task.isCancelled else { return }
                    recordImagePage(output.imagePage, forSource: source)
                    recordTextLayer(output.layer, formFallback: output.formFallback, compression: output.compression,
                                    compressedNote: output.compressedNote, forSource: source)
                    recordRegeneratedNoteLinks(output.noteLinks, scan: output.noteScan, forSource: source,
                                               output: outputURL, deferred: deferNotes)
                } catch is CancellationError {
                    return
                } catch {
                    os_log(.error, "Rotation PDF regen failed for %{public}@: %{public}@",
                           source.lastPathComponent, error.localizedDescription)
                }
                // Regenerating rewrites the file, dropping its Finder tags. In copy-source mode the
                // tags were applied during OCR and nothing re-applies them later, so restore them now.
                // (Other modes apply tags in the later tagging phase, so appliedTags is empty here.)
                // From the values taken before the await, so the file gets its tags back whatever the jobs became.
                if passSourceTags {
                    // Copy-source restore after rotation regen: verbatim, label untouched.
                    tagOutput(appliedTags, at: outputURL, source: source, stampUnread: false)
                }
                guard !Task.isCancelled else { return }
            }
        }
    }

    private func rememberRotationBaseline() {
        pendingRotationReviewBaseline = Dictionary(uniqueKeysWithValues: jobs.enumerated().compactMap { index, job in
            job.result.map { (index, (job.id, $0.rotationDegrees, $0.rotationUnsure)) }
        })
    }

    func captureRotationReviewBaseIfNeeded() {
        for item in documentReviewItems {
            let key = item.fileURL.standardizedFileURL
            if rotationReviewBaseDegrees[key] == nil {
                rotationReviewBaseDegrees[key] = item.rotationDegrees
            }
        }
    }

    func rotationReviewBase(for item: DocumentReviewItem) -> Int {
        rotationReviewBaseDegrees[item.fileURL.standardizedFileURL] ?? item.rotationDegrees
    }

    private func prepareRotationReview() {
        captureRotationReviewBaseIfNeeded()
        reviewRotationOnly = true
        reviewShowsDocumentClasses = false
        currentReviewCollectionName = "All Files"
        statusMessage = "Review rotation."
        awaitingDocumentReview = true
    }
    /// Show the document segmentation review dialog for all files at once.
    /// Populates documentReviewItems with every file and suspends until user confirms.
    /// For a standalone segmentation review, each item's rotation comes from the earlier pass.
    func showFullSegmentationReview(
        files: [URL],
        runConfig: SessionProcessingConfig? = nil,
        showsDocumentClasses: Bool? = nil
    ) async {
        let filePaths = files.map { $0.standardizedFileURL.path }
        let savedReview = savedPostOCRProgress.fullSegmentationReview.flatMap { $0.filePaths == filePaths ? $0 : nil }
        let savedDraft = savedReview?.awaitingBoxConfirmation == true ? savedReview : nil
        if let saved = savedReview, savedDraft == nil {
            enclosureCoverChoices = saved.enclosureCovers
            let removedSet = Set(saved.removedPaths)
            for (index, url) in files.enumerated() where index < jobs.count {
                let path = url.standardizedFileURL.path
                if removedSet.contains(path) {
                    let sourceURL = jobs[index].sourceURL
                    if discardGeneratedOutput(for: sourceURL) {
                        removedSourceURLs.insert(url)
                        jobs[index].status = .removed
                    }
                    continue
                }
                if let newCls = saved.classifications[path] {
                    jobs[index].classification = newCls
                    if let existingResult = jobs[index].result {
                        jobs[index].result = existingResult.with(
                            classification: newCls,
                            rotationDegrees: existingResult.rotationDegrees
                        )
                    }
                }
            }
            return
        }

        if let savedDraft { enclosureCoverChoices = savedDraft.enclosureCovers }
        let removed = Set(savedDraft?.removedPaths ?? [])
        documentReviewItems = files.enumerated().map { (index, url) in
            let path = url.standardizedFileURL.path
            let cls = savedDraft?.classifications[path] ?? (index < jobs.count ? jobs[index].result?.classification : nil)
            let rot = index < jobs.count ? (jobs[index].result?.rotationDegrees ?? 0) : 0
            return DocumentReviewItem(
                fileIndex: index,
                fileName: url.lastPathComponent,
                fileURL: url,
                classification: cls,
                rotationDegrees: rot,
                markedForRemoval: removed.contains(path)
            )
        }

        prepareFullSegmentationReview(files: files, runConfig: runConfig, showsDocumentClasses: showsDocumentClasses)
        await withCheckedContinuation { continuation in
            documentReviewContinuation = continuation
            if savedDraft != nil {
                earlyPageReview?.hasShownLabels = true
                _ = presentDraftLabelReview()
            }
        }
        finishFullSegmentationReview(files: files)
    }

    private func prepareFullSegmentationReview(
        files: [URL], runConfig: SessionProcessingConfig?, showsDocumentClasses: Bool? = nil
    ) {
        // New-Document / Continuation options are only meaningful when merging or when an
        // LLM-segmented tagging mode is used. In manual-segmentation modes the dedicated
        // grouping UI owns segmentation, so the review shows only box/folder.
        reviewRotationOnly = false
        let effectiveRunConfig = runConfig ?? activeRunConfig
        reviewShowsDocumentClasses = showsDocumentClasses ?? (effectiveRunConfig?.mergeDocuments ?? mergeDocuments)
            || segmentationPlan(tagging: effectiveRunConfig?.taggingMode ?? taggingMode,
                                runConfig: effectiveRunConfig).reviewShowsDocumentClasses
        currentReviewCollectionName = "All Files"
        statusMessage = "Review document segmentation."
        documentReviewFiles = files
        awaitingDocumentReview = true
    }

    private func confirmedReviewCovers() -> [String: String] {
        // A choice the review did not show as valid (hidden by a later edit) is cleared, so a later change can never
        // bring back a cover the user did not see when confirming.
        var choices = enclosureCoverChoices
        let shown = enclosureCoverOptions().values
        for (enclosure, cover) in effectiveEnclosureCovers where !cover.isEmpty {
            if !shown.contains(where: { $0.enclosurePath == enclosure && $0.covers.contains { $0.path == cover } }) {
                choices[enclosure] = ""
            }
        }
        return choices
    }

    private func finishFullSegmentationReview(files: [URL]) {
        let filePaths = files.map { $0.standardizedFileURL.path }
        enclosureCoverChoices = confirmedReviewCovers()
        documentReviewFiles = []

        guard !Task.isCancelled else { return }

        // Apply classification and removal changes back to jobs (rotation is preserved as-is —
        // it was handled in the separate rotation-review pass).
        var savedClassifications: [String: DocumentClassification] = [:]
        var savedRemoved: [String] = []
        for item in documentReviewItems {
            guard item.fileIndex < jobs.count else { continue }
            let path = item.fileURL.standardizedFileURL.path

            // Removal: drop this photo from output, tagging, and segments
            if item.markedForRemoval {
                let sourceURL = jobs[item.fileIndex].sourceURL
                if discardGeneratedOutput(for: sourceURL) {
                    removedSourceURLs.insert(item.fileURL)
                    jobs[item.fileIndex].status = .removed
                    savedRemoved.append(path)
                }
                continue
            }

            let newCls = item.classification
            if let newCls { savedClassifications[path] = newCls }
            jobs[item.fileIndex].classification = newCls
            if let existingResult = jobs[item.fileIndex].result {
                jobs[item.fileIndex].result = existingResult.with(
                    classification: newCls,
                    rotationDegrees: existingResult.rotationDegrees
                )
            }
        }
        persistFullSegmentationReview(
            SavedFullSegmentationReview(
                filePaths: filePaths,
                classifications: savedClassifications,
                removedPaths: savedRemoved,
                enclosureCovers: enclosureCoverChoices
            ),
            sources: files
        )
    }
    /// Present a final confirmation of every box/folder identification (after the rotation
    /// review). Reclassifications are written back into jobs, updating Box/Folder tags.
    func showBoxFolderConfirmation(
        files: [URL],
        runConfig: SessionProcessingConfig? = nil
    ) async {
        let items: [DocumentReviewItem] = files.enumerated().compactMap { (index, url) in
            guard !removedSourceURLs.contains(url), index < jobs.count else { return nil }
            guard let cls = jobs[index].result?.classification, cls == .boxLabel || cls == .folderLabel else {
                return nil
            }
            return DocumentReviewItem(
                fileIndex: index,
                fileName: url.lastPathComponent,
                fileURL: url,
                classification: cls,
                rotationDegrees: jobs[index].result?.rotationDegrees ?? 0,
                labelProposal: labelProposal(for: url, classification: cls)
            )
        }

        // Nothing to confirm — skip the sheet entirely.
        guard !items.isEmpty else { return }

        let itemPaths = items.map { $0.fileURL.standardizedFileURL.path }
        let presentedAndConfirmed = earlyPageReview?.labelsConfirmed == true
            && boxFolderConfirmItems.map(\.fileURL) == items.map(\.fileURL)
        if !presentedAndConfirmed, let saved = savedPostOCRProgress.boxFolderConfirmation, saved.itemPaths == itemPaths {
            for item in items {
                guard !Task.isCancelled else { return }
                guard jobs.indices.contains(item.fileIndex) else { continue }
                let path = item.fileURL.standardizedFileURL.path
                let newCls = saved.classifications[path] ?? item.classification ?? .documentStart
                if jobs[item.fileIndex].classification != newCls {
                    await updateReviewedClassification(at: item.fileIndex, to: newCls, runConfig: runConfig)
                }
            }
            return
        }

        if !presentedAndConfirmed {
            boxFolderConfirmItems = items
            statusMessage = "Confirm box and folder identifications."
            awaitingBoxFolderConfirmation = true

            await withCheckedContinuation { continuation in
                boxFolderConfirmContinuation = continuation
            }
        }

        guard !Task.isCancelled else { return }

        // Apply any reclassifications (updateClassification handles Box/Folder tag updates).
        var savedClassifications: [String: DocumentClassification] = [:]
        for item in boxFolderConfirmItems {
            guard !Task.isCancelled else { return }
            guard jobs.indices.contains(item.fileIndex) else { continue }
            let newCls = item.classification ?? .documentStart
            savedClassifications[item.fileURL.standardizedFileURL.path] = newCls
            if jobs[item.fileIndex].classification != newCls {
                await updateReviewedClassification(at: item.fileIndex, to: newCls, runConfig: runConfig)
            }
        }
        persistBoxFolderConfirmation(
            SavedBoxFolderConfirmation(itemPaths: itemPaths, classifications: savedClassifications,
                                       reviewDecisions: labelReviewDecisions(boxFolderConfirmItems)),
            sources: files
        )
    }
    /// Called by the UI when the user confirms the box/folder review.
    func confirmBoxFolderReview() {
        guard awaitingBoxFolderConfirmation else { return }
        if let earlyPageReview, earlyPageReview.hasShownLabels, documentReviewContinuation != nil {
            guard persistDraftPageReview(confirmedLabels: boxFolderConfirmItems,
                                         collectionPhase: earlyPageReview.nextReview) else { return }
            activeRunHistory?.boxFolderReview = labelReviewDecisions(boxFolderConfirmItems)
            awaitingBoxFolderConfirmation = false
            earlyPageReview.labelsConfirmed = true
            closeDocumentReview()
            return
        }
        activeRunHistory?.boxFolderReview = labelReviewDecisions(boxFolderConfirmItems)
        awaitingBoxFolderConfirmation = false
        boxFolderConfirmContinuation?.resume()
        boxFolderConfirmContinuation = nil
    }
    /// Rebuild collection segments from current job classifications after document review changes.
    /// Reuses existing collection names from collectionSegments where available.
    private func rebuildCollectionSegments(files: [URL]) {
        let classifications = jobs.map { $0.result?.classification }

        // Build a map of file URL to existing collection name
        var existingFileToCollection: [URL: String] = [:]
        for segment in collectionSegments {
            for url in segment.fileURLs {
                existingFileToCollection[url] = segment.collectionName
            }
        }

        // Find box labels and their collection names
        var boxMap: [Int: String] = [:]
        for (i, cls) in classifications.enumerated() {
            if cls == .boxLabel {
                // Prefer existing collection name if available
                if let existing = existingFileToCollection[files[i]] {
                    boxMap[i] = existing
                } else {
                    let text = jobs[i].result?.text ?? ""
                    let name = CollectionSegmenter.normalizeCollectionName(
                        text.components(separatedBy: .newlines).first ?? "Uncategorized"
                    )
                    boxMap[i] = name.isEmpty ? "Uncategorized" : name
                }
            }
        }

        guard !boxMap.isEmpty else {
            collectionSegments = [CollectionSegment(collectionName: "Uncategorized", fileURLs: files)]
            return
        }

        // Find the first box's collection name as the starting collection
        let sortedBoxIndices = boxMap.keys.sorted()
        var currentCollection = boxMap[sortedBoxIndices[0]]!
        var collectionOrder: [String] = []
        var collectionFiles: [String: [URL]] = [:]

        for i in 0..<files.count {
            if let name = boxMap[i] {
                currentCollection = name
            }
            if collectionFiles[currentCollection] == nil {
                collectionOrder.append(currentCollection)
                collectionFiles[currentCollection] = []
            }
            collectionFiles[currentCollection]!.append(files[i])
        }

        collectionSegments = collectionOrder.map { name in
            CollectionSegment(collectionName: name, fileURLs: collectionFiles[name] ?? [])
        }
    }
    /// Apply document segmentation review edits: update job classifications, re-tag, and rebuild collection segments if needed.
    /// Returns true if any files were reclassified as box or folder (requiring collection re-segmentation).
    /// Internal rather than private for the same reason as `applyReviewEdits` — the headless driver
    /// exercises this site directly; the UI reaches it only through `confirmDocumentReview`.
    @discardableResult
    func applyDocumentReviewEdits(
        runConfig: SessionProcessingConfig?
    ) -> Bool {
        var collectionChanged = false
        let outputSettings = lateRunOutputSettings(for: runConfig)

        for item in documentReviewItems {
            guard item.fileIndex < jobs.count else { continue }
            let oldClassification = Self.taggedClassification(of: jobs[item.fileIndex])
            let newClassification = item.classification

            jobs[item.fileIndex].classification = newClassification
            if let existingResult = jobs[item.fileIndex].result {
                jobs[item.fileIndex].result = existingResult.with(
                    classification: newClassification,
                    rotationDegrees: item.rotationDegrees
                )
            }

            if outputSettings.taggingMode != .copySource, oldClassification != newClassification,
               let outputURL = outputURLMap[item.fileURL] {
                let updatedTags = Self.reclassifiedTags(jobs[item.fileIndex].appliedTags,
                                                        from: oldClassification, to: newClassification)
                tagOutput(updatedTags, at: outputURL, source: jobs[item.fileIndex].sourceURL,
                          stampUnread: outputSettings.stampUnread)
                jobs[item.fileIndex].appliedTags = updatedTags
            }

            // Track if any file was reclassified to/from box/folder
            if oldClassification != newClassification &&
               (newClassification == .boxLabel || newClassification == .folderLabel ||
                oldClassification == .boxLabel || oldClassification == .folderLabel) {
                collectionChanged = true
            }
        }

        // Re-run document segmentation with updated classifications
        rebuildSegments(files: jobs.map(\.sourceURL))
        // W37: refresh/strip written Sent With tokens and catalogue relation against the new segmentation.
        reconcileDatesAfterReview(runConfig: runConfig)

        return collectionChanged
    }
}
