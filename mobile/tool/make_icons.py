"""Makes every app icon from one square logo.

    python tool/make_icons.py assets/icon/app_icon.png   (needs Pillow)

The logo is fitted into Android's adaptive-icon safe zone on a black
background, so launchers that crop to a circle or a rounded square still
show the whole vault door. Writes the Android (legacy and adaptive), iOS,
web and Windows icons, and a 512 x 512 icon for the Play Store listing
(build/play_store_icon_512.png).
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

from PIL import Image

BG = (8, 9, 9)  # the logo's own black
# The visible part of an adaptive icon is the middle 72 of its 108 units;
# the logo fills 98% of that.
FIT = 72 / 108 * 0.98


def fitted(src: Image.Image, size: int, scale: float = FIT) -> Image.Image:
    canvas = Image.new("RGB", (size, size), BG)
    inner = round(size * scale)
    canvas.paste(src.resize((inner, inner), Image.LANCZOS),
                 ((size - inner) // 2, (size - inner) // 2))
    return canvas


def main() -> None:
    root = Path(__file__).resolve().parent.parent
    src = Image.open(sys.argv[1]).convert("RGB")
    if src.width != src.height or src.width < 512:
        sys.exit("the logo must be square and at least 512 x 512")
    res = root / "android/app/src/main/res"

    # Android: legacy icons (before Android 8) and adaptive layers.
    for name, px in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144,
                     "xxxhdpi": 192}.items():
        # Shown as is, so the logo can be larger than in the adaptive icon.
        fitted(src, px, 0.92).save(res / f"mipmap-{name}/ic_launcher.png")
        layer = round(px * 108 / 48)
        fitted(src, layer).save(res / f"mipmap-{name}/ic_launcher_foreground.png")
    (res / "mipmap-anydpi-v26").mkdir(exist_ok=True)
    (res / "mipmap-anydpi-v26/ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/ic_launcher_background"/>\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
        '</adaptive-icon>\n', encoding="utf-8")
    (res / "values/ic_launcher_background.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
        '    <color name="ic_launcher_background">#%02X%02X%02X</color>\n'
        '</resources>\n' % BG, encoding="utf-8")

    # iOS: every size its Contents.json lists (no transparency allowed).
    icons = root / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    for img in json.loads((icons / "Contents.json").read_text())["images"]:
        m = re.match(r"Icon-App-([\d.]+)x[\d.]+@(\d)x\.png", img["filename"])
        px = round(float(m.group(1)) * int(m.group(2)))
        fitted(src, px, 0.92).save(icons / img["filename"])

    # Web: favicon, install icons and maskable icons (safe zone: 80% circle).
    web = root / "web"
    fitted(src, 16, 0.98).save(web / "favicon.png")
    for px in (192, 512):
        fitted(src, px, 0.92).save(web / f"icons/Icon-{px}.png")
        fitted(src, px, 0.78).save(web / f"icons/Icon-maskable-{px}.png")

    # Windows.
    fitted(src, 256, 0.98).save(
        root / "windows/runner/resources/app_icon.ico",
        sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])

    # The Play Store listing (uploaded in Play Console).
    (root / "build").mkdir(exist_ok=True)
    fitted(src, 512, 0.92).save(root / "build/play_store_icon_512.png")
    print("icons written")


if __name__ == "__main__":
    main()
