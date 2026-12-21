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


def test_report_scenarios_are_separate_and_assume_light_marks(tmp_path):
    from grading_metrics import report_scenarios

    path = tmp_path / "grading-tag.json"
    assert report_scenarios(path) == []
    card = dict(cert="A1", name="Test", grade=9, front=[50, 50], back=[50, 55.5],
                widthIn=2.48, heightIn=3.46, marksFront=[], marksBack=[])
    wear = dict(card, cert="A2", marksFront=["corner"], marksBack=["edge", "line"])
    path.write_text(json.dumps([card, wear]))
    assert report_scenarios(path) == [
        dict(card, ceiling=9, low=7, high=9),
        dict(wear, ceiling=9, low=5, high=7),
    ]
    for bad in [[card, card], [dict(card, front=[50])], [dict(wear, grade=11)], [dict(wear, cert="../")]]:
        path.write_text(json.dumps(bad))
        with pytest.raises(ValueError):
            report_scenarios(path)


def test_report_scan_is_local_and_preview_preserves_original(tmp_path, monkeypatch):
    monkeypatch.setattr(web, "INBOX", tmp_path / "grading-inbox")
    folder = tmp_path / "grading-tag"
    folder.mkdir()
    scan = folder / "A1-front.jpg"
    Image.new("RGB", (480, 672), "blue").save(scan)
    original = scan.read_bytes()
    assert web.report_scan(scan.name) == scan
    preview = tmp_path / "small.jpg"
    preview.write_bytes(web.scan_preview(scan))
    with Image.open(preview) as image:
        assert image.size == (240, 336)
    assert scan.read_bytes() == original
    (folder / "A1-back.jpg").symlink_to(scan)
    for bad in ["A1-back.jpg", "A2-back.jpg", "../grading-tag/A1-front.jpg", "A1-front.jpg/"]:
        assert web.report_scan(bad) is None


def test_front_only_tilt_review(tmp_path, monkeypatch):
    from grading_metrics import summarize
    from grading_tilts import add

    monkeypatch.setattr(web, "INBOX", tmp_path / "grading-inbox")
    monkeypatch.setattr(web, "DB", tmp_path / "reviews.sqlite")
    web.init()
    source = tmp_path / "burst"
    source.mkdir()
    frames = [{"crop": f"crop-{i:02}.jpg"} for i in range(8)]
    burst = dict(id=source.name, createdAt="2026-10-01T10:00:00Z", device="test", holder="bare", frames=frames)
    (source / "burst.json").write_text(json.dumps(burst))
    indices = [5, 0, 3]
    for i in indices:
        Image.new("RGB", (504, 704), (i*30, 30, 80)).save(source / frames[i]["crop"])
    root = tmp_path / "grading-tilts"
    ident = add(root, source, indices, "Test", "A-1", "REVERSE")
    assert add(root, source, indices, "Test", "A-1", "REVERSE") == ident
    for i, name in zip(indices, data.TILT_IMAGES):
        assert (root / ident / name).read_bytes() == (source / frames[i]["crop"]).read_bytes()
    with sqlite3.connect(web.DB) as db:
        item = web.describe(ident, db)
        assert item["tilt"] and item["name"] == "Test" and "automatic" not in item
    mark = dict(x=503, y=703, light=2, type="CORNER", verdict="LIGHT")
    face = dict(borders=[21, 19, 20, 20], foil="REVERSE", marks=[mark])
    ref = dict(front=face, back=None, grade=None, sample="A-1")
    for bad in [dict(back=face), dict(grade=8), dict(front=dict(face, marks=[dict(mark, x=504)])),
                dict(front=dict(face, borders=[20, 73, 20, 20]))]:
        with pytest.raises(ValueError):
            web.save(ident, 0, ref | bad)
    with pytest.raises(ValueError):
        data.validate_reference(ref)
    photo = dict(inner=[[18, 19]] * 4, outer=[[-2, 1]] * 4, assisted=True)
    draft = dict(disabled=False, primary=2, photos=[photo] * 3)
    guides = root / ident / "guides.json"
    guides.write_text(json.dumps(draft))
    with sqlite3.connect(web.DB) as db:
        item = web.describe(ident, db)
        assert "draft" not in item  # No padded photos yet.
        context = root / ident / "context"
        context.mkdir()
        for name in data.TILT_IMAGES:
            Image.new("RGB", (568, 768)).save(context / name)
        item = web.describe(ident, db)
        assert item["draft"] == draft and not item["reviewed"] and item["reference"] is None
        assert "draft" not in web.describe(ident, db, False)
        for bad in [dict(primary=None), dict(primary=3), dict(photos=[photo, photo, dict(photo, assisted=False)])]:
            guides.write_text(json.dumps(draft | bad))
            assert "draft" not in web.describe(ident, db)
        guides.write_text(json.dumps(draft))
    saved = web.save(ident, 0, ref)
    assert saved["draft"] == draft and saved["revision"] == 1
    assert saved["reference"] == ref and saved["automatic"]["front"]["borders"] is None
    stats = summarize([saved])
    assert stats["tilts"] == dict(records=1, classified=1, correct=1)
    assert stats["records"] == stats["expected"] == 0 and not stats["devices"]


