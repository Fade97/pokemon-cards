# SPDX-License-Identifier: GPL-3.0-or-later
"""Golden fixtures for the iOS recognition code (docs/ios/BUILD-PLAN.md, section 2 "Parity gate", task 0.7).

Takes the photos of `app_parity.py` (synthetic phone photos of reference cards, PNG so every decoder sees the same
pixels), runs the app's classic-CV pipeline (detect -> rectify -> embed with the pack's .tflite on the CPU -> kNN with
the 180° check) and writes what the Swift code (OpenCV + LiteRT on the simulator) has to reproduce:

  <out>/images/NN-<category>.png   fixture photos (derived from card art: NEVER committed, DESIGN.md "Open data")
  <out>/expected.json              per image: quad, crop size + SHA-256 + 16x16 thumbnail, embedding, top-5, number
  <out>/test-index.bin             a SMALL index in the real pack format (docs/packs.md `index-<v>.bin`)
  <out>/test-cards.json(.gz)       the matching `cards-<v>.json` (same schema as a pack's card file)
  <out>/models/*.tflite            the pack's embedder and corner detector (the exact files, SHA-256 in expected.json)
  <out>/fixtures.zip               everything above, deterministic; its SHA-256 is printed and written next to it

Categories: normal, tilted, rot180 (the photo turned by 180°), lowlight (darkened + noise), number (the printed
collector number decides between look-alikes) and fallback (no card found: centred fallback box). The test index
holds the fixture cards, their nearest neighbours in the real pack (reprints, same Pokémon) and random distractors.

  CARDINDEX_DATA=~/data/pokemon-cards-data nice -n 10 .venv-lite/bin/python ml/ios_fixtures.py

Needs numpy, opencv and ai-edge-litert (no torch). `tesseract` on the PATH is used, if present, to check that the
number strip of the "number" fixtures is legible; the iOS app reads it with Vision.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import shutil
import subprocess
import zipfile
from pathlib import Path

import cv2
import numpy as np

import packs
from app_assets import Embedder, to_input
from common import CARD_H, CARD_W, DATA_DIR, number_key
from detect import LearnedDetector, center_crop_fallback, detect, detect_app, rectify

FORMAT_VERSION = 1
THUMB = 16
TOL_QUAD_PX = 2.0
TOL_COSINE = 0.995
NUM_BOX = (0.0, 0.905, 0.50, 0.99)  # pipeline.py: collector number strip of a rectified card
NUM_RE = re.compile(r"(\d{1,3})\s*[/|\\]\s*(\d{2,3})")
CATEGORY_COUNTS = {"normal": 5, "tilted": 5, "rot180": 3, "lowlight": 3, "number": 3, "fallback": 1}
ZIP_DATE = (2026, 1, 1, 0, 0, 0)


# ---------------------------------------------------------------- pure helpers
def rotation_deg(quad) -> float:
    """In-plane angle of the top edge (TL -> TR) in degrees, image y down; 0 = upright."""
    q = np.asarray(quad, float)
    e = q[1] - q[0]
    return math.degrees(math.atan2(e[1], e[0]))


def skew(quad) -> float:
    """Perspective: the larger ratio of opposite sides (1.0 = a parallelogram)."""
    q = np.asarray(quad, float)
    n = np.linalg.norm
    w1, w2, h1, h2 = n(q[1] - q[0]), n(q[2] - q[3]), n(q[3] - q[0]), n(q[2] - q[1])
    return float(max(max(w1, w2) / min(w1, w2), max(h1, h2) / min(h1, h2)))


def rotate180_quad(quad, width: int, height: int) -> list:
    """Corner coordinates after cv2.rotate(img, ROTATE_180) (pixel i -> size - 1 - i), same corner order."""
    return [[width - 1 - x, height - 1 - y] for x, y in np.asarray(quad, float).tolist()]


def darken(img: np.ndarray, seed: int, gain: float = 0.45, gamma: float = 1.3, sigma: float = 3.0) -> np.ndarray:
    """A deterministic low-light version: gamma + gain, then Gaussian sensor noise from a seeded legacy stream."""
    x = 255.0 * gain * (img.astype(np.float32) / 255.0) ** gamma
    x += np.random.RandomState(seed).normal(0.0, sigma, img.shape).astype(np.float32)
    return np.clip(np.rint(x), 0, 255).astype(np.uint8)


OCCLUSIONS = ((0.06, 0.10, 0.94, 0.52), (0.06, 0.10, 0.94, 0.62), (0.0, 0.08, 1.0, 0.70))
OCCLUDER_BGR = (95, 130, 190)  # a flat skin tone: a thumb over the artwork


def occlusion_polygon(quad, box: tuple[float, float, float, float]) -> np.ndarray:
    """Image-plane polygon of `box` (x0, y0, x1, y1 as fractions of the card, card TL = 0,0) for a card whose corners
    TL, TR, BR, BL are `quad`; follows the card's perspective."""
    unit = np.float32([[0, 0], [1, 0], [1, 1], [0, 1]])
    m = cv2.getPerspectiveTransform(unit, np.asarray(quad, np.float32))
    x0, y0, x1, y1 = box
    pts = np.float32([[x0, y0], [x1, y0], [x1, y1], [x0, y1]]).reshape(-1, 1, 2)
    return cv2.perspectiveTransform(pts, m).reshape(4, 2)


