#!/usr/bin/env python3
"""W50.beta2-proc-r5-fast-box-folder-detector — train the 3-class page-kind router (document / folder_label /
box_label), pick a recall-first threshold on a validation split, score a held-out test split, export Core ML.

Fine-tunes torchvision MobileNetV3-Small (public ImageNet weights) on 224x224 whole-page squashes of the Phase 1
corpus (prepare.py). Splits are by containing folder, so no folder's pages sit on both sides. Uses MPS when present.
usage: train.py [--data DIR] [--out ~/Models/archive-suite/box-folder-detector] [--epochs 6]
Run with the shared env:  $(ArchiveProcessor/scripts/segbench/torch-env.sh) train.py   (needs coremltools via `add`)
"""
import argparse, json, os, random, time
import numpy as np, torch, torch.nn as nn
from PIL import Image
from torchvision import models, transforms as T

CLASSES = ["document", "folder_label", "box_label"]
MEAN, STD = [0.485, 0.456, 0.406], [0.229, 0.224, 0.225]


class DS(torch.utils.data.Dataset):
    def __init__(self, root, rows, train):
        self.root, self.rows = root, rows
        norm = [T.ToTensor(), T.Normalize(MEAN, STD)]
        self.tf = T.Compose([T.Resize((224, 224)), *norm])
        self.aug = T.Compose([T.RandomChoice([T.RandomRotation((a, a)) for a in (0, 0, 90, 180, 270)]),
                              T.ColorJitter(.3, .3, .2), T.Resize((224, 224)),
                              T.RandomResizedCrop(224, scale=(.7, 1), ratio=(.8, 1.25)), *norm]) if train else None

    def __len__(self): return len(self.rows)

    def __getitem__(self, i):
        r = self.rows[i]
        im = Image.open(f"{self.root}/{r['file']}").convert("RGB")
        return (self.aug or self.tf)(im), CLASSES.index(r["cls"])


def split(rows, seed=7):
    groups = sorted({r["group"] for r in rows})
    random.Random(seed).shuffle(groups)
    n = len(groups)
    bucket = {g: ("test" if i < n * .15 else "val" if i < n * .30 else "train") for i, g in enumerate(groups)}
    out = {"train": [], "val": [], "test": []}
    for r in rows: out[bucket[r["group"]]].append(r)
    return out


def probs(model, ds, dev):
    model.eval(); P = []
    with torch.no_grad():
        for x, _ in torch.utils.data.DataLoader(ds, batch_size=128, num_workers=4):
            P.append(torch.softmax(model(x.to(dev)), 1).cpu())
    return torch.cat(P).numpy()


