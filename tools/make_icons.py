#!/usr/bin/env python3
"""Generate Android launcher icons from tools/icon_master.b64.

Runs in CI right after patch_android.py (see tools/scaffold_android.sh).
The master is the current iOS app icon (full-bleed blue gradient,
black "A", 1024x1024, synced from Subway-Tools native-26h
app/icons.json AppIcon1024.png). We rebuild it as:
- legacy ic_launcher.png / ic_launcher_round.png per density
  (rounded-rect / circle mask over the full-bleed artwork);
- an adaptive icon: flat background colour sampled from the artwork's
  mid-edge (#4F91EF) + a foreground layer carrying the artwork at the
  72dp visible-viewport scale, with the vertical gradient extended
  (edge colours extrapolated) across the rest of the 108dp canvas so
  launcher masks/parallax never reveal a seam or an inset rounded
  border like the old white-corner artwork produced;
- mipmap-anydpi-v26 XMLs pointing at those.
"""
import base64
import pathlib

from PIL import Image, ImageDraw

ROOT = pathlib.Path("android/app/src/main/res")
MASTER = pathlib.Path("tools/icon_master.b64")
BG = (79, 145, 239, 255)  # #4F91EF, sampled from the artwork's mid-edge

img = Image.open(
    __import__("io").BytesIO(base64.b64decode(MASTER.read_text()))
).convert("RGB")
S = img.size[0]


def rounded(size, radius_frac=0.225, circle=False):
    m = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(m)
    if circle:
        d.ellipse([0, 0, size - 1, size - 1], fill=255)
    else:
        d.rounded_rectangle(
            [0, 0, size - 1, size - 1], radius=int(size * radius_frac), fill=255
        )
    out = img.resize((size, size), Image.LANCZOS).convert("RGBA")
    out.putalpha(m)
    return out


def adaptive_foreground(fg_px):
    """108dp adaptive foreground from the full-bleed master.

    The launcher mask shows the centre 72dp of the 108dp canvas, so the
    artwork is scaled to that 72dp viewport (same proportions as iOS)
    and centred; the surrounding canvas is filled by extending the
    artwork's vertical gradient (sampled from a background-only column,
    linearly extrapolated past the top/bottom edges) so no seam, flat
    band or inset rounded border can appear under any mask shape.
    """
    art_px = fg_px * 72 // 108
    offset = (fg_px - art_px) // 2
    sample_x = max(0, S // 128)  # background-only column, clear of the "A"
    column = [img.getpixel((sample_x, y)) for y in range(S)]

    def gradient_colour(u):
        # u is in master-relative units; extrapolate outside [0, 1]
        # using the slope of the nearest 64 master rows.
        pos = u * (S - 1)
        if pos < 0:
            c0, c1 = column[0], column[64]
            t = pos / 64
            base = c0
        elif pos > S - 1:
            c0, c1 = column[S - 65], column[S - 1]
            t = (pos - (S - 1)) / 64
            base = c1
        else:
            lo = int(pos)
            hi = min(lo + 1, S - 1)
            t = pos - lo
            return tuple(
                round(column[lo][i] + (column[hi][i] - column[lo][i]) * t)
                for i in range(3)
            ) + (255,)
        return tuple(
            max(0, min(255, round(base[i] + (c1[i] - c0[i]) * t)))
            for i in range(3)
        ) + (255,)

    strip = Image.new("RGBA", (1, fg_px))
    for y in range(fg_px):
        strip.putpixel((0, y), gradient_colour((y - offset) / art_px))
    canvas = strip.resize((fg_px, fg_px))
    art = img.resize((art_px, art_px), Image.LANCZOS).convert("RGBA")
    canvas.alpha_composite(art, (offset, offset))
    return canvas


DENS = {  # density dir -> legacy icon px (48dp)
    "mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192,
}
for dens, px in DENS.items():
    d = ROOT / f"mipmap-{dens}"
    d.mkdir(parents=True, exist_ok=True)
    rounded(px).save(d / "ic_launcher.png")
    rounded(px, circle=True).save(d / "ic_launcher_round.png")
    # adaptive foreground: 108dp canvas, artwork at the 72dp viewport
    # scale with its gradient extended across the full canvas
    fg_px = int(px * 108 / 48)
    adaptive_foreground(fg_px).save(d / "ic_launcher_foreground.png")

anydpi = ROOT / "mipmap-anydpi-v26"
anydpi.mkdir(parents=True, exist_ok=True)
xml = (
    '<?xml version="1.0" encoding="utf-8"?>\n'
    "<adaptive-icon xmlns:android=\"http://schemas.android.com/apk/res/android\">\n"
    '    <background android:drawable="@drawable/ic_launcher_background"/>\n'
    '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
    "</adaptive-icon>\n"
)
(anydpi / "ic_launcher.xml").write_text(xml, encoding="utf-8")
(anydpi / "ic_launcher_round.xml").write_text(xml, encoding="utf-8")

draw_dir = ROOT / "drawable"
draw_dir.mkdir(parents=True, exist_ok=True)
(draw_dir / "ic_launcher_background.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    "<shape xmlns:android=\"http://schemas.android.com/apk/res/android\" "
    'android:shape="rectangle">\n'
    '    <solid android:color="#4F91EF"/>\n'
    "</shape>\n",
    encoding="utf-8",
)
# The flutter template ships a vector foreground with the same name in
# drawable/; it is unused once the anydpi XML points at the mipmaps, but
# remove it to avoid any duplicate-resource surprise.
for p in ROOT.glob("drawable*/ic_launcher_foreground.xml"):
    p.unlink()
print("make_icons: launcher icons generated")
