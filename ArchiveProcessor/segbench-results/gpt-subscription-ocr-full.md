# GPT-6.2 Sol subscription OCR on the full public benchmark

GPT read the 895 frozen public pages with the original prompt at low reasoning effort through signed-in Codex. This run reuses 158 verified public replies, including the original 150-page sample, and the 96 owner-panel replies. Additional charges were $0.

| Set | Reader | Usable / attempted | Strict NES | Answered NES | Median seconds |
|---|---|---:|---:|---:|---:|
| Owner panel (original results) | GPT-6.2 Sol (low) | 95 / 96 | 94.83% | 95.83% | 9.9 |
| Owner panel (original results) | Gemini 3.7 Flash | 96 / 96 | 96.73% | 96.73% | — |
| Public 895 | GPT-6.2 Sol (low) | 895 / 895 | 78.61% | 78.61% | 11.3 |
| Public 895 | Gemini 3.7 Flash | 879 / 895 | 76.87% | 78.27% | 8.2 |
| Public 895 | Gemini 4 Hydrogen (Low) | 891 / 895 | 79.55% | 79.91% | 11.7 |
| Public reference 440 | Gemini 3.8 Flash | 419 / 440 | 70.28% | 73.81% | 6.6 |
| Public reference 440 | Qwen3-VL 235B | 365 / 440 | 51.56% | 62.15% | 48.9 |

NES is normalized character edit similarity. Strict NES gives unparseable replies zero. Answered NES averages usable replies. Seconds measure each route’s saved attempt and include its own tool overhead.

Sol’s strict gap was +1.73 (+0.83 to +2.69) points against Gemini 3.7 Flash and -0.95 (-1.74 to -0.11) points against Hydrogen, with 95% paired intervals. On N5 Chinese print, the strict gap against Hydrogen was +6.04 (+0.42 to +12.97) points. Hydrogen answered 38 of 40 pages. The gap on pages both answered was +3.21 (-1.08 to +8.93) points.

The Codex attempts sum to 240.4 minutes of individual CLI wall time. The 31 logged continuation batches took 60.7 minutes elapsed, including usage checks and concurrent reads. These batch logs omit time before collection began and any attempts in unlogged or interrupted batches.

## Matched differences

Each difference subtracts the comparator’s score from Sol’s score on the same pages. Intervals are paired 95% bootstrap intervals in percentage points.

