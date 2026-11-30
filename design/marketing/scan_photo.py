"""Builds the photo of Foilark scanning a card (assets/scan-phone.png and its crops) from the generated scene
assets/source/scan-scene.png, whose phone screen is chroma green and whose card on the mat is flat magenta.

    python scan_photo.py                 # art-free card (assets/source/blank-card.png), phone says "Hold still"
    REAL_CARDS=1 python scan_photo.py    # a real card, phone shows it added; everything goes to local/

Real cards are Fabian's call for the tester flyers (2026-11-30, play-launch.md §3). The scans are TPC's artwork,
so they come from the TCGdex CDN (the app's image source, ADR 0009) or $FOILARK_REF, and every picture with them is
written to the gitignored local/ folder, never into the public repo. REAL_CARDS=1 also builds Sol's hero photo with
real cards (local/sol-card-photo.png).

Steps: card on the mat → camera preview → scan screen (scan-screen.mjs) → screen into the phone
(compose_screen.py) → crops for the flyers.
"""

import io
import os
import subprocess
import tempfile
import urllib.request
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter

import compose_screen

HERE = Path(__file__).resolve().parent
REAL = os.environ.get("REAL_CARDS") == "1"
OUT = HERE / "local" if REAL else HERE / "assets"
SRC = HERE / "local" if REAL else HERE / "assets/source"
REF = Path(os.environ.get("FOILARK_REF", Path.home() / "data/pokemon-cards-data/ref"))
SCENE_CARD = ("de", "sv03.5", "025")  # Pikachu, 151, German
STACK_CARD = ("de", "sv03.5", "006")  # Glurak-ex, 151, German
# Crops of the finished photo: the taped print on e-zettel and the phone on the council/sol join card.
CROPS = {"scan-photo.jpg": "photo", "scan-phone-crop.jpg": "phone"}


def rounded(im: Image.Image) -> Image.Image:
    im = im.convert("RGBA")
    w, h = im.size
    mask = Image.new("L", (w * 4, h * 4), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, w * 4 - 1, h * 4 - 1), radius=int(w * 4 * 0.045), fill=255)
    im.putalpha(mask.resize((w, h), Image.LANCZOS))
    return im


def real_card(lang: str, set_id: str, number: str) -> Image.Image:
    local = REF / lang / set_id / f"{number}.png"
    if local.exists():
        return rounded(Image.open(local))
    serie = set_id.rstrip("0123456789.") or set_id
    with urllib.request.urlopen(f"https://assets.tcgdex.net/{lang}/{serie}/{set_id}/{number}/high.png", timeout=30) as r:
        return rounded(Image.open(io.BytesIO(r.read())))


def face() -> Image.Image:
    return real_card(*SCENE_CARD) if REAL else rounded(Image.open(HERE / "assets/source/blank-card.png"))


def coeffs(dst, src) -> list:
    """PIL PERSPECTIVE coefficients mapping each output point in dst to the input point in src."""
    rows, rhs = [], []
    for (x, y), (u, v) in zip(dst, src):
        rows += [[x, y, 1, 0, 0, 0, -u * x, -u * y], [0, 0, 0, x, y, 1, -v * x, -v * y]]
        rhs += [u, v]
    return np.linalg.solve(np.array(rows, float), np.array(rhs, float)).tolist()


def place(base: Image.Image, card: Image.Image, quad) -> Image.Image:
    """Warp card onto quad (top-left, top-right, bottom-right, bottom-left) of base."""
    w, h = card.size
    warped = card.transform(base.size, Image.PERSPECTIVE, coeffs(quad, [(0, 0), (w, 0), (w, h), (0, h)]), Image.BICUBIC)
    out = base.convert("RGBA")
    out.alpha_composite(warped)
    return out.convert("RGB")


def magenta(rgb: np.ndarray) -> np.ndarray:
    r, g, b = (rgb[..., i].astype(np.float32) for i in range(3))
    return np.clip((np.minimum(r, b) - g - 60) / 80, 0, 1)


