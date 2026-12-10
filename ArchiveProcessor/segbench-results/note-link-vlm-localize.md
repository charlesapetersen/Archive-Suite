# Exact printed-note clicks with 300 DPI strips and local VLM localization

**W52.proc-note-link-vlm-localize · 2026-12-06 (updated 2026-12-08 with audited training and sealed 8-book evaluation)**

## Executive verdict & packaging recommendation (`W52.proc-note-link-vlm-ship`)

**Disposition: Local VLM localization solved body-marker grounding and precision, but the end-to-end 8-book fresh panel failed 3 of 11 acceptance gates (`acceptance_passed: false`). Recommend HOLDING packaging for 1.1 and keeping corrected Apple Vision as the default route** until downstream note-definition recognition in `PrintedNoteLinks.swift` and Stage-1 page routing are fixed.

- **What succeeded:** Fine-tuning `Qwen/Qwen3-VL-4B-Instruct` (selected over `Qwen2.5-VL-3B-Instruct` after 3B failed Gate-2 dry-run crop-shift equivariance) on 2,415 verified 300-DPI strips achieved **0.9464 center F1** (`98.15%` precision, `0/72` hard-negative FPs, `0.212 × 0.204 pt` median error) on 177 unseen-book validation strips, passed 40-strip Torch ↔ MLX parity in both 8-bit (`4.77 GiB`) and 4-bit (`2.895 GiB` / `3.108 GB`), and hit **87/98 (88.8%) exact links** (**100% of oracle ceiling**, `98/98` body centers, `0/87` wrong) on the 2-book diagnostic set. On the **sealed 8-book fresh panel** (307 references, 66 control pages, 3,361 total pages; model and replay config frozen prior to reference assembly and inference), the 4-bit MLX route raised strict body-marker localization (`≤ 7 × 5 pt`, exact label) from **134/307 (43.6%) to 228/307 (74.3%, +30.6 pp)** — and **210/223 (94.2%)** across the 7 non-tabular books — while passing all precision, safety, stratum-gain, Vision-strip-margin, and worker peak-RAM gates: **0/32 (0.00%) VLM-added wrong links**, **1/96 (1.04%) overall wrong** (from Vision baseline), **0 duplicates**, **0 baseline links lost (63/63 preserved)**, **0/66 control-page FPs**, **+9.77 pp over Vision-only strips** (`95/307` vs `65/307`), positive gains on both symbol (`+4`) and backmatter (`+26`, `+20.47 pp`), and **5.082 GB (4.733 GiB)** worker lifetime peak physical footprint (`≤ 10.0 GB`).
- **Why 3 gates failed (blocking 1.1 default packaging):**
  1. **Pooled exact coverage `95/307 (30.94%) < 75.0%`** and **pooled gain vs Vision `+10.42 pp < +15.0 pp`** (paired 7-work bootstrap 95% CI `+2.51 to +21.29 pp`; oracle strict-box ceiling `255/307 = 83.1%`). Root cause is primarily **downstream note-definition loss in the pinned `PrintedNoteLinks.swift` matcher**: **133 of 228 (58.3%) localized body markers did not become exact links** (`124` across the four books with severe matcher/definition losses — `fresh-sym-2`: `37/41` localized → `0/41` exact; `fresh-2up-1`: `52/54` → `5/54`; `fresh-bm-2`: `25/30` → `0/30`, `0` whole-book links; `fresh-sym-1`: `18/84` → `3/84` — plus `9` on `fresh-bm-1`: `41/43` → `32/43`). In a **post-hoc diagnostic subgroup** of the 3 fresh books where the matcher parsed note definitions (`fresh-bm-3`, `fresh-bm-1`, `fresh-sym-3`; 98 refs), V2 reached **87/98 (88.8%) exact** (`+27.6 pp` vs Vision `60/98`, `+23.5 pp` vs Vision-strips `64/98`, `0/87` wrong).
  2. **Automated host-wide swap gate failed (`1.324 GiB > 0.250 GiB`):** `sysctl vm.swapusage` recorded a `1.324 GiB` peak delta (already reached at the start of `fresh-bm-1`, with a `+1.211 GiB` within-book peak on `fresh-sym-2`, `+0.512 GiB` peak / `+0.426 GiB` net on `fresh-bm-3`, and `+0.890 GiB` peak on `fresh-ctrl-1`). The signed start-to-end host swap change was **−334,757,888 B (−0.312 GiB)** (`6.224 → 5.912 GiB`, clamped to `0 B` non-negative net growth by the aggregator), and worker lifetime physical footprint never exceeded `5.082 GB`, but host-wide swap cannot isolate worker-caused swap from concurrent host activity and sleep/wake cycles.
  3. **Whole-book replay latency & Stage-1 over-routing:** Stage-1 routed **2,153/3,361 pages (64.1%)** and **25,398 tiles** (**`8.40 h`** total replay wall time reusing captured OCR, `capture_s = 0`; **median 70.5 min**, **p90 113.8 min**, including **108.0 min** across `6,214` tiles on the 1,374-page no-notes control book `fresh-ctrl-1` to emit `0/20` control FPs). End-to-end runtime including initial Vision OCR and combined Processor-plus-worker RAM were not measured.
