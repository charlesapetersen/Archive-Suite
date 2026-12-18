import Foundation
import ArchiveCore
import VisionOCRKit
import ProcessorCore

extension ItemFieldExtractor {
    static let gatewayModel = DateRoute.gatewayModel
    /// The bench's cap: Gemini 3.7 Flash spends reasoning tokens before the reply.
    static let maxTokens = 8192
    static let timeout: TimeInterval = 180
    static let macImageModel = LocalModelRoute.qwen3VL8B4.modelID(for: .mlxVLM)
    static let macTextModel = "lmstudio-community/Qwen3.5-4B-MLX-4bit"
    static let macRoute = FieldStatusPolicy.macItemFieldsRoute
    static let macCost = "Item fields on this Mac: 8B images ~15.5 s/document, 9.0 GB peak; 4B text ~5.0 s/document, 4.8 GB peak"
    static let macSetup = "Reads page images with Qwen3-VL 8B and text with Qwen3.5 4B (both 4-bit), downloaded in "
        + "Settings › Models or served by mlx-vlm on this Mac (port 8080)."
    static let macTimingNote = "Times are for model inference. Vision reading and model loading add time."
    static let macImageLongSide = 1280
    static let macMaxTokens = 1024
    private static let macLimiter = RequestLimiter(limit: 1)

    // MARK: The call

    /// What one document needs for the call, gathered on the main actor.
    struct Input: Sendable {
        /// Every page's text, in order.
        let texts: [String]
        /// Every page's source image and the run's rotation correction, in order.
        let pages: [(url: URL, rotation: Int)]
    }

    static func extract(_ input: Input, via route: ItemFieldPolicy.Route) async -> ItemFieldResult? {
        switch route {
        case .gateway(let gateway):
            return await extract(input, gateway: gateway, route: "Gateway · " + gatewayModel)
        case .mac:
            return await extractOnMac(input)
        }
    }

    /// Each local call uses the same Vision read, independently of the run's OCR backend.
    private static func extractOnMac(_ input: Input) async -> ItemFieldResult? {
        guard !input.pages.isEmpty else { return nil }
        do {
            try await macLimiter.acquire()
        } catch { return nil }
        let first = await readImageFields(input)
        let result = if let first { await readTextFields(first) } else { Optional<ItemFieldResult>.none }
        await macLimiter.release()
        return result
    }

    /// The only evidence held between passes is capped text and a parsed reply. The
    /// image bytes, prompt and request die before the next document is decoded.
    private struct ImageFields: Sendable {
        let marked: String
        let image: Reading?
        let imageError: String?
    }

    /// Use the same request limits, evidence and field ownership as an individual
    /// extraction. Keep document indices even when either half fails.
    @MainActor
    static func macBatch(_ inputs: [(Int, Input)], shouldContinue: () -> Bool = { true },
                         completed: (Int, ItemFieldResult?) async -> Void) async {
        guard !inputs.isEmpty, shouldContinue() else { return }
        do { try await macLimiter.acquire() } catch { return }
        let supervisor = LocalModelSupervisor.serving
        var first: [(Int, ImageFields)] = []
        await supervisor.withInstalledStage(ManagedOCRModel.qwen3VL8B.model) {
            for (index, input) in inputs {
                guard !Task.isCancelled, shouldContinue() else { break }
                let fields = await readImageFields(input)
                guard !Task.isCancelled, shouldContinue() else { break }
                if let fields {
                    first.append((index, fields))
                } else {
                    await completed(index, nil)
                }
            }
        }
        if !first.isEmpty, shouldContinue() {
            await supervisor.withInstalledStage(LocalModelSupervisor.qwen35_4b) {
                for (index, fields) in first {
                    guard !Task.isCancelled, shouldContinue() else { break }
                    let answer = await readTextFields(fields)
                    guard !Task.isCancelled, shouldContinue() else { break }
                    await completed(index, answer)
                }
            }
        }
        await macLimiter.release()
    }

    private static func readImageFields(_ input: Input) async -> ImageFields? {
        guard !input.pages.isEmpty else { return nil }
        let pages = capped(Array(input.pages.enumerated()), head: macHeadPages)
        var textPages: [(Int, String)] = []
        var images: [Data] = []
        for (index, page) in pages {
            guard !Task.isCancelled else { return nil }
            let reader = PageReaders.visionReader(rotationDegrees: page.rotation)
            let vision = try? await reader.read(PageReaderInput(imageURL: page.url))
            textPages.append((index, vision?.text ?? ""))
            if let jpeg = ImageEncoding.uprightJPEG(url: page.url, rotationDegrees: page.rotation,
                                                    longEdge: macImageLongSide) {
                images.append(jpeg)
            }
        }
        let marked = markedText(textPages, count: input.pages.count)
        var image: Reading?
        var imageError: String?
        if images.count == pages.count, !Task.isCancelled {
            (image, imageError) = await macReply(model: macImageModel, prompt: macPrompt(marked: marked, images: true), images: images)
        }
        guard !Task.isCancelled else { return nil }
        return ImageFields(marked: marked, image: image, imageError: imageError)
    }

