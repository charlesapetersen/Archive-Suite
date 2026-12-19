# Gemini 4 Hydrogen Low on 1737 Western Yiddish Vaybertaytsh print (E11)

20261219 · E11 · Western Yiddish (`Hebr`) · 1737 · Vaybertaytsh print (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen E11 pages using `n7_sol.E11_PROMPT` (`4e709e60…`), scoring **86.92% strict NES** (95% CI 85.81%–87.99%, median **87.31%**, range 77.86%–93.49%), **58.61% strict word F1** (95% CI 55.09%–62.03%), **62.80% chrF**, and **13.09% CER**. [Aggregate data](ext-e11-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | E11 prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **86.92%** (85.81%–87.99%) | **58.61%** (55.09%–62.03%) | 62.80% | 13.09% |

## Measurement card

- **Truth and selection:** All 40 frozen E11 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 5332f26dfcaa33701b8c8e232f505f982368befda234937260ed14f3ace766ed`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `n7_sol.E11_PROMPT` (`prompt_sha256: 4e709e60b985d375e2aa2bd839ae7c11cb5b1a3c93eb3a18708776cbffde3ded`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 0 new, 0 transport retries, 0 image-read retries, median 46.64s/page, 78,433 output tokens; quota checks: 0, delta: offline/cached); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
