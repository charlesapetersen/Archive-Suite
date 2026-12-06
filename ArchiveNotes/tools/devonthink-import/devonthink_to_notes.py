#!/usr/bin/env python3
"""DEVONthink -> Archive Notes native library converter (reference implementation).

Reads a frozen DEVONthink JXA extraction manifest + textutil HTML sidecars and builds a native
Archive Notes `.archivenotes` package:
- `.archive-suite-root.json` (`kind: "notes"`)
- Native `<mark>` yellow highlights (excluding white `#ffffff` backgrounds), `<u>` underlines,
  `<s>` strikethrough, `<sup>`/`<sub>`, and clean merged bold/italic (no `****` runs)
- In-place native source-block chips (`note-passage`, `reader-doc`, `zotero-item`) placed where
  the original links sat (never moved to the top of the note)
- Durable `archivereader://reveal?...` links resolved by stable filename/stem against an
  Archival Photos index, including cross-DB photo links from a separate Photo Database manifest
- Full Zotero capture (hyperlinks, plain-text `zotero://`, Scannable Cites, URL/Comment fields)
  canonicalized to `library: library` + `zotero://select/library/items/<KEY>`, stripping raw
  `zotero://` and `{ | ... |zu:... }` clutter from the body
- Repair of broken spaced `x- devonthink-item://` links (spaces in scheme or UUID)
- Lexicon-verified Viterbi repair for PDF-copy split-spacing OCR runs (e.g. `E c o n o m y`)
- Native `date_precision: decade` for decade aliases (`1920s`, `1960s`, etc.)
- Skips DEVONthink `Trash` (and `/Trash/...` folders) and empty `Template` + `Copy` placeholders
- Maps `10 Good Note Excerpts` -> 2* and `12 Best Note Excerpts` -> 3*, keeping user numbered tags

Reference record: `execution-plans/devonthink-import.md` §13 (2026-12-05).
"""
from __future__ import annotations

import argparse
import json
import math
import os
import re
import shutil
import sqlite3
import subprocess
import time
import unicodedata
import urllib.parse
import uuid
from collections import Counter
from dataclasses import dataclass
from html.parser import HTMLParser
from pathlib import Path

EXCERPT_CONTROL_TAGS = {
    "0 Note Excerpts",
    "10 Good Note Excerpts",
    "12 Best Note Excerpts",
}

MONTHS = {
    "jan": "01", "january": "01",
    "feb": "02", "february": "02",
    "mar": "03", "march": "03",
    "apr": "04", "april": "04",
    "may": "05",
    "jun": "06", "june": "06",
    "jul": "07", "july": "07",
    "aug": "08", "august": "08",
    "sep": "09", "sept": "09", "september": "09",
    "oct": "10", "october": "10",
    "nov": "11", "november": "11",
    "dec": "12", "december": "12",
}

ZOTERO_MODERN_RE = re.compile(r"zotero://(select|open-pdf|open)/(library|groups/(\d+))/items/([A-Z0-9]{8})(?:[^\s\)\]>\"']*)?", re.I)
ZOTERO_LEGACY_RE = re.compile(r"zotero://(select|open-pdf|open)/items/(\d+)_([A-Z0-9]{8})(?:[^\s\)\]>\"']*)?", re.I)
ZOTERO_BARE_RE = re.compile(r"zotero://(select|open-pdf|open)/items/([A-Z0-9]{8})(?:[^\s\)\]>\"']*)?", re.I)
SCANNABLE_CITE_RE = re.compile(r"\{[^{}]*\|z([ug]):(\d+):([A-Z0-9]{8})[^{}]*\}", re.I)
DT_ITEM_RE = re.compile(
    r"x\s*-\s*devonthink\s*-\s*item\s*:\s*/\s*/\s*"
    r"([0-9A-Fa-f]{8}\s*-\s*[0-9A-Fa-f]{4}\s*-\s*[0-9A-Fa-f]{4}\s*-\s*[0-9A-Fa-f]{4}\s*-\s*[0-9A-Fa-f]{12})"
    r"(?:[^\s\)\]>\"']*)?",
    re.I,
)


def norm_key(s: str) -> str:
    s = unicodedata.normalize("NFC", s).replace("\u00a0", " ")
    return re.sub(r"\s+", " ", s).strip().lower()


def norm_stem(fn: str) -> str:
    stem = os.path.splitext(fn)[0]
    s = norm_key(stem)
    s = re.sub(r"\bimg\b", "", s)
    s = re.sub(r"[—–-]+", "-", s)
    return re.sub(r"\s+", " ", s).strip()


