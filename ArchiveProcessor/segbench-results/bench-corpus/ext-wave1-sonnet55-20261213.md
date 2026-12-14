# Claude Sonnet 5.5 Medium on the frozen Wave 1 extension

December 13, 2026 PT · W52.bench-lang-script-expand-20261213-wave1-sonnet55-checkpoint

The Antigravity subscription collector checkpointed and scored **91/160** scans, with parseable text on **91/91**. The collector reached its weekly subscription reserve. The guard pauses dispatch when 10% or less of the weekly allowance remains.

| Stratum | Checkpointed and scored | With text |
| --- | ---: | ---: |
| N7 · Meiji Japanese spreads | 23/40 | 23 |
| E1 · Bodleian First Folio | 23/40 | 23 |
| E2 · English letterpress | 23/40 | 23 |
| E6 · Arabic print | 22/40 | 22 |

## Measurement card

- **Selection.** Verified the image and reference hashes for every page of the frozen 160-scan Wave 1 selection. The collector interleaves the four strata in manifest order after a single E2 pilot. The partial coverage does not represent the full set. Part 7 and World/Eras report complete stratum measurements. [Frozen manifest](manifest-ext-v1.jsonl).
- **Prompt and scoring.** Exact `claude-sonnet-5-5-medium` through the signed-in Antigravity CLI, with one full-size scan and one verified image read per completed request. The run used the Hydrogen harness, unchanged panel prompt, shared parser and `extension-v1` normalization. The scorer replayed NES, word F1 and CER on the completed pages and reproduced published NES, word F1 and coverage on all 16 comparison rows, including CER on the four Hydrogen rows. [Hydrogen measurement card](ext-wave1-hydrogen-20261213.md) · [Shared normalization and scorer](../../scripts/segbench/ocr_panel_score.py).
- **Collection.** At most three concurrent requests. Weekly quota moved from 29.9% to 8.9% remaining. Five-hour quota moved from 59.8% to 17.7% remaining. The account reported a weekly reset on December 20, 2026 at 16:33 PST. Used $0 API spend, 0 Colab compute units and no Mac-heavy lock.

The private cache at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261213-wave1-sonnet55/` holds the receipts, per-page scores, and scripts for collecting the remaining 69 scans and publishing the full comparison.
