# Personal Repository Migration Kit

Run `ArchiveProcessor/scripts/migrate-archive.sh` from the Archive Suite source checkout on a Mac with
the Swift 6 toolchain. Run `build` once, then `--help` for the command list. The 1.1 workflow uses Terminal
for each step and a local `review-sheet.html` for approval. The default workflow runs offline.

The local inventory reads a selected source directory and, optionally, a separate originals directory.
It records relative paths, file formats and sizes, SHA-256 content and extended-attribute fingerprints,
folder depth and name patterns, and candidate metadata joins. It refuses symlinks, hard-linked files,
non-regular files, and cloud placeholders. Directories it cannot read are listed with their reason.

Metadata comes from Finder tags and labels, PDF Info and XMP, image EXIF/IPTC/XMP, and UTF-8 CSV,
TSV, JSON, and JSON-LD exports. JSON tables may be an array of objects or use an `items` or `@graph`
array. Spreadsheet workbooks can be exported to CSV or TSV. Metadata parsers read files up to 128 MiB;
PDFs up to 448 MiB are read for their pages and identity without being loaded whole, and larger ones
need review. The first six usable page samples are small PNG previews. Image-only folders are potential
documents, with numeric filename ordering. Images in a folder that also holds a PDF are not grouped:
the review lists each such folder as a blocking `images-beside-pdfs` entry, which you skip or resolve by
moving the images to their own folder and taking a fresh inventory, and the receipt counts them. The inventory is private local data, including actual paths, metadata
values, and previews. Use the disclosure stage below to prepare model input.

## Swift API for Processor

The wizard can use `ArchiveCore.MigrationSession` with a private mode-700 state directory and
local file URLs. Run one operation at a time on a worker, and keep the selected URLs accessible
for the operation. Large operations accept a progress handler and observe Swift task cancellation.
Once filing starts, keep the state directory and use the same approved review and destination to
resume. The CLI commands below continue to use their existing workflow.

