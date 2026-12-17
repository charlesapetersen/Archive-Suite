#if DEBUG // a test driver, compiled out of Release
import Foundation
import AppKit
import ArchiveCore
import ProcessorCore

/// Headless, key-free ($0) self-test of W49.proc-fix-s042 (suspect S-042), gated by `TAGGING_FAILURE_TEST=1`
/// (`scripts/test-tagging-failure.sh`): a tagging call that fails is reported, not counted as tagged. No real network:
/// every request goes to `NetworkSession.testTransport`, and the driver stops before any call if that seam is not
/// active. No Keychain read, no window, never the corpus: scratch images and PDFs under a temporary folder, removed.
///
/// Five documents through `performTaggingPhase` on a remote gateway, where one metadata call per document stands in
/// for the tagging call and the dating trace (W49.proc-metadata-unified-apply): A answers; B gets a provider 500, C a
/// timeout, D a reply that is not JSON, and E (an input in another folder with B's file name) a 200 whose JSON is an
/// error, not tags. What has to hold:
///   1. B, C, D and E are recorded in `taggingCallFailures` (by their input, with a reason), A is not; B and E are two.
///   2. What is filed: A's output carries its subjects; B-E are still filed, with no subject from the model.
///   3. The existing retry route decides the retries: the 500 and the timeout are asked once each with the page images
///      and once text only (the one call's own fallback), never again (`NetworkSession` retries neither for a paid,
///      non-idempotent call), not again by the tagging phase; no separate tagging or trace call is made.
///   4. The status line counts 1 of 5 tagged and names them; the log section lists all four with reasons.
///   5. A second pass (the final review's Redo) whose calls answer clears the record, and the count is the old one.
@MainActor
enum TaggingFailureTestDriver {
    nonisolated static let envKey = "TAGGING_FAILURE_TEST"
    private static var didRun = false
    private static var lines: [String] = []
    private static var failures = 0

