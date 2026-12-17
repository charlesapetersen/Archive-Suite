# Gemini 4 Hydrogen Low on a 20th-century Swahili Ajami poetry manuscript

December 17, 2026 PT · N52 · East Africa / Swahili coast (Mombasa, Kenya; undated copybook received before 1980)

Gemini 4 Hydrogen Low — the **first measured reader on N52** and the benchmark’s first Swahili Ajami (Arabic-script Swahili) score — returned Unicode Arabic-script text on all **40/40** frozen N52 pages (*Utendi wa Jaʿfar*, Manuscript R, edited by Kevin Donnelly and Sh. Yahya Ali Omar, 2015), scoring **69.74% strict NES** (95% CI **68.44%–71.02%**, median **69.93%**, range **60.84%–78.95%**), **22.92% strict word F1** (95% CI **20.84%–25.12%**), and **30.57% CER**, using `$0` API spend, `0` Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures whitespace-delimited token overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | **69.74%** (68.44%–71.02%) | 22.92% (20.84%–25.12%) | 30.57% |

## Consistency & error diagnostics

- **Clean layout fidelity and zero marginal leakage:** All **40/40** pages scored above 60% strict NES (**18/40** ≥ 70%, **0/40** < 60%; highest: `p049` at **78.95%** NES / **45.28%** word F1, `p064` at **77.90%** NES; lowest: `p042` at **60.84%** NES / **9.90%** word F1). Hydrogen matched the exact ruled line count on **40/40** pages, closely tracked reference length (`15,881` vs `16,286` non-whitespace characters, −2.5%), and emitted **0** Latin-script leakage pages, **0** Western digit runs (cleanly omitting Jan Knappert’s red marginal stanza numerals on every page), **0** Arabic-Indic digit runs, and **0** `[illegible]` markers.
- **Vocalization (harakat) drives most of the strict-score gap:** Swahili Ajami is densely vocalized (`7,740` combining marks across the 40 reference pages vs `7,319` emitted by Hydrogen, notably `−235` fatha and `−220` sukun). Stripping Arabic combining marks raises mean NES from **69.74% → 87.52%** (**+17.78 pp**) and word F1 from **22.92% → 51.18%** (**+28.26 pp**), with Arabic-letters-only NES reaching **88.39%** (**+18.65 pp**). Even on the lowest strict page (`p042`, **60.84%** strict NES), diacritic-stripped NES reaches **85.93%** (+25.09 pp), and `p033` reaches **93.33%** diacritic-stripped.
- **Swahili-specific Ajami consonants:** On consonant letters, Hydrogen systematically substitutes standard Arabic letters for extended Ajami glyphs: `U+06A0` (*ain* with three dots above, Swahili *ng'*) appears `1` time vs `57` in the reference (`−56`, largely absorbed into `U+063A` *ghain*, `116` vs `76`), and `U+067E` (*peh*, Swahili *p*) appears `68` times vs `146` (`−78`, largely absorbed into `U+0628` *beh*, `349` vs `299`).
- **Practical takeaway:** While much stronger than West African Ajami strata (`N48` Touba Wolof Ajami: 40.16% strict / 54.93% no-diacritics), strict vocalized Swahili Ajami (**30.57% CER**, **22.92% word F1**) still requires specialist review and is not ready for unattended draft transcription, though its unvocalized consonant skeleton (**87.52% NES**) can assist a reader who knows Swahili.

## Comparator status

Gemini 4 Hydrogen Low is the first reader scored on `N52` (frozen earlier today in `aa31f4efc`), establishing the initial cloud baseline (`best_cloud`) for Swahili Ajami manuscripts. Open-weight Colab readers (`b15-*` packs) are queued separately and GPT-6.2 Sol has not yet been run on `N52`. [Aggregate data](ext-n52-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 1** (`external-human-verified`): published scholarly edition of *Utendi wa Jaʿfar* (Manuscript R) by Kevin Donnelly and Sh. Yahya Ali Omar (2015, GPL-3.0-or-later), with 100% of the Arabic-script Swahili reference text taken verbatim from `JaafariR.csv` and page-start alignment verified across all 71 text pages under the owner’s 2026-12-17 narrow exception (0 gaps, 0 overlaps).
- **Truth and selection.** All 40 frozen N52 pages (`p002`–`p070`, original 300-ppi embedded RGB JPEGs from `JaafariR_ms.pdf`, ~1,900 × 2,400 px). All 40 staged scan and reference text files in `~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/kept/N52/` matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: e3300bf6a44736a49e0a6248d123ad395e553a0ddfc3b6c5c27502ad0571fa29`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 40 pages, using a self-contained Swahili Ajami prompt matching the N52 manifest convention verbatim (`prompt_sha256: e2caeb4cc4c29f2fba17972ee0c04d807fc5c75151e64fcfc8f8c1d2fce48371`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, vocalized Swahili Ajami spelling retained). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. Model training exposure to Donnelly’s public 2015 edition is unknown (CHURRO-DS pre-freeze audit found 0 Swahili records and 0 passage hits across 99,491 records).
- **Collection and spend.** 40 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 14.8s (sum of request times 597.8s; 39-page batch elapsed 250.2s after the 14.5s pilot), 49,747 output tokens. Weekly quota remaining moved from 85.49% to 85.43% (−0.06 pp) and five-hour remaining moved from 89.05% to 88.72% (−0.33 pp) across 16 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N52/`.
