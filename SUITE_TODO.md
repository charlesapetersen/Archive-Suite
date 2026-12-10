# Archive Suite — working to-do queue

The **near-term** to-do queue for both apps (see root `CLAUDE.md` §Docs & backlog convention). Long-term
ideas live in each app's `POTENTIAL_FEATURES.md`; detailed in-flight plans live in `execution-plans/`
(indexed below, deleted when shipped). Full-codebase review: the paced method in `REVIEW.md`. Unattended /
autonomous runs: `ops/autonomous/README.md` (durable plan → self-resume daemon), which drains this queue one
bounded item per fresh session.

**This file holds only OPEN items.** Completed work moves to [`SUITE_TODO_DONE.md`](SUITE_TODO_DONE.md) —
2026-08-01, when 47 open items were buried among 160 done ones in a single 3,580-line file. When you finish an
item, **move its whole entry there** rather than ticking it in place; the completion note and its commit still
belong in the same commit as the code, exactly as before. **That file is append-only (since 2026-10-08,
`W35.done-union`):** add the entry at its END, naming its section on the header line (`· §<section>`) and closing
with its own `  <!-- /<TAG> -->` line, and never edit an entry already there — `.gitattributes` gives it
`merge=union`, which is safe only for appends. The rule and the reason are in that file's header.
⚠️ Two scripts read the archive and will mis-report if it is renamed or moved without them:
`ops/autonomous/next-queue-item.sh` (a `(blocked-on: …)` prerequisite archived there must still resolve as
done, or its dependents block forever) and `ops/autonomous/check-tracker-sync.sh` (which treats live + archive
as one logical tracker — comparing only this file made the drift it exists to catch invisible).
Paths repo-root-relative; Reader source = `ArchiveReader/macOS/Sources/ArchiveReader/`,
Processor source = `ArchiveProcessor/macOS/Sources/ArchiveProcessor/`.

Legend — effort S/M/L · risk low/med/high · **needs:** none | gui (drive app at runtime) | owner
(account/manual) | corpus-write (safety-sensitive).

## ⭐ PRIORITY ORDER lives in the plan, not in this file's section order (reset 2026-08-16)

**The section order below carries NO priority meaning.** Work order is the `### TIER 0…6` blocks under
`## WORK QUEUE` in `.maintenance/AUTONOMOUS_PLAN.md`, which is also what `next-queue-item.sh` reads
top-to-bottom. This file stays the tracker of record for *detail*; the plan holds the *order*. One place
each, so they cannot drift.

**Why it was reset (owner, 2026-08-16).** Three superseded schemes had stacked up here and every one of them
had decayed: the `P0`/`P1`/`P2` buckets (2026-07-09), the `⭐ TOP PRIORITY — pre-flight for a 2-week
unattended run` banner (2026-07-16), and `Wave 23 — TOP OF THE DRAIN` (2026-07-29). Nine headings held zero
items and zero prose; the ⭐ banner was empty while pointing at nothing; Wave 23's "drains first" outlived its
own condition, which this repo's `CLAUDE.md` records as MET on 2026-08-01. Meanwhile the plan's queue had the
**newest and highest-consequence items last**, because they were appended: a session would have worked six LOW
Wave-23 follow-ups before reaching `W30.dr-walkthrough-anchor`, the one open item that can permanently lose a
decision the owner is owed. The dead headings are deleted; the ones that still carry a completion record are
left alone.

**The premise it was set on:** no app in the Suite is in use until all of this work is done, and all four
eventual uses are in scope (bulk OCR · Notes + Zotero · Reader triage · phone capture). So no use case ranks
the work; irreversibility, honest gates and verification leverage do. The reasoning is written out in full at
the head of the plan's `## WORK QUEUE` — read it there before re-ordering anything.

## Processor build/test gate follow-up (found 2026-08-12)


## Autonomous daemon — handoff integrity (2026-08-13)


## Autonomous daemon — document budgets (owner, 2026-08-12)

## 🎯 Project focus & ON-HOLD areas (owner, 2026-07-09)

**Focus now:** the **wired (USB) + wireless (LAN/Wi-Fi) phone↔Mac transmission** path and the **Android**
companion — plus the core Mac pipeline (OCR/tag/PDF/finalize) and the Reader, which continue as normal.

**ON HOLD — maintain-only** (mirror shared-contract changes so they don't rot, but **no new feature
development, and NOT a code-review or bug-fix target**; keep them compiling):
- **iOS companion** — `ArchiveProcessor/ArchiveCaptureiOS/`. Parked 2026-07-18, **revived by W40.i1
  (2026-10-21)**: it builds again and the health gate builds it (`ios-build`, generic simulator destination,
  no simulator runtime needed). Its revival work is W40.i2-i5 (parity with Android, the E2E, the borrowed
  phone); until those land, the maintain-only rule above still applies to it.
- **Cloud (Google Drive) relay transport** — Mac `Net/{DriveObjectStore,DriveClient,DriveAuth}.swift` + the
  `FileRelayReceiver`/`RelayObjectStore` cloud path (incl. the offline `FileRelay` stand-in); both companions'
  `DriveRelayTransport`/`DriveAuth`/`DriveClient`. The `RelayObjectFormat` wire contract stays frozen — only
  mirror it if a focused change forces it.

*Maintain-only* means: if a protocol/SPEC change on the focus path (LAN/USB, Android) requires it, mirror the
minimum into iOS/cloud so they still build — but don't invest effort or reviews there. **Code reviews + fixes
concentrate on:** LAN transport (`Net/CaptureServer.swift`, `CaptureReceiver`, non-Drive `Net/`), USB
(`Net/USBBridge.swift`), the **Android** app (`ArchiveCapture/`), and the Mac pipeline + Reader.

## Active execution plans (`execution-plans/`)
- `items/<TAG>.md` — per-item progress notes (checkpoints, session notes, saved-draft branches), one file per
  open item, deleted when it ships; the item's entry here carries only a `Notes:` pointer (W35.item-notes).
- `benchmark-corpus/` — **SHIPPED 2026-10 (W43, Archive Processor's OCR bench)**: kept for runtime `btp-datasets.tsv` and stratum reference (`00-plan.md`).
- `processing-review/` — **REVIEW DONE 2026-11-06 (W46, Archive Processor)**: `13-stage-rules/` and `measure-reviews/` stay as live reference for `W46.measure-review` and Settings route generation.
- `integration/` — **SHIPPED (W42.int, the suite)**: Mac stages done; only post-1.0 `W42.int-s7-standalone` remains.
- `containers/` — **SHIPPED (W47, all three apps)**: core container work done; `00-plan.md` kept as reference for 2.0 `W47.item-fields-inference`.
- `segmentation/` — **SHIPPED (W36, Archive Processor)**: kept for metric/label reference cited by `segbench/` scripts.
- `verification-phase/` — **APPROVED 2026-10-04 (W40, all three apps + both companions)**: the phase after the
  build queue — honest gates, the iPhone companion revived, feature ledgers that replace checkboxes as the
  measure of done, end-to-end rehearsals on copies of real material, tool-based bug finders, the owner's guided
  sessions, then a release candidate. `00-owner-plan.md` (owner-facing) + `01-daemon-plan.md` (daemon detail).
- `v1-release-readiness.md` — **APPROVED 2026-11-28 (`W50.rc`, updated 2026-12-02)**: release-readiness
  plan for Archive Suite **1.0.0** — Apple Developer Program notarization + TestFlight, signed Android Release APK,
  Gemini 3.8 Flash subscription benchmarks (`W46.model-sweep-owner-gemini`), clean-VM Release DMG smoke test,
  cross-family pre-RC review and ledger reconciliation, doc/onboarding sync, Closed Beta (`1.0.0-beta.1` → `1.0.0-rc.N`)
  with 3–5 historians, then Public `1.0.0`. Items in §"Archive Suite 1.0 release readiness — W50.rc".
- `v1-tier2-hardening.md` — **APPROVED 2026-12-06 (`W50.rc2`, Tier 2 pre-1.0 hardening)**: three additive pillars
  running in parallel with owner `1.0.0-beta.1` dogfooding and gating `W40.h4` via `W50.rc2-tier2-signoff` —
  (A) paced cross-family S1/S2 code audit across unreviewed/non-delta subsystems (any two distinct families among Claude,
  Codex, and Gemini) + closing the pending non-Codex `W50.rc-reverify` sign-off, (B) pilot-first off-screen Tart VM
  model-driven exploratory runs ("AI dogfooding"), and (C) completing the deferred scripted `W50.rc-reverify` matrix &
  5 broken ledger rows. Upgradeable to Tier 3 later.
- `devonthink-import.md` — **PLANNING (Archive Notes; HIGH-risk, Tier-2 + reconciliation gate)**: import the
  owner's personal **DEVONthink 3** database (`~/Desktop/Scholarship/1000 Research Database.dtBase2`, ~7.5 GB,
  internal "Meritocracy Project", ~40k rtf/rtfd/txt notes+excerpts; + `Photo Database.dtBase2` for cross-DB photo
  links) into Archive Notes, losslessly. 3-stage offline pipeline (JXA extract →
  frozen JSON manifest → pure transform → materialize a **fresh** store) + a stop-on-flag verification gate.
  Owner decisions locked (2026-07-17): text notes+excerpts incl. embedded images; archival `file://` →
  durable `archivereader://` Reader links; **primary + additional dates**; pointer-notes → a **Related-notes**
  section. Net-new Notes work: multi-date model (per-date timeline index rows) + Related-notes. Correctness
  core = replicants (shared `uuid` → memberships) vs near-duplicates (different `uuid` → date consolidation),
  and the link-conversion contract (nothing survives as `file://`/`zotero://`/`x-devonthink-item://`; only
  internet URLs stay `://`). See §9 open decisions + §8 owner prerequisites (a Reader root over Archival Photos).
- `colab-corpus-conversion.md` — **TWO-PHASE PLAN (Phase 1 PRE-APPROVED 2026-12-05; Phase 2 gated behind `W49.colab-corpus-convert-full-owner-ok`)**:
  - **Phase 1 (`W49.colab-corpus-convert`):** Convert items tagged **`Unread` AND `P10`** (+ enclosing `Box`/`Folder` label photos) onto the **2 TB external HD** (hard cap **≤ 50 Colab compute units**, **`$0` paid API**; Mac `PageKindClassifier` + orientation check → Colab L4 `Qwen3.5-9B` / A100 `Qwen3.6-27B-FP8` / L4 `GLM-OCR` + free `google.colab.ai` Gemini 3.8 Flash / L4 `Qwen3.5-9B` metadata; no subject tagging; `Checked Date` partial dates untouched; upgraded Page-1 invisible text layer; Stage 0 auto-continues if gates pass; preserves exact folder hierarchy & Reader Smart Folders; saves `test-corpus-baseline.json` for carry-forward; skips Stage 5 swap). Paired with **`W49.notes-devonthink-tag-seed`** to pre-fill Archive Notes with all DEVONthink user tags for this test.
  - **Phase 2 (`W49.colab-corpus-convert-full`):** Full ~102k corpus conversion (≤ 200 compute units, `$0` API) + lossless carry-forward merge of all Archive Reader edits and Archive Notes `archivereader://` link UUIDs from Phase 1, followed by Stage 5 OneDrive archive/swap and `W49.notes-devonthink-import`.
- ~~`despotlight.md`~~ — **SHIPPED (Reader + Processor, Wave 26); plan deleted 2026-08-12 (`W26.plandelete`)**
  per the "delete a shipped plan" convention — `git log -p -- execution-plans/despotlight.md` for the text.
  Removed **all** reliance on Spotlight (`NSMetadataQuery`/`kMDItem*`/`mdfind`) per the owner directive
  2026-08-04 (*"Spotlight is fundamentally unreliable on macOS"*), after a live incident where a dead
  Data-volume Spotlight index made the Reader report *"No Read/Unread-tagged PDFs were found"* over 1,849
  correctly-tagged files. What shipped: an owned read-only `CorpusWalker` in ArchiveCore as the Reader's
  Release discovery path (replacing ~80 lines of `PendingWrite` Spotlight-lag masking, with honest `.failed`
  vs `.emptyButReadable` states); `CorpusWatcher` (FSEvents — **verified** to report xattr-only tag writes) +
  a `LibraryIndex` SQLite warm start; and the Processor's tag vocabulary, the fixture scripts' `mdimport`/
  `mdfind` polling, and the docs. Measured read-only on the real corpus: **123,028 files / 102,478 PDFs walked
  in 10.15 s single-threaded**, which is why it was safe. The plan's **declined designs** survive in
  `SUITE_TODO_DONE.md` §"Wave 26 — DECLINED DESIGNS"; the completion audit is `./ops/despotlight-audit.sh`.
  The final follow-up, `W26.oracle-fu1`, shipped 2026-08-19; the completion record is under **Wave 26** in
  `SUITE_TODO_DONE.md`.
- ~~`archive-notes/09-gap-closure.md`~~ — **SHIPPED 2026-10-11, plan deleted (W9.e4)** (Archive Notes post-ship
  reconciliation, Phases A–E). Its deferrals and deviations moved to `archive-notes/00-overview.md` §17, which
  remains the retained interface contract; completion records are under §W9 in `SUITE_TODO_DONE.md`.
- ~~`autonomous-2wk-hardening.md`~~ — **SHIPPED 2026-07-16/17** (all 12 workstreams; see the DONE rollup above
  + `ops/autonomous/README.md` for the mechanisms, and `ops/autonomous/tests/prove-*.sh` for the proofs). Plan
  deleted per the "delete a shipped plan" convention — git history keeps the detailed Progress log.
- ~~`openai-chatgpt-provider.md`~~ — **SHIPPED (Processor, W13.oai-1/2/3)**: OpenAI/ChatGPT as a first-class
  provider — (1) native `LLMProvider.openai` (model list + param-family adapter + onboarding/validation/cost,
  routed through the reused `OpenAICompatibleClient`) and (2) a one-click **OpenAI gateway preset**. All
  daemon-buildable sub-tasks landed (build-verified, additive + opt-in, default provider unchanged); the
  live-key OCR smoke + OpenAI Batch API (Phase 4) remain the **keyed/owner tail** (see the keyed-tail note in
  Wave 13 + Daemon Report). **Plan deleted on ship** (git history keeps it).
- ~~`local-agent-cli-provider.md`~~ — **SHIPPED (Processor, W13.cli-1…4)**: drive OCR/tagging through a locally
  installed, subscription-authenticated CLI (**Claude Code + Gemini CLI + OpenAI Codex CLI**, first-class) with no
  API key — additive `localAgent` config sibling to the gateway (`localAgent > gateway > direct` selection),
  validator + guided wizard + subscription cost pane + full pipeline wiring, all gated unattended at $0 via a
  committed fake-CLI harness. **Plan deleted on ship** (git history keeps it); the real-CLI live smoke +
  gemini/codex install remain the keyed/owner tail (see **Provider expansion (Wave 13)** + Daemon Report).
- ~~`archive-notes/` (00a, 01–08)~~ — **SHIPPED** (NEW APP: Archive Notes, W0–W8). The per-wave plans were
  **deleted on ship** (git history keeps them). `execution-plans/archive-notes/00-overview.md` is **RETAINED** as
  the authoritative interface contract (§2 locked decisions, §5 front-matter schema, **§16 Interface Contract**
  cited by `ArchiveNotes/CLAUDE.md`). Cleanup item: fold §16 into `ArchiveNotes/CLAUDE.md` or promote to `SPEC/`,
  then delete — see **Suite doc hygiene** below.
- ~~`index-parallelization.md`~~ — **SHIPPED** (parallel+batched index build + bm25 ranked search +
  search-during-index refresh). Plan deleted.
- ~~`index-pruning.md`~~ — **SHIPPED** (gated content-index pruning). Plan deleted.
- ~~`decades-date-facet.md`~~ — **SHIPPED** (decade date facet). Plan deleted.
- ~~`reader-smart-folders-scoped.md`~~ — **SHIPPED** (smart folders as scoped root). Plan deleted.
- ~~`reader-gui-test-harness.md`~~ — **SHIPPED** (W7.1–W7.5). XCUITest target, accessibilityIdentifiers,
  DEBUG-gated fixture-root override, `make-gui-fixture.sh`, initial test suite (navigation, tag cloud,
  viewer, preview, filter, sort, degrade). Plan deleted.

## Owner-reported bugs (2026-08-02) — follow-ons

## Wave 26 — de-Spotlight the suite (owner directive 2026-08-04) — plan DELETED (`W26.plandelete`)

Every Wave 26 item has shipped. The wave's background (the 2026-08-04 incident, the measurements behind the
design, the `getxattr`-not-`access` probe rule, the cloud-storage `setiopolicy_np` per-thread requirement, the
§7a stress-pass notes and the per-item ship notes) moved verbatim on 2026-10-21 (`doc-fix`) to
`SUITE_TODO_DONE.md` §"Wave 26 — background, moved from SUITE_TODO.md". Still open there for the owner, not
decided: whether `IOPOL_SCOPE_PROCESS` should also stop `PDFTextExtractor`/`ContentIndexer` downloading
dataless files.

## Known-issues work — Wave 23 (Codex full-suite review; owner-commissioned 2026-07-29)

All 34 findings of the owner-commissioned Codex review (2026-07-29, baseline `bfcb38e`) and the page-reveal
follow-up are in `SUITE_TODO_DONE.md`. ⛔ Do NOT restore a "drains first" marker without a fresh owner decision (he kept the
review pause). ⛔ Do NOT re-promote the candidates Codex refuted or deliberately did not re-report, and do not
re-mine the prior-art branch `wt/codex-processor-bugfixes-20360712`. The section's background (source, routing,
refuted list, prior-art audit) moved verbatim to `SUITE_TODO_DONE.md` §"History moved from SUITE_TODO.md (doc-fix, 2026-11-25)".

### HIGH — all five daemon-AUTHORIZED per item ([`OWNER_AUTHORIZATIONS.md`](OWNER_AUTHORIZATIONS.md)); Tier-2, scratch copies only

### MEDIUM

### LOW

## Provider expansion — Wave 13 (Processor; daemon-buildable) — queued 2026-07-16
The two proposed provider plans, now **elaborated with a "Daemon build plan"** each so a fresh autonomous session
can build them: each sub-task below is **unattended, $0, no key, no GUI** (build clean + fake-CLI/unit tests +
self-review), with the live-key verification split out to a **keyed/owner tail** (below) that is flagged to
Daemon Report, NOT skipped. Do top-to-bottom, one bounded sub-task per session. **OpenAI first (Tier-1, smaller,
reuses the existing OpenAI-format client), then CLI (Tier-2).** New provider changes stay **additive + opt-in** —
never flip the default provider until the keyed live test passes. Legend as above.
*(Both of those plans have since shipped; a third group — **Apple Vision**, owner-queued 2026-08-07 — was
appended at the end of this wave and is the only one with no keyed tail at all.)*

**OpenAI / ChatGPT provider** (plan `openai-chatgpt-provider.md` shipped + deleted W13.oai-1/2/3; Tier-1;
SHARED HOTSPOT = the persisted `LLMProvider` enum, append-only):
**Local Agent CLI provider** (plan `execution-plans/local-agent-cli-provider.md` SHIPPED + deleted at W13.cli-4;
Tier-2; fake-CLI harness made the whole gate unattended-satisfiable at $0 — the daemon-buildable code half
W13.cli-1…4 is COMPLETE; only the keyed/owner tail below remains):
**Keyed / owner tail (NOT daemon-buildable — do not attempt unattended):**
> The *visual* half of these (does the wizard / Settings row / cost pane look right) is now dischargeable in a
> GUI-on / Daemon-Report session via the live sighted loop (`ops/gui/capture-window.sh` + `cliclick` → read the
> shot); only the *live-key / account* halves stay genuinely owner-gated. Don't park a pure visual check on the
> owner as "GUI blocked."
- **⏸️ ON HOLD (owner 2026-07-16) — OpenAI live 2-image OCR smoke** through gateway + native `.openai` (needs an
  OpenAI key). Come back to it. _(Model-ID + pricing `// VERIFY` placeholders are RESOLVED — `openaiModels` is now
  the current GPT-5 generation (gpt-5-nano/-mini/5.4-mini/5.4/5.5) priced per the owner-provided SoCOCRbench
  source; the live-key smoke remains the final ID confirmation, but nothing is blocked on it: the provider is
  additive + opt-in.)_
- [ ] **W13.cli Phase 0 — install `gemini` + `codex` CLIs and confirm entitlements (owner).** (lane: ops) (uses: light) Was buried in a
  prose note with no checkbox, so nothing ever tracked it (owner asked for it to be a real item, 2026-07-16).
  ⏸ **PARKED by the owner 2026-08-13** — *"Park the gemini and codex CLI for now."* Neither CLI is installed on
  the machine (`command -v gemini` / `codex` → nothing; `claude` is at `~/.local/bin/claude`). **Nothing is
  blocked by this**: the fake-CLI harness already covers the whole Local Agent code path at $0, `claude` is
  Phase-0-validated, and the only thing waiting is the final "shipped" stamp on `W13.cli-1…4` plus the
  `gemini`/`codex` invocation details, which stay `VERIFY` placeholders. Do NOT install them, do not chase the
  entitlement spike, and do not re-raise this — un-park it only if the owner asks.
  Install both CLIs, sign in with the enterprise/Edu accounts, and confirm each is entitled to run OCR. Gates the
  real-CLI live OCR smoke for W13.cli-1…4 (the `claude` path additionally can't run inside a Claude Code session —
  nested-session guard). The fake-CLI harness already covers the code path at $0, so this gates only final
  "shipped". | S | low | owner
- Later phases (not now): OpenAI Batch API (Phase 4) + CLI persistent-`stream-json` perf (Phase 4). Land the
  build-verified code first; these gate final "shipped".

**Apple Vision (on-device) OCR backend** — owner-queued 2026-08-07. The FOURTH backend beside direct API /
gateway / Local Agent CLI, and the only one that is **free, offline, key-free and unmetered**: macOS's own
Vision text recognition, either in-process (`VNRecognizeTextRequest`) or via the installed **`mac-ocr`** CLI
(`/opt/homebrew/bin/mac-ocr`). ⚠️ **Prior art to read FIRST: `~/Claude/vision-reader-gui`** — a shipped
SwiftUI front end for exactly this CLI. Take its *recognition* plumbing (`Sources/Runner.swift`: binary
discovery for a Finder-launched app with a bare `PATH`, memoised `locateTool`, per-file invocation for real
progress, the argument list Vision actually accepts; `README.md`: measured throughput ≈3× at the
performance-core count, `--fast` ≈2.6× faster for ~1.7% CER, `--pdf-dpi` barely matters on clean scans).
**Do NOT take its output half** — that app writes a searchable-PDF text layer (`SearchableWriter`/`JBIG2`);
this app's output format is unchanged, the 2-page image+text PDF of `SPEC/tag-format.md`.

