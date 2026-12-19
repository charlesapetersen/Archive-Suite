# Second-material segmenter continuation on Colab

**`W46.seg-adapt-second-material-colab-pilot` · 2026-12-17 PT · Priority 1C-2**

**Verdict: NO-GO on Seed 41 (`train_seg.py check` failed, `gate.passed = false`).** Continuation fine-tuning (`k=200` corrections-only rows from Eisenhower Library Box A on exact full-precision merged shipped-c1) produced a moderate same-box gain on Box A's untrained tail (`+2.62 pp`, 95% CI `[+0.37, +5.00]`), but **failed to transfer to the disjoint next sitting (Box B)**: `+0.26 pp` (`[-3.60, +3.17]`, reducing errors by `0.26/100` vs the `≥ 5.0/100` go/no-go bar), still lost `10` internal starts after `[0.10, 0.90]` flagged review (`8` even at `[0.05, 0.95]`, vs the `≤ 1` internal bar), failed `train_seg.py check` (`RUNS_NEEDED=2`, both runs below the `-3.0 pp` paired lower bound), and dropped `-3.19 pp` on the Lincoln anchor (`32.67% → 29.48%` pages exact, right on the `-3.20 pp` cliff — note that Seed 41 was trained `--text none` while the Lincoln anchor carries Vision text, see Measurement Card below, so the NO-GO verdict rests on Box B alone). Because the go/no-go bar requires **both** seeds to pass and Tier 1C-2 spent `10.62 / 12.00 CU` after Seed 47's completed adapter was lost to a post-disconnect polling bug (now fixed in `colab_cli_run.py`), Seed 47 was not rerun. No model is promoted; the separate 2.0 human-reviewed `W46.seg-adapt-second-material` remains open.

## Evaluation results (8-bit MLX on 18 GB M3 Pro)

| Split | Model | Windows ok (failed) | Known gaps (docs) | Gap accuracy [95% CI] | Errors / 100 | Delta vs shipped [95% CI] | Missed starts (internal / cat) | False starts |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| **Box B** (disjoint sitting 3, `RUNS_NEEDED=2`) | Shipped c1 (`e4e00067`) | 158/158 (0) | 383 (126) | `91.12%` `[87.86, 94.05]` | `8.88` (34) | — | `20` / `3` | `11` |
| **Box B** (disjoint sitting 3, `RUNS_NEEDED=2`) | **Seed 41** (`099008ec`) | 158/158 (0) | 383 (126) | `91.38%` `[86.12, 95.54]` | `8.62` (33) | **`+0.26 pp`** `[-3.60, +3.17]` (run 2: `[-3.31, +3.13]`) | `14` / `1` | `18` |
| **Box A tail** (same sitting, run 1) | Shipped c1 (`e4e00067`) | 129/130 (1) | 305 (118) | `91.48%` | `8.52` (26) | — | `18` total | `8` |
| **Box A tail** (same sitting, run 1) | **Seed 41** (`099008ec`) | 129/130 (1) | 305 (118) | `94.10%` `[91.00, 96.59]` | `5.90` (18) | **`+2.62 pp`** `[+0.37, +5.00]` | `9` total | `9` |

| Anchor | Model | Windows ok (failed) | Pages (docs) | Pages exact [95% CI] | Delta vs shipped [95% CI] | Gap accuracy | Review load / 100p | Unscored gaps / unresolved pages |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| **Lincoln** (`gate-anchor`, `RUNS_NEEDED=2`) | Shipped c1 (`e4e00067`) | 88/88 (0) | 251 (75) | `32.67%` `[21.09, 47.41]` | — | `82.10%` | `95.4` | `3` / `10` |
| **Lincoln** (`gate-anchor`, `RUNS_NEEDED=2`) | **Seed 41** (`099008ec`) | 88/88 (0) | 251 (75) | `29.48%` `[18.37, 43.07]` | **`-3.19 pp`** `[-9.23, +1.05]` | `81.71%` | `82.0` | `3` / `10` |

