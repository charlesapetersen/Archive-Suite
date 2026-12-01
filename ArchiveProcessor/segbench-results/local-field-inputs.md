# Offline label and correspondence fields on an 18 GB Mac

W46.local-field-inputs · M3 Pro, 18 GiB unified memory · $0 in this item. Qwen3-VL 8B Instruct runs offline at MLX 4-bit, revision `defcdea7cc7a4b0858fea563cbbce171d328e457`. The older Colab 4-bit runs used AWQ. The report contains counts only.

## Box, folder and collection numbers

On the raw 134 graded container cells, both 8B 4-bit variants got 112 right, including 38 correct blanks. Apple Vision plus the parser got 103 right, including the same 38 blanks. Folder photos also contribute to this raw count. Processor records a box number from a box marker.

On the 67 eligible box markers, the parser found 47 of 64 written numbers, gave one wrong number and left 19 blanks. The Mac fallback supplied four numbers matching the stored reference and abstained 15 times. Colab AWQ supplied five matches and abstained 14 times. Neither run disagreed with a stored number or filled a stored reference blank. AWQ repeats the test with another quantization of the same Qwen3-VL 8B model.

### Box recovery by reference source

Prompt-example cells are shown separately under the original label scorer's drafter rule. Qwen3-VL 8B helped draft the reader consensus. The ten example cells include seven consensus cells and three owner checks. The parser already answered all three owner-checked examples. The table counts correct blanks in the parser and combined totals. All fill columns describe new proposals on parser blanks.

| Reference | Markers | Reference blanks | Parser right | Parser blanks | Mac combined right | Mac matches | Mac wrong fills | Mac abstentions | AWQ combined right | AWQ matches | AWQ wrong fills | AWQ abstentions |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Owner-checked, outside prompt examples | 16 | 1 | 7 | 9 | 8 | 1 | 0 | 8 | 9 | 2 | 0 | 7 |
| Reader consensus, outside prompt examples | 41 | 2 | 35 | 8 | 37 | 2 | 0 | 6 | 37 | 2 | 0 | 6 |
| Prompt examples | 10 | 0 | 8 | 2 | 9 | 1 | 0 | 1 | 9 | 1 | 0 | 1 |
| Rule-derived | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |

On the owner-checked subset, the Mac added one match on 16 markers (+6.25 percentage points), with one proposal among nine parser blanks. The Wilson 95% precision interval for that single verified proposal is 20.7% to 100%. AWQ added two matches on the same 16 markers (+12.5 points), with a 34.2% to 100% Wilson interval for two proposals. These owner checks are concentrated on disagreements between the original readers. The former pooled gain of 6.0 points (paired 95% interval +1.5 to +11.9) and 51% to 100% precision interval describe agreement with the full stored reference, including the three consensus matches. Extending the fallback on the strength of those matches would require independent judgment.

The parser found 20 of 33 folder numbers on eligible markers with one fill on a blank. The Mac 8B found 15, made five wrong proposals for written numbers and filled four blanks. For collection numbers on box markers, raw in-process Gemma 3 12B found 33 of 45 written numbers with one wrong and one fill on 22 blanks. The Mac 8B found 26 with nine wrong and one fill on the same blanks. The Colab 9B filled ten blank collection cells in all and eight on the eligible box markers. Use the parser for folder numbers and the existing Gemma with parser fallback for collection numbers.

For runs using the app-managed Qwen3-VL 8B, Process Files and Live Capture at Finish can recover an explicit Box or Carton number where the parser left none. The two passes release Gemma before loading Qwen, and a detected separate Gemma server keeps the additional pass off. The number carries the Qwen reader in its provenance. The scratch app checks cover both paths, the parser's precedence and a number set by the operator.

## Choosing the correspondence input

- The photo route reached 0.769 F1 for sender, compared with 0.574 on 3,000-character OCR. The paired difference was +0.195 (95% +0.079 to +0.317).
- The photo route reached 0.798 F1 for recipient, compared with 0.743 on 3,000-character OCR. The paired difference was +0.055 (95% -0.001 to +0.122).
- The photo route reached 0.425 F1 for sending place, compared with 0.556 on 3,000-character OCR. The paired difference was -0.131 (95% -0.251 to -0.009).
- Sending place scored by city was 0.726 on photos and 0.691 on OCR.
- On typed and printed letters where the text route abstained on sender, the photo pass supplied 2 correct and 1 wrong names in 9 gradeable cases. The photo prompt supplied no quotes. The shipped correspondence call uses text so its evidence check can ground quotes in the excerpt.