| Stratum | Comparator | Strict pairs | Strict gap (95% interval) | Both answered | Answered gap (95% interval) |
|---|---|---:|---:|---:|---:|
| All available | Gemini 3.7 Flash | 895 | +1.73 (+0.83 to +2.69) | 879 | +0.88 (+0.07 to +1.68) |
| All available | Gemini 4 Hydrogen (Low) | 895 | -0.95 (-1.74 to -0.11) | 891 | -1.30 (-2.04 to -0.56) |
| All available | Gemini 3.8 Flash | 440 | +7.12 (+5.19 to +9.24) | 419 | +3.16 (+1.99 to +4.35) |
| All available | Qwen3-VL 235B | 440 | +25.85 (+23.51 to +28.30) | 365 | +18.29 (+16.44 to +20.14) |
| L1 | Gemini 3.7 Flash | 80 | +0.23 (-2.15 to +2.73) | 80 | +0.23 (-2.15 to +2.73) |
| L1 | Gemini 4 Hydrogen (Low) | 80 | -2.32 (-4.18 to -0.64) | 80 | -2.32 (-4.18 to -0.64) |
| L2 | Gemini 3.7 Flash | 80 | +1.02 (-0.84 to +2.94) | 80 | +1.02 (-0.84 to +2.94) |
| L2 | Gemini 4 Hydrogen (Low) | 80 | -0.31 (-2.05 to +1.60) | 80 | -0.31 (-2.05 to +1.60) |
| L3 | Gemini 3.7 Flash | 80 | -0.79 (-1.74 to +0.13) | 80 | -0.79 (-1.74 to +0.13) |
| L3 | Gemini 4 Hydrogen (Low) | 80 | -0.06 (-2.00 to +2.95) | 79 | -1.32 (-2.25 to -0.54) |
| L4 | Gemini 3.7 Flash | 80 | -5.35 (-9.37 to -1.60) | 80 | -5.35 (-9.37 to -1.60) |
| L4 | Gemini 4 Hydrogen (Low) | 80 | -7.97 (-11.62 to -4.66) | 80 | -7.97 (-11.62 to -4.66) |
| L5 | Gemini 3.7 Flash | 80 | +3.26 (+1.65 to +4.75) | 80 | +3.26 (+1.65 to +4.75) |
| L5 | Gemini 4 Hydrogen (Low) | 80 | +0.19 (-1.16 to +1.21) | 80 | +0.19 (-1.16 to +1.21) |
| L5 | Gemini 3.8 Flash | 80 | +4.43 (+2.19 to +7.37) | 79 | +3.30 (+1.84 to +4.64) |
| L5 | Qwen3-VL 235B | 80 | +13.51 (+9.83 to +17.66) | 69 | +8.34 (+6.18 to +10.46) |
| L6 | Gemini 3.7 Flash | 80 | +6.28 (+2.25 to +11.39) | 76 | +1.74 (+0.41 to +3.11) |
| L6 | Gemini 4 Hydrogen (Low) | 80 | -2.45 (-4.01 to -1.18) | 80 | -2.45 (-4.01 to -1.18) |
| L6 | Gemini 3.8 Flash | 80 | +15.27 (+8.32 to +22.91) | 68 | +1.32 (+0.07 to +2.43) |
| L6 | Qwen3-VL 235B | 80 | +40.43 (+36.07 to +44.99) | 67 | +33.30 (+30.23 to +36.22) |
| L7 | Gemini 3.7 Flash | 80 | +3.50 (+1.28 to +5.79) | 80 | +3.50 (+1.28 to +5.79) |
| L7 | Gemini 4 Hydrogen (Low) | 80 | +3.24 (+1.06 to +5.67) | 80 | +3.24 (+1.06 to +5.67) |
| L7 | Gemini 3.8 Flash | 80 | +4.03 (+1.29 to +7.05) | 78 | +2.58 (+0.42 to +4.57) |
| L7 | Qwen3-VL 235B | 80 | +19.46 (+15.22 to +24.06) | 66 | +12.77 (+9.72 to +16.18) |
| L8 | Gemini 3.7 Flash | 80 | +0.56 (-0.34 to +1.49) | 80 | +0.56 (-0.34 to +1.49) |
| L8 | Gemini 4 Hydrogen (Low) | 80 | -0.51 (-1.05 to -0.06) | 80 | -0.51 (-1.05 to -0.06) |
| L8 | Gemini 3.8 Flash | 80 | +2.61 (+0.33 to +5.96) | 78 | +0.66 (-0.14 to +1.42) |
| L8 | Qwen3-VL 235B | 80 | +3.69 (+1.63 to +6.58) | 79 | +2.57 (+1.34 to +4.06) |
| L9 | Gemini 3.7 Flash | 15 | -2.58 (-10.36 to +2.13) | 15 | -2.58 (-10.36 to +2.13) |
| L9 | Gemini 4 Hydrogen (Low) | 15 | +1.66 (-6.60 to +6.55) | 15 | +1.66 (-6.60 to +6.55) |
| N1 | Gemini 3.7 Flash | 40 | +1.02 (-3.58 to +7.05) | 39 | -1.32 (-4.29 to +1.76) |
| N1 | Gemini 4 Hydrogen (Low) | 40 | -6.70 (-9.72 to -3.96) | 40 | -6.70 (-9.72 to -3.96) |
| N1 | Gemini 3.8 Flash | 40 | +4.61 (-1.62 to +12.06) | 37 | -1.17 (-4.18 to +1.83) |
| N1 | Qwen3-VL 235B | 40 | +34.44 (+27.08 to +42.36) | 32 | +24.81 (+19.90 to +30.37) |
| N2 | Gemini 3.7 Flash | 40 | -0.32 (-5.92 to +5.46) | 30 | -8.49 (-12.92 to -3.89) |
| N2 | Gemini 4 Hydrogen (Low) | 40 | -0.89 (-4.50 to +2.30) | 40 | -0.89 (-4.50 to +2.30) |
| N3 | Gemini 3.7 Flash | 40 | -1.62 (-4.60 to +3.05) | 39 | -3.63 (-4.91 to -2.51) |
| N3 | Gemini 4 Hydrogen (Low) | 40 | -2.57 (-6.01 to +2.90) | 39 | -4.93 (-6.46 to -3.64) |
| N3 | Gemini 3.8 Flash | 40 | -0.79 (-3.64 to +3.82) | 39 | -2.77 (-3.96 to -1.72) |
| N3 | Qwen3-VL 235B | 40 | +40.11 (+36.66 to +44.26) | 37 | +36.90 (+35.34 to +38.50) |
| N4 | Gemini 3.7 Flash | 40 | +19.34 (+11.46 to +27.24) | 40 | +19.34 (+11.46 to +27.24) |
| N4 | Gemini 4 Hydrogen (Low) | 40 | +3.66 (-5.08 to +12.26) | 40 | +3.66 (-5.08 to +12.26) |
| N4 | Gemini 3.8 Flash | 40 | +21.85 (+13.05 to +30.33) | 40 | +21.85 (+13.05 to +30.33) |
| N4 | Qwen3-VL 235B | 40 | +55.67 (+47.36 to +63.48) | 15 | +44.24 (+29.31 to +58.21) |
| N5 | Gemini 3.7 Flash | 40 | +4.08 (-1.09 to +9.58) | 40 | +4.08 (-1.09 to +9.58) |
| N5 | Gemini 4 Hydrogen (Low) | 40 | +6.04 (+0.42 to +12.97) | 38 | +3.21 (-1.08 to +8.93) |
| N6 | Gemini 3.7 Flash | 40 | -0.18 (-0.95 to +0.44) | 40 | -0.18 (-0.95 to +0.44) |
| N6 | Gemini 4 Hydrogen (Low) | 40 | -0.89 (-1.64 to -0.31) | 40 | -0.89 (-1.64 to -0.31) |

