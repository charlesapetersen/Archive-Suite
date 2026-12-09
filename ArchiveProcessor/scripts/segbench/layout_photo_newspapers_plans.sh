#!/bin/bash
# W46.layout-photo-newspapers, step 2: the app's own newspaper plans for the 19 photographed clippings.
#
#   ArchiveProcessor/scripts/segbench/layout_photo_newspapers_plans.sh pp|yolo|ppraw
#
# ppraw is PP-DocLayoutV3 on the uncorrected photograph (scan mode, no quad): what the quad buys, and what a plan
# would read on the pages whose quad the app cannot find.
# Runs the Debug Processor headless with NEWSPAPER_PLAN_DUMP (NewspaperLayoutTestDriver.dumpPlans) in photograph mode:
# the kind gate is recorded, then NewspaperPagePlan.prepare(photographed: true) with the chosen detector, so both
# detectors see the same quad-corrected image. A plan the app cannot make is recorded as its whole-page fallback.
# The images are only read; everything is written to $WORK/plans/<detector>/. The detector runs from a scratch model
# home: the shared runtime linked in, and for pp the lab's PP-DocLayoutV3 MLX copy (W46.layout-partition-score checked
# its tensors against the app's pin), for yolo the published doclayout-yolo-1280.tgz, which must be placed at
# $WORK/doclayout-yolo-1280.tgz (checked against the app's pinned size and SHA-256). No reader, network or money.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/require-unsandboxed.sh"
set -euo pipefail
det="${1:?pp, yolo or ppraw}"
case "$det" in pp|yolo) photo=1 ;; ppraw) photo=0 ;; *) echo "pp, yolo or ppraw"; exit 2 ;; esac
cd "$(dirname "$0")/../.."
. ../ops/autonomous/heavy-enter.sh
WORK="${ARCHIVE_BENCH_CACHE:-$HOME/Library/Caches/ArchiveSuiteRehearsal}/layout-photo-newspapers"
bin="$PWD/macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor"
lab="$HOME/.local/share/visionocr-ocrlab/layout/pp-doclayout-v3-mlx"
runtime="$HOME/Library/Application Support/ArchiveSuite/VisionOCRKit/Runtime"
[ -x "$bin" ] || { echo "Build the Debug Processor first"; exit 1; }
[ -x "$runtime/bin/python3" ] || { echo 'Missing shared runtime'; exit 1; }
[ -f "$WORK/pages.tsv" ] || { echo "Run layout_photo_newspapers.py pages first"; exit 1; }
python3 - "$WORK" <<'PY'
import hashlib, sys
from pathlib import Path
w = Path(sys.argv[1])
paths = dict(l.split('\t') for l in (w / 'pages.tsv').read_text().splitlines())
for line in (w / 'pages.sha256').read_text().splitlines():
    digest, pid = line.split('  ')
    assert hashlib.sha256(Path(paths[pid]).read_bytes()).hexdigest() == digest, pid
print(len(paths), 'pages, checked by sha256')
PY
home="$WORK/model-home"
mkdir -p "$home/Models" "$WORK/plans/$det"
[ -e "$home/Runtime" ] || ln -s "$runtime" "$home/Runtime"
if [ "$det" != yolo ]; then
    snapshot="$home/Models/hub/models--HashNuke--pp-doclayout-v3-mlx/snapshots/cd50996ad0c7e35a7e20c27480f99cec1822cf7b"
    mkdir -p "$snapshot"
    for f in config.json model.safetensors; do [ -e "$snapshot/$f" ] || ln -s "$lab/$f" "$snapshot/$f"; done
    [ "$(shasum -a 256 "$lab/config.json" | cut -d' ' -f1)" = 3cf834b91d23a756b1519bce4db42c09e852f3e35c35092dd5a3e253a50c071a ] \
        || { echo 'config differs from the pin'; exit 1; }
elif [ ! -d "$home/Models/doclayout-yolo-1280.mlmodelc" ]; then
    [ -f "$WORK/doclayout-yolo-1280.tgz" ] || { echo "Place the published doclayout-yolo-1280.tgz at $WORK first"; exit 1; }
    [ "$(stat -f %z "$WORK/doclayout-yolo-1280.tgz")" = 64147778 ] && \
    [ "$(shasum -a 256 "$WORK/doclayout-yolo-1280.tgz" | cut -d' ' -f1)" = 99c62ee608f9f5d63fcaf21295d102b918c1545d6b6f275dac2d8669de8eeec9 ] \
        || { echo 'the archive is not the pinned download'; exit 1; }
    tar -xzf "$WORK/doclayout-yolo-1280.tgz" -C "$home/Models"
fi
# A report left by an earlier run would end the wait at once.
rm -f "$WORK/plans/$det/report.txt"
work=$(mktemp -d)
source scripts/test-child.sh
processor_test_init "$work"
ARCHIVEPROC_HEADLESS=1 ARCHIVEPROC_TEST_BACKUP_ROOT="$work/backup" VISIONOCR_MODEL_HOME="$home" \
    NEWSPAPER_PLAN_DUMP="$WORK/pages.tsv" NEWSPAPER_PLAN_OUT="$WORK/plans/$det" \
    NEWSPAPER_PLAN_PHOTOGRAPHED="$photo" NEWSPAPER_PLAN_DETECTOR="${det%raw}" \
    processor_test_start pid "$bin" > "$work/app.log" 2>&1
source scripts/test-report-wait.sh
wait_for_test_report "$WORK/plans/$det/report.txt" "$work/app.log" "$pid" newspaper-plans NEWSPAPER 1800
cat "$WORK/plans/$det/report.txt"
grep -q '^ALL PASS$' "$WORK/plans/$det/report.txt"
