# GPT-6.2 Sol on Balinese palm-leaf manuscript pages

Measured 2026-12-14 on 40 full photographs of *Gaguritan Balangtamak*,
with two leaf sides per photograph. Exact GPT-6.2 Sol Low returned text
on **40/40** and Balinese letters on **0/40**. Mean normalized
edit similarity (NES) was **0.24%** (95% page-resampling interval
0.23%–0.24%). Mean word F1 was **0.00%** (0.00%–0.00%).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 2** (`external-human-unreviewed`): N37 uses Balinese Wikisource proofread revisions (level 3/4 accepted; not restricted to level-4 Validated).
- **Truth.** The Documentation Center of the Bali Provincial Culture
  Office holds the photographed copy, dated to about 1991. Balinese
  Wikisource provides proofread native-script text for both sides of
  each photograph. We verified the visible side labels and pinned the
  revisions. The reference keeps the written letters and punctuation
  and joins body lines within each side. [Rights and reconstruction](README.md#n37--balinese-palm-leaf-manuscript).
- **Selection.** Forty evenly spaced interior photographs from PDF
  pages 3–69. Each photograph is one scoring unit. The draw was fixed
  before the model saw any image.
- **Comparison.** One ChatGPT subscription reading per photograph with
  exact `gpt-6.2-sol` at low effort. The extension-v1 scorer weights
  pages equally. NES measures character-sequence agreement. NES without
  whitespace was **0.00%**. All agreement came from whitespace.
  Word F1 uses space-separated tokens, which give little information
  on continuous Balinese text.
  The model returned **214** `[illegible]` markers across **40/40** pages.
  On 39 pages the reply consisted entirely of those markers.
- **Noise.** Intervals describe this draw and use 10,000 page resamples
  with replacement and seed 0. Two offline scoring passes produced
  byte-identical JSON.
- **Scope.** This draw covers one manuscript in one photographic setup.
  The pinned CHURRO-DS audit cleared all 99,491 records and image-byte
  hashes and 2,340 decoded development and test images. The model's
  training exposure to the public manuscript is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n37-balinese-palm-leaf-manuscript-freeze--2026-12-14).

The median request took 48.0 seconds. Collection took 408.4
seconds with up to four requests in flight. The CLI recorded
2,649 output tokens. API spend was $0, with zero Gemini or Claude
calls, zero Colab calls or compute units, and zero Mac-heavy-lock
acquisitions. [Aggregate and per-page scores](ext-n37-gpt-6.2-sol.json).
