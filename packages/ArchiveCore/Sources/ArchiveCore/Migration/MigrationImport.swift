import Darwin
import Foundation

/// Executes a frozen review into one derived archive, without model access.
public enum MigrationImport {
    public enum Command: Sendable {
        case apply, verify, containers, complete

        var filesCopies: Bool { self == .apply || self == .complete }
        var writesContainers: Bool { self == .containers || self == .complete }
    }

    public struct Result: Sendable {
        public let verification: Data
        public let receipt: Data?
        public let destination: URL
        public let filedPDFs: [URL]
        public let processorIntakeFolders: [URL]
    }

    public static let receiptName = "migration-receipt.md"

    /// The caller holds a private state directory lock throughout the run.
    public struct State {
        let path: String
        let read: (String) throws -> Data?
        let save: (String, Data) throws -> Void
        let removePrepared: (String) throws -> Void

        public init(path: String, read: @escaping (String) throws -> Data?, save: @escaping (String, Data) throws -> Void,
                    removePrepared: @escaping (String) throws -> Void) {
            self.path = path
            self.read = read
            self.save = save
            self.removePrepared = removePrepared
        }
    }

    struct Input {
        let root: String
        let file: MigrationInventory.File

        func withFile<T>(_ run: (CatalogueReadDirectory.Entry) throws -> T) throws -> T {
            guard MigrationFiles.relativePath(file.path), file.sha256 != nil, file.bytes > 0 else {
                throw MigrationError.invalid("Unverified source: \(file.path)")
            }
            let parts = file.path.components(separatedBy: "/")
            return try MigrationFiles.reader.withRoot(URL(fileURLWithPath: root, isDirectory: true)) { directory in
                try MigrationFiles.reader.withParent(parts.dropLast(), in: directory) { parent in
                    try MigrationFiles.reader.withFile(parts[parts.count - 1], in: parent, artifact: .pdf) { source in
                        guard source.info.st_size == file.bytes else { throw changed }
                        return try run(source)
                    }
                }
            }
        }

        var changed: MigrationError { .invalid("The source changed during import: \(file.path)") }

        func bytes() throws -> Data {
            let limit = file.format == "pdf" ? MigrationInventory.pdfLimit : MigrationInventory.metadataLimit
            guard file.bytes <= limit else { throw changed }
            return try withFile { entry in
                let handle = FileHandle(fileDescriptor: entry.descriptor, closeOnDealloc: false)
                var bytes = Data(capacity: Int(file.bytes))
                var reading = true
                while reading {
                    try Task.checkCancellation()
                    try autoreleasepool {
                        guard let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty else {
                            reading = false
                            return
                        }
                        guard Int64(bytes.count + chunk.count) <= file.bytes else { throw changed }
                        bytes.append(chunk)
                    }
                }
                guard bytes.count == file.bytes, MigrationFiles.digest(bytes) == file.sha256 else { throw changed }
                return bytes
            }
        }

        func preservationSource() throws -> PreservationCopy.Source {
            guard let format = PreservationCopy.Format(extension: file.format) else { throw PreservationCopy.Failure.unverified }
            return try withFile { entry in
                let fingerprint = try PreservationCopy.Fingerprint(reading: entry.descriptor)
                guard fingerprint.byteCount == file.bytes, MigrationFiles.hex(fingerprint.sha256) == file.sha256 else {
                    throw changed
                }
                return .init(name: (file.path as NSString).lastPathComponent, format: format, fingerprint: fingerprint)
            }
        }

        func copy(to output: Int32) throws {
            try withFile { input in
                guard fcopyfile(input.descriptor, output, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            }
        }
    }

    struct Ledger: Codable {
        let schemaVersion: Int
        let manifestSHA256: String
        let destinationPath: String
        let destinationIdentity: CatalogueReadDirectory.Identity
        let rootInstanceID: UUID
        /// Recorded before the first container record is written, so `verify` checks an interrupted run.
        var containersStarted: Bool?

