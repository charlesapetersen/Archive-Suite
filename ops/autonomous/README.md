# Autonomous autonomous run — the durable self-resume system

A reusable way to run **unattended, multi-hour maintenance** on this repo that survives usage cutoffs,
context compaction, and session restarts. Standing principles: memory `autonomous-plan-cron-resume`,
`autonomous-jobs-queue`, `no-force-override-destructive-git`; root `CLAUDE.md` §"How we work".

## ⚠️ The Daemon Report has two halves, and they are opposites

The `## Daemon Report` section of the plan (called **Morning Review** until 2026-08-05 — renamed because it
happens at any hour; the scripts still match both spellings) is **written by the daemon and spoken to the
owner.** Confusing the two halves is the single most repeated mistake against this system:

| | Who | What they do |
|---|---|---|
| **Write half** | An unattended session that hits something needing a human | **Appends** an entry and moves on. Never waits. |
| **Read half** | An interactive session, when the owner **asks** for the report | **Walks him through each open decision, one at a time, waiting for each answer.** Writes nothing. |

The read half is specified in root [`CLAUDE.md`](../../CLAUDE.md) → *"THE DAEMON REPORT IS A WALKTHROUGH,
NOT A DOCUMENT"*. If you are about to answer a request for the report by writing a plan entry or by posting
a tidy summary of everything that happened, **you are doing the write half at the wrong moment** — stop and
read that section.

## The three layers

- **L0 — durable plan (the foundation).** `.maintenance/AUTONOMOUS_PLAN.md` (gitignored, on-disk) is the
  single source of truth: PRIME DIRECTIVES + RESUME PROTOCOL + a checkboxed WORK QUEUE + Session Log +
  Daemon Report. Every increment is committed+pushed, so any fresh session recovers full state from the
  plan + `git log` + `SUITE_TODO.md`. **This is what makes the run resilient to losing context/usage.**
- **L1 — Agent Manager engine.** It claims one bounded item per session, selects Claude or Codex, and
  controls session capacity, usage waits and watchdogs. The previous `archive-suite-autonomous.sh`
  runner remains for the legacy regression fixtures.
  **Persistent warm worktrees per slot (`W35.warm-dd`).** With `policy.warm_worktrees: true` in Agent Manager
  (effective on engine reload / next owner restart), each eligible build slot keeps one persistent linked
  worktree at `/Users/cp1/Claude/.worktrees/archive-suite/slot-<N>` (slots `1..heavy_slots_max`; light-only
  slot 3 does not allocate a DerivedData cache). Housekeeping and Agent Manager GC skip `slot-<N>` paths while
  still deleting old merged `wt/slot-*` branches. At session start (when Codex resume does not already restore
  an interrupted checkout), the engine moves `slot-<N>` to a fresh `wt/slot-<N>-<stamp>` branch off `origin/main`
  only if it is idle, clean (`git status --porcelain` empty; gitignored `./build/DD` stays intact), and fully
  published (`HEAD` is an ancestor of `origin/main`). Dirty or unpublished trees are preserved untouched and
  the session falls back to a fresh worktree. Sessions receive `AGENT_SLOT_WORKTREE`, work directly inside it,
  and leave it clean without removing it. Two workers never share one DerivedData, and the health gate keeps
  its own separate DerivedData as the clean-build authority.
- **L2 — the resume prompt (`resume-prompt.txt`).** The exact instructions each fresh session follows
  (recover state → check the assigned item → own worktree → verify → **checkpoint-commit+push as it goes** →
  finish+tick → stop). **Checkpointing bounds redo:** an interrupted session (usage cutoff / watchdog) loses
  only the work since its last push, and the next session **continues** from the committed checkpoints
  (detected via `git log` + the plan's Session Log) rather than restarting the whole item. Only the *final*
  commit flips the `SUITE_TODO` checkbox; interim checkpoints are plain mid-feature commits.
  **Per-item notes (W35.item-notes).** A checkpoint's progress note (what remains, the last checkpoint sha),
  session notes and saved-draft branch lists go to `execution-plans/items/<TAG>.md`, committed with the
  checkpoint and written only by the item's claimant (worktree cleanup may add a saved branch to an idle
  item's file). The `SUITE_TODO.md` entry keeps its spec plus one `Notes: execution-plans/items/<TAG>.md`
  pointer line; the final commit deletes the file and folds its useful lines into the `SUITE_TODO_DONE.md`
  entry. Reason: every worker edits `SUITE_TODO.md`, and progress written into entry bodies made it the
  queue's rebase-conflict hotspot (101 commits in 18 days, one recorded conflict). The doc-sync Stop hook
  counts an items file as a tracker touch.

## Heavy work across workers (W35.heavy)

`heavy-run.py run -- COMMAND ...` holds a kernel `heavy.lock` under
`${AUTONOMOUS_HEAVY_STATE:-${AUTONOMOUS_STATE:-~/.local/state/archive-autonomous}/heavy}`.
Every worktree uses the same state. Interactive and unattended entry points both acquire the shared lock,
including when an older supervisor starts them without `AUTONOMOUS_HEAVY_ENABLED`. Source `heavy-enter.sh`
at a script entry before changing directory or taking another lock. It re-enters that script under the
supervisor and preserves its arguments and traps.
The xcodebuild PATH shim intercepts direct builds after unattended and sandbox refusals; `-list`,
`-showBuildSettings`, `-version` and `-showsdks` build nothing and pass straight through unlocked. Whole-script
entries cover suite/app smokes, Processor headless tests, scale/standalone compiler and Android test
lanes, the health gate, both VM test routes and VM accessibility seeding. Explicit build commands outside the shim should use
`python3 ops/autonomous/heavy-run.py run -- COMMAND ...`. So does every model or segmenter run, background runs
included (owner, 2026-10-31, after unlocked Vision and kraken runs beside two other sessions exhausted memory and
the Mac panicked). Those tools are called by absolute path, which a PATH shim never sees, so
`.claude/hooks/heavy-unlocked.sh` refuses kraken, ketos, layout-order and mlx_vlm outside `heavy-run.py` or
run-guarded.sh in unattended sessions (`tests/prove-heavy-unlocked.sh`, a gate step). A script that runs them
itself is not seen by the hook; the session prompt tells sessions to wrap it.

Nested calls reuse ownership only after checking the token and the published child session/ancestry.
The lock has no age expiry. Child-session and nested-entry records protect surviving tools even if the supervisor
is killed and a tool closes its inherited descriptor; corrupt or uninspectable records refuse work.
TERM/INT/HUP forward to the supervisor's own child group, and ownership lasts through cleanup and
background descendants in those registered sessions. A hung surviving tool retains ownership for inspection.
Fresh waiter records count as watchdog work only when their PID birth, ancestry and competing live
owner validate. Stale records cannot spare a wedged session. The outer session backstop still applies.
The gate holds no lock as a whole (efficiency plan round 2, 2026-10-07): its light block runs first and
unlocked, and each heavy step — the three app builds and unit suites, the Processor launch, tag-vocabulary,
the paid OCR smoke, the VM lane — takes the lock for itself through the shim or `heavy-enter.sh`, including
when the gate is run by hand. The daemon's execution cap skips
every poll during which a step of the gate is queued for the lock (`heavy-run.py waiting`). Both VM routes
acquire heavy ownership before the VM lock, whose age never evicts a live owner.

`tests/prove-heavy.sh` drives scratch contention, nesting, failure/cancellation/crash, copied-token
refusal, the real watchdog and gate timer, and the GUI/sandbox boundaries without launching an app or
VM. The sharing proof uses short command labels for its scratch history and checks admission and waiting
against a holder that stays live until explicitly released. It is a health-gate step.
Set `AUTONOMOUS_HEAVY_STATE` to scratch for standalone harness runs.
Source changes take effect at the next owner restart; sessions never alter installed runtime state.

Hold time (efficiency plan, 2026-10-07): each held job appends `start, end, seconds held, holder, command` to
`$AUTONOMOUS_HEAVY_STATE/holds.log` (bounded to its newest 2,000 lines past 512 KB); `waits.log` beside it has
the queueing time. When the Agent Manager is installed, its load sampler (`heavy-lock _sample`) also adds one
record per job to the manager's `heavy-jobs.log`; a scratch `MAC_HEAVY_LOCK` without a scratch
`AGENT_MANAGER_STATE` samples nothing.

### One heavy job per Mac, shared with Vision OCR (W35.machine-lock)

`heavy.lock` serialises only this project. With it, `heavy-run.py` also takes the Mac-wide lock and holds
it until the child session ends. Xcode helpers do not count (W40.fix-heavy-run-xcode-helpers: a finished
`xcodebuild test` left DTServiceHub in its session and held the lock 8.5 h on 2026-10-22): once the command
has exited and only `XCODE_HELPERS` (DTServiceHub, SimulatorTrampoline, XCBBuildService, SWBBuildService)
are left, with no nested member live, they get a 5 s grace and are then ended, each logged to stderr and
`heavy/helpers.log`; any other survivor still holds the lock. If the supervisor died first, the helpers hold
`heavy.lock`'s inherited descriptor, so a blocked waiter checks every 5 s and ends them once the owner is
otherwise gone. Since Agent Manager R6 (2026-10-08) that is the manager's `bin/heavy-lock`
whenever it is installed (`AGENT_MANAGER_HEAVY_LOCK`, default `~/Claude/Agent Manager/bin/heavy-lock`):
`heavy-run.py` loads it as a module and drives one `Taker` per job, so there is one lock implementation on
the Mac. The job is then the holder `heavy-lock status` names (project `archive-suite`, the supervisor's
pid), a waiter here is in the manager's queue (listed by `status`, found by `waiting-under`), and the queue
is first come, first served across projects: before this, back-to-back VM jobs held the old lock one after
another and a Vision OCR waiter polling every 5 s never got in, while the manager's own lock read free. The
manager's taker holds its kernel flock AND the old mkdir lock, so everything below that reads or waits on
`~/.local/state/mac-heavy.lock` still sees the job. When the manager is missing or will not load, or on a
scratch `MAC_HEAVY_LOCK` without a scratch `AGENT_MANAGER_STATE` (every harness), `heavy-run.py` falls back
to `mac-heavy-lock.py`'s mkdir protocol directly, as before: the manager is never required.
At the cutover a job already holding only the old mkdir lock (code from before R6) blocks a new taker, which
waits for it; a waiter still running the old code waits for a new holder's mkdir lock. Neither direction can
make a second holder. Once loaded, a manager error that leaves the job holding nothing (an unwritable manager
state, say) is logged and that job takes the mkdir lock instead of being refused. A job that defers to an
earlier waiter in the manager's queue (both locks free meanwhile) records that waiter's pid in its heartbeat
(`queued`), and `heavy-run.py waiting` counts it as a Mac wait unless that waiter is inside the session, so the
watchdog, the wall backstop and the gate cap treat it like any other queue time. The manager does not apply
its memory-pressure gate to this project's jobs, and a waiter that gate holds back holds no place in the queue,
so this project runs under critical pressure as it did before R6. It TRIES the Mac lock once while holding `heavy.lock` and backs off (releasing `heavy.lock`) when the Mac
lock is busy, never waiting for one lock while holding the other: a hand-run `mac-heavy-lock.py run` holder
whose command then needs `heavy.lock` would otherwise deadlock.
**Two jobs at once, when the manager shares (pilot, 2026-11-12).** When the Agent Manager's policy turns
`heavy_share` on for this project (`heavy-lock`'s `share_slots("archive-suite")` answers 2), `heavy-run.py` has a
second slot, `heavy.2.lock` with `owner.2.json`, tried after `heavy.lock` on every poll and taken the same way. The
manager decides whether the job may run beside the one already holding: both projects share, memory pressure is
normal, they are not two VM runs, and their expected memory peaks (each kind's highest recent footprint in
`heavy-jobs.log`, a VM guest included) fit its budget; otherwise the job queues as before. Nesting finds its token in
either owner record, and `waiting`, the orphaned-helper sweep and `worker-state.py` read both. With sharing off
there is one slot and nothing here changes. Agent Manager README, "Sharing the heavy lock".
Vision OCR speaks the same wire protocol with its own bash helper (`ops/autonomous/mac-heavy-lock.sh`
there, its `mac-heavy-lock` item), so neither repo depends on the other — the protocol in this helper's
header is the contract; change both sides together. In short: an `mkdir` lock directory with an `owner`
file (pid, project, label, start epoch, started), a `<lock>.reclaim` mkdir mutex around every stale
reclaim, and `mac-heavy.log` beside it with one line per wait and per reclaim. A dead or recycled owner
pid is stale and is reclaimed by the next taker; a taker waits rather than failing; `MAC_HEAVY_HELD=1`
(exported to the holder's command) or a holder that is an ancestor means nested, taking nothing. Checked
against Vision OCR's helper by hand on 2026-10-06: mixed takers serialised, each reclaimed the other's
dead holder, nesting crossed. A drift in either side's format is not caught by either repo's gate. The wait keeps heavy-run's waiter heartbeat fresh (marked `mac`,
so a heavy.lock spin with no live owner is not spared), so the watchdog spares it, and
`--ready` (which starts the gate's execution cap) is written only once both locks are held.
`python3 ops/autonomous/mac-heavy-lock.py status` shows the holder; `... run -- CMD` wraps a command by hand.
Run as a command, `mac-heavy-lock.py` now hands over to the Agent Manager's shared helper when that is
installed and executable (`AGENT_MANAGER_HEAVY_LOCK`, default `~/Claude/Agent Manager/bin/heavy-lock`): it
execs it with the same arguments plus `--project archive-suite`, the options before the action
spelled out first (`--label=x` and `--proj x` as argparse reads them; anything it would reject falls back).
That helper takes a kernel flock and this
mkdir lock both, so takers here still see it; its `status` reads differently and exits 1 while held.
Without the manager, or with `--lock`, the command runs as before. `heavy-run.py` and `worker-state.py`
import its functions: the fallback, and the readers of the old lock's owner record (`waiting`, the
`heavy_busy` selection order), which stay correct while the manager keeps writing that record.
Known limit: a SIGKILLed supervisor whose child session survives frees the Mac lock early (the manager's
flock belongs to the supervisor process, and the old lock's pid is dead), though `heavy.lock` still
protects this project. `tests/prove-mac-heavy-lock.sh` (a gate step)
uses a scratch `MAC_HEAVY_LOCK`, never the real one, and a missing `AGENT_MANAGER_HEAVY_LOCK` for the
fallback; its delegate part runs a scratch copy of the manager's helper (`AGENT_MANAGER_HEAVY_LOCK_SOURCE`,
default the installed one) and says SKIP when there is none. That part pins `HEAVY_LOCK_SYSCTL` to a fake
reading normal, so the Mac's real memory pressure cannot make the gate step wait, and caps each call at 60 s.
Its R6 part proves, on the same scratch copy, that a `heavy-run.py` job is the manager's holder, that a
manager waiter queued during it goes before this project's next back-to-back job (SKIP, said so, while the
installed helper predates the queue), that nested takers inside a held job take nothing, that an old-code
holder and a new job never overlap in either order, and that the opposite lock order still finishes; three
`heavy-run.py` mutants each turn one of those red.

## Item claims and shared plan edits (W35.claims)

On the next owner restart, the serial supervisor reserves the item before launching its CLI. Each session
gets an overriding assignment in its prompt and writes engine/session artifacts under `$STATE/worker-1/`;
root session paths mirror worker 1 for existing status readers. Other worker IDs have separate artifacts.
An intentional owner stop records a cleanup marker: confirmed-dead worker claims and locks retire at once,
while live tools stay protected; a restart retries that cleanup before the engine guard. Ordinary crash
expiry still uses `AUTONOMOUS_STALE`. Starting several workers remains W35.workers. Heavy work already shares one lock (above).

`worker-state.py` serializes selection with `coordination.lock`, then atomically creates `claims/<TAG>`.
The claim records the supervisor and CLI process birth identities, token, worker, lane, start time and
registered worktree. A live owner is protected at any age; a dead owner expires after `AUTONOMOUS_STALE`.
Interrupted empty creation expires on that interval, known interrupted metadata writes recover, and corrupt
or unexpected content stays preserved with an explicit error. Tokens prevent delayed cleanup from dropping
another worker's claim. The CLI publishes its identity before exec, so supervisor death cannot leave an
unclaimed surviving CLI. Its separate OS session keeps surviving tool descendants protected too; watchdog
termination snapshots also pin descendants that made their own session. Session EXIT retains a claim until
the CLI and its protected descendants finish or expire as confirmed dead. A victim that disappears before
its escaped session can be identified requires inspection: the claim is preserved and the daemon parks
instead of retrying forever or letting upkeep touch an ambiguous worktree. A release refused because a
straggler in the session still runs stamps `release_refused`; once the supervisor and the CLI are both gone,
that claim expires one hour after the first refusal (`AUTONOMOUS_PRESERVED_CLAIM_TTL`, default 3600 s — longer
than the longest heavy job a finished session can leave running). Nothing is signalled. A process that exits
anywhere on the Mac between release's `ps` snapshot and its session lookup is placed by its live group
leader, or costs a rescan, never a refused release.

The resolver hides claimed tags and conflicting `(lane: …)` items. A lane names the files an item may edit:
`reader`, `notes`, `processor` (each app's tree; or narrower `processor-capture`, `processor-ocr`, `processor-views` sub-lanes, which run beside each other while still conflicting with bare `processor`; owner, 2026-12-16), `core` (reads ArchiveCore without editing it), `segbench`
(the segmentation bench), `ops` (ops/autonomous), `gui` (ops/gui and the VM runner), `docs` (verification and
plan documents), `colab` (an item whose work runs on Colab and edits no app or bench source: it writes only its own
item notes, results and output folders, so it runs beside any lane; owner, 2026-12-08, so that a long Colab run
stops holding the `processor` and `segbench` lanes; it still takes the heavy lock for any Mac-side build or batch),
`bench` (a bench item that builds its own truth set or measurement and writes only its own scripts, results and item notes, never the shared routes table, figures, prototype or training script; bench items run beside each other and beside `segbench`; owner, 2026-12-08), or `suite`. `bench` and `colab` are open lanes in the Agent Manager registry: two items that share only open lanes do not conflict. A `colab` item also runs in a fourth place beside the three ordinary ones, and only there (Agent Manager `workers.extra`). A list `(lane: notes,reader)` is a set: two items conflict when their sets share a
lane. An unlabelled item uses `suite`, which conflicts with every lane, and anything that edits `packages/`,
`SPEC/` or code several apps share stays `suite`. **Trial C (owner, 2026-12-08 walkthrough; a one-week trial from
2026-12-09, Agent Manager `analysis/GEMINI-ORCHESTRATOR-2026-12-08.md`):** when you file an item, give it `suite`
only when it will edit shared build or test files: `packages/`, `SPEC/`, code several apps share, or the repository's
shared build and test scripts and harnesses. Every other item gets the lane of the app or area whose files it edits
(a list when it edits two, such as `(lane: notes,reader)`), even when it reads or runs other apps' code. A `suite`
item stops every other session, so an item filed there by habit holds up the whole queue. If an item turns out to need
a shared file, change its lane to `suite` in both the plan and SUITE_TODO before editing it; claims and the merge
checks still catch a direct conflict. Every open item in the plan and SUITE_TODO carries a lane
(efficiency plan, 2026-10-07: until then every item was `suite`, so two workers never overlapped). A doc-budget fix, gate fix or paced review takes a suite
claim instead of a normal queue item. Housekeeping, tidy and every compaction call hold the coordinator lock
through their entire operation and defer when any worker is in flight. Their children inherit the locks;
compaction also holds the stable plan lock, so a coordinator crash does not unlock ongoing mutations.

A lane says which files an item edits; a `(uses: …)` tag says which machine resource it needs (W35.uses-tags,
efficiency plan item 12): `light` (no heavy lock — bash, lint, Python, a read-only survey, a cloud API), `build`
(xcodebuild or swift under the heavy lock), `vm` (the Tart VM), `model:N` (an on-device model needing N GB),
`machine` (needs the Mac to itself, e.g. a timing run), `paid` (spends API money), `long-clock` (long clock time,
few tokens: a Colab run, a long VM suite or benchmark batch the session mostly waits on; it is a token profile, not a
resource, so it goes beside the resource values, e.g. `(uses: light,long-clock)`); a list `(uses: build,vm)` is
allowed. Late in a subscription's week, when ordinary items would spend what is left before the reset but
`long-clock` items alone would about use it up, the Agent Manager gives that subscription only `long-clock` items
(owner, 2026-12-08; Agent Manager README, "The end-of-week mode": the thresholds are its pool keys and the rates are
measured from the sessions). Mark an item `long-clock` only when its sessions mostly wait on a run elsewhere. The last `(uses…)` on the item's line is its tag, so a title may quote one first. An untagged item reads
as `build`; a malformed tag or unknown value is refused, not defaulted: `worker-state.py reserve` skips that item
and prints `refused TAG: …` to the worker log, and `check-tracker-sync.sh` fails the gate with `BAD USES TAG` so
the item cannot starve quietly. A `(cluster: farmshare)` or `(cluster: sherlock)` marker (W46, 2026-10-21) names an
item that needs a cluster; it is deliberately not a uses value, which `worker-state.py` and the Agent Manager would
refuse, and nothing reads it until W46.engine-cluster. Reservation returns
`tag<TAB>token<TAB>uses<TAB>text` and records `uses` in the claim. It is deliberately not `needs:`, which the
hold test reads as an owner hold. Every open item in both trackers carries one.

Selection reads it in one case (W35.uses-slot): while the heavy lock is held or queued, `reserve` takes the
first actionable item whose uses is `light` alone ahead of higher-priority work, because a slot that starts a
build then spends itself waiting (39 waits, about 125 minutes, on 6 Oct). "Busy" is a live owner of this repo's
heavy lock, a waiter for it with a fresh heartbeat, or a live holder of the Mac-wide lock (any project). With
the lock free, or no light item available, priority order is unchanged. Lanes, claims, holds and the worker
limit still apply, and pacing is untouched: it decides whether a slot starts at all, before `reserve` runs.
An unreadable heavy record counts as free, since this only reorders. A reordering logs
`heavy lock busy; light X ahead of Y` to the worker log. Both changes take effect at the next owner restart.

Assigned sessions use `bash ops/autonomous/plan-edit.sh "$PLAN" complete TAG SHA RESULT`, `log TEXT`,
`report TEXT`, `append '## SECTION' TEXT`, or `add TAG AFTER-TAG TEXT`, which files a new `- [ ] TEXT` queue
line after AFTER-TAG's item (TEXT must begin with TAG; a tag already in the plan is refused; a COMPLETE queue
reopens). File the SUITE_TODO entry in the same commit, with the same tag, lane and uses. `block TAG TAG-owner-ok QUESTION` atomically adds the queue
prerequisite and HOLD gate; mirror the dependency into SUITE_TODO in the same commit. Completion changes
RUN STATUS only when no real unchecked queue entry remains, using the resolver's fence/blockquote/indent
rules. Register an isolated worktree with `worker-state.py --state "$STATE" --repo "$REPO" worktree TAG TOKEN
"$PWD"` using the token supplied in the assignment. Codex escalates this process-inspecting helper outside
the sandbox. All operations use scratch fixtures in `tests/prove-worker-claims.sh`, wired into the health gate.

Tier P is reserved for the Processor guided-session pack and its unfinished prerequisites (owner, 2026-11-22).
The locked plan editor derives membership from the pack's dependencies, including work those dependencies
need. Filing a follow-up beside a Tier P item only gives it priority if the pack actually requires it.
Add or remove the real prerequisite with the plan editor to change what the pack waits for. The policy
check detects manual edits that leave Tier P out of sync.

## Several workers and subscription lanes (W35.workers)

The default remains one worker on the chosen subscription. The owner can opt into both with
`daemon.sh start --agent both`, or two workers on each enabled lane with
`daemon.sh start --agent both --workers 2`. `--workers` accepts 1 or 2 per lane, or 3 with `--agent claude` alone (W35.three-workers), and is saved in
`$STATE/max-workers` for crash relaunches. `AUTONOMOUS_MAX_WORKERS=1` overrides the saved count.
The ordinary single-agent, one-worker loop keeps its existing path; changing source does not change
an already installed supervisor. An owner-enabled `restart-on-source-change` flag lets the daemon
refresh committed source at a drained boundary under launchd, including changes to imported supervisor
helpers. The parent exits cleanly for KeepAlive to relaunch; worker children never install runtime files.
An automatic refresh retains the run generation and its counters. Direct starts/restarts remain owner actions. The first real multi-worker run
remains W35.live.

Parallel mode uses a single, kernel-locked supervisor and one-cycle workers. Each gets its own
`worker-N/` engine lock, stream, last answer, usage reading/ledger and retry counters. Root session
and usage paths retain the worker-1 view, preserving regular legacy files before making aliases.
`daemon.sh status` and STATUS.md list each worker's subscription, claimed item, pause or stopped state.
Worker IDs are independent of an item's `(lane: …)` conflict territory.
Unlabelled items remain suite-wide claims, so extra slots do not bypass file-conflict safety.

Starts are globally staggered by at least 60 seconds, including replacements and delayed worker
initialization; a separate start lock sits immediately before CLI exec. Each subscription pauses
independently when a sibling's current usage reading reaches the existing 95% threshold or records
a cutoff. Codex also refreshes its account-wide rollout reading. Exhaustion cannot be overwritten by
an older sibling sample, and the reset slack is observed. A session's no-argument usage command
reads its own worker's agent, including Codex workers while the root choice is `both`.

Claims and pending starts both occupy capacity. Surviving CLI/tool claims remain protected after
supervisor death and count against the correct subscription. Ambiguous claims stop new dispatch
and retain their files. A worker park stops refills while other owned sessions finish; only the
supervisor requests the durable global park. Automatic crash relaunches preserve retry counters and
park reasons, including reasons published while the supervisor was absent. An explicit owner start
writes a new run generation and resets those counters/markers across the previous worker layout.

Global disk/document/gate checks, housekeeping and compaction run only after all workers drain,
under the existing idle coordinator and canonical plan lock. Periodic drain points prevent upkeep
starvation; a pending document/gate repair stops ordinary refills immediately and takes one suite
claim after draining. Owner-stop reconciliation precedes idle locking. Idle queue reads use the
coordinator's known-empty claim view, avoiding nested lock acquisition. Worker children never run
shared upkeep or overwrite the global status file, and retain their backoff between cycles.

`tests/prove-worker-supervisor.sh` is a health-gate step: scratch scheduler/claim/recovery proofs,
actual shell startup, harmless CLI subprocesses, and a complete two-lane dispatch with a real
60-second start gap. Delayed-start cases also use a controlled clock. Existing daemon
and claim harnesses cover the session watchdog and CLI argument paths. These fixtures do not prove
real subscription throughput or owner acceptance; W35.live measures those after W35.pace.

### Pace-aware slots (W35.pace)

With `--workers 2`, a lane runs its second worker only while it is under pace; the limit is a ceiling,
not a target. Each supervisor poll, `usage-pace.py` takes the HIGHEST current reading across all sources
(usage only rises within a window; file mtimes say nothing about the last reading): Claude
`rate_limit_event` lines in every Claude worker's `last-session.log` plus Vision OCR's
(`AUTONOMOUS_SHARED_USAGE_LOGS`, default `~/.local/state/visionocr-autonomous/last-session.log`), and
Codex `rate_limits` in rollouts touched within six hours. With elapsed as the share of a window's time gone:

| band | rule | slots |
|---|---|---|
| wide | used < elapsed − 0.25 and used < 0.60 | the lane limit (3 with `--workers 3`) |
| grow | used < elapsed − 0.10 and used < 0.80 | 2, or keep a third already running |
| tight | used > elapsed + 0.15 or used > 0.85 | 1 |
| steady | between | the previous count (no flapping), but not a third |
| unknown | no current five-hour reading | 1 |

The five-hour window sets the band. The weekly window can only hold a lane back: tight against the week's
elapsed share forces one worker, but it never blocks grow (which, read literally, it would for ~17 h after
every weekly reset). The Claude CLI has only been seen to report weekly rejections, so in practice the weekly
gate is Codex's. Claude readings are account-wide, so Vision OCR's spend counts and it keeps priority. Pacing
never goes below one worker and never stops a running session. The existing 95%/cutoff pause still idles the
lane. Changes are logged to `$STATE/pace.log` (time, lane, band, slots, readings); `daemon.sh status` shows the
current band. `AUTONOMOUS_PACE=0` restores the fixed W35.workers count; one worker never reads usage for pacing. Any unreadable or malformed source reads as unknown, never a crash.
Proof: `tests/prove-usage-pace.sh` in the health gate (fixture lines in the real CLI shapes, scratch files only).

**A third Claude worker (W35.three-workers, owner 2026-10-06/07, the larger Claude plan).** `--workers 3` is
Claude-only. With a limit of two, wide and grow act alike, so a two-worker lane is unchanged. A third session
also needs the Mac, which is the real limit (18 GB; at 8 GB the GUI VM alone drove swap to 10.7 of 11.2 GB): the
supervisor starts it only when `kern.memorystatus_vm_pressure_level` reads normal (1), swap in use
(`vm.swapusage`) is at most a quarter of RAM (`AUTONOMOUS_THIRD_SWAP_SHARE`, default 0.25 — measured against RAM
because macOS grows the swap total on demand), and no heavy job in the Agent Manager's load log
(`~/.local/state/agent-manager/heavy-jobs.log`, `AUTONOMOUS_HEAVY_JOBS_LOG`) ended in the last 30 minutes with
pressure above normal. An unreadable reading holds the third slot, never the first two. The gate is checked only
when starting a third session; it never stops a running one. Holds and releases go to `daemon.log`, once per change.
`AUTONOMOUS_PACE=0` gives a fixed two, never a fixed three: the third slot always needs the wide band.

### Measuring a multi-worker run (W35.live)

`ops/autonomous/measure-workers.py` (read-only) compares the run before and after the split, which defaults to
the first `pace.log` line (only a `--workers 2` supervisor writes one; `--split` overrides, `--since` sets the
start, default 7 days). It reports each five-hour window's peak reading and whether it was cut (windows that
straddle the split are listed but kept out of both means); only the one-worker loop writes `wait` rows, so a two-worker cut shows only through its session rows, items finished per day from `SUITE_TODO_DONE.md`
on `origin/main`, collisions — an item finished twice, git `CONFLICT` lines in the retained Claude session
logs (the last two per worker, so an undercount), and heavy-lock waits, which `heavy-run.py` appends to
`$STATE/heavy/waits.log` (start, seconds waited, command) whenever an entry had to wait, also split by how many
sessions the ledgers show running when the wait began (0 = a gate or upkeep run between sessions) — and minutes at
each slot count. Proof: `tests/prove-measure-workers.sh` in the health gate (fixture state and a scratch repo).

