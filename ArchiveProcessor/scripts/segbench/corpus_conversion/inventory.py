"""Read-only Finder scope and PDF inventory. All paths and hashes stay in private state."""

import argparse
from collections import Counter
import ctypes
import errno
import hashlib
import json
import os
from pathlib import Path
import plistlib
import stat
import sys
import tempfile
import unicodedata

import pymupdf

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from corpus_pairs import Index, JPEGS, JPEG_EXT
from corpus_survey import CORPUS, _libc

REPO = Path(__file__).resolve().parents[4]
STATE = Path.home() / ".local/state/archive-autonomous/W49.colab-corpus-convert/stage1"
FINDER_TAGS = b"com.apple.metadata:_kMDItemUserTags"
FINDER_INFO = b"com.apple.FinderInfo"
COLOURS = (None, "gray", "green", "purple", "blue", "yellow", "red", "orange")


def path_key(path):
    return tuple(unicodedata.normalize("NFD", part).casefold() for part in path.parts)


def identity(path):
    try:
        info = path.stat()
    except FileNotFoundError:
        return None
    return info.st_dev, info.st_ino


def private_destination(path, *sources):
    path = Path(path).resolve()
    protected_roots = (REPO, CORPUS, JPEGS, *sources)
    path_id = identity(path)
    ancestry = {identity(parent) for parent in (path, *path.parents)} - {None}
    key = path_key(path)
    for protected in protected_roots:
        protected = Path(protected).resolve()
        protected_key = path_key(protected)
        if (key[:len(protected_key)] == protected_key or protected_key[:len(key)] == key
                or identity(protected) in ancestry
                or (path_id is not None and any(identity(parent) == path_id
                                                for parent in (protected, *protected.parents)))):
            raise ValueError("state or output overlaps a source or the checkout")
    if any((parent / ".git").exists() for parent in (path, *path.parents)):
        raise ValueError("state or output is inside a Git checkout")
    return path


def atomic_json(path, value):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent, delete=False) as handle:
        temp = Path(handle.name)
        try:
            json.dump(value, handle, ensure_ascii=True, sort_keys=True, separators=(",", ":"))
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
            os.replace(temp, path)
            fd = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
            try:
                os.fsync(fd)
            finally:
                os.close(fd)
        finally:
            temp.unlink(missing_ok=True)


def get_xattr(path, name):
    # XATTR_NOFOLLOW: a symlink never inherits the scope of its target.
    raw = os.fsencode(path)
    size = _libc.getxattr(raw, name, None, 0, 0, 1)
    if size < 0:
        code = ctypes.get_errno()
        if code == errno.ENOATTR:
            return None
        raise OSError(code, os.strerror(code))
    data = ctypes.create_string_buffer(size)
    got = _libc.getxattr(raw, name, data, size, 0, 1)
    if got != size:
        raise ValueError("Finder attributes changed during scan")
    return data.raw


def finder(path):
    raw = get_xattr(path, FINDER_TAGS)
    entries = plistlib.loads(raw) if raw is not None else []
    if not isinstance(entries, list) or any(not isinstance(entry, str) for entry in entries):
        raise ValueError("invalid Finder tag property list")
    info = get_xattr(path, FINDER_INFO)
    if info is not None and len(info) != 32:
        raise ValueError("invalid FinderInfo length")
    colour = COLOURS[(info[9] >> 1) & 7] if info else None
    names = [entry.split("\n", 1)[0] for entry in entries]
    return names, entries, colour


def label_kind(tags, colour):
    box = "Box" in tags or "Red" in tags or colour == "red"
    folder = "Folder" in tags or "Purple" in tags or colour == "purple"
    if box and folder:
        return "ambiguous-label"
    return "box" if box else "folder" if folder else "item"


def walk(root, suffixes):
    def fail(error):
        raise error

    for directory, folders, files in os.walk(root, onerror=fail):
        parent = Path(directory)
        folders[:] = sorted(name for name in folders if not name.startswith(".") and
                            not (parent / name).is_symlink())
        for name in sorted(files):
            path = parent / name
            if name.startswith(".") or path.suffix.lower() not in suffixes:
                continue
            if stat.S_ISREG(path.lstat().st_mode):
                yield path.relative_to(root).as_posix()


