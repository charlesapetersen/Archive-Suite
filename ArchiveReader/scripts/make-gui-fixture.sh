#!/usr/bin/env bash
# make-gui-fixture.sh — build a SCRATCH tagged-PDF fixture for XCUITests.
#
# Generates text-bearing PDFs, then applies a deliberate VARIETY of Finder tags via
# the `tag` CLI so that XCUITests can assert against known tag state. Also generates
# one image-only (no text layer) PDF and one non-PDF image for format-degrade tests, and
# one PDF in a subfolder (`Box 2/`) so the sidebar has a folder to switch to.
# A deliberately supplied sample directory may replace the generated PDFs, but the
# default never needs a corpus outside this worktree.
#
# The fixture lands at ~/Library/Application Support/ArchiveReader/AR-GUI-Fixture
# (Route B — outside the sandbox container, which the UITest runner cannot see past;
# FixtureUITestCase resolves the same path via getpwuid). The path is emitted on
# stdout so callers (XCUITest setUp) can pass it as -ARUITestRootPath.
#
# NO SPOTLIGHT (W26.scripts). Reader discovery is a filesystem walk (ArchiveCore
# `CorpusWalker`) — an indexed fixture is neither required nor sufficient — so this
# script neither force-indexes nor waits for an index. It verifies the tags it wrote
# by READING THEM BACK off disk, which is deterministic and works on a volume with
# indexing disabled (a `mktemp` dir, or the guest VM's cold index).
#
# Idempotent: rm -rf + rebuild on every run. NEVER touches the real corpus.
#
# Usage:  ./scripts/make-gui-fixture.sh
# Env:    AR_FIXTURE_SRC — optional source corpus dir. When set, its first 10 PDFs
#                          replace the generated text-bearing PDFs.
#         AR_FIXTURE_DST — where to build (default: the Application Support path above).
#                          Overriding it is how the test harness builds a throwaway
#                          fixture on an unindexed volume without clobbering the real one.
#         AR_GUI_CORRUPT_INDEX=1 — opt in to a 1 KiB non-SQLite content cache for W23.m9-fu3 UI tests.
# Deps:   /opt/homebrew/bin/tag, sips
set -euo pipefail

TAG=/opt/homebrew/bin/tag
SRC="${AR_FIXTURE_SRC:-}"
DST="${AR_FIXTURE_DST:-$HOME/Library/Application Support/ArchiveReader/AR-GUI-Fixture}"

# --- preflight ---
[ -z "$SRC" ] || [ -d "$SRC" ] || { echo "error: source corpus not found: $SRC" >&2; exit 1; }
command -v "$TAG" >/dev/null || { echo "error: tag CLI not found ($TAG); brew install tag" >&2; exit 1; }