- **Vision-only strips did not win either:** Vision-only strips (which also had the advantage of receiving the `154` scored page indices, whereas V2 routed blindly over all `3,361` pages) gained only **+0.65 pp** single-pass (`65/307` vs `63/307`, `0` gain on symbol books, `2` baseline exact links lost on `fresh-2up-1`), losing to the local VLM by **−9.77 pp** (95% CI `−19.38 to −3.28 pp`).
- **Recommendation to `W52.proc-note-link-vlm-ship`:** Keep corrected Apple Vision in 1.1. Before revisiting optional/opt-in local VLM packaging (e.g., 2.0), (1) fix note-definition parsing in `PrintedNoteLinks.swift` (2-col backmatter sections, OCR-missed footnote prefixes, 2-up same-page footnotes), (2) gate Stage-1 VLM routing strictly on pages with parsed note targets (eliminating nearly all of the `6,214` control-book tiles), and (3) measure combined Processor+worker RAM, end-to-end OCR+VLM latency, and swap on an isolated 18 GB Mac.

---

## Step 4–5: Model selection, audited Colab training, and Mac MLX parity

Pre-training audit blockers `B1`–`B14` (and the `B15` single-pass primary gate and `≤ 18 × 14 pt` / `≤ 7 × 5 pt` strict box caps from [pre-training audit](note-link-vlm-train-audit.md)) were implemented and covered by `156/156` passing `test_note_link*.py` unit tests. Two `B15` scorecard refinements were not enforced as automated pass/fail code gates: no fixed whole-book latency threshold was hardcoded in `panel_summary.json` (measured latency is reported directly and drives the hold recommendation), and the panel bootstrap resamples paired works (`7` works with references) rather than a two-stage work/page hierarchy.

### Gate 1 & Gate 2: Screening-stage 3B → 4B base decision (within ≤ 10 GB)

Screening compared candidate bases on a bounded zero-shot probe (`30` val strips / `24` GT boxes / `8` hard negatives) and a 20-strip Gate-2 dry-run with bidirectional crop-shift equivariance (`±38..44 × ±28..32 px`, `12` strips / `13` markers, copy-parent baseline `0/13`). Because `Qwen2.5-VL-3B-Instruct` failed screening equivariance on the 20-strip dry-run, only `Qwen3-VL-4B-Instruct` was taken to full 2,415-strip training (screening therefore selected 4B within the `≤ 10 GB` budget rather than measuring a full-trained 3B ceiling):

| Model (pinned HF revision) | Coord convention | Gate-1 zero-shot (`24` GT / `8` HN) | Gate-2 bidirectional shift (`13` GT, 20-strip dry-run) | Gate-2 unseen val (`40` strips / `31` GT / `12` HN) | Gate verdict |
|---|---|---:|---:|---:|---|
| `Qwen/Qwen2.5-VL-3B-Instruct` (`66285546`) | Absolute processed `xyxy` | `0/24` lbl, `0/24` ctr | `2/13` (`15.4%`, med `9.73 × 7.10 pt`) | `0/24` ctr (val subset) | **FAIL** (non-equivariant) |
| `Qwen/Qwen3.5-4B` | `qwen3_norm1000` | `13/24` lbl, `1/24` ctr, `3/8` HN FP | — | — | Eliminated at Gate 1 |
| `Qwen/Qwen3-VL-4B-Instruct` (`ebb281ec`) | `qwen3_norm1000` (`patch=16`, `thinking=False`) | `17/24` lbl, `5/24` ctr, `0/8` HN FP | **`13/13` (`100.0%`, Torch med `1.077 × 0.585 pt`; shifted MLX `1.077 × 0.706 pt` failed strict parity; earlier adapter MLX check `1.34 × 0.93 pt`)** | **`27/31` ctr (`0.900` F1), `0/12` HN FP** | **PASS (22/22 Torch checks)** |

At Gate 2, `Qwen3-VL-4B-Instruct` passed B7 strict parity (`20/20` grids, `0` unmatched, `0.00 pt` med / `0.865 pt` max) and B13 **8-bit** MLX parity (`40/40` grids, `0` unmatched, `0.00 pt` med, `1.43 pt` p90, `0.000` F1 delta, `0/12` HN FPs, `6.34 GiB` lifetime max phys, `0 B` swap); its Gate-2 **4-bit** control failed parity (`1` schema error, `1.85 pt` median delta), whereas the full-trained 4-bit artifact subsequently passed B13 parity cleanly below.

### Full audited training (`w52-v2-train-full`) & Torch ↔ MLX parity

- **Audited strip corpus (`input_id: cc83b3fd...`):** **2,415 train strips** across **66 works** (`1,616` positive / `1,900` verified boxes — `387 *`, `12 †`, `4 ‡`, `0 §` [a scan of `360` of `1,074` pages across all 12 symbol train/val works recorded `0` printed `§` footnote markers], `874+` 2-up/2-col boxes — plus `799` hard negatives); **177 val strips** across **8 unseen works** (`105` positive / `116` boxes incl. `16 *`, `1 †`, plus `72` hard negatives). The **40-strip parity set** (`28` pos / `31` boxes, `12` hard negs) is a fixed 40-strip subset of the 177-strip unseen-book validation split (reused from Gate-2 parity; disjoint from all 66 training works). Verified `0` work-key, PNG SHA-256, or dHash near-duplicate overlaps between train and val.
- **Colab T4 training (`$0` paid API):** `llm_only` LoRA (`r=32, alpha=64, dropout=0.05`), `lr=1e-4`, cosine schedule (`warmup=0.08`, `min_lr=0.1`), `grad_accum=8`, `neg_weight=0.35`, `float16` + `GradScaler`, `min_pixels=3136`, `max_pixels=500192`, 3 epochs / 906 optimizer steps, **0 overflow skips**, `10,017.7 s` (`2.78 h`), peak CUDA `10.45 GB`.
- **Best checkpoint (Epoch 3, `adapter_model.safetensors sha256: 508460cd...`) on 177 unseen-book val strips:** **`center_f1 = 0.9464`**, **`center_recall = 106/116 (91.38%)`** (`* = 15/16`, `† = 1/1`, digits `90/99`), **`center_precision = 106/108 (98.15%)`**, **`0/72 (0.0%)` hard-neg FPs**, `valid_schema = 176/177 (99.44%)`, **`0.212 × 0.204 pt` median error (`0.328 pt` median / `1.238 pt` max Euclidean center error)**.

