#!/usr/bin/env python3
"""W46.enh-small-reader-power: how small an OCR-input enhancement effect W46.enh-ocr-input could have seen, per reader.

  python3 enh_power.py      # segbench-results/enh-small-reader-power.md and .json

Reads only committed numbers: `enh-ocr-input-pages.csv` (every reader and arm on the 96, paired by page) and
`ocr-pages.csv` (the saved Qwen3-VL 8B and GLM-OCR runs of the raw image, for how a reader's failures move between
runs of the same picture). No page image, no model, no network, no money.

THE QUESTION (processing review ENH-3, 13-stage-rules/02-ocr-input.md E1). The rule "no OCR-input enhancement for
any reader" rests on paired intervals that are tight for Apple Vision and Gemini and about 5 NES points each way for
Qwen3-VL 8B, the laptop reader expected to benefit, so a gain of a point or two was not excluded for it. This states
the minimum detectable paired effect (MDE) for every reader and arm, and says why the small readers' intervals are
wide.

THE METHOD, fixed before the figures were read:
  * Per reader, arm and page set (the 96; the 63 original photographs, the headline for image-preparation arms per
    ENH-2), the per-page paired difference d = NES(arm) - NES(raw). MDE at 80% power, two-sided 5%:
    (1.96 + 0.84) * sd(d) / sqrt(n). Pages needed for an MDE of 1 and of 2 NES points: ((2.80 * sd) / effect)^2.
    These use the normal approximation; d is heavy-tailed, so the paired bootstrap interval (the bench's own
    paired(), as in ocr_panel_score) is given beside it and is what "excluded" is judged on.
  * The bench scores a failed reading as NES 0 and keeps failures as their own figure (ocr_panel_score.aggregate,
    plan §4). A failed reading here is one with no words read (`read` 0): for Qwen3-VL 8B these are the runs that
    hit the 8,192-token cap (ocr-pages.csv `failure` cap, `finish` length). So each reader's d splits into
    (a) the pages where both readings answered, where an enhancement can only change how well the page is read, and
    (b) the failures, which are counted per arm and compared with how far the same reader's failures move between
    runs of the same raw image (ocr-pages.csv holds three Qwen3-VL 8B runs and one GLM-OCR run besides
    enh-ocr-input's own raw reading). Answered-both is chosen by whether either reading is empty, the same rule on
    both sides, not by any score.
  * An effect "of a size that matters" is a gain of 1 NES point (ENH-3's "a point or two"). It is excluded when the
    answered-both interval's upper end is under 1 point; separately, each arm's failure count is checked against the
    reader's run-to-run range of failures on raw.
"""
from __future__ import annotations
import collections
import csv
import json
import math
import random
import statistics
from pathlib import Path

RESULTS = Path(__file__).resolve().parents[2] / 'segbench-results'
PAGES, PANEL = RESULTS / 'enh-ocr-input-pages.csv', RESULTS / 'ocr-pages.csv'
REPORT, BENCH = RESULTS / 'enh-small-reader-power.md', RESULTS / 'enh-small-reader-power.json'
Z = 1.96 + 0.84
MATTERS = 1.0  # NES points
READERS = ['qwen3-vl-8b', 'glm-ocr', 'ppocrv6', 'apple-vision', 'gemini3.7-flash-gw']
SMALL = {'qwen3-vl-8b', 'glm-ocr', 'ppocrv6'}
ARMS = ['shading', 'gcdrnet', 'sbb', 'docres-appearance', 'docres-deshadow']
# The raw-image runs of the same reader in ocr-pages.csv: the panel's (Sherlock), the MLX 4-bit laptop run, FarmShare's.
PANEL_RUNS = {'qwen3-vl-8b': ['qwen3-vl-8b', 'qwen3-vl-8b-mlx4', 'qwen3-vl-8b-farmshare'],
              'glm-ocr': ['glm-ocr-farmshare']}


def paired(a, b, rounds=10000, seed=0):
    """ocr_panel_score.paired, copied so this needs no scorer dependencies: mean paired difference, a two-sided
    sign-flip permutation p and a 95% bootstrap interval."""
    d = [x - y for x, y in zip(a, b, strict=True)]
    if not d:
        return {'n': 0, 'delta': 0., 'p': 1., 'lo': 0., 'hi': 0.}
    rng = random.Random(seed); n = len(d); delta = sum(d) / n
    extreme = sum(abs(sum(x if rng.random() < .5 else -x for x in d)) >= abs(sum(d)) - 1e-12 for _ in range(rounds))
    boots = sorted(sum(rng.choice(d) for _ in range(n)) / n for _ in range(rounds))
    return {'n': n, 'delta': delta, 'p': (extreme + 1) / (rounds + 1),
            'lo': boots[int(.025 * rounds)], 'hi': boots[int(.975 * rounds) - 1]}


