# Google Colab Dec 27 Preflight Pilots Report (`W52.colab-dec27-gpu-pilots`)

**Date:** 2026-12-14  
**Branch:** `gemini/colab-pilots` (base `677bc0362`)  
**Hard Pilot Cap:** `<= 6.00 CU`  
**Total Spent:** **`5.84 CU`** (`489.40 -> 483.56 CU`; **`0.16 CU` under cap**)  
**Leaked Sessions:** **`0`** (`colab sessions` verified `0 active assignments` after every run)  
**Ledger Updated:** `.maintenance/colab-cu-ledger.json` (`P0 = COMPLETED`, `available_unreserved_cu = 469.16`, `14.40 CU` safety reserve locked)

---

## Executive Verdicts

| Workstream | Verdict | Key Evidence & Required Action |
|---|---|---|
| **Priority 1A (`1A-0` Gate-2 Dry-Run & `1A-1..1A-4`)** | **GO** | `Qwen3-VL-4B-Instruct` BF16 (`llm_only`, `r=32/α=64`) peaks at **`9.61 GiB`** allocated VRAM on L4 (`22.49 GiB` usable; `12.88 GiB` headroom), trains at **`1.75 s/strip`**, generates val/parity at **`2.68 s/strip`**, and passed interrupted-recovery equivalence (`P0-1`). Fits comfortably inside `1A-0` (`4.50 CU`) and `1A-1` (`18.00 CU`). |
| **Priority 1C-1 (`W46.seg-general-label-expand-gpu`)** | **CONDITIONAL GO (Scope-Down or Kernel Fix Required)** | `Qwen3.5-2B` full 24-layer Gated DeltaNet LoRA (`--max-len 24576`) peaks at **`10.13 GiB` alloc / `12.45 GiB` reserved** (zero OOM risk), **but** without `causal-conv1d` & `flash-linear-attention`, PyTorch fallback runs at **`27.79 s/window`** (`31.58 s` Vision, `16.41 s` image-only) → `17.5 h/seed` (`~96 CU` for 2 seeds on 2,249 windows, **exceeding the `64.0 CU` cap**). **Action:** Either (a) install `causal-conv1d` + `flash-linear-attention` and re-time on 16 windows (`~0.3 CU`), or (b) scope `1C-1` to **1 priority arm (2 seeds) on `<= 1,100` balanced windows** (`<= 55 CU`). |
| **Priority 1C-2 (`W46.seg-adapt-second-material-colab-pilot`)** | **GO** | At `27.79 s/window`, `k=200` continuation takes **`~1.55 h/seed`** (`~4.5 CU/seed` incl. setup → **`~9.5 CU` for 2 seeds**), fitting cleanly inside the **`12.00 CU`** cap even without GDN kernels. |
| **Priority 2 (`W52.bench-lang-script-expand` / `vllm-ocr-ext`)** | **GO** | Empty-runtime `N7` E2E + interrupted restart proved (`15/15` Slice 1 + `25/25` Slice 2 → `40/40` `completed_raw`, `0` missing, `OvisOCR3` `83.58%` mean char-sim on 15 locally scored pages, `0` capped). Five real harness bugs caught and fixed in `colab_cli_run.py`, `run_pack_remote.py`, and `colab_prepare.py`. |

---

## 1. Live CU Accounting & Measured Burn Rates

