# Archive Reader — Reference

Reference detail moved out of CLAUDE.md by W40.docs-startup-size (2026-10-29); `CLAUDE.md` holds the rules. It adds mechanism and history; it never relaxes a rule in `CLAUDE.md`, and a rule stated more strictly here still binds.

## Status

A native macOS app that lets a **historian read through PDFs of historical documents** that were
tagged by the sibling app **Archive Processor** (same author, `../Archive Processor`). Archive
Reader is the *reading & triage* companion: find tagged PDFs, list them in chronological order,
filter by subject / quality / read-state, read them two-up (image + OCR text), copy text and
file links, and mark them Read as you go.

> **Status:** Shipped — v1 plus a full P2 pass (non-standard-PDF detection, near-duplicate tag
> finder, document-viewer refinements, duplicate-filename disambiguation); unit and UI test bundles green. **This
> file is the durable record** for the Reader. **Core Directive**, **Verified Facts**, and **Safety
> Protocol** below are settled and non-negotiable; the keyboard map, options, edge-case rules, and
> decisions are folded into the sections below.

## Verified Facts (measured against the real corpus + Archive Processor source, 2026-07-04)

> **Single source of truth:** the tag/PDF contract shared with Archive Processor is authoritatively
> documented in [`../SPEC/tag-format.md`](../SPEC/tag-format.md) (Suite root). The facts below
> mirror it from the Reader side; if they ever disagree, the SPEC wins and both must be reconciled.

**Corpus:** `Test files/Brown Gemini/` — a **150-PDF representative sample** (slimmed from ~6,941 on
2026-07-18; the culled remainder was moved to the macOS Trash). Real production scale is up to
**~150,000** files. Filenames like `00001 IMG — Brown.pdf` (note the **em dash** U+2014; production
paths also contain **non-breaking spaces** U+00A0).

**Tags** are macOS Finder tags:
- Read: `url.resourceValues(forKeys: [.tagNamesKey]).tagNames` → `[String]`.
- Write: `(url as NSURL).setResourceValue([String], forKey: .tagNamesKey)`.
- Color label: `.labelNumberKey` (Red=6 ⇒ box photo, Purple=3 ⇒ folder photo). **Verified:** keeping
  the color-name token (`"Red"`/`"Purple"`) in the tag array and writing `.tagNamesKey` **preserves
  `labelNumber`** without writing it (tested on a Red-labeled scratch copy). Still verify-after-write.
- Reader discovers tags directly from the Finder-tag xattr through `ArchiveCore.TagReading`; it never
  treats a search index as tag truth.

**Tag facets** (a file's tag array mixes these; classify for display/filter/sort, never lose any):
- **Year:** 3–4 digits, e.g. `1980` (or `842`). Archive Processor emits 4-digit years; Reader's
  `parseYear` accepts **3–4** (medieval-friendly), so don't assume exactly 4.
- **Month:** `MM Month`, e.g. `03 March`.
- **Day:** `Day N` (unpadded), e.g. `Day 25`, `Day 1`. Often absent.
- **Decade:** `NNNNs`, e.g. `1970s` (3–4 digit run ending in `0`, then lowercase `s`; medieval `970s`).
  An approximate date; **mutually exclusive with Year** (Year supersedes). Sorts at decade start
  (`1970s` → `19_700_000`, same as year-only `1970`), displays `"1970s"` italic (speculative). The
  Reader's date editor never authors a decade (the Processor's manual Year field does); the Reader's folder-date
  offer writes one for an 8-to-19-year folder (W47.ct-folder-date-reader). A year edit supersedes a decade
  (TagEditing removes both `yearToken` + `decadeToken`). Parser: `DocumentTags.parseDecade`.
- **Date Uncertain:** flags that the date is **speculative** — the file *usually still has a Year
  tag*. So these files sort by their (speculative) year like any dated file; the nav window renders
  the derived date in **italics** to signal speculation (never dumped to the end).
- **Quality:** exactly one of `Q1 Q2 Q3` (`Q3` highest); unrated writes no Quality token. Box/folder
  pages & some docs have none. The current phone protocol carries the same Q token directly.
- **Read state:** `Read` or `Unread` (Archive Processor stamps `Unread` last on new output).
- **Subject:** 2–6 free-form-ish strings (`Jerry Brown`, `DP chapters`, `Economics`, …). May be a
  controlled vocabulary. **Subjects can collide with other facets** (a subject literally `1984`,
  `Q1`, or `Read`) — facet classification is display-only and must never drive a destructive write.
  Note Archive Processor also emits some *literal* subject tokens: `Box`/`Folder` on marker pages
  (alongside the color) and `OCR Failed` on OCR failures — Reader treats these as plain subjects.

**PDF structure:** exactly **2 pages** — page 1 = original photographed image (correctly oriented);
page 2 = OCR text as **real selectable text** (dynamic height). *In this test corpus* page 1 has no
text; **in production the image page will often also carry a searchable text layer**, so the copy
tool must work in whichever pane holds the selection. Page-2 header format:
```
Extracted text.
<original filename, verbatim>          # any image ext (.jpg/.png/.tiff/.heic); OMITTED if the source name is unknown
<Provider> · <Model> · <D Month YYYY>
Classification: <Box | Folder | Document Start | Continuation>          # line may be ABSENT (see below)
<body…>
```
Do **not** hard-assume 2 pages: guard against 1-page, >2-page, 0-page, corrupt/encrypted, and
tagged **non-PDF** images (box/folder markers may be images) — degrade, never crash.

**Document segments (the reading unit).** The reading/triage unit is a *document* — a run of
consecutive PDFs — which is **finer than** the Red/Purple folder/box markers (a folder holds many
documents). Segments are recoverable from the page-2 `Classification:` line: verified values are
`Document Start`, `Continuation`, `Box`, `Folder`. Ordered by the filename sequence within a folder,
a segment = a `Document Start` plus any following `Continuation` pages (a lone `Start` = 1-page doc);
`Box`/`Folder` are higher-level markers/provenance. (Sample distribution: ~74% Start, ~19%
Continuation, rest markers.) The classification lives in the PDF's page-2 **text**, so it's read via
the content index, not a tag.
> **Classification is NOT guaranteed present** — older outputs, Mistral/heuristic runs, or
> hand-added files may lack it. Segment-awareness is therefore a **best-effort enhancement that
> degrades gracefully**: when the classification is missing, fall back to filename-sequence order +
> manual multi-select. Never build a core behavior that assumes the classification exists.

**Search/discovery:** Reader walks the selected archive through `ArchiveCore.CorpusWalker`, restores its
own disposable SQLite `LibraryIndex` for an instant warm list, revalidates fingerprints/tags in the
background, and follows external changes with FSEvents. Full-text OCR search uses the separate FTS5 content
index. Dataless cloud placeholders may be listed but are never materialised for content extraction.

**Chronological sort key:** derived **from the Year/Month/Day tags** into a sortable integer
(e.g. `year*10000 + month*100 + day`; the arithmetic is BC-capable, though no BC/negative-year token
exists in the tag vocabulary today). This has **no date-range limit** — medieval
and ancient dates sort correctly — requires **no** change to Archive Processor and **no** writes to
files. This is the primary sort key.
- *Optional future bonus (deferred):* also mirroring the date into the file's **creation date**
  (`FileManager.setAttributes([.creationDate:])`, verified for 1938/1850; floor ≈ 1677-09-21,
  range ~1678–2262) would let **Finder itself** browse chronologically and give zero-parse native
  sort — but it is range-limited and unnecessary for correctness, so it is **not** relied upon.

## Safety Protocol — `TagWriter` (full text, with mechanism and as-shipped notes)

The rules are restated compactly in CLAUDE.md §Safety Protocol, which is authoritative. This is the original full text, kept for the mechanism notes (W14.2, W40.fix-identity-url-cache, W45.undo-still-applied, W40.audit-ledger, W26/W9.c3 lint scope).

Every tag write — subject/date/quality/color edits, group edits, and Read/Unread triage — goes
through **one** function. It is the *entire* write surface. An edit is expressed as a **delta**:
`{ add: Set<String>, remove: Set<String>, color: ColorChange? }`. A Read/Unread swap is just the
delta `remove {opposite}, add {target}`. "Set the year to 1981" is `remove {matching Year token(s)},
add {"1981"}`. All of the following hold for every delta.

1. **Coordinated, metadata-only write.** Wrap in `NSFileCoordinator` with
   `.contentIndependentMetadataOnly` (never `.forReplacing`, which can re-save content). Open PDFs
   for reading with `.withoutChanges`.
2. **Fresh read inside the write block** (avoid TOCTOU): read `.tagNamesKey` + `.labelNumberKey`
   again immediately before computing/writing.
3. **Trustworthy-read guard (prevents the catastrophic tag-wipe).** If the read *throws* or returns
   `nil` tagNames, **ABORT** — never coerce a read failure to `[]`. A file with genuinely zero tags
   is distinct from an unreadable file; only a *confirmed* array may be written back. (With arbitrary
   editing now allowed, this guard matters for *every* edit, not just triage.)
