# Corpus Conversion on Google Colab (`W49.colab-corpus-convert` & `W49.colab-corpus-convert-full`)

<!-- plan-manifest
plan: execution-plans/colab-corpus-conversion.md
closeout: W49.colab-corpus-convert-full
items:
  - phase-1: W49.colab-corpus-convert (DONE)
  - approach-review: W49.colab-corpus-convert-approach-review (DONE)
  - phase-2: W49.colab-corpus-convert-full (OPEN, closeout)
-->

**Status (updated 2026-12-05):** Split into two phases per owner direction (2026-12-05):
1. **Phase 1 — Scoped Test Conversion (`W49.colab-corpus-convert`, PRE-APPROVED 2026-12-05):** Converts only corpus items tagged **`Unread` AND `P10`** (plus enclosing `Box`/`Folder` label photos in those folders) onto the 2 TB external HD so the owner can test Archive Reader and Archive Notes on active research material. `W49.colab-corpus-convert-owner-ok` is pre-approved; execution waits automatically behind the 8 technical prerequisites (`W40.h3`, `W52.proc-glyphless-font-build`, `W52.place-print-vision-hybrid`, `W49.proc-unified-signals-verify`, `W52.historical-dates-v2`, `W49.proc-note-link-switch-verify`, `W49.proc-note-link-residuals`, and `W49.note-link-final-check`). Paired with **`W49.notes-devonthink-tag-seed`** to pre-fill Archive Notes with all DEVONthink user tags for this test.
2. **Phase 2 — Full ~102k Conversion & Carry-Forward Merge (`W49.colab-corpus-convert-full`, gated behind `W49.colab-corpus-convert-full-owner-ok`):** Converts the full pre-app archive (`~/Desktop/Google Drive/Archival Photos/`, ~102,478 PDFs across 375 folders, plus sibling `Archival Photos JPEGS/`, ~98,030 JPEGs) onto the 2 TB external HD, carrying forward 100% of owner edits made in Archive Reader and preserving every Archive Notes `archivereader://` link/UUID from Phase 1. `W49.notes-devonthink-import` waits behind `W49.colab-corpus-convert-full`.

*(Note: `"Google Drive"` in `~/Desktop/Google Drive/Archival Photos/` is a historical local folder name kept so DEVONthink hard links continue working — it is **not** synced to Google Drive. Source images must be streamed to Colab in rolling batches rather than mounted from Drive.)*

---

## 1. Locked Owner Decisions (2026-12-04 & 2026-12-05)

1. **Full re-OCR from original images (no ABBYY text):** Replace legacy ABBYY FineReader text layers with modern VLM OCR from the paired original JPEGs (falling back to images extracted/rendered from the PDF for the ~9.6% unmatched PDFs, handling multi-page PDFs across all pages).
2. **Preserve existing Finder tags in `.archivesuite.json` — no subject tagging:**
   - Transfer all existing macOS Finder tags and Red/Purple colour labels into each file's adjacent `.archivesuite.json` companion (`SPEC/catalogue.md`, `SPEC/adoption.md`). Do **not** write macOS Finder tags onto the derived PDFs (`W49.storage-finder-drop-mirror`).
   - **Do not retag** files that already have subject tags, and **do not generate new subject tags** for untagged files.
3. **Dates — fill undated files, upgrade matching partial dates, preserve checked dates:**
   - **Undated files** receive the metadata reader's `documentDate` (`origin: "model"`, unchecked, with supporting quote/evidence).
   - **Matching partial dates & decades** (e.g., `1968` → `1968-03-14`, `1968-03` → `1968-03-14`, `1960s` → `1964-07-02`): adopt the more precise date as current (`origin: "model"`, unchecked) and preserve the original imported tag in `evidence`/history.
   - **Conflicting parent** (e.g., `1968` vs. model `1969-03-14`): keep the owner's imported date as current and log the model's candidate in `evidence` + a conflict report.
   - **`Checked Date` partial dates:** leave checked partial dates untouched.
4. **Metadata reading (free models only, `$0` paid API):** Extract structured item fields (`documentKind`, `title`, `byline`, `publication`, `publicationDate`), correspondence entities (`senders`, `recipients`, `sendingPlaces`, `recipientPlaces`), enclosure/`Sent With` cues, and Box/Folder container labels (`.archivesuite/containers.json`). **Paid API fallback is explicitly excluded (`$0` real-money cap).**
> **Owner, 2026-12-10 — supersedes the A100 and Gemini routes below for Phase 1:** only models that run on Colab L4 or T4 cards (no A100, no Qwen3.6-27B), and no Gemini usage for metadata (use the open-weight L4 route). Phase 1 is for the owner's testing; adequate is enough.
>
> **Owner, 2026-12-16 — Phase 2 (`W49.colab-corpus-convert-full`) APPROVED for Stages 1–3 (released to Agent Manager; `PREP_ONLY` for Sherlock + hard owner pause gate BEFORE Stage 4 PDF assembly):** See **§9 (Locked Phase 2 Design, §8 & Cold Storage Decisions, 2026-12-16)** below. Agent Manager runs Stage 1 Mac prep unattended (manifest verify, dedup, `Vision + PP-LCNet` rotation, Sherlock DTN tarball + submit kit) and holds with `(needs: owner)` when Sherlock tarballs are ready for the owner's Duo upload/submit. After Stages 1–3 finish, **STOP before Stage 4 (building PDFs)** so the owner can finish Processor output & Reader display changes and confirm before any PDFs are written.
5. **Item-type routing on Colab (`PageKindClassifier` on Mac → best free model per kind):**
   - Run Archive Processor's Mac-side `PageKindClassifier` (`Apple Vision` signals + feature print + logistic regression, 0 compute units) and orientation check in Stage 1 so Colab receives upright images bucketed by page kind:
     - **Typewritten / Printed / routine Mixed:** `Qwen3.5-9B` on Colab **L4** (~1.6 units/hr; or `Chandra-2` / `olmOCR-2 7B` if Stage 0 shows better speed/accuracy).
     - **Handwritten / hard or low-confidence Mixed:** `Qwen3.6-27B-FP8` on Colab **A100** (~7.5 units/hr; `92.80` handwritten NES).
     - **Full broadsheet newspapers (if any detected):** `GLM-OCR` + DocLayout-YOLO on Colab **L4** (`0.969` NewsBench).
     - **Free OCR budget safety valve:** Only if Stage 0 projects exceeding the phase's compute-unit cap, keep **Mac Apple Vision (0 units)** for clean, high-confidence typewritten pages above `ReadQualityFlag`'s cut and route only printed, low-confidence typed, handwritten, and mixed pages to Colab.
   - **Metadata routing:** Primary = **`google.colab.ai` Gemini 3.8 Flash** on Colab CPU (included in Google AI Ultra, `$0` API, ~0.1 units/hr); free automatic fallback (if proxy throttles or blocks headless `colab exec`) = open-weight **`Qwen3.5-9B` text-only on Colab L4** (`$0` API, using images only for Box/Folder labels and undated/ambiguous pages).
