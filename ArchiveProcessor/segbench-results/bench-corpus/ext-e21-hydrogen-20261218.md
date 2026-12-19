# Gemini 4 Hydrogen Low on 14th–16th century (medieval & Renaissance Italian manuscripts) Italian Handwritten Renaissance Italian verse manuscript (16th c.) (E21)

20261218 · E21 · Italian (`Latn`) · 14th–16th century (medieval & Renaissance Italian manuscripts) · Handwritten Renaissance Italian verse manuscript (16th c.) (30 pages)

Gemini 4 Hydrogen Low returned parseable text on **30/30** frozen E21 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **89.92% strict NES** (95% CI 87.71%–91.69%, median **91.38%**, range 68.68%–96.24%), **73.99% strict word F1** (95% CI 70.10%–77.67%), **79.16% chrF**, and **10.78% CER**. [Aggregate data](ext-e21-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 30/30 | **89.92%** (87.71%–91.69%) | **73.99%** (70.10%–77.67%) | 79.16% | 10.78% |

## Measurement card

- **Truth and selection:** All 30 frozen E21 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 2f8e192b33c3214e6fc5e4df7b7164d4fb386ef13b86ae894957573f3df0cb67`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 30 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 30 OCR requests (0 cached reused, 0 new, 0 transport retries, 0 image-read retries, median 26.38s/page, 31,196 output tokens; quota checks: 0, delta: offline/cached); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
