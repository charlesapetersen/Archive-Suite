import Foundation
import ProcessorCore

// MARK: - The corpus-trained 2B on this Mac (W41.app-local-seg)

/// The `local` approach's model: Qwen3.5 2B fine-tuned on the owner's corpus (W41.seg-finetune), at 8 bits through
/// mlx-vlm on this Mac (W41.seg-mac-model, `segbench-results/seg-students.md` §On the Mac). No key and no money; it
/// runs where the local OCR route's models do (`LocalModelRoute`), on the same kind of server.
///
/// What the bench says, and so what the chooser says: on the development boxes the 8-bit build put 90.3% of pages in
/// the exact document unchecked (Gemini 3.8 Flash 90.7%), 18 s a seven-page window and a 4.4 GB peak on an 18 GB
/// M3 Pro; on the locked test boxes (8-bit, prompt c3) 82.8% against Gemini's 87.4% (Gemini 3.7's g2 answers; 3.8 on
/// g1 had 89.8%; common support, W46.seg-common-support). Its confidences make no useful flag, so alone the review
/// asks about most gaps; beside an online partner the user checks only where the two disagree
/// (`WindowCombineRule.disagreement`, W46.seg-review-rule). It was trained on one owner's archives, so on anyone else's
/// it is zero-shot.
enum LocalSegmenter {
    /// The server and model a run asks for its local boundary votes.
    struct Connection: Codable, Hashable, Sendable {
        let baseURL: String
        let modelID: String

        static func stored(_ defaults: UserDefaults = .standard) -> Self {
            Self(baseURL: LocalSegmenter.baseURL(defaults), modelID: LocalSegmenter.modelID(defaults))
        }
    }

    static let missingRunConnection = "This interrupted run did not record its local segmenter connection. "
        + "Check the remaining boundaries yourself or start a new run."

    /// The voter's model id in `WindowVoter.catalog` and options.json: the build, not where it is downloaded from.
    static let buildID = "seg-qwen3.5-2b-8bit"
    /// mlx-vlm's address, as the local OCR route's preset has it.
    static let defaultBaseURL = LocalModelRoute.Server.mlxVLM.baseURL
    /// The repository mlx-vlm downloads the build from on its first request (about 2.5 GB). The owner approved
    /// publishing the weights on 2026-10-17; until `W41.app-local-seg-publish` uploads it, a user points this at a
    /// local folder containing `archive-seg-manifest.json`.
    static let defaultModelID = "charlesapetersen/archive-suite-seg-qwen3.5-2b-8bit"
    /// W50.rc-local-seg-gate: flip to `true` once `W41.app-local-seg-publish` uploads `defaultModelID` to Hugging Face.
    /// Until then the repository returns HTTP 401, so fresh 1.0 installs cannot pick a guaranteed-to-fail download;
    /// users with a local model folder carrying `archive-seg-manifest.json` can still run their own weights.
    static let defaultWeightsPublished = false
    static let unpublishedDefaultMessage =
        "The default 2B segmentation weights (\(defaultModelID)) are not published on Hugging Face yet. "
        + "Choose Full manual or an online segmentation route, or point Settings › Advanced › Local segmenter server "
        + "at a local model folder containing \(manifestName)."

    /// The bench's token budget for a window (`method_local.MAX_TOKENS` 1,500, then twice that on its retry): the
    /// fine-tuned 2B wrote a mean of about 380 tokens a window on FarmShare. 3,000 holds the retry's budget at once.
    static let maxTokens = 3000
    /// A window took 18 s on the M3 Pro; ten minutes is room for a slow Mac, never a stopped server (below).
    static let timeout: TimeInterval = LocalModelRoute.requestTimeout
    /// The warm-up call loads the model before the first window, and on the first run mlx-vlm downloads it (about
    /// 2.5 GB) inside that call, sending nothing meanwhile: an hour is about 6 Mbit/s.
    static let warmUpTimeout: TimeInterval = 3600
    /// Windows that fail in a row before the run stops: the engine retries each window once, so this is two windows
    /// that failed twice. The run then says why instead of finishing with every gap flagged at confidence 0.
    static let maxFailuresInARow = 4

