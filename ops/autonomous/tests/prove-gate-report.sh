#!/usr/bin/env bash
# prove-gate-report.sh — lock health-gate.sh's RED verdict to the FAILING step's output (W27.gatetail).
#
# WHY THIS EXISTS. The gate's "--- failing output ---" block is the ONLY machine-written artifact that says
# what actually broke: the daemon quotes it into daemon.log, into the ntfy/banner alert, and into
# ~/Desktop/ARCHIVE-SUITE-RUN-PARKED.txt. Until 2026-08-08 `step()` pooled every step's output into one shared
# $LOG and the verdict printed `tail -40` of it — i.e. the tail of whichever step ran LAST. That misreported
# the owner's parks THREE times: the 2026-08-06 context-budget park (it only looked right because
# context-budget runs last), the signing/TCC gui-vm RED (it showed status-proof's "36 passed, 0 failed"), and
# the 2026-08-08 tag-vocabulary park (same "36 passed, 0 failed", under the heading "failing output"). A gate
# that misreports what it did is worse than one that says less — and this regression is SILENT: it is only
# ever observed during an incident, which is the worst possible moment to discover it.
#
# HOW. health-gate.sh has no injection seam for a step list, and running the real gate takes ~20 minutes, so
# this extracts the REAL step() / step_skippable() / RED-branch text out of health-gate.sh and drives it
# against synthetic steps. That means it tests the shipped text, not a copy that can drift.
# ⚠️ The extraction is ASSERTED, not assumed: a harness whose sed quietly matched nothing would define no
# steps, fail no assertions and "pass" forever. That is exactly the W26.lint-fu failure mode ("harnesses that
# proved nothing because nothing ran them"), so an empty or unrecognisable extraction is a FATAL, not a skip.
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
GATE="$HERE/../health-gate.sh"
[ -f "$GATE" ] || { echo "FATAL: health-gate.sh not found at $GATE"; exit 1; }

PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok  %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }

echo "== health-gate.sh failing-output report =="

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT

# --- extract the real text, and PROVE we extracted it -------------------------------------------
step_def="$(sed -n '/^step() {/,/^}/p'            "$GATE")"
skip_def="$(sed -n '/^step_skippable() {/,/^}/p'  "$GATE")"
fixture_defs="$(sed -n '/^cleanup_gate() {/,/^}/p; /^start_fixture_checks() {/,/^}/p; /^collect_fixture_checks() {/,/^}/p' "$GATE")"
red_def="$(sed  -n '/^if \[ -n "\$fails" \]; then/,/^fi/p' "$GATE")"
# The gate reads its retry list once, into a shell variable its steps do not inherit (may be absent; 3c checks it).
only_def="$(grep -E '^_gate_only=' "$GATE")"

[ -n "$step_def" ] || { echo "FATAL: could not extract step() from $GATE"; exit 1; }
[ -n "$skip_def" ] || { echo "FATAL: could not extract step_skippable() from $GATE"; exit 1; }
[ "$(printf '%s\n' "$fixture_defs" | grep -c '() {')" -eq 3 ] || { echo "FATAL: could not extract fixture jobs from $GATE"; exit 1; }
[ -n "$red_def"  ] || { echo "FATAL: could not extract the RED verdict block from $GATE"; exit 1; }
case "$step_def" in *'>>"$LOG"'*) ;; *) echo "FATAL: extracted step() never appends to \$LOG — extraction is stale"; exit 1 ;; esac
case "$red_def"  in *'$LOG'*)     ;; *) echo "FATAL: extracted RED block never reads \$LOG — extraction is stale"; exit 1 ;; esac
ok "extracted the real step(), step_skippable() and RED verdict block from health-gate.sh"

