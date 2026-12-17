---
name: archive-orchestrator
description: Start, run, check, or stop interactive Gemini orchestration of Archive Suite via ops/agent/gemini-ctl, safely coordinating with Agent Manager's self-expiring paused-for-gemini lease and dispatching bounded headless Claude/Codex workers with cross-family review. Use when the user says "start orchestrating Archive Suite", "stop orchestrating", "orchestrator status", or asks Gemini to direct a sprint through TIER RC.
---

# Archive Suite Interactive Gemini Orchestrator

Use this skill whenever the user asks to **start**, **stop**, or **check** Gemini orchestration of Archive Suite (`/Users/cp1/Claude/Archive Suite`).

Always follow [gemini-orchestrator.md](/Users/cp1/Claude/Archive%20Suite/ops/autonomous/gemini-orchestrator.md), `~/Claude/CLAUDE.md`, and `Archive Suite/CLAUDE.md`.

## Quick Commands (`ops/agent/gemini-ctl`)

All control and safe worker dispatch goes through the single script `/Users/cp1/Claude/Archive Suite/ops/agent/gemini-ctl`:

- **Start orchestrating:**
  ```bash
  "/Users/cp1/Claude/Archive Suite/ops/agent/gemini-ctl" start --why "interactive sprint"
  ```
  Acquires/renews the self-expiring `~/.local/state/archive-autonomous/paused-for-gemini` lease (default 30m TTL). Agent Manager finishes any in-flight session cleanly and starts no new Archive Suite sessions while the lease is live. If this chat stops, crashes, sleeps, or hits quota, the lease expires automatically and Agent Manager resumes 24/7 work.

- **Check status:**
  ```bash
  "/Users/cp1/Claude/Archive Suite/ops/agent/gemini-ctl" status
  ```
  Shows who is steering (`gemini` vs `agent-manager`), lease time remaining, live claims, Claude/Codex exhaustion status, the preferred headless dispatch target (`Dispatch:`), and top runnable queue items.

- **Renew lease during a multi-step sprint:**
  ```bash
  "/Users/cp1/Claude/Archive Suite/ops/agent/gemini-ctl" renew --ttl 1800
  ```

- **Dispatch a headless Claude or Codex worker safely (PREFERRED FIRST):**
  ```bash
  "/Users/cp1/Claude/Archive Suite/ops/agent/gemini-ctl" dispatch <TAG> --agent auto|claude|codex --brief-file <path>
  ```
  Automatically checks read-only `claims/`, prefers whichever Claude/Codex subscription resets soonest (`--agent auto`, default), imposes **no weekly ceiling below 100%** (exhausts Claude and Codex subscriptions first; refuses only when actually exhausted/stopped or unauthenticated), strips all API keys (subscription-only), injects Claude's Keychain one-year OAuth token when present, passes Agent Manager's full headless permissions (`--allowedTools`/`--disallowedTools` + `--add-dir` for Claude; `--approve-for-me` + `--add-dir` + `codex-deny-shims` for Codex; `ARCHIVE_UNATTENDED=1` + `ops/autonomous/bin` shims for both), creates an isolated linked worktree off `origin/main` under `~/Claude/.worktrees/archive-suite/suite-wt-gemini-*`, logs output to `~/.local/state/archive-autonomous/gemini-runs/`, auto-removes empty no-op worktrees, and returns a JSON summary for Gemini to review.

- **Clean up a finished worktree immediately after publishing:**
  ```bash
  "/Users/cp1/Claude/Archive Suite/ops/agent/gemini-ctl" cleanup [worktree-path]
  ```
  Safely removes the specified `suite-wt-gemini-*` worktree (or sweeps all of them when omitted) and deletes its local branch only when clean and already merged into `origin/main` (never `--force`; dirty or unmerged worktrees are kept and reported).

- **Stop orchestrating (hand back immediately to Agent Manager):**
  ```bash
  "/Users/cp1/Claude/Archive Suite/ops/agent/gemini-ctl" stop
  ```
  Runs the full `ops/autonomous/health-gate.sh` check first (unless `--skip-health-gate` is explicitly passed), refusing to hand off a RED health gate to Agent Manager. Once GREEN, removes `paused-for-gemini`, automatically cleans up any remaining clean/merged `suite-wt-gemini-*` worktrees and their local branches, warns if `park.json` / `upkeep-park.json` is present, and reports any dirty or unmerged worktrees that were kept.

## Orchestration Loop (Strict Rules)

