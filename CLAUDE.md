# Archive Suite — Umbrella Project Guide

@AGENTS.md

Three native macOS apps in one monorepo: **Archive Processor** (capture · OCR · tag),
**Archive Reader** (find · read · triage), and **Archive Notes** (provenance‑first note‑taking from
archival sources). This umbrella guide covers repo-wide conventions, the shared contract and releases
for every agent. **Each app's own `CLAUDE.md` and `AGENTS.md` apply to work in that app.** Start here:

- [`ArchiveProcessor/CLAUDE.md`](ArchiveProcessor/CLAUDE.md) — the Processor + its iOS/Android capture companions.
- [`ArchiveReader/CLAUDE.md`](ArchiveReader/CLAUDE.md) — the Reader (incl. its bulletproof file‑safety Core Directive).
- [`ArchiveNotes/CLAUDE.md`](ArchiveNotes/CLAUDE.md) — Notes (provenance‑first notes + extracts from archival PDFs).

## 🛑 THE DAEMON REPORT IS A WALKTHROUGH, NOT A DOCUMENT — read this before answering any request for it

**Trigger phrases:** "daemon report", "the report", "morning review" (the old name), "anything for me?",
"anything I need to decide?", "what needs my eye?", "walk me through it". Any of these means **run the
walkthrough below.** This section exists because sessions kept getting it wrong in the same two ways, and
the owner had to correct it every time.

**What the owner wants, exactly:** to be **walked through each open decision, ONE AT A TIME, waiting for his
answer before moving to the next.** It is a conversation he steers. That is the whole deliverable.

**❌ Do NOT do any of these — each one has actually happened and is a failure, not a variation:**
- ❌ **Do not write a new entry into the plan.** Being asked for the report is not a cue to author one.
  Nothing is added to any doc *during* the walkthrough.
- ❌ **Do not let the account of the work replace the decisions.** The full account of the work comes first
  (`~/Claude/CLAUDE.md` step 3, owner 2026-10-15: detailed, read from the commit bodies), then the decisions
  one at a time. A recap with no decisions walked is not a report.
- ❌ **Do not batch the decisions** into one message with a numbered list and a single "what do you think?".
  One decision per message. Stop. Wait.
- ❌ **Do not re-raise settled items.** Anything under a `### ✅ … walkthrough` heading, or in
  `SUITE_TODO.md` → *"⛔ DECLINED — settled, do NOT re-raise"*, is closed. Reopening it wastes his time.
- ❌ **Do not present non-decisions as decisions.** "Worth your eye, nothing blocking" is a *mention*, not a
  step. Fold those into one short block at the end, after the real decisions are done.

**The procedure:**
1. Start from the Agent Manager's walkthrough: run
   `/usr/bin/python3 "/Users/cp1/Claude/Agent Manager/manager.py" walkthrough`. It lists every project's open
   questions and the work since the last walkthrough; this project's unwalked Daemon Report entries arrive in it
   through the holds hook. For the detail of each entry, read `## Daemon Report` in
   `.maintenance/AUTONOMOUS_PLAN.md` (newest-first). It is the **input** to the walkthrough, never the output. Stop
   at the newest `### ✅ … walkthrough` heading — everything below it is already settled. The full cross-project
   procedure (a full account of the work first, read from the commit bodies, usage as a share of the weekly window, recording the calls and
   `walkthrough --mark` without asking, owner 2026-12-02) is in `~/Claude/CLAUDE.md`, section "The walkthrough".
2. Add anything from the current session that genuinely needs his call.
3. Say up front how many open decisions there are ("three, walking them one at a time").
4. For **each**, in its own message: what was decided/asked before, what changed since, what is actually at
   stake, then the question with concrete options — and a recommendation when you have one. **Then stop and
   wait.** Use `AskUserQuestion` so the options are pickable.
5. After the last one: a compact table of his calls, plus the "worth knowing, no decision" leftovers.
6. **Then record the outcomes in the plan without asking** (owner, 2026-12-02: "I don't need to be asked"),
   unless the owner said not to in this walkthrough, and say in one line what was recorded. An answered owner gate is recorded in the plan with
   `ops/autonomous/plan-edit.sh .maintenance/AUTONOMOUS_PLAN.md approve <GATE> '<the answer>'`; ticking the gate
   is what unblocks the work. Editing only `SUITE_TODO.md` leaves the gate open and the item waiting, and the
   holds hook then marks the gate `HALF-RECORDED` (W41.seg-cheap-more, 2026-10-13). Close the walked entries with
   a `### ✅ <date> — walkthrough done (owner): …` heading above them (`plan-edit.sh PLAN report '<heading>'`).
   A gate that can only be answered on a set day carries `(not-before: YYYY-MM-DD)` on its HOLD QUEUE line, and
   the holds hook keeps it out of the menu bar and the walkthrough until then (owner, 2026-11-25; `ops/agent/hooks.py`).

**Naming:** the section was `## Morning Review` until 2026-08-05, renamed because it happens at any hour.
Scripts still match both spellings; new writing says **Daemon Report**.

