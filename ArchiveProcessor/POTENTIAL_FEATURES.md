# Potential Features

> Forward-looking backlog only. Items that have since shipped (custom OCR prompts, custom tag vocabularies, CSV vocabulary import, multi-page merging, Compare Models, completion notifications, redo-tagging, live-capture resume, the OpenAI-compatible gateway, the first-class OpenAI/ChatGPT provider, the Google Drive cloud-relay transport) have been removed from this list — see README.md for what ships today.

## High Priority

### Quality & Accuracy
- **Vertical Japanese and Chinese pages with Apple Vision** (queued: W50.rc-proc-vertical-cjk-warning, owner 2026-12-09, for 1.0) — Vision reads no vertical columns: on the 40 Meiji
  spreads of public stratum N7 it recovered 61 of 15,347 characters with Japanese named, and a rendered vertical
  column returned nothing while the same text set horizontally read exactly (W52.bench-lang-script-expand, 2026-12-08;
  `segbench-results/bench-corpus/ext-n7-apple-vision.md`). The wish: when Vision returns almost nothing on a page
  that is visibly dense with CJK columns, say so and suggest a vision-language reader, rather than leaving
  `No text returned by model.` as the only sign. First comparison: PaddleOCR-VL 1.6 on this Mac scored 75.11% NES on
  N7 and found all four search terms (`ext-n7-paddleocr-vl.md`, 2026-12-09); it is not an app reader, so which shipped
  reader to suggest still waits on scoring one of them on N7.

### Workflow
- **Queue system** — add files to a processing queue and process in the background (queued: W49.proc-run-queue behind nice-to-have, owner 2026-11-20)

## Medium Priority

- **Correspondence export (CMIF or a four-field CSV)** — the entity feature's sender, recipient, place and date fields exported for correspSearch (CMIF carries inferred marks) or as CSV; parked 2026-11-06 (Phase 4 of the processing review, owner: neither until a user asks). The sidecar fields are the same either way.

### Tagging Enhancements
- **Tag suggestions from nearby documents** — queued: W49.proc-nearby-subjects behind nice-to-have (owner, 2026-11-20, call 28) — use surrounding document context to improve tag accuracy
- **Tag editing UI** — closed (owner, 2026-11-20, call 28): covered by W40.tag-window-processor. — edit applied tags directly in the file pane without reprocessing
- **Bulk tag operations** — closed (owner, 2026-11-20, call 28): built in the Reader; W40.tag-rename-suite. — apply/remove tags across multiple files at once
  _(Hierarchical/nested tags removed 2026-07-15 — owner: out of scope; the flat Finder-tag vocabulary in
  `SPEC/tag-format.md` stays the contract.)_

### Document Processing
- **Handwriting recognition mode** — shipped (owner, 2026-11-20, call 28): Handwritten pages go to the handwriting reader. — specialized prompts and processing for handwritten documents
- **Table extraction** — queued: W49.proc-table-csv behind nice-to-have (owner, 2026-11-20, call 28) — detect and extract tabular data from documents into structured formats
- **Language detection** — shipped in W49.proc-vision-language-auto (owner, 2026-11-20, call 28). Clear the Apple Vision language field to detect the language on each page.
- **Newspaper/periodical layout analysis** — shipped (owner, 2026-11-20, call 28): region-by-region newspaper reading. — handle multi-column layouts, headlines, captions

### Collection Management
- **Collection-level metadata** — shipped (owner, 2026-11-20, call 28): the W47 containers. — assign metadata to entire collections, not just individual documents
  _(Nested collection hierarchy (Box > Folder > Document) removed 2026-07-15 — owner: out of scope. Reversed
  2026-10-21: the owner approved repository, collection, accession, series, box and folder as W47,
  `execution-plans/containers/00-plan.md`.)_

## Lower Priority

### Performance & Scale
- **Distributed batch processing** — declined (owner, 2026-11-20, call 28) — split large jobs across multiple API keys for faster throughput
- **Memory-efficient streaming** — declined (owner, 2026-11-20, call 28) — stream batch results instead of loading all into memory