# drive <scenario-file> -> the harness's stdout
drive() {
  { echo 'set -uo pipefail'
    echo 'gate_tmp="$(mktemp -d)"; LOG="$gate_tmp/failures"; : > "$LOG"; agent_fixture_pid=""; script_fixture_pid=""; fails=""; skips=""; warns=""'
    printf '%s\n' "$only_def"
    printf '%s\n' "$step_def"
    printf '%s\n' "$skip_def"
    printf '%s\n' "$fixture_defs"
    echo 'trap cleanup_gate EXIT'
    cat "$1"
    printf '%s\n' "$red_def"
    echo 'exit 0'
  } > "$T/harness.sh"
  bash "$T/harness.sh" 2>&1
}
# Only the text BELOW the "failing output" heading is the report under test. Asserting against the whole
# transcript would let a step's inline ⊘/⚠ line satisfy a "the reason is present" check.
report(){ awk '/--- failing output/{f=1;next} f'; }

# --- 1. the exact 2026-08-08 shape: an early failure, a later PASS whose tail used to be quoted -----------
cat > "$T/s1.sh" <<'EOS'
step early-FAILING bash -c 'echo "REAL-FAILURE-MARKER: ArchiveCore build broke"; exit 1'
step late-PASSING  bash -c 'echo "=========== 36 passed, 0 failed ==========="; echo "DECOY-MARKER"'
EOS
out="$(drive "$T/s1.sh")"; rep="$(printf '%s' "$out" | report)"
case "$out" in *"HEALTH GATE: RED — early-FAILING"*) ok "verdict names the failing step" ;; *) no "verdict should name early-FAILING (got: $out)" ;; esac
case "$rep" in *"REAL-FAILURE-MARKER"*)   ok "the FAILING step's output is in the report" ;; *) no "failing step's output missing from the report (got: $rep)" ;; esac
case "$rep" in *"DECOY-MARKER"*)          no "a later PASSING step's output leaked into the report — the W27.gatetail regression is back" ;; *) ok "a later PASSING step's output stays OUT of the report" ;; esac
case "$rep" in *"36 passed, 0 failed"*)   no "the report quotes a passing step's summary — this is the exact text three parks misreported" ;; *) ok "the report does not quote a passing step's summary" ;; esac
case "$rep" in *"===== early-FAILING (rc=1) ====="*) ok "the failing step's tail is banner-attributed with its rc" ;; *) no "missing '===== early-FAILING (rc=1) =====' banner (got: $rep)" ;; esac

# --- 2. EVERY failing step is reported, not just the first or the last ----------------------------------
cat > "$T/s2.sh" <<'EOS'
step first-FAIL  bash -c 'echo "FIRST-MARKER";  exit 2'
step ok-middle   bash -c 'echo "MIDDLE-DECOY"'
step second-FAIL bash -c 'echo "SECOND-MARKER"; exit 5'
EOS
out="$(drive "$T/s2.sh")"; rep="$(printf '%s' "$out" | report)"
case "$rep" in *"FIRST-MARKER"*)  ok "first of two failing steps is reported" ;;  *) no "first failing step missing (got: $rep)" ;; esac
case "$rep" in *"SECOND-MARKER"*) ok "second of two failing steps is reported" ;; *) no "second failing step missing (got: $rep)" ;; esac
case "$rep" in *"MIDDLE-DECOY"*)  no "a passing step between two failures leaked into the report" ;; *) ok "the passing step between them stays out" ;; esac
case "$rep" in *"(rc=2)"*) ok "the first step's real rc is preserved" ;; *) no "rc=2 not reported (got: $rep)" ;; esac
case "$rep" in *"(rc=5)"*) ok "the second step's real rc is preserved" ;; *) no "rc=5 not reported (got: $rep)" ;; esac

