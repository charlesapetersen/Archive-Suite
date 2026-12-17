# Gemini 4 Hydrogen Low on 20th-century Wolof Ajami (Touba)

December 17, 2026 PT · N48 · Senegal (20th century)

Gemini 4 Hydrogen Low returned Arabic-script text on all **40/40** frozen N48 pages (Touba Wolof Ajami corpus: 28 pages of handwritten historical poetry and 12 pages of printed speeches), scoring **40.16% strict NES** (95% CI 37.58%–42.57%, median **42.36%**, range **23.77%–51.37%**) and **3.44% word F1** (95% CI 2.72%–4.19%), with **60.15% CER**. It used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| GPT-6.2 Sol (Codex subscription) | 40/40 | **44.81%** | **4.01%** | — |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | **40.16%** (37.58%–42.57%) | **3.44%** (2.72%–4.19%) | 60.15% |
| Apple Vision | 40/40 | 29.50% | 1.10% | — |
| CHURRO-3B (Colab L4) | 40/40 | 20.97% | 0.94% | — |
| LightOnOCR-3-4B (Colab L4) | 40/40 | 18.28% | 0.40% | — |
| PaddleOCR-VL-1.6 (Colab T4 / Mac MLX) | 40/40 | 16.34% / 15.03% | 0.20% / 0.21% | — |
| Xiaomi-OCR-0 (Colab T4) | 40/40 | 15.62% | 0.06% | — |

## Breakdown by medium, matched comparison vs GPT-6.2 Sol, and error profile

Paired page-for-page against the committed per-page GPT-6.2 Sol (Codex subscription) scores on all 40 pages using the exact same prompt from `sol-run.py` (`n = 40`, bootstrap seed 52, 10,000 samples; per-page Sol means verified to match committed `0.448059552901` NES and `0.040082181377` word F1 within `1e-12`):

| Medium | Pages | Hydrogen strict NES | Sol strict NES | Hydrogen − Sol NES | Hydrogen word F1 | Sol word F1 | Hydrogen diacritic-stripped NES / WF1 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Handwritten historical poetry | 28 | 38.30% | 43.38% | −5.08 pp (p = 0.0031) | 2.96% | 3.27% | 54.06% / 10.91% |
| Printed speech | 12 | 44.48% | 48.13% | −3.66 pp (p = 0.0043) | 4.55% | 5.72% | 56.96% / 8.54% |
| **All N48** | **40** | **40.16%** | **44.81%** | **−4.65 pp (p = 0.0002)** | **3.44%** | **4.01%** | **54.93% / 10.20%** |

- **Strict NES:** Hydrogen minus GPT-6.2 Sol = **−4.65 pp** (95% CI −6.93 to −2.55 pp, `p = 0.0002`; Hydrogen higher on 12/40 pages, lower on 28/40, tied on 0/40). GPT-6.2 Sol remains the best cloud reader on `N48` across both handwritten poetry (43.38% vs 38.30%) and printed speeches (48.13% vs 44.48%).
- **Word F1:** Hydrogen minus GPT-6.2 Sol = **−0.57 pp** (95% CI −1.33 to +0.12 pp, `p = 0.13`; Hydrogen higher on 17/40, lower on 23/40). Both frontier cloud readers remain unusable for draft transcription or keyword search on Touba Wolof Ajami (≤ 4.0% strict word F1, even on printed speeches).
- **Diacritic sensitivity and script profile:** Across all 40 pages (`41,640` output vs `46,347` reference non-whitespace chars, −10.16%; only 1 `[illegible]` marker), stripping Arabic vowel marks (*harakat*, U+064B–U+065F, U+0670, U+06D6–U+06ED) lifts Hydrogen from **40.16% → 54.93% NES** (+14.77 pp) and **3.44% → 10.20% word F1** (+6.76 pp). Even without diacritics, word recovery stays near 10%, confirming that Wolofal orthographic conventions, West African letter shapes, and Arabic-language normalization bias — not merely vowel marks — defeat both current cloud and local OCR.

## Method & provenance

- **Manifest:** `manifest-ext-v1.jsonl` (`stratum == "N48"`, 40 pages, `selected_manifest_sha256: c4a7b03bb7a9117db6752e780cc266fc6818fc411bf91231f5348056c9ecef85`). All 40 cached scan and reference files in `W52.bench-lang-script-expand-20261214-n48/pages/` matched their frozen SHA-256 digests byte-for-byte.
- **Collection:** Exact `gemini-4-hydrogen-low` via `ops/autonomous/bin/agy` (`--sandbox --mode auto --disable-slash-commands --output-format stream-json`), using the byte-identical Wolof Ajami prompt from `W52.bench-lang-script-expand-20261214-n48/sol-run.py` (`prompt_sha256: 609a4ac5e2a28bf7b64b7bc6447ecfede958119cd08adf179c950a737eea2b2c`). Every receipt verified `init.model == "gemini-4-hydrogen-low"`, `result.status == "SUCCESS"`, and exactly 1 `read_file` call on the staged page image.
- **Throughput & quota:** 40/40 completed on attempt 1 (0 transport retries, 0 image-read retries); median **18.0s/page**, **81,620** output tokens; Gemini subscription weekly remaining 88.63% → 88.57%, five-hour remaining 89.45% → 89.17% across 16 checks.
- **Aggregate data:** [ext-n48-hydrogen-20261217.json](ext-n48-hydrogen-20261217.json) (no scans, reference text, or raw replies in git).
