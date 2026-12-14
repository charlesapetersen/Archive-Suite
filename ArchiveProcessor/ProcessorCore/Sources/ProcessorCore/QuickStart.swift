/// The historical comparison sets used by both the Advisor and Quick Start.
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

    public var visionWarning: String? {
        if vertical { return "Apple Vision can miss vertical text. Try a different reader and check the column order." }
        if nonLatin { return "Apple Vision may struggle with this script. Check a few pages in the original language first." }
        if !handSamples.isEmpty || earlyPrint {
            return "Apple Vision can miss older handwriting or typefaces. Try a few pages with a higher accuracy reader."
        }
        return nil
    }
}

/// Estimates are in decimal GB, rounded to tenths like the model catalogue.
/// The caller supplies only models offered on this Mac, with their current sizes.
public struct QuickStartDownloads: Equatable, Sendable {
    public enum Model: CaseIterable, Sendable {
        case qwen9, qwenVL, lightOn, ovis, itemFields

        public var canReadBatch: Bool { self != .ovis && self != .itemFields }
    }

    public let reader: Model?
    public let downloads: [Model]
    public let requiredGB: Double

    public init(profile: WritingProfile, budgetGB: Double, availableGB: Double,
                softwareGB: Double, sizes: [Model: Double], installed: Set<Model>) {
        // A starting order for pilots, not script-specific accuracy scores.
        // Qwen-VL has the Meiji pilot, LightOn leads the Mac handwriting sample.
        let order: [Model]
        if profile.vertical || profile.nonLatin {
            order = [.qwenVL, .qwen9, .lightOn, .ovis, .itemFields]
        } else if !profile.handSamples.isEmpty {
            order = [.lightOn, .qwenVL, .qwen9, .itemFields, .ovis]
        } else if profile.earlyPrint {
            order = [.qwen9, .lightOn, .qwenVL, .ovis, .itemFields]
        } else {
            order = [.qwen9, .qwenVL, .lightOn, .itemFields, .ovis]
        }
        let limit = (max(0, min(budgetGB, availableGB)) * 10).rounded(.down)
        var used = 0.0
        var queue: [Model] = []
        var first: Model?
        for model in order {
            guard let size = sizes[model], model.canReadBatch || first != nil else { continue }
            if !installed.contains(model) {
                // The item-field pass also needs the 8B image reader.
                if model == .itemFields && !installed.contains(.qwenVL) && !queue.contains(.qwenVL) { continue }
                let total = used + (size * 10).rounded() + (queue.isEmpty ? (softwareGB * 10).rounded() : 0)
                guard total <= limit else { continue }
                queue.append(model)
                used = total
            }
            if first == nil { first = model }
        }
        reader = first
        downloads = queue
        requiredGB = used / 10
    }
}
