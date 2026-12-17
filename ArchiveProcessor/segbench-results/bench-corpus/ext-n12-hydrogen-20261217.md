# Gemini 4 Hydrogen Low on a 1924 Vietnamese Quốc ngữ administrative survey

December 17, 2026 PT · N12 · Southeast Asia (Hanoi, Vietnam, 1924)

Gemini 4 Hydrogen Low returned clean Unicode Vietnamese Quốc ngữ text on all **40/40** frozen N12 pages (*Xứ Bắc-kỳ ngày nay*, Hanoi, 1924), scoring **99.17% strict NES** (95% CI 99.02%–99.31%, median **99.30%**, range **97.86%–99.90%**) and **96.56% word F1** (95% CI 95.87%–97.23%), with **0.84% CER**. It trailed GPT-6.2 Sol by **−0.37 pp** strict NES (`p < 0.0001`) and **−2.31 pp** word F1 (`p < 0.0001`) — almost entirely due to subtle tone-diacritic confusions on small 1924 lead type (e.g., *hỏi* vs *huyền*) — while beating PaddleOCR-VL-1.6 (Colab T4) by **+21.31 pp** strict NES and **+16.62 pp** word F1, using $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| GPT-6.2 Sol (Codex subscription) | 40/40 | **99.54%** (99.45%–99.62%) | **98.86%** (98.66%–99.05%) | — |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | **99.17%** (99.02%–99.31%) | **96.56%** (95.87%–97.23%) | 0.84% |
| PaddleOCR-VL-1.6 (Colab T4) | 40/40 | 77.86% (71.72%–83.70%) | 79.94% (77.98%–81.73%) | — |

## Consistency & error diagnostics

- **Consistency across the stratum:** **30/40** pages exceed 99.0% strict NES, **7/40** exceed 99.5%, and **40/40** exceed 97.8% (lowest page is `tonkin-p070` at **97.86%** NES / 90.19% word F1; highest is `tonkin-p054` at **99.90%** NES / 99.50% word F1).
- **Length and hyphenation fidelity:** Total non-whitespace output length matches the frozen reference to within one character (`51,043` output chars vs `51,042` reference chars, +0.002%, `0` `[illegible]` markers), and historical compound hyphens are preserved (`1,484` vs `1,485`).
- **Diacritic-driven word F1 gap:** Stripping Vietnamese diacritics raises Hydrogen's NES from **99.17% → 99.50%** (+0.34 pp) and word F1 from **96.56% → 98.12%** (+1.57 pp); stripping whitespace raises NES to **99.47%**. Roughly **88%** of word-level disagreements across the 40 pages are diacritic-only swaps on small lead type (most commonly *hỏi* vs *huyền*, such as `để`/`đề`, `cổ`/`cồ`, `thể`/`thề`), whereas column order and base-letter accuracy are near-perfect.

## Comparison vs GPT-6.2 Sol (different prompts)

> **Different prompts.** Hydrogen used a self-contained Vietnamese prompt (`prompt_sha256: 857d117d…`) while GPT-6.2 Sol used `n7_sol.py`'s `N12_PROMPT`; the paired difference below compares different prompts rather than a prompt-matched test.

Paired page-for-page against the committed GPT-6.2 Sol (Codex subscription) per-page scores in [`ext-n12-gpt-6.2-sol.json`](ext-n12-gpt-6.2-sol.json) across all 40 pages (`n = 40`, bootstrap seed 52, 10,000 samples):

- **Strict NES:** Hydrogen minus GPT-6.2 Sol = **−0.37 pp** (95% CI −0.48 to −0.27, `p < 0.0001`; Hydrogen higher on 4/40 pages, lower on 35/40, tied on 1/40).
- **Word F1:** Hydrogen minus GPT-6.2 Sol = **−2.31 pp** (95% CI −2.93 to −1.70, `p < 0.0001`; Hydrogen higher on 3/40 pages, lower on 35/40, tied on 2/40).

GPT-6.2 Sol remains `best_cloud` on N12 (99.54% vs 99.17% strict NES), with both frontier cloud readers above 99% NES and far ahead of PaddleOCR-VL-1.6 (77.86% NES). [Aggregate data](ext-n12-hydrogen-20261217.json).

## Measurement card

- **Truth and selection.** All 40 frozen N12 pages from Henri Cucherousset's *Xứ Bắc-kỳ ngày nay* (translated by Trần Văn Quang, Éditions de l'Éveil économique, Hanoi, 1924; public-domain facsimile, CC BY-SA 4.0 Wikisource reference). All 40 staged scan and reference files matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 54c35752f74409af6a0538360bf5e843c01981d463adea7090255c15d4efebaf`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 40 pages, using a self-contained Vietnamese Quốc ngữ column-order prompt matching the N12 manifest convention verbatim (`prompt_sha256: 857d117d75b5f61a710cbceb4acc19e7eb6212c071cd066e52e8cebf301d35e3`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, historical spelling and diacritics retained). The 95% intervals use 10,000 bootstrap samples with seed 52; paired p-values use 10,000 sign-flip permutations with seed 52. Repeat-run variability remains unmeasured. Model training exposure to public Wikisource texts is unknown.
- **Collection and spend.** 40 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 15.9s (sum of request times 651.3s; 39-page batch elapsed 267.1s after the 16.4s pilot), 60,067 output tokens. Weekly quota remaining moved from 88.31% to 88.02% (−0.29 pp) and five-hour remaining moved from 85.58% to 86.07% (+0.49 pp, rolling window) across 16 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N12/`.
