# Gemini 4 Hydrogen Low on 1514–1537 (16th-century Upper-Rhine Neo-Latin humanist print) Latin Early-modern Neo-Latin humanist letterpress print (Matthias Schürer, Strasbourg, 1514) (L45)

20261219 · L45 · Latin (`Latn`) · 1514–1537 (16th-century Upper-Rhine Neo-Latin humanist print) · Early-modern Neo-Latin humanist letterpress print (Matthias Schürer, Strasbourg, 1514) (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen L45 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **94.61% strict NES** (95% CI 93.57%–95.56%, median **95.52%**, range 83.69%–99.74%), **82.46% strict word F1** (95% CI 77.63%–86.46%), **91.23% chrF**, and **5.59% CER**. [Aggregate data](ext-l45-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **94.61%** (93.57%–95.56%) | **82.46%** (77.63%–86.46%) | 91.23% | 5.59% |

## Measurement card

- **Truth and selection:** All 40 frozen L45 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 7446c80f6d3bc8b583206a14bf87c75e456184647857270399595a21451588bb`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (6 cached reused, 34 new, 0 transport retries, 0 image-read retries, median 21.36s/page, 49,820 output tokens; quota checks: 2, delta: weekly -1.0%, 5h -4.0%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
