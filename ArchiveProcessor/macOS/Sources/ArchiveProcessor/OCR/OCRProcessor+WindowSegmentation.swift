import AppKit
import ArchiveCore
import PDFKit

// MARK: - The window segmenter in the pipeline (W36.seg-opt-review)
//
// For a run whose approach proposes boundaries (`SegmentationPlan.windows`), this stage replaces the per-page
// review: the box and folder photos are confirmed, the window segmenter proposes every gap, the user answers each
// flagged gap one at a time (page n beside page n+1), and then can skim the whole run in the review sheet.
// Design: execution-plans/segmentation/04-options-build.md Part 3 §1 and §5. Nothing here writes an output file:
// the stage only sets `jobs[i].classification`, which the user has reviewed before tagging reads it.

/// A window run that could not finish: why, and whether the run can be stopped and resumed later.
struct WindowStopPrompt: Equatable {
    let message: String
    /// A pending-run manifest exists, so stopping keeps the answers so far for a later resume.
    let canResumeLater: Bool
    var title: String = defaultTitle
    var billedSwitches: [WindowBilledSwitch] = []
    var offersBilledAPI: Bool { !billedSwitches.isEmpty }

    static let defaultTitle = "Segmentation could not finish"
}

enum WindowBilledSwitch: Equatable {
    case openAI
    case claude(ClaudeWindowRoute)

    var name: String {
        switch self {
        case .openAI: "OpenAI API"
        case .claude(.anthropicAPI): "Anthropic API"
        case .claude(.openRouter): "OpenRouter API"
        case .claude: "Claude Code"
        }
    }

    var message: String {
        switch self {
        case .openAI: "Using the OpenAI key will bill unanswered ChatGPT requests for this resume."
        case .claude(.unverifiedClaudeCode):
            "Claude Code may bill its own API key for unanswered Claude requests."
        case .claude: "Using the \(name) will bill unanswered Claude requests for this resume."
        }
    }
}

enum WindowStopChoice: Equatable {
    case useBilledAPI(WindowBilledSwitch)
    /// Every gap the model did not answer is flagged, and the user checks them now.
    case checkMyself
    /// End the run here (resumable when `canResumeLater`).
    case stop
}

enum WindowStageOutcome {
    case done
    /// The run ended here: cancelled, or stopped by the user after a limit or an error.
    case stopped
}

enum RetainedWindowAction {
    case accept, reopen(WindowTaggingReviewPhase), stop
}

/// The flagged pass and its optional skim use the same proposals and edit history.
@MainActor
final class WindowBoundaryReview {
    var pages: WindowStagePages
    var proposals: [GapProposal]
    var baselineResults: [OCRResult?]
    let history: ReviewUndoHistory
    var retainedPages: (jobs: [OCRJob], removed: Set<URL>)?
    var boundaryPages: (jobs: [OCRJob], removed: Set<URL>)?
    var rewind: WindowTaggingReviewPhase?
    var taggingReview: ManualTaggingReview?
    var manualTopology: WindowManualTopology?
    var manualCardIDs: [WindowManualTopology: [UUID]] = [:]
    var manualDatingRotationKey: String?
    var showsSkim = true
    var answeredProposals: [String: GapProposal]?
    var livePostOCRProgress: PostOCRResumeProgress?
    var liveWindows: [WindowKey: WindowAnswer]?
    var liveAnswers: [String: SavedGapAnswer]?
    lazy var collectionNames = CollectionNameReview(history: history)
    var retainsTaggingReview: Bool { retainedPages != nil }

    init(pages: WindowStagePages, proposals: [GapProposal], baselineResults: [OCRResult?],
         history: ReviewUndoHistory? = nil) {
        self.pages = pages
        self.proposals = proposals
        self.baselineResults = baselineResults
        self.history = history ?? ReviewUndoHistory()
    }
}

/// The model replies describe the source images and text. Box and folder choices only
/// affect which of those replies become boundary proposals.
private struct RetainedWindowReplies {
    let pages: WindowStagePages
    let texts: [String]
    let spec: ApproachSpec?
    let localConnection: LocalSegmenter.Connection?
    let answered: [WindowKey: WindowAnswer]
    let initialProposals: [GapProposal]

    func proposals(for candidate: WindowStagePages, texts candidateTexts: [String]) -> [GapProposal]? {
        guard candidate.fileIndices == pages.fileIndices, candidate.urls == pages.urls, candidateTexts == texts else {
            return nil
        }
        if candidate.photoKinds == pages.photoKinds { return initialProposals }
        // The requests don't contain the labels' kinds. Recombine the replies with the confirmed kinds.
        // If the operator chose to check everything after a model failure, keep that conservative fallback.
        let reproducesProposal = OCRProcessor.partialProposals(pages: pages, spec: spec, answered: answered,
                                                                 texts: texts, localConnection: localConnection) == initialProposals
        return OCRProcessor.partialProposals(pages: candidate, spec: reproducesProposal ? spec : nil,
                                             answered: answered, texts: texts, localConnection: localConnection)
    }
}

extension OCRProcessor {
    /// Who segments a run that tags in `tagging` (the run's late output settings) with this config's approach.
    func segmentationPlan(tagging: TaggingMode, runConfig: SessionProcessingConfig?) -> SegmentationPlan {
        SegmentationPlan.resolve(tagging: tagging,
                                 approach: runConfig?.segmentationApproach ?? SegmentationApproach.stored(),
                                 datingEnabled: runConfig?.datingEnabled)
    }

    /// The pages the windows cover: every file not removed, in run order, with its confirmed label kind.
    func windowStagePages(files: [URL]) -> WindowStagePages {
        var idx: [Int] = [], urls: [URL] = [], kinds: [PhotoKind?] = []
        for (i, url) in files.enumerated() where !removedSourceURLs.contains(url) && i < jobs.count {
            idx.append(i)
            urls.append(url)
            switch jobs[i].result?.classification {
            case .boxLabel: kinds.append(.box)
            case .folderLabel: kinds.append(.folder)
            default: kinds.append(nil)
            }
        }
        return WindowStagePages(fileIndices: idx, urls: urls, photoKinds: kinds)
    }

