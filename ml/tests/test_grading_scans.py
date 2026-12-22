# SPDX-License-Identifier: GPL-3.0-or-later
"""Validate geometric recovery and separation of report scans from phone reviews."""
import json
import os

import numpy as np
import pytest

import grading_server as web
from grading_edges import measure
from grading_scans import calibrate_face, corner_scores, correct, measure_scan, straighten


def test_scan_with_two_print_frames():
    image = np.full((1760, 1260, 3), [20, 85, 220], np.uint8)
    image[16:-16, 16:-16] = 50
    image[66:-66, 56:-76] = 210
    image[-88:-78, 56:-76] = 50
    frame = straighten(image)
    assert frame is not None
    scan = measure_scan(frame)
    assert scan["raw"] == pytest.approx([40, 50], abs=.5)
    assert straighten(np.zeros_like(image)) is None
    assert measure_scan(None)["raw"] == [None, None]


def test_two_strong_inner_transitions_choose_first_and_flag():
    image = np.full((704, 504, 3), 40, np.uint8)
    image[:, 18:26] = 200
    assert measure(image, 504, 704, 0, False)[0] is None
    recovered = measure(image, 504, 704, 0, False, recover=True)[0]
    assert recovered["recovered"]
    assert recovered["pair"] == pytest.approx([18, 18], abs=.2)
    assert measure(image, 504, 704, 0, False, recover=True)[1] is None


def test_fit_excludes_entire_card_and_skips_partial_faces():
    rows = {str(i): {"back": {"raw": [45, 54], "reference": [44, 54.8]}} for i in range(6)}
    rows["missing"] = {"back": {"raw": [None, 42], "reference": [60, 30]}}
    fit = calibrate_face(rows, "back")
    assert fit["cards"] == 6 and fit["scale"] == pytest.approx(1.2)
    assert fit["heldOut"] == pytest.approx(0)
    assert correct([50, None], fit["scale"]) == [50, None]
    rows["0"]["back"]["reference"] = [68, 42]
    assert calibrate_face(rows, "back")["scale"] == 1
    assert rows["0"]["back"]["heldOut"] == pytest.approx([44, 54.8])
    assert "heldOut" not in rows["missing"]["back"]


def test_corner_probe_excludes_interior_and_keeps_side_order():
    image = np.zeros((1400, 1000, 3), np.uint8)
    image[45:60, 45:60] = 225
    image[-31:-26, 21:28] = 225
    image[21:28, -40:-30] = [32, 180, 246]
    assert corner_scores(image) == [0, 0, 0, 35]


def test_stale_scan_results_are_hidden(tmp_path, monkeypatch):
    monkeypatch.setattr(web, "INBOX", tmp_path / "grading-inbox")
    folder = tmp_path / "grading-tag"
    folder.mkdir()
    reports = [{"cert": "A1"}]
    (tmp_path / "grading-tag.json").write_text(json.dumps(reports))
    for side in ("front", "back"):
        (folder / f"A1-{side}.jpg").touch()
    cache = tmp_path / "grading-tag-calibration.json"
    assert web.scan_calibration(reports) is None
    cache.write_text(json.dumps({"records": {"A1": {}}}))
    assert web.scan_calibration(reports)
    os.utime(cache, (1, 1))
    assert web.scan_calibration(reports) is None


def test_android_profile_ships_only_aggregate_scales():
    from grading_android import profile

    rows = {str(cert): {
        "front": {"raw": [45, 54], "reference": [45, 54]},
        "back": {"raw": [45, 54], "reference": [44, 54.8]},
    } for cert in range(5)}
    result, summary = profile(rows, 42)
    assert result == dict(format=1, revision=42, cards=5, front=1., back=pytest.approx(1.2))
    assert summary["back"]["heldOut"] == pytest.approx(0)
    rows["0"]["front"]["raw"] = [None, None]
    with pytest.raises(ValueError):
        profile(rows, 43)
