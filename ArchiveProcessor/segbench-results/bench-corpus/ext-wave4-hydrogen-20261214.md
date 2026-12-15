# Gemini 4 Hydrogen Low — retained results

Only the independently sourced draws remain after the [ground truth audit](gt-audit.md).
The [score file](ext-wave4-hydrogen-20261214.json) preserves their original measurements.

| Stratum | With text | Strict NES | 95% NES interval | Word F1 | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| N11 · Historical Bengali print | 40/40 | 98.05% | 97.56%–98.45% | 96.97% | 1.99% |

| Stratum | Sol strict NES | Sol word F1 | Sol CER | Hydrogen minus Sol NES (pp) | 95% paired interval (pp) |
| --- | ---: | ---: | ---: | ---: | ---: |
| N11 | 97.75% | 96.02% | 2.29% | +0.3022 | -0.1352 to +0.7319 |

## Measurement card

- **Truth and selection.** Each row covers all 40 pages of the indicated draw. The
  [corpus record](README.md) gives the external sources and transcription conventions.
- **Comparison.** The extension-v1 scorer averages whole-page readings equally.
  NES measures character sequence similarity and word F1 measures word overlap.
- **Noise and scope.** Intervals refer to pages within each draw. Results describe
  these editions and settings. The original combined run totals no longer apply.
