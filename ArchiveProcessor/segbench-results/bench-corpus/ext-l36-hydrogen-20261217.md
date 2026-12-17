# Gemini 4 Hydrogen Low on the 1938 Turkish party yearbook

December 17, 2026 PT · L36 · Ankara, Turkey, 1938

Gemini 4 Hydrogen Low returned parseable Turkish text on all **24/24** frozen L36 pages, scoring **99.27% strict NES** (95% CI 99.08%–99.45%, median 99.31%) and **96.29% word F1** (95% CI 95.34%–97.20%), with **0.73% CER**. This is the first measured reader on L36. The Antigravity subscription run used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme. Every page in the 24-page draw exceeded 98% strict NES, ranging from **98.17%** (`leaf595`, 98.28% word F1, 1.83% CER) to **99.90%** (`leaf588`, 99.06% word F1, 0.10% CER) and **99.89%** (`leaf589`, 99.73% word F1, 0.11% CER). Stripping circumflex accents (`â`, `î`, `û`) as a diagnostic raises mean strict NES by **+0.30 pp** (99.27% → 99.57%, accounting for ~41% of the 0.73% CER) and raises mean word F1 by **+2.14 pp** (96.29% → 98.43%), showing that most of the gap between strict NES and strict word F1 comes from circumflex placement on 1930s Ottoman-Turkish vocabulary where a single accent difference marks the whole agglutinative word token as a miss.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 24/24 | 99.27% (99.08%–99.45%) | 96.29% (95.34%–97.20%) | 0.73% |

No local/open-weight reader has scored L36 yet. [Aggregate data](ext-l36-hydrogen-20261217.json).

## Measurement card

- **Truth and selection.** All 24 frozen L36 pages from *Cümhuriyet Halk Partisi On Beşinci Yıl Kitabı* (Ankara, October 1938; Commons facsimile marked PD-old, 300 ppi bilevel scans decoded losslessly to PNG; pinned Turkish Wikisource level-4 validated revisions, CC BY-SA 4.0). All 24 cached PNG/TXT pairs matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: ad5b0d1eb7a9ae9a9af244c9c05b8c5eac49d5df394bdfbf8c56d75c8b62ab9e`). [Source and admission audit](README.md#l36--turkish-party-yearbook-printed-for-the-republics-fifteenth-anniversary-1938).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged PNG for each of the 24 pages, using a self-contained 1938 Turkish printed-yearbook prompt matching the `KIND: printed` / `TABLE: no` / `TEXT:` contract and the L36 manifest convention (`prompt_sha256: ff3a6ad08b73103c2d3f354511ad74dce1cc11cc8a06fc5ebaa8f43ab8d56f15`) with the shared parser (`ocr_truth.parse_draft`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, circumflexes and 1930s spelling retained). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. Model training exposure to this public Turkish Wikisource edition is unknown (the pinned CHURRO-DS audit found 0 identifier, 0 passage, 0 exact-image, and 0 perceptual matches).
- **Collection and spend.** 24 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 18.5s (sum of request times 453.0s; 23-page batch elapsed 192.9s after the 17.4s pilot), 42,424 output tokens. Weekly quota remaining moved from 91.8% to 91.8% (−0.05 pp) and five-hour remaining moved from 80.3% to 100.0% (5h window reset during the final batch) across 11 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-L36/`.
