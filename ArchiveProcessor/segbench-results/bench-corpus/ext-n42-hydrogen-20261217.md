# Gemini 4 Hydrogen Low on 20th-century handwritten Cherokee syllabary manuscripts

December 17, 2026 PT · N42 · Tahlequah / Oklahoma, 1903–1964

Gemini 4 Hydrogen Low returned parseable Cherokee-script text on all **40/40** frozen N42 pages, scoring **41.18% strict NES** (95% CI 38.51%–43.79%, median 41.88%) and **10.38% word F1** (95% CI 7.68%–13.24%), with **74.78% CER**. This is the first measured reader on N42. The Antigravity subscription run used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme. Across all 40 pages, Hydrogen consistently recognized the script as Cherokee syllabary (`target_script_pages: 40/40`) and returned 17,132 non-whitespace characters against 14,490 in the frozen references (+18.2% length), but character- and word-level accuracy remained too low for unattended transcription or keyword search. Strict NES ranged from **23.47%** (`wj43_p01`, 0.42% word F1, 142.77% CER) and **24.55%** (`wj21_p01`, 0.31% word F1, 134.25% CER) up to **60.31%** (`ybl6_p01`, 13.68% word F1, 40.15% CER) and **56.33%** (`wj29_p01`, 17.49% word F1, 52.86% CER).

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | 41.18% (38.51%–43.79%) | 10.38% (7.68%–13.24%) | 74.78% |

## Breakdown by document kind

N42 comprises three secular handwritten subsets from the Jack and Anna Kilpatrick Collection (Yale Beinecke Library / DAILP):

| Subset | Pages | Strict NES | Word F1 | CER |
| --- | ---: | ---: | ---: | ---: |
| Handwritten Cherokee syllabary civic records (`gd`) | 9 | 44.99% | 20.33% | 63.35% |
| Handwritten Cherokee syllabary letters (`ybl`) | 13 | 40.88% | 7.10% | 67.57% |
| Handwritten Cherokee syllabary story notebooks (`wj`) | 18 | 39.50% | 7.78% | 85.70% |

Civic records scored highest on word F1 (20.33%) in part because they contain more recurring English/date/heading tokens alongside Cherokee syllabary, whereas personal letters (7.10% word F1) and Willie Jumper’s 1964 story notebooks (7.78% word F1, 85.70% CER with over-generation on dense pages) showed severe syllabary character confusion. Even a frontier cloud model that exceeds 85%–99% NES on historical print and ~80% NES on 17th-century Spanish manuscripts cannot yet produce reliable draft transcriptions of handwritten Cherokee syllabary; human paleographic reading remains essential. [Aggregate data](ext-n42-hydrogen-20261217.json).

## Measurement card

- **Truth and selection.** All 40 frozen N42 pages from the Jack and Anna Kilpatrick Collection of Cherokee Manuscripts (Beinecke Library, Yale University IIIF scans; double-proofed scholarly transcriptions from Northeastern University’s DAILP *Cherokees Writing the Keetoowah Way*; private non-redistributed scholarly evaluation only, `publish_image: false`). All 40 restored JPEG/TXT pairs matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 0da4b8fb5ffb1b797f97a772d84e644c9bc9d6a63073bb7d53142a406d54c667`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged JPEG for each of the 40 pages, using a self-contained handwritten Cherokee syllabary prompt matching the `KIND: handwritten` / `TABLE: no` / `TEXT:` contract and the N42 manifest convention (`prompt_sha256: 651a7cbaf45638acb636fded01a55316624f1bc94bd2efbacc0c8aa92446ec59`) with the shared parser (`ocr_truth.parse_draft`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. Model training exposure to DAILP’s public web edition is unknown, though low accuracy (41.18% NES, 10.38% word F1) shows no memorization advantage.
- **Collection and spend.** 40 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 22.1s (sum of request times 907.8s; 39-page batch elapsed 391.7s after the 23.6s pilot), 117,412 output tokens. Weekly quota remaining moved from 90.8% to 90.6% (−0.11 pp) and five-hour remaining from 96.0% to 95.5% (−0.46 pp) across 16 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N42/`.
