# Gemini Helium Low on Early 20th century (1915) Arabic Printed Arabic book (E6)

20261219 · E6 · Arabic (`Arab`) · Early 20th century (1915) · Printed Arabic book (30 pages)

Gemini Helium Low returned parseable text on **30/30** frozen E6 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **95.65% strict NES** (95% CI 95.12%–96.18%, median **95.78%**, range 92.92%–97.83%), **83.65% strict word F1** (95% CI 81.27%–86.05%), **87.61% chrF**, and **4.38% CER**. [Aggregate data](ext-e6-helium-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini Helium (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 30/30 | **95.65%** (95.12%–96.18%) | **83.65%** (81.27%–86.05%) | 87.61% | 4.38% |

## Measurement card

- **Truth and selection:** All 30 frozen E6 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 9e5232e6041a8805cd0e89494249c3bd3005a2b9fe4e337f3107738668112518`).
- **Reader and prompt:** Exact `gemini-helium-low` via `agy-subscription` (`image_reads == 1` verified on all 30 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 30 OCR requests (0 cached reused, 30 new, 0 transport retries, 0 image-read retries, median 23.35s/page, 40,596 output tokens; quota checks: 2, delta: weekly -0.3%, 5h -2.4%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