def test_perspective_review_uses_only_selected_crop(tmp_path, monkeypatch):
    monkeypatch.setattr(web, "INBOX", tmp_path)
    monkeypatch.setattr(web, "DB", tmp_path / "reviews.sqlite")
    web.init()
    ident = sample(tmp_path).name
    blank = dict(borders=None, foil="UNKNOWN", marks=[])
    straight = dict(inner=[[50, 50]] * 4, outer=[[0, 0]] * 4)
    angled = dict(inner=[[44.5, 50], [50, 52], [49, 51], [48, 47]], outer=[[4, -2], [1, 7], [5, 2], [-3, 5]])
    alignment = dict(primary=1, disabled=False, photos=[straight, angled, straight])
    face = dict(blank, borders=[47.25, 51, 50, 47.5], alignment=alignment)
    ref = dict(front=face, back=blank, sample="TEST", grade=None)
    assert web.save(ident, 0, ref)["reference"] == ref
    for bad in (dict(primary=0), dict(primary=3), dict(disabled=True), dict(photos=[angled]),
                dict(photos=[straight, angled, dict(straight, outer=[[181, 0]] * 4)])):
        with pytest.raises(ValueError):
            web.save(ident, 1, dict(ref, front=dict(face, alignment=alignment | bad)))
    with pytest.raises(ValueError):
        data.validate_face(face, automatic=True)
    for skip in (dict(primary=None), dict(disabled=True)):
        data.validate_face(dict(face, borders=None, alignment=alignment | skip))


def test_padded_grading_transport_and_mark_bounds(tmp_path, monkeypatch):
    folder = sample(tmp_path)
    manifest = folder / data.NAMES[0]
    doc = json.loads(manifest.read_bytes())
    doc["padding"] = data.GRADING_PAD
    manifest.write_text(json.dumps(doc))
    with pytest.raises(ValueError):
        data.validate(folder)
    for name in data.NAMES[1:]:
        Image.new("RGB", (1420, 1920), "blue").save(folder / name)
    root = tmp_path / "inbox"
    root.mkdir()
    package = sync.encode(folder, sync.GRADING)
    ident = sync.store(root, hashlib.sha256(package).hexdigest(), package, sync.GRADING)
    monkeypatch.setattr(web, "INBOX", root)
    monkeypatch.setattr(web, "DB", tmp_path / "test.sqlite")
    web.init()
    mark = dict(x=-80, y=1839, light=0, type="EDGE", verdict="CLEAR")
    face = dict(borders=None, foil="UNKNOWN", marks=[mark])
    ref = dict(front=face, back=face, sample="A-11", grade=None)
    assert web.save(ident, 0, ref)["padding"] == 80
    with pytest.raises(ValueError):
        data.validate_reference(ref)
    for bad in [dict(x=-81), dict(x=1340), dict(y=-81), dict(y=1840)]:
        with pytest.raises(ValueError):
            web.save(ident, 1, dict(ref, front=dict(face, marks=[mark | bad])))
    doc["padding"] = 81
    manifest.write_text(json.dumps(doc))
    with pytest.raises(ValueError):
        data.validate(folder)


def test_tilt_context_uses_real_pixels_and_requires_three_complete_views(tmp_path):
    from grading_tilts import add_context

    dest = tmp_path / "tilt"
    dest.mkdir()
    frames = []
    for i in range(3):
        name = f"frame-{i:02}.jpg"
        image = Image.new("RGB", (640, 800), "navy")
        ImageDraw.Draw(image).rectangle((68, 48, 571, 751), fill="red")
        image.save(tmp_path / name, quality=98)
        frames.append(dict(frame=name, width=640, height=800, quad=[[68, 48], [572, 48], [572, 752], [68, 752]]))
    indices = [1, 0, 2]
    clipped = dict(frames[-1], quad=[[4, 48], [508, 48], [508, 752], [4, 752]])
    add_context(dest, tmp_path, frames[:2] + [clipped], indices)
    assert not web.has_context(dest)
    add_context(dest, tmp_path, frames, indices)
    assert web.has_context(dest)
    for name in data.TILT_IMAGES:
        with Image.open(dest / "context" / name) as wide:
            assert wide.size == (568, 768)
            for point in [(16, 300), (550, 300), (290, 15), (290, 755)]:
                assert wide.getpixel(point)[2] > 100
            assert wide.getpixel((40, 40))[0] > 220
    (dest / "context" / data.TILT_IMAGES[1]).unlink()
    assert not web.has_context(dest)
