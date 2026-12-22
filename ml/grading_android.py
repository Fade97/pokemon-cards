# SPDX-License-Identifier: GPL-3.0-or-later
"""Fit an aggregate centering profile with the compiled Android Develop detector."""
import argparse
import json
import os
import subprocess
import tomllib
from pathlib import Path

from grading_data import SIDES
from grading_metrics import report_scenarios
from grading_scans import calibrate_face, read_scan

ANDROID = Path(__file__).resolve().parents[1] / "android"


def detector():
    classes = ANDROID / "app/build/intermediates/built_in_kotlinc/develop/compileDevelopKotlin/classes"
    kotlin = tomllib.loads((ANDROID / "gradle/libs.versions.toml").read_text())["versions"]["kotlin"]
    home = Path(os.environ.get("GRADLE_USER_HOME", Path.home() / ".gradle"))
    lib = home / "caches/modules-2/files-2.1/org.jetbrains.kotlin/kotlin-stdlib" / kotlin
    jar = next(lib.glob(f"*/kotlin-stdlib-{kotlin}.jar"), None)
    if jar is None or not classes.is_dir():
        raise ValueError("Run :app:compileDevelopKotlin before measuring")
    return ["java", "-cp", os.pathsep.join(map(str, (classes, jar))), str(Path(__file__).parent / "grading/Measure.java")]


def measure(root):
    reports = report_scenarios(root / "grading-tag.json")
    records = {}
    with subprocess.Popen(detector(), stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        for report in reports:
            cert = report["cert"]
            row = records[cert] = {}
            for side in SIDES:
                image = read_scan(root / "grading-tag" / f"{cert}-{side}.jpg")
                raw = [None, None]
                if image is not None:
                    process.stdin.write(image.tobytes())
                    process.stdin.flush()
                    widths = json.loads(process.stdout.readline())
                    if widths:
                        left, right, top, bottom = widths
                        raw = [100 * left / (left + right), 100 * top / (top + bottom)]
                row[side] = dict(raw=raw, reference=report[side])
    if process.returncode:
        raise RuntimeError("Android detector failed")
    return records


def profile(records, revision):
    if not 5 <= len(records) <= 1_000_000 or not 1 <= revision <= 2**53 - 1:
        raise ValueError("Invalid card count or revision")
    stats = {side: calibrate_face(records, side) for side in SIDES}
    if any(row["cards"] < 5 for row in stats.values()):
        raise ValueError("Need five measured cards per side")
    return dict(format=1, revision=revision, cards=len(records), **{s: stats[s]["scale"] for s in SIDES}), stats


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--revision", required=True, type=int)
    args = parser.parse_args()
    result, summary = profile(measure(args.root), args.revision)
    print(json.dumps(summary, indent=2))
    output = args.root / "android-centering-v1.json"
    output.with_suffix(".tmp").write_text(json.dumps(result, allow_nan=False) + "\n")
    output.with_suffix(".tmp").replace(output)
