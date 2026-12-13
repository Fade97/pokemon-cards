# SPDX-License-Identifier: GPL-3.0-or-later
"""The pure parts of ios_fixtures.py (no models, no data dir): geometry, transforms, test-index subset, rerank, zip."""
from __future__ import annotations

import struct

import cv2
import numpy as np

import ios_fixtures as F
import packs

DIM = 4
UPRIGHT = [[100, 50], [400, 50], [400, 470], [100, 470]]


def card(i: int, local: str, set_id: str = "sv01", official: int | None = 165) -> dict:
    return {"id": f"{set_id}-{local}", "setId": set_id, "localId": local, "name": f"C{i}", "image": None,
            "_official": official}


def test_rotation_and_skew():
    assert F.rotation_deg(UPRIGHT) == 0
    assert abs(F.rotation_deg([[0, 0], [0, 10], [-10, 10], [-10, 0]]) - 90) < 1e-9
    assert F.skew(UPRIGHT) == 1.0
    assert F.skew([[0, 0], [100, 0], [120, 200], [-20, 200]]) > 1.3


def test_rotate180_quad_matches_cv2_rotate():
    img = np.zeros((20, 30), np.uint8)
    img[4, 7] = 255
    out = cv2.rotate(img, cv2.ROTATE_180)
    (x, y), = F.rotate180_quad([[7, 4]], 30, 20)
    assert out[int(y), int(x)] == 255


def test_darken_is_deterministic_and_darker():
    img = np.full((40, 30, 3), 180, np.uint8)
    a, b = F.darken(img, 7), F.darken(img, 7)
    assert (a == b).all() and not (a == F.darken(img, 8)).all()
    assert a.dtype == np.uint8 and a.mean() < 0.5 * img.mean()


def test_thumbnail():
    t = F.thumbnail(np.full((352, 252, 3), 100, np.uint8))
    assert len(t) == 256 and set(t) == {100}


def test_printed_number():
    assert F.printed_number(card(1, "006")) == {"text": "006/165", "number": "6", "total": "165"}
    assert F.printed_number(card(1, "TG01")) is None
    assert F.printed_number(card(1, "006", official=None)) is None


def test_rerank_prefers_number_and_total_then_number_and_keeps_order():
    cards = [card(0, "010"), card(1, "006", official=100), card(2, "006"), card(3, "007")]
    num = {"number": "6", "total": "165"}
    assert F.rerank([0, 1, 2, 3], cards, num) == [2, 1, 0, 3]
    assert F.rerank([0, 1, 2, 3], cards, None) == [0, 1, 2, 3]
    assert F.rerank([0, 3], cards, num) == [0, 3]


def test_number_pressure_ignores_same_number_and_truth():
    cards = [card(0, "006"), card(1, "010"), card(2, "006", set_id="sv02")]
    sims = np.array([0.5, 0.6, 0.9])
    assert F.number_pressure([2, 1, 0], sims, cards, 0) == np.float64(0.6) - 0.5  # card 2 shares the number
    assert F.number_pressure([2, 0], sims, cards, 0) == -float("inf")


def test_choose_distractors_is_seeded_and_keeps_must():
    a = F.choose_distractors(100, {3, 4}, 10, seed=1)
    assert a == F.choose_distractors(100, {3, 4}, 10, seed=1) and a != F.choose_distractors(100, {3, 4}, 10, seed=2)
    assert len(a) == 12 and {3, 4} <= set(a) and a == sorted(a)
    assert len(F.choose_distractors(5, {1}, 50, seed=1)) == 5


def row(*v: float) -> bytes:
    return struct.pack(f"<{DIM}f", *v)


def test_build_test_pack_round_trips_in_the_real_pack_format():
    sets = [{"id": "sv01", "name": "A", "releaseDate": "2023-03-31"}, {"id": "sv02", "name": "B", "releaseDate": "2023-06-09"}]
    cards = [{k: v for k, v in card(i, f"{i:03d}", "sv01" if i < 3 else "sv02").items() if k != "_official"} for i in range(1, 6)]
    full = packs.make_pack("en", sets, cards, {c["id"]: row(i, 0, 0, 1) for i, c in enumerate(cards)}, DIM)
    sub = F.build_test_pack(full, {"sv01-001", "sv02-004"})
    assert sub.indexed_ids() == ["sv01-001", "sv02-004"] and [s["id"] for s in sub.sets] == ["sv01", "sv02"]
    assert F.build_test_pack(full, {"sv02-004"}).sets == [sets[1]]
    doc = packs.cards_document(sub, 4)
    again = packs.pack_from_files("en", packs.gzip_bytes(packs.canonical_json(doc)), sub.index_bytes(), DIM)
    assert again.indexed_ids() == sub.indexed_ids() and again.index_bytes() == sub.index_bytes()
    assert len(sub.index_bytes()) == 2 * DIM * 4


def test_occlusion_polygon_follows_the_card():
    p = F.occlusion_polygon(UPRIGHT, (0.0, 0.0, 0.5, 0.5))
    assert np.allclose(p, [[100, 50], [250, 50], [250, 260], [100, 260]])
    img = np.zeros((500, 500, 3), np.uint8)
    out = F.occlude(img, UPRIGHT, (0.0, 0.0, 0.5, 0.5))
    assert tuple(out[100, 150]) == F.OCCLUDER_BGR and tuple(out[400, 150]) == (0, 0, 0) and img.sum() == 0


def test_deterministic_zip(tmp_path):
    (tmp_path / "images").mkdir()
    (tmp_path / "images" / "a.png").write_bytes(b"a" * 100)
    (tmp_path / "b.json").write_text("{}")
    z = tmp_path / "fixtures.zip"
    first = F.deterministic_zip(tmp_path, z)
    z.unlink()
    assert F.deterministic_zip(tmp_path, z) == first  # reproducible, and the old zip is not packed into the new one
    import zipfile
    assert zipfile.ZipFile(z).namelist() == ["b.json", "images/a.png"] or zipfile.ZipFile(z).namelist() == ["images/a.png", "b.json"]