4. **Exact, whole-string, case-insensitive** matching when identifying tokens to remove — never
   substring (so removing `Unread` never touches a subject `"Read later"`). If the intended target
   is ambiguous, **refuse and surface**, don't guess.
5. **Compute the new array losslessly:** `new = (fresh − remove) + add`, preserving every untouched
   token verbatim; append order stable. Never build the write array from a persisted discovery row or any
   external index (both may be stale). A **no-op delta writes nothing** (no mod-date churn).
6. **Do not request `.documentIdentifierKey`** on read (it can *assign & persist* an identifier —
   a mutation). Use security-scoped bookmarks + re-verify the resolved URL's identity before writing
   (guards against writing to the wrong file after a Finder move). *Mechanism (W14.2):*
   `CoordinatedTagWriter.write(_:expectedIdentity:)` + `FileIdentity` (backed by `fileResourceIdentifier`,
   `isEqual:`-compared) re-verify identity inside the coordination block and abort with `.identityMismatch`
   on mismatch; `TagWriter.apply`/`setReadState` expose an opt-in `expecting:` param, armed at every live
   call site (captured lazily at edit time, never at bulk discovery; W14.2-fu). The capture, every tag
   read and every write inside the coordinated block go through a new `URL` for the same file, never the
   handed-in `URL`'s resource-value cache: a reused `URL` answers with what it read last time, a write
   through it puts cached Finder info back on disk, and the coordinator hands the block the caller's own
   `NSURL` (W40.fix-identity-url-cache; `KNOWN_ISSUES.md` §Deferred hardening has the measurements).
7. **Color label:** write `.labelNumberKey` **only** when the delta explicitly changes color
   (box/folder). Otherwise never write it; read before/after and restore only on unintended drift.
8. **Verify by re-read.** Assert the resulting tag **multiset** equals `(old − remove) ∪ add`
   exactly — nothing else added, removed, or altered; color as intended; file **bytes unchanged**
   (data-fork hash guard on the writer). Multiset equality, not order (macOS may reorder).
9. **No blind rollback / no blind restore.** On verify-fail, re-read fresh and reconcile by
   re-computing the *delta* against current state — never rewrite a stale full array. **Undo = the
   inverse delta** (`add↔remove`) applied to a fresh read, so undo can never emit or destroy an
   unrelated token, and it preserves concurrent third-party edits. Bulk/group actions = **one**
   grouped undo. An undo never takes a token past its count before the change, and restores the label
   only while it still reads as the change left it, so a repeated undo or a re-tag since is never stacked
   (`applyOccurrence(undoing:)`, W45.undo-still-applied; detail in `KNOWN_ISSUES.md`).
10. **Group edits** show tri-state presence (on all / some / none of the selection, like Finder);
    "add X" affects only files lacking X, "remove X" only files having it. The Read/Unread fast-path
    default does **not** add a read-state token to a marker/neither file. *As shipped:* this is
    hard-coded, not an Options toggle (`TagWriter.setReadState(addIfMissing:)` defaults to `false`;
    the only `true` caller is the unwired `setReadStateInline`; ledger R-19).
11. **Batch = independent idempotent units** (bounded concurrency), never all-or-nothing. Surface
    partial failures ("12 of 15 updated; 3 could not — Retry"); a row leaves a filtered view only
    after its write **verified**. *As shipped:* the status line reads "Marked N; M could not update."
    and no Retry is offered for a mark or edit (ledger R-19); a partly failed undo offers "Undo again to
    retry" (`W40.fix-reader-undo-partial`, item 12).
12. **Append-only audit ledger** of `{path, bookmark, delta, before[], after[], timestamp}` for
    every change — transparency/history and inverse-delta undo source, *not* blind full-array restore.
    *Mechanism (W40.audit-ledger):* `Core/AuditLedger.swift`, one JSON line per verified `TagWriter`
    write in `~/Library/Containers/com.archivereader.app/Data/Library/Application Support/ArchiveReader/
    audit-ledger.jsonl` (a per-process temp file under the unit-test host), with the file's device/inode,
    the occurrence delta and its inverse, and a `group` per action (`undoes` on an undo). Undo reloads the
    latest 100 forward groups per archive (including consumed groups in the bound, so older changes
    never resurface), skipping unsupported, undecodable and unverified lines. It checks device/inode
    and bookmark identity, then applies the inverse occurrence delta to fresh tags. A synchronized
    `undoAttempt` consumes the whole group BEFORE inverses: interrupted or partly failed attempts are
    not replayed after relaunch, because occurrence additions are not idempotent. Failed files are
    named in the status. Members that failed for any cause but an identity refusal are then re-recorded
    as one new group (`keepForRetry`, `retryOf`/`attempt` fields; three attempts at most), so the next
    undo retries exactly those files; a retry is safe because `applyOccurrence(undoing:)` never moves a
    token past its pre-change count. Once one of a file's writes fails, that file's older writes in the
    group are skipped and kept with it, re-recorded in write order. A failed marker append refuses undo without changing
    tags. The live ledger is append-only and rotates into numbered 4 MiB segments. Undo reads them
    newest first as far as its window needs. **Settings ▸ Tag edit history ▸ Prune Older Tag History**
    removes eligible closed segments after confirmation. Pruning preserves the Undo and Redo windows
    in the active archive and nested folders, complete groups spanning segments, and other archives'
    history. Each forward action is write-ahead
    journalled (`actionIntent` flushed with `F_FULLFSYNC` before its first tag write, `actionDone` after
    its last record; W40.fix-reader-ledger-durability). The intent lists the files the action expects
    to write (`files`, declared by the caller; a write to an undeclared file synchronizes an extending
    intent, `extends`, naming it first). After a crash an unclosed action counts as complete when every
    listed file has its record and still reads as the newest record's after-state, and no other change
    by the same process (`launch`) touched those files after it began; otherwise the action, every older
    change to a file it listed or recorded and every change to them by its process are withheld,
    transitively, while older
    actions on other files stay undoable. An intent without `files` stays a full barrier
    (W49.reader-undo-after-crash).
    Unavailable bookmarks fall back to path + device/inode; missing identity or a disagreeing
    bookmark refuses the file. A forward recording failure warns and disables older undo until a
    successful append persists a synchronized history barrier; even recovery during a batch warns
    that its history is incomplete. A crash mid-action leaves the action's intent unclosed, which
    withholds its files after relaunch unless they prove it complete; only an intent that could not be written at all, followed by process
    death before storage recovers, still loses the gap (`KNOWN_ISSUES.md` §W40.audit-ledger-undo).
13. **PDF panes are provably non-writing:** PDFViews non-editable, annotations disabled, no
    `PDFDocument.write` path exists. The write-surface lint covers *all* write spellings
    (`setResourceValue(s)`, `setxattr`, `FileManager` mutators, `PDFDocument.write`). The lint is one
    layer; the real guarantee is that only the audited writer touches tag-write APIs and *nothing*
    imports move/rename/delete/content-write APIs.
    *Scope, corrected in W26 and W9.c3 (2026-08):* the lint covers `macOS/Sources/ArchiveReader`,
    `packages/ArchiveCore/Sources/ArchiveCore`, and the tag-write / walker rules in
    `ArchiveNotes/macOS/Sources/ArchiveNotes`. It used to be Reader-only, which meant it did not look
    at `ArchiveCore/Tags/TagWrite.swift` — the actual choke-point, and where W26.deny's tag-destroying
    bug sat. Since Reader's `TagWriter` delegates, the app target has **zero** tag-write hits of its
    own, so rule 1 was passing vacuously. The suite's entire permitted tag-write surface is now three
    exact lines in `TagWrite.swift`; allowances are `(file, exact source line)` pairs, never whole
    files. ArchiveCore also rejects `import AppKit` / `import SwiftUI`, keeping its thumbnail renderer
    on CoreGraphics/ImageIO and app-host screen suppression in each app target. The health gate runs
    this lint and its mutation proof; run both locally before committing Reader or ArchiveCore work.

Risk tiering (mirrors Archive Processor): `TagWriter` and anything it touches is **Tier-2
adversarial-review + property/integration tests on scratch copies** on every change. Never test tag
writes against the real corpus — always a copy.

## Architecture

- **Discovery/filter/sort (tags):** `ArchiveCore.CorpusWalker` reads the security-scoped archive root;
  `LibraryIndex` restores byte-exact cached rows and revalidates them against fresh stat/ctime fingerprints;
  `CorpusWatcher` applies external FSEvents through the same one-path inspection primitive. The UI universe
  remains files carrying `Read` or `Unread`; facets are parsed and filtered in memory. Filesystem tags are
  the sole truth, and only a clean completed pass may make absence authoritative.
