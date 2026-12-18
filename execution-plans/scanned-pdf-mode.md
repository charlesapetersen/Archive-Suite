# Scanned PDFs Mode for Archive Processor (`W52.proc-pdf-*`)

<!-- plan-manifest
plan: execution-plans/scanned-pdf-mode.md
closeout: W52.proc-pdf-closeout
items:
  - 1: W52.proc-pdf-kit-surface (DONE)
  - 2: W52.proc-pdf-helper-bundle (DONE)
  - 3: W52.proc-pdf-settings-wizard (DONE)
  - 4: W52.proc-pdf-engine (DONE)
  - 5: W52.proc-pdf-spreads-and-resume (DONE)
  - 6: W52.proc-pdf-ui (DONE)
  - 7: W52.proc-pdf-closeout (OPEN, closeout gate)
-->

**Status:** Approved by owner (2026-12-17), scoped for **1.0** (before retiring standalone Vision OCR in `W42.int-s7-standalone`).
**Queue placement:** `### TIER RC` in `.maintenance/AUTONOMOUS_PLAN.md`, immediately after the current dogfood gate and bug fixes (`W52.proc-agy-refusal-wording`, `W52.proc-cascade-contract-cutoff-calls`, `W50.beta2-proc-dogfood-next-ready`).

## 1. Goal & Why Now

Archive Processor is replacing the standalone **Vision OCR** app (`execution-plans/integration/00-plan.md`), but today Archive Processor's UI and PDF path are oriented around **archival photos** headed for Archive Reader:

- Dropping a multi-page PDF into Archive Processor renders every page to a temporary 2× JPEG (`PDFToImageConverter.renderAllPages`) and—even when *One searchable page where possible* is enabled—hands each page individually to the single-page wrapper `CompressedPage.write`.
- Meanwhile, **the entire Vision OCR 1.16.0 whole-PDF engine already lives in `packages/VisionOCRKit`** (`SearchablePDF.makeSearchablePDF`, `Flattener.swift`, `JBIG2.swift`, `Annotations.swift`, `SearchableWriter.swift`, `Prefs.swift`), and universal `jbig2` and `qpdf` binaries are already vendored in `ArchiveProcessor/macOS/Vendor/release-compression/bin/`.
- Because `SearchablePDF.makeSearchablePDF` is `internal` and only the single-page `CompressedPage.write` is called, Archive Processor bypasses all whole-PDF features: C37 pre-compressed JBIG2 stream reuse (with shared globals), C47 whole-page source-drawing reuse (`JBIG2.textlessCopy`), C29/C43 born-digital page passthrough, crop boxes (C23), outlines/bookmarks (C35), printed page numbers/title (C48), annotation transplant (`Annotations.transplant`), object-stream packing (`JBIG2.packObjects`), and the ≥1.25× size-growth note.

Adding a dedicated **Scanned PDFs** mode unlocks the entire existing whole-PDF engine for books, articles, and pre-compressed PDFs (such as Internet Archive scans) while keeping Archival Photos calm and uncluttered.

## 2. Locked Owner Decisions (2026-12-17)

1. **Unified readers (Option A):** Scanned PDFs mode uses Archive Processor's existing configured `PageReader` routes (local MLX models via `LocalModelSupervisor`, cloud/OpenRouter/gateway/subscription CLI readers, and built-in Apple Vision) — never a duplicate local-model path.
2. **Independent preferences + compact setup wizard:** Scanned PDFs keeps its own saved preferences (reader selection, optional per-page-kind routing, destination, format, compression/detail, and extras) separate from Archival Photos mode, while **sharing** existing Keychain API keys, subscription CLIs, gateways, and managed local models. A compact 3-step setup wizard runs on first use (and on demand).
3. **Top-level mode split:** `Archival Photos | Scanned PDFs` at the top of `ContentView.swift`. Inside `Archival Photos`, the existing `Process Files | Live Capture` picker stays unchanged.
4. **Standard searchable PDF — NO PDF/A-2b:** Output standard searchable PDFs (matching Vision OCR 1.16.0). Do not stamp a PDF/A-2b claim onto re-used third-party PDF pages (which may contain non-PDF/A features and would either produce a false claim or force re-rendering).
5. **Extract text stays available:** Support both **Searchable PDF** (default) and **Extract text** (`.txt` / `.json` / `.jsonl`).
6. **Zotero target, zero Archive Reader coupling:** Presume outputs go to Zotero (or a general PDF reader), not Archive Reader. Write **no** Finder tags, no `Unread` stamp, no `PDFHeaderCarrier` XMP headers, no `CataloguePDFIdentity`, no `Preservation/` folders, no document segmentation, and no box/folder review sheets. Users wanting Reader-style handling can still run PDFs through Archival Photos mode.
7. **Expose all built PDF extras for 1.0:**
   - Keep highlights and notes (`Annotations.transplant`, off by default, verified count-and-rect per page).
   - Link printed footnotes/endnotes & link printed contents/indexes (`PDFNoteLinkWriter`, off by default).
   - **Facing-page spread splitting** (in 1.0, reusing `PDFToImageConverter.detectPDFSpreads` / `FacingSpreadReviewView`, off by default).
   - **Mid-book crash-resume / checkpointing** (in 1.0, durable per-page journal, deleted only after verified atomic publish).
   - **Bundle `visionocr-recognise` multi-process helper** (in 1.0, inside `ArchiveProcessor.app/Contents/Resources/visionocr-recognise`).