# --- 3. step_skippable: a SKIP (3) and a KNOWN-FAILURE (4) are not RED; a hard failure still reports ------
# Both are reported inline by step_skippable itself, so they must NOT also appear in the failing-output
# block — otherwise "what failed" silently grows to include what merely did not run.
cat > "$T/s3.sh" <<'EOS'
step_skippable skipper bash -c 'echo "SKIPPED: SKIPDECOY prerequisite absent"; exit 3'
step_skippable warner  bash -c 'echo "GUI-VM gate: WARN WARNDECOY"; exit 4'
step_skippable breaker bash -c 'echo "BREAKER-MARKER"; exit 1'
EOS
out="$(drive "$T/s3.sh")"; rep="$(printf '%s' "$out" | report)"
case "$out" in *"HEALTH GATE: RED — breaker"*) ok "only the hard-failing skippable step REDs the gate" ;; *) no "verdict should name breaker alone (got: $out)" ;; esac
case "$rep" in *"BREAKER-MARKER"*) ok "a hard-failing step_skippable step reports its output" ;; *) no "breaker's output missing (got: $rep)" ;; esac
case "$rep" in *"SKIPDECOY"*) no "a SKIPPED step's reason leaked into the failing-output block" ;; *) ok "a SKIPPED step contributes nothing to the failing output" ;; esac
case "$rep" in *"WARNDECOY"*) no "a KNOWN-FAILURE step's output leaked into the failing-output block" ;; *) ok "a KNOWN-FAILURE step contributes nothing to the failing output" ;; esac

# --- 3b. a retry names only the failing steps (AUTONOMOUS_GATE_ONLY, efficiency plan round 2) -----------
cat > "$T/s3b.sh" <<'EOS'
step passed-before  bash -c 'echo "PASSED-BEFORE-RAN"'
step retried-FAIL   bash -c 'echo "RETRIED-MARKER"; exit 1'
step_skippable retried-skip bash -c 'echo "SKIPPED: RETRIED-SKIP"; exit 3'
step_skippable not-retried bash -c 'echo "NOT-RETRIED-RAN"; exit 1'
EOS
out="$(AUTONOMOUS_GATE_ONLY="retried-FAIL retried-skip" drive "$T/s3b.sh")"
case "$out" in *"PASSED-BEFORE"*|*"── passed-before"*|*"not-retried"*) no "a retry ran a step it did not name (got: $out)" ;; *) ok "a retry runs only the named steps" ;; esac
case "$out" in *"HEALTH GATE: RED — retried-FAIL"*) ok "a retried step that fails again still REDs the gate" ;; *) no "retried-FAIL should RED (got: $out)" ;; esac
case "$out" in *"⊘ retried-skip"*) ok "a named step_skippable step runs on a retry" ;; *) no "retried-skip should run (got: $out)" ;; esac
out="$(AUTONOMOUS_GATE_ONLY="" drive "$T/s3b.sh")"
case "$out" in *"── passed-before"*"── not-retried"*) ok "an empty step list runs every step" ;; *) no "an empty list should run all (got: $out)" ;; esac

# --- 3c. a retried step's CHILD does not inherit the retry list --------------------------------------------
# A harness that drives the real step() on its own fixture steps (this one, prove-vm-lane.sh) would otherwise
# see AUTONOMOUS_GATE_ONLY="gate-report", skip every fixture step and fail — so a flaky step could never be
# cured by the retry that exists to cure it.
cat > "$T/s3c.sh" <<'EOS'
step gate-report bash -c '[ -z "${AUTONOMOUS_GATE_ONLY+set}" ] || { echo "LEAKED=$AUTONOMOUS_GATE_ONLY"; exit 1; }'
step_skippable vm-lane-proof bash -c '[ -z "${AUTONOMOUS_GATE_ONLY+set}" ] || { echo "LEAKED=$AUTONOMOUS_GATE_ONLY"; exit 1; }'
EOS
out="$(AUTONOMOUS_GATE_ONLY="gate-report vm-lane-proof" drive "$T/s3c.sh")"
case "$out" in *"✓ gate-report"*"✓ vm-lane-proof"*) ok "a retried step's child does not inherit AUTONOMOUS_GATE_ONLY" ;; *) no "the retry list leaked into a step's environment (got: $out)" ;; esac

