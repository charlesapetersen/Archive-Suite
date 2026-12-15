# Gemini 4 Hydrogen Low — retained results

Only the independently sourced draws remain after the [ground truth audit](gt-audit.md).
The [score file](ext-wave8-hydrogen-20261214.json) preserves their original measurements.

| Stratum | With text | With target script | Strict NES | 95% NES interval | Word F1 | CER |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| L15 · Ål parish register openings, 1692–1720 | 40/40 | 40/40 | 64.26% | 59.64%–68.90% | 58.78% | 37.99% |
| N15 · Hausa Ajami poetry from northern Nigeria | 40/40 | 29/40 | 21.40% | 16.97%–25.93% | 1.55% | 82.89% |

| Stratum | Sol strict NES | Sol word F1 | Hydrogen minus Sol NES (pp) | 95% paired interval (pp) |
| --- | ---: | ---: | ---: | ---: |
| L15 | 69.91% | 65.89% | -5.6516 | -10.1076 to -0.7506 |
| N15 | 9.42% | 0.28% | +11.9771 | +7.5120 to +16.4481 |

## Measurement card

- **Truth and selection.** Each row covers all 40 pages of the indicated draw. The
  [corpus record](README.md) gives the external sources and transcription conventions.
- **Comparison.** The extension-v1 scorer averages whole-page readings equally.
  NES measures character sequence similarity and word F1 measures word overlap.
- **Noise and scope.** Intervals refer to pages within each draw. Results describe
  these editions and settings. The original combined run totals no longer apply.
