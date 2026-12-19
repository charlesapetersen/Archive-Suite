import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import ProcessorCore
import UniformTypeIdentifiers
import VisionOCRKit

/// App-side wiring for `ScannedPDFProcessor`: resolves a `ReaderChoice` tag through `PageReaders.reader`, keeps a
/// downloaded local model resident through `LocalModelSupervisor.serving.withInstalledStage`, runs optional
/// `PDFNoteLinkWriter.linkedCandidate`, and reveals outputs in Finder.
extension ScannedPDFProcessor {
    convenience init(defaults: UserDefaults = .standard) {
        self.init(
            resolveRoute: { tag in
#if DEBUG
                if let route = ProcessorUITestConfiguration.scannedPDFSlowReaderRoute { return route }
#endif
                return try ScannedPDFReaderRoute.resolve(tag, defaults: defaults).asRunRoute()
            },
            classifyPage: { image in
                guard let kind = await PageKindClassifier.classify(image),
                      kind.confidence >= PageKindRouting.minimumConfidence else { return nil }
                return kind.routingKind
            },
            pageKindVersion: "\(PageKindModel.bundled?.measured ?? "none")|\(PageKindRouting.minimumConfidence)",
            makeLinker: { settings, control in
                { staged in
                    let pages = PDFDocument(url: staged)?.pageCount ?? 1
                    let budget = PDFChildBudget(seconds: PDFChildBudget.secondsPerPage * Double(max(pages, 1)),
                                                isCancelled: { control.isCancelled })
                    let linked = try PDFNoteLinkWriter.linkedCandidate(staged, budget: budget,
                                                                       notes: settings.linkPrintedNotes,
                                                                       navigation: settings.linkPrintedNavigation)
                    return (linked.url, linked.report.details().map { ["Printed links: " + $0] } ?? [])
                }
            },
            reveal: { NSWorkspace.shared.activateFileViewerSelecting($0) },
            splitWorkRoot: FileManager.default.temporaryDirectory
        )
    }
}

/// The run's reader, resolved from a `ReaderChoice` tag against what the Mac has now.
struct ScannedPDFReaderRoute: Sendable {
    enum Failure: LocalizedError {
        case unavailable(String)
        var errorDescription: String? {
            switch self { case .unavailable(let why): return why }
        }
    }

    /// The reader's name, heading a handwritten page's text page.
    let name: String
    /// Vision OCR's own recognition inside the engine; `pageReader` is nil.
    let builtIn: Bool
    /// A downloaded model to keep loaded for the run.
    let worker: LocalModelSupervisor.Model?
    let pageReader: ScannedPDFEngine.PageReader?
    /// The resolved model and prompt that determine which saved page readings can be reused.
    var identity = ""

    func asRunRoute() -> ScannedPDFRunRoute {
        let model = worker
        return ScannedPDFRunRoute(
            name: name, builtIn: builtIn, pageReader: pageReader, identity: identity.isEmpty ? name : identity,
            withStage: { body in
                await LocalModelSupervisor.serving.withInstalledStage(model) { await body() }
            }
        )
    }

