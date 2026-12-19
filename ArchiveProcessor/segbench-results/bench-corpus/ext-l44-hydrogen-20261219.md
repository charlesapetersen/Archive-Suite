# Gemini 4 Hydrogen Low on 19th century (1836–1850) Hawaiian handwritten (L44)

20261219 · L44 · Hawaiian (`Latn`) · 19th century (1836–1850) · handwritten (21 pages)

Gemini 4 Hydrogen Low returned parseable text on **21/21** frozen L44 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **97.48% strict NES** (95% CI 96.41%–98.35%, median **97.96%**, range 91.06%–99.74%), **96.55% strict word F1** (95% CI 94.94%–97.99%), **94.38% chrF**, and **2.54% CER**. [Aggregate data](ext-l44-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 21/21 | **97.48%** (96.41%–98.35%) | **96.55%** (94.94%–97.99%) | 94.38% | 2.54% |

## Measurement card

- **Truth and selection:** All 21 frozen L44 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: c6dd371ef8cc78d6b897b90b2880ed6ca05301c962d89272530efb24d0a6c163`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 21 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 21 OCR requests (0 cached reused, 21 new, 0 transport retries, 0 image-read retries, median 34.23s/page, 14,580 output tokens; quota checks: 2, delta: weekly -1.0%, 5h -4.0%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
