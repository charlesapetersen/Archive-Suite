import Darwin
import Foundation

extension CatalogueWriter {
    /// Scan names and directory metadata only. A copy is reported even when its bytes are offline,
    /// so an unresolved provider problem is distinguishable from a clean folder.
    public func scanCloudConflicts() throws -> CatalogueCloudSync.Scan {
        guard reader.mode == .adopted else { throw ItemFacts.Unavailable.legacy }
        return try reader.directory.withoutDownload {
            try reader.directory.withRoot(reader.root, expected: reader.rootIdentity) { root in
                var copies: [CatalogueCloudSync.Copy] = []
                var skippedFolders: [String] = []
                func walk(_ folder: CatalogueReadDirectory.Entry, path: [String]) throws {
                    try Task.checkCancellation()
                    let names = try CatalogueReadDirectory.names(in: folder.descriptor)
                    let siblings = Set(names.map { Data($0.utf8) })
                    let suite = path.last == ContainerFile.folderName
                    for name in names {
                        if let canonical = CatalogueCloudSync.canonicalName(for: name, inSuiteFolder: suite, siblings: siblings) {
                            copies.append(.init(canonicalPath: (path + [canonical]).joined(separator: "/"),
                                                copyPath: (path + [name]).joined(separator: "/")))
                        }
                        guard !suite, !name.hasPrefix(".") || name == ContainerFile.folderName else { continue }
                        var info = stat()
                        guard fstatat(folder.descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                              info.st_mode & S_IFMT == S_IFDIR, info.st_dev == root.info.st_dev,
                              !PreservationCopy.isDocumentFolder(URL(fileURLWithPath: folder.path + "/" + name)) else { continue }
                        let childPath = path + [name]
                        do {
                            try reader.directory.withParent([name][...], in: folder) { child in
                                try walk(child, path: childPath)
                            }
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            skippedFolders.append(childPath.joined(separator: "/"))
                        }
                    }
                }
                try walk(root, path: [])
                return .init(copies: copies.sorted { $0.copyPath < $1.copyPath },
                             skippedFolders: skippedFolders.sorted())
            }
        }
    }

    /// Auto-merge a verified non-overlapping copy or return a frozen review for ambiguous fields.
    /// The provider filename remains in place through every outcome.
    public func reconcileCloudCopy(_ copy: CatalogueCloudSync.Copy) throws -> CatalogueCloudSync.Outcome {
        try reconcileCloudCopy(copy, review: nil, choices: [:])
    }

    @discardableResult
    public func resolveCloudCopy(_ review: CatalogueCloudSync.Review,
                                 choices: [[String]: CatalogueCloudSync.Choice]) throws -> CatalogueCloudSync.Outcome {
        guard Set(choices.keys) == Set(review.fields.map(\.id)) else { throw CatalogueCloudSync.Refusal.unchosenFields }
        return try reconcileCloudCopy(review.copy, review: review, choices: choices)
    }

    private func reconcileCloudCopy(_ copy: CatalogueCloudSync.Copy, review: CatalogueCloudSync.Review?,
                                    choices: [[String]: CatalogueCloudSync.Choice]) throws -> CatalogueCloudSync.Outcome {
        guard reader.mode == .adopted,
              let canonical = cloudComponents(copy.canonicalPath), let incoming = cloudComponents(copy.copyPath),
              canonical.dropLast().map({ Data($0.utf8) }) == incoming.dropLast().map({ Data($0.utf8) }),
              let canonicalName = canonical.last, let incomingName = incoming.last,
              CatalogueCloudSync.canonicalName(for: incomingName, inSuiteFolder: canonical.dropLast().last == ContainerFile.folderName,
                                               siblings: [Data(canonicalName.utf8)])?.utf8.elementsEqual(canonicalName.utf8) == true
        else { throw CatalogueCloudSync.Refusal.incompatible }
        try Task.checkCancellation()
        if canonicalName == ContainerFile.fileName {
            return try reconcileCloudContainer(copy, path: canonical.dropLast(), incoming: incomingName,
                                               review: review, choices: choices)
        }

        let pdfPath = String(copy.canonicalPath.dropLast(CatalogueRecord.companionSuffix.count))
        let snapshot = reader.snapshot(.init(relativePDFPaths: [], isComplete: false), including: [pdfPath])
        guard let base = try? snapshot.facts(at: pdfPath).file.get() else { throw CatalogueCloudSync.Refusal.unreadable }
        var observed: ReadRecord?
        func verifyCopyName(in parent: CatalogueReadDirectory.Entry) throws {
            let suffix = CatalogueRecord.companionSuffix
            guard incomingName.hasSuffix(suffix) else { return }
            let alternatePDF = String(incomingName.dropLast(suffix.count))
            guard alternatePDF.lowercased().hasSuffix(".pdf") else { return }
            var info = stat()
            guard fstatat(parent.descriptor, alternatePDF, &info, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT else {
                throw CatalogueCloudSync.Refusal.incompatible
            }
        }
        var outcome: CatalogueCloudSync.Outcome = .alreadyIncluded
        func validateCopy() throws {
            try Task.checkCancellation()
        }
        _ = try commit(targets: nil, basedOn: base, validate: validateCopy,
                       validatePublished: validateCopy, validateInScope: { scope in
            try verifyCopyName(in: scope.parent)
            if let observed {
                let latest = try readRecord(incomingName, in: scope.parent)
                guard latest.version == observed.version, latest.record.originalJSON == observed.record.originalJSON else {
                    throw CatalogueCloudSync.Refusal.changed
                }
            }
        }) { live, scope in
            try verifyCopyName(in: scope.parent)
            guard let source = try? readRecord(incomingName, in: scope.parent) else {
                throw CatalogueCloudSync.Refusal.unreadable
            }
            observed = source
            let current = live.pair.record
            let incoming = source.record
            guard current.fileID == incoming.fileID, current.contentRevision == incoming.contentRevision,
                  current.sourcePDFSHA256 == incoming.sourcePDFSHA256, current.pages.count == incoming.pages.count else {
                throw CatalogueCloudSync.Refusal.incompatible
            }
            guard let version = live.companionVersion else { throw CatalogueCloudSync.Refusal.changed }
            let physical = CatalogueCloudSync.ReviewScope(root: .init(scope.root.info), parent: .init(scope.parent.info),
                                                         current: version, incoming: source.version, pdf: live.pdfVersion)
            let plan = try cloudPlan(copy, current: current.originalJSON, incoming: incoming.originalJSON,
                                     in: scope.parent, container: false, physical: physical, review: review, choices: choices)
            outcome = plan.outcome
            guard let data = plan.data else { return current }
            let merged = try CatalogueRecord(json: data)
            try reader.validateScope(root: scope.root, parent: scope.parent)
            try retainCloudParent(plan.incoming, of: .init(data, container: false), in: scope.parent, container: false)
            return merged
        }
        return outcome
    }

    private func reconcileCloudContainer(_ copy: CatalogueCloudSync.Copy, path: ArraySlice<String>, incoming: String,
                                         review: CatalogueCloudSync.Review?, choices: [[String]: CatalogueCloudSync.Choice])
        throws -> CatalogueCloudSync.Outcome {
        try reader.directory.withoutDownload {
            try reader.directory.withRoot(reader.root, expected: reader.rootIdentity) { root in
                try reader.directory.withParent(path, in: root) { folder in
                    try withLock(on: folder) {
                        let canonical = ContainerFile.fileName
                        guard let current = try? cloudContainer(canonical, in: folder),
                              let other = try? cloudContainer(incoming, in: folder) else {
                            throw CatalogueCloudSync.Refusal.unreadable
                        }
                        let physical = CatalogueCloudSync.ReviewScope(root: .init(root.info), parent: .init(folder.info),
                                                                     current: current.1, incoming: other.1, pdf: nil)
                        let plan = try cloudPlan(copy, current: current.0, incoming: other.0, in: folder,
                                                 container: true, physical: physical, review: review, choices: choices)
                        guard let data = plan.data else { return plan.outcome }
                        guard Self.supportsContainerExchange(on: folder.descriptor) else { throw Failure.unsupportedVolume }
                        try ContainerFileStore.verifyCloudDocument(data)
                        try reader.validateScope(root: root, parent: folder)
                        try retainCloudParent(plan.incoming, of: .init(data, container: true), in: folder, container: true)
                        try validateCloudContainer(canonical, expected: current, in: folder)
                        let validate = {
                            try Task.checkCancellation()
                            try reader.validateScope(root: root, parent: folder)
                            try validateCloudContainer(incoming, expected: other, in: folder)
                        }
                        try Self.publishCloudContainer(data, replacing: current, descriptor: folder.descriptor,
                                                       validate: validate)
                        return plan.outcome
                    }
                }
            }
        }
    }

    private func validateCloudContainer(_ name: String, expected: (Data, CatalogueReadDirectory.FileVersion),
                                        in folder: CatalogueReadDirectory.Entry) throws {
        let latest = try cloudContainer(name, in: folder)
        guard latest.0 == expected.0, latest.1 == expected.1 else { throw CatalogueCloudSync.Refusal.changed }
    }

    private func cloudPlan(_ copy: CatalogueCloudSync.Copy, current: Data, incoming: Data,
                           in parent: CatalogueReadDirectory.Entry, container: Bool, physical: CatalogueCloudSync.ReviewScope,
                           review: CatalogueCloudSync.Review?, choices: [[String]: CatalogueCloudSync.Choice]) throws
        -> (outcome: CatalogueCloudSync.Outcome, data: Data?, incoming: CloudCatalogueRevision) {
        let c = try CloudCatalogueRevision(current, container: container)
        let i = try CloudCatalogueRevision(incoming, container: container)
        if let review, review.scope != physical || review.currentDigest != c.digest || review.incomingDigest != i.digest {
            throw CatalogueCloudSync.Refusal.changed
        }
        if c.digest == i.digest { return (.alreadyIncluded, nil, i) }
        let edges = try CatalogueReadDirectory.names(in: parent.descriptor).compactMap(CloudCatalogueEdge.init)
        func readAncestor(_ name: String) throws -> CloudCatalogueRevision {
            let data = try container ? cloudContainer(name, in: parent).0 : readRecord(name, in: parent).record.originalJSON
            return try CloudCatalogueRevision(data, container: container)
        }
        let history = try CloudCatalogueHistory(tips: [c, i], edges: edges, read: readAncestor)
        if history.ancestors(of: c.digest).contains(i.digest) { return (.alreadyIncluded, nil, i) }
        let base = try history.commonAncestor(c.digest, i.digest, read: readAncestor)
        if let review, review.baseDigest != base.digest { throw CatalogueCloudSync.Refusal.changed }
        var merger = CloudCatalogueFieldMerge(choices: choices)
        let data = try merger.merge(base: base.data, current: current, incoming: incoming, container: container)
        if !merger.conflicts.isEmpty {
            if review != nil { throw CatalogueCloudSync.Refusal.changed }
            return (.needsChoices(.init(copy: copy, fields: merger.conflicts,
                                        currentDigest: c.digest, incomingDigest: i.digest, baseDigest: base.digest,
                                        scope: physical)), nil, i)
        }
        return (.merged, try CloudCatalogueRevision.identified(data, parents: [c.id, i.id], container: container), i)
    }

    private func retainCloudParent(_ incoming: CloudCatalogueRevision, of merged: CloudCatalogueRevision,
                                   in parent: CatalogueReadDirectory.Entry, container: Bool) throws {
        let edge = CloudCatalogueEdge(before: incoming, after: merged)
        let fd = try createExclusive(edge.name, in: parent)
        defer { close(fd) }
        try write(incoming.data, to: fd)
        try sync(fd, operation: "flush sync ancestry")
        let actual = try container ? cloudContainer(edge.name, in: parent).0 : readRecord(edge.name, in: parent).record.originalJSON
        guard actual == incoming.data else { throw CatalogueCloudSync.Refusal.changed }
        try sync(parent.descriptor, operation: "flush sync ancestry name")
    }

    private func cloudContainer(_ name: String, in folder: CatalogueReadDirectory.Entry) throws
        -> (Data, CatalogueReadDirectory.FileVersion) {
        try reader.directory.withFile(name, in: folder, artifact: .companion) { entry in
            let data = try ContainerFileStore.cloudDocument(from: entry.descriptor, stat: entry.info)
            return (data, .init(entry.info))
        }
    }

    private func cloudComponents(_ path: String) -> [String]? {
        guard path.utf8.count < MAXPATHLEN, !path.utf8.contains(0) else { return nil }
        let parts = path.utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        return parts
    }
}
