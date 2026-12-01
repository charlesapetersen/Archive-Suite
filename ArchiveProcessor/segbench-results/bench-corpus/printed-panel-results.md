# Printed OCR on the frozen 22-page pilot

This comparison uses published page transcriptions for historical German, scanned US newspapers, Chinese and Devanagari print, and six pre-reform Russian pages from two titles. The Russian scans extend the pilot beyond the 895-page benchmark, whose Russian material is handwritten. All OCR ran locally for $0.

The earlier full-stratum results motivated the selection. Across 15 newspaper scans, Vision's Processor crop attempt scored 29.25% strict NES. MinerU's whole-page layout and reading route scored 96.80% on the same pages. On 40 Chinese print pages, GLM-OCR scored 62.37% with 28 complete and MinerU scored 91.12% with 40 complete. On Devanagari print, Qwen3.6 27B scored 63.3% versus CHURRO-3B's 91.97%, with CHURRO training overlap unresolved. Historical German is the control. Vision previously scored 75.34% on all 80 German pages. Those results use separate runs and, for the newspaper comparison, different layout methods. [November comparison](ovisocr3-full-20261129.md), [October open sweep](open-sweep-20261019.md), [November rerun](family-coverage-20261126.md).

## Findings

- **Pre-reform Russian.** LightOnOCR read all six pages and led at 96.34% strict NES, up 6.79 points over selected-language Vision (paired 95% interval +4.32 to +8.91). It missed about 12 words per 100 versus 29 for Tesseract and 46 for Vision. Tesseract reached 92.43%. All three Vision language settings scored 89.55%. LightOnOCR matched the reference counts for 94 of 136 yat letters and 370 of 392 hard signs within the corresponding pages. Tesseract matched 321 hard signs and Vision matched 15. These counts check letter presence without checking its position. The result supports using LightOnOCR on material like the two sampled titles.
- **Historical German control.** LightOnOCR scored 90.58%, with all four pages answered, versus 77.87% for selected-language Vision. The matched-block scorer covered eight of nine blocks for both readers and found zero order errors on the three order-scored pages.
- **Scanned newspapers.** Tesseract answered all four pages and missed fewer words than the other routes, at 38.26 per 100. Its matched-block order error was 44.94% with 44 of 108 blocks matched. LightOnOCR reached 48.54% strict NES with two capped pages. The zero order error on its two answered pages covers 32 of the 108 reference blocks. The sample leaves the broader newspaper choice uncertain.
- **Chinese and Devanagari.** Switching Vision from English to automatic raised strict NES by 47.56 points for Chinese and 64.50 for Devanagari. For Chinese, Vision automatic answered all four and missed 7.36 characters per 100. LightOnOCR had the higher NES at 63.01% with one cap and higher matched-block order error. For Devanagari, Vision automatic reached 71.24%, slightly above Tesseract and LightOnOCR on these four pages. The Cyrillic and Devanagari references supplied no eligible blocks under the order scorer’s rules.
- **Contrast and the owner control.** The contrast arm lost 0.92 NES points on the owner’s 28 print pages (−2.70 to +0.46) and gained 0.14 on all 96 (−1.99 to +2.16). It recovered one blank owner reply. The public intervals for contrast all include zero. On Chinese its NES rose by 7.57 points while the missed-character count rose from 46.03 to 58.47 per 100. The contrast experiment supports retaining the existing image preparation. The LightOnOCR print advantage over Vision on the 28 owner photographs is +7.44 points (−1.34 to +16.83).

The language setting already available in Processor accounts for the largest gains on Chinese and Devanagari. The LightOnOCR gain in the six Russian pages is a benchmark finding for those titles. A general print default would need broader confirmation on comparable pages from more titles.

## Public pilot

