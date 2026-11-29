import Foundation
import Observation

struct SavedAutomaticReview: Codable, Sendable {
    let files: [String]
    let segmentPages: [[String]]
    let originalClassifications: [DocumentClassification?]
    var enclosureCoverPaths: [String]? = nil
    var rotations: [Int]? = nil
    var classifications: [String: DocumentClassification] = [:]
    var acceptedForCollection: Bool? = nil
    var explicitTaggingClassifications: [String: DocumentClassification]? = nil
    var frozenTagAttempts: [String: AutomaticTaggingAttempt]? = nil

    func hasSameInputs(as other: SavedAutomaticReview) -> Bool {
        files == other.files && segmentPages == other.segmentPages
            && originalClassifications == other.originalClassifications
            && enclosureCoverPaths == other.enclosureCoverPaths
            && rotations == other.rotations
    }
}

struct AutomaticTaggingAttempt: Codable, Sendable {
    let response: SavedSegmentTags
    let failure: String?
}

@MainActor
@Observable
final class AutomaticReview {
    let history: ReviewUndoHistory
    var choices: SavedAutomaticReview
    let buffersEffects: Bool
    var collectionNames: CollectionNameReview?
    /// Keeps failed attempts too, so moving among unchanged proposals never retries a paid request.
    var tagAttempts: [String: AutomaticTaggingAttempt] = [:]
    var currentTaggingKeys: Set<String> = []
    var sidecars: [URL: Data] = [:]
    var taggedClassifications: [String: DocumentClassification] = [:]

    init(choices: SavedAutomaticReview, history: ReviewUndoHistory, buffersEffects: Bool) {
        self.choices = choices
        self.history = history
        self.buffersEffects = buffersEffects
    }
}

extension OCRProcessor {
    @discardableResult
    func beginAutomaticReview(files: [URL], throughCollectionNames: Bool = false,
                              resumingFrozenReview: Bool = false) -> Bool {
        let window = windowBoundaryReview.flatMap { $0.retainsTaggingReview ? $0 : nil }
        let sharedHistory = earlyPageReview?.nextReview == .automatic ? earlyPageReview?.history : window?.history
        let input = Self.automaticReviewInputs(
            files: files, segments: segments, classes: jobs.map { $0.result?.classification ?? $0.classification },
            includeCovers: sharedHistory != nil,
            rotations: sharedHistory == nil ? nil : jobs.map { $0.result?.rotationDegrees ?? 0 }
        )
        let saved = savedPostOCRProgress.automaticReview.flatMap { $0.hasSameInputs(as: input) ? $0 : nil }
        guard !resumingFrozenReview || saved?.acceptedForCollection == true else {
            stopAfterFrozenReviewMismatch()
            return false
        }
        let choices = saved ?? input
        let review: AutomaticReview
        if let sharedHistory, let current = automaticReview, current.history === sharedHistory {
            review = current
            review.choices = choices
        } else {
            review = AutomaticReview(choices: choices, history: sharedHistory ?? ReviewUndoHistory(),
                                     buffersEffects: sharedHistory != nil || throughCollectionNames)
        }
        if throughCollectionNames, review.collectionNames == nil {
            review.collectionNames = window?.collectionNames ?? CollectionNameReview(history: review.history)
        }
        if let frozen = choices.frozenTagAttempts { review.tagAttempts = frozen }
        automaticReview = review
        return true
    }

    nonisolated static func automaticReviewInputs(files: [URL], segments: [DocumentSegment],
                                                  classes: [DocumentClassification?],
                                                  includeCovers: Bool, rotations: [Int]?) -> SavedAutomaticReview {
        SavedAutomaticReview(
            files: files.map { $0.standardizedFileURL.path },
            segmentPages: segments.map { $0.pdfURLs.map { $0.standardizedFileURL.path } },
            originalClassifications: classes,
            enclosureCoverPaths: includeCovers ? segments.indices.map { i in
                Self.validCoverIndex(of: i, in: segments).flatMap { segments[$0].pdfURLs.first?.standardizedFileURL.path } ?? ""
            } : nil,
            rotations: rotations
        )
    }

