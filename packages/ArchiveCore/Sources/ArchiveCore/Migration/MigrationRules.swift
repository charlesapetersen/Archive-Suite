import Foundation

enum MigrationRules {
    typealias Observation = MigrationManifest.Observation
    typealias Value = MigrationManifest.Value
    typealias Fact = MigrationManifest.Fact

    static func apply(_ spec: MigrationSpec, fields: [String: [Observation]], patterns: [MigrationPattern?],
                      specSHA: String, entry: inout MigrationManifest.Entry) {
        var conflicted: Set<String> = []
        for (rule, pattern) in zip(spec.fieldRules, patterns) {
            let available = (fields[rule.from] ?? []).filter { !(rule.exclude ?? []).contains($0.raw) }
            guard !available.isEmpty else { continue }
            let value: Value?
            let evidence: [Observation]
            if rule.operation == .tags {
                let parsed = tags(available, field: rule.to, entry: &entry)
                value = parsed?.0
                evidence = parsed?.1 ?? []
            } else {
                (value, evidence) = transform(available, rule: rule, pattern: pattern, entry: &entry)
            }
            guard let value, !evidence.isEmpty else { continue }
            let fact = Fact(value: value, origin: "imported", rule: rule.id, specSHA256: specSHA, evidence: evidence)
            let filable = MigrationSpec.fileFields.contains(rule.to)
            if conflicted.contains(rule.to) { continue }
            if let previous = filable ? entry.fileFields[rule.to] : entry.documentFields[rule.to] {
                entry.warn("field-conflict", "\(rule.to) has overlapping rules \(previous.rule) and \(rule.id).")
                conflicted.insert(rule.to)
                entry.documentFields[rule.to] = nil
                entry.fileFields[rule.to] = nil
                continue
            }
            if filable { entry.fileFields[rule.to] = fact }
            else { entry.documentFields[rule.to] = fact }
        }
        // A fact removed due to conflicting rules does not consume its inputs.
        var consumed = Set((Array(entry.documentFields.values) + Array(entry.fileFields.values)).flatMap(\.evidence))
        if spec.unmappedPolicy?.finderTags == "subjects", !conflicted.contains("subjects") {
            let remainder = (fields["finder-tags"] ?? []).filter { !consumed.contains($0) }
            if !remainder.isEmpty {
                if entry.documentFields["subjects"] != nil {
                    entry.warn("field-conflict", "The Finder tag fallback overlaps an explicit subjects rule.")
                } else {
                    entry.documentFields["subjects"] = Fact(value: .list(unique(remainder.map(\.raw))), origin: "imported",
                        rule: "policy-finder-subjects", specSHA256: specSHA, evidence: remainder)
                    consumed.formUnion(remainder)
                }
            }
        }
        for key in fields.keys.sorted() where key == "finder-tags" || key == "finder-colour" ||
            key.hasPrefix("metadata:") || key.hasPrefix("xmp-sidecar:") || key.hasPrefix("sidecar:") {
            entry.unmapped.append(contentsOf: (fields[key] ?? []).filter { !consumed.contains($0) })
        }
    }

    static func containers(_ spec: MigrationSpec, folderParts: [String], patterns: [MigrationPattern?],
                           specSHA: String, entry: inout MigrationManifest.Entry) {
        var conflicted: Set<String> = []
        for (rule, pattern) in zip(spec.folderRules, patterns) {
            guard folderParts.indices.contains(rule.depth - 1), let field = MigrationSpec.containerField(rule.field) else { continue }
            let key = field.rawValue
            let raw = folderParts[rule.depth - 1]
            let value = pattern == nil ? raw : pattern?.value(raw)
            guard let value, !conflicted.contains(key) else { continue }
            if let previous = entry.containers[key] {
                entry.warn("container-conflict", "\(rule.field) has overlapping rules \(previous.rule) and \(rule.id).")
                entry.containers[key] = nil
                conflicted.insert(key)
                continue
            }
            let source = folderParts.prefix(rule.depth).joined(separator: "/")
            entry.containers[key] = .init(value: .text(value), origin: "imported", rule: rule.id,
                specSHA256: specSHA, evidence: [.init(source: source, key: "folder \(rule.depth)", raw: raw)])
        }
    }

