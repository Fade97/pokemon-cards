# SPDX-License-Identifier: GPL-3.0-or-later
"""Measure the physical outline and printed rim of a padded Foilark grading photo."""
import argparse
import json
from pathlib import Path

import cv2
import numpy as np

from grading_data import GRADING_PAD, TILT_PAD

SIZES = {(568, 768): TILT_PAD, (1420, 1920): GRADING_PAD}
EDGES = ("left", "right", "top", "bottom")


def print_candidate(votes, slopes, candidates, pos, t, rows, peak):
    """Resolve competing print frames only when a continuous transition stands out."""
    best = votes.max()
    remaining = votes.copy()
    options = []
    while remaining.max() >= .83 * best:
        i, j = np.unravel_index(remaining.argmax(), remaining.shape)
        center = candidates[j]
        remaining[:, np.abs(candidates-center) <= 3] = 0
        nearby = np.abs(pos - center - slopes[i]*t) <= 1.1
        support = len(np.unique(rows[nearby]))
        if support >= 144:
            options.append((center, slopes[i], np.median(peak[nearby])))
    if not options:
        return None
    # Prefer the first continuous border over a second printed frame further in.
    # A faint foil reflection in front of a much stronger line is not a border.
    threshold = .6 * max(o[2] for o in options)
    return min(o for o in options if o[2] >= threshold)[:2]


def fit_edge(strip, origin, scale, outer, *, recover=False):
    """Find a long, coherent color transition in a strip oriented from outside to inside."""
    length = len(strip)
    # Ignore rounded corners. Smooth along the edge more than across it.
    smooth = cv2.GaussianBlur(strip.astype(np.float32), (0, 0), .72 * scale, sigmaY=1.6 * scale)
    rows = np.linspace(.075 * length, .925 * length, 192).astype(int)
    profiles = smooth[rows]
    gradient = np.linalg.norm(np.diff(profiles, axis=1), axis=2) * scale
    peaks = (gradient[:, 1:-1] > gradient[:, :-2]) & (gradient[:, 1:-1] >= gradient[:, 2:])
    r, x = np.where(peaks & (gradient[:, 1:-1] >= 6))
    if len(r) < 70:
        return None
    # Pixel centers are at n+0.5. Difference samples lie on integer boundaries.
    left, peak, right = (gradient[r, x+i] for i in range(3))
    pos = (x + 2 + origin + .5 * (right-left) / (2*peak-left-right)) / scale
    t = (rows[r] + .5) / length - .5
    strength = np.minimum(peak / 18, 1)
    # Vote for slope and midpoint in units of the 504 px crop. Cap strong reflections.
    slopes = np.arange(-22, 23, dtype=float) if outer else np.arange(-9, 10, dtype=float)
    bins = np.rint(2 * (pos - slopes[:, None]*t + 40)).astype(int)
    votes = np.array([np.bincount(b, weights=strength, minlength=200) for b in bins])
    votes = cv2.GaussianBlur(votes, (11, 1), 1.8)
    # Restrict the coarse search to the neighborhood of the detected outline. Beyond
    # it, a strong print edge can otherwise be mistaken for the physical bottom.
    candidates = np.arange(votes.shape[1]) / 2 - 40
    if outer:
        votes *= np.exp(-.5 * (candidates / 10)**2)
    slope_idx, midpoint = np.unravel_index(votes.argmax(), votes.shape)
    slope, center = slopes[slope_idx], midpoint / 2 - 40
    # Reject competing parallel edges (e.g. mat shadow or a second printed frame).
    if votes.max() == 0:
        return None
    ambiguous = votes[:, np.abs(candidates-center) > 3].max() > .83 * votes.max()
    if ambiguous:
        if outer or not recover:
            return None
        candidate = print_candidate(votes, slopes, candidates, pos, t, r, peak)
        if candidate is None:
            return None
        center, slope = candidate
    # Refit with subpixel peaks, at most one observation per scan line.
    for tolerance in (2.5, 1.6, 1.25, 1.25):
        distance = np.abs(pos - center - slope*t)
        nearest = np.full(len(rows), np.inf)
        np.minimum.at(nearest, r, distance)
        keep = (distance == nearest[r]) & (distance < tolerance)
        if keep.sum() < 70:
            return None
        weights = strength[keep] * (1-(distance[keep]/tolerance)**2)**2
        slope, center = np.polyfit(t[keep], pos[keep], 1, w=np.sqrt(weights))
    residual = np.abs(pos[keep] - center - slope*t[keep])
    ends = np.array([center - slope/2, center + slope/2])
    coverage = keep.sum() / len(rows)
    scatter = np.median(residual)
    # Require support spanning most of the edge, not just a short section of the illustration.
    if (coverage < .45 or scatter > .55 or np.ptp(t[keep]) < .51
            or np.any(ends < (-17 if outer else 7)) or np.any(ends > (17 if outer else 36))):
        return None
    result = dict(pair=np.round(ends*scale, 3).tolist(), coverage=round(float(coverage), 3),
                  scatter=round(float(scatter*scale), 3))
    if ambiguous:
        if coverage < .75 or scatter > .35:
            return None
        result["recovered"] = True
    return result