    /// The whole stage. `.stopped` means the caller ends the run where it is. `outputDirectory` and `settings` name
    /// the collection and run the reviewed gaps are recorded for (W46.kit-corrections-store); with no run id nothing
    /// is recorded.
    func runWindowSegmentationStage(files: [URL], approach: SegmentationApproach,
                                    runConfig: SessionProcessingConfig?, outputDirectory: URL,
                                    settings: ResolvedSettingsSnapshot?,
                                    reviewWholeRun: Bool = true,
                                    keepsLivePostOCRProgress: Bool = false,
                                    reviewRotation: (@MainActor () async -> Void)? = nil,
                                    startsWithRotation: Bool = false,
                                    reviewTags: (@MainActor (WindowBoundaryReview) async -> RetainedWindowAction)? = nil) async -> WindowStageOutcome {
        segmentationCheckSummary = nil
        // Read once for the whole stage, so the proposals, the review's heading and the skim agree.
        let partner: SegmentationApproach?
        if approach != .local {
            partner = nil
        } else if let batch = activePendingBatch {
            partner = batch.segmentationPartner
        } else {
            partner = SegmentationApproach.storedLocalPartner()
        }
        if let reviewTags {
            let pages = windowStagePages(files: files)
            let review = WindowBoundaryReview(pages: pages, proposals: [],
                                              baselineResults: pages.fileIndices.map { jobs[$0].result },
                                              history: heldRotationReview?.history)
            review.showsSkim = reviewWholeRun
            if keepsLivePostOCRProgress { review.livePostOCRProgress = PostOCRResumeProgress() }
            windowBoundaryReview = review
            defer {
                if windowBoundaryReview === review {
                    windowBoundaryReview = nil
                    flaggedGapItems = []
                }
            }
            return await reviewRetainedWindow(
                review, files: files, approach: approach, partner: partner, runConfig: runConfig,
                outputDirectory: outputDirectory, settings: settings,
                reviewRotation: reviewRotation, startsWithRotation: startsWithRotation, reviewTags: reviewTags)
        }

        let candidatePages = windowStagePages(files: files)
        let review = WindowBoundaryReview(pages: candidatePages, proposals: [],
                                          baselineResults: candidatePages.fileIndices.map { jobs[$0].result })
        let savedSkim = savedPostOCRProgress.fullSegmentationReview
        review.showsSkim = reviewWholeRun || (savedSkim?.filePaths == files.map { $0.standardizedFileURL.path }
            && savedSkim?.windowTaggingPhase == nil)
        windowBoundaryReview = review
        defer {
            if windowBoundaryReview === review {
                windowBoundaryReview = nil
                flaggedGapItems = []
            }
        }
        guard let replies = await prepareWindowReplies(pages: candidatePages, approach: approach, partner: partner)
        else { return .stopped }
        if startsWithRotation { await reviewRotation?() }
        guard !Task.isCancelled else { return .stopped }
        await showBoxFolderConfirmation(files: files, runConfig: runConfig)
        guard !Task.isCancelled else { return .stopped }

        let pages = windowStagePages(files: files)
        let texts = pages.fileIndices.map { jobs[$0].result?.text ?? "" }
        guard let proposals = replies.proposals(for: pages, texts: texts) else {
            stopAfterFrozenReviewMismatch()
            return .stopped
        }
        review.pages = pages
        review.proposals = proposals
        review.baselineResults = pages.fileIndices.map { jobs[$0].result }
        let rotations = review.baselineResults.map { $0?.rotationDegrees ?? 0 }
        flaggedGapItems = FlaggedReview.items(
            proposals: proposals, pages: pages, rotations: rotations,
            prior: savedWindowAnswers)
        if !flaggedGapItems.isEmpty {
            flaggedGapFocus = flaggedGapItems.firstIndex { $0.answer == nil } ?? 0
            flaggedReviewApproachName = SegmentationOptionsStore.shared?.approach(approach)?.label
                ?? approach.rawValue
            flaggedReviewPartnerName = partner.map { SegmentationOptionsStore.shared?.approach($0)?.label ?? $0.rawValue }
        }
        if !flaggedGapItems.isEmpty {
            guard await waitForWindowFlags() else { return .stopped }
        }

        // Apply every boundary before the optional skim.
        guard applyWindowBoundaryChoices(review) else { return .stopped }
        if review.showsSkim {
            reviewCheckedFileIndices = Set(flaggedGapItems.map { pages.fileIndices[$0.id + 1] })
            reviewSkimNote = FlaggedReview.skimNote(approach, partner: partner, options: SegmentationOptionsStore.shared)
            await showFullSegmentationReview(files: files, runConfig: runConfig, showsDocumentClasses: true)
            reviewCheckedFileIndices = []
            reviewSkimNote = nil
            guard !Task.isCancelled else { return .stopped }
            if !enclosureCoverChoices.isEmpty {
                guard persistWindowSegmentationProgress(covers: enclosureCoverChoices) else { return .stopped }
            }
        }
        let items = flaggedGapItems
        // Without the skim, only the gaps a person answered belong in the review record.
        let answered = Set(items.filter { $0.answer != nil }.map(\.id))
        let reviewedProposals = review.showsSkim ? proposals : proposals.filter { answered.contains($0.gap) }
        if !reviewedProposals.isEmpty {
            let finalAnswers = FlaggedReview.classifications(proposals: proposals, photoKinds: pages.photoKinds,
                                                             answers: items)
            recordReviewedGaps(pages: pages, proposals: reviewedProposals, items: items, afterFlagged: finalAnswers,
                               approach: approach, partner: partner, outputDirectory: outputDirectory, settings: settings)
        }
        rebuildSegments(files: files)
        segmentationCheckSummary = FlaggedReview.summary(items)
        return .done
    }

    private func prepareWindowReplies(pages: WindowStagePages, approach: SegmentationApproach,
                                      partner: SegmentationApproach?) async -> RetainedWindowReplies? {
        stageProgress = .init(.proposingBoundaries)
        defer { stageProgress = nil }
        guard let proposals = await windowProposals(pages: pages, approach: approach, partner: partner),
              !Task.isCancelled, !stopIfMonthlyReadDeclined() else { return nil }
        return RetainedWindowReplies(pages: pages, texts: pages.fileIndices.map { jobs[$0].result?.text ?? "" },
                                     spec: try? SegmentationOptionsStore.shared?.spec(for: approach, partner: partner),
                                     localConnection: activeLocalWindowConnection, answered: savedWindowReplies,
                                     initialProposals: proposals)
    }

    private func waitForWindowFlags() async -> Bool {
        statusMessage = "Check \(flaggedGapItems.count) flagged boundar\(flaggedGapItems.count == 1 ? "y" : "ies")."
        awaitingFlaggedReview = true
        let done = await withCheckedContinuation { flaggedReviewContinuation = $0 }
        return done && !Task.isCancelled
            && persistWindowSegmentationProgress(answers: FlaggedReview.answersByPage(flaggedGapItems))
    }

