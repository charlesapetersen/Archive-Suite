# Archive Processor — Project Guide

@AGENTS.md

## Overview
A native macOS app for processing collections of historical archive photographs: (1) OCR via LLM models, (2) macOS filesystem tagging, (3) Live Capture from the phone companions, which this guide also covers.

This guide holds the rules and commands for every agent. Reference detail (model lists, per-function descriptions, the
**Implementation map**) is in [`REFERENCE.md`](REFERENCE.md), read on demand; it never relaxes a rule here.

## ⛑️ Recovery Core Directive (data safety) — bulletproof AND always recoverable

This app writes **irreplaceable data** (archival photos that can't be re-shot). Every change to the
capture/finalize/output path (`Capture/`, `Net/`, `Tagging/`, PDF/image output) keeps **both** guarantees ($0 check: `LIVECAPTURE_RECOVERYTEST=1`):
1. **Bulletproof** — the happy path never loses data: durable-manifest-before-ack, idempotent `(group,seq)`,
   drain-gated finish, crash-resumable staging.
2. **Strong recovery points** — when the app fails anyway (bug, crash, bad move, wrong folder), the operator can
   still get the files back: design every destructive step so failure is **recoverable**, not just unlikely.

Three non-negotiable rules (2026-07-07, after a finalize deleted a run's originals — `KNOWN_ISSUES.md`):
- **Confirm before you delete.** NEVER delete a source photo until its output is *verified on disk at the
  destination* (`executePlans` → `filedGroupIds`), **never** off "we staged it" / "finalize returned no hard
  error". A silently-missing output keeps its source.
- **Trash, don't `rm`:** capture-data deletions go through `CaptureSession.trashOrRemove`, never
  `FileManager.removeItem`, so a wrong call stays recoverable.
- **Keep a second copy until it's safe:** raw photos **and** processed PDFs, catalogue companions and optional images stay in the
  **visible backup folder** (`<session>/`, `<session>/_processed/`) until finalize confirms the destination has
  them; never hidden or hard-purged while a run is in flight.

Any edit to these paths is Tier-2 (adversarial review + a functional test on scratch copies). If "bulletproof"
and "recoverable" seem to conflict, ship both — err toward keeping data.

## OCR rules (Primary Function 1)

- **Built-in & OpenRouter models (`Models/ProviderModels.swift`):** don't silently add models; benched OpenRouter routes stay pinned, custom/unlisted models are unpinned with `data_collection: "deny"`, Claude 4.7+ refuse `budget_tokens`. Full rules: REFERENCE.md §"Rules compacted from ArchiveProcessor/CLAUDE.md (W40.token-fix, 2026-12-03)".
- **One way to read a page** (W42.int-s2): every client is a VisionOCRKit `PageReader`, and `PageReaders.reader`
  (`OCR/PageReaders.swift`) is the only place that picks one (Local Agent, then gateway, then provider). Never call a
  client's `ocr` elsewhere: `scripts/check-page-reader-seam.sh` fails on it, and on a provider with no reader.
- **One owner of app-managed local models** (W49.proc-local-model-supervisor): `LocalModels/LocalModelSupervisor.swift`
  installs the one uv/Python/mlx-vlm runtime and runs `LocalModelWorker.py`, one model resident at a time (the old one
  has exited before the next loads; static `memoryCeilingGB = 10.0` GiB / 10.74 GB decimal — Round 5 18 GB M3 Pro worker
  peaks: tagging 9.45 GiB / 10.15 GB decimal, Gemma 8.92 GiB / 9.57 GB decimal, with active swap on 18 GB; close other apps
  on 16 GB), with Live-Capture-aware keep-alive and `withStage` for a stage
  that reads many pages with one model. Never start a Python/MLX process elsewhere: `scripts/check-local-model-seam.sh`
  fails on it. Contract: the `S` and `M` lines of `scripts/test-local-models.sh` (`M`: its page readers, on the local route's limits).
- **One post-OCR tail** (W49.proc-unified-pipeline-1): every Process Files route ends through
  `OCR/OCRProcessor+PostOCRFinalizer.swift`; `scripts/check-pipeline-seam.sh` fails a copied stage. A run that journals
  each reading first (a standard run, its resume) writes each output PDF once there, after the reviews
  (`materializeDeferredOutputs`, W49.proc-unified-pipeline-2); a paid batch and a retry after the run write at once.
  Contract: `scripts/test-deferred-output.sh`.
- **The macOS 27 on-device model** (`OCR/OnDeviceModelClient.swift`, W47.wh-readers-lost-clients) is the second
  Apple Vision model (`apple-fm-27`), also available in Settings › Processing (lower-scoring, owner call 15); its loop stop
  fails a page whose reply starts repeating, as a page at the token cap fails on every client.
- **Fresh setup** prefers an installed local reader, otherwise an offered local reader, with the macOS
  on-device model as fallback. Leave existing choices alone. Downloads need confirmation.
  The optional Vision reader’s text-only judgement call goes to a **direct** LLM
  with the extracted text only — no image bytes, image URL, gateway or Local Agent. With judgement and image correction
  off, Vision with No tagging runs offline.
- **A failed reply is never a transcription:** an OpenRouter 200 with `finish_reason` error, or an in-body provider
  error, is a failed page (503, retried); every client fails a cut-off reply as `length`, never saving cut text.
- **Cascade** (`OCR/OCRCascade.swift`, off by default) never escalates transport errors, timeouts, 429/503/529,
  key/quota/request errors, a remote gateway, the Local Agent or Apple Vision as first reader; a per-run breaker
  bounds spend. Contract: `scripts/test-ocr-cascade.sh`.
- **Vision photo pilot** retries up to five photos locally. Contract: `scripts/test-vision-photo-retry.sh`.
- **Institutional computing import** matches only on the image's SHA-256 with model and nonblank `cluster` recorded
  (never filenames; missing provenance matches nothing), rechecked at use; read-only on its inputs; direct non-batch
  path only. Contract: `scripts/test-institutional-compute-import.sh`; detail: REFERENCE.md §"Bullets compacted in CLAUDE.md (doc-fix, 2026-11-25)".
- **Page-kind routing** is off by default. Contract: `scripts/test-ocr-page-kind.sh`.
- **Read-poorly flag** (`OCR/ReadQualityFlag.swift`, `ReadQualityDisagreement.swift`) is UI only, never written to a
  file. Vision's own reading is flagged under its fitted confidence cut (default Vision settings only); another reader
  when it disagrees with Vision past its own cut (`post_read_flag.py` `app_readers`); an unbenched route has no rule.
  A newspaper page read in regions is compared with Vision on the same plan images, one 0.45 cut for every reader
  but Vision (W49.proc-read-flag-newspaper-app); one read whole with Vision on 3 x 3 tiles by bag-of-words F1, one 0.20
  cut (W49.proc-read-flag-newspaper-whole-app).
  Contract: `scripts/test-read-quality-flag.sh` (and section 4b of `scripts/test-local-models.sh`).
- **A model on this Mac** always sends the stand-in bearer `local`, never a saved key; escalating its failed pages
  is off by default (pages may be meant to stay on the Mac). Its measured limits (4,096-token cap, streamed
  repetition check + one re-read with a repetition penalty, 600 s → `length`, temp 0, one page at a time) are required. Contract: `scripts/test-local-models.sh`.
- **Gateways and the Local Agent skip batch. Remote gateways support LLM rotation.** Local Agent
  (`OCR/LocalAgentClient.swift`): no shell, prompt on stdin not argv, absolute-path binary, per-call timeout, friendly
  errors (never raw stderr), **CLI-owned login**. Setup offers Claude Code, the Antigravity CLI (`agy`, the `.gemini` tool; Google ended the Gemini CLI's personal sign-in on 2026-12-16) and Codex CLI.
  Precedence localAgent > gateway > direct;
  concurrency 1–2 + usage-window pacing; at 90% of the five-hour meter or a hard limit, new Claude plan reads wait for
  the reset. $0 harness: `scripts/test-localagent.sh`. Detail: REFERENCE.md §"Bullets compacted in CLAUDE.md (doc-fix, 2026-11-25)".
- **Requirements:** Low/High thinking where supported; a live cost estimate before processing, standard vs batch
  side by side, **reflecting the batch discount** (batch totals require batch mode, a direct provider, and
  fresh OCR). Vision, Local Agent and unpriced gateways show a billing note. Batch toggle; parallel workers.
  Input: drag-and-drop or open panel; JPEG, PNG, TIFF, HEIC, PDF (pre-OCRed: PDFs only). Model
  defaults (REFERENCE.md) are item decisions: don't change them silently. A live-key OCR smoke is the final OpenAI model-ID check.
- **Output: each input image → one PDF, same base filename.** Page 1 the image; page 2 the text under `Extracted
  text.` and `[Provider] · [Model] · [Day Month Year]`. **Critical: page 2 is arbitrarily tall — all text on one
  page, never a third**, well-formatted and laid out. No text → `No text returned by model.` + the error code/reason. Show Gemini's
  `"Recitation"` refusal clearly. The batch log is opt-in (`DefaultsKeys.writeLogFile`, off) and lists each failed file with its error reason.

## Tagging rules (Primary Function 2)

- **The tag vocabulary + 2-page PDF format are specified in [`../SPEC/tag-format.md`](../SPEC/tag-format.md);**
  a change to what is written updates that SPEC and the Reader together (Tier-2).
- **Segmentation** is inferred: a box photo → new box, a folder photo → new folder; document heuristics in
  REFERENCE.md §Document Segmentation.
  With collection identification on, a local Process Files run detects and reads box and folder labels before
  review when the label model is available. Window proposals run before label confirmation and are recombined
  after label edits. Done accepts the flagged answers. Review All Pages or the separate Processing preference
  opens the full-batch skim.
- **Date tags (most important):** year `1968` or decade `1970s` (a decade only typed by hand; the LLM never emits it; written verbatim);
  month `MM Month`. Date undetermined: estimate the year from surrounding documents, **never estimate the month**,
  always add `Date Uncertain`.
- **Typing a date:** each card has one Date field, read by ArchiveCore `DateFieldEntry.archiveDate`. Its help
  gives historical examples (`44 BCE`, `14 CE`, `1775..1783`). Early years and intervals travel as one date
  through review, recovery, and filing. Sent with is folded below the Date field. Unreadable text disables
  Save. The Mac Live Capture card accepts the same historical forms and still keeps ordinary dates at year
  or month precision. The dating route recognizes whole historical datelines within the collection’s configured bounds.
- **Subjects:** 2–6 per document, general but not too general. Keep Box and Folder as type tags. Leave Finder colours alone.
- **`Unread`** comes last on PDFs and exported originals in `.automatic`, `.autoDate` and `.human`.
  Pass `TaggingMode.stampsUnread` to the required `MacOSTagger.applyTags(stampUnread:)` argument (W16.cfg6-fu).
- **No tagging** marks label PDFs with Collection ID. For new runs, the retired copy-source preference reads as
  No tagging. Interrupted runs still decode their saved mode and copy tag names verbatim.
- **A refused Finder-tag write or a placeholder image page is REPORTED**, never swallowed by `try?` (W23.m5/h5-fu;
  `PROCESSFILES_TAGWARN_TEST=1`).
- **Quality** crosses the capture protocol as `Q1`–`Q3` (omitted = Unrated) and is written to Finder as that token.
- **API efficiency:** batch OCR results, reuse OCR text, one metadata call (prompts.md §11). Image passes: that call
  and dating on a gateway, optional local 8B dating, the local 8B item-field call (owner call 23; fresh Vision read).

## Live Capture rules (Primary Function 3)

- **The phone holds no API keys** (the Mac does OCR + tagging).
- **Never lose a photo.** A page is marked sent only after the Mac's durable ack. Every receiver, on every
  transport, goes through `CaptureSession.ingest(...)`: manifest written **before** the ack, idempotent on
  `(group, seq)`, ack only on a durable return; only then does the phone delete its sole copy.
  The phone queues each photo durably on disk with auto-retry and keeps captured items across a disconnect/Re-pair,
  re-uploading to the new endpoint. **The Mac deletes a Drive relay object only after durable receipt.**
- **"End segment" is the phone's only "done" action** — grouping and tags, never a gate on byte transfer. Tag
  cards appear only for *completed* segments; **Finish is drain-gated** on the phone's heartbeat.
- **The protocol and [`../SPEC/relay-object-format.md`](../SPEC/relay-object-format.md) change on all sides together.**
- **Drive relay** ([`ArchiveCapture/README-oauth.md`](ArchiveCapture/README-oauth.md)): ⚠️ the OAuth client IDs are
  **NOT in git** (gitignored `ArchiveCapture/local.properties`, `ArchiveCaptureiOS/Config/DriveLocal.xcconfig`); an
  unconfigured build still compiles. Scope `drive.file`; tokens and the Mac's `DriveClientSecret` live in the Keychain;
  the phone has no secret. **Mac and phone sign in to the same Google account**. Signing in on the Mac while
  Live Capture is running starts the Drive watcher and updates the pairing QR. The iPhone uses the relay only
  by an explicit Cloud choice. Detail: REFERENCE.md §"Bullets compacted in CLAUDE.md (doc-fix, 2026-11-25)".
- **Rejected transports (don't re-open):** personal hotspot, MultipeerConnectivity/AWDL, Bluetooth, AirDrop /
  Quick Share. No Mac-side transport picker (A5, removed as a footgun).
- **LAN security (accepted risk, 2026-07-18) & Finish-window rules:** plaintext HTTP + bearer token (do not re-promote LANSEC-5/6/7; QR-only pairing; untrusted Wi-Fi uses USB/Drive); `retryFailed` refuses Live retries during `isFinalizing`, sheet targets live on `LiveCaptureProcessor` (never view `@State`), `hasUnfiledWork`/`canFinish` stay separate, failure taxonomy is label-only. Full wording: REFERENCE.md §"Rules compacted from ArchiveProcessor/CLAUDE.md (W40.token-fix, 2026-12-03)".
- **Backup folder:** legacy staging is read in place, not migrated; launch pruning never removes a folder still holding a photo
  *or* a `_processed` output.
- **Retries reproduce the immutable run/session backend** (W25.retry-backend): no provider/model picker; the one
  per-item retry sheet controls rotation; `rotationRetryTarget` stays in the finalization guard and cannot alter
  routing or credentials.

## Test Files
- `Test Files/` is gitignored — **no recovery via git**; a slimmed minimum (REFERENCE.md §Test Files).
- **Don't modify the surviving files or delete the ground-truth folders** (`Ground Truth Segmentation/`,
  `Collection Segmentation*/`) — they back the smoke/tier-2 tests. Create outputs only, never inside `Test Files/`.

## API Keys & LLM Calls
- **LLM/API calls are allowed and expected**; the constraint is **cost, not permission**.
- **Never store API keys in code or config files** — Keychain or user-provided at runtime only.
- Before any **paid** run: (1) a short test plan, (2) estimate the cost **and state it**, (3) an already-provisioned
  key (`$OCR_KEY` / Keychain). No per-item owner grant (`../AGENTS.md` §*Gating baseline*), but $7 of real money per
  piece of work is the ceiling without asking: if this run plus what the item has already spent would pass $7, ask
  first (unattended: in the Daemon Report; root `../CLAUDE.md`). Also ask if no key exists for that provider.
- Keep costs low: the cheapest capable model as `../ArchiveOCRBench/` currently measures it, the smallest
  input set that proves the behaviour.

## Concurrent / multi-agent development

**Worktree-first is mandatory** (root [`../CLAUDE.md`](../CLAUDE.md)). Quote paths (they contain a space). Run
`xcodegen generate` in each new worktree (`./bootstrap.sh` after a clone). Each worktree gets its own DerivedData:
```bash
xcodebuild -scheme ArchiveProcessor -configuration Debug -derivedDataPath ./build/DD build
(cd ../ArchiveCaptureiOS && xcodegen generate && \
 xcodebuild -scheme ArchiveCaptureiOS -destination 'generic/platform=iOS Simulator' -configuration Debug -derivedDataPath ./build/DD build)
```
`-derivedDataPath` does **not** isolate the shared user-level Clang cache (`CACHE_ROOT`).

**Ownership lanes** (one instance per lane): Android `ArchiveCapture/`; iPhone `ArchiveCaptureiOS/` (Swift 5;
gate step `ios-build`); macOS OCR core `Sources/ArchiveProcessor/{OCR, Models, Capture, Net}`; macOS Views +
Tagging `{Views, Tagging}`.

**Shared hotspots (coordinate across lanes):**
- **`Models/ProviderModels.swift` enums** (`LLMProvider`, `ThinkingLevel`, `DocumentClassification`,
  `TaggingMode`, `RotationMode`) are `String`-backed and persisted: **never rename a case or change an explicit
  rawValue** (orphans saved settings); appending is safe. `LocalAgentConfig` is append-only (rides the run snapshot).
- **Phone↔Mac protocol:** `Net/CaptureServer.swift` ↔ both companions' `MacClient`, and
  `Net/RelayObjectFormat.swift` ↔ the phones' mirror (`scripts/test-relay-golden.sh` checks iOS). Change all sides
  together. Keep UIKit, AVFoundation and Photos out of iOS `Capture/CaptureQueue.swift`, `CaptureModels.swift` and
  `SessionStore.swift` (host-tested, `scripts/test-ios-capture-queue.sh`); an iOS queue fix adds its failing test
  to `HostTests/`.
- **The two `project.yml` files.**
- **`packages/ArchiveCore`:** `CoordinatedTagWriter` is the single Finder-tag write choke-point; no app calls
  `setResourceValue` directly. A change here is **Tier-2** and must build+test **all three** apps (Reader +
  Processor + Notes), plus `swift test` in `packages/ArchiveCore`. SPEC: `../SPEC/tag-format.md`.

**Rules:** never hand-edit `.pbxproj` (edit `project.yml` + `xcodegen generate`, also after clone and when adding
files, including in `ArchiveCaptureiOS/`); keep commits small and rebase often; build-verify before every commit.

**Code-structure rules** (REFERENCE.md §Project Structure, §Implementation map):
- `OCRProcessor` methods go in the matching per-area `OCRProcessor+<Area>.swift` extension (Pipeline, OCR, Tagging,
  ReviewFlows, WindowSegmentation, MixedPDFRecovery; types in `+Types.swift`). Keep them coarse: a new file only for a
  new pipeline area. **All stored properties stay in `OCRProcessor.swift`**.
- A move-only refactor follows REFERENCE.md §"Bullets compacted in CLAUDE.md (doc-fix, 2026-11-25)".
- `Tagging/` is Tier-2; `Segmentation/` writes nothing; `WindowPrompts.swift` is verbatim from bench; single sources (`DefaultsKeys`, `LLMModel.openaiModels`, `NetworkSession`, `ImageEncoding`); no Spotlight. Full rules: REFERENCE.md §"Rules compacted from ArchiveProcessor/CLAUDE.md (W40.token-fix, 2026-12-03)".

## Verification & review policy (no human in the loop)

No human reviewer or CI, irreplaceable data, real money: verification is **tiered by risk** (2026-07-04).

**Tier 1 — every commit:** clean build, **no new warnings** (`xcodegen generate` + `xcodebuild … build`); self-review
the diff (`/code-review`, or read it critically).

**Tier 2 — anything with no undo, any diff size:** a multi-agent *adversarial* review plus a targeted functional
test where feasible, for edits to `Capture/`, `Net/` (durability, protocol, crash-recovery/manifest); file-writing
tag/output code (`Tagging/MacOSTagger.swift`, PDF/image output, collection numbering that could **overwrite**
files); batch/manifest persistence; `@MainActor`/`Sendable`/actor isolation (`Capture/`/`Net/`: the
phone↔Mac E2E below).

**Tier 3 — before every release:** a multi-agent *find → refute* review of the whole diff since the last release,
plus a **live smoke test** if the OCR/tagging/PDF path changed. Release only when clean.

**Verify findings before acting:** a second agent tries to refute each (default "not a bug").

**Debug-only drivers & unit tests:** all `*TestDriver`/`*Contract`/test files sit whole in `#if DEBUG` (`scripts/lint-release-drivers.sh`); new non-UI tests go in `ArchiveProcessorTests` (`ProcessorCore`, scheme `ArchiveProcessorUnit`). Full rules: REFERENCE.md §"Rules compacted from ArchiveProcessor/CLAUDE.md (W40.token-fix, 2026-12-03)".

**Smoke tests** before pushing an OCR/pipeline change: `ArchiveProcessor/test-smoke.sh` (real pipeline, 2 tiny
images, a few cents; Keychain key never printed or persisted; scratch I/O only, never `Test Files/` or a real corpus);
`./test-smoke.sh archivecore|processor|reader|notes|all` (Suite root); `scripts/test-tier2.sh`.

**Visual:** XCUITest sees no pixels. UI runs off-screen in the VM: `ops/gui/vm-gui-runner.sh processor xcuitest|sighted`
($0; guest `mktemp` paths, no key, CLI login or real corpus). See `AGENTS.md` → *GUI verification*.

**Phone↔Mac E2E** (`scripts/E2E-PHONE-MAC.md`): `OCR_KEY=<key> caffeinate -di ArchiveProcessor/scripts/e2e-phone-mac.sh`
(a few cents): the Tier-2 gate for `Capture/`/`Net/`, **not** per-commit. Auto-finalize is gated on
`LIVECAPTURE_TESTOUT`, never the real corpus. Mac free + awake, prerequisites, pairing (never USB): REFERENCE.md
§Verification & review policy.

**Cadence:** push often (Tier-1, plus Tier-2 where it applies); release rarely, behind the Tier-3 review.

## Releasing (macOS DMG + GitHub release)

- Combined Suite DMG (`suite-vMAJOR.MINOR.PATCH`, `CFBundleShortVersionString` `"1.0"`), signed with `"Archive Suite Dev"`, **⛔ no `get-task-allow` / `disable-library-validation` in Release**, call `/opt/homebrew/bin/gh`, never commit `.dmg`. Full rules & commands: REFERENCE.md §Releasing & §"Rules compacted from ArchiveProcessor/CLAUDE.md (W40.token-fix, 2026-12-03)".

## Reference (read on demand)

Every original section is in [`REFERENCE.md`](REFERENCE.md) under its original heading (Primary Function 1–3 and
subsections, File Input, OCR Output Format, Settings & Tools, Architecture Notes, Project Structure, the Implementation map); its
Background part holds the full wording of the sections and bullets compacted here. A rule stated there still binds.
