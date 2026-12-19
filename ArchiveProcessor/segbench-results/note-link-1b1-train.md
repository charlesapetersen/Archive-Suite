# Priority 1B-1 — Standalone 4B Note-Definition Reader (`note_def_first_line_v1`, seed 42)

**Item:** `W52.note-link-colab-1a1-and-1b` (checkpoint 36, 2026-12-19)  
**Pack:** `w52-1b-1-definition-seed-42` (`input_id: bc6b91a77097963b4e69009b30f00366ab2375c6d43c7b1f93c4a2f9ec721d4e`)  
**Base model:** `Qwen/Qwen3-VL-4B-Instruct` @ `ebb281ec70b05090aa6165b016eac8ec08e71b17` (`llm_only`, `r=16`, `α=32`, 2 epochs / **500/500 optimizer steps**, `grad_accum=8`, `lr=1e-4`, `seed=42`, `min_pixels=3136`, `max_pixels=500192`, `patch_size=16`, `enable_thinking=False`)

## Training & Colab Spend Summary

- **Slice 7** (`w52-1b1-s7`, L4, `SLICE_OK`, `0` foreign assignments): completed all **500/500 steps**, exported `adapter/` (`adapter_model.safetensors`, sha256 `275dcd8766ea87e7c355cd3b067e7c28a4df51e12d3d87aa027d10a6c58ec12d`), `processor/`, `definition-reader.json`, `resume.pt`, and scored the first **8/250** validation rows in Torch before hitting `W52_MAX_SLICE_SECONDS=2700` (`PAUSED_SLICE`). Own CU estimate: `2.85 CU`.
- **Slice 8** (`w52-1b1-s8`, L4, `NEEDS_INSPECTION`, `0` foreign assignments): uploaded saved results (`489.9 MB`), hit a websocket disconnect (`RuntimeError: Connection was lost.`) on the initial `colab exec` setup line before `run_pack_remote.py` started, downloaded back results, and terminated cleanly. Own CU estimate: `1.06 CU`.
- **Cumulative 1B-1 spend:** **`9.66 CU`** ceiling estimate across slices 1–8 (`0.37 + 0.27 + 1.05 + 0.0 + 2.91 + 1.15 + 2.85 + 1.06`) of the `12.00 CU` 1B-1 stage cap (`2.34 CU` remaining; `45.00 CU` total 1B tier cap).
- **Teardown:** Verified `colab sessions` empty (`0 active assignments`, `0.00/hr`, balance `2,400.45 CU`). Ledger `reservations: []`, `reserved_cu: 0.0`.

## Local MLX Conversion (0 Colab CU)

Converted directly from the pinned base snapshot in `/Volumes/Archive Test/ArchiveSuite-W52-hf` + `~/Models/archive-suite/w52-1b-1-definition-seed-42/adapter` using `note_link_vlm_mlx_eval.py merge-convert --direct-mlx-merge --bits 4 8 --min-pixels 3136 --max-pixels 500192` on CPU (`mx.set_default_device(mx.cpu)` to avoid macOS Metal GPU watchdog timeout in `mx.eval(*arrs)`):

- `mlx-4bit`: **`2.8946 GiB`** (`3,108,083,308` bytes), `252` LoRA tensors merged, `5.577` bits/weight, `302.45s`.
- `mlx-8bit`: **`4.7676 GiB`** (`5,119,219,824` bytes), `252` LoRA tensors merged, `9.202` bits/weight, `387.53s`.
- Output directory: `/Volumes/Archive Test/ArchiveSuite-W52-mlx/note-def-1b1-bc6b91a77097/` (synchronized `preprocessor_config.json` & `processor_config.json` at `min_pixels=3136`, `max_pixels=500192`, `patch_size=16`).

## Full 250-Crop Validation Results (`val.jsonl`, 0 Colab CU)

