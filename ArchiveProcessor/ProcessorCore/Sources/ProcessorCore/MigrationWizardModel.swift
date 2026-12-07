import ArchiveCore
import Darwin
import Foundation

public enum MigrationWizardStep: Int, CaseIterable, Identifiable, Sendable {
    case source = 0
    case mappingAndReview = 1
    case destinationAndFiling = 2
    case handoff = 3

    public var id: Int { rawValue }

    public var shortTitle: String {
        switch self {
        case .source: "1. Source"
        case .mappingAndReview: "2. Mapping & Review"
        case .destinationAndFiling: "3. Filing & Receipt"
        case .handoff: "4. OCR Queue"
        }
    }

    public var title: String {
        switch self {
        case .source: "Source & Metadata"
        case .mappingAndReview: "Mapping & Review"
        case .destinationAndFiling: "Destination & Filing"
        case .handoff: "OCR Queue Handoff"
        }
    }
}

public enum MigrationWizardFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case needsCheck = "Needs check"
    case approved = "Approved"
    case skipped = "Skipped"
    case warnings = "Warnings"

    public var id: String { rawValue }
}

public struct MigrationWizardFieldOption: Identifiable, Hashable, Sendable {
    public let id: String
    public let label: String

    public static let all: [MigrationWizardFieldOption] = MigrationSpec.destinationFields.map {
        .init(id: $0, label: label(for: $0))
    }

    public static func label(for field: String) -> String {
        switch field {
        case "title": "Title"
        case "documentDate": "Document date"
        case "publicationDate": "Publication date"
        case "sentWith": "Sent with date"
        case "byline": "Author / Creator"
        case "senders": "Sender"
        case "recipients": "Recipient"
        case "sendingPlaces": "Sending place"
        case "recipientPlaces": "Recipient place"
        case "subjects": "Subjects"
        case "publication": "Publication"
        case "documentKind": "Document kind"
        case "itemType": "Item type"
        case "readState": "Read state"
        case "colour": "Colour label"
        case "quality": "Quality rating"
        case "flagged": "Flagged"
        case "ocrPoor": "OCR poor"
        case "ocrFailed": "OCR failed"
        default:
            ContainerField(rawValue: field)?.label
                ?? field.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression).capitalized
        }
    }

    public static func defaultParser(for field: String) -> (parser: MigrationSpec.Parser, separator: String?) {
        switch field {
        case "documentDate", "publicationDate", "sentWith":
            return (.iso, nil)
        case "byline", "senders", "recipients", "sendingPlaces", "recipientPlaces", "subjects":
            return (.split, "; ")
        default:
            return (.literal, nil)
        }
    }
}

public struct MigrationWizardColumnRule: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var column: String
    public var field: String
    public var parser: MigrationSpec.Parser
    public var separator: String?

    public init(id: UUID = UUID(), column: String, field: String,
                parser: MigrationSpec.Parser = .literal, separator: String? = nil) {
        self.id = id
        self.column = column
        self.field = field
        self.parser = parser
        self.separator = separator
    }

    public var specMapping: MigrationSpec.ColumnMapping {
        let effectiveSeparator: String? = (parser == .split)
            ? ((separator?.isEmpty == false) ? separator : "; ")
            : nil
        return MigrationSpec.ColumnMapping(column: column, field: field, parser: parser, separator: effectiveSeparator)
    }
}

public struct MigrationWizardProgressSnapshot: Equatable, Sendable {
    public let phaseTitle: String
    public let detail: String?
    public let completed: Int
    public let total: Int?

    public init(from progress: MigrationProgress) {
        switch progress.phase {
        case .inventory: self.phaseTitle = "Scanning source archive…"
        case .mapping: self.phaseTitle = "Preparing field mapping…"
        case .planning: self.phaseTitle = "Building record preview…"
        case .checkingSources: self.phaseTitle = "Verifying source files are unchanged…"
        case .filing: self.phaseTitle = "Copying and cataloguing PDFs…"
        case .staging: self.phaseTitle = "Staging image folders for OCR…"
        case .verifying: self.phaseTitle = "Verifying derived copies…"
        case .containers: self.phaseTitle = "Writing folder records…"
        }
        self.detail = progress.currentPath
        self.completed = progress.completed
        self.total = progress.total
    }

    public init(phaseTitle: String, detail: String? = nil, completed: Int = 0, total: Int? = nil) {
        self.phaseTitle = phaseTitle
        self.detail = detail
        self.completed = completed
        self.total = total
    }
}

public struct MigrationWizardStagedIntakeSummary: Identifiable, Equatable, Sendable {
    public let id: String
    public let folderURL: URL
    public let targetPath: String
    public let pageCount: Int
    public let fieldSummary: [(label: String, value: String)]

    public init(folderURL: URL, targetPath: String, pageCount: Int, fieldSummary: [(label: String, value: String)]) {
        self.id = folderURL.path
        self.folderURL = folderURL
        self.targetPath = targetPath
        self.pageCount = pageCount
        self.fieldSummary = fieldSummary
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.folderURL == rhs.folderURL && lhs.targetPath == rhs.targetPath
            && lhs.pageCount == rhs.pageCount
            && lhs.fieldSummary.count == rhs.fieldSummary.count
            && zip(lhs.fieldSummary, rhs.fieldSummary).allSatisfy { $0.label == $1.label && $0.value == $1.value }
    }
}

