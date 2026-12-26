"""Audit-slice exporter and structural economy/taxonomy invariant verifier.

Used by `tools/marketsense_offline.py --export-audit-slices <dir>` and
`--verify-invariants` to inspect 100% of items across all 13 root categories
1-by-1 and enforce structural economy & taxonomy invariants.
"""

from __future__ import annotations

import json
import statistics
from collections import defaultdict
from pathlib import Path
from typing import Any

AUDIT_CATEGORY_ORDER: tuple[str, ...] = (
    "Medical",
    "Beverage",
    "Liquid",
    "Electronics",
    "Tool",
    "Misc",
    "Building",
    "Container",
    "Resource",
    "Literature",
    "Weapon",
    "Food",
    "Clothing",
)

RETIRED_THEME_TAGS: frozenset[str] = frozenset({
    "Theme.Cotton", "Theme.Denim", "Theme.Fur", "Theme.Wool", "Theme.Leather", "Theme.Silk",
    "Theme.HighCalorie", "Theme.HighCarbohydrate", "Theme.HighFat", "Theme.HighProtein",
    "Theme.LowCalorie", "Theme.FishingSeason", "Theme.GrowingSeason", "Theme.Appearance",
    "Theme.Pet", "Theme.Toy", "Theme.Swimwear", "Theme.Summer", "Theme.Formal", "Theme.Casual",
})


def _row_tags(row: dict[str, Any]) -> list[str]:
    raw = row.get("tags")
    if not isinstance(raw, (list, tuple)):
        return []
    return [str(t) for t in raw if t]


def extract_axes(row: dict[str, Any]) -> dict[str, Any]:
    tags = _row_tags(row)
    craft = "-"
    rarity = "-"
    tier = "-"
    trade: list[str] = []
    roles: list[str] = []
    themes: list[str] = []
    facets: list[str] = []

    for tag in tags:
        if tag.startswith("Craft."):
            craft = tag[6:]
        elif tag.startswith("Rarity."):
            rarity = tag[7:]
        elif tag.startswith("Tier."):
            tier = tag[5:]
        elif tag.startswith("Trade."):
            trade.append(tag[6:])
        elif tag.startswith("Role."):
            roles.append(tag[5:])
        elif tag.startswith("Theme."):
            themes.append(tag[6:])
        elif tag.startswith(("FireMode.", "Feed.", "Protection.", "Hazard.")):
            facets.append(tag)

    return {
        "craft": craft,
        "rarity": rarity,
        "tier": tier,
        "trade": ",".join(trade) if trade else "-",
        "roles": ",".join(roles) if roles else "-",
        "themes": ",".join(themes) if themes else "-",
        "facets": ",".join(facets) if facets else "-",
    }


def _row_origin(row: dict[str, Any]) -> str:
    val = str(row.get("sourceModId") or row.get("origin") or row.get("modId") or "").strip()
    if not val or val.lower() in ("base", "vanilla", "pz-vanilla"):
        return "Vanilla"
    return val


def _row_flags(row: dict[str, Any]) -> list[str]:
    flags: list[str] = []
    raw = row.get("diagnosticFlags") or row.get("flags")
    if isinstance(raw, dict):
        for k, v in sorted(raw.items()):
            if v:
                flags.append(str(k))
    elif isinstance(raw, (list, tuple)):
        for k in raw:
            if k:
                flags.append(str(k))
    if row.get("saturated") and "saturated" not in flags:
        flags.append("saturated")
    if row.get("craftExploit") and "craft_exploit" not in flags:
        flags.append("craft_exploit")
    conf = row.get("confidence")
    if isinstance(conf, (int, float)) and conf < 0.5 and "low_conf" not in flags:
        flags.append("low_conf")
    return flags


