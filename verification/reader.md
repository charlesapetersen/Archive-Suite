# Archive Reader — feature ledger

Format and statuses: [`README.md`](README.md). Written by `W40.b1`, 2026-10-12.

- **Sources the promises were written from (rule 3, before the code was opened):** `ArchiveReader/CLAUDE.md`
  (Core Directive, Safety Protocol, Architecture, §Keyboard map, §Options, §Edge-case rules, §Decisions),
  `ArchiveReader/README.md` §What it does, `ArchiveReader/SMOKE_TEST.md` (steps A–V and Batch 2), and the Reader
  done-records in `SUITE_TODO_DONE.md` (`W4`, `W18.reader-breadcrumb`, `W19.q3`, `W23.m2`, `W23.m4`, `W23.m6`,
  `W23.m9`, `W24.jpeg1`, `W24.cal1-reader`, `W26.walk2`, `W14.2-fu`). `SPEC/tag-format.md` is the contract
  behind R-05 and R-45.
- **Sources and code read at:** `caefe33a`.
- **RC2 triage:** [2026-12-07 review of the 25 unproven rows](evidence/core/W50.rc2-reverify-journeys-ledgers.md#unproven-row-triage).
- **Count:** `unproven 25 · works 22 · broken 0 · fixed-pending-recheck 0 · dropped 1` (2026-12-10:
  R-13's warm File tags sort met its budget after `W50.rc2-reader-s215-verify`. 2026-12-07: R-12 passed the RC2 re-check.)
  Earlier: Updated by `W40.g1-reader-2-ledger`, 2026-11-06, from the owner's Reader session 2 ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md)) and what it left on disk ([`evidence/reader/W40.g1-reader-2-ledger-on-disk.md`](evidence/reader/W40.g1-reader-2-ledger-on-disk.md)).

**Initial runtime evidence.** The W40.a3 full VM suite
([`evidence/reader/W40.a3-full-ui.md`](evidence/reader/W40.a3-full-ui.md), `a5ab9e3c`) passed every UITest
named under *Real-path test* here. A green suite is not runtime evidence for a feature (README §Statuses), so
no row moves to `works` on it. The journeys (`W40.d*`) provide the evidence.

**Drift.** Where the code does not do what the promise says, *Notes* starts with **Drift**. A drift note is
input for `W40.b5`, which corrects the guide or files a fix. It is not a reproduced bug and does not make the
row `broken` (rule 5). Suspected bugs found while tracing are in [`SUSPECTS.md`](SUSPECTS.md).

Paths below are relative to `ArchiveReader/macOS/Sources/ArchiveReader/` unless they say otherwise. Test
bundles are `ArchiveReaderTests` (unit, app-hosted), `ArchiveReaderUITests` (XCUITest, VM only) and
`ArchiveCoreTests`.

---

## Discovery and the list

### R-01 · Choose the archive folder

- **Promise:** File ▸ Choose Archive Folder… (⌘⇧O) grants one archive root. The grant is a security-scoped
  bookmark, so the root comes back after a relaunch. The Options panel does not manage roots.
- **Promised in:** `CLAUDE.md` §Keyboard map, §Options (closing note), §Stack & Build; `README.md` §Architecture.
- **Reached by:** ⌘⇧O, `ArchiveReaderCommands.swift:52`, or the toolbar folder button,
  `Views/NavigationWindowView.swift:502`. Both call `NavigationModel.chooseRoot` (`Views/NavigationModel.swift:942`),
  which calls `RootFolderStore.setRoot` (`Search/RootFolderStore.swift:93`). On relaunch, `NavigationModel.init`
  re-resolves the saved root (`:142`), then calls `library.start` (`:235`).
- **Real-path test:** `ArchiveReaderTests/RootFolderStoreTests.testASymlinkedPickIsAdoptedAsItsTarget` and
  `.testARefusedPickLeavesAnAlreadyOpenRootAlone`. Both test the pick only. No test resolves a saved bookmark
  across a relaunch, and none drives the open panel.
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.

### R-02 · Discovery by walking the root

- **Promise:** the Reader walks the granted root itself, with no Spotlight. It lists every file tagged `Read`
  or `Unread`, tagged non-PDF images included. A warm start paints from the local index, then revalidates, and
  progress is shown. About 102k PDFs walk in about 10 s.
- **Promised in:** `CLAUDE.md` §Verified Facts (Search/discovery), §Architecture, §Decisions, §Edge-case rules;
  `README.md` §What it does; `SUITE_TODO_DONE.md` `W26.walk2`; `SMOKE_TEST.md` step A.
- **Reached by:** launch with a saved root, or R-01, calls `library.start(scope:)`
  (`Views/NavigationModel.swift:235`, `:980`), which runs `ArchiveLibrary.start` (`Search/ArchiveLibrary.swift:249`).
  The warm paint is `publishWarmSnapshot` (`:550`) and revalidation is `beginScan` (`:569`). Progress text is
  `firstScanDetail`, `Views/NavigationWindowView.swift:263` and `:591`. The walker is
  `packages/ArchiveCore/Sources/ArchiveCore/Corpus/CorpusWalker.swift`. It filters on the read-state tag only,
  with no extension filter (`:263-275`, `:534-590`).
- **Real-path test:** `ArchiveReaderUITests/WarmStartUITests.testWarmRowsPaintAsRevalidatingBeforeTheyPaintAsSettled`;
  `ArchiveReaderTests/LibraryWarmStartTests.testColdQuitWarmPublishesCacheBeforeWalkThenCorrectsAClosedAppTagChange`;
  `ArchiveReaderUITests/ArchiveReaderUITests.testAnUntaggedFolderShowsTheScannedDenominator`.
- **Runtime evidence:** the timing clause only. [`evidence/reader/W40.d7-at-size.md`](evidence/reader/W40.d7-at-size.md): 150,000 synthetic files (115,999 listed) walk cold in
  6.98 s (43.8 µs/file, `.utility`), warm start 0.48 s; the `W40.c2` sample's 8,750 real files walk in 0.45–1.3 s.
  "About 102k in about 10 s" holds. Warm paint, progress and tagged non-PDF images were not exercised here.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-10-15 W40.d7 — walk timing measured at 150k and on the real sample; holds. Status unchanged (the rest of the promise is not exercised).
- **Notes:** no test lists a tagged non-PDF image. The code reading says it would be listed.

### R-03 · Live updates from FSEvents

- **Promise:** a tag change, addition or removal made outside the app shows up in the list without a full
  re-walk.
- **Promised in:** `CLAUDE.md` §Architecture, §Decisions; `README.md` §What it does.
- **Reached by:** automatic. `ArchiveLibrary.startWatcher` (`Search/ArchiveLibrary.swift:832`) starts a
  `CorpusWatcher` (`Search/CorpusWatcher.swift`), which re-reads only the changed paths or subtree.
- **Real-path test:** `ArchiveReaderTests/CorpusWatcherTests.testAPFSStreamSeesAThirdPartyFinderTagWriteAndFlushesDeterministically`
  (real FSEvents stream); `.testAThirdPartyPathReadUpdatesTheRowWithoutAFullWalk`; `.testMustScanSubDirsReplacesOnlyThatSubtree`.
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.

### R-04 · Cloud placeholders stay cloud-only until explicitly downloaded

- **Promise:** a cloud-only PDF may be listed. Scanning, indexing, selection, thumbnails and neighbor
  prefetch leave it cloud-only. The document window and Space preview require **Download and Show**.
- **Promised in:** Reader `CLAUDE.md` §Verified Facts (discovery and extraction), owner call 30 (2026-11-21).
- **Reached by:** automatic. The walker's `SF_DATALESS` flag (`CorpusWalker.swift:798`) becomes
  `ArchiveFile.isDataless` (`Search/ArchiveLibrary.swift:1347`). Indexing skips dataless files
  (`Search/ContentIndexer.swift:169-179`) and wraps its reads in `withDatalessMaterializationDisabled`
  (`:265`, `Search/LibraryScan.swift:28`, `:49`). The link writer skips their thumbnail (`Core/ArchiveLinkWriter.swift:58`).
  `PreviewImagePrefetcher` skips their stamps and guards the bitmap draw. `DocumentViewerModel` guards its opens,
  including neighbors and Find, and `CloudDocumentPlaceholder` provides the download action in both views.
- **Real-path test:** `ArchiveReaderTests/ContentIndexerDatalessTests.testDatalessFileIsNeverOpenedAndItsDisposableContentRowIsRemoved`;
  `.testRacePathPDFOpenRunsInsideNoMaterialisationPolicy`.
- **Runtime evidence:** 2026-11-26 · `8e327cfb` · [`evidence/reader/W40.h2-recheck.md`](evidence/reader/W40.h2-recheck.md) (W40.h2, see History). Earlier: [S-002 reproduction and regression](evidence/reader/W49.reader-s002-reproduce-check.md).
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-11-21 W49.reader-s002-reproduce-check — independently reproduced and queued the fix.
  - 2026-11-21 W49.fix-reader-dataless-prefetch — the app-hosted OneDrive probe and both viewer UI regression
    tests cover the download boundary. The original prefetch probe is now an opt-in app-hosted test.
  - 2026-11-26 W40.h2 — `fixed-pending-recheck` → `works`: at `8e327cfb`, `CloudDocumentUITests` (document window and
    Space preview) pass in the macOS 27.2 guest; the screenshots show "This PDF is in the cloud" with Download and
    Show before any page, then the pages after it. `ContentIndexerDatalessTests` and
    `ArchiveLinkWriterTests.testBatchLinksSkipKnownDatalessFiles` pass on the host. The real File Provider probe
    is the fix's OneDrive run, after the independent reproduction
    ([`evidence/reader/W40.h2-recheck.md`](evidence/reader/W40.h2-recheck.md)).

### R-05 · Chronological default sort

- **Promise:** the list sorts by date by default, using the Year/Month/Day tags. Years of three or four digits
  sort correctly (medieval-safe). A decade such as `1970s` sorts at its start and shows in italics. A `Date
  Uncertain` file sorts by its year and shows in italics. Undated files come last.
- **Promised in:** `CLAUDE.md` §Verified Facts (Tag facets, Chronological sort key), §Decisions; `README.md`
  §What it does; `SMOKE_TEST.md` step B; `SPEC/tag-format.md`; `SUITE_TODO_DONE.md` `W5.a4`.
- **Reached by:** default. `LibrarySort.default` (`Core/LibraryFilter.swift`) is applied in
  `NavigationModel.recompute` (`Views/NavigationModel.swift:518`). The key is `DocumentTags.sortDateKey`
  (`packages/ArchiveCore/Sources/ArchiveCore/Tags/DocumentTags.swift:145`). Italics come from
  `dateCellIsSpeculative` (`Views/AppKitTableView.swift:317-320`), which uses `DocumentTags.dateIsSpeculative` (`:153`).
- **Real-path test:** `ArchiveReaderTests/LibrarySortFilterTests.testDefaultSortIsChronologicalThenNameWithUndatedLast`;
  `ArchiveCoreTests/DocumentTagsTests.testMedievalDecade`, `.testDecadeSortDate`, `.testDayTagAndSpeculativeDate`.
  Nothing checks the italic font on a drawn cell.
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.

### R-06 · Sort menu and header sort

- **Promise:** Sort by Date, Name, Quality or Read-state from the menu (menu items, no shortcut), or click a
  column header. Sorting is multi-level.
- **Promised in:** `CLAUDE.md` §Keyboard map (menu-only list); `README.md` §What it does (multi-level sort);
  `SMOKE_TEST.md` step H.
- **Reached by:** Sort & Filter menu, `ArchiveReaderCommands.swift:119-122`, sets `nav.sort` via `sortBy`
  (`:178`). A header click goes through `applyHeaderSort` (`Views/AppKitTableView.swift:503`). A secondary sort
  comes from the header's right-click menu (`:679-703`).
- **Real-path test:** `ArchiveReaderUITests/NavigationUITests.testHeaderClickChangesSort` is weak: it asserts
  only that rows remain. `ArchiveReaderTests/LibrarySortFilterTests.testQualitySortNilLast` and
  `.testMonthAndDayRefineChronology` test the sort, not the menu.
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
- **Notes:** **Drift.** A menu item always sets `[field ascending, name ascending]` (`ArchiveReaderCommands.swift:178-180`).
  Multi-level sorting exists only through the header right-click menu. The header can also sort by Type and
  Tags, which the menu lacks.

### R-07 · Read-state filter

- **Promise:** a three-way read-state filter: All, Unread, Read, plus a No-read-state bucket so marker files
  are never silently lost. Its starting value comes from Options ▸ Navigation defaults.
- **Promised in:** `CLAUDE.md` §Edge-case rules, §Decisions, §Options; `README.md` §What it does;
  `SMOKE_TEST.md` step C.
- **Reached by:** the filter-bar segmented picker (`Views/NavigationWindowView.swift:346`) binds
  `model.filter.read`, which `LibraryFilter.matches` (`Core/LibraryFilter.swift`) applies. The default is
  `AppSettings.defaultReadFilter`, read at `Views/NavigationModel.swift:150` and `:359`, and set in
  `Views/OptionsView.swift:42-48`.
- **Real-path test:** `ArchiveReaderTests/LibrarySortFilterTests.testReadFilterTriState`. No test covers the
  picker or the Options default.
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
- **Notes:** **Drift.** The filter bar offers All, Unread and Read only (`NavigationWindowView.swift:347-349`).
  No-read-state can be reached only as the Options default, through a smart folder, or from saved view state.

### R-08 · Subject tag filter

- **Promise:** a token field filters by subject tags, with the selected tags shown inside the box. Tags
  combine with AND by default. ANY is available through the Options toggle and the tag cloud's All/Any, and
  NOT is available too. ⌘L focuses the field. *(Changed 2026-11-13, W40.reader-tag-any-drop: the bar's tags
  always all match; any-of-several is an Advanced Search rule. The All/Any picker, the tag cloud's choice and
  the Options toggle are gone.)*
- **Promised in:** `CLAUDE.md` §Decisions ("Subject filters AND by default (OR/NOT via toggle)"),
  §Keyboard map, §Options; `README.md` §What it does; `SUITE_TODO_DONE.md` "Reader tag-filter → token field"
  (`b5a5a01`); `SMOKE_TEST.md` step E.
- **Reached by:** `SubjectFilterTokenField` (`Views/SubjectFilterTokenField.swift`, placed at
  `Views/NavigationWindowView.swift:470`). ⌘L, `ArchiveReaderCommands.swift:128`, calls
  `NavigationModel.requestFocusTagFilter` (`:72`). No All/Any picker or Options toggle since
  W40.reader-tag-any-drop.
- **Real-path test:** `ArchiveReaderTests/LibrarySortFilterTests.testTagFilterMatchesAllAndTheAnyRuleMatchesAny`,
  `.testCombinedFilterMatchesWorkflowExample` (model only). No UITest drives the token field or ⌘L.
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-11-13 W40.reader-tag-any-drop — the All/Any choice is removed (owner, walkthrough 2026-11-13); the promise changes, the status stands.
- **Notes:** **Drift.** There is no NOT. `LibraryFilter` has only `subjects` with `.all`/`.any`
  (`Core/LibraryFilter.swift:14-24`).

### R-09 · Quality filter

- **Promise:** filter by Quality Q1, Q2 or Q3. This replaced the old Priority filter (`W19.q3`).
- **Promised in:** `README.md` §What it does; `CLAUDE.md` §Verified Facts (Quality); `SUITE_TODO_DONE.md` `W19.q3`;
  `SMOKE_TEST.md` §2026-08-28.
- **Reached by:** the Q3, Q2 and Q1 toggle buttons, `Views/NavigationWindowView.swift:358-368`, which set
  `model.filter.qualities`.
- **Real-path test:** `ArchiveReaderUITests/NavigationUITests.testQualityControlsUseCanonicalScale` (the
  controls exist, Priority is gone); `ArchiveReaderTests/LibrarySortFilterTests.testQualityFilterExcludesUnrated`.
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.

### R-10 · Filename filter and Clear

- **Promise:** a filename filter narrows the list, debounced at 150 ms so typing stays smooth. ⌘⇧K clears the
  filters and the search.
- **Promised in:** `CLAUDE.md` §Architecture (navigation table), §Keyboard map; `SMOKE_TEST.md` step F.
- **Reached by:** the `ar.filter.name` field (`Views/NavigationWindowView.swift:387`). A 150 ms debounce
  (`Views/NavigationModel.swift:165-171`) copies the text into `filter.searchText`. ⌘⇧K,
  `ArchiveReaderCommands.swift:124`, the filter-bar Clear All button (`ar.filter.clear`) and the empty state's Clear All both
  call `clearUserFilters` (`NavigationModel.swift:357`).
- **Real-path test:** `ArchiveReaderUITests/NavigationUITests.testNameFilterReducesRows`;
  `ArchiveReaderTests/LibrarySortFilterTests.testFilenameSearch`. ⌘⇧K has no test.
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
- **Notes:** Clear returns the filters to the Options defaults, not necessarily to All. It keeps a folder or
  smart-folder scope, as R-16 promises.

### R-11 · Full-text OCR search

- **Promise:** search the OCR text of the whole archive (⌘⌥F focuses the field; the query runs on Return).
  The search uses the app's own FTS5 index, not Spotlight, and matches the OCR text only, not file names or
  the classification. Results are ranked by bm25. While a query is active the list sorts by relevance. When an index pass
  finishes, the query re-runs so new files appear.
- **Promised in:** `CLAUDE.md` §Architecture (content index), §Keyboard map, §Decisions; `README.md` §What it
  does; `SMOKE_TEST.md` step G ("Submit-on-Return").
- **Reached by:** ⌘⌥F, `ArchiveReaderCommands.swift:130`, focuses the `ar.filter.ocr` field
  (`Views/NavigationWindowView.swift:395`). A 150 ms debounce (`Views/NavigationModel.swift:175`) calls
  `runFullTextSearch` (`:656`), which sets the relevance sort (`:661`). The ranking is
  `ORDER BY bm25(fts,1.0,5.0,10.0)` in `Search/ContentIndex.swift:189`. The re-run after a pass is
  `refreshFullTextSearchIfActive` (`NavigationModel.swift:697`, wired at `:184`).
- **Real-path test:** `ArchiveReaderUITests/NavigationUITests.testOCRSearchShowsKeywordInContextSnippet`,
  `.testOCRSearchFieldExists`; `ArchiveReaderTests/ContentIndexTests.testBm25RankedSearch`, `.testOCRTextSearchSkipsNameAndClassification`.
- **Runtime evidence:** 2026-11-26 · `8e327cfb` · [`evidence/reader/W40.h2-recheck.md`](evidence/reader/W40.h2-recheck.md) (W40.h2, see History). Earlier: [`evidence/reader/W40.d7-at-size.md`](evidence/reader/W40.d7-at-size.md). On the `W40.c2` sample's real OCR text, and on that text replicated to 102,478
  rows: single distinctive terms answer in 11–146 ms at 102k, `the` in 0.7 s, but `Bureau of the Budget` takes
  2.2 s on the sample and **41.7 s** at 102k (`-O`). Index build: 5,268 PDFs in 9.2 s, one pass. After `W40.fix-reader-fts-snippet-stall`: 12.8 ms on the sample and **271 ms** at 102k, all 215 previews ([`evidence/reader/W40.fix-reader-fts-snippet-stall.md`](evidence/reader/W40.fix-reader-fts-snippet-stall.md)). After `W40.fix-reader-fts-snippets`, hits the search left without a preview get one as their rows are drawn: at 102k the first 1,000 hits of each query have one wherever the row has body text, no fill call holding the index over 37 ms ([`evidence/reader/W40.fix-reader-fts-snippets.md`](evidence/reader/W40.fix-reader-fts-snippets.md)).
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-10-15 W40.d7 — `unproven` → `broken`: a multi-word query with common words takes 42 s at corpus size; filed `W40.fix-reader-fts-snippet-stall` (S2).
  - 2026-10-31 W40.fix-reader-fts-snippet-stall — `fixed-pending-recheck`: snippets leave out stop words, seek each hit by rowid and stop after 250 ms. On 60 long bodies `Bureau of the Budget` went from 2 of 60 previews in the budget (~135 ms a document) to 60 of 60 in 26 ms. Not yet re-run on the W40.c2 sample, which is in the owner's backup (`W40.fts-snippet-sample-rerun`). [`evidence/reader/W40.fix-reader-fts-snippet-stall.md`](evidence/reader/W40.fix-reader-fts-snippet-stall.md).
  - 2026-10-31 W40.fts-snippet-sample-rerun — `fixed-pending-recheck` → `works`: the corpus-size lane on the W40.c2 sample (`run-reader-at-size.sh --optimized --only sample`, twice, sample unchanged) has `Bureau of the Budget` at 12.8 ms on the sample (2.2 s before) and 271 ms at 102,478 rows (41.7 s before), 215 of 215 hits with previews; the test's under-1-s assertion passes. Same evidence file.
  - 2026-11-05 W40.fix-reader-fts-snippets — `works` → `fixed-pending-recheck`: the owner's Reader session 1 (2026-11-04) found hits without a snippet after a slow query. Missing snippets are now filled in, off the main thread, as rows are drawn, and a query of stop words alone is quoted by scanning the body (one `snippet()` call for `the` took 0.9 s). At 102k, `Bureau of the Budget` 190 of 190 hits, `the` 981 of the first 1,000; the hits left without one are photographs with no text. [`evidence/reader/W40.fix-reader-fts-snippets.md`](evidence/reader/W40.fix-reader-fts-snippets.md).
  - 2026-11-06 W40.fix-reader-ocr-search-names — stays `fixed-pending-recheck`: the owner's Reader session 2 (row 22) found "Riesman" listing files with the word only in the file name. The box (and its smart-folder rule) now match the body column alone, `body : (…)`; Advanced Search's "Any text" still reaches names. Test with a name-only and a classification-only hit.
  - 2026-11-06 W40.g1-reader-2-ledger — stays `fixed-pending-recheck`. In the owner's session 2, before the fix above, every hit with text had its snippet (session 1's complaint, seen fixed on the owner's pages), but the box matched file names (row 22, B; the fix above). The name fix itself has not been seen by the owner ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md), task 6).
  - 2026-11-26 W40.h2 — `fixed-pending-recheck` → `works`: new `NavigationUITests.testOCRSearchDoesNotMatchFileNames`
    in the guest: once the index answers `California` with a snippet, `NOTEXT`, which is only in the name
    `IMG_NOTEXT — Fixture.pdf`, shows "0 shown · 12 total" and "No matches". The snippet test and
    `ContentIndexTests` pass; speed at size is the W40.fix-reader-fts-snippets evidence
    ([`evidence/reader/W40.h2-recheck.md`](evidence/reader/W40.h2-recheck.md)).
- **Notes:** **Drift.** The search runs as you type, after 150 ms. There is no `.onSubmit` on the field, so
  `SMOKE_TEST.md` step G's "Submit-on-Return" is out of date. The behaviour is arguably better, but the record
  is wrong.

### R-12 · A failed content index is reported

- **Promise:** when the content index cannot open or did not finish, the app says so with an amber status-bar
  line. It never presents the failure as "no matches" (`W23.m9`).
- **Promised in:** `CLAUDE.md` Implementation map (`ContentIndex`, `ContentIndexer`, Index health);
  `SUITE_TODO_DONE.md` `W23.m9`, `W23.m9-fu3`.
- **Reached by:** `ContentIndexer.failure` (`Search/ContentIndexer.swift:10-60`) is mirrored into
  `NavigationModel.indexFailure` (`Views/NavigationModel.swift:182`) and drawn as the orange `ar.status.indexFailure`
  label (`Views/NavigationWindowView.swift`).
- **Real-path test:** `ArchiveReaderUITests/ContentIndexFailureUITests.testCorruptIndexWarningRetractsAfterScratchRepairAndReindex`
  (needs the corrupt-index fixture); `ArchiveReaderTests/ContentIndexerFailureTests.testQueryOnUnopenableIndexReportsUnavailable`,
  `.testPassOnUnopenableIndexReportsUnavailable`.
- **Runtime evidence:** [S-003 independent Reader VM run](evidence/reader/W49.reader-s003-reproduce-check.md).
  That run reproduced “No matches” alongside the unavailable-index status.
  The [RC2 off-screen replay](evidence/core/W50.rc2-reverify-journeys-ledgers.md#r-12--failed-content-index)
  at `6687f0ae0` and again at `0884cfa59` showed the amber status and “OCR search unavailable” overlay
  with Rescan. After scratch repair, a matching search recovered and a genuinely empty search showed “No matches”.
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-11-21 W49.reader-s003-reproduce-check — independently reproduced the misleading empty-list message.
  - 2026-12-07 W50.rc2-reverify-journeys-ledgers — `broken` → `works` after independent replay of
    `W49.fix-reader-dead-index-overlay` (`f991191d7`).

### R-13 · The navigation table and its columns

- **Promise:** an AppKit table with columns Document date, File name, File type, File tags, Quality and
  Read/Unread. It stays smooth at 40k rows or more. An optional Provenance column (Box, Folder, Document
  Start, Continuation) is hidden by default. It is shown from the right-click column-header picker, and the
  choice persists.
- **Promised in:** `CLAUDE.md` §Architecture (Navigation table); `README.md` §What it does;
  `SUITE_TODO_DONE.md` `W2c`, `W18.reader-breadcrumb`; `SMOKE_TEST.md` Batch 2 (Column customization).
- **Reached by:** `Views/AppKitTableView.swift`. Columns are defined at `:24-32` and hidden ones applied at
  `:105`. The header picker is `ColumnPickerHeaderView` (`:639-710`). `toggleColumn` (`:712`) persists through
  `AppSettings.setHiddenColumns`.
- **Real-path test:** `ArchiveReaderTests/ProvenanceColumnTests.testProvenanceColumnIsPresentAndHiddenOnlyByDefault`,
  `.testNavigationModelPublishesIndexedClassificationForTheTable`; `ArchiveReaderUITests/NavigationUITests.testColumnHeadersExist`.
  `ArchiveReaderUITests/ColumnHeaderUITests.testHeaderMenuShowsAndHidesAColumn` uses the header picker.
- **Runtime evidence:** [`evidence/reader/W40.d7-at-size.md`](evidence/reader/W40.d7-at-size.md), 115,999 rows, `-O`, main thread: one tag edit → list 1,561 ms; `recompute()`
  1,021 ms; a sort change 0.96–5.5 s; the table's per-change refresh 107 ms. Scrolling's cell work is 2.7 ms a row
  (no frame rate measured; the unit host draws nothing).
  The [RC2 scale and VM re-check](evidence/core/W50.rc2-reverify-journeys-ledgers.md#r-13--navigation-table-at-scale)
  passed the edit, selection, viewer-switch and header tests. Warm File tags sorts took 458.4 and 462.1 ms
  median against a 400 ms budget at 115,999 rows. After `W50.rc2-reader-s215-verify` it took 97.4 and 104.7 ms in two runs
  ([evidence](evidence/reader/W50.rc2-reader-s215-verify.md)).
- **Status:** `works`. Scrolling's frame rate is still unmeasured, since the unit host draws nothing.
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-10-15 W40.d7 — `unproven` → `broken`: every tag edit stalls the main thread ~1.6 s and a sort change 1–5.5 s at 116k rows; filed `W40.fix-reader-list-recompute-at-size` (S2).
  - 2026-11-11 W40.reader-scale-measure — `fixed-pending-recheck` → `broken`. It timed the whole chain at 115,999 rows, at -O, with 10 smart folders and live FSEvents. A tag change from another app shows after 6.9 s and stalls main for 6.0 s (`ArchiveLibrary.apply` re-sorts every path). A Reader write in a smart folder shows after 0.7 s, with 1.5 s main-busy (every folder counted twice, row by row). An arrow key costs 105 ms. The recompute fix holds; the rest of the chain is still whole-library. Budgets are set for `W40.fix-reader-change-incremental`, `W40.fix-reader-selection-at-size` and `W40.fix-reader-viewer-switch`. [`evidence/reader/W40.reader-scale-measure.md`](evidence/reader/W40.reader-scale-measure.md).
  - 2026-11-11 W40.fix-reader-change-incremental — stays `broken` until the selection and viewer items ship. The tag-change half is fixed, at 115,999 rows, -O, with 10 smart folders and live FSEvents. A tag change from another app shows after a median 309 ms, mostly FSEvents' own delivery, with 19 ms of main-thread time (was 6.9 s and 7.4 s). A Reader write in a smart folder shows after 47–86 ms, with 4.5–7 ms of main-thread time after TagWriter. `ReaderChainAtSizeTests` asserts the budgets at -O. [`evidence/reader/W40.fix-reader-change-incremental.md`](evidence/reader/W40.fix-reader-change-incremental.md).
  - 2026-10-31 W40.fix-reader-list-recompute-at-size — `fixed-pending-recheck`: at 115,999 rows, `-O`, one tag edit → list 139 ms, a warm sort change 62–171 ms, the table's per-change refresh 21 ms; `ReaderAtSizeTests` asserts 400 ms budgets. A sort's first sight of its keys still costs up to 2.7 s once per session. Scrolling's frame rate is still unmeasured. [`evidence/reader/W40.fix-reader-list-recompute-at-size.md`](evidence/reader/W40.fix-reader-list-recompute-at-size.md).
  - 2026-11-06 W40.g1-reader-2-ledger — stays `fixed-pending-recheck`. In the owner's session 2, on the 5,039-file sample: the Columns chip turned a column off and on, the ⚑ and ⚠︎ headers' tooltips and sorts worked, and at the narrowest window the Read column stayed in view ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md), task 1). Not shown: the right-click header picker (row 3 asks for the columns there: `W40.fix-reader-columns-in-header`) and the at-size stall the fix is for, which a 5,039-file session does not reach. No sort caret on ⚑ and ⚠︎ (row 4, C): `W40.fix-reader-sort-indicator-icons`.
  - 2026-11-26 W40.d11 — stays `broken` (the at-size items). On 113 PDFs the Processor wrote, in the VM, the Capture marker column appeared once the index had read page 2, and every row's Document date, Capture marker, Quality and Read cells read as the Processor wrote them (`ContractJourneyUITests`, 113 of 113). [`evidence/core/W40.d11-contract.md`](evidence/core/W40.d11-contract.md).
  - 2026-12-06 W50.rc-reverify — the default headers and the live right-click picker passed at `38456873f`.
    The optimized watcher and edit chain at scale still needs its RC re-run. [RC verification](evidence/core/W50.rc-reverify.md)
  - 2026-12-07 W50.rc2-reverify-journeys-ledgers — the optimized edit and navigation chain passed. The warm
    File tags sort missed its budget in two runs. Filed [S-215](SUSPECTS.md#s-215--reader-file-tags-sort-exceeds-its-at-size-budget).
  - 2026-12-10 W50.rc2-reader-s215-verify — `broken` → `works`. Reproduced at 443.4 ms on unpatched code; each
    row now keeps its File tags sort key, and the warm sort took 97.4 and 104.7 ms in two runs, with every other budget met.
    [Evidence](evidence/reader/W50.rc2-reader-s215-verify.md).
- **Notes:** the headers read "Type" and "Read". There are also flag (⚑) and warning (⚠︎) columns that no
  guide lists.

### R-14 · Duplicate file names show their folder

- **Promise:** rows that share a file name show their containing folder as a subtitle, so they can be told
  apart.
- **Promised in:** `CLAUDE.md` §Edge-case rules, Implementation map (`DuplicateNames`); `README.md` §What it
  does (status line).
- **Reached by:** `NavigationModel.recompute` computes `duplicatedNames` (`Views/NavigationModel.swift:545`).
  The name cell appends the folder (`Views/AppKitTableView.swift:335-337`).
- **Real-path test:** `ArchiveReaderTests/DuplicateNamesTests.testDuplicatesDetectedAcrossDifferentFolders`,
  `.testDisambiguatorReturnsParentFolder` (detection only; nothing checks the drawn cell).
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
- **Notes:** it is an inline `⌕ folder` suffix on the name line, not a separate subtitle. It is computed over
  the *filtered* rows, so a duplicate hidden by a filter takes its marker with it.

### R-15 · Sidebar folder tree

- **Promise:** the sidebar shows the archive's folder tree with recursive file counts. Selecting a folder
  scopes the list to it. All Files ends the scope.
- **Promised in:** `CLAUDE.md` Implementation map (`SidebarView`), §Decisions (smart folders); `SMOKE_TEST.md`
  Batch 2 (Sidebar folder tree, Count badges).
- **Reached by:** `Views/SidebarView.swift`. A click calls `applySelection`, which calls
  `NavigationModel.setFolderScope` (`Views/NavigationModel.swift:806`). All Files passes nil, which also clears
  a smart-folder scope (`:808`). Counts come from `buildFolderTree`.
- **Real-path test:** `ArchiveReaderTests/SymlinkedRootTests.testTheFolderTreePlacesFilesDiscoveredUnderALinkedRoot`
  (tree and counts only); `ArchiveReaderUITests/NavigationUITests.testSidebarToggles` (visibility only). No test
  selects a folder.
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.

### R-16 · Smart folders

- **Promise:** File ▸ Save Current Search… saves the active filters and OCR query as a smart folder in the
  sidebar, with the name pre-filled from the filters. Selecting it enters a base scope. The user's filters
  layer on top, and Clear goes back to the base set. Smart folders can be renamed and deleted from their
  context menu, show counts, and the scope survives a relaunch.
- **Promised in:** `CLAUDE.md` §Decisions (Smart folders), §Keyboard map (menu-only); `SMOKE_TEST.md` step S
  and Batch 2.
- **Reached by:** File ▸ Save Current Search… (`ArchiveReaderCommands.swift:60`), the sidebar "+", the
  filter-bar button (`Views/NavigationWindowView.swift:424`) or the toolbar Saved menu (`:522`). All open the
  save dialog. `NavigationModel.saveCurrentSearch` (`Views/NavigationModel.swift:272`) saves; `applyScope`
  (`:342`) enters the scope. Rename and delete are in the sidebar context menu. Persistence is
  `persistViewState` and `restoreViewState` (`:603-627`).
- **Real-path test:** `ArchiveReaderUITests/AdvancedSearchUITests.testSmartFolderCountsAndPreviewsOnlyForUserTextSearch`
  covers the OCR-rule scope and count. `ArchiveReaderUITests/TriageJourneyUITests.testTriageWritesKeepEveryOtherTagColourAndByte`
  covers saving, selecting, clearing and deleting a smart folder. `ArchiveReaderTests/SavedSearchTests.testSaveApplyRoundTripReloads`
  and `.testRenamePersists` cover the saved records. View-state restoration is disabled in UI-test mode.
- **Runtime evidence:** 2026-12-06 · `38456873f` · the Reader VM re-check showed the count on a saved OCR-rule
  folder, plain filenames in the saved scope, and snippets only during an explicit text search.
  [RC verification](evidence/core/W50.rc-reverify.md). Earlier evidence covers the triage flow, relaunch, and
  the owner's Advanced Search edit. [Triage journey](evidence/reader/W40.d8-triage.md) · [Reader session 2](sessions/reader-2-returned.md)
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-10-15 W40.d8 — runtime evidence added; stays `unproven`: rename, the count badge, the pre-filled name and a restored scope after relaunch were not shown (view-state restore is off in UI-test mode).
  - 2026-11-06 W40.g1-reader-2-ledger — `unproven` → `broken`: with the owner watching, smart folders showed no count where folders do (row 23, C), the count this row promises; and one with an OCR-text rule lists snippets when the user is not searching (row 24). Fix item `W40.fix-reader-smart-folders` (S4). Saving and editing worked.
  - 2026-12-06 W50.rc-reverify — `broken` → `works`. The targeted VM test re-checked the missing count
    and unwanted snippets on the current build.

### R-17 · View state survives a relaunch

- **Promise:** the filter and sort persist across launches, guarded so that a state saved under another root
  is not applied.
- **Promised in:** `SMOKE_TEST.md` Batch 2 (View-state persistence); `CLAUDE.md` Implementation map
  (`NavigationModel`: view-state persistence).
- **Reached by:** automatic. `recompute` calls `persistViewState` (`Views/NavigationModel.swift:547`, `:603`).
  Launch calls `restoreViewState` (`:152`, `:613`).
- **Real-path test:** `ArchiveReaderTests/NavigationModelDefaultsIsolationTests.testAnUnpinnedModelPersistsItsViewStateOnlyInTheInjectedDomain`
  (the write half); `ArchiveReaderTests/NavigationModelTests.testSanitizedPathPrefixDropsOutOfRootPrefix` (the
  pure guard). No test restores a saved state into a fresh model.
- **Runtime evidence:** 2026-11-06 · owner session reader-2, task 7 ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md)): with a row scrolled to the top of a long list, ⌘Q and relaunch brought the list back at that row, on the owner's Mac (macOS 27.2) with the 5,039-file sample. The root guard was not exercised; the unit test above covers it.
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-11-06 W40.g1-reader-2-ledger — `unproven` → `works`: the owner saw the view come back after a relaunch.
- **Notes:** the root guard covers the folder prefix only (`S-004`).

### R-18 · Tag cloud

- **Promise:** a tag-cloud panel lists the subjects. Its context menu can add or remove a filter, filter to
  that tag only, and select the files carrying the tag (its All/Any choice went in W40.reader-tag-any-drop).
- **Promised in:** `SMOKE_TEST.md` Batch 2 (C6); `CLAUDE.md` Implementation map (`NavigationWindowView`).
- **Reached by:** the toolbar `ar.toolbar.tagCloud` button (`Views/NavigationWindowView.swift:527`) or Show Tag
  Cloud (⌃⌘T, `ArchiveReaderCommands.swift`). The panel is `tagCloudPanel` (`NavigationWindowView.swift:273-330`).
  Its context menu (`:304-320`) edits `model.filter` or calls `NavigationModel.selectFiles(withTag:)`
  (`Views/NavigationModel.swift:437`).
- **Real-path test:** `ArchiveReaderUITests/NavigationUITests.testTagCloudShowsSubjectsNotDateTokens`,
  `.testTagCloudPanelToggles`. No test opens the context menu.
- **Runtime evidence:** none for the context menu. 2026-11-06 · owner session reader-2, task 5: the threshold stepper worked, but it should be a slider (row 19, C: `W40.fix-reader-tagcloud-slider`).
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-11-06 W40.g1-reader-2-ledger — stays `unproven`: the session did not use the context menu ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md)).
- **Notes:** The menu also carries Rename tag… and Find
  similar tags… (R-28, R-29).