6. **Hard compute-unit caps & `$0` API spend:**
   - **Phase 1 (`W49.colab-corpus-convert`, `Unread` AND `P10`):** Hard cap **≤ 50 Colab compute units**, `$0` paid API. Measured count (2026-12-05 via `mdfind`): **11,795 PDFs** (+ ~100–300 enclosing `Box`/`Folder` label photos, ~12,000 pages total; ~11.7% of corpus) → estimated **~21 – 32 compute units** with `google.colab.ai` metadata, or **~23 – 35 units** with L4 `Qwen3.5-9B` fallback metadata.
   - **Phase 2 (`W49.colab-corpus-convert-full`, full ~102k):** Target & hard cap **≤ 200 Colab compute units**, `$0` paid API.
   - Every rolling batch checks `colab usage` before launching and stops automatically if cumulative spend would breach the cap.
7. **Keep the 1-to-1 file & folder structure, Reader Smart Folders, and upgraded Page-1 searchable text layer:**
   - Preserve exact relative paths and folder hierarchy from `~/Desktop/Google Drive/Archival Photos/` (no automatic merging of PDFs), and preserve/carry over the owner's existing Archive Reader sidebar folder structure and Smart Folders (already filtered on `P10` + `Unread` + narrower criteria) so every Smart Folder populates immediately when opening the 2 TB root.
   - Stage 4 writes 2-page PDF/A-2b through Archive Processor's unified `ArchiveCore`/`VisionOCRKit` assembly path: upright image on Page 1 with the shipped glyphless `Tz` invisible text layer where placement qualifies, full selectable OCR text on Page 2, printed footnote/endnote links, `W52.historical-dates-v2` date representation, XMP `identity`, `.archivesuite.json`, `Preservation/`, and `.archivesuite/containers.json`. Typed pages use the existing Vision line alignment. The [typed placement trial](../ArchiveProcessor/segbench-results/place-print-vision-hybrid.md) retained that alignment.