| Preset | What the Swift API reads |
|---|---|
| Folder | PDF files and groups of images from the source tree. Images beside PDFs are flagged for explicit review. A confirmed image group can be wrapped or staged for OCR. |
| Zotero | The CSV `File Attachments` column yields one record per PDF. The preset copies the item's fields to each record and keeps the original CSV row number. Paths resolve against the inventoried PDF paths only, and missing PDFs remain visible as unmatched rows. [Zotero CSV translator](https://raw.githubusercontent.com/zotero/translators/master/CSV.js) |
| Tropy | The native JSON-LD photo list defines page order for complete groups of unshared images. A missing or shared photo leaves the item unresolved and the inventoried images available for explicit review. [Tropy export documentation](https://docs.tropy.org/other-features/export) |
| DEVONthink | Files and Folders exports keep the folder structure and use exported Finder tags as subject suggestions. A Metadata Overview TSV, CSV or workbook can supply additional fields. [DEVONthink documentation](https://download.devontechnologies.com/download/devonthink/3.9.8/DEVONthink%20Manual.pdf) |
| Spreadsheet | A UTF-8 CSV, TSV or standard `.xlsx` register can be selected inside or outside the source. A workbook uses its first worksheet by default, or the sheet supplied by name. The first populated row supplies headings. The reader uses stored cell values and never evaluates workbook formulas. |

Call `scan(source:originals:selection:progress:)`, then use `MigrationSpec.proposal(for:…)` for
suggested joins and field mappings. Pass edited column mappings back to the same API. Use
`preview(mapping:progress:)` to get the typed plan with per-item warnings, proposed paths,
metadata evidence and unmatched rows. `apply(decisions:notes:to:)` binds the decisions to that exact
plan. `fileApproved(_:to:progress:preparePDF:)` verifies the approved review and source, files
the derived copies, and returns a receipt, filed PDF URLs and verified Processor intake folder
URLs. The caller supplies the existing catalogue PDF preparer. Each intake folder carries ordered
image copies and `migration-intake.json`.

## Prepare your source and metadata

Place your scans and the exported metadata table under the source directory. Each approved join needs
one table row per PDF or image folder, with a value that matches a unique source item. Use a source-relative
path such as `storage/A1/Meeting minutes.pdf` when different folders contain files with the same name.
In the mapping, set `matchBy` to `path` for that column. For an image group, the path names its
directory, such as `City archives/Album 27`. A `filename` join uses `Album 27` in that example.

| Source | Prepare the metadata table |
|---|---|
| Zotero | Export CSV and gather the PDF attachments. Add a column with exactly one source-relative PDF path per row. Split records with multiple attachments into one row per PDF when each should become its own catalogue item. Map the export's actual column names, such as `Title` and `Date`. [Zotero export instructions](https://www.zotero.org/support/kb/exporting) |
| Tropy | Gather the photos, then prepare a CSV or a JSON/JSON-LD table with one row per photo group. Put the join path and the fields to map in top-level columns. The kit reads a top-level array, `items`, or `@graph`. It keeps nested data as literal JSON and uses the actual folders on disk to group photos. [Tropy export instructions](https://docs.tropy.org/other-features/export) |
| Spreadsheet-backed archive | Save the relevant sheet as UTF-8 CSV or TSV. Keep a single header row, use unique column names, and use the PDF path or image-folder name as the join value. |

A dry run applies a version 1 [mapping](migration-spec.schema.json) to the local inventory. Each
field carries an imported origin, rule ID, mapping digest, and literal evidence. Joins use a
relative path, filename, stem, or a named accession capture from the source filename. A key
must identify one source item and exactly one row. The dry run lists missing keys, duplicate
keys and unmatched rows, and leaves the affected fields unset. A mapping can choose PDF
wrapping or Processor staging for naturally ordered image folders. Both choices are projected
without writing a derived archive.

## Run an inventory and review

Build once from the repository root. Create the private state directory outside the source and
originals. Use a new state directory for a different source. Once the inventory is saved, you
can review the snapshot with the source disks disconnected.

```sh
tool=ArchiveProcessor/scripts/migrate-archive.sh
"$tool" build
mkdir -m 700 "$HOME/Documents/Migration state"
"$tool" inventory "$HOME/Documents/Migration state" "/path/to/Source archive"
"$tool" propose-mapping "$HOME/Documents/Migration state" --offline-template
"$tool" dry-run "$HOME/Documents/Migration state" "$HOME/Documents/Migration state/migration-starter.json"
```

The offline starter is editable JSON. It suggests Archive Suite Finder tag rules, leading ISO dates
in filenames, and directly named export columns with a candidate join. Review the comments in its
`rationale` and `questions` fields and check the dry run for overlapping rules and ambiguous joins.
You can also pass your own mapping file to `dry-run`. For image folders, add
`--image-mode wrap-image-pdf` or `--image-mode stage-for-processor` to the starter command.

Pass an optional originals directory after the source. Read `inventory-report.md` for format counts,
metadata coverage and candidate joins. Use `inventory.json` to look up exact export column and metadata
keys. Keep both local. Open `review-sheet.html` from state in a browser. Inspect the proposed values,
their evidence, and the unassigned values. Use the reason filter to find issues such as duplicate join keys.
Choose **Accept** or **Skip**, add any notes, and click **Download decisions**. Apply that file to the
current review.

```sh
"$tool" decide "$HOME/Documents/Migration state" --answers "$HOME/Downloads/migration-decisions.json"
"$tool" review "$HOME/Documents/Migration state"
```

Use `decide STATE --reason join-ambiguous --action skip` to decide a reason group. Use
`--action review` to reopen that group. Accepting an item keeps the displayed proposals and
omits unresolved fields. A blocking issue must be resolved before the item can be accepted.
Rerunning `dry-run` starts a fresh review. A decisions download applies only when its manifest
digest matches the current review. The commands write the snapshot, reports and decisions inside state.

The sheet embeds up to six first-page samples. It uses PDF page rotation and image orientation
metadata when rendering them. Use **Turn preview** for a scan whose content is sideways or upside
down. Samples support inspection and the preview turn is temporary.

## File and verify an approved migration

Install `qpdf` and pick a new or empty local folder for the derived archive. The source, originals,
state and destination must be separate directory trees.

```sh
state="$HOME/Documents/Migration state"
derived="$HOME/Documents/Derived archive"
"$tool" import "$state" "$derived"
"$tool" verify "$state" "$derived"
"$tool" containers "$state" "$derived"
```

For PDFs, `import` files accepted entries, stores the approved fields with their evidence and preserves
any matched original. It runs the independent read-back check and saves `verify-report.md` in
state. `verify` repeats the check without filing. After an interruption, leave the existing files and
journals in place and run the same `import` command with the same state and destination. If a container
run was interrupted, repeat `containers` with those paths. If verification reports source changes or you
need to revise decisions after filing began, use a fresh state and destination and review again. Keep
the earlier derived copy until you have checked the replacement.

To browse the filed PDFs and their approved fields in Reader, choose the derived folder and
enable **Use Catalogue Companions for This Folder**.

`containers` rechecks the filed material, writes the approved folder mappings as
`.archivesuite/containers.json` beside the corresponding groups of PDFs, and verifies the records
from disk. It leaves differing existing container files in place. The receipt in
`migration-receipt.md` records the verified counts, the mapping and review digests, any recorded
disclosure digest, and the items skipped or still waiting for review. Subsequent `verify` runs
check those container records too, including after a `containers` run that was interrupted before
its receipt: the ledger records that container writing began.

For image-only groups, choose a mapping mode before review.

- **Wrap as PDF** makes a reading PDF with one image per page in the order shown in the review.
  It uses the image's full resolution and orientation, records that OCR is pending, and keeps
  every original file byte for byte in a `Preservation` subfolder alongside the PDF. The wrapper refuses
  multi-frame or unreadable images and images over 100 megapixels.
- **Stage for Processor** keeps the group's numbered original images and `migration-intake.json`
  under `DERIVED/.archivesuite/processor-intake/`. Run the `open -R` command printed by `import`
  to reveal a staged folder in Finder, then drag the folder into **Process Files**. You can also
  select a visible copy of the folder with **Add Files…**. Open **Approved Migration Kit metadata
  and containers** in the Files pane to review the imported values. Start with complete staged
  folders in their own batch and choose an output folder outside the intake tree. Processor checks the
  image checksums, reads the pages in the approved order and produces one PDF per staged folder.
  It files each PDF below the output folder at the reviewed group path, with the approved document
  and file fields in its catalogue companion and the approved container values in the folder record.
  If the output folder already has a differing container record, choose a fresh folder for this run.

For an archive with only staged images, `qpdf` is unnecessary.
After building, run `python3 ArchiveProcessor/scripts/test-migration-import.py` to reproduce the offline
scratch proof. It covers a Zotero-style CSV with a duplicate join, a Tropy-style JSON-LD table with
nested photo metadata, and a TSV photo register through both image routes. The proof checks source
bytes and extended attributes, approved fields, preserved originals, recovery and verification failures.

## Request optional model suggestions

The offline starter works without an API key or model. To ask for suggestions, first prepare a
disclosure in Terminal. This step generates the preview without contacting the model.

```sh
state="$HOME/Documents/Migration state"
route=local:MODEL
"$tool" prepare-disclosure "$state" --route "$route"
```

Use the model identifier from an OpenAI-compatible server on this Mac. `local:MODEL` uses LM Studio's
default port 1234. Add the port for another loopback server, such as `local:MODEL@11434` for Ollama or
`local:MODEL@8080` for mlx-vlm. The preview shows the exact endpoint and full JSON request.
For cloud suggestions, use `--route openai:gpt-6-luna`. After you confirm, the command can use the
OpenAI key saved in Archive Processor under **Settings → Accounts**. macOS may ask for permission to
read the key the first time the command runs. An explicit `ARCHIVE_MIGRATION_OPENAI_KEY` override
still works. The standard cloud request currently requires a per-request cap of at least $0.30.
The ceiling uses the provider's full input context limit, long-context rates and a 4,096-token
output limit. The preview shows the exact request size, a rough token estimate and the ceiling.
The server can report exact token counts after the request. [OpenAI rates](https://developers.openai.com/api/docs/models/gpt-6-luna).

- **Tier 0 (default)** includes file counts, generalized names, table and column aliases, ordinary
  column headings, aggregate join counts, and recognized Finder vocabulary seen on at least three
  files. It excludes actual filenames and paths, row values, images, and document text. The preview
  uses up to 16 export tables with up to 64 columns each.
- **Tier 1** adds up to 20 explicitly selected samples across `--sample-path RELATIVE_PATH` and
  `--sample-row RELATIVE_TABLE_PATH ROW`. The first data row is row 1. Flags may repeat. The
  JSON shows each selected row with its table and column aliases.
- **Tier 2** adds up to ten explicit `--excerpt RELATIVE_PATH` selections, each up to 500
  characters after redaction. Excerpts come from inventoried UTF-8 text or Markdown files up
  to 64 KiB. The kit checks their bytes against the inventory before reading them into the preview.
  It never sends image bytes, PDF pages, or embedded thumbnails.

Use repeatable `--redact 'REGEX'` options at any tier to mask spans in headings or selected samples.
The request body is limited to 48 KiB. Read `llm-disclosure-preview.md` and `llm-payload.json` in state. When ready, copy the displayed
payload SHA-256 and confirm the same route. Use a zero-dollar cap for a local server.

```sh
"$tool" propose-mapping "$state" --route "$route" --confirm-disclosure "$digest" --max-usd 0
"$tool" dry-run "$state" "$state/migration-proposal.json"
```

Set `digest` to the 64-character value from the preview. Prepare a fresh disclosure for every
request, including a retry after a timeout or refusal. The proposal command saves a separate
`migration-proposal.json` and `mapping-rationale.md`. Review or edit the mapping before passing it
to `dry-run`. Add an explicit image grouping mode by editing the mapping if needed. The dry run
uses the same offline evaluator as the starter or a hand-written mapping.

To verify the workflow on synthetic files after building, run
`python3 ArchiveProcessor/scripts/test-migration-mapping.py` from the repository root. The test uses
a loopback stub on a temporary port and consumes no API credits.

## Mapping reference

A minimal mapping preserves paths and proposes fields typed for the catalogue. For example, a CSV
with columns `file` and `caption` can join each PDF to its caption by filename.

```json
{
  "schemaVersion": 1,
  "sourceProfile": {
    "roots": ["primary"],
    "sidecars": [{"id": "captions", "format": "csv", "path": "captions.csv"}]
  },
  "pairing": {
    "sidecarJoins": [{"sidecar": "captions", "column": "file", "matchBy": "filename"}],
    "imageGrouping": {
      "mode": "folder-as-document",
      "sortBy": "natural-filename",
      "importMode": "wrap-image-pdf"
    }
  },
  "fieldRules": [{"id": "caption-title", "from": "sidecar:captions.caption", "to": "title"}]
}
```

- Inputs for a field are `filename`, `stem`, `relative-path`, `folder:N` from one-based folder levels,
  `sidecar:ID.COLUMN` from a declared join, `finder-tags`, `finder-colour`,
  `metadata:KEY` for embedded metadata, or `xmp-sidecar:KEY` for same-stem XMP beside the file.
  Inspect the local inventory for the key spelling.
- `literal` preserves its input. `split-list` with `split` separates a cell into values.
  `value-map` and `finder-colour-map` use an explicit `map`. `exclude` lists exact values to omit.
  `iso-or-decade`, `year-only` and `month-year` use catalogue dates.
  `document-tags-grammar` uses the Suite's Finder tag grammar for supported fields.
  `xmp-dc-field` selects an explicit XMP key.
- Use `sourceRegex` with an accession join or `regex` with `regex-named-groups` and folder rules.
  The pattern must be anchored with `^` and `$`, contain one named capture such as
  `^Box (?<number>[0-9]+)$`, and use at most two simple repetitions. Group repetition,
  alternation, lookarounds and backreferences are rejected. The captured text is the result.
- A target template uses `{name}`, `{stem}`, and optional container values such as `{container.box}`
  within relative path components. Destination collisions are checked under case-insensitive,
  Unicode-normalized comparison, for parent folders as well as files: `Box1/a.pdf` and `box1/b.pdf`
  both wait for review. Image folders have a projected PDF path or Processor staging
  folder, according to `importMode`. Files with multiple image frames require review before approval.
- Add `"originals"` after `"primary"` in `roots` when pairing a separate originals directory. List
  `mirrored` and/or `stem` in priority order. Multiple matches in a tier go to review.

The mapping contract is defined in [migration-spec.schema.json](migration-spec.schema.json).
