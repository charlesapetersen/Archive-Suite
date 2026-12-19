# Gemini 4 Hydrogen Low on 1919–1935 (archival Ukrainian pen-and-ink and mixed documents) Ukrainian Archival Ukrainian mixed typed/printed and handwritten document (ЦДАВО, 1919–1935) (N60)

20261218 · N60 · Ukrainian (`Cyrl`) · 1919–1935 (archival Ukrainian pen-and-ink and mixed documents) · Archival Ukrainian mixed typed/printed and handwritten document (ЦДАВО, 1919–1935) (21 pages)

Gemini 4 Hydrogen Low returned parseable text on **20/21** frozen N60 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **88.10% strict NES** (95% CI 77.85%–94.91%, median **94.91%**, range 0.00%–99.41%), **87.02% strict word F1** (95% CI 77.19%–93.15%), **89.10% chrF**, and **12.27% CER**. [Aggregate data](ext-n60-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 20/21 | **88.10%** (77.85%–94.91%) | **87.02%** (77.19%–93.15%) | 89.10% | 12.27% |

## Measurement card

- **Truth and selection:** All 21 frozen N60 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 14e2e6bd064ea97d9e7a84ae30d7d1e641ce177b27e2b0ff8385c01bb489695f`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 21 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 21 OCR requests (0 cached reused, 21 new, 0 transport retries, 0 image-read retries, median 22.59s/page, 23,389 output tokens; quota checks: 2, delta: weekly -0.2%, 5h +23.3%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