## Triage and tag editing

### R-19 · Mark Read and Mark Unread

- **Promise:** ⌘R and ⌘U mark the selection Read or Unread through `TagWriter`. A file leaves an Unread view
  only after its write has verified. A marker file with no read-state tag gets none by default (an option,
  off). A batch reports its partial failures ("12 of 15 updated; 3 could not — Retry").
- **Promised in:** `CLAUDE.md` Safety Protocol §10–§11, §Keyboard map, §Decisions; `README.md` §What it does;
  `SMOKE_TEST.md` steps N and P.
- **Reached by:** ⌘R and ⌘U (`ArchiveReaderCommands.swift:95-98`), the toolbar buttons, the row context menu
  (`Views/NavigationWindowView.swift:171-172`) and the editor sheet. All call `NavigationModel.mark(_:)`
  (`Views/NavigationModel.swift:1064`), which calls `TagWriter.setReadState` (`Core/TagWriter.swift:132`).
  Only verified results reach `library.applyVerifiedWrites` (`NavigationModel.swift:1084`).
- **Real-path test:** `ArchiveReaderUITests/TriageJourneyUITests.testTriageWritesKeepEveryOtherTagColourAndByte` (step 1); `ArchiveReaderUITests/NavigationUITests.testMatchedIdentityWritesSucceedOnScratchFixture`
  (clicks Mark Read, reads the tags back from disk); `ArchiveReaderTests/TagWriterTests.testMarkReadIsNoOpOnFileWithoutReadState`;
  `ArchiveReaderTests/TriageTests.testMarkReadRemovesOnlyUnreadAndPreservesOtherTags`.
