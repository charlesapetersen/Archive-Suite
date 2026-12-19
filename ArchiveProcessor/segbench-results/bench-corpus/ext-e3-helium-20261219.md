# Gemini Helium Low on 1963 English Degraded government typescripts (E3)

20261219 · E3 · English (`Latn`) · 1963 · Degraded government typescripts (40 pages)

Gemini Helium Low returned parseable text on **40/40** frozen E3 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **95.72% strict NES** (95% CI 93.10%–97.77%, median **98.38%**, range 60.62%–100.00%), **97.75% strict word F1** (95% CI 97.18%–98.28%), **97.23% chrF**, and **4.32% CER**. [Aggregate data](ext-e3-helium-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini Helium (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **95.72%** (93.10%–97.77%) | **97.75%** (97.18%–98.28%) | 97.23% | 4.32% |

## Measurement card

- **Truth and selection:** All 40 frozen E3 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 853d4935e8f7bea8f0db684b51d6ab43706a1cab6488a065ad905e7c5a9feb66`).
- **Reader and prompt:** Exact `gemini-helium-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 33.67s/page, 38,688 output tokens; quota checks: 2, delta: weekly -0.3%, 5h -2.4%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
