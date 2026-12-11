#!/usr/bin/env python3
"""Generate the TaskScope logo.

The mark is a magnifying lens. Its rim is a ring split into four arcs that use the
app's metric colours (CPU blue, memory purple, disk green, network orange). Inside
the glass a live pulse line spikes.

    python3 scripts/logo.py          # write the SVG sources in assets/logo/
    python3 scripts/logo.py --png    # also render Resources/AppIcon.iconset (needs Chrome + Pillow)

The SVG files are the source of truth; the PNGs in Resources/AppIcon.iconset are
committed so the macOS build only has to run `iconutil`.
"""
import math
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "assets", "logo")
ICONSET = os.path.join(ROOT, "Resources", "AppIcon.iconset")

C = (456.0, 456.0)          # lens centre on the 1024 canvas
SEGMENTS = [                # (start°, end°, light, dark) clockwise from 12 o'clock
    (4, 118, "#7CB8FF", "#2F6BFF"),    # CPU
    (124, 212, "#D9A6FF", "#8B3DFF"),  # memory
    (218, 282, "#6EF0A0", "#13B85C"),  # disk
    (288, 356, "#FFD36B", "#FF8A1F"),  # network
]


def f(v):
    return f"{v:.1f}".rstrip("0").rstrip(".")


def polar(r, deg, c=C):
    t = math.radians(deg)
    return c[0] + r * math.sin(t), c[1] - r * math.cos(t)


def squircle(cx=512, cy=512, half=412, n=5.0, steps=720):
    pts = []
    for i in range(steps):
        t = 2 * math.pi * i / steps
        ct, st = math.cos(t), math.sin(t)
        x = cx + half * math.copysign(abs(ct) ** (2 / n), ct)
        y = cy + half * math.copysign(abs(st) ** (2 / n), st)
        pts.append(f"{f(x)},{f(y)}")
    return "M" + " L".join(pts) + " Z"


def arc(r, a0, a1):
    x0, y0 = polar(r, a0)
    x1, y1 = polar(r, a1)
    large = 1 if (a1 - a0) % 360 > 180 else 0
    return f"M{f(x0)},{f(y0)} A{f(r)},{f(r)} 0 {large} 1 {f(x1)},{f(y1)}"


def pulse_points(small):
    if small:
        return [(220, 486), (330, 486), (418, 316), (474, 600), (528, 430), (570, 486), (700, 486)]
    return [(220, 480), (300, 480), (326, 454), (352, 498), (378, 474), (404, 474),
            (432, 330), (464, 592), (494, 410), (518, 474), (552, 474), (576, 446),
            (602, 490), (626, 474), (700, 474)]