- **Determinism (MLX temp 0):** `158/158` replies byte-identical between Box B runs 1 and 2 (`s41-heldoutB-{1,2}`), and `88/88` byte-identical between Lincoln anchor runs 1 and 2 (`s41-anchor-{1,2}`). Shipped baselines were likewise `158/158`, `130/130`, and `88/88` byte-identical across runs 1 and 2.
- **Starts lost after flagged review on Box B:** At `[0.10, 0.90]` / `[0.20, 0.80]` (`29/383 = 7.6%` flagged), Seed 41 still loses **`10` internal starts** and **`1` catalogue start** (shipped: `17` internal, `3` catalogue at `6.0%` flagged). Even widening the review band to `[0.05, 0.95]` (`74/383 = 19.3%` flagged) leaves **`8` internal starts** lost (`0` catalogue), far above the `≤ 1` internal go/no-go bar.
- **Official gate (`train_seg.py check`, `RUNS_NEEDED=2`):** exited `1`, `gate.passed = false`. Both runs failed the `-3.0 pp` paired held-out lower bound (`run 1: [-3.60, +3.17]`, `run 2: [-3.31, +3.13]`, `0` unanswered gaps).
- **Mac 8-bit MLX runtime (`archive-seg-mac.json`):** `9.625 bits/weight`, `2.5 GB` download, `4.2 GB` peak RAM, `5.8 s/page` (`17.3 s/window`, `1.2 s` load, `0` unparsed on 9 anchor warm-up windows).

## Compute units and Colab execution log

- **Tier 1C-2 hard cap:** `12.00 CU` (L4). **Total spent:** `10.62 CU` (`0.00 CU` reserved; `colab sessions` verified `0` idle 1C-2 sessions).
- **Attempts:**
  1. `1c2-s41-lane1-20261217` (`FAILED`, `~0.10 CU`, `0.338 h`): Colab's preinstalled `torchao 0.10.0` was refused by `peft 0.21.2` during merge; fixed via `drop_torchao` in `seg_1c2_remote.py` (checkpoint 9).
  2. `1c2-s41-lane2-20261217` (`LOST`, `~3.60 CU`, `1.394 h`): merge matched receipt (`56c8c2b2`), reached step 10/20 (loss `0.0642`), lost to host Mac reboot at 08:22 PT.
  3. `1c2-s47-lane-20261217` (`LOST`, `~2.40 CU`, `0.791 h`): merge matched receipt (`56c8c2b2`), reached step 10/20 (loss `0.0638`), cancelled by owner travel-mode drain (`rc=-15`) before the Archive Test drive disconnected.
  4. `1c2-s41-retry-20261217` (`COMPLETED`, `2.36 CU`, `0.785 h` wall, account delta `2.43 CU` across 3 concurrent jobs): merge `54.1 s` matched receipt (`56c8c2b2`), 19 steps in `2,494.2 s` on NVIDIA L4 (`8.66 GB` peak VRAM), `adapter_model.safetensors` (`26dcd1f2…`) downloaded and archived.
  5. `1c2-s47-retry-20261217` (`LOST` after training, `2.26 CU`, `1.017 h` wall, account delta `2.26 CU` across 5 concurrent jobs): merge `58.9 s` matched receipt (`56c8c2b2`), 19 steps in `2,494.4 s` on NVIDIA L4, `seed-47/run_status.json = COMPLETED` (`adapter_sha256: 2ad1ee34…`), but exec disconnected mid-run and `colab_cli_run.py` only checked pack-root `run_status.json`, waiting until the wall limit while the idle runtime expired before download. Fixed in `colab_cli_run.py` (`_find_remote_status_path` + unit test, checkpoint 13).

## Checkpoint provenance and SHA-256 inventory

| Artifact | SHA-256 and archive location |
|---|---|
| Recovered original `seg-2b` adapter | 7/7 files verified against `merge-2b-51209102.json`; archived at `~/Models/archive-suite/seg-2b-shipped-c1-adapter/` and `/Volumes/Archive Test/ArchiveSuite-W52-mlx/ModelArchive-202612/1C-2/adapter/`. |
| Full-precision merged shipped parent (`seg-2b-merged`) | `model.safetensors`: `56c8c2b2553859280707f42fc8605a8413e095a00a2efbad34330069c3e3a570` (exact match to Nov 5 receipt `merge-2b-51209102.json` on both Mac and Colab). Archived with `SHA256SUMS.txt` at `/Volumes/Archive Test/ArchiveSuite-W52-mlx/ModelArchive-202612/1C-2/seg-2b-merged/`. |
| Shipped 8-bit Mac inference build | `e4e00067fe029b179a7d184695b5871a2abbd26e3e879493fc2061b3682b4463` ([shipped manifest](seg-kit-manifest-shipped.json)). |
| Training rows (`rowsA/train.jsonl`) | `dfbddbf3031b5a298a89829a21295e5ad471b39c2fd1eb31b55692719c5e60a2` (78 correction windows, 22 flipped decisions from first 200 known Box A gaps; `input_id: 3384817ff7…`). Archived in `~/Models/archive-suite/seg-1c2-continuation/pack/` and Archive Test `…/1C-2/pack/`. |
| Seed 41 continuation adapter | `adapter_model.safetensors`: `26dcd1f29e26111747f02fd428e8bc02611e2640400940d261fb7dccb04b564c` (`train_seg.py` folder digest `f776903b06…`). Archived with `SHA256SUMS.txt` (13/13 OK) at `~/Models/archive-suite/seg-1c2-continuation/seed-41/` and Archive Test `…/1C-2/seed-41/`. |
| Seed 41 8-bit MLX build & eval receipts | `weights_sha256`: `099008ecfb756f9de627f27f0327f1910d854e0324a1ac16bfb71be790a78c7b`. Eval runs, `s41-check-boxB.json`, `s41-check-Atail.json`, and `archive-seg-mac.json` archived with `SHA256SUMS.txt` (13/13 OK) at `~/Models/archive-suite/seg-1c2-continuation/seed-41-eval/` and Archive Test `…/1C-2/seed-41-eval/`. |

