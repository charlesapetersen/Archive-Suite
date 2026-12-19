"""W43.corpus-build — shared pieces of the corpus converters.

Every network read goes through fetch.sh (the owner's host list). Multi-GB archives are read member by
member (RemoteZip), because the disk had 24 GB free when this was written. Everything fetched lives under
CACHE; the repo gets only code and the manifest.

A converter yields Candidate pages. Listing is cheap (metadata, a zip's central directory); the image and
truth are fetched only for pages the sampler draws (`materialise`).
"""
from __future__ import annotations

import dataclasses
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import tempfile
import time
import unicodedata
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
import xml.etree.ElementTree as ET
import zlib

HERE = Path(__file__).resolve().parent
FETCH = HERE / 'fetch.sh'
_DEFAULT_CACHE = Path.home() / 'Library/Caches/ArchiveSuiteRehearsal/bench-corpus'
CACHE = Path(os.environ.get('BENCH_CORPUS_CACHE', _DEFAULT_CACHE))
# The frozen pages and truth, kept in CrashPlan-backed ~/Models (owner, 2026-12-18;
# moved from Application Support/ArchiveSuiteRehearsal which CrashPlan excludes).
FROZEN = Path(os.environ.get('BENCH_CORPUS_FROZEN',
                             Path.home() / 'Models/archive-suite/bench-corpus/bench-corpus-frozen'))


# --- network, through fetch.sh only ---------------------------------------------------------------

def get(url: str) -> bytes:
    return subprocess.run([str(FETCH), '--stdout', url], check=True, capture_output=True).stdout


def _range_once(url: str, start: int, end: int) -> bytes:
    out = subprocess.run([str(FETCH), '--range', f'{start}-{end}', url], check=True, capture_output=True).stdout
    if len(out) != end - start + 1:
        raise IOError(f'range {start}-{end} of {url}: got {len(out)} bytes (server ignored the range?)')
    return out


# Zenodo closed range transfers after about three minutes on 2026-10-16 (6 MB of a 19 MB member at ~36 KB/s),
# so a large member never arrived in one request. Big ranges are read in chunks, each retried on its own.
CHUNK = 4 << 20
CHUNK_TRIES = 5


def get_range(url: str, start: int, end: int, sleep=None) -> bytes:
    """Bytes start..end inclusive."""
    import time
    sleep = sleep or time.sleep
    parts = []
    for a in range(start, end + 1, CHUNK):
        b = min(end, a + CHUNK - 1)
        for i in range(CHUNK_TRIES):
            try:
                parts.append(_range_once(url, a, b))
                break
            except (subprocess.CalledProcessError, IOError):
                if i == CHUNK_TRIES - 1:
                    raise
                sleep(min(60, 5 * 2 ** i))
    return b''.join(parts)


def size_of(url: str) -> int:
    head = subprocess.run([str(FETCH), '--head', url], check=True, capture_output=True, text=True).stdout
    m = re.search(r'(?im)^content-length:\s*(\d+)', head)
    if not m:
        raise IOError(f'no content-length for {url}')
    return int(m.group(1))


def download(url: str, dest: str) -> Path:
    """Whole-file download to CACHE/dest (small files only; skip if present)."""
    out = CACHE / dest
    if not out.exists():
        subprocess.run([str(FETCH), url, dest], check=True, capture_output=True)
    return out


def cached(dest: str, data: bytes) -> Path:
    out = CACHE / dest
    out.parent.mkdir(parents=True, exist_ok=True)
    tmp = out.with_name(out.name + '.part')
    tmp.write_bytes(data)
    tmp.replace(out)
    return out


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


# --- extension freezes: direct HTTPS with retries (W52.bench-corpus-shared-helpers) -----------------
# The extension strata read publisher hosts that fetch.sh's 2026-10-16 list does not name, so each freeze
# script carried its own urllib retry loop. These are the shared copies; a freeze script needs only its pins.

USER_AGENT = 'ArchiveSuite-bench/1.0'
RETRY_CODES = frozenset({429, 500, 502, 503, 504})


