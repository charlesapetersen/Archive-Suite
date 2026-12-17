# Gemini 4 Hydrogen Low on the 1914 Mapudungun and Spanish ethnography

December 17, 2026 PT · L35 · Santiago, Chile, 1914

Gemini 4 Hydrogen Low returned parseable bilingual Mapudungun and Spanish text on all **40/40** frozen L35 pages, scoring **99.44% strict NES** (95% CI 99.30%–99.56%, median 99.53%) and **98.77% word F1** (95% CI 98.55%–98.99%), with **0.56% CER**. This is the first measured reader on L35. The Antigravity subscription run used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme. Thirty-seven of the 40 pages exceeded 99% strict NES, ranging from **97.46%** (`p043`, 99.28% word F1, 2.54% CER — high word overlap with a small sequence difference) up to **99.96%** (`p134`, 100.00% word F1, 0.04% CER) and **99.95%** (`p147`, 99.57% word F1, 0.05% CER). Folding the 1914 Mapudungun velar nasal glyphs (`ņ`/`Ņ`, `ŋ`/`Ŋ` → `n`/`N`) as a diagnostic raises mean strict NES by only **+0.015 pp** (99.44% → 99.46%) and word F1 by **+0.08 pp** (98.77% → 98.85%), confirming that Hydrogen preserved both the uncommon `ņ` (U+0146) orthography and Chilean Spanish *ortografía de Bello* across two-column parallel blocks.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | 99.44% (99.30%–99.56%) | 98.77% (98.55%–98.99%) | 0.56% |

No local/open-weight reader has scored L35 yet. [Aggregate data](ext-l35-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 2** (`external-human-unreviewed`): all 40 L35 Spanish Wikisource revisions are single-proofreader Proofread (level 3, one contributor), not Validated (level 4).
- **Truth and selection.** All 40 frozen L35 pages from Manuel Manquilef, *Comentarios del Pueblo Araucano II: La Jimnasia Nacional* (Santiago de Chile, 1914; Memoria Chilena 8193 / Wikimedia Commons, Public Domain; pinned Spanish Wikisource proofread revisions, CC BY-SA 4.0). All 40 cached PNG/TXT pairs matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: b626035e33feb84797d845b2f49a3fe93a2fb2263226f50c4ca8fa331822e40d`). [Source and admission audit](README.md#l35--mapudungun-and-spanish-printed-bilingual-ethnography-santiago-chile-1914).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged PNG for each of the 40 pages, using a self-contained 1914 bilingual Mapudungun/Spanish two-column prompt matching the `KIND: printed` / `TABLE: no` / `TEXT:` contract and the L35 manifest convention (`prompt_sha256: e6481ec39c14b6fcb6f8edcf66cffc7af5b4514d8836f8402dd0322436f3ca71`) with the shared parser (`ocr_truth.parse_draft`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, 1914 Mapudungun `ņ`/`ü`/`ñ` orthography and Chilean Spanish *ortografía de Bello* retained). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. Model training exposure to this public Spanish Wikisource edition is unknown (the pinned CHURRO-DS audit found 0 identifier/metadata hits, 0 exact anchor hits across 71,718 anchors, and 0 exact byte matches across 3,979,640 comparisons).
- **Collection and spend.** 40 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 19.0s (sum of request times 775.2s; 39-page batch elapsed 313.4s after the 18.4s pilot), 80,196 output tokens. Weekly quota remaining moved from 91.3% to 91.2% (−0.06 pp) and five-hour remaining moved from 98.2% to 97.9% (−0.31 pp) across 16 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-L35/`.
