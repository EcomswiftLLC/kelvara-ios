"""Builds the Kelvara website image assets into website/kelvara/assets/.

Writes: kelvara-mark.svg (vector version of the app icon's Kelvin iris, transparent), favicon.svg (mark on graphite),
favicon-32.png, apple-touch-icon.png (180), icon-512.png, og-image.png (1200x630) and photos/<name>.jpg (web copies of
the bundled Pexels sample photos, long side 1600 px).
Usage: python website/make_site_assets.py   (run tools/make_icon.py first; needs Pillow)
"""
import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "website" / "kelvara" / "assets"
ICON = ROOT / "Sources" / "Resources" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon-1024.png"
SAMPLES = ROOT / "Sources" / "Resources" / "Samples"

# Portraits stay in the app only; the website shows photographs without people (credits: docs/photo-credits.md).
SITE_PHOTOS = ["lake-autumn", "kingfisher", "historic-building", "street-sign", "tabby-cat"]

GRAPHITE, PAPER, ASH, TUNGSTEN = "#111111", "#ECEBE8", "#A6A5A2", "#E9B872"
WARM, NEUTRAL, DAYLIGHT = "#F0A45A", "#EDE6D6", "#8FB8E8"

# geometry shared with tools/make_icon.py (fractions of the icon side)
R_OUT, R_IN, BLADES, TWIST, DOT = 0.335, 0.205, 9, 0.95, 0.036


def mark_svg(bg=False, label="Kelvara", uid="kv"):
    """100-unit SVG: Kelvin-gradient ring cut into nine spiral blades, paper dot in the centre."""
    ro, ri = R_OUT * 100, R_IN * 100
    mid, w = (ro + ri) / 2, ro - ri
    period = 2 * math.pi / BLADES
    cuts = []
    for k in range(BLADES):
        pts = []
        for s in range(9):
            rn = s / 8
            r = ri + (ro - ri) * rn
            th = k * period - TWIST * rn - 0.35
            pts.append(f"{50 + r * math.cos(th):.2f} {50 + r * math.sin(th):.2f}")
        cuts.append("M" + " L".join(pts))
    cut_col = GRAPHITE
    title = f'role="img" aria-label="{label}"><title>{label}</title>' if label else 'aria-hidden="true">'
    bgrect = f'<rect width="100" height="100" rx="22.4" fill="{GRAPHITE}"/>' if bg else ""
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" {title}
<defs>
<linearGradient id="{uid}K" x1="16" y1="84" x2="84" y2="16" gradientUnits="userSpaceOnUse">
<stop offset="0" stop-color="{WARM}"/><stop offset=".5" stop-color="{NEUTRAL}"/><stop offset="1" stop-color="{DAYLIGHT}"/>
</linearGradient>
<radialGradient id="{uid}S" cx="50" cy="50" r="{ro}" gradientUnits="userSpaceOnUse">
<stop offset="{ri / ro:.3f}" stop-color="#000" stop-opacity=".28"/><stop offset="{(ri + w * .35) / ro:.3f}" stop-color="#000" stop-opacity="0"/>
<stop offset=".9" stop-color="#fff" stop-opacity="0"/><stop offset="1" stop-color="#fff" stop-opacity=".10"/>
</radialGradient>
</defs>
{bgrect}
<circle cx="50" cy="50" r="{mid:.2f}" fill="none" stroke="url(#{uid}K)" stroke-width="{w:.2f}"/>
<circle cx="50" cy="50" r="{mid:.2f}" fill="none" stroke="url(#{uid}S)" stroke-width="{w:.2f}"/>
<path d="{' '.join(cuts)}" fill="none" stroke="{cut_col}" stroke-opacity=".7" stroke-width=".55" stroke-linecap="round"/>
<circle cx="50" cy="50" r="{DOT * 100:.2f}" fill="{PAPER}"/>
</svg>
"""


def rounded(im, radius):
    m = Image.new("L", im.size, 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, im.width - 1, im.height - 1], radius, fill=255)
    out = Image.new("RGBA", im.size, (0, 0, 0, 0))
    out.paste(im, (0, 0), m)
    return out


def font(size, serif=False):
    names = (["C:/Windows/Fonts/georgia.ttf", "/System/Library/Fonts/NewYork.ttf", "DejaVuSerif.ttf"] if serif
             else ["C:/Windows/Fonts/segoeui.ttf", "/System/Library/Fonts/SFNS.ttf", "DejaVuSans.ttf"])
    for f in names:
        try:
            return ImageFont.truetype(f, size)
        except OSError:
            continue
    return ImageFont.load_default()


def kelvin_bar(w, h):
    bar = Image.new("RGB", (w, h))
    stops = [tuple(int(c[i:i + 2], 16) for i in (1, 3, 5)) for c in (WARM, NEUTRAL, DAYLIGHT)]
    px = bar.load()
    for x in range(w):
        t = x / (w - 1)
        a, b, u = (stops[0], stops[1], t * 2) if t < .5 else (stops[1], stops[2], (t - .5) * 2)
        c = tuple(round(a[i] + (b[i] - a[i]) * u) for i in range(3))
        for y in range(h):
            px[x, y] = c
    return bar


def og_image(icon):
    W, H = 1200, 630
    im = Image.new("RGB", (W, H), GRAPHITE)
    d = ImageDraw.Draw(im)
    ph = Image.open(SAMPLES / "lake-autumn.jpg").convert("RGB")
    w, h = 520, 630
    s = max(w / ph.width, h / ph.height)
    ph = ph.resize((int(ph.width * s) + 1, int(ph.height * s) + 1), Image.LANCZOS)
    ph = ph.crop(((ph.width - w) // 2, 0, (ph.width - w) // 2 + w, h))
    im.paste(ph, (W - w, 0))
    ic = rounded(icon.resize((120, 120), Image.LANCZOS), 27)
    im.paste(ic, (72, 72), ic)
    d.text((72, 236), "Kelvara", font=font(92, True), fill=PAPER)
    d.text((72, 356), "RAW photo editor for iPhone and iPad", font=font(30), fill=ASH)
    im.paste(kelvin_bar(300, 3), (72, 420))
    d.text((72, 452), "Edited on your device. Never uploaded.", font=font(26), fill=PAPER)
    d.text((72, 520), "Free with ads, by Ecom Swift LLC", font=font(22), fill=ASH)
    im.save(OUT / "og-image.png", optimize=True)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "photos").mkdir(exist_ok=True)
    (OUT / "favicon.svg").write_text(mark_svg(bg=True, uid="fv"), encoding="utf-8")
    (OUT / "kelvara-mark.svg").write_text(mark_svg(bg=False, label="", uid="mk"), encoding="utf-8")
    icon = Image.open(ICON).convert("RGB")
    icon.resize((32, 32), Image.LANCZOS).save(OUT / "favicon-32.png")
    icon.resize((180, 180), Image.LANCZOS).save(OUT / "apple-touch-icon.png")
    icon.resize((512, 512), Image.LANCZOS).save(OUT / "icon-512.png", optimize=True)
    og_image(icon)
    for p in SITE_PHOTOS:
        ph = Image.open(SAMPLES / f"{p}.jpg").convert("RGB")
        if max(ph.size) > 1600:
            s = 1600 / max(ph.size)
            ph = ph.resize((round(ph.width * s), round(ph.height * s)), Image.LANCZOS)
        ph.save(OUT / "photos" / f"{p}.jpg", quality=80, optimize=True, progressive=True)
    print("assets written to", OUT)


if __name__ == "__main__":
    main()
