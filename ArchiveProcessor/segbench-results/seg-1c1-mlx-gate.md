# Priority 1C-1 Arm A Mac gate and sealed replay

2026-12-16 PT · W52.seg-1c1-mlx-convert-and-gate

**Keep shipped-c1 as the Local Segmenter default.** The two-run gate failed, and seed 47 placed 81.61% of
eligible sealed-shelf pages in their exact documents, 10.92 percentage points below shipped-c1's 92.53%.
Seed 47 would have flagged 47.22 fewer gaps per 100 pages for review. It introduced four false splits and
regressed on both non-periodical boxes. The seed 47 of this report is Arm A seed 47 (adapter `19be4488…`,
bundle `c157d0a4…`), a 1C-1 continuation; it is not the `seed-47` c3 challenger (`c1a8e5ad…312ef9`) of
[seg-general-eval-ship.md](seg-general-eval-ship.md), which scored 86.78% with one false split on the same 174
pages and is the arm of `W46.seg-seed47-ab-owner-collections` (measurement review pass 24, finding 12).

## Training, conversion, and development

The frozen Arm A inputs are `79076de56623ec89c17149f7793931d8fab54451005e4dac50665b3bba6a1e87`.
Seed 41 and seed 47 each completed 1,000 windows and 125 optimizer steps on the pinned Qwen3.5-2B revision
`15852e8c16360a2fea060d615a32b45270f8a8fc`. Both complete training result directories, including the adapters,
matched the copies in `~/Models/archive-suite/` and `/Volumes/Archive Test/ArchiveSuiteRehearsal-offload/` byte
for byte. No additional Colab training slice was required.

The frozen runner merged both adapters in FP32, reloaded each merged model and processor with an empty
Hugging Face cache, and verified its file inventory. Conversion used the `train_seg.py` MLX conversion function
under the Mac heavy lock. Both output configs declare 8-bit language-model quantization. The converter
reported 12.450 effective bits per weight for the whole bundle, including tensors kept at higher precision.

| Seed | Adapter SHA-256 | Initial MLX bundle digest |
| --- | --- | --- |
| 41 | `fe96dd05616fa79c8fa632a0eed01fd0e0bbbf92bea4a06569e9bb5525bfed7e` | `64abaaf54d02c1a9283b14924016fd17ecef2911d5c136b7419bc00920e17903` |
| 47 | `19be4488ff2177c831b2910b68998a95ab368b7106e37f2b2c2712c014b936d9` | `8d2ac07130eaaa933215632d4c07edbb70a462e83f56765a26f0cfe387824209` |

Seed 41's first 12 development windows parsed and reached **6.82 GiB** with the FP32 conversion.
We stopped that diagnostic and reconverted both FP32 parents with 8-bit quantization and BF16 for the remaining
tensors, matching the shipped precision. MLX 0.32.3 and mlx-vlm 0.7.4 report 9.625 effective bits per weight.
The corrected bundles have digests `e4c131b71bc57beeb64dffc1b76c5ff2381d3669cc1c984c4de998067a406fae`
(41) and `c157d0a432a87a854b3bf9dd4252d3acc1216673bc1335b4e4cd94c818d1ceff` (47).
Both archives passed SHA-256 read-back under `~/Models/archive-suite/` and
`/Volumes/Archive Test/ModelArchive-202612/`. The merged parents and initial conversions are in
`seg-1c1-arm-a-mlx8`. The corrected inference bundles are in `seg-1c1-arm-a-mlx8-bf16`.
Two bounded Colab CPU preflights ended with zero active sessions and the account balance remained 396.82 CU.
Colab could not access the writable private Drive root. The owner waived the Drive copy on 2026-12-16.

Private scratch is `~/Library/Caches/ArchiveSuiteRehearsal/W52.seg-1c1-mlx-convert-and-gate_NoBackup/`.
The development and sealed replay inputs were staged in separate directories. The original historical
reference and baseline receipts remain in the frozen W46 panel. All 261 Lincoln source image hashes
matched the committed anchor manifest. The restored historical Lincoln pack has 88 windows and covers
every anchor gap. The matched gate uses the 44 archived windows selected to cover all 260 gaps, by
choosing the window that extends furthest past the first uncovered gap. The held-out side uses 55 windows
from the 100-window frozen Arm A validation split, chosen by round-robin across its 15 frozen box IDs
until at least 267 unique gaps were covered. The resulting 310 known gaps include 97 starts. Its labels
are frozen tag and teacher agreements. The check has no independent owner rulings on those validation gaps.
Those labels are teacher-derived (Qwen3.5 27B, the teacher shipped-c1 learned from; `seg-general-data.md`
line 56) and shared with the shipped model's training, so shipped-c1's held-out gap accuracy measures
agreement with its own teacher and the seeds' deficits are departures from it; the Lincoln anchor below is the
independent evidence (measurement review pass 24, finding 13).

| Gate input | SHA-256 |
| --- | --- |
| Lincoln request roster | `e8a07413fec3db612454f239d3fc1785ce195bebc9c6693cd29fc5f9ce8d923d` |
| Validation request roster | `a07bf79ce441c7807d11550fa43706d20871e8f24e8c173a4fcca4e027071dd3` |
| Validation labels | `f4c4d5edf858a9a5625e169c0fec6c3a1d13f8cc1142f33875157a3fd61fea18` |

