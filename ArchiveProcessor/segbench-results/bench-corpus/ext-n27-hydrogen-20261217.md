# Gemini 4 Hydrogen Low on 17th–18th-century Colonial Valley Zapotec manuscripts

December 17, 2026 PT · N27 · Valley of Oaxaca, Mexico, 1642–1744

Gemini 4 Hydrogen Low returned Latin-script transcription on all **23/23** frozen N27 Colonial Valley Zapotec manuscript pages, scoring **78.57% strict NES** (95% CI 72.98%–83.20%, median 82.31%) and **48.02% word F1** (95% CI 42.19%–54.11%), with **24.55% CER**. This is the first measured reader on the active N27 draw (which replaced the retired Popol Wuj draw in `9e488d570`). The Antigravity subscription run used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence, word F1 measures whitespace-delimited token overlap regardless of order, and character error rate (CER) measures edits per normalized reference grapheme. Across all 23 pages, Hydrogen matched overall reference length closely (**20,750** non-whitespace characters emitted vs **20,708** in the frozen references, +0.20%, 0 `[illegible]` markers). Performance was strong on four of the five scribal communities — **83.99% strict NES** on San Pedro el Alto (6 pages, 1642–1709), **83.06%** on San Sebastián Teitipac (5 pages, 1744, **62.19% word F1**), **81.20%** on San Jerónimo Tlacochahuaya (1 page, 1675), and **80.46%** on San Miguel Etla (1 page, 1666) — with the best pages reaching **92.93%** (`Te744-7r`), **90.12%** (`Al642-40v`), and **89.72%** (`Al709a-50r`). Santo Domingo Etla (10 pages, 1679–1715) averaged **72.63% strict NES** (**34.32% CER**), pulled down by a single scan-scope outlier (`SDE701b-695`: **34.76% NES**, **134.02% CER**, 47 unique output lines / 1,146 chars vs 16 reference lines / 563 chars, where Hydrogen transcribed additional manuscript text on the scan outside Ticha's reference scope). Excluding `SDE701b-695`, the other 22 pages average **80.57% strict NES** (range **64.65%–92.93%**). Diagnostics show modest gains from stripping whitespace (**80.35%**, +1.77 pp), folding case (**79.81%**, +1.24 pp), or stripping accents (**79.40%**, +0.83 pp), confirming that remaining errors are mostly genuine paleographic letter and word-boundary readings on unstandardized Colonial Zapotec handwriting rather than formatting artifacts.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 23/23 | 78.57% (72.98%–83.20%) | 48.02% (42.19%–54.11%) | 24.55% |

| Subset | Pages | Strict NES | No-space NES | Strict word F1 | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| San Pedro el Alto (`Al*`, 1642–1709) | 6 | 83.99% | 87.03% | 49.39% | 16.38% |
| San Sebastián Teitipac (`Te744`, 1744) | 5 | 83.06% | 84.57% | 62.19% | 16.96% |
| San Jerónimo Tlacochahuaya (`Tl675a`, 1675) | 1 | 81.20% | 87.45% | 48.02% | 18.82% |
| San Miguel Etla (`SME666`, 1666) | 1 | 80.46% | 81.94% | 43.68% | 19.54% |
| Santo Domingo Etla (`SDE*`, 1679–1715) | 10 | 72.63% | 73.36% | 40.54% | 34.32% |
| 17th century (1642–1698) | 6 | 83.35% | 86.50% | 47.90% | 16.89% |
| 18th century (1700–1744) | 17 | 76.89% | 78.17% | 48.06% | 27.26% |

[Aggregate data](ext-n27-hydrogen-20261217.json).

## Measurement card

- **Truth and selection.** All 23 frozen N27 handwritten pages from Ticha (Haverford College digital text explorer for Colonial Zapotec, CC BY-NC-SA 4.0): Zapotec bills of sale, testaments, a receipt, and a petition written by town scribes across five Valley of Oaxaca communities (1642–1744), with Spanish notarial lines. References are rendered diplomatically (editors' bracketed expansions omitted, superscripts written inline, editorial notes, column rules, and illegibility marks omitted); scans are stitched at full resolution from Ticha's Deep Zoom tiles and are never published. All 23 cached PNG/TXT pairs matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 13a376b8f29e5811c97f779da2cce1a0b262010926c271edc15ccbf49a2c70d7`). [Source and admission audit](README.md#n27--colonial-valley-zapotec-handwritten-records-oaxaca-16421744).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged PNG for each of the 23 pages, using a self-contained Colonial Valley Zapotec diplomatic manuscript prompt matching the N27 manifest convention verbatim (`prompt_sha256: ab09b59b69b8e94dfcd100171d810e637b1113789025708103f493bb0e6dd37d`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured.
- **Collection and spend.** 23 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 16.0s (sum of request times 376.3s; 22-page batch elapsed 164.6s after the 18.7s pilot), 29,916 output tokens. Weekly quota remaining moved from 88.62% to 88.23% (−0.40 pp) and five-hour remaining moved from 87.39% to 87.00% (−0.40 pp) across 11 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N27/`.
