/// What rotation detection decided for a page: the clockwise correction (nil = keep the OCR model's own guess),
/// and whether the selected checks could settle its orientation.
public struct RotationVerdict: Sendable, Equatable {
    public var correction: Int?
    public var unsure: Bool
    public var comparativeVoteFailed: Bool

    public init(correction: Int?, unsure: Bool = false, comparativeVoteFailed: Bool = false) {
        self.correction = correction
        self.unsure = unsure
        self.comparativeVoteFailed = comparativeVoteFailed
    }
}

public enum RotationAgreement {
    /// The agreement rule (W46.rotation-default; Phase 4, `13-stage-rules/01-reading-copy.md`): Vision and PP-LCNet
    /// agreeing settle the page. Otherwise, or when Vision abstains, the measured cloud route answers (`cloud`, the
    /// comparative call via the gateway or OpenRouter), Vision's answer standing in when that call fails, as
    /// W46.rotation-routes scored "agree, else llmSingle (Vision if it abstains)". That stand-in is marked unsure, as
    /// the free rule marks a disagreement: the scored chain never met a failed call, and a disagreement is where Vision
    /// fails (measurement review 2026-11-11, P13-3). With no cloud route (a run on a model on this Mac or an AI
    /// subscription) the page is marked unsure but carries the best single detector's suggestion, so Rotation Review
    /// opens it upright rather than bare (W50.beta2-proc-r5-rotation-and-review-keys): Vision's vote when Vision read
    /// a clear direction, else PP-LCNet's, else 0. PP-LCNet's suggestion is never applied unreviewed: it flips
    /// right-to-left scripts, and the page stays unsure.
    /// A build whose PP-LCNet does not load (`lcnetLoaded` false) runs Vision alone rather than leaving every page:
    /// each page is still marked unsure, since nothing checked it.
    public static func verdict(vision: Int?, lcnet: Int?, cloud: (@Sendable () async -> Int?)?,
                               lcnetLoaded: Bool = true) async -> RotationVerdict {
        if let vision, vision == lcnet { return RotationVerdict(correction: vision) }
        if !lcnetLoaded, cloud == nil { return RotationVerdict(correction: vision ?? 0, unsure: true) }
        if let cloud, let c = await cloud() { return RotationVerdict(correction: c) }
        return RotationVerdict(correction: vision ?? lcnet ?? 0, unsure: true)
    }
}
