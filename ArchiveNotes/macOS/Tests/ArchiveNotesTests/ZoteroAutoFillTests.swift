import Testing
import Foundation
@testable import ArchiveNotes
import ArchiveNotesCore

@Suite("Zotero auto-fill — CSL→front-matter mapping + confirmation view-model")
struct ZoteroAutoFillTests {

    // MARK: - Fixtures

    private func makeItem(
        title: String = "",
        date: String? = nil,
        precision: Item.DatePrecision? = nil,
        dateUncertain: Bool = false,
        zotero: [ZoteroRef] = [],
        blocks: [Block] = []
    ) -> Item {
        Item(
            id: UUID(),
            kind: .note,
            title: title,
            date: date,
            datePrecision: precision,
            dateUncertain: dateUncertain,
            quality: nil,
            tags: [],
            zotero: zotero,
            roundup: false,
            created: Date(timeIntervalSince1970: 0),
            modified: Date(timeIntervalSince1970: 0),
            schema: 1,
            blocks: blocks,
            unknownFrontMatter: [],
            trailingBodyRaw: nil
        )
    }

    private func csl(
        title: String? = nil,
        authors: [ZoteroCSLItem.CSLName]? = nil,
        dateParts: [[Int]]? = nil,
        raw: String? = nil
    ) -> ZoteroCSLItem {
        let issued = (dateParts != nil || raw != nil)
            ? ZoteroCSLItem.CSLDate(dateParts: dateParts, raw: raw)
            : nil
        return ZoteroCSLItem(type: nil, title: title, author: authors, issued: issued, itemType: nil)
    }

    private func ref(_ link: String = "zotero://select/library/items/ABCD1234") -> ZoteroRef {
        ZoteroRef(selectLink: link, itemKey: "ABCD1234", library: .user)
    }

    /// Records items handed to the injected store save (never touches disk).
    private actor SaveRecorder {
        private(set) var saved: [Item] = []
        func record(_ item: Item) { saved.append(item) }
        func snapshot() -> [Item] { saved }
    }

    // MARK: - Date precision from date-parts

    @Test("date-parts [y] → year precision")
    func dateYear() {
        let (date, precision) = csl(dateParts: [[2001]]).mappedDate()
        #expect(date == "2001")
        #expect(precision == .year)
    }

    @Test("date-parts [y,m] → month precision, zero-padded month")
    func dateMonth() {
        let (date, precision) = csl(dateParts: [[1936, 11]]).mappedDate()
        #expect(date == "1936-11")
        #expect(precision == .month)
    }

    @Test("date-parts [y,m,d] → day precision, zero-padded month+day")
    func dateDay() {
        let (date, precision) = csl(dateParts: [[1963, 8, 28]]).mappedDate()
        #expect(date == "1963-08-28")
        #expect(precision == .day)
    }

    @Test("3-digit medieval year survives verbatim (no zero-padding of the year)")
    func dateThreeDigitYear() {
        let (date, precision) = csl(dateParts: [[842]]).mappedDate()
        #expect(date == "842")
        #expect(precision == .year)
    }

    @Test func datePartsPreserveHistoricalYearsAndRanges() {
        let plan = AutoFillPlan.make(from: csl(dateParts: [[-44], [9, 7]], raw: "circa 1850"), item: makeItem())
        #expect(plan.proposedDate == "-43..9-07")
        #expect(plan.proposedDatePrecision == .interval)
        #expect(plan.changes.first?.proposedDisplay == "44 BCE – Jul 9 CE")
        #expect(csl(dateParts: [[-1]]).mappedDate().date == "0")
        #expect(csl(dateParts: [[9]]).mappedDate().date == "9")
        #expect(csl(raw: "44 BCE").mappedDate().date == "-43")
        let rawRange = csl(raw: "1775..1783").mappedDate()
        #expect(rawRange.date == "1775..1783" && rawRange.precision == .interval)
    }

    @Test("out-of-range month stops at year precision")
    func dateBadMonth() {
        let (date, precision) = csl(dateParts: [[2000, 13]]).mappedDate()
        #expect(date == "2000")
        #expect(precision == .year)
    }

    @Test("out-of-range day stops at month precision")
    func dateBadDay() {
        let (date, precision) = csl(dateParts: [[2000, 5, 40]]).mappedDate()
        #expect(date == "2000-05")
        #expect(precision == .month)
    }