class SplitSpacingRepairer:
    """Lexicon-verified Viterbi repair for PDF-copy split-spacing OCR runs."""

    TOKEN_RUN_RE = re.compile(
        r"(?<![A-Za-z])"
        r"(?:[A-Za-z]{2,8}[ ])?"
        r"(?:[A-Za-z](?:[ ]?[’'])?[ ]){3,}"
        r"[A-Za-z]"
        r"(?:[ ][’'][ ]?[A-Za-z])*"
        r"(?:[ ][A-Za-z](?:[ ]?[’'])?)*"
        r"(?:[ ][A-Za-z]{2,6})?"
        r"(?![A-Za-z])"
    )

    COMMON_HIGH_FREQ = {
        "the", "of", "and", "to", "a", "in", "is", "it", "you", "that", "he", "was", "for", "on", "are",
        "as", "with", "his", "they", "i", "at", "be", "this", "have", "from", "or", "one", "had", "by",
        "word", "but", "not", "what", "all", "were", "we", "when", "your", "can", "said", "there", "use",
        "an", "each", "which", "she", "do", "how", "their", "if", "will", "up", "other", "about", "out",
        "many", "then", "them", "these", "so", "some", "her", "would", "make", "like", "him", "into",
        "time", "has", "look", "two", "more", "could", "go", "see", "no", "way", "been", "who", "its",
        "now", "find", "long", "down", "day", "did", "get", "come", "made", "may", "part", "lay", "top",
        "new", "york", "only", "still", "most", "found", "our", "don't", "won't", "can't", "didn't",
        "doesn't", "isn't", "wasn't", "haven't", "hasn't", "wouldn't", "couldn't", "shouldn't",
        "mba", "mbas", "phd", "mit", "ibm", "ama", "mos", "us", "uk", "dc", "ny", "sf", "hp", "ti", "ge", "gm",
        "students", "nation", "programs", "harvard", "business", "review", "economy", "management",
        "systems", "organization", "week", "way", "built",
    }

    def __init__(self, corpus_texts: list[str] | None = None):
        self.freq: Counter = Counter()
        dict_path = Path("/usr/share/dict/words")
        if dict_path.exists():
            with dict_path.open("r", encoding="utf-8", errors="ignore") as f:
                for line in f:
                    w = line.strip()
                    if len(w) >= 2 and w.isalpha():
                        self.freq[w.lower()] += 2
        for bad in ("ifyou", "layin", "ofthe", "inthe", "tothe", "andthe", "forthe", "onthe", "newyork", "businessweek"):
            self.freq.pop(bad, None)

        if corpus_texts:
            for txt in corpus_texts:
                for w in re.findall(r"[A-Za-z][A-Za-z’']{1,24}", txt):
                    if re.search(r"[a-z][A-Z]", w):
                        continue
                    wl = w.lower().replace("’", "'")
                    self.freq[wl] += 8

        for cw in self.COMMON_HIGH_FREQ:
            self.freq[cw] = max(self.freq[cw], 8000)
        for sw in ("a", "i"):
            self.freq[sw] = max(self.freq[sw], 12000)

        self.total = max(1, sum(self.freq.values()))
        self.repairs_log: list[tuple[str, str]] = []

    def _is_known(self, w: str) -> bool:
        wl = w.lower().replace("’", "'")
        if wl in self.freq:
            return True
        if wl.endswith("'s") and len(wl) >= 4 and wl[:-2] in self.freq:
            return True
        if wl.endswith("s") and len(wl) >= 4 and wl[:-1] in self.freq:
            return True
        if wl.endswith("ed") and len(wl) >= 5 and (wl[:-2] in self.freq or wl[:-1] in self.freq):
            return True
        if wl.endswith("ing") and len(wl) >= 6 and (wl[:-3] in self.freq or (wl[:-3] + "e") in self.freq):
            return True
        return False

    def _viterbi(self, letters: str) -> tuple[str, float]:
        n = len(letters)
        low = letters.lower().replace("’", "'")
        dp = [(-1e18, 0)] * (n + 1)
        dp[0] = (0.0, 0)
        for i in range(1, n + 1):
            for j in range(max(0, i - 22), i):
                w = low[j:i]
                orig = letters[j:i]
                if re.search(r"[a-z][A-Z]", orig):
                    continue
                if re.match(r"^[A-Z]{2,}[a-z]", orig):
                    continue
                base = w
                if w not in self.freq:
                    if w.endswith("'s") and len(w) >= 4:
                        base = w[:-2]
                    elif w.endswith("s") and len(w) >= 4:
                        base = w[:-1]
                c = self.freq.get(w, 0) or self.freq.get(base, 0)
                if c > 0:
                    score = math.log(c / self.total)
                    if len(w) == 1 and w not in ("a", "i"):
                        score -= 14.0
                    if j > 0 and orig[0].isupper() and letters[j - 1].islower():
                        score += 3.5
                    if orig.isupper() and 2 <= len(orig) <= 4 and (j == 0 or not letters[j - 1].isupper()):
                        score += 3.0
                    if w.endswith("'s") and self.freq.get(base, 0) > 0:
                        score += 1.5
                else:
                    score = -20.0 if len(w) == 1 else (-15.0 - 2.5 * len(w))
                cand = dp[j][0] + score
                if cand > dp[i][0]:
                    dp[i] = (cand, j)
        parts: list[str] = []
        idx = n
        while idx > 0:
            prev = dp[idx][1]
            parts.append(letters[prev:idx])
            idx = prev
        parts.reverse()
        known_chars = sum(len(w) for w in parts if self._is_known(w))
        return " ".join(parts), known_chars / max(1, n)

    def repair_text(self, text: str, stats: Counter) -> str:
        def _repl(m: re.Match) -> str:
            raw = m.group(0)
            toks = raw.split(" ")
            prefix = ""
            suffix = ""
            if len(toks) > 4 and len(toks[0]) >= 2:
                seg_all, cov_all = self._viterbi("".join(toks))
                first_w = seg_all.split()[0] if seg_all else ""
                if not (len(first_w) > len(toks[0]) and cov_all >= 0.85):
                    prefix = toks[0] + " "
                    toks = toks[1:]
            if len(toks) > 4 and len(toks[-1]) >= 2:
                seg_rest, cov_rest = self._viterbi("".join(toks))
                last_w = seg_rest.split()[-1] if seg_rest else ""
                if not (len(last_w) > len(toks[-1]) and cov_rest >= 0.85):
                    suffix = " " + toks[-1]
                    toks = toks[:-1]
            singles = sum(1 for t in toks if len(t) == 1 and t.isalpha())
            if singles < 4:
                return raw
            collapsed = "".join(toks)
            seg, cov = self._viterbi(collapsed)
            if cov < 0.85:
                return raw
            fixed = prefix + seg + suffix
            if fixed != raw:
                stats["ocr_split_spacing_repaired"] += 1
                if len(self.repairs_log) < 50:
                    self.repairs_log.append((raw, fixed))
            return fixed

        return self.TOKEN_RUN_RE.sub(_repl, text)


class ArchivalIndex:
    def __init__(self, index_path: Path | None):
        self.guid: str = ""
        self.by_rel: dict[str, str] = {}
        self.by_name: dict[str, list[str]] = {}
        self.by_stem: dict[str, list[str]] = {}
        self.jpegs_by_norm: dict[str, str] = {}
        if not index_path or not index_path.exists():
            return
        data = json.loads(index_path.read_text(encoding="utf-8"))
        self.guid = data.get("guid", "").lower()
        for rel in data.get("files", []):
            self.by_rel[norm_key(rel)] = rel
            bn = os.path.basename(rel)
            self.by_name.setdefault(norm_key(bn), []).append(rel)
            self.by_stem.setdefault(norm_stem(bn), []).append(rel)
        for jrel in data.get("jpegs", []):
            self.jpegs_by_norm[norm_key(jrel)] = jrel

    def resolve(self, raw_path_or_url: str) -> tuple[str, str, str] | None:
        if not self.guid:
            return None
        p = urllib.parse.unquote((raw_path_or_url or "").strip())
        if p.lower().startswith("file://"):
            p = p[7:]
        p = p.rstrip("\"'.,;)")
        p = re.sub(r"^/Users/([^/]+)/\1/", r"/Users/\1/", p)
        rel_m = re.search(r"Archival\s+Photos/(.+)$", p, re.I)
        hit: str | None = None
        if rel_m:
            cand = norm_key(rel_m.group(1))
            if cand in self.by_rel:
                hit = self.by_rel[cand]
            elif cand.endswith(".jpg") and (cand[:-4] + ".pdf") in self.by_rel:
                hit = self.by_rel[cand[:-4] + ".pdf"]
            elif cand.endswith(".jpeg") and (cand[:-5] + ".pdf") in self.by_rel:
                hit = self.by_rel[cand[:-5] + ".pdf"]
        if not hit:
            bn = os.path.basename(p)
            cands = self.by_name.get(norm_key(bn), [])
            if not cands and bn.lower().endswith((".jpg", ".jpeg")):
                stem = os.path.splitext(bn)[0]
                cands = self.by_name.get(norm_key(stem + ".pdf"), [])
            if len(cands) == 1:
                hit = cands[0]
            else:
                scands = self.by_stem.get(norm_stem(bn), [])
                if len(scands) == 1:
                    hit = scands[0]
                elif len(scands) > 1 and rel_m:
                    top = norm_key(rel_m.group(1).split("/")[0])
                    narrow = [c for c in scands if norm_key(c.split("/")[0]) == top]
                    if len(narrow) == 1:
                        hit = narrow[0]
        if not hit:
            return None
        jpeg_rel = ""
        stem_rel = os.path.splitext(hit)[0]
        for ext in (".jpg", ".jpeg"):
            jcand = norm_key(stem_rel + ext)
            if jcand in self.jpegs_by_norm:
                jpeg_rel = self.jpegs_by_norm[jcand]
                break
        query = urllib.parse.urlencode(
            {"root": self.guid, "rel": hit, "jpeg": jpeg_rel},
            quote_via=urllib.parse.quote,
        )
        durable = f"archivereader://reveal?{query}"
        bn = os.path.basename(hit)
        display = os.path.splitext(bn)[0] if bn.lower().endswith(".pdf") else bn
        return durable, display, hit


