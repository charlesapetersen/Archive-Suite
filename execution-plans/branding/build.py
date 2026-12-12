#!/usr/bin/env python3
"""Build the owner review page for W50.rc-branding-proposals.

Reads icons/I*/meta.json + SVGs, names.json, screen.json and domains.json and writes
index.html. Serve the folder over loopback and open it in a browser:

  python3 execution-plans/branding/build.py
  python3 -m http.server 8765 --bind 127.0.0.1 --directory execution-plans/branding
  open http://127.0.0.1:8765/

Choices are kept in the browser (localStorage) and exported with "Download choices".
"""
import html
import json
from pathlib import Path
from urllib.parse import quote, quote_plus

HERE = Path(__file__).resolve().parent
APPS = ["suite", "capture", "processor", "reader", "notes"]
LABEL = {"suite": "Suite", "capture": "Capture", "processor": "Processor", "reader": "Reader", "notes": "Notes"}
MAC_APPS = ["suite", "processor", "reader", "notes"]
SEV = {"high": "High", "medium": "Medium", "low": "Low", "unknown": "Not found / unverified"}
e = html.escape


def slug(name):
    return "".join(c for c in name.lower() if c.isalnum())


def icon(set_id, app):
    return f"icons/{set_id}/{app}.svg"


def mac(src, px, alt=""):
    return f'<span class="mac" style="--s:{px}px"><img src="{src}" alt="{e(alt)}" loading="lazy"></span>'


def ios(src, px, alt=""):
    return f'<span class="ios" style="--s:{px}px"><img src="{src}" alt="{e(alt)}" loading="lazy"></span>'


def droid(src, px, shape, alt=""):
    return f'<span class="droid {shape}" style="--s:{px}px"><img src="{src}" alt="{e(alt)}" loading="lazy"></span>'


def review(key):
    opts = "".join(
        f'<label class="pill"><input type="radio" name="{key}" value="{v}"><span>{t}</span></label>'
        for v, t in (("keep", "Keep"), ("maybe", "Maybe"), ("drop", "Drop")))
    return (f'<div class="review" data-key="{key}"><span class="kicker">Your call</span>{opts}'
            f'<textarea data-note="{key}" placeholder="Notes (optional): what to change, combine or keep"></textarea></div>')


def icon_card(meta):
    sid = meta["id"]
    follows = f' · follows naming approach <a href="#{meta["follows_name"]}">{meta["follows_name"]}</a>' if meta.get("follows_name") else " · not tied to a name"
    motifs = "".join(f"<li><b>{LABEL[a]}</b>: {e(meta['motifs'].get(a, ''))}</li>" for a in APPS)
    hero = lambda bg: (f'<div class="stage {bg}">' + "".join(
        f'<figure>{mac(icon(sid, a), 128, LABEL[a])}<figcaption>{LABEL[a]}</figcaption></figure>' for a in APPS) + "</div>")
    dock = lambda bg: (f'<div class="stage dock {bg}">' + "".join(
        f'<div class="sizes">' + "".join(mac(icon(sid, a), px, LABEL[a]) for px in (16, 32, 64)) + f'<small>{LABEL[a]}</small></div>'
        for a in MAC_APPS) + "</div>")
    filler = '<span class="ios filler" style="--s:60px"></span>'
    home = lambda bg: (f'<div class="phone {bg}"><div class="grid">' + filler * 2
                       + f'<figure>{ios(icon(sid, "capture"), 60, "Capture")}<figcaption>Capture</figcaption></figure>'
                       + filler * 5 + '</div></div>')
    android = lambda bg: (f'<div class="stage {bg}">' + "".join(
        f'<figure>{droid(icon(sid, "capture"), 48, shape)}<figcaption>{name}</figcaption></figure>'
        for shape, name in (("circle", "Circle"), ("squircle", "Squircle"), ("rsquare", "Rounded square")))
        + f'<figure>{droid(icon(sid, "capture"), 108, "circle")}<figcaption>Large, circle</figcaption></figure>'
        + f'<figure><span class="safe" style="--s:108px"><img src="{icon(sid, "capture")}" alt=""></span>'
        f'<figcaption>Full layer: dashed = what a mask can show</figcaption></figure></div>')
    return f'''
<section class="card" id="{sid}">
  <div class="card-head"><span class="kicker">{sid} · {e(meta["genre"])}</span>
  <h3>{e(meta["name"])}</h3><p class="sub">{e(meta["description"])}<span class="dim">{follows}</span></p></div>
  <h4>Large (Finder, Launchpad, About box), macOS mask, light and dark</h4>
  {hero("light")}{hero("dark")}
  <h4>macOS Dock and Finder sizes: 16, 32 and 64 px (the four Mac apps)</h4>
  <div class="pair">{dock("light")}{dock("dark")}</div>
  <h4>Capture on iPhone (60 pt home screen) and Android (48 dp in three launcher masks)</h4>
  <div class="pair">{home("light")}{home("dark")}</div>
  {android("light")}{android("dark")}
  <details><summary>What each icon shows</summary><ul class="motifs">{motifs}</ul></details>
  {review("icon-" + sid)}
</section>'''


