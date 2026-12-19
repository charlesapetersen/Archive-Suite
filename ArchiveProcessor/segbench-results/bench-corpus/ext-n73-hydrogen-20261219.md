# Gemini 4 Hydrogen Low on 10th century CE (c. 900–1000 CE) Ancient Greek Non-scriptural classical Greek epigrams & poetry (Anthologia Palatina) (N73)

20261219 · N73 · Ancient Greek (`Grek`) · 10th century CE (c. 900–1000 CE) · Non-scriptural classical Greek epigrams & poetry (Anthologia Palatina) (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N73 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **40.90% strict NES** (95% CI 37.65%–43.92%, median **41.96%**, range 13.03%–62.51%), **23.75% strict word F1** (95% CI 20.81%–26.72%), **33.02% chrF**, and **67.78% CER**. [Aggregate data](ext-n73-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **40.90%** (37.65%–43.92%) | **23.75%** (20.81%–26.72%) | 33.02% | 67.78% |

## Measurement card

- **Truth and selection:** All 40 frozen N73 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 132e557bc1abf16588ef4918f61c5ce71ce96b9726c48f2c9fa64675dcbf314e`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 42 OCR requests (7 cached reused, 33 new, 0 transport retries, 0 image-read retries, median 23.06s/page, 81,005 output tokens; quota checks: 2, delta: weekly -0.6%, 5h -0.9%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
