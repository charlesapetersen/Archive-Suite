# GPT-6.2 Sol on N16, Armenian poetry in print

Measured 2026-12-14 under W52.bench-lang-script-expand.

GPT-6.2 Sol scored **90.74% normalized edit similarity (NES)** and
**82.54% word F1**. It returned text on **40/40** pages, with Armenian
letters on 40/40. The 95% page bootstrap interval for mean NES was
**89.13% to 92.24%**.

## Measurement card

- **Truth.** The reference uses Armenian Wikisource contributors’ pinned
  revisions of the 1907 edition of Shushanik Kurghinian’s *The Bells of
  Dawn*. Five pages are validated and 35 are proofread. The scorer uses the
  published text with visible folio numbers restored. Individual reference
  errors can affect the scores. [Rights and reconstruction](README.md#n16--armenian-poetry-in-print-1907).
- **Selection.** The 40 consecutive verse pages were frozen before the model
  ran. They are printed pages 3–42 of the same edition. The runner verified
  all image and reference SHA-256 hashes. [Manifest](manifest-ext-v1.jsonl).
- **Comparison.** The signed-in Codex subscription sent each frozen
  full-page PNG at 144 dpi with the shared OCR panel prompt to exact
  `gpt-6.2-sol` at low effort. The shared `extension-v1` scorer weights
  the pages equally. NES measures agreement in text sequence after
  normalization. Word F1 measures word overlap regardless of order.
  Part 7 counts 19,390 output characters without whitespace and 22,881
  reference characters with whitespace.
- **Noise and timing.** The interval uses 10,000 page resamples with seed 0.
  It measures page-to-page variation within this edition. The run took
  226.8 seconds with up to four requests in flight. The median request
  took 17.50 seconds. Requests totaled 11.6 minutes and 27,468 Codex-reported
  output tokens. The run used $0 API spend, 0 Colab compute units, zero
  Colab GPU calls and zero Mac-heavy-lock acquisitions.
- **Scope.** This measures one edition of printed Armenian verse with one
  reader. Manuscripts, other typefaces, and repeat-run variation remain
  unmeasured. Training exposure is unknown. The earlier-corpus and pinned
  CHURRO-DS comparisons are documented in the
  [freeze audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n16-armenian-print-freeze--2026-12-14).

To replay the cached receipts and score:

```zsh
umask 077
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum N16
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum N16
python3 ArchiveOCRBench/build.py
```

The receipt cache is
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/N16/`.
[Aggregate and per-page metrics](ext-n16-gpt-6.2-sol.json).
