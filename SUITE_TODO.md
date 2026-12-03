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

All 34 findings of the owner-commissioned Codex review (2026-07-29, baseline `bfcb38e`) shipped; one owner-held
follow-up remains below. ⛔ Do NOT restore a "drains first" marker without a fresh owner decision (he kept the
review pause). ⛔ Do NOT re-promote the candidates Codex refuted or deliberately did not re-report, and do not
re-mine the prior-art branch `wt/codex-processor-bugfixes-20260712`. The section's background (source, routing,
refuted list, prior-art audit) moved verbatim to `SUITE_TODO_DONE.md` §"History moved from SUITE_TODO.md (doc-fix, 2026-11-25)".

### HIGH — all five daemon-AUTHORIZED per item ([`OWNER_AUTHORIZATIONS.md`](OWNER_AUTHORIZATIONS.md)); Tier-2, scratch copies only

### MEDIUM

### LOW

### Follow-ups discovered while fixing Wave 23

- [ ] **W23.m4-fu — a page-specific reveal opens a NEW window per page instead of navigating an open one (lane: reader) (uses: build)
  [S · LOW · UX] — ⛔ DO NOT IMPLEMENT UNPROMPTED: the owner chose to KEEP the current behaviour.**
  ⚠️ **This item is filed as the REVERSAL of a decision, not as work.** It is contingent on a judgement only the
  owner can make — *"implement it only if window sprawl becomes a real annoyance"* <!-- policy-ok: this IS the gated item, parked in the plan's HOLD QUEUE as owner judgement --> — so a session must NOT pick
  it up on its own. It sat in the actionable WORK QUEUE until 2026-08-13, when a walk of the first five queue
  items caught that `next-queue-item.sh` was offering it as `ok`: the metadata tail carried no owner marker, so
  the daemon would have implemented a change the owner had explicitly declined. Parked in the plan's HOLD QUEUE
  as owner-judgement (gating category 2). Residual of W23.m4, filed 2026-07-31 from the Daemon Report. Since m4, the cited page is
  part of the document window's `openWindow(id:value:)` value, so SwiftUI value identity gives two links to
  *different* pages of the same document two windows (same page → one). **Owner reviewed and chose to keep
  the current behaviour** — one view per citation is what you want when comparing two passages — so this is
  filed as the reversal, not as a bug: implement it only if window sprawl becomes a real annoyance when <!-- policy-ok: gated, see the ⛔ header of this item -->
  clicking through a note that cites many pages of one document. **Do (if picked up):** look up an already-open
  window for that document in a window registry and navigate it to the cited page rather than opening a
  second one; keep an explicit "open in new window" affordance so the compare-two-passages workflow survives.
  Needs the registry, so it is its own item and not a tweak.
  | files: ArchiveReader/macOS/Sources/ArchiveReader/ (document window open path) | Tier-1 | S | **owner judgement**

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

The owner moved this import into the 2.0 queue on November 30, 2026. His August 1 condition still applies:
*“We don't want to do that until we're happy with the basic structure of Notes as an app.”* The owner
confirms that condition through `W49.notes-devonthink-ready`. Retain the full import plan as an exception to
the normal plan cleanup convention.

- [ ] **W49.notes-devonthink-import — Migrate the personal DEVONthink databases into Archive Notes [L · Tier-2]** (lane: notes) (uses: build) (blocked-on: W50.v2-release, W49.notes-devonthink-ready) — Start with the DTI-0 extraction and ground-truth pilot on copies of both databases. Follow the existing offline extraction, transformation, fresh-library build and reconciliation plan. Verify the current Notes model and Reader link prerequisites, preserve originals, and obtain the owner's acceptance of the reconciled library before adoption. Includes roughly 40,000 notes and excerpts. [Import plan](execution-plans/devonthink-import.md).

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

- [ ] **W46.seg-general-eval-ship — Evaluate on untouched collections and ship a verified general Mac model** (lane: processor,segbench) (uses: build,machine) (blocked-on: W46.seg-general-train, W46.seg-general-eval-pilot, W46.seg-general-gap-pilot, W47.wh-seg-kit-c3) — **Updated 2026-12-02 (Neon technical audit + owner):** re-blocked on `W47.wh-seg-kit-c3` so the 6–15 student hours evaluate the upgraded, calibrated `c3` Mac 2B candidate rather than the obsolete `c1`/image-only/empty-cue/uncalibrated `strict-all` model. **Untouched holdout pool (owner, 2026-12-02):** draw the ~8–10 untouched evaluation collections (~150–200 consecutive photos each) from the owner's OneDrive archive of collections not present in the local corpus folder; ask the owner to copy that small sample onto this Mac only once `W47.wh-seg-kit-c3` clears the local Mac screen and this item is ready to stage packets. If the upgraded `c3` candidate clears the multi-seed Mac screen on both exact grouping and calibrated checks/100 pages, extend blind evaluation to 1,000–1,500 total gaps across approximately 8–10 varied collections. Use the preliminary 100 single-reader decisions only as a separately reported check. Measure review time on the broader sample. Set the decision criteria before opening the final boxes. Compare the frozen candidate and shipped model on review minutes per 1,000 pages, exact document grouping, missed starts, false splits and per-collection regressions. Check speed, memory and loading alongside Processor on the 18 GB Mac. Package the winner for local use if the improvement holds under the established model distribution workflow. Total evaluation budget including the 100-gap pilot: students 6–15 h, owner 0–45 min for genuinely unresolved boundary conventions or a final comparison. Training-label time is separate. (blocked-on: W46.seg-general-eval-ship-owner-ok) Owner, 2026-12-01 walkthrough (gate answered): stage the assignment packets in a private local folder; the owner distributes them to the readers and adjudicator and returns the answers and timings separately. Send nothing to any person or channel.

- [ ] **W46.seg-general-label-expand — Extend targeted training labels only where the pilot pays off** (lane: segbench) (uses: light) (blocked-on: W46.seg-general-gap-pilot, W46.seg-general-eval-ship) — Use the pilot learning curve, remaining failure types and measured minutes per gap to size a larger student batch across underrepresented or mixed-tagging collections. Bring a quantified staffing proposal before assigning larger batches. If justified, train in increments, measure marginal gain on development boxes, verify on fresh untouched collections and package a Mac improvement if earned. Otherwise close with the measured stopping point. Human time scales with the proposed batch.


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
  Latest pass: [pass 20, 2026-12-01](execution-plans/processing-review/measure-reviews/2026-12-01.md), through 6f506ccc. Twelve completed result items. Seven independently checked corrections. Review spend $0.













- [ ] **W46.ocr-cells-l4-more — more forms-L4 pages with cell truth, then the cell reading beyond the 3-page bank [M]** (lane: segbench) (uses: light,paid) (cluster: colab) (blocked-on: W50.v2-release) — Split from W46.ocr-family-coverage, 2026-11-17. The only L4 cell truth is the frozen bank's 3 register pages (27 fields; whole 17, table 20, cell 12 of 27, `segbench-results/bench-corpus/regions-cells-20261025.md`). Draw about 20 more L4 ledger/form pages from the 895 at random, draft per-cell truth through the gateway with two readers not under test (2026-10-30: no session reads pages as data), owner rules the disagreements on a sheet built to the 2026-11-05 sheet rules (size his time first), freeze a second bank with `regions_cells.py` (relax its one-capability-page check), then read whole/table/cell on Sherlock with Qwen3.6 27B and, if W46.ocr-family-coverage is scored by then, its best reader. The $7 rule applies to the drafting. Progress: `execution-plans/items/W46.ocr-cells-l4-more.md`. **Behind nice-to-have (owner, 2026-11-18); moved to 2.0 (`W50.v2-release`, owner, 2026-11-24):** the cell sheet was declined, not answered; the owner does not know the forms material well enough to rule it. Drafts ($0.27) and the sheet stay in the bench cache and ~/Downloads/cells-l4-sheet-20261118/.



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





- [ ] **W46.seg-check-context-time — Time the wider flagged-boundary sheet with the owner [S · Tier-2]** (lane: processor) (uses: build) (blocked-on: W46.seg-check-context, W46.seg-check-context-time-owner-ok) — Owner timing session, after the context strip ships. The existing 3.2 s/gap (92 gaps) was measured on the two-page sheet and is not a measurement of this wider view. Run `ArchiveProcessor/scripts/time-flagged-checks.sh` interactively at the owner's normal pace ($0, cached images, no model or key); it rebuilds a pair-only pack with up to three images either side and orientations, retains old logs, and prints the gate-approval command when Done. The owner answers the gaps and adds notes; after he approves the gate with the run path, the engine scores the new log, states practice/repeated-material limits, records the new result and adjusts `SettingsSolver.checkSeconds` only to the measured figure. Do not repeat the old pair-only timing pack or run a human session unattended. Measurement review pass 15 (P15-7): also score wrong and unsure answers and achieved exactness on known truth, apart from ideal/perfect-correction after-checking figures; seconds alone do not measure achieved accuracy.






