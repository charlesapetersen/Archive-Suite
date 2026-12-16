import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import OSLog
import Vision
import VisionOCRKit

/// Tells a page's kind before OCR (W41.app-page-kind), with the classifier W41.bench-kind-classifier recommended:
/// Apple Vision's signals and its image feature print, a logistic regression for the hand (handwritten, typewritten,
/// printed) and one for forms and tables. The weights are `segbench-results/kind-classifier-model.json`, bundled
/// straight from the bench. Image files use the default Vision reader's line boxes, with the bench's own
/// text request for rendered pages or when sharing isn't possible. The other features use the bench definitions.
///
/// The bench scored it leaving each folder out: the hand right on 139 of 144 pages, 13 of 14 forms found with 2
/// false calls. Its weights come from those pages, so a page the classifier is not sure of keeps the user's default
/// (`PageKindRouting`). No low-resolution flag: the bench found neither image size nor text height catches it.
struct PageKindModel: Decodable, Sendable {
    struct Regression: Decodable, Sendable {
        let classes: [String]
        let features: [String]
        let mean: [Double]
        let sd: [Double]
        let W: [[Double]]
        let b: [Double]

        /// Softmax probabilities in `classes` order; nil when `x` does not match the feature list.
        func probabilities(_ x: [Double]) -> [Double]? {
            guard x.count == features.count, mean.count == x.count, sd.count == x.count, W.count == x.count,
                  b.count == classes.count, W.allSatisfy({ $0.count == classes.count }) else { return nil }
            var scores = b
            for i in x.indices {
                let z = (x[i] - mean[i]) / sd[i]
                guard z.isFinite else { return nil }
                for k in scores.indices { scores[k] += z * W[i][k] }
            }
            let top = scores.max() ?? 0
            let e = scores.map { Foundation.exp($0 - top) }
            let sum = e.reduce(0, +)
            return e.map { $0 / sum }
        }
    }

    let measured: String
    let hand: Regression
    let form: Regression

    static let resourceName = "kind-classifier-model"

    static func decode(_ data: Data) throws -> PageKindModel { try JSONDecoder().decode(PageKindModel.self, from: data) }

    /// Loaded once; nil turns kind detection off (every page keeps the run's model).
    static let bundled: PageKindModel? = {
        guard let url = Bundle.main.url(forResource: resourceName, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? decode(data)
    }()

    /// How many feature-print values the weights expect (768 for revision 2, macOS 26's default).
    var printLength: Int { hand.features.filter { $0.hasPrefix("print") }.count }

    /// What is wrong with the weights, for the self-test.
    func problems() -> [String] {
        var out: [String] = []
        let scalars = ["harmonic", "periodic", "conf", "text_px", "lines"]
        let prints = (0..<printLength).map { "print\($0)" }
        if hand.classes != ["handwritten", "typewritten", "printed"] { out.append("hand classes \(hand.classes)") }
        if form.classes != ["no", "yes"] { out.append("form classes \(form.classes)") }
        if hand.features != scalars + prints { out.append("hand features out of order") }
        if form.features != ["table_share", "table_cells"] + scalars + prints { out.append("form features out of order") }
        if printLength == 0 { out.append("no feature print") }
        for (name, r) in [("hand", hand), ("form", form)] {
            if r.probabilities([Double](repeating: 0, count: r.features.count)) == nil { out.append("\(name) shapes") }
            if r.sd.contains(where: { !($0 > 0) }) { out.append("\(name) sd not positive") }
        }
        return out
    }
}

/// The measured inputs, named as the bench names them. NaN where Vision found nothing to measure; the regressions
/// read a NaN scalar as 0, as the bench fitted them (`feats()` in kind_classifier.py).
struct PageKindSignals: Sendable, Equatable {
    var lines = 0
    var textPx = Double.nan
    var conf = Double.nan
    var periodic = Double.nan
    var harmonic = Double.nan
    var tableShare = 0.0
    var tableCells = 0
    var print: [Float] = []

    func handFeatures() -> [Double] {
        [harmonic, periodic, conf, textPx, Double(lines)].map { $0.isNaN ? 0 : $0 } + print.map(Double.init)
    }

