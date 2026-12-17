# SPDX-License-Identifier: GPL-3.0-or-later
"""Turn reviewed Lab bursts into private, image-free rows for train_finish.py."""
from __future__ import annotations

import argparse
import json
from collections import Counter
from pathlib import Path

import cv2
import numpy as np

from common import DATA_DIR
from finish_set import Burst, load
from train_finish import FEATURES, MIN_FRAMES


class SevereGlare(ValueError):
    """Return unsure before scoring if a burst does not have enough visible frames."""


def features(crops: list[np.ndarray]) -> list[float]:
    """Motion of the art and attack text on standard upright layouts, independent of card identity."""
    if len(crops) < MIN_FRAMES:
        raise ValueError(f"Need at least {MIN_FRAMES} crops")
    if any(im is None or im.shape != (704, 504, 3) for im in crops):
        raise ValueError("Expected 504 x 704 BGR crops")
    # Ignore hard clipping from torch glare. A frame needs both regions to be majority visible.
    samples = []
    for crop in crops:
        lab = cv2.cvtColor(crop, cv2.COLOR_BGR2LAB)
        regions = []
        for y1, y2 in ((100, 312), (361, 570)):
            patch = lab[y1:y2, 62:442]
            valid = patch[patch[:, :, 0] < 248]
            if len(valid) < patch.shape[0] * patch.shape[1] / 2:
                break
            regions.append(np.median(valid, axis=0))
        if len(regions) == 2:
            samples.append(regions)
    if len(samples) < MIN_FRAMES:
        raise SevereGlare("Too few frames without severe glare")
    art, body = np.asarray(samples).transpose(1, 0, 2)
    relative = body - art
    return np.log1p([
        np.ptp(relative[:, 0]), np.ptp(body[:, 0]), np.ptp(art[:, 0]),
        np.linalg.norm(np.ptp(relative[:, 1:], axis=0)),
    ]).round(6).tolist()


def comparison(printings: list[str], finish: str) -> str | None:
    options = set(printings)
    if finish not in options:
        raise ValueError(f"Label {finish} disagrees with catalog {printings}. Review overrides.json.")
    for base in ("normal", "holo"):
        if options == {base, "reverse"}:
            return base
    return None


def extract(bursts: list[Burst], packs: Path) -> dict:
    catalogs = {}
    groups = {}
    rows = []
    excluded = Counter()
    for b in bursts:
        if b.lang not in catalogs:
            doc = json.loads((packs / b.lang / "metadata.json").read_text(encoding="utf-8"))
            catalogs[b.lang] = {c["id"]: c.get("printings", []) for c in doc["cards"]}
        base = comparison(catalogs[b.lang][b.card_id], b.finish)
        if base is None:
            excluded["other_printings"] += 1
            continue
        try:
            values = features([cv2.imread(str(f.crop)) for f in b.frames])
        except SevereGlare:
            excluded[f"glare_{base}_{b.finish}"] += 1
            continue
        except ValueError as exc:
            raise ValueError(f"{b.id}: {exc}") from exc
        # The same card across languages, finishes, lighting and reshoots gets a single group.
        rows.append(dict(group=groups.setdefault(b.card_id, len(groups)), base=base, finish=b.finish,
                         holder=b.holder, light=b.light, x=values))
    return dict(features=FEATURES, rows=rows, excluded=dict(excluded))


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--root", required=True, type=Path)
    ap.add_argument("--packs", type=Path, default=DATA_DIR / "packs-work-v2")
    ap.add_argument("--out", type=Path, required=True)
    args = ap.parse_args()
    bursts, _ = load(args.root, strict=True)
    doc = extract(bursts, args.packs)
    args.out.write_text(json.dumps(doc, indent=1) + "\n", encoding="utf-8")
    print(f"{len(doc['rows'])} eligible of {len(bursts)} reviewed bursts")


if __name__ == "__main__":
    main()