Evaluated locally with `eval_1b1_mlx.py` (private, Archive Test) using `note_def_contract.py` verbatim (`temp=0.0`, `max_tokens=512`, `enable_thinking=False`).

| Metric | Plan §4.2 Bar | `mlx-4bit` (`551.7s`) | `mlx-8bit` (`851.7s`) |
|---|---:|---:|---:|
| Recall (`IoU >= 0.5`, contract) | `>= 93.0%` | `482/575` (**83.83%**) | `477/575` (**82.96%**) |
| Wrong relabels (`IoU >= 0.5`) | `<= 1.0%` | `1/582` (**0.172%**)* | `1/592` (**0.169%**)* |
| Hard-negative FPs | `<= 1.0%` | `1/80` (**1.25%**)** | `1/80` (**1.25%**)** |
| Invalid outputs | — | `1/250` (`malformed`) | `1/250` (`line_ink`) |
| Recall (`IoU >= 0.3`, diagnostic) | — | `549/575` (**95.48%**) | `550/575` (**95.65%**) |
| Recall (`IoU >= 0.2`, diagnostic) | — | `562/575` (**97.74%**) | `565/575` (**98.26%**) |
| Recall (`vIoU >= 0.5`, diagnostic) | — | `543/575` (**94.43%**) | `535/575` (**93.04%**) |
| Label-only recall (diagnostic) | — | `567/575` (**98.61%**) | `569/575` (**98.96%**) |
| Torch 8-row `image_grid_thw` parity | `100%` | **8/8 (100%)** | **8/8 (100%)** |
| Torch 8-row exact label lists | — | **6/8** | **8/8 (100%)** |

\* Sole wrong relabel in both 4-bit and 8-bit (`b726e96a4210`): model predicted `"45"` where reference had `"95"` inside a sequential target list `["95", "46", "47", "48", "49", "50"]` — likely a teacher label typo. Raw rate still clears `<= 1.0%` (`0.17%`).  
\*\* Sole hard-negative FP in both 4-bit and 8-bit (`8cbd7d5e22a9`): model predicted sequential note starts `["13", "14", "15", "16"]` on a crop labeled empty in `val.jsonl`. Needs pixel audit before adjudication.

### Key Attribution

The gap between **contract `IoU >= 0.5` recall (`83.83%` / `82.96%`)** and **label-only recall (`98.61%` / `98.96%`)** is driven almost entirely by **horizontal box-width (`x1`, "first 2–4 opening words") mismatch**, not missed or misread note numbers (`IoU >= 0.3` clears `95.5%` / `95.7%`, and `vIoU >= 0.5` clears `94.4%` / `93.0%`).

## Artifacts & Checksums

- **CrashPlan-backed adapter + receipts:** `~/Models/archive-suite/w52-1b-1-definition-seed-42/` (`SHA256SUMS`: **16/16 OK**).
- **Archive Test working copy + MLX bundles:** `/Volumes/Archive Test/ArchiveSuiteRehearsal-offload/W52.note-link-def-1b-pack/results/w52-1b-1-definition-seed-42/` and `/Volumes/Archive Test/ArchiveSuite-W52-mlx/note-def-1b1-bc6b91a77097/`.
- **Personal Google Drive copy:** pending signed-in Drive mount (same blocker already in Daemon Report for 1A-1).

## Open Checks Before Closeout / `1B-2`

1. Pixel-inspect `8cbd7d5e22a9` (the single HN FP: sequential `13–16`) and `b726e96a4210` (likely teacher typo `"95"` vs `"45"`).
2. Decide whether horizontal `x1` box width warrants a relaxed evaluation bar (e.g., `IoU >= 0.3` or `vIoU >= 0.5` + exact label) or stricter opening-word guidance in `1B-2` (`W52.note-link-def-reader-1b2-1b3`).
3. Run 6+1 & sealed-shelf replay on the chosen 1B-1 bundle and copy verified archives to personal Google Drive once signed in.
