# Gemini 4 Hydrogen Low on 1927 Odia Book print (N30)

20261217 · N30 · Odia (`Orya`) · 1927 · Book print (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N30 pages using `n7_sol.N30_PROMPT` (`8158454e…`), scoring **88.36% strict NES** (95% CI 87.17%–89.49%, median **89.49%**, range 80.34%–94.17%), **70.21% strict word F1** (95% CI 67.09%–73.08%), **77.45% chrF**, and **11.74% CER**. [Aggregate data](ext-n30-hydrogen-20261217.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | N30 prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **88.36%** (87.17%–89.49%) | **70.21%** (67.09%–73.08%) | 77.45% | 11.74% |

## Measurement card

- **Truth and selection:** All 40 frozen N30 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 2cde680585e463a493565ed0a62a0152c3ac615416d6c9d0b43bf7ec9afc87b8`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `n7_sol.N30_PROMPT` (`prompt_sha256: 8158454e7f31df7dc19bbe4079e2ccebf37505b71d108777008d722a2b0b7d1a`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 16.47s/page, 74,989 output tokens; quota checks: 2, delta: weekly -0.1%, 5h -0.8%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
