# Gemini Orchestrator Playbook — Archive Suite

Owner-authorized 2026-11-27; **updated 2026-12-02 (Option 3: interactive Gemini orchestrator now + `AM.add-gemini-agy-worker` queued in `Agent Manager`)**. Use this playbook in an interactive Antigravity session (Google AI Ultra plan) so Gemini can actively direct Archive Suite work — including dispatching bounded headless Claude (`claude -p`) and Codex (`codex exec`) workers through `ops/agent/gemini-ctl` — while keeping Agent Manager as the 24/7 overnight and fail-safe engine whenever Gemini stops, runs out of usage, or is cancelled.

## 0. Standing rules (never violate)

1. Read `~/Claude/CLAUDE.md`, `Archive Suite/CLAUDE.md`, and the touched app's `CLAUDE.md` before editing code.
2. **Worktree-first & immediate cleanup:** Never edit, build, or commit in the primary checkout (`/Users/cp1/Claude/Archive Suite`). Create a
   fresh worktree in `/Users/cp1/Claude/.worktrees/archive-suite/suite-wt-gemini-<slug>-<stamp>` from `HEAD`/`origin/main`,
   run `xcodegen generate` there when touching an app, and immediately remove the clean, merged worktree and its local branch right after
   `publish-main` via `ops/agent/gemini-ctl cleanup <worktree>` (never `--force`). `gemini-ctl dispatch` also auto-removes empty
   no-op/failed worktrees, and `gemini-ctl stop` sweeps any remaining clean, merged `suite-wt-gemini-*` worktrees.