### API & Extensibility
- **Offline local model support** — integrate with Ollama or llama.cpp for fully offline, on-device processing. _(The subscription-authed **Local Agent CLI** backend — Claude Code / Gemini / Codex, no API key — shipped in W13.cli-1…4; this line now covers only the distinct **offline/on-device** case.)_ ⚠️ **Apple Vision is a separate, already-queued item, not this one** — `SUITE_TODO.md` **W13.vision-1/-2** (owner, 2026-08-07). Vision is a pure OCR engine, so it transcribes but cannot classify/segment/tag; an offline **VLM** would do both. Don't close either line by shipping the other.
- **Plugin system** — declined (owner, 2026-11-20, call 28) — allow custom classification and tagging plugins
- **REST API server mode** — declined (owner, 2026-11-20, call 28) — run Archive Processor as a headless service for automation
- **Apple Shortcuts integration** — queued: W49.shortcuts-actions behind nice-to-have (owner, 2026-11-20, call 28) — expose processing actions via Shortcuts app

### Data & Analytics
- **Accuracy metrics** — declined (owner, 2026-11-20, call 28) — compare OCR results against ground truth files for benchmarking
- **Tag frequency analysis** — closed (owner, 2026-11-20, call 28): covered by W40.tag-window-core. — show most common tags, date distributions, subject clusters

---

## Live Capture — Wired Transport Without USB Debugging (feasibility)

The v3.2.0 Live Capture wired mode uses `adb reverse`, which requires **USB debugging** (Developer Options) + a per-computer adb authorization + `adb` on the Mac. That is fine for personal/small-scale use but **cannot ship in a wide-release app** — you can't ask general users to enable Developer Options and trust an RSA key. A normal Android app also cannot open a USB data channel to a host except through the sanctioned USB APIs, so "no debugging" means dropping adb entirely. Options, in order of practicality:

1. **Wi‑Fi instead of USB (easiest, wide-release-ready).** Already supported via QR/manual LAN pairing. For a broad release this is the pragmatic primary transport; wired becomes a power-user extra. Downside: needs a shared network (the reading-room problem).

2. **USB tethering (no Developer Options, but fragile on Macs).** The user toggles Settings → Hotspot & tethering → USB tethering, creating a real network link over the cable; the app does HTTP over it — no debugging/authorization. **But** Android tethering uses RNDIS, which modern Apple‑Silicon macOS does not support without a kernel driver (kexts are largely dead on current macOS). Some newer devices offer NCM (better macOS support) but it's inconsistent. Consumer-friendly on the phone, unreliable on the Mac today — not safe to ship.

3. **Android Open Accessory (AOA) — the proper wide-release wired path.** Android's sanctioned way for an app to talk to a USB *host* with no debugging/root. The Mac acts as USB host via **libusb** (pure user-space, no kext), sends AOA control requests to switch the phone into accessory mode, then bulk-transfers; the Android app implements the `UsbAccessory` side and gets a standard one-time "Allow this app to access the USB device?" prompt (not Developer Options). Distributable and robust, but real engineering: a custom framed protocol on both sides plus a libusb host embedded in the Mac app. Moderate-to-high effort.

**Bottom line:** feasible for wide release, but only by adding **AOA** (option 3) — a real project, not a flag. USB tethering (option 2) is too flaky on current Macs to rely on. Recommended posture for a broad release: make **Wi‑Fi the primary transport**, keep `adb reverse` as a documented power-user/dev option, and invest in **AOA** only if wired-for-everyone becomes a hard requirement.

---

## iOS on-device testing (deferred — long-term; needs an iPhone)
**Policy (owner 2026-07-08): iOS *development* continues near-term as normal, but all iOS *on-device
testing* is postponed to this long-term list** until an iPhone is available. Code + mock-test iOS freely;
just don't gate near-term work on device verification. Deferred device checks:
- **Drive-relay live E2E** — closed (owner, 2026-11-20, call 28): covered by W40.i4. — phone→Drive→Mac on a real iPhone (sign-in, single photo, multi-page segment +
  Mac tag card, Box/Folder markers, Finish), mirroring the verified Android run. (The OAuth *implementation*
  — `ASWebAuthenticationSession` — is tracked as near-term dev in `SUITE_TODO.md`; only its on-device
  verification lives here.)
- **Camera capture + full connect/capture UX** — closed (owner, 2026-11-20, call 28): covered by W40.i4. — the simulator has no camera, so real capture, pairing,
  and the LAN / USB / cloud transports can only be verified on a physical device.

---

## App-Store Distribution — Phase 4 (deferred)

The distribution initiative is complete through **Phase 3**: guided
BYO-key onboarding (Gemini + Mistral, both confirmed free with no card), and an **iPhone capture
companion** (`ArchiveCaptureiOS/`) alongside the Android one — the shipped story is documented in
README.md and CLAUDE.md. **Phase 4 — publishing the companion
apps to the App Store and Google Play — is intentionally deferred** and captured here for the future.

