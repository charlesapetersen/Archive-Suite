# Gemini 4 Hydrogen Low on 20th century (1896–1984 French archival typescripts) French 20th-century French literary typescript (prose poems, Gallica BnF) (E24)

20261219 · E24 · French (`Latn`) · 20th century (1896–1984 French archival typescripts) · 20th-century French literary typescript (prose poems, Gallica BnF) (28 pages)

Gemini 4 Hydrogen Low returned parseable text on **28/28** frozen E24 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **93.48% strict NES** (95% CI 90.63%–96.09%, median **97.30%**, range 77.27%–99.52%), **97.68% strict word F1** (95% CI 96.99%–98.31%), **96.88% chrF**, and **6.62% CER**. [Aggregate data](ext-e24-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 28/28 | **93.48%** (90.63%–96.09%) | **97.68%** (96.99%–98.31%) | 96.88% | 6.62% |

## Measurement card

- **Truth and selection:** All 28 frozen E24 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 66ef55003c75818f9cc21a2dbea747fbd9aa688b3c29799fe5e728e513dd2a5a`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 28 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 28 OCR requests (0 cached reused, 28 new, 0 transport retries, 0 image-read retries, median 22.35s/page, 22,676 output tokens; quota checks: 2, delta: weekly -0.5%, 5h -2.2%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
