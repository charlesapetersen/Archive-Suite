#!/bin/bash
# W49.proc-s246-verify (S-246): the read-poorly check's Vision pass over the saved newspaper plans, through the app.
#
#   ArchiveProcessor/scripts/segbench/region_vision_crops.sh [plans dir]
#
# Runs the Debug Processor headless with NEWSPAPER_REGION_VISION (NewspaperLayoutTestDriver.regionVisionReport): for
# each plan under the plans dir (default: the 15 L9 plans layout_partition_plans.sh saved), the app's own
# VisionClient reads every image as `ReadQualityDisagreement.regionVisionText` does, timing each and noting each crop
# Vision's vertical-script check calls vertical, then the whole regionVisionText call, which says whether the page
# keeps its comparison. The plan images are only read; the report goes to the cache. No reader, network or money.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/require-unsandboxed.sh"
set -euo pipefail
cd "$(dirname "$0")/../.."
. ../ops/autonomous/heavy-enter.sh
CACHE="${ARCHIVE_BENCH_CACHE:-$HOME/Library/Caches/ArchiveSuiteRehearsal}"
plans="${1:-$CACHE/layout-partition-score/plans}"
out="$CACHE/region-vision-crops"
bin="$PWD/macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor"
[ -x "$bin" ] || { echo "Build the Debug Processor first"; exit 1; }
[ -d "$plans" ] || { echo "No plans at $plans: run layout_partition_plans.sh first"; exit 1; }
mkdir -p "$out"
rm -f "$out/report.txt" "$out/report.json"
work=$(mktemp -d)
source scripts/test-child.sh
processor_test_init "$work"
ARCHIVEPROC_HEADLESS=1 ARCHIVEPROC_TEST_BACKUP_ROOT="$work/backup" \
    NEWSPAPER_REGION_VISION="$plans" NEWSPAPER_REGION_VISION_OUT="$out" \
    processor_test_start pid "$bin" > "$work/app.log" 2>&1
source scripts/test-report-wait.sh
wait_for_test_report "$out/report.txt" "$work/app.log" "$pid" region-vision REGIONVISION 1800
cat "$out/report.txt"