Phase 4 is mostly **owner (not Claude) work**, because it needs paid accounts, real hardware, and
signing identities Claude cannot access:

- **[USER] Apple:** — settled (owner, 2026-11-20, call 28): store publishing deferred until the Mac release route is settled. enroll in the Apple Developer Program ($99/yr); create the App ID, signing
  certificate, and provisioning profile; run the iOS companion on a physical iPhone to smoke-test the
  camera + LAN pairing (the simulator can't exercise the camera); archive and upload via Xcode /
  App Store Connect; complete the App Privacy questionnaire; submit for review.
- **[USER] Google:** — settled (owner, 2026-11-20, call 28): deferred with the Apple steps. create a Google Play Console account (one-time $25); generate an upload key and
  sign the Android app bundle (`.aab`); complete the Data Safety form; submit.
- **[USER] Assets:** — settled (owner, 2026-11-20, call 28): deferred with the store steps. capture screenshots / a short screen-recording of each companion for the store
  listings (Claude can't produce device screenshots of a live camera session).

What **Claude can draft on request** (no accounts needed): the privacy policy, the Play **Data
Safety** form answers, the Apple **App Privacy** "nutrition-label" answers, the store descriptions /
keywords, and the in-app BYO-key onboarding copy. Because neither companion holds API keys or sends
data anywhere except the user's own paired Mac over the LAN, the privacy story is simple (no data
collection / no third-party sharing) — which keeps the questionnaires short.

**Feasibility note:** every code artifact Phase 4 needs already exists and builds; the blockers are
purely account/identity/asset steps that require the owner. Nothing here needs new engineering unless
review feedback demands a change.

### Open decisions & logistics (migrated from the retired distribution plan)

- **Android `targetSdk` 36** — ✅ **DONE `8eb4ef4`** (toolchain upgrade + `targetSdk`/`compileSdk` 34→36, compiles clean; on-device smoke remains an owner tail). This unblocks the ~**2026-08-31** Play-update mandate; no further bump needed before submission.
- **Play closed-testing gate:** — settled (owner, 2026-11-20, call 28): deferred with the store steps. new personal Play Console accounts must run a **closed test with ≥12 testers for ≥14 days** before production access — plan for that lead time.
- **[D1] macOS distribution channel (UNDECIDED):** — settled (owner, 2026-11-20, call 28): decide when a public release is near. Mac App Store (free) vs. a notarized Developer-ID DMG. Today the Mac app ships as an owner-only, ad-hoc-signed DMG (see CLAUDE.md → Releasing).
- **iOS "minimal functionality" risk (App Store guidelines 2.1 / 4.2):** — settled (owner, 2026-11-20, call 28): deferred with the store steps. the companion is useless without the paired Mac, so the listing and first-run must clearly state the Mac-app dependency.
- **[D3] first-run wizard behavior:** — settled (owner, 2026-11-20, call 28): dismissible in the shipped app. forced vs. dismissible banner — verify against the shipped `ContentView` first-run flow before treating as open.
- **Provider caveats to keep in the in-app copy:** — shipped (owner, 2026-11-20, call 28): in the key wizard and Settings. Gemini's free tier may train on inputs and requires the **paid** tier in the EEA/UK/CH (already handled by a locale pre-warn); free-tier rate limits are dynamic — keep copy provider-agnostic / user-refreshable rather than hardcoded.

## Maintainability / refactor backlog (deferred from the 2026-07-04 audit)

Behavior-preserving de-duplication/refactors surfaced by the maintainability audit but deferred because they
either consolidate copies that have already DRIFTED (so unifying is a behavior decision, not a safe merge),
touch the Tier-2 file-move/finalize path, or are large mechanical sweeps better done as one focused pass. Each
is safe to pick up individually; prove equivalence + build before/after. Item-by-item detail (file:line,
safety, verdict) is in audit run `wf_4373722d-e70`.

- ~~**Central `DefaultsKey` constants for the ~35 @AppStorage keys (flagship).**~~ **DONE** (2026-07-04):
  `Models/DefaultsKeys.swift` now defines all 37 durable-settings keys once and every `@AppStorage` / `forKey:`
  call site references it; values verified byte-identical to the originals so saved settings are preserved.
- ✅ **Shared provider text-completion client — SHIPPED `f1d2263` (suite-v1.2.0).** `OCR/LLMTextClient.swift` is the
  shared text-completion client; `TagGenerator` + `CollectionSegmenter` both delegate to it, each keeping its own
  maxTokens so request bodies stay byte-identical (the Mistral-signature drift was reconciled, not blind-merged).
  This shipped BEFORE the 2026-07-15 promotion re-listed it in error; SUITE_TODO reconciled `[x]` 2026-07-16.
- ✅ **Shared finalize/organize helpers — SHIPPED by W49.proc-unified-pipeline-1 (2026-11-25).** Every Process Files
  route's post-OCR tail is `runPostOCRStages` + `completeRun` (`OCR/OCRProcessor+PostOCRFinalizer.swift`);
  `scripts/check-pipeline-seam.sh` fails a copy.
- **Unify the box/folder color-retag logic** — closed (owner, 2026-11-20, call 28): the drift is fixed (one shared rule). across applyReviewEdits / updateClassification /
  applyDocumentReviewEdits (three copies that have slightly drifted — confirm the intended behavior first).
- ◐ **Smaller de-dups — PARTIALLY SHIPPED `f1d2263` (suite-v1.2.0).** — shipped (owner, 2026-11-20, call 28): the remainder shipped 2026-09-26. Already done in f1d2263 (do NOT redo):
  `highestLeadingNumber` (→ `Capture/CollectionNumbering.swift`), `monthTag`/`englishMonthNames` (→ `GeneratedTags`),
  `acceptedImageExtensions` (→ `ImageEncoding`), `GatewayConfig.fromDefaults()`, `liveProcessingMode` enum.
  REMAINING (~6): a shared transient-status friendly-message helper (4 OCR clients); `ThinkingLevel.budgetTokens`
  + the Anthropic max_tokens bump (4 clients — budgets differ by call type, KEEP that); a segment-JSON schema
  builder (2 sites); OCRResult `.with(...)` copy helpers; LLMRotationDetector.rotate → ImageEncoding.rotate;
  Gemini cancelBatch via the shared URL builder. **The REMAINDER is the near-term "de-dup sweep" item** in
  [`SUITE_TODO.md`](../SUITE_TODO.md) (re-scoped 2026-07-16).
- ✅ **Value decision — recent-years cap: SHIPPED 2026-07-16.** `f1d2263` had unified BOTH companions at **6**
  (iOS was 5→6); per the **owner's 2026-07-15 decision to cap at 5**, both are now **5** (iOS `prefix(5)`, Android
  `take(5)`) — shipped as the SUITE_TODO Wave-12 "Cap recent years at 5" item.