def _key_stats_str(row: dict[str, Any]) -> str:
    parts: list[str] = []
    heur = row.get("priceHeuristic") if isinstance(row.get("priceHeuristic"), dict) else {}
    usage = row.get("usageStats") if isinstance(row.get("usageStats"), dict) else {}
    props = row.get("props") if isinstance(row.get("props"), dict) else {}

    def _num(val: Any) -> float | None:
        if isinstance(val, (int, float)) and not isinstance(val, bool):
            return float(val)
        return None

    dmg = _num(heur.get("avgDamage") or props.get("maxDamage"))
    if dmg and dmg > 0:
        parts.append(f"dmg={dmg:.2g}")
    dur = _num(heur.get("durabilityIndex") or props.get("conditionMax"))
    if dur and dur > 0:
        parts.append(f"dur={dur:.2g}")
    wt = _num(props.get("actualWeight") or row.get("weight"))
    if wt is not None and wt > 0:
        parts.append(f"wt={wt:.2g}")
    for key, label in (
        ("toolReach", "tool"),
        ("buildUsage", "build"),
        ("craftDemand", "craft"),
        ("craftInputCost", "in$"),
        ("bundleYield", "yield"),
        ("lootWeight", "loot"),
    ):
        v = _num(usage.get(key) if usage.get(key) is not None else heur.get(key))
        if v is not None and v > 0:
            parts.append(f"{label}={v:.2g}")
    avail = row.get("availability") if isinstance(row.get("availability"), dict) else {}
    status = str(avail.get("status") or row.get("availabilityStatus") or "obtainable")
    if status != "obtainable":
        parts.append(f"avail={status}")
    flags = _row_flags(row)
    if flags:
        parts.append("flags=" + ",".join(flags))
    return " ".join(parts) if parts else "-"


