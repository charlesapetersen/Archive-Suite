# Marks detection on the owner core (W46.marks-detect)

Truth: 32 detector-eligible owner-core pages, 45 rough boxes (`marks_detect.py report`; every figure is in `marks-detect.json`). Recall, found/of with a 95% page bootstrap interval; matching is one to one and class-agnostic.

## Recall, loose hit, IoU >= 0.1

| Detector | All | A-core | B-core | Touching print | Clear of print | Boxes emitted | Precision |
|---|---|---|---|---|---|---:|---|
| PP-DocLayoutV3 Seal + Aside Text | 0/45 = 0% (0-0) | 0/6 = 0% (0-0) | 0/39 = 0% (0-0) | 0/18 = 0% (0-0) | 0/27 = 0% (0-0) | 1 | 0% |
| PP-DocLayoutV3, any region (coverage only) | 4/45 = 9% (2-17) | 1/6 = 17% (0-50) | 3/39 = 8% (0-14) | 2/18 = 11% (0-26) | 2/27 = 7% (0-22) | 403 | – |
| YOLO11m, AnnoPage + SignverOD (conf 0.25) | 8/45 = 18% (5-37) | 1/6 = 17% (0-50) | 7/39 = 18% (4-41) | 3/18 = 17% (0-42) | 5/27 = 18% (0-46) | 15 | 53% |
| YOLO11m one-epoch pilot (conf 0.25) | 0/45 = 0% (0-0) | 0/6 = 0% (0-0) | 0/39 = 0% (0-0) | 0/18 = 0% (0-0) | 0/27 = 0% (0-0) | 2 | 0% |
| YOLO11m, Core ML on the Mac (conf 0.25) | 8/45 = 18% (6-34) | 2/6 = 33% (0-75) | 6/39 = 15% (4-33) | 3/18 = 17% (0-42) | 5/27 = 18% (4-38) | 14 | 57% |
| YOLO11m, fine-tuned on 69 archival pages, 12 for validation (conf 0.25) | 19/45 = 42% (29-60) | 4/6 = 67% (25-100) | 15/39 = 38% (25-57) | 10/18 = 56% (33-83) | 9/27 = 33% (17-52) | 24 | 79% |
| YOLO11m own-page 1-epoch pilot (conf 0.25) | 8/45 = 18% (5-37) | 1/6 = 17% (0-50) | 7/39 = 18% (4-41) | 3/18 = 17% (0-42) | 5/27 = 18% (0-46) | 12 | 67% |

## Recall, IoU >= 0.5, the filed rule

| Detector | All | A-core | B-core | Touching print | Clear of print | Boxes emitted | Precision |
|---|---|---|---|---|---|---:|---|
| PP-DocLayoutV3 Seal + Aside Text | 0/45 = 0% (0-0) | 0/6 = 0% (0-0) | 0/39 = 0% (0-0) | 0/18 = 0% (0-0) | 0/27 = 0% (0-0) | 1 | 0% |
| PP-DocLayoutV3, any region (coverage only) | 1/45 = 2% (0-5) | 0/6 = 0% (0-0) | 1/39 = 3% (0-6) | 1/18 = 6% (0-15) | 0/27 = 0% (0-0) | 403 | – |
| YOLO11m, AnnoPage + SignverOD (conf 0.25) | 6/45 = 13% (2-33) | 1/6 = 17% (0-50) | 5/39 = 13% (0-33) | 2/18 = 11% (0-33) | 4/27 = 15% (0-42) | 15 | 40% |
| YOLO11m one-epoch pilot (conf 0.25) | 0/45 = 0% (0-0) | 0/6 = 0% (0-0) | 0/39 = 0% (0-0) | 0/18 = 0% (0-0) | 0/27 = 0% (0-0) | 2 | 0% |
| YOLO11m, Core ML on the Mac (conf 0.25) | 6/45 = 13% (3-28) | 2/6 = 33% (0-75) | 4/39 = 10% (0-25) | 2/18 = 11% (0-33) | 4/27 = 15% (0-33) | 14 | 43% |
| YOLO11m, fine-tuned on 69 archival pages, 12 for validation (conf 0.25) | 17/45 = 38% (23-56) | 4/6 = 67% (25-100) | 13/39 = 33% (19-52) | 8/18 = 44% (23-75) | 9/27 = 33% (17-52) | 24 | 71% |
| YOLO11m own-page 1-epoch pilot (conf 0.25) | 6/45 = 13% (2-33) | 1/6 = 17% (0-50) | 5/39 = 13% (0-33) | 2/18 = 11% (0-33) | 4/27 = 15% (0-42) | 12 | 50% |

