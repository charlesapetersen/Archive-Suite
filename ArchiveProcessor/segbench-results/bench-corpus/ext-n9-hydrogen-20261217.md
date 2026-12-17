# Gemini 4 Hydrogen Low on c. 1897–1923 Korean historical print (N9)

December 17, 2026 PT · N9 · Korea (c. 1897–1923, four validated Korean Wikisource print editions)

Gemini 4 Hydrogen Low returned parseable Hangul/Hanja text (`Kore`) on all **40/40** rebuilt N9 pages using **GPT-6.2 Sol's exact generic panel prompt** (`ocr_panel.PROMPT`, `2ab7ab03…`), scoring **64.56% strict NES** (95% CI 59.32%–69.92%, median **64.89%**, range 28.91%–94.73%) and **88.96% strict word F1** (95% CI 86.70%–91.12%) with **45.50% CER**. Under the exact same prompt and images, Hydrogen trails GPT-6.2 Sol by **-9.08 pp strict NES** (95% CI -12.45 to -5.90, `p = 0.0001`; 7 wins, 30 losses, 3 ties) and **-2.96 pp strict word F1** (95% CI -4.30 to -1.61, `p = 0.0002`; 9 wins, 29 losses, 2 ties), while still leading PaddleOCR-VL 1.6 by +33.80 pp NES and Apple Vision by +62.38 pp NES. Rescoring reused the 40 verified cached `gemini-4-hydrogen-low` Antigravity-subscription receipts from `wave4-hydrogen` (matching `ext-clean-print-b3.md`'s cached-receipt protocol for Sol and Apple Vision): **$0 API spend, 0 new subscription requests, 0 Colab compute units, and zero Mac-heavy-lock acquisitions**.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | Setting | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | --- | ---: | ---: | ---: | ---: |
| GPT-6.2 Sol (Codex subscription) | Panel prompt, low effort | 40/40 | **73.64%** (69.40%–78.05%) | **91.91%** (90.52%–93.25%) | — |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **64.56%** (59.32%–69.92%) | **88.96%** (86.70%–91.12%) | **45.50%** |
| PaddleOCR-VL 1.6 bf16 (Mac, MLX) | Card prompt `OCR:`, temperature 0 | 17/40 | 30.76% (19.33%–42.64%) | 34.76% (22.39%–47.67%) | — |
| Apple Vision | Korean `ko-KR` (macOS 27.2.1) | 34/40 | 2.18% (1.50%–2.87%) | 9.00% (4.99%–13.50%) | — |
| Apple Vision | Automatic language (macOS 27.2.1) | 33/40 | 2.06% (1.38%–2.74%) | 8.60% (4.81%–12.81%) | — |

## Paired comparison & per-edition breakdown

- **Matched-prompt paired comparison vs GPT-6.2 Sol (`n = 40`, bootstrap seed 52, 10,000 samples; 10,000 sign-flip permutations; recomputed Sol means verified within `1e-12` of [`ext-clean-print-b3.json`](ext-clean-print-b3.json)):**
  - **Strict NES:** Hydrogen minus Sol = **-9.08 pp** (95% CI -12.45 to -5.90, `p = 0.0001`; 7 wins, 30 losses, 3 ties).
  - **Strict word F1:** Hydrogen minus Sol = **-2.96 pp** (95% CI -4.30 to -1.61, `p = 0.0002`; 9 wins, 29 losses, 2 ties).
- **Per-edition breakdown (10 pages each):**
  - *Bulsanghan dongmu* (1923 printed translated novella, `friend`): Hydrogen **87.61%** NES / **95.04%** word F1 vs Sol 93.04% / 95.24% (-5.43 pp NES, -0.19 pp word F1).
  - *Gugeo dokbon* vol. 2 (1909 printed elementary reader, `reader`): Hydrogen **68.51%** NES / **90.91%** word F1 vs Sol 74.19% / 91.23% (-5.68 pp NES, -0.32 pp word F1).
  - *Gyemongpyeon eonhae* (1913 woodblock book spread, `kyemong`): Hydrogen **52.94%** NES / **79.06%** word F1 vs Sol 66.30% / 86.76% (-13.36 pp NES, -7.70 pp word F1).
  - *Diguryangnon* (c. 1897 wooden movable-type geography textbook, `geography`): Hydrogen **49.17%** NES / **90.81%** word F1 vs Sol 61.04% / 94.43% (-11.86 pp NES, -3.61 pp word F1).
