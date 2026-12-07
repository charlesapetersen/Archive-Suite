import Foundation
import CoreFoundation

/// One paid batch request. Expanded newspaper regions keep the original page's identity and previous page;
/// without an expansion the batch clients retain their `file-N` ids and existing context cache.
struct BatchOCRRequest: Sendable {
    let imageURL: URL
    let customID: String
    let previousImageURL: URL?

    init(imageURL: URL, customID: String, previousImageURL: URL? = nil) {
        self.imageURL = imageURL
        self.customID = customID
        self.previousImageURL = previousImageURL
    }

    static func originals(_ urls: [URL], sendPreviousImage: Bool) -> [Self] {
        urls.enumerated().map { i, url in
            Self(imageURL: url, customID: "file-\(i)",
                 previousImageURL: sendPreviousImage && i > 0 ? urls[i - 1] : nil)
        }
    }

    /// W49.proc-fix-s026 (S-026): the slider is a size target in batch, as in the direct path. Each file is scaled by
    /// `OCRProcessor.targetDimensionScale` toward the run's standard size, so a large scan is reduced rather than sent
    /// at the slider's raw dimension fraction. The encoder's 2,048 px cap still applies.
    static func jpeg(_ url: URL, sizeFraction: Double, standardImageMB: Double) -> Data? {
        ImageEncoding.loadImageAsJPEG(
            url: url,
            scale: OCRProcessor.targetDimensionScale(
                forFileAt: url, sizeFraction: sizeFraction, standardImageMB: standardImageMB))
    }
}

/// Shared HTTP error-body → message parsing for the batch clients. Checks a top-level `message`
/// first (Mistral's shape), then nested `error.message` (Anthropic/Gemini). Anthropic and Gemini
/// error bodies carry no top-level `message`, so this is behavior-identical to their prior
/// nested-only parsing — it simply also covers Mistral's top-level form.
///
/// Internal (not `private`) so the headless provider-contract driver can pin its shape — see
/// `BatchParseContract`.
func parseBatchErrorBody(data: Data, statusCode: Int) -> String {
    batchErrorReason(data) ?? "API error (\(statusCode))"
}

private func batchErrorReason(_ data: Data) -> String? {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    return json["message"] as? String ?? (json["error"] as? [String: Any])?["message"] as? String
}

struct BatchCreateRefusal: LocalizedError {
    let statusCode: Int
    let reason: String

    var errorDescription: String? { "Batch submission refused (HTTP \(statusCode)): \(reason)" }
}

/// Only a complete, structured rejection of the create itself establishes that no job was made.
/// Timeouts, conflicts, server errors and unusable replies leave the pre-submit journal in place.
private func batchCreateError(data: Data, statusCode: Int, apiKey: String) -> any Error {
    if let reason = definiteBatchCreateRefusal(data: data, statusCode: statusCode) {
        let safeReason = apiKey.isEmpty ? reason : reason.replacingOccurrences(of: apiKey, with: "[redacted]")
        return BatchCreateRefusal(statusCode: statusCode, reason: safeReason)
    }
    return OCRError.networkError(parseBatchErrorBody(data: data, statusCode: statusCode))
}

func definiteBatchCreateRefusal(data: Data, statusCode: Int) -> String? {
    switch statusCode {
    case 400, 401, 402, 403, 404, 413, 415, 422, 429:
        guard let reason = batchErrorReason(data)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !reason.isEmpty else { return nil }
        return reason
    default:
        return nil
    }
}

/// URL-encodes a value for safe interpolation into a URL query/path component (RFC 3986 unreserved).
/// Used for the API key and model id so a pasted key with a stray space/newline (or an odd custom
/// model id) yields a clean thrown error instead of crashing on `URL(string:)!`.
private func urlComponentEncoded(_ s: String) -> String {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
}

/// Builds a URL or throws a clear error (never crashes) for batch requests.
private func makeBatchURL(_ string: String) throws -> URL {
    guard let url = URL(string: string) else {
        throw NSError(domain: "BatchOCR", code: -1,
                      userInfo: [NSLocalizedDescriptionKey: "Invalid batch request URL (check the API key and model id for stray spaces)."])
    }
    return url
}

private enum PaidBatchAccounting {
    // The OCR endpoint prices pages, independent of image scale or text length.
    static let mistralOCRPerPageUSD = 0.004

    static func estimate(model: LLMModel, count: Int, imageScale: Double, sendPreviousImage: Bool) -> Double {
        if model.provider == .mistral {
            return Double(count) * mistralOCRPerPageUSD * model.batchDiscount
        }
        return CostEstimator.estimate(fileCount: count, model: model, enableTagging: false,
            sendPreviousImage: sendPreviousImage, contextCharCount: 0, imageScale: imageScale).batchOcrCost
    }

    static func jobID(_ data: Data, key: String) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = json[key] as? String ?? (json["metadata"] as? [String: Any])?[key] as? String,
              !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return id
    }

    // A nil payload is only used for a result the provider explicitly identifies as unbilled.
    typealias ObserveUsage = (_ id: String, _ response: [String: Any]?) -> Void

    static func successful(_ response: URLResponse) -> Bool {
        (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
    }

    static func checked(_ response: URLResponse) throws {
        guard successful(response) else {
            throw OCRError.networkError("Could not read the provider batch status or results")
        }
    }

    static func count(_ value: Any?) -> Int? {
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        let count = (value as? Int) ?? (value as? String).flatMap { Int($0) }
        guard let count, count >= 0 else { return nil }
        return count
    }

    struct Observation {
        let model: LLMModel
        private var pricedRequests: [String: Double] = [:]
        private var unbilledRequests: Set<String> = []

        init(model: LLMModel) { self.model = model }

        mutating func add(id: String, response: [String: Any]?) {
            guard !id.isEmpty, pricedRequests[id] == nil else { return }
            guard let response else { unbilledRequests.insert(id); return }
            let price = PaidRequests.Price(input: model.inputCostPer1M, output: model.outputCostPer1M,
                imageProvider: model.provider, perPage: model.provider == .mistral ? mistralOCRPerPageUSD : nil,
                multiplier: model.batchDiscount, cachedInput: model.cachedInputCostPer1M)
            if let amount = price.amount(forJSON: response), amount.isFinite, amount >= 0 {
                pricedRequests[id] = amount
                unbilledRequests.remove(id)
            }
        }

        func reconcile(jobID: String, confirmedNoCharge: Int) async throws {
            let unbilled = max(confirmedNoCharge, unbilledRequests.count)
            guard !pricedRequests.isEmpty || unbilled > 0 else { return }
            // These endpoints report usage units. The configured list price applied to those units is an estimate.
            try await PaidRequests.reconcileBatch(provider: model.provider, jobID: jobID,
                usage: pricedRequests, confirmedNoCharge: unbilled)
        }
    }
}

// MARK: - Anthropic Batch Client

struct AnthropicBatchClient: Sendable {
    let apiKey: String
    let model: LLMModel
    let thinkingLevel: ThinkingLevel?