def load_zotero_citations(zotero_db: Path | None) -> dict[str, str]:
    if not zotero_db or not zotero_db.exists():
        return {}
    cites: dict[str, str] = {}
    try:
        conn = sqlite3.connect(f"file:{zotero_db}?mode=ro&immutable=1", uri=True)
        cur = conn.cursor()
        titles = {}
        for key, val in cur.execute("""
            SELECT i.key, v.value
            FROM items i
            JOIN itemData d ON d.itemID = i.itemID
            JOIN fields f ON f.fieldID = d.fieldID
            JOIN itemDataValues v ON v.valueID = d.valueID
            WHERE f.fieldName = 'title'
        """):
            titles[key.upper()] = val
        dates = {}
        for key, val in cur.execute("""
            SELECT i.key, v.value
            FROM items i
            JOIN itemData d ON d.itemID = i.itemID
            JOIN fields f ON f.fieldID = d.fieldID
            JOIN itemDataValues v ON v.valueID = d.valueID
            WHERE f.fieldName = 'date'
        """):
            m = re.search(r"\b(1[5-9]\d{2}|20\d{2})\b", val or "")
            if m:
                dates[key.upper()] = m.group(1)
        creators = {}
        for key, lname in cur.execute("""
            SELECT i.key, c.lastName
            FROM items i
            JOIN itemCreators ic ON ic.itemID = i.itemID
            JOIN creators c ON c.creatorID = ic.creatorID
            WHERE ic.orderIndex = 0
        """):
            ku = key.upper()
            if ku not in creators and lname:
                creators[ku] = lname
        for k in set(titles) | set(creators):
            parts = []
            if k in creators:
                parts.append(creators[k])
            if k in dates:
                parts.append(dates[k])
            head = ", ".join(parts)
            t = (titles.get(k) or "")[:90]
            cites[k] = f"{head} — {t}" if head and t else (head or t)
        conn.close()
    except Exception:
        pass
    return cites


def canonical_zotero_ref(raw: str, zotero_cites: dict[str, str]) -> dict | None:
    s = (raw or "").strip()
    m = ZOTERO_MODERN_RE.search(s)
    if m:
        host, scope, gid, key = m.group(1).lower(), m.group(2).lower(), m.group(3), m.group(4).upper()
        lib_fm = "library" if scope == "library" else gid
        select_link = f"zotero://select/library/items/{key}" if lib_fm == "library" else f"zotero://select/groups/{lib_fm}/items/{key}"
        kind = "attachment" if host in ("open-pdf", "open") else "item"
        return {"selectLink": select_link, "itemKey": key, "library": lib_fm, "kind": kind, "citation": zotero_cites.get(key)}
    m = ZOTERO_LEGACY_RE.search(s)
    if m:
        host, lib_num, key = m.group(1).lower(), m.group(2), m.group(3).upper()
        lib_fm = "library" if lib_num in ("0", "1") else lib_num
        select_link = f"zotero://select/library/items/{key}" if lib_fm == "library" else f"zotero://select/groups/{lib_fm}/items/{key}"
        kind = "attachment" if host in ("open-pdf", "open") else "item"
        return {"selectLink": select_link, "itemKey": key, "library": lib_fm, "kind": kind, "citation": zotero_cites.get(key)}
    m = ZOTERO_BARE_RE.search(s)
    if m:
        host, key = m.group(1).lower(), m.group(2).upper()
        kind = "attachment" if host in ("open-pdf", "open") else "item"
        return {"selectLink": f"zotero://select/library/items/{key}", "itemKey": key, "library": "library", "kind": kind, "citation": zotero_cites.get(key)}
    m = SCANNABLE_CITE_RE.search(s)
    if m:
        kind_char, lib_id, key = m.group(1).lower(), m.group(2), m.group(3).upper()
        lib_fm = "library" if kind_char == "u" else lib_id
        select_link = f"zotero://select/library/items/{key}" if lib_fm == "library" else f"zotero://select/groups/{lib_fm}/items/{key}"
        return {"selectLink": select_link, "itemKey": key, "library": lib_fm, "kind": "item", "citation": zotero_cites.get(key)}
    return None


def parse_alias_date(alias: str, title: str) -> tuple[str | None, str | None, bool, str]:
    a = (alias or "").strip()
    clean_title = title.strip()
    m = re.match(r"^(1[5-9]\d{2}|20\d{2})-(\d{2})-(\d{2})$", a)
    if m:
        return f"{m.group(1)}-{m.group(2)}-{m.group(3)}", "day", False, clean_title
    m = re.match(r"^(1[5-9]\d{2}|20\d{2})-(\d{2})$", a)
    if m:
        return f"{m.group(1)}-{m.group(2)}", "month", False, clean_title
    m = re.match(r"^([A-Za-z]+)\.?\s+(1[5-9]\d{2}|20\d{2})$", a)
    if m and m.group(1).lower() in MONTHS:
        return f"{m.group(2)}-{MONTHS[m.group(1).lower()]}", "month", False, clean_title
    m = re.match(r"^(?:c\.?\s*|~|ca\.?\s*)?(1[5-9]\d0|20\d0)s(\?)?$", a, re.I)
    if m:
        dec = m.group(1)
        uncertain = bool(m.group(2)) or a.startswith("~") or a.lower().startswith("c")
        return dec, "decade", uncertain, clean_title
    m = re.match(r"^(?:c\.?\s*|~|ca\.?\s*)?(1[5-9]\d{2}|20\d{2})(\?)?$", a, re.I)
    if m:
        yr = m.group(1)
        uncertain = bool(m.group(2)) or a.startswith("~") or a.lower().startswith("c")
        tm = re.match(r"^([A-Za-z]+)\.?\s*:\s*(.+)$", clean_title)
        if tm and tm.group(1).lower() in MONTHS:
            return f"{yr}-{MONTHS[tm.group(1).lower()]}", "month", uncertain, tm.group(2).strip()
        return yr, "year", uncertain, clean_title
    m = re.search(r"\b(1[5-9]\d{2}|20\d{2})\b", a)
    if m:
        return m.group(1), "year", True, clean_title
    return None, None, False, clean_title


def yaml_quote(s: str) -> str:
    s = s.replace("\r\n", " ").replace("\n", " ").replace("\r", " ")
    if not s or any(c in s for c in ':#{}[]&*!|>\'"%@`?,') or s.startswith(" ") or s.endswith(" "):
        return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'
    return s


