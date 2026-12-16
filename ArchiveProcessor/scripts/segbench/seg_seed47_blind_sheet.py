#!/usr/bin/env python3
"""W46.seg-seed47-blind-check: the owner's blind check of the gaps where shipped-c1 or seed-47 disagrees with the
cloud reference on the sealed shelf (box-01 to box-03 of W46.seg-general-eval-ship).

The scorer of record (`seg_general_cloud_score.py`) is reused unchanged to rebuild, for each sealed box, the cloud
reference (Codex and Gemini agreeing; otherwise "unsure") and each arm's raw answer at its frozen threshold. Every
document-to-document gap where either arm differs from a known reference answer, or where the two arms differ from
each other, is asked. Six agreed gaps are drawn as controls with a fixed seed (three where all agree on a new
document, three where all agree on a continuation), so a question does not announce itself as a dispute.

Blind: the sheet shows only the photos around each gap. No arm, reference or model answer is shown for an asked gap.
The neighbouring gaps are listed as unasked fields with the reference's grouping, which goes in as listed; a
neighbour that is itself asked says so instead. A boundary has no word coordinates, so the box drawn is the frame
around the two photos either side of the gap, and the sheet says so. The photos are the upright 1600 px copies the
models read (EXIF transpose plus the panel's recorded turn, `seg_general_eval.prepare_photo`), and each has a turn
button.

No model call, $0. READ ONLY on the panel. Writes only the sheet folder in this item's cache.

    PY=$(./torch-env.sh)   # seg_general_cloud_score imports numpy through seg_general_replay
    $PY seg_seed47_blind_sheet.py sheet [--panel PANEL]
    $PY seg_seed47_blind_sheet.py score ANSWERS.json

Cache (outside git, private pages): ~/Library/Caches/ArchiveSuiteRehearsal/W46.seg-seed47-blind-check/sheet/
"""
from __future__ import annotations

import argparse
import html
import json
import os
import random
import sys
from pathlib import Path

from PIL import Image

from seg_general_cloud_score import (ARM_SCORING_CONFIGS, ROUTES, cloud_records, estimates, local_records, read,
                                     reference, window_numbers)
from seg_general_eval import digest

PANEL = Path(os.path.expanduser("~/Library/Caches/ArchiveSuiteRehearsal/W46.seg-general-eval-ship/panel"))
OUT = Path(os.path.expanduser("~/Library/Caches/ArchiveSuiteRehearsal/W46.seg-seed47-blind-check/sheet"))
ARMS = ("shipped-c1", "seed-47")
SEED = 4747
CONTROLS = {"new": 3, "same": 3}
CHOICES = {"new": "The right photo starts a new document",
           "same": "The right photo continues the left one",
           "unsure": "Can't tell"}
STORE = "seg-seed47-blind-check-answers"


def box_gaps(panel, box, locals_by_arm):
    """Reference and both arms' raw answers for every gap of one box (gap g lies between photos g and g+1)."""
    kinds = box["photo_kinds"]
    clouds = {route: estimates(cloud_records(panel, box, route), kinds, 0) for route in ROUTES}
    truth = reference(*(answers for answers, _ in clouds.values()))
    keys = [(box["id"], tuple(nums)) for nums in window_numbers(len(box["pages"]))]
    arms = {}
    for arm in ARMS:
        cfg = ARM_SCORING_CONFIGS[arm]
        arms[arm], _ = estimates([locals_by_arm[arm][key] for key in keys], kinds, cfg["threshold"],
                                 calibration_method=cfg["calibration_method"])
    rows = []
    for i, ref in enumerate(truth):
        rows.append({"box": box["id"], "material": box["material"], "gap": i + 1, "left": i + 1, "right": i + 2,
                     "kinds": kinds[i:i + 2], "reference": ref,
                     "routes": {route: clouds[route][0][i][0] for route in ROUTES},
                     **{arm: arms[arm][i][0] for arm in ARMS},
                     "flags": {arm: arms[arm][i][1] for arm in ARMS}})
    return rows


def select(rows, seed=SEED):
    """Disputed gaps, plus seeded controls among document gaps where the reference and both arms agree."""
    def disputed(r):
        known = r["reference"] != "unsure"
        return (known and any(r[arm] != r["reference"] for arm in ARMS)) or r[ARMS[0]] != r[ARMS[1]]
    docs = [r for r in rows if r["kinds"] == ["document", "document"]]
    picked = [dict(r, role="disputed") for r in docs if disputed(r)]
    rng = random.Random(seed)
    for answer, n in CONTROLS.items():
        pool = sorted((r for r in docs if not disputed(r) and r["reference"] == answer),
                      key=lambda r: (r["box"], r["gap"]))
        picked += [dict(r, role="control") for r in rng.sample(pool, min(n, len(pool)))]
    picked.sort(key=lambda r: (r["box"], r["gap"]))
    for k, r in enumerate(picked, 1):
        r["id"] = f"G{k:02d}"
    return picked


