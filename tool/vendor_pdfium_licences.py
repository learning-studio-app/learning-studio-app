#!/usr/bin/env python3
"""Copies the licences of PDFium and its parts into assets/licenses/pdfium.

The viewer downloads PDFium from github.com/bblanchon/pdfium-binaries, and Flutter's
licence page does not learn of it. Unpack the release archives of the shipped platforms
(the release in use is named by the pdfium_flutter package) and pass their folders:

    python3 -I tool/vendor_pdfium_licences.py linux-x64/ android-arm64/ mac-arm64/ win-x64/
"""
import gzip
import html
import re
import shutil
import sys
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "assets" / "licenses" / "pdfium"


def text_of(path):
    text = path.read_text(encoding="utf-8", errors="replace").replace("\r\n", "\n")
    if path.suffix == ".html":
        text = re.sub(r"(?s)<(head|style|script)\b.*?</\1>", "", text)
        text = re.sub(r"</?(a|b|i|em|strong|code|span)\b[^>]*>", "", text)
        text = html.unescape(re.sub(r"<[^>]+>", "\n", text))
        text = re.sub(r"[ \t]+\n", "\n", text)
        text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip() + "\n"


found = {}
for folder in map(Path, sys.argv[1:]):
    found.setdefault("pdfium-binaries", folder / "LICENSE")
    for path in sorted((folder / "licenses").iterdir()):
        name = path.stem if path.suffix in (".txt", ".html") else path.name.replace(".", "-")
        found.setdefault(name, path)
if not found:
    sys.exit(__doc__)
shutil.rmtree(OUT, ignore_errors=True)
OUT.mkdir(parents=True)
for name, path in found.items():
    data = text_of(path).encode()
    if len(data) > 100_000:
        (OUT / f"{name}.txt.gz").write_bytes(gzip.compress(data, 9, mtime=0))
    else:
        (OUT / f"{name}.txt").write_bytes(data)
print(f"{len(found)} licences")
