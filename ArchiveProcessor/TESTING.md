# Archive Processor — Test Plan

How we verify the whole app actually works, end to end. There is **no CI and no human reviewer**, the
app writes **irreplaceable data** and **spends real money**, so testing is deliberate and tiered by what
can run **unattended** vs. what needs **eyes on the GUI**.

Three tiers:

| Tier | What | Interaction | Cost | Where |
|---|---|---|---|---|
| **1 · Smoke** | build + launch + real OCR to each provider | **none — runs while you're away** | ~free (2 imgs, cheapest models) | `scripts/test-smoke.sh` |
| **2 · GUI functional** | every feature, driven through the UI, incl. full OCR runs | manual (you click) or Claude-driven | low, bounded (see budget) | this doc, §2 |
| **3 · Release** | adversarial review of the whole diff + live smoke | per `CLAUDE.md` Tier-3 | as needed | pre-DMG only |

**Cost rule (always):** cheapest capable model for tests — `gemini-2.5-flash-lite` for vision OCR,
`mistral-ocr-latest` for OCR, `claude-sonnet-4-6` only if Anthropic must be exercised. Smallest input
set that proves the behavior. A full run below is ≤ ~40 images unless you opt into more.

---

## Tier 1 — Unattended smoke (`test-smoke.sh`)

From the Suite root, run the build and smoke outside the Codex sandbox.
The script acquires the shared heavy-work lock.

```bash
bash ArchiveProcessor/test-smoke.sh
```

If `security` prompts for the Keychain, stop the smoke run and first run
`../ops/autonomous/fix-keychain-access.sh` from `ArchiveProcessor/` (or `./ops/autonomous/fix-keychain-access.sh`
from the Suite root). Clicking **Always Allow** on that command-line
prompt does not repair its partition list. After the repair, launch the Processor and allow access for every
provider item it asks about: Settings reads credentials eagerly, so an unseeded machine can show roughly six
prompts. Then the smoke run is genuinely unattended; re-run the repair after rotating or adding a provider key.

The smoke builds Debug and drives the real Process Files pipeline headlessly through OCR,
segmentation, automatic tagging, and PDF filing. It uses Gemini 2.5 Flash Lite on two disposable
images. A worktree without Test Files generates two tiny text images. The smoke requires its
completion marker, two successful manifest rows, and one filed PDF per input.

The driver puts its recovery journals beside its scratch output, and cleanup stops the captured
test process and removes its scratch directory. The output names the app and build logs under
`.maintenance/test-results/`.

**Keys:** stored in Keychain under service `com.archiveprocessor.app`, account = provider name
(`Gemini`, `Mistral`, `Anthropic`, `Gateway`). The script reads them at runtime and **never prints
them**; no key is ever written into this repo.

---

## Tier 2A — Automated pipeline test (`scripts/test-tier2.sh`) — unattended

Drives the **real Process Files pipeline** (OCR → segmentation → tagging → PDF) end-to-end with **no
clicking**, via a headless hook built into the app (`Capture/ProcessFilesTestDriver.swift`, gated by
`PROCESSFILES_TESTMODE=1`, inert in normal use). Run it and walk away:

```bash
./scripts/test-tier2.sh
```