    /// Keep one skim and flag draft alive while tagging decisions ask to return to it.
    private func reviewRetainedWindow(
        _ review: WindowBoundaryReview, files: [URL], approach: SegmentationApproach, partner: SegmentationApproach?,
        runConfig: SessionProcessingConfig?, outputDirectory: URL, settings: ResolvedSettingsSnapshot?,
        reviewRotation: (@MainActor () async -> Void)?,
        startsWithRotation: Bool,
        reviewTags: @MainActor (WindowBoundaryReview) async -> RetainedWindowAction
    ) async -> WindowStageOutcome {
        review.retainedPages = (jobs, removedSourceURLs)
        defer {
            finishRetainedPageReview()
            reviewCheckedFileIndices = []
            reviewSkimNote = nil
            if manualTaggingReview === review.taggingReview { manualTaggingReview = nil }
            if automaticReview?.history === review.history { automaticReview = nil }
        }
        let paths = files.map { $0.standardizedFileURL.path }
        let saved = savedPostOCRProgress.fullSegmentationReview.flatMap { $0.filePaths == paths ? $0 : nil }
        var phase = saved?.windowTaggingPhase ?? .labels
        review.answeredProposals = saved?.windowFlaggedProposals
        if !prepareRetainedWindowLabels(files: files, saved: savedPostOCRProgress.boxFolderConfirmation) {
            guard phase != .frozen, !phase.opensRotation else {
                stopAfterFrozenReviewMismatch()
                return .stopped
            }
            if phase != .labels { review.answeredProposals = [:] }
            phase = .labels
        }
        // Reuse the same raw window votes after a label edit or a trip back from tagging.
        guard let replies = await prepareWindowReplies(pages: windowStagePages(files: files),
                                                       approach: approach, partner: partner) else { return .stopped }
        if startsWithRotation {
            await reviewRotation?()
            guard !Task.isCancelled else { return .stopped }
            review.retainedPages = (jobs, removedSourceURLs)
        }
        if phase == .skim { review.showsSkim = true }
        var hasDraft = false
        reviewSkimNote = FlaggedReview.skimNote(approach, partner: partner, options: SegmentationOptionsStore.shared)
        while !Task.isCancelled {
            guard let original = review.retainedPages else { return .stopped }
            jobs = original.jobs
            removedSourceURLs = original.removed
            collectionSegments = []
            if phase.opensRotation {
                guard let reviewRotation, heldRotationReview?.history === review.history else {
                    stopAfterFrozenReviewMismatch()
                    return .stopped
                }
                let rows = documentReviewItems
                await reviewRotation()
                guard !Task.isCancelled else { return .stopped }
                // Keep the same skim row IDs when the rotation preview gives the rows back.
                documentReviewItems = rows.map { row in
                    var updated = row
                    if jobs.indices.contains(row.fileIndex), jobs[row.fileIndex].sourceURL == row.fileURL {
                        updated.rotationDegrees = jobs[row.fileIndex].result?.rotationDegrees ?? row.rotationDegrees
                    }
                    return updated
                }
                phase = phase == .rotationBeforeLabels ? .labels : .skim
            }
            let fromLabels = phase == .labels
            if fromLabels {
                if !boxFolderConfirmItems.isEmpty {
                    guard persistRetainedWindowSelection(.labels) else { return .stopped }
                    review.rewind = nil
                    await waitForRetainedWindowLabels()
                    guard !Task.isCancelled else { return .stopped }
                    if let target = review.rewind {
                        phase = target
                        continue
                    }
                }
                phase = .flags
                guard persistRetainedWindowSelection(.flags) else { return .stopped }
            }
            guard installRetainedWindowLabels() else { return .stopped }
            let pages = windowStagePages(files: files)
            let texts = pages.fileIndices.map { jobs[$0].result?.text ?? "" }
            guard let proposals = replies.proposals(for: pages, texts: texts) else {
                stopAfterFrozenReviewMismatch()
                return .stopped
            }
            review.proposals = proposals
            review.pages = pages
            review.baselineResults = pages.fileIndices.map { jobs[$0].result }
            refreshRetainedFlaggedGaps(review, approach: approach, partner: partner, fromLabels: fromLabels)
            if phase != .flags, !FlaggedReview.isComplete(flaggedGapItems) {
                guard phase != .frozen else {
                    stopAfterFrozenReviewMismatch()
                    return .stopped
                }
                phase = .flags
            }
            let opensFlags = phase == .flags && !flaggedGapItems.isEmpty
            guard applyWindowBoundaryChoices(review) else { return .stopped }
            review.boundaryPages = (jobs, removedSourceURLs)
            if !hasDraft || phase == .flags {
                let restored = !hasDraft && phase != .flags ? saved : nil
                prepareRetainedWindowSkim(files: files, saved: restored, preserveRows: hasDraft)
                hasDraft = true
            }
            if phase == .flags || phase == .skim {
                review.rewind = nil
                if opensFlags || review.showsSkim {
                    guard persistRetainedWindowSelection(opensFlags ? .flags : .skim) else { return .stopped }
                    await waitForWindowSkim(runConfig: runConfig, opensFlags: opensFlags)
                }
                guard !Task.isCancelled else { return .stopped }
                if let target = review.rewind {
                    phase = target
                    continue
                }
                guard persistRetainedWindowSelection(.tagging) else { return .stopped }
            }
            installRetainedPageDecisions()
            rebuildSegments(files: files)
            review.rewind = nil
            let action = await reviewTags(review)
            guard !Task.isCancelled else { return .stopped }
            switch action {
            case .reopen(let target):
                phase = target
                continue
            case .stop: return .stopped
            case .accept: break
            }
            let items = flaggedGapItems
            let classes = FlaggedReview.classifications(proposals: review.proposals, photoKinds: review.pages.photoKinds,
                                                        answers: items)
            pendingWindowGapRecord = windowGapRequest(pages: review.pages, proposals: review.proposals, items: items,
                                                      afterFlagged: classes, approach: approach, partner: partner,
                                                      outputDirectory: outputDirectory, settings: settings)
            segmentationCheckSummary = FlaggedReview.summary(items)
            return .done
        }
        return .stopped
    }

    private func refreshRetainedFlaggedGaps(_ review: WindowBoundaryReview, approach: SegmentationApproach,
                                            partner: SegmentationApproach?, fromLabels: Bool) {
        let pages = review.pages
        let proposals = Dictionary(uniqueKeysWithValues: review.proposals.filter { $0.flagged && !$0.fixed }.map {
            (pages.urls[$0.gap + 1].path, $0)
        })
        let saved = savedWindowAnswers
        if review.answeredProposals == nil {
            // Compatibility for a run saved before its checked proposals were recorded separately.
            review.answeredProposals = proposals.filter { saved[$0.key] != nil }
        }
        let matching = saved.filter { path, _ in
            guard let proposal = proposals[path] else { return false }
            return review.answeredProposals?[path] == proposal
        }
        let previous = flaggedGapItems.indices.contains(flaggedGapFocus) ? flaggedGapItems[flaggedGapFocus].id : nil
        let rotations = pages.fileIndices.map { jobs[$0].result?.rotationDegrees ?? 0 }
        flaggedGapItems = FlaggedReview.items(proposals: review.proposals, pages: pages, rotations: rotations,
                                             prior: matching)
        let retainedFocus = previous.flatMap { gap in flaggedGapItems.firstIndex { $0.id == gap } }
        flaggedGapFocus = (fromLabels ? nil : retainedFocus) ?? flaggedGapItems.firstIndex { $0.answer == nil } ?? 0
        flaggedReviewApproachName = SegmentationOptionsStore.shared?.approach(approach)?.label ?? approach.rawValue
        flaggedReviewPartnerName = partner.map { SegmentationOptionsStore.shared?.approach($0)?.label ?? $0.rawValue }
        reviewCheckedFileIndices = Set(flaggedGapItems.map { pages.fileIndices[$0.id + 1] })
    }

