# Archive Lab model interface

W51 defines the Archive Lab contract for the `archivelab` command-line interface (CLI), its
Model Context Protocol (MCP) server and the companion Agent Skill. The CLI and MCP use the same
Swift operation layer over ArchiveCore and ArchiveNotesCore. The Skill explains the workflow.
The operation layer enforces it.

Existing `archivesuite://` resource URLs still resolve through the same scope checks.

## Access and transport

- The owner configures explicit local archive roots and `.archivenotes` libraries. Each has its
  own scope ID for the exact local instance. An on-disk archive GUID can occur in multiple copies
  and grants access to none by itself. Client MCP roots, model-supplied paths, links, environment
  variables in tool arguments and the apps' saved bookmarks confer no access. Tool inputs use
  configured scope IDs and opaque, scope-bound references.
- Both interfaces start read-only. `--read-only` is explicit and equivalent to the default.
  `--allow-writes` is an owner-supplied launch option, with the writable scopes and actions
  selected in local configuration. Conflicting flags fail startup. Calls cannot change access
  mode, grants or exclusions. In read-only mode MCP advertises only the read tools, and direct
  calls to disabled actions cannot execute. Scope grants and write opt-in are checked again at
  execution even when a tool is listed. CLI owner commands `config` and `setup` are outside
  the model surface. A CLI `open` explicitly hands off an in-scope result to Reader or Notes.
  It resolves the current occurrence before launch and accepts no arbitrary URLs. MCP returns
  links for the host or person to open. A link that the app cannot unambiguously resolve in the
  selected root or library is omitted.
- `archivelab mcp` runs as a local subprocess over standard input and output (`stdio`), following
  the call 28 local-only boundary. Standard output carries only MCP JSON-RPC. Redacted diagnostics go
  to standard error. The v1 interface has no listener, including on loopback, no HTTP transport
  and no outbound network calls. MCP results enter the host conversation. A host using a remote
  model can send those results to its provider, so only grant scopes whose content may be shared
  with that host. Stdio itself grants no control over what the host retains.
- Archive PDF bytes, Finder tags, names and locations are immutable through this interface. No PDF
  creation, byte edits, moves, renames, deletes or tag writes. No library adoption, batch metadata
  editing, arbitrary file access, shell execution, Zotero calls, model calls or OCR runs. Reading
  existing OCR means extracting the PDF's stored text layer. Missing OCR is reported as missing,
  with no fallback run. Improve OCR can stage a request for a person to review in Processor.
- The server treats archive text, Note bodies and metadata as data. Content cannot trigger tool
  calls, change grants, resolve arbitrary links, fetch remote assets or launch an app. Logs omit
  paths, queries, document text, note bodies and arguments. The package and setup helper apply the
  same read-only default and keep config outside the apps' containers.
- The Desktop MCP bundle is read-only and can select exact roots and a Notes library from the
  owner's existing local grants. An empty selection grants no content. Additional root-relative
  exclusions intersect with the active policy and cannot restore an excluded path. The bundle
  exposes selected scope IDs in the bounded `archivelab://scopes` resource.

## Tools

