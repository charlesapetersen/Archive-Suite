import ArchiveCore
import CoreGraphics
import Darwin
import Foundation
import ProcessorCore

/// The catalogue journal owns the pair. Derivative paths are stable, private and reproducible
/// from the one verified intake. The OCR journal separately binds its readings to this plan.
struct FacingSpreadIntake: Codable, Equatable, Sendable {
    let original: URL
    let first: PreservationCopy.FacingPage
    let sourceFingerprint: PreservationCopy.Fingerprint
    let pageIDs: [UUID]

    func pages(in root: URL, index: Int) -> [URL] {
        let folder = root.appendingPathComponent("spread-\(index)", isDirectory: true)
        let stem = original.deletingPathExtension().lastPathComponent
        // Reserve room for ordinary PDF and catalogue suffixes on the output path.
        let name = stem.prefix(whileWithinUTF8Bytes: 150)
        return [1, 2].map { folder.appendingPathComponent("\(name) - page \($0).png") }
    }
}

private extension String {
    func prefix(whileWithinUTF8Bytes limit: Int) -> Substring {
        var remaining = limit
        return prefix {
            remaining -= String($0).decomposedStringWithCanonicalMapping.utf8.count
            return remaining >= 0
        }
    }
}

struct FacingSpreadProposal: Identifiable, Sendable {
    enum Choice { case split, keepWhole, turn }
    let id = UUID()
    let name: String
    let image: CGImage
    let crop: PreservationCopy.FacingPage
    var isPDFPage: Bool = false
}

extension ProcessorPreservationFiling.Intake {
    func verifiedSpreadBytes() throws -> Data {
        try read { fd in
            guard (1...128 * 1024 * 1024).contains(source.fingerprint.byteCount) else { throw PreservationCopy.Failure.unverified }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            let bytes = try handle.read(upToCount: Int(source.fingerprint.byteCount) + 1) ?? Data()
            guard PreservationCopy.Fingerprint(bytes: bytes) == source.fingerprint else {
                throw PreservationCopy.Failure.unverified
            }
            return bytes
        }
    }
}

extension ProcessorCatalogueRun {
    var spreadPairs: [[URL]] {
        (facingSpreads ?? []).enumerated().map { index, spread in spread.pages(in: workingRoot, index: index) }
    }

    var facingSpreadsByOriginal: [URL: [URL]] {
        Dictionary(uniqueKeysWithValues: zip((facingSpreads ?? []).map(\.original), spreadPairs))
    }

    var facingPages: [URL: (spread: FacingSpreadIntake, crop: PreservationCopy.FacingPage, id: UUID)] {
        var result: [URL: (FacingSpreadIntake, PreservationCopy.FacingPage, UUID)] = [:]
        for (index, spread) in (facingSpreads ?? []).enumerated() where spread.pageIDs.count == 2 {
            let pages = spread.pages(in: workingRoot, index: index)
            result[pages[0]] = (spread, spread.first, spread.pageIDs[0])
            result[pages[1]] = (spread, spread.first.opposite, spread.pageIDs[1])
        }
        return result
    }

    var originalSources: [URL] {
        let pages = facingPages
        var seen = Set<URL>()
        return sources.compactMap { url in
            guard let page = pages[url] else { return url }
            return seen.insert(page.spread.original).inserted ? page.spread.original : nil
        }
    }

    var validFacingSpreads: Bool {
        if let pdfSpreadPlans {
            guard !pdfSpreadPlans.isEmpty,
                  pdfSpreadPlans.allSatisfy({ url, plan in
                      guard plan.isValid, sources.contains(url) else { return false }
                      if let intake = preservationIntake?[url] {
                          let intakeHex = intake.source.fingerprint.sha256.map { String(format: "%02x", $0) }.joined()
                          return intake.source.format == .pdf && intakeHex == plan.sourcePDFSHA256
                      }
                      return true
                  }) else { return false }
        }
        guard let facingSpreads else { return true }
        guard !facingSpreads.isEmpty, migration == nil, captureHandoffPhotos == nil,
              Set(facingSpreads.map(\.original)).count == facingSpreads.count,
              Set(facingSpreads.flatMap(\.pageIDs)).count == facingSpreads.count * 2,
              facingSpreads.allSatisfy({ spread in
                  let intake = preservationIntake?[spread.original]
                  return spread.first.isValid && spread.pageIDs.count == 2 && !sources.contains(spread.original)
                    && intake?.url == spread.original && intake?.source.format != .pdf
                    && intake?.source.fingerprint == spread.sourceFingerprint
              }) else { return false }
        return spreadPairs.allSatisfy { pair in
            guard let index = sources.firstIndex(of: pair[0]), index + 1 < sources.count else { return false }
            return sources[index + 1] == pair[1] && sources.filter { pair.contains($0) }.count == 2
        }
    }