def hull(pts: np.ndarray) -> np.ndarray:
    """Convex hull (monotone chain), counter-clockwise."""
    pts = np.unique(pts, axis=0)
    pts = pts[np.lexsort((pts[:, 1], pts[:, 0]))]
    cross = lambda o, a, b: (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0])  # noqa: E731
    lower, upper = [], []
    for p in pts:
        while len(lower) >= 2 and cross(lower[-2], lower[-1], p) <= 0:
            lower.pop()
        lower.append(p)
    for p in pts[::-1]:
        while len(upper) >= 2 and cross(upper[-2], upper[-1], p) <= 0:
            upper.pop()
        upper.append(p)
    return np.array(lower[:-1] + upper[:-1], float)


def card_quad(mask: np.ndarray) -> np.ndarray:
    """The magenta card's four corners (top-left, top-right, bottom-right, bottom-left), a hair outside so the
    rounded corners are covered. A card lying in perspective can look square, so instead of a long axis this takes
    the largest quadrilateral on the hull."""
    ys, xs = np.nonzero(mask > 0.5)
    h = hull(np.stack([xs, ys], axis=1))
    h = h[np.linspace(0, len(h) - 1, min(len(h), 48)).astype(int)]
    n = len(h)
    idx = np.array([(a, b, c, d) for a in range(n) for b in range(a + 1, n) for c in range(b + 1, n)
                    for d in range(c + 1, n)])
    q = h[idx]  # (k, 4, 2), in hull order so the quad is simple
    x, y = q[..., 0], q[..., 1]
    area = 0.5 * np.abs((x * np.roll(y, -1, axis=1) - np.roll(x, -1, axis=1) * y).sum(axis=1))
    pts = q[np.argmax(area)]
    order = np.argsort(pts[:, 1])
    tl, tr = sorted(pts[order[:2]], key=lambda p: p[0])
    bl, br = sorted(pts[order[2:]], key=lambda p: p[0])
    quad = np.array([tl, tr, br, bl])
    centre = quad.mean(axis=0)
    return centre + (quad - centre) * 1.025


def shop_light(card: Image.Image) -> Image.Image:
    """Soft shop light: a little darker and softer, a faint sheen from the top left."""
    rgb, a = card.convert("RGB"), card.getchannel("A")
    rgb = ImageEnhance.Brightness(ImageEnhance.Contrast(rgb).enhance(0.92)).enhance(0.9).filter(ImageFilter.GaussianBlur(1.2))
    w, h = rgb.size
    yy, xx = np.mgrid[0:h, 0:w]
    sheen = np.clip(1 - ((xx / w) + (yy / h)) / 1.4, 0, 1) ** 2 * 38
    out = Image.fromarray(np.clip(np.asarray(rgb, float) + sheen[..., None], 0, 255).astype(np.uint8))
    out.putalpha(a)
    return out


def scene(src: Image.Image) -> Image.Image:
    """The scene with the card face on the mat; the magenta around it (if any) is gone with the warp."""
    rgb = np.asarray(src)
    quad = card_quad(magenta(rgb))
    out = place(src, shop_light(face()), quad.tolist())
    # Magenta the warp did not cover (anti-aliased edge, rounded corners) becomes the mat's dark edge shadow.
    arr = np.asarray(out, float)
    left = magenta(arr.astype(np.uint8))
    left = np.asarray(Image.fromarray((np.clip(left * 3, 0, 1) * 255).astype(np.uint8)).filter(ImageFilter.MaxFilter(5)), float) / 255
    # Only at the edge: the card's own pink or violet art stays.
    inner = Image.new("L", src.size, 0)
    centre = quad.mean(axis=0)
    ImageDraw.Draw(inner).polygon([tuple(p) for p in centre + (quad - centre) * 0.96], fill=255)
    left *= 1 - np.asarray(inner, float) / 255
    shade = np.array([28, 28, 31], float)
    arr = arr * (1 - left[..., None]) + shade * left[..., None]
    print("mat card corners", quad.round(1).tolist())
    return Image.fromarray(arr.clip(0, 255).astype(np.uint8))