8. **Standing constraints retained:**
   - **Never use symbol-mode JBIG2 encoding** (owner rule, 2026-11-20; Xerox digit-swapping risk). C37 only *keeps* an existing source stream byte-for-byte after verifying decoded pixels match.
   - **Never foreground Apple Vision's capabilities or limits in UI design** (owner rule, 2026-12-14).
   - **Progressive disclosure** (`CLAUDE.md` §"Progressive disclosure"): zero permanent chrome for unused/off features in either mode.
   - **No migration paths needed** ("no production material yet", 2026-08-01).
   - **Tier-2 review** (adversarial review + scratch-copy tests, never touching the real corpus) for every stage that writes PDFs or checkpoints.

### Deferred to 2.0 (explicitly out of scope here)
- **Annotations on rotated pages:** `Annotations.transplant` safely refuses these today rather than risking silent misplacement.
- **Direct Zotero library sweep / attachment replacement:** Tracked separately in `W49.zotero-library-sweep`.

## 3. Architecture & Seam Rules

- **One way to read a page (`scripts/check-page-reader-seam.sh`):** All non-Vision readers (and single-file Vision reads where appropriate) flow through `PageReaders.reader`. When the user chooses the built-in Vision reader on a multi-file batch where `useHelper` is worthwhile (>1 file, concurrency >1) and `visionocr-recognise` is bundled, `CompressedDocument.write(..., useHelper: true)` invokes the helper process; do not call provider clients' `ocr` directly outside `PageReaders.swift`.
- **One owner of app-managed local models (`scripts/check-local-model-seam.sh`):** Managed MLX models run exclusively through `LocalModelSupervisor.shared.withStage` (one model resident at a time, ≤10 GiB memory ceiling).
- **Streaming memory discipline for large books:** When reading via Option A `PageReader`, render one page at a time inside `autoreleasepool` at the flattener's target DPI (never pre-rendering all 600 pages to 2× JPEGs on disk or in RAM). Skip born-digital passthrough pages (`Flattener.digitalPageRoutes`) before running OCR.
- **Handwritten pages inside a PDF:** When a reader/classifier marks a page handwritten, pass an optional `textPages` entry into `SearchablePDF.makeSearchablePDF` so `SearchableWriter.insertTextPages` inserts the readable text page after it via `qpdf` without discarding the original image compression (matching the existing `handTextPage` mechanism).
- **No inline `#if DEBUG` `*TestDriver.swift` sprawl:** Put new unit tests in `packages/VisionOCRKit/PackageTests/VisionOCRKitTests/` and `ArchiveProcessor/macOS/Tests/ArchiveProcessorTests/` (`W49.proc-arch-review` class 4).

## 4. Stages & Tracker Items

Dependency graph:
```
W52.proc-pdf-kit-surface ──┬──> W52.proc-pdf-settings-wizard ──┐
                           └──> W52.proc-pdf-engine ───────────┼──> W52.proc-pdf-spreads-and-resume ──┐
                                                                                                      ├──> W52.proc-pdf-ui ──┐
W52.proc-pdf-helper-bundle ───────────────────────────────────────────────────────────────────────────┴──────────────────────┴──> W52.proc-pdf-closeout
```

