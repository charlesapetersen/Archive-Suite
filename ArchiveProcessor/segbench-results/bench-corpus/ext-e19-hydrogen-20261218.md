# Gemini 4 Hydrogen Low on 1898–1918 (WWI soldier's will) French Handwritten French WWI soldier's will (E19)

20261218 · E19 · French (`Latn`) · 1898–1918 (WWI soldier's will) · Handwritten French WWI soldier's will (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen E19 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **74.16% strict NES** (95% CI 69.91%–78.33%, median **73.09%**, range 47.17%–99.60%), **82.56% strict word F1** (95% CI 79.69%–85.35%), **86.55% chrF**, and **37.72% CER**. [Aggregate data](ext-e19-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **74.16%** (69.91%–78.33%) | **82.56%** (79.69%–85.35%) | 86.55% | 37.72% |

## Measurement card

- **Truth and selection:** All 40 frozen E19 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 16140ef956b5c0b985c67e5299d91680de85e5badd2699ced16c67b2b0c8883e`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (34 cached reused, 6 new, 0 transport retries, 0 image-read retries, median 15.56s/page, 37,440 output tokens; quota checks: 2, delta: weekly -0.1%, 5h -0.5%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
