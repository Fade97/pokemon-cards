# SPDX-License-Identifier: GPL-3.0-or-later
"""Preserve the original Lab crops and optionally rectify wider views from the private source frames."""
import argparse
import hashlib
import json
import os
import shutil
import tempfile
from datetime import datetime
from pathlib import Path

import cv2
import numpy as np
from PIL import Image

from grading_data import SAMPLE, TILT_IMAGES, TILT_PAD, check


def margins(image):
    """Estimate printed rim widths in the reference crop only. Never infer the physical cut edge."""
    def measure(width, height, pixel):
        votes = [0] * 44
        for n in range(10, 90):
            y = height * n // 100
            def change(x):
                a, b = pixel(x - 2, y), pixel(x + 2, y)
                return max(abs(u - v) for u, v in zip(a, b))
            edge = next((x for x in range(7, min(width, 39)) if change(x) >= 26), None)
            if edge is not None:
                peak = max(range(edge, edge + 4), key=change)
                for x in range(peak - 1, peak + 2):
                    votes[x] += 1
        peak = max(votes)
        if peak < 40:
            return None
        return round(sum(i for i, count in enumerate(votes) if count == peak) / votes.count(peak))

    w, h = image.size
    px = image.load()
    result = [measure(w, h, lambda x, y: px[x, y]), measure(w, h, lambda x, y: px[w-1-x, y]),
              measure(h, w, lambda x, y: px[y, x]), measure(h, w, lambda x, y: px[y, h-1-x])]
    return result if all(result) else None


def add_context(dest, source, frames, indices):
    """Publish a complete triplet only if every projected pixel comes from the original frame."""
    context = dest / "context"
    if context.exists():
        return
    pad = TILT_PAD
    w, h = 504 + 2 * pad, 704 + 2 * pad
    target = np.float32([[0, 0], [504, 0], [504, 704], [0, 704]]) + pad
    corners = np.float32([[[0, 0], [w, 0], [w, h], [0, h]]])
    with tempfile.TemporaryDirectory(dir=dest) as temp:
        folder = Path(temp) / "context"
        folder.mkdir()
        for index, name in zip(indices, TILT_IMAGES):
            frame = frames[index]
            raw = f"frame-{index:02}.jpg"
            if frame.get("frame") != raw or not (source / raw).is_file():
                return
            image = cv2.imread(str(source / raw), cv2.IMREAD_COLOR | cv2.IMREAD_IGNORE_ORIENTATION)
            check(image is not None and image.shape[:2] == (frame["height"], frame["width"]))
            quad = np.float32(frame["quad"])
            check(quad.shape == (4, 2) and cv2.isContourConvex(quad))
            # The Android matrix uses pixel boundaries. OpenCV samples at integer pixel centers.
            matrix = cv2.getPerspectiveTransform(target - 0.5, quad - 0.5)
            bounds = cv2.perspectiveTransform(corners - 0.5, matrix)
            if not ((bounds >= 0).all() and (bounds < [image.shape[1]-1, image.shape[0]-1]).all()):
                return
            wide = cv2.warpPerspective(image, matrix, (w, h), flags=cv2.INTER_LINEAR | cv2.WARP_INVERSE_MAP)
            check(cv2.imwrite(str(folder / name), wide, [cv2.IMWRITE_JPEG_QUALITY, 97]))
        folder.rename(context)


def add(root, source, indices, name, sample, prediction):
    check(len(indices) == len(set(indices)) == 3 and all(i in range(8) for i in indices))
    check(SAMPLE.fullmatch(sample) and prediction in ("STANDARD", "HOLO", "REVERSE"))
    burst = json.loads((source / "burst.json").read_bytes())
    check(burst["id"] == source.name and burst["holder"] == "bare")
    ident = hashlib.sha256(("tilt:" + source.name).encode()).hexdigest()[:32]
    doc = dict(id=ident, kind="tilt", source=source.name, frames=indices, sample=sample, name=name,
               createdAt=int(datetime.fromisoformat(burst["createdAt"]).timestamp()*1000), device=burst["device"])
    root.mkdir(exist_ok=True, mode=0o700)
    dest = root / ident
    with tempfile.TemporaryDirectory(dir=root) as temp:
        folder = Path(temp) / ident
        folder.mkdir()
        for index, filename in zip(indices, TILT_IMAGES):
            crop = f"crop-{index:02}.jpg"
            check(burst["frames"][index]["crop"] == crop)
            shutil.copyfile(source / crop, folder / filename)
            with Image.open(folder / filename) as image:
                check(image.format == "JPEG" and image.size == (504, 704) and image.mode == "RGB")
                image.load()
                if index == indices[0]:
                    doc["automatic"] = {"front": dict(borders=margins(image), foil=prediction)}
        (folder / "tilt.json").write_text(json.dumps(doc))
        if dest.exists():
            check(all((dest / f.name).read_bytes() == f.read_bytes() for f in folder.iterdir()))
        else:
            folder.rename(dest)
    add_context(dest, source, burst["frames"], indices)
    return ident


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("audit", type=Path)
    parser.add_argument("selection", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    scores = json.loads((args.audit / "run/validation.json").read_bytes())["runs"]["rim"]["predictions"]
    overrides = json.loads((args.audit / "input/overrides.json").read_bytes())
    for entry in json.loads(args.selection.read_bytes()):
        key = entry["source"]
        check(key in scores and Path(key).name == key)
        source = args.audit / "input" / key
        metadata = json.loads((source / "burst.json").read_bytes()) | overrides.get(key, {})
        label = max(scores[key], key=scores[key].get)
        predicted = dict(normal="STANDARD", holo="HOLO", reverse="REVERSE")[label]
        add(args.destination, source, entry["frames"], entry["name"], metadata["cardId"], predicted)
        print(entry["name"], metadata["cardId"])