# The fixture job and the foreground both have to make progress before collection. A fixture
# failure must contribute its original step name and diagnostic to the parent verdict.
cat > "$T/fixture-overlap.sh" <<'EOS'
await_marker() {
  local attempt
  for attempt in {1..100}; do
    [ ! -e "$1" ] || return 0
    sleep 0.05
  done
  return 1
}
fixture_check() {
  touch "$gate_tmp/started"
  await_marker "$gate_tmp/foreground-ran" || return 8
  echo FIXTURE-FAILURE
  return 9
}
foreground_check() {
  await_marker "$gate_tmp/started" && touch "$gate_tmp/foreground-ran"
}
run_checks() { step running-in-fixture fixture_check; }
start_fixture_checks agent agent_fixture_pid run_checks
other_checks() { step other-fixture true; }
start_fixture_checks script script_fixture_pid other_checks
step running-in-foreground foreground_check
collect_fixture_checks agent agent_fixture_pid || exit 2
collect_fixture_checks script script_fixture_pid || exit 2
EOS
out="$(drive "$T/fixture-overlap.sh")"; rep="$(printf '%s' "$out" | report)"
case "$out" in *"✓ running-in-foreground"*"✓ other-fixture"*"HEALTH GATE: RED — running-in-fixture"*) ok "foreground and fixture checks overlap and the fixture failure REDs the gate" ;; *) no "overlap or verdict was lost (got: $out)" ;; esac
case "$rep" in *"running-in-fixture (rc=9)"*FIXTURE-FAILURE*) ok "the fixture's exit status and diagnostic survive collection" ;; *) no "fixture diagnostics were lost (got: $rep)" ;; esac

cat > "$T/fixture-retry.sh" <<'EOS'
run_checks() {
  step untouched-fixture false
  step selected-fixture true
}
start_fixture_checks agent agent_fixture_pid run_checks
step untouched-foreground false
collect_fixture_checks agent agent_fixture_pid || exit 2
EOS
out="$(AUTONOMOUS_GATE_ONLY="selected-fixture" drive "$T/fixture-retry.sh")"
case "$out" in *untouched*|*RED*) no "fixture retry ran an unselected step (got: $out)" ;; *"✓ selected-fixture"*) ok "a fixture retry runs just the selected step" ;; *) no "the selected fixture did not run (got: $out)" ;; esac

cat > "$T/fixture-abort.sh" <<'EOS'
run_checks() { exit 7; }
start_fixture_checks agent agent_fixture_pid run_checks
collect_fixture_checks agent agent_fixture_pid || exit 2
EOS
out="$(drive "$T/fixture-abort.sh" 2>&1)"; rc=$?
if [ "$rc" -eq 2 ] && [[ "$out" == *"did not produce a verdict (exit 7)"* ]]; then
  ok "a fixture job without results fails closed"
else
  no "an interrupted fixture job can pass (rc=$rc, got: $out)"
fi

cat > "$T/fixture-cleanup.sh" <<'EOS'
wait_for() {
  local attempt
  for attempt in {1..100}; do
    [ ! -e "$1" ] || return 0
    sleep 0.05
  done
  return 1
}
run_checks() {
  step pending-fixture bash -c '
    trap '"'"'touch "$1/stopped"; exit 0'"'"' TERM
    touch "$1/started"
    while :; do sleep 1; done
  ' bash "$CANCEL_DIR"
}
start_fixture_checks agent agent_fixture_pid run_checks
wait_for "$CANCEL_DIR/started" || exit 2
old_tmp="$gate_tmp"
cleanup_gate
agent_fixture_pid=""
wait_for "$CANCEL_DIR/stopped" && [ ! -e "$old_tmp" ] && echo FIXTURE-CLEANED || exit 2
EOS
out="$(CANCEL_DIR="$T" drive "$T/fixture-cleanup.sh" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [[ "$out" == *FIXTURE-CLEANED* ]]; then
  ok "gate cleanup signals the running fixture command and removes its output"