Streaming lazy LoRA merge + per-module quantization (`note_link_vlm_mlx_eval.py`) produced both 8-bit and 4-bit MLX artifacts; **both passed `b13_quant` parity on the 40-strip validation parity subset**:

| MLX artifact | Disk size | Grids | Unmatched boxes | Center TP / Prec / F1 | HN FPs | Box delta vs Torch (med / p90 / max) | Max center delta | Lifetime max phys / Peak MLX | Swap delta | Cold load / Med strip |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| MLX 8-bit | `4.77 GiB` | `40/40` | `0 / 0` | `29/31` / `100.0%` / `0.9667` (`Δ0.000`) | `0/12` | `0.000 / 0.278 / 0.494 pt` | `0.326 pt` | `6.204 GiB (6.662 GB)` / `5.643 GiB` | `0 B` | `6.58 s` / `1.96 s` |
| MLX 4-bit | **`2.895 GiB` (`3.108 GB`)** | `40/40` | `0 / 0` | `29/31` / `100.0%` / `0.9667` (`Δ0.000`) | `0/12` | `0.308 / 0.620 / 0.920 pt` | `0.578 pt` | **`4.518 GiB (4.851 GB)`** / `3.948 GiB` | `0 B` | `4.08 s` / `1.39 s` |

### 2-Book diagnostic whole-book verification & pre-inference freeze

Before final reference assembly and fresh-book inference, we ran a live whole-book A/B on the two W49/W52 diagnostic books (629 pages, 98 refs, 22 controls) using `note_link_strip_driver.swift` image-only mode (`ocr: false`):

- **`diagnostic-1` (221 pp, 10 refs, 13 controls):** `mlx-4bit` matched `mlx-8bit` on all `475/475` tile IDs and parse statuses (`459/475` identical parsed/accepted marker outputs) with identical exact-click and body-center scores (`4/10` exact = 100% of matcher ceiling, `10/10` body centers, `0` wrong, `0` dup, `0` lost, `0/13` control FPs). Adding **Tier B3** tiling (`--prune-tiles --tile-overlap-lines 0.75 --tile-min-height 384 --tile-h-thresh 1150`) kept strips inside the training aspect envelope and cut 4-bit tiles `475 → 362` (`8.33 m → 7.06 m`, vs `9.13 m` for 8-bit Tier A1; `4.354 GiB` / `4.675 GB` lifetime max phys).
- **`diagnostic-2` (408 pp, 88 refs, 9 controls):** `mlx-4bit` + Tier B3 achieved **`83/88 (94.3%)` exact** (**100% of oracle ceiling**, `88/88` body centers, `+27` exact over Vision `56/88`, `+14` over Vision-strips `69/88`, `0/83` wrong, `0` dup, `0` lost, `0/9` control FPs, whole-book links `544 → 845`), `3,050` tiles across `263/408` routed pp, `4.600 GiB (4.939 GB)` lifetime max phys, `-0.105 GiB` net swap, `61.18 min`.
- **Pooled 2-book diagnostic:** **`87/98 (88.8%)` exact** (`+30.6 pp` vs Vision `57/98`, `+16.3 pp` vs Vision-strips `71/98`, `98/98` body centers, `0/87` wrong).
- **Pre-inference freeze chronology:** Contact-sheet visual scouting and stratum classification of the 8 candidate fresh works took place earlier on `2026-12-07` (`04:48–04:56 UTC`, for panel stratum selection only — never used in training or tuning). Model weights (`mlx-4bit`, 13 file SHA-256s), adapter (`508460cd...`), and replay flags (`--prune-tiles --tile-overlap-lines 0.75 --tile-min-height 384 --tile-h-thresh 1150.0`) were then frozen in `frozen_eval_config.json` (`sha256: b0567d9c06f9...`) at `2026-12-07T22:30:49Z` — strictly **before** exact-click reference assembly (`23:25:07Z`), Vision-strip runs (`23:31:41Z`), and V2 inference (`23:34:21Z` through `2026-12-08T09:23:12Z`).

---

## Sealed 8-book fresh exact-click evaluation (2026-12-08)

### Pooled results & 11-gate acceptance scorecard

All arms ran in a single shot on the same 8 fresh works (`3,361` pages, `154` scored pages, `66` control pages, `307` references; `DISJOINT_OK` with `0` collisions across `66` train works, `8` val works, `5` W49 development keys, `18` reserved holdout works [which include the `2` diagnostic works], and `154` rendered fresh-page images checked against train/val strip hashes) under strict box caps (`≤ 18 × 14 pt` source, `≤ 20 × 16 pt` padded, `≤ 7 × 5 pt` center) and scratch-PDF readback. Primary comparison is single-pass (`preserved=()`). Note one arm asymmetry favoring Vision-only strips: the Vision-strip selector received the `154` scored page indices, whereas V2 routed blindly over all `3,361` pages without the scored-page list (both used whole-book matcher context).