def fingerprint(path):
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW), "rb") as handle:
        initial = os.fstat(handle.fileno())
        digest = hashlib.file_digest(handle, "sha256").hexdigest()
        end = os.fstat(handle.fileno())
    if (initial.st_size, initial.st_mtime_ns, initial.st_ctime_ns) != (
        end.st_size, end.st_mtime_ns, end.st_ctime_ns
    ):
        raise ValueError("source changed during hashing")
    return {"bytes": initial.st_size, "sha256": digest}


def describe(pdf_root, jpeg_root, index, row):
    rel = row["relativePath"]
    pdf = pdf_root / rel
    row.update(fingerprint(pdf))
    with pymupdf.open(pdf) as document:
        if document.needs_pass or not document.page_count:
            raise ValueError("locked or empty source PDF")
        row["pageCount"] = document.page_count
    jpeg, method, _ = index.pair(rel)
    # One original JPEG cannot represent a multi-page source.
    if jpeg and row["pageCount"] == 1:
        row["jpeg"] = {"relativePath": jpeg, **fingerprint(jpeg_root / jpeg)}
        row["pairing"] = method
    else:
        row["pairing"] = "multi-page-pdf" if row["pageCount"] > 1 else method
    return row


def inventory(pdf_root, jpeg_root):
    pdf_root, jpeg_root = [Path(root).resolve(strict=True) for root in (pdf_root, jpeg_root)]
    if not pdf_root.is_dir() or not jpeg_root.is_dir():
        raise ValueError("source roots must be directories")
    entries, selected_folders = [], set()
    scanned = 0
    for rel in walk(pdf_root, {".pdf"}):
        scanned += 1
        tags, raw, colour = finder(pdf_root / rel)
        names = set(tags)
        selected = {"Unread", "P10"} <= names
        kind = label_kind(names, colour)
        if selected:
            selected_folders.add(str(Path(rel).parent))
        if selected or kind != "item":
            entries.append(dict(relativePath=rel, tags=tags, finderTags=raw, colour=colour,
                                itemType=kind, selected=selected))
    entries = [row for row in entries if row["selected"] or str(Path(row["relativePath"]).parent) in selected_folders]
    index = Index(list(walk(jpeg_root, JPEG_EXT)))
    entries = [describe(pdf_root, jpeg_root, index, row) for row in entries]
    summary = {
        "scannedPDFs": scanned,
        "selectedPDFs": sum(row["selected"] for row in entries),
        "additionalLabels": sum(not row["selected"] for row in entries),
        "totalPDFs": len(entries),
        "folders": len(selected_folders),
        "pages": sum(row["pageCount"] for row in entries),
        "multiPagePDFs": sum(row["pageCount"] > 1 for row in entries),
        "pdfBytes": sum(row["bytes"] for row in entries),
        "jpegBytes": sum(row.get("jpeg", {}).get("bytes", 0) for row in entries),
        "itemTypes": dict(Counter(row["itemType"] for row in entries)),
        "pairing": dict(Counter(row["pairing"] for row in entries)),
    }
    return dict(schema=1, pdfRoot=str(pdf_root), jpegRoot=str(jpeg_root), entries=entries, summary=summary)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--pdf-root", type=Path, required=True)
    cli.add_argument("--jpeg-root", type=Path, required=True)
    cli.add_argument("--state", type=Path, default=STATE)
    args = cli.parse_args()
    os.umask(0o077)
    state = private_destination(args.state, args.pdf_root, args.jpeg_root)
    state.mkdir(mode=0o700, parents=True, exist_ok=True)
    if state.stat().st_uid != os.getuid() or state.stat().st_mode & 0o077:
        raise ValueError("inventory requires a private state directory")
    if (state / "corpus-manifest.json").exists() or (state / "page-kinds.sqlite").exists():
        raise ValueError("this inventory state already contains a checkpoint")
    manifest = inventory(args.pdf_root, args.jpeg_root)
    atomic_json(state / "corpus-manifest.json", manifest)
    print(json.dumps(manifest["summary"], sort_keys=True))


if __name__ == "__main__":
    main()
