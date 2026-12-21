# SPDX-License-Identifier: GPL-3.0-or-later
"""Shared validation for private grading captures and independent annotations."""
import json
import re
from pathlib import Path

from PIL import Image

ID = re.compile("[0-9a-f]{32}")
SAMPLE = re.compile("[A-Za-z0-9_-]{1,36}")
SIDES = ("front", "back")
LIGHTS = ("diffuse", "left", "right")
NAMES = ["grading.json"] + [f"{side}-{light}.jpg" for side in SIDES for light in LIGHTS]
GRADING_PAD = 80
TILT_PAD = 32
TILT_IMAGES = ("angle-1.jpg", "angle-2.jpg", "angle-3.jpg")
FOILS = {"STANDARD", "HOLO", "REVERSE", "FULL", "UNKNOWN"}


def integer(value, low, high):
    return type(value) is int and low <= value <= high


def check(ok):
    if not ok:
        raise ValueError("Invalid grading record")


def validate_guides(alignment, limit):
    check(isinstance(alignment, dict) and set(alignment) == {"disabled", "primary", "photos"})
    primary, photos = alignment["primary"], alignment["photos"]
    check(type(alignment["disabled"]) is bool and (primary is None or integer(primary, 0, 2)))
    check(isinstance(photos, list) and len(photos) == 3)
    for photo in photos:
        check(isinstance(photo, dict) and set(photo) in ({"inner", "outer"}, {"inner", "outer", "assisted"}))
        check(type(photo.get("assisted", False)) is bool)
        for layer, low in (("inner", 1), ("outer", -limit)):
            edges = photo[layer]
            check(isinstance(edges, list) and len(edges) == 4)
            for pair in edges:
                check(isinstance(pair, list) and len(pair) == 2)
                check(all(type(n) in (float, int) and low <= n <= limit for n in pair))


def validate_alignment(alignment, borders, limit):
    validate_guides(alignment, limit)
    primary, photos = alignment["primary"], alignment["photos"]
    if alignment["disabled"] or primary is None:
        check(borders is None)
    else:
        check(isinstance(borders, list) and len(borders) == 4)
        for width, pair in zip(borders, photos[primary]["inner"]):
            check(type(width) in (float, int) and width == sum(pair) / 2)


def validate_face(face, automatic=False, tilt=False, padding=0):
    check(isinstance(face, dict))
    keys = {"borders", "marks", "foil"}
    limit = 72 if tilt else 180
    b = face["borders"]
    if not automatic and "alignment" in face:
        check(set(face) == keys | {"alignment"})
        validate_alignment(face["alignment"], b, limit)
    else:
        check(set(face) == keys)
        check(b is None or isinstance(b, list) and len(b) == 4 and all(integer(n, 1, limit) for n in b))
    check(face["foil"] in FOILS)
    marks = face["marks"]
    check(isinstance(marks, list) and len(marks) <= 128)
    width, height = (504, 704) if tilt else (1260, 1760)
    for m in marks:
        check(isinstance(m, dict) and set(m) == {"type", "x", "y", "light", "verdict"})
        check(integer(m["x"], -padding, width + padding - 1) and integer(m["y"], -padding, height + padding - 1))
        check(integer(m["light"], 0, 2))
        check(m["type"] in ("LINE", "SURFACE", "CORNER", "EDGE"))
        check(m["verdict"] in (("CHECK",) if automatic else ("LIGHT", "CLEAR", "SEVERE")))


def validate_reference(ref, tilt=False, padding=0):
    check(isinstance(ref, dict) and set(ref) == {"front", "back", "grade", "sample"})
    check(isinstance(ref["sample"], str) and SAMPLE.fullmatch(ref["sample"]))
    check(ref["grade"] is None or type(ref["grade"]) in (int, float) and
          1 <= ref["grade"] <= 10 and (ref["grade"] * 2) % 1 == 0)
    if tilt:
        check(ref["back"] is None and ref["grade"] is None)
        validate_face(ref["front"], tilt=True, padding=padding)
        return
    for side in SIDES:
        validate_face(ref[side], padding=padding)
    check(ref["back"]["foil"] == "UNKNOWN")


def validate(folder: Path):
    doc = json.loads((folder / NAMES[0]).read_bytes())
    check(doc["format"] == 1 and doc["kind"] == "grading" and doc["id"] == folder.name)
    check(ID.fullmatch(folder.name) and SAMPLE.fullmatch(doc["sample"]))
    check(integer(doc["createdAt"], 1, 9999999999999))
    for k in ("device", "app"):
        check(isinstance(doc[k], str) and 0 < len(doc[k]) <= 160)
    for side in SIDES:
        validate_face(doc["automatic"][side], automatic=True)
    check("reference" not in doc)
    padding = doc.get("padding", 0)
    check(type(padding) is int and padding in (0, GRADING_PAD))
    for name in NAMES[1:]:
        with Image.open(folder / name) as image:
            check(image.format == "JPEG" and image.size == (1260 + 2 * padding, 1760 + 2 * padding) and image.mode == "RGB")
            image.load()