    private func applyWindowBoundaryChoices(_ review: WindowBoundaryReview, updateSkim: Bool = false) -> Bool {
        let pages = review.pages
        let rows = zip(pages.fileIndices, pages.urls)
        guard rows.allSatisfy({ index, url in
            jobs.indices.contains(index) && jobs[index].sourceURL == url
                && (!updateSkim || (documentReviewItems.indices.contains(index)
                    && documentReviewItems[index].fileURL == url))
        }) else {
            cancel()
            return false
        }
        let classifications = FlaggedReview.classifications(
            proposals: review.proposals, photoKinds: pages.photoKinds, answers: flaggedGapItems)
        for (offset, index) in pages.fileIndices.enumerated() {
            let classification = classifications[offset]
            jobs[index].classification = classification
            if let result = jobs[index].result {
                jobs[index].result = result.with(classification: classification, rotationDegrees: result.rotationDegrees,
                                                 preservingEnclosureFrom: review.baselineResults[offset])
            }
            if updateSkim { documentReviewItems[index].classification = classification }
        }
        return true
    }

    /// Record every gap the review settled in the collection's review records, for the training kit. The pages are
    /// hashed and the file written off the main actor; a failure is logged and never stops the run.
    private func recordReviewedGaps(pages: WindowStagePages, proposals: [GapProposal], items: [FlaggedGapItem],
                                    afterFlagged: [DocumentClassification], approach: SegmentationApproach,
                                    partner: SegmentationApproach?, outputDirectory: URL,
                                    settings: ResolvedSettingsSnapshot?) {
        guard let request = windowGapRequest(pages: pages, proposals: proposals, items: items,
                                             afterFlagged: afterFlagged, approach: approach, partner: partner,
                                             outputDirectory: outputDirectory, settings: settings) else { return }
        Task.detached(priority: .utility) { ReviewCorrections.recordGaps(request) }
    }

    private func windowGapRequest(pages: WindowStagePages, proposals: [GapProposal], items: [FlaggedGapItem],
                                  afterFlagged: [DocumentClassification], approach: SegmentationApproach,
                                  partner: SegmentationApproach?, outputDirectory: URL,
                                  settings: ResolvedSettingsSnapshot?) -> ReviewCorrections.GapRequest? {
        guard let runID = settings?.runID, !proposals.isEmpty else { return nil }
        let final = zip(pages.fileIndices, pages.urls).map { i, url -> DocumentClassification? in
            removedSourceURLs.contains(url) || jobs[i].status == .removed ? nil : jobs[i].classification
        }
        return ReviewCorrections.GapRequest(
            runID: runID, recordedAt: Date(), settings: settings, outputDirectory: outputDirectory,
            approach: approach.rawValue, partner: partner?.rawValue, urls: pages.urls,
            outputs: pages.urls.map { outputURLMap[$0] }, proposals: proposals, flagged: items,
            afterFlagged: afterFlagged, final: final)
    }

