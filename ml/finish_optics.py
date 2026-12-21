# SPDX-License-Identifier: GPL-3.0-or-later
"""Training-only approximation of a moving light source and dispersive foil on upright cards."""
from __future__ import annotations

import hashlib

import cv2
import numpy as np

# Interpolate light fields at quarter resolution and add reflected light in linear RGB.
_LEVELS = 4095
_SRGB = np.arange(256, dtype=np.float32) / 255
_DECODE = np.where(_SRGB <= .04045, _SRGB / 12.92, ((_SRGB + .055) / 1.055) ** 2.4)
_LINEAR = np.arange(_LEVELS + 1, dtype=np.float32) / _LEVELS
_ENCODE = np.rint(255 * np.where(_LINEAR <= .0031308, 12.92 * _LINEAR,
                                 1.055 * _LINEAR ** (1 / 2.4) - .055)).astype(np.uint8)


def tilt_trace(quads: np.ndarray) -> np.ndarray:
    """Relative perspective from opposite edges in TL, TR, BR, BL order. Not calibrated angles."""
    if quads.ndim != 3 or quads.shape[1:] != (4, 2) or not np.isfinite(quads).all():
        raise ValueError("Expected finite four-corner tracks")
    sides = np.linalg.norm(np.roll(quads, -1, axis=1) - quads, axis=2)
    if np.any(sides <= 0):
        raise ValueError("Collapsed card edge")
    dx, dy = np.log(sides[:, 1] / sides[:, 3]), np.log(sides[:, 2] / sides[:, 0])
    trace = np.column_stack((dx, dy))
    return np.clip(trace - np.median(trace, axis=0), -.12, .12)


def foil_mask(finish: str) -> np.ndarray:
    """Assume a conventional art window. Full-art layouts are a known limitation."""
    art = np.zeros((176, 126), np.float32)
    art[22:81, 12:114] = 1
    art = cv2.GaussianBlur(art, (0, 0), 2)
    if finish == "holo":
        return art
    if finish == "reverse":
        return 1 - art
    if finish == "normal":
        return np.zeros_like(art)
    raise ValueError(f"Unknown finish {finish}")


def light_fields(trace: np.ndarray, finish: str, seed: int):
    """Fixed lamp orientation and foil texture per burst. Move both with the measured tilt."""
    rng = np.random.default_rng(seed)
    y, x = np.indices((176, 126), dtype=np.float32)
    x, y = (x - 62.5) / 126, (y - 87.5) / 126
    angle = rng.uniform(0, 2 * np.pi)
    c, s = float(np.cos(angle)), float(np.sin(angle))
    across, along = x * c + y * s, y * c - x * s
    mask = foil_mask(finish)
    # Spatially fixed small variations in the orientation of the embossed grating.
    ripple = cv2.resize(rng.standard_normal((12, 9)).astype(np.float32), (126, 176)) * .035
    offset, width = rng.uniform(-.25, .25), rng.uniform(.07, .16)
    diffuse, specular = rng.uniform(.04, .13), rng.uniform(.08, .28)
    # Spread the blue, green and red reflection peaks along the grating axis.
    peaks = np.array([-.16, 0, .18], dtype=np.float32)
    for dx, dy in trace:
        u = across - float(offset + 7 * (dx * c + dy * s))
        v = along - float(7 * (dy * c - dx * s))
        glare = specular * np.exp(-.5 * ((u / width) ** 2 + (v / .44) ** 2))
        phase = .82 * u + .57 * v + ripple
        bands = np.exp(-.5 * ((phase[:, :, None] - peaks) / .105) ** 2)
        foil = (diffuse * mask)[:, :, None] * bands
        yield glare[:, :, None], foil


def illuminate(linear: np.ndarray, field: np.ndarray) -> np.ndarray:
    extra = cv2.resize(field, (504, 704), interpolation=cv2.INTER_LINEAR)
    if extra.ndim == 2:
        extra = extra[:, :, None]
    index = np.rint(_LEVELS * np.minimum(linear + extra, 1)).astype(np.uint16)
    return _ENCODE[index]


def optical_variants(crops: list[np.ndarray], quads: np.ndarray, finish: str):
    """Two lighting setups. A normal card can reflect a lamp but has no foil layer."""
    if len(crops) != len(quads):
        raise ValueError("One quadrilateral required per crop")
    trace = tilt_trace(quads)
    # Seed with geometry only. Lighting is independent of the finish annotation.
    seed = int.from_bytes(hashlib.sha256(quads.astype("<f4").tobytes()).digest()[:8], "little")
    linear = [cv2.LUT(crop, _DECODE) for crop in crops]
    for setup in range(2):
        fields = list(light_fields(trace, finish, seed + setup))
        for mode in ("glare", "foil", "both"):
            if mode == "foil" and finish == "normal":
                continue
            frames = []
            for image, (glare, foil) in zip(linear, fields, strict=True):
                field = glare if mode == "glare" else foil if mode == "foil" else glare + foil
                frames.append(illuminate(image, field))
            yield f"{mode}_{setup}", frames
