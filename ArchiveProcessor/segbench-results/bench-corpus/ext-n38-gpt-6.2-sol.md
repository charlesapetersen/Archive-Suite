# GPT-6.2 Sol on Sinhala legislative print

Measured 2026-12-14 on 40 printed pages from Sri Lankan acts dated
1981–1989. Exact GPT-6.2 Sol at low effort returned Sinhala text on
**40/40** pages. Mean normalized edit similarity (NES) was **98.30%**
(95% page-bootstrap interval 97.99%–98.59%). Mean word F1 was **94.22%**
(93.18%–95.19%).

## Measurement card

- **Truth.** The published CC BY 4.0 dataset pairs original government
  scans with manually corrected page transcriptions. The benchmark
  kept the released PNGs and reference text byte for byte. The scan
  headings and act numbers verify the pairing. Running titles and
  folios contribute to the score where they appear in the reference.
  [Rights and reconstruction](README.md#n38--sinhala-legislative-print).
- **Selection.** The draw was fixed before OCR and contains one page
  per act, drawn from the published test split. It covers every year
  between 1981 and 1989. Each full scan is one scoring unit.
- **Comparison.** One successful ChatGPT subscription response per
  page with exact `gpt-6.2-sol` at low effort. The extension-v1
  scorer weights pages equally. NES measures character-sequence
  agreement, and word F1 measures word overlap. NES with whitespace
  removed was 98.82%. The model marked three passages illegible on
  two pages.
- **Noise.** The intervals use 10,000 page resamples with replacement
  and seed 0. They describe variation within these pages. Two offline
  scoring passes produced byte-identical JSON.
- **Scope.** The result covers paragraph-based legislative print from
  one dataset. The pinned CHURRO-DS audit found zero confirmed
  overlaps across 99,491 metadata and image-byte records and 2,340
  decoded development and test images. Sol's training exposure to
  this public dataset is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n38-sinhala-legislative-print-freeze--2026-12-14).

The median request took 57.0 seconds. Requests totalled 37.9 minutes
before accounting for concurrency, and the CLI recorded 38,410
output tokens. API spend was $0, with zero Gemini or Claude calls,
zero Colab calls or compute units and zero Mac-heavy-lock
acquisitions. [Aggregate and per-page scores](ext-n38-gpt-6.2-sol.json).
