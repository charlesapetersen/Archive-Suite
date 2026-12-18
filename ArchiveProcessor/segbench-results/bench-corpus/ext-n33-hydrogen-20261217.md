# Gemini 4 Hydrogen Low on 1896 Hindustani Book print (N33)

20261217 · N33 · Hindustani (`Guru`) · 1896 · Book print (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen N33 pages using `n7_sol.N33_PROMPT` (`cf792b14…`), scoring **97.52% strict NES** (95% CI 97.05%–97.93%, median **97.64%**, range 92.05%–99.43%), **92.46% strict word F1** (95% CI 90.94%–93.75%), **96.07% chrF**, and **2.48% CER**. [Aggregate data](ext-n33-hydrogen-20261217.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | N33 prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **97.52%** (97.05%–97.93%) | **92.46%** (90.94%–93.75%) | 96.07% | 2.48% |

## Measurement card

- **Truth and selection:** All 40 frozen N33 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 475f6994cc18dec777165637e588788addc7d6878c5a8f6019c8086f9dd66156`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `n7_sol.N33_PROMPT` (`prompt_sha256: cf792b141db9fea53b09064a81c66b6ffe53dcc9b66b761042c5695a21f30315`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 15.45s/page, 59,131 output tokens; quota checks: 2, delta: weekly -0.2%, 5h -1.0%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
