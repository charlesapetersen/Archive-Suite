#!/bin/bash
# S-071 scratch reproduction: does an optional Ovis photo reread run while the handwriting lane holds a request to the
# user's own loopback server? Stand-in workers only; prints each side's request timeline, fresh and resumed.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/require-unsandboxed.sh"
set -euo pipefail
cd "$(dirname "$0")/.."
source "$PWD/scripts/test-report-wait.sh"

bin="${ARCHIVEPROC_TEST_BINARY:-$PWD/macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor}"
[ -x "$bin" ] || { echo "ArchiveProcessor is not built" >&2; exit 1; }

work=$(mktemp -d)
source "$PWD/scripts/test-child.sh"
processor_test_init "$work"
run="$work/overlap"
mkdir "$run"
report="$run/result.txt"
log="$run/app.log"

ARCHIVEPROC_HEADLESS=1 ARCHIVEPROC_TEST_BACKUP_ROOT="$run/backup" VISION_PHOTO_RETRY_TEST_MODE=overlap \
    VISION_PHOTO_RETRY_TEST=1 VISION_PHOTO_RETRY_TEST_STATE="$run/state" VISION_PHOTO_RETRY_TEST_OUT="$report" \
    processor_test_start pid "$bin" -visionPhotoRetry YES -visionUseLLMJudgment NO \
        -visionLanguages en-US -visionFastRecognition NO -visionMinimumConfidence 0 -visionCustomVocabulary "" \
    >"$log" 2>&1

wait_for_test_report "$report" "$log" "$pid" "Vision photo retry overlap" "VISION_PHOTO_RETRY" 180
cat "$report.timeline" 2>/dev/null || true
cat "$report"
grep -q '^ALL PASS$' "$report"
