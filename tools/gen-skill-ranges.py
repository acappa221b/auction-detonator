"""Builds AuctionDetonator/Data/SkillRanges.lua from the game's own client tables (DB2).

wago.tools publishes every table as CSV for every build:
    https://wago.tools/db2/<Table>/csv?build=<build>
For WoW: Forever use the build of the live game (the _forever_ folder; during the beta it was "wow_classic_beta", 1.60.x). The addon is made for
WoW: Forever only.

Usage:
    python tools/gen-skill-ranges.py <SkillLineAbility.csv> <build> [forever|era|tbc]

It writes Data/SkillRanges.lua (WoW: Forever, the default), Data/SkillRangesEra.lua (Classic Era,
build 1.15.x) or Data/SkillRangesTBC.lua (TBC Anniversary, build 2.5.x). Each loads only in its own
game (a guard line at the top). Classic builds have no ItemXItemEffect table: ItemEffect.ParentItemID
tells the teaching item.

SkillLineAbility gives: Spell (= the recipe ID the trade skill API uses), SkillLine,
TrivialSkillLineRankLow (the skill where the recipe turns yellow), TrivialSkillLineRankHigh (grey),
NumSkillUps and AcquireMethod (1 = learned with the profession itself).
Green is halfway between yellow and grey (the classic rule). Gathering skills and Fishing are skipped:
they only rise by gathering.

When these tables sit in the same folder as SkillLineAbility.csv, every recipe also gets what it
makes and what it needs, so the leveling planner works without opening the profession window:
    SpellReagents.csv    reagents and amounts
    SpellEffect.csv      Effect 24 (create item): the item made and how many;
                         Effect 36 (learn spell): which spell teaches the recipe
    ItemEffect.csv + ItemXItemEffect.csv   which item teaches a recipe (a pattern, a plan...): the
                         addon looks for a vendor that sells it (Data/VendorData.lua)
    ItemSparse.csv       BuyPrice / VendorStackCount: what a vendor asks for one reagent, if a vendor
                         sells it (the table does not say which vendors do: the addon only uses it
                         for a reagent the auction house never had)
A recipe that no item teaches and that is not learned with the profession comes from a trainer.
"""
import csv
import os
import sys

SKIP_SKILL_LINES = {356, 182, 393}  # Fishing, Herbalism, Skinning
EFFECT_CREATE_ITEM = 24
EFFECT_LEARN_SPELL = 36
SOURCE_TRAINER, SOURCE_AUTO, SOURCE_ITEM = 0, 1, 2
ITEM_TRIGGER_LEARN = 6  # ItemEffect.TriggerType: "learn this spell" (patterns, plans, formulas...)

FOREVER = ("(WOW_PROJECT_CAMELOT and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT)"
           " or (not WOW_PROJECT_CAMELOT and select(4, GetBuildInfo()) >= 16000 and select(4, GetBuildInfo()) < 20000)")
GUARDS = {
    # WoW: Forever only: any other game skips this file.
    "forever": "if not (" + FOREVER + ") then\n  return\nend",
    # Classic Era (1.15, with its Hardcore and Season of Discovery realms) and TBC Anniversary (2.5).
    "era": "if not ns.Compat.IsEra() then\n  return -- Classic Era only\nend",
    "tbc": "if not ns.Compat.IsTBC() then\n  return -- TBC Anniversary only\nend",
}
TARGETS = {
    "forever": "AuctionDetonator/Data/SkillRanges.lua",
    "era": "AuctionDetonator/Data/SkillRangesEra.lua",
    "tbc": "AuctionDetonator/Data/SkillRangesTBC.lua",
}


def to_int(value):
    try:
        return int(float(value or 0))
    except ValueError:
        return 0


