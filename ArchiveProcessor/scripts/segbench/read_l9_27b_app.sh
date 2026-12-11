#!/bin/bash
# W46.newspaper-whole-27b-tiles: PAID, a few cents. The 15 L9 newspaper scans read once by Qwen3.6 27B on the app's
# deployed route: the REAL Process Files pipeline (headless ProcessFilesTestDriver, OpenRouter, qwen/qwen3.6-27b on its
# pinned chutes/fp8 endpoint, the app's prompt and image preparation, NewspaperWholeReader's page kind and the app's own
# read-poorly flag), one document a scan, no tagging call, metered with a cap. The driver keeps no reading on disk, so
# this copies the run's recovery journal (pending_run.json, isolated under the scratch output by PROCESSFILES_TEST_STATE)
# while the run goes; the journal holds each page's OCRResult exactly as the app kept it. The PDFs' text pages are kept
# as a cross-check. The key is read from the Keychain and passed in the app's environment only, never printed.
# The frozen scans are copied into a mktemp scratch; nothing is written beside them or to any corpus.
#
#   scripts/segbench/read_l9_27b_app.sh [--paid]       # under heavy-run.py; without --paid prints the estimate
# Output: $CACHE/read-flag-newspaper-whole-27b/{journal.json,pdf-text/,estimate.txt,status.txt,app.log}
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/require-unsandboxed.sh"
set -uo pipefail
cd "$(dirname "$0")/../.."

CACHE="$HOME/Library/Caches/ArchiveSuiteRehearsal"
LIST="$CACHE/read-flag-newspaper-whole-app/l9-images.txt"
DEST="$CACHE/read-flag-newspaper-whole-27b"
CAP=1.50
[ -s "$LIST" ] || { echo "no scan list: run post_read_flag_newspaper_whole_app.py list" >&2; exit 1; }
n=$(wc -l < "$LIST" | tr -d ' ')
echo "Estimated: $n scans read whole by Qwen3.6 27B, about \$0.02 a page with no tagging; metered, capped at \$$CAP"
[ "${1:-}" = --paid ] || { echo "Not run: pass --paid to spend it."; exit 0; }

bin="$PWD/macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor"
[ -x "$bin" ] || { echo "ArchiveProcessor is not built; run the documented Debug build first." >&2; exit 1; }
KEY=$(security find-generic-password -s com.archiveprocessor.app -a OpenRouter -w 2>/dev/null || true)
[ -n "$KEY" ] || { echo "no OpenRouter key in the Keychain (com.archiveprocessor.app / OpenRouter)" >&2; exit 1; }

work=$(mktemp -d)
source "$PWD/scripts/test-child.sh"
processor_test_init "$work"
mkdir -p "$work/in" "$work/out" "$DEST/pdf-text"
while IFS= read -r img; do cp "$img" "$work/in/" || exit 1; done < "$LIST"
done_file="$work/out/TEST_DONE.txt"
PROCESSFILES_TESTMODE=1 PROCESSFILES_TESTKEY="$KEY" PROCESSFILES_PROVIDER=OpenRouter PROCESSFILES_MODEL=qwen/qwen3.6-27b \
  PROCESSFILES_TAGGING=none PROCESSFILES_MAXIMAGES="$n" PROCESSFILES_METER=1 PROCESSFILES_CAP_USD="$CAP" \
  PROCESSFILES_TESTIN="$work/in" PROCESSFILES_TESTOUT="$work/out" PROCESSFILES_TESTDONE="$done_file" \
  PROCESSFILES_TEST_STATE="$work/out/state" ARCHIVEPROC_HEADLESS=1 processor_test_start pid "$bin" >"$DEST/app.log" 2>&1
unset KEY
# Copy the journal whenever it changes; the largest one (most completed pages) is kept.
best=0
for _ in $(seq 1 12000); do
  [ -f "$done_file" ] && break
  j=$(find "$work/out/state" -name pending_run.json 2>/dev/null | head -1)
  if [ -n "$j" ]; then
    c=$(python3 -c 'import json,sys
try: print(len(json.load(open(sys.argv[1])).get("completedResults", {})))
except Exception: print(-1)' "$j")
    if [ "$c" -gt "$best" ] || { [ "$c" -ge 0 ] && [ ! -f "$DEST/journal.json" ]; }; then
      cp "$j" "$DEST/journal.json.tmp" && mv "$DEST/journal.json.tmp" "$DEST/journal.json"; best=$c
      echo "$(date +%H:%M:%S) journal: $c pages read"
    fi
  fi
  sleep 0.3
done
processor_test_stop "$pid" || exit 1
echo "marker: $(cat "$done_file" 2>/dev/null || echo 'no marker (timed out)')"
cp "$done_file" "$DEST/status.txt" 2>/dev/null
for f in estimate.txt manifest.tsv; do find "$work/out" -name "$f" -exec cp {} "$DEST/" \; ; done
while IFS= read -r -d '' pdf; do
  pdftotext -f 2 -layout "$pdf" "$DEST/pdf-text/$(basename "${pdf%.pdf}").txt" 2>/dev/null
done < <(find "$work/out" -type f -iname '*.pdf' -print0)
echo "journal pages: $best of $n; PDFs: $(ls "$DEST/pdf-text" | wc -l | tr -d ' ')"
# processor_test_finish (the EXIT trap) removes the scratch once the app has stopped.
