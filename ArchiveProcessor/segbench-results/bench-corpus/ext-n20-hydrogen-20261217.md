# Gemini 4 Hydrogen Low on 1840 Tamil and English Printed bilingual vocabulary (N20)

20261217 · N20 · Tamil and English (`Taml+Latn`) · 1840 · Printed bilingual vocabulary (36 pages)

Gemini 4 Hydrogen Low returned parseable text on **36/36** frozen N20 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **66.92% strict NES** (95% CI 58.10%–75.38%, median **79.43%**, range 25.49%–98.44%), **78.58% strict word F1** (95% CI 76.14%–80.95%), **89.00% chrF**, and **36.71% CER**. [Aggregate data](ext-n20-hydrogen-20261217.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 36/36 | **66.92%** (58.10%–75.38%) | **78.58%** (76.14%–80.95%) | 89.00% | 36.71% |

## Measurement card

- **Truth and selection:** All 36 frozen N20 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 8519dd013df129753cc5474fbc59018b4831e1992f3e786b1c7fa327c3e8f7fe`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 36 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 36 OCR requests (0 cached reused, 36 new, 0 transport retries, 0 image-read retries, median 14.17s/page, 47,136 output tokens; quota checks: 2, delta: weekly -0.4%, 5h -0.9%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
