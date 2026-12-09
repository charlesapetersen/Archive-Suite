import SwiftUI
import ArchiveCore
import ArchiveCoreUI
import ArchiveNotesCore

/// The **inspector panel**'s fields for the selected note/extract (W40.notes-detail-layout): Round-up or
/// Sources, document DATE (one typed field + a "date uncertain" toggle), QUALITY, the item's
/// folder locations and Zotero. These fields use front matter through `NotesNavigationModel` →
/// `NotesModel`; the model mirrors valid Quality values as Q1...Q3 on this note's own `.md`. Tags are edited in the tag bar under the note (`NoteTagBar`), or above these
/// fields while that bar is hidden (`NoteInspectorPanel`).
///
/// Adapted from Reader's `InlineEditCells.DateCell` + `TagEditorView.dateSection`/`prioritySection`,
/// retargeted from tag writes to the Notes front-matter store. Local field state is seeded from the
/// selected `ItemSummary` on selection change. A date field applies on Return or on leaving it, at the
/// precision typed, and an emptied one clears the date (W40.fix-notes-date-entry: no Set, Clear or
/// precision picker) — never on the programmatic seed, so selecting an item never rewrites its date.
/// Each edit calls the async setter, which normalizes (`Item.normalizedDate`: decade floors the year;
/// month/day downgrade when a lower field is missing), persists atomically, and re-indexes.
///
/// The field rules — how typed text is read, what a commit composes, and the note shown for a day
/// the month cannot have (`Feb 31`, W23.l4) — live in `DateFieldEntry` so they are unit-testable
/// without a window; this view is the `@State` layer over them.
struct NoteMetadataInspector: View {
    @ObservedObject var nav: NotesNavigationModel
    @ObservedObject private var model: NotesModel
    let item: ItemSummary
    @EnvironmentObject private var sourcePreview: SourceBlockPreviewState
    @AppStorage(DisplayCalendarSettings.enabledKey) private var calendarsEnabled = false
    @AppStorage(ZoteroSettingsKey.enabled) private var zoteroEnabled = true

    @State private var dateText = ""
    /// The calendar the date field is typed in (W24.cal1-validator) — `DateFieldEntry.seedText`.
    @State private var entryCalendar: DisplayCalendar = .standard
    // W37.dual-date: the covering letter's ("sent with") date — same field idiom, separate state.
    @State private var swDateText = ""
    @State private var swEntryCalendar: DisplayCalendar = .standard
    /// Which item each field's text belongs to and the text last applied there, so leaving a field
    /// writes only a real edit, and only to the item it was typed for — even when the selection has
    /// already moved on.
    @State private var dateApplied = AppliedText()
    @State private var swApplied = AppliedText()
    @FocusState private var focusedDate: DateRole?
    @State private var extractSources: [ExtractSourceUsage]?
    @State private var extractSourcesFailed = false
    /// W49.notes-block-ids: reverse back-index of snapshot extracts derived from this note.
    @State private var derivedExtracts: (noteID: UUID, refs: [DerivedExtractRef])?
    @State private var roundupYear: Int?
    /// What produced the collections this note's linked PDFs sit in (W46.settings-reader-notes).
    @State private var collectionRecords: [CollectionSettingsRecord] = []
    @State private var collectionRecordsFor: UUID?
    @State private var showsRoundupExplanation = false
    /// Whether the Note options disclosure (Round-up note) is expanded: open when the note is a round-up,
    /// collapsed otherwise (W52.ux-notes-calm), re-decided when selection changes.
    @State private var showsNoteOptions = false
    /// Whether the Sent-with fields are unfolded: open for an item that has a sent-with date, folded otherwise
    /// (W40.suite-date-design), re-decided when the selection changes.
    @State private var showsSentWith = false
    @State private var additionalDateDraftFor: UUID?
    /// The saved metadata is tagged with its note so it never carries over to a different selection.
    @State private var details: (id: UUID, counts: NoteTextStats.Counts, related: [UUID])?