The longer window raised sender F1 from 0.329 to 0.553 on the long letters. Correct names rose from 13 to 26, wrong names from 18 to 20, and missed names fell from 35 to 22. The paired gain was +0.224 (95% +0.084 to +0.347) across 46 graded sender fields, and +0.171 (+0.038 to +0.316) on the 39 typed or printed documents. Recipient and sending-place intervals included zero.

The two windows were compared on saved Vision text, a proxy for text produced by a model. The app uses the wider window on the managed 8B when a model read the text and the sender is eligible. Seven reference sender quotes appeared between characters 3,001 and 8,000, 13 in the first 3,000 and three nowhere in the cached OCR. Another 25 reference senders had no reference quote to check.

Every supplied quote in the 3,000-character replies matched the excerpt, including four near matches within the two-edit allowance. The longer window returned one place quote absent from the full OCR. The app marks a name inferred when its quote fails the excerpt check. A source quote establishes the words. A quoted name can still have the wrong role.

## Eligible label fields

| Reader | Field | Correct / written | Wrong when written | Missed when written | Filled when blank / blank | Abstained |
| --- | --- | --- | --- | --- | --- | --- |
| Apple Vision + parser | Box / carton number | 47/64 | 1 | 16 | 0/3 | 19 |
| Apple Vision + parser | Folder number | 20/33 | 0 | 13 | 1/34 | 46 |
| Apple Vision + parser | Collection number | 18/45 | 0 | 27 | 0/22 | 49 |
| Mac Gemma 3 12B MLX, raw reply | Box / carton number | 56/64 | 5 | 3 | 0/3 | 6 |
| Mac Gemma 3 12B MLX, raw reply | Folder number | 17/33 | 5 | 11 | 1/34 | 44 |
| Mac Gemma 3 12B MLX, raw reply | Collection number | 33/45 | 1 | 11 | 1/22 | 32 |
| Mac Qwen3-VL 8B MLX 4-bit | Box / carton number | 58/64 | 2 | 4 | 0/3 | 7 |
| Mac Qwen3-VL 8B MLX 4-bit | Folder number | 15/33 | 5 | 13 | 4/34 | 43 |
| Mac Qwen3-VL 8B MLX 4-bit | Collection number | 26/45 | 9 | 10 | 1/22 | 31 |
| Mac Qwen3-VL 8B MLX 4-bit parser-first fallback | Box / carton number | 51/64 | 1 | 12 | 0/3 | 15 |
| Colab Qwen3-VL 8B AWQ 4-bit | Box / carton number | 58/64 | 2 | 4 | 0/3 | 7 |
| Colab Qwen3-VL 8B AWQ 4-bit | Folder number | 17/33 | 3 | 13 | 3/34 | 44 |
| Colab Qwen3-VL 8B AWQ 4-bit | Collection number | 28/45 | 8 | 9 | 0/22 | 31 |
| Colab Qwen3-VL 8B AWQ 4-bit parser-first fallback | Box / carton number | 52/64 | 1 | 11 | 0/3 | 14 |
| Colab Qwen3.5 9B AWQ 4-bit | Box / carton number | 60/64 | 1 | 3 | 2/3 | 4 |
| Colab Qwen3.5 9B AWQ 4-bit | Folder number | 21/33 | 5 | 7 | 3/34 | 38 |
| Colab Qwen3.5 9B AWQ 4-bit | Collection number | 37/45 | 6 | 2 | 8/22 | 16 |
| Colab Qwen3.5 4B BF16 | Box / carton number | 56/64 | 4 | 4 | 2/3 | 5 |
| Colab Qwen3.5 4B BF16 | Folder number | 17/33 | 6 | 10 | 4/34 | 40 |
| Colab Qwen3.5 4B BF16 | Collection number | 36/45 | 7 | 2 | 11/22 | 13 |
| Colab Gemma 4 E4B | Box / carton number | 44/64 | 3 | 17 | 0/3 | 20 |
| Colab Gemma 4 E4B | Folder number | 10/33 | 1 | 22 | 0/34 | 56 |
| Colab Gemma 4 E4B | Collection number | 5/45 | 0 | 40 | 0/22 | 62 |
| Colab NuExtract 2B BF16 | Box / carton number | 4/64 | 0 | 60 | 0/3 | 63 |
| Colab NuExtract 2B BF16 | Folder number | 12/33 | 3 | 18 | 0/34 | 52 |
| Colab NuExtract 2B BF16 | Collection number | 28/45 | 6 | 11 | 4/22 | 29 |
| Colab LiquidAI 1.6B BF16 | Box / carton number | 29/64 | 23 | 12 | 2/3 | 13 |
| Colab LiquidAI 1.6B BF16 | Folder number | 4/33 | 15 | 14 | 23/34 | 25 |
| Colab LiquidAI 1.6B BF16 | Collection number | 0/45 | 0 | 45 | 0/22 | 67 |

