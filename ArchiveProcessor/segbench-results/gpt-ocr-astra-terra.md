# GPT-6.2 Astra and GPT-6.1 Terra OCR through the ChatGPT subscription

Both models read the frozen 96 owner images and the same sample of 150 public images at low effort.
The comparison reuses GPT-6.2 Sol and Gemini 3.7 Flash replies from [W46](gpt-subscription-ocr.md).
The new runs incurred $0 in additional charges. NES measures character edit similarity. Strict NES gives
failed reads zero. Answered NES averages the usable replies for each reader.

| Cohort | Reader | Answered / attempts | Strict NES | Answered NES | Median seconds | Longest seconds |
|---|---|---:|---:|---:|---:|---:|
| Owner panel (96 attempts) | GPT-6.2 Astra | 95 / 96 | 95.66% | 96.66% | 11.4 | 27.6 |
| Owner panel (96 attempts) | GPT-6.1 Terra | 95 / 96 | 95.38% | 96.38% | 8.4 | 20.6 |
| Owner panel (96 attempts) | GPT-6.2 Sol | 95 / 96 | 94.83% | 95.83% | 9.9 | 21.8 |
| Owner panel (96 attempts) | Gemini 3.7 Flash | 96 / 96 | 96.73% | 96.73% | — | — |
| Scorable owner pages | GPT-6.2 Astra | 94 / 95 | 95.69% | 96.71% | 11.3 | 27.6 |
| Scorable owner pages | GPT-6.1 Terra | 94 / 95 | 95.44% | 96.46% | 8.4 | 20.6 |
| Scorable owner pages | GPT-6.2 Sol | 94 / 95 | 94.83% | 95.84% | 9.9 | 21.8 |
| Scorable owner pages | Gemini 3.7 Flash | 95 / 95 | 96.76% | 96.76% | — | — |
| Balanced public sample | GPT-6.2 Astra | 150 / 150 | 76.09% | 76.09% | 16.2 | 485.7 |
| Balanced public sample | GPT-6.1 Terra | 150 / 150 | 71.21% | 71.21% | 8.1 | 231.0 |
| Balanced public sample | GPT-6.2 Sol | 150 / 150 | 78.10% | 78.10% | 15.6 | 297.0 |
| Balanced public sample | Gemini 3.7 Flash | 146 / 150 | 75.13% | 77.18% | — | — |

## Paired differences

Each difference subtracts the second reader from the first. Scores and paired 95% intervals are in
percentage points. The time column gives the median of within-page differences for Astra and Terra,
which used the same timing method.

| Cohort | Readers | Strict pages | Strict gap (95% interval) | Both answered | Answered gap (95% interval) | Paired seconds |
|---|---|---:|---:|---:|---:|---:|
| Owner panel (96 attempts) | GPT-6.2 Astra vs GPT-6.1 Terra | 96 | +0.28 (-0.34 to +0.97) | 95 | +0.28 (-0.34 to +1.00) | 2.4 |
| Owner panel (96 attempts) | GPT-6.2 Astra vs GPT-6.2 Sol | 96 | +0.83 (-0.20 to +2.20) | 95 | +0.84 (-0.18 to +2.19) | — |
| Owner panel (96 attempts) | GPT-6.2 Astra vs Gemini 3.7 Flash | 96 | -1.07 (-3.55 to +0.49) | 95 | -0.03 (-0.67 to +0.68) | — |
| Owner panel (96 attempts) | GPT-6.1 Terra vs GPT-6.2 Sol | 96 | +0.55 (-0.37 to +1.86) | 95 | +0.55 (-0.38 to +1.89) | — |
| Owner panel (96 attempts) | GPT-6.1 Terra vs Gemini 3.7 Flash | 96 | -1.35 (-3.67 to -0.00) | 95 | -0.31 (-0.73 to +0.10) | — |
| Scorable owner pages | GPT-6.2 Astra vs GPT-6.1 Terra | 95 | +0.25 (-0.37 to +0.96) | 94 | +0.25 (-0.38 to +0.97) | 2.3 |
| Scorable owner pages | GPT-6.2 Astra vs GPT-6.2 Sol | 95 | +0.86 (-0.18 to +2.27) | 94 | +0.87 (-0.17 to +2.22) | — |
| Scorable owner pages | GPT-6.2 Astra vs Gemini 3.7 Flash | 95 | -1.07 (-3.58 to +0.51) | 94 | -0.02 (-0.68 to +0.70) | — |
| Scorable owner pages | GPT-6.1 Terra vs GPT-6.2 Sol | 95 | +0.61 (-0.31 to +1.95) | 94 | +0.62 (-0.31 to +1.94) | — |
| Scorable owner pages | GPT-6.1 Terra vs Gemini 3.7 Flash | 95 | -1.32 (-3.68 to +0.04) | 94 | -0.27 (-0.69 to +0.15) | — |
| Balanced public sample | GPT-6.2 Astra vs GPT-6.1 Terra | 150 | +4.88 (+2.10 to +7.64) | 150 | +4.88 (+2.10 to +7.64) | 5.5 |
| Balanced public sample | GPT-6.2 Astra vs GPT-6.2 Sol | 150 | -2.01 (-3.98 to -0.14) | 150 | -2.01 (-3.98 to -0.14) | — |
| Balanced public sample | GPT-6.2 Astra vs Gemini 3.7 Flash | 150 | +0.96 (-1.38 to +3.36) | 146 | +0.16 (-2.04 to +2.46) | — |
| Balanced public sample | GPT-6.1 Terra vs GPT-6.2 Sol | 150 | -6.89 (-10.03 to -3.89) | 150 | -6.89 (-10.03 to -3.89) | — |
| Balanced public sample | GPT-6.1 Terra vs Gemini 3.7 Flash | 150 | -3.92 (-7.05 to -0.71) | 146 | -4.15 (-7.29 to -0.76) | — |

