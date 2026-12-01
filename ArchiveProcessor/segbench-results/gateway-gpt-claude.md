# Claude OCR through the Stanford AI API Gateway

| Set | Reader | Answered / attempted | Strict NES | Answered NES |
|---|---|---:|---:|---:|
| Owner sample | Claude Sonnet 5.5 | 20 / 20 | 92.34% | 92.34% |
| Owner sample | Gemini 3.7 Flash | 20 / 20 | 99.51% | 99.51% |
| Owner sample | GPT-6.2 Sol (low) | 20 / 20 | 96.96% | 96.96% |
| Public sample | Claude Sonnet 5.5 | 44 / 45 | 68.13% | 69.67% |
| Public sample | Gemini 3.7 Flash | 44 / 45 | 75.32% | 77.03% |
| Public sample | GPT-6.2 Sol (low) | 45 / 45 | 79.78% | 79.78% |

## Paired strict NES differences

| Set | Claude minus | Difference (points) | 95% interval |
|---|---|---:|---:|
| Owner sample | Gemini 3.7 Flash | -7.17 | -15.86 to -1.47 |
| Owner sample | GPT-6.2 Sol (low) | -4.62 | -14.50 to +3.84 |
| Public sample | Gemini 3.7 Flash | -7.20 | -15.99 to +1.38 |
| Public sample | GPT-6.2 Sol (low) | -11.65 | -20.38 to -3.97 |

Stanford billed $0.55965 across 65 paid requests. The item ledger accounts for $1.11929 at the higher of the list-rate estimate and the reported charge for each call. The first probe is included.
Median Sonnet request time on the owner sample was 5.7 seconds.
Median Sonnet request time on the public sample was 5.9 seconds.

## Measurement card

- **Truth.** Public transcriptions are independent of these runs. Claude Opus 5.5 and Gemini 3.8 Flash drafted the owner reference. The owner adjudicated their disagreements. Sonnet and the Gemini comparator each share a drafter family. The owner later checked 59 selected places on 20 pages and disagreements with third-family readers on 16 handwritten pages, with 19 typed controls. These checks cover selected spans across the parent panel. Agreed words can still carry a shared error into the pilot scores. [Reference construction and audits](ocr-truth.md)
- **Selection.** Public pages are the first three by frozen job-ID hash in each of 15 strata. The owner pilot selected 10 typed, six printed, three handwritten and one mixed photograph by hash within kind. Its parent draw replaced 19 pages where Apple Vision read fewer than 20 words. The 96-page frame excludes three extra agreement-only letters and still includes words the drafters agreed on within the selected pages.
- **Comparison.** Readers share the frozen JPEGs and OCR prompt. Claude and Gemini request low reasoning and an 8,192-token ceiling through Stanford. GPT uses low effort through Codex CLI, which adds a transcription instruction. Strict NES scores failed reads as zero. All 45 public pages and their saved GPT and Gemini replies are reused from the [150-page GPT subscription study](gpt-subscription-ocr.md), which took the first ten per stratum under the same hash rule. The pilot adds Sonnet readings on those pages.
- **Noise.** Paired 95% bootstrap intervals resample the matched pages against the fixed references. They quantify variation within each sampled panel. Drafter-family effects, Vision screening and dependence on the larger public study are outside those intervals. One Claude request per page. The 0.24-point Gemini full owner rerun spread is context for the owner panel.
- **Scope.** Results describe the 20 Vision-screened photographs and 45 public pages. The public GPT–Gemini comparison is a subset of the larger study.