1. **Always start with `gemini-ctl start`** and inspect the top `TIER RC` queue items and live quota headroom. Never pull 1.1/2.0 items ahead of runnable `TIER RC` work (Option 4B).
2. **Never collide with active claims:** If an item is listed under `Live claims`, leave it alone until Agent Manager's in-flight worker finishes.
3. **Exhaust Claude and Codex subscriptions FIRST (owner, 2026-12-04):**
   - Whenever `gemini-ctl status` shows Claude or Codex available (below 100% / not stopped), **default to dispatching headless workers via `gemini-ctl dispatch <TAG> --agent auto` (or explicit `--agent claude|codex` for `(agent: codex)` / cross-family pairing)** so those subscriptions are exhausted first.
   - Keep Gemini lightweight while Claude/Codex have quota: use Gemini for queue triage, writing tight worker briefs, cross-family diff review, publishing, and small docs/queue hygiene fixes.
   - Execute substantial implementation work directly in Gemini only when **both** Claude and Codex are exhausted/stopped (or waiting on reset), or when the task specifically requires Gemini (e.g., cross-family review of Claude/Codex code, Gemini benchmarks).
   - **Prefer Antigravity subagents over headless `agy -p` for Gemini work while orchestrating (owner, 2026-12-06):** When this interactive orchestrator is actively steering, run Gemini tasks (Pillar A Pass 2 audits, cross-family diff reviews, UI/visual checks, targeted fixes) via **`invoke_subagent`** (isolated in its own worktree for any edits) rather than `gemini-ctl dispatch --agent gemini` (`agy -p`). Subagents avoid headless print-mode permission snags, keep context warm for `send_message` follow-ups (lower weekly quota burn), and notify asynchronously. Check `gemini-ctl status` before spawning each batch so Gemini stays below the **90% weekly pause floor**. Continue dispatching **Claude and Codex** workers via `gemini-ctl dispatch --agent auto|claude|codex`, and reserve **headless `agy -p`** for 24/7 unattended Agent Manager runs (which automatically enforce `gemini_weekly_stop_below_percent: 90` and `gemini_start_below_percent: 88`).
   - **Model selection by task fit (owner, 2026-12-05):** Prefer **Gemini** for visual/aesthetic UX and "calming" / progressive-disclosure items (`W52.ux-*-calm`, visual polish, layout/hierarchy tuning) where multimodal design judgment and visual iteration matter most; prefer **Codex/Claude** for backend plumbing, migrations, contract verifications, and spec-driven feature work. Whenever a non-Gemini worker touches UI/calming work, Gemini must inspect **both** the code diff and the rendered screenshots/results before publishing.
   - Never hold `paused-for-gemini` idle or do long direct Gemini coding while Claude/Codex have unused quota — either dispatch them or run `gemini-ctl stop` so Agent Manager uses their capacity.
   - Batch 2–3 small same-app bugs into one build/test cycle when practical.
4. **Maximize safe concurrency across disjoint lanes & Colab (owner, 2026-12-05):**
   - Do **not** serialize unrelated items one-by-one. Run the full number of items we can safely execute simultaneously: typically **2–3 concurrent workers on disjoint lanes** (`processor`, `reader`, `notes`, `segbench`/`docs`) in separate worktrees (they edit/write tests in parallel and only serialize briefly on `heavy-lock` for `xcodebuild test`), **plus 1–2 concurrent Colab GPU sessions** whenever Colab has surplus compute-unit budget.
   - Prefer **Colab GPUs** over this Mac for clock-time-intensive ML inference/evaluation/training runs when Colab budget allows, keeping Mac `heavy-lock` free for Xcode builds, UI tests, and Tart VMs.
   - **Detach long-running local jobs from Antigravity background shells (lesson from 2026-12-14):** Never run multi-hour or overnight local jobs (ArchiveProcessor batch sweeps, MLX/eval runs) inside an Antigravity-managed background shell (`run_command`), because any desktop auth drop or restart cancels all cascades with `kill_background_tasks=true`. Launch them detached (`nohup ... </dev/null >run.log 2>&1 &`, `tmux`, or Terminal) and monitor their log/status files instead.
   - **Throttle/stagger headless `agy` bursts (lesson from 2026-12-14):** Avoid spawning simultaneous bursts (5+) of cold-started `antigravity-cli` (`agy`) processes while the desktop app is active (concurrent `/usr/bin/security` Keychain reads coincided with desktop `language_server` losing auth). When a benchmark/labeling script must call `agy` directly instead of subagents, cap concurrency at 2–3 workers with a ~1–2 s startup stagger, or reuse a persistent `--input-format stream-json --output-format stream-json` process per worker.
   - Stagger `publish-main` sequentially as workers finish so rebases stay clean.
