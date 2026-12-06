import Foundation

/// Translate approved path facts into the same directory run records used by Reader and Adoption.
enum MigrationContainers {
    /// `beforeWrite` runs once, after every target is checked and before the first record is written.
    static func check(_ entries: [MigrationManifest.Entry], output: MigrationDestination, apply: Bool,
                      beforeWrite: () throws -> Void = {}) throws -> Int {
        var groups: [String: [MigrationManifest.Entry]] = [:]
        var spellings: [String: Data] = [:]
        for entry in entries {
            guard let target = entry.target else { throw MigrationError.invalid("An accepted container assignment has no target.") }
            let directory = (target as NSString).deletingLastPathComponent
            // On a case-insensitive volume two spellings name one folder and would share one record file.
            // They are compared as bytes, since Swift string equality treats NFC and NFD as one.
            let spelling = Data(directory.utf8)
            guard spellings.updateValue(spelling, forKey: MigrationDryRun.destinationKey(directory)) ?? spelling == spelling else {
                throw MigrationError.invalid("Accepted targets spell one folder two ways: \(directory)")
            }
            groups[directory, default: []].append(entry)
        }
        let plans = try groups.keys.sorted().compactMap { directory -> (String, ContainerFile)? in
            let entries = groups[directory] ?? []
            guard entries.contains(where: { !$0.containers.isEmpty }) else { return nil }
            let record = try makeFile(entries)
            try ContainerFileStore.checkSize(record)
            return (directory, record)
        }
        // Check every target before the first write. A retry may find already-published records.
        for (path, record) in plans {
            try use(path, in: output) { _, url in
                _ = try match(record, in: url, allowMissing: apply)
            }
        }
        if apply {
            if !plans.isEmpty { try beforeWrite() }
            for (path, record) in plans {
                try Task.checkCancellation()
                try use(path, in: output) { directory, url in
                    if try !match(record, in: url, allowMissing: true) {
                        try ContainerFileStore.write(record, directory: url, expecting: nil,
                                                     holdingDirectory: directory.descriptor)
                    }
                    _ = try match(record, in: url, allowMissing: false)
                }
            }
        }
        return plans.count
    }

    private static func use<T>(_ path: String, in output: MigrationDestination,
                               _ body: (CatalogueReadDirectory.Entry, URL) throws -> T) throws -> T {
        let components = path.isEmpty ? [] : path.components(separatedBy: "/")
        return try output.withDirectory(components) {
            try body($0, URL(fileURLWithPath: $0.path, isDirectory: true))
        }
    }

    private static func match(_ expected: ContainerFile, in directory: URL, allowMissing: Bool) throws -> Bool {
        switch ContainerFileStore.load(directory: directory) {
        case .missing where allowMissing: return false
        case .loaded(let current, let stamp) where current == expected && !stamp.droppedOnReading: return true
        default:
            throw MigrationError.invalid("Container records differ from the approved migration in \(directory.path).")
        }
    }

    private static func makeFile(_ entries: [MigrationManifest.Entry]) throws -> ContainerFile {
        var items: [(String, [ContainerLevel: ContainerFieldSet])] = []
        for entry in entries {
            guard let target = entry.target else { throw MigrationError.invalid("An accepted container assignment has no target.") }
            items.append(((target as NSString).lastPathComponent, try levels(entry.containers)))
        }
        return makeFile(items)
    }

    static func levels(_ facts: [String: MigrationManifest.Fact]) throws -> [ContainerLevel: ContainerFieldSet] {
        var levels: [ContainerLevel: ContainerFieldSet] = [:]
        for (name, fact) in facts {
            guard let field = ContainerField(rawValue: name), case .text(let value) = fact.value else {
                throw MigrationError.invalid("An approved container assignment is invalid.")
            }
            let level = field.homeLevel ?? .folder
            levels[level, default: ContainerFieldSet()][field] = ContainerValue(value, source: .path, reader: fact.rule)
        }
        return levels
    }

    static func makeFile(_ items: [(String, [ContainerLevel: ContainerFieldSet])]) -> ContainerFile {
        var prior: [ContainerLevel: ContainerFieldSet] = [:]
        var runs: [ContainerRun] = []
        for (name, levels) in items.sorted(by: { ContainerOrder.precedes($0.0, $1.0) }) {
            // A run resets its own level and every deeper run. Re-emit any deeper levels that
            // still apply, and use an empty run to end a value absent from the next assignment.
            if let first = ContainerLevel.allCases.first(where: { prior[$0] != levels[$0] }) {
                runs.append(.init(start: name, level: first, fields: levels[first] ?? ContainerFieldSet()))
                for level in ContainerLevel.allCases where level > first {
                    if let fields = levels[level] { runs.append(.init(start: name, level: level, fields: fields)) }
                }
            }
            prior = levels
        }
        return ContainerFile(runs: runs)
    }
}
