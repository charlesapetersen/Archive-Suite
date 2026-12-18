#!/usr/bin/env python3
"""Lightweight streaming CHURRO-DS pre-freeze overlap & hygiene audit.

Streams the pinned CHURRO-DS cbeaba69179d5de122fbbc9e97b2a7d97942f688 inventory
(107 shards, 99,491 records) one record and one image at a time — preferring the
local internal-SSD mirror (`~/Library/Caches/ArchiveSuiteRehearsal/churro-index`,
synced via `--sync-index`) and falling back to `/Volumes/Archive Test` — keeping
peak RSS well below ~300 MB so strata-expansion workers never trip the Agent
Manager memory guard.

Checks performed:
  1. Shard integrity against pinned `churro-tree.json` LFS OIDs and release SHA.
  2. Language counts, optional script-regex counts, and metadata/text identifier hits.
  3. Normalized passage-anchor matching (bounded anchor set streamed through `rg -F`).
  4. Exact image byte SHA-256 comparison against all 99,491 CHURRO-DS pages (O(N_candidates) RAM).
  5. Optional held-out (`dev` + `test`, 2,340 pages) perceptual image audit streamed
     with `batch_size=1`, `memory_map=True`, and periodic `pa.default_memory_pool().release_unused()`.
  6. Intra-draw perceptual duplicate check across the candidate pages.
  7. Manifest duplicate check against `manifest.jsonl` and `manifest-ext-v1.jsonl`.
"""
from __future__ import annotations

import argparse
from collections import Counter
import gc
import gzip
import hashlib
from itertools import combinations
import json
import os
from pathlib import Path
import re
import resource
import shutil
import subprocess
import sys
import tempfile
import unicodedata

from churro_overlap import classify_match, image_fingerprints

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[3]
RESULTS = REPO / "ArchiveProcessor" / "segbench-results" / "bench-corpus"
DEFAULT_LOCAL_INDEX_ROOT = Path.home() / "Library" / "Caches" / "ArchiveSuiteRehearsal" / "churro-index"
DEFAULT_ARCHIVE_ROOT = Path("/Volumes/Archive Test/ArchiveSuiteRehearsal-offload")
DEFAULT_META_DIRNAME = "W52.bench-lang-script-expand-20261214-n20"
DEFAULT_SHA_DIRNAME = "W52.bench-lang-script-expand-20261214-next3"
PINNED_RELEASE = "cbeaba69179d5de122fbbc9e97b2a7d97942f688"
EXPECTED_SHARDS = 107
EXPECTED_SPLITS = {"train": 97151, "dev": 1170, "test": 1170}
IMAGE_EXTS = (".jpg", ".jpeg", ".png", ".tif", ".tiff", ".webp")


def peak_rss_mb() -> float:
    """Return process peak resident set size in MiB (macOS reports bytes, Linux KiB)."""
    ru = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    divisor = 1024 * 1024 if sys.platform == "darwin" else 1024
    return round(ru / divisor, 2)


def normalize_text(text: str) -> str:
    """NFKD casefolded alnum-only normalization (drops combining marks, punctuation, spaces, tatweel)."""
    decomposed = unicodedata.normalize("NFKD", (text or "").casefold())
    stripped = "".join(ch for ch in decomposed if not unicodedata.combining(ch))
    return re.sub(r"[^\w]|_|ـ", "", stripped)