def preview(src: Image.Image) -> None:
    """What the camera sees: the same card from above on the dark mat, slightly turned."""
    rng = np.random.default_rng(7)
    yy, xx = np.mgrid[0:1612, 0:1080]
    light = 1.15 - 0.35 * np.hypot((xx - 420) / 1080, (yy - 600) / 1612)  # brighter where the shop lamp is
    cloth = rng.normal(0, 9, (1612, 1080))
    base = np.array([34, 34, 38], float)
    mat = Image.fromarray(np.clip(base * light[..., None] + cloth[..., None], 0, 255).astype(np.uint8))
    mat = mat.filter(ImageFilter.GaussianBlur(1.6))
    shadow = Image.new("L", mat.size, 0)
    shadow.paste(Image.new("L", (700, 970), 130), (196, 380))
    mat = Image.composite(Image.new("RGB", mat.size, (0, 0, 0)), mat, shadow.filter(ImageFilter.GaussianBlur(20)))
    quad = [(208, 380), (892, 366), (906, 1322), (222, 1338)]
    place(mat, face().filter(ImageFilter.GaussianBlur(0.6)), quad).save(SRC / "scan-preview.png")
    face().resize((252, 347), Image.LANCZOS).save(SRC / "scan-thumb.png")


def crops(photo: Image.Image) -> None:
    """Crops around the phone (found by the screen) for the flyers."""
    q = compose_screen.corners(compose_screen.green_mask(np.asarray(Image.open(HERE / "assets/source/scan-scene.png").convert("RGB"))))
    x0, y0 = q[:, 0].min(), q[:, 1].min()
    x1, y1 = q[:, 0].max(), q[:, 1].max()
    w, h = x1 - x0, y1 - y0
    W, H = photo.size
    # The phone with a little room, and the phone plus the card on the mat.
    phone = (max(0, x0 - 0.45 * w), max(0, y0 - 0.06 * h), min(W, x1 + 0.4 * w), min(H, y1 + 0.08 * h))
    shot = (max(0, x0 - 1.3 * w), max(0, y0 - 0.15 * h), min(W, x1 + 0.75 * w), min(H, y1 + 0.85 * h))
    photo.crop(tuple(map(int, phone))).save(OUT / "scan-phone-crop.jpg", quality=90)
    photo.crop(tuple(map(int, shot))).save(OUT / "scan-photo.jpg", quality=90)


def sol_hero() -> None:
    """Sol's hero photo with real cards: the held card, the stack under it, the thumb back on top."""
    src = Image.open(HERE / "council/sol/card-photo.png").convert("RGB")
    lum = np.asarray(src.convert("L"), float)
    out = place(src, real_card(*STACK_CARD), [(374, 281), (752, 281), (752, 841), (374, 841)])
    out = place(out, real_card(*SCENE_CARD), [(703, 58), (1112, 187), (956, 769), (546, 641)])
    thumb = Image.new("L", src.size, 0)
    ImageDraw.Draw(thumb).polygon([(886, 705), (902, 676), (940, 664), (985, 668), (1012, 692), (1022, 745),
                                   (1000, 800), (905, 800)], fill=255)
    out = Image.composite(src, out, thumb.filter(ImageFilter.GaussianBlur(2)))
    arr = np.asarray(out, float) * (0.55 + 0.6 * lum[..., None] / 255)  # keep the photo's light and shadows
    Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8)).save(OUT / "sol-card-photo.png")


def main() -> None:
    OUT.mkdir(exist_ok=True)
    src = Image.open(HERE / "assets/source/scan-scene.png").convert("RGB")
    preview(src)
    subprocess.run(["node", str(HERE / "scan-screen.mjs")], check=True)
    with tempfile.TemporaryDirectory() as tmp:
        scene(src).save(Path(tmp) / "scene.png")  # the scene with the card on the mat, screen still green
        compose_screen.main(str(Path(tmp) / "scene.png"), str(OUT / "ui-screen-scan.png"), str(OUT / "scan-phone.png"))
    crops(Image.open(OUT / "scan-phone.png").convert("RGB"))
    if REAL:
        sol_hero()
    print("wrote", OUT.relative_to(HERE))


if __name__ == "__main__":
    main()