## Coverage and accuracy by stratum

| Stratum | Reader | Usable / attempted | Strict NES | Answered NES | Median seconds |
|---|---|---:|---:|---:|---:|
| L1 | GPT-6.2 Sol (low) | 80 / 80 | 91.45% | 91.45% | 8.4 |
| L1 | Gemini 3.7 Flash | 80 / 80 | 91.22% | 91.22% | 7.8 |
| L1 | Gemini 4 Hydrogen (Low) | 80 / 80 | 93.77% | 93.77% | 10.0 |
| L2 | GPT-6.2 Sol (low) | 80 / 80 | 81.27% | 81.27% | 8.7 |
| L2 | Gemini 3.7 Flash | 80 / 80 | 80.25% | 80.25% | 5.6 |
| L2 | Gemini 4 Hydrogen (Low) | 80 / 80 | 81.58% | 81.58% | 11.0 |
| L3 | GPT-6.2 Sol (low) | 80 / 80 | 95.13% | 95.13% | 7.8 |
| L3 | Gemini 3.7 Flash | 80 / 80 | 95.92% | 95.92% | 5.6 |
| L3 | Gemini 4 Hydrogen (Low) | 79 / 80 | 95.19% | 96.40% | 9.6 |
| L4 | GPT-6.2 Sol (low) | 80 / 80 | 77.87% | 77.87% | 8.9 |
| L4 | Gemini 3.7 Flash | 80 / 80 | 83.22% | 83.22% | 4.9 |
| L4 | Gemini 4 Hydrogen (Low) | 80 / 80 | 85.85% | 85.85% | 11.2 |
| L5 | GPT-6.2 Sol (low) | 80 / 80 | 67.60% | 67.60% | 22.3 |
| L5 | Gemini 3.7 Flash | 80 / 80 | 64.34% | 64.34% | 14.0 |
| L5 | Gemini 4 Hydrogen (Low) | 80 / 80 | 67.41% | 67.41% | 17.3 |
| L5 | Gemini 3.8 Flash | 79 / 80 | 63.17% | 63.97% | 12.3 |
| L5 | Qwen3-VL 235B | 69 / 80 | 54.09% | 62.72% | 81.4 |
| L6 | GPT-6.2 Sol (low) | 80 / 80 | 88.15% | 88.15% | 12.6 |
| L6 | Gemini 3.7 Flash | 76 / 80 | 81.87% | 86.17% | 9.1 |
| L6 | Gemini 4 Hydrogen (Low) | 80 / 80 | 90.60% | 90.60% | 12.4 |
| L6 | Gemini 3.8 Flash | 68 / 80 | 72.87% | 85.73% | 5.5 |
| L6 | Qwen3-VL 235B | 67 / 80 | 47.72% | 56.98% | 35.4 |
| L7 | GPT-6.2 Sol (low) | 80 / 80 | 61.98% | 61.98% | 10.8 |
| L7 | Gemini 3.7 Flash | 80 / 80 | 58.48% | 58.48% | 8.3 |
| L7 | Gemini 4 Hydrogen (Low) | 80 / 80 | 58.74% | 58.74% | 10.9 |
| L7 | Gemini 3.8 Flash | 78 / 80 | 57.95% | 59.44% | 5.5 |
| L7 | Qwen3-VL 235B | 66 / 80 | 42.53% | 51.55% | 26.9 |
| L8 | GPT-6.2 Sol (low) | 80 / 80 | 90.39% | 90.39% | 10.5 |
| L8 | Gemini 3.7 Flash | 80 / 80 | 89.83% | 89.83% | 7.1 |
| L8 | Gemini 4 Hydrogen (Low) | 80 / 80 | 90.90% | 90.90% | 12.1 |
| L8 | Gemini 3.8 Flash | 78 / 80 | 87.78% | 90.03% | 5.2 |
| L8 | Qwen3-VL 235B | 79 / 80 | 86.70% | 87.80% | 27.5 |
| L9 | GPT-6.2 Sol (low) | 15 / 15 | 94.23% | 94.23% | 64.5 |
| L9 | Gemini 3.7 Flash | 15 / 15 | 96.81% | 96.81% | 29.2 |
| L9 | Gemini 4 Hydrogen (Low) | 15 / 15 | 92.57% | 92.57% | 38.4 |
| N1 | GPT-6.2 Sol (low) | 40 / 40 | 79.27% | 79.27% | 13.7 |
| N1 | Gemini 3.7 Flash | 39 / 40 | 78.25% | 80.26% | 8.6 |
| N1 | Gemini 4 Hydrogen (Low) | 40 / 40 | 85.97% | 85.97% | 11.6 |
| N1 | Gemini 3.8 Flash | 37 / 40 | 74.66% | 80.71% | 5.3 |
| N1 | Qwen3-VL 235B | 32 / 40 | 44.83% | 56.04% | 37.2 |
| N2 | GPT-6.2 Sol (low) | 40 / 40 | 23.69% | 23.69% | 11.8 |
| N2 | Gemini 3.7 Flash | 30 / 40 | 24.01% | 32.01% | 9.1 |
| N2 | Gemini 4 Hydrogen (Low) | 40 / 40 | 24.58% | 24.58% | 11.2 |
| N3 | GPT-6.2 Sol (low) | 40 / 40 | 88.00% | 88.00% | 21.2 |
| N3 | Gemini 3.7 Flash | 39 / 40 | 89.62% | 91.92% | 15.0 |
| N3 | Gemini 4 Hydrogen (Low) | 39 / 40 | 90.57% | 92.89% | 11.6 |
| N3 | Gemini 3.8 Flash | 39 / 40 | 88.79% | 91.06% | 6.5 |
| N3 | Qwen3-VL 235B | 37 / 40 | 47.89% | 51.77% | 68.4 |
| N4 | GPT-6.2 Sol (low) | 40 / 40 | 67.99% | 67.99% | 19.6 |
| N4 | Gemini 3.7 Flash | 40 / 40 | 48.65% | 48.65% | 22.8 |
| N4 | Gemini 4 Hydrogen (Low) | 40 / 40 | 64.33% | 64.33% | 17.9 |
| N4 | Gemini 3.8 Flash | 40 / 40 | 46.14% | 46.14% | 16.8 |
| N4 | Qwen3-VL 235B | 15 / 40 | 12.32% | 32.85% | 377.0 |
| N5 | GPT-6.2 Sol (low) | 40 / 40 | 88.08% | 88.08% | 13.2 |
| N5 | Gemini 3.7 Flash | 40 / 40 | 84.00% | 84.00% | 8.7 |
| N5 | Gemini 4 Hydrogen (Low) | 38 / 40 | 82.05% | 86.37% | 12.8 |
| N6 | GPT-6.2 Sol (low) | 40 / 40 | 68.75% | 68.75% | 11.6 |
| N6 | Gemini 3.7 Flash | 40 / 40 | 68.93% | 68.93% | 6.1 |
| N6 | Gemini 4 Hydrogen (Low) | 40 / 40 | 69.65% | 69.65% | 11.4 |