- **Page-level distribution & error modes:** Lowest page is `geography-012` (**28.91%** NES / 90.55% word F1 vs Sol 59.79% / 97.36%); highest is `friend-030` (**94.73%** NES / 96.72% word F1 vs Sol 93.47% / 95.94%). Only `2/40` pages reach ≥90% strict NES (`11/40` ≥80%). Hydrogen emitted `13,190` non-whitespace characters vs `13,114` reference characters (`+0.58%`). Two structural factors explain the wide gap between high word F1 (**88.96%**) and lower strict NES (**64.56%**):
  1. **Archaic Hangul jamo modernization:** The four editions preserve historical Hangul (`U+1100–U+11FF`, including *araea* `ㆍ` and archaic consonant clusters; `2,297` archaic jamo across the 40 reference pages), whereas Hydrogen emits only `765` archaic jamo (0/198 on `friend`, 385/1,354 on `kyemong`), normalizing archaic forms to modern Hangul.
  2. **Vertical right-to-left column order & scan watermarks:** On the vertical woodblock and movable-type spreads (`kyemong`, `geography`), order-free character-bag F1 (`67.57%` / `74.70%`) and word F1 (`79.06%` / `90.81%`) stay far above sequence NES (`52.94%` / `49.17%`), reflecting column/gloss ordering errors. In addition, Hydrogen faithfully transcribed the facsimile's English `Copyright (c) ...` watermark on all `10/10` `kyemong` pages and emitted `15` `[illegible]` markers across `7` `geography` pages (accounting for all `17` pages with ASCII Latin characters).

GPT-6.2 Sol remains `best_cloud` on N9 historical Korean print (**73.64%** NES / **91.91%** word F1), ahead of Gemini 4 Hydrogen Low (**64.56%** / **88.96%**), PaddleOCR-VL 1.6 (**30.76%** / **34.76%**), and Apple Vision (**2.18%** / **9.00%**). [Aggregate data](ext-n9-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule):** **Tier 1** (`external-human-verified`; 40/40 level-4 validated Korean Wikisource leaves across four public-domain facsimiles via National Library of Korea / Wikimedia Commons; Wikisource CC BY-SA 4.0).
- **Truth and selection:** All 40 rebuilt N9 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: 83c469cf36b87f4c8eb17cdf60d03f07518890ba5f25592c93ebd8743b48caa1`). All 40 staged PNG facsimiles in `kept/N9/` matched their frozen `image_sha256`, and all 40 reference texts rendered deterministically offline from `sources/N9/<page_id>.wiki.json` (each matching its frozen `reference_source_sha256`) matched their frozen `truth_sha256` byte-for-byte.
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via signed-in Antigravity CLI (`agy-subscription`), verified `image_reads == 1` and `status == "ok"` on all 40/40 cached receipts from `W52.bench-lang-script-expand-20261214-wave4-hydrogen/responses/N9/`, using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft` — matching GPT-6.2 Sol's prompt and parser verbatim.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, historical letter forms retained). 95% intervals use 10,000 bootstrap samples (seed 52); paired p-values use 10,000 sign-flip permutations (seed 52). Repeat-run variability remains unmeasured, and model training exposure to public Korean Wikisource transcriptions is unknown.
- **Collection and spend:** 40 original OCR requests (`0` retries, median `11.81s`/page, sum `489.4s`, `50,488` output tokens); rescored offline (`0` new requests, `$0` API spend, `0` Colab CU, `0` Mac heavy lock).

Private per-page scoring records and the reproducible scoring script are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N9/`.
