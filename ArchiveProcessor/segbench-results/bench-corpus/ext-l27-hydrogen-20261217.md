# Gemini 4 Hydrogen Low on 20th century (1923) Swedish Printed book (L27)

20261217 · L27 · Swedish (`Latn`) · 20th century (1923) · Printed book (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen L27 pages using `n7_sol.L27_PROMPT` (`a33db27c…`), scoring **99.90% strict NES** (95% CI 99.81%–99.97%, median **100.00%**, range 98.50%–100.00%), **99.84% strict word F1** (95% CI 99.74%–99.92%), **99.79% chrF**, and **0.10% CER**. [Aggregate data](ext-l27-hydrogen-20261217.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | L27 prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **99.90%** (99.81%–99.97%) | **99.84%** (99.74%–99.92%) | 99.79% | 0.10% |

## Measurement card

- **Truth and selection:** All 40 frozen L27 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: ec13ce33ac445687b6b317e2887f00a5022656b092d2a116fcfda167608dcc1d`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `n7_sol.L27_PROMPT` (`prompt_sha256: a33db27c85f1c8d05dcb62667f2df136d6fe725e9a308a2196e5725664a07f1b`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 14.62s/page, 47,022 output tokens; quota checks: 2, delta: weekly -0.4%, 5h -0.9%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
