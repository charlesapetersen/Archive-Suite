# Gemini 4 Hydrogen Low on 10th century CE (c. 970–999 CE) Latin Non-scriptural monastic rule (Regula Sancti Benedicti, bilingual OE + Latin) (N68)

20261219 · N68 · Latin (`Latn`) · 10th century CE (c. 970–999 CE) · Non-scriptural monastic rule (Regula Sancti Benedicti, bilingual OE + Latin) (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N68 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **81.85% strict NES** (95% CI 80.05%–83.27%, median **83.06%**, range 57.08%–86.99%), **65.31% strict word F1** (95% CI 62.40%–68.16%), **80.30% chrF**, and **20.78% CER**. [Aggregate data](ext-n68-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **81.85%** (80.05%–83.27%) | **65.31%** (62.40%–68.16%) | 80.30% | 20.78% |

## Measurement card

- **Truth and selection:** All 40 frozen N68 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: c22801e8d42a23515c99629c94cde35823b45c03fcdb2404d3d8805d8095ff53`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 0 new, 0 transport retries, 0 image-read retries, median 18.50s/page, 57,823 output tokens; quota checks: 0, delta: offline/cached); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