| # | Tag | Effort / Risk | Lane | Blocked on | Deliverable |
|---|---|---|---|---|---|
| 1 | `W52.proc-pdf-kit-surface` | S · Tier-2 | `core,processor-ocr` | — | Public `CompressedDocument` façade over `SearchablePDF.makeSearchablePDF` + `Prefs.Snapshot` / `RunControl` / `digitalPageRoutes` / `textPages` + extract-text helper |
| 2 | `W52.proc-pdf-helper-bundle` | S | `processor-macOS` | — | Build, copy, and sign `visionocr-recognise` into `ArchiveProcessor.app/Contents/Resources/` |
| 3 | `W52.proc-pdf-settings-wizard` | S-M | `processor-views` | `kit-surface` | Independent `ScannedPDFSettings` store + compact 3-step setup wizard |
| 4 | `W52.proc-pdf-engine` | M · Tier-2 | `processor-ocr` | `kit-surface`, `settings-wizard` | `ScannedPDFProcessor` coordinator (Option A readers, passthrough skip, text extraction, note links, safe atomic publish, `before → after` sizes & notes) |
| 5 | `W52.proc-pdf-spreads-and-resume` | M · Tier-2 | `processor-ocr` | `engine` | Facing-page spread splitting (temp split PDF, unsplit pages copied via `qpdf`) + durable per-page crash-resume checkpointing |
| 6 | `W52.proc-pdf-ui` | M | `processor-views,gui` | `settings-wizard`, `spreads-and-resume` | Top-level `Archival Photos \| Scanned PDFs` picker + calm `ScannedPDFView` (zero archival-photo chrome) + VM verification |
| 7 | `W52.proc-pdf-closeout` | S · Tier-2 | `processor-ocr,gui` | `helper-bundle`, `ui` | End-to-end scratch verification (size parity, annotations, helper parallelism, resume, spreads, no PDF/A-2b), Release build check, docs sync |

### Stage 1 — `W52.proc-pdf-kit-surface`
- Add `packages/VisionOCRKit/Sources/VisionOCRKit/CompressedDocument.swift` (sibling to `CompressedPage.swift`) exposing:
  - `CompressedDocument.write(file:output:rebuild:rebuildMode:password:options:control:useHelper:lines:inkBoxes:textPages:progress:report:)` wrapping `SearchablePDF.makeSearchablePDF` (never writing `pdfaid` XMP).
  - Structured result/notes payload carrying `usedJBIG2`, `shrunkTextPageNote`, `digitalTextPageNote`, `passedThroughNote`, `unreadLineNote`, `modelFallbackNote`, and `beforeBytes` / `afterBytes`.
  - `CompressedDocument.hasEmbeddedText(in:password:)`, `CompressedDocument.digitalPageRoutes(in:password:)`, `CompressedDocument.extractText(from:to:format:password:options:control:progress:)`.
  - `CompressedDocument.isHelperAvailable` (`Runner.bundledTool(Recogniser.helperName) != nil`).
- Expose `RunControl`, `Flattener.Mode`, `Prefs.PhotoDetail`, `Prefs.ImageDetail`, `Prefs.Preset`, `Prefs.TextFormat`, and explicit `public` accessors/factory on `Prefs.Snapshot` starting from `Prefs.Snapshot.defaults` (no implicit `UserDefaults` read).
- Extend `SearchablePDF.makeSearchablePDF` to accept optional caller-supplied `textPages` when `lines != nil`, reusing `SearchableWriter.insertTextPages`.
- Expose the flattener's target render helper for a single page so Stage 4 renders pages at the rebuild's own DPI instead of 2× JPEG.
- **Done when:** `swift build -c release --package-path packages/VisionOCRKit`, `./test-smoke.sh visionocrkit`, and new `VisionOCRKitTests` checks pass (covering C29 passthrough, outline/crop-box preservation, C37 stream reuse, and absence of `pdfaid` XMP); Tier-2 diff review clean.
- **Shipped (2026-12-18):** `CompressedDocument` (`write`, `extractText`, `hasEmbeddedText`, `digitalPageRoutes`, `willRebuild`, `rebuildDPI`, `renderPage`, `isHelperAvailable`; `Result`, `TextPage`, `Failure`). The target-DPI render is `renderPage` (media box when the rebuild runs, crop box when pages are kept) with `rebuildDPI`. Host `lines` with no entry for a page are handed in as read and empty; `write` throws on out-of-range or duplicate host keys before anything runs, except for a file it cannot open (locked, damaged, missing), where only non-positive keys throw and the engine reports the failure. `write`/`extractText` refuse an output that is their input (same device and inode, or same real path). `textPageReader` heads the handwritten pages; `passedThroughNote` is its own channel. Stage 4 builds on these names.

