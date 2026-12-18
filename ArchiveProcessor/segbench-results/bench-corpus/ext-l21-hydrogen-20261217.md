# Gemini 4 Hydrogen Low on 1827–1832 English Handwritten correspondence (L21)

20261217 · L21 · English (`Latin`) · 1827–1832 · Handwritten correspondence (40 pages)

Gemini 4 Hydrogen Low returned parseable text on **21/40** frozen L21 pages using `n7_sol.L21_PROMPT` (`16d15b55…`), scoring **48.18% strict NES** (95% CI 33.81%–62.55%, median **64.72%**, range 0.00%–98.92%), **49.34% strict word F1** (95% CI 35.04%–63.61%), **47.06% chrF**, and **51.91% CER**. [Aggregate data](ext-l21-hydrogen-20261217.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | L21 prompt (matched to GPT-6.2 Sol), low effort | 21/40 | **48.18%** (33.81%–62.55%) | **49.34%** (35.04%–63.61%) | 47.06% | 51.91% |

## Measurement card

- **Truth and selection:** All 40 frozen L21 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: b776323803736b3c740790a75276ebbc7d47888ac46583a5d573d7c971ecc1f2`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 40 receipts), using `n7_sol.L21_PROMPT` (`prompt_sha256: 16d15b55fe7cf06298a194d30d62ab97e35583ef46de6828821e84353a2ecfa8`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 40 OCR requests (0 cached reused, 40 new, 0 transport retries, 0 image-read retries, median 20.58s/page, 56,489 output tokens; quota checks: 2, delta: weekly -0.4%, 5h -0.9%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
