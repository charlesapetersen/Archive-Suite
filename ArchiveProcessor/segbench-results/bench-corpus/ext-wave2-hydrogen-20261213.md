# Gemini 4 Hydrogen Low — retained results

Only the independently sourced draws remain after the [ground truth audit](gt-audit.md).
The [score file](ext-wave2-hydrogen-20261213.json) preserves their original measurements.

| Stratum | With text | Strict NES | 95% NES interval | Word F1 | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| E3 · Degraded English typescripts | 40/40 | 95.66% | 93.06%–97.73% | 97.88% | 4.38% |

| Stratum | Sol strict NES | Sol word F1 | Sol CER | Hydrogen minus Sol NES (pp) | 95% paired interval (pp) |
| --- | ---: | ---: | ---: | ---: | ---: |
| E3 | 95.53% | 97.46% | 4.56% | +0.1205 | -0.2032 to +0.5428 |

## Measurement card

- **Truth and selection.** Each row covers all 40 pages of the indicated draw. The
  [corpus record](README.md) gives the external sources and transcription conventions.
- **Comparison.** The extension-v1 scorer averages whole-page readings equally.
  NES measures character sequence similarity and word F1 measures word overlap.
- **Noise and scope.** Intervals refer to pages within each draw. Results describe
  these editions and settings. The original combined run totals no longer apply.
