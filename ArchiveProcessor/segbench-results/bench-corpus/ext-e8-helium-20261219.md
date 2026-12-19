# Gemini Helium Low on 1899 Greek Polytonic printed short stories (E8)

20261219 · E8 · Greek (`Grek`) · 1899 · Polytonic printed short stories (35 pages)

Gemini Helium Low returned parseable text on **35/35** frozen E8 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **97.41% strict NES** (95% CI 96.86%–97.94%, median **97.49%**, range 92.88%–99.77%), **94.46% strict word F1** (95% CI 93.46%–95.42%), **96.36% chrF**, and **2.67% CER**. [Aggregate data](ext-e8-helium-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini Helium (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 35/35 | **97.41%** (96.86%–97.94%) | **94.46%** (93.46%–95.42%) | 96.36% | 2.67% |

## Measurement card

- **Truth and selection:** All 35 frozen E8 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 8505443bf3e7f3e2638453536db7bfd735dc6a2848232e139672e8e4a345348c`).
- **Reader and prompt:** Exact `gemini-helium-low` via `agy-subscription` (`image_reads == 1` verified on all 35 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 35 OCR requests (0 cached reused, 35 new, 0 transport retries, 0 image-read retries, median 24.30s/page, 47,463 output tokens; quota checks: 0, delta: offline/cached); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
