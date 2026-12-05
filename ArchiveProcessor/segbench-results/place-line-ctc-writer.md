# Third Hand-Layer Writer: One Run per Line, Words at CTC Positions (`W46.place-line-ctc-writer`)

Evaluates the `ctc` writer added to `place_geom_writer.swift` and `place_hands_lines.WRITERS` (`('word', 'lab', 'ctc')`): one PDF `BT ... ET` text object per line, placing each word at its CTC horizontal span via `Tm` + `Tz` (degrading cleanly to a single fitted line run when per-word CTC boxes are absent).

## Test (1) — Invented-page headless proof

- **PASS:** `True` (`BT` runs = `2` for `2` lines, PDFKit drag pass = `2/2`, max normalized X error = `0.0`, fallback line without CTC boxes passed = `True`).

## Test (2) — Three-writer line-pass table (paired page bootstrap, 2,000 draws, seed 46)

| collection | detector | method | reading | pages | lines | `word` | `lab` | **`ctc`** | Δ (`ctc − lab`, 95% CI) | Δ (`ctc − word`, 95% CI) |
|---|---|---|---|---:|---:|---:|---:|---:|---|---|
| L2-bentham | `blla` | `ctc-mccatmus-conf` | `qwen3.6-27b` | 14 | 314 | 45.9% | 35.7% | **65.9%** | +30.25 (+21.19 to +37.82) | +20.06 (+9.70 to +31.33) |
| L2-bentham | `blla` | `ctc-mccatmus-conf` | `truth` | 14 | 314 | 51.9% | 39.8% | **69.4%** | +29.62 (+21.47 to +36.07) | +17.52 (+10.88 to +24.01) |
| L2-bentham | `gutenocr` | `ctc-mccatmus-cer` | `qwen3.6-27b` | 14 | 314 | 64.0% | 34.4% | **75.5%** | +41.08 (+27.67 to +54.35) | +11.46 (+3.77 to +20.30) |
| L2-bentham | `gutenocr` | `ctc-mccatmus-cer` | `truth` | 14 | 314 | 70.7% | 36.0% | **80.6%** | +44.59 (+32.96 to +56.05) | +9.87 (+4.31 to +16.46) |
| L2-bentham | `gutenocr` | `ctc-mccatmus-conf` | `qwen3.6-27b` | 14 | 314 | 64.0% | 34.1% | **75.5%** | +41.40 (+28.15 to +54.57) | +11.46 (+3.75 to +20.41) |
| L2-bentham | `gutenocr` | `ctc-mccatmus-conf` | `truth` | 14 | 314 | 70.1% | 35.4% | **79.0%** | +43.63 (+32.23 to +55.00) | +8.92 (+3.79 to +15.00) |
| L2-bentham | `gutenocr` | `ctc-mccatmus-lines` | `qwen3.6-27b` | 14 | 314 | 63.7% | 34.4% | **75.2%** | +40.76 (+27.48 to +53.85) | +11.46 (+3.77 to +20.30) |
| L2-bentham | `gutenocr` | `ctc-mccatmus-lines` | `truth` | 14 | 314 | 70.4% | 36.0% | **80.3%** | +44.27 (+32.49 to +55.67) | +9.87 (+4.31 to +16.46) |
| L2-bentham | `gutenocr` | `ctc-mccatmus-s1` | `qwen3.6-27b` | 14 | 314 | 64.0% | 34.4% | **75.5%** | +41.08 (+27.67 to +54.35) | +11.46 (+3.77 to +20.30) |
| L2-bentham | `gutenocr` | `ctc-mccatmus-s1` | `truth` | 14 | 314 | 70.7% | 36.0% | **80.6%** | +44.59 (+32.96 to +56.05) | +9.87 (+4.31 to +16.46) |
| L2-bentham | `gutenocr` | `ctc-mccatmus-s8` | `qwen3.6-27b` | 14 | 314 | 63.1% | 33.4% | **74.2%** | +40.76 (+27.45 to +53.56) | +11.15 (+3.75 to +19.75) |
| L2-bentham | `gutenocr` | `ctc-mccatmus-s8` | `truth` | 14 | 314 | 69.4% | 34.4% | **78.3%** | +43.95 (+32.75 to +54.91) | +8.92 (+3.79 to +15.00) |
| L2-bentham | `gutenocr-mlx` | `ctc-mccatmus-cer` | `qwen3.6-27b` | 14 | 314 | 13.4% | 5.1% | **15.9%** | +10.83 (+7.61 to +13.92) | +2.55 (-0.63 to +5.92) |
| L2-bentham | `gutenocr-mlx` | `ctc-mccatmus-cer` | `truth` | 14 | 314 | 15.6% | 8.3% | **20.1%** | +11.78 (+7.88 to +15.96) | +4.46 (+1.71 to +7.53) |
| L2-bentham | `gutenocr-mlx` | `ctc-mccatmus-conf` | `qwen3.6-27b` | 14 | 314 | 13.1% | 5.1% | **15.9%** | +10.83 (+7.61 to +13.92) | +2.87 (-0.30 to +6.21) |
| L2-bentham | `gutenocr-mlx` | `ctc-mccatmus-conf` | `truth` | 14 | 314 | 15.0% | 8.3% | **19.7%** | +11.46 (+7.72 to +15.61) | +4.78 (+2.13 to +7.81) |
| L2-bentham | `gutenocr-mlx` | `ctc-mccatmus-lines` | `qwen3.6-27b` | 14 | 314 | 13.1% | 5.1% | **15.9%** | +10.83 (+7.61 to +13.92) | +2.87 (-0.30 to +6.21) |
| L2-bentham | `gutenocr-mlx` | `ctc-mccatmus-lines` | `truth` | 14 | 314 | 15.3% | 8.3% | **20.1%** | +11.78 (+7.88 to +15.96) | +4.78 (+2.13 to +7.81) |
| L2-bentham | `gutenocr-mlx` | `ctc-mccatmus-s1` | `qwen3.6-27b` | 14 | 314 | 13.1% | 5.1% | **15.9%** | +10.83 (+7.61 to +13.92) | +2.87 (-0.30 to +6.21) |
| L2-bentham | `gutenocr-mlx` | `ctc-mccatmus-s1` | `truth` | 14 | 314 | 15.3% | 8.3% | **20.1%** | +11.78 (+7.88 to +15.96) | +4.78 (+2.13 to +7.81) |
| L2-bentham | `gutenocr-mlx` | `ctc-mccatmus-s8` | `qwen3.6-27b` | 14 | 314 | 11.1% | 3.5% | **14.0%** | +10.51 (+7.93 to +13.23) | +2.87 (+0.00 to +5.97) |
| L2-bentham | `gutenocr-mlx` | `ctc-mccatmus-s8` | `truth` | 14 | 314 | 13.1% | 4.1% | **15.3%** | +11.15 (+8.09 to +14.05) | +2.23 (+0.00 to +4.79) |
| L2-bentham | `ppocrv6` | `ctc-mccatmus-conf` | `qwen3.6-27b` | 14 | 314 | 56.7% | 53.2% | **66.2%** | +13.06 (+3.34 to +23.12) | +9.55 (+2.96 to +17.33) |
| L2-bentham | `ppocrv6` | `ctc-mccatmus-conf` | `truth` | 14 | 314 | 62.4% | 56.1% | **70.1%** | +14.01 (+6.56 to +20.98) | +7.64 (+3.59 to +12.65) |
| owner-hand | `blla` | `ctc-mccatmus-conf` | `qwen3.6-27b` | 20 | 475 | 34.5% | 42.9% | **48.6%** | +5.68 (+0.73 to +10.53) | +14.11 (+8.35 to +19.59) |
| owner-hand | `blla` | `ctc-mccatmus-conf` | `truth` | 20 | 475 | 34.9% | 44.0% | **50.1%** | +6.11 (+0.59 to +11.37) | +15.16 (+9.13 to +21.40) |
| owner-hand | `gutenocr` | `ctc-mccatmus-cer` | `qwen3.6-27b` | 20 | 475 | 42.1% | 39.6% | **53.3%** | +13.68 (+7.27 to +19.45) | +11.16 (+5.71 to +17.55) |
| owner-hand | `gutenocr` | `ctc-mccatmus-cer` | `truth` | 20 | 475 | 43.6% | 40.2% | **55.6%** | +15.37 (+8.70 to +21.24) | +12.00 (+7.46 to +17.11) |
| owner-hand | `gutenocr` | `ctc-mccatmus-conf` | `qwen3.6-27b` | 20 | 475 | 42.1% | 39.6% | **53.3%** | +13.68 (+7.27 to +19.45) | +11.16 (+5.71 to +17.55) |
| owner-hand | `gutenocr` | `ctc-mccatmus-conf` | `truth` | 20 | 475 | 43.6% | 40.2% | **55.6%** | +15.37 (+8.70 to +21.24) | +12.00 (+7.46 to +17.11) |
| owner-hand | `gutenocr` | `ctc-mccatmus-lines` | `qwen3.6-27b` | 20 | 475 | 41.9% | 39.6% | **52.6%** | +13.05 (+6.79 to +18.75) | +10.74 (+5.31 to +17.14) |
| owner-hand | `gutenocr` | `ctc-mccatmus-lines` | `truth` | 20 | 475 | 43.4% | 40.2% | **55.2%** | +14.95 (+8.33 to +20.82) | +11.79 (+7.08 to +17.07) |
| owner-hand | `gutenocr` | `ctc-mccatmus-s1` | `qwen3.6-27b` | 20 | 475 | 38.1% | 36.4% | **49.1%** | +12.63 (+6.27 to +18.70) | +10.95 (+5.53 to +17.45) |
| owner-hand | `gutenocr` | `ctc-mccatmus-s1` | `truth` | 20 | 475 | 43.6% | 40.2% | **55.6%** | +15.37 (+8.70 to +21.24) | +12.00 (+7.46 to +17.11) |
| owner-hand | `gutenocr` | `ctc-mccatmus-s8` | `qwen3.6-27b` | 20 | 475 | 37.3% | 32.4% | **44.2%** | +11.79 (+6.41 to +17.32) | +6.95 (+3.03 to +11.17) |
| owner-hand | `gutenocr` | `ctc-mccatmus-s8` | `truth` | 20 | 475 | 36.6% | 30.9% | **43.4%** | +12.42 (+6.10 to +18.65) | +6.74 (+2.76 to +11.29) |
| owner-hand | `gutenocr-mlx` | `ctc-mccatmus-cer` | `qwen3.6-27b` | 20 | 475 | 2.5% | 2.9% | **3.6%** | +0.63 (-0.68 to +2.08) | +1.05 (-0.19 to +2.33) |
| owner-hand | `gutenocr-mlx` | `ctc-mccatmus-cer` | `truth` | 20 | 475 | 4.0% | 3.4% | **5.1%** | +1.68 (+0.00 to +3.50) | +1.05 (-0.17 to +2.48) |
| owner-hand | `gutenocr-mlx` | `ctc-mccatmus-conf` | `qwen3.6-27b` | 20 | 475 | 2.3% | 2.9% | **3.4%** | +0.42 (-0.74 to +1.62) | +1.05 (-0.19 to +2.33) |
| owner-hand | `gutenocr-mlx` | `ctc-mccatmus-conf` | `truth` | 20 | 475 | 3.8% | 3.4% | **4.8%** | +1.47 (-0.20 to +3.12) | +1.05 (-0.17 to +2.48) |
| owner-hand | `gutenocr-mlx` | `ctc-mccatmus-lines` | `qwen3.6-27b` | 20 | 475 | 2.3% | 2.9% | **3.4%** | +0.42 (-0.74 to +1.62) | +1.05 (-0.19 to +2.33) |
| owner-hand | `gutenocr-mlx` | `ctc-mccatmus-lines` | `truth` | 20 | 475 | 3.8% | 3.4% | **4.8%** | +1.47 (-0.20 to +3.12) | +1.05 (-0.17 to +2.48) |
| owner-hand | `gutenocr-mlx` | `ctc-mccatmus-s1` | `qwen3.6-27b` | 20 | 475 | 2.1% | 2.9% | **3.2%** | +0.21 (-0.89 to +1.37) | +1.05 (-0.19 to +2.33) |
| owner-hand | `gutenocr-mlx` | `ctc-mccatmus-s1` | `truth` | 20 | 475 | 3.8% | 3.4% | **4.8%** | +1.47 (-0.20 to +3.12) | +1.05 (-0.17 to +2.48) |
| owner-hand | `gutenocr-mlx` | `ctc-mccatmus-s8` | `qwen3.6-27b` | 20 | 475 | 2.9% | 1.3% | **3.6%** | +2.32 (+0.84 to +4.26) | +0.63 (-0.22 to +1.64) |
| owner-hand | `gutenocr-mlx` | `ctc-mccatmus-s8` | `truth` | 20 | 475 | 3.6% | 1.7% | **4.8%** | +3.16 (+1.23 to +5.56) | +1.26 (+0.33 to +2.52) |
| owner-hand | `ppocrv6` | `ctc-mccatmus-conf` | `qwen3.6-27b` | 20 | 475 | 34.5% | 25.1% | **42.3%** | +17.26 (+12.11 to +24.05) | +7.79 (+0.24 to +14.61) |
| owner-hand | `ppocrv6` | `ctc-mccatmus-conf` | `truth` | 20 | 475 | 34.9% | 26.3% | **44.2%** | +17.89 (+12.47 to +25.17) | +9.26 (+1.66 to +16.03) |

## Test (3) — Truth's own lines ceiling

| collection | `word` | `lab` | **`ctc`** |
|---|---:|---:|---:|
| L2-bentham | 77.7% (244/314) | 96.2% (302/314) | **86.3% (271/314)** |
| owner-hand | 34.3% (163/475) | 79.8% (379/475) | **71.4% (339/475)** |

## Test (4) — Shipped placer replay check

- Checked **136** stored `(word, lab)` rows for `blla.ctc-mccatmus-conf`: **0** mismatches.

## Measurement card

- **Truth.** Frozen handwriting placement truth (`place_truth`, owner's hands + Bentham), unchanged.
- **Selection.** Every kept page in `place_hands` for shipped `blla.ctc-mccatmus-conf`, cached `gutenocr`, and `ppocrv6` on `truth` and `qwen3.6-27b`.
- **Comparison.** Identical truth, drags, and `place_functional` PDFKit drag scorer across `word`, `lab`, and `ctc` writers; paired page bootstrap (2,000 draws, seed 46).
- **Scope.** Mac-local, `$0`, zero new model inference; pick changes only if `ctc` resolves ahead of `lab` on owner's hands without a resolved loss on Bentham.
