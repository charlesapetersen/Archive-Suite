# Gemini 4 Hydrogen Low on 1907 Armenian printed poetry (N16)

December 17, 2026 PT · N16 · Armenia / Caucasus (1907, *The Bells of Dawn*, fascicle I)

Gemini 4 Hydrogen Low returned parseable Armenian script (`Armn`) on all **40/40** rebuilt N16 pages using **GPT-6.2 Sol's exact generic panel prompt** (`ocr_panel.PROMPT`, `2ab7ab03…`), scoring **97.54% strict NES** (95% CI 97.27%–97.81%, median **97.54%**, range 95.15%–99.04%) and **96.60% strict word F1** (95% CI 95.95%–97.24%) with **2.47% CER**. Under the exact same prompt and images, Hydrogen beats GPT-6.2 Sol on **all 40/40 pages** in both strict NES (**+7.46 pp**, 95% CI +6.08 to +9.01, `p = 0.0001`) and strict word F1 (**+14.91 pp**, 95% CI +12.67 to +17.21, `p = 0.0001`). Rescoring reused the 40 verified cached `gemini-4-hydrogen-low` Antigravity-subscription receipts from `wave5-hydrogen` (matching `ext-clean-print-b3.md`'s cached-receipt protocol for Sol and Apple Vision): **$0 API spend, 0 new subscription requests, 0 Colab compute units, and zero Mac-heavy-lock acquisitions**.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | Setting | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | --- | ---: | ---: | ---: | ---: |
| **Gemini 4 Hydrogen (Low, Antigravity subscription)** | Panel prompt (matched to GPT-6.2 Sol), low effort | 40/40 | **97.54%** (97.27%–97.81%) | **96.60%** (95.95%–97.24%) | **2.47%** |
| GPT-6.2 Sol (Codex subscription) | Panel prompt, low effort | 40/40 | 90.09% (88.51%–91.53%) | 81.69% (79.41%–84.00%) | — |
| Apple Vision | Automatic language (macOS 27.2.1) | 38/40 | 7.45% (5.83%–9.06%) | 0.00% (0.00%–0.00%) | — |

## Paired comparison & diagnostics

- **Matched-prompt paired comparison vs GPT-6.2 Sol (`n = 40`, bootstrap seed 52, 10,000 samples; 10,000 sign-flip permutations; recomputed Sol means verified within `1e-12` of [`ext-clean-print-b3.json`](ext-clean-print-b3.json)):**
  - **Strict NES:** Hydrogen minus Sol = **+7.46 pp** (95% CI +6.08 to +9.01, `p = 0.0001`; Hydrogen higher on **40/40** pages, 0 losses, 0 ties).
  - **Strict word F1:** Hydrogen minus Sol = **+14.91 pp** (95% CI +12.67 to +17.21, `p = 0.0001`; Hydrogen higher on **40/40** pages, 0 losses, 0 ties).
- **Page-level distribution:** Every page exceeded 95% strict NES (`40/40 ≥ 95%`). Lowest page is `dawn-bells-37` (**95.15%** NES / 92.78% word F1 vs Sol 83.68% / 82.11%); highest is `dawn-bells-04` (**99.04%** NES / 99.60% word F1 vs Sol 83.84% / 74.07%).
- **Length & folio diagnostic:** Hydrogen emitted `19,185` non-whitespace characters vs `19,173` reference characters (`+0.06%`), with `0` Latin-leak pages and `0` `[illegible]` markers. Because `ocr_panel.PROMPT` instructs the reader to include page numbers while the rebuilt Armenian Wikisource body omits folios in `<noinclude>` page metadata, Hydrogen included a printed folio line on **40/40** pages. Stripping that single folio line raises mean NES from **97.54% → 98.19%** (+0.64 pp) and word F1 from **96.60% → 97.32%** (+0.72 pp), showing that roughly a quarter of the remaining 2.47% CER is prompt-requested folio furniture rather than Armenian character errors.

Gemini 4 Hydrogen Low becomes the clear `best_cloud` reader on N16 1907 Armenian print, widening the cloud margin over GPT-6.2 Sol by +7.46 pp NES / +14.91 pp word F1 and over Apple Vision (which does not recognize Armenian) by +90.09 pp NES. [Aggregate data](ext-n16-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule):** **Tier 2** (`external-human-unreviewed`; Armenian Wikisource, 5 validated and 35 proofread leaves from Shushanik Kurghinian, *The Bells of Dawn*, fascicle I, 1907; National Library of Armenia facsimile via Wikimedia Commons, PD-old-70; Wikisource CC BY-SA 4.0).
- **Truth and selection:** All 40 rebuilt N16 pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: dd972caa1764d68d9fcce3c7b45668655a94380e83e63312a4aec38d1c4bbc8e`). All 40 staged PNG facsimiles in `kept/N16/` matched their frozen `image_sha256`, and all 40 reference texts rendered deterministically offline from `sources/N16/pinned-revisions.json` (`reference_source_sha256: 050964b5…`) matched their frozen `truth_sha256` byte-for-byte.
- **Reader and prompt:** Exact `gemini-4-hydrogen-low` via signed-in Antigravity CLI (`agy-subscription`), verified `image_reads == 1` and `status == "ok"` on all 40/40 cached receipts from `W52.bench-lang-script-expand-20261214-wave5-hydrogen/responses/N16/`, using `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`) parsed with `ocr_truth.parse_draft` — matching GPT-6.2 Sol's prompt and parser verbatim.
- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, historical letter forms retained). 95% intervals use 10,000 bootstrap samples (seed 52); paired p-values use 10,000 sign-flip permutations (seed 52). Repeat-run variability remains unmeasured, and model training exposure to public Armenian Wikisource transcriptions is unknown.
- **Collection and spend:** 40 original OCR requests (`0` retries, median `10.73s`/page, sum `434.2s`, `42,316` output tokens); rescored offline (`0` new requests, `$0` API spend, `0` Colab CU, `0` Mac heavy lock).

Private per-page scoring records and the reproducible scoring script are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N16/`.
