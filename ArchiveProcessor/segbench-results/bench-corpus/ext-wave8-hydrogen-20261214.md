# Gemini 4 Hydrogen Low on the frozen Wave 8 extension

December 14, 2026 PT · W52.bench-lang-script-expand-20261214-wave8-hydrogen

Gemini 4 Hydrogen Low scored all **120** frozen scans, with parseable text on **119/120**. The Antigravity subscription run used $0 API spend, 0 Colab compute units and zero Mac-heavy-lock acquisitions.

Higher normalized edit similarity (NES) and word F1 indicate closer agreement with the reference. Lower character error rate (CER) indicates fewer edits per reference character.

| Stratum | With text | With target script | Strict NES | 95% NES interval | Word F1 | CER |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| L13 · 1893 Buenos Aires scientific periodical | 39/40 | 39/40 | 95.02% | 89.71%–97.95% | 92.60% | 5.00% |
| L15 · Ål parish register openings, 1692–1720 | 40/40 | 40/40 | 64.26% | 59.64%–68.90% | 58.78% | 37.99% |
| N15 · Hausa Ajami poetry from northern Nigeria | 40/40 | 29/40 | 21.40% | 16.97%–25.93% | 1.55% | 82.89% |

L13 scored 97.45% NES on 39 parseable replies. The strict score counts 1 punctuation-only reply as zero.

## Matched comparisons

Each comparison uses the same 40 scans for both readers. Positive differences favor Hydrogen. The paired intervals resample the same pages for both readers.

| Stratum | Sol strict NES | Sol word F1 | Hydrogen minus Sol NES (pp) | 95% paired interval (pp) |
| --- | ---: | ---: | ---: | ---: |
| L13 | 97.53% | 94.95% | -2.5066 | -7.4247 to -0.0019 |
| L15 | 69.91% | 65.89% | -5.6516 | -10.1076 to -0.7506 |
| N15 | 9.42% | 0.28% | +11.9771 | +7.5120 to +16.4481 |

The largest NES difference was on N15, where Hydrogen scored 11.98 percentage points higher than GPT-6.2 Sol. All three paired intervals exclude zero.

The punctuation-only reply accounts for most of the L13 gap. On the 39 scans with Hydrogen text, Hydrogen averaged 97.45% and Sol averaged 97.53%. The strict comparison above includes all 40 scans.

On L13, Hydrogen scored 95.01% NES on 32 prose pages and 95.04% on 8 pages containing tables. The target-script column counts replies containing at least one letter in the expected script. On N15, Hydrogen included Arabic-script letters on 29/40 scans, compared with 35/40 for Sol. Word F1 remained below 2% for both readers.

## Measurement card

- **Selection and truth.** Each stratum contributes all 40 frozen scans. The repo converters rebuilt the scans and references from the pinned local source receipts on the internal SSD. Both assets passed the manifest SHA-256 check before collection and again before scoring. L13 uses validated Spanish Wikisource references. L15 uses volunteer PAGE transcriptions from the Danish National Archives’ DiEm HTR release. N15 uses manual ALTO transcriptions from version 2 of the Ajami Handwritten Text Recognition Dataset. [Frozen manifest](manifest-ext-v1.jsonl) · [L13 truth](ext-l13-gpt-6.2-sol.md#measurement-card) · [L15 truth](ext-l15-gpt-6.2-sol.md#measurement-card) · [N15 truth](ext-n15-gpt-6.2-sol.md#measurement-card).
- **Prompt and parsing.** The signed-in Antigravity CLI reported exact `gemini-4-hydrogen-low` and one read of the staged scan for every scored page. Each request used one full scan, the unchanged `ocr_panel.PROMPT`, and the shared `KIND` / `TABLE` / `TEXT` parser. Antigravity uses the subscription CLI’s decoding settings. The existing low-effort Sol runs used the same panel prompt. [Wave 7 method](ext-wave7-hydrogen-20261214.md#measurement-card) · [Sol harness](../../scripts/segbench/corpus/n7_sol.py).
- **Scores and noise.** The shared `extension-v1` normalization keeps historical letter forms. NES subtracts grapheme edits divided by the longer normalized text from one. CER divides the same edits by the reference length. Word F1 measures token overlap regardless of order. Each scan has equal weight. Empty or invalid transcriptions score as empty. The committed Sol page scores reproduce the published NES and word F1. CER is available for Hydrogen. The intervals use 10,000 page bootstrap samples and seed 52. They estimate variation across the selected pages. Repeat-run variability remains unmeasured. [Shared scorer](../../scripts/segbench/ocr_panel_score.py).
- **Scope.** The L13 references keep printed folios, notes and table text in source row order. L15 scores each complete opening in PAGE reading order and retains the source’s abbreviations and unclear and line-break marks. The N15 reference preserves Hausa Ajami spelling, diacritics and page numerals. Prior training exposure to these public materials is unknown for both readers.
- **Collection.** 121 OCR requests with at most 3 in flight and 0 transport retries. One L13 request failed the single-image-read check. The collector resumed from the verified replies and reran that page with the same settings. Elapsed time after the pilot was 13.7 minutes, including the restart. Median completed request time was 13.1 seconds. Antigravity reported 184,322 output tokens. Weekly usage moved from 59.8% to 61.0%, with a peak of 61.5% across 42 live checks. Five-hour usage moved from 21.6% to 26.1%. The collector checked quota before each group and reserved one weekly percentage point below the 72% cap. Account readings also include other subscription activity.

The private cache holds compact JSONL and score checkpoints for offline replay at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-wave8-hydrogen/`. [Aggregate data](ext-wave8-hydrogen-20261214.json).
