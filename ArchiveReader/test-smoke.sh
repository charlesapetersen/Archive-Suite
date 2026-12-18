#!/bin/bash
# test-smoke.sh — Archive Reader Tier-1 smoke test (cheap, repeatable regression gate).
#
# Build + run the unit-test suite. No OCR, no network, no corpus access (the Reader tests run on
# scratch copies, per its Core Directive). Prints PASS/FAIL + the executed test count.
#
#   xcodegen generate
#   xcodebuild test -scheme ArchiveReader -destination 'platform=macOS' -derivedDataPath ./build/DD
#
# A run log is kept under `.maintenance/test-results/` (gitignored).
# Usage: bash ArchiveReader/test-smoke.sh
set -uo pipefail
if [ -n "${CODEX_SANDBOX:-}" ]; then
  echo "This smoke launches an app; request execution outside the Codex sandbox." >&2
  exit 3
fi
. "$(dirname "$0")/../ops/autonomous/heavy-enter.sh"
export PATH="/opt/homebrew/bin:$PATH"

ROOT="$(cd "$(dirname "$0")" && pwd)"          # .../ArchiveReader (outer app dir)
PROJ="$ROOT/macOS"                              # inner XcodeGen project dir
LOGDIR="$ROOT/.maintenance/test-results"; mkdir -p "$LOGDIR"
TS=$(date +%Y%m%d-%H%M%S)
LOG="$LOGDIR/smoke-reader-$TS.log"

# UNATTENDED SAFETY (2026-07-30). This script's `xcodebuild test` runs the scheme's WHOLE test action, and
# the scheme includes ArchiveReaderUITests — so on the host it launches the XCUITest runner, drives the real
# app for minutes and raises the macOS "Automation Running" banner on the owner's screen. That is exactly
# what happened when a daemon session ran this script: the repo's own loop ("run the touched app's smoke
# test") led it straight into a host GUI takeover, and the PreToolUse hook could not see it because the
# command string it inspected was just "./test-smoke.sh".
#
# So the boundary lives HERE, at the source, not only in a string matcher: unattended runs get the unit
# bundle only. The UITests are not skipped, they MOVE — ops/gui/vm-gui-runner.sh reader xcuitest runs the
# same suite off-screen in the headless Tart VM, and the periodic health gate runs it there too.
ONLY=""
if [ "${ARCHIVE_UNATTENDED:-0}" = "1" ]; then
  ONLY="-only-testing:ArchiveReaderTests"
  echo "  (unattended: unit bundle only — ArchiveReaderUITests runs off-screen via ops/gui/vm-gui-runner.sh reader xcuitest)"
fi

# Local APFS-cloned SwiftPM cache (inside ArchiveSuiteRehearsal, which is in Codex's writable_roots)
# so fresh worktrees do not re-clone swift-snapshot-testing from GitHub and concurrent workers never
# share a live SourcePackages lock. Falls back seamlessly if unavailable or unwritable.
SPM_CACHE="${ARCHIVE_SPM_CACHE:-$HOME/Library/Caches/ArchiveSuiteRehearsal/vendor/spm-reader}"
SPM_LOCAL="$PROJ/build/DD/SourcePackages"
# Copy to a staging name, then publish with rename(2): after a partial `cp -cR` the target exists, so a fallback
# `cp -R` or an `mv` would nest the copy INSIDE it (W52.ops-cold-worktree-caches review).
_spm_publish() { python3 -c 'import os, sys; os.rename(sys.argv[1], sys.argv[2])' "$1" "$2" 2>/dev/null; }
_spm_copy() { cp -cR "$1" "$2" 2>/dev/null || { rm -rf "$2"; cp -R "$1" "$2" 2>/dev/null; }; }
if [ ! -d "$SPM_LOCAL" ] && [ -d "$SPM_CACHE" ]; then
  mkdir -p "$(dirname "$SPM_LOCAL")"
  _spm_tmp="$SPM_LOCAL.tmp.$$"
  _spm_copy "$SPM_CACHE" "$_spm_tmp" && _spm_publish "$_spm_tmp" "$SPM_LOCAL"
  rm -rf "$_spm_tmp"
fi

echo "=== Archive Reader smoke test (build + unit tests) · $TS ==="
( cd "$PROJ" && xcodegen generate --use-cache >/dev/null 2>&1 \
   && xcodebuild test -scheme ArchiveReader -destination 'platform=macOS' -derivedDataPath ./build/DD COMPILER_INDEX_STORE_ENABLE=NO $ONLY ) \
   >"$LOG" 2>&1
rc=$?

# Seed the local SwiftPM cache atomically after a successful build if not yet populated.
if [ "$rc" -eq 0 ] && [ -d "$SPM_LOCAL" ] && [ ! -d "$SPM_CACHE" ]; then
  if mkdir -p "$(dirname "$SPM_CACHE")" 2>/dev/null; then
    _spm_tmp="$SPM_CACHE.tmp.$$"
    _spm_copy "$SPM_LOCAL" "$_spm_tmp" && _spm_publish "$_spm_tmp" "$SPM_CACHE"
    rm -rf "$_spm_tmp"
  fi
fi

# Aggregate executed-tests count across the suites (last "Executed N tests" line is the total).
count=$(grep -Eo 'Executed [0-9]+ test[s]?' "$LOG" | tail -1)

if [ "$rc" -eq 0 ] && grep -q "TEST SUCCEEDED" "$LOG"; then
  echo "SMOKE (reader): PASS — ${count:-tests executed}"
  echo "  run log: $LOG"
  exit 0
else
  echo "SMOKE (reader): FAIL — ${count:-no test count parsed}"
  echo "  failure log: $LOG"
  grep -E 'error:|failed|TEST FAILED|BUILD FAILED' "$LOG" | tail -20
  exit 1
fi
