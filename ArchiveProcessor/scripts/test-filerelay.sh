#!/bin/bash
# test-filerelay.sh — key-free, $0 offline test of the FileRelay relay contract.
#
# Launches the built Mac app with FILERELAY_TESTMODE=1 (the headless FileRelayTestDriver), which drives
# FileRelayReceiver.scanOnce() through the never-lose-a-photo invariants + the v2 amendments (A1–A11)
# against a temp relay dir — no OCR, API key or external service. Waits for the driver's DONE.txt, then asserts
# results.json with relay_assert.py. Outputs under .maintenance/test-results/ (gitignored).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/require-unsandboxed.sh"   # no app launch inside the Codex sandbox (2026-10-05)
set -uo pipefail
cd "$(dirname "$0")/.."
REPO="$PWD"
BIN="$REPO/macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor"
[ -x "$BIN" ] || { echo "no built app at $BIN — run: (cd macOS && xcodegen generate && xcodebuild -scheme ArchiveProcessor -configuration Debug -derivedDataPath ./build/DD build)"; exit 1; }

OUT="$REPO/.maintenance/test-results/filerelay-$(date +%Y%m%d-%H%M%S)"
ROOT="$OUT/relay"
mkdir -p "$OUT"
echo "=== FileRelay offline invariant test · $(date '+%Y-%m-%d %H:%M:%S') ==="
echo "out: $OUT"

export FILERELAY_S190_FIXTURES="$OUT/phone-markers"
queue_status=0
# Still run the real receiver when the phone's roster assertion fails.
bash "$REPO/scripts/test-ios-capture-queue.sh" >"$OUT/phone.log" 2>&1 || queue_status=$?

source "$PWD/scripts/test-child.sh"
processor_test_init
# The S-257 case binds the real LAN listener for loopback. Isolate its credential and keep adb
# reverse away from any connected device.
scratch_token="$(python3 -c 'import secrets; print("".join(secrets.choice("ABCDEFGHJKMNPQRSTUVWXYZ23456789") for _ in range(32)))')" || exit 1
ANDROID_SERIAL=archive-filerelay-test-no-device \
ARCHIVEPROC_HEADLESS=1 \
ARCHIVEPROC_TEST_BACKUP_ROOT="$OUT/backup" \
FILERELAY_TESTMODE=1 \
FILERELAY_RELAYROOT="$ROOT" \
FILERELAY_TESTOUT="$OUT" \
FILERELAY_TESTDONE="$OUT/DONE.txt" \
  processor_test_start pid "$BIN" -LiveCaptureLANToken "$scratch_token" -LiveCaptureToken "${scratch_token:0:6}" >"$OUT/app.log" 2>&1
# Up to ~180s: a freshly-built unsigned binary can take ~80s to clear XProtect on first launch before
# onAppear fires (the driver itself runs in <1s once started).
for i in $(seq 1 180); do [ -f "$OUT/DONE.txt" ] && break; sleep 1; done
processor_test_stop "$pid" || exit 1

echo "driver: $(cat "$OUT/DONE.txt" 2>/dev/null || echo '(no marker — timed out; see app.log)')"
python3 "$REPO/scripts/relay_assert.py" "$OUT/results.json" || exit $?
exit "$queue_status"
