# Gemini Helium Low on 1878 German Antiqua print (collected essays) (E5)

20261219 · E5 · German (`Latn`) · 1878 · Antiqua print (collected essays) (27 pages)

Gemini Helium Low returned parseable text on **27/27** frozen E5 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **98.68% strict NES** (95% CI 98.36%–98.99%, median **98.61%**, range 97.12%–99.68%), **97.21% strict word F1** (95% CI 96.80%–97.59%), **99.09% chrF**, and **1.34% CER**. [Aggregate data](ext-e5-helium-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini Helium (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 27/27 | **98.68%** (98.36%–98.99%) | **97.21%** (96.80%–97.59%) | 99.09% | 1.34% |

## Measurement card

- **Truth and selection:** All 27 frozen E5 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: bbdfe8c3c459c24970f89dc1a89592c51786c843cbbd00b421d1000d8bedf33d`).
- **Reader and prompt:** Exact `gemini-helium-low` via `agy-subscription` (`image_reads == 1` verified on all 27 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 27 OCR requests (0 cached reused, 27 new, 0 transport retries, 0 image-read retries, median 29.13s/page, 45,926 output tokens; quota checks: 2, delta: weekly -0.3%, 5h -2.4%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
