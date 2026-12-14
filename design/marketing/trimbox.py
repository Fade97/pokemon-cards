"""Mark the A6 cut in a bleed PDF from build.mjs: BleedBox = the 111 x 154 mm page, TrimBox = the 105 x 148 mm
flyer 3 mm inside, so a print shop's preflight finds the trim.

    python trimbox.py out/<variant>/flyer-a6-bleed.pdf
"""

import sys
from pathlib import Path

import pymupdf

MM = 72 / 25.4

path = Path(sys.argv[1])
with pymupdf.open(path) as pdf:
    page = pdf[0]
    page.set_bleedbox(page.mediabox)
    # The flyer sits at 3 mm, 3 mm (base.css); Chromium rounds the page up to whole pixels (111.1 x 154.2 mm).
    page.set_trimbox(pymupdf.Rect(3 * MM, 3 * MM, 108 * MM, 151 * MM))
    tmp = path.with_suffix(".tmp.pdf")
    pdf.save(tmp, garbage=3, deflate=True)
tmp.replace(path)
