import Foundation

enum MigrationReports {
    struct Coverage {
        let rule: MigrationManifest.RuleSummary
        var count = 0
        var examples: [String] = []
    }

    static func counts(_ manifest: MigrationManifest) -> [String: Int] {
        var result: [String: Int] = [:]
        for entry in manifest.entries {
            for code in Set(entry.issues.map(\.code)) { result[code, default: 0] += 1 }
        }
        return result
    }

    static func coverage(_ manifest: MigrationManifest) -> [Coverage] {
        var counts = Dictionary(uniqueKeysWithValues: manifest.rules.map { ($0.id, Coverage(rule: $0)) })
        for entry in manifest.entries {
            let facts = facts(entry)
            var seen: Set<String> = []
            for (field, fact) in facts where seen.insert(fact.rule).inserted {
                guard var match = counts[fact.rule] else { continue }
                match.count += 1
                if match.examples.count < 3 {
                    let evidence = fact.evidence.map(\.raw).joined(separator: " · ")
                    match.examples.append("\(evidence) → \(field) = \(fact.value.display)")
                }
                counts[fact.rule] = match
            }
        }
        return manifest.rules.compactMap { counts[$0.id] }
    }

    static func facts(_ entry: MigrationManifest.Entry) -> [(String, MigrationManifest.Fact)] {
        [("Document", entry.documentFields), ("File", entry.fileFields), ("Container", entry.containers)].flatMap { group, fields in
            fields.keys.sorted().compactMap { key in fields[key].map { ("\(group) / \(key)", $0) } }
        }
    }