        static func decode(_ data: Data) throws -> Self {
            let ledger = try JSONDecoder().decode(Self.self, from: data)
            guard ledger.schemaVersion == 1, ledger.destinationPath.hasPrefix("/"),
                  !ledger.destinationPath.utf8.contains(0) else {
                throw MigrationError.invalid("The migration ledger has an invalid destination or version.")
            }
            return ledger
        }

        func requireManifest(digest: String) throws {
            guard manifestSHA256 == digest else {
                throw MigrationError.invalid("The review changed after filing began. Start a new migration state and derived archive.")
            }
        }
    }

    public static let ledgerName = "migration-ledger.json"

    public static func run(_ command: Command, inventory: Data, mapping: Data, manifest: Data, destination: String,
                           state: State, disclosureSHA256: String? = nil, progress: MigrationProgress.Handler? = nil,
                           preparePDF: (Data, CataloguePDFIdentity) throws -> Data) throws -> Result {
        try MigrationFiles.reader.withoutDownload {
            let source = try MigrationArtifacts.decodeInventory(inventory)
            let approved = try MigrationArtifacts.checkedManifest(inventory: inventory, mapping: mapping, manifest: manifest, progress: progress)
            let accepted = approved.entries.filter { $0.decision == .accept }
            guard !accepted.isEmpty else { throw MigrationError.invalid("Accept at least one item in the current review first.") }
            let pairs = accepted.filter { $0.mode != MigrationSpec.ImageMode.stage.rawValue }
            let staging = accepted.filter { $0.mode == MigrationSpec.ImageMode.stage.rawValue }
            try MigrationArtifacts.validateState(state.path, source: source.primary, originals: source.originals)
            try source.requireUnchangedSources(progress: progress)

            let digest = MigrationFiles.digest(manifest)
            let prior = try state.read(ledgerName).map(Ledger.decode)
            try prior?.requireManifest(digest: digest)
            if !command.filesCopies, prior == nil { throw MigrationError.invalid("Run import before verification or containers.") }
            try Task.checkCancellation()
            let output = try MigrationDestination(destination, state: state.path, inventory: source,
                                                  create: command.filesCopies && prior == nil)
            var ledger = try bind(prior, to: output, digest: digest, state: state)
            let reader = try CatalogueReader(grantedRoot: output.url, rootInstanceID: ledger.rootInstanceID,
                                             mode: .adopted, staysOnRootVolume: true,
                                             identifyPDF: CataloguePDFIdentity.identify)
            guard reader.rootIdentity == output.identity else { throw MigrationError.invalid("The derived archive moved.") }
            let filer = CataloguePairFiler(reader: reader)
            let files = Dictionary(grouping: source.files, by: \.root).mapValues { Dictionary(grouping: $0, by: \.path) }
            func input(_ path: String, root: String) throws -> Input {
                guard let file = files[root]?[path], file.count == 1,
                      let directory = root == "primary" ? source.primary : source.originals else {
                    throw MigrationError.invalid("The approved source path was not inventoried: \(path)")
                }
                return Input(root: directory, file: file[0])
            }
            func primary(_ entry: MigrationManifest.Entry) throws -> [Input] {
                try entry.sourcePaths.map { try input($0, root: "primary") }
            }
            func pairInputs(_ entry: MigrationManifest.Entry) throws -> (primary: [Input], kept: [Input], pages: Int) {
                let files = try primary(entry)
                if entry.mode == MigrationSpec.ImageMode.wrap.rawValue, !files.isEmpty,
                   files.allSatisfy({ $0.file.pages == 1 }) {
                    return (files, files, files.count)
                }
                guard entry.mode == "pdf", files.count == 1, let pages = files[0].file.pages, pages > 0 else {
                    throw MigrationError.invalid("An approved entry has no verified page count.")
                }
                return (files, try entry.originals.map { try input($0, root: "originals") }, pages)
            }

            if command.filesCopies {
                for (index, entry) in pairs.enumerated() {
                    try MigrationProgress.report(progress, .filing, index, pairs.count, path: entry.sourceKey)
                    // Each entry's source, prepared PDF and checks are released before the next entry.
                    try autoreleasepool {
                        let (inputs, kept, pages) = try pairInputs(entry)
                        try file(entry, inputs: inputs, kept: kept, pages: pages, state: state, output: output,
                                 filer: filer, rootID: ledger.rootInstanceID, preparePDF: preparePDF)
                    }
                }
                try MigrationProgress.report(progress, .filing, pairs.count, pairs.count)
            }
            let intakePhase: MigrationProgress.Phase = command.filesCopies ? .staging : .verifying
            for (index, entry) in staging.enumerated() {
                try MigrationProgress.report(progress, intakePhase, index, command.filesCopies ? staging.count : accepted.count, path: entry.sourceKey)
                try autoreleasepool {
                    try MigrationIntake.run(entry, inputs: primary(entry), output: output,
                                            reviewSHA256: digest, apply: command.filesCopies)
                }
            }
            if command.filesCopies { try MigrationProgress.report(progress, .staging, staging.count, staging.count) }
            let snapshot = try output.withDirectory { _ in reader.discover() }
            let wanted = Set(pairs.compactMap(\.target).map { Data($0.utf8) })
            guard snapshot.inventory.isComplete, snapshot.rootIdentity == output.identity,
                  Set(snapshot.inventory.relativePDFPaths.map({ Data($0.utf8) })) == wanted else {
                throw MigrationError.invalid("The derived archive PDF paths differ from the accepted review.")
            }
            for (index, entry) in pairs.enumerated() {
                try MigrationProgress.report(progress, .verifying, staging.count + index, accepted.count, path: entry.sourceKey)
                try autoreleasepool {
                    let (_, kept, pages) = try pairInputs(entry)
                    guard let pair = try frozenPair(entry, state: state) else {
                        throw MigrationError.invalid("The filing ledger is missing an accepted entry.")
                    }
                    let occurrence = try occurrence(for: entry, rootID: ledger.rootInstanceID)
                    let record = try pair.record(for: entry, pageCount: pages)
                    try pair.checkPreservation(kept, against: record)
                    try MigrationPair.verify(record, pdfSHA256: pair.pdfSHA256, preservation: pair.preservation,
                                             reader: reader, occurrence: occurrence, snapshot: snapshot)
                }
            }
            try MigrationProgress.report(progress, .verifying, accepted.count, accepted.count)
            var containerCount: Int?
            if try command.writesContainers || ledger.containersStarted == true || state.read(receiptName) != nil {
                try MigrationProgress.report(progress, .containers)
                containerCount = try MigrationContainers.check(pairs, output: output, apply: command.writesContainers) {
                    guard ledger.containersStarted != true else { return }
                    ledger.containersStarted = true
                    try state.save(ledgerName, MigrationFiles.json(ledger))
                }
            }
            if command != .verify { try source.requireUnchangedSources(progress: progress) }
            try output.withDirectory { _ in }
            var report = """
                # Migration verification

                Verified \(pairs.count) accepted PDF pairs, their recorded Preservation originals and
                \(staging.count) Processor intake groups.
                The source census, available byte digests and recorded metadata match the inventory.
                Review SHA-256 `\(digest)`
                Mapping SHA-256 `\(approved.specSHA256)`

                """
            if let containerCount { report += "\nVerified \(containerCount) container files.\n" }
            let receipt = command.writesContainers ? MigrationReports.receipt(
                approved, reviewSHA256: digest, disclosureSHA256: disclosureSHA256, pdfs: pairs.count,
                intake: staging.count, containers: containerCount ?? 0) : nil
            let intake = MigrationIntake.directory.reduce(output.url) { $0.appendingPathComponent($1, isDirectory: true) }
            return Result(verification: Data(report.utf8), receipt: receipt.map { Data($0.utf8) },
                          destination: output.url,
                          filedPDFs: pairs.compactMap { $0.target.map { output.url.appendingPathComponent($0) } },
                          processorIntakeFolders: staging.compactMap { $0.target.map { intake.appendingPathComponent($0, isDirectory: true) } })
        }
    }

