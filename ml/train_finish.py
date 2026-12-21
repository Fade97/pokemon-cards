# SPDX-License-Identifier: GPL-3.0-or-later
"""Train and cross-validate two small finish classifiers from finish_features.py rows (NumPy only)."""
from __future__ import annotations

import argparse
import hashlib
import json
from collections import Counter
from pathlib import Path

import numpy as np

FEATURES = ["log_relative_l_range", "log_body_l_range", "log_art_l_range", "log_relative_ab_range"]
MIN_FRAMES = 5
# Fixed before evaluation. Scores around the decision boundary should prompt manual selection.
LOW, HIGH = 0.35, 0.65


def fit(rows: list[dict]) -> dict:
    """L2 logistic regression. Balance classes and give reshoots of one printing one vote in total."""
    x = np.asarray([r["x"] for r in rows], dtype=float)
    y = np.asarray([int(r["finish"] == "reverse") for r in rows])
    if len(set(y)) != 2 or x.shape != (len(rows), len(FEATURES)) or not np.isfinite(x).all():
        raise ValueError("Need both classes and finite feature rows")
    counts = Counter((r["group"], label) for r, label in zip(rows, y, strict=True))
    groups_per_class = Counter(label for _, label in counts)
    weights = np.array([len(counts) / (2 * groups_per_class[label] * counts[r["group"], label])
                        for r, label in zip(rows, y, strict=True)])
    mean = np.average(x, axis=0, weights=weights)
    scale = np.sqrt(np.average((x - mean) ** 2, axis=0, weights=weights)).clip(min=1e-6)
    design = np.column_stack((np.ones(len(rows)), (x - mean) / scale))
    # Newton updates on five parameters. Leave the intercept unpenalized.
    beta = np.zeros(design.shape[1])
    penalty = np.diag([0.] + [1.] * len(FEATURES))
    for _ in range(50):
        p = 1 / (1 + np.exp(-np.clip(design @ beta, -40, 40)))
        gradient = design.T @ (weights * (p - y)) + penalty @ beta
        hessian = (design.T * (weights * p * (1 - p))) @ design + penalty
        step = np.linalg.solve(hessian, gradient)
        beta -= step
        if np.max(np.abs(step)) < 1e-9:
            break
    else:
        raise RuntimeError("Logistic regression failed to converge")
    coef = beta[1:] / scale
    return {"intercept": float(beta[0] - mean @ coef), "coef": coef.tolist()}


def score(model: dict, x: list[float]) -> float:
    logit = model["intercept"] + np.dot(model["coef"], x)
    return float(1 / (1 + np.exp(-np.clip(logit, -40, 40))))


def evaluate(rows: list[dict], base: str) -> dict:
    """Leave a card out, including every reshoot and its opposite finish. Fit preprocessing inside each fold."""
    predictions = []
    groups = sorted({r["group"] for r in rows})
    for group in groups:
        model = fit([r for r in rows if r["group"] != group])
        for r in rows:
            if r["group"] == group:
                p = score(model, r["x"])
                label = "reverse" if p >= HIGH else base if p <= LOW else "unsure"
                predictions.append((r, p, label))

    def metrics(subset):
        matrix = {actual: {pred: 0 for pred in (base, "reverse", "unsure")} for actual in (base, "reverse")}
        forced = 0
        for r, p, label in subset:
            matrix[r["finish"]][label] += 1
            forced += int((p >= .5) == (r["finish"] == "reverse"))
        return dict(n=len(subset), forced_correct=forced, matrix=matrix,
                    correct=sum(matrix[k][k] for k in matrix), unsure=sum(row["unsure"] for row in matrix.values()))

    report = dict(groups=len(groups), overall=metrics(predictions))
    for key in ("holder", "light"):
        report[key] = {v: metrics([t for t in predictions if t[0][key] == v]) for v in sorted({r[key] for r in rows})}
    if base == "normal":
        covered = [t for t in predictions if t[0]["holder"] != "bare" and t[0]["finish"] == "normal"]
        report["covered_normals"] = dict(n=len(covered), false_reverse=sum(t[2] == "reverse" for t in covered),
                                          unsure=sum(t[2] == "unsure" for t in covered))
    return report


def train(doc: dict) -> tuple[dict, dict]:
    if doc["features"] != FEATURES:
        raise ValueError("Incompatible feature schema")
    models, results = {}, {}
    for r in doc["rows"]:
        if r["base"] not in ("normal", "holo") or r["finish"] not in (r["base"], "reverse"):
            raise ValueError("Invalid comparison or finish")
    for base in ("normal", "holo"):
        task = [r for r in doc["rows"] if r["base"] == base]
        if not task:
            continue
        results[base] = evaluate(task, base)
        models[base] = fit(task)
    if not models:
        raise ValueError("No eligible bursts")
    return dict(format=1, features=FEATURES, min_frames=MIN_FRAMES, low=LOW, high=HIGH, models=models), results


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("features", type=Path)
    ap.add_argument("--out", type=Path, required=True)
    args = ap.parse_args()
    raw = args.features.read_bytes()
    model, report = train(json.loads(raw))
    args.out.mkdir(parents=True, exist_ok=True)
    for name, result in (("model", model), ("evaluation", report)):
        result["input_sha256"] = hashlib.sha256(raw).hexdigest()
        (args.out / f"{name}.json").write_text(json.dumps(result, indent=2, allow_nan=False) + "\n", encoding="utf-8")
    for name in model["models"]:
        result = report[name]
        print(name, result["groups"], "card groups", result["overall"])
        for holder, metrics in result["holder"].items():
            print(holder, metrics["matrix"], f'{metrics["unsure"] / metrics["n"]:.1%} unsure')
        covered = result.get("covered_normals")
        if covered and covered["n"]:
            print("Covered normal", covered, f'{covered["false_reverse"] / covered["n"]:.1%} false reverse')


if __name__ == "__main__":
    main()
