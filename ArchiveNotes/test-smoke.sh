#!/bin/bash
# test-smoke.sh — Archive Notes Tier-1 smoke test (cheap, repeatable regression gate).
#
# Build + run the unit-test suite. No network, no corpus access.
# Prints PASS/FAIL + the executed test count.
#
# File safety: see GUI_SAFETY.md — no test/GUI drive ever writes the real store
# or corpus; NotesTagProjector's DEBUG scratch-write guard enforces it. The
# durable-link E2E lives in DurableLinkE2ETests + scripts/e2e-durable-links.sh.
#
#   xcodegen generate
#   xcodebuild test -scheme ArchiveNotesUnit -destination 'platform=macOS' \
#     -only-testing:ArchiveNotesTests -derivedDataPath ./build/DD
#
# A run log is kept under `.maintenance/test-results/` (gitignored).
# Usage: bash ArchiveNotes/test-smoke.sh
set -uo pipefail
if [ -n "${CODEX_SANDBOX:-}" ]; then
  echo "This smoke launches an app; request execution outside the Codex sandbox." >&2
  exit 3
fi
. "$(dirname "$0")/../ops/autonomous/heavy-enter.sh"
export PATH="/opt/homebrew/bin:$PATH"

ROOT="$(cd "$(dirname "$0")" && pwd)"          # .../ArchiveNotes (outer app dir)
PROJ="$ROOT/macOS"                              # inner XcodeGen project dir
LOGDIR="$ROOT/.maintenance/test-results"; mkdir -p "$LOGDIR"
TS=$(date +%Y%m%d-%H%M%S)
LOG="$LOGDIR/smoke-notes-$TS.log"

# GUI SAFETY (W9.c4, 2026-08-20). The whole scheme includes ArchiveNotesUITests, which drives an app and
# must stay an explicit off-screen VM action. This inexpensive smoke gate is ALWAYS the app-hosted unit
# bundle — not only when a daemon happens to set ARCHIVE_UNATTENDED. The unit-test host suppresses its own
# window; the GUI suite remains opt-in at `ops/gui/vm-gui-runner.sh notes xcuitest`.
UNIT_TEST_SELECTOR=(-only-testing:ArchiveNotesTests)

# Local APFS-cloned SwiftPM cache (W52.ops-cold-worktree-caches, as in ArchiveReader/test-smoke.sh) so fresh
# worktrees do not re-clone swift-cmark from GitHub and concurrent workers never share a live SourcePackages
# lock. Falls back seamlessly if unavailable or unwritable.
SPM_CACHE="${ARCHIVE_NOTES_SPM_CACHE:-$HOME/Library/Caches/ArchiveSuiteRehearsal/vendor/spm-notes}"
SPM_LOCAL="$PROJ/build/DD/SourcePackages"
# Copy to a staging name, then publish with rename(2): after a partial `cp -cR` the target exists, so a fallback
# `cp -R` or an `mv` would nest the copy INSIDE it.
_spm_publish() { python3 -c 'import os, sys; os.rename(sys.argv[1], sys.argv[2])' "$1" "$2" 2>/dev/null; }
_spm_copy() { cp -cR "$1" "$2" 2>/dev/null || { rm -rf "$2"; cp -R "$1" "$2" 2>/dev/null; }; }
if [ ! -d "$SPM_LOCAL" ] && [ -d "$SPM_CACHE" ]; then
  mkdir -p "$(dirname "$SPM_LOCAL")"
  _spm_tmp="$SPM_LOCAL.tmp.$$"
  _spm_copy "$SPM_CACHE" "$_spm_tmp" && _spm_publish "$_spm_tmp" "$SPM_LOCAL"
  rm -rf "$_spm_tmp"
fi

echo "=== Archive Notes smoke test (build + unit tests) · $TS ==="
( cd "$PROJ" && xcodegen generate --use-cache >/dev/null 2>&1 \
   && xcodebuild test -scheme ArchiveNotesUnit -destination 'platform=macOS' "${UNIT_TEST_SELECTOR[@]}" -derivedDataPath ./build/DD COMPILER_INDEX_STORE_ENABLE=NO ) \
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
  echo "SMOKE (notes): PASS — ${count:-tests executed}"
  echo "  run log: $LOG"
  exit 0
else
  echo "SMOKE (notes): FAIL — ${count:-no test count parsed}"
  echo "  failure log: $LOG"
  grep -E 'error:|failed|TEST FAILED|BUILD FAILED' "$LOG" | tail -20
  exit 1
fi
