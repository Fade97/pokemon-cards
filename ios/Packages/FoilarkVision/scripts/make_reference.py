# SPDX-License-Identifier: GPL-3.0-or-later
"""Reference embeddings for the FoilarkVision embedder test.

Builds the same deterministic synthetic images as `SyntheticImage.swift` (no card art), preprocesses them like
Android's `Embedder.embed` (OpenCV INTER_AREA resize to 224 x 224, RGB, / 255), runs the pack's embedder with the
LiteRT CPU interpreter (XNNPACK, like Android's CPU reference) and writes the L2-normalised vectors as JSON.

    uv venv .venv && uv pip install -p .venv ai-edge-litert==2.4.1 opencv-python-headless numpy
    .venv/Scripts/python make_reference.py <model.tflite> <model-id> \
        ../Tests/FoilarkVisionTests/Resources/reference-embeddings.json
"""

import hashlib
import json
import sys

import cv2
import numpy as np
from ai_edge_litert.interpreter import Interpreter

INPUT = 224
CASES = [("gradient-224", 224, 224), ("gradient-367x512", 367, 512)]


def synthetic_rgb(width: int, height: int) -> np.ndarray:
    """Mirror of SyntheticImage.rgb(width:height:): gradients plus xorshift32 noise, integer maths only."""
    out = np.zeros((height, width, 3), dtype=np.uint8)
    seed = 0x2545F491
    for y in range(height):
        for x in range(width):
            grads = (
                x * 255 // max(width - 1, 1),
                y * 255 // max(height - 1, 1),
                (x + y) * 255 // max(width + height - 2, 1),
            )
            for c in range(3):
                seed ^= (seed << 13) & 0xFFFFFFFF
                seed ^= seed >> 17
                seed ^= (seed << 5) & 0xFFFFFFFF
                noise = (seed >> 8) & 0xFF
                out[y, x, c] = (6 * grads[c] + 4 * noise) // 10
    return out


def preprocess(rgb: np.ndarray) -> np.ndarray:
    """Android: resize the BGR crop with INTER_AREA, convert to RGB, scale to [0, 1]. Resizing RGB is the same."""
    h, w = rgb.shape[:2]
    if (w, h) != (INPUT, INPUT):
        rgb = cv2.resize(rgb, (INPUT, INPUT), interpolation=cv2.INTER_AREA)
    return (rgb.astype(np.float32) / 255.0)[None, ...]


def main() -> None:
    model_path, model_id, out_path = sys.argv[1:4]
    with open(model_path, "rb") as f:
        sha256 = hashlib.sha256(f.read()).hexdigest()
    interpreter = Interpreter(model_path=model_path, num_threads=4)
    interpreter.allocate_tensors()
    inp = interpreter.get_input_details()[0]
    out = interpreter.get_output_details()[0]
    cases = []
    for name, w, h in CASES:
        x = preprocess(synthetic_rgb(w, h))
        interpreter.set_tensor(inp["index"], x)
        interpreter.invoke()
        e = interpreter.get_tensor(out["index"])[0].astype(np.float64)
        e /= np.linalg.norm(e)
        cases.append({"name": name, "width": w, "height": h, "embedding": [round(float(v), 7) for v in e]})
    doc = {
        "model": model_id,
        "modelSha256": sha256,
        "dim": int(out["shape"][-1]),
        "runtime": "ai-edge-litert 2.4.1 Interpreter, CPU (XNNPACK), 4 threads",
        "preprocess": "OpenCV INTER_AREA to 224x224 when needed, RGB, /255",
        "cases": cases,
    }
    with open(out_path, "w", encoding="utf-8", newline="\n") as f:
        json.dump(doc, f, indent=1)
        f.write("\n")


if __name__ == "__main__":
    main()
