#!/usr/bin/env python3
"""Check Luma's tile planner maths without a phone.

The Swift planner is TilePlanner.plan(width:height:frames:ceiling:). This script
repeats the same arithmetic and prints the peak bytes for the sizes Luma must
survive. It exits non-zero if a plan exceeds its ceiling.

This checks the arithmetic, not the device. A real peak-memory number needs a
run on the iPhone, and docs/ENGINE-NOTES.md says so.
"""

BYTES_PER_PIXEL = 8
MAX_TILE_WIDTH = 2048
MAX_TILE_HEIGHT = 512


def plan(width, height, frames, ceiling):
    # Inputs, the output, and two extra tile textures for a 6-7 frame mean.
    textures = max(1, frames) + 3
    budget_per_tile = max(1, ceiling // textures)
    max_pixels = max(1, budget_per_tile // BYTES_PER_PIXEL)

    tile_width = min(width, MAX_TILE_WIDTH)
    tile_height = min(height, MAX_TILE_HEIGHT)
    while tile_width * tile_height > max_pixels and tile_height > 32:
        tile_height //= 2
    while tile_width * tile_height > max_pixels and tile_width > 32:
        tile_width //= 2
    tile_width = max(32, min(tile_width, width))
    tile_height = max(32, min(tile_height, height))

    tiles = []
    y = 0
    while y < height:
        x = 0
        h = min(tile_height, height - y)
        while x < width:
            w = min(tile_width, width - x)
            tiles.append((x, y, w, h))
            x += w
        y += h
    return tiles


def peak_bytes(tiles, frames):
    if not tiles:
        return 0
    largest = max(tiles, key=lambda tile: tile[2] * tile[3])
    return largest[2] * largest[3] * BYTES_PER_PIXEL * (max(1, frames) + 3)


def main():
    ceiling = 512 * 1024 * 1024
    cases = [
        ("12 MP Bayer, 5 frames", 4000, 3000, 5),
        ("12 MP Bayer, 7 frames", 4000, 3000, 7),
        ("48 MP, 3 frames", 8064, 6048, 3),
        ("48 MP, 7 frames", 8064, 6048, 7),
    ]
    ok = True
    for name, width, height, frames in cases:
        tiles = plan(width, height, frames, ceiling)
        peak = peak_bytes(tiles, frames)
        fits = peak <= ceiling
        ok = ok and fits
        print(f"{name}: {len(tiles)} tiles, peak {peak / 1024 / 1024:.1f} MB, fits={fits}")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
