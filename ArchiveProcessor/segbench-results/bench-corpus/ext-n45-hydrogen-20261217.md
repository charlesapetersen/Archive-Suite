# Gemini 4 Hydrogen Low on Early 20th century (1903–1907 texts) Wolof Handwritten Ajami poetry (N45)

20261217 · N45 · Wolof (`Arab`) · Early 20th century (1903–1907 texts) · Handwritten Ajami poetry (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N45 pages using `n7_sol.N45_PROMPT` (`d544dafc…`), scoring **38.29% strict NES** (95% CI 35.66%–40.83%, median **39.28%**, range 22.94%–58.64%), **4.43% strict word F1** (95% CI 3.76%–5.12%), **26.55% chrF**, and **63.07% CER**. [Aggregate data](ext-n45-hydrogen-20261217.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | N45 prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **38.29%** (35.66%–40.83%) | **4.43%** (3.76%–5.12%) | 26.55% | 63.07% |

## Measurement card

- **Truth and selection:** All 40 frozen N45 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: b117cf7e18dedcc8f890039677441e346c0c3c04822c6b192e7be04f38d45306`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `n7_sol.N45_PROMPT` (`prompt_sha256: d544dafc356beb3954f75335abe202b689c0fd923f6921fd60a2507d46f675ca`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 17.63s/page, 72,737 output tokens; quota checks: 2, delta: weekly -0.2%, 5h -0.4%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
