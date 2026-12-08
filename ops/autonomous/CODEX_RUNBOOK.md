# Working the queue with Codex (or any agent other than the daemon)

This is the loop for an external agent that drains the daemon's work queue while the daemon is stopped. It
uses the same queue, the same trackers and the same rules as the daemon, so either one can pick up where the
other stopped. Read [`AGENTS.md`](../../AGENTS.md) for shared rules, including independent verification, and
follow the linked project procedures. This file puts the work in order.

## Unattended work through Agent Manager

Agent Manager runs the queue on the subscriptions in its registry. For a Codex assignment, it sends
`codex-preamble.txt` ahead of the shared resume prompt and handles usage waits. The owner starts or stops the
project in Agent Manager. While it is running, work from the engine's assignments. See [Install / run](README.md#install--run).

## Starting prompt for the owner

Paste this into Codex, opened on `~/Claude/Archive Suite`:

> Work the Archive Suite queue by following `ops/autonomous/CODEX_RUNBOOK.md` exactly. I stopped Archive Suite in Agent Manager.
> Keep going item after item without checking in; stop only for the reasons the runbook lists.

After that, "Continue" is enough to resume after an interruption.

## Before the first item

1. Confirm the owner stopped Archive Suite in Agent Manager. Run
   `/usr/bin/python3 "/Users/cp1/Claude/Agent Manager/manager.py" status` and check for an owner stop under
   Archive Suite. Confirm the `com.agentmanager.run.archive-suite` job is unloaded and that no Archive Suite
   engine session or live claim remains. A pause, a park, or the retired daemon's status is insufficient.
   If any check is uncertain, leave queue selection with Agent Manager and tell the owner.
2. Run `./ops/autonomous/check-handoff.sh` from the primary checkout. It must end `HANDOFF: CLEAN`. If it does
   not, fix what it names before taking new work; a leftover from the last session comes first.
3. Set up the shell the way the daemon does, so nothing you run can draw on the owner's screen. Claude's hooks
   do not run under Codex, so these two lines are the only guard you have:
   ```bash
   export ARCHIVE_UNATTENDED=1
   export PATH="$PWD/ops/autonomous/bin:$PATH"   # run from the checkout you are working in
   ```
   GUI checks go to the off-screen VM: `ops/gui/vm-gui-runner.sh <reader|notes|processor> xcuitest`.

## The loop, once per item

1. **Pick.** Run `./ops/autonomous/next-queue-item.sh` and take the first `ok` item whose `(agent: …)` or
   `(agents: …)` marker permits Codex. Items without an agent marker are open to either agent. Queue order
   sets the priority. Items in the plan's `## HOLD QUEUE` are reserved for the owner.
2. **Read.** `grep -n '<TAG>' SUITE_TODO.md` and read the item's whole entry. Then read the touched app's
   `CLAUDE.md` and `AGENTS.md`. If the tag appears in `OWNER_AUTHORIZATIONS.md`, its ⛔ constraints bind you.
   Run `git log --oneline --grep='<TAG>'`: if a final commit already exists, the item is done and only the
   trackers are behind. Reconcile them and pick again.
3. **Isolate.** From the primary checkout:
   ```bash
   stamp="$(date +%Y%m%d-%H%M%S)"
   worktree_path="/Users/cp1/Claude/.worktrees/archive-suite/suite-wt-<slug>-$stamp"
   mkdir -p "$(dirname "$worktree_path")"
   git worktree add "$worktree_path" -b "codex/<slug>-$stamp"
   ```
   Work only in that worktree. Run `xcodegen generate` in each app you build.
4. **Do and verify.** Clean build with no new warnings, then the touched app's smoke test
   (`./test-smoke.sh archivecore|reader|notes`; the `processor` smoke spends a few cents). Tier-2 work
   (Capture/Net, file-writing tag output, finalize/manifest, actor isolation, the tag/PDF SPEC, shared
   ArchiveCore) also needs an independent adversarial review of the diff and a functional test on scratch
   copies. Never touch the real corpus at `~/Desktop/Google Drive/Archival Photos/`.
5. **Checkpoint.** On a long item, commit and push at every green point, with `(checkpoint n/N)` in the
   subject. Only the final commit moves the tracker entry. Uncommitted work is the one thing that has actually
   been lost in this repo.
