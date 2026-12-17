import Foundation
import ArchiveCore
import UserNotifications
import ProcessorCore

// MARK: - After OCR (W49.proc-unified-pipeline-1)

/// What one Process Files route does after its pages are read (`OCRProcessor.runPostOCRStages`). Each route sets the
/// fields where it differs; everything else is the same code.
struct PostOCRPlan {
    enum Origin { case fresh, resumedRun, resumedBatch, preOCRed }
    /// The text-only backend for tagging and collection identification.
    struct TextBackend {
        let provider: LLMProvider
        let model: LLMModel
        let thinkingLevel: ThinkingLevel?
        let apiKey: String
    }
    let origin: Origin
    /// The inputs the stages work on (a mixed run's image subset).
    let files: [URL]
    let outputDirectory: URL
    let runConfig: SessionProcessingConfig
    let settings: ResolvedSettingsSnapshot?
    let text: TextBackend
    let enableTagging: Bool
    let enableCollectionSegmentation: Bool
    let confirmCollectionIDs: Bool
    /// The whole-run page review before tagging. A resume passes the run's saved choice, so it skips this review
    /// only when the user turned it off before Start (owner call 30, W40.fix-processor-resume-reviews).
    let reviewWholeRun: Bool
    /// The dedicated rotation review runs (fresh runs only, when it is on and rotation is not off).
    let rotationReviewMode: RotationReviewMode
    /// Live Capture's phone groups can stand for segmentation.
    let phoneGroupsApply: Bool
}

/// One output PDF's write: what `handleOCRResult` writes at once on a route that keeps no reading before its write (a
/// paid batch, a standalone retry), and what `materializeDeferredOutputs` writes after the reviews otherwise.
struct OutputWriteRequest: Sendable {
    let imageURL: URL          // the OCR input: the source, or a converted page of a PDF input
    let source: URL
    let outputURL: URL
    var result: OCRResult
    let model: LLMModel
    let gatewayName: String?
    let localAgentDisplayName: String?
    let localAgentModelName: String?
    let pdfImageMB: Double
    let textColumns: Int
    let textLayer: PDFGenerator.TextLayerOptions?
    let copySourceTags: Bool
    /// The identity a catalogue run's working PDF is written with (`catalogueWriteIdentity`); nil outside one.
    var catalogueIdentity: CataloguePDFIdentity? = nil
    let linkPrintedNotes: Bool
    var linkPrintedNavigation = false
    var deferNoteLinks = false
    var exportTablesAsCSV = false
    /// The output's CSV name is one this processor wrote before (`writtenTableCSVs`): a rewrite may replace it.
    var ownsTableCSV = false
    var physicalSource: URL? = nil
}

/// What one output write came to, carried back to the main actor.
struct OutputWriteOutcome: Sendable {
    var success = false
    var tags: [String]?
    /// nil: no tag write was attempted here (every mode but copy-source tags them later).
    var tagWriteOK: Bool?
    /// nil: no source-tag read was attempted here (copy-source mode sets true/false; S-269).
    var sourceTagReadOK: Bool?
    var imagePage: PDFGenerator.ImagePageOutcome?
    var layer: TextLayerOutcome?
    var formFallback: String?
    var compression: String?
    var compressedNote: String?
    var noteLinks = NoteLinkReport()
    var noteScan: PDFNoteLinkWriter.Scan?
    /// The table CSV the request asked for (`writeTableCSV`); nil when none was asked for.
    var tableCSV: TableCSVWrite?
}

/// W49.proc-table-csv-verify: what one table-CSV write came to.
enum TableCSVWrite: Codable, Equatable, Sendable {
    case noTable, written
    case failed(String)
}

/// W49.proc-unified-pipeline-2 — an output held back until the reviews are done, and the last Finder-tag write a
/// review aimed at it (each write is the whole list, so the last one is the file's tags).
struct DeferredOutput: Sendable {
    struct Tags: Sendable {
        let tags: [String]
        let stampUnread: Bool
    }
    var request: OutputWriteRequest
    var tags: Tags?
    /// Which held reading this is: a Retry that lands while the output is being written holds a newer one, and the
    /// older write is then not recorded.
    var generation = UUID()
}