    /// The approach's proposal for every gap, or nil when the run stops here. A usage limit or an error that no
    /// window can get past asks the user whether to check the unanswered gaps themselves or stop.
    private func windowProposals(pages: WindowStagePages, approach: SegmentationApproach,
                                 partner: SegmentationApproach?, approvedOpenAI: Bool = false,
                                 approvedClaude: ClaudeWindowRoute? = nil) async -> [GapProposal]? {
        let spec: ApproachSpec
        do {
            guard let options = SegmentationOptionsStore.shared else { throw SegmentationOptionsError.missingResource }
            // The 2B beside the online model the user chose: only the gaps where the two disagree are put to the
            // user (W46.seg-review-rule). A partner that cannot run stops the run with what it needs, like any voter.
            spec = try options.spec(for: approach, partner: partner)
        } catch {
            return await stopOrCheckAll(pages: pages, spec: nil, answered: [:],
                                        message: error.localizedDescription)
        }
        let localConnection = activeLocalWindowConnection
        let localVoters = Set(spec.voters.filter { $0.provider == .local }.map(\.name))
        let prior = savedWindowReplies.filter { key, _ in
            !localVoters.contains(key.voter) || (localConnection != nil && key.localConnection == localConnection)
        }
        let windows = WindowLayout.windows(pageCount: pages.urls.count, pages: spec.windowPages,
                                           stride: spec.windowStride)
        func hasUnansweredWindows(_ voter: WindowVoter, answers: [WindowKey: WindowAnswer]) -> Bool {
            windows.contains { window in
                answers[WindowKey(voter: voter, pages: pages.urls.count,
                                  window: window, localConnection: localConnection)] == nil
            }
        }
        func pendingProviders(_ answers: [WindowKey: WindowAnswer]) -> Set<WindowProvider> {
            Set(spec.voters.filter { hasUnansweredWindows($0, answers: answers) }.map(\.provider))
        }
        let providers = pendingProviders(prior)
        if (isResumingWindowSegmentation || windowBoundaryReview?.retainsTaggingReview == true), providers.isEmpty {
            let texts = pages.fileIndices.map { jobs[$0].result?.text ?? "" }
            return Self.partialProposals(pages: pages, spec: spec, answered: prior, texts: texts,
                                         localConnection: localConnection)
        }
        if providers.contains(.local), localConnection == nil {
            return await stopOrCheckAll(pages: pages, spec: spec, answered: prior,
                                        message: LocalSegmenter.missingRunConnection)
        }

        let savedChatGPT = activeChatGPTWindowRoute
        let savedClaude = activeClaudeWindowRoute
        let chatGPTPreference = ChatGPTRoute.stored()
        let canOfferAnthropic = isResumingWindowSegmentation && approvedClaude == nil
            && savedClaude?.usesCLI == true && providers.contains(.anthropic)
            && ClaudeRoute.stored() == .apiKey && KeychainHelper.exists(account: LLMProvider.anthropic.rawValue)
        func stopOrSwitch(message: String, answered: [WindowKey: WindowAnswer],
                          title: String = WindowStopPrompt.defaultTitle,
                          requiredSwitch: WindowBilledSwitch? = nil) async -> [GapProposal]? {
            let pending = pendingProviders(answered)
            let canSwitchChatGPT = isResumingWindowSegmentation && !approvedOpenAI && pending.contains(.openai)
                && chatGPTPreference == .apiKey && (savedChatGPT == .plan || savedChatGPT == .codexCLI)
                && KeychainHelper.exists(account: LLMProvider.openai.rawValue)
            let canSwitchClaude = canOfferAnthropic && pending.contains(.anthropic)
            let eligible: [WindowBilledSwitch] = [canSwitchClaude ? .claude(.anthropicAPI) : nil,
                                                 canSwitchChatGPT ? .openAI : nil].compactMap { $0 }
            let offers = requiredSwitch.map { [$0] } ?? eligible
            let choice = await askWindowStop(message: message, title: title, billedSwitches: offers)
            if case .useBilledAPI(let offer) = choice, offers.contains(offer) {
                switch offer {
                case .openAI:
                    return await windowProposals(pages: pages, approach: approach, partner: partner,
                                                 approvedOpenAI: true, approvedClaude: approvedClaude)
                case .claude(let route):
                    return await windowProposals(pages: pages, approach: approach, partner: partner,
                                                 approvedOpenAI: approvedOpenAI, approvedClaude: route)
                }
            }
            return finishWindowStop(choice, pages: pages, spec: spec, answered: answered, message: message)
        }
        // The Claude plan's meter and pauses (W36.seg-opt-subscription). Used only if Claude goes by the plan.
        let calibration = PlanCalibrationStore.load()
        let notional = SegmentationRow.planNotionalUSD(partner ?? approach, options: SegmentationOptionsStore.shared,
                                                       pageCount: pages.urls.count) ?? 0
        let gate = PlanRunGate(
            pagesPerCall: spec.windowStride, folderNotionalUSD: notional,
            calibrated: calibration.fiveHourPointsPerUSD != nil,
            pageVoter: spec.voters.first { $0.provider == .anthropic }?.name) { [weak self] prompt in
                await self?.askPlanCheck(prompt) ?? false
            }
        let claudeBinary = ClaudeCLIBilling.binaryPath()
        var routes = SegmentationRoutes.current(chatGPTRoute: approvedOpenAI ? .apiKey : savedChatGPT,
                                                localModelID: localConnection?.modelID)
        routes.hasClaudeCLI = claudeBinary != nil
        routes.localPartner = partner
        let transport: any WindowTransport
        let injected = windowTransportOverride.map({ Result<any WindowTransport, WindowStageTransport.Missing>.success($0) })
            ?? windowTransportFactory?(spec, gate)
        var boundClaude = approvedClaude ?? savedClaude
        if injected == nil, providers.contains(.anthropic) {
            if boundClaude?.usesCLI ?? routes.claudeUsesCLI {
                routes.claudeBilling = await ClaudeCLIUsage.shared.refresh(binary: claudeBinary, force: true)
            }
            guard !Task.isCancelled else { return nil }
            if boundClaude == nil {
                boundClaude = WindowStageTransport.selectedClaudeRoute(in: spec, routes: routes)
                if isResumingWindowSegmentation {
                    guard let selected = boundClaude else {
                        return await stopOrSwitch(message: "Restore a Claude connection to resume segmentation.",
                                                  answered: prior)
                    }
                    if selected != .plan {
                        let offer = WindowBilledSwitch.claude(selected)
                        return await stopOrSwitch(message: "This interrupted run did not record its Claude connection.",
                                                  answered: prior, title: "Use \(offer.name)?", requiredSwitch: offer)
                    }
                }
            }
            if boundClaude == .unverifiedClaudeCode {
                if routes.claudeBilling == .subscription {
                    boundClaude = .plan
                } else if isResumingWindowSegmentation, approvedClaude == nil {
                    let offer = WindowBilledSwitch.claude(canOfferAnthropic ? .anthropicAPI : .unverifiedClaudeCode)
                    return await stopOrSwitch(message: "Claude Code could not confirm a subscription for this resumed run.",
                                              answered: prior, title: "Use \(offer.name)?", requiredSwitch: offer)
                }
            }
            if boundClaude == .plan, routes.claudeBilling != .subscription {
                return await stopOrSwitch(message: "Claude Code could not confirm the saved Claude plan connection.",
                                          answered: prior)
            }
            // The spend estimate and the transport use the same connection for any remaining Claude windows.
            if let boundClaude {
                routes.claudeRoute = boundClaude.usesCLI ? .plan : .apiKey
                if !boundClaude.usesCLI { routes.hasClaudeCLI = false }
                if boundClaude == .openRouter { routes.hasAnthropicKey = false }
            }
        }
        guard !Task.isCancelled else { return nil }
        switch injected ?? WindowStageTransport.current(
            spec, claudeBinary: routes.claudeUsesCLI ? claudeBinary : nil,
            claudeBilling: routes.claudeBilling, claudeRoute: routes.claudeUsesCLI ? .plan : .apiKey,
            chatGPTRoute: routes.chatGPTRoute, allowChatGPTPlanFallback: savedChatGPT == nil && !approvedOpenAI,
            gate: gate, checkClaudeBilling: monthlySpend != nil || boundClaude == .plan,
            boundClaude: boundClaude, localConnection: localConnection, requiredProviders: providers
        ) {
        case .success(let t): transport = t
        case .failure(let missing):
            return await stopOrSwitch(message: missing.description, answered: prior)
        }
        if isResumingWindowSegmentation, savedChatGPT == nil, !approvedOpenAI, providers.contains(.openai),
           (transport as? RoutingWindowTransport)?.routes[.openai] is APIWindowTransport {
            return await stopOrSwitch(
                message: "This interrupted run did not record its ChatGPT connection.",
                answered: prior, title: "Use the billed OpenAI API?", requiredSwitch: .openAI)
        }

        var routeNotes: [String] = []
        if Self.usesPlan(transport), let share = calibration.estimate(notionalUSD: notional) {
            routeNotes.append("Claude plan: \(share)")
        }
        // OpenAI requires the app to say when the ChatGPT plan powers the requests (W36.seg-opt-siwc).
        if Self.usesChatGPTPlan(transport) { routeNotes.append("Using ChatGPT plan") }
        if (transport as? RoutingWindowTransport)?.routes[.openai] is CodexWindowTransport {
            routeNotes.append("Using Codex CLI")
        }
        let routeNote = routeNotes.isEmpty ? nil : routeNotes.joined(separator: " · ")
        stageProgress = .init(.proposingBoundaries, detail: routeNote)
        // Keep this run's ratio for the next folder, however the windows end (usage.md step 5).
        defer {
            Task {
                let records = await gate.records
                if !records.isEmpty { PlanCalibrationStore.recordRun(records) }
            }
        }
        // A single-page PDF input was converted to a temporary JPEG for OCR; the windows read that image.
        let urls = pages.urls.map { pdfToImageMap[$0] ?? $0 }
        let texts = pages.fileIndices.map { jobs[$0].result?.text ?? "" }
        let longEdge = spec.thumbnailLongEdgePx, otherEdges = spec.otherLongEdges
        let loaded: [PageInput?] = await Task.detached(priority: .userInitiated) {
            zip(urls, texts).map { url, text in
                guard var page = Self.windowPage(url: url, text: text, longEdge: longEdge) else { return nil }
                for edge in otherEdges {
                    guard let other = Self.windowPage(url: url, text: text, longEdge: edge) else { return nil }
                    page.otherSizes[edge] = other.jpeg
                }
                return page
            }
        }.value
        if let bad = loaded.firstIndex(where: { $0 == nil }) {
            return await stopOrCheckAll(pages: pages, spec: spec, answered: prior,
                                        message: "Could not read \(pages.urls[bad].lastPathComponent) for the model.")
        }

        guard !Task.isCancelled else { return nil }
        let estimatedSpend: Double?
        if monthlySpend != nil, !providers.isEmpty, pages.urls.count > 1, let options = SegmentationOptionsStore.shared {
            let row = SegmentationRow.make(approach, options: options, pageCount: pages.urls.count,
                                           routes: routes, requiredProviders: providers)
            estimatedSpend = row.costUnconfirmed ? nil : (row.apiDollars ?? 0)
        } else {
            estimatedSpend = 0
        }
        guard reserveMonthlySpend(estimatedSpend, for: "document segmentation") else { return nil }
        do {
            let keys = Set(spec.voters.flatMap { voter in
                windows.map { WindowKey(voter: voter, pages: pages.urls.count, window: $0,
                                        localConnection: localConnection) }
            })
            stageProgress = .init(.proposingBoundaries, completed: keys.intersection(prior.keys).count,
                                  total: keys.count, detail: routeNote)
            // A model on this Mac reads one window at a time (one model, one GPU), as the local OCR route reads pages.
            let onThisMac = spec.voters.allSatisfy { $0.provider == .local }
            let result = try await WindowSegmenter(transport: transport, localConnection: localConnection,
                                                   maxConcurrent: onThisMac ? 1 : 3)
                .segment(pages: loaded.compactMap { $0 }, photoKinds: pages.photoKinds, approach: spec,
                         answered: prior) { [weak self] answered in
                    // Each window as it lands, so a crash mid-run re-asks only the windows in flight. Not after a
                    // Stop: cancel() has already cleared the run, and a late answer must not reach the next one.
                    guard !Task.isCancelled else { return }
                    await self?.saveWindowProgress(answered, counting: keys)
                }
            guard persistWindowSegmentationProgress(windows: result.answered) else { return nil }
            return result.proposals
        } catch WindowSegmenterError.usageLimit(let reset, let message, let answered) {
            guard persistWindowSegmentationProgress(windows: answered) else { return nil }
            let when = reset.map { " It resets \(Self.windowResetFormatter.string(from: $0))." } ?? ""
            return await stopOrSwitch(message: "The model's usage limit was reached.\(when) \(message.suffix(200))",
                                      answered: answered)
        } catch WindowSegmenterError.paused(let reset, let message, let answered) {
            guard persistWindowSegmentationProgress(windows: answered) else { return nil }
            let when = reset.map { " It resets \(Self.windowResetFormatter.string(from: $0))." } ?? ""
            return await stopOrSwitch(message: message + when, answered: answered, title: "Segmentation paused")
        } catch WindowSegmenterError.fatal(let message, let answered) {
            guard persistWindowSegmentationProgress(windows: answered) else { return nil }
            return await stopOrSwitch(message: message, answered: answered)
        } catch {
            if Task.isCancelled || error is CancellationError { return nil }
            return await stopOrSwitch(message: "\(error)", answered: prior)
        }
    }

