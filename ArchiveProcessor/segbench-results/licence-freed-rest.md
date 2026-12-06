# W46.licence-freed-rest — LayoutLMv3, restoration, and the remaining candidates

Keep PP-DocLayoutV3 for newspaper layout and the current whole-page routes elsewhere. LayoutLMv3 found
fewer regions on archival pages and often missed all readable regions. On newspaper scans its boxes
covered more ink, largely by spanning most of the page. A replay with the same cached Vision lines
showed how much coverage could be recovered through the existing outside-region fallback.

## LayoutLMv3-PubLayNet against PP-DocLayoutV3

The supplied Colab T4 run used the [published LayoutLMv3-base PubLayNet Cascade R-CNN checkpoint](https://huggingface.co/HYPJUDY/layoutlmv3-base-finetuned-publaynet)
with detectron2 at confidence 0.20. PP-DocLayoutV3 used the Mac MLX port's existing 1,024 px and 0.50
settings. The saved Colab detections join one-to-one with the manifest and PP by page ID and dimensions.

The Colab JPEGs were re-encoded from the same pages as the cached PP run. Both sets of boxes were scored on
the exact Colab JPEGs. Using the original PP JPEGs for scoring moved every reported ink-coverage gap by
less than 0.06 percentage points. This checks scoring sensitivity to JPEG encoding. A fresh PP inference
run would be needed to isolate the effect of encoding on the detector itself. The local job stayed behind
other bench work, so this closeout uses the saved PP output.

The [result JSON](licence-freed-rest.json) contains per-page metrics, paired estimates and input hashes.
Replay with `scripts/segbench/licence_rest_score.py --images <extracted lp directory> --image-pack <lp114.tar>
--pp <layout-photo/regions/pp.json> --out <result.json>`. The script also reuses the private Vision line
files in `layout-order/vision` and `enh-dewarp/lines-27.2/raw`. `layout_photo.page_measures` counts the share of dark
pixels inside the union of retained boxes, with the same picture-label exclusions and suppression of
nested boxes. Each page counts equally. The agreement-only pages are scored for ink and shown apart.

| Pages | n | LayoutLMv3 ink | PP ink | Δ points [95% interval] | No crop, LayoutLMv3 / PP | Crops/page, LayoutLMv3 / PP |
|---|---:|---:|---:|---:|---:|---:|
| all | 114 | 48.3% | 66.5% | −18.2 [−25.3, −11.0] | 30 / 1 | 2.6 / 15.7 |
| L9 | 15 | 96.6% | 69.5% | +27.2 [+12.2, +45.1] | 0 / 0 | 3.9 / 64.2 |
| the 96 | 96 | 42.2% | 66.3% | −24.1 [−31.2, −17.1] | 27 / 1 | 2.5 / 8.6 |
| agreement-only | 3 | 0.0% | 56.9% | −56.9 [−86.8, −16.9] | 3 / 0 | 0.0 / 1.7 |
| handwritten | 16 | 20.9% | 58.2% | −37.3 [−57.6, −15.8] | 10 / 1 | 0.4 / 4.6 |
| clippings | 13 | 51.6% | 71.2% | −19.6 [−40.0, +2.3] | 2 / 0 | 2.9 / 12.8 |
| tables | 12 | 43.2% | 53.3% | −10.1 [−16.0, −4.4] | 3 / 0 | 2.5 / 9.2 |

On the 96, retained Vision words scored **53.8% vs 81.9%** order-free F1, −28.1 [−35.4, −21.1] points.
LayoutLMv3 accepted 2,690 cached lines and PP accepted 4,061. Word F1 rewards keeping correct words and
penalizes extra words.

**Why the newspaper result differs.** On 14 of 15 L9 scans, LayoutLMv3's largest retained box holds over
half the page area. Its median largest box covers 74%, compared with 3.8% for PP. Fewer boxes in this case often means sending
several columns in one image. An image that includes the ink can still jumble columns or overwhelm a
reader's output limit. Earlier matched crop tests show that reading broad images of these newspapers can
be costly in lost text. [Newspaper partition measurements](layout-partition-fix.md).

**Cheap combination on L9.** In the saved layout-order run, each Vision line has a box and recognized
text. Each detector gets credit for a line if at least half of its box lies in a retained region. For the
combination, the PP subset gains every extra line inside a LayoutLMv3 region, once. The last row uses
all cached Vision lines, representing the coverage available to the existing PP outside-region fill.

| L9 line set, 15 pages | Vision lines kept | Mean order-free word F1 | Δ vs PP [95% interval] |
|---|---:|---:|---:|
| LayoutLMv3 | 8,081 | 62.1% | +2.3 [+1.4, +3.3] |
| PP-DocLayoutV3 | 7,628 | 59.8% | — |
| PP plus LayoutLMv3 outside lines | 8,124 | 62.3% | +2.5 [+1.6, +3.4] |
| All cached Vision lines | 8,135 | 62.4% | +2.5 [+1.6, +3.5] |

The combination captures more of Vision's reading than PP boxes alone. Nearly all that gain is available
from the same whole-page Vision lines without a second detector. The app's fixed newspaper partition
already retains those outside lines as small crops for the main reader. Crop counts give the number of
requests if each region is read once. Latency and recognition
of the much larger LayoutLMv3 crops were unmeasured. The photographed-newspaper comparison stays with
`W46.layout-photo-newspapers`.

## Restoration before OCR

The December 4 cache contains DE-GAN binarization weights and all 96 transformed images. It also holds
the DocEnTr DIBCO 2018 Base checkpoint and 41 transformed images from the start of the same panel.
All cached images match their raw counterparts' dimensions. These are image-generation results. The
cache has no matched OCR readings of the restored images, and the planned quick local Vision check
stayed behind other work in the shared machine queue. This item closes the restoration screen on the
existing OCR evidence. In the prior matched 96-page comparison, SBB binarization cost Vision 5.3 NES
points (95% interval −7.5 to −2.8) and the enhancement arms gave no case for a default treatment.
That evidence also supplies the reason to skip a new small-reader run for this pick. An individual restorer's
OCR accuracy would require a matched read against raw. [Prior OCR-input comparison](enh-ocr-input.md).

## Other candidates

| Candidate | Evidence and disposition |
|---|---|
| HunyuanOCR-1.5 | **Retired by the owner on 2026-12-06.** On the owner 96 it scored 0.853 strict NES, −0.038 against LightOnOCR-3 4B 8-bit (paired 95% interval −0.072 to −0.009). The owner reported that the subsequent bf16 greedy attempt on Colab L4 averaged about 58.5 s/page and reached the 12-hour session cap after processing at least 650 of 895 pages. The local JSONL receipt is empty. The public attempt supplies throughput evidence only. This item closes that half under the retirement decision. [Owner-panel results](licence-freed-sweep.md#mac-readers-hunyuanocr-15-and-fastvlm). |
| DocDiff | The cache has the authors' general `init.pth` and `denoiser.pth` plus the two seal checkpoints. There are zero restored pages. The default author path uses CUDA for diffusion and 100 steps. Earlier local-input enhancement comparisons, including the two-seed ResShift and NAF-DPM tests on hard pages, gave no lift worth a new accelerator run for this decision. DocDiff remains unmeasured here. [Authors' implementation](https://github.com/Royalvice/DocDiff), [prior restoration measurements](enh-ocr-input.md). |
| BLN600 | The prior seeded 40-excerpt Apple Vision result is 0.947 NES (95% interval 0.929–0.962). No new BLN600 reads or dataset files turned up in the item cache. The processing review already has a multi-reader BLN600 comparison, and these excerpts cannot test whole-page newspaper layout or reading order. This sweep presented no newspaper reader decision that required a repeat. [Saved pilot](licence-sweep-bln600.json), [OCR evidence review](../../execution-plans/processing-review/C-ocr.md). |
| tech4humans YOLOv8s signature detector | The AGPL-3.0 weights remain gated behind the account holder's acceptance. The named model remains unmeasured. The authors' separate Conditional DETR detected 2/45 marks at IoU ≥ 0.5 versus 6/45 for YOLO11m (reported Fisher p = 0.27). Only four marks were signatures or initials, limiting what this panel can settle. The detector stays off the active queue. [Hugging Face access terms](https://huggingface.co/tech4humans/yolov8s-signature-detector), [stand-in result](licence-freed-sweep.md#signature-detection-the-tech4humans-detector). |
| DocTr++ | The author's repository instructs users to supply the pretrained model. The `model_pretrained` directory and releases still provide no `DocTrP.pth`. The existing `dewarp_extra_arms.py` wrapper remains untested. A local comparison depends on an author release of those weights. [Pretrained-model directory](https://github.com/fh2019ustc/DocTr-Plus/tree/master/model_pretrained), [release request](https://github.com/fh2019ustc/DocTr-Plus/issues/22). |

## Measurement card

- **Truth.** Ink coverage uses the page image itself and includes illustrations, noise and other dark marks.
  There is no human region annotation. The line replay compares cached Apple Vision words to NewsBench
  volunteer transcriptions and the current owner-panel reference. Vision supplies both detectors' text and
  therefore limits attainable recall. The owner reference was drafted by Opus and Gemini, reconciled
  with the owner, and updated with the 5 December corrections. The owner made no
  new reference judgments for this item. [Owner reference](ocr-96-rescore-truth-fixes.md).
- **Selection.** Layout uses the 15 frozen L9 scans, all 96 owner truth pages and the three separately
  reported agreement-only pages. The original panel draw replaced pages where Vision 26.6 read fewer
  than 20 words, so the owner panel underrepresents pages that Vision reads very poorly. No detector
  output and no ABBYY reading selected any page for this item.
- **Comparison.** Both detectors used their existing thresholds and resize settings. The same pixel mask
  and picture-label rules apply to both. Each word comparison reuses one frozen set of Vision lines across
  arms. L9 is the layout subset of the 895. HunyuanOCR-1.5's full public OCR comparison ended with the
  owner's retirement decision.
- **Noise.** Differences use the existing 10,000-draw paired page bootstrap with 95% intervals. L9 and the
  smaller owner subgroups describe their samples. The saved LayoutLMv3 run has no measured detector-rerun
  floor. The historical 0.49 NES-point OCR floor comes from Gemini and Qwen, on a different metric.
- **Scope.** The detector results measure crop coverage and the word content of reused Vision lines. They
  do not measure crop OCR accuracy, reading order, end-to-end latency or reliability on photographed
  newspapers. DE-GAN, DocEnTr and DocDiff have no new OCR accuracy result. This closeout used cached
  benchmark material and spent $0.
