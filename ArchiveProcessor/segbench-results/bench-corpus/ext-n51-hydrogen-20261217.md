# Gemini 4 Hydrogen Low on medieval Cairo Geniza Judaeo-Arabic documentary manuscripts

December 17, 2026 PT · N51 · Africa (Fustat / Old Cairo, Egypt, 11th–15th century)

Gemini 4 Hydrogen Low is the first measured reader on frozen **`N51`** (22 handwritten Cairo Geniza Judaeo-Arabic documentary pages from Cambridge University Library / Princeton Geniza Project, 11th–15th century). It returned Hebrew-script Judaeo-Arabic text on all **22/22** pages (zero Arabic-script leakage), scoring **58.41% strict NES** (95% CI 50.23%–65.93%, median **60.04%**, range **13.44%–87.98%**) and **38.34% word F1** (95% CI 30.99%–46.08%), with **42.46% CER**, using $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 22/22 | **58.41%** (50.23%–65.93%) | **38.34%** (30.99%–46.08%) | 42.46% |

## Breakdown by document type, folio, and era

- **Document type:** Accuracy is highest on formal, clearly laid-out legal and tabular hands and lowest on dense informal correspondence:
  - **Legal query or responsum** (`n = 2`): **82.48% strict NES** / **72.55% word F1** (17.68% CER; top page `pgpid1239_1r`, `T-S 13J9.7`, reaches **87.98% NES** / **83.80% word F1**).
  - **List or table** (`n = 1`): **76.35% strict NES** / **54.18% word F1** (23.65% CER; `pgpid9063_1r`).
  - **Legal document** (`n = 2`): **69.76% strict NES** / **42.25% word F1** (30.24% CER).
  - **Letter** (`n = 17`): **53.18% strict NES** / **32.93% word F1** (47.91% CER).
- **Recto vs verso:** The 20 recto (`1r`) pages average **62.21% strict NES** / **41.30% word F1** (38.74% CER), whereas the two verso (`1v`) letter pages drop sharply to **20.36% strict NES** / **8.79% word F1** (`pgpid9088_1v` at **13.44%** NES with 31 `[illegible]` markers and 462 vs 855 chars; `pgpid9044_1v` at **27.29%** NES).
- **Date buckets:** 13th–15th century (`n = 2`, **73.54%** NES), 11th–13th century (`n = 3`, **68.78%**), 12th century dated (`n = 7`, **58.26%**), 11th century (`n = 8`, **54.24%**), and 12th century undated (`n = 2`, **44.89%**, pulled down by `pgpid9088_1v`).

## Consistency & error diagnostics

- **Page distribution:** **2/22** pages exceed 80% strict NES (`pgpid1239_1r` at 87.98%, `pgpid1519_1r` at 82.07%), **6/22** exceed 75%, **11/22** exceed 60%, and **15/22** exceed 50%; only the two `1v` verso pages fall below 30%.
- **Length, script, and line fidelity:** Total non-whitespace output length is **15,590** chars vs **16,405** reference chars (−5.0%), with **0** Arabic-script characters (no script-switching), **78** `[illegible]` markers across 12 pages (31 on `pgpid9088_1v` alone), and exact line count on **10/22** pages.
- **Character-level diagnostics:** Stripping Hebrew diacritics/cantillation changes NES by only **+0.07 pp** (`58.41% → 58.48%`), confirming that unvocalized Judaeo-Arabic documentary prose has negligible diacritic friction. Restricting to Hebrew letters and spaces lifts NES to **60.09%** (+1.68 pp, mainly removing `[illegible]` markers and punctuation), while stripping whitespace lowers NES to **54.12%**, indicating genuine medieval semi-cursive letter substitutions and partial-line omissions rather than word-boundary drift. [Aggregate data](ext-n51-hydrogen-20261217.json).

## Measurement card

- **Truth and selection.** All 22 frozen `N51` pages from Cambridge University Library (Taylor-Schechter, Mosseri, and Additional collections; CUDL IIIF JPEGs, CC BY-NC 3.0, never published here) with published scholarly transcriptions mirrored in `princetongenizalab/pgp-text@89c72c65` (CC BY-NC 4.0). All 22 staged scan and reference files matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 64e5f2143cc890651caef3a544298eac9438302f77c872b8a5bbbff602092b85`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 22 pages, using a self-contained Cairo Geniza Judaeo-Arabic prompt matching the N51 manifest convention verbatim (`prompt_sha256: 110e53dce8839aed54a6a49a9149377f2508a48d76a4f238f5220d16149d2a19`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, historical Hebrew-script Judaeo-Arabic orthography retained). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. Model training exposure to Princeton Geniza Project transcriptions is unknown.
- **Collection and spend.** 22 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 20.6s (sum of request times 510.1s), 32,014 output tokens. Weekly quota remaining moved from 87.71% to 87.32% (−0.39 pp) and five-hour remaining moved from 97.76% to 96.61% (−1.14 pp) across 11 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N51/`.
