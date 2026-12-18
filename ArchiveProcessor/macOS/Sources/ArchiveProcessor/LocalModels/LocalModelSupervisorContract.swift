#if DEBUG // a test contract, compiled out of Release
import ArchiveCore
import CoreGraphics
import Foundation
import ImageIO
import os
import ProcessorCore
import UniformTypeIdentifiers

/// W49.proc-local-model-supervisor — the supervisor's arbitration, run by `LocalModelsTestDriver`
/// (`scripts/test-local-models.sh`). A stand-in worker on the system Python plays each model: it serves the same
/// protocol as `LocalModelWorker.py`, loads nothing, and takes a second to exit when stopped, so a supervisor that did
/// not wait for the exit would start the next worker beside it. Each worker reports how many others were alive when it
/// started. Loopback only, no model weights, no outside network, $0, never the corpus.
@MainActor
enum LocalModelSupervisorContract {
    /// Also the stand-in for `ManagedLocalOCRContract`: `download` writes a megabyte of weights in four steps (and fails
    /// for the repo `model-fail`), and `/v1/chat/completions` answers as the real worker's does, recording each request's
    /// options in `chat.jsonl`. A prompt holding LOOP streams a reply that repeats itself until the client closes it
    /// (recorded as `cut`), unless the request carries a repetition penalty.
    static let stub = #"""
    import json, os, signal, sys, threading, time
    from http.server import BaseHTTPRequestHandler, HTTPServer
    if sys.argv[-1] == "download":
        repo = os.environ["ARCHIVE_MODEL_REPO"]
        blobs = os.path.join(os.environ["HF_HOME"], "hub", "models--" + repo.replace("/", "--"), "blobs")
        os.makedirs(blobs, exist_ok=True)
        for i in range(4):
            with open(os.path.join(blobs, "part%d" % i), "wb") as f:
                f.write(b"x" * 250000)
            time.sleep(0.5)
        sys.exit(1 if repo == "model-fail" else 0)
    alive = os.path.join(os.environ["HOME"], "alive")
    os.makedirs(alive, exist_ok=True)
    others = len(os.listdir(alive))
    mine = os.path.join(alive, str(os.getpid()))
    open(mine, "w").close()
    def leave(*_):
        time.sleep(1)
        os.remove(mine)
        os._exit(0)
    signal.signal(signal.SIGTERM, leave)
    def watch():
        sys.stdin.buffer.read(1)
        leave()
    threading.Thread(target=watch, daemon=True).start()
    secret = os.environ.pop("ARCHIVE_MODEL_SECRET")
    class H(BaseHTTPRequestHandler):
        def do_POST(self):
            if self.headers.get("Authorization") != secret:
                self.send_error(403); return
            data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            if self.path == "/v1/chat/completions":
                self.chat(data)
                return
            if data["prompt"] == "SLOW":
                time.sleep(2)
            if data["prompt"] == "HOLD":
                hold = os.path.join(os.environ["HOME"], "hold-start")
                open(hold, "w").close()
                deadline = time.monotonic() + 12
                while not os.path.exists(hold + ".release") and time.monotonic() < deadline:
                    time.sleep(0.01)
                os.remove(hold)
            text = "%s %d %d %d" % (os.environ["ARCHIVE_MODEL_REPO"], os.getpid(), others, data["max_tokens"])
            if data["prompt"] == "HF_HOME":
                text = os.environ["HF_HOME"]
            if (os.environ["ARCHIVE_MODEL_REPO"] == "mlx-community/Qwen3-VL-8B-Instruct-4bit"
                    and data["prompt"].startswith("This photo was taken in an archive reading room.")):
                with open(os.path.join(os.environ["HOME"], "qwen-label-reads"), "a") as f:
                    f.write("read\n")
                text = json.dumps({"container": "Carton 007B", "collection_number": "discard this"})
            body = json.dumps({"text": text}).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        def chat(self, data):
            parts = [p for m in data["messages"] for p in (m["content"] if isinstance(m["content"], list) else [{"type": "text", "text": m["content"]}])]
            prompt = " ".join(p.get("text", "") for p in parts if p["type"] == "text")
            images = sum(1 for p in parts if p["type"] == "image_url")
            options = {k: data.get(k) for k in ("max_tokens", "temperature", "enable_thinking", "stream", "repetition_penalty")}
            options["images"] = images
            options["pid"] = os.getpid()
            options["others"] = others
            log = os.path.join(os.environ["HOME"], "chat.jsonl")
            with open(log, "a") as f:
                f.write(json.dumps(options) + "\n")
            looping = "LOOP" in prompt and data.get("repetition_penalty") is None
            content = "Dear Sir, the stub read this page." if images else "STUB TEXT ANSWER"
            if prompt.startswith("You are a metadata tagging assistant"):
                content = json.dumps({"subject_tags": ["Public Finance", "Taxation"], "format": "memo"})
            if prompt.startswith("You are labelling catalogue fields"):
                content = json.dumps({"kind": "newsletter", "title": str(images), "publication_date": "1967"})
            if data.get("model") == "charlesapetersen/archive-suite-seg-qwen3.5-2b-8bit":
                assert data["model"] == os.environ["ARCHIVE_MODEL_REPO"]
                assert len(os.environ["ARCHIVE_MODEL_REVISION"]) == 40
                assert images == 3 and data["max_tokens"] == 3000 and data["enable_thinking"] is False
                content = json.dumps({
                    "pages": [{"page": n, "kind": "document"} for n in (1, 2, 3)],
                    "boundaries": [{"between": [n, n + 1], "decision": "continue", "confidence": 0.99,
                                    "cue": "fixture"} for n in (1, 2)]
                })
            if data.get("stream") is not True:
                body = json.dumps({"choices": [{"index": 0, "finish_reason": "stop", "message": {"content": content}}]}).encode()
                self.send_response(200)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            def event(payload):
                self.wfile.write(b"data: " + json.dumps(payload).encode() + b"\n\n")
                self.wfile.flush()
            try:
                if looping:
                    for _ in range(4000):
                        event({"choices": [{"index": 0, "delta": {"content": "The cat sat. "}}]})
                        time.sleep(0.002)
                else:
                    event({"choices": [{"index": 0, "delta": {"content": content}}]})
                event({"choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}]})
                self.wfile.write(b"data: [DONE]\n\n")
                self.wfile.flush()
            except (BrokenPipeError, ConnectionResetError):
                with open(log, "a") as f:
                    f.write(json.dumps({"cut": True}) + "\n")
        def log_message(self, *_):
            pass
    server = HTTPServer(("127.0.0.1", 0), H)
    print("ARCHIVE_MODEL_PORT %d" % server.server_port, flush=True)
    server.serve_forever()
    """#

    /// Optional physical-Mac proof, run under the heavy lock with an already populated scratch runtime: the label
    /// reader's reply through a supervisor on that runtime, and the worker's peak memory in bytes.
    static func realRead(jpeg: Data, scratch: URL) async -> (text: String, peakBytes: UInt64)? {
        let root = scratch.resolvingSymlinksInPath()
        guard KeychainHelper.isHeadlessTestMode, ManagedGemma.supported,
              ["/tmp", "/private/tmp"].contains(root.deletingLastPathComponent().path),
              root.lastPathComponent.hasPrefix("w49-gemma-runtime.") else { return nil }
        let supervisor = LocalModelSupervisor.forTest(root: root)
        let text = try? await supervisor.read(ManagedGemma.model, image: jpeg,
                                              prompt: ContainerLabelReader.localModelPrompt,
                                              maxTokens: ContainerLabelGemma.maxTokens, timeout: ContainerLabelGemma.timeout)
        supervisor.stopAll()
        return text.map { ($0, supervisor.lastPeakBytes) }
    }

    private struct Reply { let repo: String; let pid: Int; let others: Int; let maxTokens: Int }

    private static func parse(_ text: String?) -> Reply? {
        guard let parts = text?.split(separator: " "), parts.count == 4,
              let pid = Int(parts[1]), let others = Int(parts[2]), let cap = Int(parts[3]) else { return nil }
        return Reply(repo: String(parts[0]), pid: pid, others: others, maxTokens: cap)
    }

    /// Each check's name, whether it held, and what was seen.
    static func run() async -> [(String, Bool, String)] {
        var out: [(String, Bool, String)] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { out.append(("S " + name, ok, detail)) }
        let python = URL(fileURLWithPath: "/usr/bin/python3")
        guard FileManager.default.isExecutableFile(atPath: python.path) else {
            check("a system Python for the stand-in worker", false)
            return out
        }
        let root = FileManager.default.temporaryDirectory.appending(path: "w49-supervisor-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appending(path: "stub.py")
        try? Data(stub.utf8).write(to: script)
        let s = LocalModelSupervisor.forTest(root: root, interpreter: python, script: script)
        defer { s.stopAll() }
        let a = LocalModelSupervisor.Model(name: "A", repo: "model-a", revision: "1", peakGB: 8, downloadGB: 1)
        let b = LocalModelSupervisor.Model(name: "B", repo: "model-b", revision: "1", peakGB: 8, downloadGB: 1)
        let huge = LocalModelSupervisor.Model(name: "Huge", repo: "model-huge", revision: "1", peakGB: 12, downloadGB: 1)
        func read(_ m: LocalModelSupervisor.Model, _ prompt: String = "p", proceed: @escaping () -> Bool = { true })
            async -> Result<Reply?, Error> {
            do { return .success(parse(try await s.read(m, image: Data([1]), prompt: prompt, maxTokens: 640,
                                                          timeout: 20, proceed: proceed))) }
            catch { return .failure(error) }
        }
        func isStopped(_ r: Result<Reply?, Error>) -> Bool {
            if case .failure(let e) = r { e as? LocalModelSupervisor.Failure == .stopped } else { false }
        }
        func reply(_ r: Result<Reply?, Error>) -> Reply? { if case .success(let v) = r { v } else { nil } }

        // 1. A model loads on its first read and stays for the next; the request carries its token cap.
        let a1 = reply(await read(a))
        let a2 = reply(await read(a))
        check("1 the first read loads the model and answers", a1?.repo == "model-a" && a1?.maxTokens == 640, "\(String(describing: a1))")
        check("1 a second read reuses the loaded worker", a1 != nil && a1?.pid == a2?.pid, "\(String(describing: a2))")

        // 2. Another model: the first is stopped and has exited before the second starts.
        let b1 = reply(await read(b))
        check("2 a read for another model loads it", b1?.repo == "model-b" && b1?.pid != a1?.pid, "\(String(describing: b1))")
        check("2 no worker was alive when the other model started", b1?.others == 0, "\(String(describing: b1))")
        let order = s.events.filter { $0.hasPrefix("load") || $0.hasPrefix("unload") }
        check("2 load A, unload A, load B, in that order", order == ["load A", "unload A", "load B"], "\(order)")
        check("2 the stopped worker's peak memory was read", s.lastPeakBytes > 0, "\(s.lastPeakBytes)")

        // 3. A model over the memory ceiling is refused, and the loaded one is not stopped for it.
        let refused = await read(huge)
        if case .failure(let e) = refused { check("3 a model over 10 GB is refused", e as? LocalModelSupervisor.Failure == .tooLarge, "\(e)") }
        else { check("3 a model over 10 GB is refused", false, "it read") }
        check("3 the loaded model stays", s.residentModel == b, "\(String(describing: s.residentModel))")

        // 4. A stage keeps its model: a read for another model waits until the stage ends, and none alternates.
        var waited: Task<Result<Reply?, Error>, Never>?
        var duringStage: [Reply?] = []
        var otherDoneDuringStage = false
        _ = try? await s.withStage(a) {
            duringStage.append(reply(await read(a)))
            waited = Task { await read(b) }
            try? await Task.sleep(for: .milliseconds(400))
            duringStage.append(reply(await read(a)))
            otherDoneDuringStage = s.events.contains("load B") && s.events.lastIndex(of: "load B")! > s.events.lastIndex(of: "stage A")!
        }
        let afterStage = reply(await waited!.value)
        check("4 the stage's reads use one loaded worker", duringStage.count == 2 && duringStage[0] != nil
              && duringStage[0]?.pid == duringStage[1]?.pid, "\(duringStage)")
        check("4 the other model waits for the stage to end", !otherDoneDuringStage, "\(s.events)")
        check("4 then it loads, alone", afterStage?.repo == "model-b" && afterStage?.others == 0, "\(String(describing: afterStage))")

        // 5. Keep-alive: short with no Live Capture, longer during one, short again after it.
        s.keepAliveIdle = .milliseconds(300)
        s.keepAliveLiveCapture = .seconds(3)
        _ = await read(b)
        try? await Task.sleep(for: .milliseconds(900))
        check("5 an idle model is stopped after the short keep-alive", s.residentModel == nil, "\(String(describing: s.residentModel))")
        let capture = NSObject()
        s.liveCaptureBegan(capture)
        _ = await read(b)
        try? await Task.sleep(for: .milliseconds(900))
        check("5 during Live Capture it stays loaded", s.residentModel == b, "\(String(describing: s.residentModel))")
        s.liveCaptureEnded(capture)
        try? await Task.sleep(for: .milliseconds(900))
        check("5 after Live Capture ends it is stopped on the short keep-alive", s.residentModel == nil,
              "\(String(describing: s.residentModel))")

        // 6. Memory pressure stops an idle model at once; a warning leaves a stage's model alone.
        s.keepAliveIdle = .seconds(30)
        _ = await read(a)
        s.simulateMemoryPressure(critical: false)
        check("6 a memory warning stops an idle model", s.residentModel == nil, "\(String(describing: s.residentModel))")
        _ = try? await s.withStage(a) {
            _ = await read(a)
            s.simulateMemoryPressure(critical: false)
            check("6 a warning leaves a stage's model loaded", s.residentModel == a, "\(String(describing: s.residentModel))")
            s.simulateMemoryPressure(critical: true)
            check("6 critical pressure stops it", s.residentModel == nil, "\(String(describing: s.residentModel))")
        }

        // 7. A waiter that is cancelled leaves at once; a read in flight when everything stops fails as stopped.
        _ = try? await s.withStage(a) {
            let cancelled = Task { await read(b) }
            try? await Task.sleep(for: .milliseconds(200))
            cancelled.cancel()
            let r = await cancelled.value
            if case .failure(let e) = r { check("7 a cancelled waiter leaves", e is CancellationError, "\(e)") }
            else { check("7 a cancelled waiter leaves", false, "it read during the stage") }
        }
        let slow = Task { await read(a, "SLOW") }
        try? await Task.sleep(for: .milliseconds(700))
        s.stopAll()
        let stopped = await slow.value
        if case .failure(let e) = stopped { check("7 a read in flight at stop fails as stopped", e as? LocalModelSupervisor.Failure == .stopped, "\(e)") }
        else { check("7 a read in flight at stop fails as stopped", false, "it answered") }
        check("7 nothing is loaded after a stop", s.residentModel == nil)
        let restarted = reply(await read(a))
        check("7 a read after the stop loads again, alone", restarted?.others == 0, "\(String(describing: restarted))")

        // 8. A reader turned off while its reads wait: they stop without loading it; and a caller that no longer wants
        //    the read once it has its turn loads nothing.
        if let pair = try? await s.withStage(a, {
            _ = await read(a)
            let waiting = Task { await read(b) }
            try? await Task.sleep(for: .milliseconds(200))
            s.evict(b)
            let loadsBefore = s.events.filter { $0 == "load B" }.count
            return (waiting, loadsBefore)
        }) {
            let r = await pair.0.value
            check("8 a read waiting for a model turned off stops", isStopped(r), "\(r)")
            check("8 and loads nothing", s.events.filter { $0 == "load B" }.count == pair.1, "\(s.events.suffix(4))")
        }
        var wantedNow = true
        if let waiting = try? await s.withStage(a, {
            _ = await read(a)
            let waiting = Task { await read(b, proceed: { wantedNow }) }
            try? await Task.sleep(for: .milliseconds(200))
            wantedNow = false
            return waiting
        }) {
            let r = await waiting.value
            check("8 a read its caller no longer wants after the wait stops", isStopped(r), "\(r)")
            check("8 and the loaded model stays", s.residentModel == a, "\(String(describing: s.residentModel))")
        }

        // 9. A stage that reads nothing (its pages went to a server outside the app) leaves a loaded model to its
        //    keep-alive; a stage that has read keeps it.
        s.keepAliveIdle = .milliseconds(300)
        _ = await read(b)
        _ = try? await s.withStage(a) {
            try? await Task.sleep(for: .milliseconds(900))
            check("9 a stage that reads nothing does not keep another model", s.residentModel == nil,
                  "\(String(describing: s.residentModel))")
            _ = await read(a)
            try? await Task.sleep(for: .milliseconds(900))
            check("9 a stage that has read keeps its model past the keep-alive", s.residentModel == a,
                  "\(String(describing: s.residentModel))")
        }

        // 10. Pressure that comes during a read is acted on when the read ends.
        s.keepAliveIdle = .seconds(30)
        let busyRead = Task { await read(a, "SLOW") }
        try? await Task.sleep(for: .milliseconds(500))
        s.simulateMemoryPressure(critical: true)
        let loadedDuring = s.residentModel == a
        _ = await busyRead.value
        check("10 pressure during a read leaves it to finish", loadedDuring)
        check("10 and stops the model when it does", s.residentModel == nil, "\(String(describing: s.residentModel))")

        // 11. S-059 (W49.proc-s059-verify): an external large-memory process (HandPlacer) evicts any resident
        //     Live Capture MLX worker before starting and blocks new MLX loads until placement finishes.
        let aliveDir = root.appending(path: "alive")
        let liveOwner = NSObject()
        s.keepAliveLiveCapture = .seconds(300)
        s.liveCaptureBegan(liveOwner)
        defer { s.liveCaptureEnded(liveOwner) }
        _ = await read(a)
        check("11 precondition: Live Capture keeps model A resident", s.residentModel == a, "\(String(describing: s.residentModel))")

        let entered = DispatchSemaphore(value: 0)
        let queuedB = DispatchSemaphore(value: 0)
        let competingB = Task { () -> Result<Reply?, Error> in
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().async {
                    entered.wait()
                    cont.resume()
                }
            }
            let pending = Task { await read(b) }
            try? await Task.sleep(for: .milliseconds(150))
            queuedB.signal()
            return await pending.value
        }
        let externalObservation: (aliveAtStart: Int, aliveAtEnd: Int) = await PDFGenerator.runWorker {
            do {
                return try LocalModelSupervisor.runExternalModelSync(named: "hand-placer", supervisor: s) { _ in
                    let startCount = ((try? FileManager.default.contentsOfDirectory(atPath: aliveDir.path)) ?? []).count
                    entered.signal()
                    _ = queuedB.wait(timeout: .now() + .seconds(5))
                    let endCount = ((try? FileManager.default.contentsOfDirectory(atPath: aliveDir.path)) ?? []).count
                    return (startCount, endCount)
                }
            } catch {
                entered.signal()
                return (-1, -1)
            }
        }
        let afterExternalB = reply(await competingB.value)
        check("11 external model waits for resident Live Capture worker to exit before starting",
              externalObservation.aliveAtStart == 0 && externalObservation.aliveAtEnd == 0,
              "\(externalObservation)")
        check("11 competing MLX model loads alone only after external model finishes",
              afterExternalB?.repo == "model-b" && afterExternalB?.others == 0, "\(String(describing: afterExternalB))")
        let tail = s.events.suffix(6)
        let unloadIdx = tail.firstIndex(of: "unload A")
        let extStartIdx = tail.firstIndex(of: "external hand-placer")
        let extEndIdx = tail.firstIndex(of: "external end hand-placer")
        let loadBIdx = tail.firstIndex(of: "load B")
        check("11 supervisor order: unload A -> external -> external end -> load B",
              unloadIdx != nil && extStartIdx != nil && extEndIdx != nil && loadBIdx != nil
                && unloadIdx! < extStartIdx! && extStartIdx! < extEndIdx! && extEndIdx! < loadBIdx!,
              "\(Array(tail))")

        // 11b. End-to-end through PDFGenerator.generateOutput with a fake HandPlacer while model B is resident.
        let fm = FileManager.default
        let handsHome = root.appending(path: "hands-home")
        let handsBin = handsHome.appending(path: "Hands/bin")
        let handsModels = handsHome.appending(path: "Hands/models")
        let fakePy = handsBin.appending(path: "python3")
        let fakeScript = root.appending(path: "fake-place-hands.py")
        let seenAlive = root.appending(path: "hands-saw-alive.txt")
        let sampleJPG = root.appending(path: "hand.jpg")
        let outPDF = root.appending(path: "hand.pdf")
        do {
            try fm.createDirectory(at: handsBin, withIntermediateDirectories: true)
            try fm.createDirectory(at: handsModels, withIntermediateDirectories: true)
            try Data("m".utf8).write(to: handsModels.appending(path: "McCATMuS_nfd_nofix_V1.mlmodel"))
            try Data("# stub\n".utf8).write(to: fakeScript)
            let sh = """
            #!/bin/sh
            n=$(ls -A "\(aliveDir.path)" 2>/dev/null | wc -l | tr -d ' ')
            echo "$n" > "\(seenAlive.path)"
            cat > "$5" <<'JSON'
            {"lines":[{"text":"Dear Sir","box":[0.1,0.1,0.5,0.1]}],"confidence":0.95,"span":1,"detected":1,"reading_lines":1,"peak_rss":0}
            JSON
            """
            try Data(sh.utf8).write(to: fakePy)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakePy.path)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            if let ctx = CGContext(data: nil, width: 200, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
               let cg = ctx.makeImage(),
               let dest = CGImageDestinationCreateWithURL(sampleJPG as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, cg, nil)
                CGImageDestinationFinalize(dest)
            }
            let savedHome = ProcessInfo.processInfo.environment["VISIONOCR_MODEL_HOME"]
            let savedScript = ProcessInfo.processInfo.environment["VISIONOCR_HANDS_SCRIPT"]
            setenv("VISIONOCR_MODEL_HOME", handsHome.path, 1)
            setenv("VISIONOCR_HANDS_SCRIPT", fakeScript.path, 1)
            let savedOverride = LocalModelSupervisor.testOverride
            LocalModelSupervisor.testOverride = s
            defer {
                LocalModelSupervisor.testOverride = savedOverride
                if let savedHome { setenv("VISIONOCR_MODEL_HOME", savedHome, 1) } else { unsetenv("VISIONOCR_MODEL_HOME") }
                if let savedScript { setenv("VISIONOCR_HANDS_SCRIPT", savedScript, 1) } else { unsetenv("VISIONOCR_HANDS_SCRIPT") }
            }
            check("11b precondition: model B is resident before PDFGenerator hand placement",
                  s.residentModel == b, "\(String(describing: s.residentModel))")
            let result = OCRResult(text: "Dear Sir", classification: .documentStart, errorMessage: nil, errorCode: nil)
            let output: PDFGenerator.Output? = await PDFGenerator.runWorker {
                try? PDFGenerator().generateOutput(
                    imageURL: sampleJPG, result: result, model: LLMModel.appleVisionModels[0], outputURL: outPDF,
                    pageKind: .handwritten, textLayer: PDFGenerator.TextLayerOptions(placeHandOnImage: true))
            }
            let aliveSeen = (try? String(contentsOf: seenAlive, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
            check("11b PDFGenerator evicts resident MLX worker before launching HandPlacer",
                  aliveSeen == "0" && s.residentModel == nil && output?.layer.route == .handBllaCtc,
                  "aliveSeen=\(aliveSeen ?? "nil") resident=\(String(describing: s.residentModel)) route=\(String(describing: output?.layer.route))")
        } catch {
            check("11b PDFGenerator hand placement fixture", false, error.localizedDescription)
        }
        out += await externalRequests(supervisor: s, model: a, root: root, photo: sampleJPG, python: python)
        do {
            try await externalStorage(scratch: root, script: script, python: python, model: a, check: check)
        } catch { check("12 external storage fixture", false, "\(error)") }
        if let jpeg = try? Data(contentsOf: sampleJPG) {
            do {
                let runtime = root.appending(path: "Segmenter")
                let uv = runtime.appending(path: "uv-aarch64-apple-darwin/uv")
                try FileManager.default.createDirectory(at: uv.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("#!/bin/sh\nexit 0\n".utf8).write(to: uv)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: uv.path)
                let test = LocalModelSupervisor.forTest(root: runtime, interpreter: python, script: script)
                try await managedSegmenter(test, jpeg: jpeg, check: check)
                if let path = ProcessInfo.processInfo.environment["LOCALMODELS_SCRATCH_SEG_ROOT"] {
                    let scratch = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
                    guard KeychainHelper.isHeadlessTestMode,
                          ["/tmp", "/private/tmp"].contains(scratch.deletingLastPathComponent().path),
                          scratch.lastPathComponent.hasPrefix("w50-seg-NoBackup."),
                          try FileManager.default.contentsOfDirectory(atPath: scratch.path).isEmpty else {
                        check("13 real segmenter needs an empty scratch directory", false, scratch.path)
                        return out
                    }
                    try await managedSegmenter(.forTest(root: scratch), jpeg: jpeg, check: check)
                    check("13 real pinned segmenter installed and answered", true, "")
                }
            } catch { check("13 managed segmenter", false, "\(error)") }
        } else { check("13 synthetic image for managed segmenter", false, "") }
        await verifyS320Batch(scratch: root, script: script, python: python, photo: sampleJPG, check: check)
        return out
    }

    /// W49.proc-s320-verify — failing-first verification for S-320, S-331, S-332, S-333.
    private static func verifyS320Batch(scratch: URL, script: URL, python: URL, photo: URL,
                                        check: (String, Bool, String) -> Void) async {
        let fm = FileManager.default
        let base = scratch.appending(path: "s320-batch")
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)

        let fastStub = stub
            .replacingOccurrences(of: "time.sleep(1)\n        os.remove(mine)", with: "os.remove(mine)")
            .replacingOccurrences(of: "time.sleep(0.5)", with: "pass")
        let fastScript = base.appending(path: "fast-stub.py")
        try? Data(fastStub.utf8).write(to: fastScript)

        // S-320: every download entry point checks free space, and unreadable volume capacity fails rather than passes.
        let s320Root = base.appending(path: "s320")
        let s320UV = s320Root.appending(path: "uv-aarch64-apple-darwin/uv")
        try? fm.createDirectory(at: s320UV.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("#!/bin/sh\nexit 0\n".utf8).write(to: s320UV)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: s320UV.path)
        let s320Sup = LocalModelSupervisor.forTest(root: s320Root, interpreter: python, script: fastScript)
        defer { s320Sup.stopAll() }
        let hugeDisk = LocalModelSupervisor.Model(name: "Petabyte", repo: "org/petabyte", revision: "1",
                                                  peakGB: 8, downloadGB: 1_000_000)
        var s320Refused = false
        do {
            try await s320Sup.install(hugeDisk) { _ in }
        } catch LocalModelSupervisor.Failure.insufficientSpace {
            s320Refused = !s320Sup.isInstalled(hugeDisk)
        } catch {
            s320Refused = false
        }
        check("14 S-320 supervisor.install refuses a model exceeding available disk space",
              s320Refused, "installed=\(s320Sup.isInstalled(hugeDisk))")
        s320Sup.availableBytesOverride = { _ in nil }
        let smallModel = LocalModelSupervisor.Model(name: "Small320", repo: "org/small320", revision: "1",
                                                    peakGB: 8, downloadGB: 0.01)
        var nilRefused = false
        do {
            try await s320Sup.install(smallModel) { _ in }
        } catch LocalModelSupervisor.Failure.insufficientSpace(let msg) {
            nilRefused = msg.contains("Couldn’t check free space") && !s320Sup.isInstalled(smallModel)
        } catch {
            nilRefused = false
        }
        check("14 S-320 unreadable volume capacity is reported rather than skipped",
              nilRefused, "installed=\(s320Sup.isInstalled(smallModel))")
        s320Sup.availableBytesOverride = { _ in 100_000_000 }
        let ocrMgr = ManagedLocalOCR(supervisor: s320Sup)
        ocrMgr.download(.qwen3VL8B)
        let ocrRefused: Bool
        if case .failed(let msg) = ocrMgr.state(.qwen3VL8B), msg.contains("enough space") { ocrRefused = true }
        else { ocrRefused = false }
        check("14 S-320 ManagedLocalOCR.download refuses synchronously when free space is low",
              ocrRefused, "state=\(ocrMgr.state(.qwen3VL8B))")
        let specMgr = ManagedSpecialist(model: LocalModelSupervisor.qwen35_4b, supported: true, supervisor: s320Sup)
        specMgr.download()
        let specRefused: Bool
        if case .failed(let msg) = specMgr.state, msg.contains("enough space") { specRefused = true }
        else { specRefused = false }
        check("14 S-320 ManagedSpecialist.download refuses synchronously when free space is low",
              specRefused, "state=\(specMgr.state)")
        let nilCheck = LocalModelSupervisor.checkDiskSpace(
            weightsMB: 5000, softwareMB: 1300, internalDisk: s320Root, weightsLocation: s320Root,
            sharedDisk: true, availableBytes: { _ in nil })
        check("14 S-320 checkDiskSpace reports unreadable capacity",
              nilCheck != nil && nilCheck!.contains("Couldn’t check free space"), "\(String(describing: nilCheck))")

        // S-331: a failed model load inside withStage must fail the stage once, and loadTimeout scales for external volumes.
        let s331Root = base.appending(path: "s331")
        try? fm.createDirectory(at: s331Root, withIntermediateDirectories: true)
        let failScript = base.appending(path: "fail-start.py")
        try? Data("import sys\nsys.exit(1)\n".utf8).write(to: failScript)
        let s331Sup = LocalModelSupervisor.forTest(root: s331Root, interpreter: python, script: failScript)
        defer { s331Sup.stopAll() }
        let badModel = LocalModelSupervisor.Model(name: "BadLoad", repo: "org/bad-load", revision: "1",
                                                  peakGB: 8, downloadGB: 0.001)
        _ = try? await s331Sup.withStage(badModel) {
            _ = try? await s331Sup.read(badModel, image: Data([1]), prompt: "doc1", maxTokens: 16, timeout: 10)
            _ = try? await s331Sup.read(badModel, image: Data([1]), prompt: "doc2", maxTokens: 16, timeout: 10)
        }
        let badLoads = s331Sup.events.filter { $0 == "load BadLoad" }.count
        check("14 S-331 a failed load inside withStage does not retry on the next document",
              badLoads == 1, "loads=\(badLoads) events=\(s331Sup.events)")
        let slowStartScript = base.appending(path: "slow-start.py")
        try? Data("import time\ntime.sleep(0.35)\n".utf8 + Data(fastStub.utf8)).write(to: slowStartScript)
        let s331SlowSup = LocalModelSupervisor.forTest(root: s331Root, interpreter: python, script: slowStartScript)
        defer { s331SlowSup.stopAll() }
        s331SlowSup.loadTimeout = .milliseconds(150)
        s331SlowSup.externalLoadTimeout = .seconds(3)
        s331SlowSup.externalVolumeOverride = { _ in false }
        let slowModel = LocalModelSupervisor.Model(name: "SlowLoad", repo: "org/slow-load", revision: "1",
                                                   peakGB: 8, downloadGB: 0.001)
        var internalTimedOut = false
        do {
            _ = try await s331SlowSup.read(slowModel, image: Data([1]), prompt: "p", maxTokens: 16, timeout: 10)
        } catch LocalModelSupervisor.Failure.start {
            internalTimedOut = true
        } catch {}
        s331SlowSup.externalVolumeOverride = { _ in true }
        let externalReply = try? await s331SlowSup.read(slowModel, image: Data([1]), prompt: "p", maxTokens: 16, timeout: 10)
        check("14 S-331 external volume uses scaled loadTimeout so slower load succeeds",
              internalTimedOut && externalReply != nil && LocalModelSupervisor.externalLoadTimeout > LocalModelSupervisor.loadTimeout,
              "internalTimedOut=\(internalTimedOut) externalReply=\(externalReply != nil)")

        // S-332: managed-model fallback to 127.0.0.1:8080 must take withExternalServerTurn (unloading any resident
        // worker first), and ItemFieldExtractor.extract must report a failed send as .failed rather than .mac(nil, nil).
        let s332Root = base.appending(path: "s332")
        try? fm.createDirectory(at: s332Root, withIntermediateDirectories: true)
        let s332Sup = LocalModelSupervisor.forTest(root: s332Root, interpreter: python, script: fastScript)
        defer { s332Sup.stopAll() }
        let residentModel = LocalModelSupervisor.Model(name: "Resident9B", repo: "org/res-9b", revision: "1",
                                                       peakGB: 9, downloadGB: 0.001)
        let savedOverride = LocalModelSupervisor.testOverride
        let savedTransport = NetworkSession.testTransport
        LocalModelSupervisor.testOverride = s332Sup
        defer {
            LocalModelSupervisor.testOverride = savedOverride
            NetworkSession.testTransport = savedTransport
        }
        _ = try? await s332Sup.read(residentModel, image: Data([1]), prompt: "warm", maxTokens: 16, timeout: 10)
        let seenResident = OSAllocatedUnfairLock(initialState: (image: true, text: true))
        let aliveDir = s332Root.appending(path: "alive")
        NetworkSession.testTransport = { req in
            let alive = ((try? FileManager.default.contentsOfDirectory(atPath: aliveDir.path)) ?? []).count
            let isRes = await MainActor.run { s332Sup.residentModel != nil } || alive > 0
            if let body = req.httpBody, let text = String(data: body, encoding: .utf8),
               text.contains("image-check") {
                seenResident.withLock { $0.image = isRes }
            } else {
                seenResident.withLock { $0.text = isRes }
            }
            throw URLError(.cannotConnectToHost)
        }
        var imgReq = URLRequest(url: URL(string: "http://127.0.0.1:8080/v1/chat/completions")!)
        imgReq.httpMethod = "POST"
        imgReq.httpBody = Data("{\"tag\":\"image-check\"}".utf8)
        _ = try? await ManagedOCRModel.sendImageCall(imgReq)
        let imageSawResident = seenResident.withLock { $0.image }
        check("14 S-332 sendImageCall fallback unloads resident worker via withExternalServerTurn",
              !imageSawResident, "imageSawResident=\(imageSawResident)")
        _ = try? await s332Sup.read(residentModel, image: Data([1]), prompt: "warm2", maxTokens: 16, timeout: 10)
        var txtReq = URLRequest(url: URL(string: "http://127.0.0.1:8080/v1/chat/completions")!)
        txtReq.httpMethod = "POST"
        txtReq.httpBody = Data("{\"tag\":\"text-check\"}".utf8)
        _ = try? await ManagedOCRModel.sendItemFieldTextCall(txtReq)
        let textSawResident = seenResident.withLock { $0.text }
        check("14 S-332 sendItemFieldTextCall fallback unloads resident worker via withExternalServerTurn",
              !textSawResident, "textSawResident=\(textSawResident)")
        let failedFields = await ItemFieldExtractor.extract(
            ItemFieldExtractor.Input(texts: ["Dear Sir"], pages: [(url: photo, rotation: 0)]),
            via: .mac)
        let reportedFailure: Bool
        if case .failed(let reason) = failedFields?.outcome, !reason.isEmpty { reportedFailure = true }
        else { reportedFailure = false }
        check("14 S-332 ItemFieldExtractor.extract reports failed Mac fallback as .failed",
              reportedFailure, "outcome=\(String(describing: failedFields?.outcome))")

        // S-333: install subprocess must receive the hermetic PATH=/usr/bin:/bin without LocalAgentBinary rewrite.
        let s333Root = base.appending(path: "s333")
        let s333UV = s333Root.appending(path: "uv-aarch64-apple-darwin/uv")
        let pathFile = base.appending(path: "s333-path.txt")
        try? fm.createDirectory(at: s333UV.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("#!/bin/sh\nprintf '%s' \"$PATH\" > \"\(pathFile.path)\"\nexit 0\n".utf8).write(to: s333UV)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: s333UV.path)
        let s333Sup = LocalModelSupervisor.forTest(root: s333Root, interpreter: python, script: fastScript)
        defer { s333Sup.stopAll() }
        let s333Model = LocalModelSupervisor.Model(name: "Hermetic", repo: "org/hermetic", revision: "1",
                                                   peakGB: 8, downloadGB: 0.001)
        try? await s333Sup.install(s333Model) { _ in }
        let seenPath = (try? String(contentsOf: pathFile, encoding: .utf8)) ?? "<missing>"
        check("14 S-333 install subprocess receives hermetic PATH=/usr/bin:/bin",
              seenPath == "/usr/bin:/bin", "PATH=\(seenPath)")
    }

    private static func managedSegmenter(_ supervisor: LocalModelSupervisor, jpeg: Data,
                                         check: (String, Bool, String) -> Void) async throws {
        let old = LocalModelSupervisor.testOverride
        LocalModelSupervisor.testOverride = supervisor
        defer {
            supervisor.stopAll()
            LocalModelSupervisor.testOverride = old
        }
        let model = LocalSegmenter.model
        let connection = LocalSegmenter.Connection(baseURL: "", modelID: model.repo, managedRevision: model.revision)
        let spec = try SegmentationOptions.loadBundled().spec(for: .local)
        let transport = try WindowStageTransport.make(spec, keys: [:], claudeBinary: nil,
                                                       localConnection: connection).get()
        let engine = WindowSegmenter(transport: transport, localConnection: connection, retryDelay: .zero)
        let pages = (1...3).map { PageInput(jpeg: jpeg, text: "Letter page \($0)") }
        try await supervisor.install(model) { _ in }
        let helper = ManagedSpecialist(model: model, supported: true, supervisor: supervisor)
        check("13 pinned model installed", helper.state == .installed, model.revision)
        let result = try await engine.segment(pages: pages, photoKinds: [nil, nil, nil], approach: spec)
        check("13 managed window answered without a separate server",
              result.answered.count == 1 && result.failed.isEmpty && result.proposals.count == 2
              && supervisor.residentModel == model, "\(result.failed)")
        await helper.remove()
        check("13 removing the segmenter clears its marker", helper.state == .notInstalled && !supervisor.isInstalled(model), "")
        do {
            _ = try await engine.segment(pages: pages, photoKinds: [nil, nil, nil], approach: spec)
            check("13 no implicit server download after removal", false, "")
        } catch WindowSegmenterError.fatal(let message, _) {
            check("13 no implicit server download after removal", message == LocalSegmenter.setupHint, message)
        }
    }

    /// Exercise the signed app's bookmark and the real install/read/remove paths using only
    /// the stand-in worker, a scratch preferences domain and two folders on the scratch volume.
    private static func externalStorage(scratch: URL, script: URL, python: URL, model: LocalModelSupervisor.Model,
                                        check: (String, Bool, String) -> Void) async throws {
        let fm = FileManager.default
        let suite = ThrowawayDefaults.name("local-storage")
        let defaults = UserDefaults(suiteName: suite)!
        defer { ThrowawayDefaults.discard(suite) }
        let runtime = scratch.appending(path: "Internal")
        let uv = runtime.appending(path: "uv-aarch64-apple-darwin/uv")
        try fm.createDirectory(at: uv.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: uv)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: uv.path)
        let folder = scratch.appending(path: "External drive")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let unrelated = folder.appending(path: "keep me")
        try Data([1]).write(to: unrelated)
        let storage = LocalModelStorage(defaults: defaults, runtime: runtime)
        let s = LocalModelSupervisor.forTest(root: runtime, interpreter: python, script: script, storage: storage)
        defer { s.stopAll() }
        let oldMarker = runtime.appending(path: "installed/model-a@1")
        try fm.createDirectory(at: oldMarker.deletingLastPathComponent(), withIntermediateDirectories: false)
        try Data().write(to: oldMarker)
        check("12 existing internal markers work by default", s.isInstalled(model), "")
        try await s.setWeightsFolder(folder)
        let root = try storage.weightsRoot()
        check("12 a new folder has no internal models", !s.isInstalled(model) && root != runtime, root.path)
        let download = Task { try await s.install(model) { _ in } }
        for _ in 0..<100 {
            if s.downloadedBytes(model) > 0 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        do {
            try await s.setWeightsFolder(nil)
            check("12 switching mid-install must fail", false, "")
        } catch LocalModelStorage.Failure.busy {
            check("12 switching mid-install is refused", true, "")
        }
        try await download.value
        let reopened = LocalModelStorage(defaults: defaults, runtime: runtime)
        let found = await Task.detached { LocalModelSupervisor.isInstalled(model, storage: reopened) }.value
        check("12 bookmark reopens off the main actor", found && reopened.externalPath != nil, reopened.issue ?? "")
        try await s.setWeightsFolder(root)
        let direct = LocalModelStorage(defaults: defaults, runtime: runtime)
        let directRoot = try direct.weightsRoot()
        check("12 choosing the existing store directly recognises its models without making a nested store",
              directRoot.path == root.path && s.isInstalled(model)
                && !fm.fileExists(atPath: root.appending(path: "Archive Processor Models").path), directRoot.path)
        var reusedWeights = true
        try await s.install(model) { if case .model = $0 { reusedWeights = false } }
        check("12 setting up software for a portable model does not fetch its weights again", reusedWeights, "")
        let cache = root.appending(path: "model-store")
        let internalCache = runtime.appending(path: "model-store")
        let home = try await s.read(model, image: Data(), prompt: "HF_HOME", maxTokens: 64, timeout: 10)
        check("12 only the chosen folder has weights, the runtime stays internal",
              s.downloadedBytes(model) == 1_000_000 && home == cache.path && fm.fileExists(atPath: uv.path)
                && !fm.fileExists(atPath: internalCache.path), home)
        try await s.setWeightsFolder(nil)
        check("12 switching stops the resident worker and restores internal models",
              s.residentModel == nil && storage.externalPath == nil && s.isInstalled(model), "")
        try await s.setWeightsFolder(folder)
        let offline = scratch.appending(path: "Detached store")
        try fm.moveItem(at: root, to: offline)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        check("12 a different store at the same path is unavailable, even with an internal copy",
              storage.issue != nil && !s.isInstalled(model) && s.downloadedBytes(model) == 0
                && !LocalModelSupervisor.isInstalled(model, storage: reopened), storage.issue ?? "")
        do {
            try await s.install(model) { _ in }
            check("12 disconnected install must fail", false, "")
        } catch LocalModelStorage.Failure.unavailable {
            check("12 disconnected install writes no weights", !fm.fileExists(atPath: internalCache.path)
                  && !fm.fileExists(atPath: cache.path), "")
        }
        do {
            try await s.remove(model)
            check("12 disconnected removal must fail", false, "")
        } catch LocalModelStorage.Failure.unavailable {
            check("12 disconnected removal leaves internal models alone", fm.fileExists(atPath: oldMarker.path), "")
        }
        let previousSupervisor = LocalModelSupervisor.testOverride
        LocalModelSupervisor.testOverride = s
        defer { LocalModelSupervisor.testOverride = previousSupervisor }
        let request = URLRequest(url: URL(fileURLWithPath: unrelated.path))
        for image in [true, false] {
            do {
                if image { _ = try await ManagedOCRModel.sendImageCall(request) }
                else { _ = try await ManagedOCRModel.sendItemFieldTextCall(request) }
                check("12 no implicit server fallback on disconnection", false, "")
            } catch LocalModelSupervisor.Failure.runtime {
                check("12 disconnected \(image ? "image" : "text") helper refuses implicit server fallback", true, "")
            }
        }
        let reader = ManagedOCRModel.qwen3VL8B
        ReaderChoice.managed(reader).apply(defaults)
        await ManagedLocalOCR(supervisor: s).remove(reader, defaults: defaults)
        check("12 failed removal keeps the chosen reader", ManagedOCRModel.stored(defaults) == reader
              && defaults.bool(forKey: DefaultsKeys.useGateway), "")
        try fm.removeItem(at: root)
        try fm.moveItem(at: offline, to: root)
        check("12 reconnect restores the installed model", s.isInstalled(model), storage.issue ?? "")
        let realCache = root.appending(path: "Original cache")
        try fm.moveItem(at: cache, to: realCache)
        try fm.createSymbolicLink(at: cache, withDestinationURL: realCache)
        do {
            try await s.remove(model)
            check("12 redirected removal must fail", false, "")
        } catch LocalModelStorage.Failure.unavailable {
            try fm.removeItem(at: cache)
            try fm.moveItem(at: realCache, to: cache)
            check("12 redirected removal leaves the model intact", s.isInstalled(model)
                  && s.downloadedBytes(model) == 1_000_000, "")
        }
        try await s.remove(model)
        check("12 removal is limited to the active model", !s.isInstalled(model) && s.downloadedBytes(model) == 0
              && fm.fileExists(atPath: unrelated.path) && fm.fileExists(atPath: oldMarker.path)
              && fm.fileExists(atPath: uv.path), "")
    }

    /// Use real loopback requests. The own server records whether the managed read and process are
    /// still present when each request arrives. Neither stand-in loads model weights.
    private static func externalRequests(supervisor: LocalModelSupervisor, model: LocalModelSupervisor.Model,
                                         root: URL, photo: URL, python: URL) async -> [(String, Bool, String)] {
        let script = root.appending(path: "own-server.py")
        let portFile = root.appending(path: "own-server.port")
        let requestLog = root.appending(path: "own-server.log")
        let hold = root.appending(path: "hold-start")
        let release = root.appending(path: "hold-start.release")
        let fixture = #"""
        import json, os, sys
        from http.server import BaseHTTPRequestHandler, HTTPServer
        root, portfile, log = sys.argv[1:]
        def record(event):
            with open(log, "a") as f:
                f.write(event + "\n")
        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                if self.path == "/v1/models":
                    self.reply({"data": []})
                else:
                    self.send_error(404)
            def do_POST(self):
                request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                model = request["model"]
                content = request["messages"][0]["content"]
                route = content if model == "own-text" else model
                if model.startswith("s111-"):
                    phase = "warm" if request["max_tokens"] == 1 else "vote"
                    route = f"{model}/{phase}"
                reading = int(os.path.exists(os.path.join(root, "hold-start")))
                workers = len(os.listdir(os.path.join(root, "alive")))
                record(f"{route}: active={reading} workers={workers}")
                answer = '{"collection_title": "Fixture papers"}' if model == "gemma-3-12b-it-fixture" else "OK"
                if model.startswith("s111-"):
                    if model == "s111-active-" + phase:
                        # Leave the response pending until URLSession closes the request.
                        self.connection.settimeout(8)
                        try:
                            if not self.connection.recv(1):
                                record(f"{route}: disconnected")
                        except ConnectionResetError:
                            record(f"{route}: disconnected")
                        except TimeoutError:
                            record(f"{route}: timed out waiting for disconnect")
                        return
                    if phase == "vote":
                        if [part["type"] for part in content] != ["image_url"] * 3 + ["text"]:
                            self.send_error(400, "Expected three page images and a prompt")
                            return
                        answer = json.dumps({
                            "pages": [{"page": n, "kind": "document"} for n in range(1, 4)],
                            "boundaries": [{"between": [n, n+1], "decision": "continue",
                                            "cue": "same letter", "confidence": 0.98} for n in range(1, 3)]
                        })
                self.reply({"choices": [{"message": {"content": answer}, "finish_reason": "stop"}]})
            def reply(self, payload):
                body = json.dumps(payload).encode()
                self.send_response(200)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            def log_message(self, *_):
                pass
        server = HTTPServer(("127.0.0.1", 0), Handler)
        with open(portfile, "w") as f:
            f.write(str(server.server_port))
        server.serve_forever()
        """#
        let server = Process()
        server.executableURL = python
        server.arguments = [script.path, root.path, portFile.path, requestLog.path]
        do {
            try Data(fixture.utf8).write(to: script)
            try server.run()
        } catch {
            return [("S-102 start the own-server fixture", false, "\(error)")]
        }
        defer {
            server.terminate()
            server.waitUntilExit()
        }

        var port: UInt16?
        for _ in 0..<100 {
            port = (try? String(contentsOf: portFile, encoding: .utf8)).flatMap(UInt16.init)
            if port != nil { break }
            try? await Task.sleep(for: .milliseconds(30))
        }
        guard let port, FileManager.default.fileExists(atPath: photo.path) else {
            return [("S-102 prepare the own server and label photo", false, "missing fixture")]
        }
        let baseURL = "http://127.0.0.1:\(port)/v1"
        let gateway = GatewayConfig(baseURL: baseURL, modelID: "own-text", displayName: "Stand-in own server",
                                    inputCostPer1M: nil, outputCostPer1M: nil, localModel: true)
        let client = OpenAICompatibleClient.gateway(gateway)
        let savedSupervisor = LocalModelSupervisor.testOverride
        let savedList = ContainerLabelGemma.listModels
        LocalModelSupervisor.testOverride = supervisor
        let gemma = "gemma-3-12b-it-fixture"
        ContainerLabelGemma.listModels = { $0 == baseURL ? [gemma] : [] }
        await ContainerLabelGemma.forget()
        defer {
            ContainerLabelGemma.listModels = savedList
            LocalModelSupervisor.testOverride = savedSupervisor
        }

        let managed = Task {
            try? await supervisor.read(model, image: Data([1]), prompt: "HOLD", maxTokens: 1, timeout: 20)
        }
        for _ in 0..<100 {
            if FileManager.default.fileExists(atPath: hold.path) { break }
            try? await Task.sleep(for: .milliseconds(30))
        }
        guard FileManager.default.fileExists(atPath: hold.path) else {
            managed.cancel()
            _ = await managed.value
            return [("S-102 hold the managed read open", false, "the worker did not receive the read")]
        }

        let tagging = Task { try? await client.textCompletion(prompt: "tagging") }
        let classification = Task { try? await client.textCompletion(prompt: "classification", maxTokens: 64) }
        let label = Task { await ContainerLabelGemma.read(photo: photo, rotation: 0, gateway: gateway) }
        let warmUp = Task {
            try? await LocalWindowTransport.warmUp(baseURL: baseURL, modelID: "segmenter", http: {
                try await NetworkSession.loopback.data(for: $0)
            })
        }
        try? await Task.sleep(for: .seconds(2))
        try? Data().write(to: release)
        let managedReply = await managed.value
        let taggingReply = await tagging.value
        let classificationReply = await classification.value
        let fields = await label.value
        let warmedUp = await warmUp.value != nil
        func arrivals() -> [Substring] {
            ((try? String(contentsOf: requestLog, encoding: .utf8)) ?? "").split(separator: "\n")
        }
        let log = arrivals()
        let routes = [("tagging", taggingReply == "OK"), ("classification", classificationReply == "OK"),
                      (gemma, fields?[.collectionTitle] == "Fixture papers"), ("segmenter", warmedUp)]
        var checks = routes.map { route, answered in
            let seen = log.filter { $0.hasPrefix("\(route):") }
            let ok = managedReply != nil && answered && seen == [Substring("\(route): active=0 workers=0")]
            return ("S-102 \(route) waits and answers", ok, "managed answered=\(managedReply != nil) answered=\(answered) \(seen)")
        }

        let staged = Task {
            try await supervisor.withStage(model) {
                // Detached to represent a different caller that did not enter this stage.
                let outsider = Task.detached { try await client.textCompletion(prompt: "unrelated") }
                try? await Task.sleep(for: .milliseconds(250))
                let fields = await ContainerLabelGemma.read(photo: photo, rotation: 0, gateway: gateway)
                outsider.cancel()
                let cancelled: Bool
                if case .failure(let error) = await outsider.result { cancelled = error is CancellationError }
                else { cancelled = false }
                return (fields?[.collectionTitle], cancelled)
            }
        }
        let watchdog = Task {
            try await Task.sleep(for: .seconds(8))
            staged.cancel()
        }
        let stagedResult = try? await staged.value
        watchdog.cancel()
        checks.append(("S-102 the label can take its own stage's turn", stagedResult?.0 == "Fixture papers",
                       "\(String(describing: stagedResult))"))
        checks.append(("S-102 an unrelated stage waiter cancels without sending",
                       stagedResult?.1 == true && !arrivals().contains { $0.hasPrefix("unrelated:") },
                       "\(arrivals())"))

        let stopStarted = root.appending(path: "stop-started")
        let stopCancelled = root.appending(path: "stop-cancelled")
        let stopped = Task {
            try await supervisor.withExternalServerTurn(named: "stop fixture") {
                try Data().write(to: stopStarted)
                do { try await Task.sleep(for: .seconds(5)) }
                catch is CancellationError {
                    try Data().write(to: stopCancelled)
                    throw CancellationError()
                }
            }
        }
        for _ in 0..<100 {
            if FileManager.default.fileExists(atPath: stopStarted.path) { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        supervisor.stopAll()
        if case .failure(let error) = await stopped.result,
           case .stopped? = error as? LocalModelSupervisor.ExternalServerFailure {
            checks.append(("S-102 stopping an active turn reports an own-server failure",
                           FileManager.default.fileExists(atPath: stopCancelled.path)
                               && error.localizedDescription.contains("your model server"), error.localizedDescription))
        } else {
            checks.append(("S-102 stopping an active turn reports an own-server failure", false, "wrong result"))
        }
        checks += await segmenterRequests(supervisor: supervisor, model: model, baseURL: baseURL,
                                          photo: photo, hold: hold, release: release, arrivals: arrivals)
        await ContainerLabelGemma.forget()
        return checks
    }

    private static func segmenterRequests(supervisor: LocalModelSupervisor, model: LocalModelSupervisor.Model,
                                          baseURL: String, photo: URL, hold: URL, release: URL,
                                          arrivals: () -> [Substring]) async -> [(String, Bool, String)] {
        guard let jpeg = try? Data(contentsOf: photo),
              let spec = try? SegmentationOptions.loadBundled().spec(for: .local) else {
            return [("S-111 prepare the window voter fixture", false, "missing image or local approach")]
        }
        var checks: [(String, Bool, String)] = []
        func check(_ name: String, _ passed: Bool, _ seen: [Substring]) {
            checks.append(("S-111 \(name)", passed, "\(seen)"))
        }
        func engine(_ name: String) -> WindowSegmenter {
            WindowSegmenter(transport: LocalWindowTransport(baseURL: baseURL, modelID: "s111-\(name)"),
                            retryDelay: .zero)
        }
        let pages = (1...3).map { PageInput(jpeg: jpeg, text: "Letter page \($0)") }
        func vote(_ engine: WindowSegmenter) -> Task<WindowSegmentation, Error> {
            Task { try await engine.segment(pages: pages, photoKinds: [nil, nil, nil], approach: spec) }
        }
        func answered(_ result: Result<WindowSegmentation, Error>) -> Bool {
            guard case .success(let run) = result else { return false }
            return run.answered.count == 1 && run.failed.isEmpty
                && run.proposals.count == 2 && run.proposals.allSatisfy { $0.decision == .continue }
        }
        func cancelled(_ result: Result<WindowSegmentation, Error>) -> Bool {
            if case .failure(let error) = result { return error is CancellationError }
            return false
        }
        func waitFor(_ predicate: () -> Bool) async -> Bool {
            let deadline = ContinuousClock.now + .seconds(4)
            while !predicate() {
                guard ContinuousClock.now < deadline else { return false }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return true
        }
        func holdRead() -> Task<String, Error> {
            try? FileManager.default.removeItem(at: release)
            return Task { try await supervisor.read(model, image: Data([1]), prompt: "HOLD", maxTokens: 1, timeout: 20) }
        }
        func held() -> Bool { FileManager.default.fileExists(atPath: hold.path) }
        func releaseRead(_ read: Task<String, Error>) async -> Bool {
            try? Data().write(to: release)
            return (try? await read.value) != nil
        }

        // Reuse the prepared transport in the second pass to make the vote itself contend,
        // independently of the warm-up. Use both an ordinary and a cancelled contender.
        let ordered = engine("ordered")
        for phase in ["warm", "vote"] {
            let prefix = "s111-ordered/\(phase):"
            let prior = arrivals().filter { $0.hasPrefix(prefix) }.count
            let managed = holdRead()
            let reading = await waitFor(held)
            let window = vote(ordered)
            let waitingOrSent = await waitFor {
                supervisor.waitingTurnCount == 1 || arrivals().filter { $0.hasPrefix(prefix) }.count > prior
            }
            let queued = waitingOrSent && supervisor.waitingTurnCount == 1 && held()
            let abandoned = vote(phase == "warm" ? engine("queued") : ordered)
            let bothQueued = await waitFor {
                supervisor.waitingTurnCount == 2 || arrivals().contains { $0.contains("active=1") && $0.hasPrefix("s111-") }
            } && supervisor.waitingTurnCount == 2
            abandoned.cancel()
            let stopped = cancelled(await abandoned.result)
            let keptWaiting = supervisor.waitingTurnCount == 1 && held()
            let managedAnswered = await releaseRead(managed)
            let completed = answered(await window.result)
            let seen = arrivals().filter { $0.hasPrefix("s111-ordered/") || $0.hasPrefix("s111-queued/") }
            let expected = ["s111-ordered/warm: active=0 workers=0", "s111-ordered/vote: active=0 workers=0"]
                + (phase == "vote" ? ["s111-ordered/vote: active=0 workers=0"] : [])
            check("\(phase) waits for the managed read and process exit",
                  reading && queued && managedAnswered && completed && seen.map(String.init) == expected, seen)
            check("cancelling a queued \(phase) sends nothing and leaves the other waiter",
                  bothQueued && stopped && keptWaiting && seen.map(String.init) == expected, seen)
        }

        for phase in ["warm", "vote"] {
            let prefix = "s111-active-\(phase)/"
            let active = vote(engine("active-\(phase)"))
            let arrived = await waitFor { arrivals().contains(Substring("\(prefix)\(phase): active=0 workers=0")) }
            let managed = holdRead()
            let waited = await waitFor { supervisor.waitingTurnCount == 1 || held() }
            let blocked = waited && supervisor.waitingTurnCount == 1 && !held()
            active.cancel()
            let stopped = cancelled(await active.result)
            let disconnected = await waitFor { arrivals().contains(Substring("\(prefix)\(phase): disconnected")) }
            let readStarted = await waitFor(held)
            let readCompleted = await releaseRead(managed)
            let seen = arrivals().filter { $0.hasPrefix(prefix) }
            let expected = (phase == "vote" ? ["\(prefix)warm: active=0 workers=0"] : [])
                + ["\(prefix)\(phase): active=0 workers=0", "\(prefix)\(phase): disconnected"]
            check("cancelling an active \(phase) disconnects without retry and frees the managed read",
                  arrived && blocked && stopped && disconnected && readStarted && readCompleted
                      && seen.map(String.init) == expected, seen)
        }
        return checks
    }
}
#endif