    /// Keep automatic-review choices on screen and in the run journal until Complete or the deliberate re-tag.
    func editReviewClassification(at index: Int, to classification: DocumentClassification) {
        guard jobs.indices.contains(index) else { return }
        guard awaitingFinalReview, let review = automaticReview else {
            updateClassification(at: index, to: classification)
            return
        }
        guard jobs[index].status != .removed, !reOCRSourceURLs.contains(jobs[index].sourceURL) else { return }
        let sourceURL = jobs[index].sourceURL
        let source = sourceURL.standardizedFileURL.path
        guard review.choices.files.contains(source) else { return }
        let baseline = jobs[index].result?.classification ?? jobs[index].classification
        let next = classification == baseline ? nil : classification
        let previous = review.choices.classifications[source]
        guard previous != next else { return }
        let input = review.choices
        let apply: (DocumentClassification?) -> Bool = { [weak self, weak review] choice in
            guard let self, let review, self.automaticReview === review,
                  self.jobs.contains(where: { $0.sourceURL == sourceURL && $0.status != .removed }) else { return false }
            let replayFromNames = review.collectionNames != nil && review.history.isReplaying
                && self.awaitingCollectionConfirmation
            let replayFromPages = review.history.isReplaying && self.documentReviewContinuation != nil
            var candidate = replayFromPages ? input : review.choices
            guard candidate.hasSameInputs(as: input) else { return false }
            candidate.classifications[source] = choice
            if review.buffersEffects { candidate.acceptedForCollection = false }
            if replayFromPages {
                guard self.reopenAutomaticReviewFromPages(candidate) else { return false }
                review.choices = candidate
                return true
            }
            guard self.awaitingFinalReview || replayFromNames else { return false }
            let saved = self.mutatePostOCRProgress(sources: [sourceURL], requireSave: true) {
                $0.automaticReview = candidate
                if review.buffersEffects { $0.collectionReview = nil }
            }
            guard saved else {
                self.stopAfterReviewSaveFailure()
                return false
            }
            review.choices = candidate
            if replayFromNames { self.closeCollectionReview(.reopenAutomatic) }
            return true
        }
        guard apply(next) else { return }
        review.history.recordDecision(undo: { apply(previous) }, redo: { apply(next) })
    }

    func automaticReviewPreview(for job: OCRJob) -> OCRJob {
        guard awaitingFinalReview, let review = automaticReview else { return job }
        let path = job.sourceURL.standardizedFileURL.path
        let baseline = Self.taggedClassification(of: job)
        let classification = review.choices.classifications[path] ?? baseline
        let tagged = review.taggedClassifications[path] ?? baseline
        var preview = job
        if classification != baseline {
            preview.classification = classification
            if let result = job.result {
                preview.result = result.with(classification: classification, rotationDegrees: result.rotationDegrees)
            }
        }
        if tagged != classification {
            preview.appliedTags = Self.reclassifiedTags(job.appliedTags, from: tagged, to: classification)
        }
        return preview
    }

    func persistAutomaticCollectionPhase(_ review: AutomaticReview, files: [URL]) -> Bool {
        guard review.choices.acceptedForCollection != true else { return true }
        var candidate = review.choices
        candidate.acceptedForCollection = true
        return saveAutomaticReview(candidate, review: review, files: files)
    }

    func registerAutomaticCollectionReview(_ review: AutomaticReview, files: [URL]) -> Bool {
        guard review.choices.acceptedForCollection == nil else { return true }
        var candidate = review.choices
        candidate.acceptedForCollection = false
        return saveAutomaticReview(candidate, review: review, files: files)
    }

    func persistExplicitAutomaticRetag(_ review: AutomaticReview, files: [URL]) -> Bool {
        var candidate = review.choices
        candidate.explicitTaggingClassifications = candidate.classifications
        return saveAutomaticReview(candidate, review: review, files: files)
    }

    private func saveAutomaticReview(_ candidate: SavedAutomaticReview, review: AutomaticReview, files: [URL]) -> Bool {
        guard mutatePostOCRProgress(sources: files, requireSave: true, { $0.automaticReview = candidate }) else {
            stopAfterReviewSaveFailure()
            return false
        }
        review.choices = candidate
        return true
    }

