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
                                if active { model.filter.removeSubject(item.tag) }
                                else { model.filter.insertSubject(item.tag) }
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
                                    if active { model.filter.removeSubject(item.tag) }
                                    else { model.filter.insertSubject(item.tag) }
                                }
                                Button("Filter to only this tag") { model.filter.subjects = [item.tag] }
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

    /// The filter bar's controls need about 860 pt in one row, which a 900-pt window with its sidebar cannot give
    /// the content column. An HStack that wide overflowed and was centred, pushing the sidebar off the window's
    /// left edge and the needs-attention toggle off its right (W40.fix-reader-narrow-window). So the bar wraps:
    /// `FilterBarLayout` moves a group that does not fit to the next row.
    ///
    /// It is a `Layout`, not a `ViewThatFits` over one-, two- and three-row copies of the controls (as it was until
    /// W40.fix-reader-filter-focus): `ViewThatFits` shows one copy at a time, so when Save/Clear appear (the first
    /// character typed into the file-name filter, say) and the bar no longer fits its copy, it swaps in another, the
    /// text fields are rebuilt and the one being typed in loses the keyboard. Here they keep their identity.
    ///
    /// W40.fix-reader-filter-bar (reader-1 rows 7, 8): the file-name and OCR fields have their own row, a size
    /// larger, and under them every filter and search in effect is a removable chip. Each row is a sibling in the
    /// stack, so the chip row appearing (the first character typed) does not rebuild the field being typed in.
    var filterBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            FilterBarLayout(spacing: 12) {
                filterBarQueryControls
                filterBarTrailingButtons
            }
            filterBarSearchControls
            let chips = model.activeFilterChips
            if !chips.isEmpty { activeFilterChipRow(chips) }
        }
        .padding(8)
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

    /// Read state, quality, tags and dates: what the documents are.
    @ViewBuilder
    var filterBarQueryControls: some View {
        Picker("Read state", selection: $model.filter.read) {
            Text("All").tag(ReadFilter.all)
            Text("Unread").tag(ReadFilter.unread)
            Text("Read").tag(ReadFilter.read)
            Text("No read-state").tag(ReadFilter.noReadState)
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .labelsHidden()
        .help("Filter the list by read state")
        .accessibilityIdentifier("ar.filter.readState")

        HStack(spacing: 4) {
            // Q1 → Q3, the order of the row Quality pop-up and the tag editor (W40.fix-reader-visual-polish).
            ForEach(QualityLevels.all, id: \.self) { q in
                Toggle("Q\(q)", isOn: Binding(
                    get: { model.filter.qualities.contains(q) },
                    set: { on in
                        if on { model.filter.qualities.insert(q) } else { model.filter.qualities.remove(q) }
                    }))
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Show only documents at quality Q\(q)")
                .accessibilityIdentifier("ar.filter.quality.Q\(q)")
            }
        }
        .fixedSize()   // squeezed, the chips collapse to "…" pills

        subjectFilterField

        // W37: a compact button (the bar is already full at narrow widths); the range lives in a popover.
        Button {
            yearRangeDraft = model.filter
            showingDateFilter = true
        } label: {
            if let years = model.filter.dateYearsSummary {
                Label(years, systemImage: "calendar")
            } else {
                Label("Dates", systemImage: "calendar").labelStyle(.iconOnly)
            }
        }
        .controlSize(.small)
        .fixedSize()
        .help("Filter by year: matches a document's own date or the date of the letter it was sent with")
        .accessibilityIdentifier("ar.filter.dates")
        .popover(isPresented: $showingDateFilter) { dateFilterPopover }

        if !model.containerCatalog.isEmpty || !model.filter.activeContainerFacets.isEmpty { containerFacetButton }
    }

    var containerFacetButton: some View {
        let active = model.filter.activeContainerFacets
        return Button { showingContainerFacets.toggle() } label: {
            Label(active.isEmpty ? "Containers" : "Containers (\(active.count))", systemImage: "archivebox")
        }
        .controlSize(.small)
        .fixedSize()
        .help("Filter by repository, collection, accession, series or container: from the folder levels "
              + "(File ▸ Container Levels…) and the container records the apps keep beside the files")
        .accessibilityIdentifier("ar.filter.containers")
        .popover(isPresented: $showingContainerFacets) {
            ContainerFacetFilterPopover(model: model)
        }
    }

    /// File name and OCR text: finding documents by what they contain, on their own row (W40.fix-reader-filter-bar).
    /// The two health filters, turned on from the Library health popover (W40.fix-reader-health-counts), show as
    /// chips in the row below while on.
    var filterBarSearchControls: some View {
        HStack(spacing: 12) {
            FilenameFilterField(text: $model.filterSearchText)
                .frame(minWidth: 140, idealWidth: 260, maxWidth: 300)   // a narrow window must not squeeze it to nothing
                .help("Filter the list by file name")
                .accessibilityLabel("Filter file name")
                .accessibilityIdentifier("ar.filter.name")

            HStack(spacing: 4) {
                Image(systemName: "text.magnifyingglass")
                    .foregroundStyle(model.ftsPaths != nil ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)
                TextField("Search OCR text…", text: $model.fullTextQuery)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .frame(minWidth: 160, idealWidth: 320, maxWidth: 380)
                    .focused($searchFocused)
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
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    var filterBarTrailingButtons: some View {
        if model.filter.isActive || model.filterSearchText.trimmingCharacters(in: .whitespaces) != "" || model.ftsPaths != nil {
            Button("Save as Smart Folder") { model.showingSaveDialog = true }
                .fixedSize()
                .help("Save these filters as a smart folder in the sidebar")
                .accessibilityIdentifier("ar.filter.saveSmartFolder")
                .filterBarTrailing()
            if model.canSaveFiltersToScope, let folder = model.savedScope {
                Button("Save to \u{201c}\(folder.name)\u{201d}") { confirmingSaveFiltersToScope = true }
                    .fixedSize()
                    .help("Make these filters part of the smart folder's own rules")
                    .accessibilityIdentifier("ar.filter.saveTo")
                    .filterBarTrailing()
            }
            Button("Clear All") { model.clearUserFilters() }
                .fixedSize()
                .help(model.clearAllHelp)
                .accessibilityIdentifier("ar.filter.clear")
                .filterBarTrailing()
        }
    }

    var dateFilterPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Year range").font(.headline)
            HStack(spacing: 4) {
                TextField("From", value: $yearRangeDraft.dateFromYear, format: .number.grouping(.never))
                    .accessibilityIdentifier("ar.filter.dateFrom")
                Text("\u{2013}").foregroundStyle(.secondary)
                TextField("To", value: $yearRangeDraft.dateToYear, format: .number.grouping(.never))
                    .accessibilityIdentifier("ar.filter.dateTo")
            }
            .textFieldStyle(.roundedBorder)
            .frame(width: 160)
            // The own date by default; the covering letter's date only when asked (W40.suite-date-design).
            Toggle("Also match sent-with dates", isOn: Binding(
                get: { yearRangeDraft.dateRangeRoles == .either },
                set: { yearRangeDraft.dateRangeRoles = $0 ? .either : .own }))
                .controlSize(.small)
                .help("Also match the date of the letter a document was sent with. Advanced Search can search that date alone.")
                .accessibilityIdentifier("ar.filter.dateSentWith")
            HStack {
                Button("Clear") {
                    yearRangeDraft.dateFromYear = nil
                    yearRangeDraft.dateToYear = nil
                    yearRangeDraft.dateRangeRole = .own
                }
                .disabled(yearRangeDraft.dateRange == nil)
                Spacer()
                Button("Done") {
                    var filter = model.filter
                    filter.dateFromYear = yearRangeDraft.dateFromYear
                    filter.dateToYear = yearRangeDraft.dateToYear
                    filter.dateRangeRole = yearRangeDraft.dateRangeRole
                    model.filter = filter
                    showingDateFilter = false
                }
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
    var tagSuggestions: [String] {
        model.allSubjects.filter { !model.filter.hasSubject($0) && !DocumentTags.isDateFacetLike($0) }
    }
    var subjectFilterField: some View {
        HStack(spacing: 4) {
            // Selected tag filters are TOKENS INSIDE this field (not chips beside it). Besides matching the
            // way the control reads, this is the BUG-3 fix: a bounded, compressible token field means adding
            // filters adds no width to the filter bar, so the content column can't be pushed past the window
            // and the file table no longer shifts left. See SubjectFilterTokenField + KNOWN_ISSUES_HISTORY.md.
            SubjectFilterTokenField(
                subjects: $model.filter.subjects,
                suggestions: tagSuggestions,
                placeholder: "Filter by tag…",
                focusToken: tagFilterFocusToken
            )
            .frame(minWidth: 140, idealWidth: 220, maxWidth: 220)   // gives way first in a narrow window
            .help("Filter by tag — a file must carry every tag here (Advanced Search matches any of several); type to autocomplete existing tags; Return adds it; select a token and press ⌫ to remove")
        }
    }

}
