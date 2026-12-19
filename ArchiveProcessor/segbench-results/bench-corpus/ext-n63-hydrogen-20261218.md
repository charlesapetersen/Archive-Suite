# Gemini 4 Hydrogen Low on 1208–1499 CE (medieval notarial charters on parchment) Medieval Latin / Medieval Catalan Medieval parchment notarial charter (Testament, 1220) (N63)

20261218 · N63 · Medieval Latin / Medieval Catalan (`Latn`) · 1208–1499 CE (medieval notarial charters on parchment) · Medieval parchment notarial charter (Testament, 1220) (28 pages)

Gemini 4 Hydrogen Low returned parseable text on **28/28** frozen N63 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **69.60% strict NES** (95% CI 60.94%–77.01%, median **77.20%**, range 5.22%–90.35%), **52.68% strict word F1** (95% CI 44.12%–61.24%), **53.70% chrF**, and **30.53% CER**. [Aggregate data](ext-n63-hydrogen-20261218.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 28/28 | **69.60%** (60.94%–77.01%) | **52.68%** (44.12%–61.24%) | 53.70% | 30.53% |

## Measurement card

- **Truth and selection:** All 28 frozen N63 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 96a9f6d16a9238121d22e3499e49f7c69e26e48bf02e6bae9beb8d68dce1f702`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 28 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 28 OCR requests (0 cached reused, 28 new, 0 transport retries, 0 image-read retries, median 56.12s/page, 85,698 output tokens; quota checks: 2, delta: weekly -0.3%, 5h -0.9%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
