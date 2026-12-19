# Gemini 4 Hydrogen Low on ca. 1908 NSW Aboriginal dialects / English handwritten (L41)

20261218 · L41 · NSW Aboriginal dialects / English (`Latn`) · ca. 1908 · handwritten (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen L41 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **96.46% strict NES** (95% CI 95.63%–97.24%, median **96.91%**, range 91.00%–100.00%), **97.81% strict word F1** (95% CI 96.84%–98.59%), **94.84% chrF**, and **3.64% CER**. [Aggregate data](ext-l41-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **96.46%** (95.63%–97.24%) | **97.81%** (96.84%–98.59%) | 94.84% | 3.64% |

## Measurement card

- **Truth and selection:** All 40 frozen L41 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: d91cb5971431f2217705d7ed6fdf117d1dff344c0c78702ad89c1b34f5ff5e61`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 19.74s/page, 26,282 output tokens; quota checks: 2, delta: weekly -0.4%, 5h -1.1%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
