# Personal Repository Migration Kit — Execution Plan (`W49.personal-repository-migration-kit`)

> **Status:** Planning completed November 27 (`W49.personal-repository-migration-kit`). The owner moved
> implementation into 1.1 on November 30, 2026. The live build items run from `W49.migration-kit-inventory`
> through `W49.migration-kit-verify`. The November 30 owner walkthrough settled the 1.1 scope in §8.

## 1. Goal & relationship to `SPEC/adoption.md`

`W49.corpus-adoption-tool` (`SPEC/adoption.md`) handles one specific legacy repository: Finder tags parsed by
`DocumentTags`, Red/Purple Finder colour labels, and a mirrored/stem `Archival Photos JPEGS` tree. Other
historians, archivists, and personal researchers bring very different existing archives:

- nested folder hierarchies encoding repository, collection, box, folder, and date (`Archive/Box 12/1964-03_Memo.pdf`);
- spreadsheets or databases (CSV, TSV, XLSX, Airtable, FileMaker, Zotero CSV/BibTeX, Tropy JSON-LD, Omeka)
  joined to scans by filename, accession number, or folder;
- raw image folders (one folder per document, or numbered JPEGs/TIFFs with no PDF wrapper yet);
- Finder tags, Lightroom/Bridge XMP sidecars, IPTC/EXIF keywords, or Markdown/YAML note sidecars.

Writing bespoke importers for every personal convention does not scale. Instead, the **Personal Repository
Migration Kit** separates **format discovery** from **execution**:

1. A **deterministic, offline, read-only scanner** inventories the user's repository and summarizes its
   structure, file formats, metadata sources, and join patterns.
2. An **optional, user-gated LLM step** inspects only an explicitly disclosed, redactable preview of that
   inventory and proposes a **declarative, deterministic mapping specification (`migration-spec.json`)**.
3. The user reviews both the proposed mapping rules and a full dry-run preview of resulting catalogue records,
   refining rules or resolving flagged exceptions before anything is copied.
4. A **purely deterministic, offline, resumable importer** executes the approved `migration-spec.json` into a
   **separate derived Archive Suite copy**, reusing the exact catalogue filing, preservation, ledger, and
   verification boundaries defined in [`SPEC/catalogue.md`](../SPEC/catalogue.md) and
   [`SPEC/adoption.md`](../SPEC/adoption.md).

**Core design rule:** the language model proposes *declarative rules* for human review — it never mutates
files, never touches the source tree, and never writes unreviewed per-file facts directly into an archive.

---

## 2. Hard safety and privacy invariants

Every invariant from owner call 31, `SPEC/adoption.md`, and the Reader Core Directive binds the kit:

1. **Source files stay strictly read-only and intact.** Every stage opens source trees read-only, never writes
   or strips xattrs/tags on the source, refuses symbolic links escaping the root, never triggers cloud-provider
   placeholder downloads, and checks source SHA-256 digests and metadata again before and after import.
2. **Import into a separate derived copy only.** The destination directory must be new or empty. Source,
   optional originals, destination, and state directories must be pairwise disjoint, checked by `(dev, ino)`
   as well as canonical path (matching `SPEC/adoption.md`). Discarding a bad migration is always a safe
   deletion of the derived copy and state folder.
