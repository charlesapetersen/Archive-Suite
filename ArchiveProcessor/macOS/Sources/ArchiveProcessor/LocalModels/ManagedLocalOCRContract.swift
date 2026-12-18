#if DEBUG // a test contract, compiled out of Release
import AppKit
import ArchiveCore
import Combine
import VisionOCRKit
import Foundation
import ProcessorCore

/// W49.proc-managed-local-ocr — the managed page readers, run by `LocalModelsTestDriver` (`scripts/test-local-models.sh`):
/// the install (progress, a second install waiting, cancellation, a failed download), removal, the Reader and gateway it
/// makes, and a page read through the app's own client for a model on this Mac over the supervisor's worker (the
/// request's limits, the loop stop and the second reading, a text call, one model at a time beside a label read). The
/// stand-in worker and a stand-in uv play the runtime: no model, no network, $0, never the corpus.
@MainActor
enum ManagedLocalOCRContract {
    static func run() async -> [(String, Bool, String)] {
        var out: [(String, Bool, String)] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { out.append(("M " + name, ok, detail)) }
        let fm = FileManager.default
        let python = URL(fileURLWithPath: "/usr/bin/python3")
        let root = fm.temporaryDirectory.appending(path: "w49-managed-ocr-\(UUID().uuidString)")
        let scratch = fm.temporaryDirectory.appending(path: "w49-managed-ocr-scratch-\(UUID().uuidString)")
        try? fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root); try? fm.removeItem(at: scratch) }
        let script = scratch.appending(path: "stub.py")
        try? Data(LocalModelSupervisorContract.stub.utf8).write(to: script)
        let s = LocalModelSupervisor.forTest(root: root, interpreter: python, script: script)
        defer { s.stopAll() }
        // A stand-in uv: the shared software's install step, which takes a moment and succeeds.
        func seedUV() {
            let uv = root.appending(path: "uv-aarch64-apple-darwin/uv")
            try? fm.createDirectory(at: uv.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data("#!/bin/sh\nsleep 0.3\nexit 0\n".utf8).write(to: uv)
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: uv.path)
        }
        seedUV()
        let small = LocalModelSupervisor.Model(name: "Small", repo: "org/model-small", revision: "1", peakGB: 8,
                                               downloadGB: 0.001)
        let other = LocalModelSupervisor.Model(name: "Other", repo: "org/model-other", revision: "1", peakGB: 8,
                                               downloadGB: 0.001)
        let failing = LocalModelSupervisor.Model(name: "Fail", repo: "model-fail", revision: "1", peakGB: 8,
                                                 downloadGB: 0.001)

        // 1. An install reports its steps and the download's share, then marks the model installed.
        var steps: [LocalModelSupervisor.InstallStep] = []
        var inSync = true
        do {
            try await s.install(small) { step in
                steps.append(step)
                if case .model(let share) = step {
                    inSync = inSync && s.installingModel == small && s.downloadFraction == share
                }
            }
        } catch { check("1 the install finishes", false, "\(error)") }
        check("1 Process Files follows the install callback and clears on completion",
              inSync && s.installingModel == nil && s.downloadFraction == nil)
        let shares = steps.compactMap { if case .model(let v) = $0 { v } else { nil } }
        check("1 the install says software, then the model's download", steps.first == .software && !shares.isEmpty,
              "\(steps.prefix(4))")
        check("1 the download's share rises above 0 and stays under 1", (shares.max() ?? 0) > 0.2 && (shares.max() ?? 1) < 1,
              "\(shares)")
        check("1 the model is installed", s.isInstalled(small) && LocalModelSupervisor.isInstalled(small, root: root))
        check("1 its downloaded bytes are counted", s.downloadedBytes(small) == 1_000_000, "\(s.downloadedBytes(small))")

        // 2. A second install waits for the first; a cancelled one leaves no marker; a failed download fails as .model.
        var secondSteps: [LocalModelSupervisor.InstallStep] = []
        let first = Task { try await s.install(other) { _ in } }
        try? await Task.sleep(for: .milliseconds(100))
        let second = Task { try await s.install(small) { secondSteps.append($0) } }
        try? await Task.sleep(for: .milliseconds(300))
        let waitedFirst = secondSteps.first == .waiting && !secondSteps.contains(.software)
            && s.installingModel == other
        first.cancel()
        let firstResult = await first.result
        _ = await second.result
        check("2 a second install waits while one runs", waitedFirst, "\(secondSteps.prefix(3))")
        if case .failure = firstResult { check("2 a cancelled install fails", true) } else { check("2 a cancelled install fails", false) }
        check("2 and leaves its model not installed", !s.isInstalled(other))
        check("2 then the waiting install runs", secondSteps.contains(.software), "\(secondSteps.prefix(4))")
        do { try await s.install(failing) { _ in }; check("2 a failed download fails", false, "it installed") }
        catch { check("2 a failed download fails as the model's", error as? LocalModelSupervisor.Failure == .model, "\(error)") }
        check("2 and is not installed", !s.isInstalled(failing))
        check("2 a failed install clears live progress", s.installingModel == nil && s.downloadFraction == nil)

        // 3. The manager: download, cancel, retry and remove, and the Reader each leaves.
        let suite = ThrowawayDefaults.name("w49-managed-ocr")
        let d = UserDefaults(suiteName: suite)!
        defer { ThrowawayDefaults.discard(suite) }
        let manager = ManagedLocalOCR(supervisor: s)
        let m = ManagedOCRModel.qwen3VL8B
        check("3 a model not downloaded makes no gateway", { ReaderChoice.managed(m).apply(d)
            return GatewayConfig.fromDefaults(d, managedRoot: root) == nil }())
        check("3 the Reader still names it", ReaderChoice.current(d) == .managed(m))
        ReaderChoice.appleVision.apply(d)
        manager.download(m)
        var sawShare = false
        for _ in 0..<100 {
            if case .installing(_, let share?) = manager.state(m), share > 0 { sawShare = true }
            if manager.state(m) == .installed { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        check("3 the manager shows the download's progress", sawShare)
        check("3 and then the model installed", manager.state(m) == .installed, "\(manager.state(m))")
        manager.use(m, defaults: d)
        let gateway = GatewayConfig.fromDefaults(d, managedRoot: root)
        check("3 using it makes the Reader the managed model", ReaderChoice.current(d) == .managed(m))
        check("3 its gateway is a local model the app runs",
              gateway?.isLocalModel == true && gateway?.managedOCR == m && gateway?.apiKey == LocalModelRoute.placeholderKey,
              "\(String(describing: gateway))")
        check("3 the user's own gateway fields are untouched",
              d.string(forKey: DefaultsKeys.gatewayBaseURL) == nil && !d.bool(forKey: DefaultsKeys.gatewayLocalModel))
        check("3 a stored key reads as local", GatewayConfig.readsOnThisMac(d))
        await manager.remove(m, defaults: d)
        check("3 removing it removes its files", manager.state(m) == .notInstalled && !s.isInstalled(m.model)
              && s.downloadedBytes(m.model) == 0)
        check("3 and Apple Vision becomes the Reader", ReaderChoice.current(d) == .appleVision)
        let other3 = ManagedOCRModel.qwen35_9B
        manager.download(other3)
        // Cancel once the first of the download's files has arrived.
        for _ in 0..<200 where s.downloadedBytes(other3.model) == 0 { try? await Task.sleep(for: .milliseconds(25)) }
        manager.cancel(other3)
        for _ in 0..<200 where { if case .installing = manager.state(other3) { true } else { false } }() {
            try? await Task.sleep(for: .milliseconds(25))
        }
        if case .failed(let why) = manager.state(other3) {
            check("3 a cancelled download says so and keeps what arrived", why.contains("cancelled") && s.downloadedBytes(other3.model) > 0, "\(why) bytes \(s.downloadedBytes(other3.model)) partial \(manager.partial)")
        } else { check("3 a cancelled download says so", false, "\(manager.state(other3))") }
        check("3 and offers to remove what arrived", manager.partial.contains(other3))
        manager.download(other3)
        for _ in 0..<100 where manager.state(other3) != .installed { try? await Task.sleep(for: .milliseconds(50)) }
        check("3 Download again after a cancel finishes it", manager.state(other3) == .installed, "\(manager.state(other3))")
        await manager.remove(other3, defaults: d)
        // `small` is still installed: the shared software stays for it.
        check("3 the shared software stays while another model is installed",
              fm.fileExists(atPath: root.appending(path: "uv-aarch64-apple-darwin/uv").path))

        // 3b. S-058: quitting mid-download (cancelAll + stopAll) terminates the active installer child synchronously.
        let pidFile = scratch.appending(path: "s058-uv.pid")
        let uvPath = root.appending(path: "uv-aarch64-apple-darwin/uv")
        try? Data("#!/bin/sh\necho $$ > \"\(pidFile.path)\"\nexec sleep 30\n".utf8).write(to: uvPath)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: uvPath.path)
        manager.download(other3)
        var childPID: pid_t = 0
        for _ in 0..<200 {
            if let text = try? String(contentsOf: pidFile, encoding: .utf8),
               let parsed = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), parsed > 0 {
                childPID = parsed
                break
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        let startedAlive = childPID > 0 && kill(childPID, 0) == 0
        manager.cancelAll()
        s.stopAll()
        var exited = false
        for _ in 0..<80 {
            if childPID > 0, kill(childPID, 0) != 0 { exited = true; break }
            try? await Task.sleep(for: .milliseconds(25))
        }
        if childPID > 0, !exited { kill(childPID, SIGKILL) }
        check("3b S-058: cancelAll + stopAll stops an active download child on quit",
              startedAlive && exited, "pid=\(childPID) startedAlive=\(startedAlive) exited=\(exited)")
        seedUV()
        try? await s.remove(small)
        check("3 removing the last model removes the shared software", !fm.fileExists(atPath: root.path))

        // 4. A page through the app's client for a model on this Mac, over the worker (the stand-in plays it).
        seedUV()
        try? await s.install(m.model) { _ in }
        LocalModelSupervisor.testOverride = s
        defer { LocalModelSupervisor.testOverride = nil }
        guard let config = GatewayConfig.managed(m, d, root: root) else {
            check("4 an installed model makes a gateway", false)
            return out
        }
        try? await s.install(ManagedOCRModel.ovisOCR3.model) { _ in }
        let retryOptions = OCRRetryBackend.available(original: nil, staysOnMac: true, hasMonthlyLimit: false,
                                                     defaults: d, managedRoot: root)
        let installedRetries = Set(retryOptions.compactMap { $0.gateway?.managedOCR })
        check("OCR Failures offers every installed reader, including the one that can't be a default Reader",
              installedRetries == [m, .ovisOCR3] && retryOptions.allSatisfy { $0.group == .local })
        let page = scratch.appending(path: "page.jpg")
        let image = NSImage(size: NSSize(width: 64, height: 64))
        image.lockFocus(); NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 64, height: 64).fill(); image.unlockFocus()
        if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let jpeg = rep.representation(using: .jpeg, properties: [:]) { try? jpeg.write(to: page) }
        let client = OpenAICompatibleClient.gateway(config)
        let chatLog = root.appending(path: "chat.jsonl")
        func requests() -> [[String: Any]] {
            ((try? String(contentsOf: chatLog, encoding: .utf8)) ?? "").split(separator: "\n")
                .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        }
        let read = try? await client.ocr(imageURL: page)
        let r1 = requests().last
        check("4 the page is read through the worker", read?.text == "Dear Sir, the stub read this page.", "\(String(describing: read))")
        check("4 with the local route's limits", r1?["max_tokens"] as? Int == LocalModelRoute.maxTokens
              && r1?["temperature"] as? Int == 0 && r1?["enable_thinking"] as? Bool == false
              && r1?["stream"] as? Bool == true && r1?["images"] as? Int == 1, "\(String(describing: r1))")
        let looped = try? await client.ocr(imageURL: page, customPrompt: "LOOP")
        let afterLoop = requests()
        check("4 a reply that repeats itself is closed as it streams", afterLoop.contains { $0["cut"] as? Bool == true },
              "\(afterLoop.suffix(3))")
        check("4 and read once more with the repetition penalty, which answers",
              afterLoop.last?["repetition_penalty"] as? Double == LocalModelRoute.retryRepetitionPenalty
                && looped?.text == "Dear Sir, the stub read this page.", "\(String(describing: looped))")
        let text = try? await client.textCompletion(prompt: "Tag this", maxTokens: 64)
        check("4 a text call goes to the same worker, unstreamed", text == "STUB TEXT ANSWER"
              && requests().last?["images"] as? Int == 0 && requests().last?["stream"] is NSNull, "\(String(describing: text))")
        let pid = requests().last?["pid"] as? Int
        // A label read for another model between pages: the page's model is stopped first, and comes back alone.
        _ = try? await s.read(small, image: Data([1]), prompt: "p", maxTokens: 64, timeout: 20)
        _ = try? await client.ocr(imageURL: page)
        let back = requests().last
        check("4 after another model's read the page's model loads again, alone",
              back?["pid"] as? Int != pid && back?["others"] as? Int == 0, "\(String(describing: back))")
        s.evict(m.model)
        let again = try? await client.ocr(imageURL: page)
        check("4 a model stopped between pages loads again for the next", again?.text != nil, "\(String(describing: again))")

        // 6. W49.proc-managed-mac-image-calls: the Mac's page-image date search and the image half of the item-field call
        //    go to the installed Qwen3-VL 8B's worker, each with its own request and limits. The user's server address
        //    answers 503 here and is counted (nothing listens on it, and the app's session waits for connectivity); every
        //    other request goes on the wire, the stand-in worker's included.
        let serverHits = ServerHits()
        let wire = URLSession(configuration: .ephemeral)
        NetworkSession.testTransport = { request in
            guard request.url?.port == 8080 else { return try await wire.data(for: request) }
            serverHits.add(request)
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!)
        }
        defer { NetworkSession.testTransport = nil }
        let undated = DateRoute.Input(text: "Dear Sir, nothing here says when.", near: [], pages: [(url: page, rotation: 0)])
        let beforeDate = requests().count
        let dating = await DateRoute.runLocal(undated)
        let dateCall = requests().count == beforeDate + 1 ? requests().last : nil
        check("6 the date search's page image goes to the managed worker, with its own limits",
              dateCall?["images"] as? Int == 1 && dateCall?["max_tokens"] as? Int == 700
                && dateCall?["temperature"] as? Int == 0 && dateCall?["stream"] is NSNull, "\(String(describing: dateCall))")
        check("6 and the date search names the image route", dating.route == DateRoute.localImageRoute, dating.route)
        let beforeFields = requests().count
        _ = await ItemFieldExtractor.extract(ItemFieldExtractor.Input(texts: ["Dear Sir"], pages: [(url: page, rotation: 0)]),
                                             via: .mac)
        let fieldCalls = requests().dropFirst(beforeFields)
        check("6 the item-field call's image half goes to the managed worker, with its own limits",
              fieldCalls.count == 1 && fieldCalls.first?["images"] as? Int == 1
                && fieldCalls.first?["max_tokens"] as? Int == ItemFieldExtractor.macMaxTokens
                && fieldCalls.first?["enable_thinking"] as? Bool == false, "\(Array(fieldCalls))")
        check("6 and its Qwen3.5 4B text half still goes to the server", serverHits.models == [ItemFieldExtractor.macTextModel],
              "\(serverHits.models)")
        // W52.proc-mac-item-fields-six-page-cap: an eleven-page document sends the first 4 and the last 2 images (the stub
        // answers the image count as the title); the gateway keeps 8 + 2.
        let beforeLong = requests().count
        let long = await ItemFieldExtractor.extract(
            ItemFieldExtractor.Input(texts: Array(repeating: "Dear Sir", count: 11),
                                     pages: Array(repeating: (url: page, rotation: 0), count: 11)), via: .mac)
        var longTitle: String?
        if case let .mac(image?, _) = long?.outcome { longTitle = image.title }
        check("6 a long document's item-field image half sends the first 4 and the last 2 pages",
              requests().dropFirst(beforeLong).first?["images"] as? Int == 6 && longTitle == "6",
              "\(Array(requests().dropFirst(beforeLong))) \(String(describing: longTitle))")
        // W49.proc-managed-item-fields-text: once Qwen3.5 4B is installed, both halves run through the supervisor (one
        // model loaded at a time) with zero hits to port 8080; removing it returns the text half to port 8080.
        try? await s.install(LocalModelSupervisor.qwen35_4b) { _ in }
        let beforeManagedBoth = requests().count
        let hitsBeforeManagedBoth = serverHits.models.count
        let eventsBeforeManagedBoth = s.events.count
        _ = await ItemFieldExtractor.extract(ItemFieldExtractor.Input(texts: ["Dear Sir"], pages: [(url: page, rotation: 0)]),
                                             via: .mac)
        let bothCalls = Array(requests().dropFirst(beforeManagedBoth))
        let bothEvents = Array(s.events.dropFirst(eventsBeforeManagedBoth))
        check("6b with Qwen3.5 4B installed, both item-field halves go to the managed supervisor with no server call",
              bothCalls.count == 2 && bothCalls[0]["images"] as? Int == 1 && bothCalls[1]["images"] as? Int == 0
                && bothCalls[1]["max_tokens"] as? Int == ItemFieldExtractor.macMaxTokens
                && bothCalls[1]["enable_thinking"] as? Bool == false
                && serverHits.models.count == hitsBeforeManagedBoth,
              "calls=\(bothCalls) server=\(serverHits.models.dropFirst(hitsBeforeManagedBoth))")
        check("6b the supervisor unloads Qwen3-VL 8B before loading Qwen3.5 4B",
              bothEvents.contains("unload Qwen3-VL 8B") && bothEvents.contains("load Qwen3.5 4B"),
              "\(bothEvents)")
        let one = ItemFieldExtractor.Input(texts: ["one"], pages: [(url: page, rotation: 0)])
        let two = ItemFieldExtractor.Input(texts: ["two", "three"], pages: [(page, 0), (page, 90)])
        let cancelled = await Task { @MainActor in
            var answers: [Int] = []
            await ItemFieldExtractor.macBatch([(2, one), (9, two)]) { index, _ in
                answers.append(index)
                withUnsafeCurrentTask { $0?.cancel() }
            }
            return answers
        }.value
        check("6c cancellation stops the next answer and releases the limiter for another batch", cancelled == [2])
        let beforeBatch = requests().count
        let eventCount = s.events.count
        let metrics = StageMetrics()
        metrics.transition(to: "tagging")
        var answered: [Int] = []
        await StageMetrics.$current.withValue(metrics) {
            await ItemFieldExtractor.macBatch([(2, one), (9, two)]) { index, result in
                if case let .mac(image?, text?) = result?.outcome,
                   image.title == (index == 2 ? "1" : "2"), text.publicationDate == "1967" {
                    answered.append(index)
                }
            }
        }
        metrics.transition(to: nil)
        let batchImages = requests().dropFirst(beforeBatch).compactMap { $0["images"] as? Int }
        let loads = s.events.dropFirst(eventCount).filter { $0.hasPrefix("load ") }
        check("6c the two documents share two loads and keep their segment indices",
              batchImages == [1, 2, 0, 0] && answered == [2, 9]
                && loads == ["load Qwen3-VL 8B", "load Qwen3.5 4B"]
                && serverHits.models.count == hitsBeforeManagedBoth, "\(batchImages) \(loads)")
        check("6c the stage records each managed call once",
              metrics.lines.count == 1 && metrics.lines[0].contains("Qwen3-VL 8B×2")
                && metrics.lines[0].contains("Qwen3.5 4B×2") && metrics.lines[0].hasSuffix(" | 2"),
              "\(metrics.lines)")
        let beforeTagging = requests().count
        let beforeTaggingEvents = s.events.count
        if let reader = GatewayConfig.managed(.ovisOCR3, d, root: root) {
            do {
                try await checkTaggingPass(page: page, scratch: scratch, gateway: reader, check: check)
                let imageCounts = requests().dropFirst(beforeTagging).compactMap { $0["images"] as? Int }
                let loads = s.events.dropFirst(beforeTaggingEvents).filter { $0.hasPrefix("load ") }
                check("6d ten documents share one worker load per model, with dating on the selected reader",
                      imageCounts == Array(repeating: 0, count: 20) + Array(repeating: 1, count: 10)
                          + Array(repeating: 0, count: 10)
                          && loads == ["load OvisOCR3", "load Qwen3-VL 8B", "load Qwen3.5 4B"],
                      "\(imageCounts) \(loads)")
            } catch {
                check("6d scratch tagging run", false, "\(error)")
            }
        } else {
            check("6d a third managed model is available for the tagging calls", false, "")
        }
        try? await s.remove(LocalModelSupervisor.qwen35_4b)
        NetworkSession.testTransport = nil
        await checkQwenBoxFallback(page: page, scratch: scratch, root: root, gateway: config, check: check)

        // 5. A removal waits for a read in flight (another model's here), and a page for a removed model fails as one,
        //    without starting a worker.
        let slow = Task { try await s.read(small, image: Data([1]), prompt: "SLOW", maxTokens: 64, timeout: 20) }
        try? await Task.sleep(for: .milliseconds(600))
        let removal = Task { try await s.remove(m.model) }
        try? await Task.sleep(for: .milliseconds(300))
        let installedDuringRead = s.isInstalled(m.model)
        let slowRead = try? await slow.value
        _ = try? await removal.value
        check("5 a removal waits for the read in flight, which finishes", installedDuringRead && slowRead != nil,
              "\(installedDuringRead) \(String(describing: slowRead))")
        check("5 then the model is removed", !s.isInstalled(m.model))
        let loadsBefore = s.events.filter { $0.hasPrefix("load") }.count
        let gone = try? await client.ocr(imageURL: page)
        check("5 a page for a removed model fails, saying to download it again",
              gone?.text == nil && gone?.errorCode == "503" && (gone?.errorMessage ?? "").contains("not installed"),
              "\(String(describing: gone))")
        check("5 and starts no worker", s.events.filter { $0.hasPrefix("load") }.count == loadsBefore)
        // 6. Not installed: the date search goes to the user's own server address, as before, and starts no worker.
        let beforeServer = requests().count
        let hitsBefore = serverHits.models.count
        NetworkSession.testTransport = { request in
            serverHits.add(request)
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!)
        }
        let undatedAfter = await DateRoute.runLocal(undated)
        NetworkSession.testTransport = nil
        check("6 with the model removed, the date search goes to the server and starts no worker",
              Array(serverHits.models.dropFirst(hitsBefore)) == [ItemFieldExtractor.macImageModel]
                && serverHits.ports.last == 8080
                && s.events.filter { $0.hasPrefix("load") }.count == loadsBefore && requests().count == beforeServer,
              "\(serverHits.models) \(undatedAfter.imageNote)")
        return out
    }

    private static func checkTaggingPass(page: URL, scratch: URL, gateway: GatewayConfig,
                                         check: (String, Bool, String) -> Void) async throws {
        let processor = OCRProcessor()
        processor.currentGateway = gateway
        let files = try (0...10).map { i in
            let input = scratch.appending(path: "tagging-\(i).jpg")
            try FileManager.default.copyItem(at: page, to: input)
            return input
        }
        processor.segments = files.enumerated().map { i, file in
            DocumentSegment(pdfURLs: [file], isFolder: i == 3,
                            texts: ["Memo \(i)\nMarch 12, 1918\nA note about public finance."])
        }
        processor.catalogueRun = try ProcessorCatalogueRun.create(outputRoot: scratch, sources: files,
            journal: scratch.appending(path: "tagging-catalogue.json"), preservationIntake: nil)
        let model = gateway.asLLMModel()
        let output = scratch.appending(path: "tagging.pdf")
        let result = OCRResult(text: processor.segments[0].combinedText, classification: .documentStart,
                               errorMessage: nil, errorCode: nil)
        _ = try PDFGenerator().generate(imageURL: files[0], result: result, model: model, outputURL: output,
                                        originalFileName: files[0].lastPathComponent)
        processor.outputURLMap[files[0]] = output
        var fractions: [Double] = []
        let observation = processor.$stageProgress.compactMap { $0?.fraction }.sink { fractions.append($0) }
        await processor.performTaggingPhase(provider: .openai, model: model, apiKey: LocalModelRoute.placeholderKey,
                                            outputDirectory: scratch)
        observation.cancel()
        check("6d tagging progress counts completed segments once even with a folder among documents",
              fractions == (0...files.count).map { Double($0) / Double(files.count) }, "\(fractions)")
        let tags = try MacOSTagger.readTags(from: output)
        let fields = processor.catalogueDocumentFields[files[0]]
        check("6d scratch PDF gets subject tags and the catalogue keeps both specialists' fields",
              tags.contains("Public Finance") && tags.contains("Taxation")
                && fields?.documentKind?.value == "newsletter" && fields?.publicationDate != nil,
              "\(tags) \(String(describing: fields?.documentKind?.value))")
    }

    /// A blank label, a label with a parser number, and a folder go through the actual Process Files stage.
    /// The managed worker supplies a different box number and an unrelated field, so both precedence and filtering
    /// are checked on the file the app writes. An external Gemma listing takes the managed Qwen fallback out of use.
    private static func checkQwenBoxFallback(page: URL, scratch: URL, root: URL, gateway: GatewayConfig,
                                            check: (String, Bool, String) -> Void) async {
        let fm = FileManager.default
        let output = scratch.appending(path: "labels")
        let defaults = UserDefaults.standard
        let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var enabled = arguments
        enabled[DefaultsKeys.readContainerLabels] = true
        defaults.setVolatileDomain(enabled, forName: UserDefaults.argumentDomain)
        let savedList = ContainerLabelGemma.listModels
        defer {
            defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
            ContainerLabelGemma.listModels = savedList
        }
        ContainerLabelGemma.listModels = { _ in ["gemma3:12b"] }
        await ContainerLabelGemma.forget()
        let externalGemma = await ContainerLabelCapture.usesQwenBoxFallback(gateway: gateway)
        check("7 a separate Gemma server leaves the Qwen box fallback off", !externalGemma, "")
        ContainerLabelGemma.listModels = { _ in [] }
        await ContainerLabelGemma.forget()

        let processor = OCRProcessor()
        processor.currentGateway = gateway
        do {
            try fm.createDirectory(at: output, withIntermediateDirectories: true)
            for (offset, row) in [("", DocumentClassification.boxLabel),
                                  ("Box 12", .boxLabel), ("Folder 8", .folderLabel)].enumerated() {
                let source = scratch.appending(path: "label-\(offset).jpg")
                let written = output.appending(path: String(format: "%06d Label.pdf", offset + 1))
                try fm.copyItem(at: page, to: source)
                try Data("scratch PDF".utf8).write(to: written)
                var job = OCRJob(sourceURL: source)
                job.status = .succeeded
                job.classification = row.1
                job.result = OCRResult(text: row.0, classification: row.1, errorMessage: nil, errorCode: nil)
                processor.jobs.append(job)
                processor.outputURLMap[source] = written
            }
        } catch {
            check("7 scratch label fixtures", false, "\(error)")
            return
        }
        _ = await processor.recordContainerLabels(moves: [:], outputDirectory: output, preOCRedInput: false)
        let file = ContainerFileStore.load(directory: output).document
        let runs = file?.runs ?? []
        let boxes = runs.filter { $0.level == .box }
        let folders = runs.filter { $0.level == .folder }
        let calls = try? String(contentsOf: root.appending(path: "qwen-label-reads"), encoding: .utf8)
        check("7 Qwen sees only the box the parser left blank", calls == "read\n", "\(String(describing: calls))")
        check("7 Qwen fills only the explicit box number with its provenance",
              boxes.first?.fields[.container]?.value == "Carton 7B"
                && boxes.first?.fields[.container]?.reader == ContainerLabelCapture.qwenBoxReader
                && !runs.contains(where: { $0.fields[.collectionNumber] != nil }), "")
        check("7 the parser still owns its box and folder numbers",
              boxes.last?.fields[.container]?.value == "Box 12" && folders.first?.fields[.folder]?.value == "8", "")
        for raw in [#"{"container":"7"}"#, #"{"container":"Box 1/2"}"#, #"{"container":"Box 7, Carton 8"}"#,
                    #"{"container":"Series 8"}"#, #"{"container":null}"#] {
            check("7 a blank, range or non-box proposal is rejected",
                  ContainerLabelCapture.explicitBoxProposal(raw) == nil, raw)
        }
        await checkQwenLiveBoxFallback(page: page, scratch: scratch, gateway: gateway, check: check)
        let allCalls = try? String(contentsOf: root.appending(path: "qwen-label-reads"), encoding: .utf8)
        check("7 Live Capture sends only its unedited blank", allCalls == "read\nread\n", "")
        await ContainerLabelGemma.forget()
    }

    private static func checkQwenLiveBoxFallback(page: URL, scratch: URL, gateway: GatewayConfig,
                                                check: (String, Bool, String) -> Void) async {
        let staging = scratch.appending(path: "staging")
        guard let jpeg = try? Data(contentsOf: page),
              (try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)) != nil else {
            check("7 scratch Live Capture labels", false, "")
            return
        }
        let config = SessionProcessingConfig(
            provider: .gemini, model: LLMProvider.gemini.models[0], thinkingLevel: .low, apiKey: "",
            taggingMode: .none, rotationMode: .off, mergeDocuments: false, outputDirectory: scratch,
            customOCRPrompt: "", imageScale: 1.0, standardImageMB: 2.0, ocrWorkerCount: 1,
            tagVocabulary: [], gateway: gateway, outputImageFile: false, pdfImageMB: 2.0,
            exportedImageMB: 2.0, textColumns: 1, localAgent: nil, visionTextLLM: nil,
            keepPreservationCopies: false)
        let session = CaptureSession()
        session._recoveryTestBeginLive(config: config, stagingDir: staging)
        session.liveProcessor._testFinalizeTasks = []
        LiveCaptureProcessor._recoveryTestOCRStub = OCRResult(text: "", classification: nil, errorMessage: nil,
                                                              errorCode: nil)
        defer { LiveCaptureProcessor._recoveryTestOCRStub = nil }
        _ = session.ingest(jpeg: jpeg, groupId: "Blank", seq: 1, type: .box, quality: nil,
                           year: nil, month: nil, deviceName: "TestPhone")
        _ = session.ingest(jpeg: jpeg, groupId: "Edited", seq: 2, type: .box, quality: nil,
                           year: nil, month: nil, deviceName: "TestPhone")
        await session.liveProcessor._testAwaitFinalizes()
        var userFields = session.containerFields["Edited"] ?? ContainerFieldSet()
        userFields[.container] = ContainerValue("Box 66", source: .user)
        _ = session.applyContainerFields(groupId: "Edited", fields: userFields)
        await session.liveProcessor.runDeferredGemmaLabelBatch()
        check("7 Live Capture fills its unedited blank at Finish and keeps the user number",
              session.containerFields["Blank"]?[.container]?.value == "Carton 7B"
                && session.containerFields["Blank"]?[.container]?.reader == ContainerLabelCapture.qwenBoxReader
                && session.containerFields["Edited"]?[.container] == userFields[.container]
                && session.liveProcessor.deferredGemmaLabelGroups.isEmpty, "")
    }

    /// The requests the contract's stand-in for the user's mlx-vlm server received: each one's model and port.
    private final class ServerHits: @unchecked Sendable {
        private let lock = NSLock()
        private var hits: [(model: String, port: Int?)] = []
        func add(_ request: URLRequest) {
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            lock.withLock { hits.append((body?["model"] as? String ?? "", request.url?.port)) }
        }
        var models: [String] { lock.withLock { hits.map(\.model) } }
        var ports: [Int?] { lock.withLock { hits.map(\.port) } }
    }

    /// The physical-Mac proof, under the heavy lock: a fresh install into an empty scratch root (uv, Python and mlx-vlm
    /// from the network; the weights from a scratch store `test-local-models.sh` was handed, or the network), then a
    /// rendered scratch page read through the app's client. Each line of the page must come back. Never the corpus.
    static func realInstallAndRead(scratch: URL, store: URL?,
                                   model m: ManagedOCRModel = .qwen3VL8B,
                                   matchedPages: URL? = nil, itemDocument: URL? = nil) async -> [(String, Bool, String)] {
        var out: [(String, Bool, String)] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { out.append(("W49 " + name, ok, detail)) }
        let root = scratch.resolvingSymlinksInPath()
        guard KeychainHelper.isHeadlessTestMode, ["/tmp", "/private/tmp"].contains(root.deletingLastPathComponent().path),
              root.lastPathComponent.hasPrefix("w49-ocr-runtime."),
              (try? FileManager.default.contentsOfDirectory(atPath: root.path))?.isEmpty == true else {
            check("managed OCR proof: an empty scratch root under /tmp", false, root.path)
            return out
        }
        if let store {
            // A store of hard links to the pinned snapshot's files (made by the caller), moved in: the proof needs no
            // second 5.8 GB on this disk, and the download step still checks every file against the pinned revision.
            try? FileManager.default.createDirectory(at: root.appending(path: "model-store"), withIntermediateDirectories: true)
            try? FileManager.default.moveItem(at: store, to: root.appending(path: "model-store/hub"))
        }
        let s = LocalModelSupervisor.forTest(root: root)
        defer { s.stopAll() }
        var steps: [String] = []
        let started = ContinuousClock.now
        do {
            try await s.install(m.model) { step in
                let name = switch step { case .waiting: "waiting"; case .software: "software"; case .model: "model" }
                if steps.last != name { steps.append(name) }
            }
        } catch {
            check("managed OCR proof: the fresh install finishes", false, "\(error) after \(steps)")
            return out
        }
        let installSeconds = (ContinuousClock.now - started).components.seconds
        check("managed OCR proof: the fresh install finishes", s.isInstalled(m.model), "\(steps), \(installSeconds) s")
        let lines = ["Department of the Treasury", "Washington, March 4, 1968", "Dear Mr. Petersen:",
                     "Thank you for your letter about the archive."]
        let page = root.appending(path: "scratch-page.jpg")
        let image = NSImage(size: NSSize(width: 1200, height: 900))
        image.lockFocus()
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 1200, height: 900).fill()
        for (i, line) in lines.enumerated() {
            (line as NSString).draw(at: NSPoint(x: 80, y: 760 - i * 90),
                                    withAttributes: [.font: NSFont(name: "Times New Roman", size: 44) ?? .systemFont(ofSize: 44),
                                                     .foregroundColor: NSColor.black])
        }
        image.unlockFocus()
        if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) { try? jpeg.write(to: page) }
        let suite = ThrowawayDefaults.name("w49-managed-ocr-real")
        let d = UserDefaults(suiteName: suite)!
        defer { ThrowawayDefaults.discard(suite) }
        guard let config = GatewayConfig.managed(m, d, root: root) else {
            check("managed OCR proof: the installed model makes a gateway", false)
            return out
        }
        LocalModelSupervisor.testOverride = s
        defer { LocalModelSupervisor.testOverride = nil }
        guard let reader = try? PageReaders.reader(provider: .openai, model: config.asLLMModel(), apiKey: config.apiKey,
                                                   thinkingLevel: nil, gateway: config, newspaperLayout: false) else {
            check("managed OCR proof: the installed gateway makes a page reader", false)
            return out
        }
        let readStarted = ContinuousClock.now
        let result: PageReading<OCRResult>?
        let readError: String?
        do {
            result = try await reader.read(PageReaderInput(imageURL: page))
            readError = nil
        } catch {
            result = nil
            readError = "\(error)"
        }
        let readSeconds = (ContinuousClock.now - readStarted).components.seconds
        let text = result?.text ?? ""
        let missing = lines.filter { !text.localizedCaseInsensitiveContains($0) }
        let errDetail = [readError, result?.detail.errorCode, result?.detail.errorMessage].compactMap { $0 }.joined(separator: " / ")
        check("managed OCR proof: the scratch page reads through the app's page reader", !text.isEmpty && missing.isEmpty,
              "\(readSeconds) s; missing \(missing); err=\(errDetail); text \(text.prefix(300))")
        var matchedRoot: URL?
        if let matchedPages {
            do {
                matchedRoot = try await measureOvisPanel(matchedPages, gateway: config)
                check("matched OvisOCR3 app reads saved", true)
            } catch {
                let failure = error as NSError
                check("matched OvisOCR3 app reads saved", false, "\(failure.domain) \(failure.code)")
            }
        }
        s.stopAll()
        try? await Task.sleep(for: .seconds(4))
        let gb = Double(s.lastPeakBytes) / 1_073_741_824
        let dlBytes = s.downloadedBytes(m.model)
        let dlGB = Double(dlBytes) / 1_000_000_000
        let dlGiB = Double(dlBytes) / 1_073_741_824
        out.append((String(format: "NOTE managed OCR (%@) install %d s, download %.2f GB (%.2f GiB), first read %d s (model load included), peak %.2f GB",
                           m.shortID, Int(installSeconds), dlGB, dlGiB, Int(readSeconds), gb), true, ""))
        if let matchedRoot {
            do {
                let metrics = try JSONEncoder().encode([
                    "install_s": Double(installSeconds), "download_bytes": Double(dlBytes),
                    "cold_read_s": Double(readSeconds), "peak_worker_gib": gb,
                ])
                try metrics.write(to: matchedRoot.appendingPathComponent("metrics.json"), options: .atomic)
            } catch {
                check("matched OvisOCR3 app metrics saved", false, String(describing: type(of: error)))
            }
        }
        check("managed OCR proof: the worker peaks under the 10 GB ceiling", s.lastPeakBytes > 0
              && gb < LocalModelSupervisor.memoryCeilingGB, String(format: "%.2f GB", gb))
        if let itemDocument {
            out += await realItemFieldImagePeak(itemDocument, supervisor: s)
        }
        return out
    }

    /// W52.proc-mac-item-fields-six-page-cap: one real document's item-field image half through the app's own call, in a
    /// fresh worker, and that worker's lifetime peak. The folder holds the pages as `NN.jpg`, each with its Vision text
    /// as `NN.txt`, and is only read.
    private static func realItemFieldImagePeak(_ directory: URL, supervisor s: LocalModelSupervisor) async -> [(String, Bool, String)] {
        var out: [(String, Bool, String)] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { out.append(("W52 " + name, ok, detail)) }
        let root = directory.resolvingSymlinksInPath()
        let jpegs = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard ["/tmp", "/private/tmp"].contains(root.deletingLastPathComponent().path),
              root.lastPathComponent.hasPrefix("w52-item-doc."), jpegs.count > ItemFieldExtractor.macHeadPages + ItemFieldExtractor.tailPages else {
            check("item-field peak proof: a document of more than six pages under /tmp", false, "\(root.path), \(jpegs.count) pages")
            return out
        }
        let texts = jpegs.map { (try? String(contentsOf: $0.deletingPathExtension().appendingPathExtension("txt"), encoding: .utf8)) ?? "" }
        s.stopAll()
        let started = ContinuousClock.now
        let result = await ItemFieldExtractor.extract(
            ItemFieldExtractor.Input(texts: texts, pages: jpegs.map { (url: $0, rotation: 0) }), via: .mac)
        let seconds = (ContinuousClock.now - started).components.seconds
        var image: ItemFieldExtractor.Reading?
        if case let .mac(read, _) = result?.outcome { image = read }
        s.stopAll()
        try? await Task.sleep(for: .seconds(4))
        let peak = s.lastPeakBytes
        out.append((String(format: "NOTE item-field image half, %d-page document (first %d + last %d sent): %d s (model load included), worker peak %.0f MB (%.2f GiB)",
                           jpegs.count, ItemFieldExtractor.macHeadPages, ItemFieldExtractor.tailPages, Int(seconds),
                           Double(peak) / 1_000_000, Double(peak) / 1_073_741_824), true, ""))
        check("item-field peak proof: the image half answers", image != nil, "\(String(describing: result?.outcome))")
        check("item-field peak proof: the worker peaks under the 10 GB ceiling",
              peak > 0 && Double(peak) / 1_073_741_824 < LocalModelSupervisor.memoryCeilingGB, "\(peak) bytes")
        return out
    }

    /// The coexistence measurement uses the real worker with Processor open and writes only to the test's scratch pack.
    private static func measureOvisPanel(_ directory: URL, gateway: GatewayConfig) async throws -> URL {
        let root = directory.resolvingSymlinksInPath()
        guard ["/tmp", "/private/tmp"].contains(root.deletingLastPathComponent().path),
              root.lastPathComponent.hasPrefix("w46-ovis-matched.") else { throw CocoaError(.fileWriteNoPermission) }
        let previous = PageKindRouting.managedGatewayOverride
        PageKindRouting.managedGatewayOverride = { $0 == .ovisOCR3 ? gateway : nil }
        defer { PageKindRouting.managedGatewayOverride = previous }
        let vision = LLMModel.appleVisionModels[0]
        let choice = PageKindRouting.Choice(provider: .appleVision, modelID: gateway.modelID, reason: .override)
        let routed = PageKindRouting.reader(.init(kind: nil, choice: choice), provider: .appleVision,
                                            model: vision, apiKey: "", thinkingLevel: nil, imageScale: 1)
        guard routed.gateway?.managedOCR == .ovisOCR3, routed.record.reason == .override,
              let imageLimit = ManagedOCRModel.ovisOCR3.pick.maxImageSide else { throw CocoaError(.featureUnsupported) }
        let reader = try PageReaders.reader(provider: routed.provider, model: routed.model, apiKey: routed.apiKey,
                                            thinkingLevel: routed.thinkingLevel, gateway: routed.gateway, newspaperLayout: false)
        let pages = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !pages.isEmpty else { throw CocoaError(.fileReadNoSuchFile) }
        for page in pages {
            let image = page.resolvingSymlinksInPath()
            guard image.deletingLastPathComponent().path == root.path else { throw CocoaError(.fileReadNoPermission) }
            guard ImageEncoding.loadImageAsJPEG(url: image, maxDimension: imageLimit) == (try Data(contentsOf: image)) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let start = ContinuousClock.now
            let row: [String: Any]
            do {
                let read = try await reader.read(PageReaderInput(imageURL: image))
                row = ["text": read.text ?? "", "finish": read.detail.errorCode ?? "stop", "wall_s": read.seconds]
            } catch {
                let elapsed = start.duration(to: .now).components
                row = ["text": "", "finish": "transport_error",
                       "wall_s": Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18]
            }
            try JSONSerialization.data(withJSONObject: row)
                .write(to: image.deletingPathExtension().appendingPathExtension("json"), options: .atomic)
        }
        return root
    }

    /// Physical-Mac proof for W49.proc-managed-item-fields-text: installs Qwen3.5 4B into an empty scratch root and
    /// runs the Mac item-field text prompt through `LocalModelWorker.py` (text-only, `images = []`) via
    /// `ManagedOCRModel.sendItemFieldTextCall`, confirming it returns a valid publication date under the memory ceiling.
    static func realInstallAndReadItemFieldText(scratch: URL, store: URL?) async -> [(String, Bool, String)] {
        var out: [(String, Bool, String)] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { out.append(("W49 " + name, ok, detail)) }
        let root = scratch.resolvingSymlinksInPath()
        guard KeychainHelper.isHeadlessTestMode, ["/tmp", "/private/tmp"].contains(root.deletingLastPathComponent().path),
              root.lastPathComponent.hasPrefix("w49-item-text."),
              (try? FileManager.default.contentsOfDirectory(atPath: root.path))?.isEmpty == true else {
            check("managed item-field text proof: an empty scratch root under /tmp", false, root.path)
            return out
        }
        if let store {
            try? FileManager.default.createDirectory(at: root.appending(path: "model-store"), withIntermediateDirectories: true)
            try? FileManager.default.moveItem(at: store, to: root.appending(path: "model-store/hub"))
        }
        let s = LocalModelSupervisor.forTest(root: root)
        defer { s.stopAll() }
        let model = LocalModelSupervisor.qwen35_4b
        let started = ContinuousClock.now
        do {
            try await s.install(model) { _ in }
        } catch {
            check("managed item-field text proof: install finishes", false, "\(error)")
            return out
        }
        let installSeconds = (ContinuousClock.now - started).components.seconds
        check("managed item-field text proof: install finishes", s.isInstalled(model), "\(installSeconds) s")
        LocalModelSupervisor.testOverride = s
        defer { LocalModelSupervisor.testOverride = nil }
        let sample = "[page 1 of 1]\nTHE DAILY CHRONICLE\nMarch 14, 1968\nBy Sarah Miller\nSENATE APPROVES ARCHIVE BILL\nWashington — The Senate passed the bill yesterday."
        let prompt = ItemFieldExtractor.macPrompt(marked: sample, images: false)
        var body: [String: Any] = [
            "model": ItemFieldExtractor.macTextModel, "temperature": 0, "max_tokens": ItemFieldExtractor.macMaxTokens,
            "messages": [["role": "user", "content": prompt]],
        ]
        LocalModelRoute.applyReasoningOff(&body)
        var req = URLRequest(url: URL(string: LocalModelRoute.Server.mlxVLM.baseURL + "/chat/completions")!,
                             timeoutInterval: LocalModelRoute.requestTimeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer " + LocalModelRoute.placeholderKey, forHTTPHeaderField: "Authorization")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let readStarted = ContinuousClock.now
        let rawReply: String
        do {
            let (data, resp) = try await ManagedOCRModel.sendItemFieldTextCall(req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let choices = json["choices"] as? [[String: Any]]
            let content = (choices?.first?["message"] as? [String: Any])?["content"] as? String ?? ""
            rawReply = code == 200 ? content : "HTTP \(code): \(String(decoding: data, as: UTF8.self).prefix(200))"
        } catch {
            rawReply = "ERR: \(error)"
        }
        let readSeconds = (ContinuousClock.now - readStarted).components.seconds
        let parsed = ItemFieldExtractor.parse(rawReply)
        check("managed item-field text proof: Qwen3.5 4B reads publication date through app worker",
              parsed?.publicationDate == "1968-03-14",
              "\(readSeconds) s; parsed=\(String(describing: parsed?.publicationDate)) kind=\(String(describing: parsed?.kind)) raw=\(rawReply.prefix(250))")
        s.stopAll()
        try? await Task.sleep(for: .seconds(4))
        let gb = Double(s.lastPeakBytes) / 1_073_741_824
        let dlBytes = s.downloadedBytes(model)
        out.append((String(format: "NOTE managed item-field text (qwen35-4b) install %d s, download %.2f GB (%.2f GiB), first read %d s (model load included), peak %.2f GB",
                           Int(installSeconds), Double(dlBytes) / 1_000_000_000, Double(dlBytes) / 1_073_741_824,
                           Int(readSeconds), gb), true, ""))
        check("managed item-field text proof: worker peaks under 10 GB ceiling",
              s.lastPeakBytes > 0 && gb < LocalModelSupervisor.memoryCeilingGB, String(format: "%.2f GB", gb))
        return out
    }
}
#endif
