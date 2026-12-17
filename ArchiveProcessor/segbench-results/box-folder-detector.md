# Fast box and folder photo detector (W50.beta2-proc-r5-fast-box-folder-detector)

"Identifying box and folder photos…" used to ask Gemma 3 12B (about 14 s a photo; 8.04 GiB MLX-only GPU peak in `ct-read.md`,
8.92 GiB / 9.57 GB decimal whole-process worker peak in `processor-round5-memory.md`) about every
succeeded page of a run. A 3 MB Core ML router now looks at each photo first, and Gemma reads only the photos it flags.

## What was built

* **Model.** MobileNetV3-Small (public ImageNet weights, fine-tuned), three classes: `document`, `folder_label`,
  `box_label`. Input is the whole upright page squashed to 224 × 224. Bundled as `BoxFolderDetector.mlpackage`; read by
  `BoxFolderDetector.swift` on CPU and Neural Engine.
* **Rule.** A photo goes to Gemma when its non-document probability is at least **0.03** (0.04 until
  W46.p23-box-folder-coreml-parity; see "Core ML parity" below). The router never decides a
  label's type or fields; Gemma still does. With no model (a build without it) every photo is a candidate, as before.
* **Training.** `scripts/segbench/box_folder_detector/prepare.py` renders page 1 of the 13,791 Phase 1 corpus PDFs
  (11,420 documents, 1,764 folder labels, 607 box labels); `train.py` trains 6 epochs on the Mac GPU (MPS) in 377 s,
  at `$0` and 0 Colab units. Weights, the Core ML package and `metrics.json` are in
  `~/Models/archive-suite/box-folder-detector/`.
* **Split.** By containing folder (15% test, 15% validation, the rest training), so no folder's pages are on both sides.
  The threshold was chosen on validation only, as the highest value that kept container recall at or above 99.5%.

## Results (PyTorch)

These figures are `train.py::report` on PyTorch probabilities (PIL squash, per-channel normalization), at the original
0.04 threshold. They are not what the app reads; the next section is.

| Split | Photos | Box and folder photos | Containers missed | Container recall | Documents flagged |
|---|---|---|---|---|---|
| Validation | 1,653 | 168 | 0 | 100% | 130 of 1,485 (8.8%) |
| Held-out test | 478 | 197 | 1 | 99.49% (folder 99.33%, box 100%) | 51 of 281 (18.1%) |

* **One test photo was missed** (a folder label). The router is a filter, so a miss means that photo is read as a
  document page, the same as if Gemma had said so. No result here shows the recall holds at 100% on unseen archives.
* **Calls to Gemma.** On the corpus's own mix (17.2% containers) the validation rates imply about 26% of photos flagged,
  roughly **4× fewer** Gemma calls, not the 10–20× the dogfood log hoped for. Every document the router flags is a
  wasted 14 s call, so the document false-alarm rate (8.8% to 18.1%) sets the saving.
* **Type accuracy** where the router's top class was used: 88.1% (validation) and 98.0% (test). It is not used to
  type labels; Gemma does that.
* **Speed.** See the latency line in the work's DONE entry (measured in the unit bundle, 50 reads of one photo).
* **Four-orientation check (`W49.proc-s302-verify`, 2026-12-16).** Re-scored the 478-photo held-out test split (197 containers) with the shipped `BoxFolderDetector.mlpackage` at 0°, 90°, 180°, and 270° clockwise (threshold 0.04): container recall held at **99.49% (196/197, 1 missed; folder 99.33%, box 100.00%)** at all four orientations (documents flagged: 52/281 = 18.5% at 0°/180°, 62/281 = 22.1% at 90°, 59/281 = 21.0% at 270°), because `train.py` trains with random 0/90/180/270° rotation augmentation.

## Core ML parity (W46.p23-box-folder-coreml-parity, 2026-12-17)