3. **Explicit pre-flight data disclosure before any language model runs.** Before any local or cloud model
   receives a single byte, the kit generates a human-readable **Disclosure Preview** (`llm-disclosure-preview.md`)
   plus the exact byte-for-byte payload (`llm-payload.json`) and its SHA-256 digest:
   - Names the exact route (on-Mac local model at `$0` vs a cloud provider on the user's key), exact request
     size, an offline token estimate, and hard upper-bound dollar cost. The `SPEC/adoption.md` cost-cap
     contract refuses unlisted prices and requires an explicit `--max-usd` at least equal to the worst-case estimate.
   - Shows the **exact disclosure tier** selected by the user (defaulting to the narrowest tier):
     - **Tier 0 (Structure only — default):** file extension counts, directory-depth & folder-name shape
       histograms, filename token templates (with digits/names generalized, e.g. `YYYY-MM-DD_<TEXT>_<NNN>.pdf`),
       sidecar column headers, distinct controlled-vocabulary values above a frequency floor, and zero raw
       paths, zero images, zero document text.
     - **Tier 1 (Structure + sampled metadata rows — opt-in):** Tier 0 plus up to `N` (default 20) user-selected
       sample relative paths and sidecar metadata rows, after applying any user-supplied redaction regexes
       (names, restricted collection codes, private notes).
     - **Tier 2 (Structure + sampled text excerpts — opt-in):** Tier 1 plus short plain-text excerpts (up to
       500 chars each from up to 10 user-selected files) when unstructured text or notes must be inspected to
       infer a mapping. **Raw archival page images are never sent by the mapping proposer.**
   - Requires explicit confirmation pinned to the exact approved payload digest
     (`--confirm-disclosure <sha256>` in CLI, or an inspected scrollable preview + confirm button in GUI) so no
     silent prompt expansion or unreviewed sample can ever leave the machine.
   - Offers a **zero-LLM mode** (`--offline-template`) that emits an annotated `migration-starter.json`
     purely from deterministic heuristics for repositories with strict no-AI agreements.
4. **Provenance on every imported field.** Every field written to `*.archivesuite.json` carries
   `origin: "imported"` (never `"user"`), with `evidence` citing the rule ID in `migration-spec.json`, the
   spec digest, and the verbatim source value (path segment, CSV column+cell, XMP tag, or Finder tag).
5. **No silent coercion or overwrites.** Unmapped columns, unrecognized date strings, duplicate join keys, and
   ambiguous pairings never guess silently: they surface as review reason codes and stay unimported (or keep
   verbatim text in `subjects` only when explicitly configured) until the user decides.

---

## 3. Six-stage workflow

Each stage is an independent, resumable run storing durable artifacts in a dedicated `state/` directory under
a single-writer lock (mirroring `SPEC/adoption.md`):

| Stage | Command / Mode | Network / Cost | Inputs | Outputs in `state/` |
|---|---|---|---|---|
| 1. Inventory | `inventory` | Offline · `$0` | Source tree(s), optional sidecars/originals | `inventory.json`, `inventory-report.md` |
| 2. Disclose & Propose | `prepare-disclosure` → `propose-mapping` | Offline preview; opt-in local (`$0`) or cloud LLM (capped) | `inventory.json`, disclosure tier, redactions | `llm-disclosure-preview.md`, `llm-payload.json`, `migration-proposal.json`, `mapping-rationale.md` |
| 3. Dry-Run & Review | `dry-run` / `review` / `decide` | Offline · `$0` | `inventory.json`, `migration-spec.json` | `migration-manifest.json`, `review-sheet.html`, `dry-run-report.md` |
| 4. Import | `import` | Offline · `$0` | `migration-manifest.json`, read-only source | Derived archive copy (`*.pdf`, `*.archivesuite.json`, `Preservation/`), `migration-ledger.json` |
| 5. Verify | `verify` | Offline · `$0` | Derived archive, `migration-manifest.json`, source | `verify-report.md` (exit nonzero on any mismatch) |
| 6. Containers & Receipt | `containers` | Offline · `$0` | Verified derived archive, `migration-spec.json` | `.archivesuite/containers.json` (in derived copy), `migration-receipt.md` |

### Stage 1 — Local Inventory (`inventory`)

Read-only scan producing `inventory.json` and human-readable `inventory-report.md`:

- **File census:** counts and total bytes by format (`pdf`, `jpg`/`jpeg`, `png`, `tif`/`tiff`, `heic`, `md`,
  `txt`, `csv`/`tsv`, `xlsx`, `json`, `xml`, `xmp`, other), encrypted/unreadable PDFs, cloud placeholders
  (recorded as `source-offline`, never hydrated), symlinks/hardlinks (refused cleanly).
- **Structural signature:** directory tree depth, folder-level naming patterns (detecting common `Archive /
  Collection / Box / Folder` or `YYYY / MM` layouts), filename tokenization and delimiter patterns.
- **Metadata source discovery:**
  - macOS Finder tags & colour labels (read-only xattr inspection);
  - embedded PDF Info / XMP metadata (`Title`, `Author`, `Subject`, `Keywords`, `CreationDate`);
  - image EXIF / IPTC / XMP sidecars (`*.xmp`);
  - tabular sidecars (`*.csv`, `*.tsv`, `*.json`, Zotero/Tropy exports): column headers, fill rates, candidate
    join columns (exact path, filename, stem, accession ID), and top distinct values for low-cardinality columns.
- **Image-only & pairing detection:** flags image folders without PDFs (candidate multi-page document groups)
  and candidate original-image trees matching PDF stems or mirrored relative paths.

### Stage 2 — Disclosure Preview & Mapping Proposal (`prepare-disclosure` → `propose-mapping`)

1. `prepare-disclosure STATE --route ROUTE` defaults to Tier 0. For higher tiers use the explicit
   sample selections in the [migration guide](../SPEC/migration-kit.md#request-optional-model-suggestions). It builds:
   - `llm-payload.json`: the exact JSON sent to the model;
   - `llm-disclosure-preview.md`: plain-language breakdown of every key in `llm-payload.json`, count of
     redacted spans, exact model route, token estimate, worst-case dollar cost, and the payload SHA-256.
2. The user inspects `llm-disclosure-preview.md` (and `llm-payload.json` if desired).
3. `propose-mapping STATE --route ROUTE --confirm-disclosure SHA256 --max-usd CAP` verifies
   the SHA-256 matches `llm-payload.json` byte-for-byte, enforces the cost cap, and requests structured JSON
   conforming to `migration-spec.schema.json`. The named route and preview must still match, and each approval
   is usable once. The provider can report exact token usage only after the approved request.
4. Every proposed rule in `migration-spec.json` carries a plain-language `rationale`, `confidence`
   (`high`/`medium`/`low`), and `questions` for the user (e.g., *"Folder level 2 looks like Box numbers in 84%
   of folders and topic names in 16% — confirm which folders are Boxes vs Topics"*).
   The CLI saves these suggestions to `migration-proposal.json` separately from the mapping already used by
   a dry run. Both starter and proposed mappings use the same version 1 schema.
5. `propose-mapping --offline-template` skips the model entirely and generates `migration-starter.json`
   using deterministic heuristics (existing `DocumentTags` grammar + obvious ISO-date filename patterns + direct
   sidecar column-name matches).

### Stage 3 — Dry-Run Simulation & Interactive Review (`dry-run` / `review`)

Runs `migration-spec.json` deterministically over every record in `inventory.json` (zero network, zero source
writes) and produces:

- `migration-manifest.json`: every planned output item, target relative path in the derived copy, proposed
  catalogue fields (`SPEC/catalogue.md` §"What each record owns"), provenance rule IDs, preservation pairing,
  container assignment, and any review reason codes.
- `dry-run-report.md` + optional self-contained `review-sheet.html` (following root `CLAUDE.md` sheet rules:
  notes per item, every unasked incoming field listed explicitly, upright page thumbnails for sampled visual
  checks):
  - Rule coverage table (how many files each mapping rule matched, with 3 representative before→after examples
    per rule);
  - Unmapped-data audit (every sidecar column, Finder tag, or XMP key that no rule consumed, so nothing is
    silently dropped without the user seeing it);
  - Reason-code buckets matching and extending `SPEC/adoption.md` (`date-ambiguous`, `date-incomplete`,
    `join-missing`, `join-ambiguous`, `target-path-collision`, `type-conflict`, `original-missing`,
    `original-ambiguous`, `original-shared`, `format-needs-pdf-wrap`, `source-offline`, `pdf-unreadable`,
    `already-catalogued`).
- Users iterate freely: edit `migration-spec.json` (or ask the LLM for a targeted rule revision via a fresh
  disclosed payload) and re-run `dry-run`, or bulk-decide reason groups (`decide --reason <code...> --action
  accept|skip`) just like `adopt-archive.sh`.

### Stage 4 — Journaled Import into Separate Copy (`import`)

Executes only `decision == "accept"` entries from `migration-manifest.json` into a new/empty destination root:

- **PDF inputs:** reuses `SearchableArchival.catalogueCopy` (adding only the Suite XMP identity, preserving
  original PDF bytes/pages/annotations/OCR) and writes the adjacent `*.archivesuite.json` companion via
  `CataloguePairFiler`'s journal and lock, with matched original images copied verbatim into
  `Preservation/<document UUID>/<file UUID>/`.
- **Image-only inputs (non-PDF source folders):** two explicit, spec-declared modes:
  - `wrap-image-pdf`: wraps each grouped image set into a lossless reading PDF with Suite XMP identity +
    adjacent companion + exact source image bytes in `Preservation/` (flagged `ocrPending` / un-OCRed so
    Processor can OCR later without re-scanning);
  - `stage-for-processor`: copies source images into a separate Processor intake staging folder with a
    pre-populated metadata sidecar so Processor's normal OCR + filing pipeline builds the final PDFs.
- **Directory mapping:** preserves source relative paths by default, or applies deterministic folder-template
  renaming declared in `migration-spec.json` (rejecting collisions, `..` traversal, or reserved names like
  `.archivesuite` and `Preservation` during Stage 3 dry-run).
- **Interruption safety:** reuses `SPEC/adoption.md`'s ledger (`migration-ledger.json`) freezing operation ID,
  source SHA-256, companion bytes, destination proof, and preservation map before filing. Interrupted runs
  resume cleanly without duplicate filing; any source drift since Stage 1 aborts before writing.

### Stage 5 — Independent Verification (`verify`)

Runs automatically at the end of `import` and on demand:

- Re-reads the entire derived archive through `CatalogueReader` and validates every companion against
  `SPEC/catalogue.schema.json`;
- Confirms every accepted manifest entry landed at its expected relative path with matching page count and
  every mapped field equal to the approved proposal;
- Confirms every preserved original matches its source SHA-256 byte-for-byte;
- Confirms every source file's SHA-256 and xattrs remain byte-identical to Stage 1's inventory.

### Stage 6 — Container Records & Migration Receipt (`containers`)

- Emits `.archivesuite/containers.json` inside the derived archive from the approved folder-to-container rules
  in `migration-spec.json` (reusing `SPEC/containers.md` schema and `Adoption`'s container-run builder).
- Writes `migration-receipt.md` (with counts, rule summary, `migration-spec.json` SHA-256, disclosure log
  hashes, skipped items, and verification verdict) into `state/`.

---

## 4. Declarative `migration-spec.json` contract

Keeping the mapping format small, human-editable, and deterministic ensures that LLM proposals and hand edits
share one auditable artifact:

```json
{
  "schemaVersion": 1,
  "sourceProfile": {
    "roots": ["<relative alias: primary>", "<relative alias: originals>"],
    "sidecars": [{ "id": "meta-csv", "format": "csv", "path": "metadata.csv", "encoding": "utf-8" }]
  },
  "pairing": {
    "sidecarJoins": [
      { "sidecar": "meta-csv", "column": "filename", "matchBy": "stem", "onMultiple": "review" }
    ],
    "originals": [
      { "tier": "mirrored", "originalsRoot": "originals" },
      { "tier": "stem", "originalsRoot": "originals" }
    ],
    "imageGrouping": { "mode": "folder-as-document", "sortBy": "natural-filename", "importMode": "wrap-image-pdf" }
  },
  "containers": {
    "folderRules": [
      { "id": "c-repo", "depth": 1, "field": "repository" },
      { "id": "c-box", "depth": 2, "regex": "^Box\\s+(?<box>.+)$", "field": "box" },
      { "id": "c-folder", "depth": 3, "field": "folder" }
    ]
  },
  "fieldRules": [
    { "id": "f-date", "from": "sidecar:meta-csv.date", "parser": "iso-or-decade", "to": "documentDate" },
    { "id": "f-sender", "from": "sidecar:meta-csv.from", "split": ";", "to": "senders" },
    { "id": "f-subj", "from": "finder-tags", "exclude": ["Read", "Unread"], "to": "subjects" },
    { "id": "f-read", "from": "finder-tags", "map": { "Read": "read", "Unread": "unread" }, "to": "readState" }
  ],
  "folderLayout": { "mode": "preserve-relative-paths" },
  "unmappedPolicy": { "sidecarColumns": "report-and-skip", "finderTags": "subjects" }
}
```

**Built-in deterministic parsers (no arbitrary code execution):** `migration-spec.json` may reference only an
allow-listed set of built-in parsers (`literal`, `regex-named-groups`, `iso-or-decade`, `year-only`,
`month-year`, `split-list`, `value-map`, `document-tags-grammar`, `finder-colour-map`, `xmp-dc-field`). The
LLM can **never** emit shell commands, Python/Swift snippets, or executable scripts.

---

## 5. Architecture & reuse with Archive Suite

| Component | Proposed location | Reuses from 1.0 |
|---|---|---|
| Shared spec schema & docs | `SPEC/migration-kit.md`, `SPEC/migration-spec.schema.json` | `SPEC/catalogue.schema.json`, `SPEC/adoption.md`, `SPEC/containers.md` |
| Inventory + spec evaluator + dry-run engine | `packages/ArchiveCore/Sources/ArchiveCore/Migration/` (or `ArchiveProcessor/.../Migration/`) | `DocumentTags`, `ArchiveDate`, `CatalogueRecord`, `CatalogueReader`, `CataloguePairFiler`, `JPEGPartnerIndex` |
| Disclosure builder & LLM proposer | `ArchiveProcessor/.../Migration/DisclosureBuilder.swift` + `MappingProposer.swift` | Processor's existing provider client, local MLX route, cost estimator & cap guard from `Adoption/` |
| Headless CLI entry point | `ArchiveProcessor/scripts/migrate-archive.sh` | Same step-by-step CLI pattern as `ArchiveProcessor/scripts/adopt-archive.sh` |
| Review sheet / optional GUI wizard | Standalone HTML review sheet first; Processor sheet later | Root `CLAUDE.md` owner-sheet conventions |

**Why Swift + `ArchiveCore` for stages 1, 3, 4, 5, 6:** sharing `CataloguePairFiler`, `CatalogueReader`,
`SearchableArchival.catalogueCopy`, and `DocumentTags` directly guarantees 100% wire compatibility with
`SPEC/catalogue.md` and avoids duplicating PDF XMP identity writing or companion validation in a second
language.

---

## 6. Phased 1.1 implementation plan

Each phase is a bounded, testable 1.1 queue item.

1. **Phase 1 (`W49.migration-kit-inventory`) — Shipped 2026-12-01.** The [migration guide](../SPEC/migration-kit.md)
   records the local inventory, mapping contract, CLI and browser review. Phase 2 consumes the inventory. Phase 3
   consumes the reviewed manifest and its pinned inventory and mapping.
2. **Phase 2 (`W49.migration-kit-mapping`) — Shipped 2026-12-01.** The [migration guide](../SPEC/migration-kit.md)
   records the offline starter, three disclosure tiers, and the one-request confirmation and spending cap for
   local and cloud suggestions. The scratch CLI proof inspects the actual bytes sent to a loopback server.
3. **Phase 3 (`W49.migration-kit-import`) — Journaled importer, verification & containers (`M` · Tier-2):** Wire Stage 4 (`import`) onto
   `CataloguePairFiler` + `SearchableArchival.catalogueCopy` + `Preservation/` (including `wrap-image-pdf`
   and `stage-for-processor` for image-only folders), Stage 5 (`verify`), and Stage 6 (`containers`), with
   crash-recovery and source-immutability tests matching `scripts/test-adoption.sh`.
4. **Phase 4 (`W49.migration-kit-verify`) — End-to-end verification & documentation (`S`):** Run the kit end-to-end on synthetic exports modeled
   after Zotero, Tropy, and spreadsheet-backed photo archives, document the command-line entry point and browser review,
   and exercise both image-only routes, including the handoff to Processor and interruption recovery.

---

## 7. Non-goals (keep scope clean)

- **No in-place migration:** The kit never modifies source files or converts a repository in place.
- **No direct proprietary binary database parsing in v1 of the kit:** Tools like DEVONthink, FileMaker, or
  Lightroom have built-in CSV/JSON/XML/XMP exports; the kit ingests standard open interchange files (CSV, TSV,
  JSON, XML, XMP, Markdown/YAML) rather than reverse-engineering closed databases. (DEVONthink import for
  Notes remains its own separate on-hold plan: `execution-plans/devonthink-import.md`.)
- **No executable code in `migration-spec.json`:** Only declarative, allow-listed parsers run on user data.
- **No silent OCR during migration:** Image-only archives either wrap into un-OCRed PDFs with preserved
  originals or stage into Processor's normal OCR workflow so OCR cost and model selection remain explicit.

---

## 8. Owner decisions for 1.1

Recorded in the November 30, 2026 walkthrough (7:38 a.m. Pacific report).

1. **First interface.** Ship the Terminal commands and a self-contained browser review sheet first. A guided
   Processor migration wizard is a later interface to the same engine.
2. **Default model disclosure.** Start with Tier 0: structure and controlled vocabularies, with no sample paths
   or metadata rows. Explain how to opt in to samples. Require confirmation of the exact preview before every
   model call and keep the offline mapping option available.
3. **Image-only folders.** Ship both routes in 1.1. Offer a browsable PDF with original images preserved and OCR
   available later, or stage the grouped images and metadata for Processor's regular OCR and filing workflow.
