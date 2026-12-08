#!/usr/bin/env bash
# Notes' gate suite. macOS may terminate its hidden app host while clearing app caches.
set -uo pipefail
. "$(dirname "$0")/heavy-enter.sh"
cd "$(dirname "$0")/../../ArchiveNotes/macOS" || exit 2
xcodegen generate >/dev/null 2>&1 || exit $?

output="$(mktemp)" || exit 2
trap 'rm -f "$output"' EXIT
test_args=(test -scheme ArchiveNotesUnit -destination 'platform=macOS'
           -only-testing:ArchiveNotesTests -derivedDataPath ./build/gate-DD)
started="$(date '+%Y-%m-%d %H:%M:%S')"
xcodebuild "${test_args[@]}" 2>&1 | tee "$output"
rc=$?
[ "$rc" -eq 65 ] || exit "$rc"
finished="$(date '+%Y-%m-%d %H:%M:%S')"

# Keep Xcode's ordinary result bundle for diagnosis. Require both an exclusively SIGKILL test
# failure and a matching macOS termination in this run's window before retrying.
result="$(awk '/^Test session results, code coverage, and logs:$/ {
    getline; sub(/^[[:space:]]+/, ""); print; exit
}' "$output")"
[ -d "$result" ] || exit "$rc"
if xcrun xcresulttool get test-results summary --path "$result" | python3 -c '
import json
import sys

summary = json.load(sys.stdin)
failures = summary.get("testFailures", [])
sys.exit(not (failures and len(failures) == summary.get("failedTests") and all(
    failure.get("targetName") == "ArchiveNotesTests"
    and failure.get("failureText") == "Test crashed with signal kill."
    for failure in failures
)))
' && log show --start "$started" --end "$finished" --style compact \
    --predicate 'process == "runningboardd" AND eventMessage CONTAINS "Terminating with context:" AND eventMessage CONTAINS "CacheDeleteAppContainerCaches requesting termination assertion for com.archivenotes.app"' | \
    grep -F 'CacheDeleteAppContainerCaches requesting termination assertion for com.archivenotes.app' >/dev/null; then
  echo "macOS cache cleanup terminated the Notes test host. Retrying the Notes unit suite once."
  xcodebuild "${test_args[@]}"
  exit $?
fi
exit "$rc"
