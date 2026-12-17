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
- **GPU & model selection (Google AI Ultra 20x — breadth over depth; personal-computer-sized models first):**
  - **Do not gratuitously benchmark huge datacenter-only models** on A100/H100 that most historians cannot run locally and that are unlikely to beat frontier models. Focus the benchmark budget on **breadth of coverage** (languages, scripts, eras, genres, and compact specialist readers) using **personal-computer-sized open models** (16–64 GB Mac/PC class).
  - **Running A100 / H100 / G4 for speed on personal-computer-sized batches is fine** (in parallel with `T4` Standard, `T4` High-RAM, and `L4`) to move through broad multi-stratum sweeps quickly before Jan 15 — pack batches efficiently and never burn units merely to burn units.
  - `T4` (16 GB, float16 only, ~2.2 CU/hr; supports `Standard` and `High-RAM` shapes): `<= 4B` models (`CHURRO-3B`, compact script specialists, `PaddleOCR-VL` / `LightOnOCR` float16).
  - `L4` (24 GB, BF16, ~2.7 CU/hr; single shape): `4B–9B` OCR/VLM models and LoRA fine-tuning (`W52.note-link-colab-1a1-and-1b`, `Qwen3-VL-8B`, `OvisOCR`, `GLM-OCR`, `Gemma 3`).
  - `G4` / `A100` / `H100` (BF16, high throughput): large multi-stratum sweeps of personal-computer-sized models (or legitimately needed `12B–27B` Mac-64GB-class models where >24 GB VRAM is required).

## Tooling & tests

- `ArchiveProcessor/scripts/segbench/colab/colab_pack.py` — `stage-datasets`, `pack`, `fetch`.
- `ArchiveProcessor/scripts/segbench/colab/colab_cli_run.py` — click-free `google-colab-cli` orchestrator (`check`, `run`, `upload`, `download`).
- `ArchiveProcessor/scripts/segbench/colab/run_pack_remote.py` — remote runner script invoked by `colab_cli_run.py` via `colab exec`.
- `ArchiveProcessor/scripts/segbench/colab/run_pack.ipynb` — interactive browser fallback notebook.
- `ArchiveProcessor/scripts/segbench/colab/test_colab_pack.py` & `test_colab_cli_run.py` — `$0` unit tests.
