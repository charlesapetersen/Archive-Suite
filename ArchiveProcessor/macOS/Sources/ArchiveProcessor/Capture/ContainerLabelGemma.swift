import Foundation
import ArchiveCore
import OSLog

/// W47.ct-capture-gemma — Gemma 3 12B on a server on this Mac, for a label's repository, collection title, collection
/// number and date where the gateway is off or is itself a local model (owner, 2026-11-13: "GPT 5.6 Luna on the
/// gateway, else Gemma 3 12B"; `SPEC/containers.md` §A value and its source). Read as `ct_read.py` ran it: the same
/// prompt (`ContainerLabelReader.localModelPrompt`), the upright photo, temperature 0, a 640-token cap.
///
/// Measured there (`segbench-results/ct-read.md`, 4-bit MLX on the 18 GB M3 Pro): a median 14.93 s a label photo,
/// 8.04 GB at its peak. See `segbench-results/ct-gemma-route-fields.md` for paired accuracy by field through
/// mlx-vlm's server using the app's JPEG encoder. The external route needs a server on this Mac that lists Gemma
/// (`find`): the gateway's own address when it
/// is a local model, else the three presets' (`LocalModelRoute.Server`): only addresses on this Mac, though a server
/// there that forwards to the cloud (a proxy) cannot be told apart. If no external server answers, the app can
/// use the reader downloaded with the operator's consent.
enum ContainerLabelGemma {
    /// The name each server lists it under: the measured MLX build, and the other servers' usual names for the same model.
    static let ids: [LocalModelRoute.Server: String] = [
        .mlxVLM: "mlx-community/gemma-3-12b-it-4bit", .ollama: "gemma3:12b", .lmStudio: "google/gemma-3-12b",
    ]
    /// `ct_read.py` `MAX_TOKENS`: its replies are one short JSON object.
    static let maxTokens = 640
    /// Twice the slowest of its 192 photos there would be about 40 s; a first call also loads the model (about 8 GB).
    static let timeout: TimeInterval = 180
    /// For Process Files' status line: the median a label through mlx-vlm's server with this request (`segbench-results/ct-gemma-route.md`, 60 photos).
    static let secondsPerLabel = 13.04
    static let imageLongSide = 1600
    /// How long a found (or missing) server is remembered, so a run of labels asks the servers once.
    static let rememberFor: TimeInterval = 120

    /// The server's model list (`GET /models`). A seam for the headless contract, which answers it without a server.
    /// `LocalModelRoute.listModels` does not go through `NetworkSession`, so while a headless driver's no-wire seam is
    /// active it lists nothing rather than reach a real server on this Mac.
    nonisolated(unsafe) static var listModels: @Sendable (String) async throws -> [String] = {
        NetworkSession.testTransportIsActive ? [] : try await LocalModelRoute.listModels(baseURL: $0)
    }

    struct Server: Equatable, Sendable {
        let baseURL: String
        let modelID: String
    }

    /// The addresses to ask, in order: the gateway's when it is a local model on this Mac, then the presets'.
    static func candidates(gateway: GatewayConfig?) -> [String] {
        var out: [String] = []
        if let gateway, gateway.isLocalModel, LocalModelRoute.isLoopback(gateway.baseURL) {
            out.append(GatewayConfig.normalizedBaseURL(gateway.baseURL))
        }
        for server in LocalModelRoute.Server.allCases where !out.contains(server.baseURL) { out.append(server.baseURL) }
        return out
    }

    /// The model ID to ask for among those a server lists: the measured build first, then any other server's name for
    /// it, then a listed name that is plainly Gemma 3 12B instruction-tuned (an Ollama tag such as `gemma3:12b-it-qat`,
    /// or mlx-vlm's snapshot path for a cached build with no `main` ref). Never a cloud tag (Ollama lists its
    /// `…-cloud` models beside the local ones, and those calls leave the Mac) or a base `-pt` model. nil if none.
    static func pick(from listed: [String]) -> String? {
        let known = ([.mlxVLM, .ollama, .lmStudio] as [LocalModelRoute.Server]).compactMap { ids[$0] }
        if let id = known.first(where: listed.contains) { return id }
        return listed.first { id in
            let s = id.lowercased()
            guard s.contains("gemma-3-12b") || s.contains("gemma3:12b") else { return false }
            return !s.contains("cloud") && !s.contains("-pt")
        }
    }

