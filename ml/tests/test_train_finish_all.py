# SPDX-License-Identifier: GPL-3.0-or-later
"""The three-way offline experiment keeps the app's two-way rules separate."""
import json

import numpy as np
import pytest

import train_finish_all as train


def examples():
    return [dict(id=f"{i}-{label}", group=i, finish=label, x=[*x, 0.])
            for i in range(3) for label, x in zip(train.FINISHES, np.eye(3).tolist(), strict=True)]


def test_local_motion_and_visibility():
    still = np.full((704, 504, 3), 100, np.uint8)
    glint = still.copy()
    glint[100:200, 80:240] = 180
    clipped = still.copy()
    clipped[100:312] = 255
    x, n = train.motion([still] * 3 + [glint] + [clipped] * 4)
    assert n == 4 and len(x) == len(train.FEATURES + train.LOCAL)
    assert x[5] > 0 and x[8:] == [0.] * 4
    with pytest.raises(ValueError, match="visible"):
        train.motion([still] * 3 + [clipped] * 5)


@pytest.mark.parametrize("side", [
    np.s_[4:20, :], np.s_[-20:-4, :], np.s_[:, 4:20], np.s_[:, -20:-4],
])
def test_each_rim_detects_hue_motion_outside_the_old_regions(side):
    crops = [np.full((704, 504, 3), 100, np.uint8) for _ in range(4)]
    crops[0][side] = [255, 0, 0]
    crops[1][side] = [0, 0, 255]
    original, _ = train.motion(crops)
    extended, n = train.motion(crops, rim=True)
    assert n == 4 and original == [0.] * 12
    assert extended[:12] == original and len(extended) == 18
    assert extended[-1] > 0


def test_glare_and_uniform_color_changes_are_not_rainbows():
    crops = [np.full((704, 504, 3), color, np.uint8)
             for color in ([120, 110, 150], [100, 150, 100], [130, 120, 90], [110, 170, 150])]
    for crop in crops:
        crop[:, :20] = 255
    values, _ = train.motion(crops, rim=True)
    assert values[12:] == [0.] * len(train.RIM)
    clipped = np.full((704, 504, 3), 255, np.uint8)
    assert train.rim_motion([train.rim_tiles(clipped)] * 4) == [0.] * len(train.RIM)
    # A glint fading to neutral has no change of hue.
    track = np.zeros((4, 16, 3))
    track[:, :6, 1] = np.arange(4)[:, None] * 25
    assert train.rim_motion(track)[-1] == 0.


def test_score_crops_reads_exported_feature_order():
    crops = [np.full((704, 504, 3), 100, np.uint8) for _ in range(4)]
    crops[0][:, 4:20] = [0, 0, 255]
    rows = examples()
    for r in rows:
        r["x"] = [0.] * 15 + r["x"][:3]
    names = train.FEATURES + train.LOCAL + train.RIM
    model = json.loads(json.dumps(train.fit(rows, names)))
    p = train.score_crops(model, crops)
    assert list(p) == list(train.FINISHES)
    np.testing.assert_allclose(list(p.values()), train.score(model, train.motion(crops, rim=True)[0]))
    model["features"].reverse()
    with pytest.raises(ValueError, match="feature order"):
        train.score_crops(model, crops)


def test_printing_weight_and_export():
    rows = examples()
    model = json.loads(json.dumps(train.fit(rows, train.FEATURES)))
    repeated = train.fit(rows + [rows[0]] * 5, train.FEATURES)
    for row in rows:
        p = train.score(model, row["x"])
        np.testing.assert_allclose(p, train.score(repeated, row["x"]), atol=1e-8)
        assert np.isclose(p.sum(), 1) and model["classes"][p.argmax()] == row["finish"]
    with pytest.raises(ValueError, match="all three"):
        train.fit(rows[:2], train.FEATURES)


def test_all_versions_held_out(monkeypatch):
    rows = examples()
    folds = []
    fit = train.fit

    def trace(subset, names):
        folds.append(subset)
        return fit(subset, names)

    monkeypatch.setattr(train, "fit", trace)
    report = train.evaluate(rows, train.FEATURES)
    assert folds == [[r for r in rows if r["group"] != i] for i in range(3)]
    assert set(report["predictions"]) == {r["id"] for r in rows}
    assert report["correct"] == report["n"] == 9
    assert report["balanced_accuracy"] == 1.
