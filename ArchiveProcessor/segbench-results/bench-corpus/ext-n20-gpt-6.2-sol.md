# GPT-6.2 Sol on N20, Tamil and English in print

Measured 2026-12-14 under W52.bench-lang-script-expand.

GPT-6.2 Sol scored **60.44% normalized edit similarity (NES)** and
**76.87% word F1** across the bilingual text. It returned text on
**40/40** pages, with Tamil letters on 40/40. The
95% page bootstrap interval for mean NES was **51.30% to 69.92%**.
Mean NES was 89.22% on the 20 vocabulary pages and 31.66% on the
20 dialogue pages. The dialogue references alternate languages as they pair
each turn with its translation. The median dialogue reference had 33 runs of
consecutive letters in the same script. The median Sol reply had two, and
all 20 replies had at most four. This column order accounts for much of the
low sequence score. Projecting both output and reference onto Tamil-script
runs and collapsing the intervening whitespace gave 89.57% mean NES.

## Measurement card

- **Truth.** Tamil Wikisource contributors proofread 38 references and
  validated two. The pages reproduce the 1840 Madras edition of Innocent
  Nicholas’s *A Vocabulary of English and Tamil Words*. The extraction
  preserves paired reading order and retains the edition’s running heads and
  folios. It follows the transcribers’ spelling and spacing, with four
  page-level corrections checked against the scan. Other transcription
  differences can affect the score. [Rights and reconstruction](README.md#n20--tamil-and-english-in-print-1840).
- **Selection.** The 40 full-page scans were frozen before collection.
  The draw uses printed folios 4–23 and 134–153. The runner verified
  every image and reference SHA-256 hash. [Manifest](manifest-ext-v1.jsonl).
- **Comparison.** The signed-in Codex subscription sent each full page at
  144 dpi with the shared OCR panel prompt to exact `gpt-6.2-sol` at low
  effort. The shared `extension-v1` scorer weights the pages equally.
  NES measures agreement in text sequence after normalization. Word F1 measures
  word overlap regardless of order. The published metrics count both languages.
- **Noise and timing.** The interval uses 10,000 page resamples with seed 0
  and describes variation among pages of this edition. One run took
  174.1 seconds with up to four requests in flight. The median request
  took 13.72 seconds. Requests totaled 9.9
  minutes and 23,985 Codex-reported output tokens.
  The run used $0 API spend, 0 Colab compute units, zero Colab GPU calls,
  zero Mac-heavy-lock acquisitions and zero Gemini or Claude calls.
- **Scope.** This measures OCR on one edition of bilingual letterpress.
  Monolingual Tamil works, other Dravidian languages and scripts, and
  repeat-run variation are outside the slice. The model’s exposure to the
  public scans and references during training is unknown. [Corpus overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n20-tamil-and-english-print-freeze--2026-12-14).

The receipts are under `extension-v1/routes/gpt-6.2-sol-low-panel/N20/` in the
external staging folder. With `BENCH_CORPUS_CACHE` set to that staging
folder, `n7_sol.py run --stratum N20` verifies the 40 saved requests and
`n7_sol.py report --stratum N20` reproduces the metrics without fresh OCR calls.
[Aggregate and per-page metrics](ext-n20-gpt-6.2-sol.json).
