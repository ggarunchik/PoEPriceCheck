#!/usr/bin/env python3
"""Adds items and stats missing from Data/poe2, taken from Exiled Exchange 2's data files (MIT).

A fallback for when the trade site refuses scripts/refresh_data.sh. Only adds, never changes or removes.
Run: python3 -I tools/merge_ee2.py <dir with items.ndjson and stats.ndjson> Data/poe2
"""
import json
import sys

CATEGORY = {
    "Body Armour": "armour.chest", "Helmet": "armour.helmet", "Gloves": "armour.gloves", "Boots": "armour.boots",
    "Shield": "armour.shield", "Targe": "armour.shield", "CrestShield": "armour.shield", "Buckler": "armour.buckler",
    "Focus": "armour.focus", "Quiver": "armour.quiver", "Amulet": "accessory.amulet", "Ring": "accessory.ring",
    "Belt": "accessory.belt", "One Hand Mace": "weapon.onemace", "Two Hand Mace": "weapon.twomace",
    "Warstaff": "weapon.warstaff", "Spear": "weapon.spear", "Bow": "weapon.bow", "Crossbow": "weapon.crossbow",
    "Talisman": "weapon.talisman", "One Hand Sword": "weapon.onesword", "Two Hand Sword": "weapon.twosword",
    "Dagger": "weapon.dagger", "Staff": "weapon.staff", "Wand": "weapon.wand", "Sceptre": "weapon.sceptre",
    "Jewel": "jewel",
}
CURRENCY = {"Currency", "SoulCore", "AssassinCoin", "PinnacleKey"}


def rows(path):
    with open(path, encoding="utf-8") as f:
        return [json.loads(line) for line in f if line.strip()]


def main():
    src, out = sys.argv[1], sys.argv[2]
    items, stats, bases = (json.load(open(f"{out}/{n}.json", encoding="utf-8")) for n in ("items", "stats", "base_items"))
    group = {g["id"]: g["entries"] for g in items["result"]}
    types = {e["type"] for es in group.values() for e in es}
    uniques = {(e.get("name"), e["type"]) for es in group.values() for e in es}
    added = {"uniques": 0, "items": 0, "gems": 0, "stats": 0}

    for r in rows(f"{src}/items.ndjson"):
        name = r.get("refName")
        if not name:
            continue
        kind, cat = r["namespace"], (r.get("craftable") or {}).get("category")
        if kind == "UNIQUE":
            key = (name, r["unique"]["base"])
            if key not in uniques:
                uniques.add(key)
                # The group doesn't matter to the app for uniques.
                group["accessory"].append({"name": name, "type": key[1], "text": " ".join(key), "flags": {"unique": True}})
                added["uniques"] += 1
        elif name not in types and kind == "GEM":
            types.add(name)
            group["gem"].append({"type": name})
            added["gems"] += 1
        elif name not in types and (cat in CATEGORY or cat in CURRENCY or cat == "TrapTool"):
            types.add(name)
            c = CATEGORY.get(cat, "currency" if cat in CURRENCY else "weapon.trap")
            group[c.split(".")[0]].append({"type": name})
            if cat in CATEGORY:
                bases[name] = CATEGORY[cat]
            added["items"] += 1

    stat_group = {g["id"]: g["entries"] for g in stats["result"]}
    ids = {e["id"] for es in stat_group.values() for e in es}
    for s in rows(f"{src}/stats.ndjson"):
        for i in {i for v in ((s.get("trade") or {}).get("ids") or {}).values() for i in v}:
            kind = i.split(".")[0]
            if i in ids or kind not in stat_group:
                continue
            ids.add(i)
            stat_group[kind].append({"id": i, "text": s["ref"], "type": kind})
            added["stats"] += 1

    for n, d in (("items", items), ("stats", stats)):
        json.dump(d, open(f"{out}/{n}.json", "w", encoding="utf-8"), ensure_ascii=False, separators=(",", ":"))
    json.dump(dict(sorted(bases.items())), open(f"{out}/base_items.json", "w", encoding="utf-8"), indent=0, ensure_ascii=False)
    print(added)


if __name__ == "__main__":
    main()
