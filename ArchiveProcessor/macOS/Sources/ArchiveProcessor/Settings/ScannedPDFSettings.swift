import Foundation
import ProcessorCore
import VisionOCRKit

/// Scanned PDFs mode's own saved choices (W52.proc-pdf-settings-wizard; plan `execution-plans/scanned-pdf-mode.md` §4
/// Stage 3). One JSON value under `DefaultsKeys.scannedPDFSettings`, entirely apart from Archival Photos' flags and
/// `SettingsLayers`: choosing a reader, a folder or a preset here never changes what a Process Files run uses. What it
/// shares is what already belongs to the Mac rather than to a mode: saved API keys, the subscription CLI, the gateway and
/// the models the app has downloaded. The reader is stored as a `ReaderChoice` tag, so both modes name a reader the same
/// way while each keeps its own pick.
///
/// Decoding is per field: a missing or unreadable field takes its default, so a value saved before a field existed still
/// loads (there is nothing older to migrate; owner, 2026-08-01).
struct ScannedPDFSettings: Equatable, Sendable {
    enum OutputMode: String, CaseIterable, Identifiable, Sendable {
        case searchablePDF, extractText
        var id: String { rawValue }
        var label: String { self == .searchablePDF ? "Searchable PDF" : "Extract text" }
    }

    /// The reader for every page, as a `ReaderChoice` tag.
    var readerTag: String {
        didSet {
            guard readerTag != oldValue else { return }
            // Becoming the default clears an override. Clear matches to the previous default as well,
            // since earlier versions saved those redundant entries.
            pageKindReaderTags = pageKindReaderTags.filter { $0.value != readerTag && $0.value != oldValue }
        }
    }
    /// Optional readers for particular kinds of page (page-kind raw value → `ReaderChoice` tag); empty means the reader
    /// above reads everything (W52.proc-pdf-page-kind-readers).
    var pageKindReaderTags: [String: String] = [:]
    var outputMode: OutputMode = .searchablePDF
    var textFormat: Prefs.TextFormat = .text
    var besideOriginal = true
    /// The chosen output folder, as a security-scoped bookmark, with its path for display. Used only when
    /// `besideOriginal` is off.
    var outputFolderBookmark: Data?
    var outputFolderPath: String?
    var openWhenDone = false
    var rebuildImages = true
    var warnDigitalText = true
    var useJBIG2 = true
    var photoDetail: Prefs.PhotoDetail = .balanced
    var rebuildMode: Flattener.Mode = .auto
    var joinHyphenated = true
    /// The one setting the Typescript preset changes; only the built-in reader uses it (`readsAnyPageBuiltIn`).
    var languageCorrection = true
    var preserveAnnotations = false
    var linkPrintedNotes = false
    var linkPrintedNavigation = false
    var splitFacingSpreads = false
    var facingSpreadOrder: FacingSpread.Order = .leftToRight
    private(set) var concurrency: Int = ScannedPDFSettings.clampConcurrency(Prefs.defaultConcurrency)
    var hasCompletedSetup = false

    init(readerTag: String) {
        self.readerTag = readerTag
    }

    /// The built-in reader's `ReaderChoice` tag (Apple Vision, read inside the engine).
    static let builtInReaderTag = "appleVision"

    /// Whether the built-in reader reads any page, as the main reader or for a page kind: the only reader that uses
    /// `languageCorrection`, so the option is shown and keys a journal only then (W49.proc-s342-verify, S-342).
    var readsAnyPageBuiltIn: Bool {
        readerTag == Self.builtInReaderTag || activePageKindReaderTags.values.contains(Self.builtInReaderTag)
    }

    /// Whether a run writes a PDF. Extract text writes only text, so the picture, page, hyphen, highlight and printed
    /// link options and the presets that set them are not shown for it (S-342).
    var writesPDF: Bool { outputMode == .searchablePDF }

    /// The presets offered: none for Extract text (each mostly sets PDF options; the spelling toggle stays shown when it
    /// applies), and Typescript (which changes only `languageCorrection`) only when the built-in reader reads a page.
    var offeredPresets: [Prefs.Preset] {
        guard writesPDF else { return [] }
        return [.bookScan, .newspaper, .typescript, .photographs].filter { $0 != .typescript || readsAnyPageBuiltIn }
    }

    static func clampConcurrency(_ value: Int) -> Int { min(max(value, 1), Prefs.maxConcurrency) }