| Arm | Pooled exact (`307` refs) | Body centers (`≤ 7 × 5 pt`, exact lbl) | Wrong / scored emitted | VLM-added wrong | Duplicates | Baseline lost | Control FPs (`66` pp) | Gain vs Vision (95% 7-work CI) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Oracle strict-box ceiling | `255/307 (83.1%)` | `307/307 (100.0%)` | `0/255 (0.00%)` | — | `0` | — | `0` | — |
| Corrected Vision (baseline) | `63/307 (20.52%)` | `134/307 (43.6%)` | `1/64 (1.56%)` | — | `0` | — | `0` | — |
| Vision-only strips (single-pass) | `65/307 (21.17%)` | `143/307 (46.6%)` | `1/66 (1.52%)` | — | `0` | `2` (`fresh-2up-1`) | `0` | `+0.65 pp` |
| Vision-only strips (two-pass diag) | `67/307 (21.82%)` | `143/307 (46.6%)` | `1/68 (1.47%)` | — | `0` | `0` | `0` | `+1.30 pp` |
| **Local 4-bit Qwen3-VL-4B V2 (single-pass primary)** | **`95/307 (30.94%)`** | **`228/307 (74.3%)`** | **`1/96 (1.04%)`** | **`0/32 (0.00%)`** | **`0`** | **`0 (63/63)`** | **`0`** | **`+10.42 pp (+2.51 to +21.29)`** |
| Local 4-bit Qwen3-VL-4B V2 (two-pass diag) | `95/307 (30.94%)` | `228/307 (74.3%)` | `1/96 (1.04%)` | `0/32 (0.00%)` | `0` | `0 (63/63)` | `0` | `+10.42 pp` |

- Gain over Vision-only strips (single-pass): **`+9.77 pp`** (`+30` exact, 7-work bootstrap 95% CI **`+3.28 to +19.38 pp`**).
- Primary exact-rate 95% 7-work bootstrap CI: **`3.6% to 68.4%`** (macro book mean **`41.0%`**).

| Acceptance gate | Threshold | Measured | Result |
|---|---|---:|---|
| 1. Pooled exact coverage | `≥ 75.0%` | `95/307 (30.94%)` | **FAIL** |
| 2. Gain vs corrected Vision | `≥ +15.0 pp` | `+10.42 pp` (`95` vs `63`) | **FAIL** |
| 3. Gain vs Vision-only strips | `≥ +5.0 pp` | `+9.77 pp` (`95` vs `65`) | **PASS** |
| 4. Zero duplicate annotations | `== 0` | `0` | **PASS** |
| 5. Overall wrong-link rate | `≤ 2.0%` | `1/96 (1.04%)` | **PASS** |
| 6. VLM-added wrong-link rate | `≤ 2.0%` | `0/32 (0.00%)` | **PASS** |
| 7. Baseline exact links preserved | `0 lost` | `63/63` preserved, `0` lost | **PASS** |
| 8. Symbol stratum gain vs Vision | `> 0` | `+4` (`4/126` vs `0/126`, `+3.17 pp`) | **PASS** |
| 9. Backmatter stratum gain vs Vision | `> 0` | `+26` (`86/127` vs `60/127`, `+20.47 pp`) | **PASS** |
| 10. Worker peak physical footprint (18 GB M3 Pro) | `≤ 10.0 GB` | `5.082 GB (4.733 GiB)` | **PASS** |
| 11. No sustained swap growth (host-wide) | `≤ 0.250 GiB` | `1.324 GiB` peak (`−0.312 GiB` signed start→end) | **FAIL** |

### Per-book & per-stratum breakdown (anonymous fresh book IDs)

| Fresh book | Stratum / layout (pages) | Refs (ctrl) | Oracle exact | Vision body ctr | V2 body ctr | Vision exact (wrong) | Vision-strips SP exact | V2 SP exact (wrong; VLM-add wrong) | Whole-book links (`Base → V2`) |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `fresh-sym-1` | Symbol / 2-col (`13 pp`) | `84 (1)` | `32` | `4/84` | **`18/84`** | `0/84 (1/1)` | `0/84` | **`3/84`** (`1/4`; `0/3`) | `1 → 4` |
| `fresh-sym-2` | Symbol-pool fn / 1-col (`127 pp`) | `41 (7)` | `41` | `15/41` | **`37/41 (90.2%)`** | `0/41 (0/0)` | `0/41` | `0/41` (`0/0`; `0/0`) | `0 → 2` |
| `fresh-sym-3` | Symbol / 1-col (`251 pp`) | `1 (19)` | `1` | `0/1` | **`1/1 (100%)`** | `0/1 (0/0)` | `0/1` | **`1/1 (100%)`** (`0/1`; `0/1`) | `1 → 3` |
| `fresh-bm-1` | Backmatter / 2-up (`250 pp`) | `43 (4)` | `43` | `22/43` | **`41/43 (95.3%)`** | `17/43 (0/17)` | `18/43` | **`32/43 (74.4%)`** (`0/32`; `0/15`) | `217 → 366` |
| `fresh-bm-2` | Backmatter / 2-col (`425 pp`) | `30 (10)` | `30` | `17/30` | **`25/30 (83.3%)`** | `0/30 (0/0)` | `0/30` | `0/30` (`0/0`; `0/0`) | `0 → 0` |
| `fresh-bm-3` | Backmatter / 1-col (`669 pp`) | `54 (4)` | `54` | `43/54` | **`54/54 (100%)`** | `43/54 (0/43)` | `46/54` | **`54/54 (100%)`** (`0/54`; `0/11`) | `1,327 → 1,670` |
| `fresh-2up-1` | Numeric fn / 2-up (`252 pp`) | `54 (1)` | `54` | `33/54` | **`52/54 (96.3%)`** | `3/54 (0/3)` | `1/54` | **`5/54`** (`0/5`; `0/2`) | `51 → 64` |
| `fresh-ctrl-1` | No-notes control / 1-col (`1,374 pp`) | `0 (20)` | `0` | — | — | `0/0 (0 FP)` | `0/0 (0 FP)` | **`0/0 (0 FP)`** | `2 → 7` |