    // MARK: - Impossible day-parts (W23.l4)
    //
    // The day was range-checked as 1…31 independently of the month, and this is foreign data: a CSL
    // record saying `[[1968, 2, 31]]` produced a day-precision `1968-02-31`. It matters more here than
    // at the typed seam because `AutoFillPlan.apply` writes `date`/`date_precision` straight onto the
    // item — `Item.normalizedDate` never sees it, so this mapper is the only guard on the path.

    @Test("a day the month cannot have stops at month precision (1968-02-31 ⟹ 1968-02)")
    func dateImpossibleDay() {
        let (date, precision) = csl(dateParts: [[1968, 2, 31]]).mappedDate()
        #expect(date == "1968-02")
        #expect(precision == .month)
        // Baseline: the pre-fix predicate accepted this day, which is how it got persisted.
        #expect((1...31).contains(31))
    }

    @Test("February 29 is kept in a leap year, dropped in a common one")
    func dateLeapDay() {
        let (leap, leapP) = csl(dateParts: [[2024, 2, 29]]).mappedDate()
        #expect(leap == "2024-02-29")
        #expect(leapP == .day)
        let (common, commonP) = csl(dateParts: [[2026, 2, 29]]).mappedDate()
        #expect(common == "2026-02")
        #expect(commonP == .month)
    }

    @Test("an impossible day never reaches the item, whose date is written directly by apply()")
    func applyNeverWritesImpossibleDay() {
        let item = makeItem()                                   // undated
        let plan = AutoFillPlan.make(from: csl(dateParts: [[1968, 2, 31]]), item: item)
        #expect(plan.proposedDate == "1968-02")
        #expect(plan.proposedDatePrecision == .month)
        let out = plan.apply(selected: [.date], to: item)
        #expect(out.date == "1968-02")
        #expect(out.datePrecision == .month)
        #expect(out.sortDate == 19_680_200)                     // not 19_680_231
    }

    @Test("raw date fallback takes the first 4-digit run as year")
    func dateRawFallback() {
        let (date, precision) = csl(raw: "circa 1850").mappedDate()
        #expect(date == "1850")
        #expect(precision == .year)
    }

    @Test("no parseable date → (nil, nil), leaving the note untouched")
    func dateNone() {
        let (d1, p1) = csl().mappedDate()
        #expect(d1 == nil)
        #expect(p1 == nil)
        let (d2, p2) = csl(raw: "n.d.").mappedDate()
        #expect(d2 == nil)
        #expect(p2 == nil)
    }

    // CSL never emits a decade.
    @Test("decade is never emitted from Zotero (a 4-digit year is a year)")
    func neverDecade() {
        let (_, precision) = csl(dateParts: [[1970]]).mappedDate()
        #expect(precision == .year)
    }

    // MARK: - Authors

    /// Notes have no authors (W40.notes-remove-authors): Zotero's authors stay in its citation and are never
    /// offered as a field.
    @Test("Zotero's authors are not proposed")
    func authorsNotProposed() {
        let plan = AutoFillPlan.make(
            from: csl(authors: [.init(family: "Moore", given: "Gordon E.", literal: nil)]), item: makeItem())
        #expect(plan.isEmpty)
        #expect(AutoFillField.allCases == [.title, .date])
    }

    // MARK: - Title mapping

    @Test("title trimmed; empty → nil")
    func titleMapping() {
        #expect(csl(title: "  Oral History  ").mappedTitle == "Oral History")
        #expect(csl(title: "   ").mappedTitle == nil)
        #expect(csl(title: nil).mappedTitle == nil)
    }

    // MARK: - AutoFillPlan.make

    @Test("empty note → every field is a fill (default-selected)")
    func planFillEmpty() {
        let item = makeItem()  // empty title/date
        let plan = AutoFillPlan.make(
            from: csl(title: "Oral History",
                      authors: [.init(family: "Moore", given: "Gordon E.", literal: nil)],
                      dateParts: [[2001]]),
            item: item)
        #expect(plan.changes.count == 2)
        #expect(plan.changes.allSatisfy { $0.defaultSelected })
        #expect(plan.defaultSelection == Set(AutoFillField.allCases))
        #expect(plan.changes.allSatisfy { !$0.isReplacement })
    }

