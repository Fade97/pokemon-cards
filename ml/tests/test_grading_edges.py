# SPDX-License-Identifier: GPL-3.0-or-later
"""Synthetic targets with known physical and printed edges. No private captures required."""
import cv2
import numpy as np
import pytest

from grading_data import validate_face
from grading_edges import corners, detect, inspect_photo
from grading_metrics import summarize


@pytest.mark.parametrize("scale", [1, 2.5])
def test_perspective_glare_and_occlusion(tmp_path, scale):
    w, h, p = [int(n*scale) for n in (504, 704, 32)]
    image = np.full((h+2*p, w+2*p, 3), 34, np.uint8)
    image[p:p+h, p:p+w] = [130, 180, 218]
    widths = np.array([18, 22, 24, 16]) * scale
    l, r, t, b = widths.astype(int)
    image[p+t:p+h-b, p+l:p+w-r] = [66, 75, 141]
    # Project both rectangles through the same independent camera transform.
    expected = np.float32([[4, -3], [500, 7], [507, 699], [-5, 705]])*scale
    src = np.float32([[0, 0], [w, 0], [w, h], [0, h]]) + p - .5
    matrix = cv2.getPerspectiveTransform(src, expected+p-.5)
    image = cv2.warpPerspective(image, matrix, (w+2*p, h+2*p), borderValue=(34, 34, 34))
    image[h//3:h//2, :3*p] = [60, 160, 240]
    image[:3*p, w//2:2*w//3] = 252
    image = cv2.GaussianBlur(image, (0, 0), .85*scale)
    path = tmp_path / "test.jpg"
    assert cv2.imwrite(str(path), image)
    original = path.read_bytes()
    fit = detect(path)
    assert all(fit["inner"]) and not fit["unusual"]
    assert np.abs(corners(fit["outer"], w, h) - expected).max() < .5
    actual = np.array([edge["pair"] for edge in fit["inner"]])
    assert np.abs(actual - widths[:, None]).max() < .5
    inspect_photo(path, fit, tmp_path / "diagnostic.png")
    assert original == path.read_bytes()


def test_blank_and_competing_edges_are_not_forced(tmp_path):
    path = tmp_path / "blank.png"
    image = np.zeros((768, 568, 3), np.uint8)
    assert cv2.imwrite(str(path), image)
    assert detect(path)["outer"] == [None]*4
    image[:, 27:37] = 224
    assert cv2.imwrite(str(path), image)
    fit = detect(path)
    assert fit["outer"][0] is None and not any(fit["inner"])
    assert cv2.imwrite(str(path), image[32:-32, 32:-32])
    with pytest.raises(ValueError):
        detect(path)


def test_only_accepted_measurement_is_excluded_from_centering():
    plain = dict(inner=[[50, 50]]*4, outer=[[0, 0]]*4)
    assisted = dict(plain, assisted=True)
    alignment = dict(primary=1, disabled=False, photos=[plain, assisted, plain])
    auto = dict(borders=[50]*4, marks=[], foil="STANDARD")
    face = dict(auto, alignment=alignment)
    validate_face(face)
    with pytest.raises(ValueError):
        validate_face(dict(face, alignment=dict(alignment, photos=[plain, dict(plain, assisted=1), plain])))
    reference = dict(sample="test", front=face, back=auto)
    record = dict(reference=reference, device="test", automatic=dict(front=auto, back=auto))
    result = summarize([record])
    assert result["assisted"] == result["correct"] == 1
    axes = result["devices"]["test"]
    assert axes["frontX"]["cards"] == axes["frontY"]["cards"] == 0
    assert axes["backX"]["cards"] == axes["backY"]["cards"] == 1
    alignment["primary"] = 0
    assert summarize([record])["devices"]["test"]["frontX"]["cards"] == 1