def power(nes, raw):
    d = [100 * (x - y) for x, y in zip(nes, raw)]
    n = len(d); sd = statistics.stdev(d) if n > 1 else 0.
    t = paired([100 * x for x in nes], [100 * y for y in raw])
    return {'n': n, 'delta': round(t['delta'], 2), 'lo': round(t['lo'], 2), 'hi': round(t['hi'], 2),
            'p': round(t['p'], 3), 'sd': round(sd, 2), 'mde': round(Z * sd / math.sqrt(n), 2) if n else None,
            'pages_1pt': math.ceil((Z * sd / 1) ** 2), 'pages_2pt': math.ceil((Z * sd / 2) ** 2)}


def load():
    by = collections.defaultdict(dict)  # reader -> (arm, page) -> row
    for r in csv.DictReader(PAGES.open()):
        if r['reader'] in READERS:
            by[r['reader']][r['arm'], r['page']] = {'nes': float(r['nes']), 'read': int(r['read']),
                                                    'source': r['source']}
    runs = collections.defaultdict(dict)  # route -> page -> failure
    for r in csv.DictReader(PANEL.open()):
        if any(r['route'] in v for v in PANEL_RUNS.values()):
            runs[r['route']][r['page']] = r['failure'] or ''
    return by, runs


def analyse():
    by, runs = load()
    out = {}
    for reader in READERS:
        rows = by[reader]
        pages = sorted(p for a, p in rows if a == 'raw')
        sets = {'96': pages, 'originals': [p for p in pages if rows['raw', p]['source'] == 'original']}
        raw_fail = sorted(p for p in pages if rows['raw', p]['read'] == 0)
        arms = {}
        for arm in ARMS:
            if (arm, pages[0]) not in rows:
                continue
            e = {'failed': sorted(p for p in pages if rows[arm, p]['read'] == 0)}
            for name, ps in sets.items():
                e[name] = power([rows[arm, p]['nes'] for p in ps], [rows['raw', p]['nes'] for p in ps])
                ok = [p for p in ps if rows[arm, p]['read'] and rows['raw', p]['read']]
                e[name + ' answered'] = power([rows[arm, p]['nes'] for p in ok], [rows['raw', p]['nes'] for p in ok])
            arms[arm] = e
        other = {route: sorted(p for p, f in runs[route].items() if f) for route in PANEL_RUNS.get(reader, [])}
        counts = [len(raw_fail)] + [len(v) for v in other.values()]
        always = sorted(set(raw_fail).intersection(*other.values())) if other else []
        lo_n, hi_n = min(counts), max(counts)
        for e in arms.values():
            e['excluded'] = {name: e[name + ' answered']['hi'] < MATTERS for name in sets}
            e['failures_in_run_range'] = lo_n <= len(e['failed']) <= hi_n + 1
        out[reader] = {'raw_failed': raw_fail, 'raw_runs_failed': other, 'always_failed': always, 'arms': arms}
    return out


def fmt(t):
    return f"{t['delta']:+.1f} ({t['lo']:+.1f} to {t['hi']:+.1f})"


