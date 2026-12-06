#!/bin/bash
# W49.proc-unified-pipeline-1: everything a Process Files run does after its pages are read goes through
# OCRProcessor+PostOCRFinalizer.swift (`runPostOCRStages`, then `completeRun`). Fails, naming the line, when a production
# source calls one of those stages anywhere else, which is how the fresh, resumed, batch and pre-OCRed tails drifted
# apart (a resume never wrote the reviewed Classification line or the phone's Quality). The few callers that are
# stages themselves are listed below with the reason. Also fails when a route stops calling the shared functions.
# Test drivers and contracts (DEBUG-only, SegmentationProofDriver.swift too) call stages directly on purpose and are
# skipped. startProcessing's own recordLocalNameMentions is the rebuilt PDFs' (they bypass tagging), not a tail copy.
#
# Scope: the OCRProcessor stage names on the four Process Files routes. Three other routes file a catalogue record
# themselves and are out of scope, because none is a Process Files tail and none has the stages above to drift from:
# manual review (`ManualReview/ProcessorManualReviewFiling.swift`) files the owner's own fields from the review draft
# (`ProcessorManualReviewRecord.make`); Live Capture (`Capture/LiveCaptureProcessor.swift`) builds its record through
# `ProcessorCatalogueRecord.documentFields`/`fileFields` from its own tagging; adoption
# (`Adoption/AdoptionConversion.swift`) files an existing PDF's checked proposal, with no OCR or tagging run. So that a
# fourth filer cannot appear unreviewed, every production `ProcessorCatalogueFiling(` is checked against the list in
# `filers` below (W49.proc-seam-checks-1202). `--self-test` plants one in an unlisted file and demands a failure.
# Pure shell, $0, instant. Also run by scripts/test-tagging-failure.sh.
set -uo pipefail
script="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ "${1:-}" = "--self-test" ]; then
    tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
    cp -R "$(dirname "$script")/../macOS/Sources/ArchiveProcessor" "$tmp/" || exit 2
    PIPELINE_SEAM_ROOT="$tmp/ArchiveProcessor" bash "$script" >/dev/null || { echo "✗ self-test: clean copy does not pass"; exit 1; }
    printf 'func plantedFile(_ root: URL, _ to: URL) throws -> ProcessorCatalogueFiling {\n    try ProcessorCatalogueFiling(operationID: UUID(), root: root, rootInstanceID: nil, destination: to)\n}\n' \
        > "$tmp/ArchiveProcessor/PlantedFiler.swift"
    if PIPELINE_SEAM_ROOT="$tmp/ArchiveProcessor" bash "$script" >/dev/null; then echo "✗ self-test: an unlisted catalogue filer passed"; exit 1; fi
    echo "✓ pipeline seam self-test: catches an unlisted catalogue filer"; exit 0
fi
cd "${PIPELINE_SEAM_ROOT:-$(dirname "$script")/../macOS/Sources/ArchiveProcessor}" || exit 2
seam="OCR/OCRProcessor+PostOCRFinalizer.swift"
stages='runWindowSegmentationStage|applyBoxFolderLabelTags|copySourceTagsFromInputPDFs|recordLocalNameMentions|recordRunHistory|writeLogFile|showRotationReview|showFullSegmentationReview|showBoxFolderConfirmation|performAutomaticTaggingWithReview|performTaggingPhase|performManualSegmentAndTag|performManualTaggingPhase|performCollectionSegmentation|writeClassificationHeaders|applyCaptureQualityTags|exportOriginalImages|performDocumentMerging|finishCatalogueRun|materializeDeferredOutputs|recordContainerLabels|runDoneMessage|postCompletionNotification'
# file:enclosing function:stage — a stage that calls another stage, or a route that is not a run's tail.
allowed='
OCR/OCRProcessor+WindowSegmentation.swift:runWindowSegmentationStage:showBoxFolderConfirmation
OCR/OCRProcessor+WindowSegmentation.swift:runWindowSegmentationStage:showFullSegmentationReview
OCR/OCRProcessor+Tagging.swift:performAutomaticTaggingWithReview:performTaggingPhase
OCR/OCRProcessor+Tagging.swift:performManualSegmentAndTag:materializeDeferredOutputs
OCR/OCRProcessor+Pipeline.swift:retryOne:finishCatalogueRun
OCR/OCRProcessor+Pipeline.swift:startProcessing:recordLocalNameMentions
'
files=()
while IFS= read -r -d '' f; do files+=("${f#./}"); done < <(find . -name '*.swift' ! -name '*TestDriver.swift' \
    ! -name '*Contract.swift' ! -name 'SegmentationProofDriver.swift' ! -path "./$seam" -print0 | sort -z)
