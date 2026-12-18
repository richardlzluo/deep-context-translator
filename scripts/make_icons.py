"""Generates the app icon and the menu bar icon from imgs/icon.png.

Run from the project folder:  .venv/bin/python scripts/make_icons.py
(needs Pillow:  .venv/bin/pip install pillow)

- AppIcon: macOS icons are not full-bleed. The rounded square takes 824 of 1024 px,
  with transparent padding and a soft shadow, so it matches other icons in the Dock.
- MenuBarIcon: the white glyph turned into a black-on-transparent "template" image.
  macOS recolors template images to suit light and dark menu bars.
"""
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "imgs" / "icon.png"
ASSETS = ROOT / "DeepContextTranslator" / "Resources" / "Assets.xcassets"

CANVAS = 1024
TILE = 824  # Apple's macOS icon grid
SS = 4      # supersampling for smooth mask edges


def squircle_mask(size: int) -> Image.Image:
    """Rounded square with Apple's macOS corner radius (185.4 px on an 824 px tile)."""
    big = size * SS
    m = Image.new("L", (big, big), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, big - 1, big - 1),
                                        radius=round(big * 185.4 / 824), fill=255)
    return m.resize((size, size), Image.LANCZOS)


def make_master() -> Image.Image:
    src = Image.open(SRC).convert("RGBA").resize((TILE, TILE), Image.LANCZOS)
    mask = squircle_mask(TILE)
    tile = Image.new("RGBA", (TILE, TILE), (0, 0, 0, 0))
    tile.paste(src, (0, 0), mask)

    off = (CANVAS - TILE) // 2
    # Soft shadow below the tile, like Apple's template (black ~30%, blur, offset down).
    shadow_alpha = Image.new("L", (CANVAS, CANVAS), 0)
    shadow_alpha.paste(mask.point(lambda v: v * 0.3), (off, off + 10))
    shadow_alpha = shadow_alpha.filter(ImageFilter.GaussianBlur(14))
    master = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    master.putalpha(shadow_alpha)
    master.alpha_composite(tile, (off, off))
    return master


def write_app_icon(master: Image.Image) -> None:
    d = ASSETS / "AppIcon.appiconset"
    d.mkdir(parents=True, exist_ok=True)
    images = []
    for pt in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            px = pt * scale
            name = f"icon_{pt}x{pt}{'@2x' if scale == 2 else ''}.png"
            master.resize((px, px), Image.LANCZOS).save(d / name)
            images.append({"idiom": "mac", "size": f"{pt}x{pt}",
                           "scale": f"{scale}x", "filename": name})
    (d / "Contents.json").write_text(json.dumps(
        {"images": images, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")


def write_menu_bar_icon() -> None:
    src = Image.open(SRC).convert("RGB")
    # White glyph on orange: the blue channel is ~34 on orange and 255 on white.
    blue = src.getchannel("B")
    alpha = blue.point(lambda v: max(0, min(255, round((v - 40) * 255 / 200))))
    # Thicken strokes a little so the small 文 stays legible at 18 pt.
    alpha = alpha.filter(ImageFilter.MaxFilter(13))
    alpha = alpha.crop(alpha.getbbox())
    side = max(alpha.size)
    square = Image.new("L", (side, side), 0)
    square.paste(alpha, ((side - alpha.width) // 2, (side - alpha.height) // 2))

    d = ASSETS / "MenuBarIcon.imageset"
    d.mkdir(parents=True, exist_ok=True)
    images = []
    for scale in (1, 2):
        canvas_px, glyph_px = 18 * scale, 16 * scale
        a = square.resize((glyph_px, glyph_px), Image.LANCZOS)
        img = Image.new("RGBA", (canvas_px, canvas_px), (0, 0, 0, 0))
        glyph = Image.new("RGBA", (glyph_px, glyph_px), (0, 0, 0, 255))
        glyph.putalpha(a)
        o = (canvas_px - glyph_px) // 2
        img.alpha_composite(glyph, (o, o))
        name = f"menubar{'@2x' if scale == 2 else ''}.png"
        img.save(d / name)
        images.append({"idiom": "universal", "scale": f"{scale}x", "filename": name})
    (d / "Contents.json").write_text(json.dumps({
        "images": images,
        "info": {"author": "xcode", "version": 1},
        "properties": {"template-rendering-intent": "template"},
    }, indent=2) + "\n")


def main() -> None:
    ASSETS.mkdir(parents=True, exist_ok=True)
    (ASSETS / "Contents.json").write_text(json.dumps(
        {"info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
    master = make_master()
    write_app_icon(master)
    write_menu_bar_icon()
    print("Wrote", ASSETS)


if __name__ == "__main__":
    main()
