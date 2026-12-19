#!/bin/bash
# Scratch replay of the optional Vision-first photo pilot across an interrupted run.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/require-unsandboxed.sh"
set -euo pipefail
cd "$(dirname "$0")/.."
source "$PWD/scripts/test-report-wait.sh"

bin="${ARCHIVEPROC_TEST_BINARY:-$PWD/macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor}"
[ -x "$bin" ] || { echo "ArchiveProcessor is not built" >&2; exit 1; }

work=$(mktemp -d)
source "$PWD/scripts/test-child.sh"
processor_test_init "$work"
for enabled in NO YES; do
    run="$work/$enabled"
    mkdir "$run"
    report="$run/result.txt"
    log="$run/app.log"

    ARCHIVEPROC_HEADLESS=1 ARCHIVEPROC_TEST_BACKUP_ROOT="$run/backup" \
        VISION_PHOTO_RETRY_TEST=1 VISION_PHOTO_RETRY_TEST_STATE="$run/state" VISION_PHOTO_RETRY_TEST_OUT="$report" \
        processor_test_start pid "$bin" -visionPhotoRetry "$enabled" -visionUseLLMJudgment NO \
            -visionLanguages en-US -visionFastRecognition NO -visionMinimumConfidence 0 -visionCustomVocabulary "" \
            -readerLanguages "(ja)" \
        >"$log" 2>&1

    wait_for_test_report "$report" "$log" "$pid" "Vision photo retry ($enabled)" "VISION_PHOTO_RETRY" 120
    cat "$report"
    grep -q '^ALL PASS$' "$report"
done
