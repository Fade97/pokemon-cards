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
TILT_IMAGES = ("angle-1.jpg", "angle-2.jpg", "angle-3.jpg")
FOILS = {"STANDARD", "HOLO", "REVERSE", "FULL", "UNKNOWN"}


def integer(value, low, high):
    return type(value) is int and low <= value <= high


def check(ok):
    if not ok:
        raise ValueError("Invalid grading record")


def validate_face(face, automatic=False, tilt=False):
    check(isinstance(face, dict) and set(face) == {"borders", "marks", "foil"})
    b = face["borders"]
    check(b is None or isinstance(b, list) and len(b) == 4 and all(integer(n, 1, 72 if tilt else 180) for n in b))
    check(face["foil"] in FOILS)
    marks = face["marks"]
    check(isinstance(marks, list) and len(marks) <= 128)
    for m in marks:
        check(isinstance(m, dict) and set(m) == {"type", "x", "y", "light", "verdict"})
        check(integer(m["x"], 0, 503 if tilt else 1259) and integer(m["y"], 0, 703 if tilt else 1759) and integer(m["light"], 0, 2))
        check(m["type"] in ("LINE", "SURFACE", "CORNER", "EDGE"))
        check(m["verdict"] in (("CHECK",) if automatic else ("LIGHT", "CLEAR", "SEVERE")))


def validate_reference(ref, tilt=False):
    check(isinstance(ref, dict) and set(ref) == {"front", "back", "grade", "sample"})
    check(isinstance(ref["sample"], str) and SAMPLE.fullmatch(ref["sample"]))
    check(ref["grade"] is None or type(ref["grade"]) in (int, float) and
          1 <= ref["grade"] <= 10 and (ref["grade"] * 2) % 1 == 0)
    if tilt:
        check(ref["back"] is None and ref["grade"] is None)
        validate_face(ref["front"], tilt=True)
        return
    for side in SIDES:
        validate_face(ref[side])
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
    for name in NAMES[1:]:
        with Image.open(folder / name) as image:
            check(image.format == "JPEG" and image.size == (1260, 1760) and image.mode == "RGB")
            image.load()