    private static func transform(_ available: [Observation], rule: MigrationSpec.FieldRule, pattern: MigrationPattern?,
                                  entry: inout MigrationManifest.Entry) -> (Value?, [Observation]) {
        var values: [String] = []
        var evidence: [Observation] = []
        for observation in available {
            let raw = observation.raw
            let parts: [String]
            switch rule.operation {
            case .regex: parts = pattern?.value(raw).map { [$0] } ?? []
            case .map, .colour: parts = rule.map?[raw].map { [$0] } ?? []
            case .split:
                parts = raw.components(separatedBy: rule.split ?? "").map {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines)
                }.filter { !$0.isEmpty }
            default: parts = [raw]
            }
            let nonEmpty = parts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if !nonEmpty.isEmpty {
                evidence.append(observation)
                values.append(contentsOf: nonEmpty)
            }
        }
        let candidates = unique(values)
        guard !candidates.isEmpty else { return (nil, []) }
        if MigrationSpec.listFields.contains(rule.to) { return (.list(candidates), evidence) }
        guard candidates.count == 1, let value = candidates.first else {
            let code = MigrationSpec.dateFields.contains(rule.to) ? "date-ambiguous" : rule.to == "itemType" ? "type-conflict" : "field-conflict"
            entry.warn(code, "\(rule.id) produced multiple values for \(rule.to).")
            return (nil, [])
        }
        if MigrationSpec.dateFields.contains(rule.to) {
            let date = parseDate(value, parser: rule.operation)
            guard let date else {
                entry.warn("date-incomplete", "\(rule.id) could not parse \(value).")
                return (nil, [])
            }
            return (.date(.init(date: date, uncertain: false)), evidence)
        }
        guard let typed = typed(value, field: rule.to) else {
            entry.warn("field-value-invalid", "\(rule.id) produced \(value) for \(rule.to).")
            return (nil, [])
        }
        return (typed, evidence)
    }

    private static func parseDate(_ text: String, parser: MigrationSpec.Parser) -> ArchiveDate? {
        let date = ArchiveDate.parse(wireValue: text)
        switch parser {
        case .year: return date?.precision == .year ? date : nil
        case .month:
            if date?.precision == .month { return date }
            let parts = text.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 2, let month = DocumentTags.parseMonth(String(parts[0])),
                  let year = ArchiveDate.parse(wireValue: String(parts[1])), year.precision == .year else { return nil }
            return ArchiveDate(year: year.year, month: month.number)
        default: return date
        }
    }

    private static func typed(_ value: String, field: String) -> Value? {
        switch field {
        case "readState": return ["read", "unread"].contains(value) ? .text(value) : nil
        case "itemType": return ["box", "folder"].contains(value) ? .text(value) : nil
        case "colour":
            return FinderLabel.allCases.contains { $0.tokenName.lowercased() == value } ? .text(value) : nil
        case "quality":
            return ["1", "2", "3"].contains(value) ? Int(value).map(Value.rating) : nil
        default:
            if MigrationSpec.flagFields.contains(field) {
                switch value {
                case "true": return .flag(true)
                case "false": return .flag(false)
                default: return nil
                }
            }
            return .text(value)
        }
    }

    private static func tags(_ observations: [Observation], field: String,
                             entry: inout MigrationManifest.Entry) -> (Value, [Observation])? {
        let tags = DocumentTags.parse(raw: unique(observations.map(\.raw)), labelNumber: nil)
        var signals: [String] = []
        let value: Value
        switch field {
        case "documentDate":
            if tags.dateAmbiguities.contains(where: { $0.facet != .sentWith }) {
                entry.warn("date-ambiguous", "Competing Finder date tags.")
                return nil
            }
            let date = tags.year.flatMap { ArchiveDate(year: $0, month: tags.month?.number, day: tags.day) }
                ?? (tags.year == nil ? tags.decade.flatMap(ArchiveDate.init(decade:)) : nil)
            let partial = tags.month != nil && tags.year == nil || tags.day != nil && tags.month == nil
            guard let date, !partial else {
                if tags.year != nil || tags.month != nil || tags.day != nil || tags.dateUncertain {
                    entry.warn("date-incomplete", "Incomplete or invalid Finder date tags.")
                }
                return nil
            }
            signals = [tags.yearToken, tags.monthToken, tags.dayToken, tags.decadeToken].compactMap { $0 }
            signals += observations.map(\.raw).filter { $0.caseInsensitiveCompare("Date Uncertain") == .orderedSame }
            value = .date(.init(date: date, uncertain: tags.dateUncertain))
        case "sentWith":
            if tags.sentWithIsAmbiguous {
                entry.warn("date-ambiguous", "Competing Finder Sent With tags.")
                return nil
            }
            guard let date = tags.sentWith else {
                if tags.sentWithUncertain { entry.warn("date-incomplete", "Finder Sent With uncertainty has no date.") }
                return nil
            }
            signals = [tags.sentWithToken].compactMap { $0 }
            signals += observations.map(\.raw).filter { $0.caseInsensitiveCompare(SentWithTag.uncertainToken) == .orderedSame }
            value = .date(.init(date: date, uncertain: tags.sentWithUncertain))
        case "itemType":
            signals = observations.map(\.raw).filter { ItemType(token: $0) != nil }
            if Set(signals.compactMap { ItemType(token: $0)?.rawValue }).count > 1 {
                entry.warn("type-conflict", "Finder tags include both Box and Folder.")
                return nil
            }
            guard let type = tags.itemType else { return nil }
            value = .text(type.rawValue.lowercased())
        case "quality":
            signals = observations.map(\.raw).filter { DocumentTags.parseQuality($0) != nil }
            if Set(signals.compactMap(DocumentTags.parseQuality)).count > 1 {
                entry.warn("quality-conflict", "Competing Finder quality tags.")
                return nil
            }
            guard let quality = tags.quality else { return nil }
            value = .rating(quality)
        case "readState":
            signals = observations.map(\.raw).filter { ["read", "unread"].contains($0.lowercased()) }
            if Set(signals.map { $0.lowercased() }).count > 1 {
                entry.warn("field-conflict", "Finder tags include both Read and Unread.")
                return nil
            }
            guard let state = tags.readState else { return nil }
            value = .text(state.rawValue.lowercased())
        case "subjects":
            signals = tags.subjects
            value = .list(unique(signals))
        case "ocrPoor":
            guard tags.hasPoorOCR else { return nil }
            signals = observations.map(\.raw).filter { $0.caseInsensitiveCompare(DocumentTags.poorOCRTag) == .orderedSame }
            value = .flag(true)
        default:
            return nil
        }
        return (value, observations.filter { signals.contains($0.raw) })
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen: Set<Data> = []
        return values.filter { seen.insert(Data($0.utf8)).inserted }
    }
}
