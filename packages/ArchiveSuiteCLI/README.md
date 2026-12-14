# Archive Lab CLI

Build the headless Swift executable from the suite checkout.

```sh
swift build --package-path packages/ArchiveSuiteCLI
packages/ArchiveSuiteCLI/.build/debug/archivesuite --help
```

The owner gives the CLI explicit local access with `config replace`. Supply the complete grant
list as a JSON array on standard input. Use `config show` to see the assigned scope IDs. Paths
are absolute and identify physical directories. Use the actual path for a directory reached
through a symlink. Set the mode to `adopted` when the root uses catalogue companions, or
`legacy` for Finder tags and PDF headers. Notes libraries use the `.archivenotes` extension.

```json
[
  {"kind":"archive","path":"/Volumes/Research/Papers","mode":"adopted","excludePaths":["Private"]},
  {"kind":"notes","path":"/Volumes/Research/Research.archivenotes","excludeFolders":[]}
]
```

Optional `excluded: true` hides the whole scope, including its physical subtree in overlapping
grants. An empty array revokes all grants. Config lives in
`~/Library/Application Support/ArchiveSuiteCLI/`. [Interface contract](../../SPEC/agent-interface.md)

## Query and open

Use the IDs from `config show` as `--scope`. Search and folder listings return opaque references
for subsequent commands. The JSON output defaults to 10 rows and supplies `nextCursor` if there
are more. Pass that value as `--cursor` with the same query and filters. A stale cursor means
the visible inventory or its data changed. Restart the request without the cursor.

```sh
archivesuite archive search --scope ARCHIVE_SCOPE --query "meeting minutes" --date-from 1914 --date-to 1919 --sort date_asc
archivesuite archive get --scope ARCHIVE_SCOPE --ref ARCHIVE_REF --page 0
archivesuite archive find-in-doc --scope ARCHIVE_SCOPE --ref ARCHIVE_REF --query "committee"
archivesuite archive stats --scope ARCHIVE_SCOPE --by containers
archivesuite archive render-page --scope ARCHIVE_SCOPE --ref ARCHIVE_REF --page 0 --format png > page.png
archivesuite notes folders --scope NOTES_SCOPE
archivesuite notes search --scope NOTES_SCOPE --query minutes --folder FOLDER_REF
archivesuite notes get --scope NOTES_SCOPE --ref NOTE_REF
archivesuite notes stats --scope NOTES_SCOPE --by dates
archivesuite link resolve --scope NOTES_SCOPE --url 'archivenotes://open?id=NOTE_UUID#block-0'
archivesuite open archive --scope ARCHIVE_SCOPE --ref ARCHIVE_REF
```

For compact terminal output use `--format text`. Page indices start at 0. Text results are
limited to 8 KiB including JSON framing and pagination. Stored OCR and note bodies continue
from a cursor when needed. A page without stored text reports it as missing. PNGs are capped
at 1,024 pixels on the longest edge and 192 KiB. JSON PNG output carries base64 data.

Legacy searches cover PDFs with Finder Read or Unread tags. Adopted searches use the
catalogue and report missing or unverified facts. An excluded or incomplete inventory can
leave split-document owner facts unavailable. The CLI checks Notes placements against the
published `organization.json` mirror. Open the selected library in Archive Notebook before
using `open notes`. A Notes deep link contains a note ID, so the CLI omits the link when there
are multiple configured libraries. Reader links require an unambiguous configured root marker.

## Connect an MCP host

See the suite's [setup commands, Skill, and Claude Desktop extension](../../README.md#archive-suite-with-an-agent).
The installed Desktop extension selects from your saved CLI grants and stays read-only. Its additional
exclusions apply to each selected root. When any configured archive is outside the extension's selection,
Reader links and verified Reader excerpts can be unavailable because the server cannot check for
duplicate archive markers across the full set. `archivesuite://scopes` lists available selected scope IDs.

Configure the host to launch the absolute path to the built `archivesuite` executable with
arguments `["mcp", "--read-only"]`. The server is read-only by default and uses the grants
from `config replace`. Give the host the scope IDs from `config show`. Only grant content
you are comfortable sharing with the host and its model provider.

Tool discovery returns up to four schemas at a time. Pass its `nextCursor` to list the
remaining tools. Tool reads return JSON in a single text block, and `render_page` returns
a PNG image block. Use the `archive_suite_workflow` prompt or the
`archivesuite://guide/workflow` resource for the workflow guide.

Resource templates use the same scope IDs and occurrence references returned by search.

```text
archivesuite://archive/{scope}/{ref}{?pageIndex,cursor}
archivesuite://notes/{scope}/{ref}{?cursor}
```

Use the resource's `nextCursor` to continue a chunked read. The server runs over stdin and
stdout. Diagnostic messages use stderr.

## Propose catalogue metadata or hand off Improve OCR

