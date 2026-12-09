# Qwen3-VL 8B on N7, Meiji Japanese vertical print (W52.bench-lang-script-expand, 2026-12-09)

**Verdict.** Qwen3-VL 8B at 4-bit, run on this Mac, reads N7's vertical columns in order where it finishes a spread,
and there it reads as well as PaddleOCR-VL 1.6. On the 35 spreads both readers finished, it scored 80.65% NES against
PaddleOCR-VL's 79.60%, a tie (paired difference +1.1 points, 95% interval −1.4 to +2.9). It did not finish five of the
13 spreads from the 1878 hospital guide: each ran to the 8,192-token cap and scores as empty. Over all 40 spreads, that
gives 70.57% NES (word F1 75.70%) against PaddleOCR-VL's 75.11% ([PaddleOCR-VL report](ext-n7-paddleocr-vl.md)) and
Apple Vision's 0.29% ([Vision report](ext-n7-apple-vision.md)). It found three of the four scan-checked search terms.
On `835181/4` it read `コレラ` as `コソラ`, while it found `虎列刺` there. It is also slower and heavier: 62 minutes for
the 40 spreads, a median of 46 seconds each, and a 7.7 GB peak, against 4.4 minutes and 2.6 GB for PaddleOCR-VL. For a
scholar with Meiji print on this Mac, PaddleOCR-VL is the better first reader: it reads as accurately, fails less
often on the hospital guide and takes about a tenth of the time per spread.

| Reader | Setting | Spreads with text | NES | Word F1 | Characters read | Search terms found |
|---|---|---|---|---|---|---|
| Qwen3-VL 8B 4-bit (Mac, MLX) | Panel prompt, temperature 0 | 35 / 40 | 70.57% | 75.70% | 12,943 of 15,347 | 3 / 4 |
| PaddleOCR-VL 1.6 bf16 (Mac, MLX) | Card prompt `OCR:`, temperature 0 | 39 / 40 | 75.11% | 79.67% | 13,789 of 15,347 | 4 / 4 |
| Apple Vision | Japanese named (`ja-JP`) | 23 / 40 | 0.29% | 0.37% | 61 of 15,347 | 0 / 4 |

| Volume | Spreads | Qwen3-VL 8B mean NES | PaddleOCR-VL 1.6 mean NES |
|---|---|---|---|
| 1877 government notices (`835181`) | 14 | 82.9% | 81.6% |
| 1884 household guide and prevention song (`836957`) | 13 | 86.6% | 83.9% |
| 1878 hospital guide (`837084`), including capped spreads (five for Qwen, one for PaddleOCR-VL) | 13 | 41.3% | 59.3% |

Per-page scores and speed: [`ext-n7-qwen3-vl-8b.json`](ext-n7-qwen3-vl-8b.json).

**Where the score goes.** Aligning each reading with its reference character by character gives 10,846 matching
characters, 1,782 one-for-one substitutions, 1,948 reference characters missing (most of them on the five capped
spreads) and 315 added. The substitutions follow PaddleOCR-VL's pattern:

- **Old character forms.** Like PaddleOCR-VL, Qwen keeps the old forms the print uses where the reference partly
  modernizes them: `條` for `条`, `醫` for `医`, `傳` for `伝`, `發` for `発`, `氣` for `気`, `豫` for `予`, `爲` for
  `為`, `區` for `区` and `寐` for `寝` account for about 135 substitutions. On these, the reading is closer to the scan
  than the reference is.
- **Variant kana and look-alikes.** Hentaigana and small katakana in Meiji type, with the reference writing standard
  hiragana, give `ハ` and `n` for `は`, `二` for `に` and `ニ`, and `＝` for the katakana `ニ` (27). Some of these
  readings are faithful to the type. Others are plain misreadings: `は` as `い` (83), `に` as `よ` (69) and `な` as `あ`
  (33). The reference cannot separate them.

The hospital guide's type sets reading glosses on both sides of the main characters (the N7 audit). The five capped
spreads all come from that volume. The run saved only the stop reason, so it does not show whether the model looped or
transcribed the glosses at length.

## Measurement card

- **Truth.** The N7 freeze's published Minna de Honkoku volunteer transcriptions, main text in vertical reading order
  with scan-checked spot corrections (ledger, "N7 Meiji freeze"). A full scholarly proofread is still pending. The
  reference modernizes some character forms and normalizes variant kana (above), so NES understates a reading faithful
  to the print, for both local readers alike. No tested route drafted or touched the truth.
- **Selection.** The 40 frozen N7 spreads, drawn and frozen on 2026-12-06 before any reader saw them, by source volume
  and document type, never by a route's output. Qwen3-VL 8B was named on 2026-12-09, before this run, as the next local
  comparison: it is the higher-scoring Mac reader on the owner's 96 among those in the shared model cache. Two earlier
  attempts were refused by the memory guard. This run passed it.
- **Comparison.** The same 40 original JPEGs (2400 pixels wide) that PaddleOCR-VL and Apple Vision read.
  `mlx-community/Qwen3-VL-8B-Instruct-4bit`, mlx-vlm 0.7.4, through `ocr_mac_local.collect` with the settings of its
  panel run (the panel prompt, 8,192 tokens, temperature 0). Its panel score on the owner's 96 is therefore on the same
  scale: 89.67% NES ([`../ocr-mac-local.md`](../ocr-mac-local.md)). The answer is scored in the order the model wrote
  it, with the bench scorer (`ocr_panel_score.score`, `extension-v1` options; each CJK character counts as a word). A
  capped reading is empty, as it is for every route.
- **Noise.** n = 40. A page bootstrap gives a 95% interval of 61.1% to 78.8% for the 70.57% mean. Paired with
  PaddleOCR-VL on all 40, the difference is −4.5 points (−11.0 to +0.6), which comes from the capped spreads. On the 35
  both finished, it is +1.1 points (−1.4 to +2.9), a tie. Greedy decoding on one machine is expected to repeat
  (`../ocr-rerun-noise.md`). No rerun was made. Speed and memory come from one run with other workers on the Mac.
- **Scope.** One reader, one prompt, whole spreads. Untested: leaf-by-leaf crops, which might keep the hospital guide
  under the cap; a repetition penalty or a lower cap; the hosted bf16 model; cloud readers; and a reference with old
  forms folded. Training overlap with NDL releases is unknown (freeze audit).

Reproduce: `ArchiveProcessor/scripts/segbench/corpus/n7_mlx.py --model qwen3-vl-8b-mlx4` (`run` under
`ops/autonomous/heavy-run.py` and the Vision OCR lab's `run-guarded.sh --need-gb 8`, then `report`). The 40-minute
session limit stopped the first run with four spreads unread. The rerun read only those four. Replies are cached per
page in the bench cache under `extension-v1/routes/qwen3-vl-8b-mlx4`. API spend was $0, with no Colab or Xcode build.
