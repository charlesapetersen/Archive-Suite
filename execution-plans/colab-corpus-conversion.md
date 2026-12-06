# Full Corpus Conversion on Google Colab (`W49.colab-corpus-convert`)

**Status:** PLANNED — gated behind owner gate **`W49.colab-corpus-convert-owner-ok`** in `.maintenance/AUTONOMOUS_PLAN.md`, which waits behind `W40.h3` (1.0 RC), `W52.proc-glyphless-font-build`, `W52.place-print-vision-hybrid`, `W49.proc-unified-signals-verify`, `W52.historical-dates-v2`, `W49.proc-note-link-switch-verify`, `W49.proc-note-link-residuals`, and `W49.note-link-final-check` (owner, 2026-12-05; `W46.layout-photo-newspapers` dropped 2026-12-05 so the gate does not wait on `W46.newspaper-photo-truth`).

**Scope:** Re-OCR and read structured metadata for the owner's full pre-app archive (`~/Desktop/Google Drive/Archival Photos/`, ~102,478 PDFs across 375 folders, plus sibling `Archival Photos JPEGS/`, ~98,030 JPEGs) using **Google Colab** for the heavy GPU/AI work and the owner's **2 TB external HD** to hold the derived Archive Suite catalogue until verified and swapped onto the Mac's internal drive.

*(Note: `"Google Drive"` in `~/Desktop/Google Drive/Archival Photos/` is a historical local folder name kept so DEVONthink hard links continue working — it is **not** synced to Google Drive. Source images must be streamed to Colab in rolling batches rather than mounted from Drive.)*

---

## 1. Locked Owner Decisions (2026-12-04)

1. **Full re-OCR from original images (no ABBYY text):** Replace legacy ABBYY FineReader text layers with modern VLM OCR from the paired original JPEGs (falling back to images extracted/rendered from the PDF for the ~9.6% unmatched PDFs).
2. **Preserve existing Finder tags in the new `.archivesuite.json` format — no subject tagging:**
   - Transfer all existing macOS Finder tags and Red/Purple colour labels into each file's adjacent `.archivesuite.json` companion (`SPEC/catalogue.md`, `SPEC/adoption.md`). Do **not** write macOS Finder tags onto the derived PDFs (`W49.storage-finder-drop-mirror`).
   - **Do not retag** files that already have subject tags.
   - **Do not generate new subject tags** for files that are currently untagged.
3. **Dates — fill undated files and upgrade partial dates:**
   - **Undated files** (no existing date tag) **should be dated** by the metadata reader (stored as unchecked model metadata with supporting quote/evidence).
   - **Partially dated files** (carrying only a year, year+month, or decade) **should be more precisely dated** when the metadata reader finds a more precise date (subject to the conflict-preservation rule in Decision D3 below).
4. **Run metadata reading:** Extract structured item fields (`documentKind`, `title`, `byline`, `publication`, `publicationDate`), correspondence entities (`senders`, `recipients`, `sendingPlaces`, `recipientPlaces`), enclosure/`Sent With` cues, and Box/Folder container labels (`.archivesuite/containers.json`).
5. **Keep the 1-to-1 file structure:** Preserve exact relative paths and filenames (no automatic merging of PDFs into multi-page files). This protects future DEVONthink link migration (`execution-plans/devonthink-import.md`) and avoids silent auto-merge errors across ~102k files. Metadata reading still uses neighbouring pages in each folder for context.
6. **External-HD staging & swap workflow:** Build the complete derived archive onto the owner's **2 TB external HD** while keeping the original `Archival Photos/` and `Archival Photos JPEGS/` folders strictly read-only. Once the derived archive is verified in Archive Reader, the owner moves the original corpus to **OneDrive** and copies the verified new corpus from the 2 TB external HD onto the Mac's internal HD (keeping the 2 TB copy as an offline backup).

---

## 2. Five-Stage Pipeline Architecture

