# Offline note-link replay on the two reserved books

**W52.proc-note-link-vlm-x-diag · 2026-12-06**

With both matcher fixes, Apple Vision linked **57 of 98** references to the exact note, up from **1 of 98**, with **0 wrong links out of 57** on the scored pages. LoRA-400 matched that coverage and wrong-link rate when it used only glyph positions corroborated by saved Vision evidence. Its boxes as saved produced **86 wrong clicks out of 86** with the fixed matcher. The deterministic fixes deliver the Vision gain for **$0**.

## Where the horizontal error starts

| Layout | LoRA label present on the correct page | Horizontal correlation | Mean horizontal error | Vertical correlation | Mean vertical error | Within 5 points vertically |
|---|---:|---:|---:|---:|---:|---:|
| Same-page symbol footnotes | 10/10 | 0.329 | 83.0 pt | 0.997 | 16.4 pt | 2/10 |
| Backmatter endnotes | 88/88 | 0.104 | 114.5 pt | 0.995 | 17.3 pt | 14/88 |

The vertical correlation measures how well the centers track height over a full page. An error of one or more text lines can leave the correlation near 1.0. Horizontal centers were already weakly correlated with the printed glyphs in the checkpoint before conversion to PDF points. The model output could identify the label and approximately how far down the page it occurred, while the click needed a much more precise position in both axes.

The saved inference runner rendered the PDF crop box at 300 DPI and used one full-width crop on every page. Its prompt and parser agree on top, left, bottom, right in 0–1000 units. The replay scales each axis by the corresponding crop dimension, applies the crop origin within the media box, fits the rendered scan inside the PDF page, and flips the vertical axis for PDF coordinates. Across **all 928** saved model boxes, both horizontal edges reproduced the centered scan-width projection to floating-point precision. The horizontal offset and scale were constant within each book. Changing width or height as a scale, ignoring the side padding, shifting the origin or interpreting values as pixels all leave that correlation unchanged. Mirroring x reverses its sign. Swapping in either direction of the y axis gave horizontal |r| no higher than 0.119. Even fitting scale and offset to the scored references left **89.1 and 94.0 pt** horizontal root mean square error. The saved evidence localizes the drift to the model output or its parsing before the PDF transform. The checkpoint preserves parsed boxes, so it cannot distinguish a training issue from an inference or parser issue before those boxes were saved.

## Snapping to saved Vision evidence

The evidence contains positioned line strings, body-marker glyph boxes and leading raised-label boxes. It has no general word or character boxes. The selectable companion pages reflow the OCR text and provide no scan-aligned word positions.

- **Use a corroborating glyph.** Look on the same scan for a single Vision body glyph with the same label within 50 output points vertically. Use its entire box, ignoring the LoRA x estimate. Drop unmatched or ambiguous predictions and reject attempts to reuse a glyph. This recovered **1/10** footnote and **57/88** endnote positions within the original 7-point horizontal and 5-point vertical tolerances. Only **0/10** and **5/88** would have corroborated inside a 5-point search window. Copying only x and retaining LoRA y localized **0/10** and **11/88**, and produced **11/98** exact links with **46/57** wrong clicks after both matcher fixes. Vision already uses its own glyph boxes. Reapplying the glyph snap to the Vision arm changed zero boxes.
- **Estimate x from a line string.** Search for a unique occurrence of the label near the predicted row, within 25 points of the line top. Use the character position within the string to estimate x and the line top to estimate y. As a fallback after glyph matching, this placed **7/10** footnote and **64/88** endnote centers within the horizontal tolerance. Only **3/10** and **58/88** also met the vertical tolerance. Line rectangles and character counts provide an approximation, especially when a digit occupies a different width from the surrounding letters.

The two search windows are exploratory settings evaluated on these same books. The reference boxes were used for scoring after the replay. They supplied no snapping candidates.

## Backmatter matcher replay

1. **Printed page ranges.** Use the ordered scan position when comparing printed folios with page positions, including the left and right logical slots in a two-up scan. Keep physical PDF indices for the link destinations. With scan and OCR-companion pages interleaved, folio agreement rose from **2/206** to **201/206**, clearing the existing 40% gate.
2. **Duplicate chapter candidates.** Before slicing body pages into chapters, discard a bare-number opener only when its title has zero overlap with a same-key Notes heading and another candidate for that key has corroborating title overlap. Keep the global conflict safeguard for remaining candidates. The standalone chapter replay restored Vision links to **26/88** endnotes. A synthetic duplicate reproduced the old veto and recovered both chapter alignments with this rule. Replacing the bare candidate with an explicit contradictory heading still caused abstention. In the combined replay the page-range route returned links first, so the chapter route supplied no additional links on these books.

