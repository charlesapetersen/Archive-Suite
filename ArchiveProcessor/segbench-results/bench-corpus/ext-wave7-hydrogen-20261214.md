# Gemini 4 Hydrogen Low on the frozen Wave 7 extension

The N28 measurement applies to the retired Jerusalem New Testament draw. [Retirement receipt](../../../execution-plans/items/W52.bench-source-memorization-audit.md#n27-n28-and-n36-retirements--2026-12-14).

December 14, 2026 PT · W52.bench-lang-script-expand-20261214-wave7-hydrogen

Gemini 4 Hydrogen Low scored all **160** frozen scans, with parseable text on **160/160**. The Antigravity subscription run used $0 API spend, 0 Colab compute units and no Mac-heavy lock.

Higher normalized edit similarity (NES) and word F1 indicate better agreement with the reference. Lower character error rate (CER) indicates fewer edits per reference character.

| Stratum | With text | With target script | Strict NES | 95% NES interval | Word F1 | CER |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| N23 · Siamese diplomatic print | 40/40 | 40/40 | 95.30% | 94.75%–95.80% | 42.30% | 4.83% |
| N28 · Medieval Syriac manuscript openings | 40/40 | 2/40 | 0.16% | 0.12%–0.21% | 0.00% | 99.84% |
| N25 · Javanese book print | 40/40 | 20/40 | 4.85% | 3.58%–6.22% | 0.72% | 96.82% |
| E12 · Republican Chinese gazette | 40/40 | 40/40 | 81.95% | 78.23%–85.17% | 97.30% | 18.10% |

## Matched comparisons

The GPT-6.2 Sol comparison uses the same 40 scans in each row. Positive NES differences favor Hydrogen. The paired intervals resample the same pages for both readers.

| Stratum | Sol strict NES | Sol word F1 | Hydrogen minus Sol NES (pp) | 95% paired interval (pp) |
| --- | ---: | ---: | ---: | ---: |
| N23 | 95.88% | 44.43% | -0.5730 | -0.8515 to -0.2993 |
| N28 | 22.76% | 22.35% | -22.5938 | -29.0977 to -16.5884 |
| N25 | 5.89% | 2.45% | -1.0454 | -2.3649 to +0.2729 |
| E12 | 82.89% | 96.64% | -0.9460 | -3.6724 to +1.3103 |

The largest NES difference was on N28, where Hydrogen scored 22.59 percentage points lower than Sol. The paired intervals include zero for N25 and E12.

N28 replies used an illegibility marker on 40/40 openings and included Arabic letters on 26/40. The target-script column counts any reply with at least one letter in the expected script.

On N25, Hydrogen scored 5.31% NES on the 21 pages from 1922 and 4.34% on the 19 from 1927. On E12, it scored 84.81% on 32 prose pages and 70.51% on eight full-page tables.

## Measurement card

- **Selection and truth.** The four requested strata contribute all 40 of their frozen full-size scans. We checked each scan and reference against the manifest before collection and again before scoring. N23 uses proofread Thai Wikisource pages from the 1923 Bangkok edition. N28 uses the Vienna HTR Winter School’s corrected PAGE transcriptions of Saint Mark’s Monastery MS 36. N25 uses validated Wikisumber pages from two Javanese editions. E12 uses ten validated and thirty proofread Chinese Wikisource references from four 1912 issues. All reconstruction ran in internal SSD staging using the corpus converters. [Frozen manifest](https://github.com/charlesapetersen/Archive-Lab/blob/2407692d52935849c42ccc5ddfe2295eceb79d5d/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl) · [N23 truth](ext-n23-gpt-6.2-sol.md#measurement-card) · [N28 truth](ext-n28-gpt-6.2-sol.md#measurement-card) · [N25 truth](ext-n25-gpt-6.2-sol.md#measurement-card) · [E12 truth](ext-e12-gpt-6.2-sol.md#measurement-card).
- **Prompt and parsing.** The signed-in Antigravity CLI reported exact `gemini-4-hydrogen-low` and one image read on every completed page. Each request staged one full scan and used the unchanged `ocr_panel.PROMPT` and the shared `KIND` / `TABLE` / `TEXT` parser from Wave 1. Antigravity uses the subscription CLI’s decoding settings. The matched Sol replies came from the existing low-effort subscription runs with the same panel prompt. [Wave 6 method](ext-wave6-hydrogen-20261214.md#measurement-card) · [Earlier Hydrogen results on the 895 public and 96 owner pages](../ocr-hydrogen-complete.md) · [Sol harness](../../scripts/segbench/corpus/n7_sol.py).
- **Scores and noise.** The `extension-v1` normalization keeps historical letter forms for these strata. NES subtracts edits divided by the longer normalized grapheme sequence from one. Word F1 counts overlapping tokens regardless of order. CER divides the same grapheme edits by the reference length. Empty or invalid transcriptions score as empty. Page means weight each scan equally. Sol comparisons use the committed per-page NES and word F1, matched by frozen page ID and checked against the published totals. The committed Sol page scores omit CER. The intervals use 10,000 page bootstrap samples with seed 52. The intervals estimate variation across pages in these editions. Repeat-run variability remains unmeasured. [Shared normalization and scorer](../../scripts/segbench/ocr_panel_score.py).
- **Scope.** The Thai reference includes printed notes and omits later library stamps. The Syriac reference scores both pages of an opening in the published reading order and omits vowel dots. The Javanese scans retain illustrations, while the reference contains the published text. The gazette references retain printed headings, folios and Wikisource’s sequence for tables. Thai and Javanese word F1 depend on whitespace tokenization. Training exposure to these public sources is unknown for both readers.
- **Collection.** 162 OCR requests with at most 3 in flight and 2 transport retries. Collection took 21.8 minutes after the pilot. The median completed request took 11.6 seconds, and the CLI reported 162,231 output tokens. The account readings moved from 58.5% to 59.8% weekly used, with a peak of 59.9% across 58 readings. Five-hour usage moved from 16.2% to 21.6%. The collector checked live quota before dispatching each group and reserved one percentage point below the 72% weekly cap. These readings include other subscription activity during the sweep.

The private cache holds compact checkpoints with raw replies, per-page scores, hashes and the replay procedure at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-wave7-hydrogen/`. [Aggregate data](ext-wave7-hydrogen-20261214.json).
