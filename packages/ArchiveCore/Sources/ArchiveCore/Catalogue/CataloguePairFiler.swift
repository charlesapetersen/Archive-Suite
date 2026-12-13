import CryptoKit
import Darwin
import Foundation

/// Files a newly prepared PDF and its initial catalogue companion in one granted local directory.
public struct CataloguePairFiler: Sendable {
    public struct Receipt: Equatable, Sendable {
        public let operationID: UUID
        public let pdfRelativePath: String
        public let companionRelativePath: String
    }

    /// Local proof captured by the producer before it saves its filing request.
    public struct Destination: Codable, Equatable, Sendable {
        fileprivate let root: CatalogueReadDirectory.Identity
        fileprivate let parent: CatalogueReadDirectory.Identity
    }

    public enum Failure: Error, Equatable, Sendable {
        case journalMissing
        case journalInvalid
        case operationMismatch
        case occupied(String)
        case missing(String)
        case changed(String)
    }

    enum Boundary: CaseIterable {
        case companionStaged, journalFlushed, pdfPublished, companionPublished, verified, receiptRenamed
    }

    private let writer: CatalogueWriter
    private let beforeStagingWrite: @Sendable (String, Data, Int32) throws -> Void
    private let boundary: @Sendable (Boundary) throws -> Void

    public init(reader: CatalogueReader) {
        self.init(reader: reader, boundary: { _ in })
    }

    init(reader: CatalogueReader,
         beforeStagingWrite: @escaping @Sendable (String, Data, Int32) throws -> Void = { _, _, _ in },
         boundary: @escaping @Sendable (Boundary) throws -> Void) {
        writer = CatalogueWriter(reader: reader)
        self.beforeStagingWrite = beforeStagingWrite
        self.boundary = boundary
    }

    /// The caller persists its operation ID and final occurrence, and stages a finished derivative
    /// under this reserved name beside the destination. The caller keeps the original input
    /// and preserves existing staging on retry. The PDF identifier must inspect the borrowed descriptor, including at staging.
    public static func stagedPDFName(for operationID: UUID) -> String {
        prefix(operationID) + ".pdf.pending"
    }

    public func destination(at occurrence: CatalogueAssociation.Occurrence) throws -> Destination {
        try reader.withOccurrence(occurrence) { root, parent, _ in
            Destination(root: identity(of: root), parent: identity(of: parent))
        }
    }

    /// Encloses a secondary producer operation in the same pinned directory and lock as the pair.
    /// The closure borrows the descriptor synchronously and leaves its lifetime with this boundary.
    public func withDestinationDirectory<T>(at occurrence: CatalogueAssociation.Occurrence,
                                            matching saved: Destination, _ operation: (Int32) throws -> T) throws -> T {
        try reader.withOccurrence(occurrence) { root, parent, _ in
            try writer.withLock(on: parent) {
                try reader.validateScope(root: root, parent: parent)
                guard saved.root.matchesAcrossRemount(identity(of: root)),
                      saved.parent.matchesAcrossRemount(identity(of: parent)) else {
                    throw Failure.operationMismatch
                }
                let value = try operation(parent.descriptor)
                try reader.validateScope(root: root, parent: parent)
                return value
            }
        }
    }

    /// Start or retry initial filing. An existing journal takes precedence over new staging.
    /// For interruption before the journal exists, retry with the same record and staged PDF.
    /// If provided and staging is absent, copy the prepared working PDF under the destination lock.
    /// A record with a preservation digest requires the caller's verifier for every attempt, under
    /// the same pinned parent and before a completed receipt is durably issued.
    /// Finder tags, Finder labels, and legacy mirror xattrs are never copied onto filed output
    /// (W49.storage-finder-drop-mirror); other extended attributes are copied.
    public func filePair(operationID: UUID, at occurrence: CatalogueAssociation.Occurrence,
                         record: CatalogueRecord, preparedPDF: URL? = nil,
                         destination: Destination? = nil,
                         expectedPDFSHA256: Data? = nil,
                         verifyPreservation: ((Int32) throws -> Void)? = nil) throws -> Receipt {
        try run(operationID: operationID, at: occurrence, initialRecord: record,
                preparedPDF: preparedPDF, destination: destination,
                expectedPDFSHA256: expectedPDFSHA256,
                verifyPreservation: verifyPreservation)
    }

