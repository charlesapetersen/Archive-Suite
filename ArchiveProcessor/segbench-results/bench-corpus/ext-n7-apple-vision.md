# Apple Vision on N7, Meiji Japanese vertical print (W52.bench-lang-script-expand, 2026-12-08)

**Verdict.** Apple Vision cannot read N7. Its accurate recognizer, with language correction, returned text on
23 of the 40 two-page spreads with Japanese named and 20 with automatic detection. That text came to 61 and 68
characters against 15,347 reference characters, which is under half a percent. Both settings scored 0.29% NES and
found none of the four scan-checked search terms (`コレラ` and `虎列刺` on `835181/4`, `コレラ` on `837084/9` and
`虎列刺退治` on `836957/16`). The few characters it returned are isolated kana, digits and stray marks from
headings, page edges and short horizontal labels, not lines from the main text.

**Why.** Vision recognizes horizontal lines and does not read vertical columns. A control rendered in Hiragino
Sans makes the difference plain. Two horizontal lines (`コレラ病の予防について` and `虎列刺退治の歌`) came back
exactly with Japanese named, while the same font set as one vertical column (`コレラ病の予防`) returned no
observations. On spread `835181/4`, turning the image a quarter turn either way, cropping one leaf or halving its
size also returned none. So a scholar with vertical Japanese print cannot use Apple Vision for these sources
(vertical Chinese is untested but likely the same), and the Processor's Vision default (English) would not try. A cloud or local vision-language reader is the next comparison.

| Setting | Spreads with text | NES | Word F1 | Characters read | Search terms found |
|---|---|---|---|---|---|
| Japanese named (`ja-JP`) | 23 / 40 | 0.29% | 0.37% | 61 of 15,347 | 0 / 4 |
| Automatic language detection | 20 / 40 | 0.29% | 0.38% | 68 of 15,347 | 0 / 4 |

Per-page scores: [`ext-n7-apple-vision.json`](ext-n7-apple-vision.json).

## Measurement card

- **Truth.** The N7 freeze's published Minna de Honkoku volunteer transcriptions, with the main text in vertical
  reading order and scan-checked spot corrections (the ledger's "N7 Meiji freeze"). A full scholarly proofread is
  still pending. No tested route drafted or touched the truth. At this score, reference errors cannot change the
  verdict.
- **Selection.** The 40 frozen N7 spreads, drawn and frozen on 2026-12-06 before any reader saw them, by source
  volume and document type, never by a route's output.
- **Comparison.** The same 40 original JPEGs (2400 pixels wide) for both settings: `VNRecognizeTextRequest`
  revision 3, `.accurate`, language correction on, macOS 27.2 (26B131), one run under the heavy lock.
  Observations were put in vertical reading order (columns right to left by box centre, each top to bottom) and
  scored with the bench scorer (`ocr_panel_score.score`, `extension-v1` options; each CJK character counts as a
  word). Reading order cannot matter here, since the multiset word F1 is as low as NES.
- **Noise.** n = 40. Vision is deterministic on the same image and settings, and the gap to any useful reading is
  two orders of magnitude, so no interval is reported. The earlier attempt on 2026-12-06 failed every image with
  `Failed to create CVPixelBuffer`. This run produced no errors on the same files.
- **Scope.** This does not measure vertical-text readers. It also leaves untested Vision on horizontal modern
  Japanese, which the control suggests it reads well, and Vision on column crops turned to horizontal. Vertical
  glyphs keep their upright orientation, so a turned column would show sideways characters.

Reproduce: `ArchiveProcessor/scripts/segbench/corpus/n7_vision.py` (`run` under
`ops/autonomous/heavy-run.py`, then `report`), with the helper `ArchiveProcessor/scripts/segbench/ocr_auto_boxes.swift`.
Replies are cached per page in the bench cache under `extension-v1/routes/vision-ja` and `vision-auto`. API spend
was $0, with no Colab or Xcode build.
