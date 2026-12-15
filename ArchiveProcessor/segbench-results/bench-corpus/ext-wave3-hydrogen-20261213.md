# Gemini 4 Hydrogen Low on the frozen Wave 3 extension

The E10 measurement applies to the retired CHI-KNOW-PO training pages. The
[source audit](e10-l16-source-hygiene.md#e10--coverage-gap-after-retirement)
records the coverage gap and the candidate checks.

December 14, 2026 PT · W52.bench-lang-script-expand-20261213-wave3-hydrogen

Gemini 4 Hydrogen Low scored all **160** frozen scans, with parseable text on **159/160**. The Antigravity subscription run used $0 API spend, 0 Colab compute units and no Mac-heavy lock.

Higher normalized edit similarity (NES) and word F1 indicate better agreement with the reference. Lower character error rate (CER) indicates fewer edits per reference character.

| Stratum | With text | Strict NES | 95% NES interval | Word F1 | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| E8 · Polytonic Greek print | 40/40 | 97.16% | 96.62%–97.66% | 93.94% | 2.93% |
| E9 · Historical Hebrew print | 39/40 | 94.63% | 89.06%–97.80% | 92.25% | 5.46% |
| E10 · Qing vertical Chinese woodblock print | 40/40 | 81.03% | 76.95%–85.06% | 94.08% | 19.01% |
| N8 · Qajar Persian | 40/40 | 92.10% | 88.56%–94.71% | 82.03% | 7.95% |

E9 averaged 97.05% NES on its 39 usable replies. The strict NES includes 1 punctuation-only reply at zero.

## Matched comparisons

The GPT-6.2 Sol comparison uses the same 40 scans in each row. Positive NES differences favor Hydrogen. The paired intervals resample the same pages for both readers.

| Stratum | Sol strict NES | Sol word F1 | Sol CER | Hydrogen minus Sol NES (pp) | 95% paired interval (pp) |
| --- | ---: | ---: | ---: | ---: | ---: |
| E8 | 97.33% | 95.51% | 2.78% | -0.1668 | -0.4624 to +0.1373 |
| E9 | 97.35% | 95.60% | 2.74% | -2.7214 | -7.6357 to -0.0520 |
| E10 | 83.03% | 95.51% | 17.19% | -1.9986 | -3.8984 to -0.2239 |
| N8 | 87.32% | 79.82% | 12.94% | +4.7782 | +2.3450 to +6.8466 |

The largest NES difference was on N8, where Hydrogen scored 4.78 percentage points higher than Sol. The paired intervals include zero for E8.

## Measurement card

- **Selection and truth.** The four requested strata contribute all 40 of their frozen full-size scans. We checked each scan and reference against the manifest before collection and again before scoring. E8, E9 and N8 use pinned, validated Wikisource readings. The Greek references retain polytonic marks. The Hebrew references include German Fraktur on seven bilingual pages. The Persian sources include one handwritten firman among 39 print pages. E10 uses the published CHI-KNOW-PO references, which place main text regions before other annotated regions. [Frozen manifest](manifest-ext-v1.jsonl) · [E8 truth](ext-e8-gpt-6.2-sol.md#measurement-card) · [E9 truth](ext-e9-gpt-6.2-sol.md#measurement-card) · [E10 truth](ext-e10-gpt-6.2-sol.md#measurement-card) · [N8 truth](ext-n8-gpt-6.2-sol.md#measurement-card).
- **Prompt and parsing.** The signed-in Antigravity CLI reported exact `gemini-4-hydrogen-low` and one image read on every completed page. Each request staged one full scan and used the unchanged `ocr_panel.PROMPT` and the shared `KIND` / `TABLE` / `TEXT` parser from Wave 1. Antigravity uses the subscription CLI’s decoding settings. The matched Sol replies came from the existing low-effort subscription runs with the same panel prompt. [Wave 2 method](ext-wave2-hydrogen-20261213.md#measurement-card) · [Sol harness](../../scripts/segbench/corpus/n7_sol.py).
- **Scores and noise.** The `extension-v1` normalization keeps historical letter forms for these strata. NES subtracts edits divided by the longer normalized grapheme sequence from one. Word F1 counts overlapping tokens, treating Han characters as individual tokens. CER divides the same grapheme edits by the reference length. Empty or invalid transcriptions score as empty. Page means weight each scan equally. We replayed the four Sol runs and reproduced their published NES, word F1 and coverage, then computed matched CER. The intervals use 10,000 page bootstrap samples with seed 52. Each successful page was read once, so the intervals estimate variation across pages in these editions. [Shared normalization and scorer](../../scripts/segbench/ocr_panel_score.py).
- **Scope.** Reader training exposure to the scan and reference editions is unknown. On E10, NES depends on how the reader orders the main text and commentary, and word F1 measures overlap regardless of order. The N8 firman is a single handwriting example.
- **Collection.** 160 OCR requests with at most 3 in flight and 0 transport retries. Collection took 17.8 minutes after the pilot. The median completed request took 13.6 seconds, and the CLI reported 266,240 output tokens. The account readings moved from 46.2% to 47.3% weekly used, with a peak of 47.7% across 55 readings. Five-hour usage moved from 29.0% to 33.5%. The collector checked live quota before dispatching each group and reserved one percentage point below the 75% weekly cap. These readings include other subscription activity during the sweep.

The private cache holds the collection and scoring scripts, hashes, raw replies and per-page scores at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261213-wave3-hydrogen/`. [Aggregate data](ext-wave3-hydrogen-20261213.json).
