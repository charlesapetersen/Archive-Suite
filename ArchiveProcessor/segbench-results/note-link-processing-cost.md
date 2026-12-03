# W49.note-link-processing-cost — Before / After Processing Cost Benchmark

Measured across the same 5 complete development works (660 total PDF pages) on Apple Silicon:
- **Before (shipped):** `300 DPI / 3,600 px` rasterization + standalone dual-pass Vision (`.accurate` + `.fast`), no page-kind gate, no Settings toggle.
- **After (`W49.note-link-processing-cost`):** `220 DPI / 2,600 px` rasterization (~48% fewer pixels), `PrintedNoteLinks.eligible(pageKind:)` gate (skips `.handwritten`, `.photograph`, box/folder labels -> **0 ms, 0 MB**), `SettingsKey.linkPrintedNotes` toggle on Output tab, and `cachedLines` reuse from `TextLayer.Lines` (skips redundant `.accurate` Vision pass).

| Work (layout) | Pages | Before wall (s) | After cold 220 DPI (s) | After cached-lines 220 DPI (s) | Speedup (cached vs before) | Before RSS (MB) | After cached RSS (MB) |
|---|---:|---:|---:|---:|---:|---:|---:|
| 1-col footnotes (`54JDZGRD`) | 14 | 44.53 | 45.90 | 4.85 | **9.18x** | 263.0 | 159.1 |
| 1-col endnotes (`SPCEX6ZG`) | 19 | 28.38 | 11.43 | 2.62 | **10.83x** | 348.3 | 95.2 |
| whole-book footnotes (`4U98S3TL`) | 400 | 129.89 | 158.67 | 37.97 | **3.42x** | 557.4 | 751.8 |
| 2-up endnotes (`B78DWR9G`) | 214 | 108.85 | 100.57 | 38.32 | **2.84x** | 823.0 | 268.9 |
| no-note control (`UBSMGH6J`) | 13 | 5.88 | 5.76 | 2.27 | **2.59x** | 242.6 | 152.5 |
| **Total (660 pp)** | **660** | **317.53** | **322.33** | **86.03** | **3.69x** | **823.0 max** | **751.8 max** |

- **Handwritten / photograph / container / toggle-off pages:** **0.00 s**, **0.0 MB** (bypassed before any rasterization or Vision call).
