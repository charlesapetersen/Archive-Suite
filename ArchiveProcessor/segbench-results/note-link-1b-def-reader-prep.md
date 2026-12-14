# Priority 1B definition reader · local preparation

**Trigger confirmed.** The frozen 44-crop diagnostic recovered 37 additional exact clicks under the definition oracle (19/95 → 56/95, zero wrong). The three requested readers topped out at 17/95 grounded starts. [Trigger record](note-link-6plus1-eval.md#gate-record) and [Dec 27 plan §4](../../execution-plans/colab-dec27-finetune-plan.md#4-priority-1b-conditional-multi-task-note-definition-reader-lora-cap-450-cu).

**Local result.** The synthetic L4 rehearsal passed offline preflight. The archival dataset remains **UNVERIFIED**, with zero admitted rows. The archival 1B-0 and standalone 1B-1 packs await independently reviewed first-line labels, complete historical validation coverage, and the sealed v3 shelf. No Colab calls, CU, Mac heavy lock, or weights were used in this prep.

## Pack and audit

Private staging root is `/Volumes/Archive Test/ArchiveSuiteRehearsal-offload/W52.note-link-def-1b-pack/`. The `packs/w52-1b-0-definition-smoke/` pack contains 630,549 bytes and 40 unique generated images. Section 4.2 pins `Qwen/Qwen3-VL-4B-Instruct@ebb281ec70b05090aa6165b016eac8ec08e71b17`. The recipe uses BF16 on L4, seed 42, rank 16, 16-pixel patches, 3,136–500,192 image pixels, and normalized integer xyxy. Training masks the prompt from the loss. Resumable checkpoints carry PEFT weights, optimizer, scheduler, random state, and data identity. MLX conversion synchronizes the standalone and nested image-processor settings.

| Generated split | Crops | Starts | Hard negatives |
|---|---:|---:|---:|
| Train | 20 | 14 | 6 |
| Validation | 8 | 6 | 2 |
| Translated views of six train crops | 12 | 12 | 0 |

The validation set contains six identical-image controls with separate Task A and Task B answer contracts. The offline fixture checks both expected answers and all 12 crop translations. Torch generation, MLX generation, and matcher parity for a trained adapter remain unmeasured.

The archival scout retained seven quarantined crops from five source-verified works, with one visually boxed start and six hard negatives. It checked 25 nonempty work pools and performed **7,322** pixel comparisons using byte SHA-256, decoded-RGB SHA-256, and dHash distance ≤6. The comparisons covered the 44 diagnostic crops, 72 frozen 1A-0 validation crops, the 400-crop 1A-1 validation checkpoint, 70 recovered historical v2 validation crops, and the 6+1 endnote source exports, including the live additions. They found zero pixel collisions within the covered exports. Each of the seven crops had a work-family match in the earlier teacher pilots. All seven stay outside the pack. The frozen 177-strip historical v2 validation export is incomplete and the sealed v3 shelf contains zero registered works. The audit therefore cannot establish zero leak for a real dataset.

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

The following commands are staged for a later authorized L4 slice. Reserve against the plan’s ceiling rate of 3.00 CU/hour, including setup, upload, result transfer and teardown. The smoke command sets a 30-minute remote execution bound and checks for a checkpoint at an optimizer boundary after 1,100 seconds of trainer time. Charge smoke and any resumption to the 4.00 CU 1B-0 ceiling within the total 45.00 CU cap. Forecast each resumption from measured slice costs before dispatch.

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

After the real dry run passes and the firewall admits the reviewed intake, build and launch the standalone seed 42 pack with the commands below. The reviewed intake supplies `train.jsonl`, `val.jsonl`, `images/`, `source-registry.json`, and `reserved.json`. The builder requires 2,000–2,500 training crops, 250–275 validation crops, roughly 30% hard negatives in each split, and nonzero pixel coverage in each required pool. The synthetic run cannot substitute for the real dry-run and parity receipts. Reprice the slice against the 12.00 CU standalone cap before launching.

```bash
python3 -B "$colab_dir/note_def_pack.py" build --mode standalone --seed 42 \
  --root "$pack_root" --intake "$pack_root/reviewed-intake"
TMPDIR="$pack_root/tmp" python3 -B "$colab_dir/colab_cli_run.py" run w52-1b-1-definition-seed-42 \
  --dest "$pack_root" --gpu L4 --no-high-mem --no-release --include-resume \
  --max-wall-s 5400 --env W52_MAX_SLICE_SECONDS=4200
```

Preserve future adapter, processor files, recipe, checkpoints and receipts on Archive Test (CrashPlan) and private Google Drive. Verify both copies and an empty-cache restoration before archival closure.

**Verification.** The staged pack passed checkout-driven and self-contained offline preflight. The cached pinned Qwen processor encoded six sample inputs on CPU using the local Transformers 5.22.1 environment. Both prompts produced identical image grids on each sample and distinct token sequences. The local Python suite ran 76 checks with one dependency-based skip. `lint-known-issues.sh` passed.
