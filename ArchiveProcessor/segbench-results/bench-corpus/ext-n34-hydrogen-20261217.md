# Gemini 4 Hydrogen Low on Late 19th century (undated reprint) Welsh Book print (N34)

20261217 · N34 · Welsh (`Latn`) · Late 19th century (undated reprint) · Book print (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N34 pages using `n7_sol.N34_PROMPT` (`7bccb820…`), scoring **99.76% strict NES** (95% CI 99.71%–99.80%, median **99.79%**, range 99.36%–100.00%), **99.12% strict word F1** (95% CI 98.94%–99.29%), **99.18% chrF**, and **0.24% CER**. [Aggregate data](ext-n34-hydrogen-20261217.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | N34 prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **99.76%** (99.71%–99.80%) | **99.12%** (98.94%–99.29%) | 99.18% | 0.24% |

## Measurement card

- **Truth and selection:** All 40 frozen N34 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: cd3f0d939407e600c2c6a7f2e4d780613b0e45591ba6850867e2b9206da818d3`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `n7_sol.N34_PROMPT` (`prompt_sha256: 7bccb8203874f52dbcc861517775482a26619bdba36b626bb064fe1a5ad795a2`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 18.50s/page, 97,767 output tokens; quota checks: 2, delta: weekly -0.2%, 5h -1.0%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