    static func inventory(_ value: MigrationInventory) -> String {
        var lines = ["# Repository inventory", "", "Keep this report and its JSON on this Mac. They contain private source metadata.",
                     "", "| Format | Files | Bytes |", "| --- | ---: | ---: |"]
        for (format, stats) in value.formats.sorted(by: { $0.key < $1.key }) {
            lines.append("| \(md(format.isEmpty ? "No extension" : format)) | \(stats.count) | \(stats.bytes) |")
        }
        lines += ["", "## Directory depth", ""]
        for (depth, count) in value.directoryDepths.sorted(by: { $0.key < $1.key }) { lines.append("- \(depth) levels · \(count) folders") }
        lines += ["", "## Folder name shapes", ""]
        for (shape, count) in value.folderShapes.sorted(by: { $0.key < $1.key }) { lines.append("- \(md(shape)) · \(count)") }
        lines += ["", "## Filename shapes", ""]
        for (shape, count) in value.filenameTemplates.sorted(by: { $0.key < $1.key }) { lines.append("- \(md(shape)) · \(count)") }
        lines += ["", "## Metadata exports", ""]
        for table in value.tables {
            lines += ["### \(md(table.path))", "", "\(table.rows.count) rows", "",
                      "| Column | Filled | Distinct | Candidate joins | Common values |", "| --- | ---: | ---: | --- | --- |"]
            for (column, profile) in table.profiles.sorted(by: { $0.key < $1.key }) {
                lines.append("| \(md(column)) | \(profile.filled)/\(table.rows.count) | \(profile.distinct) | " +
                             "\(md(counted(profile.candidateJoins))) | \(md(counted(profile.commonValues))) |")
            }
            lines.append("")
        }
        lines += ["## Image-only groups", ""]
        for (folder, paths) in value.imageFolders.sorted(by: { $0.key < $1.key }) {
            lines.append("- \(md(folder.isEmpty ? "(source root)" : folder)) · \(paths.count) photos")
        }
        if !value.mixedImageFolders.isEmpty {
            lines += ["", "## Images beside PDFs", "",
                      value.preset == nil
                          ? "These images share a folder with a PDF, so they are not grouped into a document. " +
                            "The review lists each folder; move the images to their own folder to import them."
                          : "The review marks these images so you can check whether they are separate material before accepting.", ""]
            for (folder, paths) in value.mixedImageFolders.sorted(by: { $0.key < $1.key }) {
                lines.append("- \(md(folder.isEmpty ? "(source root)" : folder)) · \(paths.count) photos")
            }
        }
        if value.originals != nil {
            lines += ["", "## Original image candidates", ""]
            let originals = value.files.filter { $0.root == "originals" && MigrationInventory.images.contains($0.format) }
            let documents = value.files.filter { $0.root == "primary" && $0.format == "pdf" && !$0.isDirectory }
            for tier in [MigrationSpec.PairingTier.mirrored, .stem] {
                let matches = Dictionary(grouping: originals, by: { MigrationDryRun.originalKey($0.path, tier: tier) })
                let counts = documents.map { matches[MigrationDryRun.originalKey($0.path, tier: tier)]?.count ?? 0 }
                lines.append("- \(tier.rawValue) · \(counts.filter { $0 == 1 }.count) unique candidates · " +
                             "\(counts.filter { $0 > 1 }.count) ambiguous · \(counts.filter { $0 == 0 }.count) missing")
            }
        }
        lines += ["", "## Read issues", ""]
        for file in value.files {
            for issue in [file.issue, file.metadataIssue].compactMap({ $0 }) {
                lines.append("- \(md(file.root + "/" + file.path)) · \(issue)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func dryRun(_ manifest: MigrationManifest, inventory: MigrationInventory) -> String {
        let issues = counts(manifest)
        var lines = ["# Migration dry run", "",
                     "\(manifest.entries.count) items · \(manifest.entries.filter { $0.decision == .accept }.count) accepted · " +
                     "\(manifest.entries.filter { $0.decision == .skip }.count) skipped", "",
                     "Inventory SHA-256 \(manifest.inventorySHA256)", "", "Mapping SHA-256 \(manifest.specSHA256)",
                     "", "## Review reasons", ""]
        for (code, count) in issues.sorted(by: { $0.key < $1.key }) { lines.append("- \(code) · \(count)") }
        lines += ["", "## Rule coverage", "", "| Rule | Items | Examples |", "| --- | ---: | --- |"]
        for row in coverage(manifest) {
            lines.append("| \(md(row.rule.id + " · " + row.rule.instruction)) | \(row.count) | \(row.examples.map(md).joined(separator: " / ")) |")
        }
        lines += ["", "## Unused columns and rows", ""]
        for (table, columns) in manifest.unusedColumns.sorted(by: { $0.key < $1.key }) {
            lines.append("- \(md(table)) · \(columns.map(md).joined(separator: ", "))")
        }
        for orphan in manifest.orphans { lines.append("- \(md(describe(orphan)))") }
        lines += ["", "## Source issues", ""]
        for issue in manifest.inventoryIssues { lines.append("- \(md(issue.detail)) · \(issue.code)") }
        lines += ["", "## Unassigned file metadata", ""]
        for value in unassignedMetadata(manifest, inventory: inventory) { lines.append("- \(md(describe(value)))") }
        lines += ["", "## Proposed items", ""]
        for entry in manifest.entries {
            lines += ["### \(md(label(entry)))", "", "\(entry.decision.rawValue) · \(entry.mode) · \(md(entry.target ?? "No output path"))", ""]
            for issue in entry.issues { lines.append("- \(issue.code) · \(md(issue.detail))") }
            for (field, fact) in facts(entry) { lines.append("- \(md(field)) · \(md(fact.value.display)) (\(md(fact.rule)))") }
            for observation in entry.unmapped { lines.append("- Unmapped · \(md(describe(observation)))") }
            if let note = entry.note { lines.append("- Note · \(md(note))") }
            lines.append("")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func receipt(_ manifest: MigrationManifest, reviewSHA256: String, disclosureSHA256: String?,
                        pdfs: Int, intake: Int, containers: Int) -> String {
        let skipped = manifest.entries.filter { $0.decision == .skip }
        let pending = manifest.entries.filter { $0.decision == .review }
        let beside = manifest.entries.filter { entry in
            entry.decision != .accept && entry.issues.contains { $0.code == "images-beside-pdfs" }
        }
        var lines = [
            "# Migration receipt", "",
            "Verified at \(Date().ISO8601Format())", "",
            "- \(pdfs) catalogue PDF pairs and \(intake) Processor intake groups",
            "- \(containers) container files",
            "- \(skipped.count) skipped and \(pending.count) still waiting for review",
            "- \(beside.count) image folders beside PDFs not imported (\(beside.reduce(0) { $0 + $1.sourcePaths.count }) images)",
            "- Inventory SHA-256 `\(manifest.inventorySHA256)`",
            "- Mapping SHA-256 `\(manifest.specSHA256)`",
            "- Review SHA-256 `\(reviewSHA256)`",
        ]
        if let disclosureSHA256 {
            lines.append("- Most recent confirmed disclosure payload SHA-256 `\(disclosureSHA256)`")
        } else {
            lines.append("- No confirmed disclosure payload is recorded for this state.")
        }
        lines += ["", "## Approved mapping rules", ""]
        for rule in manifest.rules { lines.append("- \(md(rule.id)) · \(md(rule.instruction))") }
        lines += ["", "## Items left out", ""]
        for entry in skipped + pending {
            let reasons = entry.issues.map(\.code).joined(separator: ", ")
            lines.append("- \(md(label(entry))) · \(entry.decision.rawValue)\(reasons.isEmpty ? "" : " · \(md(reasons))")")
        }
        lines += ["", "Verification passed for the files, original image bytes and container records.",
                  "The source census, available byte digests and recorded metadata match the inventory.", ""]
        return lines.joined(separator: "\n")
    }

    static func unassignedMetadata(_ manifest: MigrationManifest, inventory: MigrationInventory) -> [MigrationManifest.Observation] {
        let assigned = Set(manifest.entries.flatMap(\.sourcePaths))
        let represented = Set(manifest.entries.flatMap { entry in
            entry.unmapped + facts(entry).flatMap { $0.1.evidence }
        })
        return inventory.files.filter { $0.root == "primary" && !assigned.contains($0.path) }.flatMap { file in
            let values = file.metadata.keys.sorted().flatMap { key in
                (file.metadata[key] ?? []).map { MigrationManifest.Observation(source: file.path, key: key, raw: $0) }
            }
            let tags = file.finderTags.map { MigrationManifest.Observation(source: file.path, key: "Finder tag", raw: $0) }
            let colour = file.finderColour.map { [MigrationManifest.Observation(source: file.path, key: "Finder colour", raw: $0)] } ?? []
            return (values + tags + colour).filter { !represented.contains($0) }
        }
    }

    static func label(_ entry: MigrationManifest.Entry) -> String {
        entry.sourceKey.isEmpty ? "Images in source root" : entry.sourceKey
    }

    static func describe(_ value: MigrationManifest.Observation) -> String {
        "\(value.source) · \(value.key) = \(value.raw)"
    }

    private static func counted(_ values: [String: Int]) -> String {
        values.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map { "\($0.key) (\($0.value))" }.joined(separator: ", ")
    }

    private static func md(_ input: String) -> String {
        let characters: Set<Character> = ["&", "<", ">", "|", "`", "*", "_", "\\", "[", "]", "#", "!"]
        let normalized = input.replacingOccurrences(of: "\r\n", with: " ↵ ")
            .replacingOccurrences(of: "\n", with: " ↵ ").replacingOccurrences(of: "\r", with: " ↵ ")
        return normalized.map { character in
            if characters.contains(character), let scalar = character.unicodeScalars.first { return "&#\(scalar.value);" }
            return String(character)
        }.joined()
    }
}