**Usage left unspent (W35.unspent).** `measure-workers.py --unspent` prints one line per subscription, which
`status-digest.sh` shows as *Unspent*: the share of each five-hour window not spent over the last 24 h and
7 days (100 − peak, or 0 for a window a session was cut by, weighted by the window's hours in the period), plus
the weekly limit where a reading carries it — Codex's `secondary`; Claude's events carried none as of
2026-10-07. Hours no window's reading covers are shown as "no reading", never folded into either side, and a
window not yet reset is left out (it is not over). Claude reads this daemon's ledgers and Vision OCR's (same
account; each ledger read by its header); a ledger window whose reset is a Codex window's ran under Codex and
is counted there instead. Codex reads `~/.codex/sessions` rollouts (account-wide; ~1 s over a week's). Peaks
are what sessions read, so use after a window's last reading is unseen and the unspent share is an upper bound.

## Install / run

> **Renamed 2026-08-06 (owner):** this script was `arm.sh` and its verb was `arm`; it is now
> **`daemon.sh`** with **`start`**. A bare `./ops/autonomous/daemon.sh` still means `start`, but the old
> `arm` verb is rejected rather than silently aliased — two spellings for one command is how docs drift.

The owner manages Archive Suite in Agent Manager. Its CLI provides `manager.py status`,
`manager.py start "Archive Suite"` and `manager.py stop "Archive Suite"`. The engine runs as
`com.agentmanager.run.archive-suite`. The `daemon.sh` wrapper described in the older sections below
controls the retired runner only. Use the [manual queue runbook](CODEX_RUNBOOK.md) for an owner-approved handoff.

### Choosing the agent

Agent Manager's registry lists both Claude and Codex. The engine uses queue eligibility, available capacity
and grant policy to select the agent for each item. Both agents use the same plan, queue and resume prompt.

What differs under codex, and why:

- **Model and effort.** Agent Manager starts unmarked Codex work on GPT-6.2 Sol Medium and applies its Codex
  escalation policy and per-item overrides. Agent Manager's registry and policy are the routing authority.
- **The CLI.** The ChatGPT app ships it at `/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/
  Contents/MacOS/codex`. Agent Manager checks `AGENT_ENGINE_CODEX` and `~/.local/bin/codex` before the bundled CLI.
- **The prompt.** `codex-preamble.txt` goes in front of the same `resume-prompt.txt`. It says: one item, then
  stop (the runbook's keep-going loop is the daemon's job here); hooks do not run, so the screen rule and the
  same-commit docs rule are the session's own; the claude deny list as a list of commands never to run; the
  Codex commit trailer; how to treat Claude-only tools.
- **Permissions.** `--approve-for-me`: codex's workspace-write sandbox, the one the owner's interactive Codex
  sessions use, with each escalation (network, a write outside the writable roots) decided by codex's automatic
  reviewer rather than a person. `--add-dir` makes the repo's parent (for the `../suite-wt-*` worktrees) and the
  state directory writable. **Never `--dangerously-bypass-approvals-and-sandbox`.**
- **Accepted gap: no mechanical deny list.** Claude's `--disallowedTools` has no codex flag. Codex's execpolicy
  `.rules` files can forbid commands, but they load from `~/.codex/rules` or the project, so they would also bind
  the owner's interactive Codex sessions; that was not done unasked. Under codex the deny list is a rule in the
  preamble, backed by the sandbox and the reviewer.
- **Session bounds.** Codex uses its subscription allowance. Agent Manager enforces the wall and quiet limits.
- **The usage window.** `usage-window.sh` reads account-wide Codex rollout readings by duration. It reports
  the active five-hour window when available and the weekly window when it is the only one or is exhausted.
  The shared resume prompt applies its checkpoint and delegation thresholds to the reported window. Agent
  Manager handles admission and usage-limit waits for the queue.
- **The heartbeat.** `--json` emits one event per item but no token deltas, and codex runs its subagents inside
  its own process, so neither the stream nor a child process shows a codex session that is thinking or
  delegating. Its rollout files do grow meanwhile, so the watchdog also spares a session while any rollout born
  after the session started was written within the watchdog's quiet limit.
- **Agent detection.** `usage-window.sh` reads the worker's agent file, with the project state file as a legacy
  fallback. Agent Manager writes each worker's agent assignment.

`tests/prove-codex-agent.sh` covers the retired runner with a stub CLI. Agent Manager's engine tests cover the
current dispatch and watchdog.

### A red health gate goes to a fix session first (owner, 2026-10-05)

"Daemon parked again. Set this up so I don't need to tell you this." Every park that week was a test the daemon
could have repaired (a fixture count, a flaky Processor recovery check, Notes' order-dependent VM suite), and a
parked daemon repairs nothing. So a code red that survives the gate's own retry no longer parks: the daemon
writes `$STATE/gate-fix` — the failing steps, the command the gate runs for each, the log's tail — and the next
session takes it as its ONE item (resume prompt STEP 1.5, GATE-FIX). The request is retired when a gate run is GREEN. Parking
remains the backstop: after `AUTONOMOUS_GATEFIX_MAX` (3) fix sessions that committed and left the gate red, the
run parks with a note saying so; a session that commits nothing (killed, cut off) does not use up an attempt.
`AUTONOMOUS_GATEFIX_MAX=0` restores the old park-at-once. Proof: `tests/prove-gate-fix.sh` (a gate step).
The proof observes event and file witnesses in scratch state; its RED-to-GREEN transition stays in the same
fixture daemon. Each fixture owns a process group that is reaped before resetting state, including on TERM/INT.
`GATEFIX_FIXTURE_DELAY=8 bash ops/autonomous/tests/prove-gate-fix.sh` keeps the fake session in flight to
exercise scheduling without changing the gate or its assertions. The committed-attempt case observes each
successful scratch commit before waiting for the final park; every step keeps the same bounded deadline.
`GATEFIX_FIXTURE_ATTEMPT_DELAY=8` stresses those two sessions. Failures retain the failing case’s fixture log at the
printed `ARTIFACT` path.

### Sharing the Mac with Vision OCR: `yield-check.sh` (owner, 2026-10-04/05)

Vision OCR has priority; Archive Suite takes the spare capacity. In practice the two run on different
subscriptions — Vision OCR's daemon on Claude, this one on Codex (`start --agent codex`) — so neither spends the
other's window. **All work runs at any time, including while the owner uses the Mac.** There is no rule that work
waits for a free computer, and none should be added (owner, 2026-10-05: "I don't want to set a standard precedent
that the daemon holds work for when the computer is free"). The single exception is Vision OCR's **model
bake-off**, which times every page and uses up to 11 GB of this 18 GB Mac: Archive Suite waits while the bake-off
runs, and only then, and the bake-off itself is run when the owner is not using the Mac. Before each cycle's gate
and session the daemon runs `yield-check.sh`; exit 0 means wait (logged once, and the idle stopwatch is cleared so
a long bake-off cannot park the run). A session already running is never stopped. Override the check with
`AUTONOMOUS_YIELD_CMD`; proof in `tests/prove-codex-agent.sh` §[7]. Lending a subscription across projects, and
two workers on one queue, are the `W35.*` items (`execution-plans/parallel-workers/00-plan.md`).

The committed copies here are the source of truth; install to the runtime location:

```bash
REPO="$(pwd)"     # this checkout — the daemon and the prompt both need it as a literal path
cp ops/autonomous/archive-suite-autonomous.sh ~/.local/bin/ && chmod +x ~/.local/bin/archive-suite-autonomous.sh
# The committed prompt carries a __REPO__ placeholder instead of one machine's absolute path, so it is
# RENDERED rather than copied. `daemon.sh` does this for you; by hand it is a sed.
sed "s|__REPO__|$REPO|g" ops/autonomous/resume-prompt.txt > ~/.local/state/archive-autonomous/resume-prompt.txt
```

Running the daemon by hand needs `AUTONOMOUS_REPO` set too — it is installed outside any checkout, so it
cannot find the repo itself and **refuses to start** rather than guessing:
`AUTONOMOUS_REPO="$REPO" ~/.local/bin/archive-suite-autonomous.sh`. Under launchd, `daemon.sh` renders it
into the plist's `EnvironmentVariables`.

**Default — crash-restart under launchd (`./ops/autonomous/daemon.sh start`; WS1, default since 2026-07-17).** The
daemon runs under a launchd LaunchAgent with **`KeepAlive=true`**, so a **crash / OOM / stray kill
auto-restarts** it — motivated by a real 2026-07-17 death where the daemon was TERMed mid-session and nothing
brought it back. The model is simple: **the only thing that stops it is a `launchctl bootout`**, which every
intentional stop performs (`daemon.sh stop`, park, plan-COMPLETE); any other death leaves the job registered, so
launchd relaunches (throttled to 60s). Proven on-machine by `tests/prove-keepalive.sh`; the dispatch (that
bare `arm` selects this) by `tests/prove-daemon-dispatch.sh`.
- **Survives a daemon crash — and, while the job is installed, a logout/reboot too.** ⚠️ This bullet said the
  opposite until 2026-08-16 (`W32.plist-relogin`), and the inference was backwards: "a LaunchAgent only loads
  at GUI login" is exactly *why* it comes back — it loads at the NEXT login. `launchctl bootout` unloads the
  job from the current `gui/$UID` domain and writes no persistent disable, so with the plist still in
  `~/Library/LaunchAgents` (`RunAtLoad=true`) the daemon restarted itself at the next login. Observed:
  hard power-off 2026-08-05 15:25 (no `daemon down` line), boot 21:56:53, `daemon up (pid 1701)` 22:00:20,
  no human involved. **`stop`, a park and a plan-COMPLETE now delete the plist**, so an intentional stop
  outlives the login session and starting the daemon stays the owner's decision alone. `start` reinstalls it.
- May log `Operation not permitted` until `/bin/bash` has **Full Disk Access** (System Settings → Privacy).

**Opt-in — detached nohup (`./ops/autonomous/daemon.sh nohup`).** macOS has **no `setsid`**, so a subshell +
`nohup` detaches the loop so it survives the launching command returning (equivalent to
`( nohup ~/.local/bin/archive-suite-autonomous.sh >…/nohup.out 2>&1 & )`). It runs while this login session is
alive and inherits its `~/Desktop`/screen (TCC) grant. (That host-screen grant used to matter for GUI-verify;
it no longer does — GUI runs off-screen in the Tart VM regardless of supervisor, `ops/gui/README.md` §3.)
Downside: **no crash-restart** (a crash just stops it). If the launching terminal
closes, the daemon stops — fine by design: all state is durable in the plan + `git`, so a stop loses nothing
and the next `daemon.sh start` continues the queue. **We deliberately do NOT chase reboot/close durability.**

## Stop / status

```bash
tail -f ~/.local/state/archive-autonomous/daemon.log            # cadence + rc of each resume
tail -f ~/.local/state/archive-autonomous/last-session.log      # the most recent resume's transcript
./ops/autonomous/daemon.sh stop                                    # STOP either mode (boots out the launchd job, THEN kills)
```
`daemon.sh stop` is the right stopper in both modes: under `keepalive` a bare `pkill` would just be relaunched by
launchd, so `stop` boots out the job first. (`daemon.sh status --details` shows which mode is in force, under
*restart on crash*.)
`./daemon.sh status` opens with a plain-language **state line** — *Working now* / *Working on W…* / *Paused — it hit the usage cap*
/ *Waiting to retry — runnable work remains* / *Running, but no eligible work is queued* / *Stopped itself* / *Set to run, but not running right now* /
*Not running* — so a parked run is never mistaken for a crash, and a throttled one is never mistaken for an
empty queue. The daemon self-terminates when the plan's `RUN STATUS:` line
reads `COMPLETE`, **or** when it parks (see below).

## Idle backoff + auto-park (added 2026-07-16)

**The problem it fixes.** The loop used to fire every `INTERVAL` (90 s) unconditionally and only ever stop on
`RUN STATUS: COMPLETE` — which a session sets *only* after finishing the **last** `[ ]` item. So a run whose
queue was non-empty but every remaining item was **blocked** (owner-gated / GUI-gated / deliberately skipped)
had no terminal state and spun forever. Two real waste modes, both observed 2026-07-16:
- **A — usage window exhausted:** `claude` fast-fails `rc=1` in ~3 s → ~40 pointless spawns/hour for hours.
- **B — nothing actionable:** a *full* session (reads a ~250 KB plan + `SUITE_TODO` + `git log`, up to
  `--max-budget-usd`) burns real tokens to re-reach "nothing to do", every 90 s.

**The mechanism.** Any cycle that **advances nothing** doubles the gap (`INTERVAL` → `MAXBACKOFF`, default
30 min); any progress resets it to `INTERVAL`; `IDLE_STOP` (default **72 h**) of *unbroken* no-progress **parks**
the run — a clean stop with a loud, owner-visible signal (`daemon.log` + `~/Desktop/ARCHIVE-SUITE-RUN-PARKED.txt`
+ a notification). Park deliberately leaves `RUN STATUS: IN_PROGRESS`, so a plain restart resumes with no edit.
`IDLE_STOP` is **72 h** (not 6 h) so a long usage-cap outage doesn't self-park a healthy multi-day run: a
consecutive run of usage fast-fails all count as unbroken no-progress, and a *weekly* cap can exceed the
~5 h rolling window, so a 6 h idle clock would park a run that is merely *waiting for the window to reopen*.

**Progress is *derived*, never self-reported.** A cycle counts as progress iff a **work fingerprint** moved —
`sha256(git HEAD + plan '^RUN STATUS:' line + plan '## WORK QUEUE' section)`. The model
can't forget to set a flag, and a session that *believes* it worked can't lie past an unchanged fingerprint.
Exit code does **not** gate it: a session that ships a commit then gets killed (budget/watchdog) still moved
the fingerprint and resets the backoff; a usage fast-fail can't move it and falls through to no-progress.
- **Excluded on purpose:** the plan's `## Session Log` / `## Daemon Report` / `## E2E findings`. A no-op
  session still appends its reasoning there, so hashing that churn would reset the backoff every cycle and
  silently restore the old spin. `SUITE_TODO.md` is tracked, so it rides in `git HEAD`.
- **Accelerator, not gate.** It is tempting to *skip* firing while the fingerprint is unchanged. That was
  **rejected on evidence:** on 2026-07-16 a 09:34 session concluded "nothing actionable", then at 10:40 —
  identical HEAD and queue — a session found real work and shipped the code-signing fix
  (`496d202`). Sessions are **nondeterministic**, so "same inputs ⇒ same conclusion" is false; the fingerprint
  only *accelerates* retries (an unchanged one → keep backing off; a changed one → retry now, via an
  interruptible `backoff_sleep` that wakes early the instant the owner arms an item).
- **Idle clock shares the daemon's lifetime.** `idle.since` is cleared at every startup (and on park), so a
  stale stamp from a prior run can't make a fresh daemon park on cycle 1 — an owner restart always buys a full
  `IDLE_STOP` window. *(Confirmed-HIGH finding from the change's own adversarial review.)*

Knobs (env-overridable): `AUTONOMOUS_MAXBACKOFF`, `AUTONOMOUS_IDLE_STOP` (0 disables the auto-park). Built
Tier-2: proven by `ops/autonomous/tests/prove-daemon.sh` (below) + an adversarial review.

**Attempt cap (WS4, 2026-07-17) — the one waste the backoff can't catch.** Backoff keys off the fingerprint
*moving*; a mis-sized or stuck item that commits a **checkpoint** each session keeps it moving, so it reads
as progress and loops for days burning budget. So a second guard counts **consecutive sessions that committed
work but completed no queue item**, and parks + alerts at `AUTONOMOUS_MAX_NOCOMPLETE` (default 12, 6 until 2026-09-28; 0 disables). A session the usage
window cut off is not counted (next paragraph).
"An item completed" = the count of **top-level `[x]` checkbox items** in the plan's `## WORK QUEUE` went up
(prose mentions of `[x]` are excluded so a session can't fake a completion by writing about one); completing
any item resets the streak. The counter (`$STATE/nocomplete.count`) is cleared at startup alongside
`idle.since`, for the same reason (a restart must never park on cycle 1 off a stale count). The park message
lists the recent commits so you can see which item is stuck.

**Usage window (2026-09-28, ported from vision-ocr).** `usage-window.sh` reads the latest `rate_limit_event`
from a session's stream-json log: the five-hour window's utilization and reset while the session is allowed,
or 100% and the reset time when a limit rejected it. Sessions run it themselves (resume prompt, USAGE WINDOW:
subagents only under 85%, then a Session Log note and serial work to the end of the window). After each session
the daemon writes the reading to `$STATE/usage-window.last` and a row to `$STATE/usage-window.tsv` (first
reading, peak per window, cut). A session that exits nonzero with its own last reading at
`AUTONOMOUS_WINDOW_CUT_AT` (90) or more is **cut**, unless a watchdog killed it or it hit `--max-budget-usd`:
it does not add to the no-completion streak. Before the
next launch the daemon waits for the reset if the last reading was cut or at `AUTONOMOUS_WINDOW_WAIT_AT` (95)
or more, in 30 s steps and never more than 5 h 10 min. Unlike vision-ocr, a fast exit with no reading is not
assumed to be the window (W32.usage-guess). The same change doubled `AUTONOMOUS_BUDGET` to $60 and told
sessions to use more subagents (resume prompt, SUBAGENTS). Proven by `prove-daemon.sh` [29a]-[29d].

**Periodic health gate (WS7, 2026-07-17).** Per-change review catches per-change bugs; a *compounding*
regression can still hide across dozens of unreviewed commits. So every `AUTONOMOUS_GATE_EVERY` commits
(default 30) the daemon runs `ops/autonomous/health-gate.sh` and **parks + alerts on a CODE RED — but
SELF-REPAIRS a DOCUMENT-only RED** (2026-08-10, owner: *"We don't want it to park when it hits the budget cap.
We want it to fix itself"*). A document RED (`context-budget`/`tracker-sync`/`coherence`) means a file grew, not
that anything broke, and the daemon already runs the compactor every cycle — so on a doc-only RED it runs
`compact-plan.sh`, re-runs the gate once, and parks **only if it is still red** (the park note then says repair
was already attempted, so you are not sent to hand-run a tool the daemon just ran). ⛔ A **code** RED, or any
**mixed** RED, is never self-repaired — that is exactly what parking is for. `AUTONOMOUS_GATE_SELFHEAL=0` disables it.

**⚠️ That self-repair only ever covered ONE of the nine budgeted documents — fixed 2026-08-12 by the DOC
PRE-GATE (WS13).** Its precondition was *"a compactor exists"*, not *"the compactor owns the failing file"*, and
`compact-plan.sh` rewrites `.maintenance/AUTONOMOUS_PLAN.md` and nothing else. So for the other eight documents
the sequence was fixed in advance: run a compactor that cannot touch the file → re-gate → still RED → park. It
fired twice for real — 2026-08-06 (`execution-plans/despotlight.md` at 110%) and **2026-08-12 01:25** (the
umbrella `CLAUDE.md`, 1,682 B over) — and the second burned **61 minutes across three full build+test gate
runs**, VM UITest lane included, to rediscover a `wc -c` result. `doc_pregate()` now runs the pure-shell budget
check **before the gate is ever launched** (milliseconds) and dispatches on the FILE:

| over-budget document | remedy | cost |
|---|---|---|
| `.maintenance/AUTONOMOUS_PLAN.md` | `compact-plan.sh`, in-cycle | free, no session, genuinely self-healing |
| anything else (prose guides, `SUITE_TODO.md`, an execution plan, this prompt) | hand it to the next **session** as its one bounded item, via `$STATE/doc-budget-fix` (STEP 1.5 of `resume-prompt.txt`) | one session; **no park** |

It writes that request file rather than appending to the WORK QUEUE deliberately: queue entries are compared
against `SUITE_TODO.md` by `check-tracker-sync.sh` on every gate, so auto-appending one would manufacture the
exact drift that guard exists to catch. When a document is over, the gate is **deferred** for that cycle (it
would RED on the very file being fixed, and the older self-heal above would then park for it); the cadence is
commit-based, so the gate is still due next cycle. **Park is still the backstop, just not the first move:**
after `AUTONOMOUS_DOCFIX_MAX` (default 3) attempts fail to bring the docs under, it parks with a
note saying both remedies were already tried — which, after three sessions, usually means the *budget* is wrong
rather than the document. **An attempt is counted by HEAD MOVING, not per cycle** (owner, 2026-08-12: *"this is
a laptop and I'm moving around throughout the day opening and closing the machine"*). A lid close kills the
in-flight session; counting cycles would let three such interruptions park the run over a trim no session ever
got a fair run at — the false-park class `GATE_MAX_TIMEOUTS` and `MAX_NOCOMPLETE` are both shaped to avoid. A
session that commits nothing costs nothing; and if HEAD never moves there is no new code to gate either, so
deferring the gate indefinitely is harmless. A `NEAR` file (≥`ACT_PCT`, default 93%) gets the same trim **pre-emptively**, so the
OVER state is not reached at all. `AUTONOMOUS_DOC_PREGATE=0` disables the whole layer.
Contract proof: `tests/prove-context-budget.sh` (a gate step) + `tests/prove-daemon.sh` §28a–g.

The gate is deterministic (build/test), so the **daemon runs it directly** — no session, no LLM. Default checks are **free**: build all
three apps + a headless Processor launch of that just-built artifact + Reader/Notes **unit** suites + the
write-surface lint and hermetic script gates + a coherence check (clean tree);
`AUTONOMOUS_GATE_OCR=1` adds the paid Processor OCR smoke. The Processor launch runs the synthetic recovery
driver with no key, network, OCR, or GUI; it is specifically what catches an app that builds but aborts before
`main`, and it never reuses a stale `build/DD` binary.
- **Unit tests via `-only-testing:<UnitBundle>`, not the whole scheme** — load-bearing: the schemes also hold
  UITest bundles, and running a UITest pops the macOS "Enable UI Automation" prompt, which would **hang the
  gate** (it runs synchronously in the daemon loop) and wake you. Notes smoke now uses its unit target on every
  invocation through its dedicated `ArchiveNotesUnit` scheme; Reader does so whenever this gate supplies
  `ARCHIVE_UNATTENDED=1`. The gate still invokes both unit targets directly.
- **Pixel-level "did it render" checks run in the gate too** — `DocumentRenderGuardTests` (`RenderProbe`) is a
  plain unit test inside `ArchiveReaderTests`: it renders a PDF page / view to a bitmap and asserts non-blank,
  with no "Enable UI Automation" prompt. So render regressions (blank PDF pane, blank thumbnail) are caught
  headlessly; only *interaction / whole-window* checks still need GUI-on. → `ops/gui/README.md`.
- **Seven Tier-2 script gates that nothing was running** (`W26.lint-fu`, expanded by `W9.c2`). Wave 26 shipped a
  harness for each of its guarantees and wired **none** of them to a caller — the write-surface lint's own
  header even claimed "also invoked by the autonomous build", measured false on 2026-08-05. A guarantee that
  reads as enforced and isn't is the vacuous-pass failure one level up, so all seven run here now:
  `write-surface-lint` + `write-surface-lint-proof` (the Reader/Core Directive's automated half, and the proof
  it can still fail), `processor-write-surface-lint` + its proof (no direct Processor tag write and only the
  two audited PDF output sites), `tag-vocabulary` (the Processor's tag-write hook + `$HOME`-walk prohibition),
  `finder-tags` (the E2E oracle reads xattrs, not Spotlight) and `fixture-scripts` (the Reader and Notes GUI
  builders are corpus-free and need no Spotlight, plus the `rm -rf` guard on Reader's destination override).
  The original five
  measured ~105 s; the two new source-only checks add only a small amount, and all seven remain
  no key/network/GUI/app build, `mktemp` scratch only, and placed **before** the ~15–20 min VM lane so a RED
  surfaces early. All seven were run green on a clean tree before wiring — a gate must not start RED.
  - `fixture-scripts` is the one **skippable** member: it needs `/opt/homebrew/bin/tag`, but no corpus.
    It exits **3 + `SKIPPED:`** only for that missing prerequisite (never for a failed check), so a machine
    without it gets `⊘ … NOT VERIFIED: fixture-scripts` rather than a false park. Reader's older,
    corpus-backed smoke-fixture subcheck is simply reported as not run when its optional sample is absent.
- **GUI UITests in a headless VM (`AUTONOMOUS_GUI_VM`, ON by default since 2026-07-28; `=0` to disable).** That
  last gap — real *interaction / whole-window* UITests — now runs in the gate WITHOUT a screen:
  `ops/autonomous/gui-vm-gate.sh` runs **one app's** configured test selectors inside the Tart VM
  (`ops/gui/README.md` §3) — Reader, Notes, or Processor — off the owner's display and
  with no "Enable UI Automation" host prompt. **Fail-open** (Tier-2 posture): a missing VM / boot failure /
  guest-agent timeout **skips** (never parks — so it's inert on a machine with no VM built); it REDs only on a
  *reproducible* UITest failure (keyed on the `** TEST FAILED **` marker, with its own retry-once). It adds
  ~15–20 min (VM boot + build + UITests), which is why `GATE_MAXRUN` is now **50 min** (below) — at 30 a slow
  cold run could blow the cap and false-park. It rotates `reader notes processor` via a gitignored state file
  (`AUTONOMOUS_GUI_VM_STATE`; `AUTONOMOUS_GUI_VM_APPS` can narrow the pool), so three per-app caps never add up
  inside one gate. The VM's TCC grants live on its disk (re-apply if it is rebuilt).
  - **Skip ≠ pass** (fixed 2026-07-30 after the gate reported a GREEN GUI lane that had run zero tests): the
    script exits **3 for SKIPPED**, distinct from 0/1, and `health-gate.sh` runs it through `step_skippable`,
    which prints `⊘ gui-vm SKIPPED — <reason>` and appends `— but NOT VERIFIED: gui-vm` to the summary line.
    A gate that claims coverage it doesn't have is worse than no gate; don't collapse this back to two states.
  - **The guest-agent wait is load-bearing.** `tart ip --wait` returns on *networking*, but `tart exec` needs
    the Tart Guest Agent's vsock socket, which comes up later — exec'ing immediately failed every command in
    the run (that was the zero-test "green"). The gate polls `tart exec true` until it answers
    (`AUTONOMOUS_GUI_VM_AGENTWAIT`, 240s).
  - **The guest's display is raised too** (`tart_ensure_display`, default 1920×1200). `--no-graphics` attaches
    no display, so the guest boots at **1024×768** whatever the VM's configured `Display` says — too small for
    the Notes browser, whose window then clipped ~92 pt off each side and failed 4 UITests as "not hittable"
    (W21.vmgui-c). A failure to raise it WARNs with the consequence named; it never parks the run.
  - **Warn tier** (`AUTONOMOUS_GUI_VM_WARN_APPS`) — **empty by default since 2026-08-01**: Reader is 15/15 and
    Notes 12/12 in the VM, so a UITest failure in either REDs the gate. The tier exists for an app with
    *tracked* known-failing UITests: it still RUNS and reports every gate but WARNs instead of REDding, buying
    visibility without parking a multi-day run. Empty it again as soon as that suite is green — a permanent
    warn tier is a disabled test.
  - **Per-attempt result bundles + logs.** `xcodebuild` refuses to overwrite an existing `-resultBundlePath`,
  so a fixed path made every *retry* fail before running a test — laundering a real RED into a skip. Each
  attempt gets its own bundle and log below `~/.tart-mirror/vm-artifacts/<app>/`, so the retry can't destroy
  attempt 1's evidence either. Both were found by running the gate for real on 2026-07-30.
- **The host screen is off-limits to a session, mechanically.** The daemon exports `ARCHIVE_UNATTENDED=1`, and
  `.claude/hooks/no-host-gui.sh` (PreToolUse/Bash) hard-DENIES host UITest runs, `launch.sh`/`gui-drive*`/
  `capture-window.sh`/`cliclick`/`osascript`, a windowed Android emulator, and the iOS Simulator — each denial
  naming the VM route instead. Interactive owner sessions are unaffected. Regression harness:
  `ops/autonomous/tests/prove-no-host-gui.sh`.
  **A hook matches the command STRING, so a wrapper script defeats it** — proven on 2026-07-30 when a
  session ran `./ArchiveNotes/test-smoke.sh`, whose own whole-scheme `xcodebuild test` drove
  ArchiveNotesUITests on the owner's display while the hook saw a string with no `xcodebuild` in it. Two
  layers behind it now: (a) both `test-smoke.sh` scripts run **only the unit bundle** when
  `ARCHIVE_UNATTENDED=1` — and Notes does so even interactively — pointing at the VM for the UITests; (b)
  **`ops/autonomous/bin/` — one PATH shim per screen-reaching binary** (`xcodebuild`,
  `open`, `osascript`, `cliclick`, `emulator`, all symlinks to `_gui-shim`), prepended for the child, so the
  exec is caught no matter how many scripts deep it happens. Shimming `xcodebuild` alone was the first cut
  and left the same hole for every other mechanism — the Processor's smoke test reaches the screen with
  `open` + `osascript`, not xcodebuild.
  Two more places this had to generalize: the **health gate** runs in the daemon LOOP, where no PreToolUse
  hook applies and the session's env is out of scope, so it now exports `ARCHIVE_UNATTENDED=1` itself
  (without which `AUTONOMOUS_GATE_OCR=1` opens the Processor on the owner's screen); and the **Processor
  smoke** skips its host launch step when unattended, as Reader's and Notes' already do.
  Covered by `ops/autonomous/tests/prove-vm-lane.sh`, which also carries a FORWARD tripwire: any app whose
  `project.yml` declares an app-hosted unit-test bundle must adopt `ArchiveTestHost` and ship
  `TestHostWindowSuppressionTests`. Window suppression is per-app opt-in, so that assertion is what makes it
  cover the Processor the day it gains a test target (W21.vmgui-d). The other half of that guarantee is in the apps themselves: the
  unit bundles are app-hosted, so `xcodebuild test -only-testing:<App>Tests` launches the real `.app` — it now
  draws nothing under a test host (each app's local `ArchiveTestHost` + `TestHostWindowSuppressionTests`).
- **Retry-once before parking** (`AUTONOMOUS_GATE_*`): a RED result is re-run once, and only its failing
  steps (`AUTONOMOUS_GATE_ONLY`, read by `step`/`step_skippable`; no verdict line means a full re-run) — a real regression is
  deterministic and fails again (→ park), but a flaky XCTest / transient `xcodebuild` blip passes the retry
  (→ green, no park). This is what keeps a routine flake from false-parking a multi-day run.
- **Wall-clock capped** (`AUTONOMOUS_GATE_MAXRUN`, 50 min — raised from 30 to absorb the on-by-default GUI-VM
  step; set back to 1800 with `AUTONOMOUS_GUI_VM=0`): a hung gate is killed and **skipped** (fail-open) —
  a single hang is inconclusive, not a regression. But `AUTONOMOUS_GATE_MAX_TIMEOUTS` (2) consecutive hangs
  **escalate to a park + alert** (a persistent hang — a stuck prompt, or a cap below true build time — needs
  you), so a hang can't silently tax every cycle forever.
- The last-GREEN sha (`$STATE/last-gate`) **persists across restarts** (the cadence tracks code churn, not
  daemon lifetime); a missing/invalid sha fails **open** (gate due now).
- Owner prereq for the unit-test steps: `DevToolsSecurity -enable` (one-time; already enabled here) so
  `xcodebuild test` doesn't prompt for the debugger. Run `ops/autonomous/health-gate.sh` yourself once to
  confirm it's green + prompt-free before arming a long run.
- Owner prereq for `keychain-partition-proof`: **`brew install ripgrep`** (installed here 2026-08-24). That
  harness is the only thing in this repo that shells out to `rg`, and the dependency was invisible until
  2026-08-24 because it was authored in an agent sandbox that ships its own `rg` — it measured 10/0 there
  and 9/1 under this gate. Worse than the miss was its shape: an absent `rg` made the harness assert
  `daemon is not wired to the marker comparison`, so a missing brew package would have parked the run
  against a daemon that is wired correctly. It is now `step_skippable` and exits **3 + `SKIPPED:`** when
  `rg` is absent — the same contract `fixture-scripts` uses above and `gui-vm` uses for the VM lane, and
  the third skippable step in the gate. An unprovisioned machine gets
  `⊘ … SKIPPED` rather than a false park.

**STATUS — the check-in surface (rewritten 2026-07-31 for readability).** `status-digest.sh` is **the one
status renderer**; `daemon.sh status` is a thin forwarder that adds no formatting of its own. The default view is
written for the owner at a glance, not for an engineer reading logs, and answers only five questions:

> **is it running? · what has it done? · how much is left? · is the code healthy? · does it need me?**

```
Archive Suite — overnight worker   Fri 31 Jul, 09:03

  ○  Not running
     Nothing is working on the project right now. Start it: ./ops/autonomous/daemon.sh start

  Done       69 changes in the last 24 hours · latest 15 minutes ago
             "feat(ops): daemon runs at effort=xhigh, and each session now…"
  Left       51 tasks to do · 152 finished
  Health     Build and tests passed, 13 changes ago

  Needs you  Nothing right now.
```

The state line is the point of the whole thing, because each state implies a **different owner action**, and
two of them were historically reported as each other:
*Working now* · *Working on W…* · *Paused — it hit the usage cap* (wait; it retries itself) · *Waiting to retry —
runnable work remains* (wait; the last daemon-log verdict says why) · *Running, but no eligible work is queued*
(unblock it) · *Stopped itself* = parked (decide something) · *Set to run, but not running right
now* (crash-looping) · *Not running*.

`daemon.sh status --details` adds the diagnostics that used to clutter the default view — current commit, plan
line, restart-on-crash mode, disk, spare worktrees, keychain state, GUI lane, whether paced reviews are on,
and the last log lines. Nothing was deleted, only demoted; anything genuinely *wrong* still surfaces under
**Needs you** with no flag.

When a live unattended session has a checkpoint ahead of the primary checkout in its separate worktree, the state line names that
work item and the checkpoint age instead of letting a stale `idle.since` stamp call it idle. This deliberately
does **not** use `engine.lock`: its mtime is a heartbeat lease, not a task duration. Before status attributes a
pause to the HOLD QUEUE, it also asks `next-queue-item.sh`; any runnable item suppresses that unrelated owner
ask and the state instead preserves the daemon log's backoff reason.

Before this rewrite, `daemon.sh status` printed six sections of its own and *then* pasted the digest underneath,
so the run state and plan line each appeared twice in two different wordings — and the `GUI` and `keychain`
sections were fixed text that had stopped telling anyone anything. One renderer, one wording.

The daemon rewrites `$STATE/STATUS.md` from the same renderer every cycle + on park (colour is suppressed off
a terminal, so the file stays clean text). Read-only, non-fatal, degrades gracefully — it exits 0 and still
prints a report with no repo, plan or state at all, because it is what you run when something is already
broken. Covered by `ops/autonomous/tests/prove-status.sh` (47 checks: every state, the jargon budget, and the
no-ANSI-in-a-file rule). Check in with:
`cat ~/.local/state/archive-autonomous/STATUS.md` (or `./ops/autonomous/daemon.sh status`).

## Remote alerting + disk guard (added 2026-07-16 — WS6/WS2 of the 2-week hardening)

**Remote alerting (WS6).** Every "park + alert" path also POSTs to an endpoint you configure, because a
Desktop file + a local notification are useless to an owner who is away — exactly when an unattended run
needs them. Fires on: **park** (idle or low-disk) and the **taskport-still-open** security exit.

```bash
# ~/.local/state/archive-autonomous/alert.env   (zero-setup option: a private ntfy topic)
ALERT_URL="https://ntfy.sh/<your-long-random-topic>"
# ALERT_AUTH="Bearer <token>"      # optional; sent as an Authorization header
```
Unconfigured ⇒ silent no-op. Any webhook accepting a POST body works; `--max-time` bounds it so a dead
network can never hang the loop, and a failed alert is logged but never fatal.

> **Put it in `alert.env`, NOT `$STATE/env`** — load-bearing, not style. `$STATE/env` is the **child's**
> environment (the daemon re-sources it under `set -a` to hand `PATH`/`OCR_KEY` to `claude -p`), so anything
> there is inherited by **every session** — an LLM agent with `Bash`+`WebFetch` whose `curl`/`wget` deny-list
> exists precisely so it *cannot* phone out. `alert.env` is sourced once at startup **without** `set -a`, so
> the credential stays a non-exported, daemon-only shell var. A misplaced `ALERT_*` in `$STATE/env` is
> additionally stripped of its export attribute before the child spawns (defence in depth) — but alerts raised
> before the first session (e.g. a low-disk park) still wouldn't fire, so use `alert.env`.

**Disk guard (WS2).** A full disk fails *every* build, so an unguarded long run just burns sessions failing to
compile and never says why. Before launching, the daemon checks free space on `$REPO`'s volume; below
`AUTONOMOUS_MINFREE_MB` (default **10 GB**) it first runs housekeeping to reclaim (spent worktrees + their
`build/DD` are usually where the gigabytes went), re-checks, and only then **parks + alerts**. An unreadable
`df` reading **fails open** — a broken check must never stop a healthy run. The check sits *after* the
"another engine active" skip on purpose: housekeeping's safety argument assumes no session is live, and
`git worktree remove` does **not** refuse a worktree whose only content is gitignored (i.e. `build/DD`) —
so GCing a live engine's worktree mid-build is otherwise real.

## Keychain: stop the "security wants to use your keychain login" prompt (WS12, 2026-07-17)

The Tier-1 gate `ArchiveProcessor/test-smoke.sh` reads the Gemini OCR key with `security find-generic-password
-w` — so the requester is **/usr/bin/security**, not the app. The stable-signing fix
(`processor-keychain-stable-signing`) is about the *app's* code identity and does nothing for the CLI. And
clicking **"Always Allow"** never fixes it: that edits the item's legacy **ACL**, whereas a command-line
tool's prompt-free access is gated by the newer **partition list**. So `security` re-prompts on every
productive session and wakes you.

**Fix — run once (needs your login password, so it can't be in the daemon):**
```bash
./ops/autonomous/fix-keychain-access.sh    # sets CLI-read items to apple-tool:,apple:
```
This repairs CLI access only. Leave the app alone; do not launch Processor or click **Always Allow** as a
confirmation step, since an in-app grant can change the item's partition access again. **Re-run after
rotating/re-adding any API key** (a re-created item gets a fresh, empty partition list). `daemon.sh status --details`
shows whether the repair marker exists, and if it does not, the default view says so under **Needs you**
without the flag. Before a start, `daemon.sh` warns for a present provider absent from the marker or
whose `mdat` changed since repair; re-verify CLI access because an in-app grant can also change metadata
without breaking CLI access. (Owner chose this over env-key injection to keep keys in the Keychain — no
plaintext key file.)

## Reading `daemon.log` when the run is down (exit reasons, added 2026-07-29)

Every **trappable** exit now logs one line saying why, so an ordinary shutdown is distinguishable from a
crash at a glance:

```
=== daemon down (pid N) — reason: … | status=0 | uptime=1234s | session-in-flight=YES (engine.lock present …) ===
```

| what you see | what it means |
|---|---|
| `reason: SIGTERM — launchd bootout/stop, logout, shutdown, or the laptop lid closing` | An orderly system stop. **This is the normal case on a personal laptop** — closing the lid ends the login session and launchd TERMs the job. Not a defect. Just `./ops/autonomous/daemon.sh` again. |
| `reason: fell out of the main loop (rc 9 …)` | The daemon's own decision: `RUN STATUS: COMPLETE`, or it parked (idle past `IDLE_STOP`, attempt cap, disk guard, or a reproducible RED health gate — which is **not necessarily a code regression**: the gate's `context-budget` step REDs when an orientation DOCUMENT is over its size budget while every build and suite is green, and the park note now names the failing step and says which kind it is). Check for `~/Desktop/ARCHIVE-SUITE-RUN-PARKED.txt`. |
| `reason: SIGINT` / `SIGHUP` | Ctrl-C, or the controlling terminal/login session went away. |
| a `daemon up` line with **no** matching `daemon down` | A **hard kill** — SIGKILL, OOM, or power loss. These cannot be trapped, so the *absence* of a line is itself the signature. On this laptop that is almost always the lid closing or the battery dying, not a bug. |

`session-in-flight=YES` means a resume session was running when the daemon went down, so
`$STATE/engine.lock` is probably stale; the next daemon takes it over after `AUTONOMOUS_STALE` (25 min), or
you can delete the lock to skip the wait. Proven by `ops/autonomous/tests/prove-exit-logging.sh` (12
assertions, incl. that a SIGKILL logs nothing and that the WS6 taskport security reminder still fires from
the EXIT trap).

## Regression suite — `ops/autonomous/tests/prove-daemon.sh`

Runs the **real** daemon against a stub `claude` in a sandboxed `HOME`/`STATE`/`REPO`, with every
host-touching command (`security`/`osascript`/`launchctl`/`caffeinate`/`curl`/`df`) stubbed — it cannot reach
your Desktop, the real repo, launchd, or the network. **72 assertions**: both idle waste modes, backoff
doubling + cap, progress-reset, queue-edit early-wake, the stale-`idle.since` cycle-1-park regression,
rc≠0-with-commit, the `COMPLETE` path, the disk guard (park / fail-open / self-heal / engine-busy
reentrancy), alerting (no-op-when-unset, argv word-splitting, and that the alert credential never reaches the
session env), the WS4 attempt cap (park-at-cap / completion-reset / stale-count-cleared-at-startup), and the
WS7 health gate (green-records-non-terminal / reproducible-red-parks-after-a-retry / flaky-red-recovers /
single-hang-skips / persistent-hangs-escalate-to-park / not-due / bad-sha-fails-open — with a STUB gate; the
real `health-gate.sh` is proven by running it), and WS5 (the daemon writes STATUS.md each cycle + on park).
**Run it before installing ANY daemon change** — every `ops/autonomous/*` edit is Tier-2:

```bash
ops/autonomous/tests/prove-daemon.sh          # ~3 min, $0, no network — the daemon-loop logic (51 assertions)
ops/autonomous/tests/prove-keepalive.sh        # WS1 launchd half: a THROWAWAY LaunchAgent proves KeepAlive
                                               # restarts on kill-9 + bootout stays dead (can't run under the
                                               # bash-only harness). Run interactively; auto-cleans.
ops/autonomous/tests/prove-review-cadence.sh   # WS11 review picker: delta-aware unit choice, cooldown,
                                               # record-resets, never-reviewed coverage, iOS skipped ($0).
ops/autonomous/tests/prove-vm-lane.sh          # the VM lane: per-app table, VM lock, corpus-free mounts, the
                                               # exit-code -> owner-text mapping (the silent-green regression,
                                               # twice), the xcodebuild PATH shim, smoke-script self-guards.
ops/autonomous/tests/prove-gui-vm.sh           # the real GUI-VM gate under fake Tart/XcodeGen: the app x
                                               # chunk rotation, retry/fail-open classification, and
                                               # per-app artifacts; no VM, GUI, Xcode, corpus, or network.
ops/autonomous/tests/prove-no-host-gui.sh      # the host-GUI firewall (.claude/hooks/no-host-gui.sh): all four
                                               # blocked lanes deny, their legitimate neighbours (VM lane,
                                               # unit-only tests, `emulator -no-window`, read-only simctl) still
                                               # allow, and an INTERACTIVE session keeps full host GUI ($0, <1s).
ops/autonomous/tests/prove-tracker-sync.sh     # the tracker-sync guard: drift is loud (both directions, the
                                               # real W21.vmgui-path shape) and legitimate asymmetry is silent
                                               # (one-file-only items, HOLD QUEUE, fences, quotes) ($0, <1s).
ops/autonomous/tests/prove-todo-stubs.sh       # the ticked-stub lint: a COLUMN-0 `[x]` in SUITE_TODO is loud
                                               # (with the double-count distinction), an INDENTED ticked
                                               # sub-step and fenced/quoted examples stay silent ($0, <1s).
```

The daemon-loop, gate-fix, exit-logging and Codex-agent harnesses source `tests/fixture-processes.sh` and launch
fixtures directly into owned process groups. EXIT, TERM and INT cleanup waits for every leader and its
session/watchdog descendants before removing scratch state; it never uses a name-wide reaper. Do not wrap
`launch` or `run_daemon` in a command substitution: that loses child ownership and cleanup registration.
`python3 ops/autonomous/tests/prove-harness-lifecycle.py` checks normal/failing exits, explicit stop, both
signals (including launch registration and a second signal during cleanup) and an unrelated surviving
peer, then exercises the real launcher's installed-copy process guard.
The lifecycle proof is a health-gate step; its Python runner also reaps its scratch trees on TERM.
The launcher's guard ignores test copies and retains the loaded-launchd-job check. These tests use scratch state and
stub host commands; they neither install nor restart the running daemon.

### Which of these actually run, and the assertion that keeps it that way (W26.fixwarn-fu1, 2026-08-10)

**15 of the 17 `tests/prove-*.sh` harnesses are `health-gate.sh` steps**, so they run on every gate rather
than when someone remembers. That took five hand-sweeps, and each one found the previous had missed some:
`f64649b` wired four, `W26.fixwarn` a fifth, and counting them to justify the word "fifth" turned up **seven**
more that nothing ran — `prove-compact.sh` had been RED *and* unwatched for weeks, `prove-status.sh` sat at
34/2. Three of the seven even had a reference that a `grep -l` would have scored as wired, and all three were
prose. **An unrun test is worse than no test:** it reads as coverage in review and asserts nothing at runtime.

**Two are deliberately NOT gate steps**, named on health-gate.sh's machine-read `# GATE-UNWATCHED-BY-DESIGN:`
line with the reasons in the prose above it:
- `prove-daemon.sh` — **runtime.** ~10 min of real daemon loops, in a gate that already runs ~22 min against
  `GATE_MAXRUN=50 min`. Run it by hand for daemon-behaviour changes.
- `prove-keepalive.sh` — **side effects outside its own sandbox.** It is fast (7 s) and green, so runtime is
  not the objection: it drives real launchd, so its verdict depends on state outside its sandbox (the exact
  way `prove-status.sh` sat at 34/2 — it was reading the owner's real `~/Desktop` park note), and its cleanup
  is an `EXIT` trap while the watchdog backstop is a detached `kill -KILL`, so a killed gate would leave a
  `KeepAlive=true` job loaded in `gui/$UID` relaunching itself forever, one `$$`-unique phantom per killed run.

**`prove-gate-report.sh` asserts the property** (§5): every `tests/prove-*.sh` is either invoked by a
`step`/`step_skippable` in `health-gate.sh` **or** named on that line — and the list may not lie, so an entry
that is stale, or that is in fact wired, REDs too. A comment mentioning a harness does not count as wiring.
It lives there because it must live in a step that is *independently* wired: an assertion inside the harness
it is asserting about stops running the moment that step is dropped, which is the failure being closed.
So **no new proof harness can land unwatched** — and adding a name to the exclusion line is not a snooze button.

### Tracker sync — `check-tracker-sync.sh` (WARN-only in the gate)

The same item is tracked twice: the plan's WORK QUEUE (gitignored, what `next-queue-item.sh` offers) and
`SUITE_TODO.md` (committed, the tracker of record). Nothing enforced that they agree, and on **2026-08-01**
they didn't — `W21.vmgui-path` shipped on 07-31 and was ticked in `SUITE_TODO` but left `[ ]` in the plan, so
the resolver was offering finished work as the next task. A human caught it. **The harm from duplicated state
is that drift is silent**, so `health-gate.sh` now runs `check-tracker-sync.sh` on every gate.

- **WARN-only, never RED** — same reasoning as the coherence check beside it: a doc mismatch must not park a
  run whose builds and suites are green.
- **Compares only items in BOTH files.** One-file-only items are not drift (the plan mirrors a subset by
  design; `SUITE_TODO` carries a long tail the daemon never sees), and HOLD QUEUE items are out of scope
  because they aren't offered as work. A guard that cries wolf gets ignored — the failure it exists to prevent.
- **Parsing deliberately mirrors `next-queue-item.sh`** — same bullet forms, code-fence and blockquote
  skipping, first-occurrence-wins. If the checker and the resolver disagreed about what an item is, the check
  would report phantom drift. Portable POSIX awk only (macOS `/usr/bin/awk` has no 3-arg `match()`).
- Run it directly anytime: `ops/autonomous/check-tracker-sync.sh` (read-only; `0` in sync, `1` drift,
  `2` bad input; `TRACKER_SYNC_QUIET=1` silences the success line but never a divergence).
- The review-candidate audit reads `old/` beside the selected `SUITE_TODO.md`. A scratch tracker passed
  through `AUTONOMOUS_TODO` uses the review records beside that fixture.
- It doubles as the **equivalence check for the tracker consolidation** — "do both sources report the same
  item state?" is exactly the assertion a strangler migration needs while both lists still exist.

### Final handoff — `check-handoff.sh` (direct, before declaring a batch done)

`check-handoff.sh` is the final, stricter check for the external-agent handoff in root `AGENTS.md`; unlike the
WARN-only tracker check, a failure means the batch is **not** handed off. It does not edit a working tree or the
plan, but it fetches remote refs so it can verify publication.

- When run from a worktree, it reads `SUITE_TODO.md` from **that checkout** but the ignored plan from the
  **primary checkout**. That catches an uncommitted follow-up that was filed in the worktree but never mirrored
  into the primary plan — the moment the old primary-only comparison falsely called clean.
- It expects at least one parsable open item by default. A blank or malformed tracker therefore fails rather
  than yielding an empty-set success. Only an intentional final closure may use `HANDOFF_EXPECT_OPEN=0`.
- A fresh `origin/main` comparison is required by default. `HANDOFF_OFFLINE=1` is the explicit, visibly warned
  exception for an intentional offline handoff; it does not pretend publication was checked.
- An exemption consumes one matching item only. A second open bullet with the same first word is left loud;
  it must receive a real, mirrorable tag instead of silently inheriting the first item's exception.
- Any open checkbox bullet whose title does not begin with an alphanumeric tag prints `UNPARSEABLE ITEM` and
  fails the handoff. It cannot be queued, mirrored, blocked-on resolved, or archived safely; name it before
  continuing. Historical done entries are not daemon candidates and are intentionally outside this open-item rule.
- Run it from the checkout being handed off: `./ops/autonomous/check-handoff.sh`. It exits `0` only when clean,
  `1` for a failed handoff, and `2` for invalid input or override values.
- The health gate calls the explicit `HANDOFF_MODE=visibility` subset instead of the full check. It fails if an
  open `SUITE_TODO.md` item lacks a primary-plan mirror, but deliberately does not fetch or reject a live
  worktree mid-session. The full default remains the only check that authorizes a final handoff.

### Ticked stubs — `check-todo-stubs.sh` (WARN-only in the gate, W26.donecount 2026-08-10)

`SUITE_TODO.md` holds **OPEN items only**; shipping MOVES the whole entry to `SUITE_TODO_DONE.md`. A `[x]` left
behind reads as done in *both* files, and `status-digest.sh` sums ticked bullets across the two with no dedup —
so it is counted **twice, permanently**. The owner caught it from the outside: the digest went "237 finished" →
"246 finished" overnight when 8 items had closed. Two stubs were double-counted; 244 was the true figure.

- **Column 0 only, and that is what makes it usable.** An *indented* `- [x]` is a legitimate finished sub-step
  inside an entry that is itself still `[ ]` (there are such lines today). A ticked bullet at column 0 in that
  file is always the defect — exact, not heuristic, so it can be a gate check without becoming noise.
- **Deliberately a SEPARATE script from `check-tracker-sync.sh`.** It was tried there and reverted the same
  session: that script's job is comparing `[x]` state *between* the plan and SUITE_TODO, so it must treat a
  `[x]` there as valid input. Asserting the opposite in the same file is self-contradictory, and it broke 5 of
  its fixtures — one of which exists to prove a deliberately-unmirrored HOLD QUEUE item is ignored. Two
  assertions about one file belong in two scripts.
- Skips code fences and blockquotes like its siblings, or it would report the fenced *example* of the bug that
  `W26.donecount`'s own entry contains.
- **WARN-only** (`|| true`), beside `coherence` and `tracker-sync` — ⛔ never a hard step, or a docs-hygiene nit
  parks an overnight run. Its proof `tests/prove-todo-stubs.sh` (17/0) *is* a hard step.
- Run it directly: `ops/autonomous/check-todo-stubs.sh` (read-only; `0` clean, `1` stubs found, `2` bad input;
  `TODO_STUBS_QUIET=1` silences the success line but never a finding). It distinguishes a **confirmed
  double-count** (the tag is also done in the archive) from a merely misplaced tick — different fixes.

## Health watchdog (Layers 1+2) — added 2026-07-12

Each session runs with `--output-format stream-json --verbose --include-partial-messages`, so
`last-session.log` grows in real time with a JSON event per message/tool **and** per token-delta during
generation. Concurrent watchdogs monitor the `claude` pid; every kill routes through `_terminate_tree`
(snapshots the descendant set, TERMs the whole tree, then a detached KILL backstop 8 s later — so a runaway
build child is never orphaned):

- **Watchdog A — outer wall-clock backstop (`MAXRUN`, default 3 h).** Polls `kill -0 cpid` and self-exits when
  the session ends, so it never fires against a stale/reused pid if the daemon dies uncleanly. Last resort.
- **Watchdog C — health (the primary killer).** Two combined signals, so no single false-positive kills a
  healthy session:
  - **L1 event heartbeat:** the log's non-`rate_limit_event` bytes stop growing for `HB_STALL` (10 min) →
    "quiet". Token-delta streaming keeps a long high-effort generation growing the log, so it isn't mistaken for
    a hang; a rate-limit *wait* (only `rate_limit_event` lines) reads as quiet.
  - **L2 liveness:** when quiet, spare the session if an active `claude` **descendant** exists (a running
    subagent/Workflow child, whose work doesn't stream into the parent log) OR the tree is CPU-busy (a long
    build/test). An idle tree with no subagent for `HB_IDLE_N` (3) consecutive polls → **wedged** → kill; a
    CPU-busy tree with no subagent and no events for `HB_HARD` (40 min) → **runaway build/loop** → kill.
- **No separate usage-limit watchdog.** CLI 2.1.207 fast-fails an exhausted limit itself (rc=1 in ~2 s,
  observed), and a rate-limit wait is caught by L1. The old `"You've hit your limit"` grep was removed — it
  can't see stream-json's structured event and would false-kill a session that merely *reads* a file
  containing the phrase (this daemon being one).

Knobs (env-overridable): `AUTONOMOUS_HB_POLL` / `HB_STALL` / `HB_HARD` / `HB_CPU` / `HB_IDLE_N`, and
`AUTONOMOUS_MAXRUN`. **Accepted gap:** a CPU-busy *chatty* loop (log keeps growing) is bounded by
`--max-budget-usd` + `MAXRUN`, not the watchdog. This replaced the old pure 75-min wall-clock guillotine, which
killed healthy long sessions (Notes waves ran 30–78 min). Built Tier-2: a 10-case stub matrix
(`hung/healthy/busy-child/rate-limit-spin/subagent-alive/stale-pid-guard/clean-exit`) + two independent
adversarial reviews (kill-safety + detection-quality). **Requires CLI ≥ 2.1.207** (verified stream-json
flushes per-event to the log; earlier text mode buffered to the end).

## Guardrails (never overridden)

File-safety > everything (never a real corpus); worktree-first in your OWN worktree; never `--force` past a
git/tool refusal; Tier-2 (adversarial review + functional test) for no-undo changes; docs move with the code
in the same commit. See the plan's PRIME DIRECTIVES for the full list.

For the paced **code-review** portion, see `REVIEW.md` (root) — one subsystem unit per session, lean
fan-out, refute-verify; never the retired 15-finder monolith.

**⏸ Paced reviews are currently OFF (owner directive, 2026-07-29).** `next-review-unit.sh` carries a **master
switch** (`REVIEW_ENABLED_DEFAULT=0`, overridable per-run with `AUTONOMOUS_REVIEW_ENABLED=1`) that makes it
always report `none due` / exit 3 — the path the resume prompt's old STEP 2.0 handled (the engine, which now picks every item, never asks for a
review unit; W40.docs-startup-size removed that step), so sessions simply go on to a normal queue item. **Nothing was removed:** the unit table, risk-ordered never-reviewed-first
ranking, cooldown, fail-open stale-sha handling, `--status` and `--record` are all intact and still proven by
`tests/prove-review-cadence.sh` (17 assertions, which forces the switch on for the machinery cases and has a
dedicated case [10] for the switch itself). **Why:** the owner-commissioned Codex full-suite review of
2026-07-29 filed 24 confirmed findings as `SUITE_TODO.md` **Wave 23** (5 HIGH / 15 MED / 4 LOW) — the
bottleneck is fixing those, not finding more. **To re-enable:** flip `REVIEW_ENABLED_DEFAULT=1`, then
re-install from the **primary checkout** (`git merge --ff-only origin/main` there first — `daemon.sh` installs
from `$REPO`'s working tree, not `origin/main`) and restart it.

**Needs-owner HOLD QUEUE (WS10, 2026-07-17; NARROWED BY THE OWNER 2026-08-13).** The daemon **never
auto-executes**: **Tier-3 releases** (DMG / `gh release` / version tags), anything that **writes the REAL
corpus** (`~/Desktop/Google Drive/Archival Photos/`), and **work only the owner can perform or judge** (a key,
an account, a device, subjective taste).
⚠️ **REMOVED from this list on 2026-08-13 — do NOT put them back:** `SPEC` / `tag-format` changes, HIGH review
findings on irreversible paths, and money. **TIER-2 IS THE GATE** for those now — see `AGENTS.md` §*Gating
baseline*. This paragraph is the reference definition other docs cite as "WS10", so it being a superset of the
real gate is how sessions came to park work the owner had released. The resume prompt (STEP 2) skips the plan's `## HOLD QUEUE` /
`[hold]` / `needs: owner` items and surfaces them to Daemon Report + `STATUS.md`. A defense-in-depth backstop
reinforces the soft rule: the daemon's `--disallowedTools` blocks the **direct** invocation of `hdiutil` and
`gh release` (the two release steps) — catching a casual/accidental attempt. It's not a hard boundary (a child
process like `bash release/build-suite-dmg.sh` could still reach `hdiutil`), so the prompt rule — *leave
release work for the owner* — is the primary control.

**A local test DMG is not a release (owner, 2026-12-09).** W50.rc-first-run-owner-build stopped on the `hdiutil`
block although its DMG was never to leave this Mac. An unattended session may now build a local test DMG, only
through `release/build-local-test-dmg.sh <version ending in -local.N>`. The script refuses a version without
`-local.N`, any signing or release variable (`SIGN_IDENTITY`, `TEAM_ID`, `NOTARY_PROFILE`, `LIBUSB_RELINK_KIT`,
the `MCPB_*` overrides, `XCODE_XCCONFIG_FILE`) and any app or tool not signed by the local `Archive Suite Dev`
certificate. With `ARCHIVE_UNATTENDED=1` it opens no Finder window. It keeps no dSYMs, writes
`/tmp/ArchiveSuite-<version>-local-test.dmg`, and calls `/usr/bin/hdiutil` by its full path, so the deny rule and
the Codex PATH shim go on blocking the bare command. Publishing, tagging, notarizing and Developer ID signing
stay the owner's. Test: `release/test-build-local-test-dmg.sh` (refusals only; it builds nothing).

## Paced review session (moved out of the resume prompt 2026-09-28)

Paced reviews are paused, so every session skips this. It is the procedure a session follows when
`next-review-unit.sh` prints `UNIT=… PATHS=…`, kept here verbatim from the resume prompt's old STEP 2.0 so the
prompt does not carry ~3 KB of dead text into every session:

```
STEP 2.0 — REVIEW CADENCE (WS11 — check BEFORE picking a queue item): run `ops/autonomous/next-review-unit.sh`.
  ⏸ PAUSED (owner directive 2026-07-29): paced code reviews are DISABLED at the source — the script's master
  switch makes it ALWAYS report `none due` / exit 3, so in practice this step is a no-op and you go straight to
  STEP 2. Reason: the 2026-07-29 Codex full-suite review already filed 24 confirmed findings as SUITE_TODO
  **Wave 23**; the daemon's job now is DRAINING those, not discovering more. Keep running the script anyway
  (one cheap call, and the switch can be flipped back without editing this prompt) — but do NOT try to "help"
  by running the `lean-review` / `review-sweep` skills or any ad-hoc review fan-out on your own initiative
  while this is paused. If you think a review is genuinely needed, say so in Daemon Report and move on. The
  rest of this step is the still-correct procedure for when it is re-enabled.
  * `none due …` (exit 3) → skip this step; go to STEP 2. (Currently ALWAYS this — see the pause above.)
  * `UNIT=… PATHS=… …` → a paced re-review is DUE, and THAT is your ONE item this session (do NOT also pick a
    queue item). It is a normal item: it flows through the SAME steps as anything else — STEP 3 makes your
    fresh WORKTREE, STEP 4 commits **and pushes**, STEP 5/6 record + stop. Do NOT edit or commit in the
    primary checkout. Its item-specific actions:
      - In your worktree, run the `lean-review` skill on that ONE unit (unit + PATHS; dimensions per REVIEW.md).
        REVIEW.md's method: ONE unit, ~6 finders + refute-verify. NEVER a whole-project fan-out (blows a window).
      - READ-ONLY: a review FILES findings, it does NOT fix them. For each CONFIRMED (refute-verified) finding,
        append a `[ ]` fix item to SUITE_TODO.md / KNOWN_ISSUES.md (the `W3.f1…` pattern) — these tracked edits
        are your STEP-4 commit+push. A HIGH finding on an irreversible path (Capture/Net/finalize,
        TagWriter/file-safety, the tag/PDF SPEC) is filed as an ORDINARY `[ ]` work item — **do NOT route it to
        the HOLD queue** (owner, 2026-08-13: TIER-2 IS THE GATE, `AGENTS.md` §*Gating baseline*; that routing is
        what left five items parked for weeks). Only a real-corpus write, a Tier-3 release, or something only
        the owner can do still goes to HOLD. Note it is Tier-2 in the item so whoever fixes it knows.
        Still true either way: no code fixes in a review session.
      - The report file + the cadence stamp are gitignored state in the PRIMARY checkout — write them by
        ABSOLUTE path (like the plan), NOT in your worktree: report → `<REPO>/.maintenance/review/<unit>.md`;
        then in STEP 5 run `ops/autonomous/next-review-unit.sh --record "<unit>"` so the cadence advances.
  WS4 interaction (accurate): a review session commits fix-ITEMS (new `[ ]`), not a completion (`[x]`), so the
  WS4 attempt-cap counts it as ONE no-completion session. It's cadence-gated (≤ ~1 per AUTONOMOUS_REVIEW_EVERY
  commits) and feature work between reviews resets the streak, so a review can't trip the cap on its own — but
  if the run is ALREADY near the cap on a genuinely stuck item, a review could be the session that trips the
  (correct) park; that's acceptable.
```

## Model, effort and limits — asked per session from the Agent Manager (W35.session-policy, 2026-10-08)

Since Agent Manager stage 7 the manager, not this daemon, decides each Claude session's model, fallback, effort,
wall limit, quiet limit and dollar cap. The worker reservation (W35.claims) names the item before the launch, so
the daemon can ask about it. **Takes effect at the next owner restart.**

**The ask.** After `reserve` and before the launch, `session_policy` calls `bin/grant --project … --agent claude
--worker … --evidence FILE --policy-out FILE`, bounded by `GRANT_TIMEOUT` like the stage 4 hold check. The
evidence (a copy of the last one is kept in `$WORKER_STATE/policy-evidence.json`):

| key | from |
|---|---|
| `item`, `uses` | the reservation's tag and uses field (a `gate-fix`/`doc-budget-fix`/`review` tag is a special reservation, whatever the daemon asked for) |
| `estimate_sessions` | the item header's `~N session(s)` / `~N-M sessions` text, as written (absent if none) |
| `sessions_since_progress` | `$STATE/item-progress/<tag>`: one counter **per item**, shared by workers, updated under the claim after each session — reset to 0 when a new commit names the tag as a whole word (so another worker's commit, or one for `<tag>-fu`, is not progress), +1 otherwise, removed when the plan shows the item `[x]`. A window-cut session is not counted. Not sent for a special reservation. |
| `escalate_requested`, `escalate_reason` | `$WORKER_STATE/escalate`, one line `TAG<TAB>reason` a session may write (resume prompt, STEP 6). Sent at the next ask for **that tag only** — this worker's file first, then any other worker's, since the next session on the tag may run elsewhere — and deleted once an ask comes back with a policy: it raises one session. A wait, a failure or an omitted policy keeps it; a line for another tag is left for its own ask. |
| `is_gatefix`, `gatefix_tries`, `gatefix_max` | for `special=gate-fix`: `$STATE/gate-fix-tries` as it stands — `_gatefix_handoff` has already counted the try about to run, so it is the manager's "this try counting from 1" (the queue entry's "plus one" would have handed the last try to the second session) — and `GATEFIX_MAX` |

No `marker` is sent: the queue carries no `(effort: …)` markers yet.

**The launch.** On a policy the `claude -p` line takes its `--model`, `--fallback-model`, `--effort` and
`--max-budget-usd`; Watchdog A takes `wall_limit_seconds` and, when the answer says
`wall_excludes=heavy-lock-wait`, does not charge a poll during which the session's tree is queued for the heavy
lock (`heavy-run.py waiting`, the test the health watchdog already used) — capped at the wall limit again, so a
session queued behind a hung holder inside its own tree still meets a backstop at twice the limit; the health watchdog's `HB_STALL` takes
`quiet_limit_seconds`. The policy is logged (`session policy for TAG: model=… wall=…s quiet=…s budget=$…`), the
launch line names the values, and the usage ledger gains a `model` column (last, so older rows keep their positions).

**A wait** (exit 75) at this ask releases the claim and skips the cycle, like any other hold.

**The fallback is today's behaviour, byte for byte.** A missing helper, a timeout, any other exit, `policy-omitted`,
or a file that does not parse or carries an unusable value (unknown effort, fallback equal to the model, a
non-positive limit) leaves the fixed settings below and logs `session policy: none (<why>) — fixed settings.`
Every Claude session launched as **`--model opus --fallback-model sonnet --effort medium`** with a 3 h `MAXRUN`
and a `$60` `BUDGET`, and at `AUTONOMOUS_EFFORT=max` as `--model fable --fallback-model opus`
(`AUTONOMOUS_MAX_MODEL` overrides `fable`). An operator-exported `AUTONOMOUS_EFFORT` (which keeps the model rule
with it), `AUTONOMOUS_MAXRUN`, `AUTONOMOUS_BUDGET` or `AUTONOMOUS_HB_STALL` still wins over the answer, setting by
setting, and the policy log line says which it kept. Codex lanes are unchanged (no policy is asked), and the
supervisor's own grant ask in `worker-supervisor.py` is untouched; only the first line of the grant answer is ever
read by those, so the stage 6 contract stands.

Proof: `tests/prove-session-policy.sh` (stub grant, stub claude, the real claims helper; compares every fallback
against the daemon as it stood before this change).

*Before stage 7 — why the model was fixed.* Both flags resolved before the session picked its item, inside the
session at resume-prompt STEP 2, so per-item choice would have meant moving selection into the daemon. W35.claims
did exactly that (the reservation), which is what made the policy ask possible. The Tier-2 gate, not a cost
heuristic, still decides what is enough on no-undo work; `sonnet` remains the overload fallback.

**Why `medium` (owner, 2026-09-24).** The owner set the default to Opus at medium effort. The paragraph below
is the earlier reasoning for `xhigh` over `max` (2026-07-31), kept as the record; it applies with more force
now, since effort is paid in completed items per usage window. Raise it for a single hard run with
`AUTONOMOUS_EFFORT=high` or `xhigh`.

*Historical — why `xhigh` and not `max` (2026-07-31).* `xhigh` is the documented sweet spot for coding/agentic work and Claude Code's
own default; `max` tends to overthink for diminishing returns *and* reaches the usage cap sooner. On this
laptop the cost of `max` was therefore paid in **completed items per usage window**, not collected in quality.
(`xhigh` was also missing from this file's and the script's old `low|medium|high|max` lists — it postdates
them.) Raise it back for a single hard run with `AUTONOMOUS_EFFORT=max`.

**Where per-task tuning DOES live: subagents.** The session chooses each subagent's effort/model itself, per
task, and the resume prompt's closing *EFFICIENCY + SUBAGENT SIZING* block directs it to optimize for the best
outcome rather than the cheapest run (`--max-budget-usd` already bounds cost). The exact levers, because the
two tools differ: `Workflow`'s `agent()` takes `{effort, model}` per call and is the **only** seam that sets
subagent *effort*; the `Agent` tool takes a `model` override but **no** effort param. Spend up (`xhigh`/`max`)
on judgment under irreversibility — the Tier-2 adversarial review, `Capture/`·`Net/`, file-writing tag/output,
finalize/manifest, the SPEC, shared-Core, refute-verify, and any agent whose wrong answer nothing downstream
would catch. Spend down (`low`/`medium`, smaller model) on mechanical self-checking work — locating call sites,
enumerating conventions, summarizing a log, drafting an edit the session reads before committing. Ties go to
the expensive case. A queue item's `[XS · LOW]` tag sizes the *change*, not the risk of getting its
verification wrong.

## Reuse for another project (the daemon is a template)

`archive-suite-autonomous.sh` is a reusable template — its top has a **PROJECT CONFIG** block. To stand up an
autonomous run for a different repo:

1. **Copy the script**, edit the 5 CONFIG lines (or set the `AUTONOMOUS_*` env vars): `LABEL` (a unique slug —
   it names the state dir + the launchd job `com.<LABEL>.autonomous`), `REPO`, `PLAN`, `STATE`, `CLAUDE`.
   Keep the script + the `claude` binary **outside `~/Desktop`/`~/Documents`/`~/Downloads`** (TCC).
2. **Write the L0 plan** (`$PLAN`, gitignored) from the template shape: PRIME DIRECTIVES → RESUME PROTOCOL →
   a checkboxed WORK QUEUE → Session Log → Daemon Report, and a **plain** status line
   `RUN STATUS: IN_PROGRESS`.
3. **Write the L2 resume prompt** (`$STATE/resume-prompt.txt`) — recover state → pick first `[ ]` → own
   worktree → verify → commit+push+tick → stop. Reuse this repo's `resume-prompt.txt` as the skeleton;
   adjust the repo path + any per-item notes.
4. **Tune** `AUTONOMOUS_INTERVAL` / `STALE` / `MAXRUN` / `BUDGET` / `EFFORT` and the `ALLOW`/`DENY` tool lists
   for the project's risk surface (keep the destructive denylist; deny always wins over allow). `EFFORT`
   defaults to **`medium`**; with an Agent Manager these are only the fallback — see *Model, effort and limits*
   above.
5. **Start** it detached (the standard way — `( nohup … & )`, under the launching session's grant); the
   per-project `.plist` (`Label` = `com.<LABEL>.autonomous`) is an optional reboot-durable extra, not required.

## Lessons learned (gotchas that cost real time — read before reusing)

- **TCC / protected dirs.** A launchd-context bash **cannot exec a script under `~/Desktop`** — it dies with
  `Operation not permitted` and silently no-ops every cycle. Put the script + `claude` in `~/.local/bin`. The
  script reads/writes the repo under `~/Desktop`: a **detached daemon started from an interactive session
  inherits that session's TCC grant, and that is the standard, accepted way to run it.** If that session
  closes, the run simply stops until you restart it next session (durable state ⇒ no loss) — we accept this
  and do **not** need more durability. launchd reboot-durability is an optional extra (and may need **Full
  Disk Access granted to `/bin/bash`**), not something normal use requires.
- **Never bypass permissions.** `--permission-mode default` + a scoped `--allowedTools` and a destructive
  `--disallowedTools` denylist is the approved posture; `--dangerously-skip-permissions` is refused by the
  owner and blocked by the auto-mode classifier. **Deny wins over allow**, and Bash pattern matching is
  coarse (prefix-based) — it guards against *mistakes*, not a hostile actor. Keep the item-per-session prompt
  as the real behavioral guardrail.
- **Can't pre-stage live secrets.** The safety classifier **blocks materializing a live credential to a file**
  the owner didn't explicitly ask for. Don't try to cache API keys; have the task read the app's own secret
  store (Keychain) at run time, or ask the owner to place the key file themselves.
- **Completion sentinel must be greppable.** The daemon stops on `grep '^RUN STATUS: COMPLETE'`. Write the
  plan's status as a **plain** line (`RUN STATUS: IN_PROGRESS`), never markdown-decorated (`**RUN STATUS:**`)
  — otherwise the daemon can never detect COMPLETE and never unloads.
- **Respect the repo's Stop/commit hooks.** This repo has a doc-sync Stop hook that blocks a turn if code
  shipped without touching a tracker. The resume prompt tells each session to flip a `SUITE_TODO.md` checkbox
  in the same commit (or `touch .docsync-ok` for infra-only). The root-level acknowledgement is deliberate:
  agents cannot write under `.claude/`, where the hooks and their settings live. `prove-docsync-packages.sh`
  hermetically confirms the hook also catches a `packages/ArchiveCore` source-only change, and that it judges
  only the commits the session itself created (its checkout's HEAD reflog), never what the engine or another
  session pushed to main meanwhile. Port the equivalent for a new repo.
- **One bounded item per fresh session, commit+push each.** A single long session is the *worst* case for
  context and dies whole on a usage cutoff. Fresh resumes off the durable plan are the best case — and they're
  what make a mid-run usage cutoff a no-op (the next cycle just continues).
- **Build ALL durable infra before doing any work.** Plan + daemon + prompt on disk first, so an early cutoff
  loses nothing. Then dry-run the daemon's guard predicates (COMPLETE check, lock staleness) before arming.
- **Coordinate against overlap.** A stale-lock (mtime) guard + a per-child heartbeat stops cycles/sessions
  from running two engines at once; worktree-first isolation + `git pull --rebase` before push stop parallel
  sessions from clobbering files or racing the push.

## Changing this setup — review discipline (added 2026-07-11)

The daemon (`archive-suite-autonomous.sh`), `daemon.sh`, the resume prompt, and this setup are
**Tier-2-equivalent infrastructure**: they drive autonomous, self-pushing work next to the file-safety
blast radius. Treat every change to them like a Tier-2 code change:

- **Adversarial self-review before install/arm.** Ask the failure-mode questions explicitly. (The original
  idle-output watchdog false-killed healthy sessions because plain-text `claude -p` buffers output to the end —
  one question would have caught it: *"Does `claude -p` write to the log incrementally?"* It does **not** in
  text mode, which is exactly why the 2026-07-12 health watchdog switched to `--output-format stream-json`,
  whose events DO flush per-event. See "Health watchdog" above.)
- **Prove the mechanism, don't assume it.** Dry-run the changed logic (simulate the loop; confirm the daemon
  arms + finds its PLAN/STATE) before trusting it on a live run.
- **Parity for renames/moves:** re-grep for stragglers AND confirm the daemon still arms, finds its plan, and
  launches a session.
- Never install a daemon change straight onto a running run without the above.

## Housekeeping — automatic worktree/branch GC (added 2026-07-11)

Each session mints a `wt/<slug>-<stamp>` worktree + branch. Clean ones the session self-removes (resume
prompt STEP 5), but dirty/interrupted ones — and **all** the merged branch refs — used to pile up (91 stray
`wt/*` branches accrued before the first sweep). The daemon now GCs its own leftovers itself: `housekeeping()`
runs in the loop **between sessions**. Both phases cover **all `wt/*` slugs** — sessions don't reliably follow
the `wt/autonomous-$stamp` template (they improvise slugs like `wt/notes-w3s1-…`), so a namespace narrower than
`wt/*` would strand the improvised-slug worktrees' `build/DD` and let it pile up unbounded over a multi-day run:

- **Phase 1 — worktree removal (all `wt/*`):** removes a worktree whose branch is an **ancestor of
  `origin/main`** (provably pushed) with a **plain `git worktree remove`, never `--force`**. The two gates
  together mean a worktree is reclaimed only when it is **both fully pushed AND clean** — i.e. genuinely
  finished. Any in-progress worktree is skipped: an *unpushed* one fails the ancestor gate; a *dirty* one
  (uncommitted or untracked-non-ignored content) is refused by the plain remove.
- **Phase 2 — branch deletion (all merged `wt/*`):** deletes every `wt/*` branch that is an ancestor of
  `origin/main`, whatever the slug. `git branch -D` **refuses a branch checked out in any worktree** (an
  active worktree — yours, or the running session's — is protected), and the merged gate means `-D` drops
  nothing reachable. This is what actually killed the original pile-up (branches were 91 of it).

**Why widened to all `wt/*` (2026-07-20).** Phase 1 was originally narrowed to `wt/autonomous*` to avoid
reclaiming a clean *interactive* worktree out from under the owner. But the disk-guard self-heal calls this
same `housekeeping()`, so a scope narrower than the slugs sessions actually create couldn't reclaim what it
leaked — improvised-slug `build/DD` (≈1 GB each) accrued with no GC, the exact failure a multi-day run must
avoid. Widening is safe because the **merged gate + plain remove** (below) already guarantee only a
fully-pushed, fully-clean worktree is removed. The one behavioural cost: a *fully-pushed, fully-clean*
interactive worktree the owner kept around (e.g. just to rebuild in) can now be GC'd between sessions — but
that is **zero data loss** (its branch ref survives; `git worktree add` + rebuild restores it), only a
convenience they'd re-create. Regression-guarded by `ops/autonomous/tests/prove-housekeeping.sh` (runs the
real `housekeeping()` against a 7-case worktree matrix).

**Why no `--force` (Tier-2 adversarial review, 2026-07-11).** A 3-lens review of the first draft (which *did*
use `--force`) found a **high-severity** hole: `--force` would delete a matched worktree's **uncommitted** work
(the ancestor gate is satisfied by any freshly-branched worktree). Same class of bug for a watchdog-killed
session's unpushed edits, and for a live build/bg grandchild still writing a merged worktree (`merged ≠ idle`).
Dropping `--force` makes git itself refuse any dirty/in-use worktree, so housekeeping is **structurally unable
to destroy unpushed or in-progress work** — it skips those and logs `left N merged-but-dirty/in-use
worktree(s) for manual review`. Purely local (no `git fetch`; the session's push already advanced the
shared `origin/main` ref) so it can't hang the loop; never touches the primary checkout.

- **Interactive coexistence:** your in-progress work is always safe — a worktree with any uncommitted or
  untracked-non-ignored content, or with unpushed commits, is skipped by one of the two gates. Only a
  *fully-pushed, fully-clean* leftover worktree (any slug) is reclaimed; its branch ref then goes in Phase 2
  once the worktree is gone (no data loss — it's on `origin/main`), but never while it is checked out.
- **Follow-up now resolved (2026-07-12):** the watchdogs previously killed only claude's pid, so a killed
  session could orphan a runaway build child. The health-watchdog change routes every kill through
  `_terminate_tree`, which TERM+KILLs claude's whole descendant tree (snapshotted up-front, with a detached
  KILL backstop). (The parent's `trap 'exit 0' TERM INT` still doesn't reap the backgrounded child on a TERM to
  the daemon itself — minor, and `daemon.sh stop` covers it by pkill-matching the subshells.)

## Plan compaction — keep the durable plan small (`compact-plan.sh`)

Every fresh session reads the whole plan to orient, so any section that grows unbounded silently inflates the
per-session startup cost. `compact-plan.sh` runs **between cycles** (lock released, no session active — it can
never race a session's append) and trims **three** growing sections back, archiving the overflow to recoverable
files (the plan is gitignored, so `.bak` + the archives are the recovery points, not git). It is also invoked a
second way since 2026-08-10: `health_gate()` runs it to **self-repair a document-only gate RED** before parking
(→ *Periodic health gate*, above), which is safe for the same reason — the gate too runs only when no engine
is active:

- **Pass 1 — `## Session Log`** (**newest-first** — sessions prepend): keep the newest `KEEP=6`, archive the
  older tail to `AUTONOMOUS_SESSION_LOG_ARCHIVE.md` (trigger: >`TRIGGER=10` entries **or** region >`SL_MAX_BYTES=30000`).
- **Pass 2 — `## Daemon Report`** (WS8, 2026-07-17; **newest-first**): keep the newest `DR_KEEP=8` inline,
  archive the older tail to `AUTONOMOUS_DAEMON_REPORT_ARCHIVE.md` (trigger: >`DR_TRIGGER=12` **or**
  >`DR_MAX_BYTES=30000`).
- **Pass 3 — `## WORK QUEUE`** (2026-08-04): archive **completed `[x]`** items (the queue's job is the ORDER;
  a done item adds nothing to it) to `AUTONOMOUS_WORK_QUEUE_ARCHIVE.md` once the region exceeds
  `WQ_MAX_BYTES=70000`.
  ⚠️ **That trigger was 120000 until 2026-08-10, which this pass could never reach** — `context-budget.sh` caps
  the *whole plan* at 180,000 B and the non-queue sections run ~94 KB, so the plan REDs the gate at a queue size
  around 86 KB, far below a 120 KB trigger. Pass 3 therefore no-op'd every cycle from the day it landed (its
  archive file had never been created), the plan drifted to 195,708 B / 108% of budget, and the gate parked the
  run instead — with the fix sitting one unreachable threshold away. Measured at 70000, on a queue region of
  101,990 B: with the tracker gap still open, 35 lines archived / 39,198 B reclaimed / plan → 156,510 B, floor
  62,792 B. **After the gap was closed the same session** (73 shipped items whose done-state existed only in the
  gitignored plan were backfilled into `SUITE_TODO_DONE.md`): **249 lines archived, 68,157 B reclaimed, plan
  195,708 → 127,551 B — 71% of budget — floor 33,833 B.** The lesson is in the gap between those two runs:
  **Pass 3's reach is bounded by what the trackers can vouch for, not by this threshold**, so a tracker gap
  silently halves compaction. Not set lower than the settled floor, or it re-fires forever archiving nothing.
  ⚠️ **Only items whose tag is independently recorded `[x]` in `SUITE_TODO.md` or
  `SUITE_TODO_DONE.md` are eligible** — `next-queue-item.sh` reads a *missing* tag as NOT done, so stripping a
  plan-only `[x]` would block any future dependent forever. Resolvability is preserved **by construction**, and
  Pass 3 deliberately leaves plan-only entries behind (those are a tracker gap to fix, not a compaction target).

**Answered HOLD gates (doc-fix, 2026-11-08).** The three passes deliberately never touch HOLD. When its
answered detail grows the plan over budget, an assigned doc-fix session can run
`bash ops/autonomous/plan-edit.sh "$PLAN" archive-answered`. Under the same stable plan lock, this appends
eligible completed answers (a ticked gate whose text records an answer: `OWNER ANSWERED`, or the older hand-written
`ANSWERED by the owner`, `AUTHORIZED by the owner`, `AUTHORIZED AND SHIPPED`, `ANSWERED <date>`) verbatim to `.maintenance/AUTONOMOUS_HOLD_QUEUE_ARCHIVE.md`, flushes them to disk,
then replaces each with a completed tag and a mandatory read-before-dependent-work link. Every answer and
constraint still binds. Open gates, ambiguous separated continuations, section narrative and the unwalked
Daemon Report stay inline. A stub stays while any line of the plan or `SUITE_TODO.md` names its gate, so the tag
remains resolvable for its dependants; once nothing names it, the stub is dropped and the answer stays in the
archive under its anchor (2026-11-20: 62 of 103 stubs). A later item citing a dropped gate is blocked as a missing
prerequisite, never run early; re-add the stub from the archive if it truly depends on that answer. A failed archive
write leaves the plan unchanged, and a second successful run is a no-op. Prove this on scratch with
`python3 ops/autonomous/tests/prove-plan-archive.py`. Since 2026-11-20 `compact-plan.sh` runs it every
cycle as Pass 4. The 2026-11-08 trigger was 166,365 B, including 76,427 B of HOLD (85 completed entries).

- **Pass 5 — `## E2E findings`** (`W49.plan-e2e-archive`, 2026-11-27): keeps the newest `E2E_KEEP=2` PASS
  reports inline and archives older PASS reports verbatim to `.maintenance/AUTONOMOUS_E2E_ARCHIVE.md`
  (gitignored, under the shared plan lock). A FAIL report and its derived fix items stay inline until every
  derived fix tag is recorded `[x]` in `SUITE_TODO.md` or `SUITE_TODO_DONE.md` (and not open `[ ]` in the
  plan or tracker); unrecognized entries stay inline. Proven by `tests/prove-compact.sh` (Case Q).

### 2026-08-04 — this compactor silently no-op'd for weeks. Read this before editing it.

Owner: *"token use is the real bottleneck for development, not build speed."* The plan had reached **462 KB /
~117k tokens** of per-session orientation cost while `compact-plan.sh` printed "no-op" every cycle. Four bugs:

1. **Format drift disabled Pass 1.** Sessions write Session Log entries as bare date-led lines
   (`2026-08-04 W3.cap-r3-fu9 \`sha\` — result`), not the `- ` bullets Pass 1 counted. 14 of 44 entries were
   visible; the other 1,059 lines sat *before* the first `- ` as untouchable "preamble".
2. **Pass 1 ran backwards.** The section is newest-first, but Pass 1 dropped "the FIRST `$CUT` (oldest)". The
   header text said *"append"*, which is how the mismatch survived. Fixing (1) alone would have archived the
   **32 newest** entries.
3. **Pass 1 tore multi-line entries** — it moved only `/^- /` lines, orphaning continuations.
4. **Pass 2 was broken the same way as (1)**: it wanted a bare column-0 `**[`, but the real section uses
   `### <date>` H3 headers and `- **[…]` bullets → `MN=0` in an 81 KB section.

**The lesson, encoded in the script:** a count-based trigger is a *proxy*; bytes are the cost. Both passes now
also fire on a **byte budget**, and each prints a loud `⚠⚠ ALARM` when a region is over budget but ~no entries
were detected — because a silent "nothing to cut" is precisely what hid all four bugs. **Never re-collapse an
alarm into a quiet no-op**, and if you change an entry-header rule, re-check it against the *authored* format.

**Enforcement lives outside this script too:** `context-budget.sh` (run by the health gate, free) fails the
gate when any orientation document exceeds its budget — so if a detector ever breaks again, the resulting
growth REDs the gate instead of quietly costing tokens. When it fails, **fix the document, not the budget.**
Since 2026-08-10 the daemon attempts that fix *itself* first (compact → re-gate → park only if still red), so a
budget RED reaching the owner now means compaction ran and was **insufficient** — a real document edit is owed,
not a re-run of the compactor. ⚠️ 2026-08-10 also showed the limit of that enforcement: it can only RED the
gate, and REDing the gate merely *stops* the run — for however long the document stays over — while the pass
that would have fixed it sat behind an unreachable trigger. **Enforcement is not repair.**

All three passes are **safe by construction**: region-bounded (Pass 3 owns the WORK QUEUE's completed items;
DIRECTIVES / RESUME / HOLD QUEUE / RUN STATUS are never touched by any pass), they build the result in a temp
file and **validate every live anchor survives + the pre-region is
byte-identical before replacing**, keep a `.bak`, bail leaving the plan untouched on any anomaly, and are
idempotent (no-op under trigger). Each pass is wrapped in a subshell so an early no-op `exit` cannot skip the
passes after it. All three run *after* the work fingerprint is sampled, and the Daemon Report / Session Log
sections are excluded from it, so a rotation is **never** miscounted as the run advancing. Proven by
`tests/prove-compact.sh` (72/0). ⚠️ The self-repair path calls this script at a DIFFERENT point in the cycle —
from `health_gate()` — so if you add a pass, check it is safe there too: the gate runs with no engine active
(same guarantee), but it does **not** re-sample the fingerprint afterwards.

## Dependency gating — `(blocked-on: …)` (`next-queue-item.sh`, WS9)

Accumulating dependent work must run in ORDER. A WORK QUEUE item can name a prerequisite in its line:

```
- [ ] **W15.b — wire the pane** (blocked-on: W15.a) — needs the model type W15.a adds first.
- [ ] **W15.c — polish** (blocked-on: W15.a, W15.b) — after both.
```

`ops/autonomous/next-queue-item.sh` resolves this DETERMINISTICALLY (same philosophy as the idle-backoff
fingerprint — don't trust the model to grep): it prints each `[ ]` WORK QUEUE item in priority order as
`ok<TAB><tag><TAB>text` or `blocked:<unmet-tags><TAB><tag><TAB>text`, deciding each `(blocked-on: T…)` against
checkbox state across the plan **and** `SUITE_TODO.md`. A prerequisite `T` is satisfied iff some checkbox line
whose leading tag is `T` is `[x]` and none is `[ ]`; a **missing** `T` counts as unmet (blocked + visible), so
a typo can't cause an out-of-order run. Exit codes: `0` = ≥1 actionable item, `4` = items exist but ALL are
dependency-blocked, `3` = empty queue. Resume-prompt **STEP 2** runs it and picks the first `ok` item that
isn't also GUI-/hold-gated; when everything actionable is blocked the run simply parks (the idle backoff
handles a fully-blocked queue as a clean terminal state — no daemon change needed). A tag is an item's leading
token after its checkbox (`W15.a`, `W3.f1`, `W13.oai-1`); keep prerequisite tags distinctive. Proven by
`tests/prove-dep-gating.sh` (chains, satisfied/missing/circular prerequisites, multi-prereq, cross-tracker,
tag-parse).

## Cluster items — `(cluster: farmshare|sherlock)` (`cluster-reach.py`, W46.engine-cluster)

An item that must exclude one or more agent families says so with `(agent: !claude)` (or `(agents: !claude, !codex)`):
the queue hook sends those names to the Agent Manager as the item's `exclude_agents`, so any other configured agent
family can pick it up (preferred for cross-family bug verification; owner, 2026-12-16). An item that genuinely must
run on one specific agent says so with `(agent: codex)` (or `(agents: claude, codex)`): the queue hook sends it as
the item's `agents`, and the engine offers the item only to those agents, waiting while none of them has room and
giving the other agents the next item meanwhile (Agent Manager CONTRACT.md, section 2; owner, 2026-11-20). A name
other than `claude`, `codex`, or `gemini` blocks the item with the reason. It names an agent, not a model: the
engine's `item_start` and `codex_item_start` in the registry set model overrides. See
[`AGENTS.md`](../../AGENTS.md#independent-verification) for cross-model verification.

An item that needs a cluster says so with a `(cluster: NAME)` marker. It is not a `(uses: …)` value, because
`worker-state.py` and the Agent Manager refuse unknown ones. The queue hook (`ops/agent/hooks.py`) offers such an
item only when `cluster-reach.py`'s `offer()` allows it, and only once its `(blocked-on:)` prerequisites are met:

- **Sherlock: always, for the Mac-side preparation only.** `cluster-reach.py`'s `PREP_ONLY` clusters are never
  contacted, not even by the preflight, because Sherlock's `/etc/agents` rules forbid supervisor-driven sessions.
  The session prepares the item and ends with `plan-edit.sh PLAN hold TAG NOTE` (it appends `(needs: owner)`);
  an owner-started session submits, marks the ledger `submitted` (never offered while so marked), collects, marks
  `finished` and runs `plan-edit.sh PLAN release TAG NOTE` (root CLAUDE.md, "Cluster work runs on Sherlock").
  Since W46.sherlock-batch (2026-10-28) that is done in batches: the preparing session also commits the pack's
  manifest `ArchiveProcessor/scripts/segbench/sherlock/packs/<TAG>.json`, and the owner-started session runs
  `sherlock/batch_mac.py` and `batch.sh`, which submit, mark, collect and release every ready pack at once
  (execution-plans/sherlock-access.md §"Batches").
  `.claude/hooks/no-sherlock.sh` refuses, in unattended sessions, any command naming Sherlock's hosts or socket.
- **FarmShare: the login answers.** The bounded, read-only preflight of `execution-plans/farmshare-access.md` runs through
  the owner's existing SSH master (`~/.ssh/cm-farmshare`). With no socket it fails without touching the network; `BatchMode=yes` and
  `ProxyCommand=false` mean it can never prompt or open a fresh login. The answer is cached for five minutes in
  `$AGENT_STATE/cluster-reach/<NAME>.json`, because the engine runs the queue hook often.
- **or Box holds the results.** Once `W46.box-collect` is done, an item whose ledger says `in-box` is offered
  without SSH: only collection is left.

Otherwise the item is `blocked` with a reason starting `cluster NAME not reachable`, which the engine skips
silently. The queue hook stays read-only on the repo (the Agent Manager's contract); the **upkeep** hook runs
`cluster-reach.py ask`, which writes at most one Daemon Report line a day (`- **[Cluster login]** (DATE) — …`, an
entry opener under both of `hooks.py`'s report rules, without "no decision", so the owner is emailed) naming each
cluster with the items ready to submit and the items submitted or finished to collect; a day's stamp is
`$AGENT_STATE/cluster-ask-DATE`. Nothing waiting on the login means no line. Upkeep never runs while a session of
this project runs, so on a busy day the line comes at the next gap between sessions. Sherlock is not in that
daily line: the same `ask` writes one `- **[Sherlock batch]** (DATE) — …` entry, also emailed, when 3 packs are held
ready to submit, the oldest has waited 5 days, or a submission has waited 5 days to be collected, and not again for
the same packs within 5 days (stamp `$AGENT_STATE/sherlock-batch-ask`). `cluster-reach.py ready` lists the packs.

**The ledger** is one word per item in `$AGENT_STATE/cluster-jobs/<TAG>`, written with
`ops/autonomous/cluster-reach.py mark TAG submitted|finished|in-box|clear`. A session that submits an item's jobs
marks it `submitted` (the ask counts it as one to collect, because only a login can tell it has finished); one that sees them
finish marks `finished`; the Box pickup marks `in-box`; the item's completing session marks `clear`. No file means
nothing submitted yet. `ops/autonomous/cluster-reach.py check farmshare` runs the cached preflight by hand.
Tests: `ops/agent/tests/test_hooks.py` class `Cluster`; the batch, `ops/agent/tests/test_sherlock_batch.py`.

## The bench cache — `cache-budget.py`, `segbench/torch-env.sh` (W40.cache-budget, 2026-10-29)

`~/Library/Caches/ArchiveSuiteRehearsal` holds what segbench items download and write: models, Python environments,
rendered pages, outputs. It grew from 37 GB (21 Oct) to 92 GB (29 Oct) and the engine parked at 10 GB free, because
nothing ever cleared it; the housekeeping GC covers only build products in worktrees.

**Measured.** The upkeep hook runs `ops/autonomous/cache-budget.py` at most every six hours (`--force` to measure
now). It writes `$STATE/cache-budget.txt`: total and available disk (free plus purgeable, as Finder counts it), each folder over 100 MB, every venv with its PyTorch
version, and the retired worktrees. `WARN` lines lead it. Budgets, derived in the script's header and overridable by
environment: the cache 65 GB, one folder 5 GB, the shared model caches (`mlx-hf`, `hf`) 35 GB, available disk 30 GB. It
never deletes or moves anything. Test: `ops/agent/tests/test_hooks.py` class `Upkeep`. Under 30 GB available, and before a low-disk park, the Agent Manager's disk tidy (2026-12-08) moves finished items' retired worktrees to the Trash and runs `uv cache prune`; it leaves this cache's item folders alone.

**Items clear up after themselves.** The rule is in CLAUDE.md ("The bench cache") and the resume prompt's STEP 4: the
completing session deletes its own rebuildable scratch (rendered pages, written PDFs, extracted archives, stage
copies, a private venv) and records in the DONE entry what it kept and why. Kept: inputs that are slow or costly to
get again (downloads behind a login, paid outputs), results not yet committed or scored, and anything an open item
names. The size of a folder is not a reason to delete an open item's inputs.
Training and evaluation packs are never scratch (owner, 2026-12-16; workspace rule in `~/Claude/CLAUDE.md`, "CrashPlan
backups"). The pack, split manifest, `freeze.json` and labels behind a kept model or a published figure move to
`~/Models/<project>/<model>/pack/` with a verified copy on Archive Test when the model is archived; this cache is
excluded from CrashPlan, and Colab's `/content` disk is gone when the runtime ends. Before deleting a folder here,
search the repo, `~/Models` summaries and open items for its path, and keep anything named. Lost this way: the
`w52-v2-train-full` pack (`W52.proc-note-link-vlm-localize/colab-io/`, deleted 8–10 Dec 2026 though
`merge_convert_summary.json` named it).

**One model cache.** `mlx-hf/` is the Hugging Face cache for every open model the Mac runs (30 Oct 2026). Scripts
reach it through `ArchiveProcessor/scripts/segbench/model_store.py`: `model_store.use()` sets `HF_HOME` to it unless
the caller set one, and `model_store.snapshot(repo, revision)` gives a snapshot's folder for a script that loads by
path. `use()` runs before anything imports `mlx_vlm`, because huggingface_hub reads `HF_HOME` once, at import, and
it refuses if that already happened. Four scripts had set it after the import, so they read and downloaded into
`~/.cache/huggingface`. On 30 Oct the same models sat in three caches, 11.9 GB of duplicate blobs. The Vision OCR
lab's models (13.3 GB) were moved into `mlx-hf`, and `~/.local/share/visionocr-ocrlab/hf/hub` is now a link to
`mlx-hf/hub`, so the lab's own scripts still find them. The duplicates in the lab and in `~/.cache` went to the Trash,
12.2 GB. `~/.cache/huggingface/hub` keeps the PyTorch models that scripts load from the default cache (GLiNER, timm,
CHURRO, vit-historical-page, PP-OCRv6 det; 2.8 GB). Its Qwen3.5-4B, Qwen3-VL-8B and Gemma 3 12B entries are links
into `mlx-hf`, for scripts on older branches and for `mlx_vlm.server`. A new Mac model downloads into `mlx-hf`
through `model_store.use()`, never into a second cache.

**One shared PyTorch.** `ArchiveProcessor/scripts/segbench/torch-env.sh` builds `torch-env/` in the cache once
(Python 3.12, torch 2.15.0, torchvision, numpy, pillow, safetensors, huggingface-hub; 0.7 GB, 2.5 min) and prints its
python; `torch-env.sh add PKG…` installs an item's extras pinned to that base, so no item can move torch for the
next. A package that cannot install against the pins gets a private venv in the item's folder, its reason in the item
notes, and is removed when the item completes. The seven private environments already there (2.12–2.15, about 7 GB
on 29 Oct; the report lists them) are left for their items: `place_hands.py` and `ent_score.py` name theirs by path. uv keeps the downloaded wheels in `~/.cache/uv`, which makes a rebuild take seconds; `uv cache prune` or deleting it
is safe.

**What may move to the owner's OneDrive backup** (`~/Library/CloudStorage/OneDrive-Stanford/Archive Suite backup`)
when the disk is short. Only the owner's session moves anything; an engine session names it in the Daemon Report (no
decision). What has moved is listed in the backup's `MOVED.md` (29 Oct: IIT-CDIP imagetars, reader-sample,
reader-session-1, the 24 retired worktrees, Vision OCR's model-home, ocrlab and September truth runs; 30 Oct:
`date-tagging/traceable`, `date-tagging/iitcdip` and `bench-corpus/raw`, 4.2 GB; 31 Oct: `reader-sample` again, 9.0 GB,
after W40.fts-snippet-sample-rerun shipped, and from Vision OCR `testdocs` and the engine's `model-files`, 1.8 GB,
in a `vision-ocr` folder with its own `MOVED-2026-10-31-vision-ocr.md`; 5 Nov: `enh-ocr-input/stage`, `weights` and
`src` and `ent-robust/g17`, 8.3 GB, with `MOVED-2026-11-05.md`, then `enh-dewarp/src` and `hf`, 2.2 GB, with
`MOVED-2026-11-05-b.md`; then `enh-ocr-input/images`, `lines` and `lines-jobs.tsv` and `sherlock-results/`
`enh-ocr-input-20261022` and `ent-robust-20261029`, 0.8 GB, with `MOVED-2026-11-05-c.md`; then `mixed-def/pages`, 1.8 GB, with
`MOVED-2026-11-05-d.md`, after W46.mixed-route-bands shipped; 28 Nov: `reader-sample`, 8.5 GB, with `MOVED-2026-11-28.md`; 29 Nov: returned the 8.5 GiB `reader-sample`
scratch set to OneDrive after W40.reader-prose-more finished, with `MOVED-2026-11-29.md`. On the same date,
the owner backed up the finished 5.10 GB Archive Processor user-route audit in
`2026-11-29-Claude-project-backup/w40-route-audit`, with its own `MOVED-2026-11-29.md`. On 30 Nov the owner confirmed
moving `Archive-Suite-backup-2026-11-30` to OneDrive. Its `MOVED-2026-11-30.md` lists 52,760 KiB of finished Sherlock
OCR benchmark outputs and job accounting from `sherlock-results/` for the 895-page and 96-page comparisons; 2 Dec:
moved `2026-12-02-Long-Term-Storage-Backup` (with `MOVED-2026-12-02.md`) to OneDrive when retiring `Long term storage`,
including the ten Oct 2026 `FarmShare-*` folders (~6.5 GB, including the 8-bit MLX `date-2b-8bit` and `seg-date-2b-8bit`
builds) and the pre-rewrite `Preserved Bundles/` backups (330 MB); private `owner-answers/` and `On-Sherlock.md` moved
to `.maintenance/`; 8 Dec: moved `2026-12-08` (8.5 GB, with `MOVED-2026-12-08.md`) to OneDrive, containing 28 completed Oct–Nov 2026 folders from `~/.local/state/archive-autonomous/artifacts/` (`layout-photo-20261030` zipped for OneDrive path length) and 12 completed folders from `ArchiveSuiteRehearsal/` (`date-tagging`, `date-image`, `seg-tabme`, `corpus-pairs`, `gateway-gpt-claude`, `ocr-rescore-cache` zipped, `seg-boxes`, `ct-truth`, `seg-adapt-lora`, `date-route-pipeline`, `enh-dewarp`, and `sherlock-results`), while trashing ~11.2 GB of orphaned/duplicate HF hub blobs and ~2.0 GB of rebuildable scratch). 9 Dec: the owner moved `2026-12-09` (14.3 GB, with `MOVED-2026-12-09.md`) to OneDrive: `rc2-vm-suites/`, the logs, screenshots and Xcode result bundles of the finished W50.rc2-reverify-full-vm-suites from `~/.local/state/archive-autonomous/verification-artifacts/` (one `uitest.xcresult` zipped for OneDrive path length); `verification/evidence/core/W50.rc2-reverify-full-vm-suites.md` cites those folders by their original paths. 10 Dec: the owner moved `W50.rc2-uitest-drift-reader/` (438 MB, with `MOVED-2026-12-10.md`; both sit at the backup's root, not in a dated folder) to OneDrive: the VM run logs and Xcode results (run1–run3) of the finished W50.rc2-uitest-drift-reader from `~/.local/state/archive-autonomous/verification-artifacts/`; its DONE entry in SUITE_TODO_DONE.md describes those runs.
**The external drive (owner, 2026-12-15).** The owner asked that what can move go to the Archive Test drive, and that
Agent Manager work assume the drive is generally connected. A moved folder goes to the drive and its original path
becomes a symlink, so scripts keep working while the drive is mounted; a missing drive shows as a dangling link, and the
item reports it rather than downloading again. Bench cache folders go to `/Volumes/Archive Test/ArchiveSuiteRehearsal-offload/<name>`
(as on 14 Dec); others go to `/Volumes/Archive Test/AgentManager-offload/`, whose `MOVED-2026-12-15.md` lists each
original path. 15 Dec: `bench-corpus`, `ocr-truth`, `W52.proc-note-link-def-and-router`, the local
`W52.bench-lang-script-expand-2026121{3,4}-*` folders, `ArchiveSuite-Colab` and `bench-corpus-frozen` from Application
Support, and the engine's `artifacts` and `model-files`, about 28 GB. The VM (`~/.tart`) and its share root
(`~/.tart-mirror/vm-artifacts`) stay on the internal disk. 16 Dec: the models came back to the internal disk (owner:
"keep the models on the internal drive"): the rehearsal Hugging Face cache (`mlx-hf/hub`, about 34 GB) and the
engine's `model-files`, with Processor's test sets `processor-set`, `owner-set-grow`, `layout-order` and
`layout-photo-newspapers`, so Processor runs need no drive and Agent Manager no longer holds them while it is out.
The copies on the drive are a backup as of that day.

The walkthrough moves what is movable now (`~/Claude/CLAUDE.md`, "The walkthrough", step 7). Sessions cannot
read OneDrive (macOS blocks `~/Library/CloudStorage`), so an item that needs a moved folder reports it and asks the
owner to copy it back to its original path, rather than failing or downloading it again. Sizes 29 Oct; each when nothing open reads it:

| Folder | Size | What it is | Movable when |
|---|---|---|---|
| `enh-dewarp/` (`src`, `hf` moved 5 Nov; the rest) | 1.9 GB left | dewarp bench and model sources, W46.enh-dewarp (shipped) | `images`, `stage`, `lines` once Phase 4 settles whether a dewarped copy is offered |
| `sherlock-results/` | 0.8 GB | downloaded cluster outputs | each batch once its item is scored and shipped |

Never moved here: `mlx-hf/` (the one model cache, above) and owner session folders. An owner session folder goes to
the Trash instead, unasked, once its session is filed (the next pack or the fold says so) and nothing open reads it
(owner, 2026-11-06: "it's fine to delete owner session folders"; `notes-session-1`, 8.5 GB, was the first). Only the
walkthrough does this; an item session never deletes one.

**A model with no current plans is deleted** (owner, 2026-10-31). The walkthrough moves a model in `mlx-hf/` to the
Trash, unasked, when no open item and no app source names it and it can be downloaded again by its repo id (a public
Hugging Face repo, not one behind a login or a gate). A script that loads a model by default counts as naming it when
an open item runs that script. A model that is hard to get again stays. Its files in the shared `hub/blobs/` store go
too, unless a kept model's snapshot also resolves to them, and so do links into it from `~/.cache/huggingface/hub`.
An item that later needs it downloads it again through `model_store.use()`. The first pass, 2026-10-31, removed
Qwen3.5 9B, LightOnOCR 3 4B (prithivMLmods MLX), TrOCR Kurrent and three empty stubs (pixtral 12B, nara-lightonocr,
lightonai LightOnOCR), 13.8 GB. Qwen3.5 4B stayed: the item-field, date and kind scripts of the open W47 items load it
by default.

The retired worktrees in `$STATE/retired-worktrees` (the engine's recovery copies, listed in the report) are
not the owner's to clear: the walkthrough moves each to the Trash, unasked, once its item is finished and its
`refs/agent-manager/recovered` ref exists (owner, 2026-10-31; `~/Claude/CLAUDE.md`, "The walkthrough", step 7).
Engine sessions leave them alone.

## The measurement review — `W46.measure-review`, `ops/agent/measure-review.py` (owner, 2026-10-30)

**Why.** Each result is written by one engine session that judges its own measurement, and nothing looked across
them. On 2026-10-30 the owner found W47.item-fields-truth scoring the app against a truth two small open models had
built; the audit that followed (`execution-plans/processing-review/11-measurement-audit.md`) found the same classes of
flaw across the review. Two fixes: every result report carries a measurement card (root `CLAUDE.md`), and a standing
review on the strongest model reads what has landed and reworks the queue.

**Cadence.** `measure-review.py upkeep` (the upkeep hook) ticks `W46.measure-review-due` in `## RECURRING` once 12
items have finished with a result since the last review (owner, 2026-11-11; it was 8 from 2026-11-04). An item counts when a commit on
origin/main names it in its subject and touched `ArchiveProcessor/segbench-results/` or `ArchiveOCRBench/data/` other
than a built table or index there (`settings-routes.json`, `ocr-page-guidance.json`, `SUMMARY.md`: pass 14), and
the item is ticked in `SUITE_TODO_DONE.md`; its checkpoint commits count once, when it is done. Items the review filed
do not count. They are read from the pass's note: **each item a pass files is listed on a `**Queue:**` line of its
note**, as every pass since the third has done, either one item per line with prose from the first comma or a
comma-separated list of tags, each with an optional parenthetical, continued across lines until prose (passes 22 and 23;
read in full since 2026-12-16, when the first-tag-only reading let two shipped pass-23 items re-tick the gate); a DONE entry whose first line opens its description with "Measurement
review <date> pass N, P<N>-<k>" counts as review-filed too. A pass's remark appended to an owner's item does not. Neither time nor the number
of commits opens a review (until 2026-11-04 it was 8 result commits or a week with one, which ran it almost daily).
Agent Manager starts `W46.measure-review` on Fable High with Claude or GPT-6.2 Astra High with Codex.
Either can escalate to XHigh. In a running session, `AGENT_MODEL` and `AGENT_EFFORT` give the assigned rung.
`status` shows what landed and whether a review is due;
`cards` lists result reports since the last review with no measurement card; `deps` lists open items waiting on a
tag that exists nowhere, and dependency cycles (W42.int-s1..s7 and AM-restructure-R3 are expected there: Phase 4
and the Agent Manager file them).

**The review session, in order.**

1. Read `measure-review.py status` and `cards`; read each listed result report, its item's DONE entry and commit body.
   All agents use code, aggregates and plans only (owner, 2026-10-30).
2. Judge each result against the six classes: truth weaker than or circular with what it judges; selection by a
   tested route, by ABBYY text or by convenience; noise read as a result; unequal comparisons or one OCR set only;
   a verdict that sets a default, a route or closes work on too little; stale or cyclic dependencies (`deps`).
3. Follow the [independent reviewer rule](../../AGENTS.md#independent-verification) for every finding. Record the
   reviewer's model and which findings stood, changed or were withdrawn. The refuter must be another model family
   (owner, 2026-12-02). When Codex and Gemini are both at their weekly limit, send the claims with verbatim evidence
   excerpts (code, aggregates and plan text only) to a non-Claude model on the Stanford gateway with
   `ops/agent/measure-review-refute.py PACKET.md` (GPT 5.6 Luna by default; about a cent a pass; pass 22) rather
   than wait days for a reset; the packet and reply stay in the bench cache.
4. Write `execution-plans/processing-review/measure-reviews/<date>.md` (findings, severity, fix, what stands).
5. Rework the queue with `plan-edit.sh` only (`add`, `depend`, `undepend`, `block` for an owner sheet) and keep
   `SUITE_TODO.md` in step: re-measure or rebuild a truth a conclusion depends on, add scoring conditions, re-rank,
   file owner sheets as gates under the rule below. Never edit a claimed item (`~/.local/state/archive-autonomous/claims`);
   carry its condition in the item that consumes its result. Ask first, in the Daemon Report as a decision, before
   retiring an item, moving one behind `W46.nice-to-have`, or any spend past $7 for one piece of work.
6. `check-tracker-sync.sh`, commit and push, then `measure-review.py done <the commit reviewed up to>` and
   `plan-edit.sh PLAN rearm W46.measure-review-due '<date>: reviewed up to <sha>'` after the independent check
   and final review are complete. A draft awaiting a reviewer leaves the last-reviewed baseline and due gate in place.
   Remove the draft after completing the pass. The standing item stays open.

**When a truth needs the owner** (the canonical rule; the audit's §2 has the per-set table). His reading is needed
when only he knows the answer (his collections' conventions, what counts as a document, his own tags, what a page
hides); or when the drafters are not clearly stronger than every scored route, or a drafter or close relative is
scored; or when the verdict sets a default or route, or closes a line of work, inside the truth's likely error. A
strong model through the gateway is enough when two different families draft blind, both stronger than every scored
route, neither scored (or a drafter scored only on owner-ruled items), and the result is a relative comparison well
above the truth's error, or a nice-to-have. Never: agreement as truth with a drafter scored; a set chosen by a scored
route's labels; ABBYY text; a model ruling its own disputes without the count reported. The smallest pass is the
disputes that can decide a verdict plus about 20 random agreed controls (more where a drafter's family is scored),
with boxes on the image and an estimate of his minutes. An unattended session builds the sheet, judges the timing
(root `CLAUDE.md`, owner review sessions), blocks the scoring item on a HOLD gate that names the sheet, its size, its
minutes and what it decides (`block`, then `depend` the gate on the item that builds the sheet), and adds a Daemon
Report line (no decision); the gate reaches him at the next walkthrough.

## Item-note compaction — `compact-item-notes.py` (W52.ops-item-notes-compaction-and-guard, 2026-12-18)

`execution-plans/items/<TAG>.md` is read whole by every session that continues the item. `python3 ops/autonomous/compact-item-notes.py --check` lists notes over 30 KB (`context-budget.sh` prints the same, advisory); `--apply` moves the older DATED `## ` checkpoint sections (keeping the newest 3, fewer if still over 20 KB) verbatim into `execution-plans/items-archive/<TAG>.md`, which sessions do not read and the budget guard skips. Undated sections (spec, standing rules, data tables) are never moved. A claimant whose note passes 30 KB runs `--apply` before its next checkpoint commit.
