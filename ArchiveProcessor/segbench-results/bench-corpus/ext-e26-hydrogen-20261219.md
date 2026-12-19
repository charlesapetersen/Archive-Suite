# Gemini 4 Hydrogen Low on 1903–1928 (early 20th-c. Brazilian Portuguese printed books) Portuguese Historical printed Brazilian Portuguese book (ethnography/cuisine, 1928) (E26)

20261219 · E26 · Portuguese (`Latn`) · 1903–1928 (early 20th-c. Brazilian Portuguese printed books) · Historical printed Brazilian Portuguese book (ethnography/cuisine, 1928) (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **38/40** frozen E26 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **91.32% strict NES** (95% CI 83.96%–96.48%, median **95.45%**, range 0.00%–99.35%), **88.27% strict word F1** (95% CI 81.10%–93.37%), **91.54% chrF**, and **8.85% CER**. [Aggregate data](ext-e26-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 38/40 | **91.32%** (83.96%–96.48%) | **88.27%** (81.10%–93.37%) | 91.54% | 8.85% |

## Measurement card

- **Truth and selection:** All 40 frozen E26 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 53f68517e72545bf3fe1a0f90be6cdd75e086f77401b124809828b2a932e875c`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 19.43s/page, 34,566 output tokens; quota checks: 2, delta: weekly -0.5%, 5h -2.2%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
