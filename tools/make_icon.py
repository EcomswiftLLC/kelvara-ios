"""Draws the Kelvara app icon ("Kelvin Iris").

Design philosophy, in short: a darkroom object, not an illustration. One aperture ring floats on deep, neutral
graphite. Its nine blades are cut along gentle spirals, the way a lens iris overlaps, and the ring's colour runs
through the Kelvin scale: tungsten warmth at the lower left, a neutral paper white across the middle, daylight blue at
the upper right. White balance is the first decision of every RAW development, so the colour of the ring is the
subject. A single paper-coloured dot sits in the centre: the point of focus, the neutral reference. Depth comes from
light, not effects: each blade carries a faint shadow where the next one overlaps it, the ring has a soft inner bevel,
and a low bloom of its own colour falls on the graphite. No text, no transparency, full-bleed square (iOS rounds the
corners). Readable down to 29 px because the mark is one ring and one dot.

Run: python tools/make_icon.py [--preview path/to/preview.png]
Writes AppIcon-1024.png (default), AppIcon-1024-dark.png (dark mode, deeper ground, less bloom) and
AppIcon-1024-tinted.png (grayscale on black, for the iOS tinted appearance) into the asset catalog.
Deterministic: no randomness except a fixed-seed grain, no downloads. Needs Pillow and numpy.
"""
import math
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "Sources/Resources/Assets.xcassets/AppIcon.appiconset"

S = 3072                     # supersampled canvas
FINAL = 1024

GRAPHITE = np.array((17, 17, 17), np.float32)     # #111111
SLATE = np.array((27, 27, 28), np.float32)        # #1B1B1C
RAISED = np.array((38, 38, 40), np.float32)       # #262628
PAPER = np.array((236, 235, 232), np.float32)     # #ECEBE8
WARM = np.array((240, 164, 90), np.float32)       # #F0A45A
NEUTRAL = np.array((237, 230, 214), np.float32)   # #EDE6D6
DAYLIGHT = np.array((143, 184, 232), np.float32)  # #8FB8E8

R_OUT = 0.335                # ring outer radius, fraction of S
R_IN = 0.205                 # ring inner radius
BLADES = 9
TWIST = 0.95                 # radians the blade cut turns from inner to outer edge
GAP = 0.0040                 # gap between blades, fraction of S
DOT = 0.036                  # centre dot radius


def kelvin(t):
    """t in [0, 1]: warm -> neutral -> daylight, smooth through the middle."""
    t = np.clip(t, 0, 1)[..., None]
    a = np.clip(t / 0.5, 0, 1)
    b = np.clip((t - 0.5) / 0.5, 0, 1)
    a = a * a * (3 - 2 * a)
    b = b * b * (3 - 2 * b)
    lo = WARM + (NEUTRAL - WARM) * a
    return np.where(t < 0.5, lo, NEUTRAL + (DAYLIGHT - NEUTRAL) * b)


def to_gray(rgb):
    return rgb @ np.array([0.299, 0.587, 0.114], np.float32)


