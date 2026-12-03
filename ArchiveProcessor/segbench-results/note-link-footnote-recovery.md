# W49.proc-footnote-links-recovery — Same-Page Footnote Link Recovery

Built on `W49.note-link-processing-cost`'s reused-evidence pipeline and guided by `W49.note-link-bottlenecks`.

## Changes Shipped
1. **Standalone mini-observation superscript recovery (`ArchiveProcessor/OCR/PrintedNoteLinks.swift`):** Vision `.fast` isolates tiny 6pt superscripts into their own observation (`h/obs == 1.0`, empty prefix). Matched solo observations against the enclosing `.accurate` line (`box.height <= 0.62 * hostLine.height`, upper 72% of line, `confidence >= 0.30` / `0.50` for `"11"` to reject double-quote hallucinations), distinguishing left-margin `leading` labels from mid-/end-of-line `body` markers.
2. **Prefix & symbol filter relaxation:** Relaxed host-word length from `>= 4` to `>= 2` letters, enabled post-number superscripts (`1914⁶`) when strictly raised, relaxed Unicode superscript and title symbol (`*`, `†`, `‡`, `§`) vertical bounds, and tuned rasterization cap to `280 DPI / 3,200 px` (preserving `<300 MB` peak RSS).
3. **2-column / 2-up gutter splitting (`ProcessorCore/PrintedNoteLinks.swift`):** Added `PrintedNoteLinks.splitColumns(in:)` so 2-column and 2-up facing-page scans link each column independently instead of aborting on `isSingleColumn == false`.
4. **Footnote block & bare-anchor recovery:** Allowed single-footnote ruled pages (`labels.count >= 1`), relaxed unruled footnote start from `y >= 0.55` to `y >= 0.30` (rules from `0.25`), supported unnumbered continued footnotes below a gap/rule, and added body-label-scoped bare-anchor fallback (`1 Text`, `*Text`) that prevents wrapped numeric lines (`2 vols.`) from breaking `orderedUnique`.

## Whole-Book Benchmark (5 Development Works, 660 pp, 81 Blind Frozen Pages)

| Work (layout) | Baseline marker recall | Recovery marker recall | Baseline correct links | Recovery correct links | Wrong links | Whole-book links | Peak RSS (MB) |
|---|---:|---:|---:|---:|---:|---:|---:|
| 1-col footnotes (`54JDZGRD`) | 0.0% | **23.1%** | 0 / 13 (0.0%) | **2 / 13 (15.4%)** | **0** | 0 → **2** | 164.5 |
| whole-book footnotes (`4U98S3TL`) | 35.7% | **61.9%** | 7 / 42 (16.7%) | **16 / 42 (38.1%)** | **0** | 173 → **242** | 155.4 |
| 1-col endnotes (`SPCEX6ZG`) | 42.2% | 42.2% | 0 / 45 | 0 / 45 *(endnotes next)* | 0 | 0 | 161.7 |
| 2-up endnotes (`B78DWR9G`) | 30.8% | **48.7%** | 0 / 39 | 0 / 39 *(endnotes next)* | 0 | 0 | 295.3 |
| no-note control (`UBSMGH6J`) | 40.0% | 40.0% | 0 / 5 | 0 / 5 | 1 → **0** | 1 → **0** | 190.8 |
| **Footnote works (`54JDZGRD` + `4U98S3TL`)** | **27.3%** | **52.7%** | **7 / 55 (12.7%)** | **18 / 55 (32.7%)** | **0** | **173 → 244** | **≤164.5** |

- **2.57x** footnote link coverage on blind frozen pages (`12.7% → 32.7%`), **0 wrong links** across all 81 blind pages (control wrong link eliminated `1 → 0`), and peak RSS kept at **155–295 MB**.
- All holdouts in `.maintenance/zotero-printed-note-holdouts.json` remain sealed for `W49.note-link-final-check`.