def report(P, rows, thr):
    y = np.array([CLASSES.index(r["cls"]) for r in rows])
    cont = y > 0
    flag = (1 - P[:, 0]) >= thr  # candidate for Gemma: any non-document mass above thr
    rec = float(flag[cont].mean()) if cont.any() else float("nan")
    per = {c: float(flag[y == i].mean()) if (y == i).any() else None for i, c in enumerate(CLASSES) if i}
    tp_type = float((P[cont].argmax(1) == y[cont]).mean()) if cont.any() else None
    return {"n": len(rows), "containers": int(cont.sum()), "threshold": thr, "container_recall": rec,
            "recall_by_class": per, "missed": int(cont.sum() - flag[cont].sum()),
            "flag_rate_all": float(flag.mean()), "documents_flagged": int(flag[~cont].sum()),
            "documents": int((~cont).sum()), "type_accuracy_on_containers": tp_type}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", default=os.path.expanduser("~/Library/Caches/ArchiveSuiteRehearsal/box-folder-detector_NoBackup"))
    ap.add_argument("--out", default=os.path.expanduser("~/Models/archive-suite/box-folder-detector"))
    ap.add_argument("--epochs", type=int, default=6)
    a = ap.parse_args()
    torch.manual_seed(7)
    dev = "mps" if torch.backends.mps.is_available() else "cpu"
    rows = json.load(open(a.data + "/index.json"))
    sp = split(rows)
    print({k: (len(v), sum(r["cls"] != "document" for r in v)) for k, v in sp.items()}, flush=True)
    m = models.mobilenet_v3_small(weights=models.MobileNet_V3_Small_Weights.IMAGENET1K_V1)
    m.classifier[3] = nn.Linear(m.classifier[3].in_features, 3)
    m.to(dev)
    cnt = np.bincount([CLASSES.index(r["cls"]) for r in sp["train"]], minlength=3)
    w = torch.tensor((cnt.sum() / cnt) ** .5, dtype=torch.float32, device=dev)  # soften imbalance, favour containers
    lossf = nn.CrossEntropyLoss(weight=w / w.mean())
    dl = torch.utils.data.DataLoader(DS(a.data, sp["train"], True), batch_size=64, shuffle=True, num_workers=4, drop_last=True)
    opt = torch.optim.AdamW(m.parameters(), 1e-3, weight_decay=1e-4)
    sched = torch.optim.lr_scheduler.OneCycleLR(opt, 2e-3, total_steps=a.epochs * len(dl))
    t0 = time.time()
    for ep in range(a.epochs):
        m.train(); tot = 0
        for x, y in dl:
            opt.zero_grad(); l = lossf(m(x.to(dev)), y.to(dev)); l.backward(); opt.step(); sched.step(); tot += l.item()
        print(f"epoch {ep+1} loss {tot/len(dl):.4f} {time.time()-t0:.0f}s", flush=True)
    Pv = probs(m, DS(a.data, sp["val"], False), dev)
    # Recall-first: highest threshold whose validation container recall is >= 99.5% (fewest Gemma calls at that recall).
    thr = 0.02
    for t in np.arange(0.5, 0.0, -0.01):
        if report(Pv, sp["val"], float(t))["container_recall"] >= .995: thr = float(t); break
    else: thr = 0.01
    res = {"val": report(Pv, sp["val"], thr),
           "test": report(probs(m, DS(a.data, sp["test"], False), dev), sp["test"], thr),
           "train_seconds": time.time() - t0, "device": dev, "classes": CLASSES}
    print(json.dumps(res, indent=1))
    os.makedirs(a.out, exist_ok=True)
    m.cpu().eval()
    torch.save(m.state_dict(), a.out + "/box-folder-detector.pt")
    export_coreml(m, a.out, thr, res)


def export_coreml(m, out, thr, res):
    import coremltools as ct
    m = nn.Sequential(m, nn.Softmax(dim=1)).eval()  # the app reads probabilities, not logits
    tr = torch.jit.trace(m, torch.rand(1, 3, 224, 224))
    ml = ct.convert(tr, inputs=[ct.ImageType(name="image", shape=(1, 3, 224, 224), color_layout=ct.colorlayout.RGB,
                    scale=1 / (255 * 0.226), bias=[-m_ / 0.226 for m_ in MEAN])],
                    classifier_config=ct.ClassifierConfig(CLASSES), minimum_deployment_target=ct.target.macOS14,
                    compute_units=ct.ComputeUnit.ALL)
    ml.short_description = "Archive Suite page-kind router: document / folder_label / box_label"
    ml.user_defined_metadata["candidate_threshold_non_document"] = f"{thr:.2f}"
    ml.save(out + "/BoxFolderDetector.mlpackage")
    res["candidate_threshold"] = thr
    json.dump(res, open(out + "/metrics.json", "w"), indent=1)


def reexport(out):
    """Rebuild the Core ML package from saved weights (no retraining)."""
    m = models.mobilenet_v3_small(weights=None)
    m.classifier[3] = nn.Linear(m.classifier[3].in_features, 3)
    m.load_state_dict(torch.load(out + "/box-folder-detector.pt", map_location="cpu"))
    res = json.load(open(out + "/metrics.json"))
    export_coreml(m.eval(), out, res["candidate_threshold"], res)


if __name__ == "__main__":
    import sys
    if len(sys.argv) > 2 and sys.argv[1] == "--reexport": reexport(sys.argv[2])
    else: main()
