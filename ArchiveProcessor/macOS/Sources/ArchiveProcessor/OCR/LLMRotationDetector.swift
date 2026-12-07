import Foundation
import ImageIO
import CoreGraphics

/// Detects the clockwise rotation needed to make a scanned image upright by asking a vision
/// LLM to *compare* the four candidate rotations and pick the upright one. Empirically far
/// more accurate than local Vision on documents (comparison plays to the model's strengths;
/// absolute-orientation judgment does not). Optionally votes across several label orderings.
///
/// Returns a correction in {0, 90, 180, 270}, or `nil` if the call fails / provider is
/// unsupported (the caller then falls back to local Vision).
enum LLMRotationDetector {

    // A direct Gemini, Claude or OpenAI key asks the run's own OCR model (owner, 2026-11-24,
    // W49.proc-pipeline-prune-ok 6): the separate, never-measured direct-key list (gemini-2.5-flash-lite,
    // gpt-5.4-mini, claude-sonnet-4-6) is retired with W46.rotation-direct-keys.
    /// The model a remote gateway is asked for rotation, whatever its OCR model: the one W46.rotation-routes
    /// measured (Gemini 3.7 Flash through the Stanford gateway, temperature 0, minimal reasoning), so a gateway
    /// run's rotation is the measured route (W46.rotation-default, P9-3). A gateway without it answers an error,
    /// and the page falls back as on any failed call.
    static let gatewayModel = "gemini-3.7-flash"
    /// OpenRouter's ID for the same model and its standard USD rates per million tokens.
    /// https://openrouter.ai/google/gemini-3.7-flash
    private static let openRouterModel = "google/\(gatewayModel)"
    private static let openRouterMaxPrice = ["prompt": 0.75, "completion": 3.75]
    /// Long edge of the downscaled candidate images (orientation is obvious at low res).
    private static let candidatePixels = 800

    private static let prompt = """
    You are shown the SAME scanned document in four different rotations, labeled A, B, C, D. \
    Exactly one of them is correctly upright: text horizontal, reading left-to-right, not upside \
    down or sideways. Reply with EXACTLY one letter — A, B, C, or D — for the upright one. Nothing else.
    """

    /// Fixed orderings mapping label positions [A,B,C,D] → candidate correction values.
    private static let allOrderings: [[Int]] = [
        [0, 90, 180, 270],
        [90, 270, 0, 180],
        [180, 0, 270, 90]
    ]

    /// Whether an LLM rotation mode has a comparative call on this backend. A local gateway, Local Agent,
    /// Apple Vision and Mistral use the fallback in `OCRProcessor.detectRotation`.
    static func hasRoute(provider: LLMProvider, usesGateway: Bool, usesLocalAgent: Bool,
                         gatewayIsLocal: Bool = false) -> Bool {
        if hasMeasuredRoute(provider: provider, usesGateway: usesGateway, usesLocalAgent: usesLocalAgent,
                            gatewayIsLocal: gatewayIsLocal) { return true }
        return !usesLocalAgent && !usesGateway && [.gemini, .anthropic, .openai].contains(provider)
    }

    /// The agreement rule can ask the model W46.rotation-routes measured on the gateway.
    /// OpenRouter uses that same model. The other direct keys ask the run's own OCR model, which is not measured.
    static func hasMeasuredRoute(provider: LLMProvider, usesGateway: Bool, usesLocalAgent: Bool,
                                 gatewayIsLocal: Bool) -> Bool {
        guard !usesLocalAgent else { return false }
        return usesGateway ? !gatewayIsLocal : provider == .openrouter
    }

    /// Whether the agreement rule's disagreement call is made: the measured route, or a direct key's own OCR model.
    static func agreementEscalates(provider: LLMProvider, usesGateway: Bool, usesLocalAgent: Bool,
                                   gatewayIsLocal: Bool, ocrModel: LLMModel?) -> Bool {
        if hasMeasuredRoute(provider: provider, usesGateway: usesGateway, usesLocalAgent: usesLocalAgent,
                            gatewayIsLocal: gatewayIsLocal) { return true }
        return hasRoute(provider: provider, usesGateway: usesGateway, usesLocalAgent: usesLocalAgent,
                        gatewayIsLocal: gatewayIsLocal) && ocrModel?.provider == provider
    }