For each archive that needs writes, add `writeActions` to the owner's `config replace` entry.
Use `catalogue_propose` for adopted catalogue companions and `stage_improve_ocr` for OCR
handoffs. For OCR, set `improveOCRSupport` to the absolute path of the existing local support
folder already connected in Processor. The CLI pins the folder and its existing store ID.
It rejects folders overlapping an archive or Notes grant.

```json
{
  "kind": "archive",
  "path": "/Volumes/Research/Papers",
  "mode": "adopted",
  "writeActions": ["catalogue_propose", "stage_improve_ocr"],
  "improveOCRSupport": "/Users/example/Library/Application Support/ArchiveSuite/ImproveOCR"
}
```

Use `--allow-writes` before the CLI command or launch MCP with
`["mcp", "--allow-writes"]`. Use `archive get` or `archive_get` to obtain `catalogueBase` for
the selected document. Include the same physical page index if the selection used one.
Preview returns `previewToken` and `willChange`. To apply, repeat the exact proposal with
that token. If the document or base changes, get it again and review a fresh preview.
Values are nonblank text, nonempty lists of nonblank names, or date objects such as
`{"date":"1914-08","uncertain":true}`. Field names match the catalogue schema.

```sh
archivesuite --allow-writes archive propose --scope SCOPE --ref REF --base BASE \
  --edits '[{"field":"publication","value":"Boston Gazette"}]'
archivesuite --allow-writes archive propose --scope SCOPE --ref REF --base BASE \
  --edits '[{"field":"publication","value":"Boston Gazette"}]' --preview-token TOKEN
archivesuite --allow-writes archive stage-improve-ocr --scope SCOPE --entries '[{"ref":"REF"}]'
```

The MCP tools accept the same data as structured arguments. The apply result names the
writer's hashed before-image sibling in `recoveryRef`. If a call returns `recovery_required`,
check the companion and that sibling, or the matching OCR request UUID, before retrying.

An OCR handoff can include up to eight PDF references under one archive marker. Omit
`pairIndices` to review the whole file. Explicit indices count recognized suite OCR pairs
from zero. One recognized searchable page also uses slot zero. Open the returned link in
Processor to review the request and approve any run.

## Draft and edit Notes

Add any of `notes_create`, `notes_append` and `notes_trash` to the Notes library grant's
`writeActions`, then launch with `--allow-writes`. Use `notes folders` to find a destination
reference and `notes get` to obtain the current `notesBase` for an append or Trash request.
Give create a kind, title and folder reference. Optional metadata includes a list of tags and
a date paired with its precision (`decade`, `year`, `month` or `day`).

```sh
archivesuite --allow-writes notes create --scope NOTES_SCOPE --kind note --title "Research draft" \
  --folder FOLDER_REF --blocks '[{"markdown":"First observations"}]'
archivesuite --allow-writes notes append --scope NOTES_SCOPE --ref NOTE_REF --base NOTES_BASE \
  --blocks '[{"markdown":"The next observation"}]'
archivesuite --allow-writes notes trash --scope NOTES_SCOPE --ref NOTE_REF --base NOTES_BASE
```

The same fields are available to `notes_create`, `notes_append` and `notes_trash` in MCP.
Each call can carry up to eight text or source blocks and at most 64 KiB of Markdown.
A note's source block takes an archive `scope`, PDF `ref` and optional zero-based
`pageIndex` under `source`. Its `markdown` is the text to attach. An extract source block
takes the current library `scope`, a source note `ref` and zero-based `blockIndex`.
`notes get` shows `passageCount` for a fully visible source note. Leading prose counts as the
first passage when present, followed by the note's blocks in order. The source block snapshots that block's text and adds a link back to the note. For passages with local images,
use the Notes editor to copy the assets with the passage.

Append retains the existing YAML and Markdown bytes and advances the file's modification time.
Fetch the note again after a conflict and review the current content before retrying.
Trash keeps the note and its former folders in the library's Trash. Use Notes to put it back.
Use **File ▸ Reload Library** to see external placement changes in an open Notes window.
If Notes is saving placements, wait for its save to finish before retrying a refused action.
For `recovery_required`, inspect the note and its placement or Trash before trying again.
A created draft whose folder write was interrupted can appear in All Notes.

## Local storage

The command defaults to read-only and all query operations leave source files and metadata
intact. The private, disposable FTS5 cache is in `~/Library/Caches/ArchiveSuiteCLI/`.
The owner can remove that folder between commands to rebuild it. The CLI and both apps use
independent caches. Archive scopes skip Notes packages, and a grant cannot start inside a
configured Notes library. Use `excludePaths` for root-relative directories and `excludeFolders`
for Notes placement folder UUIDs. An item placed in both an allowed and an excluded Notes
folder is excluded everywhere in that library.

Run the headless fixtures, including the stdio integration tests, with
`swift test --package-path packages/ArchiveSuiteCLI`. Set
`ARCHIVE_CLI_SCALE_FIXTURE_COUNT` to include the cold, warm and one-file update measurements
on synthetic PDFs. The [verification record](../../verification/evidence/core/W51.agent-scale-verify.md)
includes the corpus-scale timings, source-integrity checks and live app verification.
