# Gemini 4 Hydrogen Low on Medieval (11th–12th century) Hebrew Handwritten documentary manuscript (N64)

20261218 · N64 · Hebrew (`Hebr`) · Medieval (11th–12th century) · Handwritten documentary manuscript (20 pages)

Gemini 4 Hydrogen Low returned parseable text on **20/20** frozen N64 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **64.81% strict NES** (95% CI 54.59%–73.25%, median **72.75%**, range 2.66%–85.65%), **53.34% strict word F1** (95% CI 43.84%–61.57%), **58.24% chrF**, and **46.47% CER**. [Aggregate data](ext-n64-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 20/20 | **64.81%** (54.59%–73.25%) | **53.34%** (43.84%–61.57%) | 58.24% | 46.47% |

## Measurement card

- **Truth and selection:** All 20 frozen N64 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 765417249d342acaa59d282d6fe03c7023fbec9762225c53f9e4b315176193aa`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 20 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 20 OCR requests (0 cached reused, 20 new, 0 transport retries, 0 image-read retries, median 27.16s/page, 24,822 output tokens; quota checks: 2, delta: weekly -0.3%, 5h -0.9%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
