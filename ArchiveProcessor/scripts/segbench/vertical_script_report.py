"""W50.rc-proc-vertical-cjk-warning — summarise `vertical_script_check.sh`'s TSV: per set and setting, how many pages
Vision read to almost nothing, how many the vertical check called vertical, and the closest calls on each side.

    python3 ArchiveProcessor/scripts/segbench/vertical_script_report.py OUT.tsv [--rule TURNED RATIO]

With --rule, also recounts the verdicts at another floor and ratio from the recorded line lengths (a what-if, not
what the app shipped)."""
import collections
import sys

args = sys.argv[1:]
path = args[0]
rule = None
if '--rule' in args:
    i = args.index('--rule')
    rule = (float(args[i + 1]), float(args[i + 2]))

rows = []
for line in open(path, encoding='utf-8'):
    f = line.rstrip('\n').split('\t')
    if len(f) < 10:
        continue
    s, name, lang, kept, checked, up, turned, verdict, code, ms = f[:10]
    rows.append(dict(set=s, name=name, lang=lang, kept=int(kept) if kept else None, checked=checked == '1',
                     up=float(up) if up not in ('', 'nil') else None,
                     turned=float(turned) if turned not in ('', 'nil') else None,
                     vertical=verdict == 'vertical', error=verdict == 'error', code=code, ms=int(ms)))


def fires(r):
    if rule is None:
        return r['vertical']
    return r['checked'] and r['up'] is not None and r['turned'] is not None \
        and r['turned'] >= rule[0] and r['turned'] >= rule[1] * r['up']


groups = collections.OrderedDict()
for r in rows:
    groups.setdefault((r['set'], r['lang']), []).append(r)
print(f"{'set':22} {'languages':9} {'pages':>5} {'near-empty':>10} {'vertical':>8} {'errors':>6} {'median ms':>9}")
tot = collections.Counter()
for (s, lang), rs in groups.items():
    near = sum(r['checked'] for r in rs)
    v = sum(fires(r) for r in rs)
    err = sum(r['error'] for r in rs)
    ms = sorted(r['ms'] for r in rs)[len(rs) // 2]
    print(f'{s:22} {lang:9} {len(rs):5} {near:10} {v:8} {err:6} {ms:9}')
    key = 'N7' if s == 'N7' else 'other'
    tot[key, 'pages'] += len(rs); tot[key, 'near'] += near; tot[key, 'vertical'] += v
print()
print(f"N7 (vertical Meiji print): {tot['N7', 'vertical']} of {tot['N7', 'pages']} page readings called vertical")
print(f"Every other page: {tot['other', 'vertical']} of {tot['other', 'pages']} page readings called vertical "
      f"({tot['other', 'near']} read to almost nothing and checked)")
print()
print('Called vertical outside N7:')
for r in rows:
    if r['set'] != 'N7' and fires(r):
        print(f"  {r['set']} {r['name']} ({r['lang']}): kept {r['kept']}, upright {r['up']}, turned {r['turned']}")
print('N7 readings not called vertical:')
for r in rows:
    if r['set'] == 'N7' and not fires(r):
        print(f"  {r['name']} ({r['lang']}): kept {r['kept']}, upright {r['up']}, turned {r['turned']}")
checked_other = [r for r in rows if r['set'] != 'N7' and r['checked'] and r['turned'] is not None and not fires(r)]
checked_other.sort(key=lambda r: -min(r['turned'] / 3.0, r['turned'] / max(2.0 * (r['up'] or 0), 1e-9)))
print('Closest non-N7 pages that were checked and not called vertical:')
for r in checked_other[:8]:
    print(f"  {r['set']} {r['name']} ({r['lang']}): kept {r['kept']}, upright {r['up']}, turned {r['turned']}")
n7 = [r for r in rows if r['set'] == 'N7' and r['up'] is not None]
if n7:
    print('N7 line lengths: turned min %.2f, ratio min %.2f' % (
        min(r['turned'] for r in n7), min(r['turned'] / max(r['up'], 1e-9) for r in n7)))
