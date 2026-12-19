# Gemini 4 Hydrogen Low on 9th/10th century CE (c. 900) Latin Caroline Minuscule grammatical treatise (parchment manuscript) (N58)

20261218 · N58 · Latin (`Latn`) · 9th/10th century CE (c. 900) · Caroline Minuscule grammatical treatise (parchment manuscript) (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N58 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **83.44% strict NES** (95% CI 81.79%–85.02%, median **83.54%**, range 73.96%–91.40%), **68.19% strict word F1** (95% CI 63.87%–72.23%), **69.32% chrF**, and **16.72% CER**. [Aggregate data](ext-n58-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **83.44%** (81.79%–85.02%) | **68.19%** (63.87%–72.23%) | 69.32% | 16.72% |

## Measurement card

- **Truth and selection:** All 40 frozen N58 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: f08b58da1146c9590bb4e483eb51bb84e7040d66d50019664469bb5ba4939f1e`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 24.08s/page, 50,106 output tokens; quota checks: 2, delta: weekly -0.4%, 5h -1.1%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