**Stratum aggregates:**
- **Backmatter (`3` books, `127` refs):** Vision `60/127 (47.2%)` → Vision-strips `64/127 (50.4%)` → **V2 `86/127 (67.7%)`** (`+20.47 pp` vs Vision, `+17.32 pp` vs Vision-strips, `0/86` wrong, body centers `82/127 → 120/127 [94.5%]`).
- **Symbol (`3` books, `126` refs):** Vision `0/126` → Vision-strips `0/126` → **V2 `4/126 (3.2%)`** (`+3.17 pp`, `0/4` VLM-added wrong, body centers `19/126 → 56/126`).
- **2-up / 2-column (`4` books, `211` refs):** Vision `20/211 (9.5%)` → Vision-strips `19/211 (9.0%)` → **V2 `40/211 (19.0%)`** (`+9.48 pp` vs Vision, `+9.95 pp` vs Vision-strips, `0/20` VLM-added wrong, body centers `76/211 → 136/211`).
- **Numeric 2-up footnotes (`1` book, `54` refs):** Vision `3/54 (5.6%)` → Vision-strips `1/54 (1.9%)` → **V2 `5/54 (9.3%)`** (`+3.70 pp` vs Vision, `+7.41 pp` vs Vision-strips, `0/5` wrong, body centers `33/54 → 52/54 [96.3%]`).
- **Controls (`66` control pages across all 8 books, incl. `20` on `fresh-ctrl-1`):** **`0/66` false-positive links** across all arms.

### Root-cause diagnosis: why exact clicks trailed body localization (`95/307` vs `228/307`)

Across the 7 non-tabular books (`223` references), the 4-bit VLM raised strict body-marker localization from **130/223 (58.3%) to 210/223 (94.2%)**. Yet **133 of 228 (58.3%) localized body markers** across the full panel did not become exact links (`124` across the four books below plus `9` on `fresh-bm-1`):

1. **Downstream `PrintedNoteLinks.swift` note-definition misses (dominant bottleneck):**
   - `fresh-sym-2` (`37/41` body centers → `0/41` exact; `37` losses): Vision OCR overlapped all `41/41` footnote lines at the page bottom (`med_norm_y = 0.86`), but `0/41` lines started with the reference label (and `0/41` had a raised label at note start), leaving the matcher with zero footnote definitions on scored pages.
   - `fresh-bm-2` (`25/30` body centers → `0/30` exact; `25` losses; `0` whole-book links across `425 pp`): `PrintedNoteLinks.swift` never recognized the 2-column backmatter endnote section at all (`0` backmatter routing triggers fired; all `4` references on unrouted pages were already localized by Vision, while all `5` unlocalized references were on routed pages).
   - `fresh-2up-1` (`52/54` body centers → `5/54` exact; `47` losses): On 2-up spreads with same-page numeric footnotes, any overlapping Vision line began with the reference label on only `18/54` targets (`5/54` had no overlapping Vision line) and the matcher dropped `47` of `52` localized markers.
   - `fresh-bm-1` (`41/43` body centers → `32/43` exact; `9` losses): `9` of the `11` remaining misses had exact localized body markers dropped downstream.
2. **Dense tabular rare symbols (`fresh-sym-1`; `15` localized markers lacking an exact link):** `65/84` references are densely stacked `†` markers (`8.5 pt` vertical pitch inside 2-column tables). `train_full` had only `12` `†` boxes across 3 works (none in dense table stacks), giving `18/84` body localization. Of those `18` localized markers, `3` linked correctly, `1` linked to the wrong note (the lone baseline wrong link), and `14` had no link; separately, the writer's `10 × 10 pt` minimum clickbox overlap suppression caps even a **perfect oracle** at `32/84 (38.1%)`.
3. **Post-hoc diagnostic subgroup where note definitions parsed (`fresh-bm-3`, `fresh-bm-1`, `fresh-sym-3`; `98` refs, selected after seeing results):** V2 delivered **`87/98 (88.8%)` exact** vs Vision `60/98 (61.2%)` (`+27.6 pp`) and Vision-strips `64/98 (65.3%)` (`+23.5 pp`), with **`0/87` wrong** and **`+494` net whole-book links** (`1,545 → 2,039`).

### Mac footprint, swap, and whole-book replay latency (18 GB M3 Pro, internal SSD)

Model size on disk: **`2.895 GiB` (`3.108 GB`)**. Footprint metrics report the **VLM worker process** (`ri_lifetime_max_phys_footprint`, peak MLX allocator, and peak RSS — kept separate because RSS and MLX overlap); combined concurrent Archive Processor + worker RAM was not measured. All eight V2 replays reused pre-captured OCR evidence (`capture_s = 0`), so wall times exclude initial whole-book Vision OCR.

