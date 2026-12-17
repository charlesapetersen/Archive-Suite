# Gemini 4 Hydrogen Low on the 11th-century White Monastery Sahidic Coptic codex

December 17, 2026 PT · N50 · Sohag, Egypt, 1002–1003

Gemini 4 Hydrogen Low returned Unicode Coptic text on all **23/23** frozen N50 parchment codex pages, scoring **78.06% strict NES** (95% CI 76.19%–79.76%, median 79.78%) and **16.44% word F1** (95% CI 13.43%–19.61%), with **22.85% CER**. This is the first measured reader on N50. The Antigravity subscription run used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures whitespace-delimited token overlap regardless of order; on *scriptio continua* parchment pages where each unbroken manuscript line forms a single token, a single supralinear stroke or letter error invalidates the entire line token, making character-level NES and diacritic-stripped NES the primary readouts. Character error rate (CER) measures edits per normalized reference grapheme. Across all 23 pages, Hydrogen emitted pure Unicode Coptic script (`target_script_pages: 23/23`, **0** Greek lookalike characters) and preserved *scriptio continua* (only 14 spaces across 23 pages vs 221 in references), returning 17,597 non-whitespace characters against 17,141 in the frozen references (+2.66%, with 81 `[illegible]` markers on damaged parchment). Strict NES ranged from **67.34%** (`cass-XXIX-fasc-159_0007r`, 35.38% CER) and **68.77%** (`cass-XXIX-fasc-159_0001v`, 31.23% CER) up to **83.87%** (`cass-XXIX-fasc-159_0008v`, 16.13% CER) and **83.35%** (`cass-XXV-fasc-120_0002v`, 16.65% CER). Stripping Coptic combining diacritics (supralinear strokes and diaereses, `U+0300–U+036F` and `U+FE20–U+FE2F`) as a diagnostic raises mean NES by **+6.95 pp** (**78.06% → 85.01%**) and line-token word F1 by **+32.34 pp** (**16.44% → 48.78%**), reaching **91.62%** diacritic-stripped NES on the better-preserved `cass. XXV fasc. 120` leaves (6 pages: 82.09% strict NES) vs **82.67%** on `cass. XXIX fasc. 159` (17 pages: 76.63% strict NES).

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 23/23 | 78.06% (76.19%–79.76%) | 16.44% (13.43%–19.61%) | 22.85% |

| Subset | Pages | Strict NES | Diacritic-stripped NES | Strict word F1 | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| `cass. XXV fasc. 120` (ff. 1r–3v) | 6 | 82.09% | 91.62% | 15.52% | 17.96% |
| `cass. XXIX fasc. 159` (ff. 1r–9v, less 5r) | 17 | 76.63% | 82.67% | 16.77% | 24.57% |
| SCAM `train` split | 15 | 79.04% | 85.84% | 19.51% | 21.76% |
| SCAM `test` split | 4 | 76.45% | 85.61% | 6.84% | 24.06% |
| SCAM `eval` split | 4 | 75.99% | 81.27% | 14.53% | 25.68% |

[Aggregate data](ext-n50-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 1** (`external-human-verified`): expert Coptologist diplomatic transcriptions published with a peer-reviewed dataset paper (Quattrini et al., SCAM, ICDAR 2026, `arXiv:2606.15987`), with every kept page passing a letter-for-letter cross-check against the separately published page RTF (fasc. 159 f. 5r excluded on mismatch; the paper names no second reviewer).
- **Truth and selection.** All 23 frozen N50 parchment pages from the Vatican leaves of Coptic Literary Manuscript (CLM) 359, a two-column White Monastery codex dated 1002–1003 by its colophon (Borg.copt.109, cass. XXV fasc. 120 ff. 1r–3v and cass. XXIX fasc. 159 ff. 1r–9v less f. 5r; Vatican IIIF full-size JPEGs copyright Biblioteca Apostolica Vaticana, never published; SCAM diplomatic transcriptions by an expert Coptologist, CC BY 4.0 at pinned revision `53510134`). All 23 cached JPEG/TXT pairs matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: d19ebd565aff49b7c96ab983c76fe40473e664b6b476c4d53bf886488b7e1f49`). [Source and admission audit](README.md#n50--sahidic-coptic-codex-from-the-white-monastery-10021003).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged JPEG for each of the 23 pages, using a self-contained Sahidic Coptic diplomatic parchment codex prompt matching the N50 manifest convention verbatim (`prompt_sha256: bc7ffc89a9889542a9b2ca70c8acae7304fa87f298694662ad3f194b7919c30d`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, supralinear strokes, diaereses, and raised points retained). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. General frontier models are not trained on SCAM (`train`/`test`/`eval` scores are consistent across splits).
- **Collection and spend.** 23 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 21.0s (sum of request times 519.9s; 22-page batch elapsed 217.3s after the 21.0s pilot), 62,624 output tokens. Weekly quota remaining moved from 88.88% to 88.42% (−0.46 pp) and five-hour remaining moved from 87.73% to 87.79% (+0.06 pp) across 11 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N50/`.
