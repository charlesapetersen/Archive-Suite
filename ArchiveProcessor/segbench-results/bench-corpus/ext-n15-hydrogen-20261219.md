# Gemini 4 Hydrogen Low on 20th century Hausa Handwritten Ajami poetry (N15)

20261219 · N15 · Hausa (`Arab`) · 20th century · Handwritten Ajami poetry (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N15 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **24.39% strict NES** (95% CI 19.66%–29.07%, median **24.35%**, range 0.00%–50.57%), **1.18% strict word F1** (95% CI 0.59%–1.87%), **16.36% chrF**, and **79.77% CER**. [Aggregate data](ext-n15-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **24.39%** (19.66%–29.07%) | **1.18%** (0.59%–1.87%) | 16.36% | 79.77% |

## Measurement card

- **Truth and selection:** All 40 frozen N15 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 2edf21aaeba0dc584f9b427cc793c5748c8aef45e511966fb1264a9b6b207ca2`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 14.96s/page, 43,094 output tokens; quota checks: 2, delta: weekly -0.6%, 5h -0.9%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
