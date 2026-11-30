#!/bin/bash
# From the project root, after building the temporary S-074 probe in Debug:
# bash verification/evidence/processor/W49.proc-s074-run.sh
# The normal headless-test guard acquires the heavy lock and rejects sandboxed app launches.
set -euo pipefail
source ArchiveProcessor/scripts/require-unsandboxed.sh
source ArchiveProcessor/scripts/test-child.sh
processor_test_init
scratch="$(mktemp -d)"
echo "S-074 scratch book outputs: $scratch"
mkdir -p "$scratch/output"
evidence=verification/evidence/processor
python3 "$evidence/W49.proc-s074-fixture.py" "$scratch/scans"
bin="$PWD/ArchiveProcessor/macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor"
for fault in 0 1; do
    run="$scratch/run-$fault"
    mkdir -p "$run/tmp"
    TMPDIR="$run/tmp" ARCHIVEPROC_HEADLESS=1 ARCHIVEPROC_TEST_BACKUP_ROOT="$run/backup" \
        TEXTLAYER_TEST=1 TEXTLAYER_TEST_STATE="$run/state" TEXTLAYER_TEST_OUT="$run/result.txt" \
        TEXTLAYER_TEST_KEEP="$scratch/output" TEXTLAYER_S074=1 TEXTLAYER_S074_INPUT="$scratch/scans" \
        TEXTLAYER_S074_FAIL="$fault" processor_test_start pid "$bin" >"$run/app.log" 2>&1
    for ((second=0; second<180; second++)); do
        [ -f "$run/result.txt" ] && break
        sleep 1
    done
    processor_test_stop "$pid"
    grep 'S-074' "$run/app.log" || true
    grep -E '^PASS S-074|^ALL PASS$|^FAIL' "$run/result.txt"
    grep -qx 'ALL PASS' "$run/result.txt"
done
grep -Fq 'complete=true; readable indices=[0, 2, 4]' "$scratch/run-0/app.log"
grep -Fq 'complete=false; readable indices=[0, 4]' "$scratch/run-1/app.log"
python3 "$evidence/W49.proc-s074-inspect.py" "$scratch/output"