## Known-issues work — Wave 14 (cross-app; owner-requested 2026-07-16)
Actionable open items pulled from the three `KNOWN_ISSUES.md` + the Processor streaming-residuals review, ordered
by value. **Android straggler is first (HIGH).** Each notes what's daemon-buildable vs. the keyed/GUI verify tail.
Legend as above.
**Parked — explicitly NOT a Wave-14 work item:** Processor cloud/relay **post-finalize reclassify → duplicate
output** (A11, MED, Drive-milestone) lives entirely in the **Google-Drive relay path**, which is **ON HOLD /
maintain-only** (see §Project focus). Leave parked until the Drive milestone is un-held; do not build it unattended.

## Known-issues work — Wave 15 (shared tag writer; owner-reviewed 2026-07-18)
Promoted from `ArchiveProcessor/KNOWN_ISSUES.md` → "lossless Finder-tag undo must preserve duplicate
occurrences" [MED · shared contract], **bundled with** `ArchiveNotes/KNOWN_ISSUES.md` → the W8-S2 latent
concurrent-write race. Both land on the same `ArchiveCore.CoordinatedTagWriter` choke-point, so the shared
serialization/reconcile layer gets built once instead of paying the shared-Core Tier-2 tax twice.

**Owner review 2026-07-18 settled three questions — do not re-litigate:**
1. **Scope** = bundle the two items (this wave).
2. **Restore semantics** = **occurrence-only**: undo restores the correct *count* of each token; position/order
   is **not** guaranteed (macOS reorders on write and the SPEC already compares as a multiset, so exact-order
   restoration is unobservable and buys nothing).
3. **No persisted undo ledger** — undo stays in-memory/session-scoped, so `TagDelta` needs **no**
   `Codable`/versioning. The CLAUDE.md §12 audit ledger stays unbuilt; it is a separate future item.

