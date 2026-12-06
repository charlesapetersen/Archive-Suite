import CryptoKit
import Darwin
import Foundation

/// Stable edit targets for as long as the inventory observes the same version of a plain PDF.
struct PlainCatalogueDraft: Codable, Sendable {
    private let seed: UUID
    private let pageCount: Int
    // Leave room for the rest of the record and user metadata under the decoder's byte cap.
    private static let supportedPages = 1...(CatalogueRecord.maximumBytes / 192)

    private enum CodingKeys: String, CodingKey { case seed, pageCount }

    init?(_ pageCount: Int) {
        guard Self.supportedPages.contains(pageCount) else { return nil }
        self.seed = UUID()
        self.pageCount = pageCount
    }

    private func id(_ part: String) -> String {
        let bytes = Array(SHA256.hash(data: Data((seed.uuidString + ":" + part).utf8)).prefix(16))
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15])).uuidString
    }

    func record() throws -> CatalogueRecord {
        guard Self.supportedPages.contains(pageCount) else { throw CatalogueRecord.Invalid.inputLimit }
        let file = id("file")
        let document = id("document")
        let pages: [[String: Any]] = (0..<pageCount).map {
            ["id": id("page/\($0)"), "physicalIndex": $0, "documentID": document, "role": "page"]
        }
        let object: [String: Any] = [
            "schema": CatalogueRecord.schema, "fileID": file, "contentRevision": seed.uuidString,
            "revision": id("revision"), "parents": [], "pages": pages,
            "documents": [["id": document, "ownerFileID": file, "fields": [:]]], "fileFields": [:]
        ]
        return try CatalogueRecord(json: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]))
    }
}

extension CatalogueWriter {
    /// Explicit review and container actions can establish catalogue identity without setting a catalogue field.
    public func initializeCompanion(basedOn base: ItemFacts.FileFacts, expectedSHA256: Data? = nil) throws -> Receipt {
        try createCompanion([], basedOn: base, initialize: true, expectedSHA256: expectedSHA256)
    }

    func createCompanion(_ edits: [CatalogueEdit], basedOn base: ItemFacts.FileFacts,
                         initialize: Bool = false, expectedSHA256: Data? = nil) throws -> Receipt {
        guard reader.allowsPlainPDFEdits, base.rootIdentity == reader.rootIdentity,
              base.needsCompanion else { throw ItemFacts.Unavailable.invalid(.pdf) }

        let occurrence = base.pair.occurrence
        var retainedName: String?
        do {
            return try reader.withOccurrence(occurrence) { root, parent, filename in
                try withLock(on: parent) {
                    let companion = CatalogueRecord.companionFilename(forPDFFilename: filename)
                    var info = stat()
                    guard companion.utf8.count <= NAME_MAX,
                          fstatat(parent.descriptor, companion, &info, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT else {
                        throw ItemFacts.Unavailable.ambiguous(.companion)
                    }
                    let first = base.pair.record
                    let patch = CatalogueEditPatch(edits: edits)
                    let unbound = try patch.applying(to: first)
                    let targets = try CatalogueEditPatch.changedTargets(edits.map(\.target), before: first, after: unbound)
                    guard initialize || !targets.isEmpty else {
                        return Receipt(before: base, after: base, recoveryArtifact: nil, inverse: nil)
                    }

                    let digest = try reader.directory.withFile(filename, in: parent, artifact: .pdf) { pdf in
                        guard CatalogueReadDirectory.FileVersion(pdf.info) == base.pdfVersion,
                              CataloguePDFIdentity.inspect(pdf.descriptor).plainPages == first.pages.count else {
                            throw ItemFacts.Unavailable.invalid(.pdf)
                        }
                        return try CataloguePairFiler.pdfDigest(pdf.descriptor)
                    }
                    guard expectedSHA256.map({ $0 == digest }) ?? true else {
                        throw ItemFacts.Unavailable.invalid(.pdf)
                    }
                    let before = try bind(first, to: digest)
                    let candidate = try bind(unbound, to: digest)
                    let staging = ".archivesuite-create-\(UUID().uuidString.lowercased())"
                    let staged = try stageInitial(candidate, as: staging, in: parent) {
                        retainedName = staging
                    }
                    let artifact = targets.isEmpty ? nil : CatalogueEditArtifact(filename: filename,
                        pdf: base.pdfVersion.identity, before: before, after: candidate)
                    let beforeVersion = try artifact.map { try stageInitial(before, as: $0.name, in: parent) }
                    try sync(parent.descriptor, operation: "flush initial catalogue staging")
                    try boundary(.beforeExchange)
                    try reader.validateScope(root: root, parent: parent)
                    guard try version(of: filename, in: parent) == base.pdfVersion,
                          try version(of: staging, in: parent) == staged else { throw Failure.changedDuringSave }
                    if let artifact, try version(of: artifact.name, in: parent) != beforeVersion {
                        throw Failure.changedDuringSave
                    }
                    try claimCompanionName(staging, as: companion, in: parent)
                    retainedName = companion

                    let live = try readRecord(companion, in: parent)
                    guard live.version.identity == staged.identity, live.record.originalJSON == candidate.originalJSON else {
                        throw Failure.changedDuringSave
                    }
                    let after = try reader.withProvenPDF(filename, in: parent, at: occurrence, record: live.record) {
                        pdf, proof in
                        guard CatalogueReadDirectory.FileVersion(pdf.info) == base.pdfVersion else {
                            throw Failure.changedDuringSave
                        }
                        return try reader.fileFacts(live.record, at: occurrence, proof: proof, pdf: pdf,
                                                     companionVersion: live.version)
                    }
                    try reader.validateScope(root: root, parent: parent)
                    guard try version(of: filename, in: parent) == base.pdfVersion,
                          try version(of: companion, in: parent) == live.version else { throw Failure.changedDuringSave }
                    if let artifact, try version(of: artifact.name, in: parent) != beforeVersion {
                        throw Failure.changedDuringSave
                    }
                    try sync(parent.descriptor, operation: "flush first catalogue companion")
                    let inverse = artifact.map { Inverse(before: base, after: after, targets: targets, artifact: $0) }
                    return Receipt(before: base, after: after, recoveryArtifact: artifact?.name, inverse: inverse, created: true)
                }
            }
        } catch {
            if let retainedName { throw Failure.recoveryRequired(artifact: retainedName, reason: String(describing: error)) }
            throw error
        }
    }

    private func bind(_ record: CatalogueRecord, to digest: Data) throws -> CatalogueRecord {
        guard var object = try JSONSerialization.jsonObject(with: record.originalJSON) as? [String: Any] else {
            throw CatalogueRecord.Invalid.malformedJSON
        }
        object["sourcePDFSHA256"] = digest.base64EncodedString()
        return try CatalogueRecord(json: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]))
    }

    private func stageInitial(_ record: CatalogueRecord, as name: String, in parent: CatalogueReadDirectory.Entry,
                              created: () -> Void = {})
        throws -> CatalogueReadDirectory.FileVersion {
        let fd = try createExclusive(name, in: parent)
        defer { close(fd) }
        created()
        try write(record.originalJSON, to: fd)
        try sync(fd, operation: "flush initial catalogue record")
        let verified = try readRecord(name, in: parent)
        var info = stat()
        guard fstat(fd, &info) == 0, verified.version == .init(info),
              verified.record.originalJSON == record.originalJSON else { throw Failure.changedDuringSave }
        return verified.version
    }
}
