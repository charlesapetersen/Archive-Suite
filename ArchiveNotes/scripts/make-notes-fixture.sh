#!/usr/bin/env bash
# ArchiveNotes/scripts/make-notes-fixture.sh
# =============================================================================
# (Re)create a SCRATCH Archive Notes store for the XCUITest GUI harness (W8-S7 §3.5).
#
# Models `ArchiveReader/scripts/smoke-setup.sh`: `set -euo pipefail`, idempotent
# `rm -rf` + rebuild, and it emits the fixture path on stdout (for the app's
# `-ANUITestStorePath` launch argument). Everything else goes to stderr.
#
# WHAT IT BUILDS (all under a single scratch dir, never the real store/corpus):
#   <FIXTURE>/.archive-suite-root.json         RootMarker {kind:notes, known GUID}
#   <FIXTURE>/items/<uuid>/<Title>.md          one plain note, one reader-page
#                                              source-block note, one Zotero note,
#                                              one extract with a note-passage block
#   <FIXTURE>/items/<uuid>/assets/…            a placeholder page thumbnail
#   <FIXTURE>/Templates/                        (empty — parallel to items/)
#   <FIXTURE>/organization.json                system folders + two demo folders +
#                                              one REPLICATED item (member of both)
#   <FIXTURE>/reader-corpus/                    embedded scratch Reader corpus with
#                                              its own RootMarker {kind:reader} +
#                                              generated PDFs, so durable links resolve
#   …and the initial Finder-tag projection (title-cased subjects)
#   applied to each note `.md` via the `tag` CLI, so the projector's starting
#   state is known (same reasoning as the Reader fixture: git can't store xattrs).
#
# SAFETY (Prime Directive #1 — file safety > everything):
#   * DST is a FIXED scratch subfolder `…/ArchiveNotes/AN-GUI-Fixture` — a sibling
#     of the real store `…/ArchiveNotes/Store`, NEVER it, and never the corpus. A
#     hard guard aborts if DST is not exactly that scratch path before any `rm -rf`.
#   * An optional source corpus is a READ-ONLY `ditto` source (copied out, never
#     written). The default generates PDFs, so the fixture works in a worktree/VM.
#   * Tag writes here hit only the scratch `.md` COPIES via the `tag` CLI.
#   The sandboxed app reads this store via the UITest-only Route-B
#   temporary-exception entitlement (§3.2).
#
# INDEX-DB CAVEAT (for the W8-S8 GUI run, not this builder):
#   The Notes index DB lives at `.applicationSupportDirectory/notes-index-v1.sqlite3`,
#   which in the SANDBOXED app resolves to the app's *container* (isolated from the
#   owner's real store). `organization.json` is loaded only when that container DB
#   has no folders (NotesModel/OrganizationStore.load), so a deterministic GUI run
#   must launch against a FRESH container (or reset the container DB) — otherwise a
#   prior run's cached graph shadows this fixture's `organization.json`. This
#   builder never touches the container or the owner's real DB.
#
# Usage:  ./ArchiveNotes/scripts/make-notes-fixture.sh
#         NOTES_FIXTURE_CORPUS=/path/to/pdfs ./ArchiveNotes/scripts/make-notes-fixture.sh
#         AN_GUI_CORRUPT_INDEX=1 …/make-notes-fixture.sh  # opt in to the W23.m9-fu3 1 KiB junk cache
# =============================================================================
set -euo pipefail

# --- Destination (SCRATCH ONLY) ---------------------------------------------
FIXTURE_NAME="AN-GUI-Fixture"
DST="$HOME/Library/Application Support/ArchiveNotes/$FIXTURE_NAME"

# HARD SAFETY GUARD — refuse anything that isn't exactly the scratch fixture path
# (a variable-expansion bug must never let `rm -rf` hit the real store or corpus).
case "$DST" in
  */"$FIXTURE_NAME") : ;;
  *) echo "make-notes-fixture: REFUSING — DST is not the scratch fixture path: $DST" >&2; exit 2 ;;
