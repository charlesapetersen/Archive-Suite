#if DEBUG
import AppKit
import Foundation

/// S-071 (W49.proc-s071-verify): whether an optional Ovis reread of a printed photo can run while the handwriting lane
/// holds a request to the user's own loopback server. A scratch Process Files run, fresh and then resumed, with a
/// stand-in Ovis worker under the app's supervisor and a stand-in loopback server that holds every reply. Each side
/// logs when a request started and finished; any overlap is a failure. Concurrency only: stand-ins measure no memory.
@MainActor
enum VisionPhotoRetryOverlapContract {
    private static let hold = 5.0
    private static let ovisHold = 1.5

    private static let ownServer = #"""
    import json, sys, time
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
    log, hold, portfile = sys.argv[1], float(sys.argv[2]), sys.argv[3]
    class H(BaseHTTPRequestHandler):
        def do_POST(self):
            t0 = time.time()
            self.rfile.read(int(self.headers["Content-Length"]))
            time.sleep(hold)
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            for p in [{"choices": [{"index": 0, "delta": {"content": "Dear Sir, the held hand reading."}}]},
                      {"choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}]}]:
                self.wfile.write(b"data: " + json.dumps(p).encode() + b"\n\n")
            self.wfile.write(b"data: [DONE]\n\n")
            self.wfile.flush()
            with open(log, "a") as f:
                f.write(json.dumps({"t0": t0, "t1": time.time()}) + "\n")
        def log_message(self, *_):
            pass
    server = ThreadingHTTPServer(("127.0.0.1", 0), H)
    with open(portfile, "w") as f:
        f.write(str(server.server_port))
    server.serve_forever()
    """#

    static func run() async -> [String] {
        let manifest = OCRProcessor.pendingRunURL
        let root = manifest.deletingLastPathComponent().deletingLastPathComponent()
        let input = root.appendingPathComponent("input")
        let modelRoot = root.appendingPathComponent("runtime")
        let worker = root.appendingPathComponent("worker.py")
        let serverScript = root.appendingPathComponent("own-server.py")
        let serverLog = root.appendingPathComponent("own-server.jsonl")
        let portFile = root.appendingPathComponent("own-server.port")
        let model = LLMModel.appleVisionModels[0]
        let handModel = "lightonocr-3:4b"
        // Page 0 is handwriting routed to the user's own server; pages 1-4 are printed photographs Ovis may reread.
        let pages = (0..<5).map { input.appendingPathComponent("photo-\($0).jpg") }
        var plan = PageReaderPlan()
        for (index, page) in pages.enumerated() {
            plan.pages[PageReaderPlan.key(page)] = index == 0
                ? .init(kind: PageKind(kind: .handwritten, confidence: 0.95, photographed: true),
                        choice: .init(provider: .appleVision, modelID: handModel, reason: .kind))
                : .init(kind: PageKind(kind: .typewritten, confidence: 0.94, photographed: true),
                        choice: .init(provider: .appleVision, modelID: model.id, reason: .same))
        }

        let ovisWorker = LocalModelSupervisorContract.stub.replacingOccurrences(
            of: #"log = os.path.join(os.environ["HOME"], "chat.jsonl")"#,
            with: #"options["t0"] = time.time(); time.sleep(\#(ovisHold)); options["t1"] = time.time(); log = os.path.join(os.environ["HOME"], "chat.jsonl")"#)
        guard ovisWorker != LocalModelSupervisorContract.stub else { return ["The stand-in Ovis worker changed shape"] }
        do {
            for directory in [input, root.appendingPathComponent("output"), modelRoot.appendingPathComponent("uv-aarch64-apple-darwin")] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let image = NSImage(size: NSSize(width: 64, height: 64))
            image.lockFocus()
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: 64, height: 64).fill()
            image.unlockFocus()
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let jpeg = rep.representation(using: .jpeg, properties: [:]) else { return ["Could not create JPEG"] }
            for page in pages { try jpeg.write(to: page) }
            try Data(ovisWorker.utf8).write(to: worker)
            try Data(ownServer.utf8).write(to: serverScript)
            let uv = modelRoot.appendingPathComponent("uv-aarch64-apple-darwin/uv")
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: uv)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: uv.path)
        } catch { return ["Could not prepare scratch fixtures: \(error)"] }

        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = [serverScript.path, serverLog.path, String(hold), portFile.path]
        do { try server.run() } catch { return ["Could not start the stand-in own server: \(error)"] }
        defer { server.terminate() }
        var port: Int?
        for _ in 0..<100 where port == nil {
            try? await Task.sleep(nanoseconds: 50_000_000)
            port = (try? String(contentsOf: portFile, encoding: .utf8)).flatMap { Int($0) }
        }
        guard let port else { return ["The stand-in own server did not start"] }
        let own = GatewayConfig(baseURL: "http://127.0.0.1:\(port)/v1", modelID: handModel,
                                displayName: "Stand-in own server", inputCostPer1M: nil, outputCostPer1M: nil,
                                localModel: true)

        let supervisor = LocalModelSupervisor.forTest(root: modelRoot, interpreter: URL(fileURLWithPath: "/usr/bin/python3"),
                                                      script: worker)
        defer { supervisor.stopAll() }
        do { try await supervisor.install(ManagedOCRModel.ovisOCR3.model) { _ in } }
        catch { return ["Could not install stand-in Ovis worker: \(error)"] }
        guard let ovis = GatewayConfig.managed(.ovisOCR3, root: modelRoot) else { return ["Missing stand-in Ovis gateway"] }
        LocalModelSupervisor.testOverride = supervisor
        PageKindRouting.managedGatewayOverride = { $0 == .ovisOCR3 ? ovis : nil }
        PageKindRouting.externalLocalGatewayOverride = { (LocalModelRoute.lightOnOCR3_4B8, own) }
        defer {
            PageKindRouting.managedGatewayOverride = nil
            PageKindRouting.externalLocalGatewayOverride = nil
            LocalModelSupervisor.testOverride = nil
        }

        func intervals(_ url: URL) -> [(Double, Double)] {
            ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { line in
                guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let t0 = o["t0"] as? Double, let t1 = o["t1"] as? Double else { return nil }
                return (t0, t1)
            }
        }
        var failures: [String] = []
        var report: [String] = []
        func examine(_ label: String, _ processor: OCRProcessor, since: Date) {
            let start = since.timeIntervalSince1970
            let hands = intervals(serverLog).filter { $0.1 >= start }
            let rereads = intervals(modelRoot.appendingPathComponent("chat.jsonl")).filter { $0.1 >= start }
            func shown(_ list: [(Double, Double)]) -> String {
                list.map { String(format: "%.2f-%.2f", $0.0 - start, $0.1 - start) }.joined(separator: ", ")
            }
            let overlaps = rereads.filter { r in hands.contains { h in r.0 < h.1 && h.0 < r.1 } }
            let hand = processor.jobs.first?.result
            report.append("\(label): own server \(hands.count) [\(shown(hands))]; Ovis \(rereads.count) [\(shown(rereads))]; "
                          + "overlapping Ovis rereads \(overlaps.count); handwriting read by \(hand?.pageReader?.provider ?? "?")")
            if hands.isEmpty || rereads.isEmpty || hand?.pageReader?.provider != own.displayName {
                failures.append("\(label): the scratch run did not exercise both routes")
            }
            if !overlaps.isEmpty {
                failures.append("\(label): \(overlaps.count) Ovis reread(s) ran while the own-server request was outstanding")
            }
        }

        var config = SessionProcessingConfig(
            provider: .appleVision, model: model, thinkingLevel: .low, apiKey: "", taggingMode: .none,
            rotationMode: .off, mergeDocuments: false, outputDirectory: root.appendingPathComponent("output"),
            customOCRPrompt: "", imageScale: 1, tagVocabulary: [], gateway: nil, outputImageFile: false,
            pdfImageMB: 1.5, exportedImageMB: 2, textColumns: 1)
        config.pageReaders = plan

        let fresh = OCRProcessor()
        fresh.taggingMode = .none
        fresh.rotationMode = .off
        fresh.pageReaders = plan
        let freshStart = Date()
        await fresh.startProcessing(
            files: pages, provider: .appleVision, model: model, thinkingLevel: nil, apiKey: "",
            outputDirectory: root.appendingPathComponent("output"), batchMode: false, enableTagging: false,
            reviewFreshDocumentSegmentation: false, segmentationContext: SegmentationContext(previousTextCharCount: 0))
        examine("fresh", fresh, since: freshStart)

        // A run interrupted before any page was saved, with the reread budget untouched, resumed.
        let resumedOutput = root.appendingPathComponent("output-resumed")
        try? FileManager.default.createDirectory(at: resumedOutput, withIntermediateDirectories: true)
        config.outputDirectory = resumedOutput
        let snapshotter = OCRProcessor()
        snapshotter.taggingMode = .none
        snapshotter.rotationMode = .off
        var pending = OCRProcessor.PendingRun(
            provider: .appleVision, model: model, thinkingLevel: nil, fileURLs: pages, outputDirectory: resumedOutput,
            enableTagging: false, enableCollectionSegmentation: false, confirmCollectionIDs: false,
            reviewDocumentSegmentation: false, preOCRedInput: false, previousTextCharCount: 0, sendPreviousImage: false,
            customPrompt: nil, startedAt: Date(), gatewayConfig: nil, completedResults: [:],
            runtimeConfig: snapshotter.makePendingRunSnapshot(imageScale: 1, gatewayConfig: nil, runConfig: config),
            reviewWholeRun: false)
        pending.visionPhotoRetryIndices = []
        pending.runFingerprint = OCRProcessor.pendingRunFingerprintV2(pending)
        guard OCRProcessor.pendingRunIsSelfConsistent(pending), OCRProcessor.savePendingRun(pending)
        else { return failures + ["Could not save the scratch run to resume"] }
        let resumed = OCRProcessor()
        let resumeStart = Date()
        await resumed.resumeRun(apiKey: "")
        examine("resumed", resumed, since: resumeStart)

        let note = "Stand-ins hold own server \(hold) s and Ovis \(ovisHold) s; no memory was measured."
        NSLog("%@", (report + [note]).joined(separator: "\n"))
        if let out = ProcessInfo.processInfo.environment["VISION_PHOTO_RETRY_TEST_OUT"] {
            try? Data((report + [note, ""]).joined(separator: "\n").utf8)
                .write(to: URL(fileURLWithPath: out + ".timeline"), options: .atomic)
        }
        return failures
    }
}
#endif
