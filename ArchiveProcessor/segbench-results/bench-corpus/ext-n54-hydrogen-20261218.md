# Gemini 4 Hydrogen Low on 19th century (1837) Malay (Jawi) Jawi book in a calligraphic hand (N54)

20261218 · N54 · Malay (Jawi) (`Arab`) · 19th century (1837) · Jawi book in a calligraphic hand (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N54 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **65.65% strict NES** (95% CI 64.72%–66.62%, median **65.48%**, range 59.17%–74.90%), **38.81% strict word F1** (95% CI 35.26%–42.64%), **54.15% chrF**, and **44.49% CER**. [Aggregate data](ext-n54-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **65.65%** (64.72%–66.62%) | **38.81%** (35.26%–42.64%) | 54.15% | 44.49% |

## Measurement card

- **Truth and selection:** All 40 frozen N54 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: c0fb7717833baabbf9acd029b4829fabc613a274bdd48226b34582535e4802a7`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 14.44s/page, 50,026 output tokens; quota checks: 2, delta: weekly +0.4%, 5h -0.2%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
