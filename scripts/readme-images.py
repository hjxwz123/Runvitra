#!/usr/bin/env python3
"""Build the README images from a CI `ui-snapshots` artifact.

    gh run download <run-id> -n ui-snapshots -D /tmp/shots
    python3 scripts/readme-images.py /tmp/shots

Writes docs/images/hero-{light,dark}.png and the gallery cards from the Chinese
screenshots (README.zh-CN.md), and docs/images/en/ from the English ones in
<shots>/en (README.md). A shot missing from en/ falls back to the Chinese one. Screenshots are
used at their native size (never upscaled); only rounded corners, a hairline
border and a shadow are added. Needs Pillow.
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "docs", "images")

PALETTE = {
    "dark": {"top": (27, 34, 78), "bottom": (9, 12, 32), "glow": (90, 110, 255), "glow_alpha": 70,
             "border": (255, 255, 255, 40), "shadow": 150},
    "light": {"top": (240, 243, 251), "bottom": (218, 224, 242), "glow": (150, 165, 255), "glow_alpha": 60,
              "border": (0, 0, 0, 34), "shadow": 70},
}


def background(size, theme):
    p = PALETTE[theme]
    w, h = size
    grad = Image.new("RGB", (1, h))
    for y in range(h):
        t = y / max(1, h - 1)
        grad.putpixel((0, y), tuple(round(p["top"][i] + (p["bottom"][i] - p["top"][i]) * t) for i in range(3)))
    img = grad.resize((w, h)).convert("RGBA")
    glow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse([-w * 0.15, -h * 0.35, w * 0.55, h * 0.55], fill=p["glow"] + (p["glow_alpha"],))
    img.alpha_composite(glow.filter(ImageFilter.GaussianBlur(min(w, h) * 0.12)))
    return img


def rounded(shot, radius, theme):
    """Round the corners (anti-aliased) and add a hairline border."""
    w, h = shot.size
    k = 4
    mask = Image.new("L", (w * k, h * k), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, w * k - 1, h * k - 1], radius * k, fill=255)
    mask = mask.resize((w, h), Image.LANCZOS)
    out = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    out.paste(shot.convert("RGBA"), (0, 0), mask)
    border = Image.new("RGBA", (w * k, h * k), (0, 0, 0, 0))
    ImageDraw.Draw(border).rounded_rectangle([0, 0, w * k - 1, h * k - 1], radius * k, outline=PALETTE[theme]["border"], width=k)
    out.alpha_composite(border.resize((w, h), Image.LANCZOS))
    return out


def place(canvas, shot, xy, theme, radius=11, blur=28, offset=18):
    w, h = shot.size
    shadow = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle(
        [xy[0], xy[1] + offset, xy[0] + w, xy[1] + h + offset], radius, fill=(0, 0, 0, PALETTE[theme]["shadow"]))
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(blur)))
    canvas.alpha_composite(rounded(shot, radius, theme), xy)


FALLBACK = None


def load(directory, name):
    # Prefer the window-server capture (real-*.png): cacheDisplay shots can't
    # draw Liquid Glass and show it as solid white in dark mode.
    for candidate in (os.path.join(directory, "real-" + name), os.path.join(directory, name)):
        if os.path.exists(candidate):
            return Image.open(candidate).convert("RGBA")
    return Image.open(os.path.join(FALLBACK, name)).convert("RGBA")


def hero(directory, theme):
    front = load(directory, f"processes-{theme}.png")
    back = load(directory, f"performance-{theme}.png")
    back = back.resize((round(back.width * 0.88), round(back.height * 0.88)), Image.LANCZOS)
    canvas = background((1500, 934), theme)
    place(canvas, back, (1500 - back.width - 70, 60), theme, radius=10)
    place(canvas, front, (70, 934 - front.height - 60), theme)
    canvas.convert("RGB").save(os.path.join(OUT, f"hero-{theme}.png"), optimize=True)


def card(shots, theme, size, name):
    canvas = background(size, theme)
    total = sum(s.width for s in shots) + 48 * (len(shots) - 1)
    x = (size[0] - total) // 2
    for s in shots:
        place(canvas, s, (x, (size[1] - s.height) // 2 - 8), theme, blur=22, offset=14)
        x += s.width + 48
    canvas.convert("RGB").save(os.path.join(OUT, name), optimize=True)


def main():
    global OUT, FALLBACK
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    base = sys.argv[1]
    root_out = OUT
    sets = [(base, root_out, None)]
    if os.path.isdir(os.path.join(base, "en")):
        sets.append((os.path.join(base, "en"), os.path.join(root_out, "en"), base))
    for d, OUT, FALLBACK in sets:
        build(d)


def build(d):
    os.makedirs(OUT, exist_ok=True)
    for theme in ("light", "dark"):
        hero(d, theme)
    card([load(d, "performance-dark.png")], "dark", (1280, 800), "performance.png")
    card([load(d, "inspector-memory-light.png")], "light", (1280, 800), "inspector.png")
    card([load(d, "lens-memory-light.png")], "light", (1280, 800), "memory.png")
    card([load(d, "filter-recent-apps-light.png")], "light", (1280, 800), "recent-apps.png")
    card([load(d, "processes-port-search-light.png")], "light", (1280, 800), "ports.png")
    card([load(d, "settings-appearance-light.png")], "light", (1280, 800), "settings.png")
    card([load(d, "about-dark.png")], "dark", (1280, 800), "about.png")
    # 风扇截图只用真机数据；CI 虚拟机上的预览数据不放进 README。
    if os.path.exists(os.path.join(d, "performance-fans-dark.png")) and FALLBACK is None:
        card([load(d, "performance-fans-dark.png")], "dark", (1280, 800), "fans.png")
    panels = [load(d, "menubar-panel-light.png")]
    if os.path.exists(os.path.join(d, "menubar-panel-dark.png")):
        panels.append(load(d, "menubar-panel-dark.png"))
    card(panels, "dark", (800, 500), "menubar.png")


if __name__ == "__main__":
    main()
