# Apple Vision (macOS 27.2.1) across 19 frozen extension strata (760 pages)

The N27 measurements apply to the retired *Popol Wuj* draw. [Retirement receipt](../../../execution-plans/items/W52.bench-source-memorization-audit.md#n27-n28-and-n36-retirements--2026-12-14).

The N13 measurements apply to the retired Vienna Syriac Gospel pages.
The [source receipt](n13-n21-source-hygiene.md) records the Serto coverage gap.

The E10 measurements apply to the retired CHI-KNOW-PO training pages. The
[source audit](e10-l16-source-hygiene.md#e10--coverage-gap-after-retirement)
records the coverage gap and the candidate checks.

The N12 rows below are historical measurements on the two retired novel
editions. The active Vietnamese survey has its own [measurement
card](ext-n12-gpt-6.2-sol.md). The [frozen novel
manifest](https://github.com/charlesapetersen/Archive-Lab/blob/2407692d5/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl)
preserves the original input IDs and digests.

The original N10 sample is now a historical diagnostic. Its scores apply to the retired Lahore and Calcutta pages and are excluded from the active N10 comparisons. [Frozen N10 measurement](https://github.com/charlesapetersen/Archive-Lab/blob/bd4e0b5f81c8bfc4014d45764b4188cfcf8139a1/ArchiveProcessor/segbench-results/bench-corpus/ext-n10-gpt-6.2-sol.md).

The First Folio measurements in this report now belong to the
[recall diagnostic](recall-diagnostic/ext-e1-gpt-6.2-sol.md). Active E1 uses
the [replacement draw](ext-e1-gpt-6.2-sol.md). The original E2
Wollstonecraft and Shelley pages are also [historical diagnostics](recall-diagnostic/ext-e2-gpt-6.2-sol.md).
The [active E2 draw](ext-e2-gpt-6.2-sol.md) contains letterpress ephemera.

December 14, 2026 PT · Native macOS Vision sweep (`ext-wave1-apple-vision`) · `W52.bench-lang-script-expand`

**Verdict.** Native macOS **Apple Vision** (`VNRecognizeTextRequest` revision 3, `.accurate`, language correction on, `automaticallyDetectsLanguage = true`, `$0` API spend, `0 CU`) finishes all **760 of 760** frozen scans across 19 locally-verified extension strata in **3.5 min** (209.1 s total; 0.12–0.25 s/page on standard scans) and separates cleanly into four intake-wizard regimes:

1. **Supported horizontal print & typescript — strong, instant local baseline (`87%–98%` strict NES):** `E4` French/Italian print (**98.00%** NES / **91.62%** Word F1), `N12` Vietnamese Quốc ngữ print (**96.95%** / **91.40%**, beating local `PaddleOCR-VL 1.6` 95.79% / 83.91% at ~40× the speed), `E5` German Antiqua (**96.69%** / **94.45%**), `L10` Polish print (**96.64%** / **86.05%**), `E2` 18c–19c English letterpress (**96.42%** / **87.29%**), `E6` Arabic printed books (**94.19%** / **78.51%**), `E7` pre-reform Russian Cyrillic (**92.05%** / **62.03%**, where pre-reform orthography lowers word overlap), and `E3` degraded US archival typescripts (**87.10%** / **87.22%**). Two-column early-modern `E1` (1623 Shakespeare First Folio, long s) drops to **66.21%** NES from column reading-order interleaving while keeping **81.58%** Word F1.
2. **Supported scripts in vertical layout — complete failure (`1%–2%` strict NES):** Confirms the `N7` Meiji Japanese verdict ([`ext-n7-apple-vision.md`](ext-n7-apple-vision.md)). `E10` Qing Classical Chinese vertical woodblock scores **1.32%** NES (**4.17%** Word F1; text on 22/40 pages) and `N9` historical Korean (mostly vertical woodblock/print) scores **2.42%** NES (**8.88%** Word F1; text on 33/40 pages), whether `auto` or explicitly named (`zh-Hant` / `ko-KR`).
3. **Arabic-script languages outside Vision's 33-language list — partial Arabic fallback (`52%–53%` strict NES, `10%–16%` Word F1):** `N8` Qajar Persian (**53.07%** NES / **15.73%** Word F1) and `N10` Urdu Nastaliq (**52.09%** / **9.78%**) fall back to Vision's Arabic recognizer and are unusable for scholarly transcription.
4. **Unsupported scripts & colonial handwriting — sharp collapse (`8%–42%` strict NES, `0%–23%` Word F1):** `N27` colonial K'iche'/Spanish manuscript (**41.73%** / **23.10%**), `N11` Bengali print (**25.70%** / **0.00%** — zero exact word matches), `E8` Polytonic Greek (**16.06%** / **1.10%**), `N13` 16c Classical Syriac manuscript (**13.34%** / **0.41%**), `E9` Hebrew print (**12.75%** / **6.27%**, non-zero words only from bilingual German), and `N16` 1907 Armenian print (**7.99%** / **1.18%**).

Across all 11 single-language strata supported by macOS 27.2.1 Vision, `automaticallyDetectsLanguage = true` matches explicit `recognitionLanguages = [lang]` within **≤ 0.22 pts NES**, confirming automatic detection imposes no practical accuracy penalty.

## Per-stratum results (Automatic language detection, 760 pages)

| Stratum | Script / Language | Staged pack | With text | Strict NES | 95% interval | Strict Word F1 | Chars read / truth | Mean s/p |
|---|---|---|---:|---:|---:|---:|---:|---:|
| `E1` | Latn · English (1623 First Folio) | local kept | 40/40 | 66.21% | 58.19%–73.91% | 81.58% | 166,486 / 205,324 | 1.550 |
| `E2` | Latn · English (18c–19c books) | local kept | 40/40 | 96.42% | 95.52%–97.26% | 87.29% | 38,453 / 46,336 | 0.139 |
| `E3` | Latn · English (US typescripts) | local kept | 40/40 | 87.10% | 81.48%–91.85% | 87.22% | 45,173 / 58,609 | 0.601 |
| `E4` | Latn · French & Italian print | local kept | 40/40 | 98.00% | 97.39%–98.54% | 91.62% | 54,191 / 64,620 | 0.177 |
| `E5` | Latn · German Antiqua print | local kept | 40/40 | 96.69% | 91.77%–99.27% | 94.45% | 94,196 / 112,519 | 0.212 |
| `E6` | Arab · Arabic printed books | local kept | 40/40 | 94.19% | 93.71%–94.63% | 78.51% | 45,634 / 56,119 | 0.188 |
| `E7` | Cyrl · Pre-reform Russian print | `wave2a-l4` | 40/40 | 92.05% | 91.74%–92.35% | 62.03% | 60,593 / 70,369 | 0.170 |
| `E8` | Grek · Polytonic Greek print | `wave3a-l4` | 40/40 | 16.06% | 14.70%–17.35% | 1.10% | 23,006 / 38,482 | 0.163 |
| `E9` | Hebr · Hebrew print | `wave2b-l4`, `wave3a-l4` | 39/40 | 12.75% | 7.06%–19.28% | 6.27% | 12,685 / 72,592 | 0.170 |
| `E10` | Hant · Classical Chinese (vertical) | `wave3b-l4` | 22/40 | 1.32% | 0.55%–2.37% | 4.17% | 811 / 15,664 | 0.220 |
| `L10` | Latn · Polish print | local kept | 40/40 | 96.64% | 96.13%–97.10% | 86.05% | 25,886 / 30,453 | 0.163 |
| `N8` | Arab · Qajar Persian | `wave2a-l4`, `wave3b-l4` | 40/40 | 53.07% | 44.90%–61.00% | 15.73% | 42,701 / 67,400 | 0.179 |
| `N9` | Hang/Kore · Historical Korean | `wave2b-l4`, `wave4a-l4` | 33/40 | 2.42% | 1.77%–3.08% | 8.88% | 2,342 / 14,757 | 0.198 |
| `N10` | Aran · Urdu Nastaliq print | `wave4a-l4` | 40/40 | 52.09% | 50.61%–53.49% | 9.78% | 33,657 / 46,611 | 0.170 |
| `N11` | Beng · Historical Bengali print | `wave4b-l4` | 40/40 | 25.70% | 25.10%–26.27% | 0.00% | 25,000 / 31,238 | 0.148 |
| `N12` | Latn · Vietnamese Quốc ngữ print | `wave4b-l4` | 40/40 | 96.95% | 96.30%–97.44% | 91.40% | 50,818 / 65,690 | 0.191 |
| `N13` | Syrj · Classical Syriac manuscript | local kept | 40/40 | 13.34% | 12.99%–13.67% | 0.41% | 23,639 / 35,339 | 0.223 |
| `N16` | Armn · Armenian printed poetry | local kept | 38/40 | 7.99% | 6.25%–9.72% | 1.18% | 6,255 / 22,881 | 0.115 |
| `N27` | Latn · K'iche' & Spanish manuscript | local kept | 40/40 | 41.73% | 37.56%–45.96% | 23.10% | 77,629 / 124,418 | 0.250 |

Note on staged packs: the six staged Colab L4 packs (`wave2a-l4`, `wave2b-l4`, `wave3a-l4`, `wave3b-l4`, `wave4a-l4`, `wave4b-l4`; 480 pack entries total, all 480 image and truth SHA-256 digests verified with 0 mismatches) contain **9 unique strata** (`E7`, `E8`, `E9`, `E10`, `N8`, `N9`, `N10`, `N11`, `N12`; 360 unique pages) because `E9`, `N8`, and `N9` appear in two packs each. All 10 additional locally-staged verified strata (`E1`–`E6`, `L10`, `N13`, `N16`, `N27`; 400 pages) were scored in the same sweep so all 20 locally-cached extension strata (including `N7`, previously scored in [`ext-n7-apple-vision.md`](ext-n7-apple-vision.md)) now have Apple Vision measurements.

## Automatic language vs. explicit named language (11 Vision-supported strata)

| Stratum | Named tag | Auto NES | Named NES | Δ NES (named − auto) | Auto Word F1 | Named Word F1 |
|---|---|---:|---:|---:|---:|---:|
| `E1` | `en-US` | 66.21% | 66.23% | +0.02 pts | 81.58% | 81.66% |
| `E2` | `en-US` | 96.42% | 96.42% | +0.00 pts | 87.29% | 87.29% |
| `E3` | `en-US` | 87.10% | 87.20% | +0.10 pts | 87.22% | 87.50% |
| `E5` | `de-DE` | 96.69% | 96.69% | +0.00 pts | 94.45% | 94.46% |
| `E6` | `ar-SA` | 94.19% | 94.20% | +0.01 pts | 78.51% | 78.57% |
| `E7` | `ru-RU` | 92.05% | 91.95% | −0.10 pts | 62.03% | 62.01% |
| `E10` | `zh-Hant` | 1.32% | 1.32% | +0.00 pts | 4.17% | 4.21% |
| `L10` | `pl-PL` | 96.64% | 96.82% | +0.18 pts | 86.05% | 86.26% |
| `N9` | `ko-KR` | 2.42% | 2.47% | +0.05 pts | 8.88% | 9.06% |
| `N12` | `vi-VT` | 96.95% | 97.14% | +0.19 pts | 91.40% | 91.52% |
| `N27` | `es-ES` | 41.73% | 41.51% | −0.22 pts | 23.10% | 24.32% |

## Runtime & resource accounting

- **Hardware & lock:** Apple Silicon Mac running macOS 27.2.1 (build `26B131`), Vision `VNRecognizeTextRequest` revision 3 (33 supported recognition languages). The entire batch (760 auto passes + 440 named-language diagnostic passes = 1,200 page passes) ran in one session under `ops/autonomous/heavy-run.py` (`mac-heavy-lock`) and completed in **4 min 50 s** (209.07 s auto + 78.25 s named), with `mac-heavy-lock` released immediately on completion.
- **Cost:** **$0** API spend, **0 CU** Colab compute, zero cloud/network calls, zero Xcode builds.

## Measurement card

- **Truth.** Frozen open-license ground truth in [`manifest-ext-v1.jsonl`](https://github.com/charlesapetersen/Archive-Lab/blob/2407692d5/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl) across all 19 strata (40 pages each, 760 pages total). All 760 image SHA-256 and 760 truth SHA-256 digests (plus all 480 pack entries across `wave{2a,2b,3a,3b,4a,4b}-l4`) were verified against `manifest-ext-v1.jsonl` with zero mismatches before inference and scoring. Apple Vision neither drafted nor edited any truth.
- **Selection.** All 19 locally-verified extension strata not yet scored on Apple Vision (skipping `N7`, already scored in [`ext-n7-apple-vision.md`](ext-n7-apple-vision.md)), with zero filtering by model output.
- **Comparison.** Exact `ocr_auto_boxes.swift` configuration mirroring [`ext-n7-apple-vision.md`](ext-n7-apple-vision.md): `VNRecognizeTextRequest` revision 3, `.accurate`, `usesLanguageCorrection = true`, `automaticallyDetectsLanguage = true` (primary row ingested into `ArchiveOCRBench`), plus explicit `recognitionLanguages = [lang]` diagnostic pass on the 11 supported single-language strata. Horizontal strata preserve Vision's native line order; vertical `E10` uses the same right-to-left column reconstruction as `n7_vision.py`. Scored offline twice with `ocr_panel_score.score(..., "extension-v1")` yielding byte-identical JSON: [`ext-wave1-apple-vision-20261214.json`](ext-wave1-apple-vision-20261214.json).
- **Noise.** `n = 40` per stratum. 95% intervals use 10,000 page-level bootstrap resamples (seed 52). Apple Vision is deterministic on the same image, settings, and OS build; two offline scoring passes produced byte-identical JSON.
- **Scope.** Measures Apple Vision on 19 historical print, typescript, woodblock, and manuscript strata on macOS 27.2.1 (`26B131`). Does not test cropped single columns (which would fix `E1`'s two-column interleaving), rotated vertical columns, or the remaining 24 extension strata not staged locally in `kept/`.

Reproduce: `ArchiveProcessor/scripts/segbench/corpus/ext_vision_sweep.py` (`run` under `ops/autonomous/heavy-run.py`, then `report`). Per-page TSV replies remain in `~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/vision-auto/` and `vision-named/`.
