# Gemini Helium Low on 19th century (1893) Russian Pre-reform printed book (E7)

20261219 · E7 · Russian (`Cyrl`) · 19th century (1893) · Pre-reform printed book (33 pages)

Gemini Helium Low returned parseable text on **33/33** frozen E7 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **97.11% strict NES** (95% CI 96.23%–97.62%, median **97.56%**, range 84.64%–98.72%), **92.70% strict word F1** (95% CI 91.97%–93.40%), **97.77% chrF**, and **3.03% CER**. [Aggregate data](ext-e7-helium-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini Helium (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 33/33 | **97.11%** (96.23%–97.62%) | **92.70%** (91.97%–93.40%) | 97.77% | 3.03% |

## Measurement card

- **Truth and selection:** All 33 frozen E7 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: d05439953763f9a5df5a41920d80b7dc412428ffb420bdb339f2f4e9653ab1fb`).
- **Reader and prompt:** Exact `gemini-helium-low` via `agy-subscription` (`image_reads == 1` verified on all 33 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 33 OCR requests (0 cached reused, 33 new, 0 transport retries, 0 image-read retries, median 32.27s/page, 49,857 output tokens; quota checks: 0, delta: offline/cached); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
