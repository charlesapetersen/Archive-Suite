#if DEBUG // W40.a5: a test driver/contract, compiled out of Release
import AppKit
import Foundation
import ProcessorCore
import os
import SwiftUI

/// Headless, $0 self-test of the review of flagged boundaries and the window stage in the pipeline
/// (W36.seg-opt-review), gated by `SEGMENTATION_REVIEW_TEST=1` (does nothing in normal use). No model call, no
/// external network, no window, and no write outside scratch directories. The local Resume check uses loopback
/// stand-ins and a scratch journal. Run by `scripts/test-segmentation-review.sh`.
///
/// What has to be true:
///   1. Who segments: every tagging mode × approach resolves to the plan Part 3 §1 (as decided here) names.
///   2. Keep / Split / Join → the gap's decision; the classifications a run's proposals and answers make (a
///      label photo stays a label, the first page starts a document); the flagged items, "Done" only when every
///      gap is answered, the recorded answers keyed by page, the count line and the skim note from the figures.
///   3. A run whose model stopped part-way: the gaps no window answered are flagged with confidence 0.
///   4. The run's manifest keeps the approach, the window answers and the gap answers through JSON, and adding
///      them leaves the run's fingerprint unchanged.
///   5. The stage, driven end to end on six synthetic pages: box/folder confirmation, the windows (three, as
///      the bench's 7/3 layout gives six pages), the one flagged gap answered Split, the skim with its note and
///      the checked page, then the classifications in the jobs and the count line.
///   6. A resume with the manifest's answers asks the model nothing and offers the gap already answered.
///   7. A usage limit asks; "check the rest myself" flags every gap the model did not answer.
///   8. Each window's answer is in the manifest as soon as it lands, so a run killed mid-windows resumes asking
///      only the windows that had not answered.
///   9. An enclosure keeps its OCR-proposed cover through windows that agree; windows that split the cover drop
///      it, and document review offers the documents before it to name the cover (owner call 33): blank leaves
///      none, a named one is the cover, and the choice is saved and survives a resume.
@MainActor
enum SegmentationReviewTestDriver {
    private static var didRun = false

    static func runIfRequested() {
        guard !didRun, ProcessInfo.processInfo.environment["SEGMENTATION_REVIEW_TEST"] == "1" else { return }
        didRun = true
        Task { @MainActor in
            let env = ProcessInfo.processInfo.environment
            let state = OCRProcessor.pendingStateDirectoryFromEnvironment.standardizedFileURL.resolvingSymlinksInPath()
            let real = OCRProcessor.realPendingStateDirectory().standardizedFileURL.resolvingSymlinksInPath()
            guard let report = env["SEGMENTATION_REVIEW_TEST_OUT"],
                  state.path != real.path,
                  state.deletingLastPathComponent().path == URL(fileURLWithPath: report)
                    .deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path else {
                check("segmentation test recovery journals are isolated next to the report", false)
                finish()
                return
            }
            await checkLocalConnectionOnResume(in: URL(fileURLWithPath: report).deletingLastPathComponent())
            await run()
            finish()
        }
    }

    private static var lines: [String] = []
    private static var failures = 0