| Pilot | Sub-Run | GPU | Wall Time | Balance Before | Balance After | CU Spent | Effective CU/hr | Active Sessions After |
|---|---|---|---:|---:|---:|---:|---:|---:|
| **P0-1** | CPU `drivemount` test (OAuth timeout) | CPU | 64.5 s | 489.40 | 489.40 | **0.00** | 0.00 | 0 |
| **P0-1** | L4 Slice 1 (`p01-fault-inj`, `PAUSED_SLICE`) | L4 | 334 s | 489.40 | 489.18 | **0.22** | 2.37 | 0 |
| **P0-1** | L4 Slice 2 (`p01-fault-inj`, resume `COMPLETED`) | L4 | 1,153 s | 489.18 | 488.53 | **0.65** | 2.03 | 0 |
| **P0-1** | L4 Control (`p01-control`, uninterrupted) | L4 | 727 s | 488.53 | 487.84 | **0.69** | 3.42* | 0 |
| **P0-2** | L4 96-win (`p02-seg-pilot-96`, 1800s timeout) | L4 | 1,978 s | 487.84 | 486.37 | **1.47** | 2.68 | 0 |
| **P0-2** | L4 16-win probe (`p02-seg-probe-16`, `COMPLETED`) | L4 | 723 s | 486.37 | 485.91 | **0.46** | 2.29 | 0 |
| **P0-3** | L4 N7 debug run 1 (symlink + quiet stderr bug) | L4 | 588 s | 485.91 | 485.59 | **0.32** | 1.96 | 0 |
| **P0-3** | L4 N7 debug run 2 (`image_path` + EngineCore hang) | L4 | 1,130 s | 485.59 | 484.82 | **0.77** | 2.45 | 0 |
| **P0-3** | L4 N7 Slice 1 (`15/15` pages `COMPLETED`) | L4 | 594 s | 484.82 | 484.45 | **0.37** | 2.24 | 0 |
| **P0-3** | L4 N7 Slice 2 attempt 1 (WS disconnect) | L4 | ~600 s | 484.45 | 484.12 | **0.33** | 1.98 | 0 |
| **P0-3** | L4 N7 Slice 2 attempt 2 (stale `prepared.json` bug) | L4 | 259 s | 484.12 | 483.95 | **0.17** | 2.36 | 0 |
| **P0-3** | L4 N7 Slice 2 final (`25/25` → `40/40` `COMPLETED`) | L4 | 788 s | 483.95 | 483.56 | **0.39** | 1.78 | 0 |
| **TOTAL** | **All P0 Pilots (`P0-1` 1.56 + `P0-2` 1.93 + `P0-3` 2.35)** | **CPU+L4** | **~8,940 s** | **489.40** | **483.56** | **5.84** | **2.35 avg** | **0** |

*\*Note:* Live `colab usage` mid-run meter confirmed **L4 = `2.73 CU/hr`** (exact match to plan; ceiling `3.00 CU/hr`). Per-session deltas show slight billing-boundary quantization (e.g. Slice 2 + Control combined = `1.34 CU / 0.522 h = 2.57 CU/hr`). Two transient L4 HTTP `503` allocation retries occurred at `0.00 CU` cost. Heavy GPU rates remain anchored to verified plan meters (**G4 `12.44 CU/hr`**, ceiling `13.50`; **A100 High-RAM `13.10 CU/hr`**, ceiling `14.50`).

---

## 2. Pilot Findings

### `P0-1`: CPU `drivemount` & L4 Fault-Injection Interrupted-Recovery Equivalence (`1.56 CU`)
- **CPU `drivemount` result:** `colab drivemount -s p01-cpu-dm /content/drive` **timed out after 60s** waiting on interactive OAuth (`0.00 CU`, clean teardown). **Decision:** All CLI/unattended runs MUST stay on `/content/ArchiveSuite-Colab` NVMe with bounded slices (`<= 2.5 h`) and `--include-resume` / `--upload-results`.
- **Fault-injection setup:** Fixed 8-train / 30-val / 30-parity pack (`input_id = 0ea7c3dedac0`), `Qwen/Qwen3-VL-4B-Instruct@ebb281ec`, `llm_only` (`252` LoRA projections: `144` self_attn + `108` mlp, `0` visual), `r=32/α=64`, BF16 (`fp16_scaler=False`), `epochs=2`, `grad_accum=2`, `seed=42`.
  - **Slice 1 (`W52_MAX_SLICE_SECONDS=1`):** Paused cleanly after optimizer step 1 (`epoch=1, row_idx=2`, `slice_wall_s=5.87s`), wrote `resume.pt` (`793.3 MB`) + `run_status.json` (`PAUSED_SLICE`), downloaded cleanly, printed `REMOTE_STATE:PAUSED_SLICE`, tore down cleanly.
  - **Slice 2 (`--upload-results`):** Uploaded `resume.pt` onto a fresh L4, resumed from exact cursor, completed both epochs, saved `epoch_1/`, `epoch_2/`, `best_adapter/`, `final_adapter/`, `run_status.json` (`COMPLETED`), and tore down cleanly.
- **Resumed vs Uninterrupted Control Equivalence:**

