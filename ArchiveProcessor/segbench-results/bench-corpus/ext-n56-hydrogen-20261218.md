# Gemini 4 Hydrogen Low on 1830 (letter/diary date) Norwegian Handwritten Norwegian letter or diary page (N56)

20261218 · N56 · Norwegian (`Latn`) · 1830 (letter/diary date) · Handwritten Norwegian letter or diary page (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N56 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **90.48% strict NES** (95% CI 88.09%–92.56%, median **92.42%**, range 64.59%–99.57%), **93.04% strict word F1** (95% CI 91.77%–94.23%), **93.08% chrF**, and **9.91% CER**. [Aggregate data](ext-n56-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **90.48%** (88.09%–92.56%) | **93.04%** (91.77%–94.23%) | 93.08% | 9.91% |

## Measurement card

- **Truth and selection:** All 40 frozen N56 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: d6d0295bea5412a83359ff44bc55f5c81ceec79db7e1c81aa5e230bdddbd18fc`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 13.80s/page, 39,672 output tokens; quota checks: 2, delta: weekly -0.1%, 5h -0.3%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
