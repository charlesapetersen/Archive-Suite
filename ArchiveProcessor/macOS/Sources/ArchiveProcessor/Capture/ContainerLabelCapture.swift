import Foundation
import ArchiveCore

/// W47.ct-processor-capture — Route A at capture: a box or folder label photo read into container fields, shown on
/// the marker card for correction, and written into the collection folder's `.archivesuite/containers.json` at
/// finalize (`SPEC/containers.md`; the readers per field are the owner's of 2026-11-13, `segbench-results/ct-read.md`).
enum ContainerLabelCapture {
    /// The gateway model for a label's titles, accession and missed box numbers (`W47.ct-read-paid`).
    static let gatewayModel = "gpt-5.6-luna"
    static let gatewayReader = "gpt-5.6-luna"
    /// Luna spends reasoning tokens first (`W46.gateway-models-ok`), so the cap leaves room for them.
    static let maxTokens = 1200
    static let timeout: TimeInterval = 60
    static let imageLongSide = 1600

    /// Whether labels are read at all (Settings → Live Capture). On unless the operator turned it off.
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: DefaultsKeys.readContainerLabels) as? Bool ?? true
    }

    /// The parser's reader when the photo's own Vision lines could not be had and the run's OCR text stood in: a route
    /// the bench has not scored (an LLM transcript may join or reflow the label's lines).
    static let ocrTextReader = "ocr-text+parser"
    static let qwenBoxReader = "qwen3-vl-8b"

    struct BoxPhoto {
        let index: Int
        let source: URL
        let rotation: Int
    }

    @MainActor
    static func usesQwenBoxFallback(gateway: GatewayConfig?) async -> Bool {
        guard enabled, gateway?.isLocalModel == true, gateway?.managedOCR == .qwen3VL8B,
              LocalModelSupervisor.serving.isInstalled(ManagedOCRModel.qwen3VL8B.model) else { return false }
        return await ContainerLabelGemma.find(gateway: gateway) == nil
    }

    /// Run after the Gemma stage returns, and only when the preflight found no separate Gemma server.
    @MainActor
    static func readMissingBoxNumbers(_ photos: [BoxPhoto]) async -> [Int: ContainerValue] {
        let model = ManagedOCRModel.qwen3VL8B.model
        let supervisor = LocalModelSupervisor.serving
        guard !photos.isEmpty, !Task.isCancelled, supervisor.isInstalled(model) else { return [:] }
        return (try? await supervisor.withStage(model) {
            var proposals: [Int: ContainerValue] = [:]
            for photo in photos {
                try Task.checkCancellation()
                guard enabled else { break }
                guard let jpeg = ImageEncoding.uprightJPEG(url: photo.source, rotationDegrees: photo.rotation,
                                                           longEdge: imageLongSide) else { continue }
                guard let raw = try? await supervisor.read(model, image: jpeg, prompt: ContainerLabelReader.localModelPrompt,
                                                           maxTokens: ContainerLabelGemma.maxTokens,
                                                           timeout: ContainerLabelGemma.timeout,
                                                           proceed: { enabled }) else { break }
                proposals[photo.index] = explicitBoxProposal(raw)
            }
            try Task.checkCancellation()
            return enabled ? proposals : [:]
        }) ?? [:]
    }

    /// Match the complete proposal before canonicalization so a bare number, a range, or a list is never accepted.
    static func explicitBoxProposal(_ raw: String) -> ContainerValue? {
        guard let value = ContainerLabelReader.modelFields(fromReply: raw)[.container],
              value.unicodeScalars.allSatisfy(\.isASCII),
              value.lowercased().range(of: #"\A(?:box|carton) +[0-9]+[a-z]?\z"#,
                                       options: .regularExpression) != nil else { return nil }
        return ContainerLabelReader.proposals(lines: [], type: .box, model: [.container: value],
                                              modelReader: qwenBoxReader, at: Date())[.container]
    }

    enum Fallback: String, Codable, Sendable {
        case vision, ocrText, unread

        var cardNote: String {
            switch self {
            case .vision: "No model supplied suggestions for this label. Apple Vision read the text and the app extracted fields from it. Check the suggestions carefully."
            case .ocrText: "The app used the page’s OCR text for suggestions. Check them against the photo."
            case .unread: "The app could not read this label. Enter any details you can see in the photo."
            }
        }
    }

    /// One label photo's proposals: Vision + parser on the photo's own Apple Vision lines (accurate, as `ct-read.md`
    /// scored it; the run's OCR text if Vision reads nothing), and a model's reading of the image: GPT 5.6 Luna when
    /// the session reads text through the gateway, else (no gateway, or a local model on it, which cannot serve Luna)
    /// Gemma 3 12B on this Mac (an existing server or the app-managed reader). When no model supplies fields,
    /// the card describes the text available to the parser.
    static func read(type: ItemType, text: String, photo: URL, rotation: Int,
                     gateway: GatewayConfig?) async -> ContainerFieldSet {
        await readLabel(type: type, text: text, photo: photo, rotation: rotation, gateway: gateway).fields
    }

    /// GPT 5.6 Luna's charge a label photo on the gateway, for an estimate: $0.1629 for 195 calls (`ct-read.md`,
    /// the larger of the token estimate and the gateway's own figure).
    static let gatewayDollarsPerLabel = 0.00084

    /// Luna's price on the gateway, dollars a million tokens in and out (`ct-read.md`).
    static let gatewayInputPer1M = 0.20
    static let gatewayOutputPer1M = 1.20

    /// What one label call is counted at (W47.ct-label-cost): the gateway's own figure where it reports one, else the
    /// reply's tokens at Luna's price, else (no response, a cancelled or failed request included, or a reply without
    /// usage) the per-label estimate, the safe side for a monthly limit. A figure of 0 is LiteLLM's for a model it has
    /// no price for, so it is not taken. A request never built (status 0), or one the gateway refused with an error
    /// status and no figure, costs nothing, as a provider's own 4xx/5xx does for a page read.
    static func charge(_ reply: DateRoute.GatewayReply) -> Double {
        if reply.status == 0 { return 0 }
        if let reported = reply.reportedCost, reported > 0 { return reported }
        if let status = reply.status, status != 200 { return 0 }
        if let p = reply.promptTokens, let c = reply.completionTokens {
            return (Double(p) * gatewayInputPer1M + Double(c) * gatewayOutputPer1M) / 1_000_000
        }
        return gatewayDollarsPerLabel
    }

    /// `read`, with the Vision text it parsed (for recognising a "No Folder" sheet), whether Vision answered at all (an
    /// error is not an empty label), whether a gateway call was made (real money) and what it is counted at
    /// (`charge`, 0 with no call), and whether a model's reading that parsed went into the fields. `useModel` false
    /// reads with Vision + parser alone: no gateway call and no local model.
    /// `modelUnavailable` records an explicit refusal of the label model by the gateway.
    static func readLabel(type: ItemType, text: String, photo: URL, rotation: Int, gateway: GatewayConfig?,
                          useModel: Bool = true, liveMarker: Bool = false)
        async -> (fields: ContainerFieldSet, visionText: String, visionAnswered: Bool, gatewayCalled: Bool,
                  dollars: Double, modelAnswered: Bool, modelUnavailable: Bool, fallback: Fallback?) {
        let visionReader = PageReaders.visionReader(rotationDegrees: rotation)
        let vision = try? await visionReader.read(.init(imageURL: photo)).detail
        let visionText = vision?.text ?? ""
        let lines = (visionText.isEmpty ? text : visionText).components(separatedBy: .newlines)
        let parserReader = visionText.isEmpty ? ocrTextReader : ContainerLabelReader.visionReader
        var model: [ContainerField: String]?
        var modelReader = gatewayReader
        var gatewayCalled = false
        var modelUnavailable = false
        var dollars = 0.0
        if !useModel {
            // Vision + parser alone.
        } else if gateway == nil || gateway?.isLocalModel == true {
            model = await ContainerLabelGemma.read(photo: photo, rotation: rotation, gateway: gateway)
            modelReader = ContainerLabelReader.localModelReader
        } else if let gateway, let jpeg = ImageEncoding.uprightJPEG(url: photo, rotationDegrees: rotation, longEdge: imageLongSide) {
            let content: [[String: Any]] = [
                ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + jpeg.base64EncodedString()]],
                ["type": "text", "text": ContainerLabelReader.modelPrompt],
            ]
            let reply = await DateRoute.gatewayChatMetered(content: content, gateway: gateway, model: gatewayModel,
                                                           maxTokens: maxTokens, timeout: timeout)
            gatewayCalled = reply.status != 0
            modelUnavailable = reply.errorCode == "model_not_found"
            dollars = charge(reply)
            if let raw = reply.text {
                model = ContainerLabelReader.modelFields(fromReply: raw)
            }
        }
        var fields = ContainerLabelReader.proposals(lines: lines, type: type, model: model,
                                                     modelReader: model == nil ? nil : modelReader,
                                                     parserReader: parserReader, at: Date())
        let numberField: ContainerField = type == .box ? .container : .folder
        if liveMarker, fields[numberField] == nil {
            let visionNumber = explicitMarkerNumber(in: visionText, type: type, reader: ContainerLabelReader.visionReader)
            let pageNumber = explicitMarkerNumber(in: text, type: type, reader: ocrTextReader)
            // On a turned folder photo, Vision read H where the page reader read A. Leave the operator to settle it.
            if visionNumber == nil || pageNumber == nil || visionNumber?.value == pageNumber?.value {
                fields[numberField] = visionNumber ?? pageNumber
            }
        }
        let fallback: Fallback? = if useModel, !fields.values.values.contains(where: { $0.reader == modelReader }) {
            if fields[numberField]?.reader == ocrTextReader || (visionText.isEmpty && !text.isEmpty) {
                .ocrText
            } else {
                visionText.isEmpty ? .unread : .vision
            }
        } else {
            nil
        }
        return (fields, visionText, vision != nil, gatewayCalled, dollars, !(model ?? [:]).isEmpty,
                modelUnavailable, fallback)
    }

    // The companion's Box and Folder buttons give us the marker type. Recover a missing identifier
    // only when that type is written beside it, including a line break inserted by OCR. A lone
    // number could be a date or page number. A handwritten Box I might be a letter or a digit.
    private static let boxMarkerNumber = try! NSRegularExpression(
        pattern: #"\b((?i:box|carton))\b\s*(?:(?i:no\.?|number|#)\s*)?([0-9]+[A-Za-z]?)[ \t]*\.?[ \t]*$"#,
        options: [.anchorsMatchLines])
    private static let folderMarkerNumber = try! NSRegularExpression(
        pattern: #"\b((?i:folder|foldr|fldr))\b\s*(?:(?i:no\.?|number|#)\s*)?([0-9]+[A-Za-z]?|[A-Z])[ \t]*\.?[ \t]*$"#,
        options: [.anchorsMatchLines])

    private static func explicitMarkerNumber(in text: String, type: ItemType, reader: String) -> ContainerValue? {
        guard type != .folder || !ContainerPatterns.isNoFolderSheet(text) else { return nil }
        let field: ContainerField = type == .box ? .container : .folder
        let pattern = type == .box ? boxMarkerNumber : folderMarkerNumber
        let matches = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        let values = Set(matches.compactMap { match -> String? in
            guard let marker = Range(match.range(at: 1), in: text),
                  let identifier = Range(match.range(at: 2), in: text) else { return nil }
            let number = String(text[identifier])
            if type == .folder, number.count == 1, number.first?.isLetter == true { return number }
            let line = "\(type == .folder ? "Folder" : String(text[marker])) \(number)"
            return ContainerLabelReader.proposals(lines: [line], type: type)[field]?.value
        })
        guard values.count == 1, let value = values.first else { return nil }
        return ContainerValue(value, source: .label, reader: reader, at: Date())
    }

    /// The up-front estimate's line for label reads (W47.ct-label-cost), nil when the run will make no gateway call
    /// for them. Which photos are box or folder labels is known only once the run has read them, so the line gives the
    /// price a photo rather than a total.
    static func estimateNote(gateway: GatewayConfig?, preOCRedInput: Bool, enabled: Bool = enabled) -> String? {
        guard enabled, !preOCRedInput, let gateway, !gateway.isLocalModel else { return nil }
        return "Each box or folder label photo the run finds is also read by GPT 5.6 Luna through the gateway: about "
            + String(format: "$%.5f", gatewayDollarsPerLabel)
            + " a photo. Not in the totals above; the run's cost and history count each call."
    }

    /// The summary's gateway label counts and charge. Live Capture carries a count of labels it tried, with their
    /// combined charge for any rereads.
    static func spendNote(calls: Int, successfulReads: Int? = nil, dollars: Double) -> String? {
        guard calls > 0 else { return nil }
        let cost = String(format: "$%.4f", dollars)
        let route = "through the gateway (GPT 5.6 Luna)"
        guard let successfulReads else {
            return "Tried to read \(calls) box or folder label\(calls == 1 ? "" : "s") \(route), \(cost)."
        }
        let failed = calls - successfulReads
        let reads = "\(successfulReads) box or folder label\(successfulReads == 1 ? "" : "s") read \(route)"
        let failures = failed == 0 ? "" : ", \(failed) failed attempt\(failed == 1 ? "" : "s")"
        return "\(reads)\(failures), \(cost)."
    }

    /// One filed marker, for the finalize write.
    struct FiledMarker: Sendable {
        let folder: URL
        let fileName: String
        let type: ItemType
        var fields: ContainerFieldSet
        let text: String
        /// The type came from the companion's Box or Folder button (`ContainerMarker.startedByUser`).
        let startedByUser: Bool
        /// The names this filing put into `folder` (`ContainerInference.recordMarkers`' `filedNow`); nil when unknown.
        var filedNow: Set<String>? = nil
    }

    /// Applies each collection folder's markers to its container file (new files only, inside `.archivesuite`).
    /// Returns one line for the operator when something was not written or wants a look (the SPEC's warnings), else nil.
    nonisolated static func record(_ markers: [FiledMarker]) -> String? {
        var problems: [String] = []
        var warnings: [ContainerWarning] = []
        for (folder, group) in Dictionary(grouping: markers, by: { $0.folder.standardizedFileURL }) {
            let list = group.map {
                ContainerMarker(fileName: $0.fileName, type: $0.type, read: $0.fields, text: $0.text,
                                startedByUser: $0.startedByUser)
            }
            do {
                switch try ContainerInference.recordMarkers(list, in: folder, filedNow: group.first?.filedNow) {
                case .leftAlone(let why): problems.append("\(folder.lastPathComponent): \(why)")
                case .wrote(let w), .unchanged(let w): warnings += w
                }
            } catch {
                problems.append("\(folder.lastPathComponent): \(error)")
            }
        }
        var lines: [String] = []
        if !problems.isEmpty {
            lines.append("Box and folder labels were not recorded for " + problems.sorted().joined(separator: "; ") + ".")
        }
        if let note = warningNote(warnings) { lines.append(note) }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    /// The warnings `applyMarkers` gave, counted by kind, for the summary (`SPEC/containers.md` §Warnings).
    nonisolated static func warningNote(_ warnings: [ContainerWarning]) -> String? {
        var empty = 0, againstUser = 0, insideUser = 0
        for w in warnings {
            switch w.kind {
            case .markerWithoutRead: empty += 1
            case .readDisagreesWithUser: againstUser += 1
            case .markerInsideUserRun: insideUser += 1
            default: break
            }
        }
        func n(_ k: Int, _ one: String, _ many: String) -> String? { k == 0 ? nil : "\(k) \(k == 1 ? one : many)" }
        let parts = [n(empty, "label photo read nothing", "label photos read nothing"),
                     n(againstUser, "label read differs from a value you set (yours kept)",
                       "label reads differ from values you set (yours kept)"),
                     n(insideUser, "label photo fell inside a run you set and started none",
                       "label photos fell inside runs you set and started none")].compactMap { $0 }
        return parts.isEmpty ? nil : "Box and folder labels: " + parts.joined(separator: "; ") + " — check them in Archive Reader."
    }
}
