# Gemini 4 Hydrogen with the app's OCR request on the owner's 96 (W46.p22-hydrogen-shipped-routes)

The shipped OpenRouter configuration sends `google/gemini-4-hydrogen` the app's classify, rotate and transcribe prompt (`OCRPrompt.build`) with a 2,048 px quality-0.85 JPEG (`ImageEncoding.loadImageAsJPEG`) at Low reasoning, and keeps the text `OCRPrompt.parseResponse` returns. On the owner's instruction (2026-12-10) the check ran on the Google subscription: `agy`, Gemini 4 Hydrogen (Low), $0 of real money, with the prompt, upload JPEG and parser compiled from the shipped sources (`scripts/segbench/ocr_app_request.swift`, `ocr_hydrogen_app_request.py`). The app encoder received the frozen panel JPEGs. A second subscription arm used the panel's transcription prompt on the original 2,400 px panel JPEGs.

## Verdict

The app's request ties Gemini 3.8 Flash's cloud-panel reading on the pages both answered (-0.31 NES points on 94 pages (95% bootstrap -1.86 to +1.19; permutation p 0.662): **tie**). On this panel it scored lower than the panel request on the same model and subscription route (-0.95 NES points on 96 pages (95% bootstrap -2.23 to -0.01; permutation p 0.062): **behind**), mostly on typewritten pages (97.45 against 98.99). The subscription and AI Studio readings of the panel request tie (-0.27 NES points on 96 pages (95% bootstrap -1.25 to +0.33; permutation p 0.867): **tie**). The live matched OpenRouter comparison remains unmeasured.

| | Hydrogen, app request (subscription) | Hydrogen, panel request (subscription) | Hydrogen, panel request (AI Studio API) | Gemini 3.8 Flash, panel request (OpenRouter) |
|---|---:|---:|---:|---:|
| pages answered | 96/96 | 96/96 | 96/96 | 94/96 |
| NES on the pages answered | 96.26 | 97.22 | 97.49 | 96.73 |
| NES, all 96 (failure = 0) | 96.26 | 97.22 | 97.49 | 94.72 |
| hand pages, NES (16, failure = 0) | 95.42 | 95.55 | 94.82 | 95.81 |

- App request less 3.8 Flash, failures counted as 0: +1.55 NES points on 96 pages (95% bootstrap -1.06 to +4.84; permutation p 0.339): **tie**.
- App request less 3.8 Flash on the 16 hand pages: -0.39 NES points on 16 pages (95% bootstrap -2.02 to +0.83; permutation p 0.681): **tie**.
- App request less the AI Studio panel reading: -1.23 NES points on 96 pages (95% bootstrap -2.78 to -0.03; permutation p 0.082): **behind**.

| kind | pages | Hydrogen app request, subscription | Hydrogen panel request, subscription | Hydrogen panel request, AI Studio | 3.8 Flash panel request |
|---|---:|---:|---:|---:|---:|
| handwritten | 16 | 95.42 (16) | 95.55 (16) | 94.82 (16) | 95.81 (16) |
| mixed | 2 | 73.43 (2) | 78.16 (2) | 75.76 (2) | 77.06 (2) |
| printed | 28 | 96.26 (28) | 96.36 (28) | 98.03 (28) | 94.74 (26) |
| typewritten | 50 | 97.45 (50) | 98.99 (50) | 98.92 (50) | 98.85 (50) |

The app's header parsed on every page (document_start 47, document_continuation 49; rotation 0 on all, the frozen JPEGs being upright). agy reported 37,334 thinking tokens on the 96 and a median of 11.5 seconds a page; its token counts include the CLI's own preamble.

## Original pages (96, excluding the agreement-only letters)

| route | completed / attempted / 96 | NES % | chrF2 % | words missed % | words added % | kind right % | cost / page |
|---|---:|---:|---:|---:|---:|---:|---:|
| gemini4-hydrogen-app · Antigravity subscription, app OCR request | 96/96/96 | 96.26 | 97.52 | 2.12 | 1.50 | — | $0.01139 (estimate: the AI Studio Hydrogen rate; $0 billed) |

## Measurement card

- **Truth.** The adjudicated 96 (`ocr_panel.TRUTH`, with its corrections and the owner's handwriting sheet). Its drafter is Gemini 3.8 Flash reading the panel's transcription prompt, so its layout conventions (tables as `|` rows, `*` bullets, no markdown) are the panel request's; the app's request asks for formatting as it appears and is scored against them. Hydrogen is a drafter's relative.
- **Selection.** The frozen 96; no page chosen by a route or by ABBYY text.
- **Comparison.** One model and route for the two subscription arms; the app arm differs in prompt, upload size (2,048 against 2,400 px) and JPEG quality (0.85 against 0.90), and the agy wrapper asks the model to read the image file first. The 3.8 Flash and AI Studio Hydrogen rows are cached panel-request readings. No 3.8 Flash reading with the app's request exists: the subscription does not serve 3.8 Flash, and the owner ruled out paid API without asking first. The OpenRouter pin, its 8,192-token cap, temperature and refusal mapping remain untested. Each page was read independently.
- **Noise.** n = 96, paired page bootstrap (10,000); W46.ocr-rerun-noise's floor, so a gap under 0.49 points or an interval across 0 is a tie.
- **Scope.** The owner's 96 only: Hydrogen itself is already on both sets (W46.ocr-hydrogen-complete), and the item asks for the shipped request on the 96. Whether the gap to the panel request comes from the prompt, the upload size or the truth's conventions is not settled here.