**Verified during the review (established facts, don't re-derive):** macOS **does** persist duplicate tag
strings — a scratch probe round-tripped `["A","A","B"]` through both `setResourceValue(.tagNamesKey)` and raw
`setxattr`, so this is a real on-disk state, not theoretical. Forward writes are **already** duplicate-lossless
(untouched tokens kept verbatim + multiset verify) and **color-label undo is already exact**
(`.restoreLabel(Int?)` is a single `Int?` — no multiplicity problem, out of scope). Only the **inverse/undo**
loses occurrences, and closing it needs **both** fixes below: the inverse is computed by `Set` subtraction
(`TagWrite.swift:191-196`) **and** the apply path refuses to re-add an already-present token
(`TagWriter.swift:52`) — fixing either one alone still loses the duplicate.

All five are **Tier-2** (shared audited tag writer) and must **build + test all three apps** (Reader +
Processor + Notes) per the shared-Core rule. All are daemon-buildable ($0, no key, no GUI, no hardware) and
verified on **scratch copies only — never the corpus**. Legend as above.
**Explicitly NOT in Wave 15:** the persisted/versioned undo **audit ledger** (Reader `CLAUDE.md` Safety
Protocol §12 — documented but never built; undo is an in-memory `NavigationModel.undoStack` today). Owner
decision 2026-07-18: undo stays in-memory. A durable ledger is a separate future item and must not be
coupled to this bug.

## Known-issues work — Wave 16 (Processor: LAN credential · run config · paid-batch; owner-reviewed 2026-07-18)
Promoted from three deferred `ArchiveProcessor/KNOWN_ISSUES.md` entries after a code-grounded review. **Two of
the three entries were materially over-stated** — the review's main output was deflation plus a few genuinely
unmet slices. Severities corrected in KNOWN_ISSUES; the scope decisions below are the owner's and are final.

### #6 LAN channel — crypto redesign CLOSED (accepted risk); credential hardening promoted
**Owner decision 2026-07-18: do NOT build the TLS/AEAD redesign.** Rationale, recorded so it isn't reopened:
the payload is photographs of **public archival records the owner intends to publish**, so confidentiality is
near-worthless; the integrity loss is bounded by the Recovery Core Directive (idempotent `(group,seq)`,
originals retained in the visible backup folder, deletions via Trash not `rm`); and it needs a targeted
adversary co-located in the same reading room. Encrypting the transport would change the wire contract on
**all three platforms**, needs a physical iPhone + the `ap_test36` emulator E2E gate, and buys little. **Closed
permanently — do not re-promote LANSEC-5/6/7 (secure transport, companion mirroring, packet-capture harness).**

**But two things ARE promoted**, because they are cheap, Mac-only, and need no wire-contract change:
### #4 process-global processing settings — consolidation, not greenfield
**Corrected severity: HIGH → MEDIUM-LOW.** The headline scenario (a Process Files run mutating an in-flight
Live Capture's settings) is **already impossible** — Live Capture reads and writes zero globals. Two things the
entry claims as missing already exist: `MacOSTagger.stampUnread` is **gone** (it stopped being
`nonisolated(unsafe)` at `5b58da8`, stopped being read by production at W16.cfg4, and was deleted outright by
W16.cfg6-fu on 2026-08-01 — it was never the data race the entry assumed), and `PendingRunRuntimeConfig` is
**already** the versioned, manifest-persisted,
structurally-validated run config the entry asks for. **Owner decision 2026-07-18: extend
`SessionProcessingConfig` to be the single run config** (it already carries 5 of the 6 values) and have
`PendingRunRuntimeConfig` wrap it — **do NOT introduce a third type.**

The residual that justified doing this at all: the env-gated headless test drivers mutated these globals directly.
If a driver ran — **or its `defer` restore was skipped by a crash** — alongside real work, output got the wrong
embedded-image size, wrong column count, or a missing/extra `Unread` tag. That was non-zero **precisely because
the daemon runs smoke tests unattended.** All Tier-2 (file-writing/tag paths); Processor has no unit target, so
verify via the headless drivers + `scripts/test-smoke.sh` on scratch fixtures.

✅ **FULLY CLOSED 2026-08-01 by W16.cfg6 + W16.cfg6-fu.** The six run-config statics went at cfg6 and the last
ambient tagging global, `MacOSTagger.stampUnread`, went at cfg6-fu — so the driver-leak scenario above is not
merely unlikely, it is unrepresentable: **no driver pokes any global**, because none is left to poke. (The
header's mention of `MultiPageReOCRTestDriver` poking `pdfImageMB`/`textColumns` went stale at W16.cfg2, which
migrated it to injection.) The one item still open in this area is the owner-gated concurrent-runs/TSan stress
driver below — it needs live keys or an approved stub OCR backend, and is NOT queued.
- **Deferred (needs owner sign-off, NOT queued):** the concurrent-runs + Thread-Sanitizer stress driver
  (verification-plan items 1/2/4). It needs either live API keys for a genuine concurrent OCR run or an
  **owner-approved stub OCR backend**, and the mutate-Settings-mid-run steps need GUI. Revisit if the stub
  backend is ever approved.

### #5 paid-batch — downgraded to LOW; refactor dropped, tests promoted
**Corrected: MEDIUM architecture/safety → LOW maintainability/test-coverage**, retitled *"typed BatchProvider
refactor + provider contract fixtures."* **Three of the entry's four headline risks are already closed and
regression-tested** (persist-before-next-irreversible-action `+Pipeline.swift:593-613`; partial submission as a
first-class journaled state `OCRProcessor.swift:298` + `+Pipeline.swift:408`; cancel-retains-journal-until-confirmed
`+Pipeline.swift:1466-1470`), and the legacy migration decoder already shipped. The comma-joined Gemini `batchId`
still exists but is now a **derived, no-comma-validated, provably-lossless mirror** — the ordered
`submittedChunkIds` array is the source of truth. **Owner decision 2026-07-18: do NOT build the full
`BatchProvider` protocol rewrite** — it would touch the only code path that spends real money in order to remove
risks that are already gone. Revisit only when OpenAI batch (Phase 4) is actually built.
## Known-issues work — Wave 17 (Live Capture durability; owner-reviewed 2026-07-18)
⛔ **CLOSED by owner decision 2026-07-18 — do NOT re-promote any of these:** the shared
**`RecoverableArtifactTransaction` engine**; the bundled **Recovery screen** (Validate/Retry/Export/**Abandon**); the
**companion-persisted photo UUID** wire migration; and the **conflict/reconciliation UI**. The guarantees are delivered
by other means, consolidation would raise risk, Finder is the recovery surface, and `Abandon` would add a destructive
affordance. The promoted units (`W3.cap-r1`, `-r2`, `-r6`) have shipped. The full review, its five reasons and the
finding that drove it moved verbatim to `SUITE_TODO_DONE.md` §"History moved from SUITE_TODO.md (doc-fix, 2026-11-25)".

## Wave 19 — Notes date-mirror + Quality facet (MERGES/replaces Priority) (owner-reviewed 2026-07-18)
Owner decision from the wishlist review, refined: (a) Notes mirrors its front-matter **date** into Finder tags
(reuse the existing Year/Month/Day/Decade facets — **no** SPEC change); (b) **no author** tags; (c) a **single
rating facet, `Q1`/`Q2`/`Q3`**, that **MERGES WITH + REPLACES the Priority facet** — they were redundant
("how important is this document"). Owner-locked contract: 0–3 scale, **Unrated writes NO tag** (so the wire
only carries `Q1`/`Q2`/`Q3`); `Q3` is highest. Priority is **retired** from public app surfaces and the
phone↔Mac protocol: both companions and the Mac exchange only Q tokens, omitting the field for Unrated.
There is no P alias, migration, or backward-compatibility path. Human-set everywhere, never LLM-emitted:
Notes (front-matter), Reader (edit), Processor's interactive tagging, and the phone companions.
Shared-contract (Tier-2) — SPEC first, then the shared parser, then each app + companions; every code item must
**build + test all three apps**, scratch-only. **This wave REPLACES existing priority UI/plumbing — merge, don't
add a second control alongside.**

## W21 — GUI lane generalization + small hygiene (owner-reviewed 2026-07-28)
**Complete.** W21.vmgui-a…d (one per-app VM table, corpus-free fixtures, Notes and Processor lanes; the gate
rotates one app per run) are in [`SUITE_TODO_DONE.md`](SUITE_TODO_DONE.md).

## Archive Notes — DEVONthink import (owner, 2026-07-17; queued for 2.0, 2026-11-30)

The owner promoted this import from 2.0 into **1.1** on December 5, 2026 (after the 136-item sample pass),
sequenced right after the full 102k corpus conversion (`W49.colab-corpus-convert-full`) and the 1.1 Archive Notes
prerequisites (`W52.notes-multi-date`, `W52.notes-related-notes`, `W52.notes-chip-vertical-padding`). His August 1 condition still applies:
*“We don't want to do that until we're happy with the basic structure of Notes as an app.”* The owner
confirms that condition through `W49.notes-devonthink-ready`. Retain the full import plan as an exception to
the normal plan cleanup convention.

- [ ] **W49.notes-devonthink-import — Migrate the personal DEVONthink databases into Archive Notes [L · Tier-2]** (lane: notes) (uses: build) (blocked-on: W49.colab-corpus-convert-full, W52.notes-multi-date, W52.notes-related-notes, W52.notes-chip-vertical-padding) (needs: owner) — **Owner, 2026-12-09:** the owner confirmed that Archive Notes' basic structure is settled (`W49.notes-devonthink-ready` answered) but does not want the full import yet. Held until he says to start; it still follows the full corpus conversion. — **Promoted to 1.1 (owner, 2026-12-05; unblocked from `W50.v2-release`):** runs after the full 102k corpus conversion (`W49.colab-corpus-convert-full`), the 1.1 Notes prerequisites, and `W49.notes-devonthink-ready`. Build on the verified converter saved in `ArchiveNotes/tools/devonthink-import/devonthink_to_notes.py` and the 2026-12-05 owner decisions in `execution-plans/devonthink-import.md` §§13–14 (skip Trash, keep user numbered tags, map `10 Good`→2★ / `12 Best`→3★, in-place chips, resolve `Photo Database.dtBase2` links to standard `archivereader://` corpus links without importing `Photo Database.dtBase2` as notes, repair spaced `x- devonthink-item://` links and split-spacing OCR, **and merge/carry forward 100% of notes, excerpts, folders, tags, and `archivereader://` links created in Archive Notes during the Phase 1 `Unread`+`P10` test period**, deduplicating against `W49.notes-devonthink-tag-seed` tags) to run the full offline extraction, transformation, combined library build and reconciliation on copies of both databases (~40,000 notes and excerpts + test-period Notes work). [Import plan](execution-plans/devonthink-import.md).

## Owner GUI-pass follow-ups — 2026-07-16 (from the interactive Reader + Processor GUI review)
Surfaced during the owner's live GUI pass. Each is scoped + daemon-buildable unless flagged owner-decision/Tier-2. Legend as above.
### Owner dispositions — Daemon-Report sweep, 2026-07-16
Owner went through the owner-only queue. Recorded here so none of it gets re-surfaced as an open ask:
- **Environment: TCC grants (Accessibility / Screen Recording / Automation) are SET, verified live.** Sessions can
  drive + screenshot the GUI themselves — see `AGENTS.md` → *GUI verification*. The Processor's Keychain
  "Always Allow" is **seeded**, so its GUI launches unattended. ⚠️ **THIS SENTENCE WAS WRONG, and stayed wrong
  for a month — corrected 2026-08-13.** `W21.seed` was worked that day and the login-Keychain prompt **did**
  appear, so the Processor was never actually seeded when this was written. It is seeded NOW. Left in place
  rather than rewritten because it is a dated record of what was believed. **Stop deferring visual checks to the owner as
  "GUI blocked"** — that claim was stale and cost the owner a lot of pointless eyeballing.
## Archive Notes — NEW APP (SHIPPED W0–W8, 2026-07; `execution-plans/archive-notes/00-overview.md` retained)
Owner-specced third Suite app; foundational decisions locked (D1–D10, `00-overview.md §2`). **All waves shipped;
the per-wave plans (`00a`, `01`–`08`) were deleted on ship** (git history + the W0–W8 `[x]` records below are the
account); only `00-overview.md` is retained as the authoritative interface contract. DevonThink informs **only**
the 3-pane browsing shell — everything else (note appearance, link/provenance UI, replication semantics) is
purpose-built for the historian's provenance-first workflow. **R13d removed the former `ArchiveSuite`
marker/exclusion feature; no later convergence work remains for it.** **Confirmed (owner):** the FULL
**ArchiveCore extraction + Reader/Processor migration is W0 — done FIRST** (`00a`), before any Notes-specific work.
### W9 gap-closure — CLOSED 2026-10-11 (W9.e4)

Every Phase A–E item has shipped and `execution-plans/archive-notes/09-gap-closure.md` is deleted; the
completion records are under §W9 in `SUITE_TODO_DONE.md`, and the plan's out-of-scope and deviation lists now
live in `execution-plans/archive-notes/00-overview.md` §17. ⛔ Do not re-file A4 (R13d removed the
`ArchiveSuite` marker on purpose). New Notes gaps are filed as their own items, not under W9.

## Colab month — general segmentation and local document processing (owner, 2026-11-29)

- [ ] **W46.seg-owner-rc-collections — Process several large unseen collections on the 1.0 RC with cloud segmentation to build reusable ground truth for local 2B evaluation and upgrades [S · owner]** (lane: processor,segbench) (uses: light) (blocked-on: W40.h3, W50.v2-release) (needs: owner) — **Owner, 2026-12-09:** moved behind the 2.0 gate. The beta uses model-agreed provisional truth (`W46.seg-general-eval-ship`); these owner-reviewed collection runs remain the human-checked follow-up and feed `W46.seg-general-eval-human-recheck`. — **Owner, 2026-12-06:** replaces the multi-student segmentation packet study (`W46.seg-general-eval-student-handoff` retired; do not send `~/Downloads/document-review-297dcc9042f4863004a677a2.zip` to students). After cutting the 1.0 RC (`W40.h3`), process **4–6 varied unseen collections** (not in the training or screen boxes: aim for correspondence/typed docs, magazines/newsletters/clippings to test `c3`, and at least one handwritten or messy box) through Archive Processor using a **strong cloud segmenter** (e.g., Gemini, ChatGPT, or Claude — independent of both local 2B models) under the normal `c3` article-within-issue rule, completing the blind Flagged Boundary review and skimming the output to fix any obvious splits or merges. **Before starting, designate 2–3 varied collections as a permanent untouched test shelf** (never used for future model training) and the remaining collections as the **upgrade/training pool**. Keep each output folder's `.archivesuite/corrections/gaps-*.json` and the untouched source photo folders intact, then pass back the source/output paths and test-shelf split to unblock `W46.seg-general-eval-ship`. Checklist: `execution-plans/items/W46.seg-general-eval-ship.md`.

- [ ] **W46.seg-general-eval-ship — Evaluate shipped-c1 vs c3 on the owner's RC collections and ship a verified local Mac model** (lane: processor,segbench) (uses: build,machine) (blocked-on: W46.seg-general-train, W46.seg-general-eval-pilot, W46.seg-general-gap-pilot, W47.wh-seg-kit-c3, W46.seg-general-eval-ship-owner-ok) — **Owner, 2026-12-09:** folded into the Closed Beta in rough form (the 1.1 label is dropped). Do not wait for the owner's collection runs. A session processes scratch copies of 4-6 varied unseen boxes (chosen by rule: outside the training and screen boxes; 2-3 set aside as the sealed test shelf) with a cloud segmenter on an approved route, first checking the route works and its cost against the $7 rule (the Processor's Gemini key returned 402 on 2026-12-08). Agreement between two cloud model families stands in as provisional truth; the owner's blind disagreement check is optional. Ship `c3` only if it clears this item's bars on that truth, otherwise `shipped-c1` stays the default. `W46.seg-general-eval-human-recheck` repeats the comparison on owner-reviewed collections later. — **Updated 2026-12-06 (owner):** replaced the 3-round, 6–15 student-hour OneDrive packet protocol with **Option 1 (offline paired replay on the owner's cloud-reviewed RC collections) + optional 1–2 folder live local check**. Once `W46.seg-owner-rc-collections` finishes: (1) freeze both local 8-bit MLX digests (`shipped-c1` `e4e00067...` vs `W47.wh-seg-kit-c3` `seed-47` + frozen `logit_mean_disagree` threshold `0.99593`) and verify zero overlap with training/screen boxes; (2) replay both models offline on the Mac (`$0`) with identical Processor windows and Apple Vision OCR across the owner's collections; (3) stage a single lightweight (~10–15 min) blind disagreement check for the owner covering only the test-shelf gaps where `shipped-c1` or `c3` disagrees with the cloud-reviewed final boundary (plus a ~5% random control slice of agreed gaps) to catch any rare skim oversights; (4) compare both models on exact document grouping, missed starts, false splits, per-collection regressions, and out-of-distribution `checks/100 pages` at ≥98% after-review exactness (with paired collection bootstrap intervals and leave-one-collection-out checks), keeping the 93-gap pilot separate and checking 18 GB Mac load/speed/memory/swap; (5) if `c3` + logprob calibration wins, wire `c3` + `logit_mean_disagree` into `LocalSegmenter.swift` (plus lightweight `reviewSeconds` and 5% blind audit-control logging in `ReviewCorrections.swift`), verify on 1–2 live local folders with the owner, and package the winner. Keep the 2–3 test-shelf collections permanently sealed out of training. Plan: `execution-plans/items/W46.seg-general-eval-ship.md`.

- [ ] **W46.seg-general-label-expand — Extend targeted local segmenter training from upgrade-pool corrections where it pays off** (lane: segbench) (uses: light) (blocked-on: W46.seg-general-gap-pilot, W46.seg-general-eval-ship) — Use the upgrade-pool `.archivesuite/corrections/gaps-*.json` records and confirmed local-2B hard-negative disagreements from `W46.seg-owner-rc-collections` / `W46.seg-general-eval-ship` (keeping the 2–3 test-shelf collections permanently sealed out of training) to measure remaining failure modes and whether further incremental fine-tuning pays off on development boxes and the sealed test shelf. Only propose a separate student labeling batch if real upgrade-pool corrections leave a quantified gap worth paying for; otherwise train from the upgrade pool or close with the measured stopping point.


## Document processing review — W46 (owner, 2026-10-20)

The owner paused processing work for a review of the whole approach: `execution-plans/processing-review/00-plan.md`.
The plan's HOLD QUEUE gate `W46.review-done` now holds every segmentation, OCR, dating, layout, text-layer, model and
sweep item: W41.seg-label-clean-fu1, W41.app-local-seg-publish, W43.seg-date-public, W44.reocr-plan, -spec,
-processor and -reader, W43.sweep, W43.farmshare-ocr-more, W43.open-sweep-more, W43.general-sweep-farmshare,
W43.inkling-farmshare, W43.ppocrv6-farmshare, W43.app-guide-refresh, W42.c41-newspaper-scans, W40.d1, W40.d3 and
W40.d4. The Vision OCR integration (W42.int-s1 to s7, not yet filed) also waits on it. The gate replaces the earlier
parking behind W43.sweep-owner-ok, which would have released all of them with the paid sweep. The Processor UI and
bug items (W40.a5, i1-i3, i5, b3, b4, d2, d5, e8, e12, g3) no longer wait on W42.int-done, so the engine can run
them; d2 and g3 still wait on d1. The review files its own work queue in its Phase 4, then the gate is approved.

**Phase 3, the experiments, filed 2026-10-21 (owner: "File Phase 3 items").** 74 items in the audit's rank order
(`execution-plans/processing-review/10-gap-audit.md` §5), after three cluster-infrastructure items that come first.
None waits on `W46.review-done`, which is approved only in Phase 4. Where an item has free arms and a gateway arm,
it is split: `<id>` runs the free arms (open models, the Claude and ChatGPT plan routes) and `<id>-paid` runs the
Stanford gateway arm after it, behind `W46.gateway-models-ok`; each paid item keeps the $3 rule except
`W46.seg-window-modality-paid` (owner-approved, cap $8.00). An owner judgement pass is split the same way: the item
that builds the sheet, a HOLD QUEUE gate that waits on it (so it is not asked before the sheet exists, and the
preparing session judges the timing), then a `-score` or `-lock` item. A `(cluster: farmshare|sherlock)` marker
names an item that needs a cluster; it is not a uses value, because `worker-state.py` and the Agent Manager refuse
unknown ones. Every cluster item waits on `W46.cluster-waves`. Owner gates in the plan's HOLD QUEUE:
`W46.gateway-models-ok`, `W46.sherlock-ok`, `W46.box-ok`, `W46.truth-bias-owner-ok`, `W46.date-cases-owner-ok`,
`W46.mixed-def-owner-ok`, `W46.seg-boxes-named-ok`, `W46.seg-boxes-owner-ok`, `W46.seg-boxes-overlap-ok`, `W46.fix-marks-set-draft-owner-ok`, `W46.marks-core-owner-ok`,
`W46.rta-gold-ok`, `W46.macos27-ok`, `W46.date-audit-owner-ok`, `W46.seg-truth-owner-ok`, `W46.ocr-hands-owner-ok`,
`W46.place-lines-owner-ok` (the last three filed by the 2026-10-30 measurement audit, `execution-plans/processing-review/11-measurement-audit.md`),
`W46.date-undated-owner-ok` (filed by the standing measurement review's first note, `execution-plans/processing-review/measure-reviews/2026-10-31.md`),
`W46.pairs-redecide-owner-ok` (the solver's tie rule for readers, filed by pass 13, `execution-plans/processing-review/measure-reviews/2026-11-11-2.md`; answered 2026-11-11: floor only).

- [ ] **`W46.measure-review` — the standing measurement review: read the new results, refute-check, rework the queue, re-arm [M · standing]** (lane: segbench) (uses: light) (effort: xhigh) (blocked-on: W46.measure-review-due) — Owner, 2026-10-30; **updated 2026-12-02 (Neon review, Decision 3):** require cross-family refute-checking (never the same model family checking its own findings) and scope queue findings to defects that could change an app route, setting, or recommendation; keep below `TIER RC` so it does not preempt 1.0 release work. Standing, never ticked. `ops/agent/measure-review.py` (the upkeep hook) ticks `W46.measure-review-due` in `## RECURRING` after 12 items finish with a result, not counting the review's own corrections (owner, 2026-11-11); the session follows `ops/autonomous/README.md` §"The measurement review", then `measure-review.py done <sha>` and `plan-edit.sh rearm W46.measure-review-due`. Why: `execution-plans/processing-review/11-measurement-audit.md`.
  Latest pass: [pass 22, 2026-12-09](execution-plans/processing-review/measure-reviews/2026-12-09.md), through 84363ba22. The cadence check counted 12 items. Review spend $0.008 (gateway refuter).
- [ ] **W46.p22-glm-settings-figure — Settle the GLM c3 segmentation figure the Settings table carries [S]** (lane: segbench) (uses: light,paid) — [Measurement review pass 22](execution-plans/processing-review/measure-reviews/2026-12-09.md). The bundled table and four solver profiles pick GLM 5.3 Flash on one run (88.0 of 325 exact pages) that the matched repeat moved to 83.4, past the owner's two-point rule against Claude (+5.54) and Gemini text (+4.31). Run two more matched repeats of the 123 frozen c3 windows on the same pinned OpenRouter route (about $0.43 each; estimate first), so three runs exist. Carry the mean of the matched runs as the table's figure and the measured spread as the pair table's cloud rerun floor, stating the rule in the stage record, and re-solve the four profiles. If any pick changes from the one the owner accepted on 2026-11-24 (W49.proc-pipeline-prune-ok 4), do not ship the table change: block it on an owner gate and ask in the Daemon Report with the figures. Correct the solver assertions with whatever ships.
- [ ] **W46.p22-hydrogen-shipped-routes — Measure the shipped Hydrogen text-only metadata request and OpenRouter OCR route [S-M]** (lane: segbench) (uses: light) — [Measurement review pass 22](execution-plans/processing-review/measure-reviews/2026-12-09.md). Gemini 4 Hydrogen is the default cloud OCR and unified-metadata model (owner, 2026-12-04) while its new text-only metadata API request has no matched accuracy result and the OpenRouter pinned endpoint is unread; on the owner's 96 it tied Gemini 3.8 Flash through the direct API. Run the app's actual text-only Hydrogen metadata request on the frozen 150-document panel; score final dates and fields after the app's trace and propagation, paired against the separate Gemini 3.8 Flash calls and the Gemini 3.7 Flash gateway combined request (the method and reference of `ArchiveProcessor/segbench-results/metadata-gateway-replay.md`). Then read the 96 through the shipped OpenRouter Hydrogen OCR configuration, paired against Gemini 3.8 Flash with the same settings (about $1.10 at the measured per-page rate). Estimate first; at most $4 in all. Add the rows and their cards to ArchiveOCRBench. If the shipped route loses to the incumbent beyond the floor on the 96 or on final dates, ask the owner in the Daemon Report with the figures; the default is his call and this item does not change it. — **Owner, 2026-12-10 walkthrough:** "I authorized using subscriptions for OCR checks. Hydrogen should go through the Google subscription preferably, not the API for $4." Run both halves through the Google subscription (Gemini CLI or an Antigravity subagent, at $0), within its weekly pacing; the Gemini window is at its limit until 2026-12-12. Spend no paid API on this item. If a part cannot be reproduced on the subscription (for example the exact OpenRouter endpoint), measure what the subscription can, state the gap, and ask in the Daemon Report with the price before any paid call.
- [ ] **W46.p22-newspaper-outside-lines — Replay the outside Vision lines of newspaper pages through the shipped reader path [S]** (lane: segbench) (uses: light,machine) — [Measurement review pass 22](execution-plans/processing-review/measure-reviews/2026-12-09.md). LayoutLMv3's +2.3 word F1 on the 15 L9 newspaper pages comes from Vision lines outside PP-DocLayoutV3's boxes; the app keeps those lines as small crops, which the partition result measured at −1.4 NES against dropping them (`layout-partition-fix.md`). On the L9 pages and the 19 photographed clippings, with cached reads where they exist and the shipped Mac reader otherwise, compare end to end: the shipped crops, the outside lines' Vision text used directly, and the lines merged into the nearest region. $0, no cloud reads. Report a paired interval per arm. If the Vision-text arm clears the interval, file the app change as one S item behind the Closed Beta freeze; otherwise close the synthesis follow-up with the figure.













- [ ] **W46.ocr-cells-l4-more — more forms-L4 pages with cell truth, then the cell reading beyond the 3-page bank [M]** (lane: segbench) (uses: light,paid) (cluster: colab) (blocked-on: W50.v2-release) — Split from W46.ocr-family-coverage, 2026-11-17. The only L4 cell truth is the frozen bank's 3 register pages (27 fields; whole 17, table 20, cell 12 of 27, `segbench-results/bench-corpus/regions-cells-20361025.md`). Draw about 20 more L4 ledger/form pages from the 895 at random, draft per-cell truth through the gateway with two readers not under test (2026-10-30: no session reads pages as data), have an assigned reader rule the disagreements on a portable sheet built to the 2026-11-05 sheet rules and **`docs/STUDENT_HANDOFF_STANDARD.md`** (explicit ledger/ditto/blank/crossed-out rules, worked examples, zero jargon, offline verification), freeze a second bank with `regions_cells.py` (relax its one-capability-page check), then read whole/table/cell on Colab (default; Sherlock `PREP_ONLY` fallback) with Qwen3.6 27B and the best reader from the completed `W46.ocr-family-coverage` sweep. The $7 rule applies to the drafting. Progress: `execution-plans/items/W46.ocr-cells-l4-more.md`. **Behind nice-to-have (owner, 2026-11-18); moved to 2.0 (`W50.v2-release`, owner, 2026-11-24):** the cell sheet was declined, not answered; the owner does not know the forms material well enough to rule it (needs an assigned/domain reader before resuming). Drafts ($0.27) and the sheet stay in the bench cache and ~/Downloads/cells-l4-sheet-20261118/.



**Phase 4 done, 2026-11-06 (owner-started Fable session; `execution-plans/processing-review/13-stage-rules/`).** Reconciled with the settings design: its output is
the rule table, one short rule note per stage and the solver's profile test cases, not per-profile decision notes (the
plan's §"Phase 4", rewritten). Twelve notes drafted and verified against every measurement-review pass; the owner's
eleven calls in `14-owner-calls.md` §1 (the settings document beside the output; a "stays on the Mac" switch and no
quality floor; a skipped interview is free on this Mac; Vision for typed and printed pages with the handwriting download
offered; the cascade a route like any other; straighten on, no dewarp or shading; the cluster kit with the continuation
and the handwriting fine-tune ship; no $2.60 personal-key run; second-role dates in the sidecar and the evidence form;
the provisional name rules move to the entity feature; entities on cloud routes always and on the Mac when names rank,
no export yet); the session's picks in §2. `W46.review-done` approved the same day. Filed: the settings build (its own
section above W47), the integration stages (§"Vision OCR's engine"), the app changes and useful-now measurements below,
and the nice-to-have items (§"Nice-to-have, end of project"). Not filed, with the reason: plan-route bench arms
(`seg-locked-plans`, `ocr-plan-chatgpt`; barred by the plan-routes rule, root CLAUDE.md 2026-10-21 and 2026-10-30), a
clippings box (SC0122 is the review's clippings box), the encoding test (already run, `enh-dewarp.md`), the entity
export (POTENTIAL_FEATURES until a user asks). The 16 items the gate held are kept as they stand; `W43.app-guide-refresh`
now takes the rule table as its source.





- [ ] **W46.seg-check-context-time — Time the wider flagged-boundary sheet with the owner [S · Tier-2]** (lane: processor) (uses: build) (blocked-on: W46.seg-check-context, W46.seg-check-context-time-owner-ok, W50.v2-release) — **Owner, 2026-12-09:** not needed to move forward; a nice-to-have kept behind the 2.0 gate. `SettingsSolver.checkSeconds` keeps its current figure. — Owner timing session, after the context strip ships. The existing 3.2 s/gap (92 gaps) was measured on the two-page sheet and is not a measurement of this wider view. Run `ArchiveProcessor/scripts/time-flagged-checks.sh` interactively at the owner's normal pace ($0, cached images, no model or key); it rebuilds a pair-only pack with up to three images either side and orientations, retains old logs, and prints the gate-approval command when Done. The owner answers the gaps and adds notes; after he approves the gate with the run path, the engine scores the new log, states practice/repeated-material limits, records the new result and adjusts `SettingsSolver.checkSeconds` only to the measured figure. Do not repeat the old pair-only timing pack or run a human session unattended. Measurement review pass 15 (P15-7): also score wrong and unsure answers and achieved exactness on known truth, apart from ideal/perfect-correction after-checking figures; seconds alone do not measure achieved accuracy.






- [ ] **`W46.post-read-flag-readers` — a read-poorly flag for the readers other than Apple Vision [M]** (lane: processor,segbench) (uses: light) (blocked-on: W46.capture-warning) — W46.post-read-quality-flag (2026-11-18) shipped the flag for Vision's own readings only: disagreement with Vision ranks the other readers' errors on plain photographs (LightOnOCR 82% caught at 5% false alarms, cross-validated) but a cut fitted there flags 21% of Gemini's good readings of damaged images, and no Swift route returns token log-probabilities. Fit a per-reader rule on real captures (W46.capture-warning) with the open readers' ladder readings beside them (not on the Mac; run on Colab by default), or have the local routes return log-probabilities; same 5% ceiling, same report (`post_read_flag.py`). **Since then (measurement review pass 17):** W47.wh-read-flag-readers (2026-11-19) shipped a per-reader cut for 14 readers fitted on the 96 plain photographs (Gemini 3.7 Flash also on the ladder's 480 defect images); what remains here is fitting and checking them on real captures.









## The settings layer — W46.settings (owner, 2026-11-04; filed by Phase 4, 2026-11-06)

Owner, 2026-11-04: the processing review's output is a way for users to choose their settings, not the owner's
defaults. The design (`execution-plans/processing-review/12-settings-design.md`, the owner's six calls in its §1) is
two interviews, a limits-first sheet with the range view one tab away, three live-inheriting layers with every value's
source shown, and defaults only behind the interviews. Phase 4 (2026-11-06) wrote the rules it applies as one short
note per stage in `execution-plans/processing-review/13-stage-rules/` (the schema in `00-index.md`, the owner's calls in `14-owner-calls.md`, the solver's test cases
in `13-profile-tests.md`), and files its build here. These items replace the integration plan's stages 4 (the measured
table and the router) and 6 (plan this batch), which are not filed. The order is the dependency order: the table first,
since the solver, the sheet and the stage rules all read it.

Every `W46.settings-*` item has shipped; their entries are in `SUITE_TODO_DONE.md`.

### Archive Processor — pipeline simplification, unification & architecture (owner, 2026-11-24)

- [ ] **W49.proc-arch-review — Standing delta architecture and anti-drift review for Processor [S-M · standing]** (lane: processor) (uses: light) (blocked-on: W49.proc-arch-review-due) — Owner, 2026-11-24; **updated 2026-12-02 (Neon review, Decision 3) & 2026-12-05 (streamlined rule):** standing delta-only review on top-range models (`GPT-6.2 Astra`, `Fable`, or `Neon`). On **routine 12-commit cadence passes**, **alternate** model families (Claude one pass, Codex the next) and rely on **failing-test-first** lean two-step verify items as the mechanical refute check (no cross-family ping-pong on routine passes). Keep full **two-family pairing** (cross-family refute-check + independent second-eyes hunt) at **major milestones and pre-RC gates** (`1.0 RC`, `1.1 RC`). **No unqueued candidates in `old/` (owner, 2026-12-05):** write every pending bug candidate directly into `verification/SUSPECTS.md` (which Agent Manager tracks automatically) or queue a concrete `W49.proc-arch-review-refute-<date>` item in `SUITE_TODO.md` + `.maintenance/AUTONOMOUS_PLAN.md` in the same commit (`check-tracker-sync.sh` enforces this). Triggered automatically via `ops/agent/arch-review.py` in `upkeep.sh` every 12 Processor source commits and at milestone gates. Reviews only commits since last review SHA against 5 failure classes: (1) multi-path drift across fresh/resume/batch/Live Capture, (2) uncoordinated local-model subprocesses or >10 GB memory regressions, (3) additive-only UI bolted beside legacy controls or default-surface clutter violating `CLAUDE.md` §"Progressive disclosure" (owner, 2026-12-04), (4) new inline `#if DEBUG` `*TestDriver.swift` files in the app target, (5) silent failure swallowing. Files focused follow-ups, runs `ops/agent/arch-review.py done <SHA>`, and rearms `W49.proc-arch-review-due`. **Last reviewed: `a315ac36d` (2026-12-08, routine cadence pass `4f0cb1b61..a315ac36d`, Claude Fable 5.1 with one Opus 5.5 companion reader, 15 macOS Processor source commits plus ProcessorCore, shared ArchiveCore and both capture companions). Filed S-222–S-229 for failing-test-first verification (two Mac, six companion); the cadence helper now counts `ArchiveProcessor/ProcessorCore/Sources` too. The next routine pass goes to Codex and starts after `a315ac36d`.** [2026-12-08 record](old/W49.proc-arch-review-20261208-a315ac36d.md) · [2026-12-06 delta record](old/W49.proc-arch-review-20261206-4f0cb1b61.md) · [2026-12-06 record](old/W49.proc-arch-review-20261206.md) · [2026-12-04 record](old/W49.proc-arch-review-20261204.md) · [2026-12-02 record](old/W49.proc-arch-review-20261202.md) · [2026-11-30 record](old/W49.proc-arch-review-20261130.md).
- [ ] **W49.proc-s222-verify — Hold phone-initiated session completion until every transport drains [S]** (lane: processor) (uses: build) — [`S-222`](verification/SUSPECTS.md#s-222--a-phones-session-complete-can-close-another-phones-open-group-while-pages-are-still-pending). 1. On unpatched code, reproduce with the LAN listener (page 1, a direct heartbeat with one page pending, then `POST /session/complete`) and through a relay session-complete marker in the FileRelay driver; have a second model confirm the premature completion. 2. If confirmed, give `completeAllOpenDocGroups` and `completeRelaySession` the same drain rule as Finish (`phonePendingActive`), refuse the completion so the phone retries, keep the S-123 regression and the Drive and Android USB controls green, and record in the DONE entry that the current companions no longer call `sessionComplete()`.
- [ ] **W49.proc-s223-verify — Tell the user when a vocabulary CSV import is refused [S]** (lane: processor) (uses: build) — [`S-223`](verification/SUSPECTS.md#s-223--a-csv-vocabulary-import-with-one-stray-quote-silently-imports-nothing). 1. On unpatched code, write a failing test that `Labor,"unfinished` and a non-UTF-8 file leave the Tag Vocabulary sheet unchanged with no message. 2. If confirmed, surface the refusal inline in the sheet (a transient hint under the editor naming the field or line; no new permanent chrome, per `CLAUDE.md` §"Progressive disclosure"), keep the S-214 CSV regressions green.
- [ ] **W49.comp-s224-verify — Say when phone uploads are paused by a failing session save, and let Clear recover [S · Tier-2]** (lane: processor) (uses: build) — [`S-224`](verification/SUSPECTS.md#s-224--phone-uploads-stop-while-the-session-cannot-be-saved-and-the-banner-says-to-wait). 1. On unpatched iOS (simulator) and Android (emulator, `-no-window`), make the session writer fail and capture a page; confirm no upload or segment signal leaves while the banner says "keep the app open"; on Android also fail the set-aside move and press Clear. Have a second model confirm. 2. If confirmed, make the banner say uploads are paused until the phone can save, keep retrying, and make Clear always recover; check that a healed save resumes every held upload and signal.
- [ ] **W49.comp-s225-verify — Block on a missed Android camera shot as iOS does [S]** (lane: processor) (uses: build) — [`S-225`](verification/SUSPECTS.md#s-225--a-failed-android-camera-shot-is-reported-only-on-a-status-line-that-the-next-upload-overwrites). 1. On the unpatched emulator, inject a CameraX capture error while an upload settles and record how long the error text survives. 2. If confirmed, give Android a blocking missed-capture dialog or persistent error state matching iOS's "Photo not captured" alert, and keep the normal shot path clearing the status.
- [ ] **W49.comp-s226-verify — Withdraw pages missing at relaunch from the Cloud segment roster [S · Tier-2]** (lane: processor) (uses: build) — [`S-226`](verification/SUSPECTS.md#s-226--a-page-missing-at-relaunch-stays-in-the-cloud-segment-roster-so-the-mac-waits-for-it-forever). 1. On unpatched code, end a segment with one page pending, remove its JPEG from the scratch session folder, relaunch, and scan the relay store with the FileRelay driver; confirm the segment stays deferred after every surviving page arrives. 2. If confirmed, make restore withdraw missing pages from the roster on both companions (or let the Mac accept a roster with known-lost seqs), and keep the S-190 intact-roster control green.
- [ ] **W49.comp-s227-verify — Name a pending segment signal in the Mac's wait text instead of a photo [S]** (lane: processor) (uses: build) — [`S-227`](verification/SUSPECTS.md#s-227--the-mac-says-n-more-photos-when-the-phone-is-only-retrying-an-end-segment-signal). 1. On unpatched code, send a heartbeat whose count comes only from a pending segment signal and read `LiveCaptureView`'s wait text. 2. If confirmed, carry or infer the distinction and word the wait accordingly, keeping Finish held exactly as now.
- [ ] **W49.comp-s228-verify — Retire an already-uploaded Android page after a refused delete [S]** (lane: processor) (uses: build) — [`S-228`](verification/SUSPECTS.md#s-228--an-uploaded-page-can-linger-on-android-after-a-failed-delete). 1. On the unpatched emulator, confirm the delete of a page whose upload lands first and make the gallery save fail; confirm the page and its JPEG remain. 2. If confirmed, fall through to ordinary retirement for a confirmed page, as iOS `performDelete` does.
- [ ] **W49.comp-s229-verify — Resend held Android segment signals in segment-end order [S]** (lane: processor) (uses: build) — [`S-229`](verification/SUSPECTS.md#s-229--android-can-resend-held-segment-signals-in-a-different-order-from-the-one-the-segments-ended-in). 1. On unpatched Android, hold the save, end segment B, delete a page from the earlier segment A, release the save, and record the order of segment markers in the scratch relay store. 2. If confirmed, send held signals in segment-end order on both companions.













## Archival containers — W47 (owner, 2026-10-21)

Repository, place, collection title, collection number, accession, series, container, folder and folder title for
every item, worked out from label photos (Route A) or a labelled folder tree (Route B), and corrected in one place,
the Reader. Every field is optional. The owner's corpus is one test case, not the design target: the owner asked
that the two common routes work for any user. The assessment, the measured corpus figures, the field list with its
Zotero mapping and the design are in `execution-plans/containers/00-plan.md`. Approved and filed 2026-10-21 (owner:
"file as drafted", with Accession and Series as fields and the two routes). This reverses the 2026-07-15 ruling
that removed the Box > Folder > Document hierarchy as out of scope. Owner gates in the plan's HOLD QUEUE:
`W47.ct-truth-owner-ok`, `W47.ct-truth-revise-owner-ok` (the second label sheet), `W47.ct-truth-final-owner-ok` (the third, short label sheet), `W47.ct-design-ok` (blocked-on: W47.ct-read, W47.ct-read-paid: the paid arm's figures go into the same review, 2026-11-06) (blocked-on: W46.p12-wording: ct-read.md's recommendations corrected before the review reads them, measurement review pass 12, P12-4), `W47.item-fields-owner-ok`. No app code is written before `W47.ct-design-ok`.


## The withheld features — the owner's calls of 2026-11-19 (W47.wh)

The owner answered the withheld-features sheet on 2026-11-19 (`execution-plans/processing-review/13-stage-rules/14-owner-calls.md` call 15; the entries are `16-withheld-review.md`). One item for each feature he released, and one for the work each "ask again later" waits on, except where an open item already is that work (W46.enh-power-run for glare, W46.capture-warning for the retake warning, both behind nice-to-have at his word). The eight he kept withheld need no work.


## Processor local OCR setup


## Known limits are queued, accepted or asked (owner, 2026-11-19)

Owner, 2026-11-19 walkthrough: the Luna label cost sat in ArchiveProcessor/KNOWN_ISSUES.md with no item, found only
because the owner asked. "It's important to not just let problems like this accumulate." The rule is in CLAUDE.md,
"Definition of done": every KNOWN_ISSUES bullet carries a disposition, `(queued: TAG)`, `(accepted: reason)` or
`(asked: GATE)`.

- [ ] **W49.corpus-legacy-retire — retire the apps' legacy archive paths once the archive is adopted [M · Tier-2]** (lane: suite) (uses: build,vm) — **Owner, 2026-12-09:** retire everything in the apps that is specific to the owner's old corpus now, in the Closed Beta, rather than after adoption. He will test with the Phase 1 converted slice (`W49.colab-corpus-convert`) and convert the rest later. Before shipping, prove two things and record them: (1) the Phase 1 slice, or the conversion plan's six-document proof set if the slice is not finished, opens and works in Reader and Notes with the legacy code removed; (2) the Colab conversion pipeline and the adoption tool call nothing this item removes, so Phase 2 can still run. — Filed by W49.corpus-adoption-tool, 2026-11-27 (owner call 31: put the legacy conventions in the adoption tool, then retire them from the apps). Remove the Reader's Red Means Box, Purple Means Folder prompt and root preset, the named `Archival Photos` / `Archival Photos JPEGS` lookups in Reader and Notes, and Processor's Tools ▸ Read Box and Folder Labels. **Owner, 2026-12-09 walkthrough:** also retire the page-kind rules that read the owner's personal Finder tags (`PageKindName.fromFinderTags`: `Clippings` makes the kind clippings, `Handwritten` and `Statistics` break an unsure classifier call; they came from his 2026-11-13 walkthrough call (c)). Other users have no such tags. First record what removing them changes on the 96 and on the 19 photographed clippings (kinds, readers chosen, scores where truth exists); `W52.newspaper-clipping-column-gate` then recognises clippings by shape. Keep the general paths named in the [audit](old/W49.corpus-specific-audit-20261121.md): folder maps, trusted OCR reuse, capture-time label reading and explicit original links. Update `SPEC/tag-format.md` and `SPEC/containers.md` in the same change.
- [ ] **`W49.colab-corpus-convert` — Phase 1 scoped Colab re-OCR & metadata conversion of `Unread` AND `P10` items onto the 2 TB external HD [L · Tier-2]** (lane: colab) (uses: light,build,long-clock) (cluster: colab) (blocked-on: W40.h3, W52.proc-glyphless-font-build, W52.place-print-vision-hybrid, W49.proc-unified-signals-verify, W52.historical-dates-v2, W49.proc-note-link-switch-verify, W49.proc-note-link-residuals, W49.note-link-final-check) — Owner, 2026-12-04; **pre-approved & scoped 2026-12-05 (`W49.colab-corpus-convert-owner-ok` approved):** converts only items tagged **`Unread` AND `P10`** (11,421 dual-tagged PDFs plus 2,370 enclosing label PDFs, totaling 17,228 source pages) from `~/Desktop/Google Drive/Archival Photos/` + `Archival Photos JPEGS/` (strictly read-only) onto the 2 TB external HD so the owner can test Archive Reader (preserving the exact folder structure and existing `P10`/`Unread` Smart Folders) and Archive Notes (with tags seeded by `W49.notes-devonthink-tag-seed`). Hard budget cap **≤ 50 Colab compute units** (**`$0` paid API**; Mac `PageKindClassifier` + orientation check → Colab L4 `Qwen3.5-9B` for typed/printed, A100 `Qwen3.6-27B-FP8` for handwritten/hard mixed, L4 `GLM-OCR` for broadsheets; free `google.colab.ai` Gemini 3.8 Flash primary / L4 `Qwen3.5-9B` fallback for metadata; Mac Apple Vision fallback on clean high-confidence typed pages only if Stage 0 projects over cap). No subject tagging; undated files dated; matching partial dates/decades upgraded (conflicts preserved); `Checked Date` partial dates untouched; upgraded Page-1 invisible text layer; Stage 0 auto-continues if all mechanical checks & budget pass; saves `test-corpus-baseline.json` for lossless carry-forward into `W49.colab-corpus-convert-full`; skips Stage 5 swap. Plan: [`execution-plans/colab-corpus-conversion.md`](execution-plans/colab-corpus-conversion.md).
  [Current Phase 1 checkpoint and pilot size review](execution-plans/items/W49.colab-corpus-convert.md).
  **Owner, 2026-12-10:** Phase 1 only makes the files usable for his testing, not a final conversion; adequate is enough. Only models that run on Colab L4 or T4 cards: the hard route drops the A100 and Qwen3.6-27B (Qwen3.5-9B on the L4 is the measured default; a page it cannot read is recorded, not escalated to an A100). No Gemini usage: metadata uses the open-weight L4 route, not `google.colab.ai` Gemini. Colab units are in surplus; the 50-unit cap stands until he changes it.
- [ ] **`W49.colab-corpus-convert-full` — Phase 2 full ~102k corpus conversion onto the 2 TB external HD with lossless carry-forward of Phase 1 Reader & Notes work [L · Tier-2]** (lane: colab) (uses: light,build,long-clock) (cluster: colab) (blocked-on: W49.colab-corpus-convert, W49.colab-corpus-convert-full-owner-ok) — Owner, 2026-12-05: after the owner finishes testing Reader and Notes on the `Unread`+`P10` subset (`W49.colab-corpus-convert`) and approves `W49.colab-corpus-convert-full-owner-ok`, convert the remaining ~102k corpus onto the 2 TB external HD (hard cap **≤ 200 Colab compute units**, **`$0` paid API**, same item-type routing & free-only fallbacks). Run a carry-forward reconciliation pass against `test-corpus-baseline.json`: preserve exact Reader root GUID and every Phase 1 `document UUID` / `file UUID` / XMP `identity` so all Archive Notes `archivereader://` links stay unbroken, and carry forward all Archive Reader edits (`origin: "user"`, `Read`/`Unread`, `P10`, subjects, dates, `Checked *`, item fields, entities, containers, rotations, manual OCR) with user edits always winning. Followed by Stage 5 verification, OneDrive backup of originals, internal-HD swap, and `W49.notes-devonthink-import`. Plan: [`execution-plans/colab-corpus-conversion.md`](execution-plans/colab-corpus-conversion.md).
- [ ] **`W49.proc-read-flag-newspaper-app` — the read-poorly flag on newspaper pages read in regions [S]** (lane: processor) (blocked-on: W46.p20-newspaper-scope) (uses: build,machine) (blocked-on: W46.p18-newspaper-flag-counts, W46.nice-to-have) — **Owner, 2026-12-09:** folded into the Closed Beta in rough form (the 1.1 label is dropped). Ship this flag now as calibrated on the 15 scanned newspapers, without waiting for the photographed-newspaper truth; this supersedes the 2026-12-02 deferral. Do not surface the calibration evidence to users: omit the run-summary sentence about 15 scanned pages that the text below asks for, and keep that fact in the measurement card only. The first check on the app's own images still applies. `W46.newspaper-recheck-human` re-scores the cut on the checked photographs later. — **Deferred to next release / post-1.0 (owner, 2026-12-02 Neon review; decoupled from `W50.rc-reverify`; earlier 2026-11-24 `W49.proc-pipeline-prune-ok`):** wait until photographed newspapers (`W46.newspaper-photo-truth`) are calibrated too. W49.proc-read-flag-newspaper's app half (`ArchiveProcessor/segbench-results/post-read-flag-newspaper.md`). For a page read in regions, Vision reads each image the plan hands the reader (regions, then outside crops), their texts are joined in that order and compared with the reading by `ReadQualityDisagreement.similarity`; flag at 0.45 or more, one cut for every reader but Vision (pooled over 27 region readers on the 15 L9 scans; a system left out of the fit held 6% at the lower fitted cut). The run summary says "15 scanned newspaper pages, 14 from one collection". First check the cut on the app's own masked crops: dump the 15 L9 plans (`layout_partition_plans.sh`), read their images with Vision and score the cached PaddleOCR-VL partition reads (`layout-partition-score/reads/partition`) as `post_read_flag_newspaper.py` does; if the good ones go over 5% there, report it rather than ship. Measure the time Vision adds a page. Pass 18: give scan-only evidence (14 of 15 from one collection), distinguish photographed pages whose false-alarm rate is unknown, and use the eligible-region baseline from W46.p18-newspaper-flag-counts. Pass 20. Use verified pages from the first four in sample order as a failure check. Report how many were kept and give scan evidence separately. **W46.layout-photo-newspapers, 2026-12-09:** on 19 photographed clippings (provisional, model-agreed truth; `segbench-results/layout-photo-newspapers.md`) the whole-page tile flag at 0.20 flagged 4 of 11 good whole readings and caught 7 of 8 poor; the region flag at 0.45 flagged 0 of 14 good plan readings and caught 2 of 5 poor. Recorded only; the owner's 2026-12-09 call ships both on the scan calibration.
- [ ] **`W49.proc-read-flag-newspaper-whole-app` — the read-poorly flag on newspaper scans read whole, against Vision on 3 x 3 tiles [S]** (lane: processor) (blocked-on: W46.p20-newspaper-scope) (uses: build,machine) (blocked-on: W46.p18-newspaper-flag-counts, W46.nice-to-have) — **Owner, 2026-12-09:** folded into the Closed Beta in rough form (the 1.1 label is dropped). Ship this flag now as calibrated on the 15 scanned newspapers, without waiting for the photographed-newspaper truth; this supersedes the 2026-12-02 deferral. Do not surface the calibration evidence to users: omit the run-summary sentence about 15 scanned pages that the text below asks for, and keep that fact in the measurement card only. The first check on the app's own images still applies. `W46.newspaper-recheck-human` re-scores the cut on the checked photographs later. — **Deferred to next release / post-1.0 (owner, 2026-12-02 Neon review; decoupled from `W50.rc-reverify`; earlier 2026-11-24 `W49.proc-pipeline-prune-ok`):** wait until photographed newspapers (`W46.newspaper-photo-truth`) are calibrated too. W49.proc-read-flag-newspaper-whole's app half (`ArchiveProcessor/segbench-results/post-read-flag-newspaper-whole.md`). For a newspaper page read whole (Qwen3.6 27B always; any reader when the layout model is missing, the detector fails or the kind is uncertain), cut the image into 3 x 3 equal tiles, read each with Vision, join the lines and compare with the reading by NewsBench's bag-of-words F1 (risk 1 - F1); flag at 0.20 or more, one cut for every reader, in place of the reader's whole-page cut on those pages (pooled over 12 whole-page readers on the 15 L9 scans: 0/53 good flagged, 104/109 answered poor caught; refitting by page and by system tests the fitting procedure, with the 0.20 cutoff selected on these scans). Port the bag-of-words F1 into Swift with a parity test against `ocr_scorers.newsbench`. First check the cut on the image the app hands Vision (it may be downscaled from the frozen original); if good readings go over 5% there, report it rather than ship. Measure the time it adds a page (about 2 s on the bench). The run summary says "15 scanned newspaper pages, 14 from one collection". Pass 18: check the designated Qwen3.6 27B reader explicitly against the tile partner, first using any existing matched reads with the endpoint and image preparation identified. Report the per-reader false alarms and misses, the number of scorable pages and any route mismatch. If matched deployed-route evidence is unavailable, say so and report the unresolved check before claiming calibration for that reader. Gemini’s three pages and the 27B’s separate FarmShare truth score cannot establish it. Distinguish photographed newspapers, whose rate is unknown. This condition authorizes no new uploads or paid calls. Pass 20. Use verified pages from the first four in sample order as a failure check. Report how many were kept and give scan evidence separately. **W46.layout-photo-newspapers, 2026-12-09:** on 19 photographed clippings (provisional, model-agreed truth; `segbench-results/layout-photo-newspapers.md`) the whole-page tile flag at 0.20 flagged 4 of 11 good whole readings and caught 7 of 8 poor; the region flag at 0.45 flagged 0 of 14 good plan readings and caught 2 of 5 poor. Recorded only; the owner's 2026-12-09 call ships both on the scan calibration.
- [ ] **`W49.zotero-library-sweep` — the Zotero library re-OCR sweep, moved from Vision OCR [M]** (lane: processor) (uses: light,machine,long-clock) (blocked-on: W50.v2-release) — Owner, 2026-11-20 walkthrough of 06:07 (call 24; moved to 2.0, 2026-11-28): move it here from Vision OCR's TODO.md §2 "The Zotero library sweep" (step 1 surveyed 15,901 attachments on 2026-08-13; superseded, re-run needed). Re-run the read-only survey with the Processor's own classifier, report which scans are worth re-OCRing and the space and time, and ask the owner before anything is written. The library is read-only to the survey.
- [ ] **W49.storage-spotlight — Decide and verify optional Spotlight publishing [M · Tier-2]** (lane: suite) (uses: build) (blocked-on: W49.storage-notes-zotero, W49.storage-spotlight-owner-ok, W50.v2-release) — Deferred to 2.0 (owner, 2026-11-27 walkthrough). Ask about publishing defaults and archive privacy before changing behavior. Verify any approved backfill, rebuild, cleanup and result opening (Spotlight On vs. Off; Finder-tag writing/mirroring was dropped in `W49.storage-finder-drop-mirror`). [Design](execution-plans/storage-simplify.md).


## Archive Processor — automatic segmentation (owner, 2026-10-05; before the W40 freeze)

The owner's original goal for the project, last tried in spring 2026 with a per-page method that "never got near
usability". Plan: `execution-plans/segmentation/00-plan.md` (Part 1 for the owner, Part 2 the detail). A bake-off
on the owner's five ground-truth boxes, scored by the share of pages that land in an exactly right document, then
the owner's decision, then a build only if the result is usable. The Processor ledger and journeys
(`W40.b3`, `W40.d1`-`d4`) wait on `W36.seg-decision`; `W40.a1` no longer does (2026-10-07). Items marked
OWNER sit in the plan's HOLD QUEUE.


The build, from `04-options-build.md` Part 2, has shipped: every `W36.seg-opt-*` item is in `SUITE_TODO_DONE.md`.

## Archive Processor — transcription and segmentation bake-off on OpenRouter (owner, 2026-10-11)

A socOCRbench-style bake-off on our own documents. No transcription bake-off has ever been run for Archive Processor,
and segmentation's local runs stopped at 12B. The owner's three questions, which W41.report must answer in plain terms:
1. **Users with more memory.** What the app should offer users whose Macs have more memory than ours (which local
   models, at what quantisation, for which kinds of page, at what speed), for 18, 32, 48 and 64 GB. Not a question
   about buying a Mac for this project (owner, 2026-10-11: set aside).
2. **The paid hierarchy.** For typical US archival documents, the recommended order of paid models, and whether it
   changes by kind of page: printed, typewritten, handwritten, mixed; period; forms and tables; the quality and
   resolution of the photograph; the size of the original.
3. **Segmentation.** The best approach, and whether cheaper models than Gemini or Claude segment well enough.
4. **The bulk route on FarmShare.** The owner holds more than 100,000 archival photos and about as many scanned
   newspaper pages, so paying per page, or spending a subscription on them, is a real cost. FarmShare (Stanford's
   free shared Linux cluster for coursework and unsponsored research; GPU nodes with four NVIDIA L40S each, 48 GB per
   card) could run open-weight models on all of it for nothing. Which model is best there, at the precision
   FarmShare would run it, how many pages an hour it reads, and what the whole corpus would take, set beside the
   cost per 1,000 pages of the best paid route and of the subscription route.

The API is OpenRouter: one key, Keychain service `com.archiveprocessor.app`, account `OpenRouter` (added by the owner
2026-10-11); it reaches the open-weight models and the cloud leaders alike (prices checked 2026-10-11 on
openrouter.ai/api/v1/models). Zero Data Retention is OFF by the owner's choice (2026-10-11: the images are not secret), so every listed model is reachable. OpenRouter routes each call to one of several providers, which serve open models at different precisions (bf16, fp8, fp4): pin one provider per model for a whole run and record the provider and precision in every row, or two rows of one model are not comparable. Never write to the real corpus: sample pages are COPIED to scratch. Money: each item
states its cost before calling and stops at its cap; the $3 rule (root CLAUDE.md, "Spending money") applies to each
item in total, and any item whose measured estimate passes it asks the owner first.

## Reader ↔ Processor — flag poor OCR and read it again with a better reader (owner, 2026-10-16)

The owner wants a reader of the archive to be able to say "this file's transcription is not good enough" and get it
read again by a better model, picked from a ranked list. The ranking depends on the kind of document, and it changes if
the user corrects the kind, for example from typewritten to handwritten. He called it an important integration between
the two apps, outlined the features, and left the design to us.

All four items shipped (W44.reocr-plan, -spec, -processor, -reader; `SUITE_TODO_DONE.md`); the contract and its design
record are `SPEC/improve-ocr.md`. One follow-up remains:


## Archive Processor — a broader benchmark corpus and the pre-release model sweep (owner, 2026-10-16)

The owner asked for two things. The first is a model sweep and more benchmarking near the end of the queue, so
that the models the app recommends are current at release. The second is a rethought benchmark corpus with more
documents, more kinds of document, more periods and more scripts, not only his own boxes. The app is built for other
researchers, and their documents will not look like his. The 96 adjudicated truth pages are all from his US archival
photographs. ArchiveOCRBench's model choices have come from the owner's four bake-off questions, not from any
leaderboard.

**What an interactive session found on 2026-10-16.** It checked the open-model chart at
`dashboard.interconnects.ai/extra#aa-open-models`, which is the Artificial Analysis Intelligence Index snapshot of
2026-10-15 with 27 models. Only two of them have been run here. Qwen3.8 27B ran on FarmShare and scored 93.10 NES,
against 95.25 for Qwen3.6 27B. GLM-5.3 Flash has been measured for segmentation only, and its OCR has never been
measured. Fourteen of the 27 take images on OpenRouter, eleven are text-only and cannot read a page, and two are not
on OpenRouter (Qwen3.8-Flash-Next and Nex-N2-Pro). That index measures text reasoning, so it is the wrong screen for
OCR. socOCRbench (`noahdasanaike.github.io/posts/sococrbench.html`, last updated 2026-07-31) is closer to our
material, but it ranks Qwen3.6 27B near its bottom (about 0.44 NES), while that model is our best open reader. An
outside table can suggest candidates, but only our own pilot can rank them.

**Order.** The corpus comes first and can start now, because research, licences and any owner adjudication take the
longest, and the sweep needs the corpus. The sweep runs last, after the integration of Vision OCR's engine and the
segmentation work, so that it sees the newest releases. It still runs before the release candidate, because its
results change the app's catalogue and model guide, and `W40.h2` has to verify that code at HEAD. `W40.h2` therefore
waits on `W43.app-guide-refresh`.

## Vision OCR's engine — newspaper rows fused across columns, moved from Vision OCR (owner, 2026-10-16)

The owner called Vision OCR's queue done on 2026-10-16 and moved its last open item here, to be worked on the engine
after it moves into this repository (`execution-plans/integration/00-plan.md`, Stage 1). Its full record, with the
measurements and what was tried, stays in `~/Claude/vision-ocr`: `ops/autonomous/QUEUE.md` (entry
`c41-newspaper-scans`) and `BUGS.md` C41 and C39. The files it names under `$STATE` are in
`~/.local/state/visionocr-autonomous/`.

**The integration stages, filed by Phase 4 (2026-11-06).** `execution-plans/integration/00-plan.md` (approved 2026-10-14)
is built as the items below: stages 1, 2, 3, 5 and 7 as the plan writes them, with the rules Phase 4 decided folded
into stages 3 and 5; stages 4 and 6 are replaced by §"The settings layer — W46.settings (owner, 2026-11-04; filed by Phase 4, 2026-11-06)". `W42.int-done` (the plan's HOLD QUEUE dependency
marker for the Processor's W40 items) now waits on `W42.int-s7`.






- [ ] **`W42.int-s7-standalone` — Vision OCR's own retirement: the notice and link, the updater shutdown and the final release [S · owner]** (lane: suite) (uses: build) (blocked-on: W40.h4) (needs: owner) — split from W42.int-s7 by the owner, 2026-11-17: leave Vision OCR's GitHub pages, releases and updater as they are until the replacement (Archive Processor) is complete and released. Then an interactive cross-project session does the work in `execution-plans/items/W42.int-s7-standalone.md` (the notice and link, and the updater shutdown) in ~/Claude/vision-ocr and the owner cuts the release. There is nothing to import or reuse: Archive Suite treats Vision OCR users as new users. No engine session writes the vision-ocr repository or anything public for Vision OCR.


## Autonomous daemon — use both subscriptions (owner, 2026-10-04)

Owner, 2026-10-05: one session at a time leaves the Claude five-hour window unused, because sessions spend most
of their time in builds, tests and the VM; "the point of running multiple sessions would be to actually use the
full usage window". Made the daemon's next work, ahead of everything else in the queue. Replaces the single
W35.lanes item of 2026-10-04. Research (worktrees, lock-file claims, pace-aware slot sizing, per-lane pauses,
staggered starts, the subscription policy) and the design are in the plan.

**Efficiency plan, rounds 3-4 (queued 2026-10-07).** Owner, 2026-10-07: lock less, and make more independent
items that several workers can run at once. Plan and evidence: `~/Claude/Agent Manager/EFFICIENCY-PLAN.md` and
the three `analysis/*-2026-10-07.md` files beside it. Rounds 1-2 are built; item 14 (`W35.warm-dd`) shipped in `SUITE_TODO_DONE.md`.
## W40 — verification phase: prove the Suite works (owner-approved 2026-10-04)

The next work once the build queue above is exhausted. Plans: `execution-plans/verification-phase/00-owner-plan.md`
(the owner's version, with the open decisions) and `01-daemon-plan.md` (method, phase rules and item detail).
Order lives in the plan's `### TIER 7` block. The owner approved it on 2026-10-04 (the three owner gates are in `SUITE_TODO_DONE.md` §W40), so
`W40.a1` waits only on the owner's approval and the gate-relevant items (see the note below). Items marked OWNER sit in the plan's HOLD QUEUE and are
never auto-picked; an `-owner-ok` line ticked `DECLINED` sends its dependant to the fallback in rule 11 of the
daemon plan. Reproduced bugs this phase finds are filed here as `W40.fix-<slug>` with a severity (rule 8).

**Archive Processor's items wait for the integration (owner, 2026-10-14).** Vision OCR's engine is to be brought into
Archive Processor (plan: `execution-plans/integration/00-plan.md`), so Archive Processor is verified once, on the
integrated app. Its items (a5, b3, b4, d1-d5, e8, e12, g3, i1-i5) are `(blocked-on: W42.int-done)`, a HOLD QUEUE gate
ticked when the integration is built. Reader, Notes and the suite-wide checks carry on. Knock-on waits through their
existing edges: b5 (on b3), d11 and e4 (on d1), and h2. c1 is not held, because Notes' d9 needs it. The suite-wide
checks that run now (e1-e3, e5-e7, e13) also cover today's Archive Processor; its part of them is re-run at h2.

**Order loosened 2026-10-07 (owner: "Start the independent parts now").** The edges that encoded the feature
freeze rather than a real order are gone: `W40.a1` no longer waits on `W36.seg-decision`, `W24.cal1`,
`W22.mixed-batch-fu2` or `W12.dedup-fu1`; `W40.b0`, `d6`, `e5`, `f1` and `f2` wait on nothing; `e1`, `e6` and `e7` wait
on `a1` rather than `a3`. The freeze is now per area: only an app's ledger and journeys wait for that app's
unfinished features — Processor `b3` and `d1`-`d4` on `W36.seg-decision`, the Reader and Notes ledgers `b1`/`b2` on
`W24.cal1` (their journeys follow through `b1`/`b2`). Rule 7 of the daemon plan says the same.

- [ ] **`W40.i4` — real-iPhone pass on the owner's phone (Part B on TestFlight Beta 1) — OWNER** (lane: processor) (uses: light) (blocked-on: W40.i5, W40.i5-usb, W40.h3). Owner, 2026-10-29: Part A (cable) ran 2026-10-31 (`iphone-1-returned.md`), fixes shipped 2026-11-01. **Owner, 2026-12-02 (Neon review, Decision 4):** fold Part B (Wi-Fi + Drive relay) directly into `1.0.0-beta.1` TestFlight dogfooding after `W40.h3` (blocks `W40.h4`, not `W40.h3`, so Part B is tested once on the real TestFlight build instead of on a 7-day dev build). Detail: `execution-plans/verification-phase/01-daemon-plan.md` and `execution-plans/v1-release-readiness.md`.

- [ ] **`W40.h4` — owner acceptance pass with the ledgers & Closed Beta → Public 1.0.0 — OWNER** (lane: suite) (uses: light) (blocked-on: W40.h3, W40.i4, W50.rc-proc-vertical-cjk-warning, W50.rc-branding-trademark-icons, W50.rc2-tier2-signoff, W50.rc3-signoff, W50.beta2-cut). Detail: `execution-plans/verification-phase/01-daemon-plan.md`, `00-owner-plan.md` §Decisions, `execution-plans/v1-release-readiness.md`, and `execution-plans/v1-tier2-hardening.md` (owner acceptance with reconciled ledgers, Tier 2 hardening sign-off, iPhone Part B on TestFlight, 3–5 historian Closed Beta `1.0.0-beta.1` → `1.0.0-rc.N`, pre-release trademark/naming/icon sign-off `W50.rc-branding-trademark-icons`, zero open S1/S2, then Public `1.0.0`).
- [ ] **`W40.token-fix` — the token pass's fix session: read the report, fix what it found, re-arm [M · Tier-2 · standing]** (lane: ops) (uses: light) (blocked-on: W40.token-fix-due) — Standing item, never ticked (W40.token-pass, owner 2026-10-28). The weekly pass (`ops/agent/token-audit.py`, run by the upkeep hook) ticks `W40.token-fix-due` in the plan's `## RECURRING` section when an always-loaded file is over its budget or a session figure is 10% or more worse than the last pass; that makes this item runnable. The session reads `$AGENT_STATE/token-audit/latest.md` and fixes what it can in one session: a guide trimmed by hand, with every rule listed before and after and an adversarial reviewer checking that list (a rule may move but never disappear); prompt steps the engine overrides removed; a noisy script given a summary on stdout and its full output in a log; a hook that dumps a large file narrowed. Anything larger than one session is filed as its own item. It re-measures (`token-audit.py sizes` for the files; the next pass measures the sessions) and records the before and after figures in a dated `W40.token-fix-YYYYMMDD` entry appended to `SUITE_TODO_DONE.md`, in the same commit as the fix; the commit subject names `W40.token-fix` standing alone, e.g. `W40.token-fix (2026-11-05)`, because the engine counts progress only by the bare tag. Then, after the push, `ops/autonomous/plan-edit.sh "/Users/cp1/Claude/Archive Suite/.maintenance/AUTONOMOUS_PLAN.md" rearm W40.token-fix-due '<sha>: <result>'`, which makes this item wait again (the next pass reports a gate left ticked). ⛔ Never `complete` it (plan-edit.py refuses) and never move this entry: the plan and this file both keep it open, which is what keeps check-tracker-sync.sh and check-todo-stubs.sh passing.

### Android Live Capture walkthrough follow-ups (2026-11-30)





## Archive Suite 1.0 release readiness — W50.rc (owner, 2026-11-28)

Owner decisions locked 2026-11-28 (plan: `execution-plans/v1-release-readiness.md`): (1) enroll in the Apple Developer Program for Developer ID signing + Apple notarization of the macOS DMG and TestFlight distribution of the iPhone companion; (2) ship both phone companions (signed Android Release APK + iPhone TestFlight) in the first release; (3) run a 3–5 historian Closed Beta (`1.0.0-beta.1` → `1.0.0-rc.N`) after owner dogfooding before Public `1.0.0`; (4) start the public version line at **`1.0.0`** (with a clean, non-destructive plan for the withdrawn historical `suite-v1.0.0`–`suite-v1.2.0` tags). Independent prep items (`W50.rc-known-issues-audit` through `W50.rc-onboarding-sample`) can run now; convergence items (`W50.rc-docs-sync`, `W50.rc-clean-vm-smoke`, `W50.rc-older-macos-smoke`, `W50.rc-reverify`, `W50.rc-release-kit`) wait on the finite 1.0/Dec-1/1.1 code items.

### Deep-dive audit fixes (2026-12-02 — CLI/MCP, Migration Kit, Manual Review, Reader, Notes, ArchiveCore)

Confirmed source-verified defects from the 2026-12-02 deep-dive audits (lean 2-step verify+fix: write a failing regression test on unpatched code and fix in the same session):


### Tier 2 pre-1.0 hardening sprint — W50.rc2 (owner, 2026-12-06)

Owner-approved balanced hardening across three additive pillars (plan: `execution-plans/v1-tier2-hardening.md`; `$0` marginal API spend via subscriptions; strict S1/S2 bar — log S3 polish for 1.1; every confirmed suspect queued in `verification/SUSPECTS.md` + lean 2-step failing-test-first verify+fix in the same commit; upgradeable to Tier 3 later):

- [ ] **`W50.rc2-core-s142-verify` — Pin ordinary Notes write destinations to the library [S · S1 · Tier-2]** (lane: suite) (uses: build) — [`S-142`](verification/SUSPECTS.md#s-142--ordinary-notes-writes-do-not-pin-the-destination-to-the-selected-library). 1. On unpatched code, test the store's refusal of an unbound directory identity with a scratch stand-in and obtain independent confirmation of any failure. 2. If confirmed, bind note and asset writes to validated library directories.
- [ ] **`W50.rc2-core-s143-verify` — Fence actual predecessor scopes during CLI policy replacement [S · S2 · Tier-2]** (lane: suite) (uses: build) — [`S-143`](verification/SUSPECTS.md#s-143--replacing-cli-grants-can-skip-fencing-an-active-scope). 1. On unpatched code, assert the fencing invariant with deterministic lock scheduling and synthetic grants and obtain independent confirmation of any failure. 2. If confirmed, make scope locking and policy replacement agree on the predecessor generation.
- [ ] **`W50.rc2-core-s144-verify` — Bind MCP cancellation and reply leases to the same request [S · S2 · Tier-2]** (lane: suite) (uses: build) — [`S-144`](verification/SUSPECTS.md#s-144--mcp-cancellation-releases-the-reply-slot-while-the-operation-is-still-active). 1. On unpatched code, exercise actual in-flight cancellation and response publication in a scratch MCP session and obtain independent confirmation of any failure. 2. If confirmed, repair request ownership and verify the following reply and its lease.
- [ ] **`W50.rc2-core-s201-verify` — Pin CatalogueExport destination parent and recheck archive containment [S · S1 · Tier-2]** (lane: suite) (uses: build) — [`S-201`](verification/SUSPECTS.md#s-201--catalogueexportexport-validates-destination-containment-before-discovery-and-publishes-by-raw-pathname). 1. On unpatched code, pause a scratch `CatalogueExport.export` after `checkDestination`, redirect the destination parent into the archive, and confirm writes land inside the archive. 2. Pin the validated destination parent descriptor, recheck archive containment before staging and exclusive publish, and verify an unchanged outside destination still exports cleanly.

- [ ] **`W50.rc2-proc-s182-verify` — Preserve acknowledged capture JPEGs across retries [S · S2 · Tier-2]** (lane: processor) (uses: build) — [`S-182`](verification/SUSPECTS.md#s-182--retrying-a-capture-can-remove-the-previously-saved-jpeg). 1. On unpatched code, fail publication during a byte-identical replay of an acknowledged scratch JPEG and check the relaunch roster. Confirm any loss independently. 2. If confirmed, preserve the earlier JPEG and its roster until replacement succeeds. Retest normal deduplication.
- [ ] **`W50.rc2-proc-s183-verify` — Make relay reclassification durable before acknowledging it [S · S2 · Tier-2]** (lane: processor) (uses: build) — [`S-183`](verification/SUSPECTS.md#s-183--relay-retry-can-acknowledge-a-reclassification-before-all-prior-groups-are-retired). 1. On unpatched code, interrupt persistence between the processed entry and the reclassification tombstones. Replay the new sidecar and a delayed old object on a scratch relay. Confirm any resurrection independently. 2. If confirmed, commit or resume the whole replacement chain before receipt or relay cleanup.
- [ ] **`W50.rc2-proc-s184-verify` — Apply the Local Agent timeout while writing stdin [S · S2 · Tier-2]** (lane: processor) (uses: build) — [`S-184`](verification/SUSPECTS.md#s-184--local-agent-can-wait-indefinitely-while-sending-a-prompt). 1. On unpatched code, hold a local stub CLI’s stdin open without reading, pass a prompt larger than pipe capacity and exercise the production wrapper with a test watchdog. Confirm the stall independently. 2. If confirmed, bound and cancel input delivery with the process deadline. Test a normal large prompt too.
- [ ] **`W50.rc2-proc-s185-verify` — Preserve the VisionOCRKit runtime if replacement fails [S · S2 · Tier-2]** (lane: processor) (uses: build) — [`S-185`](verification/SUSPECTS.md#s-185--visionocrkit-can-discard-an-installed-runtime-when-replacement-fails). 1. On unpatched code, fail the final move after retiring an installed scratch runtime using a tiny local download fixture. Confirm any loss independently. 2. If confirmed, make replacement preserve or restore the prior runtime. Verify both clean installation and successful replacement.
- [ ] **`W50.rc2-proc-s186-verify` — Make Stop reachable from Process Files review sheets [S · S2 · Tier-2]** (lane: processor) (uses: build,vm) — [`S-186`](verification/SUSPECTS.md#s-186--process-files-can-leave-stop-unreachable-during-a-modal-review). 1. On unpatched code, use scratch fixtures in the off-screen VM to try stopping from Manual Tagging, Box & Folder Labels and Collection Names. Confirm any blocked Stop independently. 2. If confirmed, provide a working stop path that releases the continuation and preserves recovery. Check normal completion.
- [ ] **`W50.rc2-proc-s240-verify` — Stop a false note-link warning on a plain photo output [S · S3]** (lane: processor) (uses: build,vm) — [`S-240`](verification/SUSPECTS.md#s-240--a-one-photo-run-warns-that-its-printed-note-links-may-be-wrong-because-pdf-page-1-could-not-be-read). 1. On unpatched code, process one scratch PNG and check whether the status line warns that PDF page 1 could not be read for printed note links (`NamesEstimateJourneyUITests.testRepeatedAddListsThePhotoOnce` under `PROCESSOR_JOURNEY=namesestimate` shows it). Have a separate model confirm any failure. 2. If confirmed, make the note-link pass read a fresh photo PDF without a warning, and rerun that journey.
- [ ] **`W50.rc2-uitest-names-journey-unified` — Rework the opt-in Names estimate journey for the one metadata call [S · test-only]** (lane: processor) (uses: build,vm) — `NamesEstimateJourneyUITests.testNamesRankedByInterviewAddsEstimatedCall` (`PROCESSOR_JOURNEY=namesestimate`) still expects the 2026-11-21 estimate ($0.0310 total, a separate Names row, a separate `names` gateway request). Since `cc159bd8d` (W49.proc-metadata-unified-apply) tagging, dating, item fields and names are one call: the VM shows $0.0213 OCR + $0.0038 Tagging + $0.0009 Dating = $0.0260 and no Names row. Move the assertions to what the one call prices and sends (the stand-in gateway may need to answer that call so the names still reach a sidecar), and run the journey off-screen in the VM.
- [ ] **`W50.rc2-reader-s238-verify` — Recheck combined segment export sources when Save is pressed [S · S2 · Tier-2]** (lane: reader) (uses: build) — [`S-238`](verification/SUSPECTS.md#s-238--combined-segment-export-does-not-check-its-sources-again-when-save-is-pressed). Queued at the 2026-12-10 walkthrough under the owner's 2026-11-21 rule. 1. On unpatched code, prepare a list export of two scratch segments, re-tag one on disk, then publish the same draft to a scratch folder. Have a separate model confirm any failure. 2. If the companion carries the old tags with no refusal, re-read tags and hashes at publish and refuse with a clear message, as Manual Review's `verifyReviewSources` does.
- [ ] **`W50.rc2-reader-s242-verify` — Give each byte-distinct path its own classification, format status and item fields [S · S3]** (lane: reader) (uses: build) — [`S-242`](verification/SUSPECTS.md#s-242--two-byte-distinct-canonically-equivalent-paths-can-share-one-classification-format-status-and-item-field-set). Queued by `W50.rc2-reader-s237-verify` under the owner's 2026-11-21 rule. 1. On unpatched code, with the S-152 fixture (the two Unicode spellings of a scratch `Café.pdf`, different index rows), give each a different classification and item fields and read each row's values. Have a separate model confirm any failure. 2. If both rows show the same values, key `itemFields`, `classifications` and `formatFlags` and their merge by `UTF8Key` as S-237 did for previews.
- [ ] **`W50.rc2-proc-s239-verify` — Check why the page-quad correction refused a 0.99 Vision quad [S · S3]** (lane: processor,segbench) (uses: build) — [`S-239`](verification/SUSPECTS.md#s-239--the-apps-page-quad-correction-refused-a-vision-quad-found-at-confidence-099). Queued at the 2026-12-10 walkthrough under the owner's 2026-11-21 rule. 1. On unpatched code, run the app's quad step on the cached n033 quad JSON (kept for `W46.newspaper-recheck-human`) and on a synthetic near-full-frame quad. Have a separate model confirm any failure. 2. If the correction refuses a quad whose corrected size is within 2× the page, fix it; if the refusal is a documented rule the bench's reproduction omitted, correct the bench rule instead.
- [ ] **`W50.rc2-tier2-signoff` — Tier 2 pre-1.0 hardening convergence sign-off [S]** (lane: suite) (uses: light) (blocked-on: W50.rc2-reverify-cross-family, W50.rc2-audit-core, W50.rc2-audit-reader, W50.rc2-audit-notes-store, W50.rc2-audit-notes-ui-integrations, W50.rc2-audit-processor-legacy, W50.rc2-audit-companions, W50.rc2-reverify-full-vm-suites, W50.rc2-reverify-journeys-ledgers, W50.rc2-core-s129-verify, W50.rc2-core-s130-verify, W50.rc2-core-s131-verify, W50.rc2-core-s132-verify, W50.rc2-core-s133-verify, W50.rc2-core-s135-verify, W50.rc2-core-s136-verify, W50.rc2-core-s137-verify, W50.rc2-core-s138-verify, W50.rc2-core-s139-verify, W50.rc2-core-s140-verify, W50.rc2-core-s141-verify, W50.rc2-core-s142-verify, W50.rc2-core-s143-verify, W50.rc2-core-s144-verify, W50.rc2-reader-s145-verify, W50.rc2-reader-s146-verify, W50.rc2-reader-s147-verify, W50.rc2-reader-s149-verify, W50.rc2-reader-s150-verify, W50.rc2-reader-s151-verify, W50.rc2-reader-s152-verify, W50.rc2-reader-s153-verify, W50.rc2-reader-s154-verify, W50.rc2-reader-s155-verify, W50.rc2-reader-s156-verify, W50.rc2-reader-s157-verify, W50.rc2-reader-s158-verify, W50.rc2-notes-s159-verify, W50.rc2-notes-s160-verify, W50.rc2-notes-s161-verify, W50.rc2-notes-s162-verify, W50.rc2-notes-s163-verify, W50.rc2-notes-s164-verify, W50.rc2-notes-s165-verify, W50.rc2-notes-s166-verify, W50.rc2-notes-s167-verify, W50.rc2-notes-s168-verify, W50.rc2-notes-s169-verify, W50.rc2-notes-s170-verify, W50.rc2-notes-s171-verify, W50.rc2-notes-s172-verify, W50.rc2-notes-s173-verify, W50.rc2-notes-s174-verify, W50.rc2-notes-s175-verify, W50.rc2-notes-s176-verify, W50.rc2-notes-s177-verify, W50.rc2-notes-s178-verify, W50.rc2-notes-s179-verify, W50.rc2-notes-s180-verify, W50.rc2-proc-s181-verify, W50.rc2-proc-s182-verify, W50.rc2-proc-s183-verify, W50.rc2-proc-s184-verify, W50.rc2-proc-s185-verify, W50.rc2-proc-s186-verify, W50.rc2-comp-s187-verify, W50.rc2-comp-s189-verify, W50.rc2-comp-s190-verify, W50.rc2-comp-s194-verify, W50.rc2-comp-s195-verify, W50.rc2-comp-s196-verify, W50.rc2-comp-s197-verify, W50.rc2-reader-s198-verify, W50.rc2-notes-s199-verify, W50.rc2-core-s200-verify, W50.rc2-core-s201-verify, W50.rc2-reader-s202-verify, W50.rc2-reader-s203-verify, W50.rc2-reader-s204-verify, W50.rc2-reader-s205-verify, W50.rc2-notes-s206-verify, W50.rc2-notes-s207-verify, W50.rc2-notes-s208-verify, W50.rc2-notes-s209-verify, W50.rc2-comp-s210-verify, W50.rc2-proc-s212-verify, W50.rc2-proc-s214-verify, W50.rc2-reader-s215-verify, W50.rc2-comp-s216-verify, W50.rc2-notes-s217-verify, W50.rc2-proc-s218-verify) — Verify zero open S1/S2 suspects or fix items from all three Tier 2 pillars, reconcile `verification/evidence/core/W50.rc-reverify.md` and `execution-plans/v1-release-readiness.md`, confirm `release/build-suite-dmg.sh --audit-only` passes cleanly, and report readiness for cutting the hardened Beta 2 / RC2 build ahead of `W40.h4`. Plan: `execution-plans/v1-tier2-hardening.md`.

- [ ] **`W50.rc-student-dogfood` — Cold-install fresh-user student dogfooding pass on the 1.0 RC DMG & phone companion [S · owner]** (lane: docs,suite) (uses: light) (blocked-on: W40.h3) (needs: owner) — **Owner, 2026-12-04:** plan `S1` as a post-RC step once `W40.h3` cuts the notarized `1.0.0-beta.1` / RC DMG + signed Android APK + TestFlight build. Owner hands the self-contained, zero-jargon cold-install student dogfooding guide & fill-in-the-blank feedback log (drafted in `W50.rc-release-kit` to **`docs/STUDENT_HANDOFF_STANDARD.md`**) and RC builds to a history/humanities student worker (~6–8 hrs) to install cold using only `docs/QUICK_START.md`, run one real coursework mini-collection end-to-end (Capture → Processor → Reader → Notes → Zotero), and return a structured friction/bug/confusing-UI log. Triage every reported finding into `W40.fix-*` / `W50.rc-docs-sync` before Public `1.0.0` (`W40.h4`). Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-branding-trademark-icons` — Pre-release trademark review, final app naming confirmation, and app icon finalization [S-M · owner]** (lane: suite,docs) (uses: light) (blocked-on: W40.h3) (needs: owner) — **Owner, 2026-12-06:** before Public `1.0.0` (`W40.h4`), review trademark/naming clearance for the suite and all five user-facing app names (`Archive Suite`, `Archive Processor`, `Archive Reader`, `Archive Notes`, `Archive Capture`) — specifically checking USPTO Classes 9 & 42 and resolving the exact-name macOS Markdown competitor `Archive Notes` (`archive-notes.com`) plus `SilverFast Archive Suite` / `archivesuite.com` overlap — confirm final suite and app names (and apply any rename across bundle display names, docs, and release assets if needed), and finalize all macOS, iOS, and Android app icons. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc3-bound-write` — One shared approved-destination writer for every user-approved write [M-L · Tier-2]** (lane: suite) (uses: build) (blocked-on: W50.rc2-core-s142-verify, W50.rc2-core-s201-verify, W50.rc2-reader-s145-verify, W50.rc2-reader-s146-verify, W50.rc2-reader-s156-verify, W50.rc2-reader-s157-verify, W50.rc2-reader-s158-verify, W50.rc2-notes-s165-verify, W50.rc2-notes-s166-verify, W50.rc2-notes-s168-verify, W50.rc2-notes-s170-verify) — Owner, 2026-12-08: the check-then-write class (S-142, S-145, S-146, S-156–S-158, S-165, S-166, S-168, S-170, S-201) recurs across ArchiveCore, Reader and Notes and holds 8 of the 9 open S1s at filing. After the individual fixes land, move every write to a user-approved or archive-contained destination onto one ArchiveCore primitive that binds the write to the checked directory identity (descriptor-relative, refuse on identity change), building on `GuardedNotesDirectory` where it fits. Inventory all write sites first (atomic replace, create, move, Trash, asset writes, exports) and record the list in the item file. Add a build-time check that fails on a new path-based write outside the primitive, with an allowlist naming each exception and its reason. Keep the per-suspect regressions as controls and add one shared regression that swaps a destination parent mid-write for each migrated site. No behaviour change for ordinary saves. Plan: execution-plans/v1-tier2-hardening.md §"Post-fix round (rc3)".
- [ ] **`W50.rc3-variant-silent-success` — Find other places that report success after a failure [S · Tier-2]** (lane: suite) (uses: light) (blocked-on: W50.rc2-reader-s149-verify, W49.proc-s223-verify, W49.comp-s224-verify, W49.comp-s225-verify) — Owner, 2026-12-08: variant analysis. Start from the confirmed examples (S-147, S-148, S-149, S-162, S-169, S-180, S-194, S-204, S-212, S-223, S-224) and search all apps and companions for the same shape: a result, error or refusal discarded before the user-facing status is set. Use a model family other than Codex, which raised most of the originals, where available. File each finding as a suspect with the usual reproduce-first verify item; S1/S2 only. Plan: execution-plans/v1-tier2-hardening.md §"Post-fix round (rc3)".
- [ ] **`W50.rc3-variant-background-races` — Find other background work that can overwrite or resurrect newer state [S · Tier-2]** (lane: suite) (uses: light) (blocked-on: W50.rc2-reader-s150-verify, W50.rc2-reader-s151-verify, W50.rc2-notes-s173-verify, W50.rc2-proc-s184-verify, W50.rc2-proc-s186-verify) — Owner, 2026-12-08: variant analysis from S-150, S-151, S-163, S-164, S-171, S-173, S-177, S-184 and S-186: delayed index writes, prunes and upserts without a generation or version check, previews and sheets that reappear after dismissal, and waits with no deadline. Search all apps and companions; file S1/S2 suspects with reproduce-first verify items. Plan: execution-plans/v1-tier2-hardening.md §"Post-fix round (rc3)".
- [ ] **`W50.rc3-variant-archive-isolation` — Find other paths where one open archive reads or acts on another [S · Tier-2]** (lane: suite) (uses: light) (blocked-on: W50.rc2-notes-s170-verify) — Owner, 2026-12-08: variant analysis from S-153, S-154, S-155, S-170 and S-205. Enumerate every per-archive cache, index, receipt and grant and check that each lookup is keyed by archive identity. File S1/S2 suspects with reproduce-first verify items. Plan: execution-plans/v1-tier2-hardening.md §"Post-fix round (rc3)".
- [ ] **`W50.rc3-input-fuzz` — Fuzz tests for every parser of outside input [M · Tier-2]** (lane: suite) (uses: build) (blocked-on: W50.rc2-reader-s152-verify, W50.rc2-notes-s172-verify, W50.rc2-notes-s174-verify, W50.rc2-notes-s175-verify) — Owner, 2026-12-08: S-129, S-133, S-136, S-152, S-172, S-174, S-200, S-203, S-208, S-209 and S-214 were crashes or misreads on unusual input. Add seeded, deterministic fuzz or property tests to the normal suites for `archivereader://` and `archivenotes://` deep links and page values, note front matter (YAML, quality, dates including the Hebrew calendar), CSV vocabulary import, Zotero host and link values, rich archive paste, Shortcuts intent parameters, filenames (long multilingual, byte-distinct but visually equal, APFS limits), and PDF metadata and XMP. Each target gets a bounded fast run in the suite and a longer run under the heavy lock. Every crash becomes a suspect, with its minimised input saved as a regression fixture. Plan: execution-plans/v1-tier2-hardening.md §"Post-fix round (rc3)".
- [ ] **`W50.rc3-capture-chaos-harness` — Fault-injection harness for phone capture recovery [M · Tier-2]** (lane: processor) (uses: build) (blocked-on: W50.rc2-proc-s182-verify, W50.rc2-proc-s183-verify, W49.proc-s222-verify, W49.comp-s224-verify, W49.comp-s225-verify, W49.comp-s226-verify, W49.comp-s227-verify, W49.comp-s228-verify, W49.comp-s229-verify) — Owner, 2026-12-08: phone capture recovery is the one area still producing new suspects (S-181–S-197, S-210, S-211, S-216, S-222, S-224–S-229). Build a seeded harness that drives the Android emulator (`-no-window`) and the iOS simulator against the Mac relay and injects process kills at random points, network drops and reconnects, Wi-Fi, cable and Cloud transport switches, message reordering and duplication, manifest and queue-file damage, and Trash and disk-write refusals. After each run check the invariants: every captured photo reaches the Mac exactly once, in the right document and segment, or stays recoverable on the phone with a visible status; no original is deleted unrecoverably; the Mac never waits forever. Scratch data only. Pilot with a short run; save the seed and failure log of each violation and file it as a suspect. Plan: execution-plans/v1-tier2-hardening.md §"Post-fix round (rc3)".
- [ ] **`W50.rc3-capture-chaos-soak` — Long seeded runs of the capture chaos harness [S · Tier-2 · standing]** (lane: processor) (uses: build,long-clock) (blocked-on: W50.rc3-capture-chaos-harness) — Owner, 2026-12-08: run the harness for several hours under the heavy lock (`ops/autonomous/heavy-run.py`) with fresh seeds; the session mostly waits on the run. File violations as suspects and re-run the seeds of fixed suspects as regressions. Done when two consecutive soaks of at least four hours each find no S1/S2 violation; afterwards it remains a pre-release check. Plan: execution-plans/v1-tier2-hardening.md §"Post-fix round (rc3)".
- [ ] **`W50.rc3-fix-delta-review` — Cross-family review of every rc2 fix commit [M · Tier-2]** (lane: suite) (uses: build) (blocked-on: W50.rc3-bound-write, W50.rc2-proc-s232-verify, W49.proc-s222-verify, W49.proc-s223-verify, W49.comp-s224-verify, W49.comp-s225-verify, W49.comp-s226-verify, W49.comp-s227-verify, W49.comp-s228-verify, W49.comp-s229-verify, W50.rc2-core-s142-verify, W50.rc2-core-s143-verify, W50.rc2-core-s144-verify, W50.rc2-core-s201-verify, W50.rc2-reader-s145-verify, W50.rc2-reader-s146-verify, W50.rc2-reader-s149-verify, W50.rc2-reader-s150-verify, W50.rc2-reader-s151-verify, W50.rc2-reader-s152-verify, W50.rc2-reader-s156-verify, W50.rc2-reader-s157-verify, W50.rc2-reader-s158-verify, W50.rc2-notes-s165-verify, W50.rc2-notes-s166-verify, W50.rc2-notes-s168-verify, W50.rc2-notes-s170-verify, W50.rc2-notes-s172-verify, W50.rc2-notes-s173-verify, W50.rc2-notes-s174-verify, W50.rc2-notes-s175-verify, W50.rc2-proc-s182-verify, W50.rc2-proc-s183-verify, W50.rc2-proc-s184-verify, W50.rc2-proc-s185-verify, W50.rc2-proc-s186-verify, W50.rc2-reader-s215-verify, W50.rc2-proc-s231-verify) — Owner, 2026-12-08: review only the commits that fixed S-142 onward and the bound-write migration, each with a model family other than the one that wrote the fix. Look for regressions the fix introduced, fixes that cover the reported path but miss a sibling path, and regression tests that would still pass on unpatched code (revert or mutate the fix and confirm each test fails). S1/S2 findings become suspects. Plan: execution-plans/v1-tier2-hardening.md §"Post-fix round (rc3)".
- [ ] **`W50.rc3-fresh-audit` — Fresh-eyes S1/S2 audit of the highest-risk areas [M · Tier-2]** (lane: suite) (uses: light) (blocked-on: W50.rc3-fix-delta-review, W50.rc3-variant-silent-success, W50.rc3-variant-background-races, W50.rc3-variant-archive-isolation, W50.rc3-input-fuzz) — Owner, 2026-12-08: one audit by a model family that did neither rc2 Pass 1 (Codex) nor Pass 2 (Gemini), normally Claude, of all write paths, the search and index layer in Reader and Notes, the Notes store, and the Mac capture relay. Stopping rule, recorded per area: an area with no new S1/S2 is ready; an area with new S1/S2 gets its fixes and one more fresh-eyes pass, at most two in all. Plan: execution-plans/v1-tier2-hardening.md §"Post-fix round (rc3)".
- [ ] **`W50.rc3-signoff` — Post-fix hardening sign-off before Public 1.0 [S]** (lane: suite) (uses: light) (blocked-on: W50.rc3-fresh-audit, W50.rc3-capture-chaos-soak) — Owner, 2026-12-08: verify zero open S1/S2, the build-time write check active with a reviewed allowlist, the fuzz targets running in the suite, the chaos soak past its stopping rule, and each fresh-audit area past its stopping rule. Update `verification/evidence/core/W50.rc-reverify.md` and `execution-plans/v1-release-readiness.md`. `W40.h4` waits on this item; `W50.rc2-tier2-signoff` and Beta 2 do not. Plan: execution-plans/v1-tier2-hardening.md §"Post-fix round (rc3)".

### Closed Beta operations and the 1.1 fold-in — W50.beta (owner, 2026-12-09)

Owner calls of 2026-12-09 (interactive planning session). **The 1.1 label is dropped:** the former-1.1 app items (`W52.proc-note-link-def-and-router`, the two newspaper read-poorly flags, `W46.layout-photo-newspapers`, `W46.seg-general-eval-ship`) start now in rough form and land in beta candidates as they finish, with their evidence kept in the bench records and not surfaced to users; human-checked versions follow behind the 2.0 gate. During the Closed Beta only fixes and those named items change app code (`W50.beta-freeze-guard`). Beta reports arrive through a private Drive form (`W50.beta-intake-app`, `W50.beta-triage`). Everything in the apps specific to the owner's old corpus is retired now (`W49.corpus-legacy-retire`); Phase 1 of the corpus conversion finishes and he tests with it, and Phase 2 stays behind its gate. **Owner, 2026-12-09 walkthrough:** `W49.colab-corpus-convert` and `W49.colab-corpus-convert-full` are on the freeze's named list, so their sessions may change the Processor-side conversion tool; Phase 2 still needs its own gate. The local note-linking model ships as an optional download if it clears its bars. Notes' structure is confirmed settled; the DEVONthink import is held. The three ChatGPT-subscription benchmarks are released from the 2.0 gate for spare Codex time. Section headings elsewhere in this file that still say "1.1" predate this call.

- [ ] **`W52.proc-vertical-cjk-floor` — Catch the vertical Japanese and Chinese pages the 1.0 check misses [S]** (lane: processor) (uses: build) (blocked-on: W50.v2-release) — Filed by W50.rc-proc-vertical-cjk-warning (2026-12-09, `ArchiveProcessor/segbench-results/vertical-script-check.md`): the check caught all 40 N7 spreads with no false alarm on 1,335 other readings, but missed 3 of 5 vertical OmniDocBench pages Vision read almost nothing of: a sparse page (1.88 turned page widths), a mixed cover (2.49), and a dense spread whose close columns also read as rows (ratio 1.38). A floor of 1.8 instead of 3.0 catches the first two with no false alarm on this set, but only 12 near-empty horizontal CJK readings were checked. Gather more near-empty horizontal Japanese and Chinese pages (public sets, read under the English default), re-run `scripts/segbench/vertical_script_check.sh`, and lower the floor only if the false alarms stay at none; try a column-gap measure for the dense case. Also the sideways case (the Tier-2 review, 2026-12-09): a near-empty page stored a quarter turn off in a script Vision cannot read at any turn (Hebrew, Arabic, Kurrent, Chinese under the English default) is called vertical, 19 of 66 such readings in `vertical-script-check-sideways.tsv`; try a cue the geometry cannot fake, such as glyph squareness and even pitch from the recognizer's character boxes on the turned page, and keep all 80 N7 readings. $0.
- [ ] **`W50.beta-triage` — Reproduce each beta report and file it [S per report · standing]** (lane: suite) (uses: build,vm) (blocked-on: W50.beta-intake-app) — **Owner, 2026-12-09:** pull new reports from the intake form, match each against `verification/SUSPECTS.md` and the KNOWN_ISSUES files, reproduce it in the off-screen VM on scratch data, file a suspect with its severity and queue the usual verify item, and draft a reply to the tester for the owner to send (sessions never send messages). An S1/S2 report, a fault that needs the tester's own hardware or files, and an intended-behaviour question go to the Daemon Report. Never ask a tester for unpublished scans.
- [ ] **`W50.beta-report-button` — Stop beta builds sending bug reports to public GitHub [S · Tier-2]** (lane: suite) (uses: build) — **Owner, 2026-12-09:** in beta and release-candidate builds, Help ▸ Report a Bug / Send Feedback… shows a short panel telling the tester to use their private report link (from the invitation) and offering Export Logs, instead of opening the public new-issue page. Public 1.0 builds keep the GitHub page. `AppDiagnostics.openBugReport` in ArchiveCoreUI; test both build kinds.
- [ ] **`W50.beta-cold-read` — Context-free reading of the invitation and Quick Start from the DMG [M]** (lane: docs,suite) (uses: build,vm) — **Owner, 2026-12-09:** two model families with no project context each install the Release DMG in a clean VM and follow only what a tester receives (`release/BETA_INVITE.md`, `docs/QUICK_START.md`, the sample ZIP, in-app help), logging every hesitation, unclear word and dead end. Fix wording and docs findings directly; file app findings as suspects.
- [ ] **`W50.beta2-cut` — Cut the hardened Beta 2 for the owner's testing and the Closed Beta [S · owner · Tier-3]** (lane: suite) (uses: build) (blocked-on: W50.rc2-tier2-signoff, W52.newspaper-clipping-column-gate, W50.beta-intake-app, W50.beta-report-button, W50.beta-freeze-guard, W50.beta-dmg-kit-off-dmg, W49.corpus-legacy-retire, W49.proc-read-flag-newspaper-app, W49.proc-read-flag-newspaper-whole-app, W46.layout-photo-newspapers, W46.seg-general-eval-ship) (needs: owner) — **Owner, 2026-12-09:** the point at which the beta is actually cut. The 2026-12-06 `1.0.0-beta.1` bundle was a local self-signed build that predates the rc2 fixes. Once the rc2 sign-off, the report form, the report-button change, the freeze guard, the corpus-legacy retirement and the fold-in items are in, a session prepares the release checklist inputs and the owner, with Tier-3 approval, cuts the notarized DMG, libusb relink kit, signed Android APK and TestFlight build from one recorded `main` commit (`release/TAG_PLAN.md`, next preview number). He dogfoods it from `/Applications`, then sends the invitations. The cut also waits for the five former-1.1 fold-in items (the footnote-definition fix, the two newspaper flags, the newspaper layout work and the segmentation comparison), so the beta contains them; each finishes with its measured result whether or not it changes what ships. `W52.proc-note-link-vlm-ship` does not block the cut. If a fold-in item stalls on something outside a session's control (a cloud route, for instance), say so in the Daemon Report rather than holding the cut silently. The rc3 round does not block this cut; it blocks `W40.h4`. — **Owner, 2026-12-10:** cut Beta 2 without the endnote linker (`W52.proc-note-link-def-and-router`); it sits at the back of the 1.0 queue and reaches testers in a later build.
- [ ] **`W50.beta-rc-regression` — Clean install and upgrade-over-beta check on the cut build [S]** (lane: suite) (uses: build,vm) (blocked-on: W50.beta2-cut) — **Owner, 2026-12-09:** on the Beta 2 build, install clean on macOS 14, 15 and 27 VMs and run the Quick Start journey; then install it over a library and archive made with the previous preview build and confirm everything opens with nothing lost. The older-macOS VMs need the `Archive Test` volume attached. File failures as suspects, and refile this item for each later candidate.
- [ ] **`W50.beta-scale-sweep` — Time and memory at corpus scale in all three apps [M]** (lane: suite) (uses: build,machine) — **Owner, 2026-12-09:** S-215 was found by one timing test on one Reader column. On scratch data, measure Reader (open, search, each sort and filter) and Notes at about 100,000 files or notes and a Processor queue of a few thousand pages, with memory over the run, using `ops/scale/` and the at-size tests. Record budgets as tests where none exist and file each miss as a suspect; S1/S2 only for 1.0.
- [ ] **`W50.beta-mutation-rerun` — Rerun the mutation sample at the current code [S]** (lane: suite) (uses: build) (blocked-on: W50.rc3-bound-write) — **Owner, 2026-12-09:** run `ops/verify/mutation-sample.sh` for core, processor, notes and reader at HEAD and add mutants for the shared approved-destination writer; strengthen any test that lets a planted bug through. Test-only changes.
- [ ] **`W50.beta-monkey-nights` — Overnight seeded random-input runs in the VM [S]** (lane: suite) (uses: build,vm,long-clock) (blocked-on: W50.beta-cold-read) — **Owner, 2026-12-09:** lowest priority of the beta checks. Drive each Mac app with seeded random input through `ops/gui/vm-explore.py` on scratch copies overnight, when no fix verification is waiting for the VM; harvest crashes and hangs and check scratch-file hashes. Stop after two clean nights per app. File findings as suspects with the seed.

## P2 — Reader features (no network; local build/test)
**→ Reader P2 is COMPLETE** (non-standard-PDF cluster · tag near-duplicate finder · document-viewer bugs · dup-filename; side-by-side dropped).

## Owner-requested batch (2026-07-09) — Processor output + Reader UX/viewer
Captured verbatim from the owner; file hints are from the Reader/Processor Implementation Maps (verify
at implementation). Not yet scoped into execution plans — the **decades** item likely warrants one
(cross-app + SPEC). Legend as above (S/M/L · risk · needs).

### Archive Processor
### Capture companions (Android + iOS) — owner decisions 2026-07-15
### Archive Reader — layout & panels
### Archive Reader — tag cloud & filters
### Archive Reader — dates & decades (CROSS-APP + shared SPEC)
### Archive Reader — search
### Archive Reader — sort & smart folders
### Archive Reader — viewer & preview
## Deferred from the 2026-07-09/10 autonomous run → queued for next autonomous run
Correctness bugs from that run's review shipped (`848c9d2`, `f866a0f`, `14118c0`); the items below were
consciously deferred (perf-only / LOW / GUI infra / new idea). All armed in `.maintenance/AUTONOMOUS_PLAN.md`
as **Waves 7–10** for the next daemon run (relaunch the daemon to start it — `ops/autonomous/README.md`).
## P2 — Processor (KI#3 done; rest bucketed by how it can be verified)

**Done:**
**Heads-down doable now (macOS, build-verifiable, NOT phone-gated):**
**Live-session / phone-gated (drive Live Capture — ideally a paired phone — to verify; do interactively, like the viewer bugs):**
> Drive-relay cloud transport: integrated 2026-07-07; the record moved to `SUITE_TODO_DONE.md` §"History moved from SUITE_TODO.md (doc-fix, 2026-11-20)".

## Excluded (not "now": need cost / owner accounts)
- Processor Tier-1 `test-smoke.sh` / Tier-2 `test-tier2.sh` (real OCR → keys + API cost); Reader cloud-drive support; Reader creation-date-mirror (would write metadata onto the real corpus).
- ~~Processor App-Store / Play submission (Phase 4)~~ — **DROPPED (owner 2026-07-16: "we're not doing this any
  time soon").** Off the list entirely; don't re-surface it as an owner action item.

> WS11 paced re-review findings for Processor Capture/ and Net/ (2026-07-18): all closed; the record moved to `SUITE_TODO_DONE.md` §"History moved from SUITE_TODO.md (doc-fix, 2026-11-25)".

## Owner ideas — deferred, NOT for the daemon queue (do not start unprompted)
Design-level ideas the owner wants recorded but explicitly de-prioritised. An autonomous session must
**skip** these: they need the owner's scoping before any code is written. They are kept in
[`FUTURE_FEATURES.md`](FUTURE_FEATURES.md) (from 2026-10-11).

### ⛔ DECLINED — settled, do NOT re-raise in Daemon Report
- **`W49.proc-chatgpt-real-signin` — CLOSED / ACCEPTED AS FAKE-TESTED by the owner 2026-12-05:** On 2026-11-28 the owner tested Sign in with ChatGPT with his Stanford account and hit the workspace block (*"Your organization restricts access to this open-source app"*), after which `W40.fix-processor-codex-cli-segmentation` and `W40.fix-processor-chatgpt-settings-clarity` shipped the **Through Codex CLI** route (2026-11-29). Free personal ChatGPT accounts are ineligible for `chatgpt.tokens.use.direct` token sharing, so they cannot run a real segmentation window. Accepted in `ArchiveProcessor/KNOWN_ISSUES.md` (§W36.seg-opt-siwc) as fake-tested until a personal Plus/Pro account is available. ⛔ Do not re-file or re-hold unless the owner supplies a personal Plus/Pro account.
- **`W46.mixed-route-paid` — RETIRED by the owner 2026-11-05, not run:** Gemini 3.7 Flash drafted 20 of the 35 mark texts verbatim, so its marks arm would be scored mostly on its own text (measurement review pass 10, P10-3), and its region and body arms have no truth on these pages. The Sherlock open readers of W46.mixed-route (GLM-OCR, Qwen3.6-27B), which drafted nothing, settle the mixed-page route.
- **`W46.marks-detect-paid` — RETIRED by the owner 2026-11-05, not run:** Gemini 3.7 Flash drafted the owner core's mark boxes, so it cannot be ranked on them (measurement review pass 9, P9-10), and the gateway serves no 3.8. The public detectors' failure is measured (W46.marks-detect: YOLO11m 8-17 of 45), and W46.mixed-route, whose readers drafted nothing, decides the marks route. ⛔ Do not re-file unless the gateway serves a Gemini that is not the drafter's model.
- **`W46.layout-order-train` — RETIRED 2026-11-04, not run:** free ordering arms already reach tau 0.95 on the owner pages (W46.layout-order-marks), so a trained orderer changes no step. ⛔ Do not re-file unless a new material fails the free arms.
- **The twelve nice-to-have items behind `W46.nice-to-have` — RETIRED by the owner 2026-11-04, not run:** "Let's get rid of the items behind the gate." The DocRes arms (`W46.enh-ocr-input-ppocr`, `-marks-docres`), the remaining open readers (`W46.ocr-new-open-rest`, `-gold`), the capture ladder's remainder (`W46.capture-ladder-sherlock`, `-rest`), `W46.truth-jpeg-rest`, `W46.ocr-postcorrect-paid`, `W46.ent-robust-paid`, `W46.seg-context-paid`, `W46.seg-openpss` and `-paid`. Each was measured as changing no pick or default; records in `SUITE_TODO_DONE.md`. ⛔ Do not re-file them as review work. Four others were promoted the same day instead (efae556a).
- **The full re-run of the window method with the owner's cues (`W36.seg-window2`) — SKIPPED by the owner
  2026-10-05:** "Use only the one box so we have one small comparison. Let's skip the larger re-run." The
  one-box comparison replaced it: the cues prompt through Claude Sonnet 5.5, Claude Opus 5.5, Codex
  gpt-6.1-sol (low) and Gemini 3.8 Flash (low) on Deaver all scored 96.5% pages in an exact document, each
  with the same single false split at page 57, which is also window v1's only error there
  (`segbench-results/cues-models-Deaver.md`, `scripts/segbench/method_window_cues.py`). ⛔ Do not queue the
  three-box Claude re-run again.
- **Auditing the daemon runs that started themselves at login (`W32.plist-relogin`) — DECLINED by the owner
  2026-08-16.** Until `9b05a62` every `stop`/park/COMPLETE only `launchctl bootout`ed the job and left the
  LaunchAgent plist installed with `RunAtLoad=true`, so the next GUI login restarted the daemon with no human
  — observed in `daemon.log` on 2026-08-05 (power-off 15:25, boot 21:56:53, `daemon up (pid 1701)` 22:00:20).
  That violated the standing rule that **only the owner starts the daemon**, and the runs it produced spent
  budget and pushed to `main` unasked. He was offered a read-only log audit (every `daemon up` with no
  preceding human start, what those sessions committed, rough cost) and the same audit plus an
  owner-start-token file the daemon would refuse to run without; **both declined.** His reasoning: the fix has
  landed — all three stop paths remove the plist, `start` reinstalls it, and the plist is gone from
  `~/Library/LaunchAgents/` — so the exposure is closed going forward, and the commits those sessions produced
  went through the ordinary gates and stand as ordinary work. ⛔ **Do not re-open the audit, and do not file a
  start-token guard.** A later session reading that same `daemon.log` evidence will find exactly what prompted
  the offer; it has been made and turned down. Full fix record: `SUITE_TODO_DONE.md`
  §*"Autonomous daemon — full review, Wave 32"* (`W32.plist-relogin`).

- **Changing the Tier-2 mutation-proof discipline so a proof can't touch the owner's real defaults domain —
  DECLINED by the owner 2026-08-10.** Context: closing `W26.fixturehang` required planting each hunk's old
  behaviour back to prove a test went red, and those runs by construction write the real
  `com.archivereader.app` domain — which left his `ar.viewState` and `ar.excludedFolders` polluted, and the
  session then *deleted* the four keys because the originals were unrecoverable. He was walked through three
  alternatives and **turned all three down**: a throwaway defaults domain even when the mutation is *about*
  the real one (weakens the proof), snapshot-and-restore around such a run (itself a write, and the read path
  hangs under TCC), and park-and-ask-first (stalls the daemon). **So: keep the discipline exactly as it is
  and accept the occasional settings reset.** His reasoning, which is the part worth not relitigating: the
  *shipped* code no longer touches his domain at all, so this can only recur when a proof deliberately
  re-plants the old bug, and every alternative dilutes the one gate that caught a vacuous guard. ⛔ Do not
  re-open this as a Daemon Report entry, and do not "improve" it in passing while working a nearby item.
  Full incident record: `SUITE_TODO_DONE.md` §Wave 26 (`W26.fixturehang`).

- **An `androidTest` source set + Compose UI-test lane for ArchiveCapture — DECLINED by the owner
  2026-07-31.** ArchiveCapture has no instrumented-test lane, so every Compose line ships visually
  unverified, and a session has now written this up **three times** (W23.h4's `AlertDialog`, W23.m1, and
  W23.m8's two status rows) as "if you ever want this closed…". The owner considered it in the Morning
  Review walkthrough and chose not to spend the build-config change on it. **So: ship Compose changes with
  headless JVM coverage of the logic — which is what `./gradlew --offline testDebugUnitTest` already gives —
  state plainly in the commit that the pixels are unverified, and do NOT open a new Daemon Report entry
  about the missing lane.** One line in the Session Log is enough. Revisit only if the owner asks.


## Archive Reader at corpus size, and the owner's notes of 2026-11-10

The owner used the Reader on the full corpus (about 91,000 PDFs) and sent fifteen points; his instruction was to fix
shared causes, not symptoms. What was read and measured, the causes, and which item answers which point:
`execution-plans/reader-owner-notes-2036-11-10.md` (delete when the last item here ships). In short: every small change
is handled as a whole-library change on the main actor; the view model does whole-corpus work in view bodies; the viewer
rebuilds everything on each file switch; the selection has no anchor or current item; shortcuts and names are written in
several places and drift; the item type is stored as a colour. The Reader's VM UITests pass on macOS 27 since
`W40.vm-macos27-reader` (2026-11-12); Reader items verify with the unit bundle, `ReaderAtSizeTests`, the render guards and
their UITests in the guest. Owner's calls, 2026-11-10: a row that drops out of a smart folder or search leaves at once and the
next row is selected (point 12); the UIUC and Bower pages are tests of the pipeline, and a bulk re-read of the corpus
waits until the pipeline is sorted out (points 6, 9).


## Archive Reader — the owner's notes of 2026-11-13

Owner, 2026-11-13: eight points on the Reader, filed as given. The first is a bug and goes first.

### Archive Reader — holistic pre-user-testing review (owner, 2026-11-25)



## Archive Notes — owner requests (2026-10-28)

### Archive Notes — holistic pre-user-testing review (owner, 2026-11-25)



## ArchiveCore, Shared Packages & Suite Infrastructure — holistic pre-user-testing review (owner, 2026-11-25)


## Model interface — CLI, MCP server & Agent Skill (1.1 release) — W51 (owner, 2026-11-28)

*Owner, 2026-12-09: the 1.1 label is dropped. Open app items under this heading are part of the Closed Beta or sit behind the 2.0 gate; see "Closed Beta operations and the 1.1 fold-in — W50.beta". The heading is kept because completed entries cite it.*

One UI-free Swift executable (`archivesuite`) built directly on `packages/ArchiveCore` and an extracted `packages/ArchiveNotesCore`, exposing both a fast CLI + `SKILL.md` for host-shell agents (Claude Code, Codex, Antigravity, Cursor) and a lean `stdio` MCP server mode (`archivesuite mcp`) packaged as a one-click `.mcpb` bundle for desktop chat/VM-sandboxed apps (Claude Desktop Chat & Cowork). Read-only by default; writes require explicit opt-in (`--allow-writes`) and route strictly through Archive Suite's audited writers (`CatalogueWriter`, `ImproveOCRManifest`, `NoteStore`). Never alters archival PDF bytes or spends API money silently.


## December 1 benchmark preparation


## Manual work on existing archive collections (owner, 2026-11-30)


## Additional 1.1 release work (owner, 2026-11-30)

*Owner, 2026-12-09: the 1.1 label is dropped. Open app items under this heading are part of the Closed Beta or sit behind the 2.0 gate; see "Closed Beta operations and the 1.1 fold-in — W50.beta". The heading is kept because completed entries cite it.*

- [ ] **W52.proc-note-link-vlm-ship — Decide whether to package and wire a local 4B VLM (`Qwen3-VL-4B-Instruct`, 4-bit MLX) into Archive Processor for printed note linking [M · Tier-2]** (lane: processor) (uses: build,vm) (blocked-on: W49.note-link-final-check, W52.proc-note-link-vlm-holdout-eval, W52.proc-note-link-vlm-localize, W52.proc-note-link-def-and-router, W52.proc-note-link-vlm-mac-verify) — **Owner, 2026-12-09:** gate answered. If `W52.proc-note-link-def-and-router` and `W52.proc-note-link-vlm-mac-verify` clear their recorded bars, ship the local note-linking model as an optional download like the other models; no further owner question unless a bar is missed. — **Owner, 2026-12-04; updated 2026-12-08:** `W52.proc-note-link-vlm-localize` is complete ([results & measurement card](ArchiveProcessor/segbench-results/note-link-vlm-localize.md)). The frozen 4-bit `Qwen3-VL-4B-Instruct` route (`2.895 GiB` disk, `≤ 5.082 GB` worker lifetime peak footprint; combined Processor+worker RAM unmeasured) raised sealed 8-book body localization `43.6% → 74.3%` (`94.2%` non-tabular) with `0/32` VLM-added wrong links, `0` duplicates, `0` baseline lost, and `+9.77 pp` over Vision-only strips (`65/307`), reaching `87/98 (88.8%)` in a post-hoc 3-book subgroup where `PrintedNoteLinks.swift` parsed note definitions; however, pooled exact coverage failed 3/11 gates (`95/307 = 30.94%`, `+10.42 pp` vs Vision `63/307`, `1.324 GiB` peak host swap delta [`−0.312 GiB` signed start→end]; replay median `70.5 min/book` excluding initial OCR, `108.0 min` on a 1,374-page control) because `133/228` localized markers did not link downstream and Stage-1 over-routed `64.1%` of pages. **Owner, 2026-12-08:** keep the trained 4-bit weights (skip tabular dagger retraining), hold packaging for 1.1, and solve note-definition recovery + target-gated routing (`W52.proc-note-link-def-and-router`) first, then run isolated Mac RAM/swap/latency verification (`W52.proc-note-link-vlm-mac-verify`) only once Parts 1–2 are solved before returning to `W52.proc-note-link-vlm-ship-owner-ok`.

## Broader historian adoption & 1.1 feature batch — W52 (owner, 2026-12-04)

*Owner, 2026-12-09: the 1.1 label is dropped. Open app items under this heading are part of the Closed Beta or sit behind the 2.0 gate; see "Closed Beta operations and the 1.1 fold-in — W50.beta". The heading is kept because completed entries cite it.*

Owner-queued 2026-12-04 for 1.1 (runs below `TIER RC` so 1.0 release-candidate blockers always drain first; all items are designed for high autonomous verification with zero or minimal owner review sheets). Respects the standing boundaries: strict corpus file safety (Reader never mutates archival PDF bytes), no in-app AI/agent research workflows, and strict division of labor with Zotero. **Progressive disclosure rule (owner, 2026-12-04; codified in `CLAUDE.md` §"Progressive disclosure"):** every new capability must be *discoverable on demand* (menus, context menus, discreet `+ Add …` buttons, collapsed disclosures, or opt-in settings) rather than adding permanent controls, rows, or chrome that overwhelm users when unused. The three `W52.ux-*-calm` passes run first at the top of W52 so default surfaces are calm before new 1.1 features land (defaults can be tuned further through real usage).









- [ ] **W52.capture-android-aoa-smoke — Verify wired Android Capture on a physical phone [S · owner]** (lane: processor) (uses: light) (needs: owner) — Use a signed Mac app and Android APK with a real data cable. Confirm pairing with debugging and phone networking off, interrupted-upload recovery and Finish on scratch, then check the explicit ADB and Wi-Fi fallbacks. [Device checklist](execution-plans/items/W52.capture-android-aoa-smoke.md).


- [ ] **W52.proc-note-link-def-and-router — Fix printed-note definition recovery (deterministic + stronger OCR reader where Vision drops note starts) and target-gated Stage-1 VLM routing [M]** (lane: processor,segbench) (uses: light,build) — **Owner, 2026-12-08 (bottom of 1.0/1.1 queue; keep the trained 4-bit `Qwen3-VL-4B-Instruct` weights from `W52.proc-note-link-vlm-localize` — skip tabular dagger retraining):** Address the two root causes that blocked `W52.proc-note-link-vlm-localize` ([results](ArchiveProcessor/segbench-results/note-link-vlm-localize.md)): **(1) Note-definition recognition (where `133/228` VLM-localized body markers failed to link downstream):** fix 2-column backmatter endnote section detection and 2-up same-page footnote matching in `PrintedNoteLinks.swift`, and evaluate recovering missed footnote-start numbers (e.g., where Apple Vision read `0/41` leading footnote numbers on `fresh-sym-2`) — do **not** assume Apple Vision alone can solve footnote-start reading; test whether one of Archive Processor's stronger existing OCR readers (local or cloud OCR, or cropped footnote-zone reads) is needed when Vision misses note prefixes. Replay against both plain baseline and the cached frozen 4-bit VLM body-marker outputs (zero VLM retraining) while preserving `0` baseline losses, `0` duplicates, and `≤ 2%` wrong links. **(2) Target-gated Stage-1 VLM routing:** replace the loose heuristic router (`64.1%` of pages routed; `6,214` tiles / `108 min` on a 1,374-page no-notes control) so VLM crops only run on pages with parsed unlinked note targets (or opt-in mode), measuring tile/page reduction on controls and note books without losing recalled links. Keep tuning strictly separated from final untouched verification (any work inspected for tuning becomes diagnostic; verify final numbers on fresh untouched books before closing). — **Owner, 2026-12-10 walkthrough:** moved to the top of the queue so it runs on Claude before Codex and Gemini return on 2026-12-12 (its final untouched-book reference must be drafted outside the Gemini and GPT teacher families, so Claude is the only family that can do it). — **Owner, 2026-12-10 (later):** the endnote work goes to the back of the 1.0 queue (supersedes this morning's move to the top of TIER RC); W52.proc-note-link-vlm-mac-verify and W52.proc-note-link-vlm-ship follow it there.
  Pass 22 evidence condition. The final untouched-book reference must include a drafter outside the two teacher families (Gemini 4 Neon, GPT-6.2 Astra) or owner adjudication of the disputed boxes; report agreement with the teacher-convention reference separately; and include a pre-fix Apple Vision arm so the shipped matcher fix's gain on untouched books is measured. Reasons: [pass 22](execution-plans/processing-review/measure-reviews/2026-12-09.md) finding 1. **Owner, 2026-12-10 walkthrough:** the outside drafter is Claude Sonnet 5.5 through the Claude subscription (`claude -p`, $0), blind to the teacher reference and the student outputs; no separate re-score of the sealed 8 books (the proposed W50.note-link-ref-claude was dropped as overkill).
  **Owner, 2026-12-10 — new target, supersedes the footnote, 2-column, dagger and mixed-panel parts above:** ship for one case, a well-scanned monograph with numbered endnotes in a single one-column Notes section at the back. 2-up books are split into single pages before anything reads them; endnotes only; on-device models only for linking (Vision, the trained 4-bit localizer and every reader the app downloads); quality before speed. The fresh panel is rebuilt to that case. Criteria, measurement and draft ship bars: [note-link-endnote-target.md](execution-plans/note-link-endnote-target.md). The rest moves behind 2.0: `W52.note-link-footnotes`, `W52.note-link-endnote-layouts`, `W52.note-link-symbols`, `W52.note-link-low-quality`, `W52.note-link-llm-reader`.

- [ ] **W52.note-link-footnotes — Link same-page and 2-up footnotes [M]** (lane: processor,segbench) (uses: light,build) (blocked-on: W50.v2-release) — **Owner, 2026-12-10:** split out of W52.proc-note-link-def-and-router when it was narrowed to one-column numbered endnotes. Includes the measured stronger-reader gain on footnote numbers (Claude relabel on two diagnostic books: 0/41 → 41/41 and 18/54 → 50/54). Context: [note-link-endnote-target.md](execution-plans/note-link-endnote-target.md). — **Owner, 2026-12-10 (correction):** footnotes stay behind 2.0.
- [ ] **W52.note-link-endnote-layouts — Link two-column Notes sections and per-essay or per-chapter Notes in edited volumes [M]** (lane: processor,segbench) (uses: light,build) (blocked-on: W50.v2-release) — **Owner, 2026-12-10:** split out of W52.proc-note-link-def-and-router when it was narrowed to one-column numbered endnotes; behind 2.0. Builds on the 2026-12-10 per-article and 2-column matcher work in W52.proc-note-link-def-and-router. Context: [note-link-endnote-target.md](execution-plans/note-link-endnote-target.md).
- [ ] **W52.note-link-symbols — Link symbol and dagger note markers, including dense tabular daggers [M]** (lane: processor,segbench) (uses: light,build) (blocked-on: W50.v2-release) — **Owner, 2026-12-10:** split out of W52.proc-note-link-def-and-router when it was narrowed to one-column numbered endnotes; behind 2.0. Dense tabular daggers need localizer retraining (fresh-sym-1: 18/84 markers found). Context: [note-link-endnote-target.md](execution-plans/note-link-endnote-target.md).
- [ ] **W52.note-link-low-quality — Note links on worn or low-quality scans and poor text layers [M]** (lane: processor,segbench) (uses: light,build) (blocked-on: W50.v2-release) — **Owner, 2026-12-10:** split out of W52.proc-note-link-def-and-router when it was narrowed to one-column numbered endnotes; behind 2.0. Measure separately from the well-scanned target case. Context: [note-link-endnote-target.md](execution-plans/note-link-endnote-target.md).
- [ ] **W52.note-link-llm-reader — An optional subscription or cloud reader for note numbers [S]** (lane: processor,segbench) (uses: light,build) (blocked-on: W50.v2-release) — **Owner, 2026-12-10:** split out of W52.proc-note-link-def-and-router when it was narrowed to one-column numbered endnotes; behind 2.0. Put the route, privacy and cost question to the owner with the measured gain before building. Context: [note-link-endnote-target.md](execution-plans/note-link-endnote-target.md).

- [ ] **W52.proc-note-link-vlm-mac-verify — Verify isolated-host Mac swap, combined Processor+VLM RAM, and end-to-end OCR+VLM latency for the local 4B note-linking route [S]** (lane: processor,segbench) (uses: light,machine) (blocked-on: W52.proc-note-link-def-and-router) — **Owner, 2026-12-08 (bottom of 1.0/1.1 queue; strictly gated behind solving `W52.proc-note-link-def-and-router`):** Do not run until `W52.proc-note-link-def-and-router` demonstrates that note-definition recovery and target-gated routing clear the coverage and tile-budget bars. On an isolated, quiescent 18 GB M3 Pro (no concurrent heavy load or sleep/wake cycles), measure (a) combined concurrent Archive Processor + 4-bit `Qwen3-VL-4B-Instruct` physical footprint (`≤ 10 GB` target), (b) isolated-host swap growth (`≤ 0.250 GiB`), and (c) true end-to-end whole-book wall time including initial OCR (and any stronger footnote-zone reader) + target-gated VLM crops + matching/writing. Update [note-link-vlm-localize.md](ArchiveProcessor/segbench-results/note-link-vlm-localize.md) and hand the final scorecard to `W52.proc-note-link-vlm-ship-owner-ok` / `W52.proc-note-link-vlm-ship`.

- [ ] **W52.bench-lang-script-expand — Incrementally expand public OCR benchmark coverage and showcase mini-archives across languages, scripts, time periods, and item types using spare capacity [S per slice · standing]** (lane: colab) (uses: light,long-clock) (cluster: colab) — **Owner, 2026-12-05 (bottom of 1.1 `W52` queue; zero app-code changes; cycling spare-capacity item — never tick `[x]`):** runs whenever higher-priority `TIER RC` and `W52` items are claimed, blocked, or finished and spare subscription tokens or Google Colab compute units are available. Keep the existing 895-page public benchmark (`L1`–`L9`, `N1`–`N6`) frozen as the comparable baseline; add new public-domain/open-license strata as a versioned extension pack covering **both** (a) **new languages/scripts** (`N7+` / `L10+`: Japanese, Persian/Ottoman Turkish, Korean, Urdu Nastaliq, Bengali/Tamil, Thai/Vietnamese, Armenian/Georgian/Ethiopic/Syriac, Central/Eastern European Latin) and (b) **missing time periods and item types** (print, handwriting, typescripts, newspapers, ledgers/forms) for **already-covered languages** (`E1+`: e.g. early modern English print/secretary hand, multi-era English newspapers & degraded 20th c. typescripts/forms, 18th–20th c. French/Spanish/Italian/Dutch/German print/newspapers/handwriting, printed & newspaper Arabic/Cyrillic/Greek/Hebrew/Yiddish, historical/handwritten Chinese, and handwritten Devanagari), with verified ground truth, explicit `(language, script, era, kind)` tags, licence audit, and image-hash contamination checks. **Showcase mini-archive rotation (added 2026-12-05):** with the initial [showcase mini-archives](docs/showcase-mini-archives/README.md) available, periodically rotate in a bounded showcase slice (`S1+` in the ledger) that curates and verifies one compact, downloadable public-domain starter archive + short walkthrough across those same languages, scripts, eras, and document types so outside historians have broad variety for walking through Processor, Reader, and Notes (keeping total committed size lean). **Anti-stuck & queue-yield protocol (mandatory):** hard **15–25 min time-box** per session (at most **one** small slice: Slice 0 harness, 1 ~40-page stratum build, 1 model × 1 stratum, or 1 compact showcase mini-archive pack — never chain slices; always exit after 1 slice so the engine re-scans the queue top-to-bottom); check `ops/autonomous/next-queue-item.sh` before starting and before every sub-step/model/Colab launch and **checkpoint + yield immediately** if any unclaimed higher-priority `TIER RC` or `W52` item appears; reserve subscription headroom (skip subscription sweeps if weekly usage is ≥75%, preferring `$0` Mac-local / spare-Colab slices); never retry-loop on a broken URL/route (mark `blocked` in the ledger and stop); cache replies by page/request ID so an early yield loses zero work. Strictly follow the 2026-12-05 routing hierarchy (**subscriptions first → Google Colab second → Stanford gateway third → OpenRouter fourth**, `$0` API wherever possible). Update `execution-plans/items/W52.bench-lang-script-expand.md`, publish aggregate scores + measurement card in `ArchiveProcessor/segbench-results/bench-corpus/` and `ArchiveOCRBench` (or update the showcase index/walkthroughs), append a dated `W52.bench-lang-script-expand-YYYYMMDD` summary to `SUITE_TODO_DONE.md`, leave this item `[ ]`, and stop. Progress & slice ledger: [`execution-plans/items/W52.bench-lang-script-expand.md`](execution-plans/items/W52.bench-lang-script-expand.md). — **Owner, 2026-12-10 walkthrough (model ceiling):** only models below Opus, or the equivalent top tier of any other family, are used in this item (Claude Sonnet 5.5 or Haiku, not Fable or Opus) unless the owner explicitly authorizes one; the Fable 5.1 arm of 2026-12-09 was overkill and is not repeated. Rule: ~/Claude/CLAUDE.md, "Compute & model routing preference".
  Pass 22 evidence condition. Before the N7 figures are relied on further (the vertical-script advice names Sonnet 5.5 at 82% and Qwen3-VL 8B at 71%), score Claude Sonnet 5.5 through the app's own OpenRouter request at low effort with the app's prompt, and Qwen3-VL 8B through the app's route with its re-read, on the 40 N7 spreads (at most $3, estimate first). If the app-route Sonnet figure differs from 82.48% by more than the paired interval, raise it in the Daemon Report. Reasons: [pass 22](execution-plans/processing-review/measure-reviews/2026-12-09.md) finding 4.
- [ ] **W52.newspaper-clipping-column-gate — Recognise clippings by shape and send them through the newspaper plan, for every user [S-M]** (lane: processor) (uses: build,light) (blocked-on: W49.corpus-legacy-retire) — **Owner, 2026-12-09 walkthrough: retire the tag rules and recognise clippings by shape, now.** The app identifies a clipping only by the owner's personal `Clippings` Finder tag, which other users do not have, and the tag keeps the page from the newspaper plan (76.0 strict NES by plan against 57.3 whole on 19 photographed clippings, provisional truth). `W49.corpus-legacy-retire` removes the tag rules; this item then widens the newspaper shape test so a clipping is recognised without any tag. It runs now on provisional model-agreed truth, like the other fold-in newspaper items (owner, 2026-12-09); the human-checked re-fit follows in `W46.newspaper-recheck-human`. Start from the measured cut (at least 60 lines with widest lines under 0.31, against today's 200-line floor in `Recogniser.pageKind`: it routes 11 of the 15 clippings whose quad is found, 10 helped, and 4 of the 96's 30 printed or Clippings-tagged pages, 2 helped; fitted in-sample, `segbench-results/newspaper-photo-kind-gate.md`). Before shipping, score the cut on pages it was not fitted on: fresh photographed clippings and ordinary printed pages (letters, reports, forms), reporting how many non-newspaper pages it routes and what the plan does to them; if it misroutes materially, tighten it or say so and stop. Whole newspaper pages must route as today. Compare the quad against no quad on the clippings it routes (the no-quad plan read more of the agreed words, +7.7 recall, W52.newspaper-quad-fallback-noquad). Update KNOWN_ISSUES and 03-layout.md. On the Closed Beta freeze's named list; `W50.beta2-cut` waits on it. Earlier text (filed by W52.newspaper-photo-kind-gate, 2026-12-09, synthesis rule; superseded by the owner's call the same day): it kept the tag, loosened the cut for tagged clippings only, and waited on W46.newspaper-recheck-human.

## Nice-to-have (1.1 release) & 2.0 release — W46 / W50 (owner, 2026-10-22; split 2026-11-24)

*Owner, 2026-12-09: the 1.1 label is dropped. Open app items under this heading are part of the Closed Beta or sit behind the 2.0 gate; see "Closed Beta operations and the 1.1 fold-in — W50.beta". The heading is kept because completed entries cite it.*

**2026-11-04:** the owner retired the twelve items that were here (not run; §"⛔ DECLINED") and promoted four into §"Document processing review — W46".
**2026-11-24:** separated into three gates: **`W46.gateway-budget-reset`** (1.0 items waiting only for the Dec 1 Stanford gateway budget reset), **`W46.nice-to-have`** (1.1 release), and **`W50.v2-release`** (2.0 release: major new platforms/features and heavy R&D / new truth campaigns).

**2026-12-01 (owner):** The four remaining GPT OCR and app-workflow benchmarks wait for the 2.0 release gate. The December 1 Stanford gateway budget-reset gate was approved.


- [ ] **W46.gpt-subscription-ocr-full — Complete GPT subscription OCR on the full public set [M]** (lane: segbench) (uses: light) (agent: codex) (blocked-on: W46.gpt-subscription-ocr) — **Owner, 2026-12-09:** released from the 2.0 gate to use spare Codex time during the Closed Beta. Run only when the rc3 reviews and beta-report triage have no Codex work waiting. No app code and no API spend. — Owner, 2026-11-30: extend the completed GPT-6.2 Sol low-effort subscription comparison to all 895 public pages. Reuse the 150 matching public replies and the 96-page owner-panel results. Collect the remaining 745 frozen public images with the same prompt, model and effort. Keep the 150-page sample report reproducible. Resume by verified request identity in bounded batches and observe subscription limits and resets, using only signed-in Codex with no paid credits, keys or gateway fallback. Report coverage, strict and answered text similarity, paired differences by stratum against saved matched Gemini 3.7 Flash and comparable routes, and wall time. Publish aggregates and a measurement card in ArchiveOCRBench. Keep source material, raw replies and references private.

- [ ] **W46.gpt-6-luna-subscription-ocr — Benchmark GPT-6 Luna OCR on both full sets [M]** (lane: segbench) (uses: light) (agent: codex) (blocked-on: W46.gpt-subscription-ocr) — **Owner, 2026-12-09:** released from the 2.0 gate to use spare Codex time during the Closed Beta. Run only when the rc3 reviews and beta-report triage have no Codex work waiting. No app code and no API spend. — Owner, 2026-11-30: run exact `gpt-6-luna` at low effort through signed-in Codex on all 895 frozen public OCR pages and all 96 scored owner pages. Use the same image bytes, prompts, references and scoring as GPT-6.2 Sol. Verify model identity and supported image input before collection and keep the reply cache keyed by model, effort, image and prompt. Resume in bounded batches, stop at subscription limits and wait for the reset. Use included usage only. Compare coverage, strict and answered text similarity, per-stratum paired differences and time with GPT-6.2 Sol on matching pages and with the existing Gemini baseline. Label any interim subset while the full Sol arm is collecting. Publish aggregates and the measurement card in ArchiveOCRBench. Keep scans, reference texts and raw replies private.

- [ ] **W46.gpt-app-benchmark-gaps — Benchmark GPT on remaining app workflows [M–L]** (lane: segbench) (uses: light,paid) (blocked-on: W50.v2-release) — Owner, 2026-11-30 (synced 2026-12-04): inventory app workflows that use or can use a GPT model, and map each to measured model, route, app prompt, input and truth set. Start with document boundaries (`c3`) and box/folder photo recognition and label fields, then check deployed rotation, the **unified cloud metadata call** (shipped in `W49.proc-metadata-unified-apply`, replacing separate dating/names/item-fields/tagging calls), and any other eligible stages. Reuse equivalent evidence from `W47.wh-seg-magazine-c3-chatgpt` and `W49.proc-metadata-consolidate-lead-gpt`, and cite older GPT-6.1 Sol segmentation and GPT-5.6 Luna container-label results as baselines. Benchmark gaps for the current GPT model where an approved route serves it, using matched frozen inputs and independent existing truth. Where the current model is unavailable, document that gap and measure an available GPT arm only where the workflow still lacks comparable GPT evidence. Follow the project route and budget rules, complete offline coverage and pricing first, and use approved inputs only. Exclude OCR, which has its own item. Report accuracy, missing or invented outputs, time, charges or subscription usage, and remaining gaps per stage. Update the relevant benchmark tables with aggregate results and measurement cards.

- [ ] **W46.gpt-6-luna-app-workflows — Benchmark GPT-6 Luna across app workflows [M–L]** (lane: segbench) (uses: light,paid) (blocked-on: W50.v2-release) — Owner, 2026-11-30 (synced 2026-12-04): add an exact GPT-6 Luna arm to every eligible non-OCR workflow in the GPT app benchmark inventory. Reuse that inventory or build it from the live app routes if still pending. Include document boundaries (`c3`), box/folder recognition and label fields, rotation, the **unified cloud metadata call** (`W49.proc-metadata-unified-apply`), and any other eligible stage the inventory finds (reusing `W47.wh-seg-magazine-c3-chatgpt` / `W49.proc-metadata-consolidate-lead-gpt` baselines where applicable). Match GPT-6.2 Sol and the current app baselines on the same frozen inputs, prompts and independent truth where available. Use low effort where supported and record exact route, model and settings. Keep collection resumable by request identity. Follow existing route and budget rules. Check route availability and input modalities per workflow, and record any uncovered arm with its specific blocker. Report task-level accuracy, missing or invented values, latency, failures and charges or subscription usage. Publish comparable aggregates and measurement cards. The full OCR arm is `W46.gpt-6-luna-subscription-ocr`.

- [ ] **W46.gpt-seg-crest-lincoln-c3 — Benchmark GPT-6.2 Sol (`c3`) on the public CREST and Lincoln segmentation boxes via ChatGPT subscription [S]** (lane: segbench) (uses: light) (agent: codex) — **Owner, 2026-12-09:** released from the 2.0 gate to use spare Codex time during the Closed Beta. Run only when the rc3 reviews and beta-report triage have no Codex work waiting. No app code and no API spend. — **Owner, 2026-12-05 (for 2.0, ArchiveOCRBench completeness; ChatGPT subscription authorized, `$0` API):** run GPT-6.2 Sol at low effort on prompt `c3` across the frozen public CREST (128 pages / 44 windows) and Lincoln Papers (261 pages / 88 windows) segmentation boxes (132 windows total) through signed-in Codex to fill the missing ChatGPT row in `ArchiveOCRBench` Part 2 (superseding the dropped October 2026 `W46.seg-lincoln-cloud-codex` run). Keep replies resumable by request identity, observe subscription limits/resets, and publish aggregates + measurement card in `ArchiveOCRBench`.

- [ ] **`W46.owner-set-grow` — grow the owner's reading set by about 200 random English pages [M]** (lane: bench) (uses: light,paid) — Owner review of the pipeline doc, 2026-11-17: the 96 resolve about 3 NES; 730-2,303 pages are needed for 1 point. Draw at random under the JPEG-originals rules, draft truth with a reader not under test (through the gateway), owner rules disputed words on a sheet; prepare the sheet and size the owner's time before asking. The $7 rule applies. (blocked-on: W46.owner-set-grow-owner-ok, W50.v2-release)
- [ ] **`W46.newspaper-photo-truth` — a small truth set of photographed newspapers [M]** (lane: bench) (blocked-on: W46.p20-newspaper-scope) (uses: light) (blocked-on: W46.newspaper-photo-truth-prep) (blocked-on: W46.gateway-budget-reset) (blocked-on: W46.newspaper-photo-truth-owner-ok) — **Held for next release / post-1.0 (owner, 2026-12-02 Neon review; decoupled from `W50.rc-reverify`).** Owner review of the pipeline doc, 2026-11-17: no photographed newspaper with truth exists (L9 is 15 scans). (needs: owner) **Updated 2026-12-04 (owner):** delegate checking the 19 existing corpus newspaper photographs to a student worker using the verified self-contained offline ZIP (`~/Library/Caches/ArchiveSuiteRehearsal/newspaper-photo-truth/student-handoff/`, ~2–2.5 student hours for all 19 pages, superseding the earlier 4-page owner-only scope). Await the returned private answer export before folding and publishing results. Pass 20. Use the scoped fold before publishing results from the private answer sheet.
- [ ] **`W47.item-fields-inference` — the owner's inference level for item fields and names, measured before it is a setting [M]** (lane: processor) (uses: build) (blocked-on: W50.v2-release) — The owner's sheet notes ask for inference as a user-set level: a name from a first name or initials, a paper from its initials. Since `W49.proc-metadata-unified-apply` (2026-12-03), cloud routes extract item fields and names inside the unified metadata prompt while local Mac routes keep the separate item-field prompt (`W49.proc-metadata-unified-mac`); both currently prohibit guessing from general knowledge. Measure any loosened inference level on both the cloud unified prompt and the local Mac item-field prompt against the item-field truth set (both OCR sets where the field applies) and fill by the same rule before it becomes a setting; inferred values are marked inferred, as the entity feature's are. detail: `ArchiveProcessor/segbench-results/item-fields-score.md` §"The fold".
- [ ] **`W46.ocr-input-colour-dropout-more` — colour dropout: an owner-checked truth, a stamp cue that tells stamps from coloured print, and dropout for Vision's lines only [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) — Filed by W46.ocr-input-colour-dropout (2026-11-11, `ArchiveProcessor/segbench-results/ocr-colour-dropout.md`): on draft truth, dropout ties for Vision on the 40 stamp-class pages (+0.7) and loses for Gemini (-7.2); a probable Vision gain only on the 16 with a real coloured mark (+3.4, -0.1 to +8.4), which the colour cue cannot separate from coloured print (24 of its 40). Three things would settle it: the owner checks the gateway draft on the built sheet (`colour_dropout_sheet.py orient`, then `build`; rerun `ocr_colour_dropout.py images` first if the bench cache dropped the images; `fold` writes the truths the report prefers); a cue (or a Vision-only test) that keeps stamps and drops coloured print; and dropout used for Vision's line geometry only, the reader's text from raw (dropout's lines under the mark hold 7.9 words a line against raw's 5.0). Only if a route then wins on the stamps with no harm on the controls and the 96 does an R02 change go to the owner. Gateway spend so far $1.22 of the item's $2 cap. — **Measurement review pass 13 (2026-11-11, P13-4, `execution-plans/processing-review/measure-reviews/2026-11-11-2.md`):** the 60 pages' draft is Gemini 3.7 Flash itself (medium reasoning, both images), the scored Gemini arm's own model, so Gemini's arms are scored only on the owner-checked truth or on a drafter that is not the scored model; the ungated Gemini arm on the 96 was never read (the report's row copies raw) and is read before any row reports it; the Vision gain on the 16 is judged on the owner's sheet.


- [ ] **`W46.eval-new-models` — evaluate new document-reading models as they appear [S per model · standing]** (lane: segbench) (uses: light,long-clock) (blocked-on: W46.nice-to-have, W46.model-sweep, W46.eval-new-models-due) — Owner, 2026-11-06; **2026-12-02 (Neon review):** gated on `W46.eval-new-models-due` in `## RECURRING` (14-day cadence via `ops/agent/arch-review.py` in `upkeep.sh`, rearm via `arch-review.py eval-done` + `plan-edit.sh rearm W46.eval-new-models-due` after each pass) so it stops re-dispatching continuously between sweeps. After the initial sweep, add genuinely new or substantially revised candidates and check what it would take to run them. Use the sweep inventory and prior measurements to avoid duplicate runs. For each promoted route, run matching settings on the 96 owner pages and 895 public pages wherever both are authorized. Update the measurement card and ArchiveOCRBench.

**Filed by Phase 4 of the processing review (2026-11-06):** confirmations and extensions the rule notes asked for that change no route or default today; each names the note that raised it in `execution-plans/processing-review/13-stage-rules/`.

- [ ] **W46.seg-adapt-second-material — Test per-collection segmenter adaptation on a second material** (lane: segbench) (uses: light,long-clock) (cluster: colab) (blocked-on: W50.v2-release) — 2.0. On a non-Lincoln pair, use about 200 reviewed training gaps, a separately judged second box including internal starts, and two training seeds. Compare with the best general model available, measure review time saved and lost starts, and implement or document personal adaptation if the benefit transfers. Use the existing private Colab handoff. Agent selects the box pair. Students 3–6 h, owner 0–30 min for unresolved boundary conventions.

- [ ] **W46.seg-free-colab — Make personal adaptation usable on free Colab if demonstrated** (lane: segbench) (uses: light) (blocked-on: W50.v2-release, W46.seg-adapt-second-material) — 2.0. Build a resumable public Lincoln notebook from preparation through training, held-out checks, Mac conversion and import. Have a tester complete it on an actual free-tier allocation. Record assigned GPU, peak memory, wall time, interruption recovery and hands-on time. Document supported configurations and offer the workflow only where proved. One tester 30–60 min hands-on, no new labels.

- [ ] **`W46.seg-enclosure-truth` — the cover-to-enclosure truth, classes A to D [M]** (lane: bench) (uses: light) (blocked-on: W50.v2-release) — So enclosure handling is scored rather than inferred from two gaps (`10-gap-audit.md`, segmentation paragraph); evaluate the cloud unified-metadata enclosure proposals shipped in `W49.proc-metadata-unified-apply` (2026-12-03) alongside segmentation-time cues.

- [ ] **`W46.seg-mac-8gb` — the 2B beside the app on an 8 GB Mac [S]** (lane: segbench) (uses: light,machine) (blocked-on: W50.v2-release) — Whether the local segmenter fits an 8 GB Mac with the app running; the sheet shows `manual` there until measured.

- [ ] **`W46.ocr-mac-27b` — a 27B-class reader on a 32 and 64 GB Mac [S]** (lane: segbench) (uses: light,machine) (blocked-on: W50.v2-release) — Qwen3.6 27B 4-bit (8-bit at 64 GB) on the 96, both sets, with peak memory and seconds a page, for reading, the dating image pass and trace prompt, and the entity prompt (and check whether a 32/64 GB Mac can revisit the unified metadata call with images or a stronger 27B+ model, since `W49.proc-metadata-unified-mac` kept separate calls on local Macs); fills the upper Mac tiers, which pick from the 16 GB rows until then. Needs hardware the lab lacks (gap audit open question 4; the owner's 32 GB Mac only if necessary).

- [ ] **`W46.layout-by-reader-size` — whole page against regions by reader size and kind [S]** (lane: segbench) (uses: light,paid) (blocked-on: W50.v2-release) — E-layout test 3 on the 96 and L1, L3, L4, order-free scoring (about $0.40 paid arm); settles clippings and periodicals, which read whole today.


- [ ] **`W46.truth-96-human-keyed` — Transcribe 95 of the 96 OCR benchmark pages independently and settle differences [M-L]** (lane: bench) (uses: light) (blocked-on: W50.v2-release, W46.truth-96-human-keyed-prep) — Owner, 2026-11-18: two people each transcribe every page from the images, and a third settles their differences. The owner chooses the readers. Share the materials privately with the assigned students under the standing access grant. The comparison will replace an OCR reference drafted by Claude Opus 5.5 and Gemini 3.8 Flash with an independently typed reference for this trial (`ocr-truth-bias.md`). Record before-review agreement and the third reader’s time. Owner, 2026-11-30: exclude p081 from both student assignments and collect no student timing. Preserve partial work, portable backups and difficult-page flags. Report flagged pages separately and compare both references on the same settled pages. Save the settled text as a new reference version alongside the existing one, then rescore the saved OCR outputs with no new model calls. Report the Gemini and Claude score changes first and bring any ranking changes to the owner. Deferred to 2.0 on 2026-11-24. Full preparation moved to 1.1 on 2026-11-28. [Work plan](execution-plans/items/W46.truth-96-human-keyed.md).




- [ ] **`W46.marks-truth-independent` — an independent marks truth and a boxes test [M]** (lane: bench) (uses: light) (blocked-on: W50.v2-release, W46.marks-sampling-support) — A second owner draw of pages the pre-flag did not choose (MRK-1), the 8 excluded core pages resolved, and a test of a VLM that returns boxes with its text against the owner's mark boxes; any detector ranking waits on it.

- [ ] **`W46.capture-warning` — a capture warning calibrated on real captures [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) — Real phone captures with known truth (L-capture test 10, about 40 minutes of the owner's time, or SmartDoc-QA), sharpness in Vision word boxes with a held-out cut; intermediate ladder rungs for a pixel floor and the framing check (quad against raw; 20 capture tags spot-checked) folded in. Gates any live warning in the companions. **Owner, 2026-11-19 (call 15):** "Keep this in Nice to Have." Moved to 2.0 (2026-11-24). When the warning is calibrated, ask him again whether to offer it (call 13).
- [ ] **`W46.kinds-mixed-truth` — a body-text truth on mixed pages, and the document prior [M]** (lane: bench) (uses: light) (blocked-on: W50.v2-release) — A body-text score on mixed pages drawn at random under the owner's cut, not by a pre-flag (an owner sheet); and whether a document prior fixes any of the 16 under-floor minority pages.
- [ ] **`W46.newspaper-recheck-human` — Re-score the newspaper flags and layout on human-checked photographs [S]** (lane: segbench,processor) (uses: light) (blocked-on: W50.v2-release, W46.newspaper-photo-truth) — **Owner, 2026-12-09:** the beta ships the two newspaper read-poorly flags on scan-only calibration and the photographed-newspaper layout on model-agreed truth. When the student's 19-photograph sheet is back, re-score all three on it and adjust the cuts or routing if the checked truth disagrees.
- [ ] **`W46.seg-general-eval-human-recheck` — Repeat the local segmenter comparison on owner-reviewed collections [S]** (lane: segbench,processor) (uses: build,machine) (blocked-on: W50.v2-release, W46.seg-owner-rc-collections) — **Owner, 2026-12-09:** the beta decides `shipped-c1` against `c3` on model-agreed provisional truth. Repeat the paired replay on the owner's reviewed collections and change the shipped default if the human-reviewed result differs.
- [ ] **`W50.v2-release-branch-decide` — Decide whether 1.0.x patches get a release branch [S · owner]** (lane: ops) (uses: light) (blocked-on: W50.v2-release, W40.h4) (needs: owner) — **Owner, 2026-12-09:** deferred from the beta, where only fixes and named items touch app code on `main`. After Public 1.0, put to the owner whether patch releases need their own branch; it needs a change to the Agent Manager's `publish-main` helper and a plan for the tracker on two branches.
- [ ] **`W52.capture-log-export` — A log export in the Android and iPhone capture apps [S-M]** (lane: processor) (uses: build) (blocked-on: W50.v2-release) — **Owner, 2026-12-09:** the phone apps have no way to save a diagnostics file; TestFlight collects iPhone crashes but Android has nothing. Add an export of recent capture and transport logs with no photographs or document text, matching the Mac apps' Help ▸ Export Logs.
