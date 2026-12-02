# W46.seg-general-data — training windows from the existing gap judgments

The frozen W41 manifests contain 48,748 distinct gaps and 16,443 windows. The teacher marked 16,429 windows
successful. Across those windows there are **6,819 whole agreed windows**, **37,875 distinct agreed gaps** when
partial windows count, and **12,914 whole windows under start-trust**. The 14 failed windows account for the
difference from the counts over every window (6,823 and 12,926 whole windows). One successful reply fails the
current strict parser. Its targets can still be built from the frozen gap judgments, which include votes from
other covering windows, and the page kinds come from tags. Re-deriving the gap judgments with today's parser
reproduced every rule label. The parser's six vote-count and four probability differences are why the pack pins
the original manifest and uses its frozen probabilities. The historical [label audit](label-clean.md) estimated
5.3% noise among agreed labels and 9.5% under start-trust, with wide intervals.

The former holdout list names 22 collections. Twenty-one have frozen windows and all 21 contribute to both
expanded arms. One of those 21 contributes no wholly agreed window. The former holdout is now part of the
expanded training pool.

| Recipe after screening | Windows | Former holdout windows | Distinct labeled gaps | Labeled gap occurrences |
|---|---:|---:|---:|---:|
| `strict-old` · whole agreement, original training split | 5,851 | 0 | 21,359 | 34,485 |
| `strict-all` · whole agreement, expanded pool | 6,785 | 934 | 24,960 | 39,956 |
| `masked-all` · any agreement, expanded pool | 15,764 | 2,409 | 37,613 | 75,169 |
| `permissive-all` · whole start-trust, expanded pool | 12,822 | 1,820 | 41,719 | 75,889 |

Occurrences count gaps each time a sliding window covers them. The comparison keeps the W41 window size, stride,
image resize, and historical image-only choices. The former holdout had OCR in every window. The builder uses a
deterministic 30% image-only draw for those windows, shared across arms. All 11,379 OCR-bearing recipes rebuilt the
teacher's frozen prompt hash. The remaining 4,751 are image-only. Each reply uses the same JSON envelope, tagged page
kinds and frozen rule labels. Confidence is the averaged teacher vote for the selected decision with a floor of 0.5.
Cues are empty. These are training targets. In particular, the rebuilt strict baseline differs from the shipped
W41 2B, which learned from verbatim teacher replies.

## Leakage screen

The builder compared SHA-256 fingerprints for 48,692 training-source JPEG paths with the frozen owner photos and three
public manifests. It found 161 repeated byte groups within training, representing 166 extra source copies. These
within-training repeats are reported and remain in the recipe. The screen also compares normalized collection aliases.
Either match disqualifies the entire window, including pages that would only be context.

- Stanford Illustrated Review and SC0122 matched by collection and by all 347 evaluation JPEGs. The builder
  excludes their 118 windows. The shipped 2B was already trained on these collections. Use them only as
  candidate diagnostics with that provenance visible.
- Dean, Deaver and Herrnstein are development boxes. For the first matched screen use Stanton, RG 165 and Sasha
  from owner truth and CREST, Lincoln and Lincoln II from public truth. No training window matched the available
  provenance or exact byte fingerprints for those boxes. The screen detects identical files and known aliases.
  A scan re-encoded or cropped differently can pass it.
- Use the frozen label and unsure-gap handling for every comparison. Report false splits (a continuation
  called a start), missed starts, gaps answered and document-level exactness on the same pages for every model.
  Keep later genuinely unseen collections reserved separately.

Full counts and input fingerprints are in [seg-general-data.json](seg-general-data.json). That file carries aggregates
and digests. The private recipe uses existing local source references.

## Measurement card

