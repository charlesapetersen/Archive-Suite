# Gemini 4 Hydrogen Low on 19th century (1884–1885) isiXhosa Newspaper (L17)

20261217 · L17 · isiXhosa (`Latn`) · 19th century (1884–1885) · Newspaper (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen L17 pages using `n7_sol.L17_PROMPT` (`eeb616f2…`), scoring **57.48% strict NES** (95% CI 53.94%–61.08%, median **59.53%**, range 30.71%–84.53%), **52.32% strict word F1** (95% CI 49.41%–55.36%), **63.77% chrF**, and **42.54% CER**. [Aggregate data](ext-l17-hydrogen-20261217.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | L17 prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **57.48%** (53.94%–61.08%) | **52.32%** (49.41%–55.36%) | 63.77% | 42.54% |

## Measurement card

- **Truth and selection:** All 40 frozen L17 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 49afa5f7eed917d41cdcec0ae69dd5429d3c7b87e356eb251e1f152f1ddb2ff0`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `n7_sol.L17_PROMPT` (`prompt_sha256: eeb616f2037232b9230f397cb43d90ffa0558523378eba457153d49a9c8f1e1b`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 77.73s/page, 500,814 output tokens; quota checks: 2, delta: weekly -0.6%, 5h -2.3%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
