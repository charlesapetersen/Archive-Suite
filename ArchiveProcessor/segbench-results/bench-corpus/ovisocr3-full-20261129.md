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

## Measurement record

The private source is the November 29 comparison under the project's benchmark
artifacts. The corrected receipt matches the whole and crop archives. Per-page
image hashes, model identity, and full set coverage were checked against the
staged manifests. The crop hashes were checked against the frozen Processor
plan. `ovisocr3_report.py` verifies the relevant receipts and reproduces the
committed aggregate and paired intervals using the saved scores and existing
bench baselines. The Mac measurement and public budget pilot are still underway
at this checkpoint.
