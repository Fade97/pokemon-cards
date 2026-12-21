# SPDX-License-Identifier: GPL-3.0-or-later
"""Private Lab backup and import. Never put unreviewed uploads into the training set."""
from __future__ import annotations

import argparse
import hashlib
import io
import json
import math
import os
import re
import struct
import tempfile
import urllib.parse
import urllib.request
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import NamedTuple

from PIL import Image

import grading_data
from finish_set import parse_burst

URL = "https://bursts.foilark.app/v1/bursts"
LIMIT = 16 * 1024 * 1024
NAMES = ["burst.json"] + [f"{kind}-{i:02}.jpg" for i in range(8) for kind in ("frame", "crop")]
ID = re.compile(r"\d{8}-\d{6}-[a-zA-Z0-9._-]{1,160}", re.ASCII)


def validate(folder: Path) -> None:
    """Check the wire layout before the generic loader follows any filenames."""
    manifest = folder / NAMES[0]
    doc = json.loads(manifest.read_bytes())
    if not ID.fullmatch(folder.name) or doc["id"] != folder.name or len(doc["frames"]) != 8:
        raise ValueError("Invalid burst ID or frame count")
    if [f[k] for f in doc["frames"] for k in ("frame", "crop")] != NAMES[1:]:
        raise ValueError("Unexpected frame names")
    burst = parse_burst(manifest)
    last = -200
    for i, f in enumerate(burst.frames):
        if (i == 0 and f.at_ms != 0) or f.at_ms - last < 200:
            raise ValueError("Invalid frame times")
        last = f.at_ms
        if not math.isfinite(f.similarity) or not all(0 <= x < f.width and 0 <= y < f.height for x, y in f.quad):
            raise ValueError("Invalid frame geometry")
        for path, size in ((f.frame, (f.width, f.height)), (f.crop, (504, 704))):
            with Image.open(path) as image:
                if image.format != "JPEG" or image.size != size or max(size) > 4096:
                    raise ValueError("Invalid JPEG dimensions")
                image.load()


class Collection(NamedTuple):
    url: str
    names: list[str]
    identifier: re.Pattern
    validate: Callable[[Path], None]


BURSTS = Collection(URL, NAMES, ID, validate)
GRADING = Collection("https://bursts.foilark.app/v1/grading", grading_data.NAMES, grading_data.ID, grading_data.validate)


def encode(folder: Path, collection=BURSTS) -> bytes:
    body = io.BytesIO()
    for name in collection.names:
        path = folder / name
        if path.is_symlink() or path.stat().st_size + 4 + body.tell() > LIMIT:
            raise ValueError("Invalid burst file")
        data = path.read_bytes()
        body.write(struct.pack(">I", len(data)))
        body.write(data)
    return body.getvalue()


def store(root: Path, digest: str, data: bytes, collection=BURSTS) -> str:
    if len(data) > LIMIT or hashlib.sha256(data).hexdigest() != digest:
        raise ValueError("Unexpected content hash or size")
    stream = io.BytesIO(data)
    with tempfile.TemporaryDirectory(dir=root.parent) as temp:
        for i, name in enumerate(collection.names):
            n, = struct.unpack(">I", stream.read(4))
            part = stream.read(n)
            if not n or len(part) != n:
                raise ValueError("Truncated burst")
            if i == 0:
                ident = json.loads(part)["id"]
                if not collection.identifier.fullmatch(ident):
                    raise ValueError("Unsafe burst ID")
                folder = Path(temp) / ident
                folder.mkdir()
            (folder / name).write_bytes(part)
        if stream.read(1):
            raise ValueError("Trailing bytes")
        collection.validate(folder)
        dest = root / folder.name
        if dest.is_symlink():
            raise ValueError("Unexpected symbolic link")
        if dest.exists():
            # A previous import may have lost a file. Repair gaps only after all surviving bytes match.
            for name in collection.names:
                target = dest / name
                if target.is_symlink() or (target.exists() and target.read_bytes() != (folder / name).read_bytes()):
                    raise ValueError("ID collision, kept original")
            for name in collection.names:
                if not (dest / name).exists():
                    (folder / name).rename(dest / name)
        else:
            folder.rename(dest)
        return ident


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def request(token: str, suffix: str, body: bytes | None = None, *, url=URL) -> bytes:
    headers = {"User-Agent": "Foilark-Lab/1.0", "Authorization": f"Bearer {token}", "Content-Type": "application/octet-stream"}
    req = urllib.request.Request(url + suffix, data=body, headers=headers, method="PUT" if body else "GET")
    with urllib.request.build_opener(NoRedirect).open(req, timeout=60) as response:
        if response.status not in ((201, 204) if body else (200,)):
            raise ValueError("Unexpected response")
        return response.read(LIMIT + 1)


def remote_hashes(token: str, fetch) -> set[str]:
    cursor = None
    hashes = set()
    while True:
        params = "?" + urllib.parse.urlencode({"cursor": cursor}) if cursor else ""
        page = json.loads(fetch(token, params))
        for digest in page["hashes"]:
            if not re.fullmatch("[0-9a-f]{64}", digest):
                raise ValueError("Invalid object name")
            hashes.add(digest)
        cursor = page["cursor"]
        if not cursor:
            return hashes


def pull(root: Path, token: str, collection=BURSTS) -> None:
    root.mkdir(parents=True, exist_ok=True, mode=0o700)
    # Receipts live outside the dataset. Re-fetch if an imported file disappears.
    receipts = root.with_name(root.name + ".receipts")
    receipts.mkdir(exist_ok=True, mode=0o700)
    def fetch(token, suffix):
        return request(token, suffix, url=collection.url)

    hashes = remote_hashes(token, fetch)

    def download(digest: str) -> int:
        receipt = receipts / digest
        if receipt.is_file():
            ident = receipt.read_text()
            if collection.identifier.fullmatch(ident) and all((root / ident / name).is_file() for name in collection.names):
                return 0
        data = fetch(token, "/" + digest)
        receipt.write_text(store(root, digest, data, collection))
        return 1

    downloaded = failed = 0
    with ThreadPoolExecutor(max_workers=4) as pool:
        jobs = {digest: pool.submit(download, digest) for digest in hashes}
        for digest, job in jobs.items():
            try:
                downloaded += job.result()
            except Exception as exc:
                print(f"Import failed {digest[:12]} ({type(exc).__name__})")
                failed += 1
    print(f"{len(hashes)} remote, {downloaded} verified downloads, {failed} failed")
    if failed:
        raise SystemExit(1)


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["push", "pull", "check"])
    parser.add_argument("roots", type=Path, nargs="+")
    parser.add_argument("--grading", action="store_true")
    args = parser.parse_args()
    collection = GRADING if args.grading else BURSTS
    if args.action == "pull":
        if len(args.roots) != 1:
            parser.error("Use a single destination")
        pull(args.roots[0], os.environ["BURST_READ_TOKEN"], collection)
        return
    folders = [p for root in args.roots for p in root.iterdir() if p.is_dir()]
    if not folders:
        parser.error("No burst folders")

    def process(folder: Path):
        collection.validate(folder)
        body = encode(folder, collection)
        digest = hashlib.sha256(body).hexdigest()
        if args.action == "push":
            request(os.environ["BURST_UPLOAD_TOKEN"], "/" + digest, body, url=collection.url)
        return digest

    with ThreadPoolExecutor(max_workers=4) as pool:
        hashes = set(pool.map(process, folders))
    print(f"{args.action}: {len(hashes)} distinct valid records from {len(folders)} folders")


if __name__ == "__main__":
    main()
