# Gemini 4 Hydrogen Low on Early Modern (17th century, 1675 CE) Newar (Nepal Bhasa) Handwritten pothi manuscript (Pracalit / Newa) (N75)

20261219 · N75 · Newar (Nepal Bhasa) (`Newa`) · Early Modern (17th century, 1675 CE) · Handwritten pothi manuscript (Pracalit / Newa) (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N75 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **1.78% strict NES** (95% CI 1.63%–1.93%, median **1.89%**, range 0.88%–2.71%), **0.00% strict word F1** (95% CI 0.00%–0.00%), **0.00% chrF**, and **112.64% CER**. [Aggregate data](ext-n75-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **1.78%** (1.63%–1.93%) | **0.00%** (0.00%–0.00%) | 0.00% | 112.64% |

## Measurement card

- **Truth and selection:** All 40 frozen N75 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 02238fe001d039eb5bebd4164013e9eafaac85c4b05445e14724d9110cd67850`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 19.01s/page, 29,739 output tokens; quota checks: 2, delta: weekly -0.2%, 5h -0.8%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
