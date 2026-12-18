# Gemini 4 Hydrogen Low on 18th century (1734) Arabic Handwritten treatise (N40)

20261217 · N40 · Arabic (`Arab`) · 18th century (1734) · Handwritten treatise (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N40 pages using `n7_sol.N40_PROMPT` (`a986cb50…`), scoring **88.47% strict NES** (95% CI 87.36%–89.50%, median **89.48%**, range 78.69%–94.08%), **71.85% strict word F1** (95% CI 69.76%–73.83%), **77.64% chrF**, and **11.65% CER**. [Aggregate data](ext-n40-hydrogen-20261217.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | N40 prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **88.47%** (87.36%–89.50%) | **71.85%** (69.76%–73.83%) | 77.64% | 11.65% |

## Measurement card

- **Truth and selection:** All 40 frozen N40 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 89d60606f2ed6d826e37055524cab80fe763b1bc063b7eef227e3267b4b3d32d`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `n7_sol.N40_PROMPT` (`prompt_sha256: a986cb50ead13241c7ae8c6ea79d24ac46aec5b580406cdb61c18933d1c8b1c2`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 16.43s/page, 65,600 output tokens; quota checks: 2, delta: weekly -0.4%, 5h -0.9%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