## Correspondence fields

| Reader and input | Documents | Field | Correct | Wrong | Missed | Abstained | Precision | F1 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Mac Qwen3-VL 8B MLX 4-bit / photos | 136 | Sender | 103 | 30 | 32 | 16 | 77.4% | 76.9% |
| Mac Qwen3-VL 8B MLX 4-bit / photos | 137 | Recipient | 132 | 28 | 39 | 13 | 82.5% | 79.8% |
| Mac Qwen3-VL 8B MLX 4-bit / photos | 138 | Sending place | 31 | 43 | 41 | 64 | 41.9% | 42.5% |
| Mac Qwen3-VL 8B MLX 4-bit / OCR, 3,000 characters | 136 | Sender | 70 | 39 | 65 | 29 | 64.2% | 57.4% |
| Mac Qwen3-VL 8B MLX 4-bit / OCR, 3,000 characters | 137 | Recipient | 120 | 32 | 51 | 17 | 78.9% | 74.3% |
| Mac Qwen3-VL 8B MLX 4-bit / OCR, 3,000 characters | 138 | Sending place | 45 | 45 | 27 | 48 | 50.0% | 55.6% |
| Mac Qwen3-VL 8B MLX 4-bit / OCR, 8,000 characters on long letters | 46 | Sender | 26 | 20 | 22 | 5 | 56.5% | 55.3% |
| Mac Qwen3-VL 8B MLX 4-bit / OCR, 8,000 characters on long letters | 48 | Recipient | 32 | 18 | 20 | 6 | 64.0% | 62.7% |
| Mac Qwen3-VL 8B MLX 4-bit / OCR, 8,000 characters on long letters | 48 | Sending place | 17 | 19 | 2 | 12 | 47.2% | 61.8% |
| Mac Qwen3-VL 8B MLX 4-bit / OCR, 3,000 characters on long letters | 46 | Sender | 13 | 18 | 35 | 15 | 41.9% | 32.9% |
| Mac Qwen3-VL 8B MLX 4-bit / OCR, 3,000 characters on long letters | 48 | Recipient | 31 | 17 | 21 | 7 | 64.6% | 62.0% |
| Mac Qwen3-VL 8B MLX 4-bit / OCR, 3,000 characters on long letters | 48 | Sending place | 15 | 16 | 4 | 17 | 48.4% | 60.0% |
| Colab Qwen3-VL 8B AWQ 4-bit / photos | 136 | Sender | 103 | 31 | 32 | 15 | 76.9% | 76.6% |
| Colab Qwen3-VL 8B AWQ 4-bit / photos | 137 | Recipient | 131 | 28 | 40 | 16 | 82.4% | 79.4% |
| Colab Qwen3-VL 8B AWQ 4-bit / photos | 138 | Sending place | 27 | 46 | 45 | 65 | 37.0% | 37.2% |
| Colab Qwen3-VL 8B AWQ 4-bit / OCR, 3,000 characters | 136 | Sender | 68 | 39 | 67 | 31 | 63.6% | 56.2% |
| Colab Qwen3-VL 8B AWQ 4-bit / OCR, 3,000 characters | 137 | Recipient | 130 | 30 | 41 | 16 | 81.2% | 78.5% |
| Colab Qwen3-VL 8B AWQ 4-bit / OCR, 3,000 characters | 138 | Sending place | 49 | 48 | 23 | 41 | 50.5% | 58.0% |
| Colab Qwen3.5 9B AWQ 4-bit / photos | 136 | Sender | 97 | 31 | 38 | 21 | 75.8% | 73.8% |
| Colab Qwen3.5 9B AWQ 4-bit / photos | 137 | Recipient | 129 | 28 | 42 | 16 | 82.2% | 78.7% |
| Colab Qwen3.5 9B AWQ 4-bit / photos | 138 | Sending place | 3 | 11 | 69 | 124 | 21.4% | 7.0% |
| Colab Qwen3.5 9B AWQ 4-bit / OCR, 3,000 characters | 136 | Sender | 73 | 59 | 62 | 5 | 55.3% | 54.7% |
| Colab Qwen3.5 9B AWQ 4-bit / OCR, 3,000 characters | 137 | Recipient | 126 | 32 | 45 | 14 | 79.7% | 76.6% |
| Colab Qwen3.5 9B AWQ 4-bit / OCR, 3,000 characters | 138 | Sending place | 49 | 35 | 23 | 56 | 58.3% | 62.8% |
| Colab Qwen3.5 4B BF16 / photos | 136 | Sender | 92 | 35 | 43 | 23 | 72.4% | 70.2% |
| Colab Qwen3.5 4B BF16 / photos | 137 | Recipient | 127 | 25 | 44 | 26 | 83.6% | 78.6% |
| Colab Qwen3.5 4B BF16 / photos | 138 | Sending place | 25 | 46 | 47 | 68 | 35.2% | 35.0% |
| Colab Qwen3.5 4B BF16 / OCR, older tagging prompt or span extraction | 136 | Sender | 61 | 53 | 74 | 21 | 53.5% | 49.0% |
| Colab Qwen3.5 4B BF16 / OCR, older tagging prompt or span extraction | 137 | Recipient | 78 | 36 | 93 | 21 | 68.4% | 54.7% |
| Colab Qwen3.5 4B BF16 / OCR, older tagging prompt or span extraction | 138 | Sending place | 38 | 52 | 34 | 48 | 42.2% | 46.9% |
| Colab Gemma 4 E4B / photos | 136 | Sender | 82 | 56 | 53 | 1 | 59.4% | 60.1% |
| Colab Gemma 4 E4B / photos | 137 | Recipient | 72 | 55 | 99 | 15 | 56.7% | 48.3% |
| Colab Gemma 4 E4B / photos | 138 | Sending place | 16 | 66 | 56 | 56 | 19.5% | 20.8% |
| Colab Gemma 4 E4B / OCR, older tagging prompt or span extraction | 136 | Sender | 57 | 36 | 78 | 43 | 61.3% | 50.0% |
| Colab Gemma 4 E4B / OCR, older tagging prompt or span extraction | 137 | Recipient | 74 | 39 | 97 | 22 | 65.5% | 52.1% |
| Colab Gemma 4 E4B / OCR, older tagging prompt or span extraction | 138 | Sending place | 34 | 36 | 38 | 68 | 48.6% | 47.9% |
| Colab GLiNER2 Base / OCR, older tagging prompt or span extraction | 136 | Sender | 44 | 167 | 91 | 14 | 20.9% | 25.4% |
| Colab GLiNER2 Base / OCR, older tagging prompt or span extraction | 137 | Recipient | 72 | 118 | 99 | 15 | 37.9% | 39.9% |
| Colab GLiNER2 Base / OCR, older tagging prompt or span extraction | 138 | Sending place | 10 | 87 | 62 | 41 | 10.3% | 11.8% |
| Colab NuExtract 2B BF16 / OCR, 3,000 characters | 136 | Sender | 64 | 109 | 71 | 11 | 37.0% | 41.6% |
| Colab NuExtract 2B BF16 / OCR, 3,000 characters | 137 | Recipient | 75 | 156 | 96 | 12 | 32.5% | 37.3% |
| Colab NuExtract 2B BF16 / OCR, 3,000 characters | 138 | Sending place | 3 | 152 | 69 | 13 | 1.9% | 2.6% |
| Colab LiquidAI 1.6B BF16 / photos | 136 | Sender | 70 | 73 | 65 | 2 | 49.0% | 50.4% |
| Colab LiquidAI 1.6B BF16 / photos | 137 | Recipient | 81 | 87 | 90 | 1 | 48.2% | 47.8% |
| Colab LiquidAI 1.6B BF16 / photos | 138 | Sending place | 17 | 46 | 55 | 75 | 27.0% | 25.2% |
| Colab LiquidAI 1.6B BF16 / OCR, 3,000 characters | 136 | Sender | 31 | 45 | 104 | 60 | 40.8% | 29.4% |
| Colab LiquidAI 1.6B BF16 / OCR, 3,000 characters | 137 | Recipient | 46 | 75 | 125 | 60 | 38.0% | 31.5% |
| Colab LiquidAI 1.6B BF16 / OCR, 3,000 characters | 138 | Sending place | 9 | 68 | 63 | 62 | 11.7% | 12.1% |

