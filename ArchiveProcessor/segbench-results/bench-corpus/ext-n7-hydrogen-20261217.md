# Gemini 4 Hydrogen Low on 1905 Meiji vertical Japanese print

December 17, 2026 PT · N7 · Tokyo, Japan, 1905

Gemini 4 Hydrogen Low returned parseable Japanese text on all **23/23** frozen N7 pages, scoring **95.22% strict NES** (95% CI 94.84%–95.57%, median 95.30%) and **98.67% word F1** (95% CI 98.33%–98.98%), with **4.96% CER**. This is the first cloud reader scored on N7. The Antigravity subscription run used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme. Both Hydrogen and CHURRO-3B emit line breaks at vertical-column boundaries (normalized to spaces by `extension-v1`), whereas the Japanese Wikisource references join vertical columns into continuous unspaced prose; stripping whitespace as a diagnostic raises Hydrogen’s mean NES by **+3.45 pp** to **98.66%** (median **98.80%**, with `leaf081` at 100.00% character-exact and 100.00% word F1) and CHURRO-3B’s to **95.54%**, confirming that nearly all of the ~3.5 pp gap between strict NES and word F1 is line-break formatting rather than character errors or kyūjitai kanji drift.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 23/23 | 95.22% (94.84%–95.57%) | 98.67% (98.33%–98.98%) | 4.96% |
| CHURRO-3B (Colab T4, float16) | 23/23 | 91.84% (90.71%–92.91%) | 96.26% (95.03%–97.41%) | — |

## Matched comparison

Paired page-for-page against the committed Colab T4 `b3-ch-20261216` CHURRO-3B run on all 23 pages (`n = 23`, bootstrap seed 52, 10,000 samples; per-page baseline means verified to match the committed [CHURRO-3B aggregate](ext-b3-churro-3b-20261216.json) within `1e-9`):

- **vs CHURRO-3B (Colab T4):** Hydrogen minus CHURRO-3B = **+3.38 pp strict NES** (95% CI +2.38 to +4.44, `p = 0.0001`; Hydrogen higher on **22/23** pages, CHURRO-3B higher on 1/23) and **+2.41 pp word F1** (95% CI +1.27 to +3.59, `p = 0.0004`; Hydrogen higher on **17/23** pages, CHURRO-3B higher on 5/23, 1 tie).

Hydrogen’s five highest-scoring pages were `leaf041` (96.91% NES, 99.52% word F1), `leaf081` (96.32% NES, 100.00% word F1), `leaf035` (96.20% NES, 99.59% word F1), `leaf016` (95.85% NES, 99.33% word F1), and `leaf008` (95.83% NES, 99.59% word F1); its lowest page (`leaf020`) still scored **92.43% strict NES** and **96.30% word F1**. Together with the Paris vertical Japanese dispatch stratum (`E18`), N7 shows that Hydrogen reads vertical Meiji letterpress with near-exact character fidelity (~98.7% whitespace-stripped) and reliably preserves historical kyūjitai kanji forms. [Aggregate data](ext-n7-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 2** (`external-human-unreviewed`): N7 mixes 10 Validated (level 4) and 13 Proofread (level 3) Japanese Wikisource leaves.
- **Truth and selection.** All 23 frozen N7 pages from Endō Ryūkichi’s *Kokkaron* (*On the State*, Bunmeidō, Tokyo, 1905; public-domain Internet Archive facsimile via Wikimedia Commons; pinned Japanese Wikisource page revisions, 10 validated and 13 proofread, CC BY-SA 4.0). All 23 cached PNG/TXT pairs matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 117d0b854f9a4946c598293d3bc15643167248215d26e3eb2091c82d3c3de68c`). [Source and admission audit](README.md#n7--meiji-vertical-print-endōs-kokkaron-1905).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged PNG for each of the 23 pages, using a self-contained Meiji vertical-Japanese prompt matching the `n7_sol.py` `KIND: printed` / `TABLE: no` / `TEXT:` contract and the N7 manifest convention (`prompt_sha256: 4451f19339df43500b34d7b4986ff45c8d5abb4aba4e9c43dc5f0a99d0195865`) with the shared parser (`ocr_truth.parse_draft`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, historical kyūjitai kanji and kana retained). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. Model training exposure to this public Japanese Wikisource edition is unknown.
- **Collection and spend.** 23 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 13.5s (sum of request times 310.4s; 22-page batch elapsed 138.5s after the 13.9s pilot), 18,782 output tokens. Weekly quota remaining moved from 91.9% to 91.8% and five-hour remaining from 80.7% to 80.7% across 11 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N7/`.