def occlude(img: np.ndarray, quad, box) -> np.ndarray:
    """The photo with a flat patch over the card's artwork. Name strip and collector number stay visible, so the
    embedding drifts to look-alikes while the printed number still names the card."""
    out = img.copy()
    cv2.fillConvexPoly(out, np.rint(occlusion_polygon(quad, box)).astype(np.int32), OCCLUDER_BGR)
    return out


def thumbnail(crop: np.ndarray, size: int = THUMB) -> list[int]:
    """Grayscale size x size thumbnail (INTER_AREA) of a BGR crop, row-major ints 0..255."""
    g = cv2.cvtColor(crop, cv2.COLOR_BGR2GRAY)
    return cv2.resize(g, (size, size), interpolation=cv2.INTER_AREA).astype(int).ravel().tolist()


def printed_number(card: dict) -> dict | None:
    """What is printed bottom-left: "006/165". None for cards without a numeric number or printed total."""
    local, total = card.get("localId") or "", (card.get("_official") or None)
    if not local.isdigit() or not total:
        return None
    return {"text": f"{int(local):03d}/{int(total):03d}", "number": number_key(local), "total": str(int(total))}


def rerank(order: list[int], cards: list[dict], number: dict | None) -> list[int]:
    """`rerank_one` of pipeline.py / `rerank` of CollectorNumberReading.kt: number+total match first, then number."""
    if number is None:
        return list(order)

    def tier(i: int) -> int:
        p = printed_number(cards[i])
        if p is None or p["number"] != number["number"]:
            return 0
        return 2 if p["total"] == number["total"] else 1

    return sorted(order, key=lambda i: -tier(i))


def number_pressure(order: list[int], sims: np.ndarray, cards: list[dict], truth: int) -> float:
    """How hard the embedding alone pulls to a wrong card whose number differs from the truth's: best similarity of
    such a competitor in `order` minus the truth's. Positive = the number has to rescue it. -inf = no competitor."""
    t = printed_number(cards[truth])
    best = -math.inf
    for i in order:
        if i == truth:
            continue
        p = printed_number(cards[i])
        if t is not None and p is not None and (p["number"], p["total"]) == (t["number"], t["total"]):
            continue  # same number: the number cannot tell them apart
        best = max(best, float(sims[i] - sims[truth]))
    return best


def choose_distractors(n_rows: int, must: set[int], count: int, seed: int) -> list[int]:
    """Sorted row indices of the test index: `must` plus `count` random other rows (seeded, deterministic)."""
    rest = np.array([i for i in range(n_rows) if i not in must])
    pick = np.random.RandomState(seed).permutation(rest)[:count] if len(rest) else rest
    return sorted(must | {int(i) for i in pick})


def build_test_pack(full: packs.Pack, ids: set[str]) -> packs.Pack:
    """The sub-pack of the cards `ids` (their rows and the sets they belong to), in canonical order."""
    cards = [c for c in full.cards if c["id"] in ids]
    set_ids = {c["setId"] for c in cards}
    return packs.make_pack(full.lang, [s for s in full.sets if s["id"] in set_ids], cards,
                           {i: full.rows[i] for i in ids if i in full.rows}, full.dim)