## Measurement card

- **Truth & Pass 24 disclosures.** Provisional model-consensus truth (`seg_second_material_label.py`, `c3` prompt, 1,600 px, no text). Box A training rows (`truth-A-train-frozen.json`, photos 1–228) used **Codex (`gpt-6.1-sol low`) + Gemini 4 Hydrogen low** (`211/215` agreed on the first 240 photos). Because Codex's weekly quota ran out after 82 Box A windows, **Box B (`truth.json`, 383 known gaps: 118 internal starts, 7 catalogue starts, 258 continuations; 30 unsure, 25 split) and Box A tail (`truth-Atail-claude.json`, 305 known gaps) used Gemini 4 Hydrogen low + Claude Sonnet 5.5** (note: the frozen `recordsB` provenance string erroneously says `codex+gemini`; fixed in the labeling script for new records). **Reference error rate (Pass 24, finding 14):** the same cloud consensus recipe was wrong at **2 of 3 ruled disputes on the sealed shelf**; provisional consensus therefore carries non-trivial label noise and measures a distinct intervention from owner-reviewed corrections.
- **Text-regime mismatch (Pass 24, finding 14).** `packA`, `heldoutB`, and `heldoutAtail` were built `--text none`, whereas Archive Processor sends up to 2,500 characters of OCR text per page (`WindowSegmenter.swift:482`) and the Lincoln anchor pack (`gate-anchor`) carries Vision text. Because this pilot concluded **NO-GO** (no promotion), no text-regime rescore or pre-registered owner blind check of disputed Box B gaps was triggered; any future promotion candidate must be trained and scored in the app's text regime.
- **Selection & exclusion.** Eisenhower Library White House Central Files (`/Volumes/Archive Test/CP /To Process : Cold Storage Backup/01 Unprocessed (rename)/20 Eisenhower Library/To Process`, 3,059 Pixel photos, 13–15 Jul 2026), split into 11 sittings at `>600 s` gaps. Box A = sittings 1–2 (598 photos), Box B = sitting 3 (439 photos). `0` hash hits against `50,156` fingerprints (11 eval boxes incl. Lincoln, Lincoln 2, CREST + `111,783` general-data recipe pages), `0` alias hits, `0` A/B overlap (`freeze.json` SHA-256 `0f0cdd5a…`).
- **Comparison.** Seed 41 (`r=16`, `lr=1e-4`, `accum=8`, `epochs=2.0`, 19 steps on 78 correction windows, `max_len=20,480`, `prompt_id=c1`, `quantization_bits=8`) paired against shipped c1 (`e4e00067`) on identical Box B, Box A tail, and Lincoln anchor packs (`gate-anchor`, `lincoln.json` SHA-256 `5ba5a0e6…`).
- **Noise & early stop.** Two scored MLX runs (`RUNS_NEEDED=2`) confirmed zero rerun wobble (`158/158` Box B, `88/88` Lincoln identical). Paired two-level bootstrap intervals (126 Box B documents, 75 Lincoln documents) are reported above. Seed 47's adapter was lost post-disconnect; because the go/no-go required **both** seeds to pass and Seed 41 failed by `>4.7 pp` on Box B and failed `train_seg.py check`, the pilot stopped as **NO-GO** without exceeding the `12.00 CU` cap.
- **Scope.** This closes the GPU pre-study (`W46.seg-adapt-second-material-colab-pilot`). The separate 2.0 human-reviewed `W46.seg-adapt-second-material` remains open.
