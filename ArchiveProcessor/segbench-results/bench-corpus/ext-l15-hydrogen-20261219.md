# Gemini 4 Hydrogen Low on 1692–1720 Danish Handwritten parish register (L15)

20261219 · L15 · Danish (`Latn`) · 1692–1720 · Handwritten parish register (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen L15 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **64.88% strict NES** (95% CI 59.99%–69.74%, median **64.67%**, range 33.33%–88.73%), **58.67% strict word F1** (95% CI 55.89%–61.39%), **51.70% chrF**, and **37.51% CER**. [Aggregate data](ext-l15-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **64.88%** (59.99%–69.74%) | **58.67%** (55.89%–61.39%) | 51.70% | 37.51% |

## Measurement card

- **Truth and selection:** All 40 frozen L15 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 731193adca3e6730391ed3a51999a376acae695450571f7a5b1fc7410b819470`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (9 cached reused, 31 new, 0 transport retries, 0 image-read retries, median 20.75s/page, 80,639 output tokens; quota checks: 2, delta: weekly -0.3%, 5h -1.1%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
