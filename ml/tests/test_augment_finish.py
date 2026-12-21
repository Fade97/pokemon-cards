# SPDX-License-Identifier: GPL-3.0-or-later
"""Augmentation preserves burst motion, source weights and evaluation boundaries."""
import numpy as np
import pytest

import augment_finish as aug
import train_finish_all as train


def examples():
    return [dict(id=f"2026121{i}-{label}", group=i, finish=label, x=[*x, *([0.] * 9)])
            for i in range(3) for label, x in zip(train.FINISHES, np.eye(3).tolist(), strict=True)]


def test_transforms_never_create_motion_in_a_still_burst():
    still = np.random.default_rng(42).integers(0, 200, (704, 504, 3), dtype=np.uint8)
    before = still.copy()
    variants = dict(aug.variants([still] * 8))
    assert len(variants) == 6
    for name, frames in variants.items():
        assert len(frames) == (6 if name.startswith("duration") else 8)
        assert all(np.array_equal(frames[0], frame) for frame in frames)
    np.testing.assert_array_equal(before, still)


def test_weight_shared_within_source_even_with_missing_variants():
    rows = examples()
    rows.append(dict(rows[0], id="reshoot", x=rows[1]["x"]))
    baseline = train.fit(rows, aug.NAMES)
    rows[0]["variants"] = {"copy": rows[0]["x"], "repeat": rows[0]["x"]}
    augmented = train.fit(rows, aug.NAMES)
    np.testing.assert_allclose(augmented["coef"], baseline["coef"], atol=1e-8)
    np.testing.assert_allclose(augmented["intercept"], baseline["intercept"], atol=1e-8)


def test_no_variants_in_evaluation_or_reshoots_in_day_split(monkeypatch):
    rows = examples()
    for r in rows:
        r["variants"] = {"copy": r["x"]}
    rows.append(dict(rows[0], id="20261214-reshoot"))
    report = train.evaluate(rows, aug.NAMES)
    assert report["n"] == report["correct"] == len(rows)
    assert set(report["predictions"]) == {r["id"] for r in rows}
    fit = train.fit

    def trace(subset, names):
        assert {r["group"] for r in subset} == {1, 2}
        return fit(subset, names)

    monkeypatch.setattr(aug, "fit", trace)
    result = aug.holdout(rows, "20261210")
    assert result["training_bursts"] == 6
    assert result["correct"] == result["n"] == 3
    with pytest.raises(ValueError, match="No bursts"):
        aug.holdout(rows, "20261209")
