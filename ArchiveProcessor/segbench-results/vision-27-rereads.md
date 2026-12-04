# Apple Vision re-reads on macOS 27.2.1 — dewarp, enhancement, JPEG upgrade, and dating (`W46.vision-27-rereads`)

Re-read on **macOS 27.2.1 (26B131), arm64** with the same Vision binaries and defaults (`segbench-ocr` and `segbench-dewarp lines`, `.accurate`, language correction on, `en-US`). Every dated macOS 26.6 cache (`*-26.6`, `date-tagging/traceable/vision/txt/`) is kept untouched beside the new `*-27.2` sibling folders so no cached paid or cluster model replies are invalidated.

## 1. `truth-jpeg-upgrade` (15 JPEG originals vs. PDF images, both on macOS 27.2)

| OS pairing | n | PDF image NES | JPEG original NES | Δ (JPEG − PDF) | sharper (n) | upscaled (n) | 96-page mean: PDF → JPEG |
|---|---:|---:|---:|---:|---|---|---|
| macOS 26.6 (dated) | 15 | 0.889 | 0.847 | -0.042 | — | — | — |
| **macOS 27.2 (re-read)** | 15 | **0.916** | **0.835** | **-0.081** | 0.900 → 0.868 (10) | 0.950 → 0.770 (5) | 0.831 → 0.818 |

## 2. `enh-dewarp` (96 scored pages, reconstructed from saved 45×31 backward-map lattices)

Raw baseline on macOS 27.2.1 (26B131), arm64 (`segbench-dewarp lines`): **83.01 NES**.

| arm | raw → arm NES (27.2) | ΔNES (95% paired CI) | raw → arm bowF1 (27.2) | ΔbowF1 (95% paired CI) |
|---|---|---|---|---|
| `quad` | 83.01 → 83.00 | -0.00 (-1.28 to +1.59) | 85.17 → 85.36 | +0.19 (-0.75 to +1.35) |
| `uvdoc` | 83.01 → 80.82 | -2.18 (-4.89 to +0.45) | 85.17 → 83.25 | -1.92 (-3.80 to -0.11) |
| `docres` | 83.01 → 67.54 | -15.46 (-21.55 to -9.74) | 85.17 → 71.02 | -14.16 (-19.87 to -9.05) |

## 3. `enh-ocr-input` (96 scored pages, locally reproducible classical arm)

| arm | raw → arm NES (27.2) | ΔNES (95% paired CI) | raw → arm bowF1 (27.2) | ΔbowF1 (95% paired CI) |
|---|---|---|---|---|
| `shading` | 83.01 → 82.49 | -0.51 (-1.37 to +0.25) | 85.17 → 85.29 | +0.12 (-0.55 to +0.82) |

Note: The learned enhancement arms (`gcdrnet`, `sbb`, `docres-appearance`, `docres-deshadow`, and the two-seed `resshift`/`nafdpm` probe) had their Sherlock/local rendered image caches (`sherlock-results/enh-ocr-input-20261022/images/`) previously pruned from local disk; their macOS 26.6 paired deltas in `enh-ocr-input.md` stand and remain labelled 26.6.

## 4. Dating Vision text (`date-tagging/traceable/vision`, 464 cached document pages)

Re-read all **464** rendered pages into sibling `txt-27.2/` (leaving `txt/` untouched so cached Sherlock/gateway LLM replies remain valid):
- Identical texts: **8/464** (456 changed)
- Empty readings: **1 → 2**
- Mean words/page: **403.1 → 403.3**
- Pages containing a 4-digit year token (`1700–2029`): **288 → 285** (-3)
- Note: Downstream dating pipeline (`date-route-pipeline`) already ran natively on macOS 27.2 (2026-11-12).

## Measurement card

- **Truth.** Frozen owner 96-page truth (`ocr-truth/truth/*.txt`); no model drafted anything here.
- **Selection.** All 15 JPEG-upgraded pages, all 96 scored owner pages for dewarp/shading, and all 464 rendered pages in `date-tagging/traceable/vision/img/`.
- **Comparison.** Same binaries, settings, truth, and paired bootstrap (10,000 draws, seed 0) as `vision-27-reread.md`; every delta pairs 27.2 against 27.2 on the same OS build.
- **Scope.** Mac-local, `$0`, no network calls, no paid API calls, and no mutation of 26.6 caches keyed to cached LLM replies.
