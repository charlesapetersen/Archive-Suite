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
  **Refreshed at 0.03 through the app path (W46.p23-box-folder-threshold-batch, 2026-12-17;** `coreml_parity_app.swift`
  with a turn, CPU and Neural Engine, ImageIO decode and Core Graphics squash, so 0° documents differ slightly from the
  figures above). Test: container recall **99.49% (196/197; folder 148/149, box 48/48) at all four turns**, documents
  flagged 67/281 (23.8%) at 0°, 68 (24.2%) at 90°, 61 (21.7%) at 180°, 64 (22.8%) at 270° (55, 55, 52 and 54 at 0.04).
  **Validation does not hold when turned:** 168/168 at 0°, but 167/168 at 90° and 180° and 166/168 at 270° (folder
  labels only; 165, 166 and 165 at 0.04), with 176, 260, 261 and 269 of 1,485 documents flagged. The lowest turned
  container scores are 0.009, 0.004 and 0.013, so no threshold near this range recovers them. The app reads the router
  at 0° before orientation runs (`readBoxFolderDetector`), so this applies to photos whose pixels are turned
  (measured below, W46.p23-box-folder-turned-photos).

## Turned photos (W46.p23-box-folder-turned-photos, 2026-12-17)

Which way of reading a turned photo keeps every container for the fewest extra Gemma calls. Same 1,653 validation and
478 test photos and app read path as the four-orientation check (256-pixel ImageIO thumbnail, Core Graphics squash,
CPU and Neural Engine), each turned 0°, 90°, 180° and 270° clockwise. `turned_photos_app.swift` (compiled with the
app's own `RotationLCNet.swift`) reads the router on the photo as stored, asks the bundled PP-LCNet for its correction
and reads the router again after it; `turned_photos.py` scores it. The four-turn maximum uses the
`coreml_parity_app.swift` readings of W46.p23-box-folder-threshold-batch. Readings, scores and both scripts:
`~/Models/archive-suite/box-folder-detector/parity-W46.p23/turned-photos/`, copied to Archive Test. `$0`.

Containers kept / documents flagged, by the turn the photo is stored at (0° / 90° / 180° / 270°):

| Policy | Threshold | Validation (168 containers, 1,485 documents) | Test (197 containers, 281 documents) |
|---|---|---|---|
| As stored (the app today) | 0.03 | 168, 167, 167, 166 / 176, 260, 261, 269 | 196 at every turn / 67, 68, 61, 64 |
| After PP-LCNet's correction | 0.03 | 166, 167, 166, 167 / 179, 174, 181, 173 | 196 at every turn / 67, 66, 67, 66 |
| Either reading | 0.03 | 168, 167, 167, 167 / 184, 311, 289, 318 | 196 at every turn / 67, 89, 73, 85 |
| Highest over the four turns | 0.03 | **168 at every turn** / 426 | 196 at every turn / 101 |
| Highest over the four turns | 0.04 | **168 at every turn** / 361 | 196 at every turn / 83 |

* **Turning upright first does not work.** PP-LCNet leaves 68–75 of the 168 validation containers turned at each
  turn (46–60 of 197 on test; documents fare far better), and it turns the two missed folder labels the wrong way
  even when they are stored upright, so reading after its correction misses 2 at 0°. It reads document pages; labels
  are short and often sideways on the card. Either reading recovers one miss (270°) and flags up to 318 documents.
* **The four-turn maximum keeps all 168** at every turn, and since a photo's four turns are the same four images it
  flags the same documents whichever way it is stored. Its lowest validation container scores 0.042, so 0.04 is its
  highest threshold that keeps them all. Cost: four router reads a photo (about 80 ms instead of 20 ms) and more
  flagged documents: validation 361 (24.3%) against 176 (11.9%) upright today, test 83 (29.5%) against 67 (23.8%).
  On the corpus's 17.2% container mix that is about 37 Gemma calls per 100 photos instead of 27 at the validation
  rates (+38%, about 2.4 more minutes per 100 photos at 14 s a call) or 42 instead of 37 at the test rates (+13%).
* **Shipped at 0.04, on by default (owner, 2026-12-18).** `BoxFolderDetector.readAllTurns` decodes once and keeps
  the turn with the highest non-document score; Settings › Processing › "Find sideways box and folder photos" (shown
  with collection identification) turns it off, which restores the stored reading at 0.03. The opt-in replay in
  `BoxFolderDetectorTests` (`BOXFOLDER_REPLAY_DIR`) runs the shipped code over both splits: validation 168/168 kept,
  361 documents flagged; test 196/197 kept, 83 flagged, the figures above exactly, at 52–56 ms a photo (decode and
  four reads, CPU and Neural Engine). The gain is 1–2 of 168 validation folder labels, only for photos whose pixels
  are stored turned; how many corpus photos that is has not been counted.
* **Scope.** The dataset photos are 256-pixel copies, so PP-LCNet here read a small image where the app reads the full
  photo; a full-size reading might orient labels better, but its miss is on the labels themselves. A turn is applied
  to the thumbnail, as `BoxFolderDetector.read(photo:rotation:)` does. One run per arm (the reading is deterministic
  per compute setting, W46.p23-box-folder-threshold-batch).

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
* **The bundled package's metadata still records 0.04** (`candidate_threshold_non_document` in
  `BoxFolderDetector.mlpackage`, written by `export_coreml`). The app does not read it; `candidateThreshold` in
  `BoxFolderDetector.swift` is the rule. The two figures differ until the next re-export.

