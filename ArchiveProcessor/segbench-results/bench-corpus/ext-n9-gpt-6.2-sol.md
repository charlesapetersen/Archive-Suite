# GPT-6.2 Sol on N9, historical Korean print

Measured 2026-12-13 under W52.bench-lang-script-expand.

GPT-6.2 Sol returned text on all 40 scans and scored **74.77% normalized edit
similarity (NES)** and **92.19% word F1**. Mean NES was 94.34% on the seven
Hangul-only references and 70.61% on the 33 mixed Hangul–Hanja references.

| Edition | Scans with text | Mean NES | Mean word F1 |
|---|---:|---:|---:|
| *Digu ryakron* (c. 1897) | 10 / 10 | 62.04% | 94.22% |
| *Botong hakgyo hakdoyong gugeo dokbon*, vol. II (1909) | 10 / 10 | 76.44% | 92.39% |
| *Kyemongpyeon eonhae* (copy catalogued as 1913) | 10 / 10 | 66.30% | 86.76% |
| *Bulsanghan dongmu* (*A Dog of Flanders*), fifth edition (1923) | 10 / 10 | 94.28% | 95.39% |
| All N9 | **40 / 40** | **74.77%** | **92.19%** |

## Measurement card

- **Truth.** Each reference uses a pinned Korean Wikisource transcription
  with second-proofreader validation, checked against the scan for openings,
  endings, headings and folios or gutters. It preserves historical Hangul,
  including archaic jamo, and Hanja. The references read columns right to left
  and take the right leaf first on spreads. They include small Hangul readings
  in the woodblock primer and inline Hanja glosses in the geography textbook.
  Credit Korean Wikisource contributors under CC BY-SA 4.0.
  [N9 freeze audit and source credits](../../../execution-plans/items/W52.bench-lang-script-expand.md#n9-historical-korean-print-freeze--2026-12-13).
- **Selection.** Four printed books from c. 1897–1923 supplied all 40 scans,
  including 10 two-page woodblock spreads that each count as one input. The
  scans were frozen before this run. The runner verified every scan and
  reference SHA-256 against the manifest. [Extension manifest](manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol` at low effort through the signed-in
  Codex subscription, one whole 1,280-pixel-wide PNG per request, with the
  shared panel prompt. The collector reused the cache identity and scorer
  from the earlier Sol slices. The `extension-v1` scorer gives each scan
  equal weight. Normalized edit similarity (NES) measures similarity in
  reading order. Word F1 measures normalized token overlap regardless of
  order, counting Han characters and precomposed Hangul syllables as individual
  tokens. Replies contained 13,903 non-whitespace characters. The manifest
  records 14,757 reference characters including whitespace. N9 has no frozen
  search targets. The 895-page public benchmark and 96 owner pages have
  existing results for the same Sol setting.
  [E9 measurement card](ext-e9-gpt-6.2-sol.md) ·
  [Existing Sol results](../gpt-subscription-ocr-full.md).
- **Noise and timing.** The 95% interval for mean NES is **70.50% to 79.17%**
  from 10,000 bootstrap samples of the 40 scans with seed 0. It describes
  variation across these scans. Median request time was 15.93 seconds, with
  210.2 seconds elapsed for collection using up to four concurrent requests.
  The requests sum to 11.0 minutes and 28,581 output tokens reported by
  Codex. API spend was $0. The slice used 0 Colab compute units and acquired
  no Mac-heavy lock.
- **Scope.** One reading per scan from one reader. There is no paired
  comparison or estimate of model run-to-run variation for N9. All seven
  Hangul-only references come from one novella, so script and source both
  vary in the script breakdown. The freeze audit found no matches in the
  CHURRO-DS material it checked. Overlap with undisclosed training data is
  unknown.

Reproduce from the repository root in zsh with the signed-in Codex CLI and the
project's scoring environment.

```zsh
umask 077
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum N9
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum N9
python3 ArchiveOCRBench/build.py
```

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/N9/`.
A cache-only replay verified all 40 receipts against the model, effort, scan
hash and prompt hash. [Aggregate and per-page metrics](ext-n9-gpt-6.2-sol.json).