def block_quote(s: str) -> str:
    s = re.sub(r"[\r\n]+", " ", s).replace("\u00a0", " ").replace("-->", "-- >").strip()
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def sanitize_filename(title: str, fallback: str) -> str:
    s = re.sub(r'[/:\\*?"<>|\x00-\x1f]', " ", title).strip()
    s = re.sub(r"\s+", " ", s)[:120].strip(". ")
    return s or fallback


def is_highlight_color(css_body: str) -> bool:
    for m in re.finditer(r"background-color\s*:\s*([^;]+)", css_body, re.I):
        val = m.group(1).strip().lower()
        if val == "yellow":
            return True
        hm = re.match(r"^#([0-9a-f]{6})$", val)
        if hm:
            hx = hm.group(1)
            r, g, b = int(hx[0:2], 16), int(hx[2:4], 16), int(hx[4:6], 16)
            if r >= 235 and g >= 235 and b >= 235:
                continue
            if max(r, g, b) >= 200 and (max(r, g, b) - min(r, g, b)) >= 60:
                return True
    return False


@dataclass
class Run:
    text: str
    bold: bool = False
    italic: bool = False
    underline: bool = False
    strike: bool = False
    highlight: bool = False
    sup: bool = False
    sub: bool = False
    raw: bool = False


def render_runs(runs: list[Run]) -> str:
    merged: list[Run] = []
    for r in runs:
        if not r.text:
            continue
        if (
            merged
            and not r.raw
            and not merged[-1].raw
            and (r.bold, r.italic, r.underline, r.strike, r.highlight, r.sup, r.sub)
            == (
                merged[-1].bold, merged[-1].italic, merged[-1].underline,
                merged[-1].strike, merged[-1].highlight, merged[-1].sup, merged[-1].sub,
            )
        ):
            merged[-1].text += r.text
        else:
            merged.append(Run(**r.__dict__))

    out: list[str] = []
    for r in merged:
        if r.raw:
            out.append(r.text)
            continue
        t = r.text
        if not (r.bold or r.italic or r.underline or r.strike or r.highlight or r.sup or r.sub):
            out.append(t)
            continue
        if not t.strip():
            out.append(t)
            continue
        m = re.match(r"^(\s*)(.*?)(\s*)$", t, re.S)
        lead, core, trail = m.group(1), m.group(2), m.group(3)
        if r.bold and r.italic:
            core = f"***{core}***"
        elif r.bold:
            core = f"**{core}**"
        elif r.italic:
            core = f"*{core}*"
        if r.sup:
            core = f"<sup>{core}</sup>"
        if r.sub:
            core = f"<sub>{core}</sub>"
        if r.strike:
            core = f"<s>{core}</s>"
        if r.underline:
            core = f"<u>{core}</u>"
        if r.highlight:
            core = f"<mark>{core}</mark>"
        out.append(lead + core + trail)
    return "".join(out)


def clean_text_artifacts(s: str) -> str:
    s = s.replace("\r\n", "\n").replace("\r", "\n")
    s = s.replace("\u00a0", " ")
    s = re.sub(r"\u00ad[ \t]+", "", s)
    s = s.replace("\u00ad", "")
    return s


