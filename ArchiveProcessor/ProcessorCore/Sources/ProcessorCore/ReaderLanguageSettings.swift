import Foundation

/// Reader-agnostic projection of the wizard's canonical `WritingCatalog.language` codes
/// onto every OCR reader's language input (S-313, owner 2026-12-14).
///
/// Canonical codes are ISO 639-1 / ISO 639-3 identifiers from `WritingCatalog.language`
/// (plus `"custom-..."` entries), never tied to one reader's supported list:
/// - **Apple Vision** receives BCP-47 tags matched against Vision's supported recognition
///   languages (or `""` for automatic detection when none match or the user cleared languages,
///   never silently falling back to `en-US`).
/// - **Prompt-based readers** (Cloud APIs, Gateway, Managed Local VLMs, Local Agent CLIs,
///   and Apple FoundationModels) receive a concise language hint resolved via `WritingCatalog`,
///   covering every world and historical language including those Apple Vision does not support.
public enum ReaderLanguageSettings {

    /// Preferred BCP-47 region/script variants when a canonical 2- or 3-letter code matches
    /// multiple entries in a reader's supported list.
    private static let preferredVariants: [String: String] = [
        "en": "en-US",
        "fr": "fr-FR",
        "de": "de-DE",
        "es": "es-ES",
        "pt": "pt-BR",
        "it": "it-IT",
        "ja": "ja-JP",
        "ko": "ko-KR",
        "ar": "ar-SA",
        "ru": "ru-RU",
        "uk": "uk-UA",
        "th": "th-TH",
        "vi": "vi-VT",
        "zh": "zh-Hant",
    ]

    /// Projects canonical `WritingCatalog.language` codes onto a BCP-47 supported list
    /// (such as Apple Vision's `VNRecognizeTextRequest.supportedRecognitionLanguages`).
    ///
    /// Order is preserved and duplicates are removed. Codes not in `supported` (such as
    /// historical languages like `"ota"` or `"custom-..."` names) are omitted rather than
    /// coerced to English.
    public static func visionRecognitionLanguages(for codes: [String], supported: [String]) -> [String] {
        guard !codes.isEmpty, !supported.isEmpty else { return [] }
        let lowerToOriginal = Dictionary(
            supported.map { ($0.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var out: [String] = []
        var seen = Set<String>()
        func append(_ tag: String) {
            let key = tag.lowercased()
            if seen.insert(key).inserted { out.append(tag) }
        }

        for raw in codes {
            let code = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty, !code.hasPrefix("custom-") else { continue }
            let lower = code.lowercased()

            // 1. Exact case-insensitive match (e.g., "zh-Hant", "en-US", "ja-JP").
            if let exact = lowerToOriginal[lower] {
                append(exact)
                continue
            }

            // 2. Preferred regional/script variant if present in `supported`.
            let primary = lower.split(separator: "-").first.map(String.init) ?? lower
            if let preferred = preferredVariants[primary],
               let matched = lowerToOriginal[preferred.lowercased()] {
                append(matched)
                // For Chinese, include Simplified alongside Traditional when both are supported
                // because canonical `"zh"` spans both scripts.
                if primary == "zh", let hans = lowerToOriginal["zh-hans"] {
                    append(hans)
                }
                continue
            }

            // 3. First supported BCP-47 tag with the same primary ISO language subtag.
            if let first = supported.first(where: {
                $0.lowercased().split(separator: "-").first.map(String.init) == primary
            }) {
                append(first)
            }
        }
        return out
    }

    /// Comma-separated string suitable for `DefaultsKeys.visionLanguages`.
    /// Returns `""` when no codes match (so Apple Vision uses automatic language detection
    /// rather than stale `"en-US"`).
    public static func visionDefaultsValue(for codes: [String], supported: [String]) -> String {
        visionRecognitionLanguages(for: codes, supported: supported).joined(separator: ", ")
    }

    /// Human-readable names for every canonical code, including historical and custom entries.
    public static func displayNames(for codes: [String]) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for raw in codes {
            let code = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty else { continue }
            let name = WritingCatalog.language.entry(code)?.name ?? code
            if seen.insert(name.lowercased()).inserted {
                out.append(name)
            }
        }
        return out
    }

    /// Concise language hint for prompt-based readers (Cloud APIs, Gateway, Managed Local VLMs,
    /// Local Agent CLIs, and Apple FoundationModels). Returns `nil` when no languages are set.
    public static func promptHint(for codes: [String]) -> String? {
        let names = displayNames(for: codes)
        guard !names.isEmpty else { return nil }
        return "Expected document language(s): \(names.joined(separator: ", "))."
    }

    /// Combines an optional user custom prompt with the language hint for prompt-based readers.
    /// Returns `userPrompt` unchanged when `languages` is empty.
    public static func effectiveCustomPrompt(userPrompt: String?, languages: [String]) -> String? {
        guard let hint = promptHint(for: languages) else { return userPrompt }
        let trimmed = userPrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty { return hint }
        if trimmed.localizedCaseInsensitiveContains(hint) { return userPrompt }
        return "\(hint)\n\(trimmed)"
    }
}
