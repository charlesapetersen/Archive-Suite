import Foundation
import ArchiveCore
import ProcessorCore

@MainActor
class TagGenerator: ObservableObject {

    nonisolated static func markerTags(for type: ItemType) -> GeneratedTags {
        GeneratedTags(subjectTags: [type.tokenName])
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
        dayFirst: Bool = false,
        datingEnabled: Bool = true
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
            dayFirst: dayFirst,
            datingEnabled: datingEnabled
        )

        do {
            let rawResponse = try await callLLM(prompt: prompt, provider: provider, model: model, thinkingLevel: thinkingLevel, apiKey: apiKey, gatewayConfig: gatewayConfig, localAgent: localAgent)
            guard let tags = TagResponseParser.parse(rawResponse, vocabulary: vocabulary) else {
                return (GeneratedTags(dateUncertain: datingEnabled), "the reply was not the tag JSON")
            }
            return (datingEnabled ? tags : tags.withoutInferredDate, nil)
        } catch {
            return (GeneratedTags(dateUncertain: datingEnabled), Self.failureReason(error))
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
}


extension GeneratedTags {
    var withoutInferredDate: GeneratedTags {
        var copy = self
        copy.year = nil
        copy.month = nil
        copy.day = nil
        copy.historicalDate = nil
        copy.dateUncertain = false
        return copy
    }
}
