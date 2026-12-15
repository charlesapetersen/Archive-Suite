# Gemini 4 Hydrogen Low — retained results

Only the independently sourced draws remain after the [ground truth audit](gt-audit.md).
The [score file](ext-wave6-hydrogen-20261214.json) preserves their original measurements.

| Stratum | With text | Strict NES | 95% NES interval | Word F1 | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| E13 · Japanese kuzushiji earthquake reports | 40/40 | 38.51% | 33.39%–43.71% | 69.18% | 92.48% |
| E15 · Pentagon Papers typescript | 33/40 | 78.26% | 65.72%–89.54% | 80.73% | 22.03% |

| Stratum | Sol strict NES | Sol word F1 | Hydrogen minus Sol NES (pp) | 95% paired interval (pp) |
| --- | ---: | ---: | ---: | ---: |
| E13 | 53.06% | 75.25% | -14.5472 | -19.6672 to -9.3076 |
| E15 | 95.54% | 97.82% | -17.2828 | -29.7148 to -7.2758 |

## Measurement card

- **Truth and selection.** Each row covers all 40 pages of the indicated draw. The
  [corpus record](README.md) gives the external sources and transcription conventions.
- **Comparison.** The extension-v1 scorer averages whole-page readings equally.
  NES measures character sequence similarity and word F1 measures word overlap.
- **Noise and scope.** Intervals refer to pages within each draw. Results describe
  these editions and settings. The original combined run totals no longer apply.
