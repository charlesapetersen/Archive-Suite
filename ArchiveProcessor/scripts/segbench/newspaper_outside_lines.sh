#!/bin/bash
# W46.p22-newspaper-outside-lines, step 1: the outside lines of the saved newspaper plans (L9 scans and the 19
# photographed clippings), with their Vision text and the merged-region crops (newspaper_outside_lines.swift).
#
#   python3 ops/autonomous/heavy-run.py run -- ArchiveProcessor/scripts/segbench/newspaper_outside_lines.sh
#
# Needs the plans of layout_partition_plans.sh (L9) and layout_photo_newspapers_plans.sh pp (clippings) in the bench
# cache. Reads images only; writes WORK/<set>/<page>/. No reader, network or money.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
kit="$here/../../../packages/VisionOCRKit/Sources/VisionOCRKit"
CACHE="${ARCHIVE_BENCH_CACHE:-$HOME/Library/Caches/ArchiveSuiteRehearsal}"
WORK="$CACHE/newspaper-outside-lines"
mkdir -p "$WORK/bin"
bin="$WORK/bin/newspaper-outside-lines"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
cp "$here/newspaper_outside_lines.swift" "$scratch/main.swift"
swiftc -O -whole-module-optimization -num-threads 4 -target "$(uname -m)-apple-macos14.0" \
    -o "$bin" "$kit"/*.swift "$scratch/main.swift"
L9="$CACHE/layout-partition-score"
PH="$CACHE/layout-photo-newspapers"
awk -F'\t' -v d="$L9/plans" '{print $1"\t"$2"\t"d"/"$1"\t0"}' "$L9/pages.tsv" > "$WORK/l9.tsv"
: > "$WORK/clippings.tsv"
while IFS=$'\t' read -r id img; do
    # A clipping whose plan fell back (no quad, no region) is read whole by the app: it has no outside lines.
    grep -q '"fallback"' "$PH/plans/pp/$id/plan.json" || printf '%s\t%s\t%s\t1\n' "$id" "$img" "$PH/plans/pp/$id" >> "$WORK/clippings.tsv"
done < "$PH/pages.tsv"
status=0
"$bin" "$WORK/l9.tsv" "$WORK/l9" || status=1
"$bin" "$WORK/clippings.tsv" "$WORK/clippings" || status=1
exit $status
