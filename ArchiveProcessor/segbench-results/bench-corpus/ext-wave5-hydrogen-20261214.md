# Gemini 4 Hydrogen Low on the frozen Wave 5 extension

The N27 measurement applies to the retired *Popol Wuj* draw. [Retirement receipt](../../../execution-plans/items/W52.bench-source-memorization-audit.md#n27-n28-and-n36-retirements--2026-12-14).

The N13 result applies to the retired Vienna Syriac Gospel pages.
The [source receipt](n13-n21-source-hygiene.md) records the Serto coverage gap.

December 14, 2026 PT · W52.bench-lang-script-expand-20261214-wave5-hydrogen

Gemini 4 Hydrogen Low scored all **160** frozen scans, with parseable text on **160/160**. The Antigravity subscription run used $0 API spend, 0 Colab compute units and no Mac-heavy lock.

Higher normalized edit similarity (NES) and word F1 indicate better agreement with the reference. Lower character error rate (CER) indicates fewer edits per reference character.

| Stratum | With text | Strict NES | 95% NES interval | Word F1 | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| N13 · 16th-century Syriac handwriting | 40/40 | 8.54% | 3.89%–14.21% | 4.90% | 93.51% |
| L10 · Historical Polish print | 40/40 | 97.69% | 97.37%–97.99% | 89.87% | 2.37% |
| N27 · Popol Wuj manuscript | 40/40 | 88.91% | 88.30%–89.46% | 63.09% | 11.13% |
| N16 · Armenian poetry in print | 40/40 | 98.20% | 97.92%–98.47% | 97.35% | 1.81% |

## Matched comparisons

The GPT-6.2 Sol comparison uses the same 40 scans in each row. Positive NES differences favor Hydrogen. The paired intervals resample the same pages for both readers.

| Stratum | Sol strict NES | Sol word F1 | Sol CER | Hydrogen minus Sol NES (pp) | 95% paired interval (pp) |
| --- | ---: | ---: | ---: | ---: | ---: |
| N13 | 16.58% | 12.90% | 101.38% | -8.0460 | -16.5606 to +0.1414 |
| L10 | 97.73% | 89.95% | 2.33% | -0.0390 | -0.1056 to +0.0089 |
| N27 | 89.64% | 68.45% | 10.49% | -0.7312 | -1.2126 to -0.2949 |
| N16 | 90.74% | 82.54% | 9.40% | +7.4539 | +6.0732 to +8.9955 |

The largest NES difference was on N13, where Hydrogen scored 8.05 percentage points lower than Sol. The paired intervals include zero for N13 and L10.

Only 8 of the 40 N13 replies contained Syriac letters. All 40 had parseable text. On N16, Hydrogen led Sol by 7.45 percentage points in NES, with a paired interval of +6.07 to +9.00 points.

## Measurement card

- **Selection and truth.** The four requested strata contribute all 40 of their frozen full-size scans. We checked each scan and reference against the manifest before collection and again before scoring. N13 uses the Vienna HTR Winter School’s PAGE transcriptions for ÖNB Cod. Syr. 1. L10 uses validated Polish Wikisource revisions for two Warsaw editions from 1891 and 1908. N27 uses the pinned Multepal transcription of 40 folio sides from Newberry Library Ayer MS 1515. N16 uses five validated and 35 proofread Armenian Wikisource pages of Kurghinian’s 1907 verse. [Frozen manifest](https://github.com/charlesapetersen/Archive-Lab/blob/abb9bd2c3dc053a19cc1fd1b5713a098582442f2/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl) · [N13 truth](ext-n13-gpt-6.2-sol.md#measurement-card) · [L10 truth](ext-l10-gpt-6.2-sol.md#measurement-card) · [N27 truth](ext-n27-gpt-6.2-sol.md#measurement-card) · [N16 truth](ext-n16-gpt-6.2-sol.md#measurement-card).
- **Prompt and parsing.** The signed-in Antigravity CLI reported exact `gemini-4-hydrogen-low` and one image read on every completed page. Each request staged one full scan and used the unchanged `ocr_panel.PROMPT` and the shared `KIND` / `TABLE` / `TEXT` parser from Wave 1. Antigravity uses the subscription CLI’s decoding settings. The matched Sol replies came from the existing low-effort subscription runs with the same panel prompt. [Wave 4 method](ext-wave4-hydrogen-20261214.md#measurement-card) · [Earlier Hydrogen results on the 895 public and 96 owner pages](../ocr-hydrogen-complete.md) · [Sol harness](../../scripts/segbench/corpus/n7_sol.py).
- **Scores and noise.** The `extension-v1` normalization keeps historical letter forms for these strata. NES subtracts edits divided by the longer normalized grapheme sequence from one. Word F1 counts overlapping tokens regardless of order. CER divides the same grapheme edits by the reference length. Empty or invalid transcriptions score as empty. Page means weight each scan equally. We replayed the four Sol runs and reproduced their published NES, word F1 and coverage, then computed matched CER. The intervals use 10,000 page bootstrap samples with seed 52. The intervals estimate variation across pages in these editions. Repeat-run variability remains unmeasured. [Shared normalization and scorer](../../scripts/segbench/ocr_panel_score.py).
- **Scope.** N13 references include selected Syriac diacritics, folio numbers and annotated marginalia. N27 references put K’iche’ before historical Spanish and omit marginalia and editorial expansions. The scores measure agreement with these particular transcriptions and their reading order. Either reader’s training exposure to the scans and references is unknown.
- **Collection.** 160 OCR requests with at most 3 in flight and 0 transport retries. Collection took 17.3 minutes after the pilot. The median completed request took 11.4 seconds, and the CLI reported 211,679 output tokens. The account readings moved from 55.8% to 56.9% weekly used, with a peak of 56.9% across 56 readings. Five-hour usage moved from 6.6% to 10.7%. The collector checked live quota before dispatching each group and reserved one percentage point below the 72% weekly cap. These readings include other subscription activity during the sweep.

The private cache holds compact checkpoints with raw replies, per-page scores, hashes and the replay procedure at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-wave5-hydrogen/`. [Aggregate data](ext-wave5-hydrogen-20261214.json).
