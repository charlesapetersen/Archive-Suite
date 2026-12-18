# Gemini 4 Hydrogen Low on 1868 Malayalam Book print (N29)

20261217 · N29 · Malayalam (`Mlym`) · 1868 · Book print (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N29 pages using `n7_sol.N29_PROMPT` (`39d9b1e3…`), scoring **94.31% strict NES** (95% CI 93.69%–94.90%, median **94.43%**, range 89.31%–97.20%), **80.99% strict word F1** (95% CI 78.74%–83.05%), **92.30% chrF**, and **5.72% CER**. [Aggregate data](ext-n29-hydrogen-20261217.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | N29 prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **94.31%** (93.69%–94.90%) | **80.99%** (78.74%–83.05%) | 92.30% | 5.72% |

## Measurement card

- **Truth and selection:** All 40 frozen N29 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 6627c79a033a285bcda6edfe0c26f52feb932fff2f3d60d7d00104b73a638ebf`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `n7_sol.N29_PROMPT` (`prompt_sha256: 39d9b1e38df695f065796e02b6a57b10077b729f3b7d7607a5448d732cfb2724`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 15.65s/page, 67,871 output tokens; quota checks: 2, delta: weekly -0.1%, 5h -0.8%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
