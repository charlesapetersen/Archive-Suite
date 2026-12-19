# Clean 4.00× Low-vs-Low Antigravity Quota & Rerun-Drift Check (`W46.p25-helium-quota-and-default`)

2026-12-19 · Resolves Measurement Review Pass 25 findings **P25-1, P25-4, P25-5, and P25-14**.

**Decision: Reverse the unverified `gemini-helium-low` default back to `gemini-4-hydrogen-low`.** Keep `gemini-helium-low` as an optional choice without claiming a `2–3.5×` weekly quota discount.

## Measurement card

- **What was measured:** Eight back-to-back, single-worker (`workers=1`) Antigravity CLI (`ops/autonomous/bin/agy`) windows comparing `gemini-helium-low` vs. `gemini-4-hydrogen-low` at `Low` effort with exact SHA-256-matched prompts (`image_reads == 1`, `$0.0000` paid API spend):
  - `E17` (19th-c. Latin print, 10 pages, 1 pass each)
  - `E18` (East/SE Asian multi-column print, 10 pages, 1 pass each, alternating order)
  - `E11` (early-modern Yiddish print, 10 pages, **2 passes each** for same-day rerun drift)
- **Quota isolation caveat (new finding):** A `ratio_5h_to_weekly ≈ 4.00` (`clean_4x_window: true`) **only** rules out 5-hour/weekly bucket resets; it **does NOT** rule out concurrent sibling Gemini sessions on the shared account, which burn the same two buckets at the exact same `4.00×` ratio. Proof: `e11_helium_low_r1` (`ratio = 4.001`) reported `0.0687%` weekly while `e11_helium_low_r2` (`ratio = 4.008`, identical 10 pages, model, and prompt minutes later) reported `0.0122%` — a **5.63× discrepancy** under `clean_4x_window: true`.
- **Scoring & data:** `ocr_panel_score.py` strict NES / word F1 / CER against verified `manifest-ext-v1.jsonl` draws; machine-readable record in [`p25-helium-quota-and-drift.json`](p25-helium-quota-and-drift.json).
- **Paid API spend:** `$0.0000` (subscription only).

## Window summary

| Window | Model | Δweekly % | Δ5h % | 5h/weekly | `clean_4x` | %/page | %/100k out | %/100k out+think | NES % | WF1 % | Median s/p |
| --- | --- | ---: | ---: | ---: | :---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `e17_helium_low_r1` | `gemini-helium-low` | 0.0818 | −0.0198 | −0.242 | No | 0.00818 | 0.6374 | 0.4118 | 99.51 | 97.92 | 15.35 |
| `e17_hydrogen_low_r1` | `gemini-4-hydrogen-low` | 0.0394 | 0.1080 | 2.741 | No | 0.00394 | 0.3246 | 0.2137 | 99.38 | 97.62 | 15.41 |
| `e18_hydrogen_low_r1` | `gemini-4-hydrogen-low` | 0.1458 | 0.5832 | 4.000 | Yes* | 0.01458 | 1.3471 | 0.8065 | 88.34 | 92.99 | 14.91 |
| `e18_helium_low_r1` | `gemini-helium-low` | 0.0308 | 0.1232 | 4.000 | Yes* | 0.00308 | 0.2709 | 0.1605 | 88.14 | 92.84 | 14.15 |
| `e11_hydrogen_low_r1` | `gemini-4-hydrogen-low` | −0.4639 | 0.2738 | — | No | −0.04639 | −2.3847 | −1.5185 | 88.75 | 64.56 | 18.12 |
| `e11_helium_low_r1` | `gemini-helium-low` | 0.0687 | 0.2749 | 4.001 | Yes* | 0.00687 | 0.3338 | 0.2106 | 88.54 | 65.16 | 18.44 |
| **`e11_hydrogen_low_r2`** | **`gemini-4-hydrogen-low`** | **0.0150** | **0.0601** | **4.007** | **Yes** | **0.00150** | **0.0763** | **0.0485** | **88.51** | **64.04** | **18.28** |
| **`e11_helium_low_r2`** | **`gemini-helium-low`** | **0.0122** | **0.0489** | **4.008** | **Yes** | **0.00122** | **0.0626** | **0.0398** | **88.66** | **65.49** | **17.81** |

\* `clean_4x_window: true` but visibly elevated by concurrent shared-account Gemini usage (`e18_hydrogen_low_r1`'s `0.01458%/p` is `12.7×` higher than the repo's earlier 40-page `ext-e18-hydrogen-20261217.json` `0.00115%/p`; `e11_helium_low_r1`'s `0.00687%/p` is `5.63×` higher than `e11_helium_low_r2`'s `0.00122%/p`).

## Findings

1. **No verified `2–3.5×` Helium quota discount (P25-1):** In the quietest, lowest-burn back-to-back `4.00×` pair (`e11_hydrogen_low_r2` vs. `e11_helium_low_r2`), `gemini-helium-low` burned **1.23× less per page** (`0.00122%` vs. `0.00150%`) and **1.22× less per 100k output tokens** (`0.0626%` vs. `0.0763%`, and `0.0398%` vs. `0.0485%` per 100k output+thinking). Combined with the repo's clean 40-page `E18` Hydrogen Low run (`0.00115%/p`, `0.1052%/100k out`), there is no verified `2–3.5×` quota advantage for Helium Low.
2. **Setup Wizard speed/limit impact (P25-4):** While `ocr_panel.PROMPT` ran at near-identical speed here (`14.15–18.44 s/p`), on the app's own OCR request (`Owner 96`) `helium-app-request-96.json` measured `29.71 s/p` vs. `hydrogen-app-request-96.json`'s `11.47 s/p`, pushing the Setup Wizard's default 1,000-page / 8-hour batch to **`8.90–9.48 h`** (`"Outside your limits"`) while Hydrogen stays inside at **`3.83–4.41 h`**.
3. **Same-day rerun drift on `E11` (P25-14):** Both models produced `0/10` byte-identical transcripts across immediate back-to-back reruns with the exact same prompt:
   - `gemini-4-hydrogen-low` (`r1 → r2`): mean ΔNES **`−0.24 pp`** (range **`−3.01` to `+1.30 pp`**), mean ΔWF1 **`−0.52 pp`** (range **`−6.17` to `+5.17 pp`**).
   - `gemini-helium-low` (`r1 → r2`): mean ΔNES **`+0.11 pp`** (range **`−4.87` to `+7.52 pp`**), mean ΔWF1 **`+0.34 pp`** (range **`−7.28` to `+16.90 pp`**).
   - Paired Helium-vs-Hydrogen on `E11` flipped sign across the two runs (`−0.21 pp` in `r1`, `+0.14 pp` in `r2`), confirming that the `±0.49 pp` tie floor understates `agy` rerun drift on harder non-Latin/historical strata.
4. **Why the `agy` default reverses to `gemini-4-hydrogen-low`:** Without verified `2–3.5×` quota savings, defaulting `agy` to `gemini-helium-low` trades `2.59×` slower app-request pace (breaking the default 1,000p/8h wizard budget) and weaker Owner-96 print / 24-stratum overall accuracy for at best a `~1.22×` quota difference. Keep `gemini-4-hydrogen-low` as the default guidance and note `gemini-helium-low` as optional for clean print/modern archives; runtime wizard routing alignment is tracked in `W52.proc-wizard-preference-effort-routing`.
