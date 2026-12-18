import ProcessorCore
import SwiftUI

/// The writing catalog can grow without adding a route or inventing a comparison sample.
struct CollectionScript: RawRepresentable, Hashable, Sendable {
    let rawValue: String

    private init(_ code: String) { rawValue = code }

    init?(rawValue: String) {
        guard WritingCatalog.script.entry(rawValue) != nil else { return nil }
        self.init(rawValue)
    }

    static let latin = Self("latin"), kurrent = Self("kurrent"), fraktur = Self("fraktur")
    static let greek = Self("greek"), hebrew = Self("hebrew"), arabic = Self("arabic")
    static let cyrillic = Self("cyrillic"), chinese = Self("chinese"), devanagari = Self("devanagari")
    static let japanese = Self("japanese"), korean = Self("korean")
    static let javanese = Self("Java")
    static let persianOttomanUrdu = Self("persianOttomanUrdu"), otherHistorical = Self("otherHistorical")

    var label: String { WritingCatalog.script.entry(rawValue)?.name ?? rawValue }

    /// Read the final separator only. A scholar's own name can contain a colon.
    static func stored(_ value: String) -> (script: Self, share: Double?)? {
        if let split = value.lastIndex(of: ":"), let script = Self(rawValue: String(value[..<split])),
           let share = Double(value[value.index(after: split)...]), share.isFinite {
            return (script, share)
        }
        return Self(rawValue: value).map { ($0, nil) }
    }

    var isLatinForm: Bool { self == .latin || self == .kurrent || self == .fraktur }

    /// The public test set its pages are judged on (`execution-plans/benchmark-corpus/00-plan.md`).
    var stratum: String? {
        switch self {
        case .arabic: return "N1"
        case .cyrillic: return "N2"
        case .greek: return "N3"
        case .hebrew: return "N4"
        case .chinese: return "N5"
        case .devanagari: return "N6"
        default: return nil
        }
    }
}

/// Script pilot advice uses the frozen ArchiveOCRBench extension cards. The new
/// samples have different material and reader settings from the Advisor's route table.
enum SettingsAdvisorIntake {
    static let guideTitle = "Historical OCR Guide"
    static let guideURL = URL(string: "https://github.com/charlesapetersen/Archive-Lab/blob/main/docs/HISTORICAL_OCR_GUIDE.md")!

    // The app's vertical-text check called all 40 Meiji spreads it was tested on vertical and none of 1,335 horizontal,
    // non-CJK or blank pages (`segbench-results/vertical-script-check.md`). The N7 reader scores this once quoted were
    // withdrawn by the 2026-12-14 integrity audit (owner, 2026-12-16: drop them).
    private static let verticalVisionWarning = "Apple Vision does not read vertical columns, so choose another reader for these pages."
    static let diplomaticCaveat = "Readers can silently modernize spelling. Ask for the original spelling where your reader accepts instructions, and check names, dates and spellings against the scans."

    static func verticalReadingBlocker(verticalText: Bool, routeID: String, stages: [String] = []) -> String? {
        guard verticalText, routeID == "apple-vision" || stages.contains("apple-vision") else { return nil }
        return "This collection has vertical text. " + verticalVisionWarning
    }

    static func caveats(scriptShares: [CollectionScript: Double], documentKindShares: [String: Double],
                        verticalText: Bool, diplomaticSpelling: Bool, staysOnMac: Bool,
                        runsAppleVision: Bool) -> [String] {
        var notes: [String] = []
        if verticalText {
            notes.append("Check column order on a sample of vertical pages.")
        }
        if diplomaticSpelling { notes.append(diplomaticCaveat) }
        if (documentKindShares["forms"] ?? 0) + (documentKindShares["registers"] ?? 0) >= 20 {
            notes.append("Tables and ledgers can put correct numbers in the wrong rows or columns. Check alignment against the scans before exporting or tallying figures.")
        }
        for script in scriptShares.keys.sorted(by: { $0.rawValue < $1.rawValue }) where (scriptShares[script] ?? 0) > 0 {
            if let note = pilot(for: script, staysOnMac: staysOnMac), !notes.contains(note) { notes.append(note) }
        }
        return notes
    }

    private static func pilot(for script: CollectionScript, staysOnMac: Bool) -> String? {
        // N7 carries no figure: its earlier draws were withdrawn (2026-12-14 audit) and the refrozen set has no Mac-local
        // reading yet (owner, 2026-12-16). E13: ext-e13-gpt-6.2-sol.md. N9: ext-clean-print-b3.md (Sol, 40 pages).
        // N8: ext-n8-hydrogen-20261217.md (Hydrogen with its own Qajar prompt, 37 pages; not a prompt-matched
        // comparison with Sol). N25: ext-n25-gpt-6.2-sol.md.
        switch script {
        case .japanese:
            if staysOnMac {
                return "For Meiji vertical print, try Qwen3-VL 8B on this Mac after downloading it. Test five pages and check column order. Pilot older handwriting separately."
            }
            return "For Meiji vertical print, try Gemini 4 Hydrogen Low on five pages and check column order. For older handwritten kuzushiji, pilot separately. GPT-6.2 Sol Low reached only 53.06% on the E13 earthquake chronicle."
        case .korean:
            let evidence = staysOnMac ? "" : " GPT-6.2 Sol Low scored 73.64% text similarity on ArchiveOCRBench N9 historical print."
            return "Pilot five Korean pages. Check that the reader keeps both Hangul and Hanja and follows the original column order." + evidence
        case .persianOttomanUrdu:
            let evidence = staysOnMac ? "" : " For Qajar Persian print, try Gemini 4 Hydrogen Low (93.39% text similarity on ArchiveOCRBench N8, a set of 36 printed pages and one handwritten decree)."
            return "Pilot five pages of the particular script and hand you have. Check right-to-left order and letter forms." + evidence
        case .javanese:
            return "Pilot five representative pages before running the batch. Check that the output uses the original script and marks unreadable passages. On ArchiveOCRBench N25, the tested reader returned Javanese letters on just 7 of 40 pages."
        default:
            guard !script.isLatinForm, script.stratum == nil else { return nil }
            return "Pilot five representative pages before running the batch. Check the original script, reading order and unreadable passages against the scans."
        }
    }
}

struct SettingsAdvisorIntakeNotes: View {
    let caveats: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(caveats, id: \.self) { note in
                Text(note).fixedSize(horizontal: false, vertical: true)
            }
            Link(SettingsAdvisorIntake.guideTitle, destination: SettingsAdvisorIntake.guideURL)
                .accessibilityIdentifier("ap.advisor.historicalOCRGuide")
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
