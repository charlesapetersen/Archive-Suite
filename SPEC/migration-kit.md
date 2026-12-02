# Personal Repository Migration Kit

The local inventory reads a selected source directory and, optionally, a separate originals directory.
It records relative paths, file formats and sizes, SHA-256 content and extended-attribute fingerprints,
folder depth and name patterns, and candidate metadata joins. It refuses symlinks, hard-linked files,
non-regular files, and cloud placeholders. Directories it cannot read are listed with their reason.

Metadata comes from Finder tags and labels, PDF Info and XMP, image EXIF/IPTC/XMP, and UTF-8 CSV,
TSV, JSON, and JSON-LD exports. JSON tables may be an array of objects or use an `items` or `@graph`
array. Spreadsheet workbooks can be exported to CSV or TSV. Metadata parsers read files up to 128 MiB.
The first six usable page samples are small PNG previews. Image-only folders are potential documents,
with numeric filename ordering. The inventory is private local data, including actual paths, metadata
values, and previews. Use the dedicated disclosure stage when it is available to prepare any model input.

See the [execution plan](../execution-plans/personal-repository-migration-kit.md) for the staged migration
workflow and the owner decisions for 1.1.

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
keys. Keep both local. The browser sheet contains the proposed fields, their evidence and unassigned
values. Download the decisions after reviewing the items. Apply them to that same dry run.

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
  Unicode-normalized comparison. Image folders have a projected PDF path or Processor staging
  folder, according to `importMode`. Files with multiple image frames require review before approval.
- Add `"originals"` after `"primary"` in `roots` when pairing a separate originals directory. List
  `mirrored` and/or `stem` in priority order. Multiple matches in a tier go to review.

The mapping contract is defined in [migration-spec.schema.json](migration-spec.schema.json).
