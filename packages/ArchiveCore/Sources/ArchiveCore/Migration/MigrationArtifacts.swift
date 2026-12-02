import Foundation

/// The local, read-only migration stages. This API constructs bytes, leaving publication to the CLI.
public enum MigrationArtifacts {
    public struct Review {
        public let manifest: Data
        public let report: Data
        public let sheet: Data
    }

    public static func decodeInventory(_ data: Data) throws -> MigrationInventory {
        let inventory = try JSONDecoder().decode(MigrationInventory.self, from: data)
        guard inventory.schemaVersion == 1 else { throw MigrationError.invalid("Unsupported inventory version.") }
        return inventory
    }

    public static func validateState(_ path: String, source: String, originals: String?,
                                     requireSource: Bool = true) throws {
        try MigrationFiles.reader.withoutDownload {
            let state = try MigrationFiles.canonicalDirectory(path)
            let locations = [source, originals].compactMap { $0 }
            if requireSource {
                try MigrationFiles.requireDisjoint([state] + locations.map(MigrationFiles.canonicalDirectory))
            } else {
                // The private inventory contains canonical paths. A detached source remains a
                // valid preview input, while a reattached source is also checked by identity.
                guard locations.allSatisfy({ $0.hasPrefix("/") && !$0.utf8.contains(0) &&
                    URL(fileURLWithPath: $0).standardizedFileURL.path == $0 }) else {
                    throw MigrationError.invalid("The inventory contains a non-canonical source path.")
                }
                try MigrationFiles.requirePathDisjoint([state] + locations)
                let attached = locations.compactMap { try? MigrationFiles.canonicalDirectory($0) }
                try MigrationFiles.requireDisjoint([state] + attached)
            }

            let cloudDrive = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Desktop/Google Drive", isDirectory: true)
            for name in ["Archival Photos", "Archival Photos JPEGS"] {
                let protected = cloudDrive.appendingPathComponent(name, isDirectory: true).path
                if let canonical = try? MigrationFiles.canonicalDirectory(protected) {
                    try MigrationFiles.requireDisjoint([state, canonical])
                } else if state.lowercased() == protected.lowercased() ||
                    state.lowercased().hasPrefix(protected.lowercased() + "/") {
                    throw MigrationError.invalid("Migration state cannot be placed in the protected archive.")
                }
            }
        }
    }

    public static func inventory(_ value: MigrationInventory) throws -> (json: Data, report: Data) {
        (try MigrationFiles.json(value), Data(MigrationReports.inventory(value).utf8))
    }

    public static func dryRun(inventory: Data, mapping: Data) throws -> Review {
        let snapshot = try decodeInventory(inventory)
        let manifest = try MigrationDryRun.run(snapshot, spec: MigrationSpec.decode(mapping),
                                               inventorySHA: MigrationFiles.digest(inventory),
                                               specSHA: MigrationFiles.digest(mapping))
        return try render(manifest, inventory: snapshot)
    }

    public static func review(inventory: Data, mapping: Data, manifest: Data) throws -> Review {
        let current = try checkedManifest(inventory: inventory, mapping: mapping, manifest: manifest)
        return try render(current, inventory: decodeInventory(inventory))
    }

    public static func decide(inventory: Data, mapping: Data, manifest: Data,
                              action: String, reasons: [String]) throws -> Review {
        guard let decision = MigrationManifest.Decision(rawValue: action), !reasons.isEmpty,
              reasons.allSatisfy({ !$0.isEmpty }) else { throw MigrationError.invalid("Invalid decision or empty reason.") }
        var current = try checkedManifest(inventory: inventory, mapping: mapping, manifest: manifest)
        let indexes = current.entries.indices.filter { index in
            (decision == .review ? current.entries[index].decision != .review : current.entries[index].decision == .review)
                && current.entries[index].issues.contains { reasons.contains($0.code) }
        }
        guard !indexes.isEmpty else { throw MigrationError.invalid("No eligible items match those reasons.") }
        for index in indexes { try setDecision(decision, for: &current.entries[index]) }
        return try render(current, inventory: decodeInventory(inventory))
    }