    func reviewAutomaticCollectionNames(_ plan: PostOCRPlan, review: AutomaticReview) async -> CollectionReviewAction {
        guard let names = review.collectionNames else { return .stop }
        let classes: [DocumentClassification?] = jobs.map { job in
            review.choices.classifications[job.sourceURL.standardizedFileURL.path] ?? Self.taggedClassification(of: job)
        }
        return await reviewStagedCollectionNames(plan, classes: classes,
                                                 activeIndices: jobs.indices.filter { jobs[$0].status != .removed },
                                                 names: names,
                                                 resumingFrozenReview: earlyPageReview?.nextReview == .automatic
                                                    && savedPostOCRProgress.fullSegmentationReview?.collectionPhase == .frozenAutomatic
                                                    || windowBoundaryReview?.retainsTaggingReview == true
                                                    && savedPostOCRProgress.fullSegmentationReview?.windowTaggingPhase == .frozen)
    }

    /// An automatic candidate replaces derived tags and sidecars. Its source readings remain unchanged until filing.
    func prepareAutomaticTaggingCandidate(_ review: AutomaticReview, files: [URL],
                                         classifications: [String: DocumentClassification]) {
        let rows = jobs.enumerated().compactMap { index, job -> DocumentReviewItem? in
            guard let selected = classifications[job.sourceURL.standardizedFileURL.path] else { return nil }
            return DocumentReviewItem(fileIndex: index, fileName: job.sourceURL.lastPathComponent,
                                      fileURL: job.sourceURL, classification: selected)
        }
        segments = currentSegments(files: files, reviewing: rows)
        appliedGeneratedTags = [:]
        enclosureDateReviews = [:]
        catalogueDocumentFields = [:]
        for index in jobs.indices { jobs[index].appliedTags = [] }
        review.sidecars = [:]
        review.taggedClassifications = classifications
    }

    func frozenAutomaticSelection(_ review: AutomaticReview) -> SavedAutomaticReview? {
        let attempts = review.tagAttempts.filter { review.currentTaggingKeys.contains($0.key) }
        guard Set(attempts.keys) == review.currentTaggingKeys else {
            stopAfterReviewSaveFailure()
            return nil
        }
        var selection = review.choices
        selection.frozenTagAttempts = attempts
        return selection
    }

    func installAutomaticClassifications(_ review: AutomaticReview) {
        for index in jobs.indices where jobs[index].status != .removed {
            let path = jobs[index].sourceURL.standardizedFileURL.path
            guard let selected = review.choices.classifications[path] else { continue }
            jobs[index].classification = selected
            if let result = jobs[index].result {
                jobs[index].result = result.with(classification: selected, rotationDegrees: result.rotationDegrees)
            }
        }
    }

    func publishAutomaticTaggingCandidate(_ review: AutomaticReview, runConfig: SessionProcessingConfig?) {
        for index in jobs.indices where jobs[index].status != .removed {
            let source = jobs[index].sourceURL
            guard let output = outputURLMap[source], catalogueRun?.contains(output) == true,
                  !OutputFileSafety.isSameFile(output, source), !OutputFileSafety.isFiledCatalogue(at: output),
                  FileManager.default.fileExists(atPath: output.path) else { continue }
            if let tags = appliedGeneratedTags[source] {
                tagOutput(tags, at: output, source: source, stampUnread: lateRunOutputSettings(for: runConfig).stampUnread)
            }
            if let sidecar = review.sidecars[source] {
                let destination = output.deletingPathExtension().appendingPathExtension("json")
                try? sidecar.write(to: destination, options: .atomic)
            }
        }
    }

    func applyAutomaticReview(runConfig: SessionProcessingConfig?) {
        let decisions = automaticReview?.choices.classifications ?? [:]
        automaticReview = nil
        for index in jobs.indices where jobs[index].status != .removed {
            let path = jobs[index].sourceURL.standardizedFileURL.path
            guard let classification = decisions[path] else { continue }
            updateClassification(at: index, to: classification, runConfig: runConfig)
        }
    }
}
