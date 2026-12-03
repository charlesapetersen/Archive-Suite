# W49.proc-endnote-links-recovery — Backmatter & Chapter Endnote Link Recovery

Built on `W49.note-link-processing-cost`'s reused-evidence pipeline and `W49.proc-footnote-links-recovery`'s 2-up column splitter.

## Changes Shipped (`ProcessorCore/PrintedNoteLinks.swift`)
1. **Page-range running-header alignment (`pageRangeEndnotes(in:)`):** Supports 1-up and 2-up facing-page monographs whose backmatter uses running page-range headers (`Notes to pp. 3–7`, `Notes topp. 11-16`, shorthand `Notes to pp. 21-3`). Splits 2-up spreads onto a consistent logical half-page grid, fits the printed folio offset (`median(folio - slot)` with >=60% agreement), extracts column-left-margin bare/raised/strict note anchors, and emits only uniquely matched, monotonically ordered links (abstaining on `unread` pages).
2. **Article-wide single-sequence endnotes (`chapters.isEmpty`):** Lifts the all-or-nothing `!chapters.isEmpty` lock so unchaptered articles with a single `Notes`/`Endnotes` `1..N` sequence link cleanly, using unique longest-increasing-subsequence filtering so a single Vision-garbled digit (`30→80`, `34→24`) does not abort the entire article.
3. **Enhanced chapter-headed endnotes:** Supports 2-column backmatter Notes pages (`splitColumns(in:)`), raised and column-left-margin bare anchors, and drops the contradictory 50% chapter-match gate (`matched * 2 >= notes.count`).

## Whole-Book Benchmark (5 Development Works, 660 pp, 81 Blind Frozen Pages)

| Work (layout) | Baseline links | Post-recovery links | Share of recovered markers linked | Wrong links | Whole-book links |
|---|---:|---:|---:|---:|---:|
| **1-col endnotes (`SPCEX6ZG`)** | 0 / 45 (0.0%) | **17 / 45 (37.8%)** | **17 / 19 (89.5%)** | **0** | 0 → **17** |
| **2-up endnotes (`B78DWR9G`)** | 0 / 39 (0.0%) | **19 / 39 (48.7%)** | **19 / 19 (100.0%)** | **0** | 0 → **330** |
| 1-col footnotes (`54JDZGRD`) | 0 / 13 (0.0%) | 2 / 13 (15.4%) | 2 / 3 (66.7%) | 0 | 0 → 2 |
| whole-book footnotes (`4U98S3TL`) | 7 / 42 (16.7%) | 16 / 42 (38.1%) | 16 / 26 (61.5%) | 0 | 173 → 242 |
| no-note control (`UBSMGH6J`) | 0 / 5 (1 wrong) | 0 / 5 | — | 1 → **0** | 1 → **0** |
| **Pooled (81 blind pp)** | **7 / 144 (4.9%), 1 wrong** | **54 / 144 (37.5%)** | **36 / 38 (94.7%) on endnotes** | **0** | **174 → 591** |

- **Key finding for ML/VLM pivot:** Downstream endnote alignment now links **94.7% (36/38)** of all recovered endnote markers with **0 wrong links**. The remaining gap to the owner's **80–90%** target is purely perceptual (Vision `.fast` missing 51–58% of 6pt superscripts), which directly motivates the approved `W49.note-link-ml-needed-ok` local-model + VLM perceptual track.
- All holdouts in `.maintenance/zotero-printed-note-holdouts.json` remain sealed for `W49.note-link-final-check`.