- **Runtime evidence:** 2026-10-15 · `f5c31a95` · [`evidence/reader/W40.d8-triage.md`](evidence/reader/W40.d8-triage.md): Mark Read on an Unread file removed only `Unread` and added `Read`; every other tag, colour and content byte held. It also stamped the file with `com.apple.quarantine` (R-45); fixed 2026-10-31 by `W40.fix-reader-tag-quarantine` ([evidence](evidence/reader/W40.fix-reader-tag-quarantine.md)).
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-10-15 W40.d8 — runtime evidence added; stays `unproven`: the Unread-view exit after verify and the partial-failure message were not shown.
  - 2026-11-06 W40.g1-reader-2-ledger — stays `unproven`: in the owner's session 2 (task 4), Mark Read & Next Unread kept a good pace, and the session copy shows four files changed Unread → Read with nothing else on them changed, each a `readState` line in the audit ledger ([`evidence/reader/W40.g1-reader-2-ledger-on-disk.md`](evidence/reader/W40.g1-reader-2-ledger-on-disk.md)). The two clauses above were again not shown.
- **Notes:** **Drift.**
  - "Option, off" is not an option. The default is hard-coded (`TagWriter.swift:132`), and `OptionsView` has no
    toggle for it.
  - The partial-failure message is "Marked N; M could not update." (`NavigationModel.swift:1089-1090`). There
    is no Retry anywhere in the app.

### R-20 · Keyboard triage

