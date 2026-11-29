#!/usr/bin/env bash
# Autonomous autonomous self-resume daemon (L1) — REUSABLE TEMPLATE.
# Current instance: Archive Suite. To reuse for another repo, copy this file, edit the PROJECT CONFIG
# block below (or set the AUTONOMOUS_* env vars), and write that repo's L0 plan + L2 resume prompt.
#
# Fires a FRESH headless `claude -p` every cycle to advance a durable plan, one bounded item per session.
# Resilient to usage cutoffs: an exhausted window just fails fast and the next cycle retries when the cap
# resets (~5h). The durable plan (L0) is the real resilience — any fresh session recovers state from it.
#
# HARD SAFETY (see memory: autonomous-plan-cron-resume, no-force-override-destructive-git):
#   * --permission-mode default (NEVER bypassPermissions / --dangerously-skip-permissions)
#   * scoped --allowedTools + a destructive --disallowedTools denylist (deny wins over allow)
#   * per-session --max-budget-usd + wall-clock timeout so no single resume runs away or blows a window
#   * script + CLAUDE live OUTSIDE ~/Desktop (TCC-protected) — a prior launchd attempt died with
#     "Operation not permitted" exec'ing a script under Desktop.
#
# Runs as a detached loop (primary; start with: ( nohup … >log 2>&1 & )  — macOS has no setsid) OR under
# launchd with KeepAlive. The detached, session-scoped run is the NORMAL, accepted setup: it uses the
# launching session's TCC/screen grant, and if that session closes the daemon just stops — restart it next
# session (durable plan ⇒ no loss). Reboot-durability (launchd) is OPTIONAL, not needed for normal use.
# Self-terminates when the plan's "RUN STATUS:" line reads COMPLETE (a plain greppable line — no markdown).
set -uo pipefail

# ===== PROJECT CONFIG — to reuse elsewhere, edit these 5 (or set the matching AUTONOMOUS_* env vars) =====
LABEL="${AUTONOMOUS_LABEL:-archivesuite}"                            # unique slug: names the state dir + launchd job
# The checkout to work in (worktrees branch off it). This script is INSTALLED to ~/.local/bin, outside any
# checkout, so it cannot derive the path from its own location — `daemon.sh` passes it in, via the plist's
# EnvironmentVariables under launchd and via the exported var on the nohup lane. There is deliberately no
# hardcoded fallback: guessing wrong means the daemon works in a directory that does not exist and every
# cycle fails obscurely, which is worse than refusing to start.
# W32.source-guard — a refusal must not kill an interactive shell that merely SOURCED this file. The header
# below (§SOURCE GUARD) explicitly blesses `. archive-suite-autonomous.sh` to inspect $DENY/$ALLOW, and the
# normal state for someone doing that is AUTONOMOUS_REPO unset — under which the bare `exit 2` here used to
# terminate their shell. Executed: refuse and exit 2, unchanged. Sourced: say so and keep loading the config,
# which is the whole point; the run loop still cannot start, because it lives below the source guard.
_SOURCED=0; [ "${BASH_SOURCE[0]}" != "${0}" ] && _SOURCED=1
_refuse() {   # callers print their own reason first; exits 2 when executed, returns 0 when sourced
  [ "$_SOURCED" = 1 ] || exit 2
  echo "  (sourced, not executed — config still loaded for inspection; the daemon will NOT start.)" >&2
  return 0
}
REPO="${AUTONOMOUS_REPO:-}"
if [ -z "$REPO" ]; then
  echo "archive-suite-autonomous: AUTONOMOUS_REPO is unset. Start via ops/autonomous/daemon.sh, which sets" >&2
  echo "it from its own checkout, or export it yourself: AUTONOMOUS_REPO=/path/to/Archive\\ Suite $0" >&2
  _refuse
fi
if [ -n "$REPO" ] && [ ! -d "$REPO/.git" ] && [ ! -f "$REPO/.git" ]; then
  echo "archive-suite-autonomous: AUTONOMOUS_REPO='$REPO' is not a git checkout — refusing to start." >&2
  _refuse
fi
# W32.preflight-gap — the CLI and the rendered prompt are checked HERE, not only in daemon.sh. The plist's
# ProgramArguments is this script, so every launchd KeepAlive relaunch (and every login auto-start) skips
# daemon.sh's prerequisites entirely. Both of these fail SILENTLY at the launch site: a missing CLI exits 127
# in milliseconds and a missing prompt yields `claude -p ""` — and either then matches the fast-fail verdict
# below and is logged as "likely USAGE-LIMIT" every cycle for up to IDLE_STOP (72 h) before parking with a
# second wrong message. Refusing to start is right: launchd's ThrottleInterval=60 bounds the retry and
# launchd.err.log makes the reason visible. (These two checks are deliberately placed AFTER $REPO's, matching
# its refuse-to-start pattern; $CLAUDE/$PROMPT are resolved just below, so the checks live after that block.)
PLAN="${AUTONOMOUS_PLAN:-$REPO/.maintenance/AUTONOMOUS_PLAN.md}"     # L0 durable plan (keep it gitignored)
# W32.label-state — $LABEL names this too, as its comment above always claimed. It used to be hardcoded to
# `archive-autonomous`, so reusing the template per its own stated contract (just set AUTONOMOUS_LABEL) gave
# two daemons correctly-distinct launchd jobs that SHARED one engine.lock, daemon.log and resume-prompt.txt —
# each seeing the other's heartbeat as "engine busy", and a lock takeover feeding the WRONG project's prompt
# to `claude -p`. `daemon.sh` derives the same path the same way.
# This instance keeps its old directory: the plain `${LABEL}-autonomous` gave `archivesuite-autonomous`, not the
# `archive-autonomous` that the plist, status-digest.sh, run-state-lib.sh, the resume prompt and the owner's
# env/ocr-key.env files all use, although this comment said the two were identical (found 2026-09-28, before
# the daemon had started under the W32 code).
STATE_SLUG="$LABEL"; [ "$LABEL" = archivesuite ] && STATE_SLUG=archive
STATE="${AUTONOMOUS_STATE:-$HOME/.local/state/${STATE_SLUG}-autonomous}"  # runtime state (logs, lock, resume prompt)
CLAUDE="${AUTONOMOUS_CLAUDE:-$HOME/.local/bin/claude}"             # claude CLI — MUST be outside ~/Desktop (launchd/TCC)
# AGENT — which CLI runs the sessions: `claude` (the default) or `codex` (owner, 2026-10-04: "takes a command line
# flag from me to choose"). The flag is `daemon.sh start --agent codex`; daemon.sh writes the choice to
# $STATE/agent, which is what a launchd KeepAlive relaunch reads, since the plist runs this script directly and
# passes no arguments. AUTONOMOUS_AGENT overrides the file (the test harnesses use it).
AGENT="${AUTONOMOUS_AGENT:-}"
[ -z "$AGENT" ] && [ -r "$STATE/agent" ] && AGENT="$(tr -d '[:space:]' < "$STATE/agent")"
AGENT="${AGENT:-claude}"
# Resolved once; never inherited. An AUTONOMOUS_AGENT left in the environment would reach every session and the
# health gate, whose harnesses read it as an override (2026-10-04 review: it turned the gate RED).
unset AUTONOMOUS_AGENT
WORKER_CHILD="${AUTONOMOUS_WORKER_CHILD:-0}"
UPKEEP_ONLY="${AUTONOMOUS_UPKEEP_ONLY:-0}"
MAX_WORKERS="${AUTONOMOUS_MAX_WORKERS:-}"
[ -n "$MAX_WORKERS" ] || { [ ! -r "$STATE/max-workers" ] || MAX_WORKERS="$(tr -d '[:space:]' < "$STATE/max-workers")"; }
MAX_WORKERS="${MAX_WORKERS:-1}"
unset AUTONOMOUS_WORKER_CHILD AUTONOMOUS_UPKEEP_ONLY AUTONOMOUS_MAX_WORKERS AUTONOMOUS_START_STAGGER
# The codex CLI. The ChatGPT app ships it inside its bundle (no `codex` on PATH on this Mac, 2026-10-04); a
# ~/.local/bin/codex symlink wins if one exists. /Applications is not TCC-protected, so launchd can exec it.
CODEX_APP_CLI="/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
if [ -n "${AUTONOMOUS_CODEX:-}" ]; then CODEX="$AUTONOMOUS_CODEX"
elif [ -x "$HOME/.local/bin/codex" ]; then CODEX="$HOME/.local/bin/codex"
else CODEX="$CODEX_APP_CLI"; fi
CODEX_SESSIONS="${CODEX_HOME:-$HOME/.codex}/sessions"   # codex writes one rollout-*-<thread>.jsonl per session here
# Codex's own model and effort, set apart from Claude's (owner, 2026-10-05: "The default effort level should be
# different between Codex and Claude. Set the default to 6.1 Sol at High effort level for the daemon with Codex.").
# Pinned here rather than read from ~/.codex/config.toml, so a change the owner makes for their own Codex use does
# not change the daemon. `gpt-6.1-sol` is the slug in ~/.codex/models_cache.json; it supports low…max (and ultra).
CODEX_MODEL="${AUTONOMOUS_CODEX_MODEL:-gpt-6.1-sol}"
CODEX_EFFORT="${AUTONOMOUS_CODEX_EFFORT:-high}"
# =======================================================================================================
# Helper availability keeps this reusable template's old serial fixtures working.
# The Archive Suite launcher requires the helper before installing a new daemon.
CLAIMS_CMD="${AUTONOMOUS_CLAIMS_CMD:-$REPO/ops/autonomous/worker-state.py}"
HEAVY_CMD="${AUTONOMOUS_HEAVY_CMD:-$REPO/ops/autonomous/heavy-run.py}"
HEAVY_STATE="${AUTONOMOUS_HEAVY_STATE:-$STATE/heavy}"
export AUTONOMOUS_HEAVY_STATE="$HEAVY_STATE"
export AUTONOMOUS_HEAVY_ENABLED=1   # older worktrees still expect this flag
WORKER_ID="${AUTONOMOUS_WORKER_ID:-worker-1}"
unset AUTONOMOUS_WORKER_ID
WORKER_STATE="$STATE"
if [ -f "$CLAIMS_CMD" ]; then
  [[ "$WORKER_ID" =~ ^worker-[0-9]+$ ]] || { echo "invalid worker id: $WORKER_ID" >&2; _refuse; }
  WORKER_STATE="$STATE/$WORKER_ID"
fi
CLAIM_TAG=""; CLAIM_TOKEN=""; SESSION_REAPED=0; CLAIM_INSPECTION=0
LOCK="$WORKER_STATE/engine.lock"; LOG="$STATE/daemon.log"; PROMPT="$STATE/resume-prompt.txt"
CODEX_PREAMBLE="$STATE/codex-preamble.txt"   # rendered by daemon.sh; prepended to the prompt for codex sessions
# …and the two W32.preflight-gap checks the block above explains. `-s` not `-f` for the prompt: an empty
# rendered prompt is as useless as a missing one and produces the same silent `claude -p ""`.
case "$AGENT" in
  claude|both)
    [ -x "$CLAUDE" ] || {
      echo "archive-suite-autonomous: claude CLI not executable at '$CLAUDE' — refusing to start." >&2
      echo "  (it MUST live outside ~/Desktop for launchd/TCC). Start via ops/autonomous/daemon.sh." >&2
      _refuse; } ;;
  codex)
    [ -x "$CODEX" ] || {
      echo "archive-suite-autonomous: codex CLI not executable at '$CODEX' — refusing to start." >&2
      echo "  (it ships inside the ChatGPT app; AUTONOMOUS_CODEX or ~/.local/bin/codex overrides the path)." >&2
      _refuse; }
    [ -s "$CODEX_PREAMBLE" ] || {
      echo "archive-suite-autonomous: codex preamble missing or empty at '$CODEX_PREAMBLE' — refusing to start." >&2
      echo "  ops/autonomous/daemon.sh renders it from ops/autonomous/codex-preamble.txt; run that rather than this." >&2
      _refuse; } ;;
  *)
    echo "archive-suite-autonomous: unknown agent '$AGENT' (from AUTONOMOUS_AGENT or $STATE/agent) — use claude or codex." >&2
    _refuse ;;
esac
if [ "$AGENT" = both ]; then
  [ -x "$CODEX" ] && [ -s "$CODEX_PREAMBLE" ] || { echo "both lanes require Codex CLI and preamble" >&2; _refuse; }
fi
[ -s "$PROMPT" ] || {
  echo "archive-suite-autonomous: L2 resume prompt missing or empty at '$PROMPT' — refusing to start." >&2
  echo "  ops/autonomous/daemon.sh renders it from the committed template; run that rather than this." >&2
  _refuse; }
# The plan compactor, used in TWO places: the between-cycles housekeeping call, and health_gate()'s
# self-repair of a document-only RED. One definition so those can never drift onto different binaries.
COMPACTOR="${AUTONOMOUS_COMPACTOR:-$HOME/.local/bin/compact-plan.sh}"
JOB="com.${LABEL}.autonomous"    # launchd label (matches the .plist)

INTERVAL="${AUTONOMOUS_INTERVAL:-90}"     # idle gap between cycles (90 s — near back-to-back; sessions run
                                          # ~10 min+, so this is the effective cadence. Was 1200/20min → 120s
                                          # (2026-07-11) → 90s (2026-07-12), tightened for faster throughput.
                                          # Override with AUTONOMOUS_INTERVAL.
STALE="${AUTONOMOUS_STALE:-1500}"         # a lock older than this (25 min) is stale -> take over
MAXRUN="${AUTONOMOUS_MAXRUN:-10800}"      # OUTER wall-clock backstop (3 h). The health watchdog (Layers 1+2,
                                          # below) is the PRIMARY killer now; this only fires if that fails or
                                          # a session is productive-but-endless. Was 4500/75min — raised
                                          # 2026-07-12 so healthy long sessions (Notes waves ran 30–78 min)
                                          # stop getting guillotined by the clock alone.
BUDGET="${AUTONOMOUS_BUDGET:-60}"         # --max-budget-usd per resume session. Doubled 30 -> 60 on 2026-09-28,
                                          # with the same change in vision-ocr (owner): sessions now use more
                                          # subagents (resume prompt, SUBAGENTS), which spend from the same cap.
WINDOW_WAIT_AT="${AUTONOMOUS_WINDOW_WAIT_AT:-95}" # usage window (owner, 2026-09-28, from vision-ocr): sessions
                                          # work up to 100%, so launch whenever the five-hour window is under
                                          # this; at or over it, or after a session the window cut off, wait
                                          # for the reset instead of probing it with sessions that fail in 3 s.
WINDOW_CUT_AT="${AUTONOMOUS_WINDOW_CUT_AT:-90}"   # a session that exits nonzero with its own log's last reading
                                          # at or over this (a rejection reads 100) was cut off by the window:
                                          # it does not add to the no-completion streak.
WINDOW_POLL="${AUTONOMOUS_WINDOW_POLL:-30}"       # seconds between clock checks while waiting for a reset
                                          # (30, like backoff_sleep: a TERM is handled when the sleep returns)
WINDOW_SLACK="${AUTONOMOUS_WINDOW_SLACK:-120}"    # seconds past resetsAt before the next launch
WINDOW_LAST="$STATE/usage-window.last"    # "<pct> <resetsAt> [cut]" from the latest session that reported one
KILLED="$WORKER_STATE/session-killed"            # a watchdog touches this when it kills the session: not a window cut
USAGE_LOG="$STATE/usage-window.tsv"       # one row per session and per reset wait: how much of each five-hour
                                          # window the run spent, so unused headroom shows. usage-window.last
                                          # keeps only the latest reading, and session logs are overwritten.
if [ "$WORKER_CHILD" = 1 ]; then
  WINDOW_LAST="$WORKER_STATE/usage-window.last"
  USAGE_LOG="$WORKER_STATE/usage-window.tsv"
fi
EFFORT="${AUTONOMOUS_EFFORT:-medium}"     # reasoning effort for every resume session (low|medium|high|xhigh|max).
                                          # medium since 2026-09-24 (owner decision), replacing xhigh
                                          # (2026-07-31), which had replaced max. Raise it for one hard run
                                          # with AUTONOMOUS_EFFORT=high|xhigh; subagent effort is still the
                                          # session's per-task choice (resume prompt, Efficiency block).
                                          # Since W35.session-policy this is the FALLBACK: the Agent Manager
                                          # chooses each Claude session's effort per item (session_policy).
                                          # Subagent effort stays the session's per-task choice.
# The Claude session's model follows EFFORT (owner, 2026-10-07: the account moved to Claude for Education
# Premium, which carries Fable, and the ruling was "Fable for hard items only"). Opus with sonnet as the
# overload fallback is the default; a session at max effort runs $AUTONOMOUS_MAX_MODEL with opus as the
# fallback. This daemon never raises a Claude session to max on its own — no attempt count or gate-fix try
# changes EFFORT — so max, and with it Fable, happens only when the operator sets AUTONOMOUS_EFFORT=max.
# Codex lanes are unaffected (CODEX_MODEL above).
# W35.session-policy (Agent Manager stage 7, 2026-10-08): this rule, MAXRUN, BUDGET and HB_STALL are now the
# FALLBACK, not the normal path. Each Claude session asks the manager for its model, effort, wall and quiet limits
# and dollar cap once the item is reserved (session_policy, below); these fixed values are used only when that
# answer is omitted, absent, unparseable or timed out, and then give exactly the launch line they always did.
MAX_MODEL="${AUTONOMOUS_MAX_MODEL:-fable}"
if [ "$EFFORT" = max ]; then SESSION_MODEL="$MAX_MODEL"; SESSION_FALLBACK=opus
else SESSION_MODEL=opus; SESSION_FALLBACK=sonnet; fi
# claude refuses a fallback equal to the main model, so an override to opus at max falls back to sonnet.
[ "$SESSION_FALLBACK" = "$SESSION_MODEL" ] && SESSION_FALLBACK=sonnet
# What the operator exported still wins over the manager's answer, setting by setting (the log says so).
OP_EFFORT="${AUTONOMOUS_EFFORT:+1}"; OP_MAXRUN="${AUTONOMOUS_MAXRUN:+1}"; OP_BUDGET="${AUTONOMOUS_BUDGET:+1}"
OP_HB_STALL="${AUTONOMOUS_HB_STALL:+1}"

# Idle backoff — the loop's answer to "nothing is happening". $INTERVAL is the cadence while the run is
# PRODUCTIVE; a cycle that advances nothing doubles the gap up to $MAXBACKOFF, and $IDLE_STOP of unbroken
# no-progress parks the run + stops the daemon. Any progress resets to $INTERVAL instantly. Rationale + the
# two waste modes this closes: ops/autonomous/README.md "Idle backoff" (added 2026-07-16).
MAXBACKOFF="${AUTONOMOUS_MAXBACKOFF:-1800}"  # ceiling on the idle gap (30 min)
IDLE_STOP="${AUTONOMOUS_IDLE_STOP:-259200}"  # 72 h of zero progress -> park + stop (0 disables the auto-stop).
                                             # 72 h (not 6 h) so a long usage-cap outage — a weekly cap can
                                             # exceed the ~5 h rolling window — reads as "waiting", not "idle",
                                             # and doesn't auto-park a still-healthy multi-day run.

# Disk guard (WS2) — a full disk fails EVERY build, so without this a long run just burns sessions failing to
# compile and never says why. Checked BEFORE launching a session; tries housekeeping to reclaim first, then
# parks + alerts. Fail-OPEN on an unreadable reading (a broken check must never stop a healthy run).
MINFREE_MB="${AUTONOMOUS_MINFREE_MB:-10240}" # park below this much free space on $REPO's volume (10 GB)

# Attempt cap (WS4) — the one waste the idle backoff CANNOT catch. Backoff keys off the fingerprint moving;
# a mis-sized or subtly-failing item that commits a CHECKPOINT each session keeps moving it (HEAD changes),
# so it reads as "progress", never backs off, and burns budget looping on one item for days. This counts
# consecutive sessions that committed work but completed NO item (no new `[x]` in EITHER tracker — plan WORK
# QUEUE or SUITE_TODO.md; see completed_items). After $MAX_NOCOMPLETE such sessions it parks + alerts with the
# recent commits so the owner sees which item.
# Default 12 tolerates a legitimately multi-checkpoint item (e.g. W13.cli-1 was 4) while still catching a
# genuine days-long loop. Completing ANY item resets it. 0 disables. A session the usage window cut off is not
# counted (see WINDOW_CUT_AT).
MAX_NOCOMPLETE="${AUTONOMOUS_MAX_NOCOMPLETE:-12}"  # 6 -> 12 on 2026-09-28, matching vision-ocr's doubling (owner)

# Health gate (WS7) — per-change review catches per-change bugs, but a compounding regression can hide across
# dozens of unreviewed commits over a 2-week run. Every $GATE_EVERY commits, the daemon runs a FULL gate
# (health-gate.sh: build all 3 apps + Reader/Notes unit suites + coherence — free; PAID OCR is opt-in) and
# PARKS + alerts on RED. Deterministic (build/test), so the DAEMON runs it directly — no session/LLM. The
# last-green-gate sha persists across restarts (the cadence tracks code churn, not daemon lifetime); a
# bad/missing sha fails OPEN (gate due now). 0 disables.
GATE_EVERY="${AUTONOMOUS_GATE_EVERY:-30}"          # commits since the last GREEN gate before the next runs
GATE_CMD="${AUTONOMOUS_GATE_CMD:-$REPO/ops/autonomous/health-gate.sh}"   # overridable (harness stubs it)
GATE_MAXRUN="${AUTONOMOUS_GATE_MAXRUN:-3000}"      # wall-clock cap on the gate (50 min); a hang -> kill + SKIP.
                                                   # 50 not 30: the on-by-default GUI-VM step (gui-vm-gate.sh —
                                                   # VM boot + build + UITests) adds ~15-20 min; at 30 min a slow
                                                   # cold run could blow the cap and false-park via GATE_MAX_TIMEOUTS.
                                                   # Set it back to 1800 if you run with AUTONOMOUS_GUI_VM=0.
