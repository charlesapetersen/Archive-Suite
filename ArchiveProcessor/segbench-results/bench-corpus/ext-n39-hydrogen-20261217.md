# Gemini 4 Hydrogen Low on a 1908 Tagalog printed civic history

December 17, 2026 PT · N39 · Southeast Asia (Manila, Philippines, 1908)

Gemini 4 Hydrogen Low returned clean Unicode Tagalog text on all **40/40** frozen N39 pages (Sofronio G. Calderón’s *Pagkatuklas sa ating lupain*, El Renacimiento, Manila, 1908), scoring **97.05% strict NES** (95% CI 96.84%–97.26%, median **97.14%**, range **95.11%–98.46%**) and **84.30% word F1** (95% CI 83.23%–85.39%), with **2.95% CER**. It trailed GPT-6.2 Sol by **−0.68 pp** strict NES (`p = 0.0001`) and **−3.29 pp** word F1 (`p = 0.0004`), while beating PaddleOCR-VL-1.6 (Colab T4) by **+4.53 pp** strict NES (97.05% vs 92.53%), using $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| GPT-6.2 Sol (Codex subscription) | 40/40 | **97.73%** (97.44%–98.03%) | 87.59% (85.92%–89.29%) | — |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | **97.05%** (96.84%–97.26%) | 84.30% (83.23%–85.39%) | 2.95% |
| PaddleOCR-VL-1.6 (Colab T4) | 40/40 | 92.53% (86.46%–97.24%) | **90.19%** (85.69%–93.62%) | — |

## Consistency & error diagnostics

- **Consistency across the stratum:** All **40/40** pages exceed 95.1% strict NES and **4/40** exceed 98.0% (lowest page is `calderon-p029` at **95.11%** NES / 85.42% word F1; highest is `calderon-p053` at **98.46%** NES / 90.72% word F1). Output length is `44,814` non-whitespace chars vs `43,800` reference chars (+2.3%, `0` `[illegible]` markers).
- **1908 `g̃` and diacritic convention drives the word F1 gap:** Stripping diacritics raises Hydrogen’s NES from **97.05% → 99.25%** (+2.20 pp) and word F1 from **84.30% → 97.34%** (+13.04 pp); stripping whitespace leaves NES at **96.70%**. Hydrogen faithfully transcribed the 1908 print’s tilde-marked `g̃` (`794` occurrences) and `ñg` (`62`) plus vowel stress marks (`1,434` combining marks total), whereas the Tagalog Wikisource proofread reference omits `g̃`/`ñg` (`0` occurrences) and retains only `304` combining marks. That convention difference accounts for **58.4%** of token-level disagreements and over **80%** of the word F1 gap, while base-letter reading is above 99.2% NES.

## Matched comparison vs GPT-6.2 Sol

Paired page-for-page against the committed GPT-6.2 Sol (Codex subscription) per-page scores in [`ext-n39-gpt-6.2-sol.json`](ext-n39-gpt-6.2-sol.json) across all 40 pages (`n = 40`, bootstrap seed 52, 10,000 samples):

- **Strict NES:** Hydrogen minus GPT-6.2 Sol = **−0.68 pp** (95% CI −1.00 to −0.38, `p = 0.0001`; Hydrogen higher on 8/40 pages, lower on 27/40, tied on 5/40).
- **Word F1:** Hydrogen minus GPT-6.2 Sol = **−3.29 pp** (95% CI −5.01 to −1.70, `p = 0.0004`; Hydrogen higher on 11/40 pages, lower on 23/40, tied on 6/40).

GPT-6.2 Sol remains `best_cloud` on N39 (97.73% vs 97.05% strict NES), with both frontier cloud readers above 97% strict NES and well ahead of PaddleOCR-VL-1.6 on sequence accuracy (92.53% NES), though PaddleOCR-VL-1.6’s omission of 1908 diacritics aligns closer to the Wikisource reference on strict word F1 (90.19%). [Aggregate data](ext-n39-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 2** (`external-human-unreviewed`): N39 mixes 35 Proofread (level 3) and 5 Validated (level 4) Tagalog Wikisource revisions.
- **Truth and selection.** All 40 frozen N39 pages from Sofronio G. Calderón’s *Pagkatuklas sa ating lupain* (El Renacimiento, Manila, 1908; American Philosophical Society Library public-domain facsimile, CC BY-SA 4.0 Tagalog Wikisource reference). All 40 staged scan and reference files matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 523a6a3ad11ea17497a3ac93a32d8fc2e4a2294b24068d1cdd3536d40f0d82f3`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 40 pages, using a self-contained Tagalog civic-history prompt matching the N39 manifest convention verbatim (`prompt_sha256: 1f185483803caaed2ca8897676eabfc23f429069cad7ef055402d74f57bd40e5`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, historical spelling and diacritics retained). The 95% intervals use 10,000 bootstrap samples with seed 52; paired p-values use 10,000 sign-flip permutations with seed 52. Repeat-run variability remains unmeasured. Model training exposure to public Wikisource texts is unknown.
- **Collection and spend.** 40 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 15.3s (sum of request times 633.4s; 39-page batch elapsed 263.2s after the 13.7s pilot), 57,973 output tokens. Weekly quota remaining moved from 87.12% to 87.02% (−0.09 pp) and five-hour remaining moved from 95.79% to 95.06% (−0.73 pp) across 16 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N39/`.