- **Promise:** ⌥⌘] and ⌥⌘[ jump to the next and previous unread file (⌘] and ⌘[ until `W40.reader-back-forward`
  gave them to Go ▸ Back and Forward). ⌘⇧M marks the selection Read and moves to the next unread. With the list
  focused, the bare keys `]`, `[` and `\` do the same, and they never fire inside a text field.
- **Promised in:** `REFERENCE.md` §Keyboard map, "Keyboard triage (G4)" (moved from `CLAUDE.md`).
- **Reached by:** Go ▸ Next / Previous Unread (`ArchiveReaderCommands.swift:271-274`, keys in
  `Core/ReaderCommandTable.swift:233-234`) and Mark Read & Next (`ArchiveReaderCommands.swift:285-288`). The bare
  keys are `.onKeyPress` handlers on the table (`Views/NavigationWindowView.swift:265-267`). They call
  `selectNextUnread` (`Views/NavigationModel.swift:2939`), `selectPreviousUnread` (`:2941`) and
  `markReadAndAdvance` (`:2967`).
- **Real-path test:** `ArchiveReaderUITests/TriageJourneyUITests.testTriageKeysStepBetweenUnreadFilesOnTheList`
  (⌥⌘], ⌥⌘[, bare `]`, `[` and `\` on the list, with the whole root's tags checked after each);
  `.testTriageWritesKeepEveryOtherTagColourAndByte` (step 1 ⌘⇧M; step 2a the bare keys typed into the inline
  editor). For the pure helper, `ArchiveReaderTests/TriageTests.testNextUnreadSkipsReadRows`,
  `.testNextUnreadWrapsAround` and `.testPreviousUnreadSkipsReadRowsAndWraps`.
- **Runtime evidence:** 2026-11-26 · `8e327cfb` · [`evidence/reader/W40.h2-recheck.md`](evidence/reader/W40.h2-recheck.md) (W40.h2, see History). Earlier: 2026-10-15 · `f5c31a95` · [`evidence/reader/W40.d8-triage.md`](evidence/reader/W40.d8-triage.md): ⌘⇧M marked the file Read and selected the next Unread file in the list.
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-10-15 W40.d8 — runtime evidence for ⌘⇧M; stays `unproven`: ⌘]/⌘[ and the bare keys were not pressed. Whether the bare keys fire inside the inline editor is `S-015` (the Space key there does: `W40.fix-reader-inline-keys`).
  - 2026-10-31 W40.fix-reader-inline-keys — `fixed-pending-recheck`: the bare keys stand down while a field editor has focus; in the VM journey (step 2a) Space, `]`, `[` and `\` typed into the inline editor landed in the field and moved nothing. S-015 cleared. ⌘]/⌘[ and the bare keys on the list itself are still unpressed. [`evidence/reader/W40.fix-reader-inline-keys.md`](evidence/reader/W40.fix-reader-inline-keys.md).
  - 2026-11-06 W40.g1-reader-2-ledger — stays `fixed-pending-recheck`: in the owner's session 2 (task 4) ⇧⌘M in the list went through a run of unread files at a good pace ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md)). The bare keys, ⌘]/⌘[ and ⇧⌘M from a document window were not reported on.
  - 2026-11-26 W40.h2 — `fixed-pending-recheck` → `works`. The promise named ⌘]/⌘[, which `W40.reader-back-forward`
    (2026-11-13) moved to ⌥⌘]/⌥⌘[ as `REFERENCE.md` records; the row is corrected to the guide. New
    `testTriageKeysStepBetweenUnreadFilesOnTheList` in the guest: ⌥⌘] and ⌥⌘[ and the bare `]` and `[` move
    between two Unread files writing nothing to the 14 files; `\` marks the first Read and moves to the next; the
    d8 journey's ⌘⇧M and inline-editor steps pass in the same session
    ([`evidence/reader/W40.h2-recheck.md`](evidence/reader/W40.h2-recheck.md)).

### R-21 · Undo a tag change

- **Promise:** ⌘Z (Tags ▸ Undo Tag Change) undoes the last tag change by applying its inverse delta to a
  fresh read of the file. A bulk action undoes as one step. ⇧⌘Z (Tags ▸ Redo Tag Change) redoes the newest
  undo the same way, until a new change is made; both survive a quit.
- **Promised in:** `CLAUDE.md` Safety Protocol §9, §Keyboard map; `SMOKE_TEST.md` step O; `SUITE_TODO_DONE.md`
  `W15.tu2`.
- **Reached by:** ⌘Z with the list or a document pane focused, or the menu item by mouse (`ArchiveReaderCommands.swift:112-114`, enabled only while `undoDepth > 0`) or the toolbar
  Undo button. Both call `NavigationModel.undoLast()`, which reloads the ledger, durably consumes one group,
  checks persisted identity and applies `TagWriter.applyOccurrence` to each entry.
- **Real-path test:** `ArchiveReaderUITests/TriageJourneyUITests.testTriageWritesKeepEveryOtherTagColourAndByte` (steps 5a, 5b), through `undoLast`. At the writer level, `ArchiveReaderTests/TagWriterTests.testOccurrenceUndoPreservesConcurrentUnrelatedTag`
  and `.testOccurrenceInverseRestoresDuplicateTag` test the writer's inverse.
- **Runtime evidence:** 2026-10-15 · `f5c31a95` · [`evidence/reader/W40.d8-triage.md`](evidence/reader/W40.d8-triage.md): one ⌘Z undid a three-file rename as one step, a second ⌘Z undid the three-file group edit, and the tags after the first undo equalled those before the rename. Every other file stayed byte-identical. 2026-11-06 · owner session reader-2, tasks 4, 5 and 7 ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md)): Undo and Redo of a read-state change worked; ⌘Z in the file-name filter undid the typing, not a tag (one level only, row 20: `W40.fix-reader-filter-undo-levels`); after ⌘Q and relaunch, ⌘Z before any click undid the change from before the quit. The session copy and the ledger agree on every undo and redo ([`evidence/reader/W40.g1-reader-2-ledger-on-disk.md`](evidence/reader/W40.g1-reader-2-ledger-on-disk.md)).
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-10-15 W40.d8 — `works` (both runs).
- **Notes:**
  - W40.audit-ledger-undo restores history after relaunch (R-46), with a 100-forward-group bound.
  - Partial failures now name the refused files. The group is durably consumed before inverse writes;
    since `W40.fix-reader-undo-partial` a member that failed for any cause but an identity refusal comes
    back as its own undo step ("Undo again to retry", three attempts at most).
  - `W40.f1` also found that undo re-tagged a file swapped under its path: the §6 identity check compared a
    `URL`'s cached `fileResourceIdentifier` with itself. Fixed 2026-10-17 by `W40.fix-identity-url-cache`
    (S1): `UndoDurabilityTests.testUndoRefusesAFileSwappedUnderItsPath` now passes without its expected
    failure. The row stays `works` for what it promises (the inverse delta, one step per batch); the §6
    refusal is R-45's safety promise, and the fix is recorded there too.
  - `S-001`: ⌘Z may fire Undo Tag Change while a text field has focus.
  - 2026-11-04 owner session reader-1 — `broken`: ⌘Z with the caret in the file-name filter undid the last tag change instead of the typing (suspect S-001 confirmed); after a relaunch ⌘Z did nothing until the list was clicked. Fix item `W40.fix-reader-undo-focus`.
  - 2026-11-05 W40.fix-reader-undo-focus — `fixed-pending-recheck`: a bare ⌘Z in any editable text field undoes the typing and leaves the tags alone (`TextUndoGuard`), and the list has the keyboard at launch, so ⌘Z works with no click. VM: `UndoFocusUITests` passes and fails on both counts with the fix switched off. [`evidence/reader/W40.fix-reader-undo-focus.md`](evidence/reader/W40.fix-reader-undo-focus.md).
  - 2026-11-05 W40.fix-reader-redo — still `fixed-pending-recheck`: Redo Tag Change (⇧⌘Z) added (session row 21). `RedoTagChangeTests` (unit, scratch files) and `UndoFocusUITests.testShiftCommandZRedoesTheTagChangeAndBelongsToTheFocusedField` (VM). [`evidence/reader/W40.fix-reader-redo.md`](evidence/reader/W40.fix-reader-redo.md).
  - 2026-11-06 W40.g1-reader-2-ledger — `fixed-pending-recheck` → `works`: the owner saw Undo, Redo, ⌘Z belonging to the focused field and ⌘Z at once after a relaunch (runtime evidence above). The status line's "Undo 1 change" could say more (row 13: `W40.fix-reader-undo-status-detail`).

### R-22 · Tag editor sheet

- **Promise:** ⌘I opens a tag editor for one file or a group. It edits subjects, Year/Month/Day, the Sent-With
  date, Quality and color. A group shows tri-state presence (on all, some or none of the files). Each change is one
  `TagWriter` delta.
- **Promised in:** `CLAUDE.md` Core Directive, Safety Protocol §10, §Keyboard map, §Decisions; `README.md`
  §What it does; `SMOKE_TEST.md` step Q.
- **Reached by:** ⌘I (`ArchiveReaderCommands.swift:103-104`), the toolbar `ar.toolbar.editTags` button or the
  context menu set `showingEditor`, which presents `TagEditorView` (`Views/NavigationWindowView.swift:56`). The
  sheet calls `NavigationModel.applyEdit(_:)` (`Views/NavigationModel.swift:1186`).
- **Real-path test:** `ArchiveReaderUITests/TriageJourneyUITests.testTriageWritesKeepEveryOtherTagColourAndByte` (step 3, 6a); `ArchiveReaderUITests/NavigationUITests.testMatchedIdentityWritesSucceedOnScratchFixture`
  (adds a subject in the sheet, reads it back from disk); `ArchiveReaderTests/TagEditingIntegrationTests.testApplySetYearOnDisk`,
  `.testApplySetQualityWritesCanonicalTokenAndPreservesBytes` (writer level);
  `NavigationUITests.testSheetSetsAndClearsASentWithDate` (Sent-With set, flagged, cleared, read back from disk;
  added by `W40.fix-reader-sent-with-date`, 2026-10-29); `TagEntryUITests.testTagEntryKeepsFocusAndASpaceEndsACompletion`
  (step 3: autocomplete, Tab, Return, Done, read back from disk; `W40.fix-reader-tag-entry`). Nothing tests Month, Day,
  color or group tri-state.
- **Runtime evidence:** 2026-10-15 · `f5c31a95` · [`evidence/reader/W40.d8-triage.md`](evidence/reader/W40.d8-triage.md): ⌘I on three selected files added a subject to all three and nothing else; ⌘I on one file did the same.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-10-15 W40.d8 — runtime evidence for subjects (single and group); stays `unproven`: Year/Month/Day, Quality, colour and tri-state were not shown.
  - 2026-11-05 W40.fix-reader-tag-entry — the subject field autocompletes (owner session reader-1 row 28): Tab adds the suggestion, Return adds what is typed and keeps the sheet open, Done adds what is still typed. VM run: [`evidence/reader/W40.fix-reader-tag-entry.md`](evidence/reader/W40.fix-reader-tag-entry.md). Stays `unproven` for the same reasons.
  - 2026-11-06 W40.g1-reader-2-ledger — stays `unproven`. In the owner's session 2 (task 5) ⌘I took three tags from the keyboard, one by Tab completion, a quality, a Sent-with date set and emptied, and one tag on several files at once; the session copy and the ledger show the sheet's writes to Year, Day, Date Uncertain, Quality and a colour (Red, Purple, each removed again), each one delta ([`evidence/reader/W40.g1-reader-2-ledger-on-disk.md`](evidence/reader/W40.g1-reader-2-ledger-on-disk.md)). Not shown: a Month write (after Tab, typing in Month chose nothing until it was clicked, row 16, A) and group tri-state. The date controls are `W40.fix-reader-date-fields` (rows 16, 17, 18, 21); tags appear a little slowly after Return or Tab (row 15, C: `W40.fix-reader-tag-add-speed`); the sheet as an inspector is `W40.reader-edit-info-inspector` (row 14).
- **Notes:** each control writes as soon as it changes (`Views/TagEditorView.swift:4-5`), so one sheet session
  makes several writes and several undo steps. Tri-state is real for subjects. For Quality, Color and Read it
  is only a "(mixed)" label. The sheet also holds Read state and Flag.

### R-23 · Inline subject editor in each row

- **Promise:** each row's Tags cell is an editable token field. It autocompletes from the subjects in the
  archive and commits on Return and on leaving the field, so a word typed but not Returned still sticks. One
  commit is one delta, and existing tags are never lost. Return with text typed keeps the keyboard in the field
  for the next tag; a space keeps what was typed rather than the suggestion (W40.fix-reader-tag-entry).
- **Promised in:** `CLAUDE.md` Implementation map (`SubjectTokenField.swift`); `SUITE_TODO_DONE.md` "GUI-verified
  2026-07-08" (inline tag-editor commit).
- **Reached by:** a click in the Tags column opens the AppKit `TagTokenCellView` (`Views/AppKitTableView.swift:262`,
  `:521-541`). Autocomplete is `tokenField(_:completionsForSubstring…)` (`:544`). `controlTextDidEndEditing`
  (`:566-581`) calls `NavigationModel.commitSubjectEdit` (`Views/NavigationModel.swift:1290`).
- **Real-path test:** `ArchiveReaderUITests/TriageJourneyUITests.testTriageWritesKeepEveryOtherTagColourAndByte` (steps 2a, 2), through the cell; `TagEntryUITests.testTagEntryKeepsFocusAndASpaceEndsACompletion` (steps 1, 2: two tags in a row, a space in a completion). At the writer level, `ArchiveReaderTests/SubjectTokenEditIntegrationTests.testInlineEditPreservesFacetTokensAndBytes`
  and `.testInlineEditInverseRoundTrips` test `TagEditing.subjectDelta` and `TagWriter` directly.
- **Runtime evidence:** 2026-10-15 · `f5c31a95` · [`evidence/reader/W40.d8-triage.md`](evidence/reader/W40.d8-triage.md): a Space typed in the focused token field opened the Preview sheet instead (an earlier run's two-word tag was written as its first word), and Return did not commit; the tag was written only on leaving the field. Leaving the field kept every other tag and colour. 2026-11-06 · owner session reader-2, task 5: two tags in a row and a two-word tag written whole (History).
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-10-15 W40.d8 — `broken`: `W40.fix-reader-inline-keys` (S2).
  - 2026-10-31 W40.fix-reader-inline-keys — `fixed-pending-recheck`: a Space types a space (the two-word tag `W40d8 Inline` was written whole), and Return commits the edit as one delta, with every other file byte-identical. [`evidence/reader/W40.fix-reader-inline-keys.md`](evidence/reader/W40.fix-reader-inline-keys.md).
  - 2026-11-04 owner session reader-1 rows 29, 36 — the field let go after every tag, and a space typed into a completion was refused. 2026-11-05 W40.fix-reader-tag-entry — stays `fixed-pending-recheck`: Return writes and keeps the keyboard (two tags in a row, no click), and "W40te Al" + " Two" wrote `W40te Al Two` with "W40te Alpha Beta" suggested. [`evidence/reader/W40.fix-reader-tag-entry.md`](evidence/reader/W40.fix-reader-tag-entry.md).
  - 2026-11-06 W40.g1-reader-2-ledger — `fixed-pending-recheck` → `works`: in the owner's session 2 (task 5), two tags in a row in a row's tag field, one a two-word tag starting like an existing one, went in as meant ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md)). On disk, `Silicon Street` was written whole, one delta, beside the existing `Silicon Valley …` tags, every other tag kept ([`evidence/reader/W40.g1-reader-2-ledger-on-disk.md`](evidence/reader/W40.g1-reader-2-ledger-on-disk.md)).
- **Notes:** **Drift.** The live editor is the AppKit cell. `Views/SubjectTokenField.swift`, which the guide
  names, is referenced only by the dead `TagsCell` (R-25), so it is dead too. Autocomplete returns at most 20
  and leaves out an exact match. There is no case-duplicate warning here (R-27). 2026-10-16 `W40.e5` deleted
  `SubjectTokenField.swift` and `TagsCell` as dead code; the guide's Implementation map now names
  `TagTokenCellView`.

### R-24 · Quality pop-up in the list

- **Promise:** the Quality column's pop-up sets a file's Quality, through `TagWriter`.
- **Promised in:** `CLAUDE.md` Implementation map (`AppKitTableView`); `SUITE_TODO_DONE.md` `W19.q3`;
  `SMOKE_TEST.md` §2026-08-28.
- **Reached by:** `QualityCellView` in the Quality column (`Views/AppKitTableView.swift`; a text cell whose click
  opens the popup's menu, W40.fix-reader-quality-popups). A choice's `onChoose`, set in `makeQualityMenuCell`,
  calls `model.applyEdit(.setQuality(q), to: file)` for the file the menu was opened on, which runs
  `NavigationModel.applyEdit(_:to:)` (`Views/NavigationModel.swift:1278`).
- **Real-path test:** `ArchiveReaderUITests/NavigationUITests.testQualityControlsUseCanonicalScale` (picks Q3,
  reads `Q3` back from the scratch file).
- **Runtime evidence:** none. The `SMOKE_TEST.md` 2026-08-28 VM run was a test run, not a kept artifact.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.

### R-25 · Single-click Read toggle in the list

- **Promise:** clicking a row's Read cell flips it between Unread and Read. A right-click on the cell sets or
  clears the read state explicitly.
- **Promised in:** `SMOKE_TEST.md` Batch 2 (C8, recorded PASS on 2026-07-05); `ArchiveReader/REFERENCE.md`
  Implementation map (`AppKitTableView.swift`: `ReadStateCellView`).
- **Reached by:** the AppKit table's Read column, whose cell is `ReadStateCellView` (`Views/AppKitTableView.swift`).
  NSTableView takes a press on a plain cell view itself, so `ContextMenuTableView`'s `mouseDown`/`mouseUp`/`menu(for:)`
  hand a press inside a Read cell to that cell. A click (made on release inside the cell, after the double-click
  interval) calls `NavigationModel.toggleReadState`; the right-click or Control-click menu calls `setReadStateInline`
  or `clearReadState`. All three write through `TagWriter.setReadState` / the delta path, as ⌘R and ⌘U do, on the
  cell's own file; the row selection does not move. A double-click selects the row and opens it, writing nothing;
  a drag or a release off the cell writes nothing.
- **Real-path test:** `ArchiveReaderUITests/NavigationUITests.testReadCellClickAndRightClickWriteThatScratchDocument`
  (click, click, menu Read, menu Clear Read State; tags read back from the scratch file after each) and
  `.testReadCellDoubleClickOpensWithoutWriting`. Unit: `ArchiveReaderTests/ReadToggleTests`.
- **Runtime evidence:** 2026-10-29 · [`evidence/reader/W40.fix-reader-read-toggle.md`](evidence/reader/W40.fix-reader-read-toggle.md):
  both VM tests passed; the screenshot shows the menu with Unread checked and the row unselected.
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unreachable`.
  - 2026-10-29 W40.fix-reader-read-toggle — wired into the AppKit Read column (owner ruling, 2026-10-12
    walkthrough: wire it, not drop it); the dead SwiftUI `ReadStateCell` and `InlineEditCells.swift` deleted. `works`.

### R-26 · Inline date editing in the list

- **Promise:** the list's date cell can be edited in place through a date pop-up. **Withdrawn** by the owner
  (2026-10-12 walkthrough, option (b)): the ⌘I sheet (R-22) is the one date editor.
- **Promised in:** `CLAUDE.md` Implementation map (`InlineEditCells.swift`: `DateCell`); `SUITE_TODO_DONE.md`
  `W6.2` (InlineEditCells year bounds); the W40 survey in `execution-plans/verification-phase/01-daemon-plan.md`.
  The guides now say dates are edited only in the ⌘I sheet (`ArchiveReader/CLAUDE.md`, `REFERENCE.md`).
- **Reached by:** nothing, by decision. `DateCell` was deleted by `W40.fix-reader-sent-with-date`; the Date column
  stays a plain label with a tooltip (`Views/AppKitTableView.swift`). The Sent-With date it alone edited is now in
  the ⌘I sheet's Date section (`Views/TagEditorView.swift`, `ar.tagEditor.sentWith`).
- **Real-path test:** for the replacement, `ArchiveReaderUITests/NavigationUITests.testSheetSetsAndClearsASentWithDate`
  (sets a Sent-With date in the sheet, flags it uncertain, clears it, reading each back from the scratch file).
- **Runtime evidence:** none for the row; it is dropped.
- **Status:** `dropped`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unreachable`.
  - 2026-10-29 W40.fix-reader-sent-with-date — `dropped` (inline), per the owner's 2026-10-12 walkthrough ruling;
    `DateCell` deleted, Sent-With added to the ⌘I sheet.

### R-27 · Tags that differ only in case are one tag

- **Promise:** tags that differ only in case are one tag: the filter, tag cloud, counts, rename, similar tags
  and suggestions treat "Lincoln" and "lincoln" alike. A file keeps the spelling it has; a subject you add is
  written in the spelling the library already uses (the ⌘I sheet says so), and a case-only rename re-spells
  the tag on every file. (Until W40.fix-tags-case-insensitive this row was an Options-toggled warning.)
- **Promised in:** `CLAUDE.md` §Decisions; `SPEC/tag-format.md` §Safety rule 4.
- **Reached by:** ArchiveCore `Tags/TagIdentity.swift` (`tagKey`, `tagCounts`) and `isSameTag`/`shouldRemoveTag`;
  `NavigationModel.spellingForNewTag`/`existingSpelling(differingFrom:)`, `LibraryFilter.hasSubject`,
  `ArchiveFile.subjectKeys`, `TagWriter.renameToken`.
- **Real-path test:** `ArchiveReaderUITests/TriageJourneyUITests.testTriageWritesKeepEveryOtherTagColourAndByte`
  (step 6c: a case variant typed in ⌘I names the existing spelling and writes nothing); unit:
  `TagWriterTests` (case add/remove/undo/rename on scratch files), `LibrarySortFilterTests.testTagFilterMatchesEveryCaseOfATag`.
- **Runtime evidence:** 2026-10-15 · `f5c31a95` · [`evidence/reader/W40.d8-triage.md`](evidence/reader/W40.d8-triage.md): typing a case variant of an existing subject into the ⌘I sheet showed the warning, with the option at its default.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-10-15 W40.d8 — runtime evidence added; stays `unproven`: the Options toggle was not turned off.
  - 2026-11-06 W40.fix-tags-case-insensitive — promise replaced (owner session reader-1, row 30): the warning and
    its toggle are gone, case variants are one tag; the 2026-10-15 evidence is for the old promise.
  - 2026-11-06 W40.g1-reader-2-ledger — stays `unproven`: in the owner's session 2 (task 5) adding a case variant gave the expected message and the library's spelling ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md)); the filter, cloud, counts, rename and similar-tags halves of the new promise were not tried.
- **Notes:** the inline token editor (R-23) writes an added subject in the library's spelling too, with no note.

### R-28 · Rename a tag across the archive

- **Promise:** Tags ▸ Rename Tag… (menu only) opens a sheet showing how many files the rename affects. It
  applies through a `TagWriter` batch and undoes as one step.
- **Promised in:** `CLAUDE.md` Implementation map (`RenameTagSheet`), §Keyboard map (menu-only);
  `SMOKE_TEST.md` Batch 2 (D1).
- **Reached by:** Tags ▸ Rename Tag… (`ArchiveReaderCommands.swift:105-106`) calls `NavigationModel.beginRenameTag()`
  (`Views/NavigationModel.swift:1229`). The sheet (`Views/NavigationWindowView.swift:57-59`) commits through
  `renameTag` (`:1234`), which loops `TagWriter.renameToken` and pushes one undo batch (`:1264`).
- **Real-path test:** `ArchiveReaderUITests/TriageJourneyUITests.testTriageWritesKeepEveryOtherTagColourAndByte` (step 4); `ArchiveReaderUITests/NavigationUITests.testMatchedIdentityWritesSucceedOnScratchFixture`
  (drives the menu item and the sheet, reads the tag back from disk); `ArchiveReaderTests/TagWriterTests.testConditionalRenameChangesOnlyAStillPresentOldToken`.
- **Runtime evidence:** 2026-10-15 · `f5c31a95` · [`evidence/reader/W40.d8-triage.md`](evidence/reader/W40.d8-triage.md): Tags ▸ Rename Tag… with the tag selected showed "Rename 3 Files", renamed it on exactly those three files (other tags and colours intact), and undid as one step (R-21).
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-10-15 W40.d8 — `works` (both runs).
- **Notes:** it is also in the tag cloud's context menu, so it is not menu-only. With no tag filter, the sheet
  starts on the most-used tag.

### R-29 · Find similar tags and merge them

- **Promise:** Tags ▸ Find Similar Tags… (menu only) groups near-duplicate subjects. You pick the one to keep,
  and Merge runs the archive-wide rename (R-28). The finder only advises and never writes by itself.
- **Promised in:** `CLAUDE.md` Implementation map (`TagSimilarity`, `SimilarTagsSheet`), §Keyboard map;
  `README.md` §What it does (status line).
- **Reached by:** Tags ▸ Find Similar Tags… (`ArchiveReaderCommands.swift:107-108`) presents `SimilarTagsSheet`
  (`Views/NavigationWindowView.swift:61`), which calls `TagSimilarity.clusters`. Merge calls `startMerge`, which
  opens `RenameTagSheet` with the chosen tag.
- **Real-path test:** `ArchiveReaderUITests/TriageJourneyUITests.testTriageWritesKeepEveryOtherTagColourAndByte` (step 6b), through the sheet. For the clustering, `ArchiveReaderTests/TagSimilarityTests.testCaseVariantsCluster`,
  `.testLongTagTypoClusters` and `.testCanonicalIsMaxCountAndClustersSortedByTotalFiles` test the clustering.
- **Runtime evidence:** 2026-10-15 · `f5c31a95` · [`evidence/reader/W40.d8-triage.md`](evidence/reader/W40.d8-triage.md): two case variants on two files formed one cluster; with the kept spelling picked, Merge opened the rename sheet seeded with it and renamed only the variant's file. Opening the finder wrote nothing.
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-10-15 W40.d8 — `works` (both runs).
- **Notes:** a Merge renames one variant, the most-used one that is not kept. A group of N tags needs N−1
  merges. It is also in the tag cloud's context menu.

### R-30 · Flag, kept in the app

- **Promise:** Toggle Flag (⌘⇧F) flags a file. The flag is stored by the app, never in the file. The list shows
  a flag column. (The Reader has no notes of its own: owner, 2026-11-04, "We have an entire Notes program for a
  reason.")
- **Promised in:** `CLAUDE.md` §Keyboard map, Implementation map (`FlagStore`); `SMOKE_TEST.md` step R.
- **Reached by:** ⌘⇧F (`ArchiveReaderCommands.swift:109-110`), the toolbar `ar.toolbar.flag` button, the
  context menu and the ⌘I sheet call `NavigationModel.toggleFlagSelection()` (`Views/NavigationModel.swift`),
  which calls `FlagStore.toggleFlag` (`Search/FlagStore.swift`). The flag column is drawn in
  `Views/AppKitTableView.swift`.
- **Real-path test:** `ArchiveReaderTests/FlagStoreTests.testSetFlagPersists`, `.testGroupToggleFlag`
  (store only).
- **Runtime evidence:** 2026-11-06 · owner session reader-2, task 4 ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md)): ⇧⌘F flagged a file and ⚑ showed at once. The session copy shows no file changed other than by its tags ([`evidence/reader/W40.g1-reader-2-ledger-on-disk.md`](evidence/reader/W40.g1-reader-2-ledger-on-disk.md)), so the flag was not written into the file.
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-11-05 W40.reader-remove-notes — the note field and the store's note half removed (owner session reader-1
    rows 24, 25); the flag is unchanged. The next pack (W40.g1-reader-2) no longer lists the note as a known
    problem. Stays `unproven`.
  - 2026-11-06 W40.g1-reader-2-ledger — `unproven` → `works`: the owner flagged a file and saw ⚑ at once; nothing in the file changed.
- **Notes:** none.

### R-31 · Copy file links

- **Promise:** ⌘⇧C in the list copies a link to each selected file, as a `file://` URL, POSIX path, Markdown
  or HTML (Options), percent-encoded, with 0–5 blank lines between them. A group carries full paths.
- **Promised in:** `CLAUDE.md` §Keyboard map, §Options, §Edge-case rules; `README.md` §What it does;
  `SMOKE_TEST.md` step M.
- **Reached by:** ⌘⇧C, Selection ▸ Copy Link(s) (`ArchiveReaderCommands.swift:75-76`), the toolbar
  `ar.toolbar.copyLinks` button or the context menu. All call `NavigationModel.copyLinks()`
  (`Views/NavigationModel.swift:1366`), which uses `FileLinkFormatter.clipboardString` (`Core/FileLink.swift`).
- **Real-path test:** none through `copyLinks()`. `ArchiveReaderTests/FileLinkTests.testFileURLPercentEncodesEmDashAndSpaces`,
  `.testMarkdownUsesNameAndEncodedURL` and `.testGroupClipboardJoinsWithConfiguredBlankLines` test the
  formatter. Nothing tests the HTML format.
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
- **Notes:** ⌘⇧C is also Document ▸ Copy Cleaned for Prose (R-36). The focused window decides which one runs.

### R-32 · Reveal in Finder and Open in Default App

- **Promise:** ⌘⇧R reveals the selection in Finder. Open in Default App (a menu item with no shortcut) opens
  it in its default app. Neither writes anything.
- **Promised in:** `CLAUDE.md` §Keyboard map; `SMOKE_TEST.md` Batch 2 (C7).
- **Reached by:** ⌘⇧R, Selection ▸ Reveal in Finder (`ArchiveReaderCommands.swift:72-74`), or the context menu
  (`Views/NavigationWindowView.swift:165`) calls `NavigationModel.revealInFinder()` (`Views/NavigationModel.swift:1453`).
  Open in Default App is in the row context menu only (`NavigationWindowView.swift:166`) and calls
  `openInDefaultApp()` (`NavigationModel.swift:1460`).
- **Real-path test:** none.
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
- **Notes:** **Drift.** `CLAUDE.md` lists Open in Default App among the menu-bar items. It has no menu-bar item,
  only the row context menu. It opens every selected file, with no cap.

### R-33 · Select the document run

- **Promise:** Select Document Run (a menu item with no shortcut) extends the selection to the whole
  document: the `Document Start` and the `Continuation` pages after it. When the classification is missing,
  the selection simply stays as it is. The app never groups files by itself.
- **Promised in:** `CLAUDE.md` §Verified Facts (Document segments), §Architecture (Reading model), §Decisions,
  §Keyboard map.
- **Reached by:** Selection ▸ Select Document Run (`ArchiveReaderCommands.swift:82`) or the row context menu
  (`Views/NavigationWindowView.swift:183`) calls `NavigationModel.extendSelectionToDocumentRun()`
  (`Views/NavigationModel.swift:402`), which uses `DocumentRuns.runContaining` (`Core/DocumentRuns.swift:23`).
- **Real-path test:** none through the model. `ArchiveReaderTests/DocumentRunsTests.testRunContainingFromAnyPageInTheRun`,
  `.testUnknownClassificationDegradesToSingleItem` and `.testMarkerBoundaryStopsRun` test the pure helper.
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
- **Notes:** the run follows the path order of the files, not the order shown in the list. With no
  classification, the status line says "No document-run info".

## Reading

### R-34 · Preview sheet

- **Promise:** Space (with the list focused) or ⌘Y opens a quick two-up preview of the image and the OCR text.
  ↑/↓ move through the list, and the list selection follows. ←/→ step through a multi-file selection. ⌘C and
  ⌘⇧C copy, and ⌘↑, ⌘↓ and ⌘0 zoom the focused pane. ⌘O opens the full viewer, and Space or Esc closes the
  sheet. Find is disabled in the preview.
- **Promised in:** `CLAUDE.md` §Keyboard map (Preview sheet); `SMOKE_TEST.md` step L; `SUITE_TODO_DONE.md`
  `W26.previewzoom`, `W26.previewzoom-fu1`.
- **Reached by:** Space (`Views/NavigationWindowView.swift:140`), ⌘Y (`ArchiveReaderCommands.swift:69`), the
  toolbar `ar.toolbar.preview` button or the context menu set `showingPreview`, which presents
  `Views/PreviewSheet.swift` (`NavigationWindowView.swift:86`). The sheet loads through `model.load`
  (`PreviewSheet.swift:34`). Its header buttons carry the arrow, copy and Open shortcuts (`:58-83`). ↑/↓ call
  `NavigationModel.moveSelectionInList` (`Views/NavigationModel.swift:1441`). Find is off through
  `supportsFind: false` (`PreviewSheet.swift:24`).
- **Real-path test:** `ArchiveReaderUITests/ViewerUITests.testPreviewOpensAndDismisses`,
  `.testFitPageCommandReachesThePreviewSheet`, `.testFindCommandsAreDisabledInThePreviewSheetOnly`. None opens
  it with Space or tests browsing, cycling, copy or ⌘O.
- **Runtime evidence:** 2026-11-06 · owner session reader-2, task 3 ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md)): Space on a selected file opened the preview, and the image arrived with the text on real scans ("preview is fast now"; `W40.fix-reader-preview-image-speed`, seen on the owner's pages for the first time).
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-11-06 W40.g1-reader-2-ledger — runtime evidence added; stays `unproven`: browsing, cycling, copy, zoom and ⌘O in the sheet were not tried.
- **Notes:** ↑/↓ replace a multi-file selection with one row. ⌘⇧C is bound three times while the sheet is
  open: the sheet's button, Copy Link(s) and Copy Cleaned. Which one wins has not been checked.

### R-35 · Document window

- **Promise:** ⏎, a double-click or ⌘O opens the selection in a document window. The image is on the left and
  the OCR text on the right, each with its own zoom (⌘↑/⌘↓, ⌘0 to fit). The focused pane has an accent border
  and ⌘⌥←/→ switches it. A draggable splitter starts at ⅔ : ⅓. The split, zoom and window size persist as
  the next default, and ⌥⌘0 resets them. ↑/↓ scroll, and ⌘⇧↑/↓ step through the pages of the opened run.
- **Promised in:** `CLAUDE.md` §Architecture (Document viewer), §Keyboard map; `README.md` §What it does;
  `SMOKE_TEST.md` steps I and J.
- **Reached by:** a double-click (`Views/AppKitTableView.swift:516`) or ⌘O (`ArchiveReaderCommands.swift:66`)
  calls `openSelection()` (`Views/NavigationWindowView.swift:652`), which opens the window and runs
  `model.load` (`Views/DocumentWindowView.swift:44`). Zoom is the Document menu (`ArchiveReaderCommands.swift:147-151`),
  pane focus `:142-144`, page stepping `:137-139`. The splitter is `DocumentWindowView.swift:128-132`. ⌥⌘0 is a
  toolbar button (`:214-217`). The split, zoom and window size are saved at `DocumentWindowView.swift:131`,
  `Views/PDFPaneView.swift:55` and `DocumentWindowView.swift:55`.
- **Real-path test:** `ArchiveReaderUITests/ViewerUITests.testDocumentViewerOpens` (⌘O opens a second window);
  `ArchiveReaderTests/DocumentViewerPagePairTests.testNextWalksPairsBeforeMovingToTheNextFileAndPreviousComesBackToTheLastPair`.
  `ArchiveReaderTests/DocumentPaneInputTests` (arrow panning and clicked-pane focus on real AppKit/PDFKit views,
  `W40.fix-reader-doc-keys-focus`); the VM interaction check is
  `ArchiveReaderUITests/DocumentPaneKeysUITests.testDocumentPaneKeyboardFocusAndPan` (`W40.fix-reader-doc-keys-focus-ui`).
  Nothing tests the splitter, persistence or ⌥⌘0.
- **Runtime evidence:** 2026-11-27 · macOS 27.2 guest · [`evidence/reader/W40.fix-reader-docpanekeys-vm-harness.md`](evidence/reader/W40.fix-reader-docpanekeys-vm-harness.md): `DocumentPaneKeysUITests` both tests, 3 of 3 runs, after the fix that keeps the panes in the accessibility tree when the image is zoomed.
- **Runtime evidence:** 2026-11-26 · `8e327cfb` · [`evidence/reader/W40.h2-recheck.md`](evidence/reader/W40.h2-recheck.md) (W40.h2, see History). Earlier: 2026-11-12 · macOS 27.2 guest, `DocumentPaneKeysUITests` on three generated PDFs (two single
  pages with a text layer, one image + OCR text pair), 3 of 3 runs: a click in the extracted-text pane moves the focus
  border to it and Zoom In grows its text, not the image; a click on the image moves the border back; with the image
  zoomed past fit, ↓ ↑ → ← each pan the page (122 pt down, 126 pt across), ↑ at the top edge stays put, and no arrow
  changes the document. After ⌘⇧↓ the rebuilt image page still takes ↓; the text pane keeps the focus into the
  two-page document (Zoom In zooms its OCR page) and back into extracted text; with the caret in Find, ⌘⇧↓ cycles
  and typing still goes into the field.
- **Runtime evidence:** 2026-11-06 · owner session reader-2, task 3 ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md)): the 12-pair *00114 Young papers.pdf* opened and paged, and the text size changes worked; the arrow keys did nothing in the document view (row 6), and a click in the text pane did not seem to move the focus (row 7).
- **Status:** `works` (the arrow keys and pane focus of rows 6 and 7; the splitter, persistence and ⌥⌘0 are still untested, see Real-path test)
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-11-06 W40.g1-reader-2-ledger — `unproven` → `broken`: with the owner watching, ↑/↓ did not scroll (the owner expects the arrow keys to move the image) and a click did not give the text pane the focus border (rows 6, 7, both A; an A row that contradicts the promise counts, as in notes-1). Fix item `W40.fix-reader-doc-keys-focus` (S3). The View menu's "Show All Tabs" was unclear, and the owner asks for a tiled view of all pages (row 9: `W40.reader-tiled-pages`).
  - 2026-11-12 W40.fix-reader-doc-keys-focus-ui — `broken` → `fixed-pending-recheck`: the fix (`W40.fix-reader-doc-keys-focus`, 2026-11-07) passes `DocumentPaneKeysUITests` in the macOS 27.2 guest; the owner's next Reader session rechecks rows 6 and 7.
  - 2026-11-26 W40.h2 — stays `fixed-pending-recheck`: both `DocumentPaneKeysUITests` fail in the guest at `8e327cfb`
    at `the Original image page is in the window`, before any key is pressed. The same failure at `d3f04308`, the
    commit where the test passed 3 of 3 on 2026-11-12, shows the guest's accessibility tree changed, not the app;
    the screenshot shows the window drawn with the text pane's focus border after a click.
    `ViewerUITests.testDocumentViewerOpens`, `DocumentPaneInputTests` and `DocumentViewerPagePairTests` pass.
    Filed `W40.fix-reader-docpanekeys-vm-harness`
    ([`evidence/reader/W40.h2-recheck.md`](evidence/reader/W40.h2-recheck.md)).
  - 2026-11-27 W40.fix-reader-docpanekeys-vm-harness — `fixed-pending-recheck` → `works`: the failure was the app (zooming the image
    emptied the window's accessibility tree; fixed in `ReaderPDFView`), not the guest. With that fixed, both
    `DocumentPaneKeysUITests` pass 3 of 3 with the test unchanged. The item text named this item as the one to
    move the row.
- **Notes:** **Drift.**
  - No ⏎ handler was found. Only a double-click and ⌘O open the viewer.
  - ⌥⌘0 resets the split to the saved default, not to ⅔.
  - A drag clamps to 0.15–0.85, but the Options slider to 0.2–0.8. Both write the same key.

### R-36 · Copying text in the viewer

- **Promise:** ⌘C copies verbatim. ⌘⇧C copies cleaned for prose: single line breaks become spaces, a blank
  line stays a paragraph break, and hyphenated line splits are rejoined. Both work in whichever pane holds the
  selection. The three cleaning rules are Options toggles.
- **Promised in:** `CLAUDE.md` §Architecture (Intelligent copy), §Keyboard map, §Options; `README.md` §What it
  does; `SMOKE_TEST.md` step K.
- **Reached by:** Document ▸ Copy, ⌘C (`ArchiveReaderCommands.swift:158`), calls
  `DocumentViewerModel.copyPlainSelection`. Document ▸ Copy Cleaned for Prose, ⌘⇧C (`:160`), calls
  `copySelection`, which reads `AppSettings.copyOptions` and runs `CopyTextCleaner.clean` (`Core/CopyTextCleaner.swift`).
- **Real-path test:** `ArchiveReaderTests/DocumentCopyTextPaneTests` (8, the text pane's selection through ⌘C and
  ⌥⌘C, one live selection, a render guard; `W40.fix-reader-copy-text-pane`).
  `ArchiveReaderTests/CopyTextCleanerTests.testSingleNewlinesBecomeSpaces`,
  `.testBlankLineIsParagraphBreak` and `.testDeHyphenationJoinsSplitWord` test the cleaner. The VM interaction
  check is `ArchiveReaderUITests/CopyTextPaneUITests` (`W40.fix-reader-copy-text-pane-ui`).
- **Runtime evidence:** 2026-11-26 · `8e327cfb` · [`evidence/reader/W40.h2-recheck.md`](evidence/reader/W40.h2-recheck.md) (W40.h2, see History). Earlier: 2026-11-12 · macOS 27.2 guest, `CopyTextPaneUITests` on a generated one-page PDF: a word
  double-clicked in the text pane enables Edit ▸ Copy and ⌘C / ⇧⌘C give it; a word double-clicked on the image page
  clears the text pane's highlight and moves the focus border, and both copies give the image's word; Select All in
  the text pane copies `alpha wel-\nfare bravo` plain and `alpha welfare bravo` cleaned.
- **Runtime evidence:** 2026-11-06 · owner session reader-2, task 3 ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md)): Copy Cleaned for Prose from the image page kept the paragraph breaks on real OCR (`W40.fix-reader-prose-paragraphs`, seen on the owner's pages for the first time). Edit ▸ Copy was greyed (row 10), and no copy command took the selection in the text pane (row 11).
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-11-06 owner session reader-2 — `unproven` → `broken` (recorded by W40.g1-reader-2-ledger): rows 10, 11 (B) — Edit ▸ Copy greyed, and every copy took the image page, never the text pane's selection; with both panes selected it was unclear which one a copy takes (row 12). Fix item `W40.fix-reader-copy-text-pane` (S2).
  - 2026-11-06 W40.fix-reader-copy-text-pane — `broken` → `fixed-pending-recheck` (recorded by W40.g1-reader-2-ledger; the fix did not edit this row): a one-page PDF's text pane is now a read-only AppKit text view, so ⌘C, ⌥⌘C and the services take its selection, and a selection in one pane clears the other. `DocumentCopyTextPaneTests`; the VM check waits on `W40.vm-macos27-reader`.
  - 2026-11-26 W40.h2 — `fixed-pending-recheck` → `works`: `CopyTextPaneUITests` passes in the guest, and
    `DocumentCopyTextPaneTests` and `CopyTextCleanerTests` (including each rule switched off) on the host. The
    Options toggles themselves are shown only through `AppSettings.copyOptions` in the cleaner calls, not by a
    click ([`evidence/reader/W40.h2-recheck.md`](evidence/reader/W40.h2-recheck.md)).
- **Notes:** the code tries the text pane first, then the image pane. If both panes hold a selection, the text
  pane wins.

### R-37 · Find in the open documents

- **Promise:** ⌘F opens a find bar. Every match is highlighted, and ⌘G/⇧⌘G go to the next and previous match.
  The search wraps around and shows "N of M" across all the open documents.
- **Promised in:** `CLAUDE.md` §Architecture, §Keyboard map, §Decisions; `README.md` §What it does;
  `SMOKE_TEST.md` step K.
- **Reached by:** ⌘F (`ArchiveReaderCommands.swift:166`) shows the find bar (`Views/DocumentWindowView.swift:150`).
  ⌘G and ⇧⌘G (`:168`, `:170`) call `DocumentViewerModel.findNext` and `findPrevious`. Highlighting is
  `PDFPaneController.applyFind` (`Views/PDFPaneView.swift:116`). Wrapping and the count come from
  `FindNavigator` (`Core/DocumentFind.swift`).
- **Real-path test:** `ArchiveReaderTests/DocumentViewerPagePairTests.testFindWalksMatchesAcrossPairsAndDocumentsInReadingOrder`,
  `.testFindNavigatesToAMatchOnALaterPairsTextPage`; `ArchiveReaderTests/DocumentFindTests.testNextAdvancesThroughEveryMatchThenWraps`.
  Nothing tests the bar, the "N of M" text or the highlighting.
- **Runtime evidence:** 2026-11-06 · owner session reader-2, task 3 ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md)): in the 12-pair *00114 Young papers.pdf*, ⌘F on a word found on several pages lit each hit on both the image and the text page, and Find Next moved both ("Find in both pages works well"). Find across several open documents was not tried.
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-11-06 W40.g1-reader-2-ledger — `unproven` → `works`: the owner saw find highlight and step through a multi-page document.
- **Notes:** the search runs on Return or ⌘G, not while typing, and matching ignores case.

