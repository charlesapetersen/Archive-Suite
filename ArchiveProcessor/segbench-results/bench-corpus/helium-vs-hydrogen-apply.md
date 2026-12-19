# Recommendations: Applying Helium vs. Hydrogen & Thinking-Effort Findings (`W52.bench-helium-vs-hydrogen-apply`)

2026-12-18 (updated 2026-12-19 by `W46.p25-helium-quota-and-default` after Pass 25) · **Update:** clean paired Low-vs-Low Antigravity quota checks ([`p25-helium-quota-and-drift.md`](p25-helium-quota-and-drift.md)) did **not** confirm the claimed `2–3.5×` Helium quota discount (`~1.22×` in the quietest paired `4.00×` `E11` window; `ratio ≈ 4.00` does not exclude concurrent shared-account sessions), and `gemini-helium-app` (`29.71 s/p`) pushes the default 1,000-page / 8-hour wizard batch to `8.90–9.48 h`. **Keep `gemini-4-hydrogen-low` as the default `agy` pick**; `gemini-helium-low` remains optional for clean/modern print. Runtime wizard routing alignment is tracked in `W52.proc-wizard-preference-effort-routing`.

Sources reviewed:
- [`helium-vs-hydrogen-effort.md`](helium-vs-hydrogen-effort.md) (paired 24-stratum / 260-page extension map + 96 owner pages + 210-run `Low`/`Medium`/`High` ablation; `$0.0000` paid API spend)
- [`docs/HISTORICAL_OCR_GUIDE.md`](../../../docs/HISTORICAL_OCR_GUIDE.md#L284-L290)
- Current Archive Processor code: `ProviderModels.swift` (`LLMModel.hydrogenID`), `GeminiClient.swift` (`thinkingConfig`, `hydrogenOCROutputLimit`), `GeneralInterviewView.swift` (`subscriptionRoute(.gemini)`), `PageKindRouting.swift` (`agentCandidates(.gemini)`), `LocalAgentConfig.swift`, `SettingsSubscriptionsTab.swift`, `LocalAgentWizard.swift`, `OCRRefusalFallback.swift`

---

## 1. Benchmarking Work Recommendations

| Sweep / Role | Recommended Route | Rationale & Trade-offs |
| --- | --- | --- |
| **Clean / ceiling (`≥ 90%`) & routine print / typescript / East–SE Asian print sweeps** | **`gemini-helium-low`** (optional) or **`gemini-4-hydrogen-low`** | Ties Hydrogen Low on Owner 96 (`97.47%` vs. `97.49%`), beats it on English handwriting (`+0.57` pts, *p* = 0.036), edges ahead on ceiling strata (`+0.29` pts, *p* = 0.054) and East/SE Asian print (`+0.73` pts; `N7` `+1.67` pts, *p* = 0.031). **Quota caveat (2026-12-19):** the earlier `~2.5–3.5×` discount claim was not confirmed on clean paired `4.00×` Low-vs-Low windows (`~1.22×` on the quietest `E11` pair; [`p25-helium-quota-and-drift.md`](p25-helium-quota-and-drift.md)). |
| **Mid-difficulty archival strata (`70–90%`)** | **`gemini-helium-low`** (or `gemini-4-hydrogen-low` when Armenian word F1 / Persian `[illegible]` matters) | Statistical tie across 10 mid-tier strata (`−0.29` pts, *p* = 0.284). Prefer Hydrogen when exact-word F1 on Armenian (`N61` `+3.48` WF1) or fewer `[illegible]` bail-outs on faint Persian (`N8`) is the priority. |
| **Hard sweeps (`< 70%`), Hebrew manuscripts (`N51, N55`), multi-column handwritten tables (`L34`), low-resource non-Latin MS (`N41, N42`)** | **`gemini-4-hydrogen-low`** | Hydrogen leads significantly on the 7 hard strata (`+3.61` pts, *p* = 0.010), Hebrew (`+7.21` pts, *p* = 0.038), `L34` (`+5.56` pts, *p* = 0.030), and `N41` (`+2.10` pts). Avoids Helium's `[illegible]` flooding and column-order flips. |
| **Thinking-effort default for sweeps** | **`Low` always**; add **`Medium`** only on hard paleography | Raising effort to `High` burns **~48k extra thinking tokens/page (~33–35× output tokens, 6–13× wall time)** yet **lowers** strict NES on 5/6 hard strata (`−1.18` Hydrogen, `−1.47` Helium) via `[illegible]` self-censorship (`+195.5/p` on `N55`) and column flips (`−9.33` pts on `L34`). `Medium` helps on `N55` (`Hydrogen Medium` `+10.09` pts); on `N54` Jawi (`n = 5`, exact sign-flip floor *p* = 0.0625), `Helium Medium` led directionally (`+2.90` NES / `+9.13` WF1) — treat as directional, not conclusive. |

### Comparator / Measurement Gaps Before Promoting Helium
- **Do NOT promote `gemini-helium-low` into `ArchiveOCRBench` main tables/charts yet:** no full-stratum 40-page extension draws, no frozen 895-page public baseline, and no published paid API list price (Antigravity subscription preview only).
- **Recommended small follow-up measurement (`$0`, subscription):** run an **app-request parity check** equivalent to `ocr_hydrogen_app_request.py` using `gemini-helium-low` on the Owner 96 via `agy`. The paired study used `ocr_panel.PROMPT`, whereas the app's Setup Wizard measures `gemini4-hydrogen-app` (`hydrogen-app-request-96.md`, 96.26% NES, 11.47 s/p).
- **Optional prompt-design note (low priority):** under `ocr_panel.PROMPT`'s explicit `[illegible]` instruction, `High` effort over-abstains on cursive Hebrew (`+195.5/p`). If a future paleography prompt experiment runs, test softer `[illegible]` wording separately rather than launching a `High` sweep.

---

## 2. Archive Processor (App) Recommendations

1. **Direct API default (`LLMModel.hydrogenID` = `gemini-4-hydrogen`) — NO CHANGE:**
   - Keep `gemini-4-hydrogen` at `Low` (`GeminiClient.thinkingConfig` defaults `nil` → `.low`, `hydrogenOCROutputLimit = 8192`). Helium has no AI Studio / paid API endpoint or published price yet.
2. **Setup Wizard (`GeneralInterviewView.subscriptionRoute(.gemini)`) & `settings_routes.py`:**
   - **Decision (2026-12-19, `W46.p25-helium-quota-and-default`):** keep `("gemini4-hydrogen-app", "gemini-4-hydrogen-low")` as the default `agy` pick. `gemini-helium-app` (`29.71 s/p` vs. `11.47 s/p`) pushes the default 1,000-page / 8-hour wizard batch to `8.90–9.48 h` (`"Outside your limits"`), and clean paired Low-vs-Low windows did not confirm the claimed `2.5–3.5×` quota savings (`~1.22×` on `E11`). Offer `gemini-helium-low` only as an opt-in choice for clean/modern print.
3. **Settings (`SettingsSubscriptionsTab.swift` / `LocalAgentWizard.swift`) & User Guidance:**
   - Add concise preset descriptions / help text beside the `agy` model override explaining the three measured regimes:
     - **`gemini-helium-low`** — *Optional alternative* for clean print, typescripts, modern English/European archives, and East/SE Asian print (no verified `2.5–3.5×` quota discount; `~1.22×` in the quietest paired `4.00×` `E11` window).
     - **`gemini-4-hydrogen-low`** — *Default / safer all-rounder* for mixed collections, handwritten multi-column tables, Hebrew, and low-resource non-Latin scripts.
     - **`Medium` (`gemini-4-hydrogen-medium` / `gemini-helium-medium`)** — *Hard paleography only* (4–6× tokens, ~33–45 s/page; `Hydrogen Medium` for cursive Hebrew; `Helium Medium` directional on `N54` Jawi calligraphy, `n = 5`, sign-flip floor *p* = 0.0625).
   - **Explicitly warn against `High` thinking** in Settings/help text (~33–35× tokens, 6–13× wall time, worse strict NES on 5/6 hard strata due to `[illegible]` over-emission and column-order flips).
4. **Page-Kind / Difficulty Routing (`PageKindRouting.swift`):**
   - Keep `PageKindRouting.agentCandidates(.gemini)` returning `[]` for now (CLI IDs in `agy models` do not match API IDs).
   - Only after app-request parity passes, consider an optional `agy`-native allowlist for automatic routing: clean/Latin/East–SE Asian print → `gemini-helium-low`; Hebrew/tabular/hard non-Latin → `gemini-4-hydrogen-low` (with optional `Medium` escalation for calligraphy/early-modern cursive, never `High`).
5. **Refusal Fallback (`OCRRefusalFallback.swift`):**
   - Keep `agentRefusalRoutes` enabled for both models: both `gemini-4-hydrogen-low` and `gemini-helium-low` emitted the identical false-positive copyright refusal on `N60` (`tsdavo-0425cda8-0aef-4c01-a241-1c66e73a2153`).

---

## 3. Caveats & Open Risks
- **Unmeasured app-request prompt:** the paired study used `ocr_panel.PROMPT`, not the app's own `OCRPrompt.build(...)` + JPEG upload path.
- **Shared-account quota noise:** Antigravity `agy usage --json` shares buckets across concurrent sibling Gemini sessions; the ~2.5–3.5× discount rests on clean `4×` windows and large `High` bursts alongside deterministic token counts.
- **Preview status & API pricing:** Helium is currently an Antigravity subscription preview with no published paid API list price.
- **Owner 96 drafter overlap:** Owner 96 truth was drafted by Gemini 3.8 Flash (a relative of both Hydrogen and Helium) outside the 16 owner-checked handwritten pages.

---

## 4. Decisions Needed From Owner
1. **Benchmark policy:** Adopt `gemini-helium-low` for clean/mid sweeps (keeping `gemini-4-hydrogen-low` on hard/Hebrew/tabular/non-Latin, `Low` default, `Medium` paleography-only, no `High`), or keep `gemini-4-hydrogen-low` everywhere?
2. **Follow-up measurements:** Run the small `$0` `gemini-helium-low` app-request Owner 96 parity check (`ocr_hydrogen_app_request.py` equivalent) to unlock `gemini-helium-app`? (And separately: run or skip the 895-page public baseline for `ArchiveOCRBench`?)
3. **App defaults & Settings UI:** Keep `gemini-4-hydrogen-low` as the Setup Wizard's default `agy` pick and add `gemini-helium-low` + `Medium` guidance as opt-in choices (recommended), or switch the wizard's default `agy` pick to `gemini-helium-low` once parity passes?