8. **External-HD staging & lossless carry-forward (Phase 1 → Phase 2):**
   - Phase 1 builds a working test archive on the **2 TB external HD** while keeping `Archival Photos/` and `Archival Photos JPEGS/` strictly read-only, and **skips Stage 5** (no OneDrive move or internal-HD swap).
   - Phase 1 saves **`test-corpus-baseline.json`** (recording each converted file's source SHA-256, `document UUID`, `file UUID`, Reader root GUID, initial `.archivesuite.json` digest, and initial `.archivesuite/containers.json`).
   - Phase 2 runs a **carry-forward reconciliation pass** against the Phase 1 working archive before/during assembly:
     - Preserves the **exact Reader root GUID** and every test file's **`document UUID` / `file UUID` / XMP `identity`** so 100% of Archive Notes `archivereader://` links created during testing stay valid.
     - Diffs each Phase 1 file against `test-corpus-baseline.json`: **all owner edits made in Archive Reader** (`Read`/`Unread`, `P10`, subjects, dates, `Checked *`, item fields, entities, `Q1`–`Q3`, `OCR Poor`, `Sent With`, rotations, `.archivesuite/containers.json`, manual OCR fixes) **always win** over both legacy Finder tags and fresh model output.
     - Unchanged Phase 1 files are reused directly (saving compute units) or optionally re-OCRed while keeping UUIDs and metadata intact.

---

## 2. Five-Stage Pipeline Architecture

### Stage 0 — Scratch Pilot (auto-continues in Phase 1 if all mechanical gates pass)
- Copy **100–500 representative files** (for Phase 1; 500–1,000 for Phase 2) spanning typed/printed/handwritten, partial-date/undated, Box/Folder labels, and unmatched PDFs to a scratch folder.
- Run Stages 1–4 end to end on Colab (`colab_cli_run.py` + `colab stop` in `finally:`).
- Verify: exact pages per compute unit, projected total **≤ cap** (50 units Phase 1 / 200 units Phase 2), `$0` API spend, zero generated subject tags, date-precision & `Checked Date` rules, and `CatalogueReader` verification.
- **Phase 1 auto-continue:** Because Phase 1 is an exploratory copy on the 2 TB HD (originals untouched), Stage 0 **auto-continues** into the full `Unread` AND `P10` run if all automated checks and the ≤ 50-unit projection pass (pauses and reports only if a gate fails).

### Stage 1 — Read-Only Mac Inventory, Filtering, Classification & Orientation (Mac → 2 TB HD, 0 units)
- Walk `Archival Photos/` and `Archival Photos JPEGS/` **read-only**, reading macOS Finder tags (`com.apple.metadata:_kMDItemUserTags`) and colour labels (`com.apple.FinderInfo`).
- **Phase 1 filter:** Select every PDF tagged **`Unread` AND `P10`**, plus every `Box`/`Folder` label photo (by tag or Red/Purple colour) in any folder containing at least one selected file so `.archivesuite/containers.json` works accurately in Archive Reader.
- Pair each selected PDF with its original JPEG (`corpus_pairs.py`; unmatched PDFs marked for native-DPI image extraction across all pages).
- Run Archive Processor's Mac-side **`PageKindClassifier`** (typed / printed / handwritten / mixed / broadsheet / form) and **orientation check** so Colab receives upright, pre-bucketed images.
- Write `corpus-manifest.json` + exact page-kind counts + compute-unit projection to the 2 TB HD state folder.

### Stage 2 — Rolling-Batch Item-Type-Routed Re-OCR on Colab GPUs (resumable)
- Mac orchestrator (`colab_cli_run.py`) streams upright images in rolling batches (2,500–5,000 pages, downscaled to 2,048 px JPEG q=0.85, peak Mac temp ≤ 2 GB) by page-kind bucket:
  - Typed/printed/routine → `Qwen3.5-9B` on Colab L4.
  - Handwritten/hard mixed → `Qwen3.6-27B-FP8` on Colab A100.
  - Full broadsheets (if any) → `GLM-OCR` + DocLayout-YOLO on Colab L4.
- Writes per-page **resume-safe JSONL** transcripts keyed strictly by input image SHA-256 (`InstitutionalComputeImport.swift`).
- Enforces `colab usage` budget check before every batch and `colab stop` in `finally:`.

### Stage 3 — Free Metadata Reading on Colab (no subject tagging, resumable)
- Runs Archive Suite's unified metadata prompt (`W49.proc-metadata-unified-apply` family) over Stage 2 OCR text + folder-neighbour context with **subject generation disabled**:
  - Primary: `google.colab.ai` Gemini 3.8 Flash on Colab CPU (`$0` Ultra proxy).
  - Automatic free fallback: open-weight `Qwen3.5-9B` text-only on Colab L4 (`$0` API, images only for Box/Folder labels and undated/ambiguous pages).
- Merges Stage 1 imported Finder tags with Stage 3 metadata per the locked date/conflict/`Checked Date` rules.

### Stage 4 — Native Archive Assembly onto the 2 TB External HD (Mac, 0 units)
- Parallelized, `caffeinate`-guarded, journaled Mac pass using Archive Suite's audited Swift/`ArchiveCore`/`VisionOCRKit` writers (`PDFGenerator`, `CataloguePairFiler`, `SPEC/catalogue.md`):
  - 2-page PDF/A-2b at exact original relative paths (upright image on Page 1, glyphless `Tz` invisible text where placement qualifies, and full selectable OCR text plus provenance header on Page 2), with printed note links, XMP `identity`, and zero Finder tags.
  - Adjacent `.archivesuite.json`, `Preservation/<document UUID>/<file UUID>/`, and `.archivesuite/containers.json`.
- **Phase 1 closeout:** Write `test-corpus-baseline.json` (source SHA-256, `document UUID`, `file UUID`, Reader root GUID, initial `.archivesuite.json` digest, initial `.archivesuite/containers.json`) and run full automated `CatalogueReader` verification.

### Stage 5 — Verify, Archive Old Corpus to OneDrive, and Swap *(Phase 2 only; skipped in Phase 1)*
- After Phase 2 (`W49.colab-corpus-convert-full`) completes with carry-forward reconciliation and passes automated `CatalogueReader` verification + owner spot-check:
  - Owner moves original `Archival Photos/` and `Archival Photos JPEGS/` to **OneDrive**.
  - Copy verified derived archive from 2 TB HD onto Mac internal HD (keeping 2 TB copy as offline backup).
  - Unblock `W49.corpus-legacy-retire` and `W49.notes-devonthink-import`.

---

## 3. Compute-Unit Estimates (Item-Type Routed, Free Models Only)

The Phase 1 figures in this table predate the Finder inventory. Use the [current item checkpoint](items/W49.colab-corpus-convert.md) for the inventoried counts and the current budget projection.

Based on `ArchiveProcessor/scripts/segbench/institutional-compute/FARMSHARE_MEASUREMENTS.md` and `ArchiveOCRBench/data/panel-data.json` (Colab burn rates: ~1.6 units/hr L4, ~7.5 units/hr A100 80 GB, ~0.1 units/hr CPU; real corpus mix: 60.1% typed, 24.4% printed, 8.4% mixed, 7.2% handwritten):

| Phase / Stage | Route | Est. Compute Units | Paid API Spend |
|---|---|---:|---:|
| **Phase 1 (`Unread` AND `P10`, 11,795 PDFs + labels ≈ 12k pages)** | Mac `PageKindClassifier` → L4 `Qwen3.5-9B` (~9–11 u) + A100 `Qwen3.6-27B` (~10–15 u) + free metadata (~1–5 u) + Stage 0 (~1–3 u) | **~21 – 35 units** *(≤ 50 cap)* | **$0** |
| **Phase 2 (Full ~102k) — OCR Typed/Printed (~88–92k)** | `Qwen3.5-9B` on Colab L4 (~1.6 u/hr) | **~55 – 80 units** | **$0** |
| **Phase 2 (Full ~102k) — OCR Hand/Hard Mixed (~10–12k)** | `Qwen3.6-27B-FP8` on Colab A100 (~7.5 u/hr) | **~75 – 95 units** | **$0** |
| **Phase 2 (Full ~102k) — Broadsheets (if any)** | `GLM-OCR` + DocLayout-YOLO on Colab L4 | **~0 – 2 units** | **$0** |
| **Phase 2 (Full ~102k) — Metadata** | `google.colab.ai` Gemini 3.8 Flash (CPU) *(or L4 `Qwen3.5-9B`)* | **~5 – 15 units** *(or ~25–40 L4)* | **$0** |
| **Phase 2 Total** | Full routed pipeline *(Mac Apple Vision safety valve available)* | **~135 – 192 units (≤ 200 cap)** | **$0** |

---

## 4. Safety Guardrails (Non-Negotiable)

- **Original corpus is strictly read-only:** `~/Desktop/Google Drive/Archival Photos/` and `Archival Photos JPEGS/` are never modified, renamed, or deleted by any script.
- **Zero paid API spend:** Paid Gemini Batch API / OpenRouter / Stanford gateway OCR/metadata calls are forbidden for this conversion (`$0` real-money cap).
- **Hard unit-budget circuit breaker:** Every Colab batch checks `colab usage` before starting and stops if cumulative spend would exceed the phase cap (50 units for Phase 1; 200 units for Phase 2). Every run enforces `colab stop` in `finally:`.
- **External HD readiness:** Stage 1/Stage 4 verify the 2 TB external HD is mounted, APFS/HFS+-formatted, and has ≥ 2× selected-subset headroom before writing.

## 5. Phase 1 first-pass checkpoint (2026-12-06)

**Finder scope measured locally.** The direct Finder-attribute scan found **11,421 PDFs with both
`Unread` and `P10`** in 74 containing folders, plus **2,370 label PDFs** in those folders. This
replaces the earlier Spotlight-based estimate for planning this run. The 91,152 PDFs enumerated
were regular files in visible archive directories. The private manifest records the original
relative path, byte count, SHA-256, Finder tags and label, logical page count and JPEG pairing
for each selected PDF.

| Stage 1 measure | Count |
|---|---:|
| Scoped PDFs | 13,791 |
| Source pages | 17,228 |
| Multi-page PDFs | 81 |
| Document PDFs | 11,419 |
| Box labels | 607 |
| Folder labels | 1,764 |
| Ambiguous Box/Folder marker | 1 |
| Matched one-page JPEG originals | 13,525 |
| Single-page PDFs using PDF image rendering | 185 |
| Multi-page PDFs using PDF image rendering | 81 |
| Scoped PDF bytes | 3,462,458,824 |
| Matched JPEG bytes, counted per association | 26,534,307,598 |

The manifest and per-page classification checkpoint are in private local state. Archive Test
was mounted as APFS with about 1.63 TB free. The doubled input-size requirement was about 60 GB.

**Local page routing, in progress at checkpoint.** The first 288 classified pages included
148 typewritten, 63 printed, 53 handwritten, 11 clippings and 13 forms. Five pages had a clear
orientation correction and 192 had insufficient evidence for an automatic turn. Extrapolating
235 routine and 53 hard pages to the scoped page total, the provisional rates project **61.2 CU
and 25.6 hours** with CPU metadata, or **82.1 CU and 27.9 hours** with L4 metadata. These are
sample projections using nominal rates. They exclude cold starts and transfer overhead. The
full page-kind distribution, any broadsheets outside this sample, and measured Colab throughput
may change the projection. Both provisional projections exceed the **50 CU** cap. The paid API budget is **$0**.

**Scratch pilot passed.** Eight synthetic source PDFs and one matched JPEG exercised Finder
selection, both label types, unmatched PDF rendering, and a multi-page PDF. Four dual-tagged
documents and two labels produced six 1-to-1 PDF/catalogue pairs with 14 physical output pages.
All six passed veraPDF PDF/A-2b validation and a read through `CatalogueReader`. All seven image
pages used the shipped `ArchiveOCR` font with invisible `3 Tr` and fitted `Tz` text. All seven
text pages contained the new Vision OCR. The legacy text decoy stayed out of OCR results.
The six Preservation payloads matched their source hashes, the source PDFs and JPEG retained
their bytes and Finder attributes, the derived PDFs had no Finder tags or label, and the
catalogues preserved the tested subject and date rules. The resumed run filed four of six
pairs after a two-pair checkpoint. Repeating the finished run wrote zero pairs and left the
output hashes unchanged. Both container runs and the carry-forward baseline read back.
Offline Vision supplied OCR and synthetic metadata responses exercised the date merger. The
pilot used zero Colab compute units and zero paid API calls.

**Colab readiness.** The signed-in account reported 575.09 CU available and zero active
assignments. The 35 focused Python tests passed, including interrupted checkpoint recovery, runtime cleanup,
and metadata fallback. The existing pairing and Colab CLI tests also passed. The real GPU routes, CPU metadata proxy, GPU
fallback, and remote runtime watchdog await a bounded representative live pilot. Full Phase 1
requires the completed page-kind inventory and a live pilot receipt projecting at most 50 CU.
No Colab job started during this checkpoint. Enclosure cues stay in the companion as evidence
for review. The ambiguous container
marker, largest multi-page files and Reader Smart Folder carry-over have yet to be verified
on the derived external archive.

The Phase 1 entry points are `inventory.py`, `convert.py` and `pilot.py` under
`ArchiveProcessor/scripts/segbench/corpus_conversion/`. They use Pillow and PyMuPDF, the
worktree's Debug Processor, qpdf and veraPDF. Run local classification or a synthetic pilot
under the project's shared heavy-work lock. The read-only `convert.py estimate` command can
report checkpoint progress while classification runs. `convert.py cloud-pilot` takes the
offline pilot summary, a private temporary destination and a representative file count.
The separate `convert.py full` entry point checks the same inventory, live pilot receipt and
external volume before making any Colab calls.

## 6. Phase 1 continuation (2026-12-08)

The 2 TB Archive Test drive now holds the working Stage 1 inventory and resumable
classification database. The read-only Finder rescan confirmed the inventoried scope.
See the [item checkpoint](items/W49.colab-corpus-convert.md) for the latest page counts,
budget projection, and Stage 0 size review.

## 7. Approach review (2026-12-10)

The Fable approach review (`W49.colab-corpus-convert-approach-review`) ranks eight speed-ups and cheaper designs for Phase 1 under the owner's L4/T4-only, no-Gemini, adequate-is-enough bar, with the units each saves and what each needs measured. It is in the [item checkpoint](items/W49.colab-corpus-convert.md) §"Approach review for optimizations". The convert item tries them within the 50-unit cap before any further cap question.

## 8. Corpus moved to Archive Test and OneDrive; coverage findings for Phase 2 (owner, 2026-12-16)

**Where the originals are now.** On 2026-12-16 the owner copied the whole pre-app corpus to the Archive Test drive
at `/Volumes/Archive Test/CP /Corpus backup Dec 16/` (`Archival Photos/`, `Archival Photos JPEGS/`,
`0 General Info.dmg`). A session checked the copy against the internal originals file by file: equal counts
(95,902 and 101,062 files), equal bytes (57.88 GB and 162.98 GB), equal SHA-256 and equal Finder tags and colour
labels. The internal folders were then moved into OneDrive at `Archive Suite backup/Corpus-2026-12-16/` for a
cloud backup, and the old paths under `~/Desktop/Google Drive/` are now symbolic links to the Archive Test copy,
so scripts, `corpus_pairs.py`, `corpus_survey.py` and DEVONthink keep their paths while the drive is mounted.
A manifest of every file (relative path, bytes, SHA-256, colour label, Finder tags) sits beside both copies as
`corpus-manifest-2026-12-16.tsv`, because OneDrive may not keep Finder tags.

**Owner calls, 2026-12-16.**
- Phase 2 reads its originals from the Archive Test copy. Nothing is consolidated or trimmed ahead of time.
- **Nothing is left behind, whatever its file format or location, unless the owner has reviewed it.** The
  converter's current scope (every `.pdf` under `Archival Photos/`, plus the matched JPEG for each) does not meet
  this rule; the groups below are outside it.
- The decisions about each group below wait until Phase 2 starts. The Phase 2 session puts each group to the
  owner, with its counts and examples, before Stage 1, and converts or carries over nothing on a guess.

**Effect on Stage 5 and the guardrails.** The OneDrive backup of the originals is done, and the originals no longer
occupy the internal disk, so Stage 5's "owner moves the originals to OneDrive" step is already complete. The
read-only rule in §4 now covers the Archive Test copy (`CP /Corpus backup Dec 16/`). The inventory resolves the
symbolic links, so the Phase 2 output and state must sit outside that folder (the overlap check in
`inventory.private_destination` refuses otherwise). When Phase 2 starts, rerun the file-by-file check against
the manifest, since a Phase 2 run would otherwise not notice a damaged file in its only local copy.

**Why the converter starts from the PDFs.** The owner's impression (2026-12-16) was that this is only because
the PDFs carry the tags, and that copying the tags onto the JPEGs would be easy. The tags are one reason. The
others: each output file is filed at its PDF's relative path (the two trees are organised and named differently,
e.g. `Churchill Archives/Young, Michael` in the JPEG tree is `Cambridge/Young, Michael` in the PDF tree);
6,629 PDFs have no JPEG original and 81 are multi-page; the Phase 1 carry-forward baseline keys each item on its
source PDF's SHA-256; and the PDF tree is the record of what is in the corpus. Where a JPEG matches, the converter
already reads the image from it. Copying tags onto the 78,692 matched JPEGs is possible but would not change the
output; it matters only if Phase 2 is redesigned to work from the JPEG tree. The originals with no PDF (below)
are almost all untagged, so there are no tags to copy for them. This is open for the owner at Phase 2.