### Stage 2 — `W52.proc-pdf-helper-bundle`
- Build `packages/VisionOCRKit`'s `visionocr-recognise` executable product and install it at `ArchiveProcessor.app/Contents/Resources/visionocr-recognise` (where `Recogniser.swift:5038` calls `Runner.bundledTool("visionocr-recognise")`).
- Sign it with the app's identity in both Debug and Release (adding `--options runtime --timestamp` when signing with `Developer ID Application`, matching `ArchiveProcessor/scripts/bundle-compression-tools.py`). Verify Release carries **no** `get-task-allow` or `disable-library-validation` entitlements on the helper or main app.
- Cache the built helper cleanly per architecture/source (no slow full SwiftPM rebuild on every Debug run when unchanged). Match `project.yml` Release `ARCHS` (`arm64`) and host arch in Debug.
- **Done when:** `xcodegen generate --use-cache` + clean Debug & Release builds succeed with no new warnings; `codesign --verify --strict` passes on `visionocr-recognise`; test confirms `CompressedDocument.isHelperAvailable` is true inside the built bundle.
- **Shipped (2026-12-18):** `ArchiveProcessor/scripts/bundle-recognise-helper.py` (build phase "Bundle recognition helper"); the source list is `packages/VisionOCRKit/helper-sources.txt`; `release/audit-macos-app.py` requires the helper. `CompressedDocument.isHelperAvailable` is Stage 1's, so the build phase checks what `Runner.bundledTool` checks (an executable in `Contents/Resources/` with this Mac's slice, which `--version` runs). Stage 7 confirms `isHelperAvailable` in the built app once Stage 1 lands.

### Stage 3 — `W52.proc-pdf-settings-wizard`
- Add `ScannedPDFSettings` (in `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Settings/ScannedPDFSettings.swift` or `ProcessorCore`), persisted under its own dedicated `DefaultsKeys` entry (JSON `Codable`) — completely isolated from Archival Photos' `DefaultsKeys` and `SettingsLayers`.
- Reuses Processor's existing Keychain credentials, subscription CLI config, gateway config, and `LocalModelSupervisor` installed models.
- Fields: reader selection (plus optional per-page-kind overrides; fresh default prefers installed local reader, else built-in), `outputMode` (`.searchablePDF` / `.extractText`), `textFormat` (`.txt` / `.json` / `.jsonl`), `besideOriginal` (`true`), `outputFolderBookmark` / URL, `openWhenDone` (`false`), `rebuildImages` (`true`), `warnDigitalText` (`true`), `useJBIG2` (`true`), `photoDetail` (`.balanced`), `imageDetail` (`.sixth`), `rebuildMode` (`.auto`), `joinHyphenated` (`true`), `preserveAnnotations` (`false`), `linkPrintedNotes` (`false`), `linkPrintedNavigation` (`false`), `splitFacingSpreads` (`false`), `facingSpreadOrder` (`.leftToRight`), `concurrency` (bounded `1...Prefs.maxConcurrency`), `hasCompletedSetup` (`false`).
- Support applying the 4 `Prefs.Preset` bundles (Book scan, Newspaper, Typescript, Photos) by writing the visible fields and returning the human-readable list of changed settings.
- Build a compact 3-step `ScannedPDFSetupWizard` (1: Reader choice, 2: Destination & format, 3: File size & extras) reusing Processor's existing measured-route display where applicable and plain historian language throughout.
- **Done when:** Unit tests verify round-trip persistence, preset deltas, and zero mutation of Archival Photos settings; Tart VM render/XCUITest verifies the 3-step wizard completes and persists.
- **Shipped (2026-12-18):** `ScannedPDFSettings` / `ScannedPDFSettingsStore` (`DefaultsKeys.scannedPDFSettings` JSON), `ScannedPDFSettings+Readers.swift` (`freshReaderTag`, `ScannedPDFReaderSection`), and 3-step `ScannedPDFSetupWizard` (`FormDisclosure` for "More options", edits a copy and saves on Done only). Verified by `ScannedPDFSettingsTests` (10/10) and Tart VM `ScannedPDFSetupWizardUITests` (2/2, screenshots inspected). Stage 4 & Stage 6 build on these types.