    /// The local route's own session. Not `NetworkSession.shared`: that one waits for connectivity, so a stopped or
    /// crashed server would hold each window to its timeout (and the engine's retry to another); here a refused
    /// connection fails at once and the run stops with how to start the server.
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.waitsForConnectivity = false
        c.timeoutIntervalForRequest = timeout
        c.timeoutIntervalForResource = warmUpTimeout
        return URLSession(configuration: c)
    }()

    static func baseURL(_ defaults: UserDefaults = .standard) -> String {
        let s = (defaults.string(forKey: DefaultsKeys.localSegmenterBaseURL) ?? "").trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? defaultBaseURL : s
    }

    static func modelID(_ defaults: UserDefaults = .standard) -> String {
        let s = (defaults.string(forKey: DefaultsKeys.localSegmenterModelID) ?? "").trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? defaultModelID : s
    }

    /// How to start the server, for the chooser and for a run that finds none.
    static var startHint: String {
        if ManagedGemma.supportedArchitecture {
            return "Start mlx-vlm on this Mac (pip install mlx-vlm, then mlx_vlm.server --port 8080); "
                + "it downloads the model, about 2.5 GB, on the first run."
        }
        return "The segmenter download requires Apple silicon. You can connect to an existing segmenter server."
    }

    /// The chooser's lines for this Mac: what was measured, whether its memory is enough, where the model learned, the
    /// manuscript warning and the review rule (note 07 §3, owner's calls 3 and 7 of 2026-11-06, W46.seg-review-rule).
    /// `partner` names the online model it is checked against; `onlineReachable` says one could be.
    static func notes(memoryGB: Double, mac: SegmentationOptions.Mac?, partner: String? = nil,
                      onlineReachable: Bool = false) -> [String] {
        var out: [String] = []
        if ManagedGemma.supportedArchitecture, let mac {
            out.append((partner == nil ? "On this Mac, no key and no cost." : "On this Mac, at no cost; its second model's is above.")
                       + " Measured on an \(mac.measuredOn): about "
                       + "\(SegmentationRow.twoSignificant(mac.secondsPerPage)) s a page, "
                       + "\(SegmentationRow.twoSignificant(mac.peakMemoryGB)) GB of memory at its peak, a "
                       + "\(SegmentationRow.twoSignificant(mac.downloadGB)) GB download.")
        }
        out.append(ManagedGemma.supportedArchitecture ? memoryNote(memoryGB: memoryGB) : startHint)
        out.append(zeroShotNote)
        out.append(manuscriptWarning)
        if let partner {
            out.append("Checked against \(partner): you check only the boundaries where the two disagree. On the boxes "
                       + "measured this did as well as the model's own doubts or better, and much better on some.")
        } else {
            out.append("On its own its doubts are no guide, so it asks you to check most boundaries."
                       + (onlineReachable ? " With your key, an online model does better; or keep this one and check it "
                          + "against that model, so you check only where the two disagree." : ""))
        }
        return out
    }

    /// Owner's call 7 (a): the card says the model reads the user's material zero-shot.
    static let zeroShotNote = "Zero-shot on your material: it was trained on one owner's archives and has never seen "
        + "yours, so the owner's figures are not a forecast for your collection."
    /// Note 07 §3 kind rule (c), seg-lincoln-cloud.md: the 2B on Lincoln's manuscripts against the cloud voters.
    static let manuscriptWarning = "On handwritten manuscripts (a published set of 19th-century letters) this model put "
        + "35.6% of pages in the right document, against 86 to 90% for the online models: for handwritten material, "
        + "use an online model where you can."

    // MARK: The model's manifest (W46.kit-gate)

    /// The file the training kit writes beside a model's weights (`train_seg.py check`, H §6.3): its prompt id, its
    /// scores on the user's held-out collections and on a locked public anchor box, and the gate's verdict.
    static let manifestName = "archive-seg-manifest.json"
    /// The kit's manifest format, and the prompt the kit trains and scores its models on (`train_seg.py`
    /// `PROMPT_ID`). The app sends this voter c3, c1 with the article-within-issue rule 10 (its `WindowVoter.catalog`
    /// entry; W47.wh-seg-magazine-c3-apply, owner's call 2026-12-01), so a model must be trained on c1, the prompt c3
    /// differs from only in that rule.
    static let kitVersion = "seg-kit-1"
    static let promptID = WindowPromptID.c1.rawValue

    struct Manifest: Decodable {
        struct Anchor: Decodable {
            let box: String
            let pagesExact: Double?
            enum CodingKeys: String, CodingKey { case box, pagesExact = "pages_exact" }
        }
        /// What the gate's held-out figure stands on (`train_seg.py gate_counts`).
        struct Heldout: Decodable {
            let gateDocuments: Int?
            let gateGaps: Int?
            enum CodingKeys: String, CodingKey { case gateDocuments = "gate_documents", gateGaps = "gate_gaps" }
        }
        /// The gate's verdict; `label` is `smallLabel` when the figure stands on fewer than the minimums (call 15).
        struct Gate: Decodable {
            let passed: Bool?
            let label: String?
        }
        let kitVersion: String?
        let promptID: String?
        let anchor: Anchor?
        let heldout: Heldout?
        let gate: Gate?
        enum CodingKeys: String, CodingKey {
            case kitVersion = "kit_version", promptID = "prompt_id", anchor, heldout, gate
        }
    }

    /// The kit's label for a gate that passed below its minimums (`train_seg.py` SMALL_LABEL, MIN_KNOWN_GAPS,
    /// MIN_DOCUMENTS; owner call 15, W47.wh-kit-minimums).
    static let smallLabel = "small held-out set"
    static let gateMinGaps = 267, gateMinDocuments = 10

    /// What the trained model's gate measured, as a clause after "a trained model" (W47.settings-trained-label): "small
    /// held-out set" only when the manifest's `gate.label` says so, with the rate the kit README gives for that many
    /// documents (W46.kit-gate-docs); otherwise the held-out figure the manifest states.
    static func gateClause(_ m: Manifest) -> String {
        let docs = m.heldout?.gateDocuments ?? 0, gaps = m.heldout?.gateGaps ?? 0
        let figure = "\(gaps) known held-out gap\(gaps == 1 ? "" : "s") in \(docs) document\(docs == 1 ? "" : "s")"
        if m.gate?.passed == false {
            return "that did not pass the training kit's gate (\(figure)); its manifest gives the reasons"
        }
        guard m.gate?.label == smallLabel else { return "checked by the training kit's gate on \(figure)" }
        let rate: String
        switch docs {
        case ...1: rate = "with one document the check has no interval, only the point figure"
        case 2: rate = "with two documents, a model 3.5 points worse than the shipped one passes about a quarter of the time"
        case 3..<gateMinDocuments:
            rate = "with \(docs) documents, a model 3.5 points worse than the shipped one passes about one time in ten"
        default:
            rate = "on fewer than \(gateMinGaps) known gaps the interval is wider than the gate's 3-point test assumes"
        }
        return "checked on a \(smallLabel) (\(figure)): \(rate)"
    }

    /// The manifest of the model the Model setting names when the app would run it (`refusal` is nil), or nil for the
    /// shipped build and a refused model. `read` is the file read, a seam.
    static func loadedManifest(modelID: String = modelID(),
                               read: (URL) -> Data? = { try? Data(contentsOf: $0) }) -> Manifest? {
        guard modelID != defaultModelID, refusal(modelID: modelID, read: read) == nil else { return nil }
        let url = URL(fileURLWithPath: (modelID as NSString).expandingTildeInPath).appendingPathComponent(manifestName)
        return read(url).flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) }
    }

    /// Why the app will not run the model the Model setting names, or nil. The shipped build is the app's own (its
    /// manifest is `segbench-results/seg-kit-manifest-shipped.json`). Any other model must be a folder on this Mac
    /// holding the kit's manifest, for a prompt the app sends and with an anchor score: as the app refuses a voter it
    /// does not know, it refuses a model nobody has scored on boxes it never saw. `read` is the file read, a seam.
    static func refusal(modelID: String, read: (URL) -> Data? = { try? Data(contentsOf: $0) },
                        published: Bool = defaultWeightsPublished) -> String? {
        if modelID == defaultModelID { return published ? nil : unpublishedDefaultMessage }
        let path = (modelID as NSString).expandingTildeInPath
        guard path.hasPrefix("/") else {
            return "The Model setting names \(modelID), which is not the shipped model. A model you trained must be "
                + "a folder on this Mac holding the training kit's \(manifestName)."
        }
        let url = URL(fileURLWithPath: path).appendingPathComponent(manifestName)
        guard let data = read(url) else {
            return "The model folder \(path) has no \(manifestName). The training kit writes it (train_seg.py check) "
                + "once the model is scored on a public box it never saw; copy it beside the weights."
        }
        guard let m = try? JSONDecoder().decode(Manifest.self, from: data) else {
            return "The model's \(manifestName) could not be read."
        }
        guard m.kitVersion == kitVersion else {
            return "The model's \(manifestName) is from another version of the training kit (\(m.kitVersion ?? "none"))."
        }
        guard m.promptID == promptID else {
            return "The model was trained and scored on prompt \(m.promptID ?? "none"), not the \(promptID) this app's "
                + "training kit uses."
        }
        guard let a = m.anchor, a.pagesExact != nil else {
            return "The model's \(manifestName) has no anchor score: it has not been scored on a public box it never "
                + "saw, so there is no telling how it does outside its own collections."
        }
        return nil
    }

    /// Recommended where it fits with room for the rest of the Mac. An 8 GB Mac beside a 4.4 GB peak is unmeasured.
    static func memoryNote(memoryGB: Double) -> String {
        let gb = Int(memoryGB)
        if memoryGB < 12 {
            return "This Mac has \(gb) GB of memory. The model needs about 4.4 GB at its peak; how it runs beside the "
                + "app on an 8 GB Mac has not been measured."
        }
        if memoryGB < 32 { return "This Mac has \(gb) GB of memory: recommended here when you have no API key." }
        return "This Mac has \(gb) GB of memory, ample for it."
    }
}

