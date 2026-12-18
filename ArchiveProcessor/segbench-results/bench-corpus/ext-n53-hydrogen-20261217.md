# Gemini 4 Hydrogen Low on 19th century (1864–1890) Arabic Handwritten historical manuscript (N53)

20261217 · N53 · Arabic (`Arab`) · 19th century (1864–1890) · Handwritten historical manuscript (20 pages)

Gemini 4 Hydrogen Low returned parseable text on **20/20** frozen N53 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **75.80% strict NES** (95% CI 64.53%–85.27%, median **86.50%**, range 26.59%–92.73%), **60.81% strict word F1** (95% CI 50.77%–69.40%), **67.46% chrF**, and **25.40% CER**. [Aggregate data](ext-n53-hydrogen-20261217.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 20/20 | **75.80%** (64.53%–85.27%) | **60.81%** (50.77%–69.40%) | 67.46% | 25.40% |

## Measurement card

- **Truth and selection:** All 20 frozen N53 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 135f484db7496bc35e1edb94e4a437a6e9274f1be3f1710ae43d9ca4b58e99c3`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 20 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 20 OCR requests (0 cached reused, 20 new, 0 transport retries, 0 image-read retries, median 16.14s/page, 26,283 output tokens; quota checks: 2, delta: weekly -0.1%, 5h -0.8%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