def search_links(name, domains):
    q = quote_plus(f'"{name}"')
    links = [
        ("USPTO search", "https://tmsearch.uspto.gov/search/search-information"),
        ("Justia marks", f"https://trademarks.justia.com/search?q={quote_plus(name)}"),
        ("App Store", f"https://www.google.com/search?q=site%3Aapps.apple.com+{q}"),
        ("Google Play", f"https://play.google.com/store/search?q={quote(name)}&c=apps"),
    ]
    out = " · ".join(f'<a href="{u}" target="_blank" rel="noopener">{t}</a>' for t, u in links)
    for suffix in ("", "app"):
        d = f"{slug(name)}{suffix}.com"
        info = domains.get(d, {"status": "unknown"})
        word = {"registered": f"taken{(' ' + info['created'][:4]) if info.get('created') else ''}",
                "unregistered": "free", "unknown": "?"}[info["status"]]
        out += f' · <a href="https://www.whois.com/whois/{d}" target="_blank" rel="noopener">{d}</a> <span class="dom {info["status"]}">{word}</span>'
    return out


def name_card(a, screen, domains):
    rows = []
    for role in APPS:
        n = a["names"][role]
        s = screen.get(n, {"severity": "unknown", "summary": "Not screened.", "links": []})
        found = "".join(f'<li><a href="{u}" target="_blank" rel="noopener">{e(t)}</a></li>' for t, u in s["links"])
        rows.append(f'''<tr><td class="role">{LABEL[role]}</td><td class="nm">{e(n)}</td>
<td><span class="sev {s["severity"]}">{SEV[s["severity"]]}</span></td>
<td>{e(s["summary"])}{f'<ul class="found">{found}</ul>' if found else ''}<div class="search">{search_links(n, domains)}</div></td></tr>''')
    return f'''
<section class="card" id="{a["id"]}">
  <div class="card-head"><span class="kicker">{a["id"]} · {e(a["pattern"])}</span>
  <h3>{e(a["title"])}</h3>
  <p class="lineup">{" · ".join(f"<b>{e(a['names'][r])}</b>" for r in APPS)}</p></div>
  <div class="two"><div><h4>Why it fits</h4><p>{e(a["rationale"])}</p></div>
  <div><h4>Trade-offs</h4><p>{e(a["tradeoffs"])}</p></div></div>
  <h4>First-pass conflict screen</h4>
  <table class="screen"><thead><tr><th>App</th><th>Name</th><th>Conflict risk</th><th>What the screen found, and links to check it yourself</th></tr></thead>
  <tbody>{"".join(rows)}</tbody></table>
  {review("name-" + a["id"])}
</section>'''


def current_block():
    cur = HERE / "icons" / "current"
    if not cur.exists():
        return ""
    figs = "".join(
        f'<figure><img class="plain" src="icons/current/{p.name}" alt="" width="96" height="96"><figcaption>{e(p.stem.split("-", 1)[1].replace("-", " ").title())}</figcaption></figure>'
        for p in sorted(cur.glob("*.png")))
    return f'<div class="note"><b>For comparison, today\'s icons</b> (as shipped in the beta; there is no suite icon yet). Shown unmasked.<div class="stage light">{figs}</div></div>'