else
  no "fixture cleanup left a job or its output (rc=$rc, got: $out)"
fi

# --- 4. all green: no verdict, no report ----------------------------------------------------------------
cat > "$T/s4.sh" <<'EOS'
step all-good   bash -c 'echo "GREENDECOY"'
step also-good  bash -c 'echo "fine"'
EOS
out="$(drive "$T/s4.sh")"
case "$out" in *"HEALTH GATE: RED"*)   no "an all-green run printed a RED verdict (got: $out)" ;; *) ok "an all-green run prints no RED verdict" ;; esac
case "$out" in *"failing output"*)     no "an all-green run printed a failing-output block" ;;    *) ok "an all-green run prints no failing-output block" ;; esac
case "$out" in *"GREENDECOY"*)         no "a passing step's output leaked to the gate's stdout" ;; *) ok "passing steps stay quiet on stdout" ;; esac

# --- 5. Reader's no-root deep-link regression must remain in the unit lane (W20.deeplink-isolation) -------
# The environmental exclusion once made this test invisible on machines with a saved archive bookmark. Its
# fixture-defaults seam is now safe, but deleting the skip alone is fragile: a later gate edit could quietly
# restore it. Inspect the executable `step reader` line rather than comments, then the real gate run proves
# the named XCTest executes.
echo
echo "== Reader no-root deep-link coverage is active =="
reader_step="$(grep -E '^[[:space:]]*step[[:space:]]+reader[[:space:]]' "$GATE")"
[ -n "$reader_step" ] || { echo "FATAL: could not find the executable reader step in $GATE"; exit 1; }
# Since 2026-12-10 the step runs app-unit-tests.sh, which owns the xcodebuild arguments (section 6
# below asserts them exactly); inspect the step line together with that script's Reader case.
reader_case="$(grep -E '^[[:space:]]*reader\)' "$HERE/../app-unit-tests.sh")"
case "$reader_step" in
  *'-only-testing:ArchiveReaderTests'*) ok "Reader gate selects ArchiveReaderTests" ;;
  *'app-unit-tests.sh" reader'*)
    case "$reader_case" in
      *'target=ArchiveReaderTests;'*) ok "Reader gate selects ArchiveReaderTests (through app-unit-tests.sh)" ;;
      *) no "app-unit-tests.sh's reader case no longer selects ArchiveReaderTests (got: $reader_case)" ;;
    esac
    reader_step="$reader_step $(cat "$HERE/../app-unit-tests.sh")" ;;
  *) no "Reader gate no longer selects ArchiveReaderTests (got: $reader_step)" ;;
esac
case "$reader_step" in
  *'-skip-testing:ArchiveReaderTests/DeepLinkTests/testRevealAndSelectNoRoot'*)
    no "Reader gate excludes DeepLinkTests.testRevealAndSelectNoRoot — W20 regression coverage is disabled" ;;
  *) ok "Reader gate does not exclude DeepLinkTests.testRevealAndSelectNoRoot" ;;
esac

# --- 6. EVERY prove-*.sh is either a gate step or an explicit, honest exclusion (W26.fixwarn-fu1) ---------
#
# WHY THIS LIVES HERE. Five separate hand-sweeps wired harnesses into the gate and each one found the
# previous sweep had missed some: `f64649b` took four, W26.fixwarn a fifth, and counting them to justify the
# word "fifth" found SEVEN more that nothing ran (prove-compact.sh had been RED *and* unwatched for weeks).
# An unrun test is worse than none: it reads as coverage in review and asserts nothing at runtime. The class
# only closes if something ASSERTS the property, so harness #14 cannot land unwatched.
#
# It has to live in a step that is independently wired. Putting it in the harness it is asserting about is
# circular and inert — unwire that step and the assertion stops running too, which is precisely the failure
# being closed. This file is wired for its own unrelated reason (W27.gatetail), so it is the natural home.
echo
echo "== every prove-*.sh is watched or explicitly excluded =="

