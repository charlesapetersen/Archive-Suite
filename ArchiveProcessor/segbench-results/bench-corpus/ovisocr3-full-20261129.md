# OvisOCR3 on the 96 owner photographs and 895 public pages

The November 29 Colab comparison completed all 991 attempts using the publisher's
[OvisOCR3 BF16 snapshot](https://huggingface.co/ATH-MaaS/OvisOCR3/tree/5b252386ba615bd464a5a26597560eaba87dae5c),
the publisher's plain OCR prompt and greedy decoding in vLLM 0.31.0. The 96 are staged
photographs scored against the adjudicated local reference. The 895 use the frozen
public references. The 15 public newspapers use Processor's crop plan, including
outside lines and a whole-page fallback where the plan rejects regions. All other
pages use whole-page input. The whole-page cap was 8,192 output tokens and all
newspaper crops used 4,096.

| Set | Complete / attempted | Capped pages | Strict NES % | Complete-page NES % | Delivered-text NES % |
|---|---:|---:|---:|---:|---:|
| Owner photographs | 95 / 96 | 1 | 92.04 | 93.01 | 92.04 |
| Public, all | 634 / 895 | 261 | 47.04 | 66.41 | 47.31 |
| Public, whole-page arm | 623 / 880 | 257 | 46.92 | 66.28 | 46.92 |
| Public, newspaper arm | 11 / 15 | 4 | 54.01 | 73.65 | 70.16 |

NES measures normalized text similarity. Strict NES assigns zero to a capped
page. The saved comparison credited partial assembly from four capped newspapers,
which explains the difference in delivered-text NES. The whole-page scorer already
excluded capped outputs. The [aggregate data](ovisocr3-full-20261129.json) includes
missed and added words and block-order measurements on delivered text. Owner
photographs have no scored block-order coverage under the existing scorer.

## Paired owner results

The [matched accuracy re-score](../ocr-scorable-photos.md) uses 95 scorable photographs and 27 scorable prints for both Ovis runs. The owner tables in this report preserve the original attempt panels.

The local proxy reads print and typescript with Apple Vision and handwriting and
mixed pages with Mac LightOnOCR-3 8-bit. It selects the reader by verified page
kind and reuses the original cached replies. The live Processor's classifier and
decisions to retry or fall back are outside this comparison. Intervals are
1,600-draw paired 95% bootstrap intervals in NES percentage points.

| Group | Pages | Ovis NES % | Local proxy NES % | Paired difference (95% interval) |
|---|---:|---:|---:|---:|
| All | 96 | 92.04 | 87.71 | +4.34 (+0.84 to +7.96) |
| Print | 28 | 91.60 | 80.54 | +11.06 (+3.96 to +19.79) |
| Typescript | 50 | 95.46 | 92.18 | +3.28 (−1.69 to +7.81) |
| Handwriting | 16 | 84.84 | 89.91 | −5.07 (−7.88 to −2.74) |
| Mixed | 2 | 70.48 | 58.72 | +11.77 |
| Forms and tables, overlapping | 4 | 75.33 | 40.85 | +34.48 |

On all 96, Mac Qwen3.5 9B scored 91.93% in the source CSV and Gemini 3.7 Flash
scored 96.73%. OvisOCR3's paired differences were +0.11 points (−2.30 to +3.25)
and −4.69 (−7.67 to −2.21), respectively. The four forms and two mixed pages
provide descriptive results. The owner set has no photographed newspaper reference.

## Public pages and newspaper crops

The full 895 was 15.84 points below cached LightOnOCR-3 (−17.68 to −14.04) and
29.83 below Gemini 3.7 Flash (−32.04 to −27.62). Caps occurred on 257 whole pages,
each at 8,192 output tokens. A descriptive test for an exactly repeating 120-word
suffix, shifted by one to fifty whitespace tokens, flagged 135 capped replies
and zero of 623 successful replies.

| Newspaper reader | Complete / attempted | Strict NES % | Delivered NES % | Words missed / added per 100 | Order error % | Matched blocks |
|---|---:|---:|---:|---:|---:|---:|
| OvisOCR3 BF16 | 11 / 15 | 54.01 | 70.16 | 12.96 / 22.37 | 15.66 | 264 / 386 |
| PaddleOCR-VL 1.6 BF16 | 11 / 15 | 61.65 | 76.67 | 10.46 / 3.23 | 9.84 | 265 / 386 |
| Apple Vision crop attempt | 15 / 15 | 29.25 | 29.25 | 57.07 / 5.51 | 29.36 | 123 / 383 |

Both model arms read the same 948 crop images in the same order, including 55
outside-line cuts. They assembled regions on 14 pages and used whole-page input
on one layout-gated page. OvisOCR3 capped five crops on four pages. PaddleOCR
capped three crops and its whole-page fallback. The strict Ovis–Paddle difference
was −7.64 points (−29.78 to +9.87). Vision completed one region assembly and fell
back on the other 14 pages. Thirteen fell back after a region error. The
[earlier PaddleOCR 4-bit pilot](paddleocr-newspaper-crop-pilot.md) used a separate
75-crop plan for one scan. The November full plan used 77 crops for that scan.
No hosted Inkling crop requests were made.

Common preparation took 400.09 s for the 15 pages. Recorded read wall times,
including model load and the whole-page fallback, were about 451 s for OvisOCR3
and 294 s for PaddleOCR. OvisOCR3's whole-page run took 3,339 s on the public 880
after load, and the restored owner checkpoint recorded 210 s after load. These
Colab runs used different concurrency settings. They give deployment context
alongside the matched scores. Per-arm Colab unit charges were unavailable.

## Public output-budget recovery

On the Mac, the BF16 reader replayed eight frozen public whole pages at
8,192 and 16,384 output tokens. The sample uses two capped pages in each of
L6 and N4. Each stratum contributes one with the exact repeating suffix and
one without it. Each capped page has a distinct successful control from
the same stratum, matched as closely as possible by reference word count.

| Group | Pages | Finished at 8,192 | Finished at 16,384 | Mean read time at 8,192 | Mean read time at 16,384 |
|---|---:|---:|---:|---:|---:|
| Prior caps | 4 | 0 | 0 | 144.8 s | 283.5 s |
| Successful controls | 4 | 4 | 4 | 5.5 s | 5.5 s |

All four controls returned identical text at both budgets, at 15.87% strict
NES. The extended budget nearly doubled time on the capped pages and recovered
zero of them. The whole pilot peaked at 4.51 GiB of process footprint. This
selected sample supports retaining the existing reply limit. It describes the
tested cases and leaves the broader recovery rate uncertain.

## Mac photographs

On the 18 GiB M3 Pro with macOS 27.2.1 and mlx-vlm 0.7.4, the same BF16 snapshot
and prompt read the same 96 staged JPEGs with reasoning disabled and a 4,096-token
output limit. It completed 95 of 96, with one typescript cap. The runtime loaded
in 1.3 s, inference took 1,163 s in total, and requests took 10.98 s at the median
and 21.24 s at the 95th percentile. The peak physical process footprint was
4.56 GiB and peak MLX allocation was 2.93 GiB. The standalone run was on a
shared Mac. A short unit-test build overlapped a small part of it.

| Group | Complete / attempted | Mac OvisOCR3 NES % | Apple Vision NES % | Mac LightOnOCR-3 NES % |
|---|---:|---:|---:|---:|
| All | 95 / 96 | 92.07 | 83.07 | 89.17 |
| Print | 28 / 28 | 91.75 | 80.54 | 87.98 |
| Typescript | 49 / 50 | 95.46 | 92.18 | 90.81 |
| Handwriting | 16 / 16 | 84.65 | 60.58 | 89.91 |
| Mixed | 2 / 2 | 71.15 | 70.84 | 58.72 |
| Forms and tables, overlapping | 4 / 4 | 75.29 | 40.85 | 44.96 |

The Mac print gain over Vision was +11.21 points (+4.00 to +19.98). Typescript
was +3.28 (−1.70 to +7.82) against Vision and +4.64 (+0.73 to +8.98) against
LightOnOCR-3. Handwriting was −5.26 (−8.33 to −2.80) against LightOnOCR-3.
Overall, OvisOCR3 was +0.14 (−2.30 to +3.28) against Mac Qwen3.5 9B.
Forms and mixed pages remain small groups.

On the matched 16-page timing set, OvisOCR3's standalone median was 8.81 s.
Earlier readings on the same Mac and pages took a median of 0.19 s for Apple
Vision, 23.50 s for LightOnOCR-3 8-bit and 33.73 s for Qwen3.5 9B 4-bit, with
model loading timed separately. Each reader keeps its established prompt and
image processing. [Same-page timing benchmark](../ocr-time-like-for-like.md).

The managed build read those 16 pages inside the windowless Processor test
process through the same page override and worker used by Process Files. The
app encoder passed every frozen JPEG through byte for byte. All 16 transcriptions
matched after trimming outer whitespace and scored 85.00% strict NES on this
smaller, harder group. The median was 8.47 s and the 95th percentile was
18.57 s. The worker peaked at 3.92 GiB with Processor running. Its first
synthetic read took 7 s including load. Installation took 31 s using a cache of
the 1.73 GB weights. The two Mac environments used mlx-vlm 0.7.4. The
standalone environment used MLX 0.32.3 and Transformers 5.18.0, and the managed
environment used MLX 0.32.4 and Transformers 5.24.0.

The one typescript page that capped in the standalone photo run was an extra
app probe. The app's existing retry produced a complete reply in 18.87 s,
at 48.57% NES. The full 96-photo score and the 16-page timing comparison keep
that probe outside their totals.

## Processor route

OvisOCR3 is offered for individual photo pages on Apple Vision runs in Process
Files. It uses the measured BF16 snapshot and publisher prompt in the managed
worker with a 2,400-pixel input limit and 4,096-token output limit. The request
uses the selected page alone. If the local read fails, the existing Apple
Vision retry handles that page. The run's Reader and tagging settings govern
the rest of the workflow.

Print had the clearest accuracy gain over Vision. Typescript scored close
to the higher-memory Qwen3.5 9B on this panel. LightOnOCR-3 led on handwriting.
The 895 public pages provide evidence against promoting OvisOCR3 to general
batch OCR. Photographed newspapers belong to their own reference and layout
comparison. [Processor handbook](../../REFERENCE.md#local-model-benchmarks).

## Measurement card

- **Truth.** The owner-photo reference combines Claude Opus 5.5 and Gemini 3.8 Flash
  drafts. The owner resolved disagreements, spot-checked agreed text blind and reviewed
  disputes on the handwriting panel with typed controls. Some agreed text remains
  unchecked. The Gemini 3.7 Flash comparator shares a reference drafter's family,
  so shared mistakes can favor it. The public references are the source datasets'
  frozen transcriptions, including NewsBench for the newspaper arm. Their transcription
  conventions vary by source. [Owner truth record](../ocr-truth.md) ·
  [Handwriting review](../ocr-hands-rescore.md) · [Public corpus record](README.md)
- **Selection.** The parent owner draw used seed 41, one page per document, stratified
  by date and kind. Apple Vision 26.6 read the candidates. The draw replaced 19 pages
  with fewer than 20 Vision words, including four tagged handwritten, so the photo
  results apply to pages that passed a Vision screen. The full public set uses the
  frozen seeded draw across 15 strata. Its Vision sanity checks flagged possible
  image/reference problems for review, and the later Ovis results played no part in
  choosing pages. [Owner draw](../ocr-truth.md#the-draw) ·
  [Public sampling and exclusions](README.md#what-is-frozen)
- **Comparison.** The Colab and Mac whole-photo runs each attempted the same 96 images,
  with different reply limits and runtimes. The later paired accuracy comparison uses
  95 photos, including 27 prints, after excluding one uncorrectable print reference
  from every route. The 895 public attempts comprise 880 whole pages and 15 newspaper
  pages. The two BF16 newspaper arms used the same crop plan of 948 images, including
  55 outside-line cuts, with 14 region-assembled pages and one planned whole-page
  fallback. Vision's attempted crop route fell back on 14 pages. The strict score
  counts capped pages as zero, and order scoring has no coverage on the owner photos.
  [Paired scorable-photo scores](../ocr-scorable-photos.md)
- **Noise.** The original score intervals resample matched pages with 1,600 draws.
  The owner-panel rerun reference is 0.49 NES points, derived from repeated Gemini
  reads. No same-settings Ovis rerun established its own floor on either full set.
  The Mac–Colab comparison and the eight-page token-budget replay changed settings.
  Intervals spanning zero leave the lead unresolved, including Ovis versus Paddle
  on the 15 newspaper pages. Two mixed photos and four form or table photos give
  descriptive results. [Historical rerun measurements](../ocr-rerun-noise.md)
- **Scope.** These measurements cover the screened photographs and the frozen public
  scans, with a separate crop comparison on public newspapers. They leave performance
  on photographed newspapers, on photos that fail the Vision screen and on live
  automatic routing open. The effect of the saved managed retry reply was measured
  in a separate replay.
  [Selective rereading and retry replay](../ocr-selective-retry.md)

## Measurement record

The private source is the November 29 comparison under the project's benchmark
artifacts. The corrected receipt matches the whole and crop archives. Per-page
image hashes, model identity, and full set coverage were checked against the
staged manifests. The crop hashes were checked against the frozen Processor
plan. `ovisocr3_report.py` verifies the relevant receipts and reproduces the
committed aggregate and paired intervals using the saved scores and existing
bench baselines. `ovisocr3_mac.py` reproduces the offline standalone screening
against the staged copies. Keep source photographs, transcripts, and raw answers
in the private benchmark area.

The Debug build, Processor's synthetic two-page smoke, 20 Processor unit
tests, 13 ArchiveOCRBench tests, the managed-reader contract and the off-screen
Settings test passed. The managed-reader test script then hit the existing
model-seam lint on `CodexWindowTransport.swift`, which the baseline has as well.
