# SPDX-License-Identifier: GPL-3.0-or-later
"""Only synthetic local data. Exercise the exact Lab wire format and importer."""
import hashlib
import json

import pytest
from PIL import Image

import burst_sync as sync


def sample(root):
    folder = root / "20261220-120000-de-set-001"
    folder.mkdir()
    frames = []
    for i in range(8):
        frame, crop = sync.NAMES[1 + i * 2:3 + i * 2]
        Image.new("RGB", (100, 150)).save(folder / frame)
        Image.new("RGB", (504, 704)).save(folder / crop)
        frames.append(dict(frame=frame, crop=crop, width=100, height=150, quad=[[0, 0], [99, 0], [99, 149], [0, 149]],
                           similarity=0.8, atMs=i * 200))
    (folder / "burst.json").write_text(json.dumps(dict(format=1, id=folder.name, cardId="set-001", lang="de",
                                                        finish="holo", holder="bare", light="room", frames=frames)))
    return folder


def test_android_format(tmp_path):
    for i, name in enumerate(sync.NAMES):
        (tmp_path / name).write_text(str(i))
    assert hashlib.sha256(sync.encode(tmp_path)).hexdigest() == "1b54663a755bcbbd8de59aa131ec107d0991db23535963dc6a1080d31dabc2a5"


def test_replay_and_conflict(tmp_path):
    folder = sample(tmp_path)
    root = tmp_path / "inbox"
    root.mkdir()
    body = sync.encode(folder)
    for _ in range(2):
        sync.store(root, hashlib.sha256(body).hexdigest(), body)
    assert sync.encode(root / folder.name) == body
    (folder / "burst.json").write_text((folder / "burst.json").read_text().replace("holo", "normal"))
    changed = sync.encode(folder)
    with pytest.raises(ValueError, match="collision"):
        sync.store(root, hashlib.sha256(changed).hexdigest(), changed)
    assert sync.encode(root / folder.name) == body


def test_incomplete_bad_image_or_unsafe_paths_never_imported(tmp_path):
    folder = sample(tmp_path)
    root = tmp_path / "inbox"
    root.mkdir()
    body = sync.encode(folder)
    with pytest.raises(ValueError, match="hash"):
        sync.store(root, "0" * 64, body)
    for bad in (body[:-1], body + b"extra", body.replace(folder.name.encode(), b"../" + folder.name.encode()[3:]),
                body.replace(b"crop-00.jpg", b"../evil.jpg"), body.replace(b"\xff\xd8", b"xx")):
        with pytest.raises((ValueError, OSError)):
            sync.store(root, hashlib.sha256(bad).hexdigest(), bad)
    assert not list(root.iterdir())


def test_paging_and_incremental_pull(tmp_path, monkeypatch):
    folder = sample(tmp_path)
    root = tmp_path / "inbox"
    body = sync.encode(folder)
    digest = hashlib.sha256(body).hexdigest()
    calls = []

    def request(token, suffix, *, url):
        assert url == sync.URL
        calls.append(suffix)
        return {"": b'{"hashes": [], "cursor":"a+b"}',
                "?cursor=a%2Bb": json.dumps(dict(hashes=[digest], cursor=None)).encode(),
                "/" + digest: body}[suffix]

    monkeypatch.setattr(sync, "request", request)
    sync.pull(root, "fake")
    sync.pull(root, "fake")
    assert calls.count("/" + digest) == 1
    (root / folder.name / "crop-01.jpg").unlink()
    sync.pull(root, "fake")
    assert calls.count("/" + digest) == 2
    assert sync.encode(root / folder.name) == body