def neighbours(item, by_gap, asked):
    """Unasked fields: the gap before and after, with the reference's grouping (or the item that asks it)."""
    out = []
    for gap, where in ((item["gap"] - 1, "before"), (item["gap"] + 1, "after")):
        row = by_gap.get((item["box"], gap))
        if row is None:
            continue
        pair = f"photos {gap} | {gap + 1}"
        if (item["box"], gap) in asked:
            out.append(f"{pair} ({where}): asked separately as {asked[(item['box'], gap)]}")
        elif row["kinds"] != ["document", "document"]:
            kind = row["kinds"][1] if row["kinds"][1] != "document" else row["kinds"][0]
            out.append(f"{pair} ({where}): a {kind} divider photo, fixed")
        else:
            text = {"new": "a new document starts", "same": "continues", "unsure": "the reference is unsure"}
            out.append(f"{pair} ({where}): {text[row['reference']]}")
    return out


def thumb(src, dst, width=1000):
    dst.parent.mkdir(parents=True, exist_ok=True)
    with Image.open(src) as image:
        image = image.convert("RGB")
        if image.width > width:
            image = image.resize((width, round(image.height * width / image.width)))
        image.save(dst, "JPEG", quality=85)


def item_html(item, img, fields):
    e = html.escape
    left, right = item["left"], item["right"]

    def fig(n, cls, cap):
        if n not in img:
            return ""
        return (f'<figure class="{cls}"><img src="{e(img[n])}" alt="photo {n}"><figcaption>{cap} '
                f'<button type="button" class="turn">turn ↻</button></figcaption></figure>')
    radios = "".join(f'<label><input type="radio" name="{item["id"]}" value="{v}"> {e(t)}</label>'
                     for v, t in CHOICES.items())
    unasked = "".join(f"<li>{e(f)}</li>" for f in fields)
    return (f'<section class="case" id="{item["id"]}"><h3>{item["id"]} · {e(item["box"])} '
            f'({e(item["material"])}) · photos {left} | {right}</h3>\n'
            f'<div class="row">{fig(left - 1, "ctx", f"photo {left - 1} (before, context)")}'
            f'<div class="gap">{fig(left, "", f"photo {left} (left)")}{fig(right, "", f"photo {right} (right)")}</div>'
            f'{fig(right + 1, "ctx", f"photo {right + 1} (after, context)")}</div>\n'
            f'<p class="q">Does the right photo start a new document, or continue the left one?</p>'
            f'<div class="choices">{radios}</div>'
            f'<details class="unasked"><summary>Unasked fields (go in as listed)</summary><ul>{unasked}</ul></details>'
            f'<textarea class="note" data-id="{item["id"]}" placeholder="Optional note (read first when scoring; '
            f'it can correct a listed field or drop this item)"></textarea></section>')


