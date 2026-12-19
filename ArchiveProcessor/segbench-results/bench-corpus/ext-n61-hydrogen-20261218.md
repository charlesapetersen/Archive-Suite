# Gemini 4 Hydrogen Low on 15th–19th c. (copies of 7th c. Armenian Book of Canons; exact codex dates not given in HF card) Classical Armenian Handwritten Classical Armenian canon law manuscript (two-column minuscule/cursive) (N61)

20261218 · N61 · Classical Armenian (`Armn`) · 15th–19th c. (copies of 7th c. Armenian Book of Canons; exact codex dates not given in HF card) · Handwritten Classical Armenian canon law manuscript (two-column minuscule/cursive) (21 pages)

Gemini 4 Hydrogen Low returned parseable text on **21/21** frozen N61 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **85.71% strict NES** (95% CI 83.79%–87.36%, median **87.13%**, range 73.86%–89.87%), **65.12% strict word F1** (95% CI 60.38%–69.60%), **77.72% chrF**, and **15.07% CER**. [Aggregate data](ext-n61-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 21/21 | **85.71%** (83.79%–87.36%) | **65.12%** (60.38%–69.60%) | 77.72% | 15.07% |

## Measurement card

- **Truth and selection:** All 21 frozen N61 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: e9fda408ed78f424f93934c930eae2248dedbbad09885b10b49740d821c98320`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 21 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 21 OCR requests (0 cached reused, 0 new, 0 transport retries, 0 image-read retries, median 31.60s/page, 32,207 output tokens; quota checks: 0, delta: offline/cached); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
