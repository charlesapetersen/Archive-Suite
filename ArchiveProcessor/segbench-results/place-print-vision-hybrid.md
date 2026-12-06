# Vision gap placement on 40 typed pages

W52.place-print-vision-hybrid · 2026-12-06 · Mac-local replay, $0

**Verdict.** The hybrid missed the shipping criterion. Nearest-gap retention reached the prior PP-OCRv6 Find range and reduced strict line-drag pass by 1.57–1.82 points across the two readings and both line references. Block interpolation preserved every passing drag and gained only 0.09 points of Find recall. Bracketed placement recovered about two points of Find recall and lost strict passes. The production change did not qualify.

| Reading | Reference lines | Pages | Gap rule | Strict line drag | Change (95% interval) | Page 1 Find | Change (95% interval) | Find at word change (95% interval) |
|---|---|---:|---|---:|---:|---:|---:|---:|
| Reference transcription | folded | 40 | interpolated | 58.19% → 58.19% | +0.00 (+0.00, +0.00) | 93.08% → 93.17% | +0.09 (+0.00, +0.27) | +0.02 (+0.00, +0.07) |
| Reference transcription | folded | 40 | bracketed | 58.19% → 57.54% | -0.65 (-1.37, -0.08) | 93.08% → 95.41% | +2.33 (+0.70, +4.40) | +0.02 (+0.00, +0.06) |
| Reference transcription | folded | 40 | nearest | 58.19% → 56.37% | -1.82 (-3.56, -0.49) | 93.08% → 99.77% | +6.69 (+2.73, +11.45) | +0.06 (+0.01, +0.12) |
| Reference transcription | unfolded | 40 | interpolated | 56.62% → 56.62% | +0.00 (+0.00, +0.00) | 93.08% → 93.17% | +0.09 (+0.00, +0.27) | +0.02 (+0.00, +0.07) |
| Reference transcription | unfolded | 40 | bracketed | 56.62% → 56.07% | -0.54 (-1.12, -0.08) | 93.08% → 95.41% | +2.33 (+0.70, +4.40) | +0.02 (+0.00, +0.06) |
| Reference transcription | unfolded | 40 | nearest | 56.62% → 55.03% | -1.59 (-3.24, -0.39) | 93.08% → 99.77% | +6.69 (+2.73, +11.45) | +0.06 (+0.01, +0.12) |
| Qwen3.6 27B | folded | 39 | interpolated | 57.88% → 57.88% | +0.00 (+0.00, +0.00) | 93.34% → 93.44% | +0.09 (+0.00, +0.27) | +0.02 (+0.00, +0.07) |
| Qwen3.6 27B | folded | 39 | bracketed | 57.88% → 57.54% | -0.34 (-0.79, +0.00) | 93.34% → 95.51% | +2.17 (+0.48, +4.10) | +0.01 (+0.00, +0.02) |
| Qwen3.6 27B | folded | 39 | nearest | 57.88% → 56.18% | -1.70 (-3.47, -0.46) | 93.34% → 98.69% | +5.35 (+1.80, +9.63) | +0.06 (+0.00, +0.12) |
| Qwen3.6 27B | unfolded | 39 | interpolated | 56.64% → 56.64% | +0.00 (+0.00, +0.00) | 93.34% → 93.44% | +0.09 (+0.00, +0.27) | +0.02 (+0.00, +0.07) |
| Qwen3.6 27B | unfolded | 39 | bracketed | 56.64% → 56.30% | -0.34 (-0.79, +0.00) | 93.34% → 95.51% | +2.17 (+0.48, +4.10) | +0.01 (+0.00, +0.02) |
| Qwen3.6 27B | unfolded | 39 | nearest | 56.64% → 55.07% | -1.57 (-3.30, -0.42) | 93.34% → 98.69% | +5.35 (+1.80, +9.63) | +0.06 (+0.00, +0.12) |

The closest-gap trial improved Find at the word by only 0.06 points. On p008 with Qwen, Find went from 107 to 303 of 311 terms while hits at the word went from 68 to 70. On the folded reference, the trial lost 15 previously passing drags and added one for the reference reading, and lost 17 and added one for Qwen. The existing aligner's Find and drag means reproduced W46 to 0.01 points.

Differences are percentage points. Both reference-line versions score the same Find queries. See the [paired counts and 40-page Qwen fallback result](place-print-vision-hybrid.json).

## Measurement card

- **Truth.** Frozen W46 placement truth and the same reference text as the previous run. Folded line groups apply the owner's rulings. Unfolded groups keep the original line boundaries. Some boxes were drafted from Vision, which can favor Vision geometry. Qwen did not draft the reference text.
- **Selection.** All 40 print and typescript pages from the frozen W46 panel. The saved original-size Qwen run produced 39 usable replies. Page p024 uses Vision alone in every arm of the 40-page fallback replay.
- **Comparison.** The same cached Apple Vision `.accurate` boxes and text, the same reading per page, and the current VisionOCRKit `alignedReading` and Helvetica `SearchableWriter` from baseline `558204e57`. The pure-Swift trials add runs while retaining the baseline runs in their original order. Interpolated fits a contiguous passage between two reliably matched lines. Bracketed puts words absent from the baseline into clear vertical bands between their neighboring anchors or a page edge. Nearest can use a clear band outside those bounds. The latter two require shared vocabulary before adding any runs.
- **Noise.** The comparison averages page rates and resamples paired pages 2,000 times with seed 46. The intervals measure variation across this panel. The frozen replay neither reran OCR nor sampled model replies, so there is no independent inference rerun floor.
- **Scope.** The PDFKit scorer drags across printed line endpoints and checks the selected words in order. Find asks for scoreable terms of four or more letters anywhere on page 1. Find at word also requires the highlight to overlap the reference box. This run used the current writer. The glyphless writer in `W52.proc-glyphless-font-build` has separate width and spacing behavior.

Reproduce under the shared lock with [place_print_vision_hybrid.py](../scripts/segbench/place_print_vision_hybrid.py). Prior comparison with PP-OCRv6. [W46.place-print-pp-lines](place-print-pp-lines.md).
