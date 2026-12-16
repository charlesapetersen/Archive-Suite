# Priority 1B definition reader · local preparation

**Trigger confirmed.** The frozen 44-crop diagnostic recovered 37 additional exact clicks under the definition oracle (19/95 → 56/95, zero wrong). The three requested readers topped out at 17/95 grounded starts. [Trigger record](note-link-6plus1-eval.md#gate-record) and [Dec 27 plan §4](../../execution-plans/colab-dec27-finetune-plan.md#4-priority-1b-conditional-multi-task-note-definition-reader-lora-cap-450-cu).

**1B-0 result.** The synthetic Colab L4 run completed all 40 optimizer steps and returned the adapter, resume checkpoint, processor files and Torch predictions. Shift stability and task separation both fell short on the generated controls. The result verifies the training and download path. The archival 1B-1 dataset remains **UNVERIFIED**, with zero admitted rows.

## 1B-0 Colab L4 receipt · 2026-12-14

The downloaded `results/w52-1b-0-definition-smoke/` receipt reports `COMPLETED`, with 40/40 steps and the input ID from the offline freeze. The operator reported **0.21 CU** for the run. The recipe and both prompt hashes matched the frozen pack, and all four downloaded processor files matched the manifest. The pinned 4B model used a rank-16 Task B adapter, BF16 and seed 42. Mean masked reply loss was 0.33414 over the training run.

| Torch diagnostic | Result |
|---|---|
| Generated validation | 5/6 starts correct, 1 wrong relabel, 0/2 negative false positives, 0 invalid responses |
| Translation | 2/12 within 4 source pixels on every box edge after undoing the crop shift. All 12 produced a parsed box, and one changed its label. Both stable boxes came from the −25 px horizontal, +17 px vertical shift. |
| Identical image under both prompts | 0/6 passed. All six image grids matched. Task A gave a spurious `14` on the five images where Task B recovered the start. On the remaining image Task A returned `[]`, and Task B missed the expected label. |

The 32 prediction records cover eight validation images, six unshifted parent images, 12 shifted images, and six Task A reruns. Validation and shift counts were recomputed from those records. The smoke adapter received Task B training only. The paired prompts expose residual task confusion and leave the later dual-prompt and Torch–MLX–matcher checks open.

| Downloaded receipt | SHA-256 |
|---|---|
| `run_status.json` | `6ff4a6ec554bd7d9849e01d7fb3d923b8187af57be44a3768c3882090372417d` |
| `training-metrics.json` | `d320f1c9814d48c416447192fa82ed8cbcb3c48ac2b7dc0ecfbd2f6758f35f05` |
| `definition-reader.json` | `86e047767022afa8db27740ce6e244a6d2d21a3b9c8a1c01de7cb64aedf88485` |
| `torch-predictions.jsonl` | `7aabc8085ee4d3e1c57710d68315e503bed87436871389d5381774d999e57b05` |

## 1B-1 archival candidate intake · 2026-12-14

The 66 registered v2 training families all overlapped a historical exclusion or an earlier teacher pilot. A provisional reserve was drawn from additional local Zotero works after excluding those 66 families and comparing attachment keys and aliases, normalized titles, DOI, ISBN and PDF SHA-256 against the populated holdouts. The source registry records a whole-work split, physical PDF page and scan side. Images contain an unscaled slice of the original PDF rendered to RGB at 144 dpi. Embedded PDF text helped find likely starts and hard negatives. It supplies no labels to the blind review manifests.

The first sampling pass produced 2,200 train and 265 validation crops. The expanded screen against all **1,570 prepared pages across the seven live 6+1 works** flagged visually similar parent pages for 504 train and 33 validation crops. The second selection applies that full page screen before a crop can enter the review manifests. The cutoff is at most six differing bits in the 64-bit perceptual fingerprint. It excludes near-matches conservatively, including cases where similar page layout may account for the match.

The refilled review inventory contains **2,200 train crops from 15 works and 265 validation crops from three different works**. The validation allocation is 89, 89 and 87. Geometry and embedded-text hints allocated 1,540 likely starts and 660 possible hard negatives to train, and 185 and 80 to validation. The blind manifests omit those hints. The private handoff is `1b1-candidates-full-screen/REVIEW.md` under the Archive Test pack root.

The final read-back reproduced all **2,465 PNGs byte-for-byte** from the pinned source PDFs. Work-family separation passed. PNG SHA-256, decoded RGB SHA-256 and perceptual fingerprints cleared **583,000 train–validation crop pairs**, **136,290 train–validation parent-page pairs**, and **1,486,790 parent-page pairs against the live 6+1 set**. The covered frozen crop exports, including the 44 diagnostic crops and the 400-crop 1A-1 validation checkpoint, also cleared. The private `source-read-back-balanced.json` receipt has SHA-256 `e5e382fd18d56001a2dcd394972ba8e14819bf2f9c0395d28902d171c46c40e8`.

The frozen 60 B13 parity rows occur byte-for-byte in the 72-crop 1A-0 validation export used for the pixel screen. The separate v3 sealed shelf still has zero of the plan's 12 registered works, and 70 of the 177 historical v2 validation crops are available. Full holdout disjointness and final training admission remain **UNVERIFIED**.

This intake used zero Gemini calls, Colab calls, CU and Mac heavy-lock acquisitions, with $0 API spend. All candidate images, input identities, fingerprints and temporary test files stayed on Archive Test.

## Pack and audit

Private staging root is `/Volumes/Archive Test/ArchiveSuiteRehearsal-offload/W52.note-link-def-1b-pack/`. The `packs/w52-1b-0-definition-smoke/` pack contains 630,549 bytes and 40 unique generated images. Section 4.2 pins `Qwen/Qwen3-VL-4B-Instruct@ebb281ec70b05090aa6165b016eac8ec08e71b17`. The recipe uses BF16 on L4, seed 42, rank 16, 16-pixel patches, 3,136–500,192 image pixels, and normalized integer xyxy. Training masks the prompt from the loss. Resumable checkpoints carry PEFT weights, optimizer, scheduler, random state, and data identity. MLX conversion synchronizes the standalone and nested image-processor settings.

| Generated split | Crops | Starts | Hard negatives |
|---|---:|---:|---:|
| Train | 20 | 14 | 6 |
| Validation | 8 | 6 | 2 |
| Translated views of six train crops | 12 | 12 | 0 |

The validation set contains six identical-image controls with separate Task A and Task B answer contracts. Offline preflight checks both expected answers and all 12 crop translations. MLX generation and matcher parity for the adapter remain unmeasured.

The initial archival scout retained seven quarantined crops from five source-verified works, with one visually boxed start and six hard negatives. It checked 25 nonempty work pools and performed **7,322** pixel comparisons using byte SHA-256, decoded-RGB SHA-256, and dHash distance ≤6. The comparisons covered the 44 diagnostic crops, 72 frozen 1A-0 validation crops, the 400-crop 1A-1 validation checkpoint, 70 recovered historical v2 validation crops, and the 6+1 endnote source exports, including the live additions. They found zero pixel collisions within the covered exports. Each of the seven crops had a work-family match in the earlier teacher pilots. All seven remain quarantined.

| Artifact | SHA-256 |
|---|---|
| Smoke freeze and input ID | `c10de752e918dd78c0e21e5f63a14f5a705598e8e292522b208cf5a9632a576a` |
| Smoke recipe | `a7c43f58d624e28c33d51e677cf16f20ded0789247f20e8012b4fbaaa3bade75` |
| Smoke train JSONL | `8184bf3112c0648796aa7813cb85d4cb2a38e42f82564bffdec7c60514bb15fb` |
| Smoke validation JSONL | `b71a337ab0a8744268e9e79742fb89834733c8089de76f7826af619c53212607` |
| Smoke shifted JSONL | `c584c05b1aba21cf119bcb83d44e7ec6f96a473dcadfb13a8e02a39996a28a81` |
| Offline preflight receipt | `7dafba4bd8bb168e713b4e79e2434f9164af59bc8f6dc1060230330a346d6e91` |
| Task A prompt | `2b21b79deef1a017422e0a27ee142061a051eb1157094774a3515743c6432917` |
| Task B prompt | `38a7456c67ab84903aafb3df2d918f249db8ea5a4976c61e28617616ac858085` |
| Master inventory | `89868b6bff8d05417462723e1c562be18a74c019291c19f67207394f48b6504a` |
| Quarantined scout manifest | `54c4dbd7d075159b6a1405bc2f14b87f06f2f5de145432a37a4379c61211fa51` |
| Quarantined scout audit | `fd7faf5086590e1f96225cd95a529375cc42015de740ae0e96c66ac254d68f84` |

## Local preflight and later launch

Run from the Archive Suite checkout.

```bash
pack_root='/Volumes/Archive Test/ArchiveSuiteRehearsal-offload/W52.note-link-def-1b-pack'
colab_dir='ArchiveProcessor/scripts/segbench/colab'
smoke='w52-1b-0-definition-smoke'
python3 -B "$colab_dir/note_def_pack.py" preflight "$pack_root/packs/$smoke"
```

The commands below document the smoke launch and resume procedure. The first slice has completed and its downloaded receipt is above. The smoke command sets a 30-minute remote execution bound and checks for a checkpoint at an optimizer boundary after 1,100 seconds of trainer time.

```bash
# First synthetic rehearsal slice.
TMPDIR="$pack_root/tmp" python3 -B "$colab_dir/colab_cli_run.py" run "$smoke" \
  --dest "$pack_root" --gpu L4 --no-high-mem --no-release --include-resume \
  --max-wall-s 1800 --env W52_MAX_SLICE_SECONDS=1100

# Resume a downloaded checkpoint with the same pack and schedule.
TMPDIR="$pack_root/tmp" python3 -B "$colab_dir/colab_cli_run.py" run "$smoke" \
  --dest "$pack_root" --gpu L4 --no-high-mem --no-release --include-resume --upload-results \
  --max-wall-s 1800 --env W52_MAX_SLICE_SECONDS=1100
```

Build the archival dry run from a pixel-reviewed intake of 20 train and 8 validation crops, including six and two hard negatives, respectively. Include a positive validation crop whose printed content was also checked for the Task A empty control. The builder verifies the source and reserved fingerprints and makes two fixed translations for each of six positive training crops. This mode passed the offline fixture and remote staging preflight. Its first run on archival images awaits reviewed intake.

```bash
python3 -B "$colab_dir/note_def_pack.py" build --mode archival-dry-run --seed 42 \
  --root "$pack_root" --intake "$pack_root/reviewed-archival-dry-run"
```

After the archival dry run passes and the firewall admits the reviewed full intake, build and launch the standalone seed 42 pack with the commands below. Each reviewed intake supplies `train.jsonl`, `val.jsonl`, `images/`, `source-registry.json`, and `reserved.json`. The standalone builder requires 2,000–2,500 training crops, 250–275 validation crops, roughly 30% hard negatives in each split, and nonzero pixel coverage in each required pool. Reprice the slice against the 12.00 CU standalone cap before launching.

```bash
python3 -B "$colab_dir/note_def_pack.py" build --mode standalone --seed 42 \
  --root "$pack_root" --intake "$pack_root/reviewed-intake"
TMPDIR="$pack_root/tmp" python3 -B "$colab_dir/colab_cli_run.py" run w52-1b-1-definition-seed-42 \
  --dest "$pack_root" --gpu L4 --no-high-mem --no-release --include-resume \
  --max-wall-s 5400 --env W52_MAX_SLICE_SECONDS=4200
```

Preserve future adapter, processor files, recipe, checkpoints and receipts on Archive Test (CrashPlan) and private Google Drive. Verify both copies and an empty-cache restoration before archival closure.

**Verification.** The staged pack passed checkout-driven and self-contained offline preflight. The cached pinned Qwen processor encoded six sample inputs on CPU using the local Transformers 5.22.1 environment. Both prompts produced identical image grids on each sample and distinct token sequences. The original local Python suite ran 76 checks with one dependency-based skip. The receipt follow-up passed all 43 offline Colab tests and all 15 preflight tests. The preflight suite ran in the installed Torch and PEFT environment so the numerical adapter check executed.

## Measurement card

- **Truth.** The generated glyphs, boxes, hard-negative images and pixel translations are defined by the frozen smoke fixture. Archival candidate hints come from page geometry and embedded PDF text. First-line truth requires independent review of the raster crops.
- **Selection.** The smoke fixture froze before training. Its 12 shifted images derive from six training images. The eight validation images are separately generated, with six reused under the Task A prompt.
- **Comparison.** Torch used the pinned checkpoint and processor for both tasks. Same-image grid equality was verified on all six controls. MLX and matcher parity remain open.
- **Noise.** Counts use all 8 validation images, 12 shifted views and 6 prompt pairs. No repeat run or interval was measured.
- **Scope.** The run exercises the trainer, artifacts and diagnostic scoring. Archival accuracy, production link recovery and the standalone promotion bars remain unmeasured.
