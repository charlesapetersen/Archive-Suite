# Gemini 4 Hydrogen Low — retained results

Only the independently sourced draws remain after the [ground truth audit](gt-audit.md).
The [score file](ext-wave7-hydrogen-20261214.json) preserves their original measurements.

| Stratum | With text | With target script | Strict NES | 95% NES interval | Word F1 | CER |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| N25 · Javanese book print | 40/40 | 20/40 | 4.85% | 3.58%–6.22% | 0.72% | 96.82% |

| Stratum | Sol strict NES | Sol word F1 | Hydrogen minus Sol NES (pp) | 95% paired interval (pp) |
| --- | ---: | ---: | ---: | ---: |
| N25 | 5.89% | 2.45% | -1.0454 | -2.3649 to +0.2729 |

## Measurement card

- **Truth and selection.** Each row covers all 40 pages of the indicated draw. The
  [corpus record](README.md) gives the external sources and transcription conventions.
- **Comparison.** The extension-v1 scorer averages whole-page readings equally.
  NES measures character sequence similarity and word F1 measures word overlap.
- **Noise and scope.** Intervals refer to pages within each draw. Results describe
  these editions and settings. The original combined run totals no longer apply.
