import Foundation
import CryptoKit
import ArchiveCore
import ProcessorCore

// MARK: - Post-OCR resume progress (W49.proc-resume-later-steps)
//
// Keeps the remaining post-OCR LLM answers (collection identification, Auto-date prefetches) and
// user review answers (per-page segmentation review, box/folder confirmation, manual tagging,
// manual segment & tag, collection review) in the active run's manifest (`PendingRun` or
// `PendingBatch`) as each one lands, so a crash or quit never buys or asks them again on Resume.
// All fields live outside the run/lifecycle identity fingerprints, matching `taggingProgress`
// and `reviewWholeRun`.

struct SavedFullSegmentationReview: Codable, Equatable, Sendable {
    /// Standardized source file paths in run order, verifying the same page set.
    let filePaths: [String]
    /// Confirmed classification per standardized source path.
    let classifications: [String: DocumentClassification]
    /// Standardized source paths the user marked for removal.
    let removedPaths: [String]
    /// Confirmed enclosure cover choices (`enclosure path -> cover path or ""`).
    let enclosureCovers: [String: String]
    /// The per-page choices are durable, but label confirmation can still reopen the draft.
    var awaitingBoxConfirmation: Bool? = nil
    /// The stage waiting for an answer while an earlier page decision is still editable.
    var collectionPhase: CollectionPageReviewPhase? = nil
    var windowTaggingPhase: WindowTaggingReviewPhase? = nil
    /// Answered gaps can follow a label change only when the same proposal still describes the pair.
    var windowFlaggedProposals: [String: GapProposal]? = nil
}

enum WindowTaggingReviewPhase: String, Codable, Sendable {
    case rotation, rotationBeforeLabels, labels, flags, skim, tagging, frozen

    var opensRotation: Bool { self == .rotation || self == .rotationBeforeLabels }
}

enum CollectionPageReviewPhase: String, Codable, Sendable {
    case rotation, pages, labels, automatic, collections, frozenAutomatic
}

struct SavedBoxFolderConfirmation: Codable, Equatable, Sendable {
    /// Standardized source paths of the box/folder items presented, in order.
    let itemPaths: [String]
    /// Confirmed classification per standardized source path.
    let classifications: [String: DocumentClassification]
    var reviewDecisions: [BoxFolderReviewDecision]? = nil
}

struct SavedManualTagCard: Codable, Equatable, Sendable {
    let firstPagePath: String
    let year: String
    let month: String
    let day: String
    let dateUncertain: Bool
    let dateEdited: Bool
    let sentWith: String
    let sentWithUncertain: Bool
    let subjectTags: [String]
    let quality: Int
    /// Standardized first-page path of the chosen covering letter (`""` = explicitly none/cleared).
    let enclosureCoverFirstPagePath: String
    /// Standing route decision when the card kept the Auto-date fill.
    let standingDating: DateRoute.Decision?
    /// Rotation of the run whose pictures supplied the dating evidence.
    var datingRotationKey: String? = nil
}

struct SavedManualTaggingReview: Codable, Equatable, Sendable {
    /// Segment first-page standardized paths in order, confirming identical segmentation.
    let segmentFirstPaths: [String]
    /// Cards persisted as the user advances or finishes, keyed by first-page standardized path.
    var cards: [String: SavedManualTagCard]
    /// True once the user finished the manual tagging sheet.
    var completed: Bool
    /// Exact ordered membership of the cards, including pages after each first page.
    var segmentPagePaths: [[String]]? = nil
    /// When Collection Names rewound the review, open the affected card on Resume.
    var reopenedCard: [String]? = nil
    var windowTopology: WindowManualTopology? = nil

    func matches(_ pagePaths: [[String]]) -> Bool {
        segmentPagePaths.map { $0 == pagePaths } ?? (segmentFirstPaths == pagePaths.compactMap(\.first))
    }
}

struct SavedManualSegmentEntry: Codable, Equatable, Sendable {
    let pagePaths: [String]
    let year: String
    let month: String
    let day: String
    let dateUncertain: Bool
    let sentWith: String
    let sentWithUncertain: Bool
    let subjectTags: [String]
    let quality: Int
    let standingDating: DateRoute.Decision?
}

