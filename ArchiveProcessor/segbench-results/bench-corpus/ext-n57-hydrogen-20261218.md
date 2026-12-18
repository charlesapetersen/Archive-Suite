# Gemini 4 Hydrogen Low on 3rd century BCE (c. 260–240 BCE) Ancient Greek Documentary Greek papyrus (Ptolemaic Egypt) (N57)

20261218 · N57 · Ancient Greek (`Grek`) · 3rd century BCE (c. 260–240 BCE) · Documentary Greek papyrus (Ptolemaic Egypt) (21 pages)

Gemini 4 Hydrogen Low returned parseable text on **21/21** frozen N57 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **11.20% strict NES** (95% CI 5.57%–18.85%, median **5.76%**, range 1.64%–69.50%), **8.56% strict word F1** (95% CI 5.53%–12.08%), **6.31% chrF**, and **150.70% CER**. [Aggregate data](ext-n57-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 21/21 | **11.20%** (5.57%–18.85%) | **8.56%** (5.53%–12.08%) | 6.31% | 150.70% |

## Measurement card

- **Truth and selection:** All 21 frozen N57 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 46586a48bc1812cbc1ab26a2f1b255c48d43dbf4379a463067239227c4bc7ecd`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 21 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 21 OCR requests (0 cached reused, 21 new, 0 transport retries, 0 image-read retries, median 14.69s/page, 17,260 output tokens; quota checks: 2, delta: weekly -0.1%, 5h -0.5%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
