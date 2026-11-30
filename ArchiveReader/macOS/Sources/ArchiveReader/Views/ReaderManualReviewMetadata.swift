import ArchiveCore
import ArchiveCoreUI
import Foundation

@MainActor
enum ReaderManualReviewMetadata {
    private struct Pick: Sendable {
        let source: ManualReviewSource
        let page: ManualReviewDraft.Page
        let fields: ManualReviewDraft.Fields
    }

    private struct Legacy: Sendable {
        let source: ManualReviewSource
        let url: URL
        let identity: FileIdentity
        let wanted: ManualReviewDraft.Fields
        let observed: [String]
        let label: Int?
        let delta: TagDelta
    }

    private struct Adopted: Sendable {
        let source: ManualReviewSource
        let observed: ItemFacts
        let edits: [(ItemFacts.FileFacts, CatalogueEdit)]
    }

    private struct SelectionKey: Hashable {
        let source: CatalogueAssociation.Occurrence
        let page: UUID

        init?(_ facts: ItemFacts) {
            guard let selected = try? facts.file.get(), let page = facts.page else { return nil }
            source = selected.pair.occurrence
            self.page = page.id
        }
    }

    private struct EditKey: Hashable {
        let occurrence: CatalogueAssociation.Occurrence
        let target: CatalogueEdit.Target
    }

    static func prepare(_ draft: ManualReviewDraft, groups: Set<UUID>, root: URL, model: NavigationModel,
                        store: ManualReviewStore, undo: UndoManager?) async throws -> ManualReviewPreview {
        let sources = Dictionary(uniqueKeysWithValues: draft.sources.map { ($0.id, $0) })
        let picks = draft.state.orderedDocuments.filter { groups.contains($0.id) }.flatMap { document in
            draft.state.pages(in: document.id).compactMap { page in
                sources[page.sourceID].map { Pick(source: $0, page: page, fields: document.fields) }
            }
        }
        guard model.rootStore.root == root, model.catalogueReader?.rootInstanceID == draft.rootInstanceID,
              model.library.usesCatalogue == (draft.rootInstanceID != nil) else {
            throw ManualReviewError.unavailableInput("Open this review’s original archive folder and catalogue mode")
        }
        let rootPath = model.rootStore.discoveredPathPrefix
        let main = ReaderArchiveLayout(grantedRoot: root)
        let mode = model.catalogueReader
        let observations = draft.inputObservations ?? [:]
        var notices: [String] = []
        if draft.state.pages.contains(where: {
            switch $0.disposition { case .box, .folder: true; default: false }
        }) {
            notices.append("Use Save Existing Container Labels to preview a change to a filed box or folder range.")
        }
        if picks.contains(where: { $0.fields.entries[.notes] != nil }) {
            notices.append("Notes are kept in the review. Filed catalogue fields do not have a notes field.")
        }
        let previewRevision = draft.revision
        if let mode {
            let values = try await Task.detached(priority: .userInitiated) {
                try prepareAdopted(picks, observations: observations, root: root, reader: mode, layout: main)
            }.value
            let rows = values.results + values.plans.map { plan in
                let edits = plan.edits.map { base, edit in
                    describe(edit) + " in " + base.pair.occurrence.relativePath
                }.joined(separator: ", ")
                return "\(plan.source.relativePath), PDF page \((plan.observed.page?.physicalIndex ?? 0) + 1) — \(edits)"
            }
            return ManualReviewPreview(title: "Save to Existing Catalogue Records", rows: rows, warnings: notices) {
                guard try store.open(draft.id).revision == previewRevision,
                      model.rootStore.root == root, model.catalogueReader?.rootInstanceID == mode.rootInstanceID else {
                    throw ManualReviewError.staleDraft
                }
                return try await commitAdopted(values.plans, prior: values.results, root: root,
                                               rootPath: rootPath, model: model)
            }
        }

        if picks.contains(where: { $0.page.rotation != 0 }) {
            notices.append("Draft rotations can be exported with a reviewed copy.")
        }
        let plan = try await Task.detached(priority: .userInitiated) {
            let values = try prepareLegacy(picks, observations: observations, root: root, layout: main)
            let items = try ReaderManualReviewSidecars.prepareItemFields(picks.compactMap { pick in
                guard let bytes = observations[pick.source.id],
                      case .legacy = try? JSONDecoder().decode(ReaderManualReviewObservation.self, from: bytes),
                      !main.needsCommonParentGrant,
                      ReaderArchiveLayout.isContained(root.appendingPathComponent(pick.source.relativePath),
                                                      inRootPath: main.mainRoot.path) else { return nil }
                return (pick.source, pick.fields)
            }, root: root)
            return (values, items)
        }.value
        let values = plan.0
        let rows = plan.1.rows + values.results + values.plans.map { plan in
            let changes = (plan.delta.add.map { "add “\($0)”" } + plan.delta.remove.map { "remove “\($0)”" })
            return "\(plan.source.relativePath) — \(changes.joined(separator: ", "))"
        }
        return ManualReviewPreview(title: "Save to Existing Finder Tags and Item Fields", rows: rows, warnings: notices) {
            guard try store.open(draft.id).revision == previewRevision,
                  model.rootStore.root == root, !model.library.usesCatalogue else { throw ManualReviewError.staleDraft }
            let tags = try await commitLegacy(values.plans, prior: values.results, root: root, model: model)
            guard model.rootStore.root == root, !model.library.usesCatalogue else { return tags }
            return tags + (await ReaderManualReviewSidecars.commitItems(plan.1, root: root, model: model, undo: undo))
        }
    }

