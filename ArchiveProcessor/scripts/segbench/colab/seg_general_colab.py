"""Freeze and verify the private W46.seg-general-train Colab transport."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import shutil

NAME = "seg-general-train-20261129"
MODEL = "Qwen/Qwen3.5-2B"
REVISION = "15852e8c16360a2fea060d615a32b45270f8a8fc"
WINDOWS = {"strict-old": 5851, "strict-all": 6785, "masked-all": 15764, "permissive-all": 12822}
PILOT_WINDOWS = 96
FILES = ("images.tar", "train_seg.py", "seg_general_colab.py", "run_pack.ipynb") + tuple(
    f"{arm}/{name}" for arm in WINDOWS for name in ("data.json", "train.jsonl"))


def digest(path):
    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def verify(root):
    meta = json.loads((root / "freeze.json").read_text())
    if (meta["name"], meta["model"], meta["revision"], meta["windows"]) != (NAME, MODEL, REVISION, WINDOWS):
        raise ValueError("unexpected pack identity, model or training window counts")
    if set(meta["files"]) != set(FILES):
        raise ValueError("unexpected pack file list")
    for name, expected in meta["files"].items():
        if digest(root / name) != expected:
            raise ValueError(f"pack digest mismatch: {name}")
    return meta


def seal(root, expected_recipe):
    here = Path(__file__).resolve().parent
    if root.name != NAME or (root / "freeze.json").exists():
        raise ValueError("seal only the new named training pack")
    if not (root / "images.tar").is_file():
        raise ValueError("expected the single shared training image archive")
    for arm, count in WINDOWS.items():
        meta = json.loads((root / arm / "data.json").read_text())
        if (meta["arm"], meta["windows"], meta["source_recipe_sha256"]) != (arm, count, expected_recipe):
            raise ValueError(f"{arm}: materialized recipes differ from the frozen plan")
        with (root / arm / "train.jsonl").open() as handle:
            rows = 0
            for line in handle:
                if json.loads(line)["text"] != "none":
                    raise ValueError(f"{arm}: expected image-only rows")
                rows += 1
            if rows != count:
                raise ValueError(f"{arm}: expected {count} rows, found {rows}")
    for name, src in (("train_seg.py", here.parent / "institutional-compute/train_seg.py"),
                      ("seg_general_colab.py", Path(__file__)),
                      ("run_pack.ipynb", here / "run_seg_general.ipynb")):
        shutil.copyfile(src, root / name)

    files = {name: digest(root / name) for name in FILES}
    meta = {"name": NAME, "model": MODEL, "revision": REVISION, "windows": WINDOWS,
            "recipe_sha256": expected_recipe, "files": files, "bytes": sum((root / n).stat().st_size for n in FILES)}
    temporary = root / "freeze.tmp"
    temporary.write_text(json.dumps(meta, indent=2) + "\n")
    temporary.rename(root / "freeze.json")
    print(json.dumps({key: meta[key] for key in ("name", "windows", "bytes")}, indent=2))


def check_results(pack, results):
    """Check all full adapters and measurements before releasing the local screen."""
    pack_id = digest(pack / "freeze.json")
    summary = {}
    software = None
    for arm, windows in (("pilot", PILOT_WINDOWS), *WINDOWS.items()):
        runs = [results / "pilot" / a for a in ("masked-all", "permissive-all")] if arm == "pilot" else [results / arm]
        runs_summary = []
        for run in runs:
            fig = json.loads((run / "train.json").read_text())
            match = (fig["input_id"], fig["model"], fig["revision"], fig["windows_seen"], fig["windows"])
            if match != (pack_id, MODEL, REVISION, windows, windows) or fig["steps"] != (windows + 7) // 8:
                raise ValueError(f"{run.name}: training did not complete the frozen input")
            for name in ("adapter_config.json", "adapter_model.safetensors"):
                path = run / "adapter" / name
                if not path.stat().st_size or digest(path) != fig["adapter_sha256"][name]:
                    raise ValueError(f"{run.name}: incomplete or changed {name}")
            env = json.loads((run / "run-environment.json").read_text())
            if software is not None and env != software:
                raise ValueError(f"{run.name}: software differs from the pilot")
            software = env
            runs_summary.append(fig)
        ledger = sorted((results / f"units-{arm}").glob("*.json"))
        if not ledger:
            raise ValueError(f"{arm}: unit balance was not recorded")
        allocations = [json.loads(path.read_text()) for path in ledger]
        for allocation in allocations:
            if (allocation["pack_sha256"], allocation["run"]) != (pack_id, arm):
                raise ValueError(f"{arm}: measurement belongs to different inputs")
            if not 0 <= allocation["units_after"] <= allocation["units_before"]:
                raise ValueError(f"{arm}: invalid unit measurement")
        summary[arm] = {"training": runs_summary, "allocations": allocations}
    return summary


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("root", type=Path)
    action = cli.add_mutually_exclusive_group()
    action.add_argument("--seal", metavar="RECIPE_SHA256")
    action.add_argument("--results", type=Path)
    args = cli.parse_args()
    if args.seal:
        seal(args.root, args.seal)
    elif args.results:
        print(json.dumps(check_results(args.root, args.results), indent=2))
    else:
        verify(args.root)
        print("Verified all training inputs")


if __name__ == "__main__":
    main()
