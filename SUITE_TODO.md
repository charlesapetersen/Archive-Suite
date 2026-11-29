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
- `parallel-workers/` — **PLANNED 2026-10-05 (W35, the daemon)**: several sessions at once, sized from the usage
  readings so the five-hour windows are used; claims, a heavy-work lock, per-lane workers, pace rule. `00-plan.md`.
- `benchmark-corpus/` — **PLANNED 2026-10-16 (W43, Archive Processor's OCR bench)**: a broader truth set — fifteen
  strata of public page-level ground truth (Latin-script hands, print and newspapers from 1500 to 1950, plus Arabic,
  Cyrillic, Greek, Hebrew, Chinese and Devanagari) on top of the frozen 96, sized from the panel's variance, with
  sources, licences, scorer changes and cost. `00-plan.md`; waits on `W43.corpus-plan-owner-ok`.
- `processing-review/` — **REVIEW DONE 2026-11-06 (W46, Archive Processor; planned 2026-10-20)**: segmentation, dating, OCR,
  enhancement, layout, text placement, marks, entities, kinds, capture and the training kit reviewed against the
  literature and the current models, measured in Phase 3 (74 items plus the measurement audit's), and decided in Phase
  4 as the rules the settings layer applies: `13-stage-rules/` (one note per stage, the table schema, the owner's calls,
  the solver's test cases). `00-plan.md`; `STATE.md`. Kept until the settings build ships, as its source; delete then.
- `integration/` — **APPROVED 2026-10-14 (W42.int, the suite)**: Vision OCR's engine inside Archive Processor. Stages 1-3,
  5 and 7 filed 2026-11-06 in §"Vision OCR's engine"; stages 4 and 6 replaced by §"The settings layer — W46.settings".
- `reader-owner-notes-2026-11-10.md` — **FILED 2026-11-10 (Archive Reader, with Processor and suite items)**: the owner's fifteen points from using the Reader on the full corpus, read and measured, their shared causes, and which item answers which; items in §"Archive Reader at corpus size, and the owner's notes of 2026-11-10".
- `containers/` — **APPROVED 2026-10-21 (W47, all three apps)**: repository, collection, accession, series, box and
  folder for every item, from label photos or a labelled folder tree, edited in the Reader. `00-plan.md`; items in
  §"Archival containers — W47".
- `segmentation/` — **PLANNED 2026-10-05 (W36, Archive Processor)**: a bake-off of automatic segmentation methods
  (frontier models over page windows, a second model as voter, on-device feature and vision models, agreement plus
  review) on the owner's ground truth, the owner's decision, then a build only if usable. `00-plan.md`; the first early read (W36.seg-window) is `03-early-read.md`.
- `verification-phase/` — **APPROVED 2026-10-04 (W40, all three apps + both companions)**: the phase after the
  build queue — honest gates, the iPhone companion revived, feature ledgers that replace checkboxes as the
  measure of done, end-to-end rehearsals on copies of real material, tool-based bug finders, the owner's guided
  sessions, then a release candidate. `00-owner-plan.md` (owner-facing) + `01-daemon-plan.md` (daemon detail).
- `v1-release-readiness.md` — **APPROVED 2026-11-28 (`W50.rc`, all three apps + both companions)**: release-readiness
  plan to take Archive Suite from the end of the 1.1 queue to a public **1.0.0** release — Apple Developer Program
  notarization + TestFlight, signed Android Release APK, clean-VM Release DMG smoke test, post-1.1 full re-verification
  and ledger reconciliation, doc/onboarding sync, lightweight update check, Closed Beta (`1.0.0-beta.1` → `1.0.0-rc.N`)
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
- `personal-repository-migration-kit.md` — **PLANNED 2026-11-27 (`W49.personal-repository-migration-kit`, 2.0 / `W50.v2-release`)**: reusable six-stage kit (offline read-only inventory → pre-flight disclosed & SHA-256-pinned LLM or offline-template mapping proposal → deterministic dry-run + review sheet → journaled import into a separate derived copy reusing `CataloguePairFiler` & `Preservation/` → independent verification → container generation) with open owner choices in §8.
- `footnote-links-research.md` — **RESEARCHED 2026-11-27 (`W49.proc-footnote-links`, 2.0 / `W50.v2-release`, no build)**: marker/note detection via `VNRecognizedText.boundingBox(for:)`, deterministic same-page pairing vs optional single text-only `LLMTextClient` monograph endnote alignment behind a strict monotonic abstention verifier, shared `qpdf --update-from-json` `/Link` plumbing (`Annotations.swift`, `JBIG2.setOutline`, `SearchableArchival` PDF/A-2b `/F 4` + `/NM` ownership), Archive Reader single-page-slice click handling, and 4-option owner decision in §5.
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

## Archive Notes — DEVONthink import (owner, 2026-07-17)

> ## ⏸ ON HOLD — owner directive, 2026-08-01. PLANS RETAINED IN FULL.
> *"Retain all work plans related to devonthink import but put that work on hold. We don't want to do that
> until we're happy with the basic structure of Notes as an app."*
>
> - **Do not start, advance, or scope this**, and **never mirror it into `.maintenance/AUTONOMOUS_PLAN.md`'s
>   WORK QUEUE** — as of 2026-08-01 "devonthink" appears zero times in that file, which is deliberate, so
>   `next-queue-item.sh` can never offer it. Do not put it in the plan's HOLD QUEUE either: it is not awaiting
>   an owner *gate*, it is out of scope until a qualitative bar is met.
> - **`execution-plans/devonthink-import.md` is RETAINED** — an **explicit exception** to this file's own
>   "delete a shipped `execution-plans/` plan" convention (see §Docs & backlog convention in `CLAUDE.md`). Do
>   not delete it, do not move it to `old/`, do not summarise-and-delete. The planning work keeps its value.
> - **The gate is the owner's alone and is qualitative** — "when we're happy with the basic structure of Notes
>   as an app." Never infer it has been met from a green suite, a drained queue, or a passing review.
> - **Why the ordering matters:** Notes currently holds only test material, so restructuring it is free *right
>   now* — and stops being free the moment 7.5 GB of real research lands in it. Importing into a shape that
>   later changes means doing the import twice.

- [ ] **Import the personal DEVONthink database into Archive Notes** (lane: notes) (uses: build) ⏸ **ON HOLD (owner, 2026-08-01 — see the
  block above; plans retained, do not progress)** — plan
  `execution-plans/devonthink-import.md` (PLANNING). Losslessly migrate the owner's ~7.5 GB DEVONthink 3
  "Meritocracy Project" DB (`~/Desktop/Scholarship/1000 Research Database.dtBase2`; ~40k notes+excerpts) into
  Archive Notes: 3-stage offline pipeline (JXA extract →
  frozen JSON manifest → pure transform → materialize a **fresh** store) + a stop-on-flag reconciliation
  gate. Delivers net-new Notes features (multi-date primary+additional with per-date timeline rows;
  Related-notes section) and a deletable import toolchain. **Owner prerequisites (§8):** a Reader root over
  `~/Desktop/Google Drive/Archival Photos/`, a copy of the `.dtBase2`, a fresh output store; resolve §9 open
  decisions. Next step = **DTI-0 spike & ground-truth** on a DB copy. | HIGH risk · Tier-2 · **needs:** owner
  + corpus-safety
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

- [ ] **`W46.measure-review` — the standing measurement review: read the new results, refute-check, rework the queue, re-arm [M · standing]** (lane: segbench) (uses: light) (effort: xhigh) (blocked-on: W46.measure-review-due) — Owner, 2026-10-30: after W47.item-fields-truth scored the app against a weak model-built truth, a standing review on the strongest model. The Agent Manager registry sets the lead model for each agent. Standing, never ticked. ops/agent/measure-review.py (the upkeep hook) ticks W46.measure-review-due in ## RECURRING after 12 items finish with a result, not counting the review's own corrections (owner, 2026-11-11; it was 8 items from 2026-11-04, and 8 result commits or a week with one before that); the session follows ops/autonomous/README.md §"The measurement review" (status and cards, the six flaw classes, an independent refute-check, a dated note under execution-plans/processing-review/measure-reviews/, the queue reworked through plan-edit.sh with SUITE_TODO in step, owner sheets as gates, retirements and nice-to-have moves asked in the Daemon Report), then measure-review.py done <sha> and plan-edit.sh rearm W46.measure-review-due. Why: execution-plans/processing-review/11-measurement-audit.md.
  Latest pass: [pass 19, 2026-11-28](execution-plans/processing-review/measure-reviews/2026-11-28.md), through f4e010ed. Twelve finished items opened the gate. Seven independently checked corrections, including three prerequisites for the unified metadata comparison. Review spend $0.

- [ ] **W46.p19-date-image-design — Define the paired dating-image test and verify the lead-trial estimate [S]** (lane: segbench) (uses: light) — Measurement review 2026-11-28 pass 19, P19-3, baseline f4e010ed. At metadata-unified.md and date-image.md distinguish quoted tagged year, assigned date, and independently read page year. Withdraw the population estimate. Retain the ABBYY-selected 122 as a diagnostic, specify matched image/no-image comparisons on the actual reader trigger including false years, and report any missing independent evidence. Update paid-runs-deferred.md and the lead trial design with a per-arm cap calculation, actual eligible relay models/rates when available, existing spend and the $7 stop. Identify any arm that needs a separately approved destination or cost. Design and stored aggregates only, $0.
- [ ] **W46.p19-label-evidence — Count label suggestions by marker type and qualify the switching time [S]** (lane: segbench) (uses: light) — Measurement review 2026-11-28 pass 19, P19-4, baseline f4e010ed. At ct_gemma_request_verify.py::score/field_table and the container report generators, apply the app field eligibility per box/folder and show distinct labels, repeated turns, written values and blank false fills. Use the committed aggregates where sufficient; mark the other cells unavailable unless the local scorer can export counts. Keep extracted values private. Reconcile generated reports, bench and Known Issues with the mlx-vlm preset decision and Finish batching. Distinguish the 4B external timing and raw-reader wins from measured app proposals. Existing results only, $0.
- [ ] **W46.p19-ocr-denominators — Correct whole-collection timing projections and benchmark denominators [S]** (lane: segbench) (uses: light) — Measurement review 2026-11-28 pass 19, P19-5, baseline f4e010ed. In ocr_gemma3_report.py and the Mac-local benchmark report generator, project serial batch time from summed attempt durations and counts for the same mix. Preserve p50 latency and label the 91 matched public Vision pages separately from the unread 229. Correct the Qwen3-VL 8B projection and the Sonnet 99-image input-price basis in the ArchiveOCRBench chart introduction, and regenerate their committed consumers. No model rerun, $0.
- [ ] **W46.p19-churro-scope — Update the CHURRO comparison and Settings overlap note [S]** (lane: segbench,processor) (uses: light,build) — Measurement review 2026-11-28 pass 19, P19-6, baseline f4e010ed. At settings_routes.py and the reading-stage and specialists reports, carry the completed hash comparison through the generated tables. Separate test-image matches, source sharing, unknown training membership, and truth authorship. Give N6 scores on all 40 and the remaining 32, measured and listed runners-up, and L2 Bentham support. Preserve the research-only and single-collection qualifications. Add measurement cards to the specialists and November model-sweep summaries and verify the generated consumers. Existing results only, $0.
- [ ] **W46.p19-marks-agreement — Measure coverage of the agreement labels used to train the marks detector [S]** (lane: segbench) (uses: light) — Measurement review 2026-11-28 pass 19, P19-7, baseline f4e010ed. At marks_detect_own_pack.py::audit_core_misses/build_pack, distinguish union coverage and agreed-box precision from one-to-one coverage of known marks. Report mark and page denominators, rough drafter-seeded truth, unmatched boxes on retained positives, unverified negatives, and actual train/validation class support where recoverable. Correct causal claims in the report and its source. Keep the measured detector gains and the existing 2.0 gate for independent truth. Aggregate-only output, no retraining or new sheet, $0.








- [ ] **W46.ocr-family-coverage-rerun — DeepSeek-OCR-2 and MinerU2.5-Pro on both sets, on vLLM's v1 runner [S]** (lane: segbench) (uses: light) (cluster: sherlock) — Split from W46.ocr-family-coverage (2026-11-26): both failed at engine load in Sherlock batch 20261117-214529 (jobs 52765255, 52765258; their 96 jobs cancelled) because vLLM 0.31's v2 model runner refuses their v1 logits processors. The kit now sets `VLLM_USE_V2_MODEL_RUNNER=0` for such routes (family_run.py `v1_runner`, tested). Pack only these two keys with `sherlock/family-coverage/pack.sh` into a new root (weights are already in the setup's `$HF_HOME` on Sherlock scratch, so setup should only check them), write the size review in `execution-plans/items/<TAG>.md` (two models, the 895 and the 96, about 2 GPU-hours expected from the four completed runs' 0.6-1.1 h per 991 pages), hand over, then score as `segbench-results/bench-corpus/family-coverage-20261126.md` §Reproduce and add their rows. If the v1 runner is gone from vLLM 0.31 too (the pilot fails at load again), pin the container's vLLM to the recipe's version for these two routes. Notes: `execution-plans/items/W46.ocr-family-coverage-rerun.md` (Mac side done 2026-11-26, held for the owner's batch).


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
- [ ] **`W46.gateway-gpt-claude-readers` — GPT and Claude readers through the gateway on both sets [S-M]** (lane: segbench) (uses: light,paid) (blocked-on: W46.gateway-budget-reset) — Owner review of the pipeline doc, 2026-11-17: GPT was read only through OpenRouter on the 96 (Luna 93.56, 5.4 Mini 94.81) and neither family has a public-set figure. List the gateway's current models first; run the strongest GPT and Claude readers on the 96 and the 895 (forms stratum L4 included) through the gateway key; give the ChatGPT plan its reading row. The $7 rule applies. **1.0 on Dec 1 (`W46.gateway-budget-reset`, owner, 2026-11-24).**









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

- [ ] **W49.proc-metadata-consolidate-lead — The unified metadata call on the lead cloud models, with the Sherlock fold and the VLM-reader image-pass test [S-M]** (lane: segbench) (uses: light,paid) (blocked-on: W46.gateway-budget-reset, W46.p19-metadata-baseline, W46.p19-metadata-truth, W46.p19-date-image-design) — Filed by W49.proc-metadata-consolidate, 2026-11-24. The Gemini 3.8 Flash arm (`segbench-results/metadata-unified.md`) ran on the personal key; the owner's lead models (Claude Fable, GPT-6.2 Astra) need the gateway, whose budget resets on 1 Dec. Compare the strongest eligible Claude and GPT routes on the existing text-only and 1,600 px image arms. Use city then state or country for sending place, test title, byline and publication date, and use the intended text windows. Preserve a separate identity for each historical and revised request. Apply pass 19’s app-matched comparators, per-field reference checks, and eligible-fill outcomes. Confirm route authorization, actual prices and cumulative caps before any calls. Fold the Sherlock Qwen3.6 27B replies when the owner's session returns them (`metadata_unified.py collect`). For the VLM-reader question, keep the 122 historical documents as a diagnostic and use the paired, trigger-matched design from W46.p19-date-image-design for any deployment claim. Report any unmeasured arms or fields explicitly in the go/no-go for W49.proc-metadata-unified-apply. The proposed 299-document arms depend on verified costs within the existing $7 rule.
- [ ] **W49.proc-metadata-unified-apply — One post-OCR metadata call in the Processor [M · Tier-2]** (lane: processor) (uses: build,vm) (blocked-on: W49.proc-metadata-consolidate-lead) — Filed by W49.proc-metadata-consolidate, 2026-11-24: implementation follows a positive decision from the lead trial on eligible sender, recipient and final dates against the shipped paths, title/byline/publication date on the image arm, and measured costs and latency for comparable calls (pass 19, P19-1 to P19-3). One call after OCR, with the page images, in place of the tagging, trace, entity and item-field calls: `metadata_unified.PROMPT` with the place-format rule; **head + tail text window on cloud routes (owner, 2026-11-25): when document text exceeds 8,000 characters, send the first 6,000 + last 2,000 characters (with a clear omission marker) instead of truncating at 8,000, so signatures on 5+ page letters are not cut off**; the reply's quotes through the existing evidence checks (`EntityExtractor.evidence`, `DateRoute.evidenceCheck`); `ItemFieldPolicy`'s fill verdicts and `EntityRunPolicy` applied to the one reply; the enclosure proposal (`announces`, `sent_with_previous` with its quote) written on every reading route, which closes the W37.dual-date limitation (`ArchiveProcessor/KNOWN_ISSUES.md`); the collection's numeric date-order setting (W49.proc-pipeline-prune-apply, point 5) for all-numeric dates; the same call on the local route (the Sherlock 27B row says whether the open model holds up). `prompts.md` gains the call and retires §5, §8, §9's trace and §10; `scripts/test-date-route.sh`'s cases move to the new call.
- [ ] **W49.proc-remove-segment-json — Remove `enableSegmentJSON` and the legacy segment JSON sidecar writer [M · Tier-2]** (lane: processor) (uses: build,vm) (blocked-on: W49.storage-notes-zotero, W49.proc-local-names-catalogue, W49.proc-settings-docs-tests-cleanup) — Owner, 2026-11-25 walkthrough (no production material, no backward compatibility needed). Once Notes/Zotero reads source names from the catalogue record (`W49.storage-notes-zotero`) and OCR-only runs keep no separate name list (`W49.proc-local-names-catalogue`, owner 2026-11-27: the sidecar's role-less mentions go with it), nothing in the Suite uses the legacy `.json` segment sidecar. Delete `DefaultsKeys.enableSegmentJSON`, its `ResolvedRunConfig` / Settings Advanced control, `SegmentJSONBuilder` and all sidecar write/read call sites across Processor, Reader, Notes and ArchiveCore (plus pre-OCRed sidecar-only paths), update `SPEC/`, `KNOWN_ISSUES.md` (close the "segment JSON sidecars are off by default" limitation) and tests/contracts. No migration: nothing to migrate (owner, 2026-08-01). Tier-2: clean Debug builds across all three apps, `ArchiveCore` tests, Processor headless drivers and VM Settings UI tests.
- [ ] **W49.proc-arch-review — Standing delta architecture and anti-drift review for Processor [S-M · standing]** (lane: processor) (uses: light) (agents: claude, codex) (blocked-on: W49.proc-arch-review-due) — Owner, 2026-11-24. Standing delta-only review on lead model (Claude Fable or GPT-6.2 Astra), modeled on `W46.measure-review` (never whole-project `lean-review` fan-outs, which stay paused). Triggered via `## RECURRING` every ~10–12 completed Processor code items and at milestone gates (including Gate B right before `W40.g3`). Reviews only commits since last review SHA against 5 failure classes: (1) multi-path drift across fresh/resume/batch/Live Capture, (2) uncoordinated local-model subprocesses or >10 GB memory regressions, (3) additive-only UI bolted beside legacy controls, (4) new inline `#if DEBUG` `*TestDriver.swift` files in the app target, (5) silent failure swallowing. Files focused follow-ups and rearms `W49.proc-arch-review-due`. **Last reviewed: `6ddcfa68` (Gate B, W49.proc-arch-review-gate-b, 2026-11-26); the next pass reviews `6ddcfa68..HEAD`.**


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

- [ ] **`W47.wh-seg-magazine` — the magazine figure for the older prompts and the students, made a fair comparison [S]** (lane: segbench) (uses: light,paid) (blocked-on: W46.nice-to-have, W46.gateway-budget-reset) — **Waits on the Dec 1 gateway reset (`W46.gateway-budget-reset`, preserved when `W46.nice-to-have` opened 2026-11-28): checkpoint 1 (94349c44) hit the spent November budget, and its two models have no other route.** Owner, 2026-11-19 (call 15): ask again after the named work. Run c1 with the article-within-issue rule through the gateway (W46.gateway-models-ok is answered), priced first under the $7 rule, and score it on the magazine box; for the students, name a magazine box they were not trained on or say that none exists and what building one takes (`07-segmentation.md` l.69-78). It ends by asking the owner in the Daemon Report (needs you) with the new figures and what the user would gain or lose (call 13); nothing is released or withheld by the item itself.

## Processor local OCR setup


## Known limits are queued, accepted or asked (owner, 2026-11-19)

Owner, 2026-11-19 walkthrough: the Luna label cost sat in ArchiveProcessor/KNOWN_ISSUES.md with no item, found only
because the owner asked. "It's important to not just let problems like this accumulate." The rule is in CLAUDE.md,
"Definition of done": every KNOWN_ISSUES bullet carries a disposition, `(queued: TAG)`, `(accepted: reason)` or
`(asked: GATE)`.

- [ ] **`W49.proc-chatgpt-real-signin` — the ChatGPT plan route checked against OpenAI's real servers [S]** (lane: processor) (uses: build) (blocked-on: W49.proc-chatgpt-real-signin-owner-ok) — The route is proven only against an in-process fake. With the owner signed in once with a real ChatGPT account, run one real segmentation window and check inline `input_image` parts are accepted (else `subscription_sharing_unsupported_capability`), `reasoning.effort` is accepted, and the client id behaves when a different account signs in after sign-out; fix what fails. Covers §W36.seg-opt-siwc "Built and tested against a fake only". Filed by W49.ki-audit-processor. **Owner, 2026-11-19 walkthrough: yes, he will sign in once after the plan's weekly reset on Sat 21 Nov 13:25 (call 19). It is the Processor's own Sign in with ChatGPT; the Codex login does not carry over. Held in the plan until he has signed in.**
- [ ] **W49.corpus-adoption-owner-review — the owner reviews the adoption pilot [S]** (lane: suite) (uses: build) (blocked-on: W49.storage-pilot, W49.adoption-nbsp-pairing) — Filed by W49.corpus-adoption-tool, 2026-11-27. Owner call 31 asked for an owner review of a pilot before the real archive is adopted. Once `W49.storage-pilot` has run the adoption tool (`SPEC/adoption.md`) on representative scratch copies, build an owner sheet (root CLAUDE.md sheet rules: notes, unasked fields, upright pages) from its manifest and reports. It shows the proposed facts with their evidence, the review groups and their counts, and the time a whole-archive run would take. Two choices go in the sheet: which old tag spellings the grammar leaves as subjects and how to map them, and whether a label photo with no original may be read from its PDF's first page. The real-archive run that follows needs the owner's approval (a write outside scratch is owner-gated).
- [ ] **W49.corpus-legacy-retire — retire the apps' legacy archive paths once the archive is adopted [M · Tier-2]** (lane: suite) (uses: build,vm) (blocked-on: W49.corpus-adoption-owner-review) — Filed by W49.corpus-adoption-tool, 2026-11-27 (owner call 31: put the legacy conventions in the adoption tool, then retire them from the apps). Wait until the owner has adopted the real archive. Then remove the Reader's Red Means Box, Purple Means Folder prompt and root preset, the named `Archival Photos` / `Archival Photos JPEGS` lookups in Reader and Notes, and Processor's Tools ▸ Read Box and Folder Labels. Keep the general paths named in the [audit](old/W49.corpus-specific-audit-20261121.md): folder maps, trusted OCR reuse, capture-time label reading and explicit original links. Update `SPEC/tag-format.md` and `SPEC/containers.md` in the same change.
- [ ] **`W49.proc-glyphless-font-measure` — measure a glyphless fixed-pitch text layer against the current one in PDFKit [S]** (lane: processor) (uses: build) (blocked-on: W50.v2-release) — Owner, 2026-11-19 walkthrough of 21:58 (call 23), from Vision OCR's FEATURES.md 'A glyphless font and a second knob for the text layer' (costed 2026-08-16): build one fixture both ways and score extraction in PDFKit (Preview, Quick Look, Spotlight) with the engine's width and weld scores; only if it wins, ask the owner about the full package (embedded CID font, width by horizontal scale, no vertical squash, the invariant-3 campaign).
- [ ] **`W49.proc-intel-compression` — the compression tools built for Intel Macs too, and the Apple-silicon-only downloads hidden there [S]** (lane: processor) (uses: build) (blocked-on: W50.v2-release) — Owner, 2026-11-19 (call 22, the accepted-issues sheet's second round; `execution-plans/processing-review/17b-accepted-review-round2.json` entry `p-intel-tools`, answers in `answers/17b-accepted-review-round2-answers-20261119.json`): both, behind nice-to-have (his note: "Put this behind Nice to Have"; moved to 2.0, 2026-11-28). No app code: install jbig2enc and qpdf with an Intel Homebrew under Rosetta, lipo each tool and library with its arm64 twin, teach bundle-compression-tools.py to do it (handle mismatched library versions), test the x86_64 slices under Rosetta; hide the handwriting, newspaper-layout and local-model downloads on Intel with a line saying why.
- [ ] **`W49.proc-read-flag-newspaper-app` — the read-poorly flag on newspaper pages read in regions [S]** (lane: processor) (uses: build,machine) (blocked-on: W46.p18-newspaper-flag-counts, W46.nice-to-have, W46.newspaper-photo-truth) — **Deferred to 1.1 (owner, 2026-11-24, `W49.proc-pipeline-prune-ok`):** wait until photographed newspapers (`W46.newspaper-photo-truth`) are calibrated too. W49.proc-read-flag-newspaper's app half (`ArchiveProcessor/segbench-results/post-read-flag-newspaper.md`). For a page read in regions, Vision reads each image the plan hands the reader (regions, then outside crops), their texts are joined in that order and compared with the reading by `ReadQualityDisagreement.similarity`; flag at 0.45 or more, one cut for every reader but Vision (pooled over 27 region readers on the 15 L9 scans; a system left out of the fit held 6% at the lower fitted cut). The run summary says "15 scanned newspaper pages, 14 from one collection". First check the cut on the app's own masked crops: dump the 15 L9 plans (`layout_partition_plans.sh`), read their images with Vision and score the cached PaddleOCR-VL partition reads (`layout-partition-score/reads/partition`) as `post_read_flag_newspaper.py` does; if the good ones go over 5% there, report it rather than ship. Measure the time Vision adds a page. Pass 18: give scan-only evidence (14 of 15 from one collection), distinguish photographed pages whose false-alarm rate is unknown, and use the eligible-region baseline from W46.p18-newspaper-flag-counts.
- [ ] **`W49.proc-read-flag-newspaper-whole-app` — the read-poorly flag on newspaper scans read whole, against Vision on 3 x 3 tiles [S]** (lane: processor) (uses: build,machine) (blocked-on: W46.p18-newspaper-flag-counts, W46.nice-to-have, W46.newspaper-photo-truth) — **Deferred to 1.1 (owner, 2026-11-24, `W49.proc-pipeline-prune-ok`):** wait until photographed newspapers (`W46.newspaper-photo-truth`) are calibrated too. W49.proc-read-flag-newspaper-whole's app half (`ArchiveProcessor/segbench-results/post-read-flag-newspaper-whole.md`). For a newspaper page read whole (Qwen3.6 27B always; any reader when the layout model is missing, the detector fails or the kind is uncertain), cut the image into 3 x 3 equal tiles, read each with Vision, join the lines and compare with the reading by NewsBench's bag-of-words F1 (risk 1 - F1); flag at 0.20 or more, one cut for every reader, in place of the reader's whole-page cut on those pages (pooled over 12 whole-page readers on the 15 L9 scans: 0/53 good flagged, 104/109 answered poor caught; refitting by page and by system tests the fitting procedure, with the 0.20 cutoff selected on these scans). Port the bag-of-words F1 into Swift with a parity test against `ocr_scorers.newsbench`. First check the cut on the image the app hands Vision (it may be downscaled from the frozen original); if good readings go over 5% there, report it rather than ship. Measure the time it adds a page (about 2 s on the bench). The run summary says "15 scanned newspaper pages, 14 from one collection". Pass 18: check the designated Qwen3.6 27B reader explicitly against the tile partner, first using any existing matched reads with the endpoint and image preparation identified. Report the per-reader false alarms and misses, the number of scorable pages and any route mismatch. If matched deployed-route evidence is unavailable, say so and report the unresolved check before claiming calibration for that reader. Gemini’s three pages and the 27B’s separate FarmShare truth score cannot establish it. Distinguish photographed newspapers, whose rate is unknown. This condition authorizes no new uploads or paid calls.
- [ ] **`W49.zotero-library-sweep` — the Zotero library re-OCR sweep, moved from Vision OCR [M]** (lane: processor) (uses: light,machine) (blocked-on: W50.v2-release) — Owner, 2026-11-20 walkthrough of 06:07 (call 24; moved to 2.0, 2026-11-28): move it here from Vision OCR's TODO.md §2 "The Zotero library sweep" (step 1 surveyed 15,901 attachments on 2026-08-13; superseded, re-run needed). Re-run the read-only survey with the Processor's own classifier, report which scans are worth re-OCRing and the space and time, and ask the owner before anything is written. The library is read-only to the survey.
- [ ] **W49.storage-spotlight — Decide and verify optional Spotlight publishing [M · Tier-2]** (lane: suite) (uses: build) (blocked-on: W49.storage-notes-zotero, W49.storage-spotlight-owner-ok) — Ask about publishing defaults and archive privacy before changing behavior. Verify any approved backfill, rebuild, cleanup and result opening. Cover all four Finder/Spotlight combinations if both are adopted. [Design](execution-plans/storage-simplify.md).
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

- [ ] **`W40.i4` — real-iPhone pass on the owner's phone — OWNER** (lane: processor) (uses: light) (blocked-on: W40.i5, W40.i5-usb). Owner, 2026-10-29: paused before pairing; it waited for the USB route. Pack refreshed by `W40.i5-usb` 2026-10-31 (`verification/sessions/iphone-1.md`: cable first, a command-line install, two parts that may be on different days). Part A run 2026-10-31 (`iphone-1-returned.md`); its fixes shipped 2026-11-01, and the pack was refreshed for Part B on 2026-11-06 (judged time; reinstall the app first). Part B ready to run. Detail: `execution-plans/verification-phase/01-daemon-plan.md` and `00-owner-plan.md` §Decisions.
- [ ] **`W40.fix-processor-accounts-keychain-prompts` — Opening Settings ▸ Accounts triggers 5 Keychain password prompts [S · S2]** (lane: processor) (uses: build,vm) — Owner session `processor-1` (2026-11-28, `verification/sessions/processor-1-returned.md` #1). Launch itself had 0 Keychain prompts, but clicking the **Accounts** tab in Settings triggered 5 password prompts. Audit every Keychain read performed when the Accounts tab appears and defer secret reads until the user explicitly inspects, tests, or edits a credential (matching `W40.fix-processor-keychain-prompts`). Add a regression test verifying Accounts tab appearance reads no secret Keychain items.
- [ ] **`W40.fix-processor-undownloaded-local-model-start` — Undownloaded local model allows Start (all pages fail) and OCR Failures page has no Cancel button [S · S2]** (lane: processor) (uses: build,vm) — Owner session `processor-1` (2026-11-28, `verification/sessions/processor-1-returned.md` #20, #21). (1) Selecting an undownloaded local OCR/segmentation model (e.g. small on-device Qwen + GLM) leaves Start enabled and then fails every page; block Start with a clear inline prompt/action to download the missing model first. (2) Add a Cancel button to the **OCR Failures** view/sheet so the user can dismiss it cleanly. Verify in VM UI tests.
- [ ] **`W40.fix-processor-post-intake-advisor-disabled` — Post-intake route/collection sheet disables Save Answers and Apply to this collection [S · S2]** (lane: processor) (uses: build,vm) — Owner session `processor-1` (2026-11-28, `verification/sessions/processor-1-returned.md` #11). After adding a folder tree on a fresh output folder, the post-intake *"Compare routes and trade-offs"* / collection sheet opened with only **Cancel** enabled (**Save Answers** and **Apply to this collection** both grayed out) and an overwhelming amount of text. Fix the enablement logic so valid answers/defaults can be saved and applied, and trim the sheet to concise essentials. Verify in VM UI tests.
- [ ] **`W40.fix-processor-vision-collection-id-block` — Apple Vision blocked on Collection ID with no clear way to turn it off, Newspaper allowance clutter, and broken pre-run estimate [S · S2]** (lane: processor) (uses: build,vm) — Owner session `processor-1` (2026-11-28, `verification/sessions/processor-1-returned.md` #12, #13). (1) With Apple Vision selected, Start is blocked by *"Turn off collection ID to process without LLM judgment"* with no button/link to turn it off — even on nested folder-tree intake where Collection ID is skipped by design. Add a direct one-click toggle/action (and do not block when folder-tree intake already skips Collection ID). (2) Remove the verbose *"Newspaper layout allowance"* text block from the main screen. (3) Hide *"segmentation cost $0"* when segmentation/Collection ID is turned off, and ensure the pre-run time estimate is shown before Start. Verify in VM UI tests.
- [ ] **`W40.fix-processor-settings-reorg-and-search` — Reorganize Settings tabs, prominence, Light mode contrast, Reset clarity, and add search bar [M · S3]** (lane: processor) (uses: build,vm) — Owner session `processor-1` (2026-11-28, `verification/sessions/processor-1-returned.md` #2, #3, #4, #6, #7, #8, #9, #22). (1) Move **Keep pages on this Mac** and **This Mac and How you work** to prominent top-level placement near the presets. (2) Move **Appearance (Light/Dark mode)** into its own **General** or **Appearance** tab and raise **Light mode contrast** (currently reads as mostly white). (3) Move **Local models on this Mac** out of **Accounts** into a models/processing tab. (4) Add a **search bar** to the Settings window. (5) Remove *"You set this on YYYY-MM-DD"* clutter notes, clarify or replace the confusing **Reset** button (unclear what it resets from vs. toggling on/off), and replace the repeated per-model grayed-out explanation under *Keep pages on this Mac* with a single prominent banner/header. Verify in VM UI & contrast tests (light + dark).
- [ ] **`W40.fix-processor-ui-copy-and-text-reduction` — App-wide UI text reduction, visual ratings for local models, and button/label clarity pass [M · S3]** (lane: processor) (uses: build,vm) — Owner session `processor-1` (2026-11-28, `verification/sessions/processor-1-returned.md` #5, #10, #14, #15). (1) Drastically reduce prose in **Compare routes & trade-offs (Advisor)**, **Local models**, and dialogs across Processor (move detailed guides, scoring methodology, and benchmarks to external docs/website); replace verbose local-model descriptions with a simple visual language for size/speed/quality; remove any user-facing *"the owner"* phrasing and never assume users know *"NES"*. (2) Change folder-intake prompt wording from *"Read the folders inside"* to *"Preserve the folder tree"*. (3) Clarify why *"What do these folders name?"* appears when Collection ID is off and replace the confusing **"Start without saving"** button label with plain wording. (4) Clarify or remove the cryptic **"90 degrees"** indicator in the file pane. Verify in VM UI tests.
- [ ] **`W40.fix-processor-main-dropdowns-and-tagging-cleanup` — Remove Copy Source File Tags and reconcile main-window Tagging/Segmentation dropdowns with Settings [S-M · S3]** (lane: processor) (uses: build,vm) — Owner session `processor-1` (2026-11-28, `verification/sessions/processor-1-returned.md` #18, #19). (1) Remove **"Copy Source File Tags"** from Tagging (corpus holdover; owner 2026-11-28). (2) Reconcile the main window's Tagging (*"Automatic (LLM)"* does not say which model) and Segmentation dropdowns with Settings (currently stay active when set to Apple Vision with no local model downloaded) — either remove the duplicate main-window dropdowns so Settings is the single source of truth, or keep them strictly in sync with Settings and show the named model. Verify in VM UI tests.
- [ ] **`W40.fix-processor-flagged-page-actionable` — Poor-OCR post-run flag names the page, offers a fix action, and drops test-methodology prose [S · S3]** (lane: processor) (uses: build,vm) — Owner session `processor-1` (2026-11-28, `verification/sessions/processor-1-returned.md` #17). When Apple Vision flags a page as potentially read poorly after a run, name **which page(s)** were flagged, give the user a direct action to inspect or re-read/fix them, and remove the extraneous explanation of how the Apple Vision test was done. Verify in unit/VM UI tests.
- [ ] **`W40.fix-processor-pdf-write-slowness` — Profile and speed up "Writing the PDFs" stage (and show clear per-file progress) [S · S3]** (lane: processor) (uses: build) — Owner session `processor-1` (2026-11-28, `verification/sessions/processor-1-returned.md` #16). On 8 scratch photos in Task 2, *"Writing the PDFs"* appeared stuck and took a long time (~3 min) before completing. Profile the bottleneck (compression, PDFium, Preservation Copy hashing, or main-actor contention), speed it up where safe, and ensure responsive per-file progress reporting so the UI never looks hung.
- [ ] **`W40.fix-processor-help-and-history-menus` — Expose Handbook, Diagnostics, and Processing/Run History in menus [S · S3]** (lane: processor) (uses: build,vm) — Owner session `processor-1` (2026-11-28, `verification/sessions/processor-1-returned.md` #23). In Task 6, neither **Handbook** nor **Run History** appeared in the Help menu, and **Processing History** was not visible anywhere. Wire **Handbook**, **Diagnostics**, and **Processing History** cleanly into the Help/Window menus and verify their presence in VM UI tests.
- [ ] **`W40.fix-processor-codex-cli-detect` — Detect Codex CLI bundled inside ChatGPT.app during "Detect and Verify" [XS · S3]** (lane: processor) (uses: build) — Owner, 2026-11-28: clicking **Detect and Verify** for the Local Agent CLI reports *"OpenAI Codex CLI wasn't found"* when Codex is installed via the ChatGPT macOS desktop app rather than on `PATH`. Add `/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex` (matching Agent Manager's `CODEX_APP_CLI`) to Processor's Codex CLI search paths and unit-test discovery.
- [ ] **`W40.fix-processor-codex-cli-segmentation` — Add Codex CLI (`codex exec`) transport for ChatGPT document-break segmentation [S-M · S3]** (lane: processor) (uses: build,vm) (blocked-on: W40.fix-processor-codex-cli-detect) — Owner, 2026-11-28: university/Enterprise ChatGPT workspaces (e.g. Stanford) block OAuth *Sign in with ChatGPT* ("Your organization restricts access to this open-source app"), whereas `codex exec` works on those accounts and `WindowPrompts.swift` (`c1`) was already measured on `codex exec`. Mirror `RunSegmentation.swift`'s `.claudeCLI` route by adding a `.codexCLI` window transport so users with a signed-in Codex CLI can run document-break segmentation (alongside OCR, classification, tagging, and collection ID) entirely through the CLI without an OpenAI API key or OSS OAuth sign-in. Also add a brief note beside *Sign in with ChatGPT* explaining that university/organization workspaces often restrict OSS OAuth sign-in and can use the Codex CLI or an institutional API gateway instead. Unit-test routing/credential checks and verify in Settings UI tests.
- [ ] **`W40.proc-e2e-user-routes-test-suite` — Thorough end-to-end user-route VM testing & UX audit before the next owner walkthrough [M-L · Tier-2]** (lane: processor) (uses: build,vm) (blocked-on: W40.fix-processor-accounts-keychain-prompts, W40.fix-processor-undownloaded-local-model-start, W40.fix-processor-post-intake-advisor-disabled, W40.fix-processor-vision-collection-id-block, W40.fix-processor-settings-reorg-and-search, W40.fix-processor-ui-copy-and-text-reduction, W40.fix-processor-main-dropdowns-and-tagging-cleanup, W40.fix-processor-flagged-page-actionable, W40.fix-processor-pdf-write-slowness, W40.fix-processor-help-and-history-menus) — Owner, 2026-11-28 (after `processor-1` Part 1 surfaced 23 real-user bugs despite 88/88 passing VM UI tests): do not rely on the owner to discover broken user routes. (1) Run **all 20 previously skipped opt-in journey/visual-review tests** in `ArchiveProcessorUITests` in the off-screen VM (zero silent skips) and fix anything they uncover. (2) Add end-to-end VM UI tests exercising **real user routes and dirty-state combinations** without shortcutting via test-only flags: cold launch + clicking every Settings tab (with Keychain-read spy verifying zero secret reads on Accounts tab), Light & Dark appearance + contrast, Settings search, Apple Vision with Collection ID previously enabled, nested folder-tree intake → post-intake sheet (asserting Save/Apply enabled, not just Cancel) → folder-level map → full PDF write & timing/progress check → post-run flagged-page action, flat intake + undownloaded local model (Start blocked + download prompt) + OCR Failures Cancel, main-window vs. Settings state sync, and Help/Window menus (Handbook, Diagnostics, Processing History). (3) Capture and visually inspect screenshots of every visited screen in both Light and Dark mode for text walls, disabled/ambiguous buttons, cryptic labels, and dead ends; file and fix any newly discovered bugs before offering another owner walkthrough. Evidence: `verification/evidence/processor/W40.proc-e2e-user-routes.md`.

- [ ] **`W40.g-sessions` — owner runs the guided sessions — OWNER** (lane: suite) (uses: light) (blocked-on: W40.g1). Detail: `execution-plans/verification-phase/01-daemon-plan.md` and `00-owner-plan.md` §Decisions Before each session is offered, the pack's own item judges whether it is time (§G "Is it time?"); for the Reader that is `W40.g1-refresh`, for Notes `W40.g2`, for Processor + Live Capture `W40.g3`. The first Notes pack, `verification/sessions/notes-1.md` (W40.g2, 2026-11-04), was run and filed on 2026-11-05; the second, `verification/sessions/notes-2.md`, is ready (W40.g2-notes-2, 2026-11-06); the Processor & Live Capture pack, `verification/sessions/processor-1.md`, had Part 1 (Process Files: Tasks 1–3 & 6) run and filed on 2026-11-28 (`verification/sessions/processor-1-returned.md`, 10 `W40.fix-processor-*` items filed), with Live Capture (Tasks 4–5) deferred to 2026-11-29.

- [ ] **`W40.h3` — release candidate — OWNER (Tier-3)** (lane: suite) (uses: build) (blocked-on: W40.h2, W49.proc-pdfium-notices, W50.rc-release-kit, W40.g-sessions, W40.i4). Detail: `execution-plans/verification-phase/01-daemon-plan.md`, `00-owner-plan.md` §Decisions, and `execution-plans/v1-release-readiness.md` (Apple Developer Program notarized `1.0.0-beta.1` DMG + signed Android Release APK + TestFlight iOS companion; owner dogfooding from `/Applications`).
- [ ] **`W40.h4` — owner acceptance pass with the ledgers & Closed Beta → Public 1.0.0 — OWNER** (lane: suite) (uses: light) (blocked-on: W40.h3). Detail: `execution-plans/verification-phase/01-daemon-plan.md`, `00-owner-plan.md` §Decisions, and `execution-plans/v1-release-readiness.md` (owner acceptance with reconciled ledgers, 3–5 historian Closed Beta `1.0.0-beta.1` → `1.0.0-rc.N`, zero open S1/S2, then Public `1.0.0`).
- [ ] **`W40.token-fix` — the token pass's fix session: read the report, fix what it found, re-arm [M · Tier-2 · standing]** (lane: ops) (uses: light) (blocked-on: W40.token-fix-due) — Standing item, never ticked (W40.token-pass, owner 2026-10-28). The weekly pass (`ops/agent/token-audit.py`, run by the upkeep hook) ticks `W40.token-fix-due` in the plan's `## RECURRING` section when an always-loaded file is over its budget or a session figure is 10% or more worse than the last pass; that makes this item runnable. The session reads `$AGENT_STATE/token-audit/latest.md` and fixes what it can in one session: a guide trimmed by hand, with every rule listed before and after and an adversarial reviewer checking that list (a rule may move but never disappear); prompt steps the engine overrides removed; a noisy script given a summary on stdout and its full output in a log; a hook that dumps a large file narrowed. Anything larger than one session is filed as its own item. It re-measures (`token-audit.py sizes` for the files; the next pass measures the sessions) and records the before and after figures in a dated `W40.token-fix-YYYYMMDD` entry appended to `SUITE_TODO_DONE.md`, in the same commit as the fix; the commit subject names `W40.token-fix` standing alone, e.g. `W40.token-fix (2026-11-05)`, because the engine counts progress only by the bare tag. Then, after the push, `ops/autonomous/plan-edit.sh "/Users/cp1/Claude/Archive Suite/.maintenance/AUTONOMOUS_PLAN.md" rearm W40.token-fix-due '<sha>: <result>'`, which makes this item wait again (the next pass reports a gate left ticked). ⛔ Never `complete` it (plan-edit.py refuses) and never move this entry: the plan and this file both keep it open, which is what keeps check-tracker-sync.sh and check-todo-stubs.sh passing.

## Archive Suite 1.0 release readiness — W50.rc (owner, 2026-11-28)

Owner decisions locked 2026-11-28 (plan: `execution-plans/v1-release-readiness.md`): (1) enroll in the Apple Developer Program for Developer ID signing + Apple notarization of the macOS DMG and TestFlight distribution of the iPhone companion; (2) ship both phone companions (signed Android Release APK + iPhone TestFlight) in the first release; (3) run a 3–5 historian Closed Beta (`1.0.0-beta.1` → `1.0.0-rc.N`) after owner dogfooding before Public `1.0.0`; (4) start the public version line at **`1.0.0`** (with a clean, non-destructive plan for the withdrawn historical `suite-v1.0.0`–`suite-v1.2.0` tags). Independent prep items (`W50.rc-known-issues-audit` through `W50.rc-onboarding-sample`) can run now; convergence items (`W50.rc-docs-sync`, `W50.rc-clean-vm-smoke`, `W50.rc-reverify`, `W50.rc-release-kit`) wait on the finite 1.0/Dec-1/1.1 code items.

- [ ] **`W50.rc-known-issues-audit` — fix intermittent Advisor Range contrast failure and audit KNOWN_ISSUES & SUSPECTS [S]** (lane: processor,reader,notes) (uses: build,vm) — Reproduce and fix the intermittent light-mode contrast audit failure on Processor's Advisor Range tab (`W49.proc-audit-range-contrast-intermittent`, cited in `ArchiveProcessor/KNOWN_ISSUES.md` but absent from the queue); clean up stale `(queued: …)` pointers (`W49.proc-gemma-external-switch`, `W49.adoption-nbsp-pairing`, `W49.proc-audit-range-contrast-intermittent`), close already-fixed `S-025` in `verification/SUSPECTS.md`, and verify `lint-known-issues` passes with zero errors across all three apps. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-arch-and-notices` — Release architecture/dylib audit, Apple Silicon guard, and third-party license notices [S]** (lane: processor,suite) (uses: build) — Build all three apps in Release via `release/build-suite-dmg.sh`, verify `lipo -archs` and `otool -L` across all `.app` binaries and bundled tools (`jbig2`, `qpdf`, `libpdfium.a`, dylibs) for zero `/opt/homebrew` or `/usr/local` leaks; add a clear Apple Silicon (M1+) & macOS 14+ guard so Intel Macs cannot silently write uncompressed PDFs or crash (`W49.proc-intel-compression` is 2.0); complete third-party license/notice audit across all three apps and surface notices cleanly inside the bundles. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-android-release` — signed Android Release APK build script and emulator E2E verification [S-M]** (lane: processor) (uses: build) — Add `release/build-android-apk.sh` (signing credentials from env/Keychain, never committed; keystore backup docs; stamps `versionName`/`versionCode` for `1.0.0`) producing `/tmp/ArchiveCapture-<ver>.apk`, verify R8/ProGuard rules, and prove the signed Release APK passes `ArchiveProcessor/scripts/e2e-phone-mac.sh` on the emulator. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-update-check` — lightweight zero-tracking "Check for Updates…" menu item across all three apps [S-M]** (lane: suite) (uses: build,vm) — Add **Check for Updates…** in `ArchiveCoreUI` (wired beside `DiagnosticsCommands` in Processor, Reader, and Notes) querying GitHub Releases for `charlesapetersen/Archive-Suite`, comparing semver including `-beta.N`/`-rc.N` vs `1.0.0`, and opening the release page when newer; unit-test parser/comparator and mocked `URLProtocol` responses, and verify menu wiring and Release sandbox network behavior. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-onboarding-sample` — cold first-run empty-state audit, public-domain sample mini-archive, and 5-minute Quick Start [M]** (lane: suite) (uses: build,vm) — Audit first-run empty states across Processor, Reader, and Notes when starting with zero data (including opening Reader or Notes before Processor) and polish dead ends; assemble a small, verified public-domain sample folder (4–6 historical scans with credits) and `docs/QUICK_START.md` walking a new historian through Processor → Reader → Notes and Live Capture without risking their own files. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-docs-sync` — release documentation sweep removing Finder-tag drift and syncing 1.0 READMEs & Help [S-M]** (lane: docs,suite) (uses: light) (blocked-on: W49.proc-remove-segment-json, W49.visionocrkit-drop-legacy-source, W49.proc-metadata-unified-apply, W40.reader-prose-more, W49.reader-fuzzy-search, W49.notes-editor-constructs, W49.proc-review-undo, W49.proc-resume-later-steps, W49.visionocrkit-swift6-cleanup, W50.rc-arch-and-notices, W50.rc-android-release, W50.rc-ios-release-prep, W50.rc-update-check, W50.rc-onboarding-sample) — Sweep root `README.md`, per-app READMEs (Mac + Android + iOS), and in-app Help/first-launch text to remove obsolete Finder-tag writing/mirroring claims (`W49.storage-finder-drop-mirror`), reflect current 5-tab Settings, local models, Apple Silicon/macOS 14+ requirements, notarized DMG + Android APK + iPhone TestFlight install, honest known limits, and link to `docs/QUICK_START.md`. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-clean-vm-smoke` — clean-machine Release DMG installation and cross-app handoff smoke test in Tart VM [M · Tier-2]** (lane: suite) (uses: build,vm) (blocked-on: W49.proc-remove-segment-json, W49.visionocrkit-drop-legacy-source, W49.proc-metadata-unified-apply, W40.reader-prose-more, W49.reader-fuzzy-search, W49.notes-editor-constructs, W49.proc-review-undo, W49.proc-resume-later-steps, W49.visionocrkit-swift6-cleanup, W50.rc-known-issues-audit, W50.rc-arch-and-notices, W50.rc-update-check, W50.rc-local-seg-gate, W50.rc-onboarding-sample) — Build `/tmp/ArchiveSuite-1.0.0-beta.1.dmg` (Release), mount and drag all three `.app`s into `/Applications` inside a clean Tart VM (no Xcode, no Homebrew, no local signing cert, no pre-seeded caches/symlinks), and verify: sandboxed Release launch with zero `.ips` crashes; bundled `jbig2`/`qpdf`/PDFium + fresh `visionocrkit-models-1` download on sample scans; real Launch Services handoffs from `/Applications` (Reader ↔ Processor Improve OCR, Reader `archivereader://` → Notes → Reader, `archivenotes://`); and Diagnostics / Export Logs / Check for Updates in Release sandbox. Evidence: `verification/evidence/core/W50.rc-clean-vm-smoke.md`. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-reverify` — post-1.1 release-candidate full re-verification and feature-ledger reconciliation [M-L · Tier-2]** (lane: suite) (uses: build,vm) (blocked-on: W49.proc-read-flag-newspaper-app, W49.proc-read-flag-newspaper-whole-app, W50.rc-clean-vm-smoke, W50.rc-android-release, W50.rc-ios-release-prep) — Independent post-1.1 successor to `W40.h2` at RC HEAD: re-run all journeys (`d1`–`d11`, Android Release APK E2E, iOS simulator E2E), full VM UI suites, layout/visual/accessibility sweeps (`e9`–`e13`), TSan/ASan (`e1`), and crash/leak harvest (`e2`); reconcile all four ledgers (`verification/{reader,notes,processor,capture}.md`), re-verifying the 8 stale `broken` rows (`R-12`, `R-13`, `R-16`, `P-17`, `P-23`, `P-39`, `P-48`, `P-50`), clearing `fixed-pending-recheck`, and auditing remaining `unproven` rows before `W40.h4`. Evidence: `verification/evidence/core/W50.rc-reverify.md`. Plan: `execution-plans/v1-release-readiness.md`.
- [ ] **`W50.rc-release-kit` — 1.0 release checklist, checksums script, draft release notes, beta invite, and tag plan [S]** (lane: suite,docs) (uses: light) (blocked-on: W50.rc-docs-sync, W50.rc-reverify) — Deliver `release/RELEASE_CHECKLIST.md` (Developer ID notarization, signed Android APK, TestFlight iOS upload, GitHub Release, post-release `W42.int-s7-standalone`), `release/make-checksums.sh`, draft release notes for `1.0.0-beta.1` and Public `1.0.0`, 1-page Closed Beta tester guide, and non-destructive git tag plan addressing historical withdrawn `suite-v1.0.0`–`suite-v1.2.0` tags cleanly. Plan: `execution-plans/v1-release-readiness.md`.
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

- [ ] **W49.visionocrkit-drop-legacy-source — Drop VisionOCRKit's fallback to the retiring Vision OCR `models-1` release once the owner has published the archives on Archive Suite's `visionocrkit-models-1` [XS]** (lane: processor) (uses: build) (blocked-on: W49.visionocrkit-drop-legacy-source-owner-ok) — filed by W49.visionocrkit-release-paths, 2026-11-27. The owner publishes `runtime.tgz`, `doclayout-yolo.tgz`, `hands.tgz`, `doclayout-yolo-1280.tgz` and `atrium-page-kind.tgz`, byte-identical to Vision OCR's `models-1` (the pinned SHA-256s in `ModelDownloads.Plan` must match), as release `visionocrkit-models-1` on `charlesapetersen/Archive-Suite`. Then: check each asset's size and hash against `ModelDownloads`, remove `fallbacks` from `Source.published` (keep the field for `VISIONOCR_MODEL_SOURCE`-style mirrors only if still used), update the test that pins the order, and close the KNOWN_ISSUES entry. Must land before W42.int-s7-standalone retires the repository.
- [ ] **W49.visionocrkit-swift6-cleanup — Upgrade `VisionOCRKit` to Swift 6, fix `swift build -c release`, and strip unused standalone app code [M]** (lane: processor) (uses: build) (blocked-on: W46.nice-to-have) — Owner, 2026-11-25 pre-user-testing review (1.1 packaging/hygiene). Upgrade `packages/VisionOCRKit/Package.swift` from Swift 5.9 to Swift 6.0; resolve `@testable import VisionOCRKit` in executable targets so `swift build -c release` succeeds cleanly; remove ~4,500 LOC of unused standalone app code (`Model.swift`, `RunReport.swift`, `Updater.swift`, `TimingRunner.swift`, `DownloadRunner.swift`) from the library target linked by `ArchiveProcessor`.

## Model interface — CLI, MCP server & Agent Skill (1.1 release) — W51 (owner, 2026-11-28)

One UI-free Swift executable (`archivesuite`) built directly on `packages/ArchiveCore` and an extracted `packages/ArchiveNotesCore`, exposing both a fast CLI + `SKILL.md` for host-shell agents (Claude Code, Codex, Antigravity, Cursor) and a lean `stdio` MCP server mode (`archivesuite mcp`) packaged as a one-click `.mcpb` bundle for desktop chat/VM-sandboxed apps (Claude Desktop Chat & Cowork). Read-only by default; writes require explicit opt-in (`--allow-writes`) and route strictly through Archive Suite's audited writers (`CatalogueWriter`, `ImproveOCRManifest`, `NoteStore`). Never alters archival PDF bytes or spends API money silently.

- [ ] **`W51.agent-cli-read` — `archivesuite` Swift CLI and disposable FTS5 index for read-only archive and Notes queries [M]** (lane: suite) (uses: build) (blocked-on: W46.nice-to-have, W51.agent-spec, W51.agent-notes-core) — Build a Swift executable target linking `ArchiveCore` and `ArchiveNotesCore` with its own incremental disposable SQLite FTS5 cache under `~/Library/Caches/ArchiveSuiteCLI/` (keyed by `(mtime, inode, size)` + companion SHA-256; respects the configured exclude list; never reads other apps' sandbox containers). Support both adopted `.archivesuite.json` roots (`CatalogueReader`, `ItemFacts`, `ContainerInference`) and pre-adoption legacy roots (`CorpusWalker`, `DocumentTags`, `PDFHeaderParser`). Implement paginated JSON + compact text subcommands: `config` (archive roots, `.archivenotes` libraries, exclusions), `archive search`, `archive get` (resolved facts, inherited container, durable `archivereader://` link, OCR text by page), `archive render-page` (capped-resolution PNG via `PDFThumbnailer`), `archive stats` (tags/dates/containers/health), `notes search`, `notes get`, `notes folders`, and `open` (deep-link hand-off to Reader/Notes). Verify on scratch fixtures ($0, no GUI).
- [ ] **`W51.agent-mcp-server` — thin MCP stdio server mode (`archivesuite mcp`) over the shared CLI engine [M]** (lane: suite) (uses: build) (blocked-on: W46.nice-to-have, W51.agent-cli-read) — Add `archivesuite mcp` using the official Apple-collaborated `modelcontextprotocol/swift-sdk` (`StdioTransport`, Swift 6). Expose the lean read-only archive and Notes tools from `SPEC/agent-interface.md`, MCP resource URIs (`archivesuite://...`), image content blocks for `render_page`, and the Archive Suite workflow guide via Skills over MCP / MCP prompts & resources. Attach accurate MCP tool annotations (`readOnlyHint`, `destructiveHint`, `idempotentHint`, `openWorldHint: false`) to every tool, default strictly to `--read-only`, enforce stderr-only logging (never pollute `stdout`), and enforce output pagination/size caps. Verify with an automated stdio JSON-RPC integration test suite on scratch fixtures.
- [ ] **`W51.agent-catalogue-write` — guarded archive metadata proposals and Improve OCR hand-off [M · Tier-2]** (lane: suite) (uses: build) (blocked-on: W46.nice-to-have, W51.agent-mcp-server) — Add opt-in (`--allow-writes`) archive actions in both CLI and MCP: (1) propose/fill unassessed or unconfirmed catalogue fields on **adopted roots only** via `ArchiveCore.CatalogueWriter`, with dry-run preview support, recording `origin: "model"` with full before-image recovery, refusing any overwrite of user-checked fields (`checkedRevision == fieldRevision`) or intentional clears (`state: "cleared"`), and never touching PDF bytes or legacy Finder tags; and (2) `stage-improve-ocr`, writing a verified `ImproveOCRManifest` per `SPEC/improve-ocr.md` and returning/opening `archiveprocessor://improve-ocr` so the user approves any OCR spend in Processor's review dialog. Must pass `ArchiveReader/scripts/lint-write-surface.sh`, `test-lint-write-surface.sh`, and Tier-2 scratch adversarial tests (stale revision, checked-field refusal, copied-file occurrence mismatch, symlink escape).
- [ ] **`W51.agent-notes-write` — guarded Archive Notes creation, append, and extract drafting [M · Tier-2]** (lane: notes) (uses: build) (blocked-on: W46.nice-to-have, W51.agent-mcp-server) — Add opt-in (`--allow-writes`) Notes actions in both CLI and MCP routed exclusively through `ArchiveNotesCore.NoteStore` and `OrganizationFile`: `notes create` (note or extract with validated YAML front-matter, durable `archivereader://` / `archivenotes://` provenance blocks, and folder placement), `notes append` (append text/blocks preserving unknown front-matter keys verbatim and refusing clobbers on concurrent edits), and `notes trash` (recoverable store `Trash/` only — no hard delete). Honor Archive Notes' `organization.json` mirror timestamp protocol (`reloadFromMirrorIfChanged`) so a running Notes app adopts external changes cleanly. Verify with Tier-2 scratch tests covering round-trip YAML preservation, concurrent edit refusal, and symlink containment.
- [ ] **`W51.agent-skill-and-setup` — companion Agent Skill (`SKILL.md`), one-click `.mcpb` bundle, client setup helper, and DMG bundling [S]** (lane: suite) (uses: build) (blocked-on: W46.nice-to-have, W51.agent-catalogue-write, W51.agent-notes-write) — Author a concise `SKILL.md` teaching host-shell agents Archive Suite's domain rules, CLI commands, and safety invariants; package a signed one-click `ArchiveSuite.mcpb` bundle (`server.type: "binary"`, `manifest.json` with `user_config` for archive roots, `.archivenotes` library, exclude list, and read-only default) for drag-and-drop install into Claude Desktop & Cowork; add `archivesuite setup` for Claude Code, Codex, Antigravity, and Cursor; wire the signed `archivesuite` binary and `.mcpb` output into `release/build-suite-dmg.sh`; and document setup in `README.md`.
- [ ] **`W51.agent-scale-verify` — corpus-scale index performance, live-app coexistence, and read-only proof [S · Tier-2]** (lane: suite) (uses: build) (blocked-on: W46.nice-to-have, W51.agent-skill-and-setup) — Measure cold and warm incremental FTS5 indexing and query latency on a scaled scratch fixture; verify concurrent coexistence while Reader and Notes are open (zero SQLite lock errors, FSEvents and `reloadFromMirrorIfChanged` refresh behavior, before-image recovery intact, excluded folders absent from index and outputs); and prove mechanically (filesystem mtime/hash snapshot test) that default read-only mode writes zero bytes inside any archive root or `.archivenotes` library.

## Nice-to-have (1.1 release) & 2.0 release — W46 / W50 (owner, 2026-10-22; split 2026-11-24)

**2026-11-04:** the owner retired the twelve items that were here (not run; §"⛔ DECLINED") and promoted four into §"Document processing review — W46".
**2026-11-24:** separated into three gates: **`W46.gateway-budget-reset`** (1.0 items waiting only for the Dec 1 Stanford gateway budget reset), **`W46.nice-to-have`** (1.1 release), and **`W50.v2-release`** (2.0 release: major new platforms/features and heavy R&D / new truth campaigns).

- [ ] **`W46.owner-set-grow` — grow the owner's reading set by about 200 random English pages [M]** (lane: segbench) (uses: light,paid) — Owner review of the pipeline doc, 2026-11-17: the 96 resolve about 3 NES; 730-2,303 pages are needed for 1 point. Draw at random under the JPEG-originals rules, draft truth with a reader not under test (through the gateway), owner rules disputed words on a sheet; prepare the sheet and size the owner's time before asking. The $7 rule applies. (blocked-on: W46.owner-set-grow-owner-ok, W50.v2-release)
- [ ] **`W46.newspaper-photo-truth` — a small truth set of photographed newspapers [M]** (lane: segbench) (uses: light) (blocked-on: W46.gateway-budget-reset) — Owner review of the pipeline doc, 2026-11-17: no photographed newspaper with truth exists (L9 is 15 scans). Check the 12 pages the sorter called newspaper in the 2,000-page draw (mixed-def.md:10), find more in the corpus, draft truth through the gateway, owner sheet on disputes; size the owner's time first. **1.0 on Dec 1 (`W46.gateway-budget-reset`, owner, 2026-11-24).**
- [ ] **`W46.cyrillic-print` — printed Cyrillic as a reading stratum [S-M]** (lane: segbench) (uses: light,paid) (blocked-on: W46.gateway-budget-reset) — Owner, 2026-11-17 (review follow-up): the only Cyrillic stratum is N2, early-1700s handwriting (Digital Peter), far harder than typical material. Find a public printed Cyrillic set with transcriptions (e.g. the Civil-font set in arXiv 2510.06743, C-ocr.md:147; 20th-century Russian or Ukrainian print), freeze about 40 pages as a new stratum, and run the current routes on it. The $7 rule applies. Waits for 1 Dec, all of it: `execution-plans/items/W46.cyrillic-print.md`. **1.0 on Dec 1 (`W46.gateway-budget-reset`, owner, 2026-11-24).**
- [ ] **`W47.item-fields-inference` — the owner's inference level for item fields and names, measured before it is a setting [M]** (lane: processor) (uses: build) (blocked-on: W50.v2-release) — The owner's sheet notes ask for inference as a user-set level: a name from a first name or initials, a paper from its initials. The shipped item-field prompt says "Do not guess from general knowledge" and is the only one measured (W47.item-fields-build), so a level that loosens it is a new prompt: measure it on the item-field truth set (both OCR sets where the field applies) and fill by the same rule before it becomes a setting; inferred values are marked inferred, as the entity feature's are. detail: `ArchiveProcessor/segbench-results/item-fields-score.md` §"The fold".
- [ ] **`W46.ocr-input-colour-dropout-more` — colour dropout: an owner-checked truth, a stamp cue that tells stamps from coloured print, and dropout for Vision's lines only [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) — Filed by W46.ocr-input-colour-dropout (2026-11-11, `ArchiveProcessor/segbench-results/ocr-colour-dropout.md`): on draft truth, dropout ties for Vision on the 40 stamp-class pages (+0.7) and loses for Gemini (-7.2); a probable Vision gain only on the 16 with a real coloured mark (+3.4, -0.1 to +8.4), which the colour cue cannot separate from coloured print (24 of its 40). Three things would settle it: the owner checks the gateway draft on the built sheet (`colour_dropout_sheet.py orient`, then `build`; rerun `ocr_colour_dropout.py images` first if the bench cache dropped the images; `fold` writes the truths the report prefers); a cue (or a Vision-only test) that keeps stamps and drops coloured print; and dropout used for Vision's line geometry only, the reader's text from raw (dropout's lines under the mark hold 7.9 words a line against raw's 5.0). Only if a route then wins on the stamps with no harm on the controls and the 96 does an R02 change go to the owner. Gateway spend so far $1.22 of the item's $2 cap. — **Measurement review pass 13 (2026-11-11, P13-4, `execution-plans/processing-review/measure-reviews/2026-11-11-2.md`):** the 60 pages' draft is Gemini 3.7 Flash itself (medium reasoning, both images), the scored Gemini arm's own model, so Gemini's arms are scored only on the owner-checked truth or on a drafter that is not the scored model; the ungated Gemini arm on the 96 was never read (the report's row copies raw) and is read before any row reports it; the Vision gain on the 16 is judged on the owner's sheet.
- [ ] **`W46.model-sweep` — survey and pilot new document-reading models across Colab, Sherlock and hosted APIs [M–L]** (lane: segbench) (uses: light,paid) (blocked-on: W46.nice-to-have, W46.gateway-budget-reset) — Owner, 2026-11-28. Survey recent OCR and vision models, compare promising routes against the current baselines, and carry the strongest candidates through to the two frozen OCR benchmark sets where the route is authorized. Include Inkling 2 Small on OpenRouter, other OpenRouter or comparable hosted vision endpoints, and open weights sized for Colab or Sherlock. Check which Gemini models the Stanford relay already serves and carry forward the dating, TABME++ A04 segmentation and held-out rotation checks from W46.gateway-google-models. Do not request new relay models. The public pilots are scored. The three remaining Gemini comparisons await the December 1 relay budget gate. [Scope and deliverables](execution-plans/items/W46.model-sweep.md).


- [ ] **`W46.eval-new-models` — evaluate new document-reading models as they appear [S per model · standing]** (lane: segbench) (uses: light) (blocked-on: W46.nice-to-have, W46.model-sweep) — Owner, 2026-11-06. After the initial sweep, add genuinely new or substantially revised candidates and check what it would take to run them. Use the sweep inventory and prior measurements to avoid duplicate runs. For each promoted route, run matching settings on the 96 owner pages and 895 public pages wherever both are authorized. Update the measurement card and ArchiveOCRBench.

**Filed by Phase 4 of the processing review (2026-11-06):** confirmations and extensions the rule notes asked for that change no route or default today; each names the note that raised it in `execution-plans/processing-review/13-stage-rules/`.

- [ ] **`W46.seg-adapt-second-material` — the LoRA continuation on a second material [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) (cluster: colab) — A material unlike Lincoln (an owner box pair), a second seed and internal-start truth; tests the start-recall rule and the "one material" label the owner accepted on 2026-11-06.

- [ ] **`W46.seg-enclosure-truth` — the cover-to-enclosure truth, classes A to D [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) — So enclosure handling is scored rather than inferred from two gaps (`10-gap-audit.md`, segmentation paragraph).

- [ ] **`W46.seg-mac-8gb` — the 2B beside the app on an 8 GB Mac [S]** (lane: segbench) (uses: light,machine) (blocked-on: W50.v2-release) — Whether the local segmenter fits an 8 GB Mac with the app running; the sheet shows `manual` there until measured.

- [ ] **`W46.ocr-mac-27b` — a 27B-class reader on a 32 and 64 GB Mac [S]** (lane: segbench) (uses: light,machine) (blocked-on: W50.v2-release) — Qwen3.6 27B 4-bit (8-bit at 64 GB) on the 96, both sets, with peak memory and seconds a page, for reading, the dating image pass and trace prompt, and the entity prompt; fills the upper Mac tiers, which pick from the 16 GB rows until then. Needs hardware the lab lacks (gap audit open question 4; the owner's 32 GB Mac only if necessary).

- [ ] **`W46.layout-by-reader-size` — whole page against regions by reader size and kind [S]** (lane: segbench) (uses: light,paid) (blocked-on: W50.v2-release) — E-layout test 3 on the 96 and L1, L3, L4, order-free scoring (about $0.40 paid arm); settles clippings and periodicals, which read whole today.

- [ ] **`W46.licence-freed-rest` — the licence-freed models W46.licence-freed-sweep did not pilot [S]** (lane: segbench) (uses: light,machine) (blocked-on: W50.v2-release) — Filed by W46.licence-freed-sweep, 2026-11-18 (`ArchiveProcessor/segbench-results/licence-freed-sweep.md` §"Not run"). LayoutLMv3 as a layout detector: its published head is a detectron2 PubLayNet fine-tune, and detectron2 has no Mac wheel, so pilot it off the Mac on L9 and the 96 against PP-DocLayoutV3 (layout_photo.py). The restorers DE-GAN, DocEnTr and DocDiff, as enh_ocr_input.py arms on the 96 for Apple Vision and one small reader, against raw. More readers on BLN600 (licence_sweep.py bln600, Vision 0.947 on 40 excerpts) if a newspaper reader pick is ever in question. Pilot first; run in full only what could change a pick. Pass 16 (P16-7), 2026-11-18: also the gated YOLOv8s signature detector itself (needs the owner to accept its Hugging Face terms; the Conditional DETR stand-in tied it, 2/45 against 6/45 at IoU 0.5, p 0.27), HunyuanOCR-1.5's 895-page half (the 96 ran, −0.038 behind LightOnOCR-3 4B 8-bit; the both-sets rule wants the half filed), and DocTr++ once its authors publish `DocTrP.pth` (the wrapper in `dewarp_extra_arms.py` is written and untested).

- [ ] **`W46.layout-photo-newspapers` — the staged route on photographed newspapers [S]** (lane: segbench) (uses: light) (blocked-on: W46.newspaper-photo-truth) — E-layout test 8: the quad correction then PP-DocLayoutV3 on photographed newspaper pages, for the quad rule.

- [ ] **`W46.place-print-pp-lines` — the writer over PP-OCRv6 det lines on typed pages [M]** (lane: segbench) (uses: light,machine) (blocked-on: W50.v2-release) — A row beside Vision's lines on the 40 typed pages, folded and unfolded, and the largest image side at which PP-OCRv6 det fits 16 GB.
- [ ] **`W46.place-line-ctc-writer` — a third hand-layer writer: one run per line, each word at its CTC position [M]** (lane: segbench) (uses: light,machine) — Owner, 2026-11-18, after reading W46.gutenocr-lines-ref: queue "the third design for the writer and relevant tests" behind W46.nice-to-have (moved to 2.0, 2026-11-24). The two writers scored so far split by collection. The lab writer (`place_functional`, one level run per line, font fitted, the app's SearchableWriter) beats one run per word by +8.4 (+1.2 to +15.1) on the owner's hands and loses −10.2 (−21.7 to +0.6) on Bentham (`place-hands-lines.md`). On the owner's hands the truth's own lines pass 85% (404/475) of drags through the lab writer and 34% through the word writer. GutenOCR-3B lines with the word writer pass 70.1 on Bentham against 39.8 for the shipped placer with the lab writer, and tie it on the owner's hands (43.6 against 44.0) (`licence-freed-sweep.md`). The design `place-hands-lines.md` names as not built: keep one run per line, so line-by-line selection still works, but place each word where the CTC alignment (`place_hands.py align … ctc-mccatmus`) put it, by horizontal scaling or spacing inside the run instead of one font fitted to the whole line. Build it as a third value of `place_hands_lines.WRITERS`, in the same Swift writer (`place_geom_writer.swift`) so the drag scorer reads it like the other two, and record how it degrades where CTC has no position for a word. Tests: (1) a headless proof on an invented page that the run is one per line, that each word's glyph box falls on its CTC span within a stated tolerance, and that PDFKit's line selection returns the line's text in order; (2) the line-pass table of `place-hands-lines.md` with three writers, same truth, same drag, paired page bootstrap (2,000 draws, seed 46), on both collections, for the shipped placer (blla + McCATMuS conf), GutenOCR-3B from its kept line cache (no rerun of the model) and PP-OCRv6 det lines on Bentham, with the truth and Qwen3.6-27B readings (the non-drafter); (3) the truth's own lines through the new writer, the ceiling beside 85% and 34%; (4) the shipped placer's 244 stored rows replay equal. A measurement card per root CLAUDE.md. A pick changes only if the new writer resolves ahead of the lab writer on the owner's hands without a resolved loss on Bentham; if it does, file the writer change for the app and the GutenOCR rescore as their own items. No money, no model calls beyond cached hypotheses. (blocked-on: W50.v2-release) — 2026-11-18: owner, 2026-11-18: Nice to Have; 2026-11-24: 2.0
- [ ] **`W46.truth-96-human-keyed` — the 96's reading truth keyed by two people from the image, with their differences settled [M-L]** (lane: segbench) (uses: light) — Owner, 2026-11-18: queue "the full work, with two readers and settling disagreement, on the 96 truth pages", behind W46.nice-to-have (moved to 2.0, 2026-11-24); the owner may have student workers do the reading. Why: the 96's truth was drafted by Claude Opus 5.5 and Gemini 3.8 Flash and adjudicated where they differed, so those families are scored against their own drafts (OCR-1, `ocr-truth-bias.md`). A truth keyed blind by people removes that. Size (counted 2026-11-18 from the truth files, numbers only): 99 pages, about 31,000 words; typewritten 50 pages (median 296 words), printed 28 (448), handwritten 19 (135), mixed 2 (111). At an assumed 25 words a minute for typed and printed and 10 for handwriting [I, not measured], one keying is about 24 hours, two about 48, plus the settling. Build: (1) transcription rules for a person, written from the conventions `ocr_truth.py` and the scorer already use (line breaks, hyphenation, struck and inserted text, illegible marks, tables as " | " cells, what normalisation the scorer does so readers need not), with a worked example per kind, on invented or public pages only; (2) a blind keying sheet in the style of the existing review sheets: one page image, zoomable, a text box, no model reading shown anywhere, saves to a file per reader and page, resumes across sittings, records each reader's time a page; (3) a compare step that aligns the two keyings word by word and writes their differences into the existing dispute sheet for a third person (the owner or a lead reader) to settle against the image; (4) the result as a new truth version beside the current one, never overwriting it, with the agreement rate between the two readers before settling (by kind) and the settling time. Then (5) rescore every saved reading of the 96 on the human truth with `ocr_rescore.py`, no new model call, and report how each route's NES moves against the drafted truth, the Gemini and Claude rows first; a ranking change is reported (no decision) for the owner, not applied to the app's picks. Tests: the sheet saves and resumes on invented pages; the compare step on two invented keyings with known differences; the rescore replays the current truth's figures exactly before the new one is used. The owner supplies the readers and decides their access to the pages; no Claude session reads the pages or the keyed text (code, aggregates and plans only). The readers' time a page, measured, replaces the assumed rates above in the report. (blocked-on: W50.v2-release) — 2026-11-18: owner, 2026-11-18: Nice to Have; 2026-11-24: 2.0. Notes: `execution-plans/items/W46.truth-96-human-keyed.md` (rules, blind keying sheet/server, compare/dispute sheet, versioned settle, replay-verified rescore driver, and invented-page tests built 2026-11-27 under Mode A light-only authorization; awaits human readers when `W50.v2-release` opens).

- [ ] **`W40.reader-prose-more` — more research and work to improve Copy Cleaned for Prose [M]** (lane: reader) (uses: build,model:4) (blocked-on: W46.nice-to-have, W40.reader-prose-more-owner-ok, W40.reader-prose-more-truth-owner-ok) — Owner, 2026-11-12: "queue for the nice-to-have stage more research and work to improve Copy for Clean Prose". Start from W40.reader-prose-model's report (`ArchiveReader/scripts/prose-model/README.md`), whose truth was two open drafters' agreement on page 1 of 39 typed pages, which the owner did not check. Against it the rules find 6 of 20 headings and 8 of 16 list items, and their paragraph breaks have precision 0.47 (they split where both drafters see a continuation). The work: (1) a stronger truth for the structure labels (more pages, later pages, multi-column and handwritten-OCR pages, the disputed rows ruled through the gateway or by an owner sheet under the owner-sheet rules; never by Claude subagents); (2) the rules' own failures against it, fixed where a fix holds on a held-out split and passes the word guard; (3) the model routes the report's Scope left open, each only if it can beat the tuned rules: a Foundation Models adapter trained for the labels, a newer OS model, a small open model on the Mac. Every change keeps the word guard and the rules' instant copy; a model pass, if one wins, runs in the background and falls back to the rules. Report with a measurement card; the ArchiveReader/POTENTIAL_FEATURES.md reopen line moves here. Owner, 2026-11-28 walkthrough, opted to do the revised private review. The new sheet has 80 line questions and nine source checks on 22 screened scans. The gate waits for the saved revised answer file.


- [ ] **`W46.vision-27-rereads` — the enhancement, dewarp and dating Vision arms re-read on macOS 27.2 [S]** (lane: segbench) (uses: light,machine) (blocked-on: W50.v2-release) — So their cards lose the macOS 26.6 label (P8-1, P7-3); the within-OS deltas stand, the levels do not compare with 27.2.

- [ ] **`W46.enh-small-reader-power` — an OCR-input enhancement test with power for the small readers [S]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) — The minimum detectable paired effect for Qwen3-VL 8B, GLM-OCR and PP-OCRv6 from `enh-ocr-input-pages.csv` (ENH-3: about 5 NES today), then the arms most likely to help on enough pages to exclude it; the pages Vision reads as empty and the glare lead (6 pages) folded in. **Owner, 2026-11-19 (call 15):** DocRes cleaning on glare pages stays here at nice-to-have (moved to 2.0, 2026-11-24); when the larger glare test has figures, ask him again whether to offer it (call 13).

- [ ] **`W46.marks-truth-independent` — an independent marks truth and a boxes test [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release, W46.marks-sampling-support) — A second owner draw of pages the pre-flag did not choose (MRK-1), the 8 excluded core pages resolved, and a test of a VLM that returns boxes with its text against the owner's mark boxes; any detector ranking waits on it.

- [ ] **`W46.capture-warning` — a capture warning calibrated on real captures [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) — Real phone captures with known truth (L-capture test 10, about 40 minutes of the owner's time, or SmartDoc-QA), sharpness in Vision word boxes with a held-out cut; intermediate ladder rungs for a pixel floor and the framing check (quad against raw; 20 capture tags spot-checked) folded in. Gates any live warning in the companions. **Owner, 2026-11-19 (call 15):** "Keep this in Nice to Have." Moved to 2.0 (2026-11-24). When the warning is calibrated, ask him again whether to offer it (call 13).
- [ ] **`W47.wh-cascade-disagree` — a larger test of the two-reader disagreement trigger for the cascade [M]** (lane: segbench) (uses: light,paid) (blocked-on: W50.v2-release) — Owner, 2026-11-19 (call 15): "Put this in Nice to Have" (moved to 2.0, 2026-11-24). The disagreement trigger on enough unseen pages to show a consistent gain or none, with log-probability as a second trigger where a route returns it (`10-kinds-and-routing.md` l.50, `ocr-logprob.md`). It ends by asking the owner in the Daemon Report (needs you) with the new figures and what the user would gain or lose (call 13); nothing is released or withheld by the item itself.

- [ ] **`W46.kinds-mixed-truth` — a body-text truth on mixed pages, and the document prior [M]** (lane: segbench) (uses: light) (blocked-on: W50.v2-release) — A body-text score on mixed pages drawn at random under the owner's cut, not by a pre-flag (an owner sheet); and whether a document prior fixes any of the 16 under-floor minority pages.