### Stage 4 — `W52.proc-pdf-engine`
- Add `ScannedPDFProcessor` (`@MainActor ObservableObject`) and `ScannedPDFJob` in `ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/ScannedPDF/` (or `ScannedPDFProcessor.swift` + `+Extract.swift`).
- Pipeline per file:
  1. Expand dropped folders, filter to supported extensions (`.pdf`), dedupe by standardized path, record ignored files.
  2. Reserve collision-free destination URL (`<name>.ocr.pdf` beside original, or `<name>.pdf` in chosen output folder; never overwrite source).
  3. If `warnDigitalText` and file has embedded digital text (not purely scanned), surface a pre-run prompt/callback (skip / proceed / remember).
  4. Query `CompressedDocument.digitalPageRoutes` to skip born-digital passthrough pages before OCR.
  5. **Read:**
     - If built-in Vision alone + multi-file batch where helper is worthwhile + `isHelperAvailable`: delegate recognition to `CompressedDocument.write(..., lines: nil, useHelper: true)` (helper-parallel).
     - Otherwise: read non-passthrough pages one at a time inside `autoreleasepool` using `PageReaders.reader` (wrapping managed MLX readers in `LocalModelSupervisor.shared.withStage`), running existing placement/alignment (`TextLayer` / `NewspaperLayout` / `HandPlacer`) and recording handwritten `textPages` where needed.
  6. **Write:**
     - `searchablePDF`: call `CompressedDocument.write` into a scratch path, optionally run `PDFNoteLinkWriter.linkedCandidate` when `linkPrintedNotes || linkPrintedNavigation` is on (preserving JBIG2 streams, outline, page labels, annotations), then atomically publish via verified cross-volume move.
     - `extractText`: write `.txt` / `.json` / `.jsonl` atomically (using `CompressedDocument.extractText` for built-in Vision or formatting collected per-page readings + placed boxes for other readers).
  7. Record `beforeBytes`, `afterBytes`, outcome (`.succeeded`, `.failed`, `.cancelled`), and all engine notes. Support **Cancel** (cancels `RunControl`, killing child process groups) and **Retry Failed**.
  8. **Zero Reader artifacts:** no Finder tags, no `Unread`, no `PDFHeaderCarrier`, no `CataloguePDFIdentity`, no `Preservation/` copy, no PDF/A-2b metadata.
- **Done when:** `scripts/check-page-reader-seam.sh` and `scripts/check-local-model-seam.sh` pass; unit tests in `ArchiveProcessorTests` (using injected fake `PageReader` on scratch PDFs) pass; Tier-2 adversarial review clean.
- **Shipped (2026-12-18):** `OCR/ScannedPDF/ScannedPDFEngine.swift` (`ScannedPDFJob`, `ScannedPDFIntake.collect` with `dev:ino`/canonical dedupe, `ScannedPDFDestination.reserve` with `realpath` + case-folded slot & `sameLocation`, `ScannedPDFEngine.run` with injected `PageReader` + optional `Linker`, lazy destination staging with fixed internal filename, C29 passthrough skip, `.cropBox` extract-text rendering, `publish` with exclusive rename + `EXDEV`/`ENOTSUP` fallbacks), `ScannedPDFProcessor.swift` (`@MainActor ObservableObject`: `add`/`remove`/`clear`/`setPassword`/`start`/`cancel`/`retryFailed`, `DigitalTextChoice` proceed/skip/proceedAll/skipAll, monotonic progress, output-folder bookmark, helper-parallel built-in Vision concurrency), and `ScannedPDFReaderRoute.swift` (`PageReaders.reader` independent of Archival Photos flags, `LocalModelSupervisor.serving.withInstalledStage`, `PDFNoteLinkWriter.linkedCandidate`, Finder reveal). Verified by `ScannedPDFEngineTests` (20/20) + `ScannedPDFSettingsTests` (10/10), seam checks, and Tier-2 adversarial review (3 HIGH + 4 MEDIUM fixed and re-reviewed clean). `pageKindReaderTags` is not consulted yet (`W52.proc-pdf-page-kind-readers`). Stage 6 drives the processor; Stage 5 adds spreads and checkpoints around `ScannedPDFEngine.run`.

