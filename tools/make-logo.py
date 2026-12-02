"""Builds the torpedo logo files from packages/shared/assets/torpedo.svg (the one source of the logo).

The torpedo is drawn from the SVG path at high resolution (cubic curves sampled into a polygon) and
scaled down, so the edges are smooth at every size. Outputs:
    companion/build/icon.png   512x512, the torpedo on a dark rounded square
    companion/build/icon.ico   16, 24, 32, 48, 64, 128 and 256 px (the tray, the notifications, the installer)
    site/public/icon.png       the same 512 picture (favicon, app icon)
    site/public/og.png         1200x630 link preview: the torpedo and the wordmark, the T in orange

Usage (Python 3 + Pillow):
    python tools/make-logo.py
"""
import re
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
SVG = ROOT / "packages" / "shared" / "assets" / "torpedo.svg"
FONT = ROOT / "AuctionDetonator" / "Media" / "Fonts" / "Inter-SemiBold.ttf"

ORANGE = "#ff9a1f"
EYE = "#1a1206"
TILE = "#1a1a1a"
OG_BACKGROUND = "#121212"
OG_TEXT = "#e8e6e1"
SUPER = 4  # draw at 4x and shrink: smooth edges


def read_svg(path: Path) -> tuple[str, tuple[float, float, float]]:
    """The torpedo path and the eye (cx, cy, r) of the SVG file."""
    svg = path.read_text(encoding="utf-8")
    body = re.search(r'<path d="([^"]+)"', svg).group(1)
    circle = svg.split("<circle")[1]
    eye = tuple(float(re.search(rf'{k}="([\d.]+)"', circle).group(1)) for k in ("cx", "cy", "r"))
    return body, eye


def cubic(p0, p1, p2, p3, steps=48):
    """Points along a cubic Bezier curve (the first point left out: the previous segment ends there)."""
    pts = []
    for i in range(1, steps + 1):
        t = i / steps
        u = 1 - t
        pts.append((
            u**3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t**3 * p3[0],
            u**3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t**3 * p3[1],
        ))
    return pts


def path_polygon(d: str) -> list[tuple[float, float]]:
    """The points of an SVG path made of M, C, H, V, L and z (lower case = relative)."""
    pts: list[tuple[float, float]] = []
    cur = (0.0, 0.0)
    start = (0.0, 0.0)
    for cmd, args in re.findall(r"([MmCcHhVvLlZz])([^MmCcHhVvLlZz]*)", d):
        nums = [float(n) for n in re.findall(r"-?\d*\.?\d+(?:e-?\d+)?", args)]
        rel = cmd.islower()
        c = cmd.upper()
        if c == "M":
            cur = (nums[0] + (cur[0] if rel else 0), nums[1] + (cur[1] if rel else 0))
            start = cur
            pts.append(cur)
        elif c == "L":
            for i in range(0, len(nums), 2):
                cur = (nums[i] + (cur[0] if rel else 0), nums[i + 1] + (cur[1] if rel else 0))
                pts.append(cur)
        elif c == "H":
            for n in nums:
                cur = (n + (cur[0] if rel else 0), cur[1])
                pts.append(cur)
        elif c == "V":
            for n in nums:
                cur = (cur[0], n + (cur[1] if rel else 0))
                pts.append(cur)
        elif c == "C":
            for i in range(0, len(nums), 6):
                ox, oy = cur if rel else (0.0, 0.0)
                p1 = (nums[i] + ox, nums[i + 1] + oy)
                p2 = (nums[i + 2] + ox, nums[i + 3] + oy)
                p3 = (nums[i + 4] + ox, nums[i + 5] + oy)
                pts.extend(cubic(cur, p1, p2, p3))
                cur = p3
        elif c == "Z":
            cur = start
    return pts


BODY, EYE_CIRCLE = read_svg(SVG)
POLY = path_polygon(BODY)
XS = [p[0] for p in POLY]
YS = [p[1] for p in POLY]
BOX_X, BOX_Y = min(XS), min(YS)
BOX_W, BOX_H = max(XS) - min(XS), max(YS) - min(YS)


