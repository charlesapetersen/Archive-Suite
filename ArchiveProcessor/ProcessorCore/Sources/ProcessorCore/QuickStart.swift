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
    public let languages: [String]
    public let scripts: Set<String>
    public let handSamples: [String]
    public let earlyPrint: Bool
    public let vertical: Bool
    public let nonLatin: Bool

    public init(languages: [String], midpoint: Double?, kurrent: Bool, fraktur: Bool,
                vertical: Bool, nonLatin: Bool, scripts: Set<String> = []) {
        self.languages = languages
        self.scripts = scripts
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

    /// Measured Antigravity CLI (`agy`) subscription route + model for Gemini, driven by the collection's
    /// language, script, and material mix (`W52.proc-gemini-helium-language-routing`).
    public struct GeminiSubscriptionRoute: Equatable, Sendable {
        public let routeID: String
        public let modelID: String

        public static let helium = Self(routeID: "gemini-helium-app", modelID: "gemini-helium-low")
        public static let hydrogen = Self(routeID: "gemini4-hydrogen-app", modelID: "gemini-4-hydrogen-low")
        /// Direct Gemini API default until a Helium API endpoint ships.
        public static let paidAPIDefaultModelID = "gemini-4-hydrogen"
    }

    private static let hebrewLanguages: Set<String> = [
        "he", "yi", "lad", "jpr", "jrb", "arc", "sam", "hbo"
    ]
    private static let hebrewScripts: Set<String> = ["hebrew", "Hebr", "Samr"]
    /// Scripts where paired benchmarks showed `gemini-helium-low` tying or beating `gemini-4-hydrogen-low`:
    /// Latin forms, East/SE Asian scripts, and well-resourced print scripts (Cyrillic, Greek, Arabic/Perso-Urdu, Devanagari).
    /// Any other non-Latin script (e.g., Ethiopic, Cherokee, Armenian, Tibetan, Javanese, Syriac, Georgian, Coptic,
    /// Cuneiform, `otherHistorical`) is routed to `gemini-4-hydrogen-low`.
    private static let heliumEligibleScripts: Set<String> = [
        "latin", "kurrent", "fraktur", "Latn",
        "chinese", "japanese", "korean", "Hani", "Hans", "Hant", "Jpan", "Kore",
        "Thai", "Laoo", "Mymr", "Khmr",
        "cyrillic", "Cyrl", "greek", "Grek", "arabic", "Arab", "persianOttomanUrdu", "devanagari", "Deva"
    ]

    /// Choose the default Gemini model on Antigravity subscription (`agy`) from the user's chosen language/script
    /// and material mix: route Hebrew, multi-column tabular handwriting, and hard low-resource non-Latin scripts
    /// to `gemini-4-hydrogen-low`; otherwise default to `gemini-helium-low`.
    public func geminiSubscriptionRoute(mix: [String: Double] = [:],
                                        strata: [String: Double] = [:]) -> GeminiSubscriptionRoute {
        let lowerLangs = Set(languages.map { $0.lowercased() })
        let effectiveScripts = scripts.union(WritingCatalog.typicalScripts(for: languages))

        if !lowerLangs.isDisjoint(with: Self.hebrewLanguages)
            || !effectiveScripts.isDisjoint(with: Self.hebrewScripts)
            || (strata["N4"] ?? 0) > 0 {
            return .hydrogen
        }

        let hasRegisters = (mix["registers"] ?? 0) > 0
        let hasFormsOrTables = (mix["forms"] ?? 0) > 0 || (strata["L4"] ?? 0) > 0
        let hasHandwriting = (mix["handwritten"] ?? 0) > 0 || (mix["mixed"] ?? 0) > 0 || !handSamples.isEmpty
        if hasRegisters || (hasFormsOrTables && hasHandwriting) {
            return .hydrogen
        }

        if effectiveScripts.contains(where: { !Self.heliumEligibleScripts.contains($0) }) {
            return .hydrogen
        }

        return .helium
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
