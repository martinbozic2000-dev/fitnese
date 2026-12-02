#!/usr/bin/env python3
"""Draws the Fitnese app icon: a white italic "F" over a barbell, on an orange-to-amber rounded tile on near-black.

Writes a 1024 x 1024 RGB PNG (no alpha, as the App Store requires) to every path given. Needs Pillow.

    python3 scripts/make-fitnese-icon.py \
        ios/GymRollins/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png \
        ios/GymRollinsWatch/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FONT = os.path.join(ROOT, 'ios/GymRollins/Resources/Fonts/BarlowCondensed-ExtraBoldItalic.ttf')
S = 2048  # drawn at 2x, then downsampled

BACKGROUND = (12, 12, 16)
TOP = (255, 168, 64)      # amber
BOTTOM = (240, 84, 36)    # orange
TEXT = (250, 250, 252)
SHADOW = (90, 30, 10)


def vertical_gradient(top, bottom):
    mask = Image.linear_gradient('L').resize((S, S))
    return Image.composite(Image.new('RGB', (S, S), bottom), Image.new('RGB', (S, S), top), mask)


def rounded_mask(inset: int, radius: int) -> Image.Image:
    mask = Image.new('L', (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle((inset, inset, S - inset, S - inset), radius=radius, fill=255)
    return mask


def barbell(draw: ImageDraw.ImageDraw, y: int, color) -> None:
    """A flat barbell across the tile: bar, two plates per side, collars."""
    cx = S // 2
    draw.rounded_rectangle((cx - 760, y - 26, cx + 760, y + 26), radius=26, fill=color)
    for side in (-1, 1):
        for offset, half_h, w in ((560, 230, 70), (650, 170, 60)):
            x = cx + side * offset
            draw.rounded_rectangle((x - w // 2, y - half_h, x + w // 2, y + half_h), radius=24, fill=color)


def main(paths: list[str]) -> None:
    img = Image.new('RGB', (S, S), BACKGROUND)
    tile = vertical_gradient(TOP, BOTTOM)
    img.paste(tile, (0, 0), rounded_mask(0, 0))  # full bleed: iOS rounds the corners itself

    layer = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    barbell(draw, int(S * 0.70), (255, 255, 255, 120))

    font = ImageFont.truetype(FONT, 1500)
    box = draw.textbbox((0, 0), 'F', font=font)
    w, h = box[2] - box[0], box[3] - box[1]
    x = (S - w) // 2 - box[0] - 20
    y = (S - h) // 2 - box[1] - 120

    shadow = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).text((x + 30, y + 40), 'F', font=font, fill=SHADOW + (150,))
    layer = Image.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(28)), layer)
    ImageDraw.Draw(layer).text((x, y), 'F', font=font, fill=TEXT + (255,))

    out = Image.alpha_composite(img.convert('RGBA'), layer).convert('RGB').resize((1024, 1024), Image.LANCZOS)
    for path in paths:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        out.save(path, 'PNG')


if __name__ == '__main__':
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    main(sys.argv[1:])
