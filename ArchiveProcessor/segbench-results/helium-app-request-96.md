# Gemini Helium (Low) with the app's OCR request on the owner's 96 (W52.bench-helium-policy-and-parity)

Owner-requested `$0` subscription parity check (2026-12-18) running **`gemini-helium-low`** through `agy` with the exact same app classify/rotate/transcribe prompt (`OCRPrompt.build`), 2,048 px quality-0.85 JPEG (`ImageEncoding.loadImageAsJPEG`), and Swift parser (`OCRPrompt.parseResponse`) used by [`hydrogen-app-request-96.md`](hydrogen-app-request-96.md). Compares directly against the cached `gemini-4-hydrogen-low` app-request and panel-request readings.

## Verdict

**App-request parity (`gemini-helium-low` vs. `gemini-4-hydrogen-low`):** -0.30 NES points on 96 pages (95% bootstrap -0.82 to +0.09; permutation p 0.214): **tie**. Against Gemini 3.8 Flash's cloud-panel reading on pages both answered: -0.62 NES points on 94 pages (95% bootstrap -2.14 to +0.82; permutation p 0.481): **tie**. Against Hydrogen's subscription panel request: -1.25 NES points on 96 pages (95% bootstrap -2.53 to -0.36; permutation p 0.003): **behind**. Against Hydrogen's AI Studio panel reading: -1.53 NES points on 96 pages (95% bootstrap -3.08 to -0.36; permutation p 0.009): **behind**.

| | Helium, app request (subscription) | Hydrogen, app request (subscription) | Hydrogen, panel request (subscription) | Hydrogen, panel request (AI Studio API) | Gemini 3.8 Flash, panel request (OpenRouter) |
|---|---:|---:|---:|---:|---:|
| pages answered | 96/96 | 96/96 | 96/96 | 96/96 | 94/96 |
| NES on the pages answered | 95.96 | 96.26 | 97.22 | 97.49 | 96.73 |
| NES, all 96 (failure = 0) | 95.96 | 96.26 | 97.22 | 97.49 | 94.72 |
| hand pages, NES (16, failure = 0) | 95.78 | 95.42 | 95.55 | 94.82 | 95.81 |

- Helium app less Hydrogen app, failures counted as 0: -0.30 NES points on 96 pages (95% bootstrap -0.82 to +0.09; permutation p 0.214): **tie**.
- Helium app less 3.8 Flash, failures counted as 0: +1.25 NES points on 96 pages (95% bootstrap -1.34 to +4.49; permutation p 0.420): **tie**.
- Helium app less Hydrogen app on the 16 hand pages: +0.36 NES points on 16 pages (95% bootstrap -0.81 to +1.44; permutation p 0.543): **tie**.
- Helium app less 3.8 Flash on the 16 hand pages: -0.04 NES points on 16 pages (95% bootstrap -1.27 to +1.00; permutation p 0.953): **tie**.
- Helium app less Hydrogen app on typewritten pages: -0.04 NES points on 50 pages (95% bootstrap -0.24 to +0.14; permutation p 0.675): **tie**.
- Helium app less Hydrogen app on printed pages: -1.02 NES points on 28 pages (95% bootstrap -2.61 to -0.08; permutation p 0.039): **behind**.

| kind | pages | Helium app (sub) | Hydrogen app (sub) | Hydrogen panel (sub) | Hydrogen panel (API) | 3.8 Flash panel |
|---|---:|---:|---:|---:|---:|---:|
| handwritten | 16 | 95.78 (16) | 95.42 (16) | 95.55 (16) | 94.82 (16) | 95.81 (16) |
| mixed | 2 | 71.33 (2) | 73.43 (2) | 78.16 (2) | 75.76 (2) | 77.06 (2) |
| printed | 28 | 95.24 (28) | 96.26 (28) | 96.36 (28) | 98.03 (28) | 94.74 (26) |
| typewritten | 50 | 97.41 (50) | 97.45 (50) | 98.99 (50) | 98.92 (50) | 98.85 (50) |

The app's header parsed on **96/96** pages (document_continuation 50, document_start 46; rotations: {'0': 96}).
Speed & tokens: Helium app median **29.7s/page** (41,379 thinking tokens, 92,188 output tokens) vs. Hydrogen app median **11.5s/page** (37,334 thinking tokens, 87,441 output tokens). Quota delta across the shared Antigravity bucket: weekly -0.3%, 5h -1.1%. Paid API spend: **$0.0000**.

## Original pages (96, excluding the agreement-only letters)

| route | completed / attempted / 96 | NES % | chrF2 % | words missed % | words added % | cost / page |
|---|---:|---:|---:|---:|---:|---:|
| gemini-helium-app · Antigravity subscription, app OCR request | 96/96/96 | 95.96 | 97.47 | 2.16 | 1.67 | $0.0000 (subscription; no published API price) |

## Measurement card

- **Truth.** The adjudicated 96 (`ocr_panel.TRUTH`, with its corrections and the owner's handwriting sheet). Its drafter is Gemini 3.8 Flash (panel prompt); both Hydrogen and Helium are drafter relatives.
- **Selection.** The frozen 96; exact same 2,048 px q=0.85 JPEGs and `OCRPrompt.build` SHA-256 as `W46.p22-hydrogen-shipped-routes`.
- **Verification.** Every receipt verified `model_reported == 'gemini-helium-low'` and `image_reads == 1` with `read_file`-only tool contract.
- **Noise.** n = 96, paired page bootstrap (10,000); `W46.ocr-rerun-noise` floor (0.49 NES points).
- **Scope.** Owner 96 app-request parity check only (unlocks downstream `W52.proc-gemini-helium-language-routing`). Does not add Helium to `ArchiveOCRBench` main tables (895-page public baseline skipped per owner 2026-12-18).
