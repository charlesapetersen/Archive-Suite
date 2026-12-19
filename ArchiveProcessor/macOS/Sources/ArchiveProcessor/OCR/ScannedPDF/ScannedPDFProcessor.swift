import Combine
import CoreGraphics
import Foundation
import ProcessorCore
import VisionOCRKit

/// What a resolved reader hands to `ScannedPDFProcessor` for a run: its name, whether it uses Vision OCR's built-in
/// whole-document recognition (`pageReader == nil`), the per-page reader closure, and a stage wrapper that keeps a
/// downloaded local model resident for the run.
struct ScannedPDFRunRoute: Sendable {
    typealias StageWrapper = @Sendable (@Sendable () async -> Void) async -> Void

    let name: String
    let builtIn: Bool
    let pageReader: ScannedPDFEngine.PageReader?
    let withStage: StageWrapper
    /// The resolved reader and its prompt (part of a crash-resume journal's key).
    let identity: String

    init(name: String, builtIn: Bool, pageReader: ScannedPDFEngine.PageReader?, identity: String? = nil,
         withStage: @escaping StageWrapper = { body in await body() }) {
        self.name = name
        self.builtIn = builtIn
        self.pageReader = pageReader
        self.identity = identity ?? name
        self.withStage = withStage
    }
}

/// Scanned PDFs mode's run coordinator (W52.proc-pdf-engine; plan `execution-plans/scanned-pdf-mode.md` §4 Stage 4):
/// the file list, Start / Cancel / Retry Failed, digital-text prompting, destination reservation and concurrency.
///
/// The app wires `resolveRoute`, `makeLinker` and `reveal` in `ScannedPDFReaderRoute.swift` (`PageReaders.reader`,
/// `LocalModelSupervisor.serving.withInstalledStage`, `PDFNoteLinkWriter.linkedCandidate`, `NSWorkspace`); unit tests
/// inject fakes directly against this class. Outputs carry nothing of Archive Reader's.
@MainActor
final class ScannedPDFProcessor: ObservableObject {
    enum DigitalTextChoice: Equatable, Sendable {
        case proceed, skip
        /// Remember the decision for every remaining file in this run.
        case proceedAll, skipAll
    }

    typealias RouteResolver = @MainActor (String) throws -> ScannedPDFRunRoute
    /// Returns the page's confident routing kind (one of `ScannedPDFSettings.overridablePageKinds`), or nil when
    /// unclassified or below `PageKindRouting.minimumConfidence`.
    typealias PageClassifier = @Sendable (CGImage) async -> PageKindName?
    typealias LinkerFactory = @Sendable (ScannedPDFSettings, RunControl) -> ScannedPDFEngine.Linker?
    typealias EngineRunner = @Sendable (
        ScannedPDFEngine.Request, RunControl, ScannedPDFEngine.PageReader?, ScannedPDFEngine.Linker?,
        @escaping @Sendable (Double) -> Void
    ) async -> ScannedPDFEngine.Outcome

    @Published private(set) var jobs: [ScannedPDFJob] = []
    /// Files from the last drop that were not PDFs.
    @Published private(set) var ignored: [URL] = []
    @Published private(set) var isRunning = false

    /// Asked before a file that already has selectable text when `warnDigitalText` is on; nil proceeds.
    var digitalTextPrompt: ((ScannedPDFJob) async -> DigitalTextChoice)?
    /// Shown the facing-page spreads found in a file when `splitFacingSpreads` is on (the mode's review sheet); returns
    /// the zero-based pages to split, the rest kept whole. Nil splits every spread found.
    var spreadReview: ((ScannedPDFJob, ScannedPDFSpreadPlan) async -> Set<Int>)?

    private var passwords: [UUID: String] = [:]
    /// Bumped by `clear()` and `cancel()`, so an `addCollecting` walk that started before either adds nothing.
    private var intakeGeneration = 0
    private var control: RunControl?
    private var runTask: Task<Void, Never>?
    private let resolveRoute: RouteResolver
    private let classifyPage: PageClassifier
    private let pageKindVersion: String?
    private let makeLinker: LinkerFactory
    private let runFile: EngineRunner
    private let helperAvailable: () -> Bool
    private let splitWorkRoot: URL?
    private let reveal: ([URL]) -> Void
    /// Where page readings are journalled for crash-resume; nil keeps no journal.
    let checkpoints: ScannedPDFCheckpointStore?

