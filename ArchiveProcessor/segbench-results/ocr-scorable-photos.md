# Matched OCR on 95 scorable photographs and 27 scorable prints

The owner could not correct the reference for one photographed print, p081. The paired accuracy comparison excludes that page from every route. The original 96 attempts and 28 print attempts remain in the studies' time, cost and completion records. The 27 prints are a subset of the 95 photographs.

- **GPT versus Gemini.** GPT trailed Gemini 3.7 Flash by 1.93 points across 95 scorable photos and by 0.89 points on the 94 both answered. On 27 prints the gap was 1.71 points and the interval crossed zero.
- **Ovis versus Vision.** Mac Ovis gained 9.91 points on the 27 prints (+2.36 to +18.65), compared with 11.21 points on the original 28. Colab Ovis gained 9.89 points on the same 27. The Mac and Colab routes are separate runs with different token caps.
- **OCRia and the print controls.** OCRia trailed Vision by 9.51 points across all scorable photos. On scorable prints, the intervals for Tesseract and LightOnOCR versus Vision, and for Tesseract contrast versus its raw input, all cross zero.

## Matched accuracy

Strict normalized edit similarity (NES) gives a failed read zero. The both-answered columns use the same successful pages for each reader. Gaps subtract the comparator's score from the reader's score, in percentage points.

| Set | Reader | Comparator | Strict pairs | Reader NES | Comparator NES | Strict gap [95% interval] | Both answered | Reader NES | Comparator NES | Answered gap [95% interval] |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| All scorable photos | GPT-6.2 Sol (low) | Gemini 3.7 Flash (gateway) | 95 | 94.83% | 96.76% | -1.93 [-4.58, -0.15] | 94 | 95.84% | 96.73% | -0.89 [-2.14, -0.05] |
| All scorable photos | Mac OvisOCR3 BF16 | Apple Vision | 95 | 92.21% | 83.61% | +8.60 [+4.56, +12.68] | 94 | 93.19% | 83.56% | +9.63 [+6.30, +13.41] |
| All scorable photos | Mac OvisOCR3 BF16 | Mac LightOnOCR-3 8-bit | 95 | 92.21% | 89.15% | +3.06 [+0.27, +6.07] | 94 | 93.19% | 89.79% | +3.40 [+0.66, +6.49] |
| All scorable photos | Mac OvisOCR3 BF16 | Mac Qwen3.5 9B 4-bit | 95 | 92.21% | 91.95% | +0.27 [-2.32, +3.30] | 93 | 93.12% | 93.63% | -0.51 [-2.40, +1.51] |
| All scorable photos | Colab OCRia-nano-1 CPU | Apple Vision | 95 | 74.10% | 83.61% | -9.51 [-14.52, -4.67] | 95 | 74.10% | 83.61% | -9.51 [-14.52, -4.67] |
| All scorable photos | Tesseract 5.5.3 | Apple Vision | 95 | 67.90% | 83.61% | -15.71 [-20.45, -11.00] | 94 | 68.63% | 83.60% | -14.98 [-19.58, -10.35] |
| All scorable photos | Tesseract 5.5.3 with contrast | Tesseract 5.5.3 | 95 | 68.05% | 67.90% | +0.14 [-2.05, +2.16] | 94 | 68.53% | 68.63% | -0.09 [-2.22, +1.89] |
| All scorable photos | Mac LightOnOCR-3 8-bit | Apple Vision | 95 | 89.15% | 83.61% | +5.54 [+1.45, +9.77] | 95 | 89.15% | 83.61% | +5.54 [+1.45, +9.77] |
| All scorable photos | Colab OvisOCR3 BF16 | Vision / LightOnOCR by verified kind | 95 | 92.23% | 88.29% | +3.93 [+0.39, +7.51] | 94 | 93.21% | 88.30% | +4.91 [+2.09, +8.22] |
| All scorable photos | Colab OvisOCR3 BF16 | Apple Vision | 95 | 92.23% | 83.61% | +8.61 [+4.55, +12.69] | 94 | 93.21% | 83.56% | +9.64 [+6.30, +13.41] |
| All scorable photos | Colab OvisOCR3 BF16 | Mac LightOnOCR-3 8-bit | 95 | 92.23% | 89.15% | +3.07 [+0.29, +6.06] | 94 | 93.21% | 89.79% | +3.42 [+0.68, +6.48] |
| All scorable photos | Colab OvisOCR3 BF16 | Mac Qwen3.5 9B 4-bit | 95 | 92.23% | 91.95% | +0.28 [-2.29, +3.30] | 93 | 93.14% | 93.63% | -0.50 [-2.36, +1.51] |
| All scorable photos | Colab OvisOCR3 BF16 | Gemini 3.7 Flash (gateway) | 95 | 92.23% | 96.76% | -4.54 [-7.56, -2.00] | 94 | 93.21% | 96.73% | -3.53 [-5.49, -1.58] |
| Scorable print | GPT-6.2 Sol (low) | Gemini 3.7 Flash (gateway) | 27 | 93.26% | 94.97% | -1.71 [-5.50, +0.48] | 27 | 93.26% | 94.97% | -1.71 [-5.50, +0.48] |
| Scorable print | Mac OvisOCR3 BF16 | Apple Vision | 27 | 92.25% | 82.34% | +9.91 [+2.36, +18.65] | 27 | 92.25% | 82.34% | +9.91 [+2.36, +18.65] |
| Scorable print | Mac OvisOCR3 BF16 | Mac LightOnOCR-3 8-bit | 27 | 92.25% | 87.88% | +4.37 [-1.27, +10.56] | 27 | 92.25% | 87.88% | +4.37 [-1.27, +10.56] |
| Scorable print | Mac OvisOCR3 BF16 | Mac Qwen3.5 9B 4-bit | 27 | 92.25% | 92.88% | -0.63 [-5.51, +4.47] | 27 | 92.25% | 92.88% | -0.63 [-5.51, +4.47] |
| Scorable print | Colab OCRia-nano-1 CPU | Apple Vision | 27 | 61.84% | 82.34% | -20.50 [-33.94, -7.24] | 27 | 61.84% | 82.34% | -20.50 [-33.94, -7.24] |
| Scorable print | Tesseract 5.5.3 | Apple Vision | 27 | 79.98% | 82.34% | -2.36 [-10.46, +6.01] | 27 | 79.98% | 82.34% | -2.36 [-10.46, +6.01] |
| Scorable print | Tesseract 5.5.3 with contrast | Tesseract 5.5.3 | 27 | 79.02% | 79.98% | -0.95 [-2.76, +0.48] | 27 | 79.02% | 79.98% | -0.95 [-2.76, +0.48] |
| Scorable print | Mac LightOnOCR-3 8-bit | Apple Vision | 27 | 87.88% | 82.34% | +5.54 [-2.53, +14.43] | 27 | 87.88% | 82.34% | +5.54 [-2.53, +14.43] |
| Scorable print | Colab OvisOCR3 BF16 | Apple Vision | 27 | 92.23% | 82.34% | +9.89 [+2.36, +18.60] | 27 | 92.23% | 82.34% | +9.89 [+2.36, +18.60] |

