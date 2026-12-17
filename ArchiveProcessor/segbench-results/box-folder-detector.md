# Fast box and folder photo detector (W50.beta2-proc-r5-fast-box-folder-detector)

"Identifying box and folder photos…" used to ask Gemma 3 12B (about 14 s and 8 GB a photo, `ct-read.md`) about every
succeeded page of a run. A 3 MB Core ML router now looks at each photo first, and Gemma reads only the photos it flags.

## What was built

* **Model.** MobileNetV3-Small (public ImageNet weights, fine-tuned), three classes: `document`, `folder_label`,
  `box_label`. Input is the whole upright page squashed to 224 × 224. Bundled as `BoxFolderDetector.mlpackage`; read by
  `BoxFolderDetector.swift` on CPU and Neural Engine.
* **Rule.** A photo goes to Gemma when its non-document probability is at least **0.04**. The router never decides a
  label's type or fields; Gemma still does. With no model (a build without it) every photo is a candidate, as before.
* **Training.** `scripts/segbench/box_folder_detector/prepare.py` renders page 1 of the 13,791 Phase 1 corpus PDFs
  (11,420 documents, 1,764 folder labels, 607 box labels); `train.py` trains 6 epochs on the Mac GPU (MPS) in 377 s,
  at `$0` and 0 Colab units. Weights, the Core ML package and `metrics.json` are in
  `~/Models/archive-suite/box-folder-detector/`.
* **Split.** By containing folder (15% test, 15% validation, the rest training), so no folder's pages are on both sides.
  The threshold was chosen on validation only, as the highest value that kept container recall at or above 99.5%.

## Results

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

## Not changed

Photos that failed page OCR (an empty reply from the reader) have no result to hold a classification, so they are still
not offered to this stage. Recovering them belongs to the batched fallback in `W50.beta2-proc-r5-local-pipeline-parity`.

## Measurement card

* **Truth.** Labels are the Phase 1 conversion's own box/folder designation for each source PDF, not new model-written
  or owner-checked ground truth; this is a routing filter's training and held-out check, not a benchmark. Some labels
  may be wrong; the owner has not audited them.
* **Selection.** All 13,791 Phase 1 pages, split by folder with a fixed seed. Not selected by any tested route or ABBYY text.
* **Comparison.** One model, one threshold, no comparison arm. The Gemma baseline figures are from `ct-read.md`.
* **Noise.** One training run, one seed, 478 test photos from few folders. A single missed photo moves recall 0.5
  points; there are no paired intervals.
* **Scope.** Phase 1 archive photos only (fixed set of archives). Phone captures, other lighting, other languages and
  the Process Files pipeline's own scans need their own evidence. Run the stage on a real batch before relying on the 4×.