    private var baseURL: String { "https://api.anthropic.com/v1/messages/batches" }

    /// Submit a batch of OCR requests. Returns the batch ID.
    func submitBatch(fileURLs: [URL], sendPreviousImage: Bool, customPrompt: String? = nil, imageScale: Double = 1.0,
                     standardImageMB: Double, preparedRequests: [BatchOCRRequest]? = nil) async throws -> String {
        // M5 perf fix: serialize each request to JSON Data immediately and append to the
        // body buffer, so only ONE image's base64 lives in the dict tree at a time. The old
        // approach held ALL base64 strings in the `requests` array simultaneously, then
        // serialized the whole tree — roughly 2× peak memory (all dicts + final Data).
        var bodyData = Data("{\"requests\":[".utf8)
        var count = 0
        // L4 perf: cache the previous iteration's JPEG so sendPreviousImage reuses it
        // instead of re-loading + re-encoding from disk each iteration.
        var previousJPEG: Data?
        var previousOriginalURL: URL?
        var previousOriginalJPEG: Data?
        let requests = preparedRequests ?? BatchOCRRequest.originals(fileURLs, sendPreviousImage: sendPreviousImage)

        for (index, item) in requests.enumerated() {
            try Task.checkCancellation()
            guard let jpegData = BatchOCRRequest.jpeg(item.imageURL, sizeFraction: imageScale, standardImageMB: standardImageMB) else { continue }
            let base64 = jpegData.base64EncodedString()
            let context: Data?
            if preparedRequests == nil {
                context = sendPreviousImage && index > 0 ? previousJPEG : nil
            } else if sendPreviousImage, let previousURL = item.previousImageURL {
                if previousURL != previousOriginalURL {
                    previousOriginalURL = previousURL
                    previousOriginalJPEG = BatchOCRRequest.jpeg(previousURL, sizeFraction: imageScale, standardImageMB: standardImageMB)
                }
                context = previousOriginalJPEG
            } else { context = nil }
            let prompt = OCRPrompt.build(
                previousText: nil,
                previousImageIncluded: preparedRequests == nil ? sendPreviousImage && index > 0 : context != nil,
                customPrompt: customPrompt
            )

            var content: [[String: Any]] = []

            if let prevData = context {
                content.append([
                    "type": "image",
                    "source": [
                        "type": "base64",
                        "media_type": "image/jpeg",
                        "data": prevData.base64EncodedString()
                    ]
                ])
            }

            content.append([
                "type": "image",
                "source": [
                    "type": "base64",
                    "media_type": "image/jpeg",
                    "data": base64
                ]
            ])
            content.append(["type": "text", "text": prompt])

            var params: [String: Any] = [
                "model": model.id,
                "max_tokens": 8192,
                "messages": [["role": "user", "content": content]]
            ]

            if let thinking = thinkingLevel {
                params.merge(thinking.anthropicThinkingFields(modelID: model.id, purpose: .documentOCR)) { $1 }
                // Anthropic counts thinking tokens against max_tokens; raise the ceiling by the
                // budget so the transcription isn't silently truncated to the remainder.
                params["max_tokens"] = thinking.anthropicOCRMaxTokens(baseOutputTokens: 8192)
            }

            let requestObj: [String: Any] = [
                "custom_id": item.customID,
                "params": params
            ]

            if count > 0 { bodyData.append(Data(",".utf8)) }
            bodyData.append(try JSONSerialization.data(withJSONObject: requestObj))
            count += 1
            previousJPEG = sendPreviousImage ? jpegData : nil
            // base64, content, params, requestObj released here — only bodyData grows
        }

        bodyData.append(Data("]}".utf8))

        guard count > 0 else {
            throw OCRError.networkError("No valid images to process")
        }

        let reqURL = try makeBatchURL(baseURL)
        var request = URLRequest(url: reqURL, timeoutInterval: 300)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        // Adaptive thinking (Claude 4.7 and later) needs no beta header (W41.app-openrouter-claude).
        if thinkingLevel != nil, !ThinkingLevel.anthropicThinksAdaptively(model.id) {
            request.setValue("interleaved-thinking-2025-05-14", forHTTPHeaderField: "anthropic-beta")
        }
        request.httpBody = bodyData

        let estimate = PaidBatchAccounting.estimate(model: model, count: count, imageScale: imageScale,
            sendPreviousImage: sendPreviousImage)
        let (data, response) = try await PaidRequests.recordBatch(request, estimate: estimate, count: count,
            provider: .anthropic, parseID: { PaidBatchAccounting.jobID($0, key: "id") })
        guard let http = response as? HTTPURLResponse else {
            throw OCRError.networkError("No HTTP response")
        }

        if http.statusCode != 200 {
            throw batchCreateError(data: data, statusCode: http.statusCode, apiKey: apiKey)
        }

        guard let batchId = PaidBatchAccounting.jobID(data, key: "id") else {
            throw OCRError.networkError("No batch ID in response")
        }

        return batchId
    }

    struct StatusResult: Sendable {
        let isComplete: Bool
        let processing: Int
        let succeeded: Int
        let errored: Int
        let expired: Int
        let canceled: Int
        let resultsURL: String?

        var total: Int { processing + succeeded + errored + expired + canceled }
        var completed: Int { succeeded + errored + expired + canceled }
        // Anthropic bills only batch requests that produce a Message.
        var confirmedNoCharge: Int { isComplete ? max(0, errored) + max(0, expired) + max(0, canceled) : 0 }
    }

    /// Check batch processing status.
    func checkStatus(batchId: String) async throws -> StatusResult {
        let reqURL = try makeBatchURL("\(baseURL)/\(batchId)")
        var request = URLRequest(url: reqURL, timeoutInterval: 30)
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let (data, response) = try await NetworkSession.data(for: request, policy: .idempotent)
        try PaidBatchAccounting.checked(response)
        let status = try Self.parseStatusBody(data)
        if status.resultsURL == nil {
            try await PaidBatchAccounting.Observation(model: model).reconcile(jobID: batchId,
                confirmedNoCharge: status.confirmedNoCharge)
        }
        return status
    }

    /// Pure parse of a `messages/batches/{id}` status body — no network, no state, no cost. Lifted
    /// verbatim out of `checkStatus` so the provider response contract is covered headlessly: a
    /// response-shape change here decides whether a *paid* batch is seen as finished at all.
    static func parseStatusBody(_ data: Data) throws -> StatusResult {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OCRError.networkError("Malformed status response")
        }

        let status = json["processing_status"] as? String ?? ""
        let counts = json["request_counts"] as? [String: Any] ?? [:]

