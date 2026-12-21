# SPDX-License-Identifier: GPL-3.0-or-later
"""Offline calibration on paired, tightly cropped scans, separate from phone captures."""
import argparse
import json
from pathlib import Path
from statistics import mean
from tempfile import NamedTemporaryFile

import cv2
import numpy as np

from grading_data import SIDES
from grading_edges import corners, measure
from grading_metrics import report_scenarios

W, H = 1260, 1760
CORNER_NAMES = ("oben links", "oben rechts", "unten rechts", "unten links")


def straighten(image):
    # The scanner includes a narrow strip of background. Extend that background
    # only for the filter kernel, never use the crop boundary as a fitted edge.
    frame = cv2.resize(image, (W, H), interpolation=cv2.INTER_AREA)
    margin, extra = 20, 24
    w, h = W - 2*margin, H - 2*margin
    padded = cv2.copyMakeBorder(frame, extra, extra, extra, extra, cv2.BORDER_REPLICATE)
    outer = measure(padded, w, h, margin + extra, True)
    if not all(outer):
        return None
    src = corners(outer, w, h) + margin - .5
    if np.any(src < 0) or np.any(src >= [W, H]):
        return None
    dst = np.float32([[0, 0], [W, 0], [W, H], [0, H]]) - .5
    return cv2.warpPerspective(frame, cv2.getPerspectiveTransform(src, dst), (W, H))


def shares(edges):
    values = []
    for a, b in (edges[:2], edges[2:]):
        if not a or not b:
            values.append(None)
            continue
        left, right = sum(a["pair"]), sum(b["pair"])
        values.append(100 * left / (left + right))
    return values


def corner_scores(image):
    """Count neutral white pixels near rounded corners on full-resolution dark backs."""
    # Fractions include the scanner's ~1.2% margin. The orange background is
    # chromatic. Other backgrounds require a separate mask and calibration.
    length = round(image.shape[1] * .083)
    inset = round(image.shape[1] * .044)
    scores = []
    for view in (image, image[:, ::-1], image[::-1, ::-1], image[::-1]):
        patch = view[:length, :length]
        exposed = (patch.min(2) > 150) & (np.ptp(patch, axis=2) < 38)
        exposed[inset:, inset:] = False
        scores.append(int(exposed.sum()))
    return scores


def read_scan(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError(f"Missing scan: {path.name}")
    image = cv2.imread(str(path), cv2.IMREAD_REDUCED_COLOR_2 | cv2.IMREAD_IGNORE_ORIENTATION)
    if image is None or not .69 < image.shape[1]/image.shape[0] < .75:
        raise ValueError(f"Expected a portrait card scan: {path.name}")
    return straighten(image)


def measure_scan(image):
    if image is None:
        return dict(raw=[None, None], recovered=[])
    edges = measure(image, W, H, 0, False, recover=True)
    return dict(raw=shares(edges), recovered=[i for i, edge in enumerate(edges) if edge and edge.get("recovered")])


def fit_scale(pairs):
    # One coefficient per face, shared between both axes. Preserve perfect centering.
    denom = sum((x-50)**2 for x, _ in pairs)
    if denom < 1:
        return 1.
    slope = sum((x-50)*(target-50) for x, target in pairs) / denom
    return max(.5, min(1.5, slope))


def correct(raw, scale):
    return [None if x is None else min(100., max(0., 50 + scale*(x-50))) for x in raw]


def calibrate_face(records, side):
    groups = {}
    for cert, row in records.items():
        data = row[side]
        if None not in data["raw"]:
            groups[cert] = list(zip(data["raw"], data["reference"]))
    if len(groups) < 5:
        return dict(cards=len(groups), scale=1., raw=None, heldOut=None)
    errors, tested = [], []
    for cert, pairs in groups.items():
        scale = fit_scale([p for other, ps in groups.items() if other != cert for p in ps])
        estimate = correct([x for x, _ in pairs], scale)
        records[cert][side]["heldOut"] = estimate
        errors.extend(abs(x-y) for x, y in pairs)
        tested.extend(abs(pred-y) for pred, (_, y) in zip(estimate, pairs))
    raw, held_out = mean(errors), mean(tested)
    use = held_out < raw
    scale = fit_scale([p for ps in groups.values() for p in ps]) if use else 1.
    return dict(cards=len(groups), raw=raw, heldOut=held_out, scale=scale)


def calibrate(root):
    reports = report_scenarios(root / "grading-tag.json")
    if not reports:
        raise ValueError("No reference reports")
    records = {}
    matched = reported = extra = checked = before = after = 0
    for report in reports:
        cert = report["cert"]
        row = records[cert] = {}
        for side in SIDES:
            path = root / "grading-tag" / f"{cert}-{side}.jpg"
            image = read_scan(path)
            result = measure_scan(image)
            result["reference"] = report[side]
            row[side] = result
            complete = None not in result["raw"]
            before += int(complete and not result["recovered"])
            after += int(complete)
            if side == "back" and image is not None:
                original = cv2.imread(str(path), cv2.IMREAD_COLOR | cv2.IMREAD_IGNORE_ORIENTATION)
                for name, count in zip(CORNER_NAMES, corner_scores(original)):
                    annotated = "Eckverschleiß " + name in report["marksBack"]
                    checked += 1
                    reported += annotated
                    matched += annotated and count >= 8
                    extra += not annotated and count >= 8
    summary = {side: calibrate_face(records, side) for side in SIDES}
    return dict(records=records, summary=summary, before=before, after=after,
                corners=dict(checked=checked, reported=reported, matched=matched, extra=extra))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--predict", type=Path, help="Measure a new scan with a previously fitted profile")
    parser.add_argument("--side", choices=SIDES)
    args = parser.parse_args()
    output = args.root / "grading-tag-calibration.json"
    if args.predict:
        if not args.side:
            parser.error("--predict requires --side")
        scale = json.loads(output.read_text())["summary"][args.side]["scale"]
        result = measure_scan(read_scan(args.predict))
        print(json.dumps(dict(result, calibrated=correct(result["raw"], scale)), allow_nan=False))
        return
    result = calibrate(args.root)
    with NamedTemporaryFile(mode="w", dir=args.root, delete=False) as tmp:
        json.dump(result, tmp, allow_nan=False)
    Path(tmp.name).replace(output)
    print(json.dumps({k: v for k, v in result.items() if k != "records"}, indent=2))


if __name__ == "__main__":
    main()