def sheet_html(items, imgs, fields):
    n = len(items)
    body = "\n".join(item_html(it, imgs[it["id"]], fields[it["id"]]) for it in items)
    return f"""<!doctype html><html lang="en"><meta charset="utf-8">
<title>Segmentation blind check — {n} gaps</title>
<style>
body{{background:#ede4d5;color:rgba(0,0,0,.8);font:16px "Adelle","Bitter","Rockwell",Georgia,serif;margin:0}}
header{{background:#242424;color:#f6f2eb;border-bottom:3px solid #ce4f25;padding:18px 32px}}
header .k{{color:#ce4f25;font:700 12px "Source Sans 3","Helvetica Neue",Arial,sans-serif;letter-spacing:.08em;
text-transform:uppercase}}
header h1{{font:800 28px "Source Sans 3","Helvetica Neue",Arial,sans-serif;margin:4px 0}}
header p{{font-style:italic;margin:0}}
main{{max-width:1700px;margin:0 auto;padding:16px 32px}}
.intro{{border-left:4px solid #ce4f25;background:#f6f2eb;padding:10px 16px}}
.case{{background:#f6f2eb;border:1px solid #d9d3c7;margin:18px 0;padding:12px 16px}}
h3{{font:800 17px "Source Sans 3","Helvetica Neue",Arial,sans-serif;margin:0 0 8px}}
.row{{display:flex;gap:10px;align-items:flex-start}}
.gap{{display:flex;gap:6px;flex:3;border:4px solid #ce4f25;padding:4px}}
figure{{margin:0;flex:1}}figure.ctx{{flex:.7;opacity:.7}}
img{{width:100%;border:1px solid #bcb5a7;transition:transform .2s}}
figcaption{{font:13px "Source Sans 3",Arial,sans-serif;color:#666}}
.q{{font-weight:bold;margin:10px 0 4px}}.choices label{{margin-right:22px}}
.note{{width:100%;height:46px;margin-top:8px;font:14px Georgia,serif}}
.unasked{{font-size:14px;margin-top:6px}}
footer{{background:#242424;color:#f6f2eb;border-top:4px solid #ce4f25;padding:14px 32px}}
button{{font:700 13px "Source Sans 3",Arial,sans-serif}}
#out{{width:100%;height:120px}}
</style>
<header><div class="k">Archive Suite · segmentation</div><h1>Blind check — {n} gaps on the sealed shelf</h1>
<p>Where should a new document start? About 10 to 15 minutes.</p></header>
<main><div class="intro">
<p>Each question is one gap between two neighbouring photos from three sealed test boxes. The two photos either side of
the gap are framed in orange; the paler photos at the ends are the neighbours, for context only. A boundary has no
word coordinates, so the frame marks the whole junction rather than a place on the page.</p>
<p>Nothing else is shown: no model's answer, no reference, and no hint of why a gap is asked. Some gaps are
controls. Answer from the pages alone. Each question lists, folded, the unasked neighbouring gaps as the reference
groups them; those go in as listed unless a note says otherwise. Pages are shown upright as the models saw them;
use <i>turn</i> if one is not.</p>
<p>Answers and notes save in this browser as you go. When done, press <b>Export</b>: it downloads a file and shows the
same text below to paste into a reply.</p></div>
{body}
</main><footer><button type="button" id="exp">Export</button>
<button type="button" id="imp">Restore from pasted text</button> <span id="cnt"></span>
<textarea id="out"></textarea></footer>
<script>
const K={json.dumps(STORE)},N={n};
let s=JSON.parse(localStorage.getItem(K)||'{{"answers":{{}},"notes":{{}}}}');
const save=()=>{{localStorage.setItem(K,JSON.stringify(s));cnt();}};
function cnt(){{document.getElementById('cnt').textContent=Object.keys(s.answers).length+' of '+N+' answered';}}
function paint(){{
document.querySelectorAll('input[type=radio]').forEach(r=>{{r.checked=s.answers[r.name]===r.value;}});
document.querySelectorAll('textarea.note').forEach(t=>{{t.value=s.notes[t.dataset.id]||'';}});cnt();}}
document.querySelectorAll('input[type=radio]').forEach(r=>r.addEventListener('change',()=>{{
s.answers[r.name]=r.value;save();}}));
document.querySelectorAll('textarea.note').forEach(t=>t.addEventListener('input',()=>{{
if(t.value.trim())s.notes[t.dataset.id]=t.value;else delete s.notes[t.dataset.id];save();}}));
document.querySelectorAll('button.turn').forEach(b=>b.addEventListener('click',()=>{{
const img=b.closest('figure').querySelector('img');const d=((+img.dataset.turn||0)+90)%360;
img.dataset.turn=d;img.style.transform='rotate('+d+'deg)';}}));
document.getElementById('exp').addEventListener('click',()=>{{
const text=JSON.stringify({{sheet:'W46.seg-seed47-blind-check',answers:s.answers,notes:s.notes}},null,1);
document.getElementById('out').value=text;
const a=document.createElement('a');a.href=URL.createObjectURL(new Blob([text],{{type:'application/json'}}));
a.download='seg-seed47-blind-check-answers.json';a.click();}});
document.getElementById('imp').addEventListener('click',()=>{{
try{{const d=JSON.parse(document.getElementById('out').value);s={{answers:d.answers||{{}},notes:d.notes||{{}}}};
save();paint();}}catch(err){{alert('That text is not an exported answer file.');}}}});
paint();
</script></html>
"""


