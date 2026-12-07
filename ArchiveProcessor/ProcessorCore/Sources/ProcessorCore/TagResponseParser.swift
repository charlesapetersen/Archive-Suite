import Foundation
import ArchiveCore

public enum TagResponseParser {
    /// nil when the reply holds no JSON object, or one with neither `subject_tags` nor `year` (W49.proc-fix-s042: a
    /// failed call, not an answer).
    public static func parse(_ raw: String, vocabulary: [String] = []) -> GeneratedTags? {
        // Extract JSON from the response (model may wrap in markdown code fences)
        var jsonStr = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if jsonStr.hasPrefix("```") {
            let lines = jsonStr.components(separatedBy: .newlines)
            jsonStr = lines.dropFirst().dropLast().joined(separator: "\n")
        }
        // Find JSON object
        if let start = jsonStr.firstIndex(of: "{"), let end = jsonStr.lastIndex(of: "}"), start <= end {
            jsonStr = String(jsonStr[start...end])
        }

        guard let data = jsonStr.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["subject_tags"] != nil || json["year"] != nil else {
            return nil   // no JSON, or JSON that is not tags (an `{"error": …}` body with a 200)
        }

        var tags = GeneratedTags()
        // Coerce year/month/day: models frequently return these as JSON numbers, not strings.
        // Normalize bare-number months/days to SPEC format ("M Month" / "Day N").
        tags.year = GeneratedTags.stringField(json["year"])
        if let rawMonth = GeneratedTags.stringField(json["month"]) {
            if let n = GeneratedTags.monthNumber(from: rawMonth), GeneratedTags.monthTag(n) != nil {
                // "03 March" (the prompt's example form), "3 March" or a bare number/name → the written "3 March"
                tags.month = GeneratedTags.monthTag(n)
            } else {
                tags.month = rawMonth
            }
        }
        if let rawDay = GeneratedTags.stringField(json["day"]) {
            if let n = GeneratedTags.dayNumber(from: rawDay) {
                tags.day = "Day \(n)"
            } else {
                tags.day = rawDay
            }
        }
        tags.dateUncertain = json["date_uncertain"] as? Bool ?? false
        // Enforce both the upper bound and, when configured, the controlled vocabulary. The prompt is
        // advisory; models can still invent values or alter case/spacing, so canonicalize at this boundary.
        // W44.reocr-spec: Poor OCR is a person's flag, even if a configured vocabulary includes it.
        // Filter before the cap so it cannot displace a legitimate subject, and again after canonicalization.
        func isPoorFlag(_ value: String) -> Bool {
            isSameTag(value.trimmingCharacters(in: .whitespacesAndNewlines), DocumentTags.poorOCRTag)
        }
        tags.subjectTags = ControlledVocabulary.enforce(
            (json["subject_tags"] as? [String] ?? []).filter { !isPoorFlag($0) }, vocabulary: vocabulary)
            .filter { !isPoorFlag($0) }
        // Malformed date strings are also model-controlled tag positions; none can smuggle in the flag.
        if let year = tags.year, isPoorFlag(year) { tags.year = nil }
        if let month = tags.month, isPoorFlag(month) { tags.month = nil }
        if let day = tags.day, isPoorFlag(day) { tags.day = nil }
        tags.format = json["format"] as? String
        tags.authorName = Self.names(json["author_name"])
        tags.recipientName = Self.names(json["recipient_name"])
        tags.authorLocation = json["author_location"] as? String
        tags.recipientLocation = json["recipient_location"] as? String
        tags.publicationName = json["publication_name"] as? String
        return tags
    }

    /// A name field as a single string in the tagging reply. A model may answer several names as a JSON array;
    /// join them with "; " rather than drop them.
    private static func names(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        guard let list = value as? [Any] else { return nil }
        let parts = list.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }
}