## Historical results and membership

The original reports retain their all-attempt scores, timings, failures and billing. The historical GPT 95 both-answered pairs were selected by reply status, and the 95 scorable photos are selected by reference quality. The excluded print was outside the 18-photo Ovis and Soma pilot, the six Sonnet pilot prints, and the forms and tables, handwriting, mixed and typescript groups. The Sonnet print ranked 14th of 28 under that pilot's hash order. The 22-page printed public pilot has published transcriptions and separate membership.

[GPT subscription](gpt-subscription-ocr.md) · [Sonnet pilot](gateway-gpt-claude.md) · [Full Ovis](bench-corpus/ovisocr3-full-20261129.md) · [Ovis photo pilot](bench-corpus/ovisocr3-owner-photo-pilot.md) · [OCRia and Soma](bench-corpus/colab-benchmark-gaps-20261129.md) · [Printed panel](bench-corpus/printed-panel-results.md)

## Measurement card

- **Truth.** The owner reference uses Claude Opus 5.5 and Gemini 3.8 Flash drafts with owner adjudication of disagreements and later checks of selected spans. Gemini 3.7 Flash shares a drafter family. The pair matrix sets p081 apart because its reference could not be corrected. [Reference construction and audits](ocr-truth.md) · [Pair matrix](ocr-pair-matrix.md)
- **Selection.** The original photo draw replaced pages where Vision found fewer than 20 words. The re-score uses the frozen membership and verified page kinds with the same reference exclusion for every pair.
- **Comparison.** Replays the fingerprint-checked GPT and gateway Gemini replies, the saved Colab Ovis BF16 8,192-token and OCRia-nano-1 1.0.0 CPU score records, the Mac Ovis BF16 4,096-token replies, the pinned Tesseract 5.5.3 raw and contrast scores, and the original Vision, LightOnOCR-3 8-bit and Qwen3.5 9B 4-bit baseline CSV. The Colab kind proxy applies Vision to prints and typescripts and LightOnOCR to handwritten and mixed pages.
- **Noise.** Intervals resample matched pages with 10,000 draws and seed 0, against fixed references. The owner panel's Vision rerun floor is 0.49 points. The intervals leave out shared reference errors and differences between repeated model runs.
- **Scope.** These figures describe whole-page transcription on the owner photographs. The public comparisons, page layout and production routing decisions are outside this re-score. All comparisons used saved data and incurred $0 in new charges.

Regenerate the table with `ArchiveProcessor/scripts/segbench/ocr_scorable_photos.py <private-artifact-root>` in the OCR scorer environment. The command outputs aggregate rows only.
