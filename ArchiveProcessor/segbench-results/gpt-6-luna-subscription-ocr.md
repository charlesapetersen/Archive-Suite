# GPT-6 Luna OCR through the ChatGPT subscription

GPT-6 Luna attempted all 895 frozen public pages and all 96 scored owner pages at low effort. The comparison pairs each page with the saved GPT-6.2 Sol and Gemini 3.7 Flash reads. Codex used included subscription usage with $0 in additional charges.

Strict normalized edit similarity (NES) gives unparseable replies zero. Answered NES averages the replies that passed the transcription parser. NES measures character-level similarity to the reference. The paired answered gaps use only pages where both routes answered.

Of the parseable public replies, 140 from Luna, 1 from Sol and 3 from Gemini contained fewer than half as many normalized characters as their references. Luna produced 29 such replies on the 40 Hebrew book-hand pages alone.

The 43 logged Luna batches took 57.2 minutes. Elapsed batch time includes subscription checks and overlapping page reads. Attempt time for Luna starts before the ephemeral thread is created. Sol’s attempt time includes launching a CLI process. Gemini’s time is the saved gateway attempt. The paired time gap is the median of the page-by-page time differences.

## Owner panel

| Group | Reader | Usable / attempted | Strict NES | Answered NES | Median seconds |
|---|---|---:|---:|---:|---:|
| All pages | GPT-6 Luna (low) | 95 / 96 | 91.85% | 92.82% | 11.2 |
| All pages | GPT-6.2 Sol (low) | 95 / 96 | 94.83% | 95.83% | 9.9 |
| All pages | Gemini 3.7 Flash | 96 / 96 | 96.73% | 96.73% | 9.4 |
| handwritten | GPT-6 Luna (low) | 16 / 16 | 82.40% | 82.40% | 7.5 |
| handwritten | GPT-6.2 Sol (low) | 16 / 16 | 94.50% | 94.50% | 7.8 |
| handwritten | Gemini 3.7 Flash | 16 / 16 | 95.05% | 95.05% | 10.8 |
| mixed | GPT-6 Luna (low) | 2 / 2 | 75.42% | 75.42% | 7.6 |
| mixed | GPT-6.2 Sol (low) | 2 / 2 | 74.66% | 74.66% | 7.6 |
| mixed | Gemini 3.7 Flash | 2 / 2 | 83.84% | 83.84% | 4.2 |
| printed | GPT-6 Luna (low) | 28 / 28 | 90.96% | 90.96% | 14.2 |
| printed | GPT-6.2 Sol (low) | 28 / 28 | 93.31% | 93.31% | 12.3 |
| printed | Gemini 3.7 Flash | 28 / 28 | 94.91% | 94.91% | 9.7 |
| typewritten | GPT-6 Luna (low) | 49 / 50 | 96.03% | 97.99% | 11.5 |
| typewritten | GPT-6.2 Sol (low) | 49 / 50 | 96.59% | 98.56% | 10.1 |
| typewritten | Gemini 3.7 Flash | 50 / 50 | 98.80% | 98.80% | 7.6 |

Gaps are Luna minus the comparator in percentage points, with paired 95% intervals.

| Group | Comparator | Strict pairs | Strict gap | Both answered | Answered gap | Median seconds difference |
|---|---|---:|---:|---:|---:|---:|
| All pages | GPT-6.2 Sol (low) | 96 | -2.98 (-5.73 to -0.64) | 95 | -3.01 (-5.74 to -0.70) | +1.2 |
| All pages | Gemini 3.7 Flash | 96 | -4.88 (-8.37 to -2.04) | 95 | -3.88 (-6.61 to -1.56) | +1.6 |
| handwritten | GPT-6.2 Sol (low) | 16 | -12.10 (-21.56 to -5.63) | 16 | -12.10 (-21.56 to -5.63) | -0.9 |
| handwritten | Gemini 3.7 Flash | 16 | -12.65 (-21.49 to -6.29) | 16 | -12.65 (-21.49 to -6.29) | -4.1 |
| mixed | GPT-6.2 Sol (low) | 2 | +0.76 (-2.24 to +3.75) | 2 | +0.76 (-2.24 to +3.75) | +0.0 |
| mixed | Gemini 3.7 Flash | 2 | -8.43 (-13.12 to -3.73) | 2 | -8.43 (-13.12 to -3.73) | +3.3 |
| printed | GPT-6.2 Sol (low) | 28 | -2.35 (-9.48 to +3.70) | 28 | -2.35 (-9.48 to +3.70) | +2.2 |
| printed | Gemini 3.7 Flash | 28 | -3.95 (-10.94 to +2.06) | 28 | -3.95 (-10.94 to +2.06) | +5.4 |
| typewritten | GPT-6.2 Sol (low) | 50 | -0.56 (-1.09 to -0.05) | 49 | -0.57 (-1.13 to -0.04) | +1.7 |
| typewritten | Gemini 3.7 Flash | 50 | -2.77 (-7.02 to -0.40) | 49 | -0.78 (-1.38 to -0.28) | +3.6 |

