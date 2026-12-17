# Gemini 4 Hydrogen Low on a c. 1961 Burmese printed classical verse edition

December 17, 2026 PT · N24 · Mainland Southeast Asia (Yangon, Myanmar, c. 1961 edition of a 1769 verse text)

Gemini 4 Hydrogen Low — the **first measured reader on N24** and the benchmark’s first Burmese (Myanmar-script) score — returned clean Unicode Myanmar text on all **40/40** frozen N24 pages (Letwe Thondara’s *Nandisena pyo*, 1769, in Maung Thuta’s c. 1961 printed edition with editorial footnotes), scoring **93.86% strict NES** (95% CI **92.53%–94.94%**, median **94.81%**, range **77.03%–97.81%**), **74.77% strict word F1** (95% CI **71.12%–77.88%**), and **6.33% CER**, using `$0` API spend, `0` Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures whitespace-delimited token overlap regardless of order (which penalizes discretionary clause spacing in Burmese). Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | **93.86%** (92.53%–94.94%) | 74.77% (71.12%–77.88%) | 6.33% |

## Consistency & error diagnostics

- **Strong consistency on low-resolution (~45 ppi) phone photographs:** **36/40** pages exceed 90% strict NES and **15/40** exceed 95% (highest: `leaf042` at **97.81%** NES / **91.55%** word F1, `leaf036` at **97.51%** NES; `leaf017`, the sole uncompressed PNG page, scored **92.27%** NES, in line with the 39 JPEG pages). Only **1/40** page fell below 80%: `leaf016` at **77.03%** NES / **73.58%** word F1, where Hydrogen emitted `897` non-whitespace characters against `737` reference characters (+21.7%). Output length across all 40 pages closely tracked the reference (`59,025` vs `58,697` non-whitespace characters, +0.6%), with **0** Latin-script leakage pages and **0** `[illegible]` markers.
- **Discretionary Burmese spacing and retained footnote numerals:** Burmese does not separate every word with spaces; stripping whitespace raises mean NES from **93.86% → 95.66%** (+1.80 pp), and restricting to Myanmar-script characters (`U+1000–U+109F`, Extended-A/B) reaches **95.83%** (+1.97 pp). On `leaf038` (third-lowest page at **84.86%** strict NES / **37.18%** word F1), line-break and spacing differences (`116` vs `171` spaces; `33` vs `10` lines) account for most of the drop while Myanmar-only NES is **91.86%** (+7.00 pp). Across the stratum, Hydrogen emitted `208` Myanmar-numeral runs vs `98` in the reference (+110 extra runs), reflecting printed footnote/callout numerals omitted by the Wikisource reference convention.

## Comparator status

Gemini 4 Hydrogen Low is the first reader scored on `N24` (frozen earlier today in `445664db4`), establishing the initial cloud baseline (`best_cloud`) for Burmese print in Myanmar script. Open-weight Colab readers (PaddleOCR-VL-1.6, OvisOCR3, LightOnOCR-3-4B) are queued in `b14-*` packs and GPT-6.2 Sol has not yet been run on `N24`. [Aggregate data](ext-n24-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 2** (`external-human-unreviewed`): all 40 N24 Burmese Wikisource revisions are single-proofreader Proofread (level 3, one contributor, no second-contributor validation).
- **Truth and selection.** All 40 frozen N24 pages from Letwe Thondara’s *Nandisena pyo* (1769), edited by Maung Thuta (c. 1961; Commons phone photographs at ~467–605 × 846–960 px, ~45 ppi, PD-Myanmar; Burmese Wikisource level-3 pinned revisions under CC BY-SA 4.0). **Single-reader reference disclosure:** all 40 pages were photographed, transcribed, and proofread by a single contributor (Tier 1 under the ProofreadPage level 3–4 rule, as disclosed in the N24 freeze record). All 40 staged scan (39 JPEG, 1 PNG) and reference text files matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: b7d567f2d2c60ac37a9fc3109231fc65a48091213c2f6a86a767bbfe883b649c`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 40 pages, using a self-contained Burmese verse-and-footnotes prompt matching the N24 manifest convention verbatim (`prompt_sha256: 8b52cc70a0ee46960cca05d19f54a885a73496f9f83da64631251634bab617c2`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, historical Burmese spelling retained). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. Model training exposure to public Burmese Wikisource texts is unknown (CHURRO-DS pre-freeze audit found 0 Burmese records and 0 passage hits across 99,491 records).
- **Collection and spend.** 40 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 19.6s (sum of request times 786.5s; 39-page batch elapsed 308.1s after the 17.1s pilot), 102,996 output tokens. Weekly quota remaining moved from 86.26% to 86.14% (−0.12 pp) and five-hour remaining moved from 92.08% to 91.44% (−0.63 pp) across 16 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N24/`.
