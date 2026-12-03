# W49.proc-note-links-whole-books — Whole-Book Footnote & Endnote Link Benchmark

Shipped `PrintedNoteLinks` (`ProcessorCore` + Apple Vision fast/accurate dual-pass) benchmarked across **5 complete development works (660 total PDF pages)** spanning same-page footnotes, backmatter endnotes, whole-book 400 pp monograph, 2-up facing-page 214 pp monograph, and a no-note author-date control. Independent ground truth frozen beforehand via `Gemini 4 Hydrogen (Low)` (`$0` Antigravity subscription). All holdout titles in `.maintenance/zotero-printed-note-holdouts.json` remain sealed.

## Accuracy & Coverage (on blind frozen pages)

| Work (layout) | Sampled / Total pp | 1-col pp | GT markers | Marker recall | Correct links | Link coverage | Wrong links | Missed links | Whole-book links |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1-col footnotes (`54JDZGRD`) | 14 / 14 | 14 | 13 | 0.0% | 0 | 0.0% | 0 | 13 | 0 |
| 1-col endnotes (`SPCEX6ZG`) | 19 / 19 | 19 | 45 | 42.2% | 0 | 0.0% | 0 | 45 | 0 |
| whole-book footnotes (`4U98S3TL`) | 20 / 400 | 386 | 42 | 35.7% | 7 | 16.7% | 0 | 35 | 173 |
| 2-up endnotes (`B78DWR9G`) | 15 / 214 | 31 | 39 | 30.8% | 0 | 0.0% | 0 | 39 | 0 |
| no-note control (`UBSMGH6J`) | 13 / 13 | 5 | 5 | 40.0% | 0 | 0.0% | 1 | 5 | 1 |
| **Pooled** | **81 / 660** | — | **144** | **33.3%** | **7** | **4.9%** | **1** | **137** | **174** |

## Wall-Clock & Peak RAM Cost (whole-book runs, Apple Silicon)

| Work (layout) | Pages | Total wall (s) | Mean ms/page | Median ms/page | `find(in:)` ms | Peak RSS (MB) |
|---|---:|---:|---:|---:|---:|---:|
| 1-col footnotes (`54JDZGRD`) | 14 | 44.53 | 3180.0 | 438.3 | 1.0 | 263.0 |
| 1-col endnotes (`SPCEX6ZG`) | 19 | 28.38 | 1492.1 | 314.6 | 21.2 | 348.3 |
| whole-book footnotes (`4U98S3TL`) | 400 | 129.89 | 323.8 | 272.4 | 269.5 | 557.4 |
| 2-up endnotes (`B78DWR9G`) | 214 | 108.85 | 508.0 | 479.5 | 35.5 | 823.0 |
| no-note control (`UBSMGH6J`) | 13 | 5.88 | 451.0 | 456.7 | 15.7 | 242.6 |

## Bottleneck & Seed Diagnostic Summary

- **Seed diagnostic (`zotero-note-link-claude-truth-v1`):** 43 frozen windows (`95` ground-truth markers; Codex draft matched `91/93` prior to adoption, all holdouts sealed).
- **Whole-book failure-mode breakdown (660 total pages, 174 links produced, only 1 wrong link on 81 blind pages):**
  1. **Small-marker Vision `.fast` miss (`54JDZGRD`, 14 pp):** `0` body markers detected (`7` raised labels, `0` rules, `0` links) — small raised digits on crowded scans fail the Vision `.fast` character-box / `0.65 * line.height` filter.
  2. **Backmatter endnotes opener/anchor miss (`SPCEX6ZG`, 19 pp):** `20` body markers detected (`42.2%` recall), `0` links — `endnotes(in:)` failed to match the Notes opener or numbered anchors.
  3. **Combined marker + footnote-block loss (`4U98S3TL`, 400 pp):** `408` body markers detected across 400 pages (`35.7%` recall on sampled pages), `173` links produced (`16.7%` coverage, `0` wrong links) — roughly 64% lost at marker detection and 58% of detected markers lost at footnote-block/anchor matching.
  4. **2-up facing-page rejection (`B78DWR9G`, 214 pp):** `265` markers detected (`30.8%` recall), `183/214` pages rejected by `isSingleColumn == false`, `0` links — 2-up spreads need left/right half splitting before single-column linking and endnote-opener detection.
  5. **Processing cost profile:** Dual-pass Vision OCR (`PrintedNoteLinks.read` at 300 DPI / 3,600 px) is **>99.7% of wall time** (`272–480 ms/page` median, `129.9 s` for a 400-page monograph, `557–823 MB` peak RSS); `PrintedNoteLinks.find(in:)` itself takes only `1–270 ms` per whole book.