## Public corpus

| Group | Reader | Usable / attempted | Strict NES | Answered NES | Median seconds |
|---|---|---:|---:|---:|---:|
| All pages | GPT-6 Luna (low) | 895 / 895 | 55.12% | 55.12% | 8.0 |
| All pages | GPT-6.2 Sol (low) | 895 / 895 | 78.61% | 78.61% | 11.3 |
| All pages | Gemini 3.7 Flash | 879 / 895 | 76.87% | 78.27% | 8.2 |
| L1 | GPT-6 Luna (low) | 80 / 80 | 77.38% | 77.38% | 7.1 |
| L1 | GPT-6.2 Sol (low) | 80 / 80 | 91.45% | 91.45% | 8.4 |
| L1 | Gemini 3.7 Flash | 80 / 80 | 91.22% | 91.22% | 7.8 |
| L2 | GPT-6 Luna (low) | 80 / 80 | 64.22% | 64.22% | 7.9 |
| L2 | GPT-6.2 Sol (low) | 80 / 80 | 81.27% | 81.27% | 8.7 |
| L2 | Gemini 3.7 Flash | 80 / 80 | 80.25% | 80.25% | 5.6 |
| L3 | GPT-6 Luna (low) | 80 / 80 | 94.51% | 94.51% | 6.5 |
| L3 | GPT-6.2 Sol (low) | 80 / 80 | 95.13% | 95.13% | 7.8 |
| L3 | Gemini 3.7 Flash | 80 / 80 | 95.92% | 95.92% | 5.6 |
| L4 | GPT-6 Luna (low) | 80 / 80 | 61.90% | 61.90% | 6.5 |
| L4 | GPT-6.2 Sol (low) | 80 / 80 | 77.87% | 77.87% | 8.9 |
| L4 | Gemini 3.7 Flash | 80 / 80 | 83.22% | 83.22% | 4.9 |
| L5 | GPT-6 Luna (low) | 80 / 80 | 45.36% | 45.36% | 17.7 |
| L5 | GPT-6.2 Sol (low) | 80 / 80 | 67.60% | 67.60% | 22.3 |
| L5 | Gemini 3.7 Flash | 80 / 80 | 64.34% | 64.34% | 14.0 |
| L6 | GPT-6 Luna (low) | 80 / 80 | 40.59% | 40.59% | 10.0 |
| L6 | GPT-6.2 Sol (low) | 80 / 80 | 88.15% | 88.15% | 12.6 |
| L6 | Gemini 3.7 Flash | 76 / 80 | 81.87% | 86.17% | 9.1 |
| L7 | GPT-6 Luna (low) | 80 / 80 | 22.84% | 22.84% | 4.5 |
| L7 | GPT-6.2 Sol (low) | 80 / 80 | 61.98% | 61.98% | 10.8 |
| L7 | Gemini 3.7 Flash | 80 / 80 | 58.48% | 58.48% | 8.3 |
| L8 | GPT-6 Luna (low) | 80 / 80 | 86.79% | 86.79% | 9.3 |
| L8 | GPT-6.2 Sol (low) | 80 / 80 | 90.39% | 90.39% | 10.5 |
| L8 | Gemini 3.7 Flash | 80 / 80 | 89.83% | 89.83% | 7.1 |
| L9 | GPT-6 Luna (low) | 15 / 15 | 68.44% | 68.44% | 75.4 |
| L9 | GPT-6.2 Sol (low) | 15 / 15 | 94.23% | 94.23% | 64.5 |
| L9 | Gemini 3.7 Flash | 15 / 15 | 96.81% | 96.81% | 29.2 |
| N1 | GPT-6 Luna (low) | 40 / 40 | 30.31% | 30.31% | 5.9 |
| N1 | GPT-6.2 Sol (low) | 40 / 40 | 79.27% | 79.27% | 13.7 |
| N1 | Gemini 3.7 Flash | 39 / 40 | 78.25% | 80.26% | 8.6 |
| N2 | GPT-6 Luna (low) | 40 / 40 | 7.50% | 7.50% | 4.6 |
| N2 | GPT-6.2 Sol (low) | 40 / 40 | 23.69% | 23.69% | 11.8 |
| N2 | Gemini 3.7 Flash | 30 / 40 | 24.01% | 32.01% | 9.1 |
| N3 | GPT-6 Luna (low) | 40 / 40 | 38.13% | 38.13% | 13.9 |
| N3 | GPT-6.2 Sol (low) | 40 / 40 | 88.00% | 88.00% | 21.2 |
| N3 | Gemini 3.7 Flash | 39 / 40 | 89.62% | 91.92% | 15.0 |
| N4 | GPT-6 Luna (low) | 40 / 40 | 16.56% | 16.56% | 4.5 |
| N4 | GPT-6.2 Sol (low) | 40 / 40 | 67.99% | 67.99% | 19.6 |
| N4 | Gemini 3.7 Flash | 40 / 40 | 48.65% | 48.65% | 22.8 |
| N5 | GPT-6 Luna (low) | 40 / 40 | 70.02% | 70.02% | 15.7 |
| N5 | GPT-6.2 Sol (low) | 40 / 40 | 88.08% | 88.08% | 13.2 |
| N5 | Gemini 3.7 Flash | 40 / 40 | 84.00% | 84.00% | 8.7 |
| N6 | GPT-6 Luna (low) | 40 / 40 | 57.84% | 57.84% | 11.0 |
| N6 | GPT-6.2 Sol (low) | 40 / 40 | 68.75% | 68.75% | 11.6 |
| N6 | Gemini 3.7 Flash | 40 / 40 | 68.93% | 68.93% | 6.1 |