    /// `pagesStayOnMac`: Settings › General › "Keep pages on this Mac" refuses a reader that sends pages away, the main
    /// reader or one for a page kind, as the Setup menu grays it (S-343).
    @MainActor static func resolve(_ tag: String, defaults d: UserDefaults = .standard,
                                   pagesStayOnMac: Bool = ScannedPDFReaderSection.pagesStayOnMac()) throws -> ScannedPDFReaderRoute {
        guard let choice = ReaderChoice(tag: tag) else {
            throw Failure.unavailable("The reader chosen in Setup is no longer offered. Choose another in Setup.")
        }
        let gatewayLocal = GatewayConfig.customReadsOnThisMac(localModel: d.bool(forKey: DefaultsKeys.gatewayLocalModel),
                                                              baseURL: d.string(forKey: DefaultsKeys.gatewayBaseURL) ?? "")
        if pagesStayOnMac && !choice.readsOnThisMac(gatewayLocal: gatewayLocal) {
            throw Failure.unavailable("Keep pages on this Mac is on in Settings › General, so a reader that sends pages "
                                      + "away cannot read them. Choose a reader on this Mac in Setup, or turn it off.")
        }
        let vision = LLMProvider.appleVision.models[0]
        let prompt = languagePrompt(defaults: d)
        switch choice {
        case .appleVision:
            return ScannedPDFReaderRoute(name: "Apple Vision", builtIn: true, worker: nil, pageReader: nil)
        case .onDevice:
            // Offered in Setup only with experimental readers on (`ScannedPDFReaderSection.available`).
            guard d.bool(forKey: DefaultsKeys.offerExperimentalRoutes) else {
                throw Failure.unavailable("The macOS on-device model is an experimental reader, and experimental readers "
                                          + "are off in Settings › Advanced. Choose another reader in Setup.")
            }
            guard let model = LLMProvider.appleVision.models.first(where: { $0.id == OnDeviceModelClient.modelID }) else {
                throw Failure.unavailable("The macOS on-device model is not available on this Mac.")
            }
            return try route(model.displayName, provider: .appleVision, model: model, apiKey: "", worker: nil,
                             customPrompt: prompt, identity: "on-device|\(model.id)")
        case .localAgent:
            // Scanned PDFs mode is independent of Archival Photos' active backend flag (`DefaultsKeys.useLocalAgent`),
            // so read the configured subscription CLI directly, just as `.gateway` reads `customFromDefaults`.
            let agent = LocalAgentConfig.configured(d)
            return try route(agent.tool.displayName, provider: .appleVision, model: vision, apiKey: "", worker: nil,
                             localAgent: agent,
                             customPrompt: prompt, identity: "cli|\(agent.tool.binaryName)|\(agent.binaryPath)|\(agent.modelOverride ?? "")")
        case .gateway:
            guard let gateway = GatewayConfig.customFromDefaults(d) else {
                throw Failure.unavailable("The gateway is not set up. Set it up in Settings › Advanced.")
            }
            return try route(gateway.displayName, provider: .appleVision, model: vision,
                             apiKey: "", worker: nil, gateway: gateway,
                             customPrompt: prompt, identity: "gateway|\(gateway.baseURL)|\(gateway.modelID)")
        case .managed(let m):
            guard m.canBeDefaultReader else {
                throw Failure.unavailable("\(m.pick.displayName) is not offered as a page reader. Choose another reader in Setup.")
            }
            guard let gateway = GatewayConfig.managed(m, d) else {
                throw Failure.unavailable("\(m.pick.displayName) is not downloaded. Download it in Settings › Models, "
                                          + "or choose another reader in Setup.")
            }
            return try route(m.pick.displayName, provider: .appleVision, model: vision,
                             apiKey: "", worker: gateway.managedWorkerModel, gateway: gateway,
                             customPrompt: prompt, identity: "managed|\(gateway.managedModel ?? "")|\(gateway.modelID)")
        case .direct(let provider, let id):
            guard provider != .appleVision, let model = provider.models.first(where: { $0.id == id }) else {
                throw Failure.unavailable("The reader chosen in Setup is no longer offered. Choose another in Setup.")
            }
            guard let key = KeychainHelper.load(account: provider.rawValue), !key.isEmpty else {
                throw Failure.unavailable("No \(provider.rawValue) key is saved. Add it in Settings › APIs.")
            }
            return try route("\(provider.rawValue) · \(model.displayName)", provider: provider, model: model,
                             apiKey: key, worker: nil, customPrompt: prompt, identity: "direct|\(provider.rawValue)|\(model.id)")
        }
    }