GATE_MAX_TIMEOUTS="${AUTONOMOUS_GATE_MAX_TIMEOUTS:-2}"   # consecutive timeouts before PARK (a persistent hang)
# 1 = a DOCUMENT-only RED (context-budget/tracker-sync/coherence) runs $COMPACTOR and re-gates once before
# parking; 0 = park immediately as before. CODE and MIXED reds are never self-repaired regardless.
GATE_SELFHEAL="${AUTONOMOUS_GATE_SELFHEAL:-1}"
# GATE FIX (owner, 2026-10-05: "Daemon parked again. Set this up so I don't need to tell you this."). A CODE red
# used to park at once, and every park that week was a test the daemon could have repaired — a fixture count, a
# flaky recovery check, an order-dependent GUI suite — while parked, it could repair nothing. Now a red that
# survives the retry is handed to the next SESSION as its ONE item through $GATEFIX (the same shape as
# $DOCFIX): the failing steps, the command for each, and the tail of the log. Parking stays the backstop: the
# run parks only after $GATEFIX_MAX fix sessions that COMMITTED (HEAD moved) still leave the gate red. The
# "don't pile commits on a broken tree" reason for parking still holds: while $GATEFIX exists the session does
# the fix and nothing else.
GATEFIX="$STATE/gate-fix"; GATEFIX_TRIES="$STATE/gate-fix-tries"; GATEFIX_HEAD="$STATE/gate-fix-head"
GATEFIX_MAX="${AUTONOMOUS_GATEFIX_MAX:-3}"

# DOC PRE-GATE (WS13, 2026-08-12) — the document budgets are checked BEFORE the expensive gate, and repaired
# per-file. 1 = on. See doc_pregate() for the full rationale; the short version is that the gate's own
# self-heal above could only ever fix ONE of the nine budgeted documents, so for the other eight it parked.
DOC_PREGATE="${AUTONOMOUS_DOC_PREGATE:-1}"
BUDGET_CMD="${AUTONOMOUS_BUDGET_CMD:-$REPO/ops/autonomous/context-budget.sh}"   # overridable (harness stubs it)
DOCFIX="$STATE/doc-budget-fix"          # the fix request a session reads as its one bounded item
DOCFIX_TRIES="$STATE/doc-budget-tries"  # failed trim attempts; park at $DOCFIX_MAX
DOCFIX_HEAD="$STATE/doc-budget-head"    # HEAD at the last COUNTED attempt — see the laptop note below
# How many sessions may fail to bring the docs under budget before this parks. 3 not 1: a trim is judgement
# work and the first attempt can legitimately under-cut. 0 disables the park backstop entirely (don't — a
# document no session can fix, e.g. one whose budget is simply wrong, would then loop forever).
DOCFIX_MAX="${AUTONOMOUS_DOCFIX_MAX:-3}"
# ⚠️ AN ATTEMPT IS COUNTED BY COMMIT, NOT BY CYCLE (owner, 2026-08-12: "this is a laptop and I'm moving around
# throughout the day opening and closing the machine"). Counting cycles was wrong for exactly that reason: a lid
# close kills the in-flight session, the next cycle finds the document still over, and after $DOCFIX_MAX such
# cycles the daemon would park over a trim NO SESSION EVER GOT A FAIR RUN AT — a false park, which is the
# failure class GATE_MAX_TIMEOUTS and MAX_NOCOMPLETE are both shaped to avoid. So an attempt only counts when
# HEAD has MOVED since the last counted one: a session that actually ran and committed something, yet left the
# document over budget, has had its chance. A sleep-killed session commits nothing, so it costs nothing. If HEAD
# never moves there is no new code to gate either, so deferring the gate indefinitely is harmless.

# STATUS — the daemon rewrites $STATE/STATUS.md each cycle + on park so a check-in is a few seconds of
# reading: is it running, what has it done, how much is left, is the code healthy, does it need the owner.
# ONE renderer (ops/autonomous/status-digest.sh), shared with `daemon.sh status`; it suppresses colour when
# stdout is not a terminal, so the file written here stays clean text. Overridable (harness stub).
STATUS_CMD="${AUTONOMOUS_STATUS_CMD:-$REPO/ops/autonomous/status-digest.sh}"
USAGE_CMD="${AUTONOMOUS_USAGE_CMD:-$REPO/ops/autonomous/usage-window.sh}"   # reads the window from a session log
YIELD_CMD="${AUTONOMOUS_YIELD_CMD:-$REPO/ops/autonomous/yield-check.sh}"    # exit 0 = hold off for a priority project
# Agent Manager stage 4 (2026-10-07): the manager owns the cross-project rules (another project's exclusive job such
# as Vision OCR's bake-off, a subscription at its stop threshold, priority while a window is tight). Its grant
# helper answers 0 = granted, 75 = wait (one line, "wait: <reason>"). When it is absent, or answers anything else,
# yield-check.sh decides exactly as before, so a manager fault cannot stop this daemon.
GRANT_CMD="${AUTONOMOUS_GRANT_CMD:-$HOME/Claude/Agent Manager/bin/grant}"
GRANT_PROJECT="${AUTONOMOUS_GRANT_PROJECT:-Archive Suite}"
# The helper is bounded: past this many seconds perl's alarm kills it (exit 142) and yield-check.sh decides, so a
# hung manager cannot stall a cycle. Its answer goes to a file, not $(…): a helper killed mid-run can leave a
# child holding a pipe open, and a command substitution would wait for that child as well.
GRANT_TIMEOUT="${AUTONOMOUS_GRANT_TIMEOUT:-30}"
# held_reason [--gate]: prints why to hold off and returns 0, or returns non-zero to go ahead. --gate asks only
# about exclusive jobs (heavy upkeep such as the health gate, which spends no subscription).
held_reason() {
  local gout
  if [ -x "$GRANT_CMD" ] && gout="$(mktemp -t archive-grant 2>/dev/null)"; then
    local out rc ask=(--agent "$AGENT")
    [ "${1:-}" = --gate ] && ask=(--gate)
    # (The outer 2>/dev/null is for bash's own "Alarm clock" job notice, which the inner one does not cover.)
    { perl -e 'alarm shift; exec @ARGV or exit 127' "$GRANT_TIMEOUT" \
        "$GRANT_CMD" --project "$GRANT_PROJECT" "${ask[@]}" --worker "$WORKER_ID" >"$gout" 2>/dev/null; } 2>/dev/null; rc=$?
    out="$(head -1 "$gout" 2>/dev/null)"; rm -f "$gout"
    case "$rc" in
      0) return 1 ;;
      75) out="${out#wait: }"; printf '%s\n' "${out:-the Agent Manager says wait}"; return 0 ;;
    esac
  fi
  [ -x "$YIELD_CMD" ] && "$YIELD_CMD" 2>/dev/null
}

# SESSION POLICY (W35.session-policy, Agent Manager stage 7; interface in the manager's README §Session policy).
# Once the reservation names the item, session_policy asks the grant helper once more, with --evidence about that
# item and --policy-out, and sets the S_* values the launch uses. The first-line read above is untouched: the
# policy comes only from the --policy-out file. Fail-open in every branch — a missing helper, a timeout, any exit
# but 0 or 75, `policy-omitted`, or a file that does not parse leaves today's fixed values, so the launch line is
# byte for byte what it was. Claude only: the manager decides no policy for Codex.
#   Evidence: item, uses (the reservation's field), estimate_sessions (the header's `~N[-M] session(s)` text as
#   written), sessions_since_progress (PER ITEM, below), escalate_requested/escalate_reason, and for a gate fix
#   is_gatefix, gatefix_tries and gatefix_max. gatefix_tries is $GATEFIX_TRIES as it stands: _gatefix_handoff has
#   already counted THIS try into it before the session launches, so it is "this try counting from 1" as the
#   manager defines it (adding one more would hand the last allowed try to the second session).
#   Per-item progress: $ITEM_PROGRESS/<tag> counts consecutive sessions on that tag that committed nothing naming
#   it. The worker's nocomplete.count streak spans items and is the misleading count the owner's design names.
#   Escalate: a session may write `TAG<TAB>reason` to $WORKER_STATE/escalate; it is sent at the next ask for that
#   same tag only and deleted after that ask, so it raises one session.
ITEM_PROGRESS="$STATE/item-progress"
ESCALATE="$WORKER_STATE/escalate"
S_MODEL=""; S_FALLBACK=""; S_EFFORT=""; S_BUDGET=""; S_WALL=""; S_QUIET=""; S_EXCLUDE_HEAVY=0
_policy_defaults() {
  S_MODEL="$SESSION_MODEL"; S_FALLBACK="$SESSION_FALLBACK"; S_EFFORT="$EFFORT"; S_BUDGET="$BUDGET"
  S_WALL="$MAXRUN"; S_QUIET="$HB_STALL"; S_EXCLUDE_HEAVY=0
}
_policy_tag_ok() { [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; }
# session_policy TAG USES TEXT SPECIAL: sets S_*; returns 75 when the manager says wait (caller holds), else 0.
session_policy() {
  local tag="$1" uses="$2" text="$3" special="$4" n=0 esc_tag="" esc_reason="" esc=0 tries=""
  _policy_defaults
  [ "$AGENT" = claude ] && [ -n "$tag" ] || return 0
  if ! [ -x "$GRANT_CMD" ]; then log "session policy: none (no grant helper at $GRANT_CMD) — fixed settings."; return 0; fi
  if _policy_tag_ok "$tag" && [ -z "$special" ]; then
    n="$(cat "$ITEM_PROGRESS/$tag" 2>/dev/null)"; case "$n" in ''|*[!0-9]*) n=0 ;; esac
  fi
  # This worker's file first, then any other worker's: the session that asked may have run on another worker.
  local esc_file="" f
  for f in "$ESCALATE" "$STATE"/worker-*/escalate; do
    [ -f "$f" ] || continue
    IFS=$'\t' read -r esc_tag esc_reason < "$f" 2>/dev/null || true
    if [ "$esc_tag" = "$tag" ]; then esc=1; esc_file="$f"; break; fi
    esc_reason=""
  done
  [ "$special" = gate-fix ] && { tries="$(cat "$GATEFIX_TRIES" 2>/dev/null)"; case "$tries" in ''|*[!0-9]*|0) tries=1 ;; esac; }
  local ev="" pout="" gout="" rc parsed
  ev="$(mktemp -t archive-evidence 2>/dev/null)" && pout="$(mktemp -t archive-policy 2>/dev/null)" \
    && gout="$(mktemp -t archive-grant 2>/dev/null)" || { rm -f "$ev" "$pout"; log "session policy: none (mktemp failed) — fixed settings."; return 0; }
  if ! python3 -I - "$ev" "$tag" "$uses" "$text" "$special" "$n" "$esc" "$esc_reason" "${tries:-}" "$GATEFIX_MAX" <<'PY' 2>/dev/null
import json, re, sys
out, tag, uses, text, special, n, esc, reason, tries, gmax = sys.argv[1:]
ev = {"item": tag, "uses": uses}
m = re.search(r"~\d+(?:-\d+)?\s+sessions?\b", text)
if m:
    ev["estimate_sessions"] = m.group(0)
if not special:
    ev["sessions_since_progress"] = int(n)
ev["escalate_requested"] = esc == "1"
if esc == "1" and reason:
    ev["escalate_reason"] = reason
if special == "gate-fix":
    ev.update(is_gatefix=True, gatefix_tries=int(tries), gatefix_max=int(gmax))
open(out, "w").write(json.dumps(ev, sort_keys=True) + "\n")
PY
  then rm -f "$ev" "$pout" "$gout"; log "session policy: none (could not write the evidence) — fixed settings."; return 0; fi
  cp "$ev" "$WORKER_STATE/policy-evidence.json" 2>/dev/null || true
  { perl -e 'alarm shift; exec @ARGV or exit 127' "$GRANT_TIMEOUT" \
      "$GRANT_CMD" --project "$GRANT_PROJECT" --agent claude --worker "$WORKER_ID" \
      --evidence "$ev" --policy-out "$pout" >"$gout" 2>/dev/null; } 2>/dev/null; rc=$?
  if [ "$rc" = 75 ]; then
    local w; w="$(head -1 "$gout" 2>/dev/null)"; rm -f "$ev" "$pout" "$gout"
    log "session policy: the Agent Manager says wait (${w#wait: }) — releasing $tag, no session this cycle."
    return 75
  fi
  if [ "$rc" != 0 ]; then
    rm -f "$ev" "$pout" "$gout"
    log "session policy: none (grant helper exit $rc$( [ "$rc" = 142 ] && echo ", timed out after ${GRANT_TIMEOUT}s")) — fixed settings."
    return 0
  fi
  # One tab-separated line of validated values, or "omitted<TAB>reason". Anything else is unparseable.
  parsed="$(python3 -I - "$pout" <<'PY' 2>/dev/null
import json, re, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception as e:
    print("omitted\tunreadable policy file (%s)" % type(e).__name__); sys.exit()
p = d.get("policy") if isinstance(d, dict) else None
if not isinstance(p, dict):
    r = d.get("omitted") if isinstance(d, dict) else None
    print("omitted\t%s" % re.sub(r"[\t\n]", " ", str(r or "no policy in the file"))); sys.exit()
def word(k):
    v = p.get(k)
    if not isinstance(v, str) or not re.fullmatch(r"[a-z0-9][a-z0-9.\-]*", v): raise ValueError(k)
    return v
def count(k):
    v = p.get(k)
    if isinstance(v, bool) or not isinstance(v, int) or v <= 0: raise ValueError(k)
    return v
try:
    model, fb, eff = word("model"), word("fallback_model"), word("effort")
    if eff not in ("low", "medium", "high", "xhigh", "max"): raise ValueError("effort")
    if fb == model: raise ValueError("fallback_model")
    wall, quiet = count("wall_limit_seconds"), count("quiet_limit_seconds")
    b = p.get("budget_usd")
    if isinstance(b, bool) or not isinstance(b, (int, float)) or not 0 < b < 10000: raise ValueError("budget_usd")
    budget = ("%d" % b) if float(b).is_integer() else ("%.2f" % b)
    excl = "1" if p.get("wall_excludes") == "heavy-lock-wait" else "0"
except ValueError as e:
    print("omitted\tunusable %s in the policy" % e); sys.exit()
print("\t".join(["policy", model, fb, eff, str(wall), str(quiet), budget, excl]))
PY
)"
  rm -f "$ev" "$pout" "$gout"
  local kind p_model p_fb p_eff p_wall p_quiet p_budget p_excl
  IFS=$'\t' read -r kind p_model p_fb p_eff p_wall p_quiet p_budget p_excl <<< "$parsed"
  if [ "$kind" != policy ]; then
    log "session policy: none (${p_model:-unparseable answer}) — fixed settings."
    return 0
  fi
  # The escalate request has been answered with a policy; it raises this one session only. A wait, a failure or
  # an omitted policy leaves it for the next ask on the same tag.
  [ "$esc" = 1 ] && rm -f "$esc_file"
  local kept=""
  if [ -n "$OP_EFFORT" ]; then kept="$kept effort+model (AUTONOMOUS_EFFORT=$EFFORT)"
  else S_MODEL="$p_model"; S_FALLBACK="$p_fb"; S_EFFORT="$p_eff"; fi
  if [ -n "$OP_MAXRUN" ]; then kept="$kept wall (AUTONOMOUS_MAXRUN=$MAXRUN)"
  else S_WALL="$p_wall"; S_EXCLUDE_HEAVY="$p_excl"; fi
  if [ -n "$OP_BUDGET" ]; then kept="$kept budget (AUTONOMOUS_BUDGET=$BUDGET)"; else S_BUDGET="$p_budget"; fi
  if [ -n "$OP_HB_STALL" ]; then kept="$kept quiet (AUTONOMOUS_HB_STALL=$HB_STALL)"; else S_QUIET="$p_quiet"; fi
  log "session policy for $tag: model=$p_model fallback=$p_fb effort=$p_eff wall=${p_wall}s$( [ "$p_excl" = 1 ] && echo ' (heavy-lock wait excluded)') quiet=${p_quiet}s budget=\$$p_budget$( [ -n "$kept" ] && echo " — operator export kept:$kept")"
  return 0
}
# policy_progress TAG SPECIAL BEFORE_HEAD BEFORE_ORIGIN CUT: after a session, before its claim is released. A
# session that left a new commit naming the tag resets the tag's count; one that did not adds one; the item's
# completion removes it. Naming the tag, not just moving the fingerprint: with parallel workers another worker's
# commit moves origin/main too, and must not read as progress on this item. A window-cut session is not counted.
policy_progress() {
  local tag="$1" special="$2" h0="$3" o0="$4" cut="$5" f n
  [ "$AGENT" = claude ] && [ -n "$tag" ] && [ -z "$special" ] && _policy_tag_ok "$tag" || return 0
  f="$ITEM_PROGRESS/$tag"
  if grep -qF -e "- [x] **$tag " -e "- [x] **\`$tag\`" "$PLAN" 2>/dev/null; then rm -f "$f"; return 0; fi
  mkdir -p "$ITEM_PROGRESS" 2>/dev/null || return 0
  # The tag as a whole word: W23.h5 must not match a commit for W23.h5-fu, nor W35.a one for W35.a3.
  local re refs=(HEAD)
  re="(^|[^A-Za-z0-9_.-])${tag//./\\.}([^A-Za-z0-9_-]|$)"
  git -C "$REPO" rev-parse -q --verify origin/main >/dev/null 2>&1 && refs+=(origin/main)
  if [ -n "$(git -C "$REPO" log --format=%H -E --grep="$re" "${refs[@]}" \
              ${h0:+"^$h0"} ${o0:+"^$o0"} -- 2>/dev/null | head -1)" ]; then
    echo 0 > "$f"; return 0
  fi
  [ "$cut" = 1 ] && return 0
  n="$(cat "$f" 2>/dev/null)"; case "$n" in ''|*[!0-9]*) n=0 ;; esac
  echo $(( n + 1 )) > "$f"
}

# Health watchdog (Layers 1+2) — detect a session that has gone ASTRAY without relying on the clock. The
# session runs with --output-format stream-json --include-partial-messages (see the launch in tick()), so
# last-session.log grows IN REAL TIME with a JSON event per assistant-message / tool_use / tool_result AND
# per token-delta during generation (verified: file flushes per-event on CLI 2.1.207). Token-delta streaming
# is why a long high-effort generation is NOT mistaken for a hang: the log keeps growing while the model
# thinks, so only the brief prefill/TTFT gap is truly silent. Signals, combined so no single false-positive
# kills a healthy session (each backed by an adversarial review — see ops/autonomous/README.md):
#   L1 (event heartbeat): the log's NON-rate_limit_event bytes stop growing for HB_STALL -> "quiet". (Filtered
#                         so a rate-limit spin can't masquerade as progress.)
#   L2 (liveness)       : when quiet, spare the session if EITHER an active `claude` DESCENDANT exists (a
#                         running subagent/Workflow child, whose own work doesn't stream into the parent log)
#                         OR the process tree is burning CPU (a long xcodebuild/test). Idle tree, no subagent,
#                         for HB_IDLE_N consecutive polls -> genuinely wedged -> kill. A CPU-busy tree with no
#                         subagent and no events for HB_HARD -> runaway build/loop -> kill.
# NOTE (accepted gap): a CPU-busy CHATTY loop (log keeps growing, e.g. re-running the same failing test) is
# NOT caught here — it's bounded by --max-budget-usd and the MAXRUN backstop, not the health watchdog.
# NOTE: usage-limit handling is not a separate watchdog — CLI 2.1.207 fast-fails an exhausted limit (rc=1 in
# ~2s, observed), and a rate-limit WAIT is caught by L1 (rate_limit_event bytes are filtered out).
HB_POLL="${AUTONOMOUS_HB_POLL:-20}"       # seconds between health polls
HB_STALL="${AUTONOMOUS_HB_STALL:-600}"    # non-rate-limit log quiet this long -> start the L2 idle check
HB_HARD="${AUTONOMOUS_HB_HARD:-2400}"     # CPU-busy but no events this long (no subagent) -> runaway -> kill
HB_CPU="${AUTONOMOUS_HB_CPU:-3}"          # a tree whose summed %CPU exceeds this is "busy" (spare it)
HB_IDLE_N="${AUTONOMOUS_HB_IDLE_N:-3}"    # consecutive idle polls (idle tree, no subagent) before a wedged-kill

# Tools a work session legitimately needs. deny wins over allow. ARRAYS (not strings): patterns contain
# spaces (e.g. "Bash(rm -rf:*)"), so they MUST each be one argv element — passed as "${DENY[@]}", never
# unquoted (unquoted word-splits the space and claude sees "-rf:*)" as an unknown option).
ALLOW=(Bash Edit Write Read Grep Glob Task Agent Workflow TodoWrite NotebookEdit WebFetch WebSearch)
DENY=(
  "Bash(sudo:*)" "Bash(launchctl:*)"
  "Bash(rm -rf:*)" "Bash(rm -fr:*)" "Bash(rm -r:*)" "Bash(rm -R:*)"
  "Bash(git push --force:*)" "Bash(git push -f:*)" "Bash(git push --force-with-lease:*)"
  "Bash(git reset --hard:*)" "Bash(git clean:*)"
  "Bash(git worktree remove --force:*)" "Bash(git worktree remove -f:*)" "Bash(git branch -D:*)"
  "Bash(shutdown:*)" "Bash(reboot:*)" "Bash(halt:*)"
  "Bash(diskutil:*)" "Bash(dd:*)" "Bash(mkfs:*)" "Bash(curl:*)" "Bash(wget:*)"
  # WS10 hold-queue backstop — a release/publish is owner-only (Tier-3), NEVER an unattended action. These
  # block the DIRECT/casual invocation of the two release steps (hdiutil builds the DMG, `gh release`
  # publishes it — bare + the full-path form CLAUDE.md pins). NOT a hard boundary: a session could still reach
  # hdiutil via a child process (`bash release/build-suite-dmg.sh`) — so this is defense-in-depth; the resume
  # prompt's hold-queue rule (LEAVE release work for the owner) is the primary control.
  "Bash(hdiutil:*)" "Bash(gh release:*)" "Bash(/opt/homebrew/bin/gh release:*)"
)