| Fresh book | Routed pages | Tiles | Cold load | Strip render | VLM infer | Replay wall (`capture_s=0`) | Med / p90 tile | Worker lifetime max phys | Peak MLX | Peak RSS | Host swap start → end (`within-book peak Δ`) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `fresh-sym-1` | `11/13 (84.6%)` | `131` | `4.0 s` | `4.8 s` | `145.8 s` | `2.7 m` (`159.7 s`) | `1.04 / 1.57 s` | `4.386 GiB (4.709 GB)` | `3.800 GiB` | `1.259 GiB` | `6.224 → 6.057 GiB` (`+0.000`) |
| `fresh-sym-2` | `83/127 (65.4%)` | `713` | `4.0 s` | `20.3 s` | `764.4 s` | `13.5 m` (`808.4 s`) | `0.86 / 1.48 s` | `4.608 GiB (4.948 GB)` | `3.961 GiB` | `1.281 GiB` | `6.026 → 6.252 GiB` (`+1.211`) |
| `fresh-bm-1` | `208/250 (83.2%)` | `4,900` | `2.7 s` | `733.2 s` | `5,734.2 s` | `110.0 m` (`6,602.1 s`) | `1.07 / 1.59 s` | `4.733 GiB (5.082 GB)` | `3.961 GiB` | `0.896 GiB` | `7.547 → 7.008 GiB` (`+0.000`) |
| `fresh-sym-3` | `49/251 (19.5%)` | `508` | `1.9 s` | `1.7 s` | `516.2 s` | `8.9 m` (`533.2 s`) | `0.99 / 1.11 s` | `4.530 GiB (4.864 GB)` | `3.908 GiB` | `1.400 GiB` | `6.883 → 6.936 GiB` (`+0.170`) |
| `fresh-2up-1` | `226/252 (89.7%)` | `5,676` | `1.8 s` | `575.3 s` | `6,179.7 s` | `114.8 m` (`6,888.4 s`) | `1.03 / 1.45 s` | `4.620 GiB (4.961 GB)` | `3.900 GiB` | `0.712 GiB` | `6.663 → 5.620 GiB` (`+0.000`) |
| `fresh-bm-2` | `256/425 (60.2%)` | `1,656` | `1.6 s` | `5.5 s` | `1,931.7 s` | `33.0 m` (`1,981.4 s`) | `1.06 / 1.64 s` | `4.477 GiB (4.807 GB)` | `3.800 GiB` | `1.649 GiB` | `5.612 → 5.606 GiB` (`+0.070`) |
| `fresh-bm-3` | `487/669 (72.8%)` | `5,600` | `1.3 s` | `15.9 s` | `6,661.1 s` | `113.4 m` (`6,805.7 s`) | `1.01 / 1.61 s` | `4.602 GiB (4.941 GB)` | `3.898 GiB` | `2.103 GiB` | `5.512 → 5.938 GiB` (`+0.512`) |
| `fresh-ctrl-1` | `833/1,374 (60.6%)` | `6,214` | `2.0 s` | `278.3 s` | `6,045.8 s` | `108.0 m` (`6,478.7 s`) | `0.95 / 1.01 s` | `4.618 GiB (4.958 GB)` | `3.930 GiB` | `0.822 GiB` | `5.875 → 5.912 GiB` (`+0.890`) |
| **Panel total / peak** | **`2,153/3,361 (64.1%)`** | **`25,398`** | **`1.3–4.0 s`** | **`1,634.9 s`** | **`27,978.9 s`** | **`8.40 h` (med `70.5 m`, p90 `113.8 m`)** | **`0.86–1.07 s`** | **`4.733 GiB (5.082 GB)`** | **`3.961 GiB`** | **`2.103 GiB`** | **`6.224 → 5.912 GiB` (`−0.312` signed; gate peak `1.324 GiB`)** |

- **Parse/ink reliability across 25,398 tiles:** Only `19` schema errors (`0.075%`) and `5` out-of-range parses (`0.020%`); `99.91%` valid structured output across the entire 8-book run.
- **Stage-1 over-routing cost:** On `fresh-ctrl-1` (a 1,374-page no-notes control), heuristic triggers (`unlinked_body_label: 638`, `footnote_small_bottom_block: 180`, `footnote_lower_anchor: 101`, `footnote_rule: 98`) routed `833` pages (`6,214` tiles, `108.0 min`), producing `0/20` control FPs and only `5` additional whole-book links (`2 → 7`). Requiring verified note targets before routing would eliminate nearly all of those tiles.
- **Swap note:** `sysctl vm.swapusage` is host-wide across macOS. The `1.324 GiB` (`1,421,156,024 B`) gate peak was already reached at the start of `fresh-bm-1` (`7.547 GiB`), and the largest within-book peak increase was `+1.211 GiB` on `fresh-sym-2`; during `fresh-bm-1`, macOS power logs recorded multiple clamshell and maintenance sleeps (`151.5 min` scratch span vs `110.0 min` replay timer). Although signed start-to-end host swap decreased by `−334,757,888 B (−0.312 GiB)` (clamped to `0 B` non-negative net growth in the aggregator) and worker lifetime physical footprint stayed flat (`4.386–4.733 GiB`), host-wide swap cannot isolate worker-caused swap from concurrent host activity, so Gate #11 remains **FAIL** until verified on an isolated host.

---

## Step 1–3 diagnostic checkpoint (2026-12-06, historical baseline)

