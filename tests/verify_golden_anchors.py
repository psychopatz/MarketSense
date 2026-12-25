#!/usr/bin/env python3
"""Enforce MarketSense/tests/golden_economy_anchors.json structural & scale invariants."""

from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ANCHORS_PATH = ROOT / "tests" / "golden_economy_anchors.json"
ALLOWED_CRAFT = {"Improvised", "Handcrafted", "Forged", "Manufactured", "Military"}
ALLOWED_RARITY = {"Common", "Uncommon", "Rare", "UltraRare"}
ALLOWED_TRADE = {"Staple", "Specialty", "Luxury", "Novelty", "Perishable", "Unsellable"}


def main() -> int:
    if not ANCHORS_PATH.exists():
        print(f"FAIL missing {ANCHORS_PATH}")
        return 1
    data = json.loads(ANCHORS_PATH.read_text(encoding="utf-8"))
    anchors = data.get("anchors") or []
    if len(anchors) < 150:
        print(f"FAIL expected >= 150 golden anchors, found {len(anchors)}")
        return 1

    by_ft = {}
    categories = set()
    errors = []
    for rec in anchors:
        ft = str(rec.get("fullType") or "")
        cat = str(rec.get("category") or "")
        price = int(rec.get("price") or 0)
        lo = int(rec.get("minExpected") or 0)
        hi = int(rec.get("maxExpected") or 0)
        if not ft or not cat:
            errors.append(f"invalid anchor entry: {rec}")
            continue
        by_ft[ft] = rec
        categories.add(cat)
        if not (lo <= price <= hi):
            errors.append(f"{ft}: price ${price} outside expected band [${lo}..${hi}]")
        if rec.get("craft") not in ALLOWED_CRAFT:
            errors.append(f"{ft}: invalid craft {rec.get('craft')!r}")
        if rec.get("rarity") not in ALLOWED_RARITY:
            errors.append(f"{ft}: invalid rarity {rec.get('rarity')!r}")
        for tr in rec.get("trade") or []:
            if tr not in ALLOWED_TRADE:
                errors.append(f"{ft}: invalid trade tag {tr!r}")

    if len(categories) < 12:
        errors.append(f"expected >= 12 active root categories covered, got {len(categories)}")

    # Key 1993 grounded economy ordering assertions
    def check_order(a: str, b: str, label: str) -> None:
        if a in by_ft and b in by_ft:
            if not (by_ft[a]["price"] < by_ft[b]["price"]):
                errors.append(
                    f"order {label}: {a}=${by_ft[a]['price']} must be < {b}=${by_ft[b]['price']}"
                )

    check_order("Base.Nails", "Base.NailsBox", "unit < bundle")
    check_order("Base.RippedSheets", "Base.Bandage", "improvised < bandage")
    check_order("Base.Bandage", "Base.Antibiotics", "bandage < antibiotics")
    check_order("Base.Revolver_CapGun", "Base.Pistol", "toy < handgun")
    check_order("Base.Pistol", "Base.Shotgun", "handgun < shotgun")
    check_order("Base.Shotgun", "Base.AssaultRifle", "shotgun < military rifle")
    check_order("Base.Plasticbag", "Base.Bag_Schoolbag", "utility bag < schoolbag")
    check_order("Base.Bag_Schoolbag", "Base.Bag_ALICEpack_Army", "schoolbag < ALICE pack")
    check_order("Base.Log", "Base.Generator", "log < generator")

    if errors:
        print(f"FAIL golden_economy_anchors ({len(errors)} error(s)):")
        for err in errors[:20]:
            print(f"  - {err}")
        return 1

    print(
        f"PASS golden_economy_anchors: {len(anchors)} anchors across "
        f"{len(categories)} categories verified"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
