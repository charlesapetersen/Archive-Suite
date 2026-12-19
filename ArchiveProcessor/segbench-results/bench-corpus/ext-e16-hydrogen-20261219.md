# Gemini 4 Hydrogen Low on 1960–1965 Indonesian Newspaper articles (E16)

20261219 · E16 · Indonesian (`Latn`) · 1960–1965 · Newspaper articles (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **40/40** frozen E16 pages using `n7_sol.E16_PROMPT` (`5949c335…`), scoring **32.68% strict NES** (95% CI 30.66%–34.73%, median **31.46%**, range 22.92%–48.06%), **79.70% strict word F1** (95% CI 76.84%–82.41%), **84.77% chrF**, and **75.40% CER**. [Aggregate data](ext-e16-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | E16 prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **32.68%** (30.66%–34.73%) | **79.70%** (76.84%–82.41%) | 84.77% | 75.40% |

## Measurement card

- **Truth and selection:** All 40 frozen E16 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 75f5026697d85d7067ba72e8d82d0ae02d28cb5a5b070bbed1cc0957c5109cd9`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `n7_sol.E16_PROMPT` (`prompt_sha256: 5949c3358eb69d1167cd4d07450911771353a1e0b9875299c4e89561a978bb45`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 42 OCR requests (0 cached reused, 0 new, 2 transport retries, 0 image-read retries, median 68.44s/page, 351,747 output tokens; quota checks: 0, delta: offline/cached); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
