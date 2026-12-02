"""Builds the small pictures of the Smart Goblin's Manual (AuctionDetonator/Media/Manual/*.tga).

Each picture is cut from a game print (3440x1440, window at 150%) and shrunk a little, so the text in
it stays about the size of the real text of the addon. Writes:
    AuctionDetonator/Media/Manual/<name>.tga
        24-bit uncompressed TGA, power-of-two canvas, the crop at the top left, made the same way as
        Media/Icon.tga (tools/make-brand.py: Pillow, origin bottom left), so the game shows it upright
    AuctionDetonator/UI/Manual.lua, the block between GENERATED PICTURES
        each picture's crop size in the file, its canvas and its size on the page (SetTexCoord)

A picture can be cut in strips (parts) or as a grid (rows x columns), to leave out what must not show:
12h/24h/48h, stack size, TBC items, negative money, crooked charts, character names, the chat.

Usage (Python 3 + Pillow):
    python tools/make-manual-images.py
    python tools/make-manual-images.py --prints <folder with 00-overview, 01-sniper...>
    python tools/make-manual-images.py --png <folder>     also writes each picture as a PNG
"""
import argparse
import os
import re
from pathlib import Path

from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "AuctionDetonator" / "Media" / "Manual"
MANUAL = ROOT / "AuctionDetonator" / "UI" / "Manual.lua"
PRINTS = Path(os.environ.get("ADETO_PRINTS", "prints/en"))  # the folder of the game screenshots

PANEL = (19, 27, 37)  # W.COLORS.panel: the gaps between strips
MAX_SCALE = 0.75  # file pixels per print pixel: sharper than the screen shows it, never bigger
TRUE_SIZE = 0.59  # page points per print pixel: at 150% this is the size of the real window
NATIVE = 0.70  # the same for windows that are not at 150% in the prints (a little under true size)


def strips(video, *boxes, **options):
    """Boxes (x0, y0, x1, y1) of one print, one under the other."""
    return dict(video=video, boxes=boxes, **options)


def grid(video, columns, rows, **options):
    """Cells of one print: columns [(x0, x1)], rows [(y0, y1)]. Cuts columns out of a table."""
    return dict(video=video, columns=columns, rows=rows, **options)


# name: canvas (width, height), parts (one under the other, or side by side with side=True), points
# per print pixel on the page (TRUE_SIZE unless said), and the gap between the parts.
PICTURES = {
    "start_menu": dict(canvas=(512, 256), side=True, parts=[
        strips("01-sniper/P01", (415, 262, 676, 690)),
        strips("01-sniper/P01", (415, 955, 676, 1260)),
    ]),
    "sniper_status": dict(canvas=(512, 128), parts=[
        strips("01-sniper/P01", (714, 402, 1392, 500)),
        strips("01-sniper/P01", (1420, 402, 2066, 500)),
    ]),
    "sniper_buy": dict(canvas=(256, 512), parts=[strips("01-sniper/P09", (1650, 520, 2076, 1120))]),
    "search_results": dict(canvas=(512, 256), parts=[
        strips("02-search-item/P03", (1550, 402, 2070, 472)),
        strips("02-search-item/P03", (712, 545, 1460, 586), (712, 667, 1460, 790)),
    ]),
    "item_page": dict(canvas=(512, 128), points=0.5, parts=[
        strips("02-search-item/P05", (712, 480, 1640, 650)),
        strips("02-search-item/P11", (712, 1130, 1640, 1205)),
    ]),
    "lists_table": dict(canvas=(512, 256), parts=[
        strips("03-lists/P08", (1055, 395, 1700, 660), (1055, 1140, 1700, 1205)),
    ]),
    "sell_market": dict(canvas=(512, 256), parts=[strips("05-sell/P03", (1048, 440, 1602, 830))]),
    "sell_post": dict(canvas=(512, 256), parts=[
        strips("05-sell/P03", (1630, 440, 2075, 670), (1630, 910, 2075, 1025), (1630, 1135, 2075, 1210)),
    ]),
    "bags_queue": dict(canvas=(512, 256), gap=0, parts=[
        grid("06-post-bags/P03", [(712, 1265), (1490, 1600)], [
            (498, 537), (541, 585), (629, 673), (717, 805), (937, 981), (1024, 1112),
        ]),
    ]),
    "bags_item": dict(canvas=(256, 512), parts=[strips("06-post-bags/P03", (1630, 440, 2075, 1075))]),
    "auctions_top": dict(canvas=(512, 128), points=0.5, parts=[
        strips("08-auctions-recycle/P05", (1510, 325, 2075, 425)),
        strips("08-auctions-recycle/P08", (712, 345, 1640, 410)),
    ]),
    "auctions_rows": dict(canvas=(512, 128), gap=0, parts=[
        grid("08-auctions-recycle/P05", [(720, 1150), (1340, 1625), (1850, 1975)], [
            (498, 535), (663, 745), (947, 1027),
        ]),
    ]),
    "alerts_list": dict(canvas=(512, 256), points=0.56, gap=0, parts=[
        grid("09-alerts/P09", [(712, 1075), (1085, 1212), (1380, 1540)], [(498, 745)]),
    ]),
    "alerts_form": dict(canvas=(512, 256), parts=[strips("09-alerts/P04", (1575, 835, 2060, 1245))]),
    "opps_table": dict(canvas=(512, 128), points=0.55, gap=0, parts=[
        strips("00-overview/P09", (458, 455, 1195, 498), (458, 541, 1195, 621), (458, 703, 1195, 783)),
    ]),
    "opps_route": dict(canvas=(256, 256), parts=[
        strips("00-overview/P09", (1385, 645, 1800, 865), (1385, 1030, 1800, 1210)),
    ]),
    "prof_level": dict(canvas=(512, 256), parts=[strips("11-prof-level/P05", (925, 510, 1825, 860))]),
    "prof_profit": dict(canvas=(512, 128), gap=0, parts=[
        strips("12-prof-profit-queue/P03", (935, 510, 1790, 552), (935, 641, 1790, 817)),
    ]),
    "workshop": dict(canvas=(512, 256), points=0.65, parts=[
        strips("14-workshop/P01", (2095, 370, 2625, 660), (2095, 965, 2625, 1105)),
    ]),
    "mail_letter": dict(canvas=(512, 128), parts=[strips("15-mail/P02", (812, 325, 1458, 515))]),
    "inbox_bar": dict(canvas=(512, 128), points=NATIVE, parts=[
        strips("15-mail/P03", (515, 200, 1168, 250), (515, 835, 1168, 885)),
    ]),
    "vault": dict(canvas=(512, 128), points=0.62, parts=[
        strips("16-vault-gossip/P02", (1435, 368, 2265, 450), (1435, 808, 2265, 850)),
    ]),
    "gossip": dict(canvas=(512, 128), points=NATIVE, parts=[strips("16-vault-gossip/P10", (2733, 69, 3177, 258))]),
}