public enum MigrationWizardPresetDetector {
    public struct Detection: Equatable, Sendable {
        public let preset: MigrationSourcePreset
        public let note: String?
    }

    /// Fast extension-only hint that performs zero filesystem I/O (safe on the main actor).
    public static func quickDetect(metadataFile: URL?) -> Detection {
        guard let metadataFile else { return .init(preset: .folder, note: nil) }
        switch metadataFile.pathExtension.lowercased() {
        case "json", "jsonld":
            return .init(preset: .tropy, note: "Detected Tropy JSON-LD export.")
        case "tsv":
            return .init(preset: .spreadsheet, note: "Detected TSV spreadsheet register.")
        case "xlsx":
            return .init(preset: .spreadsheet, note: "Detected Excel workbook (.xlsx).")
        case "csv":
            return .init(preset: .spreadsheet, note: "Detected CSV spreadsheet register.")
        default:
            return .init(preset: .spreadsheet, note: nil)
        }
    }

    /// Cloud-placeholder-safe detection (disables implicit iCloud downloads and skips SF_DATALESS files).
    /// Call off the main actor.
    public static func detect(sourceFolder: URL?, metadataFile: URL?) -> Detection {
        withoutMaterializingCloudPlaceholders {
            let hasDEVONthinkMarker = sourceFolder.map {
                localEntryExists(at: $0.appendingPathComponent(".DEVONtech_storage").path)
            } ?? false

            if let metadataFile {
                let ext = metadataFile.pathExtension.lowercased()
                switch ext {
                case "json", "jsonld":
                    return .init(preset: .tropy, note: "Detected Tropy JSON-LD export.")
                case "csv":
                    if csvHasZoteroAttachmentHeader(metadataFile) {
                        return .init(preset: .zotero, note: "Detected Zotero CSV export (File Attachments column).")
                    }
                    if hasDEVONthinkMarker {
                        return .init(preset: .devonthink, note: "Detected DEVONthink export with CSV metadata.")
                    }
                    return .init(preset: .spreadsheet, note: "Detected CSV spreadsheet register.")
                case "tsv":
                    if hasDEVONthinkMarker {
                        return .init(preset: .devonthink, note: "Detected DEVONthink export with Metadata Overview TSV.")
                    }
                    return .init(preset: .spreadsheet, note: "Detected TSV spreadsheet register.")
                case "xlsx":
                    if hasDEVONthinkMarker {
                        return .init(preset: .devonthink, note: "Detected DEVONthink export with Excel metadata.")
                    }
                    return .init(preset: .spreadsheet, note: "Detected Excel workbook (.xlsx).")
                default:
                    return .init(preset: .spreadsheet, note: nil)
                }
            }

            if hasDEVONthinkMarker {
                return .init(preset: .devonthink, note: "Detected DEVONthink Files and Folders export.")
            }
            return .init(preset: .folder, note: nil)
        }
    }