def read(folder, name):
    path = os.path.join(folder, name + ".csv")
    if not os.path.exists(path):
        return None
    with open(path, encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def recipe_data(folder):
    """reagents[spell], output[spell] = (item, qty), taught = set of recipe spells some item teaches."""
    reagent_rows = read(folder, "SpellReagents")
    effect_rows = read(folder, "SpellEffect")
    if reagent_rows is None or effect_rows is None:
        return None
    reagents = {}
    for row in reagent_rows:
        spell = to_int(row["SpellID"])
        pairs = []
        for i in range(8):
            item, count = to_int(row.get("Reagent_%d" % i)), to_int(row.get("ReagentCount_%d" % i))
            if item > 0 and count > 0:
                pairs.append((item, count))
        if pairs:
            reagents[spell] = pairs
    output, teaches = {}, {}
    for row in effect_rows:
        spell, effect = to_int(row["SpellID"]), to_int(row["Effect"])
        if effect == EFFECT_CREATE_ITEM and to_int(row["EffectItemType"]) > 0 and spell not in output:
            output[spell] = (to_int(row["EffectItemType"]), max(1, to_int(row["EffectBasePointsF"])))
        elif effect == EFFECT_LEARN_SPELL and to_int(row["EffectTriggerSpell"]) > 0:
            teaches.setdefault(spell, set()).add(to_int(row["EffectTriggerSpell"]))
    taught = {}  # recipe spell -> the item that teaches it (a pattern, a plan...)
    item_effects = read(folder, "ItemEffect")
    links = read(folder, "ItemXItemEffect")
    if item_effects is not None:
        item_of = {}
        if links is not None:
            for r in links:
                item_of.setdefault(to_int(r["ItemEffectID"]), to_int(r["ItemID"]))
        for row in item_effects:
            effect_id = to_int(row["ID"])
            if links is None or effect_id in item_of:
                spell = to_int(row["SpellID"])
                # Classic builds have no ItemXItemEffect: the item is the effect's ParentItemID.
                item = item_of.get(effect_id, 0) or to_int(row.get("ParentItemID"))
                recipes = set(teaches.get(spell, set()))
                if to_int(row.get("TriggerType")) == ITEM_TRIGGER_LEARN:
                    recipes.add(spell)  # the item's second spell is the recipe itself
                for recipe in recipes:
                    if recipe not in taught or (item and not taught[recipe]):
                        taught[recipe] = item
    return reagents, output, taught


def vendor_prices(folder, wanted):
    rows = read(folder, "ItemSparse")
    prices = {}
    for row in rows or []:
        item = to_int(row["ID"])
        if item in wanted:
            buy, stack = to_int(row.get("BuyPrice")), max(1, to_int(row.get("VendorStackCount")))
            if buy > 0:
                prices[item] = max(1, round(buy / stack))
    return prices


def main(path, build, flavor="forever"):
    folder = os.path.dirname(os.path.abspath(path))
    extra = recipe_data(folder)
    rows = []
    with open(path, encoding="utf-8") as handle:
        for row in csv.DictReader(handle):
            try:
                spell = int(row["Spell"])
                skill_line = int(row["SkillLine"])
                yellow = int(row["TrivialSkillLineRankLow"] or 0)
                grey = int(row["TrivialSkillLineRankHigh"] or 0)
                ups = int(row["NumSkillUps"] or 1)
            except (KeyError, ValueError):
                continue
            if grey <= 0 or spell <= 0 or skill_line in SKIP_SKILL_LINES:
                continue
            source = SOURCE_AUTO if to_int(row.get("AcquireMethod")) == 1 else SOURCE_TRAINER
            rows.append((spell, skill_line, yellow, grey, ups, source))
    rows.sort()
    # A recipe on two skill lines (the table has both rows): the first one only, never a key twice.
    unique, seen = [], set()
    for row in rows:
        if row[0] not in seen:
            seen.add(row[0])
            unique.append(row)
    rows = unique
    if extra:
        header = ("-- [recipeSpellID] = { skillLine, yellow, grey, skillUps, itemMade, howMany, source, "
                  "{ reagent, amount, ... }, teachingItem }\n"
                  "-- green = halfway between yellow and grey; itemMade 0 = nothing (an enchant);\n"
                  "-- source: 0 trainer, 1 learned with the profession, 2 taught by an item (pattern, plan...)")
        tables = "SkillLineAbility, SpellReagents, SpellEffect and ItemEffect tables"
    else:
        header = "-- [recipeSpellID] = { skillLine, yellow, grey, skillUps } -- green = halfway between yellow and grey"
        tables = "SkillLineAbility table"
    out = [
        "-- AuctionDetonator: skill-up ranges of every recipe. GENERATED by tools/gen-skill-ranges.py, do not edit.",
        "-- Source: the game's own %s (client data), build %s, as published by wago.tools." % (tables, build),
        header,
        "local _, ns = ...",
        "",
        GUARDS[flavor],
        "",
        'ns.SkillRanges = { build = "%s", full = %s, recipes = {' % (build, "true" if extra else "false"),
    ]
    with_reagents = 0
    for spell, skill_line, yellow, grey, ups, source in rows:
        if extra:
            reagents, output, taught = extra
            teacher = 0
            if source != SOURCE_AUTO and spell in taught:
                source = SOURCE_ITEM
                teacher = taught[spell] or 0
            item, qty = output.get(spell, (0, 1))
            flat = ", ".join("%d, %d" % pair for pair in reagents.get(spell, []))
            if flat:
                with_reagents += 1
            if teacher:
                out.append("  [%d] = { %d, %d, %d, %d, %d, %d, %d, { %s }, %d }," % (
                    spell, skill_line, yellow, grey, ups, item, qty, source, flat, teacher))
            else:
                out.append("  [%d] = { %d, %d, %d, %d, %d, %d, %d, { %s } }," % (
                    spell, skill_line, yellow, grey, ups, item, qty, source, flat))
        elif ups > 1:
            out.append("  [%d] = { %d, %d, %d, %d }," % (spell, skill_line, yellow, grey, ups))
        else:
            out.append("  [%d] = { %d, %d, %d }," % (spell, skill_line, yellow, grey))
    if extra:
        wanted = {item for pairs in extra[0].values() for item, _ in pairs}
        prices = vendor_prices(folder, wanted)
        out.append("}, buy = {")
        out.append("  -- [reagent] = what a vendor asks for one (ItemSparse BuyPrice / VendorStackCount)")
        items = sorted(prices)
        for i in range(0, len(items), 8):
            out.append("  " + " ".join("[%d] = %d," % (item, prices[item]) for item in items[i:i + 8]))
    out.append("} }")
    target = TARGETS[flavor]
    with open(target, "w", encoding="utf-8", newline="\n") as handle:
        handle.write("\n".join(out) + "\n")
    print("%d recipes (%d with reagents) written to %s" % (len(rows), with_reagents, target))


if __name__ == "__main__":
    if len(sys.argv) not in (3, 4) or (len(sys.argv) == 4 and sys.argv[3] not in TARGETS):
        print(__doc__)
        sys.exit(1)
    main(*sys.argv[1:])