esac
case "$DST" in
  *"/ArchiveNotes/Store"|*"/ArchiveNotes/Store/"*|"$HOME/Desktop/"*)
    echo "make-notes-fixture: REFUSING — DST resolves to a protected location: $DST" >&2; exit 2 ;;
esac

# --- Optional source corpus (READ-ONLY ditto source) --------------------------
SRC="${NOTES_FIXTURE_CORPUS:-}"
TAG="${TAG:-/opt/homebrew/bin/tag}"
N_PDFS="${N_PDFS:-8}"
case "$N_PDFS" in
  ''|*[!0-9]*|0) echo "make-notes-fixture: N_PDFS must be a positive integer" >&2; exit 2 ;;
esac

# --- Deterministic identity (fixed GUIDs/UUIDs → reproducible durable links) --
NOTES_ROOT_GUID="a11ce5e7-1000-4000-8000-000000000001"
CORPUS_ROOT_GUID="c07b0700-2000-4000-8000-000000000002"

ID_PLAIN="11111111-1111-1111-1111-111111111111"
ID_READER="22222222-2222-2222-2222-222222222222"
ID_ZOTERO="33333333-3333-3333-3333-333333333333"
ID_EXTRACT="44444444-4444-4444-4444-444444444444"

FOLDER_READING="f1f1f1f1-0000-0000-0000-0000000000f1"
FOLDER_IDEAS="f2f2f2f2-0000-0000-0000-0000000000f2"
# System folder IDs (must match OrganizationStore.swift §16.6, else the app re-seeds).
SYS_ALLNOTES="00000000-0000-0000-0000-000000000001"
SYS_INBOX="00000000-0000-0000-0000-000000000002"
SYS_EXTRACTS="00000000-0000-0000-0000-000000000003"

CREATED="2026-07-14T12:00:00Z"
# Epoch seconds for organization.json memberships (secondsSince1970). Compute from
# the fixed timestamp (deterministic); fall back to a known-good literal.
EPOCH="$(date -u -j -f "%Y-%m-%dT%H:%M:%SZ" "$CREATED" +%s 2>/dev/null || echo 1784030400)"

echo "make-notes-fixture: rebuilding $DST" >&2
rm -rf "$DST"
mkdir -p "$DST/items" "$DST/Templates" "$DST/reader-corpus"

