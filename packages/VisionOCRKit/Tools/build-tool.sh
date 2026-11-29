#!/bin/bash
# Compile the standalone measurement tools with the sources they exercise.
set -euo pipefail
. "$(dirname "$0")/../../../ops/autonomous/heavy-enter.sh"

root="$(cd "$(dirname "$0")/.." && pwd)"
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    echo "usage: Tools/build-tool.sh <visionocr-gate|visionocr-pdf> [output-directory]" >&2
    exit 2
fi
tool="$1"
out="${2:-$root/build}"
sources=("$root"/Sources/VisionOCRKit/*.swift)
case "$tool" in
    visionocr-gate)
        main="$root/Tools/score-gate.swift"
        for source in "$root"/App/*.swift; do
            [ "$source" = "$root/App/App.swift" ] || sources+=("$source")
        done
        ;;
    visionocr-pdf)
        main="$root/Tools/pdf/main.swift"
        ;;
    *)
        echo "unknown tool: $tool" >&2
        exit 2
        ;;
esac

mkdir -p "$out"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
cp "$main" "$scratch/main.swift"
swiftc -O -whole-module-optimization -num-threads 4 -target "$(uname -m)-apple-macos14.0" \
    -o "$scratch/$tool" "${sources[@]}" "$scratch/main.swift"
cp "$root"/Sources/VisionOCRKit/Resources/*.py "$out/"
mv "$scratch/$tool" "$out/$tool"