    func spreadPlanDigest() -> String? {
        guard facingSpreads != nil || pdfSpreadPlans != nil else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if let pdfSpreadPlans {
            struct CombinedSpreadPlan: Encodable {
                let facingSpreads: [FacingSpreadIntake]?
                let pdfSpreadPlans: [String: PDFSpreadSplitPlan]
            }
            let keyed = Dictionary(uniqueKeysWithValues: pdfSpreadPlans.map { ($0.key.standardizedFileURL.path, $0.value) })
            return (try? encoder.encode(CombinedSpreadPlan(facingSpreads: facingSpreads, pdfSpreadPlans: keyed))).map {
                PreservationCopy.Fingerprint(bytes: $0).sha256.base64EncodedString()
            }
        }
        guard let facingSpreads else { return nil }
        return (try? encoder.encode(facingSpreads)).map {
            PreservationCopy.Fingerprint(bytes: $0).sha256.base64EncodedString()
        }
    }

    /// Rebuild from the source even when a derivative is present. A changed/missing derivative
    /// alone can be repaired; changed source bytes or geometry are refused before a saved read is used.
    func materializeFacingSpreads(repairing: Bool) throws {
        guard hasWorkingDirectory, validFacingSpreads else { throw PreservationCopy.Failure.unverified }
        for (index, spread) in (facingSpreads ?? []).enumerated() {
            try Task.checkCancellation()
            guard let intake = preservationIntake?[spread.original],
                  let image = FacingSpread.orientedImage(try intake.verifiedSpreadBytes(),
                                                         quarterTurns: spread.first.quarterTurns) else {
                throw PreservationCopy.Failure.unverified
            }
            let pair = spread.pages(in: workingRoot, index: index)
            let folder = pair[0].deletingLastPathComponent()
            try ProcessorCatalogueFiling.prepareDirectory(folder, in: workingRoot)
            for (url, crop) in zip(pair, [spread.first, spread.first.opposite]) {
                try Task.checkCancellation()
                guard let page = FacingSpread.render(image, crop: crop), let bytes = FacingSpread.png(page) else {
                    throw PreservationCopy.Failure.unverified
                }
                if OCRProcessor.workingOutputOccupied(url) {
                    let matches = (try? ProcessorPreservationFiling.Intake.withInput(url) {
                        try PreservationCopy.Fingerprint(reading: $0)
                    }) == PreservationCopy.Fingerprint(bytes: bytes)
                    if matches { continue }
                    // A missing derivative can be re-created. A differing file could have been
                    // read before interruption, in which case its saved OCR is unsafe to reuse.
                    throw PreservationCopy.Failure.unverified
                }
                guard repairing else { throw PreservationCopy.Failure.unverified }
                let staged = folder.appendingPathComponent(".page-\(UUID().uuidString).tmp")
                defer { try? FileManager.default.removeItem(at: staged) }
                try bytes.write(to: staged, options: .withoutOverwriting)
                try ProcessorCatalogueRun.flushFileAndParent(staged)
                // Install without replacing a symlink or a file created during this attempt.
                guard link(staged.path, url.path) == 0 else { throw PreservationCopy.Failure.unverified }
                try ProcessorCatalogueRun.flushFileAndParent(url)
            }
        }
    }
}

extension OCRProcessor {
    var facingPageURLs: Set<URL> { Set(catalogueRun?.facingPages.keys.map { $0 } ?? []) }

    var completedFacingPages: Set<URL> { Set(completedFacingSpreads.values.joined()) }

    var facingSpreadsByOriginal: [URL: [URL]] {
        guard let run = catalogueRun, run.facingSpreads != nil else { return completedFacingSpreads }
        return run.facingSpreadsByOriginal
    }

    /// Returns a user-visible explanation when Split facing pages is enabled (`facingSpreadOrder != nil`)
    /// but the current run route excludes spread splitting, or nil when splitting is off or applies normally.
    nonisolated static func facingSpreadExclusionReason(
        facingSpreadOrder: FacingSpread.Order?,
        preOCRedInput: Bool,
        useBatch: Bool,
        resumingMixedPDF: PendingMixedPDF?,
        isMigration: Bool,
        hasPreGroupedBoundaries: Bool,
        hasCaptureHandoff: Bool,
        passSourceTags: Bool,
        exportOriginals: Bool
    ) -> String? {
        guard facingSpreadOrder != nil else { return nil }
        if preOCRedInput {
            return "Split facing pages was skipped because this run uses already-OCRed input."
        }
        if useBatch {
            return "Split facing pages was skipped because Batch API mode keeps pages whole."
        }
        if let resumingMixedPDF {
            return resumingMixedPDF.facingSpreadOrder == nil
                ? "Split facing pages was skipped because resumed runs keep their original page layout."
                : nil
        }
        if isMigration {
            return "Split facing pages was skipped for Migration Kit runs."
        }
        if hasPreGroupedBoundaries || hasCaptureHandoff {
            return "Split facing pages was skipped for Live Capture handoffs."
        }
        if passSourceTags {
            return "Split facing pages was skipped because copying source tags keeps pages whole."
        }
        if exportOriginals {
            return "Split facing pages was skipped because exporting separate originals keeps pages whole."
        }
        return nil
    }