        return StatusResult(
            isComplete: status == "ended",
            processing: (counts["processing"] as? Int) ?? 0,
            succeeded: (counts["succeeded"] as? Int) ?? 0,
            errored: (counts["errored"] as? Int) ?? 0,
            expired: (counts["expired"] as? Int) ?? 0,
            canceled: (counts["canceled"] as? Int) ?? 0,
            resultsURL: json["results_url"] as? String
        )
    }

    /// Retrieve batch results from the results URL.
    func retrieveResults(resultsURL: String, jobID: String? = nil,
                         confirmedNoCharge: Int = 0) async throws -> [String: OCRResult] {
        guard let url = URL(string: resultsURL) else {
            throw OCRError.networkError("Invalid results URL")
        }

        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let (data, response) = try await NetworkSession.data(for: request, policy: .idempotent)
        try PaidBatchAccounting.checked(response)
        let text = String(data: data, encoding: .utf8) ?? ""
        guard let jobID else { return Self.parseResultsJSONL(text) }
        var usage = PaidBatchAccounting.Observation(model: model)
        let results = Self.parseResultsJSONL(text, observe: { usage.add(id: $0, response: $1) })
        try await usage.reconcile(jobID: jobID, confirmedNoCharge: confirmedNoCharge)
        return results
    }

    /// Pure parse of the results JSONL body (one `{custom_id, result}` object per line) — no network,
    /// no cost. Lifted verbatim out of `retrieveResults`; a line the parser cannot read is a page of
    /// *paid* OCR silently missing from the run, so the shape is pinned headlessly.
    static func parseResultsJSONL(_ text: String) -> [String: OCRResult] {
        parseResultsJSONL(text, observe: nil)
    }

    private static func parseResultsJSONL(_ text: String, observe: PaidBatchAccounting.ObserveUsage?) -> [String: OCRResult] {
        var results: [String: OCRResult] = [:]

        for line in text.components(separatedBy: .newlines) where !line.isEmpty {
            guard let lineData = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let customId = json["custom_id"] as? String else { continue }

            let resultObj = json["result"] as? [String: Any] ?? [:]
            let resultType = resultObj["type"] as? String
            if resultType == "succeeded", let message = resultObj["message"] as? [String: Any] {
                observe?(customId, message)
            } else if resultType == "canceled" || resultType == "expired" || resultType == "errored" {
                observe?(customId, nil)
            }

            if resultType == "succeeded",
               let message = resultObj["message"] as? [String: Any],
               let content = message["content"] as? [[String: Any]] {
                let rawText = content
                    .filter { ($0["type"] as? String) == "text" }
                    .compactMap { $0["text"] as? String }
                    .joined(separator: "\n")
                // W41.app-ocr-cascade: as `AnthropicClient`, a reply cut off at the token limit fails the page.
                if (message["stop_reason"] as? String) == "max_tokens" { results[customId] = OCRResult.cutOff; continue }
                let (classification, rotationDegrees, ocrText) = OCRPrompt.parseResponse(rawText)
                results[customId] = OCRResult(text: ocrText, classification: classification, rotationDegrees: rotationDegrees, errorMessage: nil, errorCode: nil, enclosure: OCRPrompt.parseEnclosureFlag(rawText))
            } else {
                let (errorMsg, errorCode) = Self.classifyErroredResult(resultObj)
                results[customId] = OCRResult(text: nil, classification: nil, errorMessage: errorMsg, errorCode: errorCode)
            }
        }

        return results
    }

    /// W40.fix-processor-cascade-edges — an errored, expired or canceled line's message and code. The code is the
    /// Anthropic error type, as `AnthropicClient` gives on the synchronous path, so the cascade escalates a batch
    /// `api_error` as it does a synchronous one and a key or quota error is never escalated. The API nests the
    /// error body (`{"type":"error","error":{"type":"api_error",…}}`); a flat `{"type":"api_error",…}` reads the
    /// same. A low credit balance (or a `billing_error`) is a billing failure, coded 402 as on the synchronous
    /// path. Since the message is now the provider's own, an `overloaded_error` or `rate_limit_error` page is
    /// re-read by the run's high-use retry pass, as a Gemini batch 429 already was. An expired or
    /// canceled request carries no error, and keeps no code (the request got no reading).
    static func classifyErroredResult(_ resultObj: [String: Any]) -> (message: String, code: String?) {
        let outer = resultObj["error"] as? [String: Any]
        let inner = outer?["error"] as? [String: Any]
        let body = inner ?? outer
        let message = (body?["message"] as? String) ?? (outer?["message"] as? String) ?? "Batch request failed"
        guard let type = body?["type"] as? String, !type.isEmpty, type != "error" else { return (message, nil) }
        if type == "billing_error"
            || (type == "invalid_request_error" && message.localizedCaseInsensitiveContains("credit balance")) {
            return (billingStatusMessage(402, provider: .anthropic, detail: message) ?? message, "402")
        }
        return (message, type)
    }

    /// Cancel a running batch.
    func cancelBatch(batchId: String) async -> Bool {
        guard let url = URL(string: "\(baseURL)/\(batchId)/cancel") else { return false }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        do {
            let (_, response) = try await NetworkSession.data(for: request, policy: .nonIdempotent)
            return PaidBatchAccounting.successful(response)
        } catch { return false }
    }

    /// A cancellation acknowledgement alone leaves requests in flight.
    func confirmCancellation(batchId: String) async -> Bool {
        do {
            let status = try await checkStatus(batchId: batchId)
            guard status.isComplete else { return false }
            if let url = status.resultsURL {
                _ = try await retrieveResults(resultsURL: url, jobID: batchId,
                    confirmedNoCharge: status.confirmedNoCharge)
            }
            return true
        } catch { return false }
    }
}

// MARK: - Gemini Batch Client

struct GeminiBatchClient: Sendable {
    let apiKey: String
    let model: LLMModel
    let thinkingLevel: ThinkingLevel?

    private var baseURL: String { "https://generativelanguage.googleapis.com/v1beta" }

    /// Maximum size for inline batch requests (20MB as per Gemini docs).
    private static let inlineMaxBytes = 20 * 1024 * 1024
    /// Maximum JSONL file size for file-based batch (2GB Gemini File API limit, with margin).
    private static let fileMaxBytes = 1_900_000_000

