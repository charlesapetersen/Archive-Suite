# W52.note-link-diag-and-reader-screen & 6+1 Endnote Staging Report

**Date:** 2026-12-13 · **Cost:** `0 CU` (Mac-local, zero Colab spend, zero paid API calls)  
**Scope:** Completes Dec 13–14 Mac-local prep (`Action 3` of `execution-plans/colab-dec27-finetune-plan.md`): (1) source-pixel admission, 2-up spread cut plans, and Vision OCR staging for the 6+1 fresh endnote panel; (2) 11-stage oracle-substitution attribution on diagnostic-8; (3) `fresh-ctrl-1` 7-link pixel audit & `fresh-sym-1` writer-ceiling verification; and (4) 44-crop Mac downloadable reader screen feeding the Priority `1B` gate.

---

## 1. 6+1 Endnote Panel Staging (`W52.proc-note-link-def-and-router` Prep) — READY FOR BLIND CLAUDE REFERENCE

Direct source-pixel inspection of the preliminary 7-book shortlist (`numbered-endnotes/panel-pre-admission-v1.json`) rejected **4 non-qualifying works** before any model or reference ran:
- **Rejected (4):**
  - `NN7DZDK8` (*Roaring Camp*, 72p): partial excerpt (Prologue–Ch. 3) with **no Notes section** in PDF and heavy yellow highlighter.
  - `DFUW68I8` (*Inbreeding and Outbreeding*, 321p): numbered bibliography (`LITERATURE`, 1–204), not an endnotes (`Notes`) section.
  - `IL3Z95J8` (*Routledge Handbook of the Sociology of Higher Education*, 64p): edited volume with author-date citations and per-chapter `References`, zero numbered endnotes.
  - `4BQNZCEY` (*Inequality*, 141p): per-chapter `NOTES` sections (deferred behind 2.0 per `note-link-endnote-target.md:24`), not a single backmatter Notes section.
- **Admitted (6+1, 100% source-pixel verified, `DISJOINT_OK` against all `.maintenance/note-link-master-inventory.v3.json` pools):**

| Anon ID | Stratum | Layout | Source Pages | Wide Pages Split | Prepared Pages | Notes Range (0-based, prepared) | Sampled Pages (0-based) | Vision OCR Status |
|---|---|---|---:|---:|---:|---|---:|---|
| `fresh-backmatter_endnotes-1` | `backmatter_endnotes` | `1col` | 191 | 0 | 191 | `176..186` | 12 | **Captured** |
| `fresh-backmatter_endnotes-2` | `backmatter_endnotes` | `1col` | 200 | 0 | 200 | `180..184` | 12 | **Captured** |
| `fresh-backmatter_endnotes-3` | `backmatter_endnotes` | `1col` | 333 | 0 | 333 | `303..316` | 12 | **Captured** |
| `fresh-backmatter_endnotes-4` | `backmatter_endnotes` | `1col` | 319 | 0 | 319 | `275..277+` | 12 | **Captured** |
| `fresh-backmatter_2up-1` | `backmatter_2up` | `2up` (mixed) | 295 | 82 (med cut `0.4876`) | 377 | `286..363` | 12 | **Captured** |
| `fresh-backmatter_2up-2` | `backmatter_2up` | `2up` | 41 | 41 (med cut `0.5769`) | 82 | `76..77` | 12 | **Captured** |
| `fresh-no_notes_control-1` | `no_notes_control` | `1col` | 68 | 0 | 68 | None | 15 | **Captured** |
| **Total (6+1)** | | | **1,447** | **123** | **1,570** | | **87** | **7/7 Captured** |

- **Disjointness receipt:** `DISJOINT_OK` (`0` work-key, PDF SHA-256, or bibliographic collisions against `66` train, `8` val, `5` prior diagnostic keys, `8` sealed-8 diagnostic, `7` `def_router_final_7`, `9` permanent printed-note holdouts, and `9` permanent citation holdouts; receipt SHA-256 `02125969c3cc…`).
- **2-up spread cut plans:** Visually verified with cut-line overlays (`numbered-endnotes/spread_plans/`): `fresh-backmatter_2up-2` required off-center gutter cuts (`0.5289–0.5936`, median `0.5769`) due to a ~14% left black scan border; `fresh-backmatter_2up-1` used `0.4778–0.5157` (median `0.4876`) across its 82 wide spread pages.
- **Ready for blind Claude Sonnet 5.5 + Haiku 4.5 drafting:** All 7 prepared PDFs (`numbered-endnotes/input/<KEY>/book.pdf`), compiled matcher/capture binaries (`bins/bins.json`), whole-book Vision evidence (`evidence/<KEY>_evidence.json`), and body/Notes sampling ranges (`sampling_plan.json`, `87` total sampled pages) are staged in `~/Library/Caches/ArchiveSuiteRehearsal/W52.proc-note-link-def-and-router/numbered-endnotes/`.

---

## 2. Diagnostic-8 Stage-by-Stage Oracle Attribution (307 References, Fixed Matcher + Frozen v2)

