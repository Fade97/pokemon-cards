# SPDX-License-Identifier: GPL-3.0-or-later
"""Synthetic light follows the measured tilt, with distinct masks and no label-dependent lamp."""
import numpy as np
import pytest

from augment_finish import FAMILIES, select_views
from finish_optics import foil_mask, light_fields, optical_variants, tilt_trace


def test_perspective_trace_ignores_translation_and_scale():
    card = np.array([[0, 0], [504, 0], [504, 704], [0, 704]], dtype=float)
    changed = card.copy()
    changed[2] += [30, 20]
    trace = tilt_trace(np.stack([card, card * .75 + 40, changed]))
    np.testing.assert_allclose(trace[:2], 0, atol=1e-6)
    assert (trace[2] > 0).all()
    with pytest.raises(ValueError, match="Collapsed"):
        tilt_trace(np.zeros((1, 4, 2)))


def test_lamp_and_foil_are_locked_to_card_tilt():
    trace = np.array([[0., 0.], [.05, .02], [0., 0.]])
    fields = list(light_fields(trace, "holo", 42))
    for k in (0, 1):
        np.testing.assert_array_equal(fields[0][k], fields[2][k])
        assert not np.array_equal(fields[0][k], fields[1][k])
    glare, holo = fields[0]
    reverse_glare, reverse = next(light_fields(trace, "reverse", 42))
    normal_glare, normal = next(light_fields(trace, "normal", 42))
    np.testing.assert_array_equal(glare, reverse_glare)
    np.testing.assert_array_equal(glare, normal_glare)
    assert not normal.any()
    assert holo[40:70].max() > 0 and not holo[100:].any()
    assert reverse[100:].max() > 0 and not reverse[40:70, 40:70].any()
    assert np.ptp(holo, axis=2).max() > .01
    with pytest.raises(ValueError, match="Unknown"):
        foil_mask("other")


def test_normal_only_gets_glare_and_views_are_separate():
    crop = np.full((704, 504, 3), 80, np.uint8)
    quad = np.array([[[0, 0], [504, 0], [504, 704], [0, 704]]])
    views = dict(optical_variants([crop], quad, "normal"))
    assert set(views) == {"glare_0", "glare_1", "both_0", "both_1"}
    for i in range(2):
        image = views[f"both_{i}"][0]
        np.testing.assert_array_equal(image, views[f"glare_{i}"][0])
        assert image.max() > 80 and image.min() >= 80
    assert (crop == 80).all()
    rows = [dict(x=[1], variants={"both_0": [2], "glare_0": [3], "light_0": [4], "foil_0": [5]})]
    assert select_views(rows, (*FAMILIES, "both")) == [dict(x=[1], variants={"both_0": [2], "light_0": [4]})]
