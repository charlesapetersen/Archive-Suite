import SwiftUI

/// Scripts the collection interview asks about. Kurrent and Fraktur are forms of the Latin alphabet, so they are a
/// switch, not a share; the others are asked as a share of the pages.
enum CollectionScript: String, CaseIterable, Sendable {
    case latin, kurrent, fraktur, greek, hebrew, arabic, cyrillic, chinese, devanagari

    case japanese, korean, persianOttomanUrdu, otherHistorical

    var label: String {
        switch self {
        case .latin: return "Latin alphabet (English, French, German…)"
        case .kurrent: return "German handwriting (Kurrent or secretary hand)"
        case .fraktur: return "Blackletter or Fraktur print"
        case .greek: return "Greek"
        case .hebrew: return "Hebrew"
        case .arabic: return "Arabic"
        case .cyrillic: return "Cyrillic"
        case .chinese: return "Chinese"
        case .devanagari: return "Devanagari"
        case .japanese: return "Japanese (vertical / pre-modern)"
        case .korean: return "Korean (Hangul / Hanja)"
        case .persianOttomanUrdu: return "Persian / Ottoman / Urdu"
        case .otherHistorical: return "Other historical script"
        }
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

    private static let verticalVisionWarning = "Apple Vision scored 0.29% text similarity on 40 Meiji Japanese spreads (ArchiveOCRBench N7)."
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
            let current = runsAppleVision ? " Process Files currently uses Apple Vision. Change the reader before running this batch." : ""
            notes.append(verticalVisionWarning + " The Advisor leaves it out for vertical text. Check column order on a sample." + current)
        }
        if diplomaticSpelling { notes.append(diplomaticCaveat) }
        if (documentKindShares["forms"] ?? 0) + (documentKindShares["registers"] ?? 0) >= 20 {
            notes.append("Tables and ledgers can put correct numbers in the wrong rows or columns. Check alignment against the scans before exporting or tallying figures.")
        }
        for script in CollectionScript.allCases where (scriptShares[script] ?? 0) > 0 {
            if let note = pilot(for: script, staysOnMac: staysOnMac) { notes.append(note) }
        }
        return notes
    }

    private static func pilot(for script: CollectionScript, staysOnMac: Bool) -> String? {
        // N7: ext-n7-qwen3-vl-8b.md, ext-wave1-hydrogen-20261213.md.
        // E13: ext-e13-gpt-6.2-sol.md. N9: ext-wave4-hydrogen-20261214.md.
        // N8: ext-wave3-hydrogen-20261213.md. N25: ext-n25-gpt-6.2-sol.md.
        switch script {
        case .japanese:
            if staysOnMac {
                return "For Meiji vertical print, try Qwen3-VL 8B on this Mac after downloading it. It scored 70.57% text similarity on ArchiveOCRBench N7. Test five pages and check column order. Pilot older handwriting separately."
            }
            return "For Meiji vertical print, try Gemini 4 Hydrogen Low on five pages (88.07% text similarity, ArchiveOCRBench N7). For older handwritten kuzushiji, pilot separately. GPT-6.2 Sol Low reached only 53.06% on the E13 earthquake chronicle."
        case .korean:
            let evidence = staysOnMac ? "" : " GPT-6.2 Sol Low scored 74.77% text similarity on ArchiveOCRBench N9 historical print."
            return "Pilot five Korean pages. Check that the reader keeps both Hangul and Hanja and follows the original column order." + evidence
        case .persianOttomanUrdu:
            let evidence = staysOnMac ? "" : " For Qajar Persian print, try Gemini 4 Hydrogen Low (92.10% text similarity on ArchiveOCRBench N8, a set of 39 printed pages and one handwritten document)."
            return "Pilot five pages of the particular script and hand you have. Check right-to-left order and letter forms." + evidence
        case .otherHistorical:
            return "Pilot five representative pages before running the batch. Check that the output uses the original script and marks unreadable passages. On ArchiveOCRBench N25, the tested reader returned Javanese letters on just 7 of 40 pages."
        default:
            return nil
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
