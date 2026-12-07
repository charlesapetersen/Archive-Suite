import Darwin
import Foundation

/// The only writer for inventory and dry run. An open, locked directory anchors all state I/O.
public final class MigrationSession {
    static let inventoryName = "inventory.json"
    static let specName = "migration-spec.json"
    static let manifestName = "migration-manifest.json"
    private static let disclosureName = "llm-disclosure-state.json"
    private static let payloadName = "llm-payload.json"
    private static let previewName = "llm-disclosure-preview.md"
    private static let rationaleName = "mapping-rationale.md"
    private static let proposalName = "migration-proposal.json"
    private static let spendLedgerName = "llm-spend-ledger.json"

    private struct SpendLedger: Codable {
        var totalUSD: Decimal
    }

    private struct DisclosureState: Codable {
        let inventorySHA256: String
        let payloadSHA256: String
        let route: String
        let tier: Int
        let redactions: Int
        var used: Bool
    }

    private let path: String
    private let descriptor: Int32

    public init(_ path: String) throws {
        let (canonical, descriptor) = try MigrationFiles.reader.withoutDownload { try Self.openState(path) }
        self.path = canonical
        self.descriptor = descriptor
    }

    private static func openState(_ path: String) throws -> (String, Int32) {
        guard let resolved = realpath(path, nil) else {
            throw MigrationError.invalid("Create a separate state directory with mkdir -m 700 before starting.")
        }
        let canonical = String(cString: resolved)
        free(resolved)
        let descriptor = open(canonical, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw MigrationError.invalid("Cannot open the state directory.") }
        do {
            var info = stat()
            guard fstat(descriptor, &info) == 0, info.st_uid == geteuid(),
                  info.st_mode & 0o077 == 0, info.st_flags & UInt32(SF_DATALESS) == 0 else {
                throw MigrationError.invalid("Choose a locally available state directory owned by you with mode 700.")
            }
            guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
                throw MigrationError.invalid("Another migration command holds this state directory.")
            }
        } catch {
            close(descriptor)
            throw error
        }
        return (canonical, descriptor)
    }

    deinit { close(descriptor) }

    /// Use one worker at a time and open at most one session for a state directory. Keep its
    /// private state directory for as long as an interrupted filing might need to resume.
    public convenience init(stateDirectory: URL) throws {
        guard stateDirectory.isFileURL else { throw MigrationError.invalid("Choose a local state directory.") }
        try self.init(stateDirectory.path)
    }

    public func scan(source: String, originals: String?) throws {
        _ = try scan(source: source, originals: originals, selection: nil)
    }

    /// Inventory the selected roots and register without changing anything in those locations.
    @discardableResult
    public func scan(source: URL, originals: URL? = nil, selection: MigrationSourceSelection,
                     progress: MigrationProgress.Handler? = nil) throws -> MigrationInventory {
        guard source.isFileURL, originals?.isFileURL != false else {
            throw MigrationError.invalid("Choose local source and originals directories.")
        }
        return try scan(source: source.path, originals: originals?.path, selection: selection, progress: progress)
    }

    private func scan(source: String, originals: String?, selection: MigrationSourceSelection?,
                      progress: MigrationProgress.Handler? = nil) throws -> MigrationInventory {
        try requireOpenReview()
        try MigrationArtifacts.validateState(path, source: source, originals: originals)
        let value = try MigrationInventory.scan(source: source, originals: originals, selection: selection, progress: progress)
        try validate(value)
        if let prior = try read(Self.inventoryName, optional: true) {
            let old = try MigrationArtifacts.decodeInventory(prior)
            guard old.primary == value.primary, old.originals == value.originals else {
                throw MigrationError.invalid("This state directory is for a different source. Create a new state directory.")
            }
        }
        let artifacts = try MigrationArtifacts.inventory(value)
        try Task.checkCancellation()
        try publish([("inventory-report.md", artifacts.report), (Self.inventoryName, artifacts.json)], inventory: value)
        return value
    }

    public func inventory() throws -> MigrationInventory {
        try validated(required(Self.inventoryName))
    }

    public func offlineStarter(imageMode: String?) throws {
        let snapshot = try validated(required(Self.inventoryName))
        let mapping = try MigrationSpec.starter(snapshot, imageMode: imageMode)
        try publish([("migration-starter.json", mapping)], inventory: snapshot)
    }

    public struct Disclosure: Sendable {
        public let preview: Data
        public let payload: Data
        public let sha256: String
        public let maximumUSD: Decimal
    }

    @discardableResult
    public func prepareDisclosure(route: MappingRoute, tier: Int, paths: [String], rows: [MigrationDisclosure.RowSelection],
                           excerpts: [String], redactions: [String]) throws -> Disclosure {
        let inventory = try required(Self.inventoryName)
        let snapshot = try validated(inventory)
        let projection = try MigrationDisclosure.prepare(snapshot, tier: tier, paths: paths, rows: rows,
                                                          excerpts: excerpts, redactions: redactions)
        let payload = try route.requestBody(data: projection.json, approvalID: UUID())
        let record = DisclosureState(inventorySHA256: MappingProposer.digest(inventory),
                                     payloadSHA256: MappingProposer.digest(payload), route: route.name,
                                     tier: tier, redactions: projection.redactions, used: false)
        let preview = route.preview(payload: payload, tier: tier, redactions: projection.redactions)
        try publish([(Self.previewName, preview),
                     (Self.payloadName, payload), (Self.disclosureName, try JSONEncoder().encode(record))],
                    inventory: snapshot)
        return .init(preview: preview, payload: payload, sha256: record.payloadSHA256, maximumUSD: route.maximumUSD)
    }

    @discardableResult
    public func propose(route: MappingRoute, confirmation: String, cap: String,
                        credential: () -> String? = { nil },
                        progress: MigrationProgress.Handler? = nil) async throws -> MigrationSpec {
        try MigrationProgress.report(progress, .mapping, 0, 1)
        let approval = try MigrationFiles.reader.withoutDownload {
            var record = try JSONDecoder().decode(DisclosureState.self, from: required(Self.disclosureName))
            let payload = try required(Self.payloadName, limit: 48 * 1024)
            let preview = try required(Self.previewName, limit: 64 * 1024)
            let inventory = try required(Self.inventoryName)
            guard !record.used, record.route == route.name,
                  record.inventorySHA256 == MappingProposer.digest(inventory),
                  confirmation == record.payloadSHA256, confirmation == MappingProposer.digest(payload),
                  preview == route.preview(payload: payload, tier: record.tier, redactions: record.redactions) else {
                throw MigrationError.invalid("The disclosure, route or inventory changed, or approval was used. Prepare and inspect a fresh preview.")
            }
            let priorSpend: Decimal
            if let ledgerData = try? required(Self.spendLedgerName, limit: 4096),
               let ledger = try? JSONDecoder().decode(SpendLedger.self, from: ledgerData),
               ledger.totalUSD >= 0 {
                priorSpend = ledger.totalUSD
            } else {
                priorSpend = 0
            }
            let snapshot = try validated(inventory)
            // Refuse an unsafe output before spending or disclosing anything.
            _ = try inspect(Self.proposalName)
            _ = try inspect(Self.rationaleName)
            let key = try route.authorize(cap: cap, priorSpendUSD: priorSpend, credential: credential)
            record.used = true
            let updatedLedger = SpendLedger(totalUSD: priorSpend + route.maximumUSD)
            try publish([
                (Self.disclosureName, try JSONEncoder().encode(record)),
                (Self.spendLedgerName, try JSONEncoder().encode(updatedLedger)),
            ], inventory: snapshot)
            return (payload: payload, key: key, snapshot: snapshot)
        }

        let reply = try await MappingProposer.send(route: route, payload: approval.payload, key: approval.key)
        try Task.checkCancellation()
        return try MigrationFiles.reader.withoutDownload {
            let mapping = try reply.mapping()
            let proposed: Data
            do { proposed = try MigrationDisclosure.bindProposal(mapping, to: approval.snapshot) }
            catch { throw MigrationError.invalid("The response did not satisfy the migration mapping rules. No proposal was saved.") }
            let rationale = try MigrationDisclosure.rationale(proposed)
            let usage = reply.usage.map { "Reported tokens: \($0.prompt_tokens) input, \($0.completion_tokens) output." }
                ?? "The server did not report token usage."
            let summary = """
                # Migration mapping proposal

                Route: \(route.name)
                Disclosure SHA-256: \(confirmation)
                \(usage)

                Inspect the suggestions and edit migration-proposal.json before running a dry run.

                \(rationale)
                """
            try publish([(Self.rationaleName, Data(summary.utf8)), (Self.proposalName, proposed)],
                        inventory: approval.snapshot)
            try MigrationProgress.report(progress, .mapping, 1, 1)
            return try MigrationSpec.decode(proposed)
        }
    }

    public func dryRun(_ mappingPath: String) throws {
        try requireOpenReview()
        let inventory = try required(Self.inventoryName)
        let mapping = try Self.readOutside(mappingPath, limit: 4 * 1024 * 1024)
        _ = try preview(inventory: inventory, mapping: mapping, progress: nil)
    }

    /// Generate a review and freeze its exact inventory and mapping in private state.
    public func preview(mapping: MigrationSpec, progress: MigrationProgress.Handler? = nil) throws -> MigrationArtifacts.Review {
        try requireOpenReview()
        return try preview(inventory: required(Self.inventoryName), mapping: MigrationFiles.json(mapping), progress: progress)
    }

    private func preview(inventory: Data, mapping: Data, progress: MigrationProgress.Handler?) throws -> MigrationArtifacts.Review {
        let snapshot = try validated(inventory)
        let result = try MigrationArtifacts.dryRun(inventory: inventory, mapping: mapping, progress: progress)
        try Task.checkCancellation()
        try publishReview(result, snapshot: snapshot, mapping: mapping)
        return result
    }

    @discardableResult
    public func review() throws -> MigrationArtifacts.Review {
        let (inventory, mapping, manifest, snapshot) = try inputs()
        let result = try MigrationArtifacts.review(inventory: inventory, mapping: mapping, manifest: manifest)
        try publishReview(result, snapshot: snapshot)
        return result
    }

    /// Applies edits only to the exact preview the user reviewed.
    public func apply(decisions: [String: MigrationManifest.Decision], notes: [String: String] = [:],
                      to preview: MigrationArtifacts.Review) throws -> MigrationArtifacts.Review {
        try requireOpenReview()
        let (inventory, mapping, manifest, snapshot) = try inputs()
        let answers = MigrationArtifacts.ReviewAnswers(schemaVersion: 1, manifestSHA256: MigrationFiles.digest(preview.manifest),
                                                       decisions: decisions, notes: notes)
        let result = try MigrationArtifacts.apply(inventory: inventory, mapping: mapping, manifest: manifest,
                                                   decisions: MigrationFiles.json(answers))
        try Task.checkCancellation()
        try publishReview(result, snapshot: snapshot)
        return result
    }

    public func decide(action: String, reasons: [String]) throws {
        try requireOpenReview()
        let (inventory, mapping, manifest, snapshot) = try inputs()
        let result = try MigrationArtifacts.decide(inventory: inventory, mapping: mapping, manifest: manifest,
                                                   action: action, reasons: reasons)
        try publishReview(result, snapshot: snapshot)
    }

    public func apply(_ answersPath: String) throws {
        try requireOpenReview()
        let (inventory, mapping, manifest, snapshot) = try inputs()
        let answers = try Self.readOutside(answersPath, limit: 32 * 1024 * 1024)
        let result = try MigrationArtifacts.apply(inventory: inventory, mapping: mapping, manifest: manifest, decisions: answers)
        try publishReview(result, snapshot: snapshot)
    }

    public struct InterruptedFiling: Sendable {
        public let destination: URL
        public let source: URL
        public let originals: URL?
        public let metadata: URL?
        public let imageMode: MigrationSpec.ImageMode?
        public let review: MigrationArtifacts.Review
    }

    /// Read only the ledger for discovery. A Wizard filing job publishes its receipt after verification.
    public func interruptedFilingDestination() throws -> URL? {
        try interruptedFilingLedger().map { URL(fileURLWithPath: $0.destinationPath, isDirectory: true) }
    }

    /// Reopen the frozen review without republishing it. Filing must match the exact saved manifest bytes.
    public func interruptedFiling() throws -> InterruptedFiling? {
        guard let ledger = try interruptedFilingLedger() else { return nil }
        let (inventory, mapping, manifest, snapshot) = try inputs()
        try ledger.requireManifest(digest: MigrationFiles.digest(manifest))
        let rendered = try MigrationArtifacts.review(inventory: inventory, mapping: mapping, manifest: manifest)
        return InterruptedFiling(
            destination: URL(fileURLWithPath: ledger.destinationPath, isDirectory: true),
            source: URL(fileURLWithPath: snapshot.primary, isDirectory: true),
            originals: snapshot.originals.map { URL(fileURLWithPath: $0, isDirectory: true) },
            metadata: snapshot.presetMetadata.map { URL(fileURLWithPath: $0.path) },
            imageMode: try MigrationSpec.decode(mapping).pairing?.imageGrouping?.importMode,
            review: .init(manifest: manifest, plan: rendered.plan, report: rendered.report, sheet: rendered.sheet)
        )
    }

    private func interruptedFilingLedger() throws -> MigrationImport.Ledger? {
        guard try inspect(MigrationImport.receiptName) == nil,
              let data = try read(MigrationImport.ledgerName, optional: true, limit: 64 * 1024) else { return nil }
        return try MigrationImport.Ledger.decode(data)
    }

    /// File, verify, and produce the full receipt. Retry with the same state and destination after cancellation
    /// or failure. Returned intake folders contain only groups verified against the approved review.
    public func fileApproved(_ review: MigrationArtifacts.Review, to destination: URL, progress: MigrationProgress.Handler? = nil,
                             preparePDF: (Data, CataloguePDFIdentity) throws -> Data) throws -> MigrationImport.Result {
        guard destination.isFileURL else { throw MigrationError.invalid("Choose a local derived archive.") }
        return try MigrationFiles.reader.withoutDownload {
            try executeImport(.complete, destination: destination.path, expectedManifest: review.manifest,
                              progress: progress, preparePDF: preparePDF)
        }
    }

    @discardableResult
    public func runImport(_ command: MigrationImport.Command, destination: String,
                          progress: MigrationProgress.Handler? = nil,
                          preparePDF: (Data, CataloguePDFIdentity) throws -> Data) throws -> MigrationImport.Result {
        try MigrationFiles.reader.withoutDownload {
            try executeImport(command, destination: destination, progress: progress, preparePDF: preparePDF)
        }
    }

    private func executeImport(_ command: MigrationImport.Command, destination: String, expectedManifest: Data? = nil,
                               progress: MigrationProgress.Handler?,
                               preparePDF: (Data, CataloguePDFIdentity) throws -> Data) throws -> MigrationImport.Result {
        let (inventory, mapping, manifest, snapshot) = try inputs()
        if let expectedManifest, manifest != expectedManifest {
            throw MigrationError.invalid("The approved review changed. Open the current review before filing.")
        }
        let state = MigrationImport.State(path: path, read: { try self.read($0, optional: true) },
            save: { try self.publish([($0, $1)], inventory: snapshot) },
            removePrepared: { name in
                try self.validate(snapshot)
                if try self.inspect(name) != nil {
                    guard unlinkat(self.descriptor, name, 0) == 0, fsync(self.descriptor) == 0 else {
                        throw MigrationError.invalid("Cannot retire the prepared working PDF.")
                    }
                }
            })
        // Replace any earlier positive report before checking mutable roots again.
        let verifyName = "verify-report.md"
        try publish([(verifyName, Data("# Migration verification\n\nVerification is pending.\n".utf8))], inventory: snapshot)
        let result: MigrationImport.Result
        do {
            result = try MigrationImport.run(command, inventory: inventory, mapping: mapping, manifest: manifest,
                                             destination: destination, state: state,
                                             disclosureSHA256: command.writesContainers ? confirmedDisclosureSHA() : nil,
                                             progress: progress, preparePDF: preparePDF)
        } catch {
            try? publish([(verifyName, Data("# Migration verification\n\nVerification failed. See the command output.\n".utf8))],
                         inventory: snapshot)
            throw error
        }
        var files = [(verifyName, result.verification)]
        if let receipt = result.receipt { files.append((MigrationImport.receiptName, receipt)) }
        try publish(files, inventory: snapshot)
        return result
    }

    private func confirmedDisclosureSHA() throws -> String? {
        guard let recorded = try read(Self.disclosureName, optional: true, limit: 4096),
              let state = try? JSONDecoder().decode(DisclosureState.self, from: recorded), state.used,
              let payload = try read(Self.payloadName, optional: true, limit: 48 * 1024),
              MappingProposer.digest(payload) == state.payloadSHA256 else { return nil }
        return state.payloadSHA256
    }

    private func requireOpenReview() throws {
        guard try inspect(MigrationImport.ledgerName) == nil else {
            throw MigrationError.invalid("Filing has begun. Start a new state and derived archive to change the inventory or review.")
        }
    }

    private func inputs() throws -> (Data, Data, Data, MigrationInventory) {
        let inventory = try required(Self.inventoryName)
        let snapshot = try validated(inventory)
        return (inventory, try required(Self.specName), try required(Self.manifestName), snapshot)
    }

    private func validated(_ inventory: Data) throws -> MigrationInventory {
        let snapshot = try MigrationArtifacts.decodeInventory(inventory)
        try validate(snapshot)
        return snapshot
    }

    private func validate(_ inventory: MigrationInventory) throws {
        try MigrationArtifacts.validateState(path, source: inventory.primary, originals: inventory.originals, requireSource: false)
        if let metadata = inventory.presetMetadata {
            try MigrationFiles.requirePathDisjoint([path, metadata.path])
        }
        var held = stat()
        var current = stat()
        guard fstat(descriptor, &held) == 0, lstat(path, &current) == 0,
              held.st_dev == current.st_dev, held.st_ino == current.st_ino,
              held.st_uid == geteuid(), held.st_mode & 0o077 == 0 else {
            throw MigrationError.invalid("The state directory changed during this command.")
        }
    }

    private func publishReview(_ result: MigrationArtifacts.Review, snapshot: MigrationInventory, mapping: Data? = nil) throws {
        var files = [("dry-run-report.md", result.report), ("review-sheet.html", result.sheet)]
        if let mapping { files.append((Self.specName, mapping)) }
        files.append((Self.manifestName, result.manifest))
        try publish(files, inventory: snapshot)
    }

    private func inspect(_ name: String) throws -> stat? {
        var info = stat()
        if fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT { return nil }
            throw MigrationError.invalid("Cannot inspect state file \(name).")
        }
        guard Self.regular(info), info.st_uid == geteuid() else {
            throw MigrationError.invalid("State file \(name) must be a regular file you own with one hard link.")
        }
        return info
    }

    private func read(_ name: String, optional: Bool = false, limit: Int = 512 * 1024 * 1024) throws -> Data? {
        guard let before = try inspect(name) else {
            if optional { return nil }
            throw MigrationError.invalid("Missing \(name). Run the preceding migration command first.")
        }
        let file = openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard file >= 0 else { throw MigrationError.invalid("Cannot open state file \(name).") }
        defer { close(file) }
        let bytes = try Self.readFile(file, before: before, name: name, limit: limit)
        guard let after = try inspect(name), Self.sameVersion(before, after) else {
            throw MigrationError.invalid("State file \(name) changed while it was read.")
        }
        return bytes
    }

    private func required(_ name: String, limit: Int = 512 * 1024 * 1024) throws -> Data {
        guard let data = try read(name, limit: limit) else { throw MigrationError.invalid("Missing \(name).") }
        return data
    }

    private static func readOutside(_ path: String, limit: Int) throws -> Data {
        var info = stat()
        guard lstat(path, &info) == 0, regular(info) else { throw MigrationError.invalid("Input must be a locally available regular file: \(path)") }
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { throw MigrationError.invalid("Cannot open \(path).") }
        defer { close(descriptor) }
        return try readFile(descriptor, before: info, name: path, limit: limit)
    }

    private static func readFile(_ file: Int32, before: stat, name: String, limit: Int) throws -> Data {
        var opened = stat()
        guard fstat(file, &opened) == 0, regular(opened), sameVersion(before, opened),
              opened.st_size >= 0, opened.st_size <= limit else {
            throw MigrationError.invalid("Input changed or exceeds the file size limit: \(name)")
        }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: false)
        var bytes = Data()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            guard chunk.count <= limit - bytes.count else { throw MigrationError.invalid("Input exceeds the file size limit: \(name)") }
            bytes.append(chunk)
        }
        var after = stat()
        guard fstat(file, &after) == 0, sameVersion(before, after), bytes.count == after.st_size else {
            throw MigrationError.invalid("Input changed while it was read: \(name)")
        }
        return bytes
    }

    private static func regular(_ info: stat) -> Bool {
        info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1 && info.st_flags & UInt32(SF_DATALESS) == 0
    }

    private static func sameVersion(_ lhs: stat, _ rhs: stat) -> Bool {
        lhs.st_dev == rhs.st_dev && lhs.st_ino == rhs.st_ino && lhs.st_size == rhs.st_size &&
            lhs.st_mode == rhs.st_mode && lhs.st_flags == rhs.st_flags && lhs.st_nlink == rhs.st_nlink &&
            lhs.st_ctimespec.tv_sec == rhs.st_ctimespec.tv_sec && lhs.st_ctimespec.tv_nsec == rhs.st_ctimespec.tv_nsec &&
            lhs.st_mtimespec.tv_sec == rhs.st_mtimespec.tv_sec && lhs.st_mtimespec.tv_nsec == rhs.st_mtimespec.tv_nsec
    }

    private func publish(_ outputs: [(String, Data)], inventory: MigrationInventory) throws {
        try validate(inventory)
        for (name, data) in outputs {
            _ = try inspect(name)
            guard data.count <= 512 * 1024 * 1024 else {
                throw MigrationError.invalid("Output exceeds the state file size limit: \(name)")
            }
        }
        var staged: [(String, String)] = []
        defer {
            for (temporary, _) in staged { _ = unlinkat(descriptor, temporary, 0) }
        }
        for (name, data) in outputs {
            let temporary = ".migration-" + UUID().uuidString
            let file = openat(descriptor, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard file >= 0 else { throw MigrationError.invalid("Cannot stage \(name).") }
            staged.append((temporary, name))
            defer { close(file) }
            try FileHandle(fileDescriptor: file, closeOnDealloc: false).write(contentsOf: data)
            guard fsync(file) == 0 else { throw MigrationError.invalid("Cannot sync \(name).") }
        }
        // Write the inventory or manifest last. Any interrupted sheet or spec update fails the digest checks.
        for (temporary, name) in staged {
            try validate(inventory)
            _ = try inspect(name)
            guard renameat(descriptor, temporary, descriptor, name) == 0 else {
                throw MigrationError.invalid("Cannot publish \(name).")
            }
        }
        guard fsync(descriptor) == 0 else { throw MigrationError.invalid("Cannot flush the state directory.") }
    }
}
