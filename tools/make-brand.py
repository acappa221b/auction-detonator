"""Builds every icon and banner of Auction Detonator.

Only the orange torpedo (tools/make-logo.py, from packages/shared/assets/torpedo.svg) and the name:
the icon is the torpedo on a dark rounded square, the banners are the torpedo and "Auction
Detonator" ("Detonator" in orange) on dark. No other art anywhere (owner, 26/10/2026).

Outputs:
    companion/build/icon.png                     512, rounded corners (Linux, notifications)
    companion/build/icon.ico                     16..256 (Windows: the installer, the window, the tray)
    site/public/icon.png                         512, rounded corners (the site's tab and mark)
    site/public/og.png                           1200x630 link preview (the banner)
    mobile/assets/icon.png                       1024 square, no transparency (iOS and the stores round it)
    mobile/assets/android-icon-foreground.png    1024, the art in the adaptive icon's safe area
    mobile/assets/android-icon-monochrome.png    1024, the torpedo in white (Android themed icons)
    mobile/assets/splash-icon.png                1024, rounded corners (the opening screen)
    mobile/assets/favicon.png                    48 (the phone app's web demo)
    AuctionDetonator/Media/Icon.tga               64, the addon list icon (## IconTexture)
    AuctionDetonator/Media/IconRound.tga          64, round, the minimap button
    assets/brand/store/                          files to upload by hand: Play Store icon (512) and
                                                 feature graphic (1024x500), App Store icon (1024),
                                                 CurseForge avatar (400) and banner, Discord avatar

Usage (Python 3 + Pillow): python tools/make-brand.py
"""
import importlib.util
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
BRAND = ROOT / "assets" / "brand"
STORE = BRAND / "store"
# The dark brown of the art's edges: the background where the art does not reach.
BACKGROUND = (22, 14, 10, 255)
SUPER = 4


def load(name: str) -> Image.Image:
    return Image.open(BRAND / name).convert("RGBA")


def square(art: Image.Image, size: int) -> Image.Image:
    return art.resize((size, size), Image.LANCZOS)


def rounded(art: Image.Image, size: int, radius: float = 0.20) -> Image.Image:
    """The art with rounded corners (transparent outside), like an app tile."""
    img = square(art, size)
    mask = Image.new("L", (size * SUPER, size * SUPER), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, size * SUPER - 1, size * SUPER - 1), radius=round(size * SUPER * radius), fill=255)
    img.putalpha(mask.resize((size, size), Image.LANCZOS))
    return img


def round_icon(art: Image.Image, size: int) -> Image.Image:
    img = square(art, size)
    mask = Image.new("L", (size * SUPER, size * SUPER), 0)
    ImageDraw.Draw(mask).ellipse((0, 0, size * SUPER - 1, size * SUPER - 1), fill=255)
    img.putalpha(mask.resize((size, size), Image.LANCZOS))
    return img


def cover(art: Image.Image, width: int, height: int) -> Image.Image:
    """The art filling width x height (cut at the sides or the top and bottom, centered)."""
    scale = max(width / art.width, height / art.height)
    big = art.resize((round(art.width * scale), round(art.height * scale)), Image.LANCZOS)
    x = (big.width - width) // 2
    y = (big.height - height) // 2
    return big.crop((x, y, x + width, y + height))


def torpedo_silhouette(width: int) -> Image.Image:
    """The torpedo emblem (tools/make-logo.py) in plain white, for Android's themed icons."""
    spec = importlib.util.spec_from_file_location("make_logo", ROOT / "tools" / "make-logo.py")
    logo = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(logo)  # type: ignore[union-attr]
    mark = logo.torpedo(width)
    white = Image.new("RGBA", mark.size, (255, 255, 255, 255))
    # Only the body: the eye stays a hole.
    alpha = mark.getchannel("A")
    r, g, b, _ = mark.split()
    eye = Image.eval(r, lambda v: 255 if v < 100 else 0)  # the dark eye
    alpha = Image.composite(Image.new("L", mark.size, 0), alpha, eye)
    white.putalpha(alpha)
    return white


def save(img: Image.Image, path: Path, **kw) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(path, **kw)
    print(path.relative_to(ROOT))


