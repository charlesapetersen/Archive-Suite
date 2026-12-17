#!/usr/bin/env python3
"""Colab-compatible preparation helper for family-coverage / boxes OCR packs.

Replaces Sherlock's container-specific `+cu129` check in `family_setup.py check` with a Colab-safe
check that downloads pinned Hugging Face snapshots onto local `/content/hf` via `boxes_setup.download`,
verifies architecture support in the installed vLLM + `mineru-vl-utils` when required, and writes
`prepared.json` (`state: 'ready'`) into both split directories (895 and 96).
"""
from __future__ import annotations

import importlib
import importlib.metadata as md
import json
import sys
import traceback
from pathlib import Path

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))


def _pkg_version(name: str) -> str | None:
    try:
        return md.version(name)
    except md.PackageNotFoundError:
        return None


def stage_public_pilot(selection: Path, dataset: Path, output: Path) -> None:
    """Select checksum-pinned rows from Colab's frozen public manifest."""
    rows = [json.loads(line) for line in dataset.read_text().splitlines() if line.strip()]
    public = {row["id"]: row for row in rows}
    if len(rows) != len(public):
        raise ValueError("Duplicate page IDs in the public manifest")
    chosen = json.loads(selection.read_text())
    if not chosen or len({row["id"] for row in chosen}) != len(chosen):
        raise ValueError("The pilot needs a nonempty list of distinct pages")
    selected = []
    for row in chosen:
        found = public.get(row["id"])
        if found is None or found["sha256"] != row["sha256"]:
            raise ValueError(f"Pilot page missing or drifted: {row['id']}")
        selected.append(found)
    if len(selected) < 3:
        raise ValueError("The pilot needs at least three pages for the smoke gate")
    outputs = {output: selected, output.with_name("pilot3.jsonl"): selected[:3]}
    manifests = {path: "".join(json.dumps(row, ensure_ascii=False) + "\n" for row in rows)
                 for path, rows in outputs.items()}
    for path, manifest in manifests.items():
        if path.exists() and path.read_text() != manifest:
            raise ValueError("Pilot manifest changed; use a separate result directory")
    for path, manifest in manifests.items():
        path.write_text(manifest)


def prepare_all(candidates_path: Path, *roots_arg: Path) -> list[dict]:
    import boxes_setup as S  # noqa: E402
    import family_setup as FS  # noqa: E402

    if not roots_arg:
        raise ValueError("prepare_all requires at least one root directory")
    cands = json.loads(candidates_path.read_text(encoding="utf-8"))
    # Refresh any prompt_from entries first (no-op when none are configured).
    if any(c.get("prompt_from") for c in cands):
        FS.prompts(candidates_path)
        cands = json.loads(candidates_path.read_text(encoding="utf-8"))

    roots = list(roots_arg)
    for r in roots:
        r.mkdir(parents=True, exist_ok=True)
    # On ephemeral Colab runtimes (/content/hf wiped on restart), invalidate stale prepared.json
    # whose snapshot directory does not exist on disk so S.download re-fetches the model cleanly.
    for c in cands:
        key = c["key"]
        for r in roots:
            pjson = r / key / "prepared.json"
            if pjson.is_file():
                try:
                    prev = json.loads(pjson.read_text(encoding="utf-8"))
                    snap = prev.get("snapshot")
                    if not snap or not Path(snap).is_dir():
                        pjson.unlink()
                except Exception:
                    pass
    S.download(candidates_path, roots)

    results = []
    for c in cands:
        key = c["key"]
        rec_path = next((r / key / "prepared.json" for r in roots if (r / key / "prepared.json").is_file()), roots[0] / key / "prepared.json")
        rec = json.loads(rec_path.read_text(encoding="utf-8"))
        if rec.get("state") == "ready":
            results.append(rec)
            continue
        if rec.get("state") != "downloaded":
            print(key, rec.get("state"), rec.get("reason", ""), flush=True)
            results.append(rec)
            continue
        try:
            if c.get("snapshot_subdir"):
                sub = Path(rec["snapshot"]) / str(c["snapshot_subdir"]).strip("/")
                if not sub.is_dir():
                    raise RuntimeError(f"snapshot_subdir missing: {sub}")
                rec["snapshot"] = str(sub)
            for field in ("prompt", "system_prompt"):
                if rec.get(f"{field}_file"):
                    rec[field] = (Path(rec["snapshot"]) / rec[f"{field}_file"]).read_text().strip()
            image_only = (
                rec.get("adapter") == "vllm" and rec.get("mode") == "chat"
                and rec.get("prompt") == "" and rec.get("prompt_role", "user") == "user"
                and not rec.get("prompt_prefix")
            )
            if not image_only and not (rec.get("prompt") or "").strip():
                raise RuntimeError("no prompt in prepared.json")
            import torch
            import vllm
            from vllm import ModelRegistry

            versions = {
                "torch": torch.__version__,
                "vllm": vllm.__version__,
                "python": sys.version.split()[0],
                "cuda": getattr(torch.version, "cuda", None),
            }
            archs = json.loads(Path(rec["snapshot"], "config.json").read_text()).get("architectures") or []
            if not set(archs) & set(ModelRegistry.get_supported_archs()):
                raise RuntimeError(f"architecture {archs} unsupported by installed vLLM {vllm.__version__}")
            notes = {}
            for p in (rec.get("vllm") or {}).get("logits_processors", []):
                try:
                    mod, cls = p.split(":")
                    getattr(importlib.import_module(mod), cls)
                except Exception as exc:  # noqa: BLE001
                    notes["logits_processor_import"] = f"{type(exc).__name__}: {exc}"[:300]
            if rec.get("check_processor", True):
                from transformers import AutoProcessor
                AutoProcessor.from_pretrained(
                    rec["snapshot"],
                    local_files_only=True,
                    trust_remote_code=bool((rec.get("vllm") or {}).get("trust_remote_code")),
                )
            if rec.get("adapter") == "mineru":
                import mineru_vl_utils
                from mineru_vl_utils import MinerUClient, MinerULogitsProcessor  # noqa: F401
                versions["mineru_vl_utils"] = getattr(mineru_vl_utils, "__version__", None) or _pkg_version("mineru-vl-utils")
            rec.update(state="ready", python=sys.executable, check_versions=versions, check_notes=notes, platform="colab")
        except Exception:  # noqa: BLE001
            rec.update(state="skipped", reason="colab check failed: " + traceback.format_exc()[-1500:])
        S.write_both(roots, key, rec)
        print(key, rec["state"], rec.get("check_versions", ""), rec.get("reason", "")[-400:], flush=True)
        results.append(rec)
    return results


def main(argv=None) -> int:
    if argv is None:
        argv = sys.argv[1:]
    if len(argv) == 4 and argv[0] == "public-pilot":
        stage_public_pilot(*(Path(path) for path in argv[1:]))
        return 0
    if len(argv) < 2:
        raise SystemExit("usage: colab_prepare.py CANDIDATES.json ROOT [ROOT ...]")
    prepare_all(Path(argv[0]), *(Path(p) for p in argv[1:]))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