TESTS_DIR="$HERE"

# wired <gate-file> <harness-basename> — true iff the gate INVOKES it via step/step_skippable.
# A COMMENT mentioning it does not count. That is not hypothetical: on 2026-08-10 three of the seven
# unwatched harnesses had a reference a `grep -l` would have scored as wired, and all three were prose
# (archive-suite-autonomous.sh:875, prove-daemon-dispatch.sh:5, next-review-unit.sh:45).
# Conservative by construction: a step whose path is assembled from a variable reads as UNWIRED and REDs.
# That is the right direction — the RED lands on whoever just edited the gate, loudly, not on an incident.
wired() {
  local esc; esc="$(printf '%s' "$2" | sed 's/[].[^$*\\]/\\&/g')"
  grep -Eq "^[^#]*[[:space:]]*step(_skippable)?[[:space:]]+.*tests/$esc" "$1"
}

# --- 5a. the predicate has teeth: prove it before trusting its verdict on the real files ---
cat > "$T/gate-pos.sh" <<'EOG'
step synth-proof bash "$ROOT/ops/autonomous/tests/prove-synthetic.sh"
EOG
cat > "$T/gate-pos2.sh" <<'EOG'
[ "${SOME_FLAG:-1}" = 1 ] && step_skippable synth bash "$ROOT/ops/autonomous/tests/prove-synthetic.sh"
EOG
cat > "$T/gate-neg.sh" <<'EOG'
#   * prove-synthetic.sh — a real harness, described here in prose and run by nothing.
# step synth-proof bash "$ROOT/ops/autonomous/tests/prove-synthetic.sh"   <- commented out, i.e. not wired
EOG
cat > "$T/gate-neighbour.sh" <<'EOG'
step other-proof bash "$ROOT/ops/autonomous/tests/prove-synthetic-extra.sh"
EOG
if wired "$T/gate-pos.sh"  prove-synthetic.sh; then ok "predicate: a real \`step\` invocation counts as wired"; else no "predicate: missed a plain step invocation"; fi
if wired "$T/gate-pos2.sh" prove-synthetic.sh; then ok "predicate: a conditional \`step_skippable\` counts as wired"; else no "predicate: missed a conditional step_skippable"; fi
if wired "$T/gate-neg.sh"  prove-synthetic.sh; then no "predicate: a COMMENT-ONLY mention was counted as wired — the exact 2026-08-10 near-miss"; else ok "predicate: a comment-only mention does NOT count as wired"; fi
if wired "$T/gate-neighbour.sh" prove-synthetic.sh; then no "predicate: prove-synthetic-extra.sh was mistaken for prove-synthetic.sh"; else ok "predicate: a longer neighbour name is not mistaken for a shorter one"; fi

# --- 5b. the exclusion list must exist, be unique, and be machine-readable ---
MARK='# GATE-UNWATCHED-BY-DESIGN:'
n_mark="$(grep -cF "$MARK" "$GATE")"
[ "$n_mark" -ge 1 ] || { echo "FATAL: no '$MARK' line in health-gate.sh — the exclusion list is the other half of this assertion; without it every unwired harness would look like an error and the gate could not express a legitimate exclusion at all"; exit 1; }
if [ "$n_mark" = 1 ]; then ok "exactly one '$MARK' line in health-gate.sh"; else no "$n_mark '$MARK' lines — only the first is read, so the others silently exempt nothing"; fi
EXCLUDED="$(grep -F "$MARK" "$GATE" | head -1 | sed "s|^.*$MARK||")"
[ -n "$(printf '%s' "$EXCLUDED" | tr -d '[:space:]')" ] || { echo "FATAL: the '$MARK' line is empty — prove-daemon.sh at minimum belongs there"; exit 1; }