The promoted replay reproduced **57/98 exact Vision links with 0/57 wrong** after matcher fix
`55edf6f25`. The saved whole-page LoRA-400 boxes put **98/98 labels** on the right page and **0/98**
centers within 7 horizontal and 5 vertical PDF points. All **86/86 emitted LoRA links** on the scored
pages missed the printed glyph. [Prior diagnostic](note-link-vlm-x-diag.md)

Vision alone on 300 DPI strips recovered **14 exact links**, bringing the total to **71/98** with zero
wrong links. LoRA row hints narrowed the crop search to **60 strips** versus **196** for Vision alone.
On those same 60 strips, requiring the LoRA label kept **73/98 exact links** and removed the one
wrong-scan link. Both crop selections preserved all 57 baseline exact links. The label-filtered arm's
two-link lead over Vision-only strips was **+2.0 percentage points** (95% paired interval **−3.1 to +6.5**).

### Step 2–3 results

The two diagnostic books supply exact-click scores. Each cell gives exact links over references,
followed by wrong links over emitted links on scored pages.

| Arm | Symbol footnotes | Backmatter endnotes | Combined | Gain over corrected Vision (95% interval) |
|---|---:|---:|---:|---:|
| Corrected Vision | 1/10 exact, 0/1 wrong | 56/88 exact, 0/56 wrong | 57/98 exact, 0/57 wrong | — |
| Raw LoRA-400 | 0/10 exact, 3/3 wrong | 0/88 exact, 83/83 wrong | 0/98 exact, 86/86 wrong | -58.2 pp (-66.7 to -48.2) |
| Vision-only strip selection | 2/10 exact, 0/2 wrong | 69/88 exact, 0/69 wrong | 71/98 exact, 0/71 wrong | +14.3 pp (+7.7 to +21.4) |
| Vision on LoRA-selected strips | 2/10 exact, 0/2 wrong | 71/88 exact, 1/72 wrong | 73/98 exact, 1/74 wrong | +16.3 pp (+8.4 to +24.8) |
| Vision on the same strips with label filtering | 2/10 exact, 0/2 wrong | 71/88 exact, 0/71 wrong | 73/98 exact, 0/73 wrong | +16.3 pp (+8.4 to +24.8) |
| Vision strips plus the 3B candidate-choice probe | 2/10 exact, 0/2 wrong | 69/88 exact, 0/69 wrong | 71/98 exact, 0/71 wrong | +14.3 pp (+7.7 to +21.4) |
| Vision strips plus the 3B direct pixel-box probe | 2/10 exact, 0/2 wrong | 69/88 exact, 0/69 wrong | 71/98 exact, 0/71 wrong | +14.3 pp (+7.7 to +21.4) |
| **Trained 4-bit Qwen3-VL-4B V2 (Tier B3, 2026-12-07)** | **4/10 exact, 0/4 wrong** | **83/88 exact, 0/83 wrong** | **87/98 exact, 0/87 wrong** | **+30.6 pp (100% oracle)** |

The development screen used 81 preselected pages across five works. Its link counts check
same-scan or off-scan destination type. The marker counts use the approximate development boxes.

| Arm | Matched destination type | Type mismatches | Approximate marker centers |
|---|---:|---:|---:|
| Corrected Vision | 53/144 | 0 | 40/144 |
| Vision-only strip selection | 56/144 | 0 | 40/144 |
| Vision on LoRA-selected strips | 57/144 | 0 | 42/144 |
| Vision on the same strips with label filtering | 57/144 | 0 | 42/144 |
| Vision strips plus the 3B candidate-choice probe | 56/144 | 0 | 40/144 |

The crop timer covers strip rendering and Vision OCR, including image output where needed for the model arm.

| Set | Strip selection | Strips | Pages with strips | Summed crop time |
|---|---|---:|---:|---:|
| Development | Vision only | 390 | 69 | 143.09 s |
| Development | LoRA row hints | 149 | 50 | 18.55 s |
| Diagnostic | Vision only | 196 | 37 | 27.71 s |
| Diagnostic | LoRA row hints | 60 | 29 | 7.61 s |

The hybrid paired Vision-only crops with a bounded local 4-bit 3B pass. The route supported numbered
glyph choices and a native-pixel box fallback for sparse choices with exactly
one unresolved label. The run chose up to three development pages per work and six diagnostic
pages per work using a frozen hash order, with one call at most per selected page. Each call
had budgets of 420,000 image pixels, 1,024 input tokens and 96 generated tokens. All 25 calls
used numbered choices. The model returned 23 JSON responses that failed the required schema
(21 arrays and two objects) and two malformed responses.

| Set | Pages eligible for a call | Pages selected | Calls run | Accepted glyph sites | Median / p90 per call | Total call time |
|---|---:|---:|---:|---:|---:|---:|
| Development | 29 | 14 | 14 | 0 | 0.68 / 1.42 s | 11.39 s |
| Diagnostic | 18 | 11 | 11 | 0 | 0.57 / 0.65 s | 6.74 s |

The hybrid started from Vision-only strips with **27 missing exact references**. A remaining LoRA hint was available on the pages for 27 of them, and the numbered inventory contained a candidate inside the 7 × 5 pt center tolerance for **5/27**. Selected pages contained 12 missing references, including 2 with a candidate in tolerance. The hybrid added **0 exact links**, lost **0**, and added **0 wrong links** among **0 additional scored links**.