def save_tga(img: Image.Image, path: Path) -> None:
    """An uncompressed 32-bit TGA, the format the game reads for addon textures."""
    path.parent.mkdir(parents=True, exist_ok=True)
    img.convert("RGBA").save(path, format="TGA", rle=False)
    print(path.relative_to(ROOT))


def logo_module():
    spec = importlib.util.spec_from_file_location("make_logo", ROOT / "tools" / "make-logo.py")
    logo = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(logo)  # type: ignore[union-attr]
    return logo


def flat_tile(logo, size: int, fill: float = 0.62) -> Image.Image:
    """The torpedo on a full dark square (no transparency): iOS and the stores round it themselves."""
    img = Image.new("RGBA", (size, size), logo.TILE)
    mark = logo.torpedo(round(size * fill))
    img.alpha_composite(mark, ((size - mark.width) // 2, (size - mark.height) // 2))
    return img


def main() -> None:
    """The ICON is the orange torpedo on a dark rounded square (tools/make-logo.py; owner, 26/10/2026:
    back to it on every platform). The banners: the torpedo and the name (make-logo.py og_image)."""
    logo = logo_module()

    # Companion (Windows and Linux).
    save(logo.tile(512), ROOT / "companion" / "build" / "icon.png")
    sizes = [16, 24, 32, 48, 64, 128, 256]
    frames = [logo.tile(s, 0.80 if s <= 32 else 0.70) for s in sizes]
    ico = ROOT / "companion" / "build" / "icon.ico"
    frames[-1].save(ico, format="ICO", sizes=[(s, s) for s in sizes], append_images=frames[:-1])
    print(ico.relative_to(ROOT))

    # Site.
    save(logo.tile(512), ROOT / "site" / "public" / "icon.png")
    save(logo.og_image(1200, 630).convert("RGB"), ROOT / "site" / "public" / "og.png", optimize=True)

    # Phone app.
    save(flat_tile(logo, 1024).convert("RGB"), ROOT / "mobile" / "assets" / "icon.png")
    # Android shows about the middle 66% of the adaptive icon: the torpedo stays inside it.
    fg = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    mark = logo.torpedo(560)
    fg.alpha_composite(mark, ((1024 - mark.width) // 2, (1024 - mark.height) // 2))
    save(fg, ROOT / "mobile" / "assets" / "android-icon-foreground.png")
    mono = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    white = torpedo_silhouette(560)
    mono.alpha_composite(white, ((1024 - white.width) // 2, (1024 - white.height) // 2))
    save(mono, ROOT / "mobile" / "assets" / "android-icon-monochrome.png")
    save(logo.tile(1024), ROOT / "mobile" / "assets" / "splash-icon.png")
    save(flat_tile(logo, 48, 0.75).convert("RGB"), ROOT / "mobile" / "assets" / "favicon.png")

    # Addon (in the game).
    save_tga(logo.tile(64, 0.78), ROOT / "AuctionDetonator" / "Media" / "Icon.tga")
    round64 = flat_tile(logo, 64, 0.72)
    mask = Image.new("L", (64 * SUPER, 64 * SUPER), 0)
    ImageDraw.Draw(mask).ellipse((0, 0, 64 * SUPER - 1, 64 * SUPER - 1), fill=255)
    round64.putalpha(mask.resize((64, 64), Image.LANCZOS))
    save_tga(round64, ROOT / "AuctionDetonator" / "Media" / "IconRound.tga")

    # Stores and pages, uploaded by hand.
    save(flat_tile(logo, 512).convert("RGB"), STORE / "play-store-icon-512.png")
    save(logo.og_image(1024, 500).convert("RGB"), STORE / "play-store-feature-graphic-1024x500.png")
    save(flat_tile(logo, 1024).convert("RGB"), STORE / "app-store-icon-1024.png")
    save(flat_tile(logo, 400).convert("RGB"), STORE / "curseforge-avatar-400.png")
    save(logo.og_image(1800, 900).convert("RGB"), STORE / "banner-1800x900.png", optimize=True)
    save(logo.og_image(1600, 400, 0.80).convert("RGB"), STORE / "curseforge-banner-1600x400.png", optimize=True)
    save(flat_tile(logo, 512).convert("RGB"), STORE / "discord-avatar-512.png")


if __name__ == "__main__":
    main()