- **Content index (full-text + segments):** a background extractor reads each PDF's page-2 text
  **once** and caches: OCR body (for corpus-wide full-text search), the `Classification:` value (for
  document segments + markers), and header metadata (provider/model/OCR-date). Stored in
  **system SQLite FTS5** (`libsqlite3`, OS-provided — *not* a third-party ORM/GRDB dependency).
  Incremental (only new/changed files). It is a **disposable, rebuildable cache** — deleting it loses
  nothing; the corpus + tags remain authoritative. This powers v1 full-text search and segment-aware
  reading without relying on Spotlight content indexing (which was absent on the test copy).
  **Parallel + batched build:** extraction runs in a bounded `withTaskGroup` (`cores − 2` workers,
  `.utility` QoS) while DB writes stay serialized through the `ContentIndex` actor via `upsertBatch`
  (~500-row transactions). WAL journal mode + `synchronous=NORMAL` for cheaper writes; `existingMTimes()`
  one-query skip-map replaces per-file actor round-trips; actor-isolated `performMaintenance` (incremental
  merge / full optimize + WAL checkpoint) compacts the FTS index after each pass.
  **Pruned (gated):** stale rows (files removed or under a previous root) are evicted by a separate
  `pruneIfSettled` pass — gated on settled + non-empty + two-emission absence confirmation +
  component-boundary root scope; batched deletes; never folded into the indexing emission.
  **Relevance-ranked search (bm25):** search results are ordered by FTS5 `bm25` score. The Search OCR text
  box matches the OCR body and, for legacy roots, the PDF's item fields and the user's corrections.
  Advanced Search's "Any text" also reaches processing headers, names and classifications. Name matches
  carry weight 10, classification and corrections 5, and body and PDF metadata 1. The nav list
  auto-switches to a `.relevance` sort while a query is active (falls back to the default sort on clear).
  **Search-during-index refresh:** when an index pass finishes, the active FTS query (user + scope) is
  automatically re-run so newly indexed files appear without a manual re-search.
