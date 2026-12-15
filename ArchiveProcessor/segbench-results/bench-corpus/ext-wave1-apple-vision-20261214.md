# Apple Vision (macOS 27.2.1) — retained results

Only the independently sourced draws remain after the [ground truth audit](gt-audit.md).
The [score file](ext-wave1-apple-vision-20261214.json) preserves their original measurements.

| Stratum | Script / Language | Staged pack | With text | Strict NES | 95% interval | Strict Word F1 | Chars read / truth | Mean s/p |
|---|---|---|---:|---:|---:|---:|---:|---:|
| `E3` | Latn · English (US typescripts) | local kept | 40/40 | 87.10% | 81.48%–91.85% | 87.22% | 45,173 / 58,609 | 0.601 |
| `N11` | Beng · Historical Bengali print | `wave4b-l4` | 40/40 | 25.70% | 25.10%–26.27% | 0.00% | 25,000 / 31,238 | 0.148 |

| Stratum | Named tag | Auto NES | Named NES | Δ NES (named − auto) | Auto Word F1 | Named Word F1 |
|---|---|---:|---:|---:|---:|---:|
| `E3` | `en-US` | 87.10% | 87.20% | +0.10 pts | 87.22% | 87.50% |

## Measurement card

- **Truth and selection.** Each row covers all 40 pages of the indicated draw. The
  [corpus record](README.md) gives the external sources and transcription conventions.
- **Comparison.** The extension-v1 scorer averages whole-page readings equally.
  NES measures character sequence similarity and word F1 measures word overlap.
- **Noise and scope.** Intervals refer to pages within each draw. Results describe
  these editions and settings. The original combined run totals no longer apply.