    init(resolveRoute: @escaping RouteResolver,
         classifyPage: @escaping PageClassifier = { _ in nil },
         pageKindVersion: String? = nil,
         makeLinker: @escaping LinkerFactory = { _, _ in nil },
         runFile: @escaping EngineRunner = { request, control, reader, linker, progress in
             await ScannedPDFEngine.run(request, control: control, reader: reader, linker: linker, progress: progress)
         },
         helperAvailable: @escaping () -> Bool = { CompressedDocument.isHelperAvailable },
         reveal: @escaping ([URL]) -> Void = { _ in },
         checkpoints: ScannedPDFCheckpointStore? = .standard,
         splitWorkRoot: URL? = nil) {
        self.resolveRoute = resolveRoute
        self.classifyPage = classifyPage
        self.pageKindVersion = pageKindVersion
        self.makeLinker = makeLinker
        self.runFile = runFile
        self.helperAvailable = helperAvailable
        self.reveal = reveal
        self.checkpoints = checkpoints
        self.splitWorkRoot = splitWorkRoot
        Self.lists.append(WeakList(self))
    }

    // MARK: Quitting (S-341)

    private final class WeakList {
        weak var value: ScannedPDFProcessor?
        init(_ value: ScannedPDFProcessor) { self.value = value }
    }
    /// Weak, so a closed window's list is not kept alive for the life of the app.
    private static var lists: [WeakList] = []
    /// All windows starting during the sweep wait before creating split PDFs of their own.
    private static var splitCleanup: Task<Void, Never>?
    /// True from a quit's Stop and Quit until its runs have ended, so a second ⌘Q meanwhile is not asked again.
    private(set) static var isStoppingForQuit = false

    /// Every list with a run going, for the quit gate.
    static var running: [ScannedPDFProcessor] {
        lists.removeAll { $0.value == nil }
        return lists.compactMap(\.value).filter(\.isRunning)
    }