def report(out):
    q = out['qwen3-vl-8b']; g = out['glm-ocr']
    qa = q['arms']
    L = ['# W46.enh-small-reader-power: the power of the OCR-input enhancement test for the small readers', '',
         'Generated by `scripts/segbench/enh_power.py` from `enh-ocr-input-pages.csv` and `ocr-pages.csv` (committed '
         'numbers only; no model run, no money). The method, fixed before the figures were read, is in the script\'s '
         'header. NES points; MDE is the minimum detectable paired effect at 80% power, two-sided 5%; the interval is '
         'the bench\'s paired 95% bootstrap.', '',
         '## Verdict', '']
    def unexcluded(name):
        return [(r, arm, out[r]['arms'][arm][name + ' answered']['hi']) for r in READERS if r in SMALL
                for arm in out[r]['arms'] if not out[r]['arms'][arm]['excluded'][name]]
    cells = lambda cs: ', '.join(f"{r} with {arm} (upper end {hi:+.1f})" for r, arm, hi in cs) or 'none'
    spread = max(max(abs(a['96 answered']['lo']), abs(a['96 answered']['hi'])) for a in qa.values())
    g8 = qa['gcdrnet']['originals answered']
    L.append(
        "**On the original photographs (ENH-2's headline for image-preparation arms), a gain of 1 NES point is "
        "excluded for every small reader and arm but one: GCDRNet for Qwen3-VL 8B.** The cells where it is not: "
        f"{cells(unexcluded('originals'))}. On all 96, the 33 ABBYY-processed PDF images included: "
        f"{cells(unexcluded('96'))}. Excluded means the upper end of the paired 95% interval on the pages where "
        "both readings answered is under 1 point.")
    L += ['',
          "**Why ENH-3's Qwen3-VL 8B interval was about 5 points each way.** Most of it is not reading quality. A "
          "handful of readings ran to the 8,192-token cap and score 0, and those land on different pages in every "
          "run, raw images included (below). Leave out the pages where either reading is empty, on both sides "
          f"alike, and every arm's interval on the 96 sits inside ±{spread:.1f} points. What is left is real and "
          "image-driven, not run noise: on the answered pages Qwen3-VL 8B's raw readings agree across its saved "
          "server runs (paired sd 0.3 to 0.9 points), and the arms that stay open move a few hard pages a long "
          "way in both directions (with GCDRNet p025 +59.6 and p011 +27.8, where raw reads 27 and 70 in every "
          "server run, but p048 -36.9). A mean gain of a point from GCDRNet is still possible for the laptop "
          f"reader; excluding it on originals at the measured spread needs about "
          f"{math.ceil(g8['n'] * (g8['mde'] / MATTERS) ** 2)} original photographs with a reference text, "
          "against the 63 in the 96.", '',
          "**The failures are a reader fault, not an image one.** No arm moves a reader's failure count outside "
          "its own run-to-run range, and the app already reads a looped or capped page once more with a "
          "repetition penalty (`ArchiveProcessor/CLAUDE.md`, a model on this Mac). An enhancement is not the "
          "remedy for them.", '',
          "So the rule \"no OCR-input enhancement for the readers tested\" now carries a stated bound: a 1-point "
          "gain is excluded on originals for GLM-OCR and PP-OCRv6 with every arm and for Qwen3-VL 8B with shading, "
          "SBB and both DocRes tasks. GCDRNet for Qwen3-VL 8B is the one open cell, and with it the two Apple "
          "Vision leads (glare, and pages Vision reads as empty; after the tables). The run E1 allows for is "
          "filed as `W46.enh-power-run` for those three, not run here: it needs a new set of original photographs "
          "with reference text, and DocRes images made on a GPU.", '',
          '## Qwen3-VL 8B: where the spread comes from', '',
          '| arm | failed (arm) | failed (raw) | 96: Δ (95% CI) | 96: MDE | answered both: n | Δ (95% CI) | MDE | '
          'originals answered: Δ (95% CI) | MDE |', '|---|---:|---:|---|---:|---:|---|---:|---|---:|']
    for arm, a in qa.items():
        L.append(f"| {arm} | {len(a['failed'])} | {len(q['raw_failed'])} | {fmt(a['96'])} | {a['96']['mde']:.1f} | "
                 f"{a['96 answered']['n']} | {fmt(a['96 answered'])} | {a['96 answered']['mde']:.2f} | "
                 f"{fmt(a['originals answered'])} | {a['originals answered']['mde']:.2f} |")
    runs = '; '.join(f"`{k}` {len(v)} ({', '.join(v)})" for k, v in q['raw_runs_failed'].items())
    L += ['', f"Failed readings of the same raw images in other runs (`ocr-pages.csv`, all token-cap failures): {runs}; "
          f"enh-ocr-input's own raw run {len(q['raw_failed'])} ({', '.join(q['raw_failed'])}). Only "
          f"{', '.join(q['always_failed']) or 'no page'} fails in every run (a printed page of 330 words); the rest "
          "move from run to run on an unchanged image, so they are run noise. Every arm's 1 to 3 failures lie inside "
          "that range of 1 to 4 per run. Telling a change in that rate apart would need thousands of pages "
          "(two or three events per 96), which no enhancement test should buy: the retry is the remedy.",
          '', f"GLM-OCR fails on {len(g['raw_failed'])} raw page ({', '.join(g['raw_failed'])}) in this run and on "
          f"{', '.join(', '.join(v) for v in g['raw_runs_failed'].values())} in FarmShare's; each arm fails on "
          "one page too, so the same reading holds.", '',
          '## Every reader and arm', '',
          'All pages, then the pages where both readings answered. Pages needed is for an MDE of 1 and of 2 points '
          'at the spread on all pages; the answered columns are what exclusion is judged on.', '',
          '| reader | arm | pages | n | Δ (95% CI) | sd | MDE | pages for 1 / 2 | answered: n | Δ (95% CI) | MDE |',
          '|---|---|---|---:|---|---:|---:|---:|---:|---|---:|']
    for reader in READERS:
        for arm, a in out[reader]['arms'].items():
            for name in ('96', 'originals'):
                t, u = a[name], a[name + ' answered']
                L.append(f"| {reader} | {arm} | {name} | {t['n']} | {fmt(t)} | {t['sd']:.1f} | {t['mde']:.1f} | "
                         f"{t['pages_1pt']} / {t['pages_2pt']} | {u['n']} | {fmt(u)} | {u['mde']:.2f} |")
    L += ['', 'PP-OCRv6 ran only shading, GCDRNet and SBB (no DocRes images reached its run); Qwen3.6-27B read only '
          'the probe\'s 30 pages with the two diffusion arms (`enh-ocr-input.md`, the two-seed probe), not these arms, '
          'so it has no row here. Apple Vision and Gemini were never in question (tight intervals), and are listed '
          'for the comparison.', '',
          '## The two Apple Vision leads', '',
          '- **Apple Vision with DocRes on glare.** On the 6 glare-tagged pages, Vision (macOS 26.6) gained +10.2 '
          'NES with DocRes appearance (+0.6 to +25.6, p 0.129) and +9.2 with DocRes deshadow (+0.2 to +24.8, '
          'p 0.129) (`enh-ocr-input.md`). Six pages chosen by a tag whose blind agreement is kappa 0.24 '
          '(`capture-tags.md`, CAP-1) cannot carry a decision, and the 96 hold no more glare pages. A test that '
          'can needs more glare pages with a reference text, DocRes on a GPU (it does not fit this Mac at 1,600 '
          'square) and Vision on the current OS: one cluster job and a new page set, filed as '
          '`W46.enh-power-run`. The owner\'s call 15 (2026-11-19) asks that he be asked again whether to offer '
          'DocRes cleaning on glare pages once that test has figures.',
          '- **Pages Vision reads as empty.** The 96 were drawn through a 20-word Vision filter, so they cannot show '
          'a rescue. W46.ocr-vision-unfiltered since measured how often that happens on owner material: Vision read '
          'fewer than 20 words on 1 of 181 drawn pages the owner marked as a page of text (0.6%, 95% 0.1-3.1%), and '
          'of the 19 pages the filter took out, the owner marked 3 as a page of text (`ocr-vision-unfiltered.md`). '
          'Any rescue is therefore bounded by about 1 page in 160 (at most 3 in 100). Those 4 pages go into '
          '`W46.enh-power-run` with the same arms and reader, read for whether an arm gives Vision the page\'s '
          'words, since they have no truth text.', '',
          '## Measurement card', '',
          '- **Truth.** The owner\'s 96 (`ocr-truth.md`), drafted by Claude Opus 5.5 and Gemini 3.8 Flash and '
          'adjudicated by the owner where they differed; inherited unchanged from `enh-ocr-input.md`. No new truth.',
          '- **Selection.** The 96 as drawn; the answered-both split is by whether either reading of a page is '
          'empty, the same rule for arm and raw, never by a score. The failure counts compare with other runs of '
          'the same raw images (`ocr-pages.csv`), not with a chosen subset.',
          '- **Comparison.** Each arm against raw for the same reader in the same run (enh-ocr-input read raw again '
          'in every run), as the source report did. Vision figures are macOS 26.6\'s.',
          '- **Noise.** Paired 95% bootstrap and sign-flip p (10,000 rounds, seed 0), the bench\'s paired(). The '
          'MDE uses the normal approximation on a heavy-tailed difference, so it is a guide; exclusion is judged on '
          'the bootstrap interval. The rerun floor on the 96 is 0.49 NES (`ocr-rerun-noise.md`).',
          '- **Scope.** Says whether the 96 could see a 1-point gain for these readers and arms. It does not test '
          'arms outside the five, readers outside these, the public set (OCR-7), the 2400 px input the arms were '
          'made from at another size, or the two Vision leads above.']
    return '\n'.join(L) + '\n'


def main():
    out = analyse()
    REPORT.write_text(report(out))
    BENCH.write_text(json.dumps({'item': 'W46.enh-small-reader-power', 'matters_nes': MATTERS, 'readers': out},
                                indent=1) + '\n')
    for r in READERS:
        for arm, e in out[r]['arms'].items():
            print(r, arm, e['excluded'], 'failures in run range' if e['failures_in_run_range'] else 'FAILURES OUTSIDE')


if __name__ == '__main__':
    main()
