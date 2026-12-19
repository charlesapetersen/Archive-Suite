# Gemini 4 Hydrogen Low on 19th–early 20th c. (Vietnamese Hán-Nôm woodblock imprints; VNPF range 1667–1957) Vietnamese (Chữ Nôm) / Literary Chinese Historical Vietnamese Hán-Nôm woodblock imprint (vertical RTL columns) (N65)

20261219 · N65 · Vietnamese (Chữ Nôm) / Literary Chinese (`Hani`) · 19th–early 20th c. (Vietnamese Hán-Nôm woodblock imprints; VNPF range 1667–1957) · Historical Vietnamese Hán-Nôm woodblock imprint (vertical RTL columns) (21 pages)

Gemini 4 Hydrogen Low returned parseable text on **21/21** frozen N65 pages using `ocr_panel.PROMPT` (`2ab7ab03…`), scoring **60.23% strict NES** (95% CI 47.65%–72.44%, median **76.96%**, range 12.63%–95.22%), **79.21% strict word F1** (95% CI 74.21%–84.14%), **48.45% chrF**, and **46.87% CER**. [Aggregate data](ext-n65-hydrogen-20261219.json).

| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 21/21 | **60.23%** (47.65%–72.44%) | **79.21%** (74.21%–84.14%) | 48.45% | 46.87% |

## Measurement card

- **Truth and selection:** All 21 frozen N65 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 09fe9c352b647f7ce2800ee1322e02fb830604e67cd6b6cfa516aa2dc3dc10f7`).
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via `agy-subscription` (`image_reads == 1` verified on all 21 receipts), using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). 95% intervals use 10,000 bootstrap samples (seed 52).
- **Collection and spend:** 21 OCR requests (0 cached reused, 21 new, 0 transport retries, 0 image-read retries, median 31.13s/page, 21,380 output tokens; quota checks: 2, delta: weekly -0.1%, 5h -0.4%); API spend **$0.0000**, 0 Colab CU, 0 Mac heavy lock.