def http_fetch(url: str, *, retries: int = 5, timeout: int = 60, user_agent: str = USER_AGENT,
               missing_ok: bool = False, data: bytes | None = None, opener=urlopen, sleep=time.sleep):
    """GET (or POST `data`) with retries on 429/5xx and network errors. A 404 returns None when `missing_ok`."""
    for attempt in range(retries):
        try:
            with opener(Request(url, data=data, headers={'User-Agent': user_agent}), timeout=timeout) as reply:
                return reply.read()
        except HTTPError as error:
            if error.code not in RETRY_CODES and not (error.code == 404 and missing_ok) or (
                    error.code in RETRY_CODES and attempt == retries - 1):
                raise
            error.close()  # release the error response before the next attempt
            if error.code == 404:
                return None
        except (URLError, TimeoutError, OSError):
            if attempt == retries - 1:
                raise
        sleep(min(60, 5 * 2 ** attempt))
    raise IOError(f'{url}: no attempts made')


def http_download(url: str, dest: Path, *, sha256_pin: str | None = None, **fetch) -> Path:
    """Fetch `url` to `dest` once (atomic rename), refusing bytes that differ from a pinned SHA-256."""
    dest = Path(dest)
    if dest.exists() and (sha256_pin is None or sha256(dest) == sha256_pin):
        return dest
    data = http_fetch(url, **fetch)
    if sha256_pin is not None and hashlib.sha256(data).hexdigest() != sha256_pin:
        raise ValueError(f'{url}: SHA-256 {hashlib.sha256(data).hexdigest()} differs from pinned {sha256_pin}')
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_name(dest.name + '.part')
    tmp.write_bytes(data)
    tmp.replace(dest)
    return dest


# --- IIIF ---------------------------------------------------------------------------------------------

def iiif_canvases(manifest: dict) -> list[dict]:
    """Canvases of a IIIF Presentation 2 or 3 manifest: id, label, image service, width and height."""
    def label_of(value):
        if isinstance(value, dict):  # v3 language map: {'none': ['12r']}
            value = next(iter(value.values()), [''])
        if isinstance(value, list):
            value = value[0] if value else ''
        return str(value)

    def service_of(body):
        service = body.get('service')
        if isinstance(service, list):
            service = service[0] if service else None
        return (service or {}).get('@id') or (service or {}).get('id')

    out = []
    if 'sequences' in manifest:
        canvases = [(c, c['images'][0]['resource']) for c in manifest['sequences'][0]['canvases']]
    else:
        canvases = [(c, c['items'][0]['items'][0]['body']) for c in manifest['items']]
    for canvas, body in canvases:
        out.append({'id': canvas.get('@id') or canvas.get('id'), 'label': label_of(canvas.get('label', '')),
                    'service': (service_of(body) or '').rstrip('/') or None,
                    'image': body.get('@id') or body.get('id'),
                    'width': canvas.get('width'), 'height': canvas.get('height')})
    return out


def iiif_url(service: str, *, size: str = 'max', region: str = 'full', rotation: str = '0',
             quality: str = 'default', fmt: str = 'jpg') -> str:
    """A IIIF Image API URL. Pass size='1800,' for a fixed width; Image API 2 servers may need size='full'."""
    return f"{service.rstrip('/')}/{region}/{size}/{rotation}/{quality}.{fmt}"


def iiif_fetch(service: str, dest: Path | None = None, **params) -> bytes:
    """Fetch one IIIF image (cached at `dest` when given). Keyword arguments go to iiif_url, then http_fetch."""
    url_params = {k: params.pop(k) for k in ('size', 'region', 'rotation', 'quality', 'fmt') if k in params}
    url = iiif_url(service, **url_params)
    if dest is not None:
        return http_download(url, dest, **params).read_bytes()
    return http_fetch(url, **params)


# --- PDF and image checks -----------------------------------------------------------------------------

def pdf_extract_jpegs(pdf: Path, page: int, *, count: int = 1) -> list[bytes]:
    """The embedded JPEG(s) of one PDF page, byte for byte (pdfimages -all), refusing any other image type.

    A scan stored as JPEG in a PDF is the publisher's original; extracting it avoids a lossy re-render."""
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(['pdfimages', '-all', '-f', str(page), '-l', str(page), str(pdf), f'{tmp}/scan'],
                       check=True, capture_output=True)
        found = sorted(Path(tmp).iterdir())
        if len(found) != count or any(p.suffix != '.jpg' for p in found):
            raise ValueError(f'{pdf} page {page}: expected {count} JPEG(s), found {[p.name for p in found]}')
        return [p.read_bytes() for p in found]