    /// Submit a batch of OCR requests. Uses inline requests when under 20MB, file upload otherwise.
    /// For very large batches (>2GB), splits into multiple batch jobs.
    /// Returns comma-separated batch names (e.g. "batches/123" or "batches/123,batches/456").
    /// `onJobCreated` runs immediately after each create response yields a server ID, before another paid
    /// chunk is submitted. The Processor uses it to durably journal that ID; throwing stops submission.
    func submitBatch(
        fileURLs: [URL],
        sendPreviousImage: Bool,
        customPrompt: String? = nil,
        imageScale: Double = 1.0,
        standardImageMB: Double,
        preparedRequests: [BatchOCRRequest]? = nil,
        onJobCreated: (@Sendable (String) async throws -> Void)? = nil
    ) async throws -> String {
        // Build JSONL lines for each file, tracking sizes for chunking
        var jsonlLines: [String] = []
        // L4 perf: cache the previous iteration's JPEG so sendPreviousImage reuses it
        // instead of re-loading + re-encoding from disk each iteration.
        var previousJPEG: Data?
        var previousOriginalURL: URL?
        var previousOriginalJPEG: Data?
        let requests = preparedRequests ?? BatchOCRRequest.originals(fileURLs, sendPreviousImage: sendPreviousImage)

        for (index, item) in requests.enumerated() {
            try Task.checkCancellation()
            guard let jpegData = BatchOCRRequest.jpeg(item.imageURL, sizeFraction: imageScale, standardImageMB: standardImageMB) else { continue }
            let base64 = jpegData.base64EncodedString()
            let context: Data?
            if preparedRequests == nil {
                context = sendPreviousImage && index > 0 ? previousJPEG : nil
            } else if sendPreviousImage, let previousURL = item.previousImageURL {
                if previousURL != previousOriginalURL {
                    previousOriginalURL = previousURL
                    previousOriginalJPEG = BatchOCRRequest.jpeg(previousURL, sizeFraction: imageScale, standardImageMB: standardImageMB)
                }
                context = previousOriginalJPEG
            } else { context = nil }
            let prompt = OCRPrompt.build(
                previousText: nil,
                previousImageIncluded: preparedRequests == nil ? sendPreviousImage && index > 0 : context != nil,
                customPrompt: customPrompt
            )

            var parts: [[String: Any]] = []

            if let prevData = context {
                parts.append(["inlineData": ["mimeType": "image/jpeg", "data": prevData.base64EncodedString()]])
            }

            parts.append(["inlineData": ["mimeType": "image/jpeg", "data": base64]])
            parts.append(["text": prompt])

            var requestBody: [String: Any] = [
                "contents": [["parts": parts]]
            ]

            if let config = GeminiClient.thinkingConfig(model: model, level: thinkingLevel, purpose: .documentOCR) {
                var generation: [String: Any] = ["thinkingConfig": config]
                if model.isHydrogen { generation["maxOutputTokens"] = GeminiClient.hydrogenOCROutputLimit }
                requestBody["generationConfig"] = generation
            }

            let lineObj: [String: Any] = [
                "key": item.customID,
                "request": requestBody
            ]

            if let jsonData = try? JSONSerialization.data(withJSONObject: lineObj),
               let jsonString = String(data: jsonData, encoding: .utf8) {
                jsonlLines.append(jsonString)
            }
            previousJPEG = sendPreviousImage ? jpegData : nil
        }

        guard !jsonlLines.isEmpty else {
            throw OCRError.networkError("No valid images to process")
        }

        // Calculate total size
        let totalSize = jsonlLines.reduce(0) { $0 + $1.utf8.count + 1 } // +1 for newline

        if totalSize < Self.inlineMaxBytes {
            // Small batch — use inline requests
            let batchName = try await submitInlineBatch(jsonlLines: jsonlLines,
                imageScale: imageScale, sendPreviousImage: sendPreviousImage)
            try await onJobCreated?(batchName)
            return batchName
        } else if totalSize < Self.fileMaxBytes {
            // Medium batch — single file upload
            let batchName = try await submitFileBatch(jsonlLines: jsonlLines,
                imageScale: imageScale, sendPreviousImage: sendPreviousImage)
            try await onJobCreated?(batchName)
            return batchName
        } else {
            // Large batch — split into chunks under the file size limit
            var chunks: [[String]] = []
            var currentChunk: [String] = []
            var currentSize = 0

            for line in jsonlLines {
                let lineSize = line.utf8.count + 1
                if currentSize + lineSize > Self.fileMaxBytes && !currentChunk.isEmpty {
                    chunks.append(currentChunk)
                    currentChunk = []
                    currentSize = 0
                }
                currentChunk.append(line)
                currentSize += lineSize
            }
            if !currentChunk.isEmpty {
                chunks.append(currentChunk)
            }

            var batchNames: [String] = []
            for chunk in chunks {
                let name = try await submitFileBatch(jsonlLines: chunk,
                    imageScale: imageScale, sendPreviousImage: sendPreviousImage)
                try await onJobCreated?(name)
                batchNames.append(name)
            }
            return batchNames.joined(separator: ",")
        }
    }

    /// Submit a batch using inline requests (for small batches under 20MB).
    private func submitInlineBatch(jsonlLines: [String], imageScale: Double, sendPreviousImage: Bool) async throws -> String {
        // Parse JSONL lines back into request objects for inline format
        var inlinedRequests: [[String: Any]] = []
        for line in jsonlLines {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let key = obj["key"] as? String ?? ""
            inlinedRequests.append([
                "request": obj["request"] as Any,
                "metadata": ["key": key]
            ])
        }

        let batchBody: [String: Any] = [
            "batch": [
                "displayName": "archive-processor-ocr",
                "inputConfig": [
                    "requests": [
                        "requests": inlinedRequests
                    ] as [String: Any]
                ] as [String: Any]
            ] as [String: Any]
        ]

        return try await createBatchJob(body: batchBody, count: inlinedRequests.count,
            imageScale: imageScale, sendPreviousImage: sendPreviousImage)
    }

    /// Submit a batch using file upload (for batches over 20MB).
    private func submitFileBatch(jsonlLines: [String], imageScale: Double, sendPreviousImage: Bool) async throws -> String {
        let jsonlContent = jsonlLines.joined(separator: "\n")
        guard let jsonlData = jsonlContent.data(using: .utf8) else {
            throw OCRError.networkError("Failed to create batch data")
        }

        let fileName = try await uploadFile(data: jsonlData)

        let batchBody: [String: Any] = [
            "batch": [
                "displayName": "archive-processor-ocr",
                "inputConfig": [
                    "fileName": fileName
                ] as [String: Any]
            ] as [String: Any]
        ]

        return try await createBatchJob(body: batchBody, count: jsonlLines.count,
            imageScale: imageScale, sendPreviousImage: sendPreviousImage)
    }

