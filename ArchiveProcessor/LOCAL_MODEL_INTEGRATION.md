# Local and specialist models across the Processor pipeline

Design proposal · W52.proc-specialist-local-models-plan · December 16, 2026

Start with a bundled printed-text reader and orientation evidence that works before a large model loads.
Evaluate PaddleOCR-VL-1.8 as a downloadable compact reader, and add structured extraction and script specialists
only where a matched test shows a benefit. A user on a small Mac could search a fresh batch without downloading
weights, then reread a difficult page with a model they chose and installed. A user transcribing handwritten
letters or multilingual volumes could keep a stronger reader as their default.

The [96-page and 12-page Mac results](segbench-results/indra-bhl-compact-20261216.md) screen candidates. The
[2,165-page BHL comparison](segbench-results/external-benchmark-survey.md#december-16-2026--compact-bhl-ocr-routes)
measures six historical books and separates reading CER (normalized character error) from diplomatic CER
(preserving distinctions such as long s and ligatures). Their numbers answer different questions. Tiny delivered
text on 96/96 with 78.82% normalized edit similarity (NES) at 0.165 s median, versus 84.76% at 0.239 s for full
Indra on those same pages. In the much smaller 12-page pilot Paddle 1.8 led at 85.77% NES and 4.40 s. MiniCPM
reached 84.92% at 9.00 s and Granite 82.89% at 13.84 s. Those measurements do not establish a default switch or
structural accuracy. BHL's sparse-page errors and OvisOCR2's two loops in twelve local attempts make added text
and failures part of every acceptance test.

## 1. Orientation and skew before OCR

Reuse [the rotation rules](macOS/Sources/ArchiveProcessor/OCR/RotationDetector.swift) and the
[batch pre-pass](macOS/Sources/ArchiveProcessor/OCR/OCRProcessor+OCR.swift) that already prepares local
rotations before managed model residency. Pilot Tiny `orient.onnx` as a second signal only when existing signals
disagree, under the existing rotation-tiebreaker item (W50.beta2-proc-r5-rotation-tiebreaker). Compare full
Indra's classifier as a separate research arm. Keep the existing choice and review when the new signal abstains
or disagrees. In the held-out rotation test, Tiny at the upstream threshold had six confident errors, one
unnecessary upright turn and 156 abstentions across 476 trials. Full Indra had ten confident errors, two
unnecessary upright turns and 131 abstentions. The six-photo LBJ folder sample had zero confident errors and
mostly abstentions. Require calibration on archive photos, low-text/blank inputs, folder tabs, spreads, vertical
text, and manual overrides. Count unnecessary upright turns and erroneous suppressions of Rotation Review
separately from the number of reviews saved.

Separate the quarter-turn decision from deskew. Indra's downstream geometry code estimates fine skew. The
`orient.onnx` graph supplies orientation classes, including a vertical-text class, with no skew angle. Measure
deskew independently with angle residual and its effect on text, boxes and crop loss. A disagreement, vertical
class, ambiguous border or low-text page should preserve source geometry for routing or review. Normalize EXIF
once, apply turns/deskew to derived images, and map back to source coordinates for overlays. Review and user
turns invalidate dependent crops, text and geometry. A second reader must receive the agreed pixels without
silently turning them again.
[Indra CPU pipeline and Tiny model files](https://huggingface.co/datalab-to/indra-tiny).

## 2. Script and page-kind routing

[PageKindRouting](macOS/Sources/ArchiveProcessor/OCR/PageKindRouting.swift) already honors user overrides and
treats confident handwriting or mixed pages differently from typed/print pages. The current page-kind confidence
is a separate signal from script and is documented as lacking held-out calibration. Add a shadow pre-pass that
emits script probabilities, script coverage by region, vertical/RTL evidence, and page-kind hints from line
density, layout and existing classification. Classify script, language, print/handwriting mix, and layout
independently. A Latin title on a Japanese page should not send the rest of the page to a Latin reader. Require
an installed pack and corroborating region or collection evidence before a language-specific automatic route.
Unknown, unsupported, mixed or weak classifications retain the run's reader. An explicit per-page or batch
choice takes precedence. Report route confusion, coverage at each threshold, and misroute cost separately from
the accuracy of a model fed the correct crops.

Full Indra has `script.onnx` and routes among recognizers internally. Tiny's six graphs have no `script.onnx`
and its character inventory cannot establish non-Latin script from a failed read. Evaluate full Indra's
classifier using independently labelled lines/regions, alongside existing PageKindClassifier, the current
vertical CJK warning and a cheap geometry/text-based control. Keep the full classifier in the separate full
Indra research or licensed pack. Run routing in shadow first, recording what it would choose while the current
reader still reads each page. Then enable it only for demonstrated strata. Preserve logical Unicode order and
original orthography through routing and evaluation.
[Full Indra model files](https://huggingface.co/datalab-to/indra-ocr/tree/a04fa100e778192aa54d040a983983c6d3ee4ce5).

## 3. Layout, multi-column splitting and reading order

Use the existing [newspaper geometry](../packages/VisionOCRKit/Sources/VisionOCRKit/NewspaperLayout.swift) and
OCR region path as the baseline. The [photo-newspaper report](segbench-results/layout-photo-newspapers.md) shows
large gains on selected clippings but sparse automatic routing. On identical images, compare line detection,
block and column detection, line assignment, and region order independently. Start with Tiny or full Indra `det`
+ `order` as an inexpensive candidate combining detected lines, block labels and order. Cross it with the
existing sort and PP-DocLayoutV3. Include PP-DocLayoutV4 plus Paddle 1.8, IBM Granite V2 DocLang, and MiniCPM
SDK layout plus recognition as complete contenders. Also run a fixed-crop arm with each recognizer and a
whole-page control. The local Paddle and MiniCPM pilot used whole pages. Their vendor layout pipelines require
separate Mac deployment and quality checks.

Score region recall/precision, duplicate and omitted text, reading order (pairwise precedence or edit distance),
and text fidelity within regions. Include facing pages, newspaper article continuation, captions, images,
multi-column notes, marginalia, RTL/vertical columns, narrow clippings and sparse/blank scans. If region
coverage or order fails, fall back to a whole-page read or review. Only use clipping proposals with known page
ownership and coordinate transforms. Apply verified ordering to the derived text and overlays while preserving
original page order.
[Layout/order controls](segbench-results/layout-order.md) ·
[Crop pilot](segbench-results/bench-corpus/paddleocr-newspaper-crop-pilot.md) ·
[Paddle 1.8 pipeline](https://huggingface.co/PaddlePaddle/PaddleOCR-VL-1.8) ·
[Granite V2 MLX](https://huggingface.co/ibm-granite/granite-docling-v2-2b-mlx) ·
[MiniCPM SDK](https://github.com/OpenBMB/MiniCPM-OCR).

## 4. Tables, forms and formula regions

After a table region is identified, evaluate Tiny and full `tsr_split.onnx` for row/column separators and
`tsr_rel.onnx` for cell relationships and spans. Keep geometry and per-cell OCR separate so the same crop set
can be read by a handwriting or language specialist. Compare Granite DocLang via the pinned Docling Core
converter, Paddle's table mode as a region arm, MiniCPM's structured SDK arm, and plain OCR text as the control.
Preserve `rowspan`/`colspan`, headers, empty cells and raw transcriptions. Validate shape, bounds, span
ownership and coverage before using structured output. A failed or low-confidence structure leaves the normal
page text and an optional review cue. For dense or nested borderless registers, start as explicit extraction.

Use a typed in-memory structure with cells, normalized boxes, logical order and provenance. Render sanitized
table markup only for a preview or export, with no executable HTML. If a later implementation changes durable
PDF output or a cross-app contract, update the corresponding specification and run Tier-2 verification. Score
cell detection/association, tree-edit similarity for structure (TEDS-S) and with text (TEDS), exact
header/merged-cell accuracy, and diplomatic text on lined, borderless and handwritten ledgers. Pilot full
Indra's math reader, Granite and Paddle formula modes on known formula regions, measuring symbol fidelity and
markup validity while retaining source images and normal text if validation fails. Tiny has no math reader.
[Existing table-region comparison](segbench-results/bench-corpus/regions-20261021-tables.md) ·
[Photo tables](segbench-results/layout-photo-tables.md).

## 5. Bundled zero-download OCR and fast indexing

Prototype a signed local adapter using the pinned Apache-2.0 Tiny pack and CPU ONNX Runtime on macOS. Prefer a
thin native preprocessing/inference adapter against the ORT C API and a mechanically verified translation of the
reference preprocessing and decoding. Benchmark a signed, app-owned helper with an isolated process as the
alternative if native integration increases crash or cancellation risk. Use Python Indra as the parity oracle
and as a managed opt-in development path. First launch offline requires a self-contained runtime. Consider
bundled Python if its package and installed size compete with the native option. Test INT4 operator support and
output parity before considering Core ML conversion or the ONNX Core ML execution provider for acceleration.
Tiny's advertised 975 KB is weights only. Include runtime, model metadata, architecture slices, signatures and
notices in package and installed-byte measurements. Upstream lists Apple silicon and ONNX Runtime 1.19 or later
as its tested Mac combination and runtime floor. Test each advertised Mac architecture separately.
[Tiny checkpoint](https://huggingface.co/datalab-to/indra-tiny/tree/3ad0f39b22b21028792139f257a80986b51ea51b) ·
[ONNX Runtime install](https://onnxruntime.ai/docs/install/) ·
[Core ML execution provider](https://onnxruntime.ai/docs/execution-providers/CoreML-ExecutionProvider.html).

Expose an offline printed-text choice immediately on a clean supported Mac after the parity and package gates.
For a usable digital text layer, use the existing text-layer path and its checks. For printed Latin images, use
Tiny for an explicit low-footprint first pass or for quick indexing with provenance and incomplete-coverage
cues. Evaluate tiny label crops ahead of the current
[container label reader](macOS/Sources/ArchiveProcessor/Capture/ContainerLabelGemma.swift) and early label
reuse. Cache an exact, validated high-confidence label candidate with a crop/image/rotation key. A box/folder
label and the document beside it can face different ways. Score exact identifiers, transpositions, wrong-region
reads and when the fallback fires. Keep existing label review and semantic extraction for names/date/collection
fields. Never turn tentative text into an automatic tag, filing decision or evidence that there is no text.
Low-RAM users get bounded CPU work and a reviewable partial outcome when no better reader is installed.
LiteParse + OCRia-nano-1 and Tesseract are controls for first-pass search and geometry. Compare time to a usable
search hit while auditing their separate packaging costs and terms.

## 6. Primary OCR, fallback, cascade, Retry and Improve OCR

Reuse [ManagedLocalOCR](macOS/Sources/ArchiveProcessor/LocalModels/ManagedLocalOCR.swift),
[LocalModelRoute](macOS/Sources/ArchiveProcessor/Models/LocalModelRoute.swift), and the
[supervisor](macOS/Sources/ArchiveProcessor/LocalModels/LocalModelSupervisor.swift). The current managed
automatic choices are Qwen3.5 9B, Qwen3-VL 8B and LightOnOCR-3 4B. OvisOCR3 is already an individual-photo
option. Paddle 1.6 is a benchmark comparator, so a 1.8 upgrade means qualifying a new compact managed route.
Keep the current defaults until the compact path earns its place.

| User action or condition | Proposed local behavior |
|---|---|
| Start a fresh run | Respect the chosen reader. Offer Tiny where the user wants immediate, lightweight printed OCR. Pilot Paddle 1.8 8-bit as the compact all-purpose installed option, then test it against both 1.6 and the current managed picks on matched input, including cropped and uncropped arms. Keep the richer installed options available for mixed collections. |
| Reader fails | Distinguish missing model or runtime, timeout, empty, loop, cap, and deliberate sparse-page abstention. Try at most one different, installed and allowed compatible reader automatically under the run policy. An offline run keeps all inference on this Mac and makes no paid calls. Unsupported script with no suitable installed reader becomes a reviewable issue. |
| Selective cascade | Start in shadow with a single optional second read for a coverage shortfall, unusual script, repetition or poor layout. Use reference-calibrated signals and preserve the usable first result when the reread fails or loses evidence. Model confidences are not interchangeable. A second completion, more output tokens, or more words alone does not make the result better. Compare against always-primary, failure-only, and always-specialist baselines. |
| Retry a page | Offer the original reader, an installed alternative, or a changed crop/orientation when the failure suggests it. Preserve the first usable reading unless the existing acceptance checks or user choose the second. Targeted retries may run on a table, marked region, language-specific line set or difficult page. Preserve neighboring text and real provenance. |
| Improve OCR | Offer qualified specialist routes by kind/script in the existing Improve OCR review. Generate a candidate through the verified replacement path, preserving page identity, pixels, annotations, and attributes. Require the current review and acceptance before publishing a replacement and clearing any flag. An unaccepted or stale candidate leaves the original and flag intact. [Improve OCR contract](../SPEC/improve-ocr.md). |

Start in Process Files and the existing per-page review. For Live Capture, evaluate cheap preview/label evidence
separately from finalized OCR. Reuse the shared supervisor and current label review, keep inference off the
capture acknowledgement path, and test that a slow specialist cannot delay receiving the next photo. Qualify
both pre-OCRed inputs and image-only PDFs at their existing entry points before exposing any new automatic route
there.

Support text, lines/regions, transform and optional cells as distinct capability results. Extend existing
route/result and recovery records only as needed. Pin the run's permissions, model revision and preprocessing.
Key reuse by page digest, orientation, crop, capability, revision and decode settings. Record attempt order,
threshold reason, result chosen and failures. Resume with the same installed revision or surface that it is
unavailable. Group planned work by model and keep one large worker resident under the supervisor, including its
pressure, cancellation and Live Capture arbitration. Fetch only from Setup or Settings confirmation. Preserve
the existing path for external servers without treating that path as an offline guarantee.

| Candidate | First deployment experiment | Decision constraint |
|---|---|---|
| **PaddleOCR-VL-1.8** (0.96B) | Whole-page compact reader, then fixed newspaper/table/formula crops, then full PP-DocLayoutV4 pipeline. Compare 8-bit with the chosen BF16/other quantization on the same crops before resizing the download. | First compact candidate from the pilot. BHL gives strong reading CER and weaker diplomatic/sparse performance, so include faithful spelling and sparse images as dedicated gates. The 1.91 GiB pilot is MLX allocation only. [Paddle base](https://huggingface.co/PaddlePaddle/PaddleOCR-VL-1.8) · [Mac checkpoint](https://huggingface.co/mlx-community/PaddleOCR-VL-1.8-8bit). |
| **Granite Docling V2 2B** | Explicit structured Retry/Improve OCR for tables, forms, formulas or disordered columns. Preserve DocLang through conversion. Compare with measured Granite 258M as a hardware-floor control. | 4.29 GiB peak MLX allocation in the pilot, before total app/runtime overhead. Justify a second download with structure scores. [IBM MLX card](https://huggingface.co/ibm-granite/granite-docling-v2-2b-mlx). |
| **Kraken BLLA + PP-OCRv6 medium** (about 15.9M for the line reader) | Deliberate diplomatic Retry on held, reusable lines, then opt-in historical print or handwriting jobs if latency is acceptable. Compare detector-only timing, fixed identical crops, and full BLLA pipeline. | Lowest diplomatic CER among these BHL routes. The local CPU full path took about 140 s median/page in the twelve-page pilot. Parameter count excludes BLLA, framework, and other assets. The published approximately 63.8 MB file size is a separate measurement. [Canonical weights](https://zenodo.org/records/21788410) · [Exact local configuration](segbench-results/indra-bhl-compact-20261216.md#matched-pilot-draw). |
| **OvisOCR2** (0.85B) | Frozen compact photo Retry challenger against OvisOCR3, Paddle and MiniCPM. Reuse loop stops, deadline and coverage guards. | Separate model and checkpoint from OvisOCR3. Two local loops in twelve units and 55 BHL loops in 2,165 argue against automatic use on present evidence. [OvisOCR2 base](https://huggingface.co/ATH-MaaS/OvisOCR2) · [OvisOCR3 comparison](segbench-results/bench-corpus/ovisocr3-full-20261129.md). |
| **MiniCPM-OCR-1.0** (1.3B) | Compact alternative in whole-page, table, formula, and vendor layout arms. Try a quantized Mac route only after checking parity, including output structure. | Whole-page pilot close to Paddle, with higher warm latency and 3.71 GiB peak MLX allocation. Allow for SDK dependencies separately. [MiniCPM release](https://huggingface.co/openbmb/MiniCPM-OCR-1.0). |
| **LiteParse + OCRia-nano-1** (8.16M) | CPU indexing, text-layer and multilingual geometry comparison. Match its bundled parser behavior and preserve furniture for evaluation. | Lower local pilot NES than Tiny, higher word F1 on the same twelve. Dependent layout and runtime matter. Keep as a research comparator pending product-use terms. [OCRia-nano license](https://huggingface.co/llamaindex/OCRia-nano/blob/fcc83535ef41d3d67684cec5878c29a3d880e976/LICENSE). |
| **Full Indra 1.2** | CPU specialist and fallback for multilingual print, handwriting or formula detection on memory-constrained Macs, and structure comparator against Tiny. | 114 MB headline pack includes capabilities with separate validation needs. Research evaluation first, with direct user acquisition only if the use and distribution path qualify under the exact weight terms. [Indra 1.2 terms](https://huggingface.co/datalab-to/indra-ocr/blob/a04fa100e778192aa54d040a983983c6d3ee4ce5/LICENSE). |

### Other tested local routes and script packs

Use the [ArchiveOCRBench route catalog](../ArchiveOCRBench/data/inputs.json),
[scored routes and specialists](../ArchiveOCRBench/data/panel-data.json), and the
[release-by-script inventory](segbench-results/bench-corpus/script-specialist-catalog.md) as the complete
evaluation index. Group repeated quantizations, tilings and infrastructure runs with their underlying model
while keeping their measurements distinct.

| Tested family or candidate group | Best next use or disposition |
|---|---|
| Qwen3.5 9B, Qwen3-VL 8B, LightOnOCR-3 4B, OvisOCR3 | Current managed comparators include Qwen 9B for general pages, Qwen-VL 8B also for item fields, LightOn for handwritten and hard OCR comparisons, OvisOCR3 for photo Retry. Use the [selective reread results](segbench-results/ocr-selective-retry.md) to size the experiment. Some second-read rules worsened strong first readings. |
| Xiaomi-OCR-0, GLM-OCR, LightOnOCR-3 0.8B, Paddle 1.5/1.6, Tesseract | Use Xiaomi for fast Markdown text, GLM for region text/layout (especially newspaper crops), LightOn 0.8B for size, Paddle 1.5/1.6 for per-version crop and script deltas, and Tesseract for offline print and established language packs. Confirm Mac parity for cluster-only configurations. |
| Granite 258M, dots.ocr, MinerU2.5-Pro, DeepSeek-OCR-2, CHURRO-3B, olmOCR-2, Chandra-2, Unlimited-OCR, Nemotron-Parse 2.0, Infinity-Parser2-Pro, Soma-1X Lite | Structured, diplomatic or whole-page comparators on the hardware used by their reports. Use CHURRO for historical morphology or line fidelity where scored, and layout-producing models for the appropriate structure metrics. Keep Soma-1X Lite as a diagnostic given its caps and blank on the [small Colab pilot](segbench-results/bench-corpus/colab-model-sweep-pilot.md). Keep these as benchmark controls until a candidate wins a specific stage, meets local memory/latency limits, and clears artifacts and terms. |
| Qwen3.5 (4B, 27B, 35B-A3B, 122B-A10B), Qwen3.6 (27B, 35B-A3B), Qwen3.8 27B, Ling 3 Flash VL and larger open-weight routes | Use the existing small models for bounded note/metadata or segmentation roles only where measured. Larger cluster and served comparisons are quality/speed references or independently configured advanced routes. A FarmShare, Sherlock, L4 or endpoint receipt establishes neither Mac fit nor offline behavior. |
| Gemma 3 12B, Apple on-device model, HunyuanOCR-1.5, FastVLM 0.5B, OCRia-1 GGUF | Gemma stays a label-reader comparator and its poor full-page result excludes it from general OCR. Apple on-device and FastVLM stay baseline/research routes. Preserve the owner's retirement of Hunyuan. OCRia-1 is a distinct restricted GGUF research control, with no automatic install. [Mac results](segbench-results/ocr-mac-local-hw.md) · [OCRia-1](segbench-results/ocr-ocria1.md) · [License experiments](segbench-results/licence-freed-sweep.md). |
| LCNet, BLLA, DocLayout-YOLO, PP-DocLayoutV3, Heron, LayoutLMv3, LayoutReader, GutenOCR, Apple geometry | Rotation, layout and placement controls. Preserve the existing LCNet and newspaper/handwriting paths. Evaluate Tiny line/order as a cheaper geometry source first. Prefer existing sort/coverage guard over LayoutReader by default. LayoutLMv3 can be a narrow broadsheet coverage diagnostic. GutenOCR placement findings apply to their tested writer, with restrictive weights. [Layout order](segbench-results/layout-order.md) · [License comparisons](segbench-results/licence-freed-rest.md). |
| UVDoc, DocRes, DocScanner-L, DocGeoNet, GCDRNet, SBB, gated color dropout | Separate image preprocessing experiments from OCR upgrades. Test curved/spread-only dewarp using crop and placement guards and compare unaltered pixels. Keep enhancement and alternative binarization as targeted retries until coverage improves without hiding ink or marks. Hold restrictive restorers or unqualified candidates out of Setup. [Dewarp guard](segbench-results/dewarp-guard.md) · [OCR marks](segbench-results/enh-ocr-marks.md). |
| Broad hands and European scripts | Use CATMuS Medieval/McCATMuS, Mannheim, Kurrent v3 and Bern TrOCR Kurrent, BBAW minuscule, TRIDIS and RevCity as fixed-line historical arms. Start with clearly labelled opt-in print/hand/era packs (e.g. nineteenth-century Kurrent or polytonic Greek) and matched sources. Audit overlap such as TRIDIS on Königsfelden. Compare the measured German XIX cluster adapter only after proving the same local inference path. [Existing scores](segbench-results/bench-corpus/specialists.md). |
| Arabic and related scripts, Hebrew/Yiddish, Syriac, Coptic, Ethiopic | Compare measured Qari 4B, Fanar and the catalog's Qari 2B, Muharaf, OpenITI, Urdu and Ajami leads. Preserve original Arabic-script Ajami, Nastaliq and logical RTL order. In Hebrew compare relevant BiblIA/MiDRASH or print control after source and terms screening. Related-script transfers get separate scores. Start Syriac/Coptic only when a matching independent print/hand slice exists. Compare Kraken PP-OCRv6 Ethiopic and the Surya derivative on the same baselines. |
| Indic, Tibetan, Sinhala, Armenian and Southeast Asian scripts | Compare the measured Paddle script strata with catalogued Indic adapters, BDRC Tibetan, Sinhala/Pali, Calfa Armenian, and Indonesian/Javanese/Balinese controls. A low-cost printed Tesseract slice and identical columns can isolate a layout error before adding another model. Hold Javanese outputs that switch script and Balinese component-only work outside automatic routing. |
| Historical CJK and Cyrillic | Evaluate Honkoku ONNX on disjoint kuzushiji, manga OCR as a modern vertical control, and Bandit/Hanja or TrOCR only on independent eligible editions. Respect separate Korean Hangul handwriting evaluation and the queued vertical CJK floor. Keep Russian civil-cursive and Church Slavonic separate. Use PP-OCRv6 and catalogue-listed candidates on fixed lines before whole-page trials. |

Admission for each specialist pack requires an independent same-script/hand/era slice, representative negative
controls, a holdout by document or publication, reviewed weight and dependency terms, and a Mac runtime proof.
Report source-exposed, unknown-overlap and retired strata explicitly. Include wrong-script output, exact
names/dates and preserved accents/diacritics as relevant. Reserve the first implementation for one
well-supported opt-in specialist lane. Reuse its crop, decoder, inventory and validation interfaces for the next
lane. Keep restrictively licensed or unclear artifacts out of managed deployment until the proposed use is
verified. Use them for research only where their terms allow it.

## 7. Document segmentation and printed note links

- **Document boundaries.** Keep across-page grouping in
  [WindowSegmentation](macOS/Sources/ArchiveProcessor/OCR/OCRProcessor+WindowSegmentation.swift). Within-page
  block models can furnish such evidence as first and last lines, repeated headings and folios, separation of
  label and document regions, layout transitions and empty-page flags. Compare cheap Tiny/Indra geometry and
  line reads, current window text/images, doc-split-v1, and the
  [shipped Qwen3.5 2B segmenter](segbench-results/seg-general-eval-ship.md). Reuse cached evidence already
  gathered for OCR. Shadow-gate clearly redundant expensive window calls, measuring raw exact grouping, false
  splits, missed starts, checks per 100 pages, review time and latency on sealed boxes, including magazines and
  mixed boxes. Retain the existing grouping decision where evidence is thin or steps disagree. Treat columns as
  within-page structure and require document-boundary evidence before splitting a group.
- **Note definitions and markers.** In
  [PrintedNoteLinks](macOS/Sources/ArchiveProcessor/OCR/PrintedNoteLinks.swift), use line boxes/order to
  identify a note heading or definition region and candidate marker crops before sending anything to a VLM.
  Compare Tiny or full Indra geometry, existing geometry and text, and a stronger crop transcriber such as
  Paddle 1.8, LightOnOCR, or the existing Qwen 4B/8B/9B comparators. Higher whole-page NES cannot establish
  superscript fidelity. Measure exact marker text, target number, box and page. Keep math, tables and ordinary
  folios as controls. Send only eligible unresolved targets through the existing target-gated Stage-1 route
  where approved. Keep the Qwen3-VL 4B note model in its own held-out correctness and residency gates. Consume
  validated disambiguation evidence through the existing matcher and writer. An uncertain candidate creates no
  link. [Definitions and router](segbench-results/note-link-def-and-router.md) ·
  [Held-out VLM evaluation](segbench-results/note-link-vlm-holdout-eval.md).
- **Scope.** Start with numbered one-column endnotes under W52.proc-note-link-def-and-router. Same-page
  footnotes, two-up spreads, two-column/endnote scopes, worn scans and symbols have separate queued work.
  Require untouched whole-book exact-link tests with wrong/duplicate/lost links, no-link controls, requests
  saved, total time, and readback of scratch PDFs. Evaluate text-layer placement separately from recognition,
  with existing BLLA/McCATMuS and Apple geometry as controls. Ingesting a result must never grant a model
  permission to write source files.

## 8. Setup Wizard, storage, licensing and runtime

Build on [LocalAIPlan](ProcessorCore/Sources/ProcessorCore/LocalAIPlan.swift),
[LocalAIInventory](macOS/Sources/ArchiveProcessor/LocalModels/LocalAIInventory.swift), and
[LocalModelStorage](macOS/Sources/ArchiveProcessor/LocalModels/LocalModelStorage.swift). Keep the core setup
choices small. Offer built-in printed text, a downloadable compact or strong reader, and optional capabilities
for newspapers, document breaks, labels or structured/specialist work. Group script packs and individual
experimental readers under Advanced. Show each pack's script, intended page type and where it runs. Give Apple
Vision an advanced/control role under the existing settings and compatibility paths. Foreground the new offline
choice. A storage suggestion does not change the run's Reader or active features. A cancelled or unavailable
download leaves installed choices and a clear status.

- Count exact decimal GB for weights against the plan, including existing and pending reservations and shared
  assets once. Show disk needed separately for startup-disk runtimes and scratch, target-volume staged
  transfers, possible old/new revision coexistence, and installed bytes. Show a separate whole-app/worker memory
  envelope by supported hardware class, obtained during in-app batches. Peak MLX allocator bytes omit app and
  worker overhead. The existing MLX software takes about 1.3 GB and the newspaper helper has its own runtime.
  The bundled Tiny path uses zero weight-download budget but still occupies app disk and RAM. Present
  per-runtime and per-volume headroom before user confirmation.
  [Current storage behavior](REFERENCE.md#local-model-benchmarks).
- Prefer signed bundled Apache-2.0/MIT-compatible artifacts only after code, binaries, models and auxiliary
  files each pass a packaging and notice review. Bundle only the Tiny tier to start. Prefer direct pinned
  downloads for GB-sized compatible models even where bundling may be permitted. Preserve author/license notices
  for Paddle, Granite, MiniCPM, Ovis, and individual Kraken assets and verify the exact quantization and
  tokenizer files. CC BY/SA terms are separate from Apache/MIT and require their own disposition. Research-only,
  NonCommercial, unknown and territory-limited terms do not qualify for default packaging.
- Full Indra has Modified OpenRAIL-M restrictions, including organization thresholds and competing uses. Planned
  distribution excludes its weights, including `script.onnx`, from the app bundle. Present the pinned weight
  terms and let the user initiate direct acquisition only after confirming the proposed product uses qualify.
  OCRia-nano weights have their own custom use restrictions even though LiteParse code is Apache-2.0. Keep both
  out of the automatic plan until terms are checked for the offered use. User initiation alone establishes
  neither permission nor eligibility.
  [Indra weight license](https://huggingface.co/datalab-to/indra-ocr/blob/main/LICENSE) ·
  [OCRia-nano weight license](https://huggingface.co/llamaindex/OCRia-nano/blob/main/LICENSE).
- Each install record pins source, revision, file hashes, expected byte totals, runtime, notices, capabilities
  and supported hardware. Limit downloads to catalogued sources and expected file sizes. Stage and validate each
  install before activating it, and support resume, cancellation and recovery after external-folder loss. Keep
  one verified revision active and do not evict installed models implicitly when a budget changes. Disable
  network and generic Hub auto-fetch during inference. Use reviewed adapters and local files. Keep archival data
  out of download logs. Apply the existing supervisor's arbitration, cancellation and pressure handling to MLX.
  Lazy-load only proven small CPU sessions and release intermediates at stage boundaries. On failure, show which
  capability was skipped or requires setup.

For sizing, model-card weights give a starting point. If an empty Mac has a 1 GB weights allowance, the
bundled Tiny choice is available immediately on supported hardware, and the roughly 0.114 GB full Indra weights
would fit if its route qualifies. The existing 1.3 GB MLX runtime is a separate startup-disk reservation.
Calculate Paddle 1.8's allowance from the selected pinned MLX files. If newspaper layout uses a separate
detector, include that detector and its runtime in the relevant disk reservations. Use the benchmark cards'
pinned revisions. A changed revision, quantization or layout checkpoint requires remeasurement before it
inherits any quality or resource claim.

## Delivery order and acceptance

| Slice | Entry points and exit evidence |
|---|---|
| **A. CPU baseline and rotation shadow** | Reproduce upstream Tiny ONNX CPU outputs on independently frozen synthetic/public fixtures through the proposed Swift or signed-helper interface. Verify text, boxes, order and orientation, clean install with networking denied, and size plus combined RAM. Use the existing rotation-tiebreaker queue for adjudicating turns. Gate user-visible printed OCR on a representative printed-Latin holdout, exact labels, false-positive text on blanks and a measured batch on the low-memory class to be offered. |
| **B. Compact managed OCR** | Use the current worker, LocalAIPlan, reader choice and Retry. Run a matched owner-96 and public-895 comparison with current eligible references, adding independent print, handwriting, multilingual, sparse and failure panels. Compare Paddle 1.8 with 1.6 under matched prompt/precision, then compare the deployable 1.8 checkpoint with current managed choices. Promote first as an explicit option. Consider an automatic/default change only after strata-specific quality/memory checks and the established model-default decision process. |
| **C. Layout, tables and selected specialists** | Start with fixed geometry and independent references, then test integration with corrected pixels, region fallback, output ordering and crop transforms. Use existing newspaper and vertical-script work where it already owns the surface. Offer one validated opt-in structured route and one validated specialist first. Separate recognition, markup and optional durable export decisions. |
| **D. Evidence for segmentation and links** | Feed cached geometry/text as shadow evidence through the existing grouping and note queues. Require independently judged held-out boxes/books and no meaningful regressions in wrong groupings/links, then measure savings and resource use through a real scratch batch. Retain the current rules where the measured automation bar is unmet. |

Pre-register each proposed automatic change's operating threshold, required improvement or non-inferiority
margin, targeted recall floor, and unacceptable false-positive events before opening the held-out data. Use
paired intervals by book, issue, box or collection as appropriate and enough independent groups to bound
regressions. Count every attempt including cap/empty/error, score answered-only as a diagnostic, and compare
results against [rerun noise](segbench-results/ocr-rerun-noise.md). Record decode/preflight, cold load, warm
p50/p95, first usable output, GPU/CPU/whole-process RAM, swap, staged/installed bytes, cancellation time and
review burden. Include an uninterrupted multi-stage batch and cold-start/offline, Stop, resume, revision
unavailable, external volume unplug and settings changes during downloads. Document regressions for unsupported
scripts and preserve readable first outputs. Later benchmark runs use both OCR sets, the project heavy-work
lock, private scratch materials, and the existing measurement review before changing a verdict or queue.

For implementation, prove adapter/result contracts with unit and fixture tests. Check Setup, download/cancel and
Retry/Improve OCR off-screen in the Tart VM. Run a measured scratch batch through Process Files and a confined
scratch Improve OCR preserve/replace/restore test for changes to that path. Apply Tier-2 when file writing,
lifecycle isolation, recovery or a shared format changes. Record the before/after metrics and rollback trigger
per slice. Keep each new capability controllable independently so rollback selects the last verified route
without invalidating finished outputs or converting tentative reads into metadata.
