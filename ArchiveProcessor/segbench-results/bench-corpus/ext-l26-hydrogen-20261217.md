# Gemini 4 Hydrogen Low on the 1893 Dakota printed book

December 17, 2026 PT · L26 · Santee Agency, Nebraska, 1893

Gemini 4 Hydrogen Low returned parseable text on all **21/21** frozen L26 pages, scoring **99.17% strict NES** (95% CI 98.60%–99.61%, median 99.65%) and **98.78% word F1** (95% CI 98.17%–99.25%), with **0.83% CER**. This is the first measured reader on L26. The Antigravity subscription run used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme. Four of the 21 pages (`p009`, `p010`, `p015`, `p017`) scored **100.00% strict NES** and **100.00% word F1** (`0.00% CER`), and the lowest page (`p025`) still reached **94.71% strict NES** and **98.54% word F1**. Stripping Unicode combining marks raises mean strict NES by only **0.05 pp** (99.17% → 99.22%), showing that Hydrogen preserved historical Riggs-orthography diacritics (`ś`, `ġ`, `ḣ`, `c̣`) accurately across the draw; the remaining 0.83% CER comes mainly from minor heading/line placement differences on the Aesop fable leaves (`p023`–`p030`, where `p028` scored 100.00% word F1 alongside 98.22% strict NES).

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 21/21 | 99.17% (98.60%–99.61%) | 98.78% (98.17%–99.25%) | 0.83% |

No local/open-weight reader has finished scoring L26 yet (`b7-paddle-20261217` is queued on Colab T4 High-RAM to supply a local PaddleOCR-VL 1.6 comparator). [Aggregate data](ext-l26-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 2** (`external-human-unreviewed`): all 21 L26 multilingual Wikisource revisions are single-proofreader Proofread (level 3), not Validated (level 4).
- **Truth and selection.** All 21 frozen L26 pages (leaves 7–19 and 23–30) from *Abraham Lincoln toni kin, qa Aesop tawoyake kin* (*Life of Abraham Lincoln and Aesop’s Fables*, translated by Rev. James Garvie, Jennie W. Cox, and Eunice Kitto, printed at the Santee Normal Training School, Santee Agency, Nebraska, 1893). References are pinned multilingual Wikisource `Page:` revisions (`quality=3`, Proofread, April 2026). All 21 cached PNG/TXT pairs matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: d9b4243efa77420eb12f732c08aa8698cc538e81109a3b1858119faa46f60d86`). [Source and admission audit](README.md#l26--dakota-printed-book-santee-agency-nebraska-1893).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged PNG for each of the 21 pages, using a self-contained printed-Dakota prompt matching the `n7_sol.py` `KIND: printed` / `TABLE: no` / `TEXT:` contract and the L26 manifest convention (`prompt_sha256: b8c0efff7f1670aa7821befe3cdb60d6e9c1b9cf0a8a28a1c19610a5287ed56e`) with the shared parser (`ocr_truth.parse_draft`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, historical letter forms and Riggs diacritics retained). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. Model training exposure to this public 1893 edition is unknown (the pinned CHURRO-DS audit found 0 image-byte and 0 exact 64-char passage matches).
- **Collection and spend.** 21 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 14.0s (sum of request times 299.6s; 20-page batch elapsed 129.4s after the 13.7s pilot), 25,252 output tokens. Weekly quota remaining moved from 92.0% to 91.9% and five-hour remaining from 81.1% to 81.0% across 10 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-L26/`.
