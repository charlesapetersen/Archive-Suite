#if DEBUG
import ArchiveCore
import CoreGraphics
import CoreImage
import Darwin
import Foundation
import ImageIO
import PDFKit
import Vision
import VisionOCRKit

/// Offline command used by the scoped corpus conversion scripts. Runs before SwiftUI or saved app state loads.
enum CorpusConversionTool {
    static func run(_ command: String, input: String) async throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: input))
        let decoder = JSONDecoder()
        let result: Data
        switch command {
        case "classify":
            result = try JSONEncoder().encode(await classify(decoder.decode([Scan].self, from: data)))
        case "read":
            result = try JSONEncoder().encode(visionLines(decoder.decode(String.self, from: data))
                .map { $0.text }.joined(separator: "\n"))
        case "vision-fallback":
            result = try JSONEncoder().encode(visionFallback(decoder.decode([VisionCandidate].self, from: data)))
        case "assemble":
            result = try JSONEncoder().encode(assemble(decoder.decode(Filing.self, from: data)))
        case "verify":
            result = try JSONEncoder().encode(verify(decoder.decode(Scope.self, from: data)))
        case "containers":
            result = try JSONEncoder().encode(containers(decoder.decode(Containers.self, from: data)))
        default: throw Failure.invalidRequest
        }
        FileHandle.standardOutput.write(result)
    }

    private enum Failure: Error { case invalidRequest, classification, sourceChanged, invalidPDF, incompleteCatalogue }

    private struct Scan: Decodable, Sendable {
        let image: String
        let tags: [String]
    }

    private struct Call: Encodable, Sendable {
        let kind: String
        let confidence: Double
        let clockwise: Int
        let orientationUncertain: Bool
        let photographed: Bool
    }

    private static func classify(_ scans: [Scan]) async throws -> [Call] {
        guard let model = PageKindModel.bundled else { throw Failure.classification }
        return try await withThrowingTaskGroup(of: (Int, Call).self) { group in
            var next = 0
            var calls = Array<Call?>(repeating: nil, count: scans.count)
            while next < min(4, scans.count) {
                let index = next, scan = scans[index]
                group.addTask { (index, try await classify(scan, model: model)) }
                next += 1
            }
            while let (index, call) = try await group.next() {
                calls[index] = call
                if next < scans.count {
                    let index = next, scan = scans[index]
                    group.addTask { (index, try await classify(scan, model: model)) }
                    next += 1
                }
            }
            return calls.compactMap { $0 }
        }
    }

    private static func classify(_ scan: Scan, model: PageKindModel) async throws -> Call {
        let url = URL(fileURLWithPath: scan.image)
        guard let image = PageKindClassifier.loadImage(url) else { throw Failure.classification }
        let turns: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        let scores = try turns.map { orientation -> Double in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .fast
            request.recognitionLanguages = ["en-US"]
            try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
            return (request.results ?? []).reduce(0) { score, observation in
                guard let candidate = observation.topCandidates(1).first else { return score }
                return score + Double(candidate.confidence) * Double(candidate.string.count)
            }
        }
        let ranked = scores.indices.sorted { scores[$0] > scores[$1] }
        let clearWinner = scores[ranked[0]] >= 20 && scores[ranked[0]] >= 1.5 * scores[ranked[1]]
        let turn = clearWinner ? ranked[0] : 0
        let oriented = CIImage(cgImage: image).oriented(turns[turn])
        guard let upright = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(oriented, from: oriented.extent),
              let kind = await PageKindClassifier.classify(upright, tags: scan.tags, model: model) else {
            return Call(kind: "unknown", confidence: 0, clockwise: turn * 90,
                        orientationUncertain: !clearWinner, photographed: false)
        }
        return Call(kind: kind.kind.rawValue, confidence: kind.confidence, clockwise: turn * 90,
                    orientationUncertain: !clearWinner, photographed: kind.photographed)
    }

    private struct VisionCandidate: Decodable {
        let image: String
        let kindConfidence: Double
    }

    private static func visionFallback(_ candidates: [VisionCandidate]) throws -> [String?] {
        try candidates.map { candidate in
            guard candidate.kindConfidence >= PageKindRouting.minimumConfidence else { return nil }
            let lines = try visionLines(candidate.image)
            guard let confidence = ReadQualityFlag.weightedConfidence(lines),
                  confidence > ReadQualityFlag.flagBelow else { return nil }
            return lines.map { $0.text }.joined(separator: "\n")
        }
    }

    private static func visionLines(_ path: String) throws -> [(text: String, confidence: Float)] {
        guard let image = PageKindClassifier.loadImage(URL(fileURLWithPath: path)) else { throw Failure.invalidRequest }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { observation in
            observation.topCandidates(1).first.map { ($0.string, $0.confidence) }
        }
    }

    private struct Scope: Decodable {
        let root: String
        let paths: [String]
    }

    private struct Page: Decodable {
        let image: String
        let text: String
        let kind: String
        let model: String
        let cluster: String
        let photographed: Bool
    }

    private struct Filing: Decodable {
        let root: String
        let work: String
        let relativePath: String
        let source: String
        let sourceSHA256: Data
        let originalJPEG: String?
        let originalJPEGSHA256: Data?
        let operationID: UUID
        let record: Data
        let pages: [Page]
    }

    private struct Receipt: Encodable {
        let rootGUID: UUID
        let physicalPages: Int
    }

    private static func safeRoot(_ path: String) throws -> URL {
        let root = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
        try AdoptionInventory.refuseProtected(root)
        return root
    }

    private static func assemble(_ request: Filing) throws -> Receipt {
        let root = try safeRoot(request.root)
        let work = try safeRoot(request.work)
        let sources = [request.source, request.originalJPEG].compactMap { $0 }.map { URL(fileURLWithPath: $0) }
        try AdoptionInventory.refuseProtected(root, protected: [work] + sources)
        try AdoptionInventory.refuseProtected(work, protected: sources)
        let parts = try relativeComponents(request.relativePath)
        let destination = parts.reduce(root) { $0.appendingPathComponent($1) }
        let fm = FileManager.default
        try ProcessorCatalogueFiling.prepareDirectory(destination.deletingLastPathComponent(), in: root)

        let marker = try RootMarker.ensure(at: root, kind: .reader, name: root.lastPathComponent)
        let stagedRecord = work.appendingPathComponent("bound.json")
        let stagedPDF = work.appendingPathComponent("reading.pdf")
        let draft = try CatalogueRecord(json: request.record)
        guard request.pages.count * 2 == draft.pages.count,
              let document = draft.documents.first, draft.documents.count == 1 else { throw Failure.invalidRequest }
        let input = try ProcessorPreservationFiling.Intake(url: URL(fileURLWithPath: request.source))
        guard input.source.fingerprint.sha256 == request.sourceSHA256 else { throw Failure.sourceChanged }
        let sourcePages = try draft.pages.enumerated().compactMap { index, page -> ProcessorCatalogueRecord.SourcePage? in
            guard index.isMultiple(of: 2) else { return nil }
            guard let id = page.sourcePageID, draft.pages[index + 1].sourcePageID == id else { throw Failure.invalidRequest }
            return .init(id: id, roles: ["image", "text"])
        }
        let preserved: ProcessorPreservationFiling.Intake
        if let jpeg = request.originalJPEG, sourcePages.count == 1 {
            preserved = try .init(url: URL(fileURLWithPath: jpeg))
            guard preserved.source.fingerprint.sha256 == request.originalJPEGSHA256 else { throw Failure.sourceChanged }
        } else {
            preserved = input
        }
        let preserve = try ProcessorPreservationFiling(fileID: draft.fileID, pages: sourcePages,
            inputs: sourcePages.indices.map { .init(source: preserved, originalPageIndex: $0) }).named(for: destination)
        let bound: Data
        if fm.fileExists(atPath: stagedRecord.path) {
            bound = try Data(contentsOf: stagedRecord)
            let previous = try CatalogueRecord(json: bound)
            guard previous.fileID == draft.fileID, previous.contentRevision == draft.contentRevision,
                  previous.revision == draft.revision else { throw Failure.invalidRequest }
        } else {
            let identity = CataloguePDFIdentity(fileID: draft.fileID, contentRevision: draft.contentRevision)
            try generate(request.pages, identity: identity, work: work, output: stagedPDF)
            guard var object = try JSONSerialization.jsonObject(with: request.record) as? [String: Any] else {
                throw Failure.invalidRequest
            }
            object["preservationManifestSHA256"] = try preserve.manifest.digest().base64EncodedString()
            bound = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            let record = try CatalogueRecord(json: bound)
            try preserve.manifest.validate(against: record)
            try bound.write(to: stagedRecord, options: .atomic)
        }
        let filing = try ProcessorCatalogueFiling(operationID: request.operationID, root: root,
                                                   rootInstanceID: marker.guid, destination: destination)
        _ = try filing.file(preparedPDF: stagedPDF, record: bound, preservation: preserve)
        let counts = try verify(.init(root: root.path, paths: [request.relativePath]))
        guard counts == 1, document.id == draft.pages.first?.documentID else { throw Failure.incompleteCatalogue }
        return Receipt(rootGUID: marker.guid, physicalPages: draft.pages.count)
    }

    private static func generate(_ pages: [Page], identity: CataloguePDFIdentity, work: URL, output: URL) throws {
        let generator = PDFGenerator()
        let model = LLMModel.appleVisionModels[0] // Actual OCR provenance is carried by ImportedReading below.
        var parts: [URL] = []
        var scans: [URL: PDFNoteLinkWriter.Scan] = [:]
        for (index, page) in pages.enumerated() {
            let part = pages.count == 1 ? output : work.appendingPathComponent("part-\(index).pdf")
            let reading = ImportedReading(source: page.cluster, model: page.model, preset: nil,
                                          precision: nil, job: nil, kind: page.kind)
            let result = OCRResult(text: page.text, classification: nil, errorMessage: nil, errorCode: nil, imported: reading)
            let written = try generator.generateOutput(imageURL: URL(fileURLWithPath: page.image), result: result,
                model: model, outputURL: part, pageKind: PageKindName(rawValue: page.kind)?.headerKind,
                textLayer: .init(placeHandOnImage: true, straighten: false), photographed: page.photographed,
                catalogueIdentity: pages.count == 1 ? identity : nil, deferNoteLinks: pages.count > 1)
            guard written.imagePage == .embedded else { throw Failure.invalidPDF }
            scans[part] = written.noteScan
            parts.append(part)
        }
        if parts.count > 1 {
            _ = try generator.mergeDocumentPDFs(sourcePDFs: parts, outputURL: output, catalogueIdentity: identity,
                                                 firstPageScans: scans)
        }
        guard let pdf = CGPDFDocument(output as CFURL), pdf.numberOfPages == pages.count * 2,
              CataloguePDFIdentity.identity(in: pdf) == identity else { throw Failure.invalidPDF }
    }

    private static func relativeComponents(_ path: String) throws -> [String] {
        let parts = path.components(separatedBy: "/")
        guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.contains("\0") }) else {
            throw Failure.invalidRequest
        }
        return parts
    }

    private static func verify(_ scope: Scope) throws -> Int {
        let root = try safeRoot(scope.root)
        guard let marker = try RootMarker.read(at: root) else { throw Failure.incompleteCatalogue }
        let reader = try CatalogueReader(grantedRoot: root, rootInstanceID: marker.guid, mode: .adopted,
                                         staysOnRootVolume: true, identifyPDF: CataloguePDFIdentity.identify)
        let snapshot = reader.snapshot(.init(relativePDFPaths: scope.paths, isComplete: false))
        let count = snapshot.rememberablePairs.count
        guard Set(scope.paths).count == count else { throw Failure.incompleteCatalogue }
        return count
    }

    private struct Containers: Decodable {
        struct Label: Decodable {
            let relativePath: String
            let kind: String
            let text: String?
            let reader: String?
        }
        let root: String
        let labels: [Label]
    }

    private static func containers(_ request: Containers) throws -> Int {
        let root = try safeRoot(request.root)
        var grouped: [URL: [ContainerMarker]] = [:]
        for label in request.labels {
            let parts = try relativeComponents(label.relativePath)
            let folder = parts.dropLast().reduce(root) { $0.appendingPathComponent($1, isDirectory: true) }
            guard folder.resolvingSymlinksInPath().standardizedFileURL.path == folder.path,
                  let name = parts.last, let type = ItemType(rawValue: label.kind.capitalized),
                  type == .box || type == .folder else { throw Failure.invalidRequest }
            let field: ContainerField = type == .box ? .boxTitle : .folderTitle
            let fields = label.text.map { ContainerFieldSet([field: ContainerValue($0, source: .label, reader: label.reader)]) }
            grouped[folder, default: []].append(.init(fileName: name, type: type, read: fields ?? .init(), text: label.text))
        }
        for (folder, markers) in grouped {
            if case .leftAlone = try ContainerInference.recordMarkers(markers, in: folder) {
                throw Failure.incompleteCatalogue
            }
        }
        return grouped.count
    }
}
#endif