Cold model load was 2.02 s. The highest per-call MLX allocation was 3.90 GB, and peak model-worker RSS was 2.53 GB. These counters overlap. The timing covers the bounded probe and leaves whole-book performance open.

### Direct pixel-box follow-up

The candidate shortlist missed most remaining glyphs, so the follow-up requested an absolute
pixel box directly on the same 300 DPI LoRA-selected strips. It used the strip nearest an unresolved
label's row hint and a separate frozen hash order, with at most six pages per diagnostic book.
Selection used scan evidence and the existing hints. The reference was used only for scoring.

The probe ran on **7 of 12 eligible pages**. Six replies failed the required schema and one box
failed the ink check. The probe accepted zero sites and preserved all **71/98 exact links** with
**0/71 wrong**. The median call took **0.86 s**, with **7.11 s** across all calls.

## Measurement card

**Truth.** The sealed 8-book fresh reference (`307` references across `154` scored pages and `66` controls) was built solely from 300-DPI Poppler (`pdftoppm -r 300 -cropbox`) renders and `qpdf --json=2` geometry (`note_link_fresh_ref_builder.py`, AST-verified zero Vision/ABBYY/Qwen imports), using dual-model pixel consensus (`153/154 = 99.4%` exact page-level label agreement at `$0` paid API spend), Otsu ink tightening, full audit-sheet visual verification, and strict-box `note_link_exact_replay.py` oracle self-check (`255/307` exact, `0` wrong; `223/223` across 7 works, `32/84` on dense tabular `fresh-sym-1`). Checksums were frozen before inference and checked on every replay. The owner has yet to adjudicate individual rows. The two earlier diagnostic references (98 refs, 22 controls) and W49 development inventory (81 pages, 5 works) were kept strictly disjoint from the sealed panel. [Prior two-book reference provenance](note-link-vlm-holdout-eval.md#measurement-card)

**Selection.** Fresh-panel works were visually scouted for stratum classification (`2026-12-07 04:48–04:56 UTC`, never used in training or tuning) and verified `DISJOINT_OK` (`disjoint_report.json`, `0` collisions across `66` train works, `8` validation works, `5` W49 development keys, `18` reserved holdout works [which include the `2` diagnostic works], and `154` rendered fresh-page images checked against train/val strip hashes). The 8 fresh works (`3,361` total pages) cover symbol footnotes (`3` works, `126` refs incl. `9 *`, `65 †`, `2 ‡`), backmatter endnotes (`3` works, `127` refs), 2-up/2-column layouts (`4` works, `211` refs), 2-up numeric footnotes (`1` work, `54` refs), and a dedicated 1,374-page no-notes control (`20` control pages; `66` controls total). All model weights, quantization (`mlx-4bit`), and tiling parameters were frozen in `frozen_eval_config.json` (`2026-12-07T22:30:49Z`) prior to exact-click reference assembly (`23:25:07Z`) and all fresh-book evaluation runs.

**Comparison.** Every arm runs whole-book context through the pinned `W52.proc-note-link-matcher-fix` (`PrintedNoteLinks.swift`) matcher, identical pre-captured Vision OCR lines/note-starts (`capture_s = 0`), unread-page state, and PDF writer click padding and overlap gates, followed by scratch PDF readback. Note one crop-selector asymmetry favoring Vision-only strips: its selector received the `154` scored page indices, whereas V2 routed blindly over all `3,361` pages without the scored-page list. Primary scoring uses single-pass `preserved=()` (two-pass `preserved=baseline` reported as a secondary diagnostic; both gave identical `95/307` counts on V2). Strict exact-click rules require source boxes `≤ 18 × 14 pt` (`≤ 20 × 16 pt` padded), center within `7 × 5 pt` of exactly one reference glyph, exact destination page and note-start line (`≤ 13 pt` along-line / `≤ 5 pt` perpendicular), and `duplicates == 0`. Wrong-link denominators include any link emitted on control pages.

**Noise.** Fresh-panel 95% confidence intervals use 1,000 paired work-level bootstrap resamples (`seed=20261206`) across the **7 fresh works that contain references** (`fresh-ctrl-1` has 0 refs), capturing between-book heterogeneity (`3.6%–68.4%` exact rate, `+2.51 to +21.29 pp` vs Vision, `+3.28 to +19.38 pp` vs Vision-strips) rather than a two-stage work/page hierarchical bootstrap. Diagnostic Step 2–3 intervals use 10,000 paired page resamples within the two diagnostic works. Single inference run per arm leaves rerun variance unmeasured; greedy decoding (`temp=0`) makes MLX tile outputs deterministic on identical hardware.

**Scope.** These results close `W52.proc-note-link-vlm-localize` and feed the `W52.proc-note-link-vlm-ship` packaging decision (its owner gate `W52.proc-note-link-vlm-ship-owner-ok` was answered on 2026-12-09: ship as an optional download if `W52.proc-note-link-def-and-router` and `W52.proc-note-link-vlm-mac-verify` clear their bars). They measure printed-note body localization under the current `PrintedNoteLinks.swift` matcher on archival book scans on an 18 GB Apple M3 Pro (worker process footprint and replay wall time excluding initial OCR; combined Processor+worker RAM and end-to-end OCR+VLM time remain unmeasured). They do not cover handwritten/OCR transcription panels or future matcher versions that parse multi-column backmatter or OCR-missed footnote prefixes. Only aggregate counts, anonymized strata, method, and code belong in Git; manifests, PDFs, rendered strips, model weights, and raw model replies remain in private local cache.