class NativeRTFHtmlParser(HTMLParser):
    def __init__(
        self,
        dt_to_id: dict[str, str],
        photo_db_map: dict[str, str],
        zotero_cites: dict[str, str],
        archival: ArchivalIndex,
        rtfd_dir: Path | None,
        assets_dir: Path,
        stats: Counter,
        flagged: list[str],
        rec_uuid: str,
    ):
        super().__init__(convert_charrefs=True)
        self.dt_to_id = dt_to_id
        self.photo_db_map = photo_db_map
        self.zotero_cites = zotero_cites
        self.archival = archival
        self.rtfd_dir = rtfd_dir
        self.assets_dir = assets_dir
        self.stats = stats
        self.flagged = flagged
        self.rec_uuid = rec_uuid

        self.in_body = False
        self.in_style = False
        self.style_buf: list[str] = []
        self.css_styles: dict[str, dict[str, bool]] = {}

        self.style_stack: list[dict[str, bool]] = []
        self.link_stack: list[tuple[str, list[Run]]] = []

        self.paragraphs: list[str] = []
        self.cur_runs: list[Run] = []

        self.zotero_refs: list[dict] = []
        self.seen_zotero: set[str] = set()
        self.reader_anchors: dict[str, tuple[str, str]] = {}
        self.zotero_anchors: dict[str, dict] = {}

    def _add_zotero(self, ref: dict) -> str:
        key = ref["itemKey"]
        if key not in self.seen_zotero:
            self.seen_zotero.add(key)
            self.zotero_refs.append(ref)
        tok = f"@@ZOTERO_BLOCK:{key}@@"
        self.zotero_anchors[tok] = ref
        return tok

    def _add_reader(self, durable: str, display: str) -> str:
        tok = f"@@READER_BLOCK:{len(self.reader_anchors)}@@"
        self.reader_anchors[tok] = (durable, display)
        return tok

    def _active_style(self) -> dict[str, bool]:
        st = {k: False for k in ("bold", "italic", "underline", "strike", "highlight", "sup", "sub")}
        for frame in self.style_stack:
            for k, v in frame.items():
                if v:
                    st[k] = True
        return st

    def _emit_run(self, run: Run):
        if self.link_stack:
            self.link_stack[-1][1].append(run)
        else:
            self.cur_runs.append(run)

    def _flush_paragraph(self, prefix: str = ""):
        if not self.cur_runs:
            return
        rendered = render_runs(self.cur_runs)
        self.cur_runs = []
        if prefix:
            rendered = prefix + rendered
        self.paragraphs.append(rendered)

    def _parse_css(self, css: str):
        for m in re.finditer(r"span\.(s\d+)\s*\{([^}]+)\}", css):
            cls, body = m.group(1), m.group(2)
            low = body.lower()
            self.css_styles[cls] = {
                "bold": "font-weight: bold" in low or "font-weight:bold" in low,
                "italic": "font-style: italic" in low or "font-style:italic" in low,
                "underline": "text-decoration: underline" in low or "text-decoration:underline" in low,
                "strike": "line-through" in low,
                "highlight": is_highlight_color(body),
                "sup": "vertical-align: super" in low,
                "sub": "vertical-align: sub" in low,
            }

    def handle_starttag(self, tag, attrs):
        ad = dict(attrs)
        if tag == "style":
            self.in_style = True
            return
        if tag == "body":
            self.in_body = True
            return
        if not self.in_body:
            return
        if tag in ("p", "div", "li"):
            if self.cur_runs:
                self._flush_paragraph()
            if tag == "li":
                self._emit_run(Run("- ", raw=True))
        elif tag == "br":
            self._emit_run(Run("\n", raw=True))
        elif tag in ("b", "strong"):
            self.style_stack.append({"bold": True})
        elif tag in ("i", "em"):
            self.style_stack.append({"italic": True})
        elif tag == "u":
            self.style_stack.append({"underline": True})
        elif tag in ("s", "del", "strike"):
            self.style_stack.append({"strike": True})
        elif tag == "sup":
            self.style_stack.append({"sup": True})
        elif tag == "sub":
            self.style_stack.append({"sub": True})
        elif tag == "span":
            cls = ad.get("class", "")
            style = ad.get("style", "") or ""
            low = style.lower()
            base = dict(self.css_styles.get(cls, {}))
            if "font-weight: bold" in low or "font-weight:bold" in low:
                base["bold"] = True
            if "font-style: italic" in low or "font-style:italic" in low:
                base["italic"] = True
            if "text-decoration: underline" in low or "text-decoration:underline" in low:
                base["underline"] = True
            if "line-through" in low:
                base["strike"] = True
            if is_highlight_color(style):
                base["highlight"] = True
            if "vertical-align: super" in low:
                base["sup"] = True
            if "vertical-align: sub" in low:
                base["sub"] = True
            if base.get("highlight"):
                self.stats["highlights_preserved"] += 1
            if base.get("underline"):
                self.stats["underlines_preserved"] += 1
            self.style_stack.append(base)
        elif tag == "a":
            self.link_stack.append(((ad.get("href") or "").strip(), []))
        elif tag == "img":
            src = urllib.parse.unquote(ad.get("src", ""))
            if src and self.rtfd_dir and self.rtfd_dir.is_dir():
                cand = self.rtfd_dir / Path(src).name
                if cand.exists() and cand.is_file():
                    self.assets_dir.mkdir(parents=True, exist_ok=True)
                    dst = self.assets_dir / cand.name
                    shutil.copy2(cand, dst)
                    self.stats["images_extracted"] += 1
                    self._emit_run(Run(f"\n![{cand.stem}](assets/{urllib.parse.quote(cand.name)})\n", raw=True))

    def handle_endtag(self, tag):
        if tag == "style":
            self.in_style = False
            self._parse_css("".join(self.style_buf))
            self.style_buf.clear()
            return
        if tag == "body":
            if self.cur_runs:
                self._flush_paragraph()
            self.in_body = False
            return
        if not self.in_body:
            return
        if tag in ("p", "div", "li"):
            self._flush_paragraph()
        elif tag in ("b", "strong", "i", "em", "u", "s", "del", "strike", "sup", "sub", "span"):
            if self.style_stack:
                self.style_stack.pop()
        elif tag == "a" and self.link_stack:
            href, inner_runs = self.link_stack.pop()
            label_plain = "".join(r.text for r in inner_runs).strip()
            self._handle_link(href, label_plain, inner_runs)

    def _handle_link(self, href: str, label_plain: str, inner_runs: list[Run]):
        h = (href or "").strip()
        if not h:
            for r in inner_runs:
                self._emit_run(r)
            return
        low = h.lower()
        if low.startswith("applewebdata://"):
            self.stats["links_dropped_applewebdata"] += 1
            return
        dm = DT_ITEM_RE.match(h)
        if dm:
            raw_u = dm.group(1)
            if " " in raw_u:
                self.stats["links_dt_uuid_repaired"] += 1
            clean_u = re.sub(r"\s+", "", raw_u).upper()
            if clean_u in self.dt_to_id:
                self.stats["links_dt_resolved"] += 1
                lbl = label_plain or clean_u
                self._emit_run(Run(f"[{lbl}](archivenotes://open?id={self.dt_to_id[clean_u]})", raw=True))
                return
            if clean_u in self.photo_db_map:
                photo_name = self.photo_db_map[clean_u]
                res = self.archival.resolve(photo_name)
                if res:
                    durable, display, _ = res
                    self.stats["links_photo_db_resolved"] += 1
                    tok = self._add_reader(durable, display)
                    self._emit_run(Run(tok, raw=True))
                    return
                self.stats["links_photo_db_unresolved"] += 1
                self.flagged.append(f"[{self.rec_uuid}] unresolved Photo DB item {clean_u} ({photo_name})")
                return
            self.stats["links_dt_unresolved"] += 1
            self.flagged.append(f"[{self.rec_uuid}] unresolved x-devonthink-item://{clean_u}")
            if label_plain:
                self._emit_run(Run(label_plain, raw=True))
            return
        zref = canonical_zotero_ref(h, self.zotero_cites) or canonical_zotero_ref(label_plain, self.zotero_cites)
        if zref:
            self.stats["links_zotero"] += 1
            tok = self._add_zotero(zref)
            is_raw_label = (
                not label_plain
                or label_plain.lower().startswith("zotero://")
                or bool(SCANNABLE_CITE_RE.fullmatch(label_plain.strip()))
            )
            if is_raw_label:
                self._emit_run(Run(tok, raw=True))
            else:
                self._emit_run(Run(label_plain, raw=True))
            return
        if low.startswith("file://"):
            res = self.archival.resolve(h)
            if res:
                durable, display, _ = res
                self.stats["links_archival_resolved"] += 1
                tok = self._add_reader(durable, display)
                self._emit_run(Run(tok, raw=True))
                return
            self.stats["links_file_unresolved"] += 1
            self.flagged.append(f"[{self.rec_uuid}] unresolved file:// {h[:140]}")
            return
        if low.startswith(("http://", "https://", "mailto:")):
            self.stats["links_web"] += 1
            lbl = label_plain or h
            self._emit_run(Run(f"[{lbl}]({h})", raw=True))
            return
        self.stats["links_other_flagged"] += 1
        self.flagged.append(f"[{self.rec_uuid}] other link: {h[:120]}")
        if label_plain:
            self._emit_run(Run(label_plain, raw=True))

    def handle_data(self, data):
        if self.in_style:
            self.style_buf.append(data)
            return
        if not self.in_body:
            return
        cleaned = clean_text_artifacts(data)
        if not cleaned:
            return
        st = self._active_style()
        self._emit_run(Run(cleaned, **st))