    /// Resume a journaled operation, or reverify its completed receipt after relaunch. Missing,
    /// changed or obstructed files withhold a receipt and keep every available artifact in place.
    public func recoverPair(operationID: UUID, at occurrence: CatalogueAssociation.Occurrence) throws -> Receipt {
        try run(operationID: operationID, at: occurrence, initialRecord: nil, preparedPDF: nil, destination: nil,
                expectedPDFSHA256: nil, verifyPreservation: nil)
    }

    private typealias Directory = CatalogueReadDirectory

    private struct Paths: Codable {
        let pdfRelativePath: String
        let companionRelativePath: String
        let pendingPDF: String
        let pendingCompanion: String
        let finalPDF: String
        let finalCompanion: String

        init(operationID: UUID, occurrence: CatalogueAssociation.Occurrence, filename: String) {
            pdfRelativePath = occurrence.relativePath
            finalPDF = filename
            finalCompanion = CatalogueRecord.companionFilename(forPDFFilename: filename)
            companionRelativePath = String(decoding: occurrence.relativePath.utf8.dropLast(filename.utf8.count), as: UTF8.self) + finalCompanion
            pendingPDF = CataloguePairFiler.stagedPDFName(for: operationID)
            pendingCompanion = CataloguePairFiler.prefix(operationID) + ".json.pending"
        }

        func matches(_ other: Paths) -> Bool {
            zip([pdfRelativePath, companionRelativePath, pendingPDF, pendingCompanion, finalPDF, finalCompanion],
                [other.pdfRelativePath, other.companionRelativePath, other.pendingPDF, other.pendingCompanion,
                 other.finalPDF, other.finalCompanion]).allSatisfy { $0.utf8.elementsEqual($1.utf8) }
        }
    }

    private struct Member: Codable, Equatable {
        let identity: Directory.Identity
        let digest: Data
    }

    private struct Journal: Codable {
        let operationID: UUID
        let paths: Paths
        let rootInstanceID: UUID
        let root: Directory.Identity
        let parent: Directory.Identity
        let pdf: Member
        let companion: Member
        let requiresPreservation: Bool?
    }

    private struct Scope {
        let root: Directory.Entry
        let parent: Directory.Entry
        let occurrence: CatalogueAssociation.Occurrence
        let paths: Paths
        let operationID: UUID

        var pendingJournal: String { CataloguePairFiler.prefix(operationID) + ".journal" }
        var completedJournal: String { CataloguePairFiler.prefix(operationID) + ".receipt" }
    }

    private struct Located {
        let name: String
        let version: Directory.FileVersion
        let otherName: String
        let isFinal: Bool
    }

    private var reader: CatalogueReader { writer.reader }

    private static func prefix(_ operationID: UUID) -> String {
        ".archivesuite-pair-" + operationID.uuidString.lowercased()
    }

    private func run(operationID: UUID, at occurrence: CatalogueAssociation.Occurrence,
                     initialRecord: CatalogueRecord?, preparedPDF: URL?, destination: Destination?,
                     expectedPDFSHA256: Data?,
                     verifyPreservation: ((Int32) throws -> Void)?) throws -> Receipt {
        if let initialRecord, (initialRecord.preservationManifestSHA256 != nil) != (verifyPreservation != nil) {
            throw Failure.operationMismatch
        }
        return try reader.withOccurrence(occurrence) { root, parent, filename in
            let paths = Paths(operationID: operationID, occurrence: occurrence, filename: filename)
            guard paths.finalCompanion.utf8.count <= NAME_MAX,
                  paths.companionRelativePath.utf8.count < MAXPATHLEN else {
                throw ItemFacts.Unavailable.invalid(.companion)
            }
            let scope = Scope(root: root, parent: parent, occurrence: occurrence, paths: paths, operationID: operationID)
            return try writer.withLock(on: parent) {
                try reader.validateScope(root: root, parent: parent)
                if let destination {
                    guard destination.root.matchesAcrossRemount(identity(of: root)),
                          destination.parent.matchesAcrossRemount(identity(of: parent)) else {
                        throw Failure.operationMismatch
                    }
                }
                let pending = try version(scope.pendingJournal, in: scope)
                let completed = try version(scope.completedJournal, in: scope)
                guard pending == nil || completed == nil else { throw Failure.journalInvalid }
                let journalName: String
                if completed != nil {
                    journalName = scope.completedJournal
                } else {
                    journalName = scope.pendingJournal
                    if pending == nil {
                        guard let initialRecord else { throw Failure.journalMissing }
                        try prepare(initialRecord, preparedPDF: preparedPDF, expectedPDFSHA256: expectedPDFSHA256, in: scope)
                    }
                }
                let (journal, stamp) = try readJournal(journalName, in: scope)
                guard (journal.requiresPreservation == true) == (verifyPreservation != nil),
                      expectedPDFSHA256.map({ $0 == journal.pdf.digest }) ?? true,
                      initialRecord.map({ Self.digest($0.originalJSON) == journal.companion.digest }) ?? true else {
                    throw Failure.operationMismatch
                }
                // Also flush on recovery, in case the prior process stopped before its flush returned.
                try writer.sync(parent.descriptor, operation: "flush filing journal name")
                return try finish(journal, stamp: stamp, journalName: journalName, in: scope,
                                  verifyPreservation: verifyPreservation)
            }
        }
    }

