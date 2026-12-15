#!/usr/bin/env python3
"""Draws the Luma app icon, with no dependencies.

Usage:  python3 Tools/make_icon.py

Writes three 1024 PNG files to Luma/Assets.xcassets/AppIcon.appiconset:
AppIcon1024.png (light), AppIcon1024-dark.png and AppIcon1024-tinted.png.
The icons are drawn rather than stored so the repository stays text-only.
"""
import math
import os
import struct
import zlib

SIZE = 1024
CENTER = 512.0
RADIUS = 296.0
HALF_WIDTH = 40.0

ASSET_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                         "..", "Luma", "Assets.xcassets", "AppIcon.appiconset")

# One palette per appearance: background top and bottom, ring start and end, glow.
VARIANTS = [
    ("AppIcon1024.png", {
        "bg_top": (0xFF, 0xFC, 0xF7),
        "bg_bottom": (0xF2, 0xDF, 0xCC),
        "from": (0xFF, 0x7A, 0x2F),
        "to": (0xE0, 0x3B, 0x63),
        "glow": (0xFF, 0xA4, 0x5C),
        "glow_alpha": 0.16,
        "rim_alpha": 0.50,
        "track_alpha": 0.12,
        "dot": (0x1B, 0x12, 0x0C),
    }),
    ("AppIcon1024-dark.png", {
        "bg_top": (0x14, 0x11, 0x10),
        "bg_bottom": (0x03, 0x04, 0x06),
        "from": (0xFF, 0xB0, 0x6B),
        "to": (0xFF, 0x4D, 0x6D),
        "glow": (0xFF, 0x7A, 0x2F),
        "glow_alpha": 0.30,
        "rim_alpha": 0.55,
        "track_alpha": 0.16,
        "dot": (0xFF, 0xF3, 0xE8),
    }),
    ("AppIcon1024-tinted.png", {
        "bg_top": (0x1A, 0x1A, 0x1A),
        "bg_bottom": (0x05, 0x05, 0x05),
        "from": (0xFF, 0xFF, 0xFF),
        "to": (0xD8, 0xD8, 0xD8),
        "glow": (0xFF, 0xFF, 0xFF),
        "glow_alpha": 0.10,
        "rim_alpha": 0.30,
        "track_alpha": 0.20,
        "dot": (0xFF, 0xFF, 0xFF),
    }),
]


def smoothstep(edge0, edge1, x):
    t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)


def mix(a, b, t):
    return (a[0] + (b[0] - a[0]) * t,
            a[1] + (b[1] - a[1]) * t,
            a[2] + (b[2] - a[2]) * t)


def over(base, colour, alpha):
    return mix(base, colour, max(0.0, min(1.0, alpha)))


def background(x, y, palette):
    colour = mix(palette["bg_top"], palette["bg_bottom"], (y / SIZE) ** 0.9)
    dx = (x - 640) / 600.0
    dy = (y - 320) / 600.0
    glow = smoothstep(1.0, 0.0, math.sqrt(dx * dx + dy * dy)) ** 2
    return over(colour, palette["glow"], palette["glow_alpha"] * glow)


def shade(x, y, palette):
    colour = background(x, y, palette)
    dx = x - CENTER
    dy = y - CENTER
    distance = math.hypot(dx, dy)
    angle = math.degrees(math.atan2(dy, dx)) % 360.0

    # A ring with a 40 degree opening at the lower right, like a lens barrel.
    band = abs(distance - RADIUS)
    ring = 1.0 - smoothstep(HALF_WIDTH - 1.0, HALF_WIDTH + 1.0, band)
    gap = 1.0 - smoothstep(0.9, 1.4, 1.0 - abs(((angle - 320.0 + 180.0) % 360.0) - 180.0) / 26.0)
    filled = ring * (1.0 - gap)

    t = max(0.0, min(1.0, ((x - 216.0) + (y - 216.0)) / 1180.0))
    ring_colour = mix(palette["from"], palette["to"], t)

    # A soft inner shadow, then a bright specular rim on the upper left.
    inner_shadow = smoothstep(0.0, 1.0, 1.0 - abs(band - (HALF_WIDTH - 13.0)) / 11.0)
    ink = (0x2A, 0x12, 0x08) if palette["bg_top"][0] < 0x80 else (0x2A, 0x1C, 0x12)
    ring_colour = over(ring_colour, ink, 0.20 * inner_shadow)

    rim = smoothstep(0.0, 1.0, 1.0 - abs(band - (HALF_WIDTH - 3.0)) / 6.0)
    rim_angle = smoothstep(0.0, 1.0, math.cos(math.radians(angle - 215.0)))
    ring_colour = over(ring_colour, (0xFF, 0xFF, 0xFF), palette["rim_alpha"] * rim * max(0.0, rim_angle))

    colour = over(colour, ring_colour, filled)
    colour = over(colour, (0xFF, 0xFF, 0xFF), palette["track_alpha"] * ring * gap)

    # The light in the middle: a lens aperture, with a small glass highlight.
    halo = (1.0 - smoothstep(96.0, 190.0, distance)) ** 1.6
    colour = over(colour, palette["from"], 0.22 * halo)
    core = 1.0 - smoothstep(52.0, 56.0, distance)
    lit = mix(palette["from"], (0xFF, 0xFF, 0xFF), 0.55)
    colour = over(colour, lit, 0.9 * core)
    dot = 1.0 - smoothstep(15.0, 17.0, math.hypot(x - CENTER, y - CENTER))
    colour = over(colour, palette["dot"], 0.55 * dot)

    return tuple(int(round(max(0.0, min(255.0, channel)))) for channel in colour)


def render(palette):
    rows = []
    for y in range(SIZE):
        row = bytearray()
        previous = (0, 0, 0)
        row.append(1)  # PNG filter: Sub
        for x in range(SIZE):
            pixel = shade(float(x) + 0.5, float(y) + 0.5, palette)
            row.extend(((pixel[0] - previous[0]) & 0xFF,
                        (pixel[1] - previous[1]) & 0xFF,
                        (pixel[2] - previous[2]) & 0xFF))
            previous = pixel
        rows.append(bytes(row))
    return b"".join(rows)


def chunk(kind, data):
    return (struct.pack(">I", len(data)) + kind + data
            + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF))


def main():
    os.makedirs(ASSET_DIR, exist_ok=True)
    for filename, palette in VARIANTS:
        header = struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0)
        png = (b"\x89PNG\r\n\x1a\n"
               + chunk(b"IHDR", header)
               + chunk(b"IDAT", zlib.compress(render(palette), 9))
               + chunk(b"IEND", b""))
        path = os.path.join(ASSET_DIR, filename)
        with open(path, "wb") as handle:
            handle.write(png)
        print("wrote", os.path.normpath(path), len(png), "bytes")


if __name__ == "__main__":
    main()