| Metric | Resumed (`p01-fault-inj`) | Uninterrupted (`p01-control`) | Delta |
|---|---:|---:|---:|
| Epoch 1 `train_loss` | 0.68131 | 0.67690 | +0.00441 (BF16 kernel tol.) |
| Epoch 1 val `label_tp` / `center_tp` / `center_f1` | `23` / `10` / `0.416667` | `23` / `10` / `0.416667` | **0 (exact)** |
| Epoch 2 `train_loss` | 0.51368 | 0.51056 | +0.00312 (BF16 kernel tol.) |
| Epoch 2 val `label_tp` / `center_tp` / `center_f1` | `23` / `14` / `0.583333` | `23` / `14` / `0.583333` | **0 (exact)** |
| Epoch 2 `hard_negative_fp` / `median_center_err_pt` | `0` / `3.8103 pt` | `0` / `3.8103 pt` | **0 (exact)** |
| Peak CUDA allocated | `10,318,049,792 B` (**9.61 GiB**) | `10,317,361,664 B` (**9.61 GiB**) | +0.66 MiB |

- **Transfer overhead warning:** Uploading `793 MB` `resume.pt` + downloading 4 adapter directories (`~500 MiB`) took `~13 min` over Jupyter Contents API (`16 MiB` chunks). Keep slice counts minimal (prefer `<= 2` slices for `1A-1`) and avoid redundant `final_adapter` copies when `epoch_N` is already saved.

### `P0-2`: L4 `train_seg.py` Token-Percentile, VRAM & Throughput Sizing (`1.93 CU`)
- **96-window run finding:** Timed out at `--max-wall-s 1800` with zero step output because (a) `train_seg.py` logs only every `step % 10 == 0` (`80` windows with `accum=8`), and (b) **`causal_conv1d` and `flash-linear-attention` are absent on Colab**, forcing `Qwen3.5-2B` Gated DeltaNet layers onto slow pure-PyTorch reference loops. Hardened teardown still terminated the GPU cleanly (`0` leaked).
- **16-window stratified telemetry probe (`p02-seg-probe-16`, `75%` Vision / `25%` image-only across full p0..p100 prompt-char range `6,127..23,995` chars, `--max-len 24576`):**
  - **Token length distribution:** min **`3,207`**, p50 **`10,133`**, p90 **`11,212`**, max **`12,298`** tokens.
  - **Per-window wall time:** Overall mean **`27.79 s/win`** (`448 s` total for 16 windows); Vision windows (`n=12`) mean **`31.58 s/win`** (max `43.21 s` at `12,298` tokens); image-only windows (`n=4`) mean **`16.41 s/win`** (min `4.51 s` at `3,207` tokens).
  - **Peak CUDA VRAM:** **`10.134 GiB` allocated** (`10,881,744,896 B`) / **`12.445 GiB` reserved** vs `22.49 GiB` usable L4 VRAM (~10 GiB headroom; matches historical `12.73 GB`).
  - **Implication for `1C-1`:** Without `causal-conv1d` / `flash-linear-attention`, `2,249` windows = **`17.5 h/seed`** (`~47.7 CU/seed` at `2.73 CU/hr`, **`~95.5 CU` for 2 seeds** — exceeds the `64.0 CU` cap!). Either install prebuilt GDN kernels and re-benchmark on `p02-seg-probe-16`, OR scope `1C-1` to **1 priority arm (2 seeds) on `<= 1,100` windows** (`~8.5 h/seed`, `~50 CU` total).

### `P0-3`: 4B L4 Sizing + Empty-Runtime `N7` `vllm-ocr-ext` E2E & Restart Proof (`2.35 CU`)
- **4B L4 sizing (from `Qwen3-VL-4B-Instruct` BF16 runs in `P0-1`):**
  - Cold-start setup (pip + `torchao` uninstall + HF download + load): **`~115 s` (`1.9 min`)**
  - Training throughput: **`1.75 s/strip`** (`0.57 strips/s`)
  - Autoregressive val/parity generation: **`2.68 s/strip`** (`0.37 strips/s`; 30 strips in `80.5–81.7 s`)
  - Peak allocated CUDA VRAM: **`9.61 GiB`** (`12.88 GiB` headroom on L4)
