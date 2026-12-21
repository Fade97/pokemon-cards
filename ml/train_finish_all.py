# SPDX-License-Identifier: GPL-3.0-or-later
"""Offline three-way finish experiment. The catalog and the Android decision rules are bypassed."""
from __future__ import annotations

import argparse
import hashlib
import json
from collections import Counter
from pathlib import Path

import cv2
import numpy as np

from finish_set import FINISHES, Burst, load
from train_finish import FEATURES

MIN_VISIBLE = 4
LOCAL = [f"log_{region}_{channel}_motion_p{percentile}"
         for region in ("art", "body") for channel in ("l", "ab") for percentile in (50, 90)]
RIM = [f"log_rim_{channel}_motion_p{percentile}"
       for channel in ("l", "ab", "hue") for percentile in (50, 90)]


class VisibilityError(ValueError):
    """Too little of a burst remains visible to measure reflection motion."""


def rim_tiles(lab: np.ndarray) -> np.ndarray:
    """Pool two 8 px bands on each edge into 32 px segments, away from rounded corners."""
    strips = (lab[4:20, 44:-44], lab[-20:-4, 44:-44],
              lab[48:-48, 4:20].transpose(1, 0, 2), lab[48:-48, -20:-4].transpose(1, 0, 2))
    pixels = np.concatenate(strips, axis=1).reshape(2, 8, -1, 32, 3)
    valid = pixels[..., 0] < 248
    counts = valid.sum(axis=(1, 3))
    sums = (pixels * valid[..., None]).sum(axis=(1, 3))
    means = sums / np.maximum(counts[..., None], 1)
    means[counts < 128] = np.nan
    return means.reshape(-1, 3)


def rim_motion(tiles: list[np.ndarray]) -> list[float]:
    """Measure local color changes above common lighting changes across the four sides."""
    track = np.stack(tiles)
    track = track[:, np.isfinite(track).all(axis=(0, 2))]
    if not track.shape[1]:
        return [0.] * len(RIM)
    residual = track - np.median(track, axis=1, keepdims=True)
    delta = np.ptp(residual, axis=0)
    # Subtract radial change from chroma distance. A neutral glint or a single color
    # fading to gray should not look like a sweep between saturated hues.
    ab = residual[:, :, 1:]
    radius = np.linalg.norm(ab, axis=2)
    i, j = np.triu_indices(len(track), 1)
    hue = np.linalg.norm(ab[i] - ab[j], axis=2) - np.abs(radius[i] - radius[j])
    channels = (delta[:, 0], np.linalg.norm(delta[:, 1:], axis=1), hue.max(axis=0).clip(min=0))
    return [v for channel in channels for v in np.percentile(channel, [50, 90])]


def motion(crops: list[np.ndarray], *, rim: bool = False) -> tuple[list[float], int]:
    """Regional ranges plus motion of local reflections after removing each region's common shift."""
    samples = []
    tiles = []
    edges = []
    for crop in crops:
        if crop is None or crop.shape != (704, 504, 3):
            raise ValueError("Expected 504 x 704 BGR crops")
        lab = cv2.cvtColor(crop, cv2.COLOR_BGR2LAB)
        medians, grids = [], []
        for top, bottom in ((100, 312), (361, 570)):
            patch = lab[top:bottom, 62:442]
            valid = patch[:, :, 0] < 248
            if valid.mean() < .5:
                break
            medians.append(np.median(patch[valid], axis=0))
            # Compare a tile only when it is visible in every retained frame.
            mask = valid.astype(np.float32)
            area = cv2.resize(mask, (12, 7), interpolation=cv2.INTER_AREA)
            grid = cv2.resize(patch * mask[:, :, None], (12, 7), interpolation=cv2.INTER_AREA)
            grid /= np.maximum(area[:, :, None], 1e-6)
            grid[area < .5] = np.nan
            grids.append(grid)
        if len(medians) == 2:
            samples.append(medians)
            tiles.append(grids)
            if rim:
                edges.append(rim_tiles(lab))
    if len(samples) < MIN_VISIBLE:
        raise VisibilityError("Too few visible frames")
    art, body = np.asarray(samples).transpose(1, 0, 2)
    relative = body - art
    ranges = [np.ptp(relative[:, 0]), np.ptp(body[:, 0]), np.ptp(art[:, 0]),
              np.linalg.norm(np.ptp(relative[:, 1:], axis=0))]
    for region in np.stack(tiles, axis=1):
        visible = region[:, np.isfinite(region).all(axis=(0, 3)), :]
        if visible.shape[1] == 0:
            raise VisibilityError("No continuously visible tiles")
        residual = visible - np.median(visible, axis=1, keepdims=True)
        delta = np.ptp(residual, axis=0)
        for channel in (delta[:, 0], np.linalg.norm(delta[:, 1:], axis=1)):
            ranges.extend(np.percentile(channel, [50, 90]))
    if rim:
        ranges.extend(rim_motion(edges))
    return np.log1p(ranges).round(6).tolist(), len(samples)


