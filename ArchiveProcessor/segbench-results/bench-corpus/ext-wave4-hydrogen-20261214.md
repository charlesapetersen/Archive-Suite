# Gemini 4 Hydrogen Low on the frozen Wave 4 extension

The N12 rows below are historical measurements on the two retired novel
editions. The active Vietnamese survey has its own [measurement
card](ext-n12-gpt-6.2-sol.md). The [frozen novel
manifest](https://github.com/charlesapetersen/Archive-Lab/blob/2407692d5/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl)
preserves the original input IDs and digests.

The original N10 sample is now a historical diagnostic. Its scores apply to the retired Lahore and Calcutta pages and are excluded from the active N10 comparisons. [Frozen N10 measurement](https://github.com/charlesapetersen/Archive-Lab/blob/bd4e0b5f81c8bfc4014d45764b4188cfcf8139a1/ArchiveProcessor/segbench-results/bench-corpus/ext-n10-gpt-6.2-sol.md).

December 14, 2026 PT · W52.bench-lang-script-expand-20261214-wave4-hydrogen

Gemini 4 Hydrogen Low scored all **160** frozen scans, with parseable text on **160/160**. The Antigravity subscription run used $0 API spend, 0 Colab compute units and no Mac-heavy lock.

Higher normalized edit similarity (NES) and word F1 indicate better agreement with the reference. Lower character error rate (CER) indicates fewer edits per reference character.

| Stratum | With text | Strict NES | 95% NES interval | Word F1 | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| N9 · Historical Korean print | 40/40 | 65.73% | 60.35%–71.19% | 89.22% | 43.75% |
| N10 · Urdu Nastaliq print | 40/40 | 90.81% | 89.45%–92.11% | 86.11% | 9.46% |
| N11 · Historical Bengali print | 40/40 | 98.05% | 97.56%–98.45% | 96.97% | 1.99% |
| N12 · Vietnamese Quốc ngữ print | 40/40 | 99.00% | 98.82%–99.17% | 97.18% | 1.00% |

## Matched comparisons

The GPT-6.2 Sol comparison uses the same 40 scans in each row, including the retired novels for N12. Positive NES differences favor Hydrogen. The paired intervals resample the same pages for both readers.

| Stratum | Sol strict NES | Sol word F1 | Sol CER | Hydrogen minus Sol NES (pp) | 95% paired interval (pp) |
| --- | ---: | ---: | ---: | ---: | ---: |
| N9 | 74.77% | 92.19% | 32.74% | -9.0377 | -12.4352 to -5.8693 |
| N10 | 89.55% | 84.82% | 10.66% | +1.2556 | +0.3715 to +2.2209 |
| N11 | 97.75% | 96.02% | 2.29% | +0.3022 | -0.1352 to +0.7319 |
| N12 | 98.55% | 95.22% | 1.46% | +0.4569 | +0.3255 to +0.6073 |

The largest NES difference was on N9, where Hydrogen scored 9.04 percentage points lower than Sol. The paired intervals include zero for N11.

Within N9, Hydrogen averaged 49.98% NES and 90.55% word F1 on the ten geography textbook scans. The gap between sequence similarity and token overlap was smaller on the ten novella scans, which averaged 89.02% NES and 95.20% word F1.

## Measurement card

- **Selection and truth.** The four requested strata contribute all 40 of their frozen full-size scans. We checked each scan and reference against the manifest before collection and again before scoring. The references come from pinned, proofread Wikisource transcriptions. N9 spans four Korean books from c. 1897–1923, including ten two-page woodblock spreads. N10 pairs two Urdu editions from around 1900. N11 pairs Bengali verse and short stories from 1887 and 1894. N12 pairs two Vietnamese novels from 1925 and 1930. [Frozen manifest](https://github.com/charlesapetersen/Archive-Lab/blob/2407692d5/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl) · [N9 truth](ext-n9-gpt-6.2-sol.md#measurement-card) · [Historical N10 truth](https://github.com/charlesapetersen/Archive-Lab/blob/bd4e0b5f81c8bfc4014d45764b4188cfcf8139a1/ArchiveProcessor/segbench-results/bench-corpus/ext-n10-gpt-6.2-sol.md#measurement-card) · [N11 truth](ext-n11-gpt-6.2-sol.md#measurement-card) · [Historical N12 truth](https://github.com/charlesapetersen/Archive-Lab/blob/2407692d5/ArchiveProcessor/segbench-results/bench-corpus/ext-n12-gpt-6.2-sol.md#measurement-card).
- **Prompt and parsing.** The signed-in Antigravity CLI reported exact `gemini-4-hydrogen-low` and one image read on every completed page. Each request staged one full scan and used the unchanged `ocr_panel.PROMPT` and the shared `KIND` / `TABLE` / `TEXT` parser from Wave 1. Antigravity uses the subscription CLI’s decoding settings. The matched Sol replies came from the existing low-effort subscription runs with the same panel prompt. [Wave 3 method](ext-wave3-hydrogen-20261213.md#measurement-card) · [Sol harness](../../scripts/segbench/corpus/n7_sol.py).
- **Scores and noise.** The `extension-v1` normalization keeps historical letter forms for these strata. NES subtracts edits divided by the longer normalized grapheme sequence from one. Word F1 counts overlapping tokens, treating Han characters and precomposed Hangul syllables as individual tokens. CER divides the same grapheme edits by the reference length. Empty or invalid transcriptions score as empty. Page means weight each scan equally. We replayed the four Sol runs and reproduced their published NES, word F1 and coverage, then computed matched CER. The intervals use 10,000 page bootstrap samples with seed 52. Each successful page was read once, so the intervals estimate variation across pages in these editions. [Shared normalization and scorer](../../scripts/segbench/ocr_panel_score.py).
- **Scope.** N9 references read columns right to left, with the right leaf first on spreads. Word F1 measures overlap regardless of order. All 40 N12 leaves appear in VietAge-OCR, including 34 in its training split and six in its test split. Exposure of either reader to those editions or references during training is unknown.
- **Collection.** 160 OCR requests with at most 3 in flight and 0 transport retries. Collection took 14.7 minutes after the pilot. The median completed request took 11.8 seconds, and the CLI reported 199,183 output tokens. The account readings moved from 54.7% to 55.8% weekly used, with a peak of 55.8% across 56 readings. Five-hour usage moved from 2.0% to 5.5%. The collector checked live quota before dispatching each group and reserved one percentage point below the 72% weekly cap. These readings include other subscription activity during the sweep.

The private cache holds compact checkpoints with raw replies, per-page scores, hashes and the replay procedure at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-wave4-hydrogen/`. [Aggregate data](ext-wave4-hydrogen-20261214.json).