/// How a route's run is filed and summed up (`OCRProcessor.completeRun`).
struct RunCompletion {
    let outputDirectory: URL
    let enableTagging: Bool
    let enableCollectionSegmentation: Bool
    let preOCRed: Bool
    let exportingImages: Bool
    let stampsUnread: Bool
    var incrementalSkipped = 0
    /// A legacy pre-OCRed resume clears its pending run itself (a catalogue run's filing clears it otherwise).
    var clearsPendingRun = false
}

/// One segment's tagging answers, kept in the pending run so a resume reuses them
/// (W49.proc-resume-tagging-progress, absorbed into W49.proc-unified-pipeline-1).
struct SavedSegmentTags: Codable, Sendable {
    let tags: GeneratedTags
    let entities: EntityResult?
    let dating: DateRoute.Decision?
    let fields: ItemFieldResult?
    /// W49.proc-metadata-unified-apply: the one metadata call's enclosure proposal (nil from the separate calls).
    var enclosure: UnifiedMetadata.Enclosure? = nil

    /// Drop every date field so Skip Dating & Resume can reuse already-bought subject/entity/item-field answers
    /// without re-buying the tagging call (S-301).
    func withoutDates() -> SavedSegmentTags {
        var stripped = tags
        stripped.historicalDate = nil
        stripped.year = nil
        stripped.month = nil
        stripped.day = nil
        stripped.dateUncertain = false
        stripped.sentWith = nil
        stripped.sentWithUncertain = false
        return SavedSegmentTags(tags: stripped, entities: entities, dating: nil, fields: fields, enclosure: enclosure)
    }
}

struct ProcessFileFailure: Equatable {
    let reason: String
    var code: String? = nil
}

// MARK: - Collection Review Item

/// Represents a single file's classification and collection assignment for user review.
struct CollectionReviewItem: Identifiable {
    let id = UUID()
    let fileIndex: Int
    let fileName: String
    let fileURL: URL
    var classification: DocumentClassification?
    var collectionName: String
    /// Clockwise degrees to correct the image's orientation (from OCR / rotation review), for display.
    var rotationDegrees: Int = 0
}

/// The adjacent reviews share draft decisions until label confirmation.
@MainActor
final class EarlyPageReview {
    let history = ReviewUndoHistory()
    var livePostOCRProgress: PostOCRResumeProgress?
    var hasShownLabels = false
    var labelsConfirmed = false
    var labelProposals: [UUID: DocumentClassification] = [:]
    var collectionNames: CollectionNameReview?
    var nextReview: CollectionPageReviewPhase?
    var showsWholeRun = true
    var originalPages: (jobs: [OCRJob], removed: Set<URL>)?
}

@MainActor
final class HeldRotationReview {
    struct Reservation {
        let source: URL
        let jobID: UUID
        let output: URL
        let generation: UUID
    }

    let history = ReviewUndoHistory()
    let startedAt: Date
    let reservations: [Reservation]

    init(startedAt: Date, reservations: [Reservation]) {
        self.startedAt = startedAt
        self.reservations = reservations
    }
}

@MainActor
final class CollectionNameReview {
    struct Candidate: Hashable {
        struct Box: Hashable {
            let source: URL
            let labelText: String
        }

        let sources: [URL]
        let boxes: [Box]
    }

    let history: ReviewUndoHistory
    var proposal: CollectionReviewProposal?
    var proposals: [Candidate: [CollectionSegment]] = [:]
    var replayedName: (proposal: CollectionReviewProposal, source: URL?, name: String)?

    init(history: ReviewUndoHistory) { self.history = history }
}

enum CollectionReviewAction {
    case confirm, reopen(CollectionPageReviewPhase), reopenAutomatic, reopenManual, stop
}

@MainActor
final class ManualTaggingReview {
    let pagePaths: [[String]]
    let history: ReviewUndoHistory
    let collectionNames: CollectionNameReview
    var reopened = false

    init(pagePaths: [[String]], history: ReviewUndoHistory? = nil, collectionNames: CollectionNameReview? = nil) {
        self.pagePaths = pagePaths
        let timeline = history ?? ReviewUndoHistory()
        self.history = timeline
        self.collectionNames = collectionNames ?? CollectionNameReview(history: timeline)
    }
}

/// Exact source membership and coverage used by the separate tagging cards.
struct WindowManualTopology: Codable, Hashable, Sendable {
    struct Group: Codable, Hashable, Sendable {
        let paths: [String]
        let isBox: Bool
        let isFolder: Bool
        let cover: Int?
    }