    mutating func setConcurrency(_ value: Int) { concurrency = Self.clampConcurrency(value) }

    /// The page kinds offered for per-kind reader overrides (matching `PageKindName.classifierKinds`).
    static let overridablePageKinds: [PageKindName] = [.typewritten, .printed, .handwritten, .forms]

    /// Active per-page-kind reader overrides: non-empty tags for classifier kinds that differ from `readerTag`.
    var activePageKindReaderTags: [PageKindName: String] {
        var out: [PageKindName: String] = [:]
        for kind in Self.overridablePageKinds {
            if let tag = pageKindReaderTags[kind.rawValue], !tag.isEmpty, tag != readerTag {
                out[kind] = tag
            }
        }
        return out
    }

    /// Sets or clears the override reader tag for `kind`. Clearing or matching `readerTag` removes the entry.
    mutating func setPageKindReaderTag(_ tag: String, for kind: PageKindName) {
        if tag.isEmpty || tag == readerTag {
            pageKindReaderTags.removeValue(forKey: kind.rawValue)
        } else {
            pageKindReaderTags[kind.rawValue] = tag
        }
    }

    // MARK: Presets

    /// Writes the preset's values into these settings and returns the labels of the settings that actually changed,
    /// sorted, in the words each control wears (the standalone app's `Prefs.Preset.settingLabels`). Like the standalone
    /// app, a preset is a starting point and leaves no "using preset X" state; the reader, destination, format, extras
    /// and concurrency are the user's and are never touched. The preset's reading-speed and unsure-word values have no
    /// setting in this mode, and its photographed-page detail is never used (a scanned PDF is never read as a
    /// photograph), so they are not applied; spelling and context is applied only while the built-in reader reads.
    @discardableResult
    mutating func apply(_ preset: Prefs.Preset) -> [String] {
        let v = preset.values
        var changed: [String] = []
        func set<T: Equatable>(_ field: WritableKeyPath<ScannedPDFSettings, T>, _ value: T, _ label: String) {
            if self[keyPath: field] != value { changed.append(label) }
            self[keyPath: field] = value
        }
        set(\.rebuildImages, v.rebuildImages, "Replace old selectable text")
        set(\.useJBIG2, v.useJBIG2, "Make text pages smaller")
        set(\.joinHyphenated, v.joinHyphenated, "Find words broken across two lines")
        set(\.rebuildMode, v.rebuildMode, "Page appearance")
        set(\.photoDetail, v.photoDetail, "Photo detail")
        if readsAnyPageBuiltIn {
            set(\.languageCorrection, v.languageCorrection, "Use spelling and context to help")
        }
        return changed.sorted()
    }

    // MARK: Engine snapshot

    /// The package's settings value for a run, starting from `Prefs.Snapshot.defaults` (never the package's own
    /// `UserDefaults`) with this mode's choices written over it. `rebuildImages` and `rebuildMode` are
    /// `CompressedDocument.write`'s own arguments, and concurrency is the engine's, so they are not in it.
    var snapshot: Prefs.Snapshot {
        var s = Prefs.Snapshot.defaults
        s.mode = outputMode == .searchablePDF ? .searchablePDF : .text
        s.textFormat = textFormat
        s.useJBIG2 = useJBIG2
        s.photoDetail = photoDetail
        s.joinHyphenated = joinHyphenated
        s.languageCorrection = languageCorrection
        s.preserveAnnotations = preserveAnnotations
        return s
    }
}

