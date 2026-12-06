import SwiftUI
import AppKit
import ArchiveCore
import ArchiveCoreUI

extension NavigationWindowView {
    // MARK: Tag cloud (right margin)

    var tagCloudPanel: some View {
        let allTags = model.tagCloud
        let cloud = NavigationModel.tagCloud(allTags, minimumCount: tagCloudMinCount, keeping: model.filter.subjects)
        let maxCount = max(1, cloud.map(\.count).max() ?? 1)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Tags in view").font(.headline)
                Spacer()
                Text(cloud.count == allTags.count ? "\(cloud.count)" : "\(cloud.count) of \(allTags.count)")
                    .foregroundStyle(.primary).font(.caption)
            }
            .padding([.horizontal, .top], 10)
            TagCloudThresholdControl(minimumCount: $tagCloudMinCount,
                                     maximumCount: allTags.map(\.count).max() ?? 1)
                .padding(.horizontal, 10).padding(.vertical, 6)
            Divider()
            if cloud.isEmpty {
                Text(allTags.isEmpty ? "No tags in the current view."
                                     : "No tag is on \(tagCloudMinCount) or more of the files in view.")
                    .foregroundStyle(.secondary).font(.callout)
                    .multilineTextAlignment(.center).padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    FlowLayout(spacing: 8) {
                        ForEach(cloud, id: \.tag) { item in
                            let active = model.filter.hasSubject(item.tag)
                            Button {
                                toggleFilterTag(item.tag, active: active)
                            } label: {
                                Text(item.tag)
                                    .font(.system(size: tagCloudFontSize(item.count, max: maxCount)))
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                                    .foregroundStyle(active ? Color.accentColor : .primary)
                            }
                            .buttonStyle(.plain)
                            .help("\(item.tag) — \(item.count) file\(item.count == 1 ? "" : "s") · click to \(active ? "remove" : "add") as a tag filter")
                            .accessibilityIdentifier("ar.tagCloud.tag")
                            .contextMenu {
                                Button(active ? "Remove from tag filter" : "Add to tag filter") {
                                    toggleFilterTag(item.tag, active: active)
                                }
                                Button("Filter to only this tag") { model.changeFilters { $0.subjects = [item.tag] } }
                                // Both open Window ▸ Tags (W40.tag-window-reader).
                                Button("Rename tag…") {
                                    openWindow(id: WindowID.tags)
                                    model.showTagInTagsWindow(item.tag)
                                }
                                Button("Find similar tags…") {
                                    openWindow(id: WindowID.tags)
                                    model.showSimilarInTagsWindow()
                                }
                                Divider()
                                Button("Select files with this tag") { model.selectFiles(withTag: item.tag) }
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(width: tagCloudWidth)
        .background(Color(nsColor: .controlBackgroundColor))
        .accessibilityIdentifier("ar.tagCloud")
    }

    /// Map a tag's file-count to a font size (11…26 pt) using **logarithmic** scaling so high-count
    /// outliers don't crush mid-range tags into uniformly tiny text.
    /// Gradient at maxCount=1000: count 1→11pt, 10→16pt, 100→21pt, 1000→26pt.
    func tagCloudFontSize(_ count: Int, max maxCount: Int) -> CGFloat {
        guard maxCount > 1 else { return 14 }
        let ratio = log(Double(max(1, count))) / log(Double(maxCount))
        return 11 + CGFloat(ratio) * 15
    }

    // MARK: Filter bar

    var filterBar: some View {
        HStack(spacing: 8) {
            readFilterPicker
            FilenameFilterField(text: Binding(get: { model.filterSearchText }, set: { model.editFilterText(.name, to: $0) }),
                                onEndEditing: { model.endFilterTextEdit(.name) }, onEscape: focusDocumentList)
                .frame(minWidth: 100, maxWidth: .infinity)
                .help("Filter the list by file name")
                .accessibilityLabel("Filter file name")
                .accessibilityIdentifier("ar.filter.name")
            TextField("Search OCR text…", text: Binding(get: { model.fullTextQuery }, set: { model.editFilterText(.ocr, to: $0) }))
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 125, maxWidth: .infinity)
                .focused($searchFocused)
                .onExitCommand(perform: focusDocumentList)
                .help("Search document OCR text. If the index has no direct match, Reader tries similar spellings.")
                .accessibilityLabel("Search OCR text")
                .accessibilityIdentifier("ar.filter.ocr")
            if model.ftsPaths != nil {
                Button { model.removeFilter(.text) } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .help("Clear full-text search")
                .accessibilityIdentifier("ar.filter.ocrClear")
            }
            Button("Advanced…") { model.openAdvancedSearch() }
                .fixedSize()
                .help(ReaderCommand.advancedSearch.help)
                .accessibilityIdentifier("ar.filter.advanced")
            let count = model.activeFilterChips.count
            Button {
                filterPanel = .overview
                tagFilterFocusToken = 0
                showingFilters.toggle()
            } label: {
                Label(count == 0 ? "Filters" : "Filters (\(count))", systemImage: "line.3.horizontal.decrease.circle")
            }
            .fixedSize()
            .accessibilityIdentifier("ar.filter.more")
            .popover(isPresented: $showingFilters, arrowEdge: .bottom) {
                Group {
                    switch filterPanel {
                    case .overview: filtersOverview
                    case .dates: dateFilterPopover
                    case .containers:
                        ContainerFacetFilterPopover(model: model, done: { filterPanel = .overview }) {
                            showingFilters = false
                            model.openContainerLevels()
                        }
                    }
                }
                .onExitCommand(perform: focusDocumentList)
            }
        }
        .padding(8)
    }

    private var filtersOverview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Quality")
                qualityFilters
            }
            HStack {
                Text("Tags")
                subjectFilterField
            }
            HStack {
                dateFilterButton
                containerFacetButton
            }
            Toggle(ArchiveSearchTokenizer.foldingTitle, isOn: $model.historicalSpellingFolding)
                .help(ArchiveSearchTokenizer.foldingHelp)
                .accessibilityIdentifier("ar.filter.historicalSpelling")
            let chips = model.activeFilterChips
            if !chips.isEmpty { activeFilterChipRow(chips) }
            if model.filter.isActive || !model.filterSearchText.trimmingCharacters(in: .whitespaces).isEmpty
                || model.ftsPaths != nil {
                Divider()
                VStack(alignment: .leading, spacing: 6) { filterBarTrailingButtons }
            }
        }
        .padding(14)
        .frame(width: 360, alignment: .leading)
    }

    func activeFilterChipRow(_ chips: [ActiveFilterChip]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("In effect:").foregroundStyle(.secondary).font(.callout)
                .accessibilityHidden(true)
            FlowLayout(spacing: 6) {
                ForEach(chips) { chip in
                    ActiveFilterChipView(label: chip.label, phrase: chip.phrase,
                                         identifier: chip.accessibilityIdentifier) {
                        model.removeFilter(chip.facet)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filters in effect")
        .accessibilityIdentifier("ar.filter.chips")
    }

    private var readFilterPicker: some View {
        Picker("Read state", selection: filterBinding(\.read)) {
            Text("All files").tag(ReadFilter.all)
            Text("Unread").tag(ReadFilter.unread)
            Text("Read").tag(ReadFilter.read)
            Text("No read-state").tag(ReadFilter.noReadState)
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .help("Filter the list by read state")
        .accessibilityIdentifier("ar.filter.readState")
    }

    private var qualityFilters: some View {
        HStack(spacing: 4) {
            // Q1 → Q3, the order of the row Quality pop-up and the tag editor (W40.fix-reader-visual-polish).
            ForEach(QualityLevels.all, id: \.self) { q in
                Toggle("Q\(q)", isOn: Binding(
                    get: { model.filter.qualities.contains(q) },
                    set: { on in
                        model.changeFilters {
                            if on { $0.qualities.insert(q) } else { $0.qualities.remove(q) }
                        }
                    }))
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Show only documents at quality Q\(q)")
                .accessibilityIdentifier("ar.filter.quality.Q\(q)")
            }
        }
        .fixedSize()
    }

    private var dateFilterButton: some View {
        Button {
            dateFromDraft = LibraryFilter.yearText(model.filter.dateFromYear)
            dateToDraft = LibraryFilter.yearText(model.filter.dateToYear)
            dateRoleDraft = model.filter.dateRangeRoles
            filterPanel = .dates
        } label: {
            if let years = model.filter.dateYearsSummary {
                Label(years, systemImage: "calendar")
            } else {
                Label("Dates", systemImage: "calendar")
            }
        }
        .controlSize(.small)
        .fixedSize()
        .help("Filter by year. Dates that overlap the selected years are included.")
        .accessibilityIdentifier("ar.filter.dates")
    }

    private var containerFacetButton: some View {
        let active = model.filter.activeContainerFacets
        return Button { filterPanel = .containers } label: {
            Label(active.isEmpty ? "Containers" : "Containers (\(active.count))", systemImage: "archivebox")
        }
        .controlSize(.small)
        .fixedSize()
        .help("Filter by repository, collection, accession, series or container: from the folder levels "
              + "(File ▸ Container Levels…) and the container records the apps keep beside the files")
        .accessibilityIdentifier("ar.filter.containers")
    }

    @ViewBuilder
    private var filterBarTrailingButtons: some View {
        Button("Save as Smart Folder") { showingFilters = false; model.showingSaveDialog = true }
            .help("Save these filters as a smart folder in the sidebar")
            .accessibilityIdentifier("ar.filter.saveSmartFolder")
        if model.canSaveFiltersToScope, let folder = model.savedScope {
            Button {
                showingFilters = false
                confirmingSaveFiltersToScope = true
            } label: {
                Text("Save to “\(folder.name)”").lineLimit(1)
            }
            .help("Make these filters part of the smart folder's own rules")
            .accessibilityIdentifier("ar.filter.saveTo")
        }
        Button("Clear All") { model.clearUserFilters() }
            .help(model.clearAllHelp)
            .accessibilityIdentifier("ar.filter.clear")
    }

    private var dateFilterPopover: some View {
        let from = DateFieldEntry.filterYear(dateFromDraft)
        let to = DateFieldEntry.filterYear(dateToDraft)
        let hasFrom = !dateFromDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasTo = !dateToDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let invalid = (hasFrom && from == nil) || (hasTo && to == nil)
        let reversed = from.flatMap { first in to.map { first > $0 } } ?? false
        return VStack(alignment: .leading, spacing: 8) {
            Text("Year range").font(.headline)
            HStack(spacing: 4) {
                TextField("From", text: $dateFromDraft)
                    .accessibilityIdentifier("ar.filter.dateFrom")
                Text("\u{2013}").foregroundStyle(.secondary)
                TextField("To", text: $dateToDraft)
                    .accessibilityIdentifier("ar.filter.dateTo")
            }
            .textFieldStyle(.roundedBorder)
            .frame(width: 160)
            .help("Enter a year such as 1958, 14 CE, or 44 BCE. Either end can be left empty.")
            if invalid || reversed {
                Text(reversed ? "The first year must come before or equal the last year."
                    : "Enter a year such as 1958 or 44 BCE.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            // The own date by default; the covering letter's date only when asked (W40.suite-date-design).
            Toggle("Also match sent-with dates", isOn: Binding(
                get: { dateRoleDraft == .either },
                set: { dateRoleDraft = $0 ? .either : .own }))
                .controlSize(.small)
                .help("Also match the date of the letter a document was sent with. Advanced Search can search that date alone.")
                .accessibilityIdentifier("ar.filter.dateSentWith")
            HStack {
                Button("Clear") {
                    dateFromDraft = ""
                    dateToDraft = ""
                    dateRoleDraft = .own
                }
                .disabled(!hasFrom && !hasTo)
                Button("Cancel") { filterPanel = .overview }
                Spacer()
                Button("Done") {
                    model.changeFilters {
                        $0.dateFromYear = from
                        $0.dateToYear = to
                        $0.dateRangeRole = dateRoleDraft
                    }
                    filterPanel = .overview
                }
                .disabled(invalid || reversed)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12).frame(width: 220)
        // Opaque: the popover's own vibrant material let the column headers and tag chips behind it read
        // through the From/To fields in dark mode (W40.fix-reader-visual-polish).
        .background(Color(nsColor: .windowBackgroundColor))
    }

    /// Existing tags offered for autocomplete — the library's distinct topical tags, minus any already
    /// chosen. (`allSubjects` is the deduped topical-tag set the model already maintains.)
    private var tagSuggestions: [String] {
        model.allSubjects.filter { !model.filter.hasSubject($0) && !DocumentTags.isDateFacetLike($0) }
    }
    private var subjectFilterField: some View {
        HStack(spacing: 4) {
            // Selected tag filters are TOKENS INSIDE this field (not chips beside it). Besides matching the
            // way the control reads, this is the BUG-3 fix: a bounded, compressible token field means adding
            // filters adds no width to the filter bar, so the content column can't be pushed past the window
            // and the file table no longer shifts left. See SubjectFilterTokenField + KNOWN_ISSUES_HISTORY.md.
            SubjectFilterTokenField(
                subjects: filterBinding(\.subjects),
                suggestions: tagSuggestions,
                placeholder: "Filter by tag…",
                focusToken: showingFilters ? tagFilterFocusToken : 0
            )
            .frame(minWidth: 140, idealWidth: 220, maxWidth: 220)   // gives way first in a narrow window
            .help("Filter by tag — a file must carry every tag here (Advanced Search matches any of several); type to autocomplete existing tags; Return adds it; select a token and press ⌫ to remove")
        }
    }

    private func filterBinding<Value>(_ key: WritableKeyPath<LibraryFilter, Value>) -> Binding<Value> {
        Binding(get: { model.filter[keyPath: key] }, set: { value in model.changeFilters { $0[keyPath: key] = value } })
    }

    private func toggleFilterTag(_ tag: String, active: Bool) {
        model.changeFilters {
            if active { $0.removeSubject(tag) } else { $0.insertSubject(tag) }
        }
    }
}