| Matcher | Body boxes | Footnote exact | Endnote exact | Combined exact | Wrong on scored pages | Links across both books |
|---|---|---:|---:|---:|---:|---:|
| Original | Vision | 1/10 | 0/88 | 1/98 (1.0%) | 0/1 (0.0%) | 1 |
| Original | LoRA as saved | 0/10 | 0/88 | 0/98 (0.0%) | 3/3 (100%) | 3 |
| Page range only | Vision | 1/10 | 56/88 | 57/98 (58.2%) | 0/57 (0.0%) | 545 |
| Page range only | LoRA as saved | 0/10 | 0/88 | 0/98 (0.0%) | 86/86 (100%) | 843 |
| Page range only | LoRA with glyph snap | 1/10 | 56/88 | 57/98 (58.2%) | 0/57 (0.0%) | 537 |
| Chapter only | Vision | 1/10 | 26/88 | 27/98 (27.6%) | 0/27 (0.0%) | 273 |
| Chapter only | LoRA as saved | 0/10 | 0/88 | 0/98 (0.0%) | 63/63 (100%) | 602 |
| Chapter only | LoRA with glyph snap | 1/10 | 37/88 | 38/98 (38.8%) | 3/41 (7.3%) | 384 |
| Both | Vision, with or without glyph snap | 1/10 | 56/88 | 57/98 (58.2%) | 0/57 (0.0%) | 545 |
| Both | LoRA as saved | 0/10 | 0/88 | 0/98 (0.0%) | 86/86 (100%) | 843 |
| Both | LoRA with glyph snap | 1/10 | 56/88 | 57/98 (58.2%) | 0/57 (0.0%) | 537 |
| Both | LoRA with glyph snap, retaining unmatched raw boxes | 1/10 | 56/88 | 57/98 (58.2%) | 29/86 (33.7%) | 847 |
| Both | LoRA with glyph snap and line fallback | 1/10 | 57/88 | 58/98 (59.2%) | 6/64 (9.4%) | 630 |

With both fixes, Vision and glyph-snapped LoRA each had **0/1** wrong footnote links and **0/56** wrong endnote links. The line fallback added one exact endnote and six wrong click areas, two on footnote pages and four on endnote pages. All 86 wrong links from the saved LoRA boxes missed a unique reference glyph. In the chapter-only replay with glyph snapping, the three wrong links hit a reference glyph and landed on the wrong scan. Precise click placement and correct chapter assignment need separate checks.

**Training decision.** No retrain is needed to recover the measured 56 endnotes with Vision or to match those results with a glyph-snapped LoRA arm. The latter depends on the same Vision glyphs. For LoRA to add coverage safely, it needs a better way to locate glyphs Vision missed. The tested line fallback gained one exact link at the cost of six wrong clicks. A small retrain could be tested for localization, but these cached outputs give no estimate of its gain. The Swift matcher fixes can be verified independently of that model decision.

## Measurement card

- **Inputs.** All 629 cached scan reads and LoRA predictions, with 55 scored pages, 98 reference glyphs and 22 control pages. The frozen reference and its checksum came from the earlier holdout evaluation. These two books were untouched for that evaluation. They served as diagnostic data here, so the new snapping rules need a fresh comparison before generalizing. [Original holdout and reference provenance](note-link-vlm-holdout-eval.md#measurement-card)
- **Replay.** Ran scratch copies of the pinned Swift matcher with each change switched on independently and together. Carried through the saved Vision lines, raised labels, rules, transforms and unread-page state. Used the standalone Command Line Tools compiler. The offline annotation simulation applied the pinned writer's bounds, click padding, overlap refusal and destination offsets. Its original-matcher annotations agreed in count, destination and geometry with the four saved PDF replays to within 0.001 pt. The new variants produced simulated annotations in memory for scoring.
- **Scoring.** Used the original exact-destination scorer. A click must cover exactly one reference glyph and land on the right scan and note start within the original 5-point vertical and 13-point horizontal destination tolerances. Wrong-link rates divide by all emitted links on the 55 scored pages. Whole-book counts include unadjudicated pages and provide no accuracy estimate for those pages.
- **Cost and verification.** $0. Used saved predictions and Vision evidence throughout. Ran 20 focused repository Python tests and six local replay checks, including the synthetic chapter regression. No new Colab, OCR or model inference, Xcode builds, or PDF writes. Page-level evidence and replay files stayed in local state.
