# Gemini 4 Hydrogen Low on Early Modern North America (1632 / 1865 reprint) Wendat (Huron) and French Printed bilingual dictionary (L43)

20261219 · L43 · Wendat (Huron) and French (`Latn`) · Early Modern North America (1632 / 1865 reprint) · Printed bilingual dictionary (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen L43 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **95.49% strict NES** (95% CI 94.99%–95.92%, median **95.85%**, range 88.76%–97.39%), **82.84% strict word F1** (95% CI 80.96%–84.53%), **92.86% chrF**, and **4.66% CER**. [Aggregate data](ext-l43-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **95.49%** (94.99%–95.92%) | **82.84%** (80.96%–84.53%) | 92.86% | 4.66% |

## Measurement card

- **Truth and selection:** All 40 frozen L43 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 0af7ab0f627ab8dc317ade228fb850f83215bf24e7302a4dac9a4a58e412012e`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 19.73s/page, 45,924 output tokens; quota checks: 2, delta: weekly -1.0%, 5h -4.0%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