def verify_image(image: bytes | Path, *, fmt: str | None = 'JPEG', width: int | None = None,
                 min_side: int = 0, max_side: int | None = None, portrait: bool | None = None,
                 aspect: float | None = None, aspect_tolerance: float = 0.025) -> tuple[int, int]:
    """Decode the whole image (catching truncation) and check it; returns (width, height).

    `aspect` is the expected width/height, e.g. from a PAGE XML's imageWidth/imageHeight."""
    from io import BytesIO
    from PIL import Image
    data = image if isinstance(image, (bytes, bytearray)) else Path(image).read_bytes()
    with Image.open(BytesIO(data)) as scan:
        found_fmt = scan.format
        scan.load()
        w, h = scan.size
    problems = []
    if fmt and found_fmt != fmt:
        problems.append(f'format {found_fmt}, expected {fmt}')
    if width is not None and w != width:
        problems.append(f'width {w}, expected {width}')
    if min(w, h) < min_side or (max_side is not None and max(w, h) > max_side):
        problems.append(f'size {w}x{h} outside {min_side}..{max_side}')
    if portrait is not None and (h > w) != portrait:
        problems.append(f'size {w}x{h} is not {"portrait" if portrait else "landscape"}')
    if aspect is not None and abs(w / h - aspect) > aspect_tolerance:
        problems.append(f'aspect {w / h:.4f}, expected {aspect:.4f}')
    if problems:
        raise ValueError('image: ' + '; '.join(problems))
    return w, h


# --- a zip read over HTTP ranges ------------------------------------------------------------------

class RemoteZip:
    """Read a zip's central directory and single members with range requests.

    `reader(start, end)` returns bytes start..end inclusive; tests pass a local one."""

    def __init__(self, url: str | None = None, size: int | None = None, reader=None):
        self.url = url
        self.read = reader or (lambda a, b: get_range(url, a, b))
        self.size = size if size is not None else size_of(url)
        self.entries = self._directory()

    def _directory(self) -> dict[str, tuple[int, int, int, int]]:
        tail_len = min(self.size, 66_000)
        tail = self.read(self.size - tail_len, self.size - 1)
        i = tail.rfind(b'PK\x05\x06')
        if i < 0:
            raise IOError('no end-of-central-directory record')
        (_, _, _, _, count, cd_size, cd_off) = struct.unpack('<IHHHHII', tail[i:i + 20])
        if cd_off == 0xFFFFFFFF or count == 0xFFFF or cd_size == 0xFFFFFFFF:
            j = tail.rfind(b'PK\x06\x07')
            if j < 0:
                raise IOError('zip64 without a locator')
            (eocd64_off,) = struct.unpack('<Q', tail[j + 8:j + 16])
            rec = self.read(eocd64_off, eocd64_off + 55)
            if rec[:4] != b'PK\x06\x06':
                raise IOError('bad zip64 end record')
            (count, cd_size, cd_off) = struct.unpack('<QQQ', rec[32:56])
        cd = self.read(cd_off, cd_off + cd_size - 1)
        entries, p = {}, 0
        for _ in range(count):
            if cd[p:p + 4] != b'PK\x01\x02':
                raise IOError('bad central directory entry')
            method, = struct.unpack('<H', cd[p + 10:p + 12])
            csize, usize = struct.unpack('<II', cd[p + 20:p + 28])
            nlen, xlen, clen = struct.unpack('<HHH', cd[p + 28:p + 34])
            off, = struct.unpack('<I', cd[p + 42:p + 46])
            name = cd[p + 46:p + 46 + nlen].decode('utf-8', 'replace')
            extra = cd[p + 46 + nlen:p + 46 + nlen + xlen]
            if 0xFFFFFFFF in (csize, usize, off):
                csize, usize, off = self._zip64(extra, csize, usize, off)
            entries[name] = (method, csize, usize, off)
            p += 46 + nlen + xlen + clen
        return entries

    @staticmethod
    def _zip64(extra: bytes, csize: int, usize: int, off: int):
        q = 0
        while q + 4 <= len(extra):
            tag, ln = struct.unpack('<HH', extra[q:q + 4])
            if tag == 1:
                vals, r = list(struct.unpack(f'<{ln // 8}Q', extra[q + 4:q + 4 + ln - ln % 8])), 0
                if usize == 0xFFFFFFFF:
                    usize, r = vals[r], r + 1
                if csize == 0xFFFFFFFF:
                    csize, r = vals[r], r + 1
                if off == 0xFFFFFFFF:
                    off = vals[r]
                break
            q += 4 + ln
        return csize, usize, off

    def names(self) -> list[str]:
        return [n for n in self.entries if not n.endswith('/')]

    def member(self, name: str) -> bytes:
        method, csize, usize, off = self.entries[name]
        head = self.read(off, off + 29)
        if head[:4] != b'PK\x03\x04':
            raise IOError(f'bad local header for {name}')
        nlen, xlen = struct.unpack('<HH', head[26:30])
        start = off + 30 + nlen + xlen
        raw = self.read(start, start + csize - 1) if csize else b''
        if method == 0:
            data = raw
        elif method == 8:
            data = zlib.decompress(raw, -15)
        else:
            raise IOError(f'{name}: compression method {method} not supported')
        if len(data) != usize:
            raise IOError(f'{name}: {len(data)} bytes, expected {usize}')
        return data