    let groups: [Group]

    init(_ segments: [DocumentSegment]) {
        groups = segments.map { segment in
            Group(paths: segment.pdfURLs.map { $0.standardizedFileURL.path }, isBox: segment.isBox,
                  isFolder: segment.isFolder, cover: segment.enclosureOf)
        }
    }
}

// MARK: - Document Segment Review Item

/// Represents a single file's document_start/document_continuation classification for review.
struct DocumentReviewItem: Identifiable, Equatable {
    let id = UUID()
    let fileIndex: Int
    let fileName: String
    let fileURL: URL
    var classification: DocumentClassification?
    var rotationDegrees: Int = 0
    /// User flagged this photo for removal during review (extraneous image).
    var markedForRemoval: Bool = false
    var labelProposal: BoxFolderLabelProposal? = nil

    var labelConfidenceSection: BoxFolderConfidenceSection { labelProposal?.confidence.section ?? .low }
}

enum BoxFolderConfidenceSection: String, Codable, CaseIterable, Sendable {
    case low, high

    var title: String {
        switch self {
        case .low: "Low confidence"
        case .high: "High confidence"
        }
    }
}

struct BoxFolderReviewConfidence: Codable, Equatable, Sendable {
    /// The Core ML detector's score for the proposed kind, rather than its routing score for any label.
    var detection: Double? = nil
    var kindReader: String? = nil
    /// Character-weighted line confidence from the Apple Vision label transcript. Gemma does not return a score.
    var reading: Double? = nil

    var section: BoxFolderConfidenceSection {
        // Initial review cutoffs. Retain the scores and section so later runs can be used to tune them.
        guard let detection, let reading,
              (0.8...1).contains(detection), (0.8...1).contains(reading) else { return .low }
        return .high
    }
}

struct BoxFolderLabelProposal: Equatable {
    let classification: DocumentClassification
    let confidence: BoxFolderReviewConfidence
}

struct BoxFolderReviewDecision: Codable, Equatable, Sendable {
    let fileIndex: Int
    let section: BoxFolderConfidenceSection
    let confidence: BoxFolderReviewConfidence
    let proposed: DocumentClassification
    let final: DocumentClassification
}

// MARK: - Manual Tag Segment

/// One image shown in the manual tagging UI, with its corrected rotation. A context image
/// is the nearest preceding box/folder label — shown for orientation but NOT tagged.
struct ManualTagImage: Identifiable {
    let id = UUID()
    let url: URL
    var rotationDegrees: Int
    let isContext: Bool
}

// MARK: - Manual Segmentation + Tagging (fully human mode)

/// The kind of a photo in the manual segmentation UI. Box/folder photos are dividers that
/// receive only a type token; documents are grouped into tagged segments.
enum ManualPhotoKind: Hashable { case document, box, folder }

/// One image in the fully-manual segmentation UI. Rotation and kind are user-editable.
struct ManualSegImage: Identifiable {
    let id = UUID()
    let fileIndex: Int          // stable index into the run's `files`/`jobs` arrays — the key
    let url: URL
    var rotationDegrees: Int
    var kind: ManualPhotoKind
    var startsTreeFolder: Bool = false
    var isSecondFacingPage: Bool = false
}

/// A document segment the user has identified and tagged. Its pages drop out of the viewer.
struct CompletedManualSegment: Identifiable {
    let id = UUID()
    let indices: [Int]          // ordered indices into `manualSegImages`; first is the segment start
    var tags: SegmentTagData
}

/// Date + subject tags the user enters for one manually-defined segment. (The trailing "Unread"
/// tag is added automatically by `MacOSTagger.applyTags` in stamping modes, so it is not seeded here.)
struct SegmentTagData {
    var year: String = ""
    var month: String = ""      // "M Month", e.g. "3 March"
    var day: String = ""        // "Day D"
    var dateUncertain: Bool = false
    var subjectTags: [String] = []
    /// Human-set 0...3 rating; 0 is deliberately emitted as no Finder tag.
    var quality: Int = 0
    /// W37.dual-date — the covering letter's date, typed as a wire value ("1958", "1958-03",
    /// "1958-03-12", "1950s"); empty = none. An invalid value is never written.
    var sentWith: String = ""
    var sentWithUncertain: Bool = false
    /// W46.date-route-other-paths — what the dating route filled the date with (autoDate), for the catalogue and header.
    var datingFill: DateRoute.CardFill? = nil
    var dateEdited = false