    private enum DateRole: Hashable { case own, sentWith }

    private struct AppliedText {
        var id: UUID?
        var text = ""
        var stored: String?
    }

    private struct StoredDates: Equatable {
        let date: String?
        let precision: Item.DatePrecision?
        let sentWith: ArchiveDate?
        init(_ item: ItemSummary) {
            (date, precision, sentWith) = (item.date, item.datePrecision, item.sentWith)
        }
    }

    private struct SourceLoadKey: Equatable {
        let id: UUID
        let mtime: Double
    }

    private struct InspectorLoadKey: Equatable {
        let source: SourceLoadKey
        let relatedRevision: Int
    }

    private struct DerivedExtractsLoadKey: Equatable {
        let noteID: UUID
        let itemsGeneration: Int
    }

    private struct RoundupLoadKey: Equatable {
        let source: SourceLoadKey
        let archiveAccessRevision: UInt
    }

    init(nav: NotesNavigationModel, item: ItemSummary) {
        self.nav = nav
        self.model = nav.model
        self.item = item
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if item.kind == .extract {
                extractSourcesSection
                Divider()
            } else {
                if let derivedExtracts, derivedExtracts.noteID == item.id, !derivedExtracts.refs.isEmpty {
                    derivedExtractsSection(derivedExtracts.refs)
                    Divider()
                }
                if !collectionRecords.isEmpty {
                    collectionRecordsSection
                    Divider()
                }
            }
            if let details, details.id == item.id, !details.related.isEmpty {
                RelatedNotesSection(model: model, source: item.id, ids: details.related,
                                    open: { nav.openLink(id: $0, block: nil) })
                Divider()
            }
            dateSection
            Divider()
            qualitySection
            Divider()
            // In the inspector rather than above the note (W40.notes-detail-layout, notes-1 row 32).
            LocationsInspector(nav: nav, itemId: item.id)
            if zoteroEnabled && item.kind == .note {
                Divider()
                NoteZoteroInspector(model: nav.model, itemID: item.id)
                    .id(item.id)
            }
            if item.kind == .note {
                Divider()
                noteOptionsSection
            }
            Divider()
            NoteInfoSection(item: item, counts: details?.id == item.id ? details?.counts : nil)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        // A rebuild, append or removal can change the answer while the same note remains open.
        .task(id: DerivedExtractsLoadKey(noteID: item.id, itemsGeneration: nav.model.itemsGeneration)) {
            guard item.kind == .note else { return }
            let refs = await nav.model.extractsDerivedFrom(noteId: item.id)
            guard !Task.isCancelled else { return }
            derivedExtracts = (item.id, refs)
        }
        .onAppear { seed(from: item) }
        .onChange(of: item.id) {   // re-seed only on selection change (WYSIWYG typing)…
            applyDates()           // …after a field still being typed in reaches its own item
            seed(from: item)
        }
        .onChange(of: item.roundup) { _, isRoundup in
            if isRoundup { showsNoteOptions = true }
        }
        // …or when the calendar the fields are typed in changes (the stored date does not).
        .onChange(of: activeCalendar) {
            applyDates()
            seedDates(from: item)
        }
        // The list's Date cell edits the same dates (W40.notes-detail-layout): show a date changed there, unless one
        // of the fields is being typed in or holds text not applied yet, which a reseed would throw away.
        .onChange(of: StoredDates(item)) {
            guard focusedDate == nil, dateText == dateApplied.text, swDateText == swApplied.text else { return }
            seedDates(from: item)
        }
        .onChange(of: focusedDate) { old, _ in
            if old == .own { applyDate() }
            if old == .sentWith { applySentWith() }
        }
        .onDisappear { applyDates() }
        .task(id: InspectorLoadKey(source: SourceLoadKey(id: item.id, mtime: item.mtime),
                                   relatedRevision: model.relatedNotesRevision)) {
            let id = item.id
            let loaded = await model.loadInspectorDetails(for: id)
            guard !Task.isCancelled else { return }
            details = loaded.map { (id, $0.counts, $0.related) }
        }
        .task(id: SourceLoadKey(id: item.id, mtime: item.mtime)) {
            extractSources = nil
            extractSourcesFailed = false
            guard item.kind == .extract else { return }
            let loaded = await nav.model.loadExtractSources(for: item.id)
            guard !Task.isCancelled else { return }
            extractSources = loaded
            extractSourcesFailed = loaded == nil
        }
        .task(id: RoundupLoadKey(source: SourceLoadKey(id: item.id, mtime: item.mtime),
                                archiveAccessRevision: sourcePreview.archiveAccessRevision)) {
            roundupYear = nil
            guard item.kind == .note, item.roundup,
                  let links = await nav.model.loadRoundupSourceLinks(for: item.id) else { return }
            let year = await sourcePreview.roundupYear(for: links)
            guard !Task.isCancelled else { return }
            roundupYear = year
        }
        .task(id: RoundupLoadKey(source: SourceLoadKey(id: item.id, mtime: item.mtime),
                                archiveAccessRevision: sourcePreview.archiveAccessRevision)) {
            // Kept while a save of the same note re-reads them, so the section neither flickers nor folds shut.
            if collectionRecordsFor != item.id { collectionRecords = [] }
            collectionRecordsFor = item.id
            guard item.kind == .note else { collectionRecords = []; return }
            let links = await nav.model.loadReaderSourceLinks(for: item.id)
            let found = links.isEmpty ? [] : await sourcePreview.collectionRecords(for: links)
            guard !Task.isCancelled, found != collectionRecords else { return }
            collectionRecords = found
        }
    }

