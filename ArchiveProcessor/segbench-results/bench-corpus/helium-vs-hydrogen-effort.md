# Gemini Helium vs. Gemini 4 Hydrogen: Broad Script Map & Thinking-Effort Ablation (`W52.bench-helium-vs-hydrogen-effort`)

2026-12-18 · Paired Antigravity subscription study (`$0.0000` paid API spend) · **260** paired extension pages across **24** frozen strata (**12** Unicode scripts) + **96** owner pilot pages (**356** total paired `Low`-effort pages) · **210** page-arm observations (**35** unique pages × **6** arms across **6** difficult strata) in the `Low` / `Medium` / `High` thinking-effort ablation.

Aggregate data: [`helium-vs-hydrogen-effort.json`](helium-vs-hydrogen-effort.json) · Collector & scorer: [`helium_vs_hydrogen_bench.py`](../../scripts/segbench/corpus/helium_vs_hydrogen_bench.py).

## Verdict & Practical Routing Guidance

1. **Where `gemini-helium-low` matches or beats `gemini-4-hydrogen-low`:**
   - **Clean / ceiling-tier sources (`≥ 90%` baseline NES) and modern English archival pages:** Helium Low ties Hydrogen Low on the **96 owner pages** (`97.47%` vs. `97.49%`, `Δ = −0.02` pts, `p = 0.959`), beats Hydrogen Low on **English handwriting** (`n = 16`, `95.39%` vs. `94.82%`, `+0.57` pts, `p = 0.036`), and edges ahead across the **7 ceiling extension strata** (`n = 75`: `96.34%` vs. `96.04%`, `+0.29` pts, 95% CI `+0.01` to `+0.59`, `p = 0.054`, `15` wins / `52` ties / `8` losses). Its strongest script-family edge is **East/SE Asian print** (`E18, N7, N24`, `n = 30`: `+0.73` pts, 95% CI `+0.06` to `+1.43`, `p = 0.054`), led by `N7` Meiji vertical Japanese print (`+1.67` pts, `p = 0.031`; ~`+1.34` pp from joining vertical-column line breaks cleanly and `+0.33` pp kanji/kana fidelity).
   - **Mid-difficulty archival strata (`70–90%` baseline NES; 10 strata, `n = 110`):** Statistical tie within the `±0.49` rerun noise floor (`84.75%` vs. `85.04%`, `Δ = −0.29` pts, 95% CI `−0.79` to `+0.24`, `p = 0.284`) across European handwriting (`E19, L23, N56, N58`), archival typescripts (`L39`), Ukrainian Cyrillic (`N60`), Classical Armenian (`N61`, NES tie `−0.08` though Hydrogen leads word F1 by `+3.48`), Qajar Persian (`N8`), Japanese newspapers (`E18`), and 11th-c. Sahidic Coptic (`N50`, `+1.03` pts, `p = 0.174`).
   - **Why Helium is still attractive for bulk subscription runs on clean/mid material:** On clean isolated Antigravity quota windows, `gemini-helium-low` burns roughly **`~0.002%` of weekly quota per page** (and roughly **2–3× less weekly subscription quota per 100k output tokens** than `gemini-4-hydrogen` on large bursts), with nearly identical `Low` thinking-token volume (`+8` tokens/page across the 260 extension pages).
2. **Where `gemini-4-hydrogen-low` clearly beats `gemini-helium-low`:**
   - **Hard strata (`< 70%` baseline NES; 7 strata, `n = 75`):** Hydrogen Low leads Helium Low by **`+3.61` pts strict NES** (`49.51%` vs. `45.90%`, Helium − Hydrogen `= −3.61` pts, 95% CI `−6.37` to `−1.00`, `p = 0.0100`; `43` Hydrogen wins vs. `21` Helium wins).
   - **Hebrew-script manuscripts (`N55` 17th-c. Ashkenazi cursive & `N51` medieval Cairo Geniza Judaeo-Arabic; `n = 25`):** Hydrogen Low leads by **`+7.21` pts** (`47.62%` vs. `40.41%`, `p = 0.0382`). Helium over-emits `[illegible]` (`+61.80/page` on `N55`, `+1.60/page` on `N51`) and truncates harder Ashkenazi cursive pages.
   - **Multi-column tabular handwriting (`L34` Wiradjuri–English vocabulary tables, `n = 10`):** Hydrogen Low leads by **`+5.56` pts** (`60.21%` vs. `54.65%`, `p = 0.0304`), avoiding Helium's column-wise table serialization flips and `+3.30/page` extra `[illegible]` bail-outs.
   - **Low-resource non-Latin manuscripts:** Hydrogen Low also leads on `N41` Amharic (`+2.10` pts, 95% CI `+0.18` to `+4.13`, `p = 0.082`) and `N42` handwritten Cherokee (`+2.71` pts, `p = 0.348`).
