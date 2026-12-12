import CryptoKit
import Foundation

/// A lossless pair and subset export (`SPEC/catalogue.md` §"Pair and subset export"). It copies each
/// selected PDF and its companion byte for byte into a new folder, with every file the selection's
/// documents depend on: the owner and the other members of a split document, the owner of an
/// enclosure's covering document, the verified preservation copies and the folder records the
/// container context inherits from. The folder is a dated snapshot. It is checked by reading it back
/// as its own root before it is published, and the archive is only read. A sharing copy writes derived
/// companions without the owner's personal state instead (`Contents.disclosureLimited`).
public enum CatalogueExport {
    public static let manifestName = "archivesuite-export.json"
    public static let format = "archivesuite-export"
    public static let version = 2
    static let metadataDirectory = ".archivesuite"
    /// The folder records a file's container context and collection settings are read from.
    static let contextNames = [ContainerFile.fileName, ContainerLevelMap.fileName, ContainerNames.fileName,
                               CollectionSettingsRecord.fileName]

    /// What each exported companion holds.
    public enum Contents: String, Codable, Sendable {
        /// Each companion byte for byte, personal state included: the full transfer.
        case wholeRecords = "whole-records"
        /// A derived companion for sharing without read state, flags, colour, quality, field checks or
        /// unrecognised file-level fields. A left-out field reads as not yet assessed, not as a recorded clear.
        /// Personal state is file-level (`SPEC/catalogue.md`), so unrecognised keys elsewhere travel as written.
        case disclosureLimited = "disclosure-limited"
    }

    /// The file fields a sharing copy keeps. Every other file-level field is personal or unrecognised.
    static let sharedFileFields: Set<String> = ["ocrPoor", "ocrFailed"]
    /// What a sharing copy leaves out, as recorded in its manifest.
    static let omittedFromSharing = ["fileFields.readState", "fileFields.flagged", "fileFields.colour", "fileFields.quality",
                                     "fileFields.<unrecognised>", "checkedRevision"]

    /// Why a file is in the export.
    public enum Role: String, Codable, Sendable {
        /// Chosen by the user.
        case selected
        /// Owns, or is another member of, a document on a file already in the export.
        case document
        /// Owns the covering document an exported document is enclosed with.
        case enclosure
    }

    public struct File: Codable, Equatable, Sendable {
        public let path: String
        public let role: Role
        public let fileID: UUID
        public let contentRevision: UUID
        /// The exported companion's revision: the archive's own for whole records, a fresh one for a sharing copy.
        public let revision: UUID
        /// Base64 SHA-256 of the exported bytes.
        public let pdfSHA256: String
        public let companionSHA256: String
        /// Preservation files copied for this PDF, relative to the export folder.
        public let preservation: [String]
    }

    public struct Manifest: Codable, Equatable, Sendable {
        public let format: String
        public let version: Int
        public let snapshot: Bool
        public let contents: Contents
        /// The record keys a sharing copy left out; empty for whole records.
        public let omitted: [String]
        public let createdAt: Date
        public let note: String
        /// The archive folder's name, not its path on this Mac.
        public let originName: String
        public let originRootInstanceID: UUID
        public let files: [File]
        /// Folder records copied for container context, relative to the export folder.
        public let context: [String]

        public func encoded() throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            return try encoder.encode(self)
        }

