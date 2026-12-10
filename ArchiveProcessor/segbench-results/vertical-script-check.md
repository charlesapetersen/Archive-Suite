# The vertical Japanese and Chinese check on Apple Vision's readings (W50.rc-proc-vertical-cjk-warning, 2026-12-09)

**Verdict.** The check catches every vertical page in the test whose columns are spread like print, and it caused
no false alarm on 1,335 readings of horizontal, non-CJK and blank pages. It called all 40 frozen N7 Meiji spreads
vertical, under both the shipped default (English) and with Japanese named. Two of OmniDocBench's vertical
Chinese pages were also caught. It called nothing vertical on the owner's 96, the 33 drawn corpus pages, any other
public stratum, OmniDocBench's horizontal Chinese and English pages, or four blank pages. It misses vertical
pages that look less like a column grid. In OmniDocBench these were a dense spread with columns set close together,
a sparse page of four short columns, and a book cover that mixes vertical and horizontal text. Those pages keep
Vision's usual `no text` message. So the app says, on the page's result and in the run summary, that the page looks
like vertical Japanese or Chinese, which Apple Vision cannot read. The summary and the failed file's hint also name
the two app readers measured on N7: Claude Sonnet 5.5 (82.48% NES) and Qwen3-VL 8B on this Mac (70.57%). A page
stored a quarter turn off has a vertical page's geometry, so the check also reads the turned page (below); of 66
near-empty readings of such pages, 19 in scripts Vision cannot read at any turn were still called vertical.

| Pages | Readings | Read to almost nothing (checked) | Called vertical |
|---|---|---|---|
| N7, 40 Meiji spreads (vertical Japanese), default and Japanese named | 80 | 80 | **80** |
| OmniDocBench, 66 pages (Chinese and English, both settings) | 132 | 22 | 4: two vertical pages, both settings |
| — of which vertical Chinese, judged by eye | 10 | 10 | 4 (2 pages); 3 pages missed |
| — of which horizontal, judged by eye | 122 | 12 | **0** |
| Owner's 96 originals (99 images) | 99 | 0 | 0 |
| Drawn corpus pages | 33 | 3 | 0 |
| Other public strata (Bentham, Hebrew Bibles, BTP, Castilian, Devanagari, Greek, Arabic, Kurrent, newspapers, …) | 1,077 | 80 | 0 |
| Rendered blank pages (white, grained paper, ruled border with a page number, scanner edge) | 4 | 4 | 0 |

Per-page rows: [`vertical-script-check.tsv`](vertical-script-check.tsv) (set, file, Vision languages, characters
kept, checked, upright and turned line lengths, verdict, error code, milliseconds).

**How the check works** (`OCR/VerticalScript.swift`). It runs only when Vision's reading kept at most 40 non-space
characters. It then asks Vision's text-rectangle detector (`VNDetectTextRectanglesRequest`) for the page twice,
once as the page stands and once turned a quarter. It adds up the long boxes, those at least four times as wide as
tall, and measures them in page widths. A page of vertical columns gives long lines only when turned. The page is
called vertical when the turned page's total is at least 3 page widths ("visibly dense") and at least twice the
upright page's total, and Vision's accurate recognizer, reading the turned page in lines it is at least half sure of,
keeps at most 40 characters (a page stored sideways reads when turned; vertical columns do not). On N7 the turned total was 3.03 to 11.98 widths, and at least 2.39 times the upright one.
Among the other pages it checked, the highest ratio on a page with 3 or more turned widths was 1.08, on a Sephardi
Bible page. A page with Vision's few characters keeps them, and gets a read-poorly flag that sorts it first. Its
row says it looks vertical. A page with none gets the message in place of `Apple Vision found no text`. The check
adds two detector passes on near-empty pages, and one recognizer pass where the geometry fires. An N7 spread took a
median of 0.23 seconds in all before the recognizer pass was added.

**The misses, and a lower floor.** The sparse four-column page had 1.88 turned widths. The cover had 2.49. Both have
ratios above 8. A floor of 1.8 widths would catch both and still raise no false alarm on this set. It stays at 3.0,
because that floor was set before these pages were read. A lower one would be tuned on the pages it is then tested
on, and few short horizontal pages were checked (12 horizontal OmniDocBench readings). The dense spread fails the
ratio (6.05 upright, 8.36 turned, 1.38). Its columns sit so close that the detector also finds rows. The same
happens with a rendered page of vertical text set solid, which `scripts/test-vertical-script.sh` therefore renders
with print's column gap.