## YOLO11m, AnnoPage + SignverOD: confidence sweep

| Floor | Recall, hit | Precision, hit | Recall, IoU 0.5 | Precision, IoU 0.5 | Boxes |
|---:|---|---:|---|---:|---:|
| 0.05 | 17/45 = 38% (21-60) | 42% | 11/45 = 24% (10-45) | 27% | 41 |
| 0.1 | 12/45 = 27% (11-48) | 43% | 9/45 = 20% (6-40) | 32% | 28 |
| 0.15 | 11/45 = 24% (9-46) | 50% | 9/45 = 20% (6-40) | 41% | 22 |
| 0.25 | 8/45 = 18% (5-37) | 53% | 6/45 = 13% (2-33) | 40% | 15 |
| 0.4 | 5/45 = 11% (3-22) | 56% | 3/45 = 7% (0-16) | 33% | 9 |
| 0.5 | 5/45 = 11% (3-22) | 62% | 3/45 = 7% (0-16) | 38% | 8 |
| 0.6 | 5/45 = 11% (3-22) | 100% | 3/45 = 7% (0-16) | 60% | 5 |

## YOLO11m, fine-tuned on 69 archival pages, 12 for validation: confidence sweep

| Floor | Recall, hit | Precision, hit | Recall, IoU 0.5 | Precision, IoU 0.5 | Boxes |
|---:|---|---:|---|---:|---:|
| 0.05 | 27/45 = 60% (45-76) | 44% | 21/45 = 47% (33-64) | 34% | 61 |
| 0.1 | 23/45 = 51% (37-67) | 54% | 18/45 = 40% (26-57) | 42% | 43 |
| 0.15 | 20/45 = 44% (31-62) | 62% | 18/45 = 40% (26-57) | 56% | 32 |
| 0.25 | 19/45 = 42% (29-60) | 79% | 17/45 = 38% (23-56) | 71% | 24 |
| 0.4 | 14/45 = 31% (18-46) | 93% | 12/45 = 27% (14-40) | 80% | 15 |
| 0.5 | 11/45 = 24% (12-36) | 92% | 9/45 = 20% (8-31) | 75% | 12 |
| 0.6 | 9/45 = 20% (10-33) | 100% | 7/45 = 16% (6-27) | 78% | 9 |

## Truth support by class

| Class | Boxes | Touching print |
|---|---:|---:|
| annotation | 17 | 8 |
| marginal_note | 11 | 4 |
| other | 3 | 1 |
| signature_initials | 4 | 2 |
| stamp | 10 | 3 |

## What this says

PP-DocLayoutV3 does not find marks. Its Seal and Aside Text classes emitted one box in 32 pages and matched none
of the 45 marks. Even counting every region it draws, at the loose rule only 4 of 45 marks fall under one, and those
are text regions that happen to overlap a mark. A layout-region route therefore drops nearly every mark.

A YOLO11m trained on public data finds few of them either. Trained on Sherlock (one L40S) on AnnoPage's 416 pages
with a handwritten inscription or stamp box, as many pages without, and SignverOD's 2,299 forms, it scored mAP50
0.81 on its own validation split (handwritten 0.51, stamp 0.82, signature 0.96; 195 epochs in 2.2 hours, stopped
early, best at epoch 95). On our 32 pages, at Ultralytics' default floor of 0.25, it found 8 of 45 marks at the
loose rule (18%, interval 5-37) and 6 at IoU 0.5, with half its 15 boxes on a mark. Dropping the floor to 0.05
reaches 17 of 45 (38%, 21-60) at 42% precision. It found 1 of the 10 stamps even at 0.05, although stamps were its
second-best class on AnnoPage: the public stamps are library and ownership stamps, ours are receipt and file
stamps. Annotations went best (9 of 17 at 0.05). The one-epoch pilot found nothing, which says only that the
chain ran.

