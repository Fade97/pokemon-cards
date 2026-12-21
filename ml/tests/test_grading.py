# SPDX-License-Identifier: GPL-3.0-or-later
"""Synthetic grading records only. No private captures or credentials required."""
import hashlib
import json
import sqlite3

import pytest
from PIL import Image, ImageDraw

import burst_sync as sync
import grading_data as data
import grading_server as web


def sample(root, ident="a" * 32):
    folder = root / ident
    folder.mkdir()
    face = dict(borders=[47, 53, 56, 44], marks=[], foil="UNKNOWN")
    doc = dict(format=1, kind="grading", id=ident, createdAt=1797868800000, device="test", app="test",
               sample="SYNTHETIC", automatic={"front": face, "back": face})
    (folder / data.NAMES[0]).write_text(json.dumps(doc))
    for i, name in enumerate(data.NAMES[1:]):
        image = Image.new("RGB", (1260, 1760), "orange")
        draw = ImageDraw.Draw(image)
        draw.rectangle((46, 55, 1206, 1715), fill=(40 + 10 * i, 75, 120))
        draw.line((250, 400, 420, 600), fill="white", width=4)
        image.save(folder / name, quality=97)
    return folder


def test_transport(tmp_path):
    folder = sample(tmp_path)
    root = tmp_path / "inbox"
    root.mkdir()
    package = sync.encode(folder, sync.GRADING)
    digest = hashlib.sha256(package).hexdigest()
    for _ in range(2):
        sync.store(root, digest, package, sync.GRADING)
    assert sync.encode(root / folder.name, sync.GRADING) == package
    for bad in [package + b"oops", package[:-10], package.replace(b"UNKNOWN", b"INVALID"),
                package.replace(folder.name.encode(), b"../" + b"x" * 29)]:
        with pytest.raises(ValueError):
            sync.store(root, hashlib.sha256(bad).hexdigest(), bad, sync.GRADING)
    Image.new("RGB", (50, 50)).save(folder / data.NAMES[1])
    with pytest.raises(ValueError):
        data.validate(folder)


def test_blind_then_versioned(tmp_path, monkeypatch):
    folder = sample(tmp_path)
    ident = folder.name
    original = sync.encode(folder, sync.GRADING)
    monkeypatch.setattr(web, "INBOX", tmp_path)
    monkeypatch.setattr(web, "DB", tmp_path / "test.sqlite")
    web.init()
    with sqlite3.connect(web.DB) as db:
        assert "automatic" not in web.describe(ident, db)
    face = dict(borders=None, foil="UNKNOWN", marks=[])
    ref = dict(front=face, back=face, sample="A-11", grade=8.5)
    assert "automatic" in web.save(ident, 0, ref)
    with pytest.raises(web.Conflict):
        web.save(ident, 0, ref)
    with pytest.raises(ValueError):
        web.save(ident, 1, dict(ref, grade=11))
    assert web.save(ident, 1, dict(ref, grade=10))["revision"] == 2
    assert sync.encode(folder, sync.GRADING) == original


@pytest.mark.parametrize("bad", [dict(x=1260), dict(y=-1), dict(type="OTHER"), dict(verdict="CHECK"), dict(light=3)])
def test_bad_marks(bad):
    mark = dict(x=1, y=2, light=0, type="LINE", verdict="CLEAR")
    with pytest.raises(ValueError):
        data.validate_face(dict(borders=None, foil="UNKNOWN", marks=[mark | bad]))


def test_calibration_groups_repeated_shots_and_checks_position():
    from grading_metrics import summarize
    defect = dict(x=250, y=450, light=0, type="LINE", verdict="LIGHT")
    truth = dict(borders=[50, 50, 50, 50], foil="HOLO", marks=[defect])
    auto = dict(borders=[53, 47, 50, 50], foil="HOLO", marks=[defect, defect, dict(defect, y=501)])
    rows = [dict(device="phone", reference=dict(sample=key, front=truth, back=truth),
                 automatic=dict(front=auto, back=auto)) for key in ["a", "a", "b", "c", "d", "e"]]
    assert summarize(rows[:-1])["devices"]["phone"]["frontX"]["correction"] is None
    stats = summarize(rows)
    assert stats["matched"] == 12 and stats["proposed"] == 36
    assert stats["devices"]["phone"]["frontX"] == dict(cards=5, correction=-3, mae=3, heldOut=0)