    private static func readTextFields(_ first: ImageFields) async -> ItemFieldResult? {
        guard !Task.isCancelled else { return nil }
        let (text, textError) = await macReply(model: macTextModel, prompt: macPrompt(marked: first.marked, images: false), images: [])
        guard !Task.isCancelled else { return nil }
        if first.image == nil, text == nil {
            let reasons = [first.imageError, textError].compactMap { $0 }.reduce(into: [String]()) { out, item in
                if !out.contains(item) { out.append(item) }
            }
            return ItemFieldResult(route: macRoute, outcome: .failed(reasons.isEmpty ? "the call failed" : reasons.joined(separator: "; ")))
        }
        return ItemFieldResult(route: macRoute, outcome: .mac(image: first.image, text: text))
    }

    private static func macReply(model: String, prompt: String, images: [Data]) async -> (Reading?, String?) {
        // Fixed loopback destination, no redirects or credentials from the run's backend.
        guard let url = URL(string: LocalModelRoute.Server.mlxVLM.baseURL + "/chat/completions") else {
            return (nil, "invalid local server URL")
        }
        let content: Any = images.isEmpty ? prompt : imageContent(images, prompt: prompt)
        var body: [String: Any] = [
            "model": model, "temperature": 0, "max_tokens": macMaxTokens,
            "messages": [["role": "user", "content": content]],
        ]
        LocalModelRoute.applyReasoningOff(&body)
        var request = URLRequest(url: url, timeoutInterval: LocalModelRoute.requestTimeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + LocalModelRoute.placeholderKey, forHTTPHeaderField: "Authorization")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard request.httpBody != nil else { return (nil, "could not encode request") }
        // Both halves go to the app's own models when installed (W49.proc-managed-mac-image-calls /
        // W49.proc-managed-item-fields-text), else fall back to mlx-vlm on 127.0.0.1:8080.
        let send: () async throws -> (Data, URLResponse) = model == macImageModel
            ? { try await ManagedOCRModel.sendImageCall(request) }
            : { try await ManagedOCRModel.sendItemFieldTextCall(request) }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await send()
        } catch {
            ProcessorLog.localModels.error("Item-field call (\(model, privacy: .public)) failed: \(error.localizedDescription, privacy: .public)")
            return (nil, error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            ProcessorLog.localModels.error("Item-field call (\(model, privacy: .public)) returned HTTP \(status)")
            return (nil, "HTTP \(status)")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choice = (json["choices"] as? [[String: Any]])?.first,
              let message = choice["message"] as? [String: Any],
              let finish = choice["finish_reason"] as? String, finish == "stop",
              let answer = LocalModelRoute.textAnswer(message["content"] as? String, finish: finish),
              !LocalModelRoute.isRepetitionLoop(answer),
              let parsed = parse(answer) else {
            return (nil, "the reply could not be read")
        }
        return (parsed, nil)
    }

    private static func imageContent(_ jpegs: [Data], prompt: String) -> [[String: Any]] {
        var content: [[String: Any]] = jpegs.map {
            ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + $0.base64EncodedString()]]
        }
        content.append(["type": "text", "text": prompt])
        return content
    }

    /// One document through the measured route. A failed call or an unparsable reply gives a `.failed` result: there
    /// is no other route to fall back to.
    static func extract(_ input: Input, gateway: GatewayConfig, route: String) async -> ItemFieldResult {
        let jpegs = capped(input.pages).compactMap {
            ImageEncoding.uprightJPEG(url: $0.url, rotationDegrees: $0.rotation, longEdge: imageLongSide)
        }
        guard !jpegs.isEmpty else { return ItemFieldResult(route: route, outcome: .failed("no page image")) }
        let content = imageContent(jpegs, prompt: prompt(texts: input.texts))
        guard let raw = await DateRoute.gatewayChat(content: content, gateway: gateway, model: gatewayModel,
                                                    maxTokens: maxTokens, timeout: timeout) else {
            return ItemFieldResult(route: route, outcome: .failed("the call failed"))
        }
        guard let reading = parse(raw) else {
            return ItemFieldResult(route: route, outcome: .failed("the reply was not a JSON object"))
        }
        return ItemFieldResult(route: route, outcome: .read(reading))
    }
}

extension ItemFieldPolicy {
    enum Route: Sendable {
        case gateway(GatewayConfig)
        case mac

        var isMac: Bool {
            if case .mac = self { return true }
            return false
        }
    }

    /// The managed image call keeps its existing gateway precedence and sidecar requirement.
    static func route(gateway: GatewayConfig?, localAgent: LocalAgentConfig?, readsCatalogueFacts: Bool,
                      macEnabled: Bool) -> Route? {
        guard readsCatalogueFacts else { return nil }
        if localAgent == nil, let gateway, !gateway.isLocalModel { return .gateway(gateway) }
        if macEnabled, localAgent != nil || gateway?.isLocalModel == true { return .mac }
        return nil
    }
}