3. **Always coordinate through `ops/agent/gemini-ctl` and Agent Manager guardrails:**
   - Start with `ops/agent/gemini-ctl start` to acquire the self-expiring `~/.local/state/archive-autonomous/paused-for-gemini`
     TTL lease (default 30m). Agent Manager lets any in-flight worker finish and starts no new sessions while the lease is active,
     and automatically clears expired leases to resume 24/7 work if Gemini crashes, sleeps, or hits quota.
   - Never write custom files inside `~/.local/state/archive-autonomous/claims/` (read-only check only; `gemini-ctl` enforces this).
   - Run every Xcode build, VM test, or local ML model under `/Users/cp1/Claude/Agent Manager/bin/heavy-lock`.
   - Never pass `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `OPENAI_API_KEY`, `GEMINI_API_KEY`, or `GOOGLE_API_KEY` to workers
     (subscription-only; `gemini-ctl dispatch` strips them automatically).
   - Publish **only** via `/Users/cp1/.local/libexec/agent-workflow publish-main` (with `env -u GIT_EDITOR -u GIT_PAGER -u GIT_SSL_CAINFO`
     until `workflow/publish.py` discards those vars) from a clean linked worktree. Never force-push or bypass hooks.
4. **Terms-of-Service & anti-abuse hygiene:**
   - Run only unmodified official clients (Antigravity Desktop/CLI, `claude -p`, `codex exec`) on the owner's single account.
     Zero OAuth token extraction, zero model proxies, zero third-party wrappers, zero account pooling.
   - Keep Gemini orchestration owner-initiated and bounded (no runaway tight retry loops). On any rate-limit or quota error,
     start the handoff with `ops/agent/gemini-ctl stop`.
5. **Paid items & $7 rule (owner, 2026-12-02):** It is always fine to pull `paid` items; check with the owner before spending >$7 real money. Never touch the real corpus (`~/Desktop/Google Drive/Archival Photos/`).
6. **No production material (owner, 2026-08-01):** No migration paths or backward-compatible parsing; state
   `No migration written: nothing to migrate.` in the commit body (until `1.0.0-beta.1` enters production use).
7. **Same-commit doc sync:** Move shipped entries from `SUITE_TODO.md` to the END of `SUITE_TODO_DONE.md`
   (append-only, `· §<section>`, closing `<!-- /<TAG> -->`), update `verification/SUSPECTS.md` and `KNOWN_ISSUES.md`
   in the same commit.
8. **Mark complete in the live plan (mechanically gated, 2026-12-16):** After `publish-main` succeeds, run:
   `bash "/Users/cp1/Claude/Archive Suite/ops/autonomous/plan-edit.sh" "/Users/cp1/Claude/Archive Suite/.maintenance/AUTONOMOUS_PLAN.md" complete <TAG> <SHA> "<summary>" [--verified "<VM/real-batch proof>" | --partial "<unchecked>" --followup <OPEN_TAG>] [--reconciled "<sub-part accounting>"]`
   (always pass the plan file path as `$1`; `plan-edit.py` refuses `(uses: vm|machine)` and dogfood items without `--verified` or `--partial`+`--followup`, refuses multi-part items without `--reconciled`, and refuses `*-dogfood-build-*` while a combined in-app check is open).
9. **Owner gates & holds:** Never guess on an open owner gate (`*-owner-ok`) or `(needs: owner)` hold. Ask before
   building speculative compatibility layers or queueing multi-item R&D campaigns.
10. **Never leave Archive Suite parked or dirty on closeout (added 2026-12-04):**
    - Every new open item added to `SUITE_TODO.md` (including 2.0-deferred items) MUST be mirrored as a checkbox line in
      `.maintenance/AUTONOMOUS_PLAN.md` in the same session; verify with `bash ops/autonomous/check-handoff.sh --visibility`
      before finishing (an unmirrored item trips `HEALTH GATE: RED — handoff` and causes Agent Manager to park the project
      after 3 failed gate-fix sessions).
    - Verify `git -C "/Users/cp1/Claude/Archive Suite" status -s` is completely clean (zero tracked edits, zero stray
      `*.lock` files) so the health gate never goes inconclusive.
    - After `gemini-ctl stop`, run `python3 "/Users/cp1/Claude/Agent Manager/manager.py" status` and confirm
      `Archive Suite is alive` (not `parked`), check for any disk-space (`< 45 GB`) warnings (prune finished large Colab
      packs like `packs/*-relabel`), and if Archive Suite was parked on an already-fixed gate issue, unpark cleanly via
      `python3 "/Users/cp1/Claude/Agent Manager/manager.py" unpark "Archive Suite" --why "..." --by gemini && python3 "/Users/cp1/Claude/Agent Manager/manager.py" tick`.
11. **Protect long-running jobs & avoid Keychain auth races (added 2026-12-14):**
    - **Detach long local jobs from Antigravity background shells:** Never run multi-hour or overnight local jobs
      (ArchiveProcessor batch sweeps, MLX/eval runs) inside Antigravity-managed background shells (`run_command`),
      because any desktop auth drop or restart cancels all cascades with `kill_background_tasks=true`. Launch them
      detached (`nohup ... </dev/null >run.log 2>&1 &`, `tmux`, or Terminal) and monitor their log/status files instead.
    - **Cap & stagger headless `agy` bursts:** Avoid spawning simultaneous bursts (5+) of cold-started `antigravity-cli`
      (`agy`) processes while Antigravity Desktop is active (concurrent `/usr/bin/security` Keychain reads coincided
      with desktop `language_server` losing auth). Prefer Antigravity subagents while steering; when a benchmark or
      labeling script must call `agy` directly, cap concurrency at 2–3 workers with a ~1–2 s startup stagger, or reuse
      a persistent `--input-format stream-json --output-format stream-json` process per worker.

## 1. Starting, running, and stopping

- **Start (in Antigravity chat or Terminal):**
  - Say *"Start orchestrating Archive Suite"* (uses `.agents/skills/archive-orchestrator/SKILL.md`), or run:
    ```bash
    "/Users/cp1/Claude/Archive Suite/ops/agent/gemini-ctl" start --why "interactive sprint"
    ```
  - For a longer bounded sprint, pair with `/goal` in Antigravity and renew the lease each cycle (`gemini-ctl renew`).
- **Dispatch headless workers first (exhaust Claude/Codex subscriptions before Gemini direct — owner, 2026-12-04):**
  ```bash
  "/Users/cp1/Claude/Archive Suite/ops/agent/gemini-ctl" dispatch <TAG> --agent auto|claude|codex --brief-file <path>
  ```
  - **No weekly ceiling below 100%:** `gemini-ctl` lets Claude and Codex exhaust both their 5-hour and weekly subscription windows all the way to 100% (refusing only when actually exhausted/stopped or unauthenticated).
  - **`--agent auto` (default):** Automatically picks whichever of Claude or Codex is available and resets soonest, so expiring subscription allowance is burned down before it resets.
  - **Agent Manager-aligned permissions & guardrails:** `gemini-ctl dispatch` checks read-only `claims/`, strips API keys (subscription-only), verifies Codex ChatGPT-plan auth, injects Claude's one-year Keychain OAuth token (`agent-manager-claude-token`) when present, passes Agent Manager's `--allowedTools`/`--disallowedTools` (Claude) or `--approve-for-me` + `--add-dir` writable roots + `codex-deny-shims` (Codex) plus `ARCHIVE_UNATTENDED=1` and `ops/autonomous/bin` shims, creates an isolated `suite-wt-gemini-*` worktree off `origin/main`, logs output to `~/.local/state/archive-autonomous/gemini-runs/`, auto-removes empty no-op worktrees, and prints a JSON summary so Gemini can perform **cross-family review** before publishing.
  - **Division of labor:** While Claude or Codex has remaining subscription quota (`gemini-ctl status` shows `Dispatch: Prefer headless ...`), Gemini acts primarily as a lightweight orchestrator — triaging the queue, writing focused worker briefs, dispatching Claude/Codex headlessly, reviewing diffs cross-family, publishing via `publish-main`, ticking the plan, and cleaning up worktrees. Execute implementation work directly in Gemini only when both Claude and Codex are exhausted/stopped, when a task specifically needs Gemini (e.g., cross-family review of Claude/Codex code or Gemini benchmarks), or for tiny coordination/hygiene fixes where spawning a worker is disproportionate overhead. Never hold `paused-for-gemini` while sitting idle or doing long direct Gemini coding if Claude/Codex still have unspent quota — either dispatch them or run `gemini-ctl stop` so Agent Manager burns their quota.
  - **Subagents vs. headless `agy -p` for Gemini work (owner, 2026-12-06):** While an interactive Antigravity orchestrator is actively steering, prefer **Antigravity subagents** (`invoke_subagent`, isolated per worktree for edits) over `gemini-ctl dispatch --agent gemini` (`agy -p`) for Gemini tasks (cross-family code audits, diff reviews, UI/visual checks, targeted fixes). Subagents avoid headless print-mode permission friction, keep context warm for `send_message` follow-ups (reducing weekly quota burn), and notify asynchronously. Always check `gemini-ctl status` before spawning each batch to stay below the **90% Gemini weekly pause floor**. Keep using `gemini-ctl dispatch --agent auto|claude|codex` for Claude and Codex workers, and reserve **headless `agy -p`** for 24/7 unattended Agent Manager runs.
- **Clean up finished worktrees immediately after publishing:**
  ```bash
  "/Users/cp1/Claude/Archive Suite/ops/agent/gemini-ctl" cleanup [worktree-path]
  ```
  Safely removes the specified `suite-wt-gemini-*` worktree (or sweeps all of them when omitted) and deletes its local branch only when the
  working tree is clean and `HEAD` is already merged into `origin/main` (never `--force`; dirty or unmerged worktrees are kept and reported).
- **Stop and hand back to Agent Manager:**
  - Say *"Stop orchestrating"* or run `"/Users/cp1/Claude/Archive Suite/ops/agent/gemini-ctl" stop`.
  - Stop renews the active lease for up to two hours and runs the full health gate under the Mac heavy lock
    in a temporary worktree at the published revision. It uses a copy of the live plan and VM rotation state.
    The primary checkout must be clean and at that revision before and after the check. A failed check
    prints the failing steps and leaves the lease in place.
    Fix those steps and retry. A passing check releases the lease and cleans up finished
    `suite-wt-gemini-*` worktrees. `--skip-health-gate` and `--force` explicitly bypass the check.
  - Stop warns about existing `park.json` and `upkeep-park.json` records. After fixing the cause,
    review those records and unpark the project in Agent Manager.
  - If you simply close the chat, Agent Manager resumes when the `paused-for-gemini` lease expires.
    The default lease is 30 minutes.
- **Default execution engine (updated 2026-12-16):** Leave routine queue execution to **Agent Manager**, which runs Claude, Codex, and up to **3 concurrent Gemini (`agy`) workers** (up to 100% weekly, unsandboxed) plus **up to 5 concurrent Colab GPU lanes** (`T4`/`L4`/`G4`/`A100`/`H100`, one per GPU type) 24/7 with full 3-hour worktrees, automatic resume, and mechanical completion gates. Reserve interactive Antigravity/Gemini sessions for queue coordination, splitting oversized items, walkthroughs, cross-family audits, and sighted UI/UX review with the owner rather than pausing Agent Manager for routine build-and-tick sprints.

## 2. Strict Priority Order (owner, 2026-12-02, Option 4B)

Always pull work top-to-bottom from `ops/agent/queue.sh`:
1. **`TIER RC` (1.0 Release Candidate path — ALWAYS FIRST):**
   - Confirmed 1.0 S1/S2 audit fixes, Processor suspects (`S-068/071/072/073/077`, `W49.proc-s074-notice-live`), and 1.0 `Agent Tools` DMG fixes (`W51.agent-scale-and-cancel`, `W51.agent-dmg-audit-and-version`) using the **lean 2-step verify+fix rule** (batch 2–4 small same-app bugs into one build/test cycle when practical).
   - Pre-RC cross-family delta architecture review (`W49.proc-arch-review`, `4dca78be..HEAD`).
   - `W49.proc-metadata-consolidate-lead` (Claude panel + partial GPT) → `W49.proc-metadata-unified-apply`.
   - Automated GPU/Colab packs can run click-free via `ArchiveProcessor/scripts/segbench/colab/colab_cli_run.py` under Option B (2026-12-02).
   - `W50.rc-android-release` (final Drive smoke once owner signs in), `W50.rc-docs-sync`, `W50.rc-clean-vm-smoke`,
     `W50.rc-reverify` (cross-family sign-off), and `W50.rc-release-kit`.
2. **1.1 queue items (ONLY when every `TIER RC` item is claimed or waiting on an owner action / quota reset):**
   - Never pull 1.1 or 2.0 items ahead of runnable `TIER RC` work.
   - Paid items are always fine to pull (check with the owner only if real-money spend would exceed $7). Never pull `W50.v2-release` items without explicit owner approval.

## 3. Verification bar

- **Lean 2-step bug flow (Decision 3):** Write a failing test on unpatched code first; if not reproduced, clear the
  suspect with a regression test; if reproduced, fix it in the same session and commit both.
- **Cross-family milestones:** Pair two different model families (e.g. Gemini Neon + Codex Astra on Claude code, or
  Gemini Neon + Claude Fable on Codex code) for `W49.proc-arch-review` and `W50.rc-reverify`; every finding must carry
  a failing test or survive a cross-family refute-check.
- **Swift changes (`build`):** Clean Debug build (`-derivedDataPath ./build/DD`), zero new warnings, headless tests
  passing, and `ArchiveProcessor/scripts/lint-release-drivers.sh` green (no new `#if DEBUG` drivers in app target).
- **Python / ops / docs (`light`):** Run relevant `unittest` / proof scripts, `check-tracker-sync.sh`, and
  `context-budget.sh`.