### Stage 5 — `W52.proc-pdf-spreads-and-resume`
- **Facing-page spread splitting:**
  - When `splitFacingSpreads` is enabled, run `PDFToImageConverter.detectPDFSpreads(in:order:)` before OCR (and invoke optional UI callback to show `FacingSpreadReviewView` for user confirmation when spreads are found).
  - Build a temporary split-pages PDF: re-render and split **only** the approved spread pages into two pages in `facingSpreadOrder`; splice **unsplit** pages straight from the source PDF via `qpdf` so non-spread pages retain their original streams where possible.
  - Safety guard: if `preserveAnnotations` is on and an approved split page carries reader marks (`Annotations.anyCopiableMark`), refuse that file with a clear explanation rather than dropping/misplacing marks.
  - Report split page count in the file's run notes (noting split pages were re-rendered).
- **Mid-book crash-resume / checkpointing:**
  - Store durable per-file checkpoints under a backup-excluded scratch directory (`~/Library/Application Support/ArchiveProcessor/ScannedPDFCheckpoints_NoBackup/` or `Caches`, marked with `ProcessorScratch.excludeFromBackup` — `_NoBackup` per root `CLAUDE.md` CrashPlan rule).
  - Key each checkpoint by source PDF SHA-256 + byte size + settings fingerprint (reader ID, languages, `splitFacingSpreads` + approved split plan, `rebuildMode`, `joinHyphenated`, `outputMode`).
  - Persist each completed page's reading, placed `Observation` boxes, `inkBoxes`, and optional handwritten `textPage` atomically (append/per-page JSON + manifest).
  - On start (and on opening Scanned PDFs mode), discover unfinished matching checkpoints; skip already-journaled pages on resume; invalidate/clean stale checkpoints when the source file or settings fingerprint changed (and prune abandoned checkpoints >30 days old).
  - **Delete a file's checkpoint only after verified atomic publish succeeds.**
- **Shipped (2026-12-18):** `OCR/ScannedPDF/ScannedPDFSpreads.swift` (`ScannedPDFSpreadPlan` {order, spreads: [{sourcePageIndex, crop}]}, `approving(_:)`; `ScannedPDFSpreads.detect` / `preview` / `writeSplitCopy`) and `ScannedPDFCheckpoint.swift` (`ScannedPDFCheckpointStore.standard` / `open` / `unfinished` / `prune`, `ScannedPDFCheckpoint`, `ScannedPDFCheckpointKey`). `ScannedPDFEngine.Request` gained `spreads` and `checkpoints`; `ScannedPDFProcessor` gained `spreadReview` (`(job, plan) async -> Set<Int>` of zero-based pages to split; nil splits all found), `checkpoints` (default `.standard`) and `unfinishedRuns()` for Stage 6's `Resume unfinished…` notice. Detection runs a page at a time and keeps only each cut (the plan's `detectPDFSpreads` keeps every candidate's image). A file reopened with matching bytes and settings resumes on its own. VisionOCRKit gained `CompressedDocument.hasCopiableMarks` and `TextLayer.Lines: Codable`. Only page-reader runs are journalled: the built-in reader's whole-file recognition has no per-page hook (`W52.proc-pdf-resume-builtin`). Verified by `ScannedPDFSpreadsResumeTests` (8/8, the four checks below) and a same-family Tier-2 review (2 MEDIUM + 5 LOW fixed).
- **Done when:** Deterministic tests prove (a) 2-up spread split produces expected page count/order, preserves unsplit pages, and refuses annotated split pages when `preserveAnnotations` is on; (b) cancelling at page 2 of 4 and resuming skips pages 1–2 and yields an output matching an uninterrupted run; (c) modifying the source PDF or reader setting invalidates the old checkpoint; (d) checkpoint is removed only after verified publish. Tier-2 adversarial review clean.

### Stage 6 — `W52.proc-pdf-ui`
- Update `ArchiveProcessor/macOS/Sources/ArchiveProcessor/ContentView.swift`:
  - Add top-level mode switch: `Archival Photos | Scanned PDFs` (default `Archival Photos`).
  - Keep `Process Files | Live Capture` segmented picker (`ap.mode.picker`) nested inside `Archival Photos`.
  - Keep existing keyboard shortcuts, `onOpenURL` Improve OCR handoff (switches to `Archival Photos → Process Files`), `LIVECAPTURE_AUTOSTART`, and `PROCESSFILES_TESTMODE` working.
  - Keep both modes' in-flight state and file lists alive when switching.
  - On first switch to `Scanned PDFs` (when `!settings.hasCompletedSetup`), present `ScannedPDFSetupWizard`.