Measured on cached whole-book evidence (`r7.json`, `replay/<KEY>_{baseline,v2}`, `sealed-fresh-eval/reports/<KEY>_v2_report.json`):

| Book | S1 Refs | S2 Vision Note Line | S3 Vision Labeled Start | S4 Routed (Heur / Targ) | S5 Tile/Base Covered | S6–8 Localized (`center_recalled`) | S9 Swift Matched | S10 Written to PDF | S11 Exact Click |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `fresh-sym-1` | 84 | 84 | 74 | 84 / 11 | 84 | **18** | 3 | 4 | **3** |
| `fresh-sym-2` | 41 | 41 | **0** | 41 / 25 | 41 | **37** | 7 | 7 | **7** |
| `fresh-sym-3` | 1 | 1 | 1 | 1 / 0 | 1 | **1** | 1 | 1 | **1** |
| `fresh-2up-1` | 54 | 50 | **25** | 53 / 31 | 54 | **52** | 12 | 12 | **12** |
| `fresh-bm-3` | 54 | 54 | 54 | 54 / 47 | 54 | **54** | 54 | 54 | **54** |
| `fresh-bm-1` | 43 | 42 | 42 | 43 / 37 | 43 | **41** | 32 | 32 | **32** |
| `fresh-bm-2` | 30 | 30 | 25 | 26 / 18 | 30 | **25** | 16 | 16 | **16** |
| **Total (7 note books)** | **307** | **302 (98.4%)** | **221 (72.0%)** | **302 / 169** | **307 (100%)** | **228 (74.3%)** | **125 (40.7%)** | **126** | **125 (40.7%)** |
| **Non-tabular (6 books)** | **223** | **218 (97.8%)** | **147 (65.9%)** | **218 / 158** | **223 (100%)** | **210 (94.2%)** | **122 (54.7%)** | **122** | **122 (54.7%)** |

**Key error-budget takeaways before spending Colab CU:**
1. **Downstream definition/matching loss dominates non-tabular books (`88` of `210` localized markers = `41.9%` lost after localization):** `fresh-2up-1` loses `40` (`52 → 12`), `fresh-sym-2` loses `30` (`37 → 7`), `fresh-bm-1` loses `9` (`41 → 32`), and `fresh-bm-2` loses `9` (`25 → 16`). Vision missed leading note-start labels on `76/223` (`34.1%`) non-tabular references (`41/41` on `fresh-sym-2`, `29/54` on `fresh-2up-1`, `5/30` on `fresh-bm-2`, `1/43` on `fresh-bm-1`).
2. **Genuine weight-level localization loss is `79` refs total:** `66` on tabular `fresh-sym-1` (`18/84 = 21.4%`), plus only `13` across all 6 non-tabular books (`5` on `fresh-bm-2`, `4` on `fresh-sym-2`, `2` on `fresh-2up-1`, `2` on `fresh-bm-1`, `0` on `fresh-bm-3` & `fresh-sym-3`).
3. **Target-gated routing vs heuristic:** Target gating routed `169/307` (`55.0%`) vs `302/307` (`98.4%`), dropping `9` exact links (`125 → 116`) exclusively on pages where Vision failed to parse any unlinked note target.
4. **PDF writing (`S9 → S10 → S11`):** `0` matched links were lost to PDF writing or click readback at current recall (`125` matched → `125` exact + `1` baseline `wrong_note` on `fresh-sym-1`).

---

## 3. `fresh-ctrl-1` (7 Whole-Book Links) & `fresh-sym-1` Writer-Ceiling Audits

### 3.1 `fresh-ctrl-1` (`1,374` pp, Congressional Hearing — `0/66` Sampled Control Links)
Direct pixel inspection of all 7 whole-book links emitted by `v2` (`2` baseline Vision + `5` VLM-added):
- **4/7 Exact Real Unannotated Table Footnotes:** `p. 387` (VLM, `1`), `p. 904` (VLM, `1`), `p. 914` (baseline+v2, `1`), `p. 1318` (VLM, `*`) — genuine statistical-table footnotes scattered outside the 66 sampled prose control pages.
- **1/7 Real Table Footnote → Wrong Table on Same Page:** `p. 868` (VLM, `1`) — real Table I title footnote `1` linked to Table II's `1 Not available.` at bottom of page.
- **2/7 True False Positives (`0.15%` of `1,374` pages):**
  - `p. 1046` (baseline Vision, `6`): stray prose artifact `6` linked to numbered summary item `6. Repeal of all excise taxes...`.
  - `p. 1273` (VLM, `1`): real table title footnote `1` linked to numbered prose paragraph `1. The preemption of available national resources...` instead of the table's own `1` note immediately below the table.

