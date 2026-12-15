# GPT-6.2 Sol on N13, 16th-century Syriac handwriting

**Historical result.** The 40 Syriac Gospel pages are retired. Their
source dataset trained the public Transkribus Serto reader. The active
benchmark shows a Serto coverage gap. [Retirement and candidate checks](n13-n21-source-hygiene.md#n13--classical-syriac-serto-handwriting).

Measured 2026-12-13 under W52.bench-lang-script-expand.

GPT-6.2 Sol scored **16.58% normalized edit similarity (NES)** and **12.90% word
F1** across all 40 pages. The parser found text on 40 of 40 pages, with Syriac
letters on 30. On eight pages, all letters in the parsed response belonged to
`[illegible]` markers. Two other responses contained text without Syriac letters.

## Measurement card

- **Truth.** The Vienna HTR Winter School supplied the published PAGE XML
  transcriptions for ÖNB Cod. Syr. 1. The scorer uses the frozen UTF-8 extraction
  in the annotated region and line order. The references retain punctuation,
  selected diacritics and annotated folio numbers and marginalia. The published
  convention omits vowel dots and dots of hardening and softening. The freeze
  records the Austrian National Library scans and dataset attribution under
  CC BY-SA 4.0. [N13 freeze and source credits](../../../execution-plans/items/W52.bench-lang-script-expand.md#n13-syriac-manuscript-freeze--2026-12-13).
- **Selection.** N13 samples 40 pages at fixed intervals across the 140 published
  references for this manuscript. The draw predates the model calls. The runner
  verified the scan and reference SHA-256 checksums for each page.
  [Extension manifest](https://github.com/charlesapetersen/Archive-Lab/blob/abb9bd2c3dc053a19cc1fd1b5713a098582442f2/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl).
- **Comparison.** Each request sent one frozen JPEG and the shared panel prompt
  to exact `gpt-6.2-sol` at low effort through the signed-in Codex subscription.
  The shared `extension-v1` scorer weights each page equally and compares the
  annotated text in logical reading order, retaining Syriac combining marks.
  Normalized edit similarity (NES) measures how closely the normalized text
  matches in sequence. Word F1 measures normalized word overlap regardless of
  order. N13 has no frozen search targets. The same model and setting have
  results on the 895-page public benchmark and the 96 owner pages.
  [Earlier Sol results](../gpt-subscription-ocr-full.md).
- **Noise and timing.** The 95% interval for mean NES is **10.87% to 23.78%**
  from 10,000 page bootstrap samples with seed 0. It describes differences
  among pages in this manuscript. Repeat-run variability remains unmeasured.
  Collection took 325.7 seconds with up to four requests in flight. The median
  request took 14.52 seconds. Requests totaled 12.1 minutes and 36,616 output
  tokens reported by Codex. The slice used $0 API spend, 0 Colab compute units
  and no Mac-heavy lock.
- **Scope.** The slice measures one reading per page from one manuscript in
  Serto script. The CHURRO-DS source survey found no Syriac or Cod. Syr. 1 entry.
  The Vienna team used this dataset to train its public Transkribus Serto model,
  which may share pages with N13. Sol's training exposure is unknown.
  [N13 overlap record](../../../execution-plans/items/W52.bench-lang-script-expand.md#n13-syriac-manuscript-freeze--2026-12-13).

Use repository revision `abb9bd2c3` and reproduce from its root in zsh with the signed-in Codex CLI and the
project's scoring environment.

```zsh
umask 077
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum N13
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum N13
python3 ArchiveOCRBench/build.py
```

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/N13/`.
A cache-only replay verified all 40 receipts against the model, effort, scan hash
and prompt hash. A second scoring pass reproduced the aggregate file byte for byte.
[Aggregate and per-page metrics](ext-n13-gpt-6.2-sol.json).