| Material | Reader | Answered | NES % | Missed / added per 100 | Order error % | Matched blocks | Order-scored pages | Paired NES points [95% interval] |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Pre-reform Russian | Vision English | 6/6 | 89.55 | 46.17 / 51.11 | — | 0/0 | 0 | — |
| Pre-reform Russian | Vision automatic | 6/6 | 89.55 | 46.17 / 51.11 | — | 0/0 | 0 | +0.00 [+0.00, +0.00] vs Vision English |
| Pre-reform Russian | Vision selected language | 6/6 | 89.55 | 46.17 / 51.11 | — | 0/0 | 0 | +0.00 [+0.00, +0.00] vs Vision automatic |
| Pre-reform Russian | Tesseract | 6/6 | 92.43 | 28.69 / 33.39 | — | 0/0 | 0 | +2.88 [+1.50, +4.23] vs Vision selected language |
| Pre-reform Russian | Tesseract with contrast | 6/6 | 92.33 | 28.85 / 33.55 | — | 0/0 | 0 | -0.11 [-0.22, +0.00] vs Tesseract |
| Pre-reform Russian | LightOnOCR-3 4B 8-bit | 6/6 | 96.34 | 11.79 / 10.22 | — | 0/0 | 0 | +6.79 [+4.32, +8.91] vs Vision selected language |
| Historical German | Vision English | 4/4 | 77.87 | 31.57 / 30.18 | 0.00 | 8/9 | 3 | — |
| Historical German | Vision automatic | 4/4 | 77.71 | 31.47 / 30.28 | 0.00 | 8/9 | 3 | -0.16 [-0.46, +0.00] vs Vision English |
| Historical German | Vision selected language | 4/4 | 77.87 | 31.57 / 30.18 | 0.00 | 8/9 | 3 | +0.16 [+0.00, +0.46] vs Vision automatic |
| Historical German | Tesseract | 4/4 | 76.66 | 32.87 / 27.29 | 0.00 | 8/9 | 3 | -1.21 [-7.43, +3.34] vs Vision selected language |
| Historical German | Tesseract with contrast | 4/4 | 75.85 | 32.27 / 26.89 | 0.00 | 8/9 | 3 | -0.81 [-4.74, +2.93] vs Tesseract |
| Historical German | LightOnOCR-3 4B 8-bit | 4/4 | 90.58 | 21.71 / 21.31 | 0.00 | 8/9 | 3 | +12.71 [+3.48, +22.33] vs Vision selected language |
| Scanned newspapers | Vision English | 4/4 | 22.11 | 73.90 / 2.81 | 7.94 | 31/108 | 3 | — |
| Scanned newspapers | Vision automatic | 4/4 | 24.48 | 72.17 / 3.20 | 5.43 | 38/108 | 4 | +2.37 [-0.00, +7.10] vs Vision English |
| Scanned newspapers | Vision selected language | 4/4 | 22.11 | 73.90 / 2.81 | 7.94 | 31/108 | 3 | -2.37 [-7.10, +0.00] vs Vision automatic |
| Scanned newspapers | Tesseract | 4/4 | 35.41 | 38.26 / 17.06 | 44.94 | 44/108 | 4 | +13.29 [-12.90, +37.44] vs Vision selected language |
| Scanned newspapers | Tesseract with contrast | 4/4 | 28.02 | 42.27 / 21.45 | 46.67 | 28/108 | 3 | -7.39 [-33.48, +11.19] vs Tesseract |
| Scanned newspapers | LightOnOCR-3 4B 8-bit | 2/4 | 48.54 | 66.77 / 0.33 | 0.00 | 32/108 | 2 | +26.42 [-23.00, +75.84] vs Vision selected language |
| Chinese print | Vision English | 4/4 | 5.14 | 99.20 / 3.37 | 28.57 | 16/27 | 2 | — |
| Chinese print | Vision automatic | 4/4 | 52.70 | 7.36 / 1.94 | 9.09 | 26/27 | 2 | +47.56 [+18.42, +76.47] vs Vision English |
| Chinese print | Vision selected language | 4/4 | 52.70 | 7.34 / 1.95 | 9.52 | 25/27 | 2 | +0.00 [+0.00, +0.00] vs Vision automatic |
| Chinese print | Tesseract | 4/4 | 35.12 | 46.03 / 10.58 | 32.14 | 18/27 | 2 | -17.58 [-35.50, -0.25] vs Vision selected language |
| Chinese print | Tesseract with contrast | 4/4 | 42.69 | 58.47 / 10.05 | 33.33 | 16/27 | 2 | +7.57 [-5.64, +26.28] vs Tesseract |
| Chinese print | LightOnOCR-3 4B 8-bit | 3/4 | 63.01 | 9.28 / 1.95 | 21.43 | 25/27 | 2 | +10.31 [-14.65, +46.67] vs Vision selected language |
| Devanagari print | Vision English | 4/4 | 6.74 | 100.00 / 28.68 | — | 0/0 | 0 | — |
| Devanagari print | Vision automatic | 4/4 | 71.24 | 19.93 / 29.98 | — | 0/0 | 0 | +64.50 [+59.17, +72.02] vs Vision English |
| Devanagari print | Vision selected language | 4/4 | 71.14 | 19.93 / 30.91 | — | 0/0 | 0 | -0.11 [-0.21, +0.02] vs Vision automatic |
| Devanagari print | Tesseract | 4/4 | 70.60 | 29.05 / 38.92 | — | 0/0 | 0 | -0.54 [-7.28, +9.21] vs Vision selected language |
| Devanagari print | Tesseract with contrast | 4/4 | 70.79 | 28.31 / 38.92 | — | 0/0 | 0 | +0.19 [-5.80, +5.93] vs Tesseract |
| Devanagari print | LightOnOCR-3 4B 8-bit | 4/4 | 67.64 | 23.46 / 32.03 | — | 0/0 | 0 | -3.50 [-5.32, -1.94] vs Vision selected language |

