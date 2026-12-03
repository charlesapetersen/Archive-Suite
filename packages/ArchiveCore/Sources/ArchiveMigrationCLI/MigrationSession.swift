import ArchiveCore
import Darwin
import Foundation
import VisionOCRKit

/// The only writer for inventory and dry run. An open, locked directory anchors all state I/O.
final class MigrationSession {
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

    init(_ path: String) throws {
        guard let resolved = realpath(path, nil) else {
            throw MigrationCLIError("Create a separate state directory with mkdir -m 700 before starting.")
        }
        let canonical = String(cString: resolved)
        free(resolved)
        let descriptor = open(canonical, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw MigrationCLIError("Cannot open the state directory.") }
        do {
            var info = stat()
            guard fstat(descriptor, &info) == 0, info.st_uid == geteuid(),
                  info.st_mode & 0o077 == 0, info.st_flags & UInt32(SF_DATALESS) == 0 else {
                throw MigrationCLIError("Choose a locally available state directory owned by you with mode 700.")
            }
            guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
                throw MigrationCLIError("Another migration command holds this state directory.")
            }
        } catch {
            close(descriptor)
            throw error
        }
        self.path = canonical
        self.descriptor = descriptor
    }

    deinit { close(descriptor) }

    func scan(source: String, originals: String?) throws {
        try requireOpenReview()
        try MigrationArtifacts.validateState(path, source: source, originals: originals)
        let value = try MigrationInventory.scan(source: source, originals: originals)
        if let prior = try read(Self.inventoryName, optional: true) {
            let old = try MigrationArtifacts.decodeInventory(prior)
            guard old.primary == value.primary, old.originals == value.originals else {
                throw MigrationCLIError("This state directory is for a different source. Create a new state directory.")
            }
        }
        let artifacts = try MigrationArtifacts.inventory(value)
        try publish([("inventory-report.md", artifacts.report), (Self.inventoryName, artifacts.json)], inventory: value)
    }

    func offlineStarter(imageMode: String?) throws {
        let snapshot = try validated(required(Self.inventoryName))
        let mapping = try MigrationSpec.starter(snapshot, imageMode: imageMode)
        try publish([("migration-starter.json", mapping)], inventory: snapshot)
    }

    func prepareDisclosure(route: MappingRoute, tier: Int, paths: [String], rows: [MigrationDisclosure.RowSelection],
                           excerpts: [String], redactions: [String]) throws {
        let inventory = try required(Self.inventoryName)
        let snapshot = try validated(inventory)
        let projection = try MigrationDisclosure.prepare(snapshot, tier: tier, paths: paths, rows: rows,
                                                          excerpts: excerpts, redactions: redactions)
        let payload = try route.requestBody(data: projection.json, approvalID: UUID())
        let record = DisclosureState(inventorySHA256: MappingProposer.digest(inventory),
                                     payloadSHA256: MappingProposer.digest(payload), route: route.name,
                                     tier: tier, redactions: projection.redactions, used: false)
        try publish([(Self.previewName, route.preview(payload: payload, tier: tier, redactions: projection.redactions)),
                     (Self.payloadName, payload), (Self.disclosureName, try JSONEncoder().encode(record))],
                    inventory: snapshot)
    }

    func propose(route: MappingRoute, confirmation: String, cap: String) async throws {
        let approval = try withoutDownloads {
            var record = try JSONDecoder().decode(DisclosureState.self, from: required(Self.disclosureName))
            let payload = try required(Self.payloadName, limit: 48 * 1024)
            let preview = try required(Self.previewName, limit: 64 * 1024)
            let inventory = try required(Self.inventoryName)
            guard !record.used, record.route == route.name,
                  record.inventorySHA256 == MappingProposer.digest(inventory),
                  confirmation == record.payloadSHA256, confirmation == MappingProposer.digest(payload),
                  preview == route.preview(payload: payload, tier: record.tier, redactions: record.redactions) else {
                throw MigrationCLIError("The disclosure, route or inventory changed, or approval was used. Prepare and inspect a fresh preview.")
            }
            let priorSpend: Decimal
            if let ledgerData = try? required(Self.spendLedgerName, limit: 4096),
               let ledger = try? JSONDecoder().decode(SpendLedger.self, from: ledgerData),
               ledger.totalUSD >= 0 {
                priorSpend = ledger.totalUSD
            } else {
                priorSpend = 0
            }
            let key = try route.authorize(cap: cap, priorSpendUSD: priorSpend, environment: ProcessInfo.processInfo.environment)
            let snapshot = try validated(inventory)
            // Refuse an unsafe output before spending or disclosing anything.
            _ = try inspect(Self.proposalName)
            _ = try inspect(Self.rationaleName)
            record.used = true
            let updatedLedger = SpendLedger(totalUSD: priorSpend + route.maximumUSD)
            try publish([
                (Self.disclosureName, try JSONEncoder().encode(record)),
                (Self.spendLedgerName, try JSONEncoder().encode(updatedLedger)),
            ], inventory: snapshot)
            return (payload: payload, key: key, snapshot: snapshot)
        }

        let reply = try await MappingProposer.send(route: route, payload: approval.payload, key: approval.key)
        try withoutDownloads {
            let mapping = try reply.mapping()
            let proposed: Data
            do { proposed = try MigrationDisclosure.bindProposal(mapping, to: approval.snapshot) }
            catch { throw MigrationCLIError("The response did not satisfy the migration mapping rules. No proposal was saved.") }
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
        }
    }

    func dryRun(_ mappingPath: String) throws {
        try requireOpenReview()
        let inventory = try required(Self.inventoryName)
        let mapping = try Self.readOutside(mappingPath, limit: 4 * 1024 * 1024)
        let snapshot = try validated(inventory)
        let result = try MigrationArtifacts.dryRun(inventory: inventory, mapping: mapping)
        try publishReview(result, snapshot: snapshot, mapping: mapping)
    }

    func review() throws {
        let (inventory, mapping, manifest, snapshot) = try inputs()
        try publishReview(MigrationArtifacts.review(inventory: inventory, mapping: mapping, manifest: manifest), snapshot: snapshot)
    }

    func decide(action: String, reasons: [String]) throws {
        try requireOpenReview()
        let (inventory, mapping, manifest, snapshot) = try inputs()
        let result = try MigrationArtifacts.decide(inventory: inventory, mapping: mapping, manifest: manifest,
                                                   action: action, reasons: reasons)
        try publishReview(result, snapshot: snapshot)
    }

    func apply(_ answersPath: String) throws {
        try requireOpenReview()
        let (inventory, mapping, manifest, snapshot) = try inputs()
        let answers = try Self.readOutside(answersPath, limit: 32 * 1024 * 1024)
        let result = try MigrationArtifacts.apply(inventory: inventory, mapping: mapping, manifest: manifest, decisions: answers)
        try publishReview(result, snapshot: snapshot)
    }

    func runImport(_ command: MigrationImport.Command, destination: String) throws {
        let (inventory, mapping, manifest, snapshot) = try inputs()
        let state = MigrationImport.State(path: path, read: { try self.read($0, optional: true) },
            save: { try self.publish([($0, $1)], inventory: snapshot) },
            removePrepared: { name in
                try self.validate(snapshot)
                if try self.inspect(name) != nil {
                    guard unlinkat(self.descriptor, name, 0) == 0, fsync(self.descriptor) == 0 else {
                        throw MigrationCLIError("Cannot retire the prepared working PDF.")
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
                                             disclosureSHA256: command == .containers ? confirmedDisclosureSHA() : nil,
                                             preparePDF: Self.prepareReadingPDF)
        } catch {
            try? publish([(verifyName, Data("# Migration verification\n\nVerification failed. See the command output.\n".utf8))],
                         inventory: snapshot)
            throw error
        }
        var files = [(verifyName, result.verification)]
        if let receipt = result.receipt { files.append((MigrationImport.receiptName, receipt)) }
        try publish(files, inventory: snapshot)
    }

    private func confirmedDisclosureSHA() throws -> String? {
        guard let recorded = try read(Self.disclosureName, optional: true, limit: 4096),
              let state = try? JSONDecoder().decode(DisclosureState.self, from: recorded), state.used,
              let payload = try read(Self.payloadName, optional: true, limit: 48 * 1024),
              MappingProposer.digest(payload) == state.payloadSHA256 else { return nil }
        return state.payloadSHA256
    }

    private static func prepareReadingPDF(_ bytes: Data, identity: CataloguePDFIdentity) throws -> Data {
        guard let qpdf = CompressedPage.qpdf else { throw MigrationCLIError("Install qpdf to prepare a reading PDF.") }
        var budget: PDFChildBudget?
        let prepared = try CataloguePDFCopy.addingIdentity(to: bytes, identity: identity) { arguments, pages in
            let active = budget ?? PDFChildBudget(seconds: PDFChildBudget.secondsPerPage * Double(pages))
            budget = active
            let process = Process()
            process.executableURL = qpdf
            process.arguments = arguments
            let (stdout, stderr) = try active.capture(process)
            guard process.terminationReason == .exit, process.terminationStatus == 0 else {
                let details = String(decoding: stderr.prefix(300), as: UTF8.self)
                throw MigrationCLIError("qpdf could not copy the PDF (exit \(process.terminationStatus)). \(details)")
            }
            return stdout
        }
        try budget?.check()
        return prepared
    }

    private func requireOpenReview() throws {
        guard try inspect(MigrationImport.ledgerName) == nil else {
            throw MigrationCLIError("Filing has begun. Start a new state and derived archive to change the inventory or review.")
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
        var held = stat()
        var current = stat()
        guard fstat(descriptor, &held) == 0, lstat(path, &current) == 0,
              held.st_dev == current.st_dev, held.st_ino == current.st_ino,
              held.st_uid == geteuid(), held.st_mode & 0o077 == 0 else {
            throw MigrationCLIError("The state directory changed during this command.")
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
            throw MigrationCLIError("Cannot inspect state file \(name).")
        }
        guard Self.regular(info), info.st_uid == geteuid() else {
            throw MigrationCLIError("State file \(name) must be a regular file you own with one hard link.")
        }
        return info
    }

    private func read(_ name: String, optional: Bool = false, limit: Int = 512 * 1024 * 1024) throws -> Data? {
        guard let before = try inspect(name) else {
            if optional { return nil }
            throw MigrationCLIError("Missing \(name). Run the preceding migration command first.")
        }
        let file = openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard file >= 0 else { throw MigrationCLIError("Cannot open state file \(name).") }
        defer { close(file) }
        let bytes = try Self.readFile(file, before: before, name: name, limit: limit)
        guard let after = try inspect(name), Self.sameVersion(before, after) else {
            throw MigrationCLIError("State file \(name) changed while it was read.")
        }
        return bytes
    }

    private func required(_ name: String, limit: Int = 512 * 1024 * 1024) throws -> Data {
        guard let data = try read(name, limit: limit) else { throw MigrationCLIError("Missing \(name).") }
        return data
    }

    private static func readOutside(_ path: String, limit: Int) throws -> Data {
        var info = stat()
        guard lstat(path, &info) == 0, regular(info) else { throw MigrationCLIError("Input must be a locally available regular file: \(path)") }
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { throw MigrationCLIError("Cannot open \(path).") }
        defer { close(descriptor) }
        return try readFile(descriptor, before: info, name: path, limit: limit)
    }

    private static func readFile(_ file: Int32, before: stat, name: String, limit: Int) throws -> Data {
        var opened = stat()
        guard fstat(file, &opened) == 0, regular(opened), sameVersion(before, opened),
              opened.st_size >= 0, opened.st_size <= limit else {
            throw MigrationCLIError("Input changed or exceeds the file size limit: \(name)")
        }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: false)
        var bytes = Data()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            guard chunk.count <= limit - bytes.count else { throw MigrationCLIError("Input exceeds the file size limit: \(name)") }
            bytes.append(chunk)
        }
        var after = stat()
        guard fstat(file, &after) == 0, sameVersion(before, after), bytes.count == after.st_size else {
            throw MigrationCLIError("Input changed while it was read: \(name)")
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
                throw MigrationCLIError("Output exceeds the state file size limit: \(name)")
            }
        }
        var staged: [(String, String)] = []
        defer {
            for (temporary, _) in staged { _ = unlinkat(descriptor, temporary, 0) }
        }
        for (name, data) in outputs {
            let temporary = ".migration-" + UUID().uuidString
            let file = openat(descriptor, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard file >= 0 else { throw MigrationCLIError("Cannot stage \(name).") }
            staged.append((temporary, name))
            defer { close(file) }
            try FileHandle(fileDescriptor: file, closeOnDealloc: false).write(contentsOf: data)
            guard fsync(file) == 0 else { throw MigrationCLIError("Cannot sync \(name).") }
        }
        // Write the inventory or manifest last. Any interrupted sheet or spec update fails the digest checks.
        for (temporary, name) in staged {
            try validate(inventory)
            _ = try inspect(name)
            guard renameat(descriptor, temporary, descriptor, name) == 0 else {
                throw MigrationCLIError("Cannot publish \(name).")
            }
        }
        guard fsync(descriptor) == 0 else { throw MigrationCLIError("Cannot flush the state directory.") }
    }
}

struct MigrationCLIError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
