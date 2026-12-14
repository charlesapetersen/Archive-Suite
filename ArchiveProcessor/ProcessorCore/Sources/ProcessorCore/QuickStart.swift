public enum QuickStartChoice: String, CaseIterable, Identifiable, Sendable {
    case fastFree
    case higherAccuracyMac
    case subscription
    case cloudAPI

    public var id: String { rawValue }
}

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

    public func warning(for choice: QuickStartChoice?, offersLocalModels: Bool = true) -> String? {
        guard choice == .fastFree else { return nil }
        if vertical {
            let alternative = offersLocalModels ? "Higher Accuracy on this Mac or a Cloud Reader" : "a Cloud Reader"
            return "For vertical text, choose \(alternative). Check the column order on a sample."
        }
        if nonLatin { return "Try a few pages first. Check the script and reading order against the originals." }
        if !handSamples.isEmpty || earlyPrint {
            return "Check a few pages of older handwriting or print against the originals."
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

    public var subtitle: String {
        guard reader != nil else { return "Allow more disk space for local models or choose another option." }
        if downloads.isEmpty { return "Uses local models already on this Mac for offline reading." }
        return "Downloads local models for offline reading based on your pages and disk space."
    }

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