The trained model exports to Core ML on this Mac (Ultralytics 8.4.202, coremltools 9.0; an 80.6 MB fp32
`.mlpackage`, NMS left to Ultralytics because coremltools 9's NMS pipeline fails to convert on torch 2.15). On the
M3 Pro it takes a median 0.43 s a page, JPEG decode included, after a 1.1 s first page (an engine session's timing,
so an upper bound). Its boxes are not identical to the cluster's, since the export takes a square 1,024 px input
where PyTorch took the page's own shape: the same 8 of 45 at the default floor, but 2 rather than 1 on the A-core,
and 14 boxes rather than 15.

Reading the marks it finds is the other half (`marks-read.md`): on the owner's own boxes LightOnOCR-3 4B reads 17
of 35 marks at NES 0.8 and Apple Vision 13; through the public-only detector's boxes, 6 at best.

### Fine-tuning on our own pages (`W46.marks-detect-own`, Colab 2026-11-27)

Starting from the public YOLO11m `best.pt`, the run used 69 archival pages for training and 12 for validation.
All 81 come from the 110 non-core pages, separate from the 40 owner-core pages. A label is the average of a
Gemini 3.7 Flash and Qwen3-VL 8B MLX box paired at intersection over union (IoU) of at least 0.30.

The pack audit (`scripts/segbench/colab/marks_detect_own_pack.py audit`) applies the same label rule to the
32 held-out owner-core pages.
Both drafts are available on every page. The reference has 45 marks on 20 pages and zero marked boxes on the
other 12. The owner's checks retained rough boxes seeded by these same drafters, plus one owner-drawn box.
This measures coverage of known marks on the core. The 110 non-core pages lack independent truth.

| Core check | Marks or agreed boxes | Positive pages with any mark hit | Positive pages with every mark hit |
| --- | ---: | ---: | ---: |
| Any box from either drafter overlaps a known mark | 44/45 marks | 20/20 | 19/20 |
| Agreed boxes overlapping any known mark, allowing repeated hits | 22/23 boxes | — | — |
| Greedy one-to-one matching of agreed boxes to known marks | 22/45 marks | 16/20 | 8/20 |

These results are the same at truth-overlap cutoffs of 0.10, 0.30 and 0.50. The 95.7% overlap rate among agreed
boxes uses boxes as its denominator. With each box and mark used at most once, 23 of 45 known marks lack a
match from an agreed label. The union and the retained labels therefore give different coverage figures.

In the 110 non-core candidates, the pack kept 60 positives with 90 agreed boxes and 21 unverified negatives,
where both drafters returned zero boxes. The 26 pages with proposals but no agreement and 3 with missing drafts
were excluded. On 33 of the 60 retained positives, at least one draft box was dropped (91 Gemini proposals
and 27 Qwen proposals). These are counts of unmatched proposals. They may be duplicates, errors or real marks,
and their absence from the labels is not verified background.

| Saved split (seed 46) | Pages | Positive pages | Unverified negatives | Handwritten | Signature | Stamp | Initials / redaction / date | Total boxes |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Train | 69 | 51 | 18 | 65 | 9 | 2 | 0 / 0 / 0 | 76 |
| Validation | 12 | 9 | 3 | 12 | 2 | 0 | 0 / 0 / 0 | 14 |

The audit reproduced every saved label file and its split. Fine-tuning ran on Google Colab (`imgsz=1024`,
`lr0=0.001`, `patience=15`, stopped at epoch 32, best validation `mAP50 = 0.464` at epoch 16, about three
minutes, $0). Validation contained no stamp labels.

On the same 32 held-out evaluation pages (45 marks), own-page fine-tuning more than doubled recall while *raising*
precision:

- **At `conf = 0.25` (default):** loose-hit recall jumped from **8/45 (18%) → 19/45 (42%, interval 29–60)** and
  IoU ≥ 0.50 recall from **6/45 (13%) → 17/45 (38%)**, while precision rose from **53% → 79%** (0.16 unmatched
  boxes/page vs 0.22). A-core rose from 1/6 → 4/6, B-core from 7/39 → 15/39, touching-print marks from 3/18 →
  10/18, and in-body annotations from **2/17 → 11/17**.
- **At `conf = 0.05`:** loose-hit recall reached **27/45 (60%, interval 45–76)** and IoU ≥ 0.50 reached **21/45
  (47%)** at **44% precision** (vs public's 17/45 = 38% at 42% precision). Annotations reached **15/17 (88%)** and
  touching-print marks **14/18 (78%)**. Stamp recall was **2/10**.
- **At `conf = 0.40`:** **14/45 (31%)** recall at **93% precision** (0.03 unmatched boxes/page).

Fine-tuning the same YOLO11m with these local labels improved recall on this core, including on in-body
annotations. The comparison does not isolate model capacity, domain shift, or the cause of missed stamps.
Two training stamp boxes and zero validation stamp boxes describe the support available to this run.
Independent truth and comparative ranking remain behind the existing 2.0 gate
(`W50.v2-release` and `W46.marks-sampling-support` for `W46.marks-truth-independent`).

## Arms not run here

- **The tech4humans YOLOv8s signature detector.** Its Hugging Face repository is gated, and this Mac has no
  Hugging Face token. The core has 4 signature or initials boxes, so it could not be ranked on this truth even
  with access.
- **Qwen3.6-27B boxes.** The B-core was drawn from its pre-flag, so MRK-1 allows scoring it on the A-core only,
  which has 6 boxes. That interval would run from about 0 to 100, so the arm is not sent to Sherlock.
- **Claude inline tags.** Dropped (measurement audit MRK-1). Gemini's boxes and inline tags are
  W46.marks-detect-paid; Gemini 3.7 drafted every core page, so the item has to rule on whether 3.8 may be
  ranked on them.

## Measurement card

- **Truth.** The reconciled owner core (W46.fix-marks-sheet-feedback, record
  `marks-set-reconciled-da388b05c388-dac79c80c2f6`): owner keep/reject, class and touches-print on 32 pages. The
  boxes are rough draft boxes from Gemini 3.7 Flash and Qwen3-VL 8B that the owner kept, plus one owner box. They
  are not tight geometry, which is why the loose rule is reported beside IoU 0.5. Neither PP-DocLayoutV3 nor
  the public YOLO11m drafted or chose a page, and the public YOLO11m was trained on public sets only. The
  own-page fine-tune (`yolo-own`, `W46.marks-detect-own`) used 69 train and 12 validation pages, with zero
  evaluation pages in either split. Its agreement labels and the reference share the two drafters' rough
  box style. The size of any resulting bias remains unknown until independent truth is available.
- **Selection.** The frozen two-phase selection: A-core (15 pages) independent of every route, B-core (17) drawn
  from Qwen3.6-27B's pre-flag bands. Reported apart and pooled descriptively, without population weights. Excluded
  pages (8) are not negatives.
- **Comparison.** One image per page (the freeze's 2,400 px copies), class-agnostic one-to-one matching, each
  detector at its default settings: PP-DocLayoutV3 at score floor 0.5 and 1,024 px; the YOLO11m at 1,024 px and
  Ultralytics' floor 0.25, with the sweep beside it.
- **Noise.** n = 45 boxes on 20 of the 32 pages (12 pages carry none). Page bootstrap, 2,000 resamples, seed 46. With 45 boxes, a detector's pooled
  recall carries an interval of about ±14 points, so only large differences separate two detectors. No per-class
  ranking: no class has more than 17 boxes.
- **Scope.** Detection only. This does not cover whether found marks can be read (a transcription arm), whether a
  whole-page reader already transcribes them (W46.mixed-route), or precision on pages with no marks beyond the core's.