# The next step is `rm -rf "$DST"`, and DST is now settable from the environment (AR_FIXTURE_DST),
# so sanity-check it before deleting anything: absolute, at least two components deep, not $HOME,
# and not inside the source corpus. Prime Directive #1 — a fixture builder must never be one typo
# away from erasing something that matters.
# Strip trailing slashes FIRST: "$HOME/" is the same directory as "$HOME" but compares unequal, so
# without this the one path the guard most needs to refuse walks straight through it. "/" collapses
# to the empty string and is then refused by the depth check.
while [ "${DST%/}" != "$DST" ]; do DST="${DST%/}"; done
case "$DST" in
  /*/*) : ;;
  *) echo "error: AR_FIXTURE_DST must be an absolute path at least two components deep: $DST" >&2; exit 1 ;;
esac
[ "$DST" != "$HOME" ] || { echo "error: refusing to rebuild the fixture at \$HOME" >&2; exit 1; }
if [ -n "$SRC" ]; then
  case "$DST" in
    "$SRC"|"$SRC"/*) echo "error: refusing to write the fixture inside the source corpus: $DST" >&2; exit 1 ;;
  esac
fi

# --- idempotent rebuild ---
rm -rf "$DST"
mkdir -p "$DST"

# W44.reocr-reader: the Improve OCR shared folder `ImproveOCRUITests` connects by path. Beside the archive, never
# inside it (the flag store refuses a folder under a root marker), private (0700), and rebuilt empty with the
# fixture. Only when the fixture folder is named AR-GUI-Fixture (the canonical one, in the Reader's scratch folder).
if [ "$(basename "$DST")" = "AR-GUI-Fixture" ]; then
  SUPPORT_DIR="$(dirname "$DST")/AR-GUI-ImproveOCR"
  rm -rf "$SUPPORT_DIR"
  mkdir -p -m 700 "$SUPPORT_DIR"
fi

# --- optional sample copy or synthetic text-bearing PDFs ---------------------------
# The canonical fixture names the tag assignments + UITests expect. The default
# fixture writes its own small, uncompressed two-page text PDFs, so the VM can
# build from a bare repo mount. They intentionally expose their text literally in
# the content stream: this is a useful proof that the ordinary documents differ
# from the image-only `IMG_NOTEXT` negative-control PDF below.
write_text_pdf() {  # write_text_pdf <path> <visible text>
  python3 - "$1" "$2" <<'PY'
import sys

path, text = sys.argv[1:]
text = text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
stream1 = ("BT\n/F1 20 Tf\n72 720 Td\n(" + text + " - image page) Tj\nET\n").encode("ascii")
# Page 2 opens with the SPEC sentinel on its own line, so the Reader reads the file as an image/text pair: a PDF
# with no XMP list and no header on an odd page is an ordinary PDF of single pages (W40.reader-plain-pdf).
stream2 = ("BT\n/F1 20 Tf\n72 720 Td\n(Extracted text.) Tj\n0 -40 Td\n(" + text
           + ". California archival records.) Tj\nET\n").encode("ascii")
objects = [
    b"<< /Type /Catalog /Pages 2 0 R >>",
    b"<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
    b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 7 0 R >> >> /Contents 5 0 R >>",
    b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 7 0 R >> >> /Contents 6 0 R >>",
    b"<< /Length %d >>\nstream\n" % len(stream1) + stream1 + b"endstream",
    b"<< /Length %d >>\nstream\n" % len(stream2) + stream2 + b"endstream",
    b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
]
pdf = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
offsets = [0]
for number, obj in enumerate(objects, 1):
    offsets.append(len(pdf))
    pdf.extend(("%d 0 obj\n" % number).encode("ascii"))
    pdf.extend(obj)
    pdf.extend(b"\nendobj\n")
xref = len(pdf)
pdf.extend(("xref\n0 %d\n0000000000 65535 f \n" % (len(objects) + 1)).encode("ascii"))
for offset in offsets[1:]:
    pdf.extend(("%010d 00000 n \n" % offset).encode("ascii"))
pdf.extend(("trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objects) + 1, xref)).encode("ascii"))
with open(path, "wb") as handle:
    handle.write(pdf)
PY
}

FILES=(
  "00001 IMG — Brown.pdf"   # will be: year + month + subject + P9 + Read
  "00002 IMG — Brown.pdf"   # will be: year + subject + P8 + Unread
  "00003 IMG — Brown.pdf"   # will be: 3-digit year + subject + P7 + Read
  "00004 IMG — Brown.pdf"   # will be: decade (1970s) + subject + P10 + Unread
  "00005 IMG — Brown.pdf"   # will be: year + month + day + subjects + Read
  "00006 IMG — Brown.pdf"   # will be: year + facet-colliding subject "1984" + Unread
  "00007 IMG — Brown.pdf"   # will be: Box marker (Red) + Read
  "00008 IMG — Brown.pdf"   # will be: Folder marker (Purple) + Read
  "00009 IMG — Brown.pdf"   # will be: year + subject + NO read-state (tri-state neither)
  "00010 IMG — Brown.pdf"   # will be: year + subject + P8 + Unread (sort tie-breaker test)
)
if [ -n "$SRC" ]; then
  # Don't require specific source names: a deliberate source corpus may be slimmed
  # to a strided sample. Take its first 10 PDFs and rename them into the canonical
  # fixture names: tag assignments and UITests key off these names, not source identity.
  SRCFILES=()   # portable (bash 3.2 has no `mapfile`)
  while IFS= read -r pdf; do SRCFILES+=("$pdf"); done < <(ls "$SRC"/*.pdf 2>/dev/null | head -10)
  [ "${#SRCFILES[@]}" -eq 10 ] || { echo "error: need >=10 source PDFs in $SRC, found ${#SRCFILES[@]}" >&2; exit 1; }
  i=0
  for name in "${FILES[@]}"; do
    ditto "${SRCFILES[$i]}" "$DST/$name"
    i=$((i+1))
  done
  echo "make-gui-fixture: copied 10 PDFs from optional source $SRC" >&2
else
  i=1
  for name in "${FILES[@]}"; do
    historical=""
    [ "$i" -ne 1 ] || historical=" iustice"
    write_text_pdf "$DST/$name" "Reader synthetic fixture page $i$historical"
    i=$((i+1))
  done
  echo "make-gui-fixture: generated 10 text-bearing PDFs (no corpus required)" >&2
fi

# --- generate a single-page image-only PDF (no text layer) ---
# A minimal valid PDF: one page with a gray filled rectangle, no text objects at all.
# PDFKit will open it successfully; PDFFormatStatus will classify it as noTextLayer.
NOTEXT="$DST/IMG_NOTEXT — Fixture.pdf"
cat > "$NOTEXT" <<'RAWPDF'
%PDF-1.4
1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj
2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj
3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Contents 4 0 R>>endobj
4 0 obj<</Length 44>>
stream
0.86 0.86 0.86 rg
50 100 500 600 re f
endstream
endobj
xref
0 5
0000000000 65535 f
0000000009 00000 n
0000000058 00000 n
0000000115 00000 n
0000000206 00000 n
trailer<</Size 5/Root 1 0 R>>
startxref
300
%%EOF
RAWPDF

# --- generate a non-PDF image (tagged JPEG for W5.d4 degrade test) ---
# Create a small solid-color PNG via raw bytes, then convert to JPEG via sips.
TMPPNG="$DST/_tmp_fixture.png"
# 2x2 blue PNG (minimal valid PNG)
printf '\x89PNG\r\n\x1a\n' > "$TMPPNG"
python3 -c "
import struct, zlib
width, height = 2, 2
raw = b''
for _ in range(height):
    raw += b'\x00' + b'\xb4\xa0\x8c' * width  # filter=None + RGB pixels
ihdr = struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0)
def chunk(tag, data):
    return struct.pack('>I', len(data)) + tag + data + struct.pack('>I', zlib.crc32(tag + data) & 0xffffffff)
import sys
sys.stdout.buffer.write(b'\x89PNG\r\n\x1a\n')
sys.stdout.buffer.write(chunk(b'IHDR', ihdr))
sys.stdout.buffer.write(chunk(b'IDAT', zlib.compress(raw)))
sys.stdout.buffer.write(chunk(b'IEND', b''))
" > "$TMPPNG"
sips -s format jpeg "$TMPPNG" --out "$DST/IMG_PHOTO — Fixture.jpg" >/dev/null 2>&1
mkdir -p "$DST/Archival Photos JPEGS"
# The partner is sized like a real scan, 1224 x 1584 px (the PDF's 612 x 792 pt page at 2 px a point), so
# the viewer's PDF / JPEG switch has a realistic size ratio to keep the zoom through (W40.fix-reader-jpeg-keep-view).
sips -s format jpeg -z 1584 1224 "$TMPPNG" --out "$DST/Archival Photos JPEGS/00001 IMG — Brown.jpg" >/dev/null 2>&1
rm -f "$TMPPNG"

# --- strip ALL inherited Finder tags from every file ---
for f in "$DST"/*; do
  existing=$("$TAG" -lN "$f" 2>/dev/null || true)
  if [ -n "$existing" ]; then
    "$TAG" -r "$existing" "$f"
  fi
done

# --- apply the deliberate tag variety ---
# Helper: set tags on a file (strips first, then sets).
set_tags() {
  local file="$DST/$1"; shift
  # $@ = comma-separated tag list
  "$TAG" -s "$*" "$file"
}

# File 1: year + month + subject + P9 + Read
set_tags "00001 IMG — Brown.pdf" "1980,03 March,Jerry Brown,P9,Read"

# File 2: year + subject + P8 + Unread
set_tags "00002 IMG — Brown.pdf" "1975,Economics,P8,Unread"

# File 3: 3-digit (medieval) year + subject + P7 + Read
set_tags "00003 IMG — Brown.pdf" "842,Medieval Records,P7,Read"

# File 4: decade token + subject + P10 + Unread
set_tags "00004 IMG — Brown.pdf" "1970s,DP chapters,P10,Unread"

# File 5: year + month + day + multiple subjects + Read
set_tags "00005 IMG — Brown.pdf" "1981,06 June,Day 15,Jerry Brown,Economics,Read"

# File 6: year + facet-colliding subject "1984" + Unread
set_tags "00006 IMG — Brown.pdf" "1983,1984,Orwell Reference,Unread"

# File 7: Box marker (Red color) + Read
set_tags "00007 IMG — Brown.pdf" "Box,Red,Read"

# File 8: Folder marker (Purple color) + Read
set_tags "00008 IMG — Brown.pdf" "Folder,Purple,Read"

# File 9: year + subject + NO read-state (tri-state "neither" bucket)
set_tags "00009 IMG — Brown.pdf" "1979,Budget Policy"

# File 10: year + subject + P8 + Unread (sort tie-breaker)
set_tags "00010 IMG — Brown.pdf" "1975,Education Policy,P8,Unread"

# No-text-layer PDF: year + Unread (format-status test)
set_tags "IMG_NOTEXT — Fixture.pdf" "1990,OCR Failed,Unread"

# Non-PDF image: Folder marker (Purple) + Read (viewer degrade test)
set_tags "IMG_PHOTO — Fixture.jpg" "Folder,Purple,Read"

# --- one PDF in a subfolder (W40.e13) ---
# The sidebar's folder tree is built from the listed files' paths, and the JPEG partner folder holds no PDF,
# so without this the tree has no folder and no UITest can switch folder. It sits OUTSIDE the top-level
# count verified below (12 files, 11 with a read state), which other UITests and test-fixture-scripts.sh pin;
# a name and tags no other test filters on keep their counts as they were.
SUBDIR="$DST/Box 2"
mkdir -p "$SUBDIR"
write_text_pdf "$SUBDIR/00011 IMG — Box Two.pdf" "Reader synthetic fixture page 11"
set_tags "Box 2/00011 IMG — Box Two.pdf" "1977,Subfolder Fixture,Read"
# W46.settings-reader-notes: Box 2 is a Processor collection, so the inspector shows what produced it. The record is
# in the Processor's shape (SPEC/collection-settings.md); `.archivesuite` is hidden, so no count above changes.
mkdir -p "$SUBDIR/.archivesuite/runs"
cat > "$SUBDIR/.archivesuite/collection-settings.json" <<'JSON'
{"collection":{"entries":{"hours":{"source":{"setByUser":{"_0":"2026-11-04T10:00:00Z"}},"value":{"type":"double","value":8}}},"id":"6F1C2E9A-0000-4000-8000-000000000001","kind":"collection","name":"Box 2"},"createdAt":"2026-11-04T09:59:00Z","projectName":"Fixture Project","schemaVersion":1}
JSON
cat > "$SUBDIR/.archivesuite/runs/20261105-100000-6F1C2E9A-0000-4000-8000-000000000003.json" <<'JSON'
{"fileCount":1,"id":"6F1C2E9A-0000-4000-8000-000000000003","kind":"processFiles","schemaVersion":1,"settings":{"macMemoryGB":16,"run":{"provider":"Gemini","model":{"id":"gemini-3.7-flash","displayName":"Gemini 3.7 Flash"}},"projectName":"Fixture Project","resolvedAt":"2026-11-05T10:00:00Z","runID":"6F1C2E9A-0000-4000-8000-000000000003","schemaVersion":1,"values":{"hours":{"layer":"collection","source":{"setByUser":{"_0":"2026-11-04T10:00:00Z"}},"value":{"type":"double","value":8}},"moneyHabit":{"value":{"type":"string","value":"none"}}}},"startedAt":"2026-11-05T10:00:00Z"}
JSON

# --- another app's quarantine stamp on half the files (W40.fix-reader-tag-quarantine) ---
# The real corpus carries thousands of `com.apple.quarantine` stamps from Preview, Photos and PDFpen. A
# sandboxed tag write used to add one to an unstamped file and OR its flags into an existing one
# (0082 → 0086). Stamping the odd-numbered files gives TriageJourneyUITests both cases: whatever group it
# picks, a write must leave each file's stamp, or its absence, byte-for-byte as it was. Written here, by
# an unsandboxed shell, because the sandboxed UI-test runner may not set this xattr (measured: EPERM).
for f in "00001 IMG — Brown.pdf" "00003 IMG — Brown.pdf" "00005 IMG — Brown.pdf" "00007 IMG — Brown.pdf" \
         "00009 IMG — Brown.pdf" "IMG_NOTEXT — Fixture.pdf"; do
  xattr -w com.apple.quarantine '0082;56940f8e;PDFpen;' "$DST/$f"
done

# --- set color labels for Box (Red=6) and Folder (Purple=3) ---
# The `tag` CLI writes color-name tokens; macOS resolves Red→labelNumber 6,
# Purple→labelNumber 3 automatically when the color name is in the tag array.
# No extra step needed — verified in the Reader's Verified Facts.

# --- root marker (W23.m4): give the fixture root a portable GUID ---
# Without `.archive-suite-root.json` the Reader's root store reads no marker, so no durable link can be
# built and every archive-link command stays disabled — which made the page-link commands untestable in
# the GUI lane. Format per ArchiveCore `RootMarker`: lowercased UUID + ISO-8601 `createdAt`. The GUID is
# FIXED so a UITest can assert the link it copies. Scratch fixture only; never written to a real corpus.
cat > "$DST/.archive-suite-root.json" <<'JSON'
{"guid":"a4f1c2d8-0e3b-4a71-9c55-6d8e1f2a3b40","name":"AR-GUI-Fixture","kind":"reader","createdAt":"2026-07-30T00:00:00Z"}
JSON

# Opt-in W23.m9-fu3 fixture: make the content index unambiguously non-SQLite so the UI can exercise
# the warning and recovery path. This cache lives inside the disposable fixture root, never in app
# support and never beside a real corpus. The normal fixture remains healthy unless explicitly opted in.
if [ "${AR_GUI_CORRUPT_INDEX:-0}" = "1" ]; then
  python3 - "$DST/content-index-v2.sqlite3" <<'PY'
import sys
with open(sys.argv[1], "wb") as handle:
    handle.write(b"Z" * 1024)
PY
  echo "make-gui-fixture: wrote 1 KiB corrupt content index (opt-in UI failure fixture)" >&2
fi

# --- verify the tags are ON DISK (W26.scripts: no mdimport, no mdfind poll) ---
# `tag -s` writes com.apple.metadata:_kMDItemUserTags with setxattr(2) and returns only once the
# xattr is set, so there is nothing to wait for — read it straight back. The old code force-indexed
# with `mdimport` and then polled `mdfind` for up to 60 s, which (a) could not be satisfied at all on
# an unindexed volume (a mktemp dir, or a guest VM with a cold index — exactly where the GUI lane
# runs) and (b) only ever WARNED, so a genuinely untagged fixture shipped silently and its UITests
# failed later for a reason the log did not name.
#
# Exact-token comparison: "Read" is a SUBSTRING of "Unread", so grep/case would over-match. Split the
# comma-separated list `tag -lN` prints (it sorts, and no fixture tag contains a comma) and compare
# each token whole.
has_read_state() {
  local tags token rc=1
  tags=$("$TAG" -lN "$1" 2>/dev/null || true)
  local saved_ifs=$IFS
  IFS=,
  set -o noglob
  for token in $tags; do
    if [ "$token" = "Read" ] || [ "$token" = "Unread" ]; then rc=0; break; fi
  done
  IFS=$saved_ifs
  set +o noglob
  return $rc
}

# The fixture is 12 files, 11 of them carrying Read or Unread. File 9 deliberately has NEITHER — it
# IS the tri-state "neither" bucket a UITest asserts on — so 11/12 is the exact truth, not a floor,
# and file 9's *absence* of a read state is itself an invariant worth pinning (a future edit that
# "helpfully" tags it would silently retire that test).
EXPECTED_TOTAL=12
EXPECTED_TAGGED=11
NEITHER="00009 IMG — Brown.pdf"
total=0
tagged=0
problems=""
for f in "$DST"/*; do
  [ -f "$f" ] || continue
  [ "$(basename "$f")" = "content-index-v2.sqlite3" ] && continue
  total=$((total + 1))
  base=$(basename "$f")
  if has_read_state "$f"; then
    tagged=$((tagged + 1))
    if [ "$base" = "$NEITHER" ]; then
      problems="$problems
  has a read state but must have NEITHER: $base"
    fi
  elif [ "$base" != "$NEITHER" ]; then
    problems="$problems
  no Read/Unread on disk: $base"
  fi
done

if [ "$total" -ne "$EXPECTED_TOTAL" ] || [ "$tagged" -ne "$EXPECTED_TAGGED" ] || [ -n "$problems" ]; then
  echo "error: fixture is wrong — $total files (want $EXPECTED_TOTAL), $tagged carry Read/Unread on disk (want $EXPECTED_TAGGED) in $DST${problems}" >&2
  exit 1
fi
sub_tags=$("$TAG" -lN "$SUBDIR/00011 IMG — Box Two.pdf" 2>/dev/null || true)
case ",$sub_tags," in
  *,Read,*) : ;;
  *) echo "error: fixture is wrong — the subfolder PDF in $SUBDIR is missing or untagged (tags: $sub_tags)" >&2; exit 1 ;;
esac
echo "GUI fixture ready: $total files ($tagged tagged Read/Unread, verified on disk) in $DST" >&2

# Emit the fixture path on stdout (for -ARUITestRootPath)
echo "$DST"
