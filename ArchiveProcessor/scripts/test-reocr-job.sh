#!/bin/bash
# Key-free ($0) self-test of the Improve OCR dialog's one-file run (W44.reocr-processor): runs
# ReOCRJobTestDriver headless with a fake reader on Processor PDFs in a scratch folder. No model call, no network,
# no Keychain read, no window, never the corpus.
# Set REOCR_JOB_TEST_PROMPTS_ONLY=1 for the per-file reader settings checks.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/require-unsandboxed.sh"   # no app launch inside the Codex sandbox
set -euo pipefail
cd "$(dirname "$0")/.."

bin="$PWD/macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor"
if [ ! -x "$bin" ]; then
    echo "ArchiveProcessor is not built; run the documented Debug build first." >&2
    exit 1
fi

work=$(mktemp -d)
source "$PWD/scripts/test-child.sh"
processor_test_init "$work" unlock
report="$work/result.txt"
mkdir "$work/fixtures"
log="$work/app.log"
ARCHIVEPROC_HEADLESS=1 ARCHIVEPROC_TEST_BACKUP_ROOT="$work/backup" \
    REOCR_JOB_TEST=1 REOCR_JOB_TEST_OUT="$report" REOCR_JOB_TEST_DIR="$work/fixtures" \
    processor_test_start pid "$bin" >"$log" 2>&1

for _ in $(seq 1 60); do
    [ -f "$report" ] && break
    sleep 1
done

if [ ! -f "$report" ]; then
    echo "Improve OCR job test timed out." >&2
    tail -40 "$log" >&2
    exit 1
fi

cat "$report"
grep -q '^ALL PASS$' "$report"
