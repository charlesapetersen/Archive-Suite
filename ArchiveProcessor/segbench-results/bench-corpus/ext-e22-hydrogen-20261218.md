# Gemini 4 Hydrogen Low on 18th–19th century (Catalan chapbooks / pliegos de cordel) Catalan 19th-century Catalan two-column chapbook print (pliego de cordel) (E22)

20261218 · E22 · Catalan (`Latn`) · 18th–19th century (Catalan chapbooks / pliegos de cordel) · 19th-century Catalan two-column chapbook print (pliego de cordel) (24 pages)

Gemini 4 Hydrogen Low returned parseable text on **24/24** frozen E22 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **94.78% strict NES** (95% CI 92.41%–96.92%, median **96.57%**, range 81.18%–99.96%), **97.48% strict word F1** (95% CI 96.28%–98.54%), **98.64% chrF**, and **5.85% CER**. [Aggregate data](ext-e22-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 24/24 | **94.78%** (92.41%–96.92%) | **97.48%** (96.28%–98.54%) | 98.64% | 5.85% |

## Measurement card

- **Truth and selection:** All 24 frozen E22 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 468b1a12aa1cea2a3441fb2cbd94591f3f905cb2ef2f16a1ed1c6697070131aa`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 24 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 24 OCR requests (0 cached reused, 0 new, 0 transport retries, 0 image-read retries, median 34.48s/page, 37,164 output tokens; quota checks: 0, delta: offline/cached); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