### R-38 · Unusual files degrade instead of crashing

- **Promise:** a file that is not a 2-page PDF degrades without crashing: a 1-page PDF, a merged PDF of more
  than 2 pages, a corrupt or encrypted PDF, or a tagged non-PDF image. The viewer shows one pane or a
  "no OCR page" state. A merged PDF displays and searches every page (`W23.m2`).
- **Promised in:** `CLAUDE.md` §Verified Facts (PDF structure), §Edge-case rules, §Architecture; `SPEC/tag-format.md`;
  `SUITE_TODO_DONE.md` `W23.m2`.
- **Reached by:** opening such a file. `DocumentViewerModel.loadCurrent` handles each case.
  `Views/DocumentWindowView.swift:82-100` draws the no-text state. `DocumentPagePairs` steps through a merged PDF.
- **Real-path test:** `ArchiveReaderUITests/ViewerUITests.testNoTextLayerPDFShowsBanner`, `.testNonPDFImageDegrades`,
  `.testNonPDFImageRendersInPreviewAndViewer`; `ArchiveReaderTests/DocumentViewerPagePairTests.testInterleavedDocumentExposesEveryPagePair`,
  `.testTrailingScanWithNoOCRPageIsStillReachable`. Nothing tests a corrupt or encrypted PDF.
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
- **Notes:** no code checks whether a PDF is locked or encrypted (`S-005`).

