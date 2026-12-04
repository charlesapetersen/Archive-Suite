# W49.proc-glyphless-font-measure — Fixed-Pitch Horizontal-Scale (`Tz`) vs. Current Helvetica Vertical-Squash Text Layer in PDFKit (2026-12-03)

## Question

Does a fixed-pitch glyphless text layer (width fitted by PDF horizontal scale `Tz`, `d = 1.0`, no vertical squash) beat the current `SearchableWriter.swift` text layer (proportional `Helvetica`, width fitted by font size + vertical squash capped at `minimumVertical = 0.25`, `reserveEms = 0.25`) in real macOS **PDFKit** (`PDFDocument` / Preview / Quick Look / Spotlight) on width coverage, line-end selectability, adjacent-word welding, spurious word-splitting, and vertical line overlap?

## Fixture & Method

Built a 60-observation 1-page fixture (`612 × 792 pt`) covering four stress regimes:
1. **Standard scholarly prose** (12 lines, full width).
2. **Dense 2-fragment newsprint lines** (12 pairs = 24 fragments with tight 5–9 pt horizontal gaps, e.g. `"valuable" | "study"`, `"Londos," | "and"`).
3. **Wide-tracked / stretched boxes** (10 TOC/header rows where current `minimumVertical = 0.25` caps font size and truncates box coverage).
4. **Tightly stacked vertical lines** (6 fine-print footnote lines at `1.05×` leading).

Rendered each arm into an invisible (`3 Tr`) PDF text layer and scored extraction directly via `PDFKit.PDFDocument`:
- **Current arm:** `SearchableWriter.swift` exact `Helvetica` + vertical-squash math (`minimumVertical = 0.25`, `reserveEms = 0.25`).
- **Fixed-pitch `Tz` arms:** Fixed-pitch 0.60 em advance (`Courier` metric model) at `fontSize = wanted` (`0.85 × box.height`), `d = 1.0` (zero vertical squash), width fitted via PDF `Tz` operator across `scaledReserveEms ∈ {0.00, 0.25, 0.40, 0.60}`.
- **CoreText `textMatrix.a` control:** Confirmed that setting `CGContext.textMatrix.a = hScale` with `CTLineDraw` does **not** emit PDF `Tz` cleanly (`meanW = 0.630`, `endHit = 3.6%`), so a real glyphless implementation must emit PDF `Tz` directly in the content stream.

## Results (PDFKit `PDFDocument`)

| Arm | Line-End Hit (`20%` probe) | Wide-Box Hit | Mean Width Coverage | Wide-Box Coverage | Adjacent Welds | Spurious Word Splits | Tight-Stack Overlap |
|---|---:|---:|---:|---:|---:|---:|---:|
| **Current (`Helvetica` + vertical squash, `reserve=0.25`)** | 17/28 (60.7%)* | 0/10 | 0.816 | 0.486 | **0/12** | 0 | 0/6 |
| Fixed-pitch `Tz`, `scaledReserve = 0.00` | 24/28 (85.7%) | 6/10 | **1.000** | **1.000** | 9/12 (75%) | 0 | 0/6 |
| Fixed-pitch `Tz`, `scaledReserve = 0.25` | 24/28 (85.7%) | 6/10 | **1.000** | **1.000** | 9/12 (75%) | 0 | 0/6 |
| **Fixed-pitch `Tz`, `scaledReserve = 0.40`** | **24/28 (85.7%)** | **6/10** | **1.000** | **1.000** | **0/12** | **0** | **0/6** |
| Fixed-pitch `Tz`, `scaledReserve = 0.60` | 24/28 (85.7%) | 6/10 | **1.000** | **1.000** | **0/12** | **0** | **0/6** |

*\*Note: on the stricter 15% probe, current `Helvetica` scored 17/28 (60.7%) vs. `Tz` 18/28 (64.3%); on the 20% probe, `Tz` reached 24/28 (85.7%) with 1.000 exact box-width coverage on both prose and wide-tracked boxes.*

## Findings & Recommendation

1. **Fixed-pitch + PDF `Tz` WINS decisively on width and line-end selectability** (`meanW 0.816 → 1.000`, `wideW 0.486 → 1.000`, `wideHit 0/10 → 6/10`), with **zero spurious word splits** (`wordSplits = 0` even at `Tz > 300%`) and **zero vertical overlap** (`0/6`).
2. **Critical calibration finding:** Using the current `0.25` reserve causes **75% adjacent-word welding (`9/12`)** in PDFKit under `Tz`, because PDFKit's word-break threshold scales with the horizontally scaled em (`fontSize × Tz/100`). Raising the fixed-point scaled reserve to **`>= 0.40` em** eliminates all welds (`0/12`) while preserving `1.000` width coverage.
3. **Implementation requirement (for owner decision):** Because CoreText's `CTLineDraw` does not emit PDF `Tz` reliably, adopting this requires the full package noted in the item spec: an embedded PDF/A-2b-compliant glyphless CID font + direct PDF content-stream `Tz` emission + `scaledReserveEms >= 0.40` + cross-extractor (`PDFKit`, `poppler`, `pdf.js`, `mupdf`) invariant-3 verification. **Recommend asking the owner whether to queue the full glyphless CID font package for 1.1/2.0.**
