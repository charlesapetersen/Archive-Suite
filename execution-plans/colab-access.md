# Google Colab GPU access (owner-authorized 2026-11-27)

Owner, 2026-11-27: future GPU benchmark packs may run on **Google Colab** under the owner's **Google AI Ultra** plan
(A100 80 GB / H100 80 GB / L4 24 GB + High-RAM + background execution), as an alternative to Sherlock's Slurm queue.
The [standing materials-access grant](../OWNER_AUTHORIZATIONS.md#archive-materials-access) covers private Colab and Drive staging for all Archive Suite materials, including new collections, labels and training packs. Stage them as needed without requesting access approval. The two original frozen benchmark sets are `public895` and `truth99`.

Use the owner’s personal Google account for Colab and private Drive, as recorded in the shared workspace guide.

## Rules (automated CLI execution — owner-authorized 2026-12-02, Option B)

- **Automated click-free execution via `google-colab-cli`.** Both interactive Gemini orchestration and unattended
  Agent Manager sessions may run Google Colab packs automatically using
  `ArchiveProcessor/scripts/segbench/colab/colab_cli_run.py` (`colab new` + `colab drivemount` + `colab upload` +
  `colab exec` + `colab download` + `colab stop` + `colab_pack.py fetch`), provided `cluster-reach.py check colab`
  (`colab usage`) passes. No browser clicks or download prompts are needed.
- **Same size-and-necessity discipline as Sherlock.** Before running a pack, write the size-and-necessity review in
  `execution-plans/items/<TAG>.md` and run `$0` dry-run checks. Always stop the Colab runtime (`colab stop`, enforced
  in `colab_cli_run.py`'s `finally:` block) when finished or on error so idle GPUs never burn compute units.
- **Auth expiry handling.** If `colab usage` fails (OAuth token expired), `cluster-reach.py` blocks `(cluster: colab)`
  items and `upkeep` writes a once-a-day `[Cluster login]` Daemon Report entry asking the owner to run `colab auth`
  in Terminal. Sherlock remains strictly `PREP_ONLY` (never contacted by unattended sessions).
- **Exact comparability.** `datasets/public895/` and `datasets/truth99/` on Google Drive hold the exact SHA-256-verified
  JPEG bytes from `open-sweep-20261019` and `truth96-20261020`, and `run_pack.ipynb` invokes the same `family_run.py` /
  `boxes_run.py` runner with the same 3-page pilot gate, greedy decoding, context limits, and per-page resume-safe JSONL
  writes.
- **Keep weights off Drive.** `HF_HOME` and `XDG_CACHE_HOME` live on Colab's fast local NVMe (`/content/hf`), never on
  Google Drive. Only manifests, pack configs, and results live on Drive.
- **20x plan capacity & expiry (owner, 2026-12-16):** Upgraded to the full 20x Google AI Ultra plan (~2,529 compute units live on 2026-12-16; **2,000 new units expiring January 15, 2027**). All five GPU tiers are eligible (`["H100", "G4", "A100", "L4", "T4"]`, plus TPUs `V6E1`/`V5E1`). Agent Manager's detached Colab lane (`Agent Manager/bin/colab-job`, `colab.max_running: 5` in `projects.json`) runs up to **five concurrent Colab jobs (one per GPU type)** completely independent of Mac health gates and session timeouts. Continue offloading heavy GPU/Torch/vLLM sweeps, training, and evaluations to Colab so this Mac's `heavy-lock` focuses on Mac-only work (Xcode builds, off-screen Tart VM GUI checks, Apple Silicon/Core ML/MLX parity, and host memory checks).
- **GPU selection (Google AI Ultra 20x — match model size to card; run distinct GPU types in parallel):**
  - `T4` (16 GB, float16 only, ~2.2 CU/hr): `<= 4B` models (`CHURRO-3B`, compact script specialists, `PaddleOCR-VL` / `LightOnOCR` float16).
  - `L4` (24 GB, BF16, ~2.7 CU/hr): `4B–9B` OCR/VLM models and LoRA fine-tuning (`W52.note-link-colab-1a1-and-1b`, `Qwen3-VL-8B`, `OvisOCR`, `GLM-OCR`, `Gemma 3`).
  - `G4` (RTX PRO 6000 Blackwell, BF16), `A100` (80 GB, BF16), and `H100` (80 GB, BF16): `12B–27B+` FP8/BF16 models (`Qwen3.6 27B`, large multi-stratum sweeps, specialist ensembles) — use `G4`/`A100`/`H100` where >24 GB VRAM or multi-stratum throughput genuinely benefits, not merely to burn units on 3B models.

## Tooling & tests

- `ArchiveProcessor/scripts/segbench/colab/colab_pack.py` — `stage-datasets`, `pack`, `fetch`.
- `ArchiveProcessor/scripts/segbench/colab/colab_cli_run.py` — click-free `google-colab-cli` orchestrator (`check`, `run`, `upload`, `download`).
- `ArchiveProcessor/scripts/segbench/colab/run_pack_remote.py` — remote runner script invoked by `colab_cli_run.py` via `colab exec`.
- `ArchiveProcessor/scripts/segbench/colab/run_pack.ipynb` — interactive browser fallback notebook.
- `ArchiveProcessor/scripts/segbench/colab/test_colab_pack.py` & `test_colab_cli_run.py` — `$0` unit tests.