def postprocess_plain_links(
    paragraphs: list[str],
    parser: NativeRTFHtmlParser,
    dt_to_id: dict[str, str],
    photo_db_map: dict[str, str],
    id_to_meta: dict[str, tuple[str, str | None]],
    zotero_cites: dict[str, str],
    archival: ArchivalIndex,
    ocr_repairer: SplitSpacingRepairer | None,
    stats: Counter,
    flagged: list[str],
    rec_uuid: str,
) -> list[str]:
    out: list[str] = []
    for para in paragraphs:
        lines = para.split("\n")
        new_lines: list[str] = []
        for line in lines:
            s = line.strip()
            if not s:
                new_lines.append("")
                continue

            def repl_dt(m: re.Match) -> str:
                raw_u = m.group(1)
                clean_u = re.sub(r"\s+", "", raw_u).upper()
                stats["links_dt_broken_repaired"] += 1
                if clean_u in dt_to_id:
                    target_id = dt_to_id[clean_u]
                    target_title, _ = id_to_meta.get(target_id, (clean_u, None))
                    stats["links_dt_resolved"] += 1
                    return f"\n[{target_title}](archivenotes://open?id={target_id})"
                if clean_u in photo_db_map:
                    photo_name = photo_db_map[clean_u]
                    res = archival.resolve(photo_name)
                    if res:
                        durable, display, _ = res
                        stats["links_photo_db_resolved"] += 1
                        return "\n" + parser._add_reader(durable, display)
                    stats["links_photo_db_unresolved"] += 1
                    flagged.append(f"[{rec_uuid}] unresolved broken Photo DB item {clean_u} ({photo_name})")
                    return ""
                stats["links_dt_unresolved"] += 1
                flagged.append(f"[{rec_uuid}] unresolved broken x-devonthink-item://{clean_u}")
                return ""

            s2 = re.sub(
                r"(?<!\()x\s*-\s*devonthink\s*-\s*item\s*:\s*/\s*/\s*"
                r"([0-9A-Fa-f]{8}\s*-\s*[0-9A-Fa-f]{4}\s*-\s*[0-9A-Fa-f]{4}\s*-\s*[0-9A-Fa-f]{4}\s*-\s*[0-9A-Fa-f]{12})",
                repl_dt,
                s,
                flags=re.I,
            )

            def repl_scannable(m: re.Match) -> str:
                ref = canonical_zotero_ref(m.group(0), zotero_cites)
                if ref:
                    stats["links_zotero_plain"] += 1
                    return parser._add_zotero(ref)
                return m.group(0)

            s2 = SCANNABLE_CITE_RE.sub(repl_scannable, s2)

            def repl_zotero(m: re.Match) -> str:
                ref = canonical_zotero_ref(m.group(0), zotero_cites)
                if ref:
                    stats["links_zotero_plain"] += 1
                    return parser._add_zotero(ref)
                return m.group(0)

            s2 = re.sub(r"(?<!\()zotero://[^\s\)\]>\"']+", repl_zotero, s2, flags=re.I)

            def repl_file(m: re.Match) -> str:
                raw_url = m.group(0)
                res = archival.resolve(raw_url)
                if res:
                    durable, display, _ = res
                    stats["links_archival_resolved"] += 1
                    return parser._add_reader(durable, display)
                stats["links_file_unresolved"] += 1
                flagged.append(f"[{rec_uuid}] unresolved plain file:// {raw_url[:140]}")
                return ""

            s2 = re.sub(r"(?<!\()file://[^\s\)\]>\"']+", repl_file, s2, flags=re.I)

            if ocr_repairer is not None and not s2.startswith(("@@", "http://", "https://")):
                s2 = ocr_repairer.repair_text(s2, stats)

            for sub in s2.split("\n"):
                sub_s = sub.strip()
                if sub_s:
                    new_lines.append(sub_s)
        joined = "\n".join(new_lines).strip()
        if joined:
            out.append(joined)
    return out


def make_block_header(kind: str, fields: list[tuple[str, str]]) -> str:
    parts = [f"<!-- block: {kind}"]
    for k, v in fields:
        parts.append(f"     {k}: {v}")
    if len(parts) == 1:
        return parts[0] + " -->"
    return "\n".join(parts[:-1]) + "\n" + parts[-1] + " -->"


def assemble_native_body(
    paragraphs: list[str],
    parser: NativeRTFHtmlParser,
    is_extract: bool,
    rec_url: str,
    rec_comment: str,
    id_to_meta: dict[str, tuple[str, str | None]],
    zotero_cites: dict[str, str],
    archival: ArchivalIndex,
    stats: Counter,
    flagged: list[str],
    rec_uuid: str,
) -> str:
    extra_footer_blocks: list[str] = []
    extra_footer_lines: list[str] = []

    u = (rec_url or "").strip()
    if u:
        zref = canonical_zotero_ref(u, zotero_cites)
        if zref:
            stats["links_zotero_from_meta"] += 1
            tok = parser._add_zotero(zref)
            if not any(tok in p for p in paragraphs):
                disp = zref.get("citation") or zref["itemKey"]
                extra_footer_blocks.append(
                    make_block_header("zotero-item", [("display", block_quote(disp)), ("zotero", zref["selectLink"])])
                )
        elif u.lower().startswith("file://") or "Archival Photos" in u or u.startswith("/Users/"):
            res = archival.resolve(u)
            if res:
                durable, display, _ = res
                stats["links_archival_resolved"] += 1
                extra_footer_blocks.append(
                    make_block_header("reader-doc", [("link", durable), ("display", block_quote(display))])
                )
            else:
                stats["links_file_unresolved"] += 1
                flagged.append(f"[{rec_uuid}] unresolved URL field: {u[:140]}")
        elif u.lower().startswith(("http://", "https://")):
            extra_footer_lines.append(f"Source URL: [{u}]({u})")

    c = (rec_comment or "").strip()
    if c:
        zref = canonical_zotero_ref(c, zotero_cites)
        if zref and re.match(r"^(?:Original URL:\s*)?zotero://\S+\s*$", c, re.I):
            stats["links_zotero_from_meta"] += 1
            parser._add_zotero(zref)
        else:
            extra_footer_lines.append(f"DEVONthink Comment: {c}")

    emitted_zotero_chips: set[str] = set()
    segments: list[str] = []

    token_re = re.compile(r"(@@(?:READER|ZOTERO)_BLOCK:[^@]+@@)")
    for para in paragraphs:
        pieces = token_re.split(para)
        for piece in pieces:
            p = piece.strip()
            if not p:
                continue
            if p.startswith("@@READER_BLOCK:") and p in parser.reader_anchors:
                durable, display = parser.reader_anchors[p]
                hdr = make_block_header("reader-doc", [("link", durable), ("display", block_quote(display))])
                segments.append(hdr)
                stats["blocks_reader_doc"] += 1
            elif p.startswith("@@ZOTERO_BLOCK:") and p in parser.zotero_anchors:
                zref = parser.zotero_anchors[p]
                key = zref["itemKey"]
                if key not in emitted_zotero_chips:
                    emitted_zotero_chips.add(key)
                    disp = zref.get("citation") or key
                    hdr = make_block_header("zotero-item", [("display", block_quote(disp)), ("zotero", zref["selectLink"])])
                    segments.append(hdr)
                    stats["blocks_zotero_item"] += 1
            else:
                segments.append(p)

    # Keep extract provenance chip IN PLACE (at bottom where original trailing source link sat)
    has_reader_block = any(s.startswith("<!-- block: reader-doc") for s in segments)
    if is_extract and segments and not has_reader_block:
        last = segments[-1].strip()
        an_standalone = re.fullmatch(r"\[([^\]]+)\]\(archivenotes://open\?id=([0-9a-f-]+)\)", last, re.I)
        if an_standalone:
            lbl, src_id = an_standalone.group(1), an_standalone.group(2).lower()
            prev = segments[-2].strip().lower() if len(segments) >= 2 else ""
            if not re.match(r"^see(\s+also)?\s*:?$", prev):
                src_title, src_date = id_to_meta.get(src_id, (lbl, None))
                disp = f"{src_title} — {src_date}" if src_date else src_title
                hdr = make_block_header(
                    "note-passage",
                    [
                        ("display", block_quote(disp)),
                        ("note", f"archivenotes://open?id={src_id}#block-0"),
                    ],
                )
                segments[-1] = hdr
                stats["blocks_note_passage"] += 1

    segments.extend(extra_footer_blocks)
    segments.extend(extra_footer_lines)

    out_parts: list[str] = []
    for i, seg in enumerate(segments):
        if i == 0:
            out_parts.append(seg)
        elif segments[i - 1].startswith("<!-- block:"):
            out_parts.append("\n" + seg)
        elif seg.startswith("<!-- block:"):
            out_parts.append("\n\n" + seg)
        else:
            out_parts.append("\n\n" + seg)
    return "".join(out_parts).strip()