    /// Stops every run for a quit, then calls `done` once each has wound down (its staging folder and split copy
    /// removed, its children stopped), with true, or with false once `timeout` has passed.
    static func stopAllForQuit(timeout: Duration = .seconds(10), done: @escaping @MainActor (Bool) -> Void) {
        let runs = running
        isStoppingForQuit = true
        runs.forEach { $0.cancel() }
        Task { @MainActor in
            let deadline = ContinuousClock.now + timeout
            while runs.contains(where: \.isRunning), ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(50))
            }
            isStoppingForQuit = false
            done(!runs.contains(where: \.isRunning))
        }
    }

    var hasRetryable: Bool { !isRunning && jobs.contains { $0.status.isRetryable } }

    // MARK: The list

    /// Adds the PDFs in `urls`. A file already in the list that was cancelled or failed goes back in the queue, so
    /// "Resume unfinished…" (which adds the stopped files again) resumes it rather than dropping it as a duplicate
    /// (S-338); a file waiting for its password, finished or skipped is left as it is (`resumeCollecting` also queues a
    /// skipped one, S-369).
    func add(_ urls: [URL]) {
        add(ScannedPDFIntake.collect(urls))
    }

    /// `add(_:)` with the folder walk off the main actor (S-345), as Process Files' intake does: a dropped folder
    /// holding thousands of files never stalls the window.
    /// Returns false when nothing was added because the list was cleared, the run cancelled (the window closing) or a
    /// run started while the walk was under way: a late walk never refills a cleared list or starts a run (S-337).
    @discardableResult
    func addCollecting(_ urls: [URL], requeueSkipped: Bool = false, fileManager: FileManager = .default) async -> Bool {
        guard !isRunning else { return false }
        let generation = intakeGeneration
        let box = UncheckedFileManager(fm: fileManager)
        guard let intake = try? await ScannedPDFEngine.blocking({ ScannedPDFIntake.collect(urls, fileManager: box.fm) }),
              generation == intakeGeneration, !isRunning, !Task.isCancelled else { return false }
        add(intake, requeueSkipped: requeueSkipped)
        return true
    }

    /// "Resume unfinished…": adds the stopped files as `addCollecting` does, and a listed file that was skipped at the
    /// selectable-text question goes back in the queue too (W49.proc-s368-verify, S-369). Its journal still waits, and
    /// asking to resume it is asking to process it; left skipped, the button did nothing, or ran only another queued
    /// file. A plain add still leaves a skipped file as it is.
    @discardableResult
    func resumeCollecting(_ urls: [URL], fileManager: FileManager = .default) async -> Bool {
        await addCollecting(urls, requeueSkipped: true, fileManager: fileManager)
    }

    private struct UncheckedFileManager: @unchecked Sendable { let fm: FileManager }

    private func add(_ intake: ScannedPDFIntake.Result, requeueSkipped: Bool = false) {
        guard !isRunning else { return }
        let added = Set(intake.files.map(ScannedPDFIntake.key))
        var listed = Set<String>()
        for i in jobs.indices {
            let key = ScannedPDFIntake.key(jobs[i].source)
            listed.insert(key)
            let status = jobs[i].status
            guard added.contains(key),
                  status == .cancelled || status == .failed || (requeueSkipped && status == .skipped) else { continue }
            jobs[i].status = .queued
            jobs[i].fraction = 0
            jobs[i].message = ""
            jobs[i].notes = []
        }
        jobs += intake.files.filter { !listed.contains(ScannedPDFIntake.key($0)) }.map { ScannedPDFJob(source: $0) }
        ignored = intake.ignored
    }

    func remove(_ ids: Set<UUID>) {
        guard !isRunning else { return }
        jobs.removeAll { ids.contains($0.id) }
        ids.forEach { passwords[$0] = nil }
    }

    func clear() {
        intakeGeneration += 1
        guard !isRunning else { return }
        jobs = []
        ignored = []
        passwords = [:]
    }

    /// The password for a locked file; kept for this list only, never saved. An empty string clears it. A file that
    /// asked for its password goes back in the queue only when given a new, non-empty one: leaving the field untouched
    /// or empty writes nothing and keeps the question and its message (S-339).
    func setPassword(_ password: String, for id: UUID) {
        let new = password.isEmpty ? nil : password
        guard new != passwords[id] else { return }
        passwords[id] = new
        if new != nil, let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].status == .needsPassword {
            jobs[i].status = .queued
            jobs[i].message = ""
        }
    }

    func password(for id: UUID) -> String? { passwords[id] }

    // MARK: Running

    /// Processes every queued file with `settings`.
    func start(settings: ScannedPDFSettings) {
        guard !isRunning, jobs.contains(where: { $0.status == .queued }) else { return }
        if Self.running.isEmpty, let splitWorkRoot {
            // A window can close during the sweep, before its run has retained it.
            let previousCleanup = Self.splitCleanup
            Self.splitCleanup = Task {
                await previousCleanup?.value
                _ = try? await ScannedPDFEngine.blocking { ScannedPDFSpreads.removeLeftoverWork(in: splitWorkRoot) }
            }
        }
        let cleanup = Self.splitCleanup
        let control = RunControl()
        self.control = control
        isRunning = true
        runTask = Task { [weak self] in
            await cleanup?.value
            await self?.run(settings: settings, control: control)
            self?.finish(control: control)
        }
    }

    /// Stops the run: the file being written is abandoned (nothing published) and its children are stopped.
    func cancel() {
        intakeGeneration += 1
        control?.cancel()
        runTask?.cancel()
    }

    /// Puts every failed, cancelled or locked file back in the queue and starts again.
    func retryFailed(settings: ScannedPDFSettings) {
        guard !isRunning else { return }
        for i in jobs.indices where jobs[i].status.isRetryable {
            jobs[i].status = .queued
            jobs[i].fraction = 0
            jobs[i].message = ""
            jobs[i].notes = []
        }
        start(settings: settings)
    }

    /// Waits for the current run (if any) to finish; useful in tests and clean teardown.
    func waitUntilFinished() async {
        await runTask?.value
    }

    /// Files a run stopped partway through, with how many pages were read, newest first, after dropping journals left
    /// untouched for 30 days. For the mode's "Resume unfinished…" notice; adding such a file and starting resumes it.
    func unfinishedRuns() async -> [ScannedPDFCheckpointStore.Summary] {
        guard let store = checkpoints else { return [] }
        return (try? await ScannedPDFEngine.blocking {
            store.prune()
            return store.unfinished()
        }) ?? []
    }

    private func finish(control: RunControl) {
        guard self.control === control else { return }
        self.control = nil
        runTask = nil
        isRunning = false
    }

    private func run(settings: ScannedPDFSettings, control: RunControl) async {
        let queued = jobs.filter { $0.status == .queued }.map(\.id)
        let defaultRoute: ScannedPDFRunRoute
        var overrideRoutes: [PageKindName: ScannedPDFRunRoute] = [:]
        var pageKindReaders: [String: String] = [:]
        do {
            defaultRoute = try resolveRoute(settings.readerTag)
            var resolvedByTag: [String: ScannedPDFRunRoute] = [settings.readerTag: defaultRoute]
            for (kind, tag) in settings.activePageKindReaderTags.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                let resolved: ScannedPDFRunRoute
                if let cached = resolvedByTag[tag] {
                    resolved = cached
                } else {
                    resolved = try resolveRoute(tag)
                    resolvedByTag[tag] = resolved
                }
                overrideRoutes[kind] = resolved
                pageKindReaders[kind.rawValue] = "\(tag)|\(resolved.identity)"
            }
        } catch {
            for id in queued { update(id) { $0.status = .failed; $0.message = error.localizedDescription } }
            return
        }
        let folder: OutputFolder?
        if settings.besideOriginal {
            folder = nil
        } else {
            guard let opened = OutputFolder(settings.outputFolderBookmark) else {
                for id in queued {
                    update(id) {
                        $0.status = .failed
                        $0.message = "The output folder could not be opened. Choose it again in Setup."
                    }
                }
                return
            }
            folder = opened
        }
        let hasOverrides = !overrideRoutes.isEmpty
        let route: ScannedPDFRunRoute
        if hasOverrides {
            route = ScannedPDFRunRoute(
                name: defaultRoute.name, builtIn: false,
                pageReader: Self.routingPageReader(defaultRoute: defaultRoute, overrides: overrideRoutes,
                                                   languageCorrection: settings.languageCorrection,
                                                   control: control, classify: classifyPage),
                identity: defaultRoute.identity,
                withStage: { body in await body() }
            )
        } else {
            route = defaultRoute
        }
        // The searchable-PDF helper can read files side by side. Extract text reads in-process,
        // so keep its renders and Vision reads to one file at a time.
        let builtInSearchable = route.builtIn && settings.outputMode == .searchablePDF
        let useHelper = builtInSearchable && queued.count > 1 && settings.concurrency > 1 && helperAvailable()
        let width = (builtInSearchable && (useHelper || checkpoints == nil)) ? settings.concurrency : 1
        let folderURL = folder?.url
        let sink = PublishedSink()
        if let store = checkpoints { _ = try? await ScannedPDFEngine.blocking { store.prune() } }
        let frozenPageKindReaders = pageKindReaders
        await route.withStage {
            await self.drainQueue(queued, settings: settings, folderURL: folderURL, width: width,
                                  useHelper: useHelper, route: route, pageKindReaders: frozenPageKindReaders,
                                  control: control, sink: sink)
        }
        if settings.openWhenDone, !sink.urls.isEmpty, !control.isCancelled, !Task.isCancelled {
            reveal(sink.urls)
        }
        withExtendedLifetime(folder) {}
    }

    /// Per-page router for `pageKindReaderTags`: classifies each page, selects the override route when confident, and
    /// enters only the chosen route's `withStage` for that page so at most one managed model is resident at a time.
    private static func routingPageReader(
        defaultRoute: ScannedPDFRunRoute,
        overrides: [PageKindName: ScannedPDFRunRoute],
        languageCorrection: Bool,
        control: RunControl,
        classify: @escaping PageClassifier
    ) -> ScannedPDFEngine.PageReader {
        { image, page in
            let chosen: ScannedPDFRunRoute
            if let kind = await classify(image), let overrideRoute = overrides[kind] {
                chosen = overrideRoute
            } else {
                chosen = defaultRoute
            }
            var reading = try await readWithStage(chosen, image: image, page: page,
                                                  languageCorrection: languageCorrection, control: control)
            reading.readerName = chosen.name
            return reading
        }
    }

    private struct StageReaderError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func readWithStage(_ route: ScannedPDFRunRoute, image: CGImage, page: Int,
                                      languageCorrection: Bool, control: RunControl) async throws
        -> ScannedPDFPageReading {
        final class Box: @unchecked Sendable {
            private let lock = NSLock()
            private var value: Result<ScannedPDFPageReading, Error>?
            func set(_ result: Result<ScannedPDFPageReading, Error>) {
                lock.lock(); value = result; lock.unlock()
            }
            func get() -> Result<ScannedPDFPageReading, Error>? {
                lock.lock(); defer { lock.unlock() }; return value
            }
        }
        let box = Box()
        await route.withStage {
            do {
                let reading: ScannedPDFPageReading
                if let reader = route.pageReader {
                    reading = try await reader(image, page)
                } else if route.builtIn {
                    reading = try await ScannedPDFEngine.readBuiltInPage(
                        image, languageCorrection: languageCorrection, control: control)
                } else {
                    throw StageReaderError(message: "No page reader is configured for \(route.name).")
                }
                box.set(.success(reading))
            } catch {
                box.set(.failure(error))
            }
        }
        guard let result = box.get() else {
            if Task.isCancelled { throw CancellationError() }
            throw StageReaderError(message: "\(route.name) did not run for page \(page).")
        }
        return try result.get()
    }

    @MainActor
    private final class PublishedSink {
        var urls: [URL] = []
    }

    private func drainQueue(_ queued: [UUID], settings: ScannedPDFSettings, folderURL: URL?, width: Int,
                            useHelper: Bool, route: ScannedPDFRunRoute, pageKindReaders: [String: String],
                            control: RunControl,
                            sink: PublishedSink) async {
        var reserved = Set<String>()
        var rememberedDigitalText: DigitalTextChoice?
        await withTaskGroup(of: URL?.self) { group in
            var running = 0
            for id in queued {
                if control.isCancelled || Task.isCancelled { break }
                if running >= width, let done = await group.next() {
                    running -= 1
                    if let done { sink.urls.append(done) }
                }
                if control.isCancelled || Task.isCancelled { break }
                guard let request = await self.prepare(id, settings: settings, folder: folderURL,
                                                       reserved: &reserved, route: route, useHelper: useHelper,
                                                       pageKindReaders: pageKindReaders,
                                                       rememberedDigitalText: &rememberedDigitalText,
                                                       control: control) else { continue }
                if control.isCancelled || Task.isCancelled { break }
                running += 1
                group.addTask { await self.process(id, request: request, route: route, control: control) }
            }
            for await done in group { if let done { sink.urls.append(done) } }
        }
    }

    /// The file's request, after the selectable-text question; nil when the file is skipped or cancelled.
    private func prepare(_ id: UUID, settings: ScannedPDFSettings, folder: URL?, reserved: inout Set<String>,
                         route: ScannedPDFRunRoute, useHelper: Bool, pageKindReaders: [String: String],
                         rememberedDigitalText: inout DigitalTextChoice?,
                         control: RunControl) async -> ScannedPDFEngine.Request? {
        if control.isCancelled || Task.isCancelled { return nil }
        guard let job = jobs.first(where: { $0.id == id }) else { return nil }
        let password = passwords[id]
        if settings.warnDigitalText, let prompt = digitalTextPrompt {
            let source = job.source
            let hasText = (try? await ScannedPDFEngine.blocking {
                // Born digital only, as Vision OCR asks: every previously OCR'd scan has selectable text (S-347).
                CompressedDocument.hasDigitalText(in: source, password: password)
            }) ?? false
            if control.isCancelled || Task.isCancelled { return nil }
            if hasText {
                let choice: DigitalTextChoice
                if let remembered = rememberedDigitalText {
                    choice = remembered
                } else {
                    let asked = await prompt(job)
                    if asked == .proceedAll || asked == .skipAll { rememberedDigitalText = asked }
                    choice = asked
                }
                if control.isCancelled || Task.isCancelled { return nil }
                if choice == .skip || choice == .skipAll {
                    update(id) {
                        $0.status = .skipped
                        $0.message = "Skipped: this PDF already has selectable text."
                    }
                    return nil
                }
            }
        }
        var spreads: ScannedPDFSpreadPlan?
        var notes: [String] = []
        if settings.splitFacingSpreads {
            update(id) { $0.message = "Looking for facing-page spreads…" }
            let source = job.source, order = settings.facingSpreadOrder
            let found = try? await ScannedPDFEngine.blocking {
                try ScannedPDFSpreads.detect(in: source, password: password, order: order,
                                             isCancelled: { control.isCancelled })
            }
            update(id) { $0.message = "" }
            if control.isCancelled || Task.isCancelled { return nil }
            if found == nil {
                notes.append("Facing-page spreads could not be looked for in this file, so its pages were kept as they are.")
            }
            if let found, !found.isEmpty {
                let approved = await spreadReview?(job, found) ?? Set(found.pageIndices)
                if control.isCancelled || Task.isCancelled { return nil }
                spreads = found.approving(approved)
            }
        }
        let beside = settings.besideOriginal || folder == nil
        let suffix = ScannedPDFDestination.suffix(for: settings, beside: beside)
        let destination = ScannedPDFDestination.reserve(for: job.source, settings: settings, outputFolder: folder,
                                                        reserved: &reserved)
        return ScannedPDFEngine.Request(source: job.source, destination: destination, password: password,
                                        settings: settings, useHelper: useHelper, readerName: route.name,
                                        destinationSuffix: suffix, spreads: spreads?.isEmpty == false ? spreads : nil,
                                        checkpoints: checkpoints, readerIdentity: route.identity,
                                        pageKindReaders: pageKindReaders,
                                        pageKindVersion: pageKindReaders.isEmpty ? nil : pageKindVersion,
                                        notes: notes)
    }

    /// Runs one file and records its outcome; the published URL on success.
    private func process(_ id: UUID, request: ScannedPDFEngine.Request, route: ScannedPDFRunRoute,
                         control: RunControl) async -> URL? {
        update(id) {
            $0.status = .running
            $0.fraction = 0
            $0.message = ""
            $0.notes = []
        }
        let progress: @Sendable (Double) -> Void = { [weak self] fraction in
            let clamped = min(max(fraction, 0), 1)
            Task { @MainActor in
                self?.update(id) { if $0.status == .running { $0.fraction = max($0.fraction, clamped) } }
            }
        }
        let linker = makeLinker(request.settings, control)
        // Not detached, so Cancel's task cancellation reaches a reader waiting on a reply; the engine is nonisolated
        // and runs off the main actor.
        let outcome = await runFile(request, control, route.pageReader, linker, progress)
        update(id) {
            $0.status = outcome.status
            $0.output = outcome.output
            $0.pageCount = outcome.pageCount
            $0.beforeBytes = outcome.beforeBytes
            $0.afterBytes = outcome.afterBytes
            $0.message = outcome.message
            $0.notes = outcome.notes
            if outcome.status == .succeeded { $0.fraction = 1 }
        }
        return outcome.status == .succeeded ? outcome.output : nil
    }

    private func update(_ id: UUID, _ change: (inout ScannedPDFJob) -> Void) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        change(&jobs[i])
    }

    /// The chosen output folder, opened from its security-scoped bookmark for the length of the run.
    private final class OutputFolder {
        let url: URL
        private let started: Bool

        init?(_ bookmark: Data?) {
            guard let bookmark else { return nil }
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: bookmark,
                                     options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                     relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
            self.url = url
            started = url.startAccessingSecurityScopedResource()
            // The app is not sandboxed: a folder it can already write needs no extra grant.
            guard started || FileManager.default.isWritableFile(atPath: url.path) else { return nil }
        }

        deinit {
            if started { url.stopAccessingSecurityScopedResource() }
        }
    }
}

/// Which listed files still need opening to see whether they are locked (S-345): each job once, and a removed job's
/// ID is forgotten, so a list change opens only the files just added.
struct ScannedPDFLockInspection {
    private var checked: Set<UUID> = []

    /// The jobs in `jobs` not yet checked, now marked checked.
    mutating func pending(_ jobs: [(UUID, URL)]) -> [(UUID, URL)] {
        checked.formIntersection(jobs.map(\.0))
        let fresh = jobs.filter { !checked.contains($0.0) }
        checked.formUnion(fresh.map(\.0))
        return fresh
    }
}