# A small uncompressed two-page text PDF. The default fixture must not depend on
# a gitignored corpus or a third mount in the VM; these pages are enough for the
# durable-link reveal and make the fixture's text-bearing premise inspectable.
write_text_pdf() {  # write_text_pdf <path> <visible text> [image/text page pairs, default 1]
  python3 - "$1" "$2" "${3:-1}" <<'PY'
import sys

path, text, pairs = sys.argv[1], sys.argv[2], int(sys.argv[3])
text = text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
streams = []
for n in range(1, pairs + 1):
    suffix = "" if pairs == 1 else " (pair %d)" % n
    streams.append(("BT\n/F1 20 Tf\n72 720 Td\n(" + text + suffix + " - image page) Tj\nET\n").encode("ascii"))
    # Reader needs the exact header on the multi-page journey fixture to recognise the three pairs.
    header = "(Extracted text.) Tj\n0 -40 Td\n" if pairs > 1 else ""
    streams.append(("BT\n/F1 20 Tf\n72 720 Td\n" + header + "(Extracted text: " + text + suffix
                    + ") Tj\nET\n").encode("ascii"))
pages = len(streams)
font = 3 + 2 * pages                      # 1 catalog, 2 pages, then the page objects, then their streams
objects = [
    b"<< /Type /Catalog /Pages 2 0 R >>",
    ("<< /Type /Pages /Kids [%s] /Count %d >>"
     % (" ".join("%d 0 R" % (3 + i) for i in range(pages)), pages)).encode("ascii"),
]
for i in range(pages):
    objects.append(("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 %d 0 R >> >> /Contents %d 0 R >>"
                    % (font, 3 + pages + i)).encode("ascii"))
for stream in streams:
    objects.append(b"<< /Length %d >>\nstream\n" % len(stream) + stream + b"endstream")
objects.append(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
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

# --- Root marker (Notes store) ----------------------------------------------
cat > "$DST/.archive-suite-root.json" <<EOF
{"guid":"$NOTES_ROOT_GUID","name":"$FIXTURE_NAME","kind":"notes","createdAt":"$CREATED"}
EOF

# --- Helper: write a note .md + its assets dir ------------------------------
# write_item <uuid> <filename.md>   (body is read from stdin)
write_item() {
  local uuid="$1" filename="$2" dir
  dir="$DST/items/$uuid"
  mkdir -p "$dir/assets"
  cat > "$dir/$filename"
}

# (1) Plain note (no source blocks; carries plain Markdown — heading + bold — so the GUI
#     raw/styled toggle check G3 can tell raw from styled by the literal `**`/`#` source without
#     needing a source-block chip, whose durable-link/thumbnail render is a separate check) ---------
write_item "$ID_PLAIN" "My First Note.md" <<EOF
---
schema: 1
id: $ID_PLAIN
kind: note
title: My First Note
tags: [silicon valley, intel]
roundup: false
created: $CREATED
modified: $CREATED
---
# Plain Note

A plain note with **bold** text and no source blocks.
EOF

# (2) Reader-page source-block note -------------------------------------------
# link resolves under the embedded scratch Reader corpus (CORPUS_ROOT_GUID) at
# rel=sample.pdf, page 1. The thumb is a placeholder PNG created below.
write_item "$ID_READER" "Moore on Intel culture.md" <<EOF
---
schema: 1
id: $ID_READER
kind: note
title: Moore on Intel culture
date: 1968
date_precision: year
date_uncertain: false
quality: 3
tags: [intel, corporate culture]
roundup: false
created: $CREATED
modified: $CREATED
---
<!-- block: reader-page
     link: archivereader://reveal?root=$CORPUS_ROOT_GUID&rel=sample.pdf&jpeg=&page=1
     display: "sample.pdf — p. 1"
     page: 1
     thumb: assets/p1-thumb.png -->
![sample.pdf — p. 1](assets/p1-thumb.png)

Moore on Intel's early egalitarian culture.

An early hand wrote iustice.
EOF

# (3) Zotero-chip note ---------------------------------------------------------
write_item "$ID_ZOTERO" "Lovelace paper.md" <<EOF
---
schema: 1
id: $ID_ZOTERO
kind: note
title: Lovelace paper
tags: [computing history]
roundup: false
created: $CREATED
modified: $CREATED
---
<!-- block: zotero-item
     display: "Lovelace, 1843"
     zotero: zotero://select/library/items/ABCD1234 -->
Notes on the Lovelace paper.
EOF

# (4) Extract with a note-passage block (links back to the reader-page note) ---
write_item "$ID_EXTRACT" "On egalitarian culture.md" <<EOF
---
schema: 1
id: $ID_EXTRACT
kind: extract
title: On egalitarian culture
date: 2026-07-14
date_precision: day
date_uncertain: false
roundup: false
created: $CREATED
modified: $CREATED
---
<!-- block: note-passage
     display: "Moore on Intel culture — 1968"
     note: archivenotes://open?id=$ID_READER#block-0 -->
Moore says he and Noyce were responsible for Intel's early egalitarian culture.
EOF

# --- Placeholder page thumbnail (1x1 PNG) for the reader-page block ----------
# base64 of a minimal valid 1x1 transparent PNG.
printf '%s' \
'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==' \
  | base64 --decode > "$DST/items/$ID_READER/assets/p1-thumb.png"

# --- organization.json (system + 2 demo folders; ID_READER replicated) -------
# parentId/queryJSON are OMITTED when nil (matches the encoder's encodeIfPresent).
cat > "$DST/organization.json" <<EOF
{
  "schema" : 1,
  "assignments" : [],
  "folders" : [
    { "id" : "$SYS_ALLNOTES", "kind" : "smart",  "name" : "All Notes", "sortOrder" : 0 },
    { "id" : "$SYS_INBOX",    "kind" : "normal", "name" : "Inbox",     "sortOrder" : 1 },
    { "id" : "$SYS_EXTRACTS", "kind" : "normal", "name" : "Extracts",  "sortOrder" : 2 },
    { "id" : "$FOLDER_READING", "kind" : "normal", "name" : "Reading", "sortOrder" : 3 },
    { "id" : "$FOLDER_IDEAS",   "kind" : "normal", "name" : "Ideas",   "sortOrder" : 4 }
  ],
  "memberships" : [
    { "addedAt" : $EPOCH, "folderId" : "$FOLDER_READING", "itemId" : "$ID_PLAIN" },
    { "addedAt" : $EPOCH, "folderId" : "$FOLDER_READING", "itemId" : "$ID_READER" },
    { "addedAt" : $EPOCH, "folderId" : "$FOLDER_IDEAS",   "itemId" : "$ID_READER" },
    { "addedAt" : $EPOCH, "folderId" : "$FOLDER_IDEAS",   "itemId" : "$ID_ZOTERO" },
    { "addedAt" : $EPOCH, "folderId" : "$SYS_EXTRACTS",   "itemId" : "$ID_EXTRACT" }
  ]
}
EOF

# --- Embedded scratch Reader corpus (for durable-link reveal) ----------------
cat > "$DST/reader-corpus/.archive-suite-root.json" <<EOF
{"guid":"$CORPUS_ROOT_GUID","name":"AN-GUI-Fixture Corpus","kind":"reader","createdAt":"$CREATED"}
EOF

if [ -n "$SRC" ]; then
  [ -d "$SRC" ] || { echo "make-notes-fixture: source corpus not found: $SRC" >&2; exit 1; }
  count=0
  while IFS= read -r f; do
    [ "$count" -ge "$N_PDFS" ] && break
    ditto "$SRC/$f" "$DST/reader-corpus/$f"     # ditto preserves the tag xattr
    count=$((count + 1))
  done < <(cd "$SRC" && ls *.pdf 2>/dev/null | sort)
  [ "$count" -eq "$N_PDFS" ] || {
    echo "make-notes-fixture: need $N_PDFS source PDFs in $SRC, found $count" >&2; exit 1;
  }
  first_pdf="$(cd "$SRC" && ls *.pdf 2>/dev/null | sort | head -1)"
  ditto "$SRC/$first_pdf" "$DST/reader-corpus/sample.pdf"
  echo "make-notes-fixture: copied $count PDFs from optional source into reader-corpus/ (+ sample.pdf)" >&2
else
  for i in $(seq 1 "$N_PDFS"); do
    name="fixture-$(printf '%02d' "$i").pdf"
    write_text_pdf "$DST/reader-corpus/$name" "Notes synthetic fixture page $i"
  done
  ditto "$DST/reader-corpus/fixture-01.pdf" "$DST/reader-corpus/sample.pdf"
  # Three image/text pairs, so Reader's status bar names the page a link opened at ("page 2 of 3"); a
  # one-pair PDF shows no page there. The integration journey (W40.d10) links into it.
  write_text_pdf "$DST/reader-corpus/pages.pdf" "Notes integration journey" 3
  # Reader lists only files with a Read or Unread tag (SPEC/tag-format.md), so give this one `Unread`.
  xattr -wx com.apple.metadata:_kMDItemUserTags \
    "$(python3 -c 'import plistlib; print(plistlib.dumps(["Unread"], fmt=plistlib.FMT_BINARY).hex())')" \
    "$DST/reader-corpus/pages.pdf"
  echo "make-notes-fixture: generated $N_PDFS text-bearing PDFs in reader-corpus/ (+ sample.pdf and pages.pdf; no corpus required)" >&2
fi

# --- Initial Finder-tag projection (title-cased subjects) ---------------------
# Mirrors what NotesTagProjector would write, so the projector's starting state
# is known. Read-only source corpus is never tagged; only the scratch note copies.
if [ -x "$TAG" ]; then
  "$TAG" -a "Silicon Valley,Intel"     "$DST/items/$ID_PLAIN/My First Note.md"
  "$TAG" -a "Intel,Corporate Culture"  "$DST/items/$ID_READER/Moore on Intel culture.md"
  "$TAG" -a "Computing History"        "$DST/items/$ID_ZOTERO/Lovelace paper.md"
  echo "make-notes-fixture: applied initial Finder-tag projection to 3 notes" >&2
else
  echo "make-notes-fixture: WARNING — tag CLI not found at $TAG; skipped initial tag projection." >&2
fi

# Opt-in W23.m9-fu3 fixture: the app's DEBUG UI-test index override can open this disposable cache
# directly. Its corruption is deliberate and scoped to AN-GUI-Fixture; ordinary fixture builds remain
# healthy and the real app-container index is never touched.
if [ "${AN_GUI_CORRUPT_INDEX:-0}" = "1" ]; then
  python3 - "$DST/notes-index-v1.sqlite3" <<'PY'
import sys
with open(sys.argv[1], "wb") as handle:
    handle.write(b"Z" * 1024)
PY
  echo "make-notes-fixture: wrote 1 KiB corrupt Notes index (opt-in UI failure fixture)" >&2
fi

# --- Pristine snapshot (W35.vm-mem-fu1) -------------------------------------
# NotesGUITests copies this back over $DST before EVERY test, so a test that trashes or edits a seeded
# item (G19, G8, W21, …) cannot break the tests that run after it. Written LAST, so it matches exactly
# what this run built (the opt-in corrupt index included). `ditto` keeps the Finder-tag xattrs.
PRISTINE="$DST.pristine"
case "$PRISTINE" in
  */"$FIXTURE_NAME.pristine") : ;;
  *) echo "make-notes-fixture: REFUSING — unexpected pristine path: $PRISTINE" >&2; exit 2 ;;
