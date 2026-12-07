import Foundation

/// An explicit text-only backend attached to an Apple Vision run. Keeping it distinct from the
/// OCR backend makes the hybrid's privacy boundary structural: the configuration has no image URL,
/// image bytes, or image-context option to pass to a cloud client.
struct LLMTextConfiguration: Sendable {
    let provider: LLMProvider
    let model: LLMModel
    let thinkingLevel: ThinkingLevel?
    let apiKey: String

    var isUsable: Bool { provider != .appleVision && !apiKey.isEmpty }
}

/// Shared single-shot text-completion client for the tagging + collection-segmentation LLM calls.
///
/// Extracted verbatim from the (byte-for-byte) duplicated `callLLM`/`callGateway`/`callAnthropic`/
/// `callGemini`/`callMistralChat` paths in `TagGenerator` and `CollectionSegmenter`, which differed
/// only by the request `maxTokens` (512 vs 256) and `timeout` (120 s vs 60 s). Each caller passes its
/// own original values, so the requests this issues are identical to the pre-refactor ones — except that
/// Anthropic with thinking now raises `max_tokens` by the budget (W12.dedup-fu1; see `AnthropicTextRequest`).
enum LLMTextClient {
    static func complete(
        prompt: String,
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        gatewayConfig: GatewayConfig?,
        localAgent: LocalAgentConfig? = nil,
        maxTokens: Int,
        timeout: TimeInterval
    ) async throws -> String {
        // Backend precedence (mirrors the OCR seam + classifyViaLLM): the Local Agent CLI wins, then the
        // gateway, then the direct provider path. Settings makes useLocalAgent/useGateway mutually
        // exclusive, so at most one is non-nil; the explicit order is defensive.
        if let localAgent {
            return try await LocalAgentClient(config: localAgent).textCompletion(prompt: prompt, maxTokens: maxTokens)
        }
        if let gateway = gatewayConfig {
            let client = OpenAICompatibleClient.gateway(gateway)
            return try await client.textCompletion(prompt: prompt, maxTokens: maxTokens)
        }
        switch provider {
        case .anthropic:
            return try await callAnthropic(prompt: prompt, model: model, thinkingLevel: thinkingLevel, apiKey: apiKey, maxTokens: maxTokens, timeout: timeout)
        case .gemini:
            return try await callGemini(prompt: prompt, model: model, thinkingLevel: thinkingLevel,
                                        apiKey: apiKey, maxTokens: maxTokens, timeout: timeout)
        case .mistral:
            return try await callMistralChat(prompt: prompt, apiKey: apiKey, maxTokens: maxTokens, timeout: timeout)
        case .openai:
            let client = OpenAICompatibleClient.openAI(model: model, apiKey: apiKey, thinkingLevel: thinkingLevel)
            return try await client.textCompletion(prompt: prompt, maxTokens: maxTokens)
        case .openrouter:
            return try await OpenAICompatibleClient.pinnedOpenRouter(model: model, apiKey: apiKey)
                .textCompletion(prompt: prompt, maxTokens: maxTokens)
        case .appleVision:
            throw OCRError.networkError("Apple Vision is transcription-only. Choose an LLM backend for text completion.")
        }
    }

    private static func callAnthropic(prompt: String, model: LLMModel, thinkingLevel: ThinkingLevel?, apiKey: String, maxTokens: Int, timeout: TimeInterval) async throws -> String {
        let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
        let body = AnthropicTextRequest.body(prompt: prompt, modelID: model.id, thinkingLevel: thinkingLevel, maxTokens: maxTokens)
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await NetworkSession.data(for: request, policy: .nonIdempotent)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = json["content"] as? [[String: Any]] else { throw OCRError.networkError("bad response") }
        return content.filter { ($0["type"] as? String) == "text" }.compactMap { $0["text"] as? String }.joined()
    }

    private static func callGemini(prompt: String, model: LLMModel, thinkingLevel: ThinkingLevel?, apiKey: String,
                                   maxTokens: Int, timeout: TimeInterval) async throws -> String {
        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(model.id):generateContent?key=\(apiKey)"
        guard let url = URL(string: urlString) else { throw OCRError.networkError("Bad URL") }
        var body: [String: Any] = ["contents": [["parts": [["text": prompt]]]]]
        if let config = GeminiClient.thinkingConfig(model: model, level: thinkingLevel, purpose: .textCompletion) {
            var generation: [String: Any] = ["thinkingConfig": config]
            // Leave room for thinking even on callers that expect a short visible reply.
            if model.isHydrogen { generation["maxOutputTokens"] = max(maxTokens, 2048) }
            body["generationConfig"] = generation
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await NetworkSession.data(for: request, policy: .nonIdempotent)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let candidate = candidates.first,
              let content = candidate["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else { throw OCRError.networkError("bad response") }
        if model.isHydrogen, candidate["finishReason"] as? String == "MAX_TOKENS" {
            throw OCRError.networkError("Gemini reached its output limit.")
        }
        return parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
    }

    // Text completion uses Mistral Small 4 (mistral-small-latest), including for a run read by Mistral OCR.
    // Standard prices per million tokens, checked 2026-11-21 at https://docs.mistral.ai/inference/pricing.
    static let mistralTextRates = (input: 0.15, output: 0.60)

    // The model is fixed to mistral-small-latest, so there is no model parameter.
    private static func callMistralChat(prompt: String, apiKey: String, maxTokens: Int, timeout: TimeInterval) async throws -> String {
        let endpoint = URL(string: "https://api.mistral.ai/v1/chat/completions")!
        let body: [String: Any] = [
            "model": "mistral-small-latest",  // Use cheaper model for tagging
            "messages": [["role": "user", "content": prompt]],
            "max_tokens": maxTokens
        ]
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await NetworkSession.data(for: request, policy: .nonIdempotent)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else { throw OCRError.networkError("bad response") }
        return content
    }
}