def cut(part, prints):
    """One part of a picture, at print size."""
    source = Image.open(prints / (part["video"] + ".png")).convert("RGB")
    if "columns" in part:
        width = sum(x1 - x0 for x0, x1 in part["columns"])
        height = sum(y1 - y0 for y0, y1 in part["rows"])
        image = Image.new("RGB", (width, height), PANEL)
        y = 0
        for y0, y1 in part["rows"]:
            x = 0
            for x0, x1 in part["columns"]:
                image.paste(source.crop((x0, y0, x1, y1)), (x, y))
                x += x1 - x0
            y += y1 - y0
        return image
    return join([source.crop(box) for box in part["boxes"]], part.get("gap", 0), False)


def join(images, gap, side):
    """Images one under the other (or side by side), left aligned."""
    along = sum(i.width if side else i.height for i in images) + gap * (len(images) - 1)
    across = max(i.height if side else i.width for i in images)
    canvas = Image.new("RGB", (along, across) if side else (across, along), PANEL)
    at = 0
    for image in images:
        canvas.paste(image, (at, 0) if side else (0, at))
        at += (image.width if side else image.height) + gap
    return canvas


def build(picture, prints):
    """The whole crop at print size and the picture shrunk for the file."""
    gap = picture.get("gap", 10)
    crop = join([cut(part, prints) for part in picture["parts"]], gap, picture.get("side", False))
    width, height = picture["canvas"]
    scale = min(MAX_SCALE, width / crop.width, height / crop.height)
    if scale < 0.5:
        print(f"  careful: shrunk to {scale:.2f}, the text may be too small")
    small = crop.resize((int(crop.width * scale), int(crop.height * scale)), Image.LANCZOS)
    small = small.filter(ImageFilter.UnsharpMask(radius=0.8, percent=45, threshold=2))
    return crop, small, scale


def lua_table(rows):
    lines = ["-- GENERATED PICTURES (tools/make-manual-images.py): do not edit by hand.", "Manual.PICTURES = {"]
    for name, (small, canvas, shown) in rows.items():
        lines.append(
            f"  {name} = {{ w = {small.width}, h = {small.height}, tw = {canvas[0]}, th = {canvas[1]}, "
            f"dw = {shown[0]}, dh = {shown[1]} }},"
        )
    lines.append("}")
    lines.append("-- END GENERATED PICTURES")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--prints", type=Path, default=PRINTS)
    parser.add_argument("--png", type=Path, help="also write each picture as a PNG in this folder")
    args = parser.parse_args()

    OUT.mkdir(parents=True, exist_ok=True)
    for old in OUT.glob("*.tga"):
        if old.stem not in PICTURES:
            old.unlink()
    rows = {}
    total = 0
    for name, picture in PICTURES.items():
        crop, small, scale = build(picture, args.prints)
        canvas = Image.new("RGB", picture["canvas"], PANEL)
        canvas.paste(small, (0, 0))
        path = OUT / f"{name}.tga"
        canvas.save(path, format="TGA", rle=False)
        total += path.stat().st_size
        points = picture.get("points", TRUE_SIZE)
        shown = (round(crop.width * points), round(crop.height * points))
        rows[name] = (small, picture["canvas"], shown)
        print(f"{name}: file {small.width}x{small.height} in {picture['canvas']}, scale {scale:.2f}, page {shown}")
        if args.png:
            args.png.mkdir(parents=True, exist_ok=True)
            small.save(args.png / f"{name}.png")
    print(f"{len(rows)} pictures, {total / 1024 / 1024:.2f} MB")

    text = MANUAL.read_text(encoding="utf-8")
    block = lua_table(rows)
    pattern = re.compile(r"-- GENERATED PICTURES.*?-- END GENERATED PICTURES", re.S)
    if pattern.search(text):
        MANUAL.write_text(pattern.sub(lambda _: block, text), encoding="utf-8", newline="\n")
    else:
        print("No GENERATED PICTURES block in UI/Manual.lua: paste this there:\n" + block)


if __name__ == "__main__":
    main()