    @Test("non-empty note → replacements are NOT default-selected")
    func planReplaceNotDefault() {
        let item = makeItem(title: "My title", date: "1999", precision: .year)
        let plan = AutoFillPlan.make(
            from: csl(title: "Oral History",
                      authors: [.init(family: "Moore", given: "Gordon E.", literal: nil)],
                      dateParts: [[2001]]),
            item: item)
        #expect(plan.changes.count == 2)
        #expect(plan.changes.allSatisfy { $0.isReplacement })
        #expect(plan.defaultSelection.isEmpty)
        // Display strings show current vs proposed.
        let titleChange = plan.changes.first { $0.field == .title }
        #expect(titleChange?.currentDisplay == "My title")
        #expect(titleChange?.proposedDisplay == "Oral History")
    }

    @Test("identical proposed values are not offered as changes")
    func planNoOpFields() {
        let item = makeItem(title: "Oral History", date: "2001", precision: .year)
        let plan = AutoFillPlan.make(
            from: csl(title: "Oral History",
                      authors: [.init(family: "Moore", given: "Gordon E.", literal: nil)],
                      dateParts: [[2001]]),
            item: item)
        #expect(plan.isEmpty)
        #expect(plan.defaultSelection.isEmpty)
    }

    // MARK: - AutoFillPlan.apply

    @Test("apply writes only selected fields; date carries its precision")
    func planApplySelected() {
        let item = makeItem()
        let plan = AutoFillPlan.make(
            from: csl(title: "Oral History",
                      authors: [.init(family: "Moore", given: "Gordon E.", literal: nil)],
                      dateParts: [[2001, 3]]),
            item: item)
        let out = plan.apply(selected: [.title, .date], to: item)
        #expect(out.title == "Oral History")
        #expect(out.date == "2001-03")
        #expect(out.datePrecision == .month)
    }

    @Test("apply with empty selection is a no-op copy")
    func planApplyNothing() {
        let item = makeItem(title: "Keep")
        let plan = AutoFillPlan.make(from: csl(title: "New", dateParts: [[2001]]), item: item)
        let out = plan.apply(selected: [], to: item)
        #expect(out.title == "Keep")
        #expect(out.date == nil)
    }

    // MARK: - View-model: confirm / cancel

    @Test("fill-empty: confirm writes the filled item once and stamps citation/fetchedAt")
    @MainActor
    func modelConfirmFillEmpty() async throws {
        let link = "zotero://select/library/items/ABCD1234"
        let item = makeItem(zotero: [ref(link)])
        let recorder = SaveRecorder()
        let when = Date(timeIntervalSince1970: 1_000)

        let model = ZoteroAutoFillModel(
            item: item,
            csl: csl(title: "Oral History",
                     authors: [.init(family: "Moore", given: "Gordon E.", literal: nil)],
                     dateParts: [[2001]]),
            refSelectLink: link,
            citation: "Moore, Gordon E. Oral History. 2001.",
            fetchedAt: when,
            save: { saved in await recorder.record(saved) })

        // Default selection fills both empty fields.
        #expect(model.selected == Set(AutoFillField.allCases))

        try await model.confirm()
        #expect(model.didCommit)

        let saved = await recorder.snapshot()
        #expect(saved.count == 1)
        let out = try #require(saved.first)
        #expect(out.title == "Oral History")
        #expect(out.date == "2001")
        #expect(out.datePrecision == .year)
        // The matching ref is stamped with citation + fetchedAt (the durable survivor).
        #expect(out.zotero.first?.citation == "Moore, Gordon E. Oral History. 2001.")
        #expect(out.zotero.first?.fetchedAt == when)
    }

    @Test("replace-with-confirm: replacement applies only after the user selects it")
    @MainActor
    func modelReplaceWithConfirm() async throws {
        let link = "zotero://select/library/items/ABCD1234"
        let item = makeItem(title: "Old Title", zotero: [ref(link)])
        let recorder = SaveRecorder()

        let model = ZoteroAutoFillModel(
            item: item,
            csl: csl(title: "New Title"),
            refSelectLink: link,
            fetchedAt: Date(timeIntervalSince1970: 0),
            save: { saved in await recorder.record(saved) })

        // Title is a replacement → not selected by default.
        #expect(model.selected.isEmpty)
        #expect(model.resolvedItem.title == "Old Title")

        // User opts in.
        model.toggle(.title)
        #expect(model.resolvedItem.title == "New Title")

        try await model.confirm()
        let saved = await recorder.snapshot()
        #expect(saved.first?.title == "New Title")
    }

