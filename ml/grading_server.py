# SPDX-License-Identifier: GPL-3.0-or-later
"""Owner-only inspection UI behind a Tailscale Serve Unix socket."""
import json
import os
import re
import socketserver
import sqlite3
from contextlib import closing
from http.server import BaseHTTPRequestHandler
from io import BytesIO
from pathlib import Path
from urllib.parse import urlsplit

from PIL import Image

from grading_data import ID, LIGHTS, NAMES, TILT_IMAGES, TILT_PAD, validate_guides, validate_reference
from grading_metrics import report_scenarios, summarize

ASSETS = Path(__file__).parent / "grading"
STATIC = {"/guides.js": ("guides.js", "text/javascript"),
          "/": ("index.html", "text/html; charset=utf-8"), "/app.js": ("app.js", "text/javascript"),
          "/style.css": ("style.css", "text/css")}
ROOT = Path(os.environ.get("CARDINDEX_DATA", Path.home() / "data/pokemon-cards-data"))
INBOX = ROOT / "grading-inbox"
DB = ROOT / "grading-reviews.sqlite3"


class Conflict(Exception):
    pass


def init():
    with closing(sqlite3.connect(DB)) as db:
        db.execute("""CREATE TABLE IF NOT EXISTS reviews (
            id TEXT NOT NULL, revision INTEGER NOT NULL, reference TEXT NOT NULL,
            saved_at TEXT DEFAULT CURRENT_TIMESTAMP, PRIMARY KEY (id, revision))""")


def collections():
    return (INBOX, INBOX.parent / "grading-tilts")


def files(ident):
    if not ID.fullmatch(ident):
        raise FileNotFoundError()
    for root in collections():
        folder = root / ident
        if not folder.exists():
            continue
        names = NAMES if root == INBOX else ("tilt.json", *TILT_IMAGES)
        if folder.is_symlink() or any((folder / f).is_symlink() or not (folder / f).is_file() for f in names):
            raise FileNotFoundError()
        return folder, names
    raise FileNotFoundError()


def has_context(folder):
    context = folder / "context"
    return (not context.is_symlink() and context.is_dir() and
            all((context / f).is_file() and not (context / f).is_symlink() for f in TILT_IMAGES))


def edge_proposals(folder, names, face):
    from grading_edges import detect

    if names[0] == "tilt.json":
        if face != "front" or not has_context(folder):
            raise FileNotFoundError()
        paths = [folder / "context" / name for name in TILT_IMAGES]
    else:
        if not json.loads((folder / names[0]).read_bytes()).get("padding"):
            raise FileNotFoundError()
        paths = [folder / f"{face}-{light}.jpg" for light in LIGHTS]
    return [detect(path) for path in paths]


def read_draft(folder):
    """Optional assisted guides are separate from the review history."""
    path = folder / "guides.json"
    if path.is_symlink() or not path.is_file():
        return None
    try:
        draft = json.loads(path.read_bytes())
        validate_guides(draft, 72)
    except (OSError, ValueError):
        return None
    if not draft["disabled"] and draft["primary"] is not None and all(p.get("assisted") for p in draft["photos"]):
        return draft
    return None


def report_scan(name):
    folder = INBOX.parent / "grading-tag"
    if folder.is_symlink() or not re.fullmatch(r"[A-Z0-9]+-(front|back)\.jpg", name):
        return None
    path = folder / name
    return path if not path.is_symlink() and path.is_file() else None


def scan_preview(path):
    with Image.open(path, formats=["JPEG"]) as image:
        image.thumbnail((240, 336))
        out = BytesIO()
        image.save(out, "JPEG", quality=88)
        return out.getvalue()


def scan_calibration(reports):
    """Serve only results for the same set of unchanged scans and references."""
    path = INBOX.parent / "grading-tag-calibration.json"
    if path.is_symlink() or not path.is_file():
        return None
    try:
        updated = path.stat().st_mtime_ns
        if (INBOX.parent / "grading-tag.json").stat().st_mtime_ns > updated:
            return None
        result = json.loads(path.read_bytes())
        if set(result["records"]) != {r["cert"] for r in reports}:
            return None
        for r in reports:
            for side in ("front", "back"):
                scan = report_scan(f"{r['cert']}-{side}.jpg")
                if not scan or scan.stat().st_mtime_ns > updated:
                    return None
        return result
    except (OSError, KeyError, ValueError, TypeError):
        return None


def describe(ident, db, detail=True):
    folder, names = files(ident)
    doc = json.loads((folder / names[0]).read_bytes())
    row = db.execute("SELECT revision,reference FROM reviews WHERE id=? ORDER BY revision DESC LIMIT 1",
                     (ident,)).fetchone()
    ref = json.loads(row[1]) if row else None
    result = dict(id=ident, sample=ref["sample"] if ref else doc["sample"], createdAt=doc["createdAt"],
                  reviewed=bool(ref), revision=row[0] if row else 0)
    if names[0] == "tilt.json":
        result.update(tilt=True, name=doc["name"], padding=TILT_PAD if has_context(folder) else 0)
    else:
        result["padding"] = doc.get("padding", 0)
    if detail:
        result.update(reference=ref, device=doc["device"])
        if result.get("tilt") and result["padding"]:
            draft = read_draft(folder)
            if draft:
                result["draft"] = draft
        if ref:
            result["automatic"] = doc["automatic"]
    return result