    func formFeatures() -> [Double] { [tableShare, Double(tableCells)] + handFeatures() }
}

extension PageKind {
    /// The bench's routing rule: a form goes to the form pick, else the page goes to its hand's. nil when the
    /// probabilities do not match the classes or name a kind outside the list.
    static func decide(hand: [Double], form: [Double], handClasses: [String]) -> PageKind? {
        guard form.count == 2, hand.count == handClasses.count,
              let top = hand.indices.max(by: { hand[$0] < hand[$1] }) else { return nil }
        if form[1] > form[0] { return PageKind(kind: .forms, confidence: form[1]) }
        return PageKindName(rawValue: handClasses[top]).map { PageKind(kind: $0, confidence: hand[top]) }
    }
}

enum PageKindClassifier {
    private static let visionQueue = VisionQueue(name: "ArchiveProcessor.PageKindClassifier.vision", width: 2)
    // These small feature summaries must not evict the transcription snapshots they were derived from.
    private static let kindCache = PageVisionCache()

    #if DEBUG
    static var cacheStatistics: PageVisionCache.Counts { kindCache.statistics }
    #endif

    enum Outcome: Equatable, Sendable {
        case classified(PageKind)
        case unclassified
        case unreadable

        init(_ kind: PageKind?) {
            self = kind.map(Self.classified) ?? .unclassified
        }
    }

    /// The page's kind, or nil when it cannot be told here (no weights, Vision older than macOS 26, a feature print
    /// of another length, an unreadable image). nil means "unknown": the page keeps the run's model. `properties` are
    /// the image file's camera metadata, which tells whether it is a photograph.
    static func classify(_ image: CGImage, properties: [CFString: Any]? = nil,
                         model: PageKindModel? = PageKindModel.bundled) async -> PageKind? {
        await classify(image, file: nil, properties: properties, model: model)
    }

    /// `file` identifies the version `image` was loaded from upright: its Vision passes (the signals and the newspaper
    /// reading, neither of which depends on the model) are shared with every other classification of the
    /// same unchanged file (W49.proc-vision-page-cache; the pre-run classification and the newspaper reader both ask).
    private static func classify(_ image: CGImage, file: PageVisionCache.FileIdentity?, properties: [CFString: Any]?,
                                 model: PageKindModel?, includeLayout: Bool = true) async -> PageKind? {
        guard #available(macOS 26, *), let model else { return nil }
        guard let s = await measureForClassification(image, file: file, model: model) else { return nil }
        var call: PageKind?
        if s.print.count == model.printLength, let hand = model.hand.probabilities(s.handFeatures()),
           let form = model.form.probabilities(s.formFeatures()) {
            call = PageKind.decide(hand: hand, form: form, handClasses: model.hand.classes)
        }
        // The collection mix counts a newspaper as printed. Its banded read and the camera axis cannot change
        // any mix tally, so only callers that need the page's layout or provenance pay for those checks.
        guard includeLayout else { return call }
        var newspaper = false
        if PageKind.readsForNewspaper(call) {
            let read: Bool? = if let file {
                await kindCache.value(
                    PageVisionCache.Key(file: file, rotation: 0, profile: "page-kind-newspaper"), keeps: { $0 != nil }
                ) {
                    await visionQueue.run { EnginePageKind.readNewspaper(image)?.isNewspaper }
                }
            } else {
                await visionQueue.run { EnginePageKind.readNewspaper(image)?.isNewspaper }
            }
            newspaper = read == true
        }
        return PageKind.detect(classified: call, newspaper: newspaper,
                               photographed: EnginePageKind.isPhotograph(image, properties: properties))
    }

    /// An image file's kind: the image upright and its camera metadata. A PDF's page is classified from
    /// its rendered image with `classify`.
    static func classify(url: URL, model: PageKindModel? = PageKindModel.bundled) async -> PageKind? {
        guard case .classified(let kind) = await classifyFile(url, model: model) else { return nil }
        return kind
    }

    /// Keep a file that failed to decode distinct from a decoded image whose page kind could not be determined.
    static func classifyFile(_ url: URL, model: PageKindModel? = PageKindModel.bundled,
                             includeLayout: Bool = true) async -> Outcome {
        let file = PageVisionCache.FileIdentity(url)
        guard let loaded = loadUprightImage(url) else { return .unreadable }
        guard file == PageVisionCache.FileIdentity(url) else { return .unclassified }
        let kind = await classify(loaded.image, file: file, properties: loaded.properties,
                                  model: model, includeLayout: includeLayout)
        guard file == PageVisionCache.FileIdentity(url) else { return .unclassified }
        return Outcome(kind)
    }

    static func classifyForMeasurement(_ image: CGImage) async -> PageKind? {
        await classify(image, file: nil, properties: nil, model: PageKindModel.bundled, includeLayout: false)
    }

    /// The image at the given path at its own size, upright by its EXIF orientation (as the bench loads it).
    static func loadImage(_ url: URL) -> CGImage? {
        loadUprightImage(url)?.image
    }

