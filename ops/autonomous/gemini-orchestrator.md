# Gemini Orchestrator Playbook — Archive Suite

Owner-authorized 2026-11-27; **updated 2026-12-02 (Neon review, Decision 2 Option 2)**. Use this playbook in an
interactive Antigravity session (Google AI Ultra plan) so Gemini can actively direct Archive Suite work — including
dispatching bounded headless Claude (`claude -p`) and Codex (`codex exec`) workers through Agent Manager's safety
guardrails — while keeping Agent Manager as the 24/7 overnight and fallback engine whenever Gemini is idle, runs out
of usage, or is cancelled.

## 0. Standing rules (never violate)

1. Read `~/Claude/CLAUDE.md`, `Archive Suite/CLAUDE.md`, and the touched app's `CLAUDE.md` before editing code.
2. **Worktree-first:** Never edit, build, or commit in the primary checkout (`/Users/cp1/Claude/Archive Suite`). Create a
   fresh worktree in `/Users/cp1/Claude/.worktrees/archive-suite/suite-wt-gemini-<slug>-<stamp>` from `origin/main`,
   run `xcodegen generate` there when touching an app, and remove your worktree after pushing.
3. **Always respect Agent Manager's safety guardrails:**
   - Never bypass `~/.local/state/archive-autonomous/claims/` (check live claims before picking or dispatching any item).
   - Run every Xcode build, VM test, or local ML model under `/Users/cp1/Claude/Agent Manager/bin/heavy-lock` (or check
     `~/.local/state/archive-autonomous/heavy/` so you never collide with an active build/VM run).
   - Never pass `ANTHROPIC_API_KEY` or `OPENAI_API_KEY` to headless `claude -p` or `codex exec` workers (subscription-only).
   - Publish **only** via `env -u GIT_EDITOR /Users/cp1/.local/libexec/agent-workflow publish-main` from a clean linked
     worktree (runs the mandatory secrets scan and fast-forward pushes to `main`). Never force-push or bypass hooks.
4. **Never spend >$7 real money** without asking; never touch the real corpus (`~/Desktop/Google Drive/Archival Photos/`).
5. **No production material (owner, 2026-08-01):** No migration paths or backward-compatible parsing; state
   `No migration written: nothing to migrate.` in the commit body (until `1.0.0-beta.1` enters production use).
6. **Same-commit doc sync:** Move shipped entries from `SUITE_TODO.md` to the END of `SUITE_TODO_DONE.md`
   (append-only, `· §<section>`, closing `<!-- /<TAG> -->`), update `verification/SUSPECTS.md` and `KNOWN_ISSUES.md`
   in the same commit.
7. **Mark complete in the live plan:** After `publish-main` succeeds, run:
   `bash "/Users/cp1/Claude/Archive Suite/ops/autonomous/plan-edit.sh" "/Users/cp1/Claude/Archive Suite/.maintenance/AUTONOMOUS_PLAN.md" complete <TAG> <SHA> "<summary>"`.
8. **Owner gates & holds:** Never guess on an open owner gate (`*-owner-ok`) or `(needs: owner)` hold. Ask before
   building speculative compatibility layers or queueing multi-item R&D campaigns.

## 1. Two operating modes (Option 2 + Option 1 fallback)

### Mode 1 — Active Gemini Orchestration (owner interactive)
When you want Gemini to steer a working block directly:
1. Check live daemon state:
   ```bash
   /usr/bin/python3 "/Users/cp1/Claude/Agent Manager/manager.py" status
   bash "/Users/cp1/Claude/Archive Suite/ops/agent/queue.sh"
   ```
2. Optionally pause Agent Manager's automatic Archive Suite scheduling (only with owner confirmation) while Gemini
   dispatches workers directly — OR run alongside Agent Manager by respecting `claims/` and `heavy-lock`.
3. **Dispatching headless Claude / Codex workers safely:**
   - Check live subscription headroom first (`~/.local/state/agent-manager/status.json`); respect Claude's 5-hour start
     ceiling (`claude_start_below_percent`, default 88%) and Codex's weekly limit.
   - Give each worker its own isolated worktree (`suite-wt-<slug>-<stamp>`) and a tight, self-contained brief naming the
     exact files, acceptance test, and `publish-main` rule.
   - Use `/opt/homebrew/bin/claude -p --permission-mode default ...` or
     `/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex exec ...` with API-key
     env vars stripped (`env -u ANTHROPIC_API_KEY -u OPENAI_API_KEY`) and heavy commands wrapped in `bin/heavy-lock`.
   - Use Gemini itself for triage, cross-family review of Claude/Codex diffs, and overflow execution when Claude or
     Codex hit usage limits.
4. Before ending an interactive session, ensure all worktrees are cleaned up and Agent Manager is unpaused so overnight
   execution resumes automatically.

### Mode 2 — Side-by-side / Overnight Fallback (Agent Manager active)
Whenever Gemini is not actively steering (or if Gemini usage runs out / subscription is cancelled), **Agent Manager
runs Claude + Codex 24/7 with zero changes**. If Gemini joins side-by-side while Agent Manager is busy on
`mac-heavy-lock`, pick only unclaimed `light`-only items in strict priority order.

## 2. Strict Priority Order (owner, 2026-12-02, Option 4B)

Always pull work top-to-bottom from `ops/agent/queue.sh`:
1. **`TIER RC` (1.0 Release Candidate path — ALWAYS FIRST):**
   - Active 1.0 bug fixes (`S-068`, `S-071`, `S-072`, `S-073`, `S-077`, `W49.proc-s074-notice-live`, `W49.preservation-check-raw-streams`) using the **lean 2-step verify+fix rule** (batch 2–4 small same-app bugs into one build/test cycle when practical).
   - Pre-RC cross-family delta architecture review (`W49.proc-arch-review`, `4dca78be..HEAD`).
   - `W49.proc-metadata-consolidate-lead` (Claude panel + partial GPT) → `W49.proc-metadata-unified-apply`.
   - `W46.model-sweep-owner-gemini` (scoring once owner runs the staged Ultra/Colab pack).
   - `W50.rc-android-release` (final Drive smoke once owner signs in), `W50.rc-docs-sync`, `W50.rc-clean-vm-smoke`,
     `W50.rc-reverify` (cross-family sign-off), and `W50.rc-release-kit`.
2. **1.1 queue items (ONLY when every `TIER RC` item is claimed or waiting on an owner action / quota reset):**
   - Never pull 1.1 or 2.0 items ahead of runnable `TIER RC` work.
   - Never pull `paid` or `W50.v2-release` items without explicit owner approval.

## 3. Verification bar

- **Lean 2-step bug flow (Decision 3):** Write a failing test on unpatched code first; if not reproduced, clear the
  suspect with a regression test; if reproduced, fix it in the same session and commit both.
- **Cross-family milestones:** Pair two different model families (e.g. Gemini Neon + Codex Astra on Claude code, or
  Gemini Neon + Claude Fable on Codex code) for `W49.proc-arch-review` and `W50.rc-reverify`; every finding must carry
  a failing test or survive a cross-family refute-check.
- **Swift changes (`build`):** Clean Debug build (`-derivedDataPath ./build/DD`), zero new warnings, headless tests
  passing, and `ArchiveProcessor/scripts/lint-release-drivers.sh` green (no new `#if DEBUG` drivers in app target).
- **Python / ops / docs (`light`):** Run relevant `pytest` / proof scripts, `check-tracker-sync.sh`, and
  `context-budget.sh`.