### Stage 0 — Scratch Pilot (mandatory before touching the real corpus)
- Copy **500–1,000 representative files** (spanning tagged/untagged, partial-date/undated, handwritten/typed/printed/clippings, Box/Folder labels, and unmatched PDFs) to a scratch folder.
- Run the full Stages 1–5 pipeline end to end on Colab (timing both A100 and H100 if needed: ~3–10 compute units total, <30 minutes).
- Measure **exact pages per Colab compute unit**, verify zero subject-tag generation, verify date-precision upgrades and conflict handling, and inspect the output in Archive Reader before authorizing the 102k run.

### Stage 1 — Read-Only Mac Inventory & JPEG Pairing (Mac → 2 TB HD)
- **Why on Mac:** macOS Finder tags (`com.apple.metadata:_kMDItemUserTags`) and colour labels (`com.apple.FinderInfo`) exist only on the Mac filesystem.
- Walk `Archival Photos/` and `Archival Photos JPEGS/` **read-only** (minutes, ~tens of MB output on the 2 TB HD).
- Record for every PDF: canonical relative path, page count, byte size, SHA-256 fingerprint, verbatim Finder tags, Finder colour label, and paired original JPEG path/SHA-256 using the full pairing tiers in `ArchiveProcessor/scripts/segbench/corpus_pairs.py` (~90.4% matched; ~9.6% unmatched marked for PDF-image fallback).
- Write `corpus-manifest.json` and a pairing/tag summary report to the state folder on the 2 TB HD.

### Stage 2 — Rolling-Batch Re-OCR on Colab GPUs (Colab, resumable)
- A Mac orchestrator built on `ArchiveProcessor/scripts/segbench/colab/colab_cli_run.py` processes the manifest in **rolling batches of 2,500–5,000 pages**:
  1. Downscales each batch's source images to **2,048 px JPEG (quality 0.85)** (~1–2 GB per batch; peak temporary Mac disk ≤ 2 GB).
  2. Streams the batch to a Colab GPU runtime (`colab upload`), runs orientation check + `vLLM` OCR (and optional `GLM-OCR` + layout detection for broadsheets), and writes per-page **resume-safe JSONL** transcripts keyed strictly by **input image SHA-256** (matching `InstitutionalComputeImport.swift`).
  3. Downloads the compact JSONL results back to the 2 TB HD (all ~102k transcripts total <1 GB), tears down or advances the batch, and wipes temporary Colab NVMe staging before the next batch.
  4. Always executes `colab stop` in `finally:` so idle GPUs never burn compute units.

### Stage 3 — Metadata Reading on Colab (no subject tagging, resumable)
- Runs Archive Suite's unified metadata extraction prompt (`W49.proc-metadata-unified-apply` family) over the new OCR text + downscaled images + folder-neighbour context, with **subject generation disabled**:
  - Extracts `documentKind`, `title`, `byline`, `publication`, `publicationDate`, `senders`, `recipients`, `sendingPlaces`, `recipientPlaces`, `sentWith`, and candidate `documentDate` (with supporting quote and evidence).
  - Reads Box/Folder label photos (from `Box`/`Folder` tags or Red/Purple legacy colours) to propose `.archivesuite/containers.json` runs.
- Merges Stage 1's imported Finder tags with Stage 3's extracted metadata into per-file companion payloads on the 2 TB HD:
  - Existing subjects, `Read`/`Unread`, `Q1`–`Q3`, `Box`/`Folder`, colour, `OCR Poor`, and `Checked *` tags carry over with `origin: "imported"`.
  - No model-generated subjects are ever written.
  - Undated files receive the model's `documentDate` (`origin: "model"`, unchecked).
  - Partially dated files receive precision upgrades per Decision D3.