struct SavedManualSegmentAndTagReview: Codable, Equatable, Sendable {
    let filePaths: [String]
    /// User-edited kinds per standardized path (`"box"`, `"folder"`, `"document"`).
    var kinds: [String: String]
    /// User-edited rotations per standardized path.
    var rotations: [String: Int]
    /// Standardized source paths marked for removal.
    var removedPaths: [String]
    /// Completed document segments committed so far.
    var completedSegments: [SavedManualSegmentEntry]
    /// True once the user finished the manual segment & tag window.
    var completed: Bool
}

struct SavedCollectionReview: Codable, Equatable, Sendable {
    let filePaths: [String]
    let hasBoxes: Bool
    let noBoxCollectionName: String?
    let boxClassifications: [String: DocumentClassification]
    let boxCollectionNames: [String: String]
    var proposal: CollectionReviewProposal? = nil
}

/// The proposal the operator saw, including the exact files assigned under each suggested name.
struct CollectionReviewProposal: Codable, Hashable, Sendable {
    struct Group: Codable, Hashable, Sendable {
        let name: String
        let paths: [String]
    }

    let sourcePaths: [String]
    let boxPaths: [String]
    let groups: [Group]
}

struct PostOCRResumeProgress: Codable, Sendable {
    /// Local photo-kind and label readings from before any segmentation edits, bound to this run's sources.
    var detectedContainerLabels: [String: ContainerLabelGemma.Detection]? = nil
    /// Extracted raw collection name per box label, keyed by `OCRProcessor.collectionExtractionKey`.
    var collectionExtractions: [String: String]? = nil
    /// Canonical clustering map for a sorted set of raw collection names, keyed by `OCRProcessor.collectionClusterKey`.
    var collectionClusters: [String: [String: String]]? = nil
    /// Auto-date prefetch decisions (for both manual tagging and manual segment & tag), keyed by `OCRProcessor.autoDatePrefetchKey`.
    var autoDatePrefetches: [String: DateRoute.Decision]? = nil
    /// Confirmed per-page segmentation review (`showFullSegmentationReview`).
    var fullSegmentationReview: SavedFullSegmentationReview? = nil
    /// Confirmed box/folder review (`showBoxFolderConfirmation`).
    var boxFolderConfirmation: SavedBoxFolderConfirmation? = nil
    /// Manual tagging cards and completion state (`performManualTaggingPhase`).
    var manualTagging: SavedManualTaggingReview? = nil
    /// Operator revisions in the automatic tagging review, bound to the proposed segmentation.
    var automaticReview: SavedAutomaticReview? = nil
    /// Manual segment & tag state (`performManualSegmentAndTag`).
    var manualSegmentAndTag: SavedManualSegmentAndTagReview? = nil
    /// Confirmed collection name review (`performCollectionSegmentation`).
    var collectionReview: SavedCollectionReview? = nil

    var isEmpty: Bool {
        detectedContainerLabels == nil
            && (collectionExtractions?.isEmpty ?? true)
            && (collectionClusters?.isEmpty ?? true)
            && (autoDatePrefetches?.isEmpty ?? true)
            && fullSegmentationReview == nil
            && boxFolderConfirmation == nil
            && manualTagging == nil
            && automaticReview == nil
            && manualSegmentAndTag == nil
            && collectionReview == nil
    }
}

extension OCRProcessor {
    // MARK: - Deterministic keys for cached post-OCR LLM calls