    /// Create a batch job with the given request body. Returns the batch name.
    private func createBatchJob(body: [String: Any], count: Int, imageScale: Double,
                                sendPreviousImage: Bool) async throws -> String {
        let createURL = try makeBatchURL("\(baseURL)/models/\(urlComponentEncoded(model.id)):batchGenerateContent?key=\(urlComponentEncoded(apiKey))")
        var request = URLRequest(url: createURL, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let estimate = PaidBatchAccounting.estimate(model: model, count: count, imageScale: imageScale,
            sendPreviousImage: sendPreviousImage)
        let (data, response) = try await PaidRequests.recordBatch(request, estimate: estimate, count: count,
            provider: .gemini, parseID: { PaidBatchAccounting.jobID($0, key: "name") })
        guard let http = response as? HTTPURLResponse else {
            throw OCRError.networkError("No HTTP response")
        }

        if http.statusCode != 200 {
            throw batchCreateError(data: data, statusCode: http.statusCode, apiKey: apiKey)
        }

        guard let batchName = PaidBatchAccounting.jobID(data, key: "name") else {
            throw OCRError.networkError("No batch name in response")
        }

        return batchName
    }

    /// Upload JSONL file via Gemini File API (resumable upload protocol).
    private func uploadFile(data: Data) async throws -> String {
        let uploadBase = "https://generativelanguage.googleapis.com/upload/v1beta"

        // Step 1: Initialize resumable upload
        let initURL = try makeBatchURL("\(uploadBase)/files?key=\(urlComponentEncoded(apiKey))")
        var initRequest = URLRequest(url: initURL, timeoutInterval: 60)
        initRequest.httpMethod = "POST"
        initRequest.setValue("resumable", forHTTPHeaderField: "X-Goog-Upload-Protocol")
        initRequest.setValue("start", forHTTPHeaderField: "X-Goog-Upload-Command")
        initRequest.setValue("\(data.count)", forHTTPHeaderField: "X-Goog-Upload-Header-Content-Length")
        initRequest.setValue("application/jsonl", forHTTPHeaderField: "X-Goog-Upload-Header-Content-Type")
        initRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let initBody: [String: Any] = ["file": ["display_name": "batch_ocr_requests"]]
        initRequest.httpBody = try JSONSerialization.data(withJSONObject: initBody)

        let (_, initResponse) = try await NetworkSession.data(for: initRequest, policy: .nonIdempotent)
        guard let httpInit = initResponse as? HTTPURLResponse,
              let uploadURLString = httpInit.value(forHTTPHeaderField: "X-Goog-Upload-URL"),
              let uploadURL = URL(string: uploadURLString) else {
            throw OCRError.networkError("Failed to initialize file upload")
        }

        // Step 2: Upload file data
        var uploadRequest = URLRequest(url: uploadURL, timeoutInterval: 300)
        uploadRequest.httpMethod = "POST"
        uploadRequest.setValue("0", forHTTPHeaderField: "X-Goog-Upload-Offset")
        uploadRequest.setValue("upload, finalize", forHTTPHeaderField: "X-Goog-Upload-Command")
        uploadRequest.httpBody = data

        let (uploadData, _) = try await NetworkSession.data(for: uploadRequest, policy: .nonIdempotent)
        guard let json = try? JSONSerialization.jsonObject(with: uploadData) as? [String: Any] else {
            throw OCRError.networkError("Malformed file upload response")
        }

        // Response may have file info at top level or nested under "file"
        let fileObj = json["file"] as? [String: Any] ?? json
        guard let fileName = fileObj["name"] as? String else {
            throw OCRError.networkError("No file name in upload response")
        }

        return fileName // e.g. "files/abc123"
    }

    struct StatusResult: Sendable {
        let isComplete: Bool
        let state: String
        /// Results returned inline in the status response (Gemini's default).
        let inlineResults: [String: OCRResult]?
        /// Result file for download-based retrieval (fallback).
        let resultFileName: String?
        let confirmedNoCharge: Int
    }

    /// Where a finished chunk's pages are actually readable from.
    enum ResultsSource: Sendable {
        /// Pages arrived inline in the status body (never empty — an empty container is not a source).
        case inline([String: OCRResult])
        /// Pages must be downloaded from this result file (name is never empty).
        case file(String)
        /// The chunk reports SUCCEEDED but offers nothing to read. Paid pages are unaccounted for:
        /// the caller must NOT mark the chunk consumed.
        case noneAvailable
    }

    /// Decide where a terminal chunk's results come from — the one place that ranks the two
    /// retrieval arms. Pure: no network, no state, no cost.
    ///
    /// This exists because *emptiness* is the trap (W16.bat1-fu). `parseStatusBody` faithfully reports
    /// an empty `inlinedResponses` container as a **non-nil empty** dictionary, and the poll used to
    /// branch on `if let inlineResults = …` alone — so an empty container took the inline arm, the
    /// result file was never fetched, and the chunk was marked consumed with zero pages while the run
    /// reported success. An empty container (and an empty file name) are therefore *not* sources here.
    static func resultsSource(for status: StatusResult) -> ResultsSource {
        if let inline = status.inlineResults, !inline.isEmpty { return .inline(inline) }
        // A blank name is not a spelling of "there is a file" — it would build a download URL ending in
        // `/:download` and spend a request on it. Whitespace counts as blank.
        if let fileName = status.resultFileName,
           !fileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .file(fileName)
        }
        return .noneAvailable
    }

    /// How many consecutive polls a chunk may report SUCCEEDED-with-no-results before the poll gives up
    /// on it (W16.bat1-fu). At the poll's 30s/60s intervals this is a few minutes of grace — enough for
    /// a result set attached slightly after its state flipped, and bounded either way.
    static let emptyResultCheckLimit = 5

    /// What the poll must do with a terminal SUCCEEDED chunk once it has tried to obtain its results.
    enum ChunkOutcome: Sendable, Equatable {
        /// Hand the results to the pipeline; the chunk may be marked consumed once they persist.
        case materialize
        /// Nothing came back. Do NOT consume — read the chunk again on the next poll.
        case recheck
        /// Still nothing after the grace window. Do NOT consume the chunk — nothing was materialized
        /// from it — but do not block the batch either: the pages that DID arrive have to be able to
        /// finish the run, and this chunk's files get an explicit per-file failure they can be retried
        /// from. A chunk that produces nothing must be terminal, not a run that can never end.
        case reportEmpty
    }

    /// The money decision, in one pure function: a chunk is consumable only if it actually produced
    /// pages. `processBatchResults` cannot enforce this — it returns `true` for an empty set on
    /// purpose, because a *resumed* chunk whose pages were all persisted already legitimately yields
    /// no new entries. So emptiness has to be judged here, on the raw provider results, before the
    /// pipeline ever sees them.
    ///
    /// Chunks are only ever submitted non-empty, so zero results from a finished chunk is anomalous by
    /// construction. The likeliest benign cause is the state flipping to SUCCEEDED a moment before the
    /// results are attached, which another poll resolves — hence the bounded grace rather than an
    /// immediate verdict. `limit` tunes only that grace: no value of it can turn zero results into
    /// `.materialize`, and none of the three outcomes can mark an empty chunk consumed.
    static func chunkOutcome(resultCount: Int, emptyObservations: Int, limit: Int) -> ChunkOutcome {
        guard resultCount <= 0 else { return .materialize }
        return emptyObservations < max(1, limit) ? .recheck : .reportEmpty
    }

    /// Check batch processing status.
    func checkStatus(batchName: String) async throws -> StatusResult {
        let statusURL = try makeBatchURL("\(baseURL)/\(batchName)?key=\(urlComponentEncoded(apiKey))")
        var request = URLRequest(url: statusURL, timeoutInterval: 30)
        request.httpMethod = "GET"

        let (data, response) = try await NetworkSession.data(for: request, policy: .idempotent)
        try PaidBatchAccounting.checked(response)
        var usage = PaidBatchAccounting.Observation(model: model)
        let status = try Self.parseStatusBody(data, observe: { usage.add(id: $0, response: $1) })
        // The result-file read combines its usage with the same terminal counters.
        if case .file = Self.resultsSource(for: status) { return status }
        try await usage.reconcile(jobID: batchName, confirmedNoCharge: status.confirmedNoCharge)
        return status
    }