## Real batch and compute units at 0.03 (W46.p23-box-folder-threshold-batch, 2026-12-17)

**Process Files batch.** The same 50 scans as W50.beta2-proc-r6-combined-app-check (36 digest-matched Round 6 inputs and
14 rehearsal photos, byte-verified scratch copies), the same local-model settings (LightOnOCR-3 4B reader, automatic
tagging, local collection segmentation, rotation in agreement mode), one cold run on main `4fd2be59b` with the router at
0.03, beside that item's cold run at 0.04 (main `989eb57c3`). `$0`, run under the heavy lock.

| Threshold | Photos flagged (Gemma label reads) | Label photos caught | Label reading | Tagging | Whole run | Swap peak |
|---|---|---|---|---|---|---|
| 0.04 | 16 | 15 (3 box, 12 folder) | 268.49 s | 714.67 s, 3 loads | 2,839 s | 8,243 MiB |
| 0.03 | 16 | 15 (3 box, 12 folder) | 276.96 s | 706.65 s, 3 loads | 2,795 s | 5,030 MiB |

* Both runs read all 50 pages and made 32 segments with zero tagging failures and the same 3 box, 12 folder, 17 start
  and 18 continuation classifications. Detection took 2.47 s for 50 photos.
* **This batch does not test the change.** Through the same Swift replay on the scratch copies, none of the 50 photos
  has a non-document score between 0.02 and 0.06: the 16 flagged photos score 0.064 and up, the highest unflagged one
  0.018. Any threshold from 0.019 to 0.064 flags the same 16 (on CPU only as well). The equal Gemma count is what that
  predicts, not evidence about the 0.03–0.04 margin; the validation figures above remain the only evidence there.
* Time and swap differences are run-to-run context, not an effect of the threshold: page reading changed between the
  two mains (retries now run as their own stage, 194.13 s for 8 Qwen3-VL re-reads).

**CPU only against CPU and Neural Engine.** `coreml_parity_app.swift` now takes `cpu` to read on `.cpuOnly`. Through
the app's own decode and squash:

| Split | Compute units | Lowest container score | Containers missed at 0.03 | Documents flagged at 0.04 | Documents flagged at 0.03 |
|---|---|---|---|---|---|
| Validation | CPU and Neural Engine (the app) | 0.0322 | 0 | 141 | 176 |
| Validation | CPU only | 0.0347 | 0 | 146 | 185 |
| Test | CPU and Neural Engine (the app) | 0.0059 | 1 | 55 | 67 |
| Test | CPU only | 0.0059 | 1 | 58 | 68 |

* The margin label (validation `img/01618.jpg`, a folder label) reads 0.0843 in PyTorch, 0.0698 (CPU) and 0.0757 (all
  units) through coremltools with PIL input, 0.0347 on the app path on CPU only and 0.0322 on CPU and Neural Engine. The
  compute-unit spread on that photo is 0.0025, a little more than the 0.002 by which 0.03 clears it.
* A repeat of the CPU and Neural Engine read on all 2,131 photos matched the saved app arm exactly, so each setting is
  deterministic on this Mac; the spread is between settings. Per photo the two settings agree at the median (0.00000)
  and differ by 0.038 at the 99th percentile and 0.150 at most on validation (0.036 and 0.043 on test); 13 validation and
  3 test photos fall on different sides of 0.03. Other Apple chips' Neural Engines were not measured, so 0.03 has
  no measured headroom on that label beyond this Mac's own reading.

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
  The 0.03 batch uses the 0.04 batch's inputs and settings on a later main, so stage times also carry code changes.
  The turned-photo table scores four reading policies on the same photos, turns, read path and labels.
* **Noise.** One training run, one seed, 478 test photos from few folders. A single missed photo moves recall 0.5
  points; there are no paired intervals. Each real batch is one cold run; its 50 photos have no score near either
  threshold, so the batch says nothing about the threshold's margin.
* **Scope.** Phase 1 archive photos only (fixed set of archives). Phone captures, other lighting, other languages and
  the Process Files pipeline's own scans need their own evidence. Run the stage on a real batch before relying on the 4×.