    private static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        if ok { lines.append("PASS \(name)") } else {
            failures += 1
            lines.append("FAIL \(name) \(detail())")
        }
    }

    private static func eq<T: Equatable>(_ name: String, _ got: T, _ want: T) {
        check(name, got == want, "got \(got) want \(want)")
    }

    /// A value a spawned stage task sets and the driver polls, both on the main actor.
    @MainActor final class Box<T> { var value: T? }

    // MARK: - The recorded transport

    /// Answers every window from a fixed verdict per gap (keyed by the 1-based page before it), page 1 a folder.
    final class FakeTransport: WindowTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var _calls: [[Int]] = []
        var calls: [[Int]] { lock.withLock { _calls } }
        let verdicts: [Int: (String, Double)]
        let failWith: WindowTransportError?

        init(verdicts: [Int: (String, Double)], failWith: WindowTransportError? = nil) {
            self.verdicts = verdicts
            self.failWith = failWith
        }

        func send(_ r: WindowRequest) async throws -> String {
            lock.withLock { _calls.append(r.pageNumbers) }
            if let failWith { throw failWith }
            let pages = r.pageNumbers.map { ["page": $0, "kind": $0 == 1 ? "folder" : "document"] as [String: Any] }
            let gaps = r.pageNumbers.dropLast().map { n -> [String: Any] in
                let (d, c) = verdicts[n] ?? ("new", 0.99)
                return ["between": [n, n + 1], "decision": d, "confidence": c, "cue": "cue \(n)"]
            }
            let data = try JSONSerialization.data(withJSONObject: ["pages": pages, "boundaries": gaps])
            return String(decoding: data, as: UTF8.self)
        }
    }

    /// Uses the paid-batch harness's redirected journal and the normal Resume entry point.
    static func checkPaidBatchResume(in directory: URL, check: (String, Bool) -> Void) async {
        let urls = (0..<6).map { directory.appendingPathComponent("batch-page-\($0).jpg") }
        let relative = "Box 17/Folder 8"
        let treeFolder = directory.appendingPathComponent(relative, isDirectory: true)
        var outputs = urls.map { $0.deletingPathExtension().appendingPathExtension("pdf") }
        outputs[0] = treeFolder.appendingPathComponent(outputs[0].lastPathComponent)
        let jpeg = syntheticJPEG()
        let model = LLMModel.geminiModels[0]
        let collector = makeProcessor(urls: urls)
        var results: [String: OCRResult] = [:]
        do {
            try FileManager.default.createDirectory(at: treeFolder, withIntermediateDirectories: true)
            for (index, url) in urls.enumerated() {
                try jpeg.write(to: url)
                guard let result = collector.jobs[index].result else {
                    check("26 scratch OCR result is available", false)
                    return
                }
                try PDFGenerator().generate(imageURL: url, result: result, model: model,
                                            outputURL: outputs[index], textLayer: nil)
                results[String(index)] = result
            }
        } catch {
            check("26 batch segmentation scratch files created", false)
            return
        }
        NetworkSession.testTransport = { _ in throw URLError(.unsupportedURL) }
        defer {
            NetworkSession.testTransport = nil
            OCRProcessor.deletePendingBatch()
            let catalogue = OCRProcessor()
            catalogue.dismissPendingRun()
        }
        let treePDF = try? Data(contentsOf: outputs[0])
        let id = "batches/segmentation-resume"
        var batch = OCRProcessor.PendingBatch(
            batchId: id, provider: .gemini, model: model,
            thinkingLevel: nil, fileURLs: urls, outputDirectory: directory, enableTagging: true,
            sendPreviousImage: false, submittedAt: Date(),
            runFingerprint: OCRProcessor.runFingerprint(
                files: urls, outputDirectory: directory, taggingMode: .automatic,
                enableTagging: true, batchMode: true, preserveInputOrder: true),
            lifecycleVersion: OCRProcessor.PendingBatch.currentLifecycleVersion,
            consumedChunkIds: [id], completedResults: results,
            completedOutputPaths: Dictionary(uniqueKeysWithValues: outputs.enumerated().map {
                (String($0.offset), $0.element.path)
            }))
        batch.segmentationApproach = .claude
        batch.outputSubfolders = [urls[0].standardizedFileURL.path: relative]
        collector.activePendingBatch = OCRProcessor.savePendingBatch(batch)
        guard collector.activePendingBatch != nil else {
            check("26 scratch batch journal saved", false)
            return
        }
        await collector.pollBatchUntilComplete(batchId: id, provider: .gemini, model: model, thinkingLevel: nil,
                                               apiKey: "batch-segmentation-fixture-not-a-key", fileURLs: urls,
                                               outputDirectory: directory, pollInterval: .zero)
        guard let collected = collector.activePendingBatch, collected.resultsCollected == true else {
            check("26 the poll records that OCR collection is complete", false)
            return
        }
        check("26 the poll records that OCR collection is complete", true)
        batch = collected
        guard let options = SegmentationOptionsStore.shared,
              let spec = try? options.spec(for: .claude),
              let seeded = try? await WindowSegmenter(transport: FakeTransport(verdicts: [:]))
                .segment(pages: urls.map { _ in PageInput(jpeg: jpeg, text: "text") },
                         photoKinds: [.folder, nil, nil, nil, nil, nil], approach: spec)
        else {
            check("26 batch segmentation fixture prepared", false)
            return
        }
        let firstWindow = [1, 2, 3, 4]
        batch.segmentationWindows = seeded.answered.filter { $0.key.start == 0 && $0.key.end == 4 }
        guard OCRProcessor.savePendingBatch(batch) != nil else {
            check("26 batch segmentation fixture saved", false)
            return
        }

        let limited = FakeTransport(verdicts: [:], failWith: .usageLimit(reset: nil, message: "fixture limit"))
        let stopped = startBatchResume(transport: limited, staleGrouping: Array(repeating: true, count: urls.count))
        if await waitFor({ stopped.processor.awaitingBoxFolderConfirmation }) {
            stopped.processor.confirmBoxFolderReview()
        }
        let canStop = await waitFor { stopped.processor.windowStopPrompt?.canResumeLater == true }
        check("26 a resumed paid batch opens its saved segmenter and offers Stop at a usage limit", canStop)
        check("26 Resume preserves the recorded output and uses its private tree working copy",
              stopped.processor.outputURLMap[urls[0]].map { working in
                  working != outputs[0] && stopped.processor.catalogueRun?.contains(working) == true
                      && working.deletingLastPathComponent().lastPathComponent == treeFolder.lastPathComponent
                      && (try? Data(contentsOf: outputs[0])) == treePDF
              } == true)
        check("26 a saved window was reused", limited.calls.count == 2 && !limited.calls.contains(firstWindow))
        if canStop { stopped.processor.answerWindowStop(.stop) } else { stopped.processor.cancel() }
        await stopped.task.value
        check("26 Stop keeps the on-disk journal and offers Resume",
              stopped.processor.activePendingBatch == nil && stopped.processor.pendingBatchInfo != nil)
        let retained = OCRProcessor._testReadPendingBatch(from: OCRProcessor.pendingBatchURL)
        check("26 the paid batch retains its saved choice and windows",
              retained?.segmentationApproach == .claude && retained?.segmentationWindows == batch.segmentationWindows)

        let rest = FakeTransport(verdicts: [4: ("continue", 0.6)])
        let resumed = startBatchResume(transport: rest)
        if await waitFor({ resumed.processor.awaitingBoxFolderConfirmation }) {
            resumed.processor.confirmBoxFolderReview()
        }
        let flagged = await waitFor { resumed.processor.awaitingFlaggedReview }
        check("26 Resume finishes the remaining two windows",
              flagged && rest.calls.count == 2 && !rest.calls.contains(firstWindow))
        if flagged {
            for index in resumed.processor.flaggedGapItems.indices {
                let item = resumed.processor.flaggedGapItems[index]
                resumed.processor.setFlaggedGapAnswer(.split, for: item, at: index)
            }
            resumed.processor.confirmFlaggedReview()
            check("26 the batch reaches the skim", await waitFor { resumed.processor.awaitingDocumentReview })
        }
        resumed.processor.cancel()
        await resumed.task.value
        let reviewed = OCRProcessor._testReadPendingBatch(from: OCRProcessor.pendingBatchURL)
        check("26 all windows and the flagged answers survive a journal round trip",
              reviewed?.segmentationWindows?.count == 3 && reviewed?.segmentationAnswers?[urls[4].path] == .split)
        if var reviewed {
            reviewed.segmentationAnswers = nil
            check("26 the journal rejects changed review answers", !OCRProcessor.pendingBatchIsSelfConsistent(reviewed))
            reviewed = OCRProcessor.batchByReopeningMissingOutputs(reviewed, fileExists: { $0 != outputs[0].path })
            check("26 a missing output reopens OCR collection without discarding segmentation windows",
                  reviewed.resultsCollected == nil && reviewed.segmentationWindows?.count == 3)
        }

        let silent = FakeTransport(verdicts: [:], failWith: .fatal("saved windows should suffice"))
        let reloaded = startBatchResume(transport: silent)
        let reopened = await waitFor { reloaded.processor.awaitingDocumentReview }
        check("26 after relaunch the batch reopens the skim with the saved windows and flagged answer",
              reopened && silent.calls.isEmpty
              && reloaded.processor.flaggedGapItems.contains { $0.rightURL == urls[4] && $0.answer == .split })
        reloaded.processor.cancel()
        await reloaded.task.value
    }

    /// Replay S-069 through the actual Resume entry points with one of three windows already on disk.
    static func checkChatGPTConnectionOnResume(in directory: URL, check: (String, Bool) -> Void) async {
        let fm = FileManager.default
        let dir = directory.appendingPathComponent("chatgpt-resume", isDirectory: true)
        let urls = (1...6).map { dir.appendingPathComponent("page-\($0).jpg") }
        let outputs = urls.map { $0.deletingPathExtension().appendingPathExtension("pdf") }
        let codex = dir.appendingPathComponent("codex-fixture")
        let codexLog = codex.appendingPathExtension("log")
        let jpeg = syntheticJPEG()
        let model = LLMModel.geminiModels[0]
        let builder = makeProcessor(urls: urls)
        var results: [String: OCRResult] = [:]

        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for (index, url) in urls.enumerated() {
                try jpeg.write(to: url)
                guard let result = builder.jobs[index].result else { throw CocoaError(.fileWriteUnknown) }
                try PDFGenerator().generate(imageURL: url, result: result, model: model,
                                            outputURL: outputs[index], textLayer: nil)
                results[String(index)] = result
            }
            try """
            #!/bin/sh
            case "$*" in *"login status"*) echo "Logged in using ChatGPT" >&2; exit 0 ;; esac
            printf '%s\\n' "$*" >> '\(codexLog.path)'
            cat > /dev/null
            sleep 1
            echo 'ERROR: 403 fixture stop' >&2
            exit 1
            """.write(to: codex, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: codex.path)
        } catch {
            check("S-069 synthetic replay files created", false)
            return
        }

        guard let options = SegmentationOptionsStore.shared,
              let spec = try? options.spec(for: .openai),
              let seeded = try? await WindowSegmenter(transport: FakeTransport(verdicts: [:]))
                .segment(pages: urls.map { _ in PageInput(jpeg: jpeg, text: "text") },
                         photoKinds: [.folder, nil, nil, nil, nil, nil], approach: spec),
              let first = seeded.answered.keys.min(by: { $0.start < $1.start }),
              seeded.answered.count == 3 else {
            check("S-069 three ChatGPT windows prepared", false)
            return
        }
        let saved = seeded.answered.filter { $0.key == first }
        let remainingClaude = SegmentationRow.make(.mix, options: options, pageCount: urls.count,
                                                   routes: SegmentationRoutes(hasAnthropicKey: true),
                                                   requiredProviders: [.anthropic])
        check("S-104 estimated spend still covers an outstanding Claude voter after ChatGPT is done",
              remainingClaude.canRun && (remainingClaude.apiDollars ?? 0) > 0)
        let unansweredAttachments = Set(seeded.answered.keys.filter { $0 != first }.map { key in
            (key.start..<key.end).map { WindowPromptRenderer.fileName($0 + 1) }
        })
        let paths = Dictionary(uniqueKeysWithValues: outputs.enumerated().map { (String($0.offset), $0.element.path) })
        let id = "batches/chatgpt-resume"
        var batch = OCRProcessor.PendingBatch(
            batchId: id, provider: .gemini, model: model, thinkingLevel: nil, fileURLs: urls, outputDirectory: dir,
            enableTagging: true, sendPreviousImage: false, submittedAt: Date(),
            runFingerprint: OCRProcessor.runFingerprint(files: urls, outputDirectory: dir, taggingMode: .automatic,
                                                        enableTagging: true, batchMode: true, preserveInputOrder: true),
            lifecycleVersion: OCRProcessor.PendingBatch.currentLifecycleVersion, consumedChunkIds: [id],
            completedResults: results, completedOutputPaths: paths)
        batch.segmentationApproach = .openai
        batch.resultsCollected = true
        batch.segmentationWindows = saved
        batch.chatGPTWindowRoute = .codexCLI

        builder.activeChatGPTWindowRoute = .codexCLI
        var runtime = builder.makePendingRunSnapshot(imageScale: 1, gatewayConfig: nil)
        runtime.segmentationApproach = .openai
        runtime.rotationMode = .off
        var run = OCRProcessor.PendingRun(
            provider: .gemini, model: model, thinkingLevel: nil, fileURLs: urls, outputDirectory: dir,
            enableTagging: true, enableCollectionSegmentation: false, confirmCollectionIDs: false,
            reviewDocumentSegmentation: false, preOCRedInput: false, previousTextCharCount: 0,
            sendPreviousImage: false, customPrompt: nil, startedAt: Date(), gatewayConfig: nil,
            completedResults: results, runFingerprint: nil, exportOriginals: false, localAgent: nil,
            runtimeConfig: runtime)
        run.completedOutputPaths = paths
        run.segmentationWindows = saved
        run.runFingerprint = OCRProcessor.pendingRunFingerprintV2(run)
        var changedRun = run
        changedRun.runtimeConfig?.chatGPTWindowRoute = .apiKey
        check("S-069 ordinary journal identity covers the route", !OCRProcessor.pendingRunIsSelfConsistent(changedRun))

        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var arguments = original
        arguments[DefaultsKeys.segmentationChatGPTRoute] = ChatGPTRoute.apiKey.rawValue
        arguments[DefaultsKeys.localAgentTool] = LocalAgentTool.codex.rawValue
        arguments[DefaultsKeys.localAgentBinaryPath] = codex.path
        arguments["APBatchResumeOpenAIStandIn"] = true
        defaults.setVolatileDomain(arguments, forName: domain)
        final class Requests: Sendable {
            let paths = OSAllocatedUnfairLock(initialState: [String]())
        }
        let requests = Requests()
        NetworkSession.testTransport = { request in
            let path = request.url?.path ?? ""
            requests.paths.withLock { $0.append(path) }
            try await Task.sleep(for: .milliseconds(250))
            throw WindowTransportError.fatal("stubbed API response")
        }
        defer {
            NetworkSession.testTransport = nil
            defaults.setVolatileDomain(original, forName: domain)
            OCRProcessor.deletePendingBatch()
            OCRProcessor().dismissPendingRun()
        }
        guard NetworkSession.testTransportIsActive, CodexWindowTransport.binaryPath() == codex.path,
              KeychainHelper.exists(account: LLMProvider.openai.rawValue) else {
            check("S-069 all credentials and requests are stubbed", false)
            return
        }

        func replay(label: String, paidBatch: Bool, legacy: Bool = false, approve: Bool = false) async {
            OCRProcessor.deletePendingBatch()
            OCRProcessor().dismissPendingRun()
            try? fm.removeItem(at: codexLog)
            requests.paths.withLock { $0.removeAll() }
            if paidBatch {
                guard let signed = OCRProcessor.savePendingBatch(batch),
                      OCRProcessor._testReadPendingBatch(from: OCRProcessor.pendingBatchURL)?.chatGPTWindowRoute == .codexCLI
                else { check("S-069 \(label) batch journal saved", false); return }
                var changed = signed
                changed.chatGPTWindowRoute = .apiKey
                check("S-069 batch identity covers the route", !OCRProcessor.pendingBatchIsSelfConsistent(changed))
            } else {
                var snapshot = run
                if legacy {
                    snapshot.runtimeConfig?.chatGPTWindowRoute = nil
                    snapshot.runFingerprint = OCRProcessor.pendingRunFingerprintV2(snapshot)
                }
                guard OCRProcessor.pendingRunIsSelfConsistent(snapshot),
                      OCRProcessor._testWritePendingRun(snapshot, to: OCRProcessor.pendingRunURL) else {
                    check("S-069 \(label) run journal saved", false)
                    return
                }
            }

            let processor = OCRProcessor()
            let task = Task {
                if paidBatch { await processor.resumeBatch(apiKey: "fixture-ocr-key") }
                else { await processor.resumeRun(apiKey: "fixture-ocr-key") }
            }
            processor.processingTask = task
            let prompted = await waitFor {
                if processor.awaitingBoxFolderConfirmation { processor.confirmBoxFolderReview() }
                return processor.windowStopPrompt != nil
            }
            let apiBeforeApproval = requests.paths.withLock { $0 }
            let codexCalls = (try? String(contentsOf: codexLog, encoding: .utf8))?.split(separator: "\n") ?? []
            let attachments = codexCalls.map { line in
                let args = line.split(separator: " ")
                return zip(args, args.dropFirst()).compactMap { flag, path in
                    flag == "--image" ? URL(fileURLWithPath: String(path)).lastPathComponent : nil
                }
            }
            let codexUsedSavedWindows = attachments.count == 2 && Set(attachments) == unansweredAttachments
            check("S-069 \(label) offers billed API with zero API requests before approval",
                  prompted && processor.windowStopPrompt?.offersBilledAPI == true && apiBeforeApproval.isEmpty)
            check("S-069 \(label) \(legacy ? "has no recorded Codex route" : "uses Codex for only the two unanswered windows")",
                  legacy ? codexCalls.isEmpty : codexUsedSavedWindows)
            if prompted, approve {
                processor.answerWindowStop(.useBilledAPI(.openAI))
                let usedAPI = await waitFor { requests.paths.withLock { $0.count >= 2 } }
                check("S-069 explicit approval sends only two OpenAI window requests",
                      usedAPI && requests.paths.withLock { $0 == Array(repeating: "/v1/chat/completions", count: 2) })
                processor.cancel()
            } else if prompted, processor.windowStopPrompt?.canResumeLater == true {
                processor.answerWindowStop(.stop)
            } else {
                processor.cancel()
            }
            await task.value
            let savedBatch = OCRProcessor._testReadPendingBatch(from: OCRProcessor.pendingBatchURL)
            let savedRun = OCRProcessor._testReadPendingRun(from: OCRProcessor.pendingRunURL)
            check("S-069 \(label) keeps the saved connection and window when stopped",
                  processor.activeChatGPTWindowRoute == nil && (paidBatch
                    ? savedBatch?.chatGPTWindowRoute == .codexCLI && savedBatch?.segmentationWindows == saved
                    : savedRun?.runtimeConfig?.chatGPTWindowRoute == (legacy ? nil : .codexCLI)
                        && savedRun?.segmentationWindows == saved))
            if !approve {
                check("S-069 \(label) stops without any API request", requests.paths.withLock { $0.isEmpty })
            }
        }

        await replay(label: "paid-batch Resume", paidBatch: true, approve: true)
        await replay(label: "ordinary Resume", paidBatch: false)
        await replay(label: "older ordinary Resume", paidBatch: false, legacy: true)
    }

    /// Replay a Claude plan run through each real Resume entry point with the Anthropic key selected in Accounts.
    static func checkClaudeConnectionOnResume(in directory: URL, check: (String, Bool) -> Void) async {
        let fm = FileManager.default
        let dir = directory.appendingPathComponent("claude-resume", isDirectory: true)
        let urls = (1...6).map { dir.appendingPathComponent("page-\($0).jpg") }
        let outputs = urls.map { $0.deletingPathExtension().appendingPathExtension("pdf") }
        let mixedSource = dir.appendingPathComponent("source.pdf")
        let claude = dir.appendingPathComponent("claude-fixture")
        let claudeLog = claude.appendingPathExtension("log")
        let claudeAuth = claude.appendingPathExtension("auth")
        let jpeg = syntheticJPEG()
        let gemini = LLMModel.geminiModels[0]
        let builder = makeProcessor(urls: urls)
        let results = Dictionary(uniqueKeysWithValues: builder.jobs.enumerated().compactMap { index, job in
            job.result.map { (String(index), $0) }
        })
        let paths = Dictionary(uniqueKeysWithValues: outputs.enumerated().map { (String($0.offset), $0.element.path) })
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for (index, url) in urls.enumerated() {
                try jpeg.write(to: url)
                guard let result = results[String(index)] else { throw CocoaError(.fileWriteUnknown) }
                try PDFGenerator().generate(imageURL: url, result: result, model: gemini,
                                            outputURL: outputs[index], textLayer: nil)
            }
            try fm.copyItem(at: outputs[0], to: mixedSource)
            try """
            #!/bin/sh
            if [ "$1" = auth ]; then
                if [ -f '\(claudeAuth.path)' ]; then
                    cat '\(claudeAuth.path)'
                else
                    echo '{"loggedIn":true,"apiProvider":"firstParty","authMethod":"claude.ai"}'
                fi
                exit 0
            fi
            printf '%s\\n' "$(printf '%s ' *.jpg)" >> '\(claudeLog.path)'
            cat > /dev/null
            sleep 1
            echo 'not logged in (fixture stop)' >&2
            exit 1
            """.write(to: claude, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: claude.path)
        } catch {
            check("S-104 synthetic replay files created (\(error.localizedDescription))", false)
            return
        }
        guard let spec = try? SegmentationOptionsStore.shared?.spec(for: .claude),
              let seeded = try? await WindowSegmenter(transport: FakeTransport(verdicts: [:]))
                .segment(pages: urls.map { _ in PageInput(jpeg: jpeg, text: "text") },
                         photoKinds: [.folder, nil, nil, nil, nil, nil], approach: spec),
              let first = seeded.answered.keys.min(by: { ($0.start, $0.end) < ($1.start, $1.end) }),
              seeded.answered.count == 3 else {
            check("S-104 three Claude windows prepared", false)
            return
        }
        let saved = seeded.answered.filter { $0.key == first }

        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var arguments = original
        arguments[DefaultsKeys.localAgentTool] = LocalAgentTool.claude.rawValue
        arguments[DefaultsKeys.localAgentBinaryPath] = claude.path
        arguments["APBatchResumeAnthropicStandIn"] = true
        let requests = OSAllocatedUnfairLock(initialState: [String]())
        NetworkSession.testTransport = { request in
            let url = request.url!
            if url.host == "generativelanguage.googleapis.com" {
                let body = #"{"candidates":[{"finishReason":"STOP","content":{"parts":[{"text":"[document_start]\nA saved reading."}]}}]}"#
                return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            requests.withLock { $0.append(url.path) }
            try await Task.sleep(for: .milliseconds(250))
            throw WindowTransportError.fatal("stubbed API response")
        }
        func setPreference(_ route: ClaudeRoute) {
            arguments[DefaultsKeys.segmentationClaudeRoute] = route.rawValue
            defaults.setVolatileDomain(arguments, forName: domain)
        }
        func clearJournals() {
            OCRProcessor.deletePendingBatch()
            OCRProcessor().dismissPendingRun()
            OCRProcessor().dismissPendingMixedPDF()
        }
        defer {
            clearJournals()
            NetworkSession.testTransport = nil
            defaults.setVolatileDomain(original, forName: domain)
        }
        setPreference(.plan)
        _ = await ClaudeCLIUsage.shared.refresh(binary: claude.path, force: true)
        guard NetworkSession.testTransportIsActive, ClaudeCLIBilling.binaryPath() == claude.path,
              KeychainHelper.exists(account: LLMProvider.anthropic.rawValue),
              WindowStageTransport.claudeRouteAtStart(in: spec) == .plan else {
            check("S-104 all credentials and requests are stubbed", false)
            return
        }
        builder.rotationMode = .off
        builder.activeClaudeWindowRoute = .plan

        for label in ["ordinary", "paid-batch", "older ordinary", "unverified ordinary", "mixed"] {
            clearJournals()
            try? fm.removeItem(at: claudeLog)
            try? fm.removeItem(at: claudeAuth)
            requests.withLock { $0.removeAll() }
            setPreference(.plan)
            let provider = LLMProvider.gemini
            switch label {
            case "mixed":
                // This journal precedes the image/segmentation journal, so it has cached PDF readings and no windows yet.
                var config = SessionProcessingConfig.fromProcessFilesRunStart()
                config.visionTextLLM = nil
                config.segmentationApproach = .claude
                guard builder.beginMixedPDFJournal(originalFiles: urls + [mixedSource], pdfIndices: [urls.count],
                            outputDirectory: dir, provider: provider, model: gemini, thinkingLevel: nil,
                            batchMode: false, enableTagging: true, enableCollectionSegmentation: false,
                            confirmCollectionIDs: false, reviewDocumentSegmentation: false, segmentationContext: .init(),
                            gatewayConfig: nil, localAgent: nil, runConfig: config),
                      builder.persistMixedPDFMutation({ pending in
                          for page in 0..<2 {
                              pending.pageResults[OCRProcessor.mixedPDFPageKey(index: urls.count, page: page)] = results["0"]
                          }
                      }),
                      OCRProcessor.loadPendingMixedPDF()?.runtimeConfig.claudeWindowRoute == .plan
                else { check("S-104 mixed journal saved with plan", false); continue }
            case "paid-batch":
                let id = "batches/claude-resume"
                var batch = OCRProcessor.PendingBatch(
                    batchId: id, provider: provider, model: gemini, thinkingLevel: nil, fileURLs: urls,
                    outputDirectory: dir, enableTagging: true, sendPreviousImage: false, submittedAt: Date(),
                    runFingerprint: OCRProcessor.runFingerprint(files: urls, outputDirectory: dir, taggingMode: .automatic,
                                                                enableTagging: true, batchMode: true, preserveInputOrder: true),
                    lifecycleVersion: OCRProcessor.PendingBatch.currentLifecycleVersion, consumedChunkIds: [id],
                    completedResults: results, completedOutputPaths: paths)
                batch.segmentationApproach = .claude
                batch.claudeWindowRoute = .plan
                batch.resultsCollected = true
                batch.segmentationWindows = saved
                guard var signed = OCRProcessor.savePendingBatch(batch),
                      OCRProcessor._testReadPendingBatch(from: OCRProcessor.pendingBatchURL)?.claudeWindowRoute == .plan else {
                    check("S-104 paid-batch journal saved with plan", false)
                    continue
                }
                signed.claudeWindowRoute = .anthropicAPI
                check("S-104 paid-batch journal rejects a changed Claude route",
                      !OCRProcessor.pendingBatchIsSelfConsistent(signed))
            default:
                var runtime = builder.makePendingRunSnapshot(imageScale: 1, gatewayConfig: nil)
                runtime.segmentationApproach = .claude
                if label == "older ordinary" { runtime.claudeWindowRoute = nil }
                if label == "unverified ordinary" {
                    try? "{}".write(to: claudeAuth, atomically: true, encoding: .utf8)
                    _ = await ClaudeCLIUsage.shared.refresh(binary: claude.path, force: true)
                    runtime.claudeWindowRoute = WindowStageTransport.claudeRouteAtStart(in: spec)
                    guard runtime.claudeWindowRoute == .unverifiedClaudeCode else {
                        check("S-104 journal records unverified Claude Code", false)
                        continue
                    }
                    let billed = #"{"loggedIn":true,"apiProvider":"firstParty","authMethod":"api_key"}"#
                    try? billed.write(to: claudeAuth, atomically: true, encoding: .utf8)
                }
                var run = OCRProcessor.PendingRun(
                    provider: provider, model: gemini, thinkingLevel: nil, fileURLs: urls, outputDirectory: dir,
                    enableTagging: true, enableCollectionSegmentation: false, confirmCollectionIDs: false,
                    reviewDocumentSegmentation: false, preOCRedInput: false, previousTextCharCount: 0,
                    sendPreviousImage: false, customPrompt: nil, startedAt: Date(), gatewayConfig: nil,
                    completedResults: results, runFingerprint: nil, exportOriginals: false, localAgent: nil,
                    runtimeConfig: runtime)
                run.completedOutputPaths = paths
                run.segmentationWindows = saved
                run.runFingerprint = OCRProcessor.pendingRunFingerprintV2(run)
                guard OCRProcessor._testWritePendingRun(run, to: OCRProcessor.pendingRunURL) else {
                    check("S-104 ordinary journal saved", false)
                    continue
                }
                if label == "ordinary" {
                    run.runtimeConfig?.claudeWindowRoute = .anthropicAPI
                    check("S-104 ordinary journal rejects a changed Claude route",
                          !OCRProcessor.pendingRunIsSelfConsistent(run))
                }
            }

            setPreference(label == "unverified ordinary" ? .plan : .apiKey)
            let processor = OCRProcessor()
            let task = Task {
                switch label {
                case "mixed": await processor.resumeMixedPDF(apiKey: "fixture-ocr-key", keyProvider: provider)
                case "paid-batch": await processor.resumeBatch(apiKey: "fixture-ocr-key")
                default: await processor.resumeRun(apiKey: "fixture-ocr-key")
                }
            }
            processor.processingTask = task
            let prompted = await waitFor {
                if processor.awaitingBoxFolderConfirmation { processor.confirmBoxFolderReview() }
                if processor.planCheckPrompt != nil { processor.answerPlanCheck(goOn: true) }
                return processor.windowStopPrompt != nil
            }
            let sent = requests.withLock { $0 }
            let expectedSwitch: WindowBilledSwitch = label == "unverified ordinary"
                ? .claude(.unverifiedClaudeCode) : .claude(.anthropicAPI)
            check("S-104 \(label) Resume gets a choice before any Anthropic request (observed \(sent), status: \(processor.statusMessage))",
                  prompted && processor.windowStopPrompt?.billedSwitches == [expectedSwitch] && sent.isEmpty)
            let calls = (try? String(contentsOf: claudeLog, encoding: .utf8))?.split(separator: "\n") ?? []
            let attachments = calls.map { $0.split(separator: " ").map(String.init) }
            let outstanding = seeded.answered.keys.filter { label == "mixed" || $0 != first }
            let expected = Set(outstanding.map { ($0.start..<$0.end).map { WindowPromptRenderer.fileName($0 + 1) } })
            if label == "older ordinary" || label == "unverified ordinary" {
                check("S-104 \(label) Resume makes zero Claude Code window calls before approval", calls.isEmpty)
            } else {
                check("S-104 \(label) Resume tries Claude Code for only the outstanding windows",
                      attachments.count == outstanding.count && Set(attachments) == expected)
            }
            if prompted, label == "paid-batch", processor.windowStopPrompt?.billedSwitches == [expectedSwitch] {
                processor.answerWindowStop(.useBilledAPI(expectedSwitch))
                let usedAPI = await waitFor { requests.withLock { $0.count >= outstanding.count } }
                check("S-104 approval sends only unanswered windows to Anthropic",
                      usedAPI && requests.withLock { $0 == Array(repeating: "/v1/messages", count: outstanding.count) })
                processor.cancel()
            } else if prompted, processor.windowStopPrompt?.canResumeLater == true {
                processor.answerWindowStop(.stop)
            } else {
                processor.cancel()
            }
            await task.value
            if label != "paid-batch" {
                check("S-104 \(label) Stop sends no billed request", requests.withLock { $0.isEmpty })
            }
        }
    }

    private static func startBatchResume(transport: FakeTransport, staleGrouping: [Bool] = [])
        -> (processor: OCRProcessor, task: Task<Void, Never>) {
        let processor = OCRProcessor()
        processor.preGroupedBoundaries = staleGrouping
        processor.windowTransportOverride = transport
        let task = Task { await processor.resumeBatch(apiKey: "batch-segmentation-fixture-not-a-key") }
        processor.processingTask = task
        return (processor, task)
    }

    /// Change both local settings after one answer has landed in a real Process Files run.
    private static func checkLocalConnectionOnResume(in root: URL) async {
        guard let port = ProcessInfo.processInfo.environment["SEGMENTATION_REVIEW_LOCAL_PORT"].flatMap(UInt16.init)
        else { check("S-109 local stand-in started", false); return }
        let files = (1...5).map { root.appendingPathComponent("page-\($0).jpg") }
        let output = root.appendingPathComponent("local-output", isDirectory: true)
        let image = NSImage(size: NSSize(width: 440, height: 280), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            for (index, line) in ["Synthetic memorandum", "The meeting starts in the morning.",
                                  "Please bring the annual report."].enumerated() {
                (line as NSString).draw(at: NSPoint(x: 30, y: CGFloat(210 - 40 * index)),
                                       withAttributes: [.font: NSFont.systemFont(ofSize: 22),
                                                        .foregroundColor: NSColor.black])
            }
            return true
        }
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let jpeg = bitmap.representation(using: .jpeg, properties: [:])
        else { check("S-109 synthetic page rendered", false); return }
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer { defaults.setVolatileDomain(original, forName: domain) }
        func select(_ name: String) {
            var values = original
            values[DefaultsKeys.useAppleVision] = true
            values[DefaultsKeys.visionUseLLMJudgment] = false
            values[DefaultsKeys.localSegmenterBaseURL] = "http://127.0.0.1:\(port)/\(name)/v1"
            values[DefaultsKeys.localSegmenterModelID] = root.appendingPathComponent("model-\(name)").path
            values[DefaultsKeys.localSegmenterPartner] = ""
            defaults.setVolatileDomain(values, forName: domain)
        }
        do {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            for file in files { try jpeg.write(to: file) }
            for name in ["A", "B"] {
                let model = root.appendingPathComponent("model-\(name)", isDirectory: true)
                try FileManager.default.createDirectory(at: model, withIntermediateDirectories: true)
                let manifest = """
                {"kit_version":"\(LocalSegmenter.kitVersion)","prompt_id":"\(LocalSegmenter.promptID)",
                 "anchor":{"box":"synthetic","pages_exact":0.9}}
                """
                try Data(manifest.utf8).write(to: model.appendingPathComponent(LocalSegmenter.manifestName))
                check("S-109 model \(name) is eligible", LocalSegmenter.refusal(modelID: model.path) == nil)
            }
        } catch {
            check("S-109 scratch fixtures created", false, "\(error)")
            return
        }
        func requests() -> [String] {
            let log = (try? String(contentsOf: root.appendingPathComponent("requests"), encoding: .utf8)) ?? ""
            return log.split(separator: "\n").map(String.init)
        }
        select("A")
        let fresh = OCRProcessor()
        fresh.taggingMode = .automatic
        fresh.segmentationApproach = .local
        fresh.rotationMode = .off
        let first = Task {
            await fresh.startProcessing(files: files, provider: .appleVision, model: LLMModel.appleVisionModels[0],
                                        thinkingLevel: nil, apiKey: "", outputDirectory: output, batchMode: false,
                                        enableTagging: true, segmentationContext: .init(previousTextCharCount: 0,
                                        sendPreviousImage: false, customPrompt: nil, imageScale: 1))
        }
        fresh.processingTask = first
        let stopped = await waitFor {
            if fresh.awaitingBoxFolderConfirmation { fresh.confirmBoxFolderReview() }
            return fresh.windowStopPrompt?.canResumeLater == true
        }
        let initialCalls = requests()
        check("S-109 A was interrupted in the second window", stopped
              && initialCalls == ["A model-A warm-up", "A model-A 1,2,3,4", "A model-A 1,2,3,4,5"],
              "requests \(initialCalls), status \(fresh.statusMessage)")
        if stopped { fresh.answerWindowStop(.stop) } else { fresh.cancel() }
        await first.value
        guard let journal = OCRProcessor._testReadPendingRun(from: OCRProcessor.pendingRunURL),
              let saved = journal.segmentationWindows,
              saved.count == 1, saved.values.flatMap({ $0.votes.values }).allSatisfy({ $0.cue == "model-A" }) else {
            check("S-109 Stop saved one A answer to the run journal", false)
            return
        }
        check("S-109 Stop saved one A answer to the run journal", true)
        let connectionA = LocalSegmenter.Connection.stored()
        eq("S-109 the journal binds the original endpoint and model", journal.runtimeConfig?.localWindowConnection,
           connectionA)
        eq("S-109 the saved window key binds the same endpoint and model", saved.keys.first?.localConnection,
           connectionA)

        select("B")
        let connectionB = LocalSegmenter.Connection.stored()
        let resumed = OCRProcessor()
        let second = Task { await resumed.resumeRun(apiKey: "") }
        resumed.processingTask = second
        let voting = await waitFor {
            if resumed.awaitingBoxFolderConfirmation { resumed.confirmBoxFolderReview() }
            return resumed.awaitingFlaggedReview
        }
        let remainingCalls = Array(requests().dropFirst(initialCalls.count))
        eq("S-109 Resume sends the two outstanding windows to A",
           remainingCalls, ["A model-A warm-up", "A model-A 1,2,3,4,5", "A model-A 4,5"])
        let replies = resumed.savedWindowReplies
        let cues = Set(replies.values.flatMap { $0.votes.values.map(\.cue) })
        check("S-109 the resumed vote uses three windows, all from A",
              voting && replies.count == 3 && cues == ["model-A"] && saved.allSatisfy { replies[$0.key] == $0.value },
              "replies \(replies.count), cues \(cues.sorted()), status \(resumed.statusMessage)")
        eq("S-109 the proposals join all four gaps, as A voted",
           resumed.windowBoundaryReview?.proposals.map(\.decision), Array(repeating: .continue, count: 4))
        if let spec = try? SegmentationOptionsStore.shared?.spec(for: .local) {
            let mismatches: [LocalSegmenter.Connection?] = [
                LocalSegmenter.Connection(baseURL: connectionA.baseURL, modelID: connectionB.modelID),
                LocalSegmenter.Connection(baseURL: connectionB.baseURL, modelID: connectionA.modelID),
                nil
            ]
            let pages = resumed.windowStagePages(files: files)
            let texts = pages.fileIndices.map { resumed.jobs[$0].result?.text ?? "" }
            check("S-109 recombination ignores A's replies if the model or endpoint differs or is unknown",
                  pages.urls.count == files.count && mismatches.allSatisfy { connection in
                      OCRProcessor.partialProposals(pages: pages, spec: spec, answered: replies, texts: texts,
                                                    localConnection: connection)
                          .allSatisfy { $0.flagged && $0.confidence == 0 }
                  })
        } else {
            check("S-109 local approach is available for recombination", false)
        }
        resumed.cancel()
        await second.value
    }

    // MARK: - Run

    static func run() async {
        // 1. Who segments.
        let manual = SegmentationApproach.manual
        eq("1 automatic + manual → per-page review", SegmentationPlan.resolve(tagging: .automatic, approach: manual),
           .perPageReview)
        eq("1 autoDate + manual → the combined window, auto date",
           SegmentationPlan.resolve(tagging: .autoDate, approach: manual), .manualWindow(autoDate: true))
        eq("1 human + manual → the combined window", SegmentationPlan.resolve(tagging: .human, approach: manual),
           .manualWindow(autoDate: false))
        for t in [TaggingMode.automatic, .autoDate, .human] {
            for a in [SegmentationApproach.claude, .gemini, .openai, .mix] {
                eq("1 \(t.rawValue) + \(a.rawValue) → windows", SegmentationPlan.resolve(tagging: t, approach: a),
                   .windows(a))
            }
        }
        for t in [TaggingMode.none, .copySource] {
            eq("1 \(t.rawValue) + claude → no tagging", SegmentationPlan.resolve(tagging: t, approach: .claude),
               .noTagging)
        }
        check("1 only automatic + manual uses the per-page classifier",
              SegmentationPlan.perPageReview.usesPerPageClassifier
                && !SegmentationPlan.windows(.claude).usesPerPageClassifier
                && !SegmentationPlan.manualWindow(autoDate: true).usesPerPageClassifier)
        eq("1 TaggingMode has no autoDateManualSeg", TaggingMode(rawValue: "autoDateManualSeg"), nil)
        let human = SegmentationPlan.resolve(tagging: .human, approach: .claude)
        eq("1 pre-grouped human keeps the combined window whatever the approach",
           human.combinedWindow(tagging: .human, preGrouped: true), false)
        eq("1 pre-grouped autoDate tags the phone's groups",
           SegmentationPlan.manualWindow(autoDate: true).combinedWindow(tagging: .autoDate, preGrouped: true), nil)
        eq("1 autoDate + manual → combined window with dates",
           SegmentationPlan.manualWindow(autoDate: true).combinedWindow(tagging: .autoDate, preGrouped: false), true)
        eq("1 windows → the per-document tagging sheet", human.combinedWindow(tagging: .human, preGrouped: false), nil)
        let batch = OCRProcessor().makePendingBatchResumeConfig(
            OCRProcessor.PendingBatch(batchId: "b", provider: .gemini, model: LLMProvider.gemini.models[0],
                                      thinkingLevel: nil, fileURLs: [], outputDirectory: URL(fileURLWithPath: "/tmp"),
                                      enableTagging: true, enableCollectionSegmentation: false,
                                      sendPreviousImage: false, submittedAt: Date(),
                                      confirmCollectionIDs: false, reviewDocumentSegmentation: false,
                                      customPrompt: nil, taggingMode: .automatic, fingerprintVersion: nil,
                                      runFingerprint: nil),
            apiKey: "")
        eq("1 a resumed batch segments as Manual", batch.segmentationApproach, .manual)

        // 2. The pure half.
        eq("2 only two answers", FlaggedGapAnswer.allCases, [.split, .join])
        eq("2 split starts a document", FlaggedGapAnswer.split.decision, .new)
        eq("2 join continues", FlaggedGapAnswer.join.decision, .continue)
        eq("2 a saved keep resolves to the proposal",
           [SavedGapAnswer.keep.answer(proposed: .new), SavedGapAnswer.keep.answer(proposed: .continue)],
           [.split, .join])
        eq("2 a saved split or join ignores the proposal",
           [SavedGapAnswer.split.answer(proposed: .continue), SavedGapAnswer.join.answer(proposed: .new)],
           [.split, .join])

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("APSegReviewTest-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let urls = (1...6).map { dir.appendingPathComponent("page-\($0).jpg") }
        for u in urls { try? syntheticJPEG().write(to: u) }

        let kinds: [PhotoKind?] = [.folder, nil, nil, nil, nil, nil]
        let pages = WindowStagePages(fileIndices: Array(0..<6), urls: urls, photoKinds: kinds)
        func gp(_ g: Int, _ d: GapDecision, _ c: Double, flagged: Bool, fixed: Bool = false) -> GapProposal {
            GapProposal(gap: g, decision: d, confidence: c, agreed: true, flagged: flagged, cue: "c\(g)", fixed: fixed)
        }
        let proposals = [gp(0, .new, 1, flagged: false, fixed: true), gp(1, .new, 0.99, flagged: false),
                         gp(2, .continue, 0.6, flagged: true), gp(3, .continue, 0.8, flagged: true),
                         gp(4, .continue, 0.99, flagged: false)]
        var items = FlaggedReview.items(proposals: proposals, pages: pages, rotations: [0, 0, 90, 0, 0, 0])
        eq("2 the flagged gaps, in order", items.map(\.id), [2, 3])
        eq("2 page n beside page n+1", items.first.map { [$0.leftURL, $0.rightURL] } ?? [], [urls[2], urls[3]])
        eq("2 rotation carried", items.first?.leftRotation, 90)
        eq("2 three context pages either side", items[0].contextPages.map(\.url), urls)
        eq("2 context keeps run indices", items[1].contextPages.map(\.id), [1, 2, 3, 4, 5])
        eq("2 context rotation carried", items[0].contextPages.map(\.rotation), [0, 0, 90, 0, 0, 0])
        let edgeProposals = [0, 4].map {
            GapProposal(gap: $0, decision: .new, confidence: 0.5, agreed: true, flagged: true, cue: "hidden", fixed: false)
        }
        let edges = FlaggedReview.items(proposals: edgeProposals, pages: pages, rotations: [])
        eq("2 context at the start", edges[0].contextPages.map(\.id), [0, 1, 2, 3])
        eq("2 context at the end", edges[1].contextPages.map(\.id), [2, 3, 4, 5])
        let pair = WindowStagePages(fileIndices: [4, 7], urls: Array(urls.prefix(2)), photoKinds: [nil, nil])
        let short = FlaggedReview.items(proposals: [edgeProposals[0]], pages: pair, rotations: [270, 90])
        eq("2 two-page run has only its own pages", short[0].displayedPages.map(\.url), pair.urls)
        eq("2 retained pages use aligned rotations", short[0].displayedPages.map(\.rotation), [270, 90])
        eq("2 the proposal is kept internally", items.map(\.proposal), [.continue, .continue])
        check("2 not done with an unanswered gap", !FlaggedReview.isComplete(items))
        items[0].answer = .split
        items[1].answer = .join
        check("2 done once every gap is answered", FlaggedReview.isComplete(items))
        eq("2 classifications", FlaggedReview.classifications(proposals: proposals, photoKinds: kinds, answers: items),
           [.folderLabel, .documentStart, .documentStart, .documentStart, .documentContinuation, .documentContinuation])
        eq("2 answers keyed by the page after the gap", FlaggedReview.answersByPage(items),
           [urls[3].path: .split, urls[4].path: .join])
        let again = FlaggedReview.items(proposals: proposals, pages: pages, rotations: [],
                                        prior: FlaggedReview.answersByPage(items))
        eq("2 a recorded answer is offered again", again.map(\.answer), [.split, .join])
        // A run saved before W46.seg-check-blind holds `keep`; it must decode and not be asked again.
        let oldJSON = Data(#"{"\#(urls[3].path)":"keep","\#(urls[4].path)":"split"}"#.utf8)
        let oldSaved = try? JSONDecoder().decode([String: SavedGapAnswer].self, from: oldJSON)
        eq("2 a saved keep decodes", oldSaved?[urls[3].path], .keep)
        eq("2 a saved keep is answered as the proposal",
           FlaggedReview.items(proposals: proposals, pages: pages, rotations: [], prior: oldSaved ?? [:])
               .map(\.answer), [.join, .split])
        eq("2 count line", FlaggedReview.summary(items), "2 boundaries checked, 1 changed")
        eq("2 no count line without flagged gaps", FlaggedReview.summary([]), nil)

        let options = SegmentationOptionsStore.shared
        check("2 bundled options.json decodes", options != nil)
        if let f = options?.approach(.claude)?.figures?.test {
            let want = f.unflaggedErrorsPer500Pages > 0
                ? "About 1 in \(SegmentationRow.twoSignificant(500 / f.unflaggedErrorsPer500Pages)) pages may still be wrong without having been flagged; a skim catches them."
                : "No unflagged errors were found in \(f.pages) test pages, but your material may differ; a skim catches them."
            eq("2 skim note from the figures", FlaggedReview.skimNote(.claude, options: options), want)
        } else {
            check("2 claude has test figures", false)
        }

        // 3. Partial answers.
        guard let spec = try? options?.spec(for: .claude) else {
            check("3 claude spec resolves", false)
            return
        }
        let w = WindowLayout.windows(pageCount: 6, pages: spec.windowPages, stride: spec.windowStride)
        eq("3 six pages make three windows", w, [0..<4, 0..<6, 3..<6])
        let full = try? await WindowSegmenter(transport: FakeTransport(verdicts: [:]), retryDelay: .zero)
            .segment(pages: urls.map { _ in PageInput(jpeg: Data([0]), text: "") }, photoKinds: kinds,
                     approach: spec)
        let firstOnly = (full?.answered ?? [:]).filter { $0.key.start == 0 && $0.key.end == 4 }
        let partial = OCRProcessor.partialProposals(pages: pages, spec: spec, answered: firstOnly,
                                                    texts: urls.map { _ in "" })
        eq("3 gaps the answered window covered are not flagged", partial.prefix(3).map(\.flagged), [false, false, false])
        eq("3 gaps no window answered are flagged at confidence 0",
           partial.suffix(2).map { "\($0.flagged) \($0.confidence)" }, ["true 0.0", "true 0.0"])
        eq("3 no figures: every document gap flagged",
           OCRProcessor.partialProposals(pages: pages, spec: nil, answered: [:], texts: []).map(\.flagged),
           [false, true, true, true, true])

        // 4. The manifest.
        var runtime = OCRProcessor().makePendingRunSnapshot(imageScale: 1, gatewayConfig: nil)
        runtime.segmentationApproach = .claude
        var pending = OCRProcessor.PendingRun(
            provider: .gemini, model: LLMProvider.gemini.models[0], thinkingLevel: nil,
            fileURLs: urls, outputDirectory: dir, enableTagging: true,
            enableCollectionSegmentation: false, confirmCollectionIDs: false,
            reviewDocumentSegmentation: false, preOCRedInput: false, previousTextCharCount: 0,
            sendPreviousImage: false, customPrompt: nil, startedAt: Date(timeIntervalSince1970: 1_800_000_000),
            gatewayConfig: nil, completedResults: [:], runtimeConfig: runtime)
        let print0 = OCRProcessor.pendingRunFingerprintV2(pending)
        pending.segmentationWindows = full?.answered
        pending.segmentationAnswers = FlaggedReview.answersByPage(items)
        pending.enclosureCovers = [urls[3].path: urls[1].path]
        eq("4 the progress fields leave the fingerprint alone", OCRProcessor.pendingRunFingerprintV2(pending), print0)
        let decoded = (try? JSONEncoder().encode(pending))
            .flatMap { try? JSONDecoder().decode(OCRProcessor.PendingRun.self, from: $0) }
        eq("4 the approach survives JSON", decoded?.runtimeConfig?.segmentationApproach, .claude)
        eq("4 the window answers survive JSON", decoded?.segmentationWindows, full?.answered)
        eq("4 the gap answers survive JSON", decoded?.segmentationAnswers, pending.segmentationAnswers)
        eq("4 the cover choices survive JSON", decoded?.enclosureCovers, pending.enclosureCovers)
        if let data = try? JSONEncoder().encode(runtime),
           var obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            // W49.proc-settings-config-unify: the approach is in the run's whole config. A snapshot written before
            // it (no `config`) is not read at all, so a resume fails closed rather than guess an approach.
            obj.removeValue(forKey: "config")
            let old = (try? JSONSerialization.data(withJSONObject: obj))
                .flatMap { try? JSONDecoder().decode(OCRProcessor.PendingRunSnapshot.self, from: $0) }
            check("4 a snapshot without the run's config is not read", old == nil)
        }

        // 5. The stage, end to end.
        let verdicts: [Int: (String, Double)] = [2: ("new", 0.99), 3: ("continue", 0.6), 4: ("new", 0.99),
                                                5: ("continue", 0.99)]
        let fake = FakeTransport(verdicts: verdicts)
        let p = makeProcessor(urls: urls)
        p.taggingMode = .human   // with the stored approach manual, only the stage itself can turn the classes on
        p.windowTransportOverride = fake
        let savedBox = Box<[OCRProcessor.PendingRun]>()
        savedBox.value = []
        p.pendingRunSaveOverride = { savedBox.value?.append($0) }
        var saved: [OCRProcessor.PendingRun] { savedBox.value ?? [] }
        p.activePendingRun = pending.withoutProgress()
        let outcome = Box<WindowStageOutcome>()
        let reviewRun = UUID()
        let reviewSettings = ResolvedSettingsSnapshot(runID: reviewRun, resolvedAt: Date(), collectionID: nil,
                                                      projectID: nil, projectName: nil, macMemoryGB: 16, values: [:])
        Task {
            outcome.value = await p.runWindowSegmentationStage(files: urls, approach: .claude, runConfig: nil,
                                                               outputDirectory: dir, settings: reviewSettings)
        }

        check("5 box/folder confirmation first", await waitFor { p.awaitingBoxFolderConfirmation })
        eq("5 the folder photo is confirmed", p.boxFolderConfirmItems.map(\.fileIndex), [0])
        p.confirmBoxFolderReview()
        check("5 the flagged pass opens", await waitFor { p.awaitingFlaggedReview })
        eq("5 three windows asked", Set(fake.calls), [[1, 2, 3, 4], [1, 2, 3, 4, 5, 6], [4, 5, 6]])
        eq("5 one flagged gap, pages 3 and 4", p.flaggedGapItems.map { [$0.id, $0.answer == nil ? 0 : 1] }, [[2, 0]])
        eq("5 its proposal, kept internally", p.flaggedGapItems.first?.proposal, .continue)
        eq("5 the window answers were saved", saved.last?.segmentationWindows?.count, 3)
        p.confirmFlaggedReview()
        check("5 Done refused while a gap is unanswered", p.awaitingFlaggedReview)
        if let item = p.flaggedGapItems.first, let review = p.windowBoundaryReview {
            let answer = Binding(
                get: { p.flaggedGapItems.first?.answer },
                set: { _ = p.setFlaggedGapAnswer($0, for: item, at: 0) }
            )
            review.history.tracking(answer).wrappedValue = .split
        }
        p.confirmFlaggedReview()
        check("5 the skim opens", await waitFor { p.awaitingDocumentReview })
        check("5 the skim carries the note", p.reviewSkimNote?.contains("a skim catches them") == true)
        eq("5 the checked page is page 4", p.reviewCheckedFileIndices, [3])
        check("5 the skim offers New document / Continuation", p.reviewShowsDocumentClasses)
        eq("5 the skim shows the applied boundaries", p.documentReviewItems.map(\.classification),
           [.folderLabel, .documentStart, .documentStart, .documentStart, .documentStart, .documentContinuation])
        eq("5 the gap answer was saved", saved.last?.segmentationAnswers, [urls[3].path: .split])
        p.windowBoundaryReview?.history.undo()
        check("5 Undo in the skim returns to the affected flag",
              p.awaitingFlaggedReview && !p.awaitingDocumentReview && p.flaggedGapFocus == 0)
        eq("5 the flag is unanswered again", p.flaggedGapItems.first?.answer, nil)
        eq("5 Resume does not resurrect the removed answer", saved.last?.segmentationAnswers?[urls[3].path], nil)
        check("5 no abandoned branch was recorded",
              !ReviewCorrections.gapRecords(in: dir).contains { $0.runID == reviewRun })
        p.windowBoundaryReview?.history.redo()
        eq("5 Redo persists the original answer", saved.last?.segmentationAnswers?[urls[3].path], .split)
        p.confirmFlaggedReview()
        check("5 the same skim opens again", p.awaitingDocumentReview && !p.awaitingFlaggedReview)
        eq("5 the proposal is recomputed from the restored split", p.documentReviewItems[3].classification, .documentStart)
        eq("5 the window transport was not called again", fake.calls.count, 3)
        p.confirmDocumentReview()
        check("5 the stage finishes", await waitFor { outcome.value != nil })
        check("5 done", outcome.value == .done)
        eq("5 the jobs carry the boundaries", p.jobs.map(\.classification),
           [.folderLabel, .documentStart, .documentStart, .documentStart, .documentStart, .documentContinuation])
        eq("5 four documents and the folder", p.segments.count, 5)
        eq("5 the count line", p.segmentationCheckSummary, "1 boundary checked, 1 changed")
        check("5 the note is cleared after the skim", p.reviewSkimNote == nil && p.reviewCheckedFileIndices.isEmpty)
        // W46.kit-corrections-store: the review is recorded in the collection's review records, off the main actor.
        check("5 the reviewed gaps are recorded",
              await waitFor { !ReviewCorrections.gapRecords(in: dir).isEmpty })
        let recorded = ReviewCorrections.gapRecords(in: dir).first
        eq("5 the record is the run's", recorded?.runID, reviewRun)
        eq("5 every gap but the one beside the folder photo", recorded?.gaps.map(\.gap), [1, 2, 3, 4])
        eq("5 the checked gap is pages 3 and 4, split",
           recorded?.gaps.filter(\.personRuled).map { [$0.left.name, $0.right.name, $0.final.rawValue] },
           [["page-3.jpg", "page-4.jpg", "new"]])
        eq("5 the approach", recorded?.approach, "claude")

        // S-046: Off still checks labels and flagged gaps, and files those answers without opening the skim.
        let withoutSkim = makeProcessor(urls: urls)
        withoutSkim.windowTransportOverride = FakeTransport(verdicts: verdicts)
        let skippedOutcome = Box<WindowStageOutcome>()
        let skippedRun = UUID()
        let skippedSettings = ResolvedSettingsSnapshot(runID: skippedRun, resolvedAt: Date(), collectionID: nil,
                                                       projectID: nil, projectName: nil, macMemoryGB: 16, values: [:])
        Task {
            skippedOutcome.value = await withoutSkim.runWindowSegmentationStage(
                files: urls, approach: .claude, runConfig: nil, outputDirectory: dir,
                settings: skippedSettings, reviewWholeRun: false)
        }
        check("S-046 Off still confirms the folder photo", await waitFor { withoutSkim.awaitingBoxFolderConfirmation })
        withoutSkim.confirmBoxFolderReview()
        check("S-046 Off still opens the flagged pass", await waitFor { withoutSkim.awaitingFlaggedReview })
        if let first = withoutSkim.flaggedGapItems.indices.first {
            withoutSkim.flaggedGapItems[first].answer = .split
        }
        withoutSkim.confirmFlaggedReview()
        check("S-046 Off finishes without the skim", await waitFor {
            skippedOutcome.value != nil || withoutSkim.awaitingDocumentReview
        } && skippedOutcome.value == .done && !withoutSkim.awaitingDocumentReview)
        eq("S-046 Off applies the checked split and rebuilds the segments", withoutSkim.segments.count, 5)
        check("S-046 Off records the checked gap", await waitFor {
            ReviewCorrections.gapRecords(in: dir).contains { $0.runID == skippedRun }
        })
        let skippedRecord = ReviewCorrections.gapRecords(in: dir).first { $0.runID == skippedRun }
        eq("S-046 Off records only gaps the person answered", skippedRecord?.gaps.map(\.gap), [2])
        eq("S-046 Off records the checked ruling", skippedRecord?.gaps.first?.ruling, .checked)

        // 6. Resume.
        let silent = FakeTransport(verdicts: [:], failWith: .fatal("must not be called"))
        let r = makeProcessor(urls: urls)
        r.windowTransportOverride = silent
        r.pendingRunSaveOverride = { _ in }
        r.activePendingRun = saved.last
        let resumed = Box<WindowStageOutcome>()
        Task { resumed.value = await r.runWindowSegmentationStage(files: urls, approach: .claude, runConfig: nil,
                                                    outputDirectory: dir, settings: nil) }
        if await waitFor({ r.awaitingBoxFolderConfirmation }) { r.confirmBoxFolderReview() }
        check("6 the flagged pass opens on resume", await waitFor { r.awaitingFlaggedReview })
        eq("6 the model was not asked again", silent.calls.count, 0)
        eq("6 the gap comes back answered", r.flaggedGapItems.map(\.answer), [.split])
        r.confirmFlaggedReview()
        if await waitFor({ r.awaitingDocumentReview }) { r.confirmDocumentReview() }
        check("6 the resumed stage finishes", await waitFor { resumed.value == .done })

        // 7. A usage limit.
        let limited = FakeTransport(verdicts: [:], failWith: .usageLimit(reset: nil, message: "hit your limit"))
        let u = makeProcessor(urls: urls)
        u.windowTransportOverride = limited
        u.pendingRunSaveOverride = { _ in }
        let limitedOutcome = Box<WindowStageOutcome>()
        Task { limitedOutcome.value = await u.runWindowSegmentationStage(files: urls, approach: .claude, runConfig: nil,
                                                    outputDirectory: dir, settings: nil) }
        if await waitFor({ u.awaitingBoxFolderConfirmation }) { u.confirmBoxFolderReview() }
        check("7 the limit asks", await waitFor { u.windowStopPrompt != nil })
        check("7 the message says why", u.windowStopPrompt?.message.contains("usage limit") == true)
        check("7 no manifest: not resumable", u.windowStopPrompt?.canResumeLater == false)
        u.answerWindowStop(.checkMyself)
        check("7 the flagged pass opens", await waitFor { u.awaitingFlaggedReview })
        eq("7 every document gap is flagged", u.flaggedGapItems.map(\.id), [1, 2, 3, 4])
        eq("7 at confidence 0", Set(u.flaggedGapItems.map(\.confidence)), [0])
        u.cancel()
        check("7 cancel ends the stage", await waitFor { limitedOutcome.value == .stopped })
        check("7 cancel closes the pass", !u.awaitingFlaggedReview && u.flaggedReviewContinuation == nil)

        // 7b. Stop with a manifest: resumable, the run ends, the answers so far are kept.
        let s2 = makeProcessor(urls: urls)
        s2.windowTransportOverride = limited
        let keptBox = Box<OCRProcessor.PendingRun>()
        s2.pendingRunSaveOverride = { keptBox.value = $0 }
        s2.activePendingRun = pending.withoutProgress()
        s2.isProcessing = true
        let stopped = Box<WindowStageOutcome>()
        Task { stopped.value = await s2.runWindowSegmentationStage(files: urls, approach: .claude, runConfig: nil,
                                                    outputDirectory: dir, settings: nil) }
        if await waitFor({ s2.awaitingBoxFolderConfirmation }) { s2.confirmBoxFolderReview() }
        check("7b the limit asks, resumable", await waitFor { s2.windowStopPrompt?.canResumeLater == true })
        s2.answerWindowStop(.stop)
        check("7b stop ends the stage", await waitFor { stopped.value == .stopped })
        check("7b the run is no longer processing", !s2.isProcessing)
        check("7b the status says so", s2.statusMessage.hasPrefix("Stopped before segmentation"), s2.statusMessage)
        check("7b the manifest was saved before stopping", keptBox.value != nil)
        check("7b the prompt is gone", s2.windowStopPrompt == nil && s2.windowStopContinuation == nil)

        // 8. Killed mid-windows (W40.fix-processor-window-answers-per-window): one window answers, the other two
        // never return. The manifest already holds that window while the run is still waiting, which is what a
        // crash at that moment leaves on disk; a resume from it asks only the two missing windows.
        let hanging = HangingTransport(answers: [1, 2, 3, 4], verdicts: verdicts)
        let k = makeProcessor(urls: urls)
        k.windowTransportOverride = hanging
        let crashBox = Box<OCRProcessor.PendingRun>()
        k.pendingRunSaveOverride = { crashBox.value = $0 }
        k.activePendingRun = pending.withoutProgress()
        let killed = Box<WindowStageOutcome>()
        let stage = Task {
            killed.value = await k.runWindowSegmentationStage(files: urls, approach: .claude, runConfig: nil,
                                                    outputDirectory: dir, settings: nil)
        }
        if await waitFor({ k.awaitingBoxFolderConfirmation }) { k.confirmBoxFolderReview() }
        check("8 all three windows sent", await waitFor { hanging.calls.count == 3 })
        check("8 the answered window is saved before the run ends",
              await waitFor { crashBox.value?.segmentationWindows?.count == 1 })
        eq("8 it is the window that answered", crashBox.value?.segmentationWindows?.keys.map { [$0.start, $0.end] },
           [[0, 4]])
        check("8 the run is still in the windows", killed.value == nil && !k.awaitingFlaggedReview)
        stage.cancel()
        check("8 the killed stage ends", await waitFor { killed.value == .stopped })

        let rest = FakeTransport(verdicts: verdicts)
        let kr = makeProcessor(urls: urls)
        kr.windowTransportOverride = rest
        kr.pendingRunSaveOverride = { _ in }
        kr.activePendingRun = crashBox.value
        let afterCrash = Box<WindowStageOutcome>()
        Task { afterCrash.value = await kr.runWindowSegmentationStage(files: urls, approach: .claude, runConfig: nil,
                                                    outputDirectory: dir, settings: nil) }
        if await waitFor({ kr.awaitingBoxFolderConfirmation }) { kr.confirmBoxFolderReview() }
        check("8 the flagged pass opens after the crash", await waitFor { kr.awaitingFlaggedReview })
        eq("8 only the two missing windows asked", Set(rest.calls), [[1, 2, 3, 4, 5, 6], [4, 5, 6]])
        eq("8 the same flagged gap", kr.flaggedGapItems.map(\.id), [2])
        kr.cancel()
        check("8 the resumed stage ends", await waitFor { afterCrash.value == .stopped })

        // 9. W49.proc-suspects-filing (S-031): an enclosure the OCR marked keeps its cover through the window stage.
        // Five photos: folder, a two-page letter, its enclosure (OCR `[enclosure]`), another document. (a) windows
        // that agree with the OCR; (b) windows that split the letter, which the OCR read as one document: the
        // relation drops and document review offers the covers (W49.proc-s047-cover-select, owner call 33), left
        // blank; (c) page 2 named as the cover in review, and saved to the run; (d) a resume whose manifest holds
        // that choice; (e) a saved choice of the page after the enclosure, which is no cover and is ignored.
        let p2 = urls[1].path, p3 = urls[2].path, p4 = urls[3].path, p5 = urls[4].path
        let cases: [(label: String, split: Bool, choose: String?, saved: [String: String]?)] = [
            ("a", false, nil, nil), ("b", true, "", nil), ("c", true, p2, nil),
            ("d", true, nil, [p4: p2]), ("e", true, nil, [p4: p5]),
        ]
        for (label, splitLetter, choose, savedCovers) in cases {
            let five = Array(urls.prefix(5))
            let e = OCRProcessor()
            e.taggingMode = .automatic
            let ocr: [(DocumentClassification, Bool?)] = [(.folderLabel, nil), (.documentStart, nil),
                                                         (.documentContinuation, nil), (.documentStart, true),
                                                         (.documentStart, nil)]
            e.jobs = zip(five, ocr).map { u, c in
                var j = OCRJob(sourceURL: u)
                j.status = .succeeded
                j.classification = c.0
                j.result = OCRResult(text: "text of \(u.deletingPathExtension().lastPathComponent)",
                                     classification: c.0, rotationDegrees: 0, errorMessage: nil, errorCode: nil,
                                     enclosure: c.1)
                return j
            }
            e.windowTransportOverride = FakeTransport(verdicts: [2: (splitLetter ? "new" : "continue", 0.99),
                                                                 3: ("new", 0.99), 4: ("new", 0.99)])
            let runSaves = Box<[OCRProcessor.PendingRun]>()
            var run = pending.withoutProgress()
            run.enclosureCovers = savedCovers
            e.activePendingRun = run
            e.pendingRunSaveOverride = { runSaves.value = (runSaves.value ?? []) + [$0] }
            let done = Box<WindowStageOutcome>()
            Task { done.value = await e.runWindowSegmentationStage(files: five, approach: .claude, runConfig: nil,
                                                                   outputDirectory: dir, settings: nil) }
            var offered: [Int: OCRProcessor.EnclosureCoverOptions]?
            for _ in 0..<60 where done.value == nil {
                if e.awaitingBoxFolderConfirmation { e.confirmBoxFolderReview() }
                else if e.awaitingFlaggedReview { e.confirmFlaggedReview() }
                else if e.awaitingDocumentReview {
                    offered = e.enclosureCoverOptions()
                    if let choose, let o = offered?[3] { e.setEnclosureCover(choose, for: o.enclosurePath) }
                    e.confirmDocumentReview()
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            let shape = e.segments.map { s in
                s.texts.map { $0.replacingOccurrences(of: "text of ", with: "") }.joined(separator: "+")
                    + (s.enclosureOf.map { " enclosureOf \($0)" } ?? "")
            }
            lines.append("INFO 9\(label) segments: \(shape.joined(separator: " | "))")
            check("9\(label) the stage finishes", done.value == .done)
            let enclosureSegment = e.segments.firstIndex { $0.texts.first == "text of page-4" }
            let cover = enclosureSegment.flatMap { e.segments[$0].enclosureOf }
            let coverFirst = cover.flatMap { e.segments[$0].texts.first }
            switch label {
            case "a":
                check("9a the enclosure keeps its cover (the letter)", coverFirst == "text of page-2",
                      "cover \(String(describing: cover))")
                check("9a no cover is offered when the proposal stands", offered?.isEmpty == true,
                      "\(String(describing: offered?.keys))")
            case "b":
                check("9b document review offers a cover for the enclosure's row only",
                      offered.map { Array($0.keys) } == [3], "\(String(describing: offered?.keys))")
                check("9b the offered covers are the documents before it in its folder, oldest first",
                      offered?[3]?.covers.map(\.path) == [p2, p3] && offered?[3]?.enclosurePath == p4,
                      "\(String(describing: offered?[3]?.covers.map(\.name)))")
                check("9b a cover left blank leaves the enclosure without one", enclosureSegment != nil && cover == nil,
                      "cover \(String(describing: cover))")
                check("9b the blank choice is saved for a resume",
                      runSaves.value?.last?.enclosureCovers == [p4: ""],
                      "\(String(describing: runSaves.value?.last?.enclosureCovers))")
            case "c":
                check("9c the named cover is the enclosure's cover", coverFirst == "text of page-2",
                      "cover \(String(describing: cover))")
                check("9c the choice is saved for a resume", runSaves.value?.last?.enclosureCovers == [p4: p2],
                      "\(String(describing: runSaves.value?.last?.enclosureCovers))")
                check("9c the review shows the choice", e.enclosureCover(for: p4) == p2)
            case "d":
                check("9d a resume keeps the saved cover", coverFirst == "text of page-2",
                      "cover \(String(describing: cover))")
                check("9d a resumed review shows the saved choice", e.enclosureCover(for: p4) == p2)
            default:
                check("9e a saved cover that is not before the enclosure is ignored",
                      enclosureSegment != nil && cover == nil, "cover \(String(describing: cover))")
            }
            e.cancel()
        }
    }

    /// Answers the window whose pages are `answers` as `FakeTransport` does; every other window waits until its
    /// task is cancelled.
    final class HangingTransport: WindowTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var _calls: [[Int]] = []
        var calls: [[Int]] { lock.withLock { _calls } }
        let answers: [Int]
        private let fake: FakeTransport

        init(answers: [Int], verdicts: [Int: (String, Double)]) {
            self.answers = answers
            fake = FakeTransport(verdicts: verdicts)
        }

        func send(_ r: WindowRequest) async throws -> String {
            lock.withLock { _calls.append(r.pageNumbers) }
            guard r.pageNumbers == answers else {
                try await Task.sleep(for: .seconds(600))
                throw CancellationError()
            }
            return try await fake.send(r)
        }
    }

    private static func makeProcessor(urls: [URL]) -> OCRProcessor {
        let p = OCRProcessor()
        p.taggingMode = .automatic
        p.jobs = urls.enumerated().map { i, u in
            var j = OCRJob(sourceURL: u)
            let cls: DocumentClassification = i == 0 ? .folderLabel : .documentStart
            j.status = .succeeded
            j.classification = cls
            j.result = OCRResult(text: "page \(i + 1) text", classification: cls, rotationDegrees: 0,
                                 errorMessage: nil, errorCode: nil)
            return j
        }
        return p
    }

    /// Poll the main actor until `condition` holds (up to 10 s).
    private static func waitFor(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    private static func syntheticJPEG() -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 60, bitsPerSample: 8,
                                   samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .jpeg, properties: [:]) ?? Data()
    }

    private static func finish() {
        lines.append(failures == 0 ? "ALL PASS" : "FAILURES: \(failures)")
        let text = lines.joined(separator: "\n") + "\n"
        if let out = ProcessInfo.processInfo.environment["SEGMENTATION_REVIEW_TEST_OUT"] {
            try? text.write(toFile: out, atomically: true, encoding: .utf8)
        } else {
            print(text)
        }
    }
}

private extension OCRProcessor.PendingRun {
    func withoutProgress() -> Self {
        var r = self
        r.segmentationWindows = nil
        r.segmentationAnswers = nil
        r.enclosureCovers = nil
        return r
    }
}

#endif