    /// Pure parse of a `batches/{name}` status body — no network, no state, no cost. Lifted verbatim
    /// out of `checkStatus`. This is the widest response contract in the app: the state and the
    /// results may each arrive at the top level or under `metadata`, and the result-file location has
    /// **six** accepted spellings. Nothing else pins them, and getting one wrong reads a *finished,
    /// paid* batch as unfinished or empty — hence the headless contract driver.
    static func parseStatusBody(_ data: Data) throws -> StatusResult {
        try parseStatusBody(data, observe: nil)
    }

    private static func parseStatusBody(_ data: Data, observe: PaidBatchAccounting.ObserveUsage?) throws -> StatusResult {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OCRError.networkError("Malformed status response")
        }

        // State and output may be at top level or nested under "metadata"
        let metadata = json["metadata"] as? [String: Any]
        let state = metadata?["state"] as? String
            ?? json["state"] as? String
            ?? ""

        let completedStates = [
            "BATCH_STATE_SUCCEEDED", "BATCH_STATE_FAILED", "BATCH_STATE_CANCELLED", "BATCH_STATE_EXPIRED",
            "JOB_STATE_SUCCEEDED", "JOB_STATE_FAILED", "JOB_STATE_CANCELLED", "JOB_STATE_EXPIRED"
        ]
        let isComplete = completedStates.contains(state)

        // Try to extract inline results from response or metadata
        var inlineResults: [String: OCRResult]? = nil
        if isComplete {
            // Results can be at response.inlinedResponses.inlinedResponses
            // or metadata.output.inlinedResponses.inlinedResponses
            let responseObj = json["response"] as? [String: Any]
            let metaOutput = metadata?["output"] as? [String: Any]

            let inlinedContainer = responseObj?["inlinedResponses"] as? [String: Any]
                ?? metaOutput?["inlinedResponses"] as? [String: Any]

            if let responses = inlinedContainer?["inlinedResponses"] as? [[String: Any]] {
                inlineResults = Self.parseInlinedResponses(responses, observe: observe)
            }
        }

        // Fallback: result file location for download-based retrieval
        let metaDest = metadata?["dest"] as? [String: Any]
        let metaOutputConfig = metadata?["outputConfig"] as? [String: Any]
        let dest = json["dest"] as? [String: Any]
        let resultFileName = metaDest?["file_name"] as? String
            ?? metaDest?["fileName"] as? String
            ?? metaOutputConfig?["file_name"] as? String
            ?? metaOutputConfig?["fileName"] as? String
            ?? dest?["file_name"] as? String
            ?? dest?["fileName"] as? String

        return StatusResult(
            isComplete: isComplete,
            state: state,
            inlineResults: inlineResults,
            resultFileName: resultFileName,
            confirmedNoCharge: Self.unprocessedAfterCancellation(state: state,
                stats: (metadata?["batchStats"] ?? json["batchStats"]) as? [String: Any])
        )
    }

    private static func unprocessedAfterCancellation(state: String, stats: [String: Any]?) -> Int {
        // Missing replies or failed requests alone cannot establish that the provider did no work.
        guard state.hasSuffix("_CANCELLED"),
              let total = PaidBatchAccounting.count(stats?["requestCount"]),
              let pending = PaidBatchAccounting.count(stats?["pendingRequestCount"]), pending <= total,
              let succeeded = PaidBatchAccounting.count(stats?["successfulRequestCount"]), succeeded <= total - pending,
              let failed = PaidBatchAccounting.count(stats?["failedRequestCount"]),
              failed == total - pending - succeeded else { return 0 }
        return pending
    }

    /// Parse inline batch responses into OCRResult dictionary.
    /// Each entry has: { "response": { "candidates": [...] }, "metadata": { "key": "0" } }
    ///
    /// Internal (not `private`) so the headless contract driver can reach it directly.
    static func parseInlinedResponses(_ responses: [[String: Any]]) -> [String: OCRResult] {
        parseInlinedResponses(responses, observe: nil)
    }

    private static func parseInlinedResponses(_ responses: [[String: Any]],
                                              observe: PaidBatchAccounting.ObserveUsage?) -> [String: OCRResult] {
        var results: [String: OCRResult] = [:]

        for entry in responses {
            let entryMeta = entry["metadata"] as? [String: Any]
            let key = entryMeta?["key"] as? String ?? ""
            guard !key.isEmpty else { continue }

            // Normalize key: API returns "0", "1" etc. but app uses "file-0", "file-1"
            let normalizedKey = key.hasPrefix("file-") ? key : "file-\(key)"

            if let error = entry["error"] as? [String: Any] {
                let errorMsg = error["message"] as? String ?? "Batch request failed"
                results[normalizedKey] = OCRResult(text: nil, classification: nil, errorMessage: errorMsg, errorCode: (error["code"] as? Int).map { "\($0)" })
                continue
            }

            guard let response = entry["response"] as? [String: Any] else {
                results[normalizedKey] = OCRResult(text: nil, classification: nil, errorMessage: "No response in batch entry", errorCode: nil)
                continue
            }

            observe?(normalizedKey, response)
            results[normalizedKey] = parseSingleResponse(response)
        }

        return results
    }

    /// Parse a single generateContent response object into an OCRResult.
    ///
    /// Internal (not `private`) so the headless contract driver can reach it directly.
    static func parseSingleResponse(_ response: [String: Any]) -> OCRResult {
        if let promptFeedback = response["promptFeedback"] as? [String: Any],
           let blockReason = promptFeedback["blockReason"] as? String {
            return OCRResult(text: nil, classification: nil, errorMessage: "Content blocked by Gemini: \(blockReason)", errorCode: blockReason)
        }

        guard let candidates = response["candidates"] as? [[String: Any]],
              let first = candidates.first else {
            return OCRResult(text: nil, classification: nil, errorMessage: "No candidates in response", errorCode: OCRFailureCode.unparsable)
        }

        let finishReason = first["finishReason"] as? String
        if finishReason == "RECITATION" {
            return OCRResult(text: nil, classification: nil, errorMessage: "Gemini refused to OCR this content (Recitation — likely copyrighted material).", errorCode: "Recitation")
        }

        // W41.app-ocr-default: as `GeminiClient` — a refusal keeps its finish reason, so the page fails visibly
        // and a retry (which runs synchronously, through `OCRRefusalFallback`) can send it to a second reader.
        guard let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            if let fr = finishReason, fr != "STOP" {
                return OCRResult(text: nil, classification: nil, errorMessage: "Gemini stopped without returning text (\(fr)).", errorCode: fr)
            }
            return OCRResult(text: nil, classification: nil, errorMessage: "No content parts in response", errorCode: OCRFailureCode.unparsable)
        }

        let rawText = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
        if rawText.isEmpty, let fr = finishReason, fr != "STOP" {
            return OCRResult(text: nil, classification: nil, errorMessage: "Gemini returned no text (\(fr)).", errorCode: fr)
        }
        // W41.app-ocr-cascade: a reply cut off at the token limit is not a transcription (it is almost always a
        // reply repeating itself), so it fails the page rather than saving the cut text as the page's reading.
        if finishReason == "MAX_TOKENS" { return OCRResult.cutOff }
        let (classification, rotationDegrees, ocrText) = OCRPrompt.parseResponse(rawText)
        return OCRResult(text: ocrText, classification: classification, rotationDegrees: rotationDegrees, errorMessage: nil, errorCode: nil, enclosure: OCRPrompt.parseEnclosureFlag(rawText))
    }

    /// Retrieve results from a batch output file (fallback if results aren't inlined).
    func retrieveResults(resultFileName: String, jobID: String? = nil,
                         confirmedNoCharge: Int = 0) async throws -> [String: OCRResult] {
        let downloadBase = "https://generativelanguage.googleapis.com/download/v1beta"
        let downloadURL = try makeBatchURL("\(downloadBase)/\(resultFileName):download?alt=media&key=\(urlComponentEncoded(apiKey))")

        var request = URLRequest(url: downloadURL, timeoutInterval: 120)
        request.httpMethod = "GET"

        let (data, response) = try await NetworkSession.data(for: request, policy: .idempotent)
        try PaidBatchAccounting.checked(response)
        let text = String(data: data, encoding: .utf8) ?? ""
        guard let jobID else { return Self.parseResultsJSONL(text) }
        var usage = PaidBatchAccounting.Observation(model: model)
        let results = Self.parseResultsJSONL(text, observe: { usage.add(id: $0, response: $1) })
        try await usage.reconcile(jobID: jobID, confirmedNoCharge: confirmedNoCharge)
        return results
    }

    /// Pure parse of a downloaded batch output file (one `{key, response}` object per line) — no
    /// network, no cost. Lifted verbatim out of `retrieveResults`. This is the fallback path taken
    /// when the status response did *not* inline the results, so it is the only way those paid pages
    /// ever reach the run.
    static func parseResultsJSONL(_ text: String) -> [String: OCRResult] {
        parseResultsJSONL(text, observe: nil)
    }

    private static func parseResultsJSONL(_ text: String, observe: PaidBatchAccounting.ObserveUsage?) -> [String: OCRResult] {
        var results: [String: OCRResult] = [:]

        for line in text.components(separatedBy: .newlines) where !line.isEmpty {
            guard let lineData = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { continue }

            let key = json["key"] as? String ?? ""
            guard !key.isEmpty else { continue }

            let normalizedKey = key.hasPrefix("file-") ? key : "file-\(key)"

            if let error = json["error"] as? [String: Any] {
                let errorMsg = error["message"] as? String ?? "Batch request failed"
                results[normalizedKey] = OCRResult(text: nil, classification: nil, errorMessage: errorMsg, errorCode: (error["code"] as? Int).map { "\($0)" })
                continue
            }

            let response = json["response"] as? [String: Any] ?? json
            observe?(normalizedKey, response)
            results[normalizedKey] = Self.parseSingleResponse(response)
        }

        return results
    }

    /// Cancel a running batch.
    func cancelBatch(batchName: String) async -> Bool {
        guard let url = try? makeBatchURL("\(baseURL)/\(batchName):cancel?key=\(urlComponentEncoded(apiKey))") else { return false }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        do {
            let (_, response) = try await NetworkSession.data(for: request, policy: .nonIdempotent)
            return PaidBatchAccounting.successful(response)
        } catch { return false }
    }

    /// A cancellation acknowledgement alone leaves requests in flight.
    func confirmCancellation(batchName: String) async -> Bool {
        do {
            let status = try await checkStatus(batchName: batchName)
            guard status.isComplete else { return false }
            if case .file(let name) = Self.resultsSource(for: status) {
                _ = try await retrieveResults(resultFileName: name, jobID: batchName,
                    confirmedNoCharge: status.confirmedNoCharge)
            }
            return true
        } catch { return false }
    }
}

