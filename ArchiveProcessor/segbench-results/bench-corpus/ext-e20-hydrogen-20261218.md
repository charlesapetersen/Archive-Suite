# Gemini 4 Hydrogen Low on 1938–1946 (WWII & postwar German archival typescripts) German Typewritten German archival report (BeGrenzte Flucht, 1938) (E20)

20261218 · E20 · German (`Latn`) · 1938–1946 (WWII & postwar German archival typescripts) · Typewritten German archival report (BeGrenzte Flucht, 1938) (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen E20 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **96.87% strict NES** (95% CI 95.44%–98.06%, median **98.51%**, range 82.57%–99.74%), **95.39% strict word F1** (95% CI 94.47%–96.25%), **97.66% chrF**, and **3.41% CER**. [Aggregate data](ext-e20-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **96.87%** (95.44%–98.06%) | **95.39%** (94.47%–96.25%) | 97.66% | 3.41% |

## Measurement card

- **Truth and selection:** All 40 frozen E20 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 4ab0ec0bbd38c0e763b9a7bc443c4df076fae31180f91fb44fc31b0da78a73e3`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 43.07s/page, 65,652 output tokens; quota checks: 2, delta: weekly -0.5%, 5h -0.1%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