### Stage 4 — Native Archive Assembly onto the 2 TB External HD (Mac)
- Rather than downloading ~102k newly built PDFs from Colab over the internet, a parallelized Mac assembly pass reads the source images + Stage 2 transcripts + Stage 3 merged metadata and writes the derived archive directly onto the **2 TB external HD** using Archive Suite's audited Swift/ArchiveCore writers (`PDFGenerator`, `CataloguePairFiler`, `SPEC/catalogue.md`):
  - **2-page PDF/A-2b** at the exact original relative path (Page 1 = upright image; Page 2 = selectable OCR text with model/date provenance header; XMP `identity` stamped; zero Finder tags).
  - **Adjacent `.archivesuite.json`** companion beside every PDF.
  - **`Preservation/<document UUID>/<file UUID>/`** holding the byte-exact original JPEG (or original PDF for unmatched files) and `pages.json`.
  - **`.archivesuite/containers.json`** per folder from Box/Folder label reads.
- Journaled and resumable per file; never touches the internal Mac SSD or the original corpus.

### Stage 5 — Verify, Archive Old Corpus to OneDrive, and Swap
- Run automated `CatalogueReader` verification over the 2 TB derived archive: every pair readable, XMP identity and SHA-256 hashes verified, every imported Finder tag accounted for, zero model-generated subjects, and original source corpus confirmed completely untouched.
- Owner spot-checks the derived archive on the 2 TB HD in Archive Reader.
- Owner moves `~/Desktop/Google Drive/Archival Photos/` and `Archival Photos JPEGS/` to **OneDrive**, freeing the Mac's internal HD.
- Copy the verified derived archive from the 2 TB external HD onto the Mac's internal HD (retaining the 2 TB copy as an offline backup).
- Once in daily use, unblock `W49.corpus-legacy-retire`.

---

## 3. Approximate Compute-Unit Estimates (~102,000 Pages)

Based on L40S throughput measured in `ArchiveProcessor/scripts/segbench/institutional-compute/FARMSHARE_MEASUREMENTS.md` and typical Colab burn rates (~1.6 units/hr L4, ~7.5 units/hr A100 80 GB, ~18.5 units/hr H100 80 GB, ~0.1 units/hr CPU). Exact Colab rates will be measured in the Stage 0 pilot.

| Stage & Option | Accuracy / Notes | Est. Colab Compute Units | Est. Wall Time (1 GPU) |
|---|---|---:|---|
| **OCR — `Qwen3.6-35B-A3B-FP8`** *(speed option)* | 94.51 NES (96 owner pages) | **~220 – 335 units** | ~31–43 h (A100) · ~12–18 h (H100) |
| **OCR — `Qwen3.6-27B-FP8`** *(best open reader)* | 95.25 NES (96 owner pages) | **~825 – 1,200 units** | ~110–145 h (A100) · ~45–65 h (H100) |
| **OCR — Broadsheet newspapers (`GLM-OCR` + layout)** | 0.969 NewsBench (optional subset) | ~15–20 units / 10k pages | ~9 h / 10k pages (L4) |
| **Metadata — `Qwen3.6-35B-A3B-FP8` (Colab GPU)** | No rate limits | **~50 – 100 units** | ~7–14 h (A100) |
| **Metadata — `Qwen3.6-27B-FP8` (Colab GPU)** | Highest open-model quality | **~150 – 250 units** | ~20–33 h (A100) |
| **Metadata — Gemini 3.8 Flash (`google.colab.ai`, CPU)** | \$0 API; undocumented proxy rate limits | **~5 – 15 units** | Depends on proxy throttling |
| **Stage 1 (Mac inventory) & Stage 4 (Mac → 2 TB HD)** | Runs locally on Mac | **0 units** | ~minutes (Stage 1) + ~10–30 h (Stage 4) |