def file_sha256_streaming(path: Path, chunk_size: int = 1024 * 1024) -> str:
    """Compute SHA-256 of a file in fixed-size chunks without reading it into RAM."""
    h = hashlib.sha256()
    with path.open("rb") as fh:
        while True:
            chunk = fh.read(chunk_size)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def load_stage_rows(stage_dir: Path, pairs_path: Path | None = None) -> list[dict]:
    """Load staged candidate page rows from `source-pairs.jsonl`."""
    path = pairs_path or (stage_dir / "source-pairs.jsonl")
    rows = [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    if not rows:
        raise ValueError(f"no candidate rows found in {path}")
    return rows


def find_page_file(pages_dir: Path, row: dict, exts: tuple[str, ...]) -> Path:
    """Locate a staged page image or text file for a candidate row."""
    prefix = f"{row['source']}__{row['page_id']}"
    for ext in exts:
        cand = pages_dir / f"{prefix}{ext}"
        if cand.is_file():
            return cand
    for ext in exts:
        cand = pages_dir / f"{row['page_id']}{ext}"
        if cand.is_file():
            return cand
    raise FileNotFoundError(f"missing staged file for {prefix} (extensions {exts}) in {pages_dir}")


def build_passage_anchors(
    texts: list[str],
    anchor_len: int = 48,
    stride: int = 20,
    max_anchors: int = 4000,
) -> tuple[list[str], int]:
    """Build bounded sorted normalized passage anchors, auto-widening stride if needed."""
    normalized = [normalize_text(t) for t in texts]
    effective_stride = max(1, stride)
    while True:
        anchors: set[str] = set()
        for text in normalized:
            if len(text) < anchor_len:
                continue
            for offset in range(0, len(text) - anchor_len + 1, effective_stride):
                anchors.add(text[offset : offset + anchor_len])
        if len(anchors) <= max_anchors or effective_stride >= anchor_len * 4:
            return sorted(anchors), effective_stride
        effective_stride = max(effective_stride + 8, int(effective_stride * 1.5))


class _PassageMatcher:
    """Streams normalized transcriptions against a bounded fixed-string anchor set."""

    def __init__(self, anchors: list[str], temp_dir: Path):
        self.anchors = anchors
        self.anchors_path = temp_dir / "anchors.txt"
        self.hits_path = temp_dir / "passage-hits.txt"
        self.rg_bin = shutil.which("rg")
        self._proc = None
        self._hits_fh = None
        self._py_hits: set[str] = set()
        self._prefix_index: dict[str, list[str]] = {}
        self._prefix_len = 6

        if not anchors:
            return
        if self.rg_bin:
            self.anchors_path.write_text("\n".join(anchors) + "\n", encoding="utf-8")
            self._hits_fh = self.hits_path.open("w", encoding="utf-8")
            self._proc = subprocess.Popen(
                [self.rg_bin, "-a", "-F", "-o", "-f", str(self.anchors_path), "-"],
                stdin=subprocess.PIPE,
                stdout=self._hits_fh,
                text=True,
                encoding="utf-8",
            )
        else:
            for anchor in anchors:
                key = anchor[: self._prefix_len]
                self._prefix_index.setdefault(key, []).append(anchor)

    def feed(self, normalized_text: str) -> None:
        if not self.anchors or not normalized_text:
            return
        if self._proc is not None and self._proc.stdin is not None:
            self._proc.stdin.write(normalized_text + "\n")
            return
        # Pure-Python fallback when ripgrep is absent: prefix-filtered substring scan.
        plen = self._prefix_len
        seen_keys = {normalized_text[i : i + plen] for i in range(0, max(0, len(normalized_text) - plen + 1))}
        for key in seen_keys:
            cands = self._prefix_index.get(key)
            if not cands:
                continue
            for anchor in cands:
                if anchor in normalized_text:
                    self._py_hits.add(anchor)

    def finish(self) -> list[str]:
        if not self.anchors:
            return []
        if self._proc is not None:
            assert self._proc.stdin is not None
            self._proc.stdin.close()
            rc = self._proc.wait()
            if self._hits_fh is not None:
                self._hits_fh.close()
            if rc not in (0, 1):
                raise RuntimeError(f"ripgrep passage matcher exited with rc={rc}")
            lines = self.hits_path.read_text(encoding="utf-8").splitlines()
            return sorted(set(lines))
        return sorted(self._py_hits)


def check_manifest_duplicates(
    rows: list[dict],
    manifests: list[Path],
    ignore_stratum: str | None = None,
) -> dict[str, list[dict]]:
    """Stream existing manifests to detect duplicate image_sha256, truth_sha256, or page_id."""
    cand_images = {r["image_sha256"]: r["page_id"] for r in rows if r.get("image_sha256")}
    cand_truths = {r["truth_sha256"]: r["page_id"] for r in rows if r.get("truth_sha256")}
    cand_pages = {(r["source"], r["page_id"]) for r in rows if r.get("source") and r.get("page_id")}
    dups: dict[str, list[dict]] = {"image": [], "truth": [], "page_id": []}

    for mpath in manifests:
        if not mpath.is_file():
            continue
        with mpath.open("r", encoding="utf-8") as fh:
            for line in fh:
                line = line.strip()
                if not line:
                    continue
                rec = json.loads(line)
                if ignore_stratum and rec.get("stratum") == ignore_stratum:
                    continue
                img = rec.get("image_sha256")
                if img and img in cand_images:
                    dups["image"].append({
                        "candidate_page_id": cand_images[img],
                        "existing_stratum": rec.get("stratum"),
                        "existing_page_id": rec.get("page_id"),
                        "manifest": mpath.name,
                    })
                tr = rec.get("truth_sha256")
                if tr and tr in cand_truths:
                    dups["truth"].append({
                        "candidate_page_id": cand_truths[tr],
                        "existing_stratum": rec.get("stratum"),
                        "existing_page_id": rec.get("page_id"),
                        "manifest": mpath.name,
                    })
                key = (rec.get("source"), rec.get("page_id"))
                if key in cand_pages:
                    dups["page_id"].append({
                        "source": key[0],
                        "page_id": key[1],
                        "existing_stratum": rec.get("stratum"),
                        "manifest": mpath.name,
                    })
    return dups


def audit_intradraw(fingerprints: dict[str, dict]) -> tuple[int, list[list], int]:
    """Check all pairs inside the candidate draw for exact or perceptual duplicates."""
    matches = []
    borderline = 0
    keys = sorted(fingerprints.keys())
    pair_count = len(keys) * (len(keys) - 1) // 2
    for left, right in combinations(keys, 2):
        res = classify_match(fingerprints[left], fingerprints[right])
        if res is None:
            continue
        kind, dh64, dh256, r_val = res
        if kind == "borderline":
            borderline += 1
        else:
            matches.append([left, right, kind, dh64, dh256, r_val])
    return pair_count, matches, borderline


def audit_heldout_perceptual(
    shards: list[dict],
    dev_test_dir: Path,
    fingerprints: dict[str, dict],
    verify_shard_sha: bool = True,
) -> dict:
    """Stream dev/test parquet shards one row at a time and release PyArrow pool memory."""
    import pyarrow as pa
    from pyarrow import parquet

    pool = pa.default_memory_pool()
    held_counts: Counter[str] = Counter()
    confirmed: list[list] = []
    borderline: list[list] = []

    for shard in shards:
        path = Path(shard["path"])
        split = path.name.split("-")[0]
        if split == "train":
            continue
        dest = dev_test_dir / path.name
        if not dest.is_file():
            raise FileNotFoundError(f"missing held-out parquet shard: {dest}")
        if verify_shard_sha:
            actual_sha = file_sha256_streaming(dest)
            expected_sha = shard["lfs"]["oid"]
            if actual_sha != expected_sha:
                raise ValueError(f"shard SHA mismatch for {path.name}: {actual_sha} != {expected_sha}")

        pf = parquet.ParquetFile(dest, memory_map=True)
        row_idx = 0
        for batch in pf.iter_batches(batch_size=1, columns=["image"]):
            img_col = batch.column(0)
            cell = img_col[0].as_py()
            raw_bytes = cell["bytes"] if isinstance(cell, dict) else bytes(cell)
            current = image_fingerprints(raw_bytes)
            del raw_bytes, cell, img_col, batch
            held_counts[split] += 1
            row_idx += 1
            for label, cand_fp in fingerprints.items():
                res = classify_match(current, cand_fp)
                if res is None:
                    continue
                kind, dh64, dh256, r_val = res
                entry = [path.name, held_counts[split], label, kind, dh64, dh256, r_val]
                if kind == "borderline":
                    borderline.append(entry)
                else:
                    confirmed.append(entry)
            if row_idx % 32 == 0:
                pool.release_unused()
        del pf
        gc.collect()
        pool.release_unused()

    borderline.sort(key=lambda item: -item[-1])
    return {
        "heldout_pages": dict(held_counts),
        "heldout_pairs": sum(held_counts.values()) * len(fingerprints),
        "heldout_matches": confirmed,
        "heldout_borderline_count": len(borderline),
        "heldout_borderline_top": borderline[:20],
    }


def resolve_inventory_paths(
    local_index_root: Path | None = DEFAULT_LOCAL_INDEX_ROOT,
    archive_root: Path = DEFAULT_ARCHIVE_ROOT,
    meta_dirname: str = DEFAULT_META_DIRNAME,
    sha_dirname: str = DEFAULT_SHA_DIRNAME,
    expected_shards: int | None = EXPECTED_SHARDS,
) -> dict:
    """Resolve CHURRO-DS inventory paths, preferring local_index_root over archive_root."""
    min_shards = expected_shards if expected_shards is not None else 1
    inventory_source = ""
    inventory_root: Path | None = None
    tree_path: Path | None = None
    meta_dir: Path | None = None
    sha_dir: Path | None = None

    if local_index_root is not None:
        local_tree = local_index_root / "churro-tree.json"
        local_meta = local_index_root / "churro-metadata"
        local_sha = local_index_root / "churro-image-sha256"
        if local_tree.is_file() and local_meta.is_dir() and local_sha.is_dir():
            tree_valid = False
            try:
                if local_tree.stat().st_size > 0:
                    parsed_tree = json.loads(local_tree.read_text(encoding="utf-8"))
                    tree_valid = isinstance(parsed_tree, list) and len(parsed_tree) > 0
            except (OSError, ValueError, UnicodeDecodeError):
                tree_valid = False
            if tree_valid:
                meta_count = sum(1 for _ in local_meta.glob("*.jsonl.gz"))
                sha_count = sum(1 for _ in local_sha.glob("*.json"))
                if meta_count >= min_shards and sha_count >= min_shards:
                    inventory_source = "local_index"
                    inventory_root = local_index_root
                    tree_path = local_tree
                    meta_dir = local_meta
                    sha_dir = local_sha

    if not inventory_source:
        meta_root = archive_root / meta_dirname
        tree_path = meta_root / "churro-tree.json"
        meta_dir = meta_root / "churro-metadata"
        sha_dir = archive_root / sha_dirname / "churro-image-sha256"
        for req in (tree_path, meta_dir, sha_dir):
            if not req.exists():
                local_hint = f" (local index checked: {local_index_root})" if local_index_root is not None else ""
                raise FileNotFoundError(
                    f"CHURRO-DS inventory path not available: {req}{local_hint}. "
                    "Sync the local index with --sync-index or ensure /Volumes/Archive Test is mounted."
                )
        inventory_source = "archive_root"
        inventory_root = archive_root

    dev_test_dir: Path | None = None
    dev_test_candidates: list[Path] = []
    if local_index_root is not None:
        dev_test_candidates.append(local_index_root / "churro-dev-test")
    dev_test_candidates.append(archive_root / meta_dirname / "churro-dev-test")
    for cand in dev_test_candidates:
        if cand.is_dir() and any(cand.glob("*.parquet")):
            dev_test_dir = cand
            break

    return {
        "inventory_source": inventory_source,
        "inventory_root": inventory_root,
        "tree_path": tree_path,
        "meta_dir": meta_dir,
        "sha_dir": sha_dir,
        "dev_test_dir": dev_test_dir,
    }


def validate_index_integrity(tree_path: Path, meta_dir: Path, sha_dir: Path) -> dict:
    """Validate all shard metadata files and image-SHA-256 receipts against churro-tree.json."""
    shards = json.loads(tree_path.read_text(encoding="utf-8"))
    if not isinstance(shards, list) or not shards:
        raise ValueError(f"invalid or empty churro-tree.json: {tree_path}")
    total_images = 0
    for shard in shards:
        stem = Path(shard["path"]).stem
        meta_file = meta_dir / f"{stem}.jsonl.gz"
        sha_file = sha_dir / f"{stem}.json"
        if not meta_file.is_file() or meta_file.stat().st_size == 0:
            raise FileNotFoundError(f"missing or empty metadata shard: {meta_file}")
        if not sha_file.is_file():
            raise FileNotFoundError(f"missing image-SHA-256 receipt: {sha_file}")
        receipt = json.loads(sha_file.read_text(encoding="utf-8"))
        if receipt.get("release") != PINNED_RELEASE:
            raise ValueError(f"receipt release mismatch in {stem}.json: {receipt.get('release')}")
        if receipt.get("shard_sha256") != shard["lfs"]["oid"]:
            raise ValueError(f"receipt shard_sha256 mismatch in {stem}.json")
        total_images += len(receipt["image_sha256"])
    return {
        "release": PINNED_RELEASE,
        "shards": len(shards),
        "metadata_files": len(shards),
        "sha256_files": len(shards),
        "total_images": total_images,
    }


def sync_local_index(
    archive_root: Path = DEFAULT_ARCHIVE_ROOT,
    local_index_root: Path = DEFAULT_LOCAL_INDEX_ROOT,
    meta_dirname: str = DEFAULT_META_DIRNAME,
    sha_dirname: str = DEFAULT_SHA_DIRNAME,
) -> dict:
    """Mirror churro-tree.json, churro-metadata/*.jsonl.gz, and churro-image-sha256/*.json to local_index_root."""
    meta_root = archive_root / meta_dirname
    src_tree = meta_root / "churro-tree.json"
    src_meta = meta_root / "churro-metadata"
    src_sha = archive_root / sha_dirname / "churro-image-sha256"
    for req in (src_tree, src_meta, src_sha):
        if not req.exists():
            raise FileNotFoundError(
                f"CHURRO-DS archive source path not available: {req}. "
                "Ensure /Volumes/Archive Test is mounted."
            )

    shards = json.loads(src_tree.read_text(encoding="utf-8"))
    if not isinstance(shards, list) or not shards:
        raise ValueError(f"invalid or empty churro-tree.json: {src_tree}")

    local_index_root.parent.mkdir(parents=True, exist_ok=True)
    tmp_dir = Path(tempfile.mkdtemp(prefix=".churro-index-sync-", dir=str(local_index_root.parent)))
    try:
        stage_tree = tmp_dir / "churro-tree.json"
        stage_meta = tmp_dir / "churro-metadata"
        stage_sha = tmp_dir / "churro-image-sha256"
        stage_meta.mkdir()
        stage_sha.mkdir()

        shutil.copy2(src_tree, stage_tree)
        if stage_tree.stat().st_size != src_tree.stat().st_size:
            raise IOError(f"size mismatch copying {src_tree}")
        total_bytes = stage_tree.stat().st_size

        for shard in shards:
            stem = Path(shard["path"]).stem
            s_meta = src_meta / f"{stem}.jsonl.gz"
            d_meta = stage_meta / f"{stem}.jsonl.gz"
            s_sha = src_sha / f"{stem}.json"
            d_sha = stage_sha / f"{stem}.json"
            if not s_meta.is_file():
                raise FileNotFoundError(f"missing source metadata shard: {s_meta}")
            if not s_sha.is_file():
                raise FileNotFoundError(f"missing source image-SHA-256 receipt: {s_sha}")
            shutil.copy2(s_meta, d_meta)
            shutil.copy2(s_sha, d_sha)
            if d_meta.stat().st_size != s_meta.stat().st_size:
                raise IOError(f"size mismatch copying {s_meta}")
            if d_sha.stat().st_size != s_sha.stat().st_size:
                raise IOError(f"size mismatch copying {s_sha}")
            total_bytes += d_meta.stat().st_size + d_sha.stat().st_size

        integrity = validate_index_integrity(stage_tree, stage_meta, stage_sha)

        local_index_root.mkdir(parents=True, exist_ok=True)
        backup_dir = tmp_dir / "backup"
        backup_dir.mkdir()
        swap_items = (
            ("churro-metadata", stage_meta),
            ("churro-image-sha256", stage_sha),
            ("churro-tree.json", stage_tree),
        )
        backed_up: list[str] = []
        swapped: list[str] = []
        try:
            for name, staged in swap_items:
                target = local_index_root / name
                if target.exists():
                    os.replace(target, backup_dir / name)
                    backed_up.append(name)
                os.replace(staged, target)
                swapped.append(name)
        except Exception:
            for name in reversed(swapped):
                target = local_index_root / name
                if target.is_dir():
                    shutil.rmtree(target, ignore_errors=True)
                elif target.exists():
                    target.unlink(missing_ok=True)
            for name in reversed(backed_up):
                backup_path = backup_dir / name
                if backup_path.exists():
                    os.replace(backup_path, local_index_root / name)
            raise

        return {
            "status": "ok",
            "source_archive_root": str(archive_root),
            "local_index_root": str(local_index_root),
            **integrity,
            "bytes_copied": total_bytes,
        }
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


def run_local_audit(
    stage_dir: Path,
    *,
    stratum: str = "",
    draw_sha256: str = "",
    identifiers_pattern: str = "",
    language_name: str = "",
    script_regex: str = "",
    extra_image_sha256: list[str] | None = None,
    local_index_root: Path | None = None,
    archive_root: Path = DEFAULT_ARCHIVE_ROOT,
    meta_dirname: str = DEFAULT_META_DIRNAME,
    sha_dirname: str = DEFAULT_SHA_DIRNAME,
    anchor_len: int = 48,
    anchor_stride: int = 20,
    max_anchors: int = 4000,
    skip_heldout_perceptual: bool = False,
    require_heldout_perceptual: bool = False,
    manifests: list[Path] | None = None,
    pairs_path: Path | None = None,
    verify_shard_sha: bool = True,
    expected_shards: int | None = EXPECTED_SHARDS,
) -> dict:
    """Run the full streaming CHURRO-DS audit against local_index_root or Archive Test."""
    effective_local_root = (
        local_index_root
        if local_index_root is not None
        else (DEFAULT_LOCAL_INDEX_ROOT if archive_root == DEFAULT_ARCHIVE_ROOT else None)
    )
    inv = resolve_inventory_paths(
        local_index_root=effective_local_root,
        archive_root=archive_root,
        meta_dirname=meta_dirname,
        sha_dirname=sha_dirname,
        expected_shards=expected_shards,
    )
    tree_path: Path = inv["tree_path"]
    meta_dir: Path = inv["meta_dir"]
    sha_dir: Path = inv["sha_dir"]
    dev_test_dir: Path | None = inv["dev_test_dir"]
    inventory_source: str = inv["inventory_source"]
    inventory_root: Path = inv["inventory_root"]

    shards = json.loads(tree_path.read_text(encoding="utf-8"))
    rows = load_stage_rows(stage_dir, pairs_path=pairs_path)
    pages_dir = stage_dir / "pages"

    texts = [find_page_file(pages_dir, r, (".txt",)).read_text(encoding="utf-8") for r in rows]
    anchors, effective_stride = build_passage_anchors(
        texts, anchor_len=anchor_len, stride=anchor_stride, max_anchors=max_anchors
    )
    del texts

    id_re = re.compile(identifiers_pattern, re.I) if identifiers_pattern else None
    sc_re = re.compile(script_regex) if script_regex else None

    candidate_shas: dict[str, str] = {}
    for r in rows:
        if r.get("image_sha256"):
            candidate_shas[r["image_sha256"]] = r["page_id"]
    for extra in extra_image_sha256 or []:
        if extra:
            candidate_shas[extra] = f"extra:{extra[:12]}"

    split_rows: Counter[str] = Counter()
    languages: Counter[str] = Counter()
    metadata_id_hits: list[list] = []
    text_id_hit_count = 0
    text_id_samples: list[list] = []
    script_record_count = 0
    image_hits: list[dict] = []
    total_churro_images = 0

    with tempfile.TemporaryDirectory(prefix="churro-stream-") as tmp:
        matcher = _PassageMatcher(anchors, Path(tmp))
        for shard in shards:
            stem = Path(shard["path"]).stem
            split = stem.split("-")[0]

            # 1) Exact image byte SHA-256 check (O(candidate_pages) RAM).
            receipt = json.loads((sha_dir / f"{stem}.json").read_text(encoding="utf-8"))
            if receipt.get("release") != PINNED_RELEASE:
                raise ValueError(f"receipt release mismatch in {stem}.json: {receipt.get('release')}")
            if receipt.get("shard_sha256") != shard["lfs"]["oid"]:
                raise ValueError(f"receipt shard_sha256 mismatch in {stem}.json")
            shard_hashes = receipt["image_sha256"]
            total_churro_images += len(shard_hashes)
            for idx, h in enumerate(shard_hashes):
                if h in candidate_shas:
                    image_hits.append({
                        "shard": stem,
                        "row_index": idx,
                        "image_sha256": h,
                        "candidate_page_id": candidate_shas[h],
                    })
            expected_count = len(shard_hashes)
            del receipt, shard_hashes

            # 2) Stream metadata + cleaned_transcription line by line.
            shard_rows = 0
            with gzip.open(meta_dir / f"{stem}.jsonl.gz", "rt", encoding="utf-8") as data:
                for line in data:
                    record = json.loads(line)
                    shard_rows += 1
                    languages[str(record.get("main_language") or "")] += 1
                    cleaned = record.get("cleaned_transcription") or ""
                    if sc_re is not None and sc_re.search(cleaned):
                        script_record_count += 1
                    if id_re is not None:
                        meta_str = " ".join(
                            str(record.get(f) or "")
                            for f in ("dataset_id", "example_id", "image", "main_language")
                        )
                        if id_re.search(meta_str):
                            metadata_id_hits.append([stem, record.get("dataset_id"), record.get("example_id")])
                        elif id_re.search(cleaned):
                            text_id_hit_count += 1
                            if len(text_id_samples) < 20:
                                text_id_samples.append([stem, record.get("dataset_id"), record.get("example_id")])
                    matcher.feed(normalize_text(cleaned))
            if shard_rows != expected_count:
                raise ValueError(f"row count mismatch in {stem}: {shard_rows} != {expected_count}")
            split_rows[split] += shard_rows

        passage_hits = matcher.finish()

    # 3) Candidate fingerprints + intra-draw perceptual check.
    fingerprints = {
        r["page_id"]: image_fingerprints(find_page_file(pages_dir, r, IMAGE_EXTS).read_bytes())
        for r in rows
    }
    intradraw_pairs, intradraw_matches, intradraw_borderline = audit_intradraw(fingerprints)

    # 4) Optional held-out (dev+test) perceptual check, streamed 1 row at a time.
    if skip_heldout_perceptual:
        heldout_info = {
            "heldout_perceptual_skipped": True,
            "heldout_perceptual": {
                "checked": False,
                "skipped": True,
                "reason": "skipped by --skip-heldout-perceptual",
            },
            "heldout_pages": {},
            "heldout_pairs": 0,
            "heldout_matches": [],
            "heldout_borderline_count": 0,
        }
    elif dev_test_dir is None:
        if require_heldout_perceptual:
            raise FileNotFoundError(
                "CHURRO-DS held-out perceptual directory churro-dev-test/ is unavailable "
                "(Archive Test offline) and --require-heldout-perceptual was specified."
            )
        heldout_info = {
            "heldout_perceptual_skipped": True,
            "heldout_perceptual": {
                "checked": False,
                "skipped": True,
                "reason": "churro-dev-test unavailable (Archive Test offline)",
            },
            "heldout_pages": {},
            "heldout_pairs": 0,
            "heldout_matches": [],
            "heldout_borderline_count": 0,
        }
    else:
        heldout_info = {
            "heldout_perceptual_skipped": False,
            "heldout_perceptual": {
                "checked": True,
                "skipped": False,
                "dir": str(dev_test_dir),
            },
            **audit_heldout_perceptual(
                shards, dev_test_dir, fingerprints, verify_shard_sha=verify_shard_sha
            ),
        }

    # 5) Manifest duplicate check.
    manifest_paths = manifests if manifests is not None else [
        RESULTS / "manifest.jsonl",
        RESULTS / "manifest-ext-v1.jsonl",
    ]
    manifest_dups = check_manifest_duplicates(rows, manifest_paths, ignore_stratum=stratum or None)

    source_label = "local internal-SSD index" if inventory_source == "local_index" else "Archive Test"
    result: dict = {
        "stratum": stratum,
        "draw_sha256": draw_sha256,
        "release": PINNED_RELEASE,
        "inventory_source": inventory_source,
        "inventory_root": str(inventory_root),
        "shards": len(shards),
        "split_rows": dict(split_rows),
        "anchors": len(anchors),
        "anchor_len": anchor_len,
        "anchor_stride": effective_stride,
        "metadata_identifier_hits": metadata_id_hits,
        "text_identifier_hits": text_id_hit_count,
        "text_identifier_samples": text_id_samples,
        "passage_hits": passage_hits[:50],
        "passage_hit_count": len(passage_hits),
        "image_byte_sha256_checked": total_churro_images,
        "image_byte_sha256_hits": image_hits,
        "intradraw_pairs": intradraw_pairs,
        "intradraw_matches": intradraw_matches,
        "intradraw_borderline_count": intradraw_borderline,
        "manifest_duplicates": manifest_dups,
        **heldout_info,
        "peak_rss_mb": peak_rss_mb(),
        "method": (
            f"All {len(shards)} pinned shards ({sum(split_rows.values()):,} records) streamed locally "
            f"via churro_audit_stream.py against verified metadata/text snapshots and image-SHA-256 "
            f"receipts on {source_label}; NFKD alnum-folded {anchor_len}-char passage anchors "
            f"(stride {effective_stride})."
        ),
    }
    if language_name:
        key = f"{re.sub(r'[^a-z0-9]+', '_', language_name.lower()).strip('_')}_language_records"
        result[key] = sum(v for k, v in languages.items() if k.lower() == language_name.lower())
    if script_regex:
        result["script_regex_records"] = script_record_count
    return result


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Lightweight streaming CHURRO-DS pre-freeze overlap & hygiene audit."
    )
    parser.add_argument("--stage", type=Path, default=None, help="Stage directory containing source-pairs.jsonl and pages/.")
    parser.add_argument("--out", type=Path, default=None, help="Output JSON path for the audit record.")
    parser.add_argument("--stratum", default="", help="Stratum ID (e.g. N53, L37).")
    parser.add_argument("--draw-sha256", default="", help="Draw digest SHA-256 if already computed.")
    parser.add_argument("--identifiers", default="", help="Case-insensitive regex of work/archive/editor identifiers.")
    parser.add_argument("--language", default="", help="Main CHURRO-DS language name to report explicitly (e.g. Arabic).")
    parser.add_argument("--script-regex", default="", help="Optional regex for target-script character hits in cleaned_transcription.")
    parser.add_argument("--extra-image-sha256", action="append", default=[], help="Extra SHA-256 (e.g. source PDF/DjVu) to check.")
    parser.add_argument(
        "--local-index-root",
        type=Path,
        default=None,
        help=f"Local internal-SSD CHURRO-DS index mirror (default: {DEFAULT_LOCAL_INDEX_ROOT}).",
    )
    parser.add_argument("--archive-root", type=Path, default=DEFAULT_ARCHIVE_ROOT, help="Root of ArchiveSuiteRehearsal-offload.")
    parser.add_argument("--anchor-len", type=int, default=48, help="Normalized passage anchor length (default: 48).")
    parser.add_argument("--anchor-stride", type=int, default=20, help="Initial anchor stride (default: 20).")
    parser.add_argument("--max-anchors", type=int, default=4000, help="Cap on anchor count to keep matcher RAM low (default: 4000).")
    parser.add_argument("--skip-heldout-perceptual", action="store_true", help="Skip dev/test parquet perceptual check.")
    parser.add_argument(
        "--require-heldout-perceptual",
        action="store_true",
        help="Fail with FileNotFoundError if churro-dev-test/ is unavailable instead of skipping gracefully.",
    )
    parser.add_argument(
        "--sync-index",
        action="store_true",
        help="Copy churro-tree.json, churro-metadata/*.jsonl.gz, and churro-image-sha256/*.json from --archive-root to --local-index-root and validate receipts.",
    )
    parser.add_argument("--pairs", type=Path, default=None, help="Optional explicit path to source-pairs.jsonl.")
    args = parser.parse_args(argv)

    if args.sync_index:
        summary = sync_local_index(
            archive_root=args.archive_root,
            local_index_root=args.local_index_root or DEFAULT_LOCAL_INDEX_ROOT,
            meta_dirname=DEFAULT_META_DIRNAME,
            sha_dirname=DEFAULT_SHA_DIRNAME,
        )
        print(json.dumps(summary, indent=2, ensure_ascii=False), flush=True)
        return 0

    if args.skip_heldout_perceptual and args.require_heldout_perceptual:
        parser.error("--skip-heldout-perceptual and --require-heldout-perceptual are mutually exclusive")

    if args.stage is None or args.out is None:
        parser.error("--stage and --out are required unless --sync-index is set")

    result = run_local_audit(
        args.stage,
        stratum=args.stratum,
        draw_sha256=args.draw_sha256,
        identifiers_pattern=args.identifiers,
        language_name=args.language,
        script_regex=args.script_regex,
        extra_image_sha256=args.extra_image_sha256,
        local_index_root=args.local_index_root,
        archive_root=args.archive_root,
        anchor_len=args.anchor_len,
        anchor_stride=args.anchor_stride,
        max_anchors=args.max_anchors,
        skip_heldout_perceptual=args.skip_heldout_perceptual,
        require_heldout_perceptual=args.require_heldout_perceptual,
        pairs_path=args.pairs,
    )
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(result, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    summary = {k: v for k, v in result.items() if k not in ("heldout_borderline_top", "text_identifier_samples")}
    print(json.dumps(summary, ensure_ascii=False), flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