    private nonisolated static func prepareAdopted(_ picks: [Pick], observations: [UUID: Data],
                                                   root: URL, reader: CatalogueReader, layout: ReaderArchiveLayout) throws
        -> (plans: [Adopted], results: [String]) {
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        let ids = Set(picks.map(\.source.relativePath))
        let seen = reader.snapshot(.init(relativePDFPaths: Array(ids), isComplete: false))
        let hasSplit = ids.contains { path in
            guard let file = try? seen.facts(at: path).file.get() else { return false }
            return file.pair.record.documents.contains { $0.ownerFileID != file.revision.fileID }
        }
        let snapshot = hasSplit ? reader.discover(including: Array(ids), remembering: seen.memory) : seen
        var plans: [Adopted] = []
        var results: [String] = []
        var proposed: [EditKey: CatalogueEdit.Change] = [:]
        var conflicts: Set<EditKey> = []
        var checked: [UUID: Bool] = [:]
        for pick in picks {
            let source = pick.source
            let path = source.relativePath
            if checked[source.id] == nil {
                checked[source.id] = (try? source.verify(in: root)) != nil
            }
            guard checked[source.id] == true,
                  !layout.needsCommonParentGrant,
                  ReaderArchiveLayout.isContained(root.appendingPathComponent(path), inRootPath: layout.mainRoot.path),
                  let bytes = observations[source.id],
                  case .adopted(let original) = try JSONDecoder().decode(ReaderManualReviewObservation.self, from: bytes) else {
                results.append("\(path) — source unavailable or changed.")
                continue
            }
            for index in pick.page.physicalIndices {
                let fact = snapshot.facts(at: path, physicalPageIndex: index)
                guard let old = original.first(where: { $0.index == index }), let physical = fact.page,
                      let file = try? fact.file.get(), let owner = try? fact.document.get(),
                      let stamp = source.catalogue, stamp.fileID == file.revision.fileID,
                      stamp.contentRevision == file.revision.content, old.pageID == physical.id,
                      old.documentID == owner.document.id, old.ownerFileID == owner.owner.revision.fileID,
                      old.ownerGeneration == owner.owner.revision.content, old.ownerProof == owner.owner.occurrenceProof,
                      old.ownerPath.utf8.elementsEqual(owner.owner.pair.occurrence.relativePath.utf8),
                      ReaderArchiveLayout.isContained(root.appendingPathComponent(old.ownerPath),
                                                      inRootPath: layout.mainRoot.path) else {
                    results.append("\(path), PDF page \(index + 1) — catalogue owner unavailable or changed.")
                    continue
                }
                let fields = owner.document.fields
                let revisions = ReaderManualReviewObservation.Adopted.fieldRevisions(fields)
                var edits: [(ItemFacts.FileFacts, CatalogueEdit)] = []
                for edit in documentEdits(pick.fields, owner: owner) {
                    guard case .document(_, let field) = edit.target else { continue }
                    let key = EditKey(occurrence: owner.owner.pair.occurrence, target: edit.target)
                    if let earlier = proposed[key], earlier != edit.change { conflicts.insert(key) }
                    proposed[key] = edit.change
                    if alreadyApplied(edit, in: fields) { continue }
                    guard old.fields[field] == revisions[field] else {
                        conflicts.insert(EditKey(occurrence: owner.owner.pair.occurrence, target: edit.target))
                        results.append("\(old.ownerPath) — \(field.rawValue) changed after review began.")
                        continue
                    }
                    edits.append((owner.owner, edit))
                }
                if pick.page.rotation != 0, index == pick.page.physicalIndices.first,
                   CatalogueRecord.Page.rotatableRoles.contains(physical.role) {
                    let rotation = ((old.rotation ?? 0) + pick.page.rotation) % 360
                    if (physical.viewRotation ?? 0) != rotation {
                        if physical.viewRotation == old.rotation {
                            edits.append((file, CatalogueEdit(.pageViewRotation(physical.id), .set(.rotation(rotation)))))
                        } else {
                            results.append("\(path), PDF page \(index + 1) — rotation changed after review began.")
                        }
                    }
                }
                if !edits.isEmpty { plans.append(Adopted(source: source, observed: fact, edits: edits)) }
            }
        }
        if !conflicts.isEmpty {
            results += Set(conflicts.map { "\($0.occurrence.relativePath) — a conflicting field was left for review." }).sorted()
            plans = plans.compactMap { plan in
                let kept = plan.edits.filter { !conflicts.contains(EditKey(occurrence: $0.0.pair.occurrence, target: $0.1.target)) }
                return kept.isEmpty ? nil : Adopted(source: plan.source, observed: plan.observed, edits: kept)
            }
        }
        if plans.isEmpty && results.isEmpty { results.append("The selected catalogue fields already match the review.") }
        return (plans, Array(Set(results)).sorted())
    }

