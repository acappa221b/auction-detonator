"""Item facts for the Companion: quality, item level, required level, slot, binding, stack size, vendor
price, class and subclass, the English name and the flavor text.

Source: the game's own tables (wago.tools CSV of the build), like the other generated files:
    https://wago.tools/db2/ItemSparse/csv?build=<build>
    https://wago.tools/db2/Item/csv?build=<build>

Usage:
    python tools/gen-item-data.py <folder with ItemSparse.csv and Item.csv> <build>

Writes packages/shared/src/items-data.json (GENERATED, do not edit):
    { "build": "...", "items": { "<id>": [quality, itemLevel, requiredLevel, inventoryType, bonding,
      stack, sellPrice, classId, subclassId, "name", "flavor"] } }
"""
import csv
import json
import os
import sys

OUT = os.path.join(os.path.dirname(__file__), "..", "packages", "shared", "src", "items-data.json")


def num(value):
    try:
        return int(float(value))
    except (TypeError, ValueError):
        return 0


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(1)
    folder, build = sys.argv[1], sys.argv[2]
    classes = {}
    with open(os.path.join(folder, "Item.csv"), encoding="utf-8") as f:
        for row in csv.DictReader(f):
            classes[num(row["ID"])] = (num(row["ClassID"]), num(row["SubclassID"]))
    items = {}
    with open(os.path.join(folder, "ItemSparse.csv"), encoding="utf-8") as f:
        for row in csv.DictReader(f):
            item_id = num(row["ID"])
            name = (row.get("Display_lang") or "").strip()
            if item_id <= 0 or not name:
                continue
            cls, sub = classes.get(item_id, (-1, -1))
            items[str(item_id)] = [
                num(row["OverallQualityID"]),
                num(row["ItemLevel"]),
                num(row["RequiredLevel"]),
                num(row["InventoryType"]),
                num(row["Bonding"]),
                max(1, num(row["Stackable"])),
                num(row["SellPrice"]),
                cls,
                sub,
                name,
                (row.get("Description_lang") or "").strip(),
            ]
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        json.dump({"build": build, "source": "the game's own ItemSparse and Item tables (wago.tools)", "items": items},
                  f, ensure_ascii=False, separators=(",", ":"))
    print("items", len(items), "->", os.path.relpath(OUT))


if __name__ == "__main__":
    main()
