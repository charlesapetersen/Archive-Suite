# Numbered endnotes on the 6+1 panel

**Priority 1B gate — TRIGGER.** W52.proc-note-link-def-and-router. Mac-only evaluation, **0 Colab CU** and no paid inference. [Scope and ship bars](../../execution-plans/note-link-endnote-target.md) · [Priority 1B gate](../../execution-plans/colab-dec27-finetune-plan.md#41-tightened-three-way-decision-gate-oracle-attribution--claude-aware).

## Measurement card

- **Truth.** The 6+1 endnote panel uses the frozen blind Claude Sonnet 5.5 reference and passed a 71/71 exact PDF replay with ideal inputs. The reader screen uses the previously frozen references for the two diagnostic footnote books. The scorer verified both reference hashes.
- **Selection.** The prepared page samples and the 44 diagnostic crop images were frozen before the three reader runs. The diagnostic crops cover 20 symbol-footnote strips and 24 facing-page strips across the two books.
- **Comparison.** The readers saw the same crop images before target gating. Their replies were replayed with the same body evidence and matcher. The definition-only substitution kept body detections fixed and supplied the reference labels and first lines.
- **Noise.** The diagnostic gate uses observed counts over 95 references in two books. The whole-book endnote table reports book-cluster bootstrap intervals for complete arms. The footnote screen has no cold rerun or paired confidence interval.
- **Scope.** The gate covers definition reading on the frozen diagnostic set. Production endnote quality, whole-book V2 completion and combined app-plus-worker memory are separate measurements.

## Frozen inputs and scoring

- Six numbered-endnote monographs, including two split from facing-page scans, and one no-notes control. The seven prepared PDFs contained 1,570 pages. The reference covers 71 clicks across 87 sampled pages, including 59 pages with no reference markers. The no-notes control has 68 pages.
- The combined blind Claude Sonnet 5.5 reference SHA-256 was `3fb3abc3a9fc3b5eb9eba5faa78adfc52e3ee46ca822f91cc59ee1006d2a78ea`. The disjointness receipt was `02125969c3cc8b6f546610206488b560337fda70492cec379d295a29efab626b`. Each PDF digest matched its prepared input, frozen reference manifest and Vision evidence receipt. Per-book references matched the combined freeze. The disjointness receipt checked work identity, bibliographic metadata and PDF hashes, with zero collisions and zero training pages available for a pixel overlap check. [Reference validation](note-link-6plus1-claude-ref-summary.md)
- Whole-book Vision evidence and prepared PDF bytes were shared by all arms. The pinned matcher was `55edf6f250c3b33f5d70c5b4bbf5920a503c7b82`. The fixed matcher was from `85f895b36ed2262758f576923a5ab98394a18f96`. V2 used the byte-verified frozen 4-bit `Qwen3-VL-4B-Instruct` model, config `b0567d9c06f9c5476ad1357465d9cd2fc8995ca20b2f15c8c7ee7010b3e9643d`, Tier B3 tiling and greedy generation. Target mode uses numbered backmatter targets. All mode routes all readable pages, with the frozen tile-pruning rules applied.
- The primary scores require an unambiguous, size-limited click box on the glyph and the specified physical page and note-start line after scratch-PDF write and reopen. Exact counts are reference identities. Wrong counts cover emitted clicks on sampled pages and every click anywhere in the no-notes control. Links on unsampled pages of note books are counted in emission totals without a correctness judgment. Vision losses compare reference identities. PDF count, source geometry and destinations were checked on reopen.
- Whole-book active time includes staged splitting and capture, model work, and the scored Swift and PDF replay. Mac lock waits are excluded. A resumed batch whose timing receipt was interrupted contributes only its saved inference times. Target/all share model replies only where the rendered crop job is identical on the same prepared PDF. Per-arm timings include shared work, with batch overhead apportioned by tiles. The 3,147 target tiles are an exact crop subset of the 19,567 all-page jobs. The second arm reads each completed shared crop from cache. V2 peak is the model worker's lifetime physical footprint. Vision replay peak is the largest measured process RSS in the cached-evidence replay. The capture peak and isolated combined app-plus-worker memory remain unmeasured.

## Strict endnote scores

| Arm | Exact | Wrong | Duplicates | Lost pinned / fixed | Entire control emissions | Total active min | 95% book bootstrap |
|---|---|---|---|---|---|---|---|
| Pinned Vision | 10/71 (14.08%) | 25/35 (71.43%) | 0 | 0 / 0 | 0 | 8.13 | 0.00–21.43% |
| Fixed Vision | 10/71 (14.08%) | 25/35 (71.43%) | 0 | 0 / 0 | 0 | 8.83 | 0.00–21.43% |
| V2 targets | 13/70 in 6/7 books | 24/37 | 0 | 0 / 0 | 0 | — | — |
| V2 all | 0/7 books | — | — | — | — | — | — |

A row with fewer than seven books gives counts for finished books only. Pooled intervals resample the six note books as clusters (10,000 draws, seed 52) and keep the per-book reference counts. The ship thresholds use the observed percentages. The 49-reference book accounts for 69.01% of the pooled reference; per-book rows show where gains came from.

| Book | Arm | Exact | Sampled wrong | Duplicates | Lost pinned / fixed | Whole PDF links | Routed pages / tiles | Active min | Peak GB |
|---|---|---|---|---|---|---|---|---|---|
| 1col-1 | Pinned Vision | 0/7 | 0/0 | 0 | 0 / 0 | 0 | — | 0.78 | 0.086 |
| 1col-1 | Fixed Vision | 0/7 | 0/0 | 0 | 0 / 0 | 0 | — | 0.86 | 0.085 |
| 1col-1 | V2 targets | 0/7 | 0/0 | 0 | 0 / 0 | 0 | 0 / 0 | 0.96 | — |
| 1col-2 | Pinned Vision | 0/5 | 1/1 | 0 | 0 / 0 | 2 | — | 1.21 | 0.084 |
| 1col-2 | Fixed Vision | 0/5 | 1/1 | 0 | 0 / 0 | 2 | — | 1.28 | 0.083 |
| 1col-2 | V2 targets | 0/5 | 0/0 | 0 | 0 / 0 | 0 | 18 / 216 | 5.49 | 4.655 |
| 1col-3 | Pinned Vision | 0/1 | 0/0 | 0 | 0 / 0 | 0 | — | 1.53 | 0.095 |
| 1col-3 | Fixed Vision | 0/1 | 0/0 | 0 | 0 / 0 | 0 | — | 1.73 | 0.092 |
| 1col-4 | Pinned Vision | 0/4 | 0/0 | 0 | 0 / 0 | 0 | — | 0.97 | 0.102 |
| 1col-4 | Fixed Vision | 0/4 | 0/0 | 0 | 0 / 0 | 0 | — | 1.11 | 0.101 |
| 1col-4 | V2 targets | 0/4 | 0/0 | 0 | 0 / 0 | 0 | 0 / 0 | 1.31 | — |
| 2up-1 (6IUPGATG) | Pinned Vision | 8/49 | 24/32 | 0 | 0 / 0 | 600 | — | 1.73 | 0.107 |
| 2up-1 (6IUPGATG) | Fixed Vision | 8/49 | 24/32 | 0 | 0 / 0 | 600 | — | 1.87 | 0.108 |
| 2up-1 (6IUPGATG) | V2 targets | 8/49 | 24/32 | 0 | 0 / 0 | 600 | 0 / 0 | 2.20 | — |
| 2up-2 | Pinned Vision | 2/5 | 0/2 | 0 | 0 / 0 | 22 | — | 0.97 | 0.077 |
| 2up-2 | Fixed Vision | 2/5 | 0/2 | 0 | 0 / 0 | 22 | — | 1.02 | 0.077 |
| 2up-2 | V2 targets | 5/5 | 0/5 | 0 | 0 / 0 | 38 | 53 / 639 | 13.96 | 4.692 |
| Control | Pinned Vision | — | 0/0 | 0 | 0 / 0 | 0 | — | 0.94 | 0.076 |
| Control | Fixed Vision | — | 0/0 | 0 | 0 / 0 | 0 | — | 0.96 | 0.078 |
| Control | V2 targets | — | 0/0 | 0 | 0 / 0 | 0 | 0 / 0 | 0.98 | — |

## Notes recognition on the seven PDFs

All page indices are zero-based prepared PDF indices. The chapter-scoped counts come from the router. It found the Notes section in all six note books. The page-range matcher can emit links without building a chapter-scoped target map. Across the panel, Vision located a line at 71/71 reference destinations and a correct parsed label at 64/71. Repairing the seven remaining labels recovered 0/71 exact clicks in the fixed Vision arm.

| Book | Prepared pages | Opener index | Matcher strategy | Chapter-scoped definitions | Labelled starts | Finding |
|---|---|---|---|---|---|---|
| 1col-1 | 191 | 176 | numbered backmatter | 0 | 2/7 | Recognized heading, zero chapter-scoped definitions and zero links. Probe found 1 body chapters, 0 Notes blocks, 3 increasing flat anchors. |
| 1col-2 | 200 | 180 | numbered backmatter | 17 | 5/5 | The section was mapped, but fixed Vision emitted no exact sampled click. Probe found 15 body chapters, 2 Notes blocks, 15 increasing flat anchors. |
| 1col-3 | 333 | 303 | numbered backmatter | 49 | 1/1 | The sole reference had no fixed Vision link even though the list was mapped. Probe found 15 body chapters, 9 Notes blocks, 11 increasing flat anchors. |
| 1col-4 | 319 | 275 | numbered backmatter | 0 | 4/4 | Recognized heading, zero chapter-scoped definitions and zero links. Probe found 11 body chapters, 3 Notes blocks, 38 increasing flat anchors. It saw 2 initial block-title conflicts. |
| 2up-1 (6IUPGATG) | 377 | 287 | page-range backmatter | 0 | 47/49 | Page-range backmatter linked entries, but returned no chapter-scoped routing targets. Probe found 9 body chapters, 4 Notes blocks, 118 increasing flat anchors. |
| 2up-2 | 82 | 76 | numbered backmatter | 51 | 5/5 | The router mapped the split Notes pages. Probe found 2 body chapters, 0 Notes blocks, 51 increasing flat anchors. |
| Control | 68 | — | — | 0 | — | No Notes section expected. |

## 6IUPGATG duplicate scan sensitivity

The noisy copy is at indices 287–324 and the clean copy at 326–363. All 38 pairs aligned at offset +39 by OCR sequence comparison, including the last pair (0.970 agreement). A rendered pair at indices 310 and 349 showed the same numbered entries in two visibly different scans. The 49 frozen destinations have a corresponding first line in the other copy. The alternate line map used OCR sequence agreement and unambiguous first-line text correspondence, with 0.889 minimum line similarity and 0.286 minimum lead over the next candidate. The sensitivity replay accepts the alternate page only when the click also lands on the corresponding first line and the original source glyph passes the same strict geometry tests. The original freeze supplies the official verdict.

| Arm | Frozen exact | Frozen wrong | Equivalent-copy clicks | Sensitivity exact | Sensitivity wrong |
|---|---|---|---|---|---|
| Pinned Vision | 8 | 24 | 23 | 31 | 1 |
| Fixed Vision | 8 | 24 | 23 | 31 | 1 |
| V2 targets | 8 | 24 | 23 | 31 | 1 |

For both Vision arms, the sensitivity changes the pooled score from 10/71 to 33/71 exact (46.48%) and from 25/35 to 2/35 wrong (5.71%). Both sensitivity measures still miss the ship bars.

## Routing and tile coverage before model inference

The plan is computed from the shared Vision evidence and the recorded crop geometry. The reference is used to measure coverage after planning. The seven endnote-target reference glyphs that were routed all fell under a planned crop. The all-page plan covered 71/71. The target router offered the exact label for 6/71. The sole reference on 1col-3 fell outside that book’s 166 routed pages.

| Book | Mode | Pages routed | Pages with planned tiles | Tiles planned | Refs on routed pages | Refs with label offered | Refs under planned tile |
|---|---|---|---|---|---|---|---|
| 1col-1 | V2 targets | 0 | 0 | 0 | 0 | 0 | 0 |
| 1col-2 | V2 targets | 18 | 18 | 216 | 3 | 3 | 3 |
| 1col-3 | V2 targets | 166 | 166 | 2292 | 0 | 0 | 0 |
| 1col-4 | V2 targets | 0 | 0 | 0 | 0 | 0 | 0 |
| 2up-1 (6IUPGATG) | V2 targets | 0 | 0 | 0 | 0 | 0 | 0 |
| 2up-2 | V2 targets | 53 | 50 | 639 | 4 | 3 | 4 |
| Control | V2 targets | 0 | 0 | 0 | 0 | 0 | 0 |
| Pooled | V2 targets | 237 | 234 | 3147 | 7 | 6 | 7 |
| 1col-1 | V2 all | 191 | 191 | 2435 | 7 | 0 | 7 |
| 1col-2 | V2 all | 200 | 179 | 1939 | 5 | 3 | 5 |
| 1col-3 | V2 all | 333 | 333 | 4567 | 1 | 0 | 1 |
| 1col-4 | V2 all | 319 | 313 | 3707 | 4 | 0 | 4 |
| 2up-1 (6IUPGATG) | V2 all | 377 | 372 | 4907 | 49 | 0 | 49 |
| 2up-2 | V2 all | 82 | 79 | 1022 | 5 | 3 | 5 |
| Control | V2 all | 68 | 67 | 990 | 0 | 0 | 0 |
| Pooled | V2 all | 1570 | 1534 | 19567 | 71 | 6 | 71 |

## Eleven-stage attribution

These columns count reference identities that pass each observed stage. They are measured independently. A working link can survive a missed label through existing matcher recovery. The Notes recognition and label probe is from the fixed matcher and shared Vision evidence. Vision markers also bypass the V2 routing, tile, ink and deduplication steps.

1. Visible in the frozen reference. 2. Correct Notes section found. 3. Vision line at the required note start, then the correct parsed label there. 4. Body page routed, then the exact numbered label offered by the target router. 5. Glyph center in a rendered tile. 6. Strict labelled body marker from a raw model reply. 7. Correctly localized ink-accepted candidate. 8. Survives tile deduplication, then in combined Vision/V2 evidence. 9. Correct strict source and destination proposed by Swift before writer collisions. 10. Correct annotation after writer geometry and overlap checks. 11. Exact click after PDF reopen.

| Book | Arm | 1 | 2 | 3 line | 3 label | 4 page | 4 label | 5 | 6 | 7 | 8 dedup | 8 merged | 9 | 10 | 11 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 1col-1 | Pinned Vision | 7 | 7 | 7 | 2 | — | — | — | — | — | — | 3 | 0 | 0 | 0 |
| 1col-2 | Pinned Vision | 5 | 5 | 5 | 5 | — | — | — | — | — | — | 1 | 0 | 0 | 0 |
| 1col-3 | Pinned Vision | 1 | 1 | 1 | 1 | — | — | — | — | — | — | 0 | 0 | 0 | 0 |
| 1col-4 | Pinned Vision | 4 | 4 | 4 | 4 | — | — | — | — | — | — | 1 | 0 | 0 | 0 |
| 2up-1 (6IUPGATG) | Pinned Vision | 49 | 49 | 49 | 47 | — | — | — | — | — | — | 37 | 8 | 8 | 8 |
| 2up-2 | Pinned Vision | 5 | 5 | 5 | 5 | — | — | — | — | — | — | 2 | 2 | 2 | 2 |
| Control | Pinned Vision | 0 | 0 | 0 | 0 | — | — | — | — | — | — | 0 | 0 | 0 | 0 |
| Pooled | Pinned Vision | 71 | 71 | 71 | 64 | — | — | — | — | — | — | 44 | 10 | 10 | 10 |
| 1col-1 | Fixed Vision | 7 | 7 | 7 | 2 | — | — | — | — | — | — | 3 | 0 | 0 | 0 |
| 1col-2 | Fixed Vision | 5 | 5 | 5 | 5 | — | — | — | — | — | — | 1 | 0 | 0 | 0 |
| 1col-3 | Fixed Vision | 1 | 1 | 1 | 1 | — | — | — | — | — | — | 0 | 0 | 0 | 0 |
| 1col-4 | Fixed Vision | 4 | 4 | 4 | 4 | — | — | — | — | — | — | 1 | 0 | 0 | 0 |
| 2up-1 (6IUPGATG) | Fixed Vision | 49 | 49 | 49 | 47 | — | — | — | — | — | — | 37 | 8 | 8 | 8 |
| 2up-2 | Fixed Vision | 5 | 5 | 5 | 5 | — | — | — | — | — | — | 2 | 2 | 2 | 2 |
| Control | Fixed Vision | 0 | 0 | 0 | 0 | — | — | — | — | — | — | 0 | 0 | 0 | 0 |
| Pooled | Fixed Vision | 71 | 71 | 71 | 64 | — | — | — | — | — | — | 44 | 10 | 10 | 10 |
| 1col-1 | V2 targets | 7 | 7 | 7 | 2 | 0 | 0 | 0 | 0 | 0 | 0 | 3 | 0 | 0 | 0 |
| 1col-2 | V2 targets | 5 | 5 | 5 | 5 | 3 | 3 | 3 | 3 | 3 | 3 | 3 | 0 | 0 | 0 |
| 1col-4 | V2 targets | 4 | 4 | 4 | 4 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 |
| 2up-1 (6IUPGATG) | V2 targets | 49 | 49 | 49 | 47 | 0 | 0 | 0 | 0 | 0 | 0 | 37 | 8 | 8 | 8 |
| 2up-2 | V2 targets | 5 | 5 | 5 | 5 | 4 | 3 | 4 | 4 | 4 | 4 | 5 | 5 | 5 | 5 |
| Control | V2 targets | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |

### Oracle substitutions

Definition-only repairs use the frozen first-line label and add the first line if a matching Vision line is absent. They leave the model's body evidence and the Notes-heading decision in place. The body oracle replaces sampled-page markers with the frozen glyphs, retaining unsampled-page context. These oracles cover sampled references. They do not provide a complete transcription of every unsampled Notes entry. Values in the next table are exact / wrong clicks.

| Book | Arm | Actual | Definition oracle | Body oracle | Both |
|---|---|---|---|---|---|
| 1col-1 | Fixed Vision | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 |
| 1col-1 | V2 targets | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 |
| 1col-2 | Fixed Vision | 0 / 1 | 0 / 1 | 3 / 0 | 3 / 0 |
| 1col-2 | V2 targets | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 |
| 1col-3 | Fixed Vision | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 |
| 1col-4 | Fixed Vision | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 |
| 1col-4 | V2 targets | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 |
| 2up-1 (6IUPGATG) | Fixed Vision | 8 / 24 | 8 / 24 | 10 / 34 | 10 / 34 |
| 2up-1 (6IUPGATG) | V2 targets | 8 / 24 | 8 / 24 | 10 / 34 | 10 / 34 |
| 2up-2 | Fixed Vision | 2 / 0 | 2 / 0 | 5 / 0 | 5 / 0 |
| 2up-2 | V2 targets | 5 / 0 | 5 / 0 | 5 / 0 | 5 / 0 |
| Control | Fixed Vision | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 |
| Control | V2 targets | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 |

| Input arm | Substituted stage | Exact gained | Exact lost | Exact after | Wrong after |
|---|---|---|---|---|---|
| Fixed Vision | definitions | 0 | 0 | 10/71 | 25/35 |
| Fixed Vision | body | 8 | 0 | 18/71 | 34/52 |
| Fixed Vision | definitions-plus-body | 8 | 0 | 18/71 | 34/52 |

The route substitution adds all-mode model evidence only on excluded reference pages where both model arms have finished. Tile coverage is scored from the rendered crop receipts. Localization, ink and deduplication substitutions count eligible losses at each stage, insert the ideal marker into merged evidence and rerun matching and writing. These tests measure the benefit if the missing marker reached the matcher. The pairing substitution supplies the reference source and destination for already localized markers lacking a strict pair, then applies the same scratch annotation geometry. The fully specified writer/readback oracle scores 71/71, 0 wrong on these PDFs.

| First observed loss among missed exact clicks | V2 targets | V2 all |
|---|---|---|
| dedupe or merge | 1 | 0 |
| pairing or wrong geometry/destination | 36 | 0 |
| route | 20 | 0 |

The first-loss counts apply to actual missed references and can differ from causal gains. A label can look correct locally but never enter a usable book-level definition map. The substitution measures how many exact links that intervention recovers with the other measured evidence held fixed.

## Priority 1B Part A — downloadable Mac readers

The screen uses the same 44 diagnostic footnote crops and 95 references as the [Mac reader screen](note-link-diag-and-reader-screen.md), before target gating, with geometry retained from Vision or recovered from a model box. Raw label recall is a permissive per-crop tally. Grounded recall additionally requires the right first line. Memory measurements for the new screen are worker-only. A one-percent wrong-click bar allows zero errors at these emission counts.

| Local reader | Crops / 44 | Raw label / 95 | Grounded start / 95 | Missing lines placed | Exact / 95 | Wrong / emitted | Worker peak GB | Inference seconds |
|---|---|---|---|---|---|---|---|---|
| qwen3.5-4b-4bit | 44 | 14 | — | 0 | 15 | 3/18 | — | 201.4 |
| qwen3-vl-8b-4bit | 44 | 16 | — | 0 | 16 | 4/20 | — | 254.0 |
| qwen3-vl-8b-4bit-ocr | 44 | 36 | — | 1 | 25 | 4/29 | — | 785.5 |
| paddle-ocr | 44 | 28 | 17 | 0 | 20 | 2/22 | 2.460 | 231.1 |
| lighton-ocr | 44 | 36 | 16 | 0 | 15 | 1/16 | 7.392 | 962.2 |
| qwen4-4bit-box | 44 | 3 | 1 | 0 | 15 | 0/15 | 5.100 | 427.6 |
| qwen9-box | 44 | 54 | 17 | 0 | 17 | 12/29 | 8.212 | 576.1 |
| qwen9-ocr | 44 | 27 | 15 | 0 | 19 | 2/21 | 8.116 | 1089.3 |
| qwen35-4b-ocr | 24 saved, score pending | — | — | — | — | — | — | — |
| falcon-ocr | 0 saved, score pending | — | — | — | — | — | — | — |

The Qwen3.5-4B OCR and Falcon OCR runs are exploratory. The six exploratory Qwen3-VL-4B BF16 replies were saved before memory pressure interrupted that route. The 4-bit zero-shot run is the required Qwen3-VL-4B comparison. Gemma 3 12B is a downloadable folder-label reader outside the prescribed Part A set. Its prior whole-page OCR screen scored 52.5 on the 96-page panel. [Gemma OCR results](ocr-gemma3-12b.md)

The perfect-definition intervention held frozen body detections and matcher code fixed. It raised `fresh-sym-2` from 7/41 to 29/41 and `fresh-2up-1` from 12/54 to 27/54. Pooled, that is **19/95 → 56/95, +37 exact, +38.95 percentage points, 0 lost and 0 wrong**. The intervention relabelled 69 references and supplied eight first-line boxes where Vision geometry fell outside the matching tolerance. Relabelling existing lines alone achieved 52/95 exact, a gain of 33 clicks or 34.74 points. Supplying missing or misaligned first-line geometry recovered four more. This headroom is attributable to reading the definitions before matching.

## Gate record

**TRIGGER.** The definition-only substitution added **37 net exact clicks out of 95** (+38.95 percentage points) with zero wrong links, above the 15-click diagnostic threshold. All three requested readers scored 44/44 crops. Their best grounded recall was **17/95**. None reached **86/95 grounded starts** with **at most 1% wrong links**. The other completed readers also fell short of the recall threshold. The earlier rows with raw counts only had at most 36/95 raw labels.

The plan's **SKIP** branch requires at least one existing reader to meet both accuracy thresholds at **10 GB or less combined app-plus-worker peak memory**. It also requires at least 64/71 exact endnote clicks, at most 1% wrong links, and fewer than four links lost to unreadable definitions. The reader accuracy shortfall resolves the gate. The table reports worker peaks, and combined app-plus-worker peaks were unmeasured.

The generation cap was reached on 2/44 LightOnOCR crops, 7/44 Qwen box crops, and 1/44 Qwen OCR crops. The Mac-local continuation reused the saved replies and ran inference only for missing crops, with **0 Colab CU and zero Colab GPU calls**. The whole-book replay remains at the checkpoint below, and `W52.proc-note-link-def-and-router` remains open.

| Localizer mode | Full books scored | Tile replies available / planned |
|---|---:|---:|
| V2 targets | 6/7 | 919/3,147 |
| V2 all | 0/7 | 919/19,567 |

The private resume directory is `~/Library/Caches/ArchiveSuiteRehearsal/W52.proc-note-link-def-and-router/numbered-endnotes/eval-85f895b36/`. It holds the per-click outcomes, tile replies, oracle traces and lock logs. The cached regressions passed 18 Swift tests and 43 Python tests, with one Python skip. Public Qwen model weights were read from the verified copy on `/Volumes/Archive Test`.

## Deterministic Swift follow-up

The CPU replay verified the prepared PDF, Vision evidence and frozen reference hashes. It ran the Swift
router on Vision evidence before scoring against the reference. Tile coverage uses the frozen all-page
crop plan restricted to the routed physical pages. Strict links went through the scratch PDF writer and
were scored after reopening the output. This follow-up used 0 Colab CU, 0 Colab calls, 0 Gemini or Claude
calls and 0 MLX inference.

| Book | Pages routed before → after | References on those pages | Exact label offered | References under a tile |
|---|---:|---:|---:|---:|
| 1col-1 | 0 → 176 | 0 → 7 / 7 | 0 → 2 | 0 → 7 |
| 1col-2 | 18 → 18 | 3 → 3 / 5 | 3 → 3 | 3 → 3 |
| 1col-3 | 166 → 282 | 0 → 1 / 1 | 0 → 1 | 0 → 1 |
| 1col-4 | 0 → 237 | 0 → 4 / 4 | 0 → 3 | 0 → 4 |
| 2up-1 (6IUPGATG) | 0 → 276 | 0 → 49 / 49 | 0 → 13 | 0 → 49 |
| 2up-2 | 53 → 53 | 4 → 4 / 5 | 3 → 3 | 4 → 4 |
| Control | 0 → 0 | 0 → 0 | 0 → 0 | 0 → 0 |
| **Pooled** | **237 → 1,042** | **7 → 68 / 71** | **6 → 25** | **7 → 68** |

- **1col-1.** The Notes subsections have title-only headings and restart their numbering. The old
  chapter matcher identified zero blocks and its single-sequence fallback kept a three-entry chain
  beginning at 10, which failed the requirement for a sequence starting near 1. The router now offers
  the visible numbers when assignment is unresolved. Pairing still needs evidence that ties a note to
  the right part of the book.
- **1col-4.** Standalone-folio parsing found just one body folio. Vision read the other folios together
  with their running titles. The page-range matcher now reads and checks those folios, and uses the
  actual Notes opener near the first range. The chapter fallback had rejected the title conflicts.
- **2up-1.** The page-range path could pair clicks but supplied no numbered targets to the V2 router.
  Each definition now offers eligible folios where a missing glyph could still be found. A repeated
  Notes opener, matching range headers and similar OCR text identify the duplicate section. The
  matcher uses the copy with more observed note starts for a single coherent reading order.
- **1col-3.** A full-width prose line referring to an earlier chapter split a valid chapter at page 231.
  Checking the surrounding line geometry kept the chapter together and routed the reference with label 9.

Planned tiles increased from 3,147 to 13,689 out of 19,567 all-page tiles. The no-notes control routed
zero pages and emitted zero links. The unchanged Vision glyphs produced 32/71 strict clicks after
reopening, up from 10/71. Wrong clicks fell from 25/35 to 9/41. In 6IUPGATG the strict score rose from
8/49 to 29/49. Eight clicks formerly counted as exact now go to the corresponding first line in
the other copy. With the previously frozen alternate-copy line map, the book scores 37/49 with zero
wrong, up from 31/49 with one wrong. Across the panel the same comparison is 33/71 → 40/71 with one
wrong click after the fix. In that residual case, Vision read the body glyph 3 as 8 and the matcher
sent it to the printed note 8. The wider route increases tile work if V2 inference is run.

## Post-fix frozen V2 targets replay (in progress: 5/7 books scored)

Rebuilt `note_link_vlm_replay` from `HEAD` (`de8af72e0`, including `ea017f92d` and S-281 verification) and
verified every frozen PDF, Vision evidence, reference (`3fb3abc3...`), model (`mlx-4bit-local`), and config
(`b0567d9c...`) SHA-256 digest. Reused cached tile replies from `eval-85f895b36/<KEY>/tiles/` and ran the
remaining 3,778 tiles for `2up-1 (6IUPGATG)` and 2,283 tiles for `1col-1 (ZPQRHR3N)` under `mac-heavy-lock.py`
(0 Colab CU, $0 API).

| Book | Arm | Exact | Sampled wrong | Duplicates | Lost fixed | Whole PDF links | Routed pages / tiles | Inference min | Peak GB |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 1col-1 | Fixed Vision | 0/7 | 0/0 | 0 | — | 0 | — | — | — |
| 1col-1 | V2 targets | 0/7 | 0/0 | 0 | 0 | 0 | 176 / 2,283 | 35.17 | 4.833 |
| 1col-2 | Fixed Vision | 0/5 | 1/1 | 0 | — | 2 | — | — | — |
| 1col-2 | V2 targets | 0/5 | 0/0 | 0 | 0 | 0 | 18 / 216 | 3.60 | 4.655 |
| 2up-1 (6IUPGATG) | Fixed Vision | 29/49 | 8/37 | 0 | — | 600 | — | — | — |
| 2up-1 (6IUPGATG) | V2 targets | 38/49 | 10/48 | 0 | 0 | 815 | 276 / 3,778 | 68.15 | 4.786 |
| 2up-2 | Fixed Vision | 2/5 | 0/2 | 0 | — | 22 | — | — | — |
| 2up-2 | V2 targets | 5/5 | 0/5 | 0 | 0 | 38 | 53 / 639 | 11.98 | 4.692 |
| Control | Fixed Vision | — | 0/0 | 0 | — | 0 | — | — | — |
| Control | V2 targets | — | 0/0 | 0 | 0 | 0 | 0 / 0 | 0.00 | 0.000 |

- **`2up-1 (6IUPGATG)` duplicate-scan sensitivity:** With the frozen alternate-copy line map, post-fix Fixed
  Vision scores **37/49 exact, 0/37 wrong** (8 alternate-copy clicks) and post-fix V2 targets scores
  **48/49 exact (97.96%), 0/48 wrong, 0 duplicates, 0 Vision links lost** (10 alternate-copy clicks; +11
  exact clicks over Fixed Vision, +215 whole-book links: 600 → 815).
- **`1col-1 (ZPQRHR3N)` localization vs. pairing:** V2 targets raised body-marker recall from `3/7` (Vision)
  to **`7/7` (`100%` label and center recall)** with `0` wrong links; `0/7` exact clicks reflects safe
  abstention because the title-only Notes subsections have `0` chapter-scoped definitions mapped.
- **Remaining post-fix V2 targets books (2/7):** `1col-4 (U7HX5RUZ)` (2,878 tiles missing) and `1col-3
  (4FY94YXY)` (3,767 of 3,895 tiles missing). Private resume dir:
  `~/Library/Caches/ArchiveSuiteRehearsal/W52.proc-note-link-def-and-router/numbered-endnotes/eval-post-ea017f92d/`.
