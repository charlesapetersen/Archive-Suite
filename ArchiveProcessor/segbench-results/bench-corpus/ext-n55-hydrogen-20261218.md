# Gemini 4 Hydrogen Low on 17th century (1640–1675) Hebrew Early modern cursive Hebrew communal minute book (pinkas) (N55)

20261218 · N55 · Hebrew (`Hebr`) · 17th century (1640–1675) · Early modern cursive Hebrew communal minute book (pinkas) (22 pages)

Gemini 4 Hydrogen Low returned parseable text on **21/22** frozen N55 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **41.67% strict NES** (95% CI 30.18%–52.71%, median **48.17%**, range 0.00%–74.88%), **29.54% strict word F1** (95% CI 21.06%–37.84%), **32.14% chrF**, and **61.35% CER**. [Aggregate data](ext-n55-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 21/22 | **41.67%** (30.18%–52.71%) | **29.54%** (21.06%–37.84%) | 32.14% | 61.35% |

## Measurement card

- **Truth and selection:** All 22 frozen N55 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 5f923690787000d9090fb7731a3d6ef1519d973fb58b1658b27830a4df8fcb8f`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 22 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 22 OCR requests (0 cached reused, 22 new, 0 transport retries, 0 image-read retries, median 20.82s/page, 46,230 output tokens; quota checks: 2, delta: weekly -0.1%, 5h -0.2%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
