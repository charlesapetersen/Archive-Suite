# Archive Suite — reference detail for the root guide

Reference detail moved out of `CLAUDE.md` by W40.docs-startup-size (2026-10-29), so that every session does not load
it. `CLAUDE.md` holds the rules; this file keeps the full wording, history and cases behind them. It adds mechanism and history; it never relaxes a rule in `CLAUDE.md`, and a rule stated more strictly here still binds. Read it on demand.

## No production material — the full record

The section as it stood in `CLAUDE.md` before the trim, verbatim.

### There is no production material yet — what that relaxes, and what it does not

**Owner directive, 2026-08-01.** No app in this suite has produced data he intends to keep: Notes holds only
test material, the Processor has produced no files, and **the entire corpus predates these apps**. Nothing
depends on the apps' current settings, structure or outputs.

**So stop designing for continuity.** These are *not* constraints here:
- **No migration paths** — legacy on‑disk formats (old staging manifests, old `PendingRun` shapes, old note
  front‑matter) need no reader. Change a schema; don't version it.
- **No backward‑compatible parsing** — a link/tag/PDF format may change shape outright.
- **No inert‑legacy carve‑outs** — rules that exist to avoid disturbing already‑written app output are moot.
- **Settings and structure are free to change.** Prefer the right end state to the compatible one, and say in
  the commit that no migration was written *because there is nothing to migrate*.

**What is UNCHANGED — the directive is about app *output*, not about inputs or money:**
- ⛔ **The real corpus stays sacred.** `~/Desktop/Google Drive/Archival Photos/` (~102k PDFs) is irreplaceable
  and predates the apps — which is exactly *why* it isn't app output. The Reader's Core Directive and
  scratch‑copy‑only testing are untouched.
- ✅ **Money paths NO LONGER need a per-item owner grant (owner, 2026-08-13).** *"We don't need my permission
  for spending money. The daemon only spends tiny amounts and the keys are capped."* This reverses the bullet
  that stood here — kept below, struck through, because it was emphatic and a later reader will otherwise
  assume this file drifted. What is **removed** is the *authorization gate*: a money-touching item no longer
  waits on a named entry in `OWNER_AUTHORIZATIONS.md`. What **stands** is the cost discipline in each app's
  guide — cheapest capable model, smallest input set that proves the behaviour, and say what a run will cost
  before a big one. Not-permission, but not a blank cheque either. See §*Gating baseline* in
  [`AGENTS.md`](AGENTS.md).
- ⛔ **But $7 is the ceiling without asking (owner, 2026-10-11; raised from $3 on 2026-10-28).** Never spend more than $7 of real money on one
  piece of work (an item across all its sessions) without asking him first. Subscription usage is not money. Over
  $7, an unattended session asks in the Daemon Report and moves on. The rule's authority is `~/Claude/CLAUDE.md`,
  section "Spending money".
