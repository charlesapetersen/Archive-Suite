# Gemini 4 Hydrogen Low on 19th century (composed c. 1842; undated Sokoto offset manuscript edition) Hausa Handwritten/offset Ajami poetry (N74)

20261219 · N74 · Hausa (`Arab`) · 19th century (composed c. 1842; undated Sokoto offset manuscript edition) · Handwritten/offset Ajami poetry (21 pages)

Gemini 4 Hydrogen Low returned parseable text on **21/21** frozen N74 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **38.36% strict NES** (95% CI 33.00%–43.65%, median **39.70%**, range 16.23%–60.56%), **5.82% strict word F1** (95% CI 4.00%–7.99%), **30.74% chrF**, and **62.17% CER**. [Aggregate data](ext-n74-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 21/21 | **38.36%** (33.00%–43.65%) | **5.82%** (4.00%–7.99%) | 30.74% | 62.17% |

## Measurement card

- **Truth and selection:** All 21 frozen N74 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 9d49ef80809ffeda96ed6256cf5c0b3c7a06a51c6499c4ed8955f821e9901004`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 21 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 25 OCR requests (0 cached reused, 25 new, 4 transport retries, 0 image-read retries, median 57.69s/page, 36,069 output tokens; quota checks: 0, delta: offline/cached); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
