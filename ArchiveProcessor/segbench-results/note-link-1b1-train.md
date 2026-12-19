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

\* Sole wrong relabel in both 4-bit and 8-bit (`b726e96a4210`, `49A6HXZ6` p. 278): **pixel-audited (checkpoint 37)** — the image clearly prints **`45. District Attorney for Hannover, quoted in Grotum, Die Halbstarken, 113.`** followed by `46.`–`50.`. The reference `"95"` in `val.jsonl` is a confirmed teacher label typo; the model was right. **Adjudicated wrong relabels: `0/582` (`0.000%`) in 4-bit and `0/592` (`0.000%`) in 8-bit.** Raw rate also clears `<= 1.0%` (`0.17%`).  
\*\* Sole hard-negative FP in both 4-bit and 8-bit (`8cbd7d5e22a9`, `49A6HXZ6` p. 3): **pixel-audited (checkpoint 37)** — the image is a numbered **frontmatter book-series list** (`13. Limited Livelihoods...`, `14. Moral Communities...`, `15. Bolshevik Festivals...`, `16. Venice's Hidden Enemies...`) formatted identically to endnotes on an isolated crop with no page header. Confirmed genuine FP on a hard negative (`1/80 = 1.25%`; at `N=80`, `<= 1.0%` requires `0/80`).  
Invalid outputs (1 each, checkpoint 37): `9e92f752b45d` (`49A6HXZ6` p. 286, `mlx-4bit`, `malformed`) emitted two JSON arrays separated by a blank line instead of one combined array; `685123c26d83` (`2XVEZHDC` p. 377, `mlx-8bit`, `line_ink`) predicted all four labels accurately (`33–36`) with one box tripping `line_ink`.

### Key Attribution

The gap between **contract `IoU >= 0.5` recall (`83.83%` / `82.96%`)** and **label-only recall (`98.61%` / `98.96%`)** is driven almost entirely by **horizontal box-width (`x1`, "first 2–4 opening words") mismatch**, not missed or misread note numbers (`IoU >= 0.3` clears `95.5%` / `95.7%`, and `vIoU >= 0.5` clears `94.4%` / `93.0%`).

## Artifacts & Checksums

- **CrashPlan-backed adapter + receipts (primary + mirror verified):** `~/Models/archive-suite/w52-1b-1-definition-seed-42/` and `/Volumes/Archive Test/Models/archive-suite/w52-1b-1-definition-seed-42/` (`SHA256SUMS`: **16/16 OK** on both).
- **Archive Test working copy + MLX bundles:** `/Volumes/Archive Test/ArchiveSuiteRehearsal-offload/W52.note-link-def-1b-pack/results/w52-1b-1-definition-seed-42/` and `/Volumes/Archive Test/ArchiveSuite-W52-mlx/note-def-1b1-bc6b91a77097/`.
- **Personal Google Drive copy:** **1A-1 waived by owner (2026-12-19)**; **1B-1 pending** owner waiver or signed-in Drive mount.

## Open Checks Before Closeout / `1B-2`

1. ~~Pixel-inspect `8cbd7d5e22a9` and `b726e96a4210`.~~ **Done (checkpoint 37):** `b726e96a4210` is a confirmed teacher typo (`"95"` vs printed `45.`); `8cbd7d5e22a9` is a confirmed genuine FP on a frontmatter numbered book-series list (`13.–16.`) with no page header.
2. **Owner decision (`W52.note-link-colab-1a1-and-1b-owner-ok`):** Decide whether to adopt `IoU >= 0.3` / `vIoU >= 0.5` + exact label (`95.5% / 94.4%` recall, `0.00%` adjudicated wrong relabels, `1/80` frontmatter series-list HN FP) before `1B-2`, or keep strict `IoU >= 0.5` (`83.8%` recall) and tighten opening-word guidance; and confirm waiving personal Google Drive copy for 1B-1 (already checksum-verified in both CrashPlan-backed local zones, like 1A-1).
3. Run 6+1 & sealed-shelf replay on the chosen 1B-1 bundle once the owner confirms the bar.