    /// What a round-up note is and what marking one does (`00-overview.md` §3.5).
    static let roundupExplanation = "For a note that gathers several loosely related documents, usually from one "
        + "year. Marked, it can be found with Advanced Search's Round-up note rule, and when its linked PDFs "
        + "share a year, Notes offers that year as the note's date."

    private var noteOptionsSection: some View {
        DisclosureGroup(isExpanded: $showsNoteOptions) {
            roundupSection.padding(.top, 4)
        } label: {
            Text(item.roundup ? "Note options · Round-up" : "Note options")
                .font(.caption)
                .accessibilityIdentifier("an.detail.noteOptions.heading")
        }
    }

    private var roundupSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Said where it is turned on (notes-1 row 24), but on demand: a tooltip and a ? button, not a
            // paragraph shown at all times (owner, notes-2 row 4).
            HStack(spacing: 4) {
                Toggle("Round-up note", isOn: Binding(get: { item.roundup }, set: { value in
                    let id = item.id
                    Task { await nav.setRoundup(value, for: id) }
                }))
                .help(Self.roundupExplanation)
                .accessibilityIdentifier("an.detail.roundup")
                Button { showsRoundupExplanation.toggle() } label: {
                    Image(systemName: "questionmark.circle")
                }
                .buttonStyle(.borderless)
                .help("What is a round-up note?")
                .accessibilityLabel("What is a round-up note?")
                .accessibilityIdentifier("an.detail.roundup.help")
                .popover(isPresented: $showsRoundupExplanation, arrowEdge: .trailing) {
                    Text(Self.roundupExplanation)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 260, alignment: .leading)
                        .padding(12)
                        .accessibilityIdentifier("an.detail.roundup.explanation")
                }
                .escapeClosesPopover($showsRoundupExplanation)
            }
            if item.roundup, let year = roundupYear,
               item.date != String(year) || item.datePrecision != .year {
                Text("Linked PDFs share the year \(String(year)).")
                    .font(.caption).foregroundStyle(.primary)
                Button("Use \(String(year)) as note date") {
                    entryCalendar = .standard   // a year is always Gregorian
                    dateText = String(year)
                    applyDate()
                }
                .accessibilityIdentifier("an.detail.roundup.useYear")
            }
        }
    }

    // MARK: Extract provenance

    private var extractSourcesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Sources").font(.subheadline.bold())
                    .accessibilityIdentifier("an.detail.sources.heading")
                Spacer()
                if let extractSources {
                    Text("\(extractSources.count) note\(extractSources.count == 1 ? "" : "s")")
                        .font(.caption).foregroundStyle(.primary)
                }
            }
            if let extractSources {
                if extractSources.isEmpty {
                    Text("No note passages yet.").font(.caption).foregroundStyle(.primary)
                }
                ForEach(extractSources) { source in
                    let resolved = sourceDisplay(source)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(resolved.title)
                                .lineLimit(2)
                                .accessibilityLabel(resolved.title)
                                .accessibilityIdentifier("an.detail.sources.note.\(source.id.uuidString).title")
                            if resolved.missing {
                                Text("Source note missing")
                                    .font(.caption2).foregroundStyle(.primary)
                            }
                        }
                        Spacer(minLength: 4)
                        Text("\(source.passageCount) passage\(source.passageCount == 1 ? "" : "s")")
                            .font(.caption).foregroundStyle(.primary)
                            .fixedSize()
                            .accessibilityIdentifier("an.detail.sources.note.\(source.id.uuidString).count")
                    }
                }
            } else if extractSourcesFailed {
                Text("Sources could not be loaded.").font(.caption).foregroundStyle(.primary)
            } else {
                ProgressView("Loading sources…").controlSize(.small)
            }
        }
    }

    /// W49.notes-block-ids: "Extracts made from this note" reverse back-index section.
    private func derivedExtractsSection(_ refs: [DerivedExtractRef]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Extracts from this note (\(refs.count))")
                .font(.subheadline.bold())
                .accessibilityIdentifier("an.detail.derivedExtracts")
            ForEach(refs) { ref in
                Button {
                    nav.openLink(id: ref.id, block: nil)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .foregroundStyle(.secondary)
                        Text(ref.title.isEmpty ? "Untitled extract" : ref.title)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer()
                        if ref.passageCount > 1 {
                            Text("\(ref.passageCount) passages")
                                .font(.caption2)
                                .foregroundStyle(.primary)
                        }
                    }
                }
                .buttonStyle(.link)
            }
        }
    }

    /// The Processor's record of each collection the note's linked PDFs come from, read-only.
    private var collectionRecordsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(collectionRecords.enumerated()), id: \.element.collectionFolder) { index, record in
                CollectionRecordContent(record: record, id: "an.detail.collectionRecord" + (index == 0 ? "" : ".\(index)"))
            }
        }
    }

    private func sourceDisplay(_ source: ExtractSourceUsage) -> (title: String, missing: Bool) {
        if let live = nav.model.allItems.first(where: { $0.id == source.id && $0.kind == .note }) {
            return (live.title.isEmpty ? "Untitled note" : live.title, false)
        }
        return (source.snapshotLabel ?? "Unknown source note", true)
    }

    // MARK: Date

    @ViewBuilder private var dateSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Date").font(.subheadline.bold())
                    .accessibilityIdentifier("an.detail.metadata")
                Spacer()
                addDateMenu
            }
            TextField("e.g. 1968, 1960s, March 1968, 12 March 1968", text: $dateText)
                .textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                .focused($focusedDate, equals: .own)
                .onSubmit { applyDate() }
                .accessibilityLabel("Date")
                .accessibilityIdentifier("an.detail.date.field")
                .help("Enter a date like March 1968, 44 BCE, or a range like 1775..1783.")
            dateMessages(text: dateText, calendar: entryCalendar, id: "an.detail.date")
            if let shown = item.displayDate(calendarsEnabled: calendarsEnabled), let p = item.datePrecision,
               dateText.trimmingCharacters(in: .whitespaces) != shown {
                Text("Saved as \(shown) (\(p.rawValue)).")
                    .font(.caption).foregroundStyle(.primary)
                    .accessibilityIdentifier("an.detail.date.saved")
            }

            if item.date != nil {
                Toggle("Date uncertain (shown in italics)", isOn: uncertainBinding)
                    .accessibilityIdentifier("an.detail.date.uncertain")
            }

            if calendarsEnabled { calendarSection }

            ForEach(item.additionalDates, id: \.wireValue) { date in
                additionalDateField(date)
                    .id(item.id.uuidString + date.wireValue)
            }
            if additionalDateDraftFor == item.id { additionalDateField(nil).id(item.id) }
            if item.sentWith != nil || showsSentWith { sentWithSection }
        }
    }

    private var addDateMenu: some View {
        Menu {
            Button("Additional date") { additionalDateDraftFor = item.id }
                .disabled(additionalDateDraftFor == item.id)
            if item.sentWith == nil {
                Button("Sent with a letter") { showsSentWith = true }
            }
        } label: {
            Text("+ Add date…").font(.caption)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityIdentifier("an.detail.date.add")
    }

    private func additionalDateField(_ date: DateValue?) -> some View {
        let id = item.id
        return AdditionalDateField(date: date, activeCalendar: activeCalendar) { previous, next in
            await nav.model.editAdditionalDate(previous, to: next, for: id)
        } dismissDraft: {
            if additionalDateDraftFor == id { additionalDateDraftFor = nil }
        } messages: { text, calendar in
            dateMessages(text: text, calendar: calendar, id: "an.detail.additionalDate")
        }
    }

    /// What a typed date field needs to say: why the text cannot be read, why a day is dropped, why a
    /// calendar entry is not saved yet, and which calendar the field is typed in.
    @ViewBuilder private func dateMessages(text: String, calendar: DisplayCalendar, id: String) -> some View {
        let (typed, calendar) = DateFieldEntry.resolve(text, calendar: calendar)
        switch typed {
        case .unreadable(let why):
            Text(why).font(.caption).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(id).unreadable")
        case .date(let f, _):
            if let msg = DateFieldEntry.impossibleDayNote(yearText: f.yearText, month: f.month,
                                                          dayText: f.dayText, calendar: calendar) {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(msg).font(.caption).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("\(id).dayWarning")
                }
            }
            if let msg = DateFieldEntry.incompleteNote(yearText: f.yearText, month: f.month,
                                                       dayText: f.dayText, calendar: calendar) {
                Text(msg).font(.caption).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("\(id).incomplete")
            }
        case .empty, .historical:
            EmptyView()
        }
        if let note = Self.entryNote(DateFieldEntry.resolve(text, calendar: calendar).calendar,
                                     active: activeCalendar) {
            Text(note)
                .font(.caption).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(id).entryCalendar")
        }
    }

    /// W24.cal1-toggle: which calendar this item's day-precision dates are shown in. Only offered while
    /// Settings ▸ "Show dates in other calendars" is on. Choosing one never changes the stored date.
    @ViewBuilder private var calendarSection: some View {
        HStack {
            Text("Calendar").frame(width: 54, alignment: .leading)
            Picker("Display calendar", selection: displayCalendarBinding) {
                ForEach(DisplayCalendarSettings.choices, id: \.self) { cal in
                    Text(cal.displayName).tag(cal)
                }
            }
            .labelsHidden().frame(width: 220)
            .accessibilityIdentifier("an.detail.date.calendar")
        }
        if let note = calendarNote {
            Text(note)
                .font(.caption).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("an.detail.date.calendarShown")
        }
    }

    /// "Shown as …" under the picker, or why the stored date is shown instead.
    private var calendarNote: String? {
        guard let cal = item.activeCalendar(calendarsEnabled: true) else { return nil }
        guard let date = item.date else { return nil }
        guard item.datePrecision == .day else {
            return "Only a full day (year, month and day) is shown in \(cal.displayName)."
        }
        if let shown = DisplayCalendarSettings.shown(isoDay: date, in: cal) { return "Shown as \(shown)." }
        return "This date is outside the \(cal.displayName) calendar; shown as stored."
    }

    /// The covering letter's date (W37.dual-date): an item enclosed with a dated letter keeps its own
    /// date above and records the letter's here. Sorting uses the own date and falls back to this one
    /// only when there is no own date — said explicitly below so the fallback is never mistaken for
    /// the item's own date. A level below Date and folded away unless the item has one (W40.suite-date-design,
    /// owner, notes-2 row 25: few items have one and many users never set one).
    @ViewBuilder private var sentWithSection: some View {
        DisclosureGroup(isExpanded: $showsSentWith) {
            sentWithFields.padding(.top, 4)
        } label: {
            Text(item.sentWith == nil ? "Sent with a letter" : "Sent with a letter: \(item.displaySentWith(calendarsEnabled: calendarsEnabled) ?? "")")
                .font(.caption)
                .help("The date of the letter this item was sent with, for an item that came enclosed with one")
                .accessibilityIdentifier("an.detail.sentWith.heading")
        }
        .accessibilityIdentifier("an.detail.sentWith.disclosure")
    }

    @ViewBuilder private var sentWithFields: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("The date of the letter this item was sent with. The Date above stays the item's own date.")
                .font(.caption).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("e.g. 1958, March 1958, 12 March 1958", text: $swDateText)
                .textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                .focused($focusedDate, equals: .sentWith)
                .onSubmit { applySentWith() }
                .accessibilityLabel("Sent-with date")
                .help("Enter a date like March 1958, 44 BCE, or a range like 1775..1783.")
                .accessibilityIdentifier("an.detail.sentWith.field")
            dateMessages(text: swDateText, calendar: swEntryCalendar, id: "an.detail.sentWith")

            if item.sentWith != nil {
                Toggle("Sent-with date uncertain", isOn: sentWithUncertainBinding)
                    .accessibilityIdentifier("an.detail.sentWith.uncertain")
            }

            if let sent = item.displaySentWith(calendarsEnabled: calendarsEnabled),
               item.sortsBySentWith || swDateText.trimmingCharacters(in: .whitespaces) != sent {
                Text(item.sortsBySentWith
                     ? "Sent with: \(sent) — sorted by this date (no own date)."
                     : "Sent with: \(sent)")
                    .font(.caption).foregroundStyle(.primary)
                    .accessibilityIdentifier("an.detail.sentWith.summary")
            }
        }
    }

    // MARK: Quality

    @ViewBuilder private var qualitySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Quality").font(.subheadline.bold())
            QualityFacetRow(quality: item.quality) { q in
                let id = item.id
                Task { await nav.setQuality(q, for: id) }
            }
        }
    }

    // MARK: State ⇄ store

    /// Seed local fields from the selected item's stored dates (no write — see the type doc).
    private func seed(from item: ItemSummary) {
        seedDates(from: item)
        showsSentWith = item.sentWith != nil || item.sentWithUncertain
        showsNoteOptions = item.roundup
        additionalDateDraftFor = nil
    }

    /// Seed both date fields, each in the calendar it is typed in (`DateFieldEntry.seedText`).
    private func seedDates(from item: ItemSummary) {
        let active = item.activeCalendar(calendarsEnabled: calendarsEnabled)
        let own = DateFieldEntry.seedText(storedDate: item.date, precision: item.datePrecision, active: active)
        (dateText, entryCalendar) = (own.text, own.calendar)
        dateApplied = AppliedText(id: item.id, text: own.text, stored: item.date)
        let sent = item.sentWith.map(Item.frontMatterDate)
        let sw = DateFieldEntry.seedText(storedDate: sent?.date, precision: sent?.precision, active: active)
        (swDateText, swEntryCalendar) = (sw.text, sw.calendar)
        swApplied = AppliedText(id: item.id, text: sw.text, stored: sent?.date)
    }

    private var activeCalendar: DisplayCalendar? { item.activeCalendar(calendarsEnabled: calendarsEnabled) }

    /// Under the day row: which calendar the fields are typed in, when one other than Gregorian is in
    /// play. A stored date that is not a whole day is entered in Gregorian even with a calendar chosen.
    private static func entryNote(_ entry: DisplayCalendar, active: DisplayCalendar?) -> String? {
        if entry != .standard {
            return "A whole day is entered in the \(entry.displayName) calendar and stored as its Gregorian day; a year, month or decade is read as Gregorian."
        }
        guard let active, active != .standard else { return nil }
        return "Entered in Gregorian: when selected, the item held no whole day \(active.displayName) can show. Empty the field to enter one in \(active.displayName)."
    }

    private func applyDates() {
        applyDate()
        applySentWith()
    }

    /// Apply the typed own date to the item it was typed for, if it changed since it was last applied.
    private func applyDate() {
        guard let id = dateApplied.id, dateText != dateApplied.text else { return }
        let (typed, calendar) = DateFieldEntry.resolve(dateText, calendar: entryCalendar)
        let (value, precision) = DateFieldEntry.commit(typed: typed, calendar: calendar,
                                                       storedDate: dateApplied.stored)
        guard case .write(let date) = value else { return }
        dateApplied.text = dateText
        dateApplied.stored = date
        if date == nil {   // emptied: the next date is typed in the item's calendar again
            entryCalendar = DateFieldEntry.seedText(storedDate: nil, precision: nil, active: activeCalendar).calendar
        }
        Task { await nav.setDate(date, precision: precision, for: id) }
    }

    /// The same for the covering letter's date.
    private func applySentWith() {
        guard let id = swApplied.id, swDateText != swApplied.text else { return }
        let (typed, calendar) = DateFieldEntry.resolve(swDateText, calendar: swEntryCalendar)
        let (value, precision) = DateFieldEntry.commit(typed: typed, calendar: calendar,
                                                       storedDate: swApplied.stored)
        guard case .write(let date) = value else { return }
        let hadDate = swApplied.stored != nil
        swApplied.text = swDateText
        swApplied.stored = date
        if date == nil {
            swEntryCalendar = DateFieldEntry.seedText(storedDate: nil, precision: nil, active: activeCalendar).calendar
            guard hadDate else { return }   // emptying an empty field is not an edit
        }
        Task { await nav.setSentWith(date, precision: precision, for: id) }
    }

    // Bindings whose setters fire ONLY on user interaction (not on the programmatic `seed`), so
    // selecting an item never triggers a spurious write.
    private var sentWithUncertainBinding: Binding<Bool> {
        Binding(get: { item.sentWithUncertain },
                set: { v in let id = item.id; Task { await nav.setSentWithUncertain(v, for: id) } })
    }
    private var displayCalendarBinding: Binding<DisplayCalendar> {
        Binding(get: { item.displayCalendar ?? .standard },
                set: { v in let id = item.id; Task { await nav.setDisplayCalendar(v, for: id) } })
    }
    private var uncertainBinding: Binding<Bool> {
        Binding(get: { item.dateUncertain },
                set: { v in let id = item.id; Task { await nav.setDateUncertain(v, for: id) } })
    }
}