def build(small=False):
    ring_r = 214 if small else 218
    ring_w = 72 if small else 54
    outer = ring_r + ring_w / 2
    inner = ring_r - ring_w / 2
    pts = pulse_points(small)
    line = "M" + " L".join(f"{x},{y}" for x, y in pts)
    area = line + f" L{pts[-1][0]},720 L{pts[0][0]},720 Z"
    handle_w = 104 if small else 88
    handle_end = 468

    out = []
    a = out.append
    a('<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">')
    a("<title>TaskScope</title>")
    a("<defs>")
    a(f'<path id="body" d="{squircle()}"/>')
    a('<linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">'
      '<stop offset="0" stop-color="#2B3A7A"/><stop offset="0.5" stop-color="#151C45"/>'
      '<stop offset="1" stop-color="#090D22"/></linearGradient>')
    a(f'<radialGradient id="glow" cx="{f(C[0])}" cy="{f(C[1])}" r="420" gradientUnits="userSpaceOnUse">'
      '<stop offset="0" stop-color="#6F8CFF" stop-opacity="0.55"/>'
      '<stop offset="0.6" stop-color="#4A5CFF" stop-opacity="0.12"/>'
      '<stop offset="1" stop-color="#4A5CFF" stop-opacity="0"/></radialGradient>')
    a('<linearGradient id="rim" x1="0" y1="0" x2="0" y2="1">'
      '<stop offset="0" stop-color="#FFFFFF" stop-opacity="0.35"/>'
      '<stop offset="0.35" stop-color="#FFFFFF" stop-opacity="0"/></linearGradient>')
    a(f'<radialGradient id="glass" cx="{f(C[0] - 50)}" cy="{f(C[1] - 70)}" r="{f(inner + 60)}" gradientUnits="userSpaceOnUse">'
      '<stop offset="0" stop-color="#22357F"/><stop offset="1" stop-color="#070B26"/></radialGradient>')
    a(f'<linearGradient id="area" x1="0" y1="320" x2="0" y2="660" gradientUnits="userSpaceOnUse">'
      '<stop offset="0" stop-color="#5EE7FF" stop-opacity="0.45"/>'
      '<stop offset="1" stop-color="#5EE7FF" stop-opacity="0"/></linearGradient>')
    a(f'<linearGradient id="line" x1="{pts[0][0]}" y1="0" x2="{pts[-1][0]}" y2="0" gradientUnits="userSpaceOnUse">'
      '<stop offset="0" stop-color="#5EE7FF"/><stop offset="0.5" stop-color="#FFFFFF"/>'
      '<stop offset="1" stop-color="#B9A8FF"/></linearGradient>')
    a(f'<linearGradient id="grip" x1="0" y1="{-handle_w / 2}" x2="0" y2="{handle_w / 2}" gradientUnits="userSpaceOnUse">'
      '<stop offset="0" stop-color="#FAFBFF"/><stop offset="0.45" stop-color="#CDD3E4"/>'
      '<stop offset="1" stop-color="#7C849C"/></linearGradient>')
    a(f'<linearGradient id="collar" x1="0" y1="{-handle_w / 2 - 8}" x2="0" y2="{handle_w / 2 + 8}" gradientUnits="userSpaceOnUse">'
      '<stop offset="0" stop-color="#6B7590"/><stop offset="1" stop-color="#262B3D"/></linearGradient>')
    for i, (a0, a1, light, dark) in enumerate(SEGMENTS):
        x0, y0 = polar(ring_r, a0)
        x1, y1 = polar(ring_r, a1)
        a(f'<linearGradient id="seg{i}" x1="{f(x0)}" y1="{f(y0)}" x2="{f(x1)}" y2="{f(y1)}" gradientUnits="userSpaceOnUse">'
          f'<stop offset="0" stop-color="{light}"/><stop offset="1" stop-color="{dark}"/></linearGradient>')
    a(f'<clipPath id="lens"><circle cx="{f(C[0])}" cy="{f(C[1])}" r="{f(inner)}"/></clipPath>')
    a('<clipPath id="inside"><use href="#body"/></clipPath>')
    a('<filter id="shadow" x="-20%" y="-20%" width="140%" height="140%">'
      '<feGaussianBlur in="SourceAlpha" stdDeviation="14"/><feOffset dy="12"/>'
      '<feComponentTransfer><feFuncA type="linear" slope="0.38"/></feComponentTransfer>'
      '<feMerge><feMergeNode/><feMergeNode in="SourceGraphic"/></feMerge></filter>')
    a('<filter id="blur" x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation="12"/></filter>')
    a('<filter id="soft" x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation="22"/></filter>')
    a("</defs>")

    # Body
    a('<g filter="url(#shadow)"><use href="#body" fill="url(#bg)"/></g>')
    a('<g clip-path="url(#inside)">')
    a('<rect width="1024" height="1024" fill="url(#glow)"/>')

    # Handle (under the ring)
    a(f'<g transform="translate({f(C[0])} {f(C[1])}) rotate(45)">')
    a(f'<rect x="{inner + 20}" y="{-handle_w / 2 + 10}" width="{handle_end - inner}" height="{handle_w}" rx="{handle_w / 2}" fill="#000" opacity="0.35" filter="url(#soft)"/>')
    a(f'<rect x="{inner + 10}" y="{-handle_w / 2}" width="{handle_end - inner - 10}" height="{handle_w}" rx="{handle_w / 2}" fill="url(#grip)"/>')
    a(f'<rect x="{inner + 10}" y="{-handle_w / 2 - 8}" width="{outer - inner + 46}" height="{handle_w + 16}" rx="18" fill="url(#collar)"/>')
    if not small:
        a(f'<rect x="{outer + 70}" y="{-handle_w / 2 + 12}" width="{handle_end - outer - 110}" height="10" rx="5" fill="#FFFFFF" opacity="0.55"/>')
    a("</g>")

    # Glass
    a(f'<circle cx="{f(C[0])}" cy="{f(C[1])}" r="{f(inner)}" fill="url(#glass)"/>')
    a('<g clip-path="url(#lens)">')
    if not small:
        for d in (-96, 0, 96):
            a(f'<line x1="{f(C[0] - inner)}" y1="{f(C[1] + d)}" x2="{f(C[0] + inner)}" y2="{f(C[1] + d)}" stroke="#FFFFFF" stroke-opacity="0.07" stroke-width="3"/>')
            a(f'<line x1="{f(C[0] + d)}" y1="{f(C[1] - inner)}" x2="{f(C[0] + d)}" y2="{f(C[1] + inner)}" stroke="#FFFFFF" stroke-opacity="0.07" stroke-width="3"/>')
    a(f'<path d="{area}" fill="url(#area)"/>')
    a(f'<path d="{line}" fill="none" stroke="#38C8FF" stroke-opacity="0.75" stroke-width="{48 if small else 36}" stroke-linejoin="round" stroke-linecap="round" filter="url(#blur)"/>')
    a(f'<path d="{line}" fill="none" stroke="url(#line)" stroke-width="{36 if small else 20}" stroke-linejoin="round" stroke-linecap="round"/>')
    if not small:
        a(f'<path d="{arc(inner - 26, 292, 346)}" fill="none" stroke="#FFFFFF" stroke-opacity="0.22" stroke-width="12" stroke-linecap="round"/>')
    a("</g>")

    # Ring
    a(f'<circle cx="{f(C[0])}" cy="{f(C[1])}" r="{f(ring_r)}" fill="none" stroke="#050817" stroke-opacity="0.7" stroke-width="{ring_w + 10}"/>')
    for i, (a0, a1, _, _) in enumerate(SEGMENTS):
        a(f'<path d="{arc(ring_r, a0, a1)}" fill="none" stroke="url(#seg{i})" stroke-width="{ring_w}"/>')
    if not small:
        a(f'<circle cx="{f(C[0])}" cy="{f(C[1])}" r="{f(outer - 1)}" fill="none" stroke="#FFFFFF" stroke-opacity="0.18" stroke-width="2"/>')
        a(f'<circle cx="{f(C[0])}" cy="{f(C[1])}" r="{f(inner + 1)}" fill="none" stroke="#000000" stroke-opacity="0.45" stroke-width="3"/>')
    a("</g>")

    # Edge highlight
    a('<use href="#body" fill="none" stroke="url(#rim)" stroke-width="4" clip-path="url(#inside)"/>')
    a("</svg>")
    return "\n".join(out) + "\n"