## Mac timing and memory

| Mac input | Attempted | Parsed | Median s | p95 s | Peak MLX GiB | Peak process GiB | Processor open |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 135 label photos | 135 | 135 | 11.91 | 17.71 | 6.38 | 7.12 | No |
| 138 correspondence documents, 3,000-character OCR | 138 | 138 | 6.48 | 9.46 | 6.33 | 6.90 | Yes |
| 48 long correspondence documents, 8,000-character OCR | 48 | 48 | 9.69 | 12.93 | 6.39 | 6.98 | Yes |
| 138 correspondence documents, first and last photos | 138 | 138 | 5.87 | 9.40 | 6.44 | 7.22 | Yes |
| Three label photos, spot repeat | 3 | 3 | 12.46 | 13.56 | 6.38 | 7.07 | Yes |

On the same 48 long letters, the median rose from 7.26 to 9.69 seconds. The three repeated labels with Processor open give a separate spot check of inference memory and latency. The runtime was mlx-vlm 0.7.4.

The 19 scoreable parser blanks took 215 seconds of inference in total with a warm model, a median of 10.37 seconds each. App stage overhead and the wait for a model switch are outside that figure.

## Measurement card

- **Truth.** The label panel uses owner answers, parser rules and the consensus of three previous readers. One of the four new Mac box proposals matches an owner-checked cell outside the prompt examples. The other three match reader consensus that includes Qwen, and one of those is a prompt example. The correspondence panel uses the earlier blind drafts and adjudication, the owner's recorded corrections and the written-place rule. Unsettled fields are excluded. Repeatable benchmark checks agree with the app's evidence rule. Some written role names have spelling alternatives.
- **Selection.** This replay uses the November held-out 135 labels and 138 correspondence documents. The 48 long letters are the fixed set exceeding 3,000 Unicode code points in their own Vision OCR. There was no draw based on the new Mac outputs. Each model saw only its frozen request before scoring. No ABBYY text was sent.
- **Comparison.** Label arms use the same hashed, upright 1,600 px JPEGs from the app encoder. The Mac file-based replay and the app's supervised RGB decode are two execution paths. The text window pair uses the same OCR and the exact shipped instruction, changing only the excerpt. The first/last-photo route has its own image prompt. The earlier Colab Qwen3.5 4B and Gemma use the older tagging prompt for text, and GLiNER2 extracts spans under its own schema. Malformed and capped replies count as abstentions. Label rows normalize container numbers and count a correct blank separately from a correct written value. Correspondence counts one-to-one matches at up to two edits. An incorrect name may contribute both a wrong proposal and a missed reference.
- **Noise.** Intervals are paired by photo or document, so reruns on these inputs cannot establish general performance on new collections. The owner-checked precision interval is based on a single Mac proposal. The pooled intervals measure agreement with the stored references. The photo and text scores combine input and prompt differences. Citations are to cached results and earlier ground truth.
- **Scope.** This is a field benchmark on one Mac with an idle test instance of Processor during the correspondence trials and the repeat label probe. Timings are model inference on frozen inputs and do not include OCR, app JPEG encoding, or catalogue writes. The labels-only panel ran with Processor closed. Other Mac models do not have a full native run here. The corpus, truth, and per-case results stay private in local benchmark storage.
