#!/usr/bin/env python3
"""W46.p23-box-folder-coreml-parity — replay the validation and test photos through PyTorch and the shipped Core ML
package, and count where the 0.04 candidate rule disagrees.

`train.py::report` measured recall on PyTorch probabilities with per-channel normalization (std 0.229/0.224/0.225);
`export_coreml` gives the package one scale, 1/(255 x 0.226). This scores both on the same 224 x 224 PIL squashes
(the training transform), the package on CPU only and on all compute units, and writes per-photo probabilities for
the app-path replay (`coreml_parity_app.swift`).
usage: coreml_parity.py [--data DIR] [--model ~/Models/archive-suite/box-folder-detector] [--out FILE.json]
Run under the heavy lock with the shared env:
  python3 ops/autonomous/heavy-run.py run -- $(ArchiveProcessor/scripts/segbench/torch-env.sh) coreml_parity.py
"""
import argparse, json, os, sys
import numpy as np, torch
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from train import CLASSES, DS, split, probs, report  # noqa: E402
from torchvision import models  # noqa: E402

THR = 0.04


def coreml_probs(ml, root, rows):
    P = []
    for r in rows:
        im = Image.open(f"{root}/{r['file']}").convert("RGB").resize((224, 224), Image.BILINEAR)
        d = ml.predict({"image": im})["classLabel_probs"]
        P.append([d[c] for c in CLASSES])
    return np.array(P)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", default=os.path.expanduser("~/Library/Caches/ArchiveSuiteRehearsal/box-folder-detector_NoBackup"))
    ap.add_argument("--model", default=os.path.expanduser("~/Models/archive-suite/box-folder-detector"))
    ap.add_argument("--out", default=os.path.expanduser("~/Library/Caches/ArchiveSuiteRehearsal/box-folder-detector_NoBackup/coreml-parity.json"))
    ap.add_argument("--app", help="per-photo probabilities from coreml_parity_app.swift; adds the app arm to --out")
    a = ap.parse_args()
    if a.app:
        return add_app_arm(a.out, a.app)
    import coremltools as ct
    sp = split(json.load(open(a.data + "/index.json")))
    m = models.mobilenet_v3_small(weights=None)
    m.classifier[3] = torch.nn.Linear(m.classifier[3].in_features, 3)
    m.load_state_dict(torch.load(a.model + "/box-folder-detector.pt", map_location="cpu"))
    m.eval()
    pkg = a.model + "/BoxFolderDetector.mlpackage"
    arms = {"coreml_cpu": ct.models.MLModel(pkg, compute_units=ct.ComputeUnit.CPU_ONLY),
            "coreml_all": ct.models.MLModel(pkg, compute_units=ct.ComputeUnit.ALL)}
    res, per_photo = {}, {}
    for s in ("val", "test"):
        rows = sp[s]
        P = {"pytorch": probs(m, DS(a.data, rows, False), "cpu")}
        for k, ml in arms.items():
            P[k] = coreml_probs(ml, a.data, rows)
        res[s] = {k: compare(P["pytorch"], v, rows) for k, v in P.items()}
        per_photo[s] = [{"file": r["file"], "cls": r["cls"], **{k: [float(x) for x in v[i]] for k, v in P.items()}}
                        for i, r in enumerate(rows)]
    json.dump({"threshold": THR, "summary": res, "photos": per_photo}, open(a.out, "w"), indent=1)
    print(json.dumps(res, indent=1))


def compare(base, P, rows):
    """`train.py::report` for one arm, plus where its 0.04 rule disagrees with the PyTorch arm."""
    y = np.array([CLASSES.index(r["cls"]) for r in rows])
    fb, fp = (1 - base[:, 0]) >= THR, (1 - P[:, 0]) >= THR
    d = fb != fp
    out = report(P, rows, THR)
    out.update({"lowest_container_nondoc": float((1 - P[y > 0, 0]).min()) if (y > 0).any() else None,
                "disagreements_vs_pytorch": int(d.sum()),
                "extra_container_misses": int((fb & ~fp & (y > 0)).sum()),
                "max_abs_nondoc_delta": float(np.abs(P[:, 0] - base[:, 0]).max()),
                "disagreeing_photos": [{"file": rows[i]["file"], "cls": rows[i]["cls"],
                                        "pytorch_nondoc": float(1 - base[i, 0]), "arm_nondoc": float(1 - P[i, 0])}
                                       for i in np.flatnonzero(d)]})
    return out


def add_app_arm(out, app):
    doc, got = json.load(open(out)), json.load(open(app))
    for s, photos in doc["photos"].items():
        missing = [p["file"] for p in photos if p["file"] not in got]
        if missing:
            sys.exit(f"{s}: the app path gave no reading for {len(missing)} photos, e.g. {missing[:3]}")
        for p in photos: p["app"] = got[p["file"]]
        base = np.array([p["pytorch"] for p in photos])
        doc["summary"][s]["app"] = compare(base, np.array([p["app"] for p in photos]), photos)
    json.dump(doc, open(out, "w"), indent=1)
    print(json.dumps({s: v["app"] for s, v in doc["summary"].items()}, indent=1))


if __name__ == "__main__":
    main()
