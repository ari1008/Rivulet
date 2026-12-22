#!/usr/bin/env python3
"""Draws the standard app icon (the mosaic) for iOS and tvOS. Run from the repo root, then run Scripts/mac-icon.py.

Change the colours or TILES below and run it again: every size comes from here. The launch splash draws the same
mosaic from RivuletCore/Launch/LaunchMosaic.swift, so change that too (LaunchMosaicTests compares the two).
"""
from math import hypot

from PIL import Image, ImageDraw

INK = "#17142A"
AMBER, BLUE, CREAM, CORAL = "#FFB82E", "#4C86FF", "#F4F1E8", "#FF6A4D"

# On a 1024 canvas: x, y, width, height, corner radius, colour.
SCREEN = (182, 182, 424, 424, 64, AMBER)
TILES = [
    (634, 182, 208, 198, 54, BLUE),
    (634, 408, 208, 198, 54, CREAM),
    (182, 634, 198, 208, 54, CREAM),
    (408, 634, 434, 208, 54, CORAL),
]
PLAY = [(319, 301), (487, 394), (319, 487)]
PLAY_ROUNDING = 20

IOS = "RivuletiOS/Assets.xcassets/AppIcon.appiconset/Rivulet-iOS-1024.png"
TV = "Rivulet/Assets.xcassets/"
BRAND = TV + "App Icon & Top Shelf Image.brandassets/"
SUPERSAMPLE = 4


def layer(size, art, tiles=False, screen=False):
    """The chosen parts, transparent around them, with the art `art` pixels wide and centred on `size`."""
    width, height = size
    k = art * SUPERSAMPLE / 1024
    canvas = Image.new("RGBA", (round(1024 * k),) * 2)
    draw = ImageDraw.Draw(canvas)

    def tile(x, y, w, h, radius, colour):
        draw.rounded_rectangle((x * k, y * k, (x + w) * k, (y + h) * k), radius * k, fill=colour)

    if tiles:
        for spec in TILES:
            tile(*spec)
    if screen:
        tile(*SCREEN)
        cut_play(draw, k)
    canvas = canvas.resize((art, art), Image.LANCZOS)
    out = Image.new("RGBA", size)
    out.paste(canvas, ((width - art) // 2, (height - art) // 2))
    return out


def cut_play(draw, k):
    """Cuts the play triangle out of the screen, so the background shows through it."""
    clear, r = (0, 0, 0, 0), PLAY_ROUNDING * k
    points = [(x * k, y * k) for x, y in PLAY]
    draw.polygon(points, fill=clear)
    for (x1, y1), (x2, y2) in zip(points, points[1:] + points[:1]):
        length = hypot(x2 - x1, y2 - y1)
        dx, dy = (y2 - y1) * r / length, (x1 - x2) * r / length
        draw.polygon([(x1 + dx, y1 + dy), (x2 + dx, y2 + dy), (x2 - dx, y2 - dy), (x1 - dx, y1 - dy)], fill=clear)
        draw.ellipse((x1 - r, y1 - r, x1 + r, y1 + r), fill=clear)


def flat(size, art):
    out = Image.new("RGBA", size, INK)
    out.alpha_composite(layer(size, art, tiles=True, screen=True))
    return out.convert("RGB")


def stack(name, scales):
    """The three tvOS layers: the screen floats over the tiles, which float over the background."""
    for scale, size in scales.items():
        art = round(size[1] * 1.07)
        parts = {
            "Front": layer(size, art, screen=True),
            "Middle": layer(size, art, tiles=True),
            "Back": Image.new("RGB", size, INK),
        }
        for part, image in parts.items():
            image.save(f"{BRAND}{name}.imagestack/{part}.imagestacklayer/Content.imageset/{part.lower()}@{scale}x.png")


flat((1024, 1024), 1024).save(IOS)
stack("App Icon", {1: (400, 240), 2: (800, 480)})
stack("App Icon - App Store", {1: (1280, 768)})
flat((800, 480), 514).save(TV + "AppIconArt-standard.imageset/art@2x.png")
flat((1920, 720), 640).save(BRAND + "Top Shelf Image.imageset/topshelf-1920x720.png")
flat((3840, 1440), 1280).save(BRAND + "Top Shelf Image.imageset/topshelf-3840x1440.png")
flat((2320, 720), 640).save(BRAND + "Top Shelf Image Wide.imageset/topbar small.png")
flat((4640, 1440), 1280).save(BRAND + "Top Shelf Image Wide.imageset/topbar.png")
