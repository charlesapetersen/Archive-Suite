# W49.note-link-processing-cost — Before / After Processing Cost Benchmark

## Earlier detector timing

The earlier Apple Silicon benchmark used the same five development works
(660 scanned pages). Its 3.69× figure compares the cached single-page
detector column with the original dual-Vision-pass column. The table
records the historical 220 DPI / 2,600 px experiment. The current app
caps each note-link raster at 280 DPI and a 3,200 px long edge.

- **Before** used a 300 DPI / 3,600 px raster cap with standalone accurate
  and fast Vision passes.
- **After** added the output switch and page-kind gate. When Vision's
  positioned lines were available the detector could skip its accurate pass.

| Work (layout) | Pages | Before wall (s) | After cold 220 DPI (s) | After cached-lines 220 DPI (s) | Speedup (cached vs before) | Before RSS (MB) | After cached RSS (MB) |
|---|---:|---:|---:|---:|---:|---:|---:|
| 1-col footnotes (`54JDZGRD`) | 14 | 44.53 | 45.90 | 4.85 | **9.18x** | 263.0 | 159.1 |
| 1-col endnotes (`SPCEX6ZG`) | 19 | 28.38 | 11.43 | 2.62 | **10.83x** | 348.3 | 95.2 |
| whole-book footnotes (`4U98S3TL`) | 400 | 129.89 | 158.67 | 37.97 | **3.42x** | 557.4 | 751.8 |
| 2-up endnotes (`B78DWR9G`) | 214 | 108.85 | 100.57 | 38.32 | **2.84x** | 823.0 | 268.9 |
| no-note control (`UBSMGH6J`) | 13 | 5.88 | 5.76 | 2.27 | **2.59x** | 242.6 | 152.5 |
| **Total (660 pp)** | **660** | **317.53** | **322.33** | **86.03** | **3.69x** | **823.0 max** | **751.8 max** |

A disabled switch bypasses the note-link pass. Known handwritten scans, photographs and container labels skip note-link rasterization and recognition.