### Shared `ArchiveCore` Swift package — ✅ SHIPPED (W0, 2026-07)
Both stages shipped in the W0 refactor (`49c0162`–`b90800f`) — this is done, kept here only as a record:
- ✅ **3a — read-only shared model.** `packages/ArchiveCore/` (SPM, UI-free) holds the shared read model —
  `DocumentTags` + facet parsing, `PDFFormatStatus`, `TagSimilarity`, `DuplicateNames`, `FileLink`,
  `CopyTextCleaner`, links/thumbnails; both apps depend on it via local-package wiring in each `project.yml`.
- ✅ **3b — unified audited write path.** `ArchiveCore/Tags/TagWrite.swift`'s `CoordinatedTagWriter` unifies the
  audited write surface (trustworthy-read guard §3, verify-by-re-read multiset+label §8, inverse-delta undo);
  Reader's `TagWriter` and Processor's `MacOSTagger` both delegate to it, so the safety-critical tag code can no
  longer drift. The Reader Prime Directive + Processor Tier-2 guarantees are preserved.

### ✅ Live Capture output-folder control — SHIPPED `782dfdd` (suite-v1.2.0)
LiveCaptureView has the picker (`chooseOutputFolder()` + NSOpenPanel), Choose button, current-destination row,
`?` help, and gray-out — unified on `DefaultsKeys.outputDirectory` (same as Process Files). This shipped BEFORE
the 2026-07-15 promotion re-listed it in error; SUITE_TODO reconciled `[x]` 2026-07-16. (Residual owner call: the
shipped default is Downloads-if-unset; the promoted wish said "not Downloads" — deferred to the owner.)

### ✅ Phone "Finish" button — DECIDED 2026-07-15: remove it
Found 2026-07-06 that the phone "Finish" (`CaptureViewModel.finishSession()` → `POST /session/complete`) is
near-useless and misleading — the Mac handler only sets a status string, it does **not** start finalize.
**Owner decided 2026-07-15: option (c) — remove the button** from both companions (keep the harmless Mac
`/session/complete` route so older companions still work). Now a near-term item in
[`SUITE_TODO.md`](../SUITE_TODO.md). **End segment** stays the phone's only "done" action.
