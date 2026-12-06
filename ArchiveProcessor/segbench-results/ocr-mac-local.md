# W41.mac-local-measure — Qwen3-VL 8B at 4-bit on our Mac

The [December 5 rescore](ocr-96-rescore-truth-fixes.md) updates the chart inputs in `ocr-mac-local-groups.csv`. This run report records the earlier measurements.

Reproduce: `ocr_mac_local.py collect` under the Vision OCR lab's `run-guarded.sh`, then `ocr_mac_local.py report`. Model `mlx-community/Qwen3-VL-8B-Instruct-4bit` (mlx-vlm), on an Apple M3 Pro with 18 GB. Same 2400 px JPEG inputs, prompt, max_tokens 8192 and temperature 0 as the [hosted panel](ocr-panel-local.md); the hosted reference is its `qwen3-vl-8b` row (Parasail, bf16). Scoring is the panel's own `score()`. No money. Raw text stays in the private cache.

## Accuracy, paired on the same pages

96 of the panel's 96 accuracy pages (the three agreement-only letters excluded, as there). Failed or cut-off readings score as empty, as in the panel.

| route | completed / n | NES % | chrF2 % | words missed % | words added % | kind correct |
|---|---:|---:|---:|---:|---:|---:|
| hosted bf16 (qwen3-vl-8b) | 94/96 | 91.83 | 93.37 | 3.63 | 2.63 | 75/94 |
| Mac MLX 4-bit (qwen3-vl-8b-mlx4) | 92/96 | 89.67 | 91.15 | 6.69 | 2.93 | 68/92 |

**4-bit penalty (local − hosted NES): -2.16 points** over 96 pages (paired SD 18.59, so the mean's standard error is about 1.90); median page +0.00. Pages where both routes completed: 91, mean -0.18. Local better on 11, within half a point on 64, worse on 21.

1 local reading(s) ended normally but broke the reply format (a KIND outside the four allowed, or no TEXT line), so the panel's parser scores them empty. Taking the text after `TEXT:` instead, as an app could, the penalty is **-1.32 points**: that is the reading penalty, the strict figure above adds the format slips.

Largest drops (NES points; page ids are private-cache keys, not corpus names):

- p071 (typewritten): hosted 99.3 → local 0.0 (local reading failed: length)
- p013 (typewritten): hosted 88.4 → local 0.0 (local reading failed: stop)
- p031 (mixed): hosted 85.8 → local 0.0 (local reading failed: length)
- p019 (typewritten): hosted 97.6 → local 83.8
- p100 (typewritten): hosted 85.9 → local 74.0

| kind | n | hosted NES % | local NES % | difference |
|---|---:|---:|---:|---:|
| handwritten | 16 | 84.98 | 89.24 | +4.27 |
| mixed | 2 | 62.08 | 16.84 | -45.24 |
| printed | 28 | 91.23 | 91.69 | +0.46 |
| typewritten | 50 | 95.56 | 91.59 | -3.96 |

## Speed and memory on the 18 GB M3 Pro

99 of the 99 originals read, one at a time, one model load per collect invocation (2.1 s median recorded load time).

| measure | median | 90th percentile | max |
|---|---:|---:|---:|
| seconds a page (prompt + generation) | 40.8 | 61.5 | 445.3 |
| seconds to first token (image encoding + prefill) | 24.5 | 25.6 | 27.5 |
| generation tokens/s | 23.7 | – | – |
| input tokens (image + prompt) | 4556 | 4556 | 4781 |
| output tokens | 419 | 928 | 8192 |
| MLX peak memory, GB | 6.91 | 6.91 | 7.64 |

Total reading time 88 min for 99 attempts; 4 failed (3 hit max_tokens). The hosted route saw a median 4556 input tokens on the same pages, so both read the image at the same visual resolution.

## What it means for the app route (W41.app-local-models)

- Where both routes finished a page, 4-bit reads as well as bf16 (-0.18 NES points over 91 pages). The strict penalty comes from whole-page failures, not from worse reading.
- 3 of 99 pages ran away to the 8192-token limit (a repetition loop), each costing 7.3 minutes. A local route needs a repetition stop or a much lower token cap scaled to the page, and a retry or fallback on such a page.
- Accept any KIND line and keep the text after `TEXT:`; a strict parser throws away readings like the one above.
- Speed: median 41 s per page. The 99 serial attempts averaged 53.31 s, including failures. At one page per PDF and the same mix and conditions, 102,000 attempts would take about 62.9 days of reading. Model loading and other processing add time. Roughly 25 s of each page is image encoding and prefill, fixed by the 2400 px input; generation runs at about 24 tokens a second.
- Memory: 7.6 GB at MLX's peak, about 8.4 GB of whole-process footprint, on an 18 GB Mac with the owner's usual apps open. It ran without the memory guard tripping, but with memory pressure at "warn"; 18 GB is enough for this model only with little else heavy running.
- The load time (2 s) is with the weights already in the file cache; a cold first load reads 5.5 GB from disk.

Available memory guard whole-process rows (resumed collects may lack a row) (date, exit, seconds, peak RSS MB, peak physical footprint MB, swap growth MB, worst pressure level):

- 2026-10-15T15:11:47 · 0 · 80 · 1252 · 7665 · 661 · 2
- 2026-10-15T16:53:17 · 0 · 5209 · 1000 · 8367 · -517 · 2

## Measurement card

- **Truth.** The owner's 96 pages (99 less the three agreement-only letters), truth drafted by Claude Opus 5.5 and Gemini 3.8 Flash and adjudicated by the owner where they differed (`ocr-truth.md`), corrected on 2026-10-29 (W46.truth-edits). Words the two drafters wrote alike were not adjudicated; since then the owner has checked samples of them blind: 59 places on 20 pages where Qwen3.6-27B differs (answered 2026-10-21, `ocr-truth-bias-score.md`: 4 truth errors, the bias not material) and every place where Qwen3.6-27B or LightOnOCR-3 4B differs on the 16 hand pages, with 19 typed controls (answered 2026-10-31, `ocr-hands-rescore.md`: 12 corrections, 10 places unresolved). Agreed words that no third-family reader disputes stay unchecked, so a drafter-family route can still gain where the truth shares its mistake. The figures here are rescored on that truth as it now stands.
- **Selection.** All 96 accuracy pages (the three agreement-only letters excluded, as on the panel), one reading each; none chosen by a route's reading or by ABBYY text.
- **Comparison.** The 4-bit MLX model on the Mac against the hosted panel's bf16 `qwen3-vl-8b` row: the same 2,400 px JPEG inputs, prompt, 8,192-token cap and temperature 0, one scorer, failed or cut-off readings empty on both sides. Speed and memory are one Apple M3 Pro with 18 GB, one page at a time, with the owner's usual apps open.
- **Noise.** n = 96 pages, paired on the same pages. Greedy local decoding is deterministic on one machine (`ocr-rerun-noise.md`); the hosted side is one reading. The rerun floor on the 96 is `ocr-rerun-noise.md`'s: a gap under 0.49 NES points, or a paired interval across 0, is a tie. Speed and memory are one run of each page, so they are typical figures, not a distribution.
- **Scope.** One model at one quantisation, on this Mac only. Accuracy covers the owner's 96. Timing includes the agreement-only originals because those attempts were timed with the rest. The batch projection assumes one photograph per PDF and the measured mix.