    private func prepare(_ record: CatalogueRecord, preparedPDF: URL?, expectedPDFSHA256: Data?, in scope: Scope) throws {
        let paths = scope.paths
        for name in [paths.finalPDF, paths.finalCompanion] {
            guard try version(name, in: scope) == nil else { throw Failure.occupied(name) }
        }
        let copied = try preparedPDF.flatMap { source in
            try version(paths.pendingPDF, in: scope) == nil
                ? copyPreparedPDF(source, record: record, expectedPDFSHA256: expectedPDFSHA256, in: scope) : nil
        }
        let pdf = try verifiedPDF(paths.pendingPDF, record: record, flush: true, in: scope).member
        guard expectedPDFSHA256.map({ $0 == pdf.digest }) ?? true else { throw Failure.changed(paths.pendingPDF) }
        if let copied {
            guard pdf == copied else { throw Failure.changed(paths.pendingPDF) }
        } else if let preparedPDF {
            let sourceDigest = try withPreparedPDF(preparedPDF) { input, _ in try Self.pdfDigest(input) }
            guard sourceDigest == pdf.digest else { throw Failure.changed(paths.pendingPDF) }
        }
        if try version(paths.pendingCompanion, in: scope) == nil {
            try stageJSON(record.originalJSON, as: paths.pendingCompanion, in: scope)
        }
        let companion = try reader.directory.withFile(paths.pendingCompanion, in: scope.parent, artifact: .companion) { entry in
            let staged = try CatalogueReader.record(in: entry)
            guard staged.originalJSON == record.originalJSON else { throw Failure.changed(paths.pendingCompanion) }
            try writer.sync(entry.descriptor, operation: "flush pending companion")
            return Member(identity: identity(of: entry), digest: Self.digest(staged.originalJSON))
        }
        try writer.sync(scope.parent.descriptor, operation: "flush pending pair names")
        try boundary(.companionStaged)
        let journal = Journal(operationID: scope.operationID, paths: paths,
                              rootInstanceID: scope.occurrence.rootInstanceID,
                              root: identity(of: scope.root), parent: identity(of: scope.parent),
                              pdf: pdf, companion: companion,
                              requiresPreservation: record.preservationManifestSHA256 != nil ? true : nil)
        try stageJSON(JSONEncoder().encode(journal), as: scope.pendingJournal, in: scope)
        try writer.sync(scope.parent.descriptor, operation: "flush filing journal")
        try boundary(.journalFlushed)
    }

