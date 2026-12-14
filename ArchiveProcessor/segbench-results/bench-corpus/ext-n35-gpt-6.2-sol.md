# GPT-6.2 Sol on Old Cyrillic manuscript pages

Measured 2026-12-14 on 40 sides from the *Codex Suprasliensis*,
copied in the late tenth or early eleventh century. Exact GPT-6.2 Sol
Low returned text on **40/40** pages and Cyrillic letters on **40/40**.
Mean normalized edit similarity (NES) was **76.24%** (95% page-resampling
interval 72.81%–79.02%). Mean word F1 was **47.63%** (44.93%–50.22%).

## Measurement card

- **Reference.** The public-domain Ljubljana scans match the folios
  identified in the CC BY 1.0 scholarly CCMH transcription. The benchmark
  uses historical letters, body punctuation, original abbreviated
  letters and editorial word boundaries. The later folio numbers,
  marginalia and supralinear marks are outside the scoring target.
  [Rights and reconstruction](README.md#n35--old-church-slavonic-in-old-cyrillic).
- **Draw.** Forty eligible manuscript sides sampled across the Ljubljana
  portion in edition order. Each input is the entire native scan with no
  resampling. An independent image-to-image comparison confirmed all 40
  folio assignments. The Codex Suprasliensis Project's main-column text
  corroborated the alignments and uses some different editorial readings.
- **Comparison.** One included ChatGPT subscription reading per image
  with exact `gpt-6.2-sol` at low effort. The extension-v1 scorer weights
  all 40 pages equally. NES measures character-sequence agreement. Word
  F1 balances recovery of the reference words and accuracy of the returned
  words. Removing whitespace on both sides gave **75.47%** mean NES.
  The parser counted 75 `[illegible]` markers across
  16 pages.
- **Uncertainty.** The intervals resample pages 10,000 times with
  replacement using seed 0 and describe variation within this manuscript
  draw. Two offline scoring passes returned identical result bytes.
- **Overlap.** The pinned CHURRO-DS comparison found no confirmed
  matches in 99,491 records and image hashes or 2,340 decoded development
  and test images. Sol's training exposure is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n35-old-cyrillic-manuscript-freeze--2026-12-14).

The median request took 52.6 seconds. Collection took 590.4
seconds with up to four requests in flight and recorded 45,999 output
tokens. API spend was $0, with zero Gemini or Claude calls, zero Colab
calls or compute units and zero Mac-heavy-lock acquisitions.
[Aggregate and per-page scores](ext-n35-gpt-6.2-sol.json).
