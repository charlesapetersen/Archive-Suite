# Gemini 4 Hydrogen Low on Late 20th century (1981–1989) Sinhala Printed legislation (N38)

20261217 · N38 · Sinhala (`Sinh`) · Late 20th century (1981–1989) · Printed legislation (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N38 pages using `n7_sol.N38_PROMPT` (`c1458b44…`), scoring **98.48% strict NES** (95% CI 98.16%–98.75%, median **98.72%**, range 94.71%–99.46%), **95.29% strict word F1** (95% CI 94.33%–96.17%), **98.04% chrF**, and **1.52% CER**. [Aggregate data](ext-n38-hydrogen-20261217.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | N38 prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **98.48%** (98.16%–98.75%) | **95.29%** (94.33%–96.17%) | 98.04% | 1.52% |

## Measurement card

- **Truth and selection:** All 40 frozen N38 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 020b9e00b2ebb919ee5f2437bf4aaf9207ae92a77c5ec47dc4c64873eb0e0d01`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `n7_sol.N38_PROMPT` (`prompt_sha256: c1458b4426d98d05738604369ad8e50bd76dba751890a3521430637450ea2baa`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 18.08s/page, 98,227 output tokens; quota checks: 2, delta: weekly -0.1%, 5h -0.8%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
