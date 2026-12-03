# W49.note-link-bottlenecks — Stage-by-Stage Bottleneck & Ablation Analysis

Decomposed all **144 ground-truth note markers** (60 footnotes, 84 endnotes) across the 5 whole-book development works (`81` blind frozen pages; shipped `PrintedNoteLinks` recovered **7/144 = 4.9%** links).

## 1. Perceptual / Marker-Detection Breakdown (`PrintedNoteLinks.read`)

| Outcome / Filter | Markers | Share of 144 GT | Actionable Fix |
|---|---:|---:|---|
| Accepted by shipped `.fast` pass | 48 | 33.3% | Baseline |
| **Missed completely by Vision `.fast`** | **34** | **23.6%** | Targeted superscript crop / connected-component pass (`W49.note-link-processing-cost`) |
| Dropped by `height <= 0.65 * line.height` | 48 | 33.3% | Relax height threshold / use relative glyph top vs. cap-height |
| Dropped by `baseline` (`maxY <= minY + 0.65 * h`) | 5 | 3.5% | Relax baseline gate for slightly lower superscripts |
| Dropped by `<4`-char prefix filter | 4 | 2.8% | Remove or relax `<4`-letter host-word rule (`W49.proc-footnote-links-recovery`) |
| Dropped by `!isNumber` prefix filter | 0 | 0.0% | Allow superscripts after years/numbers (`1914⁶`) |
| Dropped by `gap` / `no_row` / `margin` / `leading` | 5 | 3.5% | Minor geometry adjustments |

## 2. Downstream Deterministic Rule Losses (Oracle-Marker Replay)

| Bottleneck Stage | Affected GT Markers | Share | Primary Works | Target Item |
|---|---:|---:|---|---|
| **Endnote chapter lock (`!chapters.isEmpty` / `Chapter 1..N`) & opener gate** | **84** | **58.3%** | `SPCEX6ZG`, `B78DWR9G` | `W49.proc-endnote-links-recovery` |
| **`isSingleColumn` abort on 2-up / 2-column layouts** | **41** | **28.5%** | `B78DWR9G`, `UBSMGH6J` | `W49.proc-footnote-links-recovery` / `W49.proc-endnote-links-recovery` |
| **Footnote start (`y >= 0.55`, `labels >= 2`) & bare-anchor rejection** | **29** | **20.1%** | `4U98S3TL`, `54JDZGRD` | `W49.proc-footnote-links-recovery` |
| Footnote anchor absent/garbled in `.accurate` lines | 16 | 11.1% | `54JDZGRD`, `4U98S3TL` | Reuse primary OCR / layout boxes (`W49.note-link-processing-cost`) |

## 3. Ranked Fix Priority for `W49.note-link-processing-cost` & Recovery

1. **Architecture & Superscript Recall (`W49.note-link-processing-cost`):** Eliminate the redundant 300-DPI dual-Vision pass (>99.7% of wall time) by reusing existing OCR/Vision lines + page-kind gate, and replace the brittle `.fast` full-page pass with targeted superscript detection (recovers up to **91/144** lost markers).
2. **Endnote Scoping & Opener Recovery (`W49.proc-endnote-links-recovery`):** Drop the all-or-nothing `Chapter 1..N` lock (allowing article-wide endnotes like `SPCEX6ZG` and page-range/title headings like `B78DWR9G`), allow bare `1 Text` and raised endnote anchors (`allowRaised: true`), and drop the contradictory 50% chapter-match gate.
3. **2-Up / Multi-Column Splitting (`W49.proc-footnote-links-recovery` & `endnote`):** Split 2-up facing pages (`B78DWR9G`) and 2-column pages along the vertical gutter instead of aborting on `isSingleColumn == false`.
4. **Footnote Block & Prefix Rules (`W49.proc-footnote-links-recovery`):** Allow single-footnote ruled pages (`labels >= 1`), relax `y >= 0.55` to `y >= 0.30` for tall footnote blocks, relax `<4`-char and `!isNumber` prefix filters, and allow bare `1 Text` footnote anchors.

## Per-Work Diagnostic Table

| Work | Layout | GT markers | Detected | Shipped links | Backmatter openers found | Backmatter anchors (strict / bare) |
|---|---|---:|---:|---:|---:|---:|
| `54JDZGRD` | 1-col footnotes | 13 | 0 | 0 | 0 | 0 / 5 |
| `SPCEX6ZG` | 1-col endnotes | 45 | 19 | 0 | 1 | 44 / 44 |
| `4U98S3TL` | whole-book footnotes | 42 | 15 | 7 | 0 | 20 / 20 |
| `B78DWR9G` | 2-up endnotes | 39 | 12 | 0 | 0 | 3 / 188 |
| `UBSMGH6J` | no-note control | 5 | 2 | 0 | 0 | 11 / 11 |
