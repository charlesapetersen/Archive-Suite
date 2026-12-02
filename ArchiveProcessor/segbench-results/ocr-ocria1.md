# OCRia-1 on this Mac (W46.eval-new-models)

LlamaIndex's OCRia-1 (a Qwen3.5-4B document-parsing fine-tune; open weights 2026-11-24) read through the publisher's Q8_0 GGUF and f16 vision projector (`llamaindex/OCRia-1-GGUF` at `95798d024f71`) in Homebrew llama.cpp 1.1.0 (build 12774, commit 171527522), the card's prompt as the system message, temperature 0, thinking off, an 8,192-token cap. No money. Script: `scripts/segbench/ocr_ocria1.py`; per-page aggregates: `ocr-ocria1.json`.

## The sweep's six public pilot pages

NES strict, 100 = identical after the bench's normalisation; a reading cut off at the cap is 0.

| Page | OCRia-1 | finish | Qwen3.6 27B | LightOnOCR-3 4B | Infinity-Parser2-Pro | CHURRO-3B | Gemini 3.7 Flash (gateway) |
|---|---:|---|---:|---:|---:|---:|---:|
| L1 | 88.32 | stop | 86.63 | 88.83 | 91.26 | 89.87 | 91.24 |
| L4 | 68.58 | stop | 71.37 | 67.76 | 71.44 | 67.28 | 69.12 |
| L8 | 81.32 | stop | 83.40 | 80.16 | 82.77 | 89.35 | 85.66 |
| L3 | 98.50 | stop | 98.63 | 82.87 | 98.35 | 93.44 | 98.70 |
| L9 | 98.34 | stop | 99.36 | 99.34 | 99.53 | 0.00 | 98.37 |
| N6 | 72.15 | stop | 74.97 | 79.32 | 92.16 | 97.78 | 83.06 |
| **Mean** | **84.53** | | 85.73 | 83.04 | 89.25 | 72.95 | 87.69 |

## The owner's 96

96 pages read, 96 answered within the cap. Mean NES strict 87.35. Median 39 s a page; generation 24 tokens/s (median).

| Compared with | n | OCRia-1 | Other | Difference (95% interval) |
|---|---:|---:|---:|---|
| Apple Vision (Mac) | 96 | 87.35 | 83.07 | +4.28 [+0.09, +8.56] |
| LightOnOCR-3 4B 8-bit (Mac) | 96 | 87.35 | 89.17 | -1.82 [-3.89, +0.30] |
| Qwen3.5-9B 4-bit (Mac) | 96 | 87.35 | 91.93 | -4.58 [-8.37, -0.62] |
| Qwen3.5-4B, its base (FarmShare) | 96 | 87.35 | 91.01 | -3.65 [-7.19, -0.28] |
| Infinity-Parser2-Pro (Sherlock) | 96 | 87.35 | 93.13 | -5.78 [-8.99, -2.73] |
| Gemini 3.7 Flash (gateway, cloud) | 96 | 87.35 | 96.73 | -9.38 [-13.14, -5.91] |

**Verdict: not promoted.** It does not beat the Mac reader the app already offers at this size (LightOnOCR-3 4B) and it is below its own base, Qwen3.5-4B, on the same pages, so the 895-page public run that a promoted route gets is not made.

## Speed and memory: ocria-1-q8-gguf

99 of the 99 originals read, one at a time, one server load per collect invocation (4.1 s median recorded load time). Memory: the largest 5-second `footprint` sample of llama-server during each page, plus the 5.83 GB of weights it maps from disk; 67 pages had a sample (those read after llama-server's RAM prompt cache was turned off; with it on, the first 32 pages climbed to 9.8 GB of footprint and the heavy lock stopped the job). 3 pages took over five times the median (490 s, 710 s, 1094 s), their prompt or generation rate a small fraction of every other page's, most likely because another heavy job was sharing the GPU (the Mac had 17% of its memory free during one of them); the max reflects that, not the model.

| measure | median | 90th percentile | max |
|---|---:|---:|---:|
| seconds a page (prompt + generation) | 39.4 | 63.9 | 1093.7 |
| generation tokens/s | 23.9 | – | – |
| peak memory, GB (footprint + mapped weights) | 8.33 | 8.35 | 8.44 |

Per-kind aggregates: [`ocr-ocria1-groups.csv`](ocr-ocria1-groups.csv).

## Measurement card

- **Truth.** The owner's 96 pages (99 less the three agreement-only letters), truth drafted by Claude Opus 5.5 and Gemini 3.8 Flash and adjudicated by the owner where they differed (`ocr-truth.md`), corrected on 2026-10-29 (W46.truth-edits). Words the two drafters wrote alike were not adjudicated; since then the owner has checked samples of them blind: 59 places on 20 pages where Qwen3.6-27B differs (answered 2026-10-21, `ocr-truth-bias-score.md`: 4 truth errors, the bias not material) and every place where Qwen3.6-27B or LightOnOCR-3 4B differs on the 16 hand pages, with 19 typed controls (answered 2026-10-31, `ocr-hands-rescore.md`: 12 corrections, 10 places unresolved). Agreed words that no third-family reader disputes stay unchecked, so a drafter-family route can still gain where the truth shares its mistake. The six public pages are scored against their own public ground truth, as in the sweep.
- **Selection.** All 96 accuracy pages (the three agreement-only letters excluded, as on the panel), one reading each, and the sweep's six precommitted public pilot pages (`model-sweep-20261128.md`); none chosen by a route's reading or by ABBYY text.
- **Comparison.** The same frozen 2,400 px JPEG q90 inputs, 8,192-token cap and temperature 0 as the compared routes, one scorer (`ocr_rescore.py`), failed or cut-off readings empty on both sides. The prompt is the card's own (it warns other prompts change the output format), not the panel prompt, so the gap mixes model and prompt. Speed and memory are one Apple M3 Pro with 18 GB, one page at a time, other sessions' work possible beside it.
- **Noise.** n = 96 pages, paired on the same pages. The rerun floor on the 96 is `ocr-rerun-noise.md`'s: a gap under 0.49 NES points, or a paired interval across 0, is a tie. The six are a screen: n = 6 settles nothing alone.
- **Scope.** One quantisation (the publisher's Q8_0) in one runtime (llama.cpp) on this Mac. Not run on the 895 public pages: a Mac-local screen; the 895 would be a cluster run if the 96 promote it. Markup (HTML tables, page-furniture tags) is scored as written. The sweep inventory asks for a check of OCRia-1's training data against the Library of Congress and Internet Archive pages before full public scoring; it was not made, so the six public figures may be flattered. The owner's 96 are private and cannot have been trained on.