**How it works (and why it's built this way):**
- The hook drives a **private, unobserved `OCRProcessor`** (no SwiftUI view watches it) — otherwise the
  pipeline's rapid `@Published` churn re-evaluates the main view and trips a **Swift-6
  `swift_task_isCurrentExecutor` crash** in the view graph. Unobserved = identical pipeline, no UI, no crash.
- A concurrent **auto-pilot** answers every review gate the way a human clicking "Continue" would
  (accepting the LLM's segmentation/tagging proposals), so it runs fully unattended.
- The app writes only a `TEST_DONE.txt` marker + a small `manifest.tsv` (per-file classification +
  status). **All PDF / Finder-tag / catalogue companion verification is done externally** by `scripts/tier2_assert.py`
  reading the run dir *after* the app exits. Finder tags come from `scripts/finder_tags.py`, which reads the
  `com.apple.metadata:_kMDItemUserTags` **xattr** directly — shared with `scripts/assert_mac.py` since
  `W26.oracle`, and verified by `./scripts/test-finder-tags.sh` (~2 s, no key, no app build). That proof also
  runs `tier2_assert.py` in every tagging mode against a hand-written scratch manifest whose xattr read is
  deliberately unreadable: the Process Files oracle must fail closed and name the blind read, never pass as
  though tags were verified absent, while a verified-absent xattr remains valid for `none`
  (`W26.oracle-fu1`).
  ⚠️ **The parenthetical that used to sit here — *"reading tags in-process contends with Spotlight and
  wedges"* — is an UNVERIFIED rationale for this whole out-of-process architecture, and is flagged as
  `execution-plans/despotlight.md` §"Site 8" rather than acted on.** No tag read on this path has ever gone
  through Spotlight: `tier2_assert.py` has always used the xattr, and `TagReading.read` uses
  `url.resourceValues`. The likelier cause is the main-actor context named two bullets up. Do not delete this
  architecture on the strength of that, and do not restate the Spotlight claim as fact.
  ⚠️ **`pypdf` is installed only for the Homebrew `python3`** (pypdf 6.7.5, measured 2026-10-21; on 2026-08-06
  it was missing altogether). `test-tier2.sh` calls `python3` from `PATH`, so it finds pypdf only when
  `/opt/homebrew/bin` comes before `/usr/bin`; the system `/usr/bin/python3` has no pypdf. Without it
  `tier2_assert.py` makes a **hard failure** — *"pypdf not available — cannot verify PDF structure"* — so check
  `python3 -c 'import pypdf'` before blaming the app.
- Each case launches the app with env config, waits for the marker, kills the app, asserts, and cleans up
  the pipeline's `pending_run.json` resume-state so no stale "Resume Run" prompt is left behind.

**Env contract** (all read by the driver; the key is passed straight through, never written to Keychain):

| Var | Meaning |
|---|---|
| `PROCESSFILES_TESTMODE=1` | gate (inert otherwise) |
| `PROCESSFILES_TESTKEY` | API key |
| `PROCESSFILES_TESTIN` | input image folder |
| `PROCESSFILES_TESTOUT` | output root (refuses `Test Files/`; writes only a fresh `run-<epoch>/`) |
| `PROCESSFILES_TAGGING` | `automatic` \| `none` \| `copySource` (manual modes rejected — need human input) |
| `PROCESSFILES_MAXIMAGES` | image cap (default 8) · `PROCESSFILES_PROVIDER`/`_MODEL` · `PROCESSFILES_EXPORTORIGINALS=1` |
| `PROCESSFILES_TESTKEYFILE` | a file holding the key, instead of `PROCESSFILES_TESTKEY` (W40.d1: never on a command line) |
| `PROCESSFILES_GATEWAY_URL`/`_MODEL` | the gateway route, built as Process Files builds it; `_IN_PER_1M`/`_OUT_PER_1M` price it, `_UPSTREAM` names the image-token provider for the estimate. The key reaches every gateway call through `GatewayConfig.testKeyOverride` |
| `PROCESSFILES_METER=1` + `PROCESSFILES_CAP_USD` | required on the gateway route: the app's estimate goes to `estimate.txt` and a run estimated over the cap is refused; every request passes through a meter that reads the reply's `usage`, refuses to send unless spent plus the requests in flight stay inside the cap, stops after a reply it cannot price, and writes `spend.tsv` |

**What each mode verifies** (asserted from disk): every output is a **2-page PDF** with the `Extracted
text.` page-2 header; **`none`** → no tags; **`copySource`** → source tags copied, no `Unread`;
**`automatic`** → date (`YYYY` + `M Month`) + 2–6 subjects, box → the `Box` token and no colour label, folder → the
`Folder` token and no colour label (SPEC §Item type: the colour is the user's choice, none by default),
**`Unread` stamped last**, catalogue companion per PDF; and **segmentation classification vs the
`Ground Truth Segmentation/*/…csv`** (reported as a match rate). Cost: cheapest models + small caps ≈ cents.

The default suite runs `none` + `copySource` + `automatic` across the Dean and RG-165 ground-truth sets
plus a dual-output (`exportOriginals`) case. Add lines / raise `MAXIMAGES` for a larger confidence run.

**The W40.d1 journey (`scripts/journey-bulk-ocr.sh`)** runs the same driver on a whole rehearsal box in the Tart VM
(`PROCESSOR_JOURNEY=bulkocr ops/gui/vm-gui-runner.sh processor xcuitest`, `BulkOCRJourneyUITests`), never on this
Mac's screen. `scripts/journey_bulk_ocr_check.py` checks every PDF with `qpdf --check` and `pdfcpu validate`,
reads the page-2 header, and matches each catalogue companion to the embedded PDF identity. It checks document
ownership, generated fields and the absence of Finder tags on both the guest and host copies. It scores
the split into documents against the box's truth CSV. Pass `--legacy-finder-tags` to the checker for archived
outputs that still use Finder tags. `--route gateway --paid` is the paid journey (Gemini 3.7 Flash
on the Stanford gateway; cap $5 by default, never above $7). `--route fake` is the same route for $0 against
`scripts/fake_gateway.py` in the guest, which refuses a wrong key and can inflate usage to test the cap. Apple
Vision cannot be the free route: it fails inside the macOS 27.2 guest (`KNOWN_ISSUES.md`).

**The W40.d2 journey (`scripts/journey-review-dialogs.sh`)** is the review dialogs by hand, in the VM
(`PROCESSOR_JOURNEY=reviews`, `ReviewDialogsJourneyUITests`, $0): the real window and Start on six rehearsal photos
(DEBUG `-APUITestInputImages`), read by `scripts/fake_local_agent.py`, a stand-in `claude` CLI on the Local Agent
backend that proposes New Document and upright for every photo. It answers Review rotation, the per-page review, the
box/folder confirmation and the final review (Automatic tagging), then Segment & Tag (Manual tagging), and reads every
PDF and tag xattr back against the choices. Its two `XCTExpectFailure`s name the fix items for known defects.

---

## Tier 2B — GUI functional checklist (manual; the interactive UI itself)

Tier 2A covers the pipeline headlessly. This checklist covers the things that **only exist in the live
UI** (and so aren't exercised headless): the review *dialogs* themselves, the cost estimator, Settings
controls + help popovers + gray-out, the Tools tab, rotation review, error dialogs, gateway, and custom
models. Drive the app by hand (`./launch.sh`). Each row: **do → expect**; note failures in `KNOWN_ISSUES.md`.

**Suggested inputs (never modified — outputs only):**
- **Small OCR set** — 3–4 images from `Test Files/Herrnstein/` (text-heavy letters).
- **Segmentation set** — `Test Files/Ground Truth Segmentation/Herrnstein/` (has known boundaries +
  a `test_results/` ground truth to compare the app's box/folder/start/continuation calls against).
- **Mixed collection** — one folder under `Test Files/` that includes a box photo and a folder photo
  (to exercise Red/Purple + `Unread`-last).
- **PDF set** — a handful of the 40 `*.pdf` in `Test Files/DeaverLLM/` (pre-OCR'd / re-OCR path); the folder
  was slimmed to a minimum on 2026-07-18 (`CLAUDE.md` §Test Files), so the 586 PDFs this line once counted are gone.

### 2.0 Launch & shell
- [ ] `./launch.sh` builds-if-stale and brings up the window (confirm `pgrep -x ArchiveProcessor`).
- [ ] The three areas are reachable: **Process Files**, **Live Capture**, **Tools**; **Settings** opens with ⌘,.
- [ ] No console crash/exception on launch; window renders (not blank).

### 2.1 Settings (⌘,) — every control, help, and gray-out
Per the project convention, **every setting has a `?` help popover and grays out when irrelevant.**
- [ ] **Provider** dropdown lists Anthropic / Gemini / Mistral / OpenAI / OpenRouter (Apple Vision, the API Gateway and the Local CLI Agent are chosen in the **OCR backend** picker); **Model** dropdown updates to that provider's built-ins (Gemini defaults to `gemini-3.8-flash`, OpenAI to `gpt-5.4-mini`).
- [ ] **Thinking level** (Low/High) shows only for models that support it; grayed/hidden otherwise.
- [ ] **API keys**: one field per provider (Anthropic, Gemini, Mistral, OpenAI, OpenRouter, plus Gateway when **Use gateway** is on); entering a key persists to Keychain; masked; not echoed.
- [ ] **Use gateway** toggle: ON reveals base URL / model ID / Gateway key and **grays out** batch (unsupported on gateway path); **Detect rotation** stays enabled; a remote gateway's rotation calls ask Gemini 3.7 Flash, a model on this Mac falls back to local Vision; OFF hides them.
- [ ] **Manage custom models…** adds an extra Anthropic/Gemini model ID; it then appears in the Model dropdown; persists across relaunch.
- [ ] **Input resolution** control present + `?` popover; **Batch** toggle present + `?`; **Rotation mode** present + `?`.
- [ ] **Tagging options** + **Live-capture mode** (Stage for later / Process live) present + `?`.
- [ ] Each control's `?` popover opens with a real explanation (spot-check 5+).
- [ ] **Pinned cost-estimate pane** shows a 1,000-file estimate and updates when provider/model/batch change.

### 2.2 Cost estimator (Process Files)
- [ ] Add files → estimate appears; with **Batch** on (direct provider, not pre-OCRed input) **standard vs batch** shown side by side; with Batch off, standard only.
- [ ] Estimate updates as files are added/removed and when the model changes.
- [ ] Batch price is visibly lower than standard.

### 2.3 File input
- [ ] **Drag-and-drop** images onto the window adds them.
- [ ] **File selection button** opens the standard macOS open panel; adds selection.
- [ ] Accepts JPEG, PNG, TIFF, HEIC; rejects/ignores unsupported types gracefully.

### 2.4 Process Files — full run (the core; **full OCR**)
Use the **small OCR set** (3–4 Herrnstein images), provider **Gemini**, model **gemini-2.5-flash-lite**,
tagging mode **Automatic**, an output folder in the scratchpad (not inside `Test Files/`).
- [ ] Start processing → progress advances; multiple workers run concurrently (fast).
- [ ] **Segmentation review** appears; boundaries are sensible (box=new box, folder=new folder, letters split by To/From/signature).
- [ ] **Tagging review** appears; each doc has Year + `MM Month`, 2–6 subjects; undeterminable date → year estimated + `Date Uncertain`, month never guessed.
- [ ] Each input image produces one PDF and its `<PDF filename>.archivesuite.json` companion in the output folder.
  The PDF's embedded file and content-revision IDs match those in the companion.
- [ ] **Page 1** = the original image full-page.
- [ ] **Page 2** = header `Extracted text.`, subheader `[Provider] · [Model] · [D Month YYYY]`, then the body; **all text on a single tall page** (never overflows to page 3).
- [ ] macOS Finder **tags applied**: year, month, subjects; **box photo → Red**, **folder photo → Purple**; **`Unread` present and applied last**.
- [ ] With **Write a processing log file** on in Settings (off by default), `ArchiveProcessor_Log_<timestamp>.txt` lists each failed input by full source path with its own reason. Two failed files with the same name in different folders count as two.

### 2.5 Tagging modes
For each mode, run 2 images and verify behavior (esp. the **`Unread`-last** rule):
- [ ] **Automatic** — full segmentation + date + subjects; `Unread` stamped last.
- [ ] **Auto date** — dates auto, subjects entered by you, segmentation per the chosen **Segmentation approach** (the old "Auto date + manual seg" is now Auto date with approach Manual); `Unread` stamped.
- [ ] **Human** — you supply tags via the review UI; `Unread` stamped.
- [ ] **No tagging** — PDFs produced, **no tags written, no `Unread`**.
- [ ] **Retired copy-source preference** — new runs behave as **No tagging** even if inputs carry Finder tags. A resumed run with a recorded copy-source mode still copies tags without stamping `Unread`.

### 2.6 Document segmentation accuracy
Run `Test Files/Ground Truth Segmentation/Herrnstein/` and compare the app's box/folder/Document-Start/
Continuation calls to that folder's `test_results/` ground truth.
- [ ] Box photos → new box (Red); folder photos → new folder (Purple).
- [ ] Letters/memos/articles split at headline / To-From / signature / title.
- [ ] Continuation pages stay attached to their Document Start (not split).
- [ ] Note the match rate vs. ground truth in the run log.

### 2.7 Rotation review
- [ ] With rotation enabled, sideways/upside-down scans are corrected in output. With **Review rotation** on as well, a separate rotation pass (radio buttons + `[`/`]`) appears before the segmentation review. Gateway, Local Agent and Mistral runs use local Vision for detection.

### 2.8 Batch mode
- [ ] Enable **Batch**; submit a small run → app reports it's submitted for batch (lower cost, longer turnaround); results land when ready; batch log correct.

### 2.9 Pre-OCR'd / PDF input
- [ ] Feed a PDF from `Test Files/*.pdf`; the app handles it (re-OCR or passthrough per design) without collision/overwrite of the input.

### 2.10 Gateway (OpenAI-compatible) — *only if you have an endpoint*
- [ ] Turn on **Use gateway**, set base URL + model + Gateway key, run 1 image → OCR returns via the gateway; batch disabled, and rotation (if on) detected by local Vision rather than the LLM.

### 2.11 Custom models
- [ ] Add a custom Gemini model ID, select it, run 1 image → it's used (visible in the page-2 subheader).

### 2.12 Tools tab
- [ ] **Compare Models** — run 1 image across 2 cheap models; side-by-side diff renders.
- [ ] **Test Resolution** — runs `performResolutionTestCall` at 10, 20, 40, 60, 80 and 100%; shows each reading's text, a similarity badge and a word diff against full size (no cost figure); adopting one sets the resolution. Disabled with no API key.
- [ ] **Processing History** — lists past Process Files runs with provider/model, file counts and estimated cost.

### 2.13 Error handling & resilience
- [ ] **Bad key** → clear error, no crash, no silent empty PDFs.
- [ ] **Gemini "Recitation"** (feed a page of clearly copyrighted text) → page 2 shows `No text returned…` with the `Recitation` reason.
- [ ] **No text returned** → `No text returned by model.` + reason; file listed in the log (with **Write a processing log file** on).
- [ ] **Network drop mid-run** → surfaced + retry/resume, not a lost file or a corrupt PDF.
- [ ] **Interrupt a batch** partway → no half-written/overwritten outputs; safe to re-run.

### 2.14 Full OCR sweep (the "fully test it" pass, cost-bounded)
- [ ] Run **~30–40 images** spanning several `Test Files` collections through Automatic + Gemini
  `gemini-2.5-flash-lite`. Confirm: all produce PDFs, page-2 formatting holds on long transcriptions,
  tags look right across document types, no crashes, batch log accounts for every non-text file.
  Record wall-clock + rough cost in `.maintenance/test-results/`.

**Tier-2 cost budget:** ~50–80 cheap vision/OCR calls total across §2.4–2.14 ≈ well under a dollar on
`gemini-2.5-flash-lite` / `mistral-ocr-latest`. Stay on the cheap models unless a bug needs a stronger one.

---

## Tier 2C — Live Capture relay/cloud transport (`scripts/test-{filerelay,relay-golden,relay-fuzz,relay-transport,drive-*}.sh`)

The cloud-transport work (USB local relay + **Google Drive cloud relay**, the `RelayObjectStore` /
`FileRelayReceiver` seam) has its own Tier-2 scripts. Each launches the built app (or a standalone
`swiftc` compile of the real relay sources) with a headless env-gated driver, waits for its `DONE.txt`,
and asserts the emitted `results.json` externally via `scripts/relay_assert.py` (mirrors `tier2_assert.py`).
Most are **key-free / \$0 / offline**; only the live one touches Google:

- **`test-filerelay.sh`** — key-free. Drives `FileRelayReceiver.scanOnce()` (the offline shared-directory
  cloud stand-in) through the never-lose-a-photo invariants + the object-format amendments (A1–A11) against
  a temp relay dir — no OCR, no key, no network.
- **`test-relay-golden.sh`** — key-free. Cross-platform format guard (A7/A8): each platform's
  `RelayObjectFormat` must emit **byte-identical** canonical JSON to the committed golden in
  `SPEC/relay-golden/` (checks iOS via `swiftc` + Android via plain-JVM JUnit) — catches any
  Swift↔Kotlin escaping / key-order / hex-case drift.
- **`test-relay-fuzz.sh`** — key-free, in the health gate (W40.e6). Seeded fuzz and round-trip properties
  of the Mac and iOS `RelayObjectFormat` (each compiled standalone from `scripts/relay-fuzz/main.swift`):
  `parse(canonicalJSON(m)) == m` for random string maps, every encoder field and fingerprint reads back,
  20,000 truncated / bit-flipped / spliced / deeply nested bodies parse or refuse without crashing, names
  read back as their identity, and both platforms emit identical bytes for 4,000 seeded objects. Also fails
  on a dropped leading U+FEFF, a boolean read as a number, and a non-canonical seq in a name
  (`W40.fix-processor-relay-parse-lenient`, once printed as `KNOWN`).
- **`test-relay-transport.sh`** — key-free. The phone-side never-lose contract of the iOS
  `FileRelayTransport`: a photo is only considered sent once a matching receipt comes back, never on a
  write alone.
- **`test-drive-store.sh`** — key-free. Compiles the real `RelayObjectFormat` + `DriveClient` +
  `DriveObjectStore` against a **mock** Drive HTTP seam (no network/OAuth); asserts name→fileId mapping,
  idempotent overwrite, list-filtering, quarantine, and per-object delete.
- **`test-drive-transport.sh`** — key-free. Compiles the real iOS `DriveRelayTransport` against a mock
  Drive; asserts `postPhoto` returns true **only** after a matching receipt appears (never on a write
  alone) and rejects stale-fingerprint / wrong-epoch acks.
- **`test-drive-live.sh`** — **owner-gated; needs a real Drive account + OAuth** (`drive.file` token in
  `$DRIVE_ACCESS_TOKEN`). The one thing the mocks can't cover: a create/list/read/overwrite/quarantine/
  delete round-trip against **live** Google Drive in a throwaway folder, then deletes everything it created.

---

## Tier 2D — headless `$0` regression drivers (key-free, no network, no GUI)

**Read this section before writing a new test.** These are the cheapest and most-used suites in the
Processor — and until 2026-07-31 they were the least discoverable, because this file indexed Tiers 1/2A/2B/2C
and none of them. Each is a standalone shell driver that compiles or drives the *real* sources headlessly,
asserts externally, and needs no API key, no network and no window. Nothing here touches a real corpus.

Run one directly: `ArchiveProcessor/scripts/<name>.sh`. They are the right home for any invariant that does
not need pixels — which, given the Processor has **no unit-test target** (`project.yml` declares only the
`ArchiveProcessorUITests` UI bundle, run off-screen in the VM by `ops/gui/vm-gui-runner.sh processor xcuitest`, and
none of its tests starts a run), is where nearly all of its coverage lives.

App-driving scripts share `scripts/test-child.sh` (W40.processor-test-term-mask). After creating scratch,
source it and call `processor_test_init "$work"` (`unlock` as a second argument for immutable fixtures).
Launch with `TEST_FLAG=1 … processor_test_start pid "$bin"` without a trailing `&`; it captures the
direct child and unblocks only its inherited TERM mask. EXIT stops every registered child with TERM,
then KILL after about five seconds if needed, checks ownership and reaps it before removing scratch.
Failed shutdown fails the run and keeps scratch; an existing failure status survives cleanup. Scripts
that keep their outputs call `processor_test_init` without a directory. Never use app-name `pkill`.
The outer `test-smoke.sh` and `e2e-phone-mac.sh` retain their separately proven owned-child teardown.
Keep keys in the temporary environment assignments before the function, never in command arguments.

The four long-running report drivers (`test-recovery.sh`, `test-manifest-persistence.sh`,
`test-merge-safety.sh`, and `test-batch-resume.sh`) share one bounded report waiter: 180 seconds for the
three former 60-second waits, and the batch-resume driver's existing 300 seconds for its 80-Stop sweep. Each
logs every completed check, so a missing report now identifies the elapsed time, completed-check count, and
last check seen; an early app exit is reported separately from a true timeout. This is diagnostic-only: their
existing scratch, key-free, no-network execution remains unchanged.

**Live Capture data safety**
- **`test-recovery.sh`** — the DATA-SAFETY invariants: confirm-before-delete, keep-on-failed-backup, and the
  recovered-photo hold. Its direct invocation uses `macOS/build/DD`; the free daemon gate injects its freshly
  built `macOS/build/gate-DD` app binary so this same synthetic launch probe also catches a pre-`main` abort.
  45 checks as of 2026-07-31.
- **`ArchiveProcessorUITests/ProcessorUITests/testFinishingScrimBlocksLiveCaptureKeyboardAndAccessibilityRoutes`**
  — off-screen VM GUI proof that the no-sheet finishing scrim renders over the real Live Capture panel while
  its underlying controls are accessibility-disabled. The DEBUG-only launch seam arms no receiver, OCR,
  finalization, network, input, or output; run it through `ops/gui/vm-gui-runner.sh processor xcuitest`.
- **`test-manifest-persistence.sh`** — manifest durability + completion acknowledgements: a session's record
  survives a crash, and an ack is only emitted once the write is durable. 86 checks as of 2026-07-31.
- **`test-network-session.sh`** — paid-POST retry safety and limiter cancellation accounting, injected so no
  request leaves the machine. 7 checks as of 2026-07-31. **This is the suite that proves a retry cannot
  double-charge you.**
- **`test-usbmux-bridge.sh`** — the iPhone cable route's Mac end (`USBMuxBridge`) against
  `scripts/fake-usbmuxd.py`, with the driver playing the phone: the codec (48628 sent as 0xF4BD), the pool of
  four and its top-up, the `AC1` handshake (right, silent, wrong hello, another Mac's pairing), a reply the
  server closes at once arriving whole, idle expiry with no EOF, refused `Connect`, detach, and the cable's own
  failed-auth throttle key on a real `CaptureServer`. Loopback only, no phone, ~45 s. In the health gate.
- **`e2e-phone-mac.sh --ios --cable`** — the whole iPhone cable route: the real app in the headless simulator, its
  relay and tunnels, the fake usbmuxd, the real bridge and server, OCR and finalize (`scripts/E2E-PHONE-MAC.md`).
  Not in the health gate (needs a Gemini key and the simulator runtime).
- **`usbmux-probe.sh`** — read-only check that the real `/var/run/usbmuxd` still speaks the private protocol
  the cable route uses (`ListDevices`, `ReadBUID`, `Listen`, `Connect` → BadDevice); no phone, ~50 ms. In the
  health gate.

**Process Files pipeline**
- **`test-retry-backend.sh`** — retry backend-lock contract: the real Process Files retry seam runs against
  an injected no-network HTTP transport and committed fake Local Agent CLI. It proves direct, gateway-only,
  and Local Agent retries keep the immutable run snapshot despite contradictory mutable Settings, and checks
  the generated PDF provenance too. No API key, network, corpus, or spend. Its `RETRY_BACKEND_TEST` flag is
  one of those `NetworkSession.activeTestTransport` honours; without it the stub went unused and the direct
  retry waited on the wire (`W25.retry-backend-fu1`), so the driver now fails at once if the seam is
  inactive. A free gate step (`processor-retry-backend`) runs it on the gate-DD binary.
- **`test-ocr-page-guidance.sh`** — W41.app-ocr-hierarchy: the "what reads which pages best" note under the
  Settings model picker. Checks every figure in `segbench-results/ocr-page-guidance.json` against the bench result
  file it names (NES and page count), then the table's own checks (best first, NES in range, every `app_model` a
  built-in id), the lines as the user reads them, and a render guard that the note draws offscreen. No Keychain
  read, no window.
- **`test-openrouter.sh`** — W41.app-openrouter: the OpenRouter provider through the real clients over the no-wire
  seam (`OPENROUTER_TEST`, one of the flags `NetworkSession.activeTestTransport` honours; the driver stops if the
  seam is inactive). The catalog (ids, pinned provider, precision, prices), the request on the wire for OCR and
  text calls (provider order, fallbacks off as a JSON false, quantizations, max_price, temperature, reasoning,
  max_tokens), no client for an uncatalogued model, failed-page handling (in-body errors, finish_reason
  error/length, empty text answers, HTTP errors keeping OpenRouter's message), and (section 8, W41.app-openrouter-any)
  the makers' routes: the id mapping for every measured Gemini and GPT model, their request (maker pinned, no
  quantizations, `require_parameters`, OpenAI's no temperature and `detail: high`, the user's High), Gemini's refusals
  through OpenRouter read as `Recitation` and sent to the second reader, the listing's AI Studio row, the price and
  tokens of the maker, the sheet and Re-OCR rows and the key interview with only an OpenRouter key; the estimate against what the panel
  paid, the GLM segmentation approach (options.json figures, the window request, its error mapping), and (section 9,
  W41.app-openrouter-unmeasured) the listing's image filter and prices, the unpinned request (`data_collection` deny,
  `max_price` at the estimate's price, the user's reasoning level), a typed id priced or unpriced, and pricing fixed
  when offered, and (section 10, W41.app-openrouter-claude) Claude Sonnet 5.5: the Anthropic list and its price, the
  maker route's body and pin, its Settings note, listed once ahead of the listing's Claude models, the solver and Re-OCR
  with only an OpenRouter key reaching both Claude rows, its windows' request through OpenRouter (not the mix's), and
  the Anthropic key's adaptive thinking. No key,
  network, corpus, or spend; not in the health gate.
- **`live-openrouter.sh`** — PAID (about $0.03): each catalog model reads two synthetic pages through the real
  Process Files pipeline (`ProcessFilesTestDriver`, `PROCESSFILES_PROVIDER=OpenRouter`); asserts success, the PDF
  header naming the pinned route, and Finder tags. Without `--paid` it prints the estimate. `test-segmentation-proof.sh
  --paid --runs glm:key` is the segmentation counterpart (~$0.02; checks only Z.AI answered).
- **`test-page-reader.sh`** — W42.int-s2: every provider's journey (`performOCRCall` for each `LLMProvider`, the
  gateway and the Local Agent fake CLI; Apple Vision for real) on the two smoke pages must equal
  `scripts/page-reader-journeys.golden`, recorded before the `PageReader` protocol existed (re-record with `--record`
  only for a deliberate text change). Also each reader's route, timing and page price, the factory's precedence, no
  reader for an unpinned OpenRouter model, OpenRouter listing parsing (the pinned upstream's row only) and the refresh
  into a scratch defaults suite, then `check-page-reader-seam.sh`. `PAGEREADER_TEST`, no wire, $0.
- **`measure-output.sh <in-dir> <out-dir>`** — W42.int-s5: each image in a scratch folder (never the corpus) and a
  drawn memo page, read by Apple Vision and written as image-plus-text with the layer, with it unstraightened and with
  none; each read back through PDFKit with Finder tags, the layered ones merged; then Vision OCR 1.16.0's searchable
  PDF of the same files (build the baseline first with `packages/VisionOCRKit/Tools/build-tool.sh visionocr-pdf` from the suite root)
  for the size baseline, and veraPDF PDF/A-2b on every output. $0, no network; takes the heavy lock.
- **`live-page-reader.sh`** — PAID (about $0.003): reads OpenRouter's listing, states the cost of two pages at
  Qwen3-VL 235B's listed price before calling, reads the smoke pages through `PageReaders.reader`, and reports text,
  seconds, dollars and the key counter's spend. Without `--paid` it prints the bound.
- **`test-ocr-refusal.sh`** — W41.app-ocr-default: the default Gemini model and its prices, and the second
  reader for pages Gemini refuses, through the real `performOCRCall` over an injected transport: refusal codes
  that reach the second route and those that never do, the `secondReader` record and PDF header, fail-loud with
  no route, no auto-retry of an exhausted refusal, Tools diagnostics opting out, the batch parser's codes; and
  (W41.app-ocr-default-fu1) refused batch pages read once at collection, 3.8 Flash's thinking tokens in the
  estimate, second-reader pages and cost in the run history and summary. No API key, network, corpus, or spend.
- **`test-institutional-compute-import.sh`** — W41.app-institutional-compute: a mixed-cluster bulk folder written as `cluster_ocr.py bulk`
  writes it, through the real `performOCRCall` over an injected transport (`INSTITUTIONAL_COMPUTE_IMPORT_TEST`): pages matched by
  their bytes (two boxes' `001.jpg`, a renamed copy), hashless, invalid-hash, unnamed-cluster and escalated pages matching nothing, a matched page
  spending only the text-only call when classification is enabled, an import-only Process Files run making zero
  requests and keeping the imported text and provenance, an unmatched page read by the run's
  model, the gateway ignoring the import, the `ImportedReading` record and precision label, both institutions' PDF headers, separator/newline sanitizing, replaced-reader metadata rejected, the
  persisted result and the resume snapshot, plus the Reader’s real parser stripping the full long header. `INSTITUTIONAL_COMPUTE_IMPORT_ARTIFACTS=/tmp/<scratch>` saves a rendered
  PDF-header PNG to inspect. No API key, network, corpus, or spend; not in the health gate.
- **`scripts/segbench/institutional-compute/test_institutional_compute.py`** — offline synthetic-image/fake-server
  tests for bulk/resume provenance, layout reading, segmentation, cluster profiles, memory-based presets and
  Slurm submission. Run `python3 -m unittest test_institutional_compute` from the kit with its requirements
  installed. Both profiles dry-run without setup, Slurm or downloads, including paths containing spaces.
- **`test-rotation-rule.sh`** — W46.rotation-default: the agreement rule's verdicts, which backends call the gateway's rotation model and with what request (injected transport, no wire), the bundled PP-LCNet loading, the unsure page in the result, summary and history, and the gateway rotation estimates. Key-free.
- **`test-rotation-lcnet.sh`** — W46.rotation-default: the app's `RotationLCNet` against the bench's PaddleX answers on W46.rotation-routes' turns (fails under 98% equal), plus the free rule's counts. Free, headless; SKIPs without the bench cache.
- **`test-ocr-cascade.sh`** — W41.app-ocr-cascade: the cheap-first cascade through the real `performOCRCall` over an
  injected transport (`OCRCASCADE_TEST`): which failures escalate (cut off, unparsable, 500) and which never spend a
  second call (key errors, rate limits, overload, timeouts, transport, success), the `secondReader` record, cost and
  PDF header, fail-loud when the escalation route fails or has no key, no escalation off the direct route (gateway,
  Apple Vision, Tools), Gemini refusals falling through to the refusal readers without the cascade's route, Gemini
  as the escalation route, the opt-in Vision word-count check, a Stop, every client's `length`/`unparsable` codes
  (sync and batch), and the run snapshot. No API key, network, corpus, or spend; not in the health gate.
- **`test-ocr-page-kind.sh`** — W41.app-page-kind: each page's kind and the reader it chooses (`OCRPAGEKIND_TEST`).
  The bundled classifier weights, the kind → guide-pick routing (unsure, unknown, no key, the user's choice), the file
  list's plan (per-page and per-batch choices, PDFs left out), the estimate it moves, the real `performOCRCall` over an
  injected transport (a planned page reaches only its chosen provider, records kind/reader/prices, names it in the PDF
  header; unplanned, uncertain, keyless and gateway pages keep the run's model; the cascade still escalates a routed
  page), the run history, and a render guard. With the bench's private cache on this Mac it also classifies the
  bench's 184 labelled pages and checks the app calls the bench model's kind on its measured signals (ids and figures
  only; `PAGE_KIND_PARITY=0` skips). Section 10 checks the one list of kinds (W42.int-s3: the Finder tags, the
  newspaper rule's edges, the precedence, routing per kind, the header's Kind, the interview's lists). With the
  measure's lists on this Mac (`scripts/segbench/page_kinds.py list`) it also re-runs the per-kind measure on the
  owner's labelled pages and the newspaper truth pages and fails when any kind gets fewer pages right than
  `segbench-results/page-kinds.json` (several minutes; `PAGE_KIND_PIN=0` skips; reads the Zotero library and the
  caches, writes nothing). No API key, network, corpus write, or spend; not in the health gate.
- **`test-batch-resume.sh`** — batch/non-batch crash-resume manifests, **and** (W16.bat1) the three paid
  batch clients' provider **response-shape contract** — every status/result body shape Anthropic, Gemini and
  Mistral are accepted in, from literal fixtures through the pure parse seams in `BatchOCR.swift`
  (`BatchParseContract`) — plus (W16.bat1-fu) the two pure rules the poll uses to decide where a finished
  chunk's pages come from and whether a chunk that produced none may be marked consumed.
  Also (W16.bat2) the **cancel path's journal-retention contract** (`BatchCancelContract`): pressing Stop
  deletes the paid-batch recovery journal if and only if every chunk's server-side cancellation was
  confirmed — driven through the real seam with a stub canceller and a real temp file, swept over every
  available backend × chunk counts 0–6 × which chunk refused. Scope: the `cancel()` RULE, not the whole
  Stop path — its cancelled-poll tail is separately covered by W16.bat3.
  W16.bat5-fu2 adds the bounded post-response materialization keep case: even a confirmed cancellation keeps
  the matching journal until the already-written PDFs reach their result/output-path and consumed-chunk facts.
  And (W16.bat2-fu) the **cancel path's WIRING** (`BatchCancelWiringContract`) — the arguments that rule is
  fed: the real `cancel()` with both cancel-path seams stubbed, proving it cancels the journal's
  acknowledged chunk IDs (not a decoy batch ID), through a canceller that closes over the batch's *own*
  provider's client (`clientTypeName`, so a right label in front of the wrong client reddens), names the
  paid-batch journal and no other durable file, assigns the kept-journal warning and refreshes the resume
  banner, touches nothing when there is no live batch, and cannot cancel or re-charge the same batch twice.
  Those are named shapes; W16.bat2-fu3 adds the complement — a sweep that presses Stop on the whole
  cross-product (every provider × 0–3 acknowledged chunks × journal-present × each chunk refused in turn,
  30 Stops per backend) and demands an exact outcome from each, plus the two shapes the named cases missed: a
  single-job provider (Anthropic/Mistral) handed SEVERAL chunks must attempt nothing and keep the journal,
  and a legacy (`lifecycleVersion == nil`) journal must be cancelled by its batch ID, never by its
  non-authoritative stored chunk list.
  Its header lists what it still does not cover — in particular the warning *surviving* the cancelled run's
  own messages, which no scenario there can see because none has a live `processingTask`. That half is
  W16.bat6, in section 17's own section 5. Read both headers before citing a green section 14.
  Finally (W16.bat4) the **interrupted-batch TAIL** (`BatchInterruptTailContract`): sections 13/14 are about
  Stop, this one is about a run that ends itself with a paid job possibly still alive. The real
  `finishInterruptedBatchPoll()` — the one tail both paid-batch entry points now run — must recompute the
  resume banner (the Resume control every interruption message names, and the half that was simply missing on
  a FIRST run), delete exactly this run's own temp PDF→JPEG conversions and nothing else in the directory
  (including decoys named from the shipped `pending_batch.json` / `pending_run.json` constants), and leave the
  interruption message, the run's results and the interrupted-RUN manifest untouched — swept over all 24 start
  states the four interrupted exits can arrive in. Its header scopes out the two call sites themselves, which
  need a real paid submission to drive.
  And (W16.bat2-fu2) the **journal PATH + the shipped deleter** (`BatchJournalPathContract`, section 16).
  Sections 13–15 all replace the deleter seam, so the default body — the line that actually removes
  `pending_batch.json` — was verified by reading it, and neutering it to `{ }` left all 241 checks green.
  The journal directory is now redirectable: `OCRProcessor.pendingStateDirectory` honours
  `ARCHIVEPROC_TEST_STATE_ROOT` **only** alongside `BATCHRESUME_TEST=1` and only as a usable absolute
  directory, so this script points it at its own temp dir and section 16 runs the SHIPPED deleter against a
  real journal file. Two halves: the fail-closed table (9 near-miss flag values, then 11 unusable override
  roots — 20 resolutions in two independent loops, not a cross product — must all come back with the
  operator's real Application Support path, because a mis-read variable here strands a paid batch rather
  than merely failing a test), and, behind a guard that makes them refuse to run unless the path really is
  redirected, the destructive checks — save/read/delete all land in the redirected directory, the default
  deleter removes the journal, a confirmed Stop with the real deleter installed removes it, an unconfirmed
  one keeps it and warns, and no outcome touches `pending_run.json`. **That guard runs first, from the top
  of the driver**, not from section 16: the redirect fails closed *silently*, so a harness whose
  `ARCHIVEPROC_TEST_STATE_ROOT` did not validate has to be caught before section 13 presses Stop 80+ times,
  not after section 15.
  A side effect worth knowing: those 80 sweep Stops in section 14 now read an empty state directory instead
  of the operator's, so the suite no longer slows down in proportion to a large real interrupted run.
  And (W16.bat3/W16.bat6) **Stop during the POLL** (`BatchPollCancelContract`, section 17). Everything above
  stops at `cancel()`; this follows the cancellation into the run unwinding alongside it, which is where the
  journal was really being deleted. Its sections 1–2 press Stop on the real `pollBatchUntilComplete` (before
  the first status check, swept over every provider; and during the wait between checks, timed to show the
  sleep was aborted rather than waited out), section 3 drives the first run's tail against a real journal
  file, and section 4 drives a whole cancelled `resumeBatch`. Section 5 (W16.bat6) is the other half of the
  promise — the operator being *told*: it is the only place in the suite that presses Stop with a **live
  `processingTask`**, and it asserts the kept-journal warning is still the message on screen after the
  cancelled run has finished writing its own. Both poll guards precede the `switch provider`, so no request
  is ever made, and section 5 stubs both cancel-path seams; the sections that write a journal sit behind the
  same `redirectIsInForce` verdict as section 16.
  No network, no keys, no cost. 268 checks as of 2026-08-02 (16 of them section 15, 17 of them section 16 —
  one of which, the redirect guard, is emitted from the top of the driver rather than from the section — and
  10 of them section 17).
- **`test-incremental-skip.sh`** — incremental processing correctly skips already-processed files.
- **`test-multipage-reocr.sh`** — the multi-page-PDF re-OCR route over synthetic pages.
- **`test-processing-history.sh`** — cost tracking + the run log.
- **`test-processfiles-tagwarn.sh`** — the OUTPUT-WARNING contract (W23.m5 + W23.h5-fu): the run may only
  report tags it actually wrote.
- **`test-tagging-failure.sh`** — a failed tagging CALL (W49.proc-fix-s042): a 500, a timeout, a non-JSON reply and
  an error JSON with a 200 are named in the status line and the log and not counted as tagged; a Redo clears them.
  In the VM, `journey-bulk-ocr.sh --route fake --fail-tags N,M` does the same through Process Files.
- **`repro-live-tagging-failure.sh`** — the same in Live Capture (W49.proc-fix-s045): one tagging call gets a 500;
  the refused document's row and the Finish summary name it with its reason, the control stays clean, both PDFs
  file with their OCR text. Headless, scratch paths, $0.

**File & tag safety (no undo → Tier-2 territory)**
- **`scripts/lint-write-surface.sh`** — source-level backstop for Processor's write boundary: direct
  `setResourceValue(s)`/`setxattr` is forbidden across all macOS sources, and the only permitted
  `PDFDocument.write` calls are the two exact output sites in `OCR/PDFGenerator.swift` (`generate` and
  `mergeDocumentPDFs`). It and its mutation proof run in the autonomous health gate.
- **`scripts/test-lint-write-surface.sh`** — copies only Processor source into `mktemp`, then proves the lint
  rejects planted direct tag writes, raw `setxattr`, and PDF writes both inside `PDFGenerator` and a new source
  file; a missing source root also fails rather than passing vacuously. No app, corpus, OCR, Keychain, or network.
- **`test-output-file-safety.sh`** — `OutputFileSafety`, in a fresh temporary directory only.
- **`test-merge-safety.sh`** — merged-PDF tag transfer.
- **`test-collection-organize.sh`** — collision-safe collection organization.
- **`test-controlled-vocabulary.sh`** — post-parse controlled-vocabulary enforcement.

**Providers**

- **`test-ocr-prompt.sh`** — $0 standalone check of the production `OCRPrompt.build` and response parser:
  the owner's foreground-sheet transcription rules in every context variant, all classification/rotation
  tags, and verbatim preservation of headers, footers and `[illegible]`, and that no bullet rule is present. Included in the app's
  `test-smoke.sh`; no app launch, key, network or corpus is needed.
- **`test-smoke-teardown.py`** — $0 proof of the app-dir `test-smoke.sh`'s own teardown and pass/fail oracle,
  run from a parent that blocks TERM as the engine does: graceful, TERM-ignoring and exited children, the
  exact launch line, refusal to signal a nonchild, and fixtures (including a real API-502 run) that must go
  red. In the health gate. `--real <binary> <input dir> [mixed]` drives the built app the same way for a
  few tiny Flash-Lite calls.
- **`test-headless-child.py`** — $0 proof of the shared launch and bounded cleanup under blocked TERM:
  graceful, TERM-resistant and exited children; two owned children; interruption during registration;
  foreign-PID and inspection refusals; scratch retention and exit status. Also parses all migrated callers.
  Run outside the Codex sandbox (exit 3 inside it): process inspection is required; no app or heavy lock.
- **`test-localagent.sh`** — drives the real `LocalAgentClient` against a fake CLI
  (`scripts/localagent-fake-cli.sh`), so the Local Agent path is provable with no account and no spend.
- **`test-segmentation-engine.sh`** — the W36 window segmenter on recorded answers: the bundled options.json,
  the bench's layout and prompts byte for byte, both combining rules, failure and usage-limit handling, the
  transports' request/response shapes (HTTP seam, fake `claude`), and the bench's verdict reproduced on every gap
  of one recorded development box. No model call.
- **`test-settings-solver.sh`** — the W46 settings solver on every case of `13-stage-rules/13-profile-tests.md` (a
  pending case SKIPs by name), the router cases, and that every pick names its evidence row. No Keychain read, no
  window; the table's figures are checked against their sources by `scripts/segbench/settings_routes.py --check`.
- **`test-review-corrections.sh`** — the W46 review records for the kit: how a run's reviewed gaps are built
  (checked, changed, accepted; label photos and removed pages left out), written beside the output on scratch folders
  (atomic, a resumed run's record replaced, never through a link, nothing created in a missing folder) and read back,
  the lines format, then `kit_corrections.py` counting what the app wrote. `test-segmentation-review.sh` checks the
  stage records its review. No Keychain read, no window.
- **`test-settings-layers.sh`** — the W46 settings layers: live resolution through general, project and collection
  with sources and resets, the money habit's ceiling, the solver's inputs, the general store, and the collection's
  settings document writer on scratch folders (atomic, never through a link, an unreadable file set aside with its
  bytes, a newer one left alone, run records appended). No Keychain read, no window, never the app's own store.
- **`test-settings-interviews.sh`** — the W46 interviews: what the general one finds (a fake Keychain probe) and
  writes, the skipped interview's "Free, on this Mac" solved with keys present, the starting points as fills, the
  kind sample and tally, the mix and public test sets the period, languages and scripts select, the priority
  weights the solver reads, both interviews' writes to a scratch store and collection folder, and a jargon check of
  their words. No Keychain read, no window, never the app's own store.
- **`test-segmentation-chooser.sh`** — the W36 approach chooser: each approach's figures and cost as the user reads
  them at several page counts and routes (key, `claude` plan, mix), price-change and stale-price notes, unavailable
  rows and the keys they offer, and a render guard that each row card draws non-blank pixels offscreen. No Keychain
  read, no window.
- **`test-segmentation-plan.sh`** — the W36 Claude plan route: the `stream-json` meter, the calibration rules and
  their store, the chooser's plan line and the API-key-or-plan route, and against the fake CLI the first-run
  question, a decline, the 90% pause, no meter, and that cancelling a run stops every `claude` child. No model
  call, no real plan use; the calibration goes to a scratch defaults suite.

Counts drift as checks are added — treat the numbers above as a floor, not a contract, and read a script's
header comment for what it actually covers. Related non-`test-*` drivers in the same directory:
`localagent-{mechanism,pacing,validator,wiring}-test.swift` (compiled directly) and `android-ui-drive.sh`
(the Android companion's emulator lane).

**Android screens without an emulator — `test-android-unit.sh`** (W40.e8, in the health gate, free). Runs the
capture app's whole `testDebugUnitTest` suite, which since W40.e8 includes Robolectric Compose tests of every
screen (`ArchiveCapture/app/src/test/java/.../ui/`: the pairing flow, the capture screen on a seeded session, the
End-segment tag sheet) and Roborazzi screenshots compared against the goldens committed in
`app/src/test/screenshots/`. The capture-screen tests build the real `CaptureViewModel` on a session written by the
real `SessionStore`; Robolectric denies the camera, so the scanner and preview are never bound and what is tested is
everything around them. A deliberate pixel change re-records with `./gradlew :app:recordRoborazziDebug` and commits
the new PNGs after looking at them. Not covered: the CameraX preview and QR decode themselves, which still need
`android-ui-drive.sh` or a phone.

---

## Owner dogfood rounds — the standard setup

A dogfood round is the owner using a signed local Release build by hand. The build session stages it as
`~/Downloads/ArchiveLab-<version>-proc-dogfood/ArchiveProcessor.app` with a `README.txt` (build, git SHA,
executable SHA-256) and records it as `W50.beta2-proc-dogfood-build-rN` (`W50.beta2-proc-dogfood-build-r5` and earlier).

0. **Combined in-app check gate (mandatory before every build, owner 2026-12-16).** Every `*-dogfood-build-rN` item
   must be `(blocked-on: ...)` a dedicated separate-session `*-combined-app-check` verifier item (and any follow-up
   fixes that check files). Tag pure VM-check items that do not edit Processor source on `(lane: gui)` so they do not
   serialize unrelated Processor code fixes. That verifier session exercises the changed flows in the off-screen Tart VM (XCUITest plus
   screenshot inspection), runs a measured real batch on scratch copies of archival photos, and verifies opening the
   batch output in Archive Reader. `ops/autonomous/plan-edit.py` enforces this mechanically: adding an unblocked
   `*-dogfood-build-*` item is refused, and completing one is refused while any `*-combined-app-check*` item is still
   open or without `--verified`.

Then, just before the owner opens it:

1. **Start fresh.** `ArchiveProcessor/scripts/dogfood-fresh-start.sh` prints the plan; `--apply` does it. It moves the
   previous round's preferences, interrupted run, catalogue queue, general settings, paid-requests ledger, downloaded
   local models, Improve OCR records and the output folder's `.archivesuite` into
   `~/Downloads/ArchiveProcessor-state-<date-time>/` with a `MOVED-*.md` manifest, deletes only the web caches, and
   registers the test copy for `archiveprocessor://` links. API keys stay in the Keychain unless `--clear-keys` is
   passed (that cannot be undone; the owner re-pastes them). `--keep-models` skips the 1.3 GB model download.
   It refuses while any Processor copy is running.
2. **Run it last.** Debug builds share the bundle ID `com.archivelabapp.processor`, so a Debug Processor launched on
   this Mac after the reset writes settings back.
3. **No big model runs during the session (owner, 2026-12-15).** Quick app builds may continue, but no heavy local
   model run (MLX, torch and the like) may run beside the owner's session. Do not take the exclusive heavy lock for
   the whole session: that also stops builds. Before the owner starts, run
   `~/Claude/Agent\ Manager/bin/heavy-lock reserve --hours 3 --note 'Processor dogfood rN'` (builds and jobs under
   2 GB keep running; model runs, VM jobs and larger or unknown jobs wait; it ends by itself after the hours given, at
   most 12, and `heavy-lock status` shows it and any job already running), and
   `~/Claude/Agent\ Manager/bin/heavy-lock release` when the session ends.
4. **During the session, log; don't diagnose (owner, 2026-12-15).** Treat the owner's reports as a running user
   report in `execution-plans/items/W50.beta2-proc-rN-findings.md`: the owner's words, the build, the time, the screen
   and what was clicked, plus evidence that disappears (a `sample` of a hang while it is hanging, memory while it is
   high). Finding causes is for the sessions that take the items, unless the owner asks a specific question. At the end,
   turn the findings into `W50.beta2-proc-rN-*` items in `SUITE_TODO.md` and the plan, each citing the findings it covers; the notes file stays as their shared detail until the last of them ships.
5. Old backup folders in `~/Downloads` can be deleted once the round's findings are filed.

---

## Tier 3 — Release gate
Before any DMG/GitHub release, run the `CLAUDE.md` Tier-3 flow: a multi-agent **adversarial review of the
whole accumulated diff** since the last release (find → refute; only survivors are real) **plus** a live
smoke test if the OCR/tagging/PDF path changed. Cut the release only after it comes back clean.

---

## Appendix — provider/model & cost cheat-sheet

| Provider (Keychain acct) | Cheapest test model | Endpoint shape | Notes |
|---|---|---|---|
| `Gemini` | `gemini-2.5-flash-lite` | `…/models/<m>:generateContent?key=` inline_data | may refuse copyrighted text → `Recitation` |
| `Mistral` | `mistral-ocr-latest` | `POST /v1/ocr` image_url data URI | returns **markdown** |
| `Anthropic` | `claude-sonnet-4-6` | messages API, image block | use only when Anthropic path must be tested |
| `Gateway` | (your model) | OpenAI-compatible `chat/completions` | no batch / no LLM rotation (falls back to local Vision) |

Read a key manually (will prompt once): `security find-generic-password -s com.archiveprocessor.app -a Gemini -w`

Live Capture is tested separately — see **`LIVE_CAPTURE_ANDROID_TEST.md`** (manual, needs the phone).
