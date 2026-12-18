# VisionOCRKit

Vision OCR's reading engine as a Swift package: recognition with Apple Vision, the page-kind detector, the
flattener and its compression, JBIG2, the searchable-PDF writer, the local-model runtime, the model downloads and
the memory guard. Moved here from `~/Claude/vision-ocr` (release 1.16.0) with its history, as Stage 1 of
[`execution-plans/integration/00-plan.md`](../../execution-plans/integration/00-plan.md). Vision OCR's own
measurement records, bug register and planning documents stay in that repository.

| Path | What it is |
|---|---|
| `Sources/VisionOCRKit/` | The library target; `Resources/read-model.py` is the local-model reader script |
| `Sources/VisionOCRKit/HandPlacer.swift` | The hand placer (W42.int-s5-hands): `Resources/place-hands.py` (kraken blla lines, McCATMuS CTC alignment) run in its own download, `ModelDownloads.Item.hands`, which `ops/make-hands-runtime.sh` builds |
| `Sources/VisionOCRKit/PageReader.swift` | The `PageReader` protocol every reader of a page sits behind (W42.int-s2); Archive Processor's clients conform in its `OCR/PageReaders.swift` |
| `Helper/` | `visionocr-recognise`, the executable product that runs Vision in more processes |
| `Tests/main.swift` | The standalone regression checks, built by `run_tests.sh` |
| `PackageTests/` | Runs the standalone regression checks with the SwiftPM-built helper |
| `App/` | The standalone app's screens, batch model, report, updater, and download and timing controls |
| `Tools/` | Vision OCR's scorers, probes and harnesses (`ux-regression.sh`) |

Build and test (both take the heavy lock; the suite runs Vision and the flattener):

```bash
python3 ops/autonomous/heavy-run.py run -- swift build -c release --package-path packages/VisionOCRKit
./test-smoke.sh visionocrkit
```

Build the optional measurement tools from the suite root:

```bash
packages/VisionOCRKit/Tools/build-tool.sh visionocr-pdf
packages/VisionOCRKit/Tools/build-tool.sh visionocr-gate
```

`visionocr-pdf <out-dir> <file>...` (`Tools/pdf/`) makes Vision OCR 1.16.0's searchable PDF of each file with its defaults, headless, and prints bytes and seconds: the size baseline for Archive Processor's output (W42.int-s5, `ArchiveProcessor/scripts/measure-output.sh`). With `VISIONOCR_PDF_NEWSPAPER=<reader>` (`paddleocr-vl`, `falcon-ocr`, `vision`) it reads newspaper pages in the regions arrangement, as the accurate mode does (W42.c41-newspaper-scans).

`CompressedPage.write(image:lines:ink:pageSize:photographed:to:)` writes one compressed searchable page with the host's own
`TextLayer.Lines`, without recognising text. It uses the engine's shipped defaults and the JBIG2/MRC route;
`ink` supplies the actual text locations when the layer's lines are unplaced; `photographed` says the image is a camera's
photo (the PNG it hands the engine has no tags), so it keeps the photo's stroke weight as a camera-tagged file does
(`CompressedPage.isCameraPhoto(_:)` reads a file's tags; W42.stroke-weight-processor). Call it off the main thread.
`CompressedPage.missingTools` names absent `jbig2`/`qpdf` executables, found in the host's Resources, standard
Homebrew/MacPorts locations, then the login PATH. The caller supplies those tools and finishes PDF/A metadata;
copy the resulting PDF streams when finishing or merging, since drawing through Quartz undoes compression.

`CompressedDocument.write(file:output:rebuild:rebuildMode:password:options:control:useHelper:lines:inkBoxes:textPages:textPageReader:progress:)`
is the whole-document route (W52.proc-pdf-kit-surface): one PDF or image in, one compressed searchable PDF out, by the
engine's own pipeline — born-digital pages copied through (C29), a scan's own JBIG2 streams kept (C37), the outline,
crop boxes, page labels and title carried; no PDF/A metadata. Settings are the caller's `Prefs.Snapshot` from
`Prefs.Snapshot.defaults` (no saved preferences are read; `Prefs.Preset.values` gives a preset as values). With `lines`
(normalised to `CompressedDocument.renderPage(_:rebuild:)`'s image) nothing is recognised, a page without lines gets an
empty layer, and `textPages` add handwritten readings on pages of their own. It refuses to write over its input, replaces
an existing `output` atomically, publishes nothing on failure or `RunControl.cancel()`, and returns the outcome, the
engine's notes and the before/after bytes. `extractText(from:to:format:…)` writes Vision OCR's `.txt`/`.json`/`.jsonl`;
`hasEmbeddedText(in:)`, `digitalPageRoutes(in:)` and `isHelperAvailable` answer the batch's questions before a run.

The OCR layer uses an embedded fixed-pitch CID font. `SearchableWriter` fits horizontal runs with PDF `Tz`,
keeps 0.40 horizontally scaled ems clear before a same-line neighbour, and maps each grapheme to its UTF-16
sequence through `ToUnicode`. Quartz supplies the visible layer. The writer adds OCR streams to the fresh Quartz
PDF, preserving its existing streams and metadata. Use object-level copying when merging files that already
carry this layer. CoreText supplies visual order and proportional advances for Arabic-script, Hebrew,
CJK and Devanagari horizontal runs. Tall CJK columns use a top-to-bottom text matrix and are written
from right to left. OCR line boxes set the size and position of the layer in either direction.

The page-kind detector, text-layer reader, compression and timing runs start from `Prefs.Snapshot.defaults`,
the same typed defaults used by preferences registration. Taking that snapshot reads no saved preferences and
changes neither persistent preferences nor the process's registration domain. A timing leg changes only its
reader choices and memory cap in its own copy.

SwiftPM builds the library and recognition helper in Swift 6. The standalone app, its optimized checks and
its measurement tools share the engine source and use the standalone `swiftc` build. The checks and gate
exercise the app's batch behavior, and the PDF tool measures the same writer that Processor uses.
`run_tests.sh` documents why the regression checks need optimization.

`NewspaperLayout` (W46.layout-newspapers) exposes checked PP-DocLayoutV3 downloads and an offline, memory-guarded
region detector using the existing shared runtime. It keeps all labels and the detector's native order. The
Processor owns the kind gate, crops, fill and fallback. Its public model pin has the same 857 tensors as the
measured lab copy. `PageReaderInput.costScale` keeps the estimator's area fraction separate from the encoder's
linear dimension scale. No corpus or settings are changed by detection.

`ScanNewspaperLayout` (W47.wh-yolo-scans) is the scanned-newspaper alternative: newspaper-ocr 0.11.0's DocLayout-YOLO
route, which W46.ocr-regions measured on the 15 L9 scans. Its imgsz1280-2501 checkpoint (AGPL-3.0) is converted to Core
ML (`ops/convert-scan-layout.py`, built and archived by `ops/make-scan-newspaper-layout.sh`) and fetched as
`doclayout-yolo-1280.tgz`, never bundled; the library's LayoutProcessor (MIT) is vendored unchanged as
`Resources/npo_layout.py` and runs in the shared runtime with the bench arm's region filter (`order-scan-newspaper.py`).
`ArchiveProcessor/scripts/segbench/scan_layout_parity.sh` checks it against the route itself in PyTorch: the same region
list on 15 of 15 pages.