    /// S-351: a prompt-based reader is told the languages the reader setting expects, as in Process Files; nil when
    /// none are set. Scanned PDFs keeps the reader's own prompt otherwise.
    @MainActor static func languagePrompt(defaults d: UserDefaults = .standard) -> String? {
        ReaderLanguageSettings.effectiveCustomPrompt(
            userPrompt: nil,
            languages: ReaderLanguageSettings.generalRunLanguages(defaults: d))
    }

    private static func route(_ name: String, provider: LLMProvider, model: LLMModel, apiKey: String,
                              worker: LocalModelSupervisor.Model?, gateway: GatewayConfig? = nil,
                              localAgent: LocalAgentConfig? = nil, customPrompt: String? = nil,
                              identity: String) throws -> ScannedPDFReaderRoute {
        // Scanned PDFs never shows the read-poorly flag, so its Vision comparison passes are skipped (S-344).
        let reader = try ReadQualityDisagreement.$enabled.withValue(false) {
            try PageReaders.reader(provider: provider, model: model, apiKey: apiKey, thinkingLevel: nil,
                                   gateway: gateway, localAgent: localAgent)
        }
        return ScannedPDFReaderRoute(name: name, builtIn: false, worker: worker,
                                     pageReader: { image, number in
                                         try await read(image, page: number, with: reader, detectionTurn: detectionTurn,
                                                        customPrompt: customPrompt)
                                     },
                                     // Include an empty marker as well: older identities did not record whether a
                                     // language hint was used, so they cannot establish a match even for nil.
                                     identity: identity + "|language-prompt:" + (customPrompt ?? ""))
    }

    /// The newspaper layout detector borrows the supervisor's turn on every Scanned PDFs read: a managed model held by
    /// the run's stage, or still loaded from an earlier page, another route or Live Capture, exits before the
    /// detector's own MLX process starts, and the next managed read reloads it (W49.proc-s344-verify / S-344). With
    /// nothing loaded and no other stage, the turn starts at once.
    static let detectionTurn: NewspaperPageReader.DetectionTurn = { detect in try await yieldStage(detect) }

    /// `body` in the supervisor's turn, borrowed from the caller's stage: the resident model exits before it starts.
    static func yieldStage<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) async throws -> T {
        try await LocalModelSupervisor.serving.withExternalServerTurn(named: "newspaper layout", body)
    }

    /// One page through the reader: the render handed over as a JPEG in a private scratch folder (removed after), and
    /// the reply's page kind (or, when the reader names none, the page-kind check) deciding whether it is handwriting.
    static func read(_ image: CGImage, page: Int, with reader: any PageReader<OCRResult>,
                     detectionTurn: NewspaperPageReader.DetectionTurn?,
                     customPrompt: String? = nil) async throws -> ScannedPDFPageReading {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ap-scannedpdf-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        ProcessorScratch.excludeFromBackup(dir)
        defer { try? fm.removeItem(at: dir) }
        let url = dir.appendingPathComponent("page-\(page).jpg")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Failure.unavailable("the page could not be prepared for the reader") }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Failure.unavailable("the page could not be prepared for the reader") }
        let result = try await NewspaperPageReader.$detectionTurn.withValue(detectionTurn) {
            try await ReadQualityDisagreement.$enabled.withValue(false) {
                try await reader.read(PageReaderInput(imageURL: url, customPrompt: customPrompt)).detail
            }
        }
        guard let text = result.text else {
            return ScannedPDFPageReading(text: nil, failure: result.errorMessage ?? "the reader returned no text")
        }
        let kind = TextLayerRule.placementKind(TextLayerRule.kind(explicit: nil, result: result), result: result)
        let handwritten: Bool
        if let kind {
            handwritten = TextLayerRule.isHand(kind)
        } else {
            handwritten = try await ScannedPDFEngine.blocking {
                PageKindClassifier.handwritingForPlacement(image) == true
            }
        }
        return ScannedPDFPageReading(text: text, handwritten: handwritten)
    }
}