def compose(variant):
    mono = variant == "tinted"
    yy, xx = np.mgrid[0:S, 0:S].astype(np.float32)
    cx = cy = (S - 1) / 2
    dx, dy = xx - cx, yy - cy
    r = np.sqrt(dx * dx + dy * dy)
    theta = np.arctan2(dy, dx)

    # ground: graphite with a soft lift above centre (default), deeper and flatter for dark mode, black for tinted
    if mono:
        canvas = np.zeros((S, S, 3), np.float32)
    else:
        inner, outer = (RAISED, GRAPHITE) if variant == "light" else (SLATE, np.array((9, 9, 10), np.float32))
        d = np.sqrt(dx ** 2 + (dy + S * 0.10) ** 2) / (S * 0.78)
        k = (np.clip(1 - d, 0, 1) ** 1.8)[..., None]
        canvas = outer + (inner - outer) * k

    ro, ri = R_OUT * S, R_IN * S
    aa = 1.6                                           # anti-alias width in px at supersample
    ring = np.clip((ro - r) / aa + 0.5, 0, 1) * np.clip((r - ri) / aa + 0.5, 0, 1)
    rn = np.clip((r - ri) / (ro - ri), 0, 1)           # 0 inner edge, 1 outer edge

    # Kelvin colour along the lower-left -> upper-right diagonal
    diag = ((dx - dy) / math.sqrt(2)) / (ro * 2) + 0.5
    col = kelvin(diag)

    # blades: spiral coordinate, cut where u wraps
    period = 2 * math.pi / BLADES
    spiral = theta + TWIST * rn + 0.35
    u = np.mod(spiral, period) / period                 # 0..1 across a blade
    gap_px = GAP * S
    dist_cut = np.minimum(u, 1 - u) * period * np.maximum(r, 1) * math.cos(math.atan(TWIST * ri / (ro - ri)) * 0.6)
    cut = np.clip((dist_cut - gap_px / 2) / aa + 0.5, 0, 1)
    # overlap shading: each blade is lit at its leading edge and falls into the next blade's shadow
    shade = 1.06 - 0.20 * (u ** 1.4)
    # bevel: a lighter rim on the outer edge, a darker lip on the inner edge
    bevel = 1 + 0.10 * np.clip((rn - 0.80) / 0.20, 0, 1) - 0.16 * np.clip((0.22 - rn) / 0.22, 0, 1)
    # one key light from the upper left
    light = 1 + 0.07 * (-(dx + dy) / (math.sqrt(2) * ro)).clip(-1, 1)
    blade_col = col * (0.94 * shade * bevel * light)[..., None]

    if mono:
        g = to_gray(col) * shade * bevel * light
        g = 0.55 * g + 0.45 * 255 * (0.55 + 0.45 * (1 - np.abs(diag - 0.5) * 1.2))
        blade_col = np.repeat(g[..., None], 3, axis=2)

    # bloom of the ring's own colour onto the ground
    if not mono:
        ring_d = np.maximum(r - ro, 0) + np.maximum(ri - r, 0)
        bloom_amt = 0.16 if variant == "light" else 0.10
        bloom = (np.exp(-(ring_d / (S * 0.055)) ** 2) * bloom_amt * (1 - ring))[..., None]
        canvas = canvas + (col - canvas) * bloom * 0.6

    m = (ring * cut)[..., None]
    canvas = canvas * (1 - m) + np.clip(blade_col, 0, 255) * m
    # the gaps read as deep shadow inside the ring
    gaps = (ring * (1 - cut))[..., None]
    canvas = canvas * (1 - gaps * 0.42)

    # inner well: slightly darker than the ground, so the dot sits in a recess
    well = np.clip((ri - r) / aa + 0.5, 0, 1)[..., None]
    well_shade = 0.80 + 0.20 * np.clip(r / ri, 0, 1) ** 2
    # the ring sits above the well and casts a soft inner shadow on it
    well_shade = well_shade * (1 - 0.38 * np.exp(-((ri - r).clip(0) / (S * 0.022)) ** 2))
    canvas = canvas * (1 - well) + canvas * well_shade[..., None] * well

    # centre dot with a faint drop shadow
    dr = DOT * S
    sh = np.exp(-((np.sqrt(dx ** 2 + (dy - S * 0.006) ** 2) - dr) / (S * 0.012)).clip(0) ** 2)[..., None] * 0.45
    canvas = canvas * (1 - sh * (r > dr)[..., None])
    dot = np.clip((dr - r) / aa + 0.5, 0, 1)[..., None]
    dot_col = np.array((255, 255, 255), np.float32) if mono else PAPER
    dot_col = dot_col * (1 + 0.04 * (-(dy) / dr).clip(-1, 1))[..., None]
    canvas = canvas * (1 - dot) + np.clip(dot_col, 0, 255) * dot

    img = Image.fromarray(np.clip(canvas, 0, 255).astype(np.uint8), "RGB").resize((FINAL, FINAL), Image.LANCZOS)
    if not mono:
        # fixed-seed fine grain against banding in the dark gradient
        rng = np.random.default_rng(1024)
        a = np.asarray(img, np.float32) + rng.normal(0, 0.9, (FINAL, FINAL, 1)).astype(np.float32)
        img = Image.fromarray(np.clip(a, 0, 255).round().astype(np.uint8), "RGB")
    return img


def preview(icons, path):
    sizes = [180, 120, 80, 60, 40, 29]
    sheet = Image.new("RGB", (1100, 620), (36, 36, 38))
    x = 30
    for im in icons.values():
        big = im.resize((320, 320), Image.LANCZOS)
        mask = Image.new("L", (320, 320), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, 319, 319], 72, fill=255)
        sheet.paste(big, (x, 30), mask)
        sx = x
        for s in sizes:
            if sx + s > x + 330:
                break
            sm = im.resize((s, s), Image.LANCZOS)
            mk = Image.new("L", (s, s), 0)
            ImageDraw.Draw(mk).rounded_rectangle([0, 0, s - 1, s - 1], int(s * 0.2237), fill=255)
            sheet.paste(sm, (sx, 380), mk)
            sx += s + 14
        x += 360
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    sheet.save(path)
    print("wrote", path)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    icons = {}
    for variant, fname in (("light", "AppIcon-1024.png"), ("dark", "AppIcon-1024-dark.png"), ("tinted", "AppIcon-1024-tinted.png")):
        im = compose(variant)
        im.save(OUT / fname, optimize=True)
        icons[variant] = im
        print("wrote", OUT / fname)
    if "--preview" in sys.argv:
        preview(icons, sys.argv[sys.argv.index("--preview") + 1])


if __name__ == "__main__":
    main()