Gaps are Luna minus the comparator in percentage points, with paired 95% intervals.

| Group | Comparator | Strict pairs | Strict gap | Both answered | Answered gap | Median seconds difference |
|---|---|---:|---:|---:|---:|---:|
| All pages | GPT-6.2 Sol (low) | 895 | -23.49 (-25.18 to -21.89) | 895 | -23.49 (-25.18 to -21.89) | -1.8 |
| All pages | Gemini 3.7 Flash | 895 | -21.76 (-23.39 to -20.21) | 879 | -22.40 (-23.98 to -20.84) | +0.6 |
| L1 | GPT-6.2 Sol (low) | 80 | -14.07 (-18.00 to -10.53) | 80 | -14.07 (-18.00 to -10.53) | -1.4 |
| L1 | Gemini 3.7 Flash | 80 | -13.85 (-17.03 to -11.02) | 80 | -13.85 (-17.03 to -11.02) | -1.1 |
| L2 | GPT-6.2 Sol (low) | 80 | -17.05 (-21.23 to -13.15) | 80 | -17.05 (-21.23 to -13.15) | -0.7 |
| L2 | Gemini 3.7 Flash | 80 | -16.03 (-19.85 to -12.36) | 80 | -16.03 (-19.85 to -12.36) | +2.0 |
| L3 | GPT-6.2 Sol (low) | 80 | -0.62 (-1.89 to +0.56) | 80 | -0.62 (-1.89 to +0.56) | -0.6 |
| L3 | Gemini 3.7 Flash | 80 | -1.41 (-2.48 to -0.48) | 80 | -1.41 (-2.48 to -0.48) | +1.3 |
| L4 | GPT-6.2 Sol (low) | 80 | -15.97 (-20.03 to -12.32) | 80 | -15.97 (-20.03 to -12.32) | -1.7 |
| L4 | Gemini 3.7 Flash | 80 | -21.32 (-25.94 to -16.85) | 80 | -21.32 (-25.94 to -16.85) | +2.2 |
| L5 | GPT-6.2 Sol (low) | 80 | -22.24 (-27.04 to -17.64) | 80 | -22.24 (-27.04 to -17.64) | -2.6 |
| L5 | Gemini 3.7 Flash | 80 | -18.98 (-23.04 to -15.15) | 80 | -18.98 (-23.04 to -15.15) | +4.2 |
| L6 | GPT-6.2 Sol (low) | 80 | -47.55 (-51.48 to -43.60) | 80 | -47.55 (-51.48 to -43.60) | -2.2 |
| L6 | Gemini 3.7 Flash | 80 | -41.27 (-46.53 to -35.50) | 76 | -45.28 (-49.21 to -41.29) | +1.8 |
| L7 | GPT-6.2 Sol (low) | 80 | -39.14 (-44.70 to -33.81) | 80 | -39.14 (-44.70 to -33.81) | -4.2 |
| L7 | Gemini 3.7 Flash | 80 | -35.64 (-40.70 to -30.79) | 80 | -35.64 (-40.70 to -30.79) | -2.7 |
| L8 | GPT-6.2 Sol (low) | 80 | -3.59 (-4.79 to -2.48) | 80 | -3.59 (-4.79 to -2.48) | +0.1 |
| L8 | Gemini 3.7 Flash | 80 | -3.03 (-4.18 to -1.88) | 80 | -3.03 (-4.18 to -1.88) | +2.9 |
| L9 | GPT-6.2 Sol (low) | 15 | -25.79 (-43.53 to -11.07) | 15 | -25.79 (-43.53 to -11.07) | +20.7 |
| L9 | Gemini 3.7 Flash | 15 | -28.37 (-46.33 to -12.40) | 15 | -28.37 (-46.33 to -12.40) | +46.9 |
| N1 | GPT-6.2 Sol (low) | 40 | -48.96 (-55.82 to -41.70) | 40 | -48.96 (-55.82 to -41.70) | -6.6 |
| N1 | Gemini 3.7 Flash | 40 | -47.94 (-54.99 to -40.74) | 39 | -49.28 (-56.22 to -42.41) | -2.8 |
| N2 | GPT-6.2 Sol (low) | 40 | -16.19 (-19.24 to -13.00) | 40 | -16.19 (-19.24 to -13.00) | -7.6 |
| N2 | Gemini 3.7 Flash | 40 | -16.51 (-21.86 to -11.10) | 30 | -24.50 (-28.72 to -20.11) | -4.2 |
| N3 | GPT-6.2 Sol (low) | 40 | -49.87 (-55.44 to -44.69) | 40 | -49.87 (-55.44 to -44.69) | -5.8 |
| N3 | Gemini 3.7 Flash | 40 | -51.49 (-57.69 to -45.54) | 39 | -52.81 (-58.70 to -47.46) | -1.1 |
| N4 | GPT-6.2 Sol (low) | 40 | -51.43 (-59.76 to -42.86) | 40 | -51.43 (-59.76 to -42.86) | -13.1 |
| N4 | Gemini 3.7 Flash | 40 | -32.09 (-41.57 to -22.64) | 40 | -32.09 (-41.57 to -22.64) | -18.2 |
| N5 | GPT-6.2 Sol (low) | 40 | -18.06 (-26.82 to -9.94) | 40 | -18.06 (-26.82 to -9.94) | +1.1 |
| N5 | Gemini 3.7 Flash | 40 | -13.98 (-21.19 to -7.15) | 40 | -13.98 (-21.19 to -7.15) | +8.3 |
| N6 | GPT-6.2 Sol (low) | 40 | -10.91 (-13.76 to -8.27) | 40 | -10.91 (-13.76 to -8.27) | +0.1 |
| N6 | Gemini 3.7 Flash | 40 | -11.09 (-13.95 to -8.52) | 40 | -11.09 (-13.95 to -8.52) | +5.0 |