The app does not run PyTorch. `export_coreml` gives the package one input scale, 1/(255 × 0.226), where training used
per-channel std (0.229, 0.224, 0.225), and `BoxFolderDetector.read` decodes a 256-pixel ImageIO thumbnail and squashes
it to 224 × 224 with Core Graphics, where training squashed the full image with PIL. `coreml_parity.py` replays the same
validation and test photos through four arms: PyTorch, the package through coremltools on CPU only and on all compute
units (PIL input), and the app's own read path (`coreml_parity_app.swift`: ImageIO, Core Graphics, CPU and Neural
Engine). Run on this Mac at `$0`; per-photo probabilities (`coreml-parity.json`, the app arm, and the fold
experiment's `fold.py` and readings) are in `~/Models/archive-suite/box-folder-detector/parity-W46.p23/`, copied to Archive Test.

| Split | Arm | Disagreements with PyTorch at 0.04 | Containers missed at 0.04 | Documents flagged at 0.04 | Lowest container score | Containers missed at 0.03 | Documents flagged at 0.03 |
|---|---|---|---|---|---|---|---|
| Validation | PyTorch | — | 0 of 168 | 130 of 1,485 | 0.048 | 0 | 167 |
| Validation | Core ML, CPU | 16 | 0 | 138 | 0.043 | — | — |
| Validation | Core ML, all units | 10 | 0 | 134 | 0.043 | — | — |
| Validation | **App path** | 26 | **1** | 141 | **0.032** | **0** | **176 (11.9%)** |
| Test | PyTorch | — | 1 of 197 | 51 of 281 | 0.003 | 1 | 60 |
| Test | Core ML, CPU | 4 | 1 | 55 | 0.005 | — | — |
| Test | Core ML, all units | 1 | 1 | 52 | 0.005 | — | — |
| Test | **App path** | 6 | 1 (the same photo) | 55 | 0.006 | **1** | **67 (23.8%)** |

* **The app path missed one validation folder label that PyTorch kept** (PyTorch 0.084, app 0.032). Core ML through
  coremltools with PIL input kept it, so the cause is the decode and squash, not the scale. Folding the per-channel
  `Normalize` into the traced model and re-exporting at scale 1/255 did not help: through the app path it read that
  label at 0.031 and flagged 151 validation documents at 0.04.
* **So the threshold was re-picked on validation through the app path**, by the original rule (the highest value
  keeping container recall at or above 99.5%, which on 168 containers means none missed): the lowest container score is
  0.032, rounded down to **0.03**. `BoxFolderDetector.candidateThreshold` is now 0.03 and `BoxFolderDetectorTests`
  keeps that label's reading as a candidate.
* **Cost.** Documents flagged rise from 141 to 176 on validation (9.5% to 11.9%) and from 55 to 67 on test (19.6% to
  23.8%): 35 and 12 more Gemma calls of about 14 s each on those splits. On test the one missed photo is the
  same at both thresholds and in every arm (score 0.003 to 0.006): no threshold near this range recovers it.
* **Not checked here:** a real Process Files batch with the new threshold (queued: W46.p23-box-folder-threshold-batch).

## Not changed

Photos that failed page OCR (an empty reply from the reader) have no result to hold a classification, so they are still
not offered to this stage. Recovering them belongs to the batched fallback in `W50.beta2-proc-r5-local-pipeline-parity`.

## Measurement card

* **Truth.** Labels are the Phase 1 conversion's own box/folder designation for each source PDF, not new model-written
  or owner-checked ground truth; this is a routing filter's training and held-out check, not a benchmark. Some labels
  may be wrong; the owner has not audited them.
* **Selection.** All 13,791 Phase 1 pages, split by folder with a fixed seed. Not selected by any tested route or ABBYY text.
* **Comparison.** One model, one threshold, no comparison arm for the PyTorch table. The Core ML parity table scores
  four read paths of the same weights on the same photos and labels. The Gemma baseline figures are from `ct-read.md`.
* **Noise.** One training run, one seed, 478 test photos from few folders. A single missed photo moves recall 0.5
  points; there are no paired intervals.
* **Scope.** Phase 1 archive photos only (fixed set of archives). Phone captures, other lighting, other languages and
  the Process Files pipeline's own scans need their own evidence. Run the stage on a real batch before relying on the 4×.