def measure(image, width, height, pad, outer, *, recover=False):
    scale = width / 504
    start, stop = (-15, 15) if outer else (8, 35)
    lo, hi = round(start*scale), round(stop*scale)
    views = (image, image[:, ::-1], image.transpose(1, 0, 2), image[::-1].transpose(1, 0, 2))
    return [fit_edge(view[pad:pad+length, pad+lo:pad+hi], lo, scale, outer, recover=recover)
            for view, length in zip(views, (height, height, width, width))]


def corners(lines, w, h):
    """Intersect the four supporting lines using the desk's inward offset convention."""
    left, right, top, bottom = (np.array(line["pair"]) for line in lines)

    def cross(xs, ys):
        a, b = (xs[1]-xs[0])/h, (ys[1]-ys[0])/w
        x = (xs[0] + a*ys[0]) / (1-a*b)
        return x, ys[0] + b*x

    return np.float32([cross(left, top), cross(w-right, top), cross(w-right, h-bottom), cross(left, h-bottom)])


def detect(path):
    image = cv2.imread(str(path), cv2.IMREAD_COLOR | cv2.IMREAD_IGNORE_ORIENTATION)
    if image is None or (pad := SIZES.get(image.shape[1::-1])) is None:
        raise ValueError("Expected a padded grading photo")
    h, w = image.shape[0]-2*pad, image.shape[1]-2*pad
    outer = measure(image, w, h, pad, True)
    inner = [None] * 4
    if all(outer):
        src = corners(outer, w, h) + pad - .5
        dst = np.float32([[0, 0], [w, 0], [w, h], [0, h]]) - .5
        upright = cv2.warpPerspective(image, cv2.getPerspectiveTransform(src, dst), (w, h))
        inner = measure(upright, w, h, 0, False, recover=True)
    # An unusually wide combined rim can indicate a second card under the first one.
    # Flag for inspection without pulling the fit towards a desired centering ratio.
    unusual = False
    if all(inner):
        l, r, t, b = [np.mean(edge["pair"]) * 504 / w for edge in inner]
        unusual = not (33 <= l+r <= 47 and 33 <= t+b <= 47)
    return dict(outer=outer, inner=inner, unusual=unusual)


def inspect_photo(path, result, destination):
    """Write a private diagnostic copy. Gaps in the line leave the transition visible."""
    image = cv2.imread(str(path), cv2.IMREAD_COLOR | cv2.IMREAD_IGNORE_ORIENTATION)
    pad = SIZES[image.shape[1::-1]]
    h, w = image.shape[0]-2*pad, image.shape[1]-2*pad
    factor = 2 if pad == TILT_PAD else 1
    view = cv2.resize(image, None, fx=factor, fy=factor)
    for layer, color in (("outer", (60, 211, 255)), ("inner", (255, 230, 60))):
        for i, fit in enumerate(result[layer]):
            if not fit:
                continue
            a, b = fit["pair"]
            t = np.linspace(0, 1, 161)
            n = a + t*(b-a)
            points = np.float32([n if i == 0 else w-n, t*h] if i < 2 else [t*w, n if i == 2 else h-n]).T
            if layer == "inner":
                dst = corners(result["outer"], w, h)
                src = np.float32([[0, 0], [w, 0], [w, h], [0, h]])
                points = cv2.perspectiveTransform(points[None], cv2.getPerspectiveTransform(src, dst))[0]
            points = np.rint(((points+pad)*factor-.5)*16).astype(int)
            for start, end in zip(points[::2], points[1::2]):
                cv2.line(view, tuple(start), tuple(end), color, 1, cv2.LINE_AA, shift=4)
    with destination.open("xb") as output:
        output.write(cv2.imencode(".png", view)[1].tobytes())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("photos", type=Path, nargs="+")
    parser.add_argument("--inspect", type=Path, help="New directory for numbered diagnostic overlays")
    args = parser.parse_args()
    if args.inspect:
        args.inspect.mkdir(mode=0o700)
    for index, path in enumerate(args.photos, 1):
        result = detect(path)
        if args.inspect:
            inspect_photo(path, result, args.inspect / f"{index:03}.png")
        print(json.dumps(dict(index=index, path=str(path), edges=EDGES, **result)))
