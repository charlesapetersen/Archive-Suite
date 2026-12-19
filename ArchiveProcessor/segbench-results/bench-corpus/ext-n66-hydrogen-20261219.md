# Gemini 4 Hydrogen Low on 1891–1945 (historical printed Romanian books) Romanian Historical printed Romanian book (literary criticism, 1891) (N66)

20261219 · N66 · Romanian (`Latn`) · 1891–1945 (historical printed Romanian books) · Historical printed Romanian book (literary criticism, 1891) (38 pages)

Gemini 4 Hydrogen Low returned parseable text on **38/38** frozen N66 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **96.56% strict NES** (95% CI 95.86%–97.23%, median **96.81%**, range 90.59%–99.63%), **88.33% strict word F1** (95% CI 86.42%–90.26%), **93.28% chrF**, and **3.55% CER**. [Aggregate data](ext-n66-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 38/38 | **96.56%** (95.86%–97.23%) | **88.33%** (86.42%–90.26%) | 93.28% | 3.55% |

## Measurement card

- **Truth and selection:** All 38 frozen N66 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 720e2fb074e7c8c8a0d9da142d90ad8e987cd8a608094e78efe27ac056a3e997`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 38 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 38 OCR requests (0 cached reused, 38 new, 0 transport retries, 0 image-read retries, median 25.30s/page, 56,109 output tokens; quota checks: 2, delta: weekly -1.0%, 5h -4.0%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