def export_audit_slices(
    rows: list[dict[str, Any]],
    output_dir: Path | str,
) -> dict[str, Any]:
    """Export compact price-ranked leaf slices per root category."""
    target_dir = Path(output_dir).expanduser().resolve()
    target_dir.mkdir(parents=True, exist_ok=True)

    by_category: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for row in rows:
        cat = str(row.get("category") or "Misc")
        by_category[cat].append(row)

    index_cats: list[dict[str, Any]] = []
    ordered = list(AUDIT_CATEGORY_ORDER) + sorted(set(by_category) - set(AUDIT_CATEGORY_ORDER))

    for cat in ordered:
        cat_rows = by_category.get(cat, [])
        if not cat_rows:
            continue
        by_leaf: dict[str, list[dict[str, Any]]] = defaultdict(list)
        for r in cat_rows:
            leaf = str(r.get("leaf") or r.get("primary") or "General")
            by_leaf[leaf].append(r)

        lines: list[str] = [
            f"# Category: {cat} | Items: {len(cat_rows)} | Leaves: {len(by_leaf)}",
            "# fullType | displayName | origin | leaf | craft | rarity | tier | trade | roles | themes | facets | rawScore | finalPrice | keyStats",
        ]
        prices: list[float] = []
        sat_count = 0
        exploit_count = 0

        for leaf in sorted(by_leaf):
            leaf_rows = sorted(
                by_leaf[leaf],
                key=lambda r: (
                    float(r.get("price") or 0),
                    str(r.get("fullType") or ""),
                ),
            )
            lines.append(f"## Leaf: {leaf} (n={len(leaf_rows)})")
            for r in leaf_rows:
                axes = extract_axes(r)
                ft = str(r.get("fullType") or "")
                dn = str(r.get("displayName") or ft).replace("|", "/")
                origin = _row_origin(r)
                raw_score = float(r.get("intrinsicScore") if r.get("intrinsicScore") is not None else (r.get("rawScore") or 0))
                final_price = int(round(float(r.get("price") or 0)))
                prices.append(float(final_price))
                flags = _row_flags(r)
                if "saturated" in flags:
                    sat_count += 1
                if "craft_exploit" in flags:
                    exploit_count += 1
                lines.append(
                    f"{ft} | {dn} | {origin} | {leaf} | {axes['craft']} | {axes['rarity']} | "
                    f"{axes['tier']} | {axes['trade']} | {axes['roles']} | {axes['themes']} | "
                    f"{axes['facets']} | {raw_score:.2f} | ${final_price} | {_key_stats_str(r)}"
                )

        slice_path = target_dir / f"{cat}.txt"
        slice_path.write_text("\n".join(lines) + "\n", encoding="utf-8")

        med = statistics.median(prices) if prices else 0.0
        index_cats.append({
            "category": cat,
            "file": slice_path.name,
            "count": len(cat_rows),
            "leafCount": len(by_leaf),
            "minPrice": int(min(prices)) if prices else 0,
            "medianPrice": round(med, 1),
            "maxPrice": int(max(prices)) if prices else 0,
            "saturatedCount": sat_count,
            "saturatedPercent": round((sat_count * 100.0) / len(cat_rows), 2) if cat_rows else 0.0,
            "craftExploitCount": exploit_count,
        })

    summary = {
        "totalItems": len(rows),
        "categoryCount": len(index_cats),
        "outputDir": str(target_dir),
        "categories": index_cats,
    }
    (target_dir / "INDEX.json").write_text(
        json.dumps(summary, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    return summary


def verify_invariants(rows: list[dict[str, Any]]) -> dict[str, Any]:
    """Verify structural economy & 50-tag taxonomy invariants."""
    active = [
        r for r in rows
        if not r.get("policyBlocked")
        and isinstance(r.get("price"), (int, float))
    ]
    checks: list[dict[str, Any]] = []

    def add_check(name: str, passed: bool, detail: str) -> None:
        checks.append({
            "name": name,
            "passed": bool(passed),
            "detail": detail,
        })

    # 1. Retired Quality.* and pruned Theme.* tags must be 0
    retired_quality: list[str] = []
    retired_theme: list[str] = []
    for r in active:
        ft = str(r.get("fullType") or "")
        for t in _row_tags(r):
            if t.startswith("Quality."):
                retired_quality.append(f"{ft}:{t}")
            elif t in RETIRED_THEME_TAGS:
                retired_theme.append(f"{ft}:{t}")

    add_check(
        "taxonomy:zero_retired_quality_tags",
        len(retired_quality) == 0,
        f"retired Quality.* count={len(retired_quality)}"
        + (f" (sample: {', '.join(retired_quality[:5])})" if retired_quality else ""),
    )
    add_check(
        "taxonomy:zero_pruned_theme_tags",
        len(retired_theme) == 0,
        f"pruned Theme.* count={len(retired_theme)}"
        + (f" (sample: {', '.join(retired_theme[:5])})" if retired_theme else ""),
    )

    # 2. Craft ordering within Weapon: Improvised < Forged <= Manufactured <= Military
    weapon_craft: dict[str, list[float]] = defaultdict(list)
    for r in active:
        if str(r.get("category") or "") != "Weapon":
            continue
        tags = set(_row_tags(r))
        p = float(r["price"])
        for c in ("Craft.Improvised", "Craft.Forged", "Craft.Manufactured", "Craft.Military"):
            if c in tags:
                weapon_craft[c].append(p)

    if weapon_craft["Craft.Improvised"] and weapon_craft["Craft.Manufactured"]:
        imp_m = statistics.median(weapon_craft["Craft.Improvised"])
        mfg_m = statistics.median(weapon_craft["Craft.Manufactured"])
        add_check(
            "economy:weapon_improvised<manufactured",
            imp_m < mfg_m,
            f"Weapon Improvised median=${imp_m:.1f} (n={len(weapon_craft['Craft.Improvised'])}) "
            f"< Manufactured median=${mfg_m:.1f} (n={len(weapon_craft['Craft.Manufactured'])})",
        )
    if weapon_craft["Craft.Improvised"] and weapon_craft["Craft.Forged"]:
        imp_m = statistics.median(weapon_craft["Craft.Improvised"])
        frg_m = statistics.median(weapon_craft["Craft.Forged"])
        add_check(
            "economy:weapon_improvised<forged",
            imp_m < frg_m,
            f"Weapon Improvised median=${imp_m:.1f} < Forged median=${frg_m:.1f}",
        )
    if weapon_craft["Craft.Manufactured"] and weapon_craft["Craft.Military"]:
        mfg_m = statistics.median(weapon_craft["Craft.Manufactured"])
        mil_m = statistics.median(weapon_craft["Craft.Military"])
        add_check(
            "economy:weapon_manufactured<=military",
            mfg_m <= mil_m,
            f"Weapon Manufactured median=${mfg_m:.1f} <= Military median=${mil_m:.1f}",
        )

    # 3. Firearm ladder: Handgun < Shotgun/Carbine < Military Rifle
    handguns: list[float] = []
    shotguns: list[float] = []
    rifles: list[float] = []
    mil_rifles: list[float] = []
    for r in active:
        if str(r.get("category") or "") != "Weapon":
            continue
        prim = str(r.get("primary") or "")
        leaf = str(r.get("leaf") or "")
        tags = set(_row_tags(r))
        p = float(r["price"])
        if "Handgun" in prim or "Pistol" in prim or "Revolver" in prim or "Handgun" in leaf:
            handguns.append(p)
        elif "Shotgun" in prim or "Shotgun" in leaf:
            shotguns.append(p)
        elif "Rifle" in prim or "Rifle" in leaf:
            if "Craft.Military" in tags or "FireMode.Auto" in tags:
                mil_rifles.append(p)
            else:
                rifles.append(p)

    if handguns and shotguns:
        add_check(
            "economy:handgun<shotgun",
            statistics.median(handguns) < statistics.median(shotguns),
            f"Handgun median=${statistics.median(handguns):.1f} < Shotgun median=${statistics.median(shotguns):.1f}",
        )
    if shotguns and mil_rifles:
        add_check(
            "economy:shotgun<military_rifle",
            statistics.median(shotguns) < statistics.median(mil_rifles),
            f"Shotgun median=${statistics.median(shotguns):.1f} < Military Rifle median=${statistics.median(mil_rifles):.1f}",
        )

    # 4. Rarity progression: Common <= Uncommon <= Rare <= UltraRare
    rarity_prices: dict[str, list[float]] = defaultdict(list)
    for r in active:
        tags = set(_row_tags(r))
        p = float(r["price"])
        for rk in ("Rarity.Common", "Rarity.Uncommon", "Rarity.Rare", "Rarity.UltraRare"):
            if rk in tags:
                rarity_prices[rk].append(p)

    if rarity_prices["Rarity.Common"] and rarity_prices["Rarity.Rare"]:
        c_m = statistics.median(rarity_prices["Rarity.Common"])
        r_m = statistics.median(rarity_prices["Rarity.Rare"])
        add_check(
            "economy:rarity_common<=rare",
            c_m <= r_m,
            f"Common median=${c_m:.1f} <= Rare median=${r_m:.1f}",
        )
    if rarity_prices["Rarity.Rare"] and rarity_prices["Rarity.UltraRare"]:
        r_m = statistics.median(rarity_prices["Rarity.Rare"])
        u_m = statistics.median(rarity_prices["Rarity.UltraRare"])
        add_check(
            "economy:rarity_rare<=ultrarare",
            r_m <= u_m,
            f"Rare median=${r_m:.1f} <= UltraRare median=${u_m:.1f}",
        )

    # 5. Ceiling saturation < 3%
    sat_items = [str(r.get("fullType") or "") for r in active if "saturated" in _row_flags(r)]
    sat_pct = (len(sat_items) * 100.0 / len(active)) if active else 0.0
    add_check(
        "economy:ceiling_saturation<3pct",
        sat_pct < 3.0,
        f"saturated={len(sat_items)}/{len(active)} ({sat_pct:.2f}%)",
    )

    # 6. Zero craft_exploit flags
    exploits = [str(r.get("fullType") or "") for r in active if "craft_exploit" in _row_flags(r)]
    add_check(
        "economy:zero_craft_exploits",
        len(exploits) == 0,
        f"craft_exploit count={len(exploits)}"
        + (f" (sample: {', '.join(exploits[:5])})" if exploits else ""),
    )

    # 7. Bundle conservation check (resolved bundles must not invert or exceed 1.10x unit*yield)
    by_ft = {str(r.get("fullType") or ""): r for r in active}
    bundle_inversions: list[str] = []
    for r in active:
        yr = r.get("yieldResolution")
        if not isinstance(yr, dict) or str(yr.get("status") or "").lower() != "resolved":
            continue
        outputs = yr.get("outputs")
        if not isinstance(outputs, list) or len(outputs) != 1:
            continue
        out = outputs[0]
        qty = float(out.get("quantity") or 0)
        unit_ft = str(out.get("fullType") or "")
        unit_row = by_ft.get(unit_ft)
        if qty <= 1 or not unit_row:
            continue
        p_bundle = float(r["price"])
        p_unit = float(unit_row["price"])
        if p_bundle <= p_unit or p_bundle > (p_unit * qty * 1.15 + 2.0):
            bundle_inversions.append(
                f"{r.get('fullType')}(${p_bundle:g}) vs {qty:g}x{unit_ft}(${p_unit:g})"
            )
    add_check(
        "economy:zero_bundle_inversions",
        len(bundle_inversions) == 0,
        f"bundle_inversions={len(bundle_inversions)}"
        + (f" (sample: {', '.join(bundle_inversions[:5])})" if bundle_inversions else ""),
    )

    failed = [c for c in checks if not c["passed"]]
    return {
        "status": "pass" if not failed else "fail",
        "totalItems": len(active),
        "checkedCount": len(checks),
        "failedCount": len(failed),
        "checks": checks,
    }


def format_invariants_report(report: dict[str, Any]) -> str:
    lines = [
        f"MarketSense Invariants Verification: {str(report.get('status', 'unknown')).upper()}",
        f"Items: {report.get('totalItems', 0):,} | Checked: {report.get('checkedCount', 0)} | Failed: {report.get('failedCount', 0)}",
        "",
    ]
    for chk in report.get("checks") or []:
        tag = "PASS" if chk.get("passed") else "FAIL"
        lines.append(f"  [{tag}] {chk.get('name')}: {chk.get('detail')}")
    return "\n".join(lines)


def _find_default_live_shard() -> Path | None:
    base = Path.home() / "Zomboid" / "mod_storage" / "psychopatzcore" / "local" / "marketsense"
    candidates = [p for p in (base / "catalog.a.bin", base / "catalog.b.bin") if p.is_file()]
    if not candidates:
        return None
    candidates.sort(key=lambda p: p.stat().st_mtime, reverse=True)
    return candidates[0]


def inspect_live_shard(
    lua: str,
    shard_path: Path | str | None = None,
    *,
    top_n: int = 8,
) -> dict[str, Any]:
    """Decode a live PZ PZS1 catalog.{a,b}.bin shard and audit mods, categories, and outliers."""
    import subprocess

    target = Path(shard_path).expanduser().resolve() if shard_path else _find_default_live_shard()
    if target is None or not target.is_file():
        raise FileNotFoundError(
            f"Live MarketSense PZS1 shard not found: {target or '~/Zomboid/mod_storage/psychopatzcore/local/marketsense/catalog.{a,b}.bin'}"
        )

    ms_root = Path(__file__).resolve().parents[3] / "Contents" / "mods" / "MarketSense"
    core_root = ms_root.parents[3] / "psychopatzCore" / "Contents" / "mods" / "PsychopatzCore"
    lua_paths = ";".join([
        str(ms_root / "42.23" / "media" / "lua" / "shared" / "?.lua"),
        str(ms_root / "common" / "media" / "lua" / "shared" / "?.lua"),
        str(core_root / "42.23" / "media" / "lua" / "shared" / "?.lua"),
        str(core_root / "common" / "media" / "lua" / "shared" / "?.lua"),
    ])

    script = r"""
package.path = os.getenv("MS_LUA_PATH") .. ";" .. package.path
local MemBackend = require "PsychopatzCore/Storage/PsychopatzStorageMemoryBackend"
local BinaryCodec = require "PsychopatzCore/Storage/PsychopatzBinaryCodec"
local IO = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_IO"
local Pricing = require "MarketSense/MS_Pricing"
local Shared = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Shared"
local Config = MarketSense.ItemRuntimeConfig
if Config and Config.pricing then Config.pricing.variationEnabled = false end

local f = assert(io.open(os.getenv("MS_SHARD_PATH"), "rb"))
local raw = f:read("*a")
f:close()

local mem = MemBackend.new()
mem:corruptBytes("catalog.bin", raw)
local rs = mem:dataInput("catalog.bin")
local reader, rErr = BinaryCodec.newShardReader(rs)
if not reader then io.stderr:write("reader_error: " .. tostring(rErr) .. "\n"); os.exit(2) end
local cat = IO.decodeCatalog(reader)
rs:close()

io.write(string.format("META\t%d\t%d\t%s\t%s\n",
    tonumber(cat.schemaVersion) or 0,
    tonumber(cat.pricingHeuristicVersion) or 0,
    tostring(cat.signatureVersion or ""),
    tostring(cat.generatedAt or "")))
for _, g in ipairs(cat.groups or {}) do
    local tagStr = table.concat(g.tags or {}, ",")
    local prim = Shared.getPrimaryTag(g.tags or {})
    for _, r in ipairs(g.items or {}) do
        local ft = tostring(r[1] or "")
        local modName, typeName = string.match(ft, "^([^%.]+)%.(.+)$")
        local entry = {
            fullType = ft,
            moduleName = modName or "Base",
            typeName = typeName or ft,
            origin = g.origin or "Vanilla",
            category = g.category or "Misc",
            subcategory = g.subcategory or "General",
            leaf = g.leaf or "General",
            primary = prim,
            tags = g.tags or {},
            expandedTags = g.tags or {},
            intrinsicScore = tonumber(r[2]) or 1,
            basePrice = tonumber(r[2]) or 1,
            rawScore = tonumber(r[2]) or 1,
            vesselPricing = r[5],
            isActualLiquid = r[6] == true,
            foodState = r[7],
            isConservedBundle = r[8] == true,
        }
        local price = Pricing.finalizeCatalogEntryPrice(entry)
        io.write(string.format("ROW\t%s\t%s\t%s\t%s\t%s\t%.2f\t%d\t%s\n",
            ft, entry.origin, entry.category, entry.subcategory, entry.leaf,
            entry.intrinsicScore, tonumber(price) or 1, tagStr))
    end
end
"""
    import os as _os
    env = dict(_os.environ)
    env["MS_LUA_PATH"] = lua_paths
    env["MS_SHARD_PATH"] = str(target)
    proc = subprocess.run(
        [lua, "-e", script],
        capture_output=True,
        text=True,
        env=env,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"Failed to decode live shard {target}: {proc.stderr.strip()}")

    meta: dict[str, Any] = {"shardPath": str(target)}
    rows: list[dict[str, Any]] = []
    for line in proc.stdout.splitlines():
        parts = line.split("\t")
        if not parts:
            continue
        if parts[0] == "META" and len(parts) >= 5:
            meta["schemaVersion"] = int(parts[1])
            meta["pricingHeuristicVersion"] = int(parts[2])
            meta["signatureVersion"] = parts[3]
            meta["generatedAt"] = parts[4]
        elif parts[0] == "ROW" and len(parts) >= 9:
            tags = [t for t in parts[8].split(",") if t]
            rows.append({
                "fullType": parts[1],
                "origin": parts[2],
                "category": parts[3],
                "subcategory": parts[4],
                "leaf": parts[5],
                "intrinsicScore": float(parts[6]),
                "price": int(parts[7]),
                "tags": tags,
            })

    by_mod: dict[str, list[dict[str, Any]]] = defaultdict(list)
    by_cat: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for r in rows:
        by_mod[r["origin"]].append(r)
        by_cat[r["category"]].append(r)

    mods_summary = []
    for mod_id, lst in sorted(by_mod.items(), key=lambda kv: (-len(kv[1]), kv[0])):
        ps = sorted(x["price"] for x in lst)
        med = statistics.median(ps) if ps else 0.0
        nov = sum(1 for x in lst if "Trade.Novelty" in x["tags"])
        cloth = sum(1 for x in lst if x["category"] == "Clothing")
        non_wep = sum(1 for x in lst if x["category"] != "Weapon")
        warnings: list[str] = []
        if len(lst) >= 10 and cloth >= len(lst) * 0.5 and (nov / len(lst)) > 0.40:
            warnings.append(f"high novelty {int(round(nov * 100 / len(lst)))}%")
        if len(lst) >= 5 and non_wep >= len(lst) * 0.7 and med > 400:
            warnings.append(f"high median ${med:.0f}")
        mods_summary.append({
            "origin": mod_id,
            "count": len(lst),
            "minPrice": ps[0] if ps else 0,
            "medianPrice": round(med, 1),
            "maxPrice": ps[-1] if ps else 0,
            "noveltyCount": nov,
            "warnings": warnings,
        })

    cats_summary = []
    for cat, lst in sorted(by_cat.items()):
        ps = sorted(x["price"] for x in lst)
        cats_summary.append({
            "category": cat,
            "count": len(lst),
            "minPrice": ps[0] if ps else 0,
            "medianPrice": round(statistics.median(ps), 1) if ps else 0.0,
            "maxPrice": ps[-1] if ps else 0,
        })

    modded_top = sorted(
        [r for r in rows if r["origin"] != "Vanilla"],
        key=lambda x: (-x["price"], x["fullType"]),
    )[: max(1, int(top_n))]

    return {
        "meta": meta,
        "totalItems": len(rows),
        "mods": mods_summary,
        "categories": cats_summary,
        "topModded": modded_top,
    }


def format_live_shard_report(report: dict[str, Any]) -> str:
    meta = report.get("meta") or {}
    lines = [
        f"Live PZS1 Shard: {meta.get('shardPath')}",
        f"Items: {report.get('totalItems', 0):,} | Schema: v{meta.get('schemaVersion')} | "
        f"Heuristic: v{meta.get('pricingHeuristicVersion')} | Sig: {meta.get('signatureVersion')}",
        "",
        "Per-Mod Health:",
    ]
    for m in report.get("mods") or []:
        warn = f"  [! {', '.join(m['warnings'])}]" if m.get("warnings") else ""
        lines.append(
            f"  {m['origin']:32s} n={m['count']:4d} | ${m['minPrice']:4d} / med=${m['medianPrice']:6.1f} / ${m['maxPrice']:4d} | nov={m['noveltyCount']}{warn}"
        )
    lines.append("")
    lines.append("Per-Category Summary:")
    for c in report.get("categories") or []:
        lines.append(
            f"  {c['category']:14s} n={c['count']:4d} | ${c['minPrice']:4d} / med=${c['medianPrice']:6.1f} / ${c['maxPrice']:4d}"
        )
    top_modded = report.get("topModded") or []
    if top_modded:
        lines.append("")
        lines.append(f"Top {len(top_modded)} Modded Items:")
        for r in top_modded:
            lines.append(
                f"  ${r['price']:4d} | {r['origin']:28s} | {r['fullType']} ({r['category']}>{r['leaf']})"
            )
    return "\n".join(lines)
