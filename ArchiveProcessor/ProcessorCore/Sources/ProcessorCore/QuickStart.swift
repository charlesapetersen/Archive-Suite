public enum QuickStartChoice: String, CaseIterable, Identifiable, Sendable {
    case fastFree
    case higherAccuracyMac
    case subscription
    case cloudAPI

    public var id: String { rawValue }
}

/// The historical comparison sets used for setup and detailed comparisons.
/// The dates describe the samples, not a hard cutoff for recognizing a script.
public struct WritingProfile: Equatable, Sendable {
    public let handSamples: [String]
    public let earlyPrint: Bool
    public let vertical: Bool
    public let nonLatin: Bool

    public init(languages: [String], midpoint: Double?, kurrent: Bool, fraktur: Bool,
                vertical: Bool, nonLatin: Bool) {
        var hands: [String] = []
        if let midpoint, midpoint < 1600 { hands.append("L7") }
        if let midpoint, (1600...1850).contains(midpoint),
           !Set(languages).isDisjoint(with: ["nl", "es", "pt"]) { hands.append("L5") }
        if kurrent || (languages.contains("de") && midpoint.map { (1500...1900).contains($0) } == true) {
            hands.append("L6")
        }
        handSamples = hands
        earlyPrint = fraktur || (midpoint.map { $0 < 1700 } == true)
        self.vertical = vertical
        self.nonLatin = nonLatin
    }

    /// Choose only a batch reader included in the same storage plan shown by Settings.
    public func batchReader(in plan: LocalAIPlan, installed: Set<LocalAIPlan.Model>,
                            handwritten: Bool) -> LocalAIPlan.Model? {
        let order: [LocalAIPlan.Model]
        if vertical || nonLatin { order = [.qwenVL, .qwen9, .lightOn] }
        else if handwritten || !handSamples.isEmpty { order = [.lightOn, .qwenVL, .qwen9] }
        else { order = [.qwen9, .qwenVL, .lightOn] }
        return order.first(where: installed.contains) ?? order.first(where: plan.selected.contains)
    }
}
