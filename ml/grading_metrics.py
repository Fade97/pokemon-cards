# SPDX-License-Identifier: GPL-3.0-or-later
"""Exploratory calibration. The sampling unit for the offset fit is a physical copy."""
import json
import re
from collections import defaultdict
from statistics import mean, median

from grading_data import SIDES, check


def report_scenarios(path):
    """Compare published measurements with Inspection.kt's Dev rubric, without fitting it."""
    if path.is_symlink() or not path.is_file():
        return []
    reports = json.loads(path.read_bytes())
    check(isinstance(reports, list))
    seen = set()
    result = []
    for r in reports:
        check(isinstance(r, dict) and set(r) == {
            "cert", "name", "grade", "front", "back", "widthIn", "heightIn", "marksFront", "marksBack"})
        cert = r["cert"]
        check(isinstance(cert, str) and re.fullmatch("[A-Z0-9]+", cert) and cert not in seen)
        seen.add(cert)
        check(isinstance(r["name"], str) and r["name"])
        check(type(r["grade"]) in (int, float) and 1 <= r["grade"] <= 10)
        for key in ("widthIn", "heightIn"):
            check(type(r[key]) in (int, float) and 0 < r[key] < 100)
        for key in SIDES:
            check(isinstance(r[key], list) and len(r[key]) == 2)
            check(all(type(n) in (int, float) and 0 < n < 100 for n in r[key]))
        for key in ("marksFront", "marksBack"):
            check(isinstance(r[key], list) and all(isinstance(s, str) and s for s in r[key]))
        # Kotlin rounds positive halves up before taking the maximum over both sides.
        offset = max(abs(int(n + .5) - 50) for n in r["front"] + r["back"])
        ceiling = 10 - sum(offset > threshold for threshold in (5, 10, 15, 20))
        # Hypothesis only. TAG does not assign our verdicts to its annotations.
        light = len(r["marksFront"]) + len(r["marksBack"])
        upper = max(2, min(ceiling, 10 - light))
        result.append(dict(r, ceiling=ceiling, low=max(1, upper - 2), high=upper))
    return result


def matches(proposals, labels):
    # One-to-one, same defect and within 2 nominal mm. Resolve competing matches by augmenting paths.
    neighbours = []
    for p in proposals:
        hits = []
        for j, q in enumerate(labels):
            d2 = (p["x"] - q["x"])**2 + (p["y"] - q["y"])**2
            if p["type"] == q["type"] and d2 <= 40**2:
                hits.append((d2, j))
        neighbours.append([j for _, j in sorted(hits)])
    used = {}

    def add(i, seen):
        for j in neighbours[i]:
            if j in seen:
                continue
            seen.add(j)
            if j not in used or add(used[j], seen):
                used[j] = i
                return True
        return False

    return sum(add(i, set()) for i in range(len(proposals)))


def estimate(errors):
    """Leave every shot of the scored card out of its own correction fit."""
    card_errors = [median(v) for v in errors.values()]
    n = len(card_errors)
    result = {"cards": n, "mae": None, "correction": None, "heldOut": None}
    if n:
        result["mae"] = mean(abs(e) for e in card_errors)
    if n >= 5:
        result["correction"] = -median(card_errors)
        result["heldOut"] = mean(abs(e - median(card_errors[:i] + card_errors[i + 1:]))
                                 for i, e in enumerate(card_errors))
    return result


def summarize(records):
    # Archive crops use different optics and have neither backs nor a damage detector.
    tilts = [r for r in records if r.get("tilt")]
    records = [r for r in records if not r.get("tilt")]
    labelled = [r for r in tilts if r["reference"]["front"]["foil"] != "UNKNOWN"]
    tilt_results = dict(records=len(tilts), classified=len(labelled),
                        correct=sum(r["reference"]["front"]["foil"] == r["automatic"]["front"]["foil"]
                                    for r in labelled))
    devices = defaultdict(lambda: {axis: defaultdict(list) for axis in ("frontX", "frontY", "backX", "backY")})
    copies = set()
    assisted = 0
    correct = classified = unsure = expected = proposed = matched = 0
    for row in records:
        ref, auto = row["reference"], row["automatic"]
        copies.add(ref["sample"])
        if ref["front"]["foil"] != "UNKNOWN":
            if auto["front"]["foil"] == "UNKNOWN":
                unsure += 1
            else:
                classified += 1
                correct += auto["front"]["foil"] == ref["front"]["foil"]
        axes = devices[row["device"]]
        for side in SIDES:
            a, b = auto[side], ref[side]
            expected += len(b["marks"])
            proposed += len(a["marks"])
            matched += matches(a["marks"], b["marks"])
            alignment = b.get("alignment", {})
            primary = alignment.get("primary")
            if b["borders"] and primary is not None and alignment["photos"][primary].get("assisted"):
                assisted += 1
                continue
            if a["borders"] and b["borders"]:
                for axis, i in [("X", 0), ("Y", 2)]:
                    def share(face):
                        widths = face["borders"]
                        return 100 * widths[i] / (widths[i] + widths[i + 1])
                    axes[side + axis][ref["sample"]].append(share(a) - share(b))
    return dict(tilts=tilt_results, assisted=assisted, cards=len(copies), records=len(records), correct=correct, classified=classified, unsure=unsure,
                expected=expected, proposed=proposed, matched=matched,
                devices={device: {k: estimate(v) for k, v in axes.items()} for device, axes in devices.items()})