### R-39 · Non-standard PDF detection

- **Promise:** a PDF is flagged only when it cannot be read or has no text. Its page count is never treated as
  a defect.
- **Promised in:** `CLAUDE.md` §Edge-case rules; `README.md` §What it does (status line).
- **Reached by:** computed during indexing. `Search/ContentIndexer.swift:268-277` produces a `formatFlags`
  value (`Search/ContentIndex.swift:287`) through `PDFFormatStatus.classify`
  (`packages/ArchiveCore/Sources/ArchiveCore/PDF/PDFFormatStatus.swift:20`). It shows as the ⚠︎ column
  (`Views/AppKitTableView.swift:305`), the "need attention" filter (`Views/NavigationWindowView.swift:411`) and
  a row in the health popover (R-40).
- **Real-path test:** `ArchiveCoreTests/PDFFormatStatusTests.testReadableNoTextIsNoTextLayer`,
  `.testNeedsAttentionIsEverythingButStandard`; `ArchiveReaderTests/ContentIndexTests.testFormatFlagsAndNeedsAttentionCount`
  (feeds rows into the index directly; the extraction step is not exercised).
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.

### R-40 · Library health popover

- **Promise:** the stethoscope button opens a popover with library counts: total, no date, no quality,
  box/folder markers, Date Uncertain, and files tagged both Read and Unread.
- **Promised in:** `SMOKE_TEST.md` step V (historical wording, Priority).
- **Reached by:** the status-bar `ar.status.health` button (`Views/NavigationWindowView.swift:636`) opens
  `DataQualityView` (`:703`), fed by `NavigationModel.dataQuality` (`Views/NavigationModel.swift:1334`).
- **Real-path test:** none.
- **Runtime evidence:** the cost only. [`evidence/reader/W40.d7-at-size.md`](evidence/reader/W40.d7-at-size.md): `dataQuality`, recomputed on every access, takes 30 ms over
  115,999 rows and 4 ms over the sample (`-O`). The popover was not opened.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-10-15 W40.d7 — popover data cost measured at 116k rows (30 ms). Status unchanged: the popover itself was not driven.
  - 2026-11-06 W40.g1-reader-2-ledger — stays `unproven` (no real-path test): in the owner's session 2 (task 1) the popover "works well" ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md)), but its counts did not update live while the index built (row 1, A: `W40.fix-reader-health-live`), and a file's ⚠︎ does not say what is wrong or how to fix it (row 2, A: `W40.fix-reader-health-issue-detail`).