hits=$(awk -v stages="$stages" '
    FNR == 1 { fn = "" }
    # The enclosing member: a func at the type level (exactly four spaces in), not a local func inside a body
    # (the eight-space local restoredQualities inside startProcessing once read as the member holding its tail).
    /^    ([@A-Za-z][@A-Za-z ]*)?func [A-Za-z_]+/ { match($0, /func [A-Za-z_]+/); fn = substr($0, RSTART + 5, RLENGTH - 5) }
    /^[ \t]*(\/\/|\*|\/\*)/ { next }
    {
        line = $0
        sub(/[ \t]\/\/ .*$/, "", line)   # a trailing comment
        while (match(line, "(^|[^A-Za-z0-9_])(" stages ")\\(")) {
            call = substr(line, RSTART, RLENGTH); sub(/^[^A-Za-z]/, "", call); sub(/\($/, "", call)
            if (line !~ ("func " call "[(<]")) print FILENAME ":" fn ":" call ":" FNR
            line = substr(line, RSTART + RLENGTH)
        }
    }' "${files[@]}")
status=0
while IFS= read -r hit; do
    [ -z "$hit" ] && continue
    key="${hit%:*}"
    grep -qxF "$key" <<<"$allowed" && continue
    echo "FAIL a post-OCR stage is called outside $seam (route it through runPostOCRStages/completeRun):"
    echo "  $hit"
    status=1
done <<<"$hits"
# Every route calls the shared functions: the stages, and (except the pre-OCRed stage, whose caller files it) the end.
body_of() { awk -v fn="$2" '/^    ([@A-Za-z][@A-Za-z ]*)?func [A-Za-z_]+/ { match($0, /func [A-Za-z_]+/); cur = substr($0, RSTART + 5, RLENGTH - 5) } cur == fn' "$1"; }
for route in "OCR/OCRProcessor+Pipeline.swift startProcessing completeRun" "OCR/OCRProcessor+Pipeline.swift resumeRun completeRun" \
             "OCR/OCRProcessor+Pipeline.swift resumeBatch completeRun" "OCR/OCRProcessor+OCR.swift performPreOCRedProcessing"; do
    read -r file fn end <<<"$route"
    body=$(body_of "$file" "$fn")
    for want in runPostOCRStages $end; do
        grep -qE "$want\(" <<<"$body" || { echo "FAIL $fn no longer calls $want"; status=1; }
    done
done
# Every catalogue filer is a reviewed one: Process Files' own (its catalogue stage), and the three out-of-scope routes.
# DEBUG-only test files in scripts/release-driver-allowlist.txt are skipped.
filers='OCR/OCRProcessor+Catalogue.swift
ManualReview/ProcessorManualReviewFiling.swift
Capture/LiveCaptureProcessor.swift
Adoption/AdoptionConversion.swift'
driver_paths=$(cut -f 1 "$(dirname "$script")/release-driver-allowlist.txt")
while IFS= read -r hit; do
    [ -z "$hit" ] && continue
    grep -qxF "${hit%%:*}" <<<"$filers" && continue
    # A whole-file DEBUG test (listed and guard-checked by lint-release-drivers.sh) files records on purpose.
    grep -qxF "macOS/Sources/ArchiveProcessor/${hit%%:*}" <<<"$driver_paths" && continue
    echo "FAIL a catalogue record is filed outside the reviewed filers (list it in check-pipeline-seam.sh with its scope):"
    echo "  $hit"
    status=1
done < <(grep -nE '(^|[^A-Za-z0-9_])ProcessorCatalogueFiling[[:space:]]*\(' "${files[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)
[ $status = 0 ] && echo "PASS every Process Files route ends through $seam"
exit $status
