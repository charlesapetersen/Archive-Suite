# Google Colab GPU access (owner-authorized 2026-11-27)

<!-- plan-status: reference — standing access runbook for Colab work, not a staged plan (W52.ops-plan-completeness-guard) -->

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
- **Slicing & interrupt-safe resume (owner, 2026-12-16).** Every new Colab runtime pays ~2–5 minutes of cold-start
  overhead (boot, Drive mount, `pip install`, and downloading model weights to `/content/hf`), so never chop packs into
  tiny sub-5-minute slices. Instead:
  - **Training and multi-hour packs (>45–60 min):** Always structure as **15–45 minute slices** with checkpoint/resume
    (`resume.pt` / `PAUSED_SLICE`) between slices so Travel mode or a disconnect loses at most one in-flight slice.
  - **OCR / VLM benchmark packs:** Rely on **per-page resume-safe JSONL** written straight to Drive, sized into
    **15–60 minute batches** to amortize cold-start while keeping interruption blast radius small.
  - **Travel-mode teardown contract:** When the owner enables Travel mode, Agent Manager sends `SIGTERM` immediately
    and waits up to **120 s** before `SIGKILL` (`colab_cli_run.py` converts `SIGTERM` to `KeyboardInterrupt`, downloads
    partial results + `resume.pt`, and calls `colab stop`). Keep all new Colab runners checkpoint- and resume-safe under
    that contract (and use **Drain for travel** / `manager.py drive-out` when letting running slices finish naturally).
- **20x plan capacity & expiry (owner, 2026-12-16):** Upgraded to the full 20x Google AI Ultra plan (~2,529 compute units live on 2026-12-16; **2,000 new units expiring January 15, 2027**). All five GPU tiers are eligible (`["H100", "G4", "A100", "L4", "T4"]`, plus TPUs `V6E1`/`V5E1`). Empirical 20x concurrency test (2026-12-16): Colab enforces **one active session per `(GPU, machine shape)` pair** — `T4 Standard` (`--no-high-mem`) allocated alongside `T4 High-RAM` + `L4 Standard`, while a 2nd `L4 Standard` and 2nd `T4 High-RAM` returned `412 Precondition Failed`. Agent Manager's detached Colab lane (`Agent Manager/bin/colab-job`, `colab.max_running: 6` in `projects.json`) tracks concurrency and fast-fail backoff **per `(GPU, shape)` slot** (keeping global backoff only for auth failures), so `T4:standard`, `T4:high-mem`, `L4`, `G4`, `A100`, and `H100` can run concurrently without one congested GPU stalling the others. Continue offloading heavy GPU/Torch/vLLM sweeps, training, and evaluations to Colab so this Mac's `heavy-lock` focuses on Mac-only work (Xcode builds, off-screen Tart VM GUI checks, Apple Silicon/Core ML/MLX parity, and host memory checks).
- **GPU & model selection (Google AI Ultra 20x — breadth over depth; laptop-sized models first, updated 2026-12-16):**
  - **Default to laptop-sized open models (`<= 8B–9B`, ~8–16 GB RAM class)** and compact script/language/genre specialists for `W52.bench-lang-script-expand` (and its split sub-tracks). Very few historians own 32–64 GB computers; defer `26B–27B+` models and datacenter-only models for now.
  - **Exceptions for larger models (`> 9B`):** (1) **the owner's 96 pages** — larger models are fine there when there is reason to believe they may beat the currently recommended models; (2) **sweep-promoted models** — larger models may be tried when a model sweep surfaces a strong candidate worth testing.
  - **No `A100` or `G4` for `W52.bench-lang-script-expand` (owner, 2026-12-17):** Supersedes the 2026-12-16 `A100`/`G4` allowance for the standing breadth sweep. Restrict `W52.bench-lang-script-expand` Colab jobs to **`L4`, `T4` High-RAM, and `T4` Standard** (3 active GPU slots, `6.22 CU/hr` max combined; `H100` was rejected for lack of entitlement on 2026-12-16, and `A100`/`G4` returned `503` on 11/11 attempts while threatening unexpected CU spikes if they ever allocate). Revisit `A100`/`G4` only if `L4 + 2× T4` fail to burn enough of the 2,000 Jan 15–expiring units. Pack multiple `<= 8B–9B` models back-to-back into one `candidates.json` pack (so each saturates the GPU with large vLLM batching); only run multiple models literally simultaneously on one GPU when they are tiny or `batch_size=1` and under-utilize the GPU. Never burn units merely to burn units.
  - `T4` (16 GB, float16 only; measured `1.32 CU/hr` Standard, `2.17 CU/hr` High-RAM): `<= 4B` models (`CHURRO-3B`, compact script specialists, `PaddleOCR-VL` / `LightOnOCR` float16).
  - `L4` (24 GB, BF16; measured `2.73 CU/hr`; single shape): `4B–9B` OCR/VLM models and LoRA fine-tuning (`W52.note-link-colab-1a1-and-1b`, `Qwen3-VL-8B`, `OvisOCR`, `GLM-OCR`, `Gemma 3`).
  - `G4` / `A100` (BF16, 80–96 GB): **disallowed for `W52.bench-lang-script-expand`** (2026-12-17); reserved for finite fine-tune items that genuinely need `> 24 GB` VRAM or the two `> 9B` exceptions above.

## Tooling & tests

- `ArchiveProcessor/scripts/segbench/colab/colab_pack.py` — `stage-datasets`, `pack`, `fetch`.
- `ArchiveProcessor/scripts/segbench/colab/colab_cli_run.py` — click-free `google-colab-cli` orchestrator (`check`, `run`, `upload`, `download`).
- `ArchiveProcessor/scripts/segbench/colab/run_pack_remote.py` — remote runner script invoked by `colab_cli_run.py` via `colab exec`.
- `ArchiveProcessor/scripts/segbench/colab/run_pack.ipynb` — interactive browser fallback notebook.
- `ArchiveProcessor/scripts/segbench/colab/test_colab_pack.py` & `test_colab_cli_run.py` — `$0` unit tests.
