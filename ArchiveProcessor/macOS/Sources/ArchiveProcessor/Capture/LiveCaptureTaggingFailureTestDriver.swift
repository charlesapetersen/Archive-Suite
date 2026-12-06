#if DEBUG
import AppKit
import ArchiveCore
import Foundation
import PDFKit
import ProcessorCore

/// Drives Live Capture from page receipt through Skip and Finish on synthetic pages.
/// W49.proc-fix-s045 — the regression for S-045: the refused document is named with its reason in its row and in the
/// Finish summary, and the control document stays clean.
@MainActor
enum LiveCaptureTaggingFailureTestDriver {
    nonisolated static let envKey = "LIVECAPTURE_TAGGING_FAILURE_TEST"
    private static var didRun = false
    nonisolated private static let gatewayDocuments = ["CONTROL-MEMO", "REFUSED-MEMO", "FALLBACK-MEMO"]

    private actor Gateway {
        private(set) var statuses: [Int] = []
        private(set) var macModels: [String] = []
        private(set) var pageRequests = 0
        private(set) var fieldRequests = 0
        /// W49.proc-metadata-unified-apply: the one metadata calls, and those that carried page images.
        private(set) var unifiedRequests = 0
        private(set) var unifiedWithImages = 0

        func respond(to request: URLRequest) throws -> (Data, URLResponse) {
            guard let url = request.url,
                  let body = request.httpBody,
                  let json = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let messages = json["messages"] as? [[String: Any]] else { throw URLError(.badServerResponse) }
            if let model = json["model"] as? String,
               url.host == "127.0.0.1", url.port == 8080,
               model == ItemFieldExtractor.macImageModel || model == ItemFieldExtractor.macTextModel {
                macModels.append(model)
                let text = model == ItemFieldExtractor.macImageModel
                    ? #"{"kind":"report","byline":["Mary Jones"]}"#
                    : #"{"kind":"newsletter","publication_date":"1967-03"}"#
                let body = try JSONSerialization.data(withJSONObject: [
                    "choices": [["message": ["content": text], "finish_reason": "stop"]],
                ])
                return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            // The one metadata call (the measured route: page images on the measured model; then, if that fails, the
            // same prompt text only on the gateway's own model) stands in for the tagging and item-field calls.
            if url.host == "gateway.test", UnifiedMetadataStub.isUnified(messages.first?["content"]) {
                let prompt = UnifiedMetadataStub.text(of: messages.first?["content"]) ?? ""
                let ids = gatewayDocuments.filter { prompt.contains($0) }
                guard ids.count == 1, let id = ids.first else {
                    statuses.append(0)
                    throw URLError(.badServerResponse)
                }
                unifiedRequests += 1
                let hasImages = UnifiedMetadataStub.imageCount(messages.first?["content"]) > 0
                if hasImages { unifiedWithImages += 1 }
                let status = id == "REFUSED-MEMO" || (id == "FALLBACK-MEMO" && hasImages) ? 500 : 200
                statuses.append(status)
                let tags = #"{"year":"1918","subject_tags":["War Department","Military Intelligence"],"format":"memo"}"#
                let bodyData = status == 500 ? Data(#"{"error":{"message":"synthetic tagging refusal"}}"#.utf8)
                    : try JSONSerialization.data(withJSONObject: [
                        "choices": [["message": ["content": UnifiedMetadataStub.compose(tagging: tags)]]]])
                return (bodyData, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                    headerFields: status == 200 ? ["x-litellm-response-cost": "0.003"] : nil)!)
            }
            if url.host == "gateway.test", json["model"] as? String == ItemFieldExtractor.gatewayModel {
                fieldRequests += 1
                let body = Data(#"{"choices":[{"message":{"content":"{\"kind\":\"report\"}"}}]}"#.utf8)
                return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                    headerFields: ["x-litellm-response-cost": "0.001"])!)
            }
            if url.host == "gateway.test", messages.first?["content"] is [[String: Any]] {
                pageRequests += 1
                guard let id = gatewayDocuments.dropFirst(pageRequests - 1).first else {
                    throw URLError(.badServerResponse)
                }
                let body = try JSONSerialization.data(withJSONObject: [
                    "choices": [["message": ["content": "[document_start]\n\(id)\nMemorandum dated March 1918."],
                                 "finish_reason": "stop"]]
                ])
                return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                    headerFields: ["x-litellm-response-cost": "0.003"])!)
            }
            guard let prompt = messages.first?["content"] as? String,
                  prompt.contains("You are a metadata tagging assistant"),
                  prompt.contains("CONTROL-MEMO") != prompt.contains("REFUSED-MEMO") else {
                statuses.append(0)
                throw URLError(.badServerResponse)
            }
            let status = prompt.contains("REFUSED-MEMO") ? 500 : 200
            statuses.append(status)
            let error = Data(#"{"error":{"message":"synthetic tagging refusal"}}"#.utf8)
            let tags = #"{"year":"1918","subject_tags":["War Department","Military Intelligence"],"format":"memo"}"#
            let bodyData = status == 500 ? error : try JSONSerialization.data(
                withJSONObject: ["choices": [["message": ["content": tags]]]])
            guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                    headerFields: status == 200 ? ["x-litellm-response-cost": "0.002"] : nil) else {
                throw URLError(.badServerResponse)
            }
            return (bodyData, response)
        }
    }

    static func runIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard !didRun, env[envKey] == "1" else { return }
        didRun = true
        Task {
            do {
                let report = try await run(env: env)
                print(report)
                exit(0)
            } catch {
                print("S-045 probe failed: \(error)")
                exit(1)
            }
        }
    }

    private static func run(env: [String: String]) async throws -> String {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.resolvingSymlinksInPath()
        guard let backupPath = env["ARCHIVEPROC_TEST_BACKUP_ROOT"], let outputPath = env["LIVECAPTURE_TESTOUT"],
              let scratch = env["LIVECAPTURE_TAGGING_FAILURE_SCRATCH"] else {
            throw ProbeError("missing scratch paths")
        }
        let root = URL(fileURLWithPath: scratch).resolvingSymlinksInPath()
        let backup = URL(fileURLWithPath: backupPath).resolvingSymlinksInPath()
        let out = URL(fileURLWithPath: outputPath).resolvingSymlinksInPath()
        let pendingState = OCRProcessor.pendingStateDirectoryFromEnvironment.resolvingSymlinksInPath()
        guard root.path.hasPrefix(temp.path + "/"), backup.path == root.path + "/backup",
              out.path == root.path + "/out", pendingState.path == root.path + "/state" else {
            throw ProbeError("paths must be under one temporary root")
        }

        let gateway = Gateway()
        GatewayConfig.testKeyOverride = "scratch-capture"
        NetworkSession.testTransport = { try await gateway.respond(to: $0) }
        defer {
            NetworkSession.testTransport = nil
            GatewayConfig.testKeyOverride = nil
            LiveCaptureProcessor._recoveryTestOCRStub = nil
        }
        guard NetworkSession.testTransportIsActive else { throw ProbeError("no injected transport") }

        // This collection is synthetic. Keep the fixture independent of the Mac's training preference.
        var settings = CollectionSettingsDocument(name: "Scratch Capture")
        settings.collection.set(.noTraining, .bool(false), source: .setByUser(Date()))
        try CollectionSettingsFile.write(settings, in: out)

        let staging = root.appendingPathComponent("stage", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let model = LLMModel(id: "test-model", displayName: "Test Model", provider: .gemini,
                             supportsThinking: false, returnsMd: false,
                             inputCostPer1M: 0, outputCostPer1M: 0, batchDiscount: 0)
        let macFields = env["LIVECAPTURE_MAC_ITEM_FIELDS"] == "1"
        let gatewayConfig = GatewayConfig(
            baseURL: macFields ? "http://127.0.0.1:1234/v1" : "https://gateway.test/v1",
            modelID: "synthetic-tagger", displayName: "Synthetic gateway",
            inputCostPer1M: 1, outputCostPer1M: 2, localModel: macFields)
        let config = SessionProcessingConfig(
            provider: .gemini, model: model, thinkingLevel: .low, apiKey: "",
            taggingMode: .automatic, rotationMode: .off, mergeDocuments: false, outputDirectory: out,
            customOCRPrompt: "", imageScale: 1, tagVocabulary: [],
            gateway: gatewayConfig,
            outputImageFile: false, pdfImageMB: 2, exportedImageMB: 3, textColumns: 1)
        let session = CaptureSession()
        let processor = session.liveProcessor
        session._recoveryTestBeginLive(config: config, stagingDir: staging)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
                                      bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        guard let jpeg = bitmap?.representation(using: .jpeg, properties: [:]) else {
            throw ProbeError("could not make JPEG")
        }

        let documents = macFields ? ["CONTROL-MEMO"] : gatewayDocuments
        var lines: [String] = []
        for (index, id) in documents.enumerated() {
            if macFields {
                LiveCaptureProcessor._recoveryTestOCRStub = OCRResult(
                    text: "\(id)\nMemorandum dated March 1918.", classification: .documentStart,
                    errorMessage: nil, errorCode: nil)
            }
            guard session.ingest(jpeg: jpeg, groupId: id, seq: index + 1, type: .document,
                                 quality: nil, year: 1918, month: 3, deviceName: "TestPhone") != nil,
                  session.markSegmentComplete(groupId: id, quality: nil, year: 1918, month: 3),
                  session.pendingTagGroup?.id == id, session.skipMacTags(groupId: id) else {
                throw ProbeError("could not receive and resolve \(id)")
            }
            if let warning = processor.trainingWarning { throw ProbeError(warning) }
            try await wait(for: "staging \(id)") {
                guard let phase = processor.statuses.first(where: { $0.id == id })?.phase else { return false }
                return !phase.isProcessing
            }
            guard let status = processor.statuses.first(where: { $0.id == id }),
                  let pdf = processor.stagedURLs(for: id).first else { throw ProbeError("no output for \(id)") }
            let row = SegmentItem(status: status, ocrText: processor.retainedText(for: id),
                                  providerModel: config.retryBackendDescription, expanded: true, finalizing: false)
            lines.append("\(id) staged Finder tags: \(try MacOSTagger.readTags(from: pdf).sorted())")
            lines.append("\(id) row: \(row.title), \(row.state), error=\(row.errorMessage ?? "nil"), code=\(row.errorCode ?? "nil"), actions=\(row.availableActions)")
            lines.append("\(id) row warning: \(row.warningMessage ?? "nil")")
            if id == "REFUSED-MEMO" {
                guard row.state == .succeeded, row.warningMessage?.contains("HTTP 500") == true else {
                    throw ProbeError("the refused document's row does not name its failed tagging call")
                }
            } else if id == "FALLBACK-MEMO" {
                guard row.state == .succeeded, row.warningMessage?.contains("Used text-only metadata") == true,
                      row.warningMessage?.contains("metadata image call failed") == true else {
                    throw ProbeError("the fallback document's row does not name the image failure and text fallback")
                }
            } else if row.warningMessage != nil || status.taggingFailure != nil {
                throw ProbeError("the control document's row carries a tagging warning")
            }
            lines.append("\(id) session status: \(session.statusMessage)")
        }
        let requests = await gateway.statuses
        // The refused document's measured call fails, and so does its text-only retry on the gateway's own model.
        let expectedRequests = macFields ? [200] : [200, 500, 500, 500, 200]
        guard requests == expectedRequests else { throw ProbeError("unexpected gateway responses \(requests)") }
        if macFields {
            let localCalls = await gateway.macModels
            guard localCalls == [ItemFieldExtractor.macImageModel, ItemFieldExtractor.macTextModel] else {
                throw ProbeError("unexpected local calls \(localCalls)")
            }
        }
        lines.append("Gateway responses, in order: \(requests)")

        let paidBeforeFinish = SettingsLayerStore.shared.paidRequestsThisMonth()
        if !macFields {
            let reported = paidBeforeFinish.filter { $0.request?.basis == .reported }
            let pageRequests = await gateway.pageRequests
            let fieldRequests = await gateway.fieldRequests
            let unified = await gateway.unifiedRequests, withImages = await gateway.unifiedWithImages
            let reportedUSD = reported.reduce(0) { $0 + $1.usd }
            // Three page reads and the control and fallback answers are reported at $0.003 each. Three attempts fail.
            guard pageRequests == 3, fieldRequests == 0, unified == 5, withImages == 3, paidBeforeFinish.count == 8,
                  reported.count == 5, abs(reportedUSD - 0.015) < 1e-9,
                  paidBeforeFinish.contains(where: { $0.request?.basis == .unresolved && $0.usd > 0 })
            else {
                throw ProbeError("Live Capture billing before Finish: \(pageRequests) page reads, \(fieldRequests) field reads,"
                                 + " \(unified) metadata calls (\(withImages) with images),"
                                 + " \(paidBeforeFinish.count) ledger entries, \(reported.count) reported at \(reportedUSD)")
            }
            lines.append("Live Capture recorded all three page reads and five metadata call attempts before Finish.")
        } else if !paidBeforeFinish.isEmpty {
            throw ProbeError("Local model requests appeared in the paid ledger")
        }

        processor.requestFinish()
        guard processor.showFinalizeSheet, processor.drafts.count == 1 else {
            throw ProbeError("Finish did not reach collection naming")
        }
        var draft = processor.drafts[0]
        draft.finalName = "S045"
        processor.finalize([draft])
        try await wait(for: "Finish") { processor.finalizeSummary != nil }
        guard SettingsLayerStore.shared.paidRequestsThisMonth() == paidBeforeFinish else {
            throw ProbeError("Finish changed the paid request ledger")
        }
        let summary = processor.finalizeSummary ?? ""
        lines.append("Finish summary: \(summary)")
        lines.append("Finish shows warning: \(LiveCaptureProcessor.summaryReportsProblem(summary))")
        // The control files first, as 000001; the refused document as 000002.
        guard !summary.contains("000001 S045.pdf") else { throw ProbeError("Finish named the control document") }
        if !macFields {
            guard LiveCaptureProcessor.summaryReportsProblem(summary), summary.contains("tagging call failed"),
                  summary.contains("(000002 S045.pdf: "), summary.contains("HTTP 500") else {
                throw ProbeError("Finish does not name the refused document and its reason: \(summary)")
            }
            guard summary.contains("Used text-only metadata for 000003 S045.pdf: the unified metadata image call failed") else {
                throw ProbeError("Finish does not name the fallback document and its image failure: \(summary)")
            }
        }
        let folder = out.appendingPathComponent("S045", isDirectory: true)
        let pdfs = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "pdf" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard pdfs.count == documents.count else { throw ProbeError("unexpected filed PDF count \(pdfs.count)") }
        let expectedSubjects: Set<String> = ["War Department", "Military Intelligence"]
        for (pdf, id) in zip(pdfs, documents) {
            let text = PDFTextExtractor.extract(from: pdf).text ?? ""
            guard text.contains(id) else { throw ProbeError("filed PDF lost OCR text for \(id)") }
            let companion = pdf.appendingPathExtension("archivesuite.json")
            let record = try CatalogueRecord(json: Data(contentsOf: companion))
            guard let fields = record.documents.first(where: { $0.ownerFileID == record.fileID })?.fields,
                  case .value(let date)? = fields.documentDate?.current, date.date.year == 1918,
                  case .value("unread")? = record.fileFields.readState?.current else {
                throw ProbeError("filed catalogue lost the date or unread state for \(id)")
            }
            if id != "REFUSED-MEMO" {
                guard case .value(let subjects)? = fields.subjects?.current,
                      expectedSubjects.isSubset(of: subjects) else {
                    throw ProbeError("filed catalogue lost the subjects for \(id)")
                }
            }
            guard try MacOSTagger.readTags(from: pdf).isEmpty,
                  !fm.fileExists(atPath: pdf.deletingPathExtension().appendingPathExtension("json").path),
                  !fm.fileExists(atPath: folder.appendingPathComponent("JSON Output").path) else {
                throw ProbeError("Finish wrote a retired metadata export for \(id)")
            }
            if macFields {
                try checkMacItemFields(filed: pdf, fields: fields)
                lines.append("Live Capture received, staged and filed the lower-confidence Mac item fields")
            }
            lines.append("\(pdf.lastPathComponent) (\(id)) catalogue date: \(date.date.wireValue)")
        }
        return lines.joined(separator: "\n")
    }

    /// Live Capture output is catalogue-filed, so its page 2 carries no item-field lines and the catalogue record
    /// holds the Mac fields, each a model value whose evidence names the Mac route the apps show as lower confidence
    /// (W49.proc-catalogue-cutover; SPEC/tag-format.md).
    private static func checkMacItemFields(filed pdf: URL, fields: CatalogueRecord.DocumentFields) throws {
        let header = PDFDocument(url: pdf).flatMap { PDFHeaderParser.textPageHeaders($0).first.flatMap { $0 } }
        guard let header else { throw ProbeError("filed PDF has no page-2 header") }
        guard header.itemFields == PDFItemFields() else {
            throw ProbeError("catalogue-filed page 2 carries item-field lines: \(header.itemFields)")
        }
        func mac<Value>(_ field: CatalogueRecord.Field<Value>?, _ name: String) throws -> Value {
            guard let field, case .value(let value) = field.current, field.origin == "model", !field.isChecked,
                  field.evidence.map(\.route) == [ItemFieldExtractor.macRoute] else {
                throw ProbeError("catalogue record lost the Mac \(name)")
            }
            return value
        }
        guard try mac(fields.documentKind, "kind") == "report", try mac(fields.byline, "byline") == ["Mary Jones"],
              try mac(fields.publicationDate, "publication date").date.wireValue == "1967-03" else {
            throw ProbeError("catalogue record holds other Mac item field values")
        }
    }

    /// Up to 60 s: a cold first launch after a build can take longer than 10 s to stage the first document.
    private static func wait(for operation: String, until ready: () -> Bool) async throws {
        for _ in 0..<2400 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw ProbeError("timed out waiting for \(operation)")
    }

    private struct ProbeError: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
}
#endif