- **Reading model — the user decides which files open together.** Manual multi-selection in the nav
  window is the *definitive* grouping mechanism; **the app never auto-groups**. Segment/classification
  awareness is at most an *optional, opt-in convenience* (e.g. an "extend selection to the next
  Document Start" command) — never required, and it silently degrades to plain selection when the
  classification is absent. The content index exists primarily for **full-text search** (v1) and
  optional provenance display, not for grouping.
- **Two windows** (SwiftUI scenes): a single **navigation window** (Finder-Smart-Folder-like table)
  and a **document view window** opened with a selection payload.
- **Navigation table:** an AppKit `NSTableView` wrapped in `NSViewRepresentable` (`Views/AppKitTableView.swift`,
  shipped `435b8c4`) — virtualized rows + `NSTableViewDiffableDataSource` incremental snapshots + a
  150ms-debounced filter off the keystroke path, so it stays smooth at scale. (This replaced the SwiftUI
  `Table`, which at 40k janked: scroll stutter, per-keystroke whole-collection main-thread re-diff, slow sort.)
  Columns: ⚑ Flag, ⚠︎ Needs attention, Document date, File name, File type, File tags, Quality, Read, plus the
  display-only **Capture marker** (`Box`/`Folder`/`Document Start`/`Continuation`, the page-2 `Classification:`
  line; `W18.reader-breadcrumb`, named Provenance until `W40.fix-reader-columns`). Every header has a tooltip and
  every column but Capture marker sorts (⚑ and ⚠︎ put the marked files first). Right-click any column header
  to show or hide columns, as in Finder (W40.fix-reader-columns-in-header). The menu writes
  `NavigationModel.hiddenColumns`, which persists; File name is always shown. Capture marker is hidden while
  no file in the library has a marker, since files made before the apps
  have none. It names the kind of capture, not the container a file is in (that is `W47.ct-reader-view`'s
  Container column). **Item fields** (W49.reader-item-fields-search, display only; sorts by its text, W49.reader-item-fields-follow) gives the title,
  byline, publication, publication date, kind and recipient place on one line, the user's corrections over page
  2's, from the content index (`IndexedItemFields`); hidden likewise while no file has one.
- **Document viewer:** two `PDFView`s (image left / OCR text right), **independent zoom** per pane,
  draggable gray splitter with center grab handle, **default 2/3 : 1/3** — the split, per-pane zoom,
  and window size then persist as the next viewer's default (DV-1/DV-2; **no** per-document reset).
  `↑/↓` **scroll** the focused pane; `⌘⇧↑/↓` cycle the segment (see §Keyboard). Intelligent copy +
  in-doc Find. Degrades for non-2-page/corrupt.
- **Intelligent copy** (`⇧⌘C`): collapse single newlines → space; blank line = paragraph break (keep);
  de-hyphenate line-end hyphens; works in whichever pane holds the selection. `⌘C` copies verbatim.
- **Options panel (⌘,):** link format, copy-text cleaning, viewer split, nav defaults, list density,
  (see **§Options** below).

## §Keyboard map (one table, `ReaderCommand` in `Core/ReaderCommandTable.swift`)

Every command's name, key and tooltip is written once, in `ReaderCommand` (`W40.reader-commands-table`); the menus
(`ArchiveReaderCommands.swift`), the toolbars, the preview sheet's buttons and the document window read it.
`ReaderCommandTableTests` fails on two commands sharing a key where both answer it (the menu bar together with
each window's own keys), on a menu item whose name or key differs from the table, and on any string in the app's
sources that names a key nothing binds. The page views keep Preview's keys: `⌥⌘2` Show/Hide Thumbnails, one item that
toggles (`W40.reader-thumbnails-toggle`), and `⌥⌘6` Contact Sheet (`W40.reader-page-views`); `⌥⌘1` is free.

*Navigation window*
- `↑/↓` move selection · `⇧↑/⇧↓` extend · `⌘A` select all · type letters/digits = type-select *(native `Table`)*
- `Space` opens a two-up **Preview** when the list has key focus, or use Go ▸ Preview (`⌘Y`).
  `⌘↓`, `⌘O`, double-click, or Return in the list open the selected documents in a document window.
- `⌃⌘P` Tags ▸ Flag as Poor OCR / Remove Poor OCR Flag (the `OCR Poor` tag, through `TagWriter`; W44.reocr-reader)
- `⌘R` Mark Read · `⌘U` Mark Unread · `⌥⌘I` View ▸ Show/Hide Inspector (Edit Info until `W40.reader-commands-table`; `⌘I` is now free, as in Notes, where it is Italic) · `⌘⇧F` Toggle Flag · `⌘Z` Edit ▸ Undo, named for the newest change of the tag ledger (grouped), the viewer's turns and the window's container edits · `⇧⌘Z` Edit ▸ Redo (the newest undo, until a new change; `W40.fix-reader-redo`, `W49.reader-undo-menu-names`); with the caret in a text field ⌘Z / ⇧⌘Z undo and redo the typing instead (`TextUndoGuard`)
- `⌘[`/`⌘]` Go ▸ Back/Forward restore folders, smart folders, Advanced Searches, filters, and selected rows.
  The toolbar's ‹ › buttons and the Mac's three-finger **Swipe between pages** gesture use the same history.
  Typing in one search field makes one visit. Deleted smart folders and folders outside the open archives are skipped.
- `⌘↑` Go ▸ Enclosing Folder goes up one level in the folder tree, or shows the selected file in its folder
  from All Files or search results. When browsing by container filters, it removes the most specific container
  filter and keeps the broader ones.
- `⌘1` focuses the Sidebar, `⌘2` the Document List, `⌘3` the Filter & Search bar, and `⌘4` the open
  Inspector. Find these commands in View. Escape leaves a search or filter and returns to the list with the query intact.
- **Keyboard triage (G4):** `⌥⌘]`/`⌥⌘[` Next/Previous Unread (`⌘]`/`⌘[` until `W40.reader-back-forward`) · `⌘⇧M` Mark Read & Next Unread (mark Read via `TagWriter`,
  then jump to the next `Unread`). Focus-scoped bare-key equivalents fire only when the list has key focus
  (text-field-safe, like `Space`): `]`/`[` = next/previous unread, `\` = mark read & advance. All read-state
  mutation routes through `mark(.read)` → `TagWriter` (undoable); the next/previous math is pure (`TriageNavigation`).
- `⌥⌘C` Copy Link(s) · `⌘⇧L` Copy Archive Link(s) · `⌘⇧R` Reveal in Finder · `⌘⇧O` Choose Archive Folder…
- `⌘L` focus tag filter · `⌘F` or `⌘⌥F` Search OCR text (⌘F is Find… in the document window) · `⌘⇧K` Clear All (every filter and search; inside a smart folder, back to its own rules). Each filter chip's ✕ and the OCR box's ✕ clear just that one
- `⌃⌘S` Show/Hide Sidebar · `⌃⌘T` Show/Hide Tag Cloud (View menu, this window only). ⌃⌘S is the Mac's sidebar key;
  they were `⌥⌘S`/`⌥⌘T` until `W40.fix-suite-shortcuts`, and ⌥⌘T is the Mac's Show/Hide Toolbar
- Return is enabled by default for the document list. Settings ▸ File list can turn it off.
- `⌘⌥R` Rescan Archive Folder · `⌘⌥J` Show JPEG/PDF Image (document window and preview)
- *Menu-only (no shortcut):* Sort by Date/Name/Quality/Read-state · Rename Tag… · Find Similar Tags… ·
  Save Current Search… · Select Document Run
- *Sorting:* each Sort menu item sets that field, then name, both ascending. A column-header click also
  sorts (including Type and Tags, which the menu lacks); a second sort level is set from the header's
  right-click menu (Set as Secondary Sort / Default Sort).
- *Row context menu only (no menu-bar item):* Open in Default App — opens every selected file, read-only.

*Document window* (the **focused pane** carries an accent border; click a pane or switch it with `⌘⌥←`/`⌘⌥→`)
- `←/→/↑/↓` **pan** the focused PDF page, stopping at its edges; a fitted page stays put. In the extracted-text pane, ↑/↓ and modified arrows keep their native text-navigation behavior (W40.fix-reader-doc-keys-focus).
- `←`/`→` **turn the page** when the pan has nowhere to go that way (a fitted page, or a zoomed one at that edge; a held key only pans), from either pane; in the extracted-text pane they always turn. A trackpad scroll that pushes past an edge the page already sat at when it began also turns it (one page per gesture; its momentum is swallowed), as does a mouse-wheel run that starts at one. ↑/↓ only pan (`W40.reader-page-nav`, `PageTurnInput.swift`).
- `⌘⇧↑/⌘⇧↓` previous/next page in the segment (the opened run/selection)
- `⌘[`/`⌘]` Go ▸ Back/Forward through this window's page jumps — a thumbnail or contact-sheet click, a find hit —
  as in Preview; stepping a page is not a jump, and a new jump after Back ends the forward list. The preview sheet
  keeps its own, forgetting places in files a new selection no longer holds. The Mac's three-finger
  **Swipe between pages** gesture follows the same history.
- `⌥⌘↑` Go ▸ Show in Enclosing Folder shows the open file in the library. `⌥⌘←`/`⌥⌘→` focus the image or
  text pane in View, and `⌘4` focuses the open Inspector. Escape from Find returns to the reading pane.
- Document windows support native macOS tabs. Go ▸ Previous/Next Document Tab (`⇧⌘[`/`⇧⌘]`) switches tabs.
  The Mac's default Control-Tab and Control-Shift-Tab also work.
- `⌘+`/`⌘−` zoom in/out the focused pane (also `⌘=`, and `⌘↑`/`⌘↓`, answered by the panes since a menu item
  holds one shortcut) · `⌘0` fit the focused page · `⌥⌘0` reset the split to the saved default (not
  necessarily ⅔) and fit both panes. On a single-page PDF the text pane is the page's text layer as plain
  text, and its zoom is the text size (`DocumentViewerModel.textScale`, persisted; `W40.fix-reader-text-zoom`:
  a PDF zoom never reached it). The toolbar has Zoom Out / In Image (magnifiers), Smaller / Larger Text
  (text-size glyphs) and Reset Zoom (`⌥⌘0`), disabled while both pages already fit at the normal text size
  (`DocumentViewerModel.zoomIsDefault`); there are no per-pane Fit buttons (`W40.fix-reader-doc-toolbar`)
- `⌃⌘L`/`⌃⌘R` Document ▸ Rotate Left / Right, and Reset Rotation (no key), in the document window and the preview
  sheet, with toolbar buttons in both (`W40.reader-view-rotate`; Preview's `⌘L`/`⌘R` are Focus Tag Filter and Mark
  Read here, so the turn adds ⌃). A turn is a view of the image page, PDF or JPEG original alike, with its text layer,
  find highlights and selection turning with it; the OCR text page is not turned. The file is never changed: the
  pane turns its private copy of the page (`PDFPaneController.show`). The turn is remembered per file and image page
  in `PageTurnStore`, a `page_turn` table in the library index's database (`library-index-v1.sqlite3`; deleting
  that file forgets the turns), with the file's size and modification time, so a rewritten file shows upright again.
  Upright (four turns, or Reset Rotation) deletes the row. Each row is a page the Processor left sideways
  (`W46.rotation-default`), so `PageTurnStore.turnedPages()` can later serve as rotation truth. Unit tests keep turns in memory by default.
  App launches from VM tests use a scratch database.
- Paging back opens a page where the reader left it (`W40.reader-page-position-memory`): each pane's
  `PDFPaneController` notes the region seen on each page as it scrolls, by file, pair and (image page) turn, and
  reapplies it when the page's fresh view is shown. In memory for the window's life only; a page not seen yet, or
  seen fitted, opens at its top. The preview remembers nothing.
- `⌃⌘I` View ▸ Invert Image Colors, with a toolbar button in the document window and the preview sheet
  (`W40.reader-image-invert`): the image page, PDF or JPEG original, and the thumbnail and contact-sheet tiles are
  drawn dark, the paper near black and the ink near white; the OCR text page is not changed. A smart invert on sRGB
  values with levels first (`DarkPageImages`: 0.22…0.78 stretched, the lightness turned with the hue kept, the result
  held in 0.10…0.88), chosen over a dimmed view on corpus pages because dimming halves the contrast and leaves the
  paper the brightest thing on screen. The pane is a Core Animation filter on its PDFView, so the file, Copy Image and
  the selection's text are untouched; the tiles draw a filtered bitmap. Each window remembers it, as it does the
  thumbnails (`ar.doc.invertImages`, `ar.preview.invertImages`).
- `⌘C` copy verbatim — the standard **Edit ▸ Copy**, from whichever pane holds the selection (plain text;
  disabled with nothing selected; a focused text field such as the find bar copies its own text) · `⇧⌘C`
  Edit ▸ Copy Cleaned for Prose (intelligent; Copy Link(s) uses `⌥⌘C`); it also starts a
  paragraph where the OCR left no blank line but the page's line boxes show one (Options toggle). Since
  `W48.reader-copy-shortcut` there is no second `⌘C` on the Document menu: it matched before Edit ▸ Copy
  and copied the PDF selection with the caret in the find field
- `⌥⌘L` Edit ▸ Copy Archive Link to This Page (`⌘L` and `⌘⇧L` are the nav window's). Both copies of what is
  on screen sit under Edit, beside Copy, since `W40.fix-reader-edit-menu-copy` (they were under Document)
- `⌘F` find in the open document(s) · `⌘G`/`⇧⌘G` next/previous match (highlight-all, wraps, "N of M" across open docs)
- The **Tags** menu acts on the file the window shows (`W40.fix-reader-menus-follow-window`): `⌘R`/`⌘U`, `⌘⇧F`, and `⌘⇧M`; View ▸ Show/Hide
  Inspector (`⌥⌘I`) opens the right-hand Inspector on this window's open file. `⌘⇧M` marks it Read and moves on to
  the window's next Unread file. `⌘Z` undoes the newest change on the shared ledger, which may be on another file,
  so the status line names it; the focused find field disables it and `TextUndoGuard` protects typing in inspector fields. `⇧⌘Z` redoes the
  same way. Rename Tag… and
  Find Similar Tags… open over the navigation window. Hide Sidebar / Hide Tag Cloud are not listed here.
- `⌘,` Options (both windows)

*Preview sheet* (opened by `Space`/`⌘Y`)
- `↑/↓` previous/next file in the list (nav selection follows) · `←/→` cycle within a multi-file selection ·
  `⌘C` (Edit ▸ Copy)/`⇧⌘C` copy verbatim/cleaned · `⌥⌘L` copy the page link · `⌘O` open the full viewer · `Space`/`Esc` close
- `⌘+`/`⌘−` (or `⌘↑`/`⌘↓`)/`⌘0` zoom in/out/fit the focused pane — the image pane on open (since `W26.previewzoom`: the
  sheet's viewer model is published by `NavigationWindowView`, so the Document menu acts on it)
- **No find bar here:** `⌘F`/`⌘G`/`⌘⇧G` are *disabled* in the preview (`DocumentViewerModel.supportsFind`,
  `W26.previewzoom-fu1`) — `⌘O` into the full viewer to search

> **Reconciled with the code, 2026-07-07.** The viewer scheme changed after PLAN was written
> (shipped UI batch #14): `↑/↓` now **scroll the focused page** instead
> of cycling documents; cycling moved to `⌘⇧↑/↓`; zoom was `⌘↑/↓` (`⌘+`/`⌘−` added 2026-11-04); reset is `⌥⌘0` (not
> `⌥⌘=`); `⌘C`/`⇧⌘C` are verbatim/cleaned copy (the owner restored cleaned to `⇧⌘C` on 2026-11-08;
> Copy Link(s) moved to `⌥⌘C`). The document window has **no** Mark-Read (`⌘R`) or
> Copy Link(s) shortcut — those are nav-window only; its page link is `⌥⌘L` (since 2026-11-04).

*Across the suite* (`W40.fix-suite-shortcuts`, 2026-11-06). Shared commands use matching keys, except the
owner’s 2026-11-08 Reader preference for prose copy (`⇧⌘C`) and file links (`⌥⌘C`); the
Mac's standard keys (Edit, Window, ⌘, ⌘W ⌘Q ⌘M ⌘H, ⌃⌘F full screen, ⌃⌘S sidebar, ⌥⌘T toolbar) are left to the
system. `MenuShortcutTests` (Reader and Notes unit bundles) fails on any key two menu-bar commands share. The
Reader's Edit ▸ Undo/Redo are its own, one pair for every kind of change (W49.reader-undo-menu-names; they were Tags ▸
Undo/Redo Tag Change beside the system's); typing in a field takes ⌘Z/⇧⌘Z first (`TextUndoGuard`).

| Command | Reader | Notes | Processor |
|---|---|---|---|
| Choose the archive folder | `⇧⌘O` Choose Archive Folder… | `⇧⌘O` Choose Archive Folder… | `⇧⌘O` Choose Output Folder… |
| Open | `⌘O` Open in Document Window | — (double-click a row) | `⌘O` Add Files… |
| Copy a link to the item | `⌥⌘C` Copy Link(s) | `⇧⌘C` Note ▸ Copy Link | — |
| Its details | `⌥⌘I` Show/Hide Inspector | `⌥⌘I` Show/Hide Inspector (`⌘I` is Italic) | — |
| New | — | `⌘N` New Note · `⌥⌘N` New Extract | — |
| Find | `⌘F` | Edit ▸ Find (system) | — |
| Start / stop the work | — | — | `⌘R` Start Processing · `⌘.` Stop Processing |
| Settings | `⌘,` | `⌘,` | `⌘,` |

Same key, different command, by design: `⌘R` (Reader Mark Read, Processor Start Processing), `⇧⌘C` (Reader Copy Cleaned for Prose, Notes Copy Link),
`⌥⌘C` (Reader Copy Link(s), Notes Inline Code), `⌥⌘0` (Reader reset the split, Notes Body). Each app's own table: Notes
`REFERENCE.md` §Keyboard map, Processor `REFERENCE.md` §Keyboard map.

## §Options (⌘, — `OptionsView`, read via `AppSettings`)

- **Copying links:** link format (`file://` URL · POSIX path · Markdown · HTML) · blank lines between links (0–5).
- **Copying text:** collapse single line breaks → spaces (on) · blank line = paragraph break (on) · rejoin hyphenated line-splits (on).
- **Document viewer:** default split (image %/text %, 0.2–0.8; a splitter drag clamps to 0.15–0.85 and
  saves to the same setting, so the stored value can sit outside the slider's range). Per-pane zoom, split position, and window
  size are **not** toggles — the viewer persists the *last used* value as the next default (DV-1/DV-2).
- **Navigation defaults:** default read-state filter (All / Unread / Read / No read-state).
- **File list:** opt in to opening the selected rows with Return. Return in an editor or a filter still belongs
  to that field.
- **Recently Opened:** the File menu reopens recently viewed documents in the granted archive. An ordinary
  open resumes the last page and scroll position using Reader's local library index. A link to a specific page
  opens at that page. Replacing PDF contents resets the remembered position.
- **File list:** list text size (10–20 pt; smaller = denser rows).

> PLAN's §Options listed controls that did **not** ship as toggles (viewer zoom/fit-mode & reset-per-
> document, "skip OCR header", date-display format, default sort levels, Box/Folder column *as an Options
> toggle* (W18 instead ships it in the native column-header picker), controlled-
> vocabulary restriction, large-edit confirm threshold, animation speed, in-panel archive-root
> management). The shipped panel is the leaner set above; archive roots are chosen via
> File ▸ Choose Archive Folder…, not the Options panel.

## §Edge-case rules — original wording

The rules are in CLAUDE.md §Edge-case rules (authoritative). Original text, with its ledger citation:

- **Not exactly 2 pages / non-PDF / corrupt/encrypted:** probe open + page count; single-pane / "no OCR
  page" state; `PDFDocument(url:)==nil` guarded. **Page count is never a defect signal** — merged >2-page
  PDFs are legitimate (`PDFFormatStatus`); a file is flagged only when unreadable or text-less. Tagged
  non-PDF images stay listed (they carry read-state); the viewer degrades.
- **Neither Read nor Unread:** choose **No read-state** directly from the filter bar or as a navigation
  default in Settings. A year-range result labels whether the document date, Sent With date, or both matched.
- **Read-failure ≠ empty tags:** abort the write (Safety Protocol §3).
- **Duplicate filenames across boxes:** colliding rows show their containing folder as a subtitle
  (`DuplicateNames`); copied link groups carry full paths.
- **Unicode:** normalize (NBSP→space, dash-fold, case/diacritic-fold) for search/type-ahead/sort keys
  **only**; preserve real bytes for display + link encoding.
- **Multiple same-facet date tags** (two Years/Months): deterministic rule + flag ambiguous.
  Moved from CLAUDE.md (W40.token-fix, 2026-12-10), verbatim: `DocumentTags.dateAmbiguities`, shown in the Date cell (mark + tooltip naming the set-aside tag), the ⌥⌘I Inspector, and the Library health popover's Show button, whose filter-bar toggle appears only while on (W40.fix-reader-date-ambiguity, W40.fix-reader-health-counts).
- **Facet-looking subjects** (`1984`, `Q1`, `Read`): heuristics + display-only correction; never affects writes.

## §Decisions — original wording

The decisions are in CLAUDE.md §Decisions (authoritative). Original text:

- **Chronological sort key derived from tags** (universal, medieval-safe, no Processor change);
  creation-date native sort is a deferred bonus.
- **Date Uncertain** sorts by its speculative year, rendered *italic* (never dumped to the end).
- **Discovery = owned filesystem truth** over the granted archive root; `LibraryIndex` is an OS-SQLite
  warm cache, FSEvents supplies live dirtiness, and files tagged `Read`/`Unread` form the visible universe.
  No third-party ORM.
- **Subject filters in the bar all match** (matching any of several tags is an Advanced Search rule, not a
  bar choice: the All/Any picker and its Options toggle went in W40.reader-tag-any-drop, as in Notes; there is
  no NOT); read-state is a tri-state filter; "Mark Read" never adds a read-state token to a marker/neither
  file (hard-coded, not an Options toggle).
- **Facet classification is display/sort/filter only** — never drives a write.
- **Full tag editing is first-class** (single + group), always via `TagWriter`; free-form subjects with
  autocomplete + the similar-tags finder (`TagSimilarity`) to curb fragmentation; case variants are one
  tag (SPEC rule 4), so a typed "lincoln" is written as the library's "Lincoln".
- **Reading/grouping is user-driven manual multi-selection** — the app never auto-groups; segment
  awareness is opt-in convenience that degrades silently when the classification is absent.
- **Full-text OCR search is in v1** via the app's content index (not Spotlight content indexing) + in-doc `⌘F`.
  It matches the OCR text only, not file names. Results are **bm25 relevance-ranked** and auto-refreshed when
  an index pass completes. The nav list auto-selects a `.relevance` sort during an active query.
- **Smart folders are a scoped root** — selecting a saved search enters a base scope (the visible
  universe); user filters layer on top (AND); Clear All resets the user layer to neutral (back to the base
  set, not the whole root); selecting a folder / All Files exits the scope. Scope persists across
  relaunch. `LibraryFilter.effective(base:user:)` merges for Save/summary.

## §Decisions — history of the sandbox decision

The decision itself is in CLAUDE.md §Decisions. Original wording and the 2026-08-07 correction:

- **v1 sandboxed** to a granted root; non-sandboxed whole-Mac search is long-term (behind a `FileAccessProvider` abstraction).
  - **SUPERSEDED 2026-08-07 (`W26.docs`, following the `W26.walk2` de-Spotlighting) — the sandbox decision
    stands, its stated *cost* does not.** That reading was cheap only because whole-Mac was Spotlight's
    `NSMetadataQueryLocalComputerScope`, i.e. free. `W26.walk2` deleted that branch, and the
    `FileAccessProvider` abstraction it leaned on **was never written** (0 references in the tree). Whole-Mac
    is now **new code** — walk N granted roots, merge them, and decide what "the whole Mac" excludes — not an
    entitlement flip. **v1 stays sandboxed to one granted root**; treat whole-Mac as an unbuilt feature with a
    real cost (`POTENTIAL_FEATURES.md`), not a config toggle.

## Implementation map (shipped)

`macOS/Sources/ArchiveReader/`
```
ArchiveReaderApp.swift        @main; two scenes (nav Window + document WindowGroup) + Settings (⌘,).
ArchiveReaderCommands.swift   Menu bar (File · Selection · Tags · Sort & Filter · Document). Menus are
                              the SINGLE source of the keyboard shortcuts (toolbars don't re-declare
                              them); commands act on the focused window via @FocusedObject.
Core/                         UI-free Reader-local domain (shared tag/PDF facets now live in ArchiveCore — see below):
  TagWriter.swift             Reader's DELTA ADAPTER over `ArchiveCore.CoordinatedTagWriter` (the shared
                              write choke-point). TagDelta{add,remove,color}; apply()/setReadState()/batch;
                              trustworthy-read guard; multiset+label+bytes verify; label-only .restoreLabel
                              inverse undo. Every verified write is recorded in AuditLedger.
  AuditLedger.swift           Safety §12 append-only JSON-lines record of every tag write (container,
                              never the archive); @TaskLocal group per action, `undoes` on undo;
                              reconstructs the latest 100 groups for durable inverse-delta undo.
  TagBatch.swift              W49.reader-batch-writes-async: a bulk Mark/edit/rename/undo/redo of more than 8 files runs
                              off the main actor — per-file lanes (one path or inode = one lane, in order), at most
                              4 at a time, the ledger context a task-local, Cancel before each lane's next file.
  PoorOCRFlagGuard.swift      W44.reocr-reader: a TagWriter write whose delta names `OCR Poor` runs the shared flag
                              protocol (lock before coordination, begin, write, commit what reads back;
                              `SPEC/improve-ocr.md` §3); the ledger line carries the record (`Entry.flag`).
  ImproveOCRSupport.swift     The Reader's own security-scoped connection to the shared folder (store ID checked on
                              every use) + `ImproveOCRArchive`: a file's archive = the nearest marker above it.
  ImproveOCRHandoff.swift     The archiveprocessor://improve-ocr link: inline ≤ 8 files, else a staged manifest
                              (inode, size, SHA-256). Reads files to hash them; writes nothing in the archive.
  ImproveOCRReceiptInbox.swift The Processor's receipts → which granted-root file to re-index; seen IDs in defaults.
  (TagSimilarity.swift moved to ArchiveCore `Tags/` in W40.tag-rename-suite, shared with Notes.)
  LibraryFilter.swift         LibraryFilter (Codable, incl. pathPrefix folder-scope) + LibrarySort
                              (decorated: Int key columns, paths ranked only for full ties).
  ContainerCatalog.swift      W47.ct-reader-view: each listed file's container (box, folder, collection…) from the
                              container files, the nearest level map and standard names under the archive's main
                              folder (read through ArchiveCore's ContainerLookup, which Notes shares), resolved by ArchiveCore's ContainerResolver; the column cell, facet values and
                              the Inspector's detail with each value's FieldStatus. Read only, built off main.
                              Its rows (with each facet's folded key) answer Advanced Search's Container rule
                              through RuleContext.containers; a rebuild whose values changed recounts the smart
                              folders that test one (W47.ct-reader-facet-rules).
  ContainerEdits.swift        W47.ct-reader-edit: the editor's edits worked out purely on a container file: where an
                              edit goes (target), set, set for selection (splits runs), standard names.
  (ContainerLevelsDraft)      The level map as the sheet edits it: pre-filled (ContainerLevelMap.prefilled), examples
                              per level, workflow folders and what their contents are, a preview; tied to its tree.
                              In ArchiveCore's Containers/ since W47.ct-processor-intake, shared with Process Files.
  CollationRanks.swift        localizedStandardCompare ranks cached across sorts, + UTF8Key (byte-
                              keyed hashing; String normalizes non-ASCII on every hash).
  ReaderStages.swift          os_signpost intervals (`com.archivereader.app`/`Stages`) around the stages one
                              change sets off, + the at-size lane's per-stage recorder (W40.reader-scale-measure).
  ArchiveFile.swift           A nav-row record (url identity + native-UTF-8 path/name + parsed tags).
  DuplicateNames.swift        Pure detection of rows sharing a base filename + containing-folder
                              disambiguator (display aid only; never writes).
  LibraryChangeSignature.swift Pure order-independent change-signatures (paths / DISTINCT-subject union /
                              match-facets) that gate NavigationModel's cache rebuilds. Subjects sig is
                              over the union (NOT the multiset) so even-count edits can't XOR-cancel.
  FileLink.swift              LinkFormat + FileLinkFormatter (percent-encoding; HTML-escaped).
  CopyTextCleaner.swift       Intelligent copy (de-hyphenate; paragraphs, list items with levels and
                              headings from line boxes, or the text's lines; capitals title-cased via
                              ArchiveCore TitleCase; refuses any result whose letters differ).
  DocumentRuns.swift          Pure run detection (Start + Continuations) for opt-in run selection.
  TriageNavigation.swift      Pure next/previous-unread selection math (skip read, wrap/stop) for G4
                              keyboard triage; touches no file — the caller writes via TagWriter.
  NavigationHistory.swift     Back/Forward lists (record on leaving, branch drops forward, skip gone places)
  AppSettings.swift           UserDefaults-backed option accessors the models read at point of use;
                              hidden list columns (`ar.hiddenColumns`, every column shown by default).
  DisplayCalendarPreferences.swift  W24.cal1-reader: Options ▸ Dates switch (off by default), each
                              document's display calendar (UserDefaults, root GUID + relative path), and
                              the Date column text in it. Display only: sort/filter/tags keep ISO; container identity works before a link copy.
Search/                       Discovery + disposable caches (never the corpus):
  ArchiveLibrary.swift        Warm-cache publication, background revalidation, honest health/absence,
                              verified-write ordering, and FSEvents merge for one granted root.
  LibraryIndex.swift          System-SQLite discovery cache: raw tags, stat/ctime fingerprint, dataless
                              state, byte-exact root/path identity, verified rows + scan provenance.
  PageTurnStore.swift         The viewer's page turns (W40.reader-view-rotate), a `page_turn` table in the
                              library index's file on its own connection; never the archive file.
  LibraryScan.swift           Dedicated-thread full and fingerprint-diff passes; real monotonic progress.
  CorpusWatcher.swift         FSEvents exact/subtree/root recovery; byte-exact coalescing + path reads.
  RootFolderStore.swift       Security-scoped root bookmark; read-only adoption, identity creation only
                              on archive-link copy; container-only display preference identity.
  RecentArchiveFolders.swift  File ▸ Open Recent's folders (ar.recentArchiveFolders): path + security-scoped
                              bookmark, newest first, 10 at most; reopened through `RootFolderStore.setRoot(bookmark:name:)`.
  ContentIndex.swift          SQLite FTS5 actor (import SQLite3) — full-text + classification; open() is
                              ALL-OR-NOTHING (setup failure ⇒ discardHandle + db = nil) (W23.m9). Keeps page
                              2's item fields and the user's corrections (`files.header_fields`/`user_fields`,
                              FTS `fields`, searched with the body: W49.reader-item-fields-search).
  IndexedItemFields.swift     A file's item fields as the index keeps them; the Item fields column's text.
  SidecarStamp.swift          The JSON sidecar's stamp (where, mtime ns, size, inode) the index keeps beside
                              its names (`files.sidecar_stamp`, W49.reader-sidecar-names-refresh).
  ContentIndexer.swift        Background (detached) incremental indexing; async search/classification;
                              each pass and each item-field edit (`syncUserFields`) reads the corrections;
                              each pass, and a watched `.json` write (`syncSidecarNames`), reads a sidecar
                              again whose stamp changed, without extracting the text again;
                              publishes `Failure` (unavailable/incomplete) → amber status-bar line (W23.m9).
  PDFTextExtractor.swift      PDFKit text + Classification-line extraction (guards corrupt/non-PDF).
  FlagStore.swift             Per-file flag in UserDefaults (outside the corpus); notes are Archive Notes' job.
  SavedSearch.swift           Named filter+FTS query (smart folders), UserDefaults-persisted.
Views/
  NavigationModel+Containers.swift  W47.ct-reader-view: one catalog build at a time off main.
                              Filters ▸ Containers and File ▸ Container Levels… open the selected
                              folder's governing map. Save rechecks the scope and writes the stamped map file
                              (`ContainerFileStore.writeLevelMap`).
  ContainerFacetValuesView.swift  W49.reader-facet-list: the searchable, counted values in the Containers popover
                              and in Advanced Search, narrowed by the other facets.
  NavigationModel+Zotero.swift  W47.ct-zotero: Selection ▸ Export ▸ Export to Zotero… — one CSL-JSON file (ArchiveCore
                              ZoteroExport) from the Container column's values, the tags, the page-2 header and the
                              sidecar, read off main; saved where the user picks, never inside the archive folder.
                              W47.ct-zotero-tags: Selection ▸ Add to Zotero sends the same items with the subjects
                              as tags to the running Zotero (ArchiveCore ZoteroConnector, 127.0.0.1 only; the
                              network.client entitlement is for this alone).
  NavigationModel+CatalogueExport.swift  W49.storage-export: Selection ▸ Export with Catalogue Records… — the
                              selection's PDFs and companions, with the split owners and members, enclosure owners,
                              preserved originals and folder records they need, into a new folder outside the archive
                              (ArchiveCore CatalogueExport, off main; all or nothing). Catalogue folders only.
                              W49.storage-export-share: Selection ▸ Export Sharing Copy… is the same export with
                              derived records that leave out read state, flags, colour, quality and checks.
  NavigationModel+ContainerEdits.swift  W47.ct-reader-edit: each edit read fresh, worked out and written off main
                              with the read's stamp (ContainerFileStore), one at a time; links inside the tree refused.
                              W47.ct-reader-edit-undo: each edit returns a ContainerUndoStep (what every file held,
                              the stamp of what was written) for the window's UndoManager; set for selection is
                              prepared for every folder, then committed, rolled back on a failed write (commitAll).
  NavigationModel+ItemFieldEdits.swift  W40.reader-item-field-edit: an item field's correction (Change, None, Remove
                              Your Value) read fresh and written off main to the file's folder's
                              .archivesuite/item-fields.json (ArchiveCore UserItemFields, ContainerFileStore), with
                              the container editor's ContainerUndoStep; errors go to the Checks, not the Container.
  FieldStatusSection.swift    The Inspector's Checks (W40.reader-field-status): dates and page-2 item fields with
                              their FieldStatus and Mark checked; each item field's Edit menu and Add Item Field
                              (W40.reader-item-field-edit), the user's value shown checked, page 2's in the tooltip.
  ContainerSection.swift      The Inspector's Container section (FieldStatusRow per value with its Edit menu,
                              disagreements, the folder's warnings), ContainerSelectionSection (set for selection)
                              and ContainerLevelsSheet.
  NavigationModel+TagBatch.swift  W49.reader-batch-writes-async: `runTagBatch` (inline up to 8 files, else `TagBatch` with
                              the status bar's count and Cancel); other tag writes and Undo wait while one runs.
  NavigationModel+SidebarFolder.swift  W49.reader-ux-gaps-small: a sidebar folder's menu — Reveal in Finder, Exclude
                              Folder (ExcludedFoldersStore.placement; a list inside it goes to All Files), Container Levels….
  NavigationModel+ImproveOCR.swift  W44.reocr-reader: Flag as Poor OCR (off the main thread, one ledger group;
                              a stale batch result never overwrites a newer row), Connect Improve OCR Folder…,
                              Improve OCR… (ImproveOCROpener: Launch Services, or the DEBUG recorder), receipts →
                              ContentIndexer.forget + the ordinary pass + `.readerFileContentsReplaced`.
  NavigationModel.swift       Nav view model: filter/sort/selection, folder tree, smart-folder counts,
                              view-state persistence, inline + corpus-wide edits — all via TagWriter.
                              Smart-folder scope: `scope`/`baseFtsPaths`/`applyScope`/`clearUserFilters`;
                              publishes content-index classification for read-only nav-row provenance.
  NavigationWindowView.swift  Results Table (customizable columns), filter bar, sidebar+tag-cloud panels,
                              toolbar, context menus, sheets, header-click sort, focus shortcuts, FlowLayout.
  AppKitTableView.swift       NSViewRepresentable over NSScrollView+NSTableView (the Coordinator is the
                              data source; a new list reloads, and the model's background build makes
                              the id→row index): virtualized rows, 150ms-debounced filter;
                              the Quality column's QualityCellView is the per-file Quality editor (text
                              with a chevron; a plain click opens the popup's menu, AX role popUpButton;
                              no NSPopUpButton per row, W40.fix-reader-quality-popups);
                              the Read column's ReadStateCellView is the per-file read-state editor (a
                              click, made on release inside the cell, switches Unread↔Read once the
                              double-click interval passes; a drag writes nothing; a double-click
                              selects and opens; a right-click sets or clears; it acts
                              on its own file, never the selection; NSTableView takes a press on a plain
                              cell view itself, so ContextMenuTableView hands it on — W40.fix-reader-read-toggle);
                              ContextMenuTableView + ContextMenuActions trampoline to NavigationModel;
                              column tooltips + chooser titles live in `columnDefinitions`; the header
                              menu sets `NavigationModel.hiddenColumns`.
                              Text cells are TintedTextCellView: a `tint` (normal, emphasized) follows the
                              row's selection. Type and Read labels use primary/selected text colours;
                              Unread is semibold (W40.fix-reader-a11y-contrast). ReaderColors supplies
                              adaptive warning ink; a selected warning uses selected text colour.
  TagChips.swift              The File tags chips the Reader draws itself while a row's token field is not
                              being edited: filled with an accent tint on an ordinary row, outlined in the
                              selected-row text colour on a selected one, same geometry in both (NSTokenField
                              tints its tokens with the accent, which on a selected row is the row's own colour,
                              and has no outline style). WrappingTokenField draws them and takes their height;
                              the native field editor draws the tokens while editing.
  SidebarView.swift           Left sidebar: Smart Folders (saved searches) + a navigable folder tree
                              (List(selection:)+OutlineGroup). Durable smart-folder highlight; folder
                              selection exits the scope.
  (inline cells)              InlineEditCells.swift (the SwiftUI cells left from the pre-AppKit table) is
                              gone: DateCell deleted by W40.fix-reader-sent-with-date, ReadStateCell by
                              W40.fix-reader-read-toggle. Dates (incl. Sent-With) are edited in the ⌥⌘I
                              sheet, the one date editor (owner, 2026-10-12); there is no inline date
                              editing in the list. The inline per-row subject editor is AppKitTableView's TagTokenCellView
                              (NSTokenField): autocomplete from the corpus; edit-start-base diff → ONE
                              TagWriter delta; commits the field's tokens on blur — WYSIWYG, so a
                              typed-but-not-Return'd word sticks (owner 2026-07-08). Adds only route
                              through TagWriter, so existing tags never lost. Return with text typed
                              writes and keeps the field (W40.fix-reader-tag-entry); while a cell is
                              edited the list holds its rows and snapshot until the edit ends.
  (ArchiveCoreUI) TagEntry    The tag fields' shared completion lookup (list cell, filter, ⌥⌘I Inspector, Notes'
                              tag field): only leading space is trimmed, so a typed space ends a completion.
                              In `packages/ArchiveCore/Sources/ArchiveCoreUI/TagEntry/` (the UI target; ArchiveCore stays UI-free).
  NavigationModel+TagChanges.swift  The suite's tag change log, the Reader's side: a rename, merge or remove
                              recorded against its ledger group (or catalogue journal operation; one serial queue),
                              Undo/Redo withdraw and restore its entries, other apps' entries offered after a settled
                              scan, a remove applied through `applyTagPlan` (W40.tag-rename-suite, W40.tag-window-reader).
  NavigationModel+TagsWindow.swift  Window ▸ Tags' model over the main archive (built off the main actor with its
                              Find Similar groups), `applyTagPlan` (TagWriter.applyPlan per file, one ledger group; in
                              catalogue mode one journal operation), Show Files (W40.tag-window-reader).
  ReaderTagsWindow.swift      Window ▸ Tags: ArchiveCoreUI's TagsWindowView over the library, Tag Changes from Other
                              Apps as a section, and Edit ▸ Undo for the same library while it is in front.
  TagChangesSheet.swift       Tags ▸ Tag Changes from Other Apps…: Notes' renames from the archive's change log,
                              Apply (the ordinary renameTag) or Skip; withdrawals shown once (W40.tag-rename-suite).
  TagEditorView.swift         Group-aware Inspector editor (⌥⌘I); immutable `targetPaths` protect drafts across selection changes.
                              Under the tags, ArchiveCoreUI's CollectionRecordView shows what produced the selection's
                              collection (SPEC/collection-settings.md; W46.settings-reader-notes), read-only.
  TagInspectorView.swift      Right-hand column for the visible selection or document; keeps drafts while hidden.
                              Equatable, unobserved; `InspectorFeed` follows the model only while shown.
  IndexProgress.swift         The index pass's count, observed only by the status bar's label.
  (ArchiveCoreUI) SubjectEntryField  The inspector's add-a-subject token field, shared with Notes: autocompletes;
                              Return/comma/Tab add and the field keeps no tokens; Close adds what is still
                              typed; a tag typed in full is never filled in with a longer one.
  DocumentTagActions.swift    The Tags menu in the document window: the open file, via NavigationModel's
                              TagWriter actions (`paths:`), checks and undo ledger; no write path of its own.
  OptionsView.swift           Settings form (⌘,), @AppStorage (incl. list font size).
  DocumentViewerModel.swift   Loads the selection; page cycling; focused-pane zoom; plain + intelligent copy;
                              in-viewer find state (⌘F) — scans open docs, drives FindNavigator, applies matches.
  DocumentWindowView.swift    Two-up layout, draggable splitter, per-pane zoom, focus border, ⌘F find bar
                              (highlight-all + next/prev ⌘G/⇧⌘G + "N of M" across open docs).
  PDFPaneView.swift           Read-only single-page PDFView + PDFPaneController (zoom/focus/selection; find
                              highlight reapplied on rebuild, like zoom; a view turn on its page copy;
                              each page's last-seen region, per window).
  DarkPageImages.swift        View ▸ Invert Image Colors (W40.reader-image-invert): the sRGB colour cube, put on
                              the image pane as a layer filter and drawn into the tiles' bitmaps.
  (Core/)DocumentFind.swift   Pure FindNavigator (match list + wrap cursor) + DocumentFindScanner (per-pane
                              findString matches, paired into hits). Backs the ⌘F in-viewer find; unit-tested (DocumentFindTests).
  (Core/)FindWordAlignment.swift  Pairs the two panes' find matches through a word diff of the pages
                              (W49.reader-find-word-align); unit-tested (FindWordAlignmentTests).
  PreviewSheet.swift          Quick 2-up preview (Space): image | OCR text; ↑/↓ browse list, ←/→ cycle.
Info.plist · ArchiveReader.entitlements (sandbox + user-selected + app-scope bookmarks)
```

**`packages/ArchiveCore` (shared Swift package — the safety-critical tag/PDF/link contract).** The domain
types both apps must interpret *identically* now live in one package instead of being duplicated per app
(extracted in the W0 refactor, `49c0162`–`b90800f`): `DocumentTags` (tag→facet parser —
year/month/Day N/decade/quality/read/color/subjects; `sortDate` medieval-safe, `displayDate`,
`dateIsSpeculative`), `TagReading`/`TagEditing`, `PDFFormatStatus`/`ExtractedContent`, `GeneratedTags`, the
tag-entry field both apps' tag editors use (`TagEntry`/`SubjectEntryField`, W40.fix-notes-tag-entry), the
durable-link types (`DurableLink`/`ArchiveLinkPayload`/`RootMarker`), `PDFThumbnailer`/`ThumbnailCacheKey`,
**The Finder-tag write choke-point is `ArchiveCore.CoordinatedTagWriter`**
(`Tags/TagWrite.swift`): Reader's `TagWriter` is a thin *delta adapter* over it and Processor's `MacOSTagger`
is the *fresh-write adapter* — no app calls `setResourceValue` directly, so the coordinated metadata-only
write + verify can never drift between apps. **Build lane:** `swift test` in `packages/ArchiveCore` (its
unit tests); both apps depend on it via `project.yml` (`packages: ArchiveCore` → `path: ../../packages/ArchiveCore`).
A change here is **Tier-2** and must build+test all three apps (Reader + Processor + Notes). SPEC:
[`../SPEC/tag-format.md`](../SPEC/tag-format.md).

UI shipped in two owner-requested batches (Batch 1 refinements; Batch 2: sidebar, smart folders,
item-4 wins, tag rename) — see `git log` for the detail.
Tests: `macOS/Tests/ArchiveReaderTests/` (unit, app-hosted) and `macOS/Tests/ArchiveReaderUITests/`
(XCUITest, off-screen VM only). No count is kept here because it goes stale; `grep -r 'func test'` a
bundle for the current one. `scripts/lint-write-surface.sh`
enforces the write surface across the Reader target **and** `packages/ArchiveCore` (W26.lint);
`scripts/test-lint-write-surface.sh` is its 22-check self-test — it plants violations in a `mktemp` copy of
both trees and asserts the lint fails, because a lint that cannot fail is exactly what this one was.
Build: `xcodegen generate && xcodebuild -scheme ArchiveReader … build/test`.
(Index health, W23.m9: `ContentIndexRecoveryTests` proves `open()` leaves no half-open handle;
`ContentIndexerFailureTests` proves a dead index is *reported*, not answered as "no matches".)

**Visual-render guards (the pixels XCUITest can't see).** `RenderProbe.swift` renders a SwiftUI view
(`ImageRenderer`) or a PDF page (ArchiveCore `PDFThumbnailer`) to real pixels and asserts on them
(`assertRendersNonBlank`, `nonWhiteFraction`, `meanLuminance`); `DocumentRenderGuardTests.swift` guards the
2-page PDF SPEC (page 0 scan / page 1 OCR) headlessly and, for W9.b4, decodes a copied Reader page-link's
PNG to prove it is nonblank — no app launch, no TCC prompt, health-gate-safe. `InkContrast` (same file) is the
WCAG contrast of one ink on one background in a crop; `SelectedRowContrastTests` lays the Read and File tags
cells out in a real `NSTableView` and asserts both read states, the Type/warning inks and every chip clear
4.5:1 in light and dark through active/inactive selection changes, and rejects the old accent-on-selection label.
Reference-image diffs: `SnapshotTests.swift` (swift-snapshot-testing SPM dep; refs in `__Snapshots__/`).
The Tart VM is its reference renderer: it compares there and deliberately skips on the host; see
`ops/gui/README.md` for the guarded guest-only re-recording flow.
Live sighted loop for the running app: `ops/gui/` (`capture-window.sh` + `cliclick`). See `ops/gui/README.md`.

## Stack & Build — detail

The build commands and the sandbox posture rule are in CLAUDE.md §Stack & Build. Original text:

- Swift 6, SwiftUI (+ AppKit where needed), **XcodeGen** (`project.yml` authoritative; `.xcodeproj`
  generated & **gitignored**). PDFKit, CoreServices/FSEvents, system SQLite3, `NSURL` resource values,
  `NSFileCoordinator`.
- Target macOS 14+. Sandbox posture: **v1 sandboxed**, scoped to a user-granted archive root
  (start with the provided test-files folder) via a security-scoped bookmark — OS-enforced
  containment of irreplaceable files. **Non-sandboxed whole-Mac search remains a long-term maybe, but it is
  NOT an entitlement/config change** (corrected 2026-08-07, `W26.docs`): the `FileAccessProvider` abstraction
  this sentence promised was never written, and since `W26.walk2` discovery is a `CorpusWalker` walk of one
  granted root rather than a Spotlight scope. Changing posture means new code — see §Decisions.
- Build: `xcodegen generate` then `xcodebuild -scheme ArchiveReader -configuration Debug build`.
  Per-worktree DerivedData (`-derivedDataPath ./build/DD`) for concurrent agents, like the sibling.

## Archive Suite (long-term convergence with Archive Processor)

> **✅ SHIPPED (2026-07).** This convergence plan is done: the shared domain was extracted to the
> `packages/ArchiveCore` Swift package (W0 refactor, `49c0162`–`b90800f`) and the repos merged into the
> **Archive Suite** monorepo (v1.0.0; de-nesting `7706368`). The staged rationale below is kept as history;
> for the *current* repo layout, build lane, and shared-contract rules see the umbrella
> [`../CLAUDE.md`](../CLAUDE.md) and [`../SPEC/tag-format.md`](../SPEC/tag-format.md).

Archive Reader and Archive Processor are two halves of one offering — the Processor *writes* tags,
the Reader *reads and edits* them — and will eventually ship together as **Archive Suite**. Notably,
Archive Reader realizes several items already on Archive Processor's own `POTENTIAL_FEATURES.md`
(full-text search, filter-by-tag, browse, side-by-side original/OCR view).

**The shared contract is the risk.** Both apps must interpret tags, date facets, quality,
color/markers, the `Read/Unread` convention, and the 2-page PDF + `Classification:` format
*identically* — a divergence would corrupt or mis-read irreplaceable data. That contract is the real
thing to keep in sync — authoritatively in [`../SPEC/tag-format.md`](../SPEC/tag-format.md)
(the Suite-root contract both apps cite; Verified Facts above mirror it from the Reader side).

**Recommended approach (staged, low-risk):**
1. **Now — separate repo, shared contract.** Develop Archive Reader in its own repo with its own
   XcodeGen project, mirroring Archive Processor's conventions (docs, worktrees, tiered review, push
   cadence). Keep all domain logic in a **self-contained `Core/` module** (tag facets, `TagWriter`,
   PDF/classification model, date parsing, link formatting) with **no UI imports**, so it can be
   lifted out cleanly later. Document the tag/PDF contract identically in both repos.
2. **At Reader ~M3 (stable core) — extract `ArchiveCore` Swift package.** Move the shared domain into
   a standalone Swift package; both apps depend on it. This unifies the safety-critical tag code
   (Processor's `MacOSTagger` + Reader's `TagWriter` reconcile into one audited writer) so it can
   never drift. This is the appropriate incorporation point — earlier risks churning an unstable API.
3. **Ship — Archive Suite.** Either a **monorepo** (`Archive Suite/` with `ArchiveProcessor/`,
   `ArchiveReader/`, `ArchiveCore/`, one `bootstrap.sh`, a shared version tag) distributed as two
   apps, or a single app with Process/Read modes. A monorepo is preferred once the package exists:
   one clone, one build, atomic cross-app changes, no submodule friction.

Until step 2, treat the tag/PDF contract as the coupling; keep `Core/` UI-free and package-ready.

## Milestones

Milestones M0–M3 and the High-priority backlog all shipped; the keyboard map, options, edge-case
rules, and decisions are folded into the §sections above. Further ideas live in `POTENTIAL_FEATURES.md`,
open issues in `KNOWN_ISSUES.md`, and the manual smoke test in `SMOKE_TEST.md`.
