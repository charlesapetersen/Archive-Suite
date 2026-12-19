# Gemini 4 Hydrogen Low on Early Modern (17th century) Arabic (Christian Arabic) Handwritten hagiographical manuscript (N69)

20261219 · N69 · Arabic (Christian Arabic) (`Arab`) · Early Modern (17th century) · Handwritten hagiographical manuscript (20 pages)

Gemini 4 Hydrogen Low returned parseable text on **20/20** frozen N69 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **90.68% strict NES** (95% CI 89.90%–91.46%, median **90.67%**, range 86.81%–94.47%), **73.73% strict word F1** (95% CI 71.44%–76.15%), **76.94% chrF**, and **9.46% CER**. [Aggregate data](ext-n69-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 20/20 | **90.68%** (89.90%–91.46%) | **73.73%** (71.44%–76.15%) | 76.94% | 9.46% |

## Measurement card

- **Truth and selection:** All 20 frozen N69 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 11af20d16b0f78cd7edb954746b8bcead18a6ac32e88374e8251ffdcb966c265`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 20 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 20 OCR requests (0 cached reused, 20 new, 0 transport retries, 0 image-read retries, median 29.96s/page, 55,376 output tokens; quota checks: 0, delta: offline/cached); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
