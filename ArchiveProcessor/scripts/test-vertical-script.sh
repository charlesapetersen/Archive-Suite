#!/bin/bash
# $0 functional proof of W50.rc-proc-vertical-cjk-warning: compiles the production VisionClient and VerticalScript
# with a tiny command-line host and reads rendered pages (vertical and horizontal Japanese and Chinese, English,
# sideways English, blank). No app window, key, network or output folder; every page is in one temporary directory.
set -euo pipefail
. "$(dirname "$0")/../../ops/autonomous/heavy-enter.sh"
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

core="$(bash "$PWD/scripts/archivecore-cache.sh" "$(cd .. && pwd)" -O)"
swiftc -parse-as-library \
    -I "$core" -L "$core" -lArchiveCore \
    "$PWD/macOS/Sources/ArchiveProcessor/Models/DefaultsKeys.swift" \
    "$PWD/macOS/Sources/ArchiveProcessor/OCR/VisionQueue.swift" \
    "$PWD/macOS/Sources/ArchiveProcessor/OCR/PageVisionCache.swift" \
    "$PWD/macOS/Sources/ArchiveProcessor/OCR/ImageEncoding.swift" \
    "$PWD/macOS/Sources/ArchiveProcessor/OCR/VisionClient.swift" \
    "$PWD/macOS/Sources/ArchiveProcessor/OCR/ReadQualityFlag.swift" \
    "$PWD/macOS/Sources/ArchiveProcessor/OCR/VerticalScript.swift" \
    "$PWD/scripts/vertical-script-headless.swift" \
    -o "$work/vertical-script-headless"
"$work/vertical-script-headless"