    /// False while `sentWith` holds text that is not a valid date (the card refuses to save).
    var sentWithIsValid: Bool { EnclosureDates.parseManual(sentWith) != .invalid }
    /// W40.processor-date-field — set by the card's typed fields while their text cannot be read as a date.
    var dateTextUnreadable = false
    var sentWithTextUnreadable = false
    /// S-325 — preserves unreadable typed text across Back/Next card navigation so the warning and text stay intact.
    var unreadableDateText = ""
    var unreadableSentWithText = ""
    /// Both dates can be saved as they stand (the card refuses to save otherwise).
    var datesAreValid: Bool { sentWithIsValid && !dateTextUnreadable && !sentWithTextUnreadable }
    /// The own date the Year / Month / Day strings name, for the typed Date field; setting it rewrites all three.
    var ownDate: ArchiveDate? {
        get { TypedDateTags.date(year: year, month: month, day: day) }
        set { (year, month, day) = TypedDateTags.components(newValue).tuple }
    }
    var dateComponents: TypedDateTags.Components { .init(year: year, month: month, day: day) }
    struct ReviewDate: Equatable {
        let fields: TypedDateTags.Components
        let uncertain: Bool
        let edited: Bool
        let fill: DateRoute.CardFill?
    }
    var reviewDate: ReviewDate {
        get { ReviewDate(fields: dateComponents, uncertain: dateUncertain, edited: dateEdited, fill: datingFill) }
        set {
            (year, month, day) = newValue.fields.tuple
            dateUncertain = newValue.uncertain
            dateEdited = newValue.edited
            datingFill = newValue.fill
        }
    }
    /// Take an auto-date reply: as the date it names when it names one, so what is written is what the field shows
    /// (no unseen Day beside a year), else verbatim, so the field shows the reply for fixing.
    mutating func setDate(fromReply reply: GeneratedTags) {
        if let d = TypedDateTags.date(in: reply) { ownDate = d; return }
        (year, month, day) = (reply.year ?? "", reply.month ?? "", reply.day ?? "")
    }
    /// Fill the date from the dating route's decision and remember what it filled.
    mutating func setDate(fromRoute decision: DateRoute.Decision) {
        setDate(fromReply: decision.dateTags)
        dateUncertain = decision.dateUncertain
        datingFill = DateRoute.CardFill(decision: decision, fields: dateComponents, dateUncertain: dateUncertain)
    }
    /// The route's decision while the card still holds the date it filled.
    var standingDating: DateRoute.Decision? {
        datingFill?.standing(fields: dateComponents, dateUncertain: dateUncertain)
    }
}

/// Dating inputs already read for this run, kept until post-tagging review finishes.
struct EnclosureDateReview {
    struct ManualOverride {
        var sentWith: String
        var uncertain: Bool
        var rejectedCover: Bool
        /// W49.proc-manual-repoint-relation: the covering letter's first-page source URL when the user
        /// selected or re-pointed the enclosure in the manual tag sheet.
        var chosenCoverSource: URL? = nil
    }
    var inheritance: DateRoute.Inheritance?
    var decision: DateRoute.Decision?
    var phoneMonth: String? = nil
    var manual: ManualOverride? = nil
}