// MARK: - Transport

/// The `local` voter's route: the chat-completions API of a server on this Mac (mlx-vlm), sent as the bench's local
/// route sent it (`method_openrouter.py` `request_body` for a FarmShare key, which the model was trained on): the
/// images alone in page order, then the prompt; temperature 0; thinking off. No key: the bearer is the local route's
/// placeholder.
///
/// Before the first window it asks whether a server answers (`probe`, five seconds) and then loads the model with a
/// one-token call (`warmUp`, which also covers the first run's download), so a missing server or a model that cannot
/// load stops the run with a reason instead of failing every window. A server that stops mid-run fails at once (its
/// own session does not wait for connectivity) and stops the run too, as do `maxFailuresInARow` failures in a row.
struct LocalWindowTransport: WindowTransport {
    let baseURL: String
    let modelID: String
    var http: APIWindowTransport.HTTP = { try await LocalSegmenter.session.data(for: $0) }
    var probe: @Sendable (String) async throws -> [String] = { try await LocalModelRoute.listModels(baseURL: $0) }
    private let state = LocalRunState()

    func send(_ r: WindowRequest) async throws -> String {
        let (baseURL, modelID, http, probe) = (self.baseURL, self.modelID, self.http, self.probe)
        try await state.prepareOnce {
            do { _ = try await probe(baseURL) } catch let e as URLError where e.code == .cancelled {
                throw CancellationError()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw WindowTransportError.fatal("No server answers at \(baseURL). \(LocalSegmenter.startHint)")
            }
            try await Self.warmUp(baseURL: baseURL, modelID: modelID, http: http)
        }
        do {
            let text = try await answer(r, http: http)
            await state.succeeded()
            return text
        } catch WindowTransportError.failed(let message) {
            if await state.failed() >= LocalSegmenter.maxFailuresInARow {
                throw WindowTransportError.fatal("The model on this Mac failed \(LocalSegmenter.maxFailuresInARow) "
                    + "windows in a row; the last: \(message)")
            }
            throw WindowTransportError.failed(message)
        }
    }