    /// One page for the windows. A pre-OCRed input is a PDF, whose first page is rendered at the long edge.
    private func saveWindowProgress(_ replies: [WindowKey: WindowAnswer], counting keys: Set<WindowKey>) {
        guard persistWindowSegmentationProgress(windows: replies) else { return }
        stageProgress = .init(.proposingBoundaries, completed: keys.intersection(replies.keys).count,
                              total: keys.count, detail: stageProgress?.detail)
    }

    nonisolated static func windowPage(url: URL, text: String, longEdge: Int) -> PageInput? {
        autoreleasepool {
            CloudDrivePolicy.withLocalFile(url) {
                guard url.pathExtension.lowercased() == "pdf" else {
                    return PageInput.load(imageURL: url, text: text, longEdge: longEdge)
                }
                guard let document = PDFDocument(url: url), let page = document.page(at: 0) else { return nil }
                defer { withExtendedLifetime(document) {} }
                let box = page.bounds(for: .mediaBox)
                let scale = CGFloat(longEdge) / max(box.width, box.height, 1)
                let image = page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
                guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                      let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { return nil }
                return PageInput(jpeg: jpeg, text: text)
            }
        }
    }

    private static let windowResetFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    /// Ask the user (§2 Failure): check every unanswered gap now, or stop. Stopping keeps the answers so far in
    /// the run's manifest, so a resume asks the model only for the rest.
    private func stopOrCheckAll(pages: WindowStagePages, spec: ApproachSpec?,
                                answered: [WindowKey: WindowAnswer], message: String,
                                title: String = WindowStopPrompt.defaultTitle) async -> [GapProposal]? {
        let choice = await askWindowStop(message: message, title: title)
        return finishWindowStop(choice, pages: pages, spec: spec, answered: answered, message: message)
    }

    private var canResumeWindowStage: Bool {
        activePendingRun != nil || activePendingBatch?.usesWindowSegmentation == true
    }

    private func askWindowStop(message: String, title: String, billedSwitches: [WindowBilledSwitch] = []) async -> WindowStopChoice? {
        // A cancelled task must not arm a new prompt after Stop released the old one.
        guard !Task.isCancelled, !stopIfMonthlyReadDeclined() else { return nil }
        windowStopPrompt = WindowStopPrompt(message: message, canResumeLater: canResumeWindowStage,
                                           title: title, billedSwitches: billedSwitches)
        let choice = await withCheckedContinuation { continuation in
            windowStopContinuation = continuation
        }
        windowStopPrompt = nil
        return Task.isCancelled ? nil : choice
    }

    private func finishWindowStop(_ choice: WindowStopChoice?, pages: WindowStagePages, spec: ApproachSpec?,
                                  answered: [WindowKey: WindowAnswer], message: String) -> [GapProposal]? {
        switch choice {
        case .checkMyself:
            return Self.partialProposals(pages: pages, spec: spec, answered: answered,
                                         texts: pages.fileIndices.map { jobs[$0].result?.text ?? "" },
                                         localConnection: activeLocalWindowConnection)
        case .stop:
            stopRunAfterWindowStage(message: message, resumable: canResumeWindowStage)
            return nil
        case .useBilledAPI, nil:
            return nil
        }
    }

    /// The proposals the answered windows make; every gap no window answered is flagged with confidence 0, and an
    /// approach that sends no images flags the gaps beside a page with no text in `texts`, as a whole run does.
    nonisolated static func partialProposals(pages: WindowStagePages, spec: ApproachSpec?,
                                             answered: [WindowKey: WindowAnswer],
                                             texts: [String],
                                             localConnection: LocalSegmenter.Connection? = nil) -> [GapProposal] {
        let n = pages.urls.count
        guard let spec else {
            return WindowCombiner.proposals(photoKinds: pages.photoKinds, voters: [Array(repeating: nil, count: max(0, n - 1))],
                                            rule: .min, level: 1)
        }
        let windows = WindowLayout.windows(pageCount: n, pages: spec.windowPages, stride: spec.windowStride)
        let verdicts = spec.voters.map { v in
            WindowCombiner.voterVerdicts(pageCount: n, windows: windows, answers: Dictionary(
                uniqueKeysWithValues: windows.compactMap { w in
                    guard v.provider != .local || localConnection != nil else { return nil }
                    return answered[WindowKey(voter: v, pages: n, window: w, localConnection: localConnection)]
                        .map { (w, $0) }
                }))
        }
        return WindowCombiner.flaggingTextless(
            WindowCombiner.proposals(photoKinds: pages.photoKinds, voters: verdicts, rule: spec.rule,
                                     level: spec.level),
            texts: texts, approach: spec)
    }

