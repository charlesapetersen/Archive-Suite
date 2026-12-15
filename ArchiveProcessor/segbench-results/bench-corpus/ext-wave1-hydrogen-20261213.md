# Gemini 4 Hydrogen Low on the frozen Wave 1 extension

The First Folio measurements in this report now belong to the
[recall diagnostic](recall-diagnostic/ext-e1-gpt-6.2-sol.md). Active E1 uses
the [replacement draw](ext-e1-gpt-6.2-sol.md). The original E2
Wollstonecraft and Shelley pages are also [historical diagnostics](recall-diagnostic/ext-e2-gpt-6.2-sol.md).
The [active E2 draw](ext-e2-gpt-6.2-sol.md) contains letterpress ephemera.

December 13, 2026 PT · W52.bench-lang-script-expand-20261213-wave1-hydrogen

Gemini 4 Hydrogen Low completed all **160** frozen scan requests, with parseable text on **148/160**. The Google subscription run used $0 API spend, 0 Colab compute units and no Mac-heavy lock.

| Stratum | With text | Strict NES | 95% NES interval | Word F1 | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| N7 · Meiji Japanese spreads | 40/40 | 88.07% | 86.67%–89.36% | 90.93% | 12.29% |
| E1 · Bodleian First Folio | 33/40 | 81.96% | 69.54%–91.99% | 81.77% | 18.04% |
| E2 · English letterpress | 35/40 | 85.90% | 75.57%–95.59% | 83.39% | 14.14% |
| E6 · Arabic print | 40/40 | 95.72% | 95.29%–96.14% | 83.52% | 4.31% |

E1 averaged 99.35% NES on its 33 usable replies. Seven replies cited copyright and scored zero.

E2 averaged 98.17% NES on its 35 usable replies. Two replies cited copyright, one contained only punctuation, and two failed the response parser. Those five scored zero.

## Matched comparisons

Each cell shows strict NES / word F1 / CER on the same 40 scans. The accompanying data records paired NES differences and 95% page-bootstrap intervals for Hydrogen against each reader. CER is lower when the reading needs fewer edits relative to the length of the reference.

| Stratum | GPT-6.2 Sol | LightOnOCR-3 4B | OvisOCR3 |
| --- | ---: | ---: | ---: |
| N7 | 82.70% / 88.61% / 26.00% | 74.90% / 85.59% / 25.87% | 61.79% / 66.95% / 40.53% |
| E1 | 99.54% / 98.98% / 0.46% | 98.80% / 96.75% / 1.20% | 96.76% / 87.07% / 3.24% |
| E2 | 98.14% / 94.59% / 1.91% | 96.00% / 90.21% / 4.00% | 97.13% / 88.51% / 2.91% |
| E6 | 95.13% / 81.10% / 4.91% | 87.30% / 75.08% / 12.71% | 95.36% / 84.22% / 4.66% |

On N7, Hydrogen led Sol by 5.38 percentage points in strict NES (95% paired interval 1.57 to 10.03 points). On E6, it led OvisOCR3 by 0.36 NES points, while OvisOCR3 had a 0.70-point advantage in word F1.

## Measurement card

- **Selection and truth.** All 40 scans in each of N7, E1, E2 and E6, using the frozen full-size images. Verified all 160 image hashes and all 160 reference hashes before collection and again before scoring. N7 uses volunteer Meiji transcriptions checked against the scans, E1 the Bodleian diplomatic edition, and E2 and E6 validated Wikisource readings. Edition coverage and reference conventions are documented in the Wave 1 cards. The readers’ training exposure to these pages is unknown. [Frozen manifest](https://github.com/charlesapetersen/Archive-Lab/blob/2407692d5/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl) · [Wave 1 cards](ext-wave1-l4a-20261213.md).
- **Prompt and parsing.** Exact `gemini-4-hydrogen-low` through the signed-in Antigravity CLI. Each request staged one full scan and required one image read, then used the unchanged `ocr_panel.PROMPT` and the shared `KIND` / `TABLE` / `TEXT` parser, as in the Sol run. LightOnOCR-3 4B used image-only OCR and OvisOCR3 used its native OCR prompt. All four readers share the frozen inputs and scoring. The Antigravity route uses the subscription CLI’s decoding settings. The open-weight Wave 1 runs used greedy decoding and an 8,192-token cap. [Sol harness](../../scripts/segbench/corpus/n7_sol.py) · [Wave 1 configuration](ext-wave1-l4a-20261213.json).
- **Scores.** The `extension-v1` scorer keeps historical letter forms, with the established E1 convention that folds long s to plain s. NES divides edit count by the longer normalized grapheme sequence and subtracts the result from one. Word F1 counts overlapping tokens, with Han characters counted individually. CER reuses the same normalized text and grapheme edits, divided by reference length. We computed CER for all four readers from their private cached replies because the earlier Wave 1 summaries reported NES and word F1. The replay reproduced the prior NES, word F1 and coverage on all 12 comparison rows. Any empty, invalid or capped reading scores as an empty transcription. All means weight the pages equally. The intervals resample pages 10,000 times (seed 52) and describe variation within these sampled editions. [Shared normalization and scorer](../../scripts/segbench/ocr_panel_score.py).
- **Collection.** 160 OCR requests, at most 3 in flight, with no transport retries. The sweep took 17.2 minutes after the one-page pilot, and the median successful request took 12.2 seconds. The CLI reported 272,776 output tokens. The weekly quota reading moved from 57.9% remaining to 56.4%. The five-hour reading moved from 88.5% to 81.7%. The account readings include all subscription activity during the sweep.

The cache holds the collection and scoring scripts, scan-identity receipts and raw replies at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261213-wave1-hydrogen/`. The checked-in data contains scores and run totals. [Aggregate data](ext-wave1-hydrogen-20261213.json).