    static func runIfRequested() {
        guard !didRun, ProcessInfo.processInfo.environment[envKey] == "1" else { return }
        didRun = true
        Task { await run() }
    }

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        lines.append("\(ok ? "PASS" : "FAIL"): \(name)\(ok || detail.isEmpty ? "" : " — \(detail)")")
        if !ok { failures += 1 }
    }

    /// Called from concurrent requests, so every access holds the lock.
    private final class Wire: @unchecked Sendable {
        let lock = NSLock()
        /// Each document's one metadata call (W49.proc-metadata-unified-apply), every request it made.
        var asked: [String: Int] = [:]
        /// ...of which sent text only: the call's fallback after its image request on the gateway got no answer.
        var textOnly: [String: Int] = [:]
        /// A separate tagging or dating-trace call, which the one call replaces on this route.
        var separate = 0
        var failing = true
        /// The date part of the one call's reply (and the dating route's image pass): "no" is not a date it can read,
        /// as a failed call is.
        var datingReply = "no"
    }

    nonisolated private static let markers = ["DOCA", "DOCB", "DOCC", "DOCD", "DOCE"]
    nonisolated private static let goodReply =
        #"{"year": "1918", "month": "03 March", "day": "Day 12", "date_uncertain": false, "subject_tags": ["War Department", "Military Intelligence"], "format": "memo"}"#

    private static func install(_ wire: Wire) {
        NetworkSession.testTransport = { request in
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            // A string on the text-only route; the page images then the text on the gateway's image request.
            let content = (body?["messages"] as? [[String: Any]])?.first?["content"]
            let prompt = UnifiedMetadataStub.text(of: content) ?? ""
            let ok = { (content: String) throws -> (Data, URLResponse) in
                (try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]]),
                 HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            guard UnifiedMetadataStub.isUnified(content) else {   // the dating route's image pass, or a separate call
                return try ok(wire.lock.withLock {
                    if prompt.contains("You are a metadata tagging assistant")
                        || prompt.contains("You are dating a document") { wire.separate += 1 }
                    return wire.datingReply
                })
            }
            // The document's own text comes first in the call; its neighbours' openings follow.
            let marker = markers.compactMap { m in prompt.range(of: m).map { (m, $0.lowerBound) } }
                .min { $0.1 < $1.1 }?.0 ?? ""
            let (failing, trace): (Bool, String) = wire.lock.withLock {
                wire.asked[marker, default: 0] += 1
                if UnifiedMetadataStub.imageCount(content) == 0 { wire.textOnly[marker, default: 0] += 1 }
                return (wire.failing, wire.datingReply)
            }
            // The tagging reply each document's old call got, composed into the one reply; one that is not the tag
            // JSON (D's refusal, E's error body) comes back as it is, so the one call fails as that tagging call did.
            let answer = { (tagging: String) throws -> (Data, URLResponse) in
                try ok(UnifiedMetadataStub.compose(tagging: tagging, trace: trace))
            }
            guard failing else { return try answer(goodReply) }
            switch marker {
            case "DOCB":
                return (Data(#"{"error": {"message": "upstream overloaded"}}"#.utf8),
                        HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!)
            case "DOCC": throw URLError(.timedOut)
            case "DOCD": return try answer("I am sorry, I cannot tag this document.")
            case "DOCE": return try answer(#"{"error": {"message": "quota exceeded"}}"#)
            default: return try answer(goodReply)
            }
        }
    }

    static func run() async {
        await endToEnd()
        lines.append(failures == 0 ? "ALL PASS" : "FAILURES \(failures)")
        let text = lines.joined(separator: "\n") + "\n"
        if let out = ProcessInfo.processInfo.environment["TAGGING_FAILURE_TEST_OUT"] {
            try? text.write(toFile: out, atomically: true, encoding: .utf8)
        } else {
            print(text)
        }
        exit(failures == 0 ? 0 : 1)
    }

    private static func endToEnd() async {
        let fm = FileManager.default
        check("seam dormant before install", !NetworkSession.testTransportIsActive)
        let wire = Wire()
        install(wire)
        defer { NetworkSession.testTransport = nil }
        guard NetworkSession.testTransportIsActive else {
            check("the injected transport is active", false, "stopping before any request")
            return
        }
        guard let route = OpenRouterRoute.catalog.first else { check("an OpenRouter route", false); return }
        let tmp = fm.temporaryDirectory.appendingPathComponent("APTagFail-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        let outDir = tmp.appendingPathComponent("out", isDirectory: true)
        try? fm.createDirectory(at: outDir, withIntermediateDirectories: true)

        let p = OCRProcessor()
        p.taggingMode = .automatic
        p.currentGateway = GatewayConfig(baseURL: "https://gateway.test/v1", modelID: "some-tagging-model",
                                         displayName: "Gateway")
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8,
                                      samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        // E's input is in another folder under B's file name: two failures, not one.
        let sub = tmp.appendingPathComponent("sub", isDirectory: true)
        try? fm.createDirectory(at: sub, withIntermediateDirectories: true)
        let files = markers.map { $0 == "DOCE" ? sub.appendingPathComponent("DOCB.jpg") : tmp.appendingPathComponent("\($0).jpg") }
        for f in files { if let d = bitmap?.representation(using: .jpeg, properties: [:]) { try? d.write(to: f) } }
        p.jobs = markers.enumerated().map { i, m in
            var job = OCRJob(sourceURL: files[i])
            job.result = OCRResult(text: "\(m) MEMORANDUM\nTo: Files\nMarch 12, 1918", classification: .documentStart,
                                   errorMessage: nil, errorCode: nil)
            job.classification = .documentStart
            job.status = .succeeded
            return job
        }
        var outputs: [String: URL] = [:]
        var map: [URL: URL] = [:]
        for (i, m) in markers.enumerated() {
            let pdf = outDir.appendingPathComponent("\(m).pdf")
            if let result = p.jobs[i].result {
                _ = try? PDFGenerator().generate(imageURL: files[i], result: result, model: route.model, outputURL: pdf,
                                                 originalFileName: files[i].lastPathComponent)
            }
            outputs[m] = pdf
            map[files[i]] = pdf
        }
        p.outputURLMap = map
        p.rebuildSegments(files: files)
        check("five segments", p.segments.count == 5, "\(p.segments.count)")
        func tagsOf(_ m: String) -> [String] {
            guard let u = outputs[m], case .success(let names, _) = TagReading.read(u) else { return [] }
            return names
        }

        await p.performTaggingPhase(provider: .gemini, model: route.model, apiKey: "", outputDirectory: outDir)
        let named = p.taggingFailureNames.map(\.name)
        check("1 B, C, D and E are recorded as failed calls, A is not; B and E (one name, two folders) are two",
              named.sorted() == ["DOCB.jpg", "DOCB.jpg", "DOCC.jpg", "DOCD.jpg"], "\(p.taggingFailureNames)")
        check("1 each failure has a reason", p.taggingCallFailures.allSatisfy { !$0.reason.isEmpty })
        check("1 D's reason says the reply was not the tag JSON",
              p.taggingFailureNames.first { $0.name == "DOCD.jpg" }?.reason == "the reply was not the tag JSON",
              "\(p.taggingFailureNames)")
        check("1 E's error JSON with a 200 is a failed call too",
              p.taggingCallFailures.first { $0.source == files[4] }?.reason == "the reply was not the tag JSON",
              "\(p.taggingFailureNames)")
        check("1 B's 500 says its status",
              p.taggingCallFailures.first { $0.source == files[1] }?.reason.contains("HTTP 500") == true,
              "\(p.taggingFailureNames)")
        check("1 C's timeout says so",
              p.taggingCallFailures.first { $0.source == files[2] }?.reason == "the request timed out",
              "\(p.taggingFailureNames)")
        check("2 A is filed with its subjects", tagsOf("DOCA").contains("War Department"), "\(tagsOf("DOCA"))")
        for m in ["DOCB", "DOCC", "DOCD", "DOCE"] {
            check("2 \(m) is still filed (its output is there) with no subject from the model",
                  fm.fileExists(atPath: outputs[m]!.path) && !tagsOf(m).contains("War Department"), "\(tagsOf(m))")
        }
        let (asked, textOnly, separate) = wire.lock.withLock { (wire.asked, wire.textOnly, wire.separate) }
        check("3 each document's one call is asked once with its page images, and the 500 and the timeout once more "
              + "text only, its own fallback (the network route retries neither for a paid call)",
              asked == ["DOCA": 1, "DOCB": 2, "DOCC": 2, "DOCD": 1, "DOCE": 1]
              && textOnly == ["DOCB": 1, "DOCC": 1], "asked \(asked), text only \(textOnly)")
        check("3 ...and no separate tagging or dating-trace call is made", separate == 0, "\(separate)")

        let suffix = OCRProcessor.taggedSegmentsSuffix(segments: p.segments.count, failures: p.taggingFailureNames)
        check("4 the status line counts 1 of 5 tagged", suffix.hasPrefix(" 1 of 5 segments tagged."), suffix)
        check("4 ...and names the documents, in the plural",
              ["DOCB.jpg", "DOCC.jpg", "DOCD.jpg"].filter(suffix.contains).count >= 2 && suffix.contains("+1 more")
              && suffix.contains("4 documents' tagging calls failed") && !suffix.contains("DOCA"), suffix)
        let log = OCRProcessor.taggingFailureLogLines(p.taggingFailureNames)
        check("4 the log section lists all four with their reasons",
              log.count == 6 && log.contains("  \u{2022} DOCD.jpg: the reply was not the tag JSON"), "\(log)")
        check("4 one failure reads in the singular",
              OCRProcessor.taggedSegmentsSuffix(segments: 2, failures: [("X.jpg", "the request timed out")])
              .contains("1 document's tagging call failed (X.jpg): the request timed out — it was filed"))
        check("4 a clean pass says only the count",
              OCRProcessor.taggedSegmentsSuffix(segments: 4, failures: []) == " 4 segments tagged."
              && OCRProcessor.taggingFailureLogLines([]).isEmpty)
        let many = (1...5).map { (name: "P\($0).jpg", reason: "bad response") }
        let manySuffix = OCRProcessor.taggedSegmentsSuffix(segments: 9, failures: many)
        check("4 five failures: four of nine tagged, three named and the rest counted, the reason said once",
              manySuffix.hasPrefix(" 4 of 9 segments tagged.") && manySuffix.contains("+2 more")
              && manySuffix.components(separatedBy: "bad response").count == 2, manySuffix)

        p.forgetOutputWarnings(forSources: [files[1]])
        check("4 an output removed in review takes its record with it",
              Set(p.taggingCallFailures.map(\.source)) == Set([files[2], files[3], files[4]]), "\(p.taggingFailureNames)")

        // 5. Redo: the calls answer now, so the record clears and every document gets its subjects.
        wire.lock.withLock { wire.failing = false }
        await p.performTaggingPhase(provider: .gemini, model: route.model, apiKey: "", outputDirectory: outDir)
        check("5 a Redo whose calls answer clears the record", p.taggingCallFailures.isEmpty, "\(p.taggingFailureNames)")
        check("5 ...and files every document with its subjects",
              markers.allSatisfy { tagsOf($0).contains("War Department") }, "\(markers.map(tagsOf))")
        check("5 ...and the status line is the plain count",
              OCRProcessor.taggedSegmentsSuffix(segments: p.segments.count, failures: p.taggingFailureNames)
              == " 5 segments tagged.")

        // 6. W49.proc-unified-pipeline-1: a run's tagging answers are kept in its pending run as they land, and a
        //    resume reuses them, asking only the calls that failed. On this route each is the one metadata call, whose
        //    date part must answer too (its trace); the stub's `datingReply` is that part.
        let runtime = p.makePendingRunSnapshot(imageScale: 1, gatewayConfig: nil)
        let pending = OCRProcessor.PendingRun(
            provider: .gemini, model: route.model, thinkingLevel: nil, fileURLs: files, outputDirectory: outDir,
            enableTagging: true, enableCollectionSegmentation: false,
            confirmCollectionIDs: false, reviewDocumentSegmentation: false, preOCRedInput: false,
            previousTextCharCount: 0, sendPreviousImage: false, customPrompt: nil,
            startedAt: Date(timeIntervalSince1970: 1_800_000_000), gatewayConfig: nil, completedResults: [:],
            runtimeConfig: runtime)
        var saves: [OCRProcessor.PendingRun] = []
        p.pendingRunSaveOverride = { saves.append($0) }
        defer { p.pendingRunSaveOverride = nil; p.activePendingRun = nil }
        p.activePendingRun = pending
        wire.lock.withLock { wire.failing = false; wire.asked = [:] }
        await p.performTaggingPhase(provider: .gemini, model: route.model, apiKey: "", outputDirectory: outDir)
        check("6 a segment whose one call gave no readable date is not kept, though its tags came back",
              saves.isEmpty && p.activePendingRun?.taggingProgress == nil, "\(saves.count) saves")
        wire.lock.withLock {
            wire.failing = true; wire.asked = [:]; wire.textOnly = [:]
            wire.datingReply = #"{"year": 1918, "date_uncertain": false}"#
        }
        await p.performTaggingPhase(provider: .gemini, model: route.model, apiKey: "", outputDirectory: outDir)
        let kept = saves.last?.taggingProgress ?? [:]
        check("6 the answer that came back is kept, the four failed calls are not", kept.count == 1 && saves.count == 1,
              "\(kept.count) kept in \(saves.count) saves")
        check("6 the kept answer is A's", kept.values.first?.tags.subjectTags.contains("War Department") == true)
        let print0 = OCRProcessor.pendingRunFingerprintV2(pending)
        check("6 the kept answers leave the run's fingerprint alone",
              print0 != nil && OCRProcessor.pendingRunFingerprintV2(saves.last ?? pending) == print0)
        let decoded = (try? JSONEncoder().encode(saves.last ?? pending))
            .flatMap { try? JSONDecoder().decode(OCRProcessor.PendingRun.self, from: $0) }
        check("6 they survive the manifest's JSON", decoded?.taggingProgress?.keys.sorted() == kept.keys.sorted())

        // The resume: the manifest as read back, the calls answering now.
        p.activePendingRun = decoded
        for m in markers { if let u = outputs[m] { _ = try? MacOSTagger.applyTags([], to: u, stampUnread: false) } }
        wire.lock.withLock { wire.failing = false; wire.asked = [:] }
        await p.performTaggingPhase(provider: .gemini, model: route.model, apiKey: "", outputDirectory: outDir)
        let resumedAsks = wire.lock.withLock { wire.asked }
        check("6 a resume does not ask A's one call again", resumedAsks["DOCA"] == nil, "\(resumedAsks)")
        check("6 ...and asks each failed call once (its image request answers now)",
              ["DOCB", "DOCC", "DOCD", "DOCE"].allSatisfy { resumedAsks[$0] == 1 }, "\(resumedAsks)")
        check("6 ...and files every document with its subjects, A's from the kept answer",
              markers.allSatisfy { tagsOf($0).contains("War Department") }, "\(markers.map(tagsOf))")
        check("6 ...and keeps all five now", saves.last?.taggingProgress?.count == 5,
              "\(saves.last?.taggingProgress?.count ?? 0)")

        // 8a. S-301: Skip Dating & Resume must reuse the five saved tag answers (dropping their dates)
        //     instead of re-keying them and buying every tag call again.
        p.activePendingRun = saves.last ?? pending
        for m in markers { if let u = outputs[m] { _ = try? MacOSTagger.applyTags([], to: u, stampUnread: false) } }
        wire.lock.withLock { wire.failing = false; wire.asked = [:] }
        p.resumeSkips = ResumeStageSkips(dating: true)
        await p.performTaggingPhase(provider: .gemini, model: route.model, apiKey: "", outputDirectory: outDir)
        p.resumeSkips = ResumeStageSkips()
        let skipDatingAsks = wire.lock.withLock { wire.asked }
        check("8a S-301: Skip Dating & Resume reuses saved tag answers without re-buying tag calls",
              skipDatingAsks.isEmpty, "\(skipDatingAsks)")
        check("8a S-301: reused answers keep subjects and drop dates",
              markers.allSatisfy { tagsOf($0).contains("War Department") && !tagsOf($0).contains("1918") },
              "\(markers.map(tagsOf))")

        // A segment whose text changed since is asked again: its key no longer matches.
        p.jobs[0].result = OCRResult(text: "DOCA MEMORANDUM\nTo: Files\nMarch 13, 1918", classification: .documentStart,
                                     errorMessage: nil, errorCode: nil)
        p.rebuildSegments(files: files)
        wire.lock.withLock { wire.asked = [:] }
        await p.performTaggingPhase(provider: .gemini, model: route.model, apiKey: "", outputDirectory: outDir)
        let changedAsks = wire.lock.withLock { wire.asked }
        check("6 a segment whose text changed is asked again", changedAsks["DOCA"] == 1, "\(changedAsks)")
        check("6 ...with B-D, whose calls read its text as a neighbour; E, beyond their reach, is not",
              ["DOCB", "DOCC", "DOCD"].allSatisfy { changedAsks[$0] == 1 } && changedAsks["DOCE"] == nil,
              "\(changedAsks)")

        // Redo asks every call again, so the kept answers go.
        p.forgetTaggingProgress()
        check("6 Redo forgets the kept answers", p.activePendingRun?.taggingProgress == nil
              && saves.last?.taggingProgress == nil)

        // 7. W49.proc-resume-later-steps: paid-batch tagging progress, collection identification calls,
        //    Auto-date prefetches, and confirmed review answers survive JSON round-trip and reuse on resume.
        let model = route.model
        let batch0 = OCRProcessor.PendingBatch(
            batchId: "batches/resume-later-1",
            provider: .gemini,
            model: model,
            thinkingLevel: nil,
            fileURLs: files,
            outputDirectory: outDir,
            enableTagging: true,
            enableCollectionSegmentation: true,
            sendPreviousImage: false,
            submittedAt: Date(timeIntervalSince1970: 1_800_000_000),
            confirmCollectionIDs: true,
            taggingMode: .automatic,
            lifecycleVersion: OCRProcessor.PendingBatch.currentLifecycleVersion,
            submittedChunkIds: ["batches/resume-later-1"]
        )
        let batchNoPostOCR = OCRProcessor.PendingBatch(
            batchId: "batches/plain-1", provider: .gemini, model: model, thinkingLevel: nil,
            fileURLs: files, outputDirectory: outDir, enableTagging: false,
            enableCollectionSegmentation: false, sendPreviousImage: false,
            submittedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        check("7 PendingBatch.keepsPostOCRProgress reflects post-OCR stages",
              batch0.keepsPostOCRProgress && !batchNoPostOCR.keepsPostOCRProgress)

        let batchFP0 = OCRProcessor.pendingBatchLifecycleFingerprint(batch0)
        var batchSaves: [OCRProcessor.PendingBatch] = []
        p.activePendingRun = nil
        p.pendingBatchSaveOverride = { batchSaves.append($0) }
        defer { p.pendingBatchSaveOverride = nil; p.activePendingBatch = nil }
        p.activePendingBatch = batch0

        // 7a. Paid-batch automatic tagging persistence & reuse
        let sampleTags = SavedSegmentTags(tags: GeneratedTags(subjectTags: ["Treasury"]),
                                          entities: nil, dating: nil, fields: nil)
        p.persistTaggingProgress(sampleTags, key: "seg-k1", sources: [files[0]])
        check("7a paid batch keeps taggingProgress",
              p.savedTaggingProgress["seg-k1"]?.tags.subjectTags == ["Treasury"]
              && batchSaves.last?.taggingProgress?["seg-k1"] != nil)
        check("7a paid-batch taggingProgress leaves lifecycleFingerprint unchanged",
              batchFP0 != nil && OCRProcessor.pendingBatchLifecycleFingerprint(batchSaves.last ?? batch0) == batchFP0)
        let batchDecoded = (try? JSONEncoder().encode(batchSaves.last ?? batch0))
            .flatMap { try? JSONDecoder().decode(OCRProcessor.PendingBatch.self, from: $0) }
        check("7a paid-batch taggingProgress survives JSON round-trip",
              batchDecoded?.taggingProgress?["seg-k1"]?.tags.subjectTags == ["Treasury"])
        p.forgetTaggingProgress()
        check("7a Redo forgets paid-batch taggingProgress", p.activePendingBatch?.taggingProgress == nil)

        // 7b. Collection identification LLM calls reused from cache without network
        let boxTextA = "BOX 14\nJOEL DEAN PAPERS"
        let boxTextB = "BOX 15\nDEAVER & HANNAFORD"
        let extKeyA = OCRProcessor.collectionExtractionKey(text: boxTextA, provider: .gemini, model: model)
        let extKeyB = OCRProcessor.collectionExtractionKey(text: boxTextB, provider: .gemini, model: model)
        let clusKey = OCRProcessor.collectionClusterKey(names: ["Joel Dean Papers", "Deaver and Hannaford"],
                                                        provider: .gemini, model: model)
        check("7b collection keys distinguish distinct box texts", extKeyA != extKeyB)
        p.persistCollectionExtraction("Joel Dean Papers", key: extKeyA, sources: files)
        p.persistCollectionExtraction("Deaver and Hannaford", key: extKeyB, sources: files)
        p.persistCollectionCluster(["Joel Dean Papers": "Joel Dean Papers",
                                    "Deaver and Hannaford": "Deaver and Hannaford"],
                                   key: clusKey, sources: files)
        let cachedSegs = await CollectionSegmenter().segment(
            files: Array(files.prefix(3)),
            classifications: [.boxLabel, .documentStart, .boxLabel],
            texts: [boxTextA, "Body text", boxTextB],
            provider: .gemini, model: model, thinkingLevel: nil, apiKey: "",
            savedExtractions: p.savedPostOCRProgress.collectionExtractions ?? [:],
            savedClusters: p.savedPostOCRProgress.collectionClusters ?? [:],
            onStatus: { _ in }
        )
        check("7b CollectionSegmenter reuses cached extractions and cluster map with zero LLM calls",
              cachedSegs.map(\.collectionName) == ["Joel Dean Papers", "Deaver and Hannaford"],
              "\(cachedSegs.map(\.collectionName))")

        // 7c. Auto-date prefetch cache reused by fetchManualSegDate with zero LLM calls
        let prefInput = DateRoute.Input(text: "Memorandum dated March 14, 1947", near: [],
                                        pages: [(url: files[0], rotation: 0)])
        let prefKey = OCRProcessor.autoDatePrefetchKey(
            localImage: false, provider: .gemini, model: model, dayFirst: false,
            imageEveryDocument: false, input: prefInput
        )
        let cachedDecision = DateRoute.decide(text: "Memorandum dated March 14, 1947", near: [],
                                              traceRaw: #"{"year": 1947, "quote": "March 14, 1947"}"#,
                                              image: nil, imageNote: "not sent")
        p.persistAutoDatePrefetch(cachedDecision, key: prefKey, sources: [files[0]])
        let postOCRBatchDecoded = (try? JSONEncoder().encode(batchSaves.last ?? batch0))
            .flatMap { try? JSONDecoder().decode(OCRProcessor.PendingBatch.self, from: $0) }
        check("7c autoDatePrefetches survives paid-batch JSON and leaves lifecycleFingerprint alone",
              batchFP0 != nil && OCRProcessor.pendingBatchLifecycleFingerprint(batchSaves.last ?? batch0) == batchFP0
              && postOCRBatchDecoded?.postOCRProgress?.autoDatePrefetches?[prefKey]?.year == 1947)
        p.jobs[0].result = OCRResult(text: "Memorandum dated March 14, 1947", classification: .documentStart,
                                     errorMessage: nil, errorCode: nil)
        p.manualSegAutoDate = true
        p.manualSegProvider = .gemini
        p.manualSegModel = model
        p.manualSegApiKey = ""
        p.manualSegImages = [ManualSegImage(fileIndex: 0, url: files[0], rotationDegrees: 0, kind: .document)]
        p.manualSegConsumed = []
        p.manualSegRemoved = []
        p.manualSegCompleted = []
        p.manualSegDraftTags = SegmentTagData()
        p.manualSegDateFetching = false
        await p.fetchManualSegDate(forIndices: [0])
        check("7c fetchManualSegDate reuses cached Auto-date decision without calling the network",
              p.manualSegDraftTags.year == "1947" && !p.manualSegDateFetching,
              "year=\(p.manualSegDraftTags.year)")

        // 7d. Confirmed review answers (full segmentation, box/folder, manual tagging, manual seg+tag, collection)
        //     apply directly on resume without awaiting the UI sheets again.
        let stdPaths = files.map { $0.standardizedFileURL.path }
        p.persistFullSegmentationReview(
            SavedFullSegmentationReview(
                filePaths: stdPaths,
                classifications: [stdPaths[0]: .boxLabel, stdPaths[1]: .documentStart,
                                  stdPaths[2]: .documentContinuation, stdPaths[3]: .documentStart,
                                  stdPaths[4]: .documentStart],
                removedPaths: [],
                enclosureCovers: [stdPaths[3]: stdPaths[1]]
            ),
            sources: files
        )
        await p.showFullSegmentationReview(files: files)
        check("7d showFullSegmentationReview reuses saved answers without awaiting UI",
              !p.awaitingDocumentReview
              && p.jobs[0].classification == .boxLabel
              && p.jobs[2].classification == .documentContinuation
              && p.enclosureCoverChoices[stdPaths[3]] == stdPaths[1])

        p.persistBoxFolderConfirmation(
            SavedBoxFolderConfirmation(itemPaths: [stdPaths[0]], classifications: [stdPaths[0]: .folderLabel]),
            sources: files
        )
        await p.showBoxFolderConfirmation(files: files)
        check("7d showBoxFolderConfirmation reuses saved reclassification without awaiting UI",
              !p.awaitingBoxFolderConfirmation && p.jobs[0].classification == .folderLabel)

        // Restore boxLabel on page 0 for collection review check
        p.jobs[0].classification = .boxLabel
        p.jobs[0].result = p.jobs[0].result?.with(classification: .boxLabel, rotationDegrees: 0)
        p.jobs[0].result = OCRResult(text: boxTextA, classification: .boxLabel, errorMessage: nil, errorCode: nil)
        p.persistCollectionReview(
            SavedCollectionReview(
                filePaths: stdPaths, hasBoxes: true, noBoxCollectionName: nil,
                boxClassifications: [stdPaths[0]: .boxLabel],
                boxCollectionNames: [stdPaths[0]: "Confirmed Dean Papers"]
            ),
            sources: files
        )
        await p.performCollectionSegmentation(
            files: files, provider: .gemini, model: model, thinkingLevel: nil, apiKey: "",
            outputDirectory: outDir, confirmBeforeOrganizing: true
        )
        check("7d performCollectionSegmentation reuses saved collection review without awaiting UI",
              !p.awaitingCollectionConfirmation
              && p.collectionSegments.first?.collectionName == "Confirmed Dean Papers",
              "\(p.collectionSegments.map(\.collectionName))")

        // Manual tagging completed review check
        p.rebuildSegments(files: files)
        let taggableFirsts = p.segments.filter { !$0.isBox && !$0.isFolder }
            .compactMap { $0.pdfURLs.first?.standardizedFileURL.path }
        let savedCards = Dictionary(uniqueKeysWithValues: taggableFirsts.map { path in
            (path, SavedManualTagCard(
                firstPagePath: path, year: "1948", month: "4 April", day: "",
                dateUncertain: false, dateEdited: true, sentWith: "", sentWithUncertain: false,
                subjectTags: ["Saved Manual Tag"], quality: 2,
                enclosureCoverFirstPagePath: "", standingDating: nil
            ))
        })
        p.mutatePostOCRProgress(sources: files) { progress in
            progress.manualTagging = SavedManualTaggingReview(
                segmentFirstPaths: taggableFirsts, cards: savedCards, completed: true
            )
        }
        await p.performManualTaggingPhase(
            mode: .human, provider: .gemini, model: model, thinkingLevel: nil, apiKey: "",
            outputDirectory: outDir
        )
        check("7d performManualTaggingPhase reuses completed manual cards without awaiting UI",
              !p.awaitingManualTagging
              && p.appliedGeneratedTags[files[1]]?.subjectTags == ["Saved Manual Tag"]
              && p.appliedGeneratedTags[files[1]]?.year == "1948"
              && p.appliedGeneratedTags[files[1]]?.quality == 2)

        // Manual segment & tag completed review check. A completed review has consumed every document page: the saved
        // tags apply only to the exact pages a card was reviewed for (W49.proc-review-undo checkpoint 9), so pages C-D
        // and E carry cards of their own; with only A-B's, C and D would be continuations of A's segment and A's card
        // would no longer match it.
        p.mutatePostOCRProgress(sources: files) { progress in
            progress.manualSegmentAndTag = SavedManualSegmentAndTagReview(
                filePaths: stdPaths,
                kinds: Dictionary(uniqueKeysWithValues: stdPaths.map { ($0, "document") }),
                rotations: Dictionary(uniqueKeysWithValues: stdPaths.map { ($0, 0) }),
                removedPaths: [],
                completedSegments: [
                    SavedManualSegmentEntry(
                        pagePaths: [stdPaths[0], stdPaths[1]], year: "1949", month: "", day: "",
                        dateUncertain: false, sentWith: "", sentWithUncertain: false,
                        subjectTags: ["Manual Seg Tag"], quality: 3, standingDating: nil
                    ),
                    SavedManualSegmentEntry(
                        pagePaths: [stdPaths[2], stdPaths[3]], year: "1950", month: "", day: "",
                        dateUncertain: false, sentWith: "", sentWithUncertain: false,
                        subjectTags: ["Manual Seg Tag C"], quality: 3, standingDating: nil
                    ),
                    SavedManualSegmentEntry(
                        pagePaths: [stdPaths[4]], year: "1951", month: "", day: "",
                        dateUncertain: false, sentWith: "", sentWithUncertain: false,
                        subjectTags: ["Manual Seg Tag E"], quality: 3, standingDating: nil
                    ),
                ],
                completed: true
            )
        }
        await p.performManualSegmentAndTag(
            autoDate: false, provider: .gemini, model: model, thinkingLevel: nil, apiKey: "",
            outputDirectory: outDir, preOCRed: true, files: files
        )
        check("7d performManualSegmentAndTag reuses completed manual segments without awaiting UI",
              !p.awaitingManualSegTag
              && p.appliedGeneratedTags[files[0]]?.subjectTags == ["Manual Seg Tag"]
              && p.appliedGeneratedTags[files[0]]?.year == "1949"
              && p.jobs[1].classification == .documentContinuation)

        // 8b. S-298: resumeSkips must not leak after cancel(), startProcessing(), or an early-returning resumeRun().
        p.resumeSkips = ResumeStageSkips(tagging: true)
        p.pendingPromptResumeSkips = ResumeStageSkips(dating: true)
        p.cancel()
        check("8b S-298: cancel() clears resumeSkips and pendingPromptResumeSkips",
              p.resumeSkips.isEmpty && p.pendingPromptResumeSkips.isEmpty,
              "\(p.resumeSkips) / \(p.pendingPromptResumeSkips)")

        p.resumeSkips = ResumeStageSkips(dating: true)
        await p.startProcessing(
            files: [], provider: .gemini, model: model, thinkingLevel: nil, apiKey: "",
            outputDirectory: outDir, batchMode: false, enableTagging: true,
            segmentationContext: SegmentationContext(previousTextCharCount: 0, sendPreviousImage: false,
                                                     customPrompt: nil, imageScale: 1)
        )
        check("8b S-298: startProcessing clears resumeSkips even on early return", p.resumeSkips.isEmpty, "\(p.resumeSkips)")

        p.resumeSkips = ResumeStageSkips(tagging: true)
        p.catalogueStopUnwinding = true
        await p.resumeRun(apiKey: "")
        p.catalogueStopUnwinding = false
        check("8b S-298: early-returning resumeRun clears resumeSkips", p.resumeSkips.isEmpty, "\(p.resumeSkips)")

        // 8c. S-299: completeRun summary must not say "N segments tagged." after Skip Tagging.
        p.rebuildSegments(files: files)
        p.resumeSkips = ResumeStageSkips(tagging: true)
        await p.performTaggingPhase(provider: .gemini, model: model, apiKey: "", outputDirectory: outDir)
        await p.completeRun(.init(
            outputDirectory: outDir, enableTagging: true, enableCollectionSegmentation: false,
            preOCRed: true, exportingImages: false, stampsUnread: false, clearsPendingRun: false
        ))
        check("8c S-299: completion summary does not claim segments tagged after Skip Tagging",
              !p.statusMessage.contains("segments tagged")
              && p.statusMessage.lowercased().contains("tagging skipped"),
              p.statusMessage)
        check("8c S-299: partial mid-run Skip Tagging reports both tagged and skipped counts",
              OCRProcessor.taggedSegmentsSuffix(segments: 5, failures: [], skipped: 2)
                  == " 3 of 5 segments tagged (tagging skipped for 2 segments).")
        check("8c S-299: full Skip Tagging uses singular for one segment",
              OCRProcessor.taggedSegmentsSuffix(segments: 1, failures: [], skipped: 1)
                  == " Tagging skipped for 1 segment.")
        check("8c S-299: partial Skip Tagging with a failed segment keeps tagged, skipped, and failure counts",
              OCRProcessor.taggedSegmentsSuffix(segments: 5, failures: [("doc.pdf", "HTTP 500")], skipped: 2)
                  .hasPrefix(" 2 of 5 segments tagged (tagging skipped for 2 segments). ⚠️ 1 document's tagging call failed"))

        // 8d. S-300: Skip Tagging and Skip Dating are honoured by manual tagging and Segment & Tag.
        p.activePendingRun = nil
        p.activePendingBatch = nil
        p.rebuildSegments(files: files)
        p.resumeSkips = ResumeStageSkips(tagging: true)
        var manualSawAwaiting = false
        let manualSkipWatch = Task { @MainActor in
            for _ in 0..<12 where !p.awaitingManualTagging && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(25))
            }
            guard !Task.isCancelled else { return }
            if p.awaitingManualTagging { manualSawAwaiting = true; p.cancel() }
        }
        let manualSkipped = await p.performManualTaggingPhase(
            mode: .autoDate, provider: .gemini, model: model, thinkingLevel: nil, apiKey: "",
            outputDirectory: outDir
        )
        manualSkipWatch.cancel()
        check("8d S-300: performManualTaggingPhase honours Skip Tagging without awaiting UI",
              manualSkipped && !manualSawAwaiting && !p.awaitingManualTagging && p.resumeSkips.isEmpty,
              "accepted=\(manualSkipped) sawAwaiting=\(manualSawAwaiting) skips=\(p.resumeSkips)")

        p.resumeSkips = ResumeStageSkips(tagging: true)
        var segTagSawAwaiting = false
        let segTagSkipWatch = Task { @MainActor in
            for _ in 0..<12 where !p.awaitingManualSegTag && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(25))
            }
            guard !Task.isCancelled else { return }
            if p.awaitingManualSegTag { segTagSawAwaiting = true; p.cancel() }
        }
        let segTagSkipped = await p.performManualSegmentAndTag(
            autoDate: true, provider: .gemini, model: model, thinkingLevel: nil, apiKey: "",
            outputDirectory: outDir, preOCRed: true, files: files
        )
        segTagSkipWatch.cancel()
        check("8d S-300: performManualSegmentAndTag honours Skip Tagging without awaiting UI",
              segTagSkipped && !segTagSawAwaiting && !p.awaitingManualSegTag && p.resumeSkips.isEmpty,
              "accepted=\(segTagSkipped) sawAwaiting=\(segTagSawAwaiting) skips=\(p.resumeSkips)")

        var manualDateLoadingObserved: [Bool] = []
        p.resumeSkips = ResumeStageSkips(dating: true)
        let manualDateWatch = Task { @MainActor in
            for _ in 0..<20 where !p.awaitingManualTagging && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(25))
            }
            guard !Task.isCancelled else { return }
            manualDateLoadingObserved = p.manualTagSegments.map(\.dateLoading)
            if p.awaitingManualTagging { p.cancel() }
        }
        _ = await p.performManualTaggingPhase(
            mode: .autoDate, provider: .gemini, model: model, thinkingLevel: nil, apiKey: "",
            outputDirectory: outDir
        )
        manualDateWatch.cancel()
        p.resumeSkips = ResumeStageSkips()
        check("8d S-300: performManualTaggingPhase honours Skip Dating (no dateLoading prefetch)",
              !manualDateLoadingObserved.isEmpty && manualDateLoadingObserved.allSatisfy { !$0 },
              "dateLoading=\(manualDateLoadingObserved) segs=\(p.segments.count)")

        var segTagAutoDateObserved: Bool? = nil
        p.resumeSkips = ResumeStageSkips(dating: true)
        let segTagDateWatch = Task { @MainActor in
            for _ in 0..<20 where !p.awaitingManualSegTag && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(25))
            }
            guard !Task.isCancelled else { return }
            segTagAutoDateObserved = p.manualSegAutoDate
            if p.awaitingManualSegTag { p.cancel() }
        }
        _ = await p.performManualSegmentAndTag(
            autoDate: true, provider: .gemini, model: model, thinkingLevel: nil, apiKey: "",
            outputDirectory: outDir, preOCRed: true, files: files
        )
        segTagDateWatch.cancel()
        p.resumeSkips = ResumeStageSkips()
        check("8d S-300: performManualSegmentAndTag honours Skip Dating (manualSegAutoDate disabled)",
              segTagAutoDateObserved == false,
              "manualSegAutoDate=\(String(describing: segTagAutoDateObserved))")

    }
}
#endif