## Owner photographs

The table preserves the 96 and 28 attempt panels. Use the [95-photo and 27-print re-score](../ocr-scorable-photos.md) for matched accuracy comparisons among the owner controls.

| Material | Reader | Answered | NES % | Missed / added per 100 | Paired NES points [95% interval] |
| --- | --- | --- | --- | --- | --- |
| Owner 96 | Vision English (cached) | 96/96 | 83.07 | 9.82 / 6.30 | — |
| Owner print | Vision English (cached) | 28/28 | 80.54 | 7.10 / 3.99 | — |
| Owner 96 | Tesseract | 95/96 | 67.85 | 22.43 / 10.77 | -15.22 [-20.14, -10.50] vs Vision English (cached) |
| Owner print | Tesseract | 28/28 | 79.35 | 13.80 / 8.04 | -1.19 [-9.18, +7.17] vs Vision English (cached) |
| Owner 96 | Tesseract with contrast | 96/96 | 67.99 | 22.78 / 10.76 | +0.14 [-1.99, +2.16] vs Tesseract |
| Owner print | Tesseract with contrast | 28/28 | 78.43 | 14.28 / 8.57 | -0.92 [-2.70, +0.46] vs Tesseract |
| Owner 96 | LightOnOCR-3 4B 8-bit (cached) | 96/96 | 89.17 | 5.78 / 5.04 | +6.10 [+1.94, +10.35] vs Vision English (cached) |
| Owner print | LightOnOCR-3 4B 8-bit (cached) | 28/28 | 87.98 | 6.83 / 5.39 | +7.44 [-1.34, +16.83] vs Vision English (cached) |

## Measurement card

