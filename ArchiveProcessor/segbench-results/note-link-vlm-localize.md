# Exact printed-note clicks with 300 DPI strips

**W52.proc-note-link-vlm-localize · 2026-12-06**

The promoted replay reproduced **57/98 exact Vision links with 0/57 wrong** after matcher fix
`55edf6f25`. The saved whole-page LoRA-400 boxes put **98/98 labels** on the right page and **0/98**
centers within 7 horizontal and 5 vertical PDF points. All **86/86 emitted LoRA links** on the scored
pages missed the printed glyph. [Prior diagnostic](note-link-vlm-x-diag.md)

Vision alone on 300 DPI strips recovered **14 exact links**, bringing the total to **71/98** with zero
wrong links. LoRA row hints narrowed the crop search to **60 strips** versus **196** for Vision alone.
On those same 60 strips, requiring the LoRA label kept **73/98 exact links** and removed the one
wrong-scan link. Both crop selections preserved all 57 baseline exact links. The label-filtered arm's
two-link lead over Vision-only strips was **+2.0 percentage points** (95% paired interval **−3.1 to +6.5**).

## Step 2–3 results

The two diagnostic books supply exact-click scores. Each cell gives exact links over references,
followed by wrong links over emitted links on scored pages.

| Arm | Symbol footnotes | Backmatter endnotes | Combined | Gain over corrected Vision (95% interval) |
|---|---:|---:|---:|---:|
| Corrected Vision | 1/10 exact, 0/1 wrong | 56/88 exact, 0/56 wrong | 57/98 exact, 0/57 wrong | — |
| Raw LoRA-400 | 0/10 exact, 3/3 wrong | 0/88 exact, 83/83 wrong | 0/98 exact, 86/86 wrong | -58.2 pp (-66.7 to -48.2) |
| Vision-only strip selection | 2/10 exact, 0/2 wrong | 69/88 exact, 0/69 wrong | 71/98 exact, 0/71 wrong | +14.3 pp (+7.7 to +21.4) |
| Vision on LoRA-selected strips | 2/10 exact, 0/2 wrong | 71/88 exact, 1/72 wrong | 73/98 exact, 1/74 wrong | +16.3 pp (+8.4 to +24.8) |
| Vision on the same strips with label filtering | 2/10 exact, 0/2 wrong | 71/88 exact, 0/71 wrong | 73/98 exact, 0/73 wrong | +16.3 pp (+8.4 to +24.8) |
| Vision strips plus the 3B candidate-choice probe | 2/10 exact, 0/2 wrong | 69/88 exact, 0/69 wrong | 71/98 exact, 0/71 wrong | +14.3 pp (+7.7 to +21.4) |
| Vision strips plus the 3B direct pixel-box probe | 2/10 exact, 0/2 wrong | 69/88 exact, 0/69 wrong | 71/98 exact, 0/71 wrong | +14.3 pp (+7.7 to +21.4) |

The development screen used 81 preselected pages across five works. Its link counts check
same-scan or off-scan destination type. The marker counts use the approximate development boxes.

| Arm | Matched destination type | Type mismatches | Approximate marker centers |
|---|---:|---:|---:|
| Corrected Vision | 53/144 | 0 | 40/144 |
| Vision-only strip selection | 56/144 | 0 | 40/144 |
| Vision on LoRA-selected strips | 57/144 | 0 | 42/144 |
| Vision on the same strips with label filtering | 57/144 | 0 | 42/144 |
| Vision strips plus the 3B candidate-choice probe | 56/144 | 0 | 40/144 |

The crop timer covers strip rendering and Vision OCR, including image output where needed for the model arm.

| Set | Strip selection | Strips | Pages with strips | Summed crop time |
|---|---|---:|---:|---:|
| Development | Vision only | 390 | 69 | 143.09 s |
| Development | LoRA row hints | 149 | 50 | 18.55 s |
| Diagnostic | Vision only | 196 | 37 | 27.71 s |
| Diagnostic | LoRA row hints | 60 | 29 | 7.61 s |