    private static func bind(_ prior: Ledger?, to output: MigrationDestination, digest: String, state: State) throws -> Ledger {
        if let prior {
            guard prior.destinationPath == output.url.path, prior.destinationIdentity == output.identity else {
                throw MigrationError.invalid("The destination does not match the migration ledger.")
            }
            return prior
        }
        let ledger = Ledger(schemaVersion: 1, manifestSHA256: digest, destinationPath: output.url.path,
                            destinationIdentity: output.identity, rootInstanceID: UUID())
        try state.save(ledgerName, MigrationFiles.json(ledger))
        return ledger
    }

    private static func occurrence(for entry: MigrationManifest.Entry, rootID: UUID) throws -> CatalogueAssociation.Occurrence {
        guard let target = entry.target, MigrationFiles.relativePath(target) else {
            throw MigrationError.invalid("The reviewed destination path is unsafe.")
        }
        return .init(rootInstanceID: rootID, relativePath: target)
    }

    private static func pairName(_ entry: MigrationManifest.Entry) -> String { "migration-pair-" + entry.id + ".json" }
    private static func preparedName(_ entry: MigrationManifest.Entry) -> String { "migration-pdf-" + entry.id + ".pdf" }

    private static func frozenPair(_ entry: MigrationManifest.Entry, state: State) throws -> MigrationPair? {
        try state.read(pairName(entry)).map { try JSONDecoder().decode(MigrationPair.self, from: $0) }
    }