    nonisolated static func collectionExtractionKey(text: String, provider: LLMProvider, model: LLMModel) -> String {
        let parts = ["v1", "col-extract", provider.rawValue, model.id, String(text.prefix(2000))]
        let digest = SHA256.hash(data: Data(parts.joined(separator: "\u{0}").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func collectionClusterKey(names: [String], provider: LLMProvider, model: LLMModel) -> String {
        let parts = ["v1", "col-cluster", provider.rawValue, model.id] + names.sorted()
        let digest = SHA256.hash(data: Data(parts.joined(separator: "\u{0}").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func autoDatePrefetchKey(
        localImage: Bool,
        provider: LLMProvider,
        model: LLMModel,
        dayFirst: Bool,
        imageEveryDocument: Bool,
        input: DateRoute.Input,
        datePolicy: ArchiveDatePolicy = ArchiveDatePolicy()
    ) -> String {
        var parts = [
            "v1",
            localImage ? "local" : "remote",
            provider.rawValue,
            model.id,
            dayFirst ? "dmy" : "mdy",
            imageEveryDocument ? "img-all" : "img-auto",
            input.text
        ]
        if let years = datePolicy.yearRange { parts.append("years:\(years.lowerBound)...\(years.upperBound)") }
        if datePolicy.oldStyleDualYears { parts.append("old-style-dual-years") }
        for n in input.near {
            parts.append("near:\(n.label):\(n.dist):\(n.file ?? ""):\(n.text)")
        }
        for p in input.pages {
            parts.append("page:\(p.url.standardizedFileURL.path):\(p.rotation)")
        }
        let digest = SHA256.hash(data: Data(parts.joined(separator: "\u{0}").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Unified post-OCR progress storage (PendingRun + PendingBatch)

    var savedPostOCRProgress: PostOCRResumeProgress {
        if activePendingRun == nil, activePendingBatch == nil {
            return windowBoundaryReview?.livePostOCRProgress
                ?? earlyPageReview?.livePostOCRProgress ?? PostOCRResumeProgress()
        }
        return activePendingRun?.postOCRProgress ?? activePendingBatch?.postOCRProgress ?? PostOCRResumeProgress()
    }

    /// Save a review decision before moving its cursor. Callers that cache model answers can
    /// keep an unsaved answer in memory and let a later resume ask for it again.
    /// A retained rotation changes the sealed readings and review cursor in the same replacement.
    @discardableResult
    func mutatePostOCRProgress(sources: [URL], requireSave: Bool = false,
                               rotatedReadings: [Int: OCRResult] = [:],
                               _ mutate: (inout PostOCRResumeProgress) -> Void) -> Bool {
        guard !Task.isCancelled, !sources.isEmpty else { return false }
        guard rotatedReadings.isEmpty || (requireSave && activePendingRun != nil) else { return false }
        let sourcePaths = Set(sources.map { $0.standardizedFileURL.path })
        if activePendingRun == nil, activePendingBatch == nil,
           let window = windowBoundaryReview, var progress = window.livePostOCRProgress,
           let jobs = window.retainedPages?.jobs {
            guard Set(jobs.map { $0.sourceURL.standardizedFileURL.path }).isSuperset(of: sourcePaths) else {
                return false
            }
            mutate(&progress)
            window.livePostOCRProgress = progress
            return true
        }
        if activePendingRun == nil, activePendingBatch == nil,
           let review = earlyPageReview, var progress = review.livePostOCRProgress {
            guard Set(documentReviewFiles.map { $0.standardizedFileURL.path }).isSuperset(of: sourcePaths) else {
                return false
            }
            mutate(&progress)
            review.livePostOCRProgress = progress
            return true
        }
        if var run = activePendingRun,
           Set(run.fileURLs.map { $0.standardizedFileURL.path }).isSuperset(of: sourcePaths) {
            var progress = run.postOCRProgress ?? PostOCRResumeProgress()
            mutate(&progress)
            run.postOCRProgress = progress.isEmpty ? nil : progress
            if !rotatedReadings.isEmpty {
                for (index, result) in rotatedReadings {
                    guard jobs.indices.contains(index), run.fileURLs.indices.contains(index),
                          jobs[index].sourceURL.standardizedFileURL == run.fileURLs[index].standardizedFileURL,
                          run.completedResults["\(index)"] != nil else { return false }
                    run.completedResults["\(index)"] = result
                }
                if run.runtimeConfig != nil {
                    guard let fingerprint = Self.pendingRunFingerprintV2(run) else { return false }
                    run.runFingerprint = fingerprint
                }
            }
            if !requireSave { activePendingRun = run }
            if let save = pendingRunSaveOverride {
                save(run)
            } else if !Self.savePendingRun(run) {
                return false
            }
            if requireSave { activePendingRun = run }
            return true
        } else if rotatedReadings.isEmpty, var batch = activePendingBatch,
                  Set(batch.fileURLs.map { $0.standardizedFileURL.path }).isSuperset(of: sourcePaths) {
            var progress = batch.postOCRProgress ?? PostOCRResumeProgress()
            mutate(&progress)
            batch.postOCRProgress = progress.isEmpty ? nil : progress
            if let save = pendingBatchSaveOverride {
                activePendingBatch = batch
                save(batch)
                return true
            } else if let saved = Self.savePendingBatch(batch) {
                activePendingBatch = saved
                return true
            }
            if !requireSave { activePendingBatch = batch }
            return false
        }
        return activePendingRun == nil && activePendingBatch == nil
    }

    func persistCollectionExtraction(_ name: String, key: String, sources: [URL]) {
        mutatePostOCRProgress(sources: sources) { progress in
            progress.collectionExtractions = (progress.collectionExtractions ?? [:]).merging([key: name]) { $1 }
        }
    }

    func persistCollectionCluster(_ map: [String: String], key: String, sources: [URL]) {
        mutatePostOCRProgress(sources: sources) { progress in
            progress.collectionClusters = (progress.collectionClusters ?? [:]).merging([key: map]) { $1 }
        }
    }

    func persistAutoDatePrefetch(_ decision: DateRoute.Decision, key: String, sources: [URL]) {
        mutatePostOCRProgress(sources: sources) { progress in
            progress.autoDatePrefetches = (progress.autoDatePrefetches ?? [:]).merging([key: decision]) { $1 }
        }
    }

    func persistFullSegmentationReview(_ saved: SavedFullSegmentationReview, sources: [URL]) {
        mutatePostOCRProgress(sources: sources) { progress in
            progress.fullSegmentationReview = saved
        }
    }

    func persistBoxFolderConfirmation(_ saved: SavedBoxFolderConfirmation, sources: [URL]) {
        mutatePostOCRProgress(sources: sources) { progress in
            progress.boxFolderConfirmation = saved
        }
    }

    func persistCollectionReview(_ saved: SavedCollectionReview, sources: [URL]) {
        mutatePostOCRProgress(sources: sources) { progress in
            progress.collectionReview = saved
        }
    }

    func manualTaggingPagePaths(for cards: [ManualTagSegment]) -> [[String]] {
        cards.compactMap { card in
            guard segments.indices.contains(card.segmentIndex), !segments[card.segmentIndex].pdfURLs.isEmpty else {
                return nil
            }
            return segments[card.segmentIndex].pdfURLs.map { $0.standardizedFileURL.path }
        }
    }

    /// Ordered angles supplement the exact page grouping in the saved date draft.
    var windowDatingRotationKey: String? {
        guard windowBoundaryReview?.retainsTaggingReview == true else { return nil }
        let angles = jobs.map { String($0.result?.rotationDegrees ?? 0) }.joined(separator: ",")
        return SHA256.hash(data: Data(angles.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Save the selected cards and any reopened position before switching dialogs or advancing the cursor.
    @discardableResult
    func persistManualTaggingProgress(completed: Bool, cardIndices: [Int]? = nil,
                                      revisingSavedCardsOnly: Bool = false, reopenedCard: [String]? = nil) -> Bool {
        guard !manualTagSegments.isEmpty else { return true }
        let pagePaths = manualTaggingPagePaths(for: manualTagSegments)
        guard pagePaths.count == manualTagSegments.count else { return false }
        if let reopenedCard, !pagePaths.contains(reopenedCard) { return false }
        if let manualTaggingReview, manualTaggingReview.pagePaths != pagePaths { return false }
        let topology = windowBoundaryReview?.retainsTaggingReview == true ? WindowManualTopology(segments) : nil
        let segmentFirstPaths = pagePaths.compactMap(\.first)
        let datingRotationKey = windowBoundaryReview?.manualDatingRotationKey
        let sources = manualTagSegments.flatMap { card -> [URL] in
            card.segmentIndex < segments.count ? segments[card.segmentIndex].pdfURLs : []
        }
        var targetIndices = cardIndices ?? Array(manualTagSegments.indices)
        if revisingSavedCardsOnly {
            guard let saved = savedPostOCRProgress.manualTagging, saved.matches(pagePaths), saved.windowTopology == topology
            else { return reopenedCard == nil }
            targetIndices = targetIndices.filter {
                manualTagSegments.indices.contains($0) && saved.cards[segmentFirstPaths[$0]] != nil
                    && manualTagSegments[$0].datesAreValid
            }
            guard !targetIndices.isEmpty || reopenedCard != nil else { return true }
        }
        return mutatePostOCRProgress(sources: sources, requireSave: revisingSavedCardsOnly || manualTaggingReview != nil) { progress in
            var review = progress.manualTagging.flatMap { $0.matches(pagePaths) && $0.windowTopology == topology ? $0 : nil }
                ?? SavedManualTaggingReview(segmentFirstPaths: segmentFirstPaths, cards: [:], completed: false)
            review.segmentPagePaths = pagePaths
            review.windowTopology = topology
            for idx in targetIndices where manualTagSegments.indices.contains(idx) {
                let m = manualTagSegments[idx]
                guard m.segmentIndex < segments.count,
                      let firstPath = segments[m.segmentIndex].pdfURLs.first?.standardizedFileURL.path else { continue }
                let coverPath = m.enclosureOfSegmentIndex.flatMap { c in
                    c < segments.count ? segments[c].pdfURLs.first?.standardizedFileURL.path : nil
                } ?? ""
                review.cards[firstPath] = SavedManualTagCard(
                    firstPagePath: firstPath,
                    year: m.year,
                    month: m.month,
                    day: m.day,
                    dateUncertain: m.dateUncertain,
                    dateEdited: m.dateEdited,
                    sentWith: m.sentWith,
                    sentWithUncertain: m.sentWithUncertain,
                    subjectTags: m.subjectTags,
                    quality: m.quality,
                    enclosureCoverFirstPagePath: coverPath,
                    standingDating: m.standingDating,
                    datingRotationKey: datingRotationKey
                )
            }
            if completed {
                review.completed = true
                review.reopenedCard = nil
            } else if let reopenedCard {
                review.completed = false
                review.reopenedCard = reopenedCard
            }
            progress.manualTagging = review
        }
    }

    /// Save the selected Segment & Tag decisions before moving the review cursor.
    func persistManualSegmentAndTagProgress(completed: Bool, segments: [CompletedManualSegment],
                                            rotatedReadings: [Int: OCRResult] = [:]) -> Bool {
        guard !manualSegImages.isEmpty else { return false }
        let filePaths = manualSegImages.map { $0.url.standardizedFileURL.path }
        let sources = manualSegImages.map(\.url)
        var kinds: [String: String] = [:]
        var rotations: [String: Int] = [:]
        for img in manualSegImages {
            let path = img.url.standardizedFileURL.path
            kinds[path] = img.kind == .box ? "box" : (img.kind == .folder ? "folder" : "document")
            rotations[path] = rotatedReadings[img.fileIndex]?.rotationDegrees ?? img.rotationDegrees
        }
        let removedPaths = manualSegRemoved.sorted().compactMap { idx -> String? in
            manualSegImages.indices.contains(idx) ? manualSegImages[idx].url.standardizedFileURL.path : nil
        }
        let entries: [SavedManualSegmentEntry] = segments.compactMap { seg in
            let paths = seg.indices.compactMap { idx -> String? in
                manualSegImages.indices.contains(idx) ? manualSegImages[idx].url.standardizedFileURL.path : nil
            }
            guard !paths.isEmpty else { return nil }
            return SavedManualSegmentEntry(
                pagePaths: paths,
                year: seg.tags.year,
                month: seg.tags.month,
                day: seg.tags.day,
                dateUncertain: seg.tags.dateUncertain,
                sentWith: seg.tags.sentWith,
                sentWithUncertain: seg.tags.sentWithUncertain,
                subjectTags: seg.tags.subjectTags,
                quality: seg.tags.quality,
                standingDating: seg.tags.standingDating
            )
        }
        return mutatePostOCRProgress(sources: sources, requireSave: true, rotatedReadings: rotatedReadings) { progress in
            progress.manualSegmentAndTag = SavedManualSegmentAndTagReview(
                filePaths: filePaths,
                kinds: kinds,
                rotations: rotations,
                removedPaths: removedPaths,
                completedSegments: entries,
                completed: completed
            )
            if !completed, segmentTagCollectionReview != nil { progress.collectionReview = nil }
        }
    }
}