- [ ] **`W46.post-read-flag-readers` — a read-poorly flag for the readers other than Apple Vision [M]** (lane: processor,segbench) (uses: light) (blocked-on: W46.capture-warning) — W46.post-read-quality-flag (2026-11-18) shipped the flag for Vision's own readings only: disagreement with Vision ranks the other readers' errors on plain photographs (LightOnOCR 82% caught at 5% false alarms, cross-validated) but a cut fitted there flags 21% of Gemini's good readings of damaged images, and no Swift route returns token log-probabilities. Fit a per-reader rule on real captures (W46.capture-warning) with the open readers' ladder readings beside them (not on the Mac; a Sherlock collection may hold them), or have the local routes return log-probabilities; same 5% ceiling, same report (`post_read_flag.py`). **Since then (measurement review pass 17):** W47.wh-read-flag-readers (2026-11-19) shipped a per-reader cut for 14 readers fitted on the 96 plain photographs (Gemini 3.7 Flash also on the ladder's 480 defect images); what remains here is fitting and checking them on real captures.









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

- [ ] **W49.proc-metadata-consolidate-lead — The unified metadata call on the lead cloud models, with the Sherlock fold and the VLM-reader image-pass test [S-M]** (lane: segbench) (uses: light,paid) (blocked-on: W49.proc-metadata-consolidate-lead-prep, W49.proc-metadata-consolidate-lead-owner-ok) (blocked-on: W46.gateway-budget-reset, W46.p19-metadata-baseline, W46.p19-metadata-truth, W46.p19-date-image-design) — Filed by W49.proc-metadata-consolidate, 2026-11-24. **Owner, 2026-12-02 (Neon review):** complete now on Claude's 150-document panel (`claude-fable-5-1`, `claude-haiku-4-5`) plus the already-collected partial GPT replies (9–10 docs) and Sherlock Qwen3.6 27B fold, and write the go/no-go for `W49.proc-metadata-unified-apply` immediately without waiting for Saturday's ChatGPT reset; full GPT coverage is split to `W49.proc-metadata-consolidate-lead-gpt`. **Owner, 2026-12-02 (gate `W49.proc-metadata-consolidate-lead-owner-ok`):** models chosen on merit in [the item file](execution-plans/items/W49.proc-metadata-consolidate-lead.md) across top-end and cost-efficient tiers on the Claude/ChatGPT subscriptions (one-item exception to the 2026-10-21 plan-route rule) or OpenRouter within the cumulative $7 rule. Preserve separate request identities, apply pass 19 comparators and eligible-fill checks, and report any unmeasured arms/fields explicitly in the go/no-go.
- [ ] **W49.proc-metadata-consolidate-lead-gpt — Extend unified metadata lead trial to full GPT subscription coverage [S]** (lane: segbench) (uses: light) (agent: codex) (not-before: 2026-12-05) (blocked-on: W49.proc-metadata-consolidate-lead) — **Owner, 2026-12-02 (Neon review):** split from `W49.proc-metadata-consolidate-lead` so unified metadata can be implemented and tested while waiting for the ChatGPT subscription weekly reset on Sat 2026-12-05. Extend `lead-gpt-6.2-astra-{text,image}` and `lead-gpt-6.1-terra-{text,image}` from the 9–10 saved replies to the same 150-document frozen panel via signed-in Codex (`$0` real money, one-item subscription exception inherited from `W49.proc-metadata-consolidate-lead`), update `ArchiveProcessor/segbench-results/metadata-unified-lead*.md` and `ArchiveOCRBench`, and report any material delta against the Claude panel (does not block `W49.proc-metadata-unified-apply` or `W50.rc-*`).
- [ ] **W49.proc-metadata-unified-apply — One post-OCR metadata call in the Processor [M · Tier-2]** (lane: processor) (uses: build,vm) (blocked-on: W49.proc-metadata-consolidate-lead) — Filed by W49.proc-metadata-consolidate, 2026-11-24: implementation follows a positive decision from the lead trial on eligible sender, recipient and final dates against the shipped paths, title/byline/publication date on the image arm, and measured costs and latency for comparable calls (pass 19, P19-1 to P19-3). One call after OCR, with the page images, in place of the tagging, trace, entity and item-field calls: `metadata_unified.PROMPT` with the place-format rule; **head + tail text window on cloud routes (owner, 2026-11-25): when document text exceeds 8,000 characters, send the first 6,000 + last 2,000 characters (with a clear omission marker) instead of truncating at 8,000, so signatures on 5+ page letters are not cut off**; the reply's quotes through the existing evidence checks (`EntityExtractor.evidence`, `DateRoute.evidenceCheck`); `ItemFieldPolicy`'s fill verdicts and `EntityRunPolicy` applied to the one reply; the enclosure proposal (`announces`, `sent_with_previous` with its quote) written on every reading route, which closes the W37.dual-date limitation (`ArchiveProcessor/KNOWN_ISSUES.md`); the collection's numeric date-order setting (W49.proc-pipeline-prune-apply, point 5) for all-numeric dates; the same call on the local route (the Sherlock 27B row says whether the open model holds up). `prompts.md` gains the call and retires §5, §8, §9's trace and §10; `scripts/test-date-route.sh`'s cases move to the new call.
- [ ] **W49.proc-arch-review — Standing delta architecture and anti-drift review for Processor [S-M · standing]** (lane: processor) (uses: light) (blocked-on: W49.proc-arch-review-due) — Owner, 2026-11-24; **updated 2026-12-02 (Neon review, Decision 3):** standing delta-only review on top-range models (`GPT-6.2 Astra`, `Fable`, or `Neon`). At milestone and pre-RC gates, pair **two different model families** (never the authoring family alone) and require every finding to include a concrete failing test or survive a cross-family refute-check before entering the queue. Triggered automatically via `ops/agent/arch-review.py` in `upkeep.sh` every 12 Processor source commits and at milestone gates. Reviews only commits since last review SHA against 5 failure classes: (1) multi-path drift across fresh/resume/batch/Live Capture, (2) uncoordinated local-model subprocesses or >10 GB memory regressions, (3) additive-only UI bolted beside legacy controls, (4) new inline `#if DEBUG` `*TestDriver.swift` files in the app target, (5) silent failure swallowing. Files focused follow-ups, runs `ops/agent/arch-review.py done <SHA>`, and rearms `W49.proc-arch-review-due`. **Last reviewed: `aa730f05c` (2026-12-02, Claude Fable 5.1 half; the Codex half and the refute-check of its 16 candidates are `W49.proc-arch-review-refute-1202`, because the ChatGPT workspace was out of credits until 2026-12-05). The next pass reviews `aa730f05c..HEAD`.** [Review and candidates](old/W49.proc-arch-review-20261202.md) · [prior review](old/W49.proc-arch-review-20261130.md).

- [ ] **W49.proc-arch-review-refute-1202 — Cross-family refute-check of the 2026-12-02 Claude review candidates, and Codex's own hunt over `4dca78be..aa730f05c` [S]** (lane: processor) (uses: light) (agent: codex) (not-before: 2026-12-05) — Owner Decision 3 (2026-12-02): at a pre-RC gate two model families review, and a finding enters the queue only with a concrete failing test or after surviving a cross-family refute-check. The Claude half ran on 2026-12-02 ([record](old/W49.proc-arch-review-20261202.md)); Codex could not (workspace out of credits, weekly window resets 2026-12-05). On Codex: (1) refute-check each of the record's 16 numbered candidates against the code at `aa730f05c`, reading the code rather than the summary (Fable grep-confirmed the flagged lines of candidates 1, 2, 3 and 6; their consequences are still reasoned); (2) for each survivor file a suspect `S-078+` in `verification/SUSPECTS.md` (raised by both models) and one lean two-step `W49.proc-s0NN-verify` item (failing test on unpatched code, then the fix, same session), mirrored in the plan; (3) record each refuted candidate with its reason in the record file; (4) run Codex's own hunt over the same range against the five classes — a new Codex finding enters the queue only with a concrete failing test, otherwise it is recorded for the next Claude pass to refute; (5) append the Codex half to the record. Reads only; no build.

- [ ] **W49.proc-driver-lint-suffixes — Cover every whole-file `#if DEBUG` file in the Processor app target with the release-driver lint [S]** (lane: processor) (uses: light) — Found by `W49.proc-arch-review` 2026-12-02. `scripts/lint-release-drivers.sh` checks only `*TestDriver`, `*ProofDriver` and `*Contract`; twelve guarded files (5,345 lines: `*Tests.swift`, `*Test.swift`, `*Fixture.swift`, `*Probe.swift`, `*LiveDriver.swift`, `Models/ProcessorUITestConfiguration.swift`) are never checked for their guard, and a new file with one of those suffixes passes the no-new-inline-driver rule. Make the lint find every file whose first line is `#if DEBUG` (or extend the suffix list and add the twelve to `release-driver-allowlist.txt`), demand the guard and the allowlist entry for each, and extend `--self-test` with a planted unguarded `PlantedFixture.swift` and a planted new guarded `PlantedTests.swift`, both of which pass today. Note in the allowlist header that `OCR/VisionPhotoRetryOverlapContract.swift` (added 2026-12-01) was grandfathered the day before the list existed.

- [ ] **W49.proc-seam-checks-1202 — Repair the three Processor seam checks the 2026-12-02 review found red or blind [S]** (lane: processor) (uses: light) — (a) `scripts/check-page-reader-seam.sh` exits 1 at `aa730f05c`: the manual-review `ocr` status property (`ManualReview/ProcessorManualReviewRecord.swift:39,49`, `ProcessorManualReviewWindow.swift:224`) matches the `x.ocr` reader-call pattern, so `scripts/test-page-reader.sh` is red on main (the health gate does not run it). Exclude a property that is compared or coalesced (`.ocr ==`, `.ocr ??`, `.ocr.`) or rename the property, and add a self-test that plants a real `client.ocr(` call and a property read. (b) `scripts/check-local-model-seam.sh` exempts the whole `OCR/SearchableArchival.swift` file, and `SearchableArchival.run(_ qpdf: URL, …)` launches any URL it is given; `OCR/PDFNoteLinkWriter.swift` is a new production caller. Add a caller allowlist for `SearchableArchival.run` as check 2 has for `LocalAgentClient`, or constrain `run` to `CompressedPage.qpdf`; the self-test plants `run(URL(fileURLWithPath: "/usr/bin/python3"), ["-m","mlx_vlm.server"], …)` in an unlisted file, which passes today. Say in the header that drivers, contracts and `packages/VisionOCRKit` launch processes outside its scope. (c) `scripts/check-pipeline-seam.sh` covers only `OCRProcessor` stage names on four Process Files routes; manual review (`ManualReview/ProcessorManualReviewFiling.swift`), Live Capture (`Capture/LiveCaptureProcessor.swift:3498`) and adoption (`Adoption/AdoptionConversion.swift:187`) build a `ProcessorCatalogueRecord` and call `ProcessorCatalogueFiling.file` themselves. Either add a check that every `ProcessorCatalogueFiling.file(` caller builds its record through `ProcessorCatalogueRecord.fileFields`/`documentFields`, or record in the header why those filers are out of scope. Pure shell; no build.

- [ ] **W49.proc-value-rules-unit — Move the 2026-12-02 range's value-only rules into `ProcessorCore` and test them in `ArchiveProcessorTests` [M]** (lane: processor) (uses: build) — Found by `W49.proc-arch-review` 2026-12-02; the Processor guide says a driver moves when next touched, and this range grew five drivers and added two app-target test files while adding one unit test. Rules tested only through app drivers, several through live Vision runs on rendered JPEGs: `ContainerLabelCapture.explicitMarkerNumber(in:type:reader:)` with `ContainerLabelReader.proposals(lines:type:)` (`OCR/LocalModelsTestDriver.swift:487-558`), `LiveCaptureProcessor.existingCollection(named:in:ignoringCase:)` (`Tagging/DateRouteTestDriver.swift`), `AdoptionInventory.proposal(from:colours:review:)` with `DocumentTags.parse` (`Adoption/AdoptionTestDriver.swift:202-239`), `PrintedNoteLinks.find(in:unread:)` split from the Vision-reading `read` (`OCR/TextLayerNoteLinkTests.swift:116-181`), `WindowPromptRenderer.render` / `WindowPromptTemplates.c3` (`Segmentation/SegmentationEngineTestDriver.swift:173-180`), `OCRProcessor.pendingRunFingerprintV2` (`Segmentation/SegmentationReviewTestDriver.swift`). Pattern: `W49.proc-photo-retry-unit` and `VisionPhotoRetryEligibilityTests`. Keep the app contracts for the end-to-end halves; delete the driver cases the unit tests replace.


- [ ] **W49.proc-s068-check — Fix S-068: block remote custom gateways from passing as local under "Keep pages on this Mac" [S]** (lane: processor) (uses: build,vm) — **Owner, 2026-12-02 (Decision 3 lean 2-step rule):** Codex Astra found S-068 and Claude Opus 5.5 already reproduced it in the VM at `742e6bff` (`W49.proc-s068-verify`); skip redundant 3rd-session re-verification and fix directly (unpinned from Codex). Ensure a custom gateway whose URL is not loopback/local cannot appear enabled under "This Mac — free, offline" or keep the local-only lock message even if the local-model checkbox is ticked. Commit the failing-then-passing VM regression test (`SettingsTabsUITests`), update `verification/SUSPECTS.md` (S-068 → `fixed`) and `ArchiveProcessor/KNOWN_ISSUES.md`. [Evidence and patch](verification/evidence/processor/W49.proc-s068-verify.md).


- [ ] **W49.proc-s071-check — Fix S-071: coordinate Ovis photo rereads with held external handwriting-server requests [S]** (lane: processor) (uses: build,machine) — **Owner, 2026-12-02 (Decision 3 lean 2-step rule):** Codex Astra found S-071 and Claude Opus 5.5 already reproduced overlap on fresh and resumed scratch runs (`W49.proc-s071-verify`); skip redundant 3rd-session re-verification and fix directly (unpinned from Codex). Route Ovis photo rereads and own-server handwriting turns through the local-model supervisor's exclusivity lock so both do not hold heavy local RAM concurrently (or ask owner only if a real UX trade-off prevents serialization). Keep `ArchiveProcessor/scripts/test-vision-photo-retry-overlap.sh` as the regression test and update `verification/SUSPECTS.md` (S-071 → `fixed`). [Evidence](verification/evidence/processor/W49.proc-s071-verify.md).

- [ ] **W49.proc-s072-check — Fix S-072: report unreadable catalogue records in Find Flagged Files instead of calling them unflagged [S]** (lane: processor) (uses: build,vm) — **Owner, 2026-12-02 (Decision 3 lean 2-step rule):** Codex Astra found S-072 and Claude Opus 5.5 already reproduced it in the VM (`W49.proc-s072-verify`); skip redundant 3rd-session re-verification and fix directly (unpinned from Codex). Surface unreadable companion counts clearly in both the empty-flagged message and when opening Improve OCR alongside valid flagged files, keeping the selection rule. Update `FlaggedFinderMessageUITests` as the regression test and mark S-072 `fixed` in `verification/SUSPECTS.md`. [Evidence](verification/evidence/processor/W49.proc-s072-verify.md).
- [ ] **W49.proc-s077-verify — Verify and fix S-077: Find Flagged Files may drop the unreadable-folder count when nothing is flagged [S]** (lane: processor) (uses: build,vm) — **Owner, 2026-12-02 (Decision 3 lean 2-step rule):** write a failing scratch/VM test on unpatched code first; if not reproduced, clear S-077 with a regression test; if reproduced, fix it in the same session (can batch with `W49.proc-s072-check`) and mark S-077 `fixed` in `verification/SUSPECTS.md`.

- [ ] **W49.proc-s073-check — Fix S-073: surface failed optional Ovis photo rereads in the finished run summary and history [S]** (lane: processor) (uses: build) — **Owner, 2026-12-02 (Decision 3 lean 2-step rule):** Codex Astra found S-073 and Claude Opus 5.5 already reproduced it (`W49.proc-s073-verify`); skip redundant 3rd-session re-verification and fix directly (unpinned from Codex). Keep Vision's text and the five-attempt limit, while recording and displaying failed optional Ovis reread counts in the run summary/status and history record. Add a unit/scratch regression test and mark S-073 `fixed` in `verification/SUSPECTS.md`. [Evidence](verification/evidence/processor/W49.proc-s073-verify.md).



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

The owner answered the withheld-features sheet on 2026-11-19 (`execution-plans/processing-review/13-stage-rules/14-owner-calls.md` call 15; the entries are `16-withheld-review.md`). One item for each feature he released, and one for the work each "ask again later" waits on, except where an open item already is that work (W46.enh-small-reader-power for glare, W46.capture-warning for the retake warning, both behind nice-to-have at his word). The eight he kept withheld need no work.

- [ ] **`W47.seg-local-logprob-cal` — calibrate local 2B segmentation confidence using token log-probabilities and window disagreement [S]** (lane: segbench,processor) (uses: build,machine) — **Filed 2026-12-02 (Neon technical audit; `$0`, Mac-only, runs before `W47.wh-seg-kit-c3`):** Today the shipped 2B emits verbalized JSON `"confidence"` `>= 0.99` on 77.8% of boundaries and `< 0.90` on 0.0%, forcing `fit_level` to `<= 0.995` and flagging 80.4 of 86.8 gaps/100 pages (nearly Full Manual), even though two-window disagreement separates errors sharply (2.1% right vs. 45.2% wrong). Extract real next-token softmax probabilities `P("new") / (P("new") + P("continue"))` at the decision token from `mlx-vlm` (`logprobs`) alongside two-window disagreement on the 5 frozen owner boxes (fit temperature/threshold on dev boxes, score test boxes once). Report error-detection AUROC, checks/100 pages, and exactness after checking at 98% against the verbalized baseline (`80.4` checks/100p). If calibrated token logprobs cut checks/100 pages materially without violating the 98% bar, wire them into `LocalSegmenter.swift` / `method_local.py` with unit tests.
- [ ] **`W47.wh-seg-magazine-c3-chatgpt` — refit the ChatGPT segmentation voter and the Claude-and-ChatGPT approach on prompt c3 [S]** (lane: processor) (uses: light) — Filed by W47.wh-seg-magazine-c3-refit, 2026-12-02, which refit GLM and the Mac 2B. Owner, 2026-12-02 walkthrough: approved Codex on the ChatGPT subscription for this one refit ($0 real money, one-item exception to the 2026-10-21 plan-route rule); choose the GPT segmentation model on merit using contemporary model information (compare current candidates such as `gpt-6.1-sol`, `gpt-6.2-sol`, and `GPT 5.6 Luna` rather than assuming `gpt-6.1-sol`). **Audit note (2026-12-02):** explicitly check whether the chosen model avoids `gpt-6.1-sol`'s verbalized-confidence collapse (90.3% `>= 0.99`, 79.1 checks/100p). The `openai` and `mix` rows still show their c1 level and figures with the "earlier instructions" note. Run as `seg_magazine_c3_refit.py` does for GLM: c3 on the five boxes' 310 windows, the development boxes first and the level frozen before the test boxes, the test boxes scored once; the mix refit from Claude's cached w1 answers and the new ones; the rows replaced with c1 kept as `replaces`, their figures note dropped; `seg_pair_ties.py`, the stage note and `settings_routes.py` brought along.
- [ ] **`W47.wh-seg-kit-c3` — teach the Mac 2B the article-within-issue rule with fixed LoRA targets, Vision OCR, balanced clean data and calibration [M]** (lane: segbench) (uses: build) (cluster: colab) (blocked-on: W47.seg-local-logprob-cal) — Filed by W47.wh-seg-magazine-c3-refit, 2026-12-02; **upgraded 2026-12-02 (Neon technical audit).** Before launching Colab retraining on prompt `c3`, fix all five training-pipeline flaws uncovered by the audit: (1) **LoRA target bug (`institutional-compute/train_seg.py:204`):** include Qwen3.5's 18 Gated DeltaNet `linear_attention` projections (`in_proj_qkv|in_proj_z|in_proj_a|in_proj_b|out_proj`) alongside full-attention/MLP projections, with a unit test confirming all 24 layers adapt; (2) **train/inference OCR parity & real cues:** run free local Apple Vision OCR (`$0`, zero ABBYY) on training windows and train ~75% Vision OCR + ~25% image-only, preserving concise real `"cue"` strings in exact prompt key order (never wipe cues to `""` or inject `"null"` tokens); (3) **verified `c3` teacher:** check candidate teacher `c3` accuracy on IllustratedReview + Sasha before relabelling (do not assume `c1`-weak Qwen3.5-27B); (4) **balanced clean data & holdout:** cap/sqrt-sample per-collection counts (fixing the 51.7% top-3 skew), deduplicate identical SHA-256 page runs, and retain an untouched corpus holdout split for `train_seg.py check`; (5) **multi-seed complete screen:** train ≥2 seeds, move manifest check to `c3`, apply `W47.seg-local-logprob-cal`'s calibrated logprobs, and report dev+test (`checks/100p`, `exact%`, `AUROC`), 6-box (CREST/Sasha/Stanton/RG165 separate from Lincoln), IllustratedReview (`c3`, zero training overlap), and the 93 `W46.seg-general-eval-pilot` gaps before unblocking `W46.seg-general-eval-ship` and `W41.app-local-seg-publish`.

## Processor local OCR setup


## Known limits are queued, accepted or asked (owner, 2026-11-19)

Owner, 2026-11-19 walkthrough: the Luna label cost sat in ArchiveProcessor/KNOWN_ISSUES.md with no item, found only
because the owner asked. "It's important to not just let problems like this accumulate." The rule is in CLAUDE.md,
"Definition of done": every KNOWN_ISSUES bullet carries a disposition, `(queued: TAG)`, `(accepted: reason)` or
`(asked: GATE)`.

- [ ] **`W49.proc-chatgpt-real-signin` — the ChatGPT plan route checked against OpenAI's real servers [S]** (lane: processor) (uses: build) (blocked-on: W49.proc-chatgpt-real-signin-owner-ok) — The route is proven only against an in-process fake. With the owner signed in once with a real ChatGPT account, run one real segmentation window and check inline `input_image` parts are accepted (else `subscription_sharing_unsupported_capability`), `reasoning.effort` is accepted, and the client id behaves when a different account signs in after sign-out; fix what fails. Covers §W36.seg-opt-siwc "Built and tested against a fake only". Filed by W49.ki-audit-processor. **Owner, 2026-11-19 walkthrough: yes, he will sign in once after the plan's weekly reset on Sat 21 Nov 13:25 (call 19). It is the Processor's own Sign in with ChatGPT; the Codex login does not carry over. Held in the plan until he has signed in.**
- [ ] **W49.corpus-legacy-retire — retire the apps' legacy archive paths once the archive is adopted [M · Tier-2]** (lane: suite) (uses: build,vm) — Filed by W49.corpus-adoption-tool, 2026-11-27 (owner call 31: put the legacy conventions in the adoption tool, then retire them from the apps). Wait until the owner has adopted the real archive. Then remove the Reader's Red Means Box, Purple Means Folder prompt and root preset, the named `Archival Photos` / `Archival Photos JPEGS` lookups in Reader and Notes, and Processor's Tools ▸ Read Box and Folder Labels. Keep the general paths named in the [audit](old/W49.corpus-specific-audit-20261121.md): folder maps, trusted OCR reuse, capture-time label reading and explicit original links. Update `SPEC/tag-format.md` and `SPEC/containers.md` in the same change.
- [ ] **`W49.proc-glyphless-font-measure` — measure a glyphless fixed-pitch text layer against the current one in PDFKit [S]** (lane: processor) (uses: build) (blocked-on: W50.v2-release) — Owner, 2026-11-19 walkthrough of 21:58 (call 23), from Vision OCR's FEATURES.md 'A glyphless font and a second knob for the text layer' (costed 2026-08-16): build one fixture both ways and score extraction in PDFKit (Preview, Quick Look, Spotlight) with the engine's width and weld scores; only if it wins, ask the owner about the full package (embedded CID font, width by horizontal scale, no vertical squash, the invariant-3 campaign).
- [ ] **`W49.proc-read-flag-newspaper-app` — the read-poorly flag on newspaper pages read in regions [S]** (lane: processor) (blocked-on: W46.p20-newspaper-scope) (uses: build,machine) (blocked-on: W46.p18-newspaper-flag-counts, W46.nice-to-have, W46.newspaper-photo-truth) — **Deferred to next release / post-1.0 (owner, 2026-12-02 Neon review; decoupled from `W50.rc-reverify`; earlier 2026-11-24 `W49.proc-pipeline-prune-ok`):** wait until photographed newspapers (`W46.newspaper-photo-truth`) are calibrated too. W49.proc-read-flag-newspaper's app half (`ArchiveProcessor/segbench-results/post-read-flag-newspaper.md`). For a page read in regions, Vision reads each image the plan hands the reader (regions, then outside crops), their texts are joined in that order and compared with the reading by `ReadQualityDisagreement.similarity`; flag at 0.45 or more, one cut for every reader but Vision (pooled over 27 region readers on the 15 L9 scans; a system left out of the fit held 6% at the lower fitted cut). The run summary says "15 scanned newspaper pages, 14 from one collection". First check the cut on the app's own masked crops: dump the 15 L9 plans (`layout_partition_plans.sh`), read their images with Vision and score the cached PaddleOCR-VL partition reads (`layout-partition-score/reads/partition`) as `post_read_flag_newspaper.py` does; if the good ones go over 5% there, report it rather than ship. Measure the time Vision adds a page. Pass 18: give scan-only evidence (14 of 15 from one collection), distinguish photographed pages whose false-alarm rate is unknown, and use the eligible-region baseline from W46.p18-newspaper-flag-counts. Pass 20. Use verified pages from the first four in sample order as a failure check. Report how many were kept and give scan evidence separately.
- [ ] **`W49.proc-read-flag-newspaper-whole-app` — the read-poorly flag on newspaper scans read whole, against Vision on 3 x 3 tiles [S]** (lane: processor) (blocked-on: W46.p20-newspaper-scope) (uses: build,machine) (blocked-on: W46.p18-newspaper-flag-counts, W46.nice-to-have, W46.newspaper-photo-truth) — **Deferred to next release / post-1.0 (owner, 2026-12-02 Neon review; decoupled from `W50.rc-reverify`; earlier 2026-11-24 `W49.proc-pipeline-prune-ok`):** wait until photographed newspapers (`W46.newspaper-photo-truth`) are calibrated too. W49.proc-read-flag-newspaper-whole's app half (`ArchiveProcessor/segbench-results/post-read-flag-newspaper-whole.md`). For a newspaper page read whole (Qwen3.6 27B always; any reader when the layout model is missing, the detector fails or the kind is uncertain), cut the image into 3 x 3 equal tiles, read each with Vision, join the lines and compare with the reading by NewsBench's bag-of-words F1 (risk 1 - F1); flag at 0.20 or more, one cut for every reader, in place of the reader's whole-page cut on those pages (pooled over 12 whole-page readers on the 15 L9 scans: 0/53 good flagged, 104/109 answered poor caught; refitting by page and by system tests the fitting procedure, with the 0.20 cutoff selected on these scans). Port the bag-of-words F1 into Swift with a parity test against `ocr_scorers.newsbench`. First check the cut on the image the app hands Vision (it may be downscaled from the frozen original); if good readings go over 5% there, report it rather than ship. Measure the time it adds a page (about 2 s on the bench). The run summary says "15 scanned newspaper pages, 14 from one collection". Pass 18: check the designated Qwen3.6 27B reader explicitly against the tile partner, first using any existing matched reads with the endpoint and image preparation identified. Report the per-reader false alarms and misses, the number of scorable pages and any route mismatch. If matched deployed-route evidence is unavailable, say so and report the unresolved check before claiming calibration for that reader. Gemini’s three pages and the 27B’s separate FarmShare truth score cannot establish it. Distinguish photographed newspapers, whose rate is unknown. This condition authorizes no new uploads or paid calls. Pass 20. Use verified pages from the first four in sample order as a failure check. Report how many were kept and give scan evidence separately.
- [ ] **`W49.zotero-library-sweep` — the Zotero library re-OCR sweep, moved from Vision OCR [M]** (lane: processor) (uses: light,machine) (blocked-on: W50.v2-release) — Owner, 2026-11-20 walkthrough of 06:07 (call 24; moved to 2.0, 2026-11-28): move it here from Vision OCR's TODO.md §2 "The Zotero library sweep" (step 1 surveyed 15,901 attachments on 2026-08-13; superseded, re-run needed). Re-run the read-only survey with the Processor's own classifier, report which scans are worth re-OCRing and the space and time, and ask the owner before anything is written. The library is read-only to the survey.
- [ ] **W49.storage-spotlight — Decide and verify optional Spotlight publishing [M · Tier-2]** (lane: suite) (uses: build) (blocked-on: W49.storage-notes-zotero, W49.storage-spotlight-owner-ok, W50.v2-release) — Deferred to 2.0 (owner, 2026-11-27 walkthrough). Ask about publishing defaults and archive privacy before changing behavior. Verify any approved backfill, rebuild, cleanup and result opening. Cover all four Finder/Spotlight combinations if both are adopted. [Design](execution-plans/storage-simplify.md).
- [ ] **`W49.proc-run-queue` — a processing queue: add files while a run goes, processed one after another in the background [L]** (lane: processor) (uses: build) (blocked-on: W50.v2-release) (blocked-on: W49.proc-resume-standard-runs) — Owner, 2026-11-20 (call 27, the audit of earlier walkthroughs): behind nice-to-have (moved to 2.0, 2026-11-28) and after the resume item, from ArchiveProcessor/POTENTIAL_FEATURES.md "Queue system".
- [ ] **`W49.proc-table-csv` — export a form or table page as CSV [M]** (lane: processor) (uses: build) (blocked-on: W50.v2-release) — Owner, 2026-11-20 (call 28, the Backlog review sheet). From ArchiveProcessor/POTENTIAL_FEATURES.md "Table extraction". Depends on cell reading measured well enough to trust (W46.ocr-cells-l4-more).
- [ ] **`W49.proc-nearby-subjects` — measure whether neighbouring documents improve subject tags [S]** (lane: processor) (uses: light) (blocked-on: W50.v2-release) — Owner, 2026-11-20 (call 28, the Backlog review sheet). From ArchiveProcessor/POTENTIAL_FEATURES.md. The tagger sees up to three neighbours but uses them for dates only. A bench comparison first, through the gateway; build only if it helps without spreading one document's subjects onto its neighbours.
- [ ] **`W49.shortcuts-actions` — Apple Shortcuts actions for the three apps [M]** (lane: suite) (uses: build) (blocked-on: W50.v2-release) — Owner, 2026-11-20 (call 28, the Backlog review sheet). From ArchiveProcessor/POTENTIAL_FEATURES.md "Apple Shortcuts integration": App Intents such as process a folder (Processor), open or search (Reader), new note (Notes).
- [ ] **`W49.notes-block-ids` — stable block identities and "extracts made from this note" [M]** (lane: notes) (uses: build) (blocked-on: W50.v2-release) — Owner, 2026-11-20 (call 28, the Backlog review sheet). From ArchiveNotes/POTENTIAL_FEATURES.md "Per-block stable GUIDs + reverse back-index". Extracts stay snapshots (call 27).
- [ ] **`W49.reader-cloud-drives` — cloud-drive support: placeholders, conflict copies and Finder-tag survival [M]** (lane: reader) (uses: build) (blocked-on: W50.v2-release) — Owner, 2026-11-20 walkthrough of 08:05 (call 27): behind nice-to-have (moved to 2.0, 2026-11-24), from ArchiveReader/POTENTIAL_FEATURES.md. First measure whether Finder tags survive a round trip through iCloud Drive and Google Drive, then plan conflict-copy handling and a download policy for placeholders. Until it ships, W49.cloud-drive-first-launch-warning tells users to keep material on local disk.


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

- [ ] **`W40.h3` — release candidate — OWNER (Tier-3)** (lane: suite) (uses: build) (blocked-on: W40.h2, W49.proc-pdfium-notices, W50.rc-release-kit). Detail: `execution-plans/verification-phase/01-daemon-plan.md`, `00-owner-plan.md` §Decisions, and `execution-plans/v1-release-readiness.md` (Apple Developer Program notarized `1.0.0-beta.1` DMG + signed Android Release APK + TestFlight iOS companion; owner dogfooding from `/Applications`, including Mac re-checks from closed `W40.g-sessions` and iPhone Part B `W40.i4`).
- [ ] **`W40.h4` — owner acceptance pass with the ledgers & Closed Beta → Public 1.0.0 — OWNER** (lane: suite) (uses: light) (blocked-on: W40.h3, W40.i4). Detail: `execution-plans/verification-phase/01-daemon-plan.md`, `00-owner-plan.md` §Decisions, and `execution-plans/v1-release-readiness.md` (owner acceptance with reconciled ledgers, iPhone Part B on TestFlight, 3–5 historian Closed Beta `1.0.0-beta.1` → `1.0.0-rc.N`, zero open S1/S2, then Public `1.0.0`).
- [ ] **`W40.token-fix` — the token pass's fix session: read the report, fix what it found, re-arm [M · Tier-2 · standing]** (lane: ops) (uses: light) (blocked-on: W40.token-fix-due) — Standing item, never ticked (W40.token-pass, owner 2026-10-28). The weekly pass (`ops/agent/token-audit.py`, run by the upkeep hook) ticks `W40.token-fix-due` in the plan's `## RECURRING` section when an always-loaded file is over its budget or a session figure is 10% or more worse than the last pass; that makes this item runnable. The session reads `$AGENT_STATE/token-audit/latest.md` and fixes what it can in one session: a guide trimmed by hand, with every rule listed before and after and an adversarial reviewer checking that list (a rule may move but never disappear); prompt steps the engine overrides removed; a noisy script given a summary on stdout and its full output in a log; a hook that dumps a large file narrowed. Anything larger than one session is filed as its own item. It re-measures (`token-audit.py sizes` for the files; the next pass measures the sessions) and records the before and after figures in a dated `W40.token-fix-YYYYMMDD` entry appended to `SUITE_TODO_DONE.md`, in the same commit as the fix; the commit subject names `W40.token-fix` standing alone, e.g. `W40.token-fix (2026-11-05)`, because the engine counts progress only by the bare tag. Then, after the push, `ops/autonomous/plan-edit.sh "/Users/cp1/Claude/Archive Suite/.maintenance/AUTONOMOUS_PLAN.md" rearm W40.token-fix-due '<sha>: <result>'`, which makes this item wait again (the next pass reports a gate left ticked). ⛔ Never `complete` it (plan-edit.py refuses) and never move this entry: the plan and this file both keep it open, which is what keeps check-tracker-sync.sh and check-todo-stubs.sh passing.

### Android Live Capture walkthrough follow-ups (2026-11-30)





## Archive Suite 1.0 release readiness — W50.rc (owner, 2026-11-28)

Owner decisions locked 2026-11-28 (plan: `execution-plans/v1-release-readiness.md`): (1) enroll in the Apple Developer Program for Developer ID signing + Apple notarization of the macOS DMG and TestFlight distribution of the iPhone companion; (2) ship both phone companions (signed Android Release APK + iPhone TestFlight) in the first release; (3) run a 3–5 historian Closed Beta (`1.0.0-beta.1` → `1.0.0-rc.N`) after owner dogfooding before Public `1.0.0`; (4) start the public version line at **`1.0.0`** (with a clean, non-destructive plan for the withdrawn historical `suite-v1.0.0`–`suite-v1.2.0` tags). Independent prep items (`W50.rc-known-issues-audit` through `W50.rc-onboarding-sample`) can run now; convergence items (`W50.rc-docs-sync`, `W50.rc-clean-vm-smoke`, `W50.rc-reverify`, `W50.rc-release-kit`) wait on the finite 1.0/Dec-1/1.1 code items.

### Deep-dive audit fixes (2026-12-02 — CLI/MCP, Migration Kit, Manual Review, Reader, Notes, ArchiveCore)

Confirmed source-verified defects from the 2026-12-02 deep-dive audits (lean 2-step verify+fix: write a failing regression test on unpatched code and fix in the same session):

- [ ] **`W49.notes-editor-typing-attrs` — Fix `.noteVerbatimMarkdown` and `.noteHTMLScript`/`.superscript` leaks in Notes styled editor [S · Tier-2]** (lane: notes) (uses: build) — **S2 formatting-loss / caret-trap fix (2026-12-02 audit):** `EditorTextView+ListKeyboard.swift:28-53` only resets `.noteVerbatimMarkdown` when `sel.location > 0` at the end of a verbatim block, so pressing Return at offset 0 above a leading GFM table/footnote definition leaks `.noteVerbatimMarkdown = true` onto typed prose and silently drops bold/italic/strikethrough/highlight/link formatting on save (`MarkdownBridge.swift:1117`). `EditorTextView.swift:581-613` also omits `.noteHTMLScript`/`.superscript` cleanup in `typingAttributes`, trapping the caret in `<sup>`/`<sub>`. Handle offset-0 verbatim newlines, strip `.noteVerbatimMarkdown`/`.noteHTMLScript`/`.superscript` cleanly in `typingAttributes`, and add failing-first round-trip tests.
- [ ] **`W49.reader-segment-export-budget` — Enforce page/byte budgets and strip out-of-range note links in Reader `SegmentPDFExport` [S · Tier-2]** (lane: reader) (uses: build) — **S2 OOM & partial-book export fix (2026-12-02 audit):** (1) Enforce Manual Review's 1,000-page / 256 MB budget (`SegmentPDFExport+ManualReview.swift:76-88`) in Reader's list path (`SegmentPDFExport.swift:130-165`) using `fstat` before allocating `Data`; (2) fix `SegmentPDFExport+PageCopy.swift:101-102` (promoted from `W49.note-link-processing-cost`) so partial-book exports strip out-of-range synthesized `archivesuite-note-*` links with an export summary notice instead of failing with `Failure.missingLinkTarget`. Prove both with failing-first regression tests.
- [ ] **`W51.agent-scale-and-cancel` — Fix CLI/MCP adopted-mode corpus-scale collapse, 5s global lock starvation, MCP cancellation, and `DesktopSelection` canonicalization [M · Tier-2]** (lane: core) (uses: build) — **S1/S2 audit fix promoted to 1.0 RC (owner Option B, 2026-12-02: Agent Tools ship in 1.0 DMG):** (1) `ArchiveRead.swift:136-175, 436-490, 589-596`: persist `CatalogueReader.ReadMemory` (or validate only selected/changed companions on `archive_get`) instead of running `snapshot(remembering: nil)` + triple full-corpus walks on every adopted read; skip redundant `Wire.encode(text)` when `(ref, stamp, lookup)` is unchanged; wrap search/stats loops in `autoreleasepool`; add an adopted-mode `ScaleTests` case; (2) `Configuration.swift:171-187` + `ReadService.swift:86, 143-163`: replace the single 5s global `flock` with per-scope locks (plus a short config lock) and drop full-corpus `fenceOtherScopes` walks across unrelated scopes; (3) `MCPStdio.swift:176-202`: handle `notifications/cancelled` by cancelling the active request `Task` and guard `sentReply` against SDK-level error paths; (4) `DesktopSelection.swift:18-29`: canonicalize paths (trailing slash, NFC/NFD, case-insensitive APFS) before comparing against `grant.input.path`. Prove with failing-first regression and scale tests.
- [ ] **`W51.agent-dmg-audit-and-version` — Wire Agent Tools into `build-suite-dmg.sh --audit-only`, verify `.mcpb` cert chains, and align 1.0 versioning [S · Tier-2]** (lane: suite,core) (uses: build) — **Owner Option B (2026-12-02: bundle Agent Tools in 1.0 DMG):** (1) Update `release/build-suite-dmg.sh:130-145` so `--audit-only` builds and audits `Agent Tools` (`archivesuite` universal binary, hardened runtime, third-party notices) instead of exiting before `build-agent-tools.sh`; (2) update `release/build-agent-tools.sh:98-99` so `openssl smime -verify` verifies the certificate chain when `MCPB_SIGN_INTERMEDIATE` (or a CA bundle) is supplied instead of unconditionally passing `-noverify`; (3) align Agent Tools version strings from `1.1.0`/`1.1` to `1.0.0`/`1.0` in `release/agent-tools/manifest.json:5`, `packages/ArchiveSuiteCLI/Sources/archivesuite/MCPServer.swift:31`, and `README.md:36-40, 106` (consistently describing the DMG as holding all three apps plus `Agent Tools`). Prerequisite on the build host before running `build-agent-tools.sh` / `W50.rc-clean-vm-smoke`: `npm install -g @anthropic-ai/mcpb@2.1.2`.

- [ ] **`W50.rc-android-release` — signed Android Release APK build script and emulator E2E verification [S-M]** (lane: processor) (uses: build) (blocked-on: W50.rc-android-release-owner-ok) — Add `release/build-android-apk.sh` (signing credentials from env/Keychain, never committed; keystore backup docs; stamps `versionName`/`versionCode` for `1.0.0`) producing `/tmp/ArchiveCapture-<ver>.apk`, verify R8/ProGuard rules, and prove the signed Release APK passes `ArchiveProcessor/scripts/e2e-phone-mac.sh` on the emulator. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-docs-sync` — release documentation sweep removing Finder-tag drift and syncing 1.0 READMEs & Help [S-M]** (lane: docs,suite) (uses: light) (blocked-on: W49.migration-kit-verify, W49.proc-intel-compression, W49.proc-footnote-links-build, W49.proc-remove-segment-json, W49.visionocrkit-drop-legacy-source, W49.proc-metadata-unified-apply, W46.model-sweep-owner-gemini, W40.reader-prose-more, W49.reader-fuzzy-search, W49.notes-editor-constructs, W49.proc-review-undo, W49.proc-resume-later-steps, W49.visionocrkit-swift6-cleanup, W50.rc-arch-and-notices, W50.rc-android-release, W50.rc-ios-release-prep, W50.rc-update-check, W50.rc-onboarding-sample, W51.agent-dmg-audit-and-version) — Sweep root `README.md`, per-app READMEs (Mac + Android + iOS), and in-app Help/first-launch text to remove obsolete Finder-tag writing/mirroring claims (`W49.storage-finder-drop-mirror`), reflect current 7-tab Settings with search, local models, Gemini 3.8 Flash benchmark figures, Apple Silicon/macOS 14+ requirements, notarized DMG (all three apps + `Agent Tools`) + Android APK + iPhone TestFlight install, honest known limits, and link to `docs/QUICK_START.md`. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-clean-vm-smoke` — clean-machine Release DMG installation and cross-app handoff smoke test in Tart VM [M · Tier-2]** (lane: suite) (uses: build,vm) (blocked-on: W49.migration-kit-verify, W49.proc-intel-compression, W49.proc-footnote-links-build, W49.proc-remove-segment-json, W49.visionocrkit-drop-legacy-source, W49.proc-metadata-unified-apply, W40.reader-prose-more, W49.reader-fuzzy-search, W49.notes-editor-constructs, W49.proc-review-undo, W49.proc-resume-later-steps, W49.visionocrkit-swift6-cleanup, W50.rc-known-issues-audit, W50.rc-arch-and-notices, W50.rc-update-check, W50.rc-local-seg-gate, W50.rc-onboarding-sample, W51.agent-scale-and-cancel, W51.agent-dmg-audit-and-version) — Build `/tmp/ArchiveSuite-1.0.0-beta.1.dmg` (Release; requires `npm install -g @anthropic-ai/mcpb@2.1.2` on build host for `Agent Tools`), mount and drag all three `.app`s into `/Applications` inside a clean Tart VM (no Xcode, no Homebrew, no local signing cert, no pre-seeded caches/symlinks), and verify: sandboxed Release launch with zero `.ips` crashes; bundled `jbig2`/`qpdf`/PDFium + fresh `visionocrkit-models-1` download on sample scans; `Agent Tools` (`archivesuite` CLI smoke, `ArchiveSuite.mcpb` presence/signature, and `archive-suite` Skill); real Launch Services handoffs from `/Applications` (Reader ↔ Processor Improve OCR, Reader `archivereader://` → Notes → Reader, `archivenotes://`); and Diagnostics / Export Logs / Check for Updates in Release sandbox. Evidence: `verification/evidence/core/W50.rc-clean-vm-smoke.md`. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-reverify` — post-1.1 release-candidate full re-verification and feature-ledger reconciliation [M-L · Tier-2]** (lane: suite) (uses: build,vm) (blocked-on: W46.model-sweep-owner-gemini, W50.rc-clean-vm-smoke, W50.rc-android-release, W50.rc-ios-release-prep, W49.reader-catalogue-undo-guard, W49.manual-review-processor-record-fix, W49.migration-kit-safety-and-scale, W49.notes-preview-s055, W49.notes-editor-typing-attrs, W49.reader-catalogue-edit-patch, W49.reader-segment-export-budget, W51.agent-scale-and-cancel, W51.agent-dmg-audit-and-version) — Independent post-1.1 successor to `W40.h2` at RC HEAD (owner 2026-12-02: newspaper-warning items decoupled to next release; `W46.model-sweep-owner-gemini`, 1.0 `Agent Tools` DMG fixes, and the 7 deep-dive S1/S2 audit fixes included; pair two different model families for pre-RC review sign-off per Decision 3): re-run all journeys (`d1`–`d11`, Android Release APK E2E, iOS simulator E2E), full VM UI suites, layout/visual/accessibility sweeps (`e9`–`e13`), TSan/ASan (`e1`), and crash/leak harvest (`e2`); reconcile all four ledgers (`verification/{reader,notes,processor,capture}.md`), re-verifying the 7 stale `broken` rows (`R-12`, `R-13`, `R-16`, `P-17`, `P-23`, `P-39`, `P-48`), clearing `fixed-pending-recheck`, and auditing remaining `unproven` rows before `W40.h4`. Evidence: `verification/evidence/core/W50.rc-reverify.md`. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-release-kit` — 1.0 release checklist, checksums script, draft release notes, beta invite, and tag plan [S]** (lane: suite,docs) (uses: light) (blocked-on: W50.rc-docs-sync, W50.rc-reverify) — Deliver `release/RELEASE_CHECKLIST.md` (Developer ID notarization, `Agent Tools` `.mcpb` PEM signing procedure — local self-signed for beta vs Developer ID PEM export / CA cert verification for public 1.0 — signed Android APK, TestFlight iOS upload, GitHub Release, post-release `W42.int-s7-standalone`), `release/make-checksums.sh`, draft release notes for `1.0.0-beta.1` and Public `1.0.0`, 1-page Closed Beta tester guide, and non-destructive git tag plan addressing historical withdrawn `suite-v1.0.0`–`suite-v1.2.0` tags cleanly. Plan: `execution-plans/v1-release-readiness.md`.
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
`execution-plans/reader-owner-notes-2026-11-10.md` (delete when the last item here ships). In short: every small change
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

One UI-free Swift executable (`archivesuite`) built directly on `packages/ArchiveCore` and an extracted `packages/ArchiveNotesCore`, exposing both a fast CLI + `SKILL.md` for host-shell agents (Claude Code, Codex, Antigravity, Cursor) and a lean `stdio` MCP server mode (`archivesuite mcp`) packaged as a one-click `.mcpb` bundle for desktop chat/VM-sandboxed apps (Claude Desktop Chat & Cowork). Read-only by default; writes require explicit opt-in (`--allow-writes`) and route strictly through Archive Suite's audited writers (`CatalogueWriter`, `ImproveOCRManifest`, `NoteStore`). Never alters archival PDF bytes or spends API money silently.


## December 1 benchmark preparation


## Manual work on existing archive collections (owner, 2026-11-30)


## Additional 1.1 release work (owner, 2026-11-30)

- [ ] **W49.proc-note-links-whole-books — Benchmark footnote and endnote links on complete historical books [M]** (lane: segbench) (uses: build,machine) (blocked-on: W49.proc-footnote-links-build) — Owner, 2026-11-30; **updated 2026-12-02 (Neon technical audit):** run FIRST before any recovery or ML work. Test complete historical scans spanning same-page footnotes, backmatter endnotes, 2-column/2-up layouts, varying print/scan quality, and no-note controls (also score the shipped `W49.note-link-train-seed` pages as a diagnostic check while keeping holdouts sealed). Freeze independently checked marker boxes and exact destinations before viewing results. Measure marker recall, correct-link coverage, wrong links, missed links, **and wall-clock/RAM cost per page** by book and layout. Keep source scans and detailed labels local; no paid calls; reserve separate development, validation, and final holdout titles in `.maintenance/zotero-printed-note-holdouts.json`.

- [ ] **W49.note-link-bottlenecks — Find which stage costs the most correct note links [M]** (lane: segbench) (uses: build) (effort: high) (blocked-on: W49.proc-note-links-whole-books) — **Updated 2026-12-02 (Neon technical audit):** on development books, decompose missed links across each deterministic rule vs. perceptual failure: `isSingleColumn` abort on 2-column/2-up layouts, `<4`-char and `!isNumber` prefix filters, `labels.count >= 2` ruled-page check, `y >= 0.55` footnote height cap, bare `1 Text`/raised endnote anchor rejection (`allowRaised: false`), strict zero-gap `Chapter 1..N` lock, 50% chapter-match gate, and missed Vision `.fast` superscript glyphs. Replay with ground-truth boxes/labels/scopes substituted one stage at a time to rank concrete fixes for `W49.note-link-processing-cost` and recovery. Owner, 2026-12-01 walkthrough: open to either agent.

- [ ] **W49.note-link-processing-cost — Redesign note-linking data flow to reuse OCR/Vision/layout and add page-kind gate [M · Tier-2]** (lane: processor,reader) (uses: build,machine) (effort: high) (blocked-on: W49.proc-note-links-whole-books, W49.note-link-bottlenecks) — **Promoted BEFORE recovery (2026-12-02 Neon technical audit):** fix the core architecture once rather than optimizing a dead-end standalone double-Vision pass. (1) Gate note-linking by `pageKind` (skip `.handwritten`, `.photograph`, `.container`) and add a Settings toggle; (2) eliminate redundant 300-DPI re-rasterization and standalone `.accurate` Vision by reusing `PageVisionCache`, `TextLayer.visionLines`, primary OCR `result.text`, and `PP-DocLayoutV3` layout boxes when present; (3) replace full-page `.fast` Vision with targeted trailing-edge superscript crops / connected-component detection. (Partial-book Segment Export stripping of out-of-range `archivesuite-note-*` links was promoted into `W49.reader-segment-export-budget` in `TIER RC`.) Time rendering, Vision, matching, PDF write, and peak memory before/after on note-free, mixed, and dense development books. Owner, 2026-12-01 walkthrough: open to either agent.

- [ ] **W49.proc-footnote-links-recovery — Improve same-page footnote link coverage [M · Tier-2]** (lane: processor,reader) (uses: build,vm) (blocked-on: W49.proc-note-links-whole-books, W49.note-link-bottlenecks, W49.note-link-processing-cost) — **Updated 2026-12-02 (Neon technical audit):** built on `W49.note-link-processing-cost`'s reused-evidence pipeline and driven by `W49.note-link-bottlenecks`'s measured failure buckets. Fix multi-column / 2-up layout handling (column-local via `PP-DocLayoutV3` or gutter split instead of `isSingleColumn` abort), short-word `<4` and post-number (`1914⁶`) superscript filters, single-footnote ruled pages (`labels.count >= 2`), tall footnotes above `y = 0.55`, title stars/daggers, and unnumbered continued footnotes. Also consider Reader click/hover note-crop preview ergonomics and `PageLink.title` on image+text PDFs. Ship only when held-out correct-link coverage improves without observed wrong links, preserving PDF/A-2b and raw source streams.

- [ ] **W49.proc-endnote-links-recovery — Improve chapter and backmatter endnote link coverage [M · Tier-2]** (lane: processor) (uses: build,vm) (blocked-on: W49.proc-note-links-whole-books, W49.note-link-bottlenecks, W49.note-link-processing-cost) — **Updated 2026-12-02 (Neon technical audit):** built on `W49.note-link-processing-cost`'s reused-evidence pipeline. Fix bare `1 Text` and raised-numeral endnote anchors, 2-column backmatter Notes pages, flexible Notes section headings/positions (not literal `"notes"` in second half only), Intro/Appendix/title-only/page-range/article-wide note scopes (dropping the all-or-nothing `Chapter 1..20` lock), and the contradictory 50% chapter-match gate; evaluate cheap deterministic/outline/folio alignment or a single text-only alignment pass behind a deterministic verifier. Verify exact destinations, facing-page scans, chapter restarts, PDF/A-2b, and raw streams on held-out books with zero observed wrong links.

- [ ] **W49.proc-s074-notice-live — Tell Live Capture and manual review users about unread scan pages AND fix Live Capture's 4×-Vision pre-merge linking bug [S · Tier-2]** (lane: processor) (uses: build) — Residual of `W49.proc-s074-unseen-opener` **plus live bug found 2026-12-02 (Neon audit):** (1) in `LiveCaptureProcessor.swift:2036`, per-page `generateOutput` omits `linkPrintedNotes: false` even when `doMerge && pages.count > 1`, running 4 Vision passes/page and baking premature same-page links before merged backmatter exists — pass `linkPrintedNotes: !(doMerge && pages.count > 1)` matching `OCRProcessor+OCR.swift:515`, with a regression test; (2) carry returned `unreadScanPages` into Live Capture's per-segment notes/finish summary (beside `imageOnlyFilingNote`) and `ProcessorManualReviewFiling`'s merge result, checking that the notice appears for an incomplete read and not a complete one. `Capture/` is Tier-2: adversarial review and phone↔Mac E2E.

- [ ] **W49.note-link-final-check — Independently score the finished footnote/endnote PDFs on untouched books [M · Tier-2]** (lane: segbench,reader) (uses: build,vm) (effort: high) (blocked-on: W49.proc-footnote-links-recovery, W49.proc-endnote-links-recovery, W49.note-link-processing-cost) — **Updated 2026-12-02 (Neon technical audit):** decoupled from the speculative Colab ML items (`W49.note-link-train-next`) so 1.1 footnote/endnote linking can be independently evaluated and closed on the clean deterministic/reuse pipeline. Freeze baseline and candidate before opening reserved final titles in `.maintenance/zotero-printed-note-holdouts.json`. Through the normal Processor entry point, score reopened PDFs against independent source glyphs and exact destinations (wrong nearby notes, wrong chapters, skipped notes, duplicates, non-note clicks). Verify PDF/A-2b, raw image/text streams, annotations, reruns, and Reader partial-book Segment Export stripping out-of-range `archivesuite-note-*` links. Publish aggregate results and a measurement card; report any genuine perceptual residual error to inform `W49.note-link-ml-needed-ok`. Owner, 2026-12-01 walkthrough: open to either agent; record which agent built earlier steps and note if final check is not by a different provider.

- [ ] **W49.proc-bibliography-citation-links — Link parenthetical author–date citations to bibliography entries (independent text-layer track) [M · Tier-2]** (lane: processor,reader) (uses: build,vm) (blocked-on: W49.note-link-processing-cost) — Owner, 2026-11-30; **decoupled 2026-12-02 (Neon technical audit):** author–date citations `(Tversky and Kahneman 1981, pp. 453–458)` are full-size body text, not 6pt superscripts, so build directly on primary OCR `result.text` + aligned `TextLayer.visionLines` boxes (zero extra Vision passes, zero image-detector ML). Support year suffixes, page locators, grouped/wrapped citations, corporate authors, and exact abstention on ordinary parentheses/sample sizes. Fix `ReaderPDFView.consumeLinkEvent` so dragging across multi-word citation links still selects text. Verify on `.maintenance/zotero-citation-holdouts.json` + scratch cases, preserving PDF/A-2b, raw streams, and existing annotations.

- [ ] **W49.note-link-train-expand — Expand training labels ONLY if post-recovery evaluation proves an ML-solvable perceptual bottleneck [M]** (lane: segbench) (uses: light) (effort: high) (blocked-on: W49.note-link-train-seed, W49.note-link-final-check, W49.note-link-ml-needed-ok) — **Gated 2026-12-02 (Neon technical audit):** runs only if `W49.note-link-final-check` proves a large perceptual residual error that deterministic/layout/crop reuse cannot solve and the owner approves `W49.note-link-ml-needed-ok`. If opened: render crops at **300 DPI** (matching Processor, not 180 DPI), expand validation splits well beyond N = 2 titles before tuning curves, grow toward 100→200 verified positives + hard negatives across ~20 nonreserved works, and enforce all holdout exclusions. Owner, 2026-12-01 walkthrough: open to either agent.

- [ ] **W49.note-link-tuning-pilot — Assess targeted local model fine-tuning ONLY if ML gate opens [M]** (lane: segbench) (uses: light) (effort: high) (cluster: colab) (blocked-on: W49.note-link-final-check, W49.note-link-ml-needed-ok, W49.note-link-train-expand) — **Gated 2026-12-02 (Neon technical audit):** runs only after `W49.note-link-ml-needed-ok` and `W49.note-link-train-expand` with an expanded validation split (>2 titles) and 300-DPI inputs. Pilot at most one demonstrated perceptual bottleneck on private Colab, compare 100 vs. 200 training examples against the shipped reuse/crop baseline, measure on-Mac RAM/latency/deployment cost, and keep pilot-test and final-test titles sealed. Owner, 2026-12-01 walkthrough: open to either agent.

- [ ] **W49.note-link-train-next — Add a 200→400 labeling round if tuning pilot is still improving [M]** (lane: segbench) (uses: light) (effort: high) (cluster: colab) (blocked-on: W49.note-link-ml-needed-ok, W49.note-link-tuning-pilot) — **Gated 2026-12-02 (Neon technical audit):** runs only if `W49.note-link-tuning-pilot` shows material, low-wrong-link validation improvement on an adequate validation split. Owner, 2026-12-01 walkthrough: open to either agent.

## Nice-to-have (1.1 release) & 2.0 release — W46 / W50 (owner, 2026-10-22; split 2026-11-24)

**2026-11-04:** the owner retired the twelve items that were here (not run; §"⛔ DECLINED") and promoted four into §"Document processing review — W46".
**2026-11-24:** separated into three gates: **`W46.gateway-budget-reset`** (1.0 items waiting only for the Dec 1 Stanford gateway budget reset), **`W46.nice-to-have`** (1.1 release), and **`W50.v2-release`** (2.0 release: major new platforms/features and heavy R&D / new truth campaigns).

**2026-12-01 (owner):** The four remaining GPT OCR and app-workflow benchmarks wait for the 2.0 release gate. The December 1 Stanford gateway budget-reset gate was approved.

- [ ] **`W49.manual-review-ui-responsiveness` — Add Cancel button for in-flight Manual Review Vision/export and move per-keystroke `ManualReviewStore.save` off `@MainActor` [S]** (lane: core) (uses: build) — **S2 UX responsiveness fix (2026-12-02 audit):** `ManualReviewEditor.swift:519, 549-580` discards the active `Task` handle and disables Close/Cancel while `busy` (preventing cancellation of long 1,500-photo Vision/export batches), and every keystroke synchronously runs `flock` + full draft JSON decode/encode + double `fsync` on `@MainActor` (`ManualReviewStore.swift:51-119`). Store the active `Task` handle with a working Cancel button and debounce/offload draft persistence while preserving revision ordering.
- [ ] **`W49.suite-audit-hygiene` — Clean up Finder-tag copy/code residue and minor Reader/Notes/Migration hardening items from 2026-12-02 audit [S]** (lane: suite) (uses: build) — **S3 polish bundle (2026-12-02 audit):** (1) `CloudDriveWarning.swift:9`: update `"or lose Finder tags"` warning shown by all three apps; (2) `NotesModel+TagRename.swift:24, 78, 144` & `NotesModel+ItemsAndBody.swift:208, 215`: remove dead `mirrored`/`SubjectRenameOutcome.unmirrored` Finder-tag residue; (3) `ArchiveNotesCommands.swift:368, 595-603`: disable `Advanced Search…` and `Tags` menus when `No Library Open`; (4) `NavigationModel+EditsLinksAndOpen.swift:388-390`: cap/confirm `openInDefaultApp()` on large selections; (5) `NavigationModel+ImproveOCR.swift:199-207`: move periodic 20s Improve OCR receipt scanning & path normalization off `@MainActor`; (6) `MappingProposer.swift:36-51` + `MigrationDisclosure.swift:55-83, 195-236`: enforce cumulative spend cap, support case-insensitive `--redact`, and reject prompt-forbidden rule types in `bindProposal`.

- [ ] **W46.gpt-subscription-ocr-full — Complete GPT subscription OCR on the full public set [M]** (lane: segbench) (uses: light) (agent: codex) (blocked-on: W46.gpt-subscription-ocr, W50.v2-release) — Owner, 2026-11-30: extend the completed GPT-6.2 Sol low-effort subscription comparison to all 895 public pages. Reuse the 150 matching public replies and the 96-page owner-panel results. Collect the remaining 745 frozen public images with the same prompt, model and effort. Keep the 150-page sample report reproducible. Resume by verified request identity in bounded batches and observe subscription limits and resets, using only signed-in Codex with no paid credits, keys or gateway fallback. Report coverage, strict and answered text similarity, paired differences by stratum against saved matched Gemini 3.7 Flash and comparable routes, and wall time. Publish aggregates and a measurement card in ArchiveOCRBench. Keep source material, raw replies and references private.

- [ ] **W46.gpt-6-luna-subscription-ocr — Benchmark GPT-6 Luna OCR on both full sets [M]** (lane: segbench) (uses: light) (agent: codex) (blocked-on: W46.gpt-subscription-ocr, W50.v2-release) — Owner, 2026-11-30: run exact `gpt-6-luna` at low effort through signed-in Codex on all 895 frozen public OCR pages and all 96 scored owner pages. Use the same image bytes, prompts, references and scoring as GPT-6.2 Sol. Verify model identity and supported image input before collection and keep the reply cache keyed by model, effort, image and prompt. Resume in bounded batches, stop at subscription limits and wait for the reset. Use included usage only. Compare coverage, strict and answered text similarity, per-stratum paired differences and time with GPT-6.2 Sol on matching pages and with the existing Gemini baseline. Label any interim subset while the full Sol arm is collecting. Publish aggregates and the measurement card in ArchiveOCRBench. Keep scans, reference texts and raw replies private.

- [ ] **W46.gpt-app-benchmark-gaps — Benchmark GPT on remaining app workflows [M–L]** (lane: segbench) (uses: light,paid) (blocked-on: W50.v2-release) — Owner, 2026-11-30: inventory app workflows that use or can use a GPT model, and map each to measured model, route, app prompt, input and truth set. Start with document boundaries and box/folder photo recognition and label fields, then check deployed rotation, dates, names, entity and item metadata, tagging and other eligible stages. Reuse equivalent evidence and cite older GPT-6.1 Sol segmentation and GPT-5.6 Luna container-label results as baselines. Benchmark gaps for the current GPT model where an approved route serves it, using matched frozen inputs and independent existing truth. Where the current model is unavailable, document that gap and measure an available GPT arm only where the workflow still lacks comparable GPT evidence. Follow the project route and budget rules, complete offline coverage and pricing first, and use approved inputs only. Exclude OCR, which has its own item. Report accuracy, missing or invented outputs, time, charges or subscription usage, and remaining gaps per stage. Update the relevant benchmark tables with aggregate results and measurement cards.

- [ ] **W46.gpt-6-luna-app-workflows — Benchmark GPT-6 Luna across app workflows [M–L]** (lane: segbench) (uses: light,paid) (blocked-on: W50.v2-release) — Owner, 2026-11-30: add an exact GPT-6 Luna arm to every eligible non-OCR workflow in the GPT app benchmark inventory. Reuse that inventory or build it from the live app routes if still pending. Include document boundaries, box/folder recognition and label fields, rotation, dating, names, entities, item metadata, tagging and any other eligible stage the inventory finds. Match GPT-6.2 Sol and the current app baselines on the same frozen inputs, prompts and independent truth where available. Use low effort where supported and record exact route, model and settings. Keep collection resumable by request identity. Follow existing route and budget rules. Check route availability and input modalities per workflow, and record any uncovered arm with its specific blocker. Report task-level accuracy, missing or invented values, latency, failures and charges or subscription usage. Publish comparable aggregates and measurement cards. The full OCR arm is `W46.gpt-6-luna-subscription-ocr`.

- [ ] **`W46.owner-set-grow` — grow the owner's reading set by about 200 random English pages [M]** (lane: segbench) (uses: light,paid) — Owner review of the pipeline doc, 2026-11-17: the 96 resolve about 3 NES; 730-2,303 pages are needed for 1 point. Draw at random under the JPEG-originals rules, draft truth with a reader not under test (through the gateway), owner rules disputed words on a sheet; prepare the sheet and size the owner's time before asking. The $7 rule applies. (blocked-on: W46.owner-set-grow-owner-ok, W50.v2-release)
- [ ] **`W46.newspaper-photo-truth` — a small truth set of photographed newspapers [M]** (lane: segbench) (blocked-on: W46.p20-newspaper-scope) (uses: light) (blocked-on: W46.newspaper-photo-truth-prep) (blocked-on: W46.gateway-budget-reset) (blocked-on: W46.newspaper-photo-truth-owner-ok) — **Held for next release / post-1.0 (owner, 2026-12-02 Neon review; decoupled from `W50.rc-reverify`).** Owner review of the pipeline doc, 2026-11-17: no photographed newspaper with truth exists (L9 is 15 scans). (needs: owner) Owner, 2026-12-01: Review the first four pages in sample order, about 30 minutes (`~/Library/Caches/ArchiveSuiteRehearsal/newspaper-photo-truth/extended/sheet/index.html`, rebuilt 2026-12-02 with zoom). Await the private answer export before folding the reviewed pages. Pass 20. Use the scoped fold before publishing results from the existing private answer sheet.
- [ ] **`W47.item-fields-inference` — the owner's inference level for item fields and names, measured before it is a setting [M]** (lane: processor) (uses: build) (blocked-on: W50.v2-release) — The owner's sheet notes ask for inference as a user-set level: a name from a first name or initials, a paper from its initials. The shipped item-field prompt says "Do not guess from general knowledge" and is the only one measured (W47.item-fields-build), so a level that loosens it is a new prompt: measure it on the item-field truth set (both OCR sets where the field applies) and fill by the same rule before it becomes a setting; inferred values are marked inferred, as the entity feature's are. detail: `ArchiveProcessor/segbench-results/item-fields-score.md` §"The fold".
- [ ] **`W46.ocr-input-colour-dropout-more` — colour dropout: an owner-checked truth, a stamp cue that tells stamps from coloured print, and dropout for Vision's lines only [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) — Filed by W46.ocr-input-colour-dropout (2026-11-11, `ArchiveProcessor/segbench-results/ocr-colour-dropout.md`): on draft truth, dropout ties for Vision on the 40 stamp-class pages (+0.7) and loses for Gemini (-7.2); a probable Vision gain only on the 16 with a real coloured mark (+3.4, -0.1 to +8.4), which the colour cue cannot separate from coloured print (24 of its 40). Three things would settle it: the owner checks the gateway draft on the built sheet (`colour_dropout_sheet.py orient`, then `build`; rerun `ocr_colour_dropout.py images` first if the bench cache dropped the images; `fold` writes the truths the report prefers); a cue (or a Vision-only test) that keeps stamps and drops coloured print; and dropout used for Vision's line geometry only, the reader's text from raw (dropout's lines under the mark hold 7.9 words a line against raw's 5.0). Only if a route then wins on the stamps with no harm on the controls and the 96 does an R02 change go to the owner. Gateway spend so far $1.22 of the item's $2 cap. — **Measurement review pass 13 (2026-11-11, P13-4, `execution-plans/processing-review/measure-reviews/2026-11-11-2.md`):** the 60 pages' draft is Gemini 3.7 Flash itself (medium reasoning, both images), the scored Gemini arm's own model, so Gemini's arms are scored only on the owner-checked truth or on a drafter that is not the scored model; the ungated Gemini arm on the 96 was never read (the report's row copies raw) and is read before any row reports it; the Vision gain on the 16 is judged on the owner's sheet.
- [ ] **`W46.model-sweep-owner-gemini` — Gemini 3.8 Flash on the dating and held-out rotation sets, owner pages [S]** (lane: segbench) (uses: light,paid) (blocked-on: W46.model-sweep-owner-gemini-owner-ok) — **Required before 1.0 release (owner, 2026-12-02 Neon review; wired into `W50.rc-docs-sync` and `W50.rc-reverify`).** **Owner, 2026-12-02 walkthrough (07:36 report): run both comparisons on the owner's Google AI Ultra subscription (the owner's personal Google account, e.g. Colab under the Ultra plan per [colab-access](execution-plans/colab-access.md)), not OpenRouter. No API spend. An owner exception to "Plan routes wait for the gateway" for this item only; scope in [OWNER_AUTHORIZATIONS.md](OWNER_AUTHORIZATIONS.md#november-model-sweep-gemini-comparisons). Record the model revision that answered; if Gemini 3.8 Flash is not on the subscription, block and ask rather than change route.** — Filed by W46.model-sweep, 2026-12-01. The sweep's two remaining Gemini comparisons send owner pages: 179 dating image requests (`date-route-pipeline/targets.jsonl`) and 61 rotation escalations over the 119-page held-out set. The frozen requests, identities and ceilings ($1.50 dating, $1.00 rotation) are in `ArchiveProcessor/scripts/segbench/model_sweep_relay.py` (`c7e02b94`). Score dating with the cached 3.7 trace and route decisions, and rotation with the Vision/PP-LCNet cascade scorer. The shared sweep ledger stands at $2.879 of $7. Colab pack staged 2026-12-02 (ready for the owner's session): [notes](execution-plans/items/W46.model-sweep-owner-gemini.md).


- [ ] **`W46.eval-new-models` — evaluate new document-reading models as they appear [S per model · standing]** (lane: segbench) (uses: light) (blocked-on: W46.nice-to-have, W46.model-sweep, W46.eval-new-models-due) — Owner, 2026-11-06; **2026-12-02 (Neon review):** gated on `W46.eval-new-models-due` in `## RECURRING` (14-day cadence via `ops/agent/arch-review.py` in `upkeep.sh`, rearm via `arch-review.py eval-done` + `plan-edit.sh rearm W46.eval-new-models-due` after each pass) so it stops re-dispatching continuously between sweeps. After the initial sweep, add genuinely new or substantially revised candidates and check what it would take to run them. Use the sweep inventory and prior measurements to avoid duplicate runs. For each promoted route, run matching settings on the 96 owner pages and 895 public pages wherever both are authorized. Update the measurement card and ArchiveOCRBench.

**Filed by Phase 4 of the processing review (2026-11-06):** confirmations and extensions the rule notes asked for that change no route or default today; each names the note that raised it in `execution-plans/processing-review/13-stage-rules/`.

- [ ] **W46.seg-adapt-second-material — Test per-collection segmenter adaptation on a second material** (lane: segbench) (uses: light) (cluster: colab) (blocked-on: W50.v2-release) — 2.0. On a non-Lincoln pair, use about 200 reviewed training gaps, a separately judged second box including internal starts, and two training seeds. Compare with the best general model available, measure review time saved and lost starts, and implement or document personal adaptation if the benefit transfers. Use the existing private Colab handoff. Agent selects the box pair. Students 3–6 h, owner 0–30 min for unresolved boundary conventions.

- [ ] **W46.seg-free-colab — Make personal adaptation usable on free Colab if demonstrated** (lane: segbench) (uses: light) (blocked-on: W50.v2-release, W46.seg-adapt-second-material) — 2.0. Build a resumable public Lincoln notebook from preparation through training, held-out checks, Mac conversion and import. Have a tester complete it on an actual free-tier allocation. Record assigned GPU, peak memory, wall time, interruption recovery and hands-on time. Document supported configurations and offer the workflow only where proved. One tester 30–60 min hands-on, no new labels.

- [ ] **`W46.seg-enclosure-truth` — the cover-to-enclosure truth, classes A to D [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) — So enclosure handling is scored rather than inferred from two gaps (`10-gap-audit.md`, segmentation paragraph).

- [ ] **`W46.seg-mac-8gb` — the 2B beside the app on an 8 GB Mac [S]** (lane: segbench) (uses: light,machine) (blocked-on: W50.v2-release) — Whether the local segmenter fits an 8 GB Mac with the app running; the sheet shows `manual` there until measured.

- [ ] **`W46.ocr-mac-27b` — a 27B-class reader on a 32 and 64 GB Mac [S]** (lane: segbench) (uses: light,machine) (blocked-on: W50.v2-release) — Qwen3.6 27B 4-bit (8-bit at 64 GB) on the 96, both sets, with peak memory and seconds a page, for reading, the dating image pass and trace prompt, and the entity prompt; fills the upper Mac tiers, which pick from the 16 GB rows until then. Needs hardware the lab lacks (gap audit open question 4; the owner's 32 GB Mac only if necessary).

- [ ] **`W46.layout-by-reader-size` — whole page against regions by reader size and kind [S]** (lane: segbench) (uses: light,paid) (blocked-on: W50.v2-release) — E-layout test 3 on the 96 and L1, L3, L4, order-free scoring (about $0.40 paid arm); settles clippings and periodicals, which read whole today.

- [ ] **`W46.licence-freed-rest` — the licence-freed models W46.licence-freed-sweep did not pilot [S]** (lane: segbench) (uses: light,machine) (blocked-on: W50.v2-release) — Filed by W46.licence-freed-sweep, 2026-11-18 (`ArchiveProcessor/segbench-results/licence-freed-sweep.md` §"Not run"). LayoutLMv3 as a layout detector: its published head is a detectron2 PubLayNet fine-tune, and detectron2 has no Mac wheel, so pilot it off the Mac on L9 and the 96 against PP-DocLayoutV3 (layout_photo.py). The restorers DE-GAN, DocEnTr and DocDiff, as enh_ocr_input.py arms on the 96 for Apple Vision and one small reader, against raw. More readers on BLN600 (licence_sweep.py bln600, Vision 0.947 on 40 excerpts) if a newspaper reader pick is ever in question. Pilot first; run in full only what could change a pick. Pass 16 (P16-7), 2026-11-18: also the gated YOLOv8s signature detector itself (needs the owner to accept its Hugging Face terms; the Conditional DETR stand-in tied it, 2/45 against 6/45 at IoU 0.5, p 0.27), HunyuanOCR-1.5's 895-page half (the 96 ran, −0.038 behind LightOnOCR-3 4B 8-bit; the both-sets rule wants the half filed), and DocTr++ once its authors publish `DocTrP.pth` (the wrapper in `dewarp_extra_arms.py` is written and untested).

- [ ] **W46.layout-photo-newspapers — Improve photographed newspaper layout and reading** (lane: segbench,processor) (blocked-on: W46.p20-newspaper-scope) (uses: light) (blocked-on: W46.newspaper-photo-truth) — Compare perspective-corrected PP-DocLayoutV3 and DocLayout-YOLO on matched inputs, reading order, omitted text, time and failures. Check the quality warning on actual photographs and coordinate the two existing newspaper-warning app items. Verify on scans as well before changing routing. Implement the winning layout/fallback where supported. The existing reference item keeps the Dec 1 gateway gate. Total owner review for reference and layout 30–60 min, no students required. Pass 20. Use verified pages from the first four in sample order as a failure check. Report how many were kept and give scan evidence separately.

- [ ] **`W46.place-print-pp-lines` — the writer over PP-OCRv6 det lines on typed pages [M]** (lane: segbench) (uses: light,machine) (blocked-on: W50.v2-release) — A row beside Vision's lines on the 40 typed pages, folded and unfolded, and the largest image side at which PP-OCRv6 det fits 16 GB.
- [ ] **`W46.place-line-ctc-writer` — a third hand-layer writer: one run per line, each word at its CTC position [M]** (lane: segbench) (uses: light,machine) — Owner, 2026-11-18, after reading W46.gutenocr-lines-ref: queue "the third design for the writer and relevant tests" behind W46.nice-to-have (moved to 2.0, 2026-11-24). The two writers scored so far split by collection. The lab writer (`place_functional`, one level run per line, font fitted, the app's SearchableWriter) beats one run per word by +8.4 (+1.2 to +15.1) on the owner's hands and loses −10.2 (−21.7 to +0.6) on Bentham (`place-hands-lines.md`). On the owner's hands the truth's own lines pass 85% (404/475) of drags through the lab writer and 34% through the word writer. GutenOCR-3B lines with the word writer pass 70.1 on Bentham against 39.8 for the shipped placer with the lab writer, and tie it on the owner's hands (43.6 against 44.0) (`licence-freed-sweep.md`). The design `place-hands-lines.md` names as not built: keep one run per line, so line-by-line selection still works, but place each word where the CTC alignment (`place_hands.py align … ctc-mccatmus`) put it, by horizontal scaling or spacing inside the run instead of one font fitted to the whole line. Build it as a third value of `place_hands_lines.WRITERS`, in the same Swift writer (`place_geom_writer.swift`) so the drag scorer reads it like the other two, and record how it degrades where CTC has no position for a word. Tests: (1) a headless proof on an invented page that the run is one per line, that each word's glyph box falls on its CTC span within a stated tolerance, and that PDFKit's line selection returns the line's text in order; (2) the line-pass table of `place-hands-lines.md` with three writers, same truth, same drag, paired page bootstrap (2,000 draws, seed 46), on both collections, for the shipped placer (blla + McCATMuS conf), GutenOCR-3B from its kept line cache (no rerun of the model) and PP-OCRv6 det lines on Bentham, with the truth and Qwen3.6-27B readings (the non-drafter); (3) the truth's own lines through the new writer, the ceiling beside 85% and 34%; (4) the shipped placer's 244 stored rows replay equal. A measurement card per root CLAUDE.md. A pick changes only if the new writer resolves ahead of the lab writer on the owner's hands without a resolved loss on Bentham; if it does, file the writer change for the app and the GutenOCR rescore as their own items. No money, no model calls beyond cached hypotheses. (blocked-on: W50.v2-release) — 2026-11-18: owner, 2026-11-18: Nice to Have; 2026-11-24: 2.0
- [ ] **`W46.truth-96-human-keyed` — Transcribe 95 of the 96 OCR benchmark pages independently and settle differences [M-L]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release, W46.truth-96-human-keyed-prep) — Owner, 2026-11-18: two people each transcribe every page from the images, and a third settles their differences. The owner chooses the readers. Share the materials privately with the assigned students under the standing access grant. The comparison will replace an OCR reference drafted by Claude Opus 5.5 and Gemini 3.8 Flash with an independently typed reference for this trial (`ocr-truth-bias.md`). Record before-review agreement and the third reader’s time. Owner, 2026-11-30: exclude p081 from both student assignments and collect no student timing. Preserve partial work, portable backups and difficult-page flags. Report flagged pages separately and compare both references on the same settled pages. Save the settled text as a new reference version alongside the existing one, then rescore the saved OCR outputs with no new model calls. Report the Gemini and Claude score changes first and bring any ranking changes to the owner. Deferred to 2.0 on 2026-11-24. Full preparation moved to 1.1 on 2026-11-28. [Work plan](execution-plans/items/W46.truth-96-human-keyed.md).


- [ ] **`W46.vision-27-rereads` — the enhancement, dewarp and dating Vision arms re-read on macOS 27.2 [S]** (lane: segbench) (uses: light,machine) (blocked-on: W50.v2-release) — So their cards lose the macOS 26.6 label (P8-1, P7-3); the within-OS deltas stand, the levels do not compare with 27.2.

- [ ] **`W46.enh-small-reader-power` — an OCR-input enhancement test with power for the small readers [S]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) — The minimum detectable paired effect for Qwen3-VL 8B, GLM-OCR and PP-OCRv6 from `enh-ocr-input-pages.csv` (ENH-3: about 5 NES today), then the arms most likely to help on enough pages to exclude it; the pages Vision reads as empty and the glare lead (6 pages) folded in. **Owner, 2026-11-19 (call 15):** DocRes cleaning on glare pages stays here at nice-to-have (moved to 2.0, 2026-11-24); when the larger glare test has figures, ask him again whether to offer it (call 13).

- [ ] **`W46.marks-truth-independent` — an independent marks truth and a boxes test [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release, W46.marks-sampling-support) — A second owner draw of pages the pre-flag did not choose (MRK-1), the 8 excluded core pages resolved, and a test of a VLM that returns boxes with its text against the owner's mark boxes; any detector ranking waits on it.

- [ ] **`W46.capture-warning` — a capture warning calibrated on real captures [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) — Real phone captures with known truth (L-capture test 10, about 40 minutes of the owner's time, or SmartDoc-QA), sharpness in Vision word boxes with a held-out cut; intermediate ladder rungs for a pixel floor and the framing check (quad against raw; 20 capture tags spot-checked) folded in. Gates any live warning in the companions. **Owner, 2026-11-19 (call 15):** "Keep this in Nice to Have." Moved to 2.0 (2026-11-24). When the warning is calibrated, ask him again whether to offer it (call 13).
- [ ] **`W46.kinds-mixed-truth` — a body-text truth on mixed pages, and the document prior [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) — A body-text score on mixed pages drawn at random under the owner's cut, not by a pre-flag (an owner sheet); and whether a document prior fixes any of the 16 under-floor minority pages.