5. **Cross-family review & mechanically gated tracker sync before/after publishing:** Inspect every worker's diff and test results in its worktree. Only publish clean, verified commits via `publish-main` from a linked worktree, then **immediately** tick the item with `ops/autonomous/plan-edit.sh .maintenance/AUTONOMOUS_PLAN.md complete <TAG> <SHA> "<summary>" [--verified "<VM/real-batch proof>" | --partial "<unchecked>" --followup <OPEN_TAG>] [--reconciled "<sub-part accounting>"]` (`plan-edit.py` mechanically blocks closing `(uses: vm|machine)`/dogfood items without proof or tracked follow-up, blocks multi-part items without `--reconciled`, and blocks `*-dogfood-build-*` while a combined in-app check is open), run `bash ops/autonomous/check-tracker-sync.sh`, and run `gemini-ctl cleanup <worktree>` so finished worktrees and tracker drift never accumulate.
   - **Default execution split (updated 2026-12-16):** Prefer leaving routine queue execution to **Agent Manager** (which runs Claude, Codex, and up to 3 concurrent Gemini workers at 100% weekly + 5 concurrent Colab GPU lanes 24/7) and reserve interactive Gemini orchestration for queue coordination, walkthroughs, audits, and sighted UI/UX review.
5. **Respect ToS and rate limits strictly:**
   - Use only unmodified official Antigravity / `claude -p` / `codex exec` binaries on the owner's single account.
   - Never run a tight retry loop on rate-limit or quota errors — if Gemini or both workers hit limits, run `gemini-ctl stop` immediately and report status cleanly to the user.
6. **Always run the Closeout Hygiene Check before `gemini-ctl stop`** so Archive Suite is never left parked or dirty when handing back to Agent Manager:
   - **Verify `HEALTH GATE: GREEN` before handing off (lesson from 2026-12-08):** Never hand off to Agent Manager without running `ops/autonomous/mac-heavy-lock.py --label handoff-gate run -- bash ops/autonomous/health-gate.sh` (which `gemini-ctl stop` now enforces by default). On 2026-12-08, an interactive sprint handed off with 3 red checks (`processor-release-drivers-lint`, `drive-store`, and `processor-launch`), causing Agent Manager to burn 3 `gate-fix` tries and park itself immediately. Fix every red check on `origin/main` first; never bypass with `--skip-health-gate` unless the user explicitly approves.
   - **Mirror every new `SUITE_TODO.md` item in `.maintenance/AUTONOMOUS_PLAN.md`** in the same session (using `ops/autonomous/plan-edit.sh .maintenance/AUTONOMOUS_PLAN.md add ...`) and run `bash "/Users/cp1/Claude/Archive Suite/ops/autonomous/check-handoff.sh" --visibility` — an unmirrored `SUITE_TODO.md` item trips `HEALTH GATE: RED — handoff` and causes Agent Manager to park the project after 3 failed gate-fix tries.
   - **Keep the primary checkout spotless:** Run `git -C "/Users/cp1/Claude/Archive Suite" status -s` and ensure zero tracked edits or stray lockfiles (`tick.lock`, `complete.lock`, etc. — note `plan-edit.sh` takes the plan path as `$1`, e.g. `plan-edit.sh .maintenance/AUTONOMOUS_PLAN.md complete ...`, never `plan-edit.sh complete ...`).
   - **Check Agent Manager status & unpark if needed:** Run `python3 "/Users/cp1/Claude/Agent Manager/manager.py" status` after `gemini-ctl stop`. Confirm `Archive Suite is alive` (not `parked`), check for any `"Needs you"` or disk-space (`< 45 GB`) warnings, clean up finished large Colab packs (`packs/*-relabel`, etc.), and if Archive Suite is parked on an already-fixed gate issue, unpark it cleanly with `python3 "/Users/cp1/Claude/Agent Manager/manager.py" unpark "Archive Suite" --why "..." --by gemini && python3 "/Users/cp1/Claude/Agent Manager/manager.py" tick`.
   - **Always end with `gemini-ctl stop`** when the sprint or user request finishes so Agent Manager resumes 24/7 work without waiting for the 30m lease TTL.
