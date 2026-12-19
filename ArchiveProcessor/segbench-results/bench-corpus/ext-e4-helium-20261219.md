# Gemini Helium Low on 1904 French Printed novel (E4)

20261219 · E4 · French (`Latn`) · 1904 · Printed novel (35 pages)

Gemini Helium Low returned parseable text on **35/35** frozen E4 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **98.38% strict NES** (95% CI 97.83%–98.86%, median **99.05%**, range 94.46%–99.85%), **92.81% strict word F1** (95% CI 90.52%–94.86%), **96.15% chrF**, and **1.64% CER**. [Aggregate data](ext-e4-helium-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini Helium (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 35/35 | **98.38%** (97.83%–98.86%) | **92.81%** (90.52%–94.86%) | 96.15% | 1.64% |

## Measurement card

- **Truth and selection:** All 35 frozen E4 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 4e1490ac5af49b38086d4cde045d3eb7c5baa1ff4081863deaf4c703b195ae0a`).
- **Reader and prompt:** Exact `gemini-helium-low` via `agy-subscription` (`image_reads == 1` verified on all 35 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 5 transport retries, 0 image-read retries, median 29.54s/page, 43,862 output tokens; quota checks: 2, delta: weekly -0.3%, 5h -2.4%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