esac
rm -rf "$PRISTINE"
ditto "$DST" "$PRISTINE"
echo "make-notes-fixture: wrote pristine snapshot ($PRISTINE)" >&2

# --- A second store, to adopt (W40.fix-notes-choose-store) --------------------
# ChooseStoreFolderUITests picks this with File ▸ Open Library… and relaunches into it: a library, so its
# name ends in .archivenotes (W49.notes-store-format). It sits
# BESIDE the fixture, not inside it: a store inside another store is refused. Rebuilt on every run, as a
# store copied from another computer arrives: marker, one note, no index, no organization.json.
ADOPT="$DST Adopted Store.archivenotes"
case "$ADOPT" in
  */"$FIXTURE_NAME Adopted Store.archivenotes") : ;;
  *) echo "make-notes-fixture: REFUSING — unexpected adopted-store path: $ADOPT" >&2; exit 2 ;;
esac
ADOPT_ID="55555555-5555-5555-5555-555555555555"
rm -rf "$ADOPT"
mkdir -p "$ADOPT/items/$ADOPT_ID/assets"
cat > "$ADOPT/.archive-suite-root.json" <<EOF
{"guid":"5707e000-5000-4000-8000-000000000005","name":"$FIXTURE_NAME Adopted Store","kind":"notes","createdAt":"$CREATED"}
EOF
cat > "$ADOPT/items/$ADOPT_ID/Written on another Mac.md" <<EOF
---
schema: 1
id: $ADOPT_ID
kind: note
title: Written on another Mac
roundup: false
created: $CREATED
modified: $CREATED
---
A note from a store copied over from another computer.
EOF
echo "make-notes-fixture: wrote the store to adopt ($ADOPT)" >&2

echo "make-notes-fixture: ready ($DST)" >&2
# The fixture path on stdout, for `-ANUITestStorePath`.
echo "$DST"
