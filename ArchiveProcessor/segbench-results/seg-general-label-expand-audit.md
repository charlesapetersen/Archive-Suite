# W46.seg-general-label-expand — Verified Eligible-Window Audit

**Date:** 2026-12-13 · **Cost:** `0 CU` (Mac-local audit of frozen W46/W47 private manifests)  
**Scope:** Resolves the discrepancy between W46's `strict-old` / `strict-all` recipes (`seg-general-data.md`) and W47's cached 6,000-window selection (`W47.wh-seg-kit-c3/selection/selected.jsonl`), strips all evaluation and holdout overlap, and establishes the verified dataset size and go/no-go for Colab Priority `1C-1` (`<= 64.0 CU`).

## 1. Root Cause of the 2,249 `strict-old` Intersection

Cross-joining `W46.seg-general-data/recipes.jsonl` (`16,130` post-leakage-screen windows across `13,694` `prior_split=train` + `2,436` `prior_split=holdout`) against `W47.wh-seg-kit-c3/selection/selected.jsonl` (`6,000` windows drawn from `13,669` deduplicated non-holdout windows) reproduces the exact historical intersection:

- **`W46 strict-old ∩ W47 selected (6,000)` = `2,249` windows** across `75` collections (`1,675` Vision-bearing + `574` image-only).
- **Why it was only `2,249`:** W47 sampled `6,000` windows uniformly/rebalanced across **all `13,669` non-holdout windows** *before* filtering for whole-window agreement. Because `strict-old` (`5,851` windows) represents `42.7%` of the `13,694` non-holdout pool, a `6,000`-window agreement-blind draw only captured `~2,249` strict-agreement windows (`~38.4%`).

## 2. Agreement-First Verified Eligible Window Counts (Overlap-Free)

Applying the agreement rule **first** and stripping every window matching:
1. Any of the **21 permanent kit holdout collections** (`prior_split != "train"`, `W47/selection/holdout.jsonl` key, OR any single page SHA-256 shared with a holdout page — which removes `1` additional cross-copy window from `strict-old`, `5,851 → 5,850`),
2. Any of the **6-box Mac screen** (`Stanton`, `RG 165`, `Sasha`, `CREST`, `Lincoln`, `Lincoln II`) or **dev boxes** (`Dean`, `Deaver`, `Herrnstein`) — **`0` hits**,
3. Any of the **sealed/dev `box-01..05` eval-ship shelf** (`W46.seg-general-eval-ship/`) — **`0` hits**,
4. `Stanford Illustrated Review` and `SC0122` (already stripped in `recipes.jsonl`, `118` windows) — **`0` hits**:

| Agreement-first eligible pool (excl. all 21 holdouts + all eval/dev boxes) | Eligible windows | Collections | Distinct agreed gaps | Periodical / Non-periodical | Unique pages | Already in W47 Vision cache | Missing Vision OCR (Mac-local, `0 CU`) | Top-3 collection share |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| **`strict-old-clean`** (`0` masked gaps — Arm A base) | **5,850** | 75 | 21,353 | 78 (1.3%) / 5,772 (98.7%) | 22,738 | 12,729 (56.0%) | 10,009 | 59.9% |
| **`masked-le1-clean`** (`<= 1` masked gap) | **9,090** | 77 | 28,343 | 112 (1.2%) / 8,978 (98.8%) | 31,679 | 18,348 (57.9%) | 13,331 | 53.5% |
| **`masked-le2-clean`** (`<= 2` masked gaps, matching W47 `max_masked=2`) | **11,100** | 78 | 30,870 | 131 (1.2%) / 10,969 (98.8%) | 36,018 | 21,312 (59.2%) | 14,706 | 49.5% |
| **`masked-all-clean`** (any agreed gap) | **13,352** | 78 | 31,940 | 143 (1.1%) / 13,209 (98.9%) | 40,087 | 24,050 (60.0%) | 16,037 | 44.5% |
| **`permissive-all-clean`** (whole start-trust) | **10,999** | 79 | 29,430 | 113 (1.0%) / 10,886 (99.0%) | 36,704 | 21,861 (59.6%) | 14,843 | 45.9% |

*(Note: `strict-all` had `6,785` windows = `5,850` clean non-holdout + `935` former-holdout windows across the `21` permanent holdout collections. Under the Dec 13 holdout firewall, those `935` former-holdout windows remain strictly excluded.)*

- **All-7-pages Vision-ready subset (zero new Mac OCR needed):** `2,095` of `5,850` `strict-old-clean` windows already have all 7 pages cached in `W47.wh-seg-kit-c3/vision/`. Running Apple Vision locally (`0 CU`) on the remaining `10,009` unique pages unlocks the full `5,850`-window `strict-old-clean` pool (or `~4,500–5,000` windows after collection-cap rebalancing to pull top-3 share from `59.9%` down to `~25%`, since `Riesman papers` [1,468], `Brown` [1,156], and `Noyce 1491` [883] dominate the uncapped pool).
- **Upgrade-pool (`hybrid-c3-guarded`, Arm B) finding:** Only **`78` (`1.3%`)** of `strict-old-clean` windows (and **`131` [`1.2%`]** of `masked-le2-clean`) come from periodical/magazine/newspaper/clipping collections — **`98.7%`** are non-periodical archival papers! That directly explains why W47's unguarded `c3` article-within-issue rule hurt non-periodical raw exactness on `box-02` (`100.0% → 84.6%`) and `box-04` (`58.2% → 35.8%`).

## 3. Go / No-Go Verdict for Priority `1C-1`

- **Verdict: CONDITIONAL GO (Pilot-Sized, Arm A First).**
- The agreement-first clean pool (`5,850` `strict-old-clean` windows across `75` collections; `11,100` under `masked-le2-clean`) is **more than large enough** for Priority `1C-1` without touching any of the 21 permanent holdouts or any eval/dev box.
- **Concrete sizing recommendation before `1C-1` Colab dispatch:**
  1. Rebalance `strict-old-clean` (cap largest collections to `<= 300–400` windows so top-3 share drops from `59.9%` to `<= 30%`, yielding `~3,600–4,200` high-diversity windows) and run Mac-local Apple Vision OCR (`0 CU`) on missing pages (or train immediately on the `2,095` Vision-cached + `~700` image-only = `~2,800` balanced subset if time-constrained before `P0-2`).
  2. Prioritize **Arm A (`strict-all-v2-c1`)** first (`c1` whole-window agreement with 75% Apple Vision + 25% image-only, `2` seeds), gated by `P0-2`'s measured L4 `train_seg.py` throughput against the `64.0 CU` cap.
  3. Because periodicals are only `1.2–1.3%` of the clean pool, dispatch **Arm B (`hybrid-c3-guarded`)** ONLY if `P0-2` confirms a 2-seed forecast `<= 28 CU` (leaving room for both arms inside `64.0 CU`).