    private static func commitAdopted(_ plans: [Adopted], prior: [String], root: URL,
                                      rootPath: String?, model: NavigationModel) async throws -> [String] {
        guard !plans.isEmpty else { return prior }
        let checked = try await verified(plans.map(\.source), root: root)
        var results = prior + checked.errors
        let valid = plans.filter { checked.ids.contains($0.source.id) }
        guard !valid.isEmpty, let rootPath else { return results }
        guard model.rootStore.root == root else { throw ManualReviewError.staleDraft }
        let split = valid.filter { plan in
            guard let selected = try? plan.observed.file.get(), let owner = try? plan.observed.document.get() else {
                return false
            }
            return selected.pair.occurrence != owner.owner.pair.occurrence
        }
        if !split.isEmpty, let reader = model.catalogueReader {
            let membership = await Task.detached(priority: .userInitiated) {
                let paths = split.map(\.source.relativePath)
                return reader.discover(including: paths)
            }.value
            for plan in split {
                let result = membership.facts(at: plan.source.relativePath,
                                              physicalPageIndex: plan.observed.page?.physicalIndex)
                guard let owner = try? result.document.get(),
                      let observedOwner = try? plan.observed.document.get(),
                      owner.owner.samePhysicalOccurrence(as: observedOwner.owner),
                      owner.document.id == observedOwner.document.id else {
                    throw ManualReviewError.changedInput(plan.source.relativePath)
                }
            }
        }
        guard model.rootStore.root == root else { throw ManualReviewError.staleDraft }
        let grouped = Dictionary(valid.compactMap { plan in SelectionKey(plan.observed).map { ($0, plan) } },
                                 uniquingKeysWith: { first, _ in first })
        // A physical page can appear only once in a valid review. Deduplicate parallel
        // catalogue members by their owner in the existing save plan.
        let paths = Set(valid.map { URL(fileURLWithPath: rootPath).appendingPathComponent($0.source.relativePath).path })
        let saved: Set<String> = try await withCheckedThrowingContinuation { continuation in
            let started = model.editCatalogue(title: "Manual Review", paths: Array(paths),
                observed: valid.map(\.observed), exactPages: true, completed: { continuation.resume(returning: $0) },
                edits: { SelectionKey($0).flatMap { grouped[$0]?.edits } ?? [] })
            if !started {
                continuation.resume(throwing: ManualReviewError.unavailableInput(model.statusMessage))
            }
        }
        results += Set(valid.map(\.source.relativePath)).sorted().map {
            saved.contains($0) ? "\($0) — saved and verified." : "\($0) — not saved. Check Catalogue History for details."
        }
        results += model.catalogueEditFailures
        return results
    }

