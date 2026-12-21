# SPDX-License-Identifier: GPL-3.0-or-later
"""Test burst-consistent augmentation on real, card-disjoint finish validation data."""
from __future__ import annotations

import argparse
import hashlib
import json
from concurrent.futures import ProcessPoolExecutor
from functools import partial
from itertools import chain
from pathlib import Path

import cv2
import numpy as np

from finish_optics import optical_variants
from finish_set import FINISHES, Burst, load
from train_finish_all import FEATURES, LOCAL, MIN_VISIBLE, RIM, VisibilityError, evaluate, fit, motion, score

NAMES = FEATURES + LOCAL
FAMILIES = ("light", "framing", "duration")


def variants(crops: list[np.ndarray]):
    """All frames share one transform. Preserve the observed movement of reflections."""
    for sign in (-1, 1):
        # Mild tone curve and different BGR gains. Keep black and white endpoints fixed.
        u = np.arange(256, dtype=float)[:, None] / 255
        curve = u + sign * np.array([.22, .34, .46]) * u * (1 - u)
        lut = np.rint(255 * curve).astype(np.uint8).reshape(256, 1, 3)
        yield f"light_{sign:+}", [cv2.LUT(im, lut) for im in crops]
        # Shift the common card registration by about 1% in each axis.
        affine = np.float32([[1, 0, 5 * sign], [0, 1, -7 * sign]])
        yield f"framing_{sign:+}", [
            cv2.warpAffine(im, affine, (504, 704), borderMode=cv2.BORDER_REPLICATE) for im in crops
        ]
    trim = max(1, len(crops) // 4)
    if len(crops) - trim >= MIN_VISIBLE:
        yield "duration_start", crops[:-trim]
        yield "duration_end", crops[trim:]


def extract_one(burst: Burst, *, optics: bool = False, rim: bool = False) -> dict:
    cv2.setNumThreads(1)
    crops = [cv2.imread(str(f.crop)) for f in burst.frames]
    x, visible = motion(crops, rim=rim)
    extra = {}
    views = variants(crops)
    if optics:
        quads = np.asarray([f.quad for f in burst.frames])
        views = chain(views, optical_variants(crops, quads, burst.finish))
    for name, transformed in views:
        try:
            extra[name], _ = motion(transformed, rim=rim)
        except VisibilityError:
            continue
    return dict(id=burst.id, group=burst.card_id, finish=burst.finish, visible=visible, x=x, variants=extra)


def holdout(rows: list[dict], date: str, names: list[str] = NAMES) -> dict:
    """Hold out both the selected day and any reshoots of its cards on other days."""
    test = [r for r in rows if r["id"].startswith(date + "-")]
    groups = {r["group"] for r in test}
    if not groups:
        raise ValueError(f"No bursts for {date}")
    model = fit([r for r in rows if r["group"] not in groups], names)
    predictions = {r["id"]: FINISHES[score(model, r["x"]).argmax()] for r in test}
    return dict(date=date, training_bursts=model["bursts"], n=len(test), predictions=predictions,
                correct=sum(predictions[r["id"]] == r["finish"] for r in test))


def select_views(rows: list[dict], families: tuple[str, ...]) -> list[dict]:
    return [dict(r, variants={k: x for k, x in r["variants"].items() if k.split("_")[0] in families})
            for r in rows]


def compare(rows: list[dict], date: str, families: tuple[str, ...], names: list[str] = NAMES) -> dict:
    subset = select_views(rows, families)
    result = evaluate(subset, names)
    result["extra"] = sum(len(r["variants"]) for r in subset)
    result["holdout"] = holdout(subset, date, names)
    return result


def experiment(rows: list[dict], date: str, out: Path, *, optics: bool = False, rim: bool = False,
               workers: int = 1) -> None:
    out.mkdir(parents=True, exist_ok=True)
    if rim:
        # The baseline reads only the original feature prefix from the exact same views.
        runs = {"previous": FAMILIES, "rim": FAMILIES}
        final = "rim"
    elif optics:
        # Compare the same two light setups separately and jointly. Never include the
        # single-effect views alongside the joint ones in the final training mix.
        runs = {"previous": FAMILIES, **{k: (*FAMILIES, k) for k in ("glare", "foil", "both")}}
        final = "both"
    else:
        runs = {"baseline": (), **{k: (k,) for k in FAMILIES}, "combined": FAMILIES}
        final = "combined"
    training = select_views(rows, runs[final])
    raw = (json.dumps(training, indent=1, allow_nan=False) + "\n").encode()
    (out / "rows.json").write_bytes(raw)
    report = {"classes": list(FINISHES), "runs": {}}
    schemas = {name: NAMES + RIM if name == "rim" else NAMES for name in runs}
    with ProcessPoolExecutor(workers) as pool:
        results = pool.map(partial(compare, rows, date), runs.values(), schemas.values())
        for name, result in zip(runs, results, strict=True):
            report["runs"][name] = result
            print(name, result["extra"], "extra,", result["correct"], "correct,", result["holdout"]["correct"],
                  "correct on held-out day", flush=True)
    model = fit(training, schemas[final])
    model.update(rows_sha256=hashlib.sha256(raw).hexdigest(), augmentation=list(runs[final]),
                 variants=report["runs"][final]["extra"])
    for filename, doc in (("model", model), ("validation", report)):
        (out / f"{filename}.json").write_text(json.dumps(doc, indent=1, allow_nan=False) + "\n", encoding="utf-8")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--root", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--holdout", required=True, help="Capture date as YYYYMMDD")
    ap.add_argument("--workers", type=int, default=1)
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument("--optics", action="store_true", help="Compare simulated glare and foil against prior augmentation")
    mode.add_argument("--rim", action="store_true", help="Compare the same augmented captures with and without borders")
    args = ap.parse_args()
    bursts, _ = load(args.root, strict=True)
    with ProcessPoolExecutor(args.workers) as pool:
        rows = list(pool.map(partial(extract_one, optics=args.optics, rim=args.rim), bursts))
    experiment(rows, args.holdout, args.out, optics=args.optics, rim=args.rim, workers=args.workers)


if __name__ == "__main__":
    main()