    private actor Memory {
        var found: (key: [String], server: Server?, at: Date)?
        func get(_ key: [String], now: Date) -> Server?? {
            guard let found, found.key == key, now.timeIntervalSince(found.at) < rememberFor else { return nil }
            return .some(found.server)
        }
        func set(_ key: [String], _ server: Server?, now: Date) { found = (key, server, now) }
        func clear() { found = nil }
        /// A call to the found server failed: treat it as no server for the rest of the window.
        func failed(_ key: [String], now: Date) { if found?.key == key, found?.server != nil { found = (key, nil, now) } }
    }
    private static let memory = Memory()

    /// The first server on this Mac that lists Gemma 3 12B, or nil. Remembered for `rememberFor`.
    static func find(gateway: GatewayConfig?) async -> Server? {
        let key = candidates(gateway: gateway)
        if let known = await memory.get(key, now: Date()) { return known }
        var found: Server?
        for baseURL in key {
            guard let listed = try? await listModels(baseURL), let id = pick(from: listed) else { continue }
            found = Server(baseURL: baseURL, modelID: id)
            break
        }
        await memory.set(key, found, now: Date())
        return found
    }

    /// Forgets the server found, for the contract's cases.
    static func forget() async { await memory.clear() }

    /// W49.proc-gemma-request-verify — the external request. `current` sends the photo re-encoded and before the
    /// prompt. `revised` sends the prompt first and the photo file itself when it needs no turn or scaling, else the
    /// same re-encoding (`segbench-results/ct-gemma-request-verify.md`). W49.proc-gemma-request-adopt (owner,
    /// 2026-11-24): `revised` is the default for mlx-vlm's server only, the one it was measured on; Ollama, LM Studio
    /// and any other address keep `current` until tested there. A defaults key (`-containerLabelGemmaRequest
    /// revised|current` at launch) sets one style for every server, for testing.
    enum RequestStyle: String, Sendable { case current, revised }
    /// For the verification driver, which compares both in one process.
    nonisolated(unsafe) static var styleOverride: RequestStyle?
    /// The override, else the defaults key; nil means each server's default.
    static var configuredStyle: RequestStyle? {
        styleOverride ?? UserDefaults.standard.string(forKey: DefaultsKeys.containerLabelGemmaRequest)
            .flatMap(RequestStyle.init(rawValue:))
    }
    /// `revised` at mlx-vlm's preset address, `current` elsewhere.
    static func defaultStyle(for server: Server) -> RequestStyle {
        GatewayConfig.normalizedBaseURL(server.baseURL) == LocalModelRoute.Server.mlxVLM.baseURL ? .revised : .current
    }
    static func style(for server: Server) -> RequestStyle { configuredStyle ?? defaultStyle(for: server) }

    /// The upright photo the external request carries.
    static func image(photo: URL, rotation: Int, style: RequestStyle) -> Data? {
        if style == .revised,
           let source = ImageEncoding.sourceJPEGIfUpright(url: photo, rotationDegrees: rotation, longEdge: imageLongSide) {
            return source
        }
        return ImageEncoding.uprightJPEG(url: photo, rotationDegrees: rotation, longEdge: imageLongSide)
    }

