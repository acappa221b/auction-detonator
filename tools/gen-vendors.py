"""Builds AuctionDetonator/Data/VendorData.lua: what every NPC vendor sells and where it stands,
and packages/shared/src/vendor-prices.json: the same price table ({ "itemID": price }) for the
Companion and the phone (Goblin Manager's vendor buy price).

The game files have no vendor lists (the server sends them when you open a vendor), so this list
comes from the CMaNGOS classic-db (World of Warcraft 1.12), GPL-3.0:
    https://github.com/cmangos/classic-db  (Full_DB/ClassicDB_*.sql.gz, unpacked to .sql)
Everything else comes from the client tables of the game build itself (wago.tools CSV):
    UiMapAssignment.csv  world position -> map and map position (so the map pin and the zone name work)
    UiMap.csv            map names (the addon shows the game's own localized name when it can)
    FactionTemplate.csv  who can use the vendor (Alliance, Horde or both)
    ItemSparse.csv       the vendor price (BuyPrice / VendorStackCount) and which items exist in this build

Usage:
    python tools/gen-vendors.py <ClassicDB.sql> <folder with the CSV files> <build>

The list is the WoW 1.12 world: on WoW: Forever some vendors may sell other things. The addon marks
every entry "not confirmed" until you open that vendor once (Data/Vendors.lua reads the real list).
"""
import csv
import json
import os
import re
import sys

TARGET = "AuctionDetonator/Data/VendorData.lua"
JSON_TARGET = "packages/shared/src/vendor-prices.json"
NPC_FLAG_VENDOR = 0x4
NPC_FLAG_AUCTIONEER = 0x1000  # CMaNGOS classic (1.12) flag values
GROUP_ALLIANCE, GROUP_HORDE = 2, 4
FACTION_ALLIANCE, FACTION_HORDE = 469, 67  # the faction IDs that FactionTemplate.Enemies uses
ZONE_TYPES = {"3", "4", "5", "6"}  # zone, dungeon, micro, orphan: never a continent or the world