- **Truth.** The [manifest](printed-panel.jsonl) pins the original images, published transcriptions and staged JPEG bytes. The [895-page source record](README.md) describes the German, newspaper, Chinese and Devanagari transcriptions. The [pinned Russian dataset card](https://huggingface.co/datasets/nevmenandr/russian-old-orthography-ocr/blob/6f60636b812a7f5b49cd0d2f1ff66e8c59031278/README.md) documents the filename pairing. The preparation pass checked page identity and body order. Its Russian reference texts can reflow paragraphs and differ in punctuation or look-alike letters, and the publisher leaves its proofreading method unspecified. The [96 owner references](../ocr-truth.md) were adjudicated by the owner in the earlier truth project. The print pilot required no new transcription or owner review.
- **Selection.** Freeze four pages each from L8, L9, N5 and N6, ranked by SHA-256 of `W46.cyrillic-print-prep/<source>:<page_id>`. Take the first from each distinct collection, then fill by rank. The Russian pages were checked for source and transcription pairing. The Devanagari sample excludes confirmed CHURRO-DS test-image matches. Selection did not use per-page reader scores. L8 is the unchanged material control. The owner comparison uses all 96 frozen photographs, with the existing 28-page print category shown separately.
- **Comparison.** Vision's English, automatic and selected-language settings use the same 22 staged JPEGs, accurate recognition and language correction. The selected-language settings are `ru-RU`, `de-DE`, `en-US`, `zh-Hans,zh-Hant` and `hi-IN` by material. Both Tesseract arms use 5.5.3, `--oem 1 --psm 3`, `OMP_THREAD_LIMIT=1`, and the [tessdata_fast 4.1.0](https://github.com/tesseract-ocr/tessdata_fast/tree/4.1.0) files `rus`, `deu`, `eng`, `chi_sim+chi_tra` and `hin`, respectively. These two manually selected language routes assume the operator knows the language. The contrast arm converts the frozen JPEG to grayscale, applies Pillow's `ImageOps.autocontrast(cutoff=1)` and sends a lossless PNG at the same dimensions. LightOnOCR-3 4B uses the cached 8-bit MLX revision `e93084acf44a380776866b23b122f48fe47cab7f` and mlx-vlm 0.7.4. Its standard local route takes the same staged JPEG, resizes it to at most 2,048 pixels on the long side, and uses an empty prompt, greedy decoding and a 4,096-token limit. Capped replies count as failures. The owner comparison uses the earlier LightOnOCR readings of the same frozen JPEGs with those settings. The owner Tesseract runs use English on the frozen panel JPEGs. The owner Vision reading is the cached macOS 27.2 comparison on the same input bytes. No scans, references or replies were sent to a hosted reader.
- **Noise.** Gaps are paired within each material. Intervals resample pages with 10,000 draws and seed 0. Four to six pages per group give these intervals limited precision, and pages from the same source may share errors. The existing owner Vision rerun floor is 0.49 NES points. The public Vision runs used the bench guard on build 26B131, including a second reading of each page and the existing fixed English reference pages before and after each run.
- **Scope.** NES is normalized edit similarity after the benchmark's stratum-specific normalization, with zero for a blank or failed output. Missed and added token rates are unordered counts per 100 reference tokens. Chinese uses individual CJK characters. Order error measures rearrangement of matched blocks only, after omitting blocks shorter than three whitespace-delimited words. Always read the order figure with its matching coverage. Longer pages, other titles, photographed newspapers and text outside the published references can behave differently. The owner photographs have no block-order truth under the current scorer.

The six Russian pages give a screen for large reading differences within the two sampled titles. Character-count diagnostics use a per-page multiset of `ѣ і ѳ ѵ ъ` and their capitals, so they measure presence without verifying placement.

## Reproduction

Use the frozen public index and Pillow 13.0.0. Rebuild the [pilot manifest](printed-panel.jsonl) inputs with `corpus/printed_panel.py --cyrillic <pinned-reference-dir> prepare <scratch>`. The default Vision arm uses `ocr.swift` via `vision_guard.run`. For the two other Vision arms set `automaticallyDetectsLanguage` for the pilot images, or set their explicit language list as above. The guard's fixed English reference images keep the default settings. For LightOnOCR, pass the manifest IDs and JPEG hashes to `ocr_mac_local.collect` with `lightonocr-3-4b-mlx8`. For Tesseract, pass the staged JPEG or the contrast PNG to `tesseract stdin stdout --tessdata-dir <pinned-model-dir> -l <language> --oem 1 --psm 3`. Keep one text file per ID and an empty file for a completed blank or error. Run the existing scorer with `--baseline <matched-reply-dir>`. The [aggregate JSON](printed-panel-results.json) gives the metrics and paired intervals without publishing page contents.
