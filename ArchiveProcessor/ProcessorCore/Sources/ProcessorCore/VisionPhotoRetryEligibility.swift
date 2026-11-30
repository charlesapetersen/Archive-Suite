import Foundation

/// The value-only checks for the Vision-first photograph reread pilot.
public enum VisionPhotoRetryEligibility {
    private static let confidenceCut = 0.995

    public static func needsRereading(confidence: Double?, text: String?, errorMessage: String?, errorCode: String?,
                                     hasSecondReader: Bool, isImported: Bool, hasNewspaperLayout: Bool) -> Bool {
        guard let confidence, errorMessage == nil, errorCode == nil,
              text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
              !hasSecondReader, !isImported, !hasNewspaperLayout else { return false }
        return (0...confidenceCut).contains(confidence)
    }

    public static func eligible(kind: PageKindName, photographed: Bool, confidence: Double,
                                minimumConfidence: Double) -> Bool {
        photographed && confidence >= minimumConfidence && (kind == .printed || kind == .typewritten)
    }
}
