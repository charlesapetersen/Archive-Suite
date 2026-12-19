# Gemini 4 Hydrogen Low on 18th–19th century (1755–1845) Dutch Handwritten colonial archival manuscript (L42)

20261218 · L42 · Dutch (`Latn`) · 18th–19th century (1755–1845) · Handwritten colonial archival manuscript (32 pages)

Gemini 4 Hydrogen Low returned parseable text on **32/32** frozen L42 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **85.82% strict NES** (95% CI 80.55%–90.25%, median **89.44%**, range 37.08%–99.45%), **88.52% strict word F1** (95% CI 85.79%–91.00%), **84.85% chrF**, and **14.24% CER**. [Aggregate data](ext-l42-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 32/32 | **85.82%** (80.55%–90.25%) | **88.52%** (85.79%–91.00%) | 84.85% | 14.24% |

## Measurement card

- **Truth and selection:** All 32 frozen L42 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 378939a0856b71aab934c981e2a48f1ce0d768b063770ff98213c4da646b9b6a`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 32 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 32 OCR requests (0 cached reused, 32 new, 0 transport retries, 0 image-read retries, median 23.50s/page, 53,620 output tokens; quota checks: 2, delta: weekly -0.1%, 5h -0.2%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
