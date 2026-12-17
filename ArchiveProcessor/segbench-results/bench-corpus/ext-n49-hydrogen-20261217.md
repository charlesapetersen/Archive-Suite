# Gemini 4 Hydrogen Low on the 1931 Tunis Arabic lecture print

December 17, 2026 PT · N49 · Tunis, Tunisia, 1931

Gemini 4 Hydrogen Low returned parseable Arabic-script text on all **22/22** frozen N49 pages, scoring **99.43% strict NES** (95% CI 99.28%–99.57%, median 99.51%) and **98.01% word F1** (95% CI 97.51%–98.48%), with **0.57% CER**. This is the first measured reader on N49. The Antigravity subscription run used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme. Across all 22 pages, Hydrogen returned Arabic script (`target_script_pages: 22/22`) with 27,573 non-whitespace characters against 27,654 in the frozen references (−0.29% length). Strict NES ranged from **98.69%** (`leaf007`, 96.91% word F1, 1.31% CER) and **98.71%** (`leaf026`, 95.65% word F1, 1.29% CER) up to **100.00%** (`leaf028`, 100.00% word F1, 0.00% CER) and **99.94%** (`leaf015`, 99.68% word F1, 0.06% CER); every page exceeded 98.6% strict NES. Stripping Arabic vowel marks (*harakat*) and *tatweel* as a diagnostic raises mean NES by only **+0.16 pp** (**99.43% → 99.59%**) and word F1 by **+0.83 pp** (**98.01% → 98.84%**), contrasting with the heavily vocalized 1962 Benghazi poetry print (`N44`, where stripping *harakat* raised NES by +7.92 pp) and confirming near-exact transcription of clean early-20th-century North African Arabic letterpress prose and quoted classical verse.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 22/22 | 99.43% (99.28%–99.57%) | 98.01% (97.51%–98.48%) | 0.57% |

[Aggregate data](ext-n49-hydrogen-20261217.json).

## Measurement card

- **Truth and selection.** All 22 frozen N49 body pages (leaves 7–28, printed pp. 3–24) of Shaykh Aḥmad Bayram’s *Ḥayāt al-lugha al-ʿArabiyya* (*al-Maṭbaʿa al-Tūnisiyya*, Tunis, 1931; Wikimedia Commons facsimile marked Public Domain; pinned Arabic Wikisource quality-4 validated revisions created and validated in December 2026, CC BY-SA 4.0). All 22 cached JPEG/TXT pairs matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 1a6e9af57d9ac9cf404f9ab4ae25bebcffc10ed7c805cb2b46840c28dd73dd94`). [Source and admission audit](README.md#n49--arabic-linguistic-lecture-printed-in-tunis-1931).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged JPEG for each of the 22 pages, using a self-contained 1931 Tunis Arabic lecture monograph prompt matching the `KIND: printed` / `TABLE: no` / `TEXT:` contract and the N49 manifest convention (`prompt_sha256: a7769e5f05970040d9908faa6252593ec867a1f2e1ef392673a04a044faae725`) with the shared parser (`ocr_truth.parse_draft`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, Arabic vowel marks and tatweel retained). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. The Arabic Wikisource transcription was created and validated in December 2026 (after current model cutoffs).
- **Collection and spend.** 22 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 16.4s (sum of request times 361.0s; 21-page batch elapsed 140.2s after the 20.2s pilot), 33,572 output tokens. Weekly quota remaining moved from 89.54% to 89.51% (−0.04 pp) and five-hour remaining moved from 93.73% to 93.58% (−0.14 pp) across 10 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N49/`.
