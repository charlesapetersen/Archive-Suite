# Gemini 4 Hydrogen Low on 1848–1853 (mid-19th-c. Dutch printed books and periodicals) Dutch Printed science periodical (E27)

20261219 · E27 · Dutch (`Latn`) · 1848–1853 (mid-19th-c. Dutch printed books and periodicals) · Printed science periodical (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **38/40** frozen E27 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **92.40% strict NES** (95% CI 85.05%–97.46%, median **96.67%**, range 0.00%–99.56%), **90.76% strict word F1** (95% CI 83.54%–95.84%), **93.15% chrF**, and **7.68% CER**. [Aggregate data](ext-e27-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 38/40 | **92.40%** (85.05%–97.46%) | **90.76%** (83.54%–95.84%) | 93.15% | 7.68% |

## Measurement card

- **Truth and selection:** All 40 frozen E27 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: c10aa2e36b10bccb2bd0bfa134c0c4616fe3213f997a01458099bcb97e35080d`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 19.48s/page, 43,568 output tokens; quota checks: 2, delta: weekly -1.0%, 5h -4.0%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