    func askAboutFacingSpread(_ proposal: FacingSpreadProposal) async -> FacingSpreadProposal.Choice {
        facingSpreadChoice = nil
        facingSpreadProposal = proposal
        defer {
            facingSpreadProposal = nil
            facingSpreadChoice = nil
        }
        while facingSpreadChoice == nil && isProcessing && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
        return facingSpreadChoice ?? .keepWhole
    }

    func selectFacingSpreads(in files: [URL], order: FacingSpread.Order,
                             review: (@MainActor (FacingSpreadProposal) async -> FacingSpreadProposal.Choice)?) async throws -> [URL] {
        guard var run = catalogueRun, catalogueRunLease != nil else { throw PreservationCopy.Failure.unverified }
        var spreads: [FacingSpreadIntake] = []
        var logical: [URL] = []
        for original in files {
            try Task.checkCancellation()
            guard let intake = run.preservationIntake?[original], intake.source.format != .pdf,
                  intake.source.fingerprint.byteCount <= 128 * 1024 * 1024,
                  case .success(let tags, let label) = TagReading.read(original),
                  DocumentTags.parse(raw: tags, labelNumber: label).itemType == nil else {
                logical.append(original)
                continue
            }
            statusMessage = "Checking “\(original.lastPathComponent)” for facing pages…"
            let bytes = try await PDFGenerator.runWorker(priority: .utility) { try intake.verifiedSpreadBytes() }
            let verdict: RotationVerdict
            if rotationMode == .off {
                verdict = .init(correction: 0)
            } else if let image = await PDFGenerator.runWorker(priority: .utility, {
                FacingSpread.orientedImage(bytes, quarterTurns: 0)
            }) {
                if rotationMode == .agreement {
                    async let vision = RotationDetector.detectCorrection(uprightImage: image)
                    async let lcnet = RotationLCNet.detectCorrection(uprightImage: image)
                    verdict = await RotationAgreement.verdict(vision: vision, lcnet: lcnet, cloud: nil,
                                                               lcnetLoaded: RotationLCNet.isAvailable)
                } else {
                    let correction = await RotationDetector.detectCorrection(uprightImage: image)
                    verdict = .init(correction: correction, unsure: correction == nil || rotationMode != .localVision)
                }
            } else {
                logical.append(original)
                continue
            }
            // A cloud route can still settle an ordinary whole page in its usual OCR pass.
            // For a split with unresolved orientation, require the whole-photo preview.
            if verdict.unsure && review == nil {
                logical.append(original)
                continue
            }
            let turns = (verdict.correction ?? 0) / 90
            var turn = (turns % 4 + 4) % 4
            var selected: PreservationCopy.FacingPage?
            while true {
                let proposedTurn = turn
                let proposal = await PDFGenerator.runWorker(priority: .utility) { () -> FacingSpreadProposal? in
                    guard let image = FacingSpread.orientedImage(bytes, quarterTurns: proposedTurn),
                          let crop = FacingSpread.detect(in: image, quarterTurns: proposedTurn, order: order) else { return nil }
                    return .init(name: original.lastPathComponent, image: image, crop: crop)
                }
                try Task.checkCancellation()
                guard let proposal else { break }
                let choice = await review?(proposal) ?? .split
                try Task.checkCancellation()
                if choice == .turn {
                    turn = (turn + 2) % 4
                    continue
                }
                if choice == .split { selected = proposal.crop }
                break
            }
            guard let selected else {
                logical.append(original)
                continue
            }
            let spread = FacingSpreadIntake(original: original, first: selected, sourceFingerprint: intake.source.fingerprint,
                                            pageIDs: [UUID(), UUID()])
            logical += spread.pages(in: run.workingRoot, index: spreads.count)
            spreads.append(spread)
        }
        guard !spreads.isEmpty else { return files }
        run.sources = logical
        run.facingSpreads = spreads
        guard run.validFacingSpreads else { throw PreservationCopy.Failure.unverified }
        try run.save(to: Self.pendingCatalogueURL)
        catalogueRun = run
        return logical
    }

    func prepareFacingSpreadInputs(expectedDigest: String?) async -> Bool {
        let run = catalogueRun
        guard run?.spreadPlanDigest() == expectedDigest else {
            statusMessage = "The saved facing-page plan could not be verified. The working files are kept."
            return false
        }
        guard let run, expectedDigest != nil else { return true }
        do {
            try await PDFGenerator.runWorker(priority: .utility) { try run.materializeFacingSpreads(repairing: true) }
            return !Task.isCancelled
        } catch is CancellationError {
            return false
        } catch {
            statusMessage = "The facing pages could not be verified. Restore the unchanged original and resume. The working files are kept."
            return false
        }
    }
}