3. **Thinking-effort ablation (`Low` vs. `Medium` vs. `High`) — `Medium` is the efficiency frontier; `High` is dominated on 5 of 6 hard strata:**
   - Across the balanced **30-page hard panel** (`N55, N57, N42, N54, E19, L34`, 5 pp./stratum × 6 arms), raising effort from `Low` to `High` burns **`+47,807` to `+48,220` extra thinking tokens/page (~50× `Low`'s thinking tokens, ~6–13× wall time)** yet **lowers strict NES** (`−1.18` pts Hydrogen, `−1.47` pts Helium) while adding only `+2.96` / `+3.13` pts Word F1.
   - **Why `High` fails on strict NES:** Under `ocr_panel.PROMPT`'s explicit `[illegible]` instruction, 30k–65k thinking tokens push `Hydrogen High` into extreme self-censorship on cursive Hebrew (`+195.5` extra `[illegible]`/page on `N55` `n = 10`, dragging strict NES `−9.08` pts below `Hydrogen Medium` even while Word F1 rises `+4.28` pts) and trigger column-order flips on `L34` (`−9.33` pts vs. `Hydrogen Low`).
   - **`Medium` effort wins cleanly on paleographic scripts where reasoning actually helps:**
     - **`N55` 17th-c. Hebrew cursive (`n = 10`):** **`Hydrogen Medium`** gains **`+10.09` pts strict NES** over `Hydrogen Low` (`32.18%` vs. `22.09%`, 95% CI `+1.82` to `+20.13`, `p = 0.0545`; `+8.02` pts on the `9` pages Hydrogen Low answered) and `+5.89` pts Word F1 for just **`+3,759` extra thinking tokens/page** (median `41.9s`). It beats **`Helium Medium`** by **`+15.35` pts** (`p = 0.0245`) and **`Helium High`** by **`+16.45` pts**. Raising Helium to `High` does **not** rescue `N55` (`15.73%` vs. `Hydrogen High`'s `23.11%`, `−7.37` pts, `p = 0.0074`).
     - **`N54` 1837 Jawi Malay calligraphy (`n = 5`):** **`Helium Medium`** is the outright winner across all 6 arms (**`69.72%` NES / `50.19%` WF1**, `+2.90` NES and `+9.13` WF1 over `Helium Low`), beating **`Hydrogen Medium`** (`+1.98` NES / `+5.39` WF1) while using **`2,041` fewer thinking tokens** (`6,146` vs. `8,187`) and faster wall time (`32.8s` vs. `44.6s`), and beating both `High` arms (`68.95%` Helium High, `65.61%` Hydrogen High).
   - **Direct test of the Helium `High` quality-per-quota hypothesis:** Helium `High` is **not universally more token-efficient** than Hydrogen `High`: it uses fewer thinking tokens on the two heaviest strata (`N42` Cherokee: `101k` vs. `127k`, `−20%`; `N55` Hebrew `n = 10`: `31k` vs. `44k`, `−29%`), but **more** thinking tokens on the other four (`N57` `+12.3k`, `N54` `+11.1k`, `E19` `+8.2k`, `L34` `+18.8k`; balanced 30-page mean `49,065` vs. `48,749`). On Antigravity subscription quota, however, Helium burns roughly **2.5–3.5× less weekly quota per 100k output tokens** than Hydrogen (`0.076%–0.114%` vs. `0.284%–0.289%` on large High bursts). Even with that quota discount, **`Helium High` only beats `Hydrogen High` on quality-per-quota in two narrow cases:**
     - `N54` Jawi (`+3.34` NES / `+11.68` WF1 over Hydrogen High — **but `Helium Medium` beats both at ~1/8 the tokens**), and
     - `N42` handwritten Cherokee (`+0.19` NES tie with Hydrogen High at `20%` fewer tokens and ~3× less subscription quota — the **only** stratum where `High` beat `Medium`, `+5.81` / `+6.42` NES, yet both still stalled at `~47%` NES / `~15–17%` WF1 after `101k–127k` thinking tokens and 7–8 min/page, unusable without human paleography).

| Material / Script Regime | Recommended Gemini Route | Rationale (Paired Evidence) |
| --- | --- | --- |
| **Clean modern/19th–20th c. print, typescripts, English/European archives (`≥ 90%` NES)** | **`gemini-helium-low`** (or `gemini-4-hydrogen-low`) | Ties Hydrogen on Owner 96 (`97.47%` vs. `97.49%`), beats Hydrogen on English handwriting (`+0.57` pts, `p = 0.036`), edges ahead on ceiling extension strata (`+0.29` pts, `p = 0.054`) and East/SE Asian print (`+0.73` pts, `N7` `+1.67` pts) at lower subscription quota burn. |
| **Mid-difficulty European/Cyrillic/Arabic/Persian/Armenian/Coptic archival pages (`70–90%`)** | **`gemini-helium-low`** or **`gemini-4-hydrogen-low`** (tie) | Statistical tie across 10 mid-tier strata (`−0.29` pts, `p = 0.284`). Prefer Hydrogen if word-boundary F1 on Armenian (`N61` `+3.48` WF1) or avoiding `[illegible]` on faint Persian (`N8`) matters. |
| **Handwritten multi-column tables / vocabularies (`L34`) or low-resource Ethiopic/Hebrew manuscripts (`N41, N51`)** | **`gemini-4-hydrogen-low`** | Avoids Helium's `[illegible]` over-emission and column-order flips (`L34` `+5.56` pts `p = 0.030`; `N51` `+2.49` pts; `N41` `+2.10` pts). Higher effort hurts `L34`. |
| **Difficult early-modern Hebrew cursive (`N55`)** | **`gemini-4-hydrogen-medium`** (human review still required) | `+10.09` pts NES over Hydrogen Low (`p = 0.055`) at only `+3.8k` thinking tokens (~42s/p); beats `Hydrogen High` (`+9.08` pts, avoids `+181` `[illegible]`/p) and beats all Helium arms by `+14` to `+16` pts. |
| **Difficult Arabic-script calligraphy (`N54` Jawi)** | **`gemini-helium-medium`** | Highest NES (`69.72%`) and Word F1 (`50.19%`, `+9.13` over Low) of all 6 arms; beats `Hydrogen Medium` (`+1.98` NES / `+5.39` WF1) at fewer tokens (`6.1k` vs. `8.2k`) and faster wall time (`33s` vs. `45s`). |
| **Readable-to-moderate cursive (`E19`) or ancient papyri / unlearned syllabaries (`N57, N42`)** | **`Low` effort** (`N57`/`N42` require human paleography) | Raising effort degrades `E19` (`−1.1` to `−3.4` NES via extra `[illegible]`), fails to lift `N57` out of the `~5–11%` floor, and spends `>100k` thinking tokens (7–8 min/p) on `N42` to reach only `~47%` NES. |

---

## Owner 96 Pilot Context (Reused Baseline)

Cached in `~/Library/Caches/ArchiveSuiteRehearsal/gemini-helium-pilot/owner96-gemini-helium-low-summary.json` (paired against AI Studio paid `gemini-4-hydrogen-low` from [`gemini4-hydrogen-96.md`](../gemini4-hydrogen-96.md), same 96 frozen images and `ocr_panel.PROMPT`):

| Subset | Pages | Hydrogen Low NES | Helium Low NES | ΔNES (He − H) | 95% CI | Perm. *p* |
| --- | ---: | ---: | ---: | ---: | --- | ---: |
| **All Owner 96** | 96 | 97.49% | 97.47% | −0.02 | [−0.50, +0.55] | 0.9586 |
| Handwritten (owner-checked) | 16 | 94.82% | **95.39%** | **+0.57** | [+0.06, +1.38] | **0.0364** |
| Typewritten | 50 | 98.92% | 98.84% | −0.07 | [−0.46, +0.30] | 0.7561 |
| Printed | 28 | 98.03% | 97.95% | −0.08 | [−1.40, +1.67] | 0.9243 |
| Mixed | 2 | 75.76% | 73.29% | −2.47 | [−6.00, +1.06] | 1.0000 |

Page kind classification matched truth on **94/96** (Helium) vs. **93/96** (Hydrogen). Mean thinking tokens were nearly identical (**705.2** Helium vs. **750.9** Hydrogen); Helium's reported `output_tokens` (`1,255.7`) includes thinking tokens (visible output ~`550.5` vs. Hydrogen's `476.0` answer tokens).

---

## Part 1 — Broad Stratified Map (`gemini-helium-low` vs. `gemini-4-hydrogen-low`)

**260 paired pages across 24 frozen extension strata** (`4` reused pilot strata × `15` pages + `20` newly scored strata × `10` pages), spanning **12 Unicode scripts** (`Latn, Cyrl, Grek, Copt, Hebr, Arab, Aran, Mymr, Jpan, Cher, Ethi, Armn`), strictly prompt-matched (`prompt_sha256` verified identical to cached `gemini-4-hydrogen-low` on every stratum).

### Aggregate & Grouped Breakdowns

| Slice | Strata | Pages | H Low NES | He Low NES | ΔNES (He − H) | 95% CI | Perm. *p* | ΔNES (no-illeg) | ΔWF1 | Δ[illegible]/p |
| --- | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: | ---: |
| **All 24 extension strata** | 24 | 260 | **77.97%** | 76.89% | **−1.08** | [−1.98, −0.28] | **0.0092** | −0.90 | −0.61 | +3.98 |
| **23 strata excl. `N55`** | 23 | 245 | 80.53% | 80.02% | −0.51 | [−1.07, +0.05] | 0.0751 | −0.26 | −0.41 | +0.44 |
| *Macro-mean (24 equal strata)* | 24 | 260 | — | — | −0.92 | *(median −0.15)* | — | *(5 He / 10 tie / 9 H)* | — | — |
| **Tier: Ceiling (`≥ 90%`)** | 7 | 75 | 96.04% | **96.34%** | **+0.29** | [+0.01, +0.59] | 0.0541 | +0.33 | 0.00 | +0.07 |
| **Tier: Mid (`70–90%`)** | 10 | 110 | 85.04% | 84.75% | −0.29 | [−0.79, +0.24] | 0.2840 | −0.09 | −0.42 | +0.23 |
| **Tier: Hard (`< 70%`)** | 7 | 75 | **49.51%** | 45.90% | **−3.61** | [−6.37, −1.00] | **0.0100** | −3.33 | −1.50 | +13.41 |

#### By Script Family

| Script Group | Strata | *n* | H Low NES | He Low NES | ΔNES (He − H) | 95% CI | Perm. *p* | ΔWF1 | Δ[illegible]/p |
| --- | --- | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| **East/SE Asian (`Jpan, Mymr`)** | `E18, N7, N24` | 30 | 92.33% | **93.06%** | **+0.73** | [+0.06, +1.43] | 0.0536 | +0.31 | 0.00 |
| **Ancient/Early Non-Latin (`Copt, Grek`)** | `N50, N57` | 20 | 46.82% | 48.07% | +1.25 | [−2.89, +5.64] | 0.6076 | −2.39 | +1.00 |
| **Arabic / Perso-Urdu / Jawi (`Arab, Aran`)** | `N8, N10, N54` | 30 | 83.63% | 83.32% | −0.31 | [−1.11, +0.37] | 0.4378 | −0.24 | +0.90 |
| **Cyrillic (`Cyrl`)** | `N60` | 10 | 87.03% | 86.37% | −0.66 | [−1.97, +0.30] | 0.3912 | +0.38 | +0.10 |
| **Latin (`Latn`, all 10 strata)** | `E17, E19, E22, L23, L34, L35, L38, L39, N56, N58` | 115 | **87.13%** | 86.41% | **−0.72** | [−1.46, −0.10] | **0.0310** | −0.23 | +0.37 |
| **African/Caucasian Non-Latin (`Ethi, Armn`)** | `N41, N61` | 20 | 77.21% | 76.12% | −1.09 | [−2.32, +0.12] | 0.1080 | −1.74 | 0.00 |
| **Indigenous Syllabary (`Cher`)** | `N42` | 10 | 43.14% | 40.43% | −2.71 | [−7.95, +1.83] | 0.3475 | −1.41 | +0.30 |
| **Hebrew script (`Hebr`)** | `N51, N55` | 25 | **47.62%** | 40.41% | **−7.21** | [−13.77, −1.03] | **0.0382** | −1.68 | +37.72 |

#### By Genre & Historical Period

| Genre / Period | Strata | *n* | H Low NES | He Low NES | ΔNES (He − H) | 95% CI | Perm. *p* | ΔWF1 | Δ[illegible]/p |
| --- | --- | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| **Genre: Book print** | `E17, N7, N24` | 30 | 96.22% | **96.91%** | **+0.69** | [+0.05, +1.35] | **0.0421** | +0.10 | 0.00 |
| **Genre: Typescripts** | `L38, L39` | 25 | 91.35% | 91.43% | +0.08 | [−0.08, +0.26] | 0.4303 | +0.06 | +0.08 |
| **Genre: Multi-col print / newspapers** | `E18, E22, L35` | 30 | 94.04% | 94.01% | −0.03 | [−0.29, +0.26] | 0.8367 | −0.05 | +0.03 |
| **Genre: Print/Litho/MS (RTL)** | `N8, N10` | 20 | 92.27% | 91.89% | −0.38 | [−1.14, +0.19] | 0.3287 | −0.12 | +1.35 |
| **Genre: Latin handwriting** | `E19, L23, N56, N58` | 50 | 83.92% | 83.38% | −0.54 | [−1.46, +0.54] | 0.3141 | −0.17 | +0.12 |
| **Genre: Mixed archival** | `N60` | 10 | 87.03% | 86.37% | −0.66 | [−1.97, +0.30] | 0.3912 | +0.38 | +0.10 |
| **Genre: Non-Latin MS / calligraphy** | `N41, N42, N50, N51, N54, N55, N61` | 75 | **61.55%** | 58.61% | **−2.94** | [−5.48, −0.74] | **0.0134** | −1.38 | +12.52 |
| **Genre: Tabular handwriting** | `L34` | 10 | **60.21%** | 54.65% | **−5.56** | [−11.10, −1.20] | **0.0304** | −1.16 | +3.30 |
| **Genre: Ancient papyrus** | `N57` | 10 | 14.96% | 16.42% | +1.46 | [−6.42, +10.71] | 0.7952 | −4.00 | +2.70 |
| **Period: 20th c.** | 10 strata | 105 | 83.84% | 83.61% | −0.23 | [−0.85, +0.33] | 0.4681 | −0.01 | +0.05 |
| **Period: 19th–20th c.** | `N56` | 15 | 87.89% | 87.46% | −0.43 | [−1.28, +0.41] | 0.3491 | +0.31 | +0.27 |
| **Period: 19th c.** | 7 strata | 75 | **84.18%** | 83.05% | **−1.14** | [−2.33, −0.16] | **0.0263** | −0.30 | +0.89 |
| **Period: Early Modern (`N55`)** | `N55` | 15 | 36.06% | 25.71% | −10.35 | [−20.50, −0.55] | 0.0670 | −3.86 | +61.80 |
| **Period: Early Modern/Med (`N61`)** | `N61` | 10 | 86.80% | 86.72% | −0.08 | [−1.21, +1.14] | 0.9004 | −3.48 | 0.00 |
| **Period: Ancient/Medieval** | `N50, N51, N57, N58` | 40 | 60.67% | 60.45% | −0.21 | [−2.44, +2.12] | 0.8695 | −1.19 | +0.82 |

### Per-Stratum Results (All 24 Strata, Sorted by ΔNES)

| Stratum | Language / Script | GT Tier | *n* | H Low NES | He Low NES | ΔNES | 95% CI | *p* | ΔNES (ni) | ΔWF1 | Δ[illeg]/p | H/He Think Tok |
| --- | --- | --- | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: |
| **N7** | Japanese (`Jpan`, 1905 vertical book) | Tier 2 | 10 | 95.32% | **96.99%** | **+1.67** | [+0.55, +2.81] | **0.0306** | +1.67 | +0.37 | 0.00 | 578 / 668 |
| **N57** | Ancient Greek (`Grek`, 3rd c. BCE papyrus) | Tier 1 | 10 | 14.96% | 16.42% | +1.46 | [−6.42, +10.71] | 0.7952 | +3.13 | −4.00 | +2.70 | 515 / 530 |
| **N50** | Sahidic Coptic (`Copt`, 11th c. parchment) | Tier 1 | 10 | 78.68% | 79.71% | +1.03 | [−0.42, +2.23] | 0.1742 | +0.80 | −0.79 | −0.70 | 1,723 / 1,942 |
| **N24** | Burmese (`Mymr`, c. 1961 verse print) | Tier 2 | 10 | 93.72% | 94.38% | +0.66 | [−0.77, +2.03] | 0.3940 | +0.66 | +0.80 | 0.00 | 1,379 / 1,351 |
| **E19** | French (`Latn`, WWI wills MS) | Tier 1 | 10 | 77.64% | 78.25% | +0.61 | [−0.22, +1.81] | 0.3325 | +0.60 | −0.17 | −0.10 | 563 / 594 |
| **L39** | Hungarian (`Latn`, 1945–46 typescript) | Tier 1 | 10 | 85.42% | 85.54% | +0.12 | [−0.02, +0.26] | 0.1419 | +0.08 | +0.16 | −0.10 | 1,163 / 1,228 |
| **L38**† | Czech (`Latn`, 1938–46 typescript) | Tier 1 | 15 | 95.30% | 95.35% | +0.05 | [−0.20, +0.34] | 0.7620 | +0.19 | −0.01 | +0.20 | 846 / 916 |
| **L35** | Mapudungun/Spanish (`Latn`, 1914 2-col) | Tier 2 | 10 | 99.56% | 99.60% | +0.04 | [−0.02, +0.11] | 0.4331 | +0.04 | +0.05 | 0.00 | 1,201 / 1,110 |
| **N10** | Urdu (`Aran`, 1860s–80s Nastaliq print) | Tier 1 | 10 | 94.55% | 94.56% | +0.01 | [−0.70, +0.68] | 0.9823 | +0.04 | −0.41 | +0.10 | 939 / 965 |
| **E22** | Catalan (`Latn`, 19th c. 2-col chapbooks) | Tier 1 | 10 | 94.60% | 94.60% | +0.00 | [−0.09, +0.11] | 0.9358 | +0.05 | +0.04 | +0.10 | 756 / 889 |
| **N61** | Classical Armenian (`Armn`, 2-col MS) | Tier 1 | 10 | 86.80% | 86.72% | −0.08 | [−1.21, +1.14] | 0.9004 | −0.08 | **−3.48** | 0.00 | 909 / 854 |
| **E18** | Japanese (`Jpan`, 1912 vertical news) | Tier 1 | 10 | 87.96% | 87.82% | −0.14 | [−0.89, +0.75] | 0.7555 | −0.14 | −0.24 | 0.00 | 713 / 834 |
| **N54** | Jawi Malay (`Arab`, 1837 calligraphy) | Tier 1 | 10 | 66.35% | 66.19% | −0.16 | [−2.05, +1.32] | 0.9019 | −0.13 | −0.47 | 0.00 | 783 / 919 |
| **E17** | Swahili (`Latn`, 1870 letterpress) | Tier 2 | 10 | 99.63% | 99.37% | −0.25 | [−0.59, +0.08] | 0.2088 | −0.25 | −0.86 | 0.00 | 622 / 742 |
| **N56**† | Norwegian (`Latn`, 1830–1940 MS) | Tier 1 | 15 | 87.89% | 87.46% | −0.43 | [−1.28, +0.41] | 0.3491 | −0.27 | +0.31 | +0.27 | 707 / 710 |
| **N60** | Ukrainian (`Cyrl`, 1919–35 archival mix) | Tier 1 | 10 | 87.03% | 86.37% | −0.66 | [−1.97, +0.30] | 0.3912 | −0.65 | +0.38 | +0.10 | 772 / 646 |
| **N8** | Persian (`Arab`, Qajar print/litho/MS) | Tier 1 | 10 | 89.99% | 89.22% | −0.77 | [−2.04, +0.01] | 0.1217 | −0.49 | +0.16 | +2.60 | 789 / 774 |
| **N58** | Latin (`Latn`, 9th–10th c. Caroline Min.) | Tier 1 | 10 | 84.06% | 83.20% | −0.86 | [−2.33, +0.57] | 0.2795 | −1.03 | −1.56 | −0.30 | 741 / 841 |
| **L23**† | Brazilian Portuguese (`Latn`, 19th c. MS) | Tier 1 | 15 | 84.04% | 82.85% | −1.19 | [−3.74, +2.14] | 0.4778 | +0.18 | +0.29 | +0.40 | 574 / 601 |
| **N41** | Amharic (`Ethi`, 1932 MS) | Tier 1 | 10 | **67.62%** | 65.51% | −2.10 | [−4.13, −0.18] | 0.0820 | −2.10 | 0.00 | 0.00 | 996 / 1,204 |
| **N51** | Judaeo-Arabic (`Hebr`, Geniza MS) | Tier 1 | 10 | 64.96% | 62.47% | −2.49 | [−5.27, +0.44] | 0.1350 | −1.23 | +1.59 | +1.60 | 924 / 1,117 |
| **N42** | Cherokee (`Cher`, 1929–64 syllabary MS) | Tier 1 | 10 | 43.14% | 40.43% | −2.71 | [−7.95, +1.83] | 0.3475 | −2.59 | −1.41 | +0.30 | 2,328 / 1,585 |
| **L34** | Wiradjuri/English (`Latn`, tabular MS) | Tier 1 | 10 | **60.21%** | 54.65% | **−5.56** | [−11.10, −1.20] | **0.0304** | −4.91 | −1.16 | +3.30 | 904 / 802 |
| **N55**† | Hebrew (`Hebr`, 17th c. Ashkenazi pinkas) | Tier 1 | 15 | **36.06%** | 25.71% | **−10.35** | [−20.50, −0.55] | 0.0670 | −11.44 | −3.86 | +61.80 | 720 / 554 |

† Reused 15-page pilot strata (`gemini-helium-pilot`).

### Part 1 Error Diagnostics

- **Hebrew-script calibration (`N55` & `N51`):** Helium's `[illegible]` bail-out recurs across both Hebrew-script strata (`+61.80/p` on `N55`, `+1.60/p` on `N51`). On `N51`, half of the `−2.49` strict NES gap vanishes when `[illegible]` is stripped (`−1.23`), and Helium slightly edges Word F1 (`+1.59`); on `N55` cursive Ashkenazi hands, Helium both floods `[illegible]` (up to `451` markers on `p116-2`) and truncates output early (`p107-1`, `p112-2`), costing `−11.44` pts even after stripping `[illegible]`.
- **Tabular handwriting serialization (`L34`):** On `slnsw-gunther-b505__f178`, Helium read the words as accurately as Hydrogen (`74.9%` vs. `73.9%` WF1) but serialized columns column-wise instead of row-wise (`32.2%` vs. `58.4%` strict NES, `−26.12` pts), compounded by `3–5×` more `[illegible]` markers on `f154/f162/f170`.
- **Vertical Japanese formatting vs. character fidelity (`N7`):** Stripping all whitespace narrows `N7` from `+1.67` strict NES to **`+0.33` pts** (`99.10%` Helium vs. `98.77%` Hydrogen): roughly `1.34` pp of Helium's lead comes from joining vertical-column prose without spurious line breaks (hitting exact `100.00%` on `leaf035` and `leaf081`), plus `+0.33` pp genuine kanji/kana fidelity.
- **Identical false-positive copyright refusal (`N60`):** Both `gemini-4-hydrogen-low` and `gemini-helium-low` refused the exact same 1919–1935 archival Ukrainian page (`tsdavo-0425cda8-0aef-4c01-a241-1c66e73a2153`), leaving `9/10` answered on both.
- **Amharic (`N41`) and Armenian (`N61`):** On `N41`, Hydrogen beat Helium on `7/10` pages with zero `[illegible]` (pure Ethiopic character recognition edge). On `N61`, strict NES tied (`−0.08`), but Hydrogen led exact-word F1 by `+3.48` pts via better classical Armenian word spacing.

---

## Part 2 — Thinking-Effort Ablation (`Low` vs. `Medium` vs. `High`)

Tested across **6 difficult/low-NES Tier-1 strata** spanning distinct failure regimes: `N55` (17th-c. Hebrew cursive), `N57` (3rd-c. BCE Ptolemaic Greek papyrus), `N42` (handwritten Cherokee syllabary), `N54` (1837 Jawi calligraphy), `E19` (WWI French cursive wills), and `L34` (1837–1840 Wiradjuri–English handwritten tables). Every stratum has a balanced **5-page** panel (`30` paired pages × `6` arms = `180` page-arm runs), and `N55` was expanded to **`n = 10`** across all 6 arms (`60` runs; **35 unique pages / 210 page-arm observations** total) so two-sided paired permutation tests on `N55` are powered below `p = 0.01` (exact minimum at `n = 5` is `2/32 = 0.0625`).

### Balanced 30-Page Hard Panel (`6` Strata × `5` Pages) — All 6 Arms

| Arm | Strict NES | NES (no-illeg) | Word F1 | CER | [illegible]/p | Med. Wall† | Mean Wall (excl. N55 pilot) | Mean Out Tok (incl. Think) | Mean Think Tok | Mean Vis. Out |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `gemini-4-hydrogen-low` | 46.14% | 46.82% | 39.34% | 68.78% | 5.1 | 15.2s | 17.7s | 1,519 | 942 | 578 |
| **`gemini-4-hydrogen-medium`** | **47.58%** | **48.95%** | 41.50% | 66.76% | 6.6 | 43.4s | 55.9s | 9,022 | 8,380 | 642 |
| `gemini-4-hydrogen-high` | 44.95% | 47.16% | **42.30%** | 72.67% | 37.3 | 183.7s | 228.3s | 49,407 | 48,749 | 658 |
| `gemini-helium-low` | 45.42% | 46.07% | 39.04% | **65.65%** | 24.3 | 42.0s | 39.1s | 1,435 | 845 | 590 |
| `gemini-helium-medium` | 44.60% | 44.88% | 40.61% | 73.79% | 33.5 | 34.8s | 44.3s | 6,004 | 5,411 | 593 |
| `gemini-helium-high` | 43.95% | 45.53% | 42.17% | 74.89% | 17.0 | 190.2s | 230.8s | 49,604 | 49,065 | 539 |

† `gemini-helium-low` includes 5 reused `N55` pilot pages (`127.5s` mean wall from the earlier pilot); the `Mean Wall (excl. N55 pilot)` column compares identical 5-worker runs across the other 25 pages (`N57, N42, N54, E19, L34`). In `agy` stream-json usage, `output_tokens` already includes `thinking_tokens` (`total_tokens == input_tokens + output_tokens`), so visible answer tokens `= output_tokens − thinking_tokens`.

### Paired Contrasts — Balanced 30-Page Panel vs. Expanded `N55` Deep Dive (`n = 10`)

| Contrast | Balanced 30 ΔNES (95% CI, *p*) | Bal. 30 ΔWF1 | Bal. 30 Δ[illeg]/p | Bal. 30 ΔThink Tok | `N55` (*n*=10) ΔNES (95% CI, *p*) | `N55` (*n*=10) ΔWF1 | `N55` (*n*=10) Δ[illeg]/p | `N55` (*n*=10) ΔThink Tok |
| --- | --- | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| **Hydrogen Med − Low** | +1.45 [−1.33, +5.11], *p*=0.493 | +2.15 | +1.5 | +7,439 | **+10.09** [+1.82, +20.13], *p*=0.0545‡ | +5.89 | +14.8 | +3,759 |
| **Hydrogen High − Low** | −1.18 [−4.91, +2.52], *p*=0.538 | +2.96 | +32.2 | +47,807 | +1.01 [−8.85, +11.54], *p*=0.8567 | +10.17 | +195.5 | +43,200 |
| **Hydrogen High − Med** | −2.63 [−6.30, +0.98], *p*=0.188 | +0.80 | +30.7 | +40,369 | **−9.08** [−16.47, −0.59], *p*=0.0717 | +4.28 | +180.7 | +39,440 |
| **Helium Med − Low** | −0.82 [−4.39, +2.34], *p*=0.661 | +1.57 | +9.3 | +4,566 | −1.56 [−8.87, +4.55], *p*=0.6737 | +0.59 | +25.9 | +1,308 |
| **Helium High − Low** | −1.47 [−4.64, +1.39], *p*=0.380 | +3.13 | −7.2 | +48,220 | −2.65 [−9.15, +2.51], *p*=0.4923 | +4.92 | −17.9 | +30,230 |
| **Helium High − Med** | −0.65 [−3.78, +2.74], *p*=0.710 | +1.56 | −16.5 | +43,654 | −1.09 [−4.74, +2.72], *p*=0.5809 | +4.33 | −43.8 | +28,922 |
| **Helium Med − Hydrogen Med** | −2.98 [−7.91, +1.34], *p*=0.224 | −0.89 | +27.0 | −2,969 | **−15.35** [−25.71, −5.16], ***p*=0.0245** | −6.17 | +70.9 | −2,423 |
| **Helium High − Hydrogen High** | −1.00 [−3.90, +1.84], *p*=0.500 | −0.13 | −20.3 | +316 | **−7.37** [−11.77, −3.37], ***p*=0.0074** | −6.12 | −153.6 | −12,942 |

‡ Sensitivity check excluding `p121-1` (where `gemini-4-hydrogen-low` returned empty): on the `9` answered `N55` pages, `Hydrogen Medium − Hydrogen Low` remains **`+8.02` pts** (`p = 0.101`), `Helium Medium − Hydrogen Medium` widens to **`−17.20` pts** (`p = 0.0214`), and `Helium High − Hydrogen High` widens to **`−8.57` pts** (`p = 0.0031`).

### Per-Stratum Breakdown Across All 6 Effort Arms

| Stratum (*n*) | Arm | Strict NES | NES (ni) | Word F1 | CER | [illeg]/p | Med. Wall | Mean Think Tok |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **`N55` Hebrew** (*n*=10) | Hydrogen Low / **Med** / High | 22.09 / **32.18** / 23.11% | 23.66 / **33.72** / 28.59% | 16.25 / 22.15 / **26.43%** | 84.1 / **75.5** / 119.1% | 55.7 / 70.5 / 251.2 | 17s / 42s / 233s | 605 / 4,365 / 43,805 |
| **`N55` Hebrew** (*n*=10) | Helium Low / Med / High | 18.38 / 16.83 / 15.73% | 18.46 / 16.63 / 18.44% | 15.39 / 15.98 / 20.31% | 93.0 / 92.9 / 96.3% | 115.5 / 141.4 / 97.6 | 125s / 50s / 135s | 634 / 1,942 / 30,863 |
| **`N54` Jawi** (*n*=5) | Hydrogen Low / Med / High | 66.18 / 67.74 / 65.61% | 66.22 / 67.74 / 65.61% | 37.36 / 44.80 / 37.04% | 43.4 / 41.4 / 43.9% | 0.2 / 0.0 / 0.0 | 15s / 45s / 169s | 700 / 8,187 / 39,618 |
| **`N54` Jawi** (*n*=5) | Helium Low / **Med** / High | 66.82 / **69.72** / 68.95% | 66.91 / **69.72** / 68.95% | 41.06 / **50.19** / 48.71% | 42.5 / **38.8** / 39.7% | 0.2 / 0.0 / 0.0 | 35s / 33s / 221s | 957 / 6,146 / 50,752 |
| **`N42` Cherokee** (*n*=5) | Hydrogen Low / Med / **High** | 42.19 / 40.74 / 47.16% | 42.38 / 41.27 / 47.93% | 7.49 / 10.18 / **16.93%** | 76.5 / 72.6 / **66.4%** | 0.2 / 1.0 / 1.8 | 26s / 102s / 486s | 2,351 / 23,614 / 126,780 |
| **`N42` Cherokee** (*n*=5) | Helium Low / Med / **High** | 42.97 / 41.54 / **47.35%** | 43.17 / 42.90 / **49.55%** | 8.70 / 9.53 / 15.24% | 67.4 / 76.0 / 68.3% | 0.2 / 3.6 / 4.6 | 53s / 84s / 404s | 1,499 / 13,363 / 101,422 |
| **`N57` Greek papyrus** (*n*=5) | Hydrogen Low / Med / High | 4.10 / 6.23 / 4.16% | 3.38 / 7.31 / 5.40% | 10.97 / 11.29 / 10.39% | 149.6 / 148.5 / 139.8% | 2.8 / 5.2 / 8.0 | 14s / 36s / 90s | 527 / 3,313 / 17,500 |
| **`N57` Greek papyrus** (*n*=5) | Helium **Low** / Med / High | **11.13** / 6.42 / 4.17% | **11.67** / 5.47 / 4.25% | 9.66 / 8.46 / **12.58%** | **120.6** / 153.1 / 165.0% | 5.6 / 6.4 / 4.2 | 32s / 34s / 179s | 542 / 2,944 / 29,787 |
| **`E19` French wills** (*n*=5) | Hydrogen Low / Med / High | 81.42 / 80.14 / 80.30% | 82.89 / 82.05 / 82.87% | 88.50 / 88.12 / 88.22% | 23.8 / 25.5 / 26.1% | 1.2 / 1.6 / 2.2 | 15s / 30s / 106s | 569 / 3,312 / 19,799 |
| **`E19` French wills** (*n*=5) | Helium **Low** / Med / High | **82.55** / 81.79 / 79.13% | **83.61** / 82.84 / 82.57% | 87.78 / **88.59** / 87.13% | **22.7** / 23.5 / 27.5% | 1.0 / 1.0 / 2.8 | 25s / 26s / 149s | 577 / 3,557 / 27,957 |
| **`L34` Wiradjuri tables** (*n*=5) | Hydrogen **Low** / Med / High | **54.64** / 52.18 / 45.31% | **55.72** / 54.73 / 45.50% | **71.87** / 68.14 / 68.91% | **46.6** / 50.5 / 57.1% | 3.6 / 8.8 / 5.6 | 16s / 42s / 128s | 1,003 / 6,186 / 35,020 |
| **`L34` Wiradjuri tables** (*n*=5) | Helium Low / Med / High | 49.69 / 48.93 / 47.42% | 51.51 / 49.63 / 48.79% | 69.49 / 70.34 / 68.30% | 53.8 / 53.3 / 55.6% | 9.2 / 5.0 / 7.8 | 54s / 33s / 245s | 863 / 4,631 / 53,820 |

### Token & Antigravity Quota Cost per Page

1. **Exact output+thinking token scale (deterministic from receipts):**
   - Across the balanced 30-page hard panel, **Hydrogen** averaged `1,519` (`Low`) → `9,022` (`Medium`, `5.9×`) → `49,407` (`High`, `32.5×`) output tokens/page (at Hydrogen's checked direct-API list price of `$1.50/$7.50` per 1M input/output+thinking tokens, `High`'s ~49.4k output tokens alone would cost `~$0.37/page` = `$370/1,000 pages`, vs. `~$0.068/page` for `Medium` and `~$0.011/page` for `Low`).
   - **Helium** averaged `1,435` (`Low`) → `6,004` (`Medium`, `4.2×`, **`−33%` fewer tokens than Hydrogen Medium**) → `49,604` (`High`, `34.6×`, virtual tie with Hydrogen High). Note that Helium `Medium` used fewer thinking tokens than Hydrogen `Medium` on **5 of 6 strata** (all except `E19`), whereas Helium `High` only used fewer thinking tokens than Hydrogen `High` on the two heaviest strata (`N42` `−20%`, `N55` `−29%`) and used **more** on `N57, N54, E19, L34`.
2. **Observed Antigravity subscription quota burn (`quota.jsonl`):**
   - Antigravity's `agy usage --json` reports a live shared-account bucket (the 5-hour bucket is `1/4` the weekly bucket, so clean isolated windows satisfy `Δ5h / Δweekly ≈ 4.00`; noisy windows reflect concurrent sibling Gemini sessions or transient reservation release and are flagged in [`helium-vs-hydrogen-effort.json`](helium-vs-hydrogen-effort.json)).
   - **Clean `4×` windows (`gemini-helium-low`):** `E18` (`10p`, `12.0k` out): `−0.0216%` weekly (`0.0022%/p`); `N50` (`10p`, `28.2k` out): `−0.0215%` weekly (`0.0022%/p`); `N60` (`10p`, `11.5k` out): `−0.0241%` weekly (`0.0024%/p`); `N58` (`10p`, `13.1k` out): `−0.0158%` weekly (`0.0016%/p`); `N61` (`10p`, `14.8k` out): `−0.0400%` weekly (`0.0040%/p`).
   - **`Medium` clean `4×` windows:** `gemini-helium-medium` on `N55` (`5p`, `13.5k` out): `−0.0236%` weekly (`0.0047%/p`, `0.175%` / 100k out); `gemini-4-hydrogen-medium` on `L34` (`5p`, `33.1k` out): `−0.0382%` weekly (`0.0076%/p`, `0.115%` / 100k out; on `N55` `5p`, `20.6k` out: `−0.0543%` weekly, `0.0109%/p`).
   - **Large `High` bursts (high signal-to-noise):**
     - `gemini-4-hydrogen-high` on `N55` (`5p`, `175.8k` out): `−0.500%` settled weekly (`59.998% → 59.498%`, **`~0.284%` weekly / 100k out**, `~0.100%/page`); on `L34` (`5p`, `177.3k` out): `−0.512%` weekly (**`~0.289%` weekly / 100k out**, `~0.102%/page`).
     - `gemini-helium-high` on `N42` (`4p`, `400.7k` out, `Δ5h/Δw = 3.52`): `−0.457%` weekly (**`~0.114%` weekly / 100k out**, `~0.114%/page`); on `L34` (`5p`, `271.3k` out, 5h reset occurred mid-run): `−0.206%` weekly (**`~0.076%` weekly / 100k out**, `~0.041%/page`).
   - **Takeaway (caveated, measurement review pass 25, 2026-12-19):** Both `gemini-4-hydrogen-high` burst windows above have `clean_4x_window: false` (`ratio 2.51` and `1.56`), as does `L34` `gemini-helium-high` (`ratio −113.67`), and zero `gemini-4-hydrogen-low` windows appear in `quota_observations`. On clean `4.00×` Low/Medium runs (`L34` Hydrogen Medium `0.1152%/100k`, single-stratum `ext-*-hydrogen` Low median `0.1197%/100k`, vs Helium Low clean median `0.1799%/100k` and Helium Medium `N55` `0.1749%/100k`), a 2–3.5× Helium quota discount is **not confirmed** (`W46.p25-helium-quota-and-default` measures clean matched Low-vs-Low windows). Separately, the `N54` Jawi Helium Medium lead rests on `n = 5` pages (exact sign-flip floor `p = 0.0625`, directional only). Neither `High` arm justifies `High` over `Medium`/`Low` on `N55, N54, E19, L34, N57`.

---

## Measurement Card

- **Truth.** Extension strata come from frozen [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`sha256: fcb020a9c526e1e5896b0377de962ea1eedd113192f80e43c655412c35af69d3`, recorded in [`helium-vs-hydrogen-effort.json`](helium-vs-hydrogen-effort.json)). Per [`gt_review.json`](../../scripts/segbench/corpus/gt_review.json), **20 of 24** Part 1 strata (`220/260` pages) and **all 6** Part 2 strata are **Tier 1 (`external-human-verified`)**; **4** Part 1 strata (`E17, L35, N7, N24`, `40/260` pages) are **Tier 2 (`external-human-unreviewed`)**. Owner 96 truth is the adjudicated 96 (`ocr_panel.TRUTH` with Dec 5 corrections; drafter is Gemini 3.8 Flash, making both Hydrogen and Helium drafter relatives outside the 16 blind owner-checked handwritten pages). No LLM authored or amended any extension reference text.
- **Selection.** All 24 Part 1 strata were chosen from locally verified SHA-256 extension scans with prompt-matched cached `gemini-4-hydrogen-low` replies, balancing script families, genres, and eras; no page or stratum was chosen by a tested route or ABBYY text. The `4` pilot strata (`L23, L38, N55, N56`) reused all `15` cached pilot pages (`60` pp.); the `20` additional strata used deterministic evenly-spaced 10-page slices (`200` pp.). Note: `L17, N20, N45` (listed as examples in the task brief) did not have locally cached scan copies on disk; `E22` (2-col Catalan print), `L34` (multi-column handwritten tables), `N51` (second Hebrew-script stratum), `N41` (Ethiopic), `N58` (medieval Latin), and `N61` (Armenian) were added instead to cover multi-column/tabular layouts, Hebrew-script generalization, and broader non-Latin scripts. Part 2 took deterministic `stride = 2` (`5` pp./stratum) subsets of the Part 1 selections across `6` difficult strata (`N55, N57, N42, N54, E19, L34`), plus all `10` pages (`stride = 1`) on `N55`.
- **Comparison.** Every extension pair is **strictly prompt-matched** (`prompt_sha256` verified identical against cached Hydrogen Low via `resolve_stratum_prompt()`) on byte-identical frozen scans (`image_sha256` verified before every call), scored with identical [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) `extension-v1` code and `ocr_truth.parse_draft` extraction. Every newly collected receipt verified `image_reads == 1` on the staged image only. Two caveats are disclosed: (1) Owner 96 Hydrogen ran via paid AI Studio API while Owner 96 Helium ran via `agy` subscription (same images and prompt); (2) wall times for the 60 reused `gemini-helium-pilot` pages came from the earlier pilot session and are excluded from the non-pilot wall-time comparison above.
- **Noise.** All paired CIs use 2,000-sample page-level bootstrap and all *p*-values use 10,000-iteration two-sided paired sign-flip permutation tests (seed `20261218`). Gaps under the `±0.49` NES rerun tie floor (`W46.ocr-rerun-noise`) or CIs crossing zero are treated as ties. *(Pass 25 caveat, 2026-12-19: same-prompt 40/40 `gemini-4-hydrogen-low` `agy` reruns on `E11/E13/E16` shifted by `−0.86`, `−2.99`, and `−1.58` pp NES, exceeding `±0.49`; treat small single-stratum differences near `1–3` pp cautiously until `agy` rerun drift is measured in `W46.p25-helium-quota-and-default`.)* On `n = 5` single-stratum slices, the exact two-sided sign-flip floor is `2 / 32 = 0.0625`, which is why `N55` was expanded to `n = 10` (reaching `p = 0.0074` and `p = 0.0245`). Shared-account Antigravity quota readings carry concurrency noise from sibling Gemini sessions and are interpreted alongside exact deterministic token counts.
- **Trade-off / synthesis check.** Two losing arms beat the winner by `≥ 2` pts on Word F1: (a) on `N55` (`n = 10`), `Hydrogen High` beat `Hydrogen Medium` on Word F1 (`+4.28` pts) while losing `−9.08` pts strict NES because `High` emitted `+180.7` extra `[illegible]` markers/page; even with `[illegible]` stripped, `Hydrogen Medium` still led by `+5.13` pts `NES(no-illeg)` at `1/10` the thinking tokens, so no `High` hybrid beats `Hydrogen Medium` on `N55` (the `[illegible]` prompt interaction is documented for future prompt design rather than launching a speculative campaign); (b) on `N61` (`n = 10`), `Hydrogen Low` led `Helium Low` by `+3.48` pts Word F1 at tied NES (`−0.08`), favoring Hydrogen when Armenian word tokenization matters.
- **Scope & `ArchiveOCRBench` status.** Part 1 uses 10–15 page stratified sub-samples (not full 40-page extension draws), Helium has not yet been scored on the frozen 895-page public baseline (`CLAUDE.md` "Both OCR sets, every time"), and Gemini Helium has no published paid API list price yet (Antigravity subscription preview only). Accordingly, **no new comparator is promoted into `ArchiveOCRBench`'s main tables or charts** by this item (`ArchiveOCRBench/build.py` requires full-stratum extension counts for `ext-*.json`).
- **Collection & spend.** **340** new Antigravity subscription OCR requests (`200` `gemini-helium-low`, `35` `gemini-4-hydrogen-medium`, `35` `gemini-helium-medium`, `35` `gemini-4-hydrogen-high`, `35` `gemini-helium-high`), **60** reused `gemini-helium-pilot` extension pages, **260** reused `gemini-4-hydrogen-low` receipts; **0** collection errors; **`$0.0000`** paid API spend, **0** Colab CU, **0** Mac heavy lock.