**The daemon side is the opposite and stays unchanged:** an unattended session that hits something needing a
human **appends** to that section and moves on (`ops/autonomous/resume-prompt.txt`). Appending is what the
daemon does *between* walkthroughs. It is never what you do *during* one.

## How we work — the loop for every change

The whole per-change checklist in one place, so no rule hides inside a longer section. Every change, in order:

1. **Isolate** — work in your own git worktree, never the primary checkout (→ *Worktree-first*, below).
2. **Build-verify** — clean build, **no new warnings**; run the touched app's smoke test — but note the
   smoke script runs the app's WHOLE scheme, and the scheme contains the UITest bundle, so on the host it
   drives the real app on screen. `test-smoke.sh` therefore restricts itself to the unit bundle whenever
   `ARCHIVE_UNATTENDED=1`, and the UITests run off-screen in the VM (macOS 27.2, Xcode 27.2) instead (`ops/gui/vm-gui-runner.sh
   <reader|notes|processor> xcuitest`). The periodic gate rotates through one VM test chunk across the three
   apps per invocation. Its VM step has a separate budget within the engine's overall health-check limit.
   The unit bundles are app-**hosted** — `xcodebuild test -only-testing:<App>Tests`
   launches the real `.app` — but it renders nothing under each app's local `ArchiveTestHost`, so a
   green unit run is never evidence that anything *drew*.
   **Anything visual → [`AGENTS.md`](AGENTS.md) §*GUI verification*, which is CANONICAL for it** — the triage
   table (read-the-code vs headless render guard vs off-screen Tart VM vs genuinely-owner-only), the TCC
   state, and every layer that blocks the host screen. Deliberately not restated here: it was maintained in
   both files, which is how the copies drift. Two consequences bear on this step — a **view / PDF-render**
   change needs a headless render guard (`RenderProbe` / `DocumentRenderGuardTests`), because XCUITest sees
   the accessibility tree and not pixels; and **the owner's screen is theirs**, so an unattended session may
   not draw on it at all (`.claude/hooks/no-host-gui.sh` enforces it mechanically).
3. **Review by risk** — Tier-2 (adversarial review + a functional test) for anything with **no undo**:
   `Capture/`·`Net/`, file-writing tag/output, manifest/finalize, actor isolation, or the tag/PDF SPEC.
   Full tiers + the phone↔Mac E2E gate: each app's `CLAUDE.md` → *Verification & review policy*. For a
   **full-codebase review**, use the paced method in [`REVIEW.md`](REVIEW.md) — one subsystem per session,
   lean fan-out, refute-verify; **never** one giant fan-out (it blows a usage window). Use the `/code-review`
   skill for the working diff.
   ⏸ **Paced whole-project reviews remain PAUSED for the daemon** (owner, 2026-07-29, re-confirmed
   2026-08-01), including targeted Notes review. Draining Wave 23 does not lift the pause: the owner
   already declined that argument. Per-change Tier-2 review remains mandatory; proactive finding hunts
   stay paused. See [`REVIEW.md`](REVIEW.md); history: [`REFERENCE.md`](REFERENCE.md) §"Review pause record".
4. **Docs move with the code — in the SAME commit** (→ *Docs & backlog convention*, below): flip the
   shipped `SUITE_TODO.md` checkbox, update `KNOWN_ISSUES.md`, delete a shipped `execution-plans/` plan.
   `SUITE_TODO.md` is the tracker of record; an unattended run reconciles it **before it ends**.
5. **Push often, release rarely** — a clean build + self-review is enough to push; a DMG/release is the
   sparse, Tier-3-gated milestone.
6. **Clean up** — remove your worktree once the work is pushed.

The sections below are the depth behind these steps. **The owner should never have to catch a skipped one**
(a doc-sync backstop hook enforces step 4 — see `.claude/hooks/`).

**Unattended / autonomous runs** follow the same loop, one bounded item per fresh session, off a durable plan
that survives usage cutoffs — see [`ops/autonomous/README.md`](ops/autonomous/README.md) (L0 durable plan → L1
self-resume daemon → L2 resume prompt), with the paced review in [`REVIEW.md`](REVIEW.md). Never run such a
session with `--dangerously-skip-permissions`; use `--permission-mode default` + a scoped allow/deny list.

## Worktree-first — mandatory before any edit (every agent & instance)

**Before any edit, build or commit, use your own dedicated git worktree, never the primary checkout.**
This is unconditional, even if you think you are alone. Pure read-only sessions need no worktree.
Rationale: [`REFERENCE.md`](REFERENCE.md) §"Worktree isolation record".

