# Gemini 4 Hydrogen Low on 1922 Javanese Printed books (N25)

20261219 · N25 · Javanese (`Java`) · 1922 · Printed books (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N25 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **5.06% strict NES** (95% CI 3.68%–6.53%, median **4.36%**, range 0.00%–13.43%), **0.25% strict word F1** (95% CI 0.00%–0.66%), **4.05% chrF**, and **99.51% CER**. [Aggregate data](ext-n25-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **5.06%** (3.68%–6.53%) | **0.25%** (0.00%–0.66%) | 4.05% | 99.51% |

## Measurement card

- **Truth and selection:** All 40 frozen N25 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 1ff08186bf0ab91849111b9242e129d55edfc9bf0929d924486ddb7c57b0fd39`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 16.19s/page, 50,845 output tokens; quota checks: 2, delta: weekly -0.6%, 5h -0.9%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
