# Gemini 4 Hydrogen Low on 1945–1946 (postwar Hungarian archival typescripts) Hungarian Typewritten Hungarian survivor-testimony protocol (DEGOB, 1945–1946) (L39)

20261218 · L39 · Hungarian (`Latn`) · 1945–1946 (postwar Hungarian archival typescripts) · Typewritten Hungarian survivor-testimony protocol (DEGOB, 1945–1946) (30 pages)

Gemini 4 Hydrogen Low returned parseable text on **29/30** frozen L39 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **87.91% strict NES** (95% CI 80.60%–93.03%, median **93.59%**, range 0.00%–99.31%), **84.20% strict word F1** (95% CI 77.62%–88.35%), **90.27% chrF**, and **13.58% CER**. [Aggregate data](ext-l39-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 29/30 | **87.91%** (80.60%–93.03%) | **84.20%** (77.62%–88.35%) | 90.27% | 13.58% |

## Measurement card

- **Truth and selection:** All 30 frozen L39 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: c7ec3347de3e5fcf138029bb0e60a67d7f3ca3c43254ee2e75b9d20086c7ad0a`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 30 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 34 OCR requests (0 cached reused, 34 new, 4 transport retries, 0 image-read retries, median 35.38s/page, 66,177 output tokens; quota checks: 2, delta: weekly -0.7%, 5h -0.9%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
