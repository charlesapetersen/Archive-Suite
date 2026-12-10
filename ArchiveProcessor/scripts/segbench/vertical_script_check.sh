#!/bin/bash
# W50.rc-proc-vertical-cjk-warning — the shipped Apple Vision reader and its vertical-columns check on every page the
# bench cache holds: the 40 frozen N7 Meiji spreads (vertical Japanese), the public strata (OmniDocBench's Chinese and
# English pages among them), the owner's 96 originals, the 33 drawn corpus pages, and four rendered blank pages.
# Read-only on every input; $0, no network. Run it under the heavy lock:
#   python3 ops/autonomous/heavy-run.py run -- ArchiveProcessor/scripts/segbench/vertical_script_check.sh OUT.tsv
# then `python3 ArchiveProcessor/scripts/segbench/vertical_script_report.py OUT.tsv`.
set -euo pipefail
out="${1:?usage: vertical_script_check.sh OUT.tsv}"
cd "$(dirname "$0")/../.."
cache="$HOME/Library/Caches/ArchiveSuiteRehearsal"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

list="$work/list.tsv"
for f in "$cache"/bench-corpus/extension-v1/kept/N7/*.jpg; do printf 'N7\t%s\n' "$f"; done > "$list"
for dir in "$cache"/bench-corpus/pages/*/; do
    set_name="pub-$(basename "$dir")"
    find "$dir" -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.tif' -o -iname '*.tiff' \) \
        -print0 | sort -z | while IFS= read -r -d '' f; do printf '%s\t%s\n' "$set_name" "$f"; done >> "$list"
done
for f in "$cache"/ocr-panel-local/images/*-original.jpg; do printf 'owner96\t%s\n' "$f"; done >> "$list"
for f in "$cache"/kind-classifier/draw/*.jpg; do printf 'corpus-draw\t%s\n' "$f"; done >> "$list"
echo "pages: $(wc -l < "$list")" >&2

src="$PWD/macOS/Sources/ArchiveProcessor"
core="$(bash "$PWD/scripts/archivecore-cache.sh" "$(cd .. && pwd)" -O)"
swiftc -parse-as-library -O -I "$core" -L "$core" -lArchiveCore \
    "$src/Models/DefaultsKeys.swift" "$src/OCR/VisionQueue.swift" "$src/OCR/PageVisionCache.swift" \
    "$src/OCR/ImageEncoding.swift" "$src/OCR/VisionClient.swift" "$src/OCR/ReadQualityFlag.swift" \
    "$src/OCR/VerticalScript.swift" "$PWD/scripts/segbench/vertical_script_check.swift" -o "$work/check"

chunks=2  # four at once hung one process inside Vision's recognizer (2026-12-09)
for i in $(seq 0 $((chunks - 1))); do
    "$work/check" "$list" "$i" "$chunks" "$work/blanks" > "$work/out-$i.tsv" &
done
wait
cat "$work"/out-*.tsv > "$out"
echo "rows: $(wc -l < "$out") -> $out" >&2
