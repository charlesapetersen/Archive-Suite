# Gemini 4 Hydrogen Low on 1500_1750 German 18th-century German Kurrent musical-correspondence & protocol manuscript (L46)

20261219 · L46 · German (`Latn`) · 1500_1750 · 18th-century German Kurrent musical-correspondence & protocol manuscript (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen L46 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **89.10% strict NES** (95% CI 88.43%–89.74%, median **89.55%**, range 84.44%–93.12%), **73.58% strict word F1** (95% CI 72.07%–75.05%), **75.02% chrF**, and **10.92% CER**. [Aggregate data](ext-l46-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **89.10%** (88.43%–89.74%) | **73.58%** (72.07%–75.05%) | 75.02% | 10.92% |

## Measurement card

- **Truth and selection:** All 40 frozen L46 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 0c174365f100da339b9af3b0e1bbf7434f093695d4c3bda89ae5b29fd798193f`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 0 new, 0 transport retries, 0 image-read retries, median 18.51s/page, 62,558 output tokens; quota checks: 0, delta: offline/cached); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