def extract(bursts: list[Burst]) -> list[dict]:
    rows = []
    for burst in bursts:
        try:
            values, visible = motion([cv2.imread(str(f.crop)) for f in burst.frames])
        except ValueError as exc:
            raise ValueError(f"{burst.id}: {exc}") from exc
        rows.append(dict(id=burst.id, group=burst.card_id, finish=burst.finish,
                         visible=visible, x=values))
    return rows


def softmax(logits):
    exp = np.exp(logits - logits.max(axis=-1, keepdims=True))
    return exp / exp.sum(axis=-1, keepdims=True)


def fit(rows: list[dict], names: list[str]) -> dict:
    """L2 multinomial logistic regression. Split a printing's total weight across all its reshoots."""
    # Only training expands a source into variants. Validation always scores the original x.
    views = [[r["x"], *r.get("variants", {}).values()] for r in rows]
    sizes = [len(v) for v in views]
    x = np.asarray([v[:len(names)] for source in views for v in source], dtype=float)
    if x.shape != (sum(sizes), len(names)) or not np.isfinite(x).all():
        raise ValueError("Invalid feature rows")
    keys = [(r["group"], r["finish"]) for r in rows]
    counts = Counter(keys)
    per_class = Counter(label for _, label in counts)
    if set(per_class) != set(FINISHES):
        raise ValueError("Each fold needs all three finishes")
    w = np.array([len(counts) / (len(FINISHES) * per_class[key[1]] * counts[key]) for key in keys])
    y = np.eye(len(FINISHES))[[FINISHES.index(label) for _, label in keys]]
    w = np.repeat(w / sizes, sizes)
    y = np.repeat(y, sizes, axis=0)
    mean = np.average(x, axis=0, weights=w)
    scale = np.sqrt(np.average((x - mean) ** 2, axis=0, weights=w)).clip(min=1e-6)
    design = np.column_stack((np.ones(len(x)), (x - mean) / scale))
    # Bound the softmax covariance by 1/2 for a fixed gradient step. Leave the bias unpenalized.
    penalty = 2.
    bound = .5 * np.linalg.eigvalsh((design.T * w) @ design)[-1] + penalty
    beta = np.zeros((design.shape[1], len(FINISHES)))
    for _ in range(5000):
        grad = (design.T * w) @ (softmax(design @ beta) - y)
        grad[1:] += penalty * beta[1:]
        if np.max(np.abs(grad)) < 1e-7:
            break
        beta -= grad / bound
    else:
        raise RuntimeError("Softmax fit did not converge")
    coef = beta[1:] / scale[:, None]
    return dict(format="finish-three-way-v1", classes=list(FINISHES), features=names, min_visible=MIN_VISIBLE,
                intercept=(beta[0] - mean @ coef).tolist(), coef=coef.T.tolist(), bursts=len(rows),
                groups=len({r["group"] for r in rows}))


def score(model: dict, values: list[float]) -> np.ndarray:
    return softmax(np.array(model["coef"]) @ values[:len(model["features"])] + model["intercept"])


def score_crops(model: dict, crops: list[np.ndarray]) -> dict[str, float]:
    """Score one original burst using the feature schema exported with the fitted model."""
    names = model["features"]
    if model["format"] != "finish-three-way-v1" or names not in (FEATURES + LOCAL, FEATURES + LOCAL + RIM):
        raise ValueError("Unsupported finish model or feature order")
    values, _ = motion(crops, rim=names == FEATURES + LOCAL + RIM)
    return dict(zip(model["classes"], score(model, values).tolist(), strict=True))


def evaluate(rows: list[dict], names: list[str]) -> dict:
    """Hold out each card across every language, finish and capture condition."""
    predictions = {}
    matrix = np.zeros((len(FINISHES), len(FINISHES)), dtype=int)
    for group in sorted({r["group"] for r in rows}):
        model = fit([r for r in rows if r["group"] != group], names)
        for r in rows:
            if r["group"] == group:
                p = score(model, r["x"])
                predictions[r["id"]] = dict(zip(FINISHES, p.tolist(), strict=True))
                matrix[FINISHES.index(r["finish"]), p.argmax()] += 1
    if len(predictions) != len(rows):
        raise ValueError("Duplicate burst IDs")
    return dict(matrix=matrix.tolist(), correct=int(matrix.trace()), n=len(rows),
                balanced_accuracy=float(np.mean(matrix.diagonal() / matrix.sum(axis=1))), predictions=predictions)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--root", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True)
    args = ap.parse_args()
    cv2.setNumThreads(1)
    rows = extract(load(args.root, strict=True)[0])
    names = FEATURES + LOCAL
    report = {"classes": list(FINISHES), "regional": evaluate(rows, FEATURES), "full": evaluate(rows, names)}
    model = fit(rows, names)
    raw = json.dumps(rows, indent=1, allow_nan=False) + "\n"
    model["rows_sha256"] = hashlib.sha256(raw.encode()).hexdigest()
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "rows.json").write_bytes(raw.encode())
    for name, data in (("model", model), ("validation", report)):
        (args.out / f"{name}.json").write_text(json.dumps(data, indent=1, allow_nan=False) + "\n", encoding="utf-8")
    print(f"{model['bursts']} bursts, {model['groups']} IDs, {report['full']['correct']} correct in validation")


if __name__ == "__main__":
    main()
