# Gemini 4 Hydrogen Low on 1916 Telugu Book print (N32)

20261217 · N32 · Telugu (`Telu`) · 1916 · Book print (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N32 pages using `n7_sol.N32_PROMPT` (`e6fd4c19…`), scoring **86.37% strict NES** (95% CI 85.39%–87.39%, median **85.89%**, range 79.03%–94.49%), **43.58% strict word F1** (95% CI 40.92%–46.58%), **87.68% chrF**, and **13.63% CER**. [Aggregate data](ext-n32-hydrogen-20261217.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | N32 prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **86.37%** (85.39%–87.39%) | **43.58%** (40.92%–46.58%) | 87.68% | 13.63% |

## Measurement card

- **Truth and selection:** All 40 frozen N32 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 7cd5098bedaffd6ca9ee71c9f96636212e1010aa2b6fcfc0ce9d28e5821f30d5`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `n7_sol.N32_PROMPT` (`prompt_sha256: e6fd4c1912e9b9a9508249426a7b0fcb7847844954f9787ffae763a18a452998`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 14.47s/page, 54,854 output tokens; quota checks: 2, delta: weekly -0.2%, 5h -1.0%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