// MARK: - Mistral Batch Client

struct MistralBatchClient: Sendable {
    let apiKey: String
    let model: LLMModel

    private var batchURL: String { "https://api.mistral.ai/v1/batch/jobs" }
    private var filesURL: String { "https://api.mistral.ai/v1/files" }

    /// Submit a batch of OCR requests. Uploads a JSONL file then creates a batch job. Returns the batch job ID.
    func submitBatch(fileURLs: [URL], imageScale: Double = 1.0,
                     standardImageMB: Double, preparedRequests: [BatchOCRRequest]? = nil) async throws -> String {
        // Build JSONL content — one request per line
        var jsonlLines: [String] = []

        let requests = preparedRequests ?? BatchOCRRequest.originals(fileURLs, sendPreviousImage: false)
        for item in requests {
            try Task.checkCancellation()
            guard let jpegData = BatchOCRRequest.jpeg(item.imageURL, sizeFraction: imageScale, standardImageMB: standardImageMB) else { continue }
            let base64 = jpegData.base64EncodedString()
            let dataURI = "data:image/jpeg;base64,\(base64)"

            let requestObj: [String: Any] = [
                "custom_id": item.customID,
                "body": [
                    "model": model.id,
                    "document": [
                        "type": "image_url",
                        "image_url": dataURI
                    ] as [String: Any]
                ] as [String: Any]
            ]

            if let jsonData = try? JSONSerialization.data(withJSONObject: requestObj),
               let jsonString = String(data: jsonData, encoding: .utf8) {
                jsonlLines.append(jsonString)
            }
        }

        guard !jsonlLines.isEmpty else {
            throw OCRError.networkError("No valid images to process")
        }

        let jsonlContent = jsonlLines.joined(separator: "\n")
        guard let jsonlData = jsonlContent.data(using: .utf8) else {
            throw OCRError.networkError("Failed to create batch data")
        }

        // Upload JSONL file via Files API
        let fileId = try await uploadFile(data: jsonlData)

        // Create batch job referencing the uploaded file
        let body: [String: Any] = [
            "input_files": [fileId],
            "endpoint": "/v1/ocr",
            "model": model.id
        ]

        let reqURL = try makeBatchURL(batchURL)
        var request = URLRequest(url: reqURL, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let count = jsonlLines.count
        let estimate = PaidBatchAccounting.estimate(model: model, count: count, imageScale: imageScale,
            sendPreviousImage: false)
        let (data, response) = try await PaidRequests.recordBatch(request, estimate: estimate, count: count,
            provider: .mistral, parseID: { PaidBatchAccounting.jobID($0, key: "id") })
        guard let http = response as? HTTPURLResponse else {
            throw OCRError.networkError("No HTTP response")
        }

        if http.statusCode != 200 {
            throw batchCreateError(data: data, statusCode: http.statusCode, apiKey: apiKey)
        }

        guard let batchId = PaidBatchAccounting.jobID(data, key: "id") else {
            throw OCRError.networkError("No batch ID in response")
        }

        return batchId
    }

    private func uploadFile(data: Data) async throws -> String {
        let boundary = UUID().uuidString
        let reqURL = try makeBatchURL(filesURL)
        var request = URLRequest(url: reqURL, timeoutInterval: 300)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"purpose\"\r\n\r\nbatch\r\n".utf8))
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"batch_ocr.jsonl\"\r\nContent-Type: application/jsonl\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body