- **Truth.** The targets for each gap between adjacent pages come from the frozen W41
  catalogue tags and Qwen3.5 27B teacher judgments. The agree rule keeps gaps where both
  sources agree. Start-trust also accepts confident teacher calls for new document
  starts under the frozen rule. The owner independently judged the historical blind
  audit sample. The recipe counts measure coverage of these rules. [Owner label audit](label-clean.md#measurement-card)
- **Selection.** The build uses the frozen 16,443 windows and 48,748 distinct gaps.
  An unsuccessful teacher window cannot enter a recipe. The strict recipes require
  agreement at every gap, while masked-all keeps agreed gaps in partially agreed
  windows. The expanded arms draw from the former holdout as training data. The
  leakage screen excluded 118 windows by exact JPEG hash or known collection alias,
  checking every page including context. Re-encoded or cropped copies and unknown
  aliases can escape that screen. [Leakage screen](#leakage-screen)
- **Comparison.** The four recipes share the frozen window geometry, image preparation
  and rules for constructing targets. Distinct gaps count once, while labeled
  occurrences count repeated exposure in overlapping windows. The recipe builder
  can reconstruct historical ABBYY-bearing prompts for provenance. The later
  training comparison used image-only inputs for the four candidate recipes and
  scored all candidates and the shipped 2B on the same six boxes.
  [Training comparison](seg-general-train.md)
- **Noise.** In the historical owner audit, 74 of 80 gaps had a clear ruling and
  49 of those carried an agree label. Estimated error among kept labels was 5.3%
  for agree (95% interval 0–12.4%) and 9.5% for start-trust (3.9–16.4%). The intervals
  come from a stratified bootstrap of those rulings. They describe historical label
  noise and leave uncertainty about each rebuilt recipe's error rate. The frozen
  recipe counts have no model rerun or paired accuracy estimate.
  [Audit sample and estimates](label-clean.md)
- **Scope.** This report establishes which training targets are available and which
  known overlaps were screened. Boundary accuracy, exact document grouping and
  uncertainty across the six evaluation boxes are measured in the separate
  [matched training screen](seg-general-train.md#matched-mac-screen).

## Reproduce and rehearse

Run locally from the suite root. Requires Python 3.11+ and the existing W41 cache, teacher ledger and frozen
benchmark manifests. The first command reads source JPEGs to fingerprint them and writes the manifest to a new
directory. Materialization verifies the manifest digest, every JPEG it emits and all included OCR prompts. All
selected arms share a single directory of resized images.

```sh
bench=ArchiveProcessor/scripts/segbench
python3 ops/autonomous/heavy-run.py run -- python3 "$bench/seg_general_data.py" build \
  --out /private/tmp/seg-general-manifest
python3 ops/autonomous/heavy-run.py run -- python3 "$bench/seg_general_data.py" materialize \
  --pack /private/tmp/seg-general-manifest --out /private/tmp/seg-general-training \
  --arm strict-old --arm strict-all --arm masked-all --arm permissive-all
```

With Pillow installed, use `--limit N` to stage the first N windows per arm in the deterministic shuffled order.
Each output arm is compatible with `institutional-compute/train_seg.py train --data DIR/ARM`. Pass
`--images DIR/images` when staging to a different path. Use the same Qwen3.5-2B revision, LoRA settings and
training budget across arms and record actual windows, supervised gaps, steps and wall time. Compare the strict
arms to isolate the effect of adding collections. Compare strict-all with masked-all and permissive-all to see
the effect of the label recipes, with training volume visible in the results.

The offline fixture staged the same seven synthetic images for the masked and permissive variants. The actual
cached Qwen processor preserved all seven images. The masked sequence used an ignored placeholder where the answer
was disputed, with the prompt and agreed targets preserved. A loss test matched full causal cross-entropy when
ignored positions split the reply into multiple spans. No model weights were trained during this item.

The private manifest remains at `~/Library/Caches/ArchiveSuiteRehearsal/W46.seg-general-data` for the training
item. The manifest and summary contain no rendered image copies. No new judgments or external data transfers
were needed.
