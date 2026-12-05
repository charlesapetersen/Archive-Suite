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
- `colab-corpus-conversion.md` — **PLANNING (owner-gated behind `W49.colab-corpus-convert-owner-ok`, 2026-12-04)**:
  re-OCR and extract structured metadata for the owner's full local corpus (`~/Desktop/Google Drive/Archival Photos/`,
  ~102,478 PDFs + ~98,030 JPEGs) using rolling batches on **Google Colab** GPUs and staging the derived Archive Suite
  catalogue onto a **2 TB external HD** before archiving the original corpus to OneDrive and swapping onto the Mac's
  internal drive. Locked decisions (2026-12-04): keep 1-to-1 file paths (no auto-merge); transfer existing Finder tags
  to `.archivesuite.json` with **no subject tagging** on either tagged or untagged files; date undated files and
  upgrade partial (year / year+month / decade) dates; run structured metadata + container label reading; scratch pilot
  (500–1,000 files) first. See §4 for the 7 specific decisions (`D1`–`D7`) to settle when unlocking.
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

- [ ] **W49.notes-devonthink-sample-review — Owner test pass on the 136-item DEVONthink sample library in Archive Notes [S · owner]** (lane: notes) (uses: light) (needs: owner) — Owner, 2026-12-05: open `~/Desktop/ArchiveNotes-DEVONthink-Sample` in Archive Notes via **File → Open Library...** (summary in `~/Desktop/ArchiveNotes-DEVONthink-Sample/MIGRATION_REPORT.md`; original DEVONthink DB untouched) to inspect converted formatting, inter-note links, archival PDF links, and Notes' overall structure. Findings directly inform `W49.notes-devonthink-ready` and the full 2.0 `W49.notes-devonthink-import`.
- [ ] **W49.notes-devonthink-import — Migrate the personal DEVONthink databases into Archive Notes [L · Tier-2]** (lane: notes) (uses: build) (blocked-on: W50.v2-release, W49.notes-devonthink-ready) — Build on the completed DTI-0 and sample migration tooling from `W49.notes-devonthink-sample` (2026-12-03, verified 136-item playable sample at `~/Desktop/ArchiveNotes-DEVONthink-Sample`) to run the full offline extraction, transformation, fresh-library build and reconciliation on copies of both databases. Verify the current Notes model and Reader link prerequisites, preserve originals, and obtain the owner's acceptance of the reconciled library before adoption. Includes roughly 40,000 notes and excerpts. [Import plan](execution-plans/devonthink-import.md).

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













- [ ] **W46.ocr-cells-l4-more — more forms-L4 pages with cell truth, then the cell reading beyond the 3-page bank [M]** (lane: segbench) (uses: light,paid) (cluster: colab) (blocked-on: W50.v2-release) — Split from W46.ocr-family-coverage, 2026-11-17. The only L4 cell truth is the frozen bank's 3 register pages (27 fields; whole 17, table 20, cell 12 of 27, `segbench-results/bench-corpus/regions-cells-20261025.md`). Draw about 20 more L4 ledger/form pages from the 895 at random, draft per-cell truth through the gateway with two readers not under test (2026-10-30: no session reads pages as data), have an assigned reader rule the disagreements on a portable sheet built to the 2026-11-05 sheet rules and **`docs/STUDENT_HANDOFF_STANDARD.md`** (explicit ledger/ditto/blank/crossed-out rules, worked examples, zero jargon, offline verification), freeze a second bank with `regions_cells.py` (relax its one-capability-page check), then read whole/table/cell on Colab (default; Sherlock `PREP_ONLY` fallback) with Qwen3.6 27B and the best reader from the completed `W46.ocr-family-coverage` sweep. The $7 rule applies to the drafting. Progress: `execution-plans/items/W46.ocr-cells-l4-more.md`. **Behind nice-to-have (owner, 2026-11-18); moved to 2.0 (`W50.v2-release`, owner, 2026-11-24):** the cell sheet was declined, not answered; the owner does not know the forms material well enough to rule it (needs an assigned/domain reader before resuming). Drafts ($0.27) and the sheet stay in the bench cache and ~/Downloads/cells-l4-sheet-20261118/.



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

- [ ] **W49.proc-arch-review — Standing delta architecture and anti-drift review for Processor [S-M · standing]** (lane: processor) (uses: light) (blocked-on: W49.proc-arch-review-due) — Owner, 2026-11-24; **updated 2026-12-02 (Neon review, Decision 3) & 2026-12-05 (streamlined rule):** standing delta-only review on top-range models (`GPT-6.2 Astra`, `Fable`, or `Neon`). On **routine 12-commit cadence passes**, **alternate** model families (Claude one pass, Codex the next) and rely on **failing-test-first** lean two-step verify items as the mechanical refute check (no cross-family ping-pong on routine passes). Keep full **two-family pairing** (cross-family refute-check + independent second-eyes hunt) at **major milestones and pre-RC gates** (`1.0 RC`, `1.1 RC`). **No unqueued candidates in `old/` (owner, 2026-12-05):** write every pending bug candidate directly into `verification/SUSPECTS.md` (which Agent Manager tracks automatically) or queue a concrete `W49.proc-arch-review-refute-<date>` item in `SUITE_TODO.md` + `.maintenance/AUTONOMOUS_PLAN.md` in the same commit (`check-tracker-sync.sh` enforces this). Triggered automatically via `ops/agent/arch-review.py` in `upkeep.sh` every 12 Processor source commits and at milestone gates. Reviews only commits since last review SHA against 5 failure classes: (1) multi-path drift across fresh/resume/batch/Live Capture, (2) uncoordinated local-model subprocesses or >10 GB memory regressions, (3) additive-only UI bolted beside legacy controls or default-surface clutter violating `CLAUDE.md` §"Progressive disclosure" (owner, 2026-12-04), (4) new inline `#if DEBUG` `*TestDriver.swift` files in the app target, (5) silent failure swallowing. Files focused follow-ups, runs `ops/agent/arch-review.py done <SHA>`, and rearms `W49.proc-arch-review-due`. **Last reviewed: `31c251dc8` (2026-12-04 cadence pass, Claude Fable 5.1 with five Opus 5.5 readers; 24 suspects S-079–S-102 under nine lean two-step verify items and two test-placement items; next routine cadence pass goes to Codex). The next pass reviews `31c251dc8..HEAD`.** [Review record](old/W49.proc-arch-review-20261204.md) · [2026-12-02 record and its refute candidates](old/W49.proc-arch-review-20261202.md) · [2026-11-30 record](old/W49.proc-arch-review-20261130.md).

- [ ] **W49.proc-arch-review-refute-1205-codex — Cross-family Claude refute-check and lean verify+fix for the 5 independent Codex candidates from `4dca78be..aa730f05c` [S]** (lane: processor) (uses: build) (agent: claude) — Owner, 2026-12-05: refute-check the 5 independent Codex candidates recorded in `old/W49.proc-arch-review-20261202.md` §"Codex independent hunt over `4dca78be..aa730f05c`" (1: held Process Files page losing note links on merge failure; 2: note-link pass holding two full `qpdf` object graphs in parent memory; 3: `Fast & Free` preset leaving separate paid `ocrPostCorrection` armed; 4: allowlisted debug driver allowing Release-visible code between two `#if DEBUG` blocks; 5: unrelated same-basename PDF erasing an unread-scan warning). For each survivor, file a `SUSPECTS.md` entry and either write a failing test + fix in this session (if small) or file a lean two-step `W49.proc-sNNN-verify` item in `SUITE_TODO.md` + `.maintenance/AUTONOMOUS_PLAN.md` in the same commit. Record concrete refutations for any non-bug in `old/W49.proc-arch-review-20261202.md`.

