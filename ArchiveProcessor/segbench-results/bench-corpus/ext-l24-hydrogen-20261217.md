# Gemini 4 Hydrogen Low on the 1885 French Guianese Creole novel (*Atipa*)

December 17, 2026 PT · L24 · Cayenne, French Guiana (regional anchor; Paris imprint), 1885

Gemini 4 Hydrogen Low returned parseable Latin-script text on all **40/40** frozen L24 pages, scoring **98.40% strict NES** (95% CI 97.85%–98.78%, median 98.71%) and **98.95% word F1** (95% CI 98.64%–99.21%), with **1.63% CER**. This is the first measured reader on L24. The Antigravity subscription run used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme. Across all 40 pages, Hydrogen returned Latin script (`target_script_pages: 40/40`) with 34,222 non-whitespace characters against 34,099 in the frozen references (+0.36% length). Strict NES reached ≥ 98% on **37/40** pages and ≥ 97% on **38/40** pages, ranging from **90.15%** (`p137`, 95.33% word F1, 10.71% CER) and **94.38%** (`p205`, 96.20% word F1, 5.84% CER) up to **99.63%** (`p014`, 99.51% word F1, 0.37% CER) and **99.38%** (`p141`, 99.09% word F1, 0.62% CER). Ignoring punctuation (such as repeated line-continuation `«` guillemets in 19th-century dialogue typography) raises mean NES to **99.44%** (+1.04 pp, median **99.79%**). Folding the distinctive Creole `ò`/`Ò` (U+00F2) to `o`/`O` changes mean NES by **0.00 pp** (301 output `ò` vs 300 reference `ò`), and stripping all diacritics raises mean NES by only **+0.04 pp** (98.40% → 98.44%), confirming faithful preservation of 1885 French Guianese Creole orthography without normalization into standard French.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | 98.40% (97.85%–98.78%) | 98.95% (98.64%–99.21%) | 1.63% |

[Aggregate data](ext-l24-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 2** (`external-human-unreviewed`): all 40 L24 French Wikisource revisions are single-proofreader Proofread (level 3, one contributor), not Validated (level 4).
- **Truth and selection.** All 40 frozen L24 body pages (evenly spaced across 136 qualifying leaves from chapter I onward) of Alfred Parépou’s *Atipa (roman guyanais)* (Paris, 1885; Google Books scan of the UT Austin Benson Collection copy on Wikimedia Commons, Public Domain; pinned French Wikisource quality-3 *Corrigée* revisions by a single proofreader in July 2023, CC BY-SA 4.0). All 40 cached PNG/TXT pairs matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 320ed047066e8d4b3ef284c58cfca550487edcfd562d5aee8675fec38abb00f2`). [Source and admission audit](README.md#l24--french-guianese-creole-printed-novel-atipa-1885).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged PNG for each of the 40 pages, using a self-contained 1885 French Guianese Creole novel prompt matching the `KIND: printed` / `TABLE: no` / `TEXT:` contract and the L24 manifest convention (`prompt_sha256: a68af6cbef905503ca75996faaf75660e106682323ef1f170fe8697c6b1a0164`) with the shared parser (`ocr_truth.parse_draft`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, all Creole diacritics and punctuation retained). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. The text has been public on French Wikisource since 2023; pinned CHURRO-DS audit found 0 image or text matches.
- **Collection and spend.** 40 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 16.7s (sum of request times 673.5s; 39-page batch elapsed 282.5s after the 14.5s pilot), 47,023 output tokens. Weekly quota remaining moved from 89.45% to 89.39% (−0.06 pp) and five-hour remaining moved from 93.37% to 93.12% (−0.25 pp) across 16 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-L24/`.
