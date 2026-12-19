# Gemini 4 Hydrogen Low on 1837–1839 Ge’ez Manuscript handwriting (N14)

20261219 · N14 · Ge’ez (`Ethi`) · 1837–1839 · Manuscript handwriting (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N14 pages using `n7_sol.N14_PROMPT` (`2455c8b9…`), scoring **73.79% strict NES** (95% CI 73.12%–74.46%, median **73.48%**, range 69.23%–77.78%), **0.03% strict word F1** (95% CI 0.00%–0.10%), **76.67% chrF**, and **26.21% CER**. [Aggregate data](ext-n14-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | N14 prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **73.79%** (73.12%–74.46%) | **0.03%** (0.00%–0.10%) | 76.67% | 26.21% |

## Measurement card

- **Truth and selection:** All 40 frozen N14 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 2a33634d9a761e7179f8678fe575a14060994875ea365cf1254f0b0f92390666`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `n7_sol.N14_PROMPT` (`prompt_sha256: 2455c8b90f0d6c23c99bee0d5317e2c89bc6adedd02a3bbf46d592ccea1a32cf`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 17.39s/page, 67,084 output tokens; quota checks: 2, delta: weekly -0.6%, 5h -0.9%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