def main():
    metas = sorted((json.loads(p.read_text()) for p in HERE.glob("icons/I*/meta.json")), key=lambda m: int(m["id"][1:]))
    approaches = json.loads((HERE / "names.json").read_text())["approaches"]
    scr = json.loads((HERE / "screen.json").read_text())
    dom = {d["domain"]: d for d in json.loads((HERE / "domains.json").read_text())["domains"]}
    overview = "".join(
        f'<tr><th><a href="#{m["id"]}">{m["id"]}</a> {e(m["name"])}<small>{e(m["genre"])}</small></th>'
        + "".join(f'<td>{mac(icon(m["id"], a), 64, LABEL[a])}</td>' for a in APPS) + "</tr>" for m in metas)
    name_overview = "".join(
        f'<tr><th><a href="#{a["id"]}">{a["id"]}</a> {e(a["title"])}</th>'
        + "".join(f'<td>{e(a["names"][r])} <span class="dot {scr["names"].get(a["names"][r], {}).get("severity", "unknown")}"></span></td>' for r in APPS)
        + "</tr>" for a in approaches)
    page = TEMPLATE.format(
        overview=overview, name_overview=name_overview, current=current_block(),
        icon_cards="".join(icon_card(m) for m in metas),
        name_cards="".join(name_card(a, scr["names"], dom) for a in approaches),
        method=e(scr["method"]), screened=e(scr["screened_on"]))
    (HERE / "index.html").write_text(page)
    print("wrote", HERE / "index.html", f"({len(metas)} icon sets, {len(approaches)} naming approaches)")


