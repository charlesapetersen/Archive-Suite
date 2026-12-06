import Foundation
import ArchiveCore
import ProcessorCore

@MainActor
class TagGenerator: ObservableObject {

    nonisolated static func markerTags(for type: ItemType) -> GeneratedTags {
        GeneratedTags(subjectTags: [type.tokenName], colorTag: ItemTypeColourSetting.colorTag(for: type))
    }

    func generateTags(
        for segment: DocumentSegment,
        nearbySegments: [DocumentSegment],
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        vocabulary: [String] = [],
        gatewayConfig: GatewayConfig? = nil,
        localAgent: LocalAgentConfig? = nil,
        dayFirst: Bool = false
    ) async -> GeneratedTags {
        await generateTagsReporting(for: segment, nearbySegments: nearbySegments, provider: provider, model: model,
                                    thinkingLevel: thinkingLevel, apiKey: apiKey, vocabulary: vocabulary,
                                    gatewayConfig: gatewayConfig, localAgent: localAgent, dayFirst: dayFirst).tags
    }

    /// W49.proc-fix-s042 — the tags, and why the tagging call gave none when it failed: it threw (after
    /// `NetworkSession`'s own retries) or its reply was not the tag JSON. nil when the call answered, or when no call
    /// was made (a label, a document with no text). The tags on a failure are the old fallback, unchanged.
    func generateTagsReporting(
        for segment: DocumentSegment,
        nearbySegments: [DocumentSegment],
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        vocabulary: [String] = [],
        gatewayConfig: GatewayConfig? = nil,
        localAgent: LocalAgentConfig? = nil,
        dayFirst: Bool = false
    ) async -> (tags: GeneratedTags, failure: String?) {
        if segment.isBox {
            return (Self.markerTags(for: .box), nil)
        }
        if segment.isFolder {
            return (Self.markerTags(for: .folder), nil)
        }

        let text = segment.combinedText
        guard !text.isEmpty else { return (GeneratedTags(ocrFailed: true), nil) }

        let prompt = TaggingPrompt.make(
            text: text,
            nearbyTexts: nearbySegments.prefix(3).map { $0.combinedText },
            vocabulary: vocabulary,
            dayFirst: dayFirst
        )

        do {
            let rawResponse = try await callLLM(prompt: prompt, provider: provider, model: model, thinkingLevel: thinkingLevel, apiKey: apiKey, gatewayConfig: gatewayConfig, localAgent: localAgent)
            guard let tags = parseTagResponse(rawResponse, vocabulary: vocabulary) else {
                return (GeneratedTags(dateUncertain: true), "the reply was not the tag JSON")
            }
            return (tags, nil)
        } catch {
            return (GeneratedTags(dateUncertain: true), Self.failureReason(error))
        }
    }

    private func callLLM(
        prompt: String,
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        gatewayConfig: GatewayConfig? = nil,
        localAgent: LocalAgentConfig? = nil
    ) async throws -> String {
        try await LLMTextClient.complete(prompt: prompt, provider: provider, model: model,
                                         thinkingLevel: thinkingLevel, apiKey: apiKey,
                                         gatewayConfig: gatewayConfig, localAgent: localAgent, maxTokens: 512, timeout: 120)
    }

    /// A failed call's reason for the status line and the run log: the error's own text, cut to one short line.
    nonisolated static func failureReason(_ error: Error) -> String {
        if let url = error as? URLError {
            switch url.code {
            case .cancelled: return "the request was cancelled (a spend cap or Stop)"
            case .timedOut: return "the request timed out"
            case .notConnectedToInternet, .networkConnectionLost: return "the network connection was lost"
            default: break
            }
        }
        let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return line.isEmpty ? String(describing: error) : String(line.prefix(120))
    }

    /// nil when the reply holds no JSON object, or one with neither `subject_tags` nor `year` (W49.proc-fix-s042: a
    /// failed call, not an answer).
    private func parseTagResponse(_ raw: String, vocabulary: [String] = []) -> GeneratedTags? {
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