*Reference yardstick:* All prior FarmShare + Sherlock benchmark campaigns combined (~160–180 L40S GPU-h) equal roughly **~570–840 L40S-equivalent units** (or ~900–1,050 units if run on Colab's L4/A100 tiers).

---

## 4. Specific Decisions Needed Before Unlocking (`W49.colab-corpus-convert-owner-ok`)

When you are ready to unlock this gate, settle these seven choices (the Stage 0 pilot can run as soon as D1–D6 are confirmed, and D7 gates the real 102k run):

1. **D1 — OCR model choice & compute-unit budget:**
   - **Option A (faster/cheaper):** `Qwen3.6-35B-A3B-FP8` (~220–335 units).
   - **Option B (top open accuracy):** `Qwen3.6-27B-FP8` (~825–1,200 units).
   - **Option C:** Re-check `ArchiveOCRBench/` at unlock time in case a newer open model from `W46.eval-new-models` beats both.
   - *(Note: A100 vs. H100 choice will be settled empirically by the Stage 0 pilot's measured pages-per-unit.)*

2. **D2 — Metadata reading model:**
   - **Option A:** Open model on Colab GPU (`35B-A3B` ~50–100 units, or `27B` ~150–250 units) — predictable, no proxy throttling.
   - **Option B:** Hosted Gemini 3.8 Flash through Colab Ultra `google.colab.ai` (~5–15 CPU units, \$0 API) — test rate limits in the Stage 0 pilot first.
   - **Option C:** Paid Gemini Batch API (~\$45–\$90 real money, 0 Colab units) — requires explicit >\$7 spend approval.

3. **D3 — Exact date-precision upgrade & conflict rules:**
   - **Matching parent** (e.g., existing `1968` + model `1968-03-14`, or existing `1968-03` + model `1968-03-14`): adopt the more precise date as current (`origin: "model"`, unchecked) and preserve the original imported tag in `evidence`/history? *(Recommended: yes.)*
   - **Conflicting parent** (e.g., existing `1968` + model `1969-03-14`, or existing `1968-03` + model `1968-05-02`): keep the owner's existing imported date as current and log the model's candidate in `evidence` + a conflict report rather than overwriting? *(Recommended: yes.)*
   - **Decade tags** (e.g., existing `1960s` + model `1964-07-02`): upgrade when the model's year falls within that decade (and keep `1960s` if outside)? *(Recommended: yes.)*
   - **Checked dates (`Checked Date` tag):** if a partial date was explicitly marked `Checked Date`, still upgrade precision (dropping the check so the new precision is visibly unchecked) or leave checked partial dates untouched?

4. **D4 — Page-1 invisible searchable text layer (Stage 4 Mac assembly):**
   - **Option A (faster, ~10–15 hrs parallelized on Mac):** 2-page PDFs with upright photo on page 1 and full selectable OCR text on page 2 (no Apple Vision word-alignment pass on page 1).
   - **Option B (slower, ~20–30+ hrs parallelized on Mac):** Also run Apple Vision word-aligned invisible text layer on page 1 so text can be highlighted directly over the photo as well as on page 2.

5. **D5 — Unmatched ~9.6% PDFs (no matching JPEG in `Archival Photos JPEGS/`):**
   - Extract the embedded image (or render the PDF page at native DPI) as OCR input on Colab, and store the original PDF in `Preservation/` (never reading the old ABBYY text layer). *(Confirm, or flag unmatched PDFs for a separate review pass first.)*

6. **D6 — Broadsheet newspaper routing:**
   - Detect/route full-page broadsheet newspaper scans to `GLM-OCR` + DocLayout-YOLO on Colab L4, or run every page through the single chosen VLM?

7. **D7 — Unlock timing & 2 TB external HD path:**
   - Confirm when to start (e.g., after Archive Suite 1.0 ships and `W49.proc-metadata-unified-apply` / `W50.rc` settle) and the mount path of the 2 TB external HD when plugged in for Stage 0 / Stages 1–4.

---

## 5. Safety Guardrails (Non-Negotiable)

- **Original corpus is strictly read-only:** `~/Desktop/Google Drive/Archival Photos/` and `Archival Photos JPEGS/` are never modified, renamed, or deleted by any script; the owner moves them to OneDrive manually only after Stage 5 verification.
- **Scratch-first:** No script touches the real corpus until Stage 0 passes on scratch copies and the owner explicitly signs off on the pilot output.
- **Cost & runtime discipline:** Every Colab run enforces `colab stop` in `finally:`; any real-money API spend over \$7 requires separate owner approval (`~/Claude/CLAUDE.md` §Spending money).