# --- 5c. the list may not lie: every name on it must exist and must NOT be wired ---
for h in $EXCLUDED; do
  if [ -f "$TESTS_DIR/$h" ]; then ok "excluded harness exists on disk: $h"
  else no "the exclusion list names $h, which is not in ops/autonomous/tests/ — a stale entry silently exempts nothing, and would hide a renamed harness"; fi
  if wired "$GATE" "$h"; then no "$h is BOTH a gate step and on the exclusion list — one of the two is wrong, and the list is what reviewers read"; else ok "excluded harness is genuinely not a step: $h"; fi
done

# --- 5d. the real property ---
# Vacuity guard first: a glob that matched nothing would pass every assertion below and prove nothing —
# the failure mode this whole harness family exists to catch. This file must be in its own enumeration.
SELF="$(basename "$0")"
n_h=0; saw_self=0; unwatched=""
for f in "$TESTS_DIR"/prove-*.sh; do
  [ -f "$f" ] || continue
  n_h=$((n_h+1)); b="$(basename "$f")"
  [ "$b" = "$SELF" ] && saw_self=1
  wired "$GATE" "$b" && continue
  case " $EXCLUDED " in *" $b "*) continue ;; esac
  unwatched="$unwatched $b"
done
[ "$n_h" -gt 0 ] || { echo "FATAL: found no prove-*.sh in $TESTS_DIR — the enumeration is broken, so section 5 proved nothing"; exit 1; }
if [ "$saw_self" = 1 ]; then ok "the enumeration reached the right directory ($n_h harnesses, including this one)"
else no "the enumeration ($n_h files) does not contain $SELF — it is looking at the wrong directory, so its verdict is meaningless"; fi
if [ -z "$unwatched" ]; then
  ok "all $n_h prove-*.sh harnesses are either a gate step or an explicitly-listed exclusion"
else
  no "harness(es) run by NOTHING and not on the exclusion list:$unwatched — wire each as a \`step\` in health-gate.sh, or add it to the '$MARK' line WITH its reason in the prose above that line. An unrun test reads as coverage and asserts nothing."
fi

# --- 6. Only a confirmed macOS cache-cleanup interruption retries an app-hosted unit suite ---
unit_fixture="$T/Unit fixture"
mkdir -p "$unit_fixture/ops/autonomous" "$unit_fixture/ArchiveNotes/macOS" "$unit_fixture/ArchiveReader/macOS" \
  "$T/unit-bin" "$T/Unit.xcresult"
cp "$HERE/../app-unit-tests.sh" "$unit_fixture/ops/autonomous/" || exit 1
# The fake commands do no builds and take no live lock.
: > "$unit_fixture/ops/autonomous/heavy-enter.sh"
cat > "$T/unit-bin/xcodegen" <<'EOS'
#!/bin/bash
exit 0
EOS
cat > "$T/unit-bin/xcodebuild" <<'EOS'
#!/bin/bash
if [ -s "$UNIT_CALLS" ]; then rc="$UNIT_SECOND_RC"; else rc="$UNIT_FIRST_RC"; fi
printf '%s\n' "$*" >> "$UNIT_CALLS"
[ -z "$UNIT_RESULT" ] || printf 'Test session results, code coverage, and logs:\n\t%s\n' "$UNIT_RESULT"
exit "$rc"
EOS
cat > "$T/unit-bin/xcrun" <<'EOS'
#!/bin/bash
[ "$*" = "xcresulttool get test-results summary --path $UNIT_RESULT" ] || exit 1
printf '%s\n' "$UNIT_SUMMARY"
EOS
cat > "$T/unit-bin/log" <<'EOS'
#!/bin/bash
printf '%s\n' "$UNIT_EVENT"
EOS
chmod +x "$T/unit-bin/"*

