# Gemini 4 Hydrogen Low on 19th century (1809–1904) Portuguese (19th-century Brazilian) Handwritten manuscript (L23)

20261217 · L23 · Portuguese (19th-century Brazilian) (`Latn`) · 19th century (1809–1904) · Handwritten manuscript (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen L23 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **80.44% strict NES** (95% CI 75.01%–85.32%, median **86.13%**, range 15.45%–97.61%), **78.29% strict word F1** (95% CI 72.87%–82.73%), **73.21% chrF**, and **21.77% CER**. [Aggregate data](ext-l23-hydrogen-20261217.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **80.44%** (75.01%–85.32%) | **78.29%** (72.87%–82.73%) | 73.21% | 21.77% |

## Measurement card

- **Truth and selection:** All 40 frozen L23 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: dcb23c090259f54f35b946804e96cebd8b42a4ad12f5610aa7b0edd2840c9ad1`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 12.87s/page, 34,569 output tokens; quota checks: 2, delta: weekly +0.3%, 5h -0.6%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