    private nonisolated static func prepareLegacy(_ picks: [Pick], observations: [UUID: Data], root: URL,
                                                  layout: ReaderArchiveLayout) throws
        -> (plans: [Legacy], results: [String]) {
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        let grouped = Dictionary(grouping: picks, by: { $0.source.id })
        var plans: [Legacy] = []
        var results: [String] = []
        for group in grouped.values {
            guard let head = group.first else { continue }
            let path = head.source.relativePath
            let url = root.appendingPathComponent(path)
            guard !layout.needsCommonParentGrant, ReaderArchiveLayout.isContained(url, inRootPath: layout.mainRoot.path),
                  (try? head.source.verify(in: root)) != nil, let identity = FileIdentity.capture(url),
                  let bytes = observations[head.source.id],
                  case .legacy(let original, let originalLabel) = try JSONDecoder().decode(ReaderManualReviewObservation.self, from: bytes),
                  case .success(let current, let label) = TagReading.read(url),
                  (try? head.source.verify(in: root)) != nil else {
                results.append("\(path) — unavailable or changed.")
                continue
            }
            let proposals = group.map { legacyDelta($0.fields, raw: current, label: label) }
            guard let first = proposals.first else { continue }
            guard proposals.allSatisfy({ $0.add == first.add && $0.remove == first.remove }) else {
                results.append("\(path) — its reviewed groups propose different Finder tags for the same file.")
                continue
            }
            if first.isEmpty {
                results.append("\(path) — no Finder tag changes needed.")
                continue
            }
            guard matchesReviewedFields(head.fields, before: original, beforeLabel: originalLabel,
                                        after: current, afterLabel: label) else {
                results.append("\(path) — a reviewed tag changed after review began.")
                continue
            }
            plans.append(Legacy(source: head.source, url: url, identity: identity, wanted: head.fields,
                                observed: current, label: label, delta: first))
        }
        return (plans.sorted { $0.source.relativePath < $1.source.relativePath }, results.sorted())
    }

    private static func commitLegacy(_ plans: [Legacy], prior: [String], root: URL,
                                     model: NavigationModel) async throws -> [String] {
        guard !plans.isEmpty else { return prior }
        let checked = try await verified(plans.map(\.source), root: root)
        let valid = plans.filter { checked.ids.contains($0.source.id) }
        guard model.rootStore.root == root, !model.library.usesCatalogue else { throw ManualReviewError.staleDraft }
        if model.refuseWhileTagBatchRuns() { throw ManualReviewError.unavailableInput(model.statusMessage) }
        let results = prior + checked.errors
        guard !valid.isEmpty else { return results }
        return await withCheckedContinuation { continuation in
            model.runTagBatch("Saving reviewed Finder tags", count: valid.count,
                keys: { TagBatch.keys(path: valid[$0].url.path, file: AuditLedger.fileNumber(valid[$0].url)) },
                group: UUID(), files: valid.map(\.url), forceBackground: true, written: { $0.result },
                lane: TagBatch.each { i -> TagBatchWrite in
                    let item = valid[i]
                    do {
                        return .wrote(try TagWriter.apply(item.delta, to: item.url, expecting: item.identity) { current, label in
                            (try? item.source.verify(in: root)) != nil && matchesReviewedFields(item.wanted, before: item.observed, beforeLabel: item.label,
                                                 after: current, afterLabel: label)
                        })
                    } catch { return .failed }
                }) { outcomes, stale in
                    let writes = outcomes.values.compactMap(\.result)
                    model.library.applyVerifiedWrites(writes.filter { !stale.contains($0.url) })
                    if writes.contains(where: { model.libraryFiles(atPaths: [$0.url.path]).isEmpty }) {
                        model.library.rescan()
                    }
                    model.refreshUndoHistory()
                    continuation.resume(returning: results + valid.indices.map { index in
                        let path = valid[index].source.relativePath
                        return outcomes[index]?.result != nil ? "\(path) — saved and verified." : "\(path) — not saved. Verify the current tags and try again."
                    })
                }
        }
    }

