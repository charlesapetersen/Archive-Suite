# GPT-6.2 Sol on E2, English letterpress ephemera, 1790–1820

Measured 2026-12-14 under W52.bench-source-memorization-audit.
GPT-6.2 Sol returned text on **40/40 pages** with
**97.93% normalized edit similarity (NES)** and
**99.48% word F1**.

| Imprint dates | Pages with text | Mean NES | Mean word F1 |
| --- | ---: | ---: | ---: |
| 1790–1799 | 22/22 | 98.61% | 99.65% |
| 1800–1820 | 18/18 | 97.10% | 99.28% |
| **All E2** | **40/40** | **97.93%** | **99.48%** |

## Measurement card

- **Truth.** The Library of Congress Printed Ephemera Collection supplies
  full-page scans and page-matched American Memory transcriptions. The
  reference retains printed headings, lists, table cells, signatures and
  imprints. It omits later handwriting and library marks and folds long s
  to ordinary s. The freeze checked scan boundaries and reference alignment.
  The archive's transcription and reading order can affect individual scores.
  [Source, rights and pairing record](../../../execution-plans/items/W52.bench-lang-script-expand.md#e2-letterpress-ephemera-replacement--2026-12-14).
- **Selection.** One page from each of 40 distinct non-canonical American
  imprints. The sample includes trade advertisements, government notices,
  petitions, playbills, forms, newspaper extras and tables. The selection
  and all 80 asset hashes were fixed before collection. The E2-only manifest
  SHA-256 is `6128480672845fe174c957eeec02adc09390ed0663ae6be76fdb4ccc6c7af1ec`.
  [Active manifest](manifest-ext-v1.jsonl).
- **Comparison.** One original JPEG and one read per page through the
  signed-in Codex subscription with exact `gpt-6.2-sol` at low effort.
  All pages used the same title-free instructions. Their SHA-256 is
  `19a7245a73e3db591bec9b94f8425538ccb4bc24d62ec8cc93910ba92ffb4792`.
  The extension-v1 score measures character agreement in reading order
  with NES and counted word overlap with word F1. Both averages weight
  pages equally. This draw has no frozen search targets.
  On the 1810 playbill, Sol read across paired cast lists and the reference
  reads each list down the column. That page had 61.46% NES and 100% word F1.
  [Aggregate and per-page metrics](ext-e2-gpt-6.2-sol.json).
- **Uncertainty and time.** The 95% interval for mean NES was
  **95.68%–99.24%** over 10,000 page bootstrap samples (seed 0).
  The interval describes the sampled pages. Reader rerun variation was
  unmeasured. Collection took 271.0 seconds with up to four requests
  in flight. Median request time was 12.95 seconds,
  summed request time was 10.2 minutes, and Codex
  reported 37,529 output tokens. API spend, Gemini
  and Claude calls, Colab compute units and Mac-heavy-lock acquisitions
  were zero.
- **Scope.** This measurement covers the sampled US letterpress ephemera.
  The CHURRO-DS check found no source identifiers, exact English-primary
  eight-word matches or held-out English-print image matches. Training
  images and undisclosed model data were outside the check. The earlier
  Wollstonecraft and Shelley run remains a diagnostic under its original
  reference convention.
  [Pinned overlap audit](e2-loc-churro-audit.json) ·
  [Retired result](recall-diagnostic/ext-e2-gpt-6.2-sol.md).

Reconstruct the [source pairs](README.md#e2--english-letterpress-ephemera-17901820)
and place copies of the private receipts into the stage's `receipts/`
directory. The report command verifies the model, effort, prompt and image
fingerprints and reproduces the score without additional model calls.

```zsh
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum E2 --stage-root "$e2_stage"
python3 ArchiveOCRBench/build.py
```

Private receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/E2-loc-letterpress-20261214/`.