    private static func file(_ entry: MigrationManifest.Entry, inputs: [Input], kept: [Input], pages: Int,
                             state: State, output: MigrationDestination, filer: CataloguePairFiler, rootID: UUID,
                             preparePDF: (Data, CataloguePDFIdentity) throws -> Data) throws {
        let occurrence = try occurrence(for: entry, rootID: rootID)
        let prepared = preparedName(entry)
        let pair: MigrationPair
        if let existing = try frozenPair(entry, state: state) {
            pair = existing
        } else {
            let identity = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
            let readingPDF = try entry.mode == "pdf" ? inputs[0].bytes() : MigrationImagePDF.wrap(inputs)
            let bytes = try preparePDF(readingPDF, identity)
            let (record, preservation) = try MigrationPair.makeRecord(for: entry, identity: identity, pageCount: pages, kept: kept)
            try output.withDirectory(Array(occurrence.relativePath.components(separatedBy: "/").dropLast()), create: true) { _ in }
            pair = MigrationPair(operationID: UUID(), destination: try filer.destination(at: occurrence),
                                 companion: record.originalJSON,
                                 pdfSHA256: PreservationCopy.Fingerprint(bytes: bytes).sha256, preservation: preservation)
            try state.save(prepared, bytes)
            try state.save(pairName(entry), MigrationFiles.json(pair))
        }
        let record = try pair.record(for: entry, pageCount: pages)
        try pair.checkPreservation(kept, against: record)
        let working: URL?
        if let bytes = try state.read(prepared) {
            guard PreservationCopy.Fingerprint(bytes: bytes).sha256 == pair.pdfSHA256 else {
                throw MigrationError.invalid("The prepared working PDF changed.")
            }
            working = URL(fileURLWithPath: state.path, isDirectory: true).appendingPathComponent(prepared)
        } else {
            working = nil
        }
        let copy: ((Int32) throws -> Void)? = pair.preservation.map { preservation in
            { parent in
                try PreservationFiler.file(preservation, in: parent, record: record) { index, output in
                    try kept[index].copy(to: output)
                }
            }
        }
        try output.withDirectory { _ in
            _ = try filer.filePair(operationID: pair.operationID, at: occurrence, record: record, preparedPDF: working,
                                   destination: pair.destination, expectedPDFSHA256: pair.pdfSHA256, verifyPreservation: copy)
        }
        if working != nil { try state.removePrepared(prepared) }
    }
}