    private nonisolated static func legacyDelta(_ fields: ManualReviewDraft.Fields, raw: [String], label: Int?) -> TagDelta {
        let tags = DocumentTags.parse(raw: raw, labelNumber: label)
        var ops: [TagEditOp] = []
        if let value = fields.entries[.date] { ops.append(.setDate(ArchiveDate.parse(wireValue: value.value))) }
        if let value = fields.entries[.sentWith] { ops.append(.setSentWith(ArchiveDate.parse(wireValue: value.value))) }
        if let uncertain = fields.uncertain { ops.append(.setDateUncertain(uncertain)) }
        var proposed = raw
        for op in ops {
            let delta = TagEditing.userDelta(for: op, given: DocumentTags.parse(raw: proposed, labelNumber: label))
            apply(delta, to: &proposed)
        }
        apply(TagEditing.subjectDelta(from: tags.subjects, to: fields.applyingSubjects(to: tags.subjects)), to: &proposed)
        return TagDelta(add: proposed.filter { !raw.contains($0) }, remove: raw.filter { !proposed.contains($0) })
    }

    private nonisolated static func apply(_ delta: TagDelta, to tags: inout [String]) {
        tags.removeAll { token in delta.remove.contains { shouldRemoveTag(token, matching: $0) } }
        for token in delta.add where !tags.contains(where: { isSameTag($0, token) }) { tags.append(token) }
    }

    private nonisolated static func matchesReviewedFields(_ fields: ManualReviewDraft.Fields,
        before: [String], beforeLabel: Int?, after: [String], afterLabel: Int?) -> Bool {
        func projection(_ values: [String], _ label: Int?) -> [[String]] {
            let tags = DocumentTags.parse(raw: values, labelNumber: label)
            var result: [[String]] = []
            if fields.entries[.date] != nil || fields.uncertain != nil {
                result.append([tags.yearToken, tags.monthToken, tags.dayToken, tags.decadeToken,
                               tags.dateUncertain ? "Date Uncertain" : nil,
                               tags.checkedFields.contains(.date) ? CheckableField.date.token : nil].compactMap { $0 })
            }
            if fields.entries[.sentWith] != nil {
                result.append([tags.sentWithToken, tags.sentWithUncertain ? SentWithTag.uncertainToken : nil,
                               tags.checkedFields.contains(.sentWith) ? CheckableField.sentWith.token : nil].compactMap { $0 })
            }
            let wanted = Set((fields.addedSubjects + fields.removedSubjects).map(tagKey))
            result.append(tags.subjects.filter { wanted.contains(tagKey($0)) }.sorted())
            return result
        }
        return projection(before, beforeLabel) == projection(after, afterLabel)
    }