    /// Populate the reserved PDF name from a read-only working copy under the destination directory lock.
    /// A crash during the copy leaves a unique incomplete file, before any reserved or final name is claimed.
    private func copyPreparedPDF(_ source: URL, record: CatalogueRecord, expectedPDFSHA256: Data?,
                                 in scope: Scope) throws -> Member {
        let name = ".archivesuite-pdf-copy-" + UUID().uuidString.lowercased()
        let parent = scope.parent.descriptor
        let output = try writer.createExclusive(name, in: scope.parent)
        defer { close(output) }
        let size = try withPreparedPDF(source) { input, before in
            guard Self.copyFile(input, to: output) == 0 else {
                throw CatalogueWriter.Failure.io(operation: "copy working PDF", code: errno)
            }
            return before.st_size
        }
        var made = stat()
        guard fstat(output, &made) == 0, made.st_size == size else { throw Failure.changed(name) }
        let verified = try verifiedPDF(name, record: record, flush: true, in: scope)
        guard expectedPDFSHA256.map({ $0 == verified.member.digest }) ?? true else { throw Failure.changed(name) }
        try reader.validateScope(root: scope.root, parent: scope.parent)
        guard verified.version == fileVersion(made, in: scope), try version(name, in: scope) == verified.version else {
            throw Failure.changed(name)
        }
        try claimName(name, to: scope.paths.pendingPDF, in: scope)
        try writer.sync(parent, operation: "flush prepared PDF name")
        return verified.member
    }

    /// The Finder tag list, the Finder info that holds the label colour, and the retired Finder-mirror ledger xattr.
    static let finderTagAttributes: Set<String> = ["com.apple.metadata:_kMDItemUserTags", "com.apple.FinderInfo",
                                                   "com.archivesuite.finder-mirror"]

