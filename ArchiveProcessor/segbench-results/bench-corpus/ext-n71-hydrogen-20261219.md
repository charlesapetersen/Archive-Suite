# Gemini 4 Hydrogen Low on 19th-century North America / Cherokee Nation (1854) Cherokee Printed syllabary reading primer (N71)

20261219 · N71 · Cherokee (`Cher`) · 19th-century North America / Cherokee Nation (1854) · Printed syllabary reading primer (20 pages)

Gemini 4 Hydrogen Low returned parseable text on **20/20** frozen N71 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **63.79% strict NES** (95% CI 58.77%–68.54%, median **64.00%**, range 35.59%–89.26%), **40.95% strict word F1** (95% CI 32.52%–49.83%), **40.10% chrF**, and **42.07% CER**. [Aggregate data](ext-n71-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 20/20 | **63.79%** (58.77%–68.54%) | **40.95%** (32.52%–49.83%) | 40.10% | 42.07% |

## Measurement card

- **Truth and selection:** All 20 frozen N71 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 6e54aed37aa9cc864599ec66be2ec1086f4e4cae613b146a0b46b8f39d8a8d2d`). **Ground-truth tier:** **Tier 2** (`external-human-unreviewed`; mixed Wikisource revisions: 4 q4 double-validated, 16 q3 single-proofreader — Owner 2026-12-17 Hybrid rule).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 20 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 23 OCR requests (17 cached reused, 3 new, 0 transport retries, 0 image-read retries, median 60.95s/page, 43,378 output tokens; quota checks: 0, delta: offline/cached); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