        public static func decode(_ data: Data) throws -> Manifest {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(Manifest.self, from: data)
        }
    }

    public enum Failure: LocalizedError, Equatable, Sendable {
        case nothingSelected
        case destinationExists
        case destinationInsideArchive
        case destinationUnavailable
        /// A file the export needs could not be read as a verified pair, or its document could not be resolved.
        case unavailable(path: String, ItemFacts.Unavailable)
        /// A file changed between the scan and the copy.
        case changed(path: String)
        case preservation(path: String)
        /// The copy did not read back as the same records.
        case verification(path: String)

        public var errorDescription: String? {
            switch self {
            case .nothingSelected: "Nothing is selected to export."
            case .destinationExists: "Something already has that name. Choose a new folder name."
            case .destinationInsideArchive: "Choose a place outside the archive. A copy inside it would make its records ambiguous."
            case .destinationUnavailable: "The export folder could not be created there."
            case .unavailable(let path, let reason):
                "\(path) cannot be exported with its catalogue record (\(Self.describe(reason)))."
            case .changed(let path): "\(path) changed, or could not be read as the same file, while it was being exported."
            case .preservation(let path): "The preserved originals for \(path) are missing or could not be verified."
            case .verification(let path): "The exported copy of \(path) did not read back the same. Nothing was exported."
            }
        }

        static func describe(_ reason: ItemFacts.Unavailable) -> String {
            switch reason {
            case .legacy: "the archive does not use catalogue records"
            case .offline: "a file is not downloaded"
            case .missing(.owner): "the file that owns its document is missing"
            case .ambiguous(.owner): "more than one file claims to own its document"
            case .invalid(.owner): "the file that owns its document does not declare it"
            case .missing: "its record is missing"
            case .ambiguous: "its record is ambiguous"
            case .invalid: "its record could not be verified"
            case .newer: "its record is from a newer version"
            case .incompleteInventory: "the archive could not be read completely"
            }
        }
    }

    /// Export `selectedPaths` (relative to the reader's root) into `destination`, a folder that must not
    /// exist yet and must lie outside the archive. Nothing is published unless every file verifies, and
    /// an existing item is never replaced. Synchronous; run it off the main actor.
    @discardableResult
    public static func export(_ selectedPaths: [String], from reader: CatalogueReader, to destination: URL,
                              contents: Contents = .wholeRecords, now: Date = Date()) throws -> Manifest {
        guard !selectedPaths.isEmpty else { throw Failure.nothingSelected }
        try checkDestination(destination, archive: reader.root)
        let folder = try DestinationFolder(destination, archive: reader.root)
        let snapshot = reader.discover(including: selectedPaths)
        let plan = try closure(of: selectedPaths, in: snapshot)

        try folder.recheck()
        let staging = try folder.makeStaging()
        var published = false
        defer { if !published { folder.remove(staging) } }

        let manifest: Manifest
        do {
            manifest = try stage(plan, contents: contents, from: reader, into: staging, now: now)
            try folder.recheck()
            let copy = try staging.location()
            try verify(manifest, at: copy, against: snapshot, identify: reader.identifyPDF)
            // What was read back must be the staged folder, still where it was checked.
            guard staging.isNamed(by: copy.path) else { throw Failure.destinationUnavailable }
        } catch let failure as Failure {
            throw failure
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // A Cocoa error would name the hidden staging folder's path on this Mac.
            throw Failure.destinationUnavailable
        }

        try folder.publish(staging)
        published = true
        return manifest
    }

    static func stage(_ plan: Plan, contents: Contents, from reader: CatalogueReader, into staging: Staging,
                      now: Date) throws -> Manifest {
        var files: [File] = []
        for (path, role) in plan.order {
            try Task.checkCancellation()
            files.append(try copy(plan.facts[Data(path.utf8)]!, role: role, contents: contents, from: reader, into: staging))
        }
        let context = try copyContext(for: plan.order.map(\.path), from: reader, into: staging)
        let note = switch contents {
        case .wholeRecords:
            "A snapshot of these catalogue records when they were exported. Later edits in the archive do not change it. "
                + "Each record is copied whole, including read state, flags, colour, quality and checks."
        case .disclosureLimited:
            "A disclosure-limited snapshot for sharing. Each record was derived from the archive's when it was exported, "
                + "leaving out read state, flags, colour, quality, the checks on every field and any file-level field "
                + "this version does not recognise. A left-out field is not yet assessed here, not a recorded clear. "
                + "Descriptive fields, their evidence and unrecognised keys outside the file fields travel as written. "
                + "These are not the archive's own records, and later edits in the archive do not change them."
        }
        let manifest = Manifest(
            format: format, version: version, snapshot: true, contents: contents,
            omitted: contents == .disclosureLimited ? omittedFromSharing : [], createdAt: now, note: note,
            originName: reader.root.lastPathComponent, originRootInstanceID: reader.rootInstanceID,
            files: files, context: context)
        try staging.write(try manifest.encoded(), at: manifestName)
        return manifest
    }

    // MARK: - What goes in

    struct Plan {
        var order: [(path: String, role: Role)] = []
        var facts: [Data: ItemFacts.FileFacts] = [:]
    }

    static func closure(of selectedPaths: [String], in snapshot: CatalogueReader.Snapshot) throws -> Plan {
        var plan = Plan()
        func add(_ path: String, _ role: Role) throws {
            let key = Data(path.utf8)
            guard plan.facts[key] == nil else { return }
            switch snapshot.facts(at: path).file {
            case .success(let facts): plan.facts[key] = facts
            case .failure(let reason): throw Failure.unavailable(path: path, reason)
            }
            plan.order.append((path, role))
        }
        func resolved(_ result: Result<ItemFacts.DocumentFacts, ItemFacts.Unavailable>, at path: String) throws
            -> ItemFacts.DocumentFacts {
            switch result {
            case .success(let document): document
            case .failure(let reason): throw Failure.unavailable(path: path, reason)
            }
        }
        for path in selectedPaths { try add(path, .selected) }

        var next = 0
        while next < plan.order.count {
            let path = plan.order[next].path
            next += 1
            let record = plan.facts[Data(path.utf8)]!.pair.record
            for page in record.pages.sorted(by: { $0.physicalIndex < $1.physicalIndex }) {
                let item = snapshot.facts(at: path, physicalPageIndex: page.physicalIndex)
                try add(try resolved(item.document, at: path).owner.pair.occurrence.relativePath, .document)
                if let enclosure = item.enclosure {
                    try add(try resolved(enclosure, at: path).owner.pair.occurrence.relativePath, .enclosure)
                }
            }
            // The other members of a split document this file owns: the document is exported whole.
            let owned = Set(record.documents.filter { $0.ownerFileID == record.fileID }.map(\.id))
            guard !owned.isEmpty else { continue }
            guard snapshot.inventory.isComplete else { throw Failure.unavailable(path: path, .incompleteInventory) }
            // A file that could not be read may be a member, so the document cannot be shown to be whole.
            // An identified Suite PDF may still be a member when its companion is missing.
            for (key, result) in snapshot.files.sorted(by: { $0.key.lexicographicallyPrecedes($1.key) }) {
                switch result {
                case .success, .failure(.legacy): continue
                case .failure(.missing(.companion)) where snapshot.reads[key]?.identity == nil: continue
                case .failure(let reason): throw Failure.unavailable(path: String(decoding: key, as: UTF8.self), reason)
                }
            }
            let members = snapshot.files.values.compactMap { try? $0.get() }.filter { other in
                other.pair.record.fileID != record.fileID && other.pair.record.documents.contains {
                    owned.contains($0.id) && $0.ownerFileID == record.fileID
                }
            }
            for member in members.map(\.pair.occurrence.relativePath).sorted(by: { Data($0.utf8).lexicographicallyPrecedes(Data($1.utf8)) }) {
                try add(member, .document)
            }
        }
        return plan
    }

    // MARK: - Copying

    static func copy(_ facts: ItemFacts.FileFacts, role: Role, contents: Contents, from reader: CatalogueReader,
                     into staging: Staging) throws -> File {
        let occurrence = facts.pair.occurrence
        let path = occurrence.relativePath
        let folder = (path as NSString).deletingLastPathComponent
        do {
            return try reader.withOccurrence(occurrence) { _, parent, filename in
                try reader.withProvenPDF(filename, in: parent, at: occurrence, expectedBase: facts) { pdf, _ in
                    let companionName = CatalogueRecord.companionFilename(forPDFFilename: filename)
                    let json = try reader.directory.withFile(companionName, in: parent, artifact: .companion) {
                        try readSmall($0)
                    }
                    guard Data(SHA256.hash(data: json)) == facts.revision.companionSHA256 else { throw Failure.changed(path: path) }
                    let record = facts.pair.record
                    var exported = (json: json, revision: record.revision)
                    if contents == .disclosureLimited {
                        exported.revision = UUID()
                        exported.json = try sharingRecord(record, revision: exported.revision)
                    }
                    let pdfDigest = try copyFile(pdf, into: staging, at: path, expectedSize: nil)
                    try staging.write(exported.json, at: (folder as NSString).appendingPathComponent(companionName))
                    let preservation = try copyPreservation(of: record, beside: path, in: parent,
                                                            from: reader, into: staging)
                    return File(path: path, role: role, fileID: record.fileID, contentRevision: record.contentRevision,
                                revision: exported.revision, pdfSHA256: pdfDigest.base64EncodedString(),
                                companionSHA256: Data(SHA256.hash(data: exported.json)).base64EncodedString(),
                                preservation: preservation)
                }
            }
        } catch let failure as Failure {
            throw failure
        } catch is CancellationError {
            throw CancellationError()
        } catch ItemFacts.Unavailable.invalid(.pdf) {
            throw Failure.changed(path: path)
        } catch let reason as ItemFacts.Unavailable {
            throw Failure.unavailable(path: path, reason)
        }
    }

    /// The `Preservation/<document>/<file>/` map and originals beside the PDF, verified as they are copied.
    static func copyPreservation(of record: CatalogueRecord, beside path: String, in parent: CatalogueReadDirectory.Entry,
                                 from reader: CatalogueReader, into staging: Staging) throws -> [String] {
        guard let digest = record.preservationManifestSHA256 else { return [] }
        let base = (path as NSString).deletingLastPathComponent
        var documents: [UUID] = []
        for page in record.pages.sorted(by: { $0.physicalIndex < $1.physicalIndex }) where !documents.contains(page.documentID) {
            documents.append(page.documentID)
        }
        var copied: [String] = []
        for document in documents {
            let components = PreservationCopy.folderComponents(documentID: document, fileID: record.fileID)
            let relativeFolder = ([base].filter { !$0.isEmpty } + components).joined(separator: "/")
            do {
                try reader.directory.withParent(components[...], in: parent) { folder in
                    let map = try reader.directory.withFile(PreservationCopy.manifestName, in: folder, artifact: .companion) {
                        try readSmall($0)
                    }
                    guard Data(SHA256.hash(data: map)) == digest else { throw Failure.preservation(path: path) }
                    let manifest: PreservationCopy.Manifest
                    do {
                        try CatalogueJSON.check(map, maximumBytes: CatalogueRecord.maximumBytes)
                        manifest = try JSONDecoder().decode(PreservationCopy.Manifest.self, from: map)
                        try manifest.validate(against: record)
                    } catch {
                        throw Failure.preservation(path: path)
                    }
                    try staging.write(map, at: relativeFolder + "/" + PreservationCopy.manifestName)
                    copied.append(relativeFolder + "/" + PreservationCopy.manifestName)
                    for index in manifest.sources.indices {
                        let name = manifest.storedName(at: index)
                        let fingerprint = manifest.sources[index].fingerprint
                        let written: Data
                        do {
                            written = try reader.directory.withFile(name, in: folder, artifact: .companion) {
                                try copyFile($0, into: staging, at: relativeFolder + "/" + name,
                                             expectedSize: fingerprint.byteCount)
                            }
                        } catch let reason as ItemFacts.Unavailable {
                            if case .offline = reason { throw Failure.unavailable(path: path, .offline(.companion)) }
                            throw Failure.preservation(path: path)
                        }
                        guard written == fingerprint.sha256 else { throw Failure.preservation(path: path) }
                        copied.append(relativeFolder + "/" + name)
                    }
                }
            } catch ItemFacts.Unavailable.missing {
                continue
            }
        }
        guard !copied.isEmpty else { throw Failure.preservation(path: path) }
        return copied
    }

    /// Each folder record on the way from the root to every exported file, copied verbatim.
    static func copyContext(for paths: [String], from reader: CatalogueReader, into staging: Staging) throws -> [String] {
        var folders: [[String]] = [[]]
        for path in paths {
            let parts = (CatalogueReader.pathComponents(path) ?? []).dropLast()
            for depth in parts.indices.map({ $0 + 1 }) {
                let prefix = Array(parts.prefix(depth))
                if !folders.contains(prefix) { folders.append(prefix) }
            }
        }
        var copied: [String] = []
        var reading = metadataDirectory
        do {
            try reader.directory.withoutDownload {
                try reader.directory.withRoot(reader.root, expected: reader.rootIdentity) { root in
                    for folder in folders {
                        reading = (folder + [metadataDirectory]).joined(separator: "/")
                        do {
                            try reader.directory.withParent((folder + [metadataDirectory])[...], in: root) { metadata in
                                for name in contextNames {
                                    reading = (folder + [metadataDirectory, name]).joined(separator: "/")
                                    do {
                                        let bytes = try reader.directory.withFile(name, in: metadata, artifact: .companion) {
                                            try readSmall($0)
                                        }
                                        let relative = (folder + [metadataDirectory, name]).joined(separator: "/")
                                        try staging.write(bytes, at: relative)
                                        copied.append(relative)
                                    } catch ItemFacts.Unavailable.missing {
                                        continue
                                    }
                                }
                            }
                        } catch ItemFacts.Unavailable.missing {
                            continue
                        }
                    }
                }
            }
        } catch let reason as ItemFacts.Unavailable {
            throw Failure.unavailable(path: reading, reason)
        }
        return copied
    }

    /// The companion a sharing copy carries: `record` without its personal state, under `revision` with no
    /// parents, since it is not part of the archive record's history. Other values keep their wire form.
    static func sharingRecord(_ record: CatalogueRecord, revision: UUID) throws -> Data {
        func unchecked(_ envelope: Data) throws -> Data {
            guard envelope.first == UInt8(ascii: "{") else { return envelope }
            var field = try CatalogueJSON.Object(envelope)
            field["checkedRevision"] = nil
            return try field.encoded()
        }
        func unchecked(fields raw: Data, keeping keep: (String) -> Bool) throws -> Data {
            var fields = try CatalogueJSON.Object(raw)
            for key in Array(fields.keys) {
                fields[key] = keep(key) ? try unchecked(fields[key]!) : nil
            }
            return try fields.encoded()
        }
        var root = try CatalogueJSON.Object(record.originalJSON)
        guard let fileFields = root["fileFields"], let rawDocuments = root["documents"] else {
            throw CatalogueRecord.Invalid.inconsistentRecord
        }
        root["fileFields"] = try unchecked(fields: fileFields, keeping: sharedFileFields.contains)
        var documents = try CatalogueJSON.entries(in: rawDocuments)
        for index in documents.indices {
            var document = try CatalogueJSON.Object(documents[index])
            guard let fields = document["fields"], fields.first == UInt8(ascii: "{") else { continue }
            document["fields"] = try unchecked(fields: fields) { _ in true }
            documents[index] = try document.encoded()
        }
        root["documents"] = CatalogueJSON.array(documents)
        let encoder = JSONEncoder()
        root["revision"] = try encoder.encode(revision)
        root["parents"] = try encoder.encode([UUID]())
        return try CatalogueRecord(json: root.encoded()).originalJSON
    }

    // MARK: - Verification

    /// Read the staged folder back as its own root: the same files, records and document owners. A sharing
    /// copy's records must be exactly what `sharingRecord` derives from the archive's under their new revisions.
    static func verify(_ manifest: Manifest, at staging: URL, against source: CatalogueReader.Snapshot,
                       identify: @escaping CatalogueReader.IdentifyPDF) throws {
        var expected: [Data: (facts: UUID, companionSHA256: Data)] = [:]
        for file in manifest.files {
            let failure = Failure.verification(path: file.path)
            guard let original = try? source.facts(at: file.path).file.get(),
                  let digest = Data(base64Encoded: file.companionSHA256) else { throw failure }
            switch manifest.contents {
            case .wholeRecords:
                guard file.revision == original.revision.facts, digest == original.revision.companionSHA256 else { throw failure }
            case .disclosureLimited:
                guard file.revision != original.revision.facts,
                      let derived = try? sharingRecord(original.pair.record, revision: file.revision),
                      Data(SHA256.hash(data: derived)) == digest else { throw failure }
            }
            expected[Data(file.path.utf8)] = (file.revision, digest)
        }
        let check = try CatalogueReader(grantedRoot: staging, rootInstanceID: UUID(), mode: .adopted, identifyPDF: identify)
        let copy = check.discover()
        guard copy.inventory.isComplete, Set(copy.inventory.relativePDFPaths.map { Data($0.utf8) }) == Set(expected.keys) else {
            throw Failure.verification(path: manifest.files.first?.path ?? "")
        }
        for file in manifest.files {
            let failure = Failure.verification(path: file.path)
            guard let exported = try? copy.facts(at: file.path).file.get(),
                  let original = try? source.facts(at: file.path).file.get(),
                  let want = expected[Data(file.path.utf8)],
                  exported.revision.companionSHA256 == want.companionSHA256,
                  exported.revision.fileID == original.revision.fileID,
                  exported.revision.content == original.revision.content,
                  exported.revision.facts == want.facts else { throw failure }
            let record = original.pair.record
            for page in record.pages {
                let there = copy.facts(at: file.path, physicalPageIndex: page.physicalIndex)
                let here = source.facts(at: file.path, physicalPageIndex: page.physicalIndex)
                guard sameDocument(there.document, here.document, expected) else { throw failure }
                switch (there.enclosure, here.enclosure) {
                case (nil, nil): break
                case (let a?, let b?): guard sameDocument(a, b, expected) else { throw failure }
                default: throw failure
                }
            }
            if !file.preservation.isEmpty, record.documents.count == 1 {
                let occurrence = CatalogueAssociation.Occurrence(rootInstanceID: check.rootInstanceID, relativePath: file.path)
                for page in record.pages where page.sourcePageID != nil {
                    guard (try? PreservationCopy.status(in: check, at: occurrence, physicalPageIndex: page.physicalIndex)) != nil
                    else { throw failure }
                }
            }
        }
    }

    /// `a` read from the copy and `b` from the archive name the same document and owner file, and the copy's
    /// owner is the exported record `expected` lists for it.
    private static func sameDocument(_ a: Result<ItemFacts.DocumentFacts, ItemFacts.Unavailable>,
                                     _ b: Result<ItemFacts.DocumentFacts, ItemFacts.Unavailable>,
                                     _ expected: [Data: (facts: UUID, companionSHA256: Data)]) -> Bool {
        guard let a = try? a.get(), let b = try? b.get() else { return false }
        let path = Data(a.owner.pair.occurrence.relativePath.utf8)
        guard let want = expected[path] else { return false }
        return a.document.id == b.document.id && a.owner.revision.fileID == b.owner.revision.fileID
            && a.owner.revision.facts == want.facts && a.owner.revision.companionSHA256 == want.companionSHA256
            && path == Data(b.owner.pair.occurrence.relativePath.utf8)
    }

    // MARK: - Files

    /// The destination must be new and its folder must not be the archive or lie inside it. Ancestors are
    /// compared by device and inode, so a link, another spelling or a different letter case cannot hide the archive.
    static func checkDestination(_ destination: URL, archive: URL) throws {
        guard destination.isFileURL, !destination.lastPathComponent.isEmpty else { throw Failure.destinationUnavailable }
        var info = stat()
        guard lstat(destination.path, &info) != 0, errno == ENOENT else { throw Failure.destinationExists }
        try checkOutside(destination.deletingLastPathComponent(), archive: archive)
    }

    /// `folder` is not the archive and does not lie inside it, compared by device and inode up to `/`.
    static func checkOutside(_ folder: URL, archive: URL) throws {
        var root = stat()
        guard stat(archive.path, &root) == 0 else { throw Failure.destinationUnavailable }
        var folder = folder.resolvingSymlinksInPath()
        while true {
            var current = stat()
            guard stat(folder.path, &current) == 0 else { throw Failure.destinationUnavailable }
            if current.st_dev == root.st_dev, current.st_ino == root.st_ino { throw Failure.destinationInsideArchive }
            guard folder.path != "/" else { return }
            let up = folder.deletingLastPathComponent().resolvingSymlinksInPath()
            if up.path == folder.path { return }
            folder = up
        }
    }

    static func readSmall(_ entry: CatalogueReadDirectory.Entry) throws -> Data {
        guard entry.info.st_size <= CatalogueRecord.maximumBytes else { throw ItemFacts.Unavailable.invalid(.companion) }
        var bytes = Data()
        var offset: off_t = 0
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            let count = buffer.withUnsafeMutableBytes { pread(entry.descriptor, $0.baseAddress, $0.count, offset) }
            guard count >= 0 else { throw ItemFacts.Unavailable.invalid(.companion) }
            if count == 0 { break }
            bytes.append(contentsOf: buffer[0..<count])
            offset += off_t(count)
            guard bytes.count <= CatalogueRecord.maximumBytes else { throw ItemFacts.Unavailable.invalid(.companion) }
        }
        guard off_t(bytes.count) == entry.info.st_size else { throw ItemFacts.Unavailable.invalid(.companion) }
        return bytes
    }

    /// Copy from offset zero of an open, verified file into a new staged file. Returns the SHA-256 of what was written.
    /// A read that does not match the opened file's size reports `invalid(.pdf)`, which the caller names.
    static func copyFile(_ entry: CatalogueReadDirectory.Entry, into staging: Staging, at relative: String,
                         expectedSize: Int64?) throws -> Data {
        if let expectedSize, entry.info.st_size != off_t(expectedSize) { throw ItemFacts.Unavailable.invalid(.pdf) }
        let output = try staging.create(relative)
        defer { close(output) }
        var hash = SHA256()
        var offset: off_t = 0
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            try Task.checkCancellation()
            let count = buffer.withUnsafeMutableBytes { pread(entry.descriptor, $0.baseAddress, $0.count, offset) }
            guard count >= 0 else { throw ItemFacts.Unavailable.invalid(.pdf) }
            if count == 0 { break }
            try buffer.withUnsafeBytes { raw in
                var written = 0
                while written < count {
                    let step = Darwin.write(output, raw.baseAddress! + written, count - written)
                    guard step > 0 else { throw Failure.destinationUnavailable }
                    written += step
                }
            }
            hash.update(data: buffer[0..<count])
            offset += off_t(count)
        }
        guard offset == entry.info.st_size else { throw ItemFacts.Unavailable.invalid(.pdf) }
        guard fsync(output) == 0 else { throw Failure.destinationUnavailable }
        return Data(hash.finalize())
    }

    // MARK: - The destination folder (S-201)

    /// The folder the export is created in, held open from the check to publication. The staged copy is created,
    /// filled and published relative to this descriptor, so a path that changes after the check cannot send a write
    /// elsewhere. `recheck` runs before staging, before the copy is read back, and on both sides of publication.
    final class DestinationFolder {
        let descriptor: Int32
        let name: String
        private let chosen: URL
        private let archive: URL
        private let identity: (dev: dev_t, ino: ino_t)

        init(_ destination: URL, archive: URL) throws {
            chosen = destination.deletingLastPathComponent()
            name = destination.lastPathComponent
            self.archive = archive
            let fd = Darwin.open(chosen.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            var info = stat()
            guard fd >= 0, fstat(fd, &info) == 0 else {
                if fd >= 0 { close(fd) }
                throw Failure.destinationUnavailable
            }
            descriptor = fd
            identity = (info.st_dev, info.st_ino)
            try recheck()
        }

        deinit { close(descriptor) }

        /// The folder's real location is outside the archive, and the chosen path still names it.
        func recheck() throws {
            guard let real = CatalogueExport.path(of: descriptor) else { throw Failure.destinationUnavailable }
            try checkOutside(URL(fileURLWithPath: real, isDirectory: true), archive: archive)
            try checkOutside(chosen, archive: archive)
            var named = stat()
            guard stat(chosen.path, &named) == 0, named.st_dev == identity.dev, named.st_ino == identity.ino else {
                throw Failure.destinationUnavailable
            }
        }

        /// A new hidden folder beside the destination, opened without following a link.
        func makeStaging() throws -> Staging {
            let stagingName = ".archivesuite-export-\(UUID().uuidString)"
            guard mkdirat(descriptor, stagingName, 0o755) == 0 else { throw Failure.destinationUnavailable }
            let fd = openat(descriptor, stagingName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            var info = stat()
            guard fd >= 0, fstat(fd, &info) == 0 else {
                if fd >= 0 { close(fd) }
                unlinkat(descriptor, stagingName, AT_REMOVEDIR)
                throw Failure.destinationUnavailable
            }
            // Each file the copy creates rechecks first, so a move into the archive meanwhile stops it at once.
            return Staging(descriptor: fd, name: stagingName, identity: (info.st_dev, info.st_ino)) { [unowned self] in
                try recheck()
            }
        }

        /// Give the staged folder the destination's name without replacing anything. If the folder turns out to
        /// have moved into the archive in the instant before the rename, the published copy is removed again.
        func publish(_ staging: Staging) throws {
            try recheck()
            guard staging.isEntry(staging.name, in: descriptor) else { throw Failure.destinationUnavailable }
            guard renameatx_np(descriptor, staging.name, descriptor, name, UInt32(RENAME_EXCL)) == 0 else {
                throw errno == EEXIST ? Failure.destinationExists : Failure.destinationUnavailable
            }
            do {
                try recheck()
            } catch Failure.destinationInsideArchive {
                removeTree(name, in: descriptor, expected: staging.identity)
                throw Failure.destinationInsideArchive
            } catch {
                // Published outside the archive; the folder was only renamed or replaced at the chosen path since.
            }
        }

        /// Remove an unpublished staged folder, only while its name here is still that folder.
        func remove(_ staging: Staging) {
            removeTree(staging.name, in: descriptor, expected: staging.identity)
        }
    }

    /// The staged copy, open as a directory. Every file and folder in it is made relative to this descriptor, one
    /// component at a time, without following a link and without replacing anything.
    final class Staging {
        let descriptor: Int32
        let name: String
        let identity: (dev: dev_t, ino: ino_t)
        private let recheck: () throws -> Void

        init(descriptor: Int32, name: String, identity: (dev: dev_t, ino: ino_t), recheck: @escaping () throws -> Void) {
            self.descriptor = descriptor
            self.name = name
            self.identity = identity
            self.recheck = recheck
        }

        deinit { close(descriptor) }

        /// A new file at `relative`, with any missing folders on the way. The caller closes it.
        func create(_ relative: String) throws -> Int32 {
            let parts = relative.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard let file = parts.last, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
                throw Failure.destinationUnavailable
            }
            try recheck()
            var folder = dup(descriptor)
            guard folder >= 0 else { throw Failure.destinationUnavailable }
            defer { close(folder) }
            for part in parts.dropLast() {
                guard mkdirat(folder, part, 0o755) == 0 || errno == EEXIST else { throw Failure.destinationUnavailable }
                let next = openat(folder, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard next >= 0 else { throw Failure.destinationUnavailable }
                close(folder)
                folder = next
            }
            let output = openat(folder, file, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
            guard output >= 0 else { throw Failure.destinationUnavailable }
            return output
        }

        func write(_ data: Data, at relative: String) throws {
            let output = try create(relative)
            defer { close(output) }
            try data.withUnsafeBytes { raw in
                var written = 0
                while written < raw.count {
                    let step = Darwin.write(output, raw.baseAddress! + written, raw.count - written)
                    if step < 0, errno == EINTR { continue }
                    guard step > 0 else { throw Failure.destinationUnavailable }
                    written += step
                }
            }
        }

        /// Where the staged folder is now, to read it back as its own root.
        func location() throws -> URL {
            guard let path = CatalogueExport.path(of: descriptor) else { throw Failure.destinationUnavailable }
            return URL(fileURLWithPath: path, isDirectory: true)
        }

        /// `path` leads to this folder.
        func isNamed(by path: String) -> Bool {
            var info = stat()
            return stat(path, &info) == 0 && info.st_dev == identity.dev && info.st_ino == identity.ino
        }

        /// `entry` in `parent` is this folder itself, not a link or another item put in its place.
        func isEntry(_ entry: String, in parent: Int32) -> Bool {
            var info = stat()
            return fstatat(parent, entry, &info, AT_SYMLINK_NOFOLLOW) == 0
                && info.st_dev == identity.dev && info.st_ino == identity.ino
        }
    }

    static func path(of descriptor: Int32) -> String? {
        var bytes = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &bytes) == 0 else { return nil }
        return bytes.withUnsafeBufferPointer { String(validatingCString: $0.baseAddress!) }
    }

    /// Remove `name` in `parent` and everything under it through descriptors only: a link is removed, never followed.
    /// With `expected`, nothing is removed unless `name` opens as that very folder.
    static func removeTree(_ name: String, in parent: Int32, expected: (dev: dev_t, ino: ino_t)? = nil) {
        let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            if expected == nil { unlinkat(parent, name, 0) }
            return
        }
        if let expected {
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_dev == expected.dev, info.st_ino == expected.ino else {
                close(fd)
                return
            }
        }
        guard let directory = fdopendir(fd) else {
            close(fd)
            return
        }
        var names: [String] = []
        while let entry = readdir(directory) {
            let child = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            if child != ".", child != ".." { names.append(child) }
        }
        for child in names { removeTree(child, in: dirfd(directory)) }
        closedir(directory)
        unlinkat(parent, name, AT_REMOVEDIR)
    }
}