def save(ident, revision, reference):
    with closing(sqlite3.connect(DB)) as db, db:
        db.execute("BEGIN IMMEDIATE")
        current = describe(ident, db, False)
        validate_reference(reference, tilt=current.get("tilt", False), padding=current["padding"])
        if type(revision) is not int or current["revision"] != revision:
            raise Conflict()
        db.execute("INSERT INTO reviews(id, revision, reference) VALUES (?, ?, ?)",
                   (ident, revision + 1, json.dumps(reference, allow_nan=False)))
        return describe(ident, db)


class Handler(BaseHTTPRequestHandler):
    def address_string(self):
        return "local"

    def log_request(self, *args):
        pass

    def send(self, status, data, mime="application/json"):
        if not isinstance(data, bytes):
            data = json.dumps(data).encode()
        self.send_response(status)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "private, no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Security-Policy", "default-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
        self.end_headers()
        self.wfile.write(data)

    def serve(self):
        if not self.server.owner or self.headers.get("Tailscale-User-Login") != self.server.owner:
            return self.send(403, {"error": "Nur für den Besitzer freigegeben."})
        path = urlsplit(self.path).path
        if self.command == "GET" and path in STATIC:
            name, mime = STATIC[path]
            return self.send(200, (ASSETS / name).read_bytes(), mime)
        if self.command == "GET" and path.startswith("/tag/"):
            name = path.removeprefix("/tag/")
            scan = report_scan(name.removeprefix("preview/"))
            if not scan:
                raise FileNotFoundError()
            content = scan_preview(scan) if name.startswith("preview/") else scan.read_bytes()
            return self.send(200, content, "image/jpeg")
        if self.command == "GET" and path in ("/api", "/metrics"):
            with closing(sqlite3.connect(DB)) as db:
                items = []
                ids = {f.name for root in collections() if root.is_dir() for f in root.iterdir()}
                for ident in ids:
                    if ID.fullmatch(ident):
                        try:
                            items.append(describe(ident, db, path == "/metrics"))
                        except FileNotFoundError:
                            continue
            if path == "/metrics":
                metrics = summarize([row for row in items if row["reviewed"]])
                try:
                    metrics["tag"] = report_scenarios(INBOX.parent / "grading-tag.json")
                    for report in metrics["tag"]:
                        report["scans"] = [side for side in ("front", "back")
                                           if report_scan(f"{report['cert']}-{side}.jpg")]
                    metrics["scanCalibration"] = scan_calibration(metrics["tag"])
                except (OSError, ValueError):
                    metrics["tag"] = None
                return self.send(200, metrics)
            return self.send(200, sorted(items, key=lambda x: (x["reviewed"], -x["createdAt"])))
        parts = path.split("/")
        if len(parts) not in (3, 4) or parts[1] != "api" or not ID.fullmatch(parts[2]):
            raise FileNotFoundError()
        ident = parts[2]
        if len(parts) == 4:
            folder, names = files(ident)
            name = parts[3]
            if self.command == "GET" and name in ("edges-front", "edges-back"):
                return self.send(200, edge_proposals(folder, names, name.removeprefix("edges-")))
            if names[0] == "tilt.json" and name.startswith("context-") and has_context(folder):
                folder = folder / "context"
                name = name.removeprefix("context-")
            if self.command != "GET" or name not in names[1:]:
                raise FileNotFoundError()
            return self.send(200, (folder / name).read_bytes(), "image/jpeg")
        if self.command == "GET":
            with closing(sqlite3.connect(DB)) as db:
                return self.send(200, describe(ident, db))
        if self.headers.get("Origin") != self.server.origin or self.headers.get("Content-Type") != "application/json":
            return self.send(403, {})
        size = int(self.headers.get("Content-Length", 0))
        if not 0 < size <= 65536:
            return self.send(413, {})
        body = json.loads(self.rfile.read(size))
        return self.send(200, save(ident, body["revision"], body["reference"]))

    def do_GET(self):
        try:
            self.serve()
        except Conflict:
            self.send(409, {"error": "In einem anderen Fenster geändert. Bitte neu laden."})
        except FileNotFoundError:
            self.send(404, {"error": "Aufnahme fehlt."})
        except (ValueError, KeyError, TypeError, RecursionError):
            self.send(422, {"error": "Bitte Eingaben prüfen."})
        except sqlite3.Error:
            self.send(503, {"error": "Datenbank nicht verfügbar. Später erneut versuchen."})

    do_POST = do_GET


if __name__ == "__main__":
    os.umask(0o077)
    init()
    socket = Path(os.environ["RUNTIME_DIRECTORY"]) / "lab.sock"
    socket.unlink(missing_ok=True)
    with socketserver.ThreadingUnixStreamServer(str(socket), Handler) as server:
        server.owner = (Path(__file__).parent / "owner").read_text().strip()
        server.origin = os.environ["GRADING_ORIGIN"]
        server.serve_forever()