    public static func apply(inventory: Data, mapping: Data, manifest: Data, decisions: Data) throws -> Review {
        try CatalogueJSON.check(decisions, maximumBytes: 32 * 1024 * 1024)
        let bundle = try JSONDecoder().decode(ReviewAnswers.self, from: decisions)
        guard bundle.schemaVersion == 1, bundle.manifestSHA256 == MigrationFiles.digest(manifest) else {
            throw MigrationError.invalid("The answers refer to a different review sheet. Download answers from the current sheet.")
        }
        var current = try checkedManifest(inventory: inventory, mapping: mapping, manifest: manifest)
        let known = Set(current.entries.map(\.id))
        guard Set(bundle.decisions.keys).isSubset(of: known), Set(bundle.notes.keys).isSubset(of: known),
              bundle.notes.values.allSatisfy({ $0.utf8.count <= 16_000 }) else {
            throw MigrationError.invalid("The answers contain unknown items or an oversized note.")
        }
        for index in current.entries.indices {
            let id = current.entries[index].id
            if let decision = bundle.decisions[id] { try setDecision(decision, for: &current.entries[index]) }
            if let note = bundle.notes[id] { current.entries[index].note = note.isEmpty ? nil : note }
        }
        return try render(current, inventory: decodeInventory(inventory))
    }

    private struct ReviewAnswers: Decodable {
        let schemaVersion: Int
        let manifestSHA256: String
        let decisions: [String: MigrationManifest.Decision]
        let notes: [String: String]

        enum CodingKeys: String, CodingKey {
            case schemaVersion, manifestSHA256, decisions
            case notes = "_notes"
        }
    }

    private static func setDecision(_ decision: MigrationManifest.Decision, for entry: inout MigrationManifest.Entry) throws {
        guard decision != .accept || entry.canAccept else {
            throw MigrationError.invalid("Cannot accept \(entry.sourcePaths.first ?? entry.sourceKey) until its blocking issues are resolved.")
        }
        entry.decision = decision
    }

    private static func checkedManifest(inventory: Data, mapping: Data, manifest: Data) throws -> MigrationManifest {
        let snapshot = try decodeInventory(inventory)
        let inventorySHA = MigrationFiles.digest(inventory)
        let specSHA = MigrationFiles.digest(mapping)
        let current = try JSONDecoder().decode(MigrationManifest.self, from: manifest)
        guard current.schemaVersion == 1, current.inventorySHA256 == inventorySHA, current.specSHA256 == specSHA else {
            throw MigrationError.invalid("The inventory or mapping has changed. Run dry-run for a fresh review.")
        }
        // The manifest's editable decisions cannot promote an entry with altered fields, sources or blockers.
        var projection = current
        for index in projection.entries.indices {
            projection.entries[index].decision = .review
            projection.entries[index].note = nil
            if current.entries[index].decision == .accept && !current.entries[index].canAccept {
                throw MigrationError.invalid("The review contains an acceptance with blocking issues.")
            }
        }
        let expected = try MigrationDryRun.run(snapshot, spec: MigrationSpec.decode(mapping),
                                               inventorySHA: inventorySHA, specSHA: specSHA)
        let expectedBytes = try MigrationFiles.json(expected)
        guard try MigrationFiles.json(projection) == expectedBytes else {
            throw MigrationError.invalid("The manifest was edited outside the reviewer. Run dry-run to rebuild it.")
        }
        return current
    }

    private static func render(_ manifest: MigrationManifest, inventory: MigrationInventory) throws -> Review {
        let json = try MigrationFiles.json(manifest)
        let report = MigrationReports.dryRun(manifest, inventory: inventory)
        let sheet = MigrationReviewSheet.html(manifest, inventory: inventory, sha256: MigrationFiles.digest(json))
        return .init(manifest: json, report: Data(report.utf8), sheet: Data(sheet.utf8))
    }
}
