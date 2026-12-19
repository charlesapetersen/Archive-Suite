# Gemini 4 Hydrogen Low on 1900_present Italian 20th-century Italian archival typescript memoir (WWII Libya, Camillo Vittorino Facchinetti) (E25)

20261219 · E25 · Italian (`Latn`) · 1900_present · 20th-century Italian archival typescript memoir (WWII Libya, Camillo Vittorino Facchinetti) (20 pages)

Gemini 4 Hydrogen Low returned parseable text on **20/20** frozen E25 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **97.80% strict NES** (95% CI 97.29%–98.26%, median **98.32%**, range 95.39%–98.92%), **97.44% strict word F1** (95% CI 96.94%–97.92%), **96.01% chrF**, and **2.21% CER**. [Aggregate data](ext-e25-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 20/20 | **97.80%** (97.29%–98.26%) | **97.44%** (96.94%–97.92%) | 96.01% | 2.21% |

## Measurement card

- **Truth and selection:** All 20 frozen E25 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 73f59f0f916f268922ff3956b36a949e33bf9e40019ea1b09e30b44adbc3a151`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 20 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 20 OCR requests (0 cached reused, 20 new, 0 transport retries, 0 image-read retries, median 26.19s/page, 34,690 output tokens; quota checks: 2, delta: weekly -0.5%, 5h -2.2%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
