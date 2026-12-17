# Gemini 4 Hydrogen Low on the 1962 Benghazi Arabic poetry print

December 17, 2026 PT · N44 · Benghazi, Libya, 1962

Gemini 4 Hydrogen Low returned parseable Arabic-script text on all **40/40** frozen N44 pages, scoring **85.61% strict NES** (95% CI 82.91%–88.15%, median 88.10%) and **69.94% word F1** (95% CI 64.58%–75.01%), with **17.41% CER**. This is the first cloud reader scored on N44. The Antigravity subscription run used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme. Across the 40 pages, strict NES ranged from **63.77%** (`leaf036`, 22.68% word F1, 53.19% CER) and **68.21%** (`leaf052`, 32.43% word F1, 44.58% CER) up to **96.44%** (`leaf012`, 87.91% word F1, 3.62% CER) and **96.39%** (`leaf083`, 95.15% word F1, 3.70% CER). Stripping Arabic vowel marks (*harakat*) and *tatweel* as a diagnostic raises mean NES by **+7.92 pp** (**85.61% → 93.53%**) and word F1 by **+19.57 pp** (**69.94% → 89.52%**), showing that base-letter recovery is strong across the two-hemistich poetry layout and that most strict misses stem from vocalization (*harakat*) and *tatweel* elongation differences against the Wikisource proofread references.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | 85.61% (82.91%–88.15%) | 69.94% (64.58%–75.01%) | 17.41% |
| Qari-OCR-v0.3-VL-2B (Colab T4, float16, 7/40 capped) | 40/40 | 35.90% (30.03%–41.63%) | 37.30% (31.31%–43.15%) | — |

Against the committed Colab T4 [Qari-OCR-v0.3-VL-2B](ext-b6-spec-qari-20261217.json) aggregate on the same 40 pages (35.90% strict NES, 43.04% non-capped), Gemini 4 Hydrogen Low leads by **+49.70 pp strict NES** and **+32.64 pp word F1** with zero generation caps. [Aggregate data](ext-n44-hydrogen-20261217.json).

## Measurement card

- **Truth and selection.** All 40 frozen N44 pages from Aḥmad Rafīq al-Mahdawī, *Dīwān shāʿir al-waṭan al-kabīr, al-fatra al-thālitha* (Benghazi, Libya, 1962; Wikimedia Commons facsimile marked Public Domain; pinned Arabic Wikisource validated revisions, CC BY-SA 4.0). All 40 cached JPEG/TXT pairs matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: df1b4f46c43a78814bb90cb7fcf998553761ee8aed4df2b819a408193ab3ef12`). [Source and admission audit](README.md#n44--arabic-poetry-printed-in-benghazi-1962).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged JPEG for each of the 40 pages, using a self-contained 1962 Benghazi Arabic poetry prompt matching the `KIND: printed` / `TABLE: no` / `TEXT:` contract and the N44 manifest convention (`prompt_sha256: 16c2751779fcc3a6de831bccc84db4af2c01a88b191dcef501441694b9968b20`) with the shared parser (`ocr_truth.parse_draft`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, Arabic vowel marks and tatweel retained). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. Model training exposure to this public Arabic Wikisource edition is unknown.
- **Collection and spend.** 40 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 14.1s (sum of request times 570.1s; 39-page batch elapsed 233.4s after the 18.7s pilot), 45,708 output tokens. Weekly quota remaining moved from 91.0% to 90.9% (−0.18 pp) and five-hour remaining moved from 97.1% to 96.6% (−0.58 pp) across 16 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N44/`.