### 3.2 `fresh-sym-1` (`84` Refs: `65` `†`, `7` `*`, `2` `‡`, `10` numeric) — Writer Overlap vs Localization Ceiling
- Dense stacked `†` markers have a **median vertical pitch of `8.52 pt`** (min `1.80 pt`, p90 `17.27 pt`).
- Evaluating `note_link_exact_replay.clickable()` (`10 × 10 pt` minimum clickbox) + `touches()` on all `84` oracle ground-truth boxes verifies **both** ceilings exactly:
  - **Mutually non-overlapping `10 × 10 pt` clickboxes:** **`32/84 (38.1%)`** — exact reproduction of `note-link-vlm-localize.md:120`.
  - **Greedy sequential `10 × 10 pt` writer (keeps every other row in an `8.52 pt` stack):** **`61/84 (72.6%)`** (`0` wrong, `0` ambiguity).
  - **With `<= 8.0 pt` min clickbox (no `10 pt` expansion):** **`84/84 (100.0%)`**.
  - **Implication:** Retraining `1A` genuinely unlocks localization headroom (`18/84 → >= 65/84`) AND greedy clickable links (`3/84 → up to 61/84`), while clearing `61/84 → 84/84` requires a 2.0 writer clickbox adjustment for dense tables.

---

## 4. 44 Diagnostic Footnote Crops — Mac Downloadable Reader Screen (Priority `1B` Part A)

Evaluated **before target gating** via `ArchiveProcessor/scripts/segbench/note_link_mac_reader_screen.py` on the exact 44 cached lower-page crops (`20` `fresh-sym-2` [41 refs], `24` `fresh-2up-1` [54 refs]; `95` same-page refs total, `4` missing Vision lines on `fresh-2up-1`), offline from local HF/MLX snapshots under `mac-heavy-lock.py`:

| Reader (`mode`) | Peak MLX / RSS | Wall (`s/crop`) | `fresh-sym-2` Recall (raw / rep / 41) | `fresh-sym-2` Exact (`v2=7`) | `fresh-2up-1` Recall (raw / rep / 54) | Missing Vision Lines Recov. | `fresh-2up-1` Exact (`v2=12`) | Pooled Raw Recall | Pooled Wrong / Lost |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| **Apple Vision (baseline)** | — | — | `0 / 0 / 41` | `7` (`0` wrong) | `18 / 18 / 54` | `0 / 4` | `12` (`0` wrong) | `18/95 (18.9%)` | `0 / 0` |
| **Claude Sonnet 5.5 (`box`, cloud ref)** | — | — | `41 / 41 / 41` | **27** (`0` wrong) | `50 / 50 / 54` | — | **21** (`1` wrong) | **91/95 (95.8%)** | `1 / 0` |
| **`Qwen3.5-4B-MLX-4bit` (`box`)** | `4.27 / 1.37 GiB` | `201.4 s` (`4.58`) | `10 / 6 / 41` | `3` (`3` wrong, `5` lost) | `4 / 18 / 54` | `0 / 4` | `12` (`0` wrong) | `14/95 (14.7%)` | `3 / 5` |
| **`Qwen3-VL-8B-Instruct-4bit` (`box`)** | `6.43 / 3.42 GiB` | `254.0 s` (`5.77`) | `9 / 8 / 41` | `4` (`1` wrong, `4` lost) | `7 / 21 / 54` | `0 / 4` | `12` (`3` wrong) | `16/95 (16.8%)` | `4 / 4` |
| **`Qwen3-VL-8B-Instruct-4bit` (`ocr`)** | `6.43 / 3.42 GiB` | `785.5 s` (`17.85`) | `0 / 0 / 41`* | `7` (`0` wrong) | `36 / 30 / 54` | `1 / 4` | **18** (`4` wrong) | `36/95 (37.9%)` | `4 / 0` |
| **`LightOnOCR-3-4B-MLX` (`ocr`)** | — | — | *Blocked: local snapshot incomplete (`config.json` absent)* | — | — | — | — | — | — |

*\*With post-hoc Unicode superscript normalization (`⁰¹²³⁴⁵⁶⁷⁸⁹ → 0-9`), `Qwen3-VL-8B-Instruct-4bit (ocr)` recovered `6/41` (`14.6%`) tail note-opening lines on `fresh-sym-2`.*

**Priority `1B` Part A Verdict:**
- **Zero-shot Mac downloadable readers do NOT meet the `>= 90%` recall / `<= 1%` wrong skip bar.** In box mode, both `Qwen3.5-4B` (`14.7%`) and `Qwen3-VL-8B` (`16.8%`) miss `> 83%` of footnote starts and break `fresh-sym-2`'s ordinal fallback (`lost=4..5`, `wrong=3..4`). In plain OCR mode, `Qwen3-VL-8B` proves the tiny digits on `fresh-2up-1` are visually readable at 4-bit MLX (`36/54` raw recall, `12 → 18` exact, `1/4` missing Vision line recovered), but at `17.85 s/crop` with `4` wrong links (`18.2%` wrong) and `0/41` (`6/41` superscript-normalized) on `fresh-sym-2`.
- Consequently, the Priority `1B` 3-way gate (`TRIGGER` vs `SKIP` vs `INCONCLUSIVE`) is now cleanly determined by **Part B (official 6+1 endnote evaluation & oracle attribution)** once the blind Claude Sonnet 5.5 + Haiku 4.5 reference finishes.
