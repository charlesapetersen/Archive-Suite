#!/usr/bin/env python3
"""Bounded 3B crop choice with local ink checks. Keep inputs and replies in private scratch."""
from __future__ import annotations

from collections import defaultdict
import hashlib
import json
import math
from pathlib import Path
import resource
import time

import numpy as np
from PIL import Image, ImageDraw

from note_link_exact_replay import center, intersection, has_area, transformed, xywh, xyxy
from note_link_strip_compare import any_overlap, col_regions, strip_to_evidence

MAX_CANDIDATES = 12
MAX_LABELS = 4
MAX_INPUT_TOKENS = 1024
MAX_GEN = 96
MAX_IMAGE_PIXELS = 420_000


def pixels(box, image):
    return (max(0, math.floor(box[0] * image.width)), max(0, math.floor(box[1] * image.height)),
            min(image.width, math.ceil(box[2] * image.width)), min(image.height, math.ceil(box[3] * image.height)))


def unit(rect, image):
    return [rect[0]/image.width, rect[1]/image.height, rect[2]/image.width, rect[3]/image.height]


def components(ink):
    """Yield inclusive-start exclusive-end boxes of eight-connected dark marks."""
    points = set(zip(*np.nonzero(ink)))
    while points:
        y, x = points.pop()
        group = [(y, x)]
        low_x = high_x = x
        low_y = high_y = y
        for gy, gx in group:
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    neighbor = gy+dy, gx+dx
                    if neighbor in points:
                        points.remove(neighbor)
                        group.append(neighbor)
                        low_y, high_y = min(low_y, neighbor[0]), max(high_y, neighbor[0])
                        low_x, high_x = min(low_x, neighbor[1]), max(high_x, neighbor[1])
        if len(group) >= 3:
            yield [int(low_x), int(low_y), int(high_x) + 1, int(high_y) + 1]


