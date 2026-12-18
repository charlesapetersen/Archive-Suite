"""W49.colab-corpus-convert-full: read-only hash manifest of the local Cold Storage copy.

The Dec 16 corpus backup came with `corpus-manifest-2026-12-16.tsv`; the Cold Storage copy
(`/Volumes/Archive Test/CP /To Process : Cold Storage Backup`) did not. This walks it read-only and writes a TSV
in the same schema (relativePath, bytes, sha256, colourLabel, finderTags) so `phase2_inventory.py --cold-tsv`
can dedup and classify it exactly as it does the corpus.

READ ONLY: every file is opened O_RDONLY | O_NOFOLLOW and Finder tags are read with getxattr(2)
(XATTR_NOFOLLOW). Symlinks are recorded as excluded, never followed. Nothing in the source is written.

    python3 cold_storage_manifest.py [--root R] [--out STATE/cold-storage-manifest.tsv] [--workers 6]
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
import csv
import hashlib
import json
import os
from pathlib import Path
import stat
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from inventory import COLOURS, atomic_json, finder, private_destination

DEFAULT_COLD_ROOT = Path("/Volumes/Archive Test/CP /To Process : Cold Storage Backup")
DEFAULT_OUT = Path("/Volumes/Archive Test/W49.colab-corpus-convert-full/stage1/cold-storage-manifest.tsv")
FIELDS = ("relativePath", "bytes", "sha256", "colourLabel", "finderTags")


def walk_files(root: Path) -> tuple[list[str], list[str]]:
    """Every regular file under root (relative POSIX paths, sorted) and every symlink (recorded, not followed)."""
    files: list[str] = []
    links: list[str] = []

    def fail(err: OSError) -> None:
        raise err  # an unreadable folder must stop the run, never shorten the manifest

    for dirpath, dirnames, filenames in os.walk(root, followlinks=False, onerror=fail):
        base = Path(dirpath)
        for name in list(dirnames):
            if (base / name).is_symlink():
                links.append((base / name).relative_to(root).as_posix())
                dirnames.remove(name)
        for name in filenames:
            path = base / name
            mode = path.lstat().st_mode
            rel = path.relative_to(root).as_posix()
            if stat.S_ISLNK(mode):
                links.append(rel)
            elif stat.S_ISREG(mode):
                files.append(rel)
    return sorted(files), sorted(links)


def describe(root: Path, rel: str) -> dict:
    path = root / rel
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW), "rb") as fh:
        size = os.fstat(fh.fileno()).st_size
        sha = hashlib.file_digest(fh, "sha256").hexdigest()
    names, _entries, colour = finder(path)
    return {
        "relativePath": rel,
        "bytes": size,
        "sha256": sha,
        "colourLabel": COLOURS.index(colour) if colour in COLOURS else 0,
        "finderTags": json.dumps(names, ensure_ascii=False),
    }


def build_cold_manifest(root: Path, out: Path, *, workers: int = 6) -> dict:
    root = Path(root).resolve(strict=True)
    if not root.is_dir():
        raise ValueError(f"Cold Storage root is not a directory: {root}")
    if not out.name or out.is_dir():
        raise ValueError(f"output must be a file path: {out}")
    out.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    st = out.parent.stat()
    if st.st_uid != os.getuid() or st.st_mode & 0o077:
        raise ValueError("Cold Storage manifest requires a private directory (0700)")
    files, links = walk_files(root)
    if not files:
        raise ValueError(f"no files under {root}")
    with tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", newline="", dir=out.parent, delete=False, suffix=".tsv"
    ) as handle:
        temp = Path(handle.name)
        try:
            writer = csv.DictWriter(handle, fieldnames=FIELDS, delimiter="\t", lineterminator="\n")
            writer.writeheader()
            total = 0
            with ThreadPoolExecutor(max_workers=workers) as ex:
                for row in ex.map(lambda rel: describe(root, rel), files, chunksize=16):
                    writer.writerow(row)
                    total += row["bytes"]
            handle.flush()
            os.fsync(handle.fileno())
            os.chmod(temp, 0o600)
            os.replace(temp, out)
        except BaseException:
            temp.unlink(missing_ok=True)
            raise
    dir_fd = os.open(out.parent, os.O_RDONLY)
    try:
        os.fsync(dir_fd)
    finally:
        os.close(dir_fd)
    receipt = {"root": str(root), "out": str(out), "files": len(files), "bytes": total, "symlinksNotFollowed": links}
    atomic_json(out.with_suffix(".receipt.json"), receipt)
    return receipt


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli.add_argument("--root", type=Path, default=DEFAULT_COLD_ROOT)
    cli.add_argument("--out", type=Path, default=DEFAULT_OUT)
    cli.add_argument("--workers", type=int, default=6)
    args = cli.parse_args()
    os.umask(0o077)
    out_dir = private_destination(args.out.parent, args.root)
    receipt = build_cold_manifest(args.root, out_dir / args.out.name, workers=args.workers)
    print(json.dumps(receipt, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
