from pathlib import Path

from PIL import Image


ICON_ROOT = Path(__file__).resolve().parents[1] / "ui" / "icons"
COLORS = ((91, 218, 128), (246, 202, 79), (242, 92, 99))
INACTIVE = (88, 91, 98)


def crop_glyph(source):
    bounds = source.getchannel("A").point(lambda alpha: 255 if alpha > 128 else 0).getbbox()
    if bounds is None:
        raise ValueError("Generated source has no opaque glyph")
    return source.crop(bounds)


def tint(source, colors):
    result = Image.new("RGBA", source.size)
    for row in range(source.height):
        for column in range(source.width):
            red, green, blue, alpha = source.getpixel((column, row))
            brightness = min(red, green, blue) / 255.0
            target = colors(column)
            channels = tuple(round(17 + (channel - 17) * brightness) for channel in target)
            result.putpixel((column, row), (*channels, alpha if alpha > 8 else 0))
    return result


def build():
    source = Image.open(Path(__file__).resolve().parent / "artwork" / "signal_glyphs.png").convert("RGBA")
    middle = source.width // 2
    bars = crop_glyph(source.crop((0, 0, middle, source.height)))
    cross = crop_glyph(source.crop((middle, 0, source.width, source.height)))
    atlas = Image.new("RGBA", (320, 64))
    for state, lit in enumerate((3, 2, 1, 0, 0)):
        color = COLORS[min(state, 2)]
        glyph = tint(bars, lambda column: color if min(2, column * 3 // bars.width) < lit else INACTIVE)
        glyph.thumbnail((54, 54), Image.Resampling.LANCZOS)
        icon = Image.new("RGBA", (64, 64))
        icon.alpha_composite(glyph, ((64 - glyph.width) // 2, (64 - glyph.height) // 2))
        if state == 3:
            overlay = tint(cross, lambda column: COLORS[2])
            overlay.thumbnail((48, 48), Image.Resampling.LANCZOS)
            icon.alpha_composite(overlay, ((64 - overlay.width) // 2, (64 - overlay.height) // 2))
        atlas.alpha_composite(icon, (state * 64, 0))
    atlas.save(ICON_ROOT / "signal_states.png", optimize=True)
    assert atlas.size == (320, 64) and atlas.getpixel((0, 0))[3] == 0
    print("Signal atlas rebuilt: green / yellow / red / crossed / pending, 64 px each")


if __name__ == "__main__":
    build()