    /// Whether a run in `mode` sends rotation calls to the gateway's model, as `OCRProcessor.detectRotation` decides:
    /// what the cost and time estimates price (W46.rotation-default).
    static func callsGateway(mode: RotationMode, gateway: GatewayConfig?, usesLocalAgent: Bool) -> Bool {
        mode != .off && mode != .localVision && !usesLocalAgent && gateway?.isLocalModel == false
    }

    static func detectCorrection(
        imageURL: URL,
        provider: LLMProvider,
        apiKey: String,
        orderings: Int,
        gatewayConfig: GatewayConfig?,
        ocrModel: LLMModel? = nil
    ) async -> Int? {
        guard hasRoute(provider: provider, usesGateway: gatewayConfig != nil, usesLocalAgent: false,
                       gatewayIsLocal: gatewayConfig?.isLocalModel == true) else { return nil }
        // A direct key asks the run's OCR model, so without that model (or with another provider's) there is no call.
        if gatewayConfig == nil, provider != .openrouter, ocrModel?.provider != provider { return nil }

        guard let candidates = renderCandidates(imageURL: imageURL) else { return nil }

        let orderList = Array(allOrderings.prefix(max(1, orderings)))
        var votes: [Int] = []
        for order in orderList {
            if let correction = await ask(order: order, candidates: candidates, provider: provider, apiKey: apiKey,
                                          gateway: gatewayConfig, ocrModel: ocrModel) {
                votes.append(correction)
            }
        }
        return majority(of: votes)
    }

    /// The most-voted correction; a tie goes to the earliest vote (the first ordering that answered), so the
    /// pick never follows the Dictionary's per-launch hash seed (W46.rotation-majority-fix). `nil` for no votes.
    static func majority(of votes: [Int]) -> Int? {
        var best: (value: Int, count: Int)?
        for value in votes {
            let count = votes.lazy.filter { $0 == value }.count
            if best == nil || count > best!.count { best = (value, count) }
        }
        return best?.value
    }

    // MARK: - One comparative call

    private static func ask(order: [Int], candidates: [Int: String], provider: LLMProvider, apiKey: String,
                            gateway: GatewayConfig?, ocrModel: LLMModel?) async -> Int? {
        let labels = ["A", "B", "C", "D"]
        let images: [(label: String, base64: String)] = order.enumerated().compactMap { (i, corr) in
            guard let b64 = candidates[corr] else { return nil }
            return (labels[i], b64)
        }
        guard images.count == 4 else { return nil }

        let letter: String?
        if let gateway {
            letter = await askGateway(images: images, gateway: gateway)
        } else if provider == .openrouter {
            letter = await askOpenRouter(images: images, apiKey: apiKey)
        } else if let ocrModel, ocrModel.provider == provider {
            switch provider {
            case .gemini: letter = await askGemini(images: images, apiKey: apiKey, model: ocrModel)
            case .anthropic: letter = await askAnthropic(images: images, apiKey: apiKey, modelID: ocrModel.id)
            case .openai: letter = await askOpenAI(images: images, apiKey: apiKey, model: ocrModel)
            case .openrouter, .mistral, .appleVision: letter = nil
            }
        } else {
            letter = nil
        }
        guard let label = letter.flatMap(parseLabel), let idx = labels.firstIndex(of: label) else { return nil }
        return order[idx]
    }

