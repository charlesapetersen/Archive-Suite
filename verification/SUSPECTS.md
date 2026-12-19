# Suspects — suspected bugs not yet reproduced

Format, statuses and rules: [`README.md`](README.md) §*SUSPECTS.md*. A suspect becomes a `W40.fix-<slug>` item
only once a failing test or a scripted run on scratch data reproduces it (phase rule 5).

<!-- First entry is S-001. Append new suspects below, newest at the bottom. -->

### S-001 · Reader ⌘Z may undo a tag change while the user is undoing typing

- **Raised:** 2026-10-12 · W40.b1 · code reading while writing ledger row `R-21`.
- **Suspected behaviour:** Tags ▸ Undo Tag Change is bound to ⌘Z for the whole navigation window
  (`ArchiveReader/macOS/Sources/ArchiveReader/ArchiveReaderCommands.swift:112-114`) and is enabled whenever
  `undoDepth > 0`. If the menu item takes ⌘Z before a focused text field (filter, OCR search, the inline tag
  field) does, a user who means to undo some typing instead re-writes Finder tags on the last-edited files. The
  write is a real tag write to an archive file. This is an irreversible-path suspect: worth a journey's time
  before anything cosmetic.
- **Where:** `ArchiveReaderCommands.swift:112`; `Views/NavigationModel.swift:1096` `undoLast`; ledger `R-21`.
- **Would confirm it:** on the VM, with the scratch fixture: mark one file Read, click in the name-filter field,
  type "abc", press ⌘Z, then read that file's tags back from disk. Confirmed if it is `Unread` again or the
  status line says "Undid".
- **Would clear it:** the same run leaves the file `Read` and only removes the typed text.
- **Status:** `cleared` — fixed by `W40.fix-reader-undo-focus`, [`evidence/reader/W40.fix-reader-undo-focus.md`](evidence/reader/W40.fix-reader-undo-focus.md)
- **History:**
  - 2026-10-12 W40.b1 — raised.
  - 2026-11-04 owner session reader-1 — reproduced by hand on a session copy of the sample ([`sessions/reader-1-returned.md`](sessions/reader-1-returned.md) row 32): typing in the file-name filter, then ⌘Z, undid the last tag change and left the typing. Filed as `W40.fix-reader-undo-focus` (S2, Tier-2).
  - 2026-11-05 W40.fix-reader-undo-focus — fixed: a bare ⌘Z with an editable text view focused now undoes the typing and never reaches Undo Tag Change. The VM run above leaves the file's tags unchanged and removes the typed text; with the fix switched off the same run re-wrote the tags.

### S-002 · Reader's viewer, preview or thumbnails may download a cloud placeholder

- **Raised:** 2026-10-12 · W40.b1 · code reading while writing ledger row `R-04`.
- **Suspected behaviour:** the "never materialised" promise is enforced on the indexing and scan paths
  (`withDatalessMaterializationDisabled`) and on the link thumbnail. No such guard was seen on
  `DocumentViewerModel.load`, `PreviewSheet` or other thumbnail paths. If a user opens a dataless row, PDFKit may
  download the whole file. The cost is bandwidth and disk, not data loss.
- **Where:** `Views/DocumentViewerModel.swift` `loadCurrent`; `Views/PreviewSheet.swift`; ledger `R-04`.
- **Would confirm it:** on a real cloud-only PDF outside the corpus, `SF_DATALESS` clears after selection
  prefetch or opening the PDF, before the user approves a download.
- **Would clear it:** the file stays cloud-only through those paths and downloads when the user chooses
  **Download and Show**, as required by owner call 30 (2026-11-21).
- **Status:** `cleared` — fixed by `W49.fix-reader-dataless-prefetch`.
  [Original reproduction](evidence/reader/W49.reader-s002-dataless-viewer.md) ·
  [Independent reproduction and fix regression](evidence/reader/W49.reader-s002-reproduce-check.md)
- **History:**
  - 2026-10-12 W40.b1 — raised.
  - 2026-11-20 W49.notes-s007-reproduce (no test of the Reader) — the route for this check exists now. The owner's OneDrive holds dataless PDFs, and a bare `PDFDocument(url:)` on one downloads it, while the thread guard keeps it dataless ([`evidence/notes/W49.notes-s007-dataless-preview.md`](evidence/notes/W49.notes-s007-dataless-preview.md)). An engine session must set the process materialization policy back to on first: it inherits off.
  - 2026-11-20 W49.reader-s002-reproduce (Opus 5.5) — reproduced on the same OneDrive placeholder as S-007, and
    wider than raised. `loadDocument` (viewer and preview) opens it bare; the open downloaded the whole 6.2 MB file
    (2.5 s). Worse, the shipped `PreviewImagePrefetcher`, compiled into a probe and called as a list selection change
    calls it, downloaded it (1.6 s) to draw a bitmap: **selecting the row is enough**, preview shown or not, and the
    rows either side and the document window's neighbours are drawn too. Its `FileStamp` reads `SF_DATALESS`; nothing
    checks it. The neighbour open holds (`NeighbourCache.start` skips a dataless file, its comment saying that would
    download unasked), so the prefetcher's download is not deliberate; whether an explicit open may download is asked
    in the Daemon Report. `performFind` over a multi-file selection opens bare as well. Evicted after each run.
  - 2026-11-21 W49.reader-s002-reproduce-check (Codex gpt-6.2-sol) — the shipped selection prefetch
    and viewer model each cleared `SF_DATALESS` on a 6.2 MB non-corpus OneDrive PDF. The guarded control
    left it cloud-only, and it was evicted after both downloads. Owner call 30 requires **Download and Show**
    for an explicit open and prohibits downloads during selection, thumbnail rendering and neighbor prefetch.

### S-003 · A dead Reader content index still shows "No matches" in the list

- **Raised:** 2026-10-12 · W40.b1 · code reading while writing ledger row `R-12`.
- **Suspected behaviour:** with the index unavailable, an OCR query empties the list and shows the generic
  "No matches" overlay. The amber status-bar line names the failure, but
  the main area still reads as an answer. `W23.m9` promised a dead index is never answered as "no matches".
- **Where:** `NavigationWindowView.tableOverlay` and the `ar.status.indexFailure` status label; ledger `R-12`.
- **Would confirm it:** the corrupt-index VM fixture (`ContentIndexFailureUITests`): type an OCR query and take a
  screenshot of the list area. Confirmed if it says "No matches" while the failure line shows.
- **Would clear it:** the overlay says the index is unavailable, or no overlay is drawn while the failure line
  shows.
- **Status:** `cleared` — fixed by `W49.fix-reader-dead-index-overlay` (S3). Regressions:
  `DeadIndexEmptyListSuspectTests` and `ContentIndexFailureUITests`.
  [Opus 5.5 model reproduction](evidence/reader/W49.reader-s003-dead-index.md) and
  [Codex gpt-6.2-sol VM reproduction](evidence/reader/W49.reader-s003-reproduce-check.md).
- **History:**
  - 2026-10-12 W40.b1 — raised.
  - 2026-11-20 W49.reader-s003-reproduce (Opus 5.5) — reproduced on the model, scratch data. With the indexer on a
    1 KiB garbage index file, an OCR query records `.unavailable` (the amber line) and `searchRanked` returns an empty
    path set, not nil, so `ftsPaths = []`, the list empties, and `LibraryEmptyState.forPhase` gives `.filteredOut`:
    the "No matches" overlay, its sentence "The OCR search “smith” hides every file." and a Clear Text button.
    Nothing on that path reads `indexFailure`. Not deliberate: `openForQuery`'s comment names exactly this outcome
    as what W23.m9 prevents; the overlay's sentence came later (`W40.fix-reader-filter-bar`). The check is an
    `XCTExpectFailure`. Pixels not captured; the view's switch has no other input.
  - 2026-11-21 W49.reader-s003-reproduce-check (Codex gpt-6.2-sol) — typed “California” in the
    real window on the generated VM fixture. The list went from 12 rows to zero and showed “No matches”
    and “The OCR search ‘California’ hides every file.” while the status bar reported the failure.

### S-004 · Reader view state from another root may restore everything except the folder prefix

- **Raised:** 2026-10-12 · W40.b1 · code reading while writing ledger row `R-17`.
- **Suspected behaviour:** `restoreViewState` guards only the folder prefix against a different root
  (`Views/NavigationModel.swift:620-627`). `sanitizedPathPrefix` passes the prefix through when
  `rootStore.discoveredPathPrefix` is nil (`:642`), and restore runs in `init` (`:152`), possibly before that
  value is known. A prefix saved under an old root could then hide every row in the new one, and the list would
  read as empty. Recoverable (Clear fixes it), so S3 at most.
- **Where:** `NavigationModel.swift:152`, `:613-645`; ledger `R-17`.
- **Would confirm it:** a unit test: persist view state with a `pathPrefix` under root A, build a new
  `NavigationModel` on root B with the same defaults domain, and assert on `filter.pathPrefix` and the displayed
  count.
- **Would clear it:** the prefix is dropped (or `discoveredPathPrefix` is set before restore) and root B lists its
  files.
- **Status:** `cleared` — not reproduced; tests `ViewStateRootChangeTests` (ArchiveReaderTests)
- **History:**
  - 2026-10-12 W40.b1 — raised.
  - 2026-11-20 owner walkthrough (call 24) — reproduce attempt queued as `W49.reader-s004-reproduce`.
  - 2026-11-20 W49.reader-s004-reproduce — cleared with the test the entry asks for, on the real bookmark path (the
    fixture pin turns view-state restore off, so it could not show the defect): root A is granted, scoped to its
    "Box 1" and its view state saved; root B is granted in the same defaults domain and a new `NavigationModel` is
    built. `RootFolderStore.init` resolves the bookmark synchronously (`resolveSaved`), and `rootStore` is assigned
    before `restoreViewState()` runs, so `discoveredPathPrefix` is already B's: the prefix is dropped, the rest of
    the view state is kept, and B lists its file. A control test keeps the scope under its own root. The only time
    the prefix passes through is a launch where the bookmark does not resolve (no root, so no list); a later pick
    goes through `chooseRoot`, which clears `filter.pathPrefix`.

### S-005 · The Reader does not recognise an encrypted PDF

- **Raised:** 2026-10-12 · W40.b1 · code reading while writing ledger rows `R-38`, `R-39`.
- **Suspected behaviour:** no Reader or ArchiveCore code checks `PDFDocument.isLocked` or `isEncrypted`.
  `PDFFormatStatus`'s own comment counts an encrypted PDF as unreadable. If PDFKit opens a locked file with no
  readable text, the indexer probably flags it as no-text rather than unreadable, and the viewer shows an empty
  pane or "has no pages" instead of saying it is encrypted. Cosmetic or misleading, not data loss.
- **Where:** `Views/DocumentViewerModel.swift` `loadCurrent`; `Search/ContentIndexer.swift:268-277`;
  `packages/ArchiveCore/Sources/ArchiveCore/PDF/PDFFormatStatus.swift`; ledger `R-38`, `R-39`.
- **Would confirm it:** make a password-protected PDF in a scratch directory (`CGPDFContext` with
  `kCGPDFContextUserPassword`). Run it through `ContentIndexer`'s row extraction and `DocumentViewerModel.load`,
  and record the format status and the error shown.
- **Would clear it:** the status is `unreadable` and the viewer names the problem.
- **Status:** `cleared` — fixed by `W49.fix-reader-encrypted-pdf`. Regressions:
  `ArchiveReaderTests/EncryptedPDFSuspectTests`. [Scratch reproduction](evidence/reader/W49.reader-s005-reproduce-check.md).
- **History:**
  - 2026-10-12 W40.b1 — raised.
  - 2026-11-20 owner walkthrough (call 24) — reproduce attempt queued as `W49.reader-s005-reproduce`.
  - 2026-11-20 W49.reader-s005-reproduce (Opus 5.5) — the code still reads as the entry says: nothing in the Reader
    checks `isLocked`/`isEncrypted`, and `loadDocument` sets `loadError` only for a nil document or zero pages. A
    two-page text PDF written on scratch with `kCGPDFContextUserPassword` was run through the real pipeline.
    **Indexer: holds.** `PDFHeaderParser.extract` (ArchiveCore `ExtractedContent.swift`) already returns nil for a
    locked document, so a real `ContentIndexer` pass stores the row `.unreadable` ("Unreadable"; it does not say
    why). **Viewer: reproduced.** `DocumentViewerModel.load` gets a locked `PDFDocument` with its real page count
    (2) and no readable text: `loadError` is nil and `formatNote` says "No OCR text layer — this document is
    image-only…", which is wrong for a text PDF behind a password, and nothing mentions a password or encryption.
    Not deliberate: `PDFFormatStatus`'s comment counts an encrypted PDF as unreadable. The viewer check is an
    `XCTExpectFailure`, so the bundle stays green until a fix removes it. Cosmetic or misleading, no data loss.
  - 2026-11-21 W49.reader-s005-reproduce-check (Codex, gpt-6.2-sol, `ba39eeb4`) — a separately
    generated, qpdf-encrypted text PDF loaded locked with two pages, no load error and the image-only
    banner. Its plaintext control showed no banner; PDFKit could read the encrypted copy’s text after
    unlocking it separately. The existing indexer test still marked its locked fixture unreadable.
  - 2026-11-21 W49.fix-reader-encrypted-pdf (Codex, gpt-6.2-sol) — both a direct open and a switch to a
    prepared locked PDF show the password error without the image-only note. Switching back to a readable
    PDF clears the error. The indexer still classifies the locked file as unreadable.

### S-006 · A Notes subject spelled "ArchiveSuite" loses its Finder tag on the note's next save

- **Raised:** 2026-10-12 · W40.b2 · code reading while writing ledger row `N-04`.
- **Suspected behaviour:** the projector strips the retired `ArchiveSuite` stamp whenever it is not in `desired`
  (`retiredTokens.subtracting(desired)`, `Core/NotesTagProjector.swift:46`, `:131-132`). The subject path passes
  every subject as `desired`, so a current subject `ArchiveSuite` survives there. But the facet path, which runs on
  *every* `mutateItem` save including a body autosave, passes only `facetProjectionTokens` (Quality, date facets,
  and Q- or date-looking subjects) as `desired` (`Core/NotesModel.swift:1015-1022`). So the next save of a note whose
  subject is `ArchiveSuite` removes that tag from the note's `.md`, while the front-matter subject stays. The Finder
  mirror then disagrees with YAML until the subject is re-saved, and the next body save strips it again. The
  existing tests (`NotesTagProjectorSafetyTests.subjectLiterallyArchiveSuiteCollision`,
  `NotesTagProjectorTests.archiveSuiteSubjectCollisionNoDup`) call `project` with the full subject set and never
  reach the facet path. Severity guess S4. The tag write is on the note's own file, not the corpus, and is
  recoverable, but it is the Finder-tag write path.
- **Where:** `ArchiveNotes/macOS/Sources/ArchiveNotes/Core/NotesTagProjector.swift:46`, `:131-132`;
  `Core/NotesModel.swift:1007-1022` (`projectFacetTags`), `:1266` (`mutateItem`); ledger `N-04`.
- **Would confirm it:** a unit test in `ArchiveNotesTests` on a scratch store (the `QualityWriteTests` Env shape):
  1. Create a note.
  2. `await model.setTags(["ArchiveSuite"], to: id)`.
  3. Assert that `TagReading.read(mdURL).tagNames` contains `ArchiveSuite`.
  4. `await model.setBody("edited", for: id)`.
  5. Read the tags again.

  Confirmed if `ArchiveSuite` is gone while `store.load(id).tags` still holds it.
- **Would clear it:** the tag is still present after the body save.
- **Status:** `cleared` — fixed by `W49.notes-s006-fix`; test
  `QualityWriteTests.archiveSuiteSubjectSurvivesBodySave` (ArchiveNotesTests) passes without `withKnownIssue`
- **History:**
  - 2026-10-12 W40.b2 — raised.
  - 2026-11-20 owner walkthrough (call 27) — reproduce attempt queued as `W49.notes-s006-reproduce`.
  - 2026-11-20 W49.notes-s006-reproduce — reproduced with the unit test above on a scratch store, and worse than
    suspected: the tag is already missing straight after `setTags(["ArchiveSuite"])`, before any body save, because
    `mutateItem` runs the facet reconciliation after the subject projection in the same save. The front-matter
    subject stays `ArchiveSuite` throughout, so the Finder mirror never carries it. The test's Finder checks are
    wrapped in `withKnownIssue` until `W49.notes-s006-fix` lands; the fix removes the wrapper.
  - 2026-11-20 W49.notes-s006-fix — cleared: the facet path's `desired` keeps a current `ArchiveSuite` subject. The
    test now passes plainly, and also checks that removing the subject removes the tag. Notes unit bundle: 1244 passed.

### S-007 · Notes' source-block preview may download a cloud placeholder

- **Raised:** 2026-10-12 · W40.b2 · code reading while writing ledger row `N-03`.
- **Suspected behaviour:** `W9.b4` promises that Notes never materialises dataless corpus files. The chip
  thumbnail path is guarded: `PDFThumbnailer.renderPage` runs inside `CorpusWalker.withDatalessMaterializationDisabled`.
  The preview popover is not. `ReaderPreviewPopover.showPDF` calls `PDFDocument(url:)` directly
  (`Views/ReaderPreviewPopover.swift:224-225`). So clicking a source block whose target is a cloud placeholder may
  download the whole file. The cost is bandwidth and disk, not data loss. Severity guess S4, not on an
  irreversible path. This is the Notes counterpart of `S-002` (Reader viewer).
- **Where:** `ArchiveNotes/macOS/Sources/ArchiveNotes/Views/ReaderPreviewPopover.swift:224-225`; ledger `N-03`.
- **Would confirm it:** the same constraint as `S-002`, since a dataless file is hard to make here. Either:
  - create a scratch file-provider placeholder (`SF_DATALESS`), open it through the popover's resolve-then-show
    path, and check that the flag is still set afterwards; or
  - decide that opening a preview is an explicit request to download, and record that.
- **Would clear it:** the flag is still set after the preview opens, or the owner rules that a preview may
  download.
- **Status:** `cleared` — fixed by `W49.notes-s007-fix`, [`evidence/notes/W49.notes-s007-dataless-preview.md`](evidence/notes/W49.notes-s007-dataless-preview.md)
- **History:**
  - 2026-10-12 W40.b2 — raised.
  - 2026-11-20 owner walkthrough (call 27) — reproduce attempt queued as `W49.notes-s007-reproduce`.
  - 2026-11-20 W49.notes-s007-reproduce — reproduced on a real OneDrive placeholder (a 6.2 MB personal PDF, no corpus file). The popover's bare `PDFDocument(url:)` downloaded the whole file in 1.9 s and cleared `SF_DATALESS`. Inside the thread guard the file stayed dataless and the open returned nil. The file was evicted again afterwards. Engine sessions run with materialization off process-wide, so a probe has to set the process policy back to on to see this. Filed `W49.notes-s007-fix`.
  - 2026-11-20 W49.notes-s007-fix — fixed. The preview stats the file first and opens it inside the thread guard; a placeholder gets a message and a "Download and Show" button. Re-probed on the same OneDrive placeholder: the preview left it dataless (0.00 s), the button downloaded it (2.9 s) and the preview then showed all 54 pages; evicted again afterwards. Cleared.

### S-008 · Notes may not remember a window size changed just before ⌘Q

- **Raised:** 2026-10-12 · W40.b2 · code reading while writing ledger row `N-08`.
- **Suspected behaviour:** the window size is written only from SwiftUI `onDisappear`
  (`Views/NotesBrowserView.swift:72-78`). If `onDisappear` does not run when the app terminates, a resize followed
  by ⌘Q never reaches `NotesAppSettings`. On the next launch `configureWindow` (`:211-228`) then applies the
  *older* saved size, possibly over the frame SwiftUI's own state restoration had restored. Severity guess S4,
  cosmetic.
- **Where:** `Views/NotesBrowserView.swift:72-78`, `:211-228`; `Core/NotesAppSettings.swift:96`; ledger `N-08`.
- **Would confirm it:** in the VM, on a normal (non-UITest-harness) launch, because the harness suppresses size
  persistence:
  1. Resize the Notes window to a distinctive size.
  2. Quit with ⌘Q, without closing the window first.
  3. Relaunch and read the window frame.

  Confirmed if the frame is not the size it was resized to.
- **Would clear it:** the relaunched window has the resized size.
- **Status:** `cleared` — `W49.notes-suspects-small`, VM test `ArchiveNotesUITests/NotesWindowSizeQuitUITests` `testB_ResizeThenQuitKeepsTheSize`
- **History:**
  - 2026-10-12 W40.b2 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.notes-suspects-small` under phase rule 5a.
  - 2026-11-20 W49.notes-suspects-small — cleared. The code is unchanged (the size is still written only from
    `onDisappear`, `Views/NotesBrowserView.swift:155`), but a quit runs it. In the VM (macOS 27.2), with
    `-ANUITestPersistWindowSize YES` (new, DEBUG: saves the size as a normal launch does): the control resized the
    window to 1536×699, closed it, quit, and relaunched at 1536×699; then, with that size saved, the window was
    resized to 1479×612 and quit from Archive Notes ▸ Quit at once, and it relaunched at 1479×612. Two runs, same
    result. Had the quit not saved it, the relaunch would have applied the older 1536×699.

### S-009 · Pasting or dropping an image in raw mode may write an orphan asset and a stray character into the note

- **Raised:** 2026-10-12 · W40.b2 · code reading while writing ledger row `N-15`.
- **Suspected behaviour:** `EditorTextView.paste` and `performDragOperation` call `tryPasteImage` without checking
  raw mode (`Editor/EditorTextView.swift:652-701`). The asset store stays wired in raw mode
  (`Editor/MarkdownEditorView.swift:236-237`). In raw mode the image bytes are written to `assets/pasted-….png`,
  and an `NSTextAttachment` is inserted into a plain-text view (`:750-752`). Raw write-back serialises
  `textView.string` (`Editor/MarkdownEditorView.swift:479-485`), so the note would save a U+FFFC object-replacement
  character instead of `![](assets/…)`. The image vanishes from the note and an orphan file stays in `assets/`. G4
  avoids this by switching to styled mode before it pastes. Severity guess S3. It is on the note-save path: the
  user's paste is silently lost and the saved body gains a junk character.
- **Where:** `ArchiveNotes/macOS/Sources/ArchiveNotes/Editor/EditorTextView.swift:652-701`, `:707-751`;
  `Editor/MarkdownEditorView.swift:236-237`, `:479-485`; ledger `N-15`.
- **Would confirm it:** either of these.
  - **VM:** a variant of `NotesGUITests.testG4_PasteImageWritesAssetAndInlineReference` that clicks
    `an.editor.rawToggle` first, seeds PNG bytes, fires `an.editor.test.pasteImage`, then reads the note's `.md`.
    Confirmed if a new `pasted-*.png` exists while the `.md` has no `](assets/pasted-` reference, or contains
    U+FFFC.
  - **App-hosted unit test:** call `applyRawMode(true, …)` on an `EditorTextView` with a `ScratchAssetStore`, then
    `uiTestPasteImage()`, then inspect `string` and the scratch `assets/`.
- **Would clear it:** the raw-mode paste is declined (no asset written), or it inserts the literal
  `![](assets/…)` text.
- **Status:** `cleared` — fixed by W49.fix-notes-raw-image-paste. [Paste verification](evidence/notes/W49.notes-suspects-text-check.md#s-009-fix-verification). Regression `NotesTextLossSuspectTests.s009RawModeImagePaste`.
- **History:**
  - 2026-10-12 W40.b2 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.notes-suspects-text` under phase rule 5a.
  - 2026-11-20 W49.notes-suspects-text — reproduced. The code is unchanged in substance (`tryPasteImage`, now
    `Editor/EditorTextView.swift:1218`, checks `isEditable` and the asset store, not raw mode; the store stays wired in
    raw mode, `MarkdownEditorView.swift:138`, `:252`). An app-hosted test puts a real `EditorTextView` in raw mode
    (`applyRawMode(true, …)`) with a scratch asset store, seeds PNG bytes and sends `paste(nil)`, the ⌘V action.
    `assets/pasted-….png` is written and the text becomes `"Raw body\n\u{FFFC}"`, which is what raw write-back saves
    (`currentSerialization` returns `textView.string`). No comment or document promises an image paste in raw mode;
    G4 switches to styled mode first. Not run in the VM: the second session may confirm it there with the G4 variant
    above.
  - 2026-11-21 W49.notes-suspects-text-check (Codex, gpt-6.2-sol, `7252c39b`) — The off-screen VM raw-toggle and G4 paste path wrote a byte-identical PNG to the item. Its saved Markdown held one U+FFFC and no reference to the PNG. This check exercised paste.

### S-010 · Removing several sole-instance notes from a folder at once asks about only the last one

- **Raised:** 2026-10-12 · W40.b2 · code reading while writing ledger row `N-28` (also `N-30`).
- **Suspected behaviour:** row menu ▸ "Remove N Items from “folder”" runs
  `for id in ids { await nav.removeMembership(id, from: source) }`. Each sole-instance item sets
  `nav.pendingDeletion` and returns without changing anything, so every later sole-instance item overwrites the
  earlier one. Only the last item reaches the confirmation alert. The earlier sole-instance notes stay in the
  folder and nothing says so, while the menu title said they would all be removed. The code comment says it
  "confirms one at a time", but nothing queues the confirmations. Severity guess S3. Nothing is lost: the bug
  deletes less than asked, not more. It does sit next to an irreversible path (confirm → Trash), so check that
  the item named in the alert is the one that gets trashed.
- **Where:** `ArchiveNotes/macOS/Sources/ArchiveNotes/Views/NotesContextMenu.swift:135-139`;
  `Core/NotesNavigationModel.swift:304-320` (`removeMembership`, `pendingDeletion` assignment at `:316`). Ledger
  `N-28`, `N-30`.
- **Would confirm it:** a unit test in `ArchiveNotesTests` on a scratch store: make folder F holding sole-instance
  notes A and B and replicant C (also in G). Run the menu's exact loop over `[A, B, C]`. Expect, if real:
  `nav.pendingDeletion?.itemId == B`, A still a member of F with no pending prompt, and C removed from F. Then
  `confirmPendingDeletion()` trashes only B and A stays. A VM UITest version: select two sole-instance rows in a
  folder, right-click ▸ Remove 2 Items, confirm, and assert one note dir still exists with its F membership.
- **Would clear it:** the loop produces a confirmation for each sole-instance item, one after another, or one
  batched confirmation naming both. After confirming, neither A nor B is still filed in F without having been
  asked about.
- **Status:** `cleared` — W49.fix-notes-multi-remove. Scratch regressions: `NotesSmallSuspectTests.s010MultiRemove` and `NotesE2NoteLifecycleTests.testS010_MultiRemoveAsksAboutBothNotes`. [Original reproduction](evidence/notes/W49.notes-suspects-small-check.md).
- **History:**
  - 2026-10-12 W40.b2 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.notes-suspects-small` under phase rule 5a.
  - 2026-11-20 W49.notes-suspects-small — reproduced. The code is unchanged in substance (the row menu's loop is now
    `Views/NotesContextMenu.swift:140`, `pendingDeletion` assigned in `NotesNavigationModel.removeMembership`, `:580`).
    On a scratch store, notes A and B filed only in F and C in F and G, scoped to F: the real row menu's
    "Remove 3 Items from “F”" item fired. C left F quietly and one alert was pending, for A or B (the selection is a
    set, so which one varies). Confirming it trashed the note it named, and only that one; the other stayed filed in
    F with no alert. Nothing was deleted beyond what was confirmed. The menu comment says "confirms one at a time",
    which promises more than happens, so this is not intended behaviour.
  - 2026-11-21 W49.notes-suspects-small-check (Codex, gpt-6.2-sol, `b0539267`) — The VM alert named one of two selected sole-instance notes. Confirming moved precisely that note into the fixture Trash. The other stayed in Reading with no second prompt.
  - 2026-11-21 W49.fix-notes-multi-remove — The VM row menu produced two named prompts. Confirming the first
    moved its note to the library Trash. Escape on the second kept its note in Reading. The scratch unit
    regression also checks that confirming a newly replicated note only unlinks it from the source folder.

### S-011 · Row-menu "New from Template" skips the template-body flush and failed-save guard

- **Raised:** 2026-10-12 · W40.b2 · code reading while writing ledger row `N-29`.
- **Suspected behaviour:** the toolbar route (`NotesBrowserView.newItem(from:)`) first awaits
  `flushRegistry.flushAll()`, and refuses when `model.hasFailedTemplateBodySave(templateId)`. The item-row
  menu's New from Template calls `model.newItem(…, from: templateId)` directly with neither step. The
  templates manager lists both kinds, so the other window can have that template's body editor open. A body
  edit still inside the debounce (~400 ms editor plus 600 ms autosave) is then missing from the new note. If
  the body's last save failed, the note is made from the stale on-disk body, which the toolbar route
  deliberately refuses to do. Severity guess S4. No data loss: the template draft stays in its editor, and the
  new note is just incomplete.
- **Where:** `ArchiveNotes/macOS/Sources/ArchiveNotes/Views/NotesContextMenu.swift:52-63` vs
  `Views/NotesBrowserView.swift:196-205`; `Editor/NoteBodyEditorModel.swift:55` (`saveDebounce`). Ledger `N-29`, `N-11`.
- **Would confirm it:** a VM UITest. Open the Extracts window, enter Templates and select a *note* template T.
  Type a unique marker into its body. Within 0.5 s, right-click a row in the Notes window ▸ New from Template ▸ T.
  Read the new note's `.md` and assert the marker is missing. Or, without timing: in a unit test, put T into
  `failedTemplateBodySaves` (via the existing failed-save seam in `NotesModelTemplateTests.failedTemplateBodySaveCanRetry`),
  call the row-menu closure's `model.newItem`, and assert that a note is created.
- **Would clear it:** the row-menu path flushes and refuses the same way the toolbar path does, or the new note
  holds the marker.
- **Status:** `cleared` — fixed by W49.fix-notes-template-create. Regressions `NotesSmallSuspectTests.s011RowMenuSkipsFlush` and `s011RowMenuSkipsFailedSaveGuard`. [Original reproduction](evidence/notes/W49.notes-suspects-small-check.md#s-011--the-row-command-creates-from-the-saved-template-body).
- **History:**
  - 2026-10-12 W40.b2 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.notes-suspects-small` under phase rule 5a.
  - 2026-11-20 W49.notes-suspects-small — reproduced, both halves. The toolbar's route is now
    `NewItemFlow.create` (`ArchiveNotesCommands.swift:166`), whose comment calls it "the one creation path behind
    every New"; the row menu (`Views/NotesContextMenu.swift:56`) still calls `model.newItem` directly. With note
    template T open in a template body editor wired as `TemplateBodyEditorPane` wires it (scratch store): a marker
    typed and still waiting to save is missing from the note the row menu's New from Template ▸ T makes, and
    present in one `NewItemFlow` makes. With T's last body save refused (read-only template folder),
    `NewItemFlow` makes nothing and the row menu makes a note from the stale body.
  - 2026-11-21 W49.notes-suspects-small-check (Codex, gpt-6.2-sol, `b0539267`) — Dispatching the AppKit row command created from the prior saved body both with a flush pending and after a real failed scratch save. Standard New flushed the first draft and refused creation after the failed save.
  - 2026-11-21 W49.fix-notes-template-create — The row command flushes the draft before reading the
    template. A scratch write refusal blocks creation, and restoring write access lets the command
    create a note with the recovered body. The off-screen row submenu check creates a fresh note
    with the named template's title, kind and body.

### S-012 · The tag filter may miss every tag entered in the app unless it is typed with the stored capitals

- **Raised:** 2026-10-12 · W40.b2 · code reading while writing ledger row `N-32`.
- **Suspected behaviour:** tags added in Notes are stored title-cased (`NotesModel.setTags`/add-tag call
  `NotesTagVocabulary.normalizedSubjects`, `Core/NotesModel.swift:849-866`), so "intel" is saved as "Intel". The
  filter bar's tag field appends the raw trimmed text (`Views/NotesFilterBar.swift:198-203`), and
  `NotesFilter.matches` does an exact set comparison against the stored tags
  (`Models/NotesFilter.swift:98-105`, `ItemSummary.managedTags` = raw `item.tags`, `Index/NoteIndexRow.swift:45`).
  A user who types "intel" would then see an empty list for notes tagged in the app. A smart folder saved from
  that facet would count zero for good. The VM test passes because the fixture writes lower-case tags straight
  into front matter (`ArchiveNotes/scripts/make-notes-fixture.sh:159,183`), which the app itself never does.
  Recoverable (retype with capitals), not on an irreversible path. S3: the list reads as an answer.
- **Where:** `Views/NotesFilterBar.swift:198`; `Models/NotesFilter.swift:98`; ledger `N-32`, `N-33`.
- **Would confirm it:** a unit test in `NotesNavigationModelTests`. Create a note, add tag "intel" through
  `NotesModel` (the path the inspector uses), set `nav.filter.tags = ["intel"]` the way `addPendingTag` does, and
  assert that `nav.displayed` contains the note. Confirmed if it is empty.
- **Would clear it:** the note is displayed, i.e. the filter or the stored tag is normalised somewhere this
  reading missed.
- **Status:** `cleared` — fixed by W49.fix-notes-tag-filter-case. Regression `NotesSmallSuspectTests.s012TagFilterCase`. [Original reproduction](evidence/notes/W49.notes-suspects-small-check.md#s-012--an-exact-lowercase-tag-can-hide-a-note-with-that-tag).
- **History:**
  - 2026-10-12 W40.b2 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.notes-suspects-small` under phase rule 5a.
  - 2026-11-20 W49.notes-suspects-small — reproduced, narrower than raised. Since the suspect was written the
    filter bar's field became `NoteTagChipsField` over `SubjectEntryField` with `fillsInAnyCase`, so a prefix
    ("inte") fills in "Intel" and Return adds the stored spelling. A tag typed in full in another case gets no
    completion (`TagEntry.completions` leaves out a case-insensitive exact match, and `filledInIndex` fills in
    nothing for one), so Return adds "intel" as typed (`NoteTagChipsField.add` only trims) and
    `NotesFilter.matches` compares exactly (`Models/NotesFilter.swift:101`). On a scratch store a note given
    "intel" through `NotesModel.addTag` is stored "Intel" and the list filtered by "intel" is empty. The comment
    there says "the filter bar supplies canonical tokens", which it does not for this case. Advanced Search
    lower-cases both sides (`NotesAdvancedSearch.swift:242`), so it finds the note.
  - 2026-11-21 W49.notes-suspects-small-check (Codex, gpt-6.2-sol, `b0539267`) — The VM confirmed the exact-input path. The filter chip `fieldwork` hid the note tagged `Fieldwork` on disk. After clearing, the chip `Fieldwork` found it. The complete token was pasted and submitted with Return.
  - 2026-11-21 W49.fix-notes-tag-filter-case — The filter bar now compares full tags without regard to
    capitalization, like the saved rules. The scratch regression submits `intel` against `Intel`,
    excludes `Intelligence`, and applies the saved smart folder with the same result.

### S-013 · An `archivenotes://` link may be dropped when the Notes window is closed

- **Raised:** 2026-10-12 · W40.b2 · code reading while writing ledger row `N-46`.
- **Suspected behaviour:** `.onOpenURL` and both forwarding `onReceive`s are attached only to the Notes window's
  content (`ArchiveNotesApp.swift:46-59`). The Extracts window has none (`:71-80`). If the user has closed the
  Notes window, a link clicked in Scrivener or Reader depends on SwiftUI opening that `Window` scene to deliver
  the URL. If SwiftUI instead routes the event to the open Extracts window, or delivers it to no view, nothing
  happens. If the window opens late, the link may wait in `pendingOpen` until the next index change. The promise
  says the link opens its window if closed. `testG15_OpenRequestOpensTheClosedFeaturingWindow` covers only the
  in-app open request, and `NotesE2LinkTests` sends its URL with the Notes window open. No data is at risk. S3.
- **Where:** `ArchiveNotesApp.swift:36-59`, `:71-80`; ledger `N-46`.
- **Would confirm it:** in a VM UITest based on `NotesE2LinkTests.testE2_CopyLinkRoundTripSelectsTheLinkedNote`,
  copy a note's link, close the "Archive Notes" window (Extracts left open), then call `openInRunningApp(url)`.
  Confirmed if within 15 s the Notes window does not exist or its editor does not show the linked note. Run it a
  second time with both windows closed.
- **Would clear it:** in both runs the Notes window opens with the linked note loaded.
- **Status:** `cleared` — `W40.d10`, [`evidence/notes/W40.d10-integrations.md`](evidence/notes/W40.d10-integrations.md)
- **History:**
  - 2026-10-12 W40.b2 — raised.
  - 2026-10-15 W40.d10 — cleared: `IntegrationJourneyUITests.testD10_4_CopyLinkOpenedByTheOS` handed the copied link to the OS (no app named) with every window closed and again with only Extracts open; both times the Notes window opened on the linked note. 2 of 2 VM runs.

### S-014 · A recorded archive root that is no longer at its path reports "Source file not found"

- **Raised:** 2026-10-12 · W40.b2 · code reading while writing ledger row `N-37`.
- **Suspected behaviour:** `ReaderRootStore` keeps the root URL it resolved at launch or grant
  (`Links/ReaderRootStore.swift:294-305`, `:258`). If the archive folder is moved or renamed while Notes runs, or
  its volume is ejected, `root(for:)` still returns the old path. That holds if `startAccessingSecurityScopedResource`
  succeeds on a missing path, which is not checked. Then `resolveExact` misses, the basename search finds the root
  path wholly absent (`rootIsWhollyAbsent`, `Links/ReaderLinkResolver.swift:144`, `:351-361`) and returns
  `.exhausted`, and the popover says "Source file not found in the archive." with no "Choose Archive Folder…"
  button (`Views/ReaderPreviewPopover.swift:124`). The promise is that an unavailable root asks for access rather
  than calling the source missing. The code comment calls this the W8-S9 contract, so this may be design that
  the promise sources contradict. Misleading only, not on an irreversible path. S3.
- **Where:** `Links/ReaderLinkResolver.swift:202-236`, `:351-361`; `Links/ReaderRootStore.swift:186-197`; ledger `N-37`.
- **Would confirm it:** a unit test in `ReaderLinkScanTests` style. Grant a scratch root with a marker through
  `ReaderRootStore.grantRoot`, rename the root directory, then `await resolver.resolve(rootGUID:relativePath:)`
  for a file that was in it. Confirmed if the result is `.notFound`. Repeat the check with a relaunch-style fresh
  `ReaderRootStore` on the same defaults, which should give `.needsRootGrant` or `.resolved` through bookmark
  tracking.
- **Would clear it:** the in-session case yields `.needsRootGrant` or `.searchIncomplete`, or the owner rules that
  "not found" is correct for a vanished root and `W40.b5` corrects the promise.
- **Status:** `cleared` — fixed by W49.fix-notes-moved-root. Regression `NotesSmallSuspectTests.s014MovedRoot`. [Original reproduction](evidence/notes/W49.notes-suspects-small-check.md#s-014--the-source-still-exists-after-an-archive-folder-rename).
- **History:**
  - 2026-10-12 W40.b2 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.notes-suspects-small` under phase rule 5a.
  - 2026-11-20 W49.notes-suspects-small — reproduced, and asked rather than queued (rule 5a(3)). The code is
    unchanged (`ReaderRootStore.root(for:)` returns the active scope's URL; the basename scan's
    `rootIsWhollyAbsent` branch returns `.exhausted`, `Links/ReaderLinkResolver.swift:352-360`). A scratch root
    granted with its marker, a link into it resolved once, the folder renamed: the same resolver then answers
    `.notFound` ("Source file not found in the archive."). A fresh `ReaderRootStore`, as after a relaunch,
    resolves the link at the moved folder through its bookmark. The comment beside the branch, and the accepted
    `KNOWN_ISSUES.md` bullet from W23.m14, call "a stale root reports the file missing" the shipped W8-S9 rule, so
    whether the in-session answer should ask for the folder instead is the owner's call.
  - 2026-11-20 owner walkthrough of 13:42 (call 29) — option (a): when the root was moved or renamed in session,
    Notes asks for the folder (Choose Archive Folder) or says the search could not finish; it never says the file is
    gone. The fix follows the independent check `W49.notes-suspects-small-check`.
  - 2026-11-21 W49.notes-suspects-small-check (Codex, gpt-6.2-sol, `b0539267`) — The production chooser and resolver with isolated scratch bookmarks returned `.notFound` after an in-session rename, even with the old preview scope released. A fresh root store located the original file at the new path. Reopening the same source preview in the VM displayed “Source file not found in the archive.”
  - 2026-11-21 W49.fix-notes-moved-root — The focused VM test granted a scratch archive, previewed
    `sample.pdf`, renamed the archive and reopened the same source. The preview said the search did not
    finish. The unit regression also resolved the PDF through the bookmark with a fresh root store.

### S-015 · The list's `[`, `]` and `\` keys may fire inside the inline tag editor, and `\` would mark a file Read

- **Raised:** 2026-10-14 · W40.d8 · journey observation plus code reading.
- **Suspected behaviour:** while typing in a row's inline tag editor, `]`/`[` move the selection and `\` runs Mark
  Read & Advance, which writes the Read tag to the selected file. A tag write from a key typed into a text field
  is on an irreversible path. The same handler block's Space key was reproduced firing there (`W40.fix-reader-inline-keys`).
- **Where:** `ArchiveReader/macOS/Sources/ArchiveReader/Views/NavigationWindowView.swift:149-157` (the
  `.onKeyPress` cluster on the `AppKitTableView`, beside the Space handler at `:140`); ledger `R-20`, `R-23`.
- **Would confirm it:** in `TriageJourneyUITests`, focus a row's tag editor with the row already selected, type
  `]`, and check the selection moved. W40.d8 tried it once from an unselected row and the editor never took
  focus, so that run proves nothing either way.
- **Would clear it:** the editor keeps focus and the `]` lands in the field. Fixing
  `W40.fix-reader-inline-keys` should clear it at the same time, because it is the same handler path.
- **Status:** `cleared` — `W40.fix-reader-inline-keys`, [`evidence/reader/W40.fix-reader-inline-keys.md`](evidence/reader/W40.fix-reader-inline-keys.md)
- **History:**
  - 2026-10-14 W40.d8 — raised.
  - 2026-10-31 W40.fix-reader-inline-keys — cleared: with the fix, `]`, `[` and `\` typed into the focused inline editor of a selected row landed in the field; the selection did not move and nothing was written (VM, `TriageJourneyUITests` step 2a). The run before the fix was not repeated with these keys, so whether they fired there is not known; the guard now covers them.

### S-016 · Clicking a column header in the Notes list may not sort it

- **Raised:** 2026-10-16 · W40.e5 · Periphery reported the sort callback unused; confirmed by reading the code.
- **Suspected behaviour:** `tableView(_:sortDescriptorsDidChange:)` is an `NSTableViewDataSource` callback, but
  Notes implements it on `Coordinator` (`ArchiveNotes/macOS/Sources/ArchiveNotes/Views/NotesTableView.swift:389`),
  which is only the table's delegate, and the method is not `@objc`. The data source is
  `NotesTableDataSource` (`:522`, a `NSTableViewDiffableDataSource`), which does not implement or forward it. The
  columns do set `sortDescriptorPrototype` (`:101`), so a header click moves the sort arrow while the model's
  order stays as it was. Reader had the same defect and fixed it with `SortableDiffableDataSource`
  (`ArchiveReader/macOS/Sources/ArchiveReader/Views/AppKitTableView.swift:581-591`). Secondary sort, from the
  header menu, is a separate path and is not affected.
- **Where:** `Views/NotesTableView.swift:389-396`; ledger `N-09` (whose *Reached by* names this callback).
- **Would confirm it:** on the VM with the rehearsal store, click the Title header and read the row order; or a
  unit test that sets `tableView.sortDescriptors` on the live table and checks `NotesNavigationModel`'s sort.
  Confirmed if the order does not change.
- **Would clear it:** the rows reorder by title.
- **Status:** `cleared` — fixed by W49.fix-notes-header-sort. Regression `NotesSmallSuspectTests.s016HeaderSort`. [Original reproduction](evidence/notes/W49.notes-suspects-small-check.md#s-016--title-column-clicks-change-the-arrow-and-leave-the-rows-in-place).
- **History:**
  - 2026-10-16 W40.e5 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.notes-suspects-small` under phase rule 5a.
  - 2026-11-20 W49.notes-suspects-small — reproduced. The code is unchanged (the callback is now
    `Views/NotesTableView.swift:531`, on `Coordinator`, the delegate; `NotesTableDataSource`, `:799`, does not
    answer it). The real `NotesTableView` hosted over two scratch notes, and the Title column's own sort prototype
    set as the table's sort descriptors (what a header click does): the header takes the Title sort, the model's
    sort and the row order stay by date, and the data source does not respond to
    `tableView(_:sortDescriptorsDidChange:)`. Called by hand, the coordinator's handler sorts by title.
  - 2026-11-21 W49.notes-suspects-small-check (Codex, gpt-6.2-sol, `b0539267`) — Two actual Title header clicks flipped the sort arrow in the VM. The three fixture notes kept the same row order.
  - 2026-11-21 W49.fix-notes-header-sort — After wiring the data-source callback, the two clicks reordered the
    three fixture notes by Title ascending and then descending in the focused VM regression.

### S-017 · A pre-OCRed Processor run drops the operator's per-document segmentation review

- **Raised:** 2026-10-16 · W40.e5 · Periphery reported the parameter unused; confirmed by reading the code.
- **Suspected behaviour:** `performPreOCRedProcessing` takes `reviewDocumentSegmentation`
  (`ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/OCRProcessor+OCR.swift:92`) but never uses it, and passes
  a literal `reviewDocumentSegmentation: false` to `performCollectionSegmentation` (`:246`). Its callers, a fresh run
  and a resume from PendingRun (`OCR/OCRProcessor+Pipeline.swift:1866`, `:2931`), pass the operator's persisted
  choice. So on a pre-OCRed input the "review document segmentation" step would be skipped even when it is on.
  It may be deliberate (pre-OCRed input has no images), but nothing says so. Git history traces it to the
  de-nest refactor or earlier.
- **Where:** `OCR/OCRProcessor+OCR.swift:81-92`, `:246`.
- **Would confirm it:** a headless driver run of a pre-OCRed scratch input with collection segmentation and
  document-segmentation review on. Confirmed if no review is requested.
- **Would clear it:** the review is requested, or a design note shows pre-OCRed runs are meant to skip it (then it
  is a doc and signature fix, not a bug).
- **Status:** `cleared` — `W49.proc-suspects-filing`, `ArchiveProcessor/scripts/repro-suspects-filing.sh` `s017-preocred`
- **History:**
  - 2026-10-16 W40.e5 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-suspects-filing` under phase rule 5a.
  - 2026-11-20 W49.proc-suspects-filing — cleared. The parameter is still dead (`OCR/OCRProcessor+OCR.swift:98`) and
    `false` is still passed on (`:254`), but the pre-OCRed path raises the per-page review and the box/folder
    confirmation itself (`:184-189`), under the same condition as the image path. A real Process Files run on six
    scratch text-layer PDFs (Pre-OCRed, Automatic, Collection ID and Review document segmentation on, the stand-in
    gateway) raised the whole-run document review, the box/folder confirmation and the final review. The literal
    `false` matches the image path (`OCR/OCRProcessor+Pipeline.swift:3621`); that the setting does nothing on any fresh
    run is S-046.

### S-018 · The Processor tells the user it paces to the subscription window, but OCR does not

- **Raised:** 2026-10-16 · W40.e5 · Periphery reported `LocalAgentClient.lastUsageWindowResetAt` written and never
  read.
- **Suspected behaviour:** on a CLI rate limit the app says "The app paces to your subscription window and
  retries" (`ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/LocalAgentClient.swift:329`), and
  `ArchiveProcessor/CLAUDE.md` (lines 90 and 473) promises "usage-window pacing" for the local-agent OCR path. The
  parsed reset time is stored in `lastUsageWindowResetAt` (`:54`, written at `:239`), whose comment says the OCR
  loop consumes it in `W13.cli-4`, but nothing reads it. Only segmentation (`Segmentation/WindowTransports.swift:285`)
  uses the parsed reset.
- **Where:** `OCR/LocalAgentClient.swift:54`, `:239`, `:329`.
- **Would confirm it:** a headless run of the local-agent OCR path against a stub CLI that reports a rate limit
  with a reset time. Confirmed if the run does not wait for that time before retrying. Kept until then (a
  promised feature, so not deleted); the Processor ledger (`W40.b3`) should carry it as a row.
- **Would clear it:** the run waits for the reset.
- **Status:** `fixed` — W49.proc-fix-s018: the Codex and Gemini message no longer promises pacing. [Independent VM evidence](evidence/processor/W49.proc-suspects-messages-check.md).
- **History:**
  - 2026-10-16 W40.e5 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-suspects-messages` under phase rule 5a.
  - 2026-11-20 W49.proc-suspects-messages — reproduced, narrower than raised. The Claude CLI now waits for the reset
    (W41.app-claude-plan-reading): a stub reporting a limit 45 s ahead was called again at 105 s and the page read. The
    Codex CLI, same stub: one call, the page failed at once with "… The app paces to your subscription window and
    retries." No wait and no retry. The Gemini CLI takes the same branch (code). `lastUsageWindowResetAt` is still never
    read.
  - 2026-11-21 W49.proc-suspects-messages-check (Codex gpt-6.2-sol, baseline `8e89c29b`) — Codex reported a known reset, but the app ended the page after one invocation and said it would pace and retry.
  - 2026-11-24 W49.proc-fix-s018 — fixed by the message: the unverified adapters keep failing the page without waiting (W41.app-claude-plan-reading's design), and now say the page was not read and to retry after the reset. Claude's wait is unchanged.

### S-019 · Typing `-->` after an unclosed Notes block header may drop the lines before it

- **Raised:** 2026-10-20 · W40.e6 · the Tier-2 review of the unclosed-header fix, by code reading.
- **Suspected behaviour:** a degraded block (an unclosed `<!-- block: reader-doc` header, kept as text) is still
  live syntax. If the user types prose and then a line holding `-->` into it and saves, the next read takes
  everything up to that `-->` as the header, and `parseHeader` drops every header line without a colon
  (`ArchiveNotes/macOS/Sources/ArchiveNotes/Store/BlockParser.swift:236`), so the prose lines vanish. The same
  happened before the W40.e6 fix.
- **Where:** `Store/BlockParser.swift` `parseSegment` / `parseHeader`.
- **Would confirm it:** a unit test: decode a note whose body is `<!-- block: reader-doc\n link: x\nSome prose\nA --> B`,
  encode it, decode again, and look for "Some prose" in the blocks' markdown.
- **Would clear it:** "Some prose" survives.
- **Status:** `cleared` — fixed by W49.fix-notes-unclosed-header. [Save and reopen evidence](evidence/notes/W49.notes-suspects-text-check.md#s-019-fix-verification). Regression `NotesTextLossSuspectTests.s019TypedCloserAfterUnclosedHeader`.
- **History:**
  - 2026-10-20 W40.e6 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.notes-suspects-text` under phase rule 5a.
  - 2026-11-20 W49.notes-suspects-text — reproduced through the editor, not only the parser. A scratch note whose
    file ends in the cut-off header `<!-- block: reader-doc\n     link: …a.pdf\n` is loaded from a scratch
    `NoteStore`, rendered into a real `EditorTextView`, and the user's typing is sent at the end (Return, `Some prose`,
    Return, `A --> B`); the editor's text is saved with `saveBody` and loaded again. The file then holds
    `link: …a.pdf\n\nSome prose\ -->` as the header and the block reloads as a `reader-doc` whose text is ` B`:
    `Some prose` is gone (`parseHeader` skips a line with no colon, `Store/BlockParser.swift:287`), and the next save
    writes it off disk. Without the first Return the prose is joined onto the link line (see S-043) and ends up inside
    the `link:` value. No comment calls the dropped lines deliberate.
  - 2026-11-21 W49.notes-suspects-text-check (Codex, gpt-6.2-sol, `7252c39b`) — The styled editor showed the typed prose and the text after the closer. The prose was already missing from the first saved Markdown and remained absent when the note reopened.

### S-020 · An extract built from a degraded Notes block may detach its text from the passage

- **Raised:** 2026-10-20 · W40.e6 · the Tier-2 review of the unclosed-header fix, by code reading.
- **Suspected behaviour:** `ExtractBuilder.flattenedNestedHeaders` (`ArchiveNotes/macOS/Sources/ArchiveNotes/Core/
  ExtractBuilder.swift:207`) keeps an unclosed opener in a passage's text. An extract covering a degraded block is
  then saved as a note-passage header followed by that opener; on reload the note-passage block is empty and the
  text is a separate freeform block with no provenance.
- **Where:** `Core/ExtractBuilder.swift:200-215`.
- **Would confirm it:** a unit test: build an extract from a note holding a degraded block, encode, decode, and
  check that the passage's block still holds the text.
- **Would clear it:** the passage keeps its text and its source.
- **Status:** `cleared` — not reproduced; test `ArchiveNotesTests/NotesTextLossSuspectTests` `s020ExtractOfDegradedBlock`
- **History:**
  - 2026-10-20 W40.e6 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.notes-suspects-text` under phase rule 5a.
  - 2026-11-20 W49.notes-suspects-text — cleared. `flattenedNestedHeaders` no longer exists:
    `W40.fix-notes-block-marker-in-text` replaced it with the header-line escape, so `BlockParser.serialize` writes the
    opener inside a passage as `\<!-- block: reader-doc`, which reads back as text. The user's path, run on a scratch
    store: a note of `Intro line.` and a degraded block with `Quoted prose.`, rendered in a real `EditorTextView`,
    select all, `createExtract(fromSelectionIn:)`, reload. Both blocks of the extract are note-passages with their
    source, and the degraded block's opener and `Quoted prose.` stay inside the second passage.

### S-021 · Android's Drive relay reports a segment signal as sent when the Drive write failed

- **Raised:** 2026-10-21 · W40.i2 · parity comparison, by code reading.
- **Suspected behaviour:** `DriveRelayTransport.segmentComplete` (`ArchiveProcessor/ArchiveCapture/app/src/main/java/
  com/archiveprocessor/capture/net/DriveRelayTransport.kt:88-93`) returns `true` after `upsert`, which swallows every
  exception. If the `<group>.segment.json` write fails, the phone records the segment as acked and never re-sends
  the signal, so the Mac shows no tag card for that segment until Finish force-completes it. iOS returns `false`
  here and retries.
- **Where:** `DriveRelayTransport.kt:33-40`, `:88-93`.
- **Would confirm it:** a test in `DriveRelayTransportTest` whose `MockDrive` answers the segment create with a 500:
  `segmentComplete` returns `true` and no segment object exists.
- **Would clear it:** `segmentComplete` returns `false` in that test.
- **Status:** `fixed` — W49.proc-fix-s021 returns the Drive write result and keeps failed completions queued. [Scratch evidence](evidence/processor/W49.relay-suspects-check.md).
- **History:**
  - 2026-10-21 W40.i2 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.relay-suspects` under phase rule 5a.
  - 2026-11-20 W49.relay-suspects — reproduced. The code still says it. The real `CaptureViewModel` (Robolectric):
    restored segment with its page on the Mac, cloud pairing, End segment, Skip; the real transport against the mock
    Drive answering the segment create with a 500. One create, refused, no retry; no segment object; the group left
    `endedSegments` on disk; a re-pair sent nothing. The comment it rests on is about photos; iOS returns `false`.
  - 2026-11-21 W49.relay-suspects-check (Codex gpt-6.2-sol at `5fa81705`, original Claude Opus 5.5 in `ae75bd87`) — Fresh capture through the Android view model received a valid photo receipt. The first completion create got a 500, the manifest cleared the pending segment, and cloud re-pair made no second create. The success control published the completion.

### S-022 · iOS may write a HEIC photo, or a wrongly rotated one, into a `.jpg` the Mac reads as JPEG

- **Raised:** 2026-10-21 · W40.i2 · parity comparison, by code reading.
- **Suspected behaviour:** `CameraController` (`ArchiveProcessor/ArchiveCaptureiOS/Sources/ArchiveCaptureiOS/Camera/
  CameraController.swift:63-92`) captures with default `AVCapturePhotoSettings()` and sets neither the codec nor the
  connection's orientation. If the default were HEVC, `fileDataRepresentation()` would be HEIC bytes saved as
  `img_*.jpg` and sent as `image/jpeg`. A portrait shot may also carry an orientation the Mac's pipeline does not
  apply.
- **Where:** `Camera/CameraController.swift:63-92`.
- **Would confirm it:** on a simulator with a camera stand-in, or the borrowed phone (`W40.i4`), capture one portrait
  and one landscape page and check the first bytes (`FF D8 FF`) and the EXIF orientation of what reaches the Mac.
- **Would clear it:** both files are JPEG and both read upright on the Mac.
- **Status:** `reproduced` (orientation) · format cleared
- **History:**
  - 2026-10-21 W40.i2 — raised.
  - 2026-10-31 owner session iphone-1, task 6 (`sessions/iphone-1-returned.md`) — format cleared: both files `ffd8ff`.
    Orientation confirmed: both 4032×3024 with no EXIF orientation; the sideways shot filed upside down (rotation
    correction off). Filed as `W40.fix-ios-landscape-orientation`.
  - 2026-11-01 `W40.fix-ios-landscape-orientation` — fixed in code: each shot sets the device's rotation angle on the
    photo connection, so the JPEG carries its EXIF orientation. Re-check on the phone: task 6 of the iPhone pack.
  - 2026-11-13 `W46.capture-companions` — the codec is now set explicitly: each shot asks for JPEG when the output
    offers it, so the format no longer rests on the default.

### S-023 · iOS uploads may be cut off whenever the phone leaves the app

- **Raised:** 2026-10-21 · W40.i2 · parity comparison, by code reading.
- **Suspected behaviour:** the iOS companion requests no background time (`beginBackgroundTask`) and uses a default
  `URLSession`. When the operator switches apps or locks the phone mid-upload, iOS suspends the process and the
  request fails; the 8 s auto-retry resends it on return. Nothing is lost, but uploads stall while the app is away,
  and a Mac waiting on Finish waits with it.
- **Where:** `Capture/CaptureViewModel.swift:416-460`, `Net/MacClient.swift`.
- **Would confirm it:** in the `W40.i3` simulator E2E, background the app during a multi-page upload and record
  whether in-flight requests fail.
- **Would clear it:** the uploads finish while the app is in the background.
- **Status:** `reproduced` (expected behaviour; no fix filed)
- **History:**
  - 2026-10-21 W40.i2 — raised.
  - 2026-10-23 W40.i-sim-ui — narrowed in the simulator: with three unsent pages and the Mac down, the app was sent to
    the background (Home), the Mac restarted, and all three reached the Mac while the app was away (Mac count 3 → 6
    before the app was brought back; five runs, `evidence/capture/W40.i-sim-ui.md`). Switching apps does not stall
    uploads there. Left open for a locked real phone, where iOS suspends harder (`sessions/iphone-1.md` task 7).
  - 2026-10-31 W40.i-usb-build — the iPhone's new cable route (W40.i-usb-*) behaves the same way by design: no
    background mode, so a suspended app's tunnels and relay go defunct; on return from the background the app
    re-creates both listeners and the Mac's 2 s top-up and 20 s idle expiry find them, with the 8 s auto-retry
    re-sending (`ArchiveProcessor/REFERENCE.md` §USB local relay). Same open question, now for both routes; the
    iPhone pack checks recovery after a lock over the cable too.
  - 2026-10-31 owner session iphone-1, task 5 (`sessions/iphone-1-returned.md`) — confirmed on the owner's iPhone over the
    cable: with the phone locked, sending stopped (34 s with no page) and resumed by itself on return; nothing lost.
    The limitation entry in `ArchiveProcessor/KNOWN_ISSUES.md` (cable route) records it.

### S-024 · The key wizard reports a key as validated when the Keychain refused to save it

- **Raised:** 2026-10-21 · W40.b3 · ledger trace, by code reading.
- **Suspected behaviour:** `ProviderKeyWizard.validate()` ignores `KeychainHelper.save`'s result
  (`ArchiveProcessor/macOS/Sources/ArchiveProcessor/Views/ProviderKeyWizard.swift:206`) and sets
  `keyValidated_<account>` (`:207`); `keyStatusChip` trusts that flag without checking a key exists
  (`Views/SettingsView.swift:735-737`). A locked or denying Keychain leaves Settings showing "Validated" over an empty
  key field, and the run then fails for want of a key.
- **Where:** `P-04`; the two lines above.
- **Would confirm it:** drive the wizard where `save` returns false (headless mode already makes it do so,
  `Models/KeychainHelper.swift:30`) and read the chip state.
- **Would clear it:** the chip reads "Save failed" or not-set in that run.
- **Status:** `cleared` — fixed by W49.proc-fix-s024. [Independent VM reproduction](evidence/processor/W49.proc-suspects-messages-check.md).
- **History:**
  - 2026-10-21 W40.b3 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-suspects-messages` under phase rule 5a.
  - 2026-11-20 W49.proc-suspects-messages — reproduced. The code still says it. The wizard's step for a passed check,
    run with `save` refusing (headless), then the key row as it reloads: `save` returned false, the field reloaded empty,
    and the chip was "Validated" (Gemini and OpenAI). The button press itself was not driven. Nothing calls it deliberate.
  - 2026-11-21 W49.proc-suspects-messages-check (Codex gpt-6.2-sol, baseline `8e89c29b`) — The OpenAI wizard passed the synthetic provider check. Returning to Accounts showed Validated beside an empty OpenAI key field.
  - 2026-11-22 W49.proc-fix-s024 — the off-screen regression checks the provider success and save warning in
    the wizard, then checks **Save failed** beside the empty OpenAI field after returning to Accounts.

### S-025 · The gateway's "Fill in OpenAI preset" picks a reasoning model the gateway request cannot drive

- **Raised:** 2026-10-21 · W40.b3 · ledger trace, by code reading.
- **Suspected behaviour:** `applyOpenAIGatewayPreset` looks for the first OpenAI model with `!supportsThinking`
  (`Views/SettingsView.swift:1066`), but every entry in `LLMModel.openaiModels` is `supportsThinking: true`
  (`Models/ProviderModels.swift:351-391`), so it falls back to `gpt-5-nano`, a reasoning model. The gateway sends plain
  `max_tokens` (`OCR/OpenAICompatibleClient.swift:63`), which `CLAUDE.md` §OpenAI-compatible gateway says OpenAI's
  reasoning models reject. Every page of a run set up by the preset would fail.
- **Where:** `P-08`.
- **Would confirm it:** apply the preset and read `gatewayModelID`, then send one page through the no-wire seam and
  check the body; a single live page against OpenAI (under a cent) would show the 400.
- **Would clear it:** the preset describes the selected model accurately and sends the token parameter supported by its endpoint.
- **Status:** `fixed` — W49.proc-fix-s025 (`5a0375d8`) aligned the preset help and request. [Off-screen regression evidence](evidence/processor/W49.proc-suspects-messages-check.md#s-025-fix--openai-preset-help-and-request).
- **History:**
  - 2026-10-21 W40.b3 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-suspects-messages` under phase rule 5a.
  - 2026-11-20 W49.proc-suspects-messages — reproduced up to the wire. The preset now falls back to GPT-5.4 mini, not
    GPT-5 nano (still `supportsThinking: true`). One photo through the preset's gateway: the request to
    api.openai.com named `gpt-5.4-mini` with `max_tokens: 8192` and no `max_completion_tokens`. OpenAI's 400 was not
    observed (no OpenAI key here); it rests on the app's own statement. The preset's comment means a model the request
    works with, so not intended.
  - 2026-11-21 W49.proc-suspects-messages-check (Codex gpt-6.2-sol, baseline `8e89c29b`) — The preset fills GPT-5.4 mini, which supports reasoning, while the help promises a non-reasoning model. Starting a run built a request with the deprecated max_tokens field. Live OpenAI acceptance remains open.
  - 2026-11-23 W49.proc-fix-s025 — The preset help now names GPT-5.4 mini and explains its default reasoning.
    Off-screen tests captured `max_completion_tokens` at the public OpenAI URL and `max_tokens` at a custom
    gateway. Both used synthetic replies. Live OpenAI acceptance was untested because no key was available.

### S-026 · Batch OCR is not size-based: large images go up at full size

- **Raised:** 2026-10-21 · W40.b3 · ledger trace, by code reading.
- **Suspected behaviour:** the direct path scales each image by `targetDimensionScale` toward the standard size; the
  batch path passes the raw slider fraction to `ImageEncoding.loadImageAsJPEG(scale:)`
  (`OCR/OCRProcessor+OCR.swift:787-801`, `OCR/BatchOCR.swift:59`), a plain dimension scale. At 100% a 10 MB scan is sent
  whole in batch, so batch costs and times exceed the estimate, which assumes size-based scaling.
- **Where:** `P-17`, `P-19`.
- **Would confirm it:** encode one oversized JPEG through both paths at 100% and compare the bytes sent.
- **Would clear it:** both paths send the same size.
- **Status:** `fixed` — W49.proc-fix-s026. [Scratch VM verification](evidence/processor/W49.proc-suspects-money-check.md#s-026-fix-verification).
- **History:**
  - 2026-10-21 W40.b3 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-suspects-money` under phase rule 5a.
  - 2026-11-20 W49.proc-suspects-money — reproduced, narrower than raised. The code still says it (batch passes the
    slider to `loadImageAsJPEG(scale:)`, `OCR/OCRProcessor+OCR.swift:845-859`). Two noise scans at 100%, Gemini direct
    then batch, redirected to the stand-in: a 2000×1500, 8.8 MB scan went up at 1169×877 (0.9 MB) direct and as the file
    itself in batch; a 6000×4000 scan at 1606×1071 direct and 2048×1365 in batch. Both paths cap at 2,048 px, so a scan
    goes up whole only when it is already within the cap. Nothing calls it deliberate.
  - 2026-11-21 W49.proc-suspects-money-check (Codex gpt-6.2-sol at `f2b51e98`, original Claude Opus 5.5 in `325a3455`) — At 100% and the 3 MB standard size, direct Gemini sent 602,467 B at 985×739. Batch sent the original 12,349,513 B at 2000×1500. Both routes retain the 2,048-pixel cap.
  - 2026-11-24 W49.proc-fix-s026 (Claude Opus 5.5) — fixed: the three batch builders scale by `targetDimensionScale` with the run's standard size. Direct and batch sent the same 985×739, 602,467 B JPEG; a flat 4000×3000 batch image went up at 2048×1536.

### S-027 · Batch mode is offered for providers with no batch, and still changes the run

- **Raised:** 2026-10-21 · W40.b3 · ledger trace, by code reading.
- **Suspected behaviour:** the Batch toggle stays enabled for OpenAI, OpenRouter and the Local Agent
  (`Views/SettingsView.swift:758`). With it on, the cost panes show a batch total (`Views/OCRView.swift:701`,
  `Views/SettingsView.swift:295`) the run never gets (it goes standard, `OCR/OCRProcessor+Pipeline.swift:2857`), and the
  raw flag still drops per-page readers and the institutional import (`:2776`, `:2780`) — features the user turned on.
- **Where:** `P-03`, `P-14`, `P-15`, `P-19`.
- **Would confirm it:** OpenAI selected, Batch on, page kinds on: check the estimate and whether the run read pages
  with the per-kind reader.
- **Would clear it:** the toggle is disabled there, or those sites test `provider.supportsBatch`.
- **Status:** `fixed` — W49.proc-fix-s027. [Scratch VM verification](evidence/processor/W49.proc-suspects-money-check.md#s-027-fix-verification).
- **History:**
  - 2026-10-21 W40.b3 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-suspects-money` under phase rule 5a.
  - 2026-11-20 W49.proc-suspects-money — half cleared, half reproduced. The toggle is now disabled without a batch
    provider (W40.fix-processor-settings-backend-mismatch), but a flag left on is still passed on (`Views/OCRView.swift:1762`).
    OpenAI, every page given a GPT-5 nano reader: with the stored flag on, the run went standard and all four pages were
    read by GPT-5.4 mini instead, and the estimate's batch figure was $0.0105 against $0.0210; off, all four went to
    GPT-5 nano. The pane's batch line tests the raw flag (code; not drawn). Nothing intends a run with no batch to lose
    its readers.
  - 2026-11-21 W49.proc-suspects-money-check (Codex gpt-6.2-sol at `f2b51e98`, original Claude Opus 5.5 in `325a3455`) — Settings disables Batch for OpenAI. A stored on value still displays a $0.0052 batch estimate against $0.0105 standard and suppresses page-reader choices. Both standard requests used GPT-5.4 mini, where both with Batch off used the chosen GPT-5 nano.
  - 2026-11-23 W49.proc-fix-s027 — OpenAI offers the same estimate, reader menu and import picker with either
    stored Batch value. Both runs read their two pages with GPT-5 nano when that reader was selected.

### S-028 · A chosen folder is read one level deep; nested photos are silently left out

- **Raised:** 2026-10-21 · W40.b3 · ledger trace, by code reading.
- **Suspected behaviour:** README promises a recursive search, but folder input uses `contentsOfDirectory`
  (`Views/OCRView.swift:1211`, `:1231`). A box folder with sub-folders adds only its top-level images, with no message;
  the user may believe a box was processed when part of it was not. Re-adding a file also appends a duplicate (`:1217`).
- **Where:** `P-22`.
- **Would confirm it:** a scratch folder holding `a/b/x.jpg` and `y.jpg`, dropped: count the rows.
- **Would clear it:** both files are listed.
- **Status:** `cleared` — `W49.proc-suspects-filing`, by the code change of `W47.ct-processor-intake` (no run: the question is SwiftUI with no headless seam)
- **History:**
  - 2026-10-21 W40.b3 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-suspects-filing` under phase rule 5a.
  - 2026-11-20 W49.proc-suspects-filing — cleared as written; the code no longer says it. Since
    `W47.ct-processor-intake` (2026-11-19) drag-drop and Add Files… both go through `admit` (`Views/OCRView.swift:1505`),
    which asks "Read the folders inside?" whenever a chosen folder has subfolders; Yes reads the tree, No adds the top
    level by the user's choice. So nested photos are no longer left out silently. The tree read itself is covered by
    `PROCESSFILES_TREE=1`. The duplicate half is unchanged and was not attempted (no headless seam): S-048. The README
    still describes the old top-level-only read: S-049.

### S-029 · An LLM rotation failure silently falls back to the weaker local detector

- **Raised:** 2026-10-21 · W40.b3 · ledger trace, by code reading.
- **Suspected behaviour:** when LLM rotation fails, or the route has none (gateway, Local Agent, Mistral), detection
  falls back to local Vision (`OCR/OCRProcessor+OCR.swift:1841-1851`, `OCR/LLMRotationDetector.swift:44-45`), which the
  app's help calls about 60% accurate (`Models/ProviderModels.swift:155`). Nothing records the fallback, so sideways
  pages can land in output PDFs that README says are always upright.
- **Where:** `P-25`.
- **Would confirm it:** a run of rotated synthetic scans with LLM rotation set and the key removed: check page 1
  orientation and whether anything reports the fallback.
- **Would clear it:** the fallback is reported, or the pages come out upright.
- **Status:** `cleared` — fixed by W49.proc-fix-s029. [Independent VM evidence](evidence/processor/W49.proc-suspects-messages-check.md).
- **History:**
  - 2026-10-21 W40.b3 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-suspects-messages` under phase rule 5a.
  - 2026-11-20 W49.proc-suspects-messages — half reproduced. LLM comparative (one vote) on the gateway, three turned
    pages, every vote answered 500: nothing reported it (no page unsure, nothing in the status line). Vision turned all
    three synthetic pages correctly, so no sideways page came out. Since raised, the default (agreement) marks and counts
    a failed cloud call, the help measures Vision wrong on 3 of 119 (not about 60%), and README documents the fallback;
    the silence is undocumented. A fix keeps the fallback and reports it.
  - 2026-11-21 W49.proc-suspects-messages-check (Codex gpt-6.2-sol, baseline `8e89c29b`) — A failed comparative vote left a sideways scan in the PDF. The app reported OCR success and gave no rotation warning. A successful vote on the same image turned it upright.
  - 2026-11-23 W49.proc-fix-s029 — both comparative modes report the fallback and which pages were left unturned.

### S-030 · The run log can give one failed file another's reason

- **Raised:** 2026-10-21 · W40.b3 · ledger trace, by code reading.
- **Suspected behaviour:** `writeLogFile` finds each failure's job by base name
  (`OCR/OCRProcessor+Pipeline.swift:3419`), so two failing files with the same name in different folders both get the
  first one's reason. Its write is `try?` (`:3444`), so a failed log write is silent.
- **Where:** `P-26`.
- **Would confirm it:** a run with two same-named failing files from two folders, logging on.
- **Would clear it:** each line carries its own file's reason.
- **Status:** `fixed` — W49.proc-fix-s030 counts every failed source path and logs its own reason. The log-write
  error path remains untested. [Independent VM evidence](evidence/processor/W49.proc-suspects-messages-check.md).
- **History:**
  - 2026-10-21 W40.b3 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-suspects-messages` under phase rule 5a.
  - 2026-11-20 W49.proc-suspects-messages — reproduced, worse than raised. `a/same.jpg` and `b/same.jpg`, every OCR call
    refused: both failed (manifest), but the status line said "0 succeeded, 1 failed" and the log "Failed: 1" with one
    line and one reason. `failedFiles` is kept by name and skips a name it holds (`OCR/OCRProcessor+OCR.swift:1722`,
    `:1847`), so the second file is dropped, not given the first one's reason. The `try?` write was not tested.
  - 2026-11-21 W49.proc-suspects-messages-check (Codex gpt-6.2-sol, baseline `8e89c29b`) — Both jobs failed and generated their own PDFs. The status and run log counted one failure and recorded a single reason.

### S-031 · Under a window segmentation approach, enclosures may get no `Sent With` date

- **Raised:** 2026-10-21 · W40.b3 · ledger trace, by code reading.
- **Suspected behaviour:** the window prompts treat an enclosure as its own document
  (`Segmentation/WindowPrompts.swift:53`), but nothing in `Segmentation/` sets `enclosureOf`; the relation comes only
  from the OCR `[enclosure]` marker in `DocumentSegmenter`. If the window path bypasses that, a letter's enclosure
  loses its cover date.
- **Where:** `P-28`, `P-30`.
- **Would confirm it:** a window-approach run (recorded answers) on a letter plus an enclosure page carrying the
  marker: check the enclosure's tags for `Sent With`.
- **Would clear it:** `Sent With` is written.
- **Status:** `cleared` — `W49.proc-suspects-filing`, `ArchiveProcessor/scripts/repro-suspects-filing.sh` `s031-window` (`SegmentationReviewTestDriver` §9a)
- **History:**
  - 2026-10-21 W40.b3 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-suspects-filing` under phase rule 5a.
  - 2026-11-20 W49.proc-suspects-filing — cleared; the premise is wrong. The window stage ends in
    `rebuildSegments` (`OCR/OCRProcessor+WindowSegmentation.swift:116`), which runs `DocumentSegmenter` with the OCR's
    enclosure flags, so the window path does not bypass it. The real `runWindowSegmentationStage` on recorded window
    answers that agree with the OCR (folder, a two-page letter, its enclosure marked `[enclosure]`, a document) kept the
    relation: the enclosure's segment is `enclosureOf` the letter, which is what `applyGeneratedTags` writes `Sent With`
    from (proved end to end by `DUAL_DATE_TEST` §5). Windows that split the letter drop it (§9b): S-047.

### S-032 · A segmentation approach with no key can be started, and fails only after the OCR is paid for

- **Raised:** 2026-10-21 · W40.b3 · ledger trace, by code reading.
- **Suspected behaviour:** the chooser comment says an unavailable approach "is gated where the run starts"
  (`Views/SegmentationChooserView.swift:44-46`), but `canStartProcessing` (`Views/OCRView.swift:799`) does not check it.
  The run OCRs every page, then `WindowStageTransport.make` fails (`Segmentation/RunSegmentation.swift:225`) and the user
  is asked what to do after the spend.
- **Where:** `P-30`, `P-31`.
- **Would confirm it:** choose Gemini only with no Gemini key, three pages on a cheap OCR model; watch when the prompt
  appears.
- **Would clear it:** Start is disabled, or the run stops before OCR.
- **Status:** `cleared` — fixed by W49.proc-fix-s032. [Original VM reproduction](evidence/processor/W49.proc-suspects-money-check.md).
- **History:**
  - 2026-10-21 W40.b3 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-suspects-money` under phase rule 5a.
  - 2026-11-20 W49.proc-suspects-money — reproduced. `canStartProcessing` still has no segmentation term. Gemini in
    the chooser with no Gemini key, three photos, Automatic: all three pages were OCRed, then the window stage asked
    "Gemini needs an API key." (pages read 3/3). The run is resumable, so the reads are kept if the user adds the key and
    resumes. The chooser's comment promises the start gate, so it is not intended.
  - 2026-11-21 W49.proc-suspects-money-check (Codex gpt-6.2-sol at `f2b51e98`, original Claude Opus 5.5 in `325a3455`) — With Automatic tagging and Gemini-only segmentation, Start made three OCR requests before the missing-key alert. The interrupted run offered Stop and resume later.
  - 2026-11-22 W49.proc-fix-s032 (Codex gpt-6.2-sol) — Start shows the segmentation credential requirement
    before OCR. The off-screen regression recorded zero requests after pressing the Start shortcut.

### S-033 · A tag reply with no year and `date_uncertain: false` gets no date tags at all

- **Raised:** 2026-10-21 · W40.b3 · ledger trace, by code reading.
- **Suspected behaviour:** `parseTagResponse` (`Tagging/TagGenerator.swift:170-181`) adds `Date Uncertain` only when
  the model says so; JSON with `year: null` and the flag false or absent yields a document with no year, no month and
  no `Date Uncertain`, against the promise that an undated document is always marked.
- **Where:** `P-33`.
- **Would confirm it:** feed that JSON to the parser in a driver and read the tags.
- **Would clear it:** `Date Uncertain` is forced when there is no year.
- **Status:** `cleared` — `W49.proc-suspects-filing`, `ArchiveProcessor/scripts/repro-suspects-filing.sh` `s033-noyear`
- **History:**
  - 2026-10-21 W40.b3 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-suspects-filing` under phase rule 5a.
  - 2026-11-20 W49.proc-suspects-filing — cleared. The parser still behaves as described
    (`Tagging/TagGenerator.swift:180`), but the dating route runs after it on every real path and overwrites the flag
    (`Tagging/DateRoute+Run.swift:203-205`); its decision starts at `dateUncertain: true` and clears it only with a year.
    A real Process Files run (Automatic, stand-in gateway answering every tag call with `year: null`,
    `date_uncertain: false`) wrote `Date Uncertain` on 4 of 4 document PDFs.

### S-034 · No tagging and Copy source tags still write Box/Folder tags when collection segmentation is on

- **Raised:** 2026-10-21 · W40.b3 · ledger trace, by code reading.
- **Suspected behaviour:** with collection segmentation on, `applyBoxFolderLabelTags`
  (`OCR/OCRProcessor+Tagging.swift:260`, from `OCR/OCRProcessor+Pipeline.swift:3176`) writes `Box` + Red or `Folder` +
  Purple in every mode. Under Copy source tags this replaces the copied source tags on those PDFs; under No tagging it
  writes tags the mode promises not to. A tag write on an irreversible path: worth a journey's time.
- **Where:** `P-35`; `SPEC/tag-format.md` §Invariant 6.
- **Would confirm it:** a scratch Copy source run with collection segmentation on and a tagged box photo; read the
  output's tags.
- **Would clear it:** the source tags survive (or the owner rules that Red/Purple belongs in those modes, and the SPEC
  says so).
- **Status:** `fixed` by `W40.fix-processor-copy-label-tags`. The collection pass adds the final label marker while retaining the copied names. [Original VM evidence](evidence/processor/W49.proc-suspects-filing-check.md).
- **History:**
  - 2026-10-21 W40.b3 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-suspects-filing` under phase rule 5a.
  - 2026-11-20 W49.proc-suspects-filing — reproduced. The code is unchanged (`applyBoxFolderLabelTags`,
    `OCR/OCRProcessor+Tagging.swift:301-307`, passes for `.none` and `.copySource`). Real Process Files runs on six
    scratch photos with Collection ID on, the stand-in gateway classifying one box and one folder label: under No
    tagging the box PDF got `Box` and the folder PDF `Folder`; under Copy source tags, every photo carrying the source
    tag `Source Tag A`, the four document PDFs kept it and the box and folder PDFs lost it, replaced by `Box` and
    `Folder`. No colour was written (no colour is chosen by default, `Tagging/ItemTypeColourSetting.swift:4`). The
    function's comment calls this intended and `ProcessFilesTagWarningTestDriver` (`:178-192`) checks for it, while
    `SPEC/tag-format.md:538-546` promises the opposite, so it is asked rather than queued.
  - 2026-11-21 W49.proc-suspects-filing-check (Codex gpt-6.2-sol at `bdfe3274`, original Claude Opus 5.5 in `d8fb1269`) — In Process Files, No tagging wrote Box and Folder on the two label PDFs. Copy source file tags replaced both original Finder tags on those labels with the marker, while all four other PDFs kept both source tags. Owner call 30 keeps the label markers and requires preservation of every copied tag.

### S-035 · Resuming a batch skips the per-page review and the box/folder confirmation

- **Raised:** 2026-10-21 · W40.b3 · ledger trace, by code reading.
- **Suspected behaviour:** `resumeBatch` (`OCR/OCRProcessor+Pipeline.swift:1556-1583`) segments straight from the
  stored classifications for non-window plans and tags with no Tagging Review. Skipping the Tagging Review is
  commented as deliberate (`:1572`); skipping the per-page dialog and the box/folder confirmation is not. A resumed
  batch files outputs the user never reviewed.
- **Where:** `P-32`, `P-37`, `P-40`.
- **Would confirm it:** `scripts/test-batch-resume.sh`-style resume of a finished batch under Automatic + Manual:
  record which review gates are raised.
- **Would clear it:** the dialog and confirmation are raised, or the skip is a recorded decision.
- **Status:** `fixed` — W40.fix-processor-resume-reviews: Resume Batch shows the whole-run page review (unless turned off at Start), the box/folder confirmation and the final tagging review. [VM evidence](evidence/processor/W49.proc-suspects-filing-check.md#fix-verification-w40fix-processor-resume-reviews).
- **History:**
  - 2026-10-21 W40.b3 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-suspects-filing` under phase rule 5a.
  - 2026-11-20 W49.proc-suspects-filing — reproduced, wider than written. `resumeBatch` is now at
    `OCR/OCRProcessor+Pipeline.swift:1622`; a batch resume pins the approach to Manual (`:399-401`), so its segments come
    straight from the stored classes (`:1766-1782`). The real `resumeBatch`, on a finished Gemini batch journal in a
    scratch state directory (six pages: box, folder, a two-page letter, two documents; every chunk consumed; the wire
    stubbed), under Automatic, raised no review at all: no per-page review, no box/folder confirmation and no final
    review, and wrote tags on 6 of 6 outputs. A fresh Automatic run on the same kind of input raises all three
    (`s033-noyear`). The comment at `:1786-1788` calls skipping the redo-review loop deliberate ("a resumed batch has no
    interactive session"); nothing records the other two, yet the same resume does raise the collection-name sheet and
    the per-collection review when they are on. Asked, as the comment's reason could be meant to cover them.
  - 2026-11-21 W49.proc-suspects-filing-check (Codex gpt-6.2-sol at `bdfe3274`, original Claude Opus 5.5 in `d8fb1269`) — After reopening a persisted, fully read Gemini scratch batch, Resume Batch opened neither pre-tagging review nor final tagging review. It opened collection names and the later per-collection page review, then filed all six tagged PDFs. Owner call 30 requires every applicable review except where the user already explicitly skipped it.
  - 2026-11-25 W40.fix-processor-resume-reviews — fixed; the paid-batch journey now sees the whole-run page review,
    the box/folder confirmation and the final tagging review, then collection names.

### S-036 · An edited collection name is used as typed when the user clicks Confirm

- **Raised:** 2026-10-21 · W40.b3 · ledger trace, by code reading.
- **Suspected behaviour:** the review sheet normalises a name only on Return
  (`Views/OCRView+CollectionReviewSheet.swift:127-130`); `applyReviewEdits` takes the typed text
  (`OCR/OCRProcessor+ReviewFlows.swift:224`), and `organizeOutput` builds the folder from it
  (`Tagging/CollectionSegmenter.swift:306`). A name with `/` makes filing throw part-way; `..` files outside the chosen
  output folder; an empty name files into the output folder itself. An output-path write: worth a journey's time.
- **Where:** `P-39`.
- **Would confirm it:** call `organizeOutput` (as `scripts/test-collection-organize.sh` does) with the names `a/b`,
  `..` and empty, in a scratch directory.
- **Would clear it:** each is normalised or refused before anything is filed.
- **Status:** `fixed` by `W40.fix-processor-collection-name-filing`. The VM regression exercises field Return and clicking Confirm and Organize with the field still active. [Original VM evidence](evidence/processor/W49.proc-suspects-filing-check.md).
- **History:**
  - 2026-10-21 W40.b3 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-suspects-filing` under phase rule 5a.
  - 2026-11-20 W49.proc-suspects-filing — reproduced, with one detail corrected. The code is unchanged
    (`Views/OCRView+CollectionReviewSheet.swift:124-130`, `OCR/OCRProcessor+ReviewFlows.swift:219-225`,
    `Tagging/CollectionSegmenter.swift:306`). Real Process Files runs (Automatic, Collection ID, Confirm collection names,
    six scratch photos), with a name typed into the sheet's box row and Confirm and Organize pressed without Return:
    `..` filed all six PDFs in the PARENT of the chosen output folder (`000001 ...pdf`), and the run warned that two
    label PDFs "were not where the run left them"; `a/b` did not throw (the suspect's guess) but filed each PDF as
    `a/b/000001 a/b.pdf`, that is, a file `b.pdf` inside a new folder `000001 a`; an empty name left the six PDFs
    loose in the output folder as `000001 .pdf`. Nothing says this is deliberate; README promises normalised names
    and Live Capture's own sanitiser refuses dot-only names (`Capture/LiveCaptureProcessor.swift:3241-3248`).
    `normalizeCollectionName`, which Return runs, would also pass `..` through.
  - 2026-11-21 W49.proc-suspects-filing-check (Codex gpt-6.2-sol at `bdfe3274`, original Claude Opus 5.5 in `d8fb1269`) — In the box row of Review Collection Names, Confirm and Organize without Return used all three typed names as entered. Six PDFs went to the parent, six nested under the separator-containing name, and six landed loose for the empty name. The assigned output folder is the filing boundary.

### S-037 · No pairing QR at all when the Mac's address is not on en0 or en1

- **Raised:** 2026-10-21 · W40.b3 · ledger trace, by code reading.
- **Suspected behaviour:** `primaryIPv4()` (`Views/LiveCaptureView.swift:748-770`) looks only at en0 and en1. On a Mac
  whose only address is on another interface (a USB-C Ethernet adapter, or Wi-Fi off with a USB-tethered Android),
  `pairingPayload` is nil and the whole Pair the phone box disappears, manual host included — even though USB pairing
  needs no Wi-Fi address.
- **Where:** `P-43`.
- **Would confirm it:** in the VM, with the guest's only interface renamed off en0/en1 (or a stubbed address list),
  open Live Capture and Start.
- **Would clear it:** a QR or a fallback host is shown.
- **Status:** `superseded` — fixed by `W40.i-usb-mac` (2026-10-31): the QR shows whenever the server listens
- **History:**
  - 2026-10-21 W40.b3 — raised.
  - 2026-10-31 W40.i-usb-mac — superseded by the fix it describes: the iPhone cable route needs no Wi-Fi address
    either, so the QR's `host` is now en0/en1, else another pairable IPv4 (a VPN, AirDrop or self-assigned address
    never stands in), else empty, valid for Cable, Wired and Cloud and refused for Wi-Fi on both phones
    (`LiveCaptureView.pairingHost`; Android `MacEndpoint.kt`, `MacEndpointQrTest`). Checked by
    `scripts/test-usbmux-bridge.sh` (two S-037 checks). `W40.i-usb-build`'s `e2e-phone-mac.sh --ios --cable` pairs
    the iPhone from an empty-host payload. The case the suspect names was by code reading: USB pairing needed no
    Wi-Fi address then too, for Android.

### S-038 · Over the Drive relay, Finish cannot wait for the phone to drain

- **Raised:** 2026-10-21 · W40.b3 · ledger trace, by code reading.
- **Suspected behaviour:** the drain gate is fed only by `POST /phone/status` (`Net/CaptureServer.swift:575-579`);
  `SPEC/relay-object-format.md` has no status object, so over the relay `phonePendingActive` is always false and Finish
  finalizes while photos are still on the phone, in segments still being shot.
- **Where:** `P-48`; `SPEC/relay-object-format.md`.
- **Would confirm it:** `scripts/test-filerelay.sh`-style session with an ended segment whose last page has not yet
  arrived: press Finish and count pages filed.
- **Would clear it:** Finish holds until the page lands.
- **Status:** `fixed` — shipped in `W49.proc-fix-s038` (`d62696ba`, 2026-11-23). [Independent evidence](evidence/processor/W49.relay-suspects-check.md).
- **History:**
  - 2026-10-21 W40.b3 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.relay-suspects` under phase rule 5a.
  - 2026-11-20 W49.relay-suspects — reproduced. The code still says it (the heartbeat route is now
    `Net/CaptureServer.swift:633-637`; `FileRelayReceiver`, the Mac's receiver for both relays, never feeds the gate).
    The built app headless on the file relay, Apple Vision: page 1 of `g1` receipted, page 2 still on the phone, then
    Finish (the session-complete marker driving `requestFinish`): finalized about a second later, `g1` filed with one
    page. Page 2 then arrived, was receipted, and stayed in the backup folder as a page of an already-filed document.
    Nothing exempts the relay from `P-48`'s promise.
  - 2026-11-21 W49.relay-suspects-check (Codex gpt-6.2-sol at `5fa81705`, original Claude Opus 5.5 in `ae75bd87`) — The headless Mac relay filed one of two photos when Finish ran before the second arrived. The late receipt covered a photo still in Backup and the filed PDF was byte-identical. With both photos delivered before Finish, the PDF contained both.

### S-039 · Stage for later can hand the same photos to Process Files twice

- **Raised:** 2026-10-21 · W40.b3 · ledger trace, by code reading.
- **Suspected behaviour:** `stageForProcessing` (`Views/LiveCaptureView.swift:721`) neither removes nor marks the
  photos it hands off, so a second click, or one after a relaunch, sends the same photos again and they are OCRed and
  paid for twice; the existing filter blocks only photos whose output is already verified in staging.
- **Where:** `P-50`.
- **Would confirm it:** in a driver, hand off twice and count the files Process Files receives.
- **Would clear it:** the second hand-off is empty or refused.
- **Status:** `fixed` — shipped in `W49.proc-fix-s039` (`388c4aea`, 2026-11-23). [VM evidence](evidence/processor/W49.proc-suspects-money-check.md).
- **History:**
  - 2026-10-21 W40.b3 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-suspects-money` under phase rule 5a.
  - 2026-11-20 W49.proc-suspects-money — reproduced. Six photos received in Stage for later and handed over: after
    the run the pane hands the same six over again, and a relaunched app restores them and its run OCRs all six again (12
    OCR calls for six photos). Each hand-off still needs Start pressed. Keeping the photos is deliberate (the backup is
    the only copy); nothing calls the repeat hand-off deliberate.
  - 2026-11-21 W49.proc-suspects-money-check (Codex gpt-6.2-sol at `f2b51e98`, original Claude Opus 5.5 in `325a3455`) — Live Capture handed off the same two photos after a successful Process Files run and again after relaunch. A second Start read both photos again. The handoff itself sent zero requests.

### S-040 · A year typed on the phone keeps the day the OCR read from another date

- **Raised:** 2026-10-23 · W40.i-sim-ui · scripted run, then code reading.
- **Suspected behaviour:** when the phone's tag sheet gives a year (and no month), Live Capture's finalize replaces
  only `tags.year` (and the month, when one is given), and keeps the day and any month the model read from the
  page (`Capture/LiveCaptureProcessor.swift:1145-1148`). An operator who types a year because the page's date was
  read wrong gets that year combined with the wrong date's day. In run `/tmp/ap-e2e-ui-r5` the phone gave Q2 + 1962
  to a segment whose pages were the 1974-12-03 report and the 1962-03-14 memo; both PDFs were filed `1962, Day 3`.
  That segment held two different documents (the test's doing), so the run alone does not prove the case.
- **Where:** `C-38`, `C-08`; the lines above.
- **Would confirm it:** a one-document segment whose page reads, say, "December 3, 1974", tagged 1962 on the phone
  (the UI test's tag-sheet step with that fixture alone), filed with `Day 3` or `12 December`.
- **Would clear it:** the phone's year drops the day and month the model read (or keeps them only when the model's
  year matched).
- **Status:** `cleared` — fixed by `W49.proc-fix-s040`; test `scripts/test-date-route.sh` §6 Live D and E
- **History:**
  - 2026-10-23 W40.i-sim-ui — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-fix-s040` (seen in a run: fix with that run as its test).
  - 2026-11-20 W49.proc-fix-s040 — fixed: a typed year other than the read one replaces the whole date; cleared.

### S-041 · Process Files' cost estimate leaves out the dating and item-field calls

- **Raised:** 2026-11-18 · W40.d1 · the $0 stand-in gateway run of the whole RG 165 box.
- **Suspected behaviour:** a run on the gateway route makes three calls per document that the Cost Estimate box
  does not count: the date route's two (`Tagging/DateRoute.swift`, "You are dating a document…" and "These are the
  first pages of one archival document…") and the item fields' one (`Tagging/ItemFieldExtractor.swift`), which
  sends images of up to ten of the document's pages. In the stand-in run they were 171 of 341 calls (113 OCR, 57
  tagging, 57 of each of the three). `CostEstimator.estimate` (`Models/CostEstimator.swift`) has terms for OCR,
  classification, tagging, collections and rotation only. Whether the dollar figure shown is low depends on the
  real tokens: the same estimator prices a Gemini page at 40,000 image tokens, which may more than cover them.
- **Where:** ledger `P-03`, `P-02`; the files above. Evidence of the call count:
  [`evidence/processor/W40.d1-bulk-ocr.md`](evidence/processor/W40.d1-bulk-ocr.md) §"The $0 runs".
- **Would confirm it:** W40.d1's paid run: its `spend.tsv` (metered from each reply's `usage`) above the
  `estimate.txt` total for the same pages and settings.
- **Would clear it:** the metered spend at or under the estimate, with the estimator's figures written down as
  the reason (then the omission is a wording matter for the box, not a low figure).
- **Status:** `cleared` — fixed by `W49.proc-fix-s041`, [`evidence/processor/W49.proc-fix-s041.md`](evidence/processor/W49.proc-fix-s041.md)
- **History:**
  - 2026-11-18 W40.d1 — raised.
  - 2026-11-18 W40.d1 — still `open`: the paid run went through OpenRouter (Qwen3.8 Flash), not the gateway; there the
    metered ceiling, $0.1056 for 113 photos in 195 calls, ran under the estimate of $0.1267. The gateway's dating and
    item-field calls are still unmeasured.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-fix-s041` (seen in a run: fix with that run as its test).
  - 2026-11-20 W49.proc-fix-s041 — `cleared`: the estimate has a dating term (trace on every backend, the image pass on
    the measured route) and an item-field term (measured route, sidecars on, by the page), at the bench's gateway
    figures. The item-fields driver checks a term for each kind of call its runs make; the stand-in run's estimate
    goes from $3.85 to $4.15, the paid run's from $0.1267 to $0.1433 (metered $0.1056). The names call is S-044.

### S-042 · A failed tagging call leaves a document untagged, and the run still reports it tagged

- **Raised:** 2026-11-18 · W40.d1 · the $0 stand-in cap test (the meter refused 17 calls once a $0.45 cap was spent).
- **Suspected behaviour:** when a segment's tag-generation call fails, the document is written with no subject
  tags and no date, its job stays `succeeded`, and the run's status line still counts it ("12 succeeded, 0 failed.
  11 segments tagged."). In the cap test `00012 — RG 165.pdf` came out with no subject tags. The refusal there is a
  thrown `URLError(.cancelled)` from the test meter, so a real provider error (a 5xx, a timeout, a bad reply) may
  take another path; `scripts/test-processfiles-tagwarn.sh` covers a refused tag WRITE, not a failed tag CALL.
- **Where:** ledger `P-33`, `P-26`; `OCR/OCRProcessor+Tagging.swift` `performTaggingPhase`.
- **Would confirm it:** a stubbed tagging reply that errors (500, and a malformed body) on one segment of a small
  run: the PDF untagged, the job `succeeded`, and nothing in the status line or the log naming the document.
- **Would clear it:** the document is flagged in the file pane, the status line or the run log.
- **Status:** `cleared` — fixed by `W49.proc-fix-s042`, [`evidence/processor/W49.proc-fix-s042.md`](evidence/processor/W49.proc-fix-s042.md)
- **History:**
  - 2026-11-18 W40.d1 — raised.
  - 2026-11-20 owner, Backlog sheet (call 28) — queued as `W49.proc-fix-s042` (seen in a run: fix with that run as its test).
  - 2026-11-20 W49.proc-fix-s042 — reproduced and fixed: a failed tagging call (a throw after the network retries, a
    reply that is not the tag JSON) is now named in the status line and the run log and not counted as tagged. The
    W40.d1 cap test reports `00012 — RG 165`; a stand-in 500 on two tagging calls reports both.

### S-043 · Text typed after an unclosed Notes block header is joined onto the header's last line

- **Raised:** 2026-11-20 · W49.notes-suspects-text · seen in the S-019 reproduce run (phase rule 5a(5)).
- **Suspected behaviour:** a degraded block's text is its unclosed opener, which the editor holds as raw HTML. The
  file's newline after the opener's last line is dropped on save, so text typed at the end of such a note, without a
  Return first, is written on that line: `link: archivereader://reveal?rel=a.pdfSome prose`. The typed text then reads
  back as part of the opener (hidden inside the HTML comment, or a corrupted `link:` value once a `-->` closes it), and
  the block's source link no longer names the file.
- **Where:** `Editor/MarkdownBridge.swift` `plainLines` (raw HTML's own trailing newline is not written as a line,
  `MarkdownBridgeTests.rawHTMLNewlinesAreKept`); the S-019 run's `returnFirst → false` case.
- **Would confirm it:** the same run as S-019 without `-->`: type `Some prose` at the end of the loaded degraded note,
  save, reload, and look for `a.pdfSome prose` in the file. Then check what the user sees in the editor before saving:
  whether the caret stands on a new line after the link, which would make the join a surprise rather than what was
  typed.
- **Would clear it:** the typed text lands on a line of its own, or the editor shows it joined before saving.
- **Status:** `cleared` — not a defect: the editor shows the join before saving; test `ArchiveNotesTests/NotesTextLossSuspectTests` `s043TypedTextAfterUnclosedHeader`
- **History:**
  - 2026-11-20 W49.notes-suspects-text — raised.
  - 2026-11-20 owner walkthrough of 13:42 (call 29) — queued as `W49.notes-s043-reproduce` under phase rule 5a.
  - 2026-11-20 W49.notes-s043-reproduce — cleared. The join is real: the file ends
    `link: archivereader://reveal?rel=a.pdfSome prose`. But the newline is dropped on load, not on save
    (`MarkdownBridge.dropRawHTMLLineEnd`, documented as deliberate so a save adds no blank line), so the editor's
    text ends `a.pdf` and the caret stands at the end of the `link:` line. The opener is drawn as ordinary text (the
    system text colour at 14 pt, as the typed text), so `Some prose` appears joined on that line before the save, and
    the reopened note renders exactly what the editor showed. Run on a scratch store through a real `EditorTextView`.

### S-044 · Process Files' cost estimate leaves out the names call

- **Raised:** 2026-11-20 · W49.proc-fix-s041 · by code reading, while adding the dating and item-field terms.
- **Suspected behaviour:** with sidecars on and names ranked, each correspondence document the tagging call reads as
  a letter, memo or telegram gets one more text call on the run's own route (`EntityExtractor.extract`, after
  `EntityRunPolicy.decide`, in `performTaggingPhase`). `CostEstimator.estimate` has no term for it, so a run with
  names ranked costs more than the Cost Estimate box says, by about one text call on each such document.
- **Where:** ledger `P-03`, `P-02`; `Tagging/EntityExtractor.swift`, `OCR/OCRProcessor+Tagging.swift`,
  `Models/CostEstimator.swift`.
- **Would confirm it:** a run with names ranked on a box with letters, its calls by kind against the estimate's
  terms (the item-fields driver's part 6 counts them the same way).
- **Would clear it:** names are never ranked in a run the estimate prices, or the call is free on every route.
- **Status:** `cleared` — fixed by `W49.proc-fix-s044`; regression `NamesEstimateJourneyUITests`; [independent evidence](evidence/processor/W49.proc-s044-check.md); [`evidence/processor/W49.proc-s044-reproduce.md`](evidence/processor/W49.proc-s044-reproduce.md), `ArchiveProcessor/scripts/repro-s044-names.sh`
- **History:**
  - 2026-11-20 W49.proc-fix-s041 — raised.
  - 2026-11-20 owner walkthrough of 13:42 (call 29) — queued as `W49.proc-s044-reproduce` under phase rule 5a.
  - 2026-11-20 W49.proc-s044-reproduce — reproduced. The code still says it (`OCR/OCRProcessor+Tagging.swift:1239-1244`;
    `Models/CostEstimator.swift` has no names term). Two real Process Files runs on six scratch photos, Automatic,
    sidecars on, the stand-in gateway reading every document as a Letter: with names ranked in the collection's
    settings, 3 names calls of 23 (one per document, 3 sidecars with `entities`), without, 0 of 24; both runs' estimates
    were the same, $0.0158, with no names term. Nothing calls the omission deliberate (`EntityRunPolicy.decide` says the
    call "costs money on a cloud route"), so no owner question.
  - 2026-11-21 W49.proc-s044-check — independently confirmed on Codex through the VM's real collection interview:
    Names starts at weight 0, is given a positive weight and moved first while the other priorities stay ranked.
    With gateway prices entered in Settings ($2/$10 per million), the estimate stays $0.0310. Real Start → review →
    Complete makes 5 requests, including one names request on the run's model; one sidecar holds entities.
    `W49.proc-fix-s044` queued; no estimator fix in this check.
  - 2026-11-21 W49.proc-fix-s044 — ranked Names adds a $0.0015 row and raises the VM journey's total from
    $0.0310 to $0.0325 at the stand-in gateway's $2/$10 prices. Start makes one names call and writes its
    sidecar on the same journey.

### S-045 · A failed tagging call in Live Capture is filed silently

- **Raised:** 2026-11-20 · W49.proc-fix-s042 · code reading (its adversarial review).
- **Suspected behaviour:** Live Capture's Automatic tagging (`LiveCaptureProcessor.computeTags`) calls
  `TagGenerator.generateTags`, which drops the failure reason `generateTagsReporting` now returns. A segment whose
  tagging call fails (a 5xx or timeout, which `NetworkSession` does not retry for a paid call, or a reply that is not
  the tag JSON) is filed with no subject tags and nothing in the session's status or the Mac's file list says so,
  as S-042 was in Process Files.
- **Where:** ledger `P-33`; `Capture/LiveCaptureProcessor.swift` `computeTags`; `Tagging/TagGenerator.swift`
  `generateTagsReporting`.
- **Would confirm it:** the Live Capture recovery driver's injected transport answering one segment's tagging call
  with a 500: the staged document has no subject tags and no status line or row names it.
- **Would clear it:** the session names the document, or a failed call holds the segment for retry.
- **Status:** `cleared` — fixed by `W49.proc-fix-s045`; regression `ArchiveProcessor/scripts/repro-live-tagging-failure.sh`; [`evidence/processor/W49.proc-fix-s045.md`](evidence/processor/W49.proc-fix-s045.md); [reproduction](evidence/processor/W49.proc-s045-verify.md)
- **History:**
  - 2026-11-20 W49.proc-fix-s042 — raised.
  - 2026-11-21 owner walkthrough (call 30) — verification queued as `W49.proc-s045-verify`; standing authorization for all bug suspects, phase rule 5a retained.
  - 2026-11-21 W49.proc-s045-verify — Codex gpt-6.2-sol reproduced on baseline `7252c39b`. After one
    HTTP 500 and one successful control, both PDFs filed with OCR text. The refused one kept its date and
    Unread tags and had no model subjects. The Processing row showed success and no error. Finish said
    “Finalized 1 collection · 2 files moved.” without a warning.
  - 2026-11-24 W49.proc-s045-check — Claude Opus 5.5 confirmed it at `645c7845`. The refused PDF's Finder tags,
    read with `xattr`, were 1918 / 3 March / Unread, its OCR text was intact and no record noted the failure. Filed `W49.proc-fix-s045`.
  - 2026-11-26 W49.proc-fix-s045 — fixed: the refused document's row names its failed tagging call with the reason, and
    Finish adds a ⚠️ note naming `000002 S045.pdf` with `HTTP 500`; the control stays clean. The PDF is filed as before.


### S-046 · "Review document segmentation" changes nothing on a fresh Process Files run

- **Raised:** 2026-11-20 · W49.proc-suspects-filing · while reproducing S-017.
- **Suspected behaviour:** both fresh paths pass a literal `reviewDocumentSegmentation: false` to
  `performCollectionSegmentation` (`OCR/OCRProcessor+Pipeline.swift:3621`, `OCR/OCRProcessor+OCR.swift:254`); only the
  two resume paths pass the stored setting (`:1831`, `:2243`). The Settings help promises "Pause after OCR to review
  and correct each page's classification … before tagging" (`Views/SettingsPanels/SettingsDocumentsPanel.swift:100-106`).
  On a fresh run the whole-run review comes whatever the toggle says, and the per-collection review it switches never
  appears; on a resume it does. `verification/processor.md` P-32 already notes the toggle is forced off.
- **Where:** ledger `P-32`.
- **Seen:** `ArchiveProcessor/scripts/repro-suspects-filing.sh s017-images-toggle`: Automatic + Collection ID, toggle on
  and off, raised the same gates (whole-run review, box/folder confirmation, final review).
- **Would confirm it:** observe the same review sequence on two fresh user-started runs with the Documents switch
  on and off. The owner chooses whether the whole-run review should remain required or be explicitly skippable.
- **Would clear it:** fresh document review defaults on and an explicit off skips the before-tagging review.
  Owner call 31 approved this behavior. Shipped as `W49.proc-s046-review-toggle`.
- **Status:** `fixed` — [scratch VM evidence and separate confirmation](evidence/processor/W49.proc-s046-verify.md).
- **History:**
  - 2026-11-20 W49.proc-suspects-filing — raised.
  - 2026-11-21 owner walkthrough (call 30) — verification queued as `W49.proc-s046-verify`; standing authorization for all bug suspects, phase rule 5a retained.
  - 2026-11-21 W49.proc-s046-verify — Codex gpt-6.2-sol reproduced at `d1b38279`. Both switch values led
    to the same whole-run per-page review, box/folder confirmation, final tagging review and collection
    name confirmation. Both finished without a per-collection review. The whole-run review was introduced
    deliberately in `a6da4e62`, so the behavior choice goes to the owner.
  - 2026-11-23 W49.proc-s046-check — a separate Codex gpt-6.2-sol VM run under the owner override confirmed
    the same sequence at `df7f295d`. Both switch values reached Done with six succeeded and zero failed.
  - 2026-11-23 W49.proc-s046-review-toggle — the switch defaults on and an explicit off skips the fresh
    whole-run review. The other review stages still apply.


### S-047 · Windows that split a letter the OCR read as one document drop its enclosure's `Sent With`

- **Raised:** 2026-11-20 · W49.proc-suspects-filing · while reproducing S-031.
- **Suspected behaviour:** a relation survives the window stage only if the cover's page sequence matches the OCR's own
  boundaries (`Tagging/DocumentSegmenter.swift:102-109`). When the windows split the letter, the enclosure is still a
  document of its own but loses `enclosureOf`, so it gets no `Sent With`. That is the safe side (never a wrong date),
  and may be intended by the "never inferred from adjacency" rule (`:11-16`).
- **Where:** ledger `P-28`, `P-30`.
- **Seen:** `SegmentationReviewTestDriver` §9b (`repro-suspects-filing.sh s031-window`): folder, a two-page letter,
  its enclosure marked `[enclosure]`, a document; windows answering "new" between the letter's two pages; the
  enclosure's cover is none.
- **Would confirm it:** the owner's call that Processor should ask which segment is the actual cover when the
  window splits it.
- **Would clear it:** a ruling that a changed cover boundary drops the relation by design.
- **Status:** `fixed` — W49.proc-s047-cover-select: document review names the cover (owner call 33).
  [Scratch evidence](evidence/processor/W49.proc-s047-verify.md).
- **History:**
  - 2026-11-20 W49.proc-suspects-filing — raised.
  - 2026-11-21 owner walkthrough (call 30) — verification queued as `W49.proc-s047-verify`; standing authorization for all bug suspects, phase rule 5a retained.
  - 2026-11-21 W49.proc-s047-verify — Codex gpt-6.2-sol reproduced at `d1ec616d`. The control
    points to the two-page letter. The window split leaves the marked enclosure separate with no cover.
    W37 deliberately drops proposals when cover pages change. The window vote gives only a boundary, so
    keeping a relation after a split would need confirmation of the actual cover.
  - 2026-11-24 W49.proc-s047-check — Claude Opus 5.5 confirmed at `732f5920`: both drivers passed, 9b again left
    the enclosure with no cover, and the code trace matches (provisional cover page 3 fails the `[page-2, page-3]`
    baseline). Owner call 33 filed as `W49.proc-s047-cover-select`.
  - 2026-11-26 W49.proc-s047-cover-select — fixed: a "Sent with:" choice in document review; drivers §9a-e and §5c,
    VM `testEnclosureCoverChosenInReview`.


### S-048 · Adding a file Process Files already lists adds it again

- **Raised:** 2026-11-20 · W49.proc-suspects-filing · code reading (the half of S-028 the intake change left).
- **Suspected behaviour:** `add()` appends the intake's files with no de-duplication (`Views/OCRView.swift:1520-1523`),
  so dropping or choosing a file already in the list lists it twice, and a run would read it, pay for it and file it
  twice.
- **Where:** ledger `P-22`.
- **Would confirm it:** in the VM, add the same scratch photo twice through the real window and count the rows (or
  the run's outputs).
- **Would clear it:** one row, or a de-duplication before the run starts.
- **Status:** `fixed` — shipped in `W49.proc-fix-s048` (`4da10f8f`, 2026-11-24).
  [Scratch evidence](evidence/processor/W49.proc-s048-verify.md).
- **History:**
  - 2026-11-20 W49.proc-suspects-filing — raised.
  - 2026-11-21 owner walkthrough (call 30) — verification queued as `W49.proc-s048-verify`; standing authorization for all bug suspects, phase rule 5a retained.
  - 2026-11-21 W49.proc-s048-verify — Codex gpt-6.2-sol reproduced at `1f5cc337`. Choosing twice or choosing
    then dropping the same photo produced two rows and two OCR requests. One add produced one request.
    Each run left one PDF and used only the guest loopback gateway.
  - 2026-11-24 W49.proc-s048-check — Claude Opus 5.5 confirmed at `0a954a3e`: both routes gave two rows of the one
    file in the folder and two OCR requests with identical image digests; one add gave one. The duplicate runs now
    stop at catalogue filing ("The preservation copy could not be verified") with no PDF. Fix: `W49.proc-fix-s048`.

### S-049 · The Processor README says a chosen folder is read only at its top level

- **Raised:** 2026-11-20 · W49.proc-suspects-filing · reading docs while checking S-028.
- **Suspected behaviour:** `ArchiveProcessor/README.md:282` says "Directory selection — adds the images in the selected
  folder (for now only its top level: images in sub-folders are not picked up)", but since `W47.ct-processor-intake` the
  app asks whether to read the folders inside. A user reading the README would not expect the question.
- **Where:** ledger `P-22`.
- **Would confirm it:** the README line beside `Views/OCRView.swift:1505-1543`.
- **Would clear it:** the README describes the question.
- **Status:** `cleared` — corrected in `ArchiveProcessor/README.md` (W49.proc-s049-verify).
- **History:**
  - 2026-11-20 W49.proc-suspects-filing — raised.
  - 2026-11-21 owner walkthrough (call 30) — verification queued as `W49.proc-s049-verify`; standing authorization for all bug suspects, phase rule 5a retained.
  - 2026-11-21 W49.proc-s049-verify — confirmed the old README wording against baseline `37dbe229`.
    `OCRView.admit` asks the question for a folder with subfolders, and `OCRView.answer` passes the choice to
    `ProcessFilesTree.collect`. The README now describes both choices.


### S-050 · Resuming an interrupted (non-batch) run also skips the per-page review and the box/folder confirmation

- **Raised:** 2026-11-20 · W49.proc-suspects-filing · code reading, beside S-035.
- **Suspected behaviour:** `OCRProcessor.resumeRun` in `OCRProcessor+Pipeline.swift` segments without the
  per-page dialog or the box/folder confirmation. It then calls `performAutomaticTaggingWithReview`, where
  the user can still reclassify pages.
- **Where:** ledger `P-32`, `P-37`, `P-40`.
- **Would confirm it:** a real Process Files run under Automatic, interrupted at its first review and resumed
  through the app after relaunch. Compare the visible stages with the document review setting saved on and off.
- **Would clear it:** Resume presents each applicable review unless the user explicitly skipped it (owner call 30).
- **Status:** `fixed` — W40.fix-processor-resume-reviews: Resume Run shows the whole-run page review unless it was
  turned off at Start, and the box/folder confirmation. [VM evidence](evidence/processor/W49.proc-s050-verify.md#fix-verification-w40fix-processor-resume-reviews).
- **History:**
  - 2026-11-20 W49.proc-suspects-filing — raised.
  - 2026-11-21 owner walkthrough (call 30) — verification queued as `W49.proc-s050-verify`; Resume should omit only explicitly skipped reviews (also S-035).
  - 2026-11-21 W49.proc-s050-verify — Codex gpt-6.2-sol reproduced at `5cd1bd29`. Both resumed runs bypassed
    the whole-run page review and label confirmation, then opened final tagging review. Only a saved On opened
    the later per-collection review, even when the live setting had been changed. Both reused all six OCR results.
  - 2026-11-24 W49.proc-s050-check — Claude Opus 5.5 independently reproduced at `1d4a91e1` on a fresh guest
    run, with the same review sequence and six OCR calls in both cases; ordinary Resume joins the S-035 fix.
  - 2026-11-25 W40.fix-processor-resume-reviews — fixed with S-035 in the shared post-OCR stages; the journey now
    asserts the call 30 sequence (saved on: page review, labels, final review; saved off: labels, final review).


### S-051 · A batch create refused outright is reported as an uncertain submission

- **Raised:** 2026-11-20 · W49.proc-suspects-money · seen in a run (the S-026 batch case).
- **Suspected behaviour:** the stand-in answered the Gemini batch create with a 401, and the run ended "Batch
  submission outcome is uncertain. No server job was acknowledged, but a create whose reply was lost may still have been
  accepted. The recovery journal was kept", though a 401 is a reply, and it says the create was refused. The kept journal
  then asks the user to resume or dismiss a batch that cannot exist.
- **Where:** `OCR/OCRProcessor+OCR.swift` batch submission (W49.proc-quit-waits-batch-submit's uncertain-outcome path).
- **Would confirm it:** a submission answered 4xx with no batch ID, its status line and whether the journal is kept.
- **Would clear it:** only a lost or cut-off reply is reported as uncertain.
- **Status:** `cleared` — fixed by W49.proc-fix-s051. [Scratch evidence and regression](evidence/processor/W49.proc-s051-verify.md).
- **History:**
  - 2026-11-20 W49.proc-suspects-money — raised.
  - 2026-11-21 owner walkthrough (call 30) — verification queued as `W49.proc-s051-verify`; standing authorization for all bug suspects, phase rule 5a retained.
  - 2026-11-21 W49.proc-s051-verify — Codex gpt-6.2-sol reproduced the full 401 separately from the original Claude Opus 5.5 run. The 401 and the cut-off 200 both kept a journal with zero acknowledged IDs and showed the same warning and pending-batch banner.

  - 2026-11-22 W49.proc-fix-s051 — the 401 showed its reason and cleared the empty journal. The
    cut-off reply, blank job ID and 503 kept recovery. Scratch contracts verified that a later
    refusal preserves acknowledged jobs and a first refusal preserves completed mixed PDF work.

### S-052 · Label reads that fail are counted as read

- **Raised:** 2026-11-20 · W49.proc-suspects-messages · seen in a run (the S-029 case).
- **Suspected behaviour:** both box/folder label reads through the gateway were answered 500, yet the run summary said
  "2 box or folder labels read through the gateway (GPT 5.6 Luna), $0.0000." and gave no "read nothing" warning. A user
  reads that as two labels read.
- **Where:** `Capture/ContainerLabelCapture.swift` `spendNote` (counts calls) and `warningNote`.
- **Would confirm it:** a run whose label calls all fail; read the summary and the container file's markers.
- **Would clear it:** the summary says the reads failed, or counts only answered calls.
- **Status:** `cleared` — fixed by W49.proc-fix-s052. [Scratch evidence and regression](evidence/processor/W49.proc-s052-verify.md).
- **History:**
  - 2026-11-20 W49.proc-suspects-messages — raised.
  - 2026-11-21 owner walkthrough (call 30) — verification queued as `W49.proc-s052-verify`; standing authorization for all bug suspects, phase rule 5a retained.
  - 2026-11-21 W49.proc-s052-verify (Codex gpt-6.2-sol, `43501730`) — independently repeated the
    HTTP 500 label replies seen by Claude Opus 5.5. The summary still counted two gateway reads.
    Vision supplied Box 17 and the blank folder produced an empty marker and a local warning.
  - 2026-11-21 W49.proc-fix-s052 — Process Files counts only labels with a usable gateway field, reports
    failed attempts separately, and charges each attempt as before.


### S-053 · The label reader asks any gateway for GPT 5.6 Luna

- **Raised:** 2026-11-20 · W49.proc-suspects-messages · seen in a run (the S-025 case).
- **Suspected behaviour:** with the gateway set to OpenAI by "Fill in OpenAI preset", a box label read went to
  api.openai.com naming `gpt-5.6-luna` (`max_tokens: 1200`, `reasoning_effort: low`). A gateway that does not serve that
  model fails every label read. The S-052 fix reports these as failed attempts. This check covers whether
  the reader can detect and explain the unavailable model.
- **Where:** `Capture/ContainerLabelCapture.swift` (the label reader's gateway call).
- **Would confirm it:** the label read against a gateway that does not list the model; read its reply and the summary.
- **Would clear it:** the reader uses a supported configured route or tells the operator that the label model
  is unavailable, with failed attempts excluded from the successful label count.
- **Status:** `cleared` — fixed by W49.proc-fix-s053. [Scratch evidence and regression](evidence/processor/W49.proc-s053-verify.md).
- **History:**
  - 2026-11-20 W49.proc-suspects-messages — raised.
  - 2026-11-21 owner walkthrough (call 30) — verification queued as `W49.proc-s053-verify`; standing authorization for all bug suspects, phase rule 5a retained.
  - 2026-11-21 W49.proc-s053-verify (Codex gpt-6.2-sol, `85f7a7a8`) — independently captured
    the request first observed by Claude Opus 5.5 (`08f85025`) and reproduced the refusal
    on a gateway without Luna. Two page transcriptions succeeded. Both label attempts were
    refused with HTTP 404 `model_not_found` and counted as failures without a diagnosis.
  - 2026-11-21 W49.proc-fix-s053 — Process Files explains the gateway's explicit model refusal once in
    the summary and keeps Vision proposals and the S-052 counts and charges.

### S-054 · The segmentation chooser preselects a ChatGPT approach with no key

- **Raised:** 2026-11-25 · W49.proc-settings-redesign-core · seen in a run of `scripts/test-segmentation-chooser.sh`.
- **Suspected behaviour:** check 6 fails on pristine `origin/main` 9a79dd98 (built and run 2026-11-25, Claude Opus 5.5):
  "no Gemini key, nothing saved: GLM-5.3 Flash got openai want glm". With no Gemini key and nothing saved, the
  approach the app preselects is an OpenAI one where the measured table wants GLM-5.3 Flash, so a new user's first
  run could be offered a route they cannot run, or a different one from the measured pick.
- **Where:** `Segmentation/SegmentationChooser.swift` (`SegmentationRoutes.currentPreselecting`, `SegmentationApproach.preselect`)
  and `Segmentation/SegmentationChooserTestDriver.swift` check 6.
- **Would confirm it:** the same check on a fresh build of main, and the preselected approach read in a scratch
  defaults domain with no Gemini key.
- **Would clear it:** the check's expectation is stale (the measured table changed) and the preselection is the
  intended one; the driver is updated to the table.
- **Status:** `cleared` (driver updated to table) — verified independently by Gemini (`W49.proc-s054-verify`, 2026-11-27).
- **History:**
  - 2026-11-25 W49.proc-settings-redesign-core — raised; the same failure on the item's branch and on pristine main.
  - 2026-11-27 W49.proc-s054-verify (Gemini) — reproduced on pristine `origin/main` (`a1d2414b`): `scripts/test-segmentation-chooser.sh` failed only on check 6 (`got openai want glm`). Cleared: `noGemini` in check 6 sets `hasOpenAIKey: true` (so ChatGPT IS runnable), and commit `52d8295f` (`W49.proc-pipeline-prune-apply`, owner call `W49.proc-pipeline-prune-ok 4`) changed segmentation ties to the 2.0-point practical floor only (`settings-routes-app.json` has `chatgpt-gpt6.1-sol` 90.2% vs `glm5.3-flash` 82.8%, `delta: 7.38`, `tie: false`; vs `claude-sonnet5.5` 88.9%, `delta: 1.23`, `tie: true`, cheaper at `$14.51` vs `$16.93`/1,000 pages) without updating check 6's pre-prune expectation. Updated `SegmentationChooserTestDriver.swift` check 6 to expect `.openai` for `noGemini` and added a `noGeminiNoOpenAI` check verifying `.claude` is picked (never `.openai`) when no OpenAI key or ChatGPT plan exists. `scripts/test-segmentation-chooser.sh` now ALL PASS.

### S-055 · Notes publishes a change from within a view update

- **Raised:** 2026-11-26 · W40.d11 · seen in the VM's XCUITest logs (macOS 27.2 guest, Debug).
- **Suspected behaviour:** SwiftUI logs "Publishing changes from within view updates is not allowed, this will cause
  undefined behavior" while Notes runs `NotesPolishUITests.testDoubleClickOnARowFocusesTheEditor` and
  `.testDuplicateFromTheRowMenuAndInfoSection` (the main-branch run of 2026-11-26 01:52) and
  `IntegrationJourneyUITests.testD11_ProcessorOutputSourceBlock`. Some `@Published` property is set while a view's
  body or an update is being computed. SwiftUI may then drop or repeat that change, so a selection, a focus or an
  inspector value can show stale state. No wrong behaviour was seen in these tests; the warning is the only sign.
- **Where:** `ArchiveNotes/macOS/Sources/ArchiveNotes/Editor/MarkdownEditorView.swift` (`makeNSView` / `updateNSView` -> `textViewDidChangeSelection` -> `FormattingContext.updateState()`), `Editor/EditorFormatting.swift` (`@Published var state`), and `Views/NotesWindowAccessor.swift` (`updateNSView` calling `onWindow` / `configureWindow` synchronously).
- **Would confirm it:** a breakpoint or `os_log` on SwiftUI's warning in a Notes Debug build in the VM (one of the
  tests above), naming the property and the view update that sets it.
- **Would clear it:** the warning comes from a system view or the test harness, not from Notes' own state.
- **Status:** `fixed` — verified and fixed in `W49.notes-s055-verify` (2026-11-27, Gemini).
- **History:**
  - 2026-11-26 W40.d11 — raised; seen on main and on the item's branch, which changes only tests in Notes.
  - 2026-11-27 W49.notes-s055-verify (Gemini) — reproduced on pristine `origin/main` (`6e03da12`) in the macOS 27.2 Tart VM (`NotesPolishUITests`: 2 runtime warnings in both `xcuitest.log` and `uitest.xcresult`, each firing immediately on `selectItem(uuid:)`). Root cause: `MarkdownEditorView.makeNSView`/`updateNSView` installed or replaced the text storage (`textView.string = …`, `replaceStyledDocument(with:)`, `selectedRanges = …`), which synchronously triggered `Coordinator.textViewDidChangeSelection` → `FormattingContext.updateState()`, unconditionally publishing `@Published var state` from inside a SwiftUI view update; `NotesWindowAccessor.updateNSView` also called `onWindow` (`configureWindow`, mutating `@State` properties) synchronously instead of deferring like `makeNSView`. Fix: track `isInViewUpdate` in `MarkdownEditorView.Coordinator` and coalesce-defer `formattingContext?.updateState()` via `DispatchQueue.main.async` whenever `isInViewUpdate || isApplyingProgrammaticChange`, change-guard `FormattingContext.updateState()` (`if state != next { state = next }`), and defer `NotesWindowAccessor.updateNSView`'s `onWindow(w)` via `DispatchQueue.main.async`. Re-ran `NotesPolishUITests` in the macOS 27.2 VM: 2/2 PASS with `runtimeWarnings: []` (0 warnings in both `xcuitest.log` and `uitest.xcresult`).

### S-056 · A held output still held after three write passes is dropped while its page counts as a success

- **Raised:** 2026-11-26 · W49.proc-arch-review-gate-b · code reading (Fable reviewer, confirmed by Claude Opus 5.5).
- **Suspected behaviour:** `materializeDeferredOutputs` writes held outputs in at most three passes; a Retry that
  lands during a pass is held again. An output still held after the third pass is cleared from `outputURLMap` and
  `deferredOutputs` without `recordFileFailure`, so the job stays `.succeeded`, `completeRun` counts it and the run
  says it finished while that page has no PDF.
- **Where:** `OCR/OCRProcessor+PostOCRFinalizer.swift` `materializeDeferredOutputs` (the "Backstop" loop).
- **Would confirm it:** a `DeferredOutputContract` case that re-holds one output in each of three passes (a fake
  Retry per pass), then reads the job status, the run's failed-file count and the output folder.
- **Would clear it:** the job is marked failed or re-written by some later step, or a re-hold cannot happen after
  the first pass.
- **Status:** `fixed` — verified and fixed by Gemini (`W49.proc-s056-verify`, 2026-11-27).
- **History:**
  - 2026-11-26 W49.proc-arch-review-gate-b — raised (failure class 5, silent failure).
  - 2026-11-27 W49.proc-s056-verify — confirmed and fixed in `materializeDeferredOutputs` backstop (`recordOutputWrite(OutputWriteOutcome(success: false), ...)` fails the job and records `failedFiles`); regression test added in `DeferredOutputContract.swift` (`scripts/test-deferred-output.sh` ALL PASS).

### S-057 · A single-file Retry after a run decides its Preservation Copy from today's setting, not the run's

- **Raised:** 2026-11-26 · W49.proc-arch-review-gate-b · code reading (Fable reviewer, confirmed by Claude Opus 5.5).
- **Suspected behaviour:** the standalone branch of `retryOne` calls `beginCatalogueRun(outputRoot:sources:)` with no
  `keepPreservationCopies:`, so it falls back to `SettingsLayerStore.shared.keepsPreservationCopies`. Every other
  route passes the run's frozen value (`ResolvedRunConfig.keepPreservationCopies`, W49.proc-settings-config-unify).
  Changing the setting after a run and then retrying one failed page files that page unlike the rest of its run.
- **Where:** `OCR/OCRProcessor+Pipeline.swift` `retryOne` (standalone `beginCatalogueRun` call);
  `OCR/OCRProcessor+Catalogue.swift` `beginCatalogueRun`.
- **Would confirm it:** a scratch run with copies off, the setting turned on, one page retried: a Preservation Copy
  appears for that page only.
- **Would clear it:** `activeRunConfig`'s value reaches `beginCatalogueRun` some other way.
- **Status:** `fixed` — verified and fixed by Gemini (`W49.proc-s057-verify`, 2026-11-27).
- **History:**
  - 2026-11-26 W49.proc-arch-review-gate-b — raised (failure class 1, multi-path drift).
  - 2026-11-27 W49.proc-s057-verify — confirmed and fixed in `OCRProcessor+Pipeline.swift` `retryOne` (passes `keepPreservationCopies: effectiveRunConfig.keepPreservationCopies`); bidirectional regression test added in `DeferredOutputContract.swift` (`scripts/test-deferred-output.sh` ALL PASS).

### S-058 · A managed page-reader download keeps running after the Processor quits

- **Raised:** 2026-11-26 · W49.proc-arch-review-gate-b · code reading (Fable reviewer, confirmed by Claude Opus 5.5).
- **Suspected behaviour:** `applicationWillTerminate` stops `ManagedGemma` and `LocalModelSupervisor.stopAll()`, but
  `ManagedLocalOCR.installations` (the `uv pip install` and the up-to-6 GB `download` children run through
  `LocalAgentClient.runAsync`) are cancelled only by the user's Cancel. Quitting mid-download leaves the child running,
  reparented; on relaunch the model shows as partial and a new Download can start a second downloader into the same
  store beside it.
- **Where:** `ProcessorAppDelegate.swift` `applicationWillTerminate`; `LocalModels/ManagedLocalOCR.swift`
  `installations`, `cancel`.
- **Would confirm it:** a headless scratch download with a stub downloader that sleeps; quit the app; the stub is
  still alive (`pgrep`).
- **Would clear it:** the child is in the app's process group or watches its parent and exits.
- **Status:** `fixed` — verified and fixed by Gemini (`W49.proc-s058-verify`, 2026-11-27).
- **History:**
  - 2026-11-26 W49.proc-arch-review-gate-b — raised (failure class 2, uncoordinated subprocess).
  - 2026-11-27 W49.proc-s058-verify — confirmed and fixed: `ManagedLocalOCR.cancelAll()` called in `ProcessorAppDelegate.applicationWillTerminate`, and `LocalModelSupervisor.stopAll()` synchronously cancels `activeInstallCanceller` (`LocalAgentClient.runAsync` accepts the tracked `ProcessCanceller`); regression test added in `ManagedLocalOCRContract.swift` (`scripts/test-local-models.sh` ALL PASS).

### S-059 · The handwriting placer can run beside a resident managed page reader (about 14–16 GB)

- **Raised:** 2026-11-26 · W49.proc-arch-review-gate-b · code reading (Fable reviewer, confirmed by Claude Opus 5.5).
- **Suspected behaviour:** `HandPlacer.run` (VisionOCRKit) launches its own PyTorch process and coordinates only through
  VisionOCRKit's reader slots, which `LocalModelSupervisor` never takes. In Live Capture with a managed reader
  (Qwen3.5 9B, about 9 GB, kept for 300 s after each page) and "Place handwritten text on the page image" on, a hand
  page's placement (4.6–6.8 GB) runs while the reader is resident: swap, then the placer stopped by `ModelGuard` or the
  reader unloaded and reloaded. Placement is off by default since W49.proc-pipeline-prune-apply.
- **Where:** `packages/VisionOCRKit/Sources/VisionOCRKit/HandPlacer.swift` `run`; `LocalModels/LocalModelSupervisor.swift`
  (`scheduleIdle`, `keepAliveLiveCapture`); `PDFGenerator.swift` `HandPlacer.place` calls.
- **Would confirm it:** a memory trace of one Live Capture hand page with both on (under the heavy lock), or a test
  that the supervisor's worker is resident when `HandPlacer.place` starts.
- **Would clear it:** the placer waits for, or evicts, the supervisor's worker by some path not seen.
- **Status:** `fixed` — verified and fixed independently by Gemini (`W49.proc-s059-verify`, 2026-11-27).
- **History:**
  - 2026-11-26 W49.proc-arch-review-gate-b — raised (failure class 2, memory).
  - 2026-11-27 W49.proc-s059-verify (Gemini) — confirmed both `PDFGenerator.handPlacement` and `ReOCRLayer.make` invoked `HandPlacer.place` directly without coordinating with `LocalModelSupervisor`, allowing PyTorch placement (4.6–6.8 GB) to run beside a resident Live Capture MLX worker (~9 GB). Added `LocalModelSupervisor.withExternalModel` and off-main bridge `LocalModelSupervisor.runExternalModelSync` (waits for active reads/stages, unloads any resident MLX worker and drains its exit before running the external model, holds the supervisor turn until placement finishes, and propagates cancellation/quit), and routed both `PDFGenerator.handPlacement` and `ReOCRLayer.make` through it. Pinned in `LocalModelSupervisorContract` checks 11 and 11b (`scripts/test-local-models.sh` + `check-local-model-seam.sh` ALL PASS).

### S-060 · A resumed paid batch can take phone quality ratings left from an earlier Live hand-off

- **Raised:** 2026-11-26 · W49.proc-arch-review-gate-b · code reading (Fable reviewer, confirmed by Claude Opus 5.5).
- **Suspected behaviour:** `resumeBatch` plans with `phoneGroupsApply: false` and resets segments, but never clears
  `preGroupedQualities`; `applyCaptureQualityTags` and `catalogueQuality` index it by job position. In one app session,
  a staged Live hand-off followed by Resume of an interrupted batch gives the batch's pages the hand-off's Q ratings,
  in Finder tags and the catalogue record.
- **Where:** `OCR/OCRProcessor+Pipeline.swift` `resumeBatch`; `OCR/OCRProcessor+Tagging.swift` `applyCaptureQualityTags`;
  `OCR/OCRProcessor+Catalogue.swift` `catalogueQuality`.
- **Would confirm it:** a driver case: set `preGroupedQualities`, resume a scratch batch journal, read the tags.
- **Would clear it:** the arrays are cleared on the way into `resumeBatch`.
- **Status:** `fixed` — verified and fixed independently by Gemini (`W49.proc-s060-verify`, 2026-11-27).
- **History:**
  - 2026-11-26 W49.proc-arch-review-gate-b — raised (failure class 1, multi-path drift).
  - 2026-11-27 W49.proc-s060-verify (Gemini) — confirmed `applyResumeConfig` (used by `resumeBatch` and legacy `resumeRun`) left all 6 `preGrouped*` arrays intact on the shared controller. Cleared `preGroupedBoundaries`, `preGroupedTypes`, `preGroupedQualities`, `preGroupedYears`, `preGroupedMonths`, and `preGroupedSubjects` in `applyResumeConfig`; added regression check in `BatchPollCancelContract.swift` (`scripts/test-batch-resume.sh` ALL PASS).

### S-061 · Improve OCR rewrites page 2 in one column whatever the collection's text-column setting

- **Raised:** 2026-11-26 · W49.proc-arch-review-gate-b · code reading (Fable reviewer, confirmed by Claude Opus 5.5).
  Pre-existing at `ccbadd87`; the delta reworked this path (W49.proc-reocr-preservation, W49.proc-item-fields-rerun).
- **Suspected behaviour:** `ReOCRPairs.replacementPage` calls `PDFGenerator.textPageData` without `textColumns`
  (default 1); the fresh write passes the run's `textColumns`. A two- to four-column collection gets a one-column
  page 2 after Improve OCR.
- **Where:** `ReOCR/ReOCRPairs.swift` `replacementPage`; `ReOCR/ReOCRJob.swift` `start`; `ReOCR/ReOCRDialogModel.swift`.
- **Would confirm it:** Improve OCR on a scratch two-column output; read page 2's layout.
- **Would clear it:** the replacement page is laid out elsewhere with the collection's columns.
- **Status:** `fixed` — verified and fixed independently by Gemini (`W49.proc-s061-verify`, 2026-11-27).
- **History:**
  - 2026-11-26 W49.proc-arch-review-gate-b — raised (failure class 1, multi-path drift).
  - 2026-11-27 W49.proc-s061-verify (Gemini) — confirmed `ReOCRPairs.replacementPage`, `ReOCRJob.start`, and `ReOCRDialogModel` omitted `textColumns` (always defaulting to 1). Threaded clamped `textColumns` from `DefaultsKeys.textColumns` through `ReOCRDialogModel` → `ReOCRJob.start` → `ReOCRPairs.replacementPage` → `PDFGenerator.textPageData`. Added 1-column vs 2-column layout geometry check in `ReOCRPairsTestDriver.swift` (`scripts/test-reocr-pairs.sh` and `test-reocr-job.sh` ALL PASS).

### S-062 · Subject-list edits in Settings ▸ Output are not recorded for the other apps, and a failed record can go unsaid

- **Raised:** 2026-11-26 · W49.proc-arch-review-gate-b · code reading (Fable reviewers, confirmed by Claude Opus 5.5).
- **Suspected behaviour:** (a) Settings ▸ Output offers "Edit or import…" (the free-text `TagVocabularySheet`, and CSV
  import) beside "Tags Window" for the same subject list (`DefaultsKeys.tagVocabulary`). The window records a rename
  or merge in `tag-changes.json`; the text sheet does not, so a spelling fixed there never reaches the Reader or Notes.
  (b) `ProcessorTagsController.write` shows a failed record's note only if `generation` is unchanged, and the next
  change bumps it, so a second change made before the first write ends hides "The other apps were not told…".
- **Where:** `Views/Settings/SettingsOutputTab.swift` `filingSection`, `TagVocabularySheet`; `Tagging/ProcessorTagsWindow.swift` `perform`, `replay`, `write`.
- **Would confirm it:** (a) a rename typed in the text sheet leaves no entry in a scratch archive's `tag-changes.json`;
  (b) a driver with a failing first record and a second change queued behind it.
- **Would clear it:** (a) the text sheet is meant as a whole-list replacement and says so; (b) the note is kept.
- **Status:** `fixed` — verified and fixed independently by Gemini (`W49.proc-s062-verify`, 2026-11-27).
- **History:**
  - 2026-11-26 W49.proc-arch-review-gate-b — raised (failure classes 3 and 5).
  - 2026-11-27 W49.proc-s062-verify (Gemini) — confirmed both halves: (a) `TagVocabularySheet` and the Output tab help text now state explicitly that free-text/CSV editing replaces the subject list for future runs without telling Reader or Notes, and offer a direct "Tags Window" button for cross-suite renames/merges/removals; (b) `ProcessorTagsController.write` separates `.ok`/`.noArchive`/`.failed` outcomes, never drops failed record writes when `generation` advances, preserves `writeFailures` across subsequent edits until `windowAppeared()`, and populates `step.archives` before writing so Undo still withdraws partial multi-archive writes. Added regression check in `NetworkSessionTestDriver.swift` (`scripts/test-network-session.sh` and `scripts/test-settings-tabs.sh` ALL PASS).

### S-063 · Processor catalogue records spell the item type `Box` / `Folder`, not the catalogue's `box` / `folder`

- **Raised:** 2026-11-27 · W49.corpus-adoption-tool · code reading while mapping adopted facts.
- **Suspected behaviour:** `SPEC/catalogue.md` gives `box` and `folder` as the item-type vocabulary, and the Reader's
  Inspector and `CatalogueEdit` write only those. `ProcessorCatalogueRecord.documentFields` and `applySourceTags`
  write `ItemType.rawValue`, which is `Box` / `Folder`. The Reader reads it case-insensitively, so the display may
  be right, but a consumer that compares the catalogue value exactly (an export, Notes, Zotero, a filter) can treat
  Processor output and Reader edits as two different types.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ProcessorCatalogueRecord.swift` `documentFields`,
  `applySourceTags`; `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/OCRProcessor+Catalogue.swift` L311.
- **Would confirm it:** a Processor Box capture filed on a scratch root whose companion's `fields.itemType.value` is
  `Box`, and a consumer that compares it exactly and misses it.
- **Would clear it:** every consumer compares case-insensitively and the SPEC says either spelling is valid.
- **Status:** `fixed` — verified and fixed independently by Gemini (`W49.proc-s063-verify`, 2026-11-27).
- **History:**
  - 2026-11-27 W49.corpus-adoption-tool — raised. The adoption tool writes `box` / `folder`.
  - 2026-11-27 W49.proc-s063-verify (Gemini) — reproduced on scratch pre-OCRed Copy Source Tags (`"Box"`), `ProcessorCatalogueRecord.documentFields` (`"Box"`/`"Folder"`), and fresh Process Files Box/Folder filing (`OCRProcessor+Catalogue.swift` L311, third site also writing `ItemType.rawValue`). Fixed all three sites to emit lowercased `"box"` / `"folder"` matching `SPEC/catalogue.md` and `CatalogueEdit`; regression checks added in `TextLayerTestDriver.swift` (checks 8 and 9).

### S-064 · Fields copied by Copy Source Tags have origin `import`, which no catalogue edit accepts

- **Raised:** 2026-11-27 · W49.corpus-adoption-tool · Tier-2 review of the adoption tool (Claude Opus 5.5 reviewer).
- **Suspected behaviour:** `ProcessorCatalogueRecord.applySourceTags` writes every copied fact with origin `import`.
  `SPEC/catalogue.md` names the origin `imported`, and `CatalogueEdit.apply` refuses any field whose origin is not
  `user`, `model` or `imported` (`unsupportedFieldData`). A date, type, subject, read state or quality copied from a
  pre-OCRed PDF's tags then cannot be corrected or checked in the Reader.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ProcessorCatalogueRecord.swift` `applySourceTags`;
  `packages/ArchiveCore/Sources/ArchiveCore/Catalogue/CatalogueEdit.swift` `apply`.
- **Would confirm it:** a pre-OCRed scratch PDF with a date tag filed with Copy Source Tags; a `CatalogueWriter.save`
  of a new date for it fails with `unsupportedFieldData`.
- **Would clear it:** the save succeeds.
- **Status:** `fixed` — verified and fixed independently by Gemini (`W49.proc-s064-verify`, 2026-11-27).
- **History:**
  - 2026-11-27 W49.corpus-adoption-tool — raised. The adoption tool writes `imported`.
  - 2026-11-27 W49.proc-s064-verify (Gemini) — reproduced end-to-end on a scratch pre-OCRed PDF filed with Copy Source Tags: all copied fields had `origin: "import"` and `CatalogueWriter.save` failed with `unsupportedFieldData(document(..., documentDate))`. Changed all 7 origins in `ProcessorCatalogueRecord.applySourceTags` to `"imported"`; regression checks in `TextLayerTestDriver.swift` verify `origin == "imported"` and successful `CatalogueWriter.save` editing both `documentDate` and `itemType`.

### S-065 · Copy Source Tags takes a Decade over a Year

- **Raised:** 2026-11-27 · W49.corpus-adoption-tool · Tier-2 review of the adoption tool.
- **Suspected behaviour:** `SPEC/tag-format.md` has a Year supersede a Decade. `applySourceTags` reads
  `tags.decade ?? year`, so a file tagged `1957` and `1950s` is filed with the date `1950s`.
- **Where:** `ProcessorCatalogueRecord.swift` `applySourceTags`.
- **Would confirm it:** a scratch pre-OCRed PDF tagged `1957`, `1950s` filed with Copy Source Tags; its companion's
  `documentDate` is `1950s`.
- **Would clear it:** the companion reads `1957`.
- **Status:** `fixed` — verified and fixed independently by Gemini (`W49.proc-s065-verify`, 2026-11-27).
- **History:**
  - 2026-11-27 W49.corpus-adoption-tool — raised. The adoption tool reads the Year first.
  - 2026-11-27 W49.proc-s065-verify (Gemini) — reproduced end-to-end on a scratch pre-OCRed PDF tagged `1957` and `1950s`: the filed companion recorded `ArchiveDate(year: 1950, precision: .decade)`. Fixed `ProcessorCatalogueRecord.applySourceTags` (and `documentFields` `decisionDate` for consistency) to prefer `year` before `decade`; regression check in `TextLayerTestDriver.swift` verifies `1957` supersedes `1950s`.

### S-066 · Pages of a pre-OCRed or adopted PDF cannot be rotated in the Reader

- **Raised:** 2026-11-27 · W49.corpus-adoption-tool · Tier-2 review of the adoption tool.
- **Suspected behaviour:** a pre-OCRed PDF without Suite provenance is filed with page role `page`
  (`OCRProcessor+Catalogue` and the adoption tool alike), and `CatalogueEdit` offers a view rotation only for `image`,
  `text` and `searchable` pages. A sideways page in such a file cannot be turned in the Reader.
- **Where:** `OCR/OCRProcessor+Catalogue.swift` (roles `["page"]`); `CatalogueEdit.swift` (rotation targets).
- **Would confirm it:** a rotation edit on a scratch pre-OCRed pair is refused.
- **Would clear it:** the Reader rotates such pages another way, or the refusal is intended and documented.
- **Status:** `fixed` — verified and fixed independently by Gemini (`W49.proc-s066-verify`, 2026-11-27).
- **History:**
  - 2026-11-27 W49.corpus-adoption-tool — raised.
  - 2026-11-27 W49.proc-s066-verify (Gemini) — confirmed both `CatalogueEdit.swift` and `ArchiveReader`'s `DocumentViewerModel.cataloguePageFacts` accepted only `["image", "text", "searchable"]`, refusing `viewRotation` on `"page"`-role pre-OCRed/adopted pages. Added `"page"` to `SPEC/catalogue.md` and shared `CatalogueRecord.Page.rotatableRoles` used by both `CatalogueEdit` and `DocumentViewerModel`; added unit tests in `CatalogueEditTests` and `PageRotationTests.testCatalogueModeRotatesPreOCRedPageRole`.

### S-067 · Adoption can verify a PDF changed after inventory

- **Raised:** 2026-11-30 · W49.proc-arch-review · Codex (GPT-6.2 Astra), reviewed through `4dca78be`.
- **Where:** `AdoptionManifest.Entry`, `AdoptionConversion.requireUnchanged` and `AdoptionVerification.run` (`3104d809`).
- **Suspected behaviour:** The inventory records byte count, tags and colour. Conversion first hashes the source when preparing the filing. The later verification compares against that conversion-time hash. The adoption spec promises to reject changes since inventory.
- **Evidence and limits:** Codex (GPT-6.2 Astra) reproduced this with the real headless adoption command. Inventory accepted one synthetic one-page PDF reading “Letter A”. Changing only its final A to B left it at 582 bytes with the same tags and page count. Convert exited 0 with one verified and zero problems. The derived PDF read “Letter B”. The review report records the hashes.
- **Would confirm or clear it:** Have Claude independently repeat inventory, the equal-length text replacement, convert and a text read-back on a fresh scratch tree. A refusal before filing clears the claim for that build. Record both models before filing a fix.
- **Status:** `fixed` — W49.proc-fix-s067. The scratch adoption test refuses an equal-length edit before filing and detects a later edit during verification.
- **History:**
  - 2026-11-30 W49.proc-arch-review (Codex GPT-6.2 Astra) — raised with a scratch reproduction.
  - 2026-12-01 W49.proc-s067-verify (Claude Opus 5.5, `011361fa`) — reproduced on a fresh scratch tree: a 583-byte `Letter A` PDF inventoried, edited in place to `Letter B` (same size and tags, new SHA-256), then converted with `converted: 1`, `verified: 1`, `problems: 0`; the derived PDF reads `Letter B` and the ledger holds the edited file's hash. [Evidence](evidence/processor/W49.proc-s067-verify.md).

### S-068 · A custom remote gateway may appear local with Keep pages on this Mac enabled

- **Raised:** 2026-11-30 · W49.proc-arch-review · Codex (GPT-6.2 Astra), reviewed through `4dca78be`.
- **Where:** `SettingsReaderPicker`, `ReaderChoice.readsOnThisMac`, `SettingsProcessingTab.privacyAndSetupSection` and `GatewayConfig.fromDefaults` (`944a835a` and `306783e6`).
- **Suspected behaviour:** Advanced warns when the configured server is off this Mac. The Processing picker and lock use the local-model checkbox even when the configured URL names another host. Someone moving from Vision to that gateway could be told the selection is local.
- **Evidence and limits:** Keeping a previously selected cloud reader with a visible warning is an explicit owner choice. This suspect concerns newly selecting the custom gateway and the assurance shown for it. No transfer was observed.
- **Would confirm or clear it:** In the VM use scratch settings, a reserved `.invalid` hostname, a custom model and the local-model checkbox. Turn on Keep pages on this Mac from Vision. Check whether the gateway can be selected and which warning the Processing tab shows. A disabled choice or an accurate off-Mac warning at selection would refute the corresponding claim. No page or network request is needed.
- **Status:** `fixed` by `W49.proc-s068-check` (2026-12-02): `GatewayConfig.customReadsOnThisMac(localModel:baseURL:)` requires both the local-model toggle and `LocalModelRoute.isLoopback(baseURL)` across `GatewayConfig.readsOnThisMac`, `GatewayConfig.fromDefaults`, `SettingsReaderPicker`, and `SettingsProcessingTab`. Verified in the Tart VM (`SettingsTabsUITests.testS068RemoteGatewayMarkedLocalCannotPassAsLocalUnderKeepPagesOnMac`).
- **History:**
  - 2026-11-30 W49.proc-arch-review (Codex GPT-6.2 Astra) — raised from source reading.
  - 2026-12-01 W49.proc-s068-verify (Claude Opus 5.5, `742e6bff`) — reproduced in the VM with launch-argument settings, a gateway at `https://gateway.s068.invalid/v1`, model `s068-custom-model` and the local-model box ticked: with Keep pages on this Mac on, the Reader menu listed it under "This Mac — free, offline" as "(local server on this Mac)", enabled; choosing it from Apple Vision kept the Processing tab's lock and "Cloud and subscription readers are unavailable while this is on.", while Advanced said the URL is not on this Mac. No page or request was sent. [Evidence and patch](evidence/processor/W49.proc-s068-verify.md).

### S-069 · Resuming document breaks may switch subscription work to a billed API key

- **Raised:** 2026-11-30 · W49.proc-arch-review · Codex (GPT-6.2 Astra), reviewed through `4dca78be`.
- **Where:** `OCRProcessor.startProcessing`, `runWindowSegmentationStage`, `SegmentationRoutes.current` and `WindowStageTransport.current` (`a79ccca1`).
- **Suspected behaviour:** Start keeps the selected ChatGPT connection in `activeChatGPTWindowRoute`. The pending run and paid-batch records do not carry it. After a relaunch with the account preference changed to API Key, a remaining window may use the key even though the run began on the Codex subscription.
- **Evidence and limits:** Already answered windows can bypass transport entirely. An API-key route requires a configured key. Neither condition distinguishes the routes for an unanswered window with both connections available.
- **Would confirm or clear it:** Start on the subscription with two windows, save one, relaunch after changing Accounts, then resume. Capture which stand-in transport receives the remaining window and whether the operator must approve a billing change. Check the paid-batch continuation as well. Use only stub credentials, a fake CLI and intercepted requests. Clear if the original route persists or the switch needs an explicit decision.
- **Status:** `fixed` — W49.proc-fix-s069. Resume restores the saved connection and reuses answered windows. A switch from subscription to the billed API requires approval for that resume. Older journals also ask before billing.
- **History:**
  - 2026-11-30 W49.proc-arch-review (Codex GPT-6.2 Astra) — raised from source reading.
  - 2026-12-01 W49.proc-s069-verify (Claude Opus 5.5, `836d33d0`) — reproduced through the real `resumeBatch` and `resumeRun` with a stand-in Codex CLI, intercepted HTTP and in-memory preferences: with one window saved and Accounts still on Codex, the two remaining windows went to Codex; after switching Accounts to API Key, neither path called Codex and both stopped asking for an OpenAI key or sign-in, with no billing question. Keeping the Start route in the processor kept them on Codex. With a saved key the code routes them to the billed API; the harness cannot supply a stand-in key, so that request was not observed. [Evidence and patch](evidence/processor/W49.proc-s069-verify.md).
  - 2026-12-01 W49.proc-s069-check (Codex GPT-6.2 Sol, `d9eec3210`) — independently confirmed both resume paths. Each attempted two authenticated OpenAI requests when Accounts was changed to API Key and a dummy key was present. All HTTP was intercepted and no billing prompt opened. [Independent evidence](evidence/processor/W49.proc-s069-check.md).

### S-070 · Typing an existing Live Capture collection name may change how its dates are read

- **Raised:** 2026-11-30 · W49.proc-arch-review · Codex (GPT-6.2 Astra), reviewed through `4dca78be`.
- **Where:** `LiveCaptureProcessor.finalize`, `collectChosenCollectionRedates`, `pinCatalogueDestinations` and `liveRunSnapshot` (`8755993b`).
- **Suspected behaviour:** Selecting an existing folder sets `MovePlan.appending`. Typing its name under New can resolve to the same folder without that flag. Numbering accounts for collisions on either path, while re-dating consults the collection's date order only with the flag. The saved run settings can therefore describe a different order from the filed date.
- **Evidence and limits:** The existing test covers selecting the folder. Pinned filings and unambiguous, manually confirmed dates do not establish this difference.
- **Would confirm or clear it:** Use equivalent scratch collections with day-first settings and a month-first session. Stage an unpinned, order-dependent `6/2/61`. Compare the filed dates and saved settings when selecting the folder and when typing its exact name. Clear if both file February 6 or the typed choice cannot resolve to that destination.
- **Status:** `fixed` — W49.proc-fix-s070. A typed name that matches an existing collection files as a selection does, so its date order applies before filing; the typed and selected cases are both in the date-route driver.
- **History:**
  - 2026-11-30 W49.proc-arch-review (Codex GPT-6.2 Astra) — raised from source reading.
  - 2026-12-01 W49.proc-s070-verify (Claude Opus 5.5, `011361fa`) — reproduced through the date-route driver's real Live pipeline: selecting the day-first "British Files" filed `1961-02` / `1961-02-06`; typing `British Files` under New filed into the same folder as `1961-06` / `1961-06-02`, with the run record still `numericDatesDayFirst: true`. [Evidence and patch](evidence/processor/W49.proc-s070-verify.md).
  - 2026-12-01 W49.proc-s070-check (Codex GPT-6.2 Sol, `d9eec3210`) — independently confirmed the February versus June filing difference in fresh scratch sessions. Both run records stayed day-first at the collection layer and Finish used zero model calls. [Independent evidence](evidence/processor/W49.proc-s070-check.md).

### S-071 · Two local readers may receive work at once on mixed Vision runs

- **Raised:** 2026-11-30 · W49.proc-arch-review · Codex (GPT-6.2 Astra), reviewed through `4dca78be`.
- **Where:** `performOCRParallel`, `resumeRun`, `rereadVisionPhoto` and `OpenAICompatibleClient.streamLocally` (`e428aa35` and `c9508fb3`).
- **Suspected behaviour:** The handwriting lane can have a request outstanding to a user-hosted loopback server while the result consumer starts an optional Ovis reread of a different printed photo. Ovis uses the app's supervisor. The external request uses a direct stream. The one-worker limit on the handwriting queue alone does not serialize those two requests.
- **Evidence and limits:** Managed workers do share the supervisor. This case needs an eligible printed photo, Ovis installed, and a different external handwriting reader. No combined peak was measured.
- **Would confirm or clear it:** Use timestamped stand-in workers under the heavy lock. Hold the external handwriting reply, let the printed photo qualify for Ovis, then examine outstanding requests on fresh and resumed runs. Clear if either route is excluded or Ovis waits. Overlap would establish concurrency only. Measure memory separately before claiming a 10 GB regression.
- **Status:** `fixed` by `W49.proc-s071-check` (2026-12-02): added `LocalModelSupervisor.withExternalServerTurn(named:_:)` and routed `OpenAICompatibleClient.streamLocally` (`managed == nil`) through it so external loopback server turns unload any resident MLX worker and serialize against Ovis photo rereads. Verified with `ArchiveProcessor/scripts/test-vision-photo-retry-overlap.sh` (`ALL PASS`, 0 overlapping Ovis rereads on both fresh and resumed runs).
  - 2026-12-01 W49.proc-s071-verify (Claude Opus 5.5) — on fresh and resumed scratch runs with stand-ins, all four Ovis rereads ran inside the held own-server handwriting request (`scripts/test-vision-photo-retry-overlap.sh`). [Evidence](evidence/processor/W49.proc-s071-verify.md).

### S-072 · Improve OCR may report that no PDF is flagged after failing to read its record

- **Raised:** 2026-11-30 · W49.proc-arch-review · Codex (GPT-6.2 Astra), reviewed through `4dca78be`.
- **Where:** `ReOCRFlaggedFinder.isFlagged`, `find` and `ImproveOCRHooks.body` (`92c0244c`).
- **Suspected behaviour:** A malformed catalogue companion makes the PDF ineligible and the scanned count increases. A folder with no selected files produces a message saying none of the checked PDFs was flagged. The result has no unreadable-companion count.
- **Evidence and limits:** The existing test deliberately excludes a broken companion even when a legacy Finder tag says OCR Poor. Excluding the file is correct. The question is whether the user learns that its flag could not be determined.
- **Would confirm or clear it:** Use Find Flagged Files on a scratch folder containing one PDF with a malformed companion, then add a valid flagged pair and repeat. Capture both messages. Clear if the user can distinguish an incomplete check from an unflagged PDF in both cases. Preserve the current selection rule.
- **Status:** `fixed` by `W49.proc-s072-check` (2026-12-02): `ReOCRFlaggedFinder.Found.unreadableRecords` counts unreadable catalogue companions without flagging them; `ImproveOCRHooks.foundMessage` surfaces the count in the empty-result alert and via `ImproveOCRView`'s inline `ap.reocr.finderWarning` banner (avoiding SwiftUI's simultaneous sheet+alert drop). Verified in the Tart VM (`FlaggedFinderMessageUITests.testBrokenCompanionMessageAloneAndBesideAFlaggedPair`).
  - 2026-12-01 W49.proc-s072-verify (Claude Opus 5.5) — alone, the broken-companion PDF gave "No PDF in S072 Box is flagged OCR Poor (1 checked)."; beside a valid flagged pair, Improve OCR listed only that pair with no mention of it. Selection rule held. [Evidence](evidence/processor/W49.proc-s072-verify.md).

### S-073 · A failed optional Ovis reread may disappear from the finished run summary

- **Raised:** 2026-11-30 · W49.proc-arch-review · Codex (GPT-6.2 Astra), reviewed through `4dca78be`.
- **Where:** `OCRProcessor.rereadVisionPhoto`, `reserveVisionPhotoRetry` and `ProcessingHistory` (`c9508fb3`).
- **Suspected behaviour:** The attempt is reserved before calling Ovis. A failed or empty reply returns the first Vision reading without a failure annotation. Successful retries receive reader provenance. The attempt indices live in the pending journal and the status text is transient.
- **Evidence and limits:** Keeping Vision's text and counting failed or interrupted attempts toward the five-attempt limit are approved. The PDF should credit only the reader supplying its text. This suspect concerns the finished-run diagnostic.
- **Would confirm or clear it:** Run the enabled Process Files pilot with an eligible scratch photo and a failing stand-in Ovis worker. After completion, inspect the summary and history beside an equivalent run with the pilot off. Clear if the attempted, failed reread is already visible. If handling is deliberately silent, refer the diagnostic choice through the existing decision procedure.
- **First reproduction (2026-12-02):** Claude Opus 5.5 ran Process Files twice over three scratch photographs, pilot off and pilot on with a stand-in Ovis worker answering empty text. The stand-in received three rereads, yet the status line, every job, the history record and the page text were identical to the pilot-off run. No record calls the silence deliberate. [Probe and results](evidence/processor/W49.proc-s073-verify.md).
- **Status:** `fixed` by `W49.proc-s073-check` (2026-12-02): `OCRResult.visionPhotoRetryFailed` records failed optional Ovis rereads while keeping Apple Vision's text and the five-attempt limit; `runDoneMessage`, the optional run log, `ProcessingRun.failedPhotoRereadPages`, and `ProcessingHistoryView` surface the count. Verified in `VisionPhotoRetryContract` (`test-vision-photo-retry.sh`).

### S-074 · An unreadable page may let a backmatter reference jump to a competing local number

- **Raised:** 2026-11-30 · note-link approach review, code reading at `81c5e676`.
- **Where:** `PDFNoteLinkWriter.linkedCandidate` marks an incomplete read. `PrintedNoteLinks.find(in:complete:)` then skips backmatter discovery and continues evaluating same-page matches. Existing checks exercise missing evidence and local/backmatter competition separately.
- **Suspected behaviour:** A passage that refers to an endnote also has a plausible, identically numbered lower-page entry. Losing evidence from a different scan page may make the local entry clickable.
- **Would confirm or clear it:** Process matched scratch books through the actual final PDF path. Establish that the complete control sees both candidates and abstains. Introduce a page-read failure through a realistically unreadable scan or a controlled failure at the scan reader boundary, keeping the competing printed evidence intact. Inspect the saved annotation over the original marker. A newly emitted jump to the unrelated local entry confirms the suspect. Continued abstention with the incomplete-read path demonstrably exercised clears it. Record an unreached path as inconclusive.
- **First reproduction (2026-11-30):** Codex (`gpt-6.2-astra`) saved matched six-page books through Processor. With all three scans read, markers 2 and 3 had no links. With only the intervening read failed, both markers acquired the exact page-1 destinations from the lower-list-only control. The endnotes-only control linked both markers to page 5. All three scan images matched byte for byte between the ambiguous books. [Recorded destinations and replay](evidence/processor/W49.proc-s074-verify.md).
- **Independent check (2026-12-02):** Claude Opus 5.5 repeated it on fresh synthetic books. The complete book abstained, both single-target controls linked correctly, and the incomplete book (page 3 read failed, readable indices `[0, 4]`) linked markers 2 and 3 to the salt-duties and warehouse-rent entries. Apple Vision on the saved scan images placed each rectangle over its raised numeral and each destination 12 points above the named entry. Scan images matched byte for byte. [Independent evidence](evidence/processor/W49.proc-s074-check.md).
- **Status:** `fixed` by `W49.proc-fix-s074` (2026-12-02): an incomplete read applies the complete read's notes-heading rule to the pages it read, keeps every visible backmatter number from linking at the foot of a body page, and makes no foot-of-page links when a page after the heading was unread. With no heading visible and an unread second-half page, local links stay pending the owner (`W49.proc-s074-unseen-opener-owner-ok`).

### S-075 · A saved Mac subject may be absent after automatic Live Capture filing

- **Raised:** 2026-11-30 · [physical Android walkthrough](sessions/processor-1-returned.md#part-2--android-live-capture-2026-11-30).
- **Observation:** The filed catalogue held Q2 and February 1961 from the phone and listed automatic subjects. The proposed walkthrough subject was absent. Entry and Save were unobserved, so this alone does not establish a defect.
- **Would confirm or clear it:** Save a unique subject on the visible Mac card and check the filed catalogue after Finish in Automatic mode. Compare with No tagging and Skip controls. Confirm a reproducible failure with a separate session before filing a fix.
- **Status:** `cleared` — Save survived Finish in both modes. Skip discarded the entered subject and kept phone metadata. This used synthetic LAN intake and a loopback reader in the Mac VM. [Filed records](evidence/processor/W40.android-walkthrough-subject-verify.md#filed-results-with-separate-card-arrivals).

### S-076 · The next queued Live Capture card can keep the previous segment's values

- **Raised:** 2026-12-01 · Codex (gpt-6.2-sol), off-screen scratch run at `7a23d4a2`.
- **Observation:** Two completed document segments had distinct dates and quality ratings in the session manifest. After Save durably recorded the first segment's subject and it reached staging, the visible card held that subject, date and rating while the second segment remained unresolved. The card still showed the first date after 120 seconds. [Queued-card evidence](evidence/processor/W40.android-walkthrough-subject-verify.md#when-both-cards-were-already-queued).
- **Would confirm or clear it:** Independently send two distinct completed segments before saving the first card. Check the second card's preview, subject, date and quality against the second segment. If it retains the first values, verify where a subsequent Save writes by checking the manifest and both filed catalogue records. Compare against a run where the second segment arrives after the first card closes.
- **Status:** `fixed` — W40.live-capture-queued-card-fix (2026-12-02). The tag card is keyed by its group, so a queued card starts with fresh fields; `LiveCaptureQueuedCardUITests` passes in the VM.
  - 2026-12-02 W40.live-capture-queued-card-verify (Claude Opus 5.5, `5c4b216f0`) — independently confirmed off-screen in the VM, twice. With both segments queued, card 2 showed segment 2's page with card 1's subject, Feb 1961 and Q2; an unedited Save wrote them onto segment 2 in the manifest and its filed catalogue record. Sent separately, card 2 showed Mar 1962 and Q1 and filed them. Cause: the sheet updates `SegmentTagCard` in place and its fields are set only in `onAppear`. [Independent evidence](evidence/processor/W40.live-capture-queued-card-verify.md).

### S-077 · Find Flagged Files may drop the unreadable-folder count when nothing is flagged

- **Raised:** 2026-12-01 · noticed during `W49.proc-s072-verify` (Claude Opus 5.5), code reading.
- **Where:** `ImproveOCRHooks.body` (`Views/ImproveOCRView.swift`), the `found.files.isEmpty` branch.
- **Suspected behaviour:** `ReOCRFlaggedFinder` counts folders it could not list, but the empty-result message prints only the scanned count, so a folder whose subfolders could not be read reports "No PDF … is flagged" as if the check were complete. The non-empty branch does report the count.
- **Would confirm or clear it:** Use Find Flagged Files on a scratch folder holding an unflagged PDF and a subfolder made unreadable (`chmod 000`). Capture the message. Clear if it says some folders could not be read.
- **Status:** `fixed` by `W49.proc-s077-verify` (2026-12-02): `ImproveOCRHooks.foundMessage` now includes `unreadableFolders` in the empty-result alert when nothing is flagged. Verified in the Tart VM (`FlaggedFinderMessageUITests.testUnreadableFolderReportedWhenNothingIsFlagged`).

### S-078 · Prose typed before a source block reopens with an extra empty line

- **Raised:** 2026-12-02 · noticed during `W49.notes-editor-typing-attrs` (Claude Opus 5.5), editor round-trip test.
- **Where:** `MarkdownBridge.parse` / `MarkdownSourceExtensions.Prepared.restoreSource` (a source block restored from its `<!-- … -->` placeholder).
- **Suspected behaviour:** typing `Before`, Return, above a table gives `Before\n| Page |…` in the editor and saves `Before\n\n| Page |…`; reopened, the editor holds `Before\n\n| Page |…`, so an empty line appears between the prose and the table that the user did not type. Saving again writes the same text, so nothing accumulates.
- **Would confirm or clear it:** In the styled editor, type a line above a table, save and reselect the note, and compare the editor text before and after. Clear if the reopened text has no extra line (or the extra newline is not shown as a line).
- **Status:** `fixed` by `W49.notes-s078-verify` (2026-12-02, Claude Opus 5.5): reproduced on unpatched code by `EditorLinesTests.proseTypedAboveASourceBlockReopensAsTyped` (table and footnote definition). The styler now puts one newline between text and a source block after it, as it already did after one, and the serializer writes each newline past that one before a block as a blank line more, so a typed empty line above a table also survives a reopen.

### S-079 · Stop may let the next queued batch start, or lose it

- **Raised:** 2026-12-04 · `W49.proc-arch-review` (Claude Fable 5.1 with an Opus 5.5 reader), code reading ([record](../old/W49.proc-arch-review-20261204.md) §1).
- **Where:** `Views/OCRView.swift:1870-1878` `advanceRunQueueIfReady`; `OCR/OCRProcessor+Pipeline.swift:3213-3214, :3230` `cancel()`; `OCR/OCRProcessor.swift:20-24`.
- **Suspected behaviour:** `cancel()` clears both drain flags before `isProcessing` falls, and the advance runs on a later main-queue turn, so its Stop/Quit guard never holds. With a recovery record the popped batch replaces the file list and Resume Run replaces it again, so the batch is lost; without one the next batch starts right after Stop and abandons a pending quit.
- **Would confirm it:** in `OCR/RunQuitResumeContract.swift`'s Stop-drain case, record `(stopWhenPagesSaved, quitWhenPagesSaved)` from `onRunFinishedForQueue`; today it sees `(false, false)`. Clear if the advance is declined after a Stop.
- **Status:** `fixed` by `W49.proc-run-queue-verify` (2026-12-04, Claude Opus 5.5): reproduced on unpatched code in `RunQuitResumeContract.queueHoldsAfterStop` with the view's old guard copied in ("advanced true, waiting 0"). `cancel()`, which every Stop, Stop Now, quit drain and failure stop ends in, now pauses the queue (`ProcessingRunQueue.pauseForStop`), and the advance also waits while an interrupted run or pending batch box holds Start; the bar says "Stop also pauses the queue".

### S-080 · The queue may advance while a run waits in manual tagging

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §2).
- **Where:** `OCR/OCRProcessor+Tagging.swift:865-866, :1348-1349`; `Views/OCRView.swift:1304-1306` `isInReviewMode`.
- **Suspected behaviour:** the manual-tagging and manual segmentation-and-tagging pauses set `isProcessing = false`, which fires the advance; the guard checks `awaitingFinalReview` only. A batch queued during OCR is dequeued while the tagging sheet is up, the suspended run's list is wiped and `runProcessing` overwrites `processingTask`.
- **Would confirm it:** a DEBUG contract that sets `isProcessing = true`, enqueues a scratch batch, then reproduces the pause and drains the main queue; the advance fires today. Clear if it is declined.
- **Status:** `fixed` by `W49.proc-run-queue-verify` (2026-12-04, Claude Opus 5.5): reproduced on unpatched code by the same contract ("advanced true, waiting 0" with `awaitingManualTagging`). `OCRProcessor.runQueueConditions` holds the queue for every sheet a run waits on (final review, manual tagging, manual segmentation and tagging, document and flagged review, the retry decision, collection and box-folder confirmation).

### S-081 · Waiting batches are lost on Quit or relaunch

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §3).
- **Where:** `Models/ProcessingQueueStore.swift` (in-memory only); `ProcessorAppDelegate.swift:31-34`.
- **Suspected behaviour:** `ProcessingRunQueue` is `Codable` and the DONE entry says "Codable persistence", but nothing saves or loads it, and Quit asks only about running processors; every waiting batch, including an idle paused queue, is dropped without a word.
- **Would confirm it:** enqueue a batch while idle, quit, relaunch: the bar is empty. Clear if the queue is restored.
- **Status:** `fixed` by `W49.proc-run-queue-verify` (2026-12-04, Claude Opus 5.5): confirmed by reading (no save or load existed). The window's queue is saved as `processing_queue.json` beside the interrupted-run journal on every change and restored paused on launch, so a reopened app starts nothing until Resume Queue; Quit says how many batches are waiting and that they are kept. Pinned by `ProcessingRunQueueTests.testSavedQueueComesBackPaused` and the VM test `ProcessorUITests.testSavedQueueComesBackPausedAndResumeQueueStartsIt`.

### S-082 · Resume Queue, and a declined advance, never restart the queue

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §4).
- **Where:** `Views/Shared/ProcessingQueueBar.swift:22-24`; `Views/OCRView.swift:597, :619, :1881-1885`.
- **Suspected behaviour:** the advance is wired only to the `isProcessing` true-to-false edge; Resume toggles `isPaused` only. Pause during a run, let it end, press Resume Queue: nothing starts. A dequeued folder that raises the subfolder question never auto-starts either.
- **Would confirm it:** the VM XCUITest in the item. Clear if a run starts on Resume.
- **Status:** `fixed` by `W49.proc-run-queue-verify` (2026-12-04, Claude Opus 5.5): confirmed by reading. The view re-runs the advance on any change to the queue or to what holds it (a run ending, a review, banner or intake question closing, Resume Queue); folders are read when dropped, so a dequeued batch never raises the subfolder question. Pinned by the contract's Resume check and the VM test above.

### S-083 · A folder re-dropped mid-run may be queued and read again

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §5).
- **Where:** `Views/OCRView.swift:1863, :1872-1873`; `ProcessorCore/ProcessingRunQueue.swift:57-69`.
- **Suspected behaviour:** the raw drop URL (a folder) is compared against the run's expanded file paths, so it never matches; the `EnqueueResult` is discarded; the advance clears the list before admitting, so `withoutRepeats` has nothing to compare. The queue re-reads, and may re-pay for, every page.
- **Would confirm it:** `ProcessingRunQueueTests`: a folder `F` with `a.jpg`, `enqueue(urls: [F], activeURLs: [F/a.jpg])`; `addedCount` is 1 today. Clear if 0.
- **Status:** `fixed` by `W49.proc-run-queue-verify` (2026-12-04, Claude Opus 5.5): reproduced on unpatched code by `ProcessingRunQueueTests.testRedroppedFolderOfActiveFilesIsARepeat` (`addedCount` 1, expected 0). A drop during a run now goes through the idle intake (cloud check, subfolder question, `ProcessFilesTree.collect`), and its files are compared by device and inode with the run's and the waiting batches'; the ones left out are named in the repeat note.

### S-084 · The table CSV may be written into the catalogue working folder and deleted with it

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §7).
- **Where:** `OCR/OCRProcessor+OCR.swift:1944-1947, :610`; `OCR/OCRProcessor+Catalogue.swift:343-354, :211`.
- **Suspected behaviour:** the CSV is written beside `r.outputURL`, which on every fresh run is under `catalogueRun.workingRoot`; filing copies the PDF and image exports only and removes the working root, so a normal run with the toggle on leaves no CSV in the output folder.
- **Would confirm it:** a catalogue check beside `TextLayerCatalogueRecoveryTests`: write through `writeOutput` with `exportTablesAsCSV` and a pipe table, run `finishCatalogueRun`, look for the `.csv` beside the filed PDF. Clear if it is there.
- **Status:** `fixed` by `W49.proc-table-csv-verify` (2026-12-04, Claude Opus 5.5): reproduced on unpatched code in `DeferredOutputContract` section 9 (no CSV in the output folder after filing). The working PDF's CSV is now filed beside its PDF as an optional catalogue export, its name reserved with the others.

### S-085 · Only `writeOutput` writes the CSV, a failed CSV write is silent, and the help text promises layout detection

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §8).
- **Where:** `OCR/OCRProcessor+Pipeline.swift:2395-2402, :2427`; `OCR/OCRProcessor+Types.swift:55`; `OCR/OCRProcessor+Tagging.swift:2607-2609`; `OCR/OCRProcessor+OCR.swift:1946` (`try?`); `Views/Settings/SettingsOutputTab.swift:157-158`.
- **Suspected behaviour:** the resume rebuild, Live Capture, manual review and the merged document write no CSV, per-page CSVs are orphaned when the merge deletes per-page PDFs, a write failure or abstention leaves no signal, and the geometric (layout) path can never run because the app passes no lines.
- **Would confirm it:** after `resumeRun` with `exportTablesAsCSV` in the pending run's settings, `deferredOutputs[url]?.request.exportTablesAsCSV` is false today. Clear if true and the merged PDF gets its CSV.
- **Status:** `fixed` by `W49.proc-table-csv-verify` (2026-12-04, Claude Opus 5.5): reproduced on unpatched code (resume rebuild and merged document wrote none). The resume writes it, a merged document gets one CSV of its pages' tables, a failed write is named in the summary, and the help text says pipe and HTML tables only. Live Capture is `W49.proc-table-csv-live-capture`.

### S-086 · The Improve OCR Files shortcut can never open anything and says it queued them

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §9).
- **Where:** `Intents/ProcessorAppIntents.swift:73-81`; `packages/ArchiveCore/Sources/ArchiveCore/Links/ImproveOCRRequest.swift:86-111`.
- **Suspected behaviour:** the intent builds `archiveprocessor://improve-ocr?file=…`; the parser accepts `request`, `root` and `rel` only and throws `unknownParameter`, so every run ends in "This Improve OCR link cannot be read" while the dialog says "Queued N PDF(s)".
- **Would confirm it:** `ImproveOCRRequest(url: "archiveprocessor://improve-ocr?file=%2Ftmp%2Fa.pdf")` throws today. Clear if the intent's link parses and reaches the Improve OCR list.
- **Status:** `fixed` — `W49.shortcuts-processor-intents-verify` (this commit). The intent passes local PDFs directly to the Improve OCR list and reports when it leaves files out at the eight-PDF limit.
- **Evidence:** The unpatched parser threw `unknownParameter("file")`. The patched VM test listed the first eight of nine local PDFs and verified the truncation message. [Unpatched and patched results](evidence/processor/W49.shortcuts-processor-intents-verify.md).

### S-087 · The Open Folder shortcut may lose its files off the Files tab and report "Opened" when refused

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §10).
- **Where:** `Intents/ProcessorAppIntents.swift:15-23, :52-53`; `Views/OCRView.swift:596, :615, :618, :1855`; `ContentView.swift:208-210, :242-248`.
- **Suspected behaviour:** the stored handler is never detached and `OCRView` is destroyed on the other tabs, so on Live Capture or Tools the stale closure writes into a torn-down view and the new view finds nothing; `admit` drops silently in review mode or during a location check; the dialog is unconditional.
- **Would confirm it:** a VM XCUITest on the Tools tab feeding a scratch URL through the bridge; the Files list stays empty today. Clear if the files appear.
- **Status:** `fixed` — `W49.shortcuts-processor-intents-verify` (this commit). The bridge selects Process Files before intake and detaches the handler when that view closes. The shortcut reports the intake result.
- **Evidence:** The unpatched VM test returned from Tools to an empty file list. The patched tests showed the scratch PDF, verified the refusal for a repeated folder, and verified the queue and dialog with a simulated active run. [Unpatched and patched results](evidence/processor/W49.shortcuts-processor-intents-verify.md).

### S-088 · The "Link printed footnotes and endnotes" switch is ignored by merges, resume, rotation regen and manual review

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §11).
- **Where:** `OCR/PDFGenerator.swift:148, :225-232, :1136, :1144`; `OCR/OCRProcessor+Types.swift:54`; `OCR/OCRProcessor+Pipeline.swift:2395-2402, :2427`; `OCR/OCRProcessor+Tagging.swift:1419`; `OCR/OCRProcessor+ReviewFlows.swift:1519`; `ManualReview/ProcessorManualReviewFiling.swift:449`.
- **Suspected behaviour:** `mergeDocumentPDFs` hard-codes the switch on, the resume and regen requests take the `true` default, and manual review never reads it, so with the switch off every multi-page document is still linked (citations too) and resume links single files a fresh run would not; the page-kind gate and the one-page line cache apply only to single-page writes, so the merge re-reads every page at 280 DPI and the help text's "skips handwritten pages and labels" is false there.
- **Would confirm it:** `TextLayerNoteLinkTests`: two per-page PDFs written with the switch off, then merged; count `/Link` annotations (non-zero today). Clear if zero and the deferred resume request carries the switch.
- **Status:** `fixed` — closed by `W49.proc-note-link-switch-verify` (this commit). Process Files, Live Capture and Manual Review carry the frozen output switch into assembly and regeneration. The enabled merge applies the page-kind gate and can reuse Vision lines for each component.
- **Evidence:** Two unlinked components gained two links on the unpatched merge, and an unpatched deferred resume added one link despite its saved switch. The patched pair and mixed-form merges and deferred resume added zero links. The enabled control skipped the handwritten scan. [Unpatched and patched results](evidence/processor/W49.proc-note-link-switch-verify.md).

### S-089 · On the compression-fallback path the cached lines may be in the wrong coordinates

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §12).
- **Where:** `OCR/PDFGenerator.swift:229-232, :249, :260-263, :713-737`.
- **Suspected behaviour:** the cache is filled from the decoded image; when the compressed write fails the same lines go to `writeArchival`, whose page is a 612×792 frame with the image centred, so markers and lines no longer share coordinates and destinations shift by the frame offset.
- **Would confirm it:** `TextLayerTestDriver`: `writeArchival` on a letter page with a landscape JPEG, once with `preReadLines` from the image and once with `[:]`; the links differ today. Clear if identical.
- **Status:** `fixed` — closed by `W49.proc-note-link-switch-verify` (this commit). The archival writer translates image-coordinate line boxes into the letter page before resolving notes. Compressed pages use the scan's full canvas.
- **Evidence:** A raw cache moved the cold control's destination 116.79 PDF points down the page. The translated cache kept the same hit rectangle and landed on the same printed note as the uncached scan. [Unpatched and patched results](evidence/processor/W49.proc-note-link-switch-verify.md).

### S-090 · A Live Capture merge failure, or a single surviving page, may leave unlinked PDFs with no notice

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §13).
- **Where:** `Capture/LiveCaptureProcessor.swift:2083, :2100, :2163, :2189`.
- **Suspected behaviour:** per-page linking is turned off from `pages.count`, the merge needs more than one PDF, and the merge's `catch` is empty; a page skipped by `holdsForOCR` or a failed merge leaves PDFs that `abb888000` now writes without the same-page links they had before.
- **Would confirm it:** `writeSegmentFiles` with `doMerge`, two pages, the first page's OCR failed; the remaining PDF has no links and no note today. Clear if linked or noted.
- **Status:** `fixed` — closed by `W49.proc-note-link-switch-verify` (this commit). Live Capture links a lone writable page when an OCR failure holds its sibling. When assembly fails after staging component PDFs, the staging record carries a note-link warning for each eligible PDF.
- **Evidence:** Unpatched, the surviving page had no links and no warning. The patched checks also blocked the merge destination and verified both retained PDFs and the warning after a staging-record round trip. [Unpatched and patched results](evidence/processor/W49.proc-note-link-switch-verify.md).

### S-091 · `interpolateMissingAnchors` may point a marker at the previous note's continuation line

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §14).
- **Where:** `ArchiveProcessor/ProcessorCore/Sources/ProcessorCore/PrintedNoteLinks.swift:847-866`.
- **Suspected behaviour:** the interpolation takes the first line strictly between anchors n and n+2 in the same column; a wrapped note n's second line satisfies that, so marker n+1 lands on note n's tail. The bench counts by page and would not see it.
- **Would confirm it:** `PrintedNoteLinksTests` on the "continuous" fixture with a two-line note 1 and an unreadable "Z. Second note."; marker 2's destination is the continuation line today. Clear if it is note 2 or an abstention.
- **Status:** `fixed` by `W49.proc-note-link-rules-verify` (2026-12-04, Claude Opus 5.5): reproduced in `PrintedNoteLinksTests.testMissingNoteLabelSkipsThePreviousNotesContinuation` on unpatched code, and once on B78DWR9G in the whole-book replay. The gap line must be set at the note-start indent and be the only one; otherwise no anchor.

### S-092 · Citation links may take a place-and-date parenthesis when the place is also an author's surname

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §15).
- **Where:** `ArchiveProcessor/ProcessorCore/Sources/ProcessorCore/BibliographyCitationLinks.swift:225, :265, :275-281, :303`.
- **Suspected behaviour:** the author regex accepts any capitalised word plus a year and the stop list holds no places, so "(Berlin, 1958; Cuba, 1962)" with an entry "Berlin, Isaiah. 1958." links the crisis to the essay; Lincoln, Washington, London, Paris and imprints like "(Washington, 1925)" behave the same. A wrong link is written into an archival PDF.
- **Would confirm it:** `PrintedNoteLinksTests.testBibliographyCitationLinksAndAbstention` with that body line and entry; a link is made today. Clear if it abstains.
- **Status:** `fixed` by `W49.proc-note-link-rules-verify` (2026-12-04, Claude Opus 5.5): reproduced in `PrintedNoteLinksTests.testPlaceAndYearParenthesisIsNotACitation`. "Name, Year" links only in a parenthesised-year bibliography; groups with an unmatched such clause, imprint places and unparsed entries' authors abstain. Residual lone case: `W49.proc-note-link-residuals`.

### S-093 · The Manual Review Cancel button cancels nothing the Processor does

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §16).
- **Where:** `packages/ArchiveCore/Sources/ArchiveCoreUI/ManualReview/ManualReviewEditor.swift:107-111, :530-532, :588-596, :607-614`; `ArchiveProcessor/macOS/Sources/ArchiveProcessor/ManualReview/ProcessorManualReviewWindow.swift:29, :147, :159, :184, :205, :236`; the Reader's `ReaderManualReviewSheet.swift` has the same shape.
- **Suspected behaviour:** Cancel cancels the editor's main-actor task, but every slow step runs in `Task.detached` and is awaited by `.value`, which does not pass cancellation on; the preview sheet still opens after the action returns. The commit body claims a working Cancel.
- **Would confirm it:** `ManualReviewUITests` in the VM: about 30 JPEGs with Vision pre-read on, Export, then Cancel while busy; the sheet opens today. Clear if "Operation cancelled." and no sheet.
- **Status:** `fixed` by `W49.manual-review-cancel-verify` (2026-12-04, Claude Opus 5.5): reproduced on unpatched code in the Tart VM by `ManualReviewUITests.testCancelDuringExportPreparationOpensNoPreview` (16 photos read with Apple Vision during Export; after Cancel no "Operation cancelled." appeared and the Export preview opened). The prepare and read steps of both apps now run through `ManualReviewWork.detached`, which passes the Cancel on, and the editor opens no preview after a cancel; the publishing steps keep a plain detached task, so a Cancel never stops a file write part way through.

### S-094 · A manual-review edit may show as applied before it is saved, and be lost or fail unseen

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §17).
- **Where:** `ManualReviewEditor.swift:543, :575-584, :592, :600-604`; `packages/ArchiveCore/Sources/ArchiveCore/ManualReview/ManualReviewSaveCoordinator.swift:15, :30-41, :48-75`; `ManualReviewStore.swift:50`.
- **Suspected behaviour:** `draft = next` precedes the debounced save against the store's own rule; flush happens only on Close, prepare and Confirm, so an edit within 250 ms of Quit is lost and a save that fails after the title-bar close is shown to a view that is gone; the next keystroke clears the error; two overlapping flushes can save with a stale expected revision and report a false stale-draft error.
- **Would confirm it:** the VM: type a date, ⌘Q at once, relaunch; the value is missing today. Also a 50-iteration `ManualReviewSaveCoordinatorTests` case with two overlapping flushes. Clear if the edit survives and both flushes land.
- **Status:** `fixed` by `W49.manual-review-cancel-verify` (2026-12-04, Claude Opus 5.5): reproduced on unpatched code by `ManualReviewSaveCoordinatorTests.overlappingFlushesBothLand` (a false `.staleDraft` on the first of 50 iterations) and in the VM by `ManualReviewUITests.testEditJustBeforeQuitIsSaved` (with the debounce widened by `-ManualReviewSaveDebounceSeconds`, the edits were gone after ⌘Q and relaunch). Flushes now run one after another, so each reads the revision the one before it saved; both apps save every open review before quitting (`ManualReviewQuit`, which asks before quitting if a save fails); closing the window saves too and reports a failure in an alert; a failed save's error stays until dismissed; and a stale-draft error reloads the saved draft. The editor still shows an edit before its debounced save lands, by design.

### S-095 · A failed measured image call may fall back to text with no signal and a wrong date note

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §18).
- **Where:** `Tagging/UnifiedMetadata.swift:466, :482, :497-516`; `Tagging/DateRoute+Run.swift:51, :84`; `OCR/OCRProcessor+Tagging.swift:2142`.
- **Suspected behaviour:** when `gatewayChat` returns nil the one call drops to the text call with `failure: nil`, so nothing reaches the run summary; the dating step records "no measured image route on this backend"; names switch to the dedicated call; pages whose JPEG encoding fails are dropped yet the reply counts as measured. The run reads as fully successful.
- **Would confirm it:** `DateRouteTestDriver` §3 with a stub that refuses only the request carrying images; `taggingFailureNames` is empty and `imageNote == imageNoRoute` today. Clear if a failure is recorded.
- **Status:** `fixed` by `W49.proc-unified-signals-verify` (2026-12-06, Codex GPT-6). A failed unified image request or an incomplete image set now records the cause, uses text-only metadata, and reports the recovery in Process Files and Live Capture. [Before and after](evidence/processor/W49.proc-unified-signals-verify.md).

### S-096 · A reply with no date object is never kept for resume and shows nothing

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §19).
- **Where:** `Tagging/UnifiedMetadata.swift:299, :311`; `OCR/OCRProcessor+Tagging.swift:2043-2045, :2143`.
- **Suspected behaviour:** `"date": null` parses as no trace, `answeredForResume` returns false and the progress save is skipped, so every resume buys the whole call again, page images included, with no warning. The commit body records the limit; nothing told the user.
- **Would confirm it:** compose a unified reply with `"date": null` in the driver's stub, run `performTaggingPhase` with `pendingRunSaveOverride`; the saved run's `taggingProgress` lacks the document today. Clear if kept or warned.
- **Status:** `fixed` by `W49.proc-unified-signals-verify` (2026-12-06, Codex GPT-6). An explicit null date counts as an answer without date evidence. The regression keeps the resulting image-assisted decision in the pending run and confirms that Resume makes no repeat unified request for it. [Before and after](evidence/processor/W49.proc-unified-signals-verify.md).

### S-097 · The cost estimate prices the one metadata call in Auto Date mode, which never makes it

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §20).
- **Where:** `Views/OCRView.swift:433, :450`; `Views/Settings/SettingsEstimateFooter.swift:89, :106`; `Models/ProviderModels.swift:142`; `OCR/OCRProcessor+Tagging.swift:1019`.
- **Suspected behaviour:** `llmTags` is true for Auto Date, so the estimate adds the image-page term and the trace; the pipeline makes one trace call per document and no item-field call. The overstatement predates the range in a different shape.
- **Would confirm it:** `ItemFieldsTestDriver` near `:506`: estimate under `.autoDate` on a remote gateway; the tagging term includes the image-page term today. Clear if it equals the trace-only figure.
- **Status:** `fixed` by `W49.proc-unified-signals-verify` (2026-12-06, Codex GPT-6). Auto Date prices the standalone trace and the independent dating image pass where applicable. It excludes the unified metadata page charge. [Before and after](evidence/processor/W49.proc-unified-signals-verify.md).

### S-098 · The Local HD preset, the Output tab and OCRView still read the raw local checkbox after S-068

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §21).
- **Where:** `Views/Settings/SettingsPresets.swift:62, :106, :161, :189`; `Views/Settings/SettingsOutputTab.swift:12-15, :38, :167-170`; `Views/OCRView.swift:108-113, :364, :394-395`; the rule: `Models/ProviderModels.swift:1063-1072`.
- **Suspected behaviour:** with Keep pages on this Mac, a remote gateway URL and the local box ticked: the Local HD tile is highlighted ("Free and offline") and clicking it does nothing; the Output tab says rotation stays on Local Vision while the run makes LLM rotation calls to the remote host; OCRView asks for no gateway key and the run fails every page with an auth error when none is saved. `KNOWN_ISSUES.md` says the S-068 fix covers the picker, the Processing tab and the run.
- **Would confirm it:** `SettingsTabsUITests` S-068 case extended: `ap.settings.preset.localHD` is selected and `ap.settings.rotationFallback` is present today. Clear if neither.
- **Status:** `fixed` by `W49.proc-sfix-residuals-verify` (2026-12-06, Codex GPT-6). The Local HD preset, Output rotation note and Start key check use the gateway’s loopback rule. A remote URL with the local box checked requires the saved gateway key. [Before and after](evidence/processor/W49.proc-sfix-residuals-verify.md).

### S-099 · Find Flagged Files no longer stops at its limit

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, diff reading (record §22).
- **Where:** `ReOCR/ReOCRFlaggedFinder.swift:11, :39-47`; `Views/ImproveOCRView.swift:398`.
- **Suspected behaviour:** `c3f112777` moved `if files.count == limit { truncated = true; break }` from the `for` loop into a `switch` case, where `break` leaves the switch only; the walk continues through the whole tree with an `lstat` and a companion read (up to 16 MB) per PDF, and the detached task is never cancelled when the sheet closes. The list stays capped at 500, so the cost is time and I/O.
- **Would confirm it:** five flagged PDFs, `find(in:limit: 1)`; `scanned == 5` today. Clear if `scanned == 2 && truncated`.
- **Status:** `fixed` by `W49.proc-sfix-residuals-verify` (2026-12-06, Codex GPT-6). The finder stops when one more flagged PDF proves truncation. With five flagged PDFs and a limit of one, it inspects two. Dismissing the sheet or leaving Files cancels the scan. [Before and after](evidence/processor/W49.proc-sfix-residuals-verify.md).

### S-100 · A Finder-tag read failure counts as "not flagged" in Find Flagged Files

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §23).
- **Where:** `ReOCR/ReOCRFlaggedFinder.swift:57-62`; `packages/ArchiveCore/Sources/ArchiveCore/Tags/TagReading.swift` (`tagNames`).
- **Suspected behaviour:** `tagNames` is nil on a read failure and its doc says nil is "unknown", but the finder maps it to `.unflagged`, so a PDF with no companion whose tag attribute cannot be read is counted as checked and clean, the S-072 shape on the other branch.
- **Would confirm it:** `FlaggedFinderMessageUITests` with a companion-less PDF whose tag attribute is unreadable; the alert says nothing today. Clear if it reports a record that could not be read.
- **Status:** `fixed` by `W49.proc-sfix-residuals-verify` (2026-12-06, Codex GPT-6). A PDF whose Finder tags cannot be read contributes to the unreadable-record warning. It stays out of the list of flagged files. [Before and after](evidence/processor/W49.proc-sfix-residuals-verify.md).

### S-101 · The S-073 failed-reread flag may be lost on Stop and Resume

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §24).
- **Where:** `OCR/VisionPhotoRetry.swift:65-67, :81, :84-88`; `OCR/OCRProcessor+OCR.swift:1656`.
- **Suspected behaviour:** the reservation is journaled before the read and a cancelled read sets no flag; on Resume the `tried.contains(index)` guard returns Vision text with `visionPhotoRetryFailed == nil`, so the page that a fresh run would report as a failed reread says nothing. The failure reason is dropped by `try?`.
- **Would confirm it:** `VisionPhotoRetryContract`: `visionPhotoRetryIndices = [0]` with no completed result, then `rereadVisionPhoto(first, index: 0)`; the flag is nil today. Clear if true.
- **Status:** `fixed` by `W49.proc-sfix-residuals-verify` (2026-12-06, Codex GPT-6). Resume counts an interrupted reserved reread and keeps the Vision text. The processing log retains the reason for a failed or interrupted reread. [Before and after](evidence/processor/W49.proc-sfix-residuals-verify.md).

### S-102 · Own-server tagging, classification and Gemma label requests may bypass the supervisor turn

- **Raised:** 2026-12-04 · `W49.proc-arch-review`, code reading (record §25).
- **Where:** `OCR/OpenAICompatibleClient.swift:225-228` (covered), `:338-354` (not); `Capture/ContainerLabelGemma.swift:180-184`; `Segmentation/LocalSegmenter.swift:294-297`; `LocalModels/LocalModelSupervisor.swift:237, :252-259, :439, :444-448`.
- **Suspected behaviour:** S-071's turn covers the OCR stream only; `sendRequest` (tagging, Vision-run classification, `correctPage`), the external Gemma label reader (8 GB) and the 2B segmenter still run beside a resident or reading managed worker. Routing `readExternal` through the turn as written would deadlock, because it runs inside `withStage` and the turn waits for `stage == nil`. Also: each external turn unloads and later reloads the managed worker, and an unload failure in an external turn is reported as a managed-model download problem.
- **Would confirm it:** `LocalModelSupervisorContract`: hold a managed stand-in read open and call `textCompletion` against a loopback stand-in; it starts at once today. Clear if it waits.
- **Status:** `fixed` — `W49.proc-external-server-turns-verify` (this commit). Nonstreaming local chat and Gemma
  labels take the same supervisor turn as streamed OCR. A stage can take its own turn and outside requests wait.
  Unload and stop failures have their own messages. The 2B transport takes the turn on the same Mac as well.
- **Evidence:** Tagging, classification, Gemma, and 2B warm-up all reached the unpatched loopback server during a
  managed read. [Unpatched and patched verification](evidence/processor/W49.proc-external-server-turns-verify.md).

### S-103 · Per-page regeneration can keep a wrong note link after merge

- **Raised:** Claude Fable 5.1 with Opus 5.5 area readers (2026-12-02) and Codex GPT-6 (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `ddb097dcb`, [candidate 1](../old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- **Where:** OCR/PDFGenerator.swift, mergeDocumentPDFs; PDFNoteLinkWriter.append; the direct generateOutput calls in OCRProcessor+Tagging.swift, OCRProcessor+ReviewFlows.swift and OCRProcessor+Pipeline.swift.
- **Suspected behaviour:** These calls link the per-page PDF first. Merging keeps its annotation even when the whole document's local and backmatter evidence would leave that marker unlinked. S-088 covers the disabled switch.
- **Would confirm or clear it:** Exercise both rotation regeneration callers and the nondeferred missing-PDF rebuild with note linking on. Compare annotations in the merged PDF with a merge from never-linked parts containing a competing local and backmatter note number. Record the failure on unpatched code before fixing. A passing control on the affected route clears the suspect.
- **Status:** `fixed` — closed by `W49.proc-s103-verify` (this commit). Regenerated components wait for final grouping so the assembled document resolves the competing notes once. Standalone note work survives Resume.
- **Evidence:** The unpatched merge retained one same-page link on all three routes. Each patched merge has zero links, matching the never-linked control. The rotated and resumed standalone PDFs still link their local notes. [Red and green results](evidence/processor/W49.proc-s103-verify.md).

### S-104 · Resume can switch Claude's break voter from the plan to the billed Anthropic API

- **Raised:** Claude Fable 5.1 with Opus 5.5 area readers (2026-12-02) and Codex GPT-6 (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `ddb097dcb`, [candidate 2](../old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- **Where:** OCR/OCRProcessor+WindowSegmentation.swift, windowProposals; Segmentation/SegmentationChooser.swift, SegmentationRoutes.current; RunSegmentation.swift, WindowStageTransport.route; the three resume paths in OCRProcessor+Pipeline.swift.
- **Suspected behaviour:** A saved plan-based voter with unfinished windows can use the now-selected billed Anthropic API as soon as Resume reaches segmentation. The ChatGPT approval logic covers a different voter.
- **Would confirm or clear it:** Extend the S-069 contract with a stand-in Claude CLI and Anthropic key, one answered window and one outstanding one. Save under the plan, switch the preference to API key, and assert ordinary, mixed and paid-batch resume send no billed request without approval. Record the failure on unpatched code before fixing. A passing control on the affected route clears the suspect.
- **Status:** `fixed` — closed by `W49.proc-s104-verify` (this commit). Ordinary, mixed-PDF and paid-batch Resume use the saved Claude connection. A billed switch requires approval for that resume.
- **Evidence:** The unpatched run attempted two Anthropic requests on ordinary Resume, two on paid-batch Resume and three on mixed-PDF Resume before approval. The fixed regression checks the saved plan, reuses answered windows, and sends only the outstanding requests after explicit approval. [Red and green results](evidence/processor/W49.proc-s104-verify.md).

### S-105 · Staged phone box and folder labels can lose explicit marker numbers in Process Files

- **Raised:** Claude Fable 5.1 with Opus 5.5 area readers (2026-12-02) and Codex GPT-6 (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `ddb097dcb`, [candidate 3](../old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- **Where:** OCR/OCRProcessor+Containers.swift, recordContainerLabels; Capture/ContainerLabelCapture.swift, readLabel; OCR/OCRProcessor+ReviewFlows.swift, applyPreGroupedClassifications.
- **Suspected behaviour:** Phone marker types survive handoff, but Process Files omits the liveMarker argument that allows the explicit-number fallback when the ordinary parser has no number.
- **Would confirm or clear it:** Send a scratch phone group through Stage for Later and Process Files. Use a marker with the word Box and its number on separate lines, an empty number from the ordinary parser and no usable model answer. Check the filed container proposal against the Live Capture control. Record the failure on unpatched code before fixing. A passing control on the affected route clears the suspect.
- **Status:** `fixed` — closed by `W49.proc-s105-verify` (this commit). Staged phone box and folder labels use the same explicit identifier recovery as Live Capture. Conflicting identifiers stay blank.
- **Evidence:** The unpatched Process Files run filed both markers without their identifiers. The patched run filed `Box 1` and `A` as label proposals and kept the conflicting folder field blank. [Unpatched and patched results](evidence/processor/W49.proc-s105-verify.md).

### S-106 · Process Files can date a document using the parent folder's order

- **Raised:** Claude Fable 5.1 with Opus 5.5 area readers (2026-12-02) and Codex GPT-6 (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `ddb097dcb`, [candidate 4](../old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- **Where:** OCR/OCRProcessor+Pipeline.swift, startProcessing; OCRProcessor+Tagging.swift, performTaggingPhase; Tagging/CollectionSegmenter.swift, filingDirectory; Capture/LiveCaptureProcessor.swift, finalize.
- **Suspected behaviour:** The run uses the selected output root's frozen settings for dating and can later choose a child whose date order is opposite. Live Capture reapplies the existing destination's order.
- **Would confirm or clear it:** Use DateRouteTestDriver's British Files case with a month-first root and an existing chosen day-first child. Organize a pre-grouped document with the date 06/02/1961 and check that the final catalogue date is 1961-02-06. Record the failure on unpatched code before fixing. A passing control on the affected route clears the suspect.
- **Status:** `fixed` — closed by `W49.proc-s106-verify` (this commit). `applyChosenCollectionDateOrder` re-reads numeric datelines using the chosen collection's explicit `numericDatesDayFirst` setting before exports and merges, preserving user-typed dates with zero extra model calls. [Red and green results](evidence/processor/W49.proc-s106-verify.md).

### S-107 · Reviewed box and folder marker records omit configured colour and generated type subjects

- **Raised:** Claude Fable 5.1 with Opus 5.5 area readers (2026-12-02) and Codex GPT-6 (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `ddb097dcb`, [candidate 5](../old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- **Where:** ManualReview/ProcessorManualReviewRecord.swift, make; Tagging/TagGenerator.swift, generateTagsReporting; OCR/ProcessorCatalogueRecord.swift, documentFields and fileFields.
- **Suspected behaviour:** The reviewed marker receives its item type. The record omits the configured file colour and automatic type subject written by the ordinary tagging route.
- **Would confirm or clear it:** Set an explicit non-default box or folder colour in a scratch profile. Export that marker in ManualReviewUITests, read its catalogue record and compare the type, type subject and colour with an ordinarily tagged marker. Record the failure on unpatched code before fixing. A passing control on the affected route clears the suspect.
- **Status:** `fixed` — closed by `W49.proc-s107-verify` (this commit). Review Saved Photos uses the ordinary marker metadata for newly prepared exports and retains explicit subject edits. [Red and green results](evidence/processor/W49.proc-s107-verify.md).

### S-108 · Review Saved Photos can ignore PDF image and layout settings

- **Raised:** Claude Fable 5.1 with Opus 5.5 area readers (2026-12-02) and Codex GPT-6 (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `ddb097dcb`, [candidate 6](../old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- **Where:** ManualReview/ProcessorManualReviewFiling.swift, prepareGroup; OCR/PDFGenerator.swift, generateOutput and makeImagePageData.
- **Suspected behaviour:** The review defaults to no size limit and one column and disables the layer options. Its documented pair format and opt-in Vision can be preserved while checking shared image, layout and scan-search settings.
- **Would confirm or clear it:** Export the same synthetic oversized, slightly skewed photo with Vision on through Review Saved Photos and Process Files. Set a small PDF image target and non-default columns, and check embedded bytes, column layout, straightening and searchable image-page text. Record the failure on unpatched code before fixing. A passing control on the affected route clears the suspect.
- **Status:** `fixed` — closed by `W49.proc-s108-verify` (this commit). Reviewed exports apply the PDF image target and text columns. A Vision reading enables straightening and searchable text within the image-and-text pair.
- **Evidence:** The unpatched reviewed export kept a 1.50 MB JPEG, used one column, and left the scan tilted and its image page unsearchable. The patched review matched Process Files on all four measures. [Unpatched and patched results](evidence/processor/W49.proc-s108-verify.md).

### S-109 · A resumed Mac 2B vote can mix window answers from two models

- **Raised:** Claude Fable 5.1 with Opus 5.5 area readers (2026-12-02) and Codex GPT-6 (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `ddb097dcb`, [candidate 8](../old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- **Where:** Segmentation/RunSegmentation.swift, WindowStageTransport.current; WindowSegmenter.swift, WindowKey and key; OCR/OCRProcessor+WindowSegmentation.swift, windowProposals.
- **Suspected behaviour:** The saved window key omits the endpoint and model. In a partially answered run, the remaining windows can go to the new server or model from Settings.
- **Would confirm or clear it:** Save one answered and one outstanding local window under eligible stand-in model A. Change the model and endpoint to B, Resume, and inspect the requests and vote inputs. Record the failure on unpatched code before fixing. A passing control on the affected route clears the suspect.
- **Status:** `fixed` — closed by `W49.proc-s109-verify` (this commit). The run keeps its local endpoint and model. Saved local replies are reused only for that endpoint and model.
- **Evidence:** Unpatched Resume added two B replies to A's saved reply and proposed four splits. Patched Resume reused A's saved reply, asked A for the two outstanding windows, and proposed four joins. [Unpatched and patched results](evidence/processor/W49.proc-s109-verify.md).

### S-110 · Adoption verification can retain transient PDF memory across a full catalogue scan

- **Raised:** Claude Fable 5.1 with Opus 5.5 area readers (2026-12-02) and Codex GPT-6 (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `ddb097dcb`, [candidate 9](../old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- **Where:** Adoption/AdoptionVerification.swift, run; ArchiveCore CatalogueReader.snapshot and CataloguePDFIdentity.identify.
- **Suspected behaviour:** The snapshot's cold PDF opens and XMP decodes all run before the verifier's per-file pool. How much transient memory accumulates over that stage needs measurement.
- **Would confirm or clear it:** Run adoption verify on matched N and 4N synthetic catalogued PDFs. Measure peak RSS during CatalogueReader.snapshot and compare with a per-path pool control, accounting separately for the retained catalogue facts. Record the failure on unpatched code before fixing. A passing control on the affected route clears the suspect.
- **Status:** `fixed` — closed by `W49.proc-s110-verify` (this commit). Each path read drains temporary PDF and companion objects while keeping the catalogue facts in one snapshot.
- **Evidence:** At 512 synthetic catalogued PDFs, peak RSS rose 6.25 MiB during the unpatched scan, 5.41 MiB with the per-path control, and 5.39 MiB after the fix. The clean and deliberately broken fixtures produced the same verification verdicts. [Unpatched and patched results](evidence/processor/W49.proc-s110-verify.md).

### S-111 · A same-Mac 2B voter can call its server during managed-model work

- **Raised:** Claude Fable 5.1 with Opus 5.5 area readers (2026-12-02) and Codex GPT-6 (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `ddb097dcb`, [candidate 10](../old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- **Where:** Segmentation/LocalSegmenter.swift, LocalWindowTransport.send and call; LocalModels/LocalModelSupervisor.swift, withExternalServerTurn (HEAD).
- **Suspected behaviour:** A same-Mac external server's warm-up and inference use the MLX HTTP slot without acquiring the app-managed worker's turn. S-102 includes this path. The suspected overlap concerns requests and the managed worker, not idle memory owned by the server.
- **Would confirm or clear it:** Hold an app-managed stand-in read open and observe whether the same-Mac segmenter's warm-up or window request starts before the supervisor turn is free. Record the failure on unpatched code before fixing. A passing control on the affected route clears the suspect.
- **Status:** `fixed` — `07411ad33` routed both requests through the supervisor turn as part of S-102.
  `W49.proc-s111-verify` reproduced the warm-up and image-backed vote overlap and verified ordering and
  cancellation for both requests with that fix in place.
  [S-111 verification](evidence/processor/W49.proc-s111-verify.md) ·
  [S-102 fix](evidence/processor/W49.proc-external-server-turns-verify.md).

### S-112 · A failed printed-note linking pass can leave no user-visible warning

- **Raised:** Claude Fable 5.1 with Opus 5.5 area readers (2026-12-02) and Codex GPT-6 (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `ddb097dcb`, [candidate 13](../old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- **Where:** OCR/PDFNoteLinkWriter.swift, linkedCandidate and append; SearchableArchival.write and PDFGenerator archival writes.
- **Suspected behaviour:** Missing qpdf, a failed patch or timeout can yield a usable PDF with missing links and an empty unread-page list. Early timeout can also omit unread pages the scan had not reached.
- **Would confirm or clear it:** Use TextLayerNoteLinkTests with detected links and an injected patch failure, then with an expired scan budget and unavailable qpdf. Verify the normal output survives and the failure reaches its caller, summary or preview. Record the failure on unpatched code before fixing. A passing control on the affected route clears the suspect.
- **Status:** `fixed` — closed by `W49.proc-s112-verify` (this commit). The PDF survives optional linking failures, and the caller receives the reason and any unread scan pages. Cancellation still stops publication.
- **Evidence:** Unpatched, the injected patch error, expired budget, and missing qpdf each returned no warning. Patched, all three are reported, and the success and no-match controls pass. [Unpatched and patched results](evidence/processor/W49.proc-s112-verify.md).

### S-113 · A direct heartbeat from one phone can bypass another phone's failed Drive check

- **Raised:** Claude Fable 5.1 with Opus 5.5 area readers (2026-12-02) and Codex GPT-6 (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `ddb097dcb`, [candidate 14](../old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- **Where:** Net/FileRelayReceiver.swift, scanOnce; Capture/CaptureSession.swift, isWaitingForRelayScan; LiveCaptureProcessor, finishSession and pending Finish checks.
- **Suspected behaviour:** A fresh list failure leaves restored reports as the only relay evidence. Any direct status can waive the scan gate even when it came from a different phone and the unseen phone has new work.
- **Would confirm or clear it:** In FileRelayTestDriver restore drained phone B, send a direct report from phone A, and make the listing throw with a new B sidecar waiting. Check Finish and its message. Record the failure on unpatched code before fixing. A passing control on the affected route clears the suspect.
- **Status:** `fixed` — closed by `W49.proc-s113-verify` (this commit). Finish reports a failed Drive check and stays pending when a phone in the saved relay history still needs to be checked. A matching direct zero keeps the offline exception for a returning phone.
- **Evidence:** Unpatched, a direct zero from phone A dropped the Drive wait and completed phone B’s document before its second page arrived. Patched, Finish showed the failed check and completed the document with both pages after Drive recovered. [Unpatched and patched results](evidence/processor/W49.proc-s113-verify.md).

### S-114 · Capture settings hide failures to read or save the Drive client secret

- **Raised:** Claude Fable 5.1 with Opus 5.5 area readers (2026-12-02) and Codex GPT-6 (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `ddb097dcb`, [candidate 15](../old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- **Where:** Views/Settings/SettingsCaptureTab.swift, toggleRelayConfiguration, relayFields and signInToDrive; Models/KeychainHelper.swift, load, exists and save.
- **Suspected behaviour:** A failed read looks like an absent secret. Two save paths discard the result, and OAuth can use a secret only present in the field.
- **Would confirm or clear it:** Use a failing Keychain stand-in in SettingsTabsUITests. Open Configure with a read failure, then edit and try Sign in with a save failure. Check the displayed status and whether sign-in starts. Record the failure on unpatched code before fixing. A passing control on the affected route clears the suspect.
- **Status:** `fixed` — closed by `W49.proc-s114-verify` (this commit). Configure explains failed Keychain reads, and Sign in stops when the client secret cannot be saved. Opening Capture still uses the quiet presence check.
- **Evidence:** The unpatched VM test found no read or save error and recorded an OAuth handoff after a failed save. The patched test showed both recovery messages and recorded only the failed save retry after Sign in. [Unpatched and patched results](evidence/processor/W49.proc-s114-verify.md).

### S-115 · Manual review can offer a duplicate export after a workspace receipt save fails

- **Raised:** Claude Fable 5.1 with Opus 5.5 area readers (2026-12-02) and Codex GPT-6 (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `ddb097dcb`, [candidate 16](../old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- **Where:** ManualReview/ProcessorManualReviewFiling.swift, publish and Preview.filedKeys; ProcessorManualReviewWindow.swift, makePreview; ArchiveCore CataloguePairFiler.filePair.
- **Suspected behaviour:** A verified pair can exist while the workspace ledger is absent. A normal new export can then use another directory and operation ID. Recover Prior Export already retries the original pair idempotently.
- **Would confirm or clear it:** On scratch data inject failure after the first verified destination receipt and before result.json is installed. Reopen the same draft and invoke Export Reviewed Copies again. Check that it offers recovery or recognizes the filed group. Record the failure on unpatched code before fixing. A passing control on the affected route clears the suspect.
- **Status:** `fixed` — `W49.proc-s115-verify` (this commit). Export Reviewed Copies checks for an interrupted started batch before preparing a fresh export and offers Recover Prior Export whenever any remaining group overlaps it, reusing the frozen batch folder and operation IDs. [Verification evidence](evidence/processor/W49.proc-s115-verify.md).

### S-116 · A held Process Files page can lose its printed-note links when its planned merge skips or fails

- **Raised:** Codex GPT-6 (2026-12-05) and Gemini (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `aea7df8f1`, [candidate 1](../old/W49.proc-arch-review-20261202.md#gemini-cross-family-refute-pass-5-december-2026).
- **Where:** OCR/OCRProcessor+PostOCRFinalizer.swift (`writeHeldOutputs`, `completeRun`); OCR/OCRProcessor+Tagging.swift (`performDocumentMerging`).
- **Suspected behaviour:** `writeHeldOutputs` suppresses single-page note linking (`linkPrintedNotes = false`) for every member of a planned merge segment, and `performDocumentMerging` either skips segments with `sourcePDFs.count <= 1` or catches merge errors while `completeRun` files the unlinked components and overwrites `statusMessage`.
- **Would confirm or clear it:** Run a two-page deferred-output Process Files segment with visible same-page footnote markers under both an injected merge/tag throw and a missing sibling page; verify the filed component PDFs either receive links or surface a persistent warning in `statusMessage` and the run log (with a successful merge as control).
- **Status:** `fixed` — `W49.proc-s116-verify` (this commit). If a planned merge fails or skips with one mapped PDF, Process Files records a note-link warning for the eligible surviving components. The final status and opt-in log name the affected inputs. [Unpatched and patched results](evidence/processor/W49.proc-s116-verify.md).

### S-117 · The printed-note linking pass holds two full qpdf object graphs in parent memory

- **Raised:** Codex GPT-6 (2026-12-05) and Gemini (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `aea7df8f1`, [candidate 2](../old/W49.proc-arch-review-20261202.md#gemini-cross-family-refute-pass-5-december-2026).
- **Where:** OCR/PDFNoteLinkWriter.swift (`ObjectGraph`, `append`, `read`, `verify`); OCR/SearchableArchival.swift (`run`); VisionOCRKit/PDFChildBudget.swift (`capture`).
- **Suspected behaviour:** `PDFNoteLinkWriter.read` requests `--json-key=qpdf` for the whole document, `PDFChildBudget.capture` reads stdout into `Data` uncapped, and `append` keeps `before` live across `after = try read(...)` and `verify` even though `verify` only needs `before.pages` and prior annotation counts on modified pages.
- **Would confirm or clear it:** Generate synthetic PDFs with fixed link-bearing pages and growing ordinary object counts (e.g. 50/250/500 pages); measure captured JSON bytes and parent peak RSS during `PDFNoteLinkWriter.append` (links on vs. off), then release `before` after extracting its minimal verification snapshot.
- **Status:** `fixed` — closed by `W49.proc-s117-verify` (this commit). Patch preparation drains the original qpdf object graph before read-back. Verification retains the original page order and prior annotation counts for modified pages.
- **Evidence:** On the same 500-page synthetic PDF, median parent peak RSS during linking fell from 208.22 MiB to 198.98 MiB. Both qpdf captures remained about 6 MB each. Every linked run preserved the original annotations and verified the new link destinations. [Unpatched and patched results](evidence/processor/W49.proc-s117-verify.md).

### S-118 · Fast & Free preset leaves separate paid ocrPostCorrection armed

- **Raised:** Codex GPT-6 (2026-12-05) and Gemini (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `aea7df8f1`, [candidate 3](../old/W49.proc-arch-review-20261202.md#gemini-cross-family-refute-pass-5-december-2026).
- **Where:** Views/Settings/SettingsPresets.swift (`WorkflowPreset.fastFree.matches`, `.apply`, `WorkflowPresetRow`); Views/OCRView.swift (`postCorrectionRequested`); OCR/OCRProcessor+Pipeline.swift (`makePostCorrection`); OCR/OCRProcessor+OCR.swift (`performOCRCall`).
- **Suspected behaviour:** `WorkflowPreset.fastFree` ("Vision · $0") neither checks nor clears `DefaultsKeys.ocrPostCorrection`, so the preset stays highlighted as `$0` and clicking it leaves paid OpenRouter post-correction armed on Vision runs.
- **Would confirm or clear it:** With `DefaultsKeys.ocrPostCorrection = true` in scratch defaults, assert `fastFree.matches` is `false` before `apply`, `fastFree.apply` clears `ocrPostCorrection`, and a stubbed-transport Vision run sends 0 OpenRouter correction requests.
- **Status:** `fixed` — `W49.proc-s118-verify` (this commit). Fast & Free clears image correction and loses its highlight when correction is enabled. The unpatched run retained a $0.0028-per-page surcharge and made one stubbed OpenRouter request. [Verification evidence](evidence/processor/W49.proc-s118-verify.md).

### S-119 · Allowlisted debug driver lint allowed Release-visible code between split `#if DEBUG` blocks

- **Raised:** Codex GPT-6 (2026-12-05) and Gemini (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `aea7df8f1`, [candidate 4](../old/W49.proc-arch-review-20261202.md#gemini-cross-family-refute-pass-5-december-2026).
- **Where:** `ArchiveProcessor/scripts/lint-release-drivers.sh`.
- **Suspected behaviour:** Checking only line 1 (`#if DEBUG*`) and the last non-blank line (`#endif`) allowed Release-visible declarations between two `#if DEBUG` blocks, top-level `#else`, or `#if DEBUG || true`.
- **Status:** `fixed` — closed by `W49.proc-arch-review-refute-1205-codex` (this commit). `lint-release-drivers.sh` now validates unbroken top-level `#if DEBUG ... #endif` nesting depth across the whole file and proves all three bypasses fail in `--self-test`.

### S-120 · An unrelated same-basename PDF can erase another file's unread-scan warning

- **Raised:** Codex GPT-6 (2026-12-05) and Gemini (2026-12-05). Cross-family code reading at `aa730f05c` and HEAD check at `aea7df8f1`, [candidate 5](../old/W49.proc-arch-review-20261202.md#gemini-cross-family-refute-pass-5-december-2026).
- **Where:** OCR/OCRProcessor+Tagging.swift (`recordNoteLinks`, `forgetOutputWarnings`, merge cleanup); OCR/OCRProcessor+OCR.swift (`recordNoteLinks` caller); OCR/OCRProcessor+PostOCRFinalizer.swift (`noteLinkWarningSuffix`).
- **Suspected behaviour:** `recordNoteLinks` and `forgetOutputWarnings` key and remove entries by `source.lastPathComponent` instead of `standardizedFileURL`, so `dirB/page.jpg` succeeding or being cleaned up erases `dirA/page.jpg`'s unread-scan warning from `noteLinkWarningSuffix` and the run log.
- **Would confirm or clear it:** With scratch inputs `dirA/page.jpg` (unread page `[1]`) and `dirB/page.jpg` (fully read), assert `dirA`'s unread-scan warning survives `recordNoteLinks(.init(), forSource: dirB)` and `forgetOutputWarnings(forSources: [dirB])` in both `noteLinkWarningSuffix` and the run log.
- **Status:** `fixed` — `W49.proc-s120-verify`. Reproduced with two `doc.pdf` files in separate scratch folders. The run summary and log now retain the first warning when the second file succeeds or is removed. Both identify colliding names with distinguishing folder paths. [Unpatched and patched evidence](evidence/processor/W49.proc-s120-verify.md).

### S-121 · A failed queue restore write can erase the saved batches

- **Raised:** 2026-12-06 · W49.proc-arch-review · Codex, reviewed through `f57b87bd9`.
- **Where:** `ProcessingQueueStore.persist(in:)` and `save()`, introduced by `a5c76fb5e`.
- **Observed:** Forced the atomic replacement write to fail by placing a directory at its target path. The unpatched store loaded the batch into memory, logged a write error, and removed the previous queue. An independent read-back through `ProcessingQueueFiles.restore` returned no batch. The same read-back recovered the batch in the successful-write control. The scratch Swift run used the production store and queue code with a path-identity stand-in for file intake.
- **Independent reproduction:** Codex ran the unpatched store at `f1564a5876` against a scratch queue. A directory at the replacement path forced the atomic write to fail. The open window held one batch, the old file disappeared, and a fresh disk read recovered zero batches. The writable control recovered one batch.
- **Status:** `fixed` — `W49.proc-s121-verify`. The store keeps the old files until a save succeeds and reports a failure in Process Files. [Store regression](../ArchiveProcessor/macOS/Tests/ArchiveProcessorTests/ProcessingQueueStoreTests.swift) checks both old copies byte for byte after a failed write, a second window, and exactly one recoverable batch after retry.

### S-122 · Live Capture can keep advertising the old Drive sign-in

- **Raised:** 2026-12-06 · W49.proc-arch-review · Codex source reading at `f57b87bd9`.
- **Where:** `CaptureSession.startCloudRelay`, its `.driveCredentialsChanged` observer, and `relayReceiverDidFail`; `SettingsCaptureTab.signOutDrive`; `DriveAuth.accessToken`; `LiveCaptureView.pairingPayload`. The notification-to-start path was added in `008dd7ed8`.
- **Reproduced:** Codex ran the windowless app at `e92a02e2c` with a scratch backup, fake credentials, and fake Google HTTP. After a Settings credential-change notification, a running watcher kept polling the first account's folder through account change and sign-out. A refused folder setup left Cloud in the decoded QR and a later sign-in never started polling. First sign-in and the already-stopped control passed. The baseline failed five of 27 checks.
- **Status:** `fixed` in `W49.proc-s122-verify`. The [scratch relay regression](../ArchiveProcessor/scripts/test-filerelay.sh) checks first sign-in, account change, sign-out, retry after failed folder setup, and an already-stopped session. A held poll verifies that the replacement waits for the old scan to finish and then polls only the new account's folder. The decoded QR keeps the same LAN fields and advertises Cloud once the current watcher is ready.

### S-123 · Finish can stage a document while its Wi-Fi phone still has a page to send

- **Raised:** 2026-12-06 · `W49.proc-arch-review` · Codex source review at `4f0cb1b61`. The ordering survives the Finish rewrite in `22586a64b`.
- **Where:** `LiveCaptureProcessor.proceedToFinishIfReady`, `completeOpenGroupsForFinish`, and `photoIngested`; `CaptureSession.completeAllOpenDocGroups` and `phonePendingCount`.
- **Reproduced:** Codex ran the windowless app at `2856d19b1`. The LAN listener acknowledged page 1 and a Wi-Fi heartbeat with one page pending. While page 2 was held, Finish offered the tag card and resolving it staged only page 1. The listener then accepted page 2 into the Backup Folder, the app displayed the late-page warning, and the PDF filed after the zero heartbeat contained only page 1.
- **Status:** `fixed` in `W49.proc-s123-verify`. Finish waits for the phone queues to drain before closing open groups. The scratch test checks that the tag card appears after the zero heartbeat and that both pages appear in the staged and filed PDF. It also checks that an already-drained Wi-Fi phone gets its card immediately. The Android USB and Drive controls passed. [Wi-Fi and Android USB regression](../ArchiveProcessor/scripts/test-aoa-capture.sh) · [Drive controls](../ArchiveProcessor/scripts/test-filerelay.sh)

### S-124 · A queue file that cannot be retired can restore a removed batch again

- **Raised:** 2026-12-06 · `W49.proc-arch-review` · Codex source review at `4f0cb1b61` of the `e92a02e2c` recovery seam.
- **Where:** `ProcessingQueueStore.save`, `removeQueueFile`, and `ProcessingQueueFiles.restore`.
- **Suspected behaviour:** The store writes a replacement queue and then tries to unlink the restored files. If an old file remains readable but cannot be unlinked, both copies remain. A subsequent removal writes the updated queue, including an empty replacement when appropriate, but a fresh window or relaunch imports the obsolete queue because restore gives the replacement no authority over its predecessors. A removed or already run batch can reappear and be run again.
- **Observed on `f4b6f3401`.** Codex gave a scratch predecessor the user-immutable flag, restored and removed its batch, then released the first store. The predecessor was still readable and the fresh store restored the removed batch, failing the saved-removal assertion.
- **Status:** `fixed` — `W49.proc-s124-verify`. The atomic replacement identifies the older files it supersedes, including when the queue is empty. The [store tests](../ArchiveProcessor/macOS/Tests/ArchiveProcessorTests/ProcessingQueueStoreTests.swift) cover repeated reopens, cleanup retry, and preservation of previous copies when the replacement write fails.

### S-125 · Migration Wizard handoff can replace an idle Process Files selection

- **Raised:** 2026-12-06 · `W49.proc-arch-review` · Codex source review at `4f0cb1b61` of `fbe7fa083`.
- **Where:** `ArchiveMigrationWizardWindow.handoffStepView`; `OCRView.admitMigrationIntakeFolders`, `add`, and `replaceFiles`.
- **Suspected behaviour:** **Send to Process Files Queue** validates the staged folders, then clears `droppedFiles` whenever the receiving run is neither active nor held. This also clears the selection's folder assignments and capture metadata. An operator who already loaded an unrelated batch and has yet to click Process loses that selection without a replacement prompt. The active-run branch already keeps the current batch and queues the migration separately.
- **Would confirm it:** Load ordinary files into idle Process Files, then send a staged migration batch from the wizard. Check whether the original list and folder assignments vanish while the wizard reports success. Repeat while a run is active as a control.
- **Would clear it:** Successful handoff preserves the idle selection and admits the migration as its own batch, or explicitly refuses while the idle selection is occupied.
- **Reproduced:** Codex ran the Migration Wizard in Tart at `d49394cdc` with a scratch folder tree already loaded in idle Process Files. The file and “Folders kept” note were visible before handoff. After Send, Process Files showed the three staged migration images and their approved metadata. The unrelated file and its folder note were gone.
- **Status:** `fixed` in `W49.proc-s125-verify`. An occupied idle list now receives a clear refusal while the wizard keeps the staged migration ready to retry. The [Tart regression](../ArchiveProcessor/macOS/Tests/ArchiveProcessorUITests/MigrationWizardUITests.swift) checks that the original file and folder assignments remain visible and that the same staged migration reaches Process Files after the user clears the list.

### S-126 · Quitting during migration filing leaves the Wizard with no route back to the saved job

- **Raised:** 2026-12-06 · `W49.proc-arch-review` · Codex source review at `4f0cb1b61` of `c25c0ac9d` and `fbe7fa083`.
- **Where:** `ArchiveMigrationWizardWindow.init` and `onDisappear`; `MigrationWizardModel.init`, `scanAndPropose`, `fileApprovedCopies`, and `makePrivateStateDirectory`; `MigrationSession.fileApproved` and `MigrationImport.bind`.
- **Reproduced:** Codex ran the Wizard model's real filing path on scratch data at `d49394cdc`. The first of two approved PDFs landed before filing was interrupted. The original model still offered Resume Filing. A fresh model, simulating relaunch, opened at Source with no route to the saved review, destination, or retry, even though the ledger and first PDF were on disk.
- **Status:** `fixed` in `W49.proc-s126-verify`. Reopen Filing restores the review and bound destination from the private session. The [regression](../ArchiveProcessor/macOS/Tests/ArchiveProcessorTests/MigrationWizardModelTests.swift) checks that retry rejects a replacement folder at the same path and, once the original folder is back, preserves the first PDF and verifies exactly two outputs. Completed jobs are omitted from the recovery list.

### S-127 · Facing-page filing can override a saved document boundary

- **Raised:** 2026-12-06 · `W49.proc-arch-review` · Codex source review at `4f0cb1b61` of `4d88db01c`.
- **Where:** `OCRProcessor.manualSegPendingEnd`, `manualSegEndAndTag`, `outputMergeSegments`, and `catalogueDrafts`.
- **Suspected behaviour:** Segment & Tag lets the user end a document at the first half of a split photo and give the second half a different document's tags. At output, `outputMergeSegments` forces the halves into one PDF and can split surrounding merge groups. The catalogue still uses the reviewed segmentation for document ownership and takes the merged PDF's document fields from its first input. The second approved document can lose its only catalogue representation.
- **Would confirm it:** In a scratch Segment & Tag run, end the first of two accepted facing pages as a document, approve distinct dates or subjects for both sides, and file. Check which boundaries and fields survived in the filed PDF and companion. Use both halves in one approved segment as a control.
- **Would clear it:** Review enforces the pair before the user commits incompatible segmentation and tags, or filing preserves both approved document identities and fields while keeping the physical pair together.
- **Status:** `fixed` (2026-12-06, `W49.proc-s127-verify`) — Reproduced on baseline `8f1704d18` where catalogue filing dropped the second approved document after merging facing halves. Patched Segment & Tag review, save/replay, resume, and catalogue drafting so both halves of a split facing-page photograph share one document owner and grouping while keeping the untouched preservation pair intact (`ArchiveProcessorTests` 154/154 + `test-text-layer.sh` ALL PASS + `veraPDF` PDF/A-2b).

### S-128 · DMG packaging can accept a libusb kit and apps from the wrong build

- **Raised:** 2026-12-06 · `W49.proc-arch-review` · Codex source review at `4f0cb1b61`. `9d5c63bf0` makes `--no-build` the documented packaging path for a release-matched kit.
- **Where:** `release/build-suite-dmg.sh`, `build_one` and the app identity check; `release/audit-macos-app.py`, `audit_relink_kit`.
- **Suspected behaviour:** `--no-build` skips comparisons of each signed app's version, build, and Git SHA against the requested release. The kit auditor compares the receipt to the Processor found on disk. A stale signed Processor and its matching kit can pass while the DMG name, volume, and Agent Tools use the new requested version. Reader and Notes can likewise be from a different build.
- **Would confirm it:** Use a scratch shell harness with signed-app and kit audit stand-ins. Supply an internally consistent older set for a new requested version and confirm the packaging script reaches staging. Repeat with one stale app and with three matching app identities. Stop before disk-image creation.
- **Would clear it:** Packaging refuses any app whose identity disagrees with the intended release, and accepts the matching prebuilt set.
- **Status:** `cleared` — reproduced and fixed by `W49.proc-s128-verify`. [Shell regression evidence](evidence/core/W49.proc-s128-verify.md)
- **History:**
  - 2026-12-06 Codex GPT-6 reproduced the stale set and each single-app mismatch reaching staging at `3e7b6df30`. The fix applies the version, build number and Git SHA checks to prebuilt bundles. All four stale cases now fail before staging and the matching set still reaches staging.

### S-129 · An out-of-range model date can crash Processor

- **Raised:** 2026-12-06 · Codex Pass 1 · S2 source suspect at `9d392ce5c`.
- **Where:** `GeneratedTags.stringField` in ArchiveCore and its caller `TagGenerator.parseTagResponse` in Processor.
- **Suspected behaviour:** The model response parser hands decoded date components to `stringField`. A numeric value that fits a `Double` but exceeds the integer range reaches a trapping `Int(d)` conversion before the normal date validation can reject it.
- **Would confirm or clear it:** Feed the production tag-response parser a synthetic out-of-range numeric year. Require a recoverable invalid-date result and preserve the existing behavior for ordinary numeric and string dates.
- **Status:** `fixed` · 2026-12-07 · `W50.rc2-core-s129-verify`.
- **History:**
  - Codex reproduced the trap at `7d52d6d01` using the verbatim production parser and a JSON year of `1e100`. A separate Codex GPT-5.6 Sol session reran the test and reproduced the same trap.
  - Date conversion now rejects numeric overflow before Foundation can clamp a floating-point value to `Int.max`. ProcessorCore regressions cover both bounds, ordinary numeric and string dates, and retention of subjects when a date is discarded.

### S-130 · Undoing a Reader tag change can add a subject to Processor's controlled list

- **Raised:** 2026-12-06 · Codex Pass 1 · S2 source suspect at `9d392ce5c`.
- **Where:** `TagChangeLog.follow` and `ProcessorTagChanges.follow`.
- **Suspected behaviour:** Following an incoming rename or removal marks it applied even if the source spelling was absent from the controlled list. Withdrawing the change then adds the spelling to any nonempty controlled list. A subject that was only a suggestion, or was absent altogether, becomes eligible for controlled tagging after Undo.
- **Would confirm or clear it:** Follow and withdraw a change with separate scratch suggestion and controlled lists. Require the controlled list to retain exactly its prior entries when it was untouched, and require restoration when it actually lost a spelling.
- **Status:** `fixed` (2026-12-07, `W50.rc2-core-s130-verify`) — Fixed `TagChangeLog.swift` and `ProcessorTagChanges.swift` so following a Reader tag Undo restores only lists whose entries actually changed without expanding Processor's controlled subject list or suggestions. Verified `26/26` `TagChangeLogTests` passed.

### S-131 · A partial staging write can strand a catalogue filing retry

- **Raised:** 2026-12-06 · Codex Pass 1 · S2 source suspect at `9d392ce5c`.
- **Where:** `CataloguePairFiler.run`, `prepare`, `create`, and `copyPreparedPDF`.
- **Suspected behaviour:** The reserved pending companion and journal names become visible before their contents are fully written. After an interrupted write, retry skips preparing an existing journal or companion and fails to verify its partial bytes. The same operation remains stuck after storage recovers. The prepared PDF already uses a unique temporary file before publishing its reserved name.
- **Would confirm or clear it:** Inject a partial write at each staging boundary in the scratch filer, restore successful writes, and retry the same operation. Require exactly one verified pair and receipt. An unrelated pre-existing occupant must remain intact and cause a refusal.
- **Status:** `fixed` (2026-12-07, `W50.rc2-core-s131-verify`). On `422ddd21f` the [scratch filing regression](../packages/ArchiveCore/Tests/ArchiveCoreTests/CataloguePairFilerTests.swift) wrote half the companion or journal bytes before returning `ENOSPC`. Retrying the same operation failed with `.malformedJSON` or `.journalInvalid`, respectively. A separate Codex reviewer (GPT-6.1 Sol) confirmed the reproduction and checked the fix. The filer now flushes complete staging files before claiming the reserved names with exclusive renames. Both retries produce exactly one verified pair and receipt, and the foreign-occupant control preserves the existing bytes.

### S-132 · Catalogue export can omit a split-document member and report success

- **Raised:** 2026-12-06 · Codex Pass 1 · S2 source suspect at `9d392ce5c`.
- **Where:** `CatalogueExport.closure` and `CatalogueReader.readFile`.
- **Suspected behaviour:** The export skips every missing companion when finding a split owner's members. That failure also occurs for an online PDF carrying Suite identity whose companion is gone. The export can publish a subset as complete even though it cannot determine whether that PDF belongs to the document.
- **Would confirm or clear it:** Remove only the companion of a real member in the existing scratch split-export fixture. Require the owner export to withhold publication. Restore the member for a positive control and separately keep a truly plain, unrelated PDF without a companion.
- **Status:** `fixed` · 2026-12-07 · `W50.rc2-core-s132-verify`.
- **Verification:** On unpatched `12f8a4c8c`, Codex removed the split member's companion from the scratch fixture. Export returned success with only the owner in its manifest and created the destination. The exporter now checks the PDF identity retained by the scan and reports the missing companion before staging. Restoring the companion lets the same export succeed with both members. An unrelated plain PDF without a companion can remain in the archive.

### S-133 · A large year can crash Notes while entering a Hebrew date

- **Raised:** 2026-12-06 · Codex Pass 1 · S2 source suspect at `9d392ce5c`.
- **Where:** `DateFieldEntry.resolve`, `DisplayCalendar.monthsInYear` / `fixed(from:)`, and `CalendarArithmetic.isHebrewLeap`.
- **Suspected behaviour:** The Date field accepts a positive year representable as an integer and constructs Hebrew month choices before checking the supported stored-date range. Leap-year arithmetic can overflow while the inspector is still resolving the typed value.
- **Would confirm or clear it:** Exercise the date-entry path with an out-of-range year and require a validation hint. Keep ordinary dates and dates whose local Hebrew year exceeds 9999 but maps to a supported stored day as controls.
- **Status:** `fixed` (2026-12-07, `W50.rc2-core-s133-verify`) — Bounded alternate-calendar year/date arithmetic in `DisplayCalendar.swift` and `DateFieldEntry.swift` before month lookup/conversion. Verified `10/10` `DateFieldEntryCoreTests` passed including `testNotesHebrewEntryRejectsAnOversizedYear` and `testNotesDateEntryUsesEachCalendarsStoredYearLimit`.

### S-134 · An interrupted container Undo can leave no active container record

- **Raised:** 2026-12-06 · Codex Pass 1 · S2 source suspect at `9d392ce5c`.
- **Where:** `ContainerFileStore.putBackSetAside`, called by Reader's container-edit Undo.
- **Suspected behaviour:** On a volume using the three-rename fallback, the first rename parks the active record at a temporary name. Interruption before the second rename leaves the active name absent. A subsequent Undo refuses because its expected active file is missing. The files are still on disk, but the normal reader and Undo have no published recovery state.
- **Would confirm or clear it:** Fault-inject interruption after the first fallback rename, then reopen the scratch store and retry Undo. Require a valid active record or explicit recoverable state with both versions retained. Normal Undo and Redo should still exchange the two versions.
- **Status:** `fixed` · 2026-12-07 · `W50.rc2-core-s134-verify`.
- **Evidence:** Codex forced the fallback on scratch data at `37a65c43a`. After the first rename, `ContainerFileStore.load` found no active record and Undo returned `changedSinceRead` on retry. The fix keeps the active version in place until its replacement is ready. The [SwiftPM regressions](../packages/ArchiveCore/Tests/ArchiveCoreTests/ContainerFileStoreTests.swift) interrupt each rename, check both versions byte for byte through retry and Redo, and confirm a conflicting backup is preserved and refused.

### S-135 · Notes can keep indexing an old version after a disk restore

- **Raised:** 2026-12-06 · Codex Pass 1 · S2 source suspect at `9d392ce5c`.
- **Where:** `NotesIndex.upsertRow` and the app's `NotesIndexer.launch` / `extractRow`.
- **Suspected behaviour:** The indexer rereads the file when its modification time changes. The index silently discards a valid disk replacement whose modification time predates the previous copy, treating it as an out-of-order app save. Normal reloads keep finding the same difference and cannot replace the stale title, search text or provenance.
- **Would confirm or clear it:** Index a scratch note, replace it with changed bytes bearing an older ordinary modification time, and reload twice. Require only the replacement's metadata and search hits. Preserve the existing reverse-order app projection regression.
- **Evidence:** On unpatched `038f64528`, Codex's [scratch SwiftPM regression](../packages/ArchiveNotesCore/Tests/ArchiveNotesCoreTests/ExtractSourcesIndexTests.swift) replaced an indexed extract with an older copy. Both reloads retained the original title, modification time, full-text hits, and source links. The fixed regression also delivers a delayed save and scan after the restore, then verifies that a subsequent app save indexes normally.
- **Status:** `fixed` · `W50.rc2-core-s135-verify` (this commit). Rows from real notes are checked against the current file when they reach the index. Unchanged timestamps still skip extraction, and the reverse-order projection regression still passes.

### S-136 · Imported Notes numbers can terminate indexing or folder restore

- **Raised:** 2026-12-06 · Codex Pass 1 · S2 source suspect at `9d392ce5c`.
- **Where:** `FrontMatterCodec.parseFrontMatter`, `Item.sortKey`, `DocumentTags.sortDateKey`, and `NotesIndex.bindItemColumns` / `insertFolder` / `updateFolder`.
- **Suspected behaviour:** Disk decoding admits metadata integers wider than the index bindings. Out-of-range note quality or organization sort order traps on conversion to a 32-bit integer. An invalid archival date can also fall through to unchecked legacy date arithmetic before it reaches the index.
- **Would confirm or clear it:** Exercise normal scratch library indexing and organization restore with oversized numeric quality, date and sort-order fields. Expect recoverable handling and continued access to unaffected notes and folders. Keep ordinary values and supported dates as controls.
- **Evidence:** On unpatched `37a65c43a`, Codex ran three [scratch SwiftPM regressions](../packages/ArchiveNotesCore/Tests/ArchiveNotesCoreTests/ImportedMetadataTests.swift) separately. An oversized date stopped index-row construction, and oversized quality and folder sort order each trapped on a 32-bit conversion. The regressions now verify that notes remain searchable, a Julian-valid date and ordinary ratings retain their values, and folder orders round-trip through restore, update, and reopen with their memberships and template assignments.
- **Status:** `fixed` · `W50.rc2-core-s136-verify` (this commit).

### S-137 · An unrelated Notes edit can erase part of an unknown YAML field

- **Raised:** 2026-12-06 · Codex Pass 1 · S1 source suspect at `9d392ce5c`.
- **Where:** `FrontMatterCodec.parseFrontMatter`, `isIndented`, and `encode`.
- **Suspected behaviour:** Unknown fields capture indented continuation lines only up to the first blank line. For a valid multiline field with multiple paragraphs, later indented lines are dropped by the outer parser and absent from the next full save. The note format promises to preserve unknown front-matter keys.
- **Would confirm or clear it:** Save an unrelated field through the regular scratch Notes store and require the complete unknown field, blank separator and body to remain. Use a multiline literal and a nested field as fixtures.
- **Evidence:** Codex reproduced the loss on unpatched `69a51b721` through `NoteStore.withItem`. Saving the roundup flag dropped lines from both the literal and the nested YAML fields. The same regression now passes through two saves and reopens, preserving both fields, their blank lines, and the Markdown body. All 24 ArchiveNotesCore SwiftPM tests passed.
- **Status:** `fixed` · `W50.rc2-core-s137-verify` (this commit).

### S-138 · A multiline Zotero title or citation can be truncated on reopening a note

- **Raised:** 2026-12-06 · Codex Pass 1 · S2 source suspect at `9d392ce5c`.
- **Where:** `FrontMatterCodec.quoteScalar` / `parseFrontMatter` and Notes' Zotero autofill in `NotesModel+ItemsAndBody`.
- **Suspected behaviour:** Zotero text can contain internal line breaks. The encoder puts those breaks directly in a scalar that the decoder reads one line at a time. The freshly saved note can reopen with only its first title or citation line.
- **Would confirm or clear it:** Save and reopen scratch Notes autofill from a synthetic multiline Zotero title and citation. Require faithful round-trip data or an explicit normalization before save. Use single-line values and literal escape characters as controls.
- **Evidence:** The scratch `NoteStore.withItem` regression failed on unpatched `86af24adb`. The title and citation reopened with only their first lines, and an indented citation line was read as a separate field. The codec now escapes LF and CR in quoted scalars and restores them on read. The same test preserves mixed line endings, literal backslashes, quotes, and the Markdown body. All 25 ArchiveNotesCore SwiftPM tests passed.
- **Status:** `fixed` · `W50.rc2-core-s138-verify` (this commit).

### S-139 · Template autosave can overwrite text saved by another editor

- **Raised:** 2026-12-06 · Codex Pass 1 · S1 source suspect at `9d392ce5c`.
- **Where:** `NoteStore.withTemplate` / `withEntry`, `NotesModel.setTemplateBody`, and `NoteEditorPane` template save.
- **Suspected behaviour:** Template autosave sends only the in-app replacement body. The store loads the newest file and overwrites its body without comparing it with the editor's original snapshot. Ordinary note body saves already use a coordinated expected-body check.
- **Would confirm or clear it:** Open a scratch template, change its body in a second editor, and trigger autosave from the stale template editor. Require the external text and the pending draft to remain recoverable. Keep a metadata-only external edit as a control.
- **Evidence:** On unpatched `1c3049ccf`, the scratch template save replaced the outside text and produced no recovery template. The metadata-only control passed. With the fix, autosave compares against the editor's loaded body, preserves the outside file byte for byte on conflict, and creates a separate recovered template. The metadata-only case still saves the draft and keeps the outside metadata.
- **Status:** `fixed` · `W50.rc2-core-s139-verify` (this commit).

### S-140 · Trash can report success and discard the note's folder placements

- **Raised:** 2026-12-06 · Codex Pass 1 · S1 source suspect at `9d392ce5c`.
- **Where:** `NoteStore.delete` / `putBack` and `NotesModel+OrganizationAndTrash.putBack`.
- **Suspected behaviour:** The regular app moves the note before writing its Trash record and ignores a later write failure. The app then removes the original memberships. Put Back reads an absent record as an empty folder list, so the note returns without its saved placements.
- **Would confirm or clear it:** Inject a receipt write failure into a scratch delete of a note filed in two folders. Require the delete to leave the note and placements intact or leave a recoverable receipt usable by Put Back. Keep the successful delete and restore path as a control.
- **Status:** `fixed` (2026-12-07, `W50.rc2-core-s140-verify`). The [scratch app regression](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/NotesTrashTests.swift) failed on `b88dd9647`: confirming delete reported success, listed the note in Trash with no former folders, and removed both live placements. The fix writes the receipt before moving the note and keeps the placements until the move succeeds. The regression now passes, as do the two-folder Put Back control and the check that a failed placement removal brings the note home.

### S-141 · A mismatched Notes container can shadow the right note in search

- **Raised:** 2026-12-06 · Codex Pass 1 · S2 source suspect at `9d392ce5c`.
- **Where:** `NoteStore.mdURL(for:in:)` / `loadEntry` / `allItemRefs`, and `NotesIndexer.extractRow`.
- **Suspected behaviour:** The store trusts the lone Markdown file in a UUID folder without checking its internal ID. The indexer creates its row from the Markdown ID, which can disagree with the folder it walked. A mismatched restored copy can create an unopenable row or replace a genuine note's search projection. The guarded write route already checks the two IDs.
- **Would confirm or clear it:** Load a scratch library containing a genuine note and a restored copy with a mismatched container ID. Require the genuine note to remain searchable, the mismatch to be surfaced, and an edit of the mismatched occurrence to preserve its bytes.
- **Status:** `fixed` (2026-12-07, `W50.rc2-core-s141-verify`). The [SwiftPM scratch regression](../packages/ArchiveNotesCore/Tests/ArchiveNotesCoreTests/ExtractSourcesIndexTests.swift) failed on `f48cb4a68`. Reloading replaced the genuine note's search result with the restored copy, and a whole-note save rewrote the copy. ArchiveNotesCore now verifies the Markdown ID against its folder when reading, indexing and saving. Reload keeps the genuine note searchable, repairs a cache shadowed by the newer copy, and leaves the rejected copy's bytes intact.

### S-142 · Ordinary Notes writes do not pin the destination to the selected library

- **Raised:** 2026-12-06 · Codex Pass 1 · S1 source suspect at `9d392ce5c`.
- **Where:** `NoteStore.createEntry`, `saveEntry`, and `writeReservedAsset`. The guarded counterpart is `GuardedNotesDirectory`.
- **Suspected behaviour:** Ordinary app saves and asset writes mutate paths derived from the entry directory. Their checks compare paths against that same directory without establishing that the underlying occurrence is still inside the selected library. Ambient filesystem permission is broader than the store's library boundary.
- **Would confirm or clear it:** Add a defensive store regression using a stand-in directory identity outside the authorized library. Require refusal before mutation and verify an ordinary in-library save and asset write still succeed.
- **Status:** `fixed` (2026-12-11, `W50.rc2-core-s142-verify`). Confirmed on unpatched code by `LibraryPinnedWriteTests`: through a symbolic link standing in for a note folder, `assets/`, `items/` or `Templates/`, ordinary saves, creates and asset writes changed the outside folder. `NoteStore.pinToLibrary` now walks each folder below the library root by descriptor, refusing a link or another volume, before every ordinary write, delete and put back. Binding the write itself to the checked folder: `W50.rc3-bound-write`.

### S-143 · Replacing CLI grants can skip fencing an active scope

- **Raised:** 2026-12-06 · Codex Pass 1 · S2 source suspect at `9d392ce5c`.
- **Where:** `ReadService.replaceConfiguration` / `prepare` and `Storage.acquireAllLocks`.
- **Suspected behaviour:** Configuration replacement snapshots scope IDs under one lock acquisition and reloads policy under a later acquisition. A grant added between those steps and omitted from the replacement belongs to neither lock list. Replacement can save the revocation and retire its cache without waiting for that scope's in-flight operation.
- **Would confirm or clear it:** Use a deterministic lock-scheduling regression with scratch grants. Require replacement to fence all operations from its actual predecessor policy, including when the initial scope list changed. Keep the existing single-revocation test as a control.
- **Status:** `fixed` (2026-12-11, `W50.rc2-core-s143-verify`). On unpatched `90ae53280`, a [deterministic regression](../packages/ArchiveSuiteCLI/Tests/ArchiveSuiteOperationsTests/ReadTests.swift) paused a replacement after its scope snapshot, added a second grant, held a read on it, and saw the replacement revoke that scope without waiting. Replacement now reloads the policy under its locks and, if the predecessor has a grant it has not locked, adds that scope and locks again (at most eight tries). The single-revocation test still passes as the control.

### S-144 · MCP cancellation releases the reply slot while the operation is still active

- **Raised:** 2026-12-06 · Codex Pass 1 · S2 source suspect at `9d392ce5c`.
- **Where:** `MCPStdio.handle` / `waitForReply` / `send`, and the tool handlers in `ArchiveMCP.run`.
- **Suspected behaviour:** Cancellation cancels a reply-waiting task and clears the active ID and retained response. The SDK tool handler runs separately. A normal cancellation can release an in-progress publication's lease or admit the next request before the earlier handler finishes. Reply publication checks only whether some request is active. The existing cancellation smoke targets an unknown ID and does not cover the race.
- **Would confirm or clear it:** Pause a scratch MCP request in flight, cancel it through the client, and check that its reply and lease cannot affect the next request. Include an in-progress response publication and keep the unknown-ID and normal sequential controls.
- **Status:** `fixed` (2026-12-11, `W50.rc2-core-s144-verify`). On unpatched `aa3a796ca`, three [scratch MCP regressions](../packages/ArchiveSuiteCLI/Tests/ArchiveSuiteOperationsTests/MCPStdioTests.swift) failed: with a request held in flight by its scope lock and then cancelled, the next request was admitted and its reply was lost to the cancelled one's late reply; the cancelled request's lease stayed held after it finished; and a cancel during a stalled image publication released the lease mid-write and let the next reply interleave into the stream (malformed JSON). Cancellation now only marks the active request; a reply publishes, releases its lease and admits the next request only when its ID is the active one, and a cancelled reply that has not started is suppressed. The unknown-ID and sequential controls still pass.

### S-145 · An inline tag edit can land on a replacement file

- **Raised:** 2026-12-06 · Reader Codex Pass 1 · S1 source suspect at `4d423aa53`.
- **Where:** `AppKitTableView.Coordinator.controlTextDidBeginEditing`, `commitInProgress`, `controlTextDidEndEditing`, and `NavigationModel.commitSubjectEdit` / `applyDelta`.
- **Suspected behaviour:** The token field freezes the visible tags and a URL at edit start. If a different PDF is filed under that URL during the edit, the commit still computes the user's delta from the original tags, but `liveIdentity()` captures the replacement immediately before the write. The coordinated check then verifies the replacement against itself. Re-reading a cached row at commit time also accepts the current occupant without comparing it to the file that supplied the field.
- **Would confirm or clear it:** Start an inline edit on a scratch Finder-tagged PDF, replace the selected occurrence at the same path while the field is open, and commit. Require a refusal, unchanged tags on both files, and a successful control when Finder changes an unrelated tag on the original file.
- **Status:** `fixed` (2026-12-09, `W50.rc2-reader-s145-verify`). Confirmed on unpatched code by Claude Opus 5.5 (raised by Codex, so the reproduction is cross-family): with an inline edit open on a scratch Finder-tagged PDF, the original was moved aside and another PDF filed at its path, and committing "Ledger proof" by Return or by leaving the field wrote it onto the replacement while the moved original kept its tags. The field now records the discovered identity of the file whose tags it shows; the edit's first keystroke checks the file at the path still has that inode and pins its `FileIdentity`, which `commitSubjectEdit` checks up front and `applyDelta` hands to `TagWriter`'s coordinated check. A replaced file is refused with a status line and neither file changes (`InlineTagEditingTests.testInlineEditRefusesAReplacementFiledUnderTheSamePath`, four routes: Return or leaving the field, replaced before or after typing began). The control, a Finder tag added to the same file during the edit, still commits and keeps that tag (`testInlineEditKeepsAnUnrelatedFinderTagAddedToTheSameFileDuringTheEdit`). Residual, noted by the Tier-2 review: in catalogue mode the asynchronous companion save is still addressed by path after the up-front check; the shared bound-write primitive (`W50.rc3-bound-write`) covers that class.

### S-146 · Zotero export can write beyond the approved destination

- **Raised:** 2026-12-06 · Reader Codex Pass 1 · S1 source suspect at `4d423aa53`.
- **Where:** `NavigationModel.exportToZotero` and `zoteroDestinationRefusal` in `NavigationModel+Zotero.swift`.
- **Suspected behaviour:** The save panel result is checked for archive containment on the main actor. The detached task gathers the records and then atomically replaces the item at the original URL by pathname. The destination parent can change between validation and writing. The export never binds the write to the checked directory or rechecks archive containment at publication. A redirected destination can therefore put CSL-JSON into a protected tree and replace an existing file there.
- **Would confirm or clear it:** Pause a scratch export between validation and publication and simulate a changed destination parent. Require a refusal and no changes to scratch files, with separate controls for an unchanged outside destination and a destination inside a granted archive.
- **Status:** `fixed` (2026-12-09, `W50.rc2-reader-s146-verify`). Confirmed on unpatched code by Claude Opus 5.5 (raised by Codex, so the reproduction is cross-family): after the destination check passed for a scratch folder outside the archive, the folder was moved aside and replaced by a link to a scratch archive folder while the records were gathered, and the export replaced the archive's own `export.json` (12 bytes became the 89-byte export). The save panel grants only the chosen file, not its folder (a `sandbox-exec` probe: even an `O_EVTONLY` open of the folder is refused), so the export now opens the file itself before gathering, through its folder's real path with `O_NOFOLLOW_ANY`, refuses it when its real location is in or under a protected folder (path and device/inode walk) or the chosen name no longer names it, checks again just before writing, and writes through that descriptor. A file the export created is removed on failure only through a link-free path (`AT_SYMLINK_NOFOLLOW_ANY`) and only if it is still that inode. Hard links and links are refused. Regressions in `ZoteroExportReaderTests`: folder swapped for a link, folder moved into the archive, folder swapped between the last check and the write (lands in the checked file; mutation to a path write fails it), controls for an unchanged destination, a new file, a link into the archive and a hard or symbolic link to an archive file.

### S-147 · A failed catalogue save can consume an inline tag draft

- **Raised:** 2026-12-06 · Reader Codex Pass 1 · S2 source suspect at `4d423aa53`.
- **Where:** `AppKitTableView.Coordinator.commitInProgress`, `NavigationModel.commitSubjectEdit`, `editCatalogueSubjects`, and `editCatalogue`.
- **Suspected behaviour:** The token field advances its edit base when the model returns true. In Catalogue Mode true means the asynchronous save started. If the writer then refuses the only target, the field still treats the failed token as saved. Return or leaving the field calculates an empty delta for that token. Continuing to type can save later tags while the refused token silently drops out on reload.
- **Would confirm or clear it:** Force one catalogue conflict or write refusal after Return in an inline scratch edit. Keep that field active and retry after resolving the conflict. Require the refused token to remain pending and to save once, with a verified earlier token and a successful Finder-mode edit as controls.
- **Reproduced:** On `25b6b0379`, a held scratch directory lock forced the second inline Return save to fail. The first tag remained on disk. The second tag incorrectly entered the edit base, and Return after unlocking left it absent from the catalogue. The Finder-mode control passed. A separate Codex reviewer confirmed the reproduction from the test and its results.
- **Status:** `fixed` (2026-12-07, `W50.rc2-reader-s147-verify`). Reader advances the edit base after verification. Return retries the pending draft with the field still active. Edits submitted during an in-flight save are applied from the resulting base. [Regression tests](../ArchiveReader/macOS/Tests/ArchiveReaderTests/InlineTagEditingTests.swift).

### S-148 · A transient PDF read failure can become a permanent search miss

- **Raised:** 2026-12-06 · Reader Codex Pass 1 · S2 source suspect at `4d423aa53`.
- **Where:** `ContentIndexer.launch` and `extractRow`, `ContentIndex.existingStamps`.
- **Suspected behaviour:** If a readable PDF temporarily fails to open after discovery, extraction produces an unreadable, empty-text row with the discovery stamp. The successful SQL write settles the pass without an indexing failure. Future passes and warm launches include the unreadable row in `existingStamps`, so an unchanged modification time, inode and size prevent retries after access returns.
- **Would confirm or clear it:** Fail one PDF open at the existing scratch extraction seam, then restore readability without changing the stamp. Require a later full pass and warm reopen to recover a known word, with controls for readable textless and genuinely unreadable PDFs.
- **Reproduced:** Both focused regressions failed on `e39b9af46`. After one injected open failure, the real indexing pipeline skipped the unchanged scratch PDF and missed its known word both on a later pass and after reopening the saved index. [Regression tests](../ArchiveReader/macOS/Tests/ArchiveReaderTests/ContentIndexFreshnessTests.swift).
- **Status:** `fixed` · `W50.rc2-reader-s148-verify` (2026-12-07). Later passes retry unreadable rows, including rows already saved in the index. The PDF regained its search hit and standard status through both routes. A damaged PDF stayed unreadable and a readable textless PDF kept its status without another extraction. All 74 focused ArchiveReaderTests passed under the shared Mac lock.

### S-149 · An open SQLite index can report failed searches as no matches

- **Raised:** 2026-12-06 · Reader Codex Pass 1 · S2 source suspect at `4d423aa53`.
- **Where:** `ContentIndex.open`, `rankedHits` and `catalogueHits`, `ContentIndexer.openForQuery` and `searchRanked`.
- **Suspected behaviour:** The indexer's health check covers opening the connection. Once open, `rankedHits` returns an empty array when preparation fails and exits its step loop on a SQLite error just as on completion. A failed read from an already-open index can therefore surface a zero or partial hit count with healthy status. Catalogue rule reads also lose SQLite failures at the query boundary.
- **Would confirm or clear it:** Open and populate a scratch index, then inject a SQLite read failure during a valid OCR query and a catalogue text rule. Require an unavailable or incomplete result through the model and keep a genuine zero-hit query as a separate control.
- **Status:** `fixed` (2026-12-09, `W50.rc2-reader-s149-verify`). Confirmed on unpatched code by Claude Opus 5.5 (raised by Codex, so the reproduction is cross-family): on a populated scratch index that the indexer had opened and searched cleanly, dropping the OCR or catalogue FTS table through a second connection (prepare failure) and overwriting the closed file's `fts_data` or `catalogue_fts_data` root page (open succeeds, the query prepares, the step fails; a raw probe checks both) each made an OCR search or catalogue rule answer no hits while `ContentIndexer.failure` stayed nil; a genuine zero-hit query was healthy too. `rankedHits` and `catalogueHits` now record each read with the SQLite message of a failed prepare or a step that ended in an error (an expression FTS5 rejects as written stays a healthy zero), and the indexer's search entry points report it as `unavailable`, which the list already shows as "OCR search unavailable". A failed read stays reported across a clean read of another table or expression, a query that only opens the index and a finished pass, until that same read succeeds or the index is replaced; a pass's `incomplete` is shown again afterwards. Regressions: `ContentIndexReadFailureTests` (four failure routes, the zero-hit and rejected-expression control, the recovery rules). Near-spelling suggestions and snippets still read without this check (KNOWN_ISSUES).

### S-150 · An outdated prune can remove search rows for files that are back

- **Raised:** 2026-12-06 · Reader Codex Pass 1 · S2 source suspect at `4d423aa53`.
- **Where:** `ContentIndexer.pruneIfSettled`, `pruneExcluded`, and `ContentIndex.deletePaths`.
- **Suspected behaviour:** The two-emission prune checks its generation on the main actor, then suspends to delete on the database actor. The deletion can land after a newer snapshot has put a file back. The explicit exclusion path also launches a detached delete from a captured prefix with no supersession check. Re-including an unchanged file can leave its search row missing when indexing skipped the existing stamp before the late delete.
- **Would confirm or clear it:** Hold a scratch prune at its final database hop, restore or re-include the file, and let the new indexing pass finish before releasing the prune. Require the expected hit to survive and verify that a genuinely absent or still-excluded row is evicted.
- **Reproduced:** On `e98e186aa`, by Claude Opus 5.5 (raised by Codex, so cross-family): a scratch prune held just before its delete removed the row and the OCR hit of a file that a newer unsettled snapshot had listed again (its pass skipped the unchanged row), and of a folder re-included after its exclusion prune started. A newer settled snapshot was already safe: its prune cancels the held task, and `deletePaths` refuses a cancelled one.
- **Status:** `fixed` (2026-12-09, `W50.rc2-reader-s150-verify`). Each indexing file set is recorded when it is handed over, and a prune's delete spares any path a set recorded since its decision lists, checked in the delete's own database turn. With one archive, changing the excluded folders now reaches indexing too, so a re-included folder is listed and indexed again. A file still absent or a folder still excluded is evicted as before. [Regression tests](../ArchiveReader/macOS/Tests/ArchiveReaderTests/ContentIndexerPruneFenceTests.swift).

### S-151 · Indexing can overwrite a newer item-field correction with an older one

- **Raised:** 2026-12-06 · Reader Codex Pass 1 · S2 source suspect at `4d423aa53`.
- **Where:** `ContentIndexer.launch` and `syncUserFields`, `ContentIndex.upsertBatch` and `setUserFields`, and `NavigationModel.syncItemFieldsToIndex`.
- **Suspected behaviour:** The extraction pass snapshots corrections before kicking off PDF work and embeds those values in every later upsert. The separate correction sync can finish in the meantime. For a first-time row `setUserFields` skips the missing row. For an existing row the extraction upsert can replace the newer projection. In either case the correct value is on disk, while the Item fields column and search can keep the older value until another pass.
- **Would confirm or clear it:** Hold scratch extraction after the correction snapshot, save a new correction, let its sync finish, then complete extraction. Require the final column value and text hit to use the saved correction for both new and existing rows.
- **Reproduced:** On `071ac84e9`, by Claude Opus 5.5 (raised by Codex, so cross-family). A scratch pass was held at extraction after it had read the corrections. A new title was then saved and synced, and extraction finished. For a first-time row and for an existing row extracted again, the Item fields column and search both kept the older title.
- **Status:** `fixed` (2026-12-09, `W50.rc2-reader-s151-verify`). Each correction sync is counted before it reads anything. Once a sync has run during the pass, the pass reads the corrections of the files it just wrote again after each write, and repeats while another sync starts during that read. [Regression tests](../ArchiveReader/macOS/Tests/ArchiveReaderTests/ItemFieldsPassOrderTests.swift).

### S-152 · Two byte-distinct file paths can crash ranked OCR search

- **Raised:** 2026-12-06 · Reader Codex Pass 1 · S2 source suspect at `4d423aa53`.
- **Where:** `ContentIndex.readPath` and `rankedHits`, `NavigationModel.runFullTextSearch` (rank-map construction).
- **Suspected behaviour:** SQLite and the library's byte-keyed path identity can represent two different paths whose Unicode spellings are canonically equivalent. A query returning both paths passes them straight to `Dictionary(uniqueKeysWithValues:)` using Swift `String` keys, which compare the two as equal and trap. A safe rank-map initializer alone would still collapse the hits if the surrounding path sets kept the same equivalence.
- **Would confirm or clear it:** Seed scratch index results with two byte-distinct, canonically equivalent paths that match one OCR word. Drive the model's ranked search and require both distinct rows, separate ranks and no crash. Keep an ordinary distinct-name control.
- **Status:** `fixed` (2026-12-09, `W50.rc2-reader-s152-verify`). Confirmed on unpatched code: with a second index row in the other Unicode spelling, the real ranked query trapped in `runFullTextSearch` with `Fatal error: Duplicate values for key` (Claude Opus 5.5; Claude Sonnet 5.5 checked the log and source separately and confirmed it). The OCR hit set, both rank maps (`ftsRank`, the smart folder's `baseRank`), the list's relevance sort and the smart folder's text-rule hits are now keyed by the path's bytes (`UTF8Key`), as the library keys rows. Both spellings are listed with their own ranks, and a word only one spelling holds lists that one alone. [Regression test](../ArchiveReader/macOS/Tests/ArchiveReaderTests/ByteDistinctSearchPathTests.swift). The keyword-in-context previews are still keyed by `String`: S-237.

### S-153 · One archive can change how another archive classifies its files

- **Raised:** 2026-12-06 · Reader Codex Pass 1 · S2 source suspect at `4d423aa53`.
- **Where:** `ArchiveLibrary.setRootItemTypeColours` and `parse` in `ArchiveLibrary+WritesAndRows.swift`, `NavigationModel.startWorkspaceArchive` and `applyItemTypePreferences`.
- **Suspected behaviour:** Each root can have its own mapping from Finder colours to older Box and Folder markers, but all `ArchiveLibrary` instances read and overwrite a single static mapping. Starting another root can change how an already-open root interprets its next full scan or file event. This can hide ordinary documents from document filters, admit markers as documents, or block Segment Export.
- **Would confirm or clear it:** Open two scratch roots with different mappings, then rescan and re-inspect a coloured PDF in each. Require each archive to retain its own classification and marker filtering across both start orders and after removing the other root.
- **Reproduced:** On `42893144c`, two scratch archives contained identical red-labelled PDFs. In both opening orders, the first archive took on the second archive's interpretation on file reinspection and rescan, including after the second archive closed. The focused regression failed six assertions.
- **Status:** `fixed` (2026-12-07, `W50.rc2-reader-s153-verify`). Each library applies its archive's setting to live and cached Finder rows. A held revalidation verified that changing the setting reclassifies the owning archive's cached row and leaves the other archive's document classification intact. All 29 focused ArchiveReader tests passed through `xcodebuild test` under the shared Mac lock. [Regression tests](../ArchiveReader/macOS/Tests/ArchiveReaderTests/ItemTypeTests.swift).

### S-154 · A workspace research export can omit or misread a secondary archive's records

- **Raised:** 2026-12-06 · Reader Codex Pass 1 · S2 source suspect at `4d423aa53`.
- **Where:** `NavigationModel.exportResearch` and `gatherResearchRows` in `NavigationModel+ResearchExport.swift`.
- **Suspected behaviour:** Finding Aid for Current List takes the combined displayed rows, then interprets every row with the primary root's link target, JPEG partner index, catalogue mode and container tree. A secondary row cannot produce its own durable link, so the finding aid fails. Other formats can report a successful export with missing links or the wrong source fields because the same row is treated as a primary-archive record.
- **Would confirm or clear it:** Export a scratch workspace list with a Finder-tagged primary archive and a catalogue-mode secondary archive. Require both rows in display order, the correct per-root fields and links, and a working single-archive control.
- **Confirmed:** With the export routing from `66cf6b3a9`, the single-archive CSV control passed. The mixed RIS export omitted the catalogue row's title and link, and the mixed CSV export failed. A separate reviewer confirmed the test evidence.
- **Status:** `fixed` · `W50.rc2-reader-s154-verify`. Research exports use each row's owning archive for its metadata mode, container values, and durable link with its JPEG partner. Exports preserve display order and keep logical documents from the same PDF together. `ReaderWorkspaceTests.testCurrentListResearchExportUsesEachRowsArchive` covers the mixed exports and the single-archive control.

### S-155 · Improve OCR receipts can skip a workspace archive or be acknowledged by the wrong index

- **Raised:** 2026-12-06 · Reader Codex Pass 1 · S2 source suspect at `4d423aa53`.
- **Where:** `NavigationModel.checkImproveOCRReceipts`, `ContentIndexer.forget`, and `ContentIndex.bindPath`.
- **Suspected behaviour:** The receipt scan captures paths from the primary library only, so a secondary archive never receives the forced content refresh. A root switch during a detached scan can also match an old primary path and pass it to the new primary cache. An out-of-scope path binds SQL NULL and deletes nothing, yet the caller can mark the receipt seen. A PDF whose freshness stamp survives the Processor's change can then keep stale OCR results.
- **Would confirm or clear it:** Use a scratch receipt for an unchanged-stamp replacement in an additional archive and repeat with a controlled primary switch during the scan. Require invalidation and reload against the matching archive, or an unseen receipt if that archive is no longer open.
- **Status:** `fixed` (2026-12-07, `W50.rc2-reader-s155-verify`). On `25b6b0379`, an unchanged-stamp replacement retained stale OCR in the secondary archive. A controlled switch after matching the old primary falsely acknowledged its receipt. Reader now invalidates and requests a viewer reload for the owning archive before marking the receipt seen. A closed archive's receipt stays pending and takes effect on reopening. All 48 focused ArchiveReaderTests passed under the shared Mac lock. [Workspace regressions](../ArchiveReader/macOS/Tests/ArchiveReaderTests/ReaderWorkspaceTests.swift).

### S-156 · Combined Segment Export can embed stale Finder metadata

- **Raised:** 2026-12-06 · Reader Codex Pass 1 · S2 source suspect at `4d423aa53`.
- **Where:** `SegmentPDFExport.prepare`, `open`, and `assemble` in `SegmentPDFExport.swift`.
- **Suspected behaviour:** Legacy preparation reads current PDF bytes and current item-field corrections, but it takes subjects and dates from the selected `ArchiveFile` rows, including warm-cache rows. A Finder-tag edit leaves the PDF bytes and inode intact, so source verification passes. The new companion can record obsolete dates or subjects as facts even before the export preview is shown.
- **Would confirm or clear it:** Edit Finder metadata on one of two scratch segments after discovery and before preparing the export. Require the resulting companion to contain verified current metadata or a clear refusal. Compare PDF source hashes and check a good unchanged export.
- **Status:** `fixed` (2026-12-09, `W50.rc2-reader-s156-verify`). Confirmed on unpatched code: two scratch segments tagged `1965`, `Labor`, the second re-tagged `1972`, `Strikes` after discovery. The companion still gave the second segment `Labor`, 1965 and the old `finderTags`, while both source hashes matched (Claude Opus 5.5; Claude Sonnet 5.5 checked the log and source separately and confirmed it). `SegmentPDFExport.open` now reads a legacy segment's Finder tags from disk after its bytes, through a new uncached URL. It refuses if that read fails or the path no longer names the inode that was read, and refuses the selection if the fresh tags make it a Box or Folder. [Regression test](../ArchiveReader/macOS/Tests/ArchiveReaderTests/SegmentPDFExportTests.swift) (`testLegacyExportUsesFinderTagsOnDiskNotTheListedRow`). Tags edited while the export sheet is open, after preparation, are S-238.

### S-157 · Combined Segment Export can report success at the old path of a moved folder

- **Raised:** 2026-12-06 · Reader Codex Pass 1 · S2 source suspect at `4d423aa53`.
- **Where:** `SegmentExportSheet.save` and `SegmentExportDestination.publish` / `checkParent`.
- **Suspected behaviour:** The ordinary combined-segment route passes no expected destination identity. While staging is held by descriptor, moving the chosen parent to another outside-archive location leaves both ancestor checks satisfied. The exclusive rename publishes into the moved folder, then constructs a success URL from the original path. Reviewed-copy export supplies an expected parent and checks it.
- **Would confirm or clear it:** Move or replace a scratch destination at the existing `beforePublish` seam. Require the ordinary export to refuse before publication when its chosen path changes, and verify that an unchanged destination gets exactly one PDF and companion.
- **Status:** `fixed` (2026-12-09, `W50.rc2-reader-s157-verify`). Confirmed on unpatched code: with the chosen folder moved or replaced at the `beforePublish` seam, the ordinary route published the pair into the moved folder and returned success at the old path (Claude Opus 5.5; Claude Sonnet 5.5 checked the log and source separately and confirmed it). `publish` now pins the identity of the folder it opened on every route, refuses with `destinationChanged` before the rename when the chosen path no longer names it (a path that links to the folder still matches), and names the pair's real location if the folder moves after the rename. [Regression test](../ArchiveReader/macOS/Tests/ArchiveReaderTests/SegmentPDFExportTests.swift) (`testMovedOrReplacedDestinationIsRefusedBeforePublication`).

### S-158 · Improve OCR can create its support store inside a markerless archive

- **Raised:** 2026-12-06 · Reader Codex Pass 1 · S1 source suspect at `4d423aa53`.
- **Where:** `NavigationModel.chooseImproveOCRFolder` and `ImproveOCRSupport.connect` / `resolve`, through ArchiveCore's `ImproveOCRSupportIdentity.identity` and `ImproveOCRFlagStore.checkSuitable`.
- **Suspected behaviour:** The connection never checks the chosen location against Reader's live grants. The shared suitability check identifies archives by an ancestor marker, but Reader can keep browsing a valid grant after its marker is removed. Choosing a local, writable child of that markerless archive can create `store.json` inside the archive and leave the connected store available for subsequent flag records and requests.
- **Would confirm or clear it:** Open a scratch archive, remove its root marker, and select an existing child as the Improve OCR support folder. Require refusal before any store write, with a marked archive and a valid outside support folder as controls. Repeat with an additional archive.
- **Status:** `fixed` (2026-12-09, `W50.rc2-reader-s158-verify`). Confirmed on unpatched code: with a scratch archive granted and its marker removed, connecting the archive root or a child succeeded and wrote `store.json` inside the archive, while the marked control was refused (Claude Opus 5.5; Claude Sonnet 5.5 checked the log and source separately and confirmed it). `ImproveOCRArchive` now tracks every live grant, primary and additional, with the MAIN or JPEG sibling of a tree granted alone. `ImproveOCRSupport.connect` and `resolve` refuse a folder in or under one, as spelled or resolved, before any write, so a connected folder that a later grant covers stops resolving. [Regression tests](../ArchiveReader/macOS/Tests/ArchiveReaderTests/PoorOCRFlagGuardTests.swift) (`testSupportFolderInsideAMarkerlessGrantIsRefusedBeforeAnyWrite`, `testAnAdditionalMarkerlessGrantKeepsTheSupportFolderOut`).

### S-159 · Styled autosave can corrupt a code block containing backtick fences

- **Raised:** 2026-12-06 · Notes Store Codex Pass 1 · S1 source suspect at `4a1e40a63`.
- **Where:** `MarkdownBridge.serializeParagraph` and `serializeInlineRuns`, reached by `MarkdownEditorView.Coordinator.writeBack`.
- **Suspected behaviour:** A valid four-backtick or tilde fence can hold a literal three-backtick line. The styled bridge keeps that line as code text but writes every code block with a three-backtick fence. A styled edit anywhere in the body serializes the whole document. On the next read, the literal line closes the block early and the generated closing fence can absorb following prose. Another styled save can remove the literal fence lines from the saved text altogether.
- **Would confirm or clear it:** Open a scratch note with a tilde-fenced code sample containing a literal three-backtick line and prose after the block. Edit the prose in styled mode, flush, and reopen twice. Require the literal code and separate prose to survive both cycles. Use a simple fenced block as a control.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s159-verify`). On unpatched `161fdc33f`, the [scratch save regression](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/MarkdownBridgeTests.swift) lost literal backtick lines and reopened the following prose as code. The serializer now uses a fence longer than any run of its marker in the code and uses tildes when the language hint contains a backtick. Two successive styled edits, saves and reopens preserve the code, its language hint and the separate prose.

### S-160 · A Notes folder write can erase another Mac's folder changes

- **Raised:** 2026-12-06 · Notes Store Codex Pass 1 · S1 source suspect at `4a1e40a63`.
- **Where:** `OrganizationStore.loadGraph`, `beginMirrorMutation` and `MirrorSnapshot.write`, through `OrganizationFile.Lease.publishApp`.
- **Suspected behaviour:** The write fence compares the external-agent generation. Ordinary Notes saves from another Mac keep that generation unchanged or absent. If a synced mirror lands after this Mac loaded its graph, the next placement write accepts the newer file bytes as the base to replace while publishing the older local graph. The launch-time mirror catch-up can overwrite the same outside changes without a local edit when it opens a populated local database.
- **Would confirm or clear it:** Give two scratch `OrganizationStore` instances separate index databases and one library mirror. Save a placement through the second instance and then make an unrelated change through the first without reloading it. Also reopen the first database after an outside change. Require the outside placement to survive or trigger an actionable conflict.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s160-verify`). Two scratch indexes reproduced the loss before a local placement and at launch on `193603c33`. Codex (GPT-6) reproduced it and a separate Codex (GPT-6.2 Astra) session confirmed both failures. Notes now binds publication to the adopted mirror revision, adopts outside changes on a clean launch or reload, and reports a conflict if sync arrives while a local change is queued. [Regression tests](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/OrganizationMirrorSyncTests.swift).

### S-161 · Overlapping folder commands can remove the last placement without confirmation

- **Raised:** 2026-12-06 · Notes Store Codex Pass 1 · S1 source suspect at `4a1e40a63`.
- **Where:** `OrganizationStore.addMembership` and `removeMembership`, and `NotesIndex.insertMembership`.
- **Suspected behaviour:** Two requests for the same placement can both pass the in-memory existence check before either publishes. SQLite's unique pair and `INSERT OR IGNORE` keep one row, but both callers append a membership to memory. `removeMembership` counts those copies as two placements, then removes both entries and the only database row without the last-placement confirmation. Two overlapping removals from distinct folders can also both pass the count check before either deletion publishes.
- **Would confirm or clear it:** Use `membershipWriteAfterIndexHookForTesting` to overlap two adds of the same scratch placement. Check memory, SQLite and the mirror, then remove the placement through the ordinary command and require the last-placement confirmation. Also overlap removals from a note's two distinct folders.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s161-verify`). On `22ab5df47`, overlapping adds duplicated a placement in memory and the mirror while SQLite held one row. Overlapping removals also both reported success and left zero placements. Codex (GPT-6) reproduced both failures and a separate Codex (GPT-6.2 Astra) session confirmed the evidence. Placement commands now share the folder-graph lock through the SQLite commit and memory update. Both [regressions](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/OrganizationStoreTests.swift) require a confirmation result for the last placement and check agreement between memory, SQLite and the flushed mirror.

### S-162 · An unreadable note can disappear from search while indexing reports success

- **Raised:** 2026-12-06 · Notes Store Codex Pass 1 · S2 source suspect at `4a1e40a63`.
- **Where:** `NotesIndexer.extractRow`, `launch` and `finish`, surfaced through `NotesModel.buildIndexFromDisk`.
- **Suspected behaviour:** The disk walk admits an item whose Markdown can be located and statted. If reading, UTF-8 decoding or front-matter decoding then fails, extraction returns nil. The driver counts the item as finished and only counts failed SQLite batches toward `.incomplete`. A new note is silently missing from the list and search, or a previously indexed note can return stale text without a degradation warning.
- **Would confirm or clear it:** Reload a scratch library containing a good note and a discoverable `.md` that fails decoding. Repeat with an existing indexed note made temporarily unreadable. Require an incomplete-search warning and verify that repaired files appear with current search text on a subsequent reload.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s162-verify`). On `07ee888b2`, a discoverable note with invalid UTF-8 was missing from search and an unreadable note still matched its old text. The index reported no failure. Codex reproduced both results and a separate Codex (GPT-6.2 Astra) session checked the baseline code and test output. The indexer now counts failed extractions in the incomplete-search warning. The [scratch regression](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/NotesIndexerExtractionTests.swift) verifies that readable notes stay searchable and a reload after repair clears the warning and returns the current text.

### S-163 · A delayed index write can put a trashed note back in search

- **Raised:** 2026-12-06 · Notes Store Codex Pass 1 · S2 source suspect at `4a1e40a63`.
- **Where:** `NotesIndexer.launch`, `NotesModel.saveEditorBody`, `NotesModel.trashItems`, and `NotesIndex.upsertRow` / `deleteItems`.
- **Suspected behaviour:** A reload batch can hold an extracted row while a confirmed delete moves the note to Trash and removes the row. A checked editor save can likewise hold an earlier transaction while filing a recovered draft. Neither delayed upsert consults the deletion, and the mtime guard has no existing row to compare after deletion. On reload, a note present in the first disk walk is excluded from pruning even if it is missing in the second. The stale row can reappear in search and All Notes while the only file is in Trash.
- **Would confirm or clear it:** Pause a reload after extracting a changed scratch note and before submitting its row. Trash it through the app model, release the batch, and require the note to remain absent from the live list and FTS until Put Back. Repeat with a delayed editor projection and verify a real Put Back is searchable.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s163-verify`). On `543563a23`, a captured row without a file reference repopulated All Notes and full-text search while its scratch note was in Trash. File-backed scan and editor rows stayed out while the file was away, then were accepted after Put Back returned the same file to its original path. The index now rejects projections captured before deletion even after that move back. The [SwiftPM regression](../packages/ArchiveNotesCore/Tests/ArchiveNotesCoreTests/NotesIndexTrashTests.swift) checks both lists and search, and verifies that a fresh Put Back projection restores both.

### S-164 · A stalled folder mirror can hang Quit after editor saves finish

- **Raised:** 2026-12-06 · Notes Store Codex Pass 1 · S2 source suspect at `4a1e40a63`.
- **Where:** `NotesModel.observeMirrorRecoveryTriggers`, `OrganizationStore.flushMirrorSynchronously`, and `TerminateFlushCoordinator`.
- **Suspected behaviour:** The editor timeout bounds the reply to `applicationShouldTerminate`. After that reply, `willTerminate` synchronously waits on the serial mirror queue and can perform a fresh guarded replacement there. A stalled write or filesystem sync keeps the main thread inside `mirrorQueue.sync` after the timeout has already finished. Quit and Restart and Switch never reach their recovery prompt for this work.
- **Would confirm or clear it:** Hold the mirror queue at the existing test seam during an ordinary quit with a pending folder change. Allow the editor flush to finish and require the quit flow to reach a bounded outcome while keeping the committed graph recoverable on relaunch.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s164-verify`). On `543563a23`, the scratch editor coordinator approved Quit, then the termination drain took 3.155 seconds and returned only after the queue-release watchdog fired. Codex reproduced it and a separate Codex (GPT-6.2 Astra) session confirmed the evidence. Notes now drains before replying to AppKit and cancels Quit after five seconds if the folder work is still running. Scratch tests hold both mirror publication and pending-marker cleanup, verify the committed index and recovery marker, and reopen the library after the drain. [Regression tests](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/OrganizationMirrorTerminationTests.swift).

### S-165 · New Library can create a package outside the checked location

- **Raised:** 2026-12-06 · Notes Store Codex Pass 1 · S1 source suspect at `4a1e40a63`.
- **Where:** `StoreFolderChooser.createNewLibrary` / `placeCheck` and `RootFolderStore.openFirstLibrary` / `resolveSaved`.
- **Suspected behaviour:** New Library checks the proposed parent before its archive question or switch confirmation. After the confirmation it creates the package through the original path with no parent identity check. If the chosen parent moves into a protected archive and its old path now resolves there, creation can write an empty package into that archive. The first-open or next-launch recheck happens after directory creation.
- **Would confirm or clear it:** Use the New Library confirmation seam to redirect an outside scratch parent into a marked or granted scratch archive before confirming. Require refusal before any package is created in the archive and verify ordinary creation still works.
- **Status:** `fixed` (2026-12-09, `W50.rc2-notes-s165-verify`). Confirmed on unpatched code: a chosen folder moved during the switch confirmation, its old path linked into a marked archive, got the empty package inside the archive and was remembered as the next library. Claude Sonnet 5.5 checked the log separately and confirmed it. New Library… now pins the checked parent (canonical path and dev/inode) and rechecks it and the archive containment just before and just after making the package, refusing with nothing left behind if either changed. [Regression test](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/StoreFolderChooserTests.swift).

### S-166 · Notes export can write through a destination that changed after approval

- **Raised:** 2026-12-06 · Notes Store Codex Pass 1 · S1 source suspect at `4a1e40a63`.
- **Where:** `NoteExportWriter.export`, `writeMarkdown` and `writeNew`, after `NoteExportDestination.refusal`.
- **Suspected behaviour:** Export checks the resolved folder once and later writes through the original path. PDF rendering, batch exports and Markdown bundles can separate the check from later writes. If the destination path now resolves into a protected archive or library, exclusive file creation still publishes into that location. It only guards against overwriting an existing name.
- **Would confirm or clear it:** Pause a scratch export after destination validation, redirect the chosen path into a marked or granted scratch root, and continue. Require refusal before creating any output there. Check the flat-file and Markdown bundle paths with a stable outside location as a control.
- **Status:** `fixed` (2026-12-09, `W50.rc2-notes-s166-verify`). Confirmed on unpatched code: a chosen folder moved after the check, its path linked into a marked or granted archive, received flat and Markdown-bundle exports inside the archive. Claude Sonnet 5.5 checked the log separately and confirmed it. Export now holds the checked folder open, makes every file and folder relative to it, and before and after each one requires the chosen path to still name that folder and its real location to be outside the library and every archive. [Regression tests](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/NoteExportTests.swift).

### S-167 · Reload Library can silently hide folders in a parent cycle

- **Raised:** 2026-12-06 · Notes Store Codex Pass 1 · S2 source suspect at `4a1e40a63`.
- **Where:** `OrganizationStore.reloadFromMirrorIfChanged` / `loadGraph` and `NotesFolderNode.buildNormalForest`.
- **Suspected behaviour:** Mirror adoption filters memberships to known folder IDs but accepts a pair of normal folders that each name the other as parent. The tree builder starts at root folders only, so the whole component is unreachable even with its visited set. Reload reports adoption while the folders and their placements are unavailable in the sidebar, and a later launch can keep the same graph from SQLite.
- **Would confirm or clear it:** Load or reload a scratch mirror with two cyclic folders, a note filed in one of them, and an unaffected root folder. Require an explicit refusal or a recoverable presentation of the affected folders and verify that the unaffected folder stays usable.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s167-verify`). On `07ee888b2`, the scratch mirror loaded at launch and through Reload Library, but neither cyclic folder appeared in the sidebar. Notes now lifts one folder per cycle to the top level, keeping the note placements and the rest of the hierarchy. The [SwiftPM regression](../packages/ArchiveNotesCore/Tests/ArchiveNotesCoreTests/OrganizationMirrorCycleTests.swift) also exercises a self-parent and a child of the cycle. The [folder-store regression](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/OrganizationFolderCycleTests.swift) covers the sidebar, read-only fallback, and recovery from an older SQLite cache.

### S-168 · A body save can overwrite an outside edit made after its conflict check

- **Raised:** 2026-12-06 · Notes Store Codex Pass 1 · S1 source suspect at `4a1e40a63`.
- **Where:** `NotesModel.saveEditorBody` and `NoteStore.saveBody` / `withEntry` / `saveEntry`.
- **Suspected behaviour:** The checked save compares the editor baseline against one disk read. On the matching path, `withEntry` reads again and replaces that newer body's text without repeating the check. `NSFileCoordinator` covers participating writers, so an ordinary outside editor that replaces the Markdown without coordinating can land a change between the reads. The app can then erase that body and report a normal save with no recovered copy. The same replacement path never compares the file's bytes at publication.
- **Would confirm or clear it:** Pause a checked save of a scratch note just after the matching-baseline decision. Atomically replace the same Markdown from a writer that uses no file coordination, then resume. Require both bodies to survive or a recoverable refusal. Include a metadata-only outside edit as a control.
- **Status:** `fixed` (2026-12-09, `W50.rc2-notes-s168-verify`). On unpatched `84363ba22`, the [SwiftPM reproduction](../packages/ArchiveNotesCore/Tests/ArchiveNotesCoreTests/BodySaveLateReplacementTests.swift) paused the save after its baseline matched and replaced the Markdown without coordination: the outside body was erased with no recovered copy, and the metadata-only control was reverted too (confirmed by Claude Sonnet 5.5). The save now publishes only over the bytes it checked, compares the file it replaced after the swap, and puts a late outside version back before checking again, so a changed body is kept beside a recovered draft and a metadata change is merged.

### S-169 · Put Back can report success while the restored note is unfindable

- **Raised:** 2026-12-06 · Notes Store Codex Pass 1 · S2 source suspect at `4a1e40a63`.
- **Where:** `NotesModel.putBack` and `reloadItems`, with `NotesNavigationModel.registerUndoOfDelete` consuming the restored IDs.
- **Suspected behaviour:** Put Back moves the note out of Trash and includes its ID in `restored` before adding the index row. If the open SQLite database refuses that one upsert, the model logs the error and reloads the visible list from the same index. The note disappears from Trash without showing under All Notes, even if its placements were restored. Undo treats the returned ID as a success and registers Redo.
- **Would confirm or clear it:** Inject a failure limited to one restored note's row upsert, keeping the index open and membership writes usable. Put Back or Undo the scratch deletion. Require the restored note to be discoverable or the partial restore to report an actionable cache failure, with a clean retry as a control.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s169-verify`). On unpatched `4e7571df0`, the [SwiftPM reproduction](../packages/ArchiveNotesCore/Tests/ArchiveNotesCoreTests/NotesIndexTrashTests.swift) left the restored scratch note missing from All Notes and keyword search while its Markdown and folder placement were intact. Put Back and Undo now report the incomplete index update and direct the user to File ▸ Reload Library. With the refusal removed, reindexing from disk returned the note to both views. The [app regression](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/NotesTrashTests.swift) covers both entry points and the File menu recovery path.

### S-170 · A saved archive grant can preview a PDF from a different archive

- **Raised:** 2026-12-06 · Notes UI and Integrations Codex Pass 1 · S2 source suspect at `0b1bc4bb3`.
- **Where:** `ReaderRootStore.root(for:)` / `knownRoot(for:)`, `ReaderLinkResolver.resolveExact`, `SourceBlockThumbnailRenderer.png`, and `SourceArchiveInfo.zoteroSources`.
- **Suspected behaviour:** After a successful grant, these paths use the cached folder URL without rereading its identity. If the original archive moves and a different marked archive takes its former path, the containment check still succeeds for PDFs inside the replacement. A matching relative path can show the other archive's PDF or thumbnail, and Notes can gather its facts for Zotero under the original link. `RoundupYearSuggestion` and `CollectionRecordLookup` already require the marker to match.
- **Would confirm or clear it:** Grant a marked scratch archive and keep Notes running while a differently marked scratch archive replaces it. With a matching PDF path, require preview, thumbnail and source export to refuse the replacement. Test the original location before the move and an explicit re-grant of the original archive after it moves.
- **Status:** `fixed` (2026-12-09, `W50.rc2-notes-s170-verify`). On unpatched `06dfa40eb`, the [app reproduction](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/ArchiveIdentityMismatchTests.swift) moved a granted scratch archive and put a differently marked one at its path: preview, thumbnail, location line and Zotero sources all read the replacement's PDF under the original link (confirmed by Claude Sonnet 5.5). Each of those reads now checks the folder's marker inside its scope and asks for the archive instead; the grant stays for a re-grant, and a folder simply gone still reports an incomplete search.

### S-171 · Opening a note during list recompute can lose the linked selection

- **Raised:** 2026-12-06 · Notes UI and Integrations Codex Pass 1 · S2 source suspect at `0b1bc4bb3`.
- **Where:** `NoteEditorPane.handleOpen`, `NotesNavigationModel.visitOpenRequest`, `revealForOpen` and `applyRecompute`.
- **Suspected behaviour:** At 2,000 items and above, changing a filter can leave the previous rows visible while the new result is computed. `revealForOpen` checks that previous list to decide whether to clear the window's filters. A link to a note visible only in the old list is selected and its open request consumed. The pending result then excludes the note, clears the selection and drops the passage request.
- **Would confirm or clear it:** Hold a corpus-sized list recompute for a filter that excludes the target while the old rows are still published. Open the target through a scratch related-note or passage link, then finish the recompute. Require the selection and intended passage to survive. Check a target that already matches the new filter as a control.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s171-verify`). On `8b4fdc26d`, the [scratch regression](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/NotesNavigationModelTests.swift) lost the linked note and passage when an excluding Quality or kind filter published. It also cleared a matching Quality filter when the old rows hid the target. Opening a link now checks the current list inputs, keeps matching filters, and resets exclusions so the selected note and passage survive publication.

### S-172 · An out of range archive page value can crash Notes preview

- **Raised:** 2026-12-06 · Notes UI and Integrations Codex Pass 1 · S2 source suspect at `0b1bc4bb3`.
- **Where:** `SourceBlockPaster.scanURLs` / `entriesFromPayload`, `ReaderPreviewPopover.showPDF`, and `NotesPDFPaneController.clampedPageIndex`.
- **Suspected behaviour:** The durable-link parser accepts a signed integer and the paste routes accept it as provenance. Preview subtracts one before clamping. At the minimum representable integer that subtraction traps on a readable PDF with pages. The earlier source-only Reader note creation path already requires positive page values.
- **Would confirm or clear it:** Drive the normal Notes preview page conversion with an out-of-range boundary value and a scratch PDF, and require safe validation before subtraction. Keep document links and valid first and last pages as controls.
- **Status:** `fixed` (2026-12-10, `W50.rc2-notes-s172-verify`). On unpatched `fcd957d93`, the [preview regression](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/SourceBlockViewTests.swift) opened a four-page scratch PDF through the preview's own open and trapped (`SIGTRAP`, arithmetic overflow) in `clampedPageIndex` at `Int.min`. Claude Sonnet 5.5 confirmed it separately from the crash report and a standalone compile of the unpatched body. Since `S-203`, `DurableLink` rejects pages below 1, so a link cannot reach the preview with that value; the function itself now treats a page below 1 as the first page before subtracting. Valid first and last pages, `Int.max` and document links keep their pages.

### S-173 · A dismissed PDF preview can reopen after background work

- **Raised:** 2026-12-06 · Notes UI and Integrations Codex Pass 1 · S2 source suspect at `0b1bc4bb3`.
- **Where:** `ReaderPreviewPopover.showSearching`, `dismiss`, `grantAction` and `downloadAction`.
- **Suspected behaviour:** The searching popover is transient and has no close delegate. AppKit can close it on an outside click while the task keeps running. Completion checks task cancellation and the source view's attachment to a window, so it still presents a result when that same chip remains visible. The task stays live and the resolver holds its scope after the user has dismissed the preview.
- **Would confirm or clear it:** Hold a scratch basename search after showing its popover, dismiss it by clicking elsewhere while the chip stays mounted, then release the work. Require no result popover and a balanced scope. Check that choosing an archive through the preview still presents the result when the picker returns.
- **Status:** `fixed` (2026-12-10, `W50.rc2-notes-s173-verify`). On unpatched `c3667b12d` plus test-only seams, the [dismissal regression](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/ReaderPreviewPopoverDismissTests.swift) held a scratch basename search, closed its transient popover the way an outside click does (`NSPopover.didCloseNotification`) with the chip still mounted, and released the search: a result popover opened and the archive's scope stayed held. Claude Sonnet 5.5 confirmed it separately from the source. The preview now watches each popover it shows; when AppKit closes it, the work is cancelled and the scope given back. The folder picker's own close is exempt until a folder is chosen, so the picker's answer still appears, and the spinner is put back for the walk after the pick. A chip that goes away mid-search also gives back its scope.

### S-174 · An invalid Zotero host can crash Notes before sending a request

- **Raised:** 2026-12-06 · Notes UI and Integrations Codex Pass 1 · S2 source suspect at `0b1bc4bb3`.
- **Where:** `NotesSettingsView` Host field, `ZoteroSettings.init(reading:)` and `ZoteroClient.baseURL` / `request`.
- **Suspected behaviour:** The Host field persists arbitrary text, and settings trim it and substitute the default only when blank. `baseURL` places it in URLComponents' host field and force-unwraps the assembled URL. A malformed host that cannot form a URL reaches that unwrap from the automatic availability probe or a fetch. The persisted value can trigger the same failure again after relaunch.
- **Would confirm or clear it:** Use isolated defaults and a stub transport to exercise the production probe or a citation command with a malformed host. Require an actionable configuration error and zero transport requests. Check ordinary allowed host and port values still reach the transport.
- **Status:** `fixed` (2026-12-10, `W50.rc2-notes-s174-verify`). On unpatched `530e57cda`, the [invalid-host regression](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/ZoteroInvalidHostTests.swift) read the host “bad host” from a throwaway defaults domain, built the client from those settings with a stub transport and ran the automatic availability probe: the test host died at `ZoteroClient.swift:560` (“Unexpectedly found nil”). Claude Sonnet 5.5 confirmed it separately from the source and its own URL-building script (`::1`, `localhost:23119`, a slash, `%`, `#`, `?` or `@` also fail). The address builder now throws `invalidAddress` instead: the probe reports Zotero unavailable and every fetch says the Settings host is not a valid address, with nothing sent. Valid hosts and ports form the same requests as before.

### S-175 · Rich archive paste can save contradictory page provenance

- **Raised:** 2026-12-06 · Notes UI and Integrations Codex Pass 1 · S2 source suspect at `0b1bc4bb3`.
- **Where:** `SourceBlockPaster.entriesFromPayload`, `MarkdownEditorView.Coordinator.insertSourceBlocks`, and `ReaderPreviewPopover.show`.
- **Suspected behaviour:** The rich codec checks the durable URL but ignores its decoded page. It uses the independent JSON `page` for block kind, persisted page and thumbnail association. Preview uses the URL's page. A structurally valid payload whose two page fields disagree can persist a page chip and thumbnail referring to a different page from the one opened. The text codec derives the page from the URL.
- **Would confirm or clear it:** Use an isolated pasteboard with a rich archive entry whose page disagrees with its URL, then paste and reopen the scratch note. Require one consistent source page or refusal with safe fallback. Cover a document link and an agreeing page link with its thumbnail.
- **Status:** `fixed` (2026-12-10, `W50.rc2-notes-s175-verify`). On unpatched `25f4a8e45`, the [page-provenance regressions](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/SourceBlockPasterTests.swift) pasted a rich entry with JSON page 40 on a page-2 link: it kept page 40 and its thumbnail, and the saved block header read `page: 40` beside the page-2 link that Preview opens; a document link with a JSON page became a page block. Claude Sonnet 5.5 confirmed it separately from the source. A rich entry whose page disagrees with its link now takes the plain-text form (page and display from the link, no payload thumbnail, so the link's own page is rendered); agreeing page and document entries keep their rich display and thumbnail.

### S-176 · A table drag can remove a placement from the wrong folder

- **Raised:** 2026-12-06 · Notes UI and Integrations Codex Pass 1 · S1 source suspect at `0b1bc4bb3`.
- **Where:** `NotesTableDataSource.tableView(_:pasteboardWriterForRow:)`, `NotesFolderRowDropTarget` / `NotesFolderDropDelegate.performDrop`, and `NotesNavigationModel.move`.
- **Suspected behaviour:** The table drag carries item IDs from its displayed snapshot. The destination reads the shared current folder only when the drop happens. If that folder changes while the old rows are still visible during corpus-scale recompute, or during the drag, an item filed in both folders can lose its placement in the second folder while the first placement remains. The move transaction faithfully removes the folder it was told to remove.
- **Would confirm or clear it:** File one scratch note in A and B, capture a drag from A and change the shared scope to B before dropping on C. Require either A to move to C with B preserved, or an explicit stale-drag refusal. Repeat during a held list recompute and check an ordinary same-scope move and Option-copy.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s176-verify`). The [scratch regression](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/NotesNavigationModelTests.swift) reproduced the loss of B in memory and SQLite on baseline `10e426361`, both after a drag started in A and while a scope change left A's rows visible. An All Notes drag also lost B. The drag payload now carries the source folder of the displayed snapshot, so the drop moves A to C and preserves B. Option-copy and All Notes add C and preserve both placements.

### S-177 · The note context menu can stall for a corpus sized selection

- **Raised:** 2026-12-06 · Notes UI and Integrations Codex Pass 1 · S2 source suspect at `0b1bc4bb3`.
- **Where:** `NotesItemContextMenu.make`, specifically `summaries` and `deletable`.
- **Suspected behaviour:** The main-actor menu builder filters `orderedIDs` by scanning `summaries` for each ID. Right-clicking after Select All in a 100,000-note list can perform about five billion ID comparisons before the menu opens. `NotesTableView` enables multi-selection and passes the full selection when the clicked row is already selected.
- **Would confirm or clear it:** Exercise the production menu builder with 100,000 synthetic summaries and the same selected IDs. Establish a bounded construction cost and verify the delete command still uses the full set in the expected order. Use a small selection as a control.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s177-verify`). On baseline `826acb75f`, the [menu regression](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/NotesItemContextMenuTests.swift) failed its two-second limit after 833.49 seconds for 100,000 synthetic notes. A main-thread sample and independent GPT-6.1 Sol review confirmed the repeated membership scan. The menu now builds a set of eligible IDs and filters them in list order. Two fixed Debug runs took 172–225 ms and staged all 100,000 IDs in order. Small selections still excluded missing and unselected IDs.

### S-178 · Zotero auto fill can overwrite an edit made after confirmation was prepared

- **Raised:** 2026-12-06 · Notes UI and Integrations Codex Pass 1 · S1 source suspect at `0b1bc4bb3`.
- **Where:** `NoteZoteroInspector.autoFillFromZotero`, `ZoteroAutoFillModel.resolvedItem` / `confirm`, and `NotesModel.applyZoteroAutoFill`.
- **Suspected behaviour:** The confirmation describes changes against the item read before Zotero responds. Apply merges into the latest item, but selected title and date assignments do not compare the latest fields with that baseline. If a selected field changes before Apply, including while a previously empty field is preselected, the newer value is silently overwritten. The citation branch already compares its prior value and timestamp.
- **Would confirm or clear it:** Prepare auto-fill for a scratch note with an empty title or date. Save a new value for a selected field through the ordinary model before applying, then confirm. Require the newer value to survive or an explicit fresh confirmation. Check intended replacements and concurrent edits to unselected fields.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s178-verify`). The [scratch regression](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/NoteZoteroAttachmentTests.swift) reproduced both overwrites on unpatched `b27a18852` after ordinary title and date saves. Apply now checks the selected fields inside the note's save transaction and asks the user to review fresh values if a selected field changed. The SwiftPM run verified that the rejected Apply leaves the saved note intact, and that deselecting the changed field lets the other selection and citation update apply while preserving the newer edit.

### S-179 · Equivalent Zotero links can disable auto fill as ambiguous

- **Raised:** 2026-12-06 · Notes UI and Integrations Codex Pass 1 · S2 source suspect at `0b1bc4bb3`.
- **Where:** `ZoteroAutoFillReferenceResolver.resolve(in:)`, `ZoteroSelectLink.parse`, and the auto-fill transaction's target matching.
- **Suspected behaviour:** The block resolver parses each source link into a canonical Zotero reference but keys its candidate map by the raw string. The front-matter path also keys by its stored string. A note that names the same item in the canonical form and a supported alternate form can therefore report several references and disable auto-fill. Candidate identity also drives which stored blocks get their citation refreshed.
- **Would confirm or clear it:** Open a scratch note with a canonical reference and another supported spelling of the same item. Require one auto-fill source and updated citation at both locations on Apply. Keep two different items, including equal keys in different libraries, ambiguous.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s179-verify`). The [scratch note regression](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/NoteZoteroAttachmentTests.swift) returned `.ambiguous` on unpatched `3ca1aa78c` for both personal and group libraries. Auto-fill now uses the Zotero library and item key to resolve and refresh matching references. The focused SwiftPM run verified citation updates in the saved note metadata and source blocks for both spellings, plus ambiguity when the same key occurs in another library.

### S-180 · Open Note from Shortcuts can report success without opening a note

- **Raised:** 2026-12-06 · Notes UI and Integrations Codex Pass 1 · S2 source suspect at `0b1bc4bb3`.
- **Where:** `OpenNoteByLinkIntent.perform`, `NotesShortcutBridge.router`, and `NotesDeepLinkRouter.handle`.
- **Suspected behaviour:** The intent accepts any parseable URL with the Notes scheme prefix and calls an optional router. It then returns “Opened note” even if the URL is rejected by the router or the router has not been installed yet. Shortcut automation receives success when no open request was accepted.
- **Would confirm or clear it:** Invoke the intent with an invalid note destination and with a valid scratch link before the bridge is ready. Require a truthful refusal or a queued request confirmed by the app. Then exercise a valid UUID and a full link with a ready router.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s180-verify`). On `97bdf05c9`, [the intent regression](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/OpenNoteByLinkIntentTests.swift) got a successful return for four invalid note destinations and for a valid scratch link with no connected router. A separate GPT-6.1 Sol review confirmed both baseline failures. The shortcut now reports an error for invalid destinations or an unavailable router and acknowledges the request after handing it to the router. Focused SwiftPM tests verified trimmed UUIDs and full links, including block targets, and one-time forwarding after the index is ready.

### S-181 · Live Capture can permanently delete an original when Trash refuses it

- **Raised** 2026-12-06 · Processor and VisionOCRKit Codex Pass 1 · S1 source suspect at `a6ad6af2f`.
- **Where** `CaptureSession.trashOrRemove`, `removePhoto`, `finishPreparedClear` and `clearFiled`, plus the Captured pane’s page removal and Clear actions.
- **Suspected behaviour** When macOS refuses a Trash move, the helper attempts permanent deletion. The callers discard the result and remove the photo from the session roster. Remove Photo or Clear can therefore destroy the only Mac original after the phone has discarded its copy. Finish can also erase the recoverable original after filing a derivative PDF. The Clear dialog explicitly promises recoverable Trash.
- **Would confirm or clear it** On unpatched code, inject a Trash refusal where unlink would succeed and use the real Remove Photo, Clear and verified Finish cleanup paths on scratch copies. Require the original to remain recoverable and the failure to be visible. Include a normal successful Trash move.
- **Status** `fixed` · `W50.rc2-proc-s181-verify` (`a3a403d0d`) keeps the original and its roster entry when Trash refuses. The health gate follow-up preserves the configured Backup Folder path on relaunch. The scratch launch regression covers refusal, relaunch and a successful retry, plus the filed ledger after Finish.

### S-182 · Retrying a capture can remove the previously saved JPEG

- **Raised** 2026-12-06 · Processor and VisionOCRKit Codex Pass 1 · S2 source suspect at `a6ad6af2f`.
- **Where** `CaptureSession.ingest` and `latestUnprocessedSession`.
- **Suspected behaviour** An ordinary retry of a photo still in the active capture roster writes a temporary JPEG, removes the previous final JPEG, then moves the temporary file into its place. If the move fails, the catch removes the temporary file as well. A crash between unlink and move can also leave the manifest pointing at a missing final file. Recovery skips that entry and does not adopt a `.part` file. The separate replay guard for completed Process Files handoffs does not cover the active roster.
- **Would confirm or clear it** Ingest a scratch JPEG successfully, replay identical bytes under the same key, then fail or interrupt publication after the replacement is prepared. Verify the first acknowledged JPEG and its roster entry survive restart. Check that a clean retry still records one page.
- **Status** `fixed` (2026-12-10, `W50.rc2-proc-s182-verify`). Confirmed on unpatched code by the recovery driver's `runIngestReplayPublicationTests`: after a successful ingest, a byte-identical replay (and a changed-bytes retake) whose publication failed left no JPEG on disk, and a relaunched session's roster dropped the page. `ingest` now publishes with `rename(2)` over the earlier file instead of unlinking it first, so a failure or crash keeps the acknowledged bytes and their roster entry until the new copy is in place.

### S-183 · Relay retry can acknowledge a reclassification before all prior groups are retired

- **Raised** 2026-12-06 · Processor and VisionOCRKit Codex Pass 1 · S2 source suspect at `a6ad6af2f`.
- **Where** `FileRelayReceiver.scanOnce` and `persistProcessed`, and `CaptureSession.removePhotoIfSafe`.
- **Suspected behaviour** The receiver saves the new photo’s processed entry before saving the prior-group tombstones. If the second write fails, the error branch removes only the tentative tombstones from memory. A crash after the first write also leaves a valid processed record with no tombstones. On retry the unchanged-fingerprint shortcut acknowledges the new group and skips the `replaces` chain. An older relay object can then be imported back into the old group and filed as a duplicate. The existing reclassification test exercises successful writes.
- **Would confirm or clear it** On a scratch relay, interrupt after saving the new processed entry or fail the tombstone save before it replaces that entry on disk. Replay the same new sidecar, then deliver a delayed prior-group object. Require the full chain to be durably recorded before receipt and cleanup, and require the older object to stay out of the capture roster.
- **Status** `fixed` (2026-12-10, `W50.rc2-proc-s183-verify`). Confirmed on unpatched code by `FileRelayTestDriver` case 6b: with the tombstone save failing, the relaunched retry acknowledged the new group through the unchanged-fingerprint shortcut and a delayed old-group object and a changed copy of the old object were both imported again (seq 7 in three groups). `scanOnce` now saves the new entry and every chain tombstone in one write (a failure restores the earlier values), retires the old roster copies only after that save, and writes the receipt only once every old copy's removal is saved: `removePhotoIfSafe` now reports an unsaved roster (a refused Trash move keeps the copy with its status message, as Remove Photo does, and does not hold the phone), and the shortcut retries the retirement. `persistProcessed` replaces the saved set with `rename(2)`. Cases 6c and 6d cover a stop after the save and a failed roster save. The LAN sibling is [S-250](#s-250--a-lan-reclassification-is-acknowledged-even-when-the-old-copy-was-not-retired).

### S-184 · Local Agent can wait indefinitely while sending a prompt

- **Raised** 2026-12-06 · Processor and VisionOCRKit Codex Pass 1 · S2 source suspect at `a6ad6af2f`.
- **Where** `LocalAgentClient.runProcess` and `runAsync`, reached from Local Agent OCR and text requests.
- **Suspected behaviour** The synchronous stdin write runs before the timed wait. A CLI that hangs before reading stdin can fill the pipe with a long custom OCR prompt or text request. The timeout then never starts, so the page and a run waiting to finish its current pages can stay busy indefinitely. Concurrent stdout and stderr drains address a different pipe.
- **Would confirm or clear it** Run the production process wrapper with a local stub that holds stdin open without reading, a prompt larger than pipe capacity and a small timeout. Use a separate test watchdog to reap the fixture. Require a bounded timeout or Cancel and check that a stub that consumes the whole prompt still succeeds.
- **Status** `fixed` (2026-12-10, `W50.rc2-proc-s184-verify`). Confirmed on unpatched code by a new `scripts/test-segmentation-plan.sh` check: a `/bin/sh` stub that `exec`s `sleep` (holding stdin open, never reading) with a 2 MB prompt and a 2 s timeout did not time out; `runProcess` stayed in the stdin write until the test's 15 s watchdog killed the stub (`timedOut` false, exit 9, 16 s). `runProcess` now writes and closes stdin on its own queue inside the drain group, so the timed wait starts at launch; the timeout or a Cancel stops the child and the blocked write then fails with EPIPE (no SIGPIPE). The patched run times out in about 2 s, and a CLI that reads the whole prompt (`wc -c`) still succeeds. A CLI whose grandchild keeps stdin open past the kill now costs one leaked writer thread instead of a hung call.

### S-185 · VisionOCRKit can discard an installed runtime when replacement fails

- **Raised** 2026-12-06 · Processor and VisionOCRKit Codex Pass 1 · S2 source suspect at `a6ad6af2f`.
- **Where** `ModelDownloads.install`, reached by `NewspaperLayout.download`, `ScanNewspaperLayout.download` and other VisionOCRKit helper downloads.
- **Suspected behaviour** The installer moves an existing destination into its scratch folder as `replaced` before moving the validated replacement into place. If the final move throws, the unconditional deferred cleanup removes the prior copy along with the scratch folder. Separate download controllers can both decide they need the shared runtime before either installs it, so the retired copy can be a newly working runtime that the other feature already uses.
- **Would confirm or clear it** Use a tiny local download fixture with a known-good installation already at the destination. Inject failure after the old copy is moved aside, before the new install lands. Require the previous runtime to remain usable or be restored, and check a clean install and a successful replacement.
- **Status** `fixed` (2026-12-12, `W50.rc2-proc-s185-verify`). Confirmed on unpatched code by a new check in `packages/VisionOCRKit/Tests/main.swift` (section `is-downloads`, search `S-185`): with a working scratch runtime installed, a replacement whose final move was made to fail (a `place` seam on `ModelDownloads.install`) left no runtime at all, since the staging cleanup removed the copy moved aside. `install` now moves the old copy aside as `replaced-<name>` and puts it back when the final move fails and nothing took its place; a copy another download placed meanwhile is kept. `sweep` restores an aside copy left by a quit between the two moves, unless one is already in place. Checks: failed replacement keeps the runtime (fails unpatched), raced copy kept (control), successful replacement installs the new copy, sweep restore; clean installs covered by the section's existing checks.

### S-186 · Process Files can leave Stop unreachable during a modal review

- **Raised** 2026-12-06 · Processor and VisionOCRKit Codex Pass 1 · S2 source suspect at `a6ad6af2f`.
- **Where** `OCRView` sheet presenters and `.stopProcessingRequested`, `ManualTaggingSheet`, `BoxFolderConfirmSheet`, `CollectionReviewSheet` and `OCRProcessor.cancel`.
- **Suspected behaviour** The modal review sheets provide completion or Back controls and no Stop action. The parent Stop command, including ⌘., returns early whenever `SheetGuard` sees an attached sheet or the sheet as key. Manual Tagging also sets `isProcessing` false while waiting. An operator who decides to abandon the run from one of these reviews can be forced to confirm or quit the app even though `OCRProcessor.cancel` can release the waiting continuation and keep the run recoverable.
- **Would confirm or clear it** In a scratch off-screen run, reach Manual Tagging, Confirm Box & Folder Labels and Review Collection Names. Try Stop from each sheet, including an invalid collection name that disables Confirm. Require a clean stop or an explicit stop confirmation that releases the continuation, leaves the app open, and keeps recovery available. Check normal completion through each sheet.
- **Status** `fixed` (2026-12-11, `W50.rc2-proc-s186-verify`). Confirmed on unpatched code in the off-screen VM by `ReviewDialogsJourneyUITests/testStopFromEachReviewSheet`: in Confirm Box & Folder Labels, Review Collection Names (name emptied, Confirm and Organize disabled) and Manual Tagging, ⌘. left the review up and none had a Stop control. Each sheet now has a Stop button on ⌘. (the sheet's window takes the key before the menu) that asks "Stop this run?" and then calls `OCRProcessor.cancel()`, which releases the waiting continuation. The same test now stops the run from each review with the app open, nothing filed and Resume Run shown, then resumes each to `Done. 6 succeeded, 0 failed.` on the six saved readings.

### S-187 · Both companions can reuse an acknowledged page identity after a crash

- **Raised** 2026-12-06 · Capture companions Codex Pass 1 · S1 source suspect at `02f420767`.
- **Where** Both `CaptureViewModel.persist` paths and `SessionStore.save`, Android `seqAfterRestore`, iOS `restore`, and Mac `CaptureSession.ingest`.
- **Suspected behaviour** The stale flag starts inside the asynchronous writer. With a prior snapshot for open group G on disk, a later JPEG can be acknowledged on Wi-Fi and removed on End segment while its snapshots are still waiting for the writer. If the process dies before that writer sets the flag, the phone can restore G and its old sequence counter. The JPEG already removed from the phone cannot advance the counter through orphan recovery. The next distinct capture can reuse the acknowledged (group, sequence) and replace the only JPEG in the Mac’s active roster.
- **Would confirm or clear it** Pause both phone writers before they create the stale flag, then capture a scratch page over Wi-Fi, end the segment, and kill after phone cleanup. Relaunch and shoot distinct bytes with the Mac’s active session still open. Require both JPEGs and distinct identities. Include same-photo replay as a control.
- **Status** `fixed` (2026-12-07, `W50.rc2-comp-s187-verify`). On unpatched `7714db339`, the Android Wi-Fi regression reused `(gSaved, 1)` and replaced the original JPEG. The iOS host reproduction used the real queue and store with a simulated receiver and reproduced the same replacement. Codex GPT-6.1 independently checked the reproductions against the Mac’s active-roster ingest and reviewed the fix. Both companions now wait for a saved page identity and grouping before sending, for a saved roster before signalling End segment, and for a saved receipt and group transition before retiring the local JPEG. The regressions replay the original under its saved identity, then verify that a new shot after relaunch has its own identity and that both JPEGs survive. [Android regression](../ArchiveProcessor/ArchiveCapture/app/src/test/java/com/archiveprocessor/capture/capture/CaptureStartupStatusTest.kt) · [iOS regression](../ArchiveProcessor/ArchiveCaptureiOS/HostTests/CaptureQueueTests.swift) · [Pass 1 evidence](evidence/capture/W50.rc2-audit-companions.md).

### S-188 · Android cable recovery can strand a restored upload

- **Raised** 2026-12-06 · Capture companions Codex Pass 1 · S2 source suspect at `02f420767`.
- **Where** Android `CaptureViewModel.resumeUploads`, `startAutoRetry`, `enqueueUpload` and `CapturedItem.normalizeForRestore`.
- **Suspected behaviour** Restore leaves a persisted UPLOADING item in that state unless it needs a metadata resend. After the first cable heartbeat is acknowledged, resume starts only one photo. With an earlier FAILED page followed by a page interrupted in UPLOADING, the earlier page takes that slot. The follow-on scan only checks pending pages and resends. Periodic retry and the Retry button also skip the stranded page. The phone can keep showing a transfer and the Mac can keep waiting for a positive cable count to clear.
- **Would confirm or clear it** Extend the scratch AOA recovery fixture with an earlier FAILED page and a later UPLOADING page on disk for the same saved cable pairing. Verify both photos are acknowledged, the ended segment is sent and the final heartbeat goes to zero.
- **Status** `fixed` (2026-12-07, `W50.rc2-comp-s188-verify`). [Codex and Gemini source audit](evidence/capture/W50.rc2-audit-companions.md). The [Android regression](../ArchiveProcessor/ArchiveCapture/app/src/test/java/com/archiveprocessor/capture/capture/AoaCaptureRecoveryTest.kt) sent the first JPEG on unpatched `c56fc224f` and timed out waiting for the interrupted page. After restore put interrupted sends back in `PENDING`, the simulated accessory received both original JPEGs under their saved group and sequence IDs, then the ended segment and a zero-pending heartbeat from the same phone identity. All 108 Android unit tests passed.

### S-189 · iPhone can report a drained queue before the final segment reaches the Mac

- **Raised** 2026-12-06 · Capture companions Codex Pass 1 · S2 source suspect at `02f420767`.
- **Where** iOS `CaptureViewModel.sendStatusReport`, `trySendSegmentComplete` and upload success, `CaptureQueue.heartbeatCount`, and Mac `LiveCaptureProcessor.proceedToFinishIfReady`.
- **Suspected behaviour** The iPhone’s heartbeat reaches zero on the last photo receipt while the independent segment-complete request can still be waiting or retrying. A pending Mac Finish can then force-complete the group and surface a tag card without the phone’s date and quality. If the operator files before the retry arrives, the Mac acknowledges the late completion for an already filed group without applying those values. Android suppresses its zero while ended segments remain queued.
- **Would confirm or clear it** On a scratch Wi-Fi session, hold the last page, request Mac Finish after a positive heartbeat, and delay the End segment request after acknowledging that page. Require the original date and quality to reach the tag card before Finish can force-complete the group. Check a successful no-delay transfer and the Cloud publication path.
- **Status** `fixed` (2026-12-07, `W50.rc2-comp-s189-verify`). The Codex and Gemini source audit identified the premature zero. The host regression on baseline `82c84415b` showed that suppressing zero still let the direct hold expire while Finish waited. The iPhone now renews the hold until the Mac acknowledges End segment on Wi-Fi or cable or Drive accepts the Cloud marker. [Failing and passing host runs](evidence/capture/W50.rc2-comp-s189-verify.md).

### S-190 · Removing a queued page can strand Cloud segment tags

- **Raised** 2026-12-06 · Capture companions Codex Pass 1 · S2 source suspect at `02f420767`.
- **Where** Both companions’ `finalizeSegment`, delete and reclassification paths, the Drive segment writers, and Mac `FileRelayReceiver.scanOnce`.
- **Suspected behaviour** End segment persists a roster of sequence numbers. If the operator removes a never-received page or reclassifies it before that page reaches the old group, the group can become locally ready while its saved roster still requires that page. Drive accepts the marker and the phone retires the pending completion. The receiver defers the marker indefinitely for that missing sequence. Its explicit zero still clears the photo hold, so Finish can fall back to completing the remaining pages without the phone’s tags.
- **Would confirm or clear it** End a scratch two-page Cloud segment with tags, hold delivery of the second page, then remove it from the queue. Repeat with reclassification before the old group receives it. Require a card for the retained page with its tags and keep the intact two-page wait as a control.
- **Status** `fixed` (2026-12-07, `W50.rc2-comp-s190-verify`). On unpatched `7714db339`, both Android edits published `1,2` after relaunch. The production `FileRelayReceiver` deferred the iOS deletion marker on four consecutive scratch scans even after the pending count reached zero. With the fix, the real receiver applied the retained page’s Q2 and March 1968 on its first scan, and an intact two-page roster still waited for page two. The scratch probe used the production scanner and local object store with an in-memory capture-session sink. The 133 Android unit tests and 385 iOS host checks passed. [Pass 1 evidence](evidence/capture/W50.rc2-audit-companions.md).

### S-191 · Android can replace the active document with a recovered group on relaunch

- **Raised** 2026-12-06 · Capture companions Codex Pass 1 · S2 source suspect at `02f420767`.
- **Where** Android `CaptureViewModel.init`, `reviewRecoveredPhotos`, `cancelTagSheet` and `finalizeSegment`.
- **Suspected behaviour** Review opens a recovered group independently of the document being shot. After process death with its tag sheet open, Android restores the real current group and then overwrites it with the pending review group. Cancel leaves that wrong group current, so the next shutter can join a recovery group. Applying the tags rotates away from it, so the operator’s original open document also ceases to be the active segment.
- **Would confirm or clear it** Persist an open document and a separate held recovery group with its review sheet open. Recreate the Android view model and exercise Cancel and Apply in separate runs. Require the next shot to stay with the original document. Check that the normal active document’s tag sheet still reopens.
- **Status** `fixed` · 2026-12-07 · `W50.rc2-comp-s191-verify`. Failing Android tests on `c5d6176df` confirmed the finding from the Codex and Gemini source audits. The next shot joined the held group after Cancel and a fresh group after Apply. `CaptureViewModel` now restores the saved sheet target separately from the active document before resuming uploads. `CaptureTagSheetRestoreTest` covers both actions on the recovery and ordinary sheets. [Audit evidence](evidence/capture/W50.rc2-audit-companions.md).

### S-192 · Android can strand a recovered photo after Box or Folder classification

- **Raised** 2026-12-06 · Capture companions Codex Pass 1 · S2 source suspect at `02f420767`.
- **Where** Android `CaptureViewModel.reclassifySelected`, `finalizeSegment`, `enqueueUpload` and `CapturedItem.needsReview`.
- **Suspected behaviour** Selecting a held recovery photo and tapping Box or Folder changes its type and group but copies needsReview unchanged. The send gate refuses it, and Review can no longer clear its hold because finalization only unholds document pages. The photo persists unsent and counted in every heartbeat, holding Mac Finish despite the operator having explicitly classified it.
- **Would confirm or clear it** Restore a held scratch JPEG. Select it, reclassify as Box or Folder, and require a correctly typed send, a cleared hold and a zero heartbeat after receipt. Include a relaunch and an untouched held page.
- **Status** `fixed` (2026-12-07, `W50.rc2-comp-s192-verify`). Both [Android regressions](../ArchiveProcessor/ArchiveCapture/app/src/test/java/com/archiveprocessor/capture/capture/AoaCaptureRecoveryTest.kt) failed on unpatched `218f0d764` because the selected marker stayed held after reopening, automatic retry and applying Review. With the fix, the simulated Mac received each marker with the chosen type and original JPEG. The other recovered photo stayed held until Review, and the queue reported zero pending after both receipts and document completion. All 115 tests passed with `./gradlew testDebugUnitTest`. [Codex and Gemini source audit](evidence/capture/W50.rc2-audit-companions.md).

### S-193 · Android can report an empty queue before recovering photos from disk

- **Raised** 2026-12-06 · Capture companions Codex Pass 1 · S2 source suspect at `02f420767`.
- **Where** Android `CaptureViewModel.init`, `resumeUploads`, orphan adoption and `sendStatusReport`.
- **Suspected behaviour** The initial resume and heartbeat execute before orphan adoption. A restored empty manifest and a JPEG saved before the crash can therefore queue a zero to the saved Wi-Fi or Cloud endpoint. Adopting the JPEG schedules a save only; the periodic loop is the next automatic opportunity to send its positive count. That newer zero relative to a prior positive hold can let Mac Finish proceed while the recovered page is still pending or held for review.
- **Would confirm or clear it** Restore a scratch Android manifest with no listed pages, one on-disk orphan and an existing Mac hold for the same phone. Pause the retry timer and inspect the first status over Wi-Fi and Drive. Require the restored photo to be counted from the first report, including when held for review.
- **Status** `fixed` (2026-12-07, `W50.rc2-comp-s193-verify`). On unpatched `331c3236f`, the first Wi-Fi and Cloud reports both said zero even though a JPEG had been recovered, including when it was held for review. Each report superseded the prior positive report from the same phone. Android now finishes restoring the queue before resuming. Both transports report one pending before the retry tick for a recovered page, send it immediately when eligible, and keep a held page pending without uploading it. Both empty-queue controls report zero. All 125 Android Gradle unit tests passed. [Regression tests](../ArchiveProcessor/ArchiveCapture/app/src/test/java/com/archiveprocessor/capture/capture/CaptureStartupStatusTest.kt) · [Codex and Gemini source audit](evidence/capture/W50.rc2-audit-companions.md).

### S-194 · iPhone shutter can silently drop a failed capture

- **Raised** 2026-12-06 · Capture companions Codex Pass 1 · S2 source suspect at `02f420767`.
- **Where** iOS `CameraController.capturePhoto`, `photoOutput(_:didFinishProcessingPhoto:error:)` and `CaptureScreen.capture`.
- **Suspected behaviour** The controller calls the completion with nil when the video connection is inactive, including during camera startup or interruption. A processed callback can also lack JPEG data. The screen resets its busy flag and returns on nil without a missed-photo alert. The alert only covers a subsequent write failure, so an operator can turn the archival page without knowing that the shutter attempt produced no queue entry.
- **Would confirm or clear it** Inject a nil camera result after an accepted shutter tap and separately exercise the inactive connection guard. Require a visible retake prompt and no phantom queue entry; then verify the next successful shot.
- **Status** `fixed` (2026-12-07, `W50.rc2-comp-s194-verify`). The host regression injected a missing photo into the original shutter logic from `be070cba2` and failed on the absent retake prompt. An inactive connection or a capture that ends with an error or without image data now triggers the prompt. The regression verifies the failed attempt reaches neither the save nor queue path and the next tap queues one page. All 428 iOS host checks and iOS SDK typechecking passed. [Regression test](../ArchiveProcessor/ArchiveCaptureiOS/HostTests/CaptureQueueTests.swift) · [Codex and Gemini source audit](evidence/capture/W50.rc2-audit-companions.md).

### S-195 · A late camera callback can put a page in the next document

- **Raised** 2026-12-06 · Capture companions Codex Pass 1 · S2 source suspect at `02f420767`.
- **Where** Both capture screens’ shutter and End segment actions, Android `beginCaptureToken` and `addDocumentPhoto`, and iOS `CaptureQueue.addDocument` and `clear`.
- **Suspected behaviour** On both phones End segment remains usable while a document shot is pending. The result uses whichever group is current when the camera callback runs. Applying the tag sheet before that callback sends the shot under the next document, outside the completed page roster. Android’s camera token fences Clear only. iOS also allows a delayed callback to add a shot after Clear into the fresh session.
- **Would confirm or clear it** Hold a scratch shutter result, finish and apply tags to its source segment, then deliver the callback. Repeat with Clear on iOS. Require a consistent explicit outcome without a page silently entering the next document or the cleared session.
- **Status** `fixed` (2026-12-07, `W50.rc2-comp-s195-verify`). With production code at `be070cba2`, the delayed result entered the next document on both companions and the fresh session after Clear on iOS. Both companions now wait for the document photo before ending its segment, including through recovered-photo review. Apply includes that page in the saved roster. Clear discards outstanding results. All 137 Android tests and 456 iOS host checks passed. [Original audit](evidence/capture/W50.rc2-audit-companions.md) · [Android regression](../ArchiveProcessor/ArchiveCapture/app/src/test/java/com/archiveprocessor/capture/capture/CaptureTagSheetRestoreTest.kt) · [iOS regression](../ArchiveProcessor/ArchiveCaptureiOS/HostTests/CaptureQueueTests.swift).

### S-196 · Reconnecting can load an entire offline capture queue into memory

- **Raised** 2026-12-06 · Capture companions Codex Pass 1 · S2 source suspect at `02f420767`.
- **Where** Both `CaptureViewModel.resumeUploads`, `startAutoRetry` and `enqueueUpload`, and the iOS and Android `MacClient` and Drive upload paths.
- **Suspected behaviour** A Wi-Fi or Cloud reconnect admits a task for each sendable page. Each task reads its entire JPEG before network transfer or receipt polling, and retains that data until its attempts settle. A slow peer can leave hundreds of captures resident together. AOA serializes Android photo admission, and iPhone cable limits HTTP connections but loads the whole JPEG before joining that connection queue. The phone can exhaust memory and repeat the same bulk load on restart.
- **Would confirm or clear it** Restore a large scratch queue, stall the photo acknowledgements with a local transport, and record the number of JPEGs read and retained before the first acknowledgement. Require a bounded working set, the original queue on interruption, and complete drain when the peer resumes.
- **Status** `fixed` · `W50.rc2-comp-s196-verify`. Both companions loaded 48 of 48 restored JPEGs before the first acknowledgement on `6d184f890`. The fix held at two per companion, kept reporting 48 pending while stalled, and drained all 48 after the receiver resumed, including a failed page that retried automatically. [Host evidence](evidence/capture/W50.rc2-comp-s196-verify.md).

### S-197 · Android can send a recovered marker as a document after manifest damage

- **Raised** 2026-12-06 · Capture companions Codex Pass 1 · S2 source suspect at `02f420767`.
- **Where** Android `SessionStore.load` and `CaptureViewModel.init` and `adoptOrphans`.
- **Suspected behaviour** Android returns null for a missing manifest and for an unreadable existing manifest. Without a separate stale flag, recovery treats both as ordinary orphan adoption. Every recovered JPEG becomes a sendable document page irrespective of its lost type and tags. A saved Cloud or Wi-Fi pairing can send a recovered box or folder label as a document without asking the operator. iOS records unreadability and holds the photos for review.
- **Would confirm or clear it** Put an unreadable existing manifest beside scratch box and document JPEGs with no stale flag, then relaunch against a fake paired receiver. Require a visible review hold without a send, preserve the manifest for recovery, and check first-launch orphan behavior separately.
- **Status** `fixed` · 2026-12-07 · `W50.rc2-comp-s197-verify`. On `331c3236f`, relaunch with a corrupt manifest, two scratch JPEGs, a saved pairing and no stale flag sent both JPEGs to the simulated Mac as `document` before Review. Android now holds them across relaunch and keeps the original manifest bytes under `session.unreadable-*.json`. The regression checks the pending count, tagged delivery after Review, and ordinary first-launch orphan delivery when the manifest is absent. [Android regression](../ArchiveProcessor/ArchiveCapture/app/src/test/java/com/archiveprocessor/capture/capture/AoaCaptureRecoveryTest.kt) · [Pass 1 evidence](evidence/capture/W50.rc2-audit-companions.md).

### S-198 · Archive Reader leaks PageTurnMonitor instances across document views

- **Raised:** 2026-12-07 · `W50.rc2-reverify-sanitizers-leaks` · `ops/verify/leaks-harvest.sh reader`.
- **Where:** `ArchiveReader/macOS/Sources/ArchiveReader/Views/PageTurnInput.swift` (`PageTurnMonitor`).
- **Suspected behaviour:** Fresh HEAD `leaks-harvest.sh` reported `348` `OURS` leaked roots (`1,782` nodes, `183,440` bytes) in `ArchiveReaderTests`, dominated by `PageTurnMonitor.__allocating_init()` across document-pane and find views.
- **Would confirm or clear it:** Reproduce the `PageTurnMonitor` leak on a scratch Reader document-pane teardown (or `leaks-harvest.sh reader`), break the retain cycle / uninstall the monitor on teardown, and re-run `leaks-harvest.sh reader` confirming `0` `PageTurnMonitor` leaks.
- **Status:** `fixed` (2026-12-07, `W50.rc2-reader-s198-verify`) — Fixed `PageTurnMonitor` teardown in `ExtractedTextPane.swift` and `PDFPaneView.swift`. Verified 50/50 focused tests and full `ops/verify/leaks-harvest.sh reader` (`0` `PageTurnMonitor` leaks; total roots dropped from `348` to `175`, remaining dominated by Apple PDFKit `PDFDocument.init(url:)` `CGDataProvider` roots).

### S-199 · Archive Notes leaks table data source, editor flush registry, and PDF export/identity allocations

- **Raised:** 2026-12-07 · `W50.rc2-reverify-sanitizers-leaks` · `ops/verify/leaks-harvest.sh notes`.
- **Where:** `NotesTableView.swift` (`NotesTableDataSource`, `Coordinator`), `EditorFlushRegistry.swift`, `NoteBodyEditorModel.swift`, `NoteExport.swift:351`, `CataloguePDFIdentity.swift:101`.
- **Suspected behaviour:** Fresh HEAD `leaks-harvest.sh` reported `19` `OURS` leaked roots (`1,732` nodes, `238,688` bytes) in `ArchiveNotesTests`, including retain cycles in `NotesTableDataSource` / `NotesTableView.Coordinator` and `EditorFlushRegistry` / `NoteBodyEditorModel`, plus `NoteExportRenderer.pdfData` and `CataloguePDFIdentity.provablyAbsent` (`CGDataProvider`).
- **Would confirm or clear it:** Reproduce the retain cycles on scratch Notes teardown (and `leaks-harvest.sh notes`), break each retain cycle and release the leaked references cleanly, and re-run `leaks-harvest.sh notes` confirming `0` `OURS` leaks.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s199-verify`) — Fixed retain cycles and leaks across `NotesTableView.swift`, `EditorFlushRegistry.swift`, `NoteEditorPane.swift`, `NoteExport.swift`, and `CataloguePDFIdentity.swift`. Verified full `ops/verify/leaks-harvest.sh notes`: `299` tests passed with `0` failures and **`0 leaked node(s), 0 bytes, in 0 root(s): 0 ours, 0 framework`** (down from `19` `OURS` roots / `238,688` bytes).

### S-200 · Long multilingual Notes titles exceed APFS filename limits and fail with ENAMETOOLONG

- **Raised:** 2026-12-07 · Gemini Pass 2 (`W50.rc2-audit-core`) · S2 source suspect at `c8097900d`.
- **Where:** `packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift` (`sanitizedTitle`, `createEntry`, `saveEntry`, `duplicate`, `saveBody`, `createGuarded`).
- **Suspected behaviour:** `NoteStore.sanitizedTitle` caps titles at 200 UTF-16 code units (`s.utf16.count > 200`) to leave headroom under APFS's 255-byte `NAME_MAX` limit. For 3-byte UTF-8 scripts (Chinese, Japanese, Korean, Devanagari, Thai), 85 characters are 85 UTF-16 units but 255 UTF-8 bytes, so appending `.md` produces 258 bytes (`> 255`); 2-byte scripts (Arabic, Hebrew, Yiddish, Cyrillic, Greek) cross 255 bytes at 127 characters. Creating, saving, duplicating, or writing a conflict-recovery draft (`" — Recovered draft"`) for any such note fails with `ENAMETOOLONG` on APFS. (`sanitizedTitle` also does not strip NUL bytes, causing `createGuarded` to reject with `.unsafe`.)
- **Would confirm or clear it:** Create and save a scratch note in `NoteStore` (both ordinary `create`/`save` and `createGuarded`) with an 85-character CJK title and a 130-character Yiddish/Cyrillic title. Confirm `ENAMETOOLONG` on unpatched code; clear when `sanitizedTitle` bounds by UTF-8 byte length (leaving headroom for `.md` and disambiguation) on valid Unicode scalar/grapheme boundaries while preserving ordinary ASCII titles.
- **Status:** `fixed` (2026-12-07, `W50.rc2-core-s200-verify`). Codex's scratch SwiftPM regression on unpatched `0278f8768` produced oversized filenames in ordinary and guarded creation, rename, duplication and draft recovery. Local APFS accepted the individual names above 255 UTF-8 bytes. A nested library with a 190-character CJK title hit `ENAMETOOLONG` (POSIX 63) when accessing the full path. Guarded creation also rejected a title containing NUL. The fix caps stems at 200 UTF-8 bytes on whole-character boundaries, strips NUL from filenames, and preserves room for copy, recovery, and disambiguation suffixes. The full package suite passed 21 tests on scratch libraries.

### S-201 · CatalogueExport.export validates destination containment before discovery and publishes by raw pathname

- **Raised:** 2026-12-07 · Gemini Pass 2 (`W50.rc2-audit-core`) · S1 source suspect at `c8097900d`.
- **Where:** `packages/ArchiveCore/Sources/ArchiveCore/Catalogue/CatalogueExport.swift` (`export`, `checkDestination`).
- **Suspected behaviour:** `CatalogueExport.export` checks `checkDestination(destination, archive: reader.root)` by pathname before `reader.discover(including: selectedPaths)` and then creates its staging directory (`FileManager.default.createDirectory`) and publishes (`renamex_np`) using raw pathnames without pinning the destination parent directory descriptor or rechecking archive containment. If the destination parent is moved or replaced with a symlink into the archive between validation and staging/publication, `export` can write staging files and publish the exported folder inside the protected archive (the `ArchiveCore` counterpart of `S-146` and `S-166`).
- **Would confirm or clear it:** Pause a scratch `CatalogueExport.export` between destination validation and staging/publication, redirect the destination parent into the archive (or swap it for a symlink into the archive), and confirm writes land inside the archive on unpatched code. Clear when staging and exclusive publication are pinned to the validated parent directory descriptor with containment rechecked before publish, while an unchanged outside destination still exports and verifies cleanly.
- **Status:** `fixed` (2026-12-12, `W50.rc2-core-s201-verify`). Confirmed on unpatched `26dba9650` by Claude Opus 5.5 (raised by Gemini, so the reproduction is cross-family): a PDF identity callback that runs after `checkDestination` moved the scratch destination folder into the archive and linked its old path there, or swapped it for a link to the archive root, or did the move while the first file was being copied. All three exports were published inside the archive. The export now holds the checked folder open (`CatalogueExport.DestinationFolder`), creates the staging folder and every staged file relative to descriptors without following a link, and before each file, before the copy is read back and on both sides of the `RENAME_EXCL` publication requires the folder's real location and the chosen path to lie outside the archive and still name the held folder. A failed export removes only its own staged or just-published folder, matched by device and inode. An Opus Tier-2 review found no blockers, and its three should-fix points were applied: per-file rechecks, identity-checked removal, and removal after publication only when the folder is inside the archive. [Regression tests](../packages/ArchiveCore/Tests/ArchiveCoreTests/CatalogueExportTests.swift): folder moved into the archive, swapped for a link, or moved mid-copy; controls for an unchanged destination and a linked destination folder outside the archive.

### S-202 · Typing in blank inline tag space silently replaces the existing tag

- **Raised** 2026-12-07 · Reader exploratory Tart VM, keyboard persona · reproduced S2 at `3d89258ee`.
- **Where** `WrappingTokenField` in `AppKitTableViewCells.swift` and `AppKitTableView.Coordinator` inline edit events.
- **Observed behavior** Click beyond the visible tag on an already selected scratch row and type a second tag. The previous token disappears from the edit buffer, and Return saves only the new tag. This happened to Medieval Records on 00003 and Economics on 00002. Undo reported restoring the old subject. The same 00002 click followed by ⌘→, typing and blur preserved both subjects. All input PDF bytes matched.
- **Regression and fix** On unpatched `8a33545c7`, `InlineTagEditingTests` delivered a blank-end click to the actual AppKit tag field in a hidden window. Return saved `Ledger proof` and `Unread`, dropping `Economics`. The field now places the caret after the final token when a plain click lands in trailing blank space. The test verifies both subjects on disk after Return, deliberate replacement on blur and unchanged PDF bytes.
- **Status** `fixed` · `W50.rc2-reader-s202-verify`. [VM trace and control](evidence/reader/W50.rc2-vm-explore-reader.md#s-202--typing-in-apparently-empty-inline-tag-space-silently-replaces-an-existing-tag).

### S-203 · An out-of-range deep-link page value can crash Archive Reader

- **Raised:** 2026-12-07 · Gemini Pass 2 (`W50.rc2-audit-reader`) · S2 source suspect at `2bfa1d7e9`.
- **Where:** `ArchiveReader/macOS/Sources/ArchiveReader/Views/DocumentViewerModel+FindLinksAndPreload.swift` (`goToPDFPage`, line 184) via `DeepLinkRouter.handle`, `NavigationModel.revealAndSelect` / `applyPendingRevealIfPossible`, and `ArchiveCore`'s `DurableLink(url:)`.
- **Suspected behaviour:** `DurableLink(url:)` accepts any signed `Int` for the `page` query item, including `Int.min` (`-9223372036854775808`). `NavigationModel.revealAndSelect` and `applyPendingRevealIfPossible` forward `pendingRevealPage` unchecked into `DocumentSelection.initialPage`, and `DocumentViewerModel.goToPDFPage(_:)` computes `let pageIndex = max(0, page - 1)`. On `page == Int.min`, `page - 1` overflows and traps, crashing Archive Reader (the Reader counterpart of `S-172` in Notes).
- **Would confirm or clear it:** Exercise `DocumentViewerModel.goToPDFPage(Int.min)` and a scratch `archivereader://reveal?…&page=-9223372036854775808` link on unpatched code. Confirm the integer-overflow trap; clear when `page` is validated (`page >= 1` or clamped before subtraction) while preserving valid 1-based page reveals and out-of-range high page clamping.
- **Confirmed:** On `974a008b3`, a SwiftPM regression showed that a scratch reveal URL passed `-9223372036854775808` through `DurableLink`. A scratch Swift probe running the unpatched `goToPDFPage` method body trapped at the page-index conversion (`SIGTRAP`). Gemini raised the suspect and Codex reproduced it.
- **Status:** `fixed` · `W50.rc2-reader-s203-verify`. The parser requires positive page numbers, and the viewer clamps direct requests before subtraction. Regression coverage includes valid 1-based links, the first-page fallback for direct `Int.min` requests, and last-pair clamping for `Int.max`.

### S-204 · Reader Shortcuts intents can silently drop valid requests or report success on rejected inputs

- **Raised:** 2026-12-07 · Gemini Pass 2 (`W50.rc2-audit-reader`) · S2 source suspect at `2bfa1d7e9`.
- **Where:** `ArchiveReader/macOS/Sources/ArchiveReader/Intents/ReaderAppIntents.swift` (`ReaderShortcutBridge`, `RevealLinkInReaderIntent.perform`, `OpenFolderInReaderIntent.perform`).
- **Suspected behaviour:** `RevealLinkInReaderIntent.perform()` checks only `url.scheme == "archivereader"` (not `DurableLink(url:)`), calls `ReaderShortcutBridge.shared.router?.handle(url)`, and unconditionally returns `"Revealed item in Archive Reader."`. On a cold launch before `ArchiveReaderApp`'s `.task` attaches `ReaderShortcutBridge.shared.router`, `router` is `nil` and `ReaderShortcutBridge` has no pending reveal URL slot (unlike `pendingFolderURL`/`pendingSearchQuery`), silently dropping valid links while reporting success; malformed `archivereader://` links are likewise silently dropped by `DeepLinkRouter.handle` while reporting success. In addition, `OpenFolderInReaderIntent.perform()` calls `nav.adoptChosenRoot(url)` directly without checking `nav.canChangePrimaryArchive` (allowing a Shortcut to replace the primary archive during an active tag batch, catalogue save, or container edit) or inspecting whether `adoptChosenRoot` refused the folder, always reporting `"Opened … in Archive Reader."` (the Reader counterpart of `S-180` in Notes).
- **Would confirm or clear it:** On unpatched code, run `RevealLinkInReaderIntent` with a malformed `archivereader://` URL and with a valid scratch link before `ReaderShortcutBridge.shared.router` is attached, and run `OpenFolderInReaderIntent` with an unreadable/overlapping scratch folder or while `primaryArchiveIsBusy` is true. Clear when valid cold-start links are queued and flushed, rejected or malformed inputs return honest failure dialogs, and busy-archive guards are respected.
- **Confirmed:** On `380d93fd3`, Codex ran the real Reader App Intents against scratch folders and a tagged, two-page PDF. A valid link sent before the bridge attached produced zero viewer requests. Malformed links, a missing folder and a folder request during a catalogue save all returned success dialogs.
- **Status:** `fixed` · `W50.rc2-reader-s204-verify`. Reader validates the reveal link before dispatch and delivers queued links once navigation attaches. Shortcuts reports malformed links and immediate archive or folder refusals. Queued folder requests check the busy guard at delivery.

### S-205 · Zotero export, Archive Notes handoff, and Copy Archival Location fail or misread rows from secondary workspace archives

- **Raised:** 2026-12-07 · Gemini Pass 2 (`W50.rc2-audit-reader`) · S2 source suspect at `2bfa1d7e9`.
- **Where:** `ArchiveReader/macOS/Sources/ArchiveReader/Views/NavigationModel+Zotero.swift` (`zoteroGathererWithLinks`, `exportToZotero`, `addToZotero`) and `ArchiveReader/macOS/Sources/ArchiveReader/Views/NavigationModel+ResearchExport.swift` (`newNoteInArchiveNotes`, `copyArchivalLocation`, `researchLinkTarget`).
- **Suspected behaviour:** In a multi-root workspace, `selectedFiles` includes rows from any open archive (`presentationLibrary`), but `zoteroGathererWithLinks` and `newNoteInArchiveNotes` mint durable links and read catalogue/container/JPEG-partner state strictly from the primary `rootStore`, `library`, and `containerTree`. Selecting any document from a secondary archive (or a mixed primary+secondary selection) causes Export to Zotero, Add to Zotero, and New Note in Archive Notes to fail with a durable-link or wrong-archive error. `copyArchivalLocation` likewise reads primary-only `containerCatalog.rows` (instead of `presentationContainerRows`) and `containerTree`, reporting no archival location for secondary archive rows whose locations are visible in the Container column. (Distinct from `S-154`, which covers `exportResearch` / `gatherResearchRows`.)
- **Would confirm or clear it:** Open two scratch archives in a workspace (including mixed Finder and catalogue modes), select a row from the secondary archive (and a mixed selection across both archives), and invoke `zoteroGathererWithLinks`, `newNoteInArchiveNotes`, and `copyArchivalLocation`. Confirm failures/missing locations on unpatched code; clear when each action resolves each row against its owning workspace archive while preserving single-archive behavior.
- **Confirmed:** On `8a33545c7`, the focused ArchiveReader test opened a Finder-tag archive and a catalogue archive with matching filenames. The single-archive control produced links. Zotero gathered zero items for the secondary row alone and for the interleaved selection.
- **Status:** `fixed` · `W50.rc2-reader-s205-verify`. Zotero and the Notes handoff use the owning archive's durable identity and JPEG partner index. Zotero reads each archive's metadata in its own storage mode and keeps selection order. Copy Archival Location uses each row's own container values. The regression covers list selection, explicit document paths, duplicate archive identities, and single-archive behavior.

### S-206 · Large plain-text paste can clobber another note or raw buffer and parse literal text as Markdown blocks

- **Raised:** 2026-12-07 · Gemini Pass 2 (`W50.rc2-audit-notes-store`) · S1 source suspect at `539d442c0`.
- **Where:** `ArchiveNotes/macOS/Sources/ArchiveNotes/Editor/EditorTextView+PasteAndImages.swift` (`insertPlainText`, lines 158–163; `insertLargeTextAsync`, lines 181–191), hosted by `MarkdownEditorView` (`NoteEditorPane.swift:261`, `:878`).
- **Suspected behaviour:** In styled mode, `insertPlainText` diverts any plain-text paste longer than `largePasteThreshold` (`10,000` characters) to `insertLargeTextAsync`, which returns immediately and schedules an uncancelled `Task { @MainActor [weak self] in ... }` without capturing the loaded item/template identity or re-checking `isRichText` before calling `self.insertStyled(parsed, replacementRange: self.selectedRange())`. Because `MarkdownEditorView` reuses the same `EditorTextView` across item/template switches and raw-mode toggles, switching notes/templates or toggling Raw mode before the deferred task runs causes the outgoing note's synchronous `flushEditor()` to miss the paste and the deferred task to insert the 10,000+ character paste into the newly loaded note/template (triggering `didChangeText()` and autosave onto the wrong item) or into a Raw plain-text view. In addition, unlike `<= 10,000`-character plain-text pastes (which insert literal plain text), `insertLargeTextAsync` runs `MarkdownBridge.parse(markdown: text, fontSize: fontSize)` with `assetStore: nil`, silently converting literal `<!-- block: ... -->` lines into live source chips (even in extracts and templates) and `![...](...)` into unbacked image attachments.
- **Would confirm or clear it:** On unpatched code, drive `EditorTextView.insertPlainText` with a `> 10,000`-character plain string (including a literal `<!-- block: reader-page ... -->` line) in a reused `MarkdownEditorView`, switch to a second scratch note (and separately toggle Raw mode) before the deferred task runs, and observe the paste landing in the second note / raw buffer and parsing literal text as Markdown chips. Clear when large plain-text pastes are bound to the target item/mode (cancelled on switch/mode-change/reload and flushed cleanly) and preserve literal plain-text semantics matching `<= 10,000`-character pastes.
- **Confirmed:** Codex on `d2c42eb75`. Two app-hosted unit cases reused the same `MarkdownEditorView`. The original flush missed the paste. The delayed task changed the second note's Markdown in one case and the Raw buffer in the other, inserting a source chip in both.
- **Status:** `fixed` · `W50.rc2-notes-s206-verify` (this commit). Plain-text pastes of every size now insert synchronously through the same literal-text path. The existing flush captures the paste for the original note before a note or mode switch. The regression checks that the marker remains literal after serialization and reopening.

### S-207 · Bold, Italic, Inline Code, and Link formatting edits bypass shouldChangeText/didChangeText, skipping autosave and Undo

- **Raised:** 2026-12-07 · Gemini Pass 2 (`W50.rc2-audit-notes-store`) · S2 source suspect at `539d442c0`.
- **Where:** `ArchiveNotes/macOS/Sources/ArchiveNotes/Editor/EditorFormatting.swift` (`toggleInlineCode`, lines 546–589; `applyLink`, lines 725–742; `removeLink`, lines 744–754; `toggleTrait`, lines 839–874).
- **Suspected behaviour:** Unlike `toggleTagStyle` (underline/highlight/strikethrough) and `applyBlockKind` (headings/lists/quotes), which route through `changeAttributes` (`EditorFormatting.swift:985–992`, calling `textView.shouldChangeText` and `textView.didChangeText()`), `toggleTrait` (Bold/Italic), `toggleInlineCode`, `applyLink`, and `removeLink` mutate `textStorage` directly between `beginEditing()`/`endEditing()` without calling `shouldChangeText` or `didChangeText()`. Because `NSTextStorage.endEditing()` does not post `NSText.didChangeNotification`, `MarkdownEditorView.Coordinator.textDidChange` never fires, so these edits never schedule debounced write-back/autosave (losing Bold/Italic/Code and newly inserted Link URL text on crash, force-quit, or outside reload) and never register with `undoManager` (pressing `⌘Z` undoes an earlier text edit instead of the formatting/link change). `applyLink` also advances the caret by `url.count` (grapheme count) rather than UTF-16 length and does not guard `isEditable` when invoked from `insertLink`'s sheet completion.
- **Would confirm or clear it:** On unpatched code, apply `toggleBold`, `toggleItalic`, `toggleInlineCode`, `applyLink` (both over a selection and at a zero-length caret), and `removeLink` on a scratch `EditorTextView` wired to `MarkdownEditorView.Coordinator`, and verify that `hasPendingWriteBack` remains `false` and `undoManager.canUndo` / `undo()` does not revert the change. Clear when all five route through `shouldChangeText`/`didChangeText` (guarding `isEditable` and using UTF-16 length for caret placement), scheduling write-back and undoing cleanly.
- **VM reproduction:** Codex, 2026-12-07 at `6573c8caf`. Select one word in a saved scratch note and press Cmd-I. The word is italic on screen and saves as Markdown. Cmd-Z leaves the format in place, and Edit shows Undo disabled. This confirms the Italic Undo failure. The tested change saved before the next disk inspection. [VNC, AX and disk evidence](evidence/notes/W50.rc2-vm-explore-notes.md#cold-start-zotero-and-writing).
- **Unit reproduction:** Codex, 2026-12-07 at `8a33545c7`. Bold, Italic, Inline Code, linking selected text, inserting a URL at the caret, and removing a link all changed the scratch editor without scheduling write-back. Undo left each change in place. Inserting a URL containing an emoji also misplaced the caret.
- **Status:** `fixed` · `W50.rc2-notes-s207-verify` (this commit). The edits now use AppKit's text change methods. The coordinator schedules write-back for the edit and after Undo or Redo, including when AppKit restores the text without sending a text change notification. Link insertion uses the attributed string's UTF-16 length and refuses edits while the editor is disabled.

### S-208 · Long multilingual note titles fail Notes export with ENAMETOOLONG on APFS

- **Raised:** 2026-12-07 · Gemini Pass 2 (`W50.rc2-audit-notes-store`) · S2 source suspect at `539d442c0`.
- **Where:** `ArchiveNotes/macOS/Sources/ArchiveNotes/Core/NoteExport.swift` (`NoteExportComposer.fileName(for:)`, lines 170–176; `NoteExportWriter.writeNew` / `makeNewFolder` / `writeZoteroJSON`).
- **Suspected behaviour:** `NoteExportComposer.fileName(for:)` caps export filenames at `120` Swift `Character`s (`name.count > 120`) rather than UTF-8 bytes (unlike `UnsavedDraftVault.truncated(_:maxBytes:)` in `EditorFlushRegistry.swift:344`). For 3-byte UTF-8 scripts (Chinese, Japanese, Korean, Devanagari, Thai), 85–120 characters produce 255–360 UTF-8 bytes; appending `.md`, `.pdf`, `.docx`, or `" 2.md"` exceeds APFS's 255-byte `NAME_MAX` limit, causing `NoteExportWriter.export` and `writeZoteroJSON` to fail with `ENAMETOOLONG` (the export counterpart of `S-200`). `fileName(for:)` also does not strip embedded NUL bytes (`\0`).
- **Would confirm or clear it:** On unpatched code, export a scratch note titled with 90 CJK characters (and test `writeZoteroJSON` with a 90-char CJK folder name) through `NoteExportWriter.export` to reproduce `ENAMETOOLONG`. Clear when `NoteExportComposer.fileName(for:)` bounds by UTF-8 byte length (leaving headroom for disambiguation suffixes and extensions) on valid Unicode character boundaries and strips NUL bytes, while preserving ordinary ASCII filenames.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s208-verify`) — Bounded `NoteExportComposer.fileName(for:)` by APFS UTF-8 bytes on whole-character boundaries and stripped NUL bytes in `NoteExport.swift`. Verified `ArchiveNotesTests/NoteExportTests` passed (`** TEST SUCCEEDED **`).

### S-209 · An out-of-range front-matter quality value can crash or hang Notes' list view

- **Raised:** 2026-12-07 · Gemini Pass 2 (`W50.rc2-audit-notes-ui-integrations`) · S2 source suspect at `2420592e9`.
- **Where:** `ArchiveNotes/macOS/Sources/ArchiveNotes/Views/QualityControl.swift` (`QualityInlineMenu.body`, line 51), called from `NotesTableView.Coordinator.makeQualityCell` (`NotesTableView.swift:483`), fed by `FrontMatterCodec.parseFrontMatter` (`FrontMatterCodec.swift:348–349`).
- **Suspected behaviour:** `FrontMatterCodec` decodes `quality:` as an unbounded signed `Int`, and `NotesIndex` stores any `Int32`-representable value in `ItemSummary.quality` (including values such as `-1` or `1_000_000_000` that remain valid `Int32`s even after `S-136` guards 64→32-bit overflow). Unlike `ItemSummary.qualityStars` (`ItemSummaryDisplay.swift:97–100`), which guards `(1...3).contains(q)`, `QualityInlineMenu` directly evaluates `quality.map { String(repeating: "★", count: $0) } ?? "—"` (`QualityControl.swift:51`). Rendering a row with a negative `quality` (e.g., `-1` in a hand-edited or imported note) traps immediately with `Fatal error: Negative count not allowed`; a large positive `Int32` (e.g., `1_000_000_000`) attempts a multi-gigabyte string allocation on `@MainActor`, hanging or crashing Notes. (`quality: 0` also renders an empty string and `"Quality 0"` accessibility value instead of `"—"` / `"None"`.)
- **Would confirm or clear it:** On unpatched code, construct and render `QualityInlineMenu(itemID: UUID(), quality: -1, onSet: { _ in })` (or load a scratch note with `quality: -1` into the Quality column) to confirm the `String(repeating:count:)` fatal trap, and test an oversized positive value such as `1_000_000_000` and `0`. Clear when `QualityInlineMenu` validates `(1...3).contains(q)` (matching `ItemSummary.qualityStars`) for both display text and accessibility value while preserving valid `1...3` and `nil` ratings.
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s209-verify`). Codex reproduced `Fatal error: Negative count not allowed` by rendering the unpatched `QualityInlineMenu` at `adf850254` with `quality: -1`. The menu now validates `1...3` before building its label and accessibility value. Focused headless SwiftPM tests verified unrated rendering and text for `nil`, `-1`, `0`, `4`, and `Int32.max`, and preserved the labels and accessibility values for `1...3`.

### S-210 · Toggling per-page Q3 on an already-uploaded page can silently drop the override

- **Raised:** 2026-12-07 · Gemini Pass 2 (`W50.rc2-audit-companions`) · S2 source suspect at `69acafd18`.
- **Where:** Android `ArchiveProcessor/ArchiveCapture/app/src/main/java/com/archiveprocessor/capture/capture/CaptureViewModel.kt` (`toggleQ3`, `resendOrEnqueue`, `enqueueUpload`, `finalizeSegment`) and iOS `ArchiveProcessor/ArchiveCaptureiOS/Sources/ArchiveCaptureiOS/Capture/CaptureQueue.swift` (`toggleQ3`) + `CaptureViewModel.swift` (`toggleQ3`, `resendOrEnqueue`, `enqueueUpload`, `finalizeSegment`).
- **Suspected behaviour:** Unlike `reclassifySelected` (which resets `state = PENDING`), `toggleQ3` on both companions updates `quality` while leaving an already-uploaded current-segment page in `state == UPLOADED` with `needsResend == false`/`nil`. `resendOrEnqueue` then calls `enqueueUpload` whenever that page is not currently in flight. If `enqueueUpload` returns early before flipping `state` to `UPLOADING` — on Android AOA whenever another photo is uploading (`uploadJobs.isNotEmpty()`) or USB is not drain-ready (`!usbDrainReady`), and on both Android and iOS whenever unpaired (`client == null`) — the page stays `UPLOADED` with `needsResend == false`. Heartbeats and delete confirmation treat it as already delivered, `resumeUploads` and `startAutoRetry` skip it permanently, and `End segment` (`finalizeSegment`) removes the JPEG via `removeConfirmed` without ever sending the per-page `X-Quality: Q3` override to the Mac (which `/segment/complete` does not carry per page).
- **Would confirm or clear it:** On unpatched Android AOA, mark Page 1 `UPLOADED` in `currentGroupId` while Page 2 is `UPLOADING` (or while unpaired), call `toggleQ3(page1.id)`, then drain/reconnect and end the segment; confirm Page 1 is never re-sent with `X-Quality: Q3` and is removed on End segment. Repeat on unpatched iOS (`CaptureQueue`/`CaptureViewModel`) by calling `toggleQ3` on an `.uploaded` page while `client == nil` and checking `resumeCandidates` / `heartbeatCount`. Clear when `toggleQ3` marks an already-uploaded page as needing delivery (e.g. `PENDING` or `needsResend = true`) before `resendOrEnqueue` so heartbeats, delete guards, reconnect/AOA drain, and `End segment` all deliver the updated quality.
- **Status:** `fixed` (2026-12-07, `W50.rc2-comp-s210-verify`). Codex reproduced the Gemini finding on unpatched `19b0becd4`. Android counted one pending page instead of two while the cable was busy. The iOS queue skipped the unpaired page on reconnect and treated it as confirmed at End segment. Both companions now persist the page as pending with the changed quality before attempting the resend. The Android regression verifies delete confirmation, retention through End segment, and receipt of the original JPEG with `X-Quality: Q3` before segment completion and a zero heartbeat. The iOS regression verifies the count, delete guard, retry and reconnect eligibility, and retention after ending the segment and reopening. [Pass 2 evidence](evidence/capture/W50.rc2-audit-companions.md).

### S-211 · Android delete does not block concurrent uploads or confirmed-upload removal while retiring a photo

- **Raised:** 2026-12-07 · Gemini Pass 2 (`W50.rc2-audit-companions`) · S2 source suspect at `69acafd18`.
- **Where:** Android `ArchiveProcessor/ArchiveCapture/app/src/main/java/com/archiveprocessor/capture/capture/CaptureViewModel.kt` (`performDelete`, `deletingItems`, `enqueueUpload`, `removeConfirmed`, `resendOrEnqueue`).
- **Suspected behaviour:** On Android, `deletingItems` is checked only inside `performDelete` to suppress double-tap delete; unlike iOS (`CaptureQueue.isDeleting` checked in `enqueueUpload`, `removeConfirmed`, and `resendOrEnqueue`), Android never checks `deletingItems` in `enqueueUpload`, `removeConfirmed`, or `resendOrEnqueue`. While `performDelete` is suspended in `retireCapture(job, target.file, retire)` (joining the prior upload and/or copying the JPEG to `MediaStore` via `PhoneBackup.saveJpegToGallery`), the item remains in `items`. A concurrent `startAutoRetry`, `retryFailed`, `resumeUploads`, `toggleQ3`, or `reclassifySelected` can launch a new upload job that `performDelete` does not cancel, racing with `file.delete()` or uploading an explicitly deleted photo to the Mac. Likewise, a delayed `removeConfirmed` (scheduled 650ms after an upload settles) can delete `target.file` out from under an in-progress "Save to gallery & delete" copy.
- **Would confirm or clear it:** On unpatched Android `CaptureViewModel`, pause `retireCapture` during delete of a `FAILED`/`PENDING` item and invoke `retryFailed()` or `resumeUploads()` (and separately fire a delayed `removeConfirmed` during a gallery-copy delete); confirm a new upload starts or removes the file while `deletingItems` holds the id. Clear when `enqueueUpload`, `removeConfirmed`, and `resendOrEnqueue` guard on `deletingItems` (matching iOS) and a kept delete after failed gallery copy still re-queues cleanly.
- **Status:** `fixed` (2026-12-07, `W50.rc2-comp-s211-verify`). Codex reproduced Gemini's finding on `c56fc224f`. Retry and pairing started uploads during retirement, and delayed confirmation removed the source before the gallery could read it. The deleting-item guards now block both paths and defer metadata resends. Failed gallery copies keep and immediately requeue unsent photos, and permanent delete still removes them. The five regression and control cases passed with the full Android unit suite (112/112). [Pass 2 evidence](evidence/capture/W50.rc2-audit-companions.md) · [Android regression](../ArchiveProcessor/ArchiveCapture/app/src/test/java/com/archiveprocessor/capture/capture/CaptureDeleteRaceTest.kt).

### S-212 · Start stays disabled after resuming the same file selection

- **Raised:** 2026-12-07 · Codex exploratory VM run (`W50.rc2-vm-explore-processor`) · S2 reproduced at `5e99299e3`.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Views/OCRView.swift` (`replaceFilesForResume`, `replaceFiles(with:)`, `refreshMigrationPreview(for:)`, `startBlockedReason`).
- **Reproduced behaviour:** Stop a running batch, then Resume Run with the same URL list in the same window. The resumed run completes, but Start and its shortcut stay blocked on “Checking the selected folders…”. Clearing and re-adding the identical files restores Start. Both the on-screen Cancel and the Processing menu's Stop reproduced the same outcome. Clearing `migrationPreviewFiles` leaves the Start gate waiting when the `.task(id: droppedFiles)` identity stays equal.
- **Regression:** Hold a generated scratch batch in OCR with the offline reader, stop, resume and wait for successful completion. Require Start to re-enable for the existing selection. Check that a changed selection and an invalid staged migration input still go through the folder validation. [VNC and accessibility evidence](evidence/processor/W50.rc2-vm-explore-processor.md#s-212--start-stays-disabled-after-resuming-the-same-file-selection).
- **Status:** `fixed` (2026-12-07, `W50.rc2-proc-s212-verify`). The focused unit regression reproduced the stale Start gate with the folder-check behavior from `8f0b6c7c9`. Replacing the selection now restarts the folder check even when Resume restores identical URLs. Results from an earlier replacement are discarded, and errors from staged Migration Kit validation still block Start. All 37 ProcessorCore tests passed, including the same-selection, changed-selection and stale-result cases.

### S-213 · Notes can keep stale keyword results after Reload Library

- **Raised:** 2026-12-07 · Codex RC2 ledger triage at `6687f0ae0` · S2 source suspect (N-31).
- **Where:** `ArchiveNotes/macOS/Sources/ArchiveNotes/Core/NotesModel+LibraryIndex.swift` (`reloadLibrary`, `reloadItems`) and `Core/NotesNavigationModel.swift` (the `model.$allItems` subscription, `applySearch`).
- **Reproduced behaviour:** On `8b4fdc26d`, Reload Library moved a body-only match to another note in the index. The active list retained the original note and excerpt until the query was re-entered. Saving in the editor updated the indexed excerpt for the same match and left the displayed excerpt stale. Codex reproduced both failures on scratch libraries, and a separate GPT-6.1 Sol session confirmed the results.
- **Regression:** Keep the keyword field populated through Reload Library and an editor save. Check the new result IDs and excerpts against the fresh index and preserve the selected sort. Clearing and re-entering the same search is the reload control. [NotesReloadLibraryTests](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/NotesReloadLibraryTests.swift).
- **Status:** `fixed` (2026-12-07, `W50.rc2-notes-s213-verify`). Each window reruns its active ranked keyword search when the index publishes refreshed items. [RC2 ledger triage](evidence/core/W50.rc2-reverify-journeys-ledgers.md#unproven-row-triage).

### S-214 · Processor can split one quoted CSV vocabulary term into two

- **Raised:** 2026-12-07 · Codex RC2 ledger triage at `6687f0ae0` · S2 source suspect (P-36).
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Views/Settings/SettingsOutputTab.swift` (`TagVocabularySheet.load(from:)`).
- **Suspected behaviour:** Import from CSV splits every comma, including a comma inside a quoted field. The current split turns a valid CSV field `"Washington, DC"` into `"Washington` and `DC"`. If the user uses the imported list to constrain automatic tagging, the intended term is unavailable and the two fragments may be treated as allowed terms.
- **Would confirm or clear it:** Import a synthetic UTF-8 CSV containing `"Washington, DC"` and `Labor` through Settings ▸ Output. Check the preview and the vocabulary the next scratch run receives. Cover the same input by drop, and preserve plain text, case-insensitive deduplication and ordinary unquoted CSV imports.
- **Status:** `fixed` (2026-12-07, `W50.rc2-proc-s214-verify`). The SwiftPM regression ran the original import loop from `a6994bb0a` and got five tags from a three-field CSV. A separate GPT-6.2 Astra review confirmed the split and checked the expected fields with Python's CSV reader. The shared Settings loader now preserves quoted commas, decodes doubled quotes and keeps the first spelling of each trimmed term. [SwiftPM regression](../ArchiveProcessor/ProcessorCore/Tests/ProcessorCoreTests/VocabularyImportTests.swift) · [RC2 ledger triage](evidence/core/W50.rc2-reverify-journeys-ledgers.md#unproven-row-triage).

### S-215 · Reader File tags sort exceeds its at-size budget

- **Raised:** 2026-12-07 · Codex RC2 replay · S2 reproduced on scratch at `6687f0ae0` and `0884cfa59` (R-13).
- **Where:** `ArchiveReader/macOS/Sources/ArchiveReader/Core/LibraryFilter.swift` (`LibrarySort.sorted`, `subjectsKey`).
- **Reproduced behaviour:** The optimized table path at 115,999 rows took 458.4 ms and 462.1 ms median across two warm File tags sorts, exceeding the 400 ms budget. The other tested warm column sorts passed. The timed test exercises the list's main-thread sort and does not measure drawn scrolling.
- **Regression:** Re-run `ReaderAtSizeTests.testListAtOneHundredFiftyThousandFiles` with the 150k scratch fixture and optimization enabled. Preserve localized ordering, missing values and tie order while meeting the existing warm-sort budget. If a change reaches the table presentation, also check the File tags header in the VM.
- **Status:** `fixed` (2026-12-10, `W50.rc2-reader-s215-verify`). Reproduced on unpatched code at `456667608`: 443.4 ms warm median, against 60.1 ms for the File name sort, which uses the same ranking. The sort re-derived every row's `topicalTags` each time. Each row now keeps its File tags key after its first File tags sort, with the same ordering, and the warm sort took 97.4 and 104.7 ms in two runs. A separate Claude Opus 5.5 review found no defects. [Evidence](evidence/reader/W50.rc2-reader-s215-verify.md) · [RC2 scale evidence](evidence/core/W50.rc2-reverify-journeys-ledgers.md#r-13--navigation-table-at-scale).

### S-216 · iPhone cable uploads may stay offline after returning to the app

- **Raised:** 2026-12-08 · Codex Part 7 (`W50.rc2-reverify-full-vm-suites`) · S2 suspect after two matching host results at `7714db339` and `3f0e38944`.
- **Where:** iOS `Net/USBRelay.swift` (`restart`, `closeAll`, `openListeners`, `makeListener`), called by `CaptureViewModel.returnedFromBackground` through `ContentView`'s scene-phase handler.
- **Observed behaviour:** The real relay on host loopback closed the existing splice and tunnel at restart. Its fixed tunnel listener did not return during the test wait, so a replacement Mac tunnel could not connect. On iPhone this can leave pending cable uploads waiting after the app returns to the foreground. [Host logs and baseline comparison](evidence/core/W50.rc2-reverify-full-vm-suites.md#ios-cable-relay-host-reproduction-part-7).
- **Would confirm or clear it:** On the unpatched headless simulator, pair through the simulated cable bridge, queue a scratch capture, background and reopen the app, then watch whether port 48628 accepts a new verified tunnel and the queue drains. Capture listener state and errors to distinguish a late bind from a lost listener. Check ordinary cable startup as the control.
- **Status:** `fixed` (2026-12-08, `f27b3299c`; verified by `W50.rc2-comp-s216-verify`). The simulated cable route ran in the off-screen guest with the Mac paused, so page 1's upload was pending, and the app spent 30 s in the background. Before the fix, every Mac tunnel connect after the return was refused, and two pages stayed on the phone. With the fix, the tunnel reopened with no new refusals, and all three pages drained. A separate Claude Opus 5.5 review found the deferred reopen sound, and a host check that could not fail was tightened. [Evidence](evidence/capture/W50.rc2-comp-s216-verify.md).

### S-217 · VoiceOver may be unable to open Notes' Advanced Connection settings

- **Raised:** 2026-12-08 · Claude Part 9 (`W50.rc2-reverify-full-vm-suites`) · S2 candidate from six matching macOS 27.2 accessibility audits at `a3a403d0d`.
- **Where:** `ArchiveNotes/macOS/Sources/ArchiveNotes/Views/NotesSettingsView.swift` (the Zotero `DisclosureGroup(isExpanded: $showsAdvancedConnection)` that holds Host and Port).
- **Observed behaviour:** Every Light and Dark audit reported “Action is missing” on the Advanced Connection disclosure triangle. Host and Port are only reachable inside it. Processor already replaced SwiftUI disclosure triangles in its setup sheet for this reason (`SheetDisclosure`, W47.settings-panels). A guest probe that would perform the accessibility Press action skipped because the guest test runner has no Accessibility grant, so activation is unproven either way.
- **Would confirm or clear it:** In the off-screen VM, open Settings ▸ Zotero and try to expand Advanced Connection through the accessibility action alone (VoiceOver activation, or an accessibility-API Press from a granted runner), then check that Host and Port appear. Confirmed if no action or writable expanded state exists. Cleared if activation reveals both fields. Keep the audit clean afterwards.
- **Status:** `fixed` (2026-12-08, `W50.rc2-notes-s217-verify`). With the guest agent's Accessibility grant, the unpatched triangle offered no action and no writable expanded state, so Host and Port could not be reached by accessibility action. A separate Claude Sonnet 5.5 review confirmed the probe and noted that VoiceOver's synthesized-click fallback was not tested. Advanced Connection is now a button: AXPress reveals Host and Port, and the Light and Dark Settings audits have no unexpected issues. [Evidence](evidence/notes/W50.rc2-notes-s217-verify.md) · [discovery](evidence/core/W50.rc2-reverify-full-vm-suites.md#accessibility-activation-probe-part-9).

### S-218 · VoiceOver may be unable to open two Processor Advanced settings disclosures

- **Raised:** 2026-12-08 · Claude Part 9 (`W50.rc2-reverify-full-vm-suites`) · S2 candidate from four matching macOS 27.2 accessibility audits at `a3a403d0d`.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Views/Settings/SettingsAdvancedTab.swift` (`DisclosureGroup("Optional heavy downloads")`, `DisclosureGroup("Custom gateway & local server")`; the tab's other `DisclosureGroup`s use the same control).
- **Observed behaviour:** Every audit of Advanced settings reported “Action is missing” on both triangles. They hide the handwriting placer download and the custom gateway and local-server fields. `SettingsSheetParts.swift`'s `SheetDisclosure` documents that a SwiftUI `DisclosureGroup` triangle carries no accessibility action. The guest Press probe skipped for want of an Accessibility grant.
- **Would confirm or clear it:** As for S-217, expand each disclosure through accessibility activation alone in the off-screen VM and check for `ap.settings.localModel` and the handwriting-placer toggle. If confirmed, check the tab's remaining disclosures too and keep the Advanced audit clean.
- **Status:** `fixed` (2026-12-08, `W50.rc2-proc-s218-verify`). Confirmed on unpatched `9393dd17a` in the off-screen guest: with the guest agent's Accessibility grant, `ops/gui/vm-ax-press.swift` found both as `AXDisclosureTriangle`s with no actions and no writable state, so their controls could not be opened by accessibility action. A separate Claude Sonnet 5.5 review agreed; VoiceOver's synthesized-click fallback was not tested. All six of the tab's disclosures are now `FormDisclosure` buttons (`SettingsSheetParts.swift`), and AXPress on them showed the hand-placer switch, the local-model switch and Apple Vision tuning. `SettingsTabsUITests/testAdvancedDisclosuresAreButtonsThatOpenAndClose` passed, and both appearance audits had no Advanced finding. [Evidence](evidence/processor/W50.rc2-proc-s218-verify.md).

### S-219 · Escape may not close Reader's missing-text warning when the file-name field has focus

- **Raised:** 2026-12-08 · Claude Part 9 (`W50.rc2-reverify-full-vm-suites`) · S3 suspect from one full-suite failure at `a3a403d0d`.
- **Where:** Reader's PDF missing-text warning popover; `ArchiveReaderUITests` `testPDFWarningExplainsMissingTextAndOffersActions`.
- **Observed behaviour:** The popover showed its explanation, Open Document and Reveal in Finder, but Escape left it open while the file-name field held keyboard focus, and the final assertion failed.
- **Would confirm or clear it:** In the off-screen VM, open the warning on a scratch text-less PDF, record which element has focus, and press Escape. Confirmed if the popover stays open with focus inside it. Cleared if the test's focus precondition is wrong and Escape closes the popover once it is the focused window.
- **Status:** `fixed` (2026-12-08, `W50.rc2-reader-s219-verify`). The off-screen VM reproduced it twice on unpatched code: keyboard focus stayed in the file-name filter (`ar.filter.name`) with the warning open, and Escape left it open. A separate GPT (Codex) review confirmed the mechanism: the glyph button takes no focus and the warning holds no field, so its popover never became key and Escape went to the filter. Making the popover key did not take in the VM. While the warning is shown, Escape now closes it. The test passed three of three iterations, and the date warning's Show in Inspector test still passes. [Evidence](evidence/core/W50.rc2-reverify-full-vm-suites.md#reader-continuation-part-2).

### S-220 · A Processor saved-model warning may persist after choosing a replacement

- **Raised:** 2026-12-08 · Claude Part 9 (`W50.rc2-reverify-full-vm-suites`) · S3 suspect from one group 2 failure at `a3a403d0d`.
- **Where:** Processor's saved-model replacement warning and its route picker (Processor group 2 of the Part 8 full suite).
- **Observed behaviour:** The test selected a replacement in the picker, but the warning stayed through the assertion. The record could not tell whether the click reached the intended picker.
- **Would confirm or clear it:** In the off-screen VM, scope the selection to the warning's own picker, confirm the saved route changed, and check the warning. Confirmed if the warning stays after the route changes. Cleared if a correctly scoped selection removes it.
- **Status:** `fixed` (2026-12-08, `W50.rc2-proc-s220-verify`). Confirmed on unpatched `e360cbbda` in the off-screen guest, with a different cause than suspected: the warning refreshes correctly, but the replacement was never chosen. With no OpenRouter key, OpenRouter's models sit in the Reader picker's "More cloud models…" submenu (since `4681fcbad`), and every row there was disabled (`isEnabled` false), because a SwiftUI `Picker` selects only its own rows. A separate Claude Sonnet 5.5 review agreed. The submenu rows are now buttons that apply the reader (`SettingsReaderPicker.swift`); the test, scoped to the picker's own menu, saw the route change to Gemini 3.8 Flash and the warning clear. [Evidence](evidence/processor/W50.rc2-proc-s220-verify.md); first sighting: [Part 8 group 2](evidence/core/W50.rc2-reverify-full-vm-suites.md#processor-part-8-group-2-of-4).

### S-221 · Notes' list may need horizontal scrolling at minimum width

- **Raised:** 2026-12-08 · Claude Part 9 (`W50.rc2-reverify-full-vm-suites`) · S3 suspect from the Inline Quality recording at `a3a403d0d`.
- **Where:** Archive Notes' note list columns (the Quality column) beside the sidebar.
- **Observed behaviour:** The Inline Quality test's recording shows the Quality column clipped at the right edge of the list with a horizontal scrollbar. The suite's surface budget allows no horizontal scroll for default columns on a 13–14" laptop.
- **Would confirm or clear it:** In the off-screen VM, open the generated fixture at the default window size for a 13" display with the sidebar shown and the default columns. Confirmed if any default column needs horizontal scrolling. Cleared if only the test's minimum-width window clips it.
- **Status:** `fixed` (2026-12-08, `W50.rc2-notes-s221-verify`). Confirmed beyond the test's window: the new `ListColumnsFitUITests` failed on unpatched code in the off-screen VM at the minimum window, which is also where the window opens with no saved size (1134 × 700: the list's clip ended at x 1142 and the Quality cell began at x 1144, Tags out of view), and at a 13" MacBook Pro's whole screen (1440 × 900: Tags ran 311 pt past the list). AppKit's column autoresizing spreads only a change of width, so the starting widths (878 pt with spacing) never fitted the list. The list now fits its shown columns to the clip, and both cases and the Inline Quality test pass. [Evidence](evidence/core/W50.rc2-reverify-full-vm-suites.md#notes-part-5-chunk-2-of-4).

### S-222 · A phone's session-complete can close another phone's open group while pages are still pending

- **Raised:** 2026-12-08 · `W49.proc-arch-review` · Claude Fable 5.1 source review of `4f0cb1b61..a315ac36d`. Class 1 drift left beside the S-123 fix (`d49394cdc`).
- **Where:** `CaptureSession.completeAllOpenDocGroups` and `completeRelaySession`; their callers `CaptureServer` (`POST /session/complete`) and `FileRelayReceiver` (the `_session.complete.json` marker); compare `LiveCaptureProcessor.proceedToFinishIfReady`.
- **Suspected behaviour:** Finish now waits on `phonePendingActive`, which covers direct Wi-Fi heartbeats, relay holds and the cable ledger. Phone-initiated completion still guards only `relayPhonePendingCount` and `aoaPhonePendingCount`. A `POST /session/complete` or a relay session-complete marker therefore closes every open document group while a direct Wi-Fi heartbeat still reports pages pending. The group's tag card appears, and resolving it stages a PDF without the late pages: the S-123 symptom through another entry. Reachability today is narrow: the current iOS and Android companions implement `sessionComplete()` in their transports but no longer call it (the phone Finish was removed), so only an older companion build or the headless E2E harness reaches these paths. The three guard sites still state one rule three different ways.
- **Would confirm it:** On unpatched code with the LAN listener, send page 1 of a group, a direct heartbeat with one page pending, then `POST /session/complete`. Confirmed if the group enters `completedDocGroups` (its tag card appears) before the zero heartbeat. Repeat through a relay session-complete marker in the FileRelay test driver with a positive direct heartbeat.
- **Would clear it:** Both phone-initiated paths hold open groups until every transport reports zero, as Finish does, and refuse the completion so the phone retries, while an already-drained phone is completed at once.
- **Status:** `fixed` (2026-12-10, `W49.proc-s222-verify`). Confirmed by a failing LAN test on unpatched code; both phone-initiated completions now refuse while `phonePendingActive`, as Finish does, and the phone retries.

### S-223 · A CSV vocabulary import with one stray quote silently imports nothing

- **Raised:** 2026-12-08 · `W49.proc-arch-review` · Claude Fable 5.1 source review of `4f0cb1b61..a315ac36d`. Class 5 silent failure introduced by the S-214 fix (`6222965b7`).
- **Where:** `VocabularyImport.csvFields` in ProcessorCore returns nil for an unterminated quote or for text after a closing quote; `TagVocabularySheet.load(from:)` in `SettingsOutputTab.swift` then returns on an empty list with no message, as it already did for a file that is not UTF-8.
- **Suspected behaviour:** Before the fix a `.csv` with an unbalanced quote imported its comma-split tokens. Now the same file yields an empty list, the editor keeps its old text, and the sheet says nothing. The historian chooses Import from CSV…, picks the file, and nothing visible happens. The unit tests pin the empty result as intended, but the sheet has no way to say why.
- **Would confirm it:** Drive the sheet's loader with `Labor,"unfinished` and with a Latin-1 file on unpatched code. Confirmed if the editor text is unchanged and no message or hint appears.
- **Would clear it:** The sheet reports the refusal and where it is (the field or line), or falls back to a plain-text split with a notice; a well-formed CSV still imports exactly as the S-214 tests require.
- **Status:** `fixed` (2026-12-10, `W49.proc-s223-verify`). A refused vocabulary import now says why and on which line, in a hint under the editor that clears on the next edit or import; well-formed CSVs import as the S-214 tests require.

### S-224 · Phone uploads stop while the session cannot be saved, and the banner says to wait

- **Raised:** 2026-12-08 · `W49.proc-arch-review` · Opus 5.5 companion reader, confirmed by Fable 5.1 grep, source review of `4f0cb1b61..a315ac36d`. Class 5 on both companions, from the S-187 fix (`161fdc33f`).
- **Where:** iOS `CaptureViewModel.pumpUploads`, `trySendSegmentComplete`, `removeConfirmed` and `resumeSavedWork`; Android `CaptureViewModel.pumpUploads` (`if (savedSession?.containsPhoto(item) != true) return`), `segmentsWaitingForSave`, `retirementsWaitingForSave`, `resumeSavedWork`; Android `SessionStore.clear` and `preserveUnreadableManifest`; the "Session not saved to this phone" banner in both `CaptureScreen` files.
- **Suspected behaviour:** Save-before-send now gates every upload, segment signal and JPEG retirement on the photo being in the last successful save. While saves keep failing, nothing uploads and nothing is sent, yet the only message is the old banner: "Photos are safe; keep the app open." The operator waits for a transfer that cannot happen and the Mac shows "Waiting for the phone to send N more photo(s)." On Android, when the damaged session file cannot be moved aside, `preserveUnreadableManifest` fails every save and `SessionStore.clear` returns early, so even Clear does not recover; the Clear step still resets `sessionNotSaved`.
- **Would confirm it:** On unpatched code, make the session writer fail (a read-only or full scratch state directory on the simulator and emulator), capture a page, and watch the upload queue and heartbeat. Confirmed if the page never uploads while the banner shows the keep-the-app-open text. On Android also make the set-aside move fail and press Clear.
- **Would clear it:** The companions say that uploads are paused until the phone can save again (and why), retry the save, and Clear always recovers; a normal save failure that heals still resumes every held upload and signal.
- **Status:** `fixed` (2026-12-10, `W49.comp-s224-verify`). Confirmed on unpatched Android (Robolectric, read-only files folder: the page never sent while the banner said only to keep the app open) and by a second model's code reading on both companions. Both banners now say new photos wait until the phone can save; Clear deletes an unreadable manifest even when it cannot be set aside and keeps the warning while a file is left. The Clear half was partly cleared: a folder that refuses the rename refuses the delete too, and the retry recovers once it heals.

### S-225 · A failed Android camera shot is reported only on a status line that the next upload overwrites

- **Raised:** 2026-12-08 · `W49.proc-arch-review` · Opus 5.5 companion reader, confirmed by Fable 5.1 grep. Class 1 drift between the companions after the S-194 fix (`6d184f890`) gave iOS a blocking alert.
- **Where:** Android `CaptureViewModel.reportCaptureError` (`statusMessage = message`), overwritten by `statusMessage = uploadSummary()` when any upload settles and by the next `addDocumentPhoto`; iOS `CaptureScreen`'s "Photo not captured" alert.
- **Suspected behaviour:** When CameraX fails a shot, Android shows "Capture failed — please retake" on the status line. Pages stream constantly, so the next completed upload replaces the line within seconds and the operator can turn the page without noticing that a photograph of an irreplaceable document was never taken. iOS stops the operator with an alert for the same event.
- **Would confirm it:** On the unpatched emulator, inject a capture error with an upload in flight and watch the status line; confirmed if the error text is gone before the operator could act on it, with no other indication.
- **Would clear it:** Android blocks on a missed capture the way iOS does (a dialog or a persistent error state that the operator dismisses), and a normal shot still clears the status.
- **Status:** `fixed` (2026-12-10, `W49.comp-s225-verify`). Confirmed on unpatched code (Robolectric, Cloud pairing): the failure text was replaced by an empty status line as soon as the in-flight upload settled. Android now holds a failed shot in `captureError` and shows a blocking "Photo not captured" dialog that only OK dismisses, as iOS does.

### S-226 · A page missing at relaunch stays in the Cloud segment roster, so the Mac waits for it forever

- **Raised:** 2026-12-08 · `W49.proc-arch-review` · Opus 5.5 companion reader. Class 1 gap beside the S-190 fix (`82c84415b`), which amends rosters only on explicit delete or reassign.
- **Where:** iOS `CaptureQueue.restore` (reports `missing` but does not touch `endedSegments`); Android `SessionStore.loadSession` (`if (!f.exists()) continue`); `withdrawFromEndedSegment` on both; Mac `FileRelayReceiver`'s roster deferral (`deferIt = seqs.contains { processed[key(group, $0)] == nil }`).
- **Suspected behaviour:** If an unconfirmed page's JPEG is gone when the phone relaunches, its seq remains in the saved End-segment roster. The phone still sends the segment signal, but over Drive the Mac defers the segment until that seq arrives, which it never does. The tag card for the group only appears when Finish force-completes it, and the phone's segment tags may never be applied.
- **Would confirm it:** On unpatched code, end a segment with one page still pending, remove that page's JPEG from the scratch session folder, relaunch, and scan the relay store with the FileRelay driver. Confirmed if the segment stays deferred after every surviving page has arrived.
- **Would clear it:** Restore withdraws missing pages from the roster (as delete does) or the Mac accepts a roster whose missing seqs are known lost, and an intact roster still waits for its pages.
- **Status:** `fixed` (2026-12-10, `W49.comp-s226-verify`). Confirmed on unpatched code: the iOS queue's post-restore marker still listed the lost seq, and the real `FileRelayReceiver` deferred the segment after the surviving page arrived (`FileRelayTestDriver` case `S-226 missing at relaunch`); Android never amended the saved roster. Restore on both companions now withdraws an unconfirmed page whose photo is gone, as delete does; the S-190 intact-roster control stays green.

### S-227 · The Mac says "N more photo(s)" when the phone is only retrying an End-segment signal

- **Raised:** 2026-12-08 · `W49.proc-arch-review` · Opus 5.5 companion reader. Class 1 wording drift after `be070cba2` and `161fdc33f` made the reported count at least 1 while an ended segment is unacknowledged.
- **Where:** iOS `reportableHeartbeatCount` and Android `sendStatusReport` (`max(heartbeatCount, endedSegments.isEmpty ? 0 : 1)`); Mac `LiveCaptureView`'s "Waiting for the phone to send \(count) more photo(s)." lines.
- **Suspected behaviour:** With no photos left on the phone and one segment signal still being retried, the Mac reads "Waiting for the phone to send 1 more photo(s)." Holding Finish is right; the operator is told to look for a photograph that does not exist.
- **Would confirm it:** On unpatched code, send a heartbeat whose count comes only from a pending segment signal (the protocol has no field that distinguishes it) and read the Mac's wait text.
- **Would clear it:** The heartbeat carries, or the Mac infers, that the hold is a segment signal, and the text says so ("waiting for the phone to confirm a segment").
- **Status:** `fixed` (2026-12-10, `W49.comp-s227-verify`). Confirmed on unpatched code by the `FileRelayTestDriver` case `S-227 wait text names a pending segment signal` (a count of 1 read "1 more photo(s)"). The Mac now infers the only ambiguous count: at 1 Finish says "Waiting for the phone to send its last photo or confirm an ended segment.", above 1 "N more photos"; the hold is unchanged.

### S-228 · An uploaded page can linger on Android after a failed delete

- **Raised:** 2026-12-08 · `W49.proc-arch-review` · Opus 5.5 companion reader. Class 1 difference introduced by `c5d6176df`.
- **Where:** Android `CaptureViewModel.removeConfirmed` (`if (item.id in deletingItems) return`) and `requeueAfterKeptDelete` (`if (!requiresDeleteConfirmation(items[i])) return`); compare iOS `performDelete`, which calls `removeConfirmed` on the latest item when a delete fails.
- **Suspected behaviour:** A page's upload finishes just before the operator confirms "save to gallery, then delete", and the gallery copy fails. The page is on the Mac, but its thumbnail and JPEG stay on the phone until the next launch; nothing retries the retirement.
- **Would confirm it:** On the unpatched emulator, confirm the delete of a page whose upload lands first and make the gallery save fail; confirmed if the page remains listed with its JPEG on disk after the delete is refused.
- **Would clear it:** The refused delete falls through to ordinary retirement when the page is already confirmed, as on iOS.
- **Status:** `fixed` (2026-12-10, `W49.comp-s228-verify`). Confirmed on unpatched code by `CaptureDeleteRaceTest.failedGalleryCopyRetiresAPageTheMacConfirmedMeanwhile` (Robolectric, the real delete and upload coroutines against an in-process Drive relay, rather than the emulator): the upload's receipt landed while the delete waited, the gallery copy failed, and the page and its JPEG stayed. A refused delete of a page the Mac has confirmed now retires it through `removeConfirmed`, as iOS `performDelete` does, and says the Mac already has it.

### S-229 · Android can resend held segment signals in a different order from the one the segments ended in

- **Raised:** 2026-12-08 · `W49.proc-arch-review` · Opus 5.5 companion reader; the triggering sequence is reconstructed, not run. Class 1 difference after `161fdc33f`.
- **Where:** Android `resumeSavedWork` (sends `segmentsWaitingForSave` in save-gate order); iOS sends in the order the segments ended, which the Mac relies on to show tag cards in order.
- **Suspected behaviour:** Segment B ends and waits for its save; before that save lands, the operator deletes a page from the earlier segment A, which re-queues A's signal behind B. Android then sends B before A, so the Mac's tag cards appear out of order.
- **Would confirm it:** On unpatched Android, hold the save, end B, delete a page from A, release the save, and record the order of segment markers written to the scratch relay store.
- **Would clear it:** Held signals go out in segment-end order on both companions.
- **Status:** `fixed` (2026-12-10, `W49.comp-s229-verify`). Confirmed on unpatched code by `AoaCaptureRecoveryTest.heldSegmentSignalsSendInTheOrderTheSegmentsEnded` (Robolectric, the real queue over a synthetic USB accessory, saves refused by a read-only app folder): B ended while saves failed, deleting A's last unsent page made A's signal wait behind B's, and once a save landed the Mac received `[gB, gA]`. Android `resumeSavedWork` now walks `endedSegments` (segment-end order), as iOS already did; the Mac receives `[gA, gB]`. Over Wi-Fi and Drive the held signals are still sent concurrently once launched, as before, so their arrival order is not strictly guaranteed there.

### S-230 · Notes' inline Quality menu draws its chevron before the stars, against the list's right edge

- **Raised:** 2026-12-08 · `W50.rc2-notes-s221-verify` · Claude Opus 5.5, from the off-screen VM shots of the note list at 1134 × 700 and 1440 × 900.
- **Where:** `QualityInlineMenu` in `ArchiveNotes/macOS/Sources/ArchiveNotes/Views/QualityControl.swift` (`.menuStyle(.borderlessButton)`, label `HStack { Text, Image(chevron.down) }` with `.frame(maxWidth: .infinity, alignment: .leading)`).
- **Suspected behaviour:** The code asks for the rating and then a small chevron, aligned left in the cell ("★★★ ⌄"). The VM draws "⌄ ★★★" and "⌄ —", pushed to the cell's right edge, at both column widths. The borderless menu appears to lay its label out as an image and a title of its own and ignore the label's frame. The column then reads as a row of chevrons beside the Tags.
- **Would confirm it:** On unpatched code, take the VM shot of the note list with the fixture's rated and unrated notes and read the Quality cells. Confirmed if the chevron comes first or the content is not at the cell's left.
- **Would clear it:** The cell draws the rating first and the chevron after it, from the left edge of the column, and the Inline Quality test still opens the menu.
- **Status:** `fixed` (2026-12-08, `W50.rc2-notes-s230-verify`). Confirmed on unpatched code in the off-screen VM by the new `QualityCellLayoutUITests`, which reads the window's pixels in each Quality cell: twice, the plain note's cell drew the chevron (5 pt tall) and then the dash, starting 41 pt in from the column's left edge, and the menu's element was 34 pt wide. The menu now uses the button style with a plain button, which draws the label as written; the label's children are combined so the menu stays one element. Patched, all three fixture notes draw the rating then the chevron 9 pt from the column's left ("★★★ ⌄", "— ⌄"); the Inline Quality test and both `ListColumnsFitUITests` pass.

### S-231 · Processor's first-run Skip test cannot find the interview's model download rows

- **Raised:** 2026-12-08 · `W50.rc2-proc-s218-verify` · Claude Opus 5.5, from two off-screen VM runs (patched and unpatched `9393dd17a`).
- **Where:** `ProcessorUITests/testFirstRunSkipDownloadsNothingAndServerIsInAdvanced` and the general interview's local-model rows (`-APUITestGeneralInterview -APUITestManagedOCR -APUITestFreshReader`).
- **Suspected behaviour:** Both runs failed at the first assertion, "the interview offers the page readers", because `ap.generalInterview.download.qwen35-9b` never appeared within 10 s. No source file assigns an `ap.generalInterview.download.` identifier any more. So either the interview no longer offers the page-reader downloads, which would be a regression, or the rows lost their identifiers and the test is stale. Either way the test checks nothing past its first line, including Skip's "downloads nothing" promise.
- **Would confirm it:** On unpatched code, in the off-screen VM, open the general interview with the test's arguments, take a shot, and read whether page-reader download rows are offered. Confirmed if they are missing, or present without the identifier the test needs.
- **Would clear it:** The interview offers the rows under that identifier and the test passes.
- **Status:** `fixed` (2026-12-08, `W50.rc2-proc-s231-verify`). The test was stale, not the app. W52.ux-processor-calm (2026-12-06) deliberately replaced the interview's per-model download rows with the three-card Quick Start, whose "Higher Accuracy on this Mac" card names the recommended reader and its size ("Downloads Qwen3.5 9B … 6 GB download") and starts that download only on Save. That commit removed the only source of `ap.generalInterview.download.*`, and it also removed the "is in Settings › Advanced" line. The off-screen VM shot of unpatched app code shows the Quick Start with no download rows. A separate Claude Sonnet 5.5 review of that commit and the current view agreed. Both first-run tests now drive the Quick Start: Skip with the Higher Accuracy card chosen starts no download, leaving Apple Vision and No tagging, and the server switch is still in Advanced. Save with that card starts only the Qwen3.5 9B download and makes it the Reader. All three first-run tests pass in the VM.

### S-232 · Processor's Setup summary shows a cloud Reader and LLM tagging behind the first-run Quick Start

- **Raised:** 2026-12-08 · `W50.rc2-proc-s231-verify` · Claude Opus 5.5, from the off-screen VM shot `processor-first-run-skip-higher-chosen` (`-APUITestGeneralInterview -APUITestManagedOCR -APUITestFreshReader`).
- **Where:** the main window's Setup summary (Process Files sidebar) before the Quick Start is answered; `GeneralInterviewView.startWithAppleVision` runs only on Save or Skip.
- **Suspected behaviour:** With no reader stored, the summary behind the Quick Start reads "Reader: Gemini · Gemini 3.8 Flash" and "Tagging: Automatic (LLM)". A fresh setup starts with Apple Vision and No tagging (owner, 2026-11-23), so a new user's first view of the app shows a paid cloud reader. If a run can start before the sheet is answered, it might also use that reader.
- **Would confirm it:** On unpatched code in the VM, open the app with fresh reader keys and read the summary while the Quick Start is up. Then check in code what `ReaderChoice.current()` resolves to with no keys, and whether anything can start a run before the sheet is answered. Confirmed if the summary names a reader other than Apple Vision.
- **Would clear it:** The summary reads Apple Vision and No tagging from first launch, before any answer.
- **Status:** `confirmed` and fixed by `W50.rc2-proc-s232-verify` (2026-12-09): on unpatched code in the VM the summary behind the Quick Start read "Gemini · Gemini 3.8 Flash" (mechanism confirmed by a separate Claude Sonnet session); the app now applies Apple Vision and No tagging at launch where no reader was ever stored, and a VM test asserts the summary before any answer.

### S-233 · Notes' Zotero inspector section shows its empty state for a pass on each note change

- **Raised:** 2026-12-09 · `W50.rc2-uitest-drift-notes` · Claude Opus 5.5, from the off-screen VM run of `TransientStateUITests/testCommonTransitionsShowNoTransientState`.
- **Where:** `NoteZoteroInspector` in `ArchiveNotes/macOS/Sources/ArchiveNotes/Zotero/NoteZoteroInspector.swift`, which `NoteMetadataInspector` rebuilds per note with `.id(item.id)`. `refs` starts empty and is filled only in `.task(id: model.itemsGeneration)`.
- **Suspected behaviour:** Clicking from one note to the next, the recorder saw the Zotero section go from six elements to one and back to six ("an.zotero value: step 1 of 2: 1 elements (6 before, 6 after)", and the matching structure finding). The one element fits the "+ Attach Zotero reference…" link that the empty `refs` draws before the task loads the note's references. A user would see the Zotero block blink to the attach link on a note change. The same transition was clean in the Part 8 run, and the arrow-key note changes were clean in this one, so it shows on some runs only.
- **Would confirm it:** On unpatched code, run the transient test's note-change transitions in the off-screen VM several times, and record the screen (`TRANSIENT_VIDEO=1`) to see whether the attach link is drawn. Confirmed if the empty state is drawn between two notes that both have references.
- **Would clear it:** The section draws the next note's references, or nothing, without the attach link in between, and the transient test passes with the S-233 known issue removed.
- **Status:** `fixed` (2026-12-09, `W50.rc2-notes-s233-verify`). Confirmed on unpatched code in the off-screen VM in 3 of 3 runs, with a Zotero link on the clipboard. Claude Sonnet 5.5 checked the log separately and confirmed it. The six elements were the editor's "Zotero link on clipboard" banner plus the inspector's attach link. The fixture notes carry no references, so the one element left in between was that link. The banner was keyed to the selection, so it vanished from the click until a second read of the new note landed. An earlier test left a link on the clipboard, which is why only some runs showed it. The banner now follows the note the pane shows, and the inspector starts from the references read with the body (`NotesModel.zoteroSnapshots`). The transient test puts a link on the clipboard itself and passed 5 of 5 runs with the known issue removed. [Regression tests](../ArchiveNotes/macOS/Tests/ArchiveNotesTests/NoteZoteroSnapshotTests.swift), [transient test](../ArchiveNotes/macOS/Tests/ArchiveNotesUITests/TransientStateUITests.swift).

### S-234 · Escape does not close Notes' glyph-button popovers (Round-up explanation, search options)

- **Raised:** 2026-12-09 · `W50.rc2-uitest-drift-notes` · Claude Opus 5.5, from off-screen VM runs of `NotesGUITests/testW9_RoundupInspectorAndFilter` and the Part 5 run of `NotesE2SearchTests/testHistoricalSpellingOptionRerunsSearchWithOriginalExcerpt`.
- **Where:** the Round-up note's ? button in `NoteMetadataInspector.roundupSection` (`.buttonStyle(.borderless)` with `.popover`), and the search field's options button that opens the Historical Spelling Folding popover.
- **Suspected behaviour:** With the Round-up explanation open, Escape left it open for 5 s, and the test went on only after closing it with its ? button. In the Part 5 search run, the options popover also stayed open after Escape. This matches Reader's S-219: a borderless glyph button takes no focus and the popover holds no field, so the popover never becomes key and Escape goes to the window behind it. A keyboard user cannot dismiss either popover the usual way.
- **Would confirm it:** On unpatched code in the off-screen VM, open each popover, record which element has focus, and press Escape. Confirmed if the popover stays open. Have a separate model confirm the mechanism.
- **Would clear it:** Escape closes both popovers. The Round-up test then passes with its S-234 `XCTExpectFailure` and fallback close removed.
- **Status:** `confirmed` and fixed by `W50.rc2-notes-s234-verify` (2026-12-09): on unpatched code in the VM both popovers stayed open after Escape (focus on the search field, and on a list cell); Escape now closes both, and both tests assert it.

### S-235 · Notes' Note options disclosure reports a frame 24 pt left of its chevron, and may lack an accessibility action

- **Raised:** 2026-12-09 · `W50.rc2-uitest-drift-notes` · Claude Opus 5.5, from four off-screen VM runs of `NotesGUITests/testW9_RoundupInspectorAndFilter` with window screenshots.
- **Where:** `NoteMetadataInspector.noteOptionsSection`, a SwiftUI `DisclosureGroup` in the inspector. It is the same kind of control as S-217's Advanced Connection disclosure, which `W50.rc2-notes-s217-verify` replaced in Settings only.
- **Suspected behaviour:** The accessibility tree reports the whole disclosure (`an.detail.noteOptions.heading`, a disclosure triangle) at x 1388, 95.5 × 13 pt, while the inspector's scroll view starts at x 1400 and the chevron is drawn at about x 1414. Clicks at the reported frame's centre, its leading edge, its trailing edge and 8 pt before it left it collapsed (value 0). Only a click aimed from the inspector's own edge opened it. A VoiceOver user's cursor would sit outside the control, and the control may offer no Press action, as S-217's did.
- **Would confirm it:** On unpatched code in the off-screen VM, read the disclosure's accessibility frame and actions with the guest agent's Accessibility grant, and try to expand it through the accessibility action alone. Confirmed if the frame misses the drawn chevron or no action expands it. Have a separate model confirm.
- **Would clear it:** The frame covers the drawn chevron and label, and the accessibility action shows the Round-up toggle. Then the Round-up test can click the element itself again.
- **Status:** `cleared` — not reproduced by `W50.rc2-notes-s235-verify` (2026-12-09): the triangle offers AXPress, which showed the Round-up toggle, and its frame covers the drawn chevron and label. [`evidence/notes/W50.rc2-notes-s235-verify.md`](evidence/notes/W50.rc2-notes-s235-verify.md)

### S-236 · Two quick item-field saves in a secondary workspace archive can reach its search index out of order

- **Raised:** 2026-12-09 · `W50.rc2-reader-s151-verify` · Claude Opus 5.5 adversarial review (code reading).
- **Where:** the `userItemFieldsRevision` sink in `NavigationModel+Workspace.swift` (`startWorkspaceArchive`), which calls `entry.indexer.syncUserFields` from a new `Task` per change; compare `NavigationModel.syncItemFieldsToIndex`, which runs one sync at a time and queues the next.
- **Suspected behaviour:** Each sync reads the corrections from disk and then stores them through separate database calls. Two saves in quick succession start two overlapping syncs. The first can read the older value and store it after the second has stored the newer one, so the Item fields column and search show the older correction until the next change or pass. The primary archive's lane is serialized and is not affected.
- **Would confirm it:** In a scratch two-archive workspace, hold the first sync between its disk read and its store, save a second correction, and let the second sync finish before releasing the first. Confirmed if the secondary archive's column or search keeps the first value. Keep a primary-archive control.
- **Would clear it:** The final column and search show the second correction.
- **Status:** `fixed` (2026-12-10, `W50.rc2-reader-s236-verify`). Confirmed on unpatched code in a scratch two-archive workspace in 2 of 2 iterations: the secondary archive kept the earlier correction in its column and in search, and the primary control kept the later one. Claude Sonnet 5.5 checked it separately and confirmed it. Each workspace archive now runs one correction sync at a time and queues the next (`NavigationModel.syncWorkspaceItemFields`). [Test](../ArchiveReader/macOS/Tests/ArchiveReaderTests/WorkspaceItemFieldSyncOrderTests.swift).

### S-237 · Two byte-distinct, canonically equivalent paths can share one search preview line

- **Raised:** 2026-12-09 · `W50.rc2-reader-s152-verify` · Claude Opus 5.5 adversarial review (code reading).
- **Where:** `ContentIndex.RankedSearch.snippets` and `snippetMap`, `NavigationModel.ftsSnippets`, `SnippetFill.queued` and `filledSnippetPaths` (all keyed by `String` path).
- **Suspected behaviour:** After S-152, the two spellings of `Café.pdf` are listed separately, but Swift `String` keys treat them as one. The second row can show the first row's keyword-in-context preview, and its own fill request is skipped as already queued. Nothing traps: the maps are built by subscript and the workspace merge keeps the first entry.
- **Would confirm it:** With the S-152 fixture (two spellings, different bodies), run a query both match and read each row's `searchSnippet(for:)`. Confirmed if both rows show the same preview text.
- **Would clear it:** Each row shows the preview from its own body.
- **Status:** `fixed` (2026-12-10, `W50.rc2-reader-s237-verify`). Confirmed on unpatched code with the S-152 fixture: the real `Café.pdf` row showed the twin's preview ("a single sharedterm here, … in the other spelling"). Claude Sonnet 5.5 checked the log and the unpatched source separately and confirmed it. The previews (`RankedSearch.snippets`, `ContentIndex.snippets`, `ftsSnippets`), the fill queue (`SnippetFill.queued`), the filled set the table reloads and the workspace merge are now keyed by `UTF8Key`. Each spelling shows its own preview, whether the search gives it or the row fills it in. [Test](../ArchiveReader/macOS/Tests/ArchiveReaderTests/ByteDistinctSearchPathTests.swift). The same collision in classifications, format status and item fields: S-242.

### S-238 · Combined Segment Export does not check its sources again when Save is pressed

- **Raised:** 2026-12-09 · `W50.rc2-reader-s156-verify` · Claude Opus 5.5 adversarial review (code reading).
- **Where:** `SegmentPDFExport.assemble` builds the list-export `Draft` without `sourceVerification`; `SegmentExportSheet` calls `publish(draft, parent:, name:)` with no `beforePublish` check. Compare Manual Review's `verifyReviewSources`, which re-reads tags and hashes at publish and refuses with `changedInput`.
- **Suspected behaviour:** After S-156 the companion reflects the Finder tags and bytes as they were when the sheet prepared the export. A tag or byte change made while the sheet is open, before Save, is still published as the old facts without a warning.
- **Would confirm it:** Prepare a list export of two scratch segments, re-tag one on disk, then publish the same draft to a scratch folder. Confirmed if the published companion carries the old tags and no refusal is raised.
- **Would clear it:** Publishing refuses with a clear message, or the published companion carries the current tags.
- **Status:** `fixed` (2026-12-10, `W50.rc2-reader-s238-verify`). Confirmed on unpatched code: drafts prepared before a re-tag, a re-colour and a byte rewrite of a scratch segment were each published with no refusal, so their companions carried the tags and SHA-256 read at preparation. Claude Sonnet 5.5 checked the log and the unpatched source separately and confirmed it. The list export now records each source's file identity, size, SHA-256, Finder tags and label, item-field corrections and (adopted roots) catalogue page revisions, and `SegmentExportDestination.publish` checks them again before staging and just before publishing (`SegmentPDFExport.verifySources`, as Manual Review's `verifyReviewSources` does). A change refuses with "“<file>” changed after this export was prepared. Nothing was saved. Prepare the export again." [Test](../ArchiveReader/macOS/Tests/ArchiveReaderTests/SegmentPDFExportTests.swift).

### S-239 · The app's page-quad correction refused a Vision quad found at confidence 0.99

- **Raised:** 2026-12-09 · `W46.measure-review` pass 22 · from `newspaper-quad-fallback.md` (W52.newspaper-quad-fallback-noquad, bench replay of the app's rule).
- **Where:** the Processor's newspaper photograph route: Vision document segmentation finds the page quad (confidence ≥ 0.5) and the app's correction accepts it when the corrected page is at most 2× the page; on clipping n033 of `W46.layout-photo-newspapers` the detector reported the quad at 0.99, the bench's reproduction of the rule marks it `found`, yet the app's plan dump shows the correction refused it and read the page whole (`ArchiveProcessor/segbench-results/newspaper-quad-fallback.md`, the clipping table and its §Scope "cause not traced").
- **Suspected behaviour:** a near-full-frame quad passes the confidence gate but is refused by the correction step (a size, aspect or edge-margin check the bench's reproduction does not model), so a photographed clipping that fills the frame loses the quad plan that the same rule grants to 18 of 19 of its neighbours.
- **Would confirm it:** run the app's quad step (the plan dump the bench compared against) on the cached n033 quad JSON kept for `W46.newspaper-recheck-human` and on a synthetic near-full-frame quad; confirmed if the correction refuses a quad whose corrected size is within 2× the page.
- **Would clear it:** the refusal is a documented rule (for example a minimum margin) that the bench's reproduction omitted; then the bench rule is corrected instead.
- **Status:** `cleared` (2026-12-12, `W50.rc2-proc-s239-verify`). The unpatched headless app plan (baseline `9ca10d6e2`) returned `geometry` on a digest-verified scratch copy of n033. Codex GPT-6.2 Sol ran the app’s decoder and quad step: Vision gave the same corners at 0.99 on the stored-pixel decode and 0.00 on the app’s upright thumbnail decode. The app returned at the 0.5 confidence guard, before Core Image. The cached corners rendered at 1,940 × 2,747 (1.062× image area) and a synthetic near-full-frame control at 1,918 × 2,594 (0.991×). GPT-6.1 Sol independently checked the source and reproduction evidence. The [corrected benchmark](../ArchiveProcessor/segbench-results/newspaper-quad-fallback.md) uses the upright decode for clipping confidence and the app plan for acceptance. All four recorded fallbacks were below 0.5 on that decode. The underlying reason Vision assigns different confidence to the two decodes is unknown.


### S-240 · A one-photo run warns that its printed note links may be wrong because PDF page 1 could not be read

- **Raised:** 2026-12-10 · `W50.rc2-uitest-drift-processor` · Claude Opus 5.5, an off-screen VM run (macOS 27.2) of `NamesEstimateJourneyUITests.testRepeatedAddListsThePhotoOnce` (`PROCESSOR_JOURNEY=namesestimate`).
- **Where:** the printed note-link pass after a Process Files run (`PDFNoteLinkWriter`, reported through `noteLinkWarnings` in `OCR/OCRProcessor+Pipeline.swift`). The input is one synthetic PNG letter read by the guest-loopback stand-in gateway; the output is `check-photo.pdf` (image page + text page).
- **Suspected behaviour:** the run ends `Done. 1 succeeded, 0 failed. ⚠️ Printed note links may be incomplete or go to the wrong note in 1 output PDF (check-photo.png: PDF page 1 could not be read). Re-run it to try again.` A freshly written photo PDF, with no printed notes at all, should give no link warning; this one tells the user to re-run a good output.
- **Would confirm it:** on unpatched code, process one scratch PNG to a scratch folder (the journey's stand-in gateway, or Apple Vision) and read the status line and log; confirmed if the note-link warning names page 1 of the new PDF.
- **Would clear it:** the warning does not appear on a plain photo output (the VM run was a stale or fixture-only path), or page 1 is genuinely unreadable for a documented reason the warning should keep.
- **Status:** `cleared` (2026-12-10, `W50.rc2-proc-s240-verify`), with a hardening fix. The warning is true in the VM: a standalone probe of the note-link raster and Vision calls showed `.accurate` text recognition throwing `unknownError` on all 4 runs in the macOS 27.2 guest (no Neural Engine), while `.fast` worked, so `PDFNoteLinkWriter.linkedCandidate` could not read page 1 and said so. On the host the same probe read the page in 10 of 11 runs, so a fresh photo PDF gets no warning on a Mac. Claude Sonnet 5.5 traced the code separately and found no other path that names page 1 (not refuted). The one host failure (a transient e5rt error under Neural Engine load) would have shown the same "re-run" warning, so the pass now reads a page a second time after a throw before naming it unread ([check](../ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/TextLayerNoteLinkTests.swift), "S-240"). The journey expects the note-link notice only where the guest's accurate Vision fails; the VM limit is in `ops/gui/README.md` §3.

### S-241 · The File tags sort orders rows by tokens the column does not show

- **Raised:** 2026-12-10 · `W50.rc2-reader-s215-verify` · Claude Opus 5.5, off-screen VM run (macOS 27.2) of `NavigationUITests.testFileTagsHeaderSortsBothWays` on the GUI fixture, identical on the patched and unpatched sort.
- **Where:** `ArchiveReader/macOS/Sources/ArchiveReader/Core/ArchiveFile.swift` (`subjectsSortKey`, from `subjectDisplay` → `DocumentTags.topicalTags`) against the cell's `file.subjects` (`AppKitTableView+Coordinator.swift`, the tags cell).
- **Observed behaviour:** sorting by File tags put the three rows that show “Add tags…” between tagged rows in both directions, not last, and put OCR Failed before Medieval Records and DP chapters after both. `topicalTags` drops the date, read-state and item-type tokens but keeps the quality token (`P8`, `Q1`), which `subjects` drops. Possibly other tokens differ too, so the sort reads text the column does not show. [Screens](evidence/reader/W50.rc2-reader-s215-verify.md#the-file-tags-column-in-the-vm).
- **Would confirm it:** on unpatched code, build rows from the fixture's tags (`ArchiveReader/scripts/make-gui-fixture.sh`) and compare each row's sort key with the cell's chips. Confirmed if a sort key contains a token the cell hides, or if a row with no chips gets a non-nil key.
- **Would clear it:** every key equals the cell's chips joined, and the observed order follows from them (for example, the guest's tags differ from the script's).
- **Status:** `fixed` (2026-12-10, `W50.rc2-reader-s241-verify`). Confirmed on unpatched code by a unit test on the fixture's tags. The key kept the quality token (`P9`) and the Finder-label colour token (`Red`, `Purple`), and it put demoted tokens in a different order. Claude Sonnet 5.5 read the code separately and confirmed it. The sort now joins the cell's chips (`ArchiveFile.subjects`), so the rows showing "Add tags…" sort last. [Test](../ArchiveReader/macOS/Tests/ArchiveReaderTests/LibrarySortDecoratedTests.swift).

### S-242 · Two byte-distinct, canonically equivalent paths can share one classification, format status and item-field set

- **Raised:** 2026-12-10 · `W50.rc2-reader-s237-verify` · Claude Opus 5.5 adversarial review (code reading).
- **Where:** `ContentIndex.itemFields(for:)`, `classifications(for:)` and `formatFlags(for:)` and their `ContentIndexer` wrappers (`formatStatuses`) (String-keyed maps, `wanted = Set(paths)`), merged through `NavigationModel.workspaceIndexValues` and read by `ArchiveFile.path`.
- **Suspected behaviour:** As S-237 was for previews: with both Unicode spellings of `Café.pdf` listed, Swift `String` keys treat them as one, so one row can show the other's classification, PDF format status or item fields (title, sender, corrections) in its columns and Inspector. Nothing traps.
- **Would confirm it:** With the S-152 fixture (two spellings, different index rows), give each a different classification and item fields and read each row's values. Confirmed if both rows show the same values.
- **Would clear it:** Each row shows its own values.
- **Status:** `fixed` (2026-12-10, `W50.rc2-reader-s242-verify`). Confirmed on unpatched code with the S-152 fixture: given "Document Start", "Real Title" and a readable PDF, the real `Café.pdf` row showed the twin's "Continuation", "Twin Title" and unreadable status, was listed by the needs-attention filter, and the Item fields sort held one entry for the two rows. The index itself returned one entry for both spellings. Claude Sonnet 5.5 checked the log and the unpatched source separately and confirmed it. `ContentIndex.itemFields`, `classifications` and `formatFlags`, their `ContentIndexer` wrappers, the model's maps, the needs-attention sets of `SortMarks` and `RuleContext` and the Item fields sort text are now keyed by `UTF8Key`. [Test](../ArchiveReader/macOS/Tests/ArchiveReaderTests/ByteDistinctSearchPathTests.swift). The same collision in the flag set and the Container cells: S-243.

### S-243 · Two byte-distinct, canonically equivalent paths can share one flag and one Container cell

- **Raised:** 2026-12-10 · `W50.rc2-reader-s242-verify` · Claude Opus 5.5 adversarial review (code reading).
- **Where:** `FlagStore.flagged` (`Set<String>`), read by `SortMarks.flagged` and `RuleContext.flagged`; `NavigationModel.presentationContainerRows` (`[String: ContainerRow]`), read by the Container column, its sort and the Container facet in `rowPredicate`.
- **Suspected behaviour:** As S-242 was for format status: with both Unicode spellings of `Café.pdf` listed, flagging one row shows both as flagged (and lists both under a Flagged rule), and one row can show the other's Container cell or be filtered by it. Nothing traps.
- **Would confirm it:** With the S-152 fixture, flag only one spelling and give each a different Container cell; read each row's flag, its Container cell and the Flagged rule's matches. Confirmed if both rows show the same values.
- **Would clear it:** Each row shows its own flag and cell.
- **Status:** `fixed` (2026-12-10, `W50.rc2-reader-s243-verify`). Confirmed on unpatched code with the S-152 fixture: flagging the real `Café.pdf` flagged the twin too, in `isFlagged` and a Flagged rule; toggling the twin then unflagged both; and the saved flag set kept one spelling. Two spellings in one folder resolve to the same Container cell (every input compares the names as Swift strings), but `ContainerCatalog.rows` held one row for them, so the facet counts left one out. Claude Sonnet 5.5 checked the log and the unpatched source separately and confirmed it. `FlagStore.flagged`, `SortMarks.flagged`/`containers`, `RuleContext.flagged`/`containers`, the table's flag-change check and `ContainerCatalog.rows` are now keyed by `UTF8Key`. [Test](../ArchiveReader/macOS/Tests/ArchiveReaderTests/ByteDistinctSearchPathTests.swift). Two folders whose names differ only in spelling: S-244.

### S-244 · Two byte-distinct, canonically equivalent folders can share one container context

- **Raised:** 2026-12-10 · `W50.rc2-reader-s243-verify` · Claude Opus 5.5 (code reading).
- **Where:** `ContainerCatalog.build`'s `byDirectory` and `contexts` (`[String: …]`, keyed by the joined folder path), read by `editor(forPath:)` and the detail lookup.
- **Suspected behaviour:** On a file system that holds both spellings of a folder name (a network share; APFS will not), the files of both folders are resolved against the container file, level values and warnings of whichever folder was seen first, so one folder's files can show the other's Container cell. Nothing traps.
- **Would confirm it:** With both spellings of a scratch folder, each with its own `.archivesuite/containers.json`, read each file's Container cell (a stand-in `ContainerLookup` can supply the second folder where the disk cannot).
- **Would clear it:** Each folder's files show their own folder's values.
- **Status:** `fixed` (2026-12-10, `W50.rc2-reader-s244-verify`). Confirmed on unpatched code: with two spellings of a scratch folder `Café`, the decomposed one read from a stand-in folder through a `ContainerLookup` seam (APFS cannot hold both), the composed folder's file showed the other folder's box in its Container cell, the Inspector and the editor, and the Box facet listed one box. `ContainerCatalog.build` gathered both folders under one `byDirectory` entry and resolved them with the first spelling's context; `ContainerLookup`'s file, level-map and names caches had the same string keys. Claude Sonnet 5.5 checked the log and the unpatched source separately and confirmed it. `byDirectory`, `contexts` and the three `ContainerLookup` caches are now keyed by the folder's bytes, and the Library health list breaks a spelling tie by bytes. [Test](../ArchiveReader/macOS/Tests/ArchiveReaderTests/ByteDistinctSearchPathTests.swift).

### S-245 · Eight Processor disclosures outside the Advanced tab still use the triangle assistive technology cannot press

- **Raised:** 2026-12-10 · `W49.proc-arch-review` · Claude Fable 5.1 cadence pass (code reading, confirmed by grep; Codex and Gemini were unavailable for the alternate family).
- **Where:** `DisclosureGroup(` in `Views/Settings/SettingsProcessingTab.swift` (the collection scope group in `scopeSection`, "N settings held by this collection", "Historical dates"), `Views/MigrationWizardView.swift` ("Advanced: Separate originals folder", "Unmapped source values"), `Views/OCRView.swift` (`migrationIntakeDetails`), `Views/TypedDateField.swift` (the Sent-with date's details) and `Views/LiveCaptureView.swift` ("Having trouble connecting?").
- **Suspected behaviour:** S-218 measured a SwiftUI `DisclosureGroup` triangle in the macOS 27.2 guest as an `AXDisclosureTriangle` with no actions and no writable state, so VoiceOver and Switch Control cannot open it, and `W50.rc2-proc-s218-verify` replaced the six Advanced-tab disclosures with `FormDisclosure` buttons. The same control remains in eight places in the Processor; the Processing tab's "Historical dates" settings, the collection scope picker, the Wizard's separate-originals folder and Live Capture's connection help are reachable only inside one. A user of assistive technology cannot open them. Class 1 drift: the fix covered the reported tab and not its siblings (S-217's Notes fix likewise replaced one disclosure).
- **Would confirm it:** on unpatched code, in the off-screen VM with the guest agent's Accessibility grant, run `ops/gui/vm-ax-press.swift` against Settings ▸ Processing ("Historical dates", the scope group) and Live Capture ("Having trouble connecting?") as `W50.rc2-proc-s218-verify` did for Advanced; confirmed if any is an `AXDisclosureTriangle` with no actions and no writable `expanded` state. A UITest beside `SettingsTabsUITests/testAdvancedDisclosuresAreButtonsThatOpenAndClose` that fails on unpatched code is the regression.
- **Would clear it:** each of the eight exposes a press action or a writable expanded state in the guest (a Form-row `DisclosureGroup` may differ from the Advanced tab's), or the content is reachable another way the sheet shows.
- **Status:** `fixed` (2026-12-10, `W49.proc-s245-verify`). Confirmed on unpatched `b56abf48c` in the off-screen guest: XCUITest read Processing's Historical dates and Scope disclosures as `DisclosureTriangle`s, the control S-218's `vm-ax-press.swift` probe found with no actions or writable state in the same guest (not re-probed here). All eight are now chevron buttons (`FormDisclosure`, `SheetDisclosure`, or the Sent-with heading's own `DisclosureButton`); `SettingsTabsUITests/testProcessingDisclosuresAreButtonsThatOpenAndClose` is the regression, and the Light and Dark audits pass.

### S-246 · One newspaper region crop judged "vertical" silently drops the whole page's read-poorly comparison, and each near-empty crop pays extra Vision requests

- **Raised:** 2026-12-10 · `W49.proc-arch-review` · Claude Opus 5.5 companion reader (code reading); Claude Fable 5.1 confirmed the two decisive lines in the diff.
- **Where:** `ReadQualityDisagreement.visionReading` (`if VerticalScript.marks(read) { return .failed }`) and `regionVisionText` (`case .failed: return nil`), called from `NewspaperPageReader.readRegions` and `NewspaperBatch.prepare`; `VisionClient.recognise`, which runs `VerticalScript.looksVertical` on every reading that kept 40 characters or fewer.
- **Suspected behaviour:** Since `W50.rc-proc-vertical-cjk-warning`, every plan image whose Vision reading keeps 40 characters or fewer (a headline, a caption, a folio, a picture crop) runs two text-rectangle requests and, when the geometry fires, an accurate recognize pass; `W49.proc-read-flag-newspaper-app` then sends every crop through that same client. If any one crop is judged vertical, the page's comparison is abandoned with no log line and the page cannot be flagged. The bench figures the cut rests on (0 of 10 good flagged, 0.06 s an image) came from the bench's own Vision binary (`post_read_flag_newspaper_app.py` calls `vision_guard.run(N.BIN, …)`), not this path, and the 0-of-1,335 false-alarm check for the vertical verdict ran on whole pages, never on crop shapes; a wide banner crop turned a quarter has a small frame width, which inflates `lineLength`.
- **Would confirm it:** on unpatched code, regenerate the 15 L9 plans with `NewspaperLayoutTestDriver`'s plan dump and run `ReadQualityDisagreement.regionVisionText(plan.images)` through the real `VisionClient` (no `visionOverride`); count pages that return nil, crops with `verticalColumns == true`, and the time per image. Confirmed if any page comes back nil, or the time per image is well above 0.06 s. The check sits beside the W49 block in `NewspaperLayoutTestDriver.swift` or in `scripts/test-vertical-script.sh`.
- **Would clear it:** no crop on the 15 plans (or the 19 photographed clippings) is judged vertical, and the time per image matches the bench.
- **Status:** `cleared` (2026-12-10, `W49.proc-s246-verify`). Through the app's real `VisionClient` (`scripts/segbench/region_vision_crops.sh`), no crop on the 15 L9 plans (1,043 images) or the 15 photographed clippings with a plan (368) was judged vertical, no page lost its comparison, and the time per image was 0.058 s and 0.043 s against the bench's 0.06 s. [Evidence](evidence/processor/W49.proc-s246-verify.md). The tile pass for newspapers read whole was not measured.

### S-247 · A failed disagreement escalation keeps the first reader's region text but takes the escalation's whole-page layout record, so the region comparison is lost

- **Raised:** 2026-12-10 · `W49.proc-arch-review` · Claude Opus 5.5 companion reader (code reading); Claude Fable 5.1 confirmed in `OCRCascade.resolve`.
- **Where:** `OCRCascade.resolve` (`incurredLayout = NewspaperLayoutRecord.combining(read.newspaperLayout, after: incurredLayout)` after an escalation reply with no text, then `if trigger == .disagreement { first.newspaperLayout = incurredLayout; return first }`); `NewspaperPageReader.whole` (regions 0, no `visionCheck`); `NewspaperLayoutRecord.combining` (keeps only `current.visionCheck`); `ReadQualityDisagreement.check`.
- **Suspected behaviour:** With the opt-in cascade set to escalate on a word-count disagreement: the first reader reads a newspaper in regions and its record carries a `visionCheck` for its text; the escalation reader's regions fail and it falls back to a whole-page reply with no text that does not throw. The disagreement branch then keeps the first reader's region text under the escalation's record (regions 0, no check, fallback "a region could not be read"). The region check never runs; with regions 0 the ordinary whole-page rule judges region-ordered text instead, and the row says "Whole page: a region could not be read" about text that was read in regions. Class 1: the one branch where `combining`'s assumption (the current record belongs to the text kept) does not hold.
- **Would confirm it:** in `OCRCascadeTestDriver.swift`, on unpatched code: cascade on disagreement, `visionWordsOverride` forcing the disagreement, a first result with `newspaperLayout(regions: 3, visionCheck: .init(visionText:…, readerText: text))`, an escalation stub returning text nil with a regions-0 layout; assert the resolved result keeps `regions > 0` and its `visionCheck`. Confirmed when it returns regions 0 and `visionCheck == nil`.
- **Would clear it:** the resolved result keeps the first reader's layout record, or the escalation path cannot return a text-less whole-page reply without throwing.
- **Status:** `fixed` (2026-12-10, `W49.proc-s247-verify`). Confirmed on unpatched code by the new `OCRCascadeTestDriver` case (a regions-3 first reading with a `visionCheck`, an escalation returning no text with a regions-0 record): the kept page took the escalation's record. The disagreement branch now keeps the first reader's record and adds only the escalation's requests, cost and spend IDs; `scripts/test-ocr-cascade.sh` passes.

### S-248 · Live Capture and Improve OCR pay the newspaper region Vision pass for a flag neither ever shows

- **Raised:** 2026-12-10 · `W49.proc-arch-review` · Claude Opus 5.5 companion reader (code reading); Claude Fable 5.1 confirmed by grep that nothing under `Capture/` or `ReOCR/` reads `readPoorly`.
- **Where:** `NewspaperPageReader.readRegions` (`checksReading`, set in `PageReaders.reader` for every reader but Apple Vision), reached from `LiveCaptureProcessor.ocrTask` and `ReOCRJob.reader` through `OCRProcessor.performOCRCall` with the newspaper layout on by default; the flag's only display sites are `FlaggedOCRPage`, `OCRView`, `FileItem` and `ProcessingHistory`.
- **Suspected behaviour:** Before this delta the region guard returned before any Vision work on a region-read page. Now every region-read newspaper page on these routes runs Vision over the whole plan (a median 4.4 s a page, up to 6.0 s, more with S-246's extra requests) and then drops the result: in Live Capture it is pure delay on the OCR task before the tag card. Reach is limited because most photographed clippings are read whole (the kind gate), so this is class 2 time, not a wrong output.
- **Would confirm it:** time `NewspaperPageReader(client: Fake(), checksReading: true).readRegions` against `checksReading: false` on one L9 plan in `NewspaperLayoutTestDriver`, and confirm that the Live Capture and Improve OCR result handling never reads `readPoorly`.
- **Would clear it:** either route shows or records the flag somewhere, or these call sites build the reader with `checksReading` off.
- **Status:** `fixed` (2026-12-10, `W49.proc-s248-verify`). Live Capture and Improve OCR now read with `performOCRCall(checksReading: false)`, so neither takes a read-poorly Vision pass for a flag it never shows; Process Files and batch are unchanged.


### S-249 · The page-kind pin fails on newspapers: 16 of 32 truth pages called right, pinned 30

- **Raised:** 2026-12-10 · `W49.proc-read-flag-newspaper-whole-app` · Claude Opus 5.5, running `ArchiveProcessor/scripts/test-ocr-page-kind.sh` as a neighbouring contract (its unit checks all pass; the per-kind pin printed `PIN FAILED: newspaper newspapers: 16 right, pinned 30 of 32`).
- **Where:** the per-kind pin (W42.int-s3): `scripts/segbench/page_kinds.py run` drives `OCRPageKindTestDriver` (`OCRPAGEKIND_KINDS_LIST`), which calls `PageKindClassifier.classify` and `EnginePageKind.readNewspaper`; `pin` compares with `segbench-results/page-kinds.json`. The item's diff does not touch that path (OCRResult, the newspaper reader's preparation, the read-poorly check), so the drop predates it or comes from the environment.
- **Suspected behaviour:** the app now calls about half of the 32 newspaper truth pages something other than newspapers, so on a run with page-kind routing those pages would leave the newspaper plan; or the cached page lists or bundled classifier weights have drifted from the pin.
- **Would confirm it:** on pristine `origin/main`, rerun `page_kinds.py run` then `pin`; confirmed if the drop reproduces, then bisect the commits since the pin was last green (`git log -- OCR/PageKind*.swift OCR/EnginePageKind*.swift VisionOCRKit`).
- **Would clear it:** the drop does not reproduce on a fresh build, or the page lists changed (then re-pin with the reason).
- **Status:** `cleared` (2026-12-10, `W49.proc-s249-verify`). Reproduced on pristine main, but the cause is not the app: the 15 NewsBench pages lost from the newspaper set were listed under `~/Claude/Long term storage/`, which has been retired, so the driver read nothing for them. Every page it did read was called exactly as on 13 November. `page_kinds.py` now looks in the frozen bench corpus and refuses a list with missing files; with the lists rebuilt, the pin is green at 30 of 32.

### S-250 · A LAN reclassification is acknowledged even when the old copy was not retired

- **Raised:** 2026-12-10 · `W50.rc2-proc-s183-verify` Tier-2 review (Claude Opus 5.5 subagent, by reading; not exercised).
- **Where:** `CaptureServer`'s `POST /photo` handler (the `X-Replaces` chain) and `CaptureSession.removePhotoIfSafe`.
- **Suspected behaviour:** the handler ingests the reclassified photo, calls `removePhotoIfSafe` for each prior group and answers `200 OK` whatever the retirement did. A refused Trash move or a failed roster save leaves the old copy in its old group after the phone has dropped the photo, and the LAN path keeps no durable tombstone, so a late or retried POST for the old group is imported into it again. The relay path gained both guards in S-183.
- **Would confirm it:** on a scratch session, POST a photo, then POST it again under a new group with `X-Replaces`, failing the removal's manifest write (`manifestWriteOverride`); confirmed if the reply is 200 and the old copy is still in the roster after relaunch. Then re-POST the old group's photo and check whether it returns to the old group.
- **Would clear it:** the phones never send `X-Replaces` over LAN, or the reply already waits on a settled retirement.
- **Status:** `fixed` (2026-12-10, `W50.rc2-proc-s250-verify`). Confirmed on unpatched code by a new step in `scripts/test-aoa-capture.sh` (`exerciseLANReclassify`): with the removal's roster save failing, the reclassified `POST /photo` answered 200 while the saved roster still listed the old copy. After a relaunch the restore drops that entry, since the old file is in the Trash, so the harm was a reply ahead of the save rather than a resurrected copy. The handler now answers 200 only when every `removePhotoIfSafe` call reports the old copy settled; an unsaved roster answers 500, and the phone's retry of the same request saves it (a refused Trash move still answers 200 with its status message, as the relay and Remove Photo do). No durable LAN tombstone: each phone sends one upload at a time, a reclassification made in flight waits on `needsResend`, and the Mac handles requests in arrival order, so the phone sends no old-group bytes after the replacement. The one remaining ordering, an old-group request that the phone gave up on but that reaches the Mac after the replacement, is [S-251](#s-251--a-stale-lan-upload-can-return-a-reclassified-page-to-its-old-group).

### S-251 · A stale LAN upload can return a reclassified page to its old group

- **Raised:** 2026-12-10 · `W50.rc2-proc-s250-verify` Tier-2 review (Claude Opus 5.5 subagent, by reading; not exercised). S3: a duplicate page, never a loss.
- **Where:** `CaptureServer`'s `POST /photo` handler and the phones' upload loops (iOS `CaptureViewModel.startUpload`, Android `CaptureViewModel` upload).
- **Suspected behaviour:** a phone times out an old-group upload whose bytes are still in transit, the operator reclassifies the page, and the replacing request is handled first; the late old-group request then arrives complete and is ingested into the old group, since the LAN path keeps no tombstone. The page is then in both groups.
- **Would confirm it:** on a scratch session, hold an old-group `POST /photo` body open past the replacing `X-Replaces` request, then finish it; confirmed if the old group regains the page.
- **Would clear it:** the Mac's per-connection deadline drops a request the phone has abandoned before it can complete, or the phone cannot send the replacement while an old-group request may still land.
- **Status:** `fixed` (2026-12-10, `W50.rc2-proc-s251-verify`). Confirmed on unpatched code by a new step in `scripts/test-aoa-capture.sh` (`exerciseLANStaleUpload`): an old-group `POST /photo` held half-sent on a loopback connection past the replacing `X-Replaces` request, then finished, answered 200 and returned the page to its old group. The phones can produce it: Android's upload `callTimeout` is 30 s, and the Mac's 30 s connection deadline starts at accept, so a request the phone has abandoned can still complete. `CaptureSession` now keeps an in-memory record of each `(group, seq)` copy a reclassification retired and the group that replaced it, noted by the Wi-Fi handler after the replacement's ingest and by the relay after its processed-set save. A Wi-Fi upload of a retired copy answers 409 without ingesting (the phones treat any non-2xx as a retry with the item's current group), and the relay deletes such an object as it does its own tombstones, so the cross-transport pairing is covered within a run (`FileRelayTestDriver` case 6e, failing before the relay change). A request whose own chain names the replacing group is a later move and is accepted; the phones always mint a new group on a move, so a page moved back is never refused. A Wi-Fi move's late relay object after a relaunch is [S-257](#s-257--after-a-relaunch-a-page-moved-over-wi-fi-can-return-to-its-old-group-from-a-late-relay-object).

- **History:**
  - 2026-12-10 `W49.proc-arch-review` (Claude Sonnet 5.5 companion reader, by reading) — the tombstone set is per transport store (`FileRelayReceiver`'s `relay-processed.json` for the cable relay, `relay-processed-cloud.json` for Drive, none on LAN), so a page sent to its old group over one transport and replaced over another is not covered by the other store's tombstones either. The verify item should try that pairing too (a re-pairing mid-session), not only the stale LAN request.

### S-252 · A reader that reads newspapers whole classifies every page on Live Capture and Improve OCR, for a flag neither shows

- **Raised:** 2026-12-10 · `W49.proc-arch-review` · Claude Fable 5.1 (code reading). Class 1 gap beside the S-248 fix (`8b29934ed`): `PageReaders.reader` returns `NewspaperWholeReader` before it consults `ReadQualityDisagreement.enabled`.
- **Where:** `PageReaders.reader` (`if whole { return NewspaperWholeReader(client: client) }`, ahead of the `checksReading` gate); `NewspaperWholeReader.read` → `NewspaperPageReader.pageKind` → `Preparation.kind` → `PageKindClassifier.classify(url:)`, which decodes the page and runs a `VNRecognizeTextRequest` plus the signal passes; reached from `LiveCaptureProcessor.ocrTask` and `ReOCRJob` through `performOCRCall(checksReading: false)`.
- **Suspected behaviour:** with the whole-page reader selected (`qwen/qwen3.6-27b`, `NewspaperPageReader.wholePageReaderIDs`), every Live Capture photo and every Improve OCR page is decoded and classified, one at a time under `Preparation.busy`, before its LLM read, only to set `newspaperReadWhole`, which `ReadQualityDisagreement.check` then ignores because `enabled` is false. Live Capture has no pre-run classification to warm `PageVisionCache`, so it is a full Vision pass of pure delay per page before the tag card. The uncertain-newspaper mark in `NewspaperPageReader.read` honours `checksReading`; the whole reader does not. Class 2 time, never a wrong output. Also noted: in Process Files the whole reader's classification serialises every page of the run on `Preparation`, served from the cache only while the run's pages fit its 512 entries.
- **Would confirm it:** in `NewspaperLayoutTestDriver`, read one page through `PageReaders.reader` for a whole-page model under `ReadQualityDisagreement.$enabled.withValue(false)` and show that a classification ran (count the classifier's calls, or time it against `enabled == true`); confirm by grep that nothing under `Capture/` or `ReOCR/` reads `newspaperReadWhole` or `readPoorly`.
- **Would clear it:** `PageReaders.reader` returns the bare client for a whole-page model while `enabled` is false, or these routes already pay a classification the cache serves.
- **Status:** `fixed` (2026-12-10, `W49.proc-s252-verify`). Confirmed on unpatched code by `NewspaperLayoutTestDriver`: with the check off the whole-page model still got `NewspaperWholeReader`, which classifies every page; nothing under `Capture/` or `ReOCR/` reads the flag. `PageReaders.reader` now returns the bare client there; Process Files and batch are unchanged.

### S-253 · Android withdraws a page missing at relaunch without telling the operator; iOS warns

- **Raised:** 2026-12-10 · `W49.proc-arch-review` · Claude Sonnet 5.5 companion reader (code reading); Claude Fable 5.1 confirmed by grep that `Restored.missing` has one consumer on Android and that no Android text matches iOS's notice. Parity gap beside the S-226 fix (`ed8dac45f`).
- **Where:** Android `CaptureViewModel` `init` (`capture/CaptureViewModel.kt:277`, `r.missing.filter { it.state != UploadState.UPLOADED }.forEach(::withdrawFromEndedSegment)`), `SessionStore.Restored.missing`; iOS `Capture/CaptureViewModel.swift:826-829` (`restoreWarning`) and `UI/CaptureScreen.swift:217-222` (its alert).
- **Suspected behaviour:** a page shot but never confirmed, in an ended segment, whose JPEG is gone before a relaunch (a storage cleaner, a cleared cache). Before S-226 the Mac waited for it until Finish forced the segment closed, a crude but visible symptom. Now Android prunes it from the roster, the segment completes a page short, and nothing on either device says so; iOS shows "N photo(s) from the last session … no longer on this phone and never reached the Mac. Retake …" for the same case. The operator loses the chance to retake while the document is at hand. S3: the app did not lose the page, it hides that it is gone.
- **Would confirm it:** an Android unit test (`AoaCaptureRecoveryTest` pattern) restores a session whose manifest lists an unuploaded page of an ended segment with no file on disk; confirmed if the roster shrinks and no status or dialog text names the lost page.
- **Would clear it:** Android already surfaces `missing` somewhere this reading missed.
- **Status:** `fixed` (2026-12-10, `W49.comp-s253-verify`). Confirmed on unpatched code by `CaptureRestoreMissingTest` (Robolectric, the real view model): the roster shrank and `restoreWarning` stayed empty. Android now shows iOS's "Photos missing" notice with the same wording and count rule.

### S-254 · Android saves the amended roster before it restores the tag sheet's group, so a second kill loses the sheet

- **Raised:** 2026-12-10 · `W49.proc-arch-review` · Claude Sonnet 5.5 companion reader (code reading); Claude Fable 5.1 confirmed the statement order in `init`. Class 1 against iOS, where `CaptureQueue.restore` sets `pendingTagGroupId` before `persist()` (`Capture/CaptureQueue.swift:546-556`, `Capture/CaptureViewModel.swift:824`).
- **Where:** Android `capture/CaptureViewModel.kt:287` (`if (rosterWithdrawn) persist()`) runs before `:291-293` (`pendingTagGroupId = tagGroup`).
- **Suspected behaviour:** the app is killed with the tag sheet open on a group; on relaunch a missing page forces a roster withdrawal (S-226) and the queued save snapshots `pendingTagGroupId` as null. Killed again before another save, the next relaunch does not reopen the sheet. Nothing is lost: the group still shows through `needsReview` or as the current segment, and the operator finds Review or End segment again. S4.
- **Would confirm it:** a unit test restoring a manifest with a pending tag group and a missing page of an ended segment; confirmed if the manifest saved during `init` has no `pendingTag` entry.
- **Would clear it:** a later save in `init` or `resumeUploads()` always runs before the operator can be interrupted.
- **Status:** `fixed` (2026-12-10, `W49.comp-s254-verify`). Confirmed on unpatched code by `CaptureRestoreMissingTest.rosterSaveAtRelaunchKeepsTheTagSheetGroup`: the amended roster's save had no `pendingTag`. The save now follows the tag-sheet restore, as on iOS.

### S-255 · A page reclassified off a staged segment stays in that segment and the operator is not told

- **Raised:** 2026-12-10 · `W49.proc-arch-review` · Claude Sonnet 5.5 companion reader (code reading); Claude Fable 5.1 confirmed it in `removePhotoIfSafe` and the LAN handler. The behaviour predates S-250 (`822cb44da`), which now answers 200 "settled" for it. The phones' `reclassifySelected` takes any selected item (Android `capture/CaptureViewModel.kt:821`, iOS `Capture/CaptureViewModel.swift:442`); this review did not establish whether a page of a segment the Mac has staged can still be selected.
- **Where:** `CaptureSession.removePhotoIfSafe`, first line (`if processingMode == .live && liveProcessor.isFinalized(groupId) { return true }`, no `statusMessage`), while the interactive `removePhoto` says "This segment is already staged or being staged. Retry/re-stage it before removing a page." for the same case; `CaptureServer` `POST /photo` and `FileRelayReceiver.scanOnce` take true as settled.
- **Suspected behaviour:** the phone moves a page (a Box or Folder marker, or a new group) out of a segment the Mac has already finalized or staged in Live mode. The Mac ingests the new copy, keeps the old one in the staged segment, acks, and shows nothing; the page is then in two segments' output. S3: a duplicate, never a loss.
- **Would confirm it:** in `USBMuxBridgeTestDriver.AOA` (S-250's loopback step), POST a photo, finalize its group in Live mode, then POST it again under a new group with `X-Replaces`; confirmed if the reply is 200, the old copy is still in the roster and `statusMessage` is unchanged. Then check on a phone whether a page of an acked segment can still be reclassified.
- **Would clear it:** the phones never offer reclassify for a page whose segment the Mac has acked, or the Mac already shows the kept copy somewhere.
- **Status:** `fixed` (2026-12-10, `W49.proc-s255-verify`). Confirmed on unpatched code by a new step in `scripts/test-aoa-capture.sh` (`exerciseLANReclassifyStaged`: Live session, stubbed OCR, the old group marked finalized): the reclassified `POST /photo` answered 200, both copies stayed in the roster and the status line only said "Received 5 photos". The phones can still offer the move: neither `reclassifySelected` checks segment state, a page stays selectable while it is pending, failed or in the current segment, and no reply or endpoint tells the phone that the Mac staged a segment. `removePhotoIfSafe` now reports a kept copy in a finalized group in the status line, as Remove Photo does, and still answers settled, so the reply stays 200 and the relay still writes its receipt. No phone change: the phone cannot know the Mac staged the segment without a protocol change, and the Mac's status line is where the operator acts on it.

### S-256 · The Settings solver can pick a reader that trails other routes past the floor on the paired pages

- **Raised:** 2026-12-10 · `W46.settings-table-regen-drift` (Claude Opus 5.5, by reading the solver and running `test-settings-solver.sh` on a regenerated table; not yet a failing test). S3: a worse default reading pick, never a loss.
- **Where:** `SettingsSolver.solveReading` → `choose(mainCands, …, tie: readingTie)` (`ArchiveProcessor/macOS/Sources/ArchiveProcessor/Settings/SettingsSolver.swift`): the leader is the candidate with the highest unpaired `overall` figure, and the pair matrix is consulted only to decide ties with that leader.
- **Suspected behaviour:** with the reading fallback on, `overall` is each route's mean over its own answered pages. A route that fails a few hard pages drops them from its mean and can lead on that figure while trailing other routes past the 0.5 floor on the pages both answered. On the table regenerated after the 2026-12-06 truth rescore (W52.ocr-96-rescore-truth-fixes) with a rebuilt pair matrix, profile E (a cluster, no key) picks `qwen3.5-9b-sherlock` (95.24 answered, strict 93.24) though both 27Bs lead it on the paired answered pages: `qwen3.5-27b-farmshare` by +0.75 [+0.08, +1.52] and `qwen3.6-27b-farmshare` by +0.69 [+0.08, +1.39] (n 93, owner96/all/answered). Its reason says the routes tied with it "cost more or are slower", which they are not tied.
- **Would confirm it:** a solver test on a small synthetic table and pair matrix where route A's unpaired answered figure leads route B's while the A−B pair is below −0.5: confirmed if A is picked.
- **Would clear it:** the solver already refuses such a leader, or the owner calls the unpaired answered figure the intended ranking (an intended-behaviour question then).
- **Status:** `fixed` (2026-12-12, `W50.rc2-proc-s256-verify`). Codex gpt-6.2-sol reproduced it on unpatched `d48099395` with the synthetic `SettingsSolverTestDriver.pairedLeaderChecks` prepared by Claude Opus 5.5. The unpatched solver picked syn-a despite a −0.75 paired gap. It now picks syn-b by default and cites the +0.75 result. Pairs under the floor and absent pairs still allow the unpaired figure to rank. The opt-in one-point speed preference still picks the faster reader and cites its measured gap to the paired leader. The bundled profile tests pass. Profile E on the regenerated table is tracked by W46.settings-table-regen-drift.

### S-257 · After a relaunch, a page moved over Wi-Fi can return to its old group from a late relay object

- **Raised:** 2026-12-10 · `W50.rc2-proc-s251-verify` Tier-2 review (Claude Opus 5.5 subagent, by reading; not exercised). S3: a duplicate page, never a loss.
- **Where:** `CaptureSession.reclassifiedAway` (in memory) and `FileRelayReceiver.scanOnce`, whose durable tombstones (`relay-processed.json`) record only moves the relay itself carried.
- **Suspected behaviour:** a page's old-group object is still unscanned in the relay folder when the phone moves the page over Wi-Fi; the Mac acknowledges the move, then quits or relaunches before the relay scan reaches the old object. After the relaunch the in-memory record of the Wi-Fi move is gone and the relay has no tombstone for it, so the old object is ingested into its old group.
- **Would confirm it:** in `FileRelayTestDriver`, note a Wi-Fi move on one `CaptureSession`, leave the old object in the relay folder, then scan it with a fresh session and receiver over the same folder; confirmed if the old group regains the page.
- **Would clear it:** the phone cannot leave an old-group relay object unacknowledged while it sends the replacement over Wi-Fi, or the Mac's roster restore already drops it.
- **Status:** `fixed` (2026-12-12, `W50.rc2-proc-s257-verify`). Codex gpt-6.2-sol confirmed on unpatched `e2bb7634f` using the real loopback `POST /photo` and `FileRelayReceiver` on scratch data. The upload returned 200, the restored roster held the new group, and the first relay scan added the same page to the old group. Claude Sonnet 5.5 independently checked the public baseline paths and the synthetic result: both companions can leave a Drive upload in place while waiting for a receipt, switch to Wi-Fi, and send the reclassification under a new group. The Mac restores the same relay epoch when it restores the replacement photo.
- **Fix:** the LAN ingest saves the superseded identities with the replacement's capture manifest before acknowledging the move. For a waiting object superseded by that move, the relay compares its bytes with the replacement in the Backup Folder before deleting it. When the backup is unavailable or differs, the relay quarantines the old JPEG for recovery. A failed manifest write leaves the original eligible and the reclassified upload unacknowledged. The scratch regression also verifies that a relay retry under the new group can update the page's metadata.

### S-258 · The CLI citation-audit regression fails on main with an invalid request

- **Raised:** 2026-12-11 · found by `W50.rc2-core-s143-verify` running the whole `ArchiveSuiteCLI` package at `90ae53280`.
- **Where:** `CitationAuditTests.pdfFindAndResolveUsePhysicalPagesAndScope` (shipped with `W52.mcp-citation-audit`), through `ReadService` link resolution or find-in-document.
- **Suspected behaviour:** `swift test --package-path packages/ArchiveSuiteCLI --filter CitationAuditTests` fails on a clean checkout of `origin/main`: the test throws `ReadFailure.invalidRequest` from an unguarded `try`, so a citation link or find-in-document request the feature promises to answer is refused, or the test's expectation is out of date. The other three tests in that suite pass.
- **Would confirm or clear it:** Find which call throws. Confirm when a valid scoped `resolveLink` or `archiveFindInDoc` request is refused; clear it when the test asks for something the shipped behaviour rightly rejects, and correct the test.
- **Status:** `cleared` (2026-12-11, `W50.rc2-core-s258-verify`). The throwing call was the test's own `resolveLink` for a `page=0` citation, which it expected to come back `missing`. Since `W50.rc2-reader-s203-verify` (2026-12-07) `DurableLink` rejects a page below 1 (pages are 1-based), so `LinkResolution.parse` rightly refuses the URL as an invalid request; no valid scoped `resolveLink` or `archiveFindInDoc` request is refused. The test now expects `invalidRequest` for pages 0, -1 and `Int.min`, and `SPEC/agent-interface.md` says a malformed URL, a page below 1 included, is an invalid request.

### S-259 · An MCP rejection can be written into the middle of a stalled reply

- **Raised:** 2026-12-11 · Tier-2 review of `W50.rc2-core-s144-verify` (Opus subagent, by reading) at `aa3a796ca`.
- **Where:** `MCPStdio.handle` and `MCPStdio.pump` call `reject` (and so `write`) directly, outside the one-request reply slot.
- **Suspected behaviour:** `StdioTransport.send` writes non-blocking output and sleeps on `EAGAIN`, so a large reply can pause mid-message while the client is slow to read. A malformed, oversized or out-of-order frame that arrives meanwhile has its rejection written at once, into the middle of that reply, and the client receives malformed JSON. `W50.rc2-core-s144-verify` closed the same interleaving for a reply admitted after a cancellation, not for rejections.
- **Would confirm or clear it:** With the client not reading, stall a `render_page` image reply (as `cancellationDuringPublicationKeepsTheLeaseAndTheSlot` does), send an invalid frame, then read: confirmed if either line fails to parse; cleared if every line is whole JSON.
- **Status:** `fixed` (2026-12-11, `W50.rc2-core-s259-verify`). On unpatched `db059d47f` the [scratch MCP regression](../packages/ArchiveSuiteCLI/Tests/ArchiveSuiteOperationsTests/MCPStdioTests.swift) `rejectionDuringPublicationWaitsForTheStalledReply` failed: with a `render_page` image reply stalled on an unread pipe, a malformed frame's rejection was written into the middle of it (malformed JSON at column 163842). Every output write now takes one FIFO slot held across the whole message, so a rejection waits for the stalled reply to finish.

### S-260 · Live Capture can leave an acknowledged page out of its roster after manifest damage

- **Raised:** 2026-12-12 · W50.rc3-capture-chaos-harness · Android emulator with the Mac in Stage for Later, Codex gpt-6.2-sol.
- **Observed behaviour:** After the phone finished the segment and retired the acknowledged JPEG, the pilot damaged the Mac's manifest while the Mac was stopped. On relaunch the Mac chose a fresh session folder. The exact original bytes survived in the previous Backup Folder, outside the active capture roster.
- **Where:** `CaptureSession.latestUnprocessedSession(under:)` skips an unreadable manifest at the pilot baseline `2adb56a6d`; `CaptureSession.init` then creates a fresh session when no restorable roster is found.
- **Independent check:** Replay `ArchiveProcessor/scripts/capture-chaos.sh --seed 73 --scenario manifest-damage` and the intact-manifest `recovery` control. Check whether the app surfaces the damaged session and its original without guessing its grouping, and keep the original bytes and damaged manifest as recovery evidence.
- **Status:** `fixed` (2026-12-12, `W50.rc3-proc-s260-verify`, Claude Opus 5.5). On the unpatched behaviour the scratch regression `runTestS260` in `test-recovery.sh` failed its four reporting checks: the Mac opened a fresh session and said nothing of the old one. The Mac now never guesses the lost grouping. It reports a session whose manifest cannot be decoded while photos remain, with a lasting Live Capture notice and Show in Finder, and leaves the photo and damaged manifest untouched. The independent Android replay of seed 73 `manifest-damage` passed with the old JPEG at the fixture's SHA-256 and the `malformed` manifest intact, and the intact `recovery` control passed. [Verification record](evidence/capture/W50.rc3-proc-s260-verify.md). A missing or stale-but-valid manifest is [S-261](#s-261--an-acknowledged-page-can-drop-out-of-the-roster-when-its-manifest-is-missing-or-stale).

### S-261 · An acknowledged page can drop out of the roster when its manifest is missing or stale

- **Raised:** 2026-12-12 · Tier-2 review of `W50.rc3-proc-s260-verify` (Opus subagent, by reading) at `a2250a186`.
- **Where:** `CaptureSession.damagedManifestSessions(under:)` counts only a manifest that exists and fails to decode; `CaptureSession.latestUnprocessedSession(under:)` skips a folder whose valid manifest lists no surviving photo.
- **Suspected behaviour:** if a session's `manifest.json` is deleted after the phone's durable acknowledgment, or replaced by valid JSON that no longer lists the photo (`[]`, which the legacy decoder accepts, or a stale copy restored from a backup), launch opens a fresh session and reports nothing. The acknowledged JPEG stays in the old Backup Folder session with no notice, as S-260 did. The phone has already retired its copy, so the only original is out of sight.
- **Would confirm or clear it:** on a scratch backup root, write an acknowledged JPEG with (a) no manifest and (b) a manifest of `[]`, launch `CaptureSession(backupRootOverride:)`, and check `damagedManifestSessions`. It is confirmed if either folder goes unreported. It is cleared if a normal crash between photo write and manifest write is shown to be the only way to reach these states, so that the phone always resends the page. That case must also be told apart without reporting harmless duplicates.
- **Status:** `fixed` (2026-12-12, `W50.rc3-proc-s261-verify`, Codex gpt-6.2-sol). The scratch recovery suite on `9b494cd29` failed both notice checks after real ingest of a JPEG and then deleting the manifest or replacing it with `[]`. From either state the photo was still on disk. Launch now reports unlisted originals and keeps the existing grouping for any listed photos. Ingest marks a newly published copy as pending until the roster is saved, so a retryable interruption stays out of the notice. [Verification record](evidence/capture/W50.rc3-proc-s261-verify.md).
- **History:**
  - 2026-12-12 W50.rc3-proc-s260-verify — raised by its Tier-2 review; left out of that fix, which covers an undecodable manifest only.

### S-262 · Export with Catalogue Records may be unable to create its staging folder in the sandboxed Reader

- **Raised:** 2026-12-12 · Tier-2 review of `W50.rc2-core-s201-verify` (Claude Opus 5.5 and its Opus reviewer, by reading) at `26dba9650`.
- **Where:** `NavigationModel.exportWithCatalogue` (an `NSSavePanel` choice) and `CatalogueExport.DestinationFolder` (opens the chosen folder's parent and creates `.archivesuite-export-<UUID>` beside the destination).
- **Suspected behaviour:** the Release Reader is sandboxed with `files.user-selected.read-write`. A save panel normally extends that access to the chosen path only, not its siblings: the S-146 fix measured that even an `O_EVTONLY` open of the chosen file's folder is refused. If so, the hidden staging folder beside the destination cannot be created, the parent cannot be opened, and every Release export fails with "The export folder could not be created there." The unit and storage-drill tests run without the save-panel extension model, so they would not show it. This predates S-201: the old code also made the staging folder as a sibling.
- **Would confirm or clear it:** in the VM, run a Release-entitled Reader (or a `sandbox-exec` probe holding only a save-panel-style extension for a new path) and try Export with Catalogue Records to a fresh name in Downloads on a scratch catalogue archive. It is confirmed if the export fails or the sibling `mkdir` or parent open is refused. It is cleared if the export publishes.
- **Status:** `fixed` (2026-12-13, `W50.rc3-reader-s262-verify`, Codex). The save-panel-style sandbox probe in the Tart VM denied the unpatched sibling `.archivesuite-export-*` `mkdir` while allowing the chosen destination and its children, confirming S-262. The regression `stagingStaysInsideTheNewDestinationGrantedByASavePanel` failed on the unpatched code because staging resolved beside `Export`. `ApprovedDirectory.makeDirectory` now creates and holds the chosen destination without opening or writing its parent; CatalogueExport uses that held folder as descriptor-relative staging and removes it on failure. The S-201 containment rechecks, held descriptor, exclusive child creation, and no-overwrite guarantees remain. Full ArchiveCore and Reader verification passed. [Verification record](evidence/reader/W50.rc3-reader-s262-verify.md).

### S-263 · An interrupted catalogue pair cannot be recovered after its drive remounts

- **Raised:** 2026-12-12 · W49.colab-corpus-convert (Claude Opus 5.5), observed on the live Phase 1 assembly.
- **Observed behaviour:** macOS dropped the external `Archive Test` volume while the native assembly was filing a PDF and companion pair. After the drive came back, every retry stopped with `CataloguePairFiler.Failure.operationMismatch`. The pending `.archivesuite-pair-<id>.journal` recorded the root and parent directories as device `16777241`; after the remount the same directories, with identical inode and birth time, were on device `16777243`. The journal's `pdf` and `companion` members carry the same device field. The pair stayed half-filed with no way to finish it through the filer.
- **Where:** `CatalogueReadDirectory.Identity` (device, inode, birth time), compared with `==` in `CataloguePairFiler.readJournal` and `withDestinationDirectory`, and through `Destination`. A completed `.receipt` holds the same fields, so `recoverPair` on any pair filed before a remount should fail the same way. `CatalogueEditRecovery` already notes that a volume's device number can change after a remount and keys on inode and birth time instead.
- **Workaround used:** the original journal was saved under the conversion state's `remount-quarantine-20261212/`, and only its four device fields were rewritten to the current device, so the filer's own recovery could finish the pair. No other file was touched.
- **Would confirm or clear it:** on a scratch disk image, file a pair with a boundary stop after `journalFlushed`, detach and reattach the image so its device number changes, then call `recoverPair`. It is confirmed if recovery throws `operationMismatch`, and also check `recoverPair` on a completed receipt. A fix should still refuse a different directory: compare inode, birth time and the volume's UUID rather than `st_dev`.
- **Confirmed:** On unpatched `f6cb4d1bb`, the scratch regression stopped after `journalFlushed`, changed only the recorded `device` values in the journal, and preserved the recorded inode and birth-time fields; `recoverPair` threw `CataloguePairFiler.Failure.operationMismatch`. The same seam applied to a completed `.receipt` reproduced the failure. This is the unit-test seam for the observed remount because it changes exactly the `st_dev` field without requiring a real disk image. The fixed regression passes both cases and the negative controls reject a copied/swapped parent directory and a different volume UUID.
- **Status:** `fixed` (2026-12-13, `W50.rc3-core-s263-verify`). `CatalogueReadDirectory.Identity` now records the volume UUID from `fgetattrlist` and remount-tolerant pair checks use inode, birth time, and volume UUID, never `st_dev`; strict path and file checks remain in place.

### S-264 · Notes can export or print the last saved text after an editor save fails

- **Raised:** 2026-12-12 · `W50.rc3-variant-silent-success` · S2 source suspect at `01e05c777` (Codex gpt-6.2-sol).
- **Where:** `NoteExportFlow.export` and `print` discard `EditorFlushRegistry.flushAll()`. `NotesModel.exportSources(for:)` reloads each selected item from the store.
- **Suspected behaviour:** If a pending edit cannot save but the previous Markdown remains readable, Export reports success for the old text and Print prepares the same old text. The derivative can be shared as if it contains the visible edit. The existing export warning covers failed reads, so it misses this case.
- **Would confirm or clear it:** Put different markers in the saved body and pending editor text in a scratch library. Refuse the selected editor save while keeping the saved body readable and export to a writable folder. Check the output body and status. Control for successful flush, a failed flush of an unrelated editor, and a genuine read failure. Check Print at the same handoff without sending a physical print job.
- **Confirmed:** On unpatched code, a scratch library regression (`NoteExportTests.exportRefusedSelectedEditorSaveDoesNotExportStaleText`) refused the selected editor's save while leaving the saved body (`SAVED_BODY_MARKER`) readable on disk. `NoteExportFlow.export` discarded `EditorFlushRegistry.flushAll()`, exported the stale saved body, and reported success (`Exported 1 item…`), failing both expectations; `NoteExportFlow.print` shared the same discarded flush call.
- **Status:** `fixed` (2026-12-13, `W50.rc3-notes-s264-verify`). `NoteExportFlow.export` and `NoteExportFlow.print` now inspect `registry.unsavedDrafts()` after `flushAll()` and stop with a warning alert naming any selected item whose edits failed to save before prompting for a destination, writing files, or starting `NSPrintOperation`. Controls for successful flush, a failed flush of an unrelated editor, and a genuine read failure all pass across both Export and Print (`NoteExportTests`).

### S-265 · Android can delete an unsent photo after its gallery backup failed to publish

- **Raised:** 2026-12-12 · `W50.rc3-variant-silent-success` · S2 source suspect at `01e05c777` (Codex gpt-6.2-sol).
- **Where:** `PhoneBackup.saveJpegToGallery` ignores the MediaStore `update` row count when clearing `IS_PENDING` on API 29 and later. `CaptureViewModel.performDelete` passes that result to `retireCaptureFile` and reports the gallery copy.
- **Suspected behaviour:** If the provider accepts the JPEG bytes but changes zero rows, the helper reports success even though there is no published gallery photo. Save to gallery & delete can remove the sole local copy of an unsent page. The rollback covers thrown failures, so a zero-row result reaches a different branch than S-228.
- **Would confirm or clear it:** Use a fake MediaStore provider on API 29+ that inserts a pending row and accepts the bytes but returns zero on publication. Confirm Save to gallery & delete for an unsent scratch photo. Check the source JPEG, gallery visibility and message. Compare with a one-row update and a thrown publication failure. Also check the ordinary Save to phone count.
- **Status:** `fixed` — verified and fixed in `W50.rc3-comp-s265-verify` (this commit, cross-family Gemini). Reproduced on unpatched code on API 29 (`PhoneBackupPublishTest`): when a fake MediaStore provider inserted an `IS_PENDING=1` row, accepted the JPEG bytes, and returned `0` rows from `update(uri, IS_PENDING=0, ...)`, `PhoneBackup.saveJpegToGallery` returned `true`, causing `Save to gallery & delete` to delete the sole local JPEG and `Save to phone` to count the unpublished photo as saved. Fixed `PhoneBackup.saveJpegToGallery` to require `resolver.update(uri, done, null, null) >= 1` on API 29+, throwing on `< 1` so the existing rollback deletes the pending row and returns `false`, preserving the local JPEG and keeping the `Save to phone` count accurate. Retained controls for 1-row publication, thrown publication failure, and `Save to phone` count. Regression: `PhoneBackupPublishTest` (`zeroRowUpdateKeepsUnsentPhotoRollsBackPendingRowAndReportsFailure`, `oneRowUpdatePublishesGalleryCopyAndRetiresUnsentPhoto`, `thrownUpdateFailureKeepsUnsentPhotoAndRollsBackPendingRow`, `saveToPhoneDoesNotCountZeroRowPublicationAndCountsOneRowPublication`).

### S-266 · Both phones can resend a photo after Clear appears to finish

- **Raised:** 2026-12-12 · `W50.rc3-variant-silent-success` · S2 source suspect at `01e05c777` (Codex gpt-6.2-sol).
- **Where:** Android `CaptureViewModel` handles `StoreOperation.Clear` and adopts untracked JPEGs in its initializer. iOS `CaptureViewModel.clearSession` and `restore(manifestWasStale:)` have the same unchecked JPEG removal and orphan recovery.
- **Suspected behaviour:** The photo subdirectory can refuse removal while the session manifest in its parent clears. Both phones can show an empty queue and report zero pending. With no stale manifest to require review, a paired relaunch can adopt the remaining JPEG under a new segment and upload a page the operator deliberately cleared.
- **Would confirm or clear it:** Use scratch state and a paired test receiver. Refuse one JPEG removal while allowing manifest removal, choose Clear, and record the queue and heartbeat. Restore normal access without touching the JPEG and restart. Check that the cleared page is not sent automatically. Run on both companions and compare clean Clear and failed manifest removal (S-224).
- **Status:** `fixed` — verified and fixed in `W50.rc3-comp-s266-verify` (this commit, cross-family Gemini). Reproduced on unpatched code on both Android (`ClearSurvivingJpegTest`) and iOS (`CaptureReconnectDrainTests.verifyClearSurvivingJpeg`): refusing JPEG removal in the photo subdirectory while allowing manifest removal in its parent let Clear drop the manifest and clear `sessionNotSaved` with the JPEG still on disk, so a paired relaunch adopted and automatically uploaded the cleared photo. Fixed both companions (`SessionStore.kt` + `CaptureViewModel.kt` on Android; `SessionStore.swift` + `CaptureViewModel.swift` on iOS) to verify JPEG deletion during Clear: when any cleared JPEG survives on disk, the manifest records `clearedFiles` / `clearedFileNames` instead of being deleted, keeps `sessionNotSaved = true` for retry, and on restart finishes deleting those files and excludes any still-surviving ones from orphan adoption. Retained controls for clean Clear and failed manifest removal (S-224) on both platforms. Regressions: Android `ClearSurvivingJpegTest` and iOS `CaptureReconnectDrainTests` (`verifyClearSurvivingJpeg`, `verifyCleanClear`, `verifyFailedManifestRemoval`).

### S-267 · Improve OCR History can permit removal while the catalogue recovery record is unreadable

- **Raised:** 2026-12-12 · `W50.rc3-variant-silent-success` · S2 source suspect at `01e05c777` (Codex gpt-6.2-sol).
- **Where:** `ReOCRHistory.entries` uses `try?` to load `ReOCRJob.Record` and maps a published journal without the record to `.accepted` with `catalogueUnsettled == false`. `ReOCRHistory.remove` trusts that entry. `ImproveOCRView` reports Removed.
- **Suspected behaviour:** After a PDF publication whose catalogue move is pending, an unreadable operation record can make History offer and complete removal of the kept original and the files needed for recovery. The existing guard refuses removal while the readable record names that pending move.
- **Would confirm or clear it:** Extend `ReOCRCatalogueTestDriver` case 19d on scratch copies. Keep the published journal readable and temporarily refuse only the operation record read. Keep the read refusal in force through Remove's recheck and check the recovery bytes. Compare with the readable pending record and a healthy settled removable operation.
- **Status:** `fixed` — reproduced on unpatched code in `ReOCRCatalogueTestDriver` case 19d (unreadable `record.json` mapped to `.accepted` with `catalogueUnsettled == false`, allowing `ReOCRHistory.remove` to delete the kept original and pending recovery record so launch recovery returned `[]`). Fixed in `ReOCRHistory.swift`: unreadable operation records now fail closed as `.unreadable` with `canRestore == false`, `canRemove == false`, and `remove(_:)` throwing `.unreadableRecord` while preserving recovery bytes; healthy settled operations still remove cleanly. Verified in `ReOCRJobTestDriver` (217/217 pass), `ArchiveProcessorUnit` (191 executed, 2 skipped, 0 failures), and both Processor lints (`W50.rc3-proc-s267-verify`).

### S-268 · A partial merged table CSV can replace all the page CSVs

- **Raised:** 2026-12-12 · `W50.rc3-variant-silent-success` · S2 source suspect at `01e05c777` (Codex gpt-6.2-sol).
- **Where:** `OCRProcessor.performDocumentMerging` in `OCRProcessor+Tagging.swift` reads page CSVs with `compactMap { try? … }`. A successful write of the remaining rows sets `mergedCSVWritten` and the non-catalogue path then removes all owned page CSVs.
- **Suspected behaviour:** One failed source CSV read can produce an apparently successful merged CSV containing only the readable pages. The unread page CSV can be deleted with the others and the read failure never reaches the final table-export warning. S-084 and S-085 concerned omission of an entire CSV through filing or resume.
- **Would confirm or clear it:** Merge two scratch pages with distinct rows in their owned CSVs. Refuse one CSV read once while leaving the normal merge destination and cleanup writable. Assert the final status, rows and surviving component bytes. Compare with a complete merge and a page that legitimately generated no table.
- **Status:** `fixed` — reproduced on unpatched code in `DeferredOutputContract` (refusing `p04.csv` read wrote a partial `p03_merged.csv` with only `p03.csv`'s rows, deleted both owned component CSVs, and left `tableCSVFailures` empty). Fixed in `OCRProcessor+Tagging.swift` (`performDocumentMerging`): any read failure on an owned/existing component CSV aborts the CSV merge, writes no partial merged CSV, leaves all component CSVs untouched on disk, and records the failure in `tableCSVFailures`; legitimate no-table pages in a catalogue working folder (`ENOENT` + `lstat`) and complete merges stay clean. Verified in `test-deferred-output.sh` (74/74 pass), `ArchiveProcessorUnit` (191 executed, 2 skipped, 0 failures), and both Processor lints (`W50.rc3-proc-s268-verify`).

### S-269 · Process Files can say source tags were copied after reading them failed

- **Raised:** 2026-12-12 · `W50.rc3-variant-silent-success` · S2 source suspect at `01e05c777` (Codex gpt-6.2-sol).
- **Where:** `OCRProcessor.copySourceTagsFromInputPDFs`, `writeOutput` and `resumeRun` use `try?` for source-tag reads. `recordOutputWrite` only records a reported write result. `completeRun` appends “Source tags copied.” when the option is on.
- **Suspected behaviour:** An unreadable source tag list is treated like a genuinely untagged input. The output can lack date, subject, quality or classification tags with an affirmative success summary. The catalogue writer can receive the same empty set. This is a read failure before the existing output tag-write warning can run.
- **Would confirm or clear it:** Use a tagged scratch PDF and refuse only its source-tag read after input validation. Exercise Copy Source Tags through Process Files and the saved-run route and inspect the output tags, the catalogue fields when enabled, and the final warning. Keep readable tagged and genuinely untagged controls.
- **Status:** `fixed` — reproduced on unpatched code in `ProcessFilesTagWarningTestDriver` using a tagged scratch PDF with `everyone deny readextattr` (PDF stays readable while `MacOSTagger.readTags` fails with `EACCES`): `writeOutput`, `copySourceTagsFromInputPDFs`, and `resumeRun` silently swallowed the read error, left outputs/catalogue untagged, and `completeRun` still reported `"Source tags copied."`. Fixed across `OCRProcessor.swift`, `OCRProcessor+Types.swift`, `OCRProcessor+OCR.swift`, `OCRProcessor+Pipeline.swift`, `OCRProcessor+Tagging.swift`, and `OCRProcessor+PostOCRFinalizer.swift`: source-tag read failures are now tracked in `sourceTagReadFailures` (self-healing on retry, cleared on exclusion/run start, logged in run log), reported with a `⚠️` warning in `completeRun`, and suppress `"Source tags copied."`; readable tagged and genuinely untagged controls pass without warnings. Verified in `test-processfiles-tagwarn.sh` (123/123 pass), `ArchiveProcessorUnit` (191 executed, 2 skipped, 0 failures), and both Processor lints (`W50.rc3-proc-s269-verify`).

### S-270 · Drive sign-in or sign-out can look complete when the account change did not persist

- **Raised:** 2026-12-12 · `W50.rc3-variant-silent-success` · S2 source suspect at `01e05c777` (Codex gpt-6.2-sol).
- **Where:** Mac `DriveAuth.signIn` returns success after an absent refresh token or an ignored Keychain save result. `DriveAuth.signOut` discards the delete result and `SettingsCaptureTab` still reports “Signed out.” iOS `DriveAuth.signOut` logs a failed token deletion and sets `isSignedIn = false`.
- **Suspected behaviour:** The Mac can report a new sign-in without saving a usable account for the relay. Both Mac and iPhone can report sign-out while the previous refresh token remains available to a later relay or app launch. S-114 concerns the separate client secret save and S-122 concerns reloading credentials after a successful change.
- **Would confirm or clear it:** Use synthetic responses and a temporary token-vault double. Exercise a Mac successful exchange with no replacement token and a refused save, then refuse refresh-token deletion on Mac and iOS. Check the announced result and what a fresh relay or app instance reads. Include successful save/delete and already-signed-out controls.
- **Status:** `fixed` — verified and fixed in `W50.rc3-proc-s270-verify` (this commit, cross-family Gemini). Reproduced on unpatched code: Mac `DriveAuth.signIn` returned `.success(())` even when `refresh_token` was absent or `KeychainHelper.save` returned `false`, Mac `DriveAuth.signOut` returned `Void` and cleared in-memory credentials even when `KeychainHelper.delete` returned `false` (leaving the Keychain token readable by a fresh relay), and iOS `TokenStore`/`DriveAuth.signOut` cleared in-memory tokens and set `isSignedIn = false` when `vault.delete()` failed (leaving a fresh relaunch signed in). Fixed Mac `DriveAuth` (`DriveAuth.swift`, `DriveClient.swift`, `SettingsCaptureTab.swift`) with an injectable `TokenVault` seam, `completeSignIn` requiring a non-empty `refresh_token` and succeeding `vault.save` (`DriveError.missingRefreshToken` / `.keychainSaveFailed`), and `signOut() -> Bool` deleting from the vault before clearing memory and surfacing an error in `SettingsCaptureTab` instead of `"Signed out."`. Fixed iOS `TokenStore` / `DriveAuth` / `ConnectScreen` (`DriveTokenStore.swift`, `DriveAuth.swift`, `ConnectScreen.swift`) with atomic `commitSignIn` / `commitSignOut` that persist/delete before mutating state and expose `signOutError`. Verified in `test-drive-store.sh` (28/28 pass), `test-ios-capture-queue.sh` (503/503 pass), and `ArchiveCaptureiOS` iOS Simulator build.

### S-271 · Command-line archive and Notes searches can present incomplete results as complete

- **Raised:** 2026-12-12 · `W50.rc3-variant-silent-success` · S2 source suspect at `01e05c777` (Codex gpt-6.2-sol).
- **Where:** `ArchiveView.indexedText` and `readText` turn failed PDF text reads into an empty body with a health code, but `ArchiveView.search` discards that code in its reply. `NotesView.readableItem` returns nil on `.unavailable` or `.tooLarge` and `NotesView.search` skips that occurrence.
- **Suspected behaviour:** A visible file whose contents cannot be read can disappear from a normal CLI or MCP search reply without an incomplete-result indication. Snapshot checks catch changes to the inventory, but a stable decode or size failure can pass them. A caller can take an empty reply as proof that its search term occurs nowhere in the selected scope.
- **Would confirm or clear it:** Query one unique term on scratch scopes through the CLI and MCP. For Archive use an inventoried password-locked PDF with a unique body term. For Notes place one filesystem-readable Markdown file with invalid UTF-8 inside a canonical item folder, leaving it discoverable. Compare against the valid note with the same term. Compare the replies with healthy hits, real zero hits, a PDF that genuinely has no OCR, and an excluded item. Preserve the existing exclusion contract.
- **Status:** `fixed` — verified and fixed in `W50.rc3-suite-s271-verify` (this commit, cross-family Gemini). Reproduced on unpatched code across both CLI and MCP: a visible password-locked PDF in Archive and a visible invalid-UTF-8 Markdown file in a canonical Notes item folder both produced normal `rows` replies with no completeness indicator. Fixed `ArchiveView.search` (`PDFText.isReadFailure`) and `NotesView.search` (`readableItem == nil`) to emit `complete: Bool` (and `unreadableCount: Int` when `> 0`) in CLI/MCP search replies while keeping healthy hits, real zero hits, genuinely un-OCRed PDFs (`missing_ocr`), and excluded unreadable items reporting `complete: true` (preserving the exclusion contract). Regression: `MCPStdioTests.searchDistinguishesCompleteResultsFromUnreadableFilesAcrossCLIAndMCP`.

### S-272 · A delayed Zotero auto-fill response can present a sheet for a note that is no longer selected

- **Raised:** 2026-12-13 · `W50.rc3-variant-background-races` · S2 source suspect at `a7002b8bf` (Codex source audit).
- **Where:** `EditorFormatting.autoFillFromZotero` in `ArchiveNotes/macOS/Sources/ArchiveNotes/Editor/EditorFormatting.swift`, its `zoteroAutoFillModel` sheet in `NoteEditorPane`, and the selection-change path that calls `clearZoteroAutoFillReference` without cancelling or clearing the auto-fill task/model.
- **Suspected behaviour:** The task captures note A's ID, then awaits the editor flush, note reload and Zotero response without checking that `currentItemID` is still A. If the operator switches to note B while the request is in flight, the late response assigns a model containing A to the pane for B and presents the sheet. The confirmation closure still edits A, so an operator can apply fetched metadata to the wrong note while looking at B; dismissing or changing selection does not invalidate the late result.
- **Would confirm or clear it:** On unpatched code, create two notes with different titles and one attached Zotero reference on A. Hold the auto-fill response, invoke Auto-fill on A, switch to B, then release the response. Confirmed if the A model/sheet appears while B is selected, and applying it changes A without a selection warning. Cleared if the late result is discarded and any existing sheet is dismissed or retargeted when selection changes. Keep successful same-note and response-failure controls.
- **Confirmed:** On unpatched code, holding the Zotero response for note A, switching `FormattingContext.currentItemID` to note B, and releasing the response failed `ZoteroAutoFillTests.selectionChangeDuringAutoFillDiscardsStaleSheet` because the in-flight task was neither cancelled nor guarded against selection changes and surfaced A's result over B without clearing the sheet/error or guarding the confirm closure.
- **Status:** `fixed` (2026-12-13, `W50.rc3-notes-s272-verify`). `FormattingContext` now tracks a cancellable, generation-guarded `zoteroAutoFillTask`, cancels/clears the task, sheet model, and error whenever `currentItemID` changes (`cancelZoteroAutoFill()`, also called from `NoteEditorPane`'s `.onChange(of: nav.selectedItemID)` and `.onDisappear`), re-checks task cancellation, generation, and `currentItemID == id` after every `await`, and re-checks `currentItemID == item.id` inside the `ZoteroAutoFillModel` save closure before calling `applyZoteroAutoFill`. Regressions and controls for delayed response on switch, dismissing an already-open sheet + blocking stale confirm, same-note success, and response failure all pass (`ZoteroAutoFillTests`).

### S-273 · An unresponsive MCP request can hold the stdio session forever after cancellation

- **Raised:** 2026-12-13 · `W50.rc3-variant-background-races` · S2 source suspect at `a7002b8bf` (Codex source audit).
- **Where:** `MCPStdio.handle`, `waitForReply` and the `notifications/cancelled` branch in `packages/ArchiveSuiteCLI/Sources/archivesuite/MCPStdio.swift`.
- **Suspected behaviour:** After forwarding a request, `activeTask` waits on a checked continuation until the SDK sends that request's reply. The cancellation notification only sets `cancelled`; it does not resume the continuation, set a deadline, or cancel the operation that may be hung in a synchronous archive or Notes read. `handle` awaits the old `activeTask` before admitting every later request, so one unresponsive request can leave the entire MCP client session without replies indefinitely. The ten-second guard in `write` covers a blocked output pipe, not a handler that never produces a reply.
- **Would confirm or clear it:** On unpatched code, use a transport/handler seam that forwards one request but never sends its reply. Send its cancellation notification, then send a second harmless request. Confirmed if the second request receives no bounded error or disconnect while `activeTask` remains occupied. Cleared if cancellation or a request deadline releases the slot and the second request gets a normal reply; retain controls for a normal reply and a client that stops reading during publication.
- **Status:** `fixed` — verified and fixed in `W50.rc3-suite-s273-verify` (this commit, cross-family Gemini). Reproduced on unpatched code via an in-process `MCPStdio` pipe/handler seam (`S273MCPStdioSeamTests.cancelledUnresponsiveRequestReleasesSessionSlotForNextRequest`): forwarding a request whose handler never replied, sending `notifications/cancelled`, and sending a subsequent `ping` hung indefinitely waiting on `activeTask`. Fixed `MCPStdio` to enforce bounded `requestTimeout` (default 30s, returning `-32603`/`unavailable` before releasing the slot) and `cancelTimeout` (default 2s, suppressing reply and releasing the slot) whenever `!publishing`, and scoped `retainUntilSent(_:for:image:)` to `activeID == id && !cancelled` so late abandoned handlers cannot retain leases. Preserves S-144 publication/lease controls and S-259 stalled-output controls. Regressions: `S273MCPStdioSeamTests.cancelledUnresponsiveRequestReleasesSessionSlotForNextRequest` and `unresponsiveRequestHitsDeadlineAndReleasesSessionSlot`.

### S-274 · A restored Process Files queue can run a replacement archive at the saved paths

- **Raised:** 2026-12-13 · `W50.rc3-variant-archive-isolation` · S2 source suspect at `a38d25da8c8b2a274b799fa01a2ae9c986bf9198` (Codex source audit).
- **Where:** `ProcessorCore.ProcessingRunQueue.Batch` and `ProcessingQueueFiles.restore` (`ArchiveProcessor/ProcessorCore/Sources/ProcessorCore/ProcessingRunQueue.swift`), `ProcessingQueueStore.persist`, and `OCRView.advanceRunQueueIfReady` (`ArchiveProcessor/macOS/Sources/ArchiveProcessor/Views/OCRView.swift`).
- **Suspected behaviour:** intake deduplication uses `ProcessFilesTree.fileIdentity` (device/inode), but a queued `Batch` serializes only URLs. After the queued archive is replaced, moved, or its files are swapped at the same paths, restore and advance retain the URLs; the view checks only `fileExists` before admitting them to Process Files. A later run can therefore OCR the replacement and write derived PDFs, tags or catalogue records as if they were the queued archive. This is a wrong-archive action, not merely stale display state.
- **Would confirm it:** on unpatched scratch archives A and B, queue A's file while another run is active, persist the queue, replace A's file or folder with B at the same path, relaunch and Resume Queue. Confirmed if the admitted batch contains the replacement without a refusal naming the changed identity, and any output/tag/catalogue write follows B. Keep controls for an unchanged inode, a missing queued file, and a different path.
- **Status:** `fixed` — verified and fixed in `W50.rc3-proc-s274-verify` (this commit, cross-family Gemini). Reproduced on unpatched code: queueing scratch archive A's file, persisting the queue, replacing A at the same path with archive B (new inode), and restoring/advancing admitted B without recording or verifying intake file identity. Fixed `ProcessorCore.ProcessingRunQueue.Batch` (`ProcessingRunQueue.swift`) to persist `fileIdentities` (`volumeUUID:dev:ino` via `ProcessingRunQueue.fileIdentity`), preserve them across `appendBatches` / `ProcessingQueueFiles.restore`, and verify them via `Batch.checkFiles` / `ProcessingQueueStore.checkFiles`; `OCRView.advanceRunQueueIfReady` now refuses any batch with changed source identity before admitting or starting Process Files (zero output/tag/catalogue write for B) while retaining unchanged-inode, missing-file, and different-path controls. Regression: `ProcessingQueueStoreTests.testRestoredQueueRefusesReplacementArchiveAtSamePathAndKeepsControls` (`ArchiveProcessorUnit` 193 executed, 2 skipped, 0 failures). No migration written: nothing to migrate.

### S-275 · A Process Files recovery journal can resume against a replacement archive

- **Raised:** 2026-12-13 · `W50.rc3-variant-archive-isolation` · S2 source suspect at `a38d25da8c8b2a274b799fa01a2ae9c986bf9198` (Codex source audit).
- **Where:** `OCRProcessor.pendingRunFingerprintV2` / `pendingRunIsSelfConsistent` and `PendingRunIdentityV2` (`ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/OCRProcessor+Pipeline.swift`, `ArchiveProcessor/ProcessorCore/Sources/ProcessorCore/PendingRunIdentityV2.swift`), plus `pendingBatchIsSelfConsistent` and `resumeBatch` in `OCRProcessor+Pipeline.swift`.
- **Suspected behaviour:** the interrupted-run and paid-batch journals bind their persisted identity to standardized input paths (and settings/results), not to the archive marker, root instance, file inode or source bytes. `resumeRun` and `resumeBatch` accept a journal whose path-only fingerprint still matches after a file or archive is replaced at that path, then reconstruct jobs from those URLs and can materialize the saved OCR result, tags or catalogue output for the wrong archive. The mixed-PDF journal is a separate control: its source digests are checked and is not part of this suspect.
- **Would confirm it:** create a scratch interrupted or paid journal for archive A, replace the input with archive B at the same path without changing the journal, and invoke the corresponding Resume action. Confirmed if self-consistency passes and processing reads or writes B, rather than refusing with a source-identity mismatch. Keep controls for unchanged input, changed bytes at the same path, and a journal whose settings/results were tampered with.
- **Status:** `fixed` — verified and fixed in `W50.rc3-proc-s275-verify` (this commit, cross-family Gemini). Reproduced on unpatched code: `PendingRunIdentityV2` produced identical SHA-256 digests before and after replacing scratch archive A's file at the same path with archive B, allowing `pendingRunIsSelfConsistent` / `pendingBatchIsSelfConsistent` and `resumeRun` / `resumeBatch` to accept the replacement archive. Fixed `SourceFileIdentity` (`volumeUUID:dev:ino` + streaming SHA-256 in `PendingRunIdentityV2.swift`) and wired `sourceIdentities` into `PendingRun`, `PendingBatch`, `PendingRunIdentityV2`, `PendingBatchLifecycleIdentityV1`, `startProcessing`, `performBatchOCR`, `pendingRunIsSelfConsistent`, `pendingBatchIsSelfConsistent`, `checkForPendingBatch`, `resumeRun`, and `resumeBatch`: replacing archive A with B or modifying bytes in place at the same path now fails self-consistency and causes `resumeRun` / `resumeBatch` to refuse with a source-identity mismatch before any read or write while preserving unchanged-input and tampered-journal controls. Regressions: `PendingRunFingerprintTests.testSourceFileIdentityDetectsReplacementAndInPlaceByteEdits` (`ArchiveProcessorUnit` 193 executed, 2 skipped, 0 failures) and `BatchResumeTestDriver` section 26 (`test-batch-resume.sh` 454/454 pass, `test-run-quit-resume.sh` 49/49 pass). No migration written: nothing to migrate.

### S-276 · A previously received relay photo can lose its last recoverable copy after a Wi-Fi move

- **Raised** 2026-12-13 · W49.proc-arch-review · Codex GPT-6.2 Astra at `7929f1177`.
- **Where and effect** FileRelayReceiver.scanOnce handles a matching processed fingerprint before it consults CaptureSession.supersedingGroup. With source deletion enabled it can renew the receipt and delete the replayed JPEG although the new group’s backup has gone missing. The S-257 test starts with an old relay object that has never been scanned, so it reaches the byte comparison.
- **Verify** On a scratch local relay accept the old group first, move the page over Wi-Fi, and keep the session resumable with another page. After relaunch replay the old object, with the replacement present and then missing. Require recoverable original bytes and no fresh acknowledgment in the missing case. Compare against the existing unprocessed-object control.
- **Status** `fixed` · Verified and fixed in `W49.proc-s276-verify` (this commit, cross-family Gemini). Reproduced on unpatched code in `FileRelayTestDriver`: after accepting `(s276-old, 276)` over local relay, moving it to `s276-new` over Wi-Fi, keeping the session resumable with `s276-other`, and relaunching, replaying `(s276-old, 276)` hit the `processed[k].fp == fp` branch before consulting `CaptureSession.supersedingGroup`, renewing the receipt and deleting the replayed JPEG even when `s276-new`'s backup was missing. Fixed `FileRelayReceiver.scanOnce` to consult `s.supersedingGroup(for:seq:chain:)` inside the `processed[k].fp == fp` branch before renewing any receipt or deleting source files: when the replacement backup exists and matches bytes it drops the stale object without writing a fresh receipt; when missing or altered it quarantines the JPEG and writes no receipt. Regressions: `FileRelayTestDriver` S-276 cases (`test-filerelay.sh` 40/40 pass, retaining the S-257 unprocessed-object control). No migration written: nothing to migrate.

### S-277 · An interrupted run with a saved Finder-based page classification can lose Resume after an update

- **Raised** 2026-12-13 · W49.proc-arch-review · Codex GPT-6.2 Astra at `7929f1177`.
- **Where and effect** Before e6b8e298b, a routed clipping could store `finder_tag` in `PageReaderPlan.Entry.kind.source`. `PageKind.init(from:)` still decodes `Source` strictly, but the raw value was removed. `loadPendingRun` therefore can reject the whole record, including readings already paid for. `checkForPendingBatch` initially preserves an unreadable file. Also check the standard Start guard, which tests whether decoding succeeds.
- **Verify** Create a valid fingerprinted journal with the earlier app on scratch input and a stub reader, with one completed page and one pending. Open it after the update and inspect Resume, the frozen reader, and the number of requests. An attempted new run must preserve the old journal until explicit dismissal. Compare a classifier-sourced journal and a fresh run under the new tag-independent rule.
- **Status** `fixed` · Verified and fixed in `W49.proc-s277-verify` (this commit, cross-family Gemini). Under the owner's 2026-08-01 no-production-material directive (`e6b8e298b` retired `finder_tag` with no backward-compatible parsing), `loadPendingRun` intentionally rejects a pre-1.0 `"finder_tag"` `PageKind.Source` and `checkForPendingBatch` preserves the unreadable file on disk with explicit Dismiss guidance; however, reproduced on unpatched code in `RunQuitResumeContract`: `OCRProcessor.startProcessing` checked `Self.loadPendingRun() != nil` instead of file occupancy, bypassing the top-level Start guard (failing to stop early with explicit Dismiss guidance and falling through to `beginCatalogueRun`'s resume-only refusal). Fixed `startProcessing`'s top-level guard (`OCRProcessor+Pipeline.swift`) to check `Self.workingOutputOccupied(Self.pendingBatchURL) || Self.workingOutputOccupied(Self.pendingRunURL) || (Self.workingOutputOccupied(Self.pendingMixedPDFURL) && resumingMixedPDF == nil)`, preserving any unreadable pending journal byte-for-byte with zero OCR requests until explicit `dismissPendingRun()`, while keeping a valid classifier-sourced journal resumable (1 request for the pending page) and allowing a fresh run after dismissal. Regressions: `RunQuitResumeContract.unreadablePendingRunPreservedOnStart` (`test-run-quit-resume.sh` 52/52 pass; `test-batch-resume.sh` ALL PASS). No migration written: nothing to migrate.

### S-278 · Stop can promise Resume Run during a review that has no recovery record

- **Raised** 2026-12-13 · W49.proc-arch-review · Codex GPT-6.2 Astra at `7929f1177`.
- **Where and effect** The S-186 `ReviewStopButton` tells every operator the pages already read can be resumed. A fresh `preOCRedInput` run calls `performPreOCRedProcessing` before any `PendingRun` is created. It reaches the shared review sheets, whereas `OCRProcessor.cancel()` can retain only recovery state that exists. Its collection run record stores settings and does not supply Resume Run.
- **Verify** Use a generated searchable PDF with a preclassified page in an off-screen pre-OCRed run that reaches Confirm Box & Folder Labels. Compare the Stop confirmation with the actual recovery control after stopping. Repeat with a journalled ordinary run, and check Keep Working in both. The confirmation should describe what the operator can recover on each route.
- **Status** `fixed` · Verified and fixed in `W49.proc-s278-verify` (this commit, cross-family Gemini). Reproduced on unpatched code in `RunQuitResumeContract.reviewStopConfirmationMatchesRecovery`: a fresh `preOCRedInput` run reaching Confirm Box & Folder Labels had `activePendingRun == nil`, `activePendingBatch == nil`, and `activePendingMixedPDF == nil`, and stopping left `pendingRunBackend == nil` (no Resume Run available), yet `ReviewStopButton` still promised `"The pages already read are kept, and Resume Run carries on from them."` Fixed `ReviewStopButton.informativeText(for:)` (`ManualSegmentTagView.swift`) to mirror `OCRProcessor.cancel()`'s recovery retention: naming `Resume Run` for `activePendingRun`, `Resume Batch` for retained paid batches, `Resume PDFs` for `activePendingMixedPDF`, and stating that there is no saved recovery record (stopping ends the run without Resume Run) when none exists. Regressions: `RunQuitResumeContract.reviewStopConfirmationMatchesRecovery` (`test-run-quit-resume.sh` 60/60 pass, including pre-OCRed vs journalled ordinary runs and Keep Working controls). No migration written: nothing to migrate.

### S-279 · Processing History can count one Qwen read when a page needed two paid requests

- **Raised** 2026-12-13 · W49.proc-arch-review · Codex GPT-6.2 Astra at `7929f1177`.
- **Where and effect** After 43ee00da4 the compatible client sets `providerRequestCount` to two after a retry. `PageReaders.Measured` uses it for `dollars`, but `performOCRCallUntracked` takes only `.detail`. `RunHistorySnapshot.makeRun` adds base, second-reader and routing/layout estimates. The refusal and escalation paths can also calculate a single second-reader cost. The paid-request ledger accounts for admissions separately.
- **Verify** Use two stub replies (cut off, then success) for one direct Qwen page and one Gemini refusal recovered by Qwen. Inspect the saved History estimate and the paid-request meter against a successful one-request control at the same model price. Use the batch refusal collector as a parity check. No paid requests are needed.
- **Status** `fixed` · Verified and fixed in `W49.proc-s279-verify` (this commit, cross-family Gemini). Reproduced on unpatched code in `OpenRouterTestDriver.s279HistoryAndRefusalRereadChecks` using stubbed cut-off-then-success replies (zero paid requests): the paid-request meter doubled on reread, while `ProcessingHistory` recorded `delta = 0.0` (instead of `+0.002725`, 1× Qwen page price) on direct Qwen pages, Gemini refusals recovered by Qwen, and the batch refusal collector parity path. Fixed `RunHistorySnapshot.makeRun` & `spentSoFar` (`ProcessingHistory.swift`) and `OCRProcessor.makeHistoryRun` (`OCRProcessor+Pipeline.swift`) to add `extraProviderRequests` cost for primary-model rereads, `OCRRefusalFallback.readRefusedPage`/`read` (`OCRRefusalFallback.swift`) and `OCRCascade.resolve` (`OCRCascade.swift`) to multiply second-reader cost/spend by `max(1, providerRequestCount ?? 1)` without double-counting, and `OCRProcessor+OCR.swift` to scale kind-routed `PageReaderRecord.estimatedCost` and batch newspaper whole-page fallback cost/requests by `providerRequestCount`. Regressions: `OpenRouterTestDriver.s279HistoryAndRefusalRereadChecks` (`test-openrouter.sh` 850/850 pass, `test-ocr-refusal.sh` 50/50 pass, `test-processing-history.sh` 26/26 pass). No migration written: nothing to migrate.

### S-280 · Processor can offer a new helper download while the previous working copy is still in staging

- **Raised** 2026-12-13 · W49.proc-arch-review · Codex GPT-6.2 Astra at `7929f1177`.
- **Where and effect** S-185 restores an interrupted replacement in `ModelDownloads.sweep`. The only production caller found is the standalone app’s `DownloadRunner`. Processor’s `NewspaperLayout`, `ScanNewspaperLayout` and `HandPlacer` checks look at the final location. Also, both `install` and `sweep` ignore a failed restore move before cleaning staging.
- **Verify** In a private model home, leave a working fixture in `.download-…/replaced-Runtime` at the recorded interruption point. Use Processor’s normal availability/download entry point offline and check that the working copy is recovered. Simulate one refused restore and require that copy to survive for retry. Controls should retain a concurrent winner and an unrelated live download.
- **Status** `fixed` · Verified and fixed in `W49.proc-s280-verify` (this commit, cross-family Gemini). Reproduced on unpatched code in `VisionOCRKitTests/ModelDownloadsRecoveryTests`: with working fixtures left in `.download-…/replaced-Runtime`, `replaced-<newspaperLayout>`, `replaced-doclayout-yolo.mlmodelc`, and `replaced-Hands` under a private model home, `NewspaperLayout.isInstalled`/`download`, `ScanNewspaperLayout.isInstalled`/`download`, and `HandPlacer.isInstalled`/`download` all failed offline; additionally, a refused restore move in `ModelDownloads.sweep` (read-only parent) deleted `staging/replaced-Runtime` so retry lost the working copy. Fixed `ModelDownloads.swift` to add lock-tracked `activeStaging` and `restoreReplaced(for:home:restore:)` called from `Item.installed(_:)` (recovering interrupted replacements offline while preserving concurrent winners and unrelated live downloads), to keep `staging` intact whenever a restore move throws in `sweep` or `install`, and updated `HandPlacer.download` (`HandPlacer.swift`) to return early when `isInstalled` succeeds after recovery. Regressions: `VisionOCRKitTests/ModelDownloadsRecoveryTests` (4/4 pass: offline recovery, `sweep` refused-restore survival & retry, `install` refused-restore survival & retry, concurrent-winner and unrelated-live-download controls) and `test-newspaper-layout.sh` (70/70 pass). No migration written: nothing to migrate.

### S-281 · The endnote replay can skip a reference above the Notes heading

- **Raised** 2026-12-13 · W49.proc-arch-review · Codex GPT-6.2 Astra at `7929f1177`.
- **Where and effect** In `PrintedNoteLinks.linkSingleSequence`, the matcher accepts markers above the heading on the opening Notes page. `BackmatterScope.bodyPages` ends before that page, so `scopedTargets` cannot offer it to the optional marker pass. On a generated six-page book the shipped matcher linked markers on pages 0, 1 and 5 to definitions on page 5. After removing just marker 3 from page 5, `backmatterRouting` offered label 3 on pages 1–4 only (zero-based). The router currently feeds the experiment.
- **Verify** Extend `PrintedNoteLinkDefinitionTests` with a single-column book whose last body paragraph and Notes heading share a physical page. Verify that a missing marker above that heading is eligible, references in the definitions below stay excluded from marker matching, and a page containing only notes adds no gratuitous body search. Use the exact replay’s `endnote-targets` path as well.
- **Status** `fixed` · Verified and closed in `W52.proc-note-link-def-and-router` (cross-family Gemini verification of the `ea017f92d` `openerHasBody` fix in `PrintedNoteLinks.linkSingleSequence`). Added Swift regression `PrintedNoteLinkDefinitionTests.testMidPageNotesOpenerRoutesMissingBodyMarkerAboveHeadingAndExcludesDefinitions` (`swift test --filter PrintedNoteLinkDefinitionTests`: 14/14 passed) confirming that on a 6-page single-column book whose last body paragraph and `NOTES` heading share page 5, a missing marker above the heading is offered on page 5 by both `backmatterRouting` and `unlinkedTargets`, a stray marker in the definitions below the heading stays excluded from matching, and a notes-only opening page adds no gratuitous body search; plus Python `TargetGatedRoutingTests.test_endnote_targets_route_shared_body_and_notes_opener_only_when_targeted` (`test_note_link_vlm_replay_v2.py`: 26/26 passed, 1 skipped).

### S-282 · The Advisor can describe a deliberate speed trade-off as a measurement tie

- **Raised** 2026-12-13 · W49.proc-arch-review · Codex GPT-6.2 Astra at `7929f1177`.
- **Where and effect** `SettingsSolver.explain` distinguishes an under-floor difference from a faster pick inside the operator’s one-point preference. `SettingsSheetModel.Words.why` rewrites both as “within the measurements’ margin of error,” and `SettingsAdvisorSheet` renders the rewritten reason. If the faster option also costs more, the solver’s unequal-price branch can call it cheaper.
- **Verify** Drive the existing S-256 fast-reader example (0.75 points behind, 0.5-point floor) through the card shown in the Advisor. Check that the displayed reason names the chosen speed trade-off. Include a true tie and a faster but more expensive option. Verify that the selected reader stays correct.
- **Status** `fixed` · Verified and fixed in `W49.proc-s282-verify` (this commit, cross-family Gemini). Reproduced on unpatched code in `SettingsSolverTestDriver.pairedLeaderChecks`: driving the S-256 fast-reader example (0.75 points behind, 0.5-point floor, `.fastestWithinPoint`) through `SettingsSheetModel` produced `"As good as the best choice this collection can use, within the measurements' margin of error, and faster."`, and a faster-but-more-expensive option ($4.00 vs $1.00/1,000 pages) caused `SettingsSolver.explain` to emit `"cheaper, $4.00 against $1.00 per 1,000 pages"` and `SettingsSheetWords.why` to call it `"within the measurements' margin of error, and cheaper."`. Fixed `SettingsSolver.explain` (`SettingsSolver.swift`) to check `.fastestWithinPoint` (`p.hours < b.hours`) before cost and only call a route `"cheaper"` when `p.usd < b.usd` (describing a faster-but-pricier pick as `"faster (costs … against …)"`), and fixed `SettingsSheetWords.why` (`SettingsSheetModel.swift`) to distinguish `"within your one-point preference"` (`"Within one point of the best choice this collection can use (your one-point preference), and …"`) from under-floor ties (`"within the measurements' margin of error"`). Regressions: `SettingsSolverTestDriver` S-282 checks (`test-settings-solver.sh` ALL PASS, `test-settings-sheet.sh` ALL PASS). No migration written: nothing to migrate.

### S-283 · Advanced Settings can quote obsolete scores for the on-device reader

- **Raised** 2026-12-13 · W49.proc-arch-review · Codex GPT-6.2 Astra at `7929f1177`.
- **Where and effect** The shipped `apple-fm-27` row and `r1-foundation.md` use strict scores of 42.7 for the on-device reader and 83.2 for Apple Vision. `settings_routes.py` still emits 42.4 and 83.1 in the lower-scoring explanation. `SettingsAdvanced.why` presents it and `SettingsTabsTestDriver` pins the old prefix.
- **Verify** Generate the row from the existing measurement and compare the two figures in the Advanced reason to the strict scores for the same pages. Check that other Advanced reasons still describe their own route. No benchmark rerun is needed.
- **Status** `fixed` · Verified and fixed in `W49.proc-s283-verify` (this commit, cross-family Gemini). Reproduced on unpatched code in `SettingsTabsTestDriver.routeTiers`: `SettingsAdvanced.why` for `apple-fm-27` reported `"Apple Vision scored 83.1 on the same 96 pages, against 42.4 for the on-device model..."` while `r1-foundation.md` and `apple-fm-27.figures.overall.strict` use the rescored 83.2 and 42.7 strict scores. Fixed `ArchiveProcessor/scripts/segbench/settings_routes.py` to emit 83.2 and `fm["overall"]["strict"]` (42.7), regenerated `settings-routes.json`, `settings-routes-app.json`, and the prototype `figures.json`/`prototype.html`, updated the matching doc comments in `OnDeviceModelClient.swift` and `ProviderModels.swift`, and updated `SettingsTabsTestDriver` to pin the rescored 83.2 / 42.7 comparison while verifying all other Advanced routes still describe their own route. Regressions: `test-settings-routes.sh` ALL PASS; `SettingsTabsTestDriver` ALL PASS. No migration written: nothing to migrate.

### S-284 · The recovery notice can continue asking for a photo after a matching resend restored it

- **Raised** 2026-12-13 · W49.proc-arch-review · Codex GPT-6.2 Astra at `7929f1177`.
- **Where and effect** `CaptureSession.init` takes a snapshot of damaged folders for `LiveCaptureView`. After a byte-matching resend, `ingest` can durably restore the missing roster entry but does not update that list. The S-261 check inspects a newly constructed session after recovery.
- **Verify** Extend the S-261 scratch stale-roster fixture. Inspect `damagedManifestSessions` and the notice in the same session after a matching resend. A conflicting resend and a different still-damaged session must continue to show the warning.
- **Status** `fixed` · Verified and fixed in `W49.proc-s284-verify` (this commit, cross-family Gemini). Reproduced on unpatched code in `LiveCaptureRecoveryReviewTests` (`runTestS261`): after a byte-matching resend durably restored the unlisted original into `manifest.json`, `stale.damagedManifestSessions` remained non-empty in the same `CaptureSession` instance (both alone and alongside a sibling damaged session). Factored `CaptureSession.folderNeedsRecovery(_:fm:)` from `damagedManifestSessions(under:fm:)` (`CaptureSession.swift`) and added `refreshDamagedManifestStatusForIncomingFolder()` called after `finishPhotoPublication` in `ingest(...)`, so a matching resend clears the restored active session from `@Published damagedManifestSessions` immediately while conflicting resends and any other still-damaged session folders keep their warning. Regressions: `LiveCaptureRecoveryReviewTests` S-284 checks (`test-recovery.sh` ALL PASS). No migration written: nothing to migrate.

### S-285 · A held capture session can replace a damaged manifest after its recovery copy failed

- **Raised** 2026-12-13 · W49.proc-arch-review · Codex GPT-6.2 Astra at `7929f1177`.
- **Where and effect** In `CaptureSession.latestUnprocessedSession`, an Android drain hold keeps the old session active. If saving the damaged manifest beside the original fails, the catch logs it and still returns the folder for reuse. A later successful manifest write can replace the only copy of the damaged record. The S-260 evidence checks successful preservation.
- **Verify** Use the S-260 scratch Android hold with a damaged manifest. Refuse only publication of its recovery copy, allow a later ordinary manifest save, and compare the original evidence bytes and photos before and after. Check that an existing good evidence copy is preserved and recovery can proceed when storage accepts the copy.
- **Status** `fixed` · Verified and fixed in `W49.proc-s285-verify` (this commit, cross-family Gemini). Reproduced on unpatched code in `LiveCaptureRecoveryReviewTests` (`runTestS260`): on an Android-held session with a damaged `manifest.json`, blocking only `.withoutOverwriting` creation of `manifest.damaged.json` (broken symlink) caused `CaptureSession.latestUnprocessedSession` to log the catch and still return the damaged folder for reuse, so the next ordinary `ingest` overwrote `manifest.json` and destroyed the only copy of the damaged bytes. Fixed `CaptureSession.latestUnprocessedSession` (`CaptureSession.swift`) to refuse reusing a held folder whenever `manifest.json` exists, no regular `manifest.damaged.json` evidence file already exists, and reading or writing `manifest.damaged.json` fails (falling through to a fresh session while keeping `damagedManifestSessions`, the original damaged `manifest.json`, and its photos untouched); once storage accepts the copy recovery proceeds, and an existing good `manifest.damaged.json` is preserved across relaunch. Regressions: `LiveCaptureRecoveryReviewTests` S-285 checks (`test-recovery.sh` 356/356 pass). No migration written: nothing to migrate.

### S-286 · The missing-photo warning can ask for a retake after the Mac already received the photo

- **Raised** 2026-12-13 · W49.proc-arch-review · Codex GPT-6.2 Astra at `7929f1177`.
- **Where and effect** Android `CaptureViewModel` and iOS `CaptureQueue.restore` include `needsResend` photos in the missing-file notice. An uploaded page can need a resend of edited metadata while its original bytes are safe on the Mac. A lost acknowledgment can leave the phone uncertain about receipt as well. Both apps assert the page never reached the Mac.
- **Verify** Restore a synthetic uploaded page with updated tags awaiting resend and its phone JPEG missing, keeping a confirmed Mac copy. Compare the notice with a never-sent page and a lost acknowledgment. The message should distinguish confirmed receipt from unknown receipt and indicate when the metadata update is missing.
- **Status** `fixed` · Verified and fixed in `W49.comp-s286-verify` (this commit, cross-family Gemini). Reproduced on unpatched code on both Android (`CaptureRestoreMissingTest`) and iOS (`CaptureReconnectDrainTests`): restoring a missing local JPEG for an uploaded page with `needsResend = true` (confirmed Mac copy awaiting updated tags/classification) or an interrupted/failed transfer (`UPLOADING`/`FAILED`, lost acknowledgment) produced the single blanket warning asserting the photo `"never reached the Mac"` and asking to `"Retake it"`. Added matching `restoreMissingWarning` helpers on Android (`CaptureModels.kt` / `CaptureViewModel.kt`) and iOS (`CaptureQueue.swift` / `CaptureViewModel.swift`) that distinguish (1) never-sent (`PENDING`) pages (`never reached the Mac. Retake...`), (2) unconfirmed transfers (`UPLOADING`/`FAILED`) (`receipt on the Mac could not be confirmed. Check the Mac before retaking...`), and (3) confirmed Mac copies with a missing local metadata resend (`UPLOADED` + `needsResend`) (`already reached the Mac, but its local file is gone so its updated metadata could not be resent. Review its tags on the Mac; no retake is needed.`), while still ignoring `UPLOADED` pages without a pending resend. Regressions: Android `CaptureRestoreMissingTest` (`testDebugUnitTest verifyRoborazziDebug` pass), iOS `CaptureQueueTests` (508/508 pass) + `CaptureReconnectDrainTests` S-286 check (`test-ios-capture-queue.sh` pass), `ios-build` clean, `lint-known-issues.sh` pass. No migration written: nothing to migrate.

### S-287 · The new Live Capture recovery notice may be hard to read in Light appearance

- **Raised** 2026-12-13 · W49.proc-arch-review · Codex GPT-6.2 Astra at `7929f1177`.
- **Where and effect** `LiveCaptureView` gives the recovery notice orange callout text on a ten-percent orange background. The earlier Processor contrast pass measured orange text on a different Light surface at 2.12:1. The S-261 VM test checks the new notice’s accessibility value and button, but does not measure these pixels.
- **Verify** Use the S-261 off-screen fixture in Light appearance and measure the explanatory text against its actual background with the project’s existing 4.5:1 check. Repeat in Dark and with no damaged session. Clear if the new notice meets the threshold.
- **Status** `fixed` · Verified and fixed in `W49.proc-s287-verify` (this commit, cross-family Gemini). Reproduced on unpatched code in the off-screen Tart VM (`ProcessorUITests.testLiveCaptureReportsOriginalMissingFromCaptureRecord` with `ScreenPixels.contrast(under:)`): in Light appearance, `live.damaged-manifest-notice` orange callout text on `.orange.opacity(0.10)` measured 2.13:1 (below the 4.5:1 WCAG AA threshold). Fixed `LiveCaptureView.swift` to use `.foregroundStyle(.primary)` on the explanatory text and standard button foreground on `Show in Finder`, keeping `.orange` on the warning icon and `.orange.opacity(0.10)` background. Re-measured in the off-screen VM: Light mode 14.07:1 (PASS), Dark mode 9.91:1 (PASS), and notice absent with no damaged session (PASS). No migration written: nothing to migrate.

### S-288 · An article’s Notes heading can hide an unrelated footnote on the other half of a scan

- **Raised** 2026-12-13 · W49.proc-arch-review · Codex GPT-6.2 Astra at `7929f1177`.
- **Where and effect** `articleEndnotes` marks the physical scan as a Notes page if one column contains a Notes section. `footnoteBody` then drops both halves. In a generated two-article book, adding definitions 2 and 3 on the left of scan 2 produced four article links but removed its independent right-side local link for note 1. The same right side linked in the one-heading book and on the isolated spread.
- **Verify** Combine the two-article and two-up fixtures in `PrintedNoteLinkDefinitionTests`. Keep the right side byte-for-byte identical while toggling the first article’s Notes heading and definitions on the left. Require the four correct article links and the right-side same-page link together. This belongs to the owner’s existing post-2.0 footnote work.
- **Status** `open` · Tracked in `W52.note-link-footnotes` with its existing scope and dependencies.

### S-289 · An ambiguous bare footnote number can fall back to a competing raised number

- **Raised** 2026-12-13 · W49.proc-arch-review · Codex GPT-6.2 Astra at `7929f1177`.
- **Where and effect** `PrintedNoteLinks.anchor` uses `resolved` to distinguish a bare number in the text from a different raised OCR label. In the strict scan, if both are plausible body markers and `resolved` returns nil, execution reaches the unconditional raised-label return. The punctuated-label branch returns the ambiguous result directly.
- **Verify** On a ruled page provide body markers 24 and 28, note text beginning “28 With” and an overlapping raised OCR label 24. Compare the resulting link to the punctuated form and to controls with only one plausible marker. A link to the wrong marker would confirm the suspect. This belongs to the existing post-2.0 footnote work.
- **Status** `open` · Tracked in `W52.note-link-footnotes` with its existing scope and dependencies.

### S-290 · Spurious "Printed note links may be incomplete" warning on the Quick Start sample broadside

- **Raised** 2026-12-13 · W50.beta-cold-read · Gemini + Codex (`gpt-6.2-sol`) at `ffb1833bf`.
- **Where and effect** Processing `01 Gettysburg Address - printed broadside.jpg` (a single-page printed broadside with no footnotes) in Archive Processor finishes with: `Printed note links may be incomplete or go to the wrong note in 1 output PDF (01 Gettysburg Address - printed broadside.jpg: PDF page 1 could not be read). Re-run it to try again.` The output PDF opens and searches normally in Reader, so this warning alarms first-time testers and tells them to re-run a healthy document.
- **Verify** Reproduce on scratch with `01 Gettysburg Address - printed broadside.jpg` (both Apple Vision `.accurate` and `.fast` / VM mode where applicable), trace why `PrintedNoteLinks` reports `PDF page 1 could not be read` on a single-page broadside, fix the false warning (or skip printed-note linking cleanly when no note structure exists / page read fails benignly), and add a regression test.
- **Status** `confirmed & fixed` (2026-12-13, `W50.beta-cold-read-s290-verify`). Reproduced on unpatched code in `TextLayerNoteLinkTests` (`TEXTLAYER_CATALOGUE_ONLY=notelinks`): when `.accurate` Vision throws `(Foundation._GenericObjCError error 0.)` (as in VMs without a Neural Engine or transient e5rt failures) while `.fast` Vision succeeds, `PrintedNoteLinks.read` failed instead of falling back to `.fast`, causing `PDFNoteLinkWriter.linkedCandidate` to emit `PDF page 1 could not be read`. Fixed `PrintedNoteLinks.read` and `PrintedNoteLinks.locatorBoxes` (`PrintedNoteLinks.swift`) to fall back to `.fast` Vision when `.accurate` throws a non-`CancellationError`, while preserving the `unreadPages` warning when both `.accurate` and `.fast` fail, and updated `NamesEstimateJourneyUITests.swift`. Regression: `TextLayerNoteLinkTests` S-290 + control checks (`TEXTLAYER_CATALOGUE_ONLY=notelinks test-text-layer.sh` ALL PASS).

### S-291 · Copy Archive Link after ⌘F in Reader targets extracted-text page 2 while footer reads `1 of 1`

- **Raised** 2026-12-13 · W50.beta-cold-read · Codex (`gpt-6.2-sol`) at `ffb1833bf`.
- **Where and effect** In Archive Reader's side-by-side viewer on a single-page processed PDF, pressing `⌘F`, searching for a word (e.g., `people`), dismissing Find, and choosing `Edit ▸ Copy Archive Link to This Page` copies an `archivereader://` link pointing to PDF page 2 (the extracted text page) even though the viewer footer reads `1 of 1`. Pasting that link into Archive Notes previews the extracted text page instead of the scan image unless the user explicitly clicks the scan pane first.
- **Verify** Reproduce in Reader's side-by-side viewer on a 2-page (1-scan + 1-extracted-text) processed PDF: search via `⌘F`, dismiss Find, invoke `Copy Archive Link to This Page`, and check the copied page number vs the visible logical page (`1 of 1`). Fix so `Copy Archive Link to This Page` targets the scan page (or stays consistent with the displayed logical page) after Find, and add a regression test.
- **Status** `confirmed & fixed` (2026-12-13, `W50.beta-cold-read-s291-verify`). Reproduced on unpatched code in `DocumentPageLinkTests.testCopyArchiveLinkAfterFindDismissalTargetsScanPage` (3 failures): `applyCurrentMatch()` moved `focusedPane` from `.left` to `.right` to show a match on the extracted-text page and `endFind()` never restored it, so `focusedPageNumber` stayed `2` after dismissing Find. Fixed `DocumentViewerModel` (`DocumentViewerModel.swift`, `DocumentViewerModel+FindLinksAndPreload.swift`) to record `paneBeforeFind` when `applyCurrentMatch()` transiently moves focus and restore it in `endFind()` unless the user explicitly focused a pane via `focusPane(_:)` or `paneTookFocus(_:)`. Regression: `DocumentPageLinkTests.testCopyArchiveLinkAfterFindDismissalTargetsScanPage` (`ArchiveReaderTests` 1264 executed, 11 skipped, 0 failures).

### S-292 · OCR Failures sheet shows raw Objective-C error, irrelevant API-key hint for Apple Vision, and `file(s)` pluralization

- **Raised** 2026-12-13 · W50.beta-cold-read · Gemini + Codex (`gpt-6.2-sol`) at `ffb1833bf`.
- **Where and effect** When Apple Vision OCR fails in Archive Processor, the **OCR Failures** sheet displays raw `(Foundation._GenericObjCError error 0.)`, suggests checking `"your key in Settings › Accounts"` even though the run used on-device Apple Vision (no API key), and uses mechanical `1 file(s)` / `Retry 1 File(s)` pluralization.
- **Verify** Drive the OCR Failures sheet / error formatter with an on-device Apple Vision failure (1 file and >1 files): confirm human-readable error messaging (no raw `Foundation._GenericObjCError`), no `"Settings › Accounts"` / API-key suggestion when the backend is Apple Vision, and proper singular/plural strings (`1 file` / `Retry 1 File` vs `2 files` / `Retry 2 Files`), with unit/UI regression tests.
- **Status** `confirmed & fixed` (2026-12-13, `W50.beta-cold-read-s292-verify`). Added `OCRFailurePresentation` (`ProcessorCore/Sources/ProcessorCore/OCRFailurePresentation.swift`) and wired `VisionClient.swift`, `OCRView+OCRRetrySheet.swift`, `OCRProcessor+Pipeline.swift`, and `ProcessableItemRow.swift`: opaque system/ObjC Vision errors (`Foundation._GenericObjCError`, `VNErrorDomain`, `Espresso`, `e5rt`) now display plain-English guidance, on-device Apple Vision remediation hints omit `"Settings › Accounts"` / API-key copy (retained for cloud providers), and the sheet/status bar use proper singular/plural (`1 file` / `Retry 1 File` vs `2 files` / `Retry 2 Files`). Regression: `OCRFailurePresentationTests` (`ArchiveProcessorUnit` 197 executed, 2 skipped, 0 failures).

### S-293 · Archive Notes formatting toolbar Blockquote button has accessibility description `"Lyrics"`

- **Raised** 2026-12-13 · W50.beta-cold-read · Gemini at `ffb1833bf`.
- **Where and effect** In Archive Notes' note-editor formatting toolbar, the Blockquote button exposes accessibility description `"Lyrics"` (`AXButton desc="Lyrics"`), likely inherited from an SF Symbol default label.
- **Verify** Inspect the formatting toolbar Blockquote button in Archive Notes (code + accessibility/UI test), set an explicit accessibility label/description (`"Blockquote"` or `"Quote"` matching its tooltip/menu title), and add a regression check.
- **Status** `confirmed & fixed` (2026-12-13, `W50.beta-cold-read-s293-verify`). Confirmed `FormattingToolbar.toggleButton` (`ArchiveNotes/macOS/Sources/ArchiveNotes/Editor/FormattingToolbar.swift`) had no `.accessibilityLabel(...)`, so SF Symbol `text.quote` inherited macOS's default `"Lyrics"` VoiceOver label. Factored `FormattingToolbar.ToggleButtonSpec` with explicit tooltip-matching accessibility labels (`"Blockquote"` for `an.editor.toolbar.quote` and explicit labels for all 8 toggle buttons) passed to `.accessibilityLabel(spec.accessibilityLabel)`. Regression: `FormattingActionTests.blockquoteToolbarButtonExposesBlockquoteAccessibilityLabelNotLyrics` (`ArchiveNotesUnit` green).

### S-294 · Inconsistent Help menus across the suite; Processor's `Handbook` opens raw GitHub Markdown

- **Raised** 2026-12-13 · W50.beta-cold-read · Gemini + Codex (`gpt-6.2-sol`) at `ffb1833bf`.
- **Where and effect** Archive Processor's `Help` menu includes `Handbook`, which opens raw GitHub Markdown (`ArchiveProcessor/REFERENCE.md`) in Safari, whereas Archive Reader and Archive Notes have no `Handbook` or Help guide item in their `Help` menus at all.
- **Verify** Audit the `Help` menu across all three Mac apps (Processor, Reader, Notes) and unify their user-facing Help/Quick Start entries so every app offers a consistent, historian-friendly help destination rather than a developer-facing raw GitHub Markdown file in only one app; add a regression check.
- **Status** `confirmed & fixed` (2026-12-13, `W50.beta-cold-read-s294-verify`). Unified the Help menu in `DiagnosticsCommands` (`packages/ArchiveCore/Sources/ArchiveCoreUI/Support/AppDiagnostics.swift`) so all three apps (Processor, Reader, Notes) expose `Help ▸ Quick Start Guide` pointing to their app-specific section in `docs/QUICK_START.md` (`AppDiagnosticsInfo.quickStartURL`), removed Processor's developer-facing `Help ▸ Handbook` (`ArchiveProcessor/REFERENCE.md`) from `ProcessorHelpCommands` (retaining `Run History` and Settings `?` benchmark links), and updated `ProcessorUITests.testHelpAndWindowMenusOfferHandbookDiagnosticsAndRunHistory`. Regression: `AppDiagnosticsTests.quickStartURLTargetsQuickStartGuideNotReferenceMarkdown` and `quickStartAnchorsMatchHeadingsInQuickStartDoc` (6/6 pass).

### S-295 · Notes search and the note list can report a failed read of an open index as "no matches" or an empty library

- **Raised:** 2026-12-13 · `W50.rc3-fresh-audit` (Claude Sonnet 5.5, third family) · S2 source suspect at `a817b53cb`. The Notes twin of [S-149](#s-149--an-open-sqlite-index-can-report-failed-searches-as-no-matches), which was fixed in Reader only.
- **Where:** `NotesIndex.rankedRows`, `searchRanked`, `allSummaries` and `additionalDates` in `packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Index/NotesIndex.swift` (lines ~558–660); callers `NotesModel.reloadItems`, `search`, `searchRanked` and `openIndexForQuery` in `ArchiveNotes/macOS/Sources/ArchiveNotes/Core/NotesModel+LibraryIndex.swift`.
- **Suspected behaviour:** Health is checked only when the index is opened (`NotesIndexer.openForQuery` / `openIndexForQuery` set `.unavailable` only if `open()` throws). `open()` runs PRAGMA and `CREATE … IF NOT EXISTS` and never reads `fts_data` or `items`, so a damaged index (bad `fts_data` or `items` page, torn WAL, I/O error) opens cleanly. After that, `rankedRows` returns `[]` when `prepare` fails and ends its `while stepSearch(…) == SQLITE_ROW` loop on any step error without looking at the code; `allSummaries` returns `[]` on a failed first step and ignores the final step code. `reloadItems` then publishes the result through `replaceItems`, whose own comment says "a successful read still publishes whatever it found, empty included". The user sees "no matches" for notes that exist, or an empty note list, with `indexFailure == nil` and no banner. The disk-fallback list (`noteStore.allItemSummaries()`) runs only for `.unavailable`. Nothing on disk is destroyed (the index is disposable and the prune only under-deletes), so S2, not S1.
- **Would confirm or clear it:** On a scratch store of about 5 notes, open a `NotesIndex` at a scratch path, `upsertBatch` them and confirm `search("term")` returns hits. Close it, overwrite the root page of the `fts_data` shadow table (as Reader's `ContentIndexReadFailureTests` does) or the `items` root page with garbage, and reopen: `open()` should succeed. Confirmed if `search`/`searchRanked` return `[]` or partial hits, or `allSummaries()` returns `[]`, while `NotesModel.indexFailure` stays nil. Second route: drop `item_dates` or `fts` through a second connection so `prepare` fails. Keep a genuine zero-hit query (healthy) and an FTS5-rejected expression as controls. Cleared if each read records the SQLite error and the model reports `.unavailable` (and falls back to the disk list).
- **Status:** `confirmed & fixed` (2026-12-13, `W50.rc3-fresh-s295-verify`). Independently reproduced on scratch data with failing tests first (`NotesIndexReadFailureTests`: corrupt `fts_data` root page, corrupt `items` root page, dropped `fts` table, dropped `item_dates` table all returned empty with `indexFailure == nil`, while healthy zero-hit and FTS5-rejected controls passed). Fixed in the Reader S-149 shape: added `NotesIndex.IndexRead` and `NotesIndex.checkedRead` recording SQLite `prepare`/`step` errors across `rankedRows`, `searchRanked`, `summary(for:)`, `allSummaries`, and `additionalDates` (treating FTS5 syntax / unknown-column rejections as healthy zero-hit queries); surfaced `.unavailable` through `NotesIndexer.checkedRead` and `NotesModel.checkedIndexRead` (retaining failed reads across clean reads of other tables and across indexing passes until the same read succeeds, and gating `openIndexForQuery` recovery on an actual `unavailable → available` transition); and updated `NotesModel.reloadItems()` to fall back to `noteStore.allItemSummaries()` on a failed read instead of publishing `[]`. Verified: `ArchiveNotesCore` `swift test` 62/62 pass; `ArchiveNotesUnit` (`ArchiveNotesTests`) 1755 passed, 1 skipped, 0 failed (including all 6 `NotesIndexReadFailureTests`).

### S-296 · An unreadable `organization.json` is replaced by an empty graph on launch when the library's index has no folders yet

- **Raised:** 2026-12-13 · `W50.rc3-fresh-audit` (Claude Sonnet 5.5, third family) · S2 source suspect at `a817b53cb`. Severity is borderline S2: low likelihood, silent, and it covers every folder, placement, smart folder and template assignment.
- **Where:** `OrganizationStore.loadGraph(lease:)` in `ArchiveNotes/macOS/Sources/ArchiveNotes/Index/OrganizationStore.swift` (lines 249–303, the `markPending` / `exportOrganization` tail at ~L297), with `OrganizationFile.Lease.appState()` in `packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Index/OrganizationFile.swift` (L94–98).
- **Suspected behaviour:** `appState()` decodes with `try?`, so a file that is present but undecodable (hand-edited, `schema` other than 1, a truncated or conflicted sync copy that is still a regular file) returns `snapshot == nil` with a non-empty `revision`. In `loadGraph` with a fresh index (`dbFolders.isEmpty`): the conflict guard needs `!dbFolders.isEmpty` and is skipped; the adopt branch needs a snapshot and is skipped; the `else` branch seeds only Inbox, Extracts and All Notes; `publication` adopts the corrupt file's revision as its base; `snapshot.map(graphMatches) != true` then calls `markPending` and `exportOrganization()`, which passes the revision check and replaces the unreadable file with the empty three-folder graph. The only durable copy of the user's folders and placements is gone with no warning and no backup, and a synced library propagates the empty graph. The index is keyed by marker GUID and canonical path, so a fresh index follows a moved or renamed `.archivenotes` package, a first open on another Mac, or a deleted index. The reload path already treats this case correctly (`NotesReloadLibraryTests.unreadableMirrorKeepsTheGraph`: "an unreadable organization.json is left alone, never read as an empty graph"), as does the CLI (`Lease.snapshot()` throws); only launch with an empty index does not.
- **Would confirm or clear it:** On scratch data: create a store with `NotesIndex` A and `OrganizationStore.load`, `createFolder("Budget")`, add a membership and `flushPendingMirror()`, close. Overwrite `organization.json` with `{ not json` (and, as a second case, valid JSON with `"schema": 2`), keeping the original bytes. Open a NEW `NotesIndex` B at a different path with a new `OrganizationStore`; run `load(storeRoot:)` and `flushPendingMirror()`. Confirmed if `organization.json` now holds only the three system folders and the original bytes are gone. Cleared if `load` throws or goes read-only (`showMirrorReadOnly`) and the file's bytes are unchanged (or are first preserved as an `.unreadable-<timestamp>` copy). Controls: a valid file adopts normally into the empty index; an unreadable file with a populated index is left to the existing reload rules; a missing file still seeds and writes.
- **Status:** `confirmed & fixed` (2026-12-13, `W50.rc3-fresh-s296-verify`). Independently reproduced on scratch data with failing tests first (`OrganizationUnreadableMirrorLaunchTests`: both `{ not json` and `"schema": 2` on a fresh index B were overwritten with the empty three-folder graph, while valid-file adopt, missing-file seed, and populated-index reload controls passed). Fixed in `OrganizationStore`: added `OrganizationError.unreadableMirror` and guarded `loadGraph(lease:)` when `snapshot == nil && !disk.revision.isEmpty && dbFolders.isEmpty` so `load(storeRoot:)` catches the throw, falls back to `showMirrorReadOnly(storeRoot:)`, and writes nothing to SQLite or `organization.json`. Verified: `ArchiveNotesUnit` (`ArchiveNotesTests`) 1755 passed, 1 skipped, 0 failed (including all 5 `OrganizationUnreadableMirrorLaunchTests`).

### S-297 · Page-kind newspaper pins fail in `scripts/test-ocr-page-kind.sh`

- **Raised:** 2026-12-16 · `W50.beta2-proc-gemini-agy-route` (interactive, Claude) · seen while running the page-kind harness for an unrelated routing change.
- **Suspected behaviour:** the harness's app checks all pass (166 PASS, "ALL PASS"), but `segbench/page_kinds.py` then prints `PIN FAILED: newspaper clippings: 6 right, pinned 11 of 11; newspaper newspapers: 17 right, pinned 30 of 32; newspaper other: 87 right, pinned 104 of 104` and the script exits 1. The newspaper kind counts fall well below their pins while the owner-set pins hold (owner typewritten 63 of 63). Recent classifier changes on main are `W50.beta2-proc-r6-kind-recognizer` (03965ec55, "share Vision and speed up kind measurement") and `W50.beta2-proc-r6-solver-reader-per-kind` (2ee13ff00).
- **Where:** `ArchiveProcessor/scripts/segbench/page_kinds.py` (pin check, ~L386), run by `ArchiveProcessor/scripts/test-ocr-page-kind.sh`; the classifier in `OCR/PageKindClassifier.swift`.
- **Would confirm it:** run `scripts/test-ocr-page-kind.sh` on origin/main at 2ee13ff00 (without the agy change) and on the parent of 03965ec55; confirmed if main fails the same newspaper pins and the parent passes them.
- **Would clear it:** main passes the pins on a quiet machine (this run shared the Mac with the engine's heavy jobs), or the pins were meant to move with the kind-recognizer change and only need updating.
- **Status:** `cleared` (2026-12-16, `W49.proc-s297-verify`, Gemini 4 Neon). Fresh run of `page_kinds.py run` on `origin/main` (`d24dba21f`) under the heavy lock gave `newspapers: 31 right of 32` (exceeding the pinned 30/32; `xn01` is now caught, leaving only `nb14` wrong — the reported 17/32 was transient/stale, matching the 17 PDF + 15 NewsBench JPG split). The `clippings` (6/11) and `other` (87/104) pin drops reproduced identically, and every single one of the 23 changed calls vs the 2026-11-15 baseline (5 clippings, 17 other multi-column print pages, 1 newspaper) had identical `lines` (63–197) and `wideWidth` (0.186–0.309) and flipped solely because `W52.newspaper-clipping-column-gate` (`cec7a723a`, 2026-12-13) intentionally added the 60–199-line / `[0.15, 0.31)` narrow-column rule to `Recogniser.pageKind` without regenerating `segbench-results/page-kinds.json` (and `e6b8e298b` retired Finder-tag overrides, raising owner counts to forms 14/14, handwritten 34/34, mixed 2/2, printed 26/31, typewritten 63/63). Regenerated `segbench-results/page-kinds.json` and `segbench-results/page-kinds.md` via `page_kinds.py report`; `page_kinds.py pin` and `test-ocr-page-kind.sh` now pass.
- **History:**
  - 2026-12-16 W50.beta2-proc-gemini-agy-route — raised.
  - 2026-12-16 walkthrough — auto-queued `W49.proc-s297-verify` (`agent: !claude`).
  - 2026-12-16 W49.proc-s297-verify (Gemini 4 Neon) — cleared; regenerated `page-kinds.json`/`.md` pins for post-`cec7a723a`/`e6b8e298b` baseline.

### S-298 · A Skip Tagging or Skip Dating request can leak into a later run

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3` (routine Claude pass; Sonnet readers, each finding confirmed by the reviewer on the code unless marked inferred).
- **Suspected behaviour:** the Process Files card sets `processor.resumeSkips` before calling `resumePendingRun()`, but the only reset is `defer { resumeSkips = ResumeStageSkips() }` placed after `resumeRun`'s early returns (`guard !isProcessing, !catalogueStopUnwinding`, and the whole catalogue-filing recovery branch), and `resumePendingRun()` itself returns silently on an unreadable API key or a missing resume key. Nothing resets the struct on `startProcessing`, a plain Resume Run or `cancel()`. The next run, resumed or fresh, then skips tagging or dating the user never asked to skip ("Skipped tagging. Writing PDFs…").
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/OCRProcessor+Pipeline.swift` `resumeRun` (~L2282–2306); `Views/OCRView.swift` `resumePendingRun` and the card buttons (~L1026–1042, ~L2682–2707); `OCR/OCRProcessor+Tagging.swift` `resumeSkips.consume` (~L1926). Introduced by `66a62edcb` (Skip Dating) on top of `51e3d4fdc`.
- **Would confirm it:** in `RunQuitResumeContract` on scratch input, click Skip Tagging & Resume with an empty API key (or on a run whose journal only needs catalogue-filing recovery), then start a fresh run with tagging on; confirmed if the fresh run's tagging phase consumes the stale skip.
- **Would clear it:** `resumeSkips` is empty at the start of every `startProcessing`, `resumeRun` and `cancel()`, and the fresh run tags.
- **Status:** `fixed` · verified and fixed in `W49.proc-s298-verify` (2026-12-17, Gemini 4 Neon).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s298-verify — **confirmed and fixed** (Gemini 4 Neon, independent of Claude Fable 5.1; Tier-2 diff reviewed by Claude Sonnet). Reproduced all three leaks on unpatched `62cb4d84c` in `TaggingFailureTestDriver` section 8b (`cancel()`, `startProcessing(files: [])`, and `resumeRun` with `catalogueStopUnwinding = true` all left `resumeSkips` non-empty). Fixed by passing `skips: ResumeStageSkips` directly into `OCRView.resumePendingRun` and `OCRProcessor.resumeRun(apiKey:readWithoutClusterText:skips:)`, moving `defer { resumeSkips = ResumeStageSkips() }` before `savedCatalogueRun()` recovery, clearing `resumeSkips` on early idle return, `resumeBatch`, `startProcessing`, and `cancel()`, and preserving the Skip choice across `institutionalComputeResumePrompt` via `pendingPromptResumeSkips` (cleared on decline, `dismissPendingRun()`, `cancel()`, `startProcessing()`, `resumeBatch()`, and `resumeRun()` entry). Verified with `test-tagging-failure.sh`, `test-run-quit-resume.sh`, `test-institutional-compute-import.sh`, and `ResumeStageSkipsTests` (5/5).

### S-299 · The run summary still says “N segments tagged.” after Skip Tagging

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `completeRun` appends `taggedSegmentsSuffix(segments: segments.count, …)` whenever `enableTagging && !passSourceTags`. After a mid-run or resume skip the segments that never got an answer are only recorded in `staged?.skippedTaggingKeys` (buffered reviews only); the `resumeSkips.consume` path records nothing. The user reads "50 segments tagged." over PDFs written without subject tags.
- **Where:** `OCR/OCRProcessor+PostOCRFinalizer.swift` `completeRun` (~L558); `OCR/OCRProcessor+Tagging.swift` (~L2199–2235). From `51e3d4fdc` and `66a62edcb`.
- **Would confirm it:** scratch run with tagging on, Skip Tagging at the review, read `statusMessage` at completion; confirmed if it claims the full segment count tagged.
- **Would clear it:** the summary names the skipped count ("tagging skipped for N segments") or omits the tagged claim.
- **Status:** `fixed` · verified and fixed in `W49.proc-s298-verify` (2026-12-17, Gemini 4 Neon).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s298-verify — **confirmed and fixed** (Gemini 4 Neon, independent of Claude Fable 5.1; Tier-2 diff reviewed by Claude Sonnet). Reproduced on unpatched `62cb4d84c` in `TaggingFailureTestDriver` section 8c: after Skip Tagging in `performTaggingPhase`, `completeRun` reported `"Done. 5 succeeded, 0 failed. 3 segments tagged."`. Fixed by tracking `skippedTaggingSegmentCount` (reset in `clearOutputWarnings()` and at the start of non-dates-only tagging passes; recorded on resume-skip in automatic, manual, and Segment & Tag passes and on mid-run skip in `performTaggingPhase`) and adding `skipped: Int = 0` to `OCRProcessor.taggedSegmentsSuffix` passed from `completeRun` so full skips report `"Tagging skipped for N segment(s)."` and partial skips report `"M of N segments tagged (tagging skipped for K segment(s))."` alongside disjoint failure counts. Verified with `test-tagging-failure.sh` (section 8c).

### S-300 · Skip Tagging and Skip Dating are honoured only by the automatic tagging phase, and Skip Dating is offered for every saved run

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `resumeSkips` is read only in `performTaggingPhase`; `performManualTaggingPhase`, `performManualSegmentAndTag` and the retained-window manual path never consult it, so on a `.human` or `.autoDate` run the request is cleared by the `defer` with no effect and no message. "Skip Dating & Resume" has no gate at all (Skip Tagging is gated on `pendingRunTags`), so a saved run with neither tagging nor dating shows two Skip buttons beside Resume Run that do nothing different.
- **Where:** `OCR/OCRProcessor+Tagging.swift` (~L668, L1912, L1926); `Views/OCRView.swift` (~L1025–1045). From `66a62edcb`.
- **Would confirm it:** scratch manual-tagging run interrupted before review, click Skip Dating & Resume; confirmed if the manual flow still asks for dates. Second check: a saved run with tagging and dating off still shows Skip Dating & Resume.
- **Would clear it:** every resume path honours the skip or the button is hidden when the run has no such stage.
- **Status:** `fixed` · verified and fixed in `W49.proc-s298-verify` (2026-12-17, Gemini 4 Neon).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s298-verify — **confirmed and fixed** (Gemini 4 Neon, independent of Claude Fable 5.1; Tier-2 diff reviewed by Claude Sonnet). Reproduced on unpatched `62cb4d84c` in `TaggingFailureTestDriver` section 8d (`performManualTaggingPhase` and `performManualSegmentAndTag` left `resumeSkips` unconsumed, and `performManualTaggingPhase` kept `dateLoading=[true]` under Skip Dating) and confirmed `OCRView.swift` rendered `Skip Dating & Resume` with no gate. Fixed by honouring `Skip Tagging` (consuming without awaiting UI, freezing retained windows or materializing deferred outputs, and applying box/folder label tags) and `Skip Dating` (disabling `dateLoading` prefetch and `manualSegAutoDate`) in `performManualTaggingPhase` and `performManualSegmentAndTag`; gating `collectionsFollowSegmentTag` and `collectionsFollowManualReview` on `!resumeSkips.tagging` and keeping `performCollectionSegmentation` when retained-window manual tagging skips (while leaving `mode == .automatic` excluded because `performAutomaticTaggingWithReview` still invokes `reviewCollections`); adding `@Published var pendingRunDates` (matching `PostOCRFinalizer`'s dating rule and cleared on every non-valid branch and `completeCatalogueRun`); and gating `Skip Dating & Resume` on `processor.pendingRunDates`. Verified with `test-tagging-failure.sh` (section 8d) and `test-run-quit-resume.sh`.

### S-301 · Skip Dating re-keys the saved tag answers and buys every tag call again

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `taggingProgressKey` appends `"dating-off"` to the context when `!datingEnabled`; Skip Dating forces `datingEnabled = false` through `dropsDating`, so every saved answer (keyed without the marker) misses and `reused[i]` is nil for every segment. A run that only meant to drop dating re-sends every paid tag request. Possibly intended (the saved answers carry dates), but it contradicts the resume anti-double-cost guarantee and nothing tests or says it.
- **Where:** `OCR/OCRProcessor+Tagging.swift` (~L2038, `taggingProgressKey`; `dropsDating` ~L1912). From `66a62edcb`.
- **Would confirm it:** scratch run with a stub reader, tag two segments, quit, Skip Dating & Resume; confirmed if the stub sees the tag requests again.
- **Would clear it:** the saved answers are reused with their dates dropped, or an owner call accepts the re-buy and the card's help text says so.
- **Status:** `fixed` · verified and fixed in `W49.proc-s298-verify` (2026-12-17, Gemini 4 Neon).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s298-verify — **confirmed and fixed** (Gemini 4 Neon, independent of Claude Fable 5.1; Tier-2 diff reviewed by Claude Sonnet). Reproduced on unpatched `62cb4d84c` in `TaggingFailureTestDriver` section 8a: with all 5 segments already saved in `taggingProgress`, `performTaggingPhase` with `ResumeStageSkips(dating: true)` re-sent all 5 tag calls (`["DOCA": 1, "DOCE": 1, "DOCD": 1, "DOCB": 1, "DOCC": 1]`). Fixed by extracting `makeProgressKey(for:datingInput:withDating:)` in `performTaggingPhase`, computing `datedProgressKeys` when `dropsDating && originalDatingEnabled`, and reusing matching `saved[datedKey]` entries via `SavedSegmentTags.withoutDates()` (stripping all 7 date fields plus `dating` while preserving subjects, entities, item fields, and enclosures, and without overwriting the original dated cache entry). Verified with `test-tagging-failure.sh` (section 8a: 0 tag calls, subjects kept, `1918` dropped).

### S-302 · The Box & Folder detector now scores un-rotated photos although its recall was measured upright

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `1a38141a1` passed `job.result?.rotationDegrees ?? 0` to `BoxFolderDetector.read`; `f3e41ab1c` (label-read-once) moved detection ahead of OCR and now passes `rotation: 0`. The model's doc comment says the input is the upright page squashed to 224×224, and `segbench-results/box-folder-detector.md` reports 99.49 % held-out recall on rendered upright pages; `processor-round5-memory.md` notes three of four sparse folder tabs were photographed upside down. A sideways label photo under the 0.04 threshold is never offered to Gemma and is filed as an ordinary document with no note.
- **Where:** `OCR/OCRProcessor+Containers.swift` `readBoxFolderDetector` (~L111–114); `OCR/BoxFolderDetector.swift`. Whether `prepareLocalRotations` runs before the detector on every route is part of the check.
- **Would confirm it:** score the held-out container set at 90°, 180° and 270° with the shipped Core ML model; confirmed if recall at 0.04 falls materially below the upright 99.49 %, or if the detector runs before any upright pass on a route.
- **Would clear it:** recall holds at all four orientations, or the detector receives the upright turn on every route.
- **Status:** `cleared` · verified by `W49.proc-s302-verify` (2026-12-16, Gemini 4 Neon).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-16 W49.proc-s302-verify — **cleared** (Gemini 4 Neon, independent of Claude Fable 5.1). Scored the 478-photo / 197-container held-out test split with the shipped `BoxFolderDetector.mlpackage` at 0°, 90°, 180°, and 270° clockwise at threshold 0.04: container recall held at 99.49% (196/197, 1 missed; folder 99.33%, box 100.00%) across all four orientations (docs flagged: 18.5% at 0°/180°, 22.1% at 90°, 21.0% at 270°), matching `train.py` line 24's random 0/90/180/270° training augmentation. Updated `BoxFolderDetector.swift` doc comment, `segbench-results/box-folder-detector.md`, and `BoxFolderDetectorTests` to cover all four orientations.

### S-303 · A failed Core ML router load or a failed Gemma label stage is swallowed, and resume never retries the labels

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `BoxFolderDetector` loads with `try? MLModel(...)` and `guard let reading else { return true }` makes every photo a candidate (about 4× the Gemma calls, logged as "Core ML" anyway). The Gemma stage is `_ = try? await LocalModelSupervisor.serving.withStage(ManagedGemma.model, identify)` followed unconditionally by `detectedContainerLabels = readings`; on resume `saved.detectedContainerLabels == nil` is false so the stage is skipped, and at filing `if let detectedContainerLabels` takes the text fallback and skips the gateway label read. `RotationIndraTiny` returns false on a load failure with no log. Nothing tells the user the label reader failed to start.
- **Where:** `OCR/BoxFolderDetector.swift` (~L36, L73–74); `OCR/OCRProcessor+Containers.swift` (~L19, L104–108, L219); `OCR/RotationIndraTiny.swift` (~L19–29). From `1a38141a1`, `f3e41ab1c`, `7d0328038`.
- **Would confirm it:** on scratch photos with the supervisor refused (no runtime) run the container stage; confirmed if the run completes with empty `detectedContainerLabels`, no failure message, and a resume skips the stage.
- **Would clear it:** a failed stage leaves `detectedContainerLabels` nil (so resume retries) and the run reports that the label reader did not start.
- **Status:** `fixed` · verified and fixed in `W49.proc-s302-verify` (2026-12-16, Gemini 4 Neon).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-16 W49.proc-s302-verify — **confirmed and fixed** (Gemini 4 Neon, independent of Claude Fable 5.1). Confirmed all three silent failure paths: `BoxFolderDetector` swallowed load/prediction errors (`try?`) while `prepareLocalContainerLabels` still logged `"Core ML"` calls; `prepareLocalContainerLabels` swallowed `LocalModelSupervisor.serving.withStage` throws (`_ = try?`) and unconditionally persisted `detectedContainerLabels = readings` (non-nil empty dict) when the stage threw, the reader was unavailable, or a candidate read failed — causing resume to skip the stage and filing to take the text-fallback branch with no user warning; and `RotationIndraTiny` swallowed model load errors with no log. Fixed by: (1) logging Core ML load/prediction errors and exposing `BoxFolderDetector.loadError`, logging `RotationIndraTiny` load errors, and guarding `metrics?.call("Core ML")` on `detector != nil`; (2) adding `ContainerDetectionInputs.StageOutcome` so `prepareLocalContainerLabels` leaves `detectedContainerLabels` nil on stage throw / unavailable reader / failed read, logs the failure, and surfaces `containerLabelStageWarning` in `completeRun`; (3) adding unit tests in `BoxFolderDetectorTests` and `ContainerDetectionInputsTests` plus section 13 in `LocalModelsTestDriver.swift`.

### S-304 · Live Capture received none of the Round 5 and 6 local-pipeline changes

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `LiveCaptureProcessor.ocrTask` calls `OCRProcessor.performOCRCall` without `readers:` or `preparedRotation`, has no `prepareLocalRotations`, no `fallbackUnreadPagesOnThisMac`, no Box & Folder detector and no `StageMetrics`. A phone-relay session on a managed local reader therefore gets no per-kind reader routing and no upright-before-read pass, and pages the local reader misses go to the OCR Failures sheet rather than through the retry cascade Process Files now has. `ROUTE_GUARDS.md` records the label pass as a kept difference but says nothing about page-kind routing or the local fallback.
- **Where:** `Capture/LiveCaptureProcessor.swift` (~L2398–2423). Drift from `4fdf0fd32` and `66a62edcb`.
- **Would confirm it:** the Live Capture E2E on the emulator with a managed local reader and one sideways handwritten page; confirmed if the page is read un-rotated by the default reader and lands in OCR Failures without a fallback attempt.
- **Would clear it:** Live Capture shares the prepared-rotation, per-kind plan and fallback calls, or `ROUTE_GUARDS.md` records each omission as intended with the reason.
- **Status:** `fixed` · verified and fixed in `W49.proc-s304-verify` (2026-12-16, Gemini 4 Neon).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-16 W49.proc-s304-verify — **partially confirmed and fixed** (Gemini 4 Neon, independent of Claude Fable 5.1; Tier-2 adversarial review passed). (1) **Upright-before-read already worked:** `LiveCaptureProcessor.ocrTask` calls `OCRProcessor.performOCRCall`, which already runs `detectRotation` + `writeUprightCopy` on the fly before `reader.read` for every local-model photo (`OCRProcessor+OCR.swift` L2455–2465); only the batch pre-pass `prepareLocalRotations` is Process Files-only. (2) **Local fallback cascade confirmed missing and fixed:** extracted `OCRLocalFallback` + `OCRRetryBackend.localFallbackOrder(for:)` shared between `OCRProcessor.fallbackUnreadPagesOnThisMac` and `LiveCaptureProcessor.ocrTask`, so a managed local reader miss in Live Capture tries the other installed local readers on this Mac (Apple Vision last, $0, stays on Mac, `LocalModelSupervisor`-serialized) before failing the segment. (3) **Documented intentional Process Files-only omissions in `ArchiveProcessor/ROUTE_GUARDS.md`:** per-kind reader routing (`OCRView+PageKind` + `groupedByLocalReader`, to avoid thrashing 6–8 GB local models page-by-page on an ungrouped capture stream), `BoxFolderDetector` (phone companion already marks Box/Folder photos explicitly at capture time), and `StageMetrics` (sequential batch stages vs asynchronous stream). Verified with `OCRLocalFallbackTests` (6/6), `LocalModelsTestDriver` section 14, seam lints, and independent Tier-2 adversarial review.

### S-305 · The main window stays live under a parked Manual Tagging review window

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** since the review moved from a sheet to its own window (`33508fddf`), `isInReviewMode` is only `processor.awaitingFinalReview`, and the tagging loop sets `isProcessing = false` while it waits on `manualTaggingContinuation`. Clear is `.disabled(processor.isProcessing || startingMigration)`, so it is enabled mid-review and empties `jobs` and `segments` under the parked run; the row actions retry and change rotation pass their `!isProcessing || isInReviewMode` guard; `activeRunProgress` (which holds Cancel) is hidden; Start is disabled with `startBlockedReason == nil`, so no reason shows; a minimized review window has no cue in the main window.
- **Where:** `Views/OCRView.swift` (`isInReviewMode` ~L1569, Clear ~L1653, Cancel gating ~L1669, `performFileAction` ~L2282–2291, `runControls` ~L1486–1496); `OCR/OCRProcessor+Tagging.swift` (~L880). From `33508fddf`, `d58e51ce9`.
- **Would confirm it:** VM XCUITest on scratch input: reach Manual Tagging, click Clear in the main window; confirmed if the list empties while the review window stays up, or if a retry runs mid-review.
- **Would clear it:** the main window's mutating controls are disabled while a review window is up, with a visible "Review in progress" state and a way to bring the window forward.
- **Status:** `fixed` · fixed by `W49.proc-s305-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s305-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed by failing-first VM XCUITest (`testS305MainWindowLockedDuringManualTaggingReview`: Clear was enabled under Manual Tagging Review); fixed by tracking `OCRProcessor.activeReviewWindowTitle` + `ReviewWindowRegistry`, locking main-window mutating controls/actions/shortcuts when any standalone review window is up, showing `"Review in progress: finish “…”"` under Start, keeping `activeRunProgress` (Cancel) visible, and adding a `Show Review Window` button (`ap.ocr.showReviewWindow`). Verified passing in VM XCUITest.

### S-306 · The “Reading pages” bar restarts for every PDF and drops to a spinner within one stage

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** the per-PDF path sets `stageProgress = .init(.readingPages)` (a spinner) before rendering each PDF, then `.init(.readingPages, completed: p, total: pageImages.count)` per page; the retry passes restart `.readingPages` at 0 after the first pass reached its total. With N PDFs the bar fills, becomes a spinner, and returns to 0 for the next file, all under the same stage. The owner's rule (2026-12-15, Round 6): a progress bar never goes backwards.
- **Where:** `OCR/OCRProcessor+OCR.swift` (~L360, L455, L1112, L1491); `OCR/OCRProcessor+Pipeline.swift` (~L4431, L4471); `Views/ProcessingStageMeter.swift`. From `97cd174b9` and `51e3d4fdc`.
- **Would confirm it:** a contract that records every `stageProgress` value during a two-PDF scratch run; confirmed if `completed/total` decreases or the fraction becomes nil and then non-nil within `.readingPages`.
- **Would clear it:** the stage counts pages across the whole run (or files), and the fraction is monotone.
- **Status:** `fixed` · fixed by `W49.proc-s306-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s306-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed by failing-first two-PDF scratch contract in `MultiPageReOCRTestDriver` on unpatched `c30330ad3` (`nil=true, count=6`; `decreased=true, fractions=[0.0, 0.5, 0.0, 0.5]`; `reentered=true`). Fixed by adding `ProcessingStageProgress(_:fraction:)` and a distinct `.retryingPages` stage (`"Trying another reader…"`), allocating fixed upfront page-weighted `[0, 1]` slices per PDF in `performMultiPagePDFReOCR` (holding `.readingPages` monotone without dropping to a spinner or restarting per PDF), starting `pollBatchCompletion` with a determinate fraction clamped non-decreasing and preserving `priorStage` across `processBatchResults`, and moving `retryBusyFiles`, `fallbackUnreadPagesOnThisMac` (with monotone per-reader slices), and `retryLoopForFailedFiles` onto `.retryingPages`. Verified passing in `scripts/test-multipage-reocr.sh` (`fractions=[0.0, …, 0.25, …, 0.5, …, 0.75, …, 1.0]`, `nil=false`, `decreased=false`, `reentered=false`) and `ProcessingStageMeterTests` (3/3).

### S-307 · Review windows are keyed by title, so the rotation-to-segmentation handoff closes and recreates the window

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `OCRView` computes the title as `processor.reviewRotationOnly ? "Review Rotation" : "Document Segmentation Review"`; the presenter's `sync` has `guard window?.title != title else { return }; closeWindow()` and derives the frame autosave name from the title. `prepareFullSegmentationReview` flips `reviewRotationOnly` while `awaitingDocumentReview` stays true, so the window the user sized is destroyed and a new one appears at another saved or default frame, and the sheet's `@State` (zoom, filter, focus) resets.
- **Where:** `Views/OCRView.swift` (~L901–903); `Views/ManualSegmentTagView.swift` `sync` (~L768–790); `OCR/OCRProcessor+ReviewFlows.swift` `prepareFullSegmentationReview` (~L1700–1715). From `47997dca5`.
- **Would confirm it:** VM XCUITest: resize the rotation review window, press Return to continue to segmentation; confirmed if the window's frame or identity changes.
- **Would clear it:** one window survives the handoff with its frame, and only its title changes.
- **Status:** `fixed` · fixed by `W49.proc-s305-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s305-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed by failing-first VM XCUITest (`testS307RotationToSegmentationHandoffKeepsWindowFrameAndState`: thumbnail size reset to 400px on handoff); fixed in `ReviewWindowPresenter` (extracted to `Views/ReviewWindowPresenter.swift`) by reusing the existing `NSWindow` and updating only `title` while `isPresented` remains true, with a shared `autosaveKey: "Document Segmentation Review"` for the rotation/segmentation window. Verified passing in VM XCUITest and `ReviewWindowBehaviorTests`.

### S-308 · A 2-up PDF spread is split with no Keep Whole proposal, and silently not split on batch, pre-OCRed and resume runs

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** photographs get the `facingSpreadProposal` sheet with Keep Whole; a PDF page that `FacingSpread.detectPDFSpread` accepts is split with no proposal. `spreadOrder` becomes nil when `preOCRedInput`, `useBatch`, `resumingMixedPDF != nil`, pre-grouped boundaries, a capture handoff, `passSourceTags` or `exportOriginals` apply, and nothing tells the user even with Split facing pages on. The Settings help still describes photographs only.
- **Where:** `OCR/OCRProcessor+Pipeline.swift` `spreadOrder` (~L3752–3757); `OCR/PDFToImageConverter.swift` `renderAllPages(of:facingSpreadOrder:)`; `Views/Settings/SettingsAdvancedTab.swift` (~L221–232); `ProcessorCore/FacingSpread+PDF.swift`. From `5d86b32a8`.
- **Would confirm it:** a scratch 2-up PDF through a fresh run (split, no proposal) and through a batch run with the setting on (not split, no message).
- **Would clear it:** PDF spreads get the same proposal as photographs, and an excluded route says why the setting did not apply.
- **Status:** `confirmed & fixed` (2026-12-16, `W49.proc-s308-verify`, Gemini 4 Neon). Independently reproduced on scratch 2-up PDF input with failing checks first (`MultiPageReOCRTestDriver`: `proposed=0` on a 2-up PDF run and silent skip on excluded routes). Fixed: added `PDFToImageConverter.detectPDFSpreads` and `approvedSplitPages` filtering on `renderAllPages(of:facingSpreadOrder:approvedSplitPages:)`; wired `reviewSpread` through `OCRProcessor.performMultiPagePDFReOCR` so each detected 2-up PDF spread presents the same `FacingSpreadProposal` sheet (with Keep Whole, hiding Turn 180° and noting the untouched source PDF is kept, while honoring a saved `PDFSpreadSplitPlan` without re-asking on resume); added `OCRProcessor.facingSpreadExclusionReason` + `facingSpreadSkipNotice` surfaced in `completeRun`'s `statusMessage` when Split facing pages is enabled on an excluded route (already-OCRed input, Batch API, resumed runs without a saved order, Migration Kit, Live Capture handoffs, copy source tags, export separate originals); updated `SettingsAdvancedTab` help and caption to cover both photographs and 2-up PDFs and list the excluded routes. Verified: `PDFSpreadPreSplitTests` (6/6 passed) and `scripts/test-multipage-reocr.sh` (ALL PASS).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-16 W49.proc-s308-verify (Gemini 4 Neon) — confirmed & fixed.

### S-309 · Digit keys mean different things in the labels window and the segmentation review

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `BoxFolderConfirmSheet` maps 1/b → Box, 2/f → Folder, 3/d/x → Not a label; `DocumentSegmentReviewSheet` maps 1 → New Doc, 2 → Continuation, 3 → Box, 4 → Folder, X → Remove. A reviewer who has just pressed 3 for Box in one window marks a photo "Not a label" in the next.
- **Where:** `Views/BoxFolderConfirmSheet.swift` (~L134–136); `Views/OCRView+DocumentSegmentReviewSheet.swift` (~L271–304). From `0fb325858`.
- **Would confirm it:** read-only: the two key maps at origin/main differ for 3 and 4.
- **Would clear it:** one key map for Box, Folder and Not-a-label across both windows (letters can stay).
- **Status:** `fixed` · fixed by `W49.proc-s305-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s305-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed by failing-first VM XCUITest (`testS309BoxFolderConfirmDigitKeysMatchSegmentationReview`: pressing `1` did not mark Not a label); aligned `BoxFolderConfirmSheet` digit keys with `DocumentSegmentReviewSheet` (`3`/B Box, `4`/F Folder, `1`/D/X Not a label/document) and updated caption and `testBoxFolderReviewClassificationAndConfirmationByKeyboard`. Verified passing in VM XCUITest.

### S-310 · The wizard's Features step starts with tagging, dating and naming all on, whatever the user saved

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `c130fe36d` gave `SetupFeatures` an `init()` (tagging `.automatic`, dating and naming true) and an `init(savedIn:)`, but `SettingsAdvisorSheet` holds `@State private var features = SetupFeatures()` and never loads the saved flags. The time estimate on Limits and Review (`SetupProcessEstimate(features:)`, about 42 s per document for tags and 12.7 s per page for naming with local readers) therefore includes features the user never chose; a user who picks the free on-device reader hits "Dates, Tags and naming need an AI model…" on Finish until they untick three pre-ticked boxes; finishing with a model reader silently turns on automatic tags, dating and box-label naming (and `confirmCollectionIDs`). A fresh install saved tagging `.none` in `prepareFirstRun`.
- **Where:** `Views/Settings/SettingsAdvisorSheet.swift` (~L41, L149, L1072–1083); `Views/FeatureChoicesView.swift` (~L10–14); `Settings/SetupProcessEstimate.swift` (~L36–49). From `c130fe36d`, `147f5dba6`.
- **Would confirm it:** `SettingsSheetTestDriver` on a scratch defaults suite with tagging `.none` and dating off: show the wizard; confirmed if the Features checkboxes are all on and the estimate includes the tag term.
- **Would clear it:** the wizard seeds `features` from `SetupFeatures(savedIn:)` (or an owner call says the wizard proposes all features and the estimate says so).
- **Status:** `fixed` · fixed by `W49.proc-s310-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s310-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed on unpatched `7589c232e` (`S-310-repro` FAIL: `SettingsAdvisorSheet` initialized `features = SetupFeatures()` all-on even with saved-off defaults, inflating 1,000-page local estimates by 8.88h). Fixed via `SetupFeatures.initial(launch:savedIn:)` (honoring the 2026-12-15 owner first-launch all-on default while loading saved flags when reopening the wizard) and resetting unedited features to `.off` when Apple Vision (`.fastFree`) is selected. Verified passing in `scripts/test-settings-sheet.sh` (`ALL PASS`).

### S-311 · Settings has eight tabs, and the Subscriptions and APIs tabs show chrome and billing claims for services never configured

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `SettingsTab` is now `general, processing, output, capture, models, subscriptions, apis, advanced` (eight; the budget in CLAUDE.md §Progressive disclosure is 5–6 balanced tabs) plus a segmented "Storage & capabilities | Advanced" layer inside Models. The Subscriptions tab always prints a cost headline for the chosen CLI ("Claude Code billing could not be confirmed." with no CLI; "Included in your subscription — usage limits apply" hard-coded for Codex and Gemini even when not installed or signed in) and always shows Detect & Verify and Set up (guided)…; the APIs tab lists six providers each with a "Not set" chip and an "Enter Key…" button.
- **Where:** `Settings/SettingsTabs.swift` (~L5–6); `Views/Settings/SettingsSubscriptionsTab.swift` (~L33–66); `OCR/ClaudeCLIUsage.swift` (~L89–95); `Views/Settings/SettingsAPIsTab.swift` (~L21–66); `Views/Settings/SettingsLocalAI.swift` (~L10–17). From `d54613ac4`, `9de4eac19`.
- **Would confirm it:** read-only count of `SettingsTab.allCases`, plus a VM screenshot of Subscriptions and APIs on a clean defaults suite.
- **Would clear it:** six tabs or fewer, with unconfigured services behind one "Add…" affordance and no billing claim for a tool that is not installed.
- **Status:** `fixed` · verified and fixed by `W49.proc-s311-verify` (unconfigured-service chrome and uninstalled CLI billing claims fixed; 8-tab layout retained per 2026-12-15 owner Round 5 call `W50.beta2-proc-r5-settings-reorg`).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s311-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed unconfigured-service chrome and uninstalled-CLI billing claims with failing-first checks on unpatched `693727a32`. Fixed: `ClaudeCLIUsage.costHeadline`/`costDetail` now report `"<tool> is not installed on this Mac."` when the selected tool's binary is absent (and `SettingsSubscriptionsTab`/`SettingsEstimateFooter`/`OCRView` resolve the selected tool's binary, not always Claude); `SettingsSubscriptionsTab` hides `Detect & Verify` when the CLI is not installed; `SettingsAPIsTab` lists only saved or save-failed keys and puts unconfigured providers behind one `Add API Key…` menu (`ap.settings.addAPIKey`). The 8-tab layout (`General, Processing, Output, Capture, Models, Subscriptions, APIs, Advanced`) is preserved as explicitly requested by the owner in Round 5 (`W50.beta2-proc-r5-settings-reorg`, 2026-12-15). Verified in Tart VM (`SettingsTabsUITests/testCleanDefaultsSurfaceBudget`, `ProcessorUITests/testSettingsTextFieldsShowTheirFieldAndPlaceholder`).

### S-312 · The wizard's time estimate and the Settings/Process Files estimate use different formulas and batch sizes for the same reader

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `SetupProcessEstimate` computes a local reader as `readSeconds × localReadCalibration (≈1.24) + pages × localOutput (≈3.5 s)` plus tag, segmenter and naming terms over the whole answered batch; `SettingsEstimateFooter` uses `defaultCount × secondsPerPage` with no calibration or output term at a fixed 1,000 files; for the on-device reader the wizard shows about 3.4 s per page while the footer shows no time. After Finish, Settings › Processing and the sidebar quote a clearly different time for the same reader and batch.
- **Where:** `Settings/SetupProcessEstimate.swift` (~L25–49); `Views/Settings/SettingsEstimateFooter.swift` (~L185–199); `Models/TimeEstimator.swift` (~L92–95); `Models/LocalModelRoute.swift` (~L91–104). From `147f5dba6`.
- **Would confirm it:** a unit check that feeds the same reader and page count to both estimators; confirmed if they differ by more than the rounding shown.
- **Would clear it:** one estimator behind both surfaces, or the two surfaces label what each includes.
- **Status:** `fixed` · fixed by `W49.proc-s310-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s310-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed on unpatched `7589c232e` (`S-312-repro` FAIL: 1,000-page LightOnOCR-3 4B wizard estimate 9.16h vs Settings footer `TimeEstimator` 6.61h; Apple Vision footer omitted time). Fixed by sharing `SetupProcessEstimate.visionSeconds(pages:)` and `SetupProcessEstimate.localBatchSeconds(...)` across the Setup Wizard, `SettingsEstimateFooter`, and `OCRView.timeEstimate`. Verified exact agreement (`< 1e-9` h) in `scripts/test-settings-sheet.sh` (`ALL PASS`).

### S-313 · The writing-system answer given in the wizard never reaches the reader's language setting in Processing

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** the wizard's world writing-system picker stores `answers.languages` as a layered solver answer only; `DefaultsKeys.visionLanguages` is written by the Processing tab's "Languages" field alone (default `en-US`) and read by the on-device reader. A user who tells the wizard "Japanese" and is recommended the on-device reader still has Processing read pages as English, and two language controls exist with neither updating the other. (Design the fix for every reader's language input, not around one reader's list: owner, 2026-12-14.)
- **Where:** `Views/Settings/SettingsAdvisorSheet.swift` (~L1031); `Views/Settings/AdvisorWizardPages.swift` (~L55); `Views/Settings/SettingsProcessingTab.swift` (~L103–106); `OCR/VisionClient.swift` (~L22); `Settings/SettingsInterviews.swift` (~L473, L760). From `589aeb07f`.
- **Would confirm it:** `SettingsSheetTestDriver` on a scratch suite: answer Japanese in the wizard, finish with the on-device reader; confirmed if `visionLanguages` is still unset or `en-US`.
- **Would clear it:** the wizard's answer feeds the reader-language setting on Finish, and Processing shows the same value.
- **Status:** `confirmed & fixed` (2026-12-16, `W49.proc-s313-verify`, Gemini 4 Neon). Independently reproduced with a failing check first in `SettingsSheetTestDriver` (`got ["en-US"]` after answering Japanese in the wizard and finishing with Apple Vision). Fixed across every reader (not around one reader's list, per owner 2026-12-14): added `ProcessorCore.ReaderLanguageSettings` projecting canonical `WritingCatalog.language` codes to both Apple Vision (`visionRecognitionLanguages` / `visionDefaultsValue`, matching Vision's live supported BCP-47 list and writing `""` for auto-detect rather than stale `en-US` when unsupported or cleared) and prompt-based readers (`displayNames`, `promptHint`, `effectiveCustomPrompt` for Cloud APIs, Gateway, Managed Local VLMs, Local Agent CLIs, and FoundationModels); persisted canonical codes in `DefaultsKeys.readerLanguages` and wired `SettingsAdvisor.applyReaderLanguages` through `SetupReader.apply`, `SettingsAdvisorSheet.finish`, and `SettingsAdvisorSheet.apply`; surfaced active Setup languages in `SettingsProcessingTab` for non-Vision readers as well as Vision's synced `visionLanguages` field; threaded `ReaderLanguageSettings.effectiveCustomPrompt` in `OCRProcessor.startProcessing`. Verified with `ReaderLanguageSettingsTests` (4/4), `scripts/test-settings-sheet.sh` (ALL PASS), and `scripts/test-settings-tabs.sh` (ALL PASS).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-16 W49.proc-s313-verify (Gemini 4 Neon) — confirmed & fixed.

### S-314 · A permanent Setup Wizard card duplicates the Setup box in the Process Files sidebar

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `WorkflowCards` adds a card whose summary is `"\(reader) · \(resolver.advisorSummary)"` directly above the older Setup GroupBox that shows "Reader:" with the same `setupReaderSummary` and the same `additionalLocalReaders` line ("Also installed · Qwen3.5 9B, LightOnOCR-3 4B" on a default surface). Its opt-out is a toggle on the General tab; the wizard has five entry points (card, footer, three Advanced buttons, Processing menu). No disclosure home is declared.
- **Where:** `Views/Settings/WorkflowCards.swift` (~L47–60); `Views/OCRView.swift` (~L977–982, L1074–1090, L1191–1214); `Views/Settings/SettingsGeneralTab.swift` (~L196–203). From `7f66cb9fc`, `445300b9f`, `9764ed01d`.
- **Would confirm it:** VM screenshot of Process Files after setup; confirmed if two stacked boxes name the same reader.
- **Would clear it:** one Setup box (card or GroupBox) with model names in its `?` popover and the wizard reachable from it.
- **Status:** `fixed` · verified and fixed by `W49.proc-s311-verify`.
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s311-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed duplicated Setup card and Setup GroupBox in `OCRView.swift`. Fixed: removed the stacked `SidebarWorkflowCards` card above `GroupBox("Setup")`, integrated `Setup Wizard…` (`ap.ocr.advisor`) into the single `GroupBox("Setup")` alongside `Settings…` (honoring `hideSetupWizardCard`), and moved `additionalLocalReaders` model names into a `?` popover (`HelpButton`, `ap.ocr.additionalReadersInfo`) beside the Reader row. Verified in Tart VM (`SettingsTabsUITests/testCleanDefaultsSurfaceBudget`, `ProcessorUITests/testGeneralHidesSetupCardAndAdvancedOpensProcessingOptions`).

### S-315 · The wizard's Review step shows two parallel reader selectors whose figures disagree

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** "Reading plans" rows call `selectReader(option.mode, estimate: option)` and highlight by `selectedPlanID`; the four "Choose a reader mode" cards call `selectReader(mode, estimate: recommendations.cards[mode])`, re-solved without the clicked plan, and highlight by `reader.choice ?? recommended`. Both set `manuallySelectedReader`. The same page shows two time-and-cost lines per reader that differ.
- **Where:** `Views/Settings/SettingsAdvisorSheet.swift` (~L256–273). From `ad76f5e94` over `6df314b5a`, `724058387`.
- **Would confirm it:** `SettingsSheetTestDriver`: pick a plan row and read the card for the same mode; confirmed if the figures differ or the highlights disagree.
- **Would clear it:** one selector, or the cards derive from the selected plan.
- **Status:** `fixed` · fixed by `W49.proc-s310-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s310-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed on unpatched `7589c232e` (`S-315-repro` FAIL: picking an alternate frontier plan showed `About 5.2 hours (19 s/page)` while the re-solved mode card showed `About 10.8 hours (39 s/page)`). Fixed by extracting `SetupReader.ReviewState.resolve(...)` so each Review mode card derives from `selected` (for the selected mode) or the matching frontier plan, keeping figures and highlights aligned while preserving R6 card-upgrade behavior. Verified passing in `scripts/test-settings-sheet.sh` (`ALL PASS`).

### S-316 · A weekly subscription budget typed in Settings has no plan tier, so the solver blocks the Claude plan route that the wizard estimates

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** the Subscriptions tab writes only `weeklyPlanLimit`; `subscriptionTier` is defaulted only inside the wizard (`.low`). `weeklyRate` returns nil for Claude with no tier and no calibration, `access.viaPlan` requires it when a limit is set, so Advanced › Per-stage models and Range show Claude Code as unavailable ("no weekly subscription estimate for this route") while the wizard's preview prices the same route. Inferred from the code path, not run.
- **Where:** `Views/Settings/SettingsSubscriptionsTab.swift` (~L96–131); `Settings/SettingsSolver.swift` (~L317–340, L395–397); `Views/Settings/SettingsAdvisorSheet.swift` (~L103–105). From `d54613ac4`, `427fea9cc`.
- **Would confirm it:** `SettingsSolverTestDriver` with `weeklyPlanLimit` set, no tier, no calibration; confirmed if the plan route carries that blocker while the wizard path yields an estimate.
- **Would clear it:** both paths default the tier the same way, or Settings asks for the tier beside the budget.
- **Status:** `fixed` · fixed by `W49.proc-s316-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s316-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed on unpatched `1ced5f59b` (`SettingsSolverTestDriver` with `weeklyPlanLimit = 25`, `subscriptionTier = nil`, `claudeWeeklyPointsPerUSD = nil`, `pages = 100` FAILED: `blockers=["no weekly subscription estimate for this route"]`, `viaPlan=false`, `solverWeekly=nil`, while `SetupReader.suggestion` estimated `16.666666666666664%`). Fixed in `SettingsSolver.weeklyRate` by defaulting `answers.subscriptionTier ?? .low` for Claude as well as Codex/Gemini (matching `SetupReader.subscriptionSuggestion` and `SettingsAdvisorSheet`, while preserving calibrated Claude rates and returning `nil` for unknown/multi-plan routes). Verified passing in `scripts/test-settings-solver.sh`, `scripts/test-settings-sheet.sh`, and `ArchiveProcessorTests` (293/293).

### S-317 · An over-limit or missing reading plan is shown as the default and can be saved; unknown estimates print “$0 · 0% weekly”

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** when no plan fits, `readingRecommendations` returns one over-limit option; the list says "No measured reading plan fits your limits…" while `selected = automatic = options.first` drives the live strip, Next and Finish stay enabled and `finish()` never tests `withinLimits`. With a missing or faulty bundled route table the same text appears and Next is dead with no reason; Advanced "Apply" with no reading route calls `onDone(.applied)` having changed nothing. `unknownFigures` renders "Time unknown · $0 · 0% weekly" for a card marked "No matching estimate".
- **Where:** `Views/GeneralInterviewView.swift` (~L14–20, L255–262, L477); `Views/Settings/SettingsAdvisorSheet.swift` (~L84–87, L170, L203–216, L506, L1054–1103); `Views/Settings/AdvisorWizardPages.swift` (~L159–162, L263). From `2ee13ff00`, `6df314b5a`.
- **Would confirm it:** `SettingsSheetTestDriver` with limits no plan meets; confirmed if Finish saves the over-limit plan without a warning, or a card shows "0% weekly" for an unknown estimate.
- **Would clear it:** Finish asks before saving an over-limit plan, a missing route table is named, and unknown figures print as unknown.
- **Status:** `fixed` · fixed by `W49.proc-s310-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s310-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed on unpatched `7589c232e` (`S-317-repro` FAIL: `unknownFigures(.fastFree)` printed `Time unknown · $0 · 0% weekly`; impossible 0.01h limit returned an over-limit plan as `options.first` and pre-selected it without Finish confirmation; missing route table showed the limits text; Advanced Apply stayed enabled with no reading match). Fixed by stripping `$0`/`0% weekly` from `unknownFigures`, keeping `ReviewState.automatic` restricted to `withinLimits` frontier plans, adding a Finish confirmation dialog via `overLimitConfirmationMessage(for:)`, naming missing route tables in `AdvisorReadingPlans(missingRouteTable:)`, and disabling/guarding Advanced Apply when `SettingsAdvisor.noReadingMatch` is true. Verified passing in `scripts/test-settings-sheet.sh` (`ALL PASS`).

### S-318 · Two CLI path resolutions disagree: the wizard and OCR use the login-shell PATH, billing, the retry picker and Codex segmentation do not

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `LocalAgentClient.ocr`/`textCompletion`, `LocalAgentValidator` and the wizard scan call `scan.binary(for:override:)` over the login-shell PATH plus defaults; `ClaudeCLIUsage` (billing), `OCRRetryBackend` (the retry picker's subscription choice) and `CodexWindowTransport` call `LocalAgentClient.resolveBinaryPath`, which is `LocalAgentDiscovery.binary(for:override:directories: nil)` over the process PATH, `~/.volta` and nvm only. Under a Finder launch a CLI reachable only through pnpm, bun, asdf, mise or fnm shims verifies in the wizard and reads pages, yet billing reads `.unknown`, the retry picker omits the subscription reader and Codex segmentation says "Codex CLI was not found". With two installs the two lookups can pick different binaries.
- **Where:** `OCR/LocalAgentClient.swift` (~L66–67, L122–123, L158–160); `OCR/LocalAgentDiscovery.swift` (~L17–58); `OCR/ClaudeCLIUsage.swift` (~L31); `OCR/OCRRetryBackend.swift` (~L68); `Segmentation/CodexWindowTransport.swift` (~L18). From `9f6118da8`.
- **Would confirm it:** `LocalAgentDiscovery.fixtureDirectory` holding a fake CLI outside the process PATH but inside the scan's directories; confirmed if `scan.binary` finds it and `resolveBinaryPath` returns nil.
- **Would clear it:** every consumer resolves through the same scan.
- **Status:** `fixed` · fixed by `W49.proc-s318-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s318-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed on unpatched `6af29e531` (`LocalAgentTestDriver` with `LocalAgentDiscovery.testFixtureDirectoryOverride` isolating a login-shell `pnpm-shims` directory: `scan.binary` found `claude` and `codex`, while `LocalAgentClient.resolveBinaryPath`, `ClaudeCLIBilling.binaryPath`, `CodexWindowTransport.binaryPath`, and `OCRRetryBackend.available` all failed to find them). Fixed by caching the resolved scan directories in `LocalAgentDiscovery` so `binary(for:override:directories: nil)` and `currentSearchDirectories()` read the same scan as `scan.binary`, warming `LocalAgentDiscovery.shared.scan()` at launch, and threading `scan.directories` through `ClaudeCLIUsage`, `CodexWindowTransport`, `ChatGPTPlanControls`, and `OCRView+OCRRetrySheet`. Verified in `scripts/test-localagent.sh` (`ALL PASS`) and `ArchiveProcessorTests` (293/293).

### S-319 · The Settings tool picker keeps the previous tool's CLI path and model override, which the wizard clears

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** the wizard removes `localAgentBinaryPath` and `localAgentModel` when the tool changes; the Subscriptions tab's `Picker(selection: $localAgentTool)` changes only the tool. `LocalAgentBinary.resolve` treats any absolute executable override as authoritative without checking its name, so switching Claude → Codex or Antigravity with a path override launches `claude` with the new tool's arguments and passes a stale model such as `sonnet` as `--model`. The tab's caption only says the path and model can be overridden in Advanced.
- **Where:** `Views/Settings/SettingsSubscriptionsTab.swift` (~L35–66); `Views/GeneralInterviewView.swift` (~L325–327); `Models/LocalAgentConfig.swift` (~L73–77); `OCR/LocalAgentBinary.swift` (~L14–18). From `d54613ac4` beside `9f6118da8`.
- **Would confirm it:** `SettingsTabsTestDriver` on a scratch suite: set a path override and model for Claude, switch the picker to Codex; confirmed if both keys survive.
- **Would clear it:** the picker clears or re-validates the override and model when the tool changes, as the wizard does.
- **Status:** `fixed` · fixed by `W49.proc-s316-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s316-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed on unpatched `1ced5f59b` (`SettingsTabsTestDriver` check 10 on scratch `ThrowawayDefaults` FAILED: switching `claude` -> `codex` left `binaryPath=/opt/homebrew/bin/claude` and `model=sonnet` intact). Fixed by adding `LocalAgentConfig.selectTool(_:in:)` (clearing `localAgentBinaryPath` and `localAgentModel` when the tool changes, preserving them when re-selecting the same tool) and routing both `SettingsSubscriptionsTab`'s picker (`SettingsSubscriptionsTab.selectTool`) and `GeneralInterviewView` through it. Verified passing in `scripts/test-settings-tabs.sh`, `scripts/test-localagent.sh`, and `ArchiveProcessorTests` (293/293).

### S-320 · Individual Download buttons skip the free-space check, and a failed volume query passes it silently

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `LocalAIDownload.confirm` is the only capacity check (it reads `volumeAvailableCapacityKey` for the internal disk and the weights volume) and is reached from the wizard and the Models tab's planner only. `SettingsModelsTab` (`gemma.download()`, `managedOCR.download(m)`, `helper.download()`) and `SettingsCaptureTab` call the managers directly, and `supervisor.install` never checks space, so a 6–8 GB download can fill the disk with the generic "Check your connection and free disk space". Inside `confirm`, `availableBytes(at:)` is `try?` and its callers are `if let`, so a nil reading skips the check.
- **Where:** `LocalModels/LocalAIInventory.swift` (~L199–235); `Views/Settings/SettingsModelsTab.swift` (~L25, L32, L278); `Views/Settings/SettingsCaptureTab.swift` (~L52); `LocalModels/LocalModelSupervisor.swift` `install` (~L282–363). From `9de4eac19`, `707e7fdd6`.
- **Would confirm it:** `LocalModelSupervisorContract` with a stubbed volume reporting less free space than the model; confirmed if a direct `download()` starts.
- **Would clear it:** every download entry point passes through `confirm`, and an unreadable capacity is reported rather than skipped.
- **Status:** `fixed` · `W49.proc-s320-verify` (this commit).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s320-verify — confirmed by Gemini 4 Neon on unpatched `16c6167bd` (`LocalModelSupervisor.install` installed a 1,000,000 GB model without checking space; `LocalAIDownload.confirm` skipped nil volume capacity); fixed by sharing `LocalModelSupervisor.checkDiskSpace` / `spaceError(for:)` across `LocalModelSupervisor.install`, `LocalAIDownload.confirm`, `ManagedLocalOCR.download`, `ManagedSpecialist.download`, `ManagedGemma.download`, and `NewspaperLayoutDownload.start`, reporting unreadable capacity rather than skipping.

### S-321 · Quitting mid-run can leave subscription CLI children running

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `applicationShouldTerminate` cancels the running tasks and returns `.terminateNow`; `applicationWillTerminate` stops the supervisor, Gemma and downloads but has no registry of live CLI processes. `ProcessCanceller` sends SIGTERM and schedules SIGKILL 3 s later with `DispatchQueue.asyncAfter`, which never fires once the app has exited, and both it and the timeout path signal only the direct pid, not the process group. A child that ignores SIGTERM (a Node CLI with its own children) keeps running on the subscription until its own 240 s timeout. Inferred from the code path.
- **Where:** `ProcessorAppDelegate.swift` (~L45–54, L109); `OCR/LocalAgentClient.swift` `ProcessCanceller` (~L513–546, L665–667). Pre-existing mechanism; exposed by the new Antigravity route (`864bd4bb5`) and stage batching (`c1da0249c`).
- **Would confirm it:** `localagent-fake-cli.sh` ignoring SIGTERM, start a run, quit the app from a contract; confirmed if the fake CLI (or its child) survives the quit.
- **Would clear it:** quit waits for or SIGKILLs the process group before exiting.
- **Status:** `fixed` · verified and fixed by `W49.proc-s321-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s321-verify (Gemini 4 Neon, independent of Claude Fable 5.1; Tier-2 diff reviewed by Claude Sonnet) — confirmed by failing-first tests on unpatched `a4ea753df` in `LocalAgentTestDriver` (`sigterm_ignore` fake CLI with a background `sleep 60` grandchild): on timeout, `parentDead=true, childDead=false` (direct-pid `kill` leaked the grandchild); on quit (`cancel` + `ProcessorAppDelegate.applicationWillTerminate`), `parentDead=false, childDead=false` (no live CLI registry and `asyncAfter(3s)` never ran before exit). Fixed by capturing each child's process group (`ProcessCanceller.processGroup(of:)` with `group == pid && group != getpgid(0)` guard and a warning if non-leader), signalling `-pgid` in `ProcessCanceller.stop` and `runProcess` timeout/cancel cleanup (with `ProcessCanceller.detach()` in `defer` to avoid signalling recycled pgids), and adding `LocalAgentClient.ActiveProcessRegistry` + `stopAllRunningProcesses(shuttingDown: true)` called synchronously from `ProcessorAppDelegate.applicationWillTerminate` (SIGTERM → 1.5 s grace → `kill(-pgid, SIGKILL)` for any still-running process or live group member). Verified passing in `scripts/test-localagent.sh` (`ALL PASS`), `scripts/test-segmentation-plan.sh` (`ALL PASS`), and `ArchiveProcessorTests` (293/293).

### S-322 · Measured tagging and Gemma worker footprints exceed the guide's “none over 10 GB” claim

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `segbench-results/processor-round5-memory.md` (from `321d004cc`) records the tagging worker's peak physical footprint at 10,146 MB and the Gemma 3 12B label worker at 9,573 MB on the 18 GB M3 Pro, with system swap in use at 7.1–7.8 GiB and swap-in over the tagging interval rising from 2.08 to 4.68 GB. `ArchiveProcessor/CLAUDE.md` (~L41) still says "none over 10 GB", `memoryCeilingGB` is 10.0, and `box-folder-detector.md` quotes 8 GB for Gemma. Either the claim or the ceiling is wrong, and the memory KNOWN_ISSUES item is listed as fixed while the 1.94 GB app peak the owner reported was not reproduced.
- **Where:** `ArchiveProcessor/CLAUDE.md` (~L41); `LocalModels/LocalModelSupervisor.swift` (`memoryCeilingGB`); `ArchiveProcessor/segbench-results/processor-round5-memory.md`; `ArchiveProcessor/KNOWN_ISSUES.md` memory entry.
- **Would confirm it:** read-only: the figures above against the claim.
- **Would clear it:** the guide and ceiling state the measured peaks (and what they mean on a 16 GB Mac), or a re-measurement shows the peaks under 10 GB.
- **Status:** `cleared` (2026-12-17, `W49.proc-s322-verify`). Confirmed the doc/unit/status mismatch in read-only inspection (Gemini 4 Neon, independently checking Claude Fable 5.1's `9c7df2ba3` finding) and reconciled all four surfaces: `StageMetrics.swift` reports decimal MB (`bytes / 1_000_000`), so Round 5's `10,146 MB` tagging peak is `9.45 GiB` (`10.15 GB` decimal) and Gemma's `9,573 MB` peak is `8.92 GiB` (`9.57 GB` decimal), both under `LocalModelSupervisor.memoryCeilingGB = 10.0` GiB (`10.74 GB` decimal, checked against `ri_lifetime_max_phys_footprint / 2^30`), while `ct-read.md`'s `8.04 GiB` was MLX-only GPU memory (`mx.get_peak_memory() / 2**30`). Reconciled `ArchiveProcessor/CLAUDE.md`, `LocalModelSupervisor.swift` (`peakGB` / `gemma3_12b` / `memoryCeilingGB` doc-comments, noting active swap on 18 GB and closing other apps on 16 GB), `box-folder-detector.md`, `processor-round5-memory.md`, and `ArchiveProcessor/KNOWN_ISSUES.md` (adding an OPEN entry linking `W50.beta2-proc-r5-interactive-memory-followup` for the unreproduced 1.94 GB interactive peak and tagging swap).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised (Claude Fable 5.1 at `9c7df2ba3`).
  - 2026-12-17 W49.proc-s322-verify — confirmed doc/unit/status mismatch and reconciled guide, ceiling comments, benchmark notes, and KNOWN_ISSUES (Gemini 4 Neon).

### S-323 · A fresh install defaults to a managed reader that is not downloaded

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `ReaderChoice.prepareFirstRun` picks `offered.first(where: installed) ?? offered.first` and applies `ReaderChoice.managed(reader)` even when nothing is downloaded (and `.onDevice`, labelled experimental, on Macs with no offered reader). Settings › Processing then starts on a reader tagged "— not downloaded" with the "not in the current folder" warning, and a run before the download stops with a download-or-choose message. Possibly intended as a nudge toward the wizard; it sits on the default surface for every new user.
- **Where:** `Views/Settings/SettingsReaderPicker.swift` `prepareFirstRun` (~L80–92); `ArchiveProcessorApp.swift` (~L68). From `724058387`.
- **Would confirm it:** a clean defaults suite with no models installed; confirmed if the selected reader is a managed model with state ≠ installed.
- **Would clear it:** a fresh install selects an installed reader (or none, with the wizard offered), or an owner call keeps the nudge and the warning names the wizard.
- **Status:** `fixed` · verified and fixed by `W49.proc-s311-verify`.
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s311-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed `ReaderChoice.prepareFirstRun` fell back to an un-downloaded `offered.first` managed model (or experimental `.onDevice` when no local models are offered). Fixed: `prepareFirstRun` selects an installed offered managed reader if one is already present, otherwise `ReaderChoice.appleVision` (built-in, ready to run, no `"— not downloaded"` warning); updated `ArchiveProcessor/CLAUDE.md` to match. Verified by headless checks in `SettingsTabsTestDriver` and in Tart VM (`SettingsTabsUITests/testCleanDefaultsSurfaceBudget`).

### S-324 · A paid or API reader chosen in the retry picker skips the monthly-limit pre-check

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `retryOne` has `guard usesExplicitBackend || reserveMonthlyImage(ocrURL, …)`, so any explicit backend from the picker skips `reserveMonthlyImage` and `history.newspaperSpend.add`. The ledger-level `beginPaidRequest(limit:)` probably still refuses, so this is likely a missing early message rather than uncapped spend. Inferred; the ledger refusal path was not traced.
- **Where:** `OCR/OCRProcessor+Pipeline.swift` `retryOne` (~L4566); `OCR/OCRRetryBackend.swift` (~L36–96); `Views/OCRView+OCRRetrySheet.swift` (~L131–134). From `8b3c1c770`, `4fdf0fd32`.
- **Would confirm it:** scratch retry with an API backend and a monthly limit already reached; confirmed if the request is attempted or refused only after the call.
- **Would clear it:** the explicit-backend path reserves against the same monthly limit before sending.
- **Status:** `fixed` · verified and fixed in `W49.proc-s298-verify` (2026-12-17, Gemini 4 Neon).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s298-verify — **confirmed and fixed** (Gemini 4 Neon, independent of Claude Fable 5.1; Tier-2 diff reviewed by Claude Sonnet). Reproduced on unpatched `62cb4d84c` in `RetryBackendTestDriver`: an explicit paid API retry with the monthly limit already spent bypassed the pre-check. Fixed by having `reserveMonthlySpend` fall back to `PaidRequests.context?.limit` and `PaidRequests.context?.store` (with `cancelsRun: Bool = true` so a declined standalone post-run retry does not call `cancel()` when no run is active), adding `reserveExplicitRetryMonthlyImage(runConfig:cancelsRun:)` (pricing explicit direct API / remote gateway routes via `CostEstimator`, refusing unpriced routes/unsubscribed Claude CLI, and passing free local, Apple Vision, and subscription CLI routes), and invoking it in `retryOne` both standalone (before `beginCatalogueRun`, with `cancelsRun: false`) and mid-run. Verified with `test-retry-backend.sh` (`monthlySpend` set, standalone `monthlySpend == nil`, and free local-gateway control).

### S-325 · Back in Manual Tagging is not gated on an unreadable date, and the warning clears on return

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** Back is disabled only at index 0; an unreadable entry leaves `date` at the last valid keystroke reading and sets `unreadable`; after Back and Next the field reseeds from `date`, the text reads fine and the "It will not be saved" warning vanishes, so the card carries an older or partial date with no hint. Inferred from reading the path.
- **Where:** `Views/ManualTaggingReviewView.swift` (~L82–86); `Views/TypedDateField.swift` `apply`/`seed`; `OCR/OCRProcessor+Tagging.swift` `persistManualTaggingCursor`. From `33508fddf`.
- **Would confirm it:** VM XCUITest: type an unreadable date, Back, Next; confirmed if the warning is gone and the stored date differs from the typed text.
- **Would clear it:** the warning persists until the text is valid or cleared, or Back keeps the typed text.
- **Status:** `fixed` · fixed by `W49.proc-s305-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s305-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed by failing-first VM XCUITest (`testS325ManualTaggingBackKeepsUnreadableDateAndWarning`: warning cleared and typed text vanished after Back and Next); fixed by preserving `unreadableDateText` / `unreadableSentWithText` on `ManualTagSegment` / `SegmentTagData` and seeding `TypedDateField` / `SentWithDateSection` from the preserved text while `unreadable` is true, plus gating `Review Collection Names` on all cards having valid dates. Verified passing in VM XCUITest.

### S-326 · “Set aside. It will be tried with another reader” is shown for every mid-run failure, on routes with no fallback pass

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `OCRView` passes `isReadingFiles: processor.isProcessing && !isInReviewMode` and `ProcessableItemRow` then shows `OCRFailurePresentation.setAsideNote` whatever the route; only the local pipeline has an automatic fallback pass, so on a cloud or subscription run the failure is hidden behind a promise, and the end-of-run retry sheet asks the user to choose a reader.
- **Where:** `Views/OCRView.swift` (~L2024); `Views/Shared/ProcessableItemRow.swift` (~L150–152); `ProcessorCore/OCRFailurePresentation.swift`. From `4fdf0fd32`.
- **Would confirm it:** scratch cloud run with a stubbed failure; confirmed if the row shows the set-aside note.
- **Would clear it:** the note appears only when a fallback pass is actually scheduled for the route.
- **Status:** `fixed` · fixed by `W49.proc-s306-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s306-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed on unpatched `c30330ad3`: `ProcessableItemRow` displayed `OCRFailurePresentation.setAsideNote` for every `isReadingFiles` failure regardless of route (even `MessageJourneyUITests/testCanRetryEmptyLocalReadingWithAnotherBackend` on a non-managed local server with empty `localFallbackOrder`). Fixed by tracking `OCRProcessor.localFallbackPassPending` (set only when a run actually schedules non-empty `OCRRetryBackend.localFallbackOrder`, cleared on the final fallback reader and on run end) and gating `ProcessableItemRow`'s set-aside note on `willAutoFallback: processor.willAutoFallback(rowJob)` (which also checks `OCRLocalFallback.shouldRetry` and excludes multi-page PDFs and review windows), while non-fallback routes show the plain failure reason mid-run without a stale per-row retry hint. Verified in `scripts/test-multipage-reocr.sh` (5/5 S-326 checks) and Tart VM XCUITest (`testCanRetryEmptyLocalReadingWithAnotherBackend` + screenshot `processor-empty-local-reading.png`).

### S-327 · Rotation radio labels are relative to a base recaptured each time the review appears

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `captureDisplayedRotation` runs on appear, so the base is the item's rotation when the window appears; re-entering the rotation review (Back from labels, a replay, or the S-307 recreate) makes "0°" mean the already-edited angle, and restoring the original orientation needs a different radio than the first time. Sign and base otherwise agree with the written PDF (clockwise absolute degrees).
- **Where:** `Views/OCRView+DocumentSegmentReviewSheet.swift` (~L105, L532–536). From `47997dca5`.
- **Would confirm it:** VM: rotate a page 90°, leave and re-enter the rotation review; confirmed if the selected radio reads 0°.
- **Would clear it:** the base is captured once per run (or labels are absolute).
- **Status:** `fixed` · fixed by `W49.proc-s305-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s305-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed by failing-first VM XCUITest (`testS327RotationReviewReentryKeepsOriginalBase`: re-entering Review Rotation via Undo from Labels re-zeroed `0°` onto the edited `90°` angle); fixed by storing the starting orientation once per run in `OCRProcessor.rotationReviewBaseDegrees` (`captureRotationReviewBaseIfNeeded()` / `rotationReviewBase(for:)`, reset on run start/Clear), plus `.contentShape(Rectangle())` on `rotationRadio`. Verified passing in VM XCUITest (`testS327RotationReviewReentryKeepsOriginalBase` and `KeyboardNavigationUITests/testRotationReviewDistinguishesPlainAndCommandBrackets`).

### S-328 · Saved review-window frames are restored without an on-screen clamp

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** the presenter calls `setFrameUsingName` then `setFrameAutosaveName`; `MainWindowSetup` clamps the main window after a display change but the review windows have no equivalent, so a frame saved on a larger display could land with its Next or Finish bar off-screen unless AppKit's default constraining covers it. Lower confidence.
- **Where:** `Views/ManualSegmentTagView.swift` (~L779–786); `ContentView.swift` `MainWindowSetup`. From `d58e51ce9`.
- **Would confirm it:** write a frame for `Processor Review Document Segmentation Review` outside the VM screen into the defaults, reach the review; confirmed if the window appears partly off-screen.
- **Would clear it:** AppKit constrains it, or the presenter clamps to `visibleFrame`.
- **Status:** `fixed` · fixed by `W49.proc-s305-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s305-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed via macOS `NSWindow.setFrameUsingName` that partially off-screen saved frames (titlebar on-screen, bottom Confirm/Finish bar below the display) are left unclamped (`contained=false`); fixed by adding `ReviewWindowFrameClamp.clamped(_:to:)` and clamping restored frames in `ReviewWindowPresenter.Coordinator.sync`. Verified passing in `ReviewWindowBehaviorTests` (real `NSWindow` + `UserDefaults.standard`) and VM XCUITest (`testS328SavedReviewWindowFrameClampedOnScreen`).

### S-329 · Three routes to Improve OCR on a flagged page

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `flaggedPageActions` adds an "Improve OCR…" button beside "Inspect <page>" for each flagged page, duplicating the Processing menu's "Improve OCR on Flagged Files…" and the inspector sheet's own `onImproveOCR` button (rule 4: menus and popovers before new buttons).
- **Where:** `Views/OCRView.swift` (~L1905). From the Round 4/5 recovery work (`8b3c1c770` or adjacent; hash not pinned).
- **Would confirm it:** read-only: the three call sites at origin/main.
- **Would clear it:** one per-row action (Inspect, with Improve OCR inside it) plus the menu.
- **Status:** `fixed` · fixed by `W49.proc-s306-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s306-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed the three call sites at `c30330ad3` (`ProcessingCommands.swift` menu, `FileTextViewerSheet` `ap.ocr.improveInspectedPage`, and `OCRView.flaggedPageActions` `ap.ocr.improveFlaggedPage`). Removed the duplicate `Improve OCR…` button from `flaggedPageActions`, leaving one per-row action (`Inspect <page>`, with `Improve OCR…` inside the sheet) plus the Processing menu. Verified in Tart VM XCUITest (`testCompletedPDFRunNamesAndShowsTheFlaggedSourcePage` confirms `ap.ocr.improveInspectedPage` works and `ap.ocr.improveFlaggedPage` is absent; screenshot `processor-flagged-ocr-pdf-page.png`).

### S-330 · The wizard's “Space for local models” answer is dropped unless a local reader is finished

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** the Limits-step picker shapes the recommendation, but `finish` saves `weightBudget` only when `reader.choice == .higherAccuracyMac`; a deliberate "None" answer followed by Finish with another reader is lost, the next wizard pass resets to the stored 10 GB default and local plans reappear. The same budget is also bound to the 0–32 GB slider in `LocalAIPlanner` on the Connection step, so one budget has two controls in the wizard.
- **Where:** `Views/Settings/SettingsAdvisorSheet.swift` (~L324, L688–700, L1091–1094); `Views/Settings/SettingsLocalAI.swift` (~L84). From `9f105c5e2`, `445300b9f`.
- **Would confirm it:** `SettingsSheetTestDriver`: choose None, finish with the on-device reader, start the wizard again; confirmed if the budget shows 10 GB.
- **Would clear it:** the answer is saved whatever reader is chosen.
- **Status:** `fixed` · fixed by `W49.proc-s310-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s310-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — confirmed on unpatched `7589c232e`: `SettingsAdvisorSheet.finish` only wrote `localAIWeightBudget` when `reader.choice == .higherAccuracyMac`, dropping a deliberate `None` (0 GB) choice when finishing with Apple Vision. Fixed by saving `weightBudget` via `SetupReader.saveLocalModelBudget(...)` unconditionally on Finish (and loading saved `localAIOmissions` in `load()`). Verified passing in `scripts/test-settings-sheet.sh` (`ALL PASS`).

### S-331 · The 90 s model-load timeout is fixed although weights can now live on an external drive

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `loadTimeout = .seconds(90)` waits for the worker's port announcement, which comes only after 5–8 GB of weights are read; on a slow USB, HDD or network volume the load can exceed it, `worker(for:)` throws `Failure.start`, `withWorker` unloads and rethrows, and with stage batching every document would pay another 90 s attempt (no backoff outside `ManagedGemma.read`). No external-drive load time was measured in the range.
- **Where:** `LocalModels/LocalModelSupervisor.swift` (~L62, L478–483, L821–825); `LocalModels/LocalModelStorage.swift`. External store from `9de4eac19`.
- **Would confirm it:** time a 9B load from an external volume; confirmed if it approaches or exceeds 90 s, or if a timed-out stage retries per document.
- **Would clear it:** the timeout scales with the weights' volume (or measured first-load time), and a failed load fails the stage once.
- **Status:** `fixed` · `W49.proc-s320-verify` (this commit).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s320-verify — confirmed by Gemini 4 Neon on unpatched `16c6167bd` (`withStage` retried a failing load on every document, `loads=2`; `loadTimeout` was fixed at 90 s); fixed by scaling `effectiveLoadTimeout(for:)` to `externalLoadTimeout` (300 s) on external/network volumes and recording `stage.loadFailed` on genuine load failures (timeout or process exit, not external unload/pressure) so a stage fails once.

### S-332 · The managed-model fallback to the user's own local server bypasses the external-server turn

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `ManagedOCRModel.sendImageCall` and `sendItemFieldTextCall` fall back to `NetworkSession.data` against 127.0.0.1:8080 when the model is not installed on internal storage, without `withExternalServerTurn` (which the other loopback callers use). After `c1da0249c` the metadata batch runs right after the reader stage, so a managed 9B worker in its keep-alive window can be resident while the user's server loads its own model: two large models at once. `ItemFieldExtractor+Run.macReply` wraps the send in `try?`, so a failure yields a document with no catalogue fields and no message.
- **Where:** `OCR/ManagedLocalOCR.swift` (~L112–142); `OCR/ItemFieldExtractor+Run.swift` `macReply`; compare `OCR/OpenAICompatibleClient.swift` (~L303, L440), `Segmentation/LocalSegmenter.swift` (~L351). Pre-existing path; the external-store guard is from `9de4eac19`/`707e7fdd6`.
- **Would confirm it:** `LocalModelSupervisorContract` with a resident worker and a stubbed loopback server; confirmed if the fallback call proceeds without the worker unloading.
- **Would clear it:** the fallback takes `withExternalServerTurn`, and a failed send is reported.
- **Status:** `fixed` · `W49.proc-s320-verify` (this commit).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s320-verify — confirmed by Gemini 4 Neon on unpatched `16c6167bd` (both `sendImageCall` and `sendItemFieldTextCall` hit `127.0.0.1:8080` while a managed worker stayed resident; `ItemFieldExtractor.extract` returned `.mac(image: nil, text: nil)` on failed fallback); fixed by wrapping both fallbacks in `supervisor.withExternalServerTurn(named:)` and logging/returning `.failed(reason)` from `ItemFieldExtractor` when both Mac halves fail.

### S-333 · The runtime install's subprocess PATH is no longer hermetic

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `environment(model)` sets `PATH=/usr/bin:/bin` for uv, Python and the download, but the install's `run()` goes through `LocalAgentClient.runProcess`, which rewrites PATH with `LocalAgentBinary.environment` (the binary's own directory first, then `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, `~/.npm-global/bin`). uv is pinned (`--no-config --managed-python`) and Python runs with `-I`, so exposure is small; the comment and design intent say hermetic and the code is not.
- **Where:** `LocalModels/LocalModelSupervisor.swift` (~L194); `OCR/LocalAgentClient.swift` `runProcess` (~L615). From `fcd923616`, `9f6118da8`.
- **Would confirm it:** a contract that records the PATH the install child receives; confirmed if it contains anything beyond `/usr/bin:/bin`.
- **Would clear it:** the install path bypasses the PATH rewrite or passes the hermetic environment through.
- **Status:** `fixed` · `W49.proc-s320-verify` (this commit).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s320-verify — confirmed by Gemini 4 Neon on unpatched `16c6167bd` (`uv` received `PATH` with `uv-aarch64-apple-darwin`, `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, `~/.npm-global/bin`, `/usr/sbin`, `/sbin`); fixed by adding `preserveEnvironment: Bool = false` to `LocalAgentClient.runAsync` / `runProcess` and enabling it in `LocalModelSupervisor.run` so install children receive `PATH=/usr/bin:/bin`.

### S-334 · `concurrencyCap` is dead, so subscription CLIs always run two calls at once

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `LocalAgentConfig.concurrencyCap` defaults to 1 and `effectiveConcurrencyCap` has no call site; the only control is the static `RequestLimiter(limit: 2)` shared by every caller and tool, and `schedulingWorkerCount` feeds four workers, so two `claude`, `codex` or `agy` calls run at once against a personal subscription although the config documents 1 as the default. Pre-existing (outside the reviewed range), recorded under the no-unqueued-candidates rule.
- **Where:** `Models/LocalAgentConfig.swift` (~L27, L44); `OCR/LocalAgentClient.swift` (~L46); `OCR/OCRProcessor+OCR.swift` (~L32–37).
- **Would confirm it:** read-only: zero references to `effectiveConcurrencyCap` outside its definition.
- **Would clear it:** the limiter reads the configured cap, or the dead setting is removed.
- **Status:** `fixed` · verified and fixed by `W49.proc-s321-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s321-verify (Gemini 4 Neon, independent of Claude Fable 5.1; Tier-2 diff reviewed by Claude Sonnet) — confirmed by read-only grep (zero call sites for `effectiveConcurrencyCap`) and failing-first tests on unpatched `a4ea753df` in `LocalAgentTestDriver`: `OCRProcessor.schedulingWorkerCount` returned `4` for `LocalAgentConfig` with `concurrencyCap` 1, 2, or 99, and `LocalAgentClient` ran 2 concurrent fake-CLI processes even when `concurrencyCap == 1`. Fixed by extending `RequestLimiter.acquire(maxConcurrent:)` / `release(maxConcurrent:)` to honour per-call caps (narrowed by active callers' caps, FIFO-drained, cancellation-safe), threading `config.effectiveConcurrencyCap` through `LocalAgentClient.invoke`, and having `OCRProcessor.schedulingWorkerCount(for:gateway:localAgent:)` return `agent.effectiveConcurrencyCap` (wired at both `OCRProcessor+OCR.swift` and `OCRProcessor+Pipeline.swift`). Verified passing in `scripts/test-localagent.sh` (`ALL PASS`), `scripts/test-network-session.sh` (`ALL PASS`), and `ArchiveProcessorTests` (293/293).

### S-335 · The Antigravity route relies on a deny-list over a tool that auto-approves, and its probe never exercises the denied tools

- **Raised:** 2026-12-16 · W49.proc-arch-review · Claude Fable 5.1 at `9c7df2ba3`.
- **Suspected behaviour:** `LocalAgentTool` denies `command(*)`, `write_file(*)`, `mcp(*)`, `read_url(*)` and `execute_url(*)` for `agy`, whose print mode "runs tools without asking" (commit `864bd4bb5`); any other mutating or network tool the CLI exposes (edit, delete, browser, search) stays allowed, the prompt carries untrusted page text, and the call runs with cwd in the shared temporary directory. The verification probe is prompt-only and never confirms the deny settings are honoured. The commit itself notes the route was not yet run in the VM.
- **Where:** `ProcessorCore/LocalAgentTool.swift` (~L55–56); `OCR/LocalAgentClient.swift` (~L238); `ProcessorCore/LocalAgentVerification.swift`. From `864bd4bb5`.
- **Would confirm it:** list `agy`'s tool inventory in print mode and compare with the deny list; confirmed if a mutating tool is missing from it, or if a probe with an instruction to write a file succeeds.
- **Would clear it:** an allow-list of read-only tools (or a documented full deny set) and a probe that proves a denied tool is refused.
- **Status:** `fixed` · fixed by `W49.proc-s318-verify` (2026-12-17).
- **History:**
  - 2026-12-16 W49.proc-arch-review — raised.
  - 2026-12-17 W49.proc-s318-verify (Gemini 4 Neon, independent of Claude Fable 5.1) — probed live `agy` 1.5.22 (`--model gemini-4-hydrogen-low`) and confirmed on unpatched `6af29e531`: `agy`'s permission engine defines six resource categories (`read_file`, `write_file`, `command`, `mcp`, `read_url`, `execute_url`) and has no `--allowedTools` flag; `antigravityReadOnlySettings` blocks `write_file`, `edit_file`, and `run_command` (verified live), while `search_web` is not gated by `permissions.deny`, `agy` ran with `cwd` in the shared temp dir, and `probe()` never tested tool refusal (failing-first `LocalAgentTestDriver` with `LOCALAGENT_FAKE_MODE=ignore_deny` returned `.works` even after writing a file). Fixed by isolating `agy`'s working directory per call in `LocalAgentClient.ocr`/`textCompletion`/`probe`, making `probe()` for `.gemini` attempt a canary `write_file` in an isolated scratch dir and fail with `.readOnlyNotEnforced` if the file is created, and documenting the full `agy` 1.5.22 permission surface and `search_web` caveat on `LocalAgentTool.antigravityReadOnlySettings`. Verified in `scripts/test-localagent.sh` (`ALL PASS`), `ArchiveProcessorTests` (293/293), and live against `agy` 1.5.22 (`write_file` denied by rule, `PROBE OK`, no canary created).

### S-336 · The off-screen Reader shows no Capture marker for the Round 6 batch although its index holds every one

- **Raised:** 2026-12-16 · W50.beta2-proc-r6-reader-open-check · Claude Opus 5.5 at `f1756494d`.
- **Suspected behaviour:** `ContractJourneyUITests` on the 48 Round 6 PDFs (catalogue companions, page 2 `Classification:` lines) in the Tart VM: View ▸ Columns ▸ Capture marker stayed disabled for the whole 120 s wait, and the list header's own column menu (which asks `NavigationModel.isColumnAvailable` live) showed it disabled too, so `NavigationModel.classifications` stayed empty. Yet the guest's fixture index (`AR-GUI-Fixture/content-index-v2.sqlite3`, written by the app at launch) held 48 rows with 48 classifications under the listed absolute paths, ArchiveCore's `PDFHeaderParser.extract` reads the right marker from every file in under 0.1 s, and a unit test driving the same model through the fixture launch path (`ARUITestRootPath`, unscoped index, Processor-shaped PDF and companion) gets the marker (`ReaderCatalogueLiveTests.testCatalogueRootShowsTheCaptureMarkerFromPageTwo`). Date, quality, read state and subjects matched on every row read. The 2026-12-07 pass of the same test (113/113, catalogue output) predates `7a01bc0d3` and the other Reader fixes since.
- **Where:** `Views/NavigationModel+FilterSortAndTree.swift` `refreshFormatStatuses` (generation guard, `workspaceIndexValues`); `Search/ContentIndexer.swift` `classifications(for:)`/`openForQuery`; the fixture index redirect in `ContentIndexer.init()`.
- **Would confirm it:** run the journey with a DEBUG log of `refreshFormatStatuses` (paths count, classifications count, generation kept or superseded) and the index failure state; confirmed if the model asks for the listed paths and gets nothing, or never publishes.
- **Would clear it:** the Capture marker column shows the batch's markers in the VM journey, with a test that fails before the fix.
- **Status:** `fixed` · `W50.beta2-reader-s336-verify` (Gemini 4 Neon, 2026-12-17).
- **Root cause & fix:** Instrumented `refreshFormatStatuses`, `ContentIndexer`, and `isColumnAvailable` in the Tart VM journey: `NavigationModel.classifications` actually populated all 48 markers 430 ms after `View ▸ Columns` first evaluated `isColumnAvailable(classification)` (when `cls=0`), and `isColumnAvailable` was never called again. SwiftUI's inline `Menu("Columns") { ForEach(AppKitTableView.columnDefinitions, …) }` in `ArchiveReaderCommands` kept its initial snapshot over the static array and class reference. Extracted `ColumnsMenu` as a `View` with `@ObservedObject var nav: NavigationModel` and value-captured `hidden`/`available` sets; `ContractJourneyUITests` on the Round 6 batch now passes 48 of 48 rows with 0 mismatches.
- **History:**
  - 2026-12-16 W50.beta2-proc-r6-reader-open-check — raised.
  - 2026-12-17 W50.beta2-reader-s336-verify — reproduced in VM (trace + failing `ContractJourneyUITests`), fixed in `ArchiveReaderCommands.swift` (`ColumnsMenu`), verified 48/48 in Tart VM; `batch2_NoBackup` input removed.


### S-337 · `ScannedPDFView` `.sheet(item:onDismiss:)` race clobbers the next spread or digital-text continuation and hangs on cancel

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660` (routine delta pass; four read-only readers, every carried finding verified by the reviewer on the code at the cutoff).
- **Suspected behaviour:** `resolveSpread` and `resolveDigitalText` set `spreadProposal = nil` / `digitalTextJob = nil` and resume continuation #1 immediately before AppKit finishes dismissing sheet #1. On a PDF with ≥2 facing spreads or a batch with ≥2 digital-text PDFs (when clicking Skip, or Process with built-in concurrency > 1), the loop immediately presents prompt #2 (`spreadContinuation = cont2; spreadProposal = proposal2`). When sheet #1's dismissal completes, SwiftUI invokes `onDismiss` → `resolveSpread(.keepWhole)` / `resolveDigitalText(.skip)` with no identity check (contrast `OCRView.swift:876`), consuming `cont2` and silently keeping spread #2 whole or skipping PDF #2 without showing its sheet. In addition, `wireCallbacks()` uses bare `withCheckedContinuation` with no `withTaskCancellationHandler` and no `.onDisappear` cleanup, so cancelling or closing the window while a sheet is awaiting hangs `runTask` with `isRunning == true`.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Views/ScannedPDF/ScannedPDFView.swift` `body` (~L125–136), `resolveDigitalText` (~L468–473), `resolveSpread` (~L475–480), `wireCallbacks` (~L484–518). Introduced by `f18e56d18` (`W52.proc-pdf-ui`).
- **Would confirm it:** drive `ScannedPDFView` on a scratch 2-spread PDF (or two born-digital PDFs clicking Skip on #1) and verify whether prompt #2 is silently skipped without user interaction; also call `processor.cancel()` while a prompt is suspended and check whether `isRunning` clears.
- **Would clear it:** continuation #1 resumes only after dismissal settles (or `onDismiss` checks item identity and serializes the next presentation), both continuations cancel cleanly via `withTaskCancellationHandler` and `.onDisappear`, and a test covers 2-spread and 2-digital-text sequences plus cancel.
- **Status:** `fixed` · verified and fixed by `W49.proc-s337-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s337-verify (Claude Opus 5.5, independent of Gemini Neon; diff reviewed by a same-family adversarial subagent after cross-family `review-diff` timed out) — confirmed failing-first: with the view's prompt logic extracted verbatim into `ScannedPDFPromptSlot` (resume at the button, `onDismiss` answers the fallback with no identity check), `ScannedPDFInteractionTests.testSecondPromptIsNotAnsweredBySheetOnesDismissal` answered prompt 2 unseen (`["split", "fallback"]`). Fixed: the slot holds a sheet choice until `onDismiss` and only then resumes the run, so prompt 2 is presented after sheet 1 has closed; `ask` uses `withTaskCancellationHandler` (Cancel ends the wait with the fallback), and `ScannedPDFView.onDisappear` cancels the run and both slots. Unit tests cover two prompts in a row, dismissal without a choice, task cancellation and `cancel()`.

### S-338 · Clicking “Resume unfinished…” in `ScannedPDFView` silently does nothing when the interrupted PDF is already in `processor.jobs`

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** After cancelling or failing a non-built-in Scanned PDFs run mid-book, `.onChange(of: processor.isRunning)` refreshes `unfinishedRuns` and displays `"Resume unfinished…"` while the interrupted PDF remains in `processor.jobs` as `.cancelled` or `.failed`. Clicking `"Resume unfinished…"` calls `processor.add(urls)` → `ScannedPDFIntake.collect(urls, existing: jobs.map(\.source))`, which deduplicates the already-present URL out without changing its status, sets `dismissedUnfinished = true` (hiding the banner), and checks `if canStart` — which is `false` because `hasQueuedJobs` is `false`. Nothing runs and no feedback appears.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Views/ScannedPDF/ScannedPDFView.swift` `unfinishedBanner` (~L235–260), `resumeUnfinishedRuns` (~L598–609), `hasQueuedJobs` / `canStart` (~L59–69); `OCR/ScannedPDF/ScannedPDFProcessor.swift` `add(_:)` (~L92–97). Introduced by `f18e56d18` (`W52.proc-pdf-ui`).
- **Would confirm it:** start a non-built-in Scanned PDFs run on a scratch multi-page PDF, cancel after page 1 is checkpointed, then click `"Resume unfinished…"` — confirmed if the banner vanishes while the job stays `.cancelled` and `isRunning` stays `false`.
- **Would clear it:** `resumeUnfinishedRuns()` re-queues matching non-running jobs in `processor.jobs` (resetting `.cancelled`/`.failed` → `.queued`) before starting, and only dismisses the banner when a run starts (or explains why it could not).
- **Status:** `fixed` · verified and fixed by `W49.proc-s337-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s337-verify (Claude Opus 5.5) — confirmed failing-first: `testReAddingACancelledFileRequeuesItAndRuns` on unpatched `ScannedPDFProcessor.add` left the re-added file `.cancelled` (1 engine run, not 2). Fixed: `add` puts a listed `.cancelled`/`.failed` file that is added again back in the queue (a `.needsPassword`, finished or skipped file is left alone, `testReAddingLeavesPasswordAndFinishedFilesAlone`), and `resumeUnfinishedRuns()` hides the notice only when a run starts; otherwise the notice stays and the bottom bar says why.

### S-339 · Locked-PDF password field drops uncommitted input on mouse-click `Start`/`Retry Failed` and wipes `.needsPassword` error on untouched blur; `Retry Failed` lacks destination/reader guard

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** (1) `ScannedPDFJobRow` buffers the password in `@State private var passwordText` and commits only on `.onSubmit` or `!passwordFocused`. On macOS, clicking an `NSButton` (`Start` or `Retry Failed`) does not resign first responder from `NSSecureTextField`, so typing a password and clicking `Start`/`Retry Failed` starts the run with `passwords[id] == nil` (or the previous wrong password). (2) After a `.needsPassword` failure, focusing and blurring the field without editing fires `onPasswordCommit(passwordText)` and `ScannedPDFProcessor.setPassword` unconditionally flips `.needsPassword` back to `.queued` and clears `message = ""`, violating `AGENTS.md` §"UI conventions" (*"A field left untouched writes nothing"*). (3) `Retry Failed` at `ScannedPDFView.swift:401–406` lacks `.disabled(!hasValidDestination || !readerOffered)`, so clicking it without a valid output folder or offered reader re-fails every job immediately.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Views/ScannedPDF/ScannedPDFJobRow.swift` `SecureField` (~L102–117); `Views/ScannedPDF/ScannedPDFView.swift` `bottomActionBar` (~L401–421); `OCR/ScannedPDF/ScannedPDFProcessor.swift` `setPassword(_:for:)` (~L113–119). Introduced by `d4969a9da` and `f18e56d18`.
- **Would confirm it:** type a password into a locked row's `SecureField` and click `Start` without pressing Return (fails as locked); focus and blur an errored locked row without editing (clears `.needsPassword` and its error text); uncheck `Save beside each original` with no folder chosen and observe `Retry Failed` still enabled while `Start` is disabled.
- **Would clear it:** uncommitted password edits reach `processor` before `Start`/`Retry Failed`, `setPassword` resets `.needsPassword` only when the password actually changes to a different non-empty value, and `Retry Failed` carries `.disabled(!hasValidDestination || !readerOffered)`.
- **Status:** `fixed` · verified and fixed by `W49.proc-s337-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s337-verify (Claude Opus 5.5) — confirmed failing-first: `testUnchangedOrEmptyPasswordKeepsThePasswordQuestion` on unpatched `setPassword` flipped `.needsPassword` to `.queued` and cleared its message for an empty and for an unchanged password. Fixed: `setPassword` writes nothing for an unchanged value and re-queues only for a new non-empty password; `ScannedPDFJobRow`'s field applies the password as typed (no Return or blur needed; the field stays while text is in it); `Retry Failed` carries `.disabled(!hasValidDestination || !readerOffered)`. VM XCUITest `ScannedPDFViewUITests.testLockedPDFPasswordAppliesAsTypedAndRetryFailedNeedsAFolder` (locked sample `-APUITestScannedPDFLockedSample`) passed in the Tart VM: Start without a password → `Password needed`; no folder → `Retry Failed` disabled; focus + leave untouched keeps the question; typing the password and clicking Start without Return finishes the run without `Password needed`.

### S-340 · Hidden `OCRView` and `ContentView` global menu/shortcut handlers leak Archival Photos chrome & settings mutations into Scanned PDFs mode, while Scanned PDFs ignores menu shortcuts including `⌘.`

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** Because `OCRView` remains mounted at `.opacity(0)` after switching to `Scanned PDFs` (`hasShownFiles == true`), its `.onReceive(.openAdvisorRequested)` and `.onReceive(.importInstitutionalComputeRequested)` handlers — which omit `isActive`, `!isInReviewMode`, and `!isReviewWindowOpen` — fire over Scanned PDFs: choosing `Processing ▸ Setup Wizard…` opens Archival Photos' `SettingsAdvisorSheet` instead of `ScannedPDFSetupWizard`, and `Import Institutional Compute Text…` opens an Archival Photos folder picker. `ContentView`'s `.onReceive(.cycleProviderRequested)` (`⌘⌥P`) likewise lacks `workspace == .archivalPhotos` and mutates Archival Photos' `selectedProvider` from Scanned PDFs mode. Meanwhile `ScannedPDFView` handles none of `.startProcessingRequested`, `.stopProcessingRequested`, `.addFilesRequested`, `.chooseOutputFolderRequested`, or `.openAdvisorRequested`, so `ProcessingCommands`'s menu-bar `⌘.` swallows `⌘.` before `ScannedPDFView`'s Cancel button `.keyboardShortcut(.cancelAction)` sees it.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/ContentView.swift` (~L300–305, L362–389); `Views/OCRView.swift` `controlPanel` (~L997–1004); `Views/ScannedPDF/ScannedPDFView.swift` `bottomActionBar` (~L409–413). Introduced by `f18e56d18` (with unguarded `OCRView` receivers from `f903bbdd1`).
- **Would confirm it:** switch to `Scanned PDFs`, invoke `Processing ▸ Setup Wizard…` (opens `SettingsAdvisorSheet`), press `⌘⌥P` (changes `selectedProvider`), and start a Scanned PDFs run then press `⌘.` (does not cancel).
- **Would clear it:** `OCRView` receivers check `isActive && !isInReviewMode && !isReviewWindowOpen`, `ContentView` guards `cycleProviderRequested` on `workspace == .archivalPhotos`, and `ScannedPDFView` handles the file/processing/setup menu notifications when `isActive`.
- **Status:** `fixed` · verified and fixed by `W49.proc-s340-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s340-verify (Claude Opus 5.5) — confirmed failing-first in the Tart VM: `ScannedPDFViewUITests.testMenuCommandsActOnScannedPDFs` on unpatched code failed at step 1 (Processing ▸ Setup Wizard… in Scanned PDFs did not open the Scanned PDFs wizard). Fixed: `OCRView` takes `inArchivalPhotos` and its Setup Wizard / Import Institutional Compute receivers stand down in Scanned PDFs (still answering from Live Capture); `ContentView`'s ⌘⌥P cycles only in Archival Photos; `ScannedPDFView` answers ⌘R, ⌘., ⌘O, ⇧⌘O and Setup Wizard… while shown, each only when its button is on screen and enabled with no sheet up. The same test passed on the patched build (Setup Wizard… opens the Scanned PDFs wizard, ⌘O adds the sample, ⌘R starts and ⌘. stops the run).

### S-341 · `ProcessorAppDelegate` ignores active `ScannedPDFProcessor` runs at quit, `ScannedPDFSpreads` does not adopt `qpdf` on `control`, and switching to Archival Photos mid-run fires sheets from a `.disabled(true)` hidden view

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** (1) `ProcessorAppDelegate.runsAllowQuit` checks only `OCRProcessor.processorsStillRunning` and `applicationWillTerminate` never cancels live `ScannedPDFProcessor` runs (`RunControl.cancelAll()` is compiled out under `#if !SWIFT_PACKAGE` in `VisionOCRKit`). Quitting mid-run returns `.terminateNow` with no alert, orphaning `visionocr-recognise`, `jbig2`, and `qpdf` child processes and leaving `.scannedpdf-*` staging folders and unencrypted `ScannedPDFSplit_NoBackup-*/split.pdf` copies behind. (2) `ScannedPDFSpreads.writeSplitCopy` runs `qpdf` via `budget.capture(process)` without adopting `process` on `control`, so synchronous termination at quit would not kill `qpdf` immediately. (3) Switching `Scanned PDFs → Archival Photos` while a run is active leaves `ScannedPDFView` mounted with `.disabled(true)`; when `digitalTextPrompt` or `spreadReview` fires, the modal sheet presents over Archival Photos from a disabled hidden view.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/ProcessorAppDelegate.swift` `applicationWillTerminate` / `runsAllowQuit` (~L56–126); `OCR/ScannedPDF/ScannedPDFProcessor.swift` `start` / `cancel` (~L126–141); `OCR/ScannedPDF/ScannedPDFSpreads.swift` `writeSplitCopy` (~L201–208); `ContentView.swift` (~L376–389). Introduced by `d4969a9da`, `0769df3eb`, `f18e56d18`.
- **Would confirm it:** start a `ScannedPDFProcessor` run on a scratch PDF and test `applicationShouldTerminate` / `applicationWillTerminate` (returns `.terminateNow` with no prompt and leaves child processes/staging dirs), and switch workspace mid-run before a digital-text/spread prompt fires.
- **Would clear it:** active `ScannedPDFProcessor` instances register for quit prompt + synchronous `cancel()` (including `qpdf` process-group termination in `ScannedPDFSpreads`), and interactive Scanned PDFs prompts switch workspace or present outside `.disabled(!pdfsActive)`.
- **Status:** `fixed` · verified and fixed by `W49.proc-s340-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s340-verify (Claude Opus 5.5) — confirmed by reading (`runsAllowQuit` consulted only `OCRProcessor.processorsStillRunning`; `RunControl.cancelAll` is compiled out under `SWIFT_PACKAGE`) and failing-first for (2): `ScannedPDFQuitTests.testBudgetedChildIsAdoptedSoCancelStopsIt` on the old `budget.capture(process)` path left the child running its full 31 s after `control.cancel()` (exit, not signal). The root cause was wider: `PDFChildBudget`'s static capture ignored `register` whenever a budget was given, so budgeted JBIG2/qpdf children were never adopted. Fixed: `PDFChildBudget.run(_:onLaunch:)` adopts after launch, new `capture(_:adoptingOn:)` used for `ScannedPDFSpreads.writeSplitCopy`'s qpdf; `ScannedPDFProcessor` keeps a weak list registry, and a quit during a run asks ("Stop and Quit"), cancels, waits up to 10 s for the run to wind down (staging and split copy removed), then quits; `applicationWillTerminate` cancels any run left; run prompts present only while Scanned PDFs is shown and a prompt asked while hidden brings the mode back (unless an Archival Photos sheet is up); a dismissal caused by leaving the mode does not answer the prompt. Unit tests `ScannedPDFQuitTests` 3/3.

### S-342 · Dead `Photographed pages` picker, Apple-Vision-only `languageCorrection` UI & checkpoint fingerprint, and 9 PDF-only controls shown in `Extract text` mode

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** Violates `CLAUDE.md` §"Progressive disclosure" rule 1 (zero chrome for unused features) and the 2026-12-14 Apple Vision directive (never foreground Apple Vision's limits/options in shared controls): (1) `"Photographed pages"` (`imageDetail`) is consulted in `SearchablePDF.swift:332,983` only when `fromImage == true` (`PDFDocument(url:) == nil`), which can never happen in Scanned PDFs mode (`ScannedPDFIntake.isPDF` rejects non-PDFs and `ScannedPDFEngine.open` throws on non-PDFs), yet both `ScannedPDFOptionsPopover` and `ScannedPDFSetupWizard` Step 3 prominently expose it. (2) `"Use spelling and context to help"` (`languageCorrection`) is used only by Apple Vision (`Recogniser.swift:486`), yet is shown unconditionally for every reader (and the `"Typescript"` preset changes only it) AND is hashed into `ScannedPDFCheckpointKey.fingerprint` (`ScannedPDFCheckpoint.swift:52,64`), so toggling this no-op deletes and invalidates an in-progress paid or managed local-model checkpoint. (3) When `outputMode == .extractText`, `ScannedPDFEngine.writeText` ignores `rebuildImages`, `useJBIG2`, `photoDetail`, `rebuildMode`, `imageDetail`, `joinHyphenated`, `preserveAnnotations`, `linkPrintedNotes`, and `linkPrintedNavigation`, yet both the Options popover and Setup Wizard Step 3 show all 9 controls and all 4 presets.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Views/ScannedPDF/ScannedPDFOptionsPopover.swift` (~L25–88); `Views/ScannedPDF/ScannedPDFSetupWizard.swift` `sizeStep` (~L232–299); `Settings/ScannedPDFSettings.swift` (~L41–42, L80); `OCR/ScannedPDF/ScannedPDFCheckpoint.swift` `fingerprint` (~L52, L64). Introduced by `fe655962b`, `0769df3eb`, `f18e56d18`.
- **Would confirm it:** (a) journal pages 1–2 of a 4-page scratch PDF with a fake `PageReader`, flip `languageCorrection = false`, and observe `ScannedPDFCheckpointStore.open` discarding the journal and re-reading pages 1–2; (b) open Options or Setup Wizard Step 3 with `outputMode == .extractText` and a non-Vision reader and verify all 9 PDF-only controls, `imageDetail`, and `languageCorrection` are rendered.
- **Would clear it:** remove `imageDetail` from Scanned PDFs UI, hide PDF-only controls/presets in `Extract text` mode, omit `languageCorrection` from non-Vision checkpoint fingerprints, and gate/omit Vision-only `languageCorrection` when a non-Vision reader is selected.
- **Status:** `fixed` · verified and fixed by `W49.proc-s342-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s342-verify (Claude Opus 5.5) — confirmed failing-first on unpatched code: `ScannedPDFOptionsScopeTests.testLanguageCorrectionDoesNotCostAModelReadersJournal` (turning the option off changed a gateway reader's checkpoint fingerprint) and `testPresetsNeverReportPhotographedPages` (Photos reported Photographed pages) failed. By reading: `imageDetail` is read only on `SearchablePDF`'s `fromImage` path, which a PDF never takes; a model reading is placed with `TextLayer.visionLines(of:reading:)` at its default correction, so only the built-in reader uses the option; `writeText` ignores the PDF-only options. Fixed: `imageDetail` removed from Scanned PDFs settings, presets and UI; `languageCorrection` shown, applied by Typescript and fingerprinted only while `readsAnyPageBuiltIn` (the main reader or a page-kind reader is `appleVision`); Extract text shows no presets and none of the PDF-only options (`writesPDF`). Tart VM XCUITest (`ScannedPDFSetupWizardUITests` 2/2, `ScannedPDFViewUITests` 3/3) passes on the patched build.

### S-343 · `ScannedPDFReaderSection.available` ignores `SettingsKey.staysOnMac` and disagrees with `ScannedPDFReaderRoute.resolve` on `.onDevice` and blank gateway URLs

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** (1) On a fresh install, Settings › General › `"Keep pages on this Mac"` (`SettingsKey.staysOnMac`) defaults to `true`, disabling off-Mac readers in `SettingsReaderPicker` and `SettingsAdvisorSheet`. `ScannedPDFReaderSection.available` never consults `staysOnMac`, offering Subscription, remote Gateway, and keyed Cloud API readers without disabling or warning; it also unconditionally shows the Subscription section even when no CLI is installed. (2) `ScannedPDFReaderSection.available` gates `.onDevice` on `DefaultsKeys.offerExperimentalRoutes` whereas `ScannedPDFReaderRoute.resolve` does not; and `available` checks `!gatewayURL.isEmpty` raw while `GatewayConfig.customFromDefaults` checks `!normalizedBaseURL(gatewayURL).isEmpty`, so a whitespace-only or path-only gateway URL appears offered in Setup and fails at run start.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Settings/ScannedPDFSettings+Readers.swift` `available` (~L46–86); `OCR/ScannedPDF/ScannedPDFReaderRoute.swift` `resolve` (~L72–91). Introduced by `fe655962b`, `d4969a9da`.
- **Would confirm it:** call `ScannedPDFReaderSection.available` with `staysOnMac = true` (default) and a whitespace `gatewayBaseURL = "   "`, and call `ScannedPDFReaderRoute.resolve(ReaderChoice.onDevice.tag)` with `offerExperimentalRoutes = false`.
- **Would clear it:** `available` and `resolve` share the same gateway/experimental/CLI availability checks and respect `SettingsKey.staysOnMac` (or document an explicit owner-approved exception).
- **Status:** `fixed` · verified and fixed by `W49.proc-s342-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s342-verify (Claude Opus 5.5) — confirmed failing-first on unpatched code: `SettingsTabsTestDriver` 6p failed 4 checks (a gateway address of `"   "`, `"/"` or `" /chat/completions "` was offered though `GatewayConfig.customFromDefaults` returns nil, and `resolve(onDevice)` succeeded with experimental readers off). Fixed: `available` tests the normalised address; the subscription and cloud groups are grayed (`selectionDisabled`, excluded from `offers`) while Settings › General › Keep pages on this Mac is on, as the Settings Reader menu does; `resolve` refuses a reader that sends pages away while it is on (the main reader and page-kind readers) and the on-device model while experimental readers are off. The subscription group stays shown without a CLI, as in the Settings Reader menu. 6p passes 11/11 on the patched build.

### S-344 · Managed local MLX model stays resident (`withInstalledStage`) in Scanned PDFs while `NewspaperPageReader` spawns an uncoordinated PP-DocLayoutV3 MLX subprocess (>10 GiB ceiling)

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** When Scanned PDFs uses a managed local MLX reader (`Qwen3.5 9B` ~9.1 GiB, `Qwen3-VL 8B` ~8.4 GiB, or `LightOnOCR-3 4B` ~7.9 GiB), `ScannedPDFReaderRoute.asRunRoute()` wraps the whole batch in `LocalModelSupervisor.serving.withInstalledStage(model)`. `ScannedPDFReaderRoute.route(...)` constructs the reader via `PageReaders.reader(...)` with default `newspaperLayout: true`, wrapping it in `NewspaperPageReader`. When any subsequent page classifies as `.newspapers`, `NewspaperPageReader` invokes `NewspaperLayout.detect` (`packages/VisionOCRKit/Sources/VisionOCRKit/NewspaperLayout.swift:138–160`), which spawns a separate Python/MLX PP-DocLayoutV3 subprocess (1.52 GiB bench peak, 3 GiB cap) holding only VisionOCRKit's own slots and never coordinating with `LocalModelSupervisor` — running both MLX processes simultaneously above the 10 GiB ceiling. On the same call site, `ScannedPDFReaderRoute` also leaves `checksReading` enabled (running an extra Vision pass over every newspaper region whose `visionCheck` is discarded), never binds `NewspaperPageReader.scanDetector`, and re-runs `PageKindClassifier.handwritingForPlacement` after `NewspaperPageReader` already classified the page.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/ScannedPDFReaderRoute.swift` `asRunRoute` (~L54–62), `route` (~L115–123), `read` (~L143–151); `OCR/PageReaders.swift` (~L20, L39–41); `OCR/NewspaperPageReader.swift` (~L85–91). Introduced by `d4969a9da` (`W52.proc-pdf-engine`).
- **Would confirm it:** run `ScannedPDFProcessor` on a 2-page scratch PDF (page 1 book, page 2 newspaper) using a managed MLX model with PP-DocLayoutV3 installed and observe `LocalModelWorker.py` staying resident while `detect-newspaper.py` spawns alongside it; or unit-test that `NewspaperLayout.detect` enters without releasing `LocalModelSupervisor`'s resident stage.
- **Would clear it:** `NewspaperLayout.detect` coordinates with `LocalModelSupervisor` (or `ScannedPDFReaderRoute` avoids concurrent MLX residency), disables unused `checksReading` in Scanned PDFs, and avoids duplicate page-kind classification.
- **Status:** `fixed` · verified and fixed by `W49.proc-s344-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s344-verify (Claude Opus 5.5) — confirmed failing-first: with the fix disabled, `NewspaperLayoutTestDriver`'s new check `Scanned PDFs: a page read yields any loaded managed model to the layout detector` failed (the reader saw no detector turn and the read-poorly flag on). Fixed: `NewspaperPageReader.detectionTurn` (task-local) runs PP-DocLayoutV3/DocLayout-YOLO inside `LocalModelSupervisor.withExternalServerTurn`, which borrows the run's own stage and unloads any resident managed model first; Scanned PDFs sets it on every read (a model kept by keep-alive or Live Capture also yields), detector cancellation follows the turn's task, a plan dropped on the way out has its scratch removed, and a supervisor stop fails the page rather than reloading the model; Scanned PDFs builds and reads with `ReadQualityDisagreement.enabled = false`, so no unused Vision comparison runs. Not changed: `scanDetector` keeps PP-DocLayoutV3 because Scanned PDFs has no collection settings to choose DocLayout-YOLO from; `handwritingForPlacement` after a reply without a kind answers the hand-placement question, which the newspaper classification does not.

### S-345 · Main-thread folder walk, quadratic `inspectLockedJobs()` PDF re-parsing, and retained `opened.pdf` across write/link in Scanned PDFs

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** (1) `ScannedPDFView` (`chooseFiles`, `handleDrop`, `resumeUnfinishedRuns`) calls `@MainActor processor.add(urls)` synchronously, running `ScannedPDFIntake.collect`'s recursive directory enumeration on the main thread (unlike `OCRView.answer`, which offloads `ProcessFilesTree.collect` to `Task.detached`). (2) `ScannedPDFView.inspectLockedJobs()` filters `toCheck = currentJobs.filter { !lockedJobIDs.contains($0.0) }` — checking only *locked* IDs, not *already-checked* IDs — so every add or single-row removal re-opens every unlocked PDF in the list via `PDFDocument(url:)` in overlapping background tasks. (3) In `ScannedPDFEngine.run`, lines 272–274 nil out `PDFDocument` for `reader == nil` *"so nothing stays resident across CompressedDocument.write / PDFNoteLinkWriter"*, but for `reader != nil` the local `opened.pdf` tuple holds PDFKit's `PDFDocument` and page caches resident across both `CompressedDocument.write` and `PDFNoteLinkWriter`.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Views/ScannedPDF/ScannedPDFView.swift` (~L536, L569, L604, L611–630); `OCR/ScannedPDF/ScannedPDFProcessor.swift` `add(_:)` (~L92–97); `OCR/ScannedPDF/ScannedPDFEngine.swift` `run` (~L269–365). Introduced by `d4969a9da` and `f18e56d18`.
- **Would confirm it:** add 20 scratch unlocked PDFs and remove 5 rows one by one while counting `PDFDocument(url:)` calls in `inspectLockedJobs()` (re-parses every remaining unlocked PDF each time); inspect `opened.pdf` lifetime in `ScannedPDFEngine.run` across `writeSearchable` / `linker`.
- **Would clear it:** `ScannedPDFIntake.collect` runs off `@MainActor`, `ScannedPDFView` tracks `checkedLockJobIDs` (pruned on remove/clear) so each job is inspected once, and `ScannedPDFEngine.run` releases `opened.pdf` as soon as `readPages` finishes.
- **Status:** `fixed` · verified and fixed by `W49.proc-s344-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s344-verify (Claude Opus 5.5) — confirmed failing-first for the retained document: with `pdf.release()` removed, `ScannedPDFEngineTests.testOpenedDocumentIsReleasedBeforeWritingAndLinking` failed (`[1]` held while linking, expected `[0]`). Fixed: `SendablePDF` is a releasable holder dropped once the pages are read (searchable PDF and extract text); `ScannedPDFProcessor.addCollecting` walks folders off the main actor and adds nothing if Clear List or the window closing overtook the walk (intake generation); `ScannedPDFLockInspection` opens each listed job once and forgets removed IDs. Tests: `ScannedPDFResourceTests` (off-main walk, overtaken walk, lock inspection once).

### S-346 · `ScannedPDFSpreads.writeSplitCopy` uses exact float `==` on `mediaBox`/`cropBox` read-back and mangles `\n` in `qpdf` `@argfile`

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** (1) After `qpdf` splices unsplit pages alongside split halves, `writeSplitCopy` verifies each unsplit page with exact `CGRect` equality (`new.bounds(for: .mediaBox) == old.bounds(for: .mediaBox)` and `cropBox`). As established by `ReOCRPreservationCheck.sameRect` (`W49.storage-pilot`: 15 of 55 real archive PDFs), Quartz parses identical fractional PDF coordinates differently by ~1 ULP depending on array delimiter spacing (`636.05]` vs `636.05 ]`), which `qpdf` normalizes — causing valid real-world PDFs with fractional boxes to fail read-back with `"page N did not carry over as it was"` and abort. (2) Line 195 joins `@argfile` arguments with `.replacingOccurrences(of: "\n", with: " ")`, silently mangling any password or path containing a newline instead of using `--password-file=` (as `JBIG2.swift` does).
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/ScannedPDFSpreads.swift` `writeSplitCopy` (~L194–196, L241–247). Introduced by `0769df3eb` (`W52.proc-pdf-spreads-and-resume`).
- **Would confirm it:** unit test `ScannedPDFSpreads.writeSplitCopy` on a scratch 2-page PDF whose unsplit page 1 has `/MediaBox [0 0 636.05 792]` (matching the `W49.storage-pilot` fixture) and page 2 is a 2-up spread; confirmed if it throws `Failure.check("page 1 did not carry over as it was")`.
- **Would clear it:** `writeSplitCopy` compares `mediaBox` and `cropBox` with `ReOCRPreservationCheck.sameRect` (or equivalent `1e-9` relative tolerance) and passes passwords via `--password-file=` without newline substitution.
- **Status:** `fixed` · verified and fixed by `W49.proc-s346-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s346-verify (Claude Opus 5.5) — confirmed failing-first: `ScannedPDFSpreadsResumeTests.testSplitCopyKeepsAFractionalBoxAndANewlinePassword` on unpatched `writeSplitCopy` threw `page 1 did not carry over as it was` for an unsplit page boxed `[0 0.00900 420 636.05]` (Quartz 636.041 after qpdf's `636.05 ]` against 636.0409999999999), and a password with a newline failed as `invalid password`. Fixed: unsplit boxes compared with `ReOCRPreservationCheck.sameRect`; the password goes to qpdf in a private 0600 `--password-file` (no argument file). qpdf reads only that file's first line, so a password holding a line break (which the single-line field cannot take) is refused by name before any work rather than cut short.

### S-347 · `ScannedPDFProcessor.prepare` calls `CompressedDocument.hasEmbeddedText` instead of `Flattener.hasDigitalText`, prompting on every previously-OCR'd scan

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** `warnDigitalText` defaults to `true`. Standalone Vision OCR (`Model.swift:738`) calls `Flattener.hasDigitalText` (C17), which samples 4 pages and returns `true` only when a majority carry substantial text without a full-page scanned raster — deliberately ignoring previously-OCR'd scans (Internet Archive ABBYY books, Acrobat scans) and JSTOR scans with a single born-digital cover page. `ScannedPDFProcessor.prepare` instead calls `CompressedDocument.hasEmbeddedText` → `Flattener.hasEmbeddedText`, which returns `true` if *any* page has *any* non-whitespace text, triggering the modal `"This PDF already has selectable text"` prompt on every previously-OCR'd archive scan.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/ScannedPDFProcessor.swift` `prepare` (~L259–283, L262); `packages/VisionOCRKit/Sources/VisionOCRKit/CompressedDocument.swift` `hasEmbeddedText` (~L82–84); compare `Flattener.swift` `hasDigitalText` (~L988–1017). Introduced by `d4969a9da` (`W52.proc-pdf-engine`).
- **Would confirm it:** run `ScannedPDFProcessor` with `warnDigitalText = true` and a recording `digitalTextPrompt` on a scratch previously-OCR'd scanned PDF (or 4-page scan with 1 born-digital cover page); confirmed if `digitalTextPrompt` fires when `Flattener.hasDigitalText` is `false`.
- **Would clear it:** `CompressedDocument` exposes `Flattener.hasDigitalText` and `ScannedPDFProcessor.prepare` calls it, prompting only on born-digital PDFs.
- **Status:** `fixed` · verified and fixed by `W49.proc-s346-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s346-verify (Claude Opus 5.5) — confirmed failing-first: `ScannedPDFEngineTests.testDigitalTextPromptAsksOnlyOfBornDigitalFiles` on unpatched `prepare` prompted for a previously OCR'd scan and a scan with one born-digital page (`[1, 2, 3]`, expected `[3]`). Fixed: `CompressedDocument.hasDigitalText` exposes `Flattener.hasDigitalText` (C17) and `prepare` asks it; `testProcessorDigitalTextPromptProceedSkipAndRemember` now uses fully born-digital files.

### S-348 · `ScannedPDFEngine.writeText` leaks temp `split.pdf` path and re-OCRs born-digital pages on built-in route; all-handwritten `PageReader` PDFs show false empty-document warning

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** (1) In `writeText`, when `outputMode == .extractText`, `splitFacingSpreads == true` (with approved splits), and `reader == nil` (built-in Vision), line 671 calls `CompressedDocument.extractText(from: input.url, ...)` where `input.url` is `.../ScannedPDFSplit_NoBackup-<UUID>/split.pdf`, leaking the ephemeral temp path into exported `.txt` page headers and `.json`/`.jsonl` `"source.path"` fields (whereas `reader != nil` at line 713 passes `request.source`). (2) On `reader == nil`, `Recogniser.extract` rasterizes and re-OCRs born-digital pages, whereas `reader != nil` exports their exact `PDFPage.string`; and on `reader != nil` lines 703–704 read unrotated `bounds(for: .cropBox)` instead of swapping width/height for 90°/270° rotated pages. (3) In `writeSearchable`, when every page read by a `PageReader` is handwritten or unplaceable, `placed` is empty and all text goes into `textPages`; `SearchablePDF.swift:800` inspects only `byPage` and fills `result.message` with `"no text was found on any of its N pages..."`, which line 557 surfaces verbatim as `outcome.message`.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/ScannedPDFEngine.swift` `writeSearchable` (~L500–558) and `writeText` (~L666–717). Introduced by `d4969a9da` and `0769df3eb`.
- **Would confirm it:** (a) run `ScannedPDFEngine.run` with `extractText` + `.json` + `splitFacingSpreads = true` + `reader = nil` on a scratch 2-up PDF and inspect `"source.path"` for `split.pdf`; (b) run `writeSearchable` with a fake `PageReader` returning `handwritten: true` on all pages and inspect `outcome.message`.
- **Would clear it:** `writeText` reports `request.source` on both routes, handles born-digital pages and rotated crop boxes consistently, and `writeSearchable` suppresses `emptyDocumentNote` when `textPages` carries the readings.
- **Status:** `fixed` · verified and fixed by `W49.proc-s346-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s346-verify (Claude Opus 5.5) — confirmed failing-first, all three parts: built-in extract text from a split copy wrote the `ScannedPDFSplit_NoBackup-…/split.pdf` path into every page's `source.path` (`testBuiltInExtractTextFromASplitCopyNamesTheSource`); the built-in route read a born-digital page again (4 observations, expected its own text) and a quarter-turned born-digital page reported 360×288 for a page shown 288×360 (`testExtractTextKeepsBornDigitalTextAndTurnedSizes`); an all-handwritten run whose readings do not align said `no text was found on any of its 2 pages` (`testAllHandwrittenReadingsDoNotReportAnEmptyDocument`; aligned handwriting did not trigger it). Fixed: `CompressedDocument.extractText` / `Recogniser.extract` take `sourcePath` and `digitalPages` (defaults leave Vision OCR unchanged) and the engine passes `request.source` and the reader route's passthrough set; reader-route born-digital sizes swap for a quarter turn; `SearchablePDF`'s empty-document note counts a page with a text page as having text (cross-family review: not by dropping it from the set, which would flag a blank verso beside a handwritten page).

### S-349 · Multi-page PDF “Keep Whole” spread decision is not persisted, causing re-prompts or silent page-result misalignment on resume

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** In `performMultiPagePDFReOCR`, when Split Facing Pages is enabled and the user chooses **Keep Whole** for every candidate spread, `PDFToImageConverter.renderAllPages` returns a `PDFSpreadSplitPlan` whose pages all have `facingPage == nil`, so `splitPlan.hasSplits == false`. Line 457 (`if let splitPlan = renderedPages.splitPlan, splitPlan.hasSplits`) therefore skips persisting `splitPlan` into `activePendingMixedPDF.pdfSpreadPlans[key]` and `catalogueRun.pdfSpreadPlans`. OCR then saves per-page results against the unsplit page indices. On resume, `savedPlan` is `nil`: interactive resume (`reviewSpread != nil`) re-asks every Keep Whole spread and (if Split is chosen on resume) misses line 459's mismatch guard and maps saved results onto the wrong half-pages; non-interactive resume (`reviewSpread == nil`) leaves `approvedSplitPages = nil`, telling `renderAllPages` (line 141) to auto-split every detected spread and silently misalign every saved page result.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/OCRProcessor+OCR.swift` `performMultiPagePDFReOCR` (~L388–423, L457–489); `ArchiveProcessor/ProcessorCore/Sources/ProcessorCore/FacingSpread+PDF.swift` `hasSplits` (~L159–161). Introduced by `768191651` (`W49.proc-s308-verify`).
- **Would confirm it:** in `MultiPageReOCRTestDriver` or a unit test, start a 2-up PDF run with `facingSpreadOrder: .leftToRight`, return `.keepWhole` for every spread, interrupt after page 0 saves to `PendingMixedPDF.pageResults`, and resume with `reviewSpread: nil` (or returning `.split`) — confirmed if `reviewSpread` is re-invoked or `pageImages.count` expands and misaligns page 0's saved result.
- **Would clear it:** an all-Keep-Whole `PDFSpreadSplitPlan` is persisted whenever `effectiveSpreadOrder != nil` and reloaded on resume without re-asking or auto-splitting.
- **Status:** `fixed` · verified and fixed by `W49.proc-s349-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s349-verify (Claude Opus 5.5) — confirmed failing-first: `MultiPageReOCRTestDriver`'s new S-349 checks on unpatched `performMultiPagePDFReOCR` found no plan saved after a journalled Keep Whole run, an unattended resume (page 1 saved, page 2 unread) splitting the spread behind the saved page (6 output pages, 2 reads) and an interactive resume asking again. Fixed: every rendered plan is checked against the saved one and kept in the resume record, an all-Keep-Whole plan included; only a plan that splits goes into `catalogueRun.pdfSpreadPlans` (a whole page maps to its source page there without one, and a plan there would force preservation intake). After the fix both resumes keep the plan (no question, one read, 4 output pages, the saved page in place).

### S-350 · `PDFToImageConverter.detectPDFSpreads` retains every spread's full-resolution `CGImage` in memory without per-page `autoreleasepool`

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** `detectPDFSpreads` renders every page of `pdfURL` at up to `ImageEncoding.maxOCRDimension` (2048 px; ~11–16 MB uncompressed RGBA per 2-up spread) with no per-page `autoreleasepool`, and appends every detected spread's full-resolution `CGImage` to the returned array. `performMultiPagePDFReOCR` retains the whole `candidates` array across the sequential interactive `reviewSpread` loop, then re-renders every page in `renderAllPages` (also without per-page `autoreleasepool`). On a 300-spread book PDF this retains ~3.5–4.8 GB of bitmaps simultaneously (and can exceed 10 GB on large scanned books or beside a local model), contrasting with `ScannedPDFSpreads.detect`, which retains only `(sourcePageIndex, crop)` and renders each preview lazily inside `autoreleasepool`.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/PDFToImageConverter.swift` `detectPDFSpreads` (~L73–92) and `renderAllPages` (~L132–175); `OCR/OCRProcessor+OCR.swift` `performMultiPagePDFReOCR` (~L395–416). Introduced by `768191651` (`W49.proc-s308-verify`).
- **Would confirm it:** call `detectPDFSpreads` on a multi-page scratch 2-up PDF and observe every spread's full-resolution `CGImage` returned and held simultaneously across `reviewSpread` (and no `autoreleasepool` per page).
- **Would clear it:** `detectPDFSpreads` returns lightweight `(sourcePageIndex, crop)` inside per-page `autoreleasepool` and renders each proposal's preview image one at a time on demand (and `renderAllPages` wraps each page iteration in `autoreleasepool`).
- **Status:** `fixed` · verified and fixed by `W49.proc-s349-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s349-verify (Claude Opus 5.5) — confirmed by reading: `detectPDFSpreads` returned every spread's full-resolution `CGImage`, held across the whole review loop, with no per-page autorelease pool, and `renderAllPages` had none either (a memory lifetime, not a unit-test failure). Fixed: `detectPDFSpreads` returns `(sourcePageIndex, crop)` only, each page's render inside an autorelease pool; each proposal draws its preview on demand with `PDFToImageConverter.renderPage(at:of:)` on a worker; `renderAllPages` releases each page's render and halves before the next. `PDFSpreadPreSplitTests` asserts the on-demand preview matches detection's render.

### S-351 · `ReaderLanguageSettings` drops the language prompt hint on Process Files retries, run records, Live Capture, and Scanned PDFs

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** (1) In `OCRProcessor.startProcessing`, `activeRunConfig = runConfig` (line 4039) and `frozen.run = recordedConfig.forRecord; activeResolvedSettings = frozen` (lines 4049–4053) are snapshotted *before* lines 4054–4061 inject `ReaderLanguageSettings.effectiveCustomPrompt` into `segmentationContext.customPrompt` and `runConfig.customOCRPrompt`. Because `SessionProcessingConfig` is a value struct, `activeRunConfig.customOCRPrompt` and `activeResolvedSettings?.run?.customOCRPrompt` never receive the language hint, so `retryOne` / `fallbackUnreadPagesOnThisMac` and the collection run record drop it. (2) Live Capture snapshots `ResolvedRunConfig.fromDefaults` (`ResolvedRunConfig.swift:162`), which reads only `DefaultsKeys.customOCRPrompt` and never calls `ReaderLanguageSettings.effectiveCustomPrompt` with `DefaultsKeys.readerLanguages`. (3) `ScannedPDFReaderRoute.read` (`ScannedPDFReaderRoute.swift:139`) passes `PageReaderInput(imageURL: url)` with `customPrompt: nil` and never consults `DefaultsKeys.readerLanguages`.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/OCRProcessor+Pipeline.swift` `startProcessing` (~L4039–4061); `Settings/ResolvedRunConfig.swift` `fromDefaults` (~L162); `Capture/LiveCaptureProcessor.swift` (~L1282); `OCR/ScannedPDF/ScannedPDFReaderRoute.swift` `read` (~L139). Introduced by `6b233fcaa` (`W49.proc-s313-verify`) and `d4969a9da` (`W52.proc-pdf-engine`).
- **Would confirm it:** set `DefaultsKeys.readerLanguages = ["ja"]` with a prompt-based reader and inspect `activeRunConfig?.customOCRPrompt`, `activeResolvedSettings?.run?.customOCRPrompt`, `SessionProcessingConfig.fromDefaults().customOCRPrompt` (Live Capture), and `PageReaderInput.customPrompt` in `ScannedPDFReaderRoute.read`; confirmed if all are empty/`nil`.
- **Would clear it:** `activeRunConfig` and `frozen.run` carry the language hint (while keeping `activePostCorrection` gated on the user's raw custom prompt), and Live Capture and `ScannedPDFReaderRoute` apply `ReaderLanguageSettings.effectiveCustomPrompt`.
- **Status:** `fixed` · verified and fixed by `W49.proc-s351-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s351-verify (Claude Opus 5.5) — confirmed failing-first (empty retry and run-record prompts in `VisionPhotoRetryContract`, no hint in Live Capture's `fromDefaults` in `ProcessFilesTagWarningTestDriver`; Scanned PDFs by reading). Fixed: hint joined before the run config is kept, Live Capture and `ScannedPDFReaderRoute` apply it, `ReaderLanguageSettings.runLanguages` falls back to the reader setting when no layer answers.

### S-352 · `containerLabelStageWarning` is not reset in `clearOutputWarnings()`, leaking across runs after a cancellation

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** `containerLabelStageWarning` is cleared only inside `prepareLocalContainerLabels` (after the early `guard` on lines 13–22) and in `completeRun`'s `defer` (line 515), never in `clearOutputWarnings()` (unlike `facingSpreadSkipNotice`). If Run 1 (local model + collection segmentation) fails container-label pre-reading and is cancelled before `completeRun`, then Run 2 (on a cloud provider, batch mode, or with collection segmentation off) returns early at `prepareLocalContainerLabels` line 13 and `completeRun` appends Run 1's `⚠️` warning to Run 2's status message.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/OCRProcessor+Containers.swift` `prepareLocalContainerLabels` (~L13–25); `OCR/OCRProcessor+Tagging.swift` `clearOutputWarnings` (~L221–236); `OCR/OCRProcessor+PostOCRFinalizer.swift` `completeRun` (~L512–515, L556–557). Introduced by `8d81dcf5e` (`W49.proc-s302-verify`).
- **Would confirm it:** set `containerLabelStageWarning`, cancel before `completeRun`, then run a clean non-collection or cloud run through `completeRun`; confirmed if the stale warning appears in Run 2's `statusMessage`.
- **Would clear it:** `clearOutputWarnings()` resets `containerLabelStageWarning = nil` at the start of every run.
- **Status:** `fixed` · verified and fixed by `W49.proc-s351-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s351-verify (Claude Opus 5.5) — confirmed failing-first in `ProcessFilesTagWarningTestDriver`; fixed: `clearOutputWarnings()` resets `containerLabelStageWarning`.

### S-353 · `DefaultsKeys.boxFolderAllTurns` in `SettingsProcessingTab` is missing from `SettingsTabOwnership.owners`, breaking `scripts/test-settings-tabs.sh`

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** Commit `49e359508` added `@AppStorage(DefaultsKeys.boxFolderAllTurns) private var boxFolderAllTurns = true` and `Toggle(isOn: $boxFolderAllTurns)` to `SettingsProcessingTab.swift` (lines 26, 201), but did not add `DefaultsKeys.boxFolderAllTurns` to `SettingsTabOwnership.owners` under `.processing` (`SettingsTabs.swift:51–59`). `ArchiveProcessor/scripts/test-settings-tabs.sh` (lines 78–90) checks every `@AppStorage` write in every Settings tab against `SettingsTabOwnership.owners` and fails with `Views/Settings/SettingsProcessingTab.swift: writes boxFolderAllTurns (owned by no tab)`.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Views/Settings/SettingsProcessingTab.swift` (~L26, L201); `Settings/SettingsTabs.swift` `SettingsTabOwnership.owners` (~L51–59); `ArchiveProcessor/scripts/test-settings-tabs.sh` (~L78–90). Introduced by `49e359508` (`W46.p23-box-folder-turned-photos`).
- **Would confirm it:** run `ArchiveProcessor/scripts/test-settings-tabs.sh` on a Debug build of `4fe0a3660` and observe `FAIL source: a tab writes a setting it does not own` naming `boxFolderAllTurns`.
- **Would clear it:** add `DefaultsKeys.boxFolderAllTurns` to `.processing` in `SettingsTabOwnership.owners` and verify `test-settings-tabs.sh` passes.
- **Status:** `fixed` · verified and fixed by `W49.proc-s353-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s353-verify (Claude Opus 5.5) — confirmed failing-first: on unpatched code `scripts/test-settings-tabs.sh` failed its source check naming `boxFolderAllTurns` (owned by no tab). Fixed by adding the key to `.processing` in `SettingsTabOwnership.owners`; the script then passes.

### S-354 · Subscription OCR time estimates and footer copy still assume 2 concurrent CLI calls after S-334 enforced `concurrencyCap = 1`

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** `SettingsSolver.hours` divides every `.net`/`.plan` route's `secondsPerUnit` by 3 (3 concurrent API requests), and `SetupProcessEstimate.hours` multiplies `readSeconds` by `1.5` for `.subscription` (yielding `per_unit_s * pages / 2`, assuming 2 concurrent CLI calls) and divides `metadataSeconds` by `2`. Before S-334 (`346eff0fb`), `LocalAgentClient` ran 2 concurrent CLI calls regardless of `concurrencyCap`; after S-334, `LocalAgentClient.invoke` and `OCRProcessor.schedulingWorkerCount` enforce `LocalAgentConfig.effectiveConcurrencyCap`, which defaults to `1` with no `DefaultsKeys` or UI control to set `2`. Subscription reading time in the Setup Wizard is therefore underestimated by 2× (letting over-budget plans pass the hours limit), and `SettingsEstimateFooter.swift:210` still prints `"at most two pages at a time"`.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Settings/SetupProcessEstimate.swift` `hours` (~L76–85); `Views/Settings/SettingsEstimateFooter.swift` `headline` (~L210); `Models/LocalAgentConfig.swift` (~L36, L73–79); `OCR/LocalAgentClient.swift` (~L236–239). Introduced by `346eff0fb` (`W49.proc-s321-verify`), compounded by `7db2a76f4` (`W46.p24-wizard-estimate-receipts`).
- **Would confirm it:** compute `SetupProcessEstimate.hours` for a subscription route (e.g. `gemini4-hydrogen-app` at `11.47 s/page`) and compare against sequential `concurrencyCap = 1` reading time; also read `SettingsEstimateFooter.headline` for `useLocalAgent = true`.
- **Would clear it:** `SetupProcessEstimate.hours` and `SettingsEstimateFooter` copy match the live `effectiveConcurrencyCap` (concurrency 1 unless/until an explicit setting enables 2).
- **Status:** `fixed` · verified and fixed by `W49.proc-s354-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s354-verify (Claude Opus 5.5) — confirmed failing-first: a new `SettingsSheetTestDriver` check estimated 1.59 h of subscription reading for 1,000 pages at 11.47 s/page against 3.19 h sequential. Fixed: `SetupProcessEstimate.hours` divides by `LocalAgentConfig.defaultConcurrencyCap` (1); the footer says "one page at a time" and the Advanced workers row "1, set by the CLI cap". The check then passes.

### S-355 · `LocalAgentDiscovery.directoryCache` is non-observable on Finder launch, and `OCRRetrySheet` async scan overwrites an explicit “Original reader” pick

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** (1) `LocalAgentDiscovery.directoryCache` is a plain `NSLock` box with no `@Published` state or notification. On a Finder launch (minimal `PATH`), `ProcessorAppDelegate` kicks off `LocalAgentDiscovery.shared.scan()` asynchronously (up to 4 s login shell). If a CLI lives only on the user's login-shell `PATH`, views that mount before `scan()` completes (`ContentView`'s `.task(id: claudeBinary)`, `SettingsSubscriptionsTab`, `SettingsEstimateFooter`, `OCRView`) evaluate `resolveBinaryPath == nil` and never re-render when `scan()` finishes — leaving `ClaudeCLIUsage` `.unknown` and `SettingsSubscriptionsTab` stuck on `"not installed"` with `"Detect & Verify"` hidden. (2) In `OCRRetrySheet`, `"Original reader · ..."` uses `.tag(nil as String?)`. When `.task` calls `refreshBackends()` after `scan()` finishes, `if selectedID == nil` (`OCRView+OCRRetrySheet.swift:145`) cannot distinguish "uninitialized" from "user explicitly picked Original reader" and overwrites the user's choice with `OCRRetryBackend.defaultChoice`.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/LocalAgentDiscovery.swift` `DirectoryCache` / `scan` (~L12–48); `Views/Settings/SettingsSubscriptionsTab.swift` (~L16–18, L57–62); `Views/Settings/SettingsEstimateFooter.swift` (~L49–51, L208); `ContentView.swift` (~L44–47, L227–229); `Views/OCRView.swift` (~L151–153); `Views/OCRView+OCRRetrySheet.swift` `refreshBackends` (~L78–79, L132–150). Introduced by `1ced5f59b` and `fa4f3c077`.
- **Would confirm it:** (a) test `SettingsSubscriptionsTab` / `ContentView` with a delayed login-shell `scan()` where the CLI sits only in the login-shell dir and observe stale `"not installed"` after `scan()` finishes; (b) select `"Original reader"` (`nil`) in `OCRRetrySheet` while `scan()` is in flight and observe `selectedID` overwritten when `refreshBackends()` runs.
- **Would clear it:** `LocalAgentDiscovery` notifies SwiftUI consumers when `scan()` updates `directoryCache` (or views await `scan()`), and `OCRRetrySheet` tracks initial default selection separately from a `nil` user pick.
- **Status:** `fixed` · fixed by `W49.proc-s355-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s355-verify (Claude Opus 5.5, independent of Gemini Neon) — confirmed on unpatched `380701408`: (1) `LocalAgentTestDriver` set the cached CLI search directories and no observer was told (`S-355: a changed CLI search path notifies the views` FAIL); (2) `OCRRetrySelectionTests.testARefreshKeepsAnExplicitOriginalReaderPick` failed with the sheet's own fill-if-nil logic extracted unchanged into `OCRRetrySelection`. Fixed: `LocalAgentDiscovery.setCachedDirectories` (and `scan()`) bump a `@MainActor` `LocalAgentDiscovery.Observer.generation` when the directories change; `ContentView`, `OCRView`, `SettingsSubscriptionsTab` and `SettingsEstimateFooter` observe it (the last two also re-read `segmentationRoutes`); `OCRRetrySelection` records a user pick, so a refreshed default never replaces an explicit Original reader. Both checks PASS after the fix.

### S-356 · `LocalAgentWindowTransport.send` omitted `searchDirectories`, leaving Claude segmentation without login-shell `PATH` on Finder launch

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** Commit `fa4f3c077` (S-318) updated `CodexWindowTransport` and `ClaudeCLIUsage` to pass `scan.directories` into `LocalAgentClient.runAsync`, but missed `LocalAgentWindowTransport.send(_:)` (`WindowTransports.swift:277–279`) and left `runAsync`/`runProcess` defaulting `searchDirectories` to `[]` instead of `LocalAgentDiscovery.currentSearchDirectories()`. On a Finder launch where `claude` is a shim in `~/.local/bin` or `~/.npm-global/bin` invoking `#!/usr/bin/env node` with `node` installed under a login-shell version-manager directory (nvm/fnm/volta/mise), OCR, billing, and Codex segmentation all succeed while Claude document-break segmentation fails to find `node`.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Segmentation/WindowTransports.swift` `LocalAgentWindowTransport.send` (~L277–279); `OCR/LocalAgentClient.swift` `runAsync` / `runProcess` (~L780, L808). Introduced by `fa4f3c077` (`W49.proc-s318-verify`).
- **Would confirm it:** run `LocalAgentWindowTransport.send` with Finder `PATH` and a fake `claude` shim whose `#!/usr/bin/env` runtime lives only in a login-shell directory populated by `LocalAgentDiscovery.shared.scan()`; confirmed if the shim fails with command not found.
- **Would clear it:** `LocalAgentWindowTransport.send` passes `searchDirectories: await LocalAgentDiscovery.shared.scan().directories` (and `runAsync`/`runProcess` default to `LocalAgentDiscovery.currentSearchDirectories()` when `preserveEnvironment == false`).
- **Status:** `fixed` · fixed by `W49.proc-s355-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s355-verify (Claude Opus 5.5, independent of Gemini Neon) — confirmed on unpatched `380701408`: a `#!/usr/bin/env fixture-node` shim run through `LocalAgentClient.runAsync` with no explicit directories and a Finder-style `PATH=/usr/bin:/bin` could not find a runtime known only to the cached login-shell scan (`S-356` check FAIL). Fixed: `runAsync`/`runProcess` default `searchDirectories` to `nil` ⇒ `LocalAgentDiscovery.currentSearchDirectories()` (the `preserveEnvironment` path is unchanged), and `LocalAgentWindowTransport.send` passes `await LocalAgentDiscovery.shared.scan().directories` before admitting the paid attempt. Check PASS after the fix.

### S-357 · `LocalAgentClient.textCompletion` swallows `agy` scratch-directory creation failure (`try?`) and falls back to shared `temporaryDirectory`

- **Raised:** 2026-12-18 · W49.proc-arch-review · Gemini Neon (High) at `4fe0a3660`.
- **Suspected behaviour:** Unlike `LocalAgentClient.ocr()` (lines 84–91, throws) and `probe()` (lines 176–187, returns `.failed`), `textCompletion(prompt:maxTokens:)` wraps `FileManager.default.createDirectory(at: dir, ...)` in `if (try? ...) != nil` and falls back to `currentDirectory: isolatedScratch ?? Self.claudeWorkingDirectory` (`FileManager.default.temporaryDirectory`) when creating the isolated `agy` scratch directory fails — silently weakening S-335's cwd isolation instead of failing closed.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/LocalAgentClient.swift` `textCompletion` (~L141–156). Introduced by `fa4f3c077` (`W49.proc-s318-verify`).
- **Would confirm it:** inspect lines 145–156 or fail directory creation for `config.tool == .gemini` and observe `agy` launched with `currentDirectory == FileManager.default.temporaryDirectory`.
- **Would clear it:** `textCompletion` throws `OCRError.networkError(...)` when creating the isolated `agy` scratch directory fails, matching `ocr()` and `probe()`.
- **Status:** `fixed` · fixed by `W49.proc-s355-verify` (2026-12-18).
- **History:**
  - 2026-12-18 W49.proc-arch-review — raised.
  - 2026-12-18 W49.proc-s355-verify (Claude Opus 5.5, independent of Gemini Neon) — confirmed on unpatched `380701408`: with the `agy` scratch root pointed at a plain file (`LocalAgentClient.testScratchRootOverride`), `textCompletion` for `.gemini` still launched the fake `agy` (its marker file appeared) in the shared temp directory (`S-357` check FAIL). Fixed: `textCompletion` throws `OCRError.networkError` when the isolated directory cannot be made, as `ocr()` and `probe()` already did. Check PASS after the fix.

### S-358 · `Recogniser.recogniseDocument` journals cancelled, partially-read pages to the crash-resume checkpoint

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** `Recogniser.recogniseInBands` (`Recogniser.swift:3116`) and `Recogniser.recognisePage(at:...)` (`Recogniser.swift:1044–1064`) intentionally do not throw on cancellation: when `isCancelled()` becomes `true` mid-page, they abort remaining bands, finer-resolution pass, grey-render pass, gutter splits, and `fittedToGutters`, returning partial observations so the caller's check between pages can throw. However, both in-process loops in `Recogniser.recogniseDocument` (`Recogniser.swift:248–258` rebuild arm and `L286–290` no-rebuild arm) invoke `onPageRecognised(page, read)` immediately after `recognisePage` returns without checking `if isCancelled() { throw Failure.cancelled }` first, and `ScannedPDFEngine.writeSearchable` (`L599–610`) never checks `control.isCancelled` inside `onPageRecognised`. Cancelling or quitting mid-page on an in-process built-in searchable-PDF run (single-file, no-rebuild, concurrency-1, or helper-fallback) writes the truncated partial reading into `ScannedPDFCheckpoints_NoBackup/<digest>/page-<N>.json`. On resume, `recogniseDocument` skips re-reading page N (`known[N]`) and publishes `.succeeded` with page N permanently missing text from the skipped passes.
- **Where:** `packages/VisionOCRKit/Sources/VisionOCRKit/Recogniser.swift` `recogniseDocument` (~L248–258, L286–290), `recognisePage` (~L1044–1064), `recogniseInBands` (~L3116); `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/ScannedPDFEngine.swift` `writeSearchable` (~L599–610). Introduced by `380701408` (`W52.proc-pdf-resume-helper`).
- **Would confirm it:** trigger `isCancelled() == true` during an in-process `Recogniser.recogniseDocument` page read (before `recognisePage` returns) and assert that `onPageRecognised` is NOT invoked for the cancelled page and no `page-<N>.json` is written to the checkpoint store.
- **Would clear it:** check `if isCancelled() { throw Failure.cancelled }` immediately after `recognisePage` / `fittedToGutters` before storing into `byPage` and calling `onPageRecognised` on both in-process loops, and guard `onPageRecognised` in `ScannedPDFEngine.writeSearchable` with `!control.isCancelled`.
- **Status:** `fixed` · verified and fixed by `W49.proc-s358-verify` (2026-12-19).
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised.
  - 2026-12-19 W49.proc-s358-verify (Codex gpt-6.2-sol) — confirmed failing-first at `2ac4d7846`: the scratch fixture in VisionOCRKit’s cancellation section recorded page 1 in both in-process arms after a mid-page stop. Both arms now check cancellation before invoking the callback, and the engine’s journal callback checks the run’s control.

### S-359 · `ScannedPDFEngine.readBuiltInPage` silently converts thrown Vision errors into blank pages, journals them as finished, and publishes `.succeeded`

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** In `TextLayer.visionLines` (`TextLayer.swift:67–69`), returning `nil` is reachable only when `Recogniser.recognisePage(...)` throws an error (swallowed by `try?`; a genuinely blank page returns `[]` and yields a non-nil empty `Lines`). Commit `ca38f7669` changed `ScannedPDFEngine.readBuiltInPage` (`ScannedPDFEngine.swift:993–995`) from returning `ScannedPDFPageReading(text: nil, failure: "Apple Vision could not read this page.")` to returning `ScannedPDFPageReading(text: "", handwritten: false, visionLines: TextLayer.lines([]))` with `failure: nil`. On built-in Extract text runs with checkpoints enabled (`ScannedPDFEngine.swift:260–263`) and on per-page-kind runs when a page routes to Apple Vision (`ScannedPDFProcessor.swift:384–385`), any Vision error on page N is silently treated as a blank page, saved into the checkpoint journal (`ScannedPDFEngine.swift:733–742`), and published as `.succeeded` with page N blank (and zero warning on multi-page PDFs where other pages have text).
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/ScannedPDFEngine.swift` `readBuiltInPage` (~L983–998); `packages/VisionOCRKit/Sources/VisionOCRKit/TextLayer.swift` `visionLines` (~L52–79). Introduced by `ca38f7669` (`W52.proc-pdf-resume-builtin`).
- **Would confirm it:** force `TextLayer.visionLines` to return `nil` (a thrown Vision recognition failure, distinct from `Lines([])`) and run `readBuiltInPage` / `ScannedPDFEngine.readPages`; confirmed if `readBuiltInPage` returns `failure == nil` and `readPages` journals and publishes an empty page instead of failing the file.
- **Would clear it:** `readBuiltInPage` returns a `ScannedPDFPageReading(text: nil, failure: ...)` (or throws) when `TextLayer.visionLines` returns `nil`, while still treating non-nil empty `Lines([])` as a legitimately blank page.
- **Status:** `fixed` · verified and fixed by `W49.proc-s358-verify` (2026-12-19).
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised.
  - 2026-12-19 W49.proc-s358-verify (Codex gpt-6.2-sol) — confirmed failing-first at `2ac4d7846`: a scratch Extract text run whose second page returned nil from the Vision seam published JSON as succeeded. The engine now reports page 2 as failed, with no export. The test checks that a successfully blank first page stays in the journal and that retry reads only page 2.

### S-360 · `TextLayer.visionLines` runs inside `ScannedPDFEngine.blocking` without `control.isCancelled` on per-page-kind built-in reads and page-reader alignment

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** `ScannedPDFEngine.blocking` dispatches onto `DispatchQueue.global(qos: .userInitiated)`, outside Swift structured concurrency, so `Task.isCancelled` inside the closure is always `false`. Commit `ca38f7669` added `control` to `readBuiltInPage` and `isCancelled` to `TextLayer.visionLines` and wired `ScannedPDFEngine.swift:262`, but missed two live call sites: (1) `ScannedPDFProcessor.readWithStage` (`L385`) calls `readBuiltInPage(image, languageCorrection: languageCorrection)` without passing `control`; (2) `ScannedPDFEngine.readPages` (`L721`) calls `TextLayer.visionLines(of: image, reading: text)` without `isCancelled: { control.isCancelled }` (and does not re-check `control.isCancelled || Task.isCancelled` before journaling `saved` at `L733–738`). Cancelling or quitting (`stopAllForQuit`, 10 s timeout) during multi-band Vision recognition or alignment cannot interrupt Vision mid-page, stalling Cancel and risking termination before staging/split cleanup finishes (and once wired, `readPages` must also refuse to journal a cancelled alignment pass).
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/ScannedPDFProcessor.swift` `routingPageReader` / `readWithStage` (~L306, L340–399, specifically L385); `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/ScannedPDFEngine.swift` `readPages` (~L719–742, specifically L721). Introduced by `b59708ee8` and `ca38f7669`.
- **Would confirm it:** trigger `control.cancel()` while `readWithStage` (built-in branch) or `readPages` alignment calls `TextLayer.visionLines` inside `blocking`, and observe that `isCancelled()` stays `false` throughout the call (and that partial alignment would be journaled if not checked before `checkpoint.save`).
- **Would clear it:** thread `control` into `routingPageReader` / `readWithStage` -> `readBuiltInPage(..., control: control)`, pass `isCancelled: { control.isCancelled }` into `TextLayer.visionLines` at `ScannedPDFEngine.swift:721`, and check `if control.isCancelled || Task.isCancelled { throw Stop.cancelled }` before journaling in `readPages`.
- **Status:** `fixed` · verified and fixed by `W49.proc-s358-verify` (2026-12-19).
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised.
  - 2026-12-19 W49.proc-s358-verify (Codex gpt-6.2-sol) — confirmed failing-first at `2ac4d7846`: the routed built-in reader continued with a cancelled RunControl. In a separate scratch run the off-thread placement probe still saw false after cancellation and the journal held pages 1 and 2. The routed reader now passes RunControl to Vision, placement polls the same signal, and the engine checks cancellation before it saves a page.

### S-361 · Reader language hint (`generalRunLanguages`) is omitted from `ScannedPDFReaderRoute.identity` and `ScannedPDFCheckpointKey.fingerprint`

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** Commit `70e0916d6` (S-351) wired `languagePrompt(defaults: d)` (`ReaderLanguageSettings.generalRunLanguages`) into all five prompt-based routes in `ScannedPDFReaderRoute.resolve` (`.onDevice`, `.localAgent`, `.gateway`, `.managed`, `.direct`), changing the prompt sent to `reader.read(...)`. None of those five `identity` strings includes the language list or prompt, and `ScannedPDFCheckpointKey.fingerprint` has no language field. Stopping a prompt-based Scanned PDFs run, changing Settings › General › Reader languages, and re-running the PDF matches the old `ScannedPDFCheckpointKey.digest` and silently reuses pages read under the previous language prompt alongside newly read pages under the new language prompt.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/ScannedPDFReaderRoute.swift` `resolve` / `languagePrompt` (~L85–143); `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/ScannedPDFCheckpoint.swift` `ScannedPDFCheckpointKey.fingerprint` (~L59–97). Introduced by `70e0916d6` (`W49.proc-s351-verify`).
- **Would confirm it:** resolve a prompt-based `ScannedPDFReaderRoute` (or build `ScannedPDFCheckpointKey.fingerprint`) with `generalRunLanguages = []` vs `["de"]` and observe identical `identity` and identical checkpoint `digest`.
- **Would clear it:** include the resolved language prompt / normalized language list in the prompt-based route `identity` (or directly in `ScannedPDFCheckpointKey.fingerprint`) so changing reader languages invalidates stale prompt-based checkpoints while keeping built-in Apple Vision checkpoints unaffected.
- **Status:** `fixed` · verified and fixed by `W49.proc-s361-verify` (2026-12-19).
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised by Gemini Neon (High).
  - 2026-12-19 W49.proc-s361-verify — Codex gpt-6.2-sol reproduced and fixed the failure. The windowless app test at `305ac66f6` resolved the on-device reader with no languages and then German. The prompt changed while the route identity and journal key stayed equal. The shared prompt-based route now includes the resolved hint in its identity, and the test verifies built-in Vision retains its key.

### S-362 · Multi-window `ScannedPDFProcessor.run` unconditionally deletes all `ScannedPDFSplit_NoBackup-*` folders, destroying another window's active split PDF

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** `ArchiveProcessorApp` is a `WindowGroup` where each `ContentView` owns its own `ScannedPDFProcessor`, and `176659509` added `ScannedPDFProcessor.lists` / `running` specifically to coordinate concurrent windows. However, `ScannedPDFProcessor.run` (`L324–325`) still unconditionally calls `ScannedPDFSpreads.removeLeftoverWork()` at run start, whose doc comment warns *"Call only when no run is going"* and which removes every `ScannedPDFSplit_NoBackup-*` directory in `NSTemporaryDirectory()`. Starting a run in Window 2 while Window 1 is processing a split PDF deletes Window 1's active `split.pdf` out from under it and fails Window 1's run.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/ScannedPDFProcessor.swift` `lists` / `running` (~L108–116), `run` (~L324–325); `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/ScannedPDFSpreads.swift` `removeLeftoverWork` (~L84–92). Pre-existing `0769df3eb` assumption contradicted by `176659509` (`W49.proc-s340-verify`).
- **Would confirm it:** start two `ScannedPDFProcessor` instances concurrently where the first holds an active `ScannedPDFSplit_NoBackup-*` directory and verify that starting the second deletes the first's directory.
- **Would clear it:** call `ScannedPDFSpreads.removeLeftoverWork()` only when no other `ScannedPDFProcessor` run is active (or exclude directories owned by active runs / clean leftovers only at launch).
- **Status:** `fixed` · verified and fixed by `W49.proc-s361-verify` (2026-12-19).
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised by Gemini Neon (High).
  - 2026-12-19 W49.proc-s361-verify — Codex gpt-6.2-sol reproduced and fixed the failure. `testStartingAnotherWindowKeepsAnActiveSplitCopy` at `305ac66f6` held a scratch split PDF inside the first run. The second run removed it and the first failed. Both windows now wait for the same startup cleanup sweep before processing.

### S-363 · Multi-file built-in Extract text runs concurrently in-process (`useHelper` omits `outputMode == .searchablePDF`), and concurrent duplicate-content PDFs collide on `checkpoint.remove()`

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** (1) `ScannedPDFProcessor.run` (`L319–320`) sets `useHelper = route.builtIn && queued.count > 1 && settings.concurrency > 1 && helperAvailable()` and `width = (route.builtIn && (useHelper || checkpoints == nil)) ? settings.concurrency : 1` without checking `settings.outputMode == .searchablePDF`. Because Extract text never uses the helper (`ScannedPDFEngine.swift:260` runs in-process `readBuiltInPage`), multi-file built-in Extract text runs `settings.concurrency` (default 4) files in-process concurrently, holding multiple `PDFDocument`s, page renders, and Vision pipelines in RAM despite the comment on `L315–318`. (2) In any concurrent (`width > 1`) checkpointed run, two byte-identical copies of a PDF at different paths (different inodes, so `ScannedPDFIntake.collect` keeps both) compute the same `ScannedPDFCheckpointKey.digest` (`sourceSHA256:sourceBytes:fingerprint`, omitting `sourceKey`) and share one `root/<digest>` folder; whichever finishes first calls `checkpoint?.remove()` (`ScannedPDFEngine.swift:406`), deleting the folder while the other copy is still writing `page-*.json` (`ENOENT`).
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/ScannedPDFProcessor.swift` `run` (~L315–320); `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/ScannedPDFEngine.swift` `run` (~L257–266, L337–356, L406); `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/ScannedPDFCheckpoint.swift` `digest` (~L49–52), `remove` (~L300–302). Introduced by `ca38f7669` and `380701408`.
- **Would confirm it:** (a) check `useHelper` / `width` for a multi-file built-in `outputMode == .extractText` run with `checkpoints != nil` and observe `width > 1`; (b) run two distinct-path copies of the same PDF concurrently (`width > 1`) with checkpoints enabled and observe one removing the shared `root/<digest>` directory while the other writes to it.
- **Would clear it:** gate `useHelper` on `settings.outputMode == .searchablePDF`, and prevent concurrent `width > 1` runs from colliding on `checkpoint.remove()` (e.g., refcount/active-handle tracking per digest or per-digest serialization in `ScannedPDFCheckpointStore`).
- **Status:** `fixed` · verified and fixed by `W49.proc-s361-verify` (2026-12-19).
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised by Gemini Neon (High).
  - 2026-12-19 W49.proc-s361-verify — Codex gpt-6.2-sol reproduced and fixed the failure. At `305ac66f6`, `testBuiltInExtractTextProcessesOneFileAtATimeWithoutHelper` saw the built-in reader schedule two overlapping files with the searchable-PDF helper flag set. `testPublishingOneCopyKeepsTheOtherCopiesResumeProgress` published one scratch copy while its identical twin was reading. The twin lost its saved page and had to read it again. Extract text now queues one file at a time, and journals have separate ownership for each source.

### S-364 · `NewspaperPageReader.detectionTurn` is bound only in Scanned PDFs, leaving Process Files, Live Capture, Batch prep, and Re-OCR running PP-DocLayoutV3 MLX uncoordinated alongside a resident managed MLX worker (>10 GiB ceiling)

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** Commit `4878e98cd` (S-344) added `@TaskLocal static var detectionTurn: DetectionTurn?` to `NewspaperPageReader` (defaulting to `nil`) and bound it to `LocalModelSupervisor.serving.withExternalServerTurn` only inside `ScannedPDFReaderRoute.read` (`L188`). None of `PageReaders.reader`, `OCRProcessor.performOCRCall` (`OCRProcessor+OCR.swift:2404–2430`), `OCRProcessor.submitBatchOCR` (`L934–936`), `LiveCaptureProcessor.ocrTask` (`LiveCaptureProcessor.swift:2420–2446`, which runs beside `withStage(ManagedGemma.model)` at `L2972`), or `ReOCRDialogModel.run` (`ReOCRDialogModel.swift:240–246`) binds `NewspaperPageReader.$detectionTurn`. Whenever any managed local MLX model is resident in `LocalModelSupervisor` (Qwen3.5 9B ~9.1 GiB, Qwen3-VL 8B ~8.4 GiB, or Gemma 3 12B ~9.0 GiB held during container-label `keepAliveIdle`/`keepAliveLiveCapture` or actively inside Live Capture's `withStage`), a newspaper page runs `NewspaperPageReader.Preparation.prepare` (`L263`) directly and spawns VisionOCRKit's separate PP-DocLayoutV3 MLX subprocess (`1.52–3 GiB`) alongside the resident worker, exceeding `LocalModelSupervisor.memoryCeilingGB = 10.0` GiB (~10.5–12.1 GiB combined).
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/NewspaperPageReader.swift` `detectionTurn` / `Preparation.prepare` (~L107–109, L250–265); `OCR/OCRProcessor+OCR.swift` `performOCRCall` (~L2404–2430), `submitBatchOCR` (~L934–936); `Capture/LiveCaptureProcessor.swift` `ocrTask` (~L2420–2446, L2972); `ReOCR/ReOCRDialogModel.swift` (~L240–246). Introduced by `4878e98cd` (`W49.proc-s344-verify`).
- **Would confirm it:** run `NewspaperPageReader.preparePage` through `OCRProcessor.performOCRCall` (or `LiveCaptureProcessor` / `ReOCRJob.reader`) while a test `LocalModelSupervisor` worker is resident and verify `detectionTurn` is `nil` so the managed worker is never asked to yield before the detector runs.
- **Would clear it:** bind `NewspaperPageReader.$detectionTurn` to `LocalModelSupervisor.serving.withExternalServerTurn` by default (or at the shared `NewspaperPageReader` / `PageReaders` / `OCRProcessor` / `LiveCaptureProcessor` / `ReOCRDialogModel` entry seam, preserving `withStage` re-entrancy via `LocalModelSupervisor.$stageScope`), so PP-DocLayoutV3 MLX always yields any resident managed MLX worker across all Processor modes.
- **Status:** `fixed` · verified and fixed by `W49.proc-s364-verify` (2026-12-19).
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised.
  - 2026-12-19 W49.proc-s364-verify — Codex gpt-6.2-sol reproduced the overlap on `1a3b24211`. A generated newspaper went through `OCRProcessor.performOCRCall` and the layout subprocess observed the managed stand-in worker still alive. The detector now takes a supervisor turn in shared preparation, releasing the preparation lock while it waits for that turn. The regression uses real app entry points and stand-in processes to test process ordering.

### S-365 · `OCRProcessor.performOCRCall` silently skips OCR post-correction on every page whenever any reader language is configured

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** Commit `70e0916d6` (S-351) updated `OCRProcessor.startProcessing` (`OCRProcessor+Pipeline.swift:4042–4060`) to key `activePostCorrection` to `userPrompt` (before appending the language hint) so that setting a reader language in Settings › General or a collection layer does NOT disable OCR post-correction, and records `recordedConfig.postCorrection = true`. However, `startProcessing` then joins `"Expected document language(s): <Lang>."` into `segmentationContext.customPrompt` and passes that non-empty string into every `OCRProcessor.performOCRCall` call. At `OCRProcessor+OCR.swift:2420–2421`, `performOCRCall` still has a second guard `customPrompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false`, which evaluates to `false` whenever any reader language is configured — silently skipping `postCorrection.apply(...)` on every single page while `OCRView` shows the post-correction cost estimate and the run record logs `postCorrection = true`.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/OCRProcessor+OCR.swift` `performOCRCall` (~L2420–2426); `OCR/OCRProcessor+Pipeline.swift` `startProcessing` (~L4042–4062). Introduced by `70e0916d6` (`W49.proc-s351-verify`, leaving the pre-existing `8b29934eda` guard in `performOCRCall` mismatched).
- **Would confirm it:** call `OCRProcessor.performOCRCall` with a non-nil `postCorrection` and a language-hint-only `customPrompt` (`ReaderLanguageSettings.effectiveCustomPrompt(userPrompt: nil, languages: ["fr"])`) and observe that `postCorrection.apply` is skipped.
- **Would clear it:** pass the user-prompt emptiness decision explicitly (or recognize a language-hint-only prompt / let callers decide whether to pass `postCorrection: nil` when a user custom prompt is present) so `performOCRCall` applies `postCorrection` whenever `activePostCorrection` is enabled with only a language hint, while still skipping it when a user-authored custom OCR prompt is set.
- **Status:** `fixed` · verified and fixed by `W49.proc-s365-verify` (2026-12-19).
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised.
  - 2026-12-19 Codex gpt-6.2-sol, independent of Gemini Neon (High). The headless page-reader driver sent a French hint to the real OCR call and observed no correction request before the fix. The run now owns the correction decision before adding a language hint.

### S-366 · Original-reader retries (`retryOne`), automatic 429/503/529 retries (`retryHighUseFailures`), and `ImproveOCRView.run` drop the reader-language hint (and custom OCR prompt / `imageScale`)

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** Commit `70e0916d6` (S-351) moved `effectiveCustomPrompt` into `runConfig.customOCRPrompt` before saving `activeRunConfig` so retries would carry the language hint, but three live retry/re-OCR paths still discard it: (1) `OCRProcessor.retryOne` (`OCRProcessor+Pipeline.swift:4671–4672`) passes `customPrompt: usesExplicitBackend ? effectiveRunConfig.customOCRPrompt : nil` and `imageScale: usesExplicitBackend ? effectiveRunConfig.imageScale : 1`, dropping both the language hint/custom prompt and `imageScale` on **Retry Failed with "Original reader"** (`retryFailedFiles(using: nil)`), **per-item Retry** (`OCRView.swift:2338`), and **Rotate & re-run** (`OCRView.swift:908`); (2) `OCRProcessor.retryHighUseFailures` (`OCRProcessor+OCR.swift:2851–2864`), which automatically retries 429/503/529 failures, calls `performOCRCall` without passing `customPrompt:` or `imageScale:` despite receiving `runConfig`; (3) `ImproveOCRView.run` (`ImproveOCRView.swift:272`) calls `ReOCRJob.reader(for:apiKey:)` without passing the resolved language prompt.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/OCRProcessor+Pipeline.swift` `retryOne` (~L4667–4681); `OCR/OCRProcessor+OCR.swift` `retryHighUseFailures` (~L2851–2864); `Views/ImproveOCRView.swift` `run` (~L271–273). Incomplete fix in `70e0916d6` (`W49.proc-s351-verify`).
- **Would confirm it:** invoke `retryOne(usesExplicitBackend: false)` and `retryHighUseFailures` with `runConfig.customOCRPrompt` containing a language hint (and non-1 `imageScale`) and observe `performOCRCall` receiving `customPrompt == nil` and `imageScale == 1`; inspect `ImproveOCRView.run` calling `ReOCRJob.reader` without `customPrompt`.
- **Would clear it:** pass `effectiveRunConfig.customOCRPrompt` (normalized empty -> `nil`) and `effectiveRunConfig.imageScale` in both `retryOne` (regardless of `usesExplicitBackend`) and `retryHighUseFailures`, and thread the resolved reader-language hint into `ImproveOCRView.run` / `ReOCRJob.reader`.
- **Status:** `fixed` · verified and fixed by `W49.proc-s365-verify` (2026-12-19).
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised.
  - 2026-12-19 Codex gpt-6.2-sol, independent of Gemini Neon (High). Captured requests from Original reader and all three busy retries lacked the French hint and custom instructions and sent full-size images. The retry paths now use the frozen run settings. Improve OCR resolves the prompt per file, with French from a collection overriding the German general layer in its regression fixture.

### S-367 · Resuming a mixed-PDF run re-applies live language settings on top of `pending.customPrompt`, stacking conflicting language hints

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** When a mixed-PDF run starts with language `["fr"]`, `beginMixedPDFJournal` persists `pending.customPrompt = "Expected document language(s): French."`. On resume, `resumePendingMixedPDF` (`OCRProcessor+MixedPDFRecovery.swift:317–332`) passes `pending.customPrompt` into `startProcessing(..., resumingMixedPDF: pending)`. Unlike `resumePendingRun` (`OCRProcessor+Pipeline.swift:2537`, which keeps `pending.customPrompt` verbatim), `startProcessing` runs `ReaderLanguageSettings.effectiveCustomPrompt` at `L4043–4046` without checking `resumingMixedPDF == nil`, reading live `SettingsLayerStore` / `UserDefaults` languages. If the user changed languages (e.g. to `["de"]`) before resuming, `effectiveCustomPrompt` sees a different hint string and prepends it onto the saved hint, sending stacked conflicting lines (`"Expected document language(s): German.\nExpected document language(s): French."`) to the remaining pages.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/OCRProcessor+Pipeline.swift` `startProcessing` (~L4015, L4042–4047); `OCR/OCRProcessor+MixedPDFRecovery.swift` `resumePendingMixedPDF` (~L317–332); `ArchiveProcessor/ProcessorCore/Sources/ProcessorCore/ReaderLanguageSettings.swift` `effectiveCustomPrompt` (~L120–126). Introduced by `70e0916d6` (`W49.proc-s351-verify`).
- **Would confirm it:** resume a mixed-PDF pending record whose `customPrompt` already contains `"Expected document language(s): French."` while live `DefaultsKeys.readerLanguages` is `["de"]`, and observe `activeRunConfig?.customOCRPrompt` containing both German and French language-hint lines.
- **Would clear it:** guard `L4043–4046` on `resumingMixedPDF == nil` so a resumed mixed-PDF run preserves its saved `pending.customPrompt` verbatim, matching `resumePendingRun`.
- **Status:** `fixed` · verified and fixed by `W49.proc-s365-verify` (2026-12-19).
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised.
  - 2026-12-19 Codex gpt-6.2-sol, independent of Gemini Neon (High). The scratch mixed-PDF fixture saved French and custom instructions, then changed the collection language to German. Recovery prepended German in the original branch. It now keeps the journal prompt verbatim.

### S-368 · `ContentView.onChange(of: workspace)` pops `ScannedPDFSetupWizard` over an active Scanned PDFs run and collides with deferred run-prompt sheets

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** In `ContentView.swift:246–256`, every transition to `workspace == .scannedPDFs` reloads `scannedPDFSettings` and sets `showsScannedPDFWizard = true` whenever `!scannedPDFSettings.hasCompletedSetup`, with no check for `!scannedPDFProcessor.isRunning` or pending run prompts. If a user first enters Scanned PDFs, clicks Cancel on the Setup Wizard (`hasCompletedSetup` stays `false`), starts a run (`canStart` does not require `hasCompletedSetup`), and switches to Archival Photos, then when the run hits a selectable-text PDF or facing-page spread `onNeedsAttention` sets `workspace = .scannedPDFs` while `ScannedPDFView` simultaneously presents its `.sheet(item: shownWhileActive(...))` run prompt. Both `.sheet` modifiers fire together: `ContentView`'s Setup Wizard opens over the active run (bypassing `Setup…`'s `.disabled(processor.isRunning)` guard and allowing settings changes mid-run) and collides with the run-prompt sheet. Because `ScannedPDFAttentionGate` already cleared `isPending` and `isActive` is `true`, nothing re-presents the dropped run prompt when the wizard closes — hanging the run on its `CheckedContinuation` or silently resolving it with the fallback.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/ContentView.swift` `.onChange(of: workspace)` (~L246–256), `.sheet(isPresented: $showsScannedPDFWizard)` (~L260–265), `onNeedsAttention` (~L391); `Views/ScannedPDF/ScannedPDFView.swift` `shownWhileActive` (~L191–202), `wireCallbacks` (~L573–608). Introduced by `f18e56d18`, exposed as a live sheet collision by `176659509` and `95da5c16c`.
- **Would confirm it:** leave `hasCompletedSetup == false`, start a Scanned PDFs run, switch `workspace` to `.archivalPhotos`, trigger `onNeedsAttention` (or switch back to `.scannedPDFs`), and observe `showsScannedPDFWizard` becoming `true` while `scannedPDFProcessor.isRunning == true` and competing with the active run prompt.
- **Would clear it:** do not auto-open `ScannedPDFSetupWizard` in `ContentView.onChange(of: workspace)` while `scannedPDFProcessor.isRunning` (or while a prompt is pending), and never open it on an automatic `onNeedsAttention` switch back to a running batch.
- **Status:** `fixed` · verified and fixed by `W49.proc-s368-verify` (2026-12-19).
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised.
  - 2026-12-19 W49.proc-s368-verify (Claude Opus 5.5) — confirmed failing-first: `testSetupWizardStaysClosedWhileARunWaitsOnItsQuestion` (ContentView's arrival rule, extracted unchanged as `ScannedPDFSetupWizardPolicy.opensOnArrival`, said to open the wizard while a run waited on its question). Reproduced in the Tart VM with the rule reverted: the run's question came forward first, SwiftUI queued the wizard behind it, and the wizard opened over the running batch the moment the question closed (UI hierarchy at failure: `ap.scannedPDF.wizard` sheet up beside a live `ap.scannedPDF.cancel`). Fixed: `opensOnArrival` is `!hasCompletedSetup && !isRunning`, so neither `onNeedsAttention` nor a hand switch back opens it over a run. VM XCUITest `testRunQuestionKeepsSetupClosedAndResumeRequeuesASkippedFile` passes.

### S-369 · `"Resume unfinished…"` silently no-ops (or runs unrelated files) when an unfinished PDF is already listed in `processor.jobs` as `.skipped`

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** If a PDF with selectable text is processed, cancelled partway through (creating a checkpoint journal), and then on a subsequent run the user clicks **Skip** on the selectable-text prompt, `ScannedPDFProcessor.prepare` (`L459–465`) sets `status = .skipped` before `ScannedPDFEngine.run` opens or deletes the journal — leaving the unfinished journal on disk. `refreshUnfinished()` then displays `"Unfinished run: <file> (M of N pages read). [Resume unfinished…]"`. Clicking **Resume unfinished…** calls `addCollecting` -> `add(_ intake:)`, which at `ScannedPDFProcessor.swift:169` only re-queues jobs whose status is `.cancelled || .failed`, skipping `.skipped`. If no other file is `.queued`, `canStart` stays `false` and the button silently does nothing; if another unrelated file is `.queued`, clicking **Resume unfinished…** dismisses the banner and runs the unrelated file while leaving the unfinished file `.skipped`.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/ScannedPDFProcessor.swift` `add(_ intake:)` (~L162–177, specifically L169), `prepare` (~L459–465); `Views/ScannedPDF/ScannedPDFView.swift` `resumeUnfinishedRuns` (~L690–703). Introduced by `ca74b3364` / `d67eb8e92` (`W49.proc-s337-verify`).
- **Would confirm it:** hold a `.skipped` job in `processor.jobs` whose URL matches an unfinished checkpoint journal, invoke `addCollecting([url])` / `resumeUnfinishedRuns()`, and observe that the job stays `.skipped` rather than returning to `.queued`.
- **Would clear it:** include `.skipped` among the statuses `add(_ intake:)` re-queues when the user explicitly adds or resumes that file (or re-queue unfinished URLs explicitly in `resumeUnfinishedRuns()`).
- **Status:** `fixed` · verified and fixed by `W49.proc-s368-verify` (2026-12-19).
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised.
  - 2026-12-19 W49.proc-s368-verify (Claude Opus 5.5) — confirmed failing-first: `testResumingASkippedUnfinishedFileQueuesItAgainAndRuns` on the unpatched Resume path left the skipped file `.skipped` and the next run processed only the other queued file (1 engine run, not 2). Fixed: `ScannedPDFProcessor.resumeCollecting` (called by "Resume unfinished…") also re-queues a listed `.skipped` file; a plain add still leaves a skipped file as it is (S-338). The VM XCUITest walks the whole case (stop partway with page 1 journalled, skip at the question, "Unfinished run … (1 of 6 pages read)" with Start disabled, Resume asks the question again).

### S-370 · Unavailable (non-grayed) page-kind override readers bypass Start, Retry Failed, and warning guards in `ScannedPDFView`

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** `ScannedPDFView.pageKindReaderKeptOff` (`ScannedPDFView.swift:58–60`) checks only `ScannedPDFReaderSection.grayedOffMac($0, in: readerSections)`, not `!ScannedPDFReaderSection.offers($0, in: readerSections)`. If a configured page-kind override becomes unavailable for any reason other than `"Keep pages on this Mac"` — e.g., a downloaded managed model is removed in Settings › Models, a provider API key is deleted in Settings › APIs, a gateway URL/model is cleared, experimental routes are turned off for `.onDevice`, or a custom model is deleted — that tag is absent from `readerSections`, so `grayedOffMac` returns `false`. `canStart` stays `true`, Start (`⌘R`) and Retry Failed stay enabled, and `bottomActionBar` shows no warning; clicking Start then calls `ScannedPDFProcessor.run` -> `resolveRoute(tag)` and fails every queued job immediately with `Failure.unavailable(...)`.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Views/ScannedPDF/ScannedPDFView.swift` `pageKindReaderKeptOff` / `canStart` / `bottomActionBar` (~L58–60, L79–81, L452–481); `Settings/ScannedPDFSettings+Readers.swift` `offers` / `grayedOffMac` (~L42–49, L98–103). Introduced by `b59708ee8`, incomplete guard in `b2eab0768`.
- **Would confirm it:** configure `settings.pageKindReaderTags["handwritten"]` to an unkeyed cloud model or uninstalled managed model while `staysOnMac == false`, inspect `pageKindReaderKeptOff` / `canStart`, and verify `canStart == true` even though `ScannedPDFReaderRoute.resolve` throws `Failure.unavailable`.
- **Would clear it:** check `!ScannedPDFReaderSection.offers($0, in: readerSections)` across `settings.activePageKindReaderTags.values` (distinguishing grayed-off-Mac vs unavailable copy in the warning) and gate both `canStart` and Retry Failed on all active page-kind override readers being offered.
- **Status:** `fixed` · verified and fixed by `W49.proc-s370-verify` (2026-12-19).
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised.
  - 2026-12-19 W49.proc-s370-verify (Codex gpt-6.2-sol) — Reproduced on an unpatched build with the Handwritten gateway unconfigured. Tart verified the warning and disabled Start, ⌘R and Retry Failed after the fix. [Evidence](evidence/processor/W49.proc-s370-verify.md).

### S-371 · Stale `pageKindReaderTags` entries hidden as `"Default reader"` silently resurrect when main `readerTag` changes back

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** `ScannedPDFSettings.activePageKindReaderTags` (`ScannedPDFSettings.swift:82–90`) filters out stored overrides where `tag == readerTag`, so when a user sets `Handwritten = Gemini 2.5 Flash` (while main reader is Apple Vision) and later changes the main reader to `Gemini 2.5 Flash` in `ScannedPDFSetupWizard` (`draft.readerTag` mutated directly at `L124`), `"handwritten": "direct|Gemini|..."` remains in `pageKindReaderTags` while `ScannedPDFOptionsPopover` hides it as `"Default reader"`. If the user later switches the main reader back to `Apple Vision` or a local model to stay offline/free, `tag != readerTag` becomes `true` again and **silently resurrects** `Handwritten -> Gemini 2.5 Flash`, sending handwritten pages to a paid cloud API (or blocking Start on `"Keep pages on this Mac"`) with no main-bar warning. Conversely, a buried `"appleVision"` override silently resurrects when leaving Apple Vision, keeping `readsAnyPageBuiltIn == true`.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Settings/ScannedPDFSettings.swift` `readerTag` / `pageKindReaderTags` / `activePageKindReaderTags` / `setPageKindReaderTag` (~L22–25, L82–99); `Views/ScannedPDF/ScannedPDFSetupWizard.swift` `readerStep` (~L124). Introduced by `b59708ee8` (`W52.proc-pdf-page-kind-readers`).
- **Would confirm it:** set `s.readerTag = "appleVision"`, call `s.setPageKindReaderTag("direct|Gemini|gemini-2.5-flash", for: .handwritten)`, change `s.readerTag = "direct|Gemini|gemini-2.5-flash"` (`activePageKindReaderTags` is now empty), then change `s.readerTag = "appleVision"` and assert `s.activePageKindReaderTags[.handwritten]` silently reappears.
- **Would clear it:** prune any `pageKindReaderTags` entry matching the new `readerTag` (e.g., via `readerTag` `didSet` or on save / wizard commit) so an override that becomes `"Default reader"` is removed instead of hibernating.
- **Status:** `fixed` · verified and fixed by `W49.proc-s370-verify` (2026-12-19).
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised.
  - 2026-12-19 W49.proc-s370-verify (Codex gpt-6.2-sol) — Two failing-first settings tests reproduced resurrected overrides after saving and changing the default. Overrides matching the old or new default are now cleared when the default changes. [Evidence](evidence/processor/W49.proc-s370-verify.md).

### S-372 · `ScannedPDFView` and `ScannedPDFSetupWizard` do not observe `CustomModelStore` or `OpenRouterListing`, leaving reader menus and Start guards stale after Settings edits

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** `ScannedPDFReaderSection.available` (`ScannedPDFSettings+Readers.swift:88`) enumerates `p.models`, which reads `CustomModelStore.shared.models(for:)` and `OpenRouterListing` (`ProviderModels.swift:21–39`). Unlike `SettingsReaderPicker` (`L142–144`) and `OCRView` (`L60, L281`), neither `ScannedPDFView` (`L38–51`) nor `ScannedPDFSetupWizard` (`L32–41`) observes `CustomModelStore.shared` or `@AppStorage(OpenRouterListing.defaultsKey)` (or `DefaultsKeys.gatewayDisplayName`), and `CustomModelStore.removeById` does not post `.apiKeyChanged`. Deleting a selected custom model in Settings while Scanned PDFs is open leaves `readerOffered == true` and Start enabled with no warning (failing every job on Start), and adding a custom model while `ScannedPDFSetupWizard` is open does not refresh the Reader picker.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Views/ScannedPDF/ScannedPDFView.swift` (~L38–51); `Views/ScannedPDF/ScannedPDFSetupWizard.swift` (~L32–41, L115–118). Introduced by `fe655962b` / `f18e56d18`, compounded by `b2eab0768`.
- **Would confirm it:** add or remove a model via `CustomModelStore.shared` (or update `OpenRouterListing.defaultsKey`) while `ScannedPDFView` / `ScannedPDFSetupWizard` is mounted and observe that neither view invalidates `readerSections` until an unrelated state change occurs.
- **Would clear it:** observe `@ObservedObject private var customModels = CustomModelStore.shared`, `@AppStorage(OpenRouterListing.defaultsKey)`, and `@AppStorage(DefaultsKeys.gatewayDisplayName)` in both `ScannedPDFView` and `ScannedPDFSetupWizard` (referencing them inside `readerSections`, matching `SettingsReaderPicker`).
- **Status:** `fixed` · verified and fixed by `W49.proc-s370-verify` (2026-12-19).
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised.
  - 2026-12-19 W49.proc-s370-verify (Codex gpt-6.2-sol) — Two failing-first Tart tests reproduced stale availability after removing a custom model or an OpenRouter listing entry. The workspace and wizard now refresh from these stores. [Evidence](evidence/processor/W49.proc-s370-verify.md).

### S-373 · `WritingProfile.geminiSubscriptionRoute` `"registers"` check is dead code in the live Setup Wizard because `SettingsResolver.answers` strips `"registers"` first

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** Commit `e2a1bd2db` added `let hasRegisters = (mix["registers"] ?? 0) > 0` in `WritingProfile.geminiSubscriptionRoute(mix:strata:)` (`QuickStart.swift:78–83`) so register/ledger collections route to `gemini-4-hydrogen-low` (`gemini4-hydrogen-app`). In the live Setup Wizard, however, `SettingsAdvisorSheet.readingRecommendations(plan:)` (`L175`) builds `answers` via `resolver.answers(pages:spentThisMonthUSD:)`. `SettingsResolver.answers` (`SettingsLayers.swift:612`) executes `if let r = a.mix.removeValue(forKey: "registers") { a.mix["forms", default: 0] += r }`, deleting `"registers"` from `answers.mix` (without adding `"L4"` to `strata` or setting a handwriting key) before `SetupReader.subscriptionRoute` calls `profile.geminiSubscriptionRoute(mix: answers.mix, strata: answers.strata)`. For a collection whose material is **Registers and ledgers** (alone or with printed pages, no separate handwriting kind), `hasRegisters` is always `false`, `hasHandwriting` is `false`, and the wizard selects and persists `gemini-helium-low` instead of `gemini-4-hydrogen-low`. (`QuickStartTests` and `SettingsSheetTestDriver` passed raw `mix` containing `"registers"` directly, bypassing `SettingsResolver.answers`.)
- **Where:** `ArchiveProcessor/ProcessorCore/Sources/ProcessorCore/QuickStart.swift` `WritingProfile.geminiSubscriptionRoute` (~L67–90); `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Settings/SettingsLayers.swift` `SettingsResolver.answers` (~L612); `Views/Settings/SettingsAdvisorSheet.swift` `readingRecommendations` (~L175, L187–202); `Views/GeneralInterviewView.swift` `SetupReader.subscriptionRoute` (~L131–143). Introduced by `e2a1bd2db` (`W52.proc-gemini-helium-language-routing`).
- **Would confirm it:** construct `CollectionInterviewAnswers` with `unmeasuredShares = ["registers": 100]` (no `handwritten` or `handSamples`), resolve `SettingsAnswers` via `SettingsResolver.answers(pages: 100)`, pass both to `SetupReader.subscriptionRoute(.gemini, profile: answers.writingProfile, answers: resolvedAnswers)`, and observe `.helium` (`gemini-helium-app`) instead of `.hydrogen` (`gemini4-hydrogen-app`).
- **Would clear it:** preserve register presence across `SettingsResolver.answers` (e.g., carry `hasRegisters: Bool` on `WritingProfile` or `SettingsAnswers` from `CollectionInterviewAnswers` / raw `resolve(.mix)`) and add an end-to-end `SettingsResolver.answers` -> `SetupReader.subscriptionRoute` regression test.
- **Status:** `open` · queued `W49.proc-s373-verify` `(agent: !gemini)`.
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised.

### S-374 · `LocalAgentDiscovery.Observer` (S-355) was omitted from `SettingsProcessingTab`, `SettingsAdvisorSheet`, and `SettingsAdvancedTab`, leaving CLI detection stale after Finder launch

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** Commit `75afdf756` (S-355) added `LocalAgentDiscovery.Observer.shared` and wired it into `ContentView`, `OCRView`, `SettingsSubscriptionsTab`, and `SettingsEstimateFooter`, but missed three Settings surfaces that snapshot CLI presence from `LocalAgentDiscovery`: (1) `SettingsProcessingTab` (`L39, L63–74`) calls `SegmentationRoutes.currentPreselecting()` only on `.onAppear` / `.apiKeyChanged` / `chatGPTRoute` change, so when Finder launch's async login-shell `scan()` finishes, `SettingsEstimateFooter` updates while `SegmentationChooserView` right above it stays stuck marking Claude/Codex grouping `(unavailable)`; (2) `SettingsAdvisorSheet` (`L49, L74–89, L323`) snapshots `inventory` (with `claudePath = nil`) once in `load()` on first launch while `scan()` is in flight and never refreshes it when `Observer.shared.generation` increments, so `base` evaluates `claudeUsage.billing(for: nil)` and never recognizes a Claude plan; (3) `SettingsAdvancedTab.breakConnection` (`L94–100`) snapshots `routes.hasCodexCLI = CodexWindowTransport.binaryPath() != nil` on `.onAppear` without observing `Observer.shared`.
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Views/Settings/SettingsProcessingTab.swift` (~L39, L63–74); `Views/Settings/SettingsAdvisorSheet.swift` (~L49, L74–89, L323); `Views/Settings/SettingsAdvancedTab.swift` `breakConnection` (~L94–100). Introduced by `75afdf756` (`W49.proc-s355-verify`).
- **Would confirm it:** mount `SettingsProcessingTab`, `SettingsAdvisorSheet`, or `SettingsAdvancedTab.breakConnection` before `LocalAgentDiscovery.setCachedDirectories` populates a login-shell directory containing `claude`/`codex`, then bump `LocalAgentDiscovery.Observer.shared.generation` and observe stale `segmentationRoutes` / `inventory.claudePath` / `routes.hasCodexCLI`.
- **Would clear it:** observe `@ObservedObject private var cliDiscovery = LocalAgentDiscovery.Observer.shared` and refresh `reloadKeys()` / `refreshKeys()` / `routes.hasCodexCLI` on `onChange(of: cliDiscovery.generation)` in all three views.
- **Status:** `open` · queued `W49.proc-s374-verify` `(agent: !gemini)`.
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised.

### S-375 · `SettingsAdvancedTab` displays Gemini-specific thinking guidance (and low-contrast `.orange` caption) for non-Gemini providers and for backends that ignore `selectedThinking`

- **Raised:** 2026-12-19 · W49.proc-arch-review · Gemini Neon (High) at `c600af448`.
- **Suspected behaviour:** In `SettingsAdvancedTab.tuningSection` (`SettingsAdvancedTab.swift:451–469`), the caption under `"Thinking level"` checks only `if !selectedModel.supportsThinking { ... } else { Text(LocalAgentSpec.geminiThinkingGuidance).foregroundStyle(selectedThinking == .high ? .orange : .secondary) }`, where `selectedModel` comes from `selectedProvider` (default `.gemini` -> `gemini-4-hydrogen`, `supportsThinking == true`). Consequently: (1) when the active Reader is Apple Vision, a local/custom Gateway, or a Local Agent CLI (including `agy`, which chooses effort via `localAgentModel` and ignores `selectedThinking`), the view hides the `"has no thinking level"` note and shows Gemini thinking guidance directly under an inert `Low`/`High` picker; (2) when the active direct API provider is Anthropic (`claude-sonnet-5-5`) or OpenAI (`gpt-5.4-mini`), it still shows Gemini/Antigravity-specific guidance; (3) when `selectedThinking == .high`, `.foregroundStyle(.orange)` on caption text regresses light-mode contrast below WCAG 4.5:1 (orange text measured ~2.16:1 in `SegmentationChooserView.swift:87–88`).
- **Where:** `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Views/Settings/SettingsAdvancedTab.swift` `tuningSection` (~L67, L451–469); `Models/LocalAgentSpec.swift` `geminiThinkingGuidance` (~L24–25). Introduced by `e2a1bd2db` (`W52.proc-gemini-helium-language-routing`).
- **Would confirm it:** inspect `SettingsAdvancedTab.tuningSection` with active reader set to Apple Vision, Local Agent (`agy`), or direct Anthropic/OpenAI (`supportsThinking == true`) and verify `geminiThinkingGuidance` renders (and uses `.orange` foreground text when `selectedThinking == .high`).
- **Would clear it:** gate `"Thinking level"` applicability on direct API backends (`!useAppleVision && !useGateway && !useLocalAgent && selectedModel.supportsThinking`), scope `geminiThinkingGuidance` strictly to `selectedProvider == .gemini` (direct API) or direct Gemini models, and use accessible `.primary` text (with a warning icon/tint if emphasized) instead of `.orange` caption text.
- **Status:** `open` · queued `W49.proc-s374-verify` `(agent: !gemini)`.
- **History:**
  - 2026-12-19 W49.proc-arch-review — raised.
