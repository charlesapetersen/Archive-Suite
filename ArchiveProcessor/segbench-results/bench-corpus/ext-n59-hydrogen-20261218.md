# Gemini 4 Hydrogen Low on Medieval (11th–13th century) Arabic Handwritten documentary manuscript (N59)

20261218 · N59 · Arabic (`Arab`) · Medieval (11th–13th century) · Handwritten documentary manuscript (21 pages)

Gemini 4 Hydrogen Low returned parseable text on **21/21** frozen N59 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **31.27% strict NES** (95% CI 18.43%–44.68%, median **20.74%**, range 0.48%–92.14%), **23.39% strict word F1** (95% CI 12.77%–34.70%), **25.35% chrF**, and **70.29% CER**. [Aggregate data](ext-n59-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 21/21 | **31.27%** (18.43%–44.68%) | **23.39%** (12.77%–34.70%) | 25.35% | 70.29% |

## Measurement card

- **Truth and selection:** All 21 frozen N59 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 2b10c2f285483e94e122403439b07ce6b08133d0cd8e0381e1763d73df2d8253`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 21 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 21 OCR requests (0 cached reused, 21 new, 0 transport retries, 0 image-read retries, median 22.70s/page, 14,445 output tokens; quota checks: 2, delta: weekly -0.2%, 5h +23.3%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