def deterministic_zip(root: Path, out: Path) -> str:
    """Zip all files below `root` (sorted, fixed timestamps) except `out`; returns the SHA-256 of the zip."""
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for p in sorted(root.rglob("*")):
            if p.is_file() and p != out and p.suffix != ".sha256":
                info = zipfile.ZipInfo(p.relative_to(root).as_posix(), ZIP_DATE)
                info.compress_type = zipfile.ZIP_DEFLATED
                info.external_attr = 0o644 << 16
                z.writestr(info, p.read_bytes(), compresslevel=9)
    return hashlib.sha256(out.read_bytes()).hexdigest()


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


# ---------------------------------------------------------------- pipeline
class Runner:
    """detect -> rectify -> embed (both orientations) -> kNN, exactly as app_parity.py / RecognitionEngine.kt."""

    def __init__(self, embedder: Embedder):
        self.emb = embedder

    def run(self, img: np.ndarray, index: np.ndarray) -> dict:
        quad, score = detect(img)
        found = quad is not None
        if not found:
            quad = center_crop_fallback(img)
        quad = np.asarray(quad, np.float32)
        crop = rectify(img, quad)
        rot = cv2.rotate(crop, cv2.ROTATE_180)
        e0, e1 = self.emb(to_input(crop)), self.emb(to_input(rot))
        s0, s1 = index @ e0, index @ e1
        flip = int(s1.max() > s0.max())
        if flip:  # same corner order as the app (Quad.roll(2))
            quad = np.roll(quad, 2, 0)
        s = s1 if flip else s0
        return {"found": found, "quad": quad, "score": float(score), "flip": flip, "crop": rot if flip else crop,
                "emb": e1 if flip else e0, "sims": s, "order": np.argsort(-s)[:5], "best": [float(s0.max()), float(s1.max())]}


def number_strip(img: np.ndarray, quad: np.ndarray) -> np.ndarray:
    big = rectify(img, quad, (630, 880))
    h, w = big.shape[:2]
    x0, y0, x1, y1 = NUM_BOX
    return cv2.resize(big[int(y0 * h):int(y1 * h), int(x0 * w):int(x1 * w)], None, fx=2, fy=2, interpolation=cv2.INTER_CUBIC)


def tesseract_number(strip: np.ndarray) -> dict | None:
    """Best-effort check with the tesseract CLI (None when unavailable or unreadable)."""
    if not shutil.which("tesseract"):
        return None
    _, png = cv2.imencode(".png", cv2.cvtColor(strip, cv2.COLOR_BGR2GRAY))
    for psm in ("7", "6", "11"):  # single line, block, sparse text
        r = subprocess.run(["tesseract", "stdin", "stdout", "--psm", psm], input=png.tobytes(),
                           capture_output=True, timeout=60)
        m = NUM_RE.search(r.stdout.decode("utf-8", "replace"))
        if m:
            return {"number": number_key(m.group(1)), "total": m.group(2).lstrip("0") or "0"}
    return None


def features(img: np.ndarray, truth_quad) -> dict:
    q = np.asarray(truth_quad, float)
    m = np.zeros(img.shape[:2], np.uint8)
    cv2.fillConvexPoly(m, q.astype(np.int32), 1)
    gray = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    return {"angle": rotation_deg(q), "skew": skew(q), "brightness": float(gray[m > 0].mean())}