def torpedo(width: int) -> Image.Image:
    """The torpedo (body and eye) on a transparent picture `width` px wide (its own proportions)."""
    scale = width * SUPER / BOX_W
    big = Image.new("RGBA", (round(BOX_W * scale), round(BOX_H * scale)), (0, 0, 0, 0))
    draw = ImageDraw.Draw(big)
    draw.polygon([((x - BOX_X) * scale, (y - BOX_Y) * scale) for x, y in POLY], fill=ORANGE)
    cx, cy, r = EYE_CIRCLE
    cx, cy = (cx - BOX_X) * scale, (cy - BOX_Y) * scale
    draw.ellipse((cx - r * scale, cy - r * scale, cx + r * scale, cy + r * scale), fill=EYE)
    return big.resize((width, round(BOX_H * width / BOX_W)), Image.LANCZOS)


def tile(size: int, fill: float = 0.70) -> Image.Image:
    """The torpedo, `fill` of the width, centered on a dark rounded square (radius 22% of the size)."""
    big_size = size * SUPER
    base = Image.new("RGBA", (big_size, big_size), (0, 0, 0, 0))
    ImageDraw.Draw(base).rounded_rectangle((0, 0, big_size - 1, big_size - 1), radius=round(big_size * 0.22), fill=TILE)
    base = base.resize((size, size), Image.LANCZOS)
    mark = torpedo(round(size * fill))
    base.alpha_composite(mark, ((size - mark.width) // 2, (size - mark.height) // 2))
    return base


def og_image(w: int = 1200, h: int = 630, share: float = 0.85) -> Image.Image:
    """A banner: the torpedo and the name, "Auction " plus "Detonator" in orange, on #121212.
    1200x630 is the link preview; make-brand.py asks for the store sizes."""
    img = Image.new("RGBA", (w, h), OG_BACKGROUND)
    parts = [("Auction ", OG_TEXT), ("Detonator", ORANGE)]
    # The whole line (torpedo + name) takes about 85% of the width.
    size = 128
    while True:
        font = ImageFont.truetype(str(FONT), size)
        text_w = sum(font.getlength(p) for p, _ in parts)
        mark = torpedo(round(size * 1.4))
        gap = round(size * 0.34)
        if mark.width + gap + text_w <= w * share and size <= h * 0.42:
            break
        size -= 2
    x0 = (w - (mark.width + gap + text_w)) / 2
    cy = h / 2
    img.alpha_composite(mark, (round(x0), round(cy - mark.height / 2)))
    draw = ImageDraw.Draw(img)
    x = x0 + mark.width + gap
    for part, color in parts:
        draw.text((x, cy), part, font=font, fill=color, anchor="lm")
        x += font.getlength(part)
    return img


def main() -> None:
    """Old outputs: the app icons and the link preview now come from tools/make-brand.py (the
    owner's art, 26/10/2026). This file keeps the torpedo emblem (torpedo(), tile()) for make-brand."""
    print("Use tools/make-brand.py for the icons and banners.")
    return
    icon = tile(512)
    for target in (ROOT / "companion" / "build" / "icon.png", ROOT / "site" / "public" / "icon.png"):
        target.parent.mkdir(parents=True, exist_ok=True)
        icon.save(target)

    # Small sizes get a slightly bigger torpedo so the eye still shows at 16 px.
    sizes = [16, 24, 32, 48, 64, 128, 256]
    frames = [tile(s, 0.80 if s <= 32 else 0.70) for s in sizes]
    ico = ROOT / "companion" / "build" / "icon.ico"
    frames[-1].save(ico, format="ICO", sizes=[(s, s) for s in sizes], append_images=frames[:-1])

    og_image().convert("RGB").save(ROOT / "site" / "public" / "og.png")
    print("ok")


if __name__ == "__main__":
    main()
