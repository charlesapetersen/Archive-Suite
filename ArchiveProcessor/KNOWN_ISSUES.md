# Known Issues (deferred)

Tracked bugs we've chosen to come back to later. Each entry has enough context to resume cold.

## FIXED (2026-12-19) — OCR language hints, retries and mixed-PDF recovery

- A language hint alone keeps image post-correction active when the run enables it. A custom OCR instruction still disables correction for a fresh run.
- Original reader and automatic busy-reader retries reuse the run's hint, custom instructions and image size. Improve OCR uses the configured custom instructions and resolves the language hint for each file's collection.
- A resumed mixed-PDF run keeps its saved prompt even if the reader languages have changed in Settings. See W49.proc-s365-verify (S-365–S-367).

## FIXED (2026-12-19) — Newspaper layout could run beside a resident local model

- Newspaper layout now waits for the managed local-model process to exit before starting its own detector. Process Files, Live Capture, Batch prep, Re-OCR and Scanned PDFs share that coordination (accepted: fixed by W49.proc-s364-verify, S-364).

## FIXED (2026-12-19) — Scanned PDFs offered runs with unavailable readers

- Start, its keyboard shortcut and Retry Failed now stop when a selected reader is unavailable. The warning points to
  Setup for the default reader and to Options › Reader by page kind for an override.
- Making an override the default removes that override. Changing the default again also clears redundant entries
  saved by older builds, so a hidden override cannot silently return.
- The open workspace and Setup wizard refresh their reader choices when custom models, the OpenRouter listing or the
  gateway display name change. [Verification for S-370–S-372](../verification/evidence/processor/W49.proc-s370-verify.md).

## FIXED (2026-12-19) — Scanned PDFs resume and overlapping runs

- A changed reader-language hint now starts a fresh reading with prompt-based readers. Older journals from those readers did not record the hint and may require one fresh run. Built-in Vision can still resume its earlier readings when this setting changes (accepted: fixed by W49.proc-s361-verify, S-361).
- Scanned PDFs windows wait for the cleanup of abandoned split copies before they start processing. Starting another window while a run is active keeps its split PDF available (accepted: fixed by W49.proc-s361-verify, S-362).
- Built-in Extract text reads one PDF at a time within each run. Separate copies with identical bytes keep independent resume progress. If two windows run the same source path, the second can process it while the first keeps ownership of its journal (accepted: fixed by W49.proc-s361-verify, S-363).

## FIXED (2026-12-19) — Scanned PDFs saved incomplete OCR progress

- Cancelling could save a partially recognised Vision page in a searchable PDF's resume journal. Retrying then reused the incomplete text. The in-process reader now checks for cancellation before handing a page to the journal.
- A failed built-in Vision read could appear as a blank page in a successful export. The file now reports the failed page, keeps earlier completed pages for retry, and publishes only after the read succeeds. A page Vision successfully reads as blank still counts as complete.
- Per-page-kind Vision reads and the Vision pass that places another reader's text now see the run's cancellation signal. Incomplete line placement is discarded before saving the page for resume. Journals written by older builds may still contain incomplete pages. See W49.proc-s358-verify (S-358–S-360).

## DEFERRED TO 2.0 (2026-12-18) — Scanned PDFs mode: rotated-page annotations and direct Zotero library sweep

- **Annotations on rotated pages:** When *Keep highlights and notes* (`preserveAnnotations`) is enabled in Scanned PDFs mode, `Annotations.transplant` refuses PDFs carrying copiable marks on rotated pages (and split facing-page spreads carrying copiable marks) rather than risking silent misplacement (accepted: owner decision 2026-12-17, deferred to 2.0; `W52.proc-pdf-closeout`).
- **Direct Zotero library sweep / attachment replacement:** Scanned PDFs mode writes outputs beside originals or into a chosen folder without modifying Zotero's storage directly (queued: W49.zotero-library-sweep).

## FIXED (2026-12-18) — Scanned PDFs: Archival Photos menu commands, quitting mid-run and hidden run prompts

- In Scanned PDFs, Processing ▸ Setup Wizard… opened Archival Photos' setup questions, Import Institutional Compute
  Text… opened its folder picker and ⌘⌥P changed its provider, while ⌘R, ⌘., ⌘O and ⇧⌘O did nothing; quitting
  mid-run quit at once, leaving Vision OCR's reader, jbig2 and qpdf running and the staging folder behind; a run's
  question could appear over Archival Photos from the hidden view (S-340, S-341). Fixed by `W49.proc-s340-verify`:
  the menus act on the mode shown, a quit asks, stops the run and waits for it to clean up, budgeted children are
  adopted on the run's control, and run questions show only in Scanned PDFs (bringing it back when asked). (accepted: fixed history)
- Left over (fixed by `W49.proc-s340-residuals`): Import Institutional Compute Text… is now disabled in Scanned PDFs
  via `.focusedSceneValue(\.canImportInstitutionalCompute, …)`; quitting while both a Files run and a Scanned PDFs
  run work (either Quit Now or Quit When Pages Are Saved) now waits for `ScannedPDFProcessor.stopAllForQuit` to clean
  up its `.scannedpdf-*` staging folder before terminating (`ProcessorQuitCoordinator`); and a Scanned PDFs run
  question asked while an Archival Photos sheet is up now defers and retries once that window's sheet closes
  (`ScannedPDFAttentionGate`). (accepted: fixed history)

## FIXED (2026-12-18) — Scanned PDFs mode cannot resume a file the built-in reader was reading

- Built-in reader runs without the multi-file helper (`useHelper == false`: single-file, concurrency-1, or
  helper-unavailable runs, with a checkpoint store) now read page by page via `ScannedPDFEngine.readBuiltInPage`
  (handing gutter-fitted Vision lines in as host lines to `CompressedDocument.write` and journalling each page through
  `ScannedPDFCheckpoint`), so a stopped or cancelled built-in run resumes at the first unread page
  (W52.proc-pdf-resume-builtin). Multi-file helper runs (`useHelper == true`) keep whole-file helper recognition so
  files continue running side by side. Since W52.proc-pdf-resume-helper every built-in searchable-PDF run, helper or
  not, keeps the engine's own recognition and journals each page as it is finished (VisionOCRKit
  `CompressedDocument.write`'s `onPageRecognised`, `ScannedPDFRecognisedPage`); a stopped run hands the journalled
  pages back (`recognised`) and only the rest are recognised, so a file stopped in a multi-file run also resumes
  alone. Built-in Extract text keeps the page-by-page `readBuiltInPage` journal. Measured: a
  journal save costs 0.35 ms a page against seconds of rendering and recognition (under 0.01%). (accepted: fixed history)

## FIXED (2026-12-18) — Local tagging worker peaked at ~10.2–10.6 GB on a ten-page document

- Qwen3-VL 8B item-field requests peaked at 7.4 GB for one page and 10.2–10.6 GB decimal (9.5–9.9 GiB) at the ten-page
  cap, about 0.35–0.4 GB a page, under `LocalModelSupervisor.memoryCeilingGB` (10.0 GiB) but with active swap on 18 GB
  and other apps to close on 16 GB. Per-image vision encoding, a smaller prefill step and mlx-vlm's 8-bit KV cache do
  not lower it ([measurements](segbench-results/processor-interactive-memory.md)); only a smaller request does
  ([trade-off](segbench-results/item-fields-peak-tradeoff.md)). The owner chose the 6-page cap (2026-12-18, Option 1):
  the on-Mac call now sends the first 4 and the last 2 pages (`ItemFieldExtractor.macHeadPages`; the gateway keeps
  8 + 2). In the app, a real ten-page document's image half peaked at 9,366 MB (8.72 GiB) in a fresh worker, against
  10,596 MB before. A document of six pages or fewer peaks where it did. (accepted: owner call 2026-12-18 — long
  documents' middle pages are no longer read on this Mac; no field verdict changed on the 12 measured documents over
  six pages)

## FIXED (2026-12-18) — The box and folder router could miss a folder label photographed sideways or upside down

- The router read each photo as stored, before orientation runs; on the validation split at 0.03 it kept all 168 box
  and folder photos upright but missed 1 folder label at 90° and 180° and 2 at 270°. Process Files now reads each
  photo at all four turns and flags it on the highest score at 0.04 (Settings › Processing › "Find sideways box and
  folder photos", shown with collection identification, on by default; owner, 2026-12-18). Through the shipped code
  it keeps 168/168 validation and 196/197 test containers whichever way a photo is stored, and flags 361 of 1,485
  validation and 83 of 281 test documents instead of 176 and 67, about 38% more Gemma label reads at the validation
  rates and about 55 ms of router time a photo instead of 20 ms
  ([measurements](segbench-results/box-folder-detector.md#turned-photos-w46p23-box-folder-turned-photos-2026-12-17)).
  (accepted: fixed by W46.p23-box-folder-turned-photos; the extra label reads are the owner's call, 2026-12-18)

## FIXED (2026-12-17) — Review windows kept a PNG copy of every scan they showed

- `ArchiveThumbnail` re-encoded each decoded scan to PNG and kept it beside the bitmap, 7.6 MB extra per scan at the
  3000 px review cap. VM peaks over 40 scans fell from 280 to 217 MB (Segment & Tag) and from 277 to 248 MB (label
  confirmation). No review window retained scans it had passed. The owner's 1.94 GB interactive peak from Round 5 was
  not reproduced. (accepted: fixed by W50.beta2-proc-r5-interactive-memory-followup)

## FIXED (2026-12-17) — Test drivers left empty preference files in ~/Library/Preferences

- The headless test drivers and contracts under `Sources/` named their throwaway `UserDefaults` suites with plain
  strings, so each run left 42-byte `{}` plists in `~/Library/Preferences` even after `removePersistentDomain`.
  They now take their suites from the app target's DEBUG-only copy of `ThrowawayDefaults` (a path in a temporary
  folder), and `ops/test-prefs/lint.sh` checks the driver files. 21 driver scripts run on 2026-12-17 added no
  driver file to Preferences. Two scripts that relaunch the app under a scratch bundle id (`test-local-models.sh`,
  `repro-s052-label-failures.sh`) still leave one `org.archivesuite.test.*` plist each, which the gate's
  `sweep.sh` deletes. (accepted: fixed by W52.suite-test-userdefaults-drivers)

## FIXED (2026-12-16) — Complete after active Skip Tagging interrupts the run

- Complete now files the PDFs after Skip Tagging. The saved review keeps the metadata applied before Skip
  and records which documents were skipped so Resume can reuse the readings and decisions. The original
  six-photo failure reproduced twice at `baaa7fae7`. (accepted: fixed by W50.beta2-proc-r5-skip-tagging-review-save)
  [Round 5 VM evidence](../verification/evidence/processor/round5-vm-2026-12-16.md#skip-tagging-and-dating).

## FIXED (2026-12-16) — Setup Wizard time-limit slider fails the 72-hour UI check

- The app slider (`ap.advisor.hoursSlider`, `1...72`, `step: 1`) reaches both bounds on real pointer clicks (`72` at the right end, `1` at the left end); XCUITest's `adjust(toNormalizedSliderPosition: 1)` stopped at `70` on macOS 27's slider thumb geometry. `InteractiveCopyAuditUITests` now clicks the slider track directly and scrolls wizard controls fully inside `scrollView.frame` so the fixed footer does not intercept clicks; `testFirstTimeUserInteractiveCopyAndStateTransitions` passed 1/1 in the off-screen Tart VM (26/26 screenshots verified). (accepted: fixed by W50.beta2-proc-wizard-time-slider-max)

## FIXED (2026-12-16) — Setup Wizard used OCR-only batch times

- Time per page now includes PDF and catalogue output and estimates the automatic stages each reader can run. The Limits page adds 20 GB of model download space and a time slider with exact hour entry. Only parallel Apple Vision reading is adjusted for the Mac’s worker count. The interactive wizard check is part of the combined Round 6 pass. See [Process Files timings](segbench-results/processor-wizard-timing.md). (accepted: fixed by W50.beta2-proc-r6-wizard-estimates)

## FIXED (2026-12-16) — Extra white margins around output photos

Generated image pages follow the oriented photo's shape. Straightening still uses a white canvas that holds
the whole photo. The paired and searchable outputs use the same page geometry. Contents bookmarks strip
leader dots even when OCR reads the same leader as a mixture of periods and ellipses
(W50.beta2-proc-r6-output-page-shape).

## FIXED (2026-12-16) — Process Files repeated document tags on every photo

- The Files pane shows a document’s tags beneath its first photo. The combined Round 6 in-app check covers placement during review and after tagging. (accepted: fixed by W50.beta2-proc-r6-tags-under-first-photo)

## FIXED (2026-12-16) — Sweeping progress bars and a cost estimate in a Live Capture row

- Software preparation, Migration Assistant filing without a total, and uncounted Process Files phases show a spinner. Downloads and processing phases with real counts show a progress bar. Live Capture shows “Reading item fields…” while it reads metadata. The combined Round 6 in-app check will verify these states. (accepted: fixed by W50.beta2-proc-r6-determinate-bars)

## FIXED (2026-12-16) — Setup Wizard feature choices and a slow Stop

- Dates, AI subject tags and collection naming start on in Features. Settings › Output controls rotation review, which defaults to uncertain pages. Settings › General now holds the Setup Wizard card visibility toggle. Stop immediately restores the sample controls while the current file or page finishes in the background. The combined Round 6 in-app check covers these changes. (accepted: fixed by W50.beta2-proc-r6-wizard-features-and-settings)

## FIXED (2026-12-16) — Setup Wizard showed storage advice and reader details out of place

- The materials page drops the cloud-drive storage note, the model setup page describes what each capability does, and Features focuses on feature choices and any pending download. Process Files and its Setup Wizard card list OvisOCR3 by name. The combined Round 6 in-app check will verify the wording on those screens. (accepted: fixed by W50.beta2-proc-r6-wizard-copy)

## FIXED (2026-12-16) — Process Files review windows were hard to resize and inspect

- Box and folder confirmation and collection naming open in movable, resizable windows with saved placement. Collection photos are larger and zoomable. Flagged boundaries has equal photo canvases and individual and shared zoom. Review Rotation shows the starting view as 0°. The combined Round 6 in-app check will verify the window behavior and keyboard hints. (accepted: fixed by W50.beta2-proc-r6-review-windows)

## FIXED (2026-12-16) — Tagging reloaded local models and the document count went backwards

- Process Files groups requests over the full tagging stage. The selected local model reads tags and dates, Qwen3-VL 8B reads catalogue fields from page images, and Qwen3.5 4B reads publication dates from text. The bar advances as segment answers are accepted. Round 6's combined in-app check will time the real batch and verify the bar in the window. (accepted: fixed by W50.beta2-proc-r6-tagging-model-by-model)

## FIXED (2026-12-16) — Local Process Files could read the same labels in several stages

- With label reading and collection identification enabled, the local run identifies and reads label photos before page OCR. Collection naming and filing reuse the early answers. An identical photo can reuse its saved answer on a new run. The combined Round 6 check will measure stage time and Gemma's share of the batch. (accepted: fixed by W50.beta2-proc-r6-label-read-once)

## FIXED (2026-12-15) — A focused health-gate retry could run an old Processor build

- The quit-and-resume retry reused a cached app from before the fixture fix and exited without completing a check. The Processor launch contracts now require one successful build in the current gate invocation. If it fails, the requested contracts report the build failure without launching the cached app. The launch-gate proof covers focused retries, the shared build, and a failed build with a cached app present. (accepted: fixed by gate-fix)

## FIXED (2026-12-15) — Round 5 Setup Wizard could show a stale reader recommendation

- The recommendation follows changes to the subscription allowance, reader choice, model storage and included models. The wizard shows weekly subscription use with time and cost, and scans a chosen model folder for downloads it can reuse. The final step shows the recommended reader for the selected plan, and Process Files lists additional installed readers. (accepted: fixed by W50.beta2-proc-r5-wizard-flow-and-live-strip)

## FIXED (2026-12-16) — Setup Wizard hid page privacy and could ignore a weekly subscription budget

- Limits puts “Keep pages on this Mac” in a banner and defaults it to off when no privacy choice has been saved. With it off, the budget and plan tier affect the recommendation before sign-in. Storage & Connections uses the selected CLI’s estimate and explains how to choose another reader if the subscription is unsupported. The combined Round 6 check will try the flow in the app. (accepted: fixed by W50.beta2-proc-r6-wizard-privacy-and-subscription)
- The weekly allowances the wizard charges subscription plans against (600 / 500 / 700 pages a week for Claude, ChatGPT and Gemini at the low tier, ×5 and ×10; `SubscriptionTier` in `SettingsSolver.swift`) are assumptions with no provider source and no measured owner week. Every share they drive reads "roughly … (assumed allowance)"; only a Claude plan replaces them, with a rate calibrated on the account's own usage. A plan whose tier was not chosen is costed at the low tier (`weeklyRate`), and the wizard selects and shows Low as soon as a weekly budget is set (`SettingsAdvisorSheet`), so the default is a visible answer the user can change. (accepted: labelled assumed on screen and the tier is a visible choice; W46.p24-wizard-estimate-receipts)

## FIXED (2026-12-15) — Round 5 local tagging repeatedly reloaded the same models

- Grouping requests in blocks of eight cut model loads during tagging from 42 to 9 on 50 scans. Processor now releases intermediate page buffers earlier, excludes regenerable scratch folders from backups and logs stage time and peak memory. The windowless test did not reproduce the reported 1.94 GB interactive app peak, and the [measurements](segbench-results/processor-round5-memory.md) still show a 10.15 GB decimal (9.45 GiB) peak for the tagging worker with active paging — `W50.beta2-proc-r5-interactive-memory-followup` then fixed a review-window contributor and found no setting that lowers the worker peak; the worker remainder is tracked as OPEN above. (accepted: fixed by W50.beta2-proc-r5-perf-memory-audit)
- The two 50-scan runs left the same five pages unread (four sparse folder tabs, one sideways index page). (accepted: fixed by W50.beta2-proc-r5-local-pipeline-parity, which turns a page upright before a reader on this Mac sees it and tries each missed page with the other readers on this Mac before reporting it)

## FIXED (2026-12-15) — Improve OCR could report a full disk with space available

- The macOS guest reported zero available for important writes even though the filesystem reported 18.7 GB free. Improve OCR now checks the filesystem's ordinary free-space reading when that estimate is zero. The existing minimum-space and verified-copy checks still apply before replacing a PDF. (accepted: fixed by W50.beta2-proc-dogfood-build-r4)

## FIXED (2026-12-15) — Local box and folder photos reached review without identification

- Process Files runs using a local model with collection identification enabled now use Gemma 3 12B, when available, to propose box and folder types before segmentation review. Confirmed labels reuse their readings. Document boundary proposals are ready when the label review opens, and Done on flagged boundaries continues without a second review by default. Review All Pages opens the full batch when needed. (accepted: fixed by W50.beta2-proc-local-box-folder-and-pipeline-flow)

## FIXED (2026-12-15) — Round 4 OCR retry and flagged-page recovery

- OCR Failures now offers the original route and the other installed or configured readers available to the run. A new choice applies only to the failed files. During the reading pass a failed row shows the actual failure and directs the user to OCR Failures. The flagged-page banner and Inspect sheet open Improve OCR for the filed PDF and preselect the page when the output layout identifies it. (accepted: fixed by W50.beta2-proc-retry-backend-and-improve-ocr)
- LightOnOCR-3 4B can end immediately with zero text. With the pinned 8-bit model and mlx-vlm 0.7.4, a generated page at 48–128 pixels on the long edge stopped after one token. The same page at 2,048 pixels returned the text, and an empty image still stopped after one token at full size. The app and benchmark rendered the same image-only prompt with a 4,096-token cap. The app now tries the full reader resolution once when a reduced image yields an empty answer and names the failure if it persists. The five Round 4 LBJ inputs were not identified in the available run records, so their individual cause and recovery remain unverified. (accepted: measured reproduction and fixed handling in W50.beta2-proc-retry-backend-and-improve-ocr)

## FIXED (2026-12-15) — Round 4 Setup Wizard recommendations and navigation

- The wizard now labels the page estimate, uses the size of a time or cost saving when weighing accuracy, and accepts a weekly subscription percentage for recommendations. It shows a reading estimate for an available reader and uses Qwen3.5 9B for mixed materials when it is the strongest reader within the chosen limits and storage plan. (accepted: fixed by W50.beta2-proc-wizard-r4-polish)
- Storage and connections have their own step before Features, where Dates and Tags can be changed independently. Settings › Advanced opens Batch settings, per-stage models and Range charts directly, and can hide the Setup Wizard card in Process Files. (accepted: fixed by W50.beta2-proc-wizard-r4-polish)
- The Settings ownership check now recognizes Advanced as the home of the Hide the Setup Wizard card toggle. (accepted: fixed by W50.beta2-proc-wizard-live-strip)

## FIXED (2026-12-14) — Dating required a subject-tagging mode

- Dating is a separate choice in Processing settings and the Setup Wizard. Process Files shows both choices. Existing automatic tagging keeps Dating on. The former automatic-date and manual-subject mode opens as Manual with Dating on. Manual and No tagging keep Dating off when they were saved without automatic dates. (accepted: fixed by W50.beta2-proc-split-dating-from-tagging)

## FIXED (2026-12-14) — Setup Wizard skipped Codex setup and offered to install existing CLIs

- Setup Wizard and Settings offer guided setup for Claude Code, OpenAI Codex CLI and the Antigravity CLI (`agy`). The subscription step checks the login shell and common install folders on open, and guided setup shows Install only when the executable is missing. Antigravity verification sends its headless prompt as one stream-json message on stdin. Its sheet explains Google sign-in. (accepted: fixed by W50.beta2-proc-cli-wizard-autodetect)
- The Antigravity CLI (`agy`) route reads with the model saved in Settings, or `agy`'s own default when none is. When Gemini is chosen in the Setup Wizard, it selects the measured `agy` route from the collection's language/script and material mix: `gemini-helium-low` (`gemini-helium-app`, 95.96 NES on 96/96, median 29.71 s/page; `helium-app-request-96.md`) by default, and `gemini-4-hydrogen-low` (`gemini4-hydrogen-app`, 96.26 NES on 96/96, median 11.47 s/page; `hydrogen-app-request-96.md`) for Hebrew, multi-column tabular handwriting, and hard low-resource non-Latin scripts; paid Gemini API stays on `gemini-4-hydrogen` (Low). Both `agy` rows cover the owner's 96 only (truth drafted by Gemini 3.8 Flash, a relative of the scored models), and `OCRRefusalFallback` remains active on both. Until W46.p24-wizard-estimate-receipts the wizard borrowed the Gemini 3.5 Flash API row and saved `gemini-3.5-flash`, which `agy` refuses. `agy`'s model names (`agy models`) are not the API ids the other benchmarks measured, so a page-kind run gives handwritten pages no separate pick on it. Each call denies `agy` every command, file write, MCP tool and URL for that session, since its print mode otherwise runs tools without asking. Whether Google's terms allow another app to drive `agy` this way was not established; the owner chose to switch on 2026-12-16. (accepted: owner call 2026-12-16, W50.beta2-proc-gemini-agy-route; updated W52.proc-gemini-helium-language-routing)

## FIXED (2026-12-14) — Finishing Setup Wizard left local models at 0 MB installed

- Setup saved the reader without starting its download plan. The final step now confirms the models and destination, checks available space and starts the missing downloads once setup saves. Process Files shows progress and failures alongside the file list. (accepted: fixed by W50.beta2-proc-wizard-downloads-and-progress)

## FIXED (2026-12-14) — OCR scores included locally edited reference text

- Withdrew 21 draws and their scores. Freezing and publication now require independently published human text, approved page hashes and at least 20 extension pages per stratum. See the [audit](segbench-results/bench-corpus/gt-audit.md). (accepted: fixed by W52.bench-gt-integrity-guardrail)

## FIXED (2026-12-14) — Release audit rejected the permission to reopen the local model folder

- The audit now requires the app-scoped bookmark permission added in `9de4eac19` for external model storage. It still rejects any additional or missing permissions. (accepted: fixed by W50.beta2-proc-dogfood-build-r3)

## FIXED (2026-12-14) — Setup repeated writing questions and could override a batch amount with zero

- One Setup Wizard keeps the same answers through all four steps. An explicit batch amount replaces an inherited zero for that collection. Existing monthly limits still apply. (accepted: fixed by W50.beta2-proc-unified-setup-wizard)
- Switching from a subscription to local AI also switches document grouping to local or manual review, even when you skip Features. Guided sign-in follows the selected subscription. (accepted: fixed by W50.beta2-proc-unified-setup-wizard)

## FIXED (2026-12-14) — Document breaks stayed unavailable after the model was published

- Settings › Models now includes the verified 2.7 GB segmenter in the storage plan. Processor runs it directly from the selected store and checks installation before processing. A server or trained folder entered in Advanced still takes precedence. (accepted: fixed by W50.beta2-seg-publish-shipped-c1)

## FIXED (2026-12-14) — Advisor counted readable photos as unreadable

- **Measure from files…** reports files it could not open, readable pages whose document type it could not determine, and low-confidence type estimates separately. A failed Vision text or image-feature request gets one retry with the same image through a fresh handler. (accepted: fixed by W50.beta2-proc-measure-unreadable-jpegs)

## FIXED (2026-12-14) — Detect & Verify failed for subscription CLIs in the signed Processor app

- The app restores standard runtime directories for CLI subprocesses, so a Gemini npm launcher can find Node even with Finder’s PATH. Codex runs read-only from a temporary directory without requiring a Git checkout. Claude’s weekly usage limit confirms sign-in and appears as a usage-limit message. Settings and guided setup now show next steps for missing runtimes, sign-in, model and connection problems, and unexpected failures. (accepted: fixed by W50.beta2-proc-cli-detect-verify)

## FIXED (2026-12-14) — Best accuracy skipped eligible local readers at zero cost

- The Advisor's free-reader shortcut bypassed the accuracy ranking for typewritten and printed pages. The Advisor now ranks eligible local readers using the batch's budget and time limit. With 1,000 pages and 40 hours on a 16 GB Mac, the bundled figures recommend Qwen3.5 9B at $0. (accepted: fixed by W50.beta2-proc-solver-free-local-best)

## FIXED (2026-12-14) — One Swahili edition appeared under two places in ArchiveOCRBench

- The two draws used different leaves from Bell & Daldy’s 1870 edition of *Swahili Tales*. The corpus and map now carry E17 in London, the city of publication. A manifest check rejects shared sources and page hashes across placements. (accepted: fixed by W52.bench-lang-script-expand-20261214-swahili-dedupe)

## FIXED (2026-12-14) — Quick Start reader advice and writing choices

- Higher Accuracy describes local models and lists the actual downloads after selection. The vertical-text warning names the alternatives and disappears on a reader switch. Quick Start and the Advisor share searchable language and script choices with custom names. (accepted: fixed by W50.beta2-proc-wizard-copy-and-global-picker)

## FIXED (2026-12-14) — Process Files controls, interrupted runs, and searchable-text progress in Beta 2

- Cancel and Stop Now sit beside the Files progress bar and the stopping message. The smaller window minimum, fitted restored window and scrollable setup keep Start visible. The progress text reserves two lines, so changing the PDF filename or write stage keeps the Files list in place. (accepted: fixed by W50.beta2-proc-stop-dismiss-flicker)
- Stop Now releases the catalogue lock as soon as a stopped image-reading pass can no longer write. Dismiss shows a problem on the Interrupted Run card if recovery files are still in use. Dismiss keeps the recovery records and reports their location in diagnostics. The card describes a saved local reader as a model on this Mac. (accepted: fixed by W50.beta2-proc-stop-dismiss-flicker)
## FIXED (2026-12-16) — Box and folder confirmation gave uncertain labels the same priority as confident ones

- Confirm Box & Folder Labels shows low confidence first and keeps every row editable. The completed run’s local history records the original confidence section and final classification so the split can be tuned with real corrections. Round 6 in-app verification is queued in W50.beta2-proc-r6-combined-app-check. (accepted: fixed by W50.beta2-proc-r6-label-review-confidence)

## FIXED (2026-12-16) — A conflicting local detector can send clearly upright pages to Rotation Review

- When Apple Vision sees an upright page and PP-LCNet proposes a turn, Processor now checks Indra Tiny on this Mac. A confident upright result clears the uncertainty for the default uncertain-pages review. The original suggestion still goes to review when the extra check is inconclusive. The clearance rule's safety evidence is small: on the 119 held-out pages at four turns it fired 7 times (6 upright, 1 turned) and cleared 2, both correctly, at upstream `indra-ocr` 1.3.1's 0.95 cutoff, which was not calibrated on archive photos (`segbench-results/rotation-routes.md` lines 285–290; measurement review pass 24, finding 8). A larger turned held-out set re-runs that replay before the cutoff is tuned. (accepted: fixed by W50.beta2-proc-r5-rotation-tiebreaker; the evidence size was measured by W46.p23-rotation-tiebreaker-excluded-pages's replay of every held-out page, and no larger turned set exists yet)

## FIXED (2026-12-15) — Local and subscription runs showed disputed pages bare in Rotation Review

- When Vision and PP-LCNet disagreed and no cloud tiebreaker existed, the page was shown at 0° and flagged. It now carries Vision's vote (else PP-LCNet's) as an unsure suggestion. (accepted: fixed by W50.beta2-proc-r5-rotation-and-review-keys)
- Segmentation Review lost its arrow and number keys after the size slider or a click; Confirm Box & Folder Labels had no keys. Both fixed. (accepted: fixed by W50.beta2-proc-r5-rotation-and-review-keys)

## FIXED (2026-12-14) — Rotation review asked for every page

- An enabled rotation review now defaults to pages whose orientation detection was uncertain. Settings › Output also offers All pages and Off. (accepted: fixed by W50.beta2-proc-rotation-review-default)

## FIXED (2026-12-14) — Facing-page settings

- The Settings ownership table now assigns page splitting and binding order to Advanced, where both controls already live. The source check in `scripts/test-settings-tabs.sh` covers both keys. (accepted: fixed by W50.beta2-proc-facing-settings)

## FIXED (2026-12-14) — Shared settings labels

- Reader and Notes now display Processor's settings labels for vertical text, original spelling, printed notes, printed contents and indexes, and CSV export in collection settings records. The settings-layer contract checks every catalog key and its displayed wording. (accepted: fixed by W50.beta2-settings-vocabulary)

## FIXED (2026-12-14) — The iOS release archive required development provisioning

- Automatic signing now archives the iOS release unsigned and signs it at export. The export plist uses lowercase `signingStyle` values, as Xcode expects. [Beta 2 TestFlight receipt](../verification/evidence/core/W50.beta2-cut.md#ios-archive-capture-testflight) (accepted: fixed by W50.beta2-cut)

## FIXED (2026-12-14) — The 1C-1 kernel timing probe required Google Drive

- The Colab CLI can run the frozen `kernel-bench` pack on runtime storage and download the timings before shutdown. Multi-hour 1C-1 training packs still require mounted Drive for checkpoint recovery. (accepted: fixed by the 1C-1 runner guard)

## FIXED (2026-12-14) — Colab pack upload aborted on a Contents API 404

- The CLI log recorded 404s for pack uploads through `asia-east1` and successful uploads at the same path through `asia-southeast1`. A fresh CPU runtime confirmed that `content/<file>` reaches `/content/<file>`. When the CLI reports this 404, the pack runner now sends the current and remaining chunks through the Python kernel and verifies each write before assembling the tar. (accepted: fixed by the Colab pack upload fallback)

## FIXED (2026-12-14) — Colab upload extraction could lose its inputs on interruption

- Pack and resume-results uploads keep their chunks until the archive is assembled. A failed extraction command retries once in the same runtime using the chunks, assembled archive, or completion record. Failing captured commands include bounded stdout and stderr tails with proxy tokens redacted. (accepted: fixed by the Colab extraction retry)

## FIXED (2026-12-14) — Colab startup could disconnect after extraction and delay shutdown

- After extracting the pack and any resume data, the CLI waits five seconds before submitting training. A connection loss in the CLI's working-directory setup within 90 seconds gets up to two retries in the same runtime. Each result packaging, chunk download and remote cleanup call has a wall-clock limit of at most three minutes. A timed-out call proceeds to runtime shutdown. (accepted: fixed by the Colab startup retry and teardown timeouts)

## FIXED (2026-12-13) — The capture soak targeted old phone app IDs

- After the bundle ID rename, the Android soak still launched the legacy app on the emulator and the iPhone soak looked for the legacy app's data container. The Android runner now checks the APK package before launching the current app, and the iPhone runner reads the bundle ID from the installed build. [Verification record](../verification/evidence/capture/W50.rc3-capture-chaos-soak.md) (accepted: fixed by the W50.rc3-capture-chaos-soak replay)

## MITIGATED (2026-12-13) — Apple Vision can stall during offline corpus assembly

Both serial and parallel W49 assembly have stopped inside Apple Vision while placing the PDF text layer. The offline converter now gives each native assembly attempt two minutes per page, up to 30 minutes, and retries a timeout once with the same filing request. A changed request or output directory requires a fresh run through preflight. A second timeout stops the slice so it can resume from verified receipts. The synthetic pilot injected a timeout after native publication and verified the replayed pair, all six PDF/A-2b outputs, and source preservation.

## FIXED (2026-12-12) — Live Capture could leave an acknowledged page out of sight after manifest damage

- When a session's saved capture roster is damaged after the phone has retired its copy, the Mac cannot rebuild the page's document and order, and it does not guess them. Launch now reports the session in a lasting Live Capture notice with Show in Finder, and leaves the photo and damaged roster untouched for recovery by hand. [Verification record](../verification/evidence/capture/W50.rc3-proc-s260-verify.md) (accepted: fixed by W50.rc3-proc-s260-verify)
- The notice also covers photos left out of a missing or stale capture record. Originals stay available through Show in Finder. Uploads marked for phone retry and backups with intact filing receipts stay out of the notice. [Verification record](../verification/evidence/capture/W50.rc3-proc-s261-verify.md) (accepted: fixed by W50.rc3-proc-s261-verify)

## Apple Vision cannot read vertical Japanese or Chinese; the app now says so (2026-12-09)

- With **Vertical text layout** on under the Advisor's **Writing and layout**, the Advisor leaves Apple Vision out of its reading choices and says that Vision does not read vertical columns (its N7 figure was withdrawn by the 2026-12-14 integrity audit and is no longer quoted, W46.p23-advice-withdrawn-figures). If Process Files already uses Vision, the Advisor prompts you to change its reader before the batch. (accepted: intake guard shipped by W50.beta-proc-intake-wizard)
- Apple Vision reads no vertical columns. When it reads almost nothing of a page that looks like vertical columns, the page's result says so, and the run summary and the failed file's hint name readers that read columns, Claude Sonnet 5.5 and Qwen3-VL 8B on this Mac, without figures (the N7 scores were withdrawn on 2026-12-14; owner, 2026-12-16), chosen under Settings › Processing › Reader (Qwen3-VL 8B once downloaded under Settings › Models; a cloud reader with Keep pages on this Mac off). The check caught all 40 N7 spreads and raised no false alarm on 1,335 other upright readings (`segbench-results/vertical-script-check.md`). (accepted: a platform fact — Vision has no vertical recognition; the warning shipped by W50.rc-proc-vertical-cjk-warning)
- The check misses vertical pages whose columns sit close enough to read as rows, sparse pages of a few columns, and covers that mix vertical and horizontal text (3 of 5 vertical OmniDocBench pages Vision read almost nothing of); those keep the plain `no text` message. A floor of 1.8 page widths would catch two of them with no false alarm on this set, but only 12 near-empty horizontal CJK readings were checked. (queued: W52.proc-vertical-cjk-floor)
- A page stored a quarter turn off, with no orientation tag, in a script Vision cannot read at any turn (Hebrew, Arabic, Kurrent, Chinese read under the English default) has a vertical page's geometry and is called vertical Japanese or Chinese: 19 of 66 near-empty sideways readings in the sideways pass. Each was already a failed page, so only the stated reason is wrong; a sideways page in a script Vision reads (Latin, Greek) is cleared by the turned read. (queued: W52.proc-vertical-cjk-floor)

## FIXED (2026-12-12) — A late Drive upload could return a moved page to its old group after relaunch

- Live Capture saves a Wi-Fi page move before confirming it to the phone. After a relaunch, a waiting Drive upload of the old copy cannot bring the page back under its old group. If the Mac cannot verify the replacement photo in the Backup Folder, it keeps the old image in the relay for recovery. [Verification record](../verification/SUSPECTS.md#s-257--after-a-relaunch-a-page-moved-over-wi-fi-can-return-to-its-old-group-from-a-late-relay-object) (accepted: fixed by W50.rc2-proc-s257-verify)

## FIXED (2026-12-12) — Settings could recommend a weaker reader on the same pages

- A reader that skipped harder pages could lead on its own answered pages while scoring worse on the pages both readers answered. Settings uses the paired comparison to find the leading available reader and explains the difference. [Verification record](../verification/SUSPECTS.md#s-256--the-settings-solver-can-pick-a-reader-that-trails-other-routes-past-the-floor-on-the-paired-pages) (accepted: fixed by W50.rc2-proc-s256-verify)

## FIXED (2026-12-12) — Settings used stale reading scores and placement guidance

- The bundled table and its paired reading scores now use the current benchmark results. The placement note also reflects the current text-page rule for Thai, normalized readings, and mark transcripts. [Profile checks](../execution-plans/processing-review/13-stage-rules/13-profile-tests.md) (accepted: fixed by W46.settings-table-regen-drift)

## FIXED (2026-12-10) — Android could send held segment signals out of order

- When a segment ended while the phone could not save its session, and the operator then deleted the last unsent page of an earlier segment, Android sent the later segment's signal first once saving worked again, so the Mac's tag cards could appear out of order. It now sends held signals in the order the segments ended, as the iPhone does. Over Wi-Fi and Drive, signals sent together still travel at the same time, so their arrival order is not strictly guaranteed there (the reordering faults of W50.rc3-capture-chaos-harness cover it); the cable sends them one at a time. [Verification record](../verification/SUSPECTS.md#s-229--android-can-resend-held-segment-signals-in-a-different-order-from-the-one-the-segments-ended-in) (accepted: fixed by W49.comp-s229-verify)

## FIXED (2026-12-10) — An Android page the Mac already had could stay on the phone after a failed gallery save

- If a page's upload finished while the operator was confirming "save to gallery, then delete" and the gallery copy failed, the page and its photo stayed on the phone until the next launch. The phone now removes it as it does any page the Mac has confirmed, and says the Mac already has the photo. [Verification record](../verification/SUSPECTS.md#s-228--an-uploaded-page-can-linger-on-android-after-a-failed-delete) (accepted: fixed by W49.comp-s228-verify)

## FIXED (2026-12-09) — Five Processor labels were below 4.5:1 contrast in Light mode

The macOS 27.2 audit measured the Process Files "Reader:" and "Tagging:" labels at 3.90:1, the paused queue
count at 2.12:1, the saved-queue note at 3.88:1 and the Accounts Keychain note at 3.72:1. They now use the
primary text color; the paused queue keeps its orange only on the pause icon. The off-screen accessibility
audit passed in Light and Dark, by launch argument and by setting, with none of them flagged
(W50.rc2-proc-contrast).

## FIXED (2026-12-08) — Pilot selection could exhaust the Mac's open-file limit

- The conversion tools close each page-checkpoint connection as soon as it is read. A scratch run verified 5,000 lookups with a 96-file limit. (accepted: fixed by W49.colab-corpus-convert)

## FIXED (2026-12-08) — Conversion could send a readable page to the expensive OCR route after a transient classification miss

- The conversion preflight retries an unknown page once and can recheck older misses before OCR starts. It keeps the original decisions with any corrections. (accepted: fixed by W49.colab-corpus-convert)

## FIXED (2026-12-08) — An unattended conversion could miss the stop signal for its Colab runtime

- The conversion runner enables stop signals while it owns a metered runtime and releases the runtime when a stop arrives. A synthetic test covers a launcher that starts with the signal blocked. (accepted: fixed by W49.colab-corpus-convert checkpoint 45ddac228)

## FIXED (2026-12-08) — The iPhone cable relay could lose its ports after reopening

- The relay waits for both old listeners to finish closing before reopening the configured ports. It still uses a system-chosen port when another program occupies the local relay port. (accepted: fixed by the RC2 health gate follow-up)

## FIXED (2026-12-08) — Live Capture could recover a pending Clear under a different photo path

- Relaunch rebuilds saved photo URLs from the configured Backup Folder. A photo keeps the same URL when macOS lists the folder through an alias such as `/private/var`. If Trash still refuses the move, the original and the pending Clear remain available for retry. [Verification record](../verification/SUSPECTS.md#s-181--live-capture-can-permanently-delete-an-original-when-trash-refuses-it) (accepted: fixed by the S-181 health gate follow-up)

## FIXED (2026-12-07) — Vocabulary import could split a quoted CSV term

- Importing a CSV from Settings or by dropping it into the editor now keeps `Washington, DC` as one term and reads doubled quotes as literal quotes. [Verification record](../verification/SUSPECTS.md#s-214--processor-can-split-one-quoted-csv-vocabulary-term-into-two) (accepted: fixed by W50.rc2-proc-s214-verify)

## FIXED (2026-12-07) — An oversized date number from a model could crash tagging

- Processor discards date components that exceed the integer range and keeps the rest of the model's reply. [Verification record](../verification/SUSPECTS.md#s-129--an-out-of-range-model-date-can-crash-processor) (accepted: fixed by W50.rc2-core-s129-verify)

## FIXED (2026-12-07) — Reopening Archive Capture could replace an acknowledged page

- Archive Capture now saves a photo’s identity and grouping before sending it, and saves the receipt and End segment state before removing the local JPEG. After reopening, a replay still uses the original identity, and a fresh shot keeps a separate copy on the Mac. [Verification record](../verification/SUSPECTS.md#s-187--both-companions-can-reuse-an-acknowledged-page-identity-after-a-crash) (accepted: fixed by W50.rc2-comp-s187-verify)

## FIXED (2026-12-07) — Reconnecting could load the entire offline photo queue into memory

- Archive Capture loads up to two queued photos at a time while sending them to the Mac. The queue keeps reporting outstanding pages and automatically retries failed transfers. [Verification record](../verification/SUSPECTS.md#s-196--reconnecting-can-load-an-entire-offline-capture-queue-into-memory) (accepted: fixed by W50.rc2-comp-s196-verify)

## FIXED (2026-12-07) — A delayed shutter could put a page in the next document

- Archive Capture keeps End segment unavailable until the pending document photo finishes, then includes it when tags are applied. Clear discards photos still being captured on both companions. [Verification record](../verification/SUSPECTS.md#s-195--a-late-camera-callback-can-put-a-page-in-the-next-document) (accepted: fixed by W50.rc2-comp-s195-verify)

## FIXED (2026-12-07) — iPhone shutter could miss a photo without telling the operator

- Archive Capture shows a retake alert if the camera fails to capture the photo. The shutter is ready for a new attempt after the alert is dismissed. [Verification record](../verification/SUSPECTS.md#s-194--iphone-shutter-can-silently-drop-a-failed-capture) (accepted: fixed by W50.rc2-comp-s194-verify)

## FIXED (2026-12-07) — iPhone Finish could open a tag card before End segment arrived

- Archive Capture keeps reporting a pending handoff after the final photo receipt. It reports zero after the Mac acknowledges End segment on Wi-Fi or cable, or after Drive accepts the Cloud completion marker. [Verification record](../verification/SUSPECTS.md#s-189--iphone-can-report-a-drained-queue-before-the-final-segment-reaches-the-mac) (accepted: fixed by W50.rc2-comp-s189-verify)

## FIXED (2026-12-10) — Finish asked for a photo when the phone was only confirming a segment

- When a phone has no photos left but is still confirming an ended segment it reports one item, and Finish read "Waiting for the phone to send 1 more photo(s)." It now says "Waiting for the phone to send its last photo or confirm an ended segment." for a count of one, and "N more photos" above it, where every item is a photo. Finish still waits exactly as before. [Verification record](../verification/SUSPECTS.md#s-227--the-mac-says-n-more-photos-when-the-phone-is-only-retrying-an-end-segment-signal) (accepted: fixed by W49.comp-s227-verify)

## FIXED (2026-12-10) — A page lost before a relaunch could hold its Cloud segment forever

- Archive Capture now takes an unconfirmed page whose photo is gone when the app relaunches out of its ended segment's saved page list, as deleting it would, so the Mac applies the segment's tags to the pages that did arrive instead of waiting until Finish forces the group closed. [Verification record](../verification/SUSPECTS.md#s-226--a-page-missing-at-relaunch-stays-in-the-cloud-segment-roster-so-the-mac-waits-for-it-forever) (accepted: fixed by W49.comp-s226-verify)

## FIXED (2026-12-07) — Removing a queued page could strand Cloud segment tags

- Archive Capture updates the saved page list when an operator deletes an unconfirmed page or moves a page to another group after End Segment. The retained pages keep the segment’s date and quality when the Mac opens its tag card. [Verification record](../verification/SUSPECTS.md#s-190--removing-a-queued-page-can-strand-cloud-segment-tags) (accepted: fixed by W50.rc2-comp-s190-verify)

## FIXED (2026-12-07) — A page’s Q3 change could be lost while its upload was delayed

- Archive Capture on Android and iPhone keeps the page queued until the Mac confirms its updated quality. The pending change counts in queue status, requires confirmation before deletion, and survives End segment and reopening. [Verification record](../verification/SUSPECTS.md#s-210--toggling-per-page-q3-on-an-already-uploaded-page-can-silently-drop-the-override) (accepted: fixed by W50.rc2-comp-s210-verify)

## FIXED (2026-12-07) — An interrupted catalogue write could strand a filing retry

- ArchiveCore publishes each staged companion and journal at its reserved name only after the write completes. Retrying the same filing can finish it once storage is available. [Verification record](../verification/SUSPECTS.md#s-131--a-partial-staging-write-can-strand-a-catalogue-filing-retry) (accepted: fixed by W50.rc2-core-s131-verify)

## FIXED (2026-12-07) — Android could report an empty queue before it found recovered photos

- Archive Capture checks for saved photos before resuming uploads and reporting its queue. The Mac keeps waiting when a recovered photo is pending, including pages held for review. [Verification record](../verification/SUSPECTS.md#s-193--android-can-report-an-empty-queue-before-recovering-photos-from-disk) (accepted: fixed by W50.rc2-comp-s193-verify)

## FIXED (2026-12-07) — Start could stay disabled after a resumed Process Files run finished

- Resume Run now rechecks the selected folders even when it restores the files already shown. Start becomes available after a successful check and a completed run. [Verification record](../verification/SUSPECTS.md#s-212--start-stays-disabled-after-resuming-the-same-file-selection) (accepted: fixed by W50.rc2-proc-s212-verify)

## FIXED (2026-12-07) — Android could keep a recovered Box or Folder photo waiting for review

- Classifying a recovered photo as Box or Folder now lets Archive Capture send that photo. The other recovered photos still wait for classification. [Verification record](../verification/SUSPECTS.md#s-192--android-can-strand-a-recovered-photo-after-box-or-folder-classification) (accepted: fixed by W50.rc2-comp-s192-verify)

## FIXED (2026-12-07) — Android cable uploads could stall after reopening Archive Capture

Archive Capture now retries pages whose upload was interrupted when the app closed. The saved page
identities survive the retry, and the phone reports zero pending pages after the ended segment is acknowledged.
[Verification record](../verification/SUSPECTS.md#s-188--android-cable-recovery-can-strand-a-restored-upload)
(accepted: fixed by W50.rc2-comp-s188-verify)

## FIXED (2026-12-07) — Live Capture box-label staging blocked Thread Sanitizer builds

The instrumented compiler rejected the detached staging task's capture of the mutable OCR text array.
The task and rotation-review record now use the same immutable box-label value.
[Verification record](../verification/evidence/core/W50.rc2-reverify-sanitizers-leaks.md#processor-tsan-build-regression)
(accepted: fixed by W50.rc2-reverify-sanitizers-leaks)

## FIXED (2026-12-06) — Facing-page filing could drop a document approved in Segment & Tag

Selecting the first half of a split photograph as a document's end now includes the second half in
the highlighted segment and tag card. Both halves carry the approved document grouping into the
catalogue and refer to one untouched original photograph.
[Verification record](../verification/SUSPECTS.md#s-127--facing-page-filing-can-override-a-saved-document-boundary)
(accepted: fixed by W49.proc-s127-verify)

## FIXED (2026-12-06) — Migration Wizard handoff could replace an idle Process Files selection

When files are already listed and no run is underway, the wizard asks the user to clear the list when ready.
The existing files and their metadata stay in Process Files, and the staged migration remains available to retry.
[Verification record](../verification/SUSPECTS.md#s-125--migration-wizard-handoff-can-replace-an-idle-process-files-selection)
(accepted: fixed by W49.proc-s125-verify)

## FIXED (2026-12-06) — Backmatter matching could miss printed references found by Vision

Printed page ranges now count consecutive scan slots, including the two halves of a facing-page scan. Links still address the physical PDF pages. A bare-number chapter opener with a conflicting title is discarded only when another opener for the same chapter corroborates that Notes heading. An explicit contradictory title still blocks the chapter map. The saved replay recovered 56 of 88 exact endnote destinations with both changes and zero wrong links on the scored endnote pages. [Offline replay](segbench-results/note-link-vlm-x-diag.md#backmatter-matcher-replay) (accepted: fixed by W52.proc-note-link-matcher-fix)

## FIXED in the experimental endnote router (2026-12-12) — Chapter restarts could hide missing targets

When two chapters both used notes 1–3, a link to note 2 in the first chapter could hide a missing link to
note 2 in the second. The router now keeps the chapter boundaries from the Notes section. A synthetic
nine-page book routes the three candidate pages in chapter 2 and retains all five baseline links.
The untouched-book measurement remains open under W52.proc-note-link-def-and-router.

## FIXED in printed endnote routing and pairing (2026-12-14)

The numbered-endnote router lost usable note starts when chapter assignment failed or when the matcher
used printed page ranges. The router now offers visible numbers even when chapter assignments are
unresolved. It also reads folios attached to running titles and uses those folios to route to
page-range endnotes. The matcher checks unexpected folios against their neighbours and uses one
corroborated copy of a repeated Notes section, preferring the copy with more readable starts. It also
checks the surrounding lines before taking a prose mention of a chapter as a new heading.
[Cached Vision replay](segbench-results/note-link-6plus1-eval.md#deterministic-swift-follow-up)
(accepted: fixed in W52.proc-note-link-def-and-router)

## Experimental LoRA-400 boxes miss printed note glyphs (2026-12-06)

The cached model found 98/98 labels on the right page. With the corrected matcher, its raw boxes produced 86 wrong clicks and zero exact links on the scored pages. The development scorer's same-page/off-page check can count a misplaced click with the wrong note destination as correct. The follow-up uses exact click and destination scoring and tests high-resolution glyph recovery. [Localization plan](../execution-plans/items/W52.proc-note-link-vlm-localize.md) (queued: W52.proc-note-link-vlm-localize)


## FIXED (2026-12-06) — Processing previews could open cloud placeholders

PDF page-count and render probes, image reads and preview thumbnails leave offline files undownloaded.
Process Files asks the user to download an offline input before starting the run.
(accepted: fixed by W52.catalogue-cloud-sync-safe)

## FIXED (2026-12-06) — Live Capture could keep watching the old Google Drive account

Signing out in Settings removes Cloud from the pairing QR and stops new Drive polls. Signing in or
changing accounts starts a watcher with the current credentials. Cloud returns to the QR once the
watcher is ready, including after a failed startup. USB and Wi-Fi pairing stay available.
(accepted: fixed by W49.proc-s122-verify)

## FIXED (2026-12-06) — Live Capture Finish could omit a pending Wi-Fi page

Finish waits for the Wi-Fi phone to send its remaining pages before closing open documents and offering
their tag cards. The scratch regression stages and files a single PDF containing both captured pages.
[Verification record](../verification/SUSPECTS.md#s-123--finish-can-stage-a-document-while-its-wi-fi-phone-still-has-a-page-to-send)
(accepted: fixed by W49.proc-s123-verify)

## FIXED (2026-12-06) — Quitting during Migration Wizard filing could strand the saved job

Open Import Existing Archive and choose Reopen Filing for the saved destination. The wizard restores
the approved review, and Resume Filing verifies and reuses the copies already written.
[Verification record](../verification/SUSPECTS.md#s-126--quitting-during-migration-filing-leaves-the-wizard-with-no-route-back-to-the-saved-job)
(accepted: fixed by W49.proc-s126-verify)

## FIXED (2026-12-06) — Staged Migration Kit folders required manual metadata entry

Process Files now reads the approved intake record when a staged folder is added, checks its pages,
and carries the reviewed catalogue and container fields into the OCR output. The CLI prints a Finder
command for each staged folder and can use Processor's saved OpenAI key after disclosure confirmation.
(accepted: fixed by W52.migration-kit-handoff-polish)

## FIXED (2026-12-06) — Migration Kit rejected valid model proposals that explicitly kept folder paths

The proposal validator now recognizes the mapping schema's `preserve-relative-paths` option. The loopback
CLI regression covers valid preservation and refusal of model-suggested output templates and image grouping.
(accepted: fixed by W52.proc-migration-wizard-core)

## FIXED (2026-12-06) — The searchable form excluded RTL and CJK readings
Arabic-script, Hebrew, CJK and Devanagari readings can be copied from the image page. Processor puts
the text over its ink where the OCR supplies matching line boxes, including top-to-bottom CJK columns.
The searchable form can also carry the complete reading in an unplaced layer when the line boxes are missing.
PDFKit preserves the source graphemes. Poppler and MuPDF can reattach RTL combining marks or move neutral
punctuation during extraction. MuPDF can return mixed-direction runs in visual order.
(accepted: the format refusal was fixed by W52.searchable-pdf-rtl-cjk. Extractor behavior is recorded in its completion entry.)

## FIXED (2026-12-06) — Live Capture could get stuck after pressing Finish
- Finish shows whether it is waiting for the phone, checking Drive, processing captures, updating staged
  documents, or filing. Cancel and Escape return to the session with the originals and staged work available.
  Waiting for photos or processing ends after one minute, with instructions for retrying. Cancel during a write
  stops before the next document, after the current write is safe. (accepted: fixed by W50.rc-live-finish-cancel-ux)

## FIXED (2026-12-06) — A failed queue save could erase waiting batches

- Process Files keeps the previous queue files until the replacement is saved. It warns when the queue
  cannot be saved, and the warning clears once saving succeeds. A failed restore write on scratch data
  previously left the batch visible in the window but erased its saved copy.
  [Verification record](../verification/SUSPECTS.md#s-121--a-failed-queue-restore-write-can-erase-the-saved-batches).
  (accepted: fixed by W49.proc-s121-verify in this commit)

## FIXED (2026-12-06) — Removed batches could return after reopening Process Files

- A saved queue now takes precedence over any older queue files it replaced. If an older file cannot be
  removed, reopening still shows the saved batches and retries cleanup.
  [Verification record](../verification/SUSPECTS.md#s-124--a-queue-file-that-cannot-be-retired-can-restore-a-removed-batch-again).
  (accepted: fixed by W49.proc-s124-verify)

## FIXED (2026-12-06) — Signing into Google Drive left the running Live Capture QR without Cloud pairing

- Signing in on the Mac starts the Drive watcher in the current session and adds the relay code to the pairing QR.
  Android Cloud pairing highlights a scan with no relay code and tells the user how to get the updated QR.
  (accepted: fixed by W50.rc-drive-signin-live-refresh)

## Found by the 2026-12-04 architecture review (`aa730f05c..31c251dc8`)

Twenty-four suspects (S-079 to S-102 in `verification/SUSPECTS.md`), each with its verify-and-fix item; the user-visible
ones are listed here. [Record](../old/W49.proc-arch-review-20261204.md).


## FIXED (S-086, S-087, 2026-12-06) — Shortcuts lost Improve OCR and Open Folder selections

Improve OCR opens the local PDF list and reports files left out at the eight-PDF limit. Open Folder switches
to Process Files, adds or queues the selection, and reports when intake refuses it.
[Unpatched and patched results](../verification/evidence/processor/W49.shortcuts-processor-intents-verify.md).

## FIXED (S-102, S-111, 2026-12-06) — Own-server requests overlapped app-managed model work

Tagging, classification, page correction, and Gemma label requests to a local server wait for the managed worker
to exit. Gemma can request a turn from inside its label-reading batch. The same-Mac 2B segmenter's warm-up and
window votes also wait for the managed worker to exit. Cancelling either while it waits prevents the send.
[S-102 reproduction and fix](../verification/evidence/processor/W49.proc-external-server-turns-verify.md) ·
[S-111 ordering and cancellation](../verification/evidence/processor/W49.proc-s111-verify.md).
(accepted: fixed by W49.proc-external-server-turns-verify in 07411ad33)

## FIXED (2026-12-06) — Remote gateway settings, flagged-file search, and interrupted photo rereads

The Local HD preset, Output tab and Start check recognise a custom gateway as local only when it actually
runs on this Mac. Find Flagged Files stops at its limit and warns when a file’s OCR Poor status is unreadable.
After Resume, the run counts interrupted optional rereads and retains the reason in the processing log.
[Reproduction and verification](../verification/evidence/processor/W49.proc-sfix-residuals-verify.md).
(accepted: fixed by W49.proc-sfix-residuals-verify in this commit)

## FIXED (2026-12-06) — Unified metadata fallback, Resume and Auto Date pricing

The run now reports when it uses text-only metadata after the image request fails or a page image cannot be
encoded. An explicit null date can be kept for Resume. Auto Date estimates its standalone dating requests.
[Reproduction and verification](../verification/evidence/processor/W49.proc-unified-signals-verify.md).
(accepted: fixed by W49.proc-unified-signals-verify in this commit)

## FIXED (2026-12-06) — A missing note number or a place and year could produce a wrong link

The linker leaves a missing note number unlinked if a later, more indented line could be the actual note start.
It also leaves a lone parenthesis such as "(Berlin, 1958)" unlinked when the text could be a place and year.
(accepted: fixed by W49.proc-note-link-residuals in this commit)

## FIXED (2026-12-06) — Raised note numbers next to years and misread quotation marks

A raised number in `1914⁶` can supply note 6 when its position supports a link. A standalone low-confidence
`11` stays unlinked even when OCR includes trailing whitespace. The note-link unit tests exercise both cases
and reject a digit inside a word such as `an2lysis`. (accepted: fixed by W49.proc-unified-metadata-unit)

## FIXED (2026-12-06) — Merged and resumed PDFs ignored the printed-note link switch

- Process Files, Live Capture and Manual Review honor the resolved output switch when writing or merging PDFs.
  An enabled merge skips known handwritten scans and container labels and reuses positioned Vision lines when
  available. The archival fallback uses the image canvas for the cached line coordinates. Live Capture
  links a lone surviving page after an OCR hold. A failed merge keeps the individual PDFs and reports the
  deferred links at Finish. [Verification](../verification/evidence/processor/W49.proc-note-link-switch-verify.md) (accepted: fixed by W49.proc-note-link-switch-verify).

## FIXED (S-103, 2026-12-06) — Regenerated pages kept a wrong note link after merge

Both rotation reviews and the missing-PDF rebuild now defer linking when
Merge Documents is enabled. The assembled PDF can leave a reference
unlinked when local and backmatter notes compete. Pages that stay separate
get their own note pass, including when the saved run resumes.
[Verification](../verification/evidence/processor/W49.proc-s103-verify.md).
(accepted: fixed by W49.proc-s103-verify in this commit)

## FIXED (S-116, 2026-12-06) — Process Files silently filed components with missing printed-note links

When a planned merge fails or only one component is available, Process Files names the affected inputs
in the completion status and the opt-in run log. The warning explains that the pages could not be
assembled for printed-note linking. [Verification](../verification/evidence/processor/W49.proc-s116-verify.md).
(accepted: fixed by W49.proc-s116-verify in this commit)

## FIXED (2026-12-06) — Live Capture omitted table CSVs

Live Capture files table CSVs beside the corresponding numbered PDFs when the export setting is on. Merged
documents get one CSV in page order. Finish names any CSV that could not be written or filed.
(accepted: fixed by W49.proc-table-csv-live-capture in this commit)

## FIXED (2026-12-06) — Grandfathered drivers could take new suites and a Live Capture test hook compiled into Release

The release-driver lint checks each grandfathered file’s top-level enum, struct, and final class names against its
allowlist and verifies that all code sits inside the outer Debug guard. Live Capture's unread-scan test hook now
compiles only in Debug. (accepted: fixed by W49.proc-driver-lint-growth in this commit)

## FIXED (2026-12-06) — Same-named files could erase each other's printed-note warnings

Process Files tracks each warning by its input's standardized file URL. Completing or excluding one file leaves
other files' warnings in the summary and log. When input filenames match, both messages include enough of the folder
path to identify the affected file. [Verification record](../verification/evidence/processor/W49.proc-s120-verify.md).
(accepted: fixed by W49.proc-s120-verify in this commit)

## FIXED (2026-12-06) — Fast & Free left paid image correction enabled

Fast & Free turns off OpenRouter image correction. Enabling image correction again clears the preset's highlight.
[Verification record](../verification/evidence/processor/W49.proc-s118-verify.md).
(accepted: fixed by W49.proc-s118-verify in this commit)

## FIXED (2026-12-06) — Adoption verification held temporary PDF objects across the catalogue scan

The shared catalogue reader releases temporary PDF and companion objects after each file. Adoption verification
keeps the catalogue facts for the full inventory. [Verification record](../verification/evidence/processor/W49.proc-s110-verify.md).
(accepted: fixed by W49.proc-s110-verify in this commit)

## FIXED (2026-12-06) — Resume could mix votes from two local segmenters

Ordinary, mixed-PDF and batch resumes use the local server and model saved at Start. Each saved local window
reply is tied to that pair. A run without a saved local connection offers manual boundary checking or Stop.
[Verification record](../verification/evidence/processor/W49.proc-s109-verify.md).
(accepted: fixed by W49.proc-s109-verify in this commit)

## FIXED (2026-12-06) — Review Saved Photos ignored PDF image and layout settings

Reviewed PDFs now use the configured image target and text columns. A Vision reading allows straightening and
searchable text on the image page. Each photo still has a separate text page, which carries the OCR notice when
no reading is available. [Verification record](../verification/evidence/processor/W49.proc-s108-verify.md).
(accepted: fixed by W49.proc-s108-verify in this commit)

## FIXED (2026-12-05) — Reviewed box and folder exports lacked catalogue subjects and colours

Review Saved Photos now gives a box or folder label the same generated subject and configured colour as ordinary
tagging when preparing the export. The catalogue also carries the reviewer's subject edits.
[Verification record](../verification/evidence/processor/W49.proc-s107-verify.md).
(accepted: fixed by W49.proc-s107-verify in this commit)

## FIXED (2026-12-05) — Resume could bill the Anthropic API for Claude document breaks

Resuming an interrupted run keeps its saved Claude connection and window answers. If the saved plan cannot finish and the
Anthropic API is selected, the app asks before billing the remaining windows. An interrupted run with an unrecorded
connection or unconfirmed Claude Code billing also asks before using a potentially billed connection.
[Verification record](../verification/evidence/processor/W49.proc-s104-verify.md).
(accepted: fixed by W49.proc-s104-verify in this commit)

## FIXED (2026-12-04) — Manual Review ignored Cancel during preparation and could lose draft edits on Quit

Cancel now stops preparation and prevents the preview from opening. Once Confirm starts writing files, the write runs
to completion. Closing Manual Review or quitting the app flushes pending edits and reports any save failure. Overlapping
saves run in order so each uses the revision saved by the previous one. [Verification record](../verification/SUSPECTS.md#s-093--the-manual-review-cancel-button-cancels-nothing-the-processor-does).
(accepted: fixed by W49.manual-review-cancel-verify in `3b8886474`)

## FIXED (2026-12-02) — The release-driver lint did not see twelve guarded files in the app target

`scripts/lint-release-drivers.sh` now checks every `*Tests`, `*Test`, `*Fixture`, `*Probe` and `*LiveDriver` file and any
file whose first line is `#if DEBUG`, as well as the three driver suffixes; the twelve files it missed are guarded and
listed in `release-driver-allowlist.txt`. (accepted: fixed by W49.proc-driver-lint-suffixes)

## FIXED (2026-12-02) — Three seam checks were red or blind at `aa730f05c`

`check-page-reader-seam.sh` no longer counts a compared or coalesced `ocr` property, so `test-page-reader.sh` is green;
`check-local-model-seam.sh` limits `SearchableArchival.run` and extensions of that type to their reviewed files; and
`check-pipeline-seam.sh` records why the manual-review, Live Capture and adoption filers are out of its scope and fails
a catalogue filer outside the reviewed list. Each has a `--self-test`. (accepted: fixed by W49.proc-seam-checks-1202)

## FIXED (2026-12-01) — Processor release-driver and tag-vocabulary gate failures

The Improve OCR preservation driver's Swift imports are inside its debug guard. The tag-vocabulary
harness caches only the sources of the ArchiveCore target declared in `Package.swift`. Its cache proof
checks that a sibling target cannot enter that build or change its cache key. (accepted: fixed by gate-fix)

## FIXED (2026-12-01) — PDF writing after Live Capture gave little feedback within a file

Process Files names the photo and its position above the scrolling file list while preparing the
image, building searchable text and writing the PDF. Filing has its own status. Stop interrupts
Vision between recognition passes and keeps journaled readings for Resume. When single-page
searchable output needs compression, it reuses the line positions already read from the image
if the full reading uses a text layer without word positions. Timing and route details are in the
[completed tracker](../SUITE_TODO_DONE.md). (W40.fix-android-walkthrough-pdf-progress)

## FIXED (2026-12-01) — Start was easy to miss after Live Capture handoff

Process Files keeps **Start** at the bottom of the left pane while setup and estimates scroll above it.
When a run is blocked, the reason and any associated recovery controls stay beside Start.
The button, Processing menu and ⌘R use the same start checks.
(accepted: fixed by W40.fix-android-walkthrough-start-visible)

## FIXED (2026-12-01) — Fast & Free left staged photos blocked at Start

Choosing **Fast & Free** now turns off the saved Collection ID option even when Apple Vision is
already the reader. The preset explains that identifying collections from box labels needs cloud
judgment and leaves that judgment off. Preserved folder trees still use their folder names.
If you turn Collection ID back on by hand, **Turn Off Collection ID** is still available beside
Start for loose photos. (accepted: fixed by W40.fix-android-walkthrough-vision-collection-id)

## FIXED (2026-12-01) — Live Capture missed handwritten Box and Folder identifiers

- On scratch copies of the walkthrough markers, Apple Vision read the handwritten box number as “I” and
  the folder keyword as “Foldr.” Live Capture now accepts an explicit folder letter and checks existing
  page OCR for an explicit identifier when the label reading leaves that field blank. The card explains
  what to enter when it still has no suggestion. If those readings disagree, or the box is read only as “I,”
  the operator enters the identifier by hand.
  (accepted: fixed by W40.fix-android-walkthrough-label-reading)

## FIXED (S-105, 2026-12-05) — Process Files missed identifiers on staged phone labels

When a phone Box or Folder photo goes through Stage for Later, Process Files now checks for its explicit
identifier in the Vision and page OCR readings if the ordinary label read leaves it blank. If the readings
disagree, the proposal stays blank for review in Archive Reader.
[Verification evidence](../verification/evidence/processor/W49.proc-s105-verify.md).
(accepted: fixed by W49.proc-s105-verify)

## FIXED (2026-12-01) — Live Capture label previews appeared sideways

- Box and Folder cards show a larger photo at the rotation already used to read the label. The operator can turn
  the preview while checking fields and use Review Rotation at Finish to turn the filed page.
  Save Box Label and Save Folder Label keep confirmed values across a restart.
  (accepted: fixed by W40.fix-android-walkthrough-label-dialogs)

## FIXED (2026-12-01) — Live Capture showed the segment date twice

- The editable Date field shows a phone-entered month and year as Feb 1961. It also accepts a year on its own
  and still explains invalid entries and dropped days. (accepted: fixed by W40.fix-android-walkthrough-segment-date)

## FIXED (2026-11-30) — Capture mode was easy to miss before shooting

- Live Capture shows its mode picker above the connection controls. Once the batch starts, **This session**
  shows the mode in use and **Next session** controls the saved mode for the next batch.
  (accepted: fixed by W40.fix-android-walkthrough-capture-mode)

## FIXED (2026-11-30) — Keychain prompts when opening Settings › Capture

- Capture settings checks only whether a saved Drive sign-in exists. Configure opens the saved client secret
  for editing. Local capture mode and box and folder label controls are available as soon as the tab opens.
  [Walkthrough evidence](../verification/sessions/processor-1-returned.md#part-2--android-live-capture-2026-11-30).
  (accepted: fixed by W40.fix-android-walkthrough-capture-keychain)

## FIXED (2026-11-30) — Old drained Drive reports could hold Finish during Wi-Fi capture

- A restored session with only drained relay reports can finish after a direct phone reports its queue
  and Drive is unavailable. An outstanding relay upload still keeps its group open until the scan and
  the phone's newer zero confirm the drain. (accepted: fixed by W40.fix-android-walkthrough-drive-finish)

## The next queued Live Capture card keeps the previous card's values (2026-12-02)

- When a second document segment is already complete when the operator saves the first tag card, the next card shows the second segment's pages but keeps the first card's subjects, date and quality. Saving it unchanged files the second document with the first document's values. A segment that arrives after the first card has closed is not affected. Confirmed independently by Codex and Claude. [Scratch runs](../verification/evidence/processor/W40.live-capture-queued-card-verify.md) Fixed: the card is keyed by its group, so each queued card opens with its own segment's values, and groups whose first seq ties keep arrival order. (accepted: fixed by W40.live-capture-queued-card-fix)

## FIXED (W49.proc-s068-check) — A remote gateway marked local passes as a reader on this Mac (2026-12-01)

- With Keep pages on this Mac on, a custom gateway whose URL names another host but whose local-model option is ticked is offered and selectable under "This Mac — free, offline", and the Processing tab shows its on-Mac lock message. Only Settings › Advanced warns that the URL is not on this Mac; a run would send the pages to that host. [Scratch run and patch](../verification/evidence/processor/W49.proc-s068-verify.md). Fixed by W49.proc-s068-check: a custom gateway counts as on this Mac only when its local-model option is ticked and its URL is a loopback address, in the reader picker, the Processing tab and the run itself; covered by `SettingsTabsUITests.testS068RemoteGatewayMarkedLocalCannotPassAsLocalUnderKeepPagesOnMac` in the VM (accepted: fixed by W49.proc-s068-check).

## A resumed run could switch its ChatGPT document breaks to the billed API (2026-12-01)

- Fixed by W49.proc-fix-s069. Resume restores the connection saved at Start for ordinary, paid-batch and mixed-PDF runs. If the saved subscription stops and Accounts is set to API Key, the operator can explicitly approve billed requests for this resume. Older journals without a recorded connection ask before using the OpenAI API. Saved window answers are reused. [Independent reproduction](../verification/evidence/processor/W49.proc-s069-check.md) (accepted: fixed by W49.proc-fix-s069).

## Typing an existing Live Capture collection's name skipped its date order (2026-12-01)

- Fixed by W49.proc-fix-s070. A name typed under New that matches an existing collection (exactly, or differing only in case) now files as if that folder had been selected, so its own date order re-dates unpinned folder- and text-dated entries before filing, matching its run record and the Reader. Pinned destinations, numbering and retry are unchanged. [Independent scratch check](../verification/evidence/processor/W49.proc-s070-check.md) (accepted: fixed by W49.proc-fix-s070).

## FIXED (W49.proc-fix-s074) — A failed scan read could make ambiguous printed references jump to lower-page entries (2026-11-30)

- In a synthetic book with both foot-of-page entries and chapter endnotes numbered 2 and 3, the complete output left the references unlinked. When the note scanner could not read the intervening page, the saved PDF linked both references to the entries at the foot of the first page. Claude independently confirmed it on fresh books. [Scratch books and exact destinations](../verification/evidence/processor/W49.proc-s074-verify.md) · [independent check](../verification/evidence/processor/W49.proc-s074-check.md). Fixed by W49.proc-fix-s074: an incomplete read still looks for the notes section on the pages it did read, and every number printed there keeps the same number at the foot of a body page unlinked; if a page after the notes heading was unread, no foot-of-page link is made in that book. Complete reads are unchanged (accepted: fixed by W49.proc-fix-s074).
- One case is left as it was. When no notes heading is visible and an unread page falls in the second half of the book, that page could itself be the notes heading, and only dropping every foot-of-page link in the book would be certain to match the complete read. In the synthetic book with only foot-of-page notes and its middle page unread, that rule would remove both correct links. Owner, 2026-12-02: the links stay, and since W49.proc-s074-unseen-opener a Process Files run names each scan page the note-link pass could not read and says the note links in that document may be incomplete or go to the wrong note. Since W49.proc-s074-notice-live, Live Capture (run-log notes and the Finish summary) and manual review filing (preview and filing result) say so too (accepted: owner, 2026-12-02; notice shipped by W49.proc-s074-notice-live).

## FIXED (W49.proc-s112-verify) — Printed-note linking could fail without warning

- A patch failure, expired scan budget, or unavailable qpdf could leave a readable PDF with missing links and no warning. Process Files, Live Capture, and Manual Review now keep the verified PDF and report the reason. When scanning stops early, the warning includes the remaining scan pages. Cancellation still stops publication. [Scratch reproduction and patched checks](../verification/evidence/processor/W49.proc-s112-verify.md). (accepted: fixed history, W49.proc-s112-verify)

## FIXED (W49.proc-s117-verify) — Printed-note linking held both qpdf object graphs in memory

- The writer releases the original qpdf object graph before reading the rewritten PDF. It keeps the page order and prior annotation counts needed to verify the new links. On the 500-page scratch PDF, median parent peak memory fell from 208.22 MiB to 198.98 MiB. [Scratch measurements and checks](../verification/evidence/processor/W49.proc-s117-verify.md). (accepted: fixed history, W49.proc-s117-verify)

## FIXED (W49.proc-fix-s067) — Adoption could verify a PDF changed after inventory

- A same-size PDF edit could pass conversion and verification because the first content hash was taken during conversion. Inventory now records a SHA-256 fingerprint, conversion refuses a mismatch before preparing a new filing, and verification checks the current source and the filing against inventory. An inventory without a fingerprint must be rerun. The headless adoption regression covers an equal-length edit with Finder tags intact. [Original run](../old/W49.proc-arch-review-20261130.md#adoption-reproduction), [independent reproduction](../verification/evidence/processor/W49.proc-s067-verify.md). (accepted: fixed history, W49.proc-fix-s067)

## FIXED (W50.rc-onboarding-sample, 2026-11-29) — Free first run could leave Start blocked

Fresh setup selects Apple Vision and now starts with No tagging when no mode has been chosen.
Process Files also offers **Use No tagging** when the current tagging choice blocks Apple Vision.

## FIXED (W50.beta2-proc-manual-tagging-overhaul) — Manual Tagging was attached to the Process Files window

- Manual Tagging Review now moves and resizes independently. Its scan pane has zoom and pan controls, and its heading distinguishes the previous folder or box label from the active document. The Subject field supports native tag navigation and autocomplete. Date accepts forms such as `1-30-1958` and explains year-only results. (accepted: fixed history, W50.beta2-proc-manual-tagging-overhaul)

## FIXED (2026-11-29) — Folder intake and unclear controls in the Processor route audit

- **Add Files** accepts a selected folder and opens the tree choice. The native picker used to enter
  the folder without admitting it. Image and PDF selection still use the same picker and validation.
  (accepted: fixed history)
- **OCR Failures** shows the whole error under each filename. The file-list error uses readable text
  color, and a red icon marks the failed file. (accepted: fixed history)
- **Process Files** hides unrelated cloud estimates while the chosen on-device reader is missing
  or still downloading. Start describes the download it needs. (accepted: fixed history)
- **Live Capture** keeps both counts visible on the Discard button at minimum window width.
  **Capture** explains the Apple Vision fallback when the app's Gemma download is unavailable.
  **Tools** puts the key requirement beside Test Resolution, and Compare Models uses higher-contrast
  text for its missing-key message. (accepted: fixed history)
- **Review dialogs** use readable text for rotation, classification, page status and the flagged
  break. The Collection name field fits inside its sheet, Manual Tagging points to the fields
  below the images, and Segment & Tag identifies the remaining pages. (accepted: fixed history)
- **Process Files** names folders in its drop instructions and in the explanation beside disabled
  Start. The preservation-copy estimate uses readable text. The Accounts key wizard link covers
  all four providers, and Live Capture uses the exact name of the Process Files tab.
  (accepted: fixed history)
- **Interrupted Run** describes saved results before filing finishes. Pending Batch shows the
  model name once and only shows the key instruction when the current configuration lacks a
  key. (accepted: fixed history)
- **Processing History** spells out how many files succeeded and failed using the regular text
  color. The previous orange counts had 2.31:1 contrast in the Light sheet. (accepted: fixed history)

[VM audit evidence](../verification/evidence/processor/W40.proc-e2e-user-routes.md).
(W40.proc-e2e-user-routes-test-suite)

## FIXED (2026-11-29) — Workspace sign-in restrictions blocked ChatGPT document breaks

In **Settings › Accounts › ChatGPT for document breaks**, choose **Through Codex CLI**
when your workspace supports Codex. In **Settings › Processing**, choose **ChatGPT only** or
**Claude and ChatGPT together** for document breaks. The Codex route uses the CLI's saved
ChatGPT login and can use the executable installed with ChatGPT.app. The app checks the login
before sending pages and reports an exhausted workspace allowance as a resumable stop.
(W40.fix-processor-codex-cli-segmentation)

## FIXED (2026-11-30) — The model-launch check rejected the reviewed Codex document-break route

- The check recognizes the two reviewed Codex calls for sign-in and document breaks. An extra call in
  the Codex transport or a launch outside the reviewed boundary fails the check.
  (accepted: fixed by W49.proc-codex-model-guard)

## FIXED (2026-11-29) — Processor offered browser sign-in after choosing Codex for document breaks

- **Through Codex CLI** explains that an existing Codex ChatGPT sign-in is enough. **Check Codex sign-in**
  reports whether Codex is signed in and how to sign in if needed. When the CLI is missing, Settings
  explains how to make it available. **Continue with ChatGPT** appears under **By your ChatGPT plan**.
  (accepted: fixed by W40.fix-processor-chatgpt-settings-clarity)

## FIXED (2026-11-29) — Handbook and run history were hard to find

**Help › Handbook** opens the Settings Handbook alongside the existing diagnostics commands.
**Help › Run History** and **Window › Processing History** open the same processing log.
[Owner session evidence](../verification/sessions/processor-1-returned.md).
(W40.fix-processor-help-and-history-menus)

## FIXED (2026-11-29) — Detect and Verify missed Codex installed with ChatGPT

Processor checks the Codex executable bundled with ChatGPT.app when it cannot find a standalone
install in the usual locations. An executable path entered in Settings still takes precedence.
(W40.fix-processor-codex-cli-detect)

## FIXED (2026-11-29) — Process Files appeared to stall while writing PDFs

Process Files shows the photo name and its position while writing each PDF. Preparing and filing
have their own messages. Deferred writes run one at a time to limit contention in Apple Vision
while it builds the searchable text layer. The eight-photo scratch run isolated the long wait to
that layer. Warm parallel repeats were faster, so the timing trade-off is recorded in the completed
tracker. (W40.fix-processor-pdf-write-slowness)

## FIXED (2026-11-29) — The completed run's poor-OCR warning gave no way to inspect the page

- Process Files gives each flagged source an Inspect action and identifies flagged pages within rebuilt PDFs.
  The inspection shows the source scan and OCR text. The warning omits the benchmark methodology.
  [Owner session evidence](../verification/sessions/processor-1-returned.md).
  (accepted: fixed by W40.fix-processor-flagged-page-actionable)

## FIXED (2026-11-29) — Duplicate Tagging and Segmentation menus in Process Files

Settings › Processing now holds both dropdowns. Process Files summarizes tagging and explains when
Apple Vision or multi-page PDF rebuilding changes what applies. **Copy Source File Tags** has been
removed from Settings, and a previously saved preference now means **No tagging** for new runs.
[Owner session evidence](../verification/sessions/processor-1-returned.md).
(W40.fix-processor-main-dropdowns-and-tagging-cleanup)

## FIXED (2026-11-28) — Collection ID blocked Apple Vision before Start

Process Files offers **Turn Off Collection ID** beside Start when loose files need it and
Apple Vision is set to transcribe on its own. Nested folder-tree inputs can start with the saved
setting enabled. The Apple Vision estimate shows an approximate reading time before Start.
The estimate omits unused document segmentation charges, and the main screen drops the
Newspaper layout allowance box. (W40.fix-processor-vision-collection-id-block)

## FIXED (2026-11-28) — Post-intake Advisor disabled Save answers and Apply

The first intake into a new collection used to start sampling up to 40 pages and block both actions
while it ran. The Advisor opens with a route preview and usable defaults. Measure added files samples
the queued pages on request. Batch settings and the full comparison open on request, and any change to
this Mac's run settings is shown next to Apply. (W40.fix-processor-post-intake-advisor-disabled)

## FIXED (2026-11-29) — VisionOCRKit release builds required a testing flag

VisionOCRKit and its recognition helper build in Swift 6 with the standard release command. Processor
links the shared engine and searchable-PDF writer. The standalone app's batch model, reports, updater
and download and timing controls now build with the standalone app. Its regression suite and measurement
tool commands are in [VisionOCRKit's README](../packages/VisionOCRKit/README.md).
(W49.visionocrkit-swift6-cleanup)

## FIXED (2026-11-29) — VisionOCRKit carried the legacy download fallback

VisionOCRKit fetches all five helper archives from Archive Suite's `visionocrkit-models-1`
release. Each public asset's size and SHA-256 matches the installer pin.
(W49.visionocrkit-drop-legacy-source)

## FIXED (2026-11-28) — Smoke tests shared the Processor's recovery journals

The Process Files smoke and segmentation review checks now use separate scratch recovery directories
(W49.proc-review-undo). The old smoke cleanup targeted the operator's saved run. The two-input smoke
and both recovery checks passed with an existing saved run, whose journal matched its original checksum.

## FIXED (2026-11-27) — The live-capture journey exceeded the heavy lock's memory limit

- `PROCESSOR_JOURNEY=livecapture` (W40.d5: the macOS 27.2 guest plus the host's headless Android emulator) was stopped
  at 10.9 GB against the 10.8 GB limit for one heavy job (`verification/evidence/core/W40.h2-journeys.md`). Since
  W40.fix-livecapture-journey-memory the lane builds the companion APK before the guest boots and starts the AVD with
  `-memory 1536`; the journey peaked at 9.9 GB and was not stopped
  (`verification/evidence/processor/W40.d5-live-capture.md`, "Re-run 2026-11-27"). (accepted: fixed history)

## FIXED (2026-11-26) — A tag removed in the Processor's Tags window stayed on the files and came back

- Window ▸ Tags (W40.tag-window-processor) removed a tag from the Processor's two lists only: schema 1 of the archive's
  change log had no remove, so the Reader was not offered it and the next harvest put it back in Suggestions. Since
  W40.tag-window-processor-remove a removal is recorded like a rename (schema 2, an empty `to`; Undo withdraws it,
  Redo restores it), so the Reader offers it for the files; until the Reader applies it, the harvest still brings the
  tag back, as for a rename. The window offers no change to the suite's own tokens, so none is recorded.
  (accepted: fixed history)

## FIXED (2026-11-24) — The Android launcher icon differed from the Mac Processor icon

Raised in the owner's November 23 Processor guided session
([evidence](../verification/evidence/processor/W40.g3-owner-walkthrough-20261123.md)). Archive Capture's launcher
icon is now drawn from the Mac Processor icon's artwork by `release/make-app-icons.swift android`, as an adaptive
icon (blue gradient background layer, page-and-scan-beam foreground inside the safe circle), and was checked on the
emulator's launcher at two densities. (accepted: fixed history, W40.fix-android-launcher-icon)

## FIXED (2026-11-24) — Preservation filenames were hard to match to reading PDFs

- New copies take the filed PDF's base name, with the original extension and a page suffix when
  several originals made the PDF. The verified page map retains the filenames across paired PDF
  and companion renames.
  [Owner walkthrough evidence](../verification/evidence/processor/W40.g3-owner-walkthrough-20261123.md).
  (accepted: fixed by W40.fix-processor-preservation-names)

## FIXED (2026-11-24) — Collection interview opened before files were added

- Process Files opens About the collection after it accepts files for a new output folder. Changing the
  destination with files already queued offers the interview for the new collection. Saved answers stay
  in place, and Settings › Processing › "Compare routes & trade-offs…" (the Advisor, which replaced the interview in
  W49.proc-settings-advisor-advanced) holds the same questions at any time.
  [Owner walkthrough evidence](../verification/evidence/processor/W40.g3-owner-walkthrough-20261123.md).
  (accepted: fixed by W40.fix-processor-collection-prompt-intake)

## FIXED (2026-11-24) — Reading settings were hard to scan

- Reading starts with the reader in use. The OCR backend picker and Apple Vision controls appear near the top,
  and expanded details hold the longer explanations and measurements.
  [Owner walkthrough evidence](../verification/evidence/processor/W40.g3-owner-walkthrough-20261123.md).
  (accepted: fixed by W40.fix-processor-reading-scan)

## FIXED (2026-11-23) — Help text at the bottom of General settings

- The fixed-size General panel has room below the full Settings shown explanation.
  [Owner walkthrough evidence](../verification/evidence/processor/W40.g3-owner-walkthrough-20261123.md).
  (accepted: fixed by W40.fix-processor-general-padding)

## FIXED (2026-11-23) — Processor first-launch notice

- The notice now says “Keep files for this app stored locally” and explains the risks of using cloud drives.
  [Owner walkthrough evidence](../verification/evidence/processor/W40.g3-owner-walkthrough-20261123.md).
  (accepted: fixed by W40.fix-processor-local-notice)

## FIXED (2026-12-05) — Processor first-launch prompts overlapped

- On a clean install, the local-storage alert covered the Secure API Key Storage sheet. Processor now
  waits for the alert to close before showing the Keychain sheet and for that sheet to close before
  showing any remaining automatic setup prompt.
  [Sonoma evidence](../verification/evidence/core/W50.rc-older-macos-functional.md) ·
  [Sequoia evidence](../verification/evidence/core/W50.rc-sequoia-vm-smoke.md).
  (accepted: fixed by W40.fix-processor-stacked-first-launch-modals)

## FIXED (2026-11-28) — Processor Settings made common controls hard to find

- Processing puts the privacy switch and setup questions beside the workflow presets. A single
  explanation covers the grayed-out readers. Search opens the matching control or group across
  tabs. Appearance has its own tab, Models holds downloads, and the light Settings background
  distinguishes the grouped controls. A saved choice offers the specific setting it will inherit.
  [Owner session evidence](../verification/sessions/processor-1-returned.md).
  (accepted: fixed by W40.fix-processor-settings-reorg-and-search)

## FIXED (2026-11-28) — Keychain prompts when opening Settings › Accounts

- Accounts checks only whether credential items are present. It shows API key status and opens one
  protected editor when the operator chooses a provider. A saved ChatGPT sign-in has its own check
  before Accounts reads its details. Refreshing the list after a key change also checks item presence.
  [Owner session evidence](../verification/sessions/processor-1-returned.md).
  (accepted: fixed by W40.fix-processor-accounts-keychain-prompts)

## FIXED (2026-11-29) — Processor copy obscured route and filing choices

- The Advisor shows a shorter route comparison and links to the Settings Handbook. Models shows download size,
  speed and reading quality together. Process Files names both folder intake options, explains why folder labels
  still apply when Collection ID is off, and labels the applied rotation on the file row.
  [Owner session evidence](../verification/sessions/processor-1-returned.md).
  (accepted: fixed by W40.fix-processor-ui-copy-and-text-reduction)

## FIXED (2026-11-23) — Keychain prompts when opening Processor or starting wired capture

- Process Files checks for saved provider keys without opening them and reads the chosen credential when
  the operator uses it. Live Capture checks Drive once at Start and uses the connection state for status
  and pairing. If the stored Drive credentials require approval, USB and Wi-Fi still start and Settings ›
  Capture remains the place to grant access. Sessions with recorded Drive traffic still wait for a drain
  check when Drive is configured.
  [Guided-session evidence](../verification/evidence/processor/W40.g3-owner-walkthrough-20261123.md).
  (accepted: fixed by W40.fix-processor-keychain-prompts)

## FIXED (2026-11-23) — Live Capture Finish could wait on Drive after wired pages were staged

- An idle Drive queue report no longer adds a relay scan to Finish. A session with actual relay activity still
  waits for a scan or outstanding uploads as appropriate. A stalled scan now tells the operator how to cancel,
  check Drive sign-in, and restart the connection. The scratch replay filed both wired PDFs after cancelling and
  retrying Finish, and verified both preservation copies against the source bytes.
  [Guided-session evidence](../verification/evidence/processor/W40.g3-owner-walkthrough-20261123.md).
  (accepted: fixed by W40.fix-live-finish-settle)

## FIXED (2026-11-23) — Imported cluster pages could stay sideways

When rotation is enabled, matched pages use the on-device Vision check, including in comparative modes.
If Vision cannot establish a direction or rotation is Off, the image keeps its displayed orientation.
The PDF places the imported words using the corrected image, and its header still credits the cluster.
See W49.proc-import-rotation.

## FIXED (2026-11-23) — Advanced reading comparisons used different sets of answered pages

The Advanced Reading range now compares OCR accuracy on pages both readers answered and shows the score with
failures counted as zero. Four comparisons with Sherlock Qwen3.5 9B tie on common answers under the 0.49-point
rule. The two Qwen3.8 27B comparisons also tie when failures count as zero. Benchmarked price and throughput
appear separately, with cluster hardware named. Owner call 15 still governs eligibility. (accepted: fixed by W46.p18-reader-comparisons)

## FIXED (2026-11-23) — Processor PDF write and iOS relay gate checks

The Processor write lint pins the catalogue-aware PDF writers and the recovery test's scratch fixture write.
Its mutation proof checks that changing the fixture's destination fails the lint. The standalone iOS relay test
compiles the app's queue-status type alongside the Mac client. See gate-fix.

## FIXED (2026-11-22) — interrupted filing could drop saved OCR state

Process Files verifies the PDF and catalogue companion before retiring the journals for saved readings.
If a final path is obstructed, the working files and their prepared plan stay available for Resume Run.
A partial paid submission keeps a local copy of its provider record after its known results are filed.
See W49.storage-processor.

## FIXED (2026-11-22) — Benchmark cluster pricing omitted capped attempts

ArchiveOCRBench's per-kind whole-page cluster estimates now use the same attempted pages as strict accuracy,
including metered failures. The overall estimate still uses answered pages from the 99-image panel, as does the
collector's token summary. (W46.p18-kind-attempt-cost)

## FIXED (2026-11-22) — Improve OCR replaces hidden search text on the original scan

Improve OCR supports single suite searchable PDFs and updates the hidden layer of eligible image-and-text pairs even
when the scan is rotated, cropped or annotated. When the new reading cannot align with the scan, it remains
searchable and selectable at approximate positions. A standalone page keeps its original XMP header and provenance.
The review reports unsupported layer formats and candidate verification failures before acceptance. (W49.proc-reocr-searchable)

## FIXED (2026-11-22) — Improve OCR ranking price check depended on the OpenRouter price cache

Check 3 in the headless ranking test could fail when the cached Gemini 3.8 Flash endpoint matched the
direct Gemini rate. The test now uses fixed equal-price and higher-price cases and verifies both the
per-1,000-page cost and the selected-page estimate. (W47.reocr-price-check)

## FIXED (2026-11-27) — The Advisor's Range contrast audit could lose track of the flagged text

The light-mode audit sometimes received a contrast finding whose element XCTest could not read back. The audit
now uses the finding's description to locate the text and measure it from the screenshot. An unresolved finding
still fails. In the original light-mode investigation, flagged Range text measured at least 13.9:1.
See W49.proc-audit-range-contrast-intermittent (`cb909b93`) and the
[off-screen audit record](../verification/evidence/core/W40.e4-coverage.md#rerun-on-a-normal-build-w49ui-fails-under-coverage-2026-11-27).

## FIXED (2026-11-21) — Accounts Validated badge contrast

The green label measured 2.07:1 in light mode on baseline `cb394d05`. The badge now uses the system text
color and keeps its checkmark seal. The off-screen accessibility audit measured 14.13:1 in light mode and
10.80:1 in dark mode (W49.proc-validated-contrast).

## FIXED (2026-11-22) — The key wizard labels an empty key field Validated (S-024)

The wizard now reports a refused Keychain save separately from the provider check. Accounts shows
**Save failed** for the affected key, even when the field is empty. The key stays in the wizard for another try.
See W49.proc-fix-s024 and the [original VM reproduction](../verification/evidence/processor/W49.proc-suspects-messages-check.md).

## FIXED (2026-11-23) — The OpenAI gateway preset contradicted its help (S-025)

The preset explains that GPT-5.4 mini supports reasoning and uses OpenAI’s default. OCR and text
requests to the public OpenAI gateway use `max_completion_tokens`. Other compatible gateway
addresses use `max_tokens`. No OpenAI key was available to capture a live reply.
See W49.proc-fix-s025 and the [VM evidence](../verification/evidence/processor/W49.proc-suspects-messages-check.md#s-025-fix--openai-preset-help-and-request).

## FIXED (2026-11-24) — Codex and Gemini usage-limit messages promised a retry (S-018)

Only the Claude CLI waits for the usage window and reads the page again. The unverified Codex and Gemini
adapters fail the page on a usage limit, and their message now says the page was not read and gives the
reset when the CLI printed one; it no longer says the app paces and retries. See W49.proc-fix-s018 and the
[VM evidence](../verification/evidence/processor/W49.proc-suspects-messages-check.md#s-018-fix--codex-limit-message).

## FIXED (2026-11-23) — Comparative rotation could leave scans sideways without a warning (S-029)

Both comparative modes report a failed check in the completion summary and the optional run log.
Apple Vision still checks the page locally. The summary distinguishes pages left unturned from pages
that were turned but still need checking. See W49.proc-fix-s029 and the
[original VM reproduction](../verification/evidence/processor/W49.proc-suspects-messages-check.md).

## FIXED (S-030) — Process Files counts each failed source path

- The completion summary counts files in different folders separately even when they share a name. The
  opt-in run log lists each failed source path with its own reason and available error code. A successful retry
  clears the entry for that source path. [Independent VM reproduction](../verification/evidence/processor/W49.proc-suspects-messages-check.md).
  (accepted: fixed by W49.proc-fix-s030)

## FIXED (S-021) — Android retries segment completion after a failed Drive write

- Android keeps the completion and its tags queued until Drive accepts the write. It retries while paired and recovers a pending completion after re-pairing or app restart. [Scratch evidence](../verification/evidence/processor/W49.relay-suspects-check.md). (accepted: fixed by W49.proc-fix-s021)

## FIXED (S-038, 2026-11-23) — Finish could file a relay document before its last photo arrived

- Both companions report their pending relay pages. Finish waits before completing an open document
  when the relay reports an outstanding page. A newer zero from the same phone also clears the hold
  after switching to Wi-Fi or USB. The scratch run held the last page, then filed both image sheets.
  (accepted: fixed by W49.proc-fix-s038)
  [Original evidence](../verification/evidence/processor/W49.relay-suspects-check.md) ·
  [Regression](scripts/check-relay-finish.py) ·
  [Relay contract](../SPEC/relay-object-format.md#relay-drain-before-finish)

## FIXED (S-113) — A different phone could bypass the Drive check at Finish

- Finish keeps the session open and reports when Drive fails to check for more photos and a phone in
  the saved relay history has yet to check in directly. Finish can still proceed offline when every
  phone in the drained history reports its queue empty over a direct connection. [Verification evidence](../verification/evidence/processor/W49.proc-s113-verify.md).
  (accepted: fixed by W49.proc-s113-verify)

## FIXED (S-114) — Capture settings hid Google Drive client secret failures

- Configure explains when macOS Keychain access fails and how to retry. After an edit, a failed save leaves
  the secret available for retry. Sign in starts only after the secret is saved. Opening Capture still
  checks quietly for a saved sign-in. [Verification evidence](../verification/evidence/processor/W49.proc-s114-verify.md).
  (accepted: fixed by W49.proc-s114-verify)

## FIXED (S-039) — Stage for later offered already-processed photos

- Live Capture now withdraws successfully filed photos from the handoff and keeps the original JPEGs
  in the Backup Folder. A repeat selection or an identical phone retry no longer starts another read.
  An interrupted run keeps its recoverable work, including when the PDFs were filed but the capture
  receipt could not be saved. (accepted: fixed by W49.proc-fix-s039)
  [Original VM reproduction](../verification/evidence/processor/W49.proc-suspects-money-check.md).

## FIXED (S-032) — A missing segmentation credential is shown before OCR

- Start checks the selected document segmentation route and explains which credential is missing. The Start button and shortcut are blocked before reading pages. Manual segmentation, pre-grouped photo runs and runs without tagging can start without the unused credential. [Original VM reproduction](../verification/evidence/processor/W49.proc-suspects-money-check.md). (accepted: fixed by W49.proc-fix-s032)

## FIXED (2026-11-28) — Missing local models and OCR Failures cancel

- Process Files blocks Start and ⌘R when the selected on-device reader, managed reader or required local segmenter is unavailable.
  The Start explanation offers an app-managed reader download or directs the user to the relevant settings.
  Cancel in OCR Failures stops the run, closes the sheet and leaves resumable work available.
  [Owner report, rows 20–21](../verification/sessions/processor-1-returned.md).
  (accepted: fixed by W40.fix-processor-undownloaded-local-model-start)

## FIXED (S-026, 2026-11-24) — Batch OCR bypassed the file-size target

- Anthropic, Gemini and Mistral batch requests now scale each image toward the run's standard size, as direct OCR
  does. At 100% and 3 MB, a 12.3 MB 2000×1500 scan went up at 985×739 (602,467 B) by both routes, byte for byte.
  The 2,048-pixel cap still applies. Since W49.proc-ocr-scale-by-pixels (2026-11-27) the target is checked against
  the upload JPEG, not the input file's bytes, so an uncompressed TIFF/PNG or maximum-quality JPEG is no longer
  over-shrunk; direct and batch still match. (accepted: fixed by W49.proc-fix-s026)
  [Scratch VM verification](../verification/evidence/processor/W49.proc-suspects-money-check.md#s-026-fix-verification).

## FIXED (S-027, 2026-11-23) — A stored Batch flag affected standard OpenAI runs

Process Files uses the standard estimate and offers per-page readers and institutional computing imports
when the selected direct provider has no batch OCR. The saved Batch preference still applies when
returning to a provider that supports it. [Scratch VM verification](../verification/evidence/processor/W49.proc-suspects-money-check.md#s-027-fix-verification) (W49.proc-fix-s027).

## FIXED (S-051, 2026-11-22) — A refused batch create shows the provider's reason

A confirmed first-create refusal clears its empty batch journal and shows the provider's reason.
An incomplete reply, an unusable job ID, or a server error keeps the journal for review. Earlier
acknowledged jobs stay resumable. Any completed PDF work in a mixed run stays recoverable.
[Scratch evidence and regression](../verification/evidence/processor/W49.proc-s051-verify.md) (W49.proc-fix-s051).

## FIXED (S-052, 2026-11-21) — Process Files reports failed gateway label requests

The run summary counts labels with usable gateway fields and reports failed attempts separately.
The charge covers every attempt. Vision proposals and warnings for empty markers still appear.
[Scratch evidence and regression](../verification/evidence/processor/W49.proc-s052-verify.md) (W49.proc-fix-s052).

## FIXED (S-053, 2026-11-21) — Process Files explains when the gateway lacks the label model

When the gateway returns `model_not_found` for a label request, the run summary explains that
GPT 5.6 Luna was unavailable through the configured gateway. The app keeps the PDFs, Vision
proposals, and separate gateway success and failure counts. [Scratch evidence and regression](../verification/evidence/processor/W49.proc-s053-verify.md) (W49.proc-fix-s053).

## FIXED (S-034, 2026-11-23) — Copy source file tags dropped Finder tags from collection labels

Process Files with Collection ID keeps the Box and Folder markers in both modes. Copy source file tags
preserves every copied tag on label and document PDFs, including copied type and Sent With tags after a
classification edit. [Independent VM evidence](../verification/evidence/processor/W49.proc-suspects-filing-check.md).
(accepted: fixed by W40.fix-processor-copy-label-tags)

## FIXED (S-035, 2026-11-25) — Paid-batch Resume bypassed three reviews

- Resume Batch now shows the reviews a fresh run shows: the whole-run page review (unless the Documents switch was off
  at Start, which the journal keeps), the box/folder confirmation and the final tagging review, then collection names.
  Regression `ReviewDialogsJourneyUITests.testPaidBatchResumeReviewGates` and the headless `ResumeReviewGatesProbe`
  (saved on and off). [Original independent VM evidence](../verification/evidence/processor/W49.proc-suspects-filing-check.md).
  (accepted: fixed by W40.fix-processor-resume-reviews)

## FIXED (S-036, 2026-11-23) — Collection names could file PDFs outside the selected folder

- Review Collection Names requires a single folder name before confirmation. Filing refuses invalid collection names and linked collection or segment-JSON directories. [Original independent VM evidence](../verification/evidence/processor/W49.proc-suspects-filing-check.md). (accepted: fixed by W40.fix-processor-collection-name-filing)

## FIXED (S-050, 2026-11-25) — Ordinary Resume bypassed two reviews before tagging

- Resume Run shows the whole-run page review unless the user turned it off before Start (the pending run keeps that
  choice), then the box/folder confirmation and the final tagging review. As on a fresh run, the documents are not
  reviewed a second time after tagging. A resumed mixed-PDF run keeps its saved choice too. Regression
  `ReviewDialogsJourneyUITests.testOrdinaryResumeReviewGates` (saved on and off). [Original VM
  evidence](../verification/evidence/processor/W49.proc-s050-verify.md). (accepted: fixed by W40.fix-processor-resume-reviews)

## FIXED (S-048, 2026-11-24) — a file added again is listed and read once

- Process Files leaves out a file already in the list, however it is named (device and inode), and says so;
  the run refuses a repeated source before any request. Regression `NamesEstimateJourneyUITests.testRepeatedAddListsThePhotoOnce`
  in the VM: one row, one request and one PDF for each route. [Verification record](../verification/evidence/processor/W49.proc-s048-verify.md)
  (accepted: fixed history, W49.proc-fix-s048)
- Was: the same photo chosen twice, or chosen and then dropped from Finder, gave two rows and two OCR requests
  (reproduced 2026-11-21, Codex gpt-6.2-sol, `1f5cc337`); the run then stopped at catalogue filing with no PDF
  (independently confirmed 2026-11-24, Claude Opus 5.5, `0a954a3e`). (accepted: fixed history)

## FIXED (S-047, 2026-11-26) — a window split no longer leaves the enclosure without a way to name its cover

- Was: when a window split the OCR's two-page letter, the exact-cover check dropped the proposed relation and the
  enclosure got no Sent With, with no way to say which document was the cover. Independently confirmed 2026-11-24
  (Claude Opus 5.5, `732f5920`). [Scratch evidence](../verification/evidence/processor/W49.proc-s047-verify.md).
  Now (owner call 33, W49.proc-s047-cover-select): the dropped proposal stays dropped, and document review's
  "Sent with:" choice on the enclosure's row offers the earlier documents in its collection; the named one's final
  date becomes Sent With, blank leaves none. (accepted: fixed history)

## FIXED (S-046, 2026-11-23) — the Documents switch controls the fresh whole-run review

- Fresh Process Files runs with model-proposed document boundaries pause before tagging by default.
  Turning **Review document segmentation** off skips that pause. Other confirmations still apply.
  [Verification record](../verification/evidence/processor/W49.proc-s046-verify.md)
  (accepted: fixed in W49.proc-s046-review-toggle, 3d07b226).

## FIXED (S-045, 2026-11-26) — Live Capture names a document whose tagging call failed

- A refused tagging request still files the PDF with its OCR text and date and no model subjects, but its row now
  says so with the reason, and Finish adds a ⚠️ note naming the filed file and the reason.
  [Evidence](../verification/evidence/processor/W49.proc-fix-s045.md). (accepted: fixed in W49.proc-fix-s045)

## FIXED (S-049, 2026-11-21) — the README describes the folder intake prompt

The README describes the **Preserve the folder tree?** prompt for a folder with subfolders.
Verified at baseline `37dbe229` in `OCRView.admit`, `OCRView.answer`, and `ProcessFilesTree.collect`
(W49.proc-s049-verify).

## FIXED (S-044, 2026-11-21) — the Cost Estimate includes correspondence names

With fresh OCR, Automatic tagging and ranked Names, the estimate prices the expected names calls on the
run's text route. The Names row contributes to both the standard and batch totals. The same term is included
in run history and Live Capture's spend estimate (W49.proc-fix-s044).

## ✅ CLOSED (W49.proc-remove-segment-json) — legacy segment JSON export removed

Process Files and Live Capture file the PDF with its catalogue companion. For tagged documents it holds dates,
correspondence names, item fields and rating. Notes and Reader use the catalogue for Zotero (W49.storage-notes-zotero).
OCR-only runs keep role-less names in the transcription, where Reader's full-text search can find them (owner,
2026-11-27, W49.proc-local-names-catalogue-owner-ok). Pre-OCRed runs skip name and item-field calls that would use
an existing text layer (owner, 2026-10-30).

## ⚠️ LIMITATION (W49.proc-resume-standard-runs, 2026-11-20): what an interrupted standard run can still lose

`ProcessorAppDelegate.applicationShouldTerminate`, `OCRProcessor.requestStop` / `finishPageDrainIfAsked`,
`pendingRunMissingNote`; contract `scripts/test-run-quit-resume.sh`. A quit or Stop now waits for the pages being read,
on the standard route and the mixed-PDF route (W49.proc-stop-saves-inflight), and for a batch submission's reply
(W49.proc-quit-waits-batch-submit); these cases still cost pages.
- **Stop Now, and Quit Now, still drop the pages in flight**, which a resume reads again; during a batch submission
  they cut the create request off, leaving the "outcome is uncertain" journal. (accepted: they are the answers that
  stop at once for a page or a request that hangs; the default Stop and quit wait)
- **A crash loses the pages in flight**, at most one per OCR worker (Settings › Parallel OCR workers, default 4);
  a resume reads them again. (accepted: a request whose process dies has no answer to save, and the count is the
  user's own worker setting)
- **A crash or quit during segmentation review, tagging or collection review resumes without re-buying or re-asking what already landed.** Its OCR is
  not repeated; both standard runs (`PendingRun`) and paid batches (`PendingBatch`, kept alive through post-OCR stages)
  persist automatic tagging answers (`taggingProgress`), collection identification extractions and clusters, Auto-date
  prefetches, and confirmed review answers (per-page segmentation, box/folder, manual tagging, manual segment & tag, and
  collection review) in `postOCRProgress` as they land and reuse them on resume (W49.proc-unified-pipeline-1,
  W49.proc-resume-later-steps). Only calls still in flight at the moment of a crash are asked again.
  (accepted: fixed history, W49.proc-resume-later-steps)

## ⚠️ LIMITATION (W47.wh-whole-page-large, 2026-11-20): Qwen3.6 27B reads newspapers whole on a tie measured elsewhere

`OCR/NewspaperPageReader.swift` `wholePageReaderIDs`, applied in `PageReaders.reader`; row `whole-page-large` and rule
`layout-large-reader-whole` in `03-layout.md` §4.
- **The tie is 15 pages in another metric, on raw regions and another build.** Qwen3.6-27B scored 0.967 whole against
  0.965 on DocLayout-YOLO's raw regions (NewsBench overall, 1-CER, 15 L9 pages, `E-layout.md` claim 34), on FarmShare's
  vLLM build, not the OpenRouter route the app pins (chutes fp8), and not on PP-DocLayoutV3 or the app's partition
  (accepted: owner, 2026-11-19, call 15, "release as measured").
- **Only Qwen3.6 27B.** No other reader has whole against regions measured on newspapers, so premium readers keep the
  detector (accepted: owner, 2026-11-06, call 5, "detector until the measured exception exists"); the app offers no
  27B-class Mac reader (queued: W46.ocr-mac-27b).

## ⚠️ LIMITATION (W47.wh-readers-lost, 2026-11-20): lower-scoring readers the Processor does not offer yet

`Settings/SettingsRouteTable.swift` (`Route.lowerScoring`), `Settings/SettingsTabs.swift` (`RouteTier`); the rows are in
`segbench-results/settings-routes.json`, offered in the Reader menu and the Advisor while Settings › Advanced › "Offer
lower-scoring and experimental choices" is on, and in Improve OCR. Every
lower-scoring row runs since W47.wh-readers-lost-clients (the on-device model through `OCR/OnDeviceModelClient.swift`).
- **Azure Document Intelligence and AWS Textract are rows but not offered.** Both read all 96 since
  W47.wh-readers-lost-vendors-read (90.90 and 88.45 on the 95, under Mistral OCR 4.1's 93.01, so lower-scoring), and
  the rows say "not offered": the Processor has no client for either and will not get one (accepted: owner, 2026-11-20,
  call 25, "It would be a bit much to build whole clients just for these inadequate readers").
- **Transkribus remains a 25-page spot check.** The owner declined the remaining 71 uploads and the service stays
  out of Processor (accepted: owner, 2026-11-20, call 25).

## ⚠️ LIMITATION (W47.wh-yolo-scans, 2026-11-20): what the scanned-newspaper detector does not yet do

`OCR/NewspaperPageReader.swift` (`NewspaperDetector`), VisionOCRKit `ScanNewspaperLayout`; the switch is in Settings ›
Advanced › Lower-scoring and experimental choices, off by default.
- **The 4.6-point lead used raw crops.** GLM-OCR, PaddleOCR-VL 1.5, LightOnOCR-3 4B and Qwen3.6 27B read them
  on 15 L9 scans, 14 from one Library of Congress collection. Processor uses masked regions and outside crops
  (W46.layout-partition-fix), and Qwen3.6 27B now reads the whole page. The app's accuracy gain is unmeasured.
  Photographed newspapers always use PP-DocLayoutV3 (accepted: owner, 2026-11-19, call 15, "release as measured";
  on 19 photographed clippings, provisional truth, PP-DocLayoutV3 minus DocLayout-YOLO is +4.7 [-0.5, +11.1], a tie,
  `segbench-results/layout-photo-newspapers.md`).
- **Pictures are left out on this route.** As the measured arm did, DocLayout-YOLO's figure boxes (some headlines among
  them) are not read as regions; text Vision finds in them is read as leftover lines (accepted: owner, 2026-11-19,
  call 15, "release as measured": the measured arm drops them).
- **Time and memory:** about 2 s a page for Core ML detection on the CPU (median 2.05 s over the 15 scans) and 0.18 s
  for the layout processing, against PP-DocLayoutV3's 0.19 s on other pages; the whole Processor's peak footprint was
  636 MB over the 15 pages (`scan-layout-parity.md`) (accepted: the measured cost of the detector the owner released).

## ⚠️ LIMITATION (W46.layout-photo-newspapers, 2026-12-09): photographed clippings mostly miss the newspaper plan

`OCR/NewspaperPageReader.swift` (`NewspaperPagePlan.usesRegions`, `prepare`'s quad). On 19 photographed newspaper
clippings scored on model-agreed provisional truth (`segbench-results/layout-photo-newspapers.md`), with the Mac
PaddleOCR-VL 1.6 4-bit reader:
- **The kind gate reads all 19 whole on the owner's files.** Their `Clippings` Finder tag makes the kind `clippings`,
  which `usesRegions` never plans; untagged, the column rule's 200-line floor still passes only 2 of 19 (median 118
  lines). PP-DocLayoutV3's plan scores 76.0 against 57.3 for the whole page (+18.7 [+6.8, +31.8], an upper bound since
  the bench loop has no repetition guard); `segbench-results/newspaper-photo-kind-gate.md` (accepted: W52.newspaper-clipping-column-gate shipped the tag-free narrow-clipping shape route; human re-fit queued: W46.newspaper-recheck-human).
- **Four of 19 fail the quad's confidence check on the app's upright image and are read whole.** S-239 traced
  n033 to the image decode used by the benchmark. Vision scored the same corners 0.00 on the app's upright
  image and 0.99 on the stored-pixel decode. Using the no-quad plan where the quad fails ties on the clippings
  (+1.8 strict NES). Across Real5 Skew, the no-quad plan scores 9.5 points below reading the whole page
  (`segbench-results/newspaper-quad-fallback.md`) (accepted: measured, W52.newspaper-quad-fallback-noquad, 2026-12-09).
- **The whole-page read-poorly check over-flags photographs.** Vision on 3 x 3 tiles at 0.20 flagged 4 of 11 good
  whole readings of these clippings (caught 7 of 8 poor); the region check flagged 0 of 14 good plan readings (caught
  2 of 5). Both flags ship on the 15-scan calibration (accepted: owner, 2026-12-09, W49.proc-read-flag-newspaper-app
  and -whole-app; W46.newspaper-recheck-human re-scores the cuts on checked photographs).

## ⚠️ LIMITATION (W47.wh-mixed-preflag, 2026-11-20; removed from the app 2026-11-24): the mixed-page pre-flag

- **"Read handwriting on typed pages" and its pre-flag download are gone from the app** (owner, 2026-11-24,
  `W49.proc-pipeline-prune-ok` 2: the switch was unmeasured on mixed pages, n = 2, and slowed Mac reading about 140
  times). Routing by kind is the two-way split, so a typed or printed page with a signature or margin note is read by
  the run's model and its handwriting may be missed. VisionOCRKit keeps `MixedPagePreflag` and its parity check for
  2.0 (queued: W46.kinds-mixed-truth).

## ⚠️ LIMITATION (W49.proc-pipeline-prune-apply, 2026-11-25): what the owner's pipeline simplifications leave open

- **A collection's day-first date order reaches the one metadata call (W49.proc-metadata-unified-apply, 2026-12-03) and
  the local Mac tagging call (W49.proc-metadata-unified-mac, 2026-12-03, Option b)**, as well as the Reader's
  folder-date confirmation (`W49.reader-folder-date-day-first`). Only the local Mac trace call and the manual
  auto-date's trace do not carry it. (accepted: Option b keeps the four separate calls on local Mac models until a
  stronger local model clears the unified bar)

## FIXED (W40.fix-processor-merged-classification-stale, 2026-11-23) — The Files pane left merged PDF classifications stale

An edit updates the selected page's classification in an unfiled merge, including searchable pages. If the source
cannot be identified safely, the Files pane reports that the merged header could not be updated. For filed PDFs,
the status explains that the change applies to the working list and the PDF still has its saved classification.

## ⚠️ LIMITATION (W47.wh-read-flag-readers, 2026-11-19): what the read-poorly flag for other readers does not do

`OCR/ReadQualityDisagreement.swift`; figures in `segbench-results/post-read-flag.md` §"Each reader's own cut".
- Every reader's cut but Gemini 3.7 Flash's was fitted on the 96 plain photographs only. On a damaged capture Vision
  reads worse, so the same cut may flag more good pages (Gemini's plain-photo cut flagged 21% of its good damaged
  readings). The run summary names the benchmark images and the poor readings each flagged reader caught at its fitted cut
  (queued: W46.post-read-flag-readers).
- Claude Sonnet 5.5 and Mistral OCR pages are never flagged: their cuts hold the 5% ceiling but caught none of their
  poor readings on the 96 (0 of 2, 0 of 7) (accepted: owner, 2026-11-19 walkthrough, call 17: a flag would only be
  false alarms; W47.wh-read-flag-cm declined).
- Gemini 3.8 Flash, Gemini 3.1 Pro, Gemini 3.5 Flash Lite, Qwen3.8 Flash and Qwen3.6 27B have no
  read-poorly cut. Each former cut caught zero poor answers and flagged four good answers in the plain-photo fit.
  Earlier hit rates counted failed requests (accepted: owner, 2026-11-20, call 24, remove the five cuts as
  shipped in W46.p17-flag-unflag-five).
- Batch results and second reads use the cutoff for the model that supplied the text, when enabled.
  The official Qwen3.6 27B FP8 import also has no cut. Vision compares against the corrected image when
  the app turns a page. A failed Vision pass leaves the page unflagged (accepted: owner, 2026-11-19,
  call 22, W49.proc-read-flag-wiring, with the FP8 cut removed under call 24 on 2026-11-20).
- A newspaper page read in regions is compared with Vision reading the same plan images (W49.proc-read-flag-
  newspaper-app), one cut of 0.45 for every reader but Apple Vision, the Local Agent included. It was chosen on the 15
  L9 scans (14 from one collection; pooled, 20/58 strict-poor caught, 5/335 good flagged); on the app's own masked plan
  images it flagged 0 of 10 good PaddleOCR-VL partition readings and caught 2 of 5 poor
  (`segbench-results/post-read-flag-newspaper-app.md`). The rate on photographed newspapers is unknown, and the run
  summary does not say what the cut was measured on (accepted: owner, 2026-12-09, ship on the scan calibration with
  the evidence kept out of the app; W46.newspaper-recheck-human re-scores it on checked photographs).
- Region-ordered cluster imports are still never flagged: their crops were cut elsewhere and are not on this Mac
  (accepted: the comparison needs the images the reader read).
- A newspaper page read whole (sent whole by the layout stage, its kind uncertain, its regions failed in a batch,
  or read by Qwen3.6 27B, which reads every newspaper whole) is compared with Vision on 3 x 3 tiles by bag-of-words F1
  (W49.proc-read-flag-newspaper-whole-app), one cut of 0.20 for every reader but Apple Vision, in place of the reader's
  own whole-page cut. It was chosen on the 15 L9 scans (14 from one collection); on the app's own tiles it flagged
  0/53 good answers (Wilson 0-7%) and caught 104/109 strict-poor, as the bench did
  (`segbench-results/post-read-flag-newspaper-whole-app.md`). The rate on photographed newspapers is unknown (4 of 11
  good flagged on 19 clippings' provisional truth), and the run summary does not say what the cut was measured on
  (accepted: owner, 2026-12-09, ship on the scan calibration with the evidence kept out of the app;
  W46.newspaper-recheck-human re-scores it on checked photographs).
- An order-poor whole reading that keeps its words is not flagged: the comparison ignores order (5 of the 109 poor
  L9 answers, 85-97% of their words right) (accepted: measured, W49.proc-read-flag-newspaper-whole, the tile order
  is not the reading's).
- The whole-page comparison counts NewsBench's words, runs of ASCII letters and digits, so a newspaper in another
  script (Cyrillic, Greek, Arabic, CJK) is compared on its digits and any Latin words, and a good reading of one may be
  flagged; the same rule is what flags a reader that wrote Korean over an English scan (accepted: owner, 2026-12-09,
  ship on the 15-scan calibration, whose scope is English scans).
- On Qwen3.6 27B's own whole readings of the 15 L9 scans (one run of the app's Process Files on its pinned OpenRouter
  route, W46.newspaper-whole-27b-tiles) the cut flagged 0/12 good (Wilson 0-24%) and missed the one poor reading, an
  order-poor one (bag-of-words F1 0.991 against the truth, risk 0.138); one good page the page-kind classifier did not
  call a newspaper got no tile check (`segbench-results/post-read-flag-newspaper-whole-27b.md`). 12 good readings
  bound the rate only loosely (accepted: measured; the owner's 2026-12-09 call ships the one cut on the scan calibration).
- Qwen3.6 27B failed 2 of the 15 L9 scans at the 8,192-token output limit. A whole-newspaper prototype reran those
  same two scans once on the pinned OpenRouter route at 16,384 tokens. Both exhausted the larger limit and returned
  no usable text, so neither could be scored against the 0.20 Vision tile cut. The meter recorded $0.0818 for the
  two requests. A one-request diagnostic that kept the cut-off reply found a loop, not a long page: 1,750 words
  read faithfully, then one ten-word phrase repeated to the 16,384th token. The transcription fits in 8,192 tokens, so
  the beta keeps the 8,192 limit, and such a page fails, as every cut-off reply does. See the
  [rerun scores and meter](segbench-results/post-read-flag-newspaper-27b-token-room.json) and the
  [diagnostic](segbench-results/diag-newspaper-27b-cutoff.md). Owner, 2026-12-13 (decisions pass): approved loop
  recovery as a beta-freeze exception; shipped in `W46.newspaper-27b-loop-reread` below (accepted: fixed history, W46.newspaper-27b-loop-reread).
- The beta now treats a repeated Qwen3.6 27B OpenRouter reply, including a reply reported as `stop` after a detected
  repetition loop, as a failed reading and makes one retry with `repetition_penalty` 1.05 and `frequency_penalty` 0.1.
  The retry is limited to the pinned `qwen/qwen3.6-27b` route, is counted in the page estimate and persisted request
  count, and remains a failed page if the second request fails. The unit driver covers the loop and explicit length
  cases. The paid verification run on 2026-12-13 could not reach that recovery: all 15 pages failed before a model
  response with OpenRouter HTTP 404, “No endpoints found that satisfy the max price for this request”; the app's
  `$1.50` cap estimated `$0.0409`, the scorer recorded 0/15 answered and 0/15 scorable at the 0.20 tile cut, and the
  key-usage upper bound was `$0.196`. The report is [post-read-flag-newspaper-whole-27b.md](segbench-results/post-read-flag-newspaper-whole-27b.md).
  The loop-recovery quality result is therefore still unmeasured on the current OpenRouter listing (accepted: the
  app fails safely when the pinned endpoint is above its price cap; a future rerun needs a route within the cap).
- Each checked page costs one extra Apple Vision reading on this Mac (no money). On a newspaper read in regions
  Vision reads every plan image, about 0.06 s an image, a median 4.4 s a page (at most 6.0 s) on the 15 L9 plans;
  a batch run spends it while it finds the regions, before submission, and keeps Vision's text in the saved batch
  until the replies arrive. On a newspaper read whole Vision reads nine tiles, a median 2.1 s a page (at most 2.7 s)
  on the 15 L9 scans, and a Qwen3.6 27B page adds one page-kind classification (accepted: the check needs Vision's
  text, and Vision is free and local).

## ⚠️ LIMITATION (W41.app-openrouter-any, 2026-11-18): what the makers' models through OpenRouter do not yet do

- **Before OpenRouter's listing is read, a maker's price is a guess.** A Gemini or GPT model through OpenRouter is
  priced at its maker's own price plus a tenth (Gemini 3.8 Flash's listing on 2026-11-18) until
  `OpenRouterPrices.refreshIfStale` has read its endpoint. Since W41.app-openrouter-unmeasured that is read when the
  main window opens with an OpenRouter key (as well as when the Settings note shows), so before “Read with this”,
  Re-OCR's ranking or page-kind routing can pick one; the read is asynchronous, so an estimate made in the first
  seconds after launch, or while OpenRouter is unreachable, still uses the guess. That price is also the request's
  `max_price`: if OpenRouter lists one higher, its pages fail (nothing is charged) until a read succeeds. (accepted: the listing is read asynchronously; the guess is also `max_price`, so a wrong one fails safe, with no charge).
- **The estimate counts the maker's thinking tokens at Low only.** At High, a maker's thinking model gets the direct
  clients' 8,000-token budget on top of the bench's 8,192, but the estimate still counts 117 thinking tokens a page for
  Gemini 3.8 Flash and none for the others, as the direct routes' estimates do. (accepted: no High thinking figure is measured; the estimate follows the direct routes').
- **Processor sends OpenRouter requests at standard rates.** Batch mode is unavailable
  (accepted: the OpenRouter route has no batch interface, recorded in the 2026-11-19 rotation decision).
- **The unmeasured Claude models (Sonnet 4.6, Opus 4.6, Opus 5.5, Haiku 4.5) and the unmeasured Gemini and GPT
  built-ins come through OpenRouter only as unmeasured listing models** (W41.app-openrouter-unmeasured): by the listing's
  ids, unpinned, without their makers' handling (Gemini's refusals and second reader, image-token counts) and not as a
  route-table row's OpenRouter route. Claude Sonnet 5.5 is not among them: the bench measured it (through the owner's
  Claude plan, for reading and for the windows), so it is a pinned maker route on Anthropic's endpoint
  (W41.app-openrouter-claude), and the listing skips its id. Opus 5.5 and Haiku 4.5 have narrow measurements that do
  not make routes (`LLMModel.anthropicModels` says which). (accepted: only a measured model becomes a pinned route; the rest are offered as listing models by design).

## ⚠️ LIMITATION (W47.ct-processor-intake, 2026-11-19): what reading a folder tree in Process Files does not do
- **The level map is offered once per output folder.** A map already there (an earlier run's, or one the Reader saved),
  readable or not, is used as it stands, even when the new tree is deeper or named differently; edit it in Archive
  Reader (File ▸ Container Levels… on that archive). A map above the output folder is not looked for: with the output
  inside a Reader archive, Save Labels and Start writes a map for the output folder's subtree, and Skip Labels and Start leaves the
  outer map reading the new folders from its own root. (accepted: the map is the archive's record and is edited in the Reader, not overwritten by a run).
- **Depth.** Process Files reads up to 12 levels below a selected folder. It lists the number of skipped folder
  branches and the first skipped path in the run summary. A selected tree whose name starts with a dot is
  filed flat, with a note in the summary. (accepted: retain the depth limit and explain flat filing).
- **Collection organisation is skipped for a tree's outputs**, by design: the tree says where they go. Its status line
  still counts every collection the run found. (accepted: by design, the tree says where outputs go).

## ⚠️ LIMITATION (W47.ct-processor-capture, 2026-11-19): what reading box and folder labels does not do
When label reading needs Gemma, the Processor checks the existing local servers first. If none lists it,
  the app offers its own Gemma 3 12B download once on a supported Mac (W49.proc-gemma-offer-download). Settings
  → Capture can start or retry the download. The app-managed reader uses about 10 GB of disk space including its
  software, and about 9 GB of memory while reading (8.95 and 9.00 GB peaks measured through the app,
  W49.proc-local-model-supervisor). `LocalModelSupervisor` runs it, one label at a time and never beside another
  app-managed model; it stays loaded 5 minutes after a label while Live Capture is receiving and 30 seconds otherwise,
  through a whole Process Files label stage, and stops on memory pressure when idle, when label reading is turned
  off, or when the app quits. The label card describes the parser fallback
  when no model supplied fields. The field provenance stays `gemma-3-12b` for either local route.

- **Live Capture batches Gemma label reads at Finish when page OCR uses a local model.** During capture, the
  box and folder cards show Apple Vision and parser proposals. Finish reads the queued labels in one batch, keeps
  edits, and retains the initial proposals if Gemma fails. The older external mlx-vlm 0.7.4 harness measured
  about 9.5 s of stop and reload overhead for a Gemma–Qwen3.5 4B round trip. That used the earlier image-first
  request. The revised request now defaults at the mlx-vlm preset address. Time until Vision first shows a
  proposal and the wait at Finish remain unmeasured. [Switch timing](segbench-results/ct-gemma-swap.md).
  (accepted: owner's 2026-11-26 call, shipped as W49.proc-gemma-external-switch)
- **A local address is trusted.** Only a loopback address is asked, but a proxy there that forwards to a cloud model,
  or redirects, cannot be told apart from a local server; Ollama's `-cloud` tags are refused by name. (accepted: a loopback server is the user's own; a forwarding proxy there is their choice).
- **Process Files has no card.** Its labels are written as proposals (source `label`), to confirm in the Reader's
  editor (the Inspector's Container section, W47.ct-reader-edit). The pre-OCRed PDF route (re-tagging existing PDFs, a new run or a resumed one) reads
  no labels: its outputs are its inputs, and nothing is written beside a source. An output outside the run's output
  folder, missing, or merged into another label's PDF is not recorded, and the summary counts it; so is one whose
  collection organisation stopped partway (its moves are not reported then). Labels for PDFs that predate the app
  are read by the adoption tool's `labels` step instead, into a derived archive (`SPEC/adoption.md`,
  W49.corpus-adoption-tool, shipped 2026-11-27). (accepted: the owner's call, call 31 in
  `13-stage-rules/14-owner-calls.md`: old-label backfill belongs to the scratch-first adoption tool).
- **Process Files reads its labels one at a time before the run's summary.** One Vision pass, and with the gateway one
  call of up to 60 s, per label photo, after organisation ("Reading N box and folder labels…"); Stop ends it with
  nothing written. (accepted: labels are known only after organisation; the read is shown and Stop ends it cleanly).
- **The up-front estimate gives the label read's price a photo, not a total** (W47.ct-label-cost). Each Luna call is
  counted in the run's cost, summary, history and month's ledger (the gateway's own figure, else its tokens, else
  $0.00084), but which photos are labels is known only once the run has read them (accepted: no classification
  before the run). After a relaunch, a Live Capture marker filed later is counted at the $0.00084 estimate when its
  fields carry Luna's reading, since the measured charge is kept in memory (accepted: within a cent of the figure).
- **Vision uses the run's rotation correction** for box and folder label photos after applying the camera's EXIF
  orientation. The run's OCR text stands in (`ocr-text+parser`) when Vision returns no usable text.
  (accepted: fixed, W49.proc-label-read-turned; the fallback still covers empty and unreadable photos).
- **A marker whose card is still up when the collection sheet is confirmed** is filed with its read's proposals; its
  card goes with it. Skip leaves proposals too; both are confirmed later in the Reader. (accepted: proposals are confirmed in the Reader either way).
- **A marker whose own PDF failed to move** and is filed by a later Finish gets the next number after the documents
  already filed, so its run starts after them (the numbering, not the label read). (accepted: a failure path only; the numbers stay unique).

## FIXED (W49.adoption-nbsp-pairing, 2026-11-27) — Adoption pairs originals across spaces and no-break spaces

- The pilot found 1,445 of 91,191 PDFs with U+00A0 in their name where the mirrored JPEG uses a plain space.
  Adoption now pairs the two spellings and reports ambiguity if both originals exist. The scratch pilot
  paired and preserved all 12 sampled Greene Papers originals and wrote five Greene labels.
  (accepted: fixed history, W49.adoption-nbsp-pairing)

## FIXED (W49.corpus-legacy-retire, 2026-12-13): Tools ▸ Read Box and Folder Labels
- **Markers were found by tag or colour only.** This menu command did not run the label classifier, so a box or
  folder photo with neither a `Box`/`Folder` tag nor the colour given for older material is read as a document here.
  Existing material is brought in through the adoption tool, whose optional `classify` step finds such photos with
  the classifier after showing its time and cost (`SPEC/adoption.md`; this command retires with the legacy paths)
  (accepted: W49.corpus-legacy-retire retired the corpus-specific menu; adoption owns reviewed legacy conversion,
  while capture-time label reading remains).
- **Vision reads the page as stored.** No turn is tried, so a label photographed sideways may read nothing and is
  listed as a marker with no read; the PDF's own text layer is never a fallback (accepted: owner, 2026-10-30, no
  ABBYY text; `ct-read.md` read the corpus's markers at their stored turn, and trying the others doubled the time).
- **Proposals last as long as the window.** Closing it keeps the reads but not the answers; reading the folder again
  proposes the unaccepted folders again at no cost (accepted: a folder's container file is the record; one already
  written proposes "Nothing new").
- **One folder at a time.** There is no Accept All (accepted: the item asks for acceptance directory by directory,
  before anything is written).
- **The read cache is never pruned.** About half a kilobyte a label photo in Application Support (accepted: the
  owner's 4,500 markers make about 2 MB).

## ⚠️ LIMITATION (W41.app-claude-plan-reading, 2026-11-19): what reading on the Claude plan does not do
- **A page waits at the limit for as long as it takes.** No cap: it reads on the plan again after the reset the CLI
  printed (plus a minute), or every 15 minutes when it printed none or a bare clock time more than 22 hours ahead
  (`LocalAgentClient.pacingReset`), until the plan answers or the user presses Stop. It never goes to a key. The
  message forms read are Claude Code's ("resets 3pm", "resets in 2h", "resets Nov 24, 9am", "usage limit reached|epoch");
  a new wording the CLI adopts is matched as a limit only if it says "usage limit", "hit your limit", "limit reached",
  "session limit", "rate limit" or 429 (`LocalAgentWindowTransport.isUsageLimit`), else the page fails as before. (accepted: the plan route is free by design and never falls back to a key; Stop ends the wait).
- **The early pause depends on the CLI's meter.** When the CLI streams a five-hour reading at 90% or higher,
  the page that reported it can finish. New reads wait for the reset and then resume on the plan. A CLI that
  supplies no five-hour meter can still reach the hard limit before the app knows to wait (W49.proc-plan-read-meter).
  (accepted: an early pause needs the five-hour reading supplied by the CLI; a hard-limit reply still pauses until reset)
- **Live Capture waits too.** A captured page at the limit waits inside its OCR task; the capture window shows the
  pause (`PlanPauseCaption`), and the segment is filed when its pages are read. (accepted: by design, as for any plan read at the limit).
- **Throughput is from three synthetic pages** (`scripts/e2e-fixtures`, 2026-11-19): 5.7–8.5 s a page one at a time,
  11.6 s for the three two at once; not a benchmark figure, so not in ArchiveOCRBench. `scripts/test-localagent.sh
  --live` repeats it on the plan. (accepted: a smoke figure, not a benchmark; the bench's reading figure stands for the route).

## ⚠️ LIMITATION (W41.app-openrouter-claude, 2026-11-18): Claude Sonnet 5.5's routes carry its plan route's figures
- **Its figures were measured through `claude -p`**, the owner's plan (reading: 96.48 NES on the 96, a relative of the
  truth's drafter Claude Opus 5.5; windows: 88.9% on the test boxes). The Anthropic key and OpenRouter routes carry them
  with no parity check (owner, 2026-11-18). They send the app's own OCR prompt, which carries the page-kind tags the
  pipeline needs, not the panel's prompt; and reasoning low through OpenRouter (the endpoint refuses it off), adaptive
  thinking at the user's level by key, where `claude -p` set none. (accepted: owner, 2026-11-18, no parity check).
- **Its by-key reading price is the cloud pilot's** ($19.56 per 1,000 pages, three pages through OpenRouter's Anthropic
  endpoint), at Anthropic's list price ($2/$10, checked 2026-11-18). The route table gives no batch figure: OpenRouter
  has none, so an Anthropic key's overnight batch is priced at the standard rate there. (accepted: the measured record; OpenRouter has no batch).
- **Not the mix.** "Claude and ChatGPT together" stays on the keys and plans: its ChatGPT half (GPT-6.1 Sol through
  Codex) is not a measured OpenRouter route. Claude as the Mac 2B's partner does go through OpenRouter. (accepted: the ChatGPT half is not a measured OpenRouter route).
- **The plan reaches its reading row (W41.app-claude-plan-reading, 2026-11-19).** A Claude plan reads with it at no
  money, through the Local Agent backend (`claude -p` at `claude-sonnet-5-5`, the way the bench read the 96, so the
  figure is this route's own; owner, 2026-11-19). The app sends its own OCR prompt with the page as a file the CLI's Read
  tool opens, where the panel sent its own prompt; no parity check. Where the plan reaches the row the sheet's "Read
  with this" switches on the plan, even when an Anthropic key is there too, because the row is then priced at nothing.
  By key it stays money. Its windows go by the plan where `claude` is there, as before. (accepted: owner, 2026-11-19, the plan route's own figure, no parity check).
- **Thinking at High is not capped by a budget.** Claude 4.7 and later think adaptively (a `budget_tokens` is a 400),
  so High is `effort: high` inside the same `max_tokens` (8,192 plus 8,000 for a page). A page that thinks past that
  fails as cut off rather than returning short text, and the estimate counts no Anthropic thinking tokens. (accepted: Anthropic's adaptive thinking takes no budget; a cut-off page fails loudly).
- **OpenRouter accepted the app's window and reading requests in a live smoke test on 2026-11-23.** Claude
  Sonnet 5.5 on Anthropic's endpoint identified two synthetic document pages and the boundary between them
  using the window request with no explicit reasoning field. Its low-effort reading classified the memo as a
  document start and transcribed its exact test identifier. OpenRouter charged $0.023728 for the two calls.
  (accepted: live route check passed in W49.proc-openrouter-claude-live; the plan-route benchmark figures still have no parity check).

## ⚠️ LIMITATION (W41.app-openrouter-unmeasured, 2026-11-18): what an unmeasured OpenRouter model does not do

- **Its estimate is OpenRouter's generic one.** Image tokens are counted as for any OpenRouter model, reasoning as
  1,024 tokens a page whatever the level (High may spend up to its 8,000-token budget more), and `max_price` caps
  the price per token, not the number of tokens. OpenRouter models with a per-image or per-request charge appear
  as “price not estimated” in the picker and estimate. The app sends those requests without a price ceiling
  (accepted: the 2026-11-19 walkthrough, call 21, approved offering these models marked “price not estimated”.
  The token price ceiling cannot account for their charges. See W49.proc-openrouter-list-image-priced).
- **No provider is pinned, so the precision and the upstream's terms are unknown**; `data_collection: "deny"` is
  sent on every request, so an upstream that may keep or train on pages is refused. (accepted: unmeasured models are unpinned by design; `data_collection: "deny"` guards the pages).

## FIXED (W49.proc-openrouter-gone-warn, 2026-11-22): Process Files names a missing OpenRouter model

When a refreshed listing no longer offers the saved model, the picker keeps the model ID visible and both
estimates explain why no price is shown. Choose an available model to start. A direct OpenRouter OCR run
stops scheduling pages when the app detects that its model is unavailable. Finished reads are saved through
the existing recovery path. Resuming an interrupted run still requires its original model for unread pages.
Pinned routes and explicitly typed IDs remain available through their existing routes.

## FIXED (W46.layout-partition-fix, 2026-11-17): the newspaper fill read like a whole page

W46.layout-partition-score found the shipped partition scoring 20.2 strict NES on the 15 L9 scans against 84.6 for
raw detector regions, because the boundary guard moved 8,037 of 9,635 Vision lines into a whole-page-sized fill.
Now each Vision line is read once, whole, by the region holding most of its pixels: that crop widens to hold it,
other crops whiten it, overlapping line boxes across owners leave the shared pixels with the earlier region, a
region masking leaves blank and owning no line is not read, and lines touching no region are read as small crops
of their own lines (at most 32 a page). A whole-page masked fill remains only when Vision finds no line. Same
reader and settings: 78.7 strict NES, tying the raw regions (−5.9 [−15.8, +1.6]; order-free 91.2 against 91.5),
+58.5 over the shipped partition, 791 s of reading against 1,643 (`segbench-results/layout-partition-fix.md`).
Residual: one page loses to a reader repetition loop on two crops, which the app's Mac route guards and the bench
loop does not. Ink outside every region that Vision does not see as a line is no longer read.

## FIXED (W46.layout-newspapers, 2026-11-15): newspapers read in detector regions with every reader

`PageReaders.reader` wraps every provider, gateway and Local Agent with `NewspaperPageReader` (since W47.wh-whole-page-large
every reader but Qwen3.6 27B, which reads newspapers whole: the entry at the top); the independent
Vision disagreement baseline and a failed page's whole-page fallback bypass layout deliberately. Only confirmed
newspaper kinds run PP-DocLayoutV3, in native order, with pictures retained. Download its checked 134 MB weights
(and the shared runtime if missing) in Settings › Models; without it newspapers read
whole and say why in the file row. Typed single-column pages, clippings, tables, handwriting, registers, mixed and
uncertain kinds stay whole. Photographs get perspective correction before detection; failure reads whole.

Line coverage is recorded, not a fill trigger: since W46.layout-partition-fix (the entry above) each Vision line has
one reading region and the masked whole-page fill is gone. No textual deduplication. A failed region replaces
partial text with one whole-page reading; Stop starts no new fallback. At most 128 regions, 32 outside crops and
one whole fallback per attempt.

Batch regions retain their original-file identities, previous-page context and all partial replies in the
fingerprinted recovery journal before chunks are consumed. Only complete pages produce output. Missing/failed
regions get a standard-rate whole fallback; its result is durable before output, including after Stop. Estimates
show whole-page costs separately from a conservative request allowance; batch spend reserves submitted region
requests even before replies arrive. A run-owned accumulator retains completed synchronous region charges
when Stop or a throwing fallback discards the page result. Stop flushes again after the task unwinds, using
captured run state; abandoned attempts have their own ledger IDs, so Resume adds them and collecting a late
batch result does not count them twice. This covers Stop/Resume, not a process crash before any spend flush.
Source images are never changed. No migration: there is no production app
output to migrate. Tests: scratch newspaper driver, all-provider journeys, batch recovery, cascade/refusal,
history and Settings contracts; final evidence is in the shipped tracker entry.

## ✅ Fixed (2026-11-15): Finder tags overrode a sure reader choice — W42.int-s3-tag-precedence

`PageKind.detect` used to give every Handwritten, Statistics or Clippings tag confidence 1, overriding the
classifier and sending every clipping to the print pick. The classifier now picks the reader. Clippings keeps
its layout/interview/sidecar kind, carrying the classifier's reading kind separately through the frozen plan,
OCR result and PDF header. Handwritten and Statistics count only below 0.8 and retain the classifier confidence;
they cannot push an unsure page through the routing gate. Handwritten clipping text also retains its hand for
the names-stage safety rule. Untagged and newspaper routing are unchanged.

The PDF keeps the same four Kind IDs; its existing shared parser is checked on scratch PDFs for all four hands.
The headless contract covers boundaries, overlapping tags, distinct reader picks, overrides, Codable and the
real OCR seam with injected replies. Its parity-enabled shell launch was also repaired (expanded assignments
were being executed as a command). Re-measure and routing pins: `segbench-results/page-kinds.md` and `.json`.
All seven former tag-caused reader mismatches are corrected; all 144 labelled pages reach their label's reader
above 0.8. Untagged and classifier calls match the prior run on 144/144. These are in-sample figures; the held-out
classifier result remains 137/141. No paid call, real-corpus write or migration (there is no app-produced production material to migrate).

## ✅ Fixed (2026-11-15): unrelated segmentation routes borrowed g2's spread — W46.seg-tie-borrowed-range

The 10.4-point tie used g2's 5.2-point window-offset range for every comparison, letting the free 2B tie Gemini
text and cheap GLM tie ChatGPT. Each pair now uses twice its larger own range, borrowing g1's 2.4 only where
unmeasured (owner, 2026-11-13). Thus those pairs use 4.8, g2 pairs keep 10.4, and new measurements replace the
borrowed value per route. Gemini text and ChatGPT win the affected profiles; both plans and D5 retain Claude alone.
Solver, chooser and sheet functional checks pass, with offscreen renders and a separate adversarial review.
Evidence: `verification/evidence/processor/W46.seg-tie-borrowed-range.md`.

## ⚠️ LIMITATION (W42.int-s5-searchable, 2026-11-13): what the searchable form does not yet do

The searchable form (one page per source page, the header in the XMP: `SPEC/tag-format.md` §"The searchable form") is
written where the `searchableFor` setting names the input's format and the page's kind; empty by default. Open:
- **Release requires Apple silicon (M1 or later) and macOS 14+.** Release bundles signed
  universal `jbig2` and `qpdf` helpers with Apple silicon and Intel slices targeting macOS 14.
  Third-party libraries are linked in so searchable PDF compression works without Homebrew.
  Debug can use installed tools. Without runnable helpers the embedded JPEG remains (about 1.5 MB
  a photographed page), and the run log reports it (accepted: W50.rc-arch-and-notices sets the
  Release app requirements, W49.proc-intel-compression supplies the Intel helper slices).
- **Compressing costs time**: 3 s the drawn memo, 10 s UIUC 00233, about 67 s each UIUC 00149 and 00156 (the engine's
  rebuild and MRC layering, every page in the app's process; measured 2026-11-14, Debug build). An unplaced page also
  runs Vision once more, to tell the layering where the words are (accepted: the measured cost of compressing).
- **The compressed page is the engine's rebuild of the reading copy**, not the camera original: lossy MRC/JPEG
  layers at the engine's defaults (`Prefs.register`: balanced photo detail), so fine tone and colour in stamps and
  photographs are softer than in the pair's JPEG (accepted: lossy MRC layers are what compression is; the pair keeps the JPEG).
- **Merges and date rewrites preserve compression where qpdf succeeds.** If qpdf is unavailable or refuses the
  file, they fall back to the Quartz PDF/A writer, which can expand compressed images. Merges and searchable header
  rewrites log a qpdf failure. The compression and PDF/A children have a shared 60-second budget per searchable page
  and stop when the run is cancelled (accepted: the Quartz fallback keeps the page when compression fails, W49.proc-child-cancel).
- **An unplaced layer selects in the wrong place.** Where the reading's words do not all land on Vision's lines
  (handwriting, a missed note, a reading that does not align), the layer is the reading's own lines spread down the
  image: searchable and selectable, but a selection's highlight is not on the words. The processing log and Live Capture session records name those pages (accepted: the reading has no word positions to place by).
- **A file edited elsewhere can lose its headers.** A list whose count is not the page count is ignored (the file was
  edited, so which entry is which page is unknown), and the file is then read as pairs (accepted: the safe fallback for a file whose page order is unknown).
- **The Reader's thumbnails read a file's pages as pairs until its roles are read** (a moment, on first showing) (accepted: a moment on first showing).

## Verification baseline (2026-11-14)

The compression functional checks pass. VisionOCRKit passes **2154/2154** (2026-11-17,
**W42.kit-outline-fixtures**): the 14 outline failures were macOS 27.2's PDFKit, whose `write(to:)` drops an
outline assigned to `outlineRoot` and still returns true. The fixtures now author outlines through qpdf, and the
Flate route's `copyOutline`, which had the same defect in production, writes through `JBIG2.setOutline` when qpdf is
installed. Without qpdf, a Flate-route copy on macOS 27.2 has no outline, and its result note says so.
**W42.kit-preferences-isolation fixed the preferences boundary and nested light-tier
failures**: default-only engine/compression/timing snapshots use typed values without opening a defaults store or
registering preferences; the original guard is intact. Focused 13/13 and light 627/627 pass; evidence:
`verification/evidence/processor/W42.kit-preferences-isolation.md`. The initial compression run was 2126/2142.
**W46.ent-profile-e-solver reconciled profile E's stale expectation** (baseline 9a79dd98): Qwen's sender 0.66
ties the entity feature's 0.69 under the 0.05 floor, so free cluster access wins even with a key. The solver
and figures are unchanged; both key types, Gemini eligibility, the cost and explanation are checked.
Solver 129/129 and offscreen settings sheet 363/363 pass; evidence:
`verification/evidence/processor/W46.ent-profile-e-solver.md`. VM sampler teardown with
TERM blocked is queued as `W40.vm-sampler-term-mask`. Exact evidence:
`verification/evidence/processor/W42.int-s5-compress-verification.md`.
**W40.processor-manual-date-result-vm reconciled the manual-date UI result check** (2026-11-15): baseline
9a79dd98 already saves canonical `3 March` after the owner's W40.suite-month-tag-zero change; the UI assertion
still expected `03 March`. It now strictly checks the current spelling after waiting for readable AX text within
the same 10-second deadline. Five focused repetitions and the full 47-test split lane pass (38 passed, 9 expected
skips), with no suite crash/hang. The earlier empty snapshot did not recur; no production save defect is claimed.
Evidence: `verification/evidence/processor/W40.processor-manual-date-result-vm.md`.

## ✅ Fixed (2026-11-14): headless test children stranded by blocked TERM — W40.processor-test-term-mask

The engine's blocked TERM mask survived exec into test apps, so a passing text-layer script could leave its
child orphaned and the heavy lock held. All 54 affected headless shell callers now use `scripts/test-child.sh`:
unblock TERM in the captured child, verify direct-child ownership, bound TERM/KILL/reap, then remove scratch
only after shutdown. FileRelay and Tier-2 also stop only their own children. ReOCR's immutable-fixture cleanup
is retained. Assertions and output destinations are unchanged. Proof: `scripts/test-headless-child.py` and the
blocked-TERM real-driver runs recorded in SUITE_TODO_DONE.md; the existing smoke/E2E launchers stay intact.

## ⚠️ LIMITATION (W42.int-s5-hands, 2026-11-13): what the hand placer does not yet do

Handwritten, mixed and register pages get the placed layer when the "Place handwritten text on the page image" switch
is on and the handwriting placer is downloaded: VisionOCRKit `HandPlacer` runs kraken blla and McCATMuS (CTC forced
alignment, `place-hands.py`) in its own process. Every hand page keeps its separate text page, in the searchable form
too. The layer goes on the image beside it at 0.9 alignment confidence or more (owner, 2026-11-17,
W46.place-hands-textpage), when the reading keeps at least 70% of the detected lines and the layer
reads back in order (W49.proc-settings-rules-proper). The placer decomposes accents for McCATMuS and writes the
reading's original words into the image layer (W49.proc-hand-nfd).
Measured with `scripts/measure-hands.sh` on 21 owner hand pages (qwen3.6-27b readings) and 3 public ledger pages
(Apple Vision readings) at the earlier 0.67 gate: 21 placed, 3 to the text page by the gate; at 0.9 the bench keeps the
layer on 9 of 20 owner hand pages (`place-hands-lines.md`, Qwen3.6-27B). Open:
- **Time and memory:** 13.6-31.8 s a page in the app, median 18.2 (blla on the CPU about 6-9 s, imports and model loads
  3-5 s, every page in a fresh process; the first page of a launch 64 s, torch imported cold), physical footprint 4.6-6.8 GB a page; the placer's cap is 10 GB (`HandPlacer.memoryGB`) and
  it holds every model-reader slot, so hand pages run one at a time and never beside a model reader. A 16 GB Mac, not
  an 8 GB one (`place-hands-cost.md`) (accepted: the measured cost; hand pages run one at a time by design).
- **The gate reads the reading copy, not the camera original.** The placer runs on the image page as written (the 1.5 MB
  JPEG copy, straightened when it slopes), where the bench measured the originals: on 5 of 21 owner pages the
  confidence rose (p031 0.70 to 0.89, p096 0.57 to 0.72), and p096 is placed where the bench gated it (20 of 21 on the
  same side). The 0.9 gate was read off the originals' line-pass table; its refit waits on more hand truth
  (`05-placement.md` §6) (accepted: the 0.9 gate is the owner's call of 2026-11-17, W46.place-hands-textpage; its refit waits on more hand truth).

## ⚠️ LIMITATION (W42.int-s5, 2026-11-13): what the image page's searchable layer and the PDF/A output do not yet do

New output puts an invisible text layer on the image page of print pages (`OCR/TextLayerRule.swift`,
VisionOCRKit `TextLayer`), and turns a page whose lines slope by 1 degree or more level (`OCR/ReadingCopy.swift`,
switch `straightenReadingCopy`), and writes every output as PDF/A-2b; the text page stays. W42.int-s5 shipped
2026-11-13; the searchable (layer-only) form is `W42.int-s5-searchable` and the hand placer `W42.int-s5-hands` (its
limits in their own section). W49.proc-pdfa-memory streams the archival output and its metadata repair to disk.
W49.proc-straighten-record records the applied turn in each PDF page's header and reads the current straighten
switch at staging for each Live Capture document. Exact originals can be kept independently of the exported
image with [preservation copies](../SPEC/catalogue.md#preservation-copies).
Quartz draws the media box of the app's generated pages, which carry no crop box or annotations. Open:
- **Image-plus-text is larger than Vision OCR's output** (measured 2026-11-13, `scripts/measure-output.sh` on three
  UIUC pages and the drawn memo, at the then 2 MB target: 2.1-2.3 MB a photographed page against Vision OCR 1.16.0's
  0.12-0.87 MB), because the image page is a JPEG copy, now targeted at 1.5 MB (W49.proc-pair-compress-hands: 8% smaller
  than 2 MB on 21 of the owner's hand and mixed pages, a median 98% of the long edge kept, readback within noise). The
  searchable form is compressed as Vision OCR compresses (W42.int-s5-compress); the pair stays a JPEG for handwriting
  (accepted: owner's call 2026-11-24 walkthrough, W49.proc-pair-compress-hands-owner-ok, chose 1.5 MB over 1.0 and 0.5 MB).
- **The Reader indexes the text twice** (the layer and the text page, `ExtractedContent.fullBody`); on a page where the
  reading did not align, the layer is Vision's own words, so Vision's misreads are searchable there (accepted: both are the file's text, and the text page carries the reading).
- **Time:** at output the engine's Vision pass runs once more per print page (seconds a page), and straightening reads
  the line angle with one more Vision pass at 1,600 px on every page, Live Capture included (accepted: the measured cost of the layer and of straightening).

## ⚠️ LIMITATION (W47.wh-seg-magazine-c3-apply, 2026-12-02; evaluated W46.seg-general-eval-ship, 2026-12-13): the Mac 2B was trained on the earlier magazine rule

- The Mac 2B sends c3 but was trained on c1 requests whose labels keep a whole magazine as one document
  (`train_seg.py` `PROMPT_ID = "c1"`). The sealed five-box replay found the shipped weights unchanged by
  the c3 prompt and kept `shipped-c1` as the default. The updated W47 `seed-47` candidate cut checks from
  64.35 to 30.09 per 100 pages and passed the simulated after-review bar, but dropped raw exact grouping
  from 100.0% to 84.6% on the historical-papers box and added one false split. It is therefore not wired
  into the app; the full measurement card is [seg-general-eval-ship.md](segbench-results/seg-general-eval-ship.md) (queued: W46.seg-general-label-expand).

## ⚠️ LIMITATION (W46.seg-text-tier-default, 2026-11-13): the default Gemini segmenter reads no picture, so a page with no OCR text gives it nothing

When Gemini is the only key, the solver now picks Gemini 3.8 Flash on the windows' OCR text alone (`gemini-text`), which
ties the image window under the 4.2-point floor at about half the price (owner, 2026-11-13). Its windows are built from
each page's OCR result (`OCRProcessor+WindowSegmentation.swift`, `jobs[i].result?.text ?? ""`), so a page whose OCR
failed, or that holds no text (a photograph, a blank back), reaches it as an empty page. The image window had the
picture to go on; this one does not, and nothing flags the gaps beside such a page. The measured figures (87.3% exact,
29.2 checks per 100 pages) are on test boxes whose pages were all read. Choosing Gemini with the images in the chooser
or on the settings sheet avoids it. **Mitigated (W46.seg-text-tier-blank, 2026-11-13):** an approach none of whose
voters sends images now flags both gaps beside a page whose text is empty or whitespace (`WindowCombiner.flaggingTextless`,
in a whole run and in a stopped run the user checks), the cue naming the page; a gap beside a label photo stays fixed.
What remains: a box with many such pages has more gaps to check than the figures say, since the user decides each one.

## ⚠️ LIMITATION (W46.date-route, 2026-11-13): what the dating route does not yet cover

- **Live Capture dates each document without neighbouring text.** Its tagging call has no neighbours, so a document
  with no checked year of its own or on its page image cannot take a neighbour's estimate. A Live document whose phone
  or Mac card gives a month but no year keeps that month, while the evidence quotes the page's own date
  (accepted: Live tags the incoming segment before neighbouring text is available, and an operator-entered month takes precedence).
- **The image pass runs only through a remote gateway** (Gemini 3.7 Flash, the measured route). On a direct key,
  OpenRouter, a Local Agent or a model on this Mac a document whose text has no year goes straight to the neighbour
  estimate, and its sidecar says `image_pass: not sent: no measured image route on this backend`.
  **Settled by W46.date-route-image-routes (2026-11-15):** the Mac 8B was measured in a7068d5f
  (`segbench-results/date-route-pipeline.md`, W46.date-route-pipeline-8b) and gained no correct year over no image
  pass on either trace, so it is not added (08-dating.md call 7.5). The direct-key Gemini 3.8 route was dropped by
  the owner on 2026-11-13 (737b5bb9). This remains the supported scope, with no route pending under that item (accepted: settled by W46.date-route-image-routes; no other backend has a measured image route).
- **The Process Files header rewrite supports one image/text pair or one searchable page.** A Re-OCR multi-page
  output and any output whose header or OCR body fails verification keep their existing PDF bytes. The Finder tags
  and sidecar carry the dates, with any evidence in the sidecar. The rewrite uses the run's current text-column
  setting. A change between OCR and resumed tagging can therefore change the text page's column count.
  A later manual year edit in review changes the live tags. A rotation or retry that regenerates a page drops the
  snapshot until the run is tagged again (accepted: the sidecar holds the evidence and the tags are authoritative).
- **A year the reply quotes from the document itself counts as explicit** even when no rule candidate carries it (a
  two-digit `'47`, an OCR-damaged `196L`), as the measured bench route does (`date_route_pipeline.route`); 08-dating.md
  §3 words step 1 by the rule candidate alone. The model's own flag can still add `Date Uncertain` there (accepted: as the measured bench route does).
- **No propagation fallback.** 08-dating.md §3 step 4 names propagation (the nearest earlier dated document, t=3) for a
  route with no model for the step; the app has no such route yet (every tagging run has a text model), so a failed
  dating call writes no year, the rule's explicit year standing where there is one (the stage's Fallback rule) (accepted: every tagging run has a text model, so no route needs it yet).
- **The folder's date (step 3b, W47.ct-folder-date) dates only files tagged in place.** Process Files and the manual
  tagging modes take a folder run's confirmed date only for the pre-OCRed route (output = source), whose names the
  runs were set on; a new output would sort into another batch's run, and collection organisation renames and moves
  it. The label reads a run records are proposals and date nothing; a folder date confirmed in the Reader
  afterwards is offered there for the documents already written, tagged in place or not. A stamped date takes
  precedence in Process Files and Live Capture, including when a rotation correction reveals the stamp
  (accepted: the Reader's offer covers written files, W47.ct-folder-date-reader, and stamp precedence follows
  owner call 24, W49.folder-date-stamp-first).
- **Live Capture dates a document only from the session's own folder markers** (W47.ct-folder-date-live): a folder
  run already in the collection folder chosen at Finish dates none of the session's documents, since documents are
  tagged before that folder is chosen, and a session's first documents before any marker are in no run (accepted:
  the run's start is only known at Finish; the Reader's re-date, W47.ct-folder-date-reader, covers written files).
- **A document the dating route does not run on takes no folder date in Process Files**: one with no text, a
  Mac-tagged one, one whose OCR failed, or one the phone dates (the phone's date wins anyway) (accepted: the Reader's
  offer dates a run's undated documents, those with no text included, W47.ct-folder-date-reader).

## ⚠️ LIMITATION (W44.reocr-processor, 2026-11-12): what Improve OCR does not do yet

- **Improve OCR refuses encrypted or signed PDFs.** Cross-reference streams use a verified full
  save, and ordinary pages gain searchable text on the original page (accepted: owner call 21, 2026-11-19,
  shipped in W49.proc-reocr-allow-more).
- **Apple Vision fails inside the macOS 27.2 VM guest** ("Foundation._GenericObjCError 0") while it reads the same
  page on the host; the VM UI journey uses a DEBUG stand-in reader, the host self-test the real Vision (accepted: a VM guest platform limit; the host self-test uses the real Vision).
- **Opening the dialog reads the Keychain** for each provider (to know which readers are ready), which can bring back
  a Keychain prompt on an unseeded Mac (accepted: a one-time Keychain seed, kept by the stable signing certificate).
- **Not re-flagged:** a restore whose publication launch recovery had to finish, and an acceptance whose clear
  finished through its own reconciled retry, leave the flag off (the safe side) (accepted: off is the safe side).

## ⚠️ LIMITATION (W40.suite-item-types, 2026-11-11): a box/folder colour changed in Settings mid-batch can leave the old colour word behind

Box and Folder are item types, written as the `Box`/`Folder` tag; the Finder colour beside them is the user's
choice in Settings ▸ Tagging (none by default). A reclassification takes back the colour word the app added
(`OCRProcessor.reclassifiedTags`) by asking which colour that type has **now**. If the user changes a type's
colour between tagging a page and reclassifying it, the old colour word stays on the page as a subject (the
label itself is rewritten correctly). Nothing is lost and the type is unaffected; remove the word in the Reader.
Not fixed by also dropping the token of the file's current label: that would take an operator's own subject
`Red` off a demoted "Red Scare" box page (`ProcessFilesTagWarningTestDriver` §8b), which is worse. A fix would
record on the job the colour it was tagged with.

## ⚠️ LIMITATION (W46.training-optout, W46.training-optout-run, 2026-11-17): what "My pages must not train a provider's models" does not do

Process Files shows the training warning on Start. An interrupted run resumes with its saved settings.
Live Capture checks before the first read under its output folder's settings. A missing or unreadable
collection settings file leaves the General settings in effect.

- **OpenRouter refuses upstreams that may collect data for a protected job.** Process Files and its retries, Live
  Capture and Improve OCR send `provider.data_collection: "deny"` on the protected collection's requests. A pinned
  Chutes route fails for that job. Other jobs follow their own collection settings, and unpinned routes always send
  the deny. (accepted: provider refusal is the intended behavior for protected pages, owner 2026-11-19 call 21;
  the process-wide interference was fixed in W49.proc-training-deny-per-job)
- **The default segmenter reads the general layer only.** `SegmentationApproach.preferredDefault` is saved once for
  the app, before any collection is known, so it takes the general layer's switch, not a collection's. (accepted: the default is saved for the whole app before any collection is known)
- **The billed and opted-out answers are the user's word.** The general interview asks, for each key and plan found
  whose terms depend on the account (a Gemini or Mistral key, a Claude or ChatGPT plan), whether it trains; the app
  cannot check the answer. A provider that may train whatever the account (Chutes) or an unpinned OpenRouter row
  stays hidden whatever the user answers. (accepted: the app cannot check an account's terms; routes that may train whatever the account stay hidden)
- **The terms are a reading of 2026-11-17.** They live in `SettingsTraining.swift` and
  `execution-plans/processing-review/13-stage-rules/15-training-terms.md`, with their sources; a provider that
  changes its terms needs both edited. (accepted: the terms are a dated reading with sources, re-read when a provider changes them)

## ⚠️ LIMITATION (W46.settings-layers, 2026-11-11): what the settings layers do not yet cover

- **The interviews' known gaps (W46.settings-interviews).** Measuring document kinds on photos and PDF pages
  needs macOS 26 for the classifier. A Claude plan counts only after "Check the sign-in" passes (one short message
  on the plan). The period, language and script rules that pick a public test set use the period's middle year
  to choose the bench's strata, based on interpretation of the answers. (accepted: the classifier requires macOS 26,
  plan access requires a sign-in check, and the test sets are chosen from the interview answers)
- **The run still reads the app's processing settings, not the solver's picks.** The frozen record carries both: the
  resolved layers and the `UserDefaults` processing settings the run actually used. Running a batch from the
  solver's picks is the Advisor's job. (accepted: the run reads the processing settings by design; the Advisor's Apply carries a pick into them, W46.settings-sheet, W49.proc-settings-advisor-advanced)
- **A Live Capture session's layers resolve at Finalize.** The session cannot know its collection folders before
  then, so each folder's record uses that folder's layers as they are at Finalize. The processing settings are the
  ones the session took when it started. (accepted: a session cannot know its collection folders before Finalize)
- **The monthly ledger can include estimates and unknown charges.** Process Files and Live Capture record paid
  attempts before transport. Replies replace the estimate with provider-reported dollars where available or with
  reported usage at the configured rate. A crash, a lost response or a provider job with no ID can leave an
  unresolved estimate or an unknown amount. A provider batch can reconcile the completed part of a cancellation
  when the provider returns terminal counts and usage. Existing run estimates remain labeled as estimates.
  **Process Files applies the monthly limit** before requests, including work in flight from concurrent runs.
  Preflight can also price whole PDFs, batches and segmentation before a run sends anything. Estimated admission
  and billed usage can differ, and recovery keeps completed reads where available. The ledger records requests
  against their admission month. (accepted: the provider only exposes some billing evidence, W49.proc-ledger-track-paid)
- **The guarded writer checks, then writes.** A local process that swaps `.archivesuite` for a link between the
  check and the write could redirect one write (`SPEC/collection-settings.md`). Accepted: it needs a hostile local
  process. (accepted: needs a hostile local process)
- **The named processing profiles are gone, with no migration.** Nothing real was saved with them (owner,
  2026-08-01). (accepted: no migration because nothing real was saved with them, owner 2026-08-01)

## Human Poor OCR flag and new-output headers (W44.reocr-spec, 2026-11-07)

`OCR Poor` is reserved for a person's assessment. `TagGenerator.parseTagResponse` rejects that token
in model-produced subjects and malformed date positions, even if it appears in a controlled vocabulary;
manual subject editing and copy-source tags keep their existing semantics. New text pages record a
known Kind (explicit choice, classifier record, then validated import), with unknown left absent.
Actual-reader provenance precedence is unchanged; all freeform labels are sanitized and fitted to
one line. PDFKit can group short header lines across a wide provenance line; Core recovers the
header's physical order and removes only its exact character ranges from the original transcription.
Core exposes per-text-page headers through both app extractors. The improvement dialog,
flag-generation store and content replacement remain queued under W44.reocr-processor/reader.
Scratch proofs: `test-dual-date.sh`, `test-ocr-page-kind.sh`, `test-institutional-compute-import.sh`.

## FIXED (W46.ocr-ppocrv6-hands-curve, 2026-11-02): incomplete fine-tune evaluation could shrink its sample

`scripts/segbench/ocr_ppocrv6_hands.py::cmd_report` previously skipped missing held-out readings, so an
interrupted evaluation could appear as a smaller completed comparison. `tune_scores` now requires every
planned reading; an existing empty reading remains a zero. `tune_pairs` aligns curve and device contrasts
by page identity and rejects different holdouts even when their counts match. Five synthetic contracts
cover missing/empty readings, page alignment, all nine 80/160/240 CPU/MPS contrasts and the conditional kit recommendation. The report and bench
panel distinguish page intervals from unmeasured training-seed and cross-hand variation.

## FIXED / experiment awaits cap headroom (W46.ocr-ppocrv6-hands-paid, 2026-11-02): stop on missing billing; never repeat retained attempts

`scripts/segbench/hand_icl_gateway.py::call` initially continued across nine HTTP 502 replies without usage.
It now stops at the first new missing-usage outcome; `require_clear_billing` checks all item ledgers before
credentials or another request. Paid runs require the original frozen pack/truth/output; cached request
hashes are validated before credentials. A validated append-only acknowledgment pins the exact ten old
ID/request hashes and original 155-row ledger prefix, retains the owner-approved $.80 and never retries
those IDs. Raw acknowledgment markers, altered prefixes and subsequent acknowledgments are rejected.
`report` refuses incomplete accuracy; `status` is read-only accounting. Offline and actual-run proofs pass.
The final headless check also found `section.panel { display: grid; }` overriding this panel's `hidden` flag;
a scoped `#hands-icl[hidden] { display: none; }` now hides the incomplete panel while complete data still render.

The authorized resume ended at the existing reservation guard: 207 conditions, 195 successes, two known-billing
content-filter refusals and ten retained old failures. $1.627833 known conservative charges + $.80 retained =
$2.427833 counted; the next $.08 reservation exceeds $2.50. No call is outstanding, no new uncertainty arose,
and six Blackwell conditions remain untouched. W46.ocr-ppocrv6-hands-paid-cap-ok asks for $2.60 working headroom
(projected final counted cost $2.480210); no further call until answered. Details and measurement limits:
`segbench-results/ocr-ppocrv6-hands-paid.md`. No accuracy verdict; bench panel hidden.

## RESOLVED (W46.fix-marks-sheet-feedback, 2026-11-04): marks question feedback reconciled; 7 pages still need box work

The owner's 2026-11-01 export put 18 comments on 12 core pages in transcription fields, and the sheet's boxes and 2400 px copies hid the text. The recheck sheet (`marks_feedback.py prepare`) shows original JPEG bytes with clean native-pixel crops, rotation, hideable boxes and a separate note per mark. The owner rechecked nine places on 2026-11-04, and `marks_feedback.py fold` writes a derived 40-page record beside the untouched da388b05c388 freeze (`segbench-results/marks-set-reconciled.md`). 32 pages are detector truth. The **8 pages still excluded** need box work first: four with duplicate/connected/part boxes left unmerged, one with grouped sub-annotations nobody drew, one sideways page with an incomplete box (the owner: re-run it properly), RG165-15a0647456422fb9, where one box contains three others, and Dean-24a6d76b84c2729b, where the owner rejected a page-sized box as a cross-out mark and the stroke itself may have no box. Of the nine places only one clean reading is scored; five unread, one incomplete, one uncertain and one reading left in the note field stay unscored, verbatim, outside Git. Detector and transcription work reads the derived record, not the freeze. The freeze report's status line points there and survives `marks_core.py::report` replay.

## RESOLVED (W46.seg-boxes-score, 2026-11-04): scorer cap and support safeguards; experiment complete

`seg_boxes_score.py::cmd_collect` is serial under the collector lock (one worker), so the gateway
reservation/check/send cannot race the cap. Cap, provider and unknown-usage failures stop instead of
becoming neutral votes; only billed, completed, unparseable replies vote neutral. Every new uncertain
reservation stops before credential access, and a retry needs an explicit owner-approved
`retry_unsettled_once` (two interrupted requests were each retried once, on 3 and 4 Nov, their full
allowances retained). SC0122's owner estimator refuses an uncovered control stratum; training status is
per route. The full report is `segbench-results/seg-boxes-score.md`: 546 valid gateway calls, $5.9198 counted
of the $6.80 cap. `seg-boxes-score-local.json` stays as the SHA-pinned owner-estimator source of
`seg-kit-gate-sherlock.json`; its SC0122 owner block is identical to the full report's. No app behavior changed.

## FIXED (W46.mac-card-provenance, 2026-11-02): Mac OCR card truth and public coverage

`scripts/segbench/ocr_mac_local.py::hw_card` now reuses `ocr_card.TRUTH_96`, including both model
drafters, unchecked agreement, blind owner checks and ten unresolved hand places. Its scope distinguishes
the Mac-only 96 from LightOn's FarmShare/Sherlock, Qwen3.5's Sherlock and Xiaomi/Paddle's Sherlock public
counterparts; Granite's refused cluster pilot has no 895 score or Mac-versus-cluster penalty estimate.
The bench's truth-limit summaries are qualified too. Six synthetic tests and two actual offline report
generations pass: the entire pre-card numeric/settings/runtime body is byte-identical. No inference,
truth edit, spend or default change; the parent box-reader verdict and Phase-4 gates stand.

## FIXED (W46.seg-kit-truth-provenance, 2026-11-02): SC0122 kit truth provenance

`kit_gate_sherlock.py::{score_boxes,refresh,render,CARD}` now labels SC0122's 188-gap,
paired and document-exact rows as diagnostics against tag/teacher-drafted truth. Its offline refresh
reuses `seg-boxes-score-local.json::sc0122_owner` (introduced in `4383ab97`), validates route/support
and estimator arithmetic, and records the source hash. The 30 known disputes plus 60 controls weighted
to 158 agreed document gaps give 98.1% (2B), 99.5% (teacher/4B): sampled gap estimates, no owner-supported
document-exact claim or held-out generalization. Bench builds reject stale provenance and expose the
same support/limits. Original numeric diagnostics, checkpack and Sasha's held-out lead are unchanged.
Offline contracts, repeat generation and actual headless desktop/mobile rendering pass. No model run,
truth edit, owner work or spending; unfinished box gateway/offset gates remain intact.

## FIXED (W46.measure-report-consistency, 2026-11-01): persistent layout card and qualified Find prose

`layout_photo.py::score_md` now writes the parent report's five-field measurement card into
`layout-photo-tables.md` on every generation. `place-geom.md` describes Find's roughly 86.1–87.0%
overall range without claiming exact equality or a significant effect. Repeated offline generation
retains the card; numeric tables and the layout/line-selection verdicts are unchanged.

## FIXED (W46.kind-mixed-support, 2026-11-01): mixed-filter support and uncertainty

`kind_atrium.py::{mixed_support,mixed_support_md,report}` now separates the 1,881-page covered-frame
point estimates from all 2,000 pages' call denominators. Under agreed-handwritten=nonmixed, Qwen's 165 calls
have a 90.91–99.39% precision point-completion range; regression's 221 calls have 36.65–42.99%, before
covered-frame sampling uncertainty. Unrestricted unsampled-stratum sensitivity is separate. The invalid
bootstrap is replaced by finite-population completion bounds conditional on every owner threshold answer,
including the eleven top-ups, with the 39-page census fixed and the 19 noncensus singleton patterns allowed
unjudged outcomes. These are partial-identification bounds, not confidence intervals. Missing support fails
rather than being renormalized away. Report, JSON and bench panel agree; ATRIUM remains only a mixed-signal
candidate. The independent 33.02% mixed-share estimate, owner answers and hand/form results are unchanged.

## FIXED (W40.fix-processor-failed-ocr-wrapped, 2026-11-01): a never-read page wrapped as GeminiRefused or CascadeExhausted was filed image-only

`GeminiRefused` and `CascadeExhausted` carry every reading's code (`OCRResult.readingCodes`). Live Capture
holds a page for Retry when all of its configured readers fail before producing a reading, including when a
reader answers 402, has no key or throws. A refusal such as `SAFETY` or `Recitation`, or a cut-off first reading,
still files image-only. Anthropic's low-credit reply is recorded as a 402. W49.proc-request-failure-codes also
holds pages for Retry when Anthropic rejects a faulty or oversized request (`invalid_request_error` or
`request_too_large`), matching bare HTTP 400/413 from OpenAI, Mistral and OpenRouter. The hold applies to
direct errors and to fallback or cascade results whose readings all failed. It also applies after a relaunch.

W49.proc-unread-page-files-image implements the owner's 2026-11-19 decision for Gemini's bare 500 when
there is no second reader. Finish files that page with its scan and no OCR text, preserves its siblings'
transcriptions, and reports it in the Finish summary and collection run log. Retry is available in the
Processing pane before Finish. For a filed PDF, add it in Process Files and choose Processing → Improve OCR.
Use that route to try a reader added after a training-protected session took its reader snapshot.
The scan must be embedded for the page to count as image-only. A missing scan is reported separately and its
source photo stays in the Backup Folder.

## FIXED (W40.fix-processor-after-finish-not-processed, 2026-11-01): a document ended after a full Finish, in the same run, staged with no output

Found by owner session iphone-1 (`verification/sessions/iphone-1-returned.md`, step 4). A Finish that filed every
staged segment moved the session's `_processed` staging folder to the Trash (the W3.cap-r6 reclaim) and kept the
session live with `stagingDir` still set. The next document's `finalizeSegment` wrote its PDFs and manifest into
the missing folder with `try?`, so it staged as a `.noOutput` record, and the next Finish reported it "could NOT
be filed" with advice about the output folder's permissions and free space. Nothing was lost: the photos stayed in
the Backup Folder and a relaunch processed the next document normally.

Now `finalizeSegment` re-creates the staging folder before every write (`ensureStagingDirectory`; `persistManifest`
backstops it); a full Finish counts a segment still mid-processing as staged, so it keeps the folder and says
"still processing"; and the partial-Finish summary names a never-processed segment ("processing produced no
complete output … Retry it in the Processing pane") apart from a failed move, which alone keeps the output-folder
advice. Regression: `LiveCaptureRecoveryTestDriver` Test 30 (`scripts/test-recovery.sh`, $0, headless) files one
document, ends a second in the same run and asserts its PDF and manifest are on disk, then holds a third
mid-processing across the second Finish. Limits: a relaunch restores a failed record and relabels it, it does not
re-process it (the Retry button does); a Finish with an unplanned collection still gets the output-folder wording.

## FIXED (W40.fix-processor-rotation-axis, 2026-10-31): local Vision chose the wrong text axis

`RotationDetector` now takes axis and flip from the first-to-last character direction of one accurate
Vision pass. The four fast passes could choose the perpendicular axis on short-number tables and dense
small type, before the accurate recognizer could correct it. Direction votes use pixel coordinates and
confidence × recognized length; at least 80% must agree. Missing geometry, single characters and mixed
axes without a dominant direction abstain (`nil`), preserving the OCR model's rotation guess. The dedicated bounded Vision queue remains.

On all 96 frozen upright benchmark pages × four physical turns, exact corrections rose from 342/384
(89.1%) to 380/384 (99.0%): 29 wrong axes and 13 abstentions became zero wrong axes/flips and four
abstentions (p034, competing axes, in every turn). This is a development-set orientation check, not an
OCR transcription score or a guarantee for new pages. The 36 concurrent e2e fixture turns remain exact.
Reproduce and see limits in [`W40.fix-processor-rotation-axis.md`](../verification/evidence/processor/W40.fix-processor-rotation-axis.md).

## ✅ FIXED (W46.seg-unsure-mask, W46.kit-gate-coverage, W46.seg-report-refresh, 2026-10-31): segmentation scoring and kit evidence

Found by W46.measure-review's second pass. All three fixes shipped on 2026-10-31 (`4912d9a6`, `b4be290a`, `849310e1`;
entries in `SUITE_TODO_DONE.md`). What was found:

At baseline `9d8ab697`, `scripts/segbench/score.py::score_labels` counts unsure gaps as artificial agreements
after `forgive`, rather than masking them from boundary metrics (`W46.seg-unsure-mask`).
`scripts/segbench/institutional-compute/train_seg.py::cmd_check` can pass a non-shipped candidate without a
shipped comparator, a paired interval or complete held-out coverage (`W46.kit-gate-coverage`). Synthetic
reproductions and an independent refute-check confirmed both. The kit audit/anchor manifest retain pre-fold
truth, several generated conclusions contradict their rescored tables, and thirteen reports lack the required
card heading (`W46.seg-report-refresh`; label-clean already has an inline card). These are measurement defects;
the large Lincoln cloud/open gap stands. Phase 4 waits on all three fixes. Evidence and scope:
[`2026-10-31-2.md`](../execution-plans/processing-review/measure-reviews/2026-10-31-2.md).

## ⚠️ LIMITATION (W40.i-usb-build, 2026-10-31): what the iPhone cable route does not yet cover

The iPhone's USB route (Cable on its Connect screen; `Net/USBMuxBridge.swift` on the Mac, `Net/USBRelay.swift` in the
app; design in `REFERENCE.md` §Live Capture, *USB local relay, both phones*) is proven only without a phone: the Mac end
against a fake usbmuxd (`scripts/test-usbmux-bridge.sh`), the app end in host tests (`scripts/test-ios-usb-relay.sh`),
and the whole route in the simulator (`scripts/e2e-phone-mac.sh --ios --cable`), whose real app reaches the real bridge
through `scripts/fake-usbmuxd.py`. **Not yet seen on a device:** the real usbmuxd's `Connect` forwarding into a phone,
the trust prompt, recovery after a lock (expected about 10 s after unlock, an estimate), the cost of a fresh tunnel per
request (estimated a few milliseconds), and whether `http://127.0.0.1` passes ATS on a device (an IP literal is
exempt, as the Wi-Fi route already relies on). Those are the iPhone pack's (`W40.i5-usb`, then `W40.i4`). The route
rests on usbmuxd's private socket protocol: a macOS change would break the cable alone, which `scripts/usbmux-probe.sh`
in the health gate would catch. Uploads pause while the app is suspended, as on Wi-Fi (S-023); no background mode.

**Seen on a device, 2026-10-31** (owner session iphone-1, `verification/sessions/iphone-1-returned.md`): the real
usbmuxd forwards into the phone, `http://127.0.0.1` passed ATS, and the phone was already trusted. Pages arrived about
1 s apart. After an unplug the queued pages went across within about 30 s of replugging; with the phone locked,
sending stopped and resumed on return (34 s gap in that run; the time from unlock was not measured).

## FIXED (W46.ocr-regions, 2026-10-25): incomplete crop collections could shrink the scoring denominator

`scripts/segbench/corpus/regions.py::cmd_report` now refuses missing whole-page receipts, incomplete crop
indices, mismatched identities/geometry and unknown token usage before exporting a comparison. Empty detector
output remains a zero-scoring page; capped crops contribute no text and their token usage is retained. The
collected 354-page run was complete, so this guard does not change its scores. Exact panel-kind groups are
exported separately from overlapping annotation groups; order means include their matched-page counts.

## RESOLVED (W46.seg-lincoln-cloud-paid, 2026-10-24): public comparison confidence and unreachable review targets

`scripts/segbench/seg_lincoln_cloud.py::public` now uses the committed owner-only rule fit and its precisions:
the public cache has no owner OCR, so refitting there trained on empty text. Public window comparisons use
model photo calls, matching `public_segmentation.py`; `review_load` returns null when free-gap corrections
cannot reach 98%, rather than reporting all gaps as if they reached it. Scratch regressions cover unreachable
fixed errors and gateway cap/cache failures. The private item ledger keeps failed calls and full unknown-usage
allowances; `segbench-results/seg-lincoln-gateway.json` publishes the completed arms and the terminal Lincoln
GLM missing-gap failure without inventing a vote or full-box score. The bench displays that failed arm too.

## FIXED (W46.fix-window-duplicates, 2026-10-25): reject repeated page/gap entries

`scripts/segbench/method_window.py::parse_answer` rejects duplicate integer page/gap keys before insertion,
including equal entries. Regressions cover conflicts, normalized string IDs, missing entries and cache hits
that must fail without a new call or write. The read-only audit of 10,319 stored window replies found only
three duplicate-bearing records, all in the unscored Lincoln GLM arm; no published score is affected.
All three now fail; caches and the paid ledger remain intact. No model call or paid rerun was made.
Audit scope, failed-record exclusions and exact cache keys: `segbench-results/window-duplicates-audit.md`.

## ✅ FIXED (W46.fix-postcorrect-pack, 2026-10-29): post-correction pack repeated route/page requests

Fixed by `078615d2`: one request per id, sources pinned by family, baseline recomputed (entry in `SUITE_TODO_DONE.md`).
What was found:

At baseline `076b3d84`, `scripts/segbench/postcorrect.py::cmd_pack` selects `ocr-scorers-pages.csv` by route alone
and `owner_src` discards the source family. The collected Sherlock pack has 464 rows but 434 unique IDs; 30 rows
repeat identical model inputs, 14 with conflicting baseline NES. All 434 replies are present. Deduplicate source
selection, preserve the source family, and derive baseline scores from the actual reading supplied to the model.
The W46.ocr-postcorrect scorer must count each request once and recompute its baseline before publishing a result;
no model rerun is needed for identical inputs. Details: `../execution-plans/items/W46.ocr-postcorrect.md`.


## FIXED (W46.seg-check-context, 2026-11-15): flagged boundaries needed more surrounding pages

`FlaggedBoundaryReviewSheet` shows up to three retained pages on each side of the gap, including the larger
central pair, in a strip sized to the sheet. Moving between flagged gaps recentres it after a manual scroll.
Only the user's Split/Join answers are drawn between neighbouring pages; model proposals, confidence and cues
stay hidden. Run ends and short runs show just the pages available; rotations follow the retained run order.
The blind question, S/J keys and Done's every-gap-answer requirement remain in place.

The existing **3.2 s/gap** figure describes the earlier two-page sheet; the wider sheet needs a new owner
session before claiming that time for it. The timing pack builder now includes actual surrounding images and
rotations, and `scripts/time-flagged-checks.sh` rebuilds an old pair-only pack before a new session. Historical
run logs are retained. Key-free scratch proofs: `scripts/test-segmentation-review.sh`,
`scripts/test-flagged-check-timing.sh`, `scripts/segbench/test_check_time_context.py`; interaction and pixels are
checked by `ProcessorUITests.testFlaggedBoundaryPassNeedsEveryAnswerBeforeDone` in the off-screen VM.

## ✅ VERIFIED (W41.app-local-seg-proof, 2026-10-17): the local 8-bit segmenter reaches the app's review stage

The real corpus-trained Qwen3.5 2B at 8 bits now runs through mlx-vlm and the Processor's own window stage,
flagged review and skim on scratch copies of Herrnstein 19-39. Reproduce with
`scripts/test-local-segmentation-proof.sh` after a Debug build: it owns the server and app under one heavy lock,
checks memory, disables downloads and keeps boundary evidence. `segbench-results/proof.md` records the result
and its comparison to the bench. This is a development-folder plumbing proof; the locked-box accuracy and the
unmeasured 8 GB Mac remain as stated in `seg-students.md`. The managed download is covered by W50.beta2-seg-publish-shipped-c1.

## RESOLVED (W43.corpus-build-more, 2026-10-17): public corpus truth and kind checks

`scripts/segbench/corpus/src_omnidoc.py::truth` now retains the visible headers, footers, page numbers and
footnotes whose dataset reading-order field is empty. Previously they were silently omitted, penalising a
whole-page reader. Federal Theatre playbills and advertisements are excluded from `src_btp.py`'s typescript
pool. These sources had not yet been frozen or scored, so no published score changes. The expanded sample's
source conventions and remaining limits are in `segbench-results/bench-corpus/README.md`.

2026-10-18 pre-freeze audit: `src_si.clean` removes editorial margin labels and malformed nested closing tags;
`src_omnidoc.truth` removes annotation-generated Markdown heading markers. Pages whose figure lettering is
missing from OmniDocBench truth are explicitly dropped with reasons. `sample.cmd_sanity` now refuses a failed
Vision helper or a missing output instead of scoring missing files as blank OCR (an entirely failed stratum
previously had median zero and no flags). Offline regression cases cover all three defects. The SBB newspaper source is excluded as a whole: its supplied text has systematic incorrect words in
legible scan text, despite the ground-truth label (details in the bench README). No hosted reading
of these added pages has run, and the original 440 frozen pages and their scores stay unchanged.

## ⚠️ LIMITATION (W41.app-local-models, 2026-10-16): what the local open-weight model route does not yet cover

Settings › Advanced › Custom endpoints, local servers and the CLI › **The gateway is a model on this Mac** (`LocalModelRoute`; the
Local HD preset on Processing fills it). Open: **only Qwen3-VL 8B at 4-bit is measured on
a Mac** (`segbench-results/ocr-mac-local.md`); every Qwen3.6 figure shown is a hosted fp8 score or a bandwidth
estimate, and labelled so. The **model names** filled for Ollama and LM Studio, and every Qwen3.6 MLX name, are those
servers' usual naming, not checked against a live server; **Check server** shows the real list. Since W41.app-local-models-fu1 the reply is **streamed and
closed as soon as it loops** (the rule runs every 250 characters; closing the stream made mlx-vlm cancel the generation
in 53 ms and answer the next request in 0.3 s, measured on the M3 Pro, where a reply left to run held it 158 s). That
was measured with a Python client closing the socket, not through the app's URLSession, and not on LM Studio or Ollama.
The rule caught 51 of 62 FarmShare runaways while streaming; the other 11 still run to the cap. A looped or capped page
is **read once more** with `repetition_penalty`/`repeat_penalty` 1.05 at temperature 0 (FarmShare's retry, which
answered 9 of 71); Ollama's OpenAI endpoint is believed to take neither name, so there the second reading is the same
request and likely loops the same way. A capped page that was simply long (a newspaper read whole: 18 of 32 broadsheets
need more than 4,096 tokens, and Settings says so) pays that second full reading too before it fails. The streamed rule
also sees each reply's beginnings, which the 4,539-reply FarmShare check (on finished replies) did not cover: a page
with 2,000+ characters of one exact repeat that later recovers now fails (and is read again), where before it passed. Since W41.app-local-models-fu2 every local call turns **reasoning off** under three spellings at once
(`enable_thinking`, `chat_template_kwargs.enable_thinking`, `think`); only mlx-vlm 0.7.4 was checked live (a
thinking-on server answered the tagging call with the switch and spent all 512 tokens thinking without it,
`segbench-results/local-route-guards.md`). Whether **Ollama's** OpenAI endpoint reads `think`, and whether **LM Studio**
reads either template spelling, is unchecked; a server that ignores all three still thinks, and a local text call
whose reply holds no answer (cut, empty, or ending in `<think>`) now fails, so the tagger writes Date Uncertain and no
year, as before, but never tags read from reasoning. A cut reply fails even when its first line was a usable
classification. Text calls have no escalation model: their failure is final. A slow Mac running a big pick may reach the 600 s timeout (now the session's whole-request limit, since a streamed
request's own timeout only covers the wait between pieces) before the cap; that fails as `length` too, after up to ten
minutes, and is not read again. The loop check needs 2,000+ characters of one 4-400-character span with three or more visible characters, so a blank form of more than about 55 identical rows is failed as a loop, and a repeated paragraph over 400 characters, or a loop with a counter in it, is left to the cap. A local server that **requires a key** gets only the stand-in `local` (a saved gateway key is never sent to it). Pages are sent at the app's 2,048 px cap, where the bench used 2,400 px (its half-resolution ladder
stayed within about two points). **Live Capture** does not go through `schedulingWorkerCount`, so it can have up to
five requests waiting in the server at once, each on its 600 s timeout. Text calls (classification, tags,
segmentation) go to the local model too, up to six at once (tagging's own concurrency), uncapped beyond their own budgets, and are not timed in the estimate. A
local run's escalated pages are priced in the pre-run cascade line, but the estimate's own total stays $0.


**How the route behaves, in full** (moved verbatim from `CLAUDE.md`, doc-fix 2026-10-21): **A model on this Mac (W41.app-local-models, `Models/LocalModelRoute.swift`, Settings › Advanced (`Views/Settings/SettingsAdvancedTab.swift`)):** in gateway mode, **A model on this Mac** (`@AppStorage` `gatewayLocalModel`, carried as `GatewayConfig.localModel`) marks the endpoint as an open-weight model served locally by LM Studio (`127.0.0.1:1234/v1`), Ollama (`:11434/v1`) or `mlx_vlm.server` (`:8080/v1`). Settings recommends a model by this Mac's memory (W43.app-guide-refresh, from the rule table's Mac rows and owner call 7.6: under 16 GB none, Apple Vision instead; from 16 GB Qwen3.5 9B 4-bit, then Qwen3-VL 8B 4-bit, at every size, since no 27B-class reader has been measured on a Mac), shows the measured figures for it (`segbench-results/settings-routes.json`), fills the gateway fields at $0, and **Check server** lists the server's models (`GET /models`). The local route differs from a gateway exactly where W41.mac-local-measure said it must: a **4,096-token cap** (a loop stops in about half the time and comes back `length`), a **repetition check** (`LocalModelRoute.isRepetitionLoop`, also `length`) run every 250 characters of the **streamed** reply (`stream: true`, `LocalModelRoute.StreamedReply`, `NetworkSession.streamLines`), which closes the request as soon as it fires (W41.app-local-models-fu1), and a looped or capped page **read once more** with a 1.05 repetition penalty before it fails, the reason saying so (`afterSecondReading`; a second reading that fails differently keeps the first's code, so it still escalates), a 600 s timeout that also fails as `length` (a bigger model can loop past it before the cap), a reply that is all `<think>` failing as `unparsable` and otherwise `<think>` stripped, temperature 0, **one page at a time** (`schedulingWorkerCount`), and always the stand-in bearer token `local` (never a saved gateway key, never saved to the Keychain). **Send pages it fails to the escalation model** (`gatewayLocalEscalates`, frozen as `GatewayConfig.localEscalates`, off by default, since a local model may have been chosen to keep pages on the Mac) lets the cascade read such a page in the cloud, naming the local model as first reader. Settings warns when the URL is not loopback. The time estimate uses the pick's seconds a page, like for like on an 18 GB M3 Pro (33.73 s for the 9B, 35.09 s for the 8B, `ocr-time-like-for-like.md`). Limits: `KNOWN_ISSUES.md`. Contract: `scripts/test-local-models.sh`.

## FIXED (W49.proc-managed-local-ocr, 2026-11-26 → 2026-11-28) — App-managed local models cover page reading, handwriting split, labels, and Mac item-field dates

Settings › Models › Advanced downloads **Qwen3.5 9B**, **OvisOCR3** (individual photos), **Qwen3-VL 8B** (4-bit MLX),
**LightOnOCR-3 4B** (8-bit MLX, handwriting pick), **Gemma 3 12B** (box/folder labels, batched to Finish during local
runs since `W49.proc-gemma-external-switch`), and **Qwen3.5 4B** (item-field publication dates, `W49.proc-managed-item-fields-text`)
at the pinned revisions the bench read. `LocalModelSupervisor` installs and runs them one model loaded at a time, under
the 10 GB memory ceiling. For publication dates, the external mlx-vlm endpoint on port 8080 remains available
when the managed Qwen3.5 4B model is absent and storage is internal. [Local AI on this Mac](REFERENCE.md#local-model-benchmarks) covers storage choices and the capability budget (W50.beta2-proc-local-models-per-gb). Measured through the app on the 18 GB M3 Pro (`test-local-models.sh`):
- **Qwen3.5 9B** (`W49.proc-managed-ocr-9b-check`, 2026-11-27): fresh network install 364 s (5.98 GB / 5.57 GiB), first read 26 s (model load included), 7.95 GB peak (bench 99-page peak 9.1 GB). (accepted: measured installation and read)
- **Qwen3-VL 8B** (`W49.proc-managed-local-ocr`, 2026-11-26): fresh install 43 s (hard-linked bench snapshot, 5.8 GB / 5.4 GiB), first read 27 s (model load included), 7.71 GB peak (bench 99-page peak 8.4 GB). (accepted: measured installation and read)
- **LightOnOCR-3 4B** (`W49.proc-kind-split-mac-fu`, 2026-11-28): fresh install 196 s (`8bit/` subpath, 5.16 GB / 4.81 GiB), first read 18 s (model load included), 7.24 GB peak (bench 99-page peak 7.9 GB). (accepted: measured installation and read)
- **Qwen3.5 4B** (`W49.proc-managed-item-fields-text`, 2026-11-28): fresh install 115 s (`lmstudio-community/Qwen3.5-4B-MLX-4bit` at `c43ee1d65576a5d98de1e8405cac93c371a655c1`, 3.06 GB / 2.85 GiB), first text-only item-field publication-date read 10 s (model load included), 4.51 GB peak (bench peak 4.8 GB). (accepted: measured installation and read)

## ⚠️ LIMITATION (W41.app-page-kind, 2026-10-16): what choosing each page's reader by its kind does not yet cover

Settings › Processing › Reading › **Send handwritten pages to a handwriting reader** (off by default; `PageKindRouting`) classifies dropped
photos before a run and splits them two ways (owner, 2026-11-24, `W49.proc-pipeline-prune-ok` 2): typed, printed and
form pages keep the run's model, handwritten and mixed pages take the guide's first runnable handwriting pick.
The **0.8 confidence floor** has [folder-held-out evidence](segbench-results/kind-floor.md). Round 6 kept it after
replaying the [40 scratch photos and the public three-way sample](segbench-results/kind-classifier-round6.md).
The old unreadable count included missing classifier results. All 40 scratch copies opened, including the 21 Motion
Photos. The trigger for the 37 earlier abstentions was never captured.
**PDFs are not classified for reader routing** (their pages become images only during the run) and keep the run's model, as does
a page **Rotate-and-rerun** re-reads (its temporary image is not in the plan); it applies only to a direct, non-batch
run, never a paid batch, the gateway, the Local Agent or **Apple Vision** (the Mac half of the split is W49.proc-kind-split-mac); a routed page that its reader **refuses or
fails** can buy a second read (the refusal readers, the cascade), and the pre-run second-reader and cascade lines are
still worded for the run's model only; there is **no
low-resolution kind** (the bench found no signal that catches it), so the guide's low-resolution pick is never
chosen; classification needs **macOS 26** (Vision's document request and feature-print revision) and keeps the run's
model elsewhere; the weights come from 144 pages of one corpus, so refit as labelled pages grow
(`segbench-results/kind-classifier.md` §6). The image-file classifier and default Vision OCR share a text pass.
The collection wizard skips the separate newspaper-layout read because it counts newspapers as print.

**The one list of kinds** (W42.int-s3, `OCR/PageKinds.swift`; `segbench-results/page-kinds.md`). A whole newspaper page
is told by the engine's own banded Vision reading, only on a page the classifier calls printed (30 of 32 whole pages,
no false call on 147 other pages and the owner's 144; about 1.3-1.7 s a page more, up to 14 s), and read as print by the
run's model, through the fixed PP region stage above (`W46.layout-newspapers`). W52 adds a tag-free shape route for
narrow clippings: 60–199 counted lines with widest lines from 0.15 up to under 0.31; the existing 200-line, under-0.2 whole-newspaper
shape remains unchanged. It routed 5 of 12 fresh camera-original
clipping candidates in the bounded out-of-sample check; the remaining 7 were rejected by line count, width or the
classifier. A fresh 20-page ordinary sample routed 1 page; its plan selected regions but recorded the expected geometry
fallback, so no detector crop was trusted for that false positive. The fitted gate screen separately routed 4 of 30
ordinary printed-page controls. Whole newspaper pages retain the prior route. The PDF header's `Kind:` keeps its four values: a newspaper or a clipping
is written `printed`. The photographed axis is carried on each page's kind but nothing reads it yet. Through the app's own call the shape route now takes 17 of 104 ordinary pages, 5 of 11 clippings and 5 of 31 owner printed pages (`page-kinds.md`, a listed tolerance in its pin); read with Vision, 3 fall back whole and the 24 read in regions keep the same words (median word F1 between the reads 98.6) in column order where the whole read crosses columns, about 4 s a page slower, p072 1.5 points worse against truth and p084 level (`segbench-results/newspaper-shape-false-positives.md`, W46.p24-newspaper-shape-false-positives). (accepted: W52.newspaper-clipping-column-gate; human re-fit remains queued: W46.newspaper-recheck-human)

## ⚠️ LIMITATION (W41.app-institutional-compute, 2026-10-18): what the institutional computing import leaves open

`InstitutionalComputeImport` takes a cluster bulk run's text for the pages whose image bytes it read.
Both resume paths reload the recorded folder in the background. If the folder was moved, deleted or emptied,
resume asks whether to read the remaining pages with the run's model or stop and put the folder back
(W40.fix-processor-instcompute-resume-silent). A mixed PDF resume gives an upper bound for its image pages.
If the folder still contains a readable index, each image is checked against it by hash at read time.
A replaced folder can still load, and the run's model reads individual pages with no match.

What the import does not do:
- **The estimates count every page.** The cost and time lines do not know which pages will match until each is
  hashed during the run, so they overstate a run with cluster text. A matched page makes at most one short
  text-only classification call. (accepted: which pages match is known only once each is hashed during the run)
- **Imported text follows the bench panel's prompt**, not the Processor's: the custom OCR prompt and the
  previous-page context do not change the imported transcription. When classification runs, it gets the custom prompt. (accepted: the cluster read every page with the bench panel's prompt)
- **Only image inputs match.** A PDF input's pages are drawn to temporary JPEGs whose bytes the cluster never saw.
  Paid batches, the gateway, the Local Agent and Apple Vision runs ignore the import. (accepted: a PDF's pages are drawn during the run, so the cluster never saw their bytes; the other routes do not read pages through the import)
- **Every page is hashed** once more than it is read (one extra read of each input), the price of matching by
  content rather than by name. (accepted: the price of matching by content rather than by name)
- **Older bulk output without `_meta.cluster` does not import.** No institution is guessed. Use a new output folder
  with the neutral kit; no migration is provided because there is no kept app output. (accepted: no kept app output, so no migration)
- **The kit supports Slurm/NVIDIA only.** Profiles describe local policy and memory; offline dry-runs do not
  prove CUDA/model compatibility or throughput. The example university is fictional. Run the frozen truth
  check on a new cluster before bulk processing; ask its research computing office for allocation/runtime settings. (accepted: the kit's scope is Slurm with NVIDIA GPUs; other clusters need their own truth check)

## ⚠️ LIMITATION (W41.app-ocr-cascade, 2026-10-16): what the cheap-first cascade does not yet cover

`OCRCascade` (off by default) re-reads a failed page with the user's escalation model. Fixed since its Tier-2 review
(W40.fix-processor-cascade-edges, 2026-11-03): an errored **Anthropic batch** item now carries its error type as
its code and its own message (nested or flat body; a low credit balance or `billing_error` is `402`), so a batch
`api_error` escalates as a Gemini batch 500 does, and an overloaded or rate-limited batch page is now re-read by the
high-use retry pass at the synchronous price, as a Gemini batch 429 already was; a **Stop** before or during an escalation read returns the page to its first reading's failure rather than
`CascadeExhausted`, and batch collection holds back any page a Stop left without text; the recorded cost of an
escalated or refusal-read page is priced at the slider fraction on every path, as the pre-run line is (the
synchronous path used to price it at the per-file dimension scale). A Stop during the refusal readers alone (cascade
off) still leaves `GeminiRefused` on the synchronous path. What it leaves open: a **disagreement** escalation that fails keeps the first reading
and its spend is not added to the run's history; the breaker (`OCRCascade.Breaker`: the first 20 escalations, then
at most a quarter of the run's pages) counts afresh after a resume. Since this item every client fails a reply cut
off at the token limit (`length`) instead of saving the cut text; on OpenAI reasoning models a high Thinking level
spends the 8,192-token budget on reasoning too, so a dense page there can now fail where it used to keep partial text. A **Gemini** page
cut off at the limit counts as a refusal, so with the refusal readers on it buys one of their second reads even with
the cascade off (it used to save the looping text); those reads are not bounded by the cascade's breaker and the
pre-run line does not count them.


**How the cascade behaves, in full** (moved verbatim from `CLAUDE.md`, doc-fix 2026-10-21): **Cheap-first OCR cascade** (W41.app-ocr-cascade, `OCR/OCRCascade.swift`; off by default). Settings → **Escalate failed pages to** picks one built-in model of any keyed provider. On the direct-provider path, a page the run's own model fails on is read again by it: a reply cut off at the token limit (`length`), an unparsable reply (`unparsable`), a server error with no text (500, Anthropic `api_error`), or a Gemini refusal. Never escalated: transport errors, timeouts, 429/503/529 (the retry passes take those), key/quota/request errors (escalating would send every page to the dearer route), a remote gateway (a local model's gateway escalates only when its user allows it, W41.app-local-models), the Local Agent, Apple Vision as first reader, and the Tools diagnostics. The kept text is marked in `OCRResult.secondReader` (`trigger`, `firstCode`, `firstReader`, cost), which names the reader in the PDF header and adds to the run's history cost. An escalation that fails too fails the page as `CascadeExhausted` (never auto-retried), except a Gemini refusal, which goes on to `OCRRefusalFallback`'s readers without the cascade's route. Opt-in, experimental: **also escalate pages whose word count disagrees with Apple Vision's** by more than 1.5× (Vision runs locally, free); a failed escalation there keeps the first reading. A per-run breaker (`OCRCascade.Breaker`) lets the first 20 escalations go and then at most a quarter of the run's pages, so a fault on the first route cannot send the whole run to the dearer one. Frozen in the run snapshot (`SessionProcessingConfig.cascade`, `PendingRunRuntimeConfig.cascade`, and the paid-batch journal's `PendingBatch.cascade`). With the cascade off, Gemini's new `unparsable` code is not a refusal, so it buys no second read. Open limits: `KNOWN_ISSUES.md`. Since this item every client fails a cut-off reply as `length` rather than saving the cut text (Gemini `MAX_TOKENS`, Anthropic `max_tokens`, any OpenAI-compatible `finish_reason: length`, sync and batch). Why: `ArchiveOCRBench/difficulty.md` §4 and its proposed rule. Contract: `scripts/test-ocr-cascade.sh`.

## ⚠️ LIMITATION (W41.app-ocr-default, 2026-10-15): Gemini refuses some printed text; a second reader covers it

Every Gemini model ends some reprinted published pages with no text (in the W41 panel, the same two printed 1900-1949 pages on every
Gemini route). `OCRRefusalFallback` reads such a page with the user's Claude (plan or key), OpenRouter (Qwen3.6 27B, W41.app-openrouter-fu1), OpenAI or Mistral route, on the
synchronous path and as Gemini batch results are collected (W41.app-ocr-default-fu1), and records it in `OCRResult.secondReader` and
the PDF header. The run summary and history count those pages and add their estimated cost; the pre-run pane gives only a per-page
price range, because how many pages Gemini will refuse is not known in advance. With no second route the page fails, saying how to
add one. Residual limits: a batch chunk's refused pages are second-read concurrently (up to cores − 2), so a chunk with many refusals
can hit the second provider's rate limit, and such a page then fails `GeminiRefused` until the operator's Retry; a second read done by
a per-item Retry after the run was recorded is not added to its history; thinking tokens are counted only for 3.8 Flash (~117 a page).

Since W52.proc-agy-refusal-fallback (2026-12-17) the same holds for Gemini behind the Antigravity CLI (`agy`): a result whose
error names a recitation or copyright stop, or a brief answer with no transcription header that only declines on copyright
grounds, is `cli_recitation` (`LocalAgentVerification`), and `OCRRefusalFallback.agentRefusalRoutes` reads the page with the
other subscription CLIs first (`claude` on the plan, then `codex`), then the keys above, and with no cloud route an installed
managed reader on this Mac. Live Capture files an unread `cli_recitation` page image-only, as a verdict. Residual limit: the
detection reads `agy`'s wording, which Google does not document; a refusal worded otherwise stays a plain CLI failure for the
operator's Retry. W52.proc-agy-refusal-wording tried to capture a real one: on 2026-12-17 (`agy` 1.5.22) gemini-4-hydrogen-low
and gemini-4-neon-low both read the two pages every AI Studio Gemini route refused in W41 (p018, p074) and returned SUCCESS with
the full text, so there is no refusal wording to pin; the contract pins that measured SUCCESS stream instead (accepted: measured
provider behaviour, W52.proc-agy-refusal-wording).

## ✅ FIXED (W41.ocr-smoke-term): the smoke hung under a blocked TERM and passed failed jobs

`test-smoke.sh` launched the driver with the engine's inherited signal mask, so its `kill; wait` cleanup
waited forever after TEST_DONE. The child now unblocks TERM before exec (as W40.a3's E2E launcher does);
teardown signals only the verified direct child, bounds TERM then KILL, and keeps the scratch dir and fails
if the child cannot be stopped. The name-matched `pkill -x ArchiveProcessor` calls are gone, so the smoke no
longer kills an owner's running Processor. The oracle passed a run with "1 succeeded, 1 failed" because a
failed job still leaves a placeholder PDF; it now requires the marker, the driver's `manifest.tsv` and one
PDF per input to agree that every input succeeded. Proof: `scripts/test-smoke-teardown.py` (gate step).

## ✅ FIXED (W41.ocr-prompt-app): transcription scope was underspecified

`OCRPrompt.build` TASK 3 now states the owner's rules for the whole foreground sheet, including archive
and database additions and `[illegible]`; background sheets and non-text symbols are excluded.
Foreground box/folder labels remain transcribed. The classification/orientation tasks and response parser
are unchanged. Regression: `scripts/test-ocr-prompt.sh` (also in the app's smoke test); live comparison:
`segbench-results/ocr-prompt-app.md`. This changes the instruction, not a guarantee of every model's recall.
The other-sheet ruling lives in the existing foreground paragraph only: a separate TASK 3 sentence for it
moved the default model's start/continuation call on p062 read alone (measured, same file). That call is
sensitive to any TASK 3 wording on such a page, and run-to-run noise in a real folder sequence is ~4 pages in
20 for every prompt, old and new alike. With the previous image, every version gets p062 right.

## ✅ FIXED (W40.a3): E2E inherited processing preferences and a blocked shutdown signal

The real phone↔Mac harness now selects live LAN processing, Gemini Flash-Lite, automatic tags,
no paid rotation and full-size synthetic inputs through process-local launch arguments. Saved
Vision, stage-for-later, local-agent, gateway or custom-prompt preferences cannot change its route;
the owner's saved processing settings are not rewritten. Three-image runs cost a few cents.
The engine's inherited signal mask blocked TERM, so the output oracle could pass while teardown
waited indefinitely. The captured Mac child unblocks TERM before exec. Cleanup verifies direct-child
ownership, bounds TERM/KILL waits, reaps before redacting logs and reports PASS only after cleanup.
The scratch proof exercises graceful exit, ignored TERM, an exited child and foreign-process refusal,
plus PID/parent, spaced/empty arguments and signal-mask preservation across the actual launcher.
Runtime evidence and the final unattended rerun are under `verification/evidence/capture/`.

## ⚠️ LIMITATION (W36.seg-opt-siwc, 2026-10-12): the ChatGPT plan route has not met OpenAI's real servers

- **Built and tested against a fake only.** Sign in with ChatGPT needs a person in a browser with a ChatGPT
  account, so the unattended build proved the protocol against an in-process fake (`scripts/test-segmentation-chatgpt.sh`:
  the real loopback listener, signed ID tokens, refresh, revoke, the stream and every documented error code). The
  first real sign-in and one real window are the owner's check. Three things only a real server can show: whether a
  plan request takes inline `input_image` parts (if not, it fails with `subscription_sharing_unsupported_capability`,
  which stops the run, and the window would have to be sent another way); whether it takes `reasoning.effort`; and
  how the issued client id behaves when a different account signs in after a sign-out (the app starts a new
  registration then, which OpenAI's docs allow). (accepted: owner 2026-12-05 — Stanford's ChatGPT workspace blocks open-source OAuth Sign in with ChatGPT (tested 2026-11-28), free personal accounts are ineligible for `chatgpt.tokens.use.direct`, and institutional/Enterprise accounts have the Through Codex CLI route shipped in W40.fix-processor-codex-cli-segmentation; the direct personal-plan browser route remains fake-tested until a personal Plus/Pro account is available; W49.proc-chatgpt-real-signin closed)
- **No meter, so no share.** OpenAI gives an app no usage figure, so the ChatGPT line is the bench's token figure
  and its API list price, labelled approximate, never a share of the plan. A usage limit stops the run resumably
  with the Manage usage link; there is no 90% pause as Claude's plan route has. (accepted: OpenAI gives an app no usage figure, so the approximate token and list-price line is the most the route can show)
- **The token figure is the bench's**, measured through Codex with its harness subtracted
  (`input_excluding_harness_per_1000_pages`); the app's own requests have no harness, so it should be close, but it
  was not measured on this route. (accepted: the app's requests carry no harness, so the figure is a close bound and is labelled approximate)

## ⚠️ LIMITATION (W36.seg-opt-subscription, 2026-10-11): the Claude plan route, as built

- **Fixed in W49.proc-claude-stored-key-cost.** The cost panes report billing from `claude auth status`. With
  a stored API key, they show the CLI's reported dollars since the app opened. Segmentation estimates the
  charge for that key from its measured CLI usage at list price. Requests with unconfirmed billing may
  incur charges. Processor drops inherited shell keys and handles only sign-in metadata and reported cost.
  (accepted: fixed history; CLI figures can differ from the provider invoice)
- **The meter is account-wide and whole-percent.** Other use of the account during a run inflates the measured
  share; rule 7 discards a run only when a step jumps by more than the calls explain, or when a window resets. (accepted: the meter is the account's whole-percent figure; rule 7 discards the runs it cannot explain)
- **The ratio is stored unkeyed.** A change of plan shows as a ratio that moves; the median of the last five runs
  follows it after about three runs. (accepted: a plan change shows as a moving ratio and the median of the last five runs follows it in about three runs)

## ⚠️ LIMITATION (W36.seg-opt-review, 2026-10-11): where the window segmenter's run state is and is not kept

- **Fixed in W49.proc-batch-resume-approach.** A paid batch journal keeps the chosen segmenter, its optional
  local-model partner, completed windows and confirmed flagged-gap answers. A usage limit offers Stop and
  the batch can resume from its saved progress. Older journals without a recorded segmenter still use Manual.
  (accepted: fixed history; older journals never recorded the choice)
- **A window approach sends page images to its model even in an Apple Vision run** that has a judgment LLM. The
  approach is an explicit opt-in with its cost shown, so this is by design, but it is not text-only. (accepted: the window approach is an explicit opt-in with its cost shown, by design)
- **Every page's window image is held in memory for the run** (about 1,600 px JPEGs, so roughly 150 MB for 500
  pages), as the engine takes the whole page list at once. (accepted: the engine takes the whole page list at once; about 150 MB for 500 pages)
- **A box or folder photo the OCR model missed** is added in the skim, after the windows ran, so the gaps on
  either side of it keep the windows' decision rather than becoming a boundary by construction. (accepted: the skim adds it after the windows ran so the windows' decisions on either side stand, by construction)

## ⚠️ LIMITATION (W37.dual-date, 2026-10-06): where enclosure dates are and are not produced

- **Enclosure proposals come from the OCR prompt's `[enclosure]` marker and, since W49.proc-metadata-unified-apply
  (2026-12-03), from the one metadata call's quoted "sent with the document before" answer**, so Mistral, Apple Vision
  and pre-OCRed classification-only runs propose them too, on every tagging route but a model on this Mac, which keeps the
  separate calls: the open-model unified row (Qwen3.6 27B) fell below the separate calls on sender and title
  (`segbench-results/metadata-unified.md`). On that route a reader that writes no marker still proposes none; the owner
  can type a sent-with date in the manual tag sheet. Live Capture keeps no enclosure relations. Nothing checks that the
  covering unit is actually a letter. (accepted: owner 2026-12-03 Option b keeps the separate calls on local Mac models
  until a stronger local model clears the unified bar)
- **The manual sheet can now re-point an enclosure at another earlier letter** (or point a non-enclosure at one, or
  clear it) via the Covering letter picker, updating the sent-with date and catalogue companion
  `enclosedWith` while preventing self-links, forward links, label links, and chains. (accepted: fixed,
  W49.proc-manual-repoint-relation)
- The OCR prompt gained one optional instruction (the marker), so it is in every paid OCR call. (accepted: one optional instruction in the OCR prompt is the price of the marker)

## ✅ FIXED (W34.recov-flake): recovery Test 25 could clear a different session's staging folder

The missing-source fixture deleted U1's source before reopening its capture session. Without surviving
sources or a filed ledger, reopening selected a fresh timestamp epoch, while the test explicitly loaded
staging from the previous epoch. When the clock crossed a second, Stage-for-later Clear correctly targeted
the new session's canonical folder; the test then reloaded the old journal and reported three failures.
Term-level diagnostics reproduced that mismatch under CPU load on 2026-10-05. The fixture now seeds a
fixed historical epoch with an unrelated prior filed-group ledger and checks capture/staging identity.
Clear durability, processed-file preservation, relaunch and Finish assertions remain and name each term.
Production capture selection, Clear and finalization are unchanged. Verification uses disposable roots.
Debug build and independent adversarial review passed. Final recovery proof: 30 CPU-loaded and five normal
runs, all 253 checks passing per run. Removing the scratch ledger deterministically fails 12 checks;
restoring it passes. The two-image Processor smoke also passed. No real corpus was touched.

## ✅ FIXED (W22.mixed-batch-fu1): mixed PDF OCR lacked crash recovery before the image phase

A mixed run previously saved PDF outcomes only when all PDF work had finished and the image journal
started. A crash could resend paid pages or choose a suffixed output on rerun. The PDF stage now journals
before its first paid call, saves returned page results and exact output identities, and resumes only work
whose status is known. An unresolved in-flight page or uncertain output is shown for review rather than
automatically retried. The synthetic scratch interruption/relaunch check and Processor smoke passed on
2026-09-27; no real corpus was touched.

## ✅ FIXED (W12.dedup-fu1): Anthropic collection-name thinking exceeded `max_tokens`

`LLMTextClient.callAnthropic` used to send `max_tokens: 256` for `CollectionSegmenter` calls alongside
`budget_tokens: 1024` (Low) or `4000` (High), which Anthropic rejects. The body now comes from
`AnthropicTextRequest.body`: with thinking enabled, `max_tokens` is the caller's visible-answer allowance
plus the budget (1280/4256 for collection names), and without thinking the request is unchanged. The
key-free `scripts/test-thinking-budgets.sh` asserts both shapes at the 256 and 512 allowances. Fixed 2026-10-08.

## ✅ FIXED (W3.cap-r3-fu4): a late page could create a second filed document

After Finish, Live Capture now retains filed group IDs through cleanup and relaunch. A late page for one
of those groups stays in the Backup Folder with an instruction to start a new segment, instead of silently
opening another one-page document. The fix shipped in `92671c8`; independent Tier-2 review, scratch
recovery and manifest-persistence checks, and the synthetic phone↔Mac round trip passed by 2026-09-26.

## ✅ FIXED (W3.cap-r3-fu3): deleting a staged Live Capture page degraded its PDF

`CaptureSession.removePhoto` now refuses ✕ when the live segment is staged or mid-finalize and tells the
operator to retry/re-stage before removing the page. Previously it trashed the source, so the staged PDF
could carry a placeholder instead of the scan. The fix shipped in `d8f1c08`; independent Tier-2 review,
the scratch recovery suite, and the synthetic phone↔Mac round trip passed on 2026-09-26.

## ✅ FIXED (W21.seed-fu2): daemon Keychain warning missed changed provider items

The old marker comparison only checked account names. An in-app **Always Allow** edit can bump a provider
item's `mdat` and evict `/usr/bin/security`'s partition access while the account remains named in the marker.
The repair now records each item's UTC `mdat`; daemon startup converts both the recorded and live dates to
epoch seconds and warns when the item changed. Legacy markers fall back to comparing live `mdat` with the
local repair timestamp, also converted to epoch seconds. The warning says to re-verify CLI access because an
`mdat` bump can be harmless. `Gateway` is excluded because no CLI path reads it. Marker writes are atomic and
fail the repair visibly if they cannot be persisted. The fake-Keychain proof passes 18/18, including a timestamp
pair spanning the Pacific UTC offset, the former name-only blind spot, and a blocked marker-write case. No real
Keychain was read or changed.

## ✅ FIXED (W21.seed-fu3): app confirmation could re-break CLI Keychain access

The repair helper used to direct the owner to launch Processor and click **Always Allow** after setting
`apple-tool:,apple:`. That app confirmation could change the same item's partition access and make the CLI
prompt again; the guide repeated the instruction. The owner chose to keep this repair CLI-only and leave app
access alone. The helper and operator guide now state that boundary, and the hermetic fake-Keychain proof
asserts that the repair output contains no app launch or **Always Allow** step and the guide does not prescribe
one. The hermetic proof passes 20/20. No app, real Keychain, or GUI was opened.

---

## ✅ FIXED (W28.cert-fu2): a normal Processor Debug build could not launch under the suite's self-signed certificate

**Found and fixed 2026-08-12.** The build succeeded, but dyld aborted before either the app
or its headless recovery driver reaches `main`: Xcode 16's `ArchiveProcessor.debug.dylib` and the launcher
were reported as having different Team IDs. The local self-signed identity has no Team ID, while the hardened
runtime still enforced library validation. Consequently the documented clean-Debug `launch.sh`,
`test-smoke.sh`, and recovery-driver paths were not executable.

The target now sets `ENABLE_DEBUG_DYLIB: NO` in **Debug only**, making Xcode link the app body into the
ordinary executable that was already signed and accepted. Processor has no app-hosted XCTest target or
SwiftUI previews, so it needs neither the split dylib nor Reader/Notes' explicit
`disable-library-validation` entitlement. Xcode does inject `get-task-allow` into Debug automatically.

The signed-product audit found that Xcode also injected `get-task-allow` into Release despite its absence
from the shared entitlements map. The Release target now sets `CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO`:
hardened runtime and the explicitly declared network/file entitlements remain, while the signature contains
neither debugger entitlement.

## ✅ FIXED (W21.e2e-fu1): the phone↔Mac Tier-2 harness could not reach pairing

**Found 2026-08-12 while verifying W3.cap-r3-fu8; fixed 2026-08-13.** The script now resolves the real
`macOS` XcodeGen directory. API-36 keyboard dismissal checks WindowManager's actual IME window, sends Back
only while it is visible, and waits for it to disappear; the old `KEYCODE_ESCAPE` path was mutation-proven
to leave Gboard over `Connect`.

The first complete pairing attempt exposed W16.lan2's stale READY credential, later corrected by
`W21.e2e-fu2`. The harness keeps the LAN bearer out of logs and screenshots and retains raw backup and
finalized output under a private `/tmp` run directory. The composed gate passed on 2026-09-26 with all
three emulator→Mac fixtures, OCR tokens, years, and required phone screenshots present.

## ✅ FIXED AND VERIFIED (W21.e2e-fu2, W21.e2e-verify): LAN READY publishes the authenticated bearer

The test-only `LIVECAPTURE_READY` line once published the six-character Drive relay token, while LAN
`CaptureServer` authenticated a separate high-entropy `lanToken`; pairing with READY then returned HTTP
401. `W21.e2e-fu2` (`3767702`) made the LAN line publish the actual bearer, kept the relay line on its
separate token, and redacted bearer-bearing artifacts. Its first composed test attempt stopped at the
Gemini Keychain preflight. On 2026-09-26, the full synthetic phone↔Mac run passed with prompt-free
Keychain fallback, pairing, real OCR, three finalized PDFs, all expected tokens and years, and the
required phone screenshots. The output was isolated under `/tmp/ap-e2e-w3-cap-r3-fu3-20260926-04`.

## REFERENCE: the shared Processing pane during a finish (W3.cap-r3-fu6…fu12)

Moved verbatim from `ArchiveProcessor/CLAUDE.md` §*Primary Function 3* (doc-fix, 2026-10-21) to keep the guide inside its
budget; the guide keeps one line per rule and points here.

**Shared per-item Processing pane (A1).** The Live Capture Processing list and the Process Files "Files" list render from **one** shared component — `Views/Shared/{ProcessableItem, ProcessableItemRow, ProcessableItemListView, ModelChoiceView}.swift` — via thin adapters (`FileItem`, `SegmentItem`) that map the domain types (`OCRJob` / `SegmentStatus`) into a normalized `ItemState` + `ItemAction` vocabulary. Both panes now show the OCR **failure reason** + provider·model, and offer **per-item** retry / retry-with-model / rotate-&-re-run / view-text / reveal. Live's bulk **"Retry N failed"** footer = G1, the *all-failed* case of the same `LiveCaptureProcessor.retryFailed(groupIds:override:)` path (no bespoke retry logic). **Every Live retry is refused while `isFinalizing`** (`W3.cap-r3-fu7`): the end-of-session rotation review regenerates segments from a detached task with the panel on screen and no sheet over it, and a retry there re-buys the segment's OCR and races the record replace. The refusal lives in `retryFailed` itself, not only in the view, because the "Retry with model" sheet's Apply is *deferred* — that is the entry no view-layer gate can speak for. The bulk button's `.disabled(isFinalizing)` and `SegmentItem.actions(for:finalizing:)` withholding `.retry`/`.retryWithModel`/`.changeRotation` are so the operator is not offered what would be refused. Scoped to `isFinalizing` only — the two finish sheets are modal over the panel. **`W3.cap-r3-fu9` closed the hole in that reasoning:** the two PER-ITEM sheets are not the finish's own, and the rotation review is raised by BACKGROUND events (a segment staging, a phone heartbeat, a 5 s watchdog), so one could already be on screen when it went up. `proceedToFinishIfReady` now refuses to START a finish while a per-item sheet is up — the same class as the `pendingTagGroup` term beside it, and a HOLD (watchdog + close-nudge + `cancelPendingFinish` — which since `W3.cap-r3-fu9-fu1` is actually reachable, via the pending-finish row's "Cancel finish" button; before that it had no caller in the shipped UI at all), not a refusal; placing it there rather than in `finishSession` is load-bearing, since `pendingFinish` is cleared on the line before that call and a refusal one level in would DISCARD the finish. ⚠️ It did **not** settle what SwiftUI does with two concurrent `.sheet` presentations — unobservable headlessly, still `W21.vmgui-d`'s to see — it made the question MOOT, since all three answers are now unreachable: suppressed (review silently skipped and Finish then dead for the rest of the session), queued (a stale review whose edits `applyRotationReviewAndFinalize` drops on a nil `retained`), stacked (a model sheet revealed again inside `isFinalizing`). So the per-item sheet targets live on `LiveCaptureProcessor`, not in `LiveCaptureView`'s `@State` — the guard must see them, and deleting the view's copy keeps that one fact in one place — though ⚠️ the view→model leg is UNCOVERED, not compile-enforced as a first draft of this line claimed: re-adding a `@State` target compiles cleanly and makes the guard a silent no-op, which is `W21.vmgui-d`'s to catch. Consequence for fu7: its deferred-Apply entry is no longer reachable in production, so that guard is now defence-in-depth (kept, and still driven directly by recovery-driver Test 21) and its silent-refusal cost is no longer a live one. ⚠️ **On screen ≠ reachable, and `W3.cap-r3-fu10` settled the INTENT:** the finishing throbber's scrim is **meant to freeze the panel** — `LiveCaptureProcessor.isFinishingScrimUp` names the window, the overlay carries the decision, and `.frame(maxWidth:maxHeight:)` + `.contentShape(Rectangle())` state it in code rather than leaving it to `Color` being hit-testable by accident. Two things that decision does **not** settle. (i) That the code *achieves* the freeze is a code read, not an observation — and the overlay sits over an AppKit-backed `HSplitView`, which is where the SwiftUI hit-test story is least certain; confirming it is `W21.vmgui-d`'s job. (ii) It does not make the view edits spare — it splits them three ways: to the **mouse** the bulk/per-item buttons are covered twice (scrim + `.disabled`), the only defence-in-depth leg; to the **keyboard/VoiceOver** once, by `.disabled` alone, since a hit-test scrim is neither a focus ring nor an AX barrier (⇥+Space needs macOS "Keyboard navigation", off by default; reasoned, not measured); and the **deferred `modelChoiceTarget` Apply** once, by `retryFailed`'s guard alone, because a presented sheet floats *above* the overlay — an entry that needed a per-item sheet to coexist with the finish window, which `W3.cap-r3-fu9` has since made impossible. Freezing also takes the deliberately-kept `.viewText`/`.revealFiles` with it — accepted collateral, recorded at the overlay. `W3.cap-r3-fu11` is the ungated **Clear** button in the same window; fu10 re-grades it **MED → LOW** (no mouse path survives the scrim) without retiring it. Making the window modal to focus + AX, not just the pointer, is `W3.cap-r3-fu10-fu1`. **`W3.cap-r3-fu12` decided what an EMPTIED Captured pane offers:** the header cluster was gated on `!session.photos.isEmpty` while the session's unfiled work was not, so the ✕ on the last received page stranded already-paid-for staged segments behind "Waiting for photos…" — Finish and Clear are now drawn whenever `LiveCaptureProcessor.hasUnfiledWork` (the roster, `!statuses.isEmpty || pendingFinish`, deliberately wider than `staged`), from the SAME extracted `clearButton`/`liveFinishControls` both arms compose. ⚠️ Its adversarial pass caught v1 shipping a `.borderedProminent` Finish that was ENABLED AND INERT: `finishSession` guards `!staged.isEmpty` while `pendingFinish` is cleared a level above it, so over a roster of nothing but an orphaned `.ocr` row a press armed the flag, spawned a watchdog and returned silently. Hence the SECOND, narrower property `canFinish` (`!staged.isEmpty || !session.groups.isEmpty`) in Finish's `.disabled` — the two gates must come apart, because the operator in that state still needs **Clear**. Same item made `processingCount` exclude rows whose group has left the session, so it is now ONE definition shared with `proceedToFinishIfReady` (unfiltered it was a "Processing…" spinner that could never stop, and a pending-finish row that named work the finish had already stopped waiting for). Open follow-ups: `W3.cap-r3-fu12-fu1` (Clear there has no count/confirmation and wipes `finalizeSummary`) and `W3.cap-r3-fu12-fu2` (Review-rotation ON + a ✕-emptied pane silently discards every rotation correction). **Failure taxonomy (Tier-2, labeling only):** `LiveCaptureProcessor.labelStagedRecord(_:type:outcome:results:)` splits the old single `.failed` into `.failed(.noOutput/.incompleteOutput)` and promotes a **filed, complete image-only PDF** (document OCR'd to no text) to **`succeededNoText`** (amber warning, excluded from `failedGroupIds`). It is the **ONE labeller** for every evidence-bearing staged record: `finalizeSegment`'s first write and `applyRotationReviewAndFinalize`'s wholesale regeneration (`W3.cap-r3-fu6`), plus current-manifest resume (`W3.cap-r3-fu8`). Resume uses the persisted `retained.pages[].result`, so `.noOutput` / `.incompleteOutput` return to `failedGroupIds` and the existing retry UI; relaunch itself starts no call, so spending remains an explicit operator decision. The same retained pages restore the real page count behind the row and retry estimate (an empty-output record has zero artifact URLs, and a merged document has one PDF regardless of page count). A legacy or damaged record with no matching retained inputs keeps the prior `.staged` fallback — guessing from filenames or an empty result list could misclassify a complete text-bearing document. This is **label-only** — it does **not** change any finalize/deletion decision (deletion still keys off `executePlans`' `filedGroupIds` + `pagesComplete`), so the Recovery Core Directive holds unchanged. Files-side `OCRProcessor.retryOne(...)` (extracted from the modal retry loop) is the shared single-file retry seam.

## ✅ FIXED (W3.cap-r3-fu8): manifest resume no longer disguises a failed segment as staged

**Fixed 2026-08-12.** The current staging manifest persists both each staged record and its retained per-page
OCR inputs, but resume rebuilt every status row as `.staged`. A `.noOutput` or `.incompleteOutput` record was
still correctly refused by finalization—so its source remained recoverable—but it returned after a crash with
a success label, outside `failedGroupIds`, and with no retry action.

Resume now sends a current record through the same `labelStagedRecord` classifier as first-write and rotation-
regeneration paths. Failed records return failed and retryable; relaunch itself starts no OCR, so replacement
spend remains an explicit operator decision. Retained pages also restore the true page count used by the row
and retry-cost sheet (artifact counts are zero for no output and one for a merged multi-page PDF). A legacy or
damaged record without matching retained inputs deliberately keeps the prior `.staged` fallback: guessing with
an empty result list could call a complete text-bearing document image-only. Finalize/deletion decisions are
unchanged and still key only off on-disk filing plus completeness.

## ✅ FIXED (W25.modelsync-fu): the retry sheets opened on the wrong model — and one on the wrong provider

**Found 2026-08-02** (adversarial review of W25.modelsync; pre-existing, not introduced by it). **Fixed
2026-08-03** — see `SUITE_TODO_DONE.md` → *Owner-reported bugs (2026-08-02)*.

**Three defects, not the one filed.** The unfiled one was worst: `OCRRetrySheet` hardcoded `.gemini` +
`geminiModels[0]` with nothing ever overwriting them, so a failed **Anthropic / OpenAI / Mistral** run
offered to retry on *Gemini* at that family's cheapest model, with the Gemini Keychain key loaded to
match. Separately, `ModelChoiceSheet.init` seeded `initialProvider.models.first`, and
`ModelChoiceView`'s in-sheet provider switch set `newProvider.models[0]`.

**The fix.** Both sheets take `initialModel` from the caller and guard `initialModel.provider ==
initialProvider`, so a mismatched pair can't send one provider's model id to another's endpoint. The
in-sheet switch reads `ModelSelectionStore.savedModel(for:)`.

**Two invariants worth keeping.** (1) A retry choice is **never** written back to `ModelSelectionStore` —
it is a one-off, and must not change what the next full run uses; both sheets keep independent `@State`.
(2) **Live Capture seeds from `session.config`, not the app-wide selection**, because
`CaptureSession.activateProcessingIfNeeded` locks the session config at start so mid-session Settings
changes cannot affect a running session. Don't "simplify" either sheet into reading the store directly:
only the caller knows which notion of "current model" applies.

**Closed by W25.retry-backend (2026-09-05).** Retries now reproduce the immutable run/session backend
instead of offering a native-provider picker. Gateway-only and Local Agent retries need no direct-provider
key; the only per-item change available is an explicit image rotation.

---

## ✅ FIXED (W25.retry-backend): retries reproduce the locked backend

**Found 2026-08-03** (adversarial review of W25.modelsync-fu). **Fixed 2026-09-05 (this commit)** after the
owner chose the safe, honest behaviour: a retry always reproduces the original run/session backend. The
provider/model picker was a false affordance in gateway mode, so it is gone; an explicit direct-API escape
hatch was offered and declined.

`OCRProcessor.retryOne` and the failed-file loop now take the immutable `SessionProcessingConfig`, including
its gateway, Local Agent, provider key, model, and settings. Its PDF provenance comes from that same snapshot,
never mutable Settings. Process Files shows the actual locked backend and no longer needs a native-provider
key to arm Retry. Live Capture retains its session config for every retry and accepts only an optional rotation
override; that override cannot drop gateway/Local Agent routing and force a direct paid call.

**Tier-2 verification:** an injected no-network transport and committed fake Local Agent CLI drive all three
routes with deliberately conflicting mutable settings. `scripts/test-retry-backend.sh` proves direct, gateway-
only, and Local Agent retries use the locked route and that each generated PDF credits that same backend. An
independent adversarial review found the stale-PDF-provenance path before ship; the regression now covers it.

**Closed alongside it:** W25.retry-backend removed the retry cost panels with the false provider/model
picker, so no retry quote remains that could omit rotation or image-scale inputs (`W25.retry-estimate`).

---

## ✅ FIXED (W25.modelsync): a model change in Settings did not reach the Process Files estimate — or the run

**Found 2026-08-02** (owner-reported). **Fixed 2026-08-02** — see `SUITE_TODO_DONE.md` → *Owner-reported
bugs (2026-08-02)* for the full write-up and the four adversarial-review follow-on fixes.

**What was wrong.** The per-provider selected model (`selectedModelId_<provider>`) is the only processing
setting that cannot be `@AppStorage` — the property wrapper needs a fixed key, and this one varies by
provider — so `OCRView`, `SettingsView` and `ToolsView` each mirrored it into a plain `@State` seeded once
in `init()`, and `ModelSelectionStore`'s bare `UserDefaults.set` notified nobody. The Settings cost pane
read its own `@State` and updated; the main window did not. Because `startProcessing` passes that same
stale value, **a run launched from the main window called the previous model** — real money at the wrong
price, with the estimate faithfully describing the stale run.

**The fix.** `ModelSelectionStore` is now a `@MainActor ObservableObject`; all three views read it live.
`@MainActor` (not `@unchecked Sendable`) is deliberate: the cached ids are exactly the state a stray
background write would corrupt into a wrong paid model, so the compiler enforces it.

**Watch for:** anything that writes `selectedModelId_<provider>` with `UserDefaults.set` directly instead
of `ModelSelectionStore.saveModel(_:for:)` re-introduces the staleness for every observer.

---

## ✅ FIXED (W23.m5 + W23.h5-fu): Process Files reported tags as applied after discarding the write failure

**Found 2026-07-29** (owner-commissioned Codex full-suite review, confirmed finding). **Fixed
2026-07-31** — `ff792a9` + `088df94` + `4cf1fb7` + the trackers commit. The Process Files sibling of
W3.cap-r1 (below): the same `_ = try? MacOSTagger.applyTags(…)` on the ordinary OCR pipeline instead of
the live streaming one.

**What was wrong.** Every tag write in Process Files was its own `try?`. It swallowed each xattr /
coordination / verification / permission / filesystem failure, and the run then populated
`jobs[].appliedTags` and reported the file as processed as though the output were tagged. The PDF is
byte-perfect either way — what an untagged output costs is FINDABILITY: the Reader's tag-driven triage
silently omits it, so the operator learns about it the day a tag search comes back short. Folded in:
**W23.h5-fu**, the same silence one layer down — `PDFGenerator.generate` reports whether the image page
holds the real scan or the deliberate placeholder, and all five Process Files call sites were discarding
that too.

**The fix.** One seam, `OCRProcessor.writeOutputTags`, serves all 13 sites (`+Tagging` ×6, `+OCR` ×2,
`+Pipeline` ×1 — the 9 filed — plus 4 in `+ReviewFlows` that are the same defect; leaving those unrouted
would have made the new summary trustworthy and wrong). It returns whether the write landed. The run
records the verdict, and the "Done. N succeeded, M failed." status line + the batch log name the
affected files. Deliberately W3.cap-r1's mechanism, not a second warning channel.

Four decisions worth keeping:

- **The file still counts as processed** — the owner's 2026-07-18 decision, unchanged. Tags are
  re-derivable; withholding "done" over metadata would help nobody. Only the silence was the bug. (accepted: fixed, W23.m5; why the tag-failure record is built this way)
- **The record is keyed by the INPUT file, not the output.** `CollectionSegmenter.organizeOutput` MOVES
  *and RENUMBERS* every output (`00003 Box 12.pdf`) as the last step of a run, so an output name or URL
  recorded during tagging names a file that no longer exists by the time the summary is written. The
  input name never changes and is what the operator recognizes. (accepted: fixed, W23.m5; why the tag-failure record is built this way)
- **Self-healing, but only on a real attempt.** A later successful re-write (rotation regen, review
  retry) CLEARS the entry. A step that attempts no write does not: a post-run `retryOne` regenerates the
  PDF and — outside copy-source — does not re-tag it, so treating "no attempt" as success would have
  silently cleared a warning about a file that is still untagged. (accepted: fixed, W23.m5; why the tag-failure record is built this way)
- **Merge keeps it honest.** One merged PDF now covers every page, so its successful tag write resolves
  each page's earlier failure; the placeholder warning stays against the photo whose page is still a
  placeholder inside the merged PDF — the page an operator would actually re-shoot. (accepted: fixed, W23.m5; why the tag-failure record is built this way)

**Guard:** `scripts/test-processfiles-tagwarn.sh` (`ProcessFilesTagWarningTestDriver`,
`PROCESSFILES_TAGWARN_TEST=1`) — 79 $0 checks, no OCR/network/GUI, synthetic files in a temp dir.
`chflags uchg` makes the tagger genuinely fail; a real production site (`applyBoxFolderLabelTags`) proves
the WIRING and that fixing the permission clears the warning; merge, the summary copy and the h5-fu
placeholder path are all driven end to end. Proven non-vacuous by six neuters, each turning exactly the
expected checks RED.

**The colour half — also FIXED now (W23.m5-fu, 2026-07-31, `5342d2b` + the trackers commit).** The two
read-append-rewrite sites (`applyCaptureQualityTags`, `exportOriginalImages`) re-applied tags as a raw
`[String]`, so `MacOSTagger`'s Red/Purple DETECTION ran over names read back off disk: a document whose
**subject** tag is literally "Red" was stamped with Finder label 6 — and the Reader reads a red label as
a **box** photo. Both sites now pass the colour explicitly, derived from the page's classification by
`OCRProcessor.authoritativeColor(for:)` (`forJob:` coalesces `job.classification ??
job.result?.classification`, since a failed re-OCR can blank the result's copy). That is the same rule
`TagGenerator`, `applyBoxFolderLabelTags`, `performDocumentMerging` and the review flows already follow,
so a rewrite reproduces the label the FRESH write intended. Note the fix is **not** simply
`colorIsAuthoritative: true`: with no colour to pass, that strips the label off every genuine box/folder
PDF — a dedicated neuter holds that line. Copy-source mode was never affected (verbatim names, label
untouched). 12 of the guard checks cover this, driving both real production functions.

**Quality persistence + the phone boundary — FIXED (W19.q5, completed by W19.q7 on 2026-09-03).** A normal
re-tag used to treat `Q1`–`Q3` as unknown subjects and discard them, and a merge replaced its first component
with generated `appliedTags` that might not include a user-set Quality. The audited `MacOSTagger` transform
now applies one explicit Q intent: `Q1`–`Q3` replaces the current rating, the internal-only `Q0` marker
clears it without becoming a Finder tag, and no rating is invented from OCR. W19.q7 replaced the interim
interim phone transport with a clean Q-only protocol — no P alias or migration path. No-tagging was a true
no-op at the phone boundary until W40.fix-live-vision-drops-card-tags (2026-10-29): it now writes the phone's and
the tag card's human-set values, never a generated tag. Copy-source keeps source names verbatim while applying the explicit phone Q
decision; the merge preserves its effective Q value and the image mirror carries the PDF's Q unchanged.
`test-processfiles-tagwarn.sh` and `test-recovery.sh` exercise fresh re-tagging, Q0 clear, merging,
image mirrors, and the phone Q3 staging path on scratch files. Current retained records require and retain
their explicit tagging mode and unread policy, so a rotation replay cannot adopt a later Settings choice;
older retained-policy records are unsupported.

**Mac Quality controls and last-writer precedence — FIXED (W19.q6, 2026-09-02; this commit).** The
operator now sets the canonical 0–3 Quality directly in the Live Capture tag card and both Process Files
manual tagging flows; zero means no Quality tag. The choice is durable in the Capture manifest and reaches
both staged artifacts and the filed result. During review, three boundary holes were closed before release:
the OCR-failed `GeneratedTags` branch no longer returns before preserving the operator's Q; a manual Q1 or
Unrated choice replaces imported Q3 before the late Capture boundary; and a skipped multi-page card still
promotes a later per-page Q3 on its merged PDF. Scratch recovery, manifest and Process Files tag drivers
prove each case on disposable files; W19.q7 now sends Q directly over the companion protocol.

**The reclassification half — also FIXED now (W23.m5-fu2, 2026-07-31, `7a0043c` + the trackers commit).**
The sentence above says the review flows "already follow" the classification rule. They did — but only by
*appending* "Red"/"Purple" to the array and letting detection find it, and they cleared the way first with
`removeAll { $0 == "Red" || $0 == "Purple" || $0 == "Box" || $0 == "Folder" }`. Matching the literal word
is what made the label look right: a document whose genuine **subject** is one of those words lost it from
the file and from `jobs[].appliedTags` the moment anyone reclassified the page, and it never came back —
tag LOSS, the mirror image of the misfile above. All **three** sites (`applyReviewEdits`,
`updateClassification`, `applyDocumentReviewEdits`) now go through `OCRProcessor.reclassifiedTags(_:from:to:)`,
which takes back exactly one occurrence of each word the app added for the OLD classification
(`structureTag(for:)` + `authoritativeColor(for:)`) and adds one of each for the new one, in the fresh
`GeneratedTags` shape. The two halves are ONE fix: once a subject "Red" can survive the strip, raw-array
detection would promote it straight back to the box label, so every site now also passes
`colorIsAuthoritative: true` with the classification's colour. The OLD classification is read through
`taggedClassification(of:)`, which coalesces `job.classification ?? job.result?.classification` — reading
one field alone would strand the app's own "Box"/"Red" on a page that is no longer a box. Copy-source mode
keeps its verbatim pass-through and untouched label. 27 of the guard checks cover this, §8b driving all
three real production functions against real files on disk; three dedicated neuters hold each half.

---

## ✅ FIXED (W3.cap-r1): Live Capture invented Finder colours, and threw away failed tag writes

**Found 2026-07-18** (adversarial Capture review; the colour half is the never-applied other side of #5
below). **Premise re-confirmed by symbol on 2026-07-31** before a line changed — all three
`_ = try? MacOSTagger.applyTags(...)` sites were still there in `writeSegmentFiles`, at 666/673/699 (the
recorded 640/647/673 had drifted with W16.cfg\*).

**The defect — two of them, on the same three lines.**

1. **The colour was inferred from the text.** The live path passed a raw `[String]`, and that overload
   *detects* "Red"/"Purple" anywhere in the array. So a document whose subject genuinely is "Red" (the Red
   Scare, the Red Cross) was promoted to Finder label 6 — and lost "Red" from its tag list, since detection
   also removes it. Downstream the Reader reads a red label as a **box** photo, so an ordinary document was
   mis-parsed as archival structure. #5's fix (take the colour from the classification, not the words) was
   applied to the batch merge path in 2026-07 and never to the live streaming path.
2. **The write result was discarded.** `try?` swallowed every xattr / coordination / identity / permission
   failure, and the segment was then staged, finalized and reported as tagged. A PDF could land byte-perfect,
  count as **filed**, have its **source photo trashed**, and carry no subject/date/Quality tags at all —
   invisible to every tag-driven search in the Reader. This was the only way the "filed" verdict could be
   silently wrong.

**The fix.** One seam, `LiveCaptureProcessor.tagStagedArtifact`, used by all three sites:

- The app assigns exactly one colour (Red = box, Purple = folder, none = document), so `jsonTags.colorTag`
  is passed explicitly and `colorIsAuthoritative` is **fixed `true`** in the helper rather than left to the
  caller — this seam no longer has a code path that can guess. (accepted: fixed, W3.cap-r1; why the tag-write record is built this way)
- The helper returns whether the write landed; a refusal is recorded on the new
  `StagedSegment.untaggedOutputs` and `finalize` warns, naming how many filed files carry no tags and what
  to do. Optional field ⇒ a legacy staging manifest decodes and behaves exactly as before. (accepted: fixed, W3.cap-r1; why the tag-write record is built this way)
- **The file still counts as filed** — the owner's 2026-07-18 decision. Bytes are safe and retagging is
  possible, so withholding "filed" would strand the source photo over recoverable metadata. Only the silence
  was a bug. (Contrast W23.h5, where the *image* is missing and the photo genuinely must be kept.) (accepted: fixed, W3.cap-r1; why the tag-write record is built this way)
- Merge removes its about-to-be-deleted constituent PDFs from the record before tagging the merged output,
  so the warning never counts an artifact that no longer exists. (accepted: fixed, W3.cap-r1; why the tag-write record is built this way)

**Both had to ship together** (and did): (1) changes *which* overload is called and (2) changes *whether the
result is discarded*, on the same three lines — landing them apart would have silently reverted half of the
first.

**Verification** (Tier-2; scratch only — synthetic files in a temp dir, never a corpus): `test-recovery.sh`
Test 12 adds 11 checks — a subject tag of "Red" stays a searchable tag and takes no label; a box segment
still gets label 6 with "Red" exactly once; a successful staging records nothing and its tags are read back
off disk; a `chflags uchg` artifact makes the tagger genuinely fail and that verdict is both returned and
threaded onto the segment; and the merge path tags the merged file with no stale record. 56/56 ALL PASS.
Non-vacuity proven by neutering each half: colour → 1 RED, discarded result → 2 RED, all others GREEN.
`test-merge-safety.sh` and `test-output-file-safety.sh` re-run clean.

**Not widened (deliberate).** The **nine** equivalent `try?` sites in Process Files
(`OCRProcessor+{Tagging,OCR,Pipeline}`) are out of scope here and stay queued as **W23.m5**, which reuses
this mechanism rather than inventing a second one; **W23.h5-fu** (Process Files can't read the placeholder
signal either) folds into m5 for the same reason.

---

## ✅ FIXED (W50.rc-android-release): Android could crash on relaunch with an unsent page

The signed emulator build returned to the Android home screen after a force-stop with a page queued
offline. The paired-restart Robolectric regression reproduced a `NullPointerException` in
`CaptureViewModel.enqueueUpload`. Startup restored the queue and tried to resend before the view model
had initialized its in-flight upload tracker and job map. Both now initialize before restore. The
regression uses a saved endpoint and scratch session with unsent pages, then checks that the app
restores them and starts a retry. (accepted: fixed, W50.rc-android-release)

---

## ✅ FIXED (S-197): Android could send recovered markers as document pages after manifest damage

With a saved pairing, Android sent recovered photos as documents when the session manifest was unreadable
and no stale flag existed. It now holds those photos for classification and keeps the original manifest bytes
in a separate `session.unreadable-*.json` file before replacing the active manifest. The stale flag keeps the
hold in place if the replacement is interrupted. (accepted: fixed, W50.rc2-comp-s197-verify)

---

## ✅ FIXED (W23.m8): the phone's crash-durable session save couldn't tell you it hadn't saved

**iOS (W40.i-fix-ios-session-durability, 2026-10-21):** ported — `SessionStore.save` reports failure, a `capture-session.stale` flag, orphans held for review, the warning and Review row; an unreadable session file is set aside. iOS also moves the seq counter on after a stale launch; Android does the same since `W40.fix-android-stale-seq`.

**Found 2026-07-29** (owner-commissioned Codex full-suite review; premise re-confirmed by symbol on
2026-07-30 against `996a58b` before a line was changed — `SessionStore.save` still returned `Unit`).

**The defect.** `ManifestFileWriter.replace` already computed whether the new session snapshot reached
disk, but `SessionStore.save` returned `Unit`: it discarded that Boolean and wrapped everything in a
blanket `catch { }`. Nothing above it could tell a published snapshot from a lost one.

The cost lands on the NEXT launch, not the failed write. `CaptureViewModel`'s recovery sweep re-adopts
every `img_*` on disk the restored session doesn't mention, into a fresh **default Document group** —
correct when `session.json` merely lagged, a fabrication when the last publish never landed. Against a
stale manifest those files were tracked; what died with the write is the record of *what they are*. So a
page shot into a classified box/folder segment came back as an untagged Document page and the auto-retry
loop sent it to the Mac, which filed it into the archive under a classification nobody chose. Group
boundaries, Quality/date/tags, replacement provenance and segment-completion state went the same way,
and pages the stale manifest *did* list came back with stale metadata.

**The fix.** Three layers, because knowing in-process isn't enough when the loss lands after a restart:

1. **Propagate.** `save` returns whether *this* snapshot is durable, while keeping the no-crash contract
   the blanket catch existed for — a persistence hiccup still can't take down the capture flow, it just
   can't be mistaken for success. The one writer coroutine reports a change of state to
   `CaptureViewModel.sessionNotSaved` (its own UI line, not the status line, which the next capture
   overwrites); conflation makes it self-correcting, since a later snapshot that lands clears it.
2. **Make staleness durable.** A `session.stale` flag is created **before** a snapshot is written and
   removed only once that write is confirmed — set-before-write, not set-on-failure, because a kill
   *during* a publish leaves the same older manifest and must read the same way. `manifestIsStale()` is
   exposed separately from `Restored` because the worst case is a **first-ever** publish failure, where
   `load()` returns null and the photos on disk are exactly the ones the sweep would adopt as untracked.
   `clear()` drops the flag with the manifest. The view model reads it as the first statement of `init` —
   `resumeUploads()` reaches `setState` → `persist()`, and the first successful save clears it.
3. **Don't let the adoption lie.** Against a stale manifest the sweep adopts pages `needsReview = true`
   (persisted). They are **kept** — an archival photo can't be re-taken, so they stay visible, counted as
   un-sent in the heartbeat, and delete-confirmed — but `isSendable` refuses them at `enqueueUpload`, the
   single choke point every send passes through. A "Review" action opens the ordinary tag sheet on that
   segment; applying (or deliberately skipping) tags is the only thing that releases them.

Also fixed en route: `File.createTempFile` sat **outside** `ManifestFileWriter.replace`'s `try`, so an
unwritable parent threw straight past the function whose Boolean is now the caller's only evidence.

**Not widened (deliberate).** `finalizeSegment` now rotates the current group only when the segment it
finalized *is* the current one — every pre-existing caller does, but a held recovery segment is reviewed
while a restored in-progress segment is still open. The flag is durable against process death (the stated
failure), not against power loss: no unfsynced directory entry is.

**Verification.** 24 headless JVM checks over real scratch temp dirs (no device, no emulator, no corpus),
all five mechanisms proven non-vacuous by neutering — pre-fix `save` always reporting success → 11 RED;
adoption ignoring staleness → 3 RED; set-on-failure instead of set-before-write → 1 RED; `clear()` keeping
the flag → 2 RED; `createTempFile` back outside the `try` → 1 RED. 56/56 pass restored. Not covered: the
Compose banner and the view model's own wiring lines — the app has no instrumentation-test target
(`androidTest`), so those are compiler- and inspection-level only. *(Since W40.e8, 2026-10-21, the screens are covered
emulator-free by Robolectric Compose tests and screenshot goldens — `scripts/test-android-unit.sh`, a gate step —
including the capture screen's restored-session state; the `sessionNotSaved` banner itself is still unasserted.)*

**2026-12-07 follow-up.** Android restores a held group's review sheet independently of the open document.
After relaunch, both Cancel and Apply keep new shots in that open document. `CaptureTagSheetRestoreTest`
drives the view model through both actions on the recovery and ordinary sheets. (accepted: fixed by `W50.rc2-comp-s191-verify`, [S-191](../verification/SUSPECTS.md#s-191--android-can-replace-the-active-document-with-a-recovered-group-on-relaunch))

`ArchiveCapture/.../data/{SessionStore,ManifestFileWriter}.kt`, `capture/{CaptureModels,CaptureViewModel}.kt`,
`ui/CaptureScreen.kt`.

---

## ✅ FIXED (W23.m7): the Mac tag card acted on a Save/Skip it had not proved was durable

**Found 2026-07-29** (owner-commissioned Codex full-suite review; premise re-confirmed by symbol on
2026-07-30 against `5cc8616` before a line was changed — both halves were live).

**The defect.** `CaptureSession.applyMacTags` / `skipMacTags` did two things in the wrong order and
checked neither:

1. `_ = writeManifest()` — the `Bool` was discarded at both sites, so a failed manifest replacement was
   indistinguishable from a successful one. The card vanishes the instant `resolvedGroupIds` gains the
   group (it is *derived* from that set), so the operator saw a completed action, and the UI had no
   failure channel at all.
2. `liveProcessor.segmentResolved(groupId:)` was called **before** the write. That is the step that bakes
   `macTags` into staged output.

Together: a failed write plus a crash reloads the **old unresolved** state. Stage-for-later loses the
operator's decision outright; in live mode the artifact has already been produced from tags the recovered
state doesn't have, and the segment is re-prompted — recovered state inconsistent with output on disk.

**FIXED.** Both functions now stage the decision, write, and on failure restore `macTags` (nil restores
"never tagged") and `resolvedGroupIds`, set the status message and return `false`. `writeManifest` writes
`.atomic`, so a failed write leaves the previous manifest byte-intact — which is exactly why rolling memory
back restores agreement with disk rather than papering over a divergence. The card therefore stays up with
everything typed still in it (that lives in the view's own `@State`, not in `macTags`), and the operator can
retry. Live processing is notified through one new choke point, `notifySegmentResolved`, reached only after
the write succeeds. One shared string, `CaptureSession.tagDecisionNotDurableMessage`, drives both the
session status line and a new inline red row in `SegmentTagCard`, so the two can't drift.

Two smaller things fell out of it: the headless auto-skip loop (`headlessResolvePendingTags`) would have
spun forever on a card that now rolls its own resolve back, so it stops on a refusal (the finalize autopilot
re-enters it, so a transient failure is still retried); and `LiveCaptureTestDriver` now logs a refused
resolve instead of letting the E2E time out later with an unexplained "staged 0/N".

**Verified** (Tier-2, scratch only — `ARCHIVEPROC_TEST_BACKUP_ROOT` + synthetic pages; no corpus, no OCR,
no network, no GUI, $0): 18 new checks in `ManifestPersistenceTestDriver` covering refusal, roll-back, the
card staying up, the operator message, and a fresh `CaptureSession()` restore agreeing with memory after
*both* the refusal and the retry — plus the ordering, asserted by a notification hook that reads the real
`manifest.json` from inside the notification. Non-vacuous per half: restoring the old call order → 5 RED,
swallowing the write failure → 10 RED, both neuters reverted. 86/86 ALL PASS, plus `test-recovery.sh`
45/45, `test-network-session.sh` 7/7, `test-filerelay.sh` 10/10. Build clean, 0 new warnings.

**Not widened (deliberate).** `removePhoto`, `removePhotoIfSafe`, `clear` and `clearFiled` still discard
their `writeManifest` result. They trash photos, and restore skips any manifest entry whose file is absent,
so a lost write there degrades to a stale-but-harmless manifest rather than a decision the app already acted
on. If that ever needs closing it is a separate item, not a re-open of this one.

`Capture/CaptureSession.swift`, `Views/LiveCaptureView.swift`,
`Capture/{ManifestPersistenceTestDriver,LiveCaptureTestDriver}.swift`.

---

## ✅ FIXED (W23.m1): re-pairing left an upload owned by the OLD Mac, and the phone deleted its copy on that Mac's ack

**Found 2026-07-29** (owner-commissioned Codex full-suite review; premise re-confirmed by symbol on
2026-07-30 against `b31aa03` before a line was changed).

**The defect.** Android `CaptureViewModel` had no notion of *which* Mac owned a send:
1. `enqueueUpload` captures `val c = client` for the life of the coroutine (3 POST attempts).
2. `disconnect()` cleared `prefs` / `endpoint` / `client` but cancelled **no** `uploadJobs`, cancelled no
   `segmentJobs`, and invalidated **no** `inFlightUploads` entry.
3. So after re-pairing, `resumeUploads()` → `enqueueUpload(item)` hit `inFlightUploads.add(item.id)` →
   `false` (the id was still held by the dead send) and **returned immediately: the newly paired Mac was
   never sent the page**, while the orphaned coroutine kept uploading through its captured old client.
4. If that old Mac was still reachable and acknowledged, the handler ran unconditionally: `UPLOADED`,
   `sentCount += 1`, and `delay(650); removeConfirmed(item)` → **the phone's copy was deleted** although the
   Mac now paired had never received it. Not classified as data loss (the old Mac does hold a durable copy)
   but a silent destination mismatch that contradicts the Capture requirement that disconnected items
   re-upload to the **new** endpoint.
5. The same hole existed for the segment-completion signal: `trySendSegmentComplete` dropped a group from
   `endedSegments` on any `ok`, so an old-Mac ack meant the new Mac never heard about the document at all.

**The fix — endpoint identity is now generational.** New pure, JVM-testable layer in `CaptureModels.kt`:
- `PairingGeneration` — a monotonic token rotated by every pair **and** unpair (`retirePreviousPairing()`,
  called from `disconnect()`, `connect()`'s success branch and `connectCloud()`), which also cancels every
  outstanding upload/segment job. Cancelling is best-effort by nature (a blocking POST already on the wire
  runs to completion), which is exactly why the *generation check*, not the cancel, is what makes this safe. (accepted: fixed, W23.m1; the ownership design the fix is built on)
- `OutstandingSends<K>` — the in-flight guard, now generation-stamped. `claim` still refuses a second send
  for a key **even across a re-pair**, preserving W23.h4's invariant that only one coroutine ever holds a
  photo file (the delete path's cancel-and-join depends on it). `release` frees only the caller's own claim,
  so a retired send unwinding can never free the live endpoint's guard. (accepted: fixed, W23.m1; the ownership design the fix is built on)
- `sendAck(ok, tokenIsCurrent)` — the ownership rule in ONE place, shared by both kinds of send so they
  cannot drift. Staleness deliberately outranks success: an `ok` from a Mac we are no longer paired with is
  `REQUEUE_STALE`, never `CONFIRM` — because `CONFIRM` is what marks a page uploaded and therefore
  deletable. The upload handler bails out before `setState(UPLOADED)` (so a crash in that window can't
  persist a false confirmation either), and its `finally` returns the page to the queue via
  `markSendableAgain` (`PENDING`, resend marker cleared, heartbeat re-counted) for the endpoint paired now. (accepted: fixed, W23.m1; the ownership design the fix is built on)

**No behaviour change when nothing re-pairs:** with the generation constant, `claim`/`release` are exactly
the old `add`/`remove` and `sendAck` always yields the old CONFIRM/RETRY decision.

**Regression:** `CapturePairingGenerationTest`, 8 cases (scratch only — one JVM temp file; the tests cannot
see a corpus, a session, a Mac or the gallery), including a coroutine driver that runs the shipped objects
through the real misroute sequence (upload on the wire → re-pair → old Mac acks) and asserts the phone copy
survives, the page returns to `PENDING`, and the **new** Mac then receives it. Proven **non-vacuous** by
neutering: dropping the staleness arm of `sendAck` turns 4 of the 8 RED, the driver test among them.
Android suite **33/33** (was 25); `assembleDebug` + `testDebugUnitTest` BUILD SUCCESSFUL, **0 warnings**.
No device or emulator was needed or used.

**Two things deliberately left alone.** (a) The **iOS twin is PARKED** per §Project focus — verified still
present by symbol (`ArchiveCaptureiOS/.../Capture/CaptureViewModel.swift`: `disconnect()` nils
`endpoint`/`client` without touching the `inFlightUploads` set or any upload task), recorded here rather
than fixed. *Ported 2026-10-21 (`W40.i-fix-ios-pairing-generation`): iOS now stamps every send with a pairing
generation, the same rule.* (b) The status **heartbeat** (`sendStatusReport` → conflated `statusChannel`) can still deliver
one queued count to the Mac we just unpaired from; it is display-only on the Mac, carries no page bytes and
licenses no deletion, so it is outside this fix. **Inherent, not a bug:** re-pairing part-way through a
document leaves the already-confirmed pages on the old Mac and sends the rest to the new one — the phone's
guarantee is that no page is destroyed without the Mac that is *currently* paired confirming it, and the
old Mac's still-open group is closed by its own "Finish session" backstop.

---

## ✅ FIXED (W23.h5): a placeholder-only PDF counted as archived, and finalize then retired the source photo

**Found 2026-07-29** (owner-commissioned Codex full-suite review; premise re-confirmed verbatim by symbol
before fixing, then measured again on 2026-07-30 against `ee9cadf`).

**The defect.** When `PDFGenerator.makeImagePage` can't decode/embed a source image, `generate` inserts
`makePlaceholderImagePage(…)` and **returns normally**. That substitution is deliberate and stays — it keeps
the 2-page archival contract and `PDFTextExtractor`'s `pageCount >= 2` heuristic valid. The bug was that it
was **indistinguishable from success**: `generate` returned `Void`, so the only signal any caller had was
"did it throw / does the file exist". Live Capture's `writeSegmentFiles` checked exactly that
(`fm.fileExists(atPath: stagedPDF.path)`), so a scan-less PDF was recorded in `pdfURLs`, counted toward
`pagesComplete`, reached the destination, landed in `executePlans`' `filedGroupIds` — and `finalize` then
put the corresponding raw capture in the Trash via `session.clearFiled`. Net effect: an apparently filed
archival document containing **no image**, with the only copy of that image retired. Output-content
validity was never established anywhere in the chain.

**The fix** (per the owner's constraint: keep the placeholder, still count the file as filed, never retire
the source — the same "warn, don't withhold-filing" shape as W3.cap-r1's `tagsApplied`):
- `PDFGenerator.generate` now returns `ImagePageOutcome` (`.embedded` / `.placeholder`), `@discardableResult`
  so the five Process Files call sites are untouched (their `try?` swallowing is the separate item W23.m5). (accepted: fixed, W23.h5; how the placeholder guard is built)
- `writeSegmentFiles` records the affected **source URLs** on the new `StagedSegment.placeholderSources`.
  A `nil` outcome — `generate` threw yet still left a file on disk — is treated as placeholder: unknown
  resolves toward keeping the photo. (accepted: fixed, W23.h5; how the placeholder guard is built)
- `finalize` runs its deletion set through the new pure `LiveCaptureProcessor.sourcesSafeToRetire(...)`,
  which AND-s the existing filed gate with the new one. Withholding is **per page**: a sibling page that
  embedded fine is still retired, so one unreadable page doesn't strand a whole session's photos. (accepted: fixed, W23.h5; how the placeholder guard is built)
- Operator surface (it was silent before): new `SegmentStatus.Phase.succeededPlaceholderImage`
  ("Filed (scan MISSING)") → new amber `ItemState.succeededPlaceholderImage` with a row explanation and
  retry/rotate actions, plus a finalize-summary warning naming how many photos were kept and why. (accepted: fixed, W23.h5; how the placeholder guard is built)
- Backward compatible: `placeholderSources` is optional, so a legacy staging manifest behaves exactly as
  before. The rotation-review regeneration path replaces the whole `StagedSegment`, so the flag self-heals
  when a retry succeeds and re-arms if it fails. ⚠️ The *record* always self-healed there; the **row
  describing it did not** until `W3.cap-r3-fu6` (`61fc680`, 2026-08-04) sent both writers through one
  `labelStagedRecord`. Before that, a regeneration could leave a `.failed` label on a record that now files
  (the sheet then warning about it, inviting a retry that re-buys the OCR) or a success label on one that
  now holds nothing. (accepted: fixed, W23.h5; how the placeholder guard is built)

**Regression:** `LiveCaptureRecoveryTestDriver` Tests 9–11 via `scripts/test-recovery.sh` ($0, no OCR,
no network, no GUI, synthetic temp files) — detection, the pure retirement gate, and the wiring between
them end-to-end. **45/45 ALL PASS.** Both halves were proven **non-vacuous** by neutering them in turn:
disabling the gate turns 5 cases RED, disabling the detection turns 2 RED (the no-placeholder / unfiled /
legacy regression cases correctly stay GREEN in both runs). `test-merge-safety.sh` and
`test-output-file-safety.sh` also re-run clean.

---

## ✅ FIXED (W23.h4): Android deleted an un-uploaded capture with no confirmation and no upload-job cancel

**Found 2026-07-29** (owner-commissioned Codex full-suite review; premise re-confirmed by symbol before
fixing). The Android twin of the iOS bug closed on 2026-07-09 (further down this file) — the iOS fix was
never ported, so `ArchiveCapture` still had no guard at all. `CaptureViewModel.deleteItem(id)` ran
`runCatching { items[i].file.delete() }; items.removeAt(i)` unconditionally, on the third tap of the
thumbnail select → arm → delete gesture. Two independent losses:
1. **No confirmation.** A `PENDING`/`UPLOADING`/`FAILED` page exists ONLY on the phone, and an archival
   photo can't be re-taken — one mistimed tap destroyed it silently.
2. **No upload-job cancel.** The delete never touched `uploadJobs`. The upload coroutine opens the file
   itself (`item.file.readBytes()` inside its own `withContext(Dispatchers.IO)`), so a delete that won that
   race left `readBytes()` returning null → `ok=false` → **no Mac copy could ever exist**, and the `FAILED`
   state write landed on an item already removed from the model, so nothing surfaced the loss.

**Fixed** in three parts, with the policy pulled into pure `CaptureModels.kt` seams so it is provable on the
JVM with no device:
- **Confirm.** `requiresDeleteConfirmation(item)` — true unless the Mac has confirmed the bytes AND no
  metadata resend is outstanding. Deliberately the SAME predicate `pendingReportCount` uses (it now
  delegates to it), so "the Mac still needs this" and "losing this loses it forever" cannot drift apart.
  An already-uploaded page still deletes on the third tap; anything else opens an `AlertDialog`. (accepted: fixed, W23.h4; how the delete guard is built)
- **Cancel-and-join.** `retireCapture(uploadJob, file, retire)` `cancelAndJoin`s the item's upload BEFORE
  the bytes go away, so the upload either completed or unwound while the file was still readable. The
  `uploadJobs[id]` read and the `cancel()` happen in one main-thread turn (`viewModelScope` is
  `Main.immediate`), so nothing can enqueue a replacement job into the gap. (accepted: fixed, W23.h4; how the delete guard is built)
- **Recoverable retire.** The dialog's primary action is "Save to gallery & delete": the photo is copied to
  Pictures/Archive Capture via the existing `PhoneBackup`, and the local file is removed ONLY once that copy
  is confirmed written. A failed copy returns `KEPT_RETIRE_FAILED`, **keeps the photo**, and re-queues it
  (its upload had been cancelled). "Delete permanently" remains available for a genuinely bad shot. (accepted: fixed, W23.h4; how the delete guard is built)

Regression coverage: `CaptureDeletePolicyTest` (8 JVM cases, scratch temp files only). The cancel-and-join
case is proven non-vacuous — swapping `cancelAndJoin()` for a bare `cancel()` turns it RED. Full Android
unit suite 25/25; `assembleDebug` + `testDebugUnitTest` clean, 0 warnings.
(`capture/{CaptureModels,CaptureViewModel}.kt`, `ui/CaptureScreen.kt`.)

**2026-12-07 follow-up.** Android now blocks new uploads and confirmed-upload cleanup while a photo is
being retired. If the gallery copy fails, the photo stays on the phone and any outstanding send can resume
with its current metadata. (accepted: fixed by `W50.rc2-comp-s211-verify`, [S-211](../verification/SUSPECTS.md#s-211--android-delete-does-not-block-concurrent-uploads-or-confirmed-upload-removal-while-retiring-a-photo))

**Not covered here:** W23.m1 (re-pairing leaves an upload owned by the OLD Mac) is a separate finding on the
same file and stays open.

---

## ✅ FIXED (W23.h1): launch-time `pruneEmptySessions` hard-deleted the relay dir + any unrecognized content under the visible backup root

**Found 2026-07-29** (owner-commissioned Codex full-suite review; re-verified against `62a10d1` — worse than
reported). `CaptureSession.pruneEmptySessions(under:)`, called unconditionally from `init()` **before**
recovery, treated **every** child directory of `~/Pictures/Archive Processor Live Capture/` as a spent
session and `try? fm.removeItem(at: folder)`-**recursively hard-deleted** any that lacked a top-level `.jpg`
or a `_processed/{pdf,jpg,jpeg,json}` output. Three concrete data-loss paths:
1. **The relay object store is a direct child of the pruned root** (`_relay/<token>/…`, `relayDir(token:)`),
   with no top-level `.jpg` and no `_processed` → it read as "empty" and **every pending relay object was
   hard-deleted on the next launch** — exactly the crash-recovery case the Drive/USB relay exists to survive.
2. **HEIC-/`.jpeg`-only sessions** were deleted (the top-level check accepted only `jpg`, though `_processed`
   accepted `jpeg`), losing recoverable source photos.
3. It **bypassed the Recovery Core Directive's `trashOrRemove`** (Finder → Put Back), so a wrong call was
   unrecoverable.

**Fixed** — prune is now conservative *by construction* (deletes strictly less, never more):
`isReclaimableEmptySession(_:relayBases:fm:)` reclaims a folder only when it is (a) POSITIVELY a session (the
launch-created ISO-8601 session-id name shape, `isSessionIdName`), (b) NOT the relay store (default `_relay`
or a `LIVECAPTURE_RELAYDIR`/`liveRelayDir` override), (c) free of any recoverable capture data (no top-level
source image in {jpg,jpeg,png,tif,tiff,heic,heif}, no `_processed/` output), and (d) free of any
**unrecognized** content (any file that isn't spent session metadata → the folder is KEPT). Every reclaim now
routes through `trashOrRemove` (the Trash, never `removeItem`). Regression coverage:
`LiveCaptureRecoveryTestDriver` Test 8 (`scripts/test-recovery.sh`, $0/no-OCR/no-GUI) asserts the relay dir +
its pending object, HEIC-/`.jpeg`-/`.jpg`-only sessions, `_processed`-output sessions, unknown-content
folders and non-session (operator) folders all survive, while a spent manifest-only session and a
genuinely-empty session are reclaimed **to the Trash**.

---

## ✅ FIXED (W22.mixed-batch): a mixed drop containing a multi-page PDF discarded every non-PDF file

**Found the hard way 2026-07-29** — the owner dropped two `.jpg` files alongside one 3-page PDF. The PDF
processed correctly; **both images produced no output at all** and the UI reported **"No OCR text"**, which
blames the model for something it never saw.

**Historical root cause (confirmed by code trace, a headless repro, and the app's own `processingHistory`).** The
multi-page re-OCR route was chosen **per RUN, not per file**:
`OCRProcessor+Pipeline.swift:1607` — `let autoReOCR = !preOCRedInput && files.contains(where:
PDFToImageConverter.isMultiPagePDF)` — and line 1634 then passes the **unfiltered** `files` array to
`performMultiPagePDFReOCR`. So ONE multi-page PDF anywhere in a drop sends every sibling into a PDF-only
transform. There, `PDFToImageConverter.renderAllPages` opens with `PDFDocument(url:)`, which is nil for a
JPEG, and the guard at `OCRProcessor+OCR.swift:250` marks the job `.failed` and `continue`s — **before** any
output is written. Evidence it was the route and nothing about the files: the same grayscale, em-dash-named
JPEG succeeded **alone** in the same output folder with the same backend; the failing run is recorded as
`modeLabel:"Re-OCR PDF", fileCount:3, succeeded:1, failed:2`; and the 13:25 output carries **no** tag xattr
(the re-OCR route skips tagging) while the later single-file outputs do. Ruled out: grayscale, the em dash,
image decode, write permissions, `PDFError.writeFailed`, and the `claude` CLI (it read the grayscale file
perfectly). Mixed drops are reachable and unwarned — `Views/OCRView.swift:948-951` accepts PDFs and images
into one `droppedFiles` array, and `droppedHasMultiPagePDF` only greys out the tagging controls.

**The design intended this but its safety net never worked.** `Pipeline.swift:1604-1606` says "a non-PDF
sibling in the same run fails render loudly." It did not: the guard left `jobs[index].result` nil, and
`OCRView+FileRowView.swift:99` mapped `.failed` + nil `errorMessage` to `.ocrEmpty` — literally **"No OCR
text"**. The true reason existed only as a `statusMessage` overwritten by the next iteration, plus an
`os_log` that returns nothing via `log show`. The `.txt` batch log would have said so, but `writeLogFile`
is **opt-in and defaults to OFF** (`DefaultsKeys.writeLogFile`).

**Earlier fix — the silence.** A skipped sibling acquired a precise reason
(`errorCode: "not_a_pdf_in_reocr_run"`) naming the multi-page-PDF routing and telling the operator to re-run
images separately; the two PDF-write failure sites likewise set `"pdf_write_failed"` instead of nothing; the
row label now uses the pre-existing-but-unused `FailureKind.noOutput` ("No output produced") so `.ocrEmpty`
means only what it says; and the always-visible completion line appends an explicit ⚠️ count of non-PDF files
not processed. Pinned by 9 checks in `MultiPageReOCRTestDriver` §4 — **proven non-vacuous** (disabling the
fix fails exactly the three reason-related checks and no others).

**W22.mixed-batch closes the routing defect.** `startProcessing` now sends only multi-page PDFs to the
re-OCR transform, then sends the other inputs through the standard path in the same run. The PDF transform
uses each source's original job index; the standard path's positional jobs are restored to the original
order before completion. The owner chose an active tagging picker labeled "images only": image outputs
may receive Finder tags, while the rebuilt multi-page PDFs remain untagged. A synthetic mixed run verified
the image and PDF page counts and that exact tag asymmetry; the key-free re-OCR driver verified original
job-index mapping and unchanged source files. The direct-call non-PDF failure reason remains as a guard
against a future routing regression.

---

## CLOSED (owner decision 2026-07-18): one recoverable filesystem-transaction service + operator recovery UI

**Do NOT build the shared engine or the Recovery screen. Do NOT re-promote this.**

### ⚠️ The original text below is FICTION in one important respect — read this first
It is written in the **past tense about machinery that was never built.** It claims Live Capture finalization
"freezes exact content hashes" and commits a "receipt." Verified 2026-07-18: **`grep -rn "sha256|SHA256|CryptoKit"`
across `ArchiveProcessor/macOS/Sources/ArchiveProcessor/Capture/` returns ZERO hits**, and there is **no receipt
anywhere in the finalize path.** Anyone reading the original paragraph would believe Live Capture hashes content
and writes receipts. It does not. The paragraph is retained below only as the historical proposal.

### Why it is closed
1. **The guarantees it wants already exist by other means.** The finalize deletion gate keys off
   `outcome.filedGroupIds` — an **on-disk fact**, not a promise (`LiveCaptureProcessor.swift:983-986`, with the
   Recovery Core Directive comment directly above it); every deletion is a Trash move (`trashOrRemove`); staging
   is co-located in the **visible** backup folder; `OutputFileSafety.relocateArtifactSet` already **is** a real
   copy-verify-install-then-delete transaction; and `PendingBatch` v1 already **is** a versioned, SHA-256
   fingerprinted, fail-closed journal.
2. **Its stated blocker shipped.** "the still-unfixed ArchiveCore metadata-read contract" is satisfied —
   `ArchiveCore/Tags/TagReading.swift` provides the tri-state `TagReadResult` (confirmed-empty vs unreadable),
   and `readTags` throws rather than coercing a read failure to `[]`.
3. **Consolidation would raise risk, not lower it.** Replacing three understood, separately-regression-tested
   mechanisms with one unproven abstraction — in the subsystem that already caused a real data-loss incident
   (2026-07-07) — buys no additional guarantee. The verification plan below even concedes it needs contract tests
   proving each path's *existing* guarantees survive: the same guarantees, differently spelled.
4. **Finder is already the recovery surface**, via the Backup Folder button (`LiveCaptureView.swift:139-148`), and
   it works in the one case a bundled screen cannot — when the app won't launch. **`Abandon` would add a
   destructive affordance to a subsystem whose entire design is that no destructive affordance exists.**
5. **A queued ten-line fix closes the actual hole.** `W3.cap-r6` — `finalize()`'s `allFiled` branch trashes the
   whole `stagingDir` after the `executePlans` await, so a straggler finalizing *during* that await loses its
   output. That is the one genuine recoverability gap this entry gestures at.

### What WAS promoted instead (see `SUITE_TODO.md` §"Known-issues work — Wave 17")
- **`W17.stg1`** — version + fingerprint + fail-closed the staging manifest. `StagingManifest`
  (`LiveCaptureProcessor.swift:709-719`) is the only one of the three durable-state records that is unversioned
  and unverified, and `loadStagingManifest` (:190-242) **fails silent-open**: both decodes fail, `restored` stays
  empty, and the operator sees an empty Processing pane while `_processed/` holds orphaned output. Corrupt
  manifests get renamed + bannered, never auto-deleted. (accepted: closed by owner decision 2026-07-18; the record of what was promoted instead, shipped in Wave 17)
- **`W17.det1`** — stranded-session **detection logic only**, no UI. (accepted: closed by owner decision 2026-07-18; the record of what was promoted instead, shipped in Wave 17)
- **Tag-write failures folded into `W3.cap-r1`** — ✅ **SHIPPED 2026-07-31** (see the FIXED entry at the top of this
  file). A real finding this entry did NOT contain: all three live-path tag writes were
  `_ = try? MacOSTagger.applyTags(...)`, so a file could be trashed-at-source while its output carried **no tags at
  all** and was invisible to Reader triage. Fixed as specified — record the failure, warn in the finalize summary,
  still counts as filed — in the same commit as r1's colour-overload fix, as required. (accepted: closed by owner decision 2026-07-18; the record of what was promoted instead, shipped in Wave 17)

**Original proposal (historical — see the fiction warning above):**

Live Capture finalization now has a purpose-built durable transaction: it freezes exact content hashes and
destinations, records exact source-photo identities, admits only complete/hashable groups, pauses capture,
and commits destination → capture manifest → receipt → staging manifest before retiring recovery state.
Other Processor paths still implement their own multi-artifact ordering, and Live Capture's journal remains
an internal file with automatic retry/fail-closed messages rather than an operator-visible recovery tool.
The content hash also proves file bytes, not Finder tag/label metadata; proving those correctly depends on
the trustworthy tri-state tag reader tracked in the ArchiveCore review.

Build one reusable `RecoverableArtifactTransaction` component rather than growing more path-specific
journals. Give it explicit persisted states (`planned → destinationsVerified → sourceManifestCommitted →
stagingRetired`), versioned migrations, exact artifact/source identities, required metadata fingerprints,
atomic destination-side temporary copies, directory durability where supported, and bounded background
verification. Integrate Process Files organization/merge, paid-batch materialization, and Live Capture only
after contract tests prove the shared primitive preserves each path's current recovery guarantees.

Add a Recovery screen that lists interrupted transactions with human-readable source/destination paths and
offers Validate, Retry, Reveal, Export report, and a deliberately guarded Abandon action. Abandon must never
overwrite or delete an unverified destination, must retain irreplaceable raw sources, and must explain which
derived staging files will remain or move to Trash. An invalid/tampered journal should remain inspectable;
it must not silently block capture forever or be auto-deleted.

Verification plan:

1. Crash/fault-inject before and after every state transition, file copy, hash/metadata read, manifest save,
   receipt save, and container retirement; prove replay is idempotent and numbering never changes.
2. Exercise partial multi-group success, missing requested PDF/JPG/JSON, destination races, external-volume
   disconnect/reconnect, legacy staging roots, source replacement, late stragglers, and terminal receipts.
   Preflight directory-sync/metadata capabilities before accepting a plan; classify unsupported SMB,
   cloud-backed, and removable volumes explicitly so a durable journal cannot become permanently
   unreplayable merely because that filesystem does not implement APFS-style directory `fsync`.
3. Verify content plus required Finder tags/color label on APFS and on volumes that cannot preserve them;
   unsupported metadata must be an explicit policy/result, never silently treated as verified.
4. Stress thousands of large artifacts while proving hashing/copying never blocks the main actor and intake
   stays quiescent only for the owning transaction.
5. Test every Recovery-screen action against corrupt, unknown-version, partially committed, and already-
   completed journals; require an exportable audit report before any manual abandon.
6. Migrate one workflow at a time and run its old regression suite plus cross-workflow concurrency tests
   before deleting that workflow's specialized journal.

Deferred because the reviewed Live Capture bug needs a narrow, auditable checkpoint now, while a shared
transaction engine and recovery UI would span all Processor pipelines and the still-unfixed ArchiveCore
metadata-read contract. Review the state model and Abandon semantics with the owner before implementation.

---

## CLOSED (owner decision 2026-07-18): immutable, versioned Live Capture inputs from receipt through cleanup

**Do NOT build the generation-record model, the companion-persisted photo UUID wire migration, or the conflict/
reconciliation UI. Do NOT re-promote this.**

### ⚠️ The original text below is FICTION in one important respect — read this first
Like its sibling entry above, it is written in the **past tense about work that was never done.** It claims "the
narrow safety fix preserves a changed re-upload instead of overwriting an existing `(groupId, seq)` path" and that
"staged generations carry a content proof captured before OCR and rechecked through output generation/
finalization." Verified 2026-07-18: **`CaptureSession.ingest` still does `try? FileManager.default.removeItem(at: finalURL)`
followed by `moveItem` (`CaptureSession.swift:505-507`)** — it overwrites — and **there is no content hash
anywhere in `Capture/`** (zero `sha256`/`CryptoKit` hits). Neither the non-overwriting fix nor the content proof
exists. Retained below only as the historical proposal.

### Why it is closed
1. **The central hazard is unreachable from our own companions.** It requires two **byte-distinct** uploads
   claiming one `(groupId, seq)`. But `groupId` is a fresh random `"g" + UUID().prefix(8)` minted per segment
   (`CaptureViewModel.swift:97`), `seq` is a durably-persisted monotonic counter, an ordinary retry re-POSTs the
   **same immutable file**, and a reclassify mints a **new** groupId. **No such collision has ever been recorded
   in this project** — so the conflict/reconciliation UI is speculative, and it is the most expensive part of the
   proposal (it needs owner design input precisely because an adoption mistake binds results to the wrong photo).
2. **A cheaper fix delivered the stable-identity pillar — and has now SHIPPED.** `W3.cap-r2` (`96f223b`,
   2026-08-02) re-keyed `pageTasks` + `startedPages` (was `startedPhotoIds`) on a `PageKey(groupId, seq)`
   — `startedPages` itself was retired by `W3.cap-r3-fu1` (`1a84d1c`), which made `pageTasks` the sole
   started-once record once the duplicate was shown to go stale on three paths —
   instead of the ephemeral `CapturedPhoto.id` (`CaptureModels.swift:23`), which `ingest` re-mints on the
   replace path. That closed the real, **money-costing** bug — a phone auto-retry after a dropped ack
   bypassed the dedup guard and triggered a **duplicate paid OCR call** — with **no** persisted generation
   record, **no** manifest migration, and **no** three-app protocol review.
3. **The wire-contract cost is disproportionate.** Companion-persisted photo UUIDs would change the capture
   protocol across macOS + iOS + Android and all four transports (LAN, USB, file relay, Drive), requiring the
   emulator E2E gate and a physical iPhone to verify — for a failure mode that cannot currently occur (#1).
4. **The Recovery Core Directive already bounds the blast radius:** deletion keys off outputs confirmed on disk
   (`filedGroupIds`), all deletions go to the Trash, and both raw sources and processed output persist in the
   visible backup folder until finalize confirms the destination.

### What WAS promoted instead (see `SUITE_TODO.md` §"Known-issues work — Wave 17")
Nothing from this entry directly. Its legitimate residue is covered by **`W3.cap-r2`** (stable `(groupId, seq)`
keying — **shipped 2026-08-02 `96f223b`**) and **`W17.stg1`** (versioning + integrity + fail-closed on the
staging manifest, still open). The
per-source **content hash** was considered and **deliberately dropped** by owner decision: it is defensible as
*corruption detection* (truncated write, partial Drive download, an externally edited JPEG) but it is **not**
same-key collision defense, and the collision it was meant to defend cannot occur (#1). Revisit only if a
byte-distinct same-key upload is ever actually observed.

**Original proposal (historical — see the fiction warning above):**

The narrow safety fix preserves a changed re-upload instead of overwriting an existing `(groupId, seq)`
path, and current staged generations carry a content proof captured before OCR and rechecked through output
generation/finalization. The underlying model still treats a mutable filename as the capture's primary
identity, however. Deferred/replacement generations share a logical phone key, crash recovery reconstructs
them from filenames plus manifest entries, and there is no operator-facing conflict queue explaining why
two byte-distinct uploads claimed the same key.

Replace mutable raw paths with immutable capture-generation records. Give every receipt a stable generation
UUID, sender key `(device/session/group/seq)`, content hash, durable storage URL, byte count, received time,
and explicit relationship (`original`, `exact retry`, `supersedes`, or `conflict`). Store raw bytes under a
content-addressed or generation-addressed filename that is never overwritten. OCR, page work, staged-output
manifests, rotation regeneration, and finalization journals must reference that generation ID plus hash—not
re-read identity from the sender-key path at Finish.

Add a conflict/reconciliation UI for byte-distinct uploads that reuse a sender key. It should show both
generations, allow Reveal/compare, and offer Keep both, Treat newest as replacement, or discard-to-Trash
only with an explicit choice. Companion clients should eventually generate and persist their own immutable
photo UUID so ordinary retries never rely solely on `(group, seq)`; roll this out compatibly across macOS,
iOS, Android, LAN, USB, and Drive relay transports.

Verification plan:

1. Exercise `A receipt → OCR(A) → same-key B`, replacement during OCR/tagging/PDF generation, and a crash at
   every boundary; prove no artifact can bind A's OCR/tags to B's image or authorize deleting B.
2. Retry identical bytes before/after restart over every transport and prove exactly one generation/receipt;
   send different bytes under the same key and prove both remain durable without blocking Finish drain.
3. Commit A while B is deferred and another group is omitted/failed; prove A clears once, B immediately
   re-arms as new work, and stale completion/tag state cannot suppress its card or finalization.
4. Corrupt or remove generation metadata while leaving raw bytes; fail closed, surface recovery UI, and
   never infer destructive authority from a filename alone.
5. Migrate legacy manifests conservatively: hash/import each existing raw file as a new immutable generation,
   keep ambiguous duplicates, and require review before any legacy staged output may clear a source.
6. Stress thousands of large captures while source hashing/version checks stay off the main actor and prove
   storage deduplication cannot merge metadata or delete a generation still referenced by a transaction.

Deferred because this changes the capture protocol and persistence model across three apps and all receiver
transports. Review the generation identity, supersession semantics, and conflict UI with the owner before
changing the wire contract; retain the narrow fail-closed implementation until that migration is proven.

---

## PROMOTED → Wave 15: lossless Finder-tag undo must preserve duplicate occurrences [MEDIUM — shared contract]

**No longer deferred (owner review 2026-07-18).** Promoted to `SUITE_TODO.md` §"Known-issues work — Wave 15"
as **W15.tu0–tu4**, bundled with the ArchiveNotes W8-S2 concurrent-write race (same `CoordinatedTagWriter`
choke-point). The three questions this entry left open are now **decided**: restore semantics =
**occurrence-only** (correct token *count*; order is not guaranteed, since macOS reorders on write and the
SPEC already compares as a multiset); a concurrent unrelated edit between edit and undo must still **survive**
(keep today's Safety-Protocol §9 reconcile-against-fresh-read behavior); and undo stays **in-memory** — no
persisted/versioned undo records, so `TagDelta` needs no `Codable` (the §12 audit ledger remains unbuilt and
is a separate future item). **Also verified during that review:** macOS *does* persist duplicate tag strings
(scratch probe round-tripped `["A","A","B"]` through both `setResourceValue(.tagNamesKey)` and raw `setxattr`),
so this is real, not theoretical; forward writes and color-label undo are **already** lossless — only the
inverse/undo drops occurrences, and closing it needs both a multiplicity-aware inverse **and** a
multiplicity-aware apply (the apply path today refuses to re-add an already-present token). Original analysis
below.

Finder metadata can contain duplicate tag strings, but ArchiveCore's current inverse calculation uses
`Set` subtraction and `TagDelta` intentionally applies ordinary edits with set-like semantics. Replacing
one subtraction expression would therefore not make undo lossless: `['A', 'A'] → ['A']` still cannot be
represented by the existing inverse type. Normalizing duplicates away would silently mutate raw Finder
metadata and conflicts with the suite's lossless-write goal.

Introduce a separate exact-occurrence undo delta (ordered multiplicity plus color-label state) while keeping
ordinary user edits set-like. Route both through one bounded reconcile/verification layer, migrate undo
consumers only after ArchiveNotes' concurrent shared-Core work is clear, and version any persisted undo
records. Review with the owner before choosing between exact order restoration and occurrence-only
restoration if unrelated concurrent tag edits occurred.

Verification plan:

1. Cover duplicate additions/removals, exact inverse round trips, tag order, and color-label restoration.
2. Inject unrelated concurrent tag additions between edit and undo; prove they survive reconciliation.
3. Fault after each metadata write/read and require either a verified result or structured partial state.
4. Exercise Processor, Reader, and Notes callers against the same fixtures before changing the public
   `TagDelta` contract or deleting compatibility adapters.

Deferred because this is a real shared-contract revision, not a safe local bug patch, and ArchiveNotes is
currently being changed by another autonomous run.

---

## RESOLVED (2026-08-01) → Wave 16: replace process-global processing settings with per-run dependencies [was MEDIUM-LOW]

✅ **FIXED — W16.cfg1…cfg6 all shipped; the six `nonisolated(unsafe)` statics no longer exist.**
`OCRProcessor`'s `rotationModeForRun`, `standardImageMB`, `ocrWorkerCount`, `pdfImageMB`, `textColumns` and
`exportedImageMB`, and the `loadStandardImageMB()` that loaded them, were deleted by **W16.cfg6** (2026-08-01).
Every run/resume/retry/review/tag/export/merge consumer takes its values from an injected
`SessionProcessingConfig`; `targetDimensionScale` and `performOCRCall` now take their run values as **required**
parameters, so completeness is compiler-enforced rather than review-enforced. Where an optional config remains,
the terminal fallback is `SessionProcessingConfig.runSizing()` / `defaultRotationMode()` — pure, lazily
evaluated, Keychain-free UserDefaults reads that can return a *current* value but never a *stale* one.

**The residual risk this entry stayed open for is now unrepresentable, not merely unlikely:** no test driver can
leave a run-config global mutated, because there is no such global to mutate. The text below about drivers
poking `rotationModeForRun`/`standardImageMB`/`pdfImageMB`/`textColumns` describes the pre-cfg6 code and is kept
only as the historical rationale. **`MacOSTagger.stampUnread` — a *different* global, and the last one — is gone
too, deleted 2026-08-01 by W16.cfg6-fu** along with the `OCRProcessor.taggingMode` `didSet` that armed it. It had
already been lock-backed (`5b58da8`) and unread by production since W16.cfg4 made `stampUnread:` a required
per-call parameter at all 13 sites; what remained was three test drivers poking it, and they now assert the
injected per-call value instead. The concurrent-runs + Thread-Sanitizer stress driver from the verification plan
stays deferred (needs live keys or an owner-approved stub OCR backend).

**One gap the "single run config" framing hid, closed 2026-08-01 by W16.cfg6-fu2:** `fromDefaults()` — the
builder **Live Capture** snapshots — clamped `pdfImageMB`/`exportedImageMB` with looser inline closures than
`runSizing()`, so an out-of-range setting reached a live capture unclamped (21 MB stayed 21; `+.infinity`
passed straight through, since `inf > 0`) while Process Files clamped the same number. All five sizing values
now come from `runSizing()` on every defaults read. Scope that honestly: it is **one clamp per defaults read**,
not one clamp in the app.

**The writer side closed 2026-08-01 by W16.cfg6-fu3.** `SessionProcessingConfig.Bounds` is now the single
declaration of the three ranges (0.5…20 MB, 1…12 workers, 1…4 columns), read by the clamp helpers, the
Settings steppers, `PDFGenerator`, `schedulingWorkerCount` and the fail-closed resume validator alike; and
`normalizeSizingDefaults(_:)` writes the five defaults back as exactly what `runSizing()` resolves, on every
Settings change and after a profile is applied. So a sizing setting can no longer be *stored or displayed*
out of range — the unbounded text field, the raw cost quote, the low-only ETA clamp and the unvalidated
processing profile are all bounded. Two residues, both deliberate: the MB fields render to one decimal, so a
stored 19.96 still displays as `20` (under 0.05 MB, left alone); and the columns `Picker` offers 1/2/3 while
`Bounds` admits 4, so the validator stays slightly *looser* than what the UI can produce (harmless —
`PDFGenerator` renders 4 fine, and looser is the safe direction for a resume validator).

*Historical record below.* Promoted to `SUITE_TODO.md` §"Known-issues
work — Wave 16" as **W16.cfg1–cfg6**. **Owner decision: extend `SessionProcessingConfig` to be the single run
config** (it already carries 5 of the 6 values; `ocrWorkerCount` is the only gap) and have
`PendingRunRuntimeConfig` wrap it — **do NOT introduce a third type.** This is a consolidation job, not the
greenfield build the original text implies.

**W16.cfg1 DONE 2026-07-29:** `SessionProcessingConfig` is explicitly `Sendable` and now captures
`ocrWorkerCount` in `fromDefaults()` with the existing 1…12 clamp/fallback of 4. A separate, then-unused
`fromProcessFilesRunStart()` builder captures the complete existing normalization (worker
count, all three finite 0.5…20 image sizes, and 1…4 text columns) for W16.cfg2/3 without changing Live Capture
behavior in this checkpoint. Scratch-only volatile-defaults coverage pins the returned configs' worker
wiring/bounds and complete Process Files normalization.

**W16.cfg2 DONE 2026-07-29 (this commit):** fresh Process Files runs now capture that normalized config once
and thread it through OCR sizing/scheduling, batch result materialization, every automatic/interactive retry,
and PDF generation. The instance retains the same snapshot for post-run per-item retries; an adversarial review
caught and closed the initial gap there. Non-batch manifests record the exact config values that were actually
used. Resume continues through explicit nil/static fallbacks until cfg5, preserving schema and legacy behavior.
Scratch config/manifest, multi-page PDF, and batch/non-batch resume regressions passed with a clean Debug build.

**W16.cfg3 DONE 2026-07-29 (this commit):** the same snapshot now reaches every late review/output consumer:
rotation and manual PDF regeneration, review-driven reclassification tag writes, automatic/manual tagging,
Quality layering, sized-original export, and merged-PDF tag transfer. Fresh and pre-OCRed paths inject it
explicitly; retained post-run UI actions resolve the active snapshot; resume keeps the old nil fallback until
cfg5. The Process Files snapshot takes its exact tagging/merge/export policy from the configured controller, preserving
headless `.none`/`.copySource` behavior and every explicit non-stamping copy-source write. Debug build plus
scratch manifest/config, merge-safety, and batch/non-batch resume regressions passed; Tier-2 adversarial review
found and closed the remaining live decision gates, then approved. The remaining work is cfg5 (construct/store
config on resume) and cfg6 (delete the fallback statics).

**W16.cfg5 DONE 2026-07-29 (this commit):** every modern or legacy resume now constructs, stores, and threads a
non-nil `SessionProcessingConfig`; the six resume-time global assignments and the fresh-run static fan-out are
gone. Modern runs replay the validated persisted snapshot. Legacy run/batch records retain current-default
fallback behavior, including the exact 1%…100% image-scale clamp, while persisted identity/output policy wins
where available. Fresh OCR, retry, paid-batch materialization, pre-OCRed resume, and standalone Tools diagnostics
all receive rotation/size explicitly. The manifest schema and validator did not change. Debug build and all
targeted scratch regressions passed; adversarial review caught and closed the remaining call-path/default-edge
gaps. Only cfg6 remains: remove the now-production-unused fallback statics and compatibility parameters/drivers.

**Two claims below are STALE — corrected here so they aren't re-derived:**
- *"`MacOSTagger` retains a global fallback for older call sites"* — **there is no global.** It stopped being
  `nonisolated(unsafe)` at `5b58da8` (`OSAllocatedUnfairLock`-backed), stopped being *read* at W16.cfg4 (which
  made `stampUnread:` a required parameter at all 13 sites, so no site takes an implicit default), and was
  deleted outright by **W16.cfg6-fu** on 2026-08-01. `MacOSTagger` now holds no state. (accepted: a corrected stale claim, kept as the record of what is already shipped)
- *"let persisted recovery records own a versioned copy"* — **already shipped.** `PendingRunRuntimeConfig`
  (now `PendingRunSnapshot`, holding the run's whole `ResolvedRunConfig` since W49.proc-settings-config-unify;
  `OCRProcessor.swift:403` at the time) is schema-versioned, manifest-attached, structurally validated independent of the
  fingerprint (`+Pipeline.swift:204-233`), and round-trip tested (`BatchResumeTestDriver.swift:304-426`). (accepted: a corrected stale claim, kept as the record of what is already shipped)

**Why it is not HIGH:** the headline scenario — a Process Files run mutating an in-flight Live Capture's
settings — is **already impossible**; Live Capture is fully injected and reads/writes zero globals. The count of
six `nonisolated(unsafe)` statics IS still accurate (`OCRProcessor.swift:70/73/76/79/82/85`). The residual risk
that justifies the work: the env-gated headless **test drivers mutate these globals directly**, so a driver run
(or a crash that skips its `defer` restore) alongside real work yields wrong image size, wrong column count, or a
missing/extra `Unread` tag — non-zero because the daemon runs smoke tests unattended. It becomes genuinely HIGH
only if background processing, a second processor instance, or a share extension is ever added.

⚠️ **Hazard recorded for W16.cfg4:** several **copy-source** `applyTags` sites are correct today only because the
global happens to be `false`. A mechanical "pass the run's `taggingMode`" edit would silently start stamping
`Unread` on copy-source output — a SPEC-visible tag regression on irreplaceable files. Audit each site
individually. Original analysis below.

## Original text: replace process-global processing settings with immutable per-run dependencies

The immediate Live Capture overlap bug is fixed: Live Capture now carries its locked rotation, image-size,
and unread-tag policy through the OCR and file-writing calls instead of reading or mutating Process Files'
globals. Process Files itself still stores six run settings in `nonisolated(unsafe)` static variables, and
`MacOSTagger` retains a global fallback for older call sites. Its current single-run UI gate makes ordinary
Process Files use safe, but the representation remains fragile for future background work, tests, app
extensions, or a second entry point.

Replace the remaining globals with one immutable, `Sendable` `ProcessingRunConfig` created at every run
boundary. Pass it through OCR scheduling, retries, review/regeneration, PDF/image generation, tagging,
batch resume, and Live Capture. Let persisted recovery records own a versioned copy of the same type rather
than translating between manifest fields and mutable globals. Remove `nonisolated(unsafe)` configuration
entirely; keep only genuinely process-wide synchronized services (for example rate-limit accounting).

Verification plan:

1. Run Process Files and Live Capture concurrently with opposite rotation, image-size, worker-count,
   PDF/export-size, column, and unread-tag settings; prove each output matches only its own snapshot.
2. Suspend both modes at OCR, retry, tagging review, rotation review, and PDF regeneration boundaries,
   mutate Settings, then prove neither run changes behavior.
3. Crash and resume standard, batch, pre-OCRed, re-OCR, and Live Capture runs; compare the restored config
   byte-for-byte with the original and verify legacy recovery manifests still decode safely.
4. Add Thread Sanitizer/stress coverage that interleaves two programmatic processors and Live Capture,
   with no data races and no cross-run output/tag contamination.
5. Delete the static fallback fields and make compile-time configuration injection mandatory at every
   processing call site.

Deferred because completing it touches the whole Processor pipeline and recovery schema. The narrow fix
removes the actual cross-mode corruption path without forcing a high-risk pipeline rewrite into this bug
checkpoint.

---

## ✅ FIXED (2026-07-17): Process Files could change an in-flight Live Capture run's settings [HIGH]

**FIXED:** Live Capture no longer writes or reads Process Files' mutable rotation, standard-image-size, or
unread-tag globals. Its locked `SessionProcessingConfig` now carries those values explicitly into every
detached OCR task and staged/rotation-regenerated output write; the unread policy is also persisted with
retained staging state for crash recovery. Process Files can therefore start or resume while a capture
session is open without changing that session's rotation detection, request image scale, or Finder tags.
The key-free manifest regression activates Live Capture under conflicting globals and proves its explicit
size and tag policies win. (2026-07-17)

---

## LOW — typed BatchProvider refactor + provider contract fixtures (was: "unify paid-batch providers", MEDIUM)

**Downgraded + retitled (owner review 2026-07-18); the protocol rewrite is CLOSED, the tests are promoted** to
`SUITE_TODO.md` §"Known-issues work — Wave 16" as **W16.bat1** (provider contract fixtures) and **W16.bat2**
(cancel-path coverage).

**This entry was substantially STALE — three of its four headline risks are already closed AND regression-tested:**
- *"forget a persistence transition"* → `persistPendingBatchMutation` mutates a copy, writes atomically, and
  publishes in memory **only** if the disk write succeeded; on failure it halts the run rather than running ahead
  of its journal (`+Pipeline.swift:593-613`, transitions at :616/:626/:633). (accepted: fixed, W16.bat1/W16.bat2 era; the record of why this risk was already closed)
- *"mishandle partial submission"* → partial submission is a **first-class journaled state**
  (`submissionComplete`, `OCRProcessor.swift:298`; guard `+Pipeline.swift:408`), regression-tested at
  `BatchResumeTestDriver.swift:476-486`. (accepted: fixed, W16.bat1/W16.bat2 era; the record of why this risk was already closed)
- *"delete recovery state before cancellation is confirmed"* → `cancel()` deletes the journal **only** when every
  server cancellation is confirmed — and since W16.bat2 that rule lives in one testable seam,
  `performServerBatchCancellation` (`+Pipeline.swift:1565`), regression-tested by `BatchCancelContract`. (accepted: fixed, W16.bat2; the rule now lives in one tested seam)
- *"keep a migration decoder for existing `pending_batch.json`"* → **already shipped** (`OCRProcessor.swift:344-372`). (accepted: fixed, shipped in OCRProcessor.swift; the record that the decoder exists)

*"Gemini returns multiple job IDs as a comma-separated string"* is **half stale**: the joined string survives as a
**derived compatibility mirror**, but the authoritative representation is the ordered `submittedChunkIds` array
(`OCRProcessor.swift:292`, `:380`), and self-consistency *forbids* a comma inside any individual ID
(`+Pipeline.swift:403`), so the join is provably lossless. Gemini's per-chunk IDs reach the journal via the
`onJobCreated` hook (`BatchOCR.swift:265-271`), not by parsing the joined string.

**Still true:** the three clients remain stringly-typed behind three `switch provider` blocks (`+OCR.swift:525`,
`+OCR.swift:630`, `+Pipeline.swift:1445`). **Owner decision: do NOT build the full `BatchProvider` protocol
rewrite** — it would touch the only code path that spends real money to remove risks that are already gone.
Revisit only when OpenAI batch (Phase 4) is actually implemented; the defensive `case .openai` arms
(`+OCR.swift:551-555`, `:740-743`, `+Pipeline.swift:1463-1464`) are where that work will land.

**The genuinely unmet gap — CLOSED 2026-08-01 (W16.bat1):** verification-plan item 5, provider contract
fixtures. `GeminiBatchClient.checkStatus` parsed **six alternative JSON shapes** with **zero tests**, so a
provider response-shape change would silently have marked an entire paid batch as failed. Each client's parse
bodies were lifted verbatim into pure seams (`parseStatusBody` / `parseResultsJSONL`, plus internal
`parseInlinedResponses` / `parseSingleResponse` / `parseBatchErrorBody`) and `BatchParseContract` now drives
literal Anthropic/Gemini/Mistral bodies through them — **81 checks, $0, no network, no keys**, riding
`scripts/test-batch-resume.sh` (144 checks total). All six result-file spellings are covered individually plus
their resolution order; both state envelopes and both inline envelopes with their precedence; blockReason /
RECITATION; entry-level errors; the `'0'` → `'file-0'` normalization; empty and malformed result sets; and the
rule that one unreadable JSONL line never costs the other paid pages. Non-vacuity measured with 7 neuters.
**Only verification-plan item 5 is closed** — items 1–4 were already covered (above), and the protocol rewrite
stays CLOSED by owner decision.

**Residual W16.bat1-fu — CLOSED 2026-08-01.** The fixtures' one live finding: an empty `inlinedResponses`
container shadowed the result-file fallback, so a SUCCEEDED Gemini chunk could be marked *consumed* in the
journal with zero pages. Both halves of that decision are now pure and pinned instead of inline in the poll —
`GeminiBatchClient.resultsSource(for:)` ranks the retrieval arms (an empty inline container, and a blank or
whitespace-only result-file name, are *not* sources), and `chunkOutcome(resultCount:emptyObservations:limit:)`
judges the **raw** provider results, which is the only place it can be judged: `processBatchResults` returns
`true` on an empty set deliberately, so that a resumed chunk whose pages already persisted is not
re-materialized. A finished chunk that produced nothing is re-read for ~2–4 minutes, then reported empty —
**never consumed, and never allowed to block the batch**: the run completes, the completion sweep gives its
unmaterialized files an explicit `no_result` failure the retry pass can act on, and the pages that did arrive
finish normally. 17 more $0 checks (`scripts/test-batch-resume.sh` → 161 total), non-vacuity measured with 4
neuters.

The first attempt at that fix halted the poll and kept the batch for resume instead, which the adversarial
review correctly rejected: the observation count was poll-local, so no number of resumes ever converted an
empty chunk to failed, and one anomalous chunk could block a run **permanently** — including the case where
every page was already on disk and only a long-expired result file was missing. Worth remembering when
touching this path: *"don't consume it"* and *"don't let it finish"* are not the same requirement, and only
the first one is a safety property. That review also surfaced two **pre-existing** defects, queued as
**W16.bat3** (Stop mid-poll deletes the paid journal while the UI says it was kept) and
**W16.bat4** (the Resume control is never surfaced after an interrupted first run). **Both are now closed —
see below.**

**W16.bat8 — CLOSED 2026-09-03 (this commit).** A different reachable path through the same review left an
interrupted non-batch run's `activePendingRun` in memory after its manifest write failed and its task was
cancelled. Dismiss removed the file and banner but not that state. The next paid batch has no run manifest of
its own, and its deliberately retained `activePendingRun == nil` routing rule therefore wrote results into
the dismissed run instead of its paid-batch journal. A relaunch could not see those completed results and
could re-fetch/re-materialize pages already paid for. `dismissPendingRun()` now clears the in-memory snapshot
that its banner describes. It neither changes the paid-batch routing predicate nor alters which durable file a
live batch owns. `BatchDismissedRunContract` (BatchResumeTestDriver section 25) drives the real Dismiss action
and result persistence with both manifests redirected to scratch, then reads the paid-batch journal back from
disk. Its two checks prove the stale state is gone and the next result lands in that journal; no network, key,
or provider charge is involved.

**W16.bat3 — CLOSED 2026-08-02** (`53e43e2` + this commit). The first of those two, and the one that cost
money. `cancel()` deletes the paid-batch journal **only** when every server-side cancellation was confirmed;
otherwise it keeps it and tells the operator *"the paid-batch journal was kept for recovery."* But the poll
task unwinding alongside it hit `guard !Task.isCancelled else { return }` in `pollBatchUntilComplete` and
returned **silently** — `batchPollInterrupted` stayed false, and both callers read that flag to decide the
journal's fate, so the first run's tail (`performBatchOCR`) and a resume (`resumeBatch`, whose own
cancellation guard sits *below* its delete) removed it anyway. Pressing Stop mid-poll could therefore strand
a paid, still-live server-side batch with no local record at all, while the UI said the opposite. Both
guards now set the flag, which is deletion-**reducing** on every path — all four readers were traced, and no
path gains a delete it did not have (keep-on-doubt: a stale journal costs a dismissed prompt, a deleted one
costs the batch). `performBatchOCR`'s inline tail also became
`retirePaidBatchJournalIfPollCompleted()` — identical condition, statements and order — so that direction
can be driven against a real journal file instead of read. **7 new $0 checks**
(`BatchPollCancelContract`, driver section 17; `test-batch-resume.sh` 258 → 265), with the discrimination
measured: reverting the two assignments reddens 4 of them, including the journal file disappearing from
disk during a whole cancelled `resumeBatch`. What it still does not pin is the first run's own call into the
poll — reaching that needs a real paid submission — so that seam is held by structure, exactly as W16.bat4's
call sites are. One adjacent defect the review surfaced is **open**: `performBatchOCR` has a *fifth*
interrupted exit (`markBatchSubmissionComplete()` failing) that runs no tail at all → `SUITE_TODO.md`
**W16.bat3-fu**.

**W16.bat6 — CLOSED 2026-08-02** (this commit). W16.bat3 made *"the paid-batch journal was kept for
recovery"* true; this makes it legible. `cancel()` raised that sentence from a task that raced the run it had
just cancelled, and the run writes `statusMessage` too — a status check still in flight when Stop landed
resolves into `"Batch processing… n/m complete"` or `"Error checking batch… Retrying…"` on the way out.
Whichever wrote last won, so the operator's only signal that a paid job may still be running server-side
could be gone before they read it, with the journal on disk and nothing on screen pointing at it.
`cancel()` now keeps the run's task handle after dropping it and awaits it before raising the warning: last
by construction rather than by luck. Deliberately *only* the message waits — the server-side cancellations
go out first (they stop paid work) and the Resume banner is still recomputed immediately (leaving it
unrendered is the W16.bat4 wedge), then again afterwards in case the unwinding run changed what is on disk.
The wait cannot hang: that task is already cancelled and all seven continuations it can park on are resumed
above it, so the only thing that can hold it open is an in-flight request running out its own
`timeoutInterval` — and a late warning beats a lost one, where merely *narrowing* the window would not, the
clobbering write being by definition the one that returns last. **3 new $0 checks**
(`BatchPollCancelContract` section 5; `test-batch-resume.sh` 265 → 268), and they are the only ones in the
suite that press Stop with a **live `processingTask`** — which is exactly why `BatchCancelWiringContract`
could prove the warning *assigned* but never *survived*. Discrimination measured: remove the await and 2 of
the 3 redden. The stand-in run is honest about its limits (the window where a *real* poll writes after a
Stop is inside a paid provider call, so it cannot be reached for free); what is real is the whole ordering
seam — the real `cancel()`, the real cancellation task, the real `statusMessage`.

**W16.bat4 — CLOSED 2026-08-01** (`1515773` + `819494d` + this commit). The second of those two. Every
`batchPollInterrupted` message tells the operator the paid batch was kept *so they can resume it*, and the
"Pending Batch / Resume Batch" box (`Views/OCRView.swift:319`) renders only from `pendingBatchInfo`, which is
written only inside `checkForPendingBatch()`. The resume path called it; the first-run path ended its
interruption with `isProcessing = false` and nothing else. So the operator was told to press a button that was
not on screen — they had to press Start, be refused, and only then see it — and the run's PDF→JPEG temp files
stayed behind. The two tails are now one method, `finishInterruptedBatchPoll()` (`+Pipeline.swift:796`),
called by both sites and by nothing else. Routing the first-run site through it also covers `performBatchOCR`'s
three earlier interrupted exits — a journal-save failure, a submission that stopped part-way, a journal/ID
disagreement — which each left a dead `activeBatch`/`activePendingBatch` behind and leaked the same temp files.
The tail deletes no journal and touches no output: a paid server-side job may still be running, and the journal
is the only way back to it. 16 $0 checks (`BatchInterruptTailContract`, driver section 15;
`scripts/test-batch-resume.sh` 225 → 241), non-vacuity measured with four neuters — dropping
`checkForPendingBatch()`, which is exactly the shipped bug, reddens five. What it does **not** pin is the two
call sites themselves: driving either needs a real paid submission. That gap is held closed structurally
instead — each site is now a bare `finishInterruptedBatchPoll(); return`, with no second copy of the tail to
drift. (This paragraph also used to cite the un-redirectable Application Support path as a blocker; that half
is gone — see **W16.bat2-fu2** below.)

**W16.bat2-fu2 — CLOSED 2026-08-01** (`5424054` + this commit). The paid-batch journal's location was
computed inline in `pendingBatchURL`/`pendingRunURL` and could not be moved, which cost two things at once.
The **default journal deleter's body** — `{ OCRProcessor.deletePendingBatch() }`, the one line on the money
path that actually removes `pending_batch.json` — could only be verified by reading it, because every check
in sections 13–15 replaces that seam and running the real one would have deleted the operator's own journal:
mutating the body to `{ }` left all 241 checks green. And the reverse hazard: had anyone bolted an *un-seamed*
deletion into the cancel block, *running `test-batch-resume.sh`* would have destroyed a live journal.
Both journals now resolve through `OCRProcessor.pendingStateDirectory(testFlag:overrideRoot:)`, which honours
`ARCHIVEPROC_TEST_STATE_ROOT` **only** when `BATCHRESUME_TEST` reads exactly `"1"` **and** the override names
a usable absolute directory — unset, empty, whitespace, `"0"`, `"true"`, `"1 "`, relative, `~`-relative, a
path naming a file, or one that cannot be created all resolve to the REAL path, because a mis-read variable
here does not fail a test, it strands a paid batch. There is deliberately no other trigger (no `#if DEBUG`, no
bundle sniffing), and the function is pure in its inputs so the fail-closed direction is checked by handing it
each bad reading directly. 17 $0 checks (`BatchJournalPathContract`, driver section 16; `test-batch-resume.sh`
241 → 258), non-vacuity measured with **eight mutants**: neutering the default deleter to `{ }` — the shipped
gap verbatim — reddens 2 where it previously reddened none; a `!= nil` flag gate reddens 1; dropping the
absolute-path guard reddens 1; an un-seamed `deletePendingRun()` in `cancel()` reddens 1; a resolver that
ignores the override reddens 3, including the guard that makes the destructive checks REFUSE to run rather
than delete a real journal to satisfy a test; a save that writes elsewhere reddens 4; and dropping either
branch's `createDirectory` reddens 1 and 3.
The redirect guard runs from the **top of the driver**, before section 13 — the resolver fails closed
*silently*, so a harness whose override did not validate would otherwise press Stop 80+ times against the
operator's own state and only find out at section 16. It also now logs a loud warning when an override is
requested and rejected. Production behaviour with the flag absent is unchanged, including the
create-the-directory side effect — which exists for the **`.atomic` write** in
`savePendingBatch`/`savePendingRun` (it needs somewhere to put its sibling temp file), not for the banner
refresh, which reads through `Data(contentsOf:)` and is indifferent to a missing directory.

**W16.bat2 — CLOSED 2026-08-01.** The other promoted item: the cancel path's journal-retention rule had no
regression test either, because it was welded to three live network clients — the only way to verify it was
to read it. It now lives in one seam, `performServerBatchCancellation` (`+Pipeline.swift:1565`), which takes
the provider's per-chunk cancellation as an injectable closure and returns what it did to the journal; the
extraction is behaviour-preserving (same switch, same order, same message, same single delete condition).
`BatchCancelContract` drives it with a stub canceller and a **real temp file**, so "kept" means a file that
is still on disk: 28 checks (`scripts/test-batch-resume.sh` 161 → 189), including the invariant swept over
every available backend × chunk counts 0–6 × no refusal / each chunk refused in turn / all refused — currently
330 trials
asserting *deleted ⟺ confirmed* in the outcome **and** on disk, confirmation matching an independently
written statement of the providers' capabilities, no attempt a provider's rule could not act on, the
"kept for recovery" sentence present exactly when the file survived, and delete called at most once.
Non-vacuity measured with **five neuters**, each reddening exactly its own checks — including one shaped
like W16.bat3 (journal deleted while the outcome still claims it was kept), which reddens 13.
Note what this does and does not buy: it pins the *rule*, not the *whole Stop path* — W16.bat3's bug lived
in the poll's cancellation guards, downstream of this seam. That half is now closed too (see **W16.bat3**
below) and pinned by `BatchPollCancelContract`, section 17; cite the two together for the whole Stop path.

Original analysis below.

## Original text: unify paid-batch providers behind one durable state machine

The Processor's crash-safety fixes now journal paid-batch progress at the orchestration boundary, but the
Anthropic, Gemini, and Mistral clients still expose separate stringly-typed submit/status/result/cancel
flows. Gemini also returns multiple job IDs as a comma-separated string. That representation makes it too
easy for a future provider-specific path to forget a persistence transition, mishandle partial submission,
or delete recovery state before cancellation is confirmed.

This should be a deliberate revision rather than part of a narrow bug patch. Replace the provider switches
with a typed `BatchProvider` interface and one reducer-owned lifecycle (`prepared → submitting → submitted →
retrieving → materialized → finalized`, plus explicit ambiguous/interrupted/cancel states). Give every
server job a typed chunk record, persist transitions before scheduling the next irreversible action, and
let providers supply reconciliation hooks where their APIs can list/recover a create request whose response
was lost. Keep a migration decoder for existing `pending_batch.json` manifests.

Verification plan:

1. Inject a crash/failing manifest write before and after every state transition and prove restart resumes
   without repeating a billable create or duplicating an output.
2. Cover partial multi-chunk submission, mixed terminal states, empty/malformed result sets, and a response
   lost after server acceptance.
3. Prove cancellation retains the journal until every server job is terminal or cancellation is confirmed.
4. Round-trip and resume legacy single-ID and comma-separated Gemini manifests.
5. Run provider contract fixtures for all three clients plus the existing no-network and Debug build gates.

Deferred because this changes the shared internal batch architecture across three providers and needs
provider-level contract fixtures; folding it into the current Gemini lifecycle bug fix would make that fix
substantially harder to audit and back out.

---

## LOW (not queued): paid-batch lost-create reconciliation — no way to re-adopt an orphan server job

Split out of the paid-batch entry above by the 2026-07-18 owner review, so the one genuine (if unlikely)
money-risk gap stays visible on its own terms rather than being bundled into a refactor that was dropped.

**The gap.** If a provider accepts a batch-create POST and the response is lost in transit, the app records the
ambiguity **honestly** — the journal is retained, the message differentiates "no server ID was received … review
before retrying" from "stopped after N server jobs" (`OCR/OCRProcessor+OCR.swift:558-571`), and resume refuses to
auto-retry a v1 journal with no chunk IDs because "retrying automatically could duplicate a paid job"
(`+Pipeline.swift:748-753`). But there is **no reconciliation hook**: the app cannot list the provider's batches
and re-adopt the orphan. The operator must open the provider console.

**Cost if it fires:** one batch's spend possibly paid twice. **No data loss, no duplicate output** — the run
halts loudly rather than proceeding past its journal.

**Why it is not being built.** Auto-adoption needs **live paid API calls** against each provider's list endpoint
to develop and verify — outside the autonomous daemon's envelope — for a failure mode **never observed in this
project**. The `NetworkSession` `.nonIdempotent` retry policy (`BatchOCR.swift:130, :421, :722`) already prevents
the app from creating the duplicate itself, and the UI actively discourages the operator from blind-retrying.
An adoption mistake would also attach results to the wrong local run, so the UI needs owner design input.

**Decision:** ship an operator-facing note pointing at the provider console (folded into **W16.bat1**); build the
real reconciliation **only if a lost-create event is ever actually observed.** ✅ **The note SHIPPED 2026-08-01**
with W16.bat1 — `README.md` §"Batch Processing → If a batch submission reports an uncertain outcome": quotes the
exact in-app message, says do **not** press Resume before checking the provider's own console, links all three
consoles, and distinguishes this from the *"stopped after N server jobs"* message. ⚠️ **That sibling message is
no longer unconditionally benign, and the README section was rewritten accordingly on 2026-08-02
(W16.bat3-fu2).** Its N is now the number of jobs the submit loop CREATED — read off a tally `cancel()` cannot
clear, rather than out of the journal a Stop has just nil'd, which used to make the app report **zero server IDs
received** on a batch it had already been billed for, and claim the journal was "kept" without looking at the
file. Whether Resume suffices is now a separate clause of the same sentence: the journal was kept and holds them
all (benign — press Resume), the journal was kept but K of them are missing from it (those K need the provider
console, exactly as the uncertain-outcome case above), or no journal is on disk at all. The reconciliation
itself remains unbuilt, by decision. If it is built, it must preserve
the per-call idempotency declaration — dropping that silently reopens the FIXED CRITICAL "ambiguous retries could
duplicate billable requests."

---

## PARTLY CLOSED (accepted risk) + PROMOTED → Wave 16: Live Capture LAN channel [MEDIUM — was HIGH]

**Owner review 2026-07-18 split this entry in two.**

**A) The encryption/transport redesign is CLOSED as accepted risk — do NOT re-promote it.** No TLS, no AEAD, no
companion changes, no packet-capture harness. Rationale, recorded so it isn't reopened: the payload is
photographs of **public archival records the owner intends to publish**, so confidentiality is near-worthless;
the integrity loss is bounded by the **Recovery Core Directive** (idempotent `(group, seq)`, originals retained
in the visible backup folder, deletions via Trash not `rm`), so a forged overwrite is noticed at tag-card review
and is recoverable; and the attack needs a targeted adversary physically co-located in the same reading room.
Encrypting would change the wire contract on **all three platforms** and needs a physical iPhone plus the
`ap_test36` emulator E2E gate to verify. **Operator guidance instead: on untrusted venue Wi-Fi, use the USB bridge
or the Drive relay.**

*Nuance worth keeping:* venues that enforce client isolation **block the LAN transport entirely** (which is why
the relay and `USBBridge` exist), so LAN capture works precisely on the open/shared-PSK guest networks that ARE
sniffable. That is why the residual risk is real rather than hypothetical — it is simply low enough to accept.

**B) The credential weakness — FIXED (W16.lan2, 2026-07-28, `c335abd` + this commit).** Both promoted items are
now done: **W16.lan1** (threat-model + accepted-risk doc, in this entry + `CLAUDE.md` §"Primary Function 3: Live
Capture" → *LAN transport security — accepted risk*) and **W16.lan2** (the credential fix). This finding survived
the crypto-redesign deflation because it **requires no sniffing at all** — only network reachability to the Mac —
so the old ~29.7-bit persistent shared code was the real exposure. Now: `CaptureSession.lanToken` is a fresh
**~158-bit** LAN credential (32 chars over the 31-symbol alphabet, CSPRNG-drawn via `randomElement()`, persisted
under `LiveCaptureLANToken`), authenticated by `CaptureServer` and carried in the QR's `token` field; and
`CaptureServer` now applies a **per-source failed-auth throttle** (`AuthThrottle`: 5 free 401s, then exponential
backoff capped at 30 s, keyed per remote IP, fail-open on an undeterminable source, cleared on any authenticated
request) so a hostile LAN peer can't sweep tokens at connection speed. **The credentials are SPLIT** per the owner
decision: the 6-char **Drive-relay token is untouched** (`session.token`, still stamped as `appProperties.relayToken`
and carried in the QR's `relay` key — `SPEC/relay-object-format.md:38` pins it, with committed golden fixtures and a
shipped Android transport). Both companions parse `token` as opaque (Android `MacEndpoint.fromQrPayload`, iOS
`MacEndpoint.decode` — non-empty check only, no length assumption), so the sole migration cost is **one QR re-scan
per phone** for the LAN path; the Cloud path is unaffected. Verified headlessly: a standalone algorithm test (token
entropy + the full throttle schedule) plus the committed `ManifestPersistenceTestDriver` W16.lan2 checks (real
`CaptureSession`/`CaptureServer` types); Processor Debug build clean, 0 warnings.

**Stale sub-item corrected:** verification-plan item 4's *"Bonjour discovery"* is moot. The Mac advertises
`_archivecap._tcp` (`CaptureServer.swift:68`) but **neither companion browses for it** — pairing is QR-only.

**Already established (don't rebuild):** unauthenticated resource exhaustion is closed (header-first admission,
8-connection cap, 96 MB aggregate budget, 30 s idle timeout); `constantTimeEquals` is timing-safe; auth precedes
route disclosure; `CaptureValidation.isSafeGroupId` gates every phone-supplied id. W3.net-r1 adds empty-ID rejection;
its FileRelay regression quarantines both relay objects instead of ingesting them. The **Drive relay already has
the epoch binding** this entry wanted for LAN (`FileRelayReceiver.swift:152-153, :212, :242`) — if replay
protection is ever revisited, copy that reviewed design rather than inventing one. `CaptureServer._testAdmission`
makes all of this headlessly testable without a phone. Original analysis below.

## Original text: authenticate and encrypt the Live Capture LAN channel

The LAN receiver authenticates requests with a bearer token, but the current HTTP transport is plaintext
and the token is persistent. A device able to observe local Wi-Fi traffic can recover that token and replay
photo/control requests. The new header-first admission and memory caps prevent unauthenticated resource
exhaustion, but they do not provide confidentiality, peer identity, or replay protection.

Revise pairing across macOS, iOS, and Android to establish authenticated encryption: either pinned TLS with
a pairing-generated device certificate/key, or a small reviewed AEAD protocol derived from a high-entropy
pairing secret. Rotate credentials per capture session, bind every request to a session ID plus monotonic
nonce, retain USB-tunnel compatibility, and provide an explicit migration/re-pair path for existing saved
hosts. Do not improvise crypto inside the current HTTP parser; use platform cryptography and a documented
wire contract.

Verification plan:

1. Packet-capture a full pairing/upload session and prove tokens, metadata, and JPEG bytes are unreadable.
2. Replay captured photo, completion, and disconnect requests and prove all are rejected without mutating
   the Mac session.
3. Prove a phone paired to one Mac/session cannot authenticate to another and that credential rotation
   invalidates prior traffic.
4. Exercise Wi-Fi, Bonjour discovery, host/port persistence, and `adb reverse` USB flows on both phones.
5. Add downgrade tests so a secure-capable client/server never silently falls back to plaintext.

Deferred because this changes the pairing and transport contract on all three platforms and needs an
explicit compatibility rollout; it should be reviewed as a security feature, not hidden in a macOS memory
limit patch.

---

## ✅ FIXED (2026-07-17): unauthenticated LAN uploads were buffered before authentication and had no global cap [CRITICAL]

**FIXED:** `CaptureServer` now reads at most a bounded header prefix, rejects ambiguous framing, verifies the
bearer token, validates the route-specific declared size, and reserves aggregate capacity before reading a
body. The receiver admits at most eight concurrent connections, caps retained/declared bodies at 96 MB
across them, limits control bodies separately, and holds each reservation until ingest/response releases
the request. A single mutable accumulator avoids recursive `Data` copy-on-write spikes, and stop/timeout
release tracked connections. The no-network Live Capture regression covers authentication order, per-route
and aggregate limits, invalid/duplicate framing, unknown routes, and bytes beyond `Content-Length`.
(2026-07-17)

---

## ✅ FIXED (2026-07-17): paid multi-chunk batches lost submission/consumption progress on relaunch [CRITICAL]

**FIXED:** paid batches now use a versioned, integrity-checked lifecycle journal. It is created before the
first irreversible request; each acknowledged Gemini chunk ID is atomically appended before another chunk
is submitted; every materialized result and exact output path is persisted before its chunk is marked
consumed. Resume restores those associations, skips already-written files, reopens consumed chunks if an
output disappeared, and retains legacy single/comma-separated manifests. An interrupted submission with no
received ID remains visibly ambiguous instead of being retried automatically. New work cannot overwrite any
preserved batch/run record, and Cancel deletes a paid-batch journal only after every server cancellation is
confirmed. The headless crash-resume regression covers partial submission, tampering, escaped paths, missing
outputs, and legacy decoding. (2026-07-17)

---

## ✅ FIXED (2026-07-17): Process Files resumed with changed settings and an order-insensitive identity [CRITICAL]

**FIXED:** new non-batch runs persist a versioned immutable runtime snapshot covering tagging/source-tag
mode, rotation/review, merge, vocabulary, image scale, Live Capture grouping metadata, dual output,
worker count, and PDF/export sizing. Resume applies that snapshot instead of current UI/UserDefaults.
The v2 integrity hash is order-sensitive and covers the full configuration plus each evolving
index-to-result/output association; invalid versions, ranges, parallel arrays, or escaped output paths
fail closed. Initial snapshot failure prevents OCR from starting, and incremental persistence failure
stops further work to limit duplicate charges. New paid-batch fingerprints are also order-sensitive,
while legacy unversioned batches retain their old validation path so existing jobs are not stranded.
Legacy manifests remain readable. (2026-07-17)

---

## ✅ FIXED (2026-07-17): Local Agent ignored an invalid CLI override and accepted malformed Claude output [HIGH]

**FIXED:** a non-empty CLI path override is now authoritative, so an invalid configured path reports
`cli_not_found` instead of silently launching a different standard installation. Claude's requested JSON
contract is enforced; arbitrary stdout now reports `cli_bad_response` rather than being accepted as OCR
text. The Local Agent regression also isolates its backup directory. (2026-07-17)

---

## ✅ FIXED (2026-07-17): ambiguous retries could duplicate billable requests [CRITICAL]

**FIXED:** every HTTP call now declares whether it is idempotent. Billable generation, upload, and
batch-creation POSTs retry only an explicit 429 rejection; they are never repeated after a timeout, lost
connection, or ambiguous 5xx. Idempotent status/result reads retain transient retries. Cancelled limiter
waiters are removed without inventing active slots. An injected, no-network driver proves both retry
policies and stresses cancellation/drain accounting. (2026-07-17)

---

## ✅ FIXED (2026-07-12): capture completion was acknowledged before durable Mac persistence [CRITICAL]

**FIXED:** segment and whole-session completion are now transactional: they snapshot affected completion
state (and segment photo metadata), write the manifest, and return success only after the atomic write
succeeds; failure restores the snapshot. LAN sends HTTP 500 instead of 200 on failure, and the relay
retains its control object for retry instead of deleting it. Operator Finish also stops with a retryable
message. Headless manifest/relay drivers inject failure and prove rollback, retained controls, successful
retry, and restart recovery. (2026-07-12)

---

## ✅ FIXED (2026-07-12): dismissing the macOS live tag card silently acted as Skip [HIGH]

**FIXED:** interactive dismissal is disabled and the sheet binding no longer translates a nil write into
`skipMacTags`. A live segment is resolved only by the card's explicit Apply or Skip buttons, so Escape,
click-outside, or other dismissal attempts cannot discard typed metadata. Android already used this explicit
action policy; iOS already disabled interactive dismissal. macOS Debug build passes. (2026-07-12)

---

## ✅ FIXED (2026-07-12): controlled subject vocabulary was prompt-only and accepted invented tags [HIGH]

**FIXED:** parsed model subjects now pass through a pure enforcement boundary. With a configured vocabulary,
only case-insensitive, whitespace-trimmed matches survive; output uses the first configured canonical spelling,
deduplicates matches, rejects inventions, and retains the six-tag cap. Empty vocabulary preserves existing
free-form behavior. A standalone pure regression covers canonicalization, duplicates, inventions, blank
vocabulary entries, and free-form compatibility. (2026-07-12)

---

## ✅ FIXED (2026-07-12): Android capture thumbnails decoded on the UI thread [MEDIUM]

**FIXED:** each thumbnail now loads through a key-scoped Compose producer and performs file probing plus
downsampled `BitmapFactory` decoding on `Dispatchers.IO`. Removing/replacing an item cancels its producer;
composition only receives the finished `ImageBitmap`. The macOS collection and document review panes were
already using asynchronous thumbnail loaders. Android debug compilation and JVM tests pass. (2026-07-12)

---

## ✅ FIXED (2026-07-12): Android Clear raced uploads and manifest saves, then reused item IDs [CRITICAL]

**FIXED:** Clear now gates new captures/persistence, cancels and joins every tracked upload and segment
signal, deletes source files only after those jobs stop, and clears the manifest through the same ordered
persistence worker so a queued old save cannot resurrect it. Item IDs remain monotonic for the ViewModel lifetime, preventing stale
delayed callbacks from matching a new photo. Camera callbacks carry a session-generation token, so a shutter
started before/during Clear cannot populate the new session afterward. Android JVM tests cover that delayed
callback policy in addition to building the lifecycle changes. (2026-07-12)

---

## ✅ FIXED (2026-07-12): Android manifest fallback deleted the last good session before replacement [CRITICAL]

**FIXED:** session saves now write and `fsync` a unique temporary sibling, then publish it with replace
semantics (atomic when supported). The fallback never explicitly deletes `session.json`; if publishing fails,
the previous durable manifest remains intact and only the operation-owned temporary file is cleaned up.
Plain-JVM tests inject replacement failure and verify the good manifest survives byte-for-byte. (2026-07-12)

---

## ✅ FIXED (2026-07-12): Android reported zero pending while failed pages were auto-retrying [CRITICAL]

**FIXED:** the phone's status heartbeat now counts every page not yet confirmed `UPLOADED`, including
`FAILED` pages. Those pages are automatically retried every eight seconds, so excluding them could let the
Mac finish a session before the retry arrived. Deferred Q3/reclassification resends transition atomically
back to `PENDING`, and one serialized/conflated writer prevents older heartbeat coroutines from arriving
after newer state. Crash restore normalizes a persisted resend marker to `PENDING` before uploaded-page
pruning. Plain-JVM queue-policy tests cover all states, deferred-resend transitions, and the between-saves
restore state, proving the count reaches zero only after required delivery is confirmed. (2026-07-12)

---

## ✅ FIXED (2026-07-12): failed merged-PDF tag transfer still deleted component PDFs [CRITICAL]

**FIXED:** merging now treats a successful, verified tag write as a prerequisite for retiring the
per-page PDFs. If tag reading, writing, coordination, or verification fails, the component PDFs remain,
the source-to-output mappings remain unchanged, and the merged recovery copy is preserved for inspection.
The implicit `Unread` tag is transferred even when generated tags are otherwise empty. Optional JSON is
reserved under the same collision-safe basename and copy-verified before component cleanup. The headless
merge-safety regression injects a tag-write failure and proves the sources remain retryable; its success,
empty-tag, and JSON-only-collision cases prove cleanup occurs only after all required artifacts are durable.
(2026-07-12)

---

## ✅ FIXED (2026-07-12): output generation and organization could overwrite prior files [HIGH]

**FIXED:** normal OCR now reserves against both current-run paths and files already on disk; dual-image
export chooses a distinct destination unless it intentionally reuses the pristine source; collection
organization preflights PDF/JSON/image destinations as a set and advances numbering instead of deleting a
collision. The actual exported-image path is carried through organization, including collision-renamed
images. Standalone destination tests plus the synthetic collection-organization driver cover prior-run PDF,
reserved-path, source-image reuse, JSON-only collision, and artifact alignment. (2026-07-12)

---

## ✅ FIXED (2026-07-12): pre-OCRed review removal deleted the original PDF [CRITICAL]

**FIXED:** pre-OCRed inputs map their source PDF as the output. Both manual and document-segmentation
removal flows previously deleted that mapped URL and its same-basename JSON sidecar. Removal now detaches
source-as-output mappings without deleting them, using a shared conservative file-identity guard with
standalone regression coverage. Cleanup removes only the explicitly tracked output—never an inferred JSON
sidecar—and retains failed cleanup mappings for retry. `OCR/OutputFileSafety.swift`, `OCRProcessor+Tagging.swift`,
`OCRProcessor+ReviewFlows.swift`.

---

## ✅ FIXED (2026-07-08): resolved tag cards re-surfaced after a mid-session Mac restart (B9) [LOW]

> ⚠️ **Amended 2026-07-30 (W23.m7).** "Write the manifest on resolve" below was only half true: the write's
> `Bool` was **discarded**, so a resolve that never reached disk still counted — and live processing was told
> before the write besides. B9's round-trip claim (the manifest *format* carries `resolvedGroupIds`+`macTags`)
> stands; its durability claim did not, and is fixed in the W23.m7 entry at the top of this file.

**FIXED:** `SessionManifest` now also persists `resolvedGroupIds` + `macTags` (both optional → pre-B9
manifests still decode, to empty); `applyMacTags`/`skipMacTags` write the manifest on resolve, and
crash-recovery restore repopulates both — so a mid-session Mac restart no longer re-surfaces an
already-resolved tag card (nor drops its Mac-entered tags), and a resolve interrupted *before* staging now
recovers with its tags instead of being lost. `clear()`/`clearFiled()` keep the three co-dependent sets
(`completedDocGroups`/`resolvedGroupIds`/`macTags`) in sync. Verified: headless `ManifestPersistenceTestDriver`
round-trip + pre-B9 back-compat (13/13 PASS), Tier-2 adversarial review (APPROVE, 0 findings), build clean,
smoke PASS. `Capture/CaptureSession.swift`, `Capture/CaptureModels.swift`. Original report below.

Found by the B4/B5 review (2026-07-08). `CaptureSession` persisted `completedDocGroups` (B5-ii) but NOT
`resolvedGroupIds`, so after a mid-session Mac restart a group already resolved+finalized re-showed its tag
card (`pendingTagGroup`); re-tagging it no-oped on the already-baked staging output (the new tags never
reached it). **Pre-existing root cause** — the same fires at Finish via `completeAllOpenDocGroups`
post-restart; B5-ii merely triggered it mid-session too. **NO data loss / NO double-file** (guarded by
`finalizedGroups.contains` in `segmentResolved`).

---

## ✅ FIXED (2026-07-09): FileRelayReceiver.persistProcessed() return ignored — source deletion on persist failure [HIGH]

**FIXED:** Both call sites (post-ingest and post-tombstone) now check `persistProcessed()`'s return value.
On failure: revert the in-memory `processed` entries, skip receipt-write and source-deletion, and leave the
source objects for retry on the next scan. `ingest` is idempotent on `(group, seq)`, so re-processing is
safe. `Net/FileRelayReceiver.swift`. Found by lean-review (`.maintenance/review/Processor-Net.md`).

**Root cause:** `persistProcessed()` returns `Bool` (false on encode/write failure) but both call sites
(lines 181, 190) discarded the result. If persist failed, the code proceeded to delete the source JPEG +
sidecar — losing track of the ingested photo on restart (the processed-set file didn't record it) while the
source was already gone. Low practical likelihood (local filesystem write to a known-writable directory) but
a **no-undo** data-loss path when it does fire (e.g. disk-full, permission change, sandboxing edge).

---

## ✅ FIXED (2026-07-08, Android UI-fixes batch) — Android capture-screen controls lacked accessibility labels  [LOW — a11y]

**FIXED:** `contentDescription` added to the shutter, captured thumbnails, and Box/Folder/End-segment/Re-pair controls. Landed with the connect-flow dark-mode + layout fixes (compile + review verified; on-device TalkBack confirmation deferred to the device visual check). Original report below.

Found in the 2026-07-08 on-device UI review (Pixel 9). The center shutter button (and the preview/status
controls) have no `contentDescription`, so VoiceOver/TalkBack announces an unlabeled button. No functional or
data impact. Fix: add content descriptions to the shutter + Box/Folder + End-segment + Re-pair controls
(`ArchiveCapture/.../ui/CaptureScreen.kt`). Part of the deferred "accessibility pass".

## ✅ FIXED (2026-07-07): Live "Process live" finalize deleted a run's originals — 0 files moved, sources gone

**Severity: CRITICAL data loss (no undo). Fixed; see the Recovery Core Directive in `CLAUDE.md`.**

**What happened (real run):** A Live-Capture run (LBJ, ~document photos) was shot, OCR'd, tagged, rotation-
reviewed, and the operator named the collection at Finish. Result: the destination collection folder was
**created but empty**, the backup folder held only `manifest.json` = `[]` (zero images), and every source
JPEG was gone. `finalizeSummary` showed "Finalized 1 collection · **0 files moved**" with **no error**.

**Root cause:** `finalize`'s success gate was `outcome.failedMoves == 0`, where `failedMoves` counted only a
real `moveItem` throw (`.failed`). A staged output that was **missing** (its file never existed at move time)
was classified `.absent` — *not* counted. Two facts combined into total loss:
1. `writeSegmentFiles` appended `stagedPDF` to `pdfURLs` **unconditionally**, even when `pdfGen.generate`
   silently failed (`try?`) and wrote nothing — a *phantom* output URL in the manifest.
2. `finalize` computed `filedSources` from **all** of `retained` (i.e. everything *staged*), not from what
   actually reached the destination, and then `clearFiled`-deleted those sources via `removeItem` (bypassing
   the Trash). So when every move was `.absent`: gate passed (`failedMoves == 0`), staging dir deleted, all
   source photos permanently deleted. The intent of the earlier "straggler" guard (below) was right —
   *delete only what was filed* — but it equated "filed" with "staged".

**Fix (this commit):**
- `executePlans` now reports `filedGroupIds` (segments whose **every PDF landed at the destination**, verified
  on disk) + `movedFiles` + `allFiled`. `finalize` deletes a source **only** for a segment in `filedGroupIds`;
  a missing/failed output keeps its source + staged output in the backup folder for retry/recovery. (accepted: fixed, 2026-07-07; why the fix is built this way)
- `writeSegmentFiles` records a PDF/JSON URL **only if the file exists on disk** (no phantoms). A segment that
  produced no PDF is marked `.failed` (retryable), never silently "staged". (accepted: fixed, 2026-07-07; why the fix is built this way)
- All post-processing deletions of capture data go to the **Trash** (`CaptureSession.trashOrRemove`), not `rm`. (accepted: fixed, 2026-07-07; why the fix is built this way)
- Staging moved **into the visible backup folder** (`<session>/_processed/`) so processed PDFs (with tags) are
  recoverable next to the raw sources if the app fails before finalize. (accepted: fixed, 2026-07-07; why the fix is built this way)
- Regression: `LiveCaptureRecoveryTestDriver` ($0, no OCR, `LIVECAPTURE_RECOVERYTEST=1`) asserts a missing
  output is never reported filed, and that `trashOrRemove` trashes rather than hard-deletes. (accepted: fixed, 2026-07-07; the regression that guards it)

**Later (W3.cap-r6, 2026-08-02) — the same straggler, one step downstream.** The guard above keeps a
straggler's *source photo*; it did not keep a straggler's *processed output*. `finalize` reclaimed the whole
staging directory whenever every **planned** segment filed — but `plans` is snapshotted before the
`executePlans` await, so a segment that finished processing during the move wrote fresh output into that same
directory without ever being in `plans`, and `allFiled` (which reports only on the planned segments) stayed
true. That output went to the Trash and its `staged` entry was left pointing there. The gate is now
`stagingSafeToReclaim(allPlannedFiled:segmentsStillStaged:)` — reclaim only when nothing is left staged — so
a survivor keeps the directory, gets the reduced manifest persisted, leaves the session live, and is reported
to the operator ("Finish again"). Recovery driver Test 13 proves the decision, the wiring through the real
`finalize`, and that the happy-path reclaim still happens.

**Recovery note for the original run:** those source JPEGs were `removeItem`'d (Trash bypassed) so they are
**not** recoverable from this Mac. The only surviving copy would be the phone's manual **"Save to phone"**
gallery album (`Pictures/Archive Capture`) *if the operator tapped it* — the phone auto-deletes each page
~650ms after the Mac acks it, so the app's own queue no longer holds them.

---

## ✅ FIXED (2026-07-08): Merged multi-page documents left their exported original images loose in the output dir

**Status:** FIXED (2026-07-08). Found by the OCR-pipeline code review. Was **misplacement, not data
loss** — the images were not deleted, just not moved into the collection folder / renamed.

**Fix (this change):** `exportOriginalImages` now records a `source-URL → per-page exported-image URL`
map (`OCRProcessor.exportedImageMap`) at export time — i.e. BEFORE merge repoints `outputURLMap` to the
single merged PDF — and threads it into `CollectionSegmenter.organizeOutput`. For a merged multi-page
document (several source pages → one PDF) with dual output on, `organizeOutput` now NUMBERS + MOVES each
page image into the collection folder and gives the merged PDF the first image's number, mirroring
`LiveCaptureProcessor.executePlans`'s merged branch. The complete image/PDF/JSON set is now copied to
transaction-owned staging files, byte-verified, and installed without replacement before its sources are
removed; a collision advances the entire numbered set. Non-merged / no-export / crash-resume paths are
unchanged (the merged image branch requires every source page's tracked export; resume paths do not populate
`exportedImageMap`, so they use the empty default). Proven by the `$0` `CollectionOrganizeTestDriver`
(`COLLECTIONORGANIZE_TEST=1`): 17/17 PASS, including the repro (per-page images filed as
`00001`/`00002` inside the collection folder, none left loose in the output root), JSON-only collisions,
missing tracked exports, and the non-merged, no-export, and no-overwrite regressions.

**Repro:** enable *output image file* (`exportOriginals`) **and** *merge documents* **and** collection
organization, then process a multi-page document.

**Root cause:** `exportOriginalImages` runs before merge, so it writes one `<pageBase>.jpg` per source page
(`page1.jpg`, `page2.jpg`, …). Merge then collapses the per-page PDFs into `page1_merged.pdf` and points the
sources' `outputURLMap` at it. In `CollectionSegmenter.organizeOutput`, the merged PDF is moved once (via the
`movedOutputs` dedup) and the sibling-image move searches for `<mergedBase>.jpg` (`page1_merged.jpg`) — which
doesn't exist — so the real page images stayed in the output dir, unmoved and unrenamed.

---

## 1. Live "Process live" rotation review skips segments restored from a legacy staging manifest (moot: legacy manifests are refused)

**Status:** ✅ **MOOT — no legacy manifest is read any more (corrected 2026-10-21, W40.b5).** There is no
migration path: `LiveCaptureProcessor.loadStagingManifest()` (`Capture/LiveCaptureProcessor.swift:536`) decodes
only the current, versioned `StagingManifest` and blocks recovery of anything else as "malformed or uses an
unsupported schema" (`:570-573`), because the suite has no production material to carry forward (root
`CLAUDE.md` §*There is no production material yet*). A legacy bare-array manifest therefore never reaches the
rotation review at all. `migrateLegacyManifestSegments` is still in the file, but no production path calls it;
only `LiveCaptureRecoveryTestDriver` (`:255`) does. The W14.5 record below is history: it described the loader
of its day, not today's.

**Earlier status (superseded):** ✅ **FIXED in code 2026-07-17 (W14.5 — Fix option 1).** `LiveCaptureProcessor.loadStagingManifest()`
then migrated a legacy manifest instead of restoring it verbatim: via the new
`migrateLegacyManifestSegments(_:sourcesPresent:)`, each legacy segment **whose source photos all still exist**
is DROPPED (its stale staged output deleted) so the existing `activate()` resume path re-processes it from
scratch (re-OCR + re-tag → a proper `retained` entry → the end-of-session rotation review now includes it);
the manifest is then rewritten in the current `StagingManifest` format so recovery is idempotent (a crash
before re-finalize won't re-enter the legacy branch). This is exactly Fix option 1 below (cleanest correctness),
and deliberately NOT the "show all staged pages" non-fix (which would regenerate at 0° and un-rotate an
auto-rotated page). **Data-safety guard (Recovery Core Directive):** a legacy segment whose source is *gone*
(e.g. the operator hit Clear before recovering) is KEPT as-is — staged, un-reviewable, filed exactly as today —
because we must never delete regenerable output we can no longer rebuild; the raw sources always remain in the
visible backup folder, so a dropped-but-not-yet-reprocessed segment is fully recoverable. **Tier-2 gate met
unattended:** build clean (0 new warnings) + `LiveCaptureRecoveryTestDriver` ($0, no OCR) asserts the drop /
keep / delete-stale / preserve-unrecoverable behavior (ALL PASS) + adversarial self-review. **Deferred to owner
(Daemon Report):** the full end-to-end verify — stage a session with a real legacy build, recover, Process,
Finish with "Review rotation" on, and confirm every page (incl. the former legacy segments) appears — needs a
legacy manifest + an OCR key to actually reprocess. The "Related, milder" `resolvedGroupIds` sub-issue below is
already independently resolved (it IS persisted + restored now — `CaptureSession.swift`), which is what lets the
resume path re-finalize a dropped document without re-popping its tag card unnecessarily.

The original analysis (kept for context; superseded by the fix above):

**Original status:** deferred (2026-07-03). Low impact, no data loss, transitional. Does NOT recur for
sessions created by the current build.

**Symptom (as reported):** After recovering an unprocessed live session and clicking *Process*, the
end-of-session rotation review showed only 2 of 6 pages — yet **all 6 files were output correctly**.

**Root cause (confirmed in code):**
- `LiveCaptureProcessor.finishSession()` (in `Capture/LiveCaptureProcessor.swift`) builds `rotationReviewPages`
  by iterating `retained.values`. `retained` holds the per-segment inputs needed to
  regenerate a segment (source URLs, `OCRResult` incl. `rotationDegrees`, tags, model, …). (accepted: fixed, W14.5 and moot since W40.b5; the original analysis kept as history)
- `retained[groupId]` is written **atomically with every `staged.append(...)`** in `finalizeSegment`,
  so for any segment the current build finalizes, `staged` and `retained` stay in sync. (accepted: fixed, W14.5 and moot since W40.b5; the original analysis kept as history)
- The **only** way `staged` can contain a segment with no `retained` entry is `loadStagingManifest()`
  restoring a **legacy-format** staging manifest — a bare `[StagedSegment]` array written
  before retained-persistence (commit `c0312f4`). The new format is `StagingManifest { staged, retained }`;
  the legacy branch restores `staged` + `finalizedGroups` but leaves `retained` empty for those segments. (accepted: fixed, W14.5 and moot since W40.b5; the original analysis kept as history)
- Result on recovery of such a session: legacy segments are re-staged/output (they're in `staged`) but
  **excluded from the rotation review** (not in `retained`), while freshly-processed segments appear. (accepted: fixed, W14.5 and moot since W40.b5; the original analysis kept as history)

**Impact:** minor. Output is correct — legacy segments keep the rotation that was baked when they were
first staged (auto-detected). The user just can't *manually re-review* those pages' orientation.

**Why not fixed now (the trap):** faithfully regenerating a legacy segment with a corrected rotation
needs its original `rotationDegrees` + OCR text + tags + model. A legacy manifest has none of these.
Reconstructing from `staged` + the segment JSON + `session.groups` still lacks the **original
`rotationDegrees`**, so regenerating a page seeded at 0° would *un-rotate* a page that had been
auto-rotated — strictly worse than today. So a naive "show all staged pages in the review" change is
unsafe unless regeneration is gated.

**Fix options for later:**
1. On legacy-manifest recovery, DROP those segments from `staged`/`finalizedGroups` so they're
   re-processed from scratch (re-OCR + re-tag → proper `retained`). Guarantees a complete review;
   cost = redoes OCR + re-prompts tagging for already-staged segments. Cleanest correctness.
2. Drive `finishSession` from `staged` (authoritative), include legacy segments in the review, but in
   `applyRotationReviewAndFinalize` **skip regeneration for any segment lacking `retained`** (they keep
   their staged output). Review is then complete, but rotating a legacy page does nothing — needs a
   clear UI affordance so it isn't confusing.
3. Persist `rotationDegrees` (and enough to regenerate) in the per-segment staging JSON going forward,
   so any future format gap is recoverable. Doesn't help already-written legacy manifests.

**Related, milder:** on recovery `session.resolvedGroupIds` isn't persisted, so already-staged document
groups can re-pop their tag card. No data harm — `finalizeSegment` guards `!finalizedGroups.contains`,
so re-saving is a no-op — but it's confusing UX. Seeding `resolvedGroupIds` from restored staged groups
in `loadStagingManifest` would fix it.

**Repro (approx):** stage a live session with an older build (legacy manifest) → force a restart so the
session is recovered → *Process* → *Finish session* with "Review rotation" on → review shows only the
segments finalized in the current run.

---

## Live Capture main-window OCR/progress text is stale while the per-segment tag card is open  [LOW — UX]

**Severity: low (cosmetic/UX).** Observed 2026-07-06 (Process-live, Mac): while the per-segment tag card
dialog is open, the left-pane status ("0/1 segments processed", "OCR…") does **not** update — it looked
frozen on "OCR…" for minutes even though OCR had actually completed. It refreshed to "Staged" only after
the tag card was submitted. Harmless (OCR was fine; provider=Gemini, key present, Mac reaches the API),
but it makes OCR look **hung** during tagging and cost real diagnosis time in the walkthrough. Fix: keep
the progress/OCR status live while the tag card is presented (the `@Published` progress updates aren't
re-rendering behind the modal, or the sheet blocks the main-window refresh). `Views/LiveCaptureView.swift`.

**FIXED in code (pending owner GUI-verification).** The Processing status/segment list was extracted into a
dedicated `LiveProcessingBox` view that **owns** the `@ObservedObject` subscription to `LiveCaptureProcessor`
(and `CaptureSession`). Because the child subscribes to `liveProc` directly, SwiftUI invalidates it on each
published phase/progress change even while the parent presents the tag-card sheet — so it no longer freezes
behind the modal. View-only change (`Views/LiveCaptureView.swift`).

---

## Live Capture "Clear" empties the Captured pane but leaves the Processing pane's segments  [LOW — UX]

**Severity: low (cosmetic/UX; no data loss).** Reported by the owner (2026-07-07). In Live Capture, clicking
**Clear** empties the **Captured** pane (the shot photos disappear) but the **Processing** pane's segment
rows **remain** — so the two panes disagree about session state after a Clear. Expected: Clear resets both
panes to empty together. Likely the Clear action resets `CaptureSession`'s received-photos/captured state but
not the `LiveCaptureProcessor`'s staged/segment list that drives the Processing pane; wire Clear to also reset
(or reconcile) the processor's segment state so both panes clear as one. `Views/LiveCaptureView.swift`,
`Capture/LiveCaptureProcessor.swift`, `Capture/CaptureSession.swift`.

**FIXED in code and Tier-2 verified (2026-09-26; publication pending).** Clear writes a `prepared` capture
manifest while retaining source entries, atomically empties the matching staging manifest, then commits the
capture manifest with the source filenames retained as a cleanup journal. It moves those sources to recoverable
Trash and clears the captured/processing rosters. On launch, a `committed` capture journal is selected even when
no filed groups exist and launch resumes source cleanup before choosing Live or Stage-for-later processing.
Partial cleanup is idempotent: already-moved files are skipped, remaining files are retried, and the journal is
removed only after the empty capture manifest is written. Already-staged `_processed` output remains in the
visible backup folder for Finder recovery. Failed staging validation or manifest writes preserve the recovery
state and refuse new Stage-for-later ingestion until Clear is retried or Live recovery is chosen.

**Verification:** Processor Debug build succeeded; `test-recovery.sh` passed all checks, including the
committed/no-filed-groups launch regression; the off-screen Processor VM UI suite passed 6 tests; and the
headless phone↔Mac E2E passed with the three checked-in synthetic documents (all OCR tokens and years asserted).
The independent Tier-2 review of baseline `31afea2` found the committed-journal gap; it was fixed and
re-reviewed. The re-review assumes the successful atomic staging-manifest write remains durable before the
capture-manifest commit; cross-file power-loss rollback ordering was not simulated.

**Superseded shape (`W3.cap-r3-fu11`, 2026-08-04, `fb833ea`/`c903bb8`).** The fix originally landed as two
calls in the button's action — `session.clear(); liveProc.clearSessionState()` — which is a pair that a
refusal can split. It is now ONE model call, `LiveCaptureProcessor.clearSession()`, behind one
`guard !isFinalizing`; `clearSessionState()` is `private` so that is the only way in, and the button carries
`.disabled(liveProc.isFinalizing)`. Reason: in the rotation-review regeneration window the ungated Clear
Trashed the source photos the detached `writeSegmentFiles` was still reading and emptied `staged`/`retained`
under the loop about to index them. Both panes still clear as one — that is exactly what the atomicity buys.
Driver Test 22 covers it (five mutants; `SUITE_TODO_DONE.md`).

---

## Mac doesn't detect a phone-side Re-pair — stale "paired" state, QR must be re-shown manually  [LOW–MED — UX]

**Severity: low–medium (UX / confusion).** The **Re-pair control on the phone works** (returns the phone
to the scanner — verified 2026-07-06). But the phone↔Mac protocol has **no disconnect signal**, so when
the phone re-pairs the Mac keeps its "connected / QR hidden" state; the operator must know to click **Show
QR** to re-display it. The "listening" status dot staying green further reads as "still paired," which
confused the operator into thinking Re-pair hadn't worked. **Fix ideas:** (1) when the phone re-pairs,
have it fire a lightweight `POST /session/disconnect` (or the Mac infers a drop from ping-timeout) so the
Mac auto-re-shows the QR; (2) distinguish "server listening" from "phone connected" in the status UI
(e.g., last-seen heartbeat). Also observed alongside: the **`adb reverse` USB forward is torn down** on
re-pair, so a subsequent **Wired** re-pair needs it re-established (the Mac's `USBBridge` should re-run
`adb reverse` on reconnect; verify it does). `Net/CaptureServer.swift`, `Net/USBBridge.swift`,
`Views/LiveCaptureView.swift`, + both companions' capture screens.

**FIXED in code (B4 — pending owner live-verify).** (i) `POST /session/disconnect` now calls a new
`CaptureSession.phoneDidDisconnect()` (instead of just `unpairDisplay()`), which resets the pairing +
connection indicators (`paired`, `phoneConnected`, `lastPhoneContactAt`, `connectedDeviceName`) and
re-shows the QR automatically; received photos + session state are untouched (they re-upload idempotently).
(ii) The Connection box now splits **"No phone connected" vs "Connected · <device>"** from mere receiver
"Listening (Wi-Fi / USB)"/"Watching Drive" (A5 rows kept), driven by a new `phoneConnected` — a published
liveness flag set on any phone contact (ping / `/phone/status` heartbeat / ingest) and expired by a 5s
freshness timer (25s window) so a stale green dot no longer reads as "still paired." (iii) `USBBridge`
already re-asserts `adb reverse` on a 5s heal timer (so a wired re-pair self-heals); added
`USBBridge.reassertNow()`, fired from `phoneDidDisconnect()`, so it re-asserts immediately instead of
waiting up to 5s. The live re-pair walkthrough (incl. wired) is owner-GUI-gated.

---

## Per-capture streaming — implemented; residual refinements (from the 2026-07-06 Tier-2 review)

Per-capture streaming is now implemented (photos stream to the Mac as shot; End segment sends
`POST /segment/complete` with the tags; Mac gates the tag card on `completedDocGroups`). An adversarial
Tier-2 review confirmed one **critical** data-loss path, now **guarded**, plus refinements. **All of this
needs the on-device Wi-Fi/Run C walkthrough to verify — implemented build-verified only, not yet run on a phone.**

**FIXED (guard shipped): straggler page permanently deleted.** If the tiny `segment/complete` (or
`session/complete`) signal outraced a still-uploading page, the Mac finalized the segment without it, then
`session.clear()` deleted its backup → permanent loss of an irreplaceable page. Guard: `finalize` now calls
`session.clearFiled(filedSourceURLs)` — deletes only pages actually filed into output and **keeps any
un-filed (straggler) page** in the backup folder + Captured pane. No page is ever deleted before it's filed.
(`LiveCaptureProcessor.finalize`, `CaptureSession.clearFiled`.) **⚠️ Update 2026-07-07:** this guard derived
`filedSourceURLs` from `retained[].pages.sourceURL` — i.e. everything *staged*, which is **not** the same as
*filed at the destination*. That gap caused the CRITICAL total-loss bug now fixed at the top of this file
(`finalize` deleted a run's originals). Deletion now keys off `executePlans.filedGroupIds` (confirmed on disk).

**Residual refinements (next session, device-verify):**
1. **Straggler still omitted from finalized output (HIGH, not data-loss).** With the guard a straggler isn't
   lost but isn't auto-filed into its collection either — it lingers unfiled in the Captured pane. Full fix:
   the phone defers `sendSegmentComplete` (and `finishSession`'s `/session/complete`) until **every page of
   the segment is confirmed UPLOADED**, so the Mac never finalizes a partial segment. Both companions (record
   a pending-complete group; flush when all its pages hit UPLOADED, from the upload-success path + auto-retry).
   **FIXED in code (`ce55511`, 2026-07-07; verified + reconciled 2026-07-17 as W14.1 — pending owner device-verify).**
   Both companions record ended-but-unacked segments (`endedSegments`) and emit the completion signal only via
   `trySendSegmentComplete`, which early-returns unless **every page of the group is `UPLOADED`** (Android
   `CaptureViewModel.kt:527` / iOS `:369`) — the sole caller of the transport `segmentComplete(...)`. It's flushed
   from the upload-success handler (Android `:622` / iOS `:456`), the 8s auto-retry loop (Android `:229` / iOS
   `:524`), and reconnect/resume (`:209`/`:508`), so a straggler that finishes late still completes its segment.
   The `session/complete` half is moot on the phone: the transport `sessionComplete()` has **no caller** (the phone
   "Finish" action that once sent it was removed — End segment is the only phone-side "done"), and whole-session
   force-completion is a Mac-side backstop. An adversarial re-read of both companion trees (2026-07-17) could not
   break the gate. **Owner device-verify tail:** `scripts/e2e-phone-mac.sh` (Gemini key + `ap_test36` emulator).
2. **Per-page Q3 toggled while a page is UPLOADING never reaches the Mac (MEDIUM).** `toggleQ3` re-uploads
   only when `state == UPLOADED`. Fix: a `needsResend` flag the upload-completion handler honors. Both companions.
   **FIXED in code (B5-i — pending owner device-verify):** both companions gained a persisted `needsResend`
   field on `CapturedItem`. `toggleQ3`/`reclassifySelected` now call `resendOrEnqueue`: enqueue if idle, else
   set `needsResend`. The upload-completion handler, on success, honors `needsResend` by re-sending with the
   CURRENT fields (and NOT removing the photo) instead of confirming — so a change made mid-upload is never
   dropped. (iOS `Capture/CaptureViewModel.swift`, Android `capture/CaptureViewModel.kt`.)
3. **Reclassify of a doc page whose `/photo` is in-flight is dropped (MEDIUM).** The `inFlightUploads` guard
   suppresses the reclassify re-enqueue. Same `needsResend` fix. Both companions. **FIXED in code (B5-i, same
   `resendOrEnqueue`/`needsResend` path as #2 — pending owner device-verify).**
4. **`completedDocGroups` not persisted across a Mac restart (LOW).** After a mid-session Mac restart, no
   document tag card appears until Finish. Fix: persist it in the manifest, or on restore treat every
   restored document group as complete. **FIXED in code (B5-ii):** the session manifest is now a
   `{photos, completedDocGroups}` object (was a bare `[ManifestEntry]` array); `decodeManifest` accepts both
   shapes so legacy in-flight sessions still recover (completion set empty). `markSegmentComplete`/
   `completeAllOpenDocGroups` persist the set, and restore rehydrates it. Proven headlessly by
   `ManifestPersistenceTestDriver` (`LIVECAPTURE_MANIFESTTEST=1` — round-trip + legacy + corrupt-bytes).

---

## Cloud/relay: reclassify a page whose original document group already finalized → duplicate output  [MEDIUM — relay-amplified]

**Status:** partially mitigated (2026-07-09); post-finalize race remains deferred to Drive milestone.

**Partial fix (2026-07-09):** the `replaces` reclassify chain divergence is fixed — both iOS and Android
now **append** the old group to the existing chain (SPEC A3: `"G,H"` not just `"H"`), and the Mac's HTTP
receiver (`CaptureServer`) now splits the comma-joined chain and tombstones each prior group individually
(matching `FileRelayReceiver`). A chained reclassify G→H→I no longer strands G. The **post-finalize race**
(A11: reclassify after the original group is already staged/finalized → `removePhotoIfSafe` no-ops) remains
deferred — see below.

`removePhotoIfSafe` no-ops when the old group `isFinalized` (`CaptureSession.swift:231`). Over HTTP this is
nearly unreachable (uploads are consumed immediately). With a **relay** (objects persist until the Mac drains
them) the sequence is reachable: a page uploads into group G; the phone's `postPhoto` times out (or its receipt
is swept) before the phone marks it UPLOADED, so it stays on the phone; G finalizes with the page; the operator
then reclassifies the still-held page to a Box → the Mac ingests the new marker but `removePhotoIfSafe(G,seq)`
no-ops (G finalized) → the photo exists in **both** G's collection AND the new marker (duplicate output of an
irreplaceable photo + wrong classification).

**Fix (Drive milestone):** on ingesting a late `replaces=G` object where G isFinalized, reconcile — remove the
reclassified page from G's already-staged output (+ renumber), or refuse the reclassify and signal the phone.
Touches the Tier-2 finalize/staging path + needs a phone-signal channel, hence deferred. For the FileRelay
milestone the Mac logs the collision and does not expand the existing no-op.

---

## Collection pinned in arrival order on relay transport  [MEDIUM — FIXED]

**Status:** FIXED (2026-07-09; **closed end to end 2026-08-02** — see the two amendments below. Both windows
the original fix left open are now shut: a Box arriving mid-finalize, and a correction the rotation review
reverted afterwards.)

On relay transport, network reordering could cause a document to arrive before its Box marker. The Mac
pinned `groupCollectionKey` at arrival time, so such a document was assigned to the *previous* collection
(or `__unfiled__`), then its source photos were trashed at finalize — filed under the wrong box.

**Fix:** `LiveCaptureProcessor.backfillCollections()` — when a Box arrives, re-resolve collection assignments
for all not-yet-finalized groups AND already-staged segments using the phone's capture sequence (`CaptureGroup.order`)
as the source of truth. Also corrects `currentCollectionKey` to the highest-seq box (not the most-recently-arrived).
Persists the corrected manifest so a crash doesn't revert the fix.

**Amended 2026-08-02 (`d67b9cb`, W3.cap-r5).** Those two loops left a gap *between* them. A group enters
`finalizedGroups` the moment `finalizeSegment` starts but only reaches `staged` seconds later, after the
per-page OCR awaits, the LLM tag call and the off-main write — and for that whole window it was skipped by the
first loop (already finalized) *and* invisible to the second (not yet staged). So a Box arriving mid-finalize
could not re-pin it, and the very misfile described above still happened, just in a narrower window. The first
loop now skips only groups already in `staged`, and `finalizeSegment` binds the key it records **after** its
last await instead of at the pin, so a correction made inside the window still reaches the staged record.
Regression cover: recovery-driver Test 15 (`scripts/test-recovery.sh`), which holds the window open with a
gate on the stub OCR and delivers the Box inside it.

**Amended 2026-08-02 (`d719e3f`, W3.cap-r4) — the last window, now shut.** A correction that *did* land could
still be undone afterwards. The collection was recorded in three places: the live `groupCollectionKey` map,
the `staged[]` record, and a third copy on the private `RetainedSegment`. `backfillCollections` corrected the
first two; the third was taken at finalize and never touched again. `applyRotationReviewAndFinalize`
regenerates a straightened segment from those retained inputs and **replaces** the staged record with the
result — so straightening a page in the end-of-session rotation review wrote the pre-correction key straight
back over the corrected one, on the operator's last action before the move, with nothing on screen to say so.
**The retained copy is now deleted rather than synchronised** — the collection was never a write input, so
there is exactly one reader (`liveCollectionKey(for:)`) and nothing left to drift — and regeneration re-reads
the key on the way into `staged`, after its detached write, for the same reason `finalizeSegment` does.
Regression cover: recovery-driver Test 16, the mirror of Test 15, ending on the naming sheet the operator
actually sees; mutation-verified against the real pre-fix commit.

---

## ✅ FIXED (2026-07-09): data race on `MacOSTagger.stampUnread`  [MEDIUM — concurrency]

*(The property itself was deleted 2026-08-01 by W16.cfg6-fu — don't go looking for the symbol. The entry
below is the historical record of how it was made safe while it still existed.)*

**Status:** FIXED. `nonisolated(unsafe) static var stampUnread` was written on `@MainActor` (from
`OCRProcessor.taggingMode.didSet` and `LiveCaptureProcessor.startProcessing`) and read from detached
OCR tasks in `applyTags`. Under Swift 6 strict concurrency the `nonisolated(unsafe)` annotation suppressed
the diagnostic but did not provide a memory-ordering guarantee — the write on MainActor could be invisible
to a reader on another thread, causing a live document to be mis-tagged (e.g., Unread stamp missing or
applied in copy-source mode).

**Fix:** replaced the bare `nonisolated(unsafe) static var` with an `OSAllocatedUnfairLock`-backed computed
property — same `Bool` get/set interface, zero call-site changes. The lock guarantees the MainActor write is
visible to any detached-task reader. (`Tagging/MacOSTagger.swift`.)

---

## ✅ FIXED (2026-07-09): idle-connection leak in `CaptureServer`  [MEDIUM — resource leak]

**Status:** FIXED. `CaptureServer.handle(_:)` started an `NWConnection` and entered the `readRequest` loop,
but if the remote peer never sent data (or sent only partial data and stalled), the connection was never
cancelled — leaking its file descriptor, receive buffers, and associated Network.framework state for the
process lifetime. Over a long Live Capture session with network churn (port scans, half-open TCP connects,
or a phone that opens a connection then loses Wi-Fi), this could accumulate leaked FDs and memory.

**Fix:** added a 30-second idle timeout (`DispatchWorkItem` on the serial `queue`). If no complete HTTP
request arrives within the deadline, the connection is cancelled. The timeout is cancelled on every terminal
path (successful parse, error, too-large, bad request) so well-behaved clients are unaffected. The timeout
work item captures the connection weakly to avoid preventing deallocation. All dispatch happens on the same
serial queue, so there is no race between the timeout and the receive callback.
(`Net/CaptureServer.swift`.)

---

## ✅ FIXED (2026-07-09): review-sweep Tier-A batch — 7 file-safety / data-loss / SPEC fixes  [MED–HIGH]

**Status:** FIXED. Found by the parallel review sweep (`.maintenance/review/sweep-raw-2026-07-09.md`),
each verified against the actual code before fixing. All Tier-2 (adversarial review + build clean).

1. **Merged-PDF overwrite-by-basename** (`OCRProcessor+Tagging.swift:785`): two multi-page segments sharing
   a first-page source basename would overwrite each other's merged PDF (sources already deleted). Fix: name
   the merged PDF after the dedup'd OUTPUT URL, not the raw source.
2. **`try?`-swallowed PDF write error** (`OCRProcessor+OCR.swift:787`): `handleOCRResult` marked a job
   `.succeeded` based on OCR text alone; a failed `PDFGenerator.generate` was invisible. Fix: `do/try/catch`;
   on write failure mark `.failed` + log.
3. **JSON-sidecar wrong-file rename** (`OCRProcessor+Tagging.swift:804`): the merge renamed JSON by the raw
   source basename, not the dedup'd output name — moving the wrong file when output URLs were dedup'd. Fix:
   derive the JSON path from the first output PDF.
4. **`readTags` coerced read-failure → `[]`** (`MacOSTagger.swift:23`): the read→append→rewrite callers
   (Quality tags, image tag mirroring) would WIPE existing tags on a read failure. Fix: `readTags` now
   `throws`; callers bail on error instead of writing empty tags.
5. **Raw `applyTags` promoted subject "Red"/"Purple" to Finder color** (`MacOSTagger.swift:64`): the merge
   path called the `[String]` overload without `colorIsAuthoritative`, so a subject tag "Red" was promoted to
   a color label. Fix: derive the authoritative color from the job's classification.
6. **Numeric month/day coercion** (`TagGenerator.swift:263`): `stringField` turned a JSON number `3` into
   the bare string `"3"` — a SPEC-nonconforming month tag. Fix: normalize to "MM Month" / "Day N" format.
7. **Free-text manual date tags** (`ManualTaggingSheet.swift:164`): user-typed bare month/day values were
   written verbatim as Finder tags. Fix: normalize through the same `monthTag`/`dayNumber` helpers.

Files: `OCRProcessor+OCR.swift`, `OCRProcessor+Pipeline.swift`, `OCRProcessor+Tagging.swift`,
`MacOSTagger.swift`, `TagGenerator.swift`.

---

## ✅ FIXED (2026-07-09): data race on `CaptureServer.listener` between `stop()` and `retryWithSystemPort()`  [HIGH — concurrency]

**Status:** FIXED. The class comment claimed `listener` is "only touched on the serial `queue`," but
`start()` and `stop()` accessed it directly from whatever thread called them (typically `@MainActor` via
`CaptureSession`), while `retryWithSystemPort()` ran on `self.queue` from the NWListener state callback.
A MainActor call to `stop()` concurrent with a queue-dispatched `retryWithSystemPort()` was an unsynchronized
read/write on the same mutable property.

**Fix:** `start()` and `stop()` now dispatch their `listener` access onto `self.queue`, making the class
comment true — all `listener` reads and writes serialize on the single serial queue. Both methods are
fire-and-forget from the caller's perspective (no return value, no completion), so the async dispatch is
transparent. (`Net/CaptureServer.swift`.)

---

## ✅ FIXED (2026-07-09): iOS/file relay segmentComplete/sessionComplete return true without confirming write  [HIGH — silent tag loss]

**Status:** FIXED. Both `DriveRelayTransport` and `FileRelayTransport` returned `true` from
`segmentComplete()` and `sessionComplete()` immediately after writing, without checking whether the
write succeeded. The underlying `upsert` (Drive) and `writeAtomic` (file) swallowed all errors via
`try?`. The caller (`CaptureViewModel.trySendSegmentComplete`) removes the group from `endedSegments`
on `true`, stopping all retries — so a silently-failed write meant the Mac never received the
segment-complete signal, and the document's tags were permanently lost.

Contrast with `postPhoto`, which correctly gates `true` on a Mac-written receipt (receipt-wait loop).

**Fix:** `writeAtomic` and `upsert` now `throw` instead of silently swallowing errors.
`segmentComplete` and `sessionComplete` wrap the write in `do/try/catch` and return `false` on
failure — triggering the caller's 3-attempt retry. `postPhoto` callers use `try?` on the write
(receipt-wait is the true confirmation). (`Net/FileRelayTransport.swift`, `Net/DriveRelayTransport.swift`.)

---

## ✅ FIXED (2026-07-09): iOS `accessTokenBlocking()` deadlock risk + unbounded semaphore wait  [HIGH — concurrency]

**Status:** FIXED. `DriveAuth.accessTokenBlocking()` used `DispatchSemaphore.wait()` with no timeout,
bridging to a `Task { @MainActor in }` for token refresh. Two bugs: (1) if called from the main thread
(e.g., a future call-site mistake), the semaphore blocks the main thread while the `@MainActor` Task
needs the main thread to run — instant deadlock; (2) if the Google token endpoint is unreachable or
stalls, the semaphore waits forever, hanging the upload thread permanently.

Found by the iOS companion lean-review (`.maintenance/review/iOS-companion.md`).

**Fix:** added `dispatchPrecondition(condition: .notOnQueue(.main))` to trap immediately if called from
the main thread (instead of silently deadlocking), and changed `sem.wait()` to
`sem.wait(timeout: .now() + 65)` with a `DriveError.tokenRefreshTimedOut` throw on timeout — matching
the Android `CountDownLatch.await(30, SECONDS)` pattern and the macOS `DriveClient` semaphore timeout
(W3.n4). (`Net/DriveAuth.swift`, `Net/DriveClient.swift`.)

---

## ✅ FIXED (2026-07-09): iOS deleteItem has no upload-state guard — un-uploaded photos irrecoverably lost  [HIGH — data loss]

**Status:** FIXED. `CaptureViewModel.deleteItem()` unconditionally deleted the local JPEG and removed the
item from the model, regardless of upload state. If a photo was `.pending`, `.uploading`, or `.failed`
(never confirmed on the Mac), the tap-to-delete cycle (select → arm → delete) permanently destroyed it
with no confirmation and no recovery path.

Found by the iOS companion lean-review (`.maintenance/review/iOS-companion.md`).

**Fix:** `deleteItem` now checks `items[i].state`: if `.uploaded`, delete immediately (the Mac has it);
otherwise, set `pendingDeleteId` to trigger a destructive confirmation dialog ("This photo hasn't reached
the Mac yet. Deleting it here loses it forever."). The user must explicitly confirm before an un-uploaded
photo is removed. (`Capture/CaptureViewModel.swift`, `UI/CaptureScreen.swift`.)

---

## ✅ FIXED (2026-07-09): iOS clearSession confirmation doesn't distinguish uploaded from un-uploaded photos  [MED — data loss risk]

**Status:** FIXED. The "Clear all photos?" confirmation dialog showed a generic message regardless of
whether any photos had NOT been uploaded to the Mac. A user could tap Clear thinking everything was
safely on the Mac when `.pending`/`.failed` items still existed only on the phone.

Found by the iOS companion lean-review (`.maintenance/review/iOS-companion.md`).

**Fix:** The confirmation message now branches: if all items are `.uploaded`, it says "All photos have
been uploaded to the Mac"; otherwise it warns with the exact count of un-uploaded photos that will be
permanently lost. (`UI/CaptureScreen.swift`.)

---

## ✅ FIXED (2026-07-09): DriveRelayTransport epoch cached, not re-read per iteration  [MED — correctness]

**Status:** FIXED. `DriveRelayTransport.postPhoto` resolved the Mac-published epoch once
(`if ep == nil { ep = epoch(f) }`) and cached it for the entire receipt-wait loop. If the Mac
restarted mid-transfer with a new epoch, the phone kept using the stale value — receipts (which carry
the new epoch) would never match, and sidecars were written with the wrong epoch. The photo would time
out and retry, but the retry re-entered the same `postPhoto` call with a fresh `ep = nil`, so it
would eventually recover — but only after a full 20s timeout per photo per Mac restart.

By contrast, `FileRelayTransport` correctly calls `currentEpoch()` every iteration and tracks
`wroteForEpoch` to re-write the sidecar if the epoch changes mid-loop.

Same bug existed in the Android Kotlin mirror.

Found by the iOS companion lean-review (`.maintenance/review/iOS-companion.md`).

**Fix:** Both iOS and Android `DriveRelayTransport.postPhoto` now re-read `epoch(f)` every iteration
(matching `FileRelayTransport`), and use `wroteForEpoch` (string, not bool) so the sidecar is
re-written with the correct epoch if it changes mid-loop.
(`Net/DriveRelayTransport.swift`, `net/DriveRelayTransport.kt`.)

## FIXED (2026-12-15) — Processor settings were crowded and account controls were grouped together

- General holds the scope, Setup Wizard, local-page privacy, workflow presets and appearance.
  Subscriptions holds CLI setup and the weekly plan budget. APIs holds keys, training rules,
  spending limits and overnight pricing. Advanced holds historical and stamp date settings.
  Search and setup directions point to the new tabs. Help and status text in Models, Subscriptions,
  APIs and the Setup Wizard uses stronger contrast in the light appearance. (accepted: fixed by W50.beta2-proc-r5-settings-reorg)

## FIXED (2026-12-16) — Setup treated reading speed as a switch to Apple Vision

Round 6 finding 21 (W50.beta2-proc-r6-solver-reader-per-kind). Setup compares combinations
for confident typewritten, printed and handwritten photos using the collection mix. The choices
show estimated accuracy, time and cost. Less time picks the most accurate option in the faster
half of the available time range. The user can choose a different point.

Finish setup saves the selected default and per-kind readers for Process Files. An uncertain
photo or a PDF page uses the default. A manual page choice still wins. A mix stays within one
connection, so an on-Mac plan stays on this Mac. The combined Round 6 app check covers the wizard
and timing a real batch.

Review now starts with the fastest-to-most-accurate reading plans and shows each plan’s estimated
accuracy, time, cost and page-kind assignments. Reader modes that have no matching estimate,
exceed the limits or conflict with the privacy choice are dimmed with a reason. The combined Round 6
app check will verify the selection flow. (W50.beta2-proc-r6-wizard-frontier-display)