- **Notes:** no current guide describes the popover. Its only record is the SMOKE_TEST step. It also has a
  Non-standard PDFs row.

## Settings, links and safety

### R-41 · Options panel

- **Promise:** ⌘, in either window opens Options with these settings: link format; 0–5 blank lines between
  links; the three copy-cleaning toggles; the viewer's default split (0.2–0.8); the default read-state filter;
  ANY for subject filters; list text size (10–20 pt); and the case-duplicate warning.
- **Promised in:** `CLAUDE.md` §Options, §Architecture; `README.md` §What it does; `SMOKE_TEST.md` step T.
- **Reached by:** ⌘, through the `Settings { OptionsView() }` scene (`ArchiveReaderApp.swift`). The controls are
  in `Views/OptionsView.swift` (`:24`, `:27`, `:32-34`, `:39`, `:43`, `:49`, `:54`, `:71`). They are read at
  `Views/NavigationModel.swift:150`, `:359`, `:1358` and `:1369`, by `DocumentViewerModel` for copy, and at
  `Views/NavigationWindowView.swift:131` for the font size.
- **Real-path test:** none.
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
- **Notes:** the panel also has Dates (R-42) and Excluded folders sections, which §Options does not list.

### R-42 · Dates in other calendars

- **Promise:** Options ▸ Dates ▸ "Show dates in other calendars" is off by default. Turned on, the list's
  right-click menu gains "Show Date In ▸" with every calendar. The Date column then shows a day-precision date
  in that calendar, Julian marked "(O.S.)", with the stored ISO day as its tooltip. This changes the display
  only: the choice is kept in the app's settings, and the file and its tags are never touched.
- **Promised in:** `CLAUDE.md` Implementation map (`DisplayCalendarPreferences.swift`); `SUITE_TODO_DONE.md`
  `W24.cal1-reader`, `W24.cal1`.
- **Reached by:** the Options toggle (`Views/OptionsView.swift:59`, key `displayCalendarsEnabled`) and the
  context menu's "Show Date In ▸" (`Views/NavigationWindowView.swift:176-182`, `:197`). The menu shows only
  when `canChooseDisplayCalendar` holds (`Views/NavigationModel.swift:464`). Its action is `setDisplayCalendar`
  (`:466`). The cell text and tooltip are drawn at `Views/AppKitTableView.swift:314-316`. "(O.S.)" comes from
  `Core/DisplayCalendarPreferences.swift:30-35`.
- **Real-path test:** `ArchiveReaderTests/DisplayCalendarReaderTests.testJulianDayIsConvertedAndMarkedOldStyle`,
  `.testChoiceRoundTripsAcrossInstancesAndIsPerArchive`, `.testSwitchIsOffByDefault`. No UITest uses the menu.
- **Runtime evidence:** none.
- **Status:** `unproven`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
- **Notes:** W40.root-marker: container-only display identity enables this menu for a root with no identity file.

### R-43 · Showing the JPEG original

- **Promise:** in the document window, View ▸ Show JPEG Image (⌘⌥J) switches the image pane between the PDF's
  page and the original JPEG from the JPEGS tree. The choice persists per archive and per PDF, and a page link
  records the JPEG it resolved to.
- **Promised in:** `SUITE_TODO_DONE.md` `W24.jpeg1`, `W24.jpeg1a`, `W24.jpeg1b`.
- **Reached by:** View ▸ Show JPEG Image / Show PDF Image, ⌘⌥J (`ArchiveReaderCommands.swift:42-46`). It appears
  only when `doc.hasJPEGPartner`. The command calls `DocumentViewerModel.toggleImageSource`, which saves through
  `DocumentImageSourcePreferences` (`Views/DocumentImageSourcePreferences.swift`). Page links pin the JPEG
  through `jpegRelativePath` (`Core/ArchiveLinkWriter.swift:43`, `:88`, `:156`).
- **Real-path test:** `ArchiveReaderUITests/ViewerUITests.testJPEGImageSwitchIsAvailableAndSticky`;
  `ArchiveReaderTests/DocumentRenderGuardTests.testLinkedJPEGPartnerRendersAndPreferenceRestores`;
  `ArchiveReaderTests/ArchiveLinkWriterTests.testPageLinkCarriesOnlyTheCleanlyResolvedJPEGPartner`.
- **Runtime evidence:** 2026-11-26 · `8e327cfb` · [`evidence/reader/W40.h2-recheck.md`](evidence/reader/W40.h2-recheck.md) (W40.h2, see History). Earlier: The W40.a3 screenshots show the JPEG fixture drawn in the preview and the viewer,
  but they were a suite run (see the header). 2026-11-06 · owner session reader-2, task 3
  ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md)): the toolbar's PDF / JPEG switch offered JPEG on
  *Cambridge/YUNG 2 8 Scans LLMed/00114 Young papers.pdf*, which has no JPEG (row 8). Checked in the session copy
  by this item: `Archival Photos JPEGS/` has no Cambridge `00114` file; four other folders hold a `00114 …` JPEG.
  2026-11-12 · macOS 27.2 guest, `ViewerUITests.testToolbarImageSourceSwitch` (`W40.fix-reader-jpeg-switch-missing-ui`,
  `ONLY_TESTING=ArchiveReaderUITests/ViewerUITests/testToolbarImageSourceSwitch ops/gui/vm-gui-runner.sh reader xcuitest`):
  passed. Screenshots read: on the paired fixture the toolbar shows a live PDF / JPEG capsule with JPEG selected and the
  JPEG drawn; on `IMG_NOTEXT — Fixture.pdf` (no JPEG original) the same place reads a greyed "PDF only" with no capsule
  and no JPEG side, visibly not clickable.
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-11-06 W40.g1-reader-2-ledger — `unproven` → `broken`: the switch is to appear only when the PDF has a JPEG partner (greyed with a tooltip since `W40.fix-reader-jpeg-toolbar`), and the owner saw it offer JPEG on a file with none (row 8, A; contradicts the promise). Fix item `W40.fix-reader-jpeg-switch-missing` (S3).
  - 2026-11-12 W40.fix-reader-jpeg-switch-missing-ui — `broken` → `fixed-pending-recheck`: fix `38a401ce` shipped; the VM UITest passes on macOS 27.2 and the unpaired screenshot shows the greyed "PDF only".
  - 2026-11-26 W40.h2 — `fixed-pending-recheck` → `works`: `ViewerUITests.testJPEGImageSwitchIsAvailableAndSticky` and
    `.testToolbarImageSourceSwitch` pass in the guest (screenshots: the PDF / JPEG capsule on the paired fixture,
    a greyed "PDF only" on the unpaired one);
    `DocumentImageSourceTests.testNumberSharedWithOtherJPEGsIsNotAPartner` (the owner's row-8 names on scratch)
    and the render guard pass on the host
    ([`evidence/reader/W40.h2-recheck.md`](evidence/reader/W40.h2-recheck.md)).
- **Notes:** the preview sheet shows the choice but never saves it.

### R-44 · Durable archive links

- **Promise:** the Reader copies links to a document and to a page. Each carries the archive's saved root
  identifier, so it still resolves after the archive moves. Opening such a link (from Notes, say) reveals the
  file in the Reader and opens the page. A missing file is reported without freezing the app (`W23.m14`).
- **Promised in:** `SUITE_TODO_DONE.md` `W4`, `W23.m4`, `W23.m6`, `W23.m14`, `W24.jpeg1b`; `CLAUDE.md`
  Implementation map (ArchiveCore durable-link types).
- **Reached by:** Selection ▸ Copy Archive Link(s), ⌘⇧L (`ArchiveReaderCommands.swift:78`), calls
  `NavigationModel.copyArchiveLinks` (`Views/NavigationModel.swift:1375`). Document ▸ Copy Archive Link to This
  Page (`ArchiveReaderCommands.swift:154`) calls `DocumentViewerModel.copyArchivePageLink`. The root identifier
  comes from `RootMarker.ensure` (`Core/RootMarkerState.swift:77`). The `archivereader` URL scheme
  (`Info.plist:25-35`) goes through `.onOpenURL` to `Core/DeepLinkRouter.swift:13`, then
  `NavigationModel.revealAndSelect` (`:819`). For a page link it also calls `requestOpenViewer`, which opens the
  window at that page (`Views/DocumentWindowView.swift:47-49`).
- **Real-path test:** `ArchiveReaderTests/DocumentPageLinkTests.testDeepLinkURLReachesTheViewerRequestWithItsPage`,
  `.testCopiedPageLinkRoundTripsToTheSamePage`, `.testRevealOfAnAbsentFileRequestsNothing`;
  `ArchiveReaderUITests/ViewerUITests.testCopyPageLinkIsEnabledInTheDocumentWindow`. No test sends a real
  `archivereader://` URL to the app. `DeepLinkTests` is skipped on the host lane by standing practice.
- **Runtime evidence:** 2026-11-06 · owner session reader-2, task 8 ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md)): an archive link to a file (⇧⌘L) and to a later page of an open document (⌥⌘L), pasted and clicked, each brought the owner back to the right file and page. A missing file and a moved archive were not tried.
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-11-06 W40.g1-reader-2-ledger — `unproven` → `works`: both links resolved with the owner watching. The status line's note on where a link opens is not wanted (row 25: `W40.fix-reader-link-status-line`).
- **Notes:**
  - A document link without a page selects the row but opens no window, as a test asserts.
  - Copy Archive Link(s) refuses until the JPEG-partner scan is ready (`NavigationModel.swift:1388-1393`).
  - `W23.m14`'s fix lives in Notes' `ReaderLinkResolver`. Inside the Reader, a miss is an in-memory scan of
    the list, with no disk work.

### R-45 · The Core Directive holds on every tag write

- **Promise:** only Finder tags change on existing archive files; their bytes and location never do.
  W40.root-marker-auto names one creation exception: choosing a folder creates the root identity file if it
  is absent. Every tag write goes through the one audited writer:
  - It is coordinated and metadata-only.
  - It re-reads the tags first and aborts if they cannot be read, so an unreadable file is never wiped.
  - It matches tokens exactly, as whole strings.
  - It checks the result by re-reading it.
  - It re-checks the file's identity before writing (§6, `W14.2-fu`).
  - The PDF panes cannot edit anything.
- **Promised in:** `CLAUDE.md` Core Directive, Safety Protocol §1–§8 and §13, §Never; `README.md` §Prime
  directive; `SPEC/tag-format.md`; `SUITE_TODO_DONE.md` `W14.2`, `W14.2-fu`, `W26.lint`.
- **Reached by:** every Reader tag write (`NavigationModel.mark`, `applyEdit`, `renameTag`, `applyDelta` and
  `undoLast`, `Views/NavigationModel.swift:1066-1320`) goes through `Core/TagWriter.swift` into
  `CoordinatedTagWriter.write` (`packages/ArchiveCore/Sources/ArchiveCore/Tags/TagWrite.swift:219`). The
  coordinated write is at `:236`, the identity check `:243-250`, the abort on an unreadable read `:262-268`,
  exact matching `:353-355` and the re-read check `:284-299`. The write surface is enforced by
  `ArchiveReader/scripts/lint-write-surface.sh`.
- **Real-path test:** `ArchiveReaderUITests/TriageJourneyUITests.testTriageWritesKeepEveryOtherTagColourAndByte` (every step); `ArchiveReaderUITests/NavigationUITests.testMatchedIdentityWritesSucceedOnScratchFixture`;
  `ArchiveReaderTests/TagWriterTests.testUnreadableFileIsRefusedNotWiped`,
  `.testApplyWithMismatchedIdentityAbortsAndLeavesReplacementUntouched`;
  `ArchiveReaderTests/TriageTests.testMarkReadRemovesOnlyUnreadAndPreservesOtherTags` (checks the bytes are
  unchanged); `ArchiveCoreTests/TagWriterPrimitiveTests.testReplacedFileAbortsAndLeavesReplacementUntouched`.