# (`mkdir -p "$STATE"` moved below the SOURCE GUARD — W32.source-guard. Nothing above the guard writes to
# $STATE: every function here is defined, not called, and log() only runs inside the loop.)
log() { [ "$WORKER_CHILD" != 1 ] || set -- "[$WORKER_ID/$AGENT] $*"; printf '%s  %s\n' "$(date '+%F %T')" "$*" >> "$LOG"; }
# The rollout file of the codex session whose `codex exec --json` output is in $1: its first event is
# {"type":"thread.started","thread_id":"…"}, and codex names the rollout after that id. Empty if not found
# (an --ephemeral run, or a session that died before it started a thread).
codex_rollout() {
  local tid
  tid="$(grep -m1 -o '"thread_id":"[^"]*"' "$1" 2>/dev/null | sed 's/.*:"//; s/"$//')"
  [ -n "$tid" ] || return 0
  find "$CODEX_SESSIONS" -name "rollout-*${tid}.jsonl" 2>/dev/null | head -1
}
# usage_row KIND START END EFFORT RC FIRST PEAKS CUT [COST TURNS END MODEL] — append to $USAGE_LOG, header first.
# MODEL (W35.session-policy) is the last column, so a ledger written before it keeps its column positions; its
# header gains the name in place. Readers go by header (measure-workers.py), so an older short row stays valid.
# Ported from vision-ocr; the last three columns (from the session's result event) are this copy's addition.
# FIRST is the first window reading "PCT RESET". PEAKS is the highest reading of each window the session saw,
# "PCT RESET" pairs separated by ";" (a session that spans a reset saw two). A `wait` row passes the reading
# that caused the wait as FIRST and no PEAKS. A session with no readings leaves both blank.
usage_row() {
  local k="$1" t0="$2" t1="$3" eff="$4" rc="$5" f="$6" pk="$7" cut="$8" cost="${9:-}" turns="${10:-}" ended="${11:-}" model="${12:-}" fp fr peaks=""
  read -r fp fr <<< "$f"
  if [ -n "$pk" ]; then
    peaks="$(printf '%s\n' "$pk" | tr ';' '\n' | while read -r p r; do
      [ -n "$r" ] && printf '%s%% (resets %s), ' "$p" "$(date -r "$r" '+%H:%M')"; done)"; peaks="${peaks%, }"
  fi
  [ -s "$USAGE_LOG" ] || printf 'kind\tstart\tend\tminutes\teffort\trc\tfirst_pct\tfirst_reset\twindow_peaks\tcut\tcost_usd\tturns\tended\tmodel\n' > "$USAGE_LOG"
  # Written back through the path (cat >, not sed -i): the root ledger may be a symlink to worker-1's.
  if ! head -1 "$USAGE_LOG" 2>/dev/null | grep -q $'\tmodel$'; then
    local uh; uh="$(awk 'NR==1{print $0 "\tmodel"; next} {print}' "$USAGE_LOG" 2>/dev/null)" \
      && [ -n "$uh" ] && printf '%s\n' "$uh" > "$USAGE_LOG" 2>/dev/null || true
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$k" "$(date -r "$t0" '+%F %H:%M')" "$(date -r "$t1" '+%F %H:%M')" \
    "$(( (t1 - t0 + 30) / 60 ))" "$eff" "$rc" "${fp:-}" "${fr:+$(date -r "$fr" '+%H:%M')}" \
    "$peaks" "$cut" "$cost" "$turns" "$ended" "$model" >> "$USAGE_LOG" 2>/dev/null || true
}

# WS5 — regenerate the one-screen $STATE/STATUS.md digest. Cheap (greps + git log + df), read-only, never
# fatal. Called at each cycle's tail and on park (so a parked STATUS reflects the park). Written to a temp
# then mv'd so a concurrent reader never sees a half-written file.
write_status() {   # $1 (optional) = a park reason -> STATUS.md shows PARKED even though this process is still
                   # alive (park_run calls this BEFORE its bootout, so the digest's pgrep check would else lie).
  [ "$WORKER_CHILD" != 1 ] && [ "$UPKEEP_ONLY" != 1 ] || return 0
  [ -x "$STATUS_CMD" ] || return 0
  STATUS_PARKED="${1:-}" "$STATUS_CMD" > "$STATE/STATUS.md.tmp" 2>/dev/null && mv -f "$STATE/STATUS.md.tmp" "$STATE/STATUS.md" 2>/dev/null || rm -f "$STATE/STATUS.md.tmp" 2>/dev/null
  return 0
}

# Alert config lives in its OWN file, sourced WITHOUT `set -a`, and that is load-bearing — NOT style.
# $STATE/env is the CHILD's environment: tick() re-sources it under allexport to hand PATH/OCR_KEY to
# `claude -p`. Anything placed there is inherited by every session — and a session is an LLM agent with Bash
# + WebFetch whose curl/wget deny-list exists precisely so it CANNOT phone out. Handing it the operator's
# alert endpoint/credential would defeat that (env is readable; WebFetch is a sufficient exfil channel, and
# repo content it reads over a 2-week run is a prompt-injection surface). Keeping ALERT_* as plain
# NON-exported shell vars means notify() (same shell) sees them and the child never does.
# Also deliberately does NOT source $STATE/env here: that file may set PATH, and this runs before the
# `caffeinate` launch below — a PATH without /usr/bin would silently fail to keep the Mac awake.
# (The `. "$STATE/alert.env"` itself moved below the SOURCE GUARD — W32.source-guard: sourcing this file to
# read $DENY/$ALLOW used to pull the operator's alert credential into the maintainer's interactive shell.
# notify() reads $ALERT_URL/$ALERT_AUTH as `${…:-}`, so it is safe before they are set.)

# ===== Remote alerting (WS6) — reach an owner who is NOT at the machine =====
# Everything else the daemon does on a blocking event (a Desktop file + an osascript notification) is useless
# to an owner who is away, which is exactly when an unattended run needs them. Every "park + alert" path
# routes through here. Deliberately GENERIC (a plain POST) so no service is baked in: ntfy.sh works with zero
# setup ($STATE/alert.env: ALERT_URL="https://ntfy.sh/<your-private-topic>"), and any webhook that accepts a
# POST body will do; ALERT_AUTH is sent as an Authorization header if set. Config belongs in alert.env, NOT
# $STATE/env — see the sourcing note above (env is the CHILD's, alert.env is the daemon's).
#   * NO-OP when unconfigured (ALERT_URL unset) — the daemon must run fine without it.
#   * NEVER fatal, and --max-time so a dead network can never hang the loop.
#   * NEVER logs $ALERT_URL / $ALERT_AUTH (the URL itself is the secret for ntfy-style topics) — title only.
# NOTE: `curl` is in the DENY list for `claude -p` SESSIONS, not for this daemon loop; the loop is plain bash
# and may call it. That asymmetry is intentional: sessions must not phone out, the operator's daemon must.
notify() {
  local title msg
  # Strip CR/LF: $title becomes an HTTP header value, and curl does NOT reject embedded newlines — it emits
  # them as extra real headers (verified). Callers pass free-ish text, so sanitise at the boundary.
  title=$(printf '%s' "$1" | tr -d '\r\n')
  msg="$2"
  [ -n "${ALERT_URL:-}" ] || return 0
  # ARRAY, not a string — same lesson the ALLOW/DENY arrays above record: a header value contains spaces, so
  # it MUST be exactly one argv element. The tempting `${ALERT_AUTH:+-H "Authorization: $ALERT_AUTH"}` is
  # broken: the quotes inside a :+ expansion are literal, and it collapses to ONE malformed argv (verified on
  # bash 3.2), which curl rejects. Seeded non-empty so "${args[@]}" is safe under `set -u` on macOS bash 3.2
  # (an empty array there is an "unbound variable" error).
  local -a args=(-fsS --max-time 15 -X POST -H "Title: $title")
  [ -n "${ALERT_AUTH:-}" ] && args+=(-H "Authorization: $ALERT_AUTH")
  # Body via STDIN, never as an argv value: curl treats a LEADING '@' in --data-binary as "read this file",
  # and '@-' means "read stdin" — which, from a nohup'd daemon whose stdin is an idle TTY, hangs FOREVER and
  # is NOT bounded by --max-time (verified). No current caller starts with '@', but this is a generic sink for
  # every future workstream's alerts, so make it structurally impossible: the arg is always the literal '@-'
  # and stdin is a printf that closes immediately.
  args+=(--data-binary @- "$ALERT_URL")
  if printf '%s' "$msg" | curl "${args[@]}" >/dev/null 2>&1; then
    log "alert sent: $title"
  else
    log "alert FAILED (non-fatal, continuing): $title"
  fi
  return 0
}

# ---- Disk guard (WS2) ----
# macOS/BSD `df -m` column 4 = Available MB. Quoted: $REPO contains a space. Everything the run writes lives
# on this one volume ($REPO + its ../suite-wt-* worktrees + their build/DD), so one check is honest here.
# Any unparseable output (empty, wrapped long-device-name line, a suffix, negative) trips the numeric guard
# below and FAILS OPEN — a broken check must never stop a healthy run.
free_mb() { df -m "$REPO" 2>/dev/null | awk 'NR==2 {print $4}'; }

# 0 = enough space (or unknown -> fail open). 1 = genuinely low even after reclaiming.
# Publishes the deciding figure in $LAST_FREE_MB so the caller's alert can't disagree with the decision (or
# render an empty number) by re-measuring.
LAST_FREE_MB="?"
disk_ok() {
  local f; f="$(free_mb)"
  case "$f" in ''|*[!0-9]*) return 0 ;; esac              # unreadable -> fail OPEN, never block a good run
  LAST_FREE_MB="$f"
  [ "$f" -ge "$MINFREE_MB" ] && return 0
  # Self-heal before giving up: housekeeping GCs spent worktrees AND their per-worktree build/DD, which is
  # usually where the gigabytes went. Purely local. Safe to call HERE only because the caller has already
  # established that no other engine is active — see the note at tick() step 3b.
  log "low disk: ${f}MB free (< ${MINFREE_MB}MB) — running housekeeping to reclaim…"
  housekeeping
  f="$(free_mb)"
  case "$f" in ''|*[!0-9]*) return 0 ;; esac
  LAST_FREE_MB="$f"
  [ "$f" -ge "$MINFREE_MB" ] && { log "disk reclaimed: ${f}MB free — continuing."; return 0; }
  return 1
}

# ===== Idle backoff (2026-07-16) — see ops/autonomous/README.md "Idle backoff" =====
# The loop used to fire every $INTERVAL unconditionally and only ever stop on `RUN STATUS: COMPLETE`, which
# a session sets ONLY after finishing the LAST "[ ]" item. So a run whose queue is non-empty but every item
# is BLOCKED (owner-gated / GUI-gated / deliberately skipped) had no terminal state and spun forever. Two
# real waste modes, both observed 2026-07-16:
#   A. usage window exhausted -> claude fast-fails rc=1 in ~3s -> ~40 pointless spawns/hour for hours.
#   B. nothing actionable -> a FULL session (reads a 250KB plan + SUITE_TODO + git log, up to $BUDGET) burns
#      real tokens to re-reach "nothing to do", every 90s.
# Fix: any cycle that ADVANCES NOTHING doubles the gap ($INTERVAL -> $MAXBACKOFF); any progress resets it.
#
# "Progress" is DERIVED, never self-reported — the session can't forget to set a flag, and a model that
# wrongly believes it worked can't lie its way out of the backoff. A cycle counts as progress iff the work
# fingerprint below actually moved (independent of exit code — see the verdict block in tick() for why rc is
# deliberately NOT part of this).
#
# The fingerprint hashes the DECISION SURFACE a fresh session reads to choose work: the repo tip, the plan's
# RUN STATUS + WORK QUEUE, and the GUI gate. Session Log / Daemon Report / E2E findings are EXCLUDED ON
# PURPOSE: a no-op session still appends its reasoning there, and hashing that churn would reset the backoff
# every single cycle and silently restore the old spin.
# W32.fingerprint-primary — hash the ref the run's own push ACTUALLY advances. Sessions work in
# ../suite-wt-* worktrees and ship with `git push origin HEAD:main`, which moves the shared
# refs/remotes/origin/main (housekeeping() relies on exactly that at its SCOPE note) but NOT $REPO's own HEAD.
# Only the NEXT session's `git pull --rebase` (resume-prompt STEP 1) moved that, so the session that did the
# work scored "advanced nothing" and the following one got the credit — progress was always a cycle late. And
# because that pull is a rebase, git REFUSES it on a dirty primary (rc=128, verified), so one stray
# uncommitted tracked file froze HEAD permanently: the run then read as idle forever and parked at 72 h with
# "every remaining queue item looks blocked on you" about a run that had shipped dozens of commits.
# origin/main is purely local to read (no fetch, so this can never hang the loop on a dead network) and needs
# no cooperation from the session — which restores the stated invariant that progress is DERIVED, not
# self-reported. Falls back to HEAD if there is no origin/main yet (a fresh clone).
work_fingerprint() {
  {
    # BOTH refs, because either can be the one that moves. In production the session pushes to origin/main
    # from a worktree and the primary's HEAD does not move until the NEXT session pulls; in a setup where
    # work is committed locally instead, HEAD moves and origin/main does not. Hashing both is strictly more
    # sensitive than either alone and cannot MISS progress, which is the direction that matters: a missed
    # move backs a productive run off toward a false park, while a spurious one only delays a backoff.
    git -C "$REPO" rev-parse HEAD 2>/dev/null || echo no-head
    git -C "$REPO" rev-parse origin/main 2>/dev/null || echo no-origin
    grep -m1 '^RUN STATUS:' "$PLAN" 2>/dev/null || echo no-status
    awk '/^## WORK QUEUE/{f=1;print;next} f && /^## /{exit} f' "$PLAN" 2>/dev/null
  } | shasum -a 256 2>/dev/null | cut -d' ' -f1
}

# NOTE (why the fingerprint is an ACCELERATOR, not a gate): it is tempting to SKIP the session outright while
# the fingerprint is unchanged ("a fresh session would provably reach the same conclusion — don't pay for
# it"). That is WRONG and was rejected on evidence: on 2026-07-16 the 09:34 session concluded "nothing
# autonomously actionable", then at 10:40 — same HEAD, same queue, i.e. an IDENTICAL
# fingerprint — a session found real work and shipped the code-signing fix (496d202) plus the segment-json
# de-dup. These sessions are NONDETERMINISTIC, so "same inputs => same conclusion" does not hold. A skip-gate
# would have suppressed that work indefinitely. So an unchanged fingerprint only means "keep backing off"
# (still retrying, just rarely); a CHANGED one is a positive signal to retry NOW.
BACKOFF="$INTERVAL"
# pid of tick()'s lock heartbeat subshell, so park_run() can stop it before releasing the lock
# (W32.lock-heartbeat-race). Empty whenever no session is in flight.
LOCK_HB_PID=""
IDLE_SINCE="$STATE/idle.since"
NOCOMPLETE="$STATE/nocomplete.count"   # WS4: consecutive committed-but-completed-nothing sessions
if [ "$WORKER_CHILD" = 1 ]; then
  IDLE_SINCE="$WORKER_STATE/idle.since"
  NOCOMPLETE="$WORKER_STATE/nocomplete.count"
fi
# Clear EVERY park counter at daemon startup so on-disk state shares the daemon's lifetime (BACKOFF is
# in-memory and resets on start; these must too). Otherwise a stale stamp/count from a PRIOR run makes the
# first cycle PARK immediately — turning the owner's restart (an explicit "try again" signal) into a single
# retry. Arming a run always buys a full window. (idle.since was a confirmed-HIGH review finding, 2026-07-16;
# nocomplete.count gets the same treatment for the same reason — see README "Idle backoff"/"Attempt cap".)
# The clear itself moved below the SOURCE GUARD (W32.source-guard) — sourcing this file to inspect
# $DENY/$ALLOW used to wipe a LIVE run's idle clock and attempt streak — and now covers all four counters
# (W32.restart-counters), not just these two.

note_progress() {   # something moved -> back to the productive cadence
  [ "$BACKOFF" != "$INTERVAL" ] && log "progress — backoff reset to ${INTERVAL}s."
  BACKOFF="$INTERVAL"; rm -f "$IDLE_SINCE" 2>/dev/null || true
}