/// One date field. The model receives a delta against the value this field showed when editing began.
private struct AdditionalDateField<Messages: View>: View {
    let date: DateValue?
    let activeCalendar: DisplayCalendar?
    let write: (DateValue?, DateValue?) async -> Bool
    let dismissDraft: () -> Void
    @ViewBuilder let messages: (String, DisplayCalendar) -> Messages
    @State private var text = ""
    @State private var seededText = ""
    @State private var calendar: DisplayCalendar = .standard
    @State private var saving = false
    @State private var validationMessage: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Additional date", text: $text)
                .textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                .focused($focused)
                .onSubmit { apply() }
                .onExitCommand {
                    guard !saving else { return }
                    text = seededText
                    if date == nil { dismissDraft() }
                }
                .help(date == nil ? "Enter a date like March 1968, 44 BCE, or a range like 1775..1783."
                                  : "Clear the field to remove this date.")
                .accessibilityIdentifier("an.detail.additionalDate.field")
            messages(text, calendar)
            if let validationMessage { Text(validationMessage).font(.caption) }
            if let date {
                Toggle("Additional date uncertain", isOn: Binding(
                    get: { date.uncertain }, set: { apply(uncertain: $0) }))
                    .accessibilityIdentifier("an.detail.additionalDate.uncertain")
            }
        }
        .disabled(saving)
        .onAppear {
            seed()
            if date == nil { focused = true }
        }
        .onChange(of: activeCalendar) {
            if text == seededText { seed() }
        }
        .onChange(of: text) { validationMessage = nil }
        .onChange(of: focused) { _, focused in
            if !focused { apply() }
        }
        .onDisappear { apply() }
    }

    private func seed() {
        let entry = DateFieldEntry.seedText(storedDate: date?.date, precision: date?.precision, active: activeCalendar)
        (text, seededText, calendar) = (entry.text, entry.text, entry.calendar)
    }

    private func apply(uncertain: Bool? = nil) {
        guard !saving, text != seededText || uncertain != nil else { return }
        let next: DateValue?
        if text == seededText, let date, let uncertain {
            next = DateValue(date: date.date, precision: date.precision, uncertain: uncertain)
        } else {
            let resolved = DateFieldEntry.resolve(text, calendar: calendar)
            let (commit, precision) = DateFieldEntry.commit(typed: resolved.typed, calendar: resolved.calendar,
                                                            storedDate: date?.date)
            guard case .write(let value) = commit else { return }
            if let value {
                let normalized = Item.normalizedDate(value, precision: precision)
                guard let stored = normalized.date, let precision = normalized.precision,
                      let parsed = DateValue(date: stored, precision: precision,
                                             uncertain: uncertain ?? date?.uncertain ?? false) else {
                    validationMessage = "Enter a year from 1 to 9999."
                    return
                }
                next = parsed
            } else {
                next = nil
            }
        }
        guard date != next else {
            if date == nil { dismissDraft() }
            return
        }
        saving = true
        Task {
            if await write(date, next) {
                seededText = text
                if date == nil { dismissDraft() }
            }
            saving = false
        }
    }
}

