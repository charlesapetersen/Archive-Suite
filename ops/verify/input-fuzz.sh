#!/bin/bash
# Run the extended deterministic outside-input cases using only synthetic data.
# The ordinary package and app unit suites run the shorter version automatically.
set -euo pipefail

if [ -n "${CODEX_SANDBOX:-}" ]; then
  echo "The Notes and Reader unit tests launch windowless app hosts. Run outside the Codex sandbox." >&2
  exit 3
fi

root="$(cd "$(dirname "$0")/../.." && pwd)"
. "$root/ops/autonomous/heavy-enter.sh"
export ARCHIVE_UNATTENDED=1
export PATH="$root/ops/autonomous/bin:/opt/homebrew/bin:$PATH"
export ARCHIVE_INPUT_FUZZ_LONG=1
export TEST_RUNNER_ARCHIVE_INPUT_FUZZ_LONG=1
cd "$root"

swift test --package-path packages/ArchiveCore \
  --filter 'DurableLinkPropertyTests|PDFHeaderCarrierTests/testGeneratedMetadata|CataloguePDFIdentityTests/testGeneratedCatalogue'
swift test --package-path ArchiveProcessor/ProcessorCore \
  --filter 'VocabularyImportTests/testGeneratedVocabulary|TagResponseParserTests/testGeneratedModelDates'
swift test --package-path packages/ArchiveNotesCore \
  --filter 'ImportedMetadataTests/generatedFrontMatter|NoteStoreFilenameTests/generatedMultilingual'

app_log="$(mktemp "${TMPDIR:-/tmp}/archive-input-fuzz.XXXXXX")"
trap 'rm -f -- "$app_log"' EXIT
require_extended_run() {
  if ! grep -Fq "$1 outside-input iterations: 2048" "$app_log"; then
    echo "$1 did not report the extended iteration count." >&2
    exit 1
  fi
}

(
  cd ArchiveNotes/macOS
  xcodegen generate --use-cache
  xcodebuild test -scheme ArchiveNotesUnit -destination 'platform=macOS' -derivedDataPath ./build/DD \
    -parallel-testing-enabled NO COMPILER_INDEX_STORE_ENABLE=NO \
    -only-testing:ArchiveNotesTests/OutsideInputPropertyTests \
    -only-testing:ArchiveNotesTests/ZoteroInvalidHostTests \
    -only-testing:ArchiveNotesTests/OpenNoteByLinkIntentTests
) | tee "$app_log"
require_extended_run Notes

(
  cd ArchiveReader/macOS
  xcodegen generate --use-cache
  xcodebuild test -scheme ArchiveReader -destination 'platform=macOS' -derivedDataPath ./build/DD \
    -parallel-testing-enabled NO COMPILER_INDEX_STORE_ENABLE=NO \
    -only-testing:ArchiveReaderTests/OutsideInputFilenameTests \
    -only-testing:ArchiveReaderTests/ReaderShortcutTests/testGeneratedMalformedReaderLinkParametersReportFailure
) | tee "$app_log"
require_extended_run Reader