The locked development run scored both corrected seeds on box-04 and box-05 with c1 prompts. It fitted
the confidence cut on each development box in turn, checked it against the other, and froze the cut
from both development boxes for the selected seed. The selection rule considered the Mac memory limit,
the number of development holdouts at 99% exactness, checks per 100 pages, and raw development exactness
in that order. The test shelf stayed separate throughout selection.

Both development runs parsed all 50 windows, with all 284 decision token pairs recovered per seed.
The token IDs are 902 (new) and 9252 (continue). Both peaked at 4.37 GiB and neither run increased Mac swap use.
The mean window times were 16.50 seconds (41) and 16.49 seconds (47). Each seed met the 99% after-review target
on one of the two leave-one-out development folds.

| Seed | LOO checks per 100 pages | Raw development exact grouping | Frozen disagreement cut |
| --- | ---: | ---: | ---: |
| 41 | 11.11 | 67.74% | 0.985936372957 |
| 47 | 9.72 | 26.88% | 0.946596670201 |

The stated rule selected seed 47 on simulated review load. Seed 41 had higher raw development exactness.
Calibration receipt SHA-256 is `f1277aaa14608aa38e47ace746776dfc0ef0ced0e4bdc8267ad4d48d3a67b170`.
The original frozen training pack was copied to `/Volumes/Archive Test/ModelArchive-202612/seg-1c1-arm-a-frozen-training-pack/`
and every file matched the original SHA-256 inventory. The input packs, development responses, calibration
receipt and replay scripts were also verified on Archive Test under `seg-1c1-arm-a-gate-inputs-and-dev`.

## Two-run gate

`train_seg.py check` recorded two independently trained and scored runs and returned `gate.passed: false`.
All arms answered all 310 held-out validation gaps. Seed 41 missed six Lincoln gaps after one unparseable
window and therefore received no anchor score. Seed 47's complete anchor score trailed the shipped model by
19.52 percentage points, outside the 3.2-point limit. Both held-out intervals extend past the −3 point limit.

| Arm | Held-out gap accuracy | Paired change and 95% interval, points | Lincoln exact grouping |
| --- | ---: | ---: | ---: |
| shipped-c1 | 99.68% | — | 49.40% |
| Arm A seed 41 | 96.77% | −2.90 [−5.98, −0.71] | incomplete coverage |
| Arm A seed 47 | 95.16% | −4.52 [−8.30, −1.50] | 29.88% |

All three matched gate runs peaked at 4.316 GiB in MLX, with host swap occupancy lower after each run.
The gate receipt SHA-256 is `a513b98a2a0e8366ae6b5db09268a1026b370530215abc49494ee29b8cbe6c93`.

## Sealed box-01 through box-03 replay

Seed 47 used the frozen c1 prompt and the development-fitted 0.9465966702005062 decision-logit cut.
Shipped c1 used its archived confidence output and 0.995 cut. The sealed shelf has 216 photos, 212 resolved
gaps, and 174 eligible pages for exact grouping. A page counts as exact if its full document group is
correct. The replay uses the earlier benchmark's independent Codex and Gemini references.
[Frozen comparison](seg-general-eval-ship.md)

| Model | Raw exact grouping | Raw gap accuracy | Missed starts | False splits | Checks / 100 pages | After-review exact |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| shipped-c1 | 92.53% (161/174) | 98.11% | 4 | 0 | 64.35 | 100.00% |
| Arm A seed 47 | 81.61% (142/174) | 96.70% | 3 | 4 | 17.13 | 100.00% |

| Box | Material | Shipped raw exact | Seed 47 raw exact | Shipped checks / 100p | Seed 47 checks / 100p |
| --- | --- | ---: | ---: | ---: | ---: |
| box-01 | periodicals | 84.62% | 84.62% | 44.44 | 18.06 |
| box-02 | historical papers | 100.00% | 73.85% | 77.78 | 23.61 |
| box-03 | technical and business papers | 91.23% | 87.72% | 70.83 | 9.72 |

The review calculation estimates potential checks by assuming each flagged, resolved gap is corrected
perfectly. Both non-periodical boxes exceeded the permitted
1-point regression. The candidate cleared the 20-check savings and 99% after-review exactness targets.
All 75 windows parsed and all 426 decision token pairs were recovered. Seed 47 peaked at 4.29 GiB in MLX
and averaged 16.26 seconds per window. Host swap occupancy went from 3,632.06 to 3,560.06 MiB during the run.

Sealed aggregate SHA-256 is `bf1e55d6a66634111b7c70feb89131d0c9270c017a39c9ada279102400a78a61`.
The weight bundles, exact training pack, development inputs, and all scored receipts were verified on
Archive Test. The replay and gate evidence are in `ModelArchive-202612/seg-1c1-arm-a-sealed-replay/` and
`ModelArchive-202612/seg-1c1-arm-a-two-run-gate/`. The Models folder retains both candidate bundles and the
FP32 merged checkpoints for backup. Private source photos, text, labels, and individual responses stay
outside Git. Verified archive inventories allowed removal of the duplicate scratch builds and generated
thumbnails. The named scratch paths and lightweight receipts remain available for reproduction. The
frozen training pack, development and gate inputs, sealed replay and two-run receipts, and original W46
reference panel were copied to `~/Models/archive-suite/seg-1c1-arm-a-mlx8-bf16/pack/` and checksum-compared
against Archive Test. The source archives remain in `ModelArchive-202612/`, with the W46 panel under
`ArchiveSuiteRehearsal-offload/W46.seg-general-eval-ship/panel/`.
