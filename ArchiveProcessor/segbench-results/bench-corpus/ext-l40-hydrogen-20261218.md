# Gemini 4 Hydrogen Low on 1941–1944 (WWII Danish diplomatic archival typescripts) Danish Typewritten Danish diplomatic report/despatch (1941–1944) (L40)

20261218 · L40 · Danish (`Latn`) · 1941–1944 (WWII Danish diplomatic archival typescripts) · Typewritten Danish diplomatic report/despatch (1941–1944) (32 pages)

Gemini 4 Hydrogen Low returned parseable text on **32/32** frozen L40 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **96.29% strict NES** (95% CI 94.00%–98.03%, median **98.73%**, range 69.31%–99.93%), **96.30% strict word F1** (95% CI 94.83%–97.42%), **98.13% chrF**, and **4.34% CER**. [Aggregate data](ext-l40-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 32/32 | **96.29%** (94.00%–98.03%) | **96.30%** (94.83%–97.42%) | 98.13% | 4.34% |

## Measurement card

- **Truth and selection:** All 32 frozen L40 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 906eacdf59a6762775c96aa13e403d8e501608f7a8c75083effaaadf5b1f8839`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 32 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 32 OCR requests (0 cached reused, 32 new, 0 transport retries, 0 image-read retries, median 20.74s/page, 45,468 output tokens; quota checks: 2, delta: weekly -0.2%, 5h +23.3%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
