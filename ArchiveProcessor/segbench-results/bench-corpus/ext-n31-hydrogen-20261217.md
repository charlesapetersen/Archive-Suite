# Gemini 4 Hydrogen Low on 1920 Kannada Book print (N31)

20261217 · N31 · Kannada (`Knda`) · 1920 · Book print (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N31 pages using `n7_sol.N31_PROMPT` (`55ed3faf…`), scoring **97.73% strict NES** (95% CI 97.33%–98.07%, median **98.06%**, range 92.71%–99.40%), **89.43% strict word F1** (95% CI 88.12%–90.70%), **97.36% chrF**, and **2.27% CER**. [Aggregate data](ext-n31-hydrogen-20261217.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | N31 prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **97.73%** (97.33%–98.07%) | **89.43%** (88.12%–90.70%) | 97.36% | 2.27% |

## Measurement card

- **Truth and selection:** All 40 frozen N31 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 198f51fec7fdf1855886431c47b56ca5e92d8847834614764d5693c61c38d4c8`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `n7_sol.N31_PROMPT` (`prompt_sha256: 55ed3faf8ae2b572ac0070fc82c2f5ffabd7bb761b3474f8740b2d7e3d258825`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 15.75s/page, 67,083 output tokens; quota checks: 2, delta: weekly -0.2%, 5h -1.0%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