    private func answer(_ r: WindowRequest, http: @escaping APIWindowTransport.HTTP) async throws -> String {
        let (data, response) = try await Self.call(try Self.request(r, baseURL: baseURL, modelID: modelID),
                                                   baseURL: baseURL, http: http)
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            throw WindowTransportError.failed("no HTTP response")
        }
        let text = try Self.replyText(data: data, status: status)
        // A reply that does not parse is the engine's failure too; counted here, a model that loads but never answers
        // in the format (the Model setting naming a base Qwen, say) stops the run instead of flagging every gap at 0.
        do { _ = try WindowAnswerParser.parse(text, pageNumbers: r.pageNumbers) } catch {
            throw WindowTransportError.failed("local: the reply did not parse (\(error))")
        }
        return text
    }

    /// Sends one request. A refused connection means the server is gone: the run stops. A timeout or a dropped
    /// connection is this window's failure (a slow window on a busy Mac is not a stopped server); if the server has
    /// gone, the retry is refused and stops the run then.
    static func call(_ request: URLRequest, baseURL: String, http: @escaping APIWindowTransport.HTTP) async throws
        -> (Data, URLResponse) {
        do {
            if NetworkSession.isLoopback(request.url) {
                return try await LocalModelSupervisor.serving.withExternalServerTurn(named: "2B segmenter") {
                    try await NetworkSession.withMLXChatSlot(request) { try await http(request) }
                }
            }
            return try await NetworkSession.withMLXChatSlot(request) { try await http(request) }
        } catch let e as LocalModelSupervisor.ExternalServerFailure {
            throw WindowTransportError.fatal(e.localizedDescription)
        } catch let e as URLError {
            switch e.code {
            case .timedOut: throw WindowTransportError.failed("the local model did not answer in time")
            case .cancelled: throw CancellationError()
            case .cannotConnectToHost, .cannotFindHost, .notConnectedToInternet, .badURL, .unsupportedURL:
                throw WindowTransportError.fatal("The server at \(baseURL) stopped answering (\(e.localizedDescription)). "
                    + LocalSegmenter.startHint)
            default: throw WindowTransportError.failed("local: \(e.localizedDescription)")
            }
        }
    }

    /// Loads the model with a one-token text call, downloading it first if the server has not yet. A failure stops the
    /// run with the server's reason: most often the repository is not published or the Model setting is wrong.
    static func warmUp(baseURL: String, modelID: String, http: @escaping APIWindowTransport.HTTP) async throws {
        let base = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard let url = URL(string: "\(base)/chat/completions") else {
            throw WindowTransportError.fatal("Invalid server address: \(baseURL)")
        }
        var body: [String: Any] = ["model": modelID, "max_tokens": 1, "temperature": 0,
                                   "messages": [["role": "user", "content": "Reply OK."]]]
        LocalModelRoute.applyReasoningOff(&body)
        var request = URLRequest(url: url, timeoutInterval: LocalSegmenter.warmUpTimeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(LocalModelRoute.placeholderKey)", forHTTPHeaderField: "Authorization")
        // As `NetworkSession` does: a fresh connection each time, never an idle one the server has already closed.
        request.setValue("close", forHTTPHeaderField: "Connection")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await call(request, baseURL: baseURL, http: http) } catch WindowTransportError.failed(let why) {
            throw WindowTransportError.fatal("The server did not load \(modelID): \(why).")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let message = (json?["error"] as? [String: Any])?["message"] as? String ?? json?["error"] as? String
                ?? json?["detail"] as? String ?? String(decoding: data.prefix(300), as: UTF8.self)
            throw WindowTransportError.fatal("The server could not load \(modelID) (\(status)): \(message). Check the "
                + "Model setting: a Hugging Face repository the server can download, or a folder on this Mac.")
        }
    }

    static func request(_ r: WindowRequest, baseURL: String, modelID: String) throws -> URLRequest {
        let base = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard let url = URL(string: "\(base)/chat/completions") else {
            throw WindowTransportError.fatal("Invalid server address: \(baseURL)")
        }
        var content: [[String: Any]] = r.images.map {
            ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\($0.base64EncodedString())"]]
        }
        content.append(["type": "text", "text": r.prompt])
        var body: [String: Any] = ["model": modelID, "max_tokens": LocalSegmenter.maxTokens, "temperature": 0,
                                   "messages": [["role": "user", "content": content]]]
        LocalModelRoute.applyReasoningOff(&body)
        var request = URLRequest(url: url, timeoutInterval: LocalSegmenter.timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(LocalModelRoute.placeholderKey)", forHTTPHeaderField: "Authorization")
        // As `NetworkSession` does: a fresh connection each time, never an idle one the server has already closed.
        request.setValue("close", forHTTPHeaderField: "Connection")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// The answer, or why there is none. A refusal (an unknown model, a bad request) fails every window alike; a
    /// reply cut at its budget, empty or all reasoning is this window's failure, retried once by the engine.
    static func replyText(data: Data, status: Int) throws -> String {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if status != 200 {
            let err = json?["error"]
            let message = (err as? [String: Any])?["message"] as? String ?? err as? String
                ?? (json?["detail"] as? String) ?? "HTTP \(status)"
            if [400, 401, 403, 404, 422].contains(status) {
                throw WindowTransportError.fatal("the local server refused the request (\(status)): \(message)")
            }
            throw WindowTransportError.failed("local \(status): \(message)")
        }
        guard let choice = (json?["choices"] as? [[String: Any]])?.first else {
            throw WindowTransportError.failed("local: malformed response")
        }
        let message = choice["message"] as? [String: Any]
        guard let answer = LocalModelRoute.textAnswer(message?["content"] as? String,
                                                      finish: choice["finish_reason"] as? String) else {
            throw WindowTransportError.failed("local: \(LocalModelRoute.noTextAnswer)")
        }
        return answer
    }
}

/// One run's state: the server check and warm-up, made once (later windows reuse its outcome, a failure included),
/// and the failures in a row.
private actor LocalRunState {
    private var prepared: Result<Void, Error>?
    private var failuresInARow = 0

    func prepareOnce(_ prepare: @Sendable () async throws -> Void) async throws {
        if prepared == nil {
            do { try await prepare(); prepared = .success(()) } catch { prepared = .failure(error) }
        }
        try prepared?.get()
    }

    func succeeded() { failuresInARow = 0 }

    func failed() -> Int {
        failuresInARow += 1
        return failuresInARow
    }
}
