import CryptoKit
import Foundation
import VisionOCRKit

// Scanned PDFs mode's mid-book crash-resume (W52.proc-pdf-spreads-and-resume; plan `execution-plans/scanned-pdf-mode.md`
// §4 Stage 5). Every page a page reader reads is journalled as it is read, so a run that is cancelled, crashes or loses
// power picks up at the first unread page instead of paying for the whole book again. A journal is keyed by the source's
// SHA-256 and size and by a fingerprint of every setting a reading depends on, so a changed file or a changed reader
// never reuses a reading made for something else. It lives in a backup-excluded folder (`_NoBackup`, the owner's
// CrashPlan rule) and is deleted only after the result has been published and read back (`ScannedPDFEngine.publish`).
//
// Built-in reader runs that write a searchable PDF keep the engine's whole-file recognition (in `CompressedDocument.write`'s
// helper processes when files run side by side, else in-process) and journal each page's recognition as it is
// finished (`ScannedPDFRecognisedPage`, W52.proc-pdf-resume-helper), so a file stopped in a multi-file run resumes
// alone and the other way round; a fingerprint with `wholeFileRecognition` keeps those journals apart from page-reader
// ones. Built-in Extract text runs read page by page and journal `ScannedPDFCheckpointPage`s
// (W52.proc-pdf-resume-builtin).

/// One page as it was read: the reading and the placement the engine writes from it.
struct ScannedPDFCheckpointPage: Codable, Sendable {
    static let version = 1

    var version = ScannedPDFCheckpointPage.version
    let number: Int
    let text: String?
    let handwritten: Bool
    let width: Int, height: Int
    let aligned: TextLayer.Lines?
    let vision: TextLayer.Lines?
    var readerName: String? = nil
}

/// One page as the engine's whole-file recognition read it (`CompressedDocument.write`'s `onPageRecognised`): its
/// encoding is the engine's own, handed back unread on resume (W52.proc-pdf-resume-helper).
struct ScannedPDFRecognisedPage: Codable, Sendable {
    var version = ScannedPDFCheckpointPage.version
    let number: Int
    let recognition: Data
}

/// What a journal is for: the source's bytes and the settings its readings depend on.
struct ScannedPDFCheckpointKey: Equatable, Sendable {
    let sourceSHA256: String
    let sourceBytes: Int64
    /// Sorted-keys JSON of the settings that change a page's reading or placement.
    let fingerprint: String