    /// `fcopyfile` with `COPYFILE_ALL` between two open descriptors, always leaving Finder tags, labels, and retired
    /// mirror xattrs behind (W49.storage-finder-drop-mirror). Returns `fcopyfile`'s result; `errno` explains a failure.
    public static func copyFile(_ input: Int32, to output: Int32) -> Int32 {
        guard let state = copyfile_state_alloc() else { return -1 }
        var result: Int32 = -1
        let callback: copyfile_callback_t = leaveFinderTagsBehind
        if copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self)) == 0 {
            result = fcopyfile(input, output, state, copyfile_flags_t(COPYFILE_ALL))
        }
        let code = errno   // freeing the state must not replace the copy's reason
        copyfile_state_free(state)
        errno = code
        return result
    }

    /// Skips the Finder tag attributes while `fcopyfile` copies. The state names the attribute (`src` is the path,
    /// absent for descriptors). Any reported error stops the copy, as it would with no callback.
    private static let leaveFinderTagsBehind: copyfile_callback_t = { what, stage, state, _, _, _ in
        if stage == COPYFILE_ERR { return COPYFILE_QUIT }
        guard what == COPYFILE_COPY_XATTR, stage == COPYFILE_START, let state else { return COPYFILE_CONTINUE }
        var name: UnsafePointer<CChar>?
        guard copyfile_state_get(state, UInt32(COPYFILE_STATE_XATTRNAME), &name) == 0, let name,
              finderTagAttributes.contains(String(cString: name)) else { return COPYFILE_CONTINUE }
        return COPYFILE_SKIP
    }

    private func withPreparedPDF<T>(_ source: URL, run: (Int32, stat) throws -> T) throws -> T {
        let input = open(source.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard input >= 0 else { throw CatalogueWriter.Failure.io(operation: "open working PDF", code: errno) }
        defer { close(input) }
        var before = stat()
        guard fstat(input, &before) == 0, (before.st_mode & S_IFMT) == S_IFREG else {
            throw Failure.changed(source.lastPathComponent)
        }
        let result = try run(input, before)
        var after = stat()
        guard fstat(input, &after) == 0, Directory.FileVersion(before) == Directory.FileVersion(after) else {
            throw Failure.changed(source.lastPathComponent)
        }
        return result
    }

    private func finish(_ journal: Journal, stamp: Directory.FileVersion, journalName: String,
                        in scope: Scope, verifyPreservation: ((Int32) throws -> Void)?) throws -> Receipt {
        let paths = scope.paths
        var (pdf, companion) = try inspect(journal, in: scope)
        if let verifyPreservation {
            try validate([pdf, companion], journal: journalName, stamp: stamp, in: scope)
            try verifyPreservation(scope.parent.descriptor)
        }
        if journalName == scope.pendingJournal {
            if !pdf.isFinal {
                try validate([pdf, companion], journal: journalName, stamp: stamp, in: scope)
                try claimName(pdf.name, to: paths.finalPDF, in: scope)
                try writer.sync(scope.parent.descriptor, operation: "flush filed PDF name")
                try boundary(.pdfPublished)
                (pdf, companion) = try inspect(journal, in: scope)
            }
            if !companion.isFinal {
                try validate([pdf, companion], journal: journalName, stamp: stamp, in: scope)
                try claimName(companion.name, to: paths.finalCompanion, in: scope)
                try writer.sync(scope.parent.descriptor, operation: "flush filed companion name")
                try boundary(.companionPublished)
                (pdf, companion) = try inspect(journal, in: scope)
            }
        }
        guard pdf.isFinal, companion.isFinal else { throw Failure.journalInvalid }
        let pair = [pdf, companion]
        try boundary(.verified)
        try validate(pair, journal: journalName, stamp: stamp, in: scope)
        if journalName == scope.pendingJournal {
            try claimName(journalName, to: scope.completedJournal, in: scope)
            try boundary(.receiptRenamed)
        }
        try writer.sync(scope.parent.descriptor, operation: "flush filing receipt")
        // The rename can change ctime. Re-open the receipt and confirm it is the original journal.
        let (receipt, receiptStamp) = try readJournal(scope.completedJournal, in: scope)
        guard receiptStamp.identity == stamp.identity,
              receipt.pdf.digest == journal.pdf.digest,
              receipt.pdf.identity.matchesAcrossRemount(journal.pdf.identity),
              receipt.companion.digest == journal.companion.digest,
              receipt.companion.identity.matchesAcrossRemount(journal.companion.identity),
              receipt.requiresPreservation == journal.requiresPreservation else { throw Failure.journalInvalid }
        try validate(pair, journal: scope.completedJournal, stamp: receiptStamp, in: scope)
        return Receipt(operationID: scope.operationID, pdfRelativePath: paths.pdfRelativePath,
                       companionRelativePath: paths.companionRelativePath)
    }

    private func inspect(_ journal: Journal, in scope: Scope) throws -> (Located, Located) {
        let paths = scope.paths
        let pdf = try locate(journal.pdf, pending: paths.pendingPDF, final: paths.finalPDF, in: scope)
        let companion = try locate(journal.companion, pending: paths.pendingCompanion, final: paths.finalCompanion, in: scope)
        let record = try reader.directory.withFile(companion.name, in: scope.parent, artifact: .companion) { entry in
            let record = try CatalogueReader.record(in: entry)
            guard fileVersion(entry.info, in: scope) == companion.version,
                  Self.digest(record.originalJSON) == journal.companion.digest else { throw Failure.changed(companion.name) }
            return record
        }
        let checked = try verifiedPDF(pdf.name, record: record, in: scope)
        guard checked.version == pdf.version, checked.member.digest == journal.pdf.digest,
              checked.member.identity.matchesAcrossRemount(journal.pdf.identity) else { throw Failure.changed(pdf.name) }
        return (pdf, companion)
    }

    private func locate(_ member: Member, pending: String, final: String, in scope: Scope) throws -> Located {
        let pendingVersion = try version(pending, in: scope)
        if let finalVersion = try version(final, in: scope) {
            guard finalVersion.identity.matchesAcrossRemount(member.identity) else { throw Failure.occupied(final) }
            guard pendingVersion == nil else { throw Failure.occupied(pending) }
            return Located(name: final, version: finalVersion, otherName: pending, isFinal: true)
        }
        guard let pendingVersion else { throw Failure.missing(pending) }
        guard pendingVersion.identity.matchesAcrossRemount(member.identity) else { throw Failure.changed(pending) }
        return Located(name: pending, version: pendingVersion, otherName: final, isFinal: false)
    }

    private func verifiedPDF(_ name: String, record: CatalogueRecord, flush: Bool = false, in scope: Scope)
        throws -> (member: Member, version: Directory.FileVersion) {
        try reader.withProvenPDF(name, in: scope.parent, at: scope.occurrence) { entry, proof in
            _ = try CatalogueAssociation.pair(record, at: scope.occurrence, verifiedBy: proof)
            // The PDF proof callback may have consumed the descriptor.
            let digest = try Self.pdfDigest(entry.descriptor)
            if flush { try writer.sync(entry.descriptor, operation: "flush pending PDF") }
            return (Member(identity: identity(of: entry), digest: digest), fileVersion(entry.info, in: scope))
        }
    }

    static func pdfDigest(_ descriptor: Int32) throws -> Data {
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        try file.seek(toOffset: 0)
        var digest = SHA256()
        while let bytes = try file.read(upToCount: 1024 * 1024), !bytes.isEmpty {
            digest.update(data: bytes)
        }
        return Data(digest.finalize())
    }

    private func validate(_ pair: [Located], journal: String, stamp: Directory.FileVersion, in scope: Scope) throws {
        try reader.validateScope(root: scope.root, parent: scope.parent)
        let other = journal == scope.pendingJournal ? scope.completedJournal : scope.pendingJournal
        guard try version(journal, in: scope) == stamp, try version(other, in: scope) == nil else {
            throw Failure.journalInvalid
        }
        for member in pair {
            guard try version(member.name, in: scope) == member.version else { throw Failure.changed(member.name) }
            guard try version(member.otherName, in: scope) == nil else { throw Failure.occupied(member.otherName) }
        }
    }

    private func readJournal(_ name: String, in scope: Scope) throws -> (Journal, Directory.FileVersion) {
        try reader.directory.withFile(name, in: scope.parent, artifact: .companion) { entry in
            let maximumBytes = 16 * 1024
            let file = FileHandle(fileDescriptor: entry.descriptor, closeOnDealloc: false)
            guard entry.info.st_size <= maximumBytes, let bytes = try file.read(upToCount: maximumBytes + 1),
                  let journal = try? JSONDecoder().decode(Journal.self, from: bytes),
                  journal.pdf.digest.count == 32, journal.companion.digest.count == 32 else {
                throw Failure.journalInvalid
            }
            guard journal.operationID == scope.operationID, journal.paths.matches(scope.paths),
                  journal.rootInstanceID == scope.occurrence.rootInstanceID,
                  journal.root.matchesAcrossRemount(identity(of: scope.root)),
                  journal.parent.matchesAcrossRemount(identity(of: scope.parent)) else {
                throw Failure.operationMismatch
            }
            try writer.sync(entry.descriptor, operation: "flush filing journal bytes")
            return (journal, fileVersion(entry.info, in: scope))
        }
    }

    /// A failed write can leave an unclaimed sibling, so retry never mistakes partial bytes for staging.
    private func stageJSON(_ data: Data, as name: String, in scope: Scope) throws {
        try reader.validateScope(root: scope.root, parent: scope.parent)
        let temporary = ".archivesuite-pair-stage-" + UUID().uuidString.lowercased()
        let descriptor = try writer.createExclusive(temporary, in: scope.parent)
        defer { close(descriptor) }
        try beforeStagingWrite(name, data, descriptor)
        try writer.write(data, to: descriptor)
        try writer.sync(descriptor, operation: "flush \(name)")
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_size == data.count else { throw Failure.changed(temporary) }
        try reader.validateScope(root: scope.root, parent: scope.parent)
        guard try version(temporary, in: scope) == fileVersion(info, in: scope) else { throw Failure.changed(temporary) }
        try claimName(temporary, to: name, in: scope)
    }

    private func version(_ name: String, in scope: Scope) throws -> Directory.FileVersion? {
        var info = stat()
        if fstatat(scope.parent.descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 {
            return fileVersion(info, in: scope)
        }
        let code = errno
        if code == ENOENT { return nil }
        throw CatalogueWriter.Failure.io(operation: "inspect \(name)", code: code)
    }

    private func identity(of entry: Directory.Entry) -> Directory.Identity {
        .init(entry.info, descriptor: entry.descriptor)
    }

    private func fileVersion(_ info: stat, in scope: Scope) -> Directory.FileVersion {
        .init(info, volumeUUID: Directory.Identity.volumeUUID(for: scope.parent.descriptor) ?? Data())
    }

    private func claimName(_ source: String, to target: String, in scope: Scope) throws {
        let parent = scope.parent.descriptor
        guard renameatx_np(parent, source, parent, target, UInt32(RENAME_EXCL)) == 0 else {
            throw CatalogueWriter.Failure.io(operation: "file \(target)", code: errno)
        }
    }

    private static func digest(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }
}
