#!/usr/bin/env bash
# prove-processor-launch-gate.sh — W28.cert-fu3 proof that the free Processor gate runs its new artifact.
# A build can succeed while the signed app aborts before main. This invokes the real recovery harness with a
# scratch executable that does exactly that, then checks the harness fails as a launch failure — no app,
# OCR, network, GUI, or real corpus involved.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
GATE="$ROOT/ops/autonomous/health-gate.sh"
RECOVERY="$ROOT/ArchiveProcessor/scripts/test-recovery.sh"
[ -f "$GATE" ] && [ -x "$RECOVERY" ] || { echo "FATAL: gate or recovery harness missing" >&2; exit 1; }

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf '  ok  %s\n' "$1"; }
no() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1"; }

echo "== Processor launch gate =="

launch_lines="$(grep -c '^step processor-launch ' "$GATE" || true)"
if [ "$launch_lines" = 1 ]; then
    ok "health gate has exactly one processor-launch step"
else
    no "expected one processor-launch step, found $launch_lines"
fi

launch_line="$(grep '^step processor-launch ' "$GATE" || true)"
case "$launch_line" in
    *'test-recovery.sh'*) ok "launch step invokes the scratch-only recovery harness" ;;
    *) no "launch step does not invoke test-recovery.sh" ;;
esac

build_number="$(grep -n '^step processor-build ' "$GATE" | cut -d: -f1)"
launch_number="$(grep -n '^step processor-launch ' "$GATE" | cut -d: -f1)"
if [ -n "$build_number" ] && [ -n "$launch_number" ] && [ "$build_number" -lt "$launch_number" ]; then
    ok "build step precedes the launch of its artifact"
else
    no "processor-launch is not after processor-build"
fi

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

# Exercise the actual gate functions with a cached binary that only the fixture build can refresh.
# A retry across source revisions must build again, and a failed build must never launch the cache.
fixture="$T/fixture with spaces"
processor="$fixture/ArchiveProcessor"
relative_bin="build/gate-DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor"
binary="$processor/macOS/$relative_bin"
mkdir -p "$(dirname "$binary")" "$processor/scripts" "$T/tools"
export FIXTURE_BINARY="$binary" FIXTURE_TRACE="$T/trace"
cat > "$T/tools/xcodegen" <<'EOF'
#!/bin/bash
[ "$PWD" = "${FIXTURE_BINARY%%/build/*}" ] && [ "$*" = generate ]
EOF
cat > "$T/tools/xcodebuild" <<'EOF'
#!/bin/bash
set -eu
[ "$PWD" = "${FIXTURE_BINARY%%/build/*}" ]
[ "$*" = "-scheme ArchiveProcessor -configuration Debug -derivedDataPath ./build/gate-DD build" ]
echo build >> "$FIXTURE_TRACE"
if [ "${FIXTURE_BUILD_FAIL:-0}" = 1 ]; then
    echo "FIXTURE BUILD FAILED"
    exit 9
fi
printf 'fresh\n' > "$FIXTURE_BINARY"
EOF
chmod +x "$T/tools/xcodegen" "$T/tools/xcodebuild"
cat > "$processor/scripts/test-run-quit-resume.sh" <<'EOF'
#!/bin/bash
set -eu
echo "${0##*/}" >> "$FIXTURE_TRACE"
[ "$ARCHIVEPROC_TEST_BINARY" = "$FIXTURE_BINARY" ] && [ "$(cat "$ARCHIVEPROC_TEST_BINARY")" = fresh ]
EOF
cp "$processor/scripts/test-run-quit-resume.sh" "$processor/scripts/test-recovery.sh"

{
    echo 'set -uo pipefail'
    echo 'gate_tmp="$2"; LOG="$gate_tmp/failures"; : > "$LOG"; fails=""; ROOT="$3"; _gate_only="$1"'
    sed -n '/^step() {/,/^}/p; /^processor_build_status=/p; /^processor_gate_build() {/,/^}/p; /^processor_gate_test() {/,/^}/p; /^step processor-build /p; /^step processor-launch /p; /^step processor-run-quit-resume /p' "$GATE"
    echo 'cat "$LOG"; [ -z "$fails" ]'
} > "$T/fixture.sh"

run_fixture() {
    printf 'stale\n' > "$binary"
    : > "$FIXTURE_TRACE"
    (cd "$fixture" && PATH="$T/tools:$PATH" bash "$T/fixture.sh" "$1" "$T" "$fixture")
}

if out="$(run_fixture processor-run-quit-resume)" &&
    [[ "$out" == *"✓ processor-run-quit-resume"* && "$out" != *"── processor-build"* ]] &&
    [ "$(cat "$FIXTURE_TRACE")" = $'build\ntest-run-quit-resume.sh' ]; then
    ok "a quit/resume-only retry builds and runs the fresh artifact"
else
    no "a quit/resume-only retry did not build and run the fresh artifact: $out"
fi
if out="$(run_fixture '')" &&
    [ "$(cat "$FIXTURE_TRACE")" = $'build\ntest-recovery.sh\ntest-run-quit-resume.sh' ]; then
    ok "the full gate shares one build across Processor consumers"
else
    no "the full gate did not share one build across Processor consumers: $out"
fi
if out="$(FIXTURE_BUILD_FAIL=1 run_fixture 'processor-launch processor-run-quit-resume')"; then
    no "a retry passed despite a failed Processor build"
elif [[ "$out" == *"✗ processor-launch (rc=9)"*"✗ processor-run-quit-resume (rc=9)"*"FIXTURE BUILD FAILED"* ]] &&
    [ "$(cat "$FIXTURE_TRACE")" = build ]; then
    ok "a failed build keeps both requested tests red and the cached artifact is never launched"
else
    no "a failed build did not keep the requested tests red without launching the cache: $out"
fi

aborter="$T/abort-before-main"
printf '%s\n' '#!/usr/bin/env bash' 'echo PREMAIN-ABORT-SENTINEL >&2' 'exit 17' > "$aborter"
chmod +x "$aborter"

set +e
ARCHIVEPROC_TEST_BINARY="$aborter" "$RECOVERY" > "$T/output" 2>&1
rc=$?
set -e
if [ "$rc" -ne 0 ]; then
    ok "a pre-main abort makes the real recovery harness fail"
else
    no "a pre-main abort was accepted by the recovery harness"
fi
if grep -Eq 'Recovery data-safety test exited before writing its report after [0-9]+s; 0 checks completed; last check seen: \(no completed check logged\)' "$T/output"; then
    ok "the failure is diagnosed as an early exit before main"
else
    no "early-exit diagnostic missing: $(head -1 "$T/output")"
fi
if grep -q 'PREMAIN-ABORT-SENTINEL' "$T/output"; then
    ok "the injected binary, not a stale build/DD binary, was executed"
else
    no "the injected pre-main-abort binary was not observed"
fi
if grep -q '^ALL PASS$' "$T/output"; then
    no "the aborting binary produced an ALL PASS verdict"
else
    ok "no false PASS verdict is emitted after a pre-main abort"
fi

echo "=================== $PASS passed, $FAIL failed ==================="
[ "$FAIL" -eq 0 ]
