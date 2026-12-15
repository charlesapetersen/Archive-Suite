# Gemini 4 Hydrogen Low on the frozen Wave 6 extension

The N21 result applies to the retired Old Zhol facsimiles from the
public ALL-BDRC training split. The [source receipt](n13-n21-source-hygiene.md)
records the Tibetan Uchen coverage gap.

December 14, 2026 PT · W52.bench-lang-script-expand-20261214-wave6-hydrogen

Gemini 4 Hydrogen Low scored all **160** frozen scans, with parseable text on **153/160**. The Antigravity subscription run used $0 API spend, 0 Colab compute units and no Mac-heavy lock.

Higher normalized edit similarity (NES) and word F1 indicate better agreement with the reference. Lower character error rate (CER) indicates fewer edits per reference character.

| Stratum | With text | Strict NES | 95% NES interval | Word F1 | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| N20 · Tamil and English letterpress | 40/40 | 58.70% | 50.23%–67.34% | 77.72% | 44.93% |
| E13 · Japanese kuzushiji earthquake reports | 40/40 | 38.51% | 33.39%–43.71% | 69.18% | 92.48% |
| N21 · Tibetan Uchen woodblock facsimiles | 40/40 | 87.14% | 81.64%–90.75% | 39.20% | 12.98% |
| E15 · Pentagon Papers typescript | 33/40 | 78.26% | 65.72%–89.54% | 80.73% | 22.03% |

E15 averaged 94.85% NES on its 33 usable replies. The strict NES counts 5 copyright refusals and 2 replies that failed parsing as zero.

## Matched comparisons

The GPT-6.2 Sol comparison uses the same 40 scans in each row. Positive NES differences favor Hydrogen. The paired intervals resample the same pages for both readers.

| Stratum | Sol strict NES | Sol word F1 | Hydrogen minus Sol NES (pp) | 95% paired interval (pp) |
| --- | ---: | ---: | ---: | ---: |
| N20 | 60.44% | 76.87% | -1.7408 | -5.0225 to +1.8388 |
| E13 | 53.06% | 75.25% | -14.5472 | -19.6672 to -9.3076 |
| N21 | 24.17% | 4.85% | +62.9688 | +57.1431 to +67.9407 |
| E15 | 95.54% | 97.82% | -17.2828 | -29.7148 to -7.2758 |

The largest NES difference was on N21, where Hydrogen scored 62.97 percentage points higher than Sol. The paired interval for N20 includes zero.

On N20, Hydrogen scored 84.08% NES on 20 vocabulary pages and 33.32% on 20 dialogue pages. On E15, it scored 60.20% on nine pages with tables or contents columns and 83.50% on the other 31. Hydrogen returned Tibetan letters on 39/40 N21 scans.

## Measurement card

- **Selection and truth.** The four requested strata contribute all 40 of their frozen full-size scans. We checked each scan and reference against the manifest before collection and again before scoring. N20 uses 38 proofread and two validated Tamil Wikisource references, with four scan-checked corrections. E13 uses completed Minna de Honkoku transcriptions for University of Tokyo manuscript L000455. N21 uses pinned Asian Classics Input Project references from the ALL-BDRC release. E15 uses 40 validated English Wikisource references matched to the National Archives scans. All reconstruction ran on the internal SSD. For E13, the individual files from the pinned Honkoku revision replaced the incomplete ZIP download and reproduced every frozen reference. [Frozen manifest](https://github.com/charlesapetersen/Archive-Lab/blob/abb9bd2c3dc053a19cc1fd1b5713a098582442f2/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl) · [N20 truth](ext-n20-gpt-6.2-sol.md#measurement-card) · [E13 truth](ext-e13-gpt-6.2-sol.md#measurement-card) · [N21 truth](ext-n21-gpt-6.2-sol.md#measurement-card) · [E15 truth](ext-e15-gpt-6.2-sol.md#measurement-card).
- **Prompt and parsing.** The signed-in Antigravity CLI reported exact `gemini-4-hydrogen-low` and one image read on every completed page. Each request staged one full scan and used the unchanged `ocr_panel.PROMPT` and the shared `KIND` / `TABLE` / `TEXT` parser from Wave 1. Antigravity uses the subscription CLI’s decoding settings. The matched Sol replies came from the existing low-effort subscription runs with the same panel prompt. [Wave 5 method](ext-wave5-hydrogen-20261214.md#measurement-card) · [Earlier Hydrogen results on the 895 public and 96 owner pages](../ocr-hydrogen-complete.md) · [Sol harness](../../scripts/segbench/corpus/n7_sol.py).
- **Scores and noise.** The `extension-v1` normalization keeps historical letter forms for these strata. NES subtracts edits divided by the longer normalized grapheme sequence from one. Word F1 counts overlapping tokens regardless of order. CER divides the same grapheme edits by the reference length. Empty or invalid transcriptions score as empty. Page means weight each scan equally. Sol comparisons use the committed per-page NES and word F1, matched by frozen page ID and checked against the published totals. The committed Sol page scores omit CER. The intervals use 10,000 page bootstrap samples with seed 52. The intervals estimate variation across pages in these editions. Repeat-run variability remains unmeasured. [Shared normalization and scorer](../../scripts/segbench/ocr_panel_score.py).
- **Scope.** N20 alternates English and Tamil in its paired references. E13 flattens split-column notes and drops ruby readings. N21 scores six main lines and excludes marginal labels and folios. E15 retains stamps and notes and reads tables across rows. These choices affect sequence scores. Both readers’ training exposure is unknown. N21 is part of the public ALL-BDRC training release.
- **Collection.** 160 OCR requests with at most 3 in flight and 0 transport retries. Collection took 16.3 minutes after the pilot. The median completed request took 12.8 seconds, and the CLI reported 246,318 output tokens. The account readings moved from 57.0% to 58.2% weekly used, with a peak of 58.2% across 55 readings. Five-hour usage moved from 11.0% to 15.0%. The collector checked live quota before dispatching each group and reserved one percentage point below the 72% weekly cap. These readings include other subscription activity during the sweep.

The private cache holds compact checkpoints with raw replies, per-page scores, hashes and the replay procedure at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-wave6-hydrogen/`. [Aggregate data](ext-wave6-hydrogen-20261214.json).
