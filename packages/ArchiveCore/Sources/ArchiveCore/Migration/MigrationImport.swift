import Darwin
import Foundation

/// Executes a frozen review into one derived archive, without model access.
public enum MigrationImport {
    public enum Command { case apply, verify, containers }

    public struct Result {
        public let verification: Data
        public let receipt: Data?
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

    private struct Ledger: Codable {
        let schemaVersion: Int
        let manifestSHA256: String
        let destinationPath: String
        let destinationIdentity: CatalogueReadDirectory.Identity
        let rootInstanceID: UUID
        /// Recorded before the first container record is written, so `verify` checks an interrupted run.
        var containersStarted: Bool?
    }

    public static let ledgerName = "migration-ledger.json"

    public static func run(_ command: Command, inventory: Data, mapping: Data, manifest: Data, destination: String,
                           state: State, disclosureSHA256: String? = nil,
                           preparePDF: (Data, CataloguePDFIdentity) throws -> Data) throws -> Result {
        try MigrationFiles.reader.withoutDownload {
            let source = try MigrationArtifacts.decodeInventory(inventory)
            let approved = try MigrationArtifacts.checkedManifest(inventory: inventory, mapping: mapping, manifest: manifest)
            let accepted = approved.entries.filter { $0.decision == .accept }
            guard !accepted.isEmpty else { throw MigrationError.invalid("Accept at least one item in the current review first.") }
            let pairs = accepted.filter { $0.mode != MigrationSpec.ImageMode.stage.rawValue }
            let staging = accepted.filter { $0.mode == MigrationSpec.ImageMode.stage.rawValue }
            try MigrationArtifacts.validateState(state.path, source: source.primary, originals: source.originals)
            try source.requireUnchangedSources()

            let digest = MigrationFiles.digest(manifest)
            let prior = try state.read(ledgerName).map { try JSONDecoder().decode(Ledger.self, from: $0) }
            if let prior, prior.schemaVersion != 1 || prior.manifestSHA256 != digest {
                throw MigrationError.invalid("The review changed after filing began. Start a new migration state and derived archive.")
            }
            if command != .apply, prior == nil { throw MigrationError.invalid("Run import before verification or containers.") }
            let output = try MigrationDestination(destination, state: state.path, inventory: source,
                                                  create: command == .apply && prior == nil)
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

            if command == .apply {
                for entry in pairs {
                    try Task.checkCancellation()
                    // Each entry's source, prepared PDF and checks are released before the next entry.
                    try autoreleasepool {
                        let (inputs, kept, pages) = try pairInputs(entry)
                        try file(entry, inputs: inputs, kept: kept, pages: pages, state: state, output: output,
                                 filer: filer, rootID: ledger.rootInstanceID, preparePDF: preparePDF)
                    }
                }
            }
            for entry in staging {
                try Task.checkCancellation()
                try autoreleasepool {
                    try MigrationIntake.run(entry, inputs: primary(entry), output: output,
                                            reviewSHA256: digest, apply: command == .apply)
                }
            }
            let snapshot = try output.withDirectory { _ in reader.discover() }
            let wanted = Set(pairs.compactMap(\.target).map { Data($0.utf8) })
            guard snapshot.inventory.isComplete, snapshot.rootIdentity == output.identity,
                  Set(snapshot.inventory.relativePDFPaths.map({ Data($0.utf8) })) == wanted else {
                throw MigrationError.invalid("The derived archive PDF paths differ from the accepted review.")
            }
            for entry in pairs {
                try Task.checkCancellation()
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
            var containerCount: Int?
            if try command == .containers || ledger.containersStarted == true || state.read(receiptName) != nil {
                containerCount = try MigrationContainers.check(pairs, output: output, apply: command == .containers) {
                    guard ledger.containersStarted != true else { return }
                    ledger.containersStarted = true
                    try state.save(ledgerName, MigrationFiles.json(ledger))
                }
            }
            if command != .verify { try source.requireUnchangedSources() }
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
            let receipt = command == .containers ? MigrationReports.receipt(
                approved, reviewSHA256: digest, disclosureSHA256: disclosureSHA256, pdfs: pairs.count,
                intake: staging.count, containers: containerCount ?? 0) : nil
            return Result(verification: Data(report.utf8), receipt: receipt.map { Data($0.utf8) })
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