/// One document segment presented for manual/human tagging (feature 6).
struct ManualTagSegment: Identifiable {
    var id = UUID()
    /// Index into the processor's `segments` array.
    let segmentIndex: Int
    /// Images to display: an optional leading box/folder context image, then the segment pages.
    var images: [ManualTagImage]
    // Editable date fields
    var year: String = ""
    var month: String = ""      // "M Month", e.g. "3 March"
    var day: String = ""        // "Day D", e.g. "Day 15"
    var dateUncertain: Bool = false
    var subjectTags: [String] = []
    /// Human-set 0...3 rating; 0 is deliberately emitted as no Finder tag.
    var quality: Int = 0
    /// True while the auto-date LLM prefetch for this segment is still in flight.
    var dateLoading: Bool = false
    /// W37.dual-date + W49.proc-manual-repoint-relation — the enclosure relation: the covering letter's
    /// index into `segments`. Seeded from `DocumentSegment.enclosureOf`; the owner can clear it (→ nil)
    /// or re-point it at another earlier document in the manual tag sheet.
    var enclosureOfSegmentIndex: Int? = nil
    /// The segmenter's original proposed cover index (for UI hint only; nil if none was proposed).
    var proposedEnclosureOfSegmentIndex: Int? = nil
    /// The covering letter's first page file name, for display only.
    var enclosureCoverName: String? = nil
    /// Explicit covering-letter date (wire value); empty = take it from the relation's cover, if any.
    var sentWith: String = ""
    var sentWithUncertain: Bool = false
    /// W46.date-route-other-paths — what the dating route filled the date with, for the catalogue and header.
    var datingFill: DateRoute.CardFill? = nil
    var dateInheritance: DateRoute.Inheritance? = nil
    var dateEdited = false

    /// False while `sentWith` holds text that is not a valid date (the sheet refuses to advance).
    var sentWithIsValid: Bool { EnclosureDates.parseManual(sentWith) != .invalid }
    /// W40.processor-date-field — set by the sheet's typed fields while their text cannot be read as a date.
    var dateTextUnreadable = false
    var sentWithTextUnreadable = false
    /// S-325 — preserves unreadable typed text across Back/Next card navigation so the warning and text stay intact.
    var unreadableDateText = ""
    var unreadableSentWithText = ""
    /// Both dates can be saved as they stand (the sheet refuses to advance otherwise).
    var datesAreValid: Bool { sentWithIsValid && !dateTextUnreadable && !sentWithTextUnreadable }
    /// The own date the Year / Month / Day strings name, for the typed Date field; setting it rewrites all three.
    var ownDate: ArchiveDate? {
        get { TypedDateTags.date(year: year, month: month, day: day) }
        set {
            let fields = TypedDateTags.components(newValue)
            if fields != dateComponents { datingFill = nil; dateEdited = true }
            (year, month, day) = fields.tuple
        }
    }
    var ownDateTags: GeneratedTags {
        var tags = GeneratedTags()
        TypedDateTags.write(dateComponents, to: &tags)
        tags.dateUncertain = dateUncertain
        return tags
    }

    mutating func refreshInheritedDate(from cover: GeneratedTags?, coverDatedByFolder: Bool = false) {
        guard !dateTextUnreadable, standingDating != nil, let dateInheritance else { return }
        let source = cover.map { (tags: $0, file: enclosureCoverName) }
        setDate(fromRoute: dateInheritance.resolve(cover: source, coverDatedByFolder: coverDatedByFolder))
    }

    var dateComponents: TypedDateTags.Components { .init(year: year, month: month, day: day) }
    struct ReviewDate: Equatable {
        let fields: TypedDateTags.Components
        let uncertain: Bool
        let edited: Bool
        let fill: DateRoute.CardFill?
    }
    var reviewDate: ReviewDate {
        get { ReviewDate(fields: dateComponents, uncertain: dateUncertain, edited: dateEdited, fill: datingFill) }
        set {
            (year, month, day) = newValue.fields.tuple
            dateUncertain = newValue.uncertain
            dateEdited = newValue.edited
            datingFill = newValue.fill
        }
    }
    /// Take an auto-date reply: as the date it names when it names one, so what is written is what the field shows
    /// (no unseen Day beside a year), else verbatim, so the field shows the reply for fixing.
    mutating func setDate(fromReply reply: GeneratedTags) {
        if let d = TypedDateTags.date(in: reply) {
            (year, month, day) = TypedDateTags.components(d).tuple
            return
        }
        (year, month, day) = (reply.year ?? "", reply.month ?? "", reply.day ?? "")
    }
    /// Fill the date from the dating route's decision and remember what it filled.
    mutating func setDate(fromRoute decision: DateRoute.Decision) {
        setDate(fromReply: decision.dateTags)
        dateUncertain = decision.dateUncertain
        datingFill = DateRoute.CardFill(decision: decision, fields: dateComponents, dateUncertain: dateUncertain)
    }
    /// The route's decision while the card still holds the date it filled.
    var standingDating: DateRoute.Decision? {
        datingFill?.standing(fields: dateComponents, dateUncertain: dateUncertain)
    }
}