**Coverage findings, measured 2026-12-16** (`corpus_pairs.py pair`, then an exact-content comparison by size and
SHA-1 within the JPEG tree; name matching can miss a few photos converted under another name).

| Group | Where | Files | Size | Tagged | Current converter |
|---|---|---:|---:|---:|---|
| PDFs | `Archival Photos` | 91,152 | 53.2 GB | 90,810 | converted |
| JPEG originals matched to a PDF | JPEGS | 78,692 | 128.0 GB | — | image source |
| Loose JPEGs among the PDFs | `Archival Photos` | 4,368 | 3.1 GB | 809 | **left out** |
| Audio (MP3, M4A) | `Archival Photos` (USC Jerry Brown recordings, Oral Histories) | 30 | 1.4 GB | 1 | **left out** |
| Documents, JSON, zips, scripts, JP2, PNG | `Archival Photos` | ~140 | 0.3 GB | ~55 | **left out** |
| Exact copies of matched originals (mostly `original1.` prefix) | JPEGS | 6,439 | 9.1 GB | 20 | not needed if confirmed |
| Unique originals in folders partly made into PDFs | JPEGS | ~3,830 | 5.9 GB | 277 | **left out** |
| Unique originals in collections with no PDF folder | JPEGS | ~7,200 | 10.4 GB | 0 | **left out** |
| Further exact copies among the unmatched originals | JPEGS | ~4,600 | ~6 GB | 0 | duplicates of the two rows above |
| HEIC (852 are University of Illinois / UIUC duplicates) | JPEGS | 854 (2 unique) | 2.3 GB | 0 | **left out** |
| TIF (Stanford Observer) | JPEGS | 23 | 0.15 GB | 0 | **left out** |
| PDFs in the JPEG tree | JPEGS | 1,116 (762 identical to corpus PDFs) | 3.4 GB | 601 | ~350 **left out** |
| Other (audio, RTF, DOCX, aliases, scripts) | JPEGS | ~40 | 0.1 GB | 2 | **left out** |

