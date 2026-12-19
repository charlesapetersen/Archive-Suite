# Gemini 4 Hydrogen Low on Medieval (15th century) Classical Ethiopic (Geʾez) Handwritten parchment manuscript (N67)

20261219 · N67 · Classical Ethiopic (Geʾez) (`Ethi`) · Medieval (15th century) · Handwritten parchment manuscript (20 pages)

Gemini 4 Hydrogen Low returned parseable text on **20/20** frozen N67 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **93.55% strict NES** (95% CI 92.53%–94.44%, median **93.59%**, range 86.57%–96.61%), **49.90% strict word F1** (95% CI 42.38%–57.52%), **83.07% chrF**, and **6.55% CER**. [Aggregate data](ext-n67-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 20/20 | **93.55%** (92.53%–94.44%) | **49.90%** (42.38%–57.52%) | 83.07% | 6.55% |

## Measurement card

- **Truth and selection:** All 20 frozen N67 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 00520caa0d7c86873ba2b956402f985cae6118f4a04939a7ef00a7bc3316cc04`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 20 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 20 OCR requests (0 cached reused, 20 new, 0 transport retries, 0 image-read retries, median 35.30s/page, 35,174 output tokens; quota checks: 2, delta: weekly -0.1%, 5h -0.4%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