## Measurement card

- **Truth.** Public references are the source datasets’ published transcriptions. The matched owner result uses the historical truth revision from the [original subscription comparison](gpt-subscription-ocr.md), which describes drafting, owner adjudication and residual shared-error bias for Gemini.
- **Selection.** Every frozen public page, across all 15 strata. Gemini 3.8 Flash and Qwen3-VL 235B are paired only on the 440 reference pages where their saved requests match. The historical balanced sample remains a separate comparison.
- **Comparison.** Codex receipts match the original GPT model, low effort, frozen JPEG hash and prompt hash. The December continuation used Codex CLI 0.174.0-alpha.17. The Gemini 3.7 Flash, Gemini 3.8 Flash and Qwen3-VL 235B request hashes verify against the frozen inputs. Hydrogen receipts match the job, model, route and recorded JPEG hash. Its earlier collector used the same benchmark prompt after a tool instruction, and its receipts lack a prompt hash. On the JPEG reconstruction path it recorded the expected digest. All comparisons use the same current public scorer. The owner figures reuse the historical scoring and references.
- **Noise.** The public intervals use 10,000 matched-page bootstrap resamples. The public run has one saved Sol reply per page and has no measured rerun floor. The historical owner panel uses its 0.49-point floor. Treat intervals across zero and owner differences inside that floor as ties.
- **Scope.** These figures cover the selected benchmark images and configured routes. Public strata differ in size, so the pooled score weights pages equally. The comparisons measure the readers with their respective harness settings, including tool and generation limits.