6. **Ship.** The final commit contains the code and the tracker change together:
   - move the item's whole entry from `SUITE_TODO.md` to the END of `SUITE_TODO_DONE.md` (append-only,
     `merge=union` — see its header), as `- [x] **<TAG> — <title>** · §<section> … SHIPPED <date> (this commit)`,
     ending with its own `  <!-- /<TAG> -->` line. Write the tag bare. A tag wrapped in
     backticks (`` **`W9.b5`** ``) cannot be parsed by the tracker scripts;
   - update `KNOWN_ISSUES.md` and delete a shipped `execution-plans/` plan where that applies;
   - write the subject as `<type>(<scope>): <TAG> — <summary>`. The tag must be in the subject, because
     that is how the next session finds prior work on an item. Add a body saying what was verified and a
     trailer naming the agent and model, for example `Agent: Codex (<model>)`.

   Then publish using the [approved helper](../../CLAUDE.md#worktree-first--mandatory-before-any-edit-every-agent--instance).
   Use the same helper for checkpoint commits.
7. **Record.** Immediately after the push, and not before it, tick the item in the primary checkout's
   `.maintenance/AUTONOMOUS_PLAN.md` (`[x]`, the sha and a one-line result) and append a line to its
   Session Log. The plan is gitignored, so this edit is invisible to git and the easiest step to forget. The
   daemon reads only the plan to choose work: an unticked item is done twice.
8. **Hand off.** Advance the primary checkout, check, and clean up:
   ```bash
   primary="$(dirname "$(git rev-parse --git-common-dir)")"
   git -C "$primary" merge --ff-only origin/main
   "$primary/ops/autonomous/check-handoff.sh"
   git -C "$primary" worktree remove "$worktree_path"
   git -C "$primary" branch -d "codex/<slug>-$stamp"
   ```
9. **Gate when due.** The daemon runs the full health gate once 30 commits have landed since the last green
   one, and nothing else does; while it is stopped, you are the cadence. Use its state files, so the count
   carries over in both directions:
   ```bash
   state="$HOME/.local/state/archive-autonomous"
   last="$(cat "$state/last-gate" 2>/dev/null)"; n=999   # never gated, or an unknown sha: due now
   [ -n "$last" ] && n="$(git -C "$primary" rev-list --count "$last..HEAD" 2>/dev/null || echo 999)"
   if [ "$n" -ge "${AUTONOMOUS_GATE_EVERY:-30}" ]; then
     "$primary/ops/autonomous/health-gate.sh" > "$state/last-gate.log" 2>&1 \
       && git -C "$primary" rev-parse HEAD > "$state/last-gate"
     tail -3 "$state/last-gate.log"
   fi
   ```
   It runs at the primary checkout, which step 8 just advanced to `origin/main`, and takes 15 to 50 minutes.
   It launches apps, so request execution outside the Codex sandbox (inside it the gate exits 3 at once).
   `last-gate` moves only on GREEN. On RED, making the gate pass is your next item, before any queue item: the
   log names the failing steps and their output; reproduce each step alone, fix the cause and ship it under the
   failing item's tag if one exists. Never weaken, skip or remove a check to get green. A step that fails
   because of something only the owner can supply is a stop reason (below).

   Then go back to step 1 without asking.

## Filing new work

When filing a follow-up, add an open checkbox to `SUITE_TODO.md` and mirror its tag byte-for-byte in the
live plan. For unattended work, add the mirror to `## WORK QUEUE` with
`bash ops/autonomous/plan-edit.sh "$PLAN" add TAG AFTER-TAG '**TAG — title** (lane: …) — detail in SUITE_TODO.md.'`
(it takes the plan lock; never edit the plan by hand while workers run). An item that is not in the plan does
not exist for the daemon. If the follow-up must wait for another item, write `(blocked-on: <TAG>)` on it;
the resolver reads that tag and cannot read prose. Give it a `(lane: …)` on its first line, the same in both
files (`ops/autonomous/README.md` §W35.claims lists the lanes); an item with none is `suite` and blocks every
other worker while it runs.

For a follow-up only the owner can perform, such as a signed-app test with a physical phone, copy the open
tracker line into `## HOLD QUEUE`, including its checkbox, lane and `(needs: owner)` marker. For example,
`bash ops/autonomous/plan-edit.sh "$PLAN" append '## HOLD QUEUE' '- [ ] **TAG — title** (lane: processor) (uses: light) (needs: owner)'`.
Run `HANDOFF_MODE=visibility bash ops/autonomous/check-handoff.sh` from the filing worktree to verify
the new tracker entry against the live plan before publishing.

## When to stop

Stop and report to the owner only when:

- `next-queue-item.sh` prints no `ok` line;
- git refuses an operation (never `--force`, `reset --hard` or `branch -D` past a refusal; the files may be
  another session's work);
- the daemon turns out to be running;
- the item needs something only the owner can supply: a write to the real corpus, a release (DMG,
  `gh release`, version tag), a key, an account, a device, or a matter of taste.

For that last case, append a short entry to the plan's `## Daemon Report` saying what is needed, and take the
item out of the automatic pick: add `(blocked-on: <TAG>-owner-ok)` to its line in the plan's `## WORK QUEUE`
(the resolver reads only that; mirror it into `SUITE_TODO.md` in your next commit), and a
`- [ ] **<TAG>-owner-ok — OWNER GATE for <TAG>: <the question>**` line under the plan's `## HOLD QUEUE`. The owner
ticks that line on answering. Left bare `[ ]`, the item is offered to every later session (W9.d6 was, on
2026-09-27). Then continue with the next `ok` item. Stop only when nothing actionable is left. A genuine "X or
Y?" behaviour question is handled the same way.

Being low on context or budget is not a stop reason in itself: push a checkpoint, record the remaining steps in
the plan's Session Log, and end there. The next session continues from the checkpoint.

## Why each step exists

Every step above repairs something that actually went wrong. The long history is in `AGENTS.md` and
`SUITE_TODO_DONE.md`; the short version:

- **Primary checkout lagging** (2026-07-29): the daemon reads the plan from the primary checkout and installs
  its own scripts from that working tree, so a stale primary re-installs stale daemon scripts.
- **Plan not ticked**: the daemon redid finished work three times (`W15.tu1`, `W15.tu4`, `W16.lan2`), and
  every item blocked on an unticked tag read as blocked.
- **Items filed without a plan mirror** (2026-08-13): 27 open items were invisible to the daemon. The daemon
  and interactive sessions filed most of them, so this rule applies to everyone.
- **Uncommitted work** (2026-07-29, 2026-08-13): a removed worktree held about 2,900 uncommitted lines; later
  `W19.q2` sat as 107 lines of passing work with no commit and collided with the daemon.
- **No gate while the daemon was stopped** (`W40.a1`): no health gate ran on the 58 commits after `862e305`
  (2026-09-24), because only the daemon's loop calls it and Codex sessions never did. Step 9 gives the external loop
  the same cadence on the same state files.
- **External tools**: Codex's own sandbox supplies `rg`, but the daemon's PATH does not include it. A shell
  script you add must work under `/opt/homebrew/bin` and the system tools alone.