# --- ground-truth formats -------------------------------------------------------------------------

def _local(tag: str) -> str:
    return tag.rsplit('}', 1)[-1]


def page_xml_text(data: bytes) -> str:
    """PAGE-XML page text: each TextLine's TextEquiv/Unicode, regions and lines in document order.

    Falls back to the region's own TextEquiv when a region has no line text. ReadingOrder, when present,
    orders the regions."""
    root = ET.fromstring(data)
    regions = [e for e in root.iter() if _local(e.tag) == 'TextRegion']
    order = []
    for e in root.iter():
        if _local(e.tag) in ('RegionRefIndexed',):
            order.append((int(e.get('index', 0)), e.get('regionRef')))
    if order:
        rank = {ref: i for i, (_, ref) in enumerate(sorted(order))}
        regions.sort(key=lambda r: rank.get(r.get('id'), len(rank)))

    def unicode_of(el) -> str | None:
        for child in el:
            if _local(child.tag) == 'TextEquiv':
                for u in child:
                    if _local(u.tag) == 'Unicode':
                        return u.text or ''
        return None

    seen, out = set(), []
    for reg in regions:
        if id(reg) in seen:
            continue
        lines = [ln for ln in reg.iter() if _local(ln.tag) == 'TextLine']
        texts = [t for t in (unicode_of(ln) for ln in lines) if t]
        if not texts:
            t = unicode_of(reg)
            texts = [t] if t else []
        for sub in reg.iter():
            seen.add(id(sub))
        if texts:
            out.append('\n'.join(texts))
    return '\n\n'.join(out).strip()


@dataclasses.dataclass
class PageLine:
    region: str          # TextRegion id
    region_type: str     # the region's @type, else the 'type:' value in its @custom, else ''
    line: str            # TextLine id
    text: str            # TextEquiv/Unicode, whitespace collapsed
    baseline: list       # [(x, y), ...]; empty when the line has none
    y: float             # mean baseline y, else the mean Coords y, else 0


@dataclasses.dataclass
class PageXml:
    width: int
    height: int
    lines: list

    def text(self, *, order: str = 'document', regions=None, normalize: str | None = 'NFC') -> str:
        """Line text joined by newlines: in file order, or top to bottom by baseline (order='baseline').

        `regions` keeps only lines whose region_type is in it. Empty lines are dropped."""
        lines = [ln for ln in self.lines if ln.text and (regions is None or ln.region_type in regions)]
        if order == 'baseline':
            lines = sorted(lines, key=lambda ln: ln.y)
        elif order != 'document':
            raise ValueError(f'unknown order {order!r}')
        out = '\n'.join(ln.text for ln in lines)
        return unicodedata.normalize(normalize, out) if normalize else out