    @Test("no-op on cancel: nothing is written")
    @MainActor
    func modelCancelWritesNothing() async {
        let link = "zotero://select/library/items/ABCD1234"
        let item = makeItem(zotero: [ref(link)])
        let recorder = SaveRecorder()

        let model = ZoteroAutoFillModel(
            item: item,
            csl: csl(title: "Oral History", dateParts: [[2001]]),
            refSelectLink: link,
            save: { saved in await recorder.record(saved) })

        model.cancel()
        let saved = await recorder.snapshot()
        #expect(saved.isEmpty)
        #expect(!model.didCommit)
    }

    @Test("only the matching ref is stamped; other attached refs are untouched")
    @MainActor
    func modelStampsOnlyMatchingRef() async throws {
        let target = "zotero://select/library/items/ABCD1234"
        let other = "zotero://select/library/items/WXYZ5678"
        let item = makeItem(zotero: [
            ref(target),
            ZoteroRef(selectLink: other, itemKey: "WXYZ5678", library: .user),
        ])
        let recorder = SaveRecorder()
        let when = Date(timeIntervalSince1970: 42)

        let model = ZoteroAutoFillModel(
            item: item,
            csl: csl(title: "Oral History"),
            refSelectLink: target,
            citation: "A citation.",
            fetchedAt: when,
            save: { saved in await recorder.record(saved) })

        try await model.confirm()
        let out = try #require(await recorder.snapshot().first)
        let stamped = out.zotero.first { $0.selectLink == target }
        let untouched = out.zotero.first { $0.selectLink == other }
        #expect(stamped?.citation == "A citation.")
        #expect(stamped?.fetchedAt == when)
        #expect(untouched?.citation == nil)
        #expect(untouched?.fetchedAt == nil)
    }

    // MARK: - Degrade (W5-S5): a failed citation fetch must not erase a stored citation

    @Test("fetch failure (no new citation) leaves the ref's existing citation intact")
    @MainActor
    func modelPreservesExistingCitationWhenFetchFails() async throws {
        let link = "zotero://select/library/items/ABCD1234"
        // A prior successful fetch already stored a citation on the ref (the durable survivor, §5).
        var existing = ref(link)
        existing.citation = "Previously fetched citation."
        existing.fetchedAt = Date(timeIntervalSince1970: 10)
        let item = makeItem(zotero: [existing])   // empty title → the title fill is default-selected
        let recorder = SaveRecorder()
        let when = Date(timeIntervalSince1970: 2_000)

        // citation: nil = the citation fetch failed this time (offline / style error), even though
        // CSL metadata for date/title came through.
        let model = ZoteroAutoFillModel(
            item: item,
            csl: csl(title: "Oral History"),
            refSelectLink: link,
            citation: nil,
            fetchedAt: when,
            save: { saved in await recorder.record(saved) })

        try await model.confirm()

        let out = try #require(await recorder.snapshot().first)
        let stamped = out.zotero.first { $0.selectLink == link }
        #expect(stamped?.citation == "Previously fetched citation.")  // intact, not wiped
        #expect(stamped?.fetchedAt == when)                            // fetch attempt still stamped
        #expect(out.title == "Oral History")                           // the fill still applied
    }

    // MARK: - NotesModel's audited commit path (W9.b1)

    @Test("auto-fill refuses to guess between distinct attached Zotero sources")
    func attachedReferenceResolverRejectsAmbiguousNote() {
        let first = "zotero://select/library/items/ABCD1234"
        let second = "zotero://select/library/items/WXYZ5678"
        let item = makeItem(blocks: [
            Block(kind: .zoteroItem,
                  source: SourceAnchor(display: "First", zoteroSelect: first),
                  markdown: "", unknownHeaderFields: []),
            Block(kind: .zoteroItem,
                  source: SourceAnchor(display: "Second", zoteroSelect: second),
                  markdown: "", unknownHeaderFields: []),
        ])

        #expect(ZoteroAutoFillReferenceResolver.resolve(in: item) == .ambiguous)
    }