    /// Called by the stop prompt.
    func answerWindowStop(_ choice: WindowStopChoice) {
        if case .useBilledAPI(let route) = choice, windowStopPrompt?.billedSwitches.contains(route) != true { return }
        windowStopContinuation?.resume(returning: choice)
        windowStopContinuation = nil
    }

    /// The plan route's first measurement on this account (usage.md step 3): show the folder's share and ask
    /// whether to go on. False when the run is cancelled meanwhile.
    func askPlanCheck(_ prompt: PlanCheckPrompt) async -> Bool {
        // The gate cancels this call when the window waiting on it is cancelled (the run stopped), so a dialog
        // already up is taken down, and one not yet shown never is.
        guard !Task.isCancelled else { return false }
        planCheckContinuation?.resume(returning: false)
        planCheckPrompt = prompt
        let goOn = await withTaskCancellationHandler {
            await withCheckedContinuation { planCheckContinuation = $0 }
        } onCancel: {
            Task { @MainActor [weak self] in self?.answerPlanCheck(goOn: false) }
        }
        planCheckPrompt = nil
        return goOn
    }

    /// Called by the plan-check alert.
    func answerPlanCheck(goOn: Bool) {
        planCheckContinuation?.resume(returning: goOn)
        planCheckContinuation = nil
    }

    /// Whether any of a run's Claude windows go by the plan.
    nonisolated static func usesPlan(_ t: any WindowTransport) -> Bool {
        if let claude = t as? LocalAgentWindowTransport { return claude.billing == .subscription }
        return (t as? RoutingWindowTransport)?.routes.values.contains {
            ($0 as? LocalAgentWindowTransport)?.billing == .subscription
        } ?? false
    }

    /// Whether a run's ChatGPT windows go by the user's ChatGPT plan.
    nonisolated static func usesChatGPTPlan(_ t: any WindowTransport) -> Bool {
        if t is ChatGPTPlanWindowTransport { return true }
        return (t as? RoutingWindowTransport)?.routes.values.contains { $0 is ChatGPTPlanWindowTransport } ?? false
    }

    /// Record a flag choice against the same pair shown when its history entry was created.
    /// An unanswered gap removes its saved entry so Resume asks it again.
    @discardableResult
    func setFlaggedGapAnswer(_ answer: FlaggedGapAnswer?, for item: FlaggedGapItem, at index: Int) -> Bool {
        let fromTagging = isReplayingFromWindowTagging
        guard awaitingFlaggedReview || fromTagging || (awaitingDocumentReview && windowBoundaryReview?.history.isReplaying == true),
              let liveIndex = matchingFlaggedGap(item, at: index),
              flaggedGapItems[liveIndex].answer != answer else { return false }
        let path = item.rightURL.path
        let review = windowBoundaryReview
        let oldInputs = review?.answeredProposals
        if let review, review.retainsTaggingReview, review.proposals.indices.contains(item.id) {
            review.answeredProposals?[path] = answer == nil ? nil : review.proposals[item.id]
        }
        guard persistWindowSegmentationProgress(answers: answer.map { [path: SavedGapAnswer($0)] },
                                                clearingAnswer: answer == nil ? path : nil,
                                                invalidateSkim: true,
                                                retainedSelection: retainedWindowSelection(.flags)) else {
            review?.answeredProposals = oldInputs
            return false
        }
        flaggedGapItems[liveIndex].answer = answer
        flaggedGapFocus = liveIndex
        if fromTagging {
            requestRetainedWindowRewind(.flags)
        } else if awaitingDocumentReview {
            awaitingDocumentReview = false
            awaitingFlaggedReview = true
        }
        return true
    }

    private func matchingFlaggedGap(_ item: FlaggedGapItem, at index: Int) -> Int? {
        func matches(_ candidate: FlaggedGapItem) -> Bool {
            var previous = item
            previous.answer = candidate.answer
            return previous == candidate
        }
        if flaggedGapItems.indices.contains(index), matches(flaggedGapItems[index]) { return index }
        return flaggedGapItems.firstIndex(where: matches)
    }

    /// Done and a later skim redo can both return to the same suspended document review.
    @discardableResult
    func returnToWindowSkim() -> Bool {
        guard awaitingFlaggedReview, documentReviewContinuation != nil, let review = windowBoundaryReview,
              FlaggedReview.isComplete(flaggedGapItems),
              applyWindowBoundaryChoices(review, updateSkim: true) else { return false }
        if review.retainsTaggingReview {
            review.boundaryPages = (jobs, removedSourceURLs)
            guard persistRetainedWindowSelection(.skim) else { return false }
        }
        awaitingFlaggedReview = false
        awaitingDocumentReview = true
        return true
    }

    /// Called by the flagged pass's Done (only enabled when every gap is answered).
    func confirmFlaggedReview(reviewAllPages: Bool = false) {
        guard awaitingFlaggedReview, FlaggedReview.isComplete(flaggedGapItems) else { return }
        if reviewAllPages { windowBoundaryReview?.showsSkim = true }
        if documentReviewContinuation != nil {
            if windowBoundaryReview?.showsSkim == false, let review = windowBoundaryReview {
                guard applyWindowBoundaryChoices(review, updateSkim: true) else { return }
                review.boundaryPages = (jobs, removedSourceURLs)
                awaitingFlaggedReview = false
                closeDocumentReview()
            } else {
                _ = returnToWindowSkim()
            }
            return
        }
        awaitingFlaggedReview = false
        flaggedReviewContinuation?.resume(returning: true)
        flaggedReviewContinuation = nil
    }

    /// Resume whichever stage continuation is waiting, as the run is cancelled (`cancel()`).
    func releaseWindowStageContinuations() {
        awaitingFlaggedReview = false
        flaggedReviewContinuation?.resume(returning: false)
        flaggedReviewContinuation = nil
        if windowBoundaryReview != nil {
            windowBoundaryReview = nil
            flaggedGapItems = []
            reviewSkimNote = nil
            reviewCheckedFileIndices = []
        }
        windowStopPrompt = nil
        windowStopContinuation?.resume(returning: .stop)
        windowStopContinuation = nil
        planCheckPrompt = nil
        planCheckContinuation?.resume(returning: false)
        planCheckContinuation = nil
        segmentationCheckSummary = nil
    }

    /// End the run after the user chose Stop: the OCR is done and saved, so a pending-run manifest stays on disk
    /// for the Resume control.
    private func stopRunAfterWindowStage(message: String, resumable: Bool) {
        // Cancel the run's task so every caller's cancellation guard ends it here (the pre-OCRed path returns to
        // a success tail that only those guards stop), and no completion is recorded.
        processingTask?.cancel()
        processingTask = nil
        activeRunHistory = nil
        activePendingRun = nil
        activePendingBatch = nil
        isProcessing = false
        cleanupTempFiles()
        checkForPendingBatch()
        statusMessage = "Stopped before segmentation: \(message)"
            + (resumable ? " Resume the run to continue where it stopped." : "")
    }
}

