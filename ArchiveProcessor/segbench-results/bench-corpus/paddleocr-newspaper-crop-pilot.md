# Local OCR on the public newspaper’s Processor crop sequence

November 28, 2026 · W46.model-sweep-photo-layout

PaddleOCR-VL 1.6 4-bit completed all 75 crops with zero caps or errors. The assembled page scored
87.05% NES, missed 220 of 5,265 reference words and added 76. The order scorer matched 53 of 72
blocks, with 0.189 normalized order error on those matches. It used 69 regions and six outside-line
crops. The whole-page fallback was unnecessary.

The shared Processor preparation took 25.49 seconds. Model loading took 1.3 seconds and the
75 crop timers summed to 55.25 seconds. Assembly took less than 1 ms. The reader measured
57 seconds including load and its I/O, for about 82.5 seconds after adding layout preparation.
No charges were incurred. The separate kind-classification step in the plan dump was outside
that layout timer.

The [earlier public pilot](inkling-2-hosted-pilot.md) recorded both Inkling variants at the
whole-page 8,192-token cap. Both scored zero under the strict policy. Several other whole-page
readers scored above 99% on this same page. Inkling's output on the crops is pending approval of
the exact request scope. The local crop result and the whole-page records measure different
request shapes.

## Measurement card

- **Truth.** NewsBench’s source transcription, independent of the model. The local reference hash
  matched the [public frozen manifest](manifest.jsonl). No owner review was needed for this reference.
- **Selection.** The one public scan that reached both Inkling routes’ caps in the six-page pilot,
  `newsbench__mss3413200223-28`. This is a targeted failure probe. The prior six-page selection was
  frozen before generation. The page is a scan and the owner truth panel has no photographed newspaper.
- **Comparison.** The interactive session dumped the Processor's PP-DocLayoutV3 plan from the exact
  frozen JPEG. The local reader and staged Inkling inputs use its ordered PNGs, resized with the
  same runtime and 2,048-pixel limit. The local route used its native `OCR:` prompt, temperature zero,
  4,096 output tokens per crop and the fixed PaddleOCR-VL snapshot used by the prior layout work.
  Assembly joined the usable text from every crop in order. The pack carries the image and request
  hashes. The [result JSON](paddleocr-newspaper-crop-pilot.json) gives plan identity and counts.
- **Noise.** One page and one new run. No paired interval or same-plan rerun floor was measured.
  The previous 73-crop run used a different set of outside crops.
- **Scope.** This establishes the local comparator score and timing for the 75 chosen crops, on
  this scanned page. The 895/96 OvisOCR3 test and the photographed-newspaper check are separate.
  The existing Processor app reader selection and failure guard were outside the native bench runner.