    /// The reply's label when the reply IS one label (bold, quotes, a full stop and "Image" allowed), else nil: a
    /// reply that reasons first ("A close look shows D") must not be read as its first character. Every one of the
    /// 1,787 gateway replies W46.rotation-routes scored was a bare letter, so this reads them all the same.
    static func parseLabel(_ reply: String) -> String? {
        var t = reply.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "*_`'\".:()[] "))
        if t.hasPrefix("IMAGE ") { t = String(t.dropFirst(6)) }
        return ["A", "B", "C", "D"].contains(t) ? t : nil
    }

    /// Thinking tokens a direct key's thinking model may spend on one comparison: the classification budget at Low,
    /// what `GeminiClient` sends for a Low classification, and what the estimate allows for each such call.
    static let directThinkingTokens = ThinkingLevel.low.budgetTokens(for: .classification)
    /// An OpenAI reasoning model's completion ceiling for one comparison: room to think at low effort before its letter.
    /// OpenAI takes no thinking budget, so the estimate prices the whole ceiling.
    static let openAIReasoningCeiling = 2048
    /// The output ceiling for a Gemini model that thinks without a budget: thinking counts inside `maxOutputTokens`,
    /// so a call can never spend more, and the estimate prices the whole ceiling (W49.proc-rotation-thinking-price).
    static let geminiUnbudgetedCeiling = 2048

    /// Whether a direct Gemini key's model thinks though the catalog does not mark it as thinking: every Gemini 3 or
    /// later model thinks by default and takes a `thinkingLevel`, and Pro cannot turn it off (Google AI Studio
    /// docs, "Thinking", checked 2026-11-27: 3.1 Pro and 3 Pro default to high; 3 Flash Preview to high).
    static func geminiThinksUnbudgeted(_ model: LLMModel) -> Bool {
        guard model.provider == .gemini, !model.supportsThinking else { return false }
        let parts = model.id.split(separator: "-")
        guard parts.count >= 2, parts[0] == "gemini", let version = Double(parts[1]) else { return false }
        return version >= 3
    }

    /// The comparison's `generationConfig`. A thinking model is held to the Low classification budget, as the OCR
    /// client sends it. A Gemini 3 model marked not thinking gets the lowest level it accepts ("low" on Pro, which
    /// has no "minimal"; "minimal" on the rest) and the hard output ceiling, since a level bounds no token count.
    static func geminiGenerationConfig(for model: LLMModel) -> [String: Any] {
        var generation: [String: Any] = ["temperature": 0]
        if model.isHydrogen {
            generation["thinkingConfig"] = GeminiClient.thinkingConfig(model: model, level: .low, purpose: .classification)
            generation["maxOutputTokens"] = geminiUnbudgetedCeiling
        } else if model.supportsThinking {
            generation["thinkingConfig"] = ["thinkingBudget": directThinkingTokens]
        } else if geminiThinksUnbudgeted(model) {
            let level = model.id.split(separator: "-").contains("pro") ? "low" : "minimal"
            generation["thinkingConfig"] = ["thinkingLevel": level]
            generation["maxOutputTokens"] = geminiUnbudgetedCeiling
        }
        return generation
    }

    private static func askGemini(images: [(label: String, base64: String)], apiKey: String,
                                  model: LLMModel) async -> String? {
        var parts: [[String: Any]] = [["text": prompt]]
        for img in images {
            parts.append(["text": "\nImage \(img.label):"])
            parts.append(["inlineData": ["mimeType": "image/jpeg", "data": img.base64]])
        }
        let generation = geminiGenerationConfig(for: model)
        let body: [String: Any] = [
            "contents": [["parts": parts]],
            "generationConfig": generation
        ]
        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(model.id):generateContent?key=\(apiKey)"
        guard let url = URL(string: urlString),
              let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        guard let (respData, _) = try? await NetworkSession.data(
            for: request, policy: .nonIdempotent, maxRetries: 1),
              let json = try? JSONSerialization.jsonObject(with: respData) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else { return nil }
        return parts.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func askAnthropic(images: [(label: String, base64: String)], apiKey: String,
                                     modelID: String) async -> String? {
        var content: [[String: Any]] = [["type": "text", "text": prompt]]
        for img in images {
            content.append(["type": "text", "text": "\nImage \(img.label):"])
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": img.base64]])
        }
        let body: [String: Any] = [
            "model": modelID,
            "max_tokens": 8,
            "messages": [["role": "user", "content": content]]
        ]
        guard let url = URL(string: "https://api.anthropic.com/v1/messages"),
              let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = data
        guard let (respData, _) = try? await NetworkSession.data(
            for: request, policy: .nonIdempotent, maxRetries: 1),
              let json = try? JSONSerialization.jsonObject(with: respData) as? [String: Any],
              let contentArr = json["content"] as? [[String: Any]] else { return nil }
        return contentArr.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `gatewayModel` through the gateway's chat completions, the request W46.rotation-routes measured: temperature
    /// 0, minimal reasoning, 2,048 tokens (the model may think before its letter).
    private static func askGateway(images: [(label: String, base64: String)], gateway: GatewayConfig) async -> String? {
        let body: [String: Any] = [
            "model": gatewayModel,
            "temperature": 0,
            "reasoning_effort": "minimal",
            "max_tokens": 2048,
            "messages": [["role": "user", "content": chatContent(images)]]
        ]
        guard let url = URL(string: "\(GatewayConfig.normalizedBaseURL(gateway.baseURL))/chat/completions") else { return nil }
        let billing = await PaidRequests.gateway(gateway, modelID: gatewayModel,
                                                  fallback: CostEstimator.gemini37RotationCallCost)
        return await chatLetter(url: url, body: body, apiKey: gateway.apiKey, billing: billing)
    }

    private static func askOpenRouter(images: [(label: String, base64: String)], apiKey: String) async -> String? {
        guard !apiKey.isEmpty else { return nil }
        // As with unpinned OpenRouter OCR requests, exclude upstreams that collect data.
        let routing: [String: Any] = [
            "data_collection": "deny", "require_parameters": true, "max_price": openRouterMaxPrice
        ]
        let body: [String: Any] = [
            "model": openRouterModel,
            "temperature": 0,
            "reasoning": ["effort": "minimal", "exclude": true],
            "max_tokens": 2048,
            "provider": routing,
            "messages": [["role": "user", "content": chatContent(images)]]
        ]
        guard let url = URL(string: "\(OpenAICompatibleClient.openRouterBaseURL)/chat/completions") else { return nil }
        let billing = PaidRequests.Billing(provider: .openrouter, price: PaidRequests.fixedPrice(gatewayModel),
                                           fallback: CostEstimator.gemini37RotationCallCost)
        return await chatLetter(url: url, body: body, apiKey: apiKey, billing: billing)
    }

    /// The prompt and four labelled candidates as OpenAI-style content parts.
    private static func chatContent(_ images: [(label: String, base64: String)]) -> [[String: Any]] {
        var content: [[String: Any]] = [["type": "text", "text": prompt]]
        for img in images {
            content.append(["type": "text", "text": "\nImage \(img.label):"])
            content.append(["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(img.base64)"]])
        }
        return content
    }

    /// POST a chat-completions body and return the first choice's text; nil on any failure or a non-200.
    private static func chatLetter(url: URL, body: [String: Any], apiKey: String,
                                   billing: PaidRequests.Billing?) async -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = data
        guard let (respData, response) = try? await NetworkSession.data(
            for: request, policy: .nonIdempotent, maxRetries: 1, billing: billing),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: respData) as? [String: Any],
              json["error"] as? [String: Any] == nil,
              let choices = json["choices"] as? [[String: Any]], let choice = choices.first,
              choice["error"] as? [String: Any] == nil,
              !["error", "content_filter", "length"].contains(choice["finish_reason"] as? String ?? ""),
              let message = choice["message"] as? [String: Any],
              let text = message["content"] as? String else { return nil }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func askOpenAI(images: [(label: String, base64: String)], apiKey: String,
                                  model: LLMModel) async -> String? {
        var content: [[String: Any]] = [["type": "text", "text": prompt]]
        for img in images {
            content.append(["type": "text", "text": "\nImage \(img.label):"])
            content.append(["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(img.base64)"]])
        }
        // The run's OCR model, with the parameters its family takes (as `OpenAICompatibleClient.openAI`): a
        // reasoning model gets `max_completion_tokens` with room to think before its letter and low effort; any
        // other model an eight-token ceiling at temperature zero.
        var body: [String: Any] = ["model": model.id, "messages": [["role": "user", "content": content]]]
        if model.supportsThinking {
            body["max_completion_tokens"] = openAIReasoningCeiling
            body["reasoning_effort"] = ThinkingLevel.low.openAIReasoningEffort
        } else {
            body["max_tokens"] = 8
            body["temperature"] = 0
        }
        guard let url = URL(string: "\(OpenAICompatibleClient.openAIBaseURL)/chat/completions"),
              let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = data
        guard let (respData, _) = try? await NetworkSession.data(
            for: request, policy: .nonIdempotent, maxRetries: 1),
              let json = try? JSONSerialization.jsonObject(with: respData) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let text = message["content"] as? String else { return nil }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Candidate rendering

    /// Render the four rotations (0/90/180/270 clockwise) of the downscaled image as JPEG base64,
    /// keyed by their correction value. Rotation matches PDFGenerator's clockwise convention.
    private static func renderCandidates(imageURL: URL) -> [Int: String]? {
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: candidatePixels,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let base = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }

        var out: [Int: String] = [:]
        for degrees in [0, 90, 180, 270] {
            guard let rotated = ImageEncoding.rotate(base, byDegreesClockwise: degrees),
                  let jpeg = jpegBase64(rotated) else { return nil }
            out[degrees] = jpeg
        }
        return out
    }

    private static func jpegBase64(_ image: CGImage) -> String? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (data as Data).base64EncodedString()
    }
}