def render_pngs():
    chrome = shutil.which("google-chrome") or shutil.which("chromium") or shutil.which("chromium-browser")
    if not chrome:
        sys.exit("Chrome or Chromium is needed to render PNGs")
    from PIL import Image

    def shoot(svg_path, png_path):
        subprocess.run([
            chrome, "--headless=new", "--no-sandbox", "--disable-gpu", "--hide-scrollbars",
            "--default-background-color=00000000", "--window-size=1024,1024",
            f"--screenshot={png_path}", "file://" + svg_path,
        ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    with tempfile.TemporaryDirectory() as tmp:
        full = os.path.join(tmp, "full.png")
        small = os.path.join(tmp, "small.png")
        shoot(os.path.join(ASSETS, "icon.svg"), full)
        shoot(os.path.join(ASSETS, "icon-small.svg"), small)
        images = {"full": Image.open(full).convert("RGBA"), "small": Image.open(small).convert("RGBA")}
        os.makedirs(ICONSET, exist_ok=True)
        for points in (16, 32, 128, 256, 512):
            for scale in (1, 2):
                px = points * scale
                source = images["small" if px <= 32 else "full"]
                name = f"icon_{points}x{points}{'@2x' if scale == 2 else ''}.png"
                img = source if px == 1024 else source.resize((px, px), Image.LANCZOS)
                img.save(os.path.join(ICONSET, name), optimize=True)
        images["full"].resize((512, 512), Image.LANCZOS).save(os.path.join(ASSETS, "icon-512.png"), optimize=True)


def main():
    os.makedirs(ASSETS, exist_ok=True)
    with open(os.path.join(ASSETS, "icon.svg"), "w") as fh:
        fh.write(build(small=False))
    with open(os.path.join(ASSETS, "icon-small.svg"), "w") as fh:
        fh.write(build(small=True))
    if "--png" in sys.argv:
        render_pngs()


if __name__ == "__main__":
    main()