- Add `Views/ScannedPDF/ScannedPDFView.swift` (plus compact helper subviews):
  - Calm drop zone + `Choose Files…` / `Add…` / `Clear List` + inline ignored-files notice.
  - Destination bar (`Save beside each original` toggle or output folder chooser + `Open folder when done`).
  - Output picker (`Searchable PDF` / `Extract text` + format picker when `Extract text` is active).
  - Compact reader summary + `Setup…` button + `Options` popover/disclosure (material presets, `Replace old selectable text`, `Ask first if a PDF already has selectable text`, `Make text pages smaller`, `Photo detail`, `Page appearance`, `Join hyphenated words`, `Keep highlights and notes`, `Link printed footnotes and endnotes`, `Link printed contents and indexes`, `Split facing-page spreads` + LTR/RTL order). Password field appears only when a locked PDF is queued or added.
  - `Start` / `Cancel` / `Retry Failed` controls, plus contextual `Resume unfinished…` banner only when a valid checkpoint exists.
  - Per-file rows: status, page-level progress bar, `before → after` size, and expandable/copyable run notes.
  - Reuse `FacingSpreadReviewView` sheet when candidate spreads are found and `splitFacingSpreads` is enabled.
  - **Zero archival-photo chrome** (no tagging, segmentation, box/folder labels, 1.5 MB image target, preservation copy, or archival review sheets).
- **Done when:** Clean Debug build with no new warnings; Tart VM XCUITest / sighted pass verifies mode switching, zero archival-photo chrome in Scanned PDFs, wizard launch & completion, adding a PDF, and toggling options.
- **Shipped (2026-12-18):** Top-level `Archival Photos | Scanned PDFs` segmented picker (`ap.workspace.picker`) in `ContentView.swift` keeping `Process Files | Live Capture` (`ap.mode.picker`) nested in Archival Photos, preserving Improve OCR handoff, shortcuts, and both modes' in-flight state, and presenting `ScannedPDFSetupWizard` on first switch to Scanned PDFs; calm `ScannedPDFView.swift`, `ScannedPDFOptionsPopover.swift`, and `ScannedPDFJobRow.swift` (progressive disclosure, drop zone + Choose Files/Add/Clear, destination bar, Searchable PDF/Extract text + format picker, Options popover with presets and `More options` disclosure, contextual password field on Return/focus loss, contextual `Resume unfinished…` banner, determinate progress, `before → after` sizes, expandable/copyable notes, `FacingSpreadReviewView` sheet wiring, zero archival-photo chrome). Verified by clean Debug build (0 warnings), `ScannedPDF*` unit tests (38/38), seam/lint checks, and Tart VM `ScannedPDFViewUITests` (1/1, 4 screenshots inspected) + `ScannedPDFSetupWizardUITests` (2/2).

### Stage 7 — `W52.proc-pdf-closeout`
- End-to-end scratch verification in the built app (copies only, never touching the real corpus):
  1. Pre-compressed JBIG2 PDF (Internet Archive style) — verify size parity/reduction (C37/C47) and selectable text.
  2. Mixed born-digital + scanned PDF with outline, crop box, and printed page numbers — verify passthrough and metadata preservation, and confirm **no** `pdfaid` XMP.
  3. Annotated PDF — verify `Keep highlights and notes` preserves count/position; verify rotated annotated page refuses safely.
  4. Multi-file Vision batch — verify `visionocr-recognise` helper is bundled and invoked.
  5. Non-Vision `PageReader` — verify independent settings leave Archival Photos settings untouched.
  6. Extract text (`.txt` / `.json`).
  7. Facing-page spread split + mid-book cancel & resume.
- Run `scripts/check-page-reader-seam.sh`, `scripts/check-local-model-seam.sh`, `scripts/lint-release-drivers.sh`, `./test-smoke.sh visionocrkit`, `./test-smoke.sh processor`, and verify a clean Release build (`jbig2`, `qpdf`, `visionocr-recognise` signed, no debug entitlements).
- Update `ArchiveProcessor/REFERENCE.md`, `README.md`, and `ArchiveProcessor/KNOWN_ISSUES.md` (with dispositions for rotated-page annotations and `W49.zotero-library-sweep`). Delete this plan file in the closeout commit once all children are done.
