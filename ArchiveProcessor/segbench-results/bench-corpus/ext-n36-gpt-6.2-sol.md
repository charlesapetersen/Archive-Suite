# GPT-6.2 Sol on Gothic Gospel manuscript pages

**Historical result.** The 40 *Codex Argenteus* Gospel sides are retired from the active extension. The Gothic text is available in multiple searchable editions. [Retirement and candidate checks](../../../execution-plans/items/W52.bench-source-memorization-audit.md#n27-n28-and-n36-retirements--2026-12-14).

Measured 2026-12-14 on 40 sides from the early sixth-century *Codex
Argenteus*. GPT-6.2 Sol Low returned text on **40/40** sides and
Gothic letters on **39/40**. Mean normalized edit similarity
(NES) was **80.07%** (95% page-resampling interval 75.54%–83.76%).
Mean word F1 was **77.03%** (71.73%–81.19%).

## Measurement card

- **Reference.** Public-domain fluorescence photographs from the 1927
  facsimile and a folio-aligned diplomatic transcription from the CC BY
  4.0 *Archivum Gothicum*. The scoring target is the main column in the
  original Gothic alphabet, with editorial word spaces and written
  punctuation. The source uses abbreviated letter shapes, and the
  reference keeps their written letters while omitting supralinear
  marks. [Rights and reconstruction](README.md#n36--gothic-gospel-manuscript).
- **Draw.** Ten whole photographic plates from each of Matthew, John,
  Luke and Mark. An independent edition confirmed all 40 plate-to-folio
  assignments. The selection spans the eligible pages of each Gospel.
- **Comparison.** One included ChatGPT subscription reading per image
  with exact `gpt-6.2-sol` at low effort. The extension-v1 scorer weights
  pages equally. NES measures character-sequence agreement and word F1
  balances recovery of the reference words and accuracy of the returned
  words. Mean NES with whitespace removed was **79.89%**. The model
  emitted 55 `[illegible]` markers across 26 pages.
  The reply for folio 54v used Latin letters and was scored as returned.
- **Uncertainty.** The intervals resample pages 10,000 times with
  replacement using seed 0 and describe variation within this manuscript
  draw. Two offline scoring passes produced byte-identical JSON.
- **Overlap.** The pinned CHURRO-DS audit found zero confirmed matches
  across 99,491 identifiers, references and image hashes and 2,340 decoded
  development and test images. The only mention of the manuscript was
  in a German newspaper. GPT-6.2 Sol’s training exposure is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n36-gothic-gospel-manuscript-freeze--2026-12-14).

| Gospel | Pages | Mean NES |
|---|---:|---:|
| Matthew | 10 | 85.60% |
| John | 10 | 85.69% |
| Luke | 10 | 73.95% |
| Mark | 10 | 75.03% |

The median request took 99.7 seconds. Collection took 1,122.6
seconds with up to four requests in flight. The CLI recorded 125,854
output tokens. API spend was $0, with zero Gemini or Claude calls, zero
Colab calls or compute units and zero Mac-heavy-lock acquisitions.
[Aggregate and per-page scores](ext-n36-gpt-6.2-sol.json).