- **Empty-runtime `N7` `vllm-ocr-ext` E2E & interrupted restart (`ATH-MaaS/OvisOCR3@5b252386`, vLLM `0.31.0`, `max_model_len=16384`, `max_new_tokens=8192`, `greedy=True`):**
  - **vLLM startup on L4:** `245 s` engine init (`1.87 GiB` weights + `1.37 GiB` peak activation + `0.03 GiB` CUDA graphs + `15.49 GiB` KV cache).
  - **Slice 1 (15/40 pages on empty runtime):** `ovisocr3 3 / 3` (pilot3 gate passed) → `ovisocr3 12 / 12` (12 remaining pages in `22 s`), `run_status.json = COMPLETED`, clean download & teardown (`0.37 CU`).
  - **Slice 2 (interrupted restart across 40/40 pages on fresh empty runtime with `--upload-results`):** Invalidated stale `prepared.json`, re-downloaded weights onto `/content/hf`, skipped all 15 cached page JSONs, ran **`ovisocr3 25 / 25`** remaining pages in `86 s` (`3.44 s/page`), verified all `40/40` IDs + SHA-256s (`ext/ovisocr3/status.json = completed_raw`, `run_status.json = COMPLETED`, `0.39 CU`).
  - **Local Mac scoring (15 Slice 1 N7 Meiji Japanese pages vs `kept/N7/*.txt`):** `0` capped, `0` errors, **`83.58%` mean char-similarity**, exact `cache-contract.json` (`max_new_tokens=8192`, `greedy=True`, `prompt_sha256=e037cf00...`).
- **Five real harness bugs caught & fixed on `gemini/colab-pilots`:**
  1. `colab_cli_run.py`: Added missing `import json` (without which `read_remote_status` silently returned `None`).
  2. `colab_cli_run.py`: Added 3-attempt retry on `exec_code(pack_code)` inside `download_results_from_session` so a transient post-completion websocket blip does not drop results.
  3. `colab_prepare.py`: Accepted `>= 1` root directory (`ext_root`) instead of requiring 2 (`root895 root96`), AND invalidated stale `prepared.json` whose `snapshot` path does not exist on ephemeral `/content/hf` restarts.
  4. `run_pack_remote.py`: Materialized absolute resolved `/content/.../images/...` paths in `ext_root/ext_manifest.jsonl` & `pilot3.jsonl` (fixing `boxes_run.py`'s `SESSION_ROOT/ocr/` relative-path lookup and eliminating absolute symlinks rejected by Python 3.14 `tarfile`).
  5. `run_pack_remote.py`: Added selector-based `_stream_cmd` with process-group cleanup (`start_new_session=True` + `os.killpg`) so orphaned vLLM `EngineCore` workers cannot hang `stdout` after child exit.

---

## 3. Updated CU Projections (Live-Measured L4 `2.73 CU/hr`, Ceiling `3.00 CU/hr`)

| Line Item | Workload Basis | Projected Wall (L4 / G4) | Projected CU (Meas. / Ceil.) | Plan Hard Cap | Status |
|---|---|---:|---:|---:|---|
| **1A-0** | 20 train × 20 ep + 10 shifted + 30 unseen + 60 parity (`4B BF16`) | ~0.35 h L4 | **0.96 / 1.05 CU** | **4.50 CU** | **GO** (huge margin) |
| **1A-1** | 5,000 train × 3 ep (`~7.3 h`) + 400 val × 3 (`~0.9 h`) + transfer (`~0.4 h`) | ~8.6 h L4 | **23.5 / 25.8 CU** (at 5k) or **16.5 / 18.0 CU** (at 3,500 strips) | **18.00 CU** | **GO** — size `train_full` to **`~3,200–3,500` strips** (`~6.0 h` incl. val/transfer) to stay strictly `<= 18.0 CU`! |
| **1A-2 / 1A-3** | Same calibrated `~3,500`-strip cohort (`~6.0 h` L4 each) | ~6.0 h L4 each | **16.4 / 18.0 CU** each | **19.50 CU** each | **GO** |
| **1B (Cond.)** | `~2,000–2,500` crops, standalone + dual-prompt + confirm | ~13–15 h L4 | **35.5 / 45.0 CU** | **45.00 CU** | **GO** (if triggered Dec 17) |
| **1C-1** | `2,249` win × 2 seeds w/o GDN kernels = `35 h` (**`95.5 CU`**); scoped `1,100` win × 2 seeds = `17.5 h` | ~17.5 h L4 (scoped) | **47.8 / 52.5 CU** (scoped 1 arm) | **64.00 CU** | **CONDITIONAL GO** — test `causal-conv1d`+`fla` first OR scope to 1 arm `<= 1,100` win |
| **1C-2** | `k=200` win × 2 seeds + setup/eval | ~3.4 h L4 | **9.3 / 10.2 CU** | **12.00 CU** | **GO** |
| **2A-2 (Compact L4)** | ~10 compact readers × 160 pp/wave (`~5 min` init + `~4 min` infer/model) | ~1.5–2.0 h L4/wave | **4.1–5.5 CU/wave** | **35.00 CU** | **GO** (fits 3+ waves easily) |
