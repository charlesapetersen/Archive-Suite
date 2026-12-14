# Gemini 4 Hydrogen Low on the frozen Wave 9 extension

December 14, 2026 PT · W52.bench-lang-script-expand-20261214-wave9-hydrogen

Gemini 4 Hydrogen Low scored all **160** scans, with parseable text on **159/160**. The Antigravity subscription run used $0 API spend, 0 Colab compute units and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per reference character. Word F1 is the primary measure for E16 because its references order articles by source ID and the OCR prompt asks for printed reading order.

| Stratum | With text | With target script | Strict NES | 95% NES interval | Word F1 | 95% word F1 interval | CER |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| E16 · Indonesian newspapers, 1960–1965 | 40/40 | 40/40 | 34.26% | 32.38%–36.31% | 79.28% | 76.28%–82.10% | 76.18% |
| N22 · Gujarati book print, 1923 and 1929 | 40/40 | 40/40 | 98.59% | 98.36%–98.79% | 96.84% | 96.30%–97.33% | 1.42% |
| N14 · Ge’ez manuscript folios from Gondar, 1837–1839 | 39/40 | 39/40 | 72.28% | 67.91%–75.09% | 71.78% | 67.07%–75.31% | 27.73% |
| E11 · Western Yiddish print from Amsterdam, 1737 | 40/40 | 40/40 | 87.78% | 87.06%–88.48% | 60.96% | 58.55%–63.35% | 12.23% |

N14 scored 74.13% NES on 39 parseable replies. The reply for folio 42r omitted the expected fields and contained zero Ethiopic letters. It scored as empty.

## Matched comparisons

Each row uses the same 40 pages and OCR prompt for both readers. Positive differences favor Hydrogen. The paired 95% intervals resample the same pages for both readers.

| Stratum | Sol strict NES | Sol word F1 | Hydrogen minus Sol NES (pp) | Hydrogen minus Sol word F1 (pp) |
| --- | ---: | ---: | ---: | ---: |
| E16 | 35.60% | 86.38% | -1.33 (-3.45 to +0.98) | -7.10 (-8.27 to -5.95) |
| N22 | 98.06% | 95.10% | +0.53 (+0.29 to +0.77) | +1.73 (+1.14 to +2.37) |
| N14 | 70.72% | 67.75% | +1.56 (-2.21 to +4.08) | +4.03 (-0.21 to +7.52) |
| E11 | 90.95% | 69.02% | -3.16 (-3.84 to -2.50) | -8.06 (-10.14 to -6.08) |

On E16, Hydrogen’s word F1 was 7.10 percentage points lower than Sol. The paired interval excludes zero. The largest character-sequence difference among the other three draws was E11, where Hydrogen was 3.16 percentage points lower than Sol. The paired interval excludes zero.

Both paired intervals favor Hydrogen on N22. Both paired intervals include zero on N14.

## Measurement card

- Each draw contributes all 40 frozen pages. The repository converters rebuilt the pairs on the internal SSD. All 160 images and 160 references matched the frozen SHA-256 digests before collection and again before scoring. E16 uses 536 manual newspaper article transcriptions. N22 uses validated Gujarati Wikisource body text. N14 uses the Beta maṣāḥǝft scholarly edition of *The Acts of Lālibalā*. E11 uses the corrected YidTakNL page references. [Frozen manifest](manifest-ext-v1.jsonl) · [E16 reconstruction](README.md#e16--indonesian-newspapers-19601965) · [N22 reconstruction](README.md#n22--gujarati-book-print-19231929) · [N14 reconstruction](README.md#n14--geez-manuscript-handwriting-18371839) · [E11 reconstruction](README.md#e11--western-yiddish-vaybertaytsh-print-1737).
- The signed-in Antigravity CLI reported exact `gemini-4-hydrogen-low` and one completed read of the staged JPEG for each scored page. Each reader used the stratum-specific transcription prompt in `n7_sol.PROMPTS` and the shared `KIND` / `TABLE` / `TEXT` parser. The Antigravity and Codex subscriptions supply their own decoding settings. [Prompts and Sol harness](../../scripts/segbench/corpus/n7_sol.py).
- The shared `extension-v1` normalization retains historical letter forms. NES subtracts the ratio of grapheme edits to the longer normalized text length from one. CER divides edits by the reference length. The N14 word F1 uses Ethiopic punctuation as word boundaries and joins line wraps within words, as in the Sol report. Every page has equal weight. Unparseable replies score as empty. Target-script coverage counts replies with at least one letter in the expected script. The 95% intervals use 10,000 page bootstrap samples and seed 52. They estimate variation across these pages. Repeat-run variability remains unmeasured. [Shared scorer](../../scripts/segbench/ocr_panel_score.py).
- E16 references omit ads and image captions. N22 references omit running heads, folios and watermarks. N14 references cover the two main-text columns. E11 includes the running titles, folio numbers, section markers and catchwords as transcribed by YidTakNL. The bibliographic and contamination audits are recorded in the freeze entries. Model training exposure to these public materials is unknown.
- The collector sent 160 OCR requests with up to 3 in flight. It recorded 0 image-read and 0 transport retries. The collector resumed from verified replies after grouping the slower newspaper requests together. Elapsed time was 27.8 minutes, with a median verified request time of 15.3 seconds. Antigravity reported 561,291 output tokens on verified replies. Weekly usage moved from 62.10% to 64.90% and peaked at 64.90% across 55 checks. Five-hour usage moved from 29.40% to 40.76%. The collector checked quota before each group and reserved a weekly percentage point below the 72% cap. The readings include any other use of the same subscription.

The private cache holds compact JSONL and score checkpoints for offline replay at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-wave9-hydrogen/`. [Aggregate data](ext-wave9-hydrogen-20261214.json).
