# Mac MLX OCR on pre-reform Russian and Qajar Persian pages

December 14, 2026 PT · `W52.bench-lang-script-expand-20261214-wave2a-mlx`

PaddleOCR-VL 1.6 bf16 finished all 40 Russian pages and 20 of 40 Persian pages. All 20 unfinished replies reached the 8,192-token limit. A check of the cached reply tails flagged repeated text on 19 of those 20 pages.

| Stratum | With text | Capped | Repetition flagged | Strict NES (95% interval) | Strict word F1 (95% interval) |
|---|---:|---:|---:|---:|---:|
| E7 · Pre-reform Russian print | 40/40 | 0 | 0 | 90.79% (87.70%–93.22%) | 71.93% (69.83%–73.81%) |
| N8 · Qajar Persian pages | 20/40 | 20 | 19 | 33.80% (22.50%–45.43%) | 18.74% (11.62%–26.09%) |

Normalized edit similarity (NES) measures how closely the OCR matches the reference character by character. Word F1 measures overlap in counted word tokens. Strict scores average all 40 pages per stratum and assign zero to capped replies. On the 20 Persian pages with finished replies, NES was 67.60% and word F1 was 37.49%.

## Results by source

| Source | With text | Strict NES | Strict word F1 |
|---|---:|---:|---:|
| E7 · *Sovremennaya zhritsa Izidy*, 1893 | 32/32 | 90.16% | 70.98% |
| E7 · *Pravo zhenshchin na more*, 1908 | 8/8 | 93.32% | 75.75% |
| N8 · *Vaqaye'-e Ettefaqiyeh*, 1851 | 3/18 | 3.93% | 0.84% |
| N8 · *Sharaf*, 1883 | 0/3 | 0.00% | 0.00% |
| N8 · *Yek Kalameh*, 1907 | 17/18 | 71.18% | 40.81% |
| N8 · Qajar firman, 1831 | 0/1 | 0.00% | 0.00% |

The 20 Persian caps fell on 15 newspaper leaves, three illustrated periodical leaves, one pamphlet page and the single manuscript leaf. The pamphlet accounted for 17 of the 20 finished Persian replies.

## Runtime and resource accounting

The cached Mac MLX replies record a median of 8.52 seconds per Russian page (5.9 minutes of inference) and 41.84 seconds per Persian page (30.4 minutes). The median for finished Persian pages was 4.81 seconds. The highest recorded MLX memory was 2.61 GB. The scoring and site rebuild used zero model calls, zero Colab calls or compute units, zero Mac-heavy-lock acquisitions and $0 API spend.

## Measurement card

- **Truth and selection.** All 80 pages in the frozen `wave2a-l4` pack were scored. Russian and Persian Wikisource contributors supplied and independently validated the references, and the freeze audits record scan checks and transcription conventions. Page selection preceded this route's replies. Both passes verified all 80 staged image hashes and 80 cached reference hashes against the frozen manifest. The cache collector checked each scan hash before inference, and the scoring passes checked each saved reply's job, page, model and runtime metadata. [Manifest](manifest-ext-v1.jsonl) · [E7 freeze](../../../execution-plans/items/W52.bench-lang-script-expand.md#e7-russian-print-freeze--2026-12-13) · [N8 freeze](../../../execution-plans/items/W52.bench-lang-script-expand.md#n8-qajar-persian-freeze--2026-12-13).
- **Comparison.** The cached run used `PaddlePaddle/PaddleOCR-VL-1.6` bf16 at revision `c5630abae1d940eafe0697512a0325494b02ab42` with `mlx-vlm 0.7.4`, full-page scans, the card prompt `OCR:`, temperature 0, thinking disabled and an 8,192-token limit. It used the same recipe as the Wave 4b Mac run. Two independent offline passes of `ocr_panel_score.score(..., "extension-v1")` produced byte-identical JSON (SHA-256 `7a6255b0ec2a8227a527cd60d1592c6703b0962c26c967d13adc4b30913e45d0`). The repetition flag is a retrospective check for recurring text or lines on capped replies. [Scores and timings](ext-wave2a-paddleocr-vl-mlx-20261214.json) · [Wave 4b Mac run](ext-wave4b-paddleocr-vl-mlx-20261214.md) · [Same-pack L4 results](ext-wave2a-l4-20261214.md).
- **Noise.** Each 95% interval uses 10,000 page bootstrap resamples with seed 52 and describes variation across the 40 pages in its stratum. The two scoring passes reused the same replies, so inference repeatability remains unmeasured.
- **Scope.** E7 covers one pre-reform novel and one pamphlet. N8 covers two lithographed publications, a letterpress pamphlet and one manuscript leaf. The manuscript sample is too small to generalize to Persian handwriting. Both baseline OCR sets are outside this extension pack. Training exposure to the sources is unknown.

Scans, reference text and raw replies remain in private local storage.
