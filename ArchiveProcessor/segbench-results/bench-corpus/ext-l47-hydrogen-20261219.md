# Gemini 4 Hydrogen Low on 19th century (ca. 1864–1868) Ngarla / Italian handwritten (L47)

20261219 · L47 · Ngarla / Italian (`Latn`) · 19th century (ca. 1864–1868) · handwritten (23 pages)

Gemini 4 Hydrogen Low returned parseable text on **23/23** frozen L47 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **93.06% strict NES** (95% CI 90.58%–95.11%, median **94.04%**, range 73.12%–99.67%), **79.06% strict word F1** (95% CI 74.55%–83.12%), **85.25% chrF**, and **7.29% CER**. [Aggregate data](ext-l47-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 23/23 | **93.06%** (90.58%–95.11%) | **79.06%** (74.55%–83.12%) | 85.25% | 7.29% |

## Measurement card

- **Truth and selection:** All 23 frozen L47 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: e47a8b86aa640e6d82d8aff8149a4e7a2ca639615198e3f0a0441fafd835937f`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 23 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 23 OCR requests (0 cached reused, 0 new, 0 transport retries, 0 image-read retries, median 15.58s/page, 19,001 output tokens; quota checks: 0, delta: offline/cached); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