## Scorable owner pages by kind

Each reader column gives strict NES and usable replies.

| Group | Pages | GPT-6.2 Astra | GPT-6.1 Terra | GPT-6.2 Sol | Gemini 3.7 Flash |
| --- | ---: | ---: | ---: | ---: | ---: |
| handwritten | 16 | 94.72% (16) | 94.29% (16) | 94.50% (16) | 95.05% (16) |
| mixed | 2 | 82.33% (2) | 88.56% (2) | 74.66% (2) | 83.84% (2) |
| printed | 27 | 94.42% (27) | 94.45% (27) | 93.26% (27) | 94.97% (27) |
| typewritten | 50 | 97.23% (49) | 96.62% (49) | 96.59% (49) | 98.80% (50) |

## Public sample by stratum

Each reader column gives strict NES and usable replies.

| Group | Pages | GPT-6.2 Astra | GPT-6.1 Terra | GPT-6.2 Sol | Gemini 3.7 Flash |
| --- | ---: | ---: | ---: | ---: | ---: |
| L1 | 10 | 91.83% (10) | 89.90% (10) | 91.62% (10) | 91.75% (10) |
| L2 | 10 | 84.49% (10) | 83.96% (10) | 84.28% (10) | 81.32% (10) |
| L3 | 10 | 97.74% (10) | 98.85% (10) | 97.08% (10) | 98.00% (10) |
| L4 | 10 | 85.53% (10) | 77.62% (10) | 78.37% (10) | 83.25% (10) |
| L5 | 10 | 57.04% (10) | 42.82% (10) | 61.19% (10) | 55.12% (10) |
| L6 | 10 | 87.74% (10) | 78.36% (10) | 88.60% (10) | 84.75% (10) |
| L7 | 10 | 56.06% (10) | 41.39% (10) | 63.80% (10) | 56.36% (10) |
| L8 | 10 | 92.41% (10) | 91.80% (10) | 91.71% (10) | 91.55% (10) |
| L9 | 10 | 97.61% (10) | 96.92% (10) | 92.34% (10) | 96.44% (10) |
| N1 | 10 | 81.58% (10) | 65.01% (10) | 78.08% (10) | 79.50% (10) |
| N2 | 10 | 12.66% (10) | 8.36% (10) | 24.08% (10) | 23.33% (7) |
| N3 | 10 | 72.85% (10) | 58.99% (10) | 84.65% (10) | 81.57% (9) |
| N4 | 10 | 59.94% (10) | 75.61% (10) | 75.68% (10) | 52.28% (10) |
| N5 | 10 | 92.83% (10) | 90.40% (10) | 89.61% (10) | 80.51% (10) |
| N6 | 10 | 71.02% (10) | 68.16% (10) | 70.41% (10) | 71.15% (10) |

## Measurement card

- **Truth.** Claude Opus 5.5 and Gemini 3.8 Flash drafted the owner references and the owner adjudicated their
  disagreements. The blind check found four truth errors among 59 disagreements raised by Qwen3.6-27B.
  The handwriting review corrected 12 places and left 10 unresolved. Gemini 3.7 Flash shares a family
  with a drafter. Public references come from the source datasets' published transcriptions.
  [Adjudication](ocr-truth.md) · [Blind bias check](ocr-truth-bias-score.md) · [Handwriting review](ocr-hands-rescore.md)
- **Selection.** All 96 W46 owner attempts, drawn after replacing the 19 pages where Apple Vision read
  fewer than 20 words. The 95-page accuracy view excludes the print with an uncorrectable reference.
  The public sample selects the first ten job IDs per stratum in the frozen seeded hash order.
  [Owner draw](ocr-vision-unfiltered.md) · [Scorable-photo policy](ocr-scorable-photos.md)
- **Comparison.** All four routes used the frozen JPEG bytes and benchmark transcription prompt. Codex
  received the W46 transcription-only instruction in the prompt and as a developer instruction. The
  signed-in Codex app server (CLI 0.171.0-alpha.13.2) listed both new
  models with image input and low effort, acknowledged the model and effort on each ephemeral thread,
  and each transcribed a synthetic image exactly before collection. The collector checked included
  usage and the absence of paid credits before each wave. The new times cover ephemeral thread creation
  and reply delivery with up to four reads in flight. Sol's historical times include a fresh CLI process per
  page. Codex controls its system instructions and generation limits. Gemini 3.7 Flash used low
  reasoning, temperature zero and an 8,192-token gateway cap.
  All replies use the same W46 benchmark parser and per-stratum scorer.
- **Noise.** The paired intervals bootstrap pages within each cohort (10,000 draws). They show page-to-page
  variation for one saved reply per route and page. The settings comparison uses a practical floor of
  0.5 NES points. The public sample has no measured repeat-run threshold. The intervals do not estimate
  how much an individual model's answer might vary if asked again.
  [Repeat-run measurements](ocr-rerun-noise.md)
- **Scope.** These scores describe the Codex subscription configuration and two historical comparators.
  They cover 150 of the 895 public pages. API-key accuracy, per-page billing and comparable single-worker
  timings for all readers remain unmeasured.

The collection command was `ocr_subscription_compare.py collect --workers 4 --limit 48 --batches 11`.
Rebuild the aggregates from the private caches with `ocr_subscription_compare.py score` in the
segbench scoring environment (RapidFuzz, SacreBLEU 2.5.1, regex and NumPy).