- [ ] **W49.proc-s103-verify — Verify and fix S-103: per-page regeneration can keep a wrong note link after merge [S]** (lane: processor) (uses: build) (blocked-on: W49.proc-note-link-switch-verify) — First, demonstrate failure on unpatched code. Exercise both rotation regeneration callers and the nondeferred missing-PDF rebuild with note linking on. Compare annotations in the merged PDF with a merge from never-linked parts containing a competing local and backmatter note number. Then fix in the same session. Suppress linking for regenerated components destined for merge and resolve once from the whole document. Recheck after the related switch work. See [candidate 1](old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- [ ] **W49.proc-s104-verify — Verify and fix S-104: resume can switch Claude's break voter from the plan to the billed Anthropic API [S]** (lane: processor) (uses: build) — First, demonstrate failure on unpatched code. Extend the S-069 contract with a stand-in Claude CLI and Anthropic key, one answered window and one outstanding one. Save under the plan, switch the preference to API key, and assert ordinary, mixed and paid-batch resume send no billed request without approval. Then fix in the same session. Bind and enforce the run's Claude route, with an explicit choice before a billed switch. See [candidate 2](old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- [ ] **W49.proc-s105-verify — Verify and fix S-105: staged phone box and folder labels can lose explicit marker numbers in Process Files [S]** (lane: processor) (uses: build) — First, demonstrate failure on unpatched code. Send a scratch phone group through Stage for Later and Process Files. Use a marker with the word Box and its number on separate lines, an empty number from the ordinary parser and no usable model answer. Check the filed container proposal against the Live Capture control. Then fix in the same session. Apply the explicit phone-marker recovery to the staged phone handoff too, preserving the conflicting-read guard. See [candidate 3](old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- [ ] **W49.proc-s106-verify — Verify and fix S-106: Process Files can date a document using the parent folder's order [S]** (lane: processor) (uses: build) — First, demonstrate failure on unpatched code. Use DateRouteTestDriver's British Files case with a month-first root and an existing chosen day-first child. Organize a pre-grouped document with the date 06/02/1961 and check that the final catalogue date is 1961-02-06. Then fix in the same session. Use the chosen collection's date order before filing ambiguous machine dates, retaining explicit user edits and avoiding another paid call. See [candidate 4](old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- [ ] **W49.proc-s107-verify — Verify and fix S-107: reviewed box and folder marker records omit configured colour and generated type subjects [S]** (lane: processor) (uses: build,vm) — First, demonstrate failure on unpatched code. Set an explicit non-default box or folder colour in a scratch profile. Export that marker in ManualReviewUITests, read its catalogue record and compare the type, type subject and colour with an ordinarily tagged marker. Then fix in the same session. Apply the same marker metadata rule to the export and retain the reviewer's explicitly entered subjects. See [candidate 5](old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- [ ] **W49.proc-s108-verify — Verify and fix S-108: Review Saved Photos can ignore PDF image and layout settings [S]** (lane: processor) (uses: build) — First, demonstrate failure on unpatched code. Export the same synthetic oversized, slightly skewed photo with Vision on through Review Saved Photos and Process Files. Set a small PDF image target and non-default columns, and check embedded bytes, column layout, straightening and searchable image-page text. Then fix in the same session. Apply the compatible Output settings within the reviewed image-and-text pair and keep the opt-in OCR contract. See [candidate 6](old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- [ ] **W49.proc-s109-verify — Verify and fix S-109: a resumed Mac 2B vote can mix window answers from two models [S]** (lane: processor) (uses: build) — First, demonstrate failure on unpatched code. Save one answered and one outstanding local window under eligible stand-in model A. Change the model and endpoint to B, Resume, and inspect the requests and vote inputs. Then fix in the same session. Bind the local model and endpoint to the run and prevent reuse of answers across a changed voter identity. See [candidate 8](old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- [ ] **W49.proc-s110-verify — Verify and fix S-110: adoption verification can retain transient PDF memory across a full catalogue scan [S]** (lane: processor) (uses: build,machine) — First, demonstrate failure on unpatched code. Run adoption verify on matched N and 4N synthetic catalogued PDFs. Measure peak RSS during CatalogueReader.snapshot and compare with a per-path pool control, accounting separately for the retained catalogue facts. Then fix in the same session. Bound the transient per-file work if reproduced, keeping the same full-inventory associations and verification verdicts. See [candidate 9](old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- [ ] **W49.proc-s111-verify — Verify and fix S-111: a same-Mac 2B voter can call its server during managed-model work [S]** (lane: processor) (uses: build) (blocked-on: W49.proc-external-server-turns-verify) — First, demonstrate failure on unpatched code. Hold an app-managed stand-in read open and observe whether the same-Mac segmenter's warm-up or window request starts before the supervisor turn is free. Then fix in the same session. Cover the segmenter request path with the external turn from S-102 if needed. Check ordering and cancellation without assuming the app can evict the external server. See [candidate 10](old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- [ ] **W49.proc-s112-verify — Verify and fix S-112: a failed printed-note linking pass can leave no user-visible warning [S]** (lane: processor) (uses: build) — First, demonstrate failure on unpatched code. Use TextLayerNoteLinkTests with detected links and an injected patch failure, then with an expired scan budget and unavailable qpdf. Verify the normal output survives and the failure reaches its caller, summary or preview. Then fix in the same session. Distinguish failed or incomplete linking from a complete read with no matches while preserving cancellation. See [candidate 13](old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- [ ] **W49.proc-s113-verify — Verify and fix S-113: a direct heartbeat from one phone can bypass another phone's failed Drive check [S]** (lane: processor) (uses: build) — First, demonstrate failure on unpatched code. In FileRelayTestDriver restore drained phone B, send a direct report from phone A, and make the listing throw with a new B sidecar waiting. Check Finish and its message. Then fix in the same session. Preserve the direct-only offline exception while preventing a different sender's heartbeat from silently bypassing the failed check. See [candidate 14](old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- [ ] **W49.proc-s114-verify — Verify and fix S-114: Capture settings hide failures to read or save the Drive client secret [S]** (lane: processor) (uses: build,vm) — First, demonstrate failure on unpatched code. Use a failing Keychain stand-in in SettingsTabsUITests. Open Configure with a read failure, then edit and try Sign in with a save failure. Check the displayed status and whether sign-in starts. Then fix in the same session. Show actionable read and save failures while keeping the initial tab's quiet credential check. See [candidate 15](old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- [ ] **W49.proc-s115-verify — Verify and fix S-115: Manual Review can offer a duplicate export after a workspace receipt save fails [S]** (lane: processor) (uses: build,vm) — First, demonstrate failure on unpatched code. On scratch data inject failure after the first verified destination receipt and before result.json is installed. Reopen the same draft and invoke Export Reviewed Copies again. Check that it offers recovery or recognizes the filed group. Then fix in the same session. Reconcile the earlier durable receipt or require resuming the frozen export before another export can contain the same group. See [candidate 16](old/W49.proc-arch-review-20261202.md#codex-refute-check-5-december-2026).
- [ ] **W49.proc-table-csv-live-capture — Live Capture writes the table CSV too [S]** (lane: processor) (uses: build) — Filed by W49.proc-table-csv-verify (2026-12-04), which made Process Files file the CSV beside each PDF (held writes, resume rebuilds, merged documents) and agreed with the architecture review that Live Capture should write it as well. Live Capture has its own writer (`LiveCaptureProcessor` `generateOutput` and `mergeDocumentPDFs`) and its own filing, so with Export tables as CSV on it writes none. Write it through `OCRProcessor.writeTableCSV`/`writeCSV` and `TableCSVExporter.combine` for a merged document, file it with its PDF, report a failed write in Live Capture's summary, and prove it in a capture contract on scratch copies. Manual review stays without one: it rewrites no reading.
- [ ] **W49.shortcuts-processor-intents-verify — Verify and fix S-086–S-087: the Improve OCR Files shortcut can never open anything, and Open Folder loses files off the Files tab [S]** (lane: processor) (uses: build,vm) — Filed by the 2026-12-04 review (record §9–10). Failing test first (`ImproveOCRRequestTests`: the intent's link must parse; a VM XCUITest feeding a URL through the bridge on the Tools tab), then fix: give the intent an intake that `ImproveOCRHandoff` accepts for local files (a request the Processor records itself, or a direct hand-off to the Improve OCR list) and say when the cap of 8 truncated; switch to the Files tab before handing over, detach the handler when `OCRView` goes away, and return a dialog that says refused or queued when the intake refused or queued the files.
- [ ] **W49.proc-note-link-switch-verify — Verify and fix S-088–S-090: the "Link printed footnotes and endnotes" switch is ignored by merges, resume, rotation regen and manual review; cached lines on the compression fallback; unlinked Live PDFs after a failed merge [M]** (lane: processor) (uses: build) — Filed by the 2026-12-04 review (record §11–13). Failing tests first (`TextLayerNoteLinkTests`: two per-page PDFs written with the switch off then merged must have no `/Link` annotations; `DeferredOutputContract` with the switch off on resume; `TextLayerTestDriver` `writeArchival` with image-coordinate `preReadLines` versus none; `writeSegmentFiles` with one failed page), then fix: thread `linkPrintedNotes` through `mergeDocumentPDFs`, every `generateOutput` call and `OutputWriteRequest` from the frozen snapshot (manual review reads the key too), apply the page-kind gate and a per-page line cache on the merge, drop or translate the cache on the archival fallback, and either link or note the Live PDFs a failed merge leaves. Re-measure the 660-page timing on the merge route after the change and put the figure in `note-link-processing-cost.md` (the 3.69x was the cached single-page column; the raster cap is 280 DPI / 3,200 px, not the 220 / 2,600 the comment says). Keep the call-site changes coordinated with `W49.proc-s103-verify`, which checks the enable-on case where premature links survive the merge.
- [ ] **W49.proc-note-link-residuals — Two narrow wrong-link cases left by the note-link rule fix [S]** (lane: processor) (uses: build) — Filed by W49.proc-note-link-rules-verify (2026-12-04) from its adversarial review (Opus 5.5). Pure `ProcessorCore` rules, failing test first: (1) `PrintedNoteLinks.interpolateMissingAnchors` — with notes set with an indented first line, a note n with a second paragraph (indented like a note start) and note n+1's number dropped (its first line pushed right) puts marker n+1 on note n's second paragraph; (2) `BibliographyCitationLinks` — in a bibliography that prints years in parentheses, a lone "(Berlin, 1958)" that is a place and a date still links to "Berlin, I. (1958)" (only `;` groups with an unmatched clause abstain). Find a signal that settles each (or abstain), and replay the whole-book bench as the item did.
- [ ] **W49.proc-unified-signals-verify — Verify and fix S-095–S-097: a failed measured image call falls back silently with a wrong date note, a null-date reply is never kept for resume, and Auto Date is priced as the one call [S]** (lane: processor) (uses: build) — Filed by the 2026-12-04 review (record §18–20). Failing tests first in `DateRouteTestDriver` §3 (a stub refusing only the request carrying images must leave a recorded failure and an image note naming the failed call, not `imageNoRoute`; a `"date": null` reply must be kept for resume or warned about) and `ItemFieldsTestDriver` (the Auto Date estimate equals the trace-only figure), then fix. A reply whose page images partly failed to encode is not `measured`.
- [ ] **W49.proc-sfix-residuals-verify — Verify and fix S-098–S-101: the Local HD preset, Output tab and OCRView still read the raw local checkbox after S-068; Find Flagged Files no longer stops at its limit and counts a tag-read failure as clean; the S-073 flag is lost on Stop and Resume [S-M]** (lane: processor) (uses: build,vm) — Filed by the 2026-12-04 review (record §21–24). Failing tests first (`SettingsTabsUITests` S-068 case extended to the preset tile and `ap.settings.rotationFallback`; a finder case with five flagged PDFs and `limit: 1` asserting `scanned == 2 && truncated`; `FlaggedFinderMessageUITests` with a companion-less PDF whose tag attribute is unreadable; `VisionPhotoRetryContract` with a reserved index and no completed result), then fix: `WorkflowPreset.matches`, `SettingsOutputTab` and `OCRView` use `GatewayConfig.customReadsOnThisMac`; restore the loop `break` (a labelled loop) and cancel the finder's detached task when the sheet closes; map a nil tag read to `.unreadableRecord`; set `visionPhotoRetryFailed` when a reserved index has no completed result on Resume and keep the failure reason. Move `ReOCRFlaggedFinder.find` into `ProcessorCore` so its limit and counts are unit-tested.
- [ ] **W49.proc-external-server-turns-verify — Verify and fix S-102: own-server tagging, classification and Gemma label requests bypass the supervisor turn S-071 added for the OCR stream [S-M]** (lane: processor) (uses: build) — Filed by the 2026-12-04 review (record §25). `W49.proc-s111-verify` follows up with focused coverage of the same-Mac 2B warm-up and vote requests. Failing test first (`LocalModelSupervisorContract`: a managed stand-in read held open, then `textCompletion` against a loopback stand-in must wait), then fix: route `sendRequest` when `managed == nil` and `ContainerLabelGemma.readExternal` through `withExternalServerTurn`, making the turn re-entrant from inside the caller's own stage (it waits for `stage == nil` today, so the Gemma caller would deadlock), and decide the 2B segmenter's place (the 2026-12-02 candidate 10) in the same change or record an accepted limit with the memory figure. Give an unload or stopped failure inside an external turn its own message (not "check its download in Settings › Models"), and avoid reloading the managed worker when consecutive pages alternate, or record why the five-reread bound makes that acceptable.
- [ ] **W49.proc-driver-lint-growth — The release-driver lint accepts a new test suite appended to a grandfathered driver; guard the Release-visible test hook [S]** (lane: processor) (uses: build) — Filed by the 2026-12-04 review (record, class 4). `cc159bd8d` moved two new test-only files (+286 lines) into `DateRouteTestDriver.swift` after the lint refused them as files; the lint checks names and the line-1 guard only. Add a self-test that plants `enum PlantedTestDriver {}` inside an allowlisted file and require a failure; implement by refusing new top-level `enum`/`struct`/`final class` declarations in an allowlisted file against a pinned manifest (names per file in `release-driver-allowlist.txt`), so growth inside an existing type still passes. Put `LiveCaptureProcessor._testFinalizeUnreadSummary` (`:4076`, calls `executePlans`, no Release caller) under `#if DEBUG`, and move the value-only checks of `VisionPhotoRetryContract.swift:138-159` (`with(classification:)`, `runDoneMessage`, `makeRun`) to the unit bundle where their types allow.
- [ ] **W49.proc-unified-metadata-unit — Move the one metadata call's pure half and the range's other value-only rules into `ProcessorCore` with XCTests [M]** (lane: processor) (uses: build) (blocked-on: W49.proc-driver-lint-growth) — Filed by the 2026-12-04 review (record, class 4), the successor of `W49.proc-value-rules-unit` for this range. Move `UnifiedMetadata`'s `window`, `prompt`, `context`, `parse`, `trace`, `tags`, `names`, `itemReading` and `enclosure` with the value types they need (`DateRoute.Neighbour`, `Trace`, `GeneratedTags`, `EntityExtractor.Fields`, `ItemFieldExtractor.Reading`), `TagGenerator.prompt(…dayFirst:)`, `LiveCaptureProcessor.linkPrintedNotesPerPage`, `ProcessorManualReviewFiling.unreadScanNotice` and `CommitResult.unreadScanWarning`, and the `af268c31c` read-side filters of `OCR/PrintedNoteLinks.swift:86-146` as a pure function of (text, box, confidence); port the `UnifiedMetadataTestDriver` checks (`DateRouteTestDriver.swift:1843-2114`) and the `TextLayerNoteLinkTests` value-only checks to `ArchiveProcessorTests`, add cases for "1914⁶", `"11"` at low confidence and "an2lysis", and a pinned-digest test of `PendingRunIdentityV2` beside `PendingRunFingerprintTests`. Delete the moved driver checks; keep the end-to-end app contracts. Add a `LocalModelSupervisorContract` case for `withExternalServerTurn` (waiting on a stage, cancellation while waiting, unload) if `W49.proc-external-server-turns-verify` has not.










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

- [ ] **`W47.wh-seg-kit-c3` — teach the Mac 2B the article-within-issue rule with fixed LoRA targets, Vision OCR, balanced clean data and calibration [M]** (lane: segbench) (uses: build) (cluster: colab) (blocked-on: W47.seg-local-logprob-cal) — **Owner, 2026-12-03 (`W47.wh-seg-kit-c3-teacher-owner-ok`, Option A):** proceed with `colab-qwen3.6-27b-c3` (Qwen3.6 27B FP8 on Colab, `$0` / ~15–20 CU) for the 6,000-window `c3`+`c1` relabel; Option B (paid cloud teacher / stronger open VLM) filed for 2.0 as `W47.wh-seg-kit-c3-teacher-v2`. Filed by W47.wh-seg-magazine-c3-refit, 2026-12-02; **upgraded 2026-12-02 (Neon technical audit).** Before launching Colab retraining on prompt `c3`, fix all five training-pipeline flaws uncovered by the audit: (1) **LoRA target bug (`institutional-compute/train_seg.py:204`):** include Qwen3.5's 18 Gated DeltaNet `linear_attention` projections (`in_proj_qkv|in_proj_z|in_proj_a|in_proj_b|out_proj`) alongside full-attention/MLP projections, with a unit test confirming all 24 layers adapt; (2) **train/inference OCR parity & real cues:** run free local Apple Vision OCR (`$0`, zero ABBYY) on training windows and train ~75% Vision OCR + ~25% image-only, preserving concise real `"cue"` strings in exact prompt key order (never wipe cues to `""` or inject `"null"` tokens); (3) **verified `c3` teacher:** check candidate teacher `c3` accuracy on IllustratedReview + Sasha before relabelling (do not assume `c1`-weak Qwen3.5-27B); (4) **balanced clean data & holdout:** cap/sqrt-sample per-collection counts (fixing the 51.7% top-3 skew), deduplicate identical SHA-256 page runs, and retain an untouched corpus holdout split for `train_seg.py check`; (5) **multi-seed complete screen:** train ≥2 seeds, move manifest check to `c3`, apply `W47.seg-local-logprob-cal`'s calibrated logprobs, and report dev+test (`checks/100p`, `exact%`, `AUROC`), 6-box (CREST/Sasha/Stanton/RG165 separate from Lincoln), IllustratedReview (`c3`, zero training overlap), and the 93 `W46.seg-general-eval-pilot` gaps before unblocking `W46.seg-general-eval-ship` and `W41.app-local-seg-publish`.

## Processor local OCR setup


## Known limits are queued, accepted or asked (owner, 2026-11-19)

Owner, 2026-11-19 walkthrough: the Luna label cost sat in ArchiveProcessor/KNOWN_ISSUES.md with no item, found only
because the owner asked. "It's important to not just let problems like this accumulate." The rule is in CLAUDE.md,
"Definition of done": every KNOWN_ISSUES bullet carries a disposition, `(queued: TAG)`, `(accepted: reason)` or
`(asked: GATE)`.

- [ ] **W49.corpus-legacy-retire — retire the apps' legacy archive paths once the archive is adopted [M · Tier-2]** (lane: suite) (uses: build,vm) — Filed by W49.corpus-adoption-tool, 2026-11-27 (owner call 31: put the legacy conventions in the adoption tool, then retire them from the apps). Wait until the owner has adopted the real archive. Then remove the Reader's Red Means Box, Purple Means Folder prompt and root preset, the named `Archival Photos` / `Archival Photos JPEGS` lookups in Reader and Notes, and Processor's Tools ▸ Read Box and Folder Labels. Keep the general paths named in the [audit](old/W49.corpus-specific-audit-20261121.md): folder maps, trusted OCR reuse, capture-time label reading and explicit original links. Update `SPEC/tag-format.md` and `SPEC/containers.md` in the same change.
- [ ] **`W49.colab-corpus-convert` — rolling-batch Colab re-OCR and metadata conversion of the owner's ~102k corpus onto a 2 TB external HD [L · Tier-2]** (lane: segbench,processor) (uses: light,build) (cluster: colab) (blocked-on: W49.colab-corpus-convert-owner-ok) — Owner, 2026-12-04; **updated 2026-12-05:** `W49.colab-corpus-convert-owner-ok` waits behind `W40.h3` (1.0 RC), `W52.proc-glyphless-font-build`, `W52.place-print-vision-hybrid`, `W46.layout-photo-newspapers`, `W49.proc-unified-signals-verify`, `W52.historical-dates-v2`, `W49.proc-note-link-switch-verify`, `W49.proc-note-link-residuals`, and `W49.note-link-final-check` so the 102k conversion runs once with settled PDF/metadata settings. Convert the full local corpus (`~/Desktop/Google Drive/Archival Photos/` + `Archival Photos JPEGS/`, strictly read-only) via a 5-stage pipeline (Mac read-only Finder-tag inventory → rolling-batch Colab GPU re-OCR → Colab metadata reading with **no subject tagging**, dating undated files and upgrading partial dates → parallel Mac assembly of 1-to-1 PDF/A-2b + `.archivesuite.json` + `Preservation/` + `.archivesuite/containers.json` onto the 2 TB external HD → `CatalogueReader` verification, OneDrive backup of originals, and swap to internal HD). Starts with a mandatory 500–1,000-file scratch pilot (Stage 0) to measure live Colab A100/H100 compute units per 1,000 pages and validate rules before touching the real corpus. Plan & unlock decisions (`D1`–`D7`): [`execution-plans/colab-corpus-conversion.md`](execution-plans/colab-corpus-conversion.md).
- [ ] **`W49.proc-read-flag-newspaper-app` — the read-poorly flag on newspaper pages read in regions [S]** (lane: processor) (blocked-on: W46.p20-newspaper-scope) (uses: build,machine) (blocked-on: W46.p18-newspaper-flag-counts, W46.nice-to-have, W46.newspaper-photo-truth) — **Deferred to next release / post-1.0 (owner, 2026-12-02 Neon review; decoupled from `W50.rc-reverify`; earlier 2026-11-24 `W49.proc-pipeline-prune-ok`):** wait until photographed newspapers (`W46.newspaper-photo-truth`) are calibrated too. W49.proc-read-flag-newspaper's app half (`ArchiveProcessor/segbench-results/post-read-flag-newspaper.md`). For a page read in regions, Vision reads each image the plan hands the reader (regions, then outside crops), their texts are joined in that order and compared with the reading by `ReadQualityDisagreement.similarity`; flag at 0.45 or more, one cut for every reader but Vision (pooled over 27 region readers on the 15 L9 scans; a system left out of the fit held 6% at the lower fitted cut). The run summary says "15 scanned newspaper pages, 14 from one collection". First check the cut on the app's own masked crops: dump the 15 L9 plans (`layout_partition_plans.sh`), read their images with Vision and score the cached PaddleOCR-VL partition reads (`layout-partition-score/reads/partition`) as `post_read_flag_newspaper.py` does; if the good ones go over 5% there, report it rather than ship. Measure the time Vision adds a page. Pass 18: give scan-only evidence (14 of 15 from one collection), distinguish photographed pages whose false-alarm rate is unknown, and use the eligible-region baseline from W46.p18-newspaper-flag-counts. Pass 20. Use verified pages from the first four in sample order as a failure check. Report how many were kept and give scan evidence separately.
- [ ] **`W49.proc-read-flag-newspaper-whole-app` — the read-poorly flag on newspaper scans read whole, against Vision on 3 x 3 tiles [S]** (lane: processor) (blocked-on: W46.p20-newspaper-scope) (uses: build,machine) (blocked-on: W46.p18-newspaper-flag-counts, W46.nice-to-have, W46.newspaper-photo-truth) — **Deferred to next release / post-1.0 (owner, 2026-12-02 Neon review; decoupled from `W50.rc-reverify`; earlier 2026-11-24 `W49.proc-pipeline-prune-ok`):** wait until photographed newspapers (`W46.newspaper-photo-truth`) are calibrated too. W49.proc-read-flag-newspaper-whole's app half (`ArchiveProcessor/segbench-results/post-read-flag-newspaper-whole.md`). For a newspaper page read whole (Qwen3.6 27B always; any reader when the layout model is missing, the detector fails or the kind is uncertain), cut the image into 3 x 3 equal tiles, read each with Vision, join the lines and compare with the reading by NewsBench's bag-of-words F1 (risk 1 - F1); flag at 0.20 or more, one cut for every reader, in place of the reader's whole-page cut on those pages (pooled over 12 whole-page readers on the 15 L9 scans: 0/53 good flagged, 104/109 answered poor caught; refitting by page and by system tests the fitting procedure, with the 0.20 cutoff selected on these scans). Port the bag-of-words F1 into Swift with a parity test against `ocr_scorers.newsbench`. First check the cut on the image the app hands Vision (it may be downscaled from the frozen original); if good readings go over 5% there, report it rather than ship. Measure the time it adds a page (about 2 s on the bench). The run summary says "15 scanned newspaper pages, 14 from one collection". Pass 18: check the designated Qwen3.6 27B reader explicitly against the tile partner, first using any existing matched reads with the endpoint and image preparation identified. Report the per-reader false alarms and misses, the number of scorable pages and any route mismatch. If matched deployed-route evidence is unavailable, say so and report the unresolved check before claiming calibration for that reader. Gemini’s three pages and the 27B’s separate FarmShare truth score cannot establish it. Distinguish photographed newspapers, whose rate is unknown. This condition authorizes no new uploads or paid calls. Pass 20. Use verified pages from the first four in sample order as a failure check. Report how many were kept and give scan evidence separately.
- [ ] **`W49.zotero-library-sweep` — the Zotero library re-OCR sweep, moved from Vision OCR [M]** (lane: processor) (uses: light,machine) (blocked-on: W50.v2-release) — Owner, 2026-11-20 walkthrough of 06:07 (call 24; moved to 2.0, 2026-11-28): move it here from Vision OCR's TODO.md §2 "The Zotero library sweep" (step 1 surveyed 15,901 attachments on 2026-08-13; superseded, re-run needed). Re-run the read-only survey with the Processor's own classifier, report which scans are worth re-OCRing and the space and time, and ask the owner before anything is written. The library is read-only to the survey.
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

- [ ] **`W40.h3` — release candidate — OWNER (Tier-3)** (lane: suite) (uses: build) (blocked-on: W40.h2, W49.proc-pdfium-notices, W50.rc-release-kit). Detail: `execution-plans/verification-phase/01-daemon-plan.md`, `00-owner-plan.md` §Decisions, and `execution-plans/v1-release-readiness.md` (Apple Developer Program notarized `1.0.0-beta.1` DMG + signed Android Release APK + TestFlight iOS companion; owner dogfooding from `/Applications`, including Mac re-checks from closed `W40.g-sessions` and iPhone Part B `W40.i4`).
- [ ] **`W40.h4` — owner acceptance pass with the ledgers & Closed Beta → Public 1.0.0 — OWNER** (lane: suite) (uses: light) (blocked-on: W40.h3, W40.i4). Detail: `execution-plans/verification-phase/01-daemon-plan.md`, `00-owner-plan.md` §Decisions, and `execution-plans/v1-release-readiness.md` (owner acceptance with reconciled ledgers, iPhone Part B on TestFlight, 3–5 historian Closed Beta `1.0.0-beta.1` → `1.0.0-rc.N`, zero open S1/S2, then Public `1.0.0`).
- [ ] **`W40.token-fix` — the token pass's fix session: read the report, fix what it found, re-arm [M · Tier-2 · standing]** (lane: ops) (uses: light) (blocked-on: W40.token-fix-due) — Standing item, never ticked (W40.token-pass, owner 2026-10-28). The weekly pass (`ops/agent/token-audit.py`, run by the upkeep hook) ticks `W40.token-fix-due` in the plan's `## RECURRING` section when an always-loaded file is over its budget or a session figure is 10% or more worse than the last pass; that makes this item runnable. The session reads `$AGENT_STATE/token-audit/latest.md` and fixes what it can in one session: a guide trimmed by hand, with every rule listed before and after and an adversarial reviewer checking that list (a rule may move but never disappear); prompt steps the engine overrides removed; a noisy script given a summary on stdout and its full output in a log; a hook that dumps a large file narrowed. Anything larger than one session is filed as its own item. It re-measures (`token-audit.py sizes` for the files; the next pass measures the sessions) and records the before and after figures in a dated `W40.token-fix-YYYYMMDD` entry appended to `SUITE_TODO_DONE.md`, in the same commit as the fix; the commit subject names `W40.token-fix` standing alone, e.g. `W40.token-fix (2026-11-05)`, because the engine counts progress only by the bare tag. Then, after the push, `ops/autonomous/plan-edit.sh "/Users/cp1/Claude/Archive Suite/.maintenance/AUTONOMOUS_PLAN.md" rearm W40.token-fix-due '<sha>: <result>'`, which makes this item wait again (the next pass reports a gate left ticked). ⛔ Never `complete` it (plan-edit.py refuses) and never move this entry: the plan and this file both keep it open, which is what keeps check-tracker-sync.sh and check-todo-stubs.sh passing.

### Android Live Capture walkthrough follow-ups (2026-11-30)





## Archive Suite 1.0 release readiness — W50.rc (owner, 2026-11-28)

Owner decisions locked 2026-11-28 (plan: `execution-plans/v1-release-readiness.md`): (1) enroll in the Apple Developer Program for Developer ID signing + Apple notarization of the macOS DMG and TestFlight distribution of the iPhone companion; (2) ship both phone companions (signed Android Release APK + iPhone TestFlight) in the first release; (3) run a 3–5 historian Closed Beta (`1.0.0-beta.1` → `1.0.0-rc.N`) after owner dogfooding before Public `1.0.0`; (4) start the public version line at **`1.0.0`** (with a clean, non-destructive plan for the withdrawn historical `suite-v1.0.0`–`suite-v1.2.0` tags). Independent prep items (`W50.rc-known-issues-audit` through `W50.rc-onboarding-sample`) can run now; convergence items (`W50.rc-docs-sync`, `W50.rc-clean-vm-smoke`, `W50.rc-older-macos-smoke`, `W50.rc-reverify`, `W50.rc-release-kit`) wait on the finite 1.0/Dec-1/1.1 code items.

### Deep-dive audit fixes (2026-12-02 — CLI/MCP, Migration Kit, Manual Review, Reader, Notes, ArchiveCore)

Confirmed source-verified defects from the 2026-12-02 deep-dive audits (lean 2-step verify+fix: write a failing regression test on unpatched code and fix in the same session):


- [ ] **`W50.rc-android-release-apk-build` — build signed Android 1.0.0 Release APK with release Drive OAuth client [S]** (lane: processor) (uses: build) — Owner 2026-12-05: long-lived release keystore (`~/archive-capture-release.p12`, alias `archive-capture`, SHA-1 `E6:AB:EC:3F:02:90:18:49:C4:A6:C3:59:06:CF:46:F3:E4:01:12:10`), Keychain passwords (`ArchiveCapture.Android.Store` and `ArchiveCapture.Android.Key`), Google Cloud Android OAuth client (`870031273426-keopr4f8nsesla234itapbnsce72nt0v.apps.googleusercontent.com`, custom URI scheme enabled), and primary checkout `ArchiveProcessor/ArchiveCapture/local.properties` are already set up, and Mac Archive Processor already has its Drive client and refresh token. Copy primary checkout's gitignored `ArchiveProcessor/ArchiveCapture/local.properties` into the worktree, run `JAVA_HOME=/Library/Java/JavaVirtualMachines/jdk-21.jdk/Contents/Home ARCHIVE_ANDROID_KEYSTORE=$HOME/archive-capture-release.p12 ARCHIVE_ANDROID_KEY_ALIAS=archive-capture release/build-android-apk.sh 1.0.0 1` to produce `/tmp/ArchiveCapture-1.0.0.apk`, verify its release certificate SHA-1 and custom redirect scheme `com.googleusercontent.apps.870031273426-keopr4f8nsesla234itapbnsce72nt0v`, and note readiness in `execution-plans/items/W50.rc-android-release.md` so the owner can sign into Google Drive on the Release APK and clear `W50.rc-android-release-owner-ok`. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-android-release` — signed Android Release APK build script and emulator E2E verification [S-M]** (lane: processor) (uses: build) (blocked-on: W50.rc-android-release-owner-ok) — Add `release/build-android-apk.sh` (signing credentials from env/Keychain, never committed; keystore backup docs; stamps `versionName`/`versionCode` for `1.0.0`) producing `/tmp/ArchiveCapture-<ver>.apk`, verify R8/ProGuard rules, and prove the signed Release APK passes `ArchiveProcessor/scripts/e2e-phone-mac.sh` on the emulator. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W40.fix-notes-empty-open-library-truncation` — fix `Open Library...` button truncation (`Open Librar...`) in Archive Notes empty state on pre-Liquid-Glass macOS 14/15 [S]** (lane: notes) (uses: build) — Filed by `W50.rc-older-macos-functional` & `W50.rc-sequoia-vm-smoke` (2026-12-04): sighted VNC screenshots on both macOS 14.8.7 Sonoma and macOS 15.7.7 Sequoia show the `Open Library...` button in the `No Library Open` empty state truncating to `Open Librar...` under pre-Liquid-Glass AppKit button metrics. Give the button `.fixedSize()` or sufficient min-width so the full label renders cleanly on macOS 14–27.
- [ ] **`W40.fix-processor-stacked-first-launch-modals` — serialize first-launch local-storage alert and Keychain onboarding sheet in Archive Processor [S]** (lane: processor) (uses: build) — Filed by `W50.rc-older-macos-functional` & `W50.rc-sequoia-vm-smoke` (2026-12-04): sighted VNC screenshots on clean macOS 14.8.7 Sonoma and macOS 15.7.7 Sequoia installs show Archive Processor presenting the `Keep files for this app stored locally` alert simultaneously on top of the `Secure API Key Storage` Keychain onboarding sheet. Queue the second dialog until the first is dismissed so users see one onboarding prompt at a time.
- [ ] **`W50.rc-docs-sync` — release documentation sweep removing Finder-tag drift and syncing 1.0 READMEs & Help [S-M]** (lane: docs,suite) (uses: light) (blocked-on: W49.migration-kit-verify, W49.proc-intel-compression, W49.proc-footnote-links-build, W49.proc-remove-segment-json, W49.visionocrkit-drop-legacy-source, W49.proc-metadata-unified-apply, W46.model-sweep-owner-gemini, W40.reader-prose-more, W49.reader-fuzzy-search, W49.notes-editor-constructs, W49.proc-review-undo, W49.proc-resume-later-steps, W49.visionocrkit-swift6-cleanup, W50.rc-arch-and-notices, W50.rc-android-release, W50.rc-ios-release-prep, W50.rc-update-check, W50.rc-onboarding-sample, W50.rc-older-macos-functional, W50.rc-sequoia-vm-smoke, W51.agent-dmg-audit-and-version) — Sweep root `README.md`, per-app READMEs (Mac + Android + iOS), and in-app Help/first-launch text to remove obsolete Finder-tag writing/mirroring claims (`W49.storage-finder-drop-mirror`), reflect current 7-tab Settings with search, local models, Gemini 3.8 Flash benchmark figures, Apple Silicon/macOS 14+ requirements, notarized DMG (all three apps + `Agent Tools`) + Android APK + iPhone TestFlight install, honest known limits, and link to `docs/QUICK_START.md`. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-reverify` — post-1.1 release-candidate full re-verification and feature-ledger reconciliation [M-L · Tier-2]** (lane: suite) (uses: build,vm) (blocked-on: W46.model-sweep-owner-gemini, W50.rc-clean-vm-smoke, W50.rc-older-macos-smoke, W40.fix-notes-empty-open-library-truncation, W40.fix-processor-stacked-first-launch-modals, W50.rc-android-release, W50.rc-ios-release-prep, W49.reader-catalogue-undo-guard, W49.manual-review-processor-record-fix, W49.migration-kit-safety-and-scale, W49.notes-preview-s055, W49.notes-editor-typing-attrs, W49.reader-catalogue-edit-patch, W49.reader-segment-export-budget, W51.agent-scale-and-cancel, W51.agent-dmg-audit-and-version) — Independent post-1.1 successor to `W40.h2` at RC HEAD (owner 2026-12-02: newspaper-warning items decoupled to next release; `W46.model-sweep-owner-gemini`, 1.0 `Agent Tools` DMG fixes, and the 7 deep-dive S1/S2 audit fixes included; pair two different model families for pre-RC review sign-off per Decision 3; **owner 2026-12-05:** include a clean **macOS 14 Sonoma & macOS 15 Sequoia Tart VM re-check** verifying `W40.fix-notes-empty-open-library-truncation`, `W40.fix-processor-stacked-first-launch-modals`, and a quick end-to-end sample workflow before cutting final RC): re-run all journeys (`d1`–`d11`, Android Release APK E2E, iOS simulator E2E), full VM UI suites, layout/visual/accessibility sweeps (`e9`–`e13`), TSan/ASan (`e1`), and crash/leak harvest (`e2`); reconcile all four ledgers (`verification/{reader,notes,processor,capture}.md`), re-verifying the 7 stale `broken` rows (`R-12`, `R-13`, `R-16`, `P-17`, `P-23`, `P-39`, `P-48`), clearing `fixed-pending-recheck`, and auditing remaining `unproven` rows before `W40.h4`. Evidence: `verification/evidence/core/W50.rc-reverify.md`. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-release-kit` — 1.0 release checklist, checksums script, draft release notes, beta invite, and tag plan [S]** (lane: suite,docs) (uses: light) (blocked-on: W50.rc-docs-sync, W50.rc-reverify) — Deliver `release/RELEASE_CHECKLIST.md` (Developer ID notarization, `Agent Tools` `.mcpb` PEM signing procedure — local self-signed for beta vs Developer ID PEM export / CA cert verification for public 1.0 — signed Android APK, TestFlight iOS upload, GitHub Release, **owner 2026-12-05:** final owner review and GitHub Pages publication of `ArchiveOCRBench/public/`, post-release `W42.int-s7-standalone`), `release/make-checksums.sh`, draft release notes for `1.0.0-beta.1` and Public `1.0.0`, 1-page Closed Beta tester guide + 1-page cold-install student dogfooding rubric (`S1`, for `W50.rc-student-dogfood`), and non-destructive git tag plan addressing historical withdrawn `suite-v1.0.0`–`suite-v1.2.0` tags cleanly. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-student-dogfood` — Cold-install fresh-user student dogfooding pass on the 1.0 RC DMG & phone companion [S · owner]** (lane: docs,suite) (uses: light) (blocked-on: W40.h3) (needs: owner) — **Owner, 2026-12-04:** plan `S1` as a post-RC step once `W40.h3` cuts the notarized `1.0.0-beta.1` / RC DMG + signed Android APK + TestFlight build. Owner hands the self-contained, zero-jargon cold-install student dogfooding guide & fill-in-the-blank feedback log (drafted in `W50.rc-release-kit` to **`docs/STUDENT_HANDOFF_STANDARD.md`**) and RC builds to a history/humanities student worker (~6–8 hrs) to install cold using only `docs/QUICK_START.md`, run one real coursework mini-collection end-to-end (Capture → Processor → Reader → Notes → Zotero), and return a structured friction/bug/confusing-UI log. Triage every reported finding into `W40.fix-*` / `W50.rc-docs-sync` before Public `1.0.0` (`W40.h4`). Plan: `execution-plans/v1-release-readiness.md`.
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

- [ ] **W49.note-link-final-check — Independently score the finished footnote/endnote PDFs on untouched books [M · Tier-2]** (lane: segbench,reader) (uses: build,vm) (effort: high) (blocked-on: W49.proc-footnote-links-recovery, W49.proc-endnote-links-recovery, W49.note-link-processing-cost) — **Updated 2026-12-02 (Neon technical audit):** decoupled from the speculative Colab ML items (`W49.note-link-train-next`) so 1.1 footnote/endnote linking can be independently evaluated and closed on the clean deterministic/reuse pipeline. Freeze baseline and candidate before opening reserved final titles in `.maintenance/zotero-printed-note-holdouts.json`. Through the normal Processor entry point, score reopened PDFs against independent source glyphs and exact destinations (wrong nearby notes, wrong chapters, skipped notes, duplicates, non-note clicks). Verify PDF/A-2b, raw image/text streams, annotations, reruns, and Reader partial-book Segment Export stripping out-of-range `archivesuite-note-*` links. Publish aggregate results and a measurement card; report any genuine perceptual residual error to inform `W49.note-link-ml-needed-ok`. Owner, 2026-12-01 walkthrough: open to either agent; record which agent built earlier steps and note if final check is not by a different provider.
- [ ] **W52.proc-note-link-vlm-ship — Decide whether to package and wire the local 3B VLM LoRA-400 (`Qwen2.5-VL-3B-Instruct`) into Archive Processor for printed note linking [M · Tier-2]** (lane: processor) (uses: build,vm) (blocked-on: W49.note-link-final-check, W52.proc-note-link-vlm-ship-owner-ok) — **Owner, 2026-12-04:** after `W49.note-link-final-check` scores untouched books, present the deterministic Vision pipeline vs. local 3B VLM LoRA-400 trade-off (download size, per-page latency/RAM, untouched-book endnote coverage, and 0-wrong-link bar) so the owner can decide whether to package and wire the local 3B adapter as an optional note-marker route in Archive Processor (for 1.1 or 2.0) or keep deterministic Vision only.

## Broader historian adoption & 1.1 feature batch — W52 (owner, 2026-12-04)

Owner-queued 2026-12-04 for 1.1 (runs below `TIER RC` so 1.0 release-candidate blockers always drain first; all items are designed for high autonomous verification with zero or minimal owner review sheets). Respects the standing boundaries: strict corpus file safety (Reader never mutates archival PDF bytes), no in-app AI/agent research workflows, and strict division of labor with Zotero. **Progressive disclosure rule (owner, 2026-12-04; codified in `CLAUDE.md` §"Progressive disclosure"):** every new capability must be *discoverable on demand* (menus, context menus, discreet `+ Add …` buttons, collapsed disclosures, or opt-in settings) rather than adding permanent controls, rows, or chrome that overwhelm users when unused. The three `W52.ux-*-calm` passes run first at the top of W52 so default surfaces are calm before new 1.1 features land (defaults can be tuned further through real usage).

- [ ] **W52.ux-processor-calm — Archive Processor progressive-disclosure & default-surface simplification [M]** (lane: processor) (uses: build,vm) — Apply `CLAUDE.md` §"Progressive disclosure" across Processor while keeping 100% of capabilities discoverable: (1) **First-run:** remove unconditional cold-launch `CloudDriveWarning.showAtFirstLaunch` (keep contextual `confirmUse(of:)`), defer notification permission until first run starts, remove launch `keychainExplanationSheet` (show 1-sentence Keychain note inline in `Settings › Accounts` when adding a key), replace `GeneralInterviewView` with a calm 1-screen 3-choice Quick Start (*Fast & Free on this Mac*, *Higher Accuracy on this Mac*, *Cloud AI with an API key* + 1 *"Keep untouched originals"* toggle, moving Slurm/HPC, GPUs/job, ML fine-tuning, and caps to Settings/Advisor), and stop auto-popping `SettingsAdvisorSheet` on a collection's first file drop; (2) **Main window & sidebar:** replace `Tagging`-only box + permanent Advisor button with one compact **Setup** summary (Reader + Tagging + `Settings…`), collapse `Cost Estimate` to 2 lines (cost + time) with `Show breakdown`, move `InstitutionalComputeImportControl` out of `Cost Estimate` into `Processing` menu / Cluster mode only, suppress launch `ManagedGemmaBanner` (offer only in Live Capture / `Settings › Capture` when box/folder labels are used), add plain-English inline "Why was this skipped/flagged?" remediation notes, and demote the top-level `Tools` tab into the menu bar (leaving `Process Files | Live Capture`); (3) **Settings & Live Capture:** fold 1-control `Appearance` tab into `General`/`Processing`, show 3 historian presets on `Processing` (move `Cluster / Slurm / HPC` to Advanced/Advisor), collapse 3-layer `Scope` bar until customized, remove duplicate Advisor button in `SegmentationChooserView`, collapse inactive backend sections on `Advanced` in `DisclosureGroup`s + move the 18 `"Advanced: …"` bench paragraphs to `?` popovers, hide disabled `Output folder` in Live Capture `"Stage for later"`, hide `"Drive off"` unless Drive credentials exist, tuck Wi-Fi/IP troubleshooting behind `"Having trouble connecting?"`, and adopt historian-first default labels (`Keep untouched originals`, `Document grouping`, `PDFs that already have text`, `Accuracy & Cost Advisor…`, group unkeyed cloud models under `More cloud models…`). Verify with unit tests and VM XCUITests.

- [ ] **W52.ux-reader-calm — Archive Reader progressive-disclosure & default-surface simplification [M]** (lane: reader) (uses: build,vm) — Apply `CLAUDE.md` §"Progressive disclosure" across Reader while keeping 100% of capabilities discoverable: (1) **Columns:** curate default visible columns from 11 down to 6 (`⚑`, `Document date`, `File name`, `File tags`, `Quality`, `Read`), hiding `⚠︎` unless `needsAttentionCount > 0` and making `Type`, `Capture marker`, `Container`, and `Item fields` opt-in via header right-click / `View ▸ Columns`; (2) **Toolbars:** slim Navigation toolbar (`15` → `~8`: remove duplicate `Saved`, merge `Copy Links` + `Copy Archive Links` into one `Copy Link` menu, merge `Mark Read`/`Mark Unread` into state-aware toggle, hide `Undo` until `canUndo` or menu-only) and Document viewer toolbar (`20` → `~10`: hide `imageSourceSwitch` when `!hasJPEGPartner` dropping disabled `"PDF only"`, consolidate 4 zoom buttons + Reset into 1 `Zoom` control, merge `Copy` + `Copy Cleaned`, move `Open in Default App`/`Print` to `•••` menu); (3) **Viewer chrome:** hide `DocumentPreservationRow` when `.notRecorded` (fold `"View Original"` into `statusBar` when recorded or actionable); (4) **Inspector:** make `CatalogueInspectorView` sparse (render core + populated fields only, moving empty/`Unassessed` fields behind `+ Add Field…` instead of 13 blank boxes + 12 checkboxes), fold `TagEditorView` secondary sections (`Checks`, `Container`, `Item type`, `CollectionRecordView`, auto-opening on warnings), deduplicate Date vs Checks, and fix the dangling `Divider()` above empty `CollectionRecordView`; (5) **Filter bar, modals, menus & Options:** condense 2–3 row Filter Bar into 1 row + `Filters` popover (`Q1–Q3`, `Tags`, `Dates`, `Containers`), drop cold-launch `CloudDriveWarning.showAtFirstLaunch` and auto-popping `ContainerLevelsSheet` (offer inside Containers popover/Inspector), group the 20-item context menu and `Selection` menu under `Export ▸` and `OCR ▸`, and split `OptionsView` into 3 standard Settings tabs (**General**, **Reading & Copy**, **Advanced / Library**). Verify with unit tests and VM XCUITests.

- [ ] **W52.ux-notes-calm — Archive Notes progressive-disclosure & default-surface simplification [M]** (lane: notes) (uses: build,vm) — Apply `CLAUDE.md` §"Progressive disclosure" across Notes while keeping 100% of capabilities discoverable: (1) **Workspace & filter bar:** default `showingInspector = false` on fresh launch for a calm 3-pane layout (`⌥⌘I` opens Inspector), hide `"Save as Smart Folder"` and `"Clear All"` in `NotesFilterBar` until a filter/search is active, and move `In` (`instances`) into `optInColumns`; (2) **Inspector:** hide `NoteZoteroInspector` when Zotero is disabled or on Extracts and collapse empty Zotero state to `+ Attach Zotero reference…` (putting `Auto-fill from Zotero…` inline on the card when 1 ref is attached), move `Round-up note` out of slot #1 into a collapsed `Note options` disclosure (auto-open when true), compress single-folder `LocationsInspector` to one quiet line (`Folder: Inbox`), compress `NoteInfoSection` to a 1-line secondary footer, and hide `Uncertain`/redundant `"Saved as …"` when Date is empty/unchanged (aligning directly with `W52.notes-multi-date`'s `+ Add date…` pattern); (3) **Editor chrome:** slim `BlockHeaderChipView` to `Preview` + `Reveal` inline with Zotero actions in a compact `•••` menu, fold programmer formatting buttons (`Strikethrough`, `Inline Code`, `Code Block`) into a `More` menu on `FormattingToolbar`, and add a clear raw-Markdown tooltip/banner for `⌘/`; (4) **Settings & wording:** replace raw `"chicago-note-bibliography"` text field in `NotesSettingsView` with a historian Citation Style preset picker (+ Custom), collapse `Host`/`Port` under `Advanced Connection`, and standardize replication terminology across context menu, table, and inspector (`Also File in Folder ▸` / `Filed in N folders`). Verify with unit tests and VM XCUITests.

- [ ] **W52.reader-plain-pdf-browse — Zero-friction plain-PDF browsing in Reader Catalogue Mode with lazy companion minting [M · Tier-2]** (lane: reader,core) (uses: build,vm) — In Reader Catalogue Mode, list and index ordinary PDFs that do not yet have `.archivesuite.json` companions immediately (read-only: index existing text layers, view 1-up/2-up, search, filter, flag, copy text/links) without ever mutating archival PDF bytes. Lazily mint a verified `.archivesuite.json` companion only when the user explicitly edits a metadata field, sets Read/Quality/Tags/Date/Container, or runs Manual Review. Add unit/integration tests on scratch folders (mixed companioned + plain PDFs, zero PDF byte mutations verified by SHA-256) and a VM XCUITest proving an ordinary PDF folder opens populated on first launch.

- [ ] **W52.proc-toc-index-links-core — Printed Table-of-Contents & back-of-book Index detector and folio-offset solver in ProcessorCore [M]** (lane: processor) (uses: build) — Sibling to `PrintedNoteLinks` and `BibliographyCitationLinks` (zero extra Vision/ML/API calls). Implement pure `ProcessorCore` rules operating on existing Vision OCR lines to: (1) detect printed Table-of-Contents pages (chapter/section titles + dotted leaders or right-aligned Roman/Arabic page numbers) and back-of-book Index pages (alphabetical entries + page numbers/ranges); (2) infer the printed-page-to-physical-PDF-page offset robustly from running headers/footers/page numbers (supporting frontmatter Roman numerals + Arabic body numbering, abstaining when ambiguous rather than emitting wrong links); and (3) produce structured outline entries and link targets. Cover with exhaustive unit tests (Roman/Arabic offsets, multi-column indexes, wrapped entries, false-positive guards on ordinary prose/tables) and replay checks on public-domain digitized books.

- [ ] **W52.proc-toc-index-links-app — Wire printed ToC/Index PDF /Outlines bookmarks and /Link annotations across Processor routes [M · Tier-2]** (lane: processor) (uses: build,vm) (blocked-on: W52.proc-toc-index-links-core) — Emit PDF `/Outlines` (sidebar bookmarks) and borderless clickable `/Link` annotations from `W52.proc-toc-index-links-core` behind an opt-in Processor output setting (threaded consistently through single-page, merged multi-page, resume, rotation regen, Live Capture, and manual review — never ignoring the toggle). Preserve PDF/A-2b conformance and existing image/text streams; verify Reader displays bookmarks/links cleanly and partial-book Segment Export strips out-of-range links. Verify with headless PDFium/PDFKit contract tests and VM UI tests.

- [ ] **W52.intl-containers-pre1800-dates — International archival container pattern packs and configurable pre-1800 date bounds [M]** (lane: core,processor,reader) (uses: build) — (1) Lift the hardcoded `1800...2030` bounds in `ArchiveProcessor` (`DateRoute.swift` and `ContainerFolderDate`) so collections can configure early-modern/pre-1800 ranges (e.g., `1400...2030`, with optional unambiguous Old Style dual-year parsing such as `1741/2`), matching `ArchiveCore`'s existing 3–4 digit year support. (2) Extend `ArchiveCore` Route B `ContainerPatterns` and level-map prefills beyond US/Stanford conventions with international archival patterns: UK TNA (`FO`, `CAB`, `PREM`, `Piece`), French (`Fonds`, `Série`, `Carton`, `Liasse`, `Cote`, `Dossier`), German (`Bestand`, `Signatur`, `Akte`, `Band`, `Mappe`), Spanish (`Legajo`, `Expediente`, `Caja`, `Carpeta`), Italian (`Fondo`, `Busta`, `Fascicolo`), Russian (`Fond`, `Opis`, `Delo`), plus folio `r`/`v` notation and optional per-root convention presets. Verify across all three apps with unit fixture suites.

- [ ] **W52.proc-spread-split-build — Opt-in non-destructive two-page facing-spread auto-splitter on Processor intake [M · Tier-2]** (lane: processor) (uses: build,vm) (blocked-on: W52.proc-spread-split-survey) — Implement the algorithm/library selected in `W52.proc-spread-split-survey` as an opt-in intake transform in Processor (supporting both LTR and RTL binding order). Strictly non-destructive: preserve the unsplit original photograph untouched in `Preservation/`, emit clean left/right reading pages into the OCR/PDF pipeline (integrating cleanly with rotation agreement, deskew, page numbering, and resume manifests), and abstain/keep whole when gutter confidence is low rather than cutting through text. Verify with synthetic and real photographed-spread regression fixtures, headless render guards, and a VM UI check. [Survey and build plan](execution-plans/items/W52.proc-spread-split-build.md).

- [ ] **W52.onboarding-cold-start-ux — Cold-start plumbing fixes for Reader auto-Catalogue Mode and in-process Notes first-library creation (Tier 2 Wave A, part 1) [S-M]** (lane: reader,notes) (uses: build,vm) — Complements `W52.ux-processor-calm` (which owns Processor's Quick Start, Advisor suppression, and inline skip/flag notes) by fixing the two remaining cold-start plumbing rough edges: (1) **Reader:** auto-enter Catalogue Mode when opening a folder containing `.archivesuite.json` companions and no legacy Finder-tagged PDFs (avoiding an empty 0-file list); (2) **Notes:** create and switch to a first `.archivenotes` library in-process when `rootStore.root == nil` without showing `"The notes in the current library stay where they are"` or forcing `"Restart and Switch"` / full app relaunch, and merge the first-launch cloud advisory cleanly into the welcome state. Verify with unit tests and VM XCUITests across Reader and Notes.

- [ ] **W52.migration-kit-handoff-polish — Auto-apply staged Migration Kit metadata and reuse Processor Keychain keys (Tier 2 Wave A, part 2) [S-M]** (lane: processor,core) (uses: build) — Close the two CLI Migration Kit handoff rough edges in `SPEC/migration-kit.md`: (1) when Processor opens a staged Migration Kit image folder containing `migration-intake.json`, automatically read and pre-fill the approved metadata and container records (eliminating manual `Shift-Command-G` navigation and manual re-entry); (2) allow Migration Kit's optional mapping proposal step to reuse Processor's saved Keychain API keys or app-managed/local loopback models instead of requiring a separate `ARCHIVE_MIGRATION_OPENAI_KEY` environment variable. Verify with headless Migration Kit + Processor intake tests.

- [ ] **W52.reader-search-hygiene — Reader FTS5 header/body split, non-ASCII fuzzy search, and live containers.json watching (Tier 2 Wave B, part 1) [M]** (lane: reader,core) (uses: build) — Three Reader search/indexing fixes: (1) separate Page-2 processing headers from OCR body text in `ContentIndex` FTS5 so provider/model names (`Gemini`, `Vision`, `Qwen`) in processing headers never pollute historical body searches; (2) extend `W49.reader-fuzzy-search` beyond basic ASCII (4–24 chars) to accented Latin, Greek, and Cyrillic, and expose fuzzy matching in Advanced Search and Smart Folders; (3) live-watch `.archivesuite/containers.json` in `CorpusWatcher` so Processor container updates appear in Reader immediately without Rescan. Verify with `ContentIndex`, fuzzy-search, and FSEvents watcher tests on scratch copies.

- [ ] **W52.reader-triage-ergonomics — Reader viewer resume, Recently Opened, keyboard/filter polish, and AuditLedger pruning (Tier 2 Wave B, part 2) [S-M]** (lane: reader) (uses: build,vm) — Batch seven Reader reading/triage improvements: (1) persist viewer page and scroll position per document in `LibraryIndex` beside `PageTurnStore` so long merged PDFs reopen where left off; (2) add a Recently Opened documents submenu; (3) optional `Return` (`⏎`) to open the selected row in the nav list; (4) expose `No read-state` directly in the filter-bar Read picker; (5) highlight whether a year-range filter hit matched the document's own date vs. `Sent With`; (6) add a "Retry Failed" action on partial tag/catalogue batch edits; (7) add optional `AuditLedger` rotation/pruning beyond the 100-group undo window. *(Owner, 2026-12-04: deliberately excludes page-level bookmarks/stars and sidebar per-folder/smart-folder Read/Unread progress badges.)* Verify with unit tests and VM XCUITests.

- [ ] **W52.proc-migration-wizard-core — Extract ArchiveMigrationCLI into reusable Swift library APIs with Zotero/Tropy/DEVONthink/spreadsheet presets [M]** (lane: core,processor) (uses: build) — Refactor `ArchiveMigrationCLI`'s read-only inventory, mapping proposal, dry-run validation, and copy-into-destination filing engine into clean, progress-reporting, cancellable Swift APIs inside `ArchiveCore`/`ProcessorCore`. Add built-in source presets that handle real historian exports cleanly: **Zotero CSV** (automatically splitting multi-attachment rows into per-PDF records), **Tropy JSON-LD**, **DEVONthink exports**, and **arbitrary folders of PDFs/images + CSV/TSV/spreadsheet registers**, plus graceful handling of `images-beside-pdfs` folders without hard-blocking. Keep the CLI as a thin wrapper and cover every preset with golden fixture tests.

- [ ] **W52.proc-migration-wizard-ui — Guided in-app Archive Migration Wizard in Processor (File ▸ Import Existing Archive…) [M-L · Tier-2]** (lane: processor) (uses: build,vm) (blocked-on: W52.proc-migration-wizard-core, W52.migration-kit-handoff-polish) — Build a guided native SwiftUI wizard in Archive Processor powered by `W52.proc-migration-wizard-core`: choose source folder + optional metadata file (Zotero CSV, Tropy JSON-LD, spreadsheet, or folder-only), inspect detected records with visual column-to-field mapping and inline preview/decision triage (replacing raw JSON editing and Terminal commands), file approved copies safely into a separate destination archive with full verification receipt (source strictly read-only), and hand staged image folders directly into Processor's OCR queue. Verify on scratch fixtures and in the Tart VM.

- [ ] **W52.reader-multi-root — Multi-Root Reader Workspace spanning N granted archive folders [L · Tier-2]** (lane: reader,core) (uses: build,vm) — Replace Reader's single `RootFolderStore` with a multi-root granted-folder registry (N security-scoped bookmarks with per-root `Excluded folders` and per-root SQLite `LibraryIndex`/`ContentIndex` caches merged cleanly into one unified library, search, filter, smart-folder, and container view). Preserve strict root provenance in durable `archivereader://` links, duplicate-filename disambiguation, and read-only corpus safety (never touching ungranted folders or mutating archival PDF bytes); keep single-root fast startup and verify at corpus scale with unit, `ReaderAtSizeTests`, and VM XCUITests.

- [ ] **W52.catalogue-cloud-sync-safe — Cloud-Sync-Safe Catalogue Mode for iCloud Drive, OneDrive, Dropbox, and Syncthing [M-L · Tier-2]** (lane: core,reader,processor) (uses: build,vm) — Capitalize on `W49.storage-finder-drop-mirror` (no Finder tags written on adopted output) to make Catalogue Companions archives safe under consumer cloud-sync folders: (1) detect provider conflict copies (`* (conflicted copy *)`, `* 2.archivesuite.json`, Syncthing `.sync-conflict-*`) for `.archivesuite.json` and `.archivesuite/containers.json`; (2) implement revision-ancestry-aware 3-way JSON field merging (auto-merging disjoint field edits safely via `CatalogueWriter`, surfacing true field-level conflicts in a clear resolution sheet, never deleting conflict files until verified); (3) audit and regression-test `SF_DATALESS` placeholder handling across walk/index/viewer/Processor; and (4) update the cloud-drive first-launch warnings to distinguish safe Catalogue Mode from unsafe legacy Finder-tag mode. Scratch-copy Tier-2 tests + VM UI verification.

- [ ] **W52.capture-android-aoa-build — Implement zero-config wired Android Capture (Mac AOABridge + Android UsbAccessoryTransport) [L · Tier-2]** (lane: processor) (uses: build) (blocked-on: W52.capture-android-aoa-design) — Implement the [AOA design and verification plan](execution-plans/items/W52.capture-android-aoa-build.md): Mac `AOABridge` (`libusb` host + framed tunnel into `CaptureServer`, keeping `adb reverse` as fallback) and Android `UsbAccessoryTransport` (`UsbManager`/`UsbAccessory` framing + reconnect + durable queue draining, zero wire-contract breakage). Verify end-to-end with framed loopback/mock transport unit tests on both Mac and Android (`./gradlew --offline testDebugUnitTest`), verify signed Release DMG bundling/entitlements/notices (`release/build-suite-dmg.sh --audit-only`), and file a small separate physical-device smoke check if real-phone hardware confirmation is needed afterward.

- [ ] **W52.historical-dates-v2 — Full historical date model (BC/BCE, 1–2 digit CE years, and true date ranges/intervals) [M-L · Tier-2]** (lane: core,reader,notes,processor) (uses: build,vm) (blocked-on: W52.intl-containers-pre1800-dates) — Extend `ArchiveCore.ArchiveDate`, `CatalogueRecord` (`SPEC/catalogue.md`), `ArchiveNotesCore`, Reader, and Processor to represent: (1) **BC/BCE** (astronomical/negative years with clear `BCE`/`BC` formatting) and **1–2 digit CE years** (lifting the 3–4 digit `100...9999` floor); and (2) **true date intervals/ranges** (e.g., `1958-03..1958-06`, `1775..1783`) with interval-overlap filtering, sensible chronological sorting, and clear display without forcing historians to collapse multi-year items into a midpoint + `Date Uncertain`. Keep clean schema evolution per the no-migration directive (updating shared contract + all three apps together) with full unit and VM UI coverage.

- [ ] **W52.multilingual-orthography-search — Multilingual FTS5 tokenization (CJK/Arabic/Hebrew/Greek/Cyrillic) and opt-in historical-orthography search folding [M]** (lane: reader,notes,core) (uses: build) — Upgrade SQLite FTS5 indexing and query normalization in Reader (`ContentIndex`) and Notes (`NotesIndex`) so non-Latin scripts (CJK, Arabic, Hebrew, Greek, Cyrillic) tokenize and match reliably (trigram/Unicode-aware tokenization with exact snippet highlighting), and add an opt-in **Historical Spelling Folding** toggle (`ſ`→`s`, `ae`/`ä`, `oe`/`ö`, `ue`/`ü`, `ß`/`ss`, `u`/`v`, `i`/`j`, optional Semitic/Greek diacritic stripping) while strictly preserving verbatim stored OCR/note text for display and copy. Verify with multilingual and early-modern fixture corpora across Reader and Notes.

- [ ] **W52.searchable-pdf-rtl-cjk — RTL (Arabic/Hebrew/Ottoman/Persian) and CJK/Devanagari invisible text-layer placement in VisionOCRKit [M-L · Tier-2]** (lane: processor) (uses: build) — Extend `VisionOCRKit.SearchableWriter` (coordinating with any fixed-pitch glyphless `Tz` writer adopted from `W49.proc-glyphless-font-measure` / `W52.proc-glyphless-font-build`) to emit properly positioned, selectable invisible text layers for RTL scripts (Arabic, Hebrew, Ottoman Turkish, Persian — correct BiDi/visual order and glyph widths) and CJK/Devanagari pages (both horizontal and vertical CJK runs), lifting the current fallback that forces all RTL/CJK pages to 2-page-only output. Prove with headless PDFKit drag-selection, text-extraction round-trip, PDF/A-2b conformance, and render-guard tests on real RTL/CJK sample pages.
- [ ] **W52.proc-glyphless-font-build — Adopt fixed-pitch glyphless CID font + direct PDF `Tz` invisible text-layer writer in VisionOCRKit [M-L · Tier-2]** (lane: processor) (uses: build) — **Owner, 2026-12-04 (for 1.1):** following `W49.proc-glyphless-font-measure` (`ArchiveProcessor/segbench-results/glyphless-font-measure.md`: fixed-pitch `Tz` lifted PDFKit width coverage `0.816 -> 1.000`, wide-box coverage `0.486 -> 1.000`, wide-box hits `0/10 -> 6/10`, line-end hits `60.7% -> 85.7%`, with `0` spurious word splits, `0/6` tight-stack overlaps, and `0/12` newsprint welds at `scaledReserveEms >= 0.40`). Replace CoreText `CTLineDraw` Helvetica vertical-squash in `VisionOCRKit.SearchableWriter` with an embedded PDF/A-2b-compliant fixed-pitch glyphless CID font + direct PDF content-stream `Tz` emission (`d = 1.0`, `scaledReserveEms >= 0.40`, proper `ToUnicode` CMap covering Latin, combining diacritics, and ligatures, coordinating cleanly with `W52.searchable-pdf-rtl-cjk`). Prove with `veraPDF` PDF/A-2b conformance, `test-text-layer.sh` (including printed note links and raw source-stream preservation), and cross-extractor verification (`PDFKit`, `poppler`, `pdf.js`, `mupdf`) on real archival scans.
- [ ] **W52.place-print-vision-hybrid — Measure Vision-anchored + unanchored-word-preserving hybrid in `alignedReading` on the 40 typed pages [S]** (lane: segbench,processor) (uses: build) — **Owner, 2026-12-05 (for 1.1, following `W46.place-print-pp-lines`):** `W46.place-print-pp-lines` showed Apple Vision `.accurate` beats PP-OCRv6 det by +31 to +35 pts on PDFKit line-drag pass (`58.2%` vs `25.4%`), but loses −5.4 pts on Page-1 Cmd-F Find recall (`93.1%` vs `98.5%`) because `Recogniser.alignedReading` drops unanchored LLM words when Vision misses a line or fails to anchor a span. Prototype and benchmark a pure-Swift hybrid (zero extra runtime, `$0` Mac-local) that keeps Vision's anchored line alignment for all matched lines while interpolating/retaining unanchored LLM words into surrounding gaps instead of silently dropping them. Score paired PDFKit line-drag pass rate and Page-1 Find recall on all 40 typed pages (folded and unfolded truth, `truth` + `qwen3.6-27b`, 2,000-draw paired bootstrap) against baseline `alignedReading`; if it closes the Find gap without hurting line-drag pass rate, ship it into `VisionOCRKit` (coordinating with `W52.proc-glyphless-font-build`) and update `ArchiveOCRBench`.
- [ ] **W52.proc-promote-gemini4-hydrogen — Add Gemini 4 Hydrogen (`gemini-4-hydrogen`) to Processor direct Gemini API & OpenRouter routes, update `CostEstimator`, and promote as cloud OCR & unified-metadata default [S-M · Tier-2]** (lane: processor,segbench) (uses: build) — **Owner, 2026-12-04 (for 1.1):** following `W46.ocr-hydrogen-complete` (+0.0363 NES over Gemini 3.8 Flash on the 440-page reference set, `p = 0.0001`; 0.7983 strict NES across 895 public pages) and `W49.proc-metadata-consolidate-lead-sub` (#1 across all 10 unified-metadata arms: 0.906 sender F1, 0.940 recipient F1, 0.882 city F1, 91.1% exact year). Add `gemini-4-hydrogen` to Archive Processor's direct Google AI Studio / Gemini API and OpenRouter route tables, update `CostEstimator` with its standard API pricing ($1.50 / 1M input, $7.50 / 1M output, $0.075 / 1M cached input; 1M context), promote it as the recommended cloud OCR and unified-metadata default (keeping Gemini 3.8 Flash available as a cheaper/faster option), and refresh `ArchiveOCRBench` pricing/defaults. Verify with `CostEstimator` and route-table tests plus clean Debug build.

- [ ] **W52.reader-exports-and-handoff — Reader finding-aid CSV/Markdown export, RIS/BibTeX export, Copy Archival Location, and New Note in Archive Notes handoff [S-M]** (lane: reader,notes,core) (uses: build,vm) — Three clean Reader-to-outside-workflow bridges respecting strict Zotero division of labor (no citation formatting in Reader) and progressive disclosure (tucked cleanly under `Selection ▸ Export…` and context menus, zero new permanent toolbar buttons): (1) **Finding-Aid Export** (`CSV`/`TSV`/Markdown table outside the archive for the current filtered list, smart folder, or selection: Date, Sent-With, Repository, Collection, Box, Folder, Title, Sender/Recipient, Subjects, Page Count, Read State, Quality, Filename, `archivereader://` link); (2) **RIS & BibTeX Export** mapping Reader's existing archival metadata fields for Bookends, EndNote, JabRef, and BibLaTeX users; (3) **Copy Archival Location** (plain repository/collection/box/folder breadcrumb) and one-click **New Note in Archive Notes** (`archivenotes://` handoff pre-populating the durable source block). Verify with unit export golden tests and a VM cross-app handoff test.

- [ ] **W52.notes-extract-back-index — Replace O(N) disk-read extract back-index scan with indexed extract_sources SQLite table [S]** (lane: notes,core) (uses: build) — Fixes the scaling bottleneck in `NotesModel+ItemsAndBody.swift:69-81` (`extractsDerivedFrom(noteId:)`, called on every note selection by `NoteMetadataInspector`), which currently loads and parses every extract `.md` file from disk on every click. Populate an indexed `extract_sources(extract_id, source_note_id, source_block_id)` SQLite table in `ArchiveNotesCore.NotesIndex` during normal indexing/upsert/delete, serve `extractsDerivedFrom` in sub-millisecond SQL, and add a scale regression test verifying constant-time lookup with thousands of extracts. Zero UI chrome added.

- [ ] **W52.notes-multi-date — General multi-date schema (additional_dates[] + item_dates SQLite table) with progressive-disclosure UI in Archive Notes [M · Tier-2]** (lane: notes,core) (uses: build,vm) — Implement the general multi-date data model specified in `execution-plans/devonthink-import.md` §3a: `additionalDates` on `Item`, full YAML `additional_dates` parsing/encoding (preserving `sent_with` cleanly), and a separate `item_dates(uuid, date)` SQLite table in `NotesIndex` so a multi-dated note stays 1 row in the list while matching searches, year-range filters, and Smart Folders on every date. **Strict progressive disclosure (owner, 2026-12-04):** keep `NoteMetadataInspector` showing ONLY the single primary date field by default; hide additional dates behind a discreet `+ Add date…` action (expanding additional rows only when a note actually has >1 date or the user clicks to add one) so historians who only use one date see zero extra rows or clutter. Verify with unit/filter/SQLite tests and VM XCUITests.

- [ ] **W52.mcp-citation-audit — MCP/CLI citation-audit and chronology query upgrades (resolve_link, archive_find_in_doc, Zotero visibility fix, date/tag/sort filters) [M]** (lane: core,notes) (uses: build) — Strengthen read-only outside-agent access in `packages/ArchiveSuiteCLI` (zero in-app AI, zero UI chrome): (1) **Fix Zotero visibility gap (`NotesRead.swift`):** return note-level `item.zotero` refs (`selectLink`, `itemKey`, `citation`), stop withholding `zotero-item`/`zotero-attachment` blocks, and fix `isShareableSourceBlock` so extracts citing notes that contain Zotero blocks are no longer silently censored (read-only from YAML/Markdown, no live Zotero HTTP calls); (2) **Add `resolve_link`:** resolve `archivereader://` and `archivenotes://` URLs directly into scoped `ref`, exact page/block index, resolution status (`resolved`/`missing`/`wrong_scope`), and container summary; (3) **Add `archive_find_in_doc`** (search within one long PDF in a single call returning matching page indices + snippets), date-range (`dateFrom`/`dateTo`), `tag`, `kind`, `person`, and `sort` (`relevance`/`date_asc`/`date_desc`) filters on `archive_search` and `notes_search`, richer metadata on `notes_get`/`notes_search` hits (`date`, `dateUncertain`, `quality`, `tags`, `folders`, `blockId`, `derivedExtracts`), and `notes_stats`. Update `SKILL.md` and verify with `ArchiveSuiteCLI` unit/integration tests.

- [ ] **W52.notes-export-fixes — Include note-level Zotero references in NoteExport/Print and add optional Combine-into-one-file export [S]** (lane: notes) (uses: build,vm) — Two focused Archive Notes export fixes in `ArchiveNotes/macOS/Sources/ArchiveNotes/Core/NoteExport.swift` (keeping citation/bibliography formatting strictly in Zotero and adding zero new toolbar chrome per `CLAUDE.md` §Progressive disclosure): (1) fix `NoteExportComposer.markdown` so note-level front-matter `item.zotero` references and their cached citations are rendered cleanly across all 5 export formats (Markdown, Plain Text, RTF, Word `.docx`, PDF) and `Print…` instead of being silently dropped; (2) add a clean optional *"Combine into one file"* toggle inside the existing Export dialog (`File ▸ Export…` / `Export Listed…`) to concatenate selected/listed notes in list or chronological order. Verify with export golden tests and a VM UI check.

- [ ] **W52.zotero-reliable-bridge — Deepen Zotero reliability: Reader archivereader:// parity, stable ArchiveSuite-ID/Rev markers, Local-API dedup & drift detection, folder export, and citation refresh [M · Tier-2]** (lane: core,reader,notes) (uses: build,vm) — Eliminate one-way Zotero duplication and silent metadata drift while preserving strict division of labor with Zotero (using only Zotero's sanctioned local endpoints — read-only Local API `GET /api/users/0/items` and create-only `POST /connector/saveItems`, never mutating Zotero's SQLite DB directly) and `CLAUDE.md` §Progressive disclosure (menu-driven, zero permanent toolbar chrome): (1) **Reader/Notes export parity + stable identity:** have Reader embed durable `archivereader://` URLs on `Export to Zotero…` and `Add to Zotero` just like Notes does (`NavigationModel+Zotero.swift`), and stamp `ArchiveSuite-ID: <fileID>` + `ArchiveSuite-Rev: <contentRevision>` (or field fingerprint) in Zotero `Extra` on all exports (`ZoteroExport.swift`); (2) **Pre-export deduplication & drift detection:** before `Add to Zotero` creates items (from Reader or Notes), query Zotero's read-only Local API for matching `ArchiveSuite-ID`s — skip unchanged items automatically (zero duplicates, honest `"N already in Zotero, M added"` summary), and surface drifted items (already in Zotero, but Archive Suite's Date/Box/Folder/Title/Sender changed since export) in a clear diff sheet with one-click `Open in Zotero` (`zotero://select/…`) and `"Copy Updated Fields"`; (3) **Notes folder source export & reverse drift closure:** add *"Export Folder Sources to Zotero / CSL-JSON"* in Notes (using the same deduplicating pipeline) and *"Refresh Zotero Citations"* (`Note` menu) to re-fetch cached citations from Zotero's Local API when items are edited in Zotero. Verify with fake-Zotero HTTP contract tests across `ArchiveCore`, Reader, and Notes plus VM UI tests.

- [ ] **W52.showcase-mini-archives — Curate 2–3 rich public-domain showcase mini-archives and walkthroughs for outside historians [M]** (lane: docs,suite) (uses: build) — Owner, 2026-12-04 (`S2`, autonomous LLM work): expand beyond the 5-page Gettysburg sample (`docs/sample-mini-archive.zip`, kept intact) by assembling 2–3 clean, verified public-domain starter archives (with source credits/licences and short walkthroughs) using public-domain LoC/NARA/Gallica/IA material: (A) a multi-document US box with folder labels, multi-page letters, and an enclosure demonstrating container inheritance, segmentation, Reader triage, Notes links, and Zotero export; (B) a 19th-c. non-English folder (French/German/Spanish) demonstrating language settings and display calendars; and (C) a public-domain scholarly article/book with printed footnotes/endnotes plus a pre-built starter `.archivenotes` library showing extracts and Zotero links. Keep total committed archive size lean and verify every archive opens cleanly across Processor, Reader, and Notes.

- [ ] **W52.intl-note-migration-fixtures — Build committed international container, tricky printed-note/ToC, and synthetic messy Zotero/Tropy/Excel fixture packs [S-M]** (lane: core,processor,reader) (uses: build) — Owner, 2026-12-04 (`S4` + synthetic half of `S3`, autonomous LLM work; real-world exports remain for Closed Beta testers): assemble committed, lightweight regression fixture packs covering: (1) international archival folder trees & label patterns (UK TNA, French, German, Spanish, Italian, Russian + folio `r`/`v`, feeding `W52.intl-containers-pre1800-dates`); (2) tricky printed footnote/endnote/ToC/index/citation edge cases (wrapped notes, Roman numerals, `(Berlin, 1958)` place-year parentheticals, feeding `W52.proc-toc-index-links-core` and footnote regression tests); and (3) messy synthetic Zotero CSVs (multi-attachment rows, partial dates, non-ASCII), Tropy JSON-LD exports, and historian Excel/CSV registers plus Zotero CSL-JSON mapping round-trip fixtures (feeding `W52.proc-migration-wizard-core` and `W52.zotero-reliable-bridge`).

- [ ] **W52.gpt-seg-c3-teacher-check — Score GPT-6.2 Sol / Astra on the three locked `c3` segmentation teacher-check boxes (Sasha, Illustrated Review, SC0122) via ChatGPT subscription [S]** (lane: segbench) (uses: light) (agent: codex) — **Owner, 2026-12-05 (for 1.1; ChatGPT subscription authorized, `$0` API):** run GPT-6.2 Sol (and/or GPT-6.2 Astra if supported in the signed-in Codex catalog at low effort) on the ~179 frozen `c3` teacher-check windows across Sasha (handwriting, 175 gaps), Illustrated Review (article-within-issue magazine, 146 gaps), and SC0122 (188 gaps) using the exact same `seg_kit_c3_teacher.py` inputs, prompt, and scorer as `W47.wh-seg-kit-c3`. Directly informs `W47.wh-seg-kit-c3-teacher-v2`: tests whether ChatGPT clears the 89.7% Sasha handwriting bar and ~93%+ Illustrated Review bar so a `$0` targeted subscription relabel on hard/disagreed windows could replace a $20–$67 paid cloud relabel. Keep raw replies local, resume by request identity, observe subscription limits/resets, and publish aggregates + measurement card in `ArchiveProcessor/segbench-results/` and `ArchiveOCRBench`.

- [ ] **W52.gpt-ocr-astra-terra — Benchmark GPT-6.2 Astra and GPT-6.1 Terra OCR on the 96 owner + 150 public sample via ChatGPT subscription [S-M]** (lane: segbench) (uses: light) (agent: codex) — **Owner, 2026-12-05 (for 1.1; ChatGPT subscription authorized, `$0` API):** extend `W46.gpt-subscription-ocr` to GPT-6.2 Astra (top-end ceiling) and GPT-6.1 Terra (fast/cost-efficient tier, 7.0 s median in `W49.proc-metadata-consolidate-lead-gpt`) through signed-in Codex at low reasoning effort on the exact same frozen 96 owner pages and 150 balanced public sample (10 per stratum). Verify model identity and image support before collection, keep replies keyed by model/effort/image/prompt, resume in bounded batches observing subscription limits/resets, and score paired differences against GPT-6.2 Sol and Gemini 3.7 Flash. Directly informs Processor's OpenAI OCR model list, Advisor picks, and `settings-routes.json`. Publish aggregates + measurement card in `ArchiveOCRBench`.

- [ ] **W52.gpt-date-image-rotation — Benchmark GPT-6.2 Astra / Terra on the frozen 179 `date-image` requests and 61 held-out rotation escalations via ChatGPT subscription [S]** (lane: segbench) (uses: light) (agent: codex) — **Owner, 2026-12-05 (for 1.1; ChatGPT subscription authorized, `$0` API):** run GPT-6.2 Astra and/or GPT-6.1 Terra (chosen on merit from the signed-in Codex catalog at low effort) on the exact same 240 frozen owner requests from `W46.model-sweep-owner-gemini` (179 `date_image` upright 2,400 px requests and 61 held-out rotation escalation/stored-turned turns; same byte-for-byte request inputs and `model_sweep_ultra_score.py` scorer). Directly determines whether OpenAI-key / ChatGPT-plan users get competitive accuracy on Processor's dating image step and rotation cascade and updates `settings-routes.json` / Advisor guidance where warranted. Keep raw replies local, observe subscription limits/resets, and publish aggregates + measurement card.

- [ ] **W52.gpt-note-link-vlm-pilot — Benchmark GPT-6.2 Astra / Terra on the 81 blind dev pages of `W49.note-link-vlm-pilot` via ChatGPT subscription [S]** (lane: segbench) (uses: light) (agent: codex) — **Owner, 2026-12-05 (for 1.1; ChatGPT subscription authorized, `$0` API):** run GPT-6.2 Astra and/or GPT-6.1 Terra through signed-in Codex at low effort on the exact same 81 blind development pages across 5 Zotero works (144 GT markers; all holdouts remain sealed) using the structured JSON marker-box schema (`[{"label":"14","box_2d":[ymin,xmin,ymax,xmax]}]`, zero verbatim book text) fed into shipped `PrintedNoteLinks.find(in:)`. Directly tests cross-family generalization against Gemini 4 Neon (`100%` marker recall, `88.1%` backmatter endnote links, `0` wrong links) and whether ChatGPT subscription is a viable alternative labeler/detector for printed note links. Keep source pages and raw replies local; publish aggregates + measurement card.

- [ ] **W52.bench-lang-script-expand — Incrementally expand public OCR benchmark language and script coverage using spare capacity [S per slice · standing]** (lane: segbench) (uses: light) (cluster: colab) — **Owner, 2026-12-05 (bottom of 1.1 `W52` queue; zero app-code changes; cycling spare-capacity item — never tick `[x]`):** runs whenever higher-priority `TIER RC` and `W52` items are claimed, blocked, or finished and spare subscription tokens or Google Colab compute units are available. Keep the existing 895-page public benchmark (`L1`–`L9`, `N1`–`N6`) frozen as the comparable baseline; add new public-domain/open-license strata as a versioned extension pack (`N7+` / `L10+`: e.g. Japanese historical/vertical print & Kuzushiji, Korean Hangul/Hanja, Persian/Ottoman Turkish, historical/handwritten Chinese, Urdu Nastaliq, Bengali/Tamil, Thai/Vietnamese, Armenian/Georgian/Ethiopic/Syriac, Yiddish, and 19th–20th c. non-English print/typescripts such as pre-reform Russian, Polish, Czech, Hungarian) with verified ground truth, licence audit, and image-hash contamination checks. **Anti-stuck & queue-yield protocol (mandatory):** hard **15–25 min time-box** per session (at most **one** small slice: Slice 0 harness, 1 ~40-page stratum build, or 1 model × 1 stratum — never chain slices; always exit after 1 slice so the engine re-scans the queue top-to-bottom); check `ops/autonomous/next-queue-item.sh` before starting and before every sub-step/model/Colab launch and **checkpoint + yield immediately** if any unclaimed higher-priority `TIER RC` or `W52` item appears; reserve subscription headroom (skip subscription sweeps if weekly usage is ≥75%, preferring `$0` Mac-local / spare-Colab slices); never retry-loop on a broken URL/route (mark `blocked` in the ledger and stop); cache replies by page/request ID so an early yield loses zero work. Strictly follow the 2026-12-05 routing hierarchy (**subscriptions first → Google Colab second → Stanford gateway third → OpenRouter fourth**, `$0` API wherever possible). Update `execution-plans/items/W52.bench-lang-script-expand.md`, publish aggregate scores + measurement card in `ArchiveProcessor/segbench-results/bench-corpus/` and `ArchiveOCRBench`, append a dated `W52.bench-lang-script-expand-YYYYMMDD` summary to `SUITE_TODO_DONE.md`, leave this item `[ ]`, and stop. Progress & slice ledger: [`execution-plans/items/W52.bench-lang-script-expand.md`](execution-plans/items/W52.bench-lang-script-expand.md).

## Nice-to-have (1.1 release) & 2.0 release — W46 / W50 (owner, 2026-10-22; split 2026-11-24)

**2026-11-04:** the owner retired the twelve items that were here (not run; §"⛔ DECLINED") and promoted four into §"Document processing review — W46".
**2026-11-24:** separated into three gates: **`W46.gateway-budget-reset`** (1.0 items waiting only for the Dec 1 Stanford gateway budget reset), **`W46.nice-to-have`** (1.1 release), and **`W50.v2-release`** (2.0 release: major new platforms/features and heavy R&D / new truth campaigns).

**2026-12-01 (owner):** The four remaining GPT OCR and app-workflow benchmarks wait for the 2.0 release gate. The December 1 Stanford gateway budget-reset gate was approved.


- [ ] **W46.gpt-subscription-ocr-full — Complete GPT subscription OCR on the full public set [M]** (lane: segbench) (uses: light) (agent: codex) (blocked-on: W46.gpt-subscription-ocr, W50.v2-release) — Owner, 2026-11-30: extend the completed GPT-6.2 Sol low-effort subscription comparison to all 895 public pages. Reuse the 150 matching public replies and the 96-page owner-panel results. Collect the remaining 745 frozen public images with the same prompt, model and effort. Keep the 150-page sample report reproducible. Resume by verified request identity in bounded batches and observe subscription limits and resets, using only signed-in Codex with no paid credits, keys or gateway fallback. Report coverage, strict and answered text similarity, paired differences by stratum against saved matched Gemini 3.7 Flash and comparable routes, and wall time. Publish aggregates and a measurement card in ArchiveOCRBench. Keep source material, raw replies and references private.

- [ ] **W46.gpt-6-luna-subscription-ocr — Benchmark GPT-6 Luna OCR on both full sets [M]** (lane: segbench) (uses: light) (agent: codex) (blocked-on: W46.gpt-subscription-ocr, W50.v2-release) — Owner, 2026-11-30: run exact `gpt-6-luna` at low effort through signed-in Codex on all 895 frozen public OCR pages and all 96 scored owner pages. Use the same image bytes, prompts, references and scoring as GPT-6.2 Sol. Verify model identity and supported image input before collection and keep the reply cache keyed by model, effort, image and prompt. Resume in bounded batches, stop at subscription limits and wait for the reset. Use included usage only. Compare coverage, strict and answered text similarity, per-stratum paired differences and time with GPT-6.2 Sol on matching pages and with the existing Gemini baseline. Label any interim subset while the full Sol arm is collecting. Publish aggregates and the measurement card in ArchiveOCRBench. Keep scans, reference texts and raw replies private.

- [ ] **W46.gpt-app-benchmark-gaps — Benchmark GPT on remaining app workflows [M–L]** (lane: segbench) (uses: light,paid) (blocked-on: W50.v2-release) — Owner, 2026-11-30 (synced 2026-12-04): inventory app workflows that use or can use a GPT model, and map each to measured model, route, app prompt, input and truth set. Start with document boundaries (`c3`) and box/folder photo recognition and label fields, then check deployed rotation, the **unified cloud metadata call** (shipped in `W49.proc-metadata-unified-apply`, replacing separate dating/names/item-fields/tagging calls), and any other eligible stages. Reuse equivalent evidence from `W47.wh-seg-magazine-c3-chatgpt` and `W49.proc-metadata-consolidate-lead-gpt`, and cite older GPT-6.1 Sol segmentation and GPT-5.6 Luna container-label results as baselines. Benchmark gaps for the current GPT model where an approved route serves it, using matched frozen inputs and independent existing truth. Where the current model is unavailable, document that gap and measure an available GPT arm only where the workflow still lacks comparable GPT evidence. Follow the project route and budget rules, complete offline coverage and pricing first, and use approved inputs only. Exclude OCR, which has its own item. Report accuracy, missing or invented outputs, time, charges or subscription usage, and remaining gaps per stage. Update the relevant benchmark tables with aggregate results and measurement cards.

- [ ] **W46.gpt-6-luna-app-workflows — Benchmark GPT-6 Luna across app workflows [M–L]** (lane: segbench) (uses: light,paid) (blocked-on: W50.v2-release) — Owner, 2026-11-30 (synced 2026-12-04): add an exact GPT-6 Luna arm to every eligible non-OCR workflow in the GPT app benchmark inventory. Reuse that inventory or build it from the live app routes if still pending. Include document boundaries (`c3`), box/folder recognition and label fields, rotation, the **unified cloud metadata call** (`W49.proc-metadata-unified-apply`), and any other eligible stage the inventory finds (reusing `W47.wh-seg-magazine-c3-chatgpt` / `W49.proc-metadata-consolidate-lead-gpt` baselines where applicable). Match GPT-6.2 Sol and the current app baselines on the same frozen inputs, prompts and independent truth where available. Use low effort where supported and record exact route, model and settings. Keep collection resumable by request identity. Follow existing route and budget rules. Check route availability and input modalities per workflow, and record any uncovered arm with its specific blocker. Report task-level accuracy, missing or invented values, latency, failures and charges or subscription usage. Publish comparable aggregates and measurement cards. The full OCR arm is `W46.gpt-6-luna-subscription-ocr`.

- [ ] **W46.gpt-seg-crest-lincoln-c3 — Benchmark GPT-6.2 Sol (`c3`) on the public CREST and Lincoln segmentation boxes via ChatGPT subscription [S]** (lane: segbench) (uses: light) (agent: codex) (blocked-on: W50.v2-release) — **Owner, 2026-12-05 (for 2.0, ArchiveOCRBench completeness; ChatGPT subscription authorized, `$0` API):** run GPT-6.2 Sol at low effort on prompt `c3` across the frozen public CREST (128 pages / 44 windows) and Lincoln Papers (261 pages / 88 windows) segmentation boxes (132 windows total) through signed-in Codex to fill the missing ChatGPT row in `ArchiveOCRBench` Part 2 (superseding the dropped October 2026 `W46.seg-lincoln-cloud-codex` run). Keep replies resumable by request identity, observe subscription limits/resets, and publish aggregates + measurement card in `ArchiveOCRBench`.

- [ ] **`W46.owner-set-grow` — grow the owner's reading set by about 200 random English pages [M]** (lane: segbench) (uses: light,paid) — Owner review of the pipeline doc, 2026-11-17: the 96 resolve about 3 NES; 730-2,303 pages are needed for 1 point. Draw at random under the JPEG-originals rules, draft truth with a reader not under test (through the gateway), owner rules disputed words on a sheet; prepare the sheet and size the owner's time before asking. The $7 rule applies. (blocked-on: W46.owner-set-grow-owner-ok, W50.v2-release)
- [ ] **`W46.newspaper-photo-truth` — a small truth set of photographed newspapers [M]** (lane: segbench) (blocked-on: W46.p20-newspaper-scope) (uses: light) (blocked-on: W46.newspaper-photo-truth-prep) (blocked-on: W46.gateway-budget-reset) (blocked-on: W46.newspaper-photo-truth-owner-ok) — **Held for next release / post-1.0 (owner, 2026-12-02 Neon review; decoupled from `W50.rc-reverify`).** Owner review of the pipeline doc, 2026-11-17: no photographed newspaper with truth exists (L9 is 15 scans). (needs: owner) **Updated 2026-12-04 (owner):** delegate checking the 19 existing corpus newspaper photographs to a student worker using the verified self-contained offline ZIP (`~/Library/Caches/ArchiveSuiteRehearsal/newspaper-photo-truth/student-handoff/`, ~2–2.5 student hours for all 19 pages, superseding the earlier 4-page owner-only scope). Await the returned private answer export before folding and publishing results. Pass 20. Use the scoped fold before publishing results from the private answer sheet.
- [ ] **`W47.item-fields-inference` — the owner's inference level for item fields and names, measured before it is a setting [M]** (lane: processor) (uses: build) (blocked-on: W50.v2-release) — The owner's sheet notes ask for inference as a user-set level: a name from a first name or initials, a paper from its initials. Since `W49.proc-metadata-unified-apply` (2026-12-03), cloud routes extract item fields and names inside the unified metadata prompt while local Mac routes keep the separate item-field prompt (`W49.proc-metadata-unified-mac`); both currently prohibit guessing from general knowledge. Measure any loosened inference level on both the cloud unified prompt and the local Mac item-field prompt against the item-field truth set (both OCR sets where the field applies) and fill by the same rule before it becomes a setting; inferred values are marked inferred, as the entity feature's are. detail: `ArchiveProcessor/segbench-results/item-fields-score.md` §"The fold".
- [ ] **`W46.ocr-input-colour-dropout-more` — colour dropout: an owner-checked truth, a stamp cue that tells stamps from coloured print, and dropout for Vision's lines only [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) — Filed by W46.ocr-input-colour-dropout (2026-11-11, `ArchiveProcessor/segbench-results/ocr-colour-dropout.md`): on draft truth, dropout ties for Vision on the 40 stamp-class pages (+0.7) and loses for Gemini (-7.2); a probable Vision gain only on the 16 with a real coloured mark (+3.4, -0.1 to +8.4), which the colour cue cannot separate from coloured print (24 of its 40). Three things would settle it: the owner checks the gateway draft on the built sheet (`colour_dropout_sheet.py orient`, then `build`; rerun `ocr_colour_dropout.py images` first if the bench cache dropped the images; `fold` writes the truths the report prefers); a cue (or a Vision-only test) that keeps stamps and drops coloured print; and dropout used for Vision's line geometry only, the reader's text from raw (dropout's lines under the mark hold 7.9 words a line against raw's 5.0). Only if a route then wins on the stamps with no harm on the controls and the 96 does an R02 change go to the owner. Gateway spend so far $1.22 of the item's $2 cap. — **Measurement review pass 13 (2026-11-11, P13-4, `execution-plans/processing-review/measure-reviews/2026-11-11-2.md`):** the 60 pages' draft is Gemini 3.7 Flash itself (medium reasoning, both images), the scored Gemini arm's own model, so Gemini's arms are scored only on the owner-checked truth or on a drafter that is not the scored model; the ungated Gemini arm on the 96 was never read (the report's row copies raw) and is read before any row reports it; the Vision gain on the 16 is judged on the owner's sheet.


- [ ] **`W46.eval-new-models` — evaluate new document-reading models as they appear [S per model · standing]** (lane: segbench) (uses: light) (blocked-on: W46.nice-to-have, W46.model-sweep, W46.eval-new-models-due) — Owner, 2026-11-06; **2026-12-02 (Neon review):** gated on `W46.eval-new-models-due` in `## RECURRING` (14-day cadence via `ops/agent/arch-review.py` in `upkeep.sh`, rearm via `arch-review.py eval-done` + `plan-edit.sh rearm W46.eval-new-models-due` after each pass) so it stops re-dispatching continuously between sweeps. After the initial sweep, add genuinely new or substantially revised candidates and check what it would take to run them. Use the sweep inventory and prior measurements to avoid duplicate runs. For each promoted route, run matching settings on the 96 owner pages and 895 public pages wherever both are authorized. Update the measurement card and ArchiveOCRBench.

**Filed by Phase 4 of the processing review (2026-11-06):** confirmations and extensions the rule notes asked for that change no route or default today; each names the note that raised it in `execution-plans/processing-review/13-stage-rules/`.

- [ ] **W46.seg-adapt-second-material — Test per-collection segmenter adaptation on a second material** (lane: segbench) (uses: light) (cluster: colab) (blocked-on: W50.v2-release) — 2.0. On a non-Lincoln pair, use about 200 reviewed training gaps, a separately judged second box including internal starts, and two training seeds. Compare with the best general model available, measure review time saved and lost starts, and implement or document personal adaptation if the benefit transfers. Use the existing private Colab handoff. Agent selects the box pair. Students 3–6 h, owner 0–30 min for unresolved boundary conventions.

- [ ] **W46.seg-free-colab — Make personal adaptation usable on free Colab if demonstrated** (lane: segbench) (uses: light) (blocked-on: W50.v2-release, W46.seg-adapt-second-material) — 2.0. Build a resumable public Lincoln notebook from preparation through training, held-out checks, Mac conversion and import. Have a tester complete it on an actual free-tier allocation. Record assigned GPU, peak memory, wall time, interruption recovery and hands-on time. Document supported configurations and offer the workflow only where proved. One tester 30–60 min hands-on, no new labels.

- [ ] **`W46.seg-enclosure-truth` — the cover-to-enclosure truth, classes A to D [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) — So enclosure handling is scored rather than inferred from two gaps (`10-gap-audit.md`, segmentation paragraph); evaluate the cloud unified-metadata enclosure proposals shipped in `W49.proc-metadata-unified-apply` (2026-12-03) alongside segmentation-time cues.

- [ ] **`W46.seg-mac-8gb` — the 2B beside the app on an 8 GB Mac [S]** (lane: segbench) (uses: light,machine) (blocked-on: W50.v2-release) — Whether the local segmenter fits an 8 GB Mac with the app running; the sheet shows `manual` there until measured.

- [ ] **`W46.ocr-mac-27b` — a 27B-class reader on a 32 and 64 GB Mac [S]** (lane: segbench) (uses: light,machine) (blocked-on: W50.v2-release) — Qwen3.6 27B 4-bit (8-bit at 64 GB) on the 96, both sets, with peak memory and seconds a page, for reading, the dating image pass and trace prompt, and the entity prompt (and check whether a 32/64 GB Mac can revisit the unified metadata call with images or a stronger 27B+ model, since `W49.proc-metadata-unified-mac` kept separate calls on local Macs); fills the upper Mac tiers, which pick from the 16 GB rows until then. Needs hardware the lab lacks (gap audit open question 4; the owner's 32 GB Mac only if necessary).

- [ ] **`W46.layout-by-reader-size` — whole page against regions by reader size and kind [S]** (lane: segbench) (uses: light,paid) (blocked-on: W50.v2-release) — E-layout test 3 on the 96 and L1, L3, L4, order-free scoring (about $0.40 paid arm); settles clippings and periodicals, which read whole today.

- [ ] **`W46.licence-freed-rest` — the licence-freed models W46.licence-freed-sweep did not pilot [S]** (lane: segbench) (uses: light,machine) — Promoted to 1.0 (owner, 2026-12-04). Filed by W46.licence-freed-sweep, 2026-11-18 (`ArchiveProcessor/segbench-results/licence-freed-sweep.md` §"Not run"). LayoutLMv3 as a layout detector: its published head is a detectron2 PubLayNet fine-tune, and detectron2 has no Mac wheel, so pilot it off the Mac on L9 and the 96 against PP-DocLayoutV3 (layout_photo.py). The restorers DE-GAN, DocEnTr and DocDiff, as enh_ocr_input.py arms on the 96 for Apple Vision and one small reader, against raw. More readers on BLN600 (licence_sweep.py bln600, Vision 0.947 on 40 excerpts) if a newspaper reader pick is ever in question. Pilot first; run in full only what could change a pick. Pass 16 (P16-7), 2026-11-18: also the gated YOLOv8s signature detector itself (needs the owner to accept its Hugging Face terms; the Conditional DETR stand-in tied it, 2/45 against 6/45 at IoU 0.5, p 0.27), HunyuanOCR-1.5's 895-page half (the 96 ran, −0.038 behind LightOnOCR-3 4B 8-bit; the both-sets rule wants the half filed), and DocTr++ once its authors publish `DocTrP.pth` (the wrapper in `dewarp_extra_arms.py` is written and untested).

- [ ] **W46.layout-photo-newspapers — Improve photographed newspaper layout and reading** (lane: segbench,processor) (blocked-on: W46.p20-newspaper-scope) (uses: light) (blocked-on: W46.newspaper-photo-truth) — Compare perspective-corrected PP-DocLayoutV3 and DocLayout-YOLO on matched inputs, reading order, omitted text, time and failures. Check the quality warning on actual photographs and coordinate the two existing newspaper-warning app items. Verify on scans as well before changing routing. Implement the winning layout/fallback where supported. The existing reference item keeps the Dec 1 gateway gate. Total owner review for reference and layout 30–60 min, no students required. Pass 20. Use verified pages from the first four in sample order as a failure check. Report how many were kept and give scan evidence separately.

- [ ] **`W46.truth-96-human-keyed` — Transcribe 95 of the 96 OCR benchmark pages independently and settle differences [M-L]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release, W46.truth-96-human-keyed-prep) — Owner, 2026-11-18: two people each transcribe every page from the images, and a third settles their differences. The owner chooses the readers. Share the materials privately with the assigned students under the standing access grant. The comparison will replace an OCR reference drafted by Claude Opus 5.5 and Gemini 3.8 Flash with an independently typed reference for this trial (`ocr-truth-bias.md`). Record before-review agreement and the third reader’s time. Owner, 2026-11-30: exclude p081 from both student assignments and collect no student timing. Preserve partial work, portable backups and difficult-page flags. Report flagged pages separately and compare both references on the same settled pages. Save the settled text as a new reference version alongside the existing one, then rescore the saved OCR outputs with no new model calls. Report the Gemini and Claude score changes first and bring any ranking changes to the owner. Deferred to 2.0 on 2026-11-24. Full preparation moved to 1.1 on 2026-11-28. [Work plan](execution-plans/items/W46.truth-96-human-keyed.md).



- [ ] **`W46.enh-power-run` — the three open OCR-input enhancement cells, on enough pages to settle them [M]** (lane: segbench) (uses: light,machine) (cluster: colab) — Filed by W46.enh-small-reader-power (2026-12-04; `ArchiveProcessor/segbench-results/enh-small-reader-power.md`), promoted to 1.0 with it (owner, 2026-12-04). (1) GCDRNet as OCR input for Qwen3-VL 8B, with DocRes deshadow beside it (E1's other arm), on about 340 original photographs with a reference text: the 63 originals of the 96 plus the public set's photographs if it holds enough, else a new draw, both OCR sets. It is the one small-reader cell where a 1-NES gain is not excluded (originals, answered-both upper end +1.4; 338 pages at the measured spread). Read with the app's laptop route (MLX 4-bit, 4,096-token cap, one re-read on a loop) or the server build, and say which. (2) Apple Vision on macOS 27.2 with DocRes appearance and deshadow on more glare pages, chosen by a measured image signal rather than the kappa-0.24 glare tag (CAP-1), with a reference text; the 6-page lead was +10.2 NES (+0.6 to +25.6, p 0.129) on 26.6. (3) The 4 owner pages of text Vision reads under 20 words (W46.ocr-vision-unfiltered: 3 of the 19 replaced, 1 of 181 drawn), every arm, Vision's words read. DocRes runs on Colab: size-and-necessity review in the item notes and a $0 dry run first. A gateway reference text for new pages (Gemini 3.7 Flash first) is real money under the $7 rule. **Owner, 2026-11-19 (call 15):** DocRes cleaning on glare pages stays at nice-to-have; when the larger glare test has figures, ask him again whether to offer it (call 13).

- [ ] **`W46.marks-truth-independent` — an independent marks truth and a boxes test [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release, W46.marks-sampling-support) — A second owner draw of pages the pre-flag did not choose (MRK-1), the 8 excluded core pages resolved, and a test of a VLM that returns boxes with its text against the owner's mark boxes; any detector ranking waits on it.

- [ ] **`W46.capture-warning` — a capture warning calibrated on real captures [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) — Real phone captures with known truth (L-capture test 10, about 40 minutes of the owner's time, or SmartDoc-QA), sharpness in Vision word boxes with a held-out cut; intermediate ladder rungs for a pixel floor and the framing check (quad against raw; 20 capture tags spot-checked) folded in. Gates any live warning in the companions. **Owner, 2026-11-19 (call 15):** "Keep this in Nice to Have." Moved to 2.0 (2026-11-24). When the warning is calibrated, ask him again whether to offer it (call 13).
- [ ] **`W46.kinds-mixed-truth` — a body-text truth on mixed pages, and the document prior [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) — A body-text score on mixed pages drawn at random under the owner's cut, not by a pre-flag (an owner sheet); and whether a document prior fixes any of the 16 under-floor minority pages.
- [ ] **`W47.wh-seg-kit-c3-teacher-v2` — Consider a stronger paid cloud or next-gen open `c3` teacher for Mac 2B re-distillation [M]** (lane: segbench) (uses: light,paid) (blocked-on: W47.wh-seg-kit-c3) — **2026-12-04 session 1:** waits for the Qwen3.6-distilled 2B it must beat; evidence and next steps in [notes](execution-plans/items/W47.wh-seg-kit-c3-teacher-v2.md). **Promoted to 1.0 (owner, 2026-12-04; originally deferred to 2.0 on 2026-12-03):** `W47.wh-seg-kit-c3` proceeded with `Qwen3.6 27B FP8` on Colab (`$0`, Sasha `86.9%` vs. `89.7%` bar, IllustratedReview `89.7%`, SC0122 `98.4%`, `91.9%` pooled). Evaluate whether re-relabelling the 6,000-window training set with a stronger teacher (e.g., Gemini 3.7 on Stanford gateway ~$67, GLM-5.3 Flash ~$20 if external upload is approved, or a newer open VLM clearing Sasha ≥89.7%) meaningfully improves handwritten retention and student accuracy beyond the Qwen3.6-distilled 2B.
