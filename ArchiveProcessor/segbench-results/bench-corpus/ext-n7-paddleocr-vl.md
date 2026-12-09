# PaddleOCR-VL 1.6 on N7, Meiji Japanese vertical print (W52.bench-lang-script-expand, 2026-12-09)

**Verdict.** PaddleOCR-VL 1.6, a 0.9-billion-parameter document reader run on this Mac, reads N7's vertical
columns in order. It returned text on 39 of the 40 two-page spreads and scored 75.11% NES (word F1 79.67%), against
0.29% for Apple Vision on the same images ([Vision report](ext-n7-apple-vision.md)). It found all four
scan-checked search terms (`コレラ` and `虎列刺` on `835181/4`, `コレラ` on `837084/9` and `虎列刺退治` on
`836957/16`). The 40 spreads took 4.4 minutes at a median of 4.9 seconds each, with a 2.6 GB peak. One spread
(`837084/4`) ran to the 8,192-token cap and scores as empty. For a scholar with Meiji print, this is a usable
first reading for finding passages and terms. It is not a quotable transcription, and the hospital guide reads
markedly worse than the notices and the household guide.

| Reader | Setting | Spreads with text | NES | Word F1 | Characters read | Search terms found |
|---|---|---|---|---|---|---|
| PaddleOCR-VL 1.6 bf16 (Mac, MLX) | Card prompt `OCR:`, temperature 0 | 39 / 40 | 75.11% | 79.67% | 13,789 of 15,347 | 4 / 4 |
| Apple Vision | Japanese named (`ja-JP`) | 23 / 40 | 0.29% | 0.37% | 61 of 15,347 | 0 / 4 |

| Volume | Spreads | Mean NES |
|---|---|---|
| 1877 government notices (`835181`) | 14 | 81.6% |
| 1884 household guide and prevention song (`836957`) | 13 | 83.9% |
| 1878 hospital guide (`837084`), including the empty capped spread | 13 | 59.3% |

Per-page scores and speed: [`ext-n7-paddleocr-vl.json`](ext-n7-paddleocr-vl.json).

**Where the score goes.** Aligning each reading with its reference character by character gives 11,263 matching
characters, 2,146 one-for-one substitutions, 1,167 reference characters missing (333 of them from the capped
spread) and 380 added. The substitutions are of two kinds that a whole-page score cannot separate from errors:

- **Old character forms.** The scans print old forms that the published reference partly modernizes, and the
  reader keeps the print: `條` for `条`, `氣` for `気`, `發` for `発`, `醫` for `医`, `內` for `内`, `傳` for `伝`,
  `豫` for `予`, `藥` for `薬` and `總` for `総` account for 176 substitutions, about 1.1% of the reference. Here the
  reading is closer to the scan than the reference is. `剌` for `刺` (9) is a near-identical pair; the four search
  terms were scored with the reference's `刺` and all matched.
- **Variant kana.** Meiji type sets hentaigana and small katakana where the reference writes standard hiragana.
  The reader often writes the shape it sees: `八`, `ハ`, `へ` or `n` for `は`, `二`, `ニ` or `2` for `に`,
  `バ` for `ば`. Some of these are faithful to the type and some are misreadings, and the reference cannot tell
  them apart. Together with other kana confusions (`は` read as `い` 94 times) they are the largest share.

A form-folded score would need a vetted old-to-new kanji table and a hentaigana policy; neither is applied here.

## Measurement card

- **Truth.** The N7 freeze's published Minna de Honkoku volunteer transcriptions, main text in vertical reading
  order with scan-checked spot corrections (ledger, "N7 Meiji freeze"). A full scholarly proofread is still
  pending, and the reference modernizes some character forms and normalizes variant kana (above), so NES
  understates a reading faithful to the print. No tested route drafted or touched the truth.
- **Selection.** The 40 frozen N7 spreads, drawn and frozen on 2026-12-06 before any reader saw them, by source
  volume and document type, never by a route's output. Qwen3-VL 8B (4-bit), the higher-scoring Mac reader on the
  owner's 96 among those still in the shared model cache, was tried first and refused twice by the memory guard
  (its 7.6 GB peak needs 8 GB free, with other workers running). PaddleOCR-VL 1.6 was then picked, before any
  N7 reading, as the multilingual document reader in that cache that fits; Qwen3-VL 8B is the next local
  comparison.
- **Comparison.** The same 40 original JPEGs (2400 pixels wide) Apple Vision read. `PaddlePaddle/PaddleOCR-VL-1.6`
  at revision `c5630ab`, bf16, mlx-vlm 0.7.4, through `ocr_mac_local.collect` with the settings its panel run used
  (prompt `OCR:`, 8,192 tokens, temperature 0, thinking off), so the panel score (88.6% NES on the owner's 96) is
  on the same scale. The answer is scored in the order the model wrote it, with the bench scorer
  (`ocr_panel_score.score`, `extension-v1` options; each CJK character counts as a word).
- **Noise.** n = 40. A page bootstrap gives a 95% interval of 69.4% to 79.7% for the 75.11% mean. Generation is
  greedy, so a rerun on the same image and runtime is expected to repeat; no rerun was made. The gap to Apple
  Vision is far outside any interval.
- **Scope.** One reader, one prompt, whole spreads. Untested: layout-first reading (PP-DocLayout regions, then
  each region), which is how PaddleOCR-VL is meant to run; leaf-by-leaf crops; cloud readers; Qwen3-VL 8B; and
  whether the hospital guide's low score is the type, the scan or the reference. Training overlap with NDL
  releases is unknown (freeze audit).

Reproduce: `ArchiveProcessor/scripts/segbench/corpus/n7_mlx.py --model paddleocr-vl1.6-bf16` (`run` under
`ops/autonomous/heavy-run.py` and the Vision OCR lab's `run-guarded.sh`, then `report`). Replies are cached per
page in the bench cache under `extension-v1/routes/paddleocr-vl1.6-bf16`. API spend was $0, with no Colab or
Xcode build.
