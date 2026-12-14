# Gemini 4 Hydrogen Low on the frozen Wave 2 extension

December 13, 2026 PT · W52.bench-lang-script-expand-20261213-wave2-hydrogen

Gemini 4 Hydrogen Low scored all **160** frozen scans, with parseable text on **160/160**. The Antigravity subscription run used $0 API spend, 0 Colab compute units and no Mac-heavy lock.

Higher normalized edit similarity (NES) and word F1 indicate better agreement with the reference. Lower character error rate (CER) indicates fewer edits per reference character.

| Stratum | With text | Strict NES | 95% NES interval | Word F1 | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| E3 · Degraded English typescripts | 40/40 | 95.66% | 93.06%–97.73% | 97.88% | 4.38% |
| E4 · French and Italian print | 40/40 | 98.77% | 98.44%–99.06% | 95.02% | 1.24% |
| E5 · German Antiqua print | 40/40 | 99.40% | 99.26%–99.53% | 97.38% | 0.60% |
| E7 · Pre-reform Russian print | 40/40 | 97.50% | 96.80%–97.90% | 93.10% | 2.60% |

## Matched comparisons

The GPT-6.2 Sol comparison uses the same 40 scans in each row. Positive NES differences favor Hydrogen. The paired intervals resample the same pages for both readers.

| Stratum | Sol strict NES | Sol word F1 | Sol CER | Hydrogen minus Sol NES (pp) | 95% paired interval (pp) |
| --- | ---: | ---: | ---: | ---: | ---: |
| E3 | 95.53% | 97.46% | 4.56% | +0.1205 | -0.2032 to +0.5428 |
| E4 | 98.38% | 92.92% | 1.64% | +0.3937 | +0.1106 to +0.7208 |
| E5 | 99.41% | 97.42% | 0.59% | -0.0084 | -0.0188 to -0.0006 |
| E7 | 97.34% | 92.37% | 2.76% | +0.1538 | +0.0721 to +0.2447 |

Strict NES differed by less than 0.40 percentage points on each stratum. The paired interval for degraded English typescripts spans zero.

## Measurement card

- **Selection and truth.** The four requested strata contribute all 40 of their frozen full-size scans. We checked each scan and reference against the manifest before collection and again before scoring. E3 uses Library of Congress By the People volunteer transcriptions reviewed against the scans, with layout conventions that matter for tables and indexes. E4, E5 and E7 use pinned, validated Wikisource readings in French and Italian, German, and pre-reform Russian respectively. [Frozen manifest](manifest-ext-v1.jsonl) · [E3 truth](ext-e3-gpt-6.2-sol.md#measurement-card) · [E4 truth](ext-e4-gpt-6.2-sol.md#measurement-card) · [E5 truth](ext-e5-gpt-6.2-sol.md#measurement-card) · [E7 truth](ext-e7-gpt-6.2-sol.md#measurement-card).
- **Prompt and parsing.** The signed-in Antigravity CLI reported exact `gemini-4-hydrogen-low` and one image read on every completed page. Each request staged one full scan and used the unchanged `ocr_panel.PROMPT` and the shared `KIND` / `TABLE` / `TEXT` parser from Wave 1. Antigravity uses the subscription CLI’s decoding settings. The matched Sol replies came from the existing low-effort subscription runs with the same panel prompt. [Wave 1 method](ext-wave1-hydrogen-20261213.md#measurement-card) · [Sol harness](../../scripts/segbench/corpus/n7_sol.py).
- **Scores and noise.** The `extension-v1` normalization keeps historical letter forms for these strata. NES subtracts edits divided by the longer normalized grapheme sequence from one. Word F1 counts overlapping tokens. CER divides the same grapheme edits by the reference length. Empty or invalid transcriptions score as empty. Page means weight each scan equally. We replayed the four Sol runs and reproduced their published NES, word F1 and coverage, then computed matched CER. The intervals use 10,000 page bootstrap samples with seed 52. Each successful page was read once, so the intervals estimate variation across pages in these editions. [Shared normalization and scorer](../../scripts/segbench/ocr_panel_score.py).
- **Scope.** Reader training exposure to the scan and reference editions is unknown. E3 measures transcription through flattened text, so table structure and reading order warrant separate evaluation. The run covers E3, E4, E5 and E7 as a subscription slice of the ongoing expansion.
- **Collection.** 160 OCR requests with at most 3 in flight and 0 transport retries. Collection took 13.0 minutes after the pilot. The median completed request took 12.1 seconds, and the CLI reported 221,143 output tokens. The account readings moved from 56.0% to 54.3% weekly remaining and 80.0% to 74.8% five-hour remaining. These readings include other subscription activity during the sweep.

The private cache holds the collection and scoring scripts, hashes, raw replies and per-page scores at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261213-wave2-hydrogen/`. [Aggregate data](ext-wave2-hydrogen-20261213.json).