    /// The confirmation model receives a stale snapshot by design: fetching and human review both take
    /// time. Its production save must therefore update only accepted auto-fill fields inside `withItem`,
    /// never assign the pre-sheet item back over a body edit that arrived while the sheet was open.
    @Test("auto-fill confirmation uses one attached source block and keeps a concurrent body save")
    @MainActor
    func auditedCommitPreservesConcurrentBodyEdit() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZoteroAutoFillCommit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let index = NotesIndex(url: root.appendingPathComponent("index.sqlite"))
        try await index.open()
        let organization = OrganizationStore(index: index)
        try await organization.load(storeRoot: root)
        let store = NoteStore(root: root)
        let model = NotesModel(organization: organization, index: index, noteStore: store)
        defer {
            Task {
                await index.close()
                try? FileManager.default.removeItem(at: root)
            }
        }

        let link = "zotero://select/library/items/ABCD1234"
        let source = SourceAnchor(display: "Prior citation", zoteroSelect: link)
        let original = makeItem(title: "Keep title", blocks: [
            Block(kind: .zoteroItem, source: source, markdown: "Source block", unknownHeaderFields: [])
        ])
        let target = ZoteroAutoFillReferenceTarget(selectLink: link,
                                                   noteFrontMatter: false, sourceBlocks: true)
        guard case let .available(resolvedReference) = ZoteroAutoFillReferenceResolver.resolve(in: original) else {
            Issue.record("the one persisted Zotero block must be a usable auto-fill reference")
            return
        }
        #expect(resolvedReference.ref.selectLink == link)
        #expect(resolvedReference.target == target)
        _ = try await store.create(original)
        var resolved = original
        resolved.date = "1843"
        resolved.datePrecision = .year
        resolved.blocks[0].source?.display = "Citation for configured-style."

        // Simulate the editor flushing a body change after the sheet captured `original` but before Apply.
        _ = try await store.withItem(original.id) { item in
            item.trailingBodyRaw = "body saved while Zotero sheet was open"
            item.modified = Date()
        }

