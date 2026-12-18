import Darwin
import Foundation

/// Bounds how many LLM HTTP requests are in flight at once, across ALL call sites (OCR,
/// rotation detection, tagging, batch). Every call type routes through NetworkSession, so
/// this is the single choke point that keeps us from flooding a provider's rate limit.
actor RequestLimiter {
    private let limit: Int
    private var activeCaps: [Int] = []
    private var waiters: [(id: UUID, cap: Int, cont: CheckedContinuation<Void, Error>)] = []

    init(limit: Int) { self.limit = max(1, limit) }

    private func canAdmit(cap: Int) -> Bool {
        let effectiveLimit = min(limit, min(cap, activeCaps.min() ?? limit))
        return activeCaps.count < effectiveLimit
    }

    /// Acquire a slot, suspending if at capacity. Cancellation-aware so a cancelled run never
    /// leaves a caller suspended forever (which would hang the OCR TaskGroup).
    /// `maxConcurrent` optionally narrows the concurrency cap for this call (clamped to `1...limit`).
    func acquire(maxConcurrent: Int? = nil) async throws {
        try Task.checkCancellation()
        let cap = max(1, min(limit, maxConcurrent ?? limit))
        if waiters.isEmpty && canAdmit(cap: cap) {
            activeCaps.append(cap)
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    cont.resume(throwing: CancellationError())
                } else {
                    waiters.append((id, cap, cont))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    func release(maxConcurrent: Int? = nil) {
        let cap = max(1, min(limit, maxConcurrent ?? limit))
        if let idx = activeCaps.firstIndex(of: cap) {
            activeCaps.remove(at: idx)
        } else if !activeCaps.isEmpty {
            activeCaps.removeFirst()
        }
        drainWaiters()
    }

    private func drainWaiters() {
        while let first = waiters.first, canAdmit(cap: first.cap) {
            waiters.removeFirst()
            activeCaps.append(first.cap)
            first.cont.resume()
        }
    }

    /// Remove a cancelled waiter without inventing a slot. The old accounting incremented `active`
    /// here even though every real slot was still occupied, allowing `active` to exceed the limit and
    /// making later hand-offs depend on a cancelled caller reaching its paired `release()`.
    private func cancelWaiter(_ id: UUID) {
        guard let idx = waiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = waiters.remove(at: idx)
        waiter.cont.resume(throwing: CancellationError())
        drainWaiters()
    }

    /// Internal headless-test visibility; production callers never inspect limiter state.
    func testCounts() -> (active: Int, waiters: Int) { (activeCaps.count, waiters.count) }
}

/// Retry semantics are explicit at every HTTP call site. Idempotent reads may be repeated after an
/// ambiguous transport failure or transient 5xx. A non-idempotent request (all billable generation and
/// batch-creation POSTs) is retried only after an explicit 429 rejection; it is never repeated after a
/// timeout, lost connection, or 5xx where the provider may already have accepted/charged the work.
enum NetworkRetryPolicy: Sendable, Equatable {
    case idempotent
    case nonIdempotent
}

/// A shared URLSession configured for reliability, with a global concurrency limit and
/// automatic retry/backoff for transient failures — both transport errors and HTTP
/// rate-limit / overload responses (429 / 503 / 529).
enum NetworkSession {
    static let shared: URLSession = {
        // Ephemeral config: no persistent caching or credential storage,
        // and critically, no reuse of stale keep-alive connections that
        // cause -1005 "network connection was lost" on cellular.
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = true
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        config.timeoutIntervalForResource = 600
        config.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: config)
    }()

    /// Loopback servers (mlx-vlm, Ollama, LM Studio, managed local worker) must fail immediately on a
    /// refused connection instead of waiting up to `timeoutIntervalForResource` (600 s) for connectivity
    /// (W49.proc-mac-server-absent-wait).
    static let loopback: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForResource = 600
        config.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: config)
    }()

    static func isLoopback(_ url: URL?) -> Bool {
        guard var host = url?.host?.lowercased(), !host.isEmpty else { return false }
        if host.hasSuffix(".") { host.removeLast() }
        if host == "localhost" { return true }
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4 && parts[0] == "127" && parts.allSatisfy({ UInt8($0) != nil }) { return true }
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, host, &addr6) == 1 {
            let bytes = withUnsafeBytes(of: &addr6) { Array($0) }
            // ::1
            if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return true }
            // IPv4-mapped ::ffff:127.0.0.0/104
            if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xff && bytes[11] == 0xff && bytes[12] == 127 {
                return true
            }
        }
        return false
    }

    private static func session(for request: URLRequest) -> URLSession {
        isLoopback(request.url) ? loopback : shared
    }

    /// Max concurrent LLM requests in flight. Kept modest so the OCR worker pool plus the
    /// per-image rotation calls don't collectively exceed provider limits and trigger 503s.
    private static let limiter = RequestLimiter(limit: 5)
    /// mlx-vlm serves one chat model at a time. Switching models while another chat is still streaming
    /// shuts down its generator, including when page OCR or tagging and item fields share the server.
    private static let mlxChatLimiter = RequestLimiter(limit: 1)

    static func withMLXChatSlot<T>(_ request: URLRequest, _ work: () async throws -> T) async throws -> T {
        guard let url = request.url, url.port == 8080, url.path.hasSuffix("/chat/completions"),
              isLoopback(url)
        else { return try await work() }
        return try await withSlot(mlxChatLimiter, work)
    }

    private static func withSlot<T>(_ slot: RequestLimiter, _ work: () async throws -> T) async throws -> T {
        try await slot.acquire()
        do {
            // Cancellation can race with a waiter being granted. Refuse to start, then release the slot.
            try Task.checkCancellation()
            let result = try await work()
            await slot.release()
            return result
        } catch {
            await slot.release()
            throw error
        }
    }

    private static func withRequestSlot<T>(_ request: URLRequest, _ work: () async throws -> T) async throws -> T {
        try await withMLXChatSlot(request) { try await withSlot(limiter, work) }
    }

    /// HTTP statuses that are safe to retry only when the request itself is idempotent.
    private static let idempotentRetryStatuses: Set<Int> = [429, 500, 502, 503, 529]

    /// Timestamp of the most recent 429 (rate-limit) retry, so the OCR UI can show a "pacing to your
    /// key's rate limit" note during bulk jobs instead of looking stalled. Write-mostly; read only for
    /// a cosmetic status line.
    nonisolated(unsafe) static var lastRateLimitedAt: Date?

    // MARK: - The headless no-network seam (W16.bat7-fu)

    /// A stand-in for the wire, installed by a headless contract and **nil in production**.
    ///
    /// Three of `pollBatchUntilComplete`'s four "a downstream step could not persist" exits sit *below* the
    /// `switch provider`, past a provider status check, so nothing could drive them without either a real
    /// paid batch or a seam — which is why they shipped fixed but unpinned (`W16.bat7`, and the honest limit
    /// recorded in `BatchPollPersistFailureContract`'s header). This is the seam: literal provider bodies in
    /// place of `shared.data(for:)`.
    ///
    /// It sits here, at `data(for:policy:)`, rather than at `performWithRetry`'s existing `transport`
    /// parameter (which `testPerformWithRetry` already injects) because the callers under test go through
    /// the public entry point, not the private one — and because covering the entry point means a check
    /// cannot accidentally leave one client's requests on the wire.
    ///
    /// **Gated exactly like the journal redirect** (`OCRProcessor.pendingStateDirectory`) and for a stronger
    /// reason: that one decides *where* a file is written, this one decides whether the process talks to a
    /// paid endpoint at all. Two independent conditions must BOTH hold — a dedicated contract flag reads
    /// exactly `"1"`, and a closure has been installed. A shipped build satisfies neither: the batch and
    /// Vision-hybrid contracts are the only code that assigns this, and each runs under its own test flag.
    /// There is deliberately no other trigger — no `#if DEBUG`, no test-bundle sniffing.
    ///
    /// ⚠️ **Scope it exactly: this covers `data(for:policy:)`, not "the process cannot reach the network."**
    /// Every OCR / rotation / tagging / batch call goes through here, so it covers everything any paid path
    /// does. Two call sites deliberately do NOT: `KeyValidator` (the Settings "check my key" probes) and
    /// `Net/DriveClient`, both of which hold `URLSession.shared` directly. Neither is on a path this
    /// contract drives, but a future check that installs a stub and then expects *silence* should know that.
    /// Nothing here is a substitute for not pointing a check at a real endpoint.
    nonisolated(unsafe) static var testTransport: (@Sendable (URLRequest) async throws -> (Data, URLResponse))?

    /// Whether the flag permits the seam, from the raw environment value. Pure, so every fail-closed
    /// direction can be swept for $0 without mutating this process's environment. Exact match, not a
    /// truthiness test: `"true"`, `"0"` and `"1 "` are all somebody being approximate about whether a
    /// process spends money.
    nonisolated static func testTransportIsEnabled(flag: String?) -> Bool { flag == "1" }

    /// The Vision hybrid drives the real `LLMTextClient` through this same no-wire seam. Separate from the
    /// batch flag so running its small request-shape contract cannot accidentally run the whole batch suite.
    /// The W41 refusal-fallback contract (`OCRRefusalFallbackTestDriver.envKey`) and the W25 retry-backend
    /// contract (`RetryBackendTestDriver.envKey`) have their own flags for the same reason, as does the W41
    /// OpenRouter request contract (`OpenRouterTestDriver.envKey`) and the W41 cascade contract
    /// (`OCRCascadeTestDriver.envKey`) and the W41 page-kind contract (`OCRPageKindTestDriver.envKey`) and the W41
    /// local-model contract (`LocalModelsTestDriver.envKey`), and the W46 entity feature
    /// (`EntityFeatureTestDriver.envKey`), and the W47 item fields (`ItemFieldsTestDriver.envKey`).
    nonisolated static func visionHybridTestTransportIsEnabled(flag: String?) -> Bool { flag == "1" }

    /// The stand-in transport for THIS process, or nil when the wire is what a request takes. Resolved in
    /// one place and read once per request, so the flag and the closure can never be judged separately.
    ///
    /// The closure is tested FIRST on purpose. It costs a nil check, whereas
    /// `ProcessInfo.processInfo.environment` materializes a dictionary — and in production the answer is
    /// already decided by the nil, so a shipped build does no environment work per request. Which half is
    /// read first cannot weaken the gate: both must hold either way.
    nonisolated static var activeTestTransport: (@Sendable (URLRequest) async throws -> (Data, URLResponse))? {
#if DEBUG
        if PaidBatchUITestFixture.isActive { return PaidBatchUITestFixture.transport }
        if MoneyJourneyFixture.isActive { return MoneyJourneyFixture.transport }
        if MessageJourneyFixture.isActive { return { try MessageJourneyFixture.reply(to: $0) } }
        guard let stub = testTransport,
              (testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[OCRProcessor.batchResumeTestEnvKey])
               || visionHybridTestTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment["VISIONHYBRID_TEST"])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[OCRRefusalFallbackTestDriver.envKey])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[RetryBackendTestDriver.envKey])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[TextLayerTestDriver.envKey])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[OpenRouterTestDriver.envKey])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[OCRCascadeTestDriver.envKey])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[OCRPageKindTestDriver.envKey])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[LocalModelsTestDriver.envKey])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[InstitutionalComputeImportTestDriver.envKey])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[RotationRuleTestDriver.envKey])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[EntityFeatureTestDriver.envKey])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[DateRouteTestDriver.envKey])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[ItemFieldsTestDriver.envKey])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[TaggingFailureTestDriver.envKey])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[LiveCaptureTaggingFailureTestDriver.envKey])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[PageReaderTestDriver.envKey])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment[ProcessFilesTestDriver.meterEnvKey])
               || testTransportIsEnabled(
                flag: ProcessInfo.processInfo.environment["NETWORKSESSION_TEST"]))
        else { return nil }
        return stub