**Make this your first step — it's idempotent, so it's safe to run at the start of every session:**
```bash
# Run from the checkout you were launched in. Creates a worktree ONLY if you're not already in one.
if [ "$(git rev-parse --git-dir)" = "$(git rev-parse --git-common-dir)" ]; then
  stamp="$(date +%Y%m%d-%H%M%S)-$$"
  worktree_root="/Users/cp1/Claude/.worktrees/archive-suite"
  mkdir -p "$worktree_root"
  git worktree add "$worktree_root/suite-wt-$stamp" -b "wt/<task-slug>-$stamp"
  cd "$worktree_root/suite-wt-$stamp"
else
  echo "Already isolated in $(git rev-parse --show-toplevel) — keep working here."
fi
```
Then do **all** edits, builds, and commits from that worktree (use its absolute paths for Read/Edit/Write),
and run `xcodegen generate` there before building (the `.xcodeproj` is gitignored). Every worktree shares one
`origin/main`. **Publish verified Archive Suite commits from the root of your clean linked worktree** by
running `/Users/cp1/.local/libexec/agent-workflow publish-main` as a standalone command. The owner's standing
approval covers this helper, which checks the repository and destination, scans the outgoing commits for
secrets, and pushes to `main` without force. If `main` has advanced, reconcile and verify your changes before
rerunning the helper. **When your task is pushed, remove your own worktree** so they don't pile
up for the owner: from the primary checkout, `git worktree remove "/absolute/path/to/your/worktree"` (`./build` is gitignored,
so it won't block); `git worktree list` / `git worktree prune` clear strays.

Engine sessions use this dedicated parent, not loose folders in `~/Claude`. When `AGENT_SLOT_WORKTREE` is set (persistent `/Users/cp1/Claude/.worktrees/archive-suite/slot-<N>`, `W35.warm-dd`), work there and leave it clean so `./build/DD` stays warm (never `git worktree remove` it). Register the worktree in
`$AGENT_WORKER_STATE/worktree` immediately. If a session is interrupted, the engine preserves its inactive
checkout intact in `~/.local/state/archive-autonomous/retired-worktrees/`, including ignored results, Git
administration and staged changes, and removes its worktree registration. A retry receives pointers for
its own item. Codex retries start inside the previous checkout or a restored copy, including uncommitted and
staged changes (`AGENT_RESUME_WORKTREE`); continue there and reconcile newer main changes before shipping.
Failed restoration stops the launch instead of silently starting over. These recovery copies are ordinary
directories and must not be edited or deleted by a session; only the walkthrough moves them to the Trash, once their item is finished (owner, 2026-10-31; `ops/autonomous/README.md` §"The bench cache"). Active or claimed worktrees are left alone.

**Subagents that write files** must be isolated the same way — pass `isolation: "worktree"` to the Agent
tool (or `{isolation: 'worktree'}` on a `Workflow` `agent()` call) so each gets its own scratch worktree
instead of racing in yours.

Ownership lanes, per-app build commands, and shared hotspots: [`AGENTS.md`](AGENTS.md).

## Repo map

- `SPEC/tag-format.md`: shared tag/PDF contract; `OWNER_AUTHORIZATIONS.md`: owner grants and binding constraints.
- `packages/ArchiveCore/`: shared Swift package (tags, PDF, durable links, suite marker).
- `packages/VisionOCRKit/`: Vision OCR's reading engine as a package (moved with its history, W42.int-s1); its README.
- `ArchiveProcessor/`, `ArchiveReader/`, `ArchiveNotes/`: each app's XcodeGen project is in `macOS/`;
  `project.yml` is authoritative and `.xcodeproj` is generated/gitignored. Processor's companions are
  `ArchiveCapture/` (Android) and `ArchiveCaptureiOS/` (iOS). Launch/bootstrap scripts resolve their own paths.
- `launch.sh`: app dispatcher; `release/`: combined DMG tooling.
- `ArchiveOCRBench/`: readable measured OCR, segmentation and handwriting results; keep current (below).

Expanded tree and layout history: [`REFERENCE.md`](REFERENCE.md) §"Repository layout record".

## The shared contract is the risk

The two apps are coupled by exactly one thing: the **Finder‑tag vocabulary + 2‑page PDF format** the
Processor writes and the Reader reads. A silent divergence there could corrupt or mis‑read
irreplaceable data. That contract lives, authoritatively, in [`SPEC/tag-format.md`](SPEC/tag-format.md)
— **any change to how tags/dates/priority/color/classification are written or parsed must update both
apps and that spec together**, and is Tier‑2 (adversarial review + tests on scratch copies, never the
real corpus).

## There is no production material yet — what that relaxes, and what it does not

**Owner directive, 2026-08-01.** No app in this suite has produced data he intends to keep, and **the entire corpus
predates these apps**. So stop designing for continuity: **no migration paths** (change a schema, don't version it),
**no backward‑compatible parsing** (a link/tag/PDF format may change shape outright), **no inert‑legacy
carve‑outs** (rules that exist to avoid disturbing already‑written app output are moot); settings and structure are free to change. Prefer
the right end state to the compatible one, and say in the commit that no migration was written *because there is
nothing to migrate*.

**What is UNCHANGED — the directive is about app *output*, not about inputs or money.** Each owner decision below is
stated as a rule; its full wording, history and the cases behind it are in [`REFERENCE.md`](REFERENCE.md)
§"No production material — the full record".
- ⛔ **The real corpus stays sacred.** `~/Desktop/Google Drive/Archival Photos/` (~102k PDFs) is irreplaceable. The
  Reader's Core Directive and scratch‑copy‑only testing are untouched.
- ✅ **Money paths NO LONGER need a per-item owner grant (owner, 2026-08-13).** The *authorization gate* is removed (a money-touching item no
  longer waits on a named entry in `OWNER_AUTHORIZATIONS.md`); the cost discipline in each app's guide stands (cheapest capable model, smallest input set that proves the behaviour, say what a big run
  costs). Not-permission, but not a blank cheque. §*Gating baseline* in [`AGENTS.md`](AGENTS.md).
- ⛔ **But $7 is the ceiling without asking (owner, 2026-10-11; raised from $3 on 2026-10-28)** of real money for one piece of
  work (an item across all its sessions). Subscription usage is not money. Over $7, an unattended session asks in the
  Daemon Report and moves on. Authority: `~/Claude/CLAUDE.md`, "Spending money".
- ⛔ **Withholding a feature for a quality floor is the owner's call (owner, 2026-11-18).** When a measured result falls
  short of a fill rule, threshold or baseline and the work would withhold, hide, drop or leave unoffered a feature, field or
  route for that reason, the session records the result and asks in the Daemon Report (needs you) with the figures and
  what the user would lose; it does not finalize the withholding. Until the owner answers, the feature stays as it was
  before the item. This covers a feature already shipped that a new figure would take away. Withholdings decided before
  this rule are listed for his review by `W47.withheld-review`. Record: `13-stage-rules/14-owner-calls.md` call 13.
- ✅ **W46 paid arms released (owner, 2026-10-21; 2026-11-13/28):** Stanford AI API gateway first (`$50/mo`, `$7/item` cap; use existing relay models only, no direct AI Studio Gemini prepay key). Full routing & `W46.model-sweep` wording: [`REFERENCE.md`](REFERENCE.md) §"Rules compacted from CLAUDE.md (W40.token-fix, 2026-12-03)".
- **Lean 2-step bug verification & streamlined cross-family reviews (owner, 2026-12-02; updated 2026-12-05):** For suspects, one independent session writes a failing test on unpatched code and fixes the bug in the same session (skip redundant 3rd `-check` sessions once a test proves the defect). On **routine 12-commit cadence passes** (`W49.proc-arch-review`), **alternate** model families (Claude one pass, Codex the next) and rely on failing-test-first as the mechanical refute check — no cross-family ping-pong on routine passes. Keep full **two-family pairing** (cross-family refute-check + independent second-eyes hunt) at **major milestones / pre-RC gates** (`1.0 RC`, `1.1 RC`, `W50.rc-reverify`) and for `W46.measure-review` refute-checks. **No unqueued candidates in `old/`:** write every pending bug candidate directly into `verification/SUSPECTS.md` (tracked by Agent Manager) or queue a concrete refute item in `SUITE_TODO.md` + `.maintenance/AUTONOMOUS_PLAN.md` in the same commit (`check-tracker-sync.sh` enforces this).
- **Benchmark trade-off & synthesis rule (owner, 2026-12-05):** Whenever a losing benchmark/experiment arm beats the winner by a material margin on a secondary metric (e.g., ≥2 points on Find recall, accuracy, speed, or failure rate), do **not** simply close with "keep A". Diagnose why B won on that metric and check whether an obvious, cheap hybrid captures both. Automatically queue small (`S`, `$0` or `≤$7`), single-item hybrids or obvious improvements in `SUITE_TODO.md` + `.maintenance/AUTONOMOUS_PLAN.md` in the same commit (1.1/`W52`, or `W46` if 1.0-blocking); ask in the Daemon Report only when it is larger, over `$7`, or a genuine product trade-off.
- **Ask before speculative compatibility layers or multi-item R&D campaigns (owner, 2026-12-02):** Get owner sign-off before building optional compatibility/mirror systems or queueing multi-item R&D/training chains (this does not block queueing a single small `S` obvious improvement/hybrid under the synthesis rule above).
- **Archive materials access (owner, 2026-11-29).** All access short of online publication is approved, including sharing privately with students and uploading to private Colab without reconfirmation. [Standing grant](OWNER_AUTHORIZATIONS.md#archive-materials-access).
- ✅ **Benchmark uploads are authorized (owner, 2026-10-25).** The frozen 96 owner benchmark pages and 12 public pages,
  with their region and tile crops, may go to `https://aiapi-prod.stanford.edu/v1/chat/completions` (Processor Gateway
  key, Gemini 3.7 Flash); adjudicated truth text is not sent. Comparable benchmark image uploads and experiment work
  through the approved gateway proceed without another upload-permission question. Spending limits, corpus safety
  rules and the Sherlock handoff remain.
- ⛔ **Plan routes wait for the gateway (owner, 2026-10-21).** No bench or experiment arm runs a model through the
  Claude or ChatGPT plan (`claude -p`, `codex exec`, the app's Local Agent backend) until `W46.gateway-models-ok` is
  ticked; that arm then runs through the gateway, in the item's `-paid` half, and the rest of the item goes ahead.
  Coding sessions (the engine running on the plan) are not arms.
  **Owner exception, 2026-11-29, extended 2026-11-30 and 2026-12-05:** The GPT OCR items `W46.gpt-subscription-ocr`,
  `W46.gpt-subscription-ocr-full` and `W46.gpt-6-luna-subscription-ocr`, plus the 2026-12-05 ChatGPT-subscription
  benchmark items `W52.gpt-seg-c3-teacher-check`, `W52.gpt-ocr-astra-terra`, `W52.gpt-date-image-rotation`,
  `W52.gpt-note-link-vlm-pilot` (1.1) and `W46.gpt-seg-crest-lincoln-c3` (2.0), use the ChatGPT subscription through
  signed-in Codex CLI. The companion Claude benchmark and other gateway items keep their existing routes.
  **Owner exception, 2026-12-01 walkthrough:** the note-link labels (`W49.note-link-train-seed` and the truth it
  produces) are established by a Claude session on the subscription reading the private Zotero pages, with the owner
  settling only low-confidence links. Other reading of pages as data keeps the rules here.
- ⛔ **A coding session's subagents are not readers either (owner, 2026-10-30).** The plan's usage is for building
  the app. Reading corpus pages or texts as data (truth drafts, labels, rulings, page-by-page readings) goes to the
  gateway (Gemini 3.7 Flash first) or an open model, never to Claude subagents in the session. No Claude arm is added
  where Gemini already answers the question.
- ⛔ **No ABBYY text (owner, 2026-10-30).** The app will not use the corpus PDFs' ABBYY text layer, because LLM OCR
  is much better. No new arm, prompt, route or training row takes it as input. Results already scored stay as they are. A set
  chosen by the ABBYY text (W46.date-image's unprinted-year documents: the year is not in the ABBYY text) says so
  where it is reported. Images already follow the JPEG-originals rule (2026-10-22).
- ⛔ **GPU cluster work defaults to Google Colab (`(cluster: colab)`, `colab_cli_run.py`); Sherlock stays `PREP_ONLY` fallback (`no-sherlock.sh`); every cluster job requires a size-and-necessity review in `execution-plans/items/<TAG>.md` + `$0` dry-run first.** Full rules: [`REFERENCE.md`](REFERENCE.md) §"Rules compacted from CLAUDE.md (W40.token-fix, 2026-12-03)".
- **Paid hosted benchmarking:** open-weight models first; a paid hosted bench run goes behind a full price estimate
  and the $7 rule. A session that defers a paid run adds a line to
  [`execution-plans/paid-runs-deferred.md`](execution-plans/paid-runs-deferred.md) in the same commit, so none is lost.
- ⛔ **Tier‑2 review, scratch‑only tests and no‑force git discipline all stand.** "No production data" means **no
  compatibility burden** — not less care, and it skips no gate.

**The personal DEVONthink import is queued for 2.0** (owner, 2026-11-30). It waits for the 2.0 gate and the
owner's confirmation that Notes' basic structure is settled (2026-08-01). **Retain its full plan**, an explicit
exception to the normal plan cleanup convention. See `SUITE_TODO.md` §"Archive Notes — DEVONthink import".

**The bench cache** (`~/Library/Caches/ArchiveSuiteRehearsal`; owner, 2026-10-29, after it reached 92 GB and parked
the engine). An item that completes deletes its own rebuildable scratch there (rendered pages, written PDFs, extracted
archives, stage copies, a private venv) and records in its DONE entry what it kept and why. It never deletes another
item's inputs, a retired worktree or an owner session folder. A bench item that needs PyTorch uses the shared
environment, `ArchiveProcessor/scripts/segbench/torch-env.sh`, not a venv of its own. The upkeep hook reports the size
against a budget. Sessions cannot read the owner's OneDrive backup: an item that needs a folder moved there (its
`MOVED.md`) asks the owner to copy it back, rather than failing or downloading it again. Budgets, the shared
environment and what may move to the backup:
[`ops/autonomous/README.md`](ops/autonomous/README.md) §"The bench cache".

## Conventions

- **Build:** XcodeGen. `project.yml` is authoritative; the `.xcodeproj` is generated and **gitignored**
  — always `xcodegen generate` (or run the app's `bootstrap.sh`) after cloning/pulling. `brew install xcodegen`, Xcode 16, macOS 14+, Swift 6.
- **Run:** `./launch.sh reader|processor|notes` from the root (build‑if‑stale, then launch), or `cd <app> && ./launch.sh`.
- **Per‑worktree DerivedData** (`-derivedDataPath ./build/DD`) so concurrent agents/worktrees don't collide. `build/` is gitignored.
- **Three apps, three bundle IDs** (`com.archiveprocessor.app`, `com.archivereader.app`, `com.archivenotes.app`) — never merged.
- **Signing:** local self-signed `CODE_SIGN_IDENTITY: "Archive Suite Dev"`, never ad-hoc on the host;
  not notarized. Create it once per machine with [`ops/setup-signing-cert.sh`](ops/setup-signing-cert.sh).
  **Back up** `~/.local/share/archive-suite-signing/`; losing the key requires a new cert and every consent again.
  **iOS and every Tart GUI-VM build stay ad-hoc** (`CODE_SIGN_IDENTITY=-`); ⛔ never provision the cert into the VM.
  Self-signed certs have no Team ID: library validation rejects Xcode's Debug dylib. Reader/Notes use
  **Debug-only** `com.apple.security.cs.disable-library-validation` + `com.apple.security.get-task-allow`
  entitlements for app-hosted tests. Processor keeps strict validation with `ENABLE_DEBUG_DYLIB: NO` (Debug)
  and `CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO` (Release); see its guide §*Releasing*.
  **⛔ Release must contain neither debug entitlement** (`release/build-suite-dmg.sh` refuses an app that does). Full rationale and incident references:
  [`REFERENCE.md`](REFERENCE.md) §"Signing record"; `SUITE_TODO_DONE.md` §*Signing + TCC consent*.
- **Never** hand‑edit a `.pbxproj` (edit `project.yml` + regenerate). **Never** write to a real corpus during dev/test — copy to the scratchpad first (Reader's Core Directive).

## Progressive disclosure — discoverable power, calm defaults (owner, 2026-12-04)

Every UI change across Processor, Reader, and Notes (audited by `W49.proc-arch-review` class 3) keeps capabilities discoverable on demand without cluttering default surfaces:
1. **Zero chrome for unused features:** off, unconfigured, or empty capabilities add no permanent button, banner, column, status row, or text box (no disabled `"PDF only"`, `"Preservation copy: Not recorded"`, `"Drive off"`, or cluster buttons outside cluster mode).
2. **Contextual warnings only:** never stack cold-launch advisory modals (cloud-drive, Keychain, Container Levels, Advisor, 8 GB model banners) before the relevant action.
3. **Sparse inspectors (`+ Add …` over blank grids):** show core (`Tags`, primary `Date`, `Quality`, `Read`) plus populated fields; tuck optional fields (`Sent with`, extra dates, item/correspondence fields, empty Zotero) behind `+ Add …` or collapsed disclosures.
4. **Menus & popovers first:** place new actions in menus (`Export ▸`, `Tools`, `Processing`), context menus, or `•••`/`Filters` popovers before adding tabs, default columns, or toolbar items.
5. **Surface budgets:** ≤6–7 default table columns (no horizontal scroll on 13–14" laptops beside a sidebar), ≤10 primary toolbar items, 5–6 balanced Settings tabs with inactive backends/experiments collapsed.
6. **Historian language first:** default surfaces use plain archival terms (`Keep untouched originals`, `Document grouping`); model IDs, Pareto plots, and bench notes stay in `?` popovers, `Models`, and `Advisor`.
7. **Declare the disclosure home:** every new UI feature states where it is discovered and proves zero default chrome when unused.

## Docs & backlog convention

**Definition of done — the docs move with the code, in the *same commit* (never a follow-up).** A change is
not done until the trackers match reality:
- flip the shipped item's `SUITE_TODO.md` checkbox to `[x]` (cite the commit) and add/close any
  `KNOWN_ISSUES.md` entry — **in the same commit as the code**, not "later";
- end every `KNOWN_ISSUES.md` bullet you add or reword with its disposition (owner, 2026-11-19): `(queued: TAG)`
  naming the open item that fixes it, filed in the same commit if none exists; `(accepted: …)` only for fixed history, a measured
  cost, a provider or platform fact that leaves no choice, or the owner's call (cite it); or `(asked: GATE)` with the owner gate and a Daemon Report entry that asks it. A limit that is
  only written down is how the Luna label cost went unqueued. `W49.ki-lint` enforces it; `W49.ki-audit-*` cover the
  older bullets. **A limit the suite could lift at some cost is a choice, not a fact (owner, 2026-11-19):** a
  "by design", "safe side", "not possible" or "no money for this item" reason with no owner call is `(asked: GATE)`, not
  accepted. The 2026-11-19 audits accepted 35 such bullets; `17-accepted-review.json` puts them to him;
- delete a shipped `execution-plans/` plan.

`SUITE_TODO.md` is the **tracker of record.** An unattended/autonomous run must **reconcile it before it
ends**; a private plan/progress file (e.g. an overnight plan) never stands in for it — sync the real
tracker, not just your scratch notes. **The owner should never have to catch a stale checkbox** — doc-sync
is part of the change, full stop.

Three tiers, so nothing sprawls or goes stale:
- **Near-term work → `SUITE_TODO.md`** (root) — the single live to-do queue, **OPEN items only**; it also **indexes the active execution plans** (below).
- **Completed work → `SUITE_TODO_DONE.md`** — move the whole shipped entry there in the same commit,
  appended at the END. Header: `· §<section>`; unique last line: `  <!-- /<TAG> -->`. **Append-only:** never
  edit an existing line (`merge=union` in `.gitattributes` depends on this). Retain the commit references and
  rationale. `next-queue-item.sh` and `check-tracker-sync.sh` read it; never rename it without updating them.
  History: [`REFERENCE.md`](REFERENCE.md) §"Completed tracker record".
- **Long-term ideas → each app's `POTENTIAL_FEATURES.md`** — the durable wishlist tier. **Not an unreviewed backlog (owner,
  2026-11-19):** the walkthrough digest's "Backlog entries" shows each new entry once (Agent Manager `backlogs.json`,
  which also registers `verification/SUSPECTS.md`, `FUTURE_FEATURES.md` and `execution-plans/paid-runs-deferred.md`);
  a new file of this kind is registered there in the same change. An entry that would change what users get today
  is an item or an owner question, not a wish. **Bug suspects (owner, 2026-11-21, call 30): automatically queue
  verification for all new suspects, without asking the owner to review them individually. Phase rule 5a still
  governs reproduction, independent checks and fixes; ask only a genuine intended-behavior question or another
  owner-only choice. Feature wishes retain the walkthrough review.**
- **In-flight progress notes → `execution-plans/items/<TAG>.md`** — checkpoint notes, session notes and saved-draft branches for one open item, written by its claimant; the `SUITE_TODO.md` entry carries only a pointer line, never the notes (they made that shared file a rebase-conflict hotspot). Deleted when the item ships, useful lines folded into its `SUITE_TODO_DONE.md` entry. Detail: `ops/autonomous/README.md` §L2.
- **Short-term execution plans → `execution-plans/`** (root) — one detailed plan per in-flight feature, tracked from `SUITE_TODO.md`; **delete a plan once its feature ships** (git keeps the history). Don't let shipped plans linger.

Reference material belongs in each app's guides (including an Implementation Map), README, AGENTS,
KNOWN_ISSUES and test procedures; cross-app contracts belong in `SPEC/` (`tag-format.md`, `relay-object-format.md`, `collection-settings.md`, `improve-ocr.md`, `containers.md`).
Owner grants and their constraints are a permanent committed record in [`OWNER_AUTHORIZATIONS.md`](OWNER_AUTHORIZATIONS.md):
mark discharged on shipping, never delete. Fold durable detail into these sources; discard redundant docs.
Archive superseded untracked scratch docs under gitignored `old/` (see `old/README.md`) rather than deleting them.
Rationale: [`REFERENCE.md`](REFERENCE.md) §"Documentation record".

**Owner review sessions.** Owner, 2026-10-15: before any session the owner runs by hand (a guided session, an acceptance pass, a review
sheet), judge whether it is the right time, by reading the open work rather than checking that the blockers are
ticked. It is not time while a known defect would get in the way, or while queued work is about to change what
the review looks at. If it is not time, name what it waits for, block the item on that, and report it (no
decision). Authority: `~/Claude/CLAUDE.md`, "Owner review sessions"; this project's detail is `execution-plans/verification-phase/01-daemon-plan.md` §G "Is it time?".

**Owner check sheets point at the text (owner, 2026-10-21).** A sheet that asks the owner to judge text against a
page image (OCR truth checks, blind re-adjudications, transcription disputes) draws a rough box on the image around
each place, from the word or line coordinates of whichever route has them. A place with no coordinates gets a
fallback that still narrows the search (the line, or how far through the page it falls), and the sheet says so.
A box never reveals which reading is the current truth. The pattern is W46's blind sheet
(`ArchiveProcessor/scripts/segbench/ocr_truth_bias.py`, commit 938bdccf).

**Every owner sheet has notes, unasked fields and upright pages** (owner, 2026-11-05), built in before
it is offered:
- **Optional notes per item**, saved beside answers under `_notes` or `_notes/<id>`. Typing never triggers
  answer shortcuts. Fold each note onto its truth row; the scoring session reads notes first, since they can
  correct unasked fields or drop an item.
- **List every unasked truth field and its incoming value on each item**, whether agreed or ruled by readers.
  Include related truths: a letter lists sender, recipient and date from entity/date truth as well as item
  fields. The header says unasked fields go in as listed; the owner can correct them in notes.
- **Show pages/photos upright**, not merely aligned to PDF orientation. Check every image with
  `segbench/ocr_orient.swift` (Apple Vision at four turns), turn clear wins only, inspect close calls by eye,
  and provide a turn button that rotates boxes too. State which pages the sheet turned.
Patterns and the incidents behind these rules: [`REFERENCE.md`](REFERENCE.md) §"Owner sheet record".
**Student packets & guides (owner, 2026-12-04):** Follow [`docs/STUDENT_HANDOFF_STANDARD.md`](docs/STUDENT_HANDOFF_STANDARD.md) (plain zero-jargon humanities prose, explicit rules/examples, unzip/backup UX, offline browser proof).

**ArchiveOCRBench stays current (owner, 2026-10-15).** `ArchiveOCRBench/` is the readable record of what the
bench has measured. A change that commits a measured OCR or segmentation result updates it in the same commit.
That covers a new or rerun panel, a new route or model, a measured price, speed or memory figure, a segmentation
approach scored on the locked boxes, and results such as the Mac-local and FarmShare runs. Point `build.py` at the
result file, or put hand-entered figures in `ArchiveOCRBench/data/` with their source, extending `build.py` and the
page where a new kind of result needs it; then run `python3 ArchiveOCRBench/build.py` and commit the built files.
An estimate goes in only labelled as one, as Sonnet's API price is. Figures from the Vision OCR lab, a separate
repository, go in by hand with its file and commit when an item or the owner points at them
(`data/vision-ocr-handwriting.json` is the pattern). The published copy of the page is republished only by an
interactive session; an unattended one says in its commit body that the published copy is now behind. How to rebuild and read it: [`ArchiveOCRBench/README.md`](ArchiveOCRBench/README.md). Every measured route goes on every chart its data supports (owner, 2026-10-21;
the README's "Completeness rule"), kept light rather than perfect.

**Every result carries a measurement card (owner, 2026-10-30).** A result report in `segbench-results/` has a
`## Measurement card`: **Truth** (who made it, its strength against the scored routes, what the owner checked, any
drafter or relative scored), **Selection** (never by a tested route or ABBYY text), **Comparison** (same inputs and
settings, both OCR sets), **Noise** (n, paired intervals, the rerun floor; a gap inside it is a tie) and **Scope**
(what the verdict does not settle). When a truth needs the owner, and how to ask him:
[`ops/autonomous/README.md`](ops/autonomous/README.md) §"The measurement review". `W46.measure-review` (standing,
Opus at xhigh, after every 12 finished result items) reworks the queue on new results; why: `execution-plans/processing-review/11-measurement-audit.md`.

**Both OCR sets, every time (owner, 2026-10-20).** A model tested on the 895-page public set is also run on the
owner's 96 truth pages, with the same settings, in the same item. The 96 are the owner's own material and are what
the bench page's first charts show, so a model scored only on the public set is missing from the comparison that
matters most. A run that cannot do both says why in its commit body and files the missing half.

## Working directive — token-efficient feature-add & maintenance

Treat context/token cost as a real budget alongside speed and correctness. Applies to every change in
this repo:

- **Right-size agents.** Delegate broad searches / multi‑file sweeps / independent authoring to
  subagents so the main thread keeps the *conclusion*, not file dumps. Don't spawn an agent (or re‑run
  a search you already delegated) for a single known‑location lookup. **Big `Workflow` fan‑outs are the
  biggest token sink** — scope them tightly, size the fleet to the remaining budget, and prefer
  accumulating heavy multi‑agent jobs (adversarial reviews, wide audits) to run **autonomous/unattended**
  rather than firing them inline while interactive.
- **Read narrowly.** Scoped reads, `grep`/Explore to locate, `git log -- <path>` scoped to a subdir.
  Don't load whole files, or the *other* app, when a change touches one.
- **Structure shrinks context.** Per‑app guides with a tight **Implementation Map**, small files, ownership
  lanes (`AGENTS.md`) and one shared spec: a change loads *one app + one spec*. No duplicated prose across docs.
- **Batch & cache.** Independent tool calls together; surgical `Edit`s over full rewrites.
- **Guardrail:** efficiency never overrides correctness or the Reader Prime Directive (file safety).
  When they conflict, quality wins — but take the cheapest path that fully meets the bar.

## Releasing (the combined DMG)

- **Versioning (D3):** the **Suite** has its own release line, tagged **`suite-vMAJOR.MINOR.PATCH`**
  (starting `suite-v1.0.0`). Each app keeps its own independent internal version. *Note:* the bare
  `vX.Y.Z` tags in this repo are **Archive Processor's historical app tags** (v1.0.0–v3.8.2), carried
  in with its history — that's why Suite releases are `suite-`‑prefixed (a bare `v1.0.0` already exists).
- **Build + DMG:** prepare the [Release prerequisites](README.md#verify-the-macos-release-build),
  then run `release/build-suite-dmg.sh <ver>`. It builds all three macOS apps in Release, stages
  all `.app`s + one `Applications` symlink + the "drag here" background, and produces
  `/tmp/ArchiveSuite-<ver>.dmg`. The `.dmg` is a build artifact — **never commit it**.
- **Publish:** `/opt/homebrew/bin/gh release create suite-v<ver> /tmp/ArchiveSuite-<ver>.dmg --repo charlesapetersen/Archive-Suite --title "Archive Suite <ver>" --notes "…"`.
  ⚠️ Use the **full path** `/opt/homebrew/bin/gh` — a shadowing Python tool named `gh` is first on PATH and fails.
- Cut DMG/GitHub releases sparingly; push commits frequently.

## ⚠️ The history was rewritten when this repo went public (2026‑08‑12) — every SHA before then changed

All 1,017 earlier commits were rewritten with `git-filter-repo` (`W29.pub1`–`pub3`). **A commit hash cited in an
older doc will not resolve**: it is historically accurate and deliberately left alone, so don't "fix" it and don't
treat a failed `git show <old-sha>` as corruption; find the commit by its message or `git log -S`. One identity in
`git log` is a merged author spelling, not a squash. Any old clone or worktree is on an unrelated history: re‑clone.

The pre‑rewrite history is a local bundle **outside the repo**:
`~/Claude/Long term storage/Preserved Bundles/archive-suite-full-backup-2026-08-11.bundle` (**quote the path**).
**⛔ Never push it, commit it, or merge from it**: it is the un‑scrubbed history and is treated as
credential‑bearing (it held an OAuth client secret, since deactivated). It is a read‑only archive, not a remote.
Its older path, the `.gitignore` guard, what changed and how to read it: [`REFERENCE.md`](REFERENCE.md) §"The history
rewrite — the full record".
