# W49.proc-endnote-neon-fixes — Backmatter Endnote Linker P0+P1+P2 Results (2026-12-03)

## Summary

Implemented the ranked P0 + P1 + P2 backmatter endnote architecture fixes from the `Gemini 4 Neon (High)` audit in [PrintedNoteLinks.swift](../../ProcessorCore/Sources/ProcessorCore/PrintedNoteLinks.swift), verified against the expanded `PrintedNoteLinksTests` suite (8/8 passing) and the 5-work dev benchmark replayed with `Qwen2.5-VL-3B-Instruct` LoRA-400 markers.

## Key Changes

- **P0 (Midpoint cutoff, uniform logical splitting, intra-section LIS, scoped `unread`):**
  - Replaced `pages.count / 2` and `logical.count / 2` with `pages.count / 4` and `logical.count / 5` so books whose Notes begin before 50% of pages (or diagnostic subsets) no longer lose the front of their Notes.
  - Added unified `splitLogicalPages(in:)` with reading-order marker sorting and `splitColumnsSafe(in:)` fallback (never discarding already-collected blocks on a 3-col Index page).
  - Replaced all-or-nothing `orderedUnique` / `monotonic` / `strict.count >= 2` gates with `longestIncreasingSites`, `longestIncreasingByOrdinal`, section-level bare-vs-strict anchor style voting, relaxed `anchor()` separators (`18.SE`, `18: Smith`), `55%` chapter match gate, and frontmatter-safe `unread` scoping.
- **P1 (Opener ranker, generalized `SectionKey` + Run-DP chapter aligner, hardened `pageRangeEndnotes`):**
  - Replaced `openers.count == 1` with `findBackmatterOpener` filtering repeating running headers (`"NOTES"` at `y < 0.12`), expanding opener/stop-section vocabularies, and stripping merged folios.
  - Replaced strict `chapters.map(\.number) == blocks.map(\.chapter)` with generalized `SectionKey` (`Chapter`/`Ch.`/`Chap.`/`Chapitre`/`Kapitel`, `Introduction`/`Prologue`/`Conclusion`/`Epilogue`/`Afterword`, `Appendix A/1`, bare `1`/`I`/`ONE` + large title, title-only chapters via running-header clustering), continuous book-wide numbering fallback, and `O(M*K)` Needleman-Wunsch Run-DP alignment (preserving the contrary-chapter-title refusal guardrail).
  - Hardened `pageRangeEndnotes` with per-page `pageFolio(in:)` + local piecewise fallback, substring `notesPageRange` with OCR `O->0` tolerance, interpolation of missing/garbled running headers, 2-col backmatter splitting on 1-up books, `±1` folio slack, and monotonic ordinal disambiguation.
- **P2 (Deterministic missing-anchor gap interpolation):**
  - Added `interpolateMissingAnchors(in:bodyLabels:)` to synthesize a single OCR-dropped anchor `k` between `k-1` and `k+1` in the same column when body markers explicitly carry `k`.

## Dev-Set Replay (`Qwen2.5-VL-3B-Instruct` LoRA-400)

| Work | Layout | GT | Recall | Links (Before) | Links (After) | Wrong |
|---|---|---:|---:|---:|---:|---:|
| `SPCEX6ZG` | 1-col endnotes | 45 | 44/45 (97.8%) | 43/45 (95.6%) | **44/45 (97.8%)** | 0 |
| `B78DWR9G` | 2-up endnotes | 39 | 39/39 (100.0%) | 30/39 (76.9%) | **38/39 (97.4%)** | 0 |
| `54JDZGRD` | 1-col footnotes | 13 | 13/13 (100.0%) | 8/13 (61.5%) | 8/13 (61.5%) | 0 |
| `4U98S3TL` | whole-book footnotes | 42 | 42/42 (100.0%) | 21/42 (50.0%) | 21/42 (50.0%) | 0 |
| `UBSMGH6J` | no-note control | 5 | 5/5 (100.0%) | 2/5 (40.0%) | 2/5 (40.0%) | 0 |
| **Backmatter Endnotes** | **2 works** | **84** | **83/84 (98.8%)** | **73/84 (86.9%)** | **82/84 (97.6%)** | **0** |
| **Pooled** | **5 works** | **144** | **143/144 (99.3%)** | **104/144 (72.2%)** | **113/144 (78.5%)** | **0** |

## Verification

- `PrintedNoteLinksTests`: 8/8 passing (including new matrix covering running `"NOTES"` headers, skipped 0-note chapter, `Introduction` + bare `"1"` + `Appendix A`, continuous numbering, plate-shifted folios, garbled/missing running-header interpolation, gap interpolation, and unread cover page).
- `ArchiveProcessor/scripts/test-text-layer.sh` + veraPDF PDF/A-2b validation.