    /// The content and reading settings, before distinguishing copies of the source.
    var digest: String {
        let joined = sourceSHA256 + ":" + String(sourceBytes) + ":" + fingerprint
        return SHA256.hash(data: Data(joined.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The settings a page's reading depends on (the owner-approved list in the plan's Stage 5; spelling and context
    /// only while the built-in reader reads a page, the one reader that uses it, S-342), plus the reader's name
    /// and the approved split plan, and whether the pages are drawn whole-sheet for a rebuild (`CompressedDocument.willRebuild`,
    /// which also turns on JBIG2 and the picture settings) or as shown. Destination, output folder, file-size and extras settings are left out: changing
    /// them does not change a reading, so it does not cost the journal.
    static func fingerprint(settings s: ScannedPDFSettings, readerName: String,
                            readerIdentity: String = "", pageKindReaders: [String: String] = [:],
                            pageKindVersion: String? = nil,
                            spreads: ScannedPDFSpreadPlan?, rebuild: Bool,
                            wholeFileRecognition: Bool = false) -> String {
        struct Fingerprint: Encodable {
            let schema: Int
            let readerTag: String
            let readerName: String
            let readerIdentity: String
            let pageKindReaders: [String: String]?
            let pageKindVersion: String?
            let languageCorrection: Bool?
            let splitFacingSpreads: Bool
            let spreads: ScannedPDFSpreadPlan?
            let rebuildImages: Bool
            let rebuildMode: String
            let joinHyphenated: Bool
            let outputMode: String
            let textFormat: String
            let drawsWholeSheet: Bool
            /// The engine's own recognition, journalled page by page (helper runs); nil, and so absent, otherwise.
            let wholeFileRecognition: Bool?
        }
        let value = Fingerprint(schema: ScannedPDFCheckpointPage.version, readerTag: s.readerTag, readerName: readerName,
                                readerIdentity: readerIdentity,
                                pageKindReaders: pageKindReaders.isEmpty ? nil : pageKindReaders,
                                pageKindVersion: pageKindReaders.isEmpty ? nil : pageKindVersion,
                                languageCorrection: s.readsAnyPageBuiltIn ? s.languageCorrection : nil,
                                splitFacingSpreads: s.splitFacingSpreads,
                                spreads: spreads?.isEmpty == false ? spreads : nil, rebuildImages: s.rebuildImages,
                                rebuildMode: String(describing: s.rebuildMode), joinHyphenated: s.joinHyphenated,
                                outputMode: s.outputMode.rawValue, textFormat: s.textFormat.fileExtension,
                                drawsWholeSheet: rebuild,
                                wholeFileRecognition: wholeFileRecognition ? true : nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// The SHA-256 and size of `url`, streamed a megabyte at a time.
    static func hash(_ url: URL, isCancelled: () -> Bool = { false }) throws -> (sha256: String, bytes: Int64) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        var total: Int64 = 0
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            if isCancelled() { throw CancellationError() }
            hasher.update(data: chunk)
            total += Int64(chunk.count)
        }
        return (hasher.finalize().map { String(format: "%02x", $0) }.joined(), total)
    }
}

/// The folder of journals. `standard` is the app's; tests hand in a scratch root.
final class ScannedPDFCheckpointStore: @unchecked Sendable {
    struct Manifest: Codable, Sendable {
        var version = ScannedPDFCheckpointPage.version
        /// The on-disk folder name, including a unique suffix for new journals.
        let digest: String
        var sourcePath: String
        let sourceSHA256: String
        let sourceBytes: Int64
        let fingerprint: String
        let pageCount: Int
        let created: Date
        var updated: Date
    }

    /// An unfinished journal, for the mode's "Resume unfinished…" notice.
    struct Summary: Equatable, Sendable {
        let source: URL
        let pagesRead: Int
        let pageCount: Int
        let updated: Date
    }

    static let abandonedAfter: TimeInterval = 30 * 24 * 60 * 60
    static let manifestName = "manifest.json"

    private enum OpenFailure: LocalizedError {
        case sourceInUse

        var errorDescription: String? { "Another run is already saving progress for this PDF." }
    }

    let root: URL
    private let lock = NSLock()
    /// Folder digest to source path. A live handle owns its journal until it goes out of scope.
    private var activeSources: [String: String] = [:]

    init(root: URL) {
        self.root = root
    }

    /// `~/Library/Application Support/ArchiveProcessor/ScannedPDFCheckpoints_NoBackup/`.
    static let standard: ScannedPDFCheckpointStore = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return ScannedPDFCheckpointStore(root: support.appendingPathComponent("ArchiveProcessor", isDirectory: true)
            .appendingPathComponent("ScannedPDFCheckpoints_NoBackup", isDirectory: true))
    }()

    /// Opens this source's journal, keeping simultaneous copies of identical PDF bytes separate.
    func open(_ key: ScannedPDFCheckpointKey, source: URL, pageCount: Int, now: Date = Date()) throws -> ScannedPDFCheckpoint {
        lock.lock()
        defer { lock.unlock() }
        let sourceKey = Self.sourceKey(source)
        guard !activeSources.values.contains(sourceKey) else { throw OpenFailure.sourceInUse }

        let fm = FileManager.default
        if !fm.fileExists(atPath: root.path) {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            ProcessorScratch.excludeFromBackup(root)
        }
        let inactive = manifests().filter { folder, _ in activeSources[folder.lastPathComponent] == nil }
        let matching = inactive.compactMap { _, manifest -> Manifest? in
            guard let manifest, manifest.pageCount == pageCount, manifest.sourceSHA256 == key.sourceSHA256,
                  manifest.sourceBytes == key.sourceBytes, manifest.fingerprint == key.fingerprint else { return nil }
            return manifest
        }
        // A unique journal whose source disappeared can follow a moved PDF. This also accepts legacy journals,
        // which were named for content alone, without borrowing progress from another existing copy.
        let sameSource = matching.first { Self.sourceKey(URL(fileURLWithPath: $0.sourcePath)) == sourceKey }
        let moved = matching.filter { !fm.fileExists(atPath: $0.sourcePath) }
        let saved = sameSource ?? (moved.count == 1 ? moved.first : nil)
        let digest = saved?.digest ?? (key.digest + "-" + UUID().uuidString)
        let folder = root.appendingPathComponent(digest, isDirectory: true)

        var manifest = saved ?? Manifest(digest: digest, sourcePath: source.path, sourceSHA256: key.sourceSHA256,
                                         sourceBytes: key.sourceBytes, fingerprint: key.fingerprint,
                                         pageCount: pageCount, created: now, updated: now)
        if saved == nil {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        }
        manifest.sourcePath = source.path
        manifest.updated = now
        try Self.write(manifest, in: folder)
        activeSources[digest] = sourceKey
        // A changed source or changed settings supersede earlier progress for this file alone.
        for (other, old) in inactive where other.lastPathComponent != digest {
            if let old, Self.sourceKey(URL(fileURLWithPath: old.sourcePath)) == sourceKey {
                try? fm.removeItem(at: other)
            }
        }
        return ScannedPDFCheckpoint(folder: folder, manifest: manifest, store: self)
    }

    private static func sourceKey(_ source: URL) -> String {
        // Preserve filename case: a case-sensitive volume can hold two distinct copies named A.pdf and a.pdf.
        source.standardizedFileURL.resolvingSymlinksInPath().path
    }

    fileprivate func remove(_ folder: URL) {
        lock.withLock { try? FileManager.default.removeItem(at: folder) }
    }

    fileprivate func release(_ folder: URL) {
        lock.withLock { activeSources[folder.lastPathComponent] = nil }
    }

    /// Every journal with at least one page read, newest first.
    func unfinished() -> [Summary] {
        lock.lock()
        defer { lock.unlock() }
        return manifests().compactMap { folder, manifest -> Summary? in
            guard let manifest else { return nil }
            let read = ScannedPDFCheckpoint.pageNumbers(in: folder).count
            guard read > 0 else { return nil }
            return Summary(source: URL(fileURLWithPath: manifest.sourcePath), pagesRead: read,
                           pageCount: manifest.pageCount, updated: manifest.updated)
        }.sorted { $0.updated > $1.updated }
    }

    /// Deletes journals not used for `abandonedAfter` (an unreadable one by its folder's date). Never makes the root.
    func prune(now: Date = Date(), olderThan age: TimeInterval = ScannedPDFCheckpointStore.abandonedAfter) {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        for (folder, manifest) in manifests() where activeSources[folder.lastPathComponent] == nil {
            let last = manifest?.updated
                ?? (try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                ?? .distantPast
            if now.timeIntervalSince(last) > age { try? fm.removeItem(at: folder) }
        }
    }

    // MARK: Files

    /// Each journal folder under the root, with its manifest when it reads.
    private func manifests() -> [(URL, Manifest?)] {
        guard let folders = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]) else { return [] }
        return folders.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map { ($0, Self.manifest(in: $0)) }
    }

    static func manifest(in folder: URL) -> Manifest? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(manifestName)),
              let manifest = try? decoder.decode(Manifest.self, from: data),
              manifest.version == ScannedPDFCheckpointPage.version,
              manifest.digest == folder.lastPathComponent else { return nil }
        return manifest
    }

    static func write(_ manifest: Manifest, in folder: URL) throws {
        try encoder.encode(manifest).write(to: folder.appendingPathComponent(manifestName), options: .atomic)
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

/// One file's journal: a manifest and one JSON file a page, each written atomically.
final class ScannedPDFCheckpoint: @unchecked Sendable {
    let folder: URL
    let manifest: ScannedPDFCheckpointStore.Manifest
    private let store: ScannedPDFCheckpointStore?

    init(folder: URL, manifest: ScannedPDFCheckpointStore.Manifest, store: ScannedPDFCheckpointStore? = nil) {
        self.folder = folder
        self.manifest = manifest
        self.store = store
    }

    deinit { store?.release(folder) }

    /// The page as journalled; nil when it was not read, or its file does not read back whole (it is read again).
    func page(_ number: Int) -> ScannedPDFCheckpointPage? {
        guard let data = try? Data(contentsOf: Self.url(for: number, in: folder)),
              let page = try? ScannedPDFCheckpointStore.decoder.decode(ScannedPDFCheckpointPage.self, from: data),
              page.version == ScannedPDFCheckpointPage.version, page.number == number else { return nil }
        return page
    }

    /// A page the engine's whole-file recognition journalled; nil when it was not, or does not read back whole.
    func recognised(_ number: Int) -> ScannedPDFRecognisedPage? {
        guard let data = try? Data(contentsOf: Self.url(for: number, in: folder)),
              let page = try? ScannedPDFCheckpointStore.decoder.decode(ScannedPDFRecognisedPage.self, from: data),
              page.version == ScannedPDFCheckpointPage.version, page.number == number else { return nil }
        return page
    }

    func save(_ page: ScannedPDFRecognisedPage) throws {
        try ScannedPDFCheckpointStore.encoder.encode(page).write(to: Self.url(for: page.number, in: folder),
                                                                  options: .atomic)
    }

    func save(_ page: ScannedPDFCheckpointPage) throws {
        try ScannedPDFCheckpointStore.encoder.encode(page).write(to: Self.url(for: page.number, in: folder),
                                                                  options: .atomic)
    }

    /// Deletes the journal. Only after the file's result has been published and read back.
    func remove() {
        if let store {
            store.remove(folder)
        } else {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    var pagesRead: [Int] { Self.pageNumbers(in: folder) }

    static func url(for number: Int, in folder: URL) -> URL {
        folder.appendingPathComponent(String(format: "page-%05d.json", number))
    }

    static func pageNumbers(in folder: URL) -> [Int] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { name -> Int? in
            guard name.hasPrefix("page-"), name.hasSuffix(".json") else { return nil }
            return Int(name.dropFirst(5).dropLast(5))
        }.sorted()
    }
}
