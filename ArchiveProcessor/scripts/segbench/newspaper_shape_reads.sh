#!/bin/bash
# W46.p24-newspaper-shape-false-positives: read the pages page-kinds.json pins as newspapers although their truth is
# not a whole newspaper (17 other, 5 clippings, 5 owner printed) under both plans the app can give them, with the
# same Apple Vision request.
#
#   python3 ops/autonomous/heavy-run.py run -- ArchiveProcessor/scripts/segbench/newspaper_shape_reads.sh
#   ~/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3 ArchiveProcessor/scripts/segbench/newspaper_shape_reads.py report
#
# 1. newspaper_shape_reads.py list: the pages from page-kinds' cache (calls-*.tsv), PDF pages rendered as the run
#    renders them (newspaper_shape_reads.swift render).
# 2. The Debug Processor headless with NEWSPAPER_PLAN_DUMP (NewspaperLayoutTestDriver.dumpPlans): the kind call, then
#    NewspaperPagePlan.prepare with the real PP-DocLayoutV3 detector, and the exact images it hands a reader; the
#    photographed pages (the run's own photographed call) as photographs. The detector runs from a scratch model home:
#    the lab's PP-DocLayoutV3 MLX copy (857 tensors equal to the app's pinned snapshot, layout_partition_plans.sh)
#    and, as its runtime, the lab venv that carries mlx_vlm's pp_doclayout_v3 (the shared runtime is not on this Mac).
# 3. newspaper_shape_reads.swift read: VisionClient's default request on the whole page and on each plan image.
# Reads the documents where they are; writes only WORK. No reader but Vision, no network, no money.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/require-unsandboxed.sh"
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
cd "$here/../.."
WORK="${ARCHIVE_BENCH_CACHE:-$HOME/Library/Caches/ArchiveSuiteRehearsal}/W46.p24-newspaper-shape-false-positives"
bin="$PWD/macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor"
lab="$HOME/.local/share/visionocr-ocrlab/layout/pp-doclayout-v3-mlx"
venv="$HOME/.local/share/visionocr-ocrlab/venv"
[ -x "$bin" ] || { echo "Build the Debug Processor first"; exit 1; }
"$venv/bin/python3" -c 'import mlx.core, mlx_vlm.models.pp_doclayout_v3, PIL' || { echo 'lab venv lacks the detector'; exit 1; }
mkdir -p "$WORK/bin" "$WORK/pages" "$WORK/plans" "$WORK/reads"
tool="$WORK/bin/newspaper-shape-reads"
swiftc -O -target "$(uname -m)-apple-macos14.0" -o "$tool" "$here/newspaper_shape_reads.swift"
python3 "$here/newspaper_shape_reads.py" list "$tool"

home="$WORK/model-home"
snapshot="$home/Models/hub/models--HashNuke--pp-doclayout-v3-mlx/snapshots/cd50996ad0c7e35a7e20c27480f99cec1822cf7b"
mkdir -p "$snapshot"
[ -e "$home/Runtime" ] || ln -s "$venv" "$home/Runtime"
for f in config.json model.safetensors; do [ -e "$snapshot/$f" ] || ln -s "$lab/$f" "$snapshot/$f"; done
[ "$(shasum -a 256 "$lab/config.json" | cut -d' ' -f1)" = 3cf834b91d23a756b1519bce4db42c09e852f3e35c35092dd5a3e253a50c071a ]

source scripts/test-child.sh
source scripts/test-report-wait.sh
status=0
for photo in 0 1; do
    list="$WORK/plan-list-$photo.tsv"
    awk -F'\t' -v p="$photo" '$5 == p {print $1"\t"$2}' "$WORK/pages.tsv" > "$list"
    [ -s "$list" ] || continue
    out="$WORK/plans/photo-$photo"
    work=$(mktemp -d)
    processor_test_init "$work"
    if [ "$photo" = 1 ]; then export NEWSPAPER_PLAN_PHOTOGRAPHED=1; else unset NEWSPAPER_PLAN_PHOTOGRAPHED; fi
    ARCHIVEPROC_HEADLESS=1 ARCHIVEPROC_TEST_BACKUP_ROOT="$work/backup" VISIONOCR_MODEL_HOME="$home" \
        NEWSPAPER_PLAN_DUMP="$list" NEWSPAPER_PLAN_OUT="$out" \
        processor_test_start pid "$bin" > "$work/app.log" 2>&1
    wait_for_test_report "$out/report.txt" "$work/app.log" "$pid" newspaper-plans NEWSPAPER 1800 || status=1
    cat "$out/report.txt"
done
unset NEWSPAPER_PLAN_PHOTOGRAPHED
awk -F'\t' -v d="$WORK/plans" '{print $1"\t"$2"\t"d"/photo-"$5"/"$1}' "$WORK/pages.tsv" > "$WORK/read-list.tsv"
"$tool" read "$WORK/read-list.tsv" "$WORK/reads" || status=1
exit $status
