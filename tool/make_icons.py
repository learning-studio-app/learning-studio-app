#!/usr/bin/env python3
"""Renders every platform icon from assets/icon/icon.svg.

Needs Pillow and `rsvg-convert` (librsvg). Run from the repository root:
    python3 tool/make_icons.py
"""
import json
import pathlib
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from PIL import Image, ImageDraw

ROOT = pathlib.Path(__file__).resolve().parent.parent
SVG = ROOT / "assets/icon/icon.svg"
NS = "{http://www.w3.org/2000/svg}"
SIZE = 2048  # working resolution, downsampled for each output

tree = ET.parse(SVG).getroot()
background = tree.find(f"{NS}rect[@id='background']").get("fill")
paths = [(p.get("d"), p.get("fill")) for p in tree.find(f"{NS}g[@id='mark']")]


def render(path: pathlib.Path) -> Image.Image:
    with tempfile.TemporaryDirectory() as tmp:
        png = pathlib.Path(tmp) / "out.png"
        subprocess.run(
            ["rsvg-convert", "-w", str(SIZE), "-h", str(SIZE), "-o", str(png), str(path)],
            check=True,
        )
        return Image.open(png).convert("RGBA").copy()


full = render(SVG)
with tempfile.TemporaryDirectory() as tmp:
    only = pathlib.Path(tmp) / "mark.svg"
    only.write_text(
        '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024">'
        + "".join(f'<path d="{d}" fill="{f}"/>' for d, f in paths)
        + "</svg>"
    )
    mark = render(only)


def save(image: Image.Image, size: int, out: str, opaque: bool = False) -> None:
    result = image.resize((size, size), Image.LANCZOS)
    target = ROOT / out
    target.parent.mkdir(parents=True, exist_ok=True)
    (result.convert("RGB") if opaque else result).save(target, optimize=True)


def rounded(inset: float, radius: float) -> Image.Image:
    """The full icon clipped to a rounded square, both as fractions of the side."""
    side = round(SIZE * (1 - 2 * inset))
    mask = Image.new("L", (side, side), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, side - 1, side - 1), radius=side * radius, fill=255
    )
    canvas = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    offset = (SIZE - side) // 2
    canvas.paste(full.resize((side, side), Image.LANCZOS), (offset, offset), mask)
    return canvas


save(full, 1024, "assets/icon/icon.png", opaque=True)

# iOS: square and opaque; the system applies its own mask.
ios = ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
for entry in json.loads((ios / "Contents.json").read_text())["images"]:
    points = float(entry["size"].split("x")[0])
    pixels = round(points * int(entry["scale"].rstrip("x")))
    save(full, pixels, str((ios / entry["filename"]).relative_to(ROOT)), opaque=True)

# macOS: Apple's grid, an 824 px rounded square on a 1024 px canvas.
mac = rounded(100 / 1024, 0.225)
for pixels in (16, 32, 64, 128, 256, 512, 1024):
    save(mac, pixels, f"macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{pixels}.png")

# Android: legacy launcher icons (below API 26) and adaptive foregrounds.
desktop = rounded(0.02, 0.22)
res = "android/app/src/main/res"
for density, scale in (("mdpi", 1), ("hdpi", 1.5), ("xhdpi", 2), ("xxhdpi", 3), ("xxxhdpi", 4)):
    save(desktop, round(48 * scale), f"{res}/mipmap-{density}/ic_launcher.png")
    # The foreground layer is 108 dp, of which the centre 66 dp is always shown.
    # The mark spans 584 of 1024 units; at 0.84 it stays inside that circle.
    inner = mark.resize((round(SIZE * 0.84),) * 2, Image.LANCZOS)
    layer = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    layer.paste(inner, ((SIZE - inner.width) // 2,) * 2)
    save(layer, round(108 * scale), f"{res}/mipmap-{density}/ic_launcher_foreground.png")
(ROOT / f"{res}/values").mkdir(exist_ok=True)
(ROOT / f"{res}/values/ic_launcher_background.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
    f'    <color name="ic_launcher_background">{background}</color>\n</resources>\n'
)
(ROOT / f"{res}/mipmap-anydpi-v26").mkdir(exist_ok=True)
(ROOT / f"{res}/mipmap-anydpi-v26/ic_launcher.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
    '    <background android:drawable="@color/ic_launcher_background"/>\n'
    '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
    "</adaptive-icon>\n"
)

# Windows and Linux.
desktop.resize((256, 256), Image.LANCZOS).save(
    ROOT / "windows/runner/resources/app_icon.ico",
    sizes=[(s, s) for s in (16, 24, 32, 48, 64, 128, 256)],
)
save(desktop, 256, "linux/runner/resources/app_icon.png")