        let (responseData, response) = try await NetworkSession.data(for: request, policy: .nonIdempotent)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw OCRError.networkError("Failed to upload batch file (status \((response as? HTTPURLResponse)?.statusCode ?? 0))")
        }

        guard let json = try? JSONSerialization.jsonObject(with: responseData) as? [String: Any],
              let fileId = json["id"] as? String else {
            throw OCRError.networkError("No file ID in upload response")
        }

        return fileId
    }

    struct StatusResult: Sendable {
        let isComplete: Bool
        let status: String
        let totalRequests: Int
        let completedRequests: Int
        let succeededRequests: Int
        let failedRequests: Int
        let outputFileId: String?
        let confirmedNoCharge: Int

        var isTerminal: Bool { isComplete && status != "CANCELLATION_REQUESTED" }
    }

    /// Check batch job status.
    func checkStatus(batchId: String) async throws -> StatusResult {
        let reqURL = try makeBatchURL("\(batchURL)/\(batchId)")
        var request = URLRequest(url: reqURL, timeoutInterval: 30)
        request.httpMethod = "GET"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await NetworkSession.data(for: request, policy: .idempotent)
        try PaidBatchAccounting.checked(response)
        let status = try Self.parseStatusBody(data)
        if status.outputFileId == nil {
            try await PaidBatchAccounting.Observation(model: model).reconcile(jobID: batchId,
                confirmedNoCharge: status.confirmedNoCharge)
        }
        return status
    }

    /// Pure parse of a `batch/jobs/{id}` status body — no network, no state, no cost. Lifted verbatim
    /// out of `checkStatus`; the completion vocabulary and the `output_file` key are provider contract,
    /// and misreading either strands a *paid* batch.
    static func parseStatusBody(_ data: Data) throws -> StatusResult {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OCRError.networkError("Malformed status response")
        }

        let status = json["status"] as? String ?? ""
        let isComplete = ["SUCCESS", "FAILED", "TIMEOUT_EXCEEDED", "CANCELLATION_REQUESTED", "CANCELLED"].contains(status)

        let total = PaidBatchAccounting.count(json["total_requests"])
        let completed = PaidBatchAccounting.count(json["completed_requests"])
        let succeeded = PaidBatchAccounting.count(json["succeeded_requests"])
        let failed = PaidBatchAccounting.count(json["failed_requests"])
        var unprocessed = 0
        if status == "CANCELLED", let total, let completed, let succeeded, let failed,
           completed <= total, succeeded <= completed, failed == completed - succeeded {
            unprocessed = total - completed
        }

        return StatusResult(
            isComplete: isComplete,
            status: status,
            totalRequests: total ?? 0,
            completedRequests: completed ?? 0,
            succeededRequests: succeeded ?? 0,
            failedRequests: failed ?? 0,
            outputFileId: json["output_file"] as? String,
            confirmedNoCharge: unprocessed
        )
    }

    /// Retrieve results from the batch output file.
    func retrieveResults(outputFileId: String, jobID: String? = nil,
                         confirmedNoCharge: Int = 0) async throws -> [String: OCRResult] {
        let reqURL = try makeBatchURL("\(filesURL)/\(outputFileId)/content")
        var request = URLRequest(url: reqURL, timeoutInterval: 120)
        request.httpMethod = "GET"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await NetworkSession.data(for: request, policy: .idempotent)
        try PaidBatchAccounting.checked(response)
        let text = String(data: data, encoding: .utf8) ?? ""
        guard let jobID else { return Self.parseResultsJSONL(text) }
        var usage = PaidBatchAccounting.Observation(model: model)
        let results = Self.parseResultsJSONL(text, observe: { usage.add(id: $0, response: $1) })
        try await usage.reconcile(jobID: jobID, confirmedNoCharge: confirmedNoCharge)
        return results
    }

    /// Pure parse of the batch output file (one `{custom_id, response}` object per line) — no network,
    /// no cost. Lifted verbatim out of `retrieveResults`; Mistral's OCR body carries `pages[].markdown`
    /// (with a `text` fallback), and a shape change there is a page of *paid* OCR read as empty.
    static func parseResultsJSONL(_ text: String) -> [String: OCRResult] {
        parseResultsJSONL(text, observe: nil)
    }

    private static func parseResultsJSONL(_ text: String, observe: PaidBatchAccounting.ObserveUsage?) -> [String: OCRResult] {
        var results: [String: OCRResult] = [:]

        for line in text.components(separatedBy: .newlines) where !line.isEmpty {
            guard let lineData = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let customId = json["custom_id"] as? String else { continue }

            let response = json["response"] as? [String: Any]
            let statusCode = response?["status_code"] as? Int
            let body = response?["body"] as? [String: Any]

            if statusCode == 200 {
                if let body { observe?(customId, body) }
                var ocrText: String? = nil
                if let pages = body?["pages"] as? [[String: Any]] {
                    let pageText = pages.compactMap { $0["markdown"] as? String }.joined(separator: "\n\n")
                    ocrText = pageText.isEmpty ? nil : pageText
                } else if let t = body?["text"] as? String {
                    ocrText = t.isEmpty ? nil : t
                }
                let classification = MistralClient.heuristicClassify(text: ocrText, previousText: nil)
                results[customId] = OCRResult(text: ocrText, classification: classification, rotationDegrees: 0, errorMessage: nil, errorCode: nil)
            } else {
                let errorMsg = (body?["message"] as? String)
                    ?? ((body?["error"] as? [String: Any])?["message"] as? String)
                    ?? "Batch request failed"
                results[customId] = OCRResult(text: nil, classification: nil, errorMessage: errorMsg, errorCode: statusCode.map { "\($0)" })
            }
        }

        return results
    }

    /// Cancel a running batch job.
    func cancelBatch(batchId: String) async -> Bool {
        guard let url = URL(string: "\(batchURL)/\(batchId)/cancel") else { return false }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        do {
            let (_, response) = try await NetworkSession.data(for: request, policy: .nonIdempotent)
            return PaidBatchAccounting.successful(response)
        } catch { return false }
    }

    /// A cancellation acknowledgement alone leaves requests in flight.
    func confirmCancellation(batchId: String) async -> Bool {
        do {
            let status = try await checkStatus(batchId: batchId)
            guard status.isTerminal else { return false }
            if let fileId = status.outputFileId {
                _ = try await retrieveResults(outputFileId: fileId, jobID: batchId,
                    confirmedNoCharge: status.confirmedNoCharge)
            }
            return true
        } catch { return false }
    }
}