- ✅ **The W46 processing review's paid arms are released (owner, 2026-10-21).** The hold below no longer covers the
  review's items (`execution-plans/processing-review/10-gap-audit.md` §5). Route order: the **Stanford AI API gateway**
  first (`https://aiapi-prod.stanford.edu/v1`, the Processor's gateway key in Keychain, account `Gateway`), ahead of the
  Claude and ChatGPT plan routes and ahead of personal keys. The gateway is real money on a Stanford PTA, not the
  owner's: up to its $50 a month may go to the review, but none is spent for its own sake. Personal keys only for what
  the gateway cannot serve (Azure, Textract, Document AI checks; one Gemini 3.7-against-3.8 Flash check on the 96).
  The $7-per-item rule still applies to each item, except W46.seg-window-modality's full 551-page sweep, approved at
  about $8 list / $4 batch. On 2026-10-21 the key had only older models; from 2026-10-22 the gateway served 32,
  including Gemini 3.7 Flash, gpt-5.6-luna and claude-sonnet-5 (`W46.gateway-models-ok`). List its current
  models before planning an arm. The owner ended requests for new relay models on 2026-11-28. See
  [the standing relay rule](CLAUDE.md#there-is-no-production-material-yet--what-that-relaxes-and-what-it-does-not).
- ✅ **Benchmark uploads are authorized (owner, 2026-10-25).** The owner approved sending the frozen 96 owner
  benchmark pages and 12 public pages, including their region and tile crops, to
  `https://aiapi-prod.stanford.edu/v1/chat/completions` using the Processor Gateway key and Gemini 3.7 Flash,
  starting with the eight-page cost pilot; adjudicated truth text is not sent. His standing direction was:
  "Approve this upload and this work generally. There's no need to check in with me for this kind of thing."
  Comparable benchmark image uploads and experiment work through the approved gateway proceed without another
  upload-permission question. The existing spending limits, corpus safety rules and Sherlock handoff remain.
- ⛔ **Plan routes wait for the gateway (owner, 2026-10-21).** No bench or experiment arm runs a model through the
  Claude or ChatGPT plan (`claude -p`, `codex exec`, the app's Local Agent backend) until `W46.gateway-models-ok` is
  ticked; that model's arm then runs through the gateway, in the item's `-paid` half. The Phase 3 queue was filed
  with $0 plan-route arms in its free halves; those arms are held, and the rest of each item (open models, cached
  replies, scorers) goes ahead. Held 2026-10-21: `W46.seg-lincoln-cloud` and `W46.seg-lincoln-cloud-codex` wait on
  the gate outright (their Claude c1 windows of 14:31 stay as results; the live c2 runs were stopped); the plan-route
  arms of `W46.ocr-regions`, `W46.date-traceable`, `W46.marks-detect`, `W46.ent-robust`, `W46.ent-score` and the
  `claude -p` voter in `W46.kit-gate` are skipped. Coding sessions themselves (the engine running on the plan) are not
  arms and are unaffected. See the [project guide](CLAUDE.md#there-is-no-production-material-yet--what-that-relaxes-and-what-it-does-not)
  for the scoped GPT subscription OCR exception.
- ⛔ **Cluster work runs on Sherlock; the engine prepares it, the owner's session submits it (owner, 2026-10-22).**
  Sherlock suits this project better than FarmShare, even when it is slower. FarmShare is used only with the owner's
  explicit approval, given for that run; any other mention of FarmShare in this file, the queue or a plan is history,
  not a route. Sherlock's `/etc/agents` rules forbid agent sessions that a supervisor starts or feeds while nobody is
  there, even over SSH, so **no engine session contacts Sherlock**: no SSH, scp, rsync or DTN, not even a read-only
  check (`cluster-reach.py` never preflights it). The engine does an open `(cluster: sherlock)` item's Mac-side work:
  the pack, the scorer, and job and submit scripts against `ArchiveProcessor/scripts/segbench/sherlock/` (sh.env, the
  container wrappers, `stage-job.sh` for copies and downloads; `restart-20261022.sh` is the pattern), dry-run on the Mac.
  It then stops and hands over: the exact submit command, the job count and what to collect go in
  `execution-plans/items/<TAG>.md`, its batch manifest in `ArchiveProcessor/scripts/segbench/sherlock/packs/`, `ops/autonomous/plan-edit.sh .maintenance/AUTONOMOUS_PLAN.md hold TAG 'ready to
  submit: <command>'` takes the item off the queue, and a Daemon Report line (no decision) names it. An owner-started
  session submits held items in batches (execution-plans/sherlock-access.md §"Batches"; runs `ops/autonomous/cluster-reach.py mark TAG submitted`), later collects the
  results into `$GROUP_HOME` or the Mac, then runs `mark TAG finished` and `plan-edit.sh … release TAG 'results in
  <path>'`, and the engine scores them; the queue never offers a Sherlock item marked `submitted`. Under
  `ARCHIVE_UNATTENDED=1`, `.claude/hooks/no-sherlock.sh` refuses any command naming Sherlock's hosts or its socket. Rules for a Sherlock session:
  [`execution-plans/sherlock-access.md`](execution-plans/sherlock-access.md). The 32 FarmShare jobs pending that morning
  were cancelled (ids in `~/cancelled-20261022.txt` on FarmShare) and rerun on Sherlock from their staged packs; FarmShare's
  data is on Sherlock, so a session looks for a pack there before rebuilding one. A new cluster item is filed with
  `(cluster: sherlock)` alone.
- ⛔ **Every Sherlock job is reviewed for size and necessity before it is submitted (owner, 2026-10-22).** The
  preparing session writes a review in `execution-plans/items/<TAG>.md` before its hand-over, and the owner's session
  reads it before submitting: (1) the question the run answers and the app route, default or recommendation the
  answer could change; (2) why the results already in hand do not settle it; (3) the job count and a GPU-hour estimate
  from a pilot, and why a smaller sample, split or reader set would not answer the question (a public set's training
  split, a whole mirror or a full grid is the ceiling, not the plan); (4) the verdict, useful now or nice-to-have.
  Focus on what is really useful now: a nice-to-have item, Sherlock or not, goes behind `W46.nice-to-have` in
  `SUITE_TODO.md` §"Nice-to-have, end of project" (`(blocked-on: W46.nice-to-have)` in the plan), which the owner
  opens once the useful work is done. Cases: W46.seg-openpss was filed as the whole 141,668-page mirror and
  W46.capture-ladder-sherlock as a 360-GPU-hour grid; both were cut down, then deferred with W46.seg-tabme and
  W46.ocr-new-open-gold. W46.ocr-new-open-sherlock stays useful now: many users of the kit will have a cluster like
  Sherlock, so a cluster-only reader is a real route for them.
- ~~⏸ **Paid hosted benchmarking is on hold (owner, 2026-10-17).** Open-weight models on FarmShare first; paid hosted
  bench runs wait for `W43.sweep` at the end of the queue, behind a full price estimate. A session that wants a paid
  run and defers it adds a line to [`execution-plans/paid-runs-deferred.md`](execution-plans/paid-runs-deferred.md)
  in the same commit, so none is lost.~~ *(retired 2026-12-17: `W43.sweep` closed and `paid-runs-deferred.md` retired; file future paid runs directly as gated items in `SUITE_TODO.md`.)*
- ~~⛔ **Money paths are unchanged.** Stranding a live paid batch costs real money regardless of whether any
  output matters (the W16 `bat3`/`bat5`/`bat2-fu2` work is framed around money, not data).~~ *(superseded
  2026-08-13, above.)*
- ⛔ **Tier‑2 review, scratch‑only tests and no‑force git discipline all stand.** "No production data" means
  **no compatibility burden** — it does not mean less care, and it does not skip a gate.

⏸ **Related: the DEVONthink import is ON HOLD** (owner, 2026-08-01) until Notes' basic structure is settled —
and **its plans are retained in full**, an explicit exception to the "delete a shipped plan" rule below. See
`SUITE_TODO.md` §"Archive Notes — DEVONthink import". Restructuring Notes is free *now* and stops being free
once 7.5 GB lands in it.

## The history rewrite — the full record

The section as it stood in `CLAUDE.md` before the trim, verbatim.

### ⚠️ The history was rewritten when this repo went public (2026‑08‑12) — every SHA before then changed

**Nothing in `git log` older than the publication commit has the hash it originally had.** The repo was
private until 2026‑08‑12; making it public meant rewriting all 1,017 commits with `git-filter-repo`
(`W29.pub1`–`pub3` in [`SUITE_TODO_DONE.md`](SUITE_TODO_DONE.md)). Four things changed across the whole
history: author/committer identity → a GitHub noreply address; hardcoded home paths, the old account name
and the GCP project number → placeholders; five committed `.dmg` build artifacts → removed; and two
superseded planning docs deleted outright. Two commits that held nothing but a `.dmg` disappeared with it.

**Consequences to expect, none of them bugs:**

- **A commit hash cited in an older doc will not resolve.** `SUITE_TODO_DONE.md`, `KNOWN_ISSUES.md` and the
  per‑app guides quote pre‑rewrite SHAs in their hundreds — `7706368`, `49c0162`–`b90800f` in the paragraph
  directly above, and so on. They are *historically accurate* and deliberately left alone; they simply name
  objects that no longer exist under those names. Don't "fix" them, and don't treat a failed
  `git show <old-sha>` as repo corruption. Find the commit by its message or by `git log -S` instead.
- **`git log` blames one identity for everything.** The rewrite collapsed two spellings of the same author
  into one; it does not mean the history was squashed.
- **Any old clone or worktree is on an unrelated history.** `git pull` into one will not fast‑forward.
  Re‑clone rather than trying to merge.

#### The pre‑rewrite history is preserved — as a local bundle, never in this repo

The original history is kept as a git bundle **outside the repo, untracked and unpublished**:

```
~/Claude/Long term storage/Preserved Bundles/archive-suite-full-backup-2026-08-11.bundle
```

Moved there 2026-08-13 from `~/Claude/`, the path older docs quote. **The path contains spaces — quote it in
every command.** Verify: `git bundle verify "<path>"` from inside a repo; read: `git clone --bare "<path>"
/tmp/as-original`. Its SHA-256, size and contents: `SUITE_TODO_DONE.md` §"Pre-rewrite bundle — reference facts".

**⛔ Never push it, commit it, or merge from it.** It is the *un‑scrubbed* history, so it still carries the
personal email addresses, home‑directory paths, the old account name, the GCP project number, and — the
reason this warning is emphatic — an **OAuth client secret** in a since‑deleted execution plan. The owner
**deactivated** that credential on 2026‑08‑12 and replaced it on 2026‑08‑13 (`W29.drive-secret`), so the
one in the bundle is dead. The bundle is nonetheless why this file says "treat it as credential‑bearing" rather
than "it's just old commits": the next thing to land in a planning doc might not be dead. `.gitignore`
refuses `*.bundle` so a stray copy inside the checkout cannot be committed by accident, but that guard only
covers this directory — the file's real protection is living outside it.

Use it to answer "what did this look like before?" — resolving an old SHA a doc cites, or recovering a
removed `.dmg`. It is a read‑only archive, not a remote.

## Review pause record

Full text moved from `CLAUDE.md` by doc-fix (2026-11-08); the guide retains every rule.

   ⏸ **Paced *whole-project* reviews are PAUSED for the daemon (owner, 2026-07-29; re-confirmed 2026-08-01).**
   The original wording said "while it drains the `SUITE_TODO.md` **Wave 23** bug queue" — **that condition has
   now been MET** (Wave 23 is 34 done / 8 open, and all 8 remaining are `-fu` follow-ups rather than original
   findings). The owner was shown exactly that on 2026-08-01 and **chose to keep the pause anyway**, including
   declining a narrowly-scoped Notes-only review. **So do not lift the pause on the grounds that Wave 23 is
   drained** — that argument has already been made to him and turned down. See [`REVIEW.md`](REVIEW.md).
   **This does NOT relax this step:** the
   per-change Tier-2 gate (adversarial self-review + a functional test on anything with no undo) is
   unchanged and still mandatory. What's paused is *proactively hunting for new findings*, not reviewing
   your own change.

## Signing record

Full text moved from `CLAUDE.md` by doc-fix (2026-11-08); the guide retains every rule.

- **Signing: a local self‑signed cert, `CODE_SIGN_IDENTITY: "Archive Suite Dev"`** — **not** ad‑hoc (`"-"`) since 2026‑08‑07, still not notarized (ad‑hoc pinned the designated requirement to the **cdhash**, so every rebuild looked like a new program and macOS forgot every TCC grant). Create the identity once per machine with **[`ops/setup-signing-cert.sh`](ops/setup-signing-cert.sh)**, which carries the full rationale and the traps; key at `~/.local/share/archive-suite-signing/` — **back it up** (losing it ⇒ new cert ⇒ re‑grant every prompt). iOS stays ad‑hoc (a macOS cert is invalid there), and so does **every build inside the Tart GUI‑VM** — no keychain in the guest, so `gui-vm-gate.sh`/`vm-gui-runner.sh` pass `CODE_SIGN_IDENTITY=-`; ⛔ don't provision the cert into the VM (W28.cert‑fu1).
  ⚠️ **A self‑signed cert has no Team ID**, so `ENABLE_HARDENED_RUNTIME: YES` + **library validation** refuses Xcode 16's `<App>.debug.dylib` (*no team ≠ same team*) — the app dies at launch with SIGABRT, taking every app‑hosted test with it. Reader/Notes therefore use **Debug‑only** `com.apple.security.cs.disable-library-validation` + `com.apple.security.get-task-allow` entitlements for their app-hosted tests. Processor instead sets `ENABLE_DEBUG_DYLIB: NO` (Debug) and `CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO` (Release), keeping strict library validation — why: [`ArchiveProcessor/CLAUDE.md`](ArchiveProcessor/CLAUDE.md) §*Releasing*, W28.cert-fu2. **⛔ Release must contain neither debug entitlement.**
  Full record — why ad‑hoc failed, W7.1, W28.cert‑fu1: `SUITE_TODO_DONE.md` §*Signing + TCC consent*.

## Completed tracker record

Full text moved from `CLAUDE.md` by doc-fix (2026-11-08); the guide retains every rule.

- **Completed work → `SUITE_TODO_DONE.md`** (root) — when an item ships, **move its whole entry there**, **appended at the END** (header line names its section as `· §<section>`, last line `  <!-- /<TAG> -->`), instead of ticking it in place (2026-08-01: 47 open items were buried among 160 done ones in one 3,580-line file). Doc-sync is unchanged — the move still happens in the same commit as the code. Kept rather than deleted because the entries cite the commits that shipped them and often carry *why* a later change may or may not revisit that code. **Append-only, with `merge=union` in `.gitattributes`** (`W35.done-union`, 2026-10-08) so two workers finishing at once never conflict — safe only because no existing line is ever edited; the unique last line stops union fusing two entries that end alike. ⚠️ `next-queue-item.sh` and `check-tracker-sync.sh` both read it; don't rename it without them.

## Owner sheet record

Full text moved from `CLAUDE.md` by doc-fix (2026-11-08); the guide retains every rule.

**Every owner sheet has notes, shows what it does not ask, and shows pages upright (owner, 2026-11-05).** Any sheet
the owner answers (truth checks, rulings, label or field disputes) has three things, built in before it is offered:
- **A notes box per item** (a photo, a page, a document), optional, saved in the answers file beside the answers under
  its own key (`_notes` or `_notes/<id>`). Typing in it never triggers the sheet's answer keys. The fold carries each
  note on its truth row, and the session that scores reads the notes first, since a note can correct what was not
  asked or say an item should be dropped.
- **The fields it does not ask**, listed on each item with the value going into the truth (agreed by the readers, or
  ruled by a reader), so the owner can correct one in the notes. That means every truth the item has, not only the
  one being asked: on a letter, the sender, recipient and date from the entity and date truths as well as the item
  fields. The item-field sheet listed only its own fields, and the owner's notes asked of many letters "did we get the
  date, the sender, the recipient?" (2026-11-05). The header says that unasked fields go in as listed.
- **Pages and photos upright.** Matching a JPEG to its PDF page's orientation does not make it upright. Check each
  image with `segbench/ocr_orient.swift` (Apple Vision at all four turns), turn only clear wins, check close calls
  by eye, and give every image a "turn" button that turns its boxes with it. The sheet says which pages it turned.
  The pattern is `item_fields_retruth.py`'s sheet (a51cc0ef), with `ct_truth.py`'s notes (9c5d42d9).

It was written after the label sheet (W47.ct-truth-jpeg) showed 36 photos turned and left the owner asking whether
fields it did not ask were checked at all; once it had a notes box, he left notes on 127 photos. The item-field sheet had the
same three gaps until it was fixed the same day.

**A boundary sheet asks about the pair, not the page (2026-11-18).** On the agreed-gap segmentation sheet
(`seg_truth_audit.py`) the owner ruled three one-page documents continuations (Stanton 80|81, 100|101, 138|139) and
reversed all three when shown the gap alone. The asked page stood between the red "?" and a bare "│ new" that belonged
to the next gap, and the question asked whether the page "starts" a document. Since then the asked pair is one boxed
group, every unasked mark names its own pair ("81|82 │ new"), the question reads "Does p. 81 belong to the same
document as p. 80?", and where the next gap already starts a document the sheet says the page would be a document of
one page. `prove_seg_truth_audit_sheet.py` checks each of these. A new boundary sheet follows the same pattern.


## Worktree isolation record

Full text moved from `CLAUDE.md` by doc-fix (2026-11-08); the guide retains every rule.

**Before you edit, build, or commit anything in this repo, be in your own dedicated git worktree — never
work directly in this primary checkout.** This is *unconditional*: do it even if you believe you are the
only instance running. You cannot know that another instance or subagent won't start in parallel, and
**the owner does not track worktrees** — so the only coordination-free way to stop parallel instances from
clobbering each other's uncommitted edits and racing the build cache is that *nobody* works in the primary
checkout. (A pure read-only / question-answering session that changes nothing is the only exception — don't
spin up a worktree just to answer a question.)


## Repository layout record

Full text moved from `CLAUDE.md` by doc-fix (2026-11-08); the guide retains every rule.

## Repo map

```
Archive-Suite/
├── SPEC/tag-format.md      # THE shared tag/PDF contract — single source of truth for all apps
├── OWNER_AUTHORIZATIONS.md # what the owner has cleared on gated paths, + each grant's ⛔ constraints
├── packages/ArchiveCore/   # shared Swift package (tags, PDF, durable links, suite marker)
├── release/                # suite-level release tooling (combined DMG)
├── launch.sh               # dispatcher → ./launch.sh reader|processor|notes
├── ArchiveProcessor/       # outer = relocated app repo
│   ├── macOS/              #   XcodeGen project dir: project.yml (authoritative), Sources/, generated .xcodeproj (gitignored)
│   ├── ArchiveCapture/     #   Android capture companion
│   └── ArchiveCaptureiOS/  #   iOS capture companion
├── ArchiveReader/          # outer = relocated app repo
│   └── macOS/              #   XcodeGen project dir: project.yml, Sources/, Tests/, generated .xcodeproj (gitignored)
├── ArchiveNotes/           # provenance-first note-taking app
│   └── macOS/              #   XcodeGen project dir: project.yml, Sources/, Tests/, generated .xcodeproj (gitignored)
└── ArchiveOCRBench/        # the bench's measured OCR, segmentation and handwriting results as one page; kept current (below)
```

The inner XcodeGen project dirs are named `macOS/` (de-nested from the old `App/App/` layout that
was a byproduct of the repo merge). Each app's `launch.sh`/`bootstrap.sh` use paths relative to
themselves.


## Documentation record

Full text moved from `CLAUDE.md` by doc-fix (2026-11-08); the guide retains every rule.

Reference/authoritative material lives in each app's `CLAUDE.md` (with an **Implementation Map**), `README.md`, `AGENTS.md`, `KNOWN_ISSUES.md`, and test procedures; canonical cross-app contracts live in `SPEC/` (`tag-format.md`, `relay-object-format.md`). **Owner grants on gated paths live in [`OWNER_AUTHORIZATIONS.md`](OWNER_AUTHORIZATIONS.md)** — committed on purpose (moved out of the gitignored maintenance plan 2026-08-01) because a grant plus its ⛔ constraints is durable policy that needs history and recoverability; entries there are a permanent record, marked discharged when the item ships rather than deleted. Don't keep a doc "just because" — fold durable bits into these and drop the rest. Untracked scratch docs that are done/superseded (e.g. completed-run review reports) are archived under the gitignored **`old/`** folder (see `old/README.md`) rather than deleted — recoverable, out of the way.

### The CLAUDE.md summary as it stood before the 2026-11-25 doc-fix, verbatim

All 1,017 earlier commits were rewritten with `git-filter-repo` (`W29.pub1`–`pub3`). **A commit hash cited in an
older doc will not resolve**: it is historically accurate and deliberately left alone, so don't "fix" it and don't
treat a failed `git show <old-sha>` as corruption; find the commit by its message or `git log -S`. `git log`
blames one identity for everything: the rewrite merged two spellings of one author, it did not squash history. Any old clone or
worktree is on an unrelated history: re‑clone rather than merge.

The pre‑rewrite history is a local bundle **outside the repo**:
`~/Claude/Long term storage/Preserved Bundles/archive-suite-full-backup-2026-08-11.bundle` (**quote the path** — it has
spaces; older docs quote its pre-2026-08-13 path in `~/Claude/`). **⛔ Never push it, commit it, or merge from it**: it is the un‑scrubbed history and is treated as
credential‑bearing: it held an OAuth client secret (since deactivated), and the next thing to land in a planning
doc might not be dead. `.gitignore` refuses `*.bundle` only inside this checkout; its real protection is living
outside it. It is a read‑only archive, not a remote. What changed in the rewrite, the bundle's reference facts
and how to read it: [`REFERENCE.md`](REFERENCE.md) §"The history rewrite — the full record".


## Rules compacted from CLAUDE.md (W40.token-fix, 2026-12-03)

- ✅ **The W46 processing review's paid arms are released (owner, 2026-10-21).** The paid-benchmarking hold below
  no longer covers the review's items (`execution-plans/processing-review/10-gap-audit.md` §5). Route order: the **Stanford AI API
  gateway** first (`https://aiapi-prod.stanford.edu/v1`, the Processor's gateway key in Keychain, account `Gateway`),
  ahead of the Claude and ChatGPT plan routes and ahead of personal keys. It is real money on a Stanford PTA: up to its
  $50 a month may go to the review, none for its own sake. Personal keys only for what the gateway cannot serve (Azure, Textract, Document AI checks;
  one Gemini 3.7-against-3.8 Flash check on the 96). The
  $7-per-item rule still applies. **Owner, 2026-11-28:** use models already offered by the Stanford relay.
  Do not draft or submit requests to add models. For the new-model sweep, check other supported routes
  when a model is absent from the relay (`W46.model-sweep`).
  **No direct Gemini key (owner, 2026-11-13 walkthrough):** the Processor's own Gemini key (AI Studio prepay) is empty
  and will not be topped up; no bench or review work plans on it. Use Gemini models already available through the relay.
  Under `W46.model-sweep`, also screen Gemini models available through OpenRouter or a comparable hosted service
  on public benchmark inputs. The app still offers its Gemini-key route to users.
- ⛔ **Future GPU cluster work defaults to Google Colab (owner, 2026-11-27; automated CLI Option B, 2026-12-02); Sherlock stays as fallback (owner, 2026-10-22).**
  File new GPU cluster items with `(cluster: colab)` alone (Google AI Ultra plan: A100/H100 80 GB or L4 24 GB + High-RAM;
  `ArchiveProcessor/scripts/segbench/colab/colab_pack.py`, `colab_cli_run.py`, and `run_pack.ipynb`; [`execution-plans/colab-access.md`](execution-plans/colab-access.md)).
  Both interactive Gemini orchestration and unattended engine sessions may run Colab packs automatically via `colab_cli_run.py`
  (`google-colab-cli`) whenever `cluster-reach.py check colab` (`colab usage`) passes, after writing the size-and-necessity
  review in `execution-plans/items/<TAG>.md` and running `$0` dry-run checks. If `colab` auth expires, `cluster-reach.py`
  skips `(cluster: colab)` items and asks once a day for `colab auth`. Sherlock remains strictly `PREP_ONLY` (`.claude/hooks/no-sherlock.sh`
  refuses Sherlock under `ARCHIVE_UNATTENDED=1`): unattended sessions do Mac-side preparation and hold for an owner-started
  Sherlock batch ([`execution-plans/sherlock-access.md`](execution-plans/sherlock-access.md)). FarmShare only with explicit per-run owner approval.
- ⛔ **Every Sherlock job is reviewed for size and necessity before it is submitted (owner, 2026-10-22).** The
  preparing session writes, in `execution-plans/items/<TAG>.md` before its hand-over: (1) the question and the route,
  default or recommendation the answer could change; (2) why results in hand do not settle it; (3) the job count and
  a GPU-hour estimate from a pilot, and why a smaller sample, split or reader set would not do (a public set's training
  split, a whole mirror or a full grid is the ceiling, not the plan); (4) the verdict, useful now or nice-to-have. The owner's session reads it before
  submitting. Focus on what is really useful now: a nice-to-have item, Sherlock or not, goes behind
  `W46.nice-to-have` (`(blocked-on: W46.nice-to-have)`; `SUITE_TODO.md` §"Nice-to-have, end of project"), which the
  owner opens once the useful work is done. A cluster-only reader counts as useful now: many users of the kit will
  have a cluster like Sherlock.

## Rules compacted from CLAUDE.md (W40.token-fix, 2026-12-10)

The routing hierarchy as it stood in `CLAUDE.md` before the 2026-12-10 token fix, verbatim (the guide keeps every rule in
shorter words). The Signing bullet's entitlement detail is in §"Signing record" above.

- ✅ **Compute & model routing hierarchy (owner, 2026-12-05):** Stop defaulting to the Stanford AI API gateway; prefer routes in this order whenever a route can serve the task cleanly:
  1. **Subscriptions first (`$0` marginal API spend):** use the owner's signed-in subscriptions (Claude Code / `claude -p`, ChatGPT / Codex CLI, Google AI Ultra / Gemini CLI) for benchmarks, experiments, truth/label drafting, and model sweeps wherever the needed model is available and subscription limits/resets allow (supersedes the 2026-10-21 "Plan routes wait for the gateway" restriction; still observe rate limits/resets, keep raw replies and archival pages local, and prefer dedicated CLI/batch runners over burning coding-session subagent context on bulk page reading).
  2. **Google Colab second:** use the owner's personal Google Colab session (`(cluster: colab)`, `colab_cli_run.py`) for open-weight models and GPU workloads using available compute units; Sherlock stays `PREP_ONLY` fallback (`no-sherlock.sh`). Every cluster job requires a size-and-necessity review in `execution-plans/items/<TAG>.md` + `$0` dry-run first. Full cluster rules: [`REFERENCE.md`](REFERENCE.md) §"Rules compacted from CLAUDE.md (W40.token-fix, 2026-12-03)".
  3. **Stanford AI API Gateway third:** `https://aiapi-prod.stanford.edu/v1/chat/completions` (existing relay models only, `$50/mo` PTA, `$7/item` cap; no direct AI Studio Gemini prepay key) only when subscriptions and Colab cannot cover the model/task.
  4. **OpenRouter fourth:** paid hosted API fallback only when the first three routes cannot serve the model, behind a full price estimate and the `$7/item` ceiling (log deferred paid runs in [`execution-plans/paid-runs-deferred.md`](execution-plans/paid-runs-deferred.md) in the same commit).

The ArchiveOCRBench rule before the same fix, verbatim:

**ArchiveOCRBench stays current (owner, 2026-10-15).** `ArchiveOCRBench/` is the readable record of what the
bench has measured. A change that commits a measured OCR or segmentation result updates it in the same commit.
That covers a new or rerun panel, a new route or model, a measured price, speed or memory figure, a segmentation
approach scored on the locked boxes, and results such as the Mac-local and FarmShare runs. Point `build.py` at the
result file, or put hand-entered figures in `ArchiveOCRBench/data/` with their source, extending `build.py` and the
page where a new kind of result needs it; then run `python3 ArchiveOCRBench/build.py` and its tests. Since
2026-12-17 (`W52.bench-ocrbench-decouple-generated-html`) the built files are committed apart from their sources:
`python3 ArchiveOCRBench/rebuild_generated.py --discard` before staging, commit and publish the sources, then
`python3 ArchiveOCRBench/rebuild_generated.py` regenerates in a throwaway worktree of origin/main and publishes a
generated-only commit.
A pre-commit guard refuses a commit that mixes the two, so concurrent bench workers never conflict on the outputs.
An estimate goes in only labelled as one, as Sonnet's API price is. Figures from the Vision OCR lab, a separate
repository, go in by hand with its file and commit when an item or the owner points at them
(`data/vision-ocr-handwriting.json` is the pattern). The published copy of the page is republished only by an
interactive session; an unattended one says in its commit body that the published copy is now behind. How to rebuild and read it: [`ArchiveOCRBench/README.md`](ArchiveOCRBench/README.md). Every measured route goes on every chart its data supports (owner, 2026-10-21;
the README's "Completeness rule"), kept light rather than perfect.

The owner-sheet bullets' full text is in §"Owner sheet record" above.

The bug-verification and benchmark trade-off bullets before the same fix, verbatim:

- **Lean 2-step bug verification & streamlined cross-family reviews (owner, 2026-12-02; updated 2026-12-05):** For suspects, one independent session writes a failing test on unpatched code and fixes the bug in the same session (skip redundant 3rd `-check` sessions once a test proves the defect). On **routine 12-commit cadence passes** (`W49.proc-arch-review`), **alternate** model families (Claude one pass, Codex the next) and rely on failing-test-first as the mechanical refute check — no cross-family ping-pong on routine passes. Keep full **two-family pairing** (cross-family refute-check + independent second-eyes hunt) at **major milestones / pre-RC gates** (`1.0 RC`, `1.1 RC`, `W50.rc-reverify`) and for `W46.measure-review` refute-checks. **No unqueued candidates in `old/`:** write every pending bug candidate directly into `verification/SUSPECTS.md` (tracked by Agent Manager) or queue a concrete refute item in `SUITE_TODO.md` + `.maintenance/AUTONOMOUS_PLAN.md` in the same commit (`check-tracker-sync.sh` enforces this).
- **Benchmark trade-off & synthesis rule (owner, 2026-12-05):** Whenever a losing benchmark/experiment arm beats the winner by a material margin on a secondary metric (e.g., ≥2 points on Find recall, accuracy, speed, or failure rate), do **not** simply close with "keep A". Diagnose why B won on that metric and check whether an obvious, cheap hybrid captures both. Automatically queue small (`S`, `$0` or `≤$7`), single-item hybrids or obvious improvements in `SUITE_TODO.md` + `.maintenance/AUTONOMOUS_PLAN.md` in the same commit (1.1/`W52`, or `W46` if 1.0-blocking); ask in the Daemon Report only when it is larger, over `$7`, or a genuine product trade-off.

## Rules compacted from CLAUDE.md (W52.ops-doc-bloat-trim-and-guard, 2026-12-17)

Verbatim text moved out of the umbrella `CLAUDE.md` to keep it under budget; the short forms there carry the rule.

```text
- ⛔ **Withholding a feature for a quality floor is the owner's call (owner, 2026-11-18).** When a measured result falls
  short of a fill rule, threshold or baseline and the work would withhold, hide, drop or leave unoffered a feature, field or
  route for that reason, the session records the result and asks in the Daemon Report (needs you) with the figures and
  what the user would lose; it does not finalize the withholding. Until the owner answers, the feature stays as it was
  before the item. This covers a feature already shipped that a new figure would take away. Withholdings decided before
  this rule are listed for his review by `W47.withheld-review`. Record: `13-stage-rules/14-owner-calls.md` call 13.
```

```text
- **Lean 2-step bug verification & streamlined cross-family reviews (owner, 2026-12-02; updated 2026-12-05):** one
  independent session writes a failing test on unpatched code and fixes the suspect in the same session (no 3rd `-check`
  session once a test proves the defect). Routine 12-commit passes (`W49.proc-arch-review`) **alternate** families (Claude
  one pass, Codex the next), failing-test-first as the refute check, no cross-family ping-pong. Full **two-family
  pairing** (cross-family refute-check + independent second-eyes hunt) stays for pre-RC gates (`1.0 RC`, `1.1 RC`,
  `W50.rc-reverify`) and `W46.measure-review` refute-checks. Pre-commit Tier-2 adversarial reviews also prefer a different open family via `Agent Manager/bin/review-diff`, falling back to same-family on exit 75 (owner, 2026-12-16; Tier-1 stays self-review). **No unqueued candidates in `old/`:** each goes straight into
  `verification/SUSPECTS.md` (tracked by Agent Manager) or a concrete refute item in `SUITE_TODO.md` +
  `.maintenance/AUTONOMOUS_PLAN.md`, in the same commit (`check-tracker-sync.sh` enforces it).
```

```text
- **Benchmark trade-off & synthesis rule (owner, 2026-12-05):** when a losing benchmark/experiment arm beats the winner
  by a material margin on a secondary metric (e.g. ≥2 points on Find recall, accuracy, speed or failure rate), do **not**
  just close with "keep A": diagnose why B won there and check whether an obvious, cheap hybrid captures both. Queue
  small (`S`, `$0` or `≤$7`) single-item hybrids or obvious improvements automatically in `SUITE_TODO.md` + the plan in
  the same commit (1.1/`W52`, or `W46` if 1.0-blocking); ask in the Daemon Report only when larger, over `$7`, or a
  genuine product trade-off.
```

```text
**The bench cache** (`~/Library/Caches/ArchiveSuiteRehearsal`; owner, 2026-10-29, after it reached 92 GB and parked
the engine). An item that completes deletes its own rebuildable scratch there (rendered pages, written PDFs, extracted
archives, stage copies, a private venv) and records in its DONE entry what it kept and why. It never deletes another
item's inputs, a retired worktree or an owner session folder. **A training or evaluation pack is not scratch (owner,
2026-12-16):** the exact pack, split manifest, `freeze.json` and labels behind a kept model or a published figure move
beside the model in `~/Models/<project>/<model>/pack/` with a verified copy on Archive Test, in the same step that
archives the model. Before deleting any folder here, search for anything that names its path (a model's conversion
summary, a results report, an open item); a named folder is kept, not deleted. The `w52-v2-train-full` pack in
`W52.proc-note-link-vlm-localize/colab-io/` was deleted as stage copies between 8 and 10 Dec 2026 although the model's
`merge_convert_summary.json` named it, and its 177 validation crops could not be recovered. A bench item that needs PyTorch uses the shared
environment, `ArchiveProcessor/scripts/segbench/torch-env.sh`, not a venv of its own. The upkeep hook reports the size
against a budget. Sessions cannot read the owner's OneDrive backup: an item that needs a folder moved there (its
`MOVED.md`) asks the owner to copy it back, rather than failing or downloading it again. Budgets, the shared
environment and what may move to the backup:
[`ops/autonomous/README.md`](ops/autonomous/README.md) §"The bench cache".
```

```text
**Owner check sheets point at the text (owner, 2026-10-21).** A sheet that asks the owner to judge text against a
page image (OCR truth checks, blind re-adjudications, transcription disputes) draws a rough box on the image around
each place, from the word or line coordinates of whichever route has them. A place with no coordinates gets a
fallback that still narrows the search (the line, or how far through the page it falls), and the sheet says so.
A box never reveals which reading is the current truth. The pattern is W46's blind sheet
(`ArchiveProcessor/scripts/segbench/ocr_truth_bias.py`, commit 938bdccf).
```

```text
**Every owner sheet has notes, unasked fields and upright pages** (owner, 2026-11-05), built in before it is
offered: optional notes per item (`_notes` or `_notes/<id>`; typing never fires answer keys; folded onto the truth row
and read first by the scoring session, since a note can correct an unasked field or drop an item); every unasked
truth field listed with its incoming value, related truths included (a letter's sender, recipient and date), the
header saying they go in as listed; pages and photos upright, not merely PDF-aligned (`segbench/ocr_orient.swift`,
clear wins turned, close calls by eye, a turn button that turns boxes too, turned pages named).
Patterns and the incidents behind these rules: [`REFERENCE.md`](REFERENCE.md) §"Owner sheet record".
```

```text
- end every `KNOWN_ISSUES.md` bullet you add or reword with its disposition (owner, 2026-11-19): `(queued: TAG)`
  naming the open item that fixes it, filed in the same commit if none exists; `(accepted: …)` only for fixed history, a measured
  cost, a provider or platform fact that leaves no choice, or the owner's call (cite it); or `(asked: GATE)` with the owner gate and a Daemon Report entry that asks it. A limit that is
  only written down is how the Luna label cost went unqueued. `W49.ki-lint` enforces it; `W49.ki-audit-*` cover the
  older bullets. **A limit the suite could lift at some cost is a choice, not a fact (owner, 2026-11-19):** a
  "by design", "safe side", "not possible" or "no money for this item" reason with no owner call is `(asked: GATE)`, not
  accepted. The 2026-11-19 audits accepted 35 such bullets; `17-accepted-review.json` puts them to him;
```

```text
- **A fix to something the user sees or to how fast it runs is ticked only once it has been tried in the app
  (owner, 2026-12-15; mechanically enforced 2026-12-16).** That means a Tart VM run (XCUITest or a sighted pass) for UI, or a measured real batch for
  speed. `ops/autonomous/plan-edit.sh ... complete` refuses `(uses: vm|machine)` and dogfood items without `--verified "<proof>"` (rejecting unit-tests/code-read-only dodges) or `--partial "<what was not checked>" --followup <OPEN_TAG>` (requiring the follow-up item to exist open in both trackers), requires `--reconciled "<sub-part accounting>"` on multi-part items, and refuses any `*-dogfood-build-*` while a combined in-app check is open.
  The Round 6 audit found Round 5 fixes ticked on unit tests alone, and the owner kept re-reporting them
  (`execution-plans/items/W50.beta2-proc-r6-findings.md`).
```

```text
- ✅ **Compute & model routing hierarchy (owner, 2026-12-05):** not the gateway by default; prefer, in order, whenever a
  route serves the task cleanly: (1) **subscriptions** (`$0`: `claude -p`, Codex CLI, Gemini CLI) for benchmarks,
  experiments, non-benchmark label drafting and model sweeps, within limits and resets, raw replies and pages kept local, bulk
  page reading on CLI/batch runners rather than subagents; (2) **the owner's Google Colab** (`(cluster: colab)`,
  `colab_cli_run.py`) for open-weight and GPU work, Sherlock `PREP_ONLY` (`no-sherlock.sh`), every cluster job after a
  size-and-necessity review in `execution-plans/items/<TAG>.md` and a `$0` dry-run; (3) **the Stanford gateway**
  (existing relay models only, `$50/mo` PTA, no AI Studio Gemini key); (4) **OpenRouter**, behind a full price estimate,
  deferred paid runs filed directly as gated queue items in `SUITE_TODO.md` (the legacy [`execution-plans/paid-runs-deferred.md`](execution-plans/paid-runs-deferred.md) ledger was retired 2026-12-17). The `$7/item` ceiling binds (3) and (4). Supersedes the 2026-10-21 "Plan routes wait for the gateway"
  rule. Full wording: [`REFERENCE.md`](REFERENCE.md) §"Rules compacted from CLAUDE.md (W40.token-fix, 2026-12-10)";
  cluster rules: its 2026-12-03 section.
```

```text
1. Start from the Agent Manager's walkthrough: run
   `/usr/bin/python3 "/Users/cp1/Claude/Agent Manager/manager.py" walkthrough`. It lists every project's open
   questions and the work since the last walkthrough; this project's unwalked Daemon Report entries arrive in it
   through the holds hook. For the detail of each entry, read `## Daemon Report` in
   `.maintenance/AUTONOMOUS_PLAN.md` (newest-first). It is the **input** to the walkthrough, never the output. Stop
   at the newest `### ✅ … walkthrough` heading — everything below it is already settled. The full cross-project
   procedure (a full account of the work first, read from the commit bodies, usage as a share of the weekly window, recording the calls and
   `walkthrough --mark` without asking, owner 2026-12-02) is in `~/Claude/CLAUDE.md`, section "The walkthrough".
```

```text
6. **Then record the outcomes in the plan without asking** (owner, 2026-12-02: "I don't need to be asked"),
   unless the owner said not to in this walkthrough, and say in one line what was recorded. An answered owner gate is recorded in the plan with
   `ops/autonomous/plan-edit.sh .maintenance/AUTONOMOUS_PLAN.md approve <GATE> '<the answer>'`; ticking the gate
   is what unblocks the work. Editing only `SUITE_TODO.md` leaves the gate open and the item waiting, and the
   holds hook then marks the gate `HALF-RECORDED` (W41.seg-cheap-more, 2026-10-13). Close the walked entries with
   a `### ✅ <date> — walkthrough done (owner): …` heading above them (`plan-edit.sh PLAN report '<heading>'`).
   A gate that can only be answered on a set day carries `(not-before: YYYY-MM-DD)` on its HOLD QUEUE line, and
   the holds hook keeps it out of the menu bar and the walkthrough until then (owner, 2026-11-25; `ops/agent/hooks.py`).
```

```text
**Naming:** the section was `## Morning Review` until 2026-08-05, renamed because it happens at any hour.
Scripts still match both spellings; new writing says **Daemon Report**.
```

```text
**Owner directive, 2026-08-01.** No app in this suite has produced data he intends to keep, and **the entire corpus
predates these apps**. So stop designing for continuity: **no migration paths** (change a schema, don't version it),
**no backward‑compatible parsing** (a link/tag/PDF format may change shape outright), **no inert‑legacy
carve‑outs** (rules that exist to avoid disturbing already‑written app output are moot); settings and structure are free to change. Prefer
the right end state to the compatible one, and say in the commit that no migration was written *because there is
nothing to migrate*.
```

```text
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
```

```text
**ZERO-TOLERANCE — public OCR benchmark expansion ground truth ONLY (owner, 2026-12-14; scope clarified 2026-12-16; Tier 2 obscure-source fallback added 2026-12-17).**
This rule applies **only** to [`W52.bench-lang-script-expand.md`](execution-plans/items/W52.bench-lang-script-expand.md#pre-freeze-memorization--hygiene-gate)
and its split public OCR language/script/period benchmark expansion strata — **do NOT apply it to other projects
or to internal model-training/evaluation shelves** (such as footnote/endnote or segmenter models).
Within `W52.bench-lang-script-expand`: NEVER use an agent or LLM to author, transcribe, check or correct benchmark
ground truth; pin the external edition and extract it deterministically; no local reference folders, scan-based
amendments or model-generated substitutes; require at least 20 distinct pages per extension stratum (40 standard).
Prefer independently published, human-verified ground truth (`external-human-verified`, Tier 1): a peer-reviewed
dataset paper, an edition with a named scholarly editor, or Wikisource **Validated (level 4, two-contributor)**
pages (owner, 2026-12-17 Hybrid rule). Wikisource single-proofreader **Proofread (level 3)** pages and mixed
proofread/validated strata are **Tier 2** (`external-human-unreviewed`). For very obscure
or under-resourced languages/scripts where no reviewed edition exists, an independently published, human-edited
source lacking documented review (`external-human-unreviewed`, Tier 2 — never raw machine OCR or LLM output) may
be admitted if it is page-aligned, original-script, non-scripture, and ≥20 pages, and its Tier 2 status is
disclosed in `gt_review.json`, the measurement card, and `ArchiveOCRBench` methods. If neither tier exists, DO NOT
freeze the source. **Copyrighted / non-reproducible sources, sealed extension holdout & public archival transcriptions (owner, 2026-12-17):**
`ArchiveOCRBench` never publicly displays, redistributes, or transmits scans or reference text (`publish_image: false`),
and we do not train models on these pages. Under **Option A (Public Core + Sealed Extension Holdout, owner 2026-12-17)**,
the frozen 895-page baseline remains transparent with source links, while all extension strata are kept as a **sealed holdout**
on the public `ArchiveOCRBench` site (withholding source titles, shelfmarks, archive URLs, and licence/attribution strings to
prevent benchmaxing, while surfacing minimal stratum metadata and all measured model scores in the map detail expand).
Copyrighted or reproduction-restricted material is permitted for this scholarly university-library benchmark (keep scans
and reference text strictly out of public Git repos and websites, and record the actual rights status internally in `licence`).
Do not exclude publicly hosted archival transcriptions (such as the Yale Kilpatrick Cherokee manuscripts on
`Transcribe@Yale`) on cultural-sensitivity grounds.
```

```text
If a session is interrupted, the engine preserves its inactive
checkout intact in `~/.local/state/archive-autonomous/retired-worktrees/`, including ignored results, Git
administration and staged changes, and removes its worktree registration. A retry receives pointers for
its own item. Codex and Claude retries (Claude since 2026-12-08) start inside the previous checkout or a restored copy, including uncommitted and
staged changes (`AGENT_RESUME_WORKTREE`); continue there and reconcile newer main changes before shipping.
Failed restoration stops the launch instead of silently starting over. These recovery copies are ordinary
directories and must not be edited or deleted by a session; only the walkthrough moves them to the Trash, once their item is finished (owner, 2026-10-31; `ops/autonomous/README.md` §"The bench cache"). Active or claimed worktrees are left alone.
```

## AGENTS.md text compacted (W52.ops-doc-bloat-trim-and-guard, 2026-12-17)

```text
**Reader passes over rendered screens stop early (owner, 2026-11-12).** A wording or layout item that has fresh
readers judge its offscreen renders (a non-technical reader's pass, a plain-words pass) runs at most three passes,
and stops after the first pass that finds nothing serious. A fourth needs a reason in the item's notes. List the
minor findings of the last pass in the DONE entry instead of running another pass for them. W46.settings-sheet ran
nine passes in 3.6 hours, and by the eighth the serious findings were down to one.
```

```text
**Unattended sessions: the host screen is off-limits, mechanically.** Whenever `ARCHIVE_UNATTENDED=1` (the
daemon always sets it), `.claude/hooks/no-host-gui.sh` hard-DENIES host UITest runs, `launch.sh`/`gui-drive*`/
`capture-window.sh`/`cliclick`/`osascript`, a windowed Android emulator (use `-no-window`), and the iOS
Simulator — always naming the VM route to take instead. Don't engineer around a denial: take the VM lane, or
leave the item for the owner. Interactive sessions are unaffected. **A hook only sees the command string, so
a wrapper script slips past it** — that is how `./ArchiveNotes/test-smoke.sh` put ArchiveNotesUITests on the
owner's screen on 2026-07-30. Two more layers close it: smoke scripts select the unit bundle when unattended
(and Notes now does so on every invocation), and **`ops/autonomous/bin/` holds a PATH shim per screen-reaching binary** —
`xcodebuild`, `open`, `osascript`, `cliclick`, `emulator` — which the daemon prepends, so the exec is caught
at any nesting depth. Each refuses only the argv forms that draw (a whole-scheme `xcodebuild test`,
`open -a`/`open *.app`, an AppleScript that drives an app, any `cliclick`, a windowed `emulator`) and passes
everything else straight through. The **health gate** sets `ARCHIVE_UNATTENDED=1` itself, because it runs in
the daemon loop where no PreToolUse hook applies. Related: the unit suites are app-hosted
(they launch the real `.app`) but draw nothing since 2026-07-30 — each app's local `ArchiveTestHost`.
```

```text
3. **An item in `SUITE_TODO.md` is invisible to the daemon until it is mirrored into the plan's queue**, as a
   one-liner with the tag byte-identical. On 2026-08-13, 27 open items had no plan line, and attribution put
   every one in a commit in this project's own convention, not an external agent's. The omission happens at
   filing time, so **whenever you FILE an item, mirror it in the same commit**, whoever you are, and give both
   lines the same `(lane: …)` (lanes: `ops/autonomous/README.md` §W35.claims; untagged means `suite`, which
   blocks every other worker, so give `suite` only to an item that edits shared build or test files: trial C).
```

```text
6. **Checkpoint-commit at every green point, and remove your worktree.** Uncommitted work is the one thing
   actually lost here: a worktree removed on 2026-07-29 held ~2,900 uncommitted lines, and on 2026-08-13
   `W19.q2` sat as 107 passing, uncommitted lines that collided with the daemon. (That 2026-07-29 work is kept
   on branch `wt/codex-processor-bugfixes-20260712` and in `old/codex-processor-fixes-20260717/`; its live
   piece shipped as `W23.h5`. Do not merge it.)
```

```text
2. **Tick the daemon's plan, not just `SUITE_TODO.md`.** `.maintenance/` is gitignored, and
   `next-queue-item.sh` walks the plan's `## WORK QUEUE` with "a `[ ]` anywhere wins". Unticked, the daemon
   redoes finished work (`W15.tu1`, `W15.tu4`, `W16.lan2`) and every dependent reads as blocked.
```

```text
- **Worktree-first — mandatory, not optional.** Before *any* edit/build/commit, be in your own git
  worktree; never work in the primary checkout, even if you think you're the only instance running. Run the
  idempotent first-step check in [`CLAUDE.md`](CLAUDE.md) → **"Worktree-first"** (it creates
  `/Users/cp1/Claude/.worktrees/archive-suite/suite-wt-<stamp>` only if you're not already isolated, so it's safe to run every session). Per‑worktree
  DerivedData (`-derivedDataPath ./build/DD`, already the default in each `launch.sh`) keeps parallel builds
  from colliding. **Remove your worktree once your work is pushed** so they don't pile up for the owner.
  **Only ever touch worktrees you created** — another agent's uncommitted WIP is not yours to clean up.
  If you find a stray worktree carrying uncommitted work, **preserve it before removing anything**, and
  **never `--force` past a git refusal**.
```

```text
- **The Closed Beta app-source freeze is lifted (owner, 2026-12-16 decisions pass; set 2026-12-09).** Any item may
  change app and package source under the normal review rules (tests, the tried-in-app rule, Tier-2 where there is
  no undo). No fold-in approval is needed. [`ops/autonomous/beta-freeze.sh`](ops/autonomous/beta-freeze.sh) stays
  installed but inactive (`ACTIVE=0`); turning it back on is an owner call.
```

```text
- **Done = code + docs in the *same commit*.** Ship a `SUITE_TODO.md` item → flip its checkbox (cite the
  commit); fix/find a bug → update `KNOWN_ISSUES.md`; ship an `execution-plans/` plan → delete it.
  A UI or speed fix is ticked only once tried in the app: a VM run or a measured real batch (owner, 2026-12-15).
  `SUITE_TODO.md` is the tracker of record — an unattended run reconciles it *before ending*, never leaning
  on a private plan file. The owner shouldn't have to catch a stale tracker. (Full rule:
  [`CLAUDE.md`](CLAUDE.md) → "Docs & backlog convention.")
```

```text
**A POLICY change is itself Tier-2, and its blast radius is PROSE.** On 2026-08-13 the change was made in four
files and the old rule was restated in **ten more** — including the plan's general decision rule,
`ops/autonomous/README.md`'s reference definition of WS10, and an item spec that still instructed the opposite
of what the owner had just decided. All ten passed every existing check, because those read checkbox and byte
state and **none reads prose**. So after changing policy, sweep for RESTATEMENTS, not just the defining file —
especially `.maintenance/AUTONOMOUS_PLAN.md` and `ops/autonomous/resume-prompt.txt`, which no commit hook can
see — then run **`ops/autonomous/check-policy-coherence.sh`** and add a rule for what you changed.
The coherence checker also asserts this heading exists, since a byte-budget trim can delete a policy while every
phrase check still passes. When you trim a doc, diff what left — a byte count falling is not evidence of compression.
```

```text
**NO LONGER a gate — do NOT re-impose it from an older doc:** `Capture/`·`Net/`, finalize/manifest,
file-writing tag/output, **money**, and `SPEC/tag-format.md`. The per-item rule was written 2026-07-07 on the
premise that these paths write irreplaceable data; the 2026-08-01 STANDING PREMISE voided it (no app here has
produced data the owner keeps, and the corpus these paths do not write is the only irreplaceable thing), and
the signature bought nothing Tier-2 did not — which is why five items sat parked for weeks. His words: on
money, *"the daemon only spends tiny amounts and the keys are capped"*; on the SPEC, *"nothing real has been
created by these apps yet."* **Cost discipline is NOT lifted:** cheapest capable model, smallest input set,
state the cost of a big run. No permission, no blank cheque. **One limit does need permission (owner,
2026-10-11, raised from $3 on 2026-10-28):** never spend more than $7 of real money on one piece of work (an item across all its sessions)
without asking him first; over $7, ask in the Daemon Report and move on. Subscription usage is not money.
```

```text
⚠️ **Quote every path expansion in a gate script — a worktree hides the bug the gate will hit.** A worktree
is `…/suite-wt-<stamp>` (no space); the primary checkout is `…/Archive Suite` (**a space**), and
`health-gate.sh` derives its `ROOT` from its own location, so **the gate only ever runs at the spaced path**.
An unquoted `$(find …)` or `$VAR` therefore passes every worktree it was developed in and fails *100% of the
time* in the gate. Collect file lists into arrays (`find -print0` + `while read -r -d ''`), quote everything
else. This is not hypothetical: it is exactly how the `tag-vocabulary` step parked the run on 2026-08-08
having never once passed — `W26.gatepath` in `SUITE_TODO_DONE.md`. To verify a gate script the way the gate
will run it, make your worktree path contain a space.
```