/// The inspector's last section (W49.notes-polish-small; compressed to a 1-line secondary footer in
/// W52.ux-notes-calm): word count + last modified date, with full character count and creation date in tooltip.
/// Primary, not secondary, text: the secondary label colour measured 3.90:1 here in Light, under AA's 4.5:1
/// (W50.rc2-notes-contrast; the caption size keeps the footer quiet).
struct NoteInfoSection: View {
    let item: ItemSummary
    let counts: NoteTextStats.Counts?

    var body: some View {
        HStack(spacing: 4) {
            Text(compactCountsText)
                .accessibilityIdentifier("an.inspector.info.counts")
            Text("·")
                .accessibilityHidden(true)
            Text("Modified \(Self.timestamp(item.modified))")
                .accessibilityIdentifier("an.inspector.info.modified")
        }
        .font(.caption)
        .foregroundStyle(.primary)
        .lineLimit(1)
        .truncationMode(.tail)
        .help("\(countsText) · Created \(Self.timestamp(item.created))")
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("an.inspector.info")
    }

    var compactCountsText: String {
        guard let counts else { return "Counting\u{2026}" }
        let words = counts.words.formatted()
        return "\(words) \(counts.words == 1 ? "word" : "words")"
    }

    var countsText: String {
        guard let counts else { return "Counting\u{2026}" }
        return Self.countsText(counts)
    }

    nonisolated static func countsText(_ counts: NoteTextStats.Counts) -> String {
        let words = counts.words.formatted(), characters = counts.characters.formatted()
        return "\(words) \(counts.words == 1 ? "word" : "words") · "
            + "\(characters) \(counts.characters == 1 ? "character" : "characters")"
    }

    static func timestamp(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}