The hybrid paired Vision-only crops with a bounded local 4-bit 3B pass. The route supported numbered
glyph choices and a native-pixel box fallback for sparse choices with exactly
one unresolved label. The run chose up to three development pages per work and six diagnostic
pages per work using a frozen hash order, with one call at most per selected page. Each call
had budgets of 420,000 image pixels, 1,024 input tokens and 96 generated tokens. All 25 calls
used numbered choices. The model returned 23 JSON responses that failed the required schema
(21 arrays and two objects) and two malformed responses.

| Set | Pages eligible for a call | Pages selected | Calls run | Accepted glyph sites | Median / p90 per call | Total call time |
|---|---:|---:|---:|---:|---:|---:|
| Development | 29 | 14 | 14 | 0 | 0.68 / 1.42 s | 11.39 s |
| Diagnostic | 18 | 11 | 11 | 0 | 0.57 / 0.65 s | 6.74 s |

The hybrid started from Vision-only strips with **27 missing exact references**. A remaining LoRA hint was available on the pages for 27 of them, and the numbered inventory contained a candidate inside the 7 × 5 pt center tolerance for **5/27**. Selected pages contained 12 missing references, including 2 with a candidate in tolerance. The hybrid added **0 exact links**, lost **0**, and added **0 wrong links** among **0 additional scored links**.

Cold model load was 2.02 s. The highest per-call MLX allocation was 3.90 GB, and peak model-worker RSS was 2.53 GB. These counters overlap. The timing covers the bounded probe and leaves whole-book performance open.

### Direct pixel-box follow-up

The candidate shortlist missed most remaining glyphs, so the follow-up requested an absolute
pixel box directly on the same 300 DPI LoRA-selected strips. It used the strip nearest an unresolved
label's row hint and a separate frozen hash order, with at most six pages per diagnostic book.
Selection used scan evidence and the existing hints. The reference was used only for scoring.

The probe ran on **7 of 12 eligible pages**. Six replies failed the required schema and one box
failed the ink check. The probe accepted zero sites and preserved all **71/98 exact links** with
**0/71 wrong**. The median call took **0.86 s**, with **7.11 s** across all calls.

## Measurement card

**Truth.** The diagnostic references record the printed glyph and the first line of the exact note.
The earlier W52 runner reproduced the frozen W49 reference from hash-verified inputs before inference.
The scorer checks the reference checksum. The owner has yet to adjudicate these rows. The separate
W49 development reference has approximate glyph boxes and same-scan/off-scan destination categories.
Development counts screen for promising changes in placement and destination type. [Reference provenance](note-link-vlm-holdout-eval.md#measurement-card)

**Selection.** The original development inventory has 81 sampled pages across five works. The two
diagnostic books contain 629 source scans. Their original 55 scored pages cover 98 references and 22
controls. The crop work uses the preselected page lists and scan evidence. The answer key supplies the
glyph positions and note starts after prediction.

**Comparison.** Every arm uses the landed matcher, full-book context, original Vision lines and note
starts, unread-page state, and the writer's click padding and overlap gates. The click rectangle must
contain the center of exactly one reference glyph. Its destination must reach the correct scan and
land within 13 points along the note line and 5 points perpendicular to it. The exact
replay identifies source misses, source ambiguity, wrong scans, wrong notes and duplicate annotations.
The synthetic regression shows both a misplaced click and a wrong entry on the right scan can pass the
destination-type screen. The original four archived PDFs match the replay's annotation count and
geometry to within 0.001 pt, and the corrected Vision annotations passed scratch PDF readback.

**Noise.** Coverage intervals use 10,000 paired page resamples within each diagnostic work, using the
same reference pages for every arm. They describe variation across reference pages in these two books.
The small number of books and the single crop run per arm leave between-book variation and rerun noise
unmeasured.

**Scope.** These books now serve as development or diagnostic material. The fresh exact-click acceptance
set and complete-book Mac packaging budget remain open. The general public and owner OCR panels
measure transcription and lack exact note destinations. Only the aggregate counts, method and code
belong in Git.
