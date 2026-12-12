# Why Qwen3.6 27B's whole newspaper readings run out of output room (W46.newspaper-27b-token-room)

The verdict: it is a loop. Qwen3.6 27B does not need more room to finish these pages. Given 16,384 output tokens, it
transcribed about 1,750 words of the page faithfully and then repeated one ten-word phrase until the limit.

The setup was one request on `newsbench__mss3413201417-29`, one of the two L9 scans that failed at 8,192 tokens and then
again at 16,384. It used the app's deployed route: OpenRouter `qwen/qwen3.6-27b` pinned to chutes/fp8 with fallbacks
off, reasoning off and temperature 0. It sent the app's OCR prompt, read verbatim from `OCRPrompt.swift`, and the page as
a 2,048-pixel JPEG at quality 0.85. `max_tokens` was 16,384. The script is `scripts/segbench/diag_27b_cutoff.py`. Figures
are in `diag-newspaper-27b-cutoff.json`. The reply itself stays in scratch
(`~/Library/Caches/ArchiveSuiteRehearsal/read-flag-newspaper-27b-token-room/diagnostic/`).

| | |
|---|---|
| finish | `length` (provider Chutes, 189 s) |
| tokens | 4,328 in, 16,384 out, $0.0409 |
| public transcription | 4,910 words, 28,865 characters |
| reply | 11,711 words, 63,804 characters |
| 5-word runs of the transcription the reply contains | 30.5% |
| loop starts at | character 9,473 (about word 1,750), mid-sentence |
| repeated phrase | "and the sublime energy of a nation, our battle-cries," to the end |

The trace below counts 5-word runs in each 500-word stretch of the reply:

| reply words | in the transcription | already said earlier in the reply |
|---|---|---|
| 0-500 | 0.83 | 0.00 |
| 500-1000 | 0.93 | 0.00 |
| 1000-1500 | 0.95 | 0.00 |
| 1500-2000 | 0.50 | 0.00 |
| 2000-11707 (20 stretches) | 0.30 each | 1.00 each |

From word 2,000 on, every stretch is entirely a repeat and adds no new words from the transcription. The full
transcription would take about 7,000 to 8,000 tokens, which fits inside the old 8,192-token limit. The other L9 pages
that succeeded have transcriptions up to about 31,700 characters, longer than this one. Room was never the
constraint, so doubling it only doubles the cost of a failed page.

The first attempt was refused before reaching any provider (HTTP 404) and nothing was billed. The script had used
the bench's frozen price ceiling of $2.00/M output, and chutes/fp8 now lists $2.43/M. The app is not affected
because it takes the listed price as its ceiling (`OpenRouterPrices`, up to 3x the bench's price). The rerun used
the listed price, as the app does.

## Measurement card

- **Truth.** NewsBench's public transcription of the scan, frozen in `bench-corpus-frozen/L9`. The owner did not
  check it. No drafter is involved.
- **Selection.** The scan is one of the two that failed in W46.newspaper-whole-27b-tiles. It was chosen by that
  failure, not by any tested route or ABBYY text.
- **Comparison.** The route, prompt, image preparation and output limit are the same as the app experiment's
  16,384-token run of the same scan. The image was encoded by `sips` rather than ImageIO, at the same size and
  quality, and the input came to 4,328 tokens against the app's 4,392.
- **Noise.** n = 1 request at temperature 0. The loop's onset point could move on a rerun, but its presence does
  not depend on noise: 20 consecutive 500-word stretches are 100% repeats.
- **Scope.** This settles why this scan fails. The other scan (`-1628-41`) was not re-read; the owner allowed one
  request. It also cannot say whether a repetition penalty or a stop at the loop's start recovers a usable reading.
  That is W46.newspaper-27b-loop-reread, which is asked of the owner.