TEMPLATE = """<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Archive Suite branding review</title>
<link rel="preconnect" href="https://fonts.googleapis.com"><link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link href="https://fonts.googleapis.com/css2?family=Bitter:ital,wght@0,400;0,500;1,400&family=Source+Sans+3:wght@400;600;700;800&display=swap" rel="stylesheet">
<style>
:root{{--bg:#ede4d5;--tan:#f6f2eb;--light-tan:#d9d3c7;--dark-tan:#bcb5a7;--rule:rgba(0,0,0,.16);--dark-grey:#242424;--light-grey:#333;--ink:rgba(0,0,0,.8);--dim:#666;--orange:#ce4f25;--light-orange:#d1765b;--blue:#229fe2;--hit:#f6e2c2;--warn:#9a5512;
--serif:"Adelle","Bitter","Rockwell",Georgia,serif;--sans:"Adelle Sans","Source Sans 3","Helvetica Neue",Arial,sans-serif}}
html{{background:var(--bg);color:var(--ink)}}body{{margin:0;font:400 16px/1.55 var(--serif)}}
a{{color:#1b7fb6}}.wrap{{max-width:1180px;margin:0 auto;padding:0 1.4rem}}
.mast{{background:var(--dark-grey);color:#fff;border-bottom:3px solid var(--orange);padding:1.5rem 0 1.3rem}}
.mast-kicker,.kicker{{font:700 .8rem/1.1 var(--sans);text-transform:uppercase;letter-spacing:.08em;color:var(--orange);display:block;margin-bottom:.35rem}}
.mast-kicker{{color:#f07c55}}.mast h1{{font:800 2.1rem/1.1 var(--sans);margin:0}}
.h1sub{{display:block;margin-top:.3rem;font:italic 400 1.1rem/1.3 var(--serif);color:var(--light-tan)}}
.mast-nav{{display:flex;flex-wrap:wrap;gap:1.2rem;margin-top:1rem;font:600 .85rem/1 var(--sans);text-transform:uppercase;letter-spacing:.06em}}
.mast-nav a{{color:#fff;text-decoration:none;border-bottom:2px solid transparent}}.mast-nav a:hover{{border-color:var(--orange)}}
h2{{font:800 1.6rem/1.2 var(--sans);margin:2.4rem 0 .8rem}}h2::before{{content:"";display:block;width:40px;height:8px;background:var(--light-grey);margin-bottom:.6rem}}
h3{{font:800 1.35rem/1.2 var(--sans);margin:0}}h4{{font:700 .78rem/1.2 var(--sans);text-transform:uppercase;letter-spacing:.06em;color:var(--dim);margin:1.2rem 0 .5rem}}
.sub{{font-style:italic;margin:.3rem 0 0}}.dim{{color:var(--dim);font-style:normal}}
.note{{border-left:4px solid var(--orange);background:var(--tan);padding:.8rem 1rem;margin:1rem 0}}
.card{{background:var(--tan);border:1px solid var(--light-tan);border-radius:0;padding:1.2rem 1.3rem;margin:1.2rem 0}}
.stage{{display:flex;flex-wrap:wrap;gap:1.4rem;align-items:flex-end;padding:1rem 1.2rem;margin:.4rem 0}}
.stage.light{{background:#e9e9ec}}.stage.dark{{background:#1d1d20;color:#ddd}}
figure{{margin:0;text-align:center}}figcaption{{font:600 .75rem/1.2 var(--sans);margin-top:.35rem}}
.pair{{display:grid;grid-template-columns:1fr 1fr;gap:.8rem}}
.dock .sizes{{display:flex;align-items:flex-end;gap:.6rem}}.dock small{{font:600 .7rem var(--sans);opacity:.7}}
/* macOS: 1024 canvas, 824 body, continuous-corner approximation, Big Sur drop shadow */
.mac{{display:inline-block;width:var(--s);height:var(--s);padding:calc(var(--s)*.0977);box-sizing:border-box}}
.mac img{{width:100%;height:100%;display:block;border-radius:22.4%;box-shadow:0 calc(var(--s)*.012) calc(var(--s)*.03) rgba(0,0,0,.35)}}
.ios{{display:inline-block;width:var(--s);height:var(--s);border-radius:22.37%;overflow:hidden}}.ios img{{width:100%;height:100%;display:block}}
.ios.filler{{background:rgba(255,255,255,.28)}}.phone.light .ios.filler{{background:rgba(0,0,0,.12)}}
.phone{{border-radius:28px;padding:1.2rem 1rem;margin:.4rem 0}}.phone.light{{background:linear-gradient(160deg,#cfe3f3,#f2e7da)}}.phone.dark{{background:linear-gradient(160deg,#1a2238,#3a2340);color:#fff}}
.phone .grid{{display:grid;grid-template-columns:repeat(4,60px);gap:1rem 1.6rem;justify-content:center}}.phone figcaption{{font:500 .68rem var(--sans)}}
/* Android adaptive: the 1024 canvas is the 108 dp layer; a mask shows the central 72 dp */
.droid{{display:inline-block;width:var(--s);height:var(--s);overflow:hidden;position:relative}}
.droid img{{position:absolute;width:150%;height:150%;left:-25%;top:-25%}}
.droid.circle{{border-radius:50%}}.droid.squircle{{border-radius:32%}}.droid.rsquare{{border-radius:16%}}
.safe{{display:inline-block;width:var(--s);height:var(--s);position:relative}}.safe img{{width:100%;height:100%}}
.safe::after{{content:"";position:absolute;inset:16.7%;border:2px dashed #fff;outline:1px solid rgba(0,0,0,.45);border-radius:50%}}
img.plain{{display:block}}
.motifs{{margin:.4rem 0;padding-left:1.2rem}}details summary{{cursor:pointer;font:600 .85rem var(--sans)}}
.review{{display:flex;flex-wrap:wrap;align-items:center;gap:.5rem;border-top:1px solid var(--light-tan);margin-top:1rem;padding-top:.8rem}}
.review .kicker{{margin:0 .5rem 0 0}}.review textarea{{flex:1 1 100%;min-height:3.2em;font:400 .95rem var(--serif);border:1px solid var(--dark-tan);background:#fff;padding:.4rem .5rem}}
.pill input{{position:absolute;opacity:0}}.pill span{{display:inline-block;padding:.3rem .95rem;border-radius:4em;border:1px solid var(--dark-tan);font:700 .82rem var(--sans);cursor:pointer;background:#fff}}
.pill input:checked+span{{background:var(--orange);border-color:var(--orange);color:#fff}}.pill input:focus-visible+span{{outline:2px solid var(--blue)}}
table{{border-collapse:collapse;width:100%}}.overview td,.overview th{{padding:.2rem .4rem;border-bottom:1px solid var(--light-tan);text-align:left;vertical-align:middle}}
.overview th{{font:700 .85rem/1.2 var(--sans)}}.overview th small{{display:block;font-weight:400;color:var(--dim)}}
.names td{{font-size:.92rem}}
.screen th{{font:700 .75rem var(--sans);text-transform:uppercase;letter-spacing:.05em;text-align:left;border-bottom:2px solid var(--light-grey);padding:.3rem}}
.screen td{{border-bottom:1px solid var(--light-tan);padding:.45rem .3rem;vertical-align:top;font-size:.92rem}}
.screen .role{{font:700 .8rem var(--sans);color:var(--dim)}}.screen .nm{{font:800 1rem var(--sans);white-space:nowrap}}
.found{{margin:.2rem 0;padding-left:1.1rem;font-size:.85rem}}.search{{font:400 .8rem var(--sans);color:var(--dim);margin-top:.25rem}}
.sev{{font:700 .72rem var(--sans);padding:.12rem .5rem;border-radius:4em;white-space:nowrap;color:#fff}}
.sev.high,.dot.high{{background:#b3261e}}.sev.medium,.dot.medium{{background:var(--warn)}}.sev.low,.dot.low{{background:#3d7a3a}}.sev.unknown,.dot.unknown{{background:#8a8378}}
.dot{{display:inline-block;width:.6rem;height:.6rem;border-radius:50%;vertical-align:middle}}
.dom{{font-weight:700}}.dom.unregistered{{color:#3d7a3a}}.dom.registered{{color:var(--warn)}}
.two{{display:grid;grid-template-columns:1fr 1fr;gap:1.2rem}}.two p{{margin:.2rem 0}}.lineup{{margin:.4rem 0 0;font-family:var(--sans)}}
.bar{{position:sticky;top:0;z-index:5;background:var(--light-grey);color:#fff;font:600 .85rem var(--sans);padding:.5rem 0}}
.bar .wrap{{display:flex;gap:1rem;align-items:center;flex-wrap:wrap}}.bar button,.bar label.btn{{font:700 .8rem var(--sans);border-radius:4em;border:0;padding:.35rem .9rem;background:var(--orange);color:#fff;cursor:pointer}}
footer{{background:var(--dark-grey);color:#ddd;border-top:4px solid var(--orange);margin-top:3rem;padding:1.4rem 0;font-size:.92rem}}footer a{{color:#56b3e6}}
@media (max-width:820px){{.pair,.two{{grid-template-columns:1fr}}}}
</style></head><body>
<header class="mast"><div class="wrap"><span class="mast-kicker">Archive Suite · branding review · W50.rc-branding-proposals</span>
<h1>Ten icon sets and ten naming systems</h1><span class="h1sub">Mockups to choose from before the 1.0 names and icons are settled. Nothing in the apps has changed.</span>
<nav class="mast-nav"><a href="#how">How to use</a><a href="#icons">Icon sets</a><a href="#names">Naming systems</a><a href="#method">Method</a></nav></div></header>
<div class="bar"><div class="wrap"><span id="tally">No calls yet</span><button id="dl">Download choices</button><label class="btn">Restore choices<input id="ul" type="file" accept="application/json" hidden></label><span id="saved" style="opacity:.75"></span></div></div>
<main class="wrap">
<h2 id="how">How to use this page</h2>
<div class="note">Each icon set and each naming system has its own box at the bottom: mark it <b>Keep</b>, <b>Maybe</b> or <b>Drop</b>, and add a note if you want something changed or combined (for example "set I4's letters with set I9's colours"). Your marks save in this browser as you go. When you are done, press <b>Download choices</b> and leave the file in Downloads; the follow-up item (<code>W50.rc-branding-trademark-icons</code>) reads it, narrows to your keeps, and only then touches the apps.
<br><br>Icons and names are independent: an icon set may follow one naming system (I6 follows N2, I10 follows N10) but any icon style can be redrawn for any name. The conflict screen is a <b>first pass</b> by web search, not a legal clearance; red means "a same-field product already uses this", not "illegal".</div>
{current}
<h2 id="icons">Icon sets at a glance</h2>
<table class="overview"><tbody>{overview}</tbody></table>
<h2>Icon sets in detail</h2>
{icon_cards}
<h2 id="names">Naming systems at a glance</h2>
<p>Order in every row: Suite · Capture · Processor · Reader · Notes. Dots: <span class="dot high"></span> high, <span class="dot medium"></span> medium, <span class="dot low"></span> low, <span class="dot unknown"></span> nothing found or unverified.</p>
<table class="overview names"><tbody>{name_overview}</tbody></table>
<h2>Naming systems in detail</h2>
{name_cards}
<h2 id="method">Method and limits</h2>
<div class="note"><p><b>Icons.</b> Drawn as SVG by Claude Sonnet subagents at $0 (subscription), one 1024-unit full-bleed square per app, the motif kept inside the central ~620 units. The page applies each platform's mask: macOS draws the 824-unit body with rounded corners and a drop shadow; iPhone clips to its rounded square; Android treats the canvas as the 108 dp adaptive layer and shows its central 72 dp through circle, squircle and rounded-square launcher masks. Corner shapes are close CSS approximations of Apple's continuous corners, good enough to judge, not pixel-exact. Textured sets use SVG filters that can look slightly different between Safari and Chrome.</p>
<p><b>Names.</b> {method} Screened {screened}. Domains: <code>whois</code> on each <i>name</i>.com and <i>name</i>app.com ("free" means unregistered on that date; .app could not be checked from this Mac). A name rated low still needs the full clearance in W50.rc-branding-trademark-icons before release.</p>
<p><b>Rebuild.</b> <code>python3 execution-plans/branding/build.py</code>; domains: <code>screen_names.py</code>.</p></div>
</main>
<footer><div class="wrap">Archive Suite · branding review page, generated by <code>execution-plans/branding/build.py</code>. Mockups only: no app source, asset catalogue, bundle name or release asset was changed.</div></footer>
<script>
const KEY='archive-suite-branding-2026-12';
const load=()=>{{try{{return JSON.parse(localStorage.getItem(KEY))||{{}}}}catch(_){{return {{}}}}}};
let st=load();
function apply(){{document.querySelectorAll('.review').forEach(r=>{{const k=r.dataset.key,v=st[k]||{{}};
 r.querySelectorAll('input').forEach(i=>i.checked=(i.value===v.call));r.querySelector('textarea').value=v.note||'';}});tally();}}
function tally(){{const c={{keep:0,maybe:0,drop:0}};Object.values(st).forEach(v=>{{if(v.call)c[v.call]++}});
 const n=document.querySelectorAll('.review').length,done=Object.values(st).filter(v=>v.call).length;
 document.getElementById('tally').textContent=`${{done}} of ${{n}} marked · keep ${{c.keep}} · maybe ${{c.maybe}} · drop ${{c.drop}}`;}}
function save(){{st.__saved=new Date().toISOString();localStorage.setItem(KEY,JSON.stringify(st));
 document.getElementById('saved').textContent='Saved in this browser '+new Date().toLocaleTimeString();delete st.__saved;tally();}}
let t;document.addEventListener('change',ev=>{{const r=ev.target.closest('.review');if(!r||ev.target.type!=='radio')return;
 (st[r.dataset.key]=st[r.dataset.key]||{{}}).call=ev.target.value;save();}});
document.addEventListener('input',ev=>{{if(!ev.target.dataset.note)return;const k=ev.target.dataset.note;
 (st[k]=st[k]||{{}}).note=ev.target.value;clearTimeout(t);t=setTimeout(save,800);}});
document.getElementById('dl').onclick=()=>{{const out={{item:'W50.rc-branding-proposals',exported:new Date().toISOString(),calls:st}};
 const a=document.createElement('a');a.href=URL.createObjectURL(new Blob([JSON.stringify(out,null,1)],{{type:'application/json'}}));
 a.download='branding-choices.json';a.click();}};
document.getElementById('ul').onchange=ev=>{{const f=ev.target.files[0];if(!f)return;f.text().then(s=>{{const d=JSON.parse(s);st=d.calls||d;save();apply();}});}};
apply();
</script></body></html>
"""

if __name__ == "__main__":
    main()