def build_library(
    manifest_path: Path,
    html_dir: Path,
    out_root: Path,
    archival_index_path: Path | None,
    photo_db_manifest: Path | None = None,
    zotero_db: Path | None = None,
):
    if not out_root.name.endswith(".archivenotes"):
        out_root = out_root.with_name(out_root.name + ".archivenotes")

    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    all_records = manifest["records"]
    groups = manifest["groups"]
    zotero_cites = load_zotero_citations(zotero_db)
    archival = ArchivalIndex(archival_index_path)

    photo_db_map: dict[str, str] = {}
    if photo_db_manifest and photo_db_manifest.exists():
        pm = json.loads(photo_db_manifest.read_text(encoding="utf-8"))
        for pr in pm.get("records", []):
            u = (pr.get("uuid") or "").upper()
            nm = (pr.get("filename") or pr.get("name") or "").strip()
            if u and nm:
                photo_db_map[u] = nm

    trash_group_uuids = {
        gu for gu, g in groups.items()
        if g.get("name") == "Trash" or (g.get("location") or "").startswith("/Trash")
    }
    system_group_uuids = {
        gu for gu, g in groups.items()
        if (g.get("parentUuid") is None and (g.get("location") or "") == "/")
        or g.get("name") in ("Trash", "Inbox", "Tags")
        or (g.get("location") or "").startswith(("/Tags", "/Trash"))
    }

    stats: Counter = Counter()

    records = []
    for r in all_records:
        p_uuids = {p["uuid"] for p in (r.get("parents") or [])}
        if p_uuids and p_uuids.issubset(trash_group_uuids):
            stats["skipped_trash"] += 1
            continue
        records.append(r)

    dt_to_id: dict[str, str] = {}
    id_to_meta: dict[str, tuple[str, str | None]] = {}
    for r in records:
        u = r["uuid"].upper()
        try:
            nid = str(uuid.UUID(u)).lower()
        except ValueError:
            nid = str(uuid.uuid5(uuid.NAMESPACE_URL, f"dt-item:{u}")).lower()
        dt_to_id[u] = nid
        dval, _, _, clean_t = parse_alias_date(r.get("aliases", ""), r.get("name", "Untitled"))
        id_to_meta[nid] = (clean_t, dval)

    folder_to_id: dict[str, str] = {}
    for g_uuid in groups:
        try:
            folder_to_id[g_uuid] = str(uuid.UUID(g_uuid)).lower()
        except ValueError:
            folder_to_id[g_uuid] = str(uuid.uuid5(uuid.NAMESPACE_URL, f"dt-group:{g_uuid}")).lower()

    existing_guid = None
    marker_file = out_root / ".archive-suite-root.json"
    if marker_file.exists():
        try:
            existing_guid = json.loads(marker_file.read_text()).get("guid")
        except Exception:
            pass

    if out_root.exists():
        shutil.rmtree(out_root)
    (out_root / "items").mkdir(parents=True)

    root_marker = {
        "createdAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "guid": (existing_guid or str(uuid.uuid4())).lower(),
        "kind": "notes",
        "name": out_root.name,
    }
    (out_root / ".archive-suite-root.json").write_text(
        json.dumps(root_marker, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )

    corpus_texts: list[str] = []
    for r in records[:4000]:
        hp = html_dir / f"{r['uuid']}.html"
        if hp.exists():
            corpus_texts.append(re.sub(r"<[^>]+>", " ", hp.read_text(errors="replace")))
    ocr_repairer = SplitSpacingRepairer(corpus_texts=corpus_texts)

    flagged: list[str] = []
    memberships = []
    used_folder_uuids: set[str] = set()
    now_ts = time.time()

    for r in records:
        u_up = r["uuid"].upper()
        item_id = dt_to_id[u_up]
        src = Path(r["path"])
        out_html = html_dir / f"{r['uuid']}.html"
        if not out_html.exists() and src.exists():
            html_dir.mkdir(parents=True, exist_ok=True)
            subprocess.run(["textutil", "-convert", "html", "-output", str(out_html), str(src)], check=False)

        item_dir = out_root / "items" / item_id
        assets_dir = item_dir / "assets"

        parser = NativeRTFHtmlParser(
            dt_to_id=dt_to_id,
            photo_db_map=photo_db_map,
            zotero_cites=zotero_cites,
            archival=archival,
            rtfd_dir=src if src.is_dir() else None,
            assets_dir=assets_dir,
            stats=stats,
            flagged=flagged,
            rec_uuid=r["uuid"],
        )
        if out_html.exists():
            parser.feed(out_html.read_text(errors="replace"))
        elif src.exists() and src.suffix.lower() == ".txt":
            txt = clean_text_artifacts(src.read_text(errors="replace"))
            parser.paragraphs = [p.strip() for p in re.split(r"\n{2,}", txt) if p.strip()]

        paragraphs = postprocess_plain_links(
            parser.paragraphs, parser, dt_to_id, photo_db_map, id_to_meta, zotero_cites, archival, ocr_repairer, stats, flagged, r["uuid"]
        )

        raw_name = (r.get("name") or "Untitled").strip()
        has_images = assets_dir.exists() and any(assets_dir.iterdir())
        if "template" in raw_name.lower() and "copy" in raw_name.lower() and not paragraphs and not has_images:
            stats["skipped_templates"] += 1
            if item_dir.exists():
                shutil.rmtree(item_dir)
            continue

        item_dir.mkdir(parents=True, exist_ok=True)

        raw_tags = r.get("tags") or []
        is_extract = any(t in EXCERPT_CONTROL_TAGS for t in raw_tags)
        kind = "extract" if is_extract else "note"
        stats[f"kind_{kind}"] += 1

        quality = None
        if "12 Best Note Excerpts" in raw_tags:
            quality = 3
            stats["quality_3"] += 1
        elif "10 Good Note Excerpts" in raw_tags:
            quality = 2
            stats["quality_2"] += 1

        clean_tags = [t for t in raw_tags if t not in EXCERPT_CONTROL_TAGS]
        date_val, date_prec, date_uncertain, title = parse_alias_date(r.get("aliases", ""), raw_name)
        if date_val:
            stats["dated_items"] += 1
            if date_prec == "decade":
                stats["dated_decade"] += 1

        full_body = assemble_native_body(
            paragraphs=paragraphs,
            parser=parser,
            is_extract=is_extract,
            rec_url=r.get("url", ""),
            rec_comment=r.get("comment", ""),
            id_to_meta=id_to_meta,
            zotero_cites=zotero_cites,
            archival=archival,
            stats=stats,
            flagged=flagged,
            rec_uuid=r["uuid"],
        )

        created = (r.get("creationDate") or "2020-01-01T00:00:00Z").split(".")[0] + "Z"
        if created.endswith("ZZ"):
            created = created[:-1]
        modified = (r.get("modificationDate") or created).split(".")[0] + "Z"
        if modified.endswith("ZZ"):
            modified = modified[:-1]

        fm = [
            "---",
            "schema: 1",
            f"id: {item_id}",
            f"kind: {kind}",
            f"title: {yaml_quote(title)}",
        ]
        if date_val:
            fm.append(f"date: {yaml_quote(date_val)}")
            fm.append(f"date_precision: {date_prec}")
            fm.append(f"date_uncertain: {'true' if date_uncertain else 'false'}")
        if quality is not None:
            fm.append(f"quality: {quality}")
        if clean_tags:
            fm.append("tags: [" + ", ".join(yaml_quote(t) for t in clean_tags) + "]")
        fm.append("roundup: false")
        if parser.zotero_refs:
            fm.append("zotero:")
            for zr in parser.zotero_refs:
                fm.append(f"  - selectLink: {yaml_quote(zr['selectLink'])}")
                fm.append(f"    itemKey: {yaml_quote(zr['itemKey'])}")
                fm.append(f"    library: {yaml_quote(zr['library'])}")
                fm.append(f"    kind: {zr['kind']}")
                if zr.get("citation"):
                    fm.append(f"    citation: {yaml_quote(zr['citation'])}")
        fm.append(f"created: {created}")
        fm.append(f"modified: {modified}")
        fm.append(f"devonthink_uuid: {yaml_quote(r['uuid'])}")
        fm.append("---")

        fname = sanitize_filename(title, item_id) + ".md"
        (item_dir / fname).write_text("\n".join(fm) + "\n\n" + full_body + "\n", encoding="utf-8")
        stats["written_items"] += 1

        seen_p = set()
        for p in (r.get("parents") or []):
            pu = p["uuid"]
            if pu in seen_p or pu not in folder_to_id or pu in system_group_uuids:
                continue
            seen_p.add(pu)
            used_folder_uuids.add(pu)
            memberships.append({
                "itemId": item_id.upper(),
                "folderId": folder_to_id[pu].upper(),
                "addedAt": now_ts,
            })
        if len(seen_p) > 1:
            stats["replicant_items"] += 1

    closure = set(used_folder_uuids)
    changed = True
    while changed:
        changed = False
        for gu in list(closure):
            par = groups.get(gu, {}).get("parentUuid")
            if par and par in groups and par not in closure and par not in system_group_uuids:
                closure.add(par)
                changed = True

    folders = []
    for idx, gu in enumerate(sorted(closure, key=lambda x: (groups[x].get("location", ""), groups[x].get("name", "")))):
        if gu in system_group_uuids:
            continue
        g = groups[gu]
        par = g.get("parentUuid")
        par_id = folder_to_id[par].upper() if (par and par in closure and par not in system_group_uuids) else None
        entry = {
            "id": folder_to_id[gu].upper(),
            "kind": "normal",
            "name": g.get("name") or "Untitled Folder",
            "sortOrder": idx,
        }
        if par_id:
            entry["parentId"] = par_id
        folders.append(entry)

    org = {"assignments": [], "folders": folders, "memberships": memberships, "schema": 1}
    (out_root / "organization.json").write_text(json.dumps(org, indent=2, sort_keys=True) + "\n", encoding="utf-8")

    report = [
        "# DEVONthink → Archive Notes Migration Report",
        "",
        f"- **Library location:** `{out_root}`",
        f"- **Items materialized:** **{stats['written_items']}** (`{stats['kind_note']}` notes, `{stats['kind_extract']}` extracts)",
        f"- **Skipped:** `{stats['skipped_trash']}` in Trash, `{stats['skipped_templates']}` empty Template copies",
        f"- **Quality ratings mapped:** `{stats['quality_3']}` 3★ (`12 Best Note Excerpts`), `{stats['quality_2']}` 2★ (`10 Good Note Excerpts`)",
        f"- **Dated items:** `{stats['dated_items']}` (including `{stats['dated_decade']}` native `decade` dates)",
        f"- **Folders mirrored (`VFolder`, Trash excluded):** `{len(folders)}`",
        f"- **Folder memberships (preserving replicants):** `{len(memberships)}` across `{stats['replicant_items']}` multi-folder replicant items",
        f"- **Embedded RTFD images extracted:** `{stats['images_extracted']}`",
        f"- **Native `<mark>` highlights:** `{stats['highlights_preserved']}` · **Native `<u>` underlines:** `{stats['underlines_preserved']}`",
        f"- **Native source blocks created:** `{stats['blocks_note_passage']}` `note-passage` (extracts), `{stats['blocks_reader_doc']}` `reader-doc` (archival PDFs), `{stats['blocks_zotero_item']}` `zotero-item`",
        f"- **Archival `file://` links resolved to durable `archivereader://`:** `{stats['links_archival_resolved']}` (`{stats['links_file_unresolved']}` unresolved) · **Photo Database cross-DB links resolved:** `{stats['links_photo_db_resolved']}` (`{stats['links_photo_db_unresolved']}` unresolved)",
        f"- **Zotero links captured & canonicalized:** `{stats['links_zotero']}` hyperlink + `{stats['links_zotero_plain']}` plain-text/Scannable Cite + `{stats['links_zotero_from_meta']}` URL/Comment metadata",
        f"- **Inter-note links resolved (`archivenotes://`):** `{stats['links_dt_resolved']}` (`{stats['links_dt_uuid_repaired']}` href space-in-UUID + `{stats['links_dt_broken_repaired']}` broken plain-text `x- devonthink-item://` repaired, `{stats['links_dt_unresolved']}` unresolved)",
        f"- **Split-spacing OCR runs repaired:** `{stats['ocr_split_spacing_repaired']}`",
        f"- **Web/mailto links preserved:** `{stats['links_web']}`",
        f"- **Flagged items:** `{len(flagged)}`",
        "",
        "## Sample Split-Spacing OCR Repairs (first 25)",
        "",
    ] + [f"- `{a}` → `{b}`" for a, b in ocr_repairer.repairs_log[:25]] + [
        "",
        "## Flagged Links (first 50)",
        "",
    ] + [f"- {line}" for line in flagged[:50]]
    (out_root / "MIGRATION_REPORT.md").write_text("\n".join(report) + "\n", encoding="utf-8")


def main():
    ap = argparse.ArgumentParser(description="Convert a DEVONthink JXA extraction into an Archive Notes .archivenotes library.")
    ap.add_argument("--manifest", type=Path, required=True, help="Path to extracted DEVONthink JSON manifest")
    ap.add_argument("--html-dir", type=Path, required=True, help="Directory holding textutil HTML sidecars")
    ap.add_argument("--out", type=Path, required=True, help="Output .archivenotes library path")
    ap.add_argument("--archival-index", type=Path, default=None, help="JSON index of Reader Archival Photos root")
    ap.add_argument("--photo-db-manifest", type=Path, default=None, help="Optional Photo Database UUID->filename JSON manifest")
    ap.add_argument("--zotero-db", type=Path, default=Path.home() / "Zotero/zotero.sqlite", help="Optional read-only Zotero SQLite path for citation enrichment")
    args = ap.parse_args()
    build_library(args.manifest, args.html_dir, args.out, args.archival_index, args.photo_db_manifest, args.zotero_db)


if __name__ == "__main__":
    main()