def read_csv(folder, name):
    with open(os.path.join(folder, name + ".csv"), encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def to_int(value):
    try:
        return int(float(value or 0))
    except ValueError:
        return 0


# ------------------------------------------------------------------ SQL dump

def sql_values(text):
    """Yields the tuples of one 'INSERT INTO ... VALUES (...),(...);' statement."""
    row, field, i, n = [], [], 0, len(text)
    in_str = False
    depth = 0
    while i < n:
        c = text[i]
        if in_str:
            if c == "\\" and i + 1 < n:
                field.append(text[i + 1])
                i += 2
                continue
            if c == "'":
                in_str = False
            else:
                field.append(c)
        elif c == "'":
            in_str = True
        elif c == "(":
            depth += 1
            if depth == 1:
                row, field = [], []
            else:
                field.append(c)
        elif c == ")":
            depth -= 1
            if depth == 0:
                row.append("".join(field))
                yield row
            else:
                field.append(c)
        elif c == "," and depth == 1:
            row.append("".join(field))
            field = []
        elif depth >= 1:
            field.append(c)
        i += 1


def read_sql(path, tables):
    columns = {t: [] for t in tables}
    rows = {t: [] for t in tables}
    current = None
    with open(path, encoding="utf-8", errors="replace") as handle:
        for line in handle:
            m = re.match(r"CREATE TABLE `(\w+)`", line)
            if m:
                current = m.group(1) if m.group(1) in tables else None
                continue
            if current and line.startswith("  `"):
                columns[current].append(line.split("`")[1])
                continue
            if line.startswith(")"):
                current = None
            m = re.match(r"INSERT INTO `(\w+)` VALUES ", line)
            if m and m.group(1) in tables:
                name = m.group(1)
                for values in sql_values(line[m.end():]):
                    rows[name].append(dict(zip(columns[name], values)))
    return rows


# ------------------------------------------------------------------ game tables

def map_regions(folder):
    names = {r["ID"]: r for r in read_csv(folder, "UiMap")}
    regions = []
    for r in read_csv(folder, "UiMapAssignment"):
        ui = names.get(r["UiMapID"])
        if not ui or ui["Type"] not in ZONE_TYPES:
            continue
        min_x, min_y, max_x, max_y = (float(r["Region_0"]), float(r["Region_1"]), float(r["Region_3"]),
                                      float(r["Region_4"]))
        regions.append({
            "ui": int(r["UiMapID"]), "map": int(r["MapID"]), "name": ui["Name_lang"],
            "min_x": min_x, "min_y": min_y, "max_x": max_x, "max_y": max_y,
            "area": (max_x - min_x) * (max_y - min_y),
            "u0": float(r["UiMin_0"]), "v0": float(r["UiMin_1"]), "u1": float(r["UiMax_0"]), "v1": float(r["UiMax_1"]),
        })
    regions.sort(key=lambda reg: reg["area"])  # the smallest map that holds a point wins (a city in its zone)
    return regions


def to_map(regions, map_id, x, y):
    """World position (CMaNGOS x, y) -> (uiMapID, map x 0-1, map y 0-1, name), or None."""
    for reg in regions:
        if reg["map"] == map_id and reg["min_x"] <= x <= reg["max_x"] and reg["min_y"] <= y <= reg["max_y"]:
            # On the map, left-right is the world Y axis (reversed) and top-bottom is the world X axis (reversed).
            u = (reg["max_y"] - y) / (reg["max_y"] - reg["min_y"])
            v = (reg["max_x"] - x) / (reg["max_x"] - reg["min_x"])
            return reg["ui"], reg["u0"] + u * (reg["u1"] - reg["u0"]), reg["v0"] + v * (reg["v1"] - reg["v0"]), reg["name"]
    return None


def factions(folder):
    """faction template -> 'A', 'H' or '' (both)."""
    out = {}
    for r in read_csv(folder, "FactionTemplate"):
        enemy = to_int(r["EnemyGroup"])
        enemies = {to_int(r["Enemies_%d" % i]) for i in range(8)}
        horde = not (enemy & GROUP_HORDE) and FACTION_HORDE not in enemies
        alliance = not (enemy & GROUP_ALLIANCE) and FACTION_ALLIANCE not in enemies
        if horde and alliance:
            out[to_int(r["ID"])] = ""
        elif horde:
            out[to_int(r["ID"])] = "H"
        elif alliance:
            out[to_int(r["ID"])] = "A"
        else:
            out[to_int(r["ID"])] = None  # hostile to both: no shop
    return out


def item_prices(folder):
    prices = {}
    for r in read_csv(folder, "ItemSparse"):
        buy = to_int(r.get("BuyPrice"))
        if buy > 0:
            prices[to_int(r["ID"])] = max(1, round(buy / max(1, to_int(r.get("VendorStackCount")))))
    return prices


def lua_string(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def main(sql_path, folder, build):
    rows = read_sql(sql_path, {"creature_template", "creature", "npc_vendor", "npc_vendor_template"})
    regions = map_regions(folder)
    faction_of = factions(folder)
    prices = item_prices(folder)

    templates = {}
    for r in rows["npc_vendor_template"]:
        templates.setdefault(to_int(r["entry"]), []).append(r)
    sells = {}
    for r in rows["npc_vendor"]:
        sells.setdefault(to_int(r["entry"]), []).append(r)

    npcs = {}
    for r in rows["creature_template"]:
        entry, flags = to_int(r["Entry"]), to_int(r["NpcFlags"])
        if flags & (NPC_FLAG_VENDOR | NPC_FLAG_AUCTIONEER):
            npcs[entry] = r

    spawn = {}
    for r in rows["creature"]:
        entry = to_int(r["id"])
        if entry in npcs and entry not in spawn:
            found = to_map(regions, to_int(r["map"]), float(r["position_x"]), float(r["position_y"]))
            if found:
                spawn[entry] = found

    shops, houses, used_items = [], [], set()
    for entry, npc in sorted(npcs.items()):
        place = spawn.get(entry)
        side = faction_of.get(to_int(npc["Faction"]))
        if not place or side is None:
            continue
        ui, x, y, zone = place
        if to_int(npc["NpcFlags"]) & NPC_FLAG_AUCTIONEER:
            houses.append((entry, ui, x, y, side))
        lines = list(sells.get(entry, [])) + list(templates.get(to_int(npc["VendorTemplateId"]), []))
        items = []
        seen = set()
        for line in lines:
            item = to_int(line["item"])
            if item in prices and item not in seen and to_int(line.get("condition_id")) == 0:
                seen.add(item)
                items.append(-item if to_int(line["maxcount"]) > 0 else item)  # negative: limited stock
        if items:
            used_items.update(abs(i) for i in items)
            shops.append((entry, npc["Name"], ui, x, y, side, zone, items))

    out = [
        "-- AuctionDetonator: what every NPC vendor sells, and where. GENERATED by tools/gen-vendors.py, do not edit.",
        "-- Vendor lists and NPC positions: CMaNGOS classic-db (World of Warcraft 1.12), GPL-3.0,",
        "--   https://github.com/cmangos/classic-db . Thank you, CMaNGOS.",
        "-- Map positions, zone names, factions and prices: the game's own client tables, build %s (wago.tools)." % build,
        "-- shops[npcID] = { name, uiMapID, x, y (0-1 on that map), side (\"A\", \"H\" or \"\" for both), zone,",
        "--                  { itemID, ... } }  a negative itemID: the vendor has only a few (limited stock)",
        "-- houses[npcID] = { uiMapID, x, y, side }  (auctioneers)",
        "-- price[itemID] = what a vendor asks for one (ItemSparse BuyPrice / VendorStackCount)",
        "local _, ns = ...",
        "",
        "if not ns.Compat.Is112World() then",
        "  return -- the 1.12 world of WoW: Forever and Classic Era",
        "end",
        "",
        'ns.VendorData = { build = "%s", source = "CMaNGOS classic-db", shops = {' % build,
    ]
    for entry, name, ui, x, y, side, zone, items in shops:
        out.append("  [%d] = { %s, %d, %.4f, %.4f, \"%s\", %s, { %s } }," % (
            entry, lua_string(name), ui, x, y, side, lua_string(zone), ", ".join(str(i) for i in items)))
    out.append("}, houses = {")
    for entry, ui, x, y, side in houses:
        out.append("  [%d] = { %d, %.4f, %.4f, \"%s\" }," % (entry, ui, x, y, side))
    out.append("}, price = {")
    ids = sorted(used_items)
    for i in range(0, len(ids), 8):
        out.append("  " + " ".join("[%d] = %d," % (item, prices[item]) for item in ids[i:i + 8]))
    out.append("} }")
    with open(TARGET, "w", encoding="utf-8", newline="\n") as handle:
        handle.write("\n".join(out) + "\n")
    with open(JSON_TARGET, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(json.dumps({str(item): prices[item] for item in ids}, separators=(",", ":")) + "\n")
    print("%d shops, %d auctioneers, %d items written to %s and %s" % (len(shops), len(houses), len(ids), TARGET, JSON_TARGET))


if __name__ == "__main__":
    if len(sys.argv) != 4:
        print(__doc__)
        sys.exit(1)
    main(*sys.argv[1:])