**Pages stored sideways** (added after the Tier-2 review, which found the geometry blind to them). The 120 pages in
[`vertical-script-check-sideways.tsv`](vertical-script-check-sideways.tsv) are quarter-turned copies (`sips -r 90`, no
orientation tag) of every page the first pass read to almost nothing (100 pages, 3 of them from the owner's drawn
corpus pages) and of 20 readable Latin print controls (BTP, owner's 96), read with the shipped default; the 40 N7
spreads are read again under both settings. All 80 N7 readings are still called vertical: with Japanese named, Vision
reads rotated kanji as up to 231 characters of noise, but at most 15 of them in lines it is at least half sure of,
which is why the turned read has that floor. The 20 controls read fine sideways (Vision's accurate recognizer handles a
quarter turn) and were not checked. Of the 100 near-empty pages, 66 readings were checked and the geometry fired on
20; the turned read cleared one, a sideways Greek print page (Eparchos; 628 characters, 251 of them confident), and
the other 19 (Hebrew Bibles 10, Arabic Muharaf 4, OmniDocBench Chinese read under the English default 4, one
Koenigsfelden charter) are called vertical. Those are scripts Vision cannot read upright either, so each was already
a failed page; the vertical message is then wrong about why. A cue the geometry cannot fake for them (glyph
squareness and even pitch from the recognizer's character boxes) is queued with the floor work
(`W52.proc-vertical-cjk-floor`).

**The readers it names.** The message names readers the app ships that the bench has scored on these 40 spreads:
Claude Sonnet 5.5, 82.48% NES (`bench-corpus/ext-n7-claude-sonnet.md`), and Qwen3-VL 8B 4-bit on this Mac, 70.57%
(`bench-corpus/ext-n7-qwen3-vl-8b.md`, 80.65% on the 35 spreads it finished). PaddleOCR-VL 1.6 scored 75.11%, but
it is not an app reader. Sonnet is the best reader measured. Qwen3-VL is the app's own reader that keeps pages on
the Mac. Both are chosen under Settings ▸ Processing ▸ Reader.

## Measurement card

- **Truth.** Verticality, not text. N7 is vertical by its freeze (Minna de Honkoku Meiji print). Every OmniDocBench
  page the check looked at (17 under the default setting) was judged vertical or horizontal by eye from a contact
  sheet, by this session. The other strata are Latin, Hebrew, Greek, Arabic, Devanagari or Kurrent script and
  have no vertical CJK by construction. Nothing was scored against a transcription.
- **Selection.** Every image in the bench cache's public strata (`bench-corpus/pages/*`, 1,143 images), the 40
  frozen N7 spreads, the owner's 96 originals (99 images), the 33 drawn corpus pages, and four rendered blank pages.
  No route chose them.
- **Comparison.** The shipped `VisionClient` and `VerticalScript`, compiled from the app's sources into
  `scripts/segbench/vertical_script_check.swift`. They ran with the shipped default (`en-US`, accurate) on every page,
  and with Japanese named (`ja-JP`) on N7 and OmniDocBench. macOS 27.2, one run under the heavy lock.
- **Noise.** Vision and its detector are deterministic on one image and setting. n is small where it matters:
  12 checked horizontal OmniDocBench readings and 10 vertical ones. The false-alarm rate on near-empty horizontal
  CJK is therefore 0 of 12 (95% upper bound about 26%). Across every checked non-vertical upright reading it is 0 of
  99 (upper bound about 3%); on near-empty pages stored sideways it is 19 of 66, all of scripts Vision cannot read. Four processes at once hung one inside Vision's own recognizer, waiting on the Neural
  Engine. Its remaining 222 pages were rerun alone, and the script now runs two at a time.
- **Scope.** This does not measure the readers it names (the N7 reports do), vertical pages Vision reads more than
  40 characters of (they are not checked), or handwritten vertical script. It does not cover horizontal Japanese
  or Chinese read under the English default: that reads poorly (23 characters of a rendered Chinese page), and
  this check rightly leaves it alone. The sideways pass turned every page clockwise only; a page turned the other way
  has the same geometry and was not measured separately.

Reproduce: `python3 ops/autonomous/heavy-run.py run -- ArchiveProcessor/scripts/segbench/vertical_script_check.sh
OUT.tsv`, then `python3 ArchiveProcessor/scripts/segbench/vertical_script_report.py OUT.tsv [--rule FLOOR RATIO]`.
The functional test on rendered pages is `ArchiveProcessor/scripts/test-vertical-script.sh`. API spend was $0.
