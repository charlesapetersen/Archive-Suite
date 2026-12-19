# Gemini 4 Hydrogen Low on 19th century (1816–1879 Spanish/Latin American print) Spanish 19th-century Spanish political/economic periodical print (Buenos Aires, 1816) (E23)

20261218 · E23 · Spanish (`Latn`) · 19th century (1816–1879 Spanish/Latin American print) · 19th-century Spanish political/economic periodical print (Buenos Aires, 1816) (31 pages)

Gemini 4 Hydrogen Low returned parseable text on **31/31** frozen E23 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **97.35% strict NES** (95% CI 96.67%–97.97%, median **97.87%**, range 92.90%–99.38%), **97.06% strict word F1** (95% CI 96.10%–97.82%), **98.43% chrF**, and **2.75% CER**. [Aggregate data](ext-e23-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 31/31 | **97.35%** (96.67%–97.97%) | **97.06%** (96.10%–97.82%) | 98.43% | 2.75% |

## Measurement card

- **Truth and selection:** All 31 frozen E23 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 23d75d01f9df93428c5e6b5b58b22460d8b79f604343d603e4fa622c6135ce25`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 31 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 31 OCR requests (0 cached reused, 31 new, 0 transport retries, 0 image-read retries, median 35.93s/page, 33,924 output tokens; quota checks: 2, delta: weekly -0.1%, 5h -0.2%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