def _points(el) -> list:
    if el is None or not el.get('points'):
        return []
    return [tuple(int(float(v)) for v in pair.split(',')) for pair in el.get('points').split()]


def pagexml_parse(data: bytes) -> PageXml:
    """Every TextLine of a PAGE XML page with its region, baseline and text, in file order (no reordering).

    Callers apply their stratum's own admission checks (region types, line counts, bounds)."""
    root = ET.fromstring(data)
    page = next((e for e in root.iter() if _local(e.tag) == 'Page'), None)
    if page is None:
        raise ValueError('PAGE XML without a <Page>')
    lines = []
    for reg in page.iter():
        if _local(reg.tag) != 'TextRegion':
            continue
        custom = re.search(r'type:\s*([^;}\s]+)', reg.get('custom', ''))
        rtype = reg.get('type') or (custom[1] if custom else '')
        for ln in reg:
            if _local(ln.tag) != 'TextLine':
                continue
            text, baseline, coords = '', [], []
            for child in ln:
                tag = _local(child.tag)
                if tag == 'TextEquiv' and not text:
                    u = next((x for x in child if _local(x.tag) == 'Unicode'), None)
                    text = ' '.join((u.text or '').split()) if u is not None else ''
                elif tag == 'Baseline':
                    baseline = _points(child)
                elif tag == 'Coords':
                    coords = _points(child)
            ys = [y for _, y in (baseline or coords)]
            lines.append(PageLine(reg.get('id', ''), rtype, ln.get('id', ''), text, baseline,
                                  sum(ys) / len(ys) if ys else 0.0))
    return PageXml(int(page.get('imageWidth', 0)), int(page.get('imageHeight', 0)), lines)


def alto_text(data: bytes, rtl: bool = False) -> str:
    """ALTO page text: TextLine by TextLine, String CONTENT joined by spaces (HYP keeps its hyphen).

    Blocks come in file order, unless `rtl`: then by their right edge, rightmost first, for a right-to-left script
    whose file order is not its reading order (BiblIA, where 29 of the 40 drawn pages listed a column before the
    one to its right)."""
    root = ET.fromstring(data)
    blocks = []
    tbs = [b for b in root.iter() if _local(b.tag) == 'TextBlock']
    if rtl:
        tbs.sort(key=lambda b: -(float(b.get('HPOS', 0)) + float(b.get('WIDTH', 0))))
    for blk in tbs:
        lines = []
        for ln in blk.iter():
            if _local(ln.tag) != 'TextLine':
                continue
            words = []
            for w in ln:
                t = _local(w.tag)
                if t == 'String':
                    words.append(w.get('CONTENT', ''))
                elif t == 'HYP':
                    words[-1:] = [(words[-1] if words else '') + w.get('CONTENT', '-')]
            if any(words):
                lines.append(' '.join(x for x in words if x))
        if lines:
            blocks.append('\n'.join(lines))
    return '\n\n'.join(blocks).strip()


# --- candidates -----------------------------------------------------------------------------------

@dataclasses.dataclass
class Candidate:
    source: str          # source family, e.g. 'read2017'
    collection: str      # sub-collection, for the quarter cap
    page_id: str         # unique within the source
    stratum: str         # L1..L9, N1..N6
    licence: str
    item_url: str        # citation URL for the page or its record
    convention: str      # truth convention, short
    contamination: str   # 'low' | 'medium' | 'high'
    publish_image: bool  # owner 2026-10-16: never on the published bench, whatever this says
    script: str = 'Latn'
    era: str = ''
    kind: str = ''       # handwritten | typed | print | ledger | newspaper
    fetch: dict = dataclasses.field(default_factory=dict)   # how materialise() gets it

    @property
    def key(self) -> str:
        return f'{self.source}:{self.page_id}'

    def row(self) -> dict:
        return dataclasses.asdict(self)


def write_jsonl(path: Path, rows) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + '.part')
    with tmp.open('w') as f:
        for r in rows:
            f.write(json.dumps(r, ensure_ascii=False, sort_keys=True) + '\n')
    tmp.replace(path)


def read_jsonl(path: Path) -> list[dict]:
    with path.open() as f:
        return [json.loads(line) for line in f if line.strip()]