    private nonisolated static func documentEdits(_ reviewed: ManualReviewDraft.Fields,
                                                  owner: ItemFacts.DocumentFacts) -> [CatalogueEdit] {
        let id = owner.document.id
        let old = owner.document.fields
        var edits: [CatalogueEdit] = []
        for (field, entry) in reviewed.entries.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let text = entry.value.trimmingCharacters(in: .whitespacesAndNewlines)
            switch field {
            case .title, .documentType:
                edits.append(.init(.document(id, field == .title ? .title : .documentKind),
                                   text.isEmpty ? .clear : .set(.text(text))))
            case .author, .recipient:
                let names = text.split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                edits.append(.init(.document(id, field == .author ? .byline : .recipients),
                                   names.isEmpty ? .clear : .set(.names(names))))
            case .date, .sentWith, .publicationDate:
                let target: CatalogueEdit.DocumentField = field == .date ? .documentDate
                    : (field == .sentWith ? .sentWith : .publicationDate)
                let date = ArchiveDate.parse(wireValue: text)
                let uncertain = field == .date ? (reviewed.uncertain ?? value(old?.documentDate)?.uncertain ?? false) : false
                edits.append(.init(.document(id, target), date.map { .set(.date(.init(date: $0, uncertain: uncertain))) } ?? .clear))
            case .notes: break
            }
        }
        if reviewed.entries[.date] == nil, let uncertain = reviewed.uncertain, let prior = value(old?.documentDate) {
            edits.append(.init(.document(id, .documentDate), .set(.date(.init(date: prior.date, uncertain: uncertain)))))
        }
        if !reviewed.addedSubjects.isEmpty || !reviewed.removedSubjects.isEmpty {
            let existing = value(old?.subjects) ?? []
            let next = reviewed.applyingSubjects(to: existing)
            edits.append(.init(.document(id, .subjects), .set(.names(next))))
        }
        return edits
    }

    private nonisolated static func alreadyApplied(_ edit: CatalogueEdit, in fields: CatalogueRecord.DocumentFields?) -> Bool {
        guard case .document(_, let field) = edit.target else { return false }
        let current: CatalogueEdit.Value?
        switch field {
        case .documentDate: current = value(fields?.documentDate).map(CatalogueEdit.Value.date)
        case .sentWith: current = value(fields?.sentWith).map(CatalogueEdit.Value.date)
        case .publicationDate: current = value(fields?.publicationDate).map(CatalogueEdit.Value.date)
        case .byline: current = value(fields?.byline).map(CatalogueEdit.Value.names)
        case .recipients: current = value(fields?.recipients).map(CatalogueEdit.Value.names)
        case .subjects: current = .names(value(fields?.subjects) ?? [])
        case .title: current = value(fields?.title).map(CatalogueEdit.Value.text)
        case .documentKind: current = value(fields?.documentKind).map(CatalogueEdit.Value.text)
        default: return false
        }
        switch edit.change {
        case .set(let desired): return current == desired
        case .clear:
            switch field {
            case .documentDate: return explicitlyCleared(fields?.documentDate)
            case .sentWith: return explicitlyCleared(fields?.sentWith)
            case .publicationDate: return explicitlyCleared(fields?.publicationDate)
            case .byline: return explicitlyCleared(fields?.byline)
            case .recipients: return explicitlyCleared(fields?.recipients)
            case .subjects: return explicitlyCleared(fields?.subjects)
            case .title: return explicitlyCleared(fields?.title)
            case .documentKind: return explicitlyCleared(fields?.documentKind)
            default: return false
            }
        case .check: return false
        }
    }

    private nonisolated static func explicitlyCleared<T>(_ field: CatalogueRecord.Field<T>?) -> Bool {
        if case .cleared = field?.current { return true }
        return false
    }

    private nonisolated static func value<T>(_ field: CatalogueRecord.Field<T>?) -> T? {
        guard case .value(let value) = field?.current else { return nil }
        return value
    }

    private static func describe(_ edit: CatalogueEdit) -> String {
        let name: String
        switch edit.target {
        case .document(_, let field): name = field.rawValue
        case .file(let field): name = field.rawValue
        case .pageViewRotation: name = "rotation"
        }
        switch edit.change {
        case .clear: return "clear \(name)"
        case .check(let checked): return checked ? "check \(name)" : "uncheck \(name)"
        case .set(let value):
            switch value {
            case .text(let text): return "\(name) = \(text)"
            case .names(let values): return "\(name) = \(values.joined(separator: ", "))"
            case .date(let date): return "\(name) = \(date.uncertain ? "about " : "")\(date.date.display)"
            case .rotation(let degrees): return "rotation = \(degrees)°"
            case .flag(let flag): return "\(name) = \(flag)"
            case .rating(let rating): return "\(name) = \(rating)"
            }
        }
    }

    private static func verified(_ sources: [ManualReviewSource], root: URL) async throws -> (ids: Set<UUID>, errors: [String]) {
        await Task.detached(priority: .userInitiated) {
            let scoped = root.startAccessingSecurityScopedResource()
            defer { if scoped { root.stopAccessingSecurityScopedResource() } }
            var ids: Set<UUID> = []
            var errors: [String] = []
            var checked: Set<UUID> = []
            for source in sources where checked.insert(source.id).inserted {
                do { try source.verify(in: root); ids.insert(source.id) }
                catch { errors.append(error.localizedDescription) }
            }
            return (ids, errors)
        }.value
    }
}