# Count of COMPLETED work items the run has ticked — summed across BOTH trackers, because the run completes
# items in DIFFERENT places depending on phase: a lettered/numbered WAVE item flips `[ ]`->`[x]` in the plan's
# `## WORK QUEUE`, while the Wave-12 DRAIN loop (the run's CURRENT mode) flips `SUITE_TODO.md` — the tracker of
# record (RUN STATUS: "pick the FIRST actionable SUITE_TODO `[ ]`"). Counting only the plan WORK QUEUE would
# read a CONSTANT through the whole drain and FALSE-PARK a healthy item-per-session run after $MAX_NOCOMPLETE
# completions — a confirmed-HIGH review finding (2026-07-17). Both files live in the primary checkout and move
# with HEAD (kept current — the same currency the fingerprint's `rev-parse HEAD` already relies on).
# Matches only a checkbox at a list-item position (`[-*] [x]`, any indent), NOT `[x]` in prose. Errs toward
# COUNTING a completion: a MISSED completion would false-park (bad); a spurious one only misses a runaway,
# which the budget cap + idle backoff still backstop. A missing SUITE_TODO.md -> that half is 0 (fail-safe).
# W32.fingerprint-primary, same reasoning: read the TRACKERS out of origin/main rather than the primary's
# working tree, which the run's own commits never touch (only the next session's pull does). Reading the
# working copy made an item completion observable a cycle late, and invisible entirely if that pull was ever
# blocked. `git show` is local and cheap; a failure yields empty, which the numeric guards below read as 0 —
# the same fail-safe the missing-file case already had. ($PLAN is gitignored and lives only in the primary,
# so the WORK QUEUE half correctly still reads the file.)
# Read a tracker from origin/main, falling back to the primary's working copy ONLY if that ref cannot be
# read at all (no origin/main yet, or the path is absent there) — never merely because the count came back 0,
# which is a legitimate answer and must not silently switch sources.
_tracker_body() {   # $1 = repo-relative path, $2 = the checkbox regex
  local w o body
  w=$(grep -cE "$2" "$REPO/$1" 2>/dev/null); case "$w" in ''|*[!0-9]*) w=0 ;; esac
  o=0
  if body="$(git -C "$REPO" show "origin/main:$1" 2>/dev/null)"; then
    o=$(printf '%s\n' "$body" | grep -cE "$2"); case "$o" in ''|*[!0-9]*) o=0 ;; esac
  fi
  # The copy with MORE ticks, for the same reason the fingerprint hashes both refs: a completion lands in the
  # working copy or in origin/main depending on whether the session pushed from a worktree or committed here,
  # and MISSING one false-parks a healthy run (the confirmed-HIGH failure this counter already had once).
  if [ "$o" -gt "$w" ]; then printf '%s\n' "$body"; else cat "$REPO/$1" 2>/dev/null; fi
}
completed_items() {
  # Each finished item counted ONCE: every ticked entry in SUITE_TODO_DONE.md, plus a tick in the plan's WORK
  # QUEUE or SUITE_TODO.md whose item is not in the archive yet. Since 2026-08-01 a finished item is MOVED to
  # SUITE_TODO_DONE.md, and its WORK QUEUE box is ticked in the same commit, so adding the trackers' tick counts
  # counted it twice (the walkthrough's "items finished" doubled; found 2026-11-17). An item is keyed by its tag
  # (W46.foo), or by its title where it has none. A missing file adds nothing, fail-safe.
  local re='^[[:space:]]*[-*][[:space:]]+\[[xX]\]'
  { _tracker_body SUITE_TODO_DONE.md "$re" | sed 's/^/D|/'
    awk '/^## WORK QUEUE/{f=1;next} f && /^## /{exit} f' "$PLAN" 2>/dev/null | sed 's/^/Q|/'
    _tracker_body SUITE_TODO.md "$re" | sed 's/^/T|/'; } | awk '
    function key(s,  t) {
      sub(/^[[:space:]]*[-*][[:space:]]+\[[xX]\][[:space:]]*/, "", s); gsub(/`/, "", s); sub(/^\*\*/, "", s)
      if (match(s, /^[A-Z][A-Za-z0-9]*\.[A-Za-z0-9._-]*[A-Za-z0-9]/)) return substr(s, 1, RLENGTH)
      t = s; sub(/\*\*.*/, "", t); sub(/ — .*/, "", t); return t
    }
    { src = substr($0, 1, 1); line = substr($0, 3) }
    line ~ /^[[:space:]]*[-*][[:space:]]+\[[xX]\]/ { k = key(line); if (src == "D") { n++; seen[k] = 1 } else if (!(k in seen)) { seen[k] = 1; n++ } }
    END { print n + 0 }'
}

# WS4 verdict for a session that COMMITTED work (fingerprint moved). $1=completed-count before, $2=after.
# Returns 9 when the no-completion streak hits $MAX_NOCOMPLETE (caller parks the loop); 0 to keep going.
note_committed() {
  local cc_before="$1" cc_after="$2" n
  [ "$MAX_NOCOMPLETE" -gt 0 ] || return 0    # WS4 disabled -> no counting, no file, no park
  # An item finished this session -> the run is genuinely progressing through the queue -> reset the streak.
  if [ "$cc_after" -gt "$cc_before" ]; then
    [ -f "$NOCOMPLETE" ] && log "item completed (done $cc_before->$cc_after across trackers) — attempt streak reset."
    rm -f "$NOCOMPLETE" 2>/dev/null || true
    return 0
  fi
  # Committed, but no item completed: a checkpoint. Count it.
  n=$(cat "$NOCOMPLETE" 2>/dev/null); case "$n" in ''|*[!0-9]*) n=0 ;; esac
  n=$(( n + 1 )); echo "$n" > "$NOCOMPLETE" 2>/dev/null || true
  if [ "$MAX_NOCOMPLETE" -gt 0 ] && [ "$n" -ge "$MAX_NOCOMPLETE" ]; then
    local recent; recent="$(git -C "$REPO" log -5 --format='  %h %s' 2>/dev/null)"
    rm -f "$NOCOMPLETE" 2>/dev/null || true   # don't re-park instantly on a bare restart without a fresh streak
    park_run "no item completed in $n sessions" \
      "Archive Suite autonomous run PARKED: $n sessions committed work but completed NO item (no checkbox flipped in the plan WORK QUEUE or SUITE_TODO.md) — the current item is likely mis-sized or stuck (checkpoints keep landing, but its box never flips to [x]). Split/re-scope it, or raise AUTONOMOUS_MAX_NOCOMPLETE, then restart it. Recent commits:
$recent"
    return 9
  fi
  log "committed but no item completed — attempt streak $n/$MAX_NOCOMPLETE."
  return 0
}

# Sleep out the current $BACKOFF, but WAKE EARLY the moment the decision surface changes. This is the other
# half of "accelerator, not gate": backing off is what stops the waste, but the owner arming an item
# must not then sit through a 30-minute nap — that arming is exactly what unblocked the
# 2026-07-15 run. Without this the backoff is a pure latency tax on the owner's own unblocking action.
# Poll cost is trivial (one rev-parse + one hash per step) and bounded to a 30s granularity.
backoff_sleep() {
  local fp0 waited=0 step
  fp0="$(work_fingerprint)"
  step="$BACKOFF"; [ "$step" -gt 30 ] && step=30
  while [ "$waited" -lt "$BACKOFF" ]; do
    sleep "$step"; waited=$(( waited + step ))
    if [ "$(work_fingerprint)" != "$fp0" ]; then
      log "decision surface changed during backoff (commit / queue edit / GUI flip) — retrying now."
      note_progress; return 0
    fi
  done
}

# Park the run: stop cleanly and say so LOUDLY (log + Desktop file + local notification + REMOTE alert)
# rather than idle forever holding a caffeinate assertion. Callers: the idle path (no progress for
# $IDLE_STOP) and the disk guard (WS2) — hence the reason/message parameters rather than a hardcoded idle
# message. Deliberately does NOT rewrite RUN STATUS: the plan stays IN_PROGRESS so a plain restart resumes
# with no edit, and the EXIT trap still fires the taskport security reminder.
#   $1 = short reason (log + notification title)   $2 = the owner-facing message
park_run() {
  local reason="$1" m="$2"
  if [ "$WORKER_CHILD" = 1 ]; then
    printf '%s\n' "$reason: $m" > "$WORKER_STATE/park.reason"
    log "worker parked ($reason) — supervisor will stop dispatch; live sessions remain protected"
    return 0
  fi
  if [ "$UPKEEP_ONLY" = 1 ]; then printf '%s\n' "$reason: $m" > "$STATE/supervisor-park.reason"; fi
  # W32.park-reason — claim the exit reason BEFORE the bootout below SIGTERMs us. That signal fires the TERM
  # trap, which overwrites $_EXIT_REASON, so every park in daemon.log was logged as "SIGTERM — launchd
  # bootout/stop, logout, shutdown, or the laptop lid closing" (all four parks on record). The exit-reason
  # line exists precisely so a death is not misattributed; on the one path where the daemon knows exactly why
  # it is dying, it was guessing wrong.
  _EXIT_REASON="PARKED ($reason) — the daemon stopped itself; it needs you"
  rm -f "$IDLE_SINCE" 2>/dev/null || true   # belt-and-braces: never leave a stamp a restart could trip over
  # W32.lock-heartbeat-race — kill the lock heartbeat BEFORE releasing the lock. tick() spawns a subshell that
  # `touch`es $LOCK every 60s for the child's lifetime, and both lock-holding park paths are reached from
  # tick() BEFORE its `kill "$hb"`. park_run then spends real time below (log + Desktop file + notify's curl
  # --max-time 15 + write_status + osascript) before the bootout kills us, so a heartbeat tick landing in that
  # window re-created the lock with a fresh mtime — and tick()'s own `rm` never runs, because bootout killed
  # us first. Proven by scaled reproduction. That reinstated the exact 25-minute "engine busy" stall the next
  # comment says this `rm` exists to prevent, and made _log_exit report session-in-flight=YES with none.
  if [ -n "${LOCK_HB_PID:-}" ]; then
    kill "$LOCK_HB_PID" 2>/dev/null || true
    wait "$LOCK_HB_PID" 2>/dev/null || true
    LOCK_HB_PID=""
  fi
  # Release the engine lock HERE, not in the caller's post-verdict cleanup: under `keepalive` (WS1) the
  # `launchctl bootout` below SIGTERMs THIS process the instant it's called (verified), so everything textually
  # after it — including tick()'s `rm -f "$LOCK"` — never runs. Without this, an idle/attempt-cap park (both
  # hold the lock) would leave a fresh lock, and a restart within $STALE (25 min) would no-op "engine busy".
  rm -f "$LOCK" 2>/dev/null || true
  log "!!!!!!!!!!!! PARKED ($reason) — stopping. $m"
  { echo "[$(date '+%F %T')] $m"; } > "$HOME/Desktop/ARCHIVE-SUITE-RUN-PARKED.txt" 2>/dev/null || true
  notify "Archive Suite: run parked ($reason)" "$m"
  write_status "$reason"   # refresh the digest so STATUS.md shows PARKED (flag: this process is still alive)
  # $reason goes in as an argv PARAMETER, never interpolated into the script text: a double quote in it would
  # otherwise close the AppleScript string and the rest would EXECUTE (`do shell script …` — verified RCE).
  # Today's callers are fixed text + numbers, but one future caller surfacing a build error or a path is all
  # it would take, so make it structurally impossible.
  osascript -e 'on run argv
display notification ("Run parked: " & (item 1 of argv) & ". See ARCHIVE-SUITE-RUN-PARKED.txt on your Desktop.") with title "Archive Suite: autonomous run parked" sound name "Basso"
end run' "$reason" >/dev/null 2>&1 || true
  # W32.plist-relogin — a park has to outlive the login session. `bootout` only unloads the job from the
  # CURRENT gui/$UID domain and writes no persistent disable, so with the LaunchAgent still installed
  # (RunAtLoad=true) the next GUI login re-bootstrapped it and the run RESUMED — on the very item that parked
  # it, with a full fresh window (park deliberately leaves RUN STATUS: IN_PROGRESS, and startup wipes the
  # counters), and the "daemon up" path then deletes the Desktop park note before the owner reads it. A park
  # is the daemon saying it needs a human; it must not restart itself. Removing the file is the durable stop —
  # `daemon.sh start` re-renders and reinstalls it, so the owner loses nothing and remains the only starter.
  rm -f "$HOME/Library/LaunchAgents/$JOB.plist" 2>/dev/null || true
  launchctl bootout "gui/$(id -u)/$JOB" 2>/dev/null || true
}

# Returns 9 when the run has been idle past $IDLE_STOP (caller stops the loop); 0 to keep going.
note_no_progress() {
  local now idle since
  now=$(date +%s)
  # Re-stamp on anything non-numeric (missing, empty, or a truncated write) — a bad stamp must never wedge
  # the arithmetic below, and re-stamping only ever DELAYS the park (fails safe: never an early auto-stop).
  since=$(cat "$IDLE_SINCE" 2>/dev/null)
  case "$since" in ''|*[!0-9]*) since="$now"; echo "$now" > "$IDLE_SINCE" 2>/dev/null || true ;; esac
  idle=$(( now - since ))
  BACKOFF=$(( BACKOFF * 2 ))
  [ "$BACKOFF" -gt "$MAXBACKOFF" ] && BACKOFF="$MAXBACKOFF"
  if [ "$IDLE_STOP" -gt 0 ] && [ "$idle" -ge "$IDLE_STOP" ]; then
    local hrs=$(( IDLE_STOP / 3600 ))
    park_run "no progress for ${hrs}h" \
      "Archive Suite autonomous run PARKED: ${hrs}h with no progress — every remaining queue item looks blocked on you (owner/GUI-gated). Nothing was lost; the plan is intact. Check:  ./ops/autonomous/daemon.sh status   then restart it with:  ./ops/autonomous/daemon.sh start"
    return 9
  fi
  log "no progress (idle ${idle}s) — next attempt in ${BACKOFF}s."
  return 0
}

# Run GATE_CMD once under a wall-clock cap. Sets globals: GATE_RC = 0 (green) | 1 (red) | 2 (timeout), and
# $glog holds its output. The cap matters because the gate runs SYNCHRONOUSLY in the daemon loop — a hang
# (e.g. an unexpected GUI/keychain prompt on some xcodebuild path) would otherwise freeze the WHOLE daemon.
GATE_STATE="$STATE/last-gate"; GATE_TO="$STATE/gate-timeouts"; glog="$STATE/last-gate.log"
# The ref the gate cadence measures (W32.fingerprint-primary). Work can arrive on EITHER ref — origin/main
# when a session pushes from its worktree (the production shape), HEAD when it is committed here — so the tip
# is "whichever is further along", recomputed each time rather than pinned once. Counting HEAD alone froze the
# cadence at 0 whenever the primary could not pull, silently switching the regression gate off for good.
_gate_tip() {
  local ch co
  ch="$(git -C "$REPO" rev-list --count HEAD 2>/dev/null || echo 0)"
  co="$(git -C "$REPO" rev-list --count origin/main 2>/dev/null || echo 0)"
  case "$ch" in ''|*[!0-9]*) ch=0 ;; esac
  case "$co" in ''|*[!0-9]*) co=0 ;; esac
  if [ "$co" -gt "$ch" ]; then printf 'origin/main\n'; else printf 'HEAD\n'; fi
}
GATE_REF="$(_gate_tip)"
# $1 (optional) = space-separated step names: re-run only those (a retry of a RED gate). The gate is NOT wrapped
# in the heavy lock (efficiency plan round 2, 2026-10-07): each heavy step takes it for itself, so the cap below
# skips every poll during which a step of this gate is queued for that lock — contention is not gate execution.
_run_gate_once() {
  local gpid waited=0
  AUTONOMOUS_GATE_ONLY="${1:-}" "$GATE_CMD" >"$glog" 2>&1 &
  gpid=$!
  # Small poll granularity so a finished gate is noticed promptly (a 15s poll would make even an instant gate
  # cost 15s); still cheap for a minutes-long real gate.
  while kill -0 "$gpid" 2>/dev/null && [ "$waited" -lt "$GATE_MAXRUN" ]; do
    sleep 2
    if [ -f "$HEAVY_CMD" ] && python3 "$HEAVY_CMD" --state "$HEAVY_STATE" waiting "$gpid" 2>/dev/null; then
      continue
    fi
    waited=$(( waited + 2 ))
  done
  if kill -0 "$gpid" 2>/dev/null; then
    _terminate_tree "$gpid"; wait "$gpid" 2>/dev/null || true   # reap so no zombie lingers
    GATE_RC=2; return
  fi
  wait "$gpid"; GATE_RC=$?
  [ "$GATE_RC" -eq 0 ] || GATE_RC=1     # normalize any nonzero exit to RED
}

# Classify the gate's RED verdict in $glog into DOCUMENT vs CODE steps.
# Assigns — deliberately NOT `local` — the caller's vline/steps/has_code/doc_list. health_gate() declares
# those and calls this UP TO TWICE (once on the verdict, again after a self-repair attempt), so it MUST reset
# has_code/doc_list on every call: otherwise a second, document-only verdict would inherit has_code=1 from the
# first and be parked as a code regression, which is the precise misreport this classification exists to stop.
# Split on spaces EXPLICITLY. Do not rely on the ambient IFS: this can run under an inherited environment
# (launchd, a sourced profile) where IFS is not the default, and with IFS=$'\n' the loop sees one word
# " context-budget" WITH its leading space, no `case` pattern matches, and every document failure silently
# misclassifies as a code regression.
_classify_red() {
  vline="$(grep -m1 '^HEALTH GATE: RED' "$glog" 2>/dev/null)"
  # Strip the "HEALTH GATE: RED" prefix plus any separator bytes (the em dash is multi-byte, so a byte-based
  # cut could split it), collapse runs of spaces, and TRIM — `steps` is a clean "a b c" with no edge spaces.
  steps="$(printf '%s' "$vline" | sed 's/^HEALTH GATE: RED[^A-Za-z0-9]*//' | tr -s ' ' | sed 's/^ *//; s/ *$//')"
  has_code=0; doc_list=""
  local s IFS=' '
  for s in $steps; do
    # A DOCUMENT step failing means a file is oversized or the trackers disagree — the CODE is fine. Every
    # other step in health-gate.sh builds or tests code. (coherence/tracker-sync are warn-only by construction
    # so they cannot actually reach $fails; they are listed defensively, not because they can RED today.)
    # W32.classify-names — these must be REAL step names from health-gate.sh's `step`/`step_skippable` lines.
    # The list used to read `context-budget|tracker-sync|coherence`, of which only the first exists: the gate
    # has no `coherence` step at all, and its tracker step is `tracker-sync-proof`. Document self-heal still
    # worked (context-budget is the only step that measures document SIZE), but the list advertised coverage
    # it did not have. Keep this in sync with health-gate.sh; a document step that is missing here is parked
    # as "a reproducible build/test regression", which is the misreport this classification exists to stop.
    # NOTE the `*-proof` steps are deliberately NOT here: they run test harnesses, so they are code.
    case "$s" in
      context-budget) doc_list="${doc_list:+$doc_list }$s" ;;
      *)              has_code=1 ;;
    esac
  done
}

# ---- DOC PRE-GATE (WS13, 2026-08-12) -------------------------------------------------------------------
# WHY THIS EXISTS. The gate's document self-heal above (GATE_SELFHEAL, added 2026-08-10 on the owner's
# "we don't want it to park when it hits the budget cap, we want it to fix itself") could only ever fix ONE of
# the nine budgeted documents. Its only tool is $COMPACTOR — compact-plan.sh — which shrinks
# .maintenance/AUTONOMOUS_PLAN.md and nothing else, and the dispatch never read WHICH file was over. So for the
# other eight the sequence was: run a compactor that cannot touch the file, re-gate, still RED, park. That is
# not a fallback, it is a guaranteed outcome, and it happened twice: 2026-08-06 (execution-plans/despotlight.md
# at 110%) and 2026-08-12 01:25 (the umbrella CLAUDE.md, 1,682 bytes over — 5.9% of a session's orientation
# read, while SUITE_TODO.md sat at 91% of a budget ten times larger). Each park cost the owner a morning, and
# each burned up to THREE full 50-minute gate runs (initial + flake-retry + post-repair) to rediscover a fact
# `wc -c` produces in milliseconds.
#
# WHAT IT DOES. Runs the pure-shell budget check BEFORE the gate is ever launched, and dispatches the remedy
# the failing FILE actually needs:
#   * .maintenance/AUTONOMOUS_PLAN.md -> $COMPACTOR. Mechanical, in-cycle, free. Genuinely self-healing.
#   * every other document (the prose guides, SUITE_TODO.md, an execution plan, the resume prompt) -> NOT
#     shell-fixable. Folding detail into KNOWN_ISSUES/README, or tombstoning a shipped plan section, is
#     editorial judgement. So it hands the trim to the next SESSION as its one bounded item, via $DOCFIX.
#     The daemon is a session runner; a doc trim is the same shape as every other item it works. NO PARK.
#
# WHY $DOCFIX AND NOT THE WORK QUEUE. WORK QUEUE entries are compared against SUITE_TODO.md by
# check-tracker-sync.sh on every gate. Auto-appending one would manufacture precisely the tracker drift that
# guard exists to catch, and the fix would trip a different document step on its way in.
#
# PARK IS STILL THE BACKSTOP — just no longer the first move. $DOCFIX_MAX consecutive failed attempts parks
# with a note saying both remedies were already tried. Without that counter, a document no session can bring
# under budget (most likely a budget that is simply wrong) would queue a trim forever.
#
# RETURNS: 0 = nothing to do, carry on to the gate · 11 = a trim is queued, SKIP the gate this cycle (it would
# RED on a document problem already being fixed, and the gate's own self-heal would then park for it) ·
# 9 = parked (caller stops the loop).
_docfix_write() {   # $1 = REQUIRED|ADVISORY   $2 = space-separated file list   $3 = the budget report
  # A TOTAL overage has NO per-file OVER by definition — every file can be inside its own budget while their
  # sum is not (that is the whole point of rule 1 in context-budget.sh). So $2 is legitimately EMPTY on that
  # path, and a bare "FILES:" would hand a session a request naming nothing to fix. Found 2026-08-12 by
  # projecting growth: at ~+2.8 KB/day from SUITE_TODO.md the total reaches its budget in ~3 weeks, i.e. this
  # is a path the daemon WILL take, not a hypothetical. Name the target the report itself prescribes.
  local files="$2"
  [ -n "$(printf '%s' "$files" | tr -d '[:space:]')" ] || \
    files="(no single file is over — the PER-SESSION ORIENTATION TOTAL is. Shrink a TRACKER: .maintenance/AUTONOMOUS_PLAN.md or SUITE_TODO.md; together they are ~72% of it. Sizes are in the report below.)"
  { echo "$1"
    echo "# doc-budget fix request — written by the daemon's doc pre-gate at $(date '+%F %T')."
    echo "# REQUIRED: a document is OVER budget. The health gate stays RED until it is back under."
    echo "# ADVISORY: nothing is over YET; these are close enough that trimming now avoids a park later."
    echo "FILES: $files"
    echo "---- context-budget report ----"
    printf '%s\n' "$3"
  } > "$DOCFIX.tmp" 2>/dev/null && mv -f "$DOCFIX.tmp" "$DOCFIX" 2>/dev/null || rm -f "$DOCFIX.tmp" 2>/dev/null
}
# Parse one state out of the machine-readable block. $1 = report, $2 = OVER|NEAR|WARN.
# W32.budget-space — take the path as fields 3..NF-2, not bare $3: context-budget.sh emits
# `context-budget: <STATE> <path> <size> <budget>`, so a path containing a space was truncated at the first
# one and the session was handed a fix request naming a file that does not exist. No guarded document has a
# space today, but this repo's own root path does, so the class is live here.
_budget_files() {
  printf '%s\n' "$1" | awk -v k="$2" '$1=="context-budget:" && $2==k {
    out=$3; for (i=4; i<=NF-2; i++) out=out" "$i; print out }' | tr '\n' ' '
}
_budget_total() { printf '%s\n' "$1" | awk '$1=="context-budget:" && $2=="TOTAL" {print $3; exit}'; }

doc_pregate() {
  [ "$DOC_PREGATE" = 1 ] || return 0
  [ -x "$BUDGET_CMD" ] || { log "doc pre-gate: no budget script at $BUDGET_CMD — skipping (fail-open)."; return 0; }

  local out over tstate n over_files near_files _compactor_ran=0
  out="$("$BUDGET_CMD" "$REPO" 2>&1)"
  over_files="$(_budget_files "$out" OVER)"; over_files="${over_files% }"
  near_files="$(_budget_files "$out" NEAR)"; near_files="${near_files% }"
  tstate="$(_budget_total "$out")"

  # ⚠️ OWNER DECISION 2026-08-13 — per-file budgets are ADVISORY; only the ORIENTATION TOTAL dispatches.
  # This function used to queue a trim SESSION for any file OVER *or merely NEAR* its cap. With three documents
  # sitting permanently at 92-99%, that turned a standing condition into standing pressure: sessions were handed
  # prose-shrinking instead of queue work, and the trim that followed deleted a whole policy section from
  # AGENTS.md. ⛔ Do not re-arm per-file dispatch without the owner.
  #
  # THE SPLIT MATTERS — and getting it wrong was a regression caught in review the same hour. Two different
  # questions are being asked of the same data, and only ONE of them was de-gated:
  #   * `$over`          → do we DISPATCH (a session, or a pending fix request)? TOTAL-only now.
  #   * `$over_files`    → which documents are actually over? Still needed by the MECHANICAL remedy at 3a,
  #                        because when the TOTAL is over, the plan is usually why (it plus SUITE_TODO are ~72%
  #                        of the total) and the compactor fixes it in-cycle for free. A first version blanked
  #                        `$over` before 3a's `case " $over " in *AUTONOMOUS_PLAN.md*`, making that branch
  #                        unreachable — so a TOTAL overage would have burned a whole session on work a script
  #                        does for nothing.
  if [ -n "$over_files" ] || [ -n "$near_files" ]; then
    log "doc pre-gate: per-file advisory — over=[${over_files:-none}] near=[${near_files:-none}]; per-file caps do not gate work (owner, 2026-08-13)."
  fi
  # Dispatch input: the TOTAL alone decides. The mechanical remedy still reads $over_files. There is no `near`
  # dispatch variable any more — NEAR is measured, logged, and otherwise ignored (see the retired case 2).
  over=""
  [ "$tstate" = "OVER" ] && over="$over_files"

  # 1. Everything comfortably within budget — clear any stale request so a satisfied one can't loop.
  if [ -z "$over" ] && [ "$tstate" != "OVER" ]; then
    if [ -f "$DOCFIX" ] || [ -f "$DOCFIX_TRIES" ]; then
      log "doc pre-gate: every guarded document is within budget — clearing the pending fix request."
      rm -f "$DOCFIX" "$DOCFIX_TRIES" "$DOCFIX_HEAD"
    fi
    return 0
  fi

  # 2. RETIRED 2026-08-13. This queued a PRE-EMPTIVE trim whenever a file was merely NEAR its cap, which is the
  #    mechanism the owner objected to: three documents sit permanently at 92-99%, so it asked every cycle
  #    forever. Deleted rather than left in place, because with `near` now unconditionally empty it was DEAD CODE
  #    that still read as live — and `_docfix_write ADVISORY "$near"` would have written an empty file list. The
  #    NEAR state is still measured and still LOGGED as advisory above; it just does not dispatch.
  #    ⛔ Do not re-add a NEAR dispatch. If the orientation TOTAL is the problem, case 3 handles it.

  # 3. Something IS over.
  # ⚠️ Word this CAREFULLY. The gate's park note says "NOTHING IS WRONG WITH THE CODE: every build and test
  # suite in this gate PASSED", and an adversarial review on 2026-08-12 showed that sentence is a hardcoded
  # consequence of the failing-set classification, NOT a measurement — it prints whenever the failing set is a
  # subset of the document steps, so it would also print on a run where a test lane SKIPPED (rc=3, zero tests
  # run) or KNOWN-FAILED (rc=4), since neither enters $fails. This pre-gate has even less standing to say it:
  # it runs BEFORE any build, so it has measured exactly nothing about the code. State only what is true here —
  # which document is over, and that the document guard is not a build or a test.
  log "doc pre-gate: OVER budget (${over:-per-session orientation total}) — this is the document-SIZE guard, not a build or a test. Repairing before the gate runs."

  # 3a. The mechanical remedy. The plan is the one document a script can fix, so TRY IT BEFORE SPENDING A
  #     SESSION. ⚠️ Condition widened 2026-08-13: it used to require the plan be over its OWN per-file cap. Now
  #     that per-file caps are advisory and the TOTAL is the gate, that was the wrong test — `ORIENT_TOTAL`
  #     (500,000) is deliberately TIGHTER than the sum of the per-file caps (518,000), so the total can be over
  #     while every individual file is inside its cap, leaving `$over_files` empty. That is now the EXPECTED
  #     shape of a total overage, and the old test would have skipped the free in-cycle compactor and handed a
  #     whole session work a script does for nothing. Run the compactor whenever the total is over and the plan
  #     is present; it is a no-op when there is nothing to archive (proved: prove-compact.sh's three-way no-op).
  # $PLAN, not a hardcoded .maintenance/AUTONOMOUS_PLAN.md: the plan path is overridable (AUTONOMOUS_PLAN),
  # so the hardcoded form silently skipped the free mechanical remedy whenever the two disagreed.
  if [ "$tstate" = "OVER" ] && [ -f "$PLAN" ]; then
    if [ -x "$COMPACTOR" ]; then
      log "doc pre-gate: orientation total over — running the plan compactor first (mechanical, in-cycle, no session)."
      "$COMPACTOR" "$REPO" >>"$LOG" 2>&1 || log "doc pre-gate: compactor rc=$? — detail just above in this log."
      _compactor_ran=1   # W32.docfix-note: the park note below must only claim this if it is true
      out="$("$BUDGET_CMD" "$REPO" 2>&1)"
      over_files="$(_budget_files "$out" OVER)"; over_files="${over_files% }"
      tstate="$(_budget_total "$out")"
      over=""; [ "$tstate" = "OVER" ] && over="$over_files"
    else
      log "doc pre-gate: the orientation total is over but no compactor at $COMPACTOR — falling through to a session."
    fi
  fi
  if [ -z "$over" ] && [ "$tstate" != "OVER" ]; then
    log "doc pre-gate: back within budget after compaction — the daemon fixed it itself, no session needed."
    rm -f "$DOCFIX" "$DOCFIX_TRIES" "$DOCFIX_HEAD"
    return 0
  fi

  # 3b. What is left needs judgement. Hand it to the next session — and count the attempt ONLY if a session has
  #     actually had a fair run since the last count, measured by HEAD moving (see the DOCFIX_HEAD note above:
  #     on a laptop that sleeps, cycle-counting false-parks over trims nobody ever attempted).
  local head_now head_last
  head_now="$(git -C "$REPO" rev-parse HEAD 2>/dev/null || echo unknown)"
  head_last="$(cat "$DOCFIX_HEAD" 2>/dev/null || true)"
  n="$(cat "$DOCFIX_TRIES" 2>/dev/null)"; case "$n" in ''|*[!0-9]*) n=0 ;; esac
  if [ -z "$head_last" ]; then
    # First time we have seen this overage: count it, and remember where HEAD was.
    n=$(( n + 1 )); echo "$head_now" > "$DOCFIX_HEAD" 2>/dev/null || true
    echo "$n" > "$DOCFIX_TRIES" 2>/dev/null || true
  elif [ "$head_last" = "$head_now" ]; then
    # No commit since the last counted attempt — the session was killed (lid close, usage cutoff, watchdog) or
    # did nothing. It has not had its chance, so it does not burn one.
    log "doc pre-gate: no commit since the last trim attempt — not counting it (a killed or empty session must not push this toward a park). Still at $n/$DOCFIX_MAX."
  else
    n=$(( n + 1 )); echo "$head_now" > "$DOCFIX_HEAD" 2>/dev/null || true
    echo "$n" > "$DOCFIX_TRIES" 2>/dev/null || true
  fi
  if [ "$DOCFIX_MAX" -gt 0 ] && [ "$n" -gt "$DOCFIX_MAX" ]; then
    rm -f "$DOCFIX_TRIES" "$DOCFIX" "$DOCFIX_HEAD"
    # W32.docfix-note — say which remedies ACTUALLY ran. This bullet used to assert "compact-plan.sh ran"
    # unconditionally, including on the branch that had just logged there is no compactor at $COMPACTOR.
    local _compactor_note
    if [ "$_compactor_ran" = 1 ]; then
      _compactor_note="compact-plan.sh ran (it can only shrink .maintenance/AUTONOMOUS_PLAN.md);"
    else
      _compactor_note="compact-plan.sh did NOT run — none is installed at $COMPACTOR, so the one mechanical remedy was never available. Installing it (ops/autonomous/daemon.sh does this) may be the whole fix;"
    fi
    park_run "documents over budget after $DOCFIX_MAX trim attempts" \
      "Archive Suite autonomous run PARKED — a document has been OVER its size budget for $DOCFIX_MAX
consecutive sessions and the trims did not bring it under. This is the document-SIZE guard: it measures bytes,
so it is not a build or a test failure. (It also says nothing either way about the code — this check runs
BEFORE the gate, so no build or suite has run at this point.)
OVER BUDGET: ${over:-per-session orientation total}
What has already been tried:
  * ${_compactor_note}
  * $DOCFIX_MAX sessions were given the trim as their one item and did not finish it.
That pattern usually means the BUDGET is wrong rather than the document — see the header of
ops/autonomous/context-budget.sh, which explains how each number was derived and what justifies raising one.
Reproduce (instant, pure shell):  ./ops/autonomous/context-budget.sh
Then restart it:  ./ops/autonomous/daemon.sh start"
    return 9
  fi
  _docfix_write REQUIRED "$over" "$out"
  log "doc pre-gate: handed the trim to the next session as its ONE item (attempt $n/$DOCFIX_MAX): ${over:-per-session orientation total}. Deferring the gate."
  return 11
}

# Health gate (WS7). Returns: 9 = RED/park (caller stops the loop); 10 = ran GREEN (this cycle's work);
# 0 = not due OR inconclusive-timeout-skip (caller continues to a normal session). last-gate persists across
# restarts; a missing/invalid sha fails OPEN (due now). Must be called only when no other engine is active.
# A GREEN gate retires any pending gate-fix request and its attempt count.
_gatefix_clear() {
  if [ -f "$GATEFIX" ] || [ -f "$GATEFIX_TRIES" ]; then
    log "gate fix: the gate is GREEN — the fix request is retired."
    rm -f "$GATEFIX" "$GATEFIX_TRIES" "$GATEFIX_HEAD" 2>/dev/null || true
  fi
}

# Hand a code RED to the next session (see $GATEFIX above). Returns 11 when handed over, 1 when the attempts are
# spent (the caller parks). Counts an attempt only when HEAD moved since the last count, as the doc pre-gate does:
# a session killed by a lid close or the usage window has not had its chance.
_gatefix_handoff() {
  [ "$GATEFIX_MAX" -gt 0 ] || return 1
  local head_now head_last n st cmd
  head_now="$(git -C "$REPO" rev-parse HEAD 2>/dev/null || echo unknown)"
  head_last="$(cat "$GATEFIX_HEAD" 2>/dev/null || true)"
  n="$(cat "$GATEFIX_TRIES" 2>/dev/null)"; case "$n" in ''|*[!0-9]*) n=0 ;; esac
  if [ -z "$head_last" ] || [ "$head_last" != "$head_now" ]; then
    n=$(( n + 1 )); echo "$n" > "$GATEFIX_TRIES" 2>/dev/null || true
    echo "$head_now" > "$GATEFIX_HEAD" 2>/dev/null || true
  else
    log "gate fix: no commit since the last fix attempt — not counting it. Still at $n/$GATEFIX_MAX."
  fi
  if [ "$n" -gt "$GATEFIX_MAX" ]; then return 1; fi
  {
    echo "GATE FIX — written by the daemon at $(date '+%F %T'). The health gate failed twice in a row."
    echo "ATTEMPT: $n of $GATEFIX_MAX (the run parks if a committed fix still leaves the gate red after the last)."
    echo "FAILED STEPS:${steps:- (unknown — read the log)}"
    for st in $steps; do
      cmd="$(grep -E "^[[:space:]]*step(_skippable)? $st " "$GATE_CMD" 2>/dev/null | head -1 | sed 's/^[[:space:]]*//')"
      echo "  $st: ${cmd:-(command not found in $GATE_CMD)}"
    done
    echo "FULL LOG: $glog"
    echo "---- the log's tail ----"
    tail -60 "$glog" 2>/dev/null
  } > "$GATEFIX.tmp" 2>/dev/null && mv -f "$GATEFIX.tmp" "$GATEFIX" 2>/dev/null || { rm -f "$GATEFIX.tmp"; return 1; }
  log "gate fix: handed the failing gate step(s) ($steps) to the next session as its ONE item (attempt $n/$GATEFIX_MAX) — not parking."
  return 11
}

health_gate() {
  [ "$GATE_EVERY" -gt 0 ] || return 0
  local last cnt cnt_h cnt_o
  last="$(cat "$GATE_STATE" 2>/dev/null)"
  if [ -n "$last" ] && git -C "$REPO" cat-file -e "$last^{commit}" 2>/dev/null; then
    # W32.fingerprint-primary — count against the ref the run's pushes actually advance. Counting
    # "$last..HEAD" meant the cadence tracked the PRIMARY's HEAD, which only the next session's `git pull`
    # moves; if that pull was ever blocked (a dirty primary makes `pull --rebase` refuse), the count stuck at
    # 0 and the periodic gate NEVER became due again while commits kept landing on origin/main — the
    # regression gate silently switching itself off, with no alarm anywhere.
    # Whichever ref is FURTHER AHEAD of the last green — same both-refs reasoning as the fingerprint. Using
    # HEAD alone froze the cadence at 0 whenever the primary could not pull (a dirty tree makes `pull --rebase`
    # refuse), so the periodic gate silently stopped becoming due while commits kept landing on origin/main.
    cnt_h="$(git -C "$REPO" rev-list --count "$last..HEAD" 2>/dev/null || echo 0)"
    cnt_o="$(git -C "$REPO" rev-list --count "$last..origin/main" 2>/dev/null || echo 0)"
    case "$cnt_h" in ''|*[!0-9]*) cnt_h=0 ;; esac
    case "$cnt_o" in ''|*[!0-9]*) cnt_o=0 ;; esac
    if [ "$cnt_o" -gt "$cnt_h" ]; then cnt="$cnt_o"; GATE_REF="origin/main"; else cnt="$cnt_h"; GATE_REF="HEAD"; fi
  else
    cnt="$GATE_EVERY"     # never gated, or a stale/invalid sha -> fail OPEN (run the gate now)
  fi
  case "$cnt" in ''|*[!0-9]*) cnt="$GATE_EVERY" ;; esac
  [ "$cnt" -ge "$GATE_EVERY" ] || return 0     # not due
  [ -x "$GATE_CMD" ] || { log "health gate: GATE_CMD not executable ($GATE_CMD) — skipping (fail-open)."; return 0; }
  log "health gate DUE ($cnt commits since last green) — running $GATE_CMD (build+test, may take minutes)…"
  _run_gate_once

  # TIMEOUT — inconclusive (a hang, not a proven regression), so do NOT park on one. But a PERSISTENT hang
  # (a stuck prompt, GATE_MAXRUN set below true build time) would silently re-run + waste GATE_MAXRUN every
  # cycle forever, so escalate: count consecutive timeouts and PARK + alert at $GATE_MAX_TIMEOUTS. (F2)
  if [ "$GATE_RC" -eq 2 ]; then
    local n; n="$(cat "$GATE_TO" 2>/dev/null)"; case "$n" in ''|*[!0-9]*) n=0 ;; esac; n=$(( n + 1 )); echo "$n" > "$GATE_TO" 2>/dev/null || true
    if [ "$n" -ge "$GATE_MAX_TIMEOUTS" ]; then
      rm -f "$GATE_TO" 2>/dev/null || true
      park_run "health gate hung x$n" \
        "Archive Suite autonomous run PARKED — the health gate TIMED OUT $n cycle(s) in a row (${GATE_MAXRUN}s cap). That's a hang, not a regression — likely a stuck build/prompt, or the cap is below true build time. Needs you: run ./ops/autonomous/health-gate.sh to see where it wedges. Last tail:
$(printf '%s' "$(cat "$glog" 2>/dev/null)" | tail -20)"
      return 9
    fi
    log "health gate TIMED OUT after ${GATE_MAXRUN}s (${n}/${GATE_MAX_TIMEOUTS}) — killed + SKIPPED (inconclusive). Check $glog."
    return 0
  fi
  rm -f "$GATE_TO" 2>/dev/null || true     # a conclusive result (green/red) resets the timeout streak

  if [ "$GATE_RC" -eq 0 ]; then
    git -C "$REPO" rev-parse "$(_gate_tip)" > "$GATE_STATE" 2>/dev/null || true
    log "health gate GREEN @ $(git -C "$REPO" rev-parse --short "$(_gate_tip)" 2>/dev/null)."
    _gatefix_clear
    return 10
  fi

  # RED — RETRY ONCE before parking (F1). A real compounding regression is deterministic and fails the retry
  # too; a flaky XCTest / transient xcodebuild-infra blip ("Lost connection to test manager", a one-off
  # xcodegen hiccup) passes it. Retrying strictly cuts false-parks without hiding a real regression.
  # The retry re-runs only the steps that failed (efficiency plan round 2): the others passed at this tip a
  # minute ago, and on 5 Oct five RED gates and full re-runs held the lock ~260 min. No verdict line = run all.
  local first_red
  first_red="$(grep -m1 '^HEALTH GATE: RED' "$glog" 2>/dev/null | sed 's/^HEALTH GATE: RED[^A-Za-z0-9]*//' | tr -s ' ' | sed 's/^ *//; s/ *$//')"
  log "health gate RED — retrying ONCE before parking, ${first_red:+only the failing step(s): $first_red }(guards against a flaky test / transient xcodebuild error)…"
  _run_gate_once "$first_red"
  if [ "$GATE_RC" -eq 0 ]; then
    git -C "$REPO" rev-parse "$(_gate_tip)" > "$GATE_STATE" 2>/dev/null || true
    log "health gate GREEN on retry — the first failure was transient (not parking)."
    _gatefix_clear
    return 10
  fi
  if [ "$GATE_RC" -eq 2 ]; then
    log "health gate timed out on retry — SKIPPING (inconclusive, not parking)."; return 0
  fi
  # WHICH step failed decides what the owner should go and DO — and the gate already says so, in a line this
  # note never read. health-gate.sh publishes "HEALTH GATE: RED —<steps>" (its $fails list) and THEN prints
  # each FAILING step's own tail (up to 40 lines apiece, under a "===== <step> (rc=N) =====" banner), so the
  # `tail -25` below generally cannot contain that verdict: it is structurally unreliable for naming the step.
  # ⚠️ Until 2026-08-08 that trailing text was the tail of a SHARED transcript — i.e. of whichever step ran
  # LAST, typically a passing one — so the 00:44 park on `tag-vocabulary` quoted "36 passed, 0 failed" here
  # under the heading "failing output". Fixed in health-gate.sh (`W26.gatepath`); the $diag line below, which
  # names the steps, was already correct and is still the part to trust.
  # On 2026-08-06 that is exactly how a park whose ONLY failing step was `context-budget` — one execution plan
  # 110% over its size budget, with reader/notes/processor-build/coherence/tracker-sync/gui-vm ALL GREEN —
  # reached the owner as "a reproducible build/test regression" on "a broken tree", and cost him a hunt for a
  # bug that did not exist. Name the step, and do not assert a cause the gate did not report.
  local vline steps has_code=0 doc_list="" diag over healed=""
  _classify_red        # sets vline/steps/has_code/doc_list from $glog (declared here, assigned there)

  # SELF-HEAL a DOCUMENT-ONLY red before parking (owner, 2026-08-10: "We don't want it to park when it hits
  # the budget cap. We want it to fix itself"). A document RED is not a regression — it is a file that grew,
  # and the daemon already owns the tool that shrinks it. Parking asked the owner to hand-run a compactor the
  # daemon calls every cycle anyway, and on 2026-08-06 that park cost him a hunt for a bug that did not exist.
  # ⛔ CODE reds are NOT self-healed, ever: a build/test failure is exactly what parking is for.
  # Safe here for the same reason the between-cycles call is: health_gate() runs only when no engine is
  # active (see this function's contract above), so this cannot race a session's Session Log append.
  if [ "$has_code" = 0 ] && [ -n "$doc_list" ] && [ "$GATE_SELFHEAL" = 1 ]; then
    # Guard the WHOLE attempt on an executable compactor: with none, a third gate run could not possibly
    # differ from the two that just failed, so spending GATE_MAXRUN on it would be pure waste.
    if [ -x "$COMPACTOR" ]; then
      log "health gate RED on DOCUMENT step(s) only ($doc_list) — attempting SELF-REPAIR (compact-plan) before parking…"
      "$COMPACTOR" "$REPO" >>"$LOG" 2>&1 \
        || log "self-repair: compact-plan aborted a pass (rc=$?) — detail just above in this log."
      _run_gate_once "$steps"
      if [ "$GATE_RC" -eq 0 ]; then
        git -C "$REPO" rev-parse "$(_gate_tip)" > "$GATE_STATE" 2>/dev/null || true
        log "health gate GREEN after SELF-REPAIR — a document was over budget and the daemon fixed it itself (not parking)."
        _gatefix_clear
        return 10
      fi
      if [ "$GATE_RC" -eq 2 ]; then
        log "self-repair gate run TIMED OUT — SKIPPING (inconclusive, not parking)."; return 0
      fi
      # Still RED. Re-classify from the NEW $glog: the failing set can differ now (compaction may have fixed
      # the plan while a DIFFERENT document is over), and parking on the stale verdict would name the wrong
      # file — the same misreport class as the 2026-08-06 incident.
      healed=" (self-repair attempted: compact-plan ran, the gate was still RED afterwards)"
      _classify_red
      log "health gate STILL RED after self-repair ($steps) — parking."
    else
      log "health gate RED on DOCUMENT step(s) only ($doc_list), but no compactor at $COMPACTOR — cannot self-repair; parking."
    fi
  fi

  # A CODE red (or one whose step is unknown) goes to a fix session before it may park (GATEFIX, above).
  if [ "$has_code" = 1 ] || [ -z "$doc_list" ]; then
    _gatefix_handoff; local gf=$?
    [ "$gf" = 11 ] && return 11
    healed="${healed} ($GATEFIX_MAX fix sessions committed changes and the gate is still red)"
    rm -f "$GATEFIX" "$GATEFIX_TRIES" "$GATEFIX_HEAD" 2>/dev/null || true
  fi

  if [ "$has_code" = 1 ]; then
    # Mixed RED counts as CODE (the conservative reading), but still say the doc step failed too.
    diag="FAILED STEP(S): $steps — a reproducible build/test regression the per-change reviews missed. The daemon stopped so it doesn't pile more commits on a broken tree.${doc_list:+
  Also failing (document-size / tracker, not code): $doc_list}"
  elif [ -n "$doc_list" ]; then
    over="$(grep -m1 'OVER budget:' "$glog" 2>/dev/null)"
    diag="FAILED STEP(S): $doc_list — and NOTHING IS WRONG WITH THE CODE: every build and test suite in this gate PASSED. These steps guard DOCUMENT SIZE and tracker coherence, so this is a document edit, not a bug hunt.${over:+
  $over}
  Remedy: see the header of ops/autonomous/context-budget.sh — fix the DOCUMENT, not the budget. For an
  execution plan that has SHIPPED, delete it (git keeps the history); for one still in flight, tombstone the
  sections whose work has shipped. Raising a budget needs a reason recorded in the commit."
  else
    diag="the gate exited nonzero but printed no 'HEALTH GATE: RED' verdict line, so the failing step is UNKNOWN — read $glog in full before assuming a code regression."
  fi
  park_run "health gate RED (x2)${steps:+ — $steps}${healed:+ — self-repair failed}" \
    "Archive Suite autonomous run PARKED — the periodic HEALTH GATE failed TWICE in a row.$healed
$diag
Reproduce: ./ops/autonomous/health-gate.sh   ·   full gate output: $glog
Then restart it: ./ops/autonomous/daemon.sh start
Gate verdict + tail:
${vline:-(no 'HEALTH GATE: RED' line in $glog)}
$(printf '%s' "$(cat "$glog" 2>/dev/null)" | tail -25)"
  return 9
}

# Housekeeping — GC the daemon's OWN spent worktrees + branches so they don't pile up for the owner.
# Runs in the daemon loop BETWEEN sessions. SAFETY is structural, in layers (this survived an adversarial
# Tier-2 review — see ops/autonomous/README.md "housekeeping"):
#   * NO --force, EVER. Plain `git worktree remove` makes git itself REFUSE any worktree with uncommitted or
#     untracked content. So housekeeping CANNOT destroy unpushed/in-progress work — not a maintainer's, not a
#     watchdog-killed session's, not a live build's. A dirty/in-use worktree is SKIPPED and logged; it does
#     NOT treat "merged" as "safe to blow away". (This is why the review's data-loss + race findings don't
#     bite: the dangerous cases are all dirty or in-use, and git refuses to remove those.)
#   * MERGED-ONLY: only touch a wt/ ref whose tip is an ANCESTOR of origin/main — its commits are provably
#     pushed, so branch -D drops nothing reachable and worktree removal loses no committed work.
#   * SCOPE: both phases now cover ALL "wt/*" refs (any slug). This is deliberate — sessions don't reliably
#     follow the wt/autonomous-$stamp template (they improvise slugs like wt/notes-w3s1-…), so a namespace
#     narrower than "wt/*" strands the improvised-slug worktrees' build/DD, which piles up unbounded over a
#     multi-day run (the disk-guard self-heal calls THIS function, so a narrow scope can't reclaim what it
#     leaked). Widening is safe because a worktree is only removed when it is BOTH provably-pushed (merged
#     gate, below) AND clean (plain remove, above) — i.e. genuinely finished, nothing to lose. Any in-progress
#     worktree is skipped: an unpushed one fails the merged gate; a dirty one is refused by the plain remove.
#     The one behavioural cost of widening past "wt/autonomous*": a *fully-pushed, fully-clean* interactive
#     worktree an owner kept around (e.g. just to rebuild in) can be GC'd between sessions — zero data loss
#     (its branch ref survives; re-add + rebuild to get it back), just a convenience they'd re-create.
#     BRANCH deletion (Phase 2) also covers all merged "wt/*"; git refuses to delete a branch checked out in
#     any worktree (an active worktree, yours or the daemon's, is protected) and the merged gate = zero loss.
#   * PURELY LOCAL: no `git fetch` (the session's `push … HEAD:main` already advanced the shared
#     refs/remotes/origin/main the primary checkout sees) — so this can never hang the loop on a dead network.
#   * NEVER the primary checkout ($REPO); every step best-effort (|| true / 2>/dev/null) — no `set -e`, so a
#     failing git call can't abort the daemon loop.
housekeeping() {
  local coordinator="${CLAIMS_CMD:-${REPO:-}/ops/autonomous/worker-state.py}"
  if [ -f "$coordinator" ] && [ "${AUTONOMOUS_COORDINATED_UPKEEP:-}" != 1 ]; then
    local coord_state="${STATE:-${AUTONOMOUS_STATE:-$HOME/.local/state/archive-autonomous}}"
    # Hold coordination.lock across the entire GC, not just a racy idle check.
    REPO="$REPO" STATE="$coord_state" LOG="${LOG:-/dev/null}" \
      python3 "$coordinator" --state "$coord_state" --repo "$REPO" idle -- \
      bash -c 'log(){ printf "%s\n" "$*" >> "$LOG"; }; eval "$1"; housekeeping' _ "$(declare -f housekeeping)"
    local coord_rc=$?
    [ "$coord_rc" = 4 ] && { log "housekeeping: worker in flight — deferred"; return 0; }
    return "$coord_rc"
  fi
  cd "$REPO" 2>/dev/null || return 0
  git rev-parse --verify --quiet origin/main >/dev/null 2>&1 || return 0   # no ref yet -> nothing to compare
  git worktree prune 2>/dev/null || true                                   # drop admin entries for gone dirs
  local dir ref br removed=0 skipped=0 delbr=0 left=""
  # Phase 1: remove SPENT worktrees with a PLAIN remove (never --force) — git refuses if there is any
  # uncommitted/untracked content, which is exactly the safety we want. Must precede branch deletion (git
  # won't delete a branch still checked out in a worktree).
  while IFS=$'\t' read -r dir ref; do
    [ -n "$dir" ] || continue
    [ "$dir" = "$REPO" ] && continue                                       # never the primary checkout
    case "$(basename "$dir")" in slot-[1-9]*) continue ;; esac             # W35.warm-dd: persistent per-slot warm tree
    case "$ref" in refs/heads/wt/*|refs/heads/codex/*) ;; *) continue ;; esac  # wt/* and codex/* (see SCOPE)
    git merge-base --is-ancestor "$ref" origin/main 2>/dev/null || continue # only provably-pushed work
    if git worktree remove "$dir" 2>/dev/null; then removed=$((removed+1)); else skipped=$((skipped+1)); left="$left $dir"; fi
  done < <(git worktree list --porcelain \
             | awk '/^worktree /{w=substr($0,10)} /^branch /{print w"\t"substr($0,8)}')
  git worktree prune 2>/dev/null || true
  # Phase 2: delete ALL merged wt/* branches (any slug the sessions used). Safe: no working tree involved,
  # git refuses to delete a branch still checked out anywhere (so an active worktree — a dirty one skipped
  # above, YOUR interactive one, or the running session's — keeps its branch), and plain -d retains
  # a branch if local main still lags origin/main; a later idle pass can retry after fast-forward.
  while read -r br; do
    [ -n "$br" ] || continue
    case "$br" in wt/*|codex/*) ;; *) continue ;; esac
    git merge-base --is-ancestor "$br" origin/main 2>/dev/null || continue
    git branch -d "$br" 2>/dev/null && delbr=$((delbr+1))
  done < <(git for-each-ref --format='%(refname:short)' refs/heads/wt/ refs/heads/codex/ 2>/dev/null)
  [ $((removed + delbr)) -gt 0 ] && log "housekeeping: GC'd $removed spent worktree(s), $delbr merged branch(es)"
  # Logged only when the SET of refused worktrees changes (2026-09-28): the same line was 1,341 of daemon.log's
  # lines (21%) between 8 Jul and 13 Aug, repeating an unchanged list every cycle. Keyed on the list, not the
  # count, so a new dirty worktree replacing an old one is still reported.
  local hk_last="${STATE:+$STATE/housekeeping.skipped}" prev=""
  [ -n "$hk_last" ] && prev="$(cat "$hk_last" 2>/dev/null)"
  if [ "$left" != "$prev" ]; then
    [ "$skipped" -gt 0 ] && log "housekeeping: left $skipped merged-but-dirty/in-use worktree(s) for manual review:$left"
    [ -n "$hk_last" ] && printf '%s' "$left" > "$hk_last" 2>/dev/null
  fi
  return 0
}

# Claims live in the coordinator state, while CLI artifacts belong to a worker.
claims_release() {
  [ "$CLAIM_INSPECTION" = 0 ] || return 9
  [ -n "$CLAIM_TAG" ] || return 0
  python3 "$CLAIMS_CMD" --state "$STATE" --repo "$REPO" --plan "$PLAN" --stale "$STALE" \
    release "$CLAIM_TAG" "$CLAIM_TOKEN" >> "$LOG" 2>&1
  local claim_release_rc=$?
  if [ "$claim_release_rc" != 0 ]; then
    log "claim release refused (rc=$claim_release_rc); claim preserved for inspection: $CLAIM_TAG"
    [ "$claim_release_rc" = 4 ] && return 0
    CLAIM_INSPECTION=1
    park_run "worker claim inspection required" "Worker $WORKER_ID could not safely release $CLAIM_TAG. Its claim and worktree are preserved; inspect daemon.log and claims/ before restarting."
    return 9
  fi
  CLAIM_TAG=""; CLAIM_TOKEN=""
}

claims_launch() {
  if [ -n "$CLAIM_TAG" ]; then
    [ "$WORKER_CHILD" != 1 ] || export AUTONOMOUS_START_STAGGER=1
    exec python3 "$CLAIMS_CMD" --state "$STATE" --repo "$REPO" --plan "$PLAN" --stale "$STALE" \
      session "$CLAIM_TAG" "$CLAIM_TOKEN" -- "$@"
  else
    exec "$@"
  fi
}

claims_prompt() {
  [ "$AGENT" = codex ] && cat "$CODEX_PREAMBLE"
  if [ -n "$CLAIM_TAG" ]; then
    printf '\nSUPERVISOR ASSIGNMENT (W35.claims), OVERRIDES ALL PICK/CONTINUE INSTRUCTIONS BELOW: Your ONE item is %s, already claimed for %s.\n' "$CLAIM_TAG" "$WORKER_ID"
    printf 'Skip STEP 2 selection and STEP 2.0 cadence: do only the assigned item, even if the resolver hides it as claimed. Do not reconcile into another item or follow owner-pending next-item instruction. If already done or blocked, record and stop.\n'
    [ "$CLAIM_TAG" = review ] && printf 'For the assigned paced review, run STEP 2.0 to obtain its UNIT/PATHS and perform that review only.\n'
    printf 'Use the locked helper for all shared plan edits: bash %q %q complete TAG SHA RESULT (or log/report TEXT; file new work with add TAG AFTER-TAG TEXT, same tag, lane and uses as its SUITE_TODO entry).\n' "$REPO/ops/autonomous/plan-edit.sh" "$PLAN"
    printf 'Owner-pending: use block TAG TAG-owner-ok QUESTION; it locks the queue dependency and HOLD gate together, then report TEXT and mirror SUITE_TODO. complete sets RUN STATUS when the queue is empty.\n'
    printf 'Under Codex, escalate the process-inspecting claim helper outside the sandbox.\n'
    printf 'After isolation, register your worktree: python3 %q --state %q --repo %q worktree %q %q "$PWD"\n' "$CLAIMS_CMD" "$STATE" "$REPO" "$CLAIM_TAG" "$CLAIM_TOKEN"
  fi
  cat "$PROMPT"
}

# SECURITY REMINDER (owner: TOP PRIORITY) — on ANY daemon exit, if the taskport debugger authorization is
# still password-free ('allow'), loudly remind the owner to REVERT it: daemon.log + a visible Desktop file +
# a macOS notification (best-effort). Fires once; no-op once taskport is back to authenticate-user.
_reminded=0
remind_revert_taskport() {
  [ "$_reminded" = 1 ] && return; _reminded=1
  security authorizationdb read system.privilege.taskport 2>/dev/null | grep -q '<string>allow</string>' || return
  local bk="$STATE/taskport-rule.backup.plist"
  local m="Autonomous run has EXITED but taskport debugger auth is STILL 'allow' (password-free). REVERT it:  sudo security authorizationdb write system.privilege.taskport < $bk"
  log "!!!!!!!!!!!! SECURITY REMINDER: $m"
  notify "Archive Suite: REVERT security setting" "$m"   # WS6 — an away owner must hear about a standing exposure
  { echo "[$(date '+%F %T')] Archive Suite autonomous run exited."; echo; echo "$m"; } > "$HOME/Desktop/REVERT-TASKPORT-SECURITY.txt" 2>/dev/null || true
  osascript -e 'display notification "taskport auth is still password-free — REVERT it (see REVERT-TASKPORT-SECURITY.txt on your Desktop)." with title "Archive Suite: revert security setting" sound name "Basso"' >/dev/null 2>&1 || true
}

# SOURCE GUARD (placed HERE, above the traps): everything above is config + function definitions, safe to
# source. Everything BELOW has side effects — it installs process traps, scrubs the env, spawns caffeinate,
# and runs the loop (which launches `claude -p`). If this file is SOURCED rather than executed (e.g. a
# maintainer `. archive-suite-autonomous.sh` to inspect $DENY/$ALLOW), stop here: do NOT install a
# `trap 'exit 0'` in their interactive shell or fork a budget-spending run. (Dogfooded — sourcing-to-inspect
# spent budget on 2026-07-17; the traps-in-your-shell footgun is why the guard sits before the traps.)
if [ "${BASH_SOURCE[0]}" != "${0}" ]; then
  echo "archive-suite-autonomous.sh sourced, not executed — config + functions loaded; daemon NOT started." >&2
  return 0 2>/dev/null || exit 0
fi

# Parallel mode is opt-in; the installed supervisor owns children and global upkeep.
# exec preserves the installed daemon's command line for start/stop/status discovery.
case "$MAX_WORKERS" in 1|2) ;; 3) [ "$AGENT" = claude ] || { echo "AUTONOMOUS_MAX_WORKERS=3 is for the Claude lane alone" >&2; exit 2; } ;;
  *) echo "AUTONOMOUS_MAX_WORKERS must be 1, 2 or 3 per lane" >&2; exit 2 ;; esac
if [ "$WORKER_CHILD" != 1 ] && [ "$UPKEEP_ONLY" != 1 ] && { [ "$AGENT" = both ] || [ "$MAX_WORKERS" -gt 1 ]; }; then
  exec python3 "$REPO/ops/autonomous/worker-supervisor.py" --repo "$REPO" --state "$STATE" --plan "$PLAN" \
    --script "$0" --agent "$AGENT" --workers "$MAX_WORKERS"
fi

# ---- Startup side effects (W32.source-guard) ---------------------------------------------------------
# These three used to sit up in the config block, ABOVE the guard, which made the guard's own promise
# ("everything above is config + function definitions, safe to source") false: sourcing the file to read
# $DENY/$ALLOW created directories, pulled the operator's alert credential into the interactive shell, and
# WIPED a live run's idle clock + attempt streak. They belong here, where "the daemon is really starting" is
# established. Order matters: $STATE must exist before anything writes into it.
mkdir -p "$STATE" "$WORKER_STATE"
if [ "$WORKER_CHILD" = 1 ] && [ -r "$WORKER_STATE/next-delay" ]; then
  _previous_backoff="$(cat "$WORKER_STATE/next-delay")"
  case "$_previous_backoff" in
    ''|*[!0-9]*) ;;
    *) [ "$_previous_backoff" -le "$MAXBACKOFF" ] && BACKOFF="$_previous_backoff" ;;
  esac
fi
if [ "$WORKER_CHILD" != 1 ] && [ "$UPKEEP_ONLY" != 1 ] && [ "$WORKER_STATE" != "$STATE" ] && [ "$WORKER_ID" = worker-1 ]; then
  if [ -f "$STATE/engine.lock" ] && [ ! -L "$STATE/engine.lock" ]; then
    _legacy_age=$(( $(date +%s) - $(stat -f %m "$STATE/engine.lock" 2>/dev/null || echo 0) ))
    [ "$_legacy_age" -ge "$STALE" ] || { echo "serial engine still active — refusing state migration" >&2; exit 2; }
  fi
  # Root paths remain the single-worker status view. Preserve old serial artifacts.
  for artifact in engine.lock last-session.log last-session.txt session-killed; do
    if [ -e "$STATE/$artifact" ] && [ ! -L "$STATE/$artifact" ]; then
      mv "$STATE/$artifact" "$STATE/$artifact.pre-workers-$(date +%s)-$$"
    fi
    ln -sfn "$WORKER_STATE/$artifact" "$STATE/$artifact"
  done
fi
# Alert config, sourced WITHOUT `set -a` — see the rationale block above notify(): $STATE/env is the CHILD's
# environment, $STATE/alert.env is the daemon's, and the credential must never reach a session.
[ -f "$STATE/alert.env" ] && . "$STATE/alert.env"
# Every park counter, per the rationale above $IDLE_SINCE. W32.restart-counters: $GATE_TO and the two
# doc-budget files were added later and never got this treatment, so they outlived the daemon that wrote
# them — a single earlier gate timeout sitting at 1 on disk (it is cleared only by a CONCLUSIVE gate, so it
# can persist for weeks across restarts) made the next run park on its FIRST timeout instead of its second,
# and a doc-budget count of 3 parked a restarted run as soon as HEAD moved. An owner restart buys a full
# window for ALL of them or the invariant is not an invariant.
if [ "$WORKER_CHILD" != 1 ] && [ "$UPKEEP_ONLY" != 1 ]; then
  rm -f "$IDLE_SINCE" "$NOCOMPLETE" "$GATE_TO" "$DOCFIX_TRIES" "$DOCFIX_HEAD" "$GATEFIX_TRIES" "$GATEFIX_HEAD" 2>/dev/null || true
fi

# ---- WHY the daemon used to vanish without a trace (added 2026-07-29) --------------------------------
# Only the NORMAL loop exit logged "=== daemon down ===" (bottom of file). `trap 'exit 0' TERM INT` exited
# immediately, so a SIGTERM logged NOTHING — and SIGTERM is what launchd sends on `bootout`, logout and
# shutdown, i.e. what effectively happens when this laptop's lid closes. The daemon just disappeared
# mid-cycle, which on inspection is indistinguishable from a crash; on 2026-07-29 that cost real diagnosis
# time and produced a wrong "reproducible code failure" conclusion. Now every TRAPPABLE exit says why.
#
# HARD LIMIT, and it is itself diagnostic: SIGKILL, an OOM kill and a power cut CANNOT be trapped, so they
# still produce no line. Therefore — "daemon up" with NO matching "daemon down" means a hard kill, which on
# a personal laptop is almost always the lid closing or power loss, NOT a defect. A `reason:` line that says
# SIGTERM likewise means an orderly system stop. Only "fell out of the main loop" is the daemon's own doing.
_DAEMON_STARTED=$SECONDS
_EXIT_REASON="fell out of the main loop (rc 9 — RUN STATUS: COMPLETE, or parked)"

_log_exit() {
  local st=$?                      # MUST be the first statement — any command clobbers $?
  local up=$(( SECONDS - _DAEMON_STARTED ))
  local sess="no"
  [ -f "$LOCK" ] && sess="YES (engine.lock present — a resume session was in flight and may leave it stale)"
  log "=== daemon down (pid $$) — reason: ${_EXIT_REASON} | status=${st} | uptime=${up}s | session-in-flight=${sess} ==="
  [ "$SESSION_REAPED" = 1 ] && claims_release  # otherwise retain launch-in-flight claim
  [ "$WORKER_CHILD" = 1 ] || remind_revert_taskport         # preserve the pre-existing EXIT behaviour (WS6 security reminder)
}
trap _log_exit EXIT
# Each signal records WHY before exiting. Keep `exit 0` (launchd KeepAlive semantics unchanged).
trap '_EXIT_REASON="SIGTERM — launchd bootout/stop, logout, shutdown, or the laptop lid closing"; exit 0' TERM
trap '_EXIT_REASON="SIGINT — Ctrl-C / interactive interrupt"; exit 0' INT
trap '_EXIT_REASON="SIGHUP — controlling terminal closed / login session ended"; exit 0' HUP

# Children must be INDEPENDENT claude sessions, not NESTED. When this daemon is armed from an interactive
# Claude session it inherits CLAUDECODE / CLAUDE_CODE_* / CLAUDE_EFFORT etc., and a child `claude -p` would
# refuse to launch ("cannot be launched inside another Claude Code session"). The daemon needs none of them,
# so scrub every CLAUDE* var from this process; children then inherit a clean env. (Keeps OCR_KEY etc.)
for _v in $(env | sed -n 's/^\(CLAUDE[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$_v"; done
# The same for codex: a daemon started from a shell inside a Codex session inherits CODEX_SANDBOX*,
# CODEX_THREAD_ID and the like, which would make a child `codex exec` think it is nested in that session's
# sandbox. CODEX_HOME is kept: it says where the login and the session logs live.
for _v in $(env | sed -n 's/^\(CODEX[A-Za-z0-9_]*\)=.*/\1/p'); do [ "$_v" = CODEX_HOME ] || unset "$_v"; done

# Keep the machine awake for the daemon's whole lifetime. -d (prevent DISPLAY sleep) is essential, not just
# -i: even on AC (where the system won't idle-sleep), once the display sleeps macOS drops its "prevent sleep
# while display is on" assertion and the machine darkwakes/sleeps anyway — this cost a ~5h overnight stall
# on 2026-07-12 (display slept 03:27 → 5h gap). -di holds the display on and keeps the whole machine up.
if [ "$WORKER_CHILD" != 1 ] && [ "$UPKEEP_ONLY" != 1 ]; then caffeinate -di -w "$$" & fi

log "=== daemon up (pid $$, agent $AGENT$( [ "$AGENT" = codex ] && echo " ($CODEX_MODEL, effort $CODEX_EFFORT)" || echo " ($SESSION_MODEL, effort $EFFORT)"), interval ${INTERVAL}s$( [ "$AGENT" = claude ] && echo ", budget \$$BUDGET")) ==="

# W27.parkstick — retire the previous park's Desktop note. `park_run` writes
# ~/Desktop/ARCHIVE-SUITE-RUN-PARKED.txt and, until now, a repo-wide grep found ONE writer and NO remover, so
# `status-digest.sh` kept printing "It parked and left you a note … then restart it" for as long as the file
# existed — i.e. `daemon.sh status` went on asking the owner to restart a daemon that was already running, and
# the ask outlived its cause by however long it took him to notice and delete the file by hand. A run reaching
# this line IS the event that retires the note: the restart it asks for has happened. Deleted rather than
# archived because `daemon.log` already holds every park message durably, and park_run rewrites the file the
# moment we park again — so nothing is lost and the bullet becomes true-by-construction.
if [ "$WORKER_CHILD" != 1 ] && [ "$UPKEEP_ONLY" != 1 ]; then rm -f "$HOME/Desktop/ARCHIVE-SUITE-RUN-PARKED.txt" 2>/dev/null || true; fi

# ---- Health watchdog (Layers 1+2) — see the HB_* config block above for the full rationale. ----
# Print pid $1 and every descendant pid. macOS `ps` has no recursive ppid filter, so snapshot the whole
# pid/ppid table once and BFS it. Purely local, best-effort (a dead pid just yields nothing).
_descendants() {
  local root="$1" map frontier all next p k kids
  map="$(ps -axo pid=,ppid= 2>/dev/null)"
  frontier="$root"; all="$root"
  while [ -n "$frontier" ]; do
    next=""
    for p in $frontier; do
      kids="$(printf '%s\n' "$map" | awk -v pp="$p" '$2==pp{print $1}')"
      for k in $kids; do
        case " $all " in *" $k "*) ;; *) all="$all $k"; next="$next $k" ;; esac
      done
    done
    frontier="$next"
  done
  printf '%s\n' $all
}

# Kill pid $1 AND its whole descendant tree (so a runaway build/git child isn't orphaned when claude dies).
# Snapshots the tree UP FRONT (once claude dies its children reparent to init and drop off _descendants), TERMs
# all now, and schedules a DETACHED KILL backstop that survives this daemon's own cleanup of the watchdog — so
# there is no race between "main reaps the watchdog" and "the KILL lands". Returns immediately.
_terminate_tree() {
  local root="$1" victims p
  kill -0 "$root" 2>/dev/null || return 0        # never fire on a stale/reused pid (orphaned-watchdog guard)
  victims="$(_descendants "$root")"
  if [ -n "$CLAIM_TAG" ] && [ -n "$victims" ]; then
    # Pin even descendants that made their own OS session before TERM can reparent
    # them. Their birth identities keep cleanup off still-running tools.
    python3 "$CLAIMS_CMD" --state "$STATE" --repo "$REPO" --stale "$STALE" \
      protect "$CLAIM_TAG" "$CLAIM_TOKEN" $victims >> "$LOG" 2>&1 \
      || log "claim: termination victims not confirmed; preserving claim for inspection after watchdog termination"
  fi
  for p in $victims; do kill -TERM "$p" 2>/dev/null; done
  ( sleep 8; for p in $victims; do kill -KILL "$p" 2>/dev/null; done ) &
}

# Integer sum of %CPU across pid $1's process tree. macOS `ps %cpu` is a decaying average over recent real
# time, so a tree quiet for HB_STALL decays toward 0 while a live build/test stays high.
# W32.tree-cpu — accumulate as a FLOAT and truncate ONCE, at the end. This used to round to an integer on
# every iteration, discarding each process's fractional part, so the error grew with the process count and a
# tree of sub-1% processes summed to exactly 0: six at 0.9% gave 0 rather than 5 (measured). Against
# HB_CPU=3 that turns a working tree into an "idle" one, so the watchdog's spare-it branch never fires and a
# healthy session is killed after HB_IDLE_N polls — the false-kill the two-signal design exists to avoid.
_tree_cpu() {
  local p cpu total=0
  for p in $(_descendants "$1"); do
    cpu="$(ps -o %cpu= -p "$p" 2>/dev/null | tr -d ' ')"
    case "$cpu" in ''|*[!0-9.]*) continue ;; esac
    total="$(awk -v t="$total" -v c="$cpu" 'BEGIN{printf "%.2f", t + c}')"
  done
  awk -v t="$total" 'BEGIN{printf "%d\n", t}'
}

# Meaningful log bytes = size of the stream-json log EXCLUDING rate_limit_event lines, so a rate-limit spin
# (log growing with only throttle notices) does NOT register as progress. Anchored to the "type":"..." key
# (not a bare substring) so a tool_result that merely CONTAINS the text "rate_limit_event" isn't dropped.
_meaningful_bytes() {
  grep -v '"type":"rate_limit_event"' "$1" 2>/dev/null | wc -c | tr -d ' '
}

# True if any DESCENDANT of pid $1 (not $1 itself) is a `claude` process = a running subagent/Workflow child.
# A subagent's own work does NOT stream into the parent's log and may sit at ~0% CPU (blocked on the API), so
# its mere presence is an independent liveness signal. Matches a lowercase "/claude" path component (the CLI
# lives under ~/.local/.../claude); the repo path is ~/Claude (capital C), so built apps under it (e.g.
# ArchiveNotes.app) are NOT matched.
_has_claude_descendant() {
  local p comm
  for p in $(_descendants "$1"); do
    [ "$p" = "$1" ] && continue
    comm="$(ps -o comm= -p "$p" 2>/dev/null)"
    case "$comm" in */claude|*/claude/*) return 0 ;; esac
  done
  return 1
}

# Monitor claude pid $1 and TERM/KILL it when the session is wedged or a single tool has run away. Args:
#   $1=cpid  $2=stream-json logfile  $3=baseline meaningful-byte count at launch.
# Globals: HB_POLL HB_STALL HB_HARD HB_CPU LOG. Returns when cpid dies (0) or after it issues a kill.
# Codex liveness (2026-10-04 review): `codex exec --json` emits no token deltas, and codex runs its subagents
# inside its own process, so neither the event stream nor a `claude` child shows a codex session that is
# thinking or delegating. Its rollout files do grow meanwhile. True if any rollout under $CODEX_SESSIONS that was
# CREATED after this session started ($1, epoch) was written in the last HB_STALL seconds — the session's own
# rollout, or one a subagent started. Birth time, not mtime, keeps the owner's older interactive sessions out.
_codex_alive() {
  local start="$1" now f m b
  now="$(date +%s)"
  while IFS= read -r f; do
    read -r m b < <(stat -f '%m %B' "$f" 2>/dev/null) || continue
    [ "${b:-0}" -ge "$start" ] && [ $(( now - ${m:-0} )) -lt "$HB_STALL" ] && return 0
  done < <(find "$CODEX_SESSIONS" -name 'rollout-*.jsonl' -mmin -$(( HB_STALL / 60 + 1 )) 2>/dev/null)
  return 1
}

health_watchdog() {
  local cpid="$1" logf="$2" last="$3" started="${4:-}"
  local quiet_since=0 now sz quiet busy idle_streak=0
  case "$last" in ''|*[!0-9]*) last=0 ;; esac
  while kill -0 "$cpid" 2>/dev/null; do
    sleep "$HB_POLL"
    sz="$(_meaningful_bytes "$logf")"
    case "$sz" in ''|*[!0-9]*) sz="$last" ;; esac
    if [ "$sz" -gt "$last" ]; then last="$sz"; quiet_since=0; idle_streak=0; continue; fi  # L1: real event -> alive
    now="$(date +%s)"
    [ "$quiet_since" = 0 ] && quiet_since="$now"
    quiet=$(( now - quiet_since ))
    [ "$quiet" -lt "$HB_STALL" ] && continue                     # not quiet long enough to judge yet
    # A waiting tool publishes a fresh, birth-validated descendant heartbeat.
    # Verify the competing owner is still live; a stale file never spares a wedge.
    if [ -f "$HEAVY_CMD" ] && python3 "$HEAVY_CMD" --state "$HEAVY_STATE" waiting "$cpid"; then
      quiet_since=0; idle_streak=0; continue
    fi
    # L2 — quiet >= HB_STALL. Spare if the session is still doing real work by EITHER signal:
    if _has_claude_descendant "$cpid"; then idle_streak=0; continue; fi      # (a) active subagent/Workflow child
    if [ "$AGENT" = codex ] && [ -n "$started" ] && _codex_alive "$started"; then idle_streak=0; continue; fi  # (a') codex rollout growing
    busy="$(_tree_cpu "$cpid")"; case "$busy" in ''|*[!0-9]*) busy=0 ;; esac
    if [ "$busy" -gt "$HB_CPU" ]; then                                       # (b) CPU-busy tool (build/test)
      idle_streak=0
      [ "$quiet" -lt "$HB_HARD" ] && continue                               # legit long build/test -> spare
      printf '%s  %s\n' "$(date '+%F %T')" \
        "watchdog: CPU-busy but no events ${quiet}s (>= HB_HARD ${HB_HARD}s), no subagent — runaway build/loop, killing tree of pid $cpid" >> "$LOG"
      : > "$KILLED"; _terminate_tree "$cpid"; return 0
    fi
    # Idle tree, no subagent. Require HB_IDLE_N consecutive idle polls so a brief low-CPU dip (linking, I/O
    # wait) inside a real tool doesn't false-kill.
    idle_streak=$(( idle_streak + 1 ))
    [ "$idle_streak" -lt "$HB_IDLE_N" ] && continue
    printf '%s  %s\n' "$(date '+%F %T')" \
      "watchdog: session wedged (${quiet}s no events, tree idle ${busy}% CPU, ${idle_streak} idle polls) — killing tree of pid $cpid" >> "$LOG"
    : > "$KILLED"; _terminate_tree "$cpid"; return 0
  done
  return 0
}

tick() {
  if [ -f "$CLAIMS_CMD" ] && [ -f "$STATE/owner-stopped" ]; then
    python3 "$CLAIMS_CMD" --state "$STATE" --repo "$REPO" --plan "$PLAN" restart >> "$LOG" 2>&1
    local restart_rc=$?
    if [ "$restart_rc" != 0 ]; then
      log "owner-stop cleanup deferred (rc=$restart_rc) — worker state preserved"
      [ "$restart_rc" = 4 ] && return 0
      park_run "owner-stop claim inspection required" "Worker state could not be inspected safely after an owner stop. Claims are preserved; inspect daemon.log before restarting."
      return 9
    fi
  fi
  if [ "$SESSION_REAPED" = 1 ] && [ -n "$CLAIM_TAG" ]; then
    claims_release || return 9
    if [ -n "$CLAIM_TAG" ]; then
      log "claim: session descendants still in flight — no gate, upkeep or new session"
      return 0
    fi
  fi
  # 1. Done? unload + stop.
  if grep -q '^RUN STATUS: COMPLETE' "$PLAN" 2>/dev/null; then
    log "plan RUN STATUS: COMPLETE — daemon stopping."
    _EXIT_REASON="plan RUN STATUS: COMPLETE — the run finished its queue"   # W32.park-reason, same as park
    # W32.plist-relogin — a finished run must stay finished. Without removing the LaunchAgent, the next GUI
    # login re-bootstrapped the job and the daemon came back up on a COMPLETE plan, immediately re-stopped,
    # and repeated that at every login. `daemon.sh start` reinstalls it.
    [ "$WORKER_CHILD" = 1 ] && return 9
    rm -f "$HOME/Library/LaunchAgents/$JOB.plist" 2>/dev/null || true
    launchctl bootout "gui/$(id -u)/$JOB" 2>/dev/null || true
    return 9
  fi
  # 2. No plan? don't run blind.
  [ -f "$PLAN" ] || { log "no plan at $PLAN — skip."; return 0; }
  # 3. Another engine active? (lock fresh) skip this cycle.
  if [ -f "$LOCK" ]; then
    local age; age=$(( $(date +%s) - $(stat -f %m "$LOCK" 2>/dev/null || echo 0) ))
    if [ "$age" -lt "$STALE" ]; then log "engine busy (lock ${age}s old) — skip."; return 0; fi
    log "stale lock (${age}s) — taking over."
  fi

  if [ "$WORKER_CHILD" = 1 ] && held_reason >/dev/null 2>&1; then
    log "yielding — priority project became busy before worker dispatch"
    rm -f "$IDLE_SINCE" 2>/dev/null || true   # a hold is not idleness, here as in 3a below
    return 0
  fi
  if [ "$WORKER_CHILD" != 1 ]; then
  # 3a. Yield to the priority project (owner, 2026-10-04): Vision OCR first, Archive Suite on the spare capacity,
  #     and never beside a Vision OCR model job (ops/autonomous/yield-check.sh says why). Before the gate as well
  #     as the session, because the gate builds and boots the VM too. Logged once per change of reason, not every
  #     cycle. A long yield is not idleness: the idle stopwatch is cleared, so days of model jobs cannot park the run.
  #     The Agent Manager is asked first (held_reason); under the supervisor this is upkeep, which asks only about
  #     exclusive jobs (--gate), because the supervisor asks per lane before each session.
  #     Upkeep keeps its own record (upkeep-yield.reason): yield.reason under the supervisor is the lanes' wait
  #     (a full window, priority), which a --gate grant says nothing about, so upkeep must not log it over or
  #     delete it (2026-10-07 review). Upkeep still writes yield.reason while held, because nothing is running
  #     then and the supervisor asks no lane that cycle, so it is the only writer that can show "Waiting".
  local ygate="" yfile="$STATE/yield.reason"
  [ "$UPKEEP_ONLY" = 1 ] && { ygate=--gate; yfile="$STATE/upkeep-yield.reason"; }
  {
    local yr
    if yr="$(held_reason $ygate)"; then
      # Compare without the "(…)" detail: it names the page being read, which changes every cycle, and logging
      # on every change of it wrote the same wait every 90 s all night (2026-10-05).
      local yprev; yprev="$(cat "$yfile" 2>/dev/null)"
      [ "${yr%% (*}" = "${yprev%% (*}" ] || log "yielding — ${yr:-the priority project is busy}; no gate or session until it ends."
      printf '%s\n' "$yr" > "$yfile"
      rm -f "$IDLE_SINCE" 2>/dev/null || true
      [ "$UPKEEP_ONLY" = 1 ] && { printf '%s\n' "$yr" > "$STATE/yield.reason"; return 10; }
      return 0
    fi
    if [ -f "$yfile" ]; then
      log "yield over — no longer waiting: $(sed 's/ (.*//' "$yfile")."
      # Upkeep removes yield.reason only while it still holds upkeep's own words; anything else is the lanes'.
      [ "$UPKEEP_ONLY" != 1 ] || cmp -s "$yfile" "$STATE/yield.reason" && rm -f "$STATE/yield.reason"
      rm -f "$yfile"
    fi
  }

  # 3b. Disk guard (WS2). Placed AFTER the step-3 "another engine active" check ON PURPOSE, not for tidiness:
  #     disk_ok() calls housekeeping() to try to reclaim, and housekeeping's whole safety argument rests on
  #     running BETWEEN sessions with no session active. Checking earlier would let this engine GC another,
  #     live engine's worktree mid-build — and `git worktree remove` (no --force) does NOT refuse a worktree
  #     whose only content is gitignored, which is exactly what build/DD is (verified). Still before the
  #     lock/launch, so we never start a session we already know cannot build.
  if ! disk_ok; then
    park_run "low disk (${LAST_FREE_MB}MB free)" \
      "Archive Suite autonomous run PARKED — LOW DISK: only ${LAST_FREE_MB}MB free on the repo volume (need ${MINFREE_MB}MB). Every build would fail, so the run stopped instead of burning sessions. Free some space (per-worktree build/DD is usually the culprit), then restart it:  ./ops/autonomous/daemon.sh start"
    return 9
  fi

  # 3b'. Health gate (WS7) — periodic full build+test+coherence, when due. Placed here (after the engine-busy
  #      skip, before the lock/session) for the same reason as the disk guard: it runs synchronously and must
  #      be the sole active engine. RED -> park (return 9). GREEN -> it WAS this cycle's work: mark progress
  #      (so the idle backoff doesn't count the gate cycle as idle) and end the cycle. Not due -> fall through.
  #      NOTE: unlike the instantaneous disk guard, the gate holds NO lock for up to GATE_MAXRUN and builds in
  #      the primary checkout. That's safe because only ONE daemon runs (launchd single-instance + daemon.sh's
  #      double-launch guard) and interactive sessions don't consult engine.lock; a concurrent second daemon
  #      is the only overlap risk, which those guards already preclude.
  # 3b''. DOC PRE-GATE (WS13) — must run BEFORE health_gate, and that order is the whole point: the document
  #       budgets are pure `wc -c` (milliseconds), so checking them here means a document problem is repaired,
  #       or handed to a session, WITHOUT first spending up to 3 x GATE_MAXRUN of xcodebuild proving the code
  #       is fine. It also means the gate never REDs on a document at all, which is what used to park the run.
  doc_pregate; local dp=$?
  [ "$dp" = 9 ] && return 9
  if [ "$dp" = 11 ]; then
    # A trim is queued. DEFER the gate rather than run it: it would RED on the very document being fixed, and
    # health_gate()'s own self-heal would then park for it — the exact loop this pre-gate exists to break.
    # The gate is not skipped, only postponed: its cadence is commit-based, so it is still due next cycle.
    log "doc pre-gate: health gate DEFERRED this cycle — a document trim is queued for the session below."
  else
    health_gate; local hg=$?
    [ "$hg" = 9 ] && return 9
    if [ "$hg" = 10 ]; then note_progress; [ "$UPKEEP_ONLY" = 1 ] && return 10; return 0; fi
    # 11 = a red was handed to a fix session ($GATEFIX): fall through and launch it now.
  fi

  # The supervisor runs this entire preflight under the idle coordination lock.
  # A child starts only after it, and never compacts, gates or clears global state.
  if [ "$UPKEEP_ONLY" = 1 ]; then
    housekeeping
    if [ -x "$COMPACTOR" ]; then "$COMPACTOR" "$REPO" >> "$LOG" 2>&1 || return 2; fi
    return 0
  fi
  fi

  # 3b-w. Usage window (owner, 2026-09-28, from vision-ocr). If the last session left the five-hour window at or
  #       over $WINDOW_WAIT_AT%, or was cut off by it, wait for the reset rather than launching into it. The wait
  #       is in $WINDOW_POLL steps so `daemon.sh stop` is held up no longer than a backoff sleep, and never longer than 5 h 10 min (a weekly
  #       rejection's reset can be days out; the next session re-reads it). After the gate, which spends no
  #       usage, and before the snapshot below, so nothing that lands during the wait reads as this session's.
  local w_pct w_reset w_cut w_now
  # Codex: the window is the ACCOUNT's, and the owner's own Codex sessions spend it too, so refresh the reading
  # from the newest rollout of any session before deciding (usage-window.sh --codex-latest). A `cut` mark from
  # the daemon's last session is kept only while it is about the same window.
  if [ "$AGENT" = codex ]; then
    local c_line c_p c_r o_p o_r o_c
    c_line="$("$USAGE_CMD" --raw --codex-latest 2>/dev/null)" || c_line=""
    if [ -n "$c_line" ]; then
      read -r c_p c_r <<< "$c_line"
      { read -r o_p o_r o_c < "$WINDOW_LAST"; } 2>/dev/null || true
      if [ "${o_c:-}" = cut ] && [ "${o_r:-}" = "$c_r" ]; then echo "$c_p $c_r cut"; else echo "$c_p $c_r"; fi > "$WINDOW_LAST"
    fi
  fi
  { read -r w_pct w_reset w_cut < "$WINDOW_LAST"; } 2>/dev/null || true
  w_now=$(date +%s)
  if [ -n "${w_reset:-}" ] && [ "$w_reset" -gt "$w_now" ] 2>/dev/null \
     && { [ "${w_pct:-0}" -ge "$WINDOW_WAIT_AT" ] 2>/dev/null || [ "${w_cut:-}" = cut ]; }; then
    local w_until=$(( w_reset + WINDOW_SLACK )); [ "$w_until" -gt $(( w_now + 18600 )) ] && w_until=$(( w_now + 18600 ))
    log "usage window ${w_pct}% used$( [ "${w_cut:-}" = cut ] && echo ', and the last session was cut off by it') — waiting until $(date -r "$w_until" '+%H:%M') for the reset."
    [ "$WORKER_CHILD" = 1 ] && return 0
    while [ "$(date +%s)" -lt "$w_until" ]; do sleep "$WINDOW_POLL"; done
    usage_row wait "$w_now" "$(date +%s)" - - "${w_pct:-} ${w_reset:-}" "" "${w_cut:-}"
  fi

  # 3c. Snapshot the decision surface BEFORE the session so we can tell afterwards whether the session
  #     actually advanced the run (see the idle-backoff block above). Cheap: one rev-parse + one hash.
  #     Also snapshot the completed-item count (WS4) to tell a checkpoint from a genuine item completion.
  local fp_before cc_before; fp_before="$(work_fingerprint)"; cc_before="$(completed_items)"

  SESSION_REAPED=0
  if [ -f "$CLAIMS_CMD" ]; then
    local reservation special="" claim_rc
    [ -f "$DOCFIX" ] && special=doc-budget-fix
    [ -z "$special" ] && [ -f "$GATEFIX" ] && special=gate-fix
    if [ -z "$special" ] && "$REPO/ops/autonomous/next-review-unit.sh" "$REPO" >/dev/null 2>&1; then special=review; fi
    reservation="$(AUTONOMOUS_SUBSCRIPTION="$AGENT" AUTONOMOUS_WORKER_RESERVATION_V2=1 python3 "$CLAIMS_CMD" --state "$STATE" --repo "$REPO" --plan "$PLAN" --stale "$STALE" \
      reserve "$WORKER_ID" "$$" ${special:+--special "$special"})"; claim_rc=$?
    if [ "$claim_rc" != 0 ]; then
      log "claim: no reservable item (rc=$claim_rc) — no session launched"
      if [ "$claim_rc" != 4 ]; then
        park_run "worker claim inspection required" "No CLI launched: claim selection could not safely inspect worker state. Claims are preserved; inspect daemon.log before restarting."
        return 9
      fi
      return 0
    fi
    IFS=$'\t' read -r CLAIM_TAG CLAIM_TOKEN _claim_uses _claim_text <<< "$reservation"
  fi
  # 3e. Session policy (W35.session-policy): the item is known now, so ask for its model, effort and limits. A
  #     wait here releases the claim and skips the cycle like any other hold.
  # The helper may substitute a pending special for what the daemon asked (worker-state.py, reserve V2), so the
  # reserved tag decides.
  local pol_special="" pol_h0 pol_o0
  case "$CLAIM_TAG" in gate-fix|doc-budget-fix|review) pol_special="$CLAIM_TAG" ;; esac
  pol_h0="$(git -C "$REPO" rev-parse -q --verify HEAD 2>/dev/null)"; pol_o0="$(git -C "$REPO" rev-parse -q --verify origin/main 2>/dev/null)"
  session_policy "$CLAIM_TAG" "${_claim_uses:-}" "${_claim_text:-}" "$pol_special"
  if [ $? = 75 ]; then
    rm -f "$IDLE_SINCE" 2>/dev/null || true   # a hold is not idleness
    claims_release || return 9
    return 0
  fi

  # 4. Acquire the lock + heartbeat it for the child's lifetime, so overlapping cycles/sessions skip.
  touch "$LOCK"
  local ppid=$$
  ( while kill -0 "$ppid" 2>/dev/null; do
      touch "$LOCK" 2>/dev/null
      if [ -n "$CLAIM_TAG" ]; then
        python3 "$CLAIMS_CMD" --state "$STATE" --repo "$REPO" --stale "$STALE" \
          heartbeat "$CLAIM_TAG" "$CLAIM_TOKEN" >/dev/null 2>&1 || break
      fi
      sleep 60
    done ) &
  local hb=$!
  LOCK_HB_PID=$hb   # so park_run() can stop it before releasing the lock (W32.lock-heartbeat-race)

  # 5. Optional per-project env hook (e.g. a test API key) into the child env, without ever printing it.
  #    Archive Suite: $STATE/ocr-key.env holds `OCR_KEY=…` for the E2E (absent by default -> Keychain fallback).
  set -a; [ -f "$STATE/env" ] && . "$STATE/env"; [ -f "$STATE/ocr-key.env" ] && . "$STATE/ocr-key.env"; set +a
  # Defence in depth (WS6): alert config belongs in $STATE/alert.env, but if an operator puts ALERT_* in
  # $STATE/env by mistake, the `set -a` above just marked them for export and the session would inherit the
  # alert credential. Strip the export attribute only — notify() (this shell) keeps the value, the child
  # cannot see it. Mirrors the CLAUDE*-scrub rationale below.
  export -n ALERT_URL ALERT_AUTH 2>/dev/null || true
  # The session's "you are unattended" marker. `.claude/hooks/no-host-gui.sh` (a PreToolUse Bash hook)
  # keys off this to hard-DENY anything that would put a GUI on the owner's physical display — host
  # UITests, cliclick/osascript/launch.sh, a windowed Android emulator, the iOS Simulator — and points
  # the session at the headless Tart VM lane instead. Exported LAST, after $STATE/env is sourced, so an
  # operator edit to that file can't accidentally unset it. The owner's own interactive sessions never
  # set it, so host GUI work stays available to a human who is actually watching the screen.
  export ARCHIVE_UNATTENDED=1
  # usage-window.sh, run by the session with no argument, reads $AUTONOMOUS_STATE/last-session.log.
  export AUTONOMOUS_STATE="$STATE"
  export AUTONOMOUS_WORKER_STATE="$WORKER_STATE"
  # …and put the GUI SHIMS (xcodebuild, open, osascript, cliclick, emulator) ahead of the real tools on
  # the child's PATH. The hook above matches the Bash
  # tool's command STRING, which a wrapper script defeats: on 2026-07-30 a session ran
  # `./ArchiveNotes/test-smoke.sh` — no `xcodebuild` in the string — and the script's own whole-scheme
  # `xcodebuild test` ran ArchiveNotesUITests on the owner's screen. The shim intercepts the exec itself,
  # at any nesting depth — each shim refusing only the argv forms that reach the screen (see _gui-shim).
  # W32.path-growth — prepend ONCE, not once per cycle. tick() runs in the daemon's own long-lived shell, so
  # an unconditional prepend grew $PATH by 51 bytes every cycle (measured) and never shrank; over the 2-week
  # unattended run this repo targets that is hundreds of KB of environment, eventually risking E2BIG on the
  # very `claude -p` exec the daemon exists to perform. The guard is a whole-component match, so a directory
  # merely CONTAINING this path as a substring cannot suppress it.
  case ":$PATH:" in
    *":$REPO/ops/autonomous/bin:"*) ;;
    *) export PATH="$REPO/ops/autonomous/bin:$PATH" ;;
  esac

  log "launching fresh resume session (agent $AGENT, backstop ${S_WALL}s$( [ "$AGENT" = claude ] && echo ", model $S_MODEL, effort $S_EFFORT, budget \$$S_BUDGET"), health-wd on)…"
  cd "$REPO" || { log "cannot cd $REPO — skip."; kill "$hb" 2>/dev/null; rm -f "$LOCK"; claims_release; return 0; }
  # Fresh per-session log (keep one previous). stream-json is larger than text, so don't append forever; a
  # fresh file also gives the heartbeat + usage watchdogs a clean zero baseline.
  local SLOG="$WORKER_STATE/last-session.log"
  [ -f "$SLOG" ] && mv -f "$SLOG" "$SLOG.prev" 2>/dev/null; : > "$SLOG"
  rm -f "$KILLED" 2>/dev/null || true
  # Run claude in the background so watchdogs can TERM/KILL it (macOS has no `timeout`). $cpid is claude's own
  # pid. --output-format stream-json --include-partial-messages makes $SLOG grow with a JSON event per
  # message/tool AND per token-delta during generation, IN REAL TIME — the health watchdog (Watchdog C) uses
  # that as a liveness heartbeat (token-delta streaming keeps a long high-effort generation from looking hung).
  # Model, fallback, effort and budget are the S_* values session_policy chose for the reserved item (the fixed
  # settings when there is no usable policy). Per-task tuning below that lives in the session's SUBAGENTS.
  # Session start for _codex_alive, taken BEFORE the launch so the session's own rollout is born after it.
  # Codex only: the claude path's launch timing stays exactly as prove-exit-logging measures it.
  local _started=""; [ "$AGENT" = codex ] && _started="$(date +%s)"
  if [ "$AGENT" = codex ]; then
    # CODEX (owner, 2026-10-04). `codex exec` is the non-interactive mode: it runs the prompt and exits. What
    # replaces each claude flag above, and what has no equivalent:
    #   * --json streams one JSONL event per item into $SLOG, which the health watchdog uses as its heartbeat.
    #     Codex emits no token deltas, so a long silent reasoning stretch looks quieter than under claude; the
    #     watchdog's CPU and HB_STALL rules still decide, and AUTONOMOUS_HB_STALL raises the bar if needed.
    #   * --approve-for-me keeps codex's workspace-write sandbox (the one the owner's interactive Codex sessions
    #     run in) and routes each escalation request — network, a write outside the writable roots — through
    #     codex's automatic reviewer instead of a human. NEVER --dangerously-bypass-approvals-and-sandbox: the
    #     same rule as claude's "never --dangerously-skip-permissions".
    #   * --add-dir: the session's worktrees are siblings of the repo (../suite-wt-*), and it writes $STATE
    #     (the plan's runtime files, doc-budget-fix). Both would otherwise need an escalation for every edit.
    #   * The claude DENY list has no codex flag. The preamble states it as a rule, and the sandbox plus the
    #     reviewer are the mechanical layer — weaker than --disallowedTools; see ops/autonomous/README.md.
    #   * No --max-budget-usd: codex bills against the subscription window, which the usage-window wait above
    #     handles. MAXRUN and the health watchdog still bound a single session.
    #   * < /dev/null: with stdin not a terminal, codex exec waits to read extra prompt text from it.
    # The prompt is passed as ONE argv element so `daemon.sh stop` can match the session by its text, as it
    # does for `claude -p`.
    claims_launch "$CODEX" exec --json --approve-for-me \
        --add-dir "$(dirname "$REPO")" --add-dir "$STATE" \
        -c model_reasoning_effort="$CODEX_EFFORT" \
        ${CODEX_MODEL:+-m "$CODEX_MODEL"} \
        "$(claims_prompt)" \
        < /dev/null >> "$SLOG" 2>&1 &
  else
  claims_launch "$CLAUDE" -p "$(claims_prompt)" \
      --permission-mode default \
      --model "$S_MODEL" --fallback-model "$S_FALLBACK" \
      --effort "$S_EFFORT" \
      --max-budget-usd "$S_BUDGET" \
      --output-format stream-json --verbose --include-partial-messages \
      --allowedTools "${ALLOW[@]}" \
      --disallowedTools "${DENY[@]}" \
      >> "$SLOG" 2>&1 &
  fi
  local cpid=$!
  # Start stamp — used ONLY to tell a usage-limit fast-fail apart from a genuine no-op in the verdict below.
  # Bash's SECONDS builtin, NOT $(date +%s): this runs on every session launch, and a fork+exec here lands in
  # the exact window prove-exit-logging races (it SIGTERMs right after "launching fresh resume session"), which
  # is how the first cut of this turned that suite RED. A builtin costs nothing and cannot perturb timing.
  local _t0=$SECONDS
  # Watchdog A — OUTER wall-clock backstop. POLLS cpid liveness (rather than one long unconditional sleep) so
  # it self-exits promptly when the session ends AND never fires _terminate_tree against a stale/reused pid if
  # the daemon dies uncleanly (crash/OOM/kill-by-pid). Last resort behind the health watchdog (Watchdog C).
  # Under a session policy with wall_excludes=heavy-lock-wait, a poll during which this session's tree is queued
  # for the heavy lock (`heavy-run.py waiting`, the test the health watchdog uses) is not charged to the limit.
  # The excluded time is itself capped at the wall limit (so at most twice the limit in all): a session queued
  # behind a hung holder inside its own tree must still meet a backstop.
  ( waited=0; excused=0
    while [ "$waited" -lt "$S_WALL" ]; do
      kill -0 "$cpid" 2>/dev/null || exit 0
      sleep "$HB_POLL"
      if [ "$S_EXCLUDE_HEAVY" = 1 ] && [ "$excused" -lt "$S_WALL" ] && [ -f "$HEAVY_CMD" ] \
         && python3 "$HEAVY_CMD" --state "$HEAVY_STATE" waiting "$cpid" >/dev/null 2>&1; then
        excused=$(( excused + HB_POLL )); continue
      fi
      waited=$(( waited + HB_POLL ))
    done
    : > "$KILLED"; _terminate_tree "$cpid" ) &
  local wpid=$!
  # (No separate usage-limit watchdog: CLI 2.1.207 fast-fails an exhausted limit on its own — rc=1 in ~2s,
  # observed — and a rate-limit WAIT is caught by Watchdog C, whose heartbeat filters rate_limit_event bytes.
  # The old text-scraping usage grep was dropped: it can't see stream-json's structured event and would
  # false-kill a session that merely reads a file mentioning the limit phrase — this daemon being one.)
  # Watchdog C — health (Layers 1+2): event heartbeat + subagent/CPU liveness. PRIMARY killer for wedged/
  # runaway sessions (see health_watchdog + the HB_* config block). Baseline 0 (fresh log).
  HB_STALL="$S_QUIET" health_watchdog "$cpid" "$SLOG" 0 "$_started" &
  local cwpid=$!
  wait "$cpid"; local rc=$?
  SESSION_REAPED=1
  kill "$wpid" "$cwpid" 2>/dev/null; wait "$wpid" "$cwpid" 2>/dev/null
  log "resume session exited rc=$rc"
  # Best-effort readable mirror of the final result for Daemon Report (jq present -> extract; else skip).
  # Cost, turns and how the session ended, from the stream-json result event (2026-09-28). August's log could
  # not say what any session cost, nor whether a long rc=1 session hit --max-budget-usd or the usage window.
  local s_cost="" s_turns="" s_end="" c_roll=""
  if [ "$AGENT" = codex ]; then
    # Codex reports tokens, not dollars, so the cost column stays "-". Turns = turn.completed events; `ended`
    # is the last turn's outcome, or the first error event's message when the session failed.
    c_roll="$(codex_rollout "$SLOG")"
    s_turns="$(grep -c '"type":"turn.completed"' "$SLOG" 2>/dev/null)"; s_turns="${s_turns:-0}"
    # Only turn.failed counts: codex also emits {"type":"error"} for transient retries ("Reconnecting... 2/5")
    # inside a session that then succeeds (seen 2026-10-04).
    if grep -q '"type":"turn.failed"' "$SLOG" 2>/dev/null; then s_end="failed"; else s_end="completed"; fi
    [ "$s_turns" = 0 ] && [ "$s_end" = completed ] && s_end="no-turn"
    if command -v jq >/dev/null 2>&1; then
      jq -rc 'select(.type=="item.completed" and .item.type=="agent_message") | .item.text' "$SLOG" 2>/dev/null \
        | tail -1 > "$WORKER_STATE/last-session.txt" 2>/dev/null || true
    fi
  elif command -v jq >/dev/null 2>&1; then
    jq -rc 'select(.type=="result") | (.result // .error // empty)' "$SLOG" 2>/dev/null \
      | tail -1 > "$WORKER_STATE/last-session.txt" 2>/dev/null || true
    # `ended` is subtype/terminal_reason[/error]: a usage-limited session reports subtype "success" with
    # terminal_reason "api_error" and is_error true (13 Aug log), so subtype alone would call it a success.
    read -r s_cost s_turns s_end < <(jq -rR 'fromjson? | select(.type=="result")
      | "\(.total_cost_usd // "-") \(.num_turns // "-") \(.subtype // "-")/\(.terminal_reason // "-")\(if .is_error then "/error" else "" end)"' \
      "$SLOG" 2>/dev/null | tail -1) || true
  fi
  log "session cost \$${s_cost:--}, ${s_turns:--} turns, ended ${s_end:-without a result event}"

  # Progress verdict — DERIVED, not self-reported (see the idle-backoff block above): progress is the
  # decision surface actually MOVING, independent of exit code. Deliberately NOT gated on rc==0: a session
  # that ships a commit and is THEN killed (budget cap / watchdog) or exits nonzero still advanced the run,
  # and must reset the backoff — gating on rc==0 would let a run that keeps committing-then-dying march to a
  # false park. The failure side needs no rc check either: a usage-limit fast-fail (rc=1, ~3s) can't move
  # the fingerprint, so it falls through to no-progress on its own. Evaluated HERE — before housekeeping +
  # compact-plan — so neither the worktree GC nor a Session-Log compaction is mistaken for the run advancing.
  local fp_after cc_after; fp_after="$(work_fingerprint)"; cc_after="$(completed_items)"
  # Usage window (from vision-ocr, 2026-09-28). Record this session's last reading, and decide whether the window
  # cut the session off: it exited nonzero, its OWN log's last reading is at $WINDOW_CUT_AT% or more (a
  # rejection reads 100), and it did not end another way the daemon can see — a watchdog kill ($KILLED) or the
  # --max-budget-usd cap (result subtype error_max_budget_usd). Without those two exclusions a stuck item whose
  # sessions each run into the budget late in a window would never advance the no-completion streak. Unlike
  # vision-ocr, a fast exit with no reading is NOT assumed to be the window — that guess is the W32.usage-guess
  # misreport below; the CLI logs a rejection when there is one.
  local verdict=0 w_line w_p w_r w_cutoff=0
  if [ "$AGENT" = codex ]; then
    # codex keeps the window readings in the session's rollout file, not in the --json stream
    if [ -n "$c_roll" ]; then w_line="$("$USAGE_CMD" --raw "$c_roll" 2>/dev/null)" || w_line=""
    else w_line=""; fi
    [ -n "$w_line" ] || { w_line="$("$USAGE_CMD" --raw --codex-latest 2>/dev/null)" || w_line=""; }
  else
    w_line="$("$USAGE_CMD" --raw "$SLOG" 2>/dev/null)" || w_line=""
  fi
  read -r w_p w_r <<< "${w_line:-0 0}"
  if [ "$rc" -ne 0 ] && [ "${w_p:-0}" -ge "$WINDOW_CUT_AT" ] 2>/dev/null && [ ! -f "$KILLED" ] \
     && ! grep -q '"subtype":"error_max_budget_usd"' "$SLOG" 2>/dev/null; then
    w_cutoff=1
  fi
  [ -n "$w_line" ] && echo "$w_line$( [ "$w_cutoff" = 1 ] && echo ' cut')" > "$WINDOW_LAST"
  # Usage ledger row: the session's first window reading, and the peak of each window it saw.
  local u_all u_end; u_end=$(date +%s)
  if [ "$AGENT" = codex ]; then
    u_all="$(grep -o '"primary":{"used_percent":[0-9.]*,"window_minutes":[0-9]*,"resets_at":[0-9]*' "${c_roll:-/dev/null}" 2>/dev/null \
      | sed -E 's/.*"used_percent":([0-9.]*),.*"resets_at":([0-9]*)/\1 \2/' \
      | awk '{printf "%d %s\n", $1 + 0.5, $2}')"
  else
  u_all="$(grep -o '"five_hour":{"utilization":[0-9.]*,"resetsAt":[0-9]*' "$SLOG" 2>/dev/null \
    | sed -E 's/.*"utilization":([0-9.]*),"resetsAt":([0-9]*)/\1 \2/' \
    | awk '{printf "%d %s\n", $1*100 + 0.5, $2}')"
  fi
  usage_row session "$(( u_end - (SECONDS - _t0) ))" "$u_end" "$( [ "$AGENT" = codex ] && echo "$CODEX_EFFORT" || echo "$S_EFFORT")" "$rc" \
    "$(printf '%s\n' "$u_all" | head -1)" \
    "$(printf '%s\n' "$u_all" | awk 'NF==2{if(!($2 in m)){o[++n]=$2; m[$2]=$1} else if($1>m[$2]) m[$2]=$1}
                                    END{for(i=1;i<=n;i++) printf "%s%s %s", (i>1?";":""), m[o[i]], o[i]}')" \
    "$( [ "$w_cutoff" = 1 ] && echo cut)" "${s_cost:-}" "${s_turns:-}" "${s_end:-}" \
    "$( [ "$AGENT" = codex ] && echo "${CODEX_MODEL:-codex}" || echo "$S_MODEL")"
  policy_progress "$CLAIM_TAG" "$pol_special" "$pol_h0" "$pol_o0" "$w_cutoff"
  if [ -n "$fp_after" ] && [ "$fp_after" != "$fp_before" ]; then
    note_progress               # work happened -> fast cadence (independent of WS4)
    # WS4: work happened, but did an ITEM complete, or is this the Nth checkpoint on a stuck item? A session the
    # window cut off is neither: it stopped because the window ran out, not because the item is stuck.
    if [ "$w_cutoff" = 1 ]; then
      log "session cut off by the usage window (${w_p:-?}%) — not counted toward the no-completion streak."
    else
      note_committed "$cc_before" "$cc_after" || verdict=9
    fi
  else
    # Name the cause. A usage-limit fast-fail is NOT an empty queue: the CLI exits nonzero in ~2-3s when the
    # window is exhausted (see the Watchdog note above) and cannot move the fingerprint, so it lands here
    # looking identical to "there was nothing to do". Reading that as an idle queue is the same misreport
    # W23.status1 fixed one layer up in `daemon.sh status`; this is the log line it left behind.
    # W32.usage-guess — ASK THE LOG, don't time the process. The CLI emits a structured
    # {"type":"rate_limit_event","rate_limit_info":{"status":"rejected",…}} into $SLOG — the same string
    # _meaningful_bytes() already filters on — so the answer is recorded rather than inferred. The old test
    # was `rc != 0 && elapsed < 10`, wrong in both directions: a rejection slower than 10s read as a genuine
    # no-op, and ANY other fast failure (a missing CLI exiting 127, a bad flag, an MCP init error, an empty
    # prompt) was reported as "likely USAGE-LIMIT" every cycle for up to IDLE_STOP — 72 hours — and then
    # parked with a SECOND wrong message ("every remaining queue item looks blocked on you"). Three days of a
    # dead run described to the owner as an owner-gated queue. The timing heuristic is kept only as a
    # fallback, and now says "unrecognised" rather than naming a cause it has not established.
    local _elapsed=$(( SECONDS - _t0 ))
    if grep -q '"type":"rate_limit_event"' "$SLOG" 2>/dev/null \
       && grep -q '"status":"rejected"' "$SLOG" 2>/dev/null; then
      log "session (rc=$rc) hit a USAGE LIMIT (rate_limit_event: rejected, after ${_elapsed}s) — not an empty queue; backing off until it resets."
    elif [ "$AGENT" = codex ] && { [ "${w_p:-0}" -ge 100 ] 2>/dev/null \
         || printf '%s\n' "$(grep '"type":"turn.failed"' "$SLOG" 2>/dev/null)" "$(grep '"type":"error"' "$SLOG" 2>/dev/null | tail -1)" \
              | grep -qiE 'usage limit|rate limit|quota|status 429|429 Too Many'; }; then
      # (Collected with $(…) rather than a { …; } group piped to grep: under pipefail a group whose LAST grep
      # finds nothing fails the whole pipeline even when the match succeeded — the first cut did exactly that.)
      log "session (rc=$rc) hit a USAGE LIMIT (codex: window ${w_p:-?}% or a limit error, after ${_elapsed}s) — not an empty queue; waiting for the reset."
    elif [ "$rc" -ne 0 ] && [ "$_elapsed" -lt 10 ]; then
      log "session (rc=$rc) died after only ${_elapsed}s with NO rate-limit event — NOT a usage limit. Check $SLOG (a missing/!x $AGENT CLI, a bad flag, or an MCP/init failure all look like this)."
    else
      log "session (rc=$rc) advanced nothing (queue + tip unchanged) — no progress."
    fi
    note_no_progress || verdict=9
  fi

  kill "$hb" 2>/dev/null || true; LOCK_HB_PID=""
  rm -f "$LOCK" 2>/dev/null || true
  claims_release || return 9
  if [ "$WORKER_CHILD" != 1 ]; then
  housekeeping   # GC this (and any prior) session's spent worktree/branch — see above. Only after a real run.
  # Keep the durable plan small: archive old Session Log entries AND rotate the Daemon Report tail (WS8) so
  # the plan a fresh session reads doesn't inflate startup cost unbounded. Runs HERE — between cycles, lock
  # released, NO session active — so it can never race a session's plan append. Every pass is self-gating
  # (no-op under its triggers) and excluded from the work fingerprint (captured above), so a rotation is
  # never counted as progress.
  #
  # ⚠ A FAILURE HERE STILL MUST NOT BREAK THE LOOP (each pass bails leaving the plan untouched) — but it must
  # no longer be INVISIBLE, which is what `|| true` made it. 2026-08-06: compact-plan.sh had been aborting
  # Pass 1 on EVERY cycle for weeks ("Daemon Report lost — abort"), and because that error was swallowed here
  # and the script always exited 0, nothing anywhere noticed. The plan drifted to 96% of its context budget
  # with ~11 KB/cycle going unreclaimed, and the run eventually PARKED on a context-budget gate — pointing at
  # a different file. compact-plan.sh now exits nonzero ONLY when a pass truly aborted (a legitimate no-op is
  # still 0), so this logs a loud, greppable line instead of discarding it. health-gate's `compact-proof` step
  # is the standing mechanism proof; this line is the run-time symptom.
  if [ -x "$COMPACTOR" ]; then
    if "$COMPACTOR" "$REPO" >> "$LOG" 2>&1; then :; else
      log "⚠⚠ compact-plan ABORTED a pass (rc=$?) — the plan is NOT being kept within its context budget. Detail just above in this log; mechanism proof: ops/autonomous/tests/prove-compact.sh"
    fi
  fi
  fi
  # WS5 — refresh the digest at the cycle tail, EXCEPT when the cycle parked (verdict 9): park_run already
  # wrote a PARKED digest (with the flag), and an unflagged tail write here would clobber it back to "running".
  [ "$verdict" = 9 ] || write_status
  return "$verdict"
}

# The gap is $BACKOFF (not a flat $INTERVAL): it IS $INTERVAL while the run is productive, doubles toward
# $MAXBACKOFF once cycles stop advancing anything, and is cut short the moment the decision surface changes.
# rc 9 = terminal (RUN STATUS: COMPLETE, or parked after $IDLE_STOP of no progress) -> fall out of the loop
# and let the EXIT trap fire the taskport security reminder.
# Restart on a newer committed daemon (owner, 2026-10-06: "Plan to re-start after every commit for the
# multi-session work"). launchd runs an INSTALLED copy ($SELF, from `daemon.sh start`), and the prompt and
# preamble sessions read are copies rendered at that start, so a committed daemon change otherwise waits for
# the owner's next restart. While $STATE/restart-on-source-change exists, the loop checks between ticks (never
# while a session runs: tick returns only after it) whether the primary checkout's committed copies differ
# from the installed ones; if so it installs them as `daemon.sh start` step 2 does and exits, and launchd's
# KeepAlive relaunches the new copy (the agent persists in $STATE/agent). Only under launchd, since a nohup
# run would just end; never from a dirty ops/autonomous/ (only committed code is installed); never a daemon
# that fails `bash -n` (the running code stays). Remove the file to stop.
SELF="${BASH_SOURCE[0]}"
RESTART_FLAG="$STATE/restart-on-source-change"
_render() { sed "s|__REPO__|$(printf '%s' "$REPO" | sed -e 's/[\\&]/\\&/g')|g" "$1"; }
runtime_stale() {
  local a="$REPO/ops/autonomous" out=""
  cmp -s "$a/archive-suite-autonomous.sh" "$SELF" || out="$out daemon"
  [ -f "$a/compact-plan.sh" ] && [ -f "$COMPACTOR" ] && { cmp -s "$a/compact-plan.sh" "$COMPACTOR" || out="$out compactor"; }
  _render "$a/resume-prompt.txt" | cmp -s - "$PROMPT" || out="$out resume-prompt"
  [ -f "$a/codex-preamble.txt" ] && [ -f "$CODEX_PREAMBLE" ] && { _render "$a/codex-preamble.txt" | cmp -s - "$CODEX_PREAMBLE" || out="$out codex-preamble"; }
  if [ -n "${AUTONOMOUS_SUPERVISOR_SOURCE_SHA:-}" ]; then
    git -C "$REPO" diff --quiet "$AUTONOMOUS_SUPERVISOR_SOURCE_SHA" HEAD -- \
      ops/autonomous/worker-supervisor.py ops/autonomous/worker-state.py ops/autonomous/usage-pace.py 2>/dev/null || out="$out supervisor-helpers"
  fi
  printf '%s' "${out# }"
}
_SRC_REFUSED=""
source_restart_due() {
  [ -f "$RESTART_FLAG" ] || return 1
  [ "${XPC_SERVICE_NAME:-}" = "$JOB" ] || return 1
  local what; what="$(runtime_stale)"; [ -n "$what" ] || return 1
  local why=""
  git -C "$REPO" diff --quiet HEAD -- ops/autonomous/ 2>/dev/null || why="ops/autonomous/ has uncommitted changes"
  [ -z "$why" ] && ! bash -n "$REPO/ops/autonomous/archive-suite-autonomous.sh" 2>/dev/null && why="the committed daemon fails bash -n"
  if [ -n "$why" ]; then
    [ "$_SRC_REFUSED" != "$what|$why" ] && log "restart-on-source-change: newer $what in the checkout, NOT installed — $why; keeping the running code."
    _SRC_REFUSED="$what|$why"; return 1
  fi
  local a="$REPO/ops/autonomous"
  install -m 755 "$a/archive-suite-autonomous.sh" "$SELF" || return 1
  [ -f "$a/compact-plan.sh" ] && [ -f "$COMPACTOR" ] && install -m 755 "$a/compact-plan.sh" "$COMPACTOR"
  _render "$a/resume-prompt.txt" > "$PROMPT.new" && mv "$PROMPT.new" "$PROMPT"
  [ -f "$a/codex-preamble.txt" ] && [ -f "$CODEX_PREAMBLE" ] && _render "$a/codex-preamble.txt" > "$CODEX_PREAMBLE.new" && mv "$CODEX_PREAMBLE.new" "$CODEX_PREAMBLE"
  log "restart-on-source-change: installed the committed $what at $(git -C "$REPO" rev-parse --short HEAD 2>/dev/null); exiting so launchd relaunches the new code."
  _EXIT_REASON="restart-on-source-change — newer committed $what installed; launchd KeepAlive relaunches it"
  return 0
}

if [ -n "${AUTONOMOUS_SUPERVISOR_PARK:-}" ]; then
  park_run "worker supervisor" "$AUTONOMOUS_SUPERVISOR_PARK"
  exit 9
fi
if [ "$WORKER_CHILD" = 1 ] || [ "$UPKEEP_ONLY" = 1 ]; then
  tick; rc=$?
  if [ "$UPKEEP_ONLY" = 1 ] && [ "$rc" != 9 ]; then
    source_restart_due && exit 12
  fi
  printf '%s\n' "$BACKOFF" > "$WORKER_STATE/next-delay"
  exit "$rc"
fi
while true; do
  tick; rc=$?
  [ "$rc" = "9" ] && break
  source_restart_due && exit 0
  backoff_sleep
done
# NOTE: no log here on purpose — the EXIT trap (_log_exit) is the SINGLE place that logs "daemon down",
# so every path (normal rc-9 exit, SIGTERM/INT/HUP) produces exactly one line, with a reason. Logging here
# too would double-log the normal path and still miss the signal paths.