Loose JPEGs among the PDFs, largest folders: Complete Journals/Microelectronics News 2,994; Cambridge/Young, Sasha
489; SC0295 Public Affairs 170; Bancroft/Seabury 168; Cambridge/Young, Michael 105.
Originals in partly converted folders, largest: Churchill Archives/Young, Michael 1,906 (434 PDFs);
Harvard/Herrnstein 862 (78 PDFs); Babbage/Geiser 440 (309 PDFs); Stanford Admissions 273; Ransom
Center/Commentary 160; Hoover/Milton Friedman 91.
Collections with no PDF folder, largest: Harvard/Rawls papers — backup drive 1,764; HBS/Dean Papers 1,162;
Cal State Archives/First Sequence 856 (stored twice); Hoover/Deaver and Hannaford 645; Cambridge Archive/Michael
Young Archive 603; Stanford Tech 405 (Intel Pubs M2254 the largest); Harvard Law/Surrey 401; Churchill/Young,
Sasha 340; Cal State Library/Stanton 250; Cal State Archives Second Sequence 231; Stanford Admissions 197
(Black Affairs, Jordan); Idaho/Frank Church papers 175; Getty/Harold Rosenberg 54.
PDFs in the JPEG tree not in the corpus: Hoover/Ed Zschau papers 252; Stanford Admissions ~90; HBS cases and
Dennison ~18.

