#!/usr/bin/env python3
"""Build tui/assets/r_logo.png from the two-tone R SVG layers.

Usage: generate-r-logo.py BODY.svg LEG.svg [OUT.png]
(layers: dwm-titus/assets/branding/rahuljangir-soft-notch-r-{body,leg}.svg)

The stipple is turned into a solid shape.
Output is a mask, not a picture: R = body coverage, G = leg coverage, B = 0,
alpha = 255. The TUI recolors it per theme (body = text color, leg = #B6482B).
Needs ImageMagick (magick) and Pillow.
"""
import subprocess, sys, tempfile
import numpy as np
from PIL import Image, ImageFilter

HEIGHT = 480


def render(svg):
    with tempfile.TemporaryDirectory() as t:
        out = f"{t}/a.png"
        subprocess.run(["magick", "-background", "none", "-density", "384", svg,
                        "-resize", "2048x2048", out], check=True)
        return np.asarray(Image.open(out).convert("RGBA"))[..., 3]


body, leg = render(sys.argv[1]), render(sys.argv[2])
box = Image.fromarray(np.maximum(body, leg)).point(lambda v: 255 if v > 8 else 0).getbbox()
size = (box[2] - box[0], box[3] - box[1])
scale = HEIGHT / size[1]
size = (round(size[0] * scale), HEIGHT)


def solid(plane):
    """The SVG is a stipple. Threshold it, close the gaps, and soften the edge."""
    img = Image.fromarray(plane).crop(box).resize(size, Image.LANCZOS).filter(ImageFilter.GaussianBlur(3))
    img = img.point(lambda v: 255 if v > 14 else 0)
    img = img.filter(ImageFilter.MaxFilter(11)).filter(ImageFilter.MinFilter(11))
    return img.filter(ImageFilter.GaussianBlur(1.5))


planes = [solid(p) for p in (body, leg)]
rgba = np.zeros((size[1], size[0], 4), np.uint8)
rgba[..., 0], rgba[..., 1], rgba[..., 3] = np.asarray(planes[0]), np.asarray(planes[1]), 255
Image.fromarray(rgba).save(sys.argv[3] if len(sys.argv) > 3 else "tui/assets/r_logo.png", optimize=True)
