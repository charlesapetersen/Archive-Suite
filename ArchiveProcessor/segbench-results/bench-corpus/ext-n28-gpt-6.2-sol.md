# GPT-6.2 Sol on N28, medieval Syriac manuscript openings

**Historical result.** The 40 Jerusalem New Testament openings are retired from the active extension. The manuscript supplied training data for the public Transkribus Estrangelo model. [Retirement and candidate checks](../../../execution-plans/items/W52.bench-source-memorization-audit.md#n27-n28-and-n36-retirements--2026-12-14).

Measured 2026-12-14 under W52.bench-lang-script-expand.

GPT-6.2 Sol scored **22.76% normalized edit similarity (NES)** and
**22.35% word F1**. It returned text on **40/40** openings and Syriac
letters on **39/40**. The 95% page bootstrap interval for mean
NES was **16.86%–29.39%**. It used an illegibility marker on 38
openings.

## Measurement card

- **Truth.** The published PAGE references for Saint Mark’s Monastery
  MS 36 follow the editors’ region and line order. They preserve
  punctuation and selected diacritics and omit vowel dots. The
  Vienna HTR Winter School corrected preliminary Kraken transcriptions.
  [Rights and reconstruction](README.md#n28--medieval-classical-syriac-manuscript-openings).
- **Selection.** Forty complete two-page openings sampled at regular
  intervals from the 133 annotated images. Every image and reference
  has a frozen SHA-256 digest. [Manifest](https://github.com/charlesapetersen/Archive-Lab/blob/2407692d52935849c42ccc5ddfe2295eceb79d5d/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol` at low effort used the shared
  full-page panel prompt via the signed-in Codex subscription. NES
  measures agreement in character sequence. The extension-v1 scorer
  gives each opening equal weight. Word F1 counts matching words
  without regard to their position.
- **Noise and timing.** The interval uses 10,000 resamples of the
  40 openings with seed 0. Collection took 638.5 seconds with up
  to four requests in flight. Median request time was 38.14
  seconds. The replies used 103,621 output tokens. A cache-only
  repeat verified all 40 receipts and reproduced the score file
  byte for byte. The run used $0 in API spend, 0 Colab compute units,
  zero Colab calls, zero Mac-heavy-lock acquisitions and zero Gemini
  or Claude calls.
- **Scope.** One manuscript, one route and one prompt. Training exposure
  of this reader is unknown. The CHURRO-DS check covered source IDs and
  references across all splits and images in the audited held-out
  subset. [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n28-medieval-syriac-manuscript-freeze--2026-12-14).

To replay the score from revision `2407692d5`, set `BENCH_CORPUS_CACHE` to
`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-n28/`.
Run `n7_sol.py run --stratum N28` to verify receipts and
`n7_sol.py report --stratum N28` to regenerate the aggregate. The receipts
live under `extension-v1/routes/gpt-6.2-sol-low-panel/N28/`.
[Aggregate and per-opening metrics](ext-n28-gpt-6.2-sol.json).