## Measurement card

- **Truth.** The public references are the source datasets’ frozen published transcriptions, scored as in the full Sol comparison. Claude Opus 5.5 and Gemini 3.8 Flash drafted the owner references and the owner adjudicated their disagreements. The 96 use the historical references and scorer at `3c29710ab` to reproduce both baselines on the same footing. Gemini 3.7 Flash shares a model family with a drafter. The historical cohort includes a print with a reference the later [scorable-photo review](ocr-scorable-photos.md) found uncorrectable. See [the original measurement card](gpt-subscription-ocr.md).
- **Selection.** All 895 public pages across 15 strata and all 96 scored owner pages. The owner selection replaced 19 pages on which Vision found fewer than 20 words, including four tagged handwritten. Public pooled scores weight each page equally. See [the frozen corpus and stratum names](bench-corpus/README.md#what-is-frozen).
- **Comparison.** Codex confirmed the exact Luna model, image support and low effort. Luna used a fresh ephemeral Codex thread and the same local JPEG attachment and user prompt as the Sol CLI. Sol receipts verify against the frozen JPEG and benchmark prompt hashes. Luna’s cache key also hashes the shared transcription instruction. Codex and the Gemini gateway have their own system instructions and generation limits. Tool overhead differs between the timing routes.
- **Noise.** The intervals use 10,000 paired bootstrap resamples. Treat owner-panel differences inside the 0.49-point rerun floor or with a 95% interval spanning zero as ties. The public corpus has no measured rerun floor for Luna. The stratum intervals are descriptive and use no correction for multiple comparisons.
- **Scope.** These scores describe one saved reply on each frozen page under its configured route. The timing compares these end-to-end routes under their recorded conditions.

## Reproducing the comparison

With the private reply and reference caches available, extract `ArchiveProcessor/scripts/segbench/ocr_panel_score.py` from `3c29710ab` into a private scratch folder. Run `ArchiveProcessor/scripts/segbench/ocr_subscription_luna_report.py --historical-scorer <path>` with the scoring dependencies installed. The offline reporter verifies both published baselines and writes the aggregate JSON and this card. If the derived JPEGs are missing, restore them first with `ocr_subscription_luna.py prepare` under the suite's heavy-work lock.