def ink_groups(strip, image):
    ink = np.asarray(image) < 167
    groups = []
    for line in strip["lines"]:
        if sum(c.isalpha() for c in line["text"]) < 4:
            continue
        left, top, right, bottom = pixels(xyxy(line["box"]), image)
        h = bottom - top
        if h < 8:
            continue
        x0, x1 = left, min(image.width, right + h)
        y0, y1 = max(0, top - h//3), min(image.height, top+math.ceil(0.82*h))
        for a, b, c, d in components(ink[y0:y1, x0:x1]):
            x, y, xx, yy = x0+a, y0+b, x0+c, y0+d
            if not (0.20*h <= yy-y <= 0.68*h and 0.09*h <= xx-x <= 1.15*h
                    and yy >= top and yy < y1 and x >= left + 0.30*h):
                continue
            # A superscript is attached to neighboring printing and has a
            # separate baseline. Require lower ink on its left, without ink
            # immediately underneath it connecting it to a normal letter.
            left_neighbor = ink[top+h//2:bottom, max(x0, x-h):x]
            underneath = ink[yy:min(bottom, yy+max(2, h//5)), x:xx]
            if not left_neighbor.any() or underneath.any():
                continue
            groups.append([x, y, xx, yy])
    return groups, ink


def viable_ocr(box, ink):
    x0,y0,x1,y1 = box
    if x0 >= x1 or y0 >= y1:
        return False
    mask = ink[y0:y1, x0:x1]
    return 0.065 <= mask.mean() <= 0.8


def unresolved_hints(jobs, hints, visual, links):
    labels = defaultdict(set)
    link_rectangles = defaultdict(list)
    for job in jobs:
        labels[job["index"]].update(job["labels"])
    for link in links:
        link_rectangles[link["page"]].append(link["rect"])
    unresolved = {}
    for page in visual["pages"]:
        index = page["index"]
        if index not in labels:
            continue
        t = page["transform"]
        page_height = math.hypot(t[2], t[3])
        columns = col_regions([xyxy(line["box"]) for line in page["lines"]])
        linked = [(site["label"], *center(xyxy(site["box"]))) for site in page["markers"] if any_overlap(
            transformed(xyxy(site["box"]), t), link_rectangles[index])]
        unresolved[index] = []
        for site in hints.get(index, []):
            label = site["label"]
            if label not in labels[index]:
                continue
            x, y = center(xyxy(site["box"]))
            column = next(((l, r) for l, r in columns if l <= x < r), None)
            if column is None:
                continue
            left, right = column
            if not any(label == known and left <= cx < right and abs(y-cy)*page_height <= 50
                       for known, cx, cy in linked):
                unresolved[index].append(site)
    return unresolved


def choice_rows(strips, jobs, frames, hints, evidence, folder):
    """Build one sorted choice inventory per unresolved page using crop OCR and raised ink."""
    by_page = defaultdict(list)
    known = {p["index"]: [xyxy(m["box"]) for m in p["markers"]] for p in evidence["pages"]}
    for strip in strips:
        job = jobs[strip["id"]]
        index = job["index"]
        frame = frames[index][0]
        allowed = sorted(set(job["labels"]) & {h["label"] for h in hints[index]})
        if not allowed:
            continue
        with Image.open(folder / f"strip-{strip['id']}.png") as file:
            image = file.convert("L")
        raised, ink = ink_groups(strip,image)
        sites = [(m["label"], list(pixels(xyxy(m["box"]), image))) for m in strip["markers"]]
        sites.extend((None, rect) for rect in raised)
        for label, rect in sites:
            if not viable_ocr(rect, ink):
                continue
            box = strip_to_evidence(unit(rect, image), strip, frame)
            if any_overlap(box, known[index]):
                continue
            raw = {"label": label, "strip": strip["id"], "pixels": rect, "box": xywh(box),
                   "allowed": allowed}
            containers = by_page[index]
            if any((label is None or prior["label"] == label)
                   and any_overlap(box, [xyxy(prior["box"])]) for prior in containers):
                continue
            if label is not None:
                containers[:] = [prior for prior in containers if prior["label"] is not None
                                 or not any_overlap(box, [xyxy(prior["box"])])]
            containers.append(raw)
    pages = {}
    for index, options in by_page.items():
        labels = sorted({label for row in options for label in row["allowed"]})
        if len(labels) > MAX_LABELS:
            pages[index] = {"reason":"label_budget","candidates":[]}
            continue
        ys = defaultdict(list)
        for site in hints[index]:
            ys[site["label"]].append(center(xyxy(site["box"]))[1])
        if any(len(ys[label]) != 1 for label in labels):
            pages[index] = {"reason":"repeated_label","candidates":[]}
            continue
        chosen = []
        for label in labels:
            matches = [r for r in options if label in r["allowed"] and r["label"] in (None, label)]
            def rank(r):
                return (
                    r["label"] is None, min(abs(y-center(xyxy(r["box"]))[1]) for y in ys[label]),
                    -((r["pixels"][2]-r["pixels"][0])*(r["pixels"][3]-r["pixels"][1])))

            matches.sort(key=rank)
            if len(matches) > 3 and rank(matches[2]) == rank(matches[3]):
                labels = []
                chosen = []
                break
            for r in matches[:3]:
                if not any(r is x for x in chosen):
                    chosen.append(r)
        for i, row in enumerate(chosen, 1):
            row["number"] = i
        pages[index] = {"candidates": chosen, "labels": labels,
                        "reason": "candidate_tie" if not labels else None}
    return pages


def plan_pages(jobs, inventory, hints, strips, frames):
    """Choose a single page call, falling back to a pixel box when choices are sparse."""
    by_page = defaultdict(list)
    for job in jobs:
        by_page[job["index"]].append(job)
    work = {}
    for index, batch in by_page.items():
        plan = inventory.get(index, {"candidates": [], "labels": []})
        targets = hints[index]
        if plan.get("reason") or not targets:
            continue
        if len(targets) == 1 and len(plan["candidates"]) < 2:
            label = targets[0]["label"]
            _, y = center(xyxy(targets[0]["box"]))
            eligible = [job for job in batch if label in job["labels"] and
                        strips[job["id"]]["width"] * strips[job["id"]]["height"] <= MAX_IMAGE_PIXELS]
            if eligible:
                def distance(job):
                    strip_box = strip_to_evidence([0, 0, 1, 1], strips[job["id"]], frames[index][0])
                    return abs(center(strip_box)[1] - y), job["id"]

                work[index] = ("box", min(eligible, key=distance)["id"], label)
                continue
        if plan["candidates"]:
            work[index] = ("choice",)
    return work


def limited_pages(plan, limit, seed):
    order = sorted(plan, key=lambda i: hashlib.sha256(f"{seed}:{i}".encode()).digest())
    # Exercise both available paths before filling the budget by the frozen page order.
    firsts = [next((p for p in order if plan[p][0] == mode), None) for mode in ("choice", "box")]
    return [p for p in dict.fromkeys(firsts + order) if p is not None][:limit]


def run_choices(model, strips, jobs, frames, hints, evidence, links, images, scratch, *, limit, seed):
    """Run each selected page once and retain its full private inference receipt."""
    scratch.mkdir(mode=0o700, parents=True, exist_ok=True)
    unresolved = unresolved_hints(jobs, hints, evidence, links)
    inventory = choice_rows(strips, jobs, frames, unresolved, evidence, images)
    by_id = {row["id"]: row for row in strips}
    plan = plan_pages(jobs, inventory, unresolved, by_id, frames)
    selected = limited_pages(plan, limit, seed)
    batch = json.dumps({"options": inventory, "plan": plan, "selected": selected}, sort_keys=True)
    inventory_path = scratch / "proposal-inventory.json"
    if inventory_path.exists() and inventory_path.read_text() != batch:
        raise ValueError("The existing scratch receipts belong to a different crop plan")
    inventory_path.write_text(batch)
    receipts = {}
    for index in selected:
        mode, *params = plan[index]
        path = scratch / f"page-{index}.json"
        if path.exists():
            receipt = json.loads(path.read_text())
        else:
            if mode == "choice":
                row = inventory[index]
                picture = scratch / f"choices-{index}.png"
                contact_sheet(row["candidates"], images).save(picture)
                accepted, model_log = model.infer(picture, row["labels"], row["candidates"])
            else:
                item, label = params
                accepted, model_log = model.pixel_box(images / f"strip-{item}.png", label,
                                                      by_id[item], frames[index][0])
            receipt = model_log | {"mode": mode, "selected": accepted}
            temporary = path.with_suffix(".tmp")
            temporary.write_text(json.dumps(receipt))
            temporary.replace(path)
        receipts[index] = receipt
        print(f"Page calls {len(receipts)}/{len(selected)} {mode} {receipt['status']}", flush=True)
    return receipts, inventory, unresolved, len(plan)


def contact_sheet(options, folder):
    width, height = 266, 104
    result = Image.new("RGB", (2*width, math.ceil(len(options)/2)*height), "white")
    draw = ImageDraw.Draw(result)
    for pos, row in enumerate(options):
        with Image.open(folder / f"strip-{row['strip']}.png") as raster:
            x,y,xx,yy = row["pixels"]
            tile = raster.convert("RGB").crop((max(0,x-80),max(0,y-12), min(raster.width,xx+60),min(raster.height,yy+30)))
        x0, y0 = pos%2*width, pos//2*height
        draw.rectangle((x0+1,y0+1,x0+width-2,y0+height-2), outline="gray")
        draw.text((x0+7,y0+5),str(row["number"]),fill="black")
        original_width = tile.width
        zoom = min(1.55, (width - 24) / tile.width, (height - 34) / tile.height)
        tile = tile.resize((round(tile.width * zoom), round(tile.height * zoom)), Image.Resampling.LANCZOS)
        result.paste(tile,(x0+20,y0+17))
        # Indicator sits under the glyph so the scan pixels remain readable.
        tip = x0+20+round((x-max(0,x-80)+(xx-x)/2)*tile.width/original_width)
        draw.polygon(((tip-3,y0+height-8),(tip+3,y0+height-8),(tip,y0+height-16)),fill="#be281c")
    return result


def parse_choices(raw, labels, options, capped=False):
    if capped:
        return [], "token_budget"
    try:
        pairs = json.loads(raw, object_pairs_hook=lambda p: p)
        if (not isinstance(pairs, list) or len(pairs) != len(labels)
                or any(not isinstance(pair, tuple) or len(pair) != 2 for pair in pairs)):
            return [], "schema"
        reply = dict(pairs)
        if set(reply) != set(labels):
            return [], "schema"
    except (ValueError, TypeError):
        return [], "malformed"
    by_number = {row["number"]: row for row in options}
    ids = set()
    selected = []
    for label, value in reply.items():
        if value == "none":
            continue
        if type(value) is not int or value not in by_number:
            return [], "invalid_id"
        option = by_number[value]
        if value in ids or label not in option["allowed"] or option["label"] not in (None, label):
            return [], "ambiguous"
        box = xyxy(option["box"])
        if any_overlap(box, [xyxy(r["box"]) for r in selected]):
            return [], "ambiguous"
        ids.add(value)
        selected.append({"label":label,"box":option["box"]})
    return selected, "accepted" if selected else "none"


def verify_pixel_box(raw, label, strip, frame, image, processed, capped=False):
    if capped:
        return [], "token_budget"
    try:
        data = json.loads(raw)
    except ValueError:
        return [], "malformed"
    if data == "none":
        return [], "none"
    if (not isinstance(data, list) or len(data) != 4 or any(type(x) is not int for x in data)
            or not (0 <= data[0] < data[2] <= processed[0] and 0 <= data[1] < data[3] <= processed[1])):
        return [], "schema"
    w, h = processed
    predicted = pixels([data[0]/w, data[1]/h, data[2]/w, data[3]/h], image)
    pw, ph = predicted[2]-predicted[0], predicted[3]-predicted[1]
    options, ink = ink_groups(strip,image)
    matching = []
    for rect in options:
        rw, rh = rect[2]-rect[0], rect[3]-rect[1]
        if pw > 2*rw or ph > 2*rh or not viable_ocr(rect,ink):
            continue
        overlap = intersection(rect,predicted)
        if has_area(overlap) and (overlap[2]-overlap[0])*(overlap[3]-overlap[1]) >= 0.5*rw*rh:
            matching.append(rect)
    unique = {tuple(r) for r in matching}
    if len(unique) != 1:
        return [], "ink_missing" if not unique else "ambiguous"
    box = strip_to_evidence(unit(unique.pop(),image),strip,frame)
    return [{"label":label,"box":xywh(box)}], "accepted"


class ChoiceModel:
    def __init__(self, model_path):
        model_path = Path(model_path)
        if not model_path.is_dir():
            raise ValueError("The local 3B model directory is missing")
        import mlx.core as mx
        from mlx_vlm import generate, load
        from mlx_vlm.prompt_utils import apply_chat_template
        from mlx_vlm.utils import prepare_inputs

        self.mx, self.generate = mx, generate
        self.template, self.prepare = apply_chat_template, prepare_inputs
        start = time.monotonic()
        self.model, self.processor = load(str(model_path), trust_remote_code=False)
        self.patch_size = self.model.config.vision_config.patch_size
        self.load_s = time.monotonic() - start

    def infer(self, image_path, labels, options):
        if not options or len(options) > MAX_CANDIDATES or not labels or len(labels) > MAX_LABELS:
            return [], {"status":"candidate_budget"}
        request = (
            "Each numbered panel shows one candidate glyph above the red arrow. "
            "For each requested printed note label, choose the panel whose glyph is a raised "
            "footnote or endnote marker with exactly that label. Ignore regular text, punctuation, "
            "and in-line numbers. If none or more than one panel qualifies, use the string \"none\". "
            f"Return only a JSON object with these exact keys: {json.dumps(labels, ensure_ascii=False)}. "
            "Each value is a panel number (integer) or \"none\"."
        )
        receipt = self.generate_once(image_path, request)
        if "raw" not in receipt:
            return [], receipt
        selected, status = parse_choices(receipt["raw"], labels, options, receipt["tokens"] >= MAX_GEN)
        return selected, receipt | {"status":status}

    def pixel_box(self, image_path, label, strip, frame):
        request = (
            f"Find the small raised printed footnote or endnote glyph with label {label!r}. "
            "Ignore normal text, punctuation, and in-line numbers. If there is no single matching raised glyph, "
            'return \"none\". Otherwise return only a JSON array of four integers '
            "[left, top, right, bottom] in absolute pixels of the image you see. "
            "The origin is its top-left. The box should hug the glyph.")
        receipt = self.generate_once(image_path, request)
        if "raw" not in receipt:
            return [], receipt
        _, rows, columns = receipt["grid"][0]
        with Image.open(image_path) as file:
            selected, status = verify_pixel_box(receipt["raw"], label, strip, frame, file.convert("L"),
                                                (columns*self.patch_size, rows*self.patch_size),
                                                receipt["tokens"] >= MAX_GEN)
        return selected, receipt | {"status":status}

    def generate_once(self, image_path, request):
        with Image.open(image_path) as image:
            if image.width * image.height > MAX_IMAGE_PIXELS:
                return {"status":"pixel_budget"}
        start = time.monotonic()
        path = str(image_path)
        prompt = self.template(self.processor, self.model.config, request, num_images=1)
        tensors = self.prepare(self.processor, images=[path], prompts=prompt,
                               image_token_index=getattr(self.model.config, "image_token_index", None))
        grid = tensors["image_grid_thw"].tolist()
        if sum(t*h*w*self.patch_size**2 for t,h,w in grid) > MAX_IMAGE_PIXELS:
            return {"status":"processed_pixel_budget", "grid":grid}
        input_tokens = tensors["input_ids"].size
        if input_tokens > MAX_INPUT_TOKENS:
            return {"status":"input_token_budget", "grid":grid, "input_tokens":input_tokens}
        result = self.generate(self.model,self.processor,prompt,temperature=0,max_tokens=MAX_GEN,
                               verbose=False, mask=tensors.pop("attention_mask", None), **tensors)
        self.mx.synchronize()
        return {
            "raw":result.text, "grid":grid, "input_tokens":input_tokens, "tokens":result.generation_tokens,
            "elapsed_s":time.monotonic()-start, "peak_mlx_gb":result.peak_memory,
            "peak_rss_bytes":resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
        }
