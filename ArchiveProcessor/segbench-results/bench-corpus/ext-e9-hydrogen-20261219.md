# Gemini 4 Hydrogen Low on 1872 Hebrew Printed book (E9)

20261219 · E9 · Hebrew (`Hebr`) · 1872 · Printed book (35 pages)

Gemini 4 Hydrogen Low returned parseable text on **35/35** frozen E9 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **95.28% strict NES** (95% CI 93.40%–96.78%, median **96.72%**, range 76.91%–99.33%), **93.00% strict word F1** (95% CI 88.46%–96.21%), **91.96% chrF**, and **4.86% CER**. [Aggregate data](ext-e9-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 35/35 | **95.28%** (93.40%–96.78%) | **93.00%** (88.46%–96.21%) | 91.96% | 4.86% |

## Measurement card

- **Truth and selection:** All 35 frozen E9 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 280fd7c2bdb78600bbecf217107bee83ad4b3e4e068f7a0b86ff457ff956ee0e`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 35 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 35 OCR requests (0 cached reused, 35 new, 0 transport retries, 0 image-read retries, median 30.14s/page, 70,402 output tokens; quota checks: 0, delta: offline/cached); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