def build(panel=PANEL, out=OUT, seed=SEED):
    frozen = read(panel / "panel.json")
    locals_by_arm = {arm: local_records(panel, arm) for arm in ARMS}
    rows = [r for box in frozen["boxes"] if box["shelf"] == "test" for r in box_gaps(panel, box, locals_by_arm)]
    items = select(rows, seed)
    by_gap = {(r["box"], r["gap"]): r for r in rows}
    asked = {(it["box"], it["gap"]): it["id"] for it in items}
    counts = {r["box"]: r["right"] for r in rows}
    imgs, fields = {}, {}
    for it in items:
        imgs[it["id"]] = {}
        for n in range(it["left"] - 1, it["right"] + 2):
            if 1 <= n <= counts[it["box"]]:
                rel = f"photos/{it['box']}/{n:04d}.jpg"
                if not (out / rel).exists():
                    thumb(panel / "cache" / "thumbs" / "1600" / it["box"] / f"{n}.jpg", out / rel)
                imgs[it["id"]][n] = rel
        fields[it["id"]] = neighbours(it, by_gap, asked)
    out.mkdir(parents=True, exist_ok=True)
    (out / "index.html").write_text(sheet_html(items, imgs, fields), encoding="utf-8")
    key = {"item": "W46.seg-seed47-blind-check", "panel_sha256": digest(frozen), "seed": seed,
           "controls": CONTROLS, "items": [{k: it[k] for k in ("id", "box", "gap", "left", "right", "role",
                                                                 "reference", "routes", *ARMS, "flags")}
                                           for it in items],
           "unasked": fields}
    (out / "key.json").write_text(json.dumps(key, indent=1), encoding="utf-8")
    return items


def score(key, answers, notes=None):
    """Each arm's raw errors on the asked gaps under the owner's rulings, the reference's errors, and the verdict
    the item's rule implies. An unsure or unanswered gap is left out and listed."""
    notes = notes or {}
    tallies = {name: {"errors": 0, "false_splits": 0, "missed_starts": 0} for name in (*ARMS, "reference")}
    ruled, open_ids, rows = 0, [], []
    for it in key["items"]:
        ruling = answers.get(it["id"])
        row = {"id": it["id"], "box": it["box"], "gap": it["gap"], "role": it["role"], "owner": ruling,
               "note": notes.get(it["id"]), "reference": it["reference"], **{arm: it[arm] for arm in ARMS}}
        rows.append(row)
        if ruling not in ("new", "same"):
            open_ids.append(it["id"])
            continue
        ruled += 1
        for name in (*ARMS, "reference"):
            said = it[name]
            if said in ("new", "same") and said != ruling:
                tallies[name]["errors"] += 1
                tallies[name]["false_splits" if said == "new" else "missed_starts"] += 1
    disputed = [r for r in rows if r["role"] == "disputed"]
    # The decisive gap: seed-47's extra split, where seed-47 says new and both shipped-c1 and the reference say same.
    extra = [r for r in disputed if r["seed-47"] == "new" and r["shipped-c1"] == "same" and r["reference"] == "same"]
    real_extra = [r for r in extra if r["owner"] == "same"]
    c1, s47 = tallies["shipped-c1"]["errors"], tallies["seed-47"]["errors"]
    if open_ids and any(r["id"] in open_ids for r in disputed):
        verdict = "open: a disputed gap is unanswered or unsure"
    elif real_extra and s47 > c1:
        verdict = "keep shipped-c1: seed-47's extra split is a real error and nothing offsets it"
    else:
        verdict = "ask the owner: the reference is wrong at the extra split, or seed-47's errors are offset"
    return {"ruled": ruled, "open": open_ids, "tallies": tallies, "extra_split": [r["id"] for r in extra],
            "extra_split_confirmed": [r["id"] for r in real_extra], "verdict": verdict,
            "notes_first": {k: v for k, v in notes.items() if v}, "rows": rows}


def cmd_sheet(a):
    items = build(Path(a.panel), Path(a.out))
    roles = {role: sum(it["role"] == role for it in items) for role in ("disputed", "control")}
    print(f"{len(items)} gaps {roles} -> {Path(a.out) / 'index.html'}")


def cmd_score(a):
    key = json.loads((Path(a.out) / "key.json").read_text())
    data = json.loads(Path(a.answers).read_text())
    result = score(key, data.get("answers", {}), data.get("notes", {}))
    (Path(a.out) / "rulings.json").write_text(json.dumps(result, indent=1), encoding="utf-8")
    print(json.dumps({k: v for k, v in result.items() if k != "rows"}, indent=1))


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--out", default=str(OUT))
    sub = p.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("sheet")
    s.add_argument("--panel", default=str(PANEL))
    s.set_defaults(fn=cmd_sheet)
    f = sub.add_parser("score")
    f.add_argument("answers")
    f.set_defaults(fn=cmd_score)
    a = p.parse_args()
    return a.fn(a)


if __name__ == "__main__":
    sys.exit(main())
