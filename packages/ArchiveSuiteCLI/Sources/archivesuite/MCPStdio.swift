import ArchiveSuiteOperations
import Darwin
import Foundation
import Logging
import MCP
import System

/// The SDK handles JSON-RPC and stdio delivery. Filter stdin before its unbounded line buffer,
/// and keep at most one request in flight so a prepared read stays locked through publication.
/// The slot and its lease belong to one request ID until that request's own reply is sent (S-144).
actor MCPStdio: Transport {
    let logger: Logger
    private let stdio: StdioTransport
    private let clientInput: FileHandle?
    private let inputFD: Int32
    private let protocolOutput: FileHandle
    private let input = Pipe()
    private let inputQueue = DispatchQueue(label: "archivesuite.mcp.stdin")
    private var stream: AsyncThrowingStream<Data, Error>?
    private var activeID: ID?
    private var activeTask: Task<Void, Never>?
    private var sentReply: CheckedContinuation<Void, Never>?
    private var requestDeadlineTask: Task<Void, Never>?
    private var cancelDeadlineTask: Task<Void, Never>?
    private var writing = false
    private var publishing = false
    private var waitingWriters: [CheckedContinuation<Void, Never>] = []
    private var prepared: ReadService.PreparedRead?
    private var imageResponse = false
    private var cancelled = false
    private var initialized = false
    private var stopped = false
    private let requestTimeout: Duration
    private let cancelTimeout: Duration

    init() throws {
        let fd = dup(STDOUT_FILENO)
        guard fd >= 0 else { throw ReadFailure.unavailable }
        clientInput = nil
        inputFD = STDIN_FILENO
        protocolOutput = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        requestTimeout = .seconds(30)
        cancelTimeout = .seconds(2)
        let discard = open("/dev/null", O_WRONLY | O_CLOEXEC)
        guard discard >= 0 else { throw ReadFailure.unavailable }
        defer { close(discard) }
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0, fcntl(fd, F_SETNOSIGPIPE, 1) == 0,
              dup2(discard, STDOUT_FILENO) >= 0 else { throw ReadFailure.unavailable }
        logger = Logger(label: "archivesuite.mcp", factory: { _ in SwiftLogNoOpLogHandler() })
        stdio = StdioTransport(
            input: FileDescriptor(rawValue: input.fileHandleForReading.fileDescriptor),
            output: FileDescriptor(rawValue: fd),
            logger: logger
        )
    }

    init(
        clientInput: FileHandle,
        clientOutput: FileHandle,
        requestTimeout: Duration = .seconds(30),
        cancelTimeout: Duration = .seconds(2)
    ) throws {
        let fd = clientOutput.fileDescriptor
        guard fcntl(fd, F_SETNOSIGPIPE, 1) == 0 else { throw ReadFailure.unavailable }
        self.clientInput = clientInput
        self.inputFD = clientInput.fileDescriptor
        self.protocolOutput = clientOutput
        self.requestTimeout = requestTimeout
        self.cancelTimeout = cancelTimeout
        logger = Logger(label: "archivesuite.mcp", factory: { _ in SwiftLogNoOpLogHandler() })
        stdio = StdioTransport(
            input: FileDescriptor(rawValue: input.fileHandleForReading.fileDescriptor),
            output: FileDescriptor(rawValue: fd),
            logger: logger
        )
    }

    func connect() async throws {
        try await stdio.connect()
        stream = await stdio.receive()
        Task { await pump() }
    }

    func disconnect() async {
        finish()
        await stdio.disconnect()
    }

    func receive() -> AsyncThrowingStream<Data, Error> {
        stream ?? .init { $0.finish() }
    }

    func requestID() throws -> ID {
        guard let activeID else { throw ReadFailure.unavailable }
        return activeID
    }

    func retainUntilSent(_ response: ReadService.PreparedRead, for id: ID, image: Bool = false) {
        guard activeID == id, !cancelled else { return }
        prepared = response
        imageResponse = image
    }

    func send(_ data: Data) async throws {
        let reply = try? JSONDecoder().decode(SDKReply.self, from: data)
        // Only the active request's own reply may publish, release its lease or admit the next request.
        guard let activeID, reply?.id == activeID else { return }
        defer { finishReply() }
        // Cancellation is advisory: suppress a reply not yet started, but finish one already being written.
        guard !cancelled else { return }
        publishing = true
        let limit = imageResponse ? Wire.imageWireLimit : Wire.textLimit
        do {
            if data.count >= limit {
                try await reject(activeID, code: -32603, failure: .tooLarge)
            } else if prepared == nil, reply?.error?.code == -32603 {
                // Typed SDK decoding errors can include inputs in their diagnostic text.
                try await reject(activeID, code: -32602, failure: .invalidRequest)
            } else {
                try await write(data)
            }
        } catch {
            finish()
            throw error
        }
    }

    private struct SDKReply: Decodable {
        let id: ID?
        let error: Failure?

        struct Failure: Decodable { let code: Int }
    }

    private func finishReply() {
        cancelDeadlineTask?.cancel()
        cancelDeadlineTask = nil
        requestDeadlineTask?.cancel()
        requestDeadlineTask = nil
        prepared = nil
        imageResponse = false
        publishing = false
        cancelled = false
        activeID = nil
        resumeWaiter()
    }

    private func resumeWaiter() {
        let reply = sentReply
        sentReply = nil
        reply?.resume()
    }

    private func finish() {
        stopped = true
        activeTask?.cancel()
        activeTask = nil
        finishReply()
        try? input.fileHandleForWriting.close()
    }

    /// Replies and rejections share one output: a write that suspends mid-message holds it until done (S-259).
    private func write(_ data: Data) async throws {
        if writing {
            await withCheckedContinuation { waitingWriters.append($0) }
        }
        writing = true
        defer {
            if waitingWriters.isEmpty {
                writing = false
            } else {
                waitingWriters.removeFirst().resume()
            }
        }
        // A client that stops reading must not hold the cross-process policy lock indefinitely.
        let deadline = DispatchWorkItem { _exit(EXIT_FAILURE) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: deadline)
        defer { deadline.cancel() }
        try await stdio.send(data)
    }

    private func reject(_ id: ID?, code: Int, failure: ReadFailure) async throws {
        try await write(Wire.encode(Rejection(id: id, error: .init(code: code, message: failure.message,
                                                                   data: failure.rawValue))))
    }

    private struct Rejection: Encodable {
        let jsonrpc = "2.0"
        let id: ID?
        let error: Failure

        struct Failure: Encodable {
            let code: Int
            let message: String
            let data: String
        }

        enum CodingKeys: CodingKey { case jsonrpc, id, error }

        func encode(to encoder: Encoder) throws {
            var output = encoder.container(keyedBy: CodingKeys.self)
            try output.encode(jsonrpc, forKey: .jsonrpc)
            try output.encode(id, forKey: .id)
            try output.encode(error, forKey: .error)
        }
    }

    private struct Frame: Codable {
        let jsonrpc: String
        let method: String
        let id: ID?
        let params: [String: Value]

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            jsonrpc = try fields.decode(String.self, forKey: .jsonrpc)
            method = try fields.decode(String.self, forKey: .method)
            if fields.contains(.id) {
                id = try fields.decode(ID.self, forKey: .id)
            } else {
                id = nil
            }
            params = try fields.decodeIfPresent([String: Value].self, forKey: .params) ?? [:]
        }
    }

    private static let dataMethods: Set<String> = [
        ListTools.name, CallTool.name, ListResources.name, ListResourceTemplates.name,
        ReadResource.name, ListPrompts.name, GetPrompt.name,
    ]

    private func forward(_ frame: Frame) async throws {
        let data = try Wire.encode(frame) + Data([10])
        let writer = input.fileHandleForWriting
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            inputQueue.async { reply.resume(with: Result { try writer.write(contentsOf: data) }) }
        }
    }

    private static let cancelledMethod = "notifications/cancelled"

    private static func cancelledRequestID(from params: [String: Value]) -> ID? {
        switch params["requestId"] {
        case .string(let value): return .string(value)
        case .int(let value): return .number(value)
        default: return nil
        }
    }

    private func handle(_ data: Data) async throws {
        guard let frame = try? JSONDecoder().decode(Frame.self, from: data), frame.jsonrpc == "2.0",
              try Wire.encode(frame.id).count <= 512 else {
            try await reject(nil, code: -32600, failure: .invalidRequest)
            return
        }
        guard let id = frame.id else {
            if frame.method == Self.cancelledMethod {
                // Suppress a reply not yet started, and bound how long an unresponsive handler can hold the slot (S-273).
                if let target = Self.cancelledRequestID(from: frame.params), target == activeID {
                    cancelled = true
                    scheduleCancellationRelease(for: target)
                }
                return
            }
            if frame.method == InitializedNotification.name {
                if let prior = activeTask { await prior.value }
                if initialized { try await forward(frame) }
            }
            return
        }
        switch frame.method {
        case Initialize.name where !initialized:
            guard (try? JSONDecoder().decode(Initialize.Parameters.self, from: Wire.encode(frame.params))) != nil else {
                try await reject(id, code: -32602, failure: .invalidRequest)
                return
            }
        case Ping.name:
            break
        case _ where initialized && Self.dataMethods.contains(frame.method):
            break
        default:
            try await reject(id, code: initialized ? -32601 : -32600, failure: .invalidRequest)
            return
        }

        if let prior = activeTask {
            await prior.value
        }
        guard !stopped else { return }
        if frame.method == Initialize.name { initialized = true }
        activeID = id
        try await forward(frame)
        if activeID == id {
            scheduleRequestDeadline(for: id)
            activeTask = Task { [weak self] in
                guard let self else { return }
                await self.waitForReply(id: id)
            }
        }
    }

    private func scheduleRequestDeadline(for id: ID) {
        requestDeadlineTask?.cancel()
        let timeout = requestTimeout
        requestDeadlineTask = Task { [weak self] in
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            guard let self else { return }
            await self.releaseAbandonedRequest(id: id, sendError: true)
        }
    }

    private func scheduleCancellationRelease(for id: ID) {
        guard !publishing, cancelDeadlineTask == nil else { return }
        let timeout = cancelTimeout
        cancelDeadlineTask = Task { [weak self] in
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            guard let self else { return }
            await self.releaseAbandonedRequest(id: id, sendError: false)
        }
    }

    private func releaseAbandonedRequest(id: ID, sendError: Bool) async {
        guard activeID == id, !publishing else { return }
        let shouldReject = sendError && !cancelled
        cancelDeadlineTask?.cancel()
        cancelDeadlineTask = nil
        requestDeadlineTask?.cancel()
        requestDeadlineTask = nil
        prepared = nil
        imageResponse = false
        cancelled = false
        activeID = nil
        if shouldReject {
            try? await reject(id, code: -32603, failure: .unavailable)
        }
        resumeWaiter()
    }

    private func waitForReply(id: ID) async {
        guard activeID == id, !Task.isCancelled else { return }
        await withCheckedContinuation { continuation in
            if activeID != id || Task.isCancelled {
                continuation.resume()
            } else {
                sentReply = continuation
            }
        }
    }

    private func finishReplyIfActive(id: ID) {
        if activeID == id { finishReply() }
    }

    private func pump() async {
        defer { finish() }
        do {
            var line = Data()
            var oversized = false
            while !stopped {
                let fd = inputFD
                let chunk = try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Data, Error>) in
                    inputQueue.async {
                        reply.resume(with: Result { try Self.readChunk(from: fd) })
                    }
                }
                guard !chunk.isEmpty else { return }
                var start = chunk.startIndex
                while !stopped && start < chunk.endIndex {
                    let newline = chunk[start...].firstIndex(of: 10)
                    let end = newline ?? chunk.endIndex
                    if line.count + (end - start) > Wire.requestLimit {
                        oversized = true
                        line.removeAll(keepingCapacity: true)
                    }
                    if !oversized { line.append(chunk[start..<end]) }
                    guard let newline else { break }
                    if oversized {
                        try await reject(nil, code: -32600, failure: .tooLarge)
                    } else if !line.isEmpty {
                        try await handle(line)
                    }
                    line.removeAll(keepingCapacity: true)
                    oversized = false
                    start = newline + 1
                }
            }
        } catch {
            try? FileHandle.standardError.write(contentsOf: Data("Archive Suite MCP stdio error.\n".utf8))
        }
    }

    private static func readChunk(from fd: Int32) throws -> Data {
        var buffer = [UInt8](repeating: 0, count: 4096)
        var count: Int
        repeat {
            count = Darwin.read(fd, &buffer, buffer.count)
        } while count < 0 && errno == EINTR
        guard count >= 0 else { throw ReadFailure.unavailable }
        return Data(buffer.prefix(count))
    }
}
