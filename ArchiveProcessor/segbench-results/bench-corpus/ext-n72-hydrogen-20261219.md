# Gemini 4 Hydrogen Low on 1889–1908 (historical printed Croatian books) Croatian Historical printed Croatian book (history, 1908) (N72)

20261219 · N72 · Croatian (`Latn`) · 1889–1908 (historical printed Croatian books) · Historical printed Croatian book (history, 1908) (39 pages)

Gemini 4 Hydrogen Low returned parseable text on **39/39** frozen N72 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **98.12% strict NES** (95% CI 97.83%–98.40%, median **97.91%**, range 95.83%–99.81%), **96.18% strict word F1** (95% CI 95.68%–96.71%), **98.63% chrF**, and **1.92% CER**. [Aggregate data](ext-n72-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 39/39 | **98.12%** (97.83%–98.40%) | **96.18%** (95.68%–96.71%) | 98.63% | 1.92% |

## Measurement card

- **Truth and selection:** All 39 frozen N72 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 03aabc128a530e6c7d904fe0001083bbb800ce35e37d9bde636f7f4b8f5095a5`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 39 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 39 OCR requests (0 cached reused, 39 new, 0 transport retries, 0 image-read retries, median 22.10s/page, 59,814 output tokens; quota checks: 2, delta: weekly -0.5%, 5h -2.2%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
