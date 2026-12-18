"""W49.colab-corpus-convert-full Stage 2 (Mac side): compare the two open-weight readings and rank the frontier queue.

The Sherlock kit is read twice with `cluster_ocr.py bulk`: Qwen3.6-35B-A3B (the primary reading) and Qwen3.5-9B
(the disagreement checker), each into its own output folder (`<packed sha>.jpg.txt`, `_meta/<…>.json` with the
page kind, `escalate-*.jsonl` for pages with no transcript). This compares them page by page with normalized
Levenshtein similarity and writes `frontier-queue.jsonl`, the durable, difficulty-ranked list (§9.2) that spare $0
subscription capacity walks over weeks: pages the primary failed on first, then the lowest similarity, ties broken
handwritten > mixed > printed > typed. Every page is listed, so the queue can run until the whole corpus has a
frontier reading; `belowThreshold` marks the ones under the escalation threshold (default 0.85).

    python3 phase2_compare.py --kit KIT --primary OUT-35B --checker OUT-9B --out STATE [--threshold 0.85]
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import sys

from rapidfuzz.distance import Levenshtein

sys.path.insert(0, str(Path(__file__).resolve().parent))
from inventory import atomic_json

KIND_RANK = {"handwritten": 0, "mixed": 1, "printed": 2, "typed": 3, "typewritten": 3}


def kit_pages(kit: Path) -> dict[str, dict]:
    """packed sha -> the kit's page row (the first one that stores it; duplicates share the reading)."""
    pages: dict[str, dict] = {}
    for rows in sorted(kit.glob("pages-*.jsonl")):
        for line in rows.read_text(encoding="utf-8").splitlines():
            row = json.loads(line)
            if "packedSHA256" in row:
                pages.setdefault(row["packedSHA256"], {"rows": []})["rows"].append(row)
    return pages


def reading(out: Path, key: str) -> tuple[str | None, str | None]:
    text_file = out / f"{key}.txt"
    if not text_file.is_file():
        return None, None
    meta_file = out / "_meta" / f"{key}.json"
    kind = json.loads(meta_file.read_text(encoding="utf-8")).get("kind") if meta_file.is_file() else None
    return text_file.read_text(encoding="utf-8"), kind


def failures(out: Path) -> dict[str, str]:
    reasons = {}
    for path in sorted(out.glob("escalate-*.jsonl")):
        for line in path.read_text(encoding="utf-8").splitlines():
            row = json.loads(line)
            reasons[row["image"]] = row.get("reason") or "failed"
    return reasons


def compare(kit: Path, primary: Path, checker: Path, out: Path, *, threshold: float = 0.85) -> dict:
    pages = kit_pages(kit)
    primary_failed, checker_failed = failures(primary), failures(checker)
    queue = []
    for sha, info in pages.items():
        key = f"{sha}.jpg"
        first, kind = reading(primary, key)
        second, checker_kind = reading(checker, key)
        kind = kind or checker_kind
        row = {"packedSHA256": sha, "kind": kind,
               "sources": [{"sourceSHA256": r["sourceSHA256"], "page": r["page"],
                            "documentUUIDs": [d["documentUUID"] for d in r["documents"]]} for r in info["rows"]]}
        if first is None:
            row.update(tier=0, similarity=None, reason=primary_failed.get(key, "no primary reading"))
        elif second is None:
            row.update(tier=1, similarity=None, reason=checker_failed.get(key, "no checker reading"))
        else:
            similarity = Levenshtein.normalized_similarity(first, second)
            row.update(tier=2, similarity=round(similarity, 4), reason=None)
        row["belowThreshold"] = row["similarity"] is None or row["similarity"] < threshold
        queue.append(row)
    queue.sort(key=lambda r: (r["tier"], r["similarity"] if r["similarity"] is not None else -1.0,
                              KIND_RANK.get((r["kind"] or "").lower(), 4), r["packedSHA256"]))
    for rank, row in enumerate(queue, 1):
        row["rank"] = rank
    target = out / "frontier-queue.jsonl"
    tmp = target.with_suffix(".jsonl.tmp")
    tmp.write_text("".join(json.dumps(r, sort_keys=True) + "\n" for r in queue), encoding="utf-8")
    tmp.replace(target)
    summary = {
        "pages": len(queue),
        "primaryFailed": sum(r["tier"] == 0 for r in queue),
        "checkerMissing": sum(r["tier"] == 1 for r in queue),
        "compared": sum(r["tier"] == 2 for r in queue),
        "belowThreshold": sum(r["belowThreshold"] for r in queue),
        "threshold": threshold,
        "escalationShare": round(sum(r["belowThreshold"] for r in queue) / max(1, len(queue)), 4),
    }
    atomic_json(out / "frontier-queue-summary.json", summary)
    return summary


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli.add_argument("--kit", type=Path, required=True)
    cli.add_argument("--primary", type=Path, required=True)
    cli.add_argument("--checker", type=Path, required=True)
    cli.add_argument("--out", type=Path, required=True)
    cli.add_argument("--threshold", type=float, default=0.85)
    args = cli.parse_args()
    print(json.dumps(compare(args.kit, args.primary, args.checker, args.out, threshold=args.threshold), indent=2))


if __name__ == "__main__":
    main()