    private static func withoutMaterializingCloudPlaceholders<T>(_ body: () -> T) -> T {
        let kind = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let scope = IOPOL_SCOPE_THREAD
        let prior = getiopolicy_np(kind, scope)
        let changed = prior >= 0 && setiopolicy_np(kind, scope, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0
        defer { if changed { _ = setiopolicy_np(kind, scope, prior) } }
        return body()
    }

    private static func localEntryExists(at path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return (info.st_flags & UInt32(SF_DATALESS)) == 0
    }

    private static func csvHasZoteroAttachmentHeader(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        var info = stat()
        guard lstat(url.path, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              (info.st_flags & UInt32(SF_DATALESS)) == 0 else {
            return false
        }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var opened = stat()
        guard fstat(fd, &opened) == 0,
              (opened.st_mode & S_IFMT) == S_IFREG,
              (opened.st_flags & UInt32(SF_DATALESS)) == 0 else {
            return false
        }
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = read(fd, &buffer, buffer.count)
        guard count > 0 else { return false }
        let text = String(decoding: buffer.prefix(count), as: UTF8.self)
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return firstLine.range(of: "file attachments", options: .caseInsensitive) != nil
    }
}

public enum MigrationWizardPathGuard {
    public enum Validation: Equatable, Sendable {
        case valid
        case invalid(String)

        public var isValid: Bool {
            if case .valid = self { return true }
            return false
        }

        public var message: String? {
            if case .invalid(let reason) = self { return reason }
            return nil
        }
    }

    public static func validateStateRoot(_ stateRoot: URL, source: URL, originals: URL?, metadataFile: URL?) -> Validation {
        guard stateRoot.isFileURL else {
            return .invalid("Private migration state directory must be a local folder.")
        }
        let statePath = canonicalPath(for: stateRoot)
        if pathsOverlap(statePath, canonicalPath(for: source)) {
            return .invalid("The chosen source folder overlaps Archive Processor's private migration state directory. Choose a different source folder.")
        }
        if let originals, pathsOverlap(statePath, canonicalPath(for: originals)) {
            return .invalid("The separate originals folder overlaps Archive Processor's private migration state directory.")
        }
        if let metadataFile, pathsOverlap(statePath, canonicalPath(for: metadataFile)) {
            return .invalid("The metadata export file cannot live inside Archive Processor's private migration state directory.")
        }
        return .valid
    }

    public static func validateDestination(_ destination: URL?, source: URL?, originals: URL?,
                                           metadataFile: URL?, stateDirectory: URL?) -> Validation {
        guard let destination else {
            return .invalid("Choose a separate destination folder for the new archive.")
        }
        guard destination.isFileURL else {
            return .invalid("Destination must be a local folder on this Mac.")
        }
        guard let source else {
            return .invalid("Choose a source folder first.")
        }
        let destPath = canonicalPath(for: destination)
        let sourcePath = canonicalPath(for: source)
        if pathsOverlap(destPath, sourcePath) {
            return .invalid("Destination must be outside the source folder so your original archive stays strictly read-only.")
        }
        if let originals {
            let originalsPath = canonicalPath(for: originals)
            if pathsOverlap(destPath, originalsPath) {
                return .invalid("Destination cannot overlap the separate originals folder.")
            }
        }
        if let metadataFile {
            let metaPath = canonicalPath(for: metadataFile)
            if pathsOverlap(destPath, metaPath) {
                return .invalid("Destination cannot contain or overlap the selected metadata export file.")
            }
        }
        if let stateDirectory {
            let statePath = canonicalPath(for: stateDirectory)
            if pathsOverlap(destPath, statePath) {
                return .invalid("Destination cannot overlap the private migration state folder.")
            }
        }
        return .valid
    }

    static func canonicalPath(for url: URL) -> String {
        let standardized = url.standardizedFileURL
        var current = standardized
        var trailing: [String] = []
        let fm = FileManager.default
        while !fm.fileExists(atPath: current.path) {
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            trailing.append(current.lastPathComponent)
            current = parent
        }
        var resolved = current.resolvingSymlinksInPath()
        for component in trailing.reversed() {
            resolved.appendPathComponent(component)
        }
        var path = resolved.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path
    }

    static func pathsOverlap(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs { return true }
        let lhsPrefix = lhs == "/" ? "/" : lhs + "/"
        let rhsPrefix = rhs == "/" ? "/" : rhs + "/"
        return lhs.hasPrefix(rhsPrefix) || rhs.hasPrefix(lhsPrefix)
    }
}

@MainActor
public final class MigrationWizardModel: ObservableObject {
    public typealias PDFPreparer = @Sendable (Data, CataloguePDFIdentity) throws -> Data
    public typealias HandoffHandler = @MainActor ([URL]) async -> HandoffOutcome

    public enum HandoffOutcome: Equatable, Sendable {
        case sent(count: Int, message: String)
        case failed(String)
    }

    public struct InterruptedFiling: Identifiable, Sendable {
        public let id: URL
        public let destination: URL
    }

    // MARK: - Navigation & shared state

    @Published public var step: MigrationWizardStep = .source
    @Published public private(set) var isBusy: Bool = false
    @Published public private(set) var progress: MigrationWizardProgressSnapshot?
    @Published public var errorMessage: String?

    // MARK: - Step 1: Source & Metadata

    @Published public var sourceFolder: URL?
    @Published public var metadataFile: URL?
    @Published public var originalsFolder: URL?
    @Published public var preset: MigrationSourcePreset = .folder
    @Published public var detectedPresetNote: String?
    @Published public var worksheetName: String = ""
    @Published public private(set) var interruptedFilings: [InterruptedFiling] = []

    // MARK: - Step 2: Mapping & Review

    @Published public private(set) var inventory: MigrationInventory?
    @Published public var useRegister: Bool = true
    @Published public var joinColumn: String = ""
    @Published public var joinMatchBy: MigrationSpec.Match = .path
    @Published public var columnRules: [MigrationWizardColumnRule] = []
    @Published public var imageMode: MigrationSpec.ImageMode = .stage
    @Published public private(set) var hasUnappliedMappingChanges: Bool = false
    @Published public private(set) var review: MigrationArtifacts.Review?
    @Published public var decisions: [String: MigrationManifest.Decision] = [:]
    @Published public var notes: [String: String] = [:]
    @Published public var filter: MigrationWizardFilter = .all
    @Published public var selectedEntryID: String?

    // MARK: - Step 3: Destination & Filing

    @Published public var destinationFolder: URL?
    @Published public private(set) var approvedReview: MigrationArtifacts.Review?
    @Published public private(set) var filingResult: MigrationImport.Result?
    @Published public private(set) var receiptText: String = ""
    @Published public private(set) var verificationText: String = ""
    @Published public private(set) var wasInterrupted: Bool = false
    @Published public private(set) var hasLedgerLocked: Bool = false

    // MARK: - Step 4: OCR Queue Handoff

    @Published public private(set) var stagedIntakeSummaries: [MigrationWizardStagedIntakeSummary] = []
    @Published public private(set) var handoffStatus: HandoffOutcome?
    @Published public private(set) var isHandingOff: Bool = false

    // MARK: - Private

    private let stateRootURL: URL
    private let preparePDF: PDFPreparer
    private let handoffHandler: HandoffHandler
    public private(set) var stateDirectoryURL: URL?
    private var activeTask: Task<Void, Never>?
    private var presetDetectionTask: Task<Void, Never>?
    private var presetDetectionGeneration: Int = 0

    public init(stateRootURL: URL,
                preparePDF: @escaping PDFPreparer,
                handoffHandler: @escaping HandoffHandler) {
        self.stateRootURL = stateRootURL
        self.preparePDF = preparePDF
        self.handoffHandler = handoffHandler
    }

    // MARK: - Derived properties

    public var presetRequiresMetadata: Bool {
        switch preset {
        case .zotero, .tropy, .spreadsheet: true
        case .folder, .devonthink: false
        }
    }

    public var presetAllowsMetadata: Bool {
        preset != .folder
    }

    public var canScan: Bool {
        guard step == .source, !isBusy, sourceFolder != nil else { return false }
        if presetRequiresMetadata { return metadataFile != nil }
        return true
    }

    public var activeTable: MigrationInventory.Table? {
        inventory?.tables.first
    }

    public var hasImageGroups: Bool {
        guard let inventory else { return false }
        return !inventory.imageFolders.isEmpty
            || !inventory.mixedImageFolders.isEmpty
            || review?.plan.entries.contains(where: { $0.mode != "pdf" }) == true
    }

    public var approvedCount: Int {
        guard let entries = review?.plan.entries else { return 0 }
        return entries.filter { decisions[$0.id] == .accept }.count
    }

    public var skippedCount: Int {
        guard let entries = review?.plan.entries else { return 0 }
        return entries.filter { decisions[$0.id] == .skip }.count
    }

    public var needsCheckCount: Int {
        guard let entries = review?.plan.entries else { return 0 }
        return entries.filter { (decisions[$0.id] ?? .review) == .review }.count
    }

    public var warningCount: Int {
        guard let entries = review?.plan.entries else { return 0 }
        return entries.filter { !$0.issues.isEmpty }.count
    }

    public var approvedPDFCount: Int {
        guard let entries = (approvedReview ?? review)?.plan.entries else { return 0 }
        return entries.filter { decision(for: $0) == .accept && $0.mode == "pdf" }.count
    }

    public var approvedImageGroupCount: Int {
        guard let entries = (approvedReview ?? review)?.plan.entries else { return 0 }
        return entries.filter { decision(for: $0) == .accept && $0.mode != "pdf" }.count
    }

    public var filteredEntries: [MigrationManifest.Entry] {
        guard let entries = review?.plan.entries else { return [] }
        return entries.filter { entry in
            switch filter {
            case .all: return true
            case .needsCheck: return (decisions[entry.id] ?? .review) == .review
            case .approved: return decisions[entry.id] == .accept
            case .skipped: return decisions[entry.id] == .skip
            case .warnings: return !entry.issues.isEmpty
            }
        }
    }

    public var selectedEntry: MigrationManifest.Entry? {
        guard let entries = review?.plan.entries else { return nil }
        if let selectedEntryID, let match = entries.first(where: { $0.id == selectedEntryID }) {
            return match
        }
        return filteredEntries.first ?? entries.first
    }

    public var canProceedToDestination: Bool {
        !isBusy && !hasUnappliedMappingChanges && review != nil && approvedCount > 0
    }

    public var destinationValidation: MigrationWizardPathGuard.Validation {
        MigrationWizardPathGuard.validateDestination(
            destinationFolder,
            source: sourceFolder,
            originals: originalsFolder,
            metadataFile: metadataFile,
            stateDirectory: stateDirectoryURL ?? stateRootURL
        )
    }

    /// True once filing has succeeded, been interrupted, or written a session ledger binding the destination.
    public var isDestinationLocked: Bool {
        filingResult != nil || wasInterrupted || hasLedgerLocked
    }

    public var canStartFiling: Bool {
        !isBusy && approvedReview != nil && destinationValidation.isValid && filingResult == nil
    }

    public var hasStagedIntakeForHandoff: Bool {
        !(filingResult?.processorIntakeFolders.isEmpty ?? true)
    }

    public var hasCompletedHandoff: Bool {
        if case .sent = handoffStatus { return true }
        return false
    }

    public func decision(for entry: MigrationManifest.Entry) -> MigrationManifest.Decision {
        decisions[entry.id] ?? entry.decision
    }

    // MARK: - Step 1 actions

    public func selectSourceFolder(_ url: URL) {
        errorMessage = nil
        let changed = sourceFolder?.standardizedFileURL != url.standardizedFileURL
        sourceFolder = url
        let quick = MigrationWizardPresetDetector.quickDetect(metadataFile: metadataFile)
        if metadataFile == nil || quick.preset != .folder {
            preset = quick.preset
            detectedPresetNote = quick.note
        }
        if changed { clearDownstreamState() }
        scheduleBackgroundPresetDetection()
    }

    public func selectMetadataFile(_ url: URL?) {
        errorMessage = nil
        metadataFile = url
        if url?.pathExtension.lowercased() != "xlsx" {
            worksheetName = ""
        }
        let quick = MigrationWizardPresetDetector.quickDetect(metadataFile: url)
        preset = quick.preset
        detectedPresetNote = quick.note
        clearDownstreamState()
        scheduleBackgroundPresetDetection()
    }

    public func selectOriginalsFolder(_ url: URL?) {
        errorMessage = nil
        originalsFolder = url
        clearDownstreamState()
    }

    public func selectPreset(_ newPreset: MigrationSourcePreset) {
        presetDetectionTask?.cancel()
        presetDetectionGeneration += 1
        errorMessage = nil
        preset = newPreset
        detectedPresetNote = nil
        if newPreset == .folder {
            metadataFile = nil
            worksheetName = ""
        }
        clearDownstreamState()
    }

    /// Awaits any in-flight background preset detection (useful in tests and before scanning).
    public func waitForPresetDetection() async {
        await presetDetectionTask?.value
    }

    public func scanAndPropose() async {
        await presetDetectionTask?.value
        guard let source = sourceFolder, canScan else { return }

        // Check state-root overlap BEFORE creating any directory inside stateRootURL.
        let rootValidation = MigrationWizardPathGuard.validateStateRoot(
            stateRootURL,
            source: source,
            originals: originalsFolder,
            metadataFile: preset == .folder ? nil : metadataFile
        )
        guard rootValidation.isValid else {
            errorMessage = rootValidation.message
            return
        }

        errorMessage = nil
        isBusy = true
        progress = .init(phaseTitle: "Preparing private migration session…")

        let selectedPreset = preset
        let selectedMetadata = preset == .folder ? nil : metadataFile
        let selectedOriginals = originalsFolder
        let trimmedSheet = worksheetName.trimmingCharacters(in: .whitespacesAndNewlines)
        let sheetOpt = (selectedMetadata?.pathExtension.lowercased() == "xlsx" && !trimmedSheet.isEmpty) ? trimmedSheet : nil
        let selectedImageMode = imageMode
        let rootURL = stateRootURL
        let reportProgress = makeProgressHandler()

        let task = Task<Void, Never> {
            defer {
                self.isBusy = false
                self.progress = nil
                self.activeTask = nil
            }
            do {
                let (stateDir, scannedInventory, proposedSpec, initialReview) = try await Self.runWorker {
                    let stateDir = try Self.makePrivateStateDirectory(under: rootURL)
                    let session = try MigrationSession(stateDirectory: stateDir)
                    let selection = MigrationSourceSelection(selectedPreset, metadata: selectedMetadata, worksheet: sheetOpt)
                    let inventory = try session.scan(source: source, originals: selectedOriginals, selection: selection, progress: reportProgress)
                    let spec = try MigrationSpec.proposal(for: inventory, imageMode: selectedImageMode, progress: reportProgress)
                    let preview = try session.preview(mapping: spec, progress: reportProgress)
                    return (stateDir, inventory, spec, preview)
                }

                guard !Task.isCancelled else {
                    self.errorMessage = "Scan cancelled. Your source folder was not modified."
                    return
                }
                self.stateDirectoryURL = stateDir
                self.inventory = scannedInventory
                self.applyProposedSpecToEditor(proposedSpec, inventory: scannedInventory)
                self.hasUnappliedMappingChanges = false
                self.applyReview(initialReview, preserveExistingDecisions: false)
                self.approvedReview = nil
                self.filingResult = nil
                self.wasInterrupted = false
                self.hasLedgerLocked = false
                self.step = .mappingAndReview
            } catch is CancellationError {
                self.errorMessage = "Scan cancelled. Your source folder was not modified."
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
        activeTask = task
        await task.value
    }

    // MARK: - Step 2 actions

    public func setJoinColumn(_ column: String) {
        guard !isBusy, joinColumn != column else { return }
        joinColumn = column
        hasUnappliedMappingChanges = true
    }

    public func setJoinMatchBy(_ match: MigrationSpec.Match) {
        guard !isBusy, joinMatchBy != match else { return }
        joinMatchBy = match
        hasUnappliedMappingChanges = true
    }

    public func setUseRegister(_ enabled: Bool) {
        guard !isBusy, useRegister != enabled else { return }
        useRegister = enabled
        hasUnappliedMappingChanges = true
    }

    public func setImageMode(_ mode: MigrationSpec.ImageMode) {
        guard !isBusy, imageMode != mode else { return }
        imageMode = mode
        hasUnappliedMappingChanges = true
    }

    public func addColumnRule() {
        guard !isBusy, let table = activeTable, !table.columns.isEmpty else { return }
        let usedColumns = Set(columnRules.map(\.column))
        let nextColumn = table.columns.first(where: { !usedColumns.contains($0) && $0 != joinColumn })
            ?? table.columns.first!
        let usedFields = Set(columnRules.map(\.field))
        let nextField = MigrationWizardFieldOption.all.first(where: { !usedFields.contains($0.id) })?.id ?? "title"
        let (parser, separator) = MigrationWizardFieldOption.defaultParser(for: nextField)
        columnRules.append(.init(column: nextColumn, field: nextField, parser: parser, separator: separator))
        hasUnappliedMappingChanges = true
    }

    public func removeColumnRule(id: UUID) {
        guard !isBusy else { return }
        let before = columnRules.count
        columnRules.removeAll { $0.id == id }
        if columnRules.count != before {
            hasUnappliedMappingChanges = true
        }
    }

    public func updateColumn(for ruleID: UUID, to newColumn: String) {
        guard !isBusy, let index = columnRules.firstIndex(where: { $0.id == ruleID }),
              columnRules[index].column != newColumn else { return }
        columnRules[index].column = newColumn
        hasUnappliedMappingChanges = true
    }

    public func updateField(for ruleID: UUID, to newField: String) {
        guard !isBusy, let index = columnRules.firstIndex(where: { $0.id == ruleID }),
              columnRules[index].field != newField else { return }
        columnRules[index].field = newField
        let (parser, separator) = MigrationWizardFieldOption.defaultParser(for: newField)
        columnRules[index].parser = parser
        columnRules[index].separator = separator
        hasUnappliedMappingChanges = true
    }

    public func refreshPreviewWithCurrentMapping() async {
        guard let stateDir = stateDirectoryURL, let currentInventory = inventory, !isBusy else { return }
        errorMessage = nil
        isBusy = true
        progress = .init(phaseTitle: "Updating record preview…")

        let currentUseRegister = useRegister && activeTable != nil
        let currentJoin: MigrationSpec.RegisterJoin? = currentUseRegister && !joinColumn.isEmpty
            ? .init(column: joinColumn, matchBy: joinMatchBy)
            : nil
        let currentColumns: [MigrationSpec.ColumnMapping] = currentUseRegister
            ? columnRules.map(\.specMapping)
            : []
        let currentImageMode = imageMode
        let reportProgress = makeProgressHandler()

        let task = Task<Void, Never> {
            defer {
                self.isBusy = false
                self.progress = nil
                self.activeTask = nil
            }
            do {
                let updatedReview = try await Self.runWorker {
                    let session = try MigrationSession(stateDirectory: stateDir)
                    let spec = try MigrationSpec.proposal(
                        for: currentInventory,
                        imageMode: currentImageMode,
                        useRegister: currentUseRegister,
                        join: currentJoin,
                        columns: currentColumns,
                        progress: reportProgress
                    )
                    return try session.preview(mapping: spec, progress: reportProgress)
                }

                guard !Task.isCancelled else {
                    self.errorMessage = "Preview update cancelled."
                    return
                }
                self.applyReview(updatedReview, preserveExistingDecisions: true)
                self.hasUnappliedMappingChanges = false
                self.approvedReview = nil
            } catch is CancellationError {
                self.errorMessage = "Preview update cancelled."
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
        activeTask = task
        await task.value
    }

    public func setDecision(_ decision: MigrationManifest.Decision, for entryID: String) {
        guard let entry = review?.plan.entries.first(where: { $0.id == entryID }) else { return }
        if decision == .accept && !entry.canAccept {
            errorMessage = "This item has a blocking issue and cannot be approved until resolved."
            return
        }
        errorMessage = nil
        decisions[entryID] = decision
    }

    public func approveAllReady() {
        guard let entries = review?.plan.entries else { return }
        errorMessage = nil
        for entry in entries where entry.canAccept && (decisions[entry.id] ?? .review) != .skip {
            decisions[entry.id] = .accept
        }
    }

    public func skipUnresolved() {
        guard let entries = review?.plan.entries else { return }
        errorMessage = nil
        for entry in entries where !entry.canAccept {
            decisions[entry.id] = .skip
        }
    }

    public func commitReviewAndContinue() async {
        guard let stateDir = stateDirectoryURL, let currentReview = review, canProceedToDestination else { return }
        errorMessage = nil
        isBusy = true
        progress = .init(phaseTitle: "Recording your review decisions…")

        let decisionsSnapshot = decisions
        let notesSnapshot = notes.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        let task = Task<Void, Never> {
            defer {
                self.isBusy = false
                self.progress = nil
                self.activeTask = nil
            }
            do {
                let committed = try await Self.runWorker {
                    let session = try MigrationSession(stateDirectory: stateDir)
                    return try session.apply(decisions: decisionsSnapshot, notes: notesSnapshot, to: currentReview)
                }
                guard !Task.isCancelled else {
                    self.errorMessage = "Cancelled before saving decisions."
                    return
                }
                self.review = committed
                self.approvedReview = committed
                self.step = .destinationAndFiling
            } catch is CancellationError {
                self.errorMessage = "Cancelled before saving decisions."
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
        activeTask = task
        await task.value
    }

    // MARK: - Reopening an interrupted filing

    public func findInterruptedFilings() async {
        let root = stateRootURL
        let saved = try? await Self.runWorker(priority: .utility) {
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
            let directories = try FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles
            )
            return directories.compactMap { directory -> InterruptedFiling? in
                let name = directory.lastPathComponent
                guard !Task.isCancelled, name.hasPrefix("session-"),
                      UUID(uuidString: String(name.dropFirst("session-".count))) != nil,
                      let values = try? directory.resourceValues(forKeys: keys),
                      values.isDirectory == true, values.isSymbolicLink != true,
                      let session = try? MigrationSession(stateDirectory: directory),
                      let destination = try? session.interruptedFilingDestination() else { return nil }
                return InterruptedFiling(id: directory, destination: destination)
            }.sorted { $0.destination.path < $1.destination.path }
        }
        guard !Task.isCancelled, step == .source else { return }
        interruptedFilings = saved ?? []
    }

    public func reopenInterruptedFiling(_ saved: InterruptedFiling) async {
        guard step == .source, !isBusy else { return }
        errorMessage = nil
        isBusy = true
        progress = .init(phaseTitle: "Opening saved filing job…")

        let task = Task<Void, Never> {
            defer {
                self.isBusy = false
                self.progress = nil
                self.activeTask = nil
            }
            do {
                let recovery = try await Self.runWorker {
                    let session = try MigrationSession(stateDirectory: saved.id)
                    return try session.interruptedFiling()
                }
                try Task.checkCancellation()
                guard let restored = recovery, restored.destination == saved.destination else {
                    self.errorMessage = "This filing job is no longer available to resume."
                    return
                }
                self.presetDetectionTask?.cancel()
                self.presetDetectionGeneration += 1
                self.clearDownstreamState()
                self.stateDirectoryURL = saved.id
                self.sourceFolder = restored.source
                self.originalsFolder = restored.originals
                self.metadataFile = restored.metadata
                self.destinationFolder = restored.destination
                self.imageMode = restored.imageMode ?? .stage
                self.applyReview(restored.review, preserveExistingDecisions: false)
                self.approvedReview = restored.review
                self.hasLedgerLocked = true
                self.wasInterrupted = true
                self.step = .destinationAndFiling
            } catch is CancellationError {
                self.errorMessage = "Opening the saved filing job was cancelled."
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
        activeTask = task
        await task.value
    }

    // MARK: - Step 3 actions

    public func selectDestinationFolder(_ url: URL) {
        guard !isDestinationLocked else {
            errorMessage = "Filing has already started for this session. Resume filing with the current destination, or start over for a new destination."
            return
        }
        errorMessage = nil
        destinationFolder = url
    }

    public func fileApprovedCopies() async {
        guard canStartFiling,
              let stateDir = stateDirectoryURL,
              let approved = approvedReview,
              let destination = destinationFolder else { return }
        errorMessage = nil
        wasInterrupted = false
        isBusy = true
        progress = .init(phaseTitle: "Preparing to file approved copies…")

        let pdfPreparer = preparePDF
        let reportProgress = makeProgressHandler()

        let task = Task<Void, Never> {
            defer {
                self.isBusy = false
                self.progress = nil
                self.activeTask = nil
            }
            do {
                let (result, summaries) = try await Self.runWorker {
                    let session = try MigrationSession(stateDirectory: stateDir)
                    let result = try session.fileApproved(approved, to: destination, progress: reportProgress, preparePDF: pdfPreparer)
                    let summaries = Self.buildIntakeSummaries(from: result.processorIntakeFolders)
                    return (result, summaries)
                }

                // If filing finished and verified cleanly right as cancel was pressed, keep the verified result
                // instead of discarding it and stranding the user.
                self.filingResult = result
                self.hasLedgerLocked = true
                self.verificationText = String(decoding: result.verification, as: UTF8.self)
                self.receiptText = result.receipt.map { String(decoding: $0, as: UTF8.self) } ?? ""
                self.stagedIntakeSummaries = summaries
            } catch is CancellationError {
                let ledgerExists = FileManager.default.fileExists(
                    atPath: stateDir.appendingPathComponent(MigrationImport.ledgerName).path
                )
                self.hasLedgerLocked = self.hasLedgerLocked || ledgerExists
                self.wasInterrupted = true
                self.errorMessage = "Filing paused. Leave the destination folder in place and click Resume Filing to continue safely."
            } catch {
                let ledgerExists = FileManager.default.fileExists(
                    atPath: stateDir.appendingPathComponent(MigrationImport.ledgerName).path
                )
                if ledgerExists {
                    self.hasLedgerLocked = true
                    self.wasInterrupted = true
                }
                self.errorMessage = error.localizedDescription
            }
        }
        activeTask = task
        await task.value
    }

    public func continueToHandoff() {
        guard filingResult != nil else { return }
        step = .handoff
    }

    // MARK: - Step 4 actions

    public func handoffToOCRQueue() async {
        guard let folders = filingResult?.processorIntakeFolders,
              !folders.isEmpty,
              !isHandingOff,
              !hasCompletedHandoff else { return }
        isHandingOff = true
        defer { isHandingOff = false }
        errorMessage = nil
        let outcome = await handoffHandler(folders)
        handoffStatus = outcome
        if case .failed(let message) = outcome {
            errorMessage = message
        }
    }

    // MARK: - Cancellation & reset

    public func cancelActiveOperation() {
        activeTask?.cancel()
    }

    public func goBack() {
        guard !isBusy else { return }
        errorMessage = nil
        switch step {
        case .source: break
        case .mappingAndReview:
            step = .source
        case .destinationAndFiling:
            if !isDestinationLocked {
                step = .mappingAndReview
            }
        case .handoff:
            step = .destinationAndFiling
        }
    }

    public func resetForNewMigration() {
        cancelActiveOperation()
        presetDetectionTask?.cancel()
        presetDetectionGeneration += 1
        errorMessage = nil
        step = .source
        sourceFolder = nil
        metadataFile = nil
        originalsFolder = nil
        preset = .folder
        detectedPresetNote = nil
        worksheetName = ""
        destinationFolder = nil
        clearDownstreamState()
    }

    // MARK: - Helpers

    private func scheduleBackgroundPresetDetection() {
        presetDetectionTask?.cancel()
        presetDetectionGeneration += 1
        let generation = presetDetectionGeneration
        let source = sourceFolder
        let metadata = metadataFile
        presetDetectionTask = Task { [weak self] in
            let detected = await Task.detached(priority: .utility) {
                MigrationWizardPresetDetector.detect(sourceFolder: source, metadataFile: metadata)
            }.value
            guard !Task.isCancelled, let self, self.presetDetectionGeneration == generation else { return }
            if metadata != nil || detected.preset != .folder {
                self.preset = detected.preset
                self.detectedPresetNote = detected.note
            }
        }
    }

    private func makeProgressHandler() -> MigrationProgress.Handler {
        { [weak self] event in
            Task { @MainActor [weak self] in
                self?.progress = MigrationWizardProgressSnapshot(from: event)
            }
        }
    }

    private static func runWorker<T: Sendable>(
        priority: TaskPriority = .userInitiated,
        _ body: @escaping @Sendable () throws -> T
    ) async throws -> T {
        let worker = Task.detached(priority: priority) { try body() }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private func clearDownstreamState() {
        stateDirectoryURL = nil
        inventory = nil
        useRegister = true
        joinColumn = ""
        joinMatchBy = .path
        columnRules = []
        hasUnappliedMappingChanges = false
        review = nil
        decisions = [:]
        notes = [:]
        filter = .all
        selectedEntryID = nil
        approvedReview = nil
        filingResult = nil
        receiptText = ""
        verificationText = ""
        wasInterrupted = false
        hasLedgerLocked = false
        stagedIntakeSummaries = []
        handoffStatus = nil
    }

    private func applyProposedSpecToEditor(_ spec: MigrationSpec, inventory: MigrationInventory) {
        if let table = inventory.tables.first {
            useRegister = true
            if let join = spec.registerJoin {
                joinColumn = join.column
                joinMatchBy = join.matchBy
            } else {
                joinColumn = table.columns.first ?? ""
                joinMatchBy = .path
            }
            columnRules = spec.columnMappings.map {
                MigrationWizardColumnRule(column: $0.column, field: $0.field, parser: $0.parser, separator: $0.separator)
            }
        } else {
            useRegister = false
            joinColumn = ""
            columnRules = []
        }
    }

    private func applyReview(_ newReview: MigrationArtifacts.Review, preserveExistingDecisions: Bool) {
        let oldDecisions = preserveExistingDecisions ? decisions : [:]
        let oldNotes = preserveExistingDecisions ? notes : [:]
        review = newReview
        var nextDecisions: [String: MigrationManifest.Decision] = [:]
        var nextNotes: [String: String] = [:]
        for entry in newReview.plan.entries {
            if let existing = oldDecisions[entry.id] {
                if existing == .accept && !entry.canAccept {
                    nextDecisions[entry.id] = .review
                } else {
                    nextDecisions[entry.id] = existing
                }
            } else {
                nextDecisions[entry.id] = entry.decision
            }
            if let note = oldNotes[entry.id] {
                nextNotes[entry.id] = note
            } else if let note = entry.note {
                nextNotes[entry.id] = note
            }
        }
        decisions = nextDecisions
        notes = nextNotes
        if selectedEntryID == nil || !newReview.plan.entries.contains(where: { $0.id == selectedEntryID }) {
            selectedEntryID = newReview.plan.entries.first?.id
        }
    }

    private nonisolated static func makePrivateStateDirectory(under root: URL) throws -> URL {
        let fm = FileManager.default
        if !fm.fileExists(atPath: root.path) {
            try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let dir = root.appendingPathComponent("session-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return dir
    }

    private nonisolated static func buildIntakeSummaries(from folders: [URL]) -> [MigrationWizardStagedIntakeSummary] {
        folders.compactMap { folder in
            guard let record = try? MigrationIntake.read(in: folder) else { return nil }
            let merged = record.documentFields
                .merging(record.fileFields) { current, _ in current }
                .merging(record.containers) { current, _ in current }
            let fields = merged.keys.sorted().compactMap { key -> (String, String)? in
                guard let fact = merged[key] else { return nil }
                return (MigrationWizardFieldOption.label(for: key), fact.value.display)
            }
            return MigrationWizardStagedIntakeSummary(
                folderURL: folder,
                targetPath: record.target,
                pageCount: record.pages.count,
                fieldSummary: fields
            )
        }
    }
}
