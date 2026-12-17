# Gemini 4 Hydrogen Low on 16th–18th-century Classical Nahuatl handwritten records

December 17, 2026 PT · L16 · Colonial Mexico (BnF Mexicain 265 & 243, 16th–18th century)

Gemini 4 Hydrogen Low returned Latin-script Classical Nahuatl transcriptions on all **40/40** frozen L16 handwritten folio sides from Colonial Mexico (*Padrón de Nobles de Ocotelolco*, BnF Mexicain 265, c. 1555–1556, 24 pages; *Tratado del principado y nobleza de San Juan Teotihuacan*, BnF Mexicain 243, 1621 text in 18th-century copy, 16 pages), scoring **90.60% strict NES** (95% CI **89.11%–92.05%**, median **90.21%**), **71.05% strict word F1** (95% CI **65.69%–76.29%**, median **75.01%**), and **9.48% CER**, using `$0` API spend, `0` Colab compute units, and zero Mac-heavy-lock acquisitions. Total character length matched the reference closely (**32,680** non-whitespace characters read vs. **32,961** reference characters, **99.15%**), with **0** content-safety refusals and **22** `[illegible]` markers across 5 pages.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures whitespace-delimited token overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Answered NES | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | **90.60%** (89.11%–92.05%) | **90.60%** | **71.05%** (65.69%–76.29%) | 9.48% |
| GPT-6.2 Sol (Codex subscription) | 40/40 | 87.60% | 87.60% | 70.47% | — |
| PaddleOCR-VL 1.6 bf16 (Mac, MLX) | 35/40 | 56.15% | — | 30.53% | — |

## Prompt-matched comparison vs. GPT-6.2 Sol and error profile

> **Prompt-matched comparison.** Both Gemini 4 Hydrogen Low and GPT-6.2 Sol Low used the exact same `L16_PROMPT` from `ArchiveProcessor/scripts/segbench/corpus/n7_sol.py` (`prompt_sha256: 14b41f47…`) and the shared `KIND` / `TABLE` / `TEXT` parser (`ocr_truth.parse_draft`) on identical verified JPEG scans and frozen references.

Paired page-for-page against the committed per-page GPT-6.2 Sol scores in [`ext-breadth-gpt-6.2-sol-20261214.json`](ext-breadth-gpt-6.2-sol-20261214.json) (`n = 40`, bootstrap seed 52, 10,000 samples; per-page Sol means verified to match committed `0.875981906902` NES and `0.704701622769` word F1 within `1e-12`):

- **Strict NES:** Hydrogen minus GPT-6.2 Sol = **+3.01 pp** (95% CI **+1.80 to +4.29 pp**, two-sided `p < 0.0001`; Hydrogen higher on **31/40** pages, lower on **9/40**, tied on **0/40**). **39/40** pages exceeded **80% strict NES** (**36/40 ≥ 85%**, **21/40 ≥ 90%**, **8/40 ≥ 95%**, range **76.88%–97.56%**; peak `mexicain-265-11r` at **97.56% NES** / **93.94% word F1** vs. Sol **85.75% NES**).
- **Word F1:** Hydrogen minus GPT-6.2 Sol = **+0.58 pp** (95% CI **−1.26 to +2.30 pp**, `p = 0.52`; Hydrogen higher on **24/40**, lower on **15/40**, tied on **1/40**).
- **By manuscript:**
  - *Padrón de Nobles de Ocotelolco* (`bnf-mexicain-265`, c. 1555–1556 census, 24 pages): Hydrogen **93.13% NES** / **83.84% word F1** / **6.88% CER** vs. Sol **88.83% NES** / **81.92% word F1** (**+4.30 pp NES**, **+1.92 pp word F1**).
  - *Tratado del principado y nobleza de San Juan Teotihuacan* (`bnf-mexicain-243`, 1621 text in 18th-century copy, 16 pages): Hydrogen **86.81% NES** / **51.88% word F1** / **13.38% CER** vs. Sol **85.75% NES** / **53.30% word F1** (**+1.07 pp NES**, **−1.42 pp word F1**).
- **Casing, diacritics, and agglutinative word boundaries:** Case-folding recovers **+1.46 pp** (**90.60% → 92.06% NES**), ignoring whitespace adds **+0.92 pp** (**91.53% NES**), and stripping diacritics adds **+0.14 pp** (**90.74% NES**). On the dense continuous prose of `bnf-mexicain-243`, both frontier readers lose ~35 pp between strict NES and word F1 because agglutinative Classical Nahuatl word segmentation in the 18th-century hand differs frequently from modern editorial spacing, whereas the structured census lists of `bnf-mexicain-265` reach **83.84% word F1**.
- **Open-weight gap:** Gemini 4 Hydrogen Low outperforms Mac-local `PaddleOCR-VL 1.6 bf16` (**56.15% NES** / **30.53% word F1**, 35/40 with text) by **+34.45 pp strict NES** and **+40.52 pp word F1**. [Aggregate data](ext-l16-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 1** (`external-human-verified`): scholarly paleographic transcriptions published by CIESAS Amoxcalli for BnF Mexicain 265 and BnF Mexicain 243, independently prepared from the manuscripts with zero LLM authoring or amendment.
- **Truth and selection.** All 40 frozen L16 folio sides (24 `bnf-mexicain-265`, 16 `bnf-mexicain-243`; `publish_image: false`). All 40 staged `.jpg` and `.txt` files in `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-source-memorization-audit-20261214-l16/pages/` matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: d1799505b35ae07ad93d0ea64685edd14c594803f276d02c93ed5feb891ccdfc`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 40 pages, using exact `L16_PROMPT` from `n7_sol.py` (`prompt_sha256: 14b41f47e2a57c7811b00a1d8686a753938e4eace9f5e49139931e900377229b`) and `ocr_truth.parse_draft`.
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). The 95% intervals and paired differences use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured (single pass per page). Model training exposure to public CIESAS Amoxcalli transcriptions is unknown.
- **Collection and spend.** 40 OCR requests across 3 workers (1-page pilot `mexicain-265-01r` 15.5s + 39-page batch in 241.1s elapsed; 40/40 attempt 1, 0 transport retries, 0 image-read retries, median 15.1s/page, sum 598.6s, 52,786 output tokens; weekly quota 83.50% → 82.85%, 5h quota 93.17% → 93.28% across 16 checks). `$0` API spend, `0` Colab CU, `0` Mac heavy-lock acquisitions.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-L16/`.
