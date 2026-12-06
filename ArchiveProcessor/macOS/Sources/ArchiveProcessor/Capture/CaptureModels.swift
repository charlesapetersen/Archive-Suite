import Foundation
import ArchiveCore

/// The kind of thing a captured photo (and its group) represents. Mirrors the on-phone
/// grouping controls and the app's existing box/folder classification.
enum CaptureGroupType: String, Codable, CaseIterable {
    case document
    case box
    case folder

    /// The item type a box/folder group's outputs carry (nil for ordinary documents).
    var itemType: ItemType? {
        switch self {
        case .box: return .box
        case .folder: return .folder
        case .document: return nil
        }
    }

    /// The Finder colour the user chose for this type, if any (W40.suite-item-types; none by default).
    var colorTag: String? { itemType.flatMap(ItemTypeColourSetting.colorTag(for:)) }

    /// The settled class of a page the phone grouped: a box or folder photo is its label, a document's first
    /// page starts it and the rest continue it. Process Files (`applyPreGroupedClassifications`) and Live
    /// Capture (`writeSegmentFiles`) both use it, so the two write the same Classification line on page 2.
    func classification(isStart: Bool) -> DocumentClassification {
        switch self {
        case .box: .boxLabel
        case .folder: .folderLabel
        case .document: isStart ? .documentStart : .documentContinuation
        }
    }
}

/// One photo received from the phone during a live-capture session, already written to the
/// session's incoming folder.
struct CapturedPhoto: Identifiable, Equatable {
    let id = UUID()
    let url: URL              // local file in the session folder
    let groupId: String      // phone-assigned group identifier
    let seq: Int             // phone capture sequence (global order)
    let type: CaptureGroupType
    /// Minimal on-phone tagging. Quality is per-photo ("Q1"…"Q3"; a page can override its
    /// group's default). Year/month are the group's date, repeated on each of its photos. Mutable:
    /// pages stream in as shot (before tagging), then `markSegmentComplete` attaches the segment's
    /// tags when the phone ends the segment.
    var quality: String?
    var year: Int?
    var month: Int?
    var preservationFingerprint: PreservationCopy.Fingerprint? = nil

    static func == (lhs: CapturedPhoto, rhs: CapturedPhoto) -> Bool { lhs.id == rhs.id }
}

/// A contiguous group of captured photos (a document / box / folder), as grouped on the phone.
struct CaptureGroup: Identifiable {
    let id: String           // groupId
    var type: CaptureGroupType
    var photos: [CapturedPhoto]
    /// Ordering key = the smallest seq among its photos (first-captured wins).
    var order: Int { photos.map { $0.seq }.min() ?? .max }
    /// Group date = first non-nil year/month among its photos (all should match).
    var year: Int? { photos.compactMap { $0.year }.first }
    var month: Int? { photos.compactMap { $0.month }.first }
    /// The group's quality default (first page's; per-page Q3 overrides live on the photos).
    var quality: String? { photos.first?.quality }
}

/// Tags the Mac operator enters for a segment during Live Capture. Subjects are the piece the phone
/// doesn't capture; year/month and the human 0...3 Quality rating can be adjusted here.
struct MacSegmentTags: Equatable, Codable {
    var subjects: [String] = []
    var quality: Int = 0
    var year: Int? = nil
    var month: Int? = nil
    /// A date entered on the Mac whose precision cannot travel in the phone's year and month.
    var historicalDate: ArchiveDate? = nil
}
