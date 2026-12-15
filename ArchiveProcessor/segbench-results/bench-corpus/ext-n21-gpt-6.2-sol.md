# GPT-6.2 Sol on N21, Tibetan Uchen woodblock facsimiles

**Historical result.** All 40 Old Zhol facsimile pages belong to the
public ALL-BDRC training split. The active benchmark shows a Tibetan
Uchen coverage gap. [Retirement and candidate checks](n13-n21-source-hygiene.md#n21--tibetan-uchen).

Measured 2026-12-14 under W52.bench-lang-script-expand.

GPT-6.2 Sol scored **24.17% normalized edit similarity (NES)** and
**4.85% word F1**. It returned Tibetan text on **40/40** pages and used
at least one illegibility marker on every page. The 95% page bootstrap
interval for mean NES was **19.85% to 29.15%**.

## Measurement card

- **Truth.** Buddhist Digital Resource Center and Asian Legacy Library
  paired scans of the Old Zhol edition with the Asian Classics Input
  Project’s Tibetan references. The New Delhi facsimile (1978–1979)
  reproduces prints from the 1897 Lhasa blocks. References preserve the
  six main text lines and source notation. Marginal labels and foliation
  appear on the scans outside the scored reference.
  [Rights and reconstruction](README.md#n21--tibetan-uchen-woodblock-facsimiles).
- **Selection.** Forty full pecha pages, ten per sampled volume, were
  frozen before OCR. Every PNG and UTF-8 reference matched its SHA-256.
  [Frozen manifest](https://github.com/charlesapetersen/Archive-Lab/blob/abb9bd2c3dc053a19cc1fd1b5713a098582442f2/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol` at low effort received each full
  scan with the shared whole-page prompt via the signed-in Codex
  subscription. The extension-v1 scorer weights each page equally.
  NES measures agreement in character sequence. Word F1 uses unordered
  overlap of whitespace-delimited tokens, with punctuation removed.
  Tibetan syllable separators often appear within those tokens.
- **Noise and timing.** The interval uses 10,000 page resamples with seed 0
  and describes variation within this edition. Collection took 441.9
  seconds with up to four requests in flight. Median request time was
  26.83 seconds. The 40 requests returned 34,057 output tokens. A cache-only
  replay verified all receipts and reproduced the score file byte for byte.
  The run used $0 API spend, 0 Colab compute units, zero Colab GPU calls,
  zero Mac-heavy-lock acquisitions and zero Gemini or Claude calls.
- **Scope.** The results cover one audited edition and the shared OCR
  prompt. Recognition errors and reading order both affect NES. The
  pages are in the ALL-BDRC training release. Sol’s exposure to that data
  is unknown.
  [Corpus overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n21-tibetan-woodblock-facsimile-freeze--2026-12-14).

The external staging cache keeps the receipts under
`extension-v1/routes/gpt-6.2-sol-low-panel/N21/`. Set `BENCH_CORPUS_CACHE`
to that staging folder and use repository revision `abb9bd2c3`. `n7_sol.py run --stratum N21` verifies existing
receipts and `n7_sol.py report --stratum N21` reproduces the aggregate.
[Aggregate and per-page metrics](ext-n21-gpt-6.2-sol.json).