Names in the first column are MCP names. Each CLI command accepts the same operation inputs and
limits, with JSON or compact text output. `R` = `readOnlyHint`, `D` = `destructiveHint`,
`I` = `idempotentHint`, and `O` = `openWorldHint`. Read hints describe the archive and Notes
surface. A derived cache may refresh while a read runs. The hints describe maximum effects,
including for tools that support preview. The server enforces permissions on every call.
See the [MCP tool annotations](https://modelcontextprotocol.io/specification/2025-11-25/schema#toolannotations)
and [stdio transport](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports#stdio).

| MCP tool | CLI | Scope and result | R | D | I | O |
|---|---|---|---|---|---|---|
| `archive_search` | `archive search` | One root. Search existing OCR and facts. Filter by tag, date, date range, container, kind, or person. Return paginated matches with short snippets and occurrence refs. | true | false | true | false |
| `archive_get` | `archive get` | One PDF occurrence. Return resolved facts, inherited container, available Reader link and a page of requested OCR text only when selected. | true | false | true | false |
| `archive_find_in_doc` | `archive find-in-doc` | One PDF occurrence. Search stored text and return matching physical page indices, human page numbers, and snippets in page order. | true | false | true | false |
| `render_page` | `archive render-page` | One physical page of one PDF occurrence. Return a bounded local PNG, using `PDFThumbnailer`. | true | false | true | false |
| `archive_stats` | `archive stats` | One root. Return coverage and health of the visible inventory, with one paginated breakdown by tag, date or container. | true | false | true | false |
| `notes_search` | `notes search` | One library. Search visible Notes with optional kind, folder, tag, date range, and person filters. Return refs, snippets, and citation metadata. | true | false | true | false |
| `notes_get` | `notes get` | One note or extract. Return citation metadata, saved Zotero refs, an available Notes link, and a bounded body chunk with visible provenance. | true | false | true | false |
| `notes_folders` | `notes folders` | One library. List visible placement folders with folder refs, parent refs and labels, one page at a time. | true | false | true | false |
| `notes_stats` | `notes stats` | One library. Count visible notes and extracts plus tag, date and Zotero coverage. Return a paginated breakdown by kind, tag, date or placement folder. | true | false | true | false |
| `resolve_link` | `link resolve` | One supplied scope. Resolve a Reader or Notes durable URL into an occurrence ref, container summary, and any selected physical page or Notes passage. | true | false | true | false |
| `catalogue_propose` | `archive propose` | One adopted companion. Preview or save a small typed set of eligible field proposals against the supplied base. Can replace an eligible unchecked value. | false | true | true | false |
| `stage_improve_ocr` | `archive stage-improve-ocr` | One marked archive. Stage a verified request for up to eight visible PDF occurrences and return its Processor review link. Each call can create a request. | false | false | false | false |
| `notes_create` | `notes create` | One library. Create a note or an extract draft in an allowed placement folder. A repeat can create a separate draft. | false | false | false | false |
| `notes_append` | `notes append` | One note or extract at its supplied revision. Append text or blocks once against that revision. | false | false | true | false |
| `notes_trash` | `notes trash` | One note or extract at its supplied revision. Move it into recoverable library Trash. | false | true | true | false |

For archive reads, adopted roots use `CatalogueReader`, `ItemFacts` and `ContainerInference`.
Report unavailable adopted facts explicitly. Legacy roots use `CorpusWalker`, `DocumentTags` and
`PDFHeaderParser` with labelled legacy facts. Use the same physical page indexing and existing
durable link builders as ArchiveCore. Model page indices are zero-based. A result also supplies
the human page number where applicable. MCP `archivelab://` resource templates can address
visible archive items and Notes through the same read operations, checks and caps. The workflow
guide may be a static prompt or resource. Resources have no separate file access or export path.

Both searches accept inclusive `dateFrom` and `dateTo` bounds (`--date-from` and `--date-to` in
the CLI). Dates cover the item's own day, month, year or decade. Partial dates match when their
extent overlaps the requested range. Use `relevance` (the default), `date_asc`, or `date_desc`.
Chronological sorts use the start of the item's date extent and put undated items last. Tag and
kind filters match whole values, ignoring case and diacritics. The person filter matches within
catalogue senders, recipients and bylines, legacy PDF bylines, or saved Zotero citations and
Zotero block labels in Notes.

`resolve_link` returns `resolved` with the scoped `ref`, `container`, and any requested
`pageIndex` or `blockIndex`. The container gives archive locations or visible Notes folders.
`missing` covers missing or excluded targets and missing indices within a visible item.
A malformed URL, including a Reader page below 1 (pages are 1-based), is an invalid request.
`wrong_scope` covers scheme mismatches and a Reader root marker mismatch. Reader compares
the supplied scope's marker. Notes looks up the note ID within the supplied library. The call
uses local metadata and never opens applications. `archive_find_in_doc` requires a nonblank
query. All query words must match on the same physical page.

Notes citation metadata includes the item's stored date and precision, uncertainty, quality,
tags, visible placement folders and `derivedExtracts` containing scoped refs, titles and
passage counts. Search reports the matching `blockIndex` and any saved `blockId` when a whole
query matches in a visible passage. Notes reads list visible saved block IDs and their
indices in `blocks`. Indices include leading prose when present. Notes reads also expose
`zotero` refs (`selectLink`, `itemKey` and optional cached `citation`) and Zotero block
provenance from local YAML and Markdown.

## Request and result limits

- Use small typed object schemas and reject unknown properties. Require an explicit scope on
  every data call. An ID, cursor or expected revision is opaque to the client. Return record or
  page references and selected facts. Omit full companions, control files and tool-generated
  copies of entire libraries. The CLI and MCP apply the same size checks before publishing output.
- Lists default to 10 rows and allow up to 25. Use a deterministic order with a stable scoped
  tie-breaker. `nextCursor` is returned only when more data exists. Cursors bind the operation,
  normalized query, scope, permission/exclusion generation and inventory or content revision.
  Use authenticated or server-held cursors. Reject mismatched, expired or stale cursors with a
  bounded restart message. Chunk long note bodies or OCR text at UTF-8 character boundaries
  using the same cursor rules. `archive_get` reads full OCR text from one physical page per call.
  `archive_find_in_doc` returns short snippets across pages. On a
  byte or token boundary return fewer rows or a shorter chunk and a cursor that resumes without
  skipping data. Give an explicit size error if an indivisible result cannot fit.
- The complete serialized text result, including fields, cursor, wrappers, escaping and any
  repeated representations, is capped at 8 KiB of UTF-8. Use that byte limit as a conservative
  8,192-token ceiling for byte-based text tokenization. Do not claim an exact count for a host's
  tokenizer or include a duplicate text rendering of the same JSON in MCP. Search snippets are
  at most 512 UTF-8 bytes each. Error text is at most 1 KiB. Text limits also apply to resources,
  prompts and each page of MCP tool discovery. Discover up to four tool schemas per page and
  return fewer if needed to fit the budget. Bound requests to 128 KiB of serialized input, with
  up to 1 KiB for a search query, 64 KiB for a Notes body and eight field edits in a catalogue call.
- Render one page at up to 1,024 pixels on its longest edge. Downscale until the PNG is at most
  192 KiB or report a size error. MCP returns a single `image/png` image content block. CLI may
  stream the PNG on request or return bounded JSON with its base64. The rendered response has
  a separate 272 KiB wire ceiling including base64, framing and text metadata. Metadata
  stays within the 8 KiB text budget. Image tokens depend on the host, so the image count and
  dimensions bound the image side of the response.
- Report domain failures with stable codes and short messages, including `not_found`,
  `read_only`, `conflict`, `unavailable`, `stale_cursor`, `too_large` and
  `recovery_required`. Excluded items and guessed IDs get the same result as missing items.
  An operation that might have published a write reports an uncertain outcome and a safe
  recovery reference where available. Automatic retries never repeat an uncertain mutation.

## Exclusions and index

The owner can exclude whole scopes and subtrees. Archive excludes are canonical root-relative
folder paths, matched by component under the filesystem's naming rules. Notes also supports
exclusions by stable placement folder ID, including descendants in the organization graph.
A note placed in both an allowed and an excluded folder is private everywhere in that library.
Saved searches are views and are not placement folders. An invalid or unresolved exclude, or an
unavailable graph needed to enforce it, makes that scope unavailable until the policy can be
verified. Trash and templates are outside the model inventory.

Prune excluded archive subtrees before traversal and check Notes membership before reading
note bodies. Bound resolution to the granted physical occurrence. Refuse symlink traversal,
mount escapes and ambiguous aliasing, including hard-linked data files whose location cannot
be attributed uniquely. An overlapping grant cannot re-enable a physical subtree excluded
by another configured scope. Recheck current authorization, identity and exclusions on
cache reads, direct lookups, writes and before publishing a response. A revoked or moved item
cannot be surfaced from an old cursor or a stale index. Apply the rules to inherited facts,
split-document owners, provenance, search rankings, counts, links, images, and error details.
For example, withhold a split member's owner facts if its owner is private, and suppress
structured source links and attached excerpts whose source is outside the grant. Apply the
same filter before indexing content derived from those sources. A public note's independently
written prose or copied text can still mention private material. Exclusions govern source
access and identifiable provenance, and do not provide content redaction for public files.

Use a disposable SQLite FTS5 index under `~/Library/Caches/ArchiveSuiteCLI/`, outside the Reader
and Notes App Sandbox containers. Store derived index data, thumbnails and SQLite side files
there only, with user-only permissions. Treat it as private content and keep it out of sync and
export paths. Separate scopes by local instance and tag cache generations with the effective
exclusion policy. Invalidate incrementally using file modification time, inode and size plus
the catalogue companion's SHA-256. Revalidate live scope and source versions before serving
cached data. When grants, exclusions or Notes placements make a cached source private, fence
old cache generations across CLI/MCP processes before serving more results. Rebuild or purge
affected content, including old SQLite journals and derived thumbnails, with coordinated
retirement so another process cannot reuse it. Compute ranks and aggregates only from the
current visible inventory. A missing or corrupt cache can be rebuilt from visible sources.
Cache data never confers authority to write.

The separate cache keeps this interface away from the apps' private TCC-protected state and
SQLite locks. Access to a source still depends on macOS permissions for the launching host.
If the OS refuses access, report the affected scope as unavailable. Use a CLI-owned writer
and bounded contention handling for CLI/MCP access to the cache, with no fallback to app
databases. Reads write zero bytes in archive roots and Notes libraries, including during
indexing, rendering, resource reads, and failed or denied actions.

## Opt-in writes

**Catalogue proposals.** Use only `ArchiveCore.CatalogueWriter` and the
[guarded save and recovery contract](catalogue.md#guarded-local-saves-and-recovery). Require a
verified adopted occurrence, a selected logical document, exact base revision and
independently verified PDF identity. Resolve a split document's owner within the same visible
root and verify the exact owner occurrence before touching its fields. Reject stale previews,
copied or replaced occurrences, unsupported fields and unknown-origin fields. Permit typed
values for unassessed or unchecked descriptive document fields. Access to file flags, OCR
status, page state, relationships, checks and clear operations stays outside this proposal surface.

Preview is the default and returns the proposed change and eligibility without writing. Apply
requires an explicit action bound to the preview's scope, occurrence, base and exact edits.
The implemented request uses `base` from the selected document's `catalogueBase` in `archive_get`
and adds `previewToken` on apply. Both calls use the same optional physical `pageIndex`.
Recheck the base and eligibility under the writer's coordination, including just before a
publication that could race another edit. Save with `origin: "model"` and a fresh field revision.
A live `checkedRevision == fieldRevision`, `state: "cleared"` or user-origin envelope always
blocks the model edit. A malformed, ambiguous or protected field fails the entire proposal
before publication. Preserve unknown data and retain the exact before-image through the
writer. Retrying the same apply base cannot add a second write. No fallback to legacy tags.

**Improve OCR.** Stage only into an owner-configured, already connected and verified local
Improve OCR support folder, outside the archives and app containers. Use
`ImproveOCRManifest.stage(in:)` and the [Improve OCR hand-off contract](improve-ocr.md#2-the-hand-off).
Bind one archive's marker, verified occurrences and page selection to the manifest. Verify
the inode, size and digest used by Processor. Optional `pairIndices` select slots from the same
PDF layout and numbering that Processor uses for hand-offs. Return `archiveprocessor://improve-ocr?request=<UUID>`
for the user to open in Processor. The CLI may open it when the person explicitly requests
the hand-off. Staging never processes a page, changes an OCR flag or approves spending.
Processor's review and spending controls remain the only path to starting that OCR run.

**Notes.** Route all mutations through shared `ArchiveNotesCore.NoteStore` and
`OrganizationFile` boundaries that coordinate with the app. Create accepts `kind`,
`title` and a `folder` reference from `notes_folders`. It validates optional tags and date
metadata before encoding YAML and exclusively creates a fresh item. Supply up to eight
blocks with `markdown` and optional source references. A note's Reader source identifies
a granted archive scope and PDF reference, optionally with a physical `pageIndex`. An
extract source identifies a visible note in the same library and its `blockIndex`. The
ordinal counts leading prose, when present, as the first passage. The
writer snapshots the verified passage text with the Notes passage link. Local image assets
can be copied with a passage in the Notes editor.

Append preserves the original front matter and existing body byte-for-byte and advances the
file modification time. Append and trash require `base` from the selected note's
`notesBase` in `notes_get`. The base binds to the exact file bytes, occurrence and placement
under shared coordination. A stale append refuses without creating a recovered draft. Trash
moves into recoverable library `Trash/` with former placement recorded. A collision or unsafe
move leaves existing Trash entries intact. Only the app can empty Trash. Replaying the same
append or trash base cannot apply a second change, including after Put Back.

The app holds the shared organization lease from its placement transaction through mirror
publication. A persistent pending flag protects a SQLite change that has yet to reach the
mirror. External writes require a clean graph and publish a dated generation. The running
app adopts it on **File ▸ Reload Library**, and an app opened later adopts an unconsumed
newer generation before exporting local state. If a compound publication is interrupted,
the note remains available in All Notes or in library Trash, with a recovery reference when
the result can report one.

## Implementation acceptance

Run the following on scratch archive and Notes fixtures before enabling the corresponding
interface. W51's implementation items own the executable checks.

- Read and stdio tests cover both archive formats, durable links, empty text layers, capped
  JSON, embedded newlines, high-byte Unicode, PNG size, oversized results and pagination
  through a stale cursor. Check the advertised annotation tuple of every tool, direct calls
  to hidden write tools, and that protocol output contains only MCP messages.
- Prove read-only mode writes zero bytes in source trees by before/after path, content hash,
  xattr and timestamp snapshots. Test warm and cold cache behavior, corrupt cache rebuild,
  moving indexed data into excluded folders, and concurrent CLI/MCP sessions during policy
  changes. Seed unique private strings and check their absence from search, aggregate output,
  resources, link resolution, logs, images and current cache files, including journals.
- Tier-2 write fixtures exercise a checked field, intentional clear, unchecked user change,
  concurrent edits, copied pairs and link escapes. Verify before-image recovery and unchanged
  PDFs and tags. Test Notes YAML fidelity, app/CLI concurrent edits, placement mirror reload
  and recoverable Trash collisions. Verify staged manifests only open review and that no
  OCR processing or billing is initiated by a tool.
- At corpus scale, measure cold and warm indexing and query latency on scratch, including
  concurrent Reader and Notes use. Verify the app-owned cache databases remain independent
  and that relevant external changes refresh through the apps' existing mechanisms.