# ---------------------------------------------------------------- main
def pick(pool: list[dict], n: int, used: set[str], key, ok=lambda c: True) -> list[dict]:
    """First n candidates by `key` (ascending) with a card id not used yet."""
    out = []
    for c in sorted(pool, key=key):
        if len(out) == n:
            break
        if c["truth"] in used or not ok(c):
            continue
        used.add(c["truth"])
        out.append(c)
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--lang", default="en")
    ap.add_argument("--parity", type=Path, default=DATA_DIR / "app-parity", help="output of app_parity.py")
    ap.add_argument("--packs", type=Path, default=DATA_DIR / "packs-out", help="published packs (catalog.json, <lang>/...)")
    ap.add_argument("--out", type=Path, default=DATA_DIR / "ios-fixtures")
    ap.add_argument("--distractors", type=int, default=300, help="random extra cards in the test index")
    ap.add_argument("--neighbours", type=int, default=5, help="nearest real-pack neighbours of every fixture to add")
    ap.add_argument("--seed", type=int, default=20261213)
    ap.add_argument("--threads", type=int, default=2)
    args = ap.parse_args()
    cv2.setNumThreads(args.threads)

    # ---- the published pack and its model, verified against the catalog
    catalog = json.loads((args.packs / "catalog.json").read_text(encoding="utf-8"))
    entry = catalog["packs"][args.lang]
    model = catalog["models"][entry["model"]]
    emb_path, cor_path = args.packs / model["embedder"]["path"], args.packs / model["corners"]["path"]
    for path, e in ((emb_path, model["embedder"]), (cor_path, model["corners"])):
        assert sha256_file(path) == e["sha256"], f"{path} does not match the catalog"
    dim = model["dim"]
    cards_gz = (args.packs / entry["files"]["cards"]["path"]).read_bytes()
    index_bin = (args.packs / entry["files"]["index"]["path"]).read_bytes()
    assert packs.sha256_bytes(index_bin) == entry["indexSha256"]
    full = packs.pack_from_files(args.lang, cards_gz, index_bin, dim)
    ids = full.indexed_ids()
    assert packs.keys_sha256(ids) == entry["keysSha256"]
    row_of = {c: n for n, c in enumerate(ids)}
    full_index = np.frombuffer(index_bin, dtype="<f4").reshape(len(ids), dim)
    by_id = {c["id"]: c for c in full.cards}
    sets_by_id = {s["id"]: s for s in full.sets}
    cards = [{**by_id[i], "_official": (sets_by_id[by_id[i]["setId"]].get("official"))} for i in ids]
    print(f"{args.lang} pack v{entry['version']}: {len(ids)} indexed cards, model {entry['model']}")

    emb = Embedder(emb_path, threads=args.threads)
    runner = Runner(emb)
    learned = LearnedDetector(cor_path, threads=args.threads)

    # ---- candidates: parity photos of cards in this pack
    rows = json.loads((args.parity / "expected.json").read_text(encoding="utf-8"))
    cand = []
    for r in rows:
        lang, cid = r["truth"].split("/", 1)
        if lang != args.lang or cid not in row_of:
            continue
        img = cv2.imread(str(args.parity / r["file"]))
        res = runner.run(img, full_index)
        cand.append({"src": r["file"], "truth": cid, "truthQuad": r["truthQuad"], "img": img, "res": res,
                     "ok": res["found"] and ids[res["order"][0]] == cid, **features(img, r["truthQuad"])})
    print(f"{len(cand)} candidate photos, {sum(c['ok'] for c in cand)} found + top-1 right against the full pack")

    used: set[str] = set()
    chosen: list[dict] = []

    def add(category: str, items: list[dict], transform=None):
        for c in items:
            chosen.append({**c, "category": category, "transform": transform})

    good = [c for c in cand if c["ok"]]
    # tilted: strongest perspective + in-plane angle among photos the pipeline still gets right
    add("tilted", pick(good, CATEGORY_COUNTS["tilted"], used, lambda c: -(c["skew"] - 1 + abs(c["angle"]) / 90)))
    # number: a patch over the artwork (a thumb) pulls the embedding to a look-alike with another number; the
    # strip stays legible, so the printed number has to put the right card back on top
    numbers = []
    for c in sorted(good, key=lambda c: -number_pressure(list(np.argsort(-c["res"]["sims"])[:10]), c["res"]["sims"],
                                                          cards, row_of[c["truth"]])):
        if len(numbers) == CATEGORY_COUNTS["number"]:
            break
        t = row_of[c["truth"]]
        want = printed_number(cards[t])
        if c["truth"] in used or want is None:
            continue
        for box in OCCLUSIONS:
            img = occlude(c["img"], c["truthQuad"], box)
            res = runner.run(img, full_index)
            ocr = tesseract_number(number_strip(img, res["quad"]))
            order = [int(i) for i in res["order"]]
            fixed = rerank(order, cards, want)
            if (res["found"] and order[0] != t and t in order and fixed[0] == t
                    and (ocr is not None and (ocr["number"], ocr["total"]) == (want["number"], want["total"])
                         or not shutil.which("tesseract"))):
                used.add(c["truth"])
                numbers.append({**c, "img": img, "res": res, "ocr": ocr, "transform": f"occlude{list(box)}"})
                break
    for c in numbers:
        add("number", [c], c["transform"])
    # fallback: the detector finds nothing, the centred fallback box is used (a lang-independent case)
    fb = [c for c in cand if not c["res"]["found"]]
    add("fallback", pick(fb, CATEGORY_COUNTS["fallback"], used, lambda c: c["src"]))
    # normal / rot180 / lowlight: upright, well-lit, clear margin; rot180 and lowlight are derived transforms
    clear = sorted((c for c in good if abs(c["angle"]) < 6 and c["skew"] < 1.1 and c["brightness"] > 110),
                   key=lambda c: c["res"]["sims"][c["res"]["order"][0]] - c["res"]["sims"][c["res"]["order"][1]],
                   reverse=True)
    add("normal", pick(clear, CATEGORY_COUNTS["normal"], used, lambda c: 0))
    for cat, tr in (("rot180", "rotate180"), ("lowlight", "darken")):
        derived = []
        for c in clear:
            if len(derived) == CATEGORY_COUNTS[cat]:
                break
            if c["truth"] in used:
                continue
            img = cv2.rotate(c["img"], cv2.ROTATE_180) if tr == "rotate180" else darken(c["img"], args.seed + len(chosen))
            res = runner.run(img, full_index)
            if not (res["found"] and ids[res["order"][0]] == c["truth"]):
                continue
            used.add(c["truth"])
            h, w = img.shape[:2]
            tq = rotate180_quad(c["truthQuad"], w, h) if tr == "rotate180" else c["truthQuad"]
            derived.append({**c, "img": img, "res": res, "truthQuad": tq, **features(img, tq)})
        add(cat, derived, tr)
    for cat, n in CATEGORY_COUNTS.items():
        got = sum(c["category"] == cat for c in chosen)
        if got < n:
            print(f"WARNING: only {got} of {n} '{cat}' fixtures")

    # ---- the small test index: fixture cards + nearest real neighbours + random distractors
    must = {row_of[c["truth"]] for c in chosen}
    for c in chosen:
        s = c["res"]["sims"]
        must |= {int(i) for i in np.argsort(-s)[:args.neighbours + 1]}
        must |= {int(i) for i in np.argsort(-(full_index @ full_index[row_of[c["truth"]]]))[:args.neighbours + 1]}
    pick_rows = choose_distractors(len(ids), must, args.distractors, args.seed)
    sub = build_test_pack(full, {ids[i] for i in pick_rows})
    sub_ids = sub.indexed_ids()
    sub_index = np.frombuffer(sub.index_bytes(), dtype="<f4").reshape(len(sub_ids), dim)
    sub_cards = [{**by_id[i], "_official": sets_by_id[by_id[i]["setId"]].get("official")} for i in sub_ids]
    print(f"test index: {len(sub_ids)} cards ({len(must)} fixture-related + {len(sub_ids) - len(must)} random)")

    # ---- write the bundle
    out = args.out
    if out.exists():
        shutil.rmtree(out)
    (out / "images").mkdir(parents=True)
    (out / "models").mkdir()
    shutil.copyfile(emb_path, out / "models" / emb_path.name)
    shutil.copyfile(cor_path, out / "models" / cor_path.name)
    (out / "test-index.bin").write_bytes(sub.index_bytes())
    doc = packs.cards_document(sub, entry["version"])
    (out / "test-cards.json").write_bytes(packs.canonical_json(doc))
    (out / "test-cards.json.gz").write_bytes(packs.gzip_bytes(packs.canonical_json(doc)))

    fixtures = []
    rng = np.random.RandomState(args.seed)
    jitter_cos, jitter_thumb = [], []
    for n, c in enumerate(chosen, 1):
        img = c["img"]
        name = f"{n:02d}-{c['category']}.png"
        cv2.imwrite(str(out / "images" / name), img)
        res = runner.run(img, sub_index)
        top = [int(i) for i in res["order"]]
        truth_row = sub_ids.index(c["truth"]) if c["truth"] in sub_ids else None
        want = printed_number(sub_cards[truth_row]) if truth_row is not None else None
        reranked = rerank(top, sub_cards, want)
        learned_q, learned_found, learned_score = detect_app(img, learned)
        # tolerance sanity: re-crop with every corner moved by up to 1 px and embed again
        q = np.asarray(res["quad"], np.float32)
        q_j = q + rng.uniform(-1, 1, q.shape).astype(np.float32)
        crop_j = rectify(img, q_j)  # `quad` is already rolled for a flipped card, so this is the upright crop
        jitter_cos.append(float(emb(to_input(crop_j)) @ res["emb"]))
        jitter_thumb.append(float(np.abs(np.array(thumbnail(crop_j)) - np.array(thumbnail(res["crop"]))).mean()))
        fixtures.append({
            "file": f"images/{name}", "category": c["category"], "source": c["src"], "transform": c["transform"],
            "pngSha256": sha256_file(out / "images" / name), "width": img.shape[1], "height": img.shape[0],
            "truth": c["truth"], "truthQuad": np.asarray(c["truthQuad"], float).round(2).tolist(),
            "detection": {"found": res["found"], "score": round(res["score"], 5), "flipped": bool(res["flip"]),
                          "quad": np.asarray(res["quad"], float).round(2).tolist()},
            "learnedDetection": {"found": bool(learned_found), "score": round(float(learned_score), 5),
                                 "quad": np.asarray(learned_q, float).round(2).tolist()},
            "crop": {"width": CARD_W, "height": CARD_H, "sha256": hashlib.sha256(res["crop"].tobytes()).hexdigest(),
                     "thumbnail16": thumbnail(res["crop"])},
            "embedding": [round(float(v), 7) for v in res["emb"]],
            "bestSimilarityUprightRotated": [round(v, 5) for v in res["best"]],
            "top5": [{"id": sub_ids[i], "score": round(float(res["sims"][i]), 5)} for i in top],
            "number": {"printed": want, "decides": False, "ocrCheck": c.get("ocr") if c["category"] == "number" else None,
                       "rerankedTop5": [sub_ids[i] for i in reranked]},
        })
        f = fixtures[-1]
        if want is not None and f["category"] == "number":
            f["number"]["decides"] = bool(sub_ids[top[0]] != c["truth"] and sub_ids[reranked[0]] == c["truth"])
    (out / "expected.json").write_text(json.dumps({
        "formatVersion": FORMAT_VERSION, "generator": "ml/ios_fixtures.py",
        "tolerances": {"quadMaxPx": TOL_QUAD_PX, "embeddingCosineMin": TOL_COSINE, "top1": "identical card id"},
        "pack": {"lang": args.lang, "version": entry["version"], "dim": dim, "inputSize": model["inputSize"],
                 "model": entry["model"], "cards": len(sub_ids),
                 "embedder": {"file": f"models/{emb_path.name}", "sha256": model["embedder"]["sha256"]},
                 "corners": {"file": f"models/{cor_path.name}", "sha256": model["corners"]["sha256"]},
                 "indexFile": "test-index.bin", "indexSha256": packs.sha256_bytes(sub.index_bytes()),
                 "keysSha256": packs.keys_sha256(sub_ids), "cardsFile": "test-cards.json",
                 "fullPackIndexSha256": entry["indexSha256"], "fullPackCards": len(ids)},
        "cropFormat": {"width": CARD_W, "height": CARD_H, "pixels": "BGR 8-bit, row-major, no padding (cv::Mat.data)",
                       "thumbnail": f"{THUMB}x{THUMB} grayscale, cvtColor BGR2GRAY then resize INTER_AREA, row-major"},
        "calibration": {"cropJitter1px": {"embeddingCosineMin": round(min(jitter_cos), 5),
                                          "thumbnailMeanAbsDiffMax": round(max(jitter_thumb), 2)}},
        "fixtures": fixtures}, indent=1, ensure_ascii=False), encoding="utf-8")

    zip_sha = deterministic_zip(out, out / "fixtures.zip")
    (out / "fixtures.zip.sha256").write_text(f"{zip_sha}  fixtures.zip\n", encoding="utf-8")

    cats = {k: sum(f["category"] == k for f in fixtures) for k in CATEGORY_COUNTS}
    same = sum(f["top5"][0]["id"] == f["truth"] for f in fixtures)
    print(f"{len(fixtures)} fixtures {cats}; top-1 = truth on {same}; number decides: "
          f"{sum(f['number']['decides'] for f in fixtures)}; jitter cos min {min(jitter_cos):.4f}, "
          f"thumb mean diff max {max(jitter_thumb):.2f}")
    print(f"fixtures.zip {(out / 'fixtures.zip').stat().st_size} bytes sha256 {zip_sha}")


if __name__ == "__main__":
    main()
