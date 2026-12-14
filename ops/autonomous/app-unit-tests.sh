#!/usr/bin/env bash
# An app-hosted unit suite for the health gate: app-unit-tests.sh reader|notes.
# macOS may terminate the hidden app host while clearing app caches on a low-space Mac
# (Notes 2026-12-08; Reader 2026-12-10, which parked the engine). Retry the whole suite once,
# and only when both the Xcode result and the macOS log confirm that interruption.
set -uo pipefail
. "$(dirname "$0")/heavy-enter.sh"
case "${1:-}" in
  reader) app_dir=ArchiveReader; scheme=ArchiveReader;    target=ArchiveReaderTests; bundle=com.archivelabapp.reader; label=Reader ;;
  notes)  app_dir=ArchiveNotes;  scheme=ArchiveNotesUnit; target=ArchiveNotesTests;  bundle=com.archivelabapp.notebook;  label=Notes ;;
  *) echo "usage: $0 reader|notes" >&2; exit 2 ;;
esac
cd "$(dirname "$0")/../../$app_dir/macOS" || exit 2
xcodegen generate >/dev/null 2>&1 || exit $?

output="$(mktemp)" || exit 2
trap 'rm -f "$output"' EXIT
test_args=(test -scheme "$scheme" -destination 'platform=macOS'
           -only-testing:"$target" -derivedDataPath ./build/gate-DD)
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
event="CacheDeleteAppContainerCaches requesting termination assertion for $bundle"
if xcrun xcresulttool get test-results summary --path "$result" | TARGET="$target" python3 -c '
import json
import os
import sys

summary = json.load(sys.stdin)
failures = summary.get("testFailures", [])
sys.exit(not (failures and len(failures) == summary.get("failedTests") and all(
    failure.get("targetName") == os.environ["TARGET"]
    and failure.get("failureText") == "Test crashed with signal kill."
    for failure in failures
)))
' && log show --start "$started" --end "$finished" --style compact \
    --predicate "process == \"runningboardd\" AND eventMessage CONTAINS \"Terminating with context:\" AND eventMessage CONTAINS \"$event\"" | \
    grep -F "$event" >/dev/null; then
  echo "macOS cache cleanup terminated the $label test host. Retrying the $label unit suite once."
  xcodebuild "${test_args[@]}"
  exit $?
fi
exit "$rc"