- **Runtime evidence:** 2026-10-15 · `f5c31a95` · [`evidence/reader/W40.d8-triage.md`](evidence/reader/W40.d8-triage.md): no write changed content, location, another file, an unrelated tag or a colour, on the synthetic fixture or on 76 real-corpus sample files. But every write added `com.apple.quarantine` (`0086;…;ArchiveReader;`) or rewrote an existing one (`0082` → `0086`), an xattr outside "only Finder tags". 2026-10-31 · [`evidence/reader/W40.fix-reader-tag-quarantine.md`](evidence/reader/W40.fix-reader-tag-quarantine.md): with `user-selected.executable` and a held scope, every journey step on the synthetic fixture left every file's quarantine stamp, or its absence, unchanged. 2026-11-06 · owner session reader-2 · [`evidence/reader/W40.g1-reader-2-ledger-on-disk.md`](evidence/reader/W40.g1-reader-2-ledger-on-disk.md): the owner's own triage and tagging on a clone of the 5,039-PDF real sample (tasks 4, 5, 7) changed the Finder tags of 11 files and nothing else. No file's size changed, no changed file's bytes, no other extended attribute on any of the 8,748 files (quarantine and FinderInfo included), and the only file added was the root identity file, the named exception.
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unproven`.
  - 2026-10-15 W40.d8 — `broken`: `W40.fix-reader-tag-quarantine` (S3).
  - 2026-10-16 W40.f1 — still `broken`, a second defect: undo re-tags a file swapped under its path, because the
    §6 check reads `fileResourceIdentifier` through a reused `URL`'s cache and compares it with itself
    (`UndoDurabilityTests.testUndoRefusesAFileSwappedUnderItsPath`,
    [`evidence/reader/W40.f1-undo.md`](evidence/reader/W40.f1-undo.md)). `W40.fix-identity-url-cache` (S1).
  - 2026-10-17 W40.fix-identity-url-cache — the §6 defect fixed, builder is not verifier: `FileIdentity.capture`
    and `TagReading.read` now read through a new `URL` for the same file, and `CoordinatedTagWriter.write` reads
    and writes through it inside its block, so the capture, the writer's pre-read, its writes and its re-read see
    the disk and never the caller's `URL` cache. The Tier-2 review found, and a probe confirmed, that a write
    through a cached URL also wrote cached Finder info back over a hidden flag set since; fixed in the same
    change. `UndoDurabilityTests.testUndoRefusesAFileSwappedUnderItsPath`
    and `.testFileIdentityThroughAReusedURLSeesASwap` pass without their expected failures; six new
    `ArchiveCoreTests/TagWriterPrimitiveTests` (`…ThroughAReusedURL…`, `testReplacedFileAbortsThroughTheSameURLItWasCapturedThrough`,
    `testWriteReadsTheDiskNotTheCallersURLCache`, `testWriteThroughACachedURLKeepsAnExternalHiddenFlag`,
    `testUncachedURLKeepsTheNameBytesAndRefusesAnEmptyPath`), the cache-sensitive five checked to fail on the
    pre-fix code and pass with it. Still `broken` for the quarantine xattr (`W40.fix-reader-tag-quarantine`).
  - 2026-10-31 W40.fix-reader-tag-quarantine — `fixed-pending-recheck`. The App Sandbox stamps any xattr write
    by the app and forbids removing the stamp; `com.apple.security.files.user-selected.executable` stops it
    for writes under a user-selected or bookmark scope, and the Debug fixture root now holds such a scope.
    `TriageJourneyUITests` fails outright on any quarantine change; half the GUI fixture carries a PDFpen stamp.
  - 2026-11-06 W40.g1-reader-2-ledger — `fixed-pending-recheck` → `works`: what the owner's session 2 left on disk, read without writing (runtime evidence above). Every write went through the audited writer: each changed file's ledger lines replay to its tags on disk (R-46). The tag names are now stored with the system's no-colour suffix (`Unread\n0`), the form `.tagNamesKey` writes; names, order and colour label are unchanged.
- **Notes:**
  - The writer-level identity tests above passed only because each handed the writer a new `URL`, while the app
    passes the same `ArchiveFile.url` to the capture and the write. Since `W40.fix-identity-url-cache` the
    primitive reads through a new `URL` itself, and the tests named in its history line pin that. The same
    cache also served the writer's §2 pre-read when the handed-in `URL` had read its tags before (measured:
    the transform saw the old tags after an external change), so that write path is covered by the fix too.
  - The identity is captured when an edit starts (`ArchiveFile.liveIdentity()`), not at discovery. It guards
    the moment between the start of an edit and its write, not a file moved since the list was built.
  - A write that fails its re-read check has already written. It throws without rolling back, which is what §9
    asks ("no blind rollback").
  - W40.root-marker (2026-10-18): the owner chose defer and disclose. Adoption now only reads;
    `.archive-suite-root.json` is created only on explicit archive-link copy and disclosed as the Core
    Directive's named exception. `RootMarkerDisclosureTests` checks chooser/relaunch mtime and listing,
    navigation/page copies, unchanged PDF bytes/tags, read-only and damaged-marker refusal, root switches,
    and marker removal. Original evidence: [`W40.f2-root-marker.md`](evidence/reader/W40.f2-root-marker.md).
  - W40.root-marker-auto (2026-11-06, owner): choosing a folder (`RootFolderStore.setRoot`) now creates the
    marker if absent; reopening at launch still only reads, and an archive-link copy still creates one for a
    root without. `RootMarkerDisclosureTests` checks that a pick adds exactly that one file and leaves PDF
    bytes, tags and mtime unchanged, a re-pick and relaunch never rewrite it, a read-only pick opens degraded
    with nothing written, and an existing or damaged marker is kept byte-for-byte. Notes' Choose Archive
    Folder… does the same (`ReaderRootChooserTests`). Scratch folders only.

### R-46 · Append-only audit ledger of every change

- **Promise:** every tag change is recorded in an append-only ledger of `{path, bookmark, delta, before[],
  after[], timestamp}`. The ledger is the history and the source for undo.
- **Promised in:** `CLAUDE.md` Safety Protocol §12.
- **Reached by:** every Reader tag write. `Core/TagWriter.swift`'s `recorded(_:_:_:)` wraps each of its four
  writes (`apply`, `applyOccurrence` = undo, `setReadState`, `renameToken`) and hands each verified, non-no-op
  result to `Core/AuditLedger.swift`, which appends one JSON line to `audit-ledger.jsonl` in the Reader's
  Application Support directory (container). A write that fails its post-write verification gets a line marked
  `unverified`. `NavigationModel` binds one `group` per action (a bulk mark, edit or rename is one group, as it
  is one undo). `NavigationModel` now reconstructs the latest 100 forward groups per archive from the
  ledger, excluding groups named by later verified `undoes` lines. A synchronized `undoAttempt` consumes
  an entire group before any inverse, including no-op/failed attempts, to prevent unsafe replay.
  Bookmark/device/inode checks and the coordinated writer's fresh identity check guard each inverse.
- **Real-path test:** `ArchiveReaderTests/AuditLedgerTests` (7), `UndoDurabilityTests` (8),
  `LedgerUndoHistoryTests` (10), plus the off-screen VM's
  `NavigationUITests.testLedgerUndoShowsVerifiedResultOnScratchFixture`.
- **Runtime evidence:** builder scratch tests and VM check, 2026-10-18:
  [`evidence/reader/W40.audit-ledger-undo.md`](evidence/reader/W40.audit-ledger-undo.md).
  2026-11-06 · owner session reader-2 · [`evidence/reader/W40.g1-reader-2-ledger-on-disk.md`](evidence/reader/W40.g1-reader-2-ledger-on-disk.md):
  the owner's ledger, read from inside the app's container by a read-only test, has 54 lines for the session
  copy. Replaying them from the sample's tags gives exactly the tags on disk for all 11 changed files, each line's
  `before` matching the last line's `after`; undo and redo lines name the group they reverse; every line carries a
  bookmark and file number; none is `unverified`. ⌘Z straight after a quit and relaunch undid the change from
  before the quit (task 7).
- **Status:** `works`
- **History:**
  - 2026-10-12 W40.b1 — row written, `unreachable` (a promise with no implementation).
  - 2026-10-16 W40.f1 — memory-only undo demonstrated (`UndoDurabilityTests.testTheUndoHistoryDoesNotSurviveARelaunch`,
    [`evidence/reader/W40.f1-undo.md`](evidence/reader/W40.f1-undo.md)); still `unreachable`. Build or withdraw
    is the owner's call, asked in the Daemon Report; the work it decides is `W40.audit-ledger`.
  - 2026-10-17 W40.audit-ledger — the ledger built (owner, 2026-10-16: build it, and durable undo);
    `fixed-pending-recheck`. Durable undo from it waits on `W40.fix-identity-url-cache` → `W40.audit-ledger-undo`.
  - 2026-10-18 W40.audit-ledger-undo — durable undo wired; the original relaunch assertion is reversed
    because the owner requested undo to outlive quit. Scratch evidence and limitations:
    [`evidence/reader/W40.audit-ledger-undo.md`](evidence/reader/W40.audit-ledger-undo.md).
  - 2026-11-06 W40.g1-reader-2-ledger — `fixed-pending-recheck` → `works`, both recording and durable undo: the
    owner's ledger matches the owner's session on disk line for line, and undo outlived a quit with the owner
    watching (runtime evidence above).
- **Notes:** the on-disk ledger remains unbounded; ordinary forward lines are not fsynced. Interrupted
  undo attempts consume the group; only members whose failure is known and not an identity refusal are
  re-recorded for a retry (`W40.fix-reader-undo-partial`). No schema migration: no production
  app output needs migration.

### R-47 · Two same-facet date tags are flagged as ambiguous

- **Promise:** a file with two tags of the same date facet (two Years, two Months, two `Sent With` values) is
  read by a deterministic rule and flagged as ambiguous, so the user can see it needs review.
- **Promised in:** `CLAUDE.md` §Edge cases ("Multiple same-facet date tags … deterministic rule + flag
  ambiguous"); `SPEC/tag-format.md` facet table and its paragraph on two tokens for one date facet.
- **Reached by:** `DocumentTags.dateAmbiguities` / `dateIsAmbiguous` (`packages/ArchiveCore/Sources/ArchiveCore/Tags/DocumentTags.swift`)
  name each facet (Year, Month, Day, Decade, Sent With) whose last-wins rule set a tag aside. The Reader's Date
  cell shows a warning mark whose tooltip and accessibility label name the set-aside tag
  (`Views/AppKitTableView.swift`); the ⌘I sheet says the same above the date editors (`Views/TagEditorView.swift`,
  `ar.tagEditor.dateAmbiguity`); the filter bar's "N ambiguous date(s)" toggle (`ar.filter.ambiguousDates`,
  `LibraryFilter.ambiguousDatesOnly`) lists every such file and saves with a smart folder.
- **Real-path test:** `ArchiveReaderUITests/NavigationUITests.testTwoYearTagsAreFlaggedAndTheFilterFindsThem`
  (fixture `00006`, tagged `1983` and `1984`); unit: `ArchiveCoreTests/DateAmbiguityTests`,
  `LibrarySortFilterTests`, `SavedSearchTests` (a filter saved before the field still decodes).
- **Runtime evidence:** the VM run of 2026-10-31 passed (28 s): the toggle reads "1 ambiguous date", the
  filter lists only `00006`, its Date cell reads `1984 ⚠` with "Two Year tags: 1984 is used, 1983 was set
  aside.", and the ⌘I sheet shows that notice. Screenshots:
  `verification/evidence/reader/W40.fix-reader-date-ambiguity-filtered-row.jpg`, `…-sheet.jpg`.
- **Status:** `works`
- **History:**
  - 2026-10-16 W40.e5 — row written, `unreachable` (found by the dead-code scan).
  - 2026-10-16 walkthrough — owner: show the flag; the promise stays.
  - 2026-10-31 W40.fix-reader-date-ambiguity — `works`, on the VM run above.
- **Notes:** the last-wins rule is unchanged; the flag only names what it set aside. A Year beside a Decade is
  not ambiguous (a Year supersedes a Decade), nor is a set-aside token that only repeats the kept one.

### R-48 · The Appearance setting

- **Promise:** Options offers Appearance: System (the default, following macOS), Light or Dark. A choice changes
  every open window at once, with a sheet or panel open, and every custom colour follows it; it is back before the
  first window on the next launch. The UI-test argument `-ArchiveUITestAppearance` still wins over it.
- **Promised in:** `SUITE_TODO.md` `W48.appearance-reader` (owner, 2026-10-29).
- **Reached by:** the Picker at the top of `Views/OptionsView.swift`, `@AppStorage(AppAppearance.defaultsKey)`
  (`archiveAppearance`, the key all three apps share); `AppAppearance.follow()` (`Core/AppAppearance+AppKit.swift`,
  the AppKit half ArchiveCore may not hold) in `ArchiveReaderApp.init` applies it to `NSApp.appearance` at launch and
  on every defaults change, unless the UI-test argument forced a mode. The Reader's one custom colour,
  `ReaderColors.warningInk`, is a dynamic `NSColor(name:dynamicProvider:)`, and the PDF pane's background is
  `windowBackgroundColor`; nothing is resolved once, so nothing needed redrawing per appearance.
- **Real-path test:** `ArchiveReaderTests/ReaderAppearanceSettingTests` (stored value and default, the UI-test reset,
  `apply`, the live follow the app's init starts, `warningInk` in each appearance) and
  `ArchiveCoreTests/AppAppearanceTests` (unit). `ArchiveReaderUITests/AppearanceSettingUITests` (VM: Light and Dark
  live in the navigation window, the Save Search sheet, Options and an open document viewer; System back; restored
  after a relaunch; the argument wins). `AccessibilityAuditUITests` and `VisualReviewUITests` gain `…BySetting` variants that force the
  mode through the setting (`LayoutGuard.dark/lightSettingArguments`).
- **Runtime evidence:** [`evidence/reader/W48.appearance-verify.md`](evidence/reader/W48.appearance-verify.md) (VM, `57596365`). 2026-11-06 · owner session reader-2, task 7 ([`sessions/reader-2-returned.md`](sessions/reader-2-returned.md)): on the owner's Mac (macOS 27.2), switching Options ▸ Appearance between Light and Dark, the title bar behind "Archive Reader" was one even background in both (`W40.fix-reader-titlebar-gradient`, never seen on macOS 27 before; the VM then ran 26.2).
- **Status:** `works`
- **History:**
  - 2026-10-31 W48.appearance-reader — row written, `unproven`. The builder's VM runs:
    [`evidence/reader/W48.appearance-reader.md`](evidence/reader/W48.appearance-reader.md).
  - 2026-11-04 W48.appearance-verify — re-checked at HEAD in the VM by a session that did not build it: every promise holds, Light and Dark, by setting, with System seen under a Light and a Dark guest; the uncovered sheet, the viewer, the relaunch and the argument; audits and both tours pass. The check made two test fixes on the way (the tour's row click, the covered sheet). `works`: [`evidence/reader/W48.appearance-verify.md`](evidence/reader/W48.appearance-verify.md).

---

## Never-executed code (W40.e4)

`W40.e4` ran the Reader's unit and UI tests in the VM with code coverage, plus ArchiveCore's unit tests, and listed
every Reader function no run executed: **139 of 2,092** (1,061 of 22,658 executable lines). Each group below is
a question for this ledger, not a status change: **dead** (no caller: delete it?), **unreachable** (callers, but
no path a user takes: wire it or drop it?), **untested** (a user reaches it, no test does: which test should?).
Function lists, callers and the full question for each group:
[`evidence/reader/W40.e4-never-reached.md`](evidence/reader/W40.e4-never-reached.md) (`.tsv` beside it); the
run table: [`evidence/core/W40.e4-coverage.md`](evidence/core/W40.e4-coverage.md).

Caveat: 11 UI tests failed in the coverage run (AccessibilityAudit ×4, Container ×2, DocumentPaneKeys ×2,
Rotation ×2, Navigation ×1). Four Container functions are listed only because their tests failed early; rerun
those green before acting on the Container rows. The Reader journeys (`processed`, `rehearsal`) are not in the union.

| Group | Class | Rows |
|---|---|---|
| Catalogue-backed library: edits, columns, filters (20 functions) | untested | no row: none of the catalogue edit paths has one |
| Container Inspector editing; Container Levels sheet; container warnings in Library health | untested | no row; R-40 |
| Item fields for a selection, live sidecar refresh | untested | no row |
| Zotero export and Add to Zotero | untested | no row |
| Row right-click menu: all 16 action trampolines | untested | R-19, R-30, R-31, R-32, R-33, R-42 |
| Reveal in Finder / Open in Default App / reveal shown image | untested | R-32, R-43 |
| Improve OCR errors and receipt reload; Tags menu with a document window in front | untested | no row; R-35 |
| Inspector Read/Unread and Toggle flag; Next/Previous Unread; Select Document Run | untested | R-22, R-30, R-20, R-33 |
| Tag cloud "Select files"; subject token field and ⌘L; Sort menu and secondary sort | untested | R-18, R-08, R-06 |
| List cells (quality pop-up press, Read-cell drag); choosing the archive folder; Excluded folders ▸ Add | untested | R-24, R-25, R-01, R-41 |
| Advanced Search folder rule and date validation; year-range date popover | untested | no row (R-16 mentions Advanced Search) |
| Document window splitter and swipe; HTML Copy Link; archive link while the JPEG index scans | untested | R-35, R-31, R-44 |
| FSEvents full rescan merged into pending paths; content index SQLite errors | untested | R-03, R-12 |
| Ten production functions with no caller (`AuditLedger.lastError`, both `snippets(expression:…)`, `NavigationModel.groupSummary`, …) | dead | no row |
| DEBUG test seams for the at-size lane | dead (test-only) | R-11 |
| `ViewerSwitchProbe` (DEBUG perf probe, `-ARSwitchProbe`) | unreachable | no row |
| AppKit/Swift conformance stubs never invoked | unreachable | no row |

Four features in the code have no row here: catalogue-backed editing, Zotero export, item fields, and Advanced
Search with its date popover. Whether a guide promises each (a row) or none does (a doc gap) is a `W40.b5` question.
