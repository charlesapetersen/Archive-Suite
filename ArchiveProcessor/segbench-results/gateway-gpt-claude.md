# Claude OCR through the Stanford AI API Gateway

| Set | Reader | Answered / attempted | Strict NES | Answered NES |
|---|---|---:|---:|---:|
| Public sample | Claude Sonnet 5.5 | 44 / 45 | 68.13% | 69.67% |
| Public sample | Gemini 3.7 Flash | 44 / 45 | 75.32% | 77.03% |
| Public sample | GPT-6.2 Sol (low) | 45 / 45 | 79.78% | 79.78% |

## Paired strict NES differences

| Set | Claude minus | Difference (points) | 95% interval |
|---|---|---:|---:|
| Public sample | Gemini 3.7 Flash | -7.20 | -15.99 to +1.38 |
| Public sample | GPT-6.2 Sol (low) | -11.65 | -20.38 to -3.97 |

Stanford billed $0.38398 across 45 paid requests. The item ledger accounts for $0.76795 at the higher of the list-rate estimate and the reported charge for each call. The first probe is included.
Median Sonnet request time on the public sample was 5.9 seconds.

The owner sample is pending.

## Measurement card

- **Truth.** The public benchmark transcriptions are independent of these runs. The owner references were drafted by Claude Opus 5.5 and checked by the owner where the review sheet asked.
- **Selection.** Public pages are the first three by frozen job-ID hash in each of 15 strata. The owner selection uses the same rule within writing kinds and excludes agreement-only pages.
- **Comparison.** Readers share the frozen JPEGs and OCR prompt. Claude and Gemini request low reasoning and an 8,192-token ceiling through Stanford. GPT uses low effort through Codex CLI, which adds a transcription instruction. Strict NES scores failed reads as zero.
- **Noise.** Paired 95% bootstrap intervals resample the matched pages. One Claude request per page. The 0.24-point Gemini full owner rerun spread is context for the owner panel.
- **Scope.** Results describe the sampled pages. The public strata have three pages each and support a pilot-size comparison.
