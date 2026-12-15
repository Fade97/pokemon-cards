# SPDX-License-Identifier: GPL-3.0-or-later
"""Synthetic Lab bursts and card-disjoint finish evaluation."""
from __future__ import annotations

import hashlib
import json

import numpy as np
import pytest

import finish_features as ff
import train_finish as tf


def row(group, reverse=False, base="normal"):
    return dict(group=group, base=base, finish="reverse" if reverse else base, holder="binder",
                light="room", x=[float(reverse), 0., 0., 0.])


def test_frame_visibility_and_motion():
    still = np.full((704, 504, 3), 100, np.uint8)
    bright = still.copy()
    bright[361:570] = 180
    clipped = still.copy()
    clipped[100:312] = 255
    assert ff.features([still] * 5) == [0] * 4
    relative, body, art, chroma = ff.features([still] * 4 + [bright] + [clipped] * 3)
    assert relative == body > 0 and art == chroma == 0
    with pytest.raises(ff.SevereGlare):
        ff.features([still] * 4 + [clipped] * 4)
    with pytest.raises(ValueError, match="at least"):
        ff.features([still] * 4)
    with pytest.raises(ValueError, match="504"):
        ff.features([still[:100]] * 5)


def test_catalog_comparisons():
    assert ff.comparison(["reverse", "normal"], "normal") == "normal"
    assert ff.comparison(["holo", "reverse"], "reverse") == "holo"
    assert ff.comparison(["holo"], "holo") is None
    assert ff.comparison(["holo", "normal", "reverse"], "normal") is None
    with pytest.raises(ValueError, match="disagrees"):
        ff.comparison(["holo", "reverse"], "normal")


def test_no_reshoot_or_opposite_finish_in_training(monkeypatch):
    rows = [row(i, reverse) for i in range(3) for reverse in (False, True)] + [row(0)]
    folds = []
    original = tf.fit

    def trace(training):
        folds.append(training)
        return original(training)

    monkeypatch.setattr(tf, "fit", trace)
    report = tf.evaluate(rows, "normal")
    assert folds == [[r for r in rows if r["group"] != i] for i in range(3)]
    assert report["overall"]["correct"] == report["overall"]["n"] == 7
    assert report["covered_normals"] == dict(n=4, false_reverse=0, unsure=0)


def test_reshoots_do_not_change_weight():
    rows = [row(0), row(1), row(2, True)]
    rows[1]["x"][0] = .25
    a, b = tf.fit(rows), tf.fit(rows + [row(0)] * 8)
    np.testing.assert_allclose(a["coef"], b["coef"])
    assert a["intercept"] == pytest.approx(b["intercept"])


def test_model_round_trip_and_abstention():
    rows = [row(i, reverse, base) for base in ("normal", "holo") for i in range(3) for reverse in (False, True)]
    for r in rows:
        if r["base"] == "holo":
            r["x"][0] = 0.
    model, report = tf.train(dict(features=tf.FEATURES, rows=rows))
    parsed = json.loads(json.dumps(model, allow_nan=False))
    assert tf.score(parsed["models"]["normal"], row(1)["x"]) <= parsed["low"]
    assert tf.score(parsed["models"]["normal"], row(1, True)["x"]) >= parsed["high"]
    assert report["holo"]["overall"]["unsure"] == 6
    assert report["holo"]["holder"]["binder"]["matrix"]["holo"]["unsure"] == 3
    assert report["holo"]["light"]["room"]["correct"] == 0


def test_reject_unsupported_folds_or_rows():
    with pytest.raises(ValueError, match="both classes"):
        tf.train(dict(features=tf.FEATURES, rows=[row(0), row(1), row(2, True)]))
    with pytest.raises(ValueError, match="Invalid comparison"):
        tf.train(dict(features=tf.FEATURES, rows=[dict(row(1), finish="holo")]))


def test_extraction_groups_languages_and_reshoots(tmp_path, monkeypatch):
    metadata = dict(cards=[dict(id="set-1", printings=["normal", "reverse"]),
                           dict(id="set-2", printings=["holo"])])
    for lang in ("de", "en"):
        (tmp_path / lang).mkdir()
        (tmp_path / lang / "metadata.json").write_text(json.dumps(metadata))
    bursts = [ff.Burst(str(i), tmp_path, card, lang, label, "binder", "room", False)
              for i, (card, lang, label) in enumerate([("set-1", "de", "normal"), ("set-1", "en", "normal"),
                                                       ("set-1", "de", "reverse"), ("set-2", "de", "holo")])]
    monkeypatch.setattr(ff, "features", lambda crops: [0.] * 4)
    doc = ff.extract(bursts, tmp_path)
    assert doc["excluded"] == {"other_printings": 1}
    assert [r["group"] for r in doc["rows"]] == [0, 0, 0]
    assert "set-1" not in json.dumps(doc)


def test_cli_records_input_hash_and_holder_counts(tmp_path, monkeypatch, capsys):
    rows = [row(i, reverse) for i in range(3) for reverse in (False, True)]
    source = tmp_path / "input.json"
    source.write_text(json.dumps(dict(features=tf.FEATURES, rows=rows)))
    out = tmp_path / "trained"
    monkeypatch.setattr("sys.argv", ["train_finish.py", str(source), "--out", str(out)])
    tf.main()
    model = json.loads((out / "model.json").read_text())
    report = json.loads((out / "evaluation.json").read_text())
    assert model["input_sha256"] == report["input_sha256"] == hashlib.sha256(source.read_bytes()).hexdigest()
    assert report["normal"]["holder"]["binder"]["correct"] == 6
    stdout = capsys.readouterr().out
    assert "binder" in stdout and "0.0% false reverse" in stdout