#else
        // W40.a5: the drivers that own these flags are compiled out of Release, so no stub is reachable.
        return nil
#endif
    }

    /// Internal so a check can assert the seam is dormant before it installs one and dormant again after.
    nonisolated static var testTransportIsActive: Bool { activeTestTransport != nil }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    struct PaidBatch: Sendable {
        let provider: LLMProvider
        let estimate: Double
        let count: Int
        let parseID: @Sendable (Data) -> String?
    }

    /// Perform a data request through the global limiter, retrying transient transport errors
    /// and rate-limit/overload responses with exponential backoff + jitter (honoring Retry-After).
    static func data(
        for request: URLRequest,
        policy: NetworkRetryPolicy,
        maxRetries: Int = 4,
        followRedirects: Bool = true,
        billing: PaidRequests.Billing? = nil,
        paidBatch: PaidBatch? = nil
    ) async throws -> (Data, URLResponse) {
        try await withRequestSlot(request) {
            let send: Transport
            if let stub = activeTestTransport { send = stub }
            else if followRedirects { send = { try await session(for: $0).data(for: $0) } }
            else { send = { try await session(for: $0).data(for: $0, delegate: NoRedirects()) } }
            let transport: Transport = { req in
                if req.httpMethod == "POST", !StageMetrics.managedRequest {
                    StageMetrics.current?.call(isLoopback(req.url) ? "local server" : "API")
                }
                return try await send(req)
            }
            guard let context = PaidRequests.context, request.httpMethod == "POST" else {
                return try await performWithRetry(request, policy: policy, maxRetries: maxRetries, transport: transport)
            }
            if let paidBatch {
                return try await performWithRetry(request, policy: policy, maxRetries: maxRetries, transport: { req in
                    let attempt = try await context.admit(provider: paidBatch.provider, estimate: paidBatch.estimate,
                                                          count: paidBatch.count)
                    let (data, response) = try await transport(req)
                    if let http = response as? HTTPURLResponse {
                        if (200..<300).contains(http.statusCode), let id = paidBatch.parseID(data) {
                            let jobID = id.trimmingCharacters(in: .whitespacesAndNewlines)
                            do {
                                try await context.store.linkPaidBatch(attemptID: attempt.id, provider: paidBatch.provider,
                                                                     jobID: jobID, runID: context.runID)
                            } catch {
                                // The provider's ID belongs in the run recovery record even if this write failed.
                                throw PaidRequests.BatchLinkFailure(attemptID: attempt.id, jobID: jobID)
                            }
                        } else if http.statusCode == 429
                                    || definiteBatchCreateRefusal(data: data, statusCode: http.statusCode) != nil {
                            await attempt.settle(.declined, amount: 0)
                        }
                    }
                    return (data, response)
                })
            }

            let json = PaidRequests.jsonObject(request.httpBody)
            var route = billing
            if route == nil { route = await PaidRequests.billing(for: request) }
            guard let route else {
                return try await performWithRetry(request, policy: policy, maxRetries: maxRetries, transport: transport)
            }
            let estimate = route.fallback ?? route.price?.estimate(forJSON: json)
            return try await performWithRetry(request, policy: policy, maxRetries: maxRetries, transport: { req in
                let attempt = try await context.admit(provider: route.provider, estimate: estimate)
                let (data, response) = try await transport(req)
                let (basis, amount) = PaidRequests.responseAmount(data: data, response: response, billing: route)
                await attempt.settle(basis, amount: amount)
                return (data, response)
            })
        }
    }

    /// Lines the no-wire seam has handed to `streamLines`' reader since the last reset, so a check can see that a
    /// stopped stream was not read to its end. Test-only; production never reads it.
    nonisolated(unsafe) static var testStreamLinesRead = 0

    /// W41.app-local-models-fu1: a streamed (server-sent events) response read line by line, through the global
    /// limiter. `onLine` returns false to stop: the request is cancelled at once, which closes the connection, and
    /// the result says it was stopped. Never retried, not even on a 429 as `data(for:)` would: the request is
    /// generation, and a local server has no rate limit to wait out. Under the no-wire seam the stub's whole body is
    /// split into lines, empty ones dropped as `AsyncBytes.lines` drops them.
    static func streamLines(
        for request: URLRequest,
        onLine: (String) -> Bool
    ) async throws -> (response: URLResponse, stopped: Bool) {
        try await withRequestSlot(request) {
            if !StageMetrics.managedRequest { StageMetrics.current?.call("local server") }
            var req = request
            req.setValue("close", forHTTPHeaderField: "Connection")
            var stopped = false
            let response: URLResponse
            if let stub = activeTestTransport {
                let data: Data
                (data, response) = try await stub(req)
                // Split on the byte, so a CRLF stream splits too (Swift reads "\r\n" as one Character).
                for line in data.split(separator: UInt8(ascii: "\n")) {
                    testStreamLinesRead += 1
                    var text = String(decoding: line, as: UTF8.self)
                    if text.hasSuffix("\r") { text.removeLast() }
                    if text.isEmpty { continue }
                    if !onLine(text) { stopped = true; break }
                }
            } else {
                let bytes: URLSession.AsyncBytes
                (bytes, response) = try await session(for: req).bytes(for: req)
                for try await line in bytes.lines where !onLine(line) {
                    stopped = true
                    bytes.task.cancel()
                    break
                }
            }
            return (response, stopped)
        }
    }

    private typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private typealias Sleeper = @Sendable (Double) async throws -> Void

    private static func performWithRetry(
        _ request: URLRequest,
        policy: NetworkRetryPolicy,
        maxRetries: Int,
        transport: Transport = { try await session(for: $0).data(for: $0) },
        sleeper: Sleeper = { try await Task.sleep(for: .seconds($0)) }
    ) async throws -> (Data, URLResponse) {
        var lastError: Error?
        var retryAfter: Double?

        for attempt in 0...maxRetries {
            if attempt > 0 {
                try await sleeper(backoffDelay(attempt: attempt, retryAfter: retryAfter))
                retryAfter = nil
            }
            guard !Task.isCancelled else { throw CancellationError() }

            do {
                // Add Connection: close to prevent the server from holding
                // keep-alive connections that go stale on cellular.
                var req = request
                req.setValue("close", forHTTPHeaderField: "Connection")
                let (data, response) = try await transport(req)

                // A 429 is an explicit rejection and can be retried for either policy. Ambiguous 5xx
                // responses are retried only for idempotent requests.
                if let http = response as? HTTPURLResponse, attempt < maxRetries {
                    let retryable = http.statusCode == 429
                        || (policy == .idempotent && idempotentRetryStatuses.contains(http.statusCode))
                    if retryable {
                        if http.statusCode == 429 { lastRateLimitedAt = Date() }
                        retryAfter = parseRetryAfter(http)
                        lastError = URLError(.badServerResponse)
                        continue
                    }
                }
                return (data, response)
            } catch {
                lastError = error
                let code = (error as NSError).code
                let retryableTransport = code == -1005 || code == -1001 || code == -1009
                if policy != .idempotent || !retryableTransport || attempt == maxRetries {
                    throw error
                }
            }
        }
        throw lastError ?? URLError(.badServerResponse)
    }

    /// Injected no-network seam used by `NetworkSessionTestDriver` to prove retry policy exactly.
    static func testPerformWithRetry(
        _ request: URLRequest,
        policy: NetworkRetryPolicy,
        maxRetries: Int,
        transport: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse)
    ) async throws -> (Data, URLResponse) {
        try await performWithRetry(
            request, policy: policy, maxRetries: maxRetries,
            transport: transport, sleeper: { _ in })
    }

    /// Exponential backoff (base 1.5s, doubling) with jitter, capped at 30s. If the server
    /// sent a `Retry-After` that's larger, honor it.
    private static func backoffDelay(attempt: Int, retryAfter: Double?) -> Double {
        let base = min(30.0, 1.5 * pow(2.0, Double(attempt - 1)))
        let jitter = Double.random(in: 0...0.5) * base
        let computed = base + jitter
        if let ra = retryAfter { return min(60.0, max(ra, computed)) }
        return computed
    }

    /// Parse a `Retry-After` header — either delta-seconds or an HTTP-date (RFC 7231). Some gateways
    /// send the date form; without this it was dropped and we retried sooner than the server asked.
    private static func parseRetryAfter(_ http: HTTPURLResponse) -> Double? {
        guard let value = http.value(forHTTPHeaderField: "Retry-After")?.trimmingCharacters(in: .whitespaces),
              !value.isEmpty else { return nil }
        if let seconds = Double(value) { return seconds }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: "GMT")
        fmt.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = fmt.date(from: value) { return max(0, date.timeIntervalSinceNow) }
        return nil
    }
}