    private static func loadUprightImage(_ url: URL) -> (image: CGImage, properties: [CFString: Any])? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: max(w, h)]
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return (image, props)
    }

    /// Checks a page whose kind was never recorded, before its searchable output would omit the text page.
    /// Use the same hand features as routing. A weak call or a page without measurable text stays unknown.
    static func handwritingForPlacement(_ image: CGImage) -> Bool? {
        guard !Thread.isMainThread, let model = PageKindModel.bundled,
              let signals = measureHand(image) else { return nil }
        return handwritingForPlacement(signals, model: model)
    }

    static func handwritingForPlacement(_ signals: PageKindSignals, model: PageKindModel) -> Bool? {
        guard signals.lines >= 2, signals.print.count == model.printLength,
              let probabilities = model.hand.probabilities(signals.handFeatures()),
              let top = probabilities.indices.max(by: { probabilities[$0] < probabilities[$1] }),
              probabilities[top] >= PageKindRouting.minimumConfidence,
              let kind = PageKindName(rawValue: model.hand.classes[top]) else { return nil }
        switch kind {
        case .handwritten: return true
        case .typewritten, .printed: return false
        default: return nil
        }
    }

    /// kind-signals.swift's measurements, minus its timings and the table counts the regressions do not read.
    static func measure(_ image: CGImage) async -> PageKindSignals? {
        guard #available(macOS 26, *), var signals = await visionQueue.run({ measureHand(image) }) else { return nil }
        if let tables = await measureTables(image) {
            signals.tableShare = tables.share
            signals.tableCells = tables.cells
        }
        return signals
    }

    /// The signals for an upright image, with its file version when available. The same Vision reading can serve OCR.
    static func measureForClassification(_ image: CGImage, file: PageVisionCache.FileIdentity?,
                                         model: PageKindModel) async -> PageKindSignals? {
        guard #available(macOS 26, *) else { return nil }
        let hand: PageKindSignals? = if let file {
            await kindCache.value(
                PageVisionCache.Key(file: file, rotation: 0, profile: "page-kind-hand"), keeps: { $0 != nil }
            ) {
                let url = URL(fileURLWithPath: file.path)
                let reading = await VisionClient.pageKindSnapshot(imageURL: url)
                guard PageVisionCache.FileIdentity(url) == file else { return nil }
                return await visionQueue.run { measureHand(image, reading: reading) }
            }
        } else {
            await visionQueue.run { measureHand(image) }
        }
        guard var signals = hand else { return nil }
        // Run the expensive table request on dense pages and when the form model sees any appreciable evidence.
        // On the shipped weights, starting below 0.005 would take over 1,450 detected cells even at full-page
        // table coverage to change the winning kind. See kind-classifier-round6.md for the screen's replay.
        if signals.lines < 100, let form = model.form.probabilities(signals.formFeatures()),
           form.count == 2, form[1] < 0.005 {
            return signals
        }
        let key = file.map { PageVisionCache.Key(file: $0, rotation: 0, profile: "page-kind-tables") }
        if let tables = await kindCache.value(key, keeps: { $0 != nil }, compute: {
            await measureTables(image)
        }) {
            signals.tableShare = tables.share
            signals.tableCells = tables.cells
        }
        return signals
    }

    @available(macOS 26, *)
    private static func measureTables(_ image: CGImage) async -> (share: Double, cells: Int)? {
        guard let obs = try? await RecognizeDocumentsRequest().perform(on: image) else { return nil }
        var share = 0.0
        var cells = 0
        for o in obs {
            for t in o.document.tables {
                cells += t.rows.reduce(0) { $0 + $1.count }
                let b = t.boundingRegion.boundingBox
                share += Double(b.width * b.height)
            }
        }
        return (min(share, 1), cells)
    }

    private static func measureHand(_ image: CGImage, reading: PageVisionSnapshot? = nil) -> PageKindSignals? {
        let W = Double(image.width), H = Double(image.height)
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        func perform(_ request: VNRequest) -> Bool {
            performVisionRequest(request, with: handler) { VNImageRequestHandler(cgImage: image, options: [:]) }
        }
        var s = PageKindSignals()

        let lines: [PageVisionSnapshot.Line]
        if let reading, reading.width == image.width, reading.height == image.height {
            lines = reading.lines
        } else {
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .accurate
            text.usesLanguageCorrection = false
            guard perform(text) else { return nil }
            lines = PageVisionSnapshot(observations: text.results ?? [], width: image.width, height: image.height).lines
        }
        lazy var gray = Gray(image)
        var heights: [Double] = [], confs: [Double] = [], periodic: [Double] = [], harmonic: [Double] = []
        for o in lines where !o.text.isEmpty {
            let bw = Double(o.boundingBox.width) * W, bh = Double(o.boundingBox.height) * H
            let short = min(bw, bh)
            guard short > 0 else { continue }
            heights.append(short)
            confs.append(Double(o.confidence))
            if o.text.count >= 15, bw > bh, periodic.count < 60, let g = gray,
               let r = periodicity(g, x0: Double(o.boundingBox.minX) * W, x1: Double(o.boundingBox.maxX) * W,
                                   y0: (1 - Double(o.boundingBox.maxY)) * H, y1: (1 - Double(o.boundingBox.minY)) * H) {
                periodic.append(r.0); harmonic.append(r.1)
            }
        }
        s.lines = heights.count
        s.textPx = quantile(heights, 0.5)
        s.conf = confs.isEmpty ? .nan : confs.reduce(0, +) / Double(confs.count)
        s.periodic = quantile(periodic, 0.5)
        s.harmonic = quantile(harmonic, 0.5)

        let fp = VNGenerateImageFeaturePrintRequest()
        fp.revision = VNGenerateImageFeaturePrintRequestRevision2   // the bench's (macOS 26's default); pinned
        guard perform(fp) else { return nil }
        guard let o = fp.results?.first, o.elementType == .float else { return nil }
        s.print = o.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(o.elementCount)) }
        return s
    }

    /// Give a failed Vision request one fresh handler with the same pixels and request settings.
    static func performVisionRequest(_ request: VNRequest, with handler: VNImageRequestHandler,
                                     retryWith newHandler: () -> VNImageRequestHandler) -> Bool {
        do {
            try handler.perform([request])
            return true
        } catch {
            do {
                try newHandler().perform([request])
                return true
            } catch {
                let failure = error as NSError
                let name = String(describing: type(of: request))
                ProcessorLog.pipeline.error("Page-kind \(name, privacy: .public) failed twice: \(failure.domain, privacy: .public) (\(failure.code))")
                return false
            }
        }
    }

    /// The image as 8-bit grey, top row first.
    struct Gray {
        let w: Int, h: Int, px: [UInt8]
        init?(_ image: CGImage) {
            let w = image.width, h = image.height
            var buf = [UInt8](repeating: 255, count: w * h)
            let ok = buf.withUnsafeMutableBytes { raw -> Bool in
                guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard ok else { return nil }
            self.w = w; self.h = h; px = buf
        }
    }

    /// The autocorrelation of a line's column ink profile at its strongest lag between 0.3 and 0.9 line heights,
    /// and at twice that lag (the harmonic): a typewriter's fixed pitch keeps both high, print's drifts out of phase.
    static func periodicity(_ g: Gray, x0: Double, x1: Double, y0: Double, y1: Double) -> (Double, Double)? {
        let xa = max(0, Int(x0)), xb = min(g.w, Int(x1)), ya = max(0, Int(y0)), yb = min(g.h, Int(y1))
        let lineH = Double(yb - ya)
        guard xb - xa > 40, lineH >= 8 else { return nil }
        var p = [Double](repeating: 0, count: xb - xa)
        for y in ya..<yb { let row = y * g.w; for x in xa..<xb { p[x - xa] += Double(255 - g.px[row + x]) } }
        let mean = p.reduce(0, +) / Double(p.count)
        for i in p.indices { p[i] -= mean }
        let r0 = vDSP.sumOfSquares(p)
        guard r0 > 0 else { return nil }
        func r(_ k: Int) -> Double {
            guard k < p.count else { return 0 }
            return p.withUnsafeBufferPointer { buffer in
                let first = buffer.baseAddress!
                var sum = 0.0
                vDSP_dotprD(first, 1, first + k, 1, &sum, vDSP_Length(buffer.count - k))
                return sum / r0
            }
        }
        let lo = max(2, Int(0.3 * lineH)), hi = max(lo + 1, Int(0.9 * lineH))
        var best = lo, bestR = -1.0
        for k in lo...hi { let v = r(k); if v > bestR { bestR = v; best = k } }
        return (bestR, r(2 * best))
    }

    static func quantile(_ xs: [Double], _ q: Double) -> Double {
        guard !xs.isEmpty else { return .nan }
        let s = xs.sorted()
        return s[min(s.count - 1, Int(q * Double(s.count - 1) + 0.5))]
    }
}