#if DEBUG
extension OCRProcessor {
    /// UI test only (`-APUITestScanMemory <window> <pages>`, W50.beta2-proc-r5-interactive-memory-followup): one review
    /// window over `pages` synthetic 2448 x 3264 JPEG scans (the size of a phone scan) in this app's own temporary
    /// directory, every second one turned a quarter, so a UI test can step through them and read what the app keeps.
    /// `seg` Segment & Tag, `tag` Manual Tagging Review, `labels` Confirm Box & Folder Labels, `docs` Document
    /// Segmentation Review. The app's current and lifetime-peak physical footprint, in MB, is shown in
    /// `uiTestFlaggedResult` every half second. No run, OCR, model call or output is involved.
    func _uiTestShowScanMemory(window: String, pages: Int) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("APUITestScanMemory-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in
            let urls = await Task.detached(priority: .userInitiated) {
                (1...pages).compactMap { Self.uiTestScan(number: $0, in: dir) }
            }.value
            func turn(_ index: Int) -> Int { index % 2 == 1 ? 90 : 0 }
            func reviewItems(_ classification: DocumentClassification) -> [DocumentReviewItem] {
                urls.enumerated().map {
                    DocumentReviewItem(fileIndex: $0, fileName: $1.lastPathComponent, fileURL: $1,
                                       classification: classification, rotationDegrees: turn($0))
                }
            }
            switch window {
            case "tag":
                manualTagSegments = [ManualTagSegment(segmentIndex: 0, images: urls.enumerated().map {
                    ManualTagImage(url: $1, rotationDegrees: turn($0), isContext: false)
                })]
                currentManualIndex = 0
                awaitingManualTagging = true
            case "labels":
                boxFolderConfirmItems = reviewItems(.folderLabel)
                awaitingBoxFolderConfirmation = true
            case "docs":
                documentReviewItems = reviewItems(.documentStart)
                awaitingDocumentReview = true
            default:
                manualSegImages = urls.enumerated().map {
                    ManualSegImage(fileIndex: $0, url: $1, rotationDegrees: turn($0), kind: .document)
                }
                manualSegFocus = 0
                awaitingManualSegTag = true
            }
            while true {
                var info = rusage_info_v4()
                let status = withUnsafeMutablePointer(to: &info) { pointer in
                    pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                        proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
                    }
                }
                if status == 0 {
                    uiTestFlaggedResult = "memory pages=\(urls.count) now=\(info.ri_phys_footprint / 1_000_000)"
                        + " peak=\(info.ri_lifetime_max_phys_footprint / 1_000_000)"
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    /// One synthetic scan: a different tint and some drawn lines per page, so no two decode alike.
    nonisolated private static func uiTestScan(number: Int, in dir: URL) -> URL? {
        let width = 2448, height = 3264
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let tint = CGFloat(number % 10) / 20
        context.setFillColor(CGColor(red: 0.95 - tint / 4, green: 0.92, blue: 0.85 + tint / 4, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(gray: 0.15, alpha: 1))
        for line in 0..<60 {
            let y = 200 + line * 48
            context.fill(CGRect(x: 180, y: y, width: 1800 - ((line * 37 + number * 13) % 900), height: 22))
        }
        let url = dir.appendingPathComponent(String(format: "scan-%03d.jpg", number))
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? url : nil
    }

    /// UI test only (`-APUITestFlaggedReview`): the flagged pass over two adjacent synthetic gaps among nine drawn pages
    /// in this app's own temporary directory. No run, OCR, model call, manifest or output is involved; the
    /// answers are shown in `uiTestFlaggedResult` once Done is pressed.
    func _uiTestShowFlaggedReview() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("APUITestFlagged-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let urls = (1...9).map { n -> URL in
            let url = dir.appendingPathComponent("page-\(n).png")
            let image = NSImage(size: NSSize(width: 300, height: 400), flipped: false) { r in
                NSColor.white.setFill(); r.fill()
                ("Synthetic page \(n)" as NSString).draw(at: NSPoint(x: 40, y: 200),
                                                          withAttributes: [.font: NSFont.systemFont(ofSize: 28),
                                                                           .foregroundColor: NSColor.black])
                return true
            }
            if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            }
            return url
        }
        let pages = WindowStagePages(fileIndices: Array(urls.indices), urls: urls,
                                     photoKinds: Array(repeating: nil, count: urls.count))
        flaggedGapItems = FlaggedReview.items(proposals: [
            GapProposal(gap: 2, decision: .continue, confidence: 0.6, agreed: true, flagged: true,
                        cue: "the letter seems to go on", fixed: false),
            GapProposal(gap: 3, decision: .new, confidence: 0.8, agreed: true, flagged: true,
                        cue: "a new letterhead", fixed: false),
        ], pages: pages, rotations: [])
        flaggedGapFocus = 0
        flaggedReviewApproachName = "Claude"
        flaggedReviewPartnerName = nil
        awaitingFlaggedReview = true
        Task { @MainActor in
            let done = await withCheckedContinuation { flaggedReviewContinuation = $0 }
            uiTestFlaggedResult = "flagged done=\(done) "
                + flaggedGapItems.map { $0.answer?.rawValue ?? "-" }.joined(separator: ",")
        }
    }

    /// UI test only (`-APUITestManualSegTag`, W40.processor-date-field): the manual segment card shown for the first
    /// of two synthetic pages in this app's own temporary directory. No run, OCR, model call or output is involved:
    /// the saved segment's date strings are shown in `uiTestFlaggedResult`, and nothing is written to any file.
    func _uiTestShowManualSegTag() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("APUITestManualSeg-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        manualSegImages = (0...1).map { n in
            let url = dir.appendingPathComponent("page-\(n + 1).png")
            let image = NSImage(size: NSSize(width: 300, height: 400), flipped: false) { r in
                NSColor.white.setFill(); r.fill()
                ("Synthetic page \(n + 1)" as NSString).draw(at: NSPoint(x: 40, y: 200),
                                                              withAttributes: [.font: NSFont.systemFont(ofSize: 28),
                                                                               .foregroundColor: NSColor.black])
                return true
            }
            if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            }
            return ManualSegImage(fileIndex: n, url: url, rotationDegrees: 0, kind: .document)
        }
        manualSegFocus = 0
        awaitingManualSegTag = true
        manualSegEndAndTag()
        Task { @MainActor in
            while manualSegCompleted.isEmpty { try? await Task.sleep(nanoseconds: 200_000_000) }
            let t = manualSegCompleted[0].tags
            uiTestFlaggedResult = "segtag date=\(t.year)|\(t.month)|\(t.day) sentWith=\(t.sentWith)"
                + " uncertain=\(t.dateUncertain)"
        }
    }
}
#endif