        try await model.applyZoteroAutoFill(resolved, basedOn: original, target: target)
        let saved = try await store.load(original.id)
        #expect(saved.trailingBodyRaw?.trimmingCharacters(in: .newlines)
                == "body saved while Zotero sheet was open",
                "the source-block serializer may add its required separator newline, but must retain the concurrent body")
        #expect(saved.title == "Keep title", "unselected title stays current")
        #expect(saved.date == "1843" && saved.datePrecision == .year)
        #expect(saved.zotero.isEmpty, "the attached source block is B1's live storage path; B2 owns note-level refs")
        #expect(saved.blocks.first?.source?.display == "Citation for configured-style.")
    }

    // MARK: - S-272: Selection change while Zotero auto-fill is in flight

    private actor HeldZoteroTransport: ZoteroTransport {
        private var requestArrived: CheckedContinuation<Void, Never>?
        private var hasRequest = false
        private var responseGate: CheckedContinuation<Result<(Data, HTTPURLResponse), Error>, Never>?
        private var pendingResult: Result<(Data, HTTPURLResponse), Error>?
        private var callIndex = 0
        private let followUpResult: Result<(Data, HTTPURLResponse), Error>

        init(followUpResult: Result<(Data, HTTPURLResponse), Error>) {
            self.followUpResult = followUpResult
        }

        nonisolated func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            try await _send(request)
        }

        private func _send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            callIndex += 1
            if callIndex == 1 {
                hasRequest = true
                requestArrived?.resume()
                requestArrived = nil
                if let pendingResult {
                    self.pendingResult = nil
                    return try pendingResult.get()
                }
                let result = await withCheckedContinuation { cont in
                    responseGate = cont
                }
                return try result.get()
            }
            return try followUpResult.get()
        }

        func waitForFirstRequest() async {
            if hasRequest { return }
            await withCheckedContinuation { cont in
                requestArrived = cont
            }
        }

        func releaseFirstResponse(_ result: Result<(Data, HTTPURLResponse), Error>) {
            if let gate = responseGate {
                responseGate = nil
                gate.resume(returning: result)
            } else {
                pendingResult = result
            }
        }
    }

    private static func okResponse(_ body: String) -> (Data, HTTPURLResponse) {
        let resp = HTTPURLResponse(
            url: URL(string: "http://127.0.0.1:23119")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        )!
        return (Data(body.utf8), resp)
    }

    @Test("S-272: switching from note A to note B while auto-fill is in flight discards A's sheet and edits")
    @MainActor
    func selectionChangeDuringAutoFillDiscardsStaleSheet() async throws {
        let defaults = UserDefaults.standard
        let oldEnabled = defaults.object(forKey: ZoteroSettingsKey.enabled)
        defaults.set(true, forKey: ZoteroSettingsKey.enabled)
        defer {
            if let oldEnabled { defaults.set(oldEnabled, forKey: ZoteroSettingsKey.enabled) }
            else { defaults.removeObject(forKey: ZoteroSettingsKey.enabled) }
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZoteroAutoFillRace-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let index = NotesIndex(url: root.appendingPathComponent("index.sqlite"))
        try await index.open()
        let organization = OrganizationStore(index: index)
        try await organization.load(storeRoot: root)
        let store = NoteStore(root: root)
        let model = NotesModel(organization: organization, index: index, noteStore: store)
        defer {
            Task {
                await index.close()
                try? FileManager.default.removeItem(at: root)
            }
        }

        let link = "zotero://select/library/items/ABCD1234"
        let noteA = makeItem(title: "", zotero: [ref(link)])
        let noteB = makeItem(title: "Note B Title")
        _ = try await store.create(noteA)
        _ = try await store.create(noteB)

        let cslJSON = #"{"csljson":[{"type":"book","title":"Zotero Title For A","issued":{"date-parts":[[1955]]}}]}"#
        let citationJSON = #"{"bib":"Zotero Citation For A."}"#
        let transport = HeldZoteroTransport(followUpResult: .success(Self.okResponse(citationJSON)))
        let client = ZoteroClient(transport: transport)
        let status = ZoteroStatusModel(client: client)

        let formatting = FormattingContext()
        formatting.notesModel = model
        formatting.zoteroStatus = status
        formatting.currentItemID = noteA.id
        formatting.currentItemKind = .note

        formatting.autoFillFromZotero()
        await transport.waitForFirstRequest()

        // Operator switches selection from note A to note B before Zotero responds.
        formatting.currentItemID = noteB.id
        formatting.clearZoteroAutoFillReference()

        await transport.releaseFirstResponse(.success(Self.okResponse(cslJSON)))

        for _ in 0..<40 {
            if !formatting.isFetchingZoteroAutoFill && formatting.zoteroAutoFillModel != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(formatting.zoteroAutoFillModel == nil,
                "delayed Zotero response for note A must not present a sheet while note B is selected")
        #expect(formatting.zoteroAutoFillError == nil)
        #expect(!formatting.isFetchingZoteroAutoFill)

        let storedA = try await store.load(noteA.id)
        #expect(storedA.title == "", "note A must not be silently edited after selection moved to B")
    }

    @Test("S-272: switching notes dismisses an open auto-fill sheet and blocks its stale confirm closure")
    @MainActor
    func selectionChangeDismissesPresentedSheetAndBlocksStaleConfirm() async throws {
        let defaults = UserDefaults.standard
        let oldEnabled = defaults.object(forKey: ZoteroSettingsKey.enabled)
        defaults.set(true, forKey: ZoteroSettingsKey.enabled)
        defer {
            if let oldEnabled { defaults.set(oldEnabled, forKey: ZoteroSettingsKey.enabled) }
            else { defaults.removeObject(forKey: ZoteroSettingsKey.enabled) }
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZoteroAutoFillDismiss-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let index = NotesIndex(url: root.appendingPathComponent("index.sqlite"))
        try await index.open()
        let organization = OrganizationStore(index: index)
        try await organization.load(storeRoot: root)
        let store = NoteStore(root: root)
        let model = NotesModel(organization: organization, index: index, noteStore: store)
        defer {
            Task {
                await index.close()
                try? FileManager.default.removeItem(at: root)
            }
        }

        let link = "zotero://select/library/items/ABCD1234"
        let noteA = makeItem(title: "", zotero: [ref(link)])
        let noteB = makeItem(title: "Note B Title")
        _ = try await store.create(noteA)
        _ = try await store.create(noteB)

        let cslJSON = #"{"csljson":[{"type":"book","title":"Zotero Title For A","issued":{"date-parts":[[1955]]}}]}"#
        let citationJSON = #"{"bib":"Zotero Citation For A."}"#
        let transport = HeldZoteroTransport(followUpResult: .success(Self.okResponse(citationJSON)))
        let status = ZoteroStatusModel(client: ZoteroClient(transport: transport))

        let formatting = FormattingContext()
        formatting.notesModel = model
        formatting.zoteroStatus = status
        formatting.currentItemID = noteA.id
        formatting.currentItemKind = .note

        formatting.autoFillFromZotero()
        await transport.waitForFirstRequest()
        await transport.releaseFirstResponse(.success(Self.okResponse(cslJSON)))

        for _ in 0..<50 {
            if formatting.zoteroAutoFillModel != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let presentedSheet = try #require(formatting.zoteroAutoFillModel, "same-note response must present A's sheet")

        // Switch selection to B while the sheet is open.
        formatting.currentItemID = noteB.id
        #expect(formatting.zoteroAutoFillModel == nil, "switching away from A must dismiss A's sheet")

        // Even if the stale sheet's confirm closure fires, it must refuse to edit A.
        await #expect(throws: CancellationError.self) {
            try await presentedSheet.confirm()
        }
        let storedA = try await store.load(noteA.id)
        #expect(storedA.title == "", "stale sheet confirm must not edit note A after selection moved to B")
    }

    @Test("S-272 control: same-note auto-fill succeeds and response failure surfaces only on the same note")
    @MainActor
    func sameNoteAutoFillSuccessAndFailureControls() async throws {
        let defaults = UserDefaults.standard
        let oldEnabled = defaults.object(forKey: ZoteroSettingsKey.enabled)
        defaults.set(true, forKey: ZoteroSettingsKey.enabled)
        defer {
            if let oldEnabled { defaults.set(oldEnabled, forKey: ZoteroSettingsKey.enabled) }
            else { defaults.removeObject(forKey: ZoteroSettingsKey.enabled) }
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZoteroAutoFillControls-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let index = NotesIndex(url: root.appendingPathComponent("index.sqlite"))
        try await index.open()
        let organization = OrganizationStore(index: index)
        try await organization.load(storeRoot: root)
        let store = NoteStore(root: root)
        let model = NotesModel(organization: organization, index: index, noteStore: store)
        defer {
            Task {
                await index.close()
                try? FileManager.default.removeItem(at: root)
            }
        }

        let link = "zotero://select/library/items/ABCD1234"
        let noteA = makeItem(title: "", zotero: [ref(link)])
        _ = try await store.create(noteA)

        // Control 1: same-note success
        let cslJSON = #"{"csljson":[{"type":"book","title":"Zotero Title For A","issued":{"date-parts":[[1955]]}}]}"#
        let citationJSON = #"{"bib":"Zotero Citation For A."}"#
        let okTransport = HeldZoteroTransport(followUpResult: .success(Self.okResponse(citationJSON)))
        let okStatus = ZoteroStatusModel(client: ZoteroClient(transport: okTransport))
        let formatting = FormattingContext()
        formatting.notesModel = model
        formatting.zoteroStatus = okStatus
        formatting.currentItemID = noteA.id
        formatting.currentItemKind = .note

        formatting.autoFillFromZotero()
        await okTransport.waitForFirstRequest()
        await okTransport.releaseFirstResponse(.success(Self.okResponse(cslJSON)))

        for _ in 0..<50 {
            if formatting.zoteroAutoFillModel != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let sheet = try #require(formatting.zoteroAutoFillModel)
        try await sheet.confirm()
        let updatedA = try await store.load(noteA.id)
        #expect(updatedA.title == "Zotero Title For A")
        #expect(updatedA.date == "1955")

        // Control 2: same-note response failure
        formatting.zoteroAutoFillModel = nil
        let failTransport = HeldZoteroTransport(followUpResult: .failure(URLError(.cannotConnectToHost)))
        let failStatus = ZoteroStatusModel(client: ZoteroClient(transport: failTransport))
        formatting.zoteroStatus = failStatus
        formatting.autoFillFromZotero()
        await failTransport.waitForFirstRequest()
        await failTransport.releaseFirstResponse(.failure(URLError(.cannotConnectToHost)))

        for _ in 0..<50 {
            if formatting.zoteroAutoFillError != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(formatting.zoteroAutoFillModel == nil)
        #expect(formatting.zoteroAutoFillError != nil)
        #expect(model.statusMessage == "Couldn't fetch Zotero metadata.")
    }
}