unit_case() {
  local app="$1" name="$2" first="$3" second="$4" summary="$5" event="$6" expected_rc="$7" expected_runs="$8" rc=0 args
  case "$app" in
    reader) args='test -scheme ArchiveReader -destination platform=macOS -only-testing:ArchiveReaderTests -derivedDataPath ./build/gate-DD' ;;
    notes)  args='test -scheme ArchiveNotesUnit -destination platform=macOS -only-testing:ArchiveNotesTests -derivedDataPath ./build/gate-DD' ;;
  esac
  : > "$T/unit-calls"
  PATH="$T/unit-bin:$PATH" UNIT_CALLS="$T/unit-calls" UNIT_RESULT="${9-$T/Unit.xcresult}" \
    UNIT_FIRST_RC="$first" UNIT_SECOND_RC="$second" UNIT_SUMMARY="$summary" UNIT_EVENT="$event" \
    bash "$unit_fixture/ops/autonomous/app-unit-tests.sh" "$app" > "$T/unit-output" 2>&1 || rc=$?
  if [ "$rc" -eq "$expected_rc" ] && [ "$(wc -l < "$T/unit-calls")" -eq "$expected_runs" ] &&
    ! grep -qvFx "$args" "$T/unit-calls"; then
    ok "$app: $name"
  else
    no "$app: $name (rc=$rc; calls: $(cat "$T/unit-calls"); output: $(cat "$T/unit-output"))"
  fi
}
for app in notes reader; do
  case "$app" in
    notes)  tgt=ArchiveNotesTests;  other=ArchiveReaderTests; bundle=com.archivelabapp.notebook;  other_bundle=com.archivelabapp.reader ;;
    reader) tgt=ArchiveReaderTests; other=ArchiveNotesTests;  bundle=com.archivelabapp.reader; other_bundle=com.archivelabapp.notebook ;;
  esac
  killed="{\"failedTests\":1,\"testFailures\":[{\"targetName\":\"$tgt\",\"failureText\":\"Test crashed with signal kill.\"}]}"
  mixed="{\"failedTests\":2,\"testFailures\":[{\"targetName\":\"$tgt\",\"failureText\":\"Test crashed with signal kill.\"},{\"targetName\":\"$tgt\",\"failureText\":\"Expectation failed.\"}]}"
  wrong_target="{\"failedTests\":1,\"testFailures\":[{\"targetName\":\"$other\",\"failureText\":\"Test crashed with signal kill.\"}]}"
  cache_event="CacheDeleteAppContainerCaches requesting termination assertion for $bundle"
  other_event="CacheDeleteAppContainerCaches requesting termination assertion for $other_bundle"
  unit_case "$app" 'a green run needs one attempt' 0 0 '' '' 0 1
  unit_case "$app" 'the confirmed cache kill reruns the full suite' 65 0 "$killed" "$cache_event" 0 2
  unit_case "$app" 'the second result is authoritative' 65 65 "$killed" "$cache_event" 65 2
  unit_case "$app" 'an unexplained SIGKILL stays red' 65 0 "$killed" '' 65 1
  unit_case "$app" "another app's cache kill stays red" 65 0 "$killed" "$other_event" 65 1
  unit_case "$app" "a kill in another app's target stays red" 65 0 "$wrong_target" "$cache_event" 65 1
  unit_case "$app" 'a separate assertion failure stays red' 65 0 "$mixed" "$cache_event" 65 1
  unit_case "$app" 'a build error without a test result stays red' 65 0 "$killed" "$cache_event" 65 1 ''
done
: > "$T/unit-calls"; rc=0
PATH="$T/unit-bin:$PATH" UNIT_CALLS="$T/unit-calls" bash "$unit_fixture/ops/autonomous/app-unit-tests.sh" processor \
  > "$T/unit-output" 2>&1 || rc=$?
if [ "$rc" -eq 2 ] && [ ! -s "$T/unit-calls" ]; then ok 'an unknown app is refused without a test run'
else no "an unknown app is refused without a test run (rc=$rc; calls: $(cat "$T/unit-calls"))"; fi

echo
echo "=================== $PASS passed, $FAIL failed ==================="
[ "$FAIL" -eq 0 ]