    /// The chat request for one upright label photo.
    static func request(jpeg: Data, server: Server, style: RequestStyle = .current) -> URLRequest? {
        let image: [String: Any] = ["type": "image_url",
                                    "image_url": ["url": "data:image/jpeg;base64," + jpeg.base64EncodedString()]]
        let text: [String: Any] = ["type": "text", "text": ContainerLabelReader.localModelPrompt]
        var body: [String: Any] = [
            "model": server.modelID, "temperature": 0, "max_tokens": maxTokens, "stream": false,
            "messages": [["role": "user", "content": style == .revised ? [text, image] : [image, text]]],
        ]
        LocalModelRoute.applyReasoningOff(&body)
        guard let url = URL(string: "\(server.baseURL)/chat/completions"),
              let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(LocalModelRoute.placeholderKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = data
        return request
    }

    struct Detection: Codable, Sendable {
        let classification: DocumentClassification?
        let rotation: Int
        let fields: [ContainerField: String]
        // Process Files keeps the parser’s Vision input alongside the model’s response.
        var visionText: String? = nil
        var confidence: BoxFolderReviewConfidence? = nil
    }

    /// The existing label prompt already reports the photographed item's kind alongside its fields.
    @MainActor
    static func detect(photo: URL, rotation: Int, gateway: GatewayConfig, server: Server?) async -> Detection? {
        let style = server.map(style(for:)) ?? .current
        guard let jpeg = image(photo: photo, rotation: rotation, style: style), !Task.isCancelled else { return nil }
        let answer: String?
        if let server {
            StageMetrics.current?.call("Gemma 3 12B")
            answer = try? await readExternal(jpeg: jpeg, server: server, gateway: gateway, style: style)
        } else {
            answer = await ManagedGemma.shared.read(jpeg: jpeg)
        }
        guard let reply = answer,
              let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let kind = object["kind"] as? String else { return nil }
        let classification: DocumentClassification?
        switch kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "box label": classification = .boxLabel
        case "folder label": classification = .folderLabel
        case "document page", "divider or other": classification = nil
        default: return nil
        }
        return Detection(classification: classification, rotation: rotation,
                         fields: classification == nil ? [:] : ContainerLabelReader.localModelFields(fromReply: reply))
    }

    static func read(photo: URL, rotation: Int, gateway: GatewayConfig?) async -> [ContainerField: String]? {
        guard let answer = await readReply(photo: photo, rotation: rotation, gateway: gateway) else { return nil }
        let fields = ContainerLabelReader.localModelFields(fromReply: answer)
        return fields.isEmpty ? nil : fields
    }

    /// A failed external request suppresses that address for the rest of the lookup window.
    /// The app-managed reader keeps the re-encoded photo under either style.
    private static func readReply(photo: URL, rotation: Int, gateway: GatewayConfig?) async -> String? {
        let server = await find(gateway: gateway)
        let style = server.map(style(for:)) ?? .current
        let source = style == .revised
            ? ImageEncoding.sourceJPEGIfUpright(url: photo, rotationDegrees: rotation, longEdge: imageLongSide) : nil
        var encoded = source == nil
            ? ImageEncoding.uprightJPEG(url: photo, rotationDegrees: rotation, longEdge: imageLongSide) : nil
        guard let sent = source ?? encoded else { return nil }
        if let server {
            do {
                if let answer = try await readExternal(jpeg: sent, server: server, gateway: gateway, style: style) {
                    if !ContainerLabelReader.localModelFields(fromReply: answer).isEmpty {
                        return answer
                    }
                }
            } catch is CancellationError {
                return nil
            } catch {
                ProcessorLog.localModels.warning("Gemma label reading: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        } else {
            await ManagedGemma.shared.offerIfNeeded()
        }
        if encoded == nil {
            encoded = ImageEncoding.uprightJPEG(url: photo, rotationDegrees: rotation, longEdge: imageLongSide)
        }
        guard !Task.isCancelled, let encoded else { return nil }
        return await ManagedGemma.shared.read(jpeg: encoded)
    }

    private static func readExternal(jpeg: Data, server: Server, gateway: GatewayConfig?,
                                     style: RequestStyle) async throws -> String? {
        guard let request = request(jpeg: jpeg, server: server, style: style) else { return nil }
        let reply = try await LocalModelSupervisor.serving.withExternalServerTurn(named: server.modelID) {
            try? await NetworkSession.data(for: request, policy: .nonIdempotent, maxRetries: 0)
        }
        guard let (data, response) = reply, (response as? HTTPURLResponse)?.statusCode == 200 else {
            if !Task.isCancelled { await memory.failed(candidates(gateway: gateway), now: Date()) }
            return nil
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choice = (json["choices"] as? [[String: Any]])?.first else { return nil }
        return LocalModelRoute.textAnswer((choice["message"] as? [String: Any])?["content"] as? String,
                                          finish: choice["finish_reason"] as? String)
    }
}