extension ScannedPDFSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case readerTag, pageKindReaderTags, outputMode, textFormat, besideOriginal, outputFolderBookmark, outputFolderPath
        case openWhenDone, rebuildImages, warnDigitalText, useJBIG2, photoDetail, rebuildMode, joinHyphenated
        case languageCorrection, preserveAnnotations, linkPrintedNotes, linkPrintedNavigation, splitFacingSpreads
        case facingSpreadOrder, concurrency, hasCompletedSetup
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        func raw<R: RawRepresentable>(_ key: CodingKeys, _ fallback: R) -> R where R.RawValue: Decodable {
            ((try? c.decodeIfPresent(R.RawValue.self, forKey: key)) ?? nil).flatMap(R.init(rawValue:)) ?? fallback
        }
        let tag = value(.readerTag, "")
        guard !tag.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .readerTag, in: c, debugDescription: "no reader")
        }
        self.init(readerTag: tag)
        pageKindReaderTags = value(.pageKindReaderTags, pageKindReaderTags)
        outputMode = raw(.outputMode, outputMode)
        textFormat = raw(.textFormat, textFormat)
        besideOriginal = value(.besideOriginal, besideOriginal)
        outputFolderBookmark = value(.outputFolderBookmark, Data?.none)
        // A path is shown only beside the bookmark that grants it, so a lost bookmark reads as no folder chosen.
        outputFolderPath = outputFolderBookmark == nil ? nil : value(.outputFolderPath, String?.none)
        openWhenDone = value(.openWhenDone, openWhenDone)
        rebuildImages = value(.rebuildImages, rebuildImages)
        warnDigitalText = value(.warnDigitalText, warnDigitalText)
        useJBIG2 = value(.useJBIG2, useJBIG2)
        photoDetail = raw(.photoDetail, photoDetail)
        rebuildMode = raw(.rebuildMode, rebuildMode)
        joinHyphenated = value(.joinHyphenated, joinHyphenated)
        languageCorrection = value(.languageCorrection, languageCorrection)
        preserveAnnotations = value(.preserveAnnotations, preserveAnnotations)
        linkPrintedNotes = value(.linkPrintedNotes, linkPrintedNotes)
        linkPrintedNavigation = value(.linkPrintedNavigation, linkPrintedNavigation)
        splitFacingSpreads = value(.splitFacingSpreads, splitFacingSpreads)
        facingSpreadOrder = raw(.facingSpreadOrder, facingSpreadOrder)
        setConcurrency(value(.concurrency, concurrency))
        hasCompletedSetup = value(.hasCompletedSetup, hasCompletedSetup)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(readerTag, forKey: .readerTag)
        try c.encode(pageKindReaderTags, forKey: .pageKindReaderTags)
        try c.encode(outputMode.rawValue, forKey: .outputMode)
        try c.encode(textFormat.rawValue, forKey: .textFormat)
        try c.encode(besideOriginal, forKey: .besideOriginal)
        try c.encodeIfPresent(outputFolderBookmark, forKey: .outputFolderBookmark)
        try c.encodeIfPresent(outputFolderPath, forKey: .outputFolderPath)
        try c.encode(openWhenDone, forKey: .openWhenDone)
        try c.encode(rebuildImages, forKey: .rebuildImages)
        try c.encode(warnDigitalText, forKey: .warnDigitalText)
        try c.encode(useJBIG2, forKey: .useJBIG2)
        try c.encode(photoDetail.rawValue, forKey: .photoDetail)
        try c.encode(rebuildMode.rawValue, forKey: .rebuildMode)
        try c.encode(joinHyphenated, forKey: .joinHyphenated)
        try c.encode(languageCorrection, forKey: .languageCorrection)
        try c.encode(preserveAnnotations, forKey: .preserveAnnotations)
        try c.encode(linkPrintedNotes, forKey: .linkPrintedNotes)
        try c.encode(linkPrintedNavigation, forKey: .linkPrintedNavigation)
        try c.encode(splitFacingSpreads, forKey: .splitFacingSpreads)
        try c.encode(facingSpreadOrder.rawValue, forKey: .facingSpreadOrder)
        try c.encode(concurrency, forKey: .concurrency)
        try c.encode(hasCompletedSetup, forKey: .hasCompletedSetup)
    }
}

/// Reads and writes `ScannedPDFSettings`, touching only `DefaultsKeys.scannedPDFSettings`.
enum ScannedPDFSettingsStore {
    static let key = DefaultsKeys.scannedPDFSettings

    /// The saved settings, or fresh ones when nothing readable is saved. `freshReaderTag` names the reader a fresh setup
    /// starts with (the app's: an installed local reader, otherwise the built-in one; `ScannedPDFSettings.freshReaderTag`).
    static func load(_ d: UserDefaults = .standard, freshReaderTag: () -> String) -> ScannedPDFSettings {
        if let data = d.data(forKey: key),
           let saved = try? JSONDecoder().decode(ScannedPDFSettings.self, from: data) {
            return saved
        }
        return ScannedPDFSettings(readerTag: freshReaderTag())
    }

    static func save(_ settings: ScannedPDFSettings, to d: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        d.set(data, forKey: key)
    }

    static func reset(_ d: UserDefaults = .standard) { d.removeObject(forKey: key) }
}
