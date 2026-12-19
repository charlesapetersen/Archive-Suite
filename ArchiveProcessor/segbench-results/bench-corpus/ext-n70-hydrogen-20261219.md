# Gemini 4 Hydrogen Low on Early Modern (16th century, 1545 AD) Classical Syriac Handwritten biblical manuscript (Serto) (N70)

20261219 · N70 · Classical Syriac (`Syrj`) · Early Modern (16th century, 1545 AD) · Handwritten biblical manuscript (Serto) (29 pages)

Gemini 4 Hydrogen Low returned parseable text on **29/29** frozen N70 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **3.81% strict NES** (95% CI 0.97%–7.49%, median **0.24%**, range 0.10%–29.83%), **0.45% strict word F1** (95% CI 0.00%–1.23%), **2.09% chrF**, and **96.25% CER**. [Aggregate data](ext-n70-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 29/29 | **3.81%** (0.97%–7.49%) | **0.45%** (0.00%–1.23%) | 2.09% | 96.25% |

## Measurement card

- **Truth and selection:** All 29 frozen N70 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 36d7d42dc27c6493b252fa147a70e322b504efea90ffdf4603a7ba3710c6e4be`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 29 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 29 OCR requests (0 cached reused, 29 new, 0 transport retries, 0 image-read retries, median 13.76s/page, 17,756 output tokens; quota checks: 0, delta: offline/cached); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
