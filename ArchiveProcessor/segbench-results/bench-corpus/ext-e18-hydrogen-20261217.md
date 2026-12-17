# Gemini 4 Hydrogen Low on 1912 Japanese vertical printed dispatches (*Pari yori*)

December 17, 2026 PT · E18 · Paris / Tokyo (1912 dispatches, 1914 print)

Gemini 4 Hydrogen Low returned Japanese text on all **40/40** frozen E18 pages (40 leaves of Yosano Akiko and Hiroshi's *Pari yori*, Kanao Bun'endō, 1914, vertical right-to-left print), scoring **89.31% strict NES** (95% CI 88.05%–90.44%, median **91.01%**, range **77.54%–93.86%**, 21/40 ≥ 90%, 35/40 ≥ 85%) and **93.20% word F1** (95% CI 92.56%–93.80%, range **87.74%–96.14%**), with **11.53% CER**. It used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Xiaomi-OCR-0 (Colab T4) | 40/40 | **91.15%** | 93.04% | — |
| GPT-6.2 Sol (Codex subscription) | 40/40 | **89.68%** | 92.70% | — |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | **89.31%** (88.05%–90.44%) | **93.20%** (92.56%–93.80%) | 11.53% |
| PaddleOCR-VL-1.6 (Colab T4 / Mac MLX) | 40/40 | 87.95% / 87.80% | 91.70% / 91.57% | — |
| Apple Vision (Auto / `ja-JP`, macOS 27.2.1) | 40/40 | 0.56% / 0.54% | 1.56% / 1.57% | — |

## Breakdown by leaf, matched comparison vs GPT-6.2 Sol, and error profile

Paired page-for-page against the committed per-page GPT-6.2 Sol (Codex subscription) scores on all 40 pages using the exact same Japanese vertical print prompt from `W52.bench-map-cleanup-and-score-20261214/collect.py` (`n = 40`, bootstrap seed 52, 10,000 samples; per-page Sol means verified to match committed `0.8968044167008227` NES and `0.9269650811037696` word F1 within `1e-12`):

| Leaf | Pages | Hydrogen strict NES | Sol strict NES | Hydrogen − Sol NES | Hydrogen word F1 | Sol word F1 | Hydrogen − Sol WF1 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Left leaves | 20 | 88.76% | 89.09% | −0.33 pp (p = 0.61) | 93.21% | 92.64% | +0.57 pp (p = 0.014) |
| Right leaves | 20 | 89.87% | 90.27% | −0.40 pp (p = 0.67) | 93.19% | 92.75% | +0.44 pp (p = 0.079) |
| **All E18** | **40** | **89.31%** | **89.68%** | **−0.37 pp (p = 0.53)** | **93.20%** | **92.70%** | **+0.50 pp (p = 0.0024)** |

- **Strict NES:** Hydrogen minus GPT-6.2 Sol = **−0.37 pp** (95% CI −1.32 to +0.75 pp, `p = 0.53`; Hydrogen higher on 9/40 pages, lower on 30/40, tied on 1/40) — statistically indistinguishable on mean NES, with Hydrogen slightly ahead on median (**91.01%** vs **90.77%**) and floor (**77.54%** vs **73.67%**). Hydrogen avoided Sol's three steepest page drops (`p124`: 87.50% vs 74.88%, +12.62 pp; `p118`: 83.64% vs 73.67%, +9.98 pp; `p143`: 87.67% vs 79.90%, +7.77 pp), while Sol edged Hydrogen by 1–3.8 pp on the majority of routine pages (largest Hydrogen deficit −3.81 pp on `p152`).
- **Word F1:** Hydrogen minus GPT-6.2 Sol = **+0.50 pp** (95% CI +0.20 to +0.82 pp, `p = 0.0024`; Hydrogen higher on 23/40, lower on 11/40, tied on 6/40), giving Hydrogen the highest word F1 measured on `E18` so far (**93.20%**, just ahead of Xiaomi-OCR-0's 93.04% and Sol's 92.70%).
- **Output length & orthography profile:** Across all 40 pages, Hydrogen returned `16,130` non-whitespace characters vs `15,777` in the reference (+2.24%) with **0** `[illegible]` markers. Because the 1914 NDL print uses historical *kyūjitai* kanji while the Aozora Bunko reference uses modern *shinjitai* kanji (and the matched prompt instructs preserving the printed orthography), both frontier cloud readers plateau around ~89–90% strict NES and ~93% word F1. Unlike Apple Vision (0.56% NES), both cloud readers and local open VLMs (Xiaomi-OCR-0 91.15%, PaddleOCR-VL 1.6 87.80%–87.95%) read vertical right-to-left Japanese print reliably.

## Method & provenance

- **Manifest:** `manifest-ext-v1.jsonl` (`stratum == "E18"`, 40 pages, `selected_manifest_sha256: 5356ddf9e8df833ef92dabafbff21c65c6c068d60a5dbc0e12ae77704291b5b5`). All 40 cached scan and reference files in `W52.bench-lang-script-expand-20261214-e18/pages/` matched their frozen SHA-256 digests byte-for-byte.
- **Collection:** Exact `gemini-4-hydrogen-low` via `ops/autonomous/bin/agy` (`--sandbox --mode auto --disable-slash-commands --output-format stream-json`), using the byte-identical Japanese vertical print prompt from `W52.bench-map-cleanup-and-score-20261214/collect.py` (`prompt_sha256: 8df77dd4b3960b499cfdd315782c97414dbfc93d719c52c147bbde0d84dd8e0e`). Every receipt verified `init.model == "gemini-4-hydrogen-low"`, `result.status == "SUCCESS"`, and exactly 1 `read_file` call on the staged page image.
- **Throughput & quota:** 40/40 completed on attempt 1 (0 transport retries, 0 image-read retries); median **14.2s/page**, **43,637** output tokens; Gemini subscription weekly remaining 88.55% → 88.51%, five-hour remaining 88.32% → 88.13% across 16 checks.
- **Aggregate data:** [ext-e18-hydrogen-20261217.json](ext-e18-hydrogen-20261217.json) (no scans, reference text, or raw replies in git).
