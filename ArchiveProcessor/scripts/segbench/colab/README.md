# Google Colab GPU Runner (`ArchiveProcessor/scripts/segbench/colab/`)

Owner-authorized 2026-11-27 under the owner's **Google AI Ultra** plan (A100/H100 80 GB or L4 24 GB + High-RAM + background execution).

## One-time Google Drive setup

The Mac staging folder is `~/Library/Application Support/Archive Suite/ArchiveSuite-Colab`. For initial setup, upload it to **`My Drive/ArchiveSuite-Colab`** in the owner's private Drive.

Use `~/Downloads` only for a temporary copy when the owner needs to upload something. Copy only the files needed for that upload and move the temporary copy to Trash once the upload is verified.

```text
My Drive/ArchiveSuite-Colab/
├── run_pack.ipynb
├── README.md
├── datasets/
│   ├── public895/   # 895 frozen public images + public895.jsonl + pilot3.jsonl
│   └── truth99/     # 99 frozen owner truth images + truth99.jsonl + pilot3.jsonl
├── packs/           # Staged pack folders to run
└── results/         # Resume-safe per-page outputs written by Colab
```

Every image in `datasets/` is SHA-256-verified byte-for-byte against the frozen Sherlock/FarmShare manifests so Colab runs are 100% comparable with earlier measurements.

## Per-pack workflow (click-free CLI — preferred, owner-authorized 2026-12-02)

Requires `google-colab-cli` (`uv tool install google-colab-cli` + one-time `colab auth` on the personal Google AI Ultra account).

1. **Stage a pack on the Mac:**
   ```bash
   python3 ArchiveProcessor/scripts/segbench/colab/colab_pack.py pack ~/.local/state/archive-autonomous/artifacts/<PACK_DIR>
   ```
2. **Upload, run on Colab, download results, stop runtime, and fetch in one command (zero clicks):**
   ```bash
   python3 ArchiveProcessor/scripts/segbench/colab/colab_cli_run.py run <PACK_NAME> --gpu L4 --tag <ITEM_TAG>
   ```
   - Use `--gpu A100` or `--gpu H100` for 27B FP8 models or large sweeps (`--high-mem` is added automatically for multi-shape GPUs).
   - `colab_cli_run.py` defaults to `/content/ArchiveSuite-Colab` and mounts Drive only with a Drive-backed `--drive-root`. It uploads the pack in chunks, auto-uploads existing local partial results to resume re-queued `/content` packs (disable with `--no-upload-results`), snapshots per-page `.json`/`.jsonl` results every 15 min via the Contents API (`--snapshot-interval-s`) while `run_pack_remote.py` runs, attempts `colab status` reattach and Contents-API recovery on a lost connection before runtime teardown, and invokes `colab_pack.py fetch` when `--tag` is given.
   - Use `colab_cli_run.py check` to verify auth/balance (`colab usage`), or `upload` / `download` for CPU-only Drive transfers.
   - [Priority 1C-1 Arm A](../../../segbench-results/seg-1c1-prep-summary.md#bounded-cli-launch-on-l4) uses a fresh L4 per slice, verifies the downloaded checkpoint before replacing the local copy, and restores it with `--upload-results`.

## Per-pack workflow (browser notebook fallback)

1. **Stage a pack on the Mac:**
   ```bash
   python3 ArchiveProcessor/scripts/segbench/colab/colab_pack.py pack ~/.local/state/archive-autonomous/artifacts/<PACK_DIR>
   ```
   Upload `<PACK_NAME>` from the Mac staging folder's `packs/` into `My Drive/ArchiveSuite-Colab/packs/`.
2. **Run on Colab:**
   Open `My Drive/ArchiveSuite-Colab/run_pack.ipynb` in Google Colab, pick **A100/H100** (for 27B FP8 or fast sweeps) or **L4** (for 1B–9B models) with **High-RAM** and **Background execution**, set `PACK_NAME`, and run all cells.
   - Hugging Face model weights download to fast local `/content/hf` (not Drive).
   - Per-page results write directly to `My Drive/ArchiveSuite-Colab/results/<PACK_NAME>/`, so a disconnect never loses completed pages.
3. **Collect back to the Mac and release for engine scoring:**
   Save the downloaded result folder under `results/` in the Mac staging folder and run:
   ```bash
   python3 ArchiveProcessor/scripts/segbench/colab/colab_pack.py fetch \
     "$HOME/Library/Application Support/Archive Suite/ArchiveSuite-Colab/results/<PACK_NAME>" <ITEM_TAG>
   ```
   This copies results with `--ignore-existing` semantics (never overwriting frozen inputs) and releases `<ITEM_TAG>` in `.maintenance/AUTONOMOUS_PLAN.md` so the engine scores it automatically.

## Hosted Gemini on the Ultra plan (`gemini_ultra_pack.py`, `run_gemini_ultra.ipynb`)

For W46.model-sweep-owner-gemini (owner, 2026-12-02): frozen OpenAI-form request bodies sent to Gemini 3.8 Flash
through Colab's built-in `google.colab.ai`, with no API key and no money. A CPU runtime is enough. `gemini_ultra_pack.py pack`
stages the pack, the notebook probes the offered models (it stops rather than pick another model), runs a 2+2 pilot
and then the rest, resume-safe, and `gemini_ultra_pack.py fetch <results>` verifies every reply against the frozen
request identities before it releases the item. Steps: `execution-plans/items/W46.model-sweep-owner-gemini.md`.
