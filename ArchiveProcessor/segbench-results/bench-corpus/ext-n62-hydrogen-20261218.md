# Gemini 4 Hydrogen Low on 9th century CE (c. 869 CE) Latin Non-scriptural historical chronicle (Liber Pontificalis, Caroline Minuscule) (N62)

20261218 · N62 · Latin (`Latn`) · 9th century CE (c. 869 CE) · Non-scriptural historical chronicle (Liber Pontificalis, Caroline Minuscule) (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N62 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **80.66% strict NES** (95% CI 79.45%–81.88%, median **80.38%**, range 69.96%–88.15%), **62.46% strict word F1** (95% CI 58.77%–65.89%), **67.98% chrF**, and **19.34% CER**. [Aggregate data](ext-n62-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **80.66%** (79.45%–81.88%) | **62.46%** (58.77%–65.89%) | 67.98% | 19.34% |

## Measurement card

- **Truth and selection:** All 40 frozen N62 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: ec770e09f8aeb5a3dc1d6d4c3839585fb1682653da5b75febff655fc203a9856`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 55 OCR requests (0 cached reused, 0 new, 15 transport retries, 0 image-read retries, median 53.35s/page, 64,617 output tokens; quota checks: 0, delta: offline/cached); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