**Odd names, found 2026-12-16 while backing up to OneDrive.**
- **38 folders whose names end in `.pdf`** (20 in Stanford University Archives, most under `0 — This material,
  Re-OCRed/`, e.g. `UA part 1.pdf`, `Kennedy, part 1.pdf`; 6 in Computer History Museum; 4 Huntington; 3 NYPL;
  2 Babbage; 1 each Cambridge (`Young papers.pdf`, 607 files), Othmer, San Jose State). They hold about 8,250
  files, almost all one-page PDFs, and look like multi-page PDFs that were split into pages. The converter's walk
  enters them and converts what is inside, so nothing is lost, but each output keeps a folder named like a PDF
  (`…/UA part 1.pdf/00001 ….pdf`). Some names carry working notes (`UA, part 2 — fucked up.pdf`,
  `UA, part 4, needs to be rearranged.pdf`), so page order in those folders may be wrong.
- **Two files with no name but a space:** `…/Re-OCRed/UA part 1.pdf/ .pdf` and
  `Archival Photos JPEGS/…/1 Admissions/SC0099 — Lyman Provost/ .jpg`.
- **Names OneDrive cannot store:** two Wescon Convention Records PDFs that begin with a space, the folder
  `Rutgers/Susman papers/R-MC 118, Box 6, Folder 2.` (ends with a period; it also holds a JPG and a non-OCRed
  original beside its PDF), `JPEGS/…/0 Tech/Grove unprocessed ` (ends with a space) and
  `JPEGS/…/0 Tech/Fairchild : Intel Related` (a colon, shown in Finder as `/`). They were renamed with an
  underscore in the OneDrive copy only; `RENAMED-FOR-ONEDRIVE.txt` there lists each original name. The Archive
  Test copy keeps the original names, which the output also inherits unless the owner decides otherwise.

**Decisions for the owner at Phase 2 start — SETTLED 2026-12-16 (see §9 below):**
1. Loose JPEGs, audio and documents among the PDFs: **settled (§9.5)** — convert loose JPEGs (+ JP2/PNG) inline; copy audio + misc docs inline; transcribe the 30 audio files (Whisper) and run transcripts through standard metadata.
2. Unique originals in partly converted folders: **settled (§9.6)** — convert all ~3,830 into `New Conversions To Review/<matching subfolder>/`.
3. Collections that were never made into PDFs: **settled (§9.7)** — convert all ~7,200 into `New Conversions To Review/<collection path>/`.
4. Exact duplicates: **settled (§9.8)** — skip all exact SHA-256 duplicates, auto-merging any extra Finder tags from the 20 tagged `original1.` copies onto the primary item.
5. HEIC, TIF and the ~354 PDFs found only in the JPEG tree: **settled (§9.9)** — convert under `New Conversions To Review/`; transcribe any audio and copy remaining misc docs there too.
6. Whether to copy PDF tags onto the matched JPEGs: **settled (§9.10)** — leave matched JPEGs untouched (keep the Dec 16 backup strictly read-only).
7. Odd names: **settled (§9.11)** — strip `.pdf` from the 38 folder names (keep pages separate), rename the 2 space-named files (`untitled-1.pdf`), sanitize the 5 OneDrive-unsafe names, and emit a `path-renames.json` map (`original_relative_path → derived_relative_path` + `document_uuid`) so `W49.notes-devonthink-import` resolves every DEVONthink link cleanly.

---

## 9. Locked Phase 2 Design, §8 & Cold Storage Decisions (owner, 2026-12-16; APPROVED for Stages 1–3; PAUSE before Stage 4 PDF assembly)

