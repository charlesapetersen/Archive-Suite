# W41.mac-local-hw — LightOnOCR-3-4B, Qwen3.5-9B and the W46.ocr-new-open readers on our Mac

The [December 5 rescore](ocr-96-rescore-truth-fixes.md) updates the chart inputs in `ocr-mac-local-groups.csv`. This run report records the earlier measurements.

The Vision OCR lab's handwriting pick (LightOnOCR-3-4B, 8-bit) and runner-up (Qwen3.5-9B, 4-bit), read on the same Apple M3 Pro with 18 GB over the OCR panel's 99 frozen originals and scored with the panel's own `score()`, so they sit on the same NES scale as every route in [the panel](ocr-panel-local.md). Reproduce: `ocr_mac_local.py collect --model KEY` under the Vision OCR lab's `run-guarded.sh`, one model at a time, then `ocr_mac_local.py report`. Weights from the shared model cache by local path (mlx-vlm). No money. Raw text stays in the private cache.

- **LightOnOCR-3-4B** (`prithivMLmods/LightOnOCR-3-4B-MLX`, 8bit): its card's settings, as the lab ran it: an empty prompt, the 2400 px panel JPEG shrunk to 2048 px on its longest side, 4096 tokens, temperature 0. It answers plain text with no KIND line, so its whole answer is scored and it has no kind figure. No hosted route serves it.
- **Qwen3.5-9B** (`mlx-community/Qwen3.5-9B-4bit`): the panel's prompt, inputs, max_tokens 8192 and temperature 0, thinking off (the hosted route's reasoning: off), so the gap against the hosted bf16 `qwen3.5-9b` row (DeepInfra) is the 4-bit-on-a-Mac penalty.
- **Xiaomi-OCR-0** and **PaddleOCR-VL 1.6** (W46.ocr-new-open): the publisher's bf16 weights at the revisions Sherlock read, downloaded once into the shared model cache (`model_store`), with the Sherlock run's prompt (the card's Markdown prompt; `OCR:`), 8,192 tokens, temperature 0 and thinking off, scored whole. Their Sherlock truth96 runs are `farmshare/truth/xiaomi-ocr-0-49202334` and `paddleocr-vl1.6-49202331`.

## LightOnOCR-3-4B 8-bit (`lightonocr-3-4b-mlx8`)

96 of the panel's 96 accuracy pages (the three agreement-only letters excluded, as there). Failed or cut-off readings score as empty, as in the panel.

| route | completed / n | NES % | chrF2 % | words missed % | words added % | kind correct |
|---|---:|---:|---:|---:|---:|---:|
| Mac MLX (lightonocr-3-4b-mlx8) | 96/96 | 89.17 | 91.37 | 5.78 | 5.04 | – |

| kind | n | Mac MLX NES % |
|---|---:|---:|
| handwritten | 16 | 89.91 |
| mixed | 2 | 58.72 |
| printed | 28 | 87.98 |
| typewritten | 50 | 90.81 |

## Speed and memory: lightonocr-3-4b-mlx8

99 of the 99 originals read, one at a time, one model load per collect invocation (2.2 s median recorded load time).

| measure | median | 90th percentile | max |
|---|---:|---:|---:|
| seconds a page (prompt + generation) | 23.8 | 40.5 | 59.1 |
| seconds to first token (image encoding + prefill) | 9.4 | 9.5 | 10.4 |
| generation tokens/s | 27.0 | – | – |
| input tokens (image + prompt) | 3086 | 3086 | 3278 |
| output tokens | 391 | 834 | 1297 |
| MLX peak memory, GB | 6.44 | 6.44 | 6.45 |

Total reading time 42 min for 99 pages; 0 failed (0 hit max_tokens).

Available memory guard whole-process rows (resumed collects may lack a row) (date, exit, seconds, peak RSS MB, peak physical footprint MB, swap growth MB, worst pressure level):

- 2026-10-15T18:58:20 · 0 · 2491 · 1763 · 7889 · -24 · 1

## Qwen3.5-9B 4-bit (`qwen3.5-9b-mlx4`)

96 of the panel's 96 accuracy pages (the three agreement-only letters excluded, as there). Failed or cut-off readings score as empty, as in the panel.

| route | completed / n | NES % | chrF2 % | words missed % | words added % | kind correct |
|---|---:|---:|---:|---:|---:|---:|
| hosted bf16 (qwen3.5-9b) | 92/96 | 89.44 | 91.37 | 9.40 | 3.26 | 83/92 |
| Mac MLX (qwen3.5-9b-mlx4) | 95/96 | 91.93 | 93.65 | 2.78 | 3.03 | 85/95 |

**Mac 4-bit − hosted bf16 NES: +2.48 points** over 96 pages (standard error about 2.50; a negative figure is a 4-bit-on-a-Mac penalty); pages where both completed: 91, mean -0.66. Failed: hosted 4, Mac 1.

1 local reading(s) ended normally but broke the reply format, so the panel's parser scores them empty; taking the text after `TEXT:` instead, the difference is +3.14 points.

| kind | n | hosted bf16 NES % | Mac MLX NES % |
|---|---:|---:|---:|
| handwritten | 16 | 91.00 | 88.06 |
| mixed | 2 | 69.42 | 76.22 |
| printed | 28 | 89.65 | 92.78 |
| typewritten | 50 | 89.63 | 93.32 |

## Speed and memory: qwen3.5-9b-mlx4

99 of the 99 originals read, one at a time, one model load per collect invocation (2.4 s median recorded load time).

| measure | median | 90th percentile | max |
|---|---:|---:|---:|
| seconds a page (prompt + generation) | 37.6 | 52.8 | 86.4 |
| seconds to first token (image encoding + prefill) | 23.6 | 23.8 | 25.8 |
| generation tokens/s | 26.1 | – | – |
| input tokens (image + prompt) | 4573 | 4573 | 4798 |
| output tokens | 425 | 828 | 1644 |
| MLX peak memory, GB | 7.48 | 7.48 | 7.48 |

Total reading time 64 min for 99 pages; 1 failed (0 hit max_tokens).

Available memory guard whole-process rows (resumed collects may lack a row) (date, exit, seconds, peak RSS MB, peak physical footprint MB, swap growth MB, worst pressure level):

- 2026-10-15T20:03:12 · 0 · 3867 · 3304 · 9096 · -24 · 2

## Xiaomi-OCR-0 bf16 (`xiaomi-ocr-0-bf16`)

96 of the panel's 96 accuracy pages (the three agreement-only letters excluded, as there). Failed or cut-off readings score as empty, as in the panel.

| route | completed / n | NES % | chrF2 % | words missed % | words added % | kind correct |
|---|---:|---:|---:|---:|---:|---:|
| Mac MLX (xiaomi-ocr-0-bf16) | 96/96 | 88.70 | 90.10 | 6.76 | 3.12 | – |

| kind | n | Mac MLX NES % |
|---|---:|---:|
| handwritten | 16 | 86.04 |
| mixed | 2 | 64.83 |
| printed | 28 | 85.97 |
| typewritten | 50 | 92.03 |

## Speed and memory: xiaomi-ocr-0-bf16

99 of the 99 originals read, one at a time, one model load per collect invocation (1.2 s median recorded load time).

| measure | median | 90th percentile | max |
|---|---:|---:|---:|
| seconds a page (prompt + generation) | 8.8 | 13.8 | 21.4 |
| seconds to first token (image encoding + prefill) | 4.0 | 4.1 | 5.4 |
| generation tokens/s | 74.3 | – | – |
| input tokens (image + prompt) | 4272 | 4272 | 4497 |
| output tokens | 366 | 769 | 1283 |
| MLX peak memory, GB | 2.92 | 2.92 | 2.93 |

Total reading time 15 min for 99 pages; 0 failed (0 hit max_tokens).

Available memory guard whole-process rows (resumed collects may lack a row) (date, exit, seconds, peak RSS MB, peak physical footprint MB, swap growth MB, worst pressure level):

- 2026-10-31T04:19:54 · 0 · 917 · 3073 · 4456 · -8 · 1

## PaddleOCR-VL 1.6 bf16 (`paddleocr-vl1.6-bf16`)

96 of the panel's 96 accuracy pages (the three agreement-only letters excluded, as there). Failed or cut-off readings score as empty, as in the panel.

| route | completed / n | NES % | chrF2 % | words missed % | words added % | kind correct |
|---|---:|---:|---:|---:|---:|---:|
| Mac MLX (paddleocr-vl1.6-bf16) | 94/96 | 88.81 | 88.56 | 7.33 | 5.20 | – |

| kind | n | Mac MLX NES % |
|---|---:|---:|
| handwritten | 16 | 80.37 |
| mixed | 2 | 75.49 |
| printed | 28 | 85.89 |
| typewritten | 50 | 93.69 |

## Speed and memory: paddleocr-vl1.6-bf16

99 of the 99 originals read, one at a time, one model load per collect invocation (0.8 s median recorded load time).

| measure | median | 90th percentile | max |
|---|---:|---:|---:|
| seconds a page (prompt + generation) | 4.8 | 8.4 | 72.8 |
| seconds to first token (image encoding + prefill) | 1.8 | 1.9 | 2.2 |
| generation tokens/s | 141.0 | – | – |
| input tokens (image + prompt) | 1243 | 1284 | 1289 |
| output tokens | 409 | 906 | 8192 |
| MLX peak memory, GB | 2.58 | 2.61 | 2.74 |

Total reading time 12 min for 99 pages; 3 failed (3 hit max_tokens).

Available memory guard whole-process rows (resumed collects may lack a row) (date, exit, seconds, peak RSS MB, peak physical footprint MB, swap growth MB, worst pressure level):

- 2026-10-31T04:31:50 · 0 · 716 · 2133 · 3460 · -8 · 1

## granite-docling-258M bf16 (`granite-docling-258m-mlx`)

96 of the panel's 96 accuracy pages (the three agreement-only letters excluded, as there). Failed or cut-off readings score as empty, as in the panel.

| route | completed / n | NES % | chrF2 % | words missed % | words added % | kind correct |
|---|---:|---:|---:|---:|---:|---:|
| Mac MLX (granite-docling-258m-mlx) | 77/96 | 62.07 | 63.70 | 26.11 | 16.87 | – |

| kind | n | Mac MLX NES % |
|---|---:|---:|
| handwritten | 16 | 17.26 |
| mixed | 2 | 0.00 |
| printed | 28 | 67.15 |
| typewritten | 50 | 76.05 |

## Speed and memory: granite-docling-258m-mlx

99 of the 99 originals read, one at a time, one model load per collect invocation (0.4 s median recorded load time).

| measure | median | 90th percentile | max |
|---|---:|---:|---:|
| seconds a page (prompt + generation) | 3.9 | 39.9 | 40.4 |
| seconds to first token (image encoding + prefill) | 0.8 | 1.0 | 1.3 |
| generation tokens/s | 247.7 | – | – |
| input tokens (image + prompt) | 878 | 1142 | 1142 |
| output tokens | 755 | 8192 | 8192 |
| MLX peak memory, GB | 1.44 | 1.50 | 1.50 |

Total reading time 22 min for 99 pages; 21 failed (20 hit max_tokens).

Available memory guard whole-process rows (resumed collects may lack a row) (date, exit, seconds, peak RSS MB, peak physical footprint MB, swap growth MB, worst pressure level):

- 2026-10-31T12:08:00 · 0 · 11 · 1239 · 1313 · 0 · 1

## HunyuanOCR-1.5 bf16 (`hunyuanocr-1.5-bf16`)

96 of the panel's 96 accuracy pages (the three agreement-only letters excluded, as there). Failed or cut-off readings score as empty, as in the panel.

| route | completed / n | NES % | chrF2 % | words missed % | words added % | kind correct |
|---|---:|---:|---:|---:|---:|---:|
| Mac MLX (hunyuanocr-1.5-bf16) | 96/96 | 85.34 | 87.62 | 10.00 | 4.01 | – |

| kind | n | Mac MLX NES % |
|---|---:|---:|
| handwritten | 16 | 79.84 |
| mixed | 2 | 65.80 |
| printed | 28 | 80.53 |
| typewritten | 50 | 90.57 |

## Speed and memory: hunyuanocr-1.5-bf16

99 of the 99 originals read, one at a time, one model load per collect invocation (3.6 s median recorded load time).

| measure | median | 90th percentile | max |
|---|---:|---:|---:|
| seconds a page (prompt + generation) | 38.4 | 71.6 | 623.0 |
| seconds to first token (image encoding + prefill) | 16.3 | 17.4 | 18.8 |
| generation tokens/s | 16.9 | – | – |
| input tokens (image + prompt) | 4136 | 4192 | 4192 |
| output tokens | 373 | 805 | 8192 |
| MLX peak memory, GB | 4.40 | 4.55 | 5.81 |

Total reading time 95 min for 99 pages; 3 failed (3 hit max_tokens).

## FastVLM 0.5B bf16 (`fastvlm-0.5b-bf16`)

96 of the panel's 96 accuracy pages (the three agreement-only letters excluded, as there). Failed or cut-off readings score as empty, as in the panel.

| route | completed / n | NES % | chrF2 % | words missed % | words added % | kind correct |
|---|---:|---:|---:|---:|---:|---:|
| Mac MLX (fastvlm-0.5b-bf16) | 51/96 | 28.06 | 29.02 | 81.00 | 4.30 | – |

| kind | n | Mac MLX NES % |
|---|---:|---:|
| handwritten | 16 | 23.14 |
| mixed | 2 | 32.28 |
| printed | 28 | 17.38 |
| typewritten | 50 | 35.45 |

## Speed and memory: fastvlm-0.5b-bf16

99 of the 99 originals read, one at a time, one model load per collect invocation (0.8 s median recorded load time).

| measure | median | 90th percentile | max |
|---|---:|---:|---:|
| seconds a page (prompt + generation) | 4.5 | 38.6 | 39.0 |
| seconds to first token (image encoding + prefill) | 0.3 | 0.4 | 1.5 |
| generation tokens/s | 113.3 | – | – |
| input tokens (image + prompt) | 39 | 39 | 39 |
| output tokens | 482 | 4096 | 4096 |
| MLX peak memory, GB | 2.00 | 2.05 | 2.05 |

Total reading time 33 min for 99 pages; 48 failed (48 hit max_tokens).

## Gemma 3 12B 4-bit (`gemma3-12b-mlx4`)

96 of the panel's 96 accuracy pages (the three agreement-only letters excluded, as there). Failed or cut-off readings score as empty, as in the panel.

| route | completed / n | NES % | chrF2 % | words missed % | words added % | kind correct |
|---|---:|---:|---:|---:|---:|---:|
| Mac MLX (gemma3-12b-mlx4) | 73/96 | 52.50 | 57.62 | 54.86 | 8.16 | 52/73 |

| kind | n | Mac MLX NES % |
|---|---:|---:|
| handwritten | 16 | 59.47 |
| mixed | 2 | 57.93 |
| printed | 28 | 37.89 |
| typewritten | 50 | 58.23 |

## Speed and memory: gemma3-12b-mlx4

99 of the 99 originals read, one at a time, one model load per collect invocation (3.6 s median recorded load time).

| measure | median | 90th percentile | max |
|---|---:|---:|---:|
| seconds a page (prompt + generation) | 24.0 | 96.8 | 203.4 |
| seconds to first token (image encoding + prefill) | 3.9 | 4.0 | 6.5 |
| generation tokens/s | 17.9 | – | – |
| input tokens (image + prompt) | 626 | 626 | 626 |
| output tokens | 359 | 1632 | 3462 |
| MLX peak memory, GB | 7.86 | 7.86 | 7.86 |

Total reading time 70 min for 99 pages; 25 failed (0 hit max_tokens).

Available memory guard whole-process rows (resumed collects may lack a row) (date, exit, seconds, peak RSS MB, peak physical footprint MB, swap growth MB, worst pressure level):

- 2026-11-24T19:35:11 · 0 · 584 · 2009 · 9036 · 870 · 2
- 2026-11-24T20:18:42 · 137 · 15 · 629 · 7937 · 2272 · 2
- 2026-11-25T02:40:23 · 0 · 4178 · 1344 · 9242 · 211 · 2

## Measurement card

- **Truth.** The owner's 96 pages (99 less the three agreement-only letters), truth drafted by Claude Opus 5.5 and Gemini 3.8 Flash and adjudicated by the owner where they differed (`ocr-truth.md`), corrected on 2026-10-29 (W46.truth-edits). Words the two drafters wrote alike were not adjudicated; since then the owner has checked samples of them blind: 59 places on 20 pages where Qwen3.6-27B differs (answered 2026-10-21, `ocr-truth-bias-score.md`: 4 truth errors, the bias not material) and every place where Qwen3.6-27B or LightOnOCR-3 4B differs on the 16 hand pages, with 19 typed controls (answered 2026-10-31, `ocr-hands-rescore.md`: 12 corrections, 10 places unresolved). Agreed words that no third-family reader disputes stay unchecked, so a drafter-family route can still gain where the truth shares its mistake.
- **Selection.** All 96 accuracy pages (the three agreement-only letters excluded), one reading each; none chosen by a route's reading.
- **Comparison.** Each Mac route at its own quantisation and prompt: LightOnOCR-3-4B 8-bit (96 pages, its own prompt); Qwen3.5-9B 4-bit (96 pages, the panel prompt); Xiaomi-OCR-0 bf16 (96 pages, its own prompt); PaddleOCR-VL 1.6 bf16 (96 pages, its own prompt); granite-docling-258M bf16 (96 pages, its own prompt); HunyuanOCR-1.5 bf16 (96 pages, its own prompt); FastVLM 0.5B bf16 (96 pages, its own prompt); Gemma 3 12B 4-bit (96 pages, the panel prompt). The hosted bf16 row is qwen3.5-9b for Qwen3.5-9B 4-bit only. Speed and memory are one Apple M3 Pro with 18 GB, one page at a time.
- **Noise.** Local greedy routes are deterministic on one machine (`ocr-rerun-noise.md`), so the paired interval alone tests a gap between them; the bf16 readers land Xiaomi-OCR-0 bf16 0.01 points from its Sherlock run and PaddleOCR-VL 1.6 bf16 0.08 points from its Sherlock run (`ocr-scorers.md`).
- **Scope.** These Mac runs cover the 96 only; none read the public 895 on the Mac. Separate public counterparts: LightOnOCR-3-4B bf16 on FarmShare (`ocr-scorers.md`), also rerun on Sherlock; Qwen3.5-9B bf16 on Sherlock vLLM (`ocr-logprob.md`, 440 + 455 pages); Xiaomi-OCR-0 and PaddleOCR-VL 1.6 bf16 on Sherlock (`bench-corpus/new-open-sherlock-20261024.md`, 895 each). These are separate runtime/precision routes, not public-set scores of the Mac builds. Granite has no 895 score: its cluster pilot was refused after two of three diagnostic pages looped (`bench-corpus/new-open-boxes-20261031.md`); the cluster weights/runtime and context limit differ from the Mac build, so this is not a runtime penalty estimate.