All Phase 2 setup decisions (main corpus, §8 loose files, 734-run long-document review, and local Cold Storage) are **100% locked and signed off by the owner on 2026-12-16** for Agent Manager to run Stage 1 Mac prep (holding for the owner's Duo Sherlock upload/submit per `sherlock-access.md`) through Stage 3. **Stage 4 (building PDFs) remains gated behind an explicit owner confirmation** so the owner can first apply planned changes to Processor's standard output process and Reader's standard display process:

1. **Tiered difficulty sorting & cluster choice:** Read the full corpus with open-weight models first, then escalate disagreement/flagged pages to frontier readers. **Try Sherlock first** (one DTN tarball upload of downscaled 2,048 px JPEGs to `$SCRATCH` + one Slurm array submission using `institutional-compute/cluster_ocr.py`, owner-started Duo login per `sherlock-access.md`), with Google Colab (20x plan, ~2,529 CU / 2,000 CU expiring 2027-01-15) as fallback if Sherlock hits a snag.
2. **Open-weight model pair & persistent frontier priority queue:** Run **`Qwen3.6-35B-A3B` (primary)** + **`Qwen3.5-9B` (disagreement checker)** on Sherlock (~56 GPU-hours total for 100k pages; ~13.5% escalation at `0.85` similarity, measured at 95.32 NES on owner 96). Persist a durable **difficulty-ranked frontier priority queue** (`frontier-queue.jsonl` / SQLite table: hard failures/loops first, then lowest similarity ascending, ties broken by handwritten > mixed > printed > typed) so spare frontier capacity can keep walking up the queue over time — potentially until the entire corpus is frontier-read.
3. **Frontier reader route & budget (`$0` subscriptions only — zero paid routes):** Assemble the full corpus immediately after Sherlock + metadata finish; treat the frontier priority queue as a **non-urgent standing spare-capacity backstop** over weeks/months that upgrades pages in-place (preserving UUIDs and user edits). **Kind-matched routing per subscription** (send each subscription the highest-priority pages of page kinds where it is **within 1.0 point of the top provider**, until that kind is exhausted):
   - **`Gemini Helium`** (`gemini-helium-low`, Gemini subscription — updated 2026-12-18 after paired pilot: ties Hydrogen overall on owner 96 at `97.47%` vs `97.49%`, **beats Hydrogen on handwriting `95.39%` vs `94.82%`**, `+0.57` pts, *p*=`0.036`; typed `98.84%`, printed `97.95%`; Hydrogen remains valid fallback): **all page kinds**.
   - **`GPT-6.2 Sol`** (ChatGPT/Codex subscription): **`handwritten`** (`94.50%` on 16/16 vs. Hydrogen `94.82%`, −0.32 pts, from `segbench-results/gpt-ocr-astra-terra.md`) and optionally `typewritten` (`98.56%` answered on 49/49, `96.59%` strict on 49/50); not `printed` (`93.26%`).
   - **`Claude Sonnet 5.5`** (Claude subscription): **`typewritten`** (`98.69%` vs. Hydrogen `98.92%`, −0.23 pts); not `printed` (`94.27%`) or `handwritten` (`92.62%`).
4. **Metadata scope & frontier route:** Extract **all 4 metadata buckets** on every item — (1) missing & partial dates, (2) Box & Folder container labels, (3) item fields (`documentKind`, `title`, `byline`, `publication`, `publicationDate`), and (4) correspondence entities & enclosures (`senders`, `recipients`, `sendingPlaces`, `recipientPlaces`, `sentWith`) — still **zero subject tagging** and never overwriting `Checked *` fields or conflicting dates. Run via the **strongest available free frontier route**: probe Colab CPU `google.colab.ai` for **Helium** first, then **Hydrogen**, then **Gemini 3.8 Flash**, with `$0` subscriptions (`gemini-helium-low`; 50-doc 2026-12-18 pilot tied Hydrogen 100% on dates and `documentKind`) as backstop. Prioritize **Buckets 1 & 2 first** (labels + missing/partial dates), followed by Buckets 3 & 4.
5. **Phase 1 carry-forward (`13,791` `Unread`+`P10` files):** Include all 13,791 Phase 1 files in the Sherlock OCR + full metadata pass (upgrading them from L4 9B / Apple Vision and filling missing metadata on the 10,349 dated files, and placing them into the frontier priority queue) while preserving **100% of Reader root GUID, `document UUID` / `file UUID` / XMP `identity`, and every user edit** from `test-corpus-baseline.json` (user edits always win).
6. **§8.1 Loose JPEGs, audio & misc docs in `Archival Photos/`:** Convert all **4,368 loose JPEGs** (+ any `JP2`/`PNG`) into standard 2-page PDF/A-2b catalogue items inline at their exact relative paths (carrying over all 809 Finder tags). Copy the **30 audio files** (`MP3`/`M4A`, 1.4 GB) and **~140 misc documents** unchanged inline beside them (preserving Finder tags in sidecar metadata). **Transcribe all 30 audio files with Whisper (`faster-whisper` `whisper-large-v3` on Google Colab — owner, 2026-12-17: avoid local Mac heavy lock; use abundant Colab CUs)**, save transcripts beside the audio, and run those transcripts through the standard metadata pipeline.
7. **§8.2 Unique originals in partly converted folders (`JPEGS/`):** Convert all **~3,830 unique originals** (carrying over all 277 Finder tags) into catalogue items under **`New Conversions To Review/<matching subfolder>/`** at the root of the new corpus.
8. **§8.3 Collections with no PDF folder (`JPEGS/`):** Convert all **~7,200 unique originals** into catalogue items under **`New Conversions To Review/<collection path>/`** at the root of the new corpus.
9. **§8.4 Exact byte-for-byte duplicates (`JPEGS/`):** Skip all ~12,650 exact SHA-256 duplicates (`6,439` `original1.` copies, `~4,600` duplicate unmatched originals, `852` duplicate UIUC HEICs, `762` identical PDFs). Auto-merge any extra Finder tags from the 20 tagged `original1.` copies onto their primary items and record every skipped path in the Stage 1 manifest.
10. **§8.5 HEIC (2 unique), TIF (23), ~354 unique PDFs, and ~40 misc files in `JPEGS/`:** Convert the 2 unique HEICs, 23 TIFs, and ~354 unique PDFs into catalogue items under **`New Conversions To Review/`** (carrying over all Finder tags); transcribe any audio in the ~40 misc files and copy remaining documents under `New Conversions To Review/` (logging Finder aliases).
11. **§8.6 Copying tags to matched JPEGs:** **Do not modify** the 78,692 matched JPEGs; keep the Dec 16 Archive Test backup strictly read-only.
12. **§8.7 Odd names & DEVONthink compatibility:** Strip trailing `.pdf` from the **38 `.pdf`-named folders** (keep pages separate; emit a review list flagging working-note folder names), rename the **2 space-named files** (`untitled-1.pdf`), and sanitize the **5 OneDrive-unsafe names** (trim leading/trailing spaces, drop trailing periods, replace `:` with `-`) in the derived archive. Emit **`path-renames.json`** (`original_relative_path → derived_relative_path` + `document_uuid`) in the Phase 2 manifest so **`W49.notes-devonthink-import`** resolves every `Photo Database.dtBase2` link cleanly despite the cleaned paths.
13. **Local Cold Storage (`/Volumes/Archive Test/CP /To Process : Cold Storage Backup`, 28,297 files, 82.68 GB — copied locally from OneDrive on 2026-12-16):**
    - **Excluded / deferred from Phase 2:** `Electronic News` (131,410 files, excluded permanently), and the videos (`01 Unprocessed (rename)/Apple Videos/` 50 `.mp4`s + `Profitable ventures, ca. 1965.mp4`, deferred for later Whisper subtitling).
    - **Included in Phase 2 (all 5 folders on Archive Test, excluding the videos above):** `01 Unprocessed (rename)` (16,665 files, 60.10 GB), `05 Final Tagging` (10,104 files, 5.59 GB), `03 Unconverted (ocr, save jpgs to backup drive)` (1,395 files, 1.52 GB), `03.5 JPEGs To backup to external drive/RG 165 — War Department` (114 files, 0.31 GB — pair with any matching `RG 165` PDFs, convert unmatched), and `0 Jerry Brown Recordings WAV` (19 files, 15.17 GB) — SHA-256 deduplicated against the Dec 16 corpus, landing under `New Conversions To Review/Cold Storage/`.
    - **Audio transcription rules (verified 2026-12-16):**
      - **Jerry Brown recordings (`17` `.wav` masters ↔ `17` `.mp3`s + `M0827_12A.mp3`, 1-to-1 match by relative path & filename; plus `0 Gone Through/Transcript 656a Side 1.docx`):** Because the 1982 tape audio is very poor quality, transcribe the **17 uncompressed `.wav` masters + `M0827_12A.mp3` with BOTH Whisper (`whisper-large-v3`) AND native Gemini audio** (10–15 min chunks via `google.colab.ai` / spare Gemini subscription capacity for speaker-labeled, context-aware recovery), saving both transcripts + standard metadata beside `USC/0 Jerry Brown recordings MP3s/` with explicit WAV-master provenance.
      - **`15` `Stewart Brand recordings`** (in `01 Unprocessed`) + **`12` `Oral Histories/`**: transcribe now with **Whisper (`whisper-large-v3`)** + standard metadata.
14. **Logical segmentation & AI subject tagging split (LOCKED 2026-12-16):**
    - **Main tagged corpus (~91k PDFs):** **Zero AI subject tagging** (existing Finder tags carry over verbatim); **physical PDFs stay 1-to-1**. Read dating, title, author/byline, senders, recipients, and document kind **once per logical segment** and write the shared document metadata onto every page's `.archivesuite.json` in that segment (preserving `Checked *` and conflicting dates). Runs of **1–20 pages** trust consecutive Finder-tag runs (broken at Box/Folder labels) directly. For runs **> 20 pages** (`734 / 734` reviewed 2026-12-16, saved in `.maintenance/w49-long-runs-review.json` and `/Volumes/Archive Test/W49.colab-corpus-convert-full/w49-long-runs-review-FINAL-2026-12-16.json`): **`530` Single long docs (`21,613` pp)** stay one logical segment each; **`204` Multiple docs (`11,882` pp)** are split inside the run using the **frontier free route** (`google.colab.ai` probing for Helium first, then Hydrogen, then Gemini 3.8 Flash, `$0` subscriptions backstop; keep `agy` 7-image segmentation concurrency at `<= 2` workers).
    - **Untagged new material (`To Process : Cold Storage Backup` 28,297 files + ~11k §8 `JPEGS/` + 522 unique `Re-OCRed` leftovers → `New Conversions To Review/`):** Run **full frontier free-route segmentation** (`google.colab.ai` Helium/Hydrogen/Flash + `$0` subscriptions backstop — proposing real multi-page documents, reviewable before Stage 4), **full 4-bucket frontier metadata**, AND **frontier free-route AI subject tagging** against the existing corpus tag vocabulary (`origin: "model"`, unchecked).
15. **`0 — This material, Re-OCRed/` deduplication via `pairs.tsv`:** Use `~/Library/Caches/ArchiveSuiteRehearsal/corpus-pairs/pairs.tsv` (and copy it into the Phase 2 state folder on Archive Test) to drop the **`5,556` `0 — This material, Re-OCRed/` PDFs** that share an exact original JPEG with a richly-tagged sibling PDF (keeping the richly-tagged canonical copy and logging redirects in `path-renames.json` for DEVONthink). Convert only the **`522` genuinely unique pages** (including `400` in `UA, part 6` `IMG 02504–02903` and `68` in `Sterling, presidency`) into `New Conversions To Review/Stanford University Archives/0 — This material, Re-OCRed/...` (with `.pdf` stripped from folder names).
16. **Stage 1 rotation upgrade (before OCR and assembly):** Run **Apple Vision + `PP-LCNet_x1_0_doc_ori`** agreement (per `segbench-results/rotation-routes.md`), routing the ~2–9% uncertain/disagreeing turns to `$0` frontier subscription `llmSingle`, so every sideways/upside-down scan is turned upright before Sherlock OCR and assembled upright.
17. **Hard owner pause gate BEFORE Stage 4 (PDF assembly) + fast batched local assembly:**
    - **STOP after Stages 1–3 complete** (all rotation, Sherlock OCR, Whisper transcripts, frontier segmentation, 4-bucket metadata, and AI subject tagging saved in durable JSONL/SQLite journals on Archive Test) and **wait for explicit owner confirmation before building any PDFs**, so the owner can first complete planned changes to Processor's standard output process and Reader's standard display process.
    - When Stage 4 runs, replace Phase 1's per-file Debug `ArchiveProcessor` + per-file `verapdf` JVM spawns (~12 files/min) with a **Release `ArchiveProcessor` persistent batch worker** (4–6 parallel workers at `nice -n 10`, off the heavy lock) and **batched `verapdf` PDF/A-2b validation** (500–1,000 PDFs per JVM invocation), targeting ~100–200 files/min (~10–18 hours overnight for the full corpus with identical native PDF/A-2b output).
18. **Minimize Mac heavy-lock use — prefer Google Colab (owner, 2026-12-17):**
    - We have abundant Colab compute units (`2,000 CU` expiring 2027-01-15), and uploading tens of GB to Colab/Drive is fast and takes no Mac heavy lock. Minimize Mac heavy-lock usage wherever possible:
    - **Stage 3 Whisper (`57` recordings, `48.8 h`):** Run `whisper-large-v3` (`faster-whisper`, float16) on **Google Colab** (L4/A100 via `colab_cli_run.py`, staging audio or 16 kHz mono FLACs to Drive/Colab) — **do not run local `mlx-whisper` under the Mac heavy lock**.
    - **Stage 1 Sherlock kit packing (`phase2_kit.py`):** Run **off the heavy lock** (`nice -n 10`, modest worker count) since it is disk I/O + JPEG encoding.
    - **Stage 1 rotation (`Vision + PP-LCNet`):** Stays on the Mac as the sole Stage 1–3 heavy-lock pass (checked 2026-12-17 on `rotation-routes.json`: `PP-LCNet` alone on Colab needs `25.4%` escalations at `score >= 0.905` to match `Vision + PP-LCNet`'s `2/119` held-out page error rate vs. `9.5%` escalated, so Apple Vision remains justified).
