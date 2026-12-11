"""Declarative Economy Invariant & Anomaly Audit for MarketSense.

Catches pricing collapses, extreme outliers, broken monotonicity (bundles vs
singles, rarity tiers, wear scaling), and B42 classification regressions
offline in milliseconds—before ever launching Project Zomboid.
"""

from __future__ import annotations

import statistics
from collections import defaultdict
from typing import Any

from .policy_bridge import empty_policy, simulate_instance

# Ordered (cheaper, pricier) pairs checked whenever both items exist in the catalog.
MONOTONIC_PAIRS: tuple[tuple[str, str, str], ...] = (
    ("Base.Nails", "Base.NailsBox", "Single nails cheaper than NailsBox"),
    ("Base.Screws", "Base.ScrewsBox", "Single screws cheaper than ScrewsBox"),
    ("Base.BeerCan", "Base.BeerCanPack", "Single BeerCan cheaper than BeerCanPack"),
    ("Base.RippedSheets", "Base.Bandage", "RippedSheets cheaper than Bandage"),
    ("Base.Plank", "Base.Axe", "Plank cheaper than Axe"),
)

# Guardrails against verified B42.23 Java-interop classification regressions.
B42_CLASSIFICATION_GUARDS: tuple[tuple[str, str, tuple[str, ...], str], ...] = (
    ("Base.Apple", "primary", ("FoodPerishableFruits",), "Apple must classify as FoodPerishableFruits"),
    ("Base.Orange", "not_primary", ("FoodSpice",), "Orange must not fall into FoodSpice (Item.isSpice bug)"),
    ("Base.Steak", "not_primary", ("FoodSpice",), "Steak must not fall into FoodSpice (Item.isSpice bug)"),
    ("Base.WalkieTalkie1", "category", ("Electronics",), "Toys-R-Mine WalkieTalkie1 must stay Electronics"),
    ("Base.Matches", "not_category", ("Weapon",), "Matches must not become Weapon (Item.maxDamage=1.5F)"),
    ("Base.Lighter", "not_category", ("Weapon",), "Lighter must not become Weapon (Item.maxDamage=1.5F)"),
    ("Base.WaterBottle", "primary", ("LiquidWater",), "WaterBottle definition must resolve deterministically to LiquidWater"),
)


def _row_tags(row: dict[str, Any]) -> set[str]:
    tags = set()
    for key in ("tags", "expandedTags"):
        val = row.get(key)
        if isinstance(val, (list, tuple)):
            for t in val:
                if t:
                    tags.add(str(t))
    return tags


def _price_of(row: dict[str, Any]) -> float | None:
    p = row.get("price")
    if isinstance(p, (int, float)) and not isinstance(p, bool):
        return float(p)
    return None


def audit_economy(
    rows: list[dict[str, Any]],
    *,
    lua: str | None = None,
    policy: dict[str, Any] | None = None,
    sandbox_options: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Run monotonicity, regression, and anomaly checks over evaluated rows."""
    by_type = {str(r.get("fullType") or ""): r for r in rows if r.get("fullType")}
    active_rows = [r for r in rows if not r.get("policyBlocked") and _price_of(r) is not None]
    blocked_count = sum(1 for r in rows if r.get("policyBlocked"))

    # Estimate global price scale to keep outlier ceilings proportional under Harsh/Abundant.
    pol_global = (policy or {}).get("global") if isinstance(policy, dict) else {}
    global_scale = max(0.25, float((pol_global or {}).get("globalPricePercent") or 100) / 100.0)

    invariants: list[dict[str, Any]] = []
    anomalies: list[dict[str, Any]] = []

    def record_invariant(name: str, passed: bool, detail: str, severity: str = "fail") -> None:
        invariants.append({
            "name": name,
            "passed": bool(passed),
            "severity": "ok" if passed else severity,
            "detail": detail,
        })

    # 1. Pairwise bundle & tier monotonicity
    for low_id, high_id, label in MONOTONIC_PAIRS:
        low_row = by_type.get(low_id)
        high_row = by_type.get(high_id)
        if not low_row or not high_row:
            continue
        if low_row.get("policyBlocked") or high_row.get("policyBlocked"):
            continue
        p_low, p_high = _price_of(low_row), _price_of(high_row)
        if p_low is None or p_high is None:
            continue
        record_invariant(
            f"monotonic:{low_id}<{high_id}",
            p_low < p_high,
            f"{label} (${p_low:g} vs ${p_high:g})",
        )

    # 2. Rarity & Quality tier median ordering
    common_prices: list[float] = []
    rare_prices: list[float] = []
    standard_prices: list[float] = []
    luxury_prices: list[float] = []
    by_category: dict[str, list[float]] = defaultdict(list)

    for row in active_rows:
        price = _price_of(row)
        assert price is not None
        cat = str(row.get("category") or "Misc")
        by_category[cat].append(price)
        tags = _row_tags(row)
        if "Rarity.Common" in tags:
            common_prices.append(price)
        if "Rarity.Rare" in tags or "Rarity.UltraRare" in tags:
            rare_prices.append(price)
        if "Quality.Standard" in tags:
            standard_prices.append(price)
        if "Quality.Luxury" in tags:
            luxury_prices.append(price)

    if len(common_prices) >= 5 and len(rare_prices) >= 5:
        c_med = statistics.median(common_prices)
        r_med = statistics.median(rare_prices)
        record_invariant(
            "tier:rarity_common<=rare",
            c_med <= r_med,
            f"Rarity.Common median (${c_med:.1f}, n={len(common_prices)}) <= "
            f"Rarity.Rare+ median (${r_med:.1f}, n={len(rare_prices)})",
            severity="warn",
        )

    if len(standard_prices) >= 5 and len(luxury_prices) >= 5:
        s_med = statistics.median(standard_prices)
        l_med = statistics.median(luxury_prices)
        record_invariant(
            "tier:quality_standard<=luxury",
            s_med <= l_med,
            f"Quality.Standard median (${s_med:.1f}, n={len(standard_prices)}) <= "
            f"Quality.Luxury median (${l_med:.1f}, n={len(luxury_prices)})",
            severity="warn",
        )

    # 3. Optional live wear monotonicity check via persistent Lua PolicyWorker
    if lua:
        wear_probe = by_type.get("Base.Axe") or next(
            (r for r in active_rows if str(r.get("category") or "") == "Weapon"),
            None,
        )
        if wear_probe:
            sim_full = simulate_instance(
                lua, wear_probe, policy=policy or empty_policy(),
                condition_ratio=1.0, sandbox_options=sandbox_options,
            )
            sim_half = simulate_instance(
                lua, wear_probe, policy=policy or empty_policy(),
                condition_ratio=0.5, sandbox_options=sandbox_options,
            )
            p_full = float(sim_full.get("instancePrice") or 0)
            p_half = float(sim_half.get("instancePrice") or 0)
            impact = int(sim_half.get("conditionImpactPercent") or 100)
            expected_ok = (p_half <= p_full) if impact == 0 else (p_half < p_full)
            record_invariant(
                "wear:half_condition<full",
                expected_ok,
                f"{wear_probe.get('fullType')} wear: 100%=${p_full:g} -> 50%=${p_half:g} (impact={impact}%)",
            )

    # 4. B42.23 Classification Regression Guards
    for ft, mode, expected_vals, desc in B42_CLASSIFICATION_GUARDS:
        row = by_type.get(ft)
        if not row:
            continue
        primary = str(row.get("primary") or "")
        cat = str(row.get("category") or "")
        if mode == "primary":
            ok = primary in expected_vals
            actual = primary
        elif mode == "not_primary":
            ok = primary not in expected_vals
            actual = primary
        elif mode == "category":
            ok = cat in expected_vals
            actual = cat
        else:
            ok = cat not in expected_vals
            actual = cat
        record_invariant(
            f"b42_guard:{ft}",
            ok,
            f"{desc} (actual={actual})",
            severity="warn",
        )

    # 5. Pricing Anomalies ($1 floor collapses & extreme non-bundle outliers)
    floor_collapses: list[dict[str, Any]] = []
    extreme_outliers: list[dict[str, Any]] = []
    misc_cap = 1500.0 * global_scale
    food_cap = 2000.0 * global_scale

    for row in active_rows:
        price = _price_of(row)
        assert price is not None
        ft = str(row.get("fullType") or "")
        cat = str(row.get("category") or "Misc")
        tags = _row_tags(row)
        if price <= 1.0 and "Quality.Waste" not in tags and "Junk" not in tags:
            floor_collapses.append({"fullType": ft, "category": cat, "price": price})
        if cat == "Misc" and price > misc_cap:
            extreme_outliers.append({"fullType": ft, "category": cat, "price": price, "ceiling": round(misc_cap, 1)})
        elif cat == "Food" and price > food_cap and "Box" not in ft and "Pack" not in ft:
            extreme_outliers.append({"fullType": ft, "category": cat, "price": price, "ceiling": round(food_cap, 1)})

    if floor_collapses:
        anomalies.append({
            "kind": "floor_collapse",
            "severity": "warn",
            "count": len(floor_collapses),
            "sample": floor_collapses[:10],
            "message": f"{len(floor_collapses)} non-junk item(s) collapsed to <= $1",
        })
    if extreme_outliers:
        anomalies.append({
            "kind": "extreme_outlier",
            "severity": "warn",
            "count": len(extreme_outliers),
            "sample": extreme_outliers[:10],
            "message": f"{len(extreme_outliers)} item(s) exceed category outlier ceiling",
        })

    category_medians = {
        cat: {
            "count": len(vals),
            "min": int(min(vals)),
            "median": round(statistics.median(vals), 1),
            "max": int(max(vals)),
        }
        for cat, vals in sorted(by_category.items())
        if vals
    }

    failed_invariants = [i for i in invariants if not i["passed"] and i["severity"] == "fail"]
    warn_invariants = [i for i in invariants if not i["passed"] and i["severity"] == "warn"]
    status = "fail" if failed_invariants else ("warn" if (warn_invariants or anomalies) else "pass")

    return {
        "status": status,
        "totalItems": len(rows),
        "activeItems": len(active_rows),
        "blockedItems": blocked_count,
        "invariantCount": len(invariants),
        "failedInvariants": len(failed_invariants),
        "warningInvariants": len(warn_invariants),
        "anomalyCount": len(anomalies),
        "invariants": invariants,
        "anomalies": anomalies,
        "categoryMedians": category_medians,
    }


def format_economy_audit(report: dict[str, Any]) -> str:
    lines = [
        f"MarketSense Economy Audit: {str(report.get('status', 'unknown')).upper()}",
        (
            f"Items: {report.get('totalItems', 0):,} total | "
            f"{report.get('activeItems', 0):,} active | "
            f"{report.get('blockedItems', 0):,} blocked"
        ),
        (
            f"Invariants: {report.get('invariantCount', 0)} checked | "
            f"{report.get('failedInvariants', 0)} failed | "
            f"{report.get('warningInvariants', 0)} warnings | "
            f"{report.get('anomalyCount', 0)} anomaly group(s)"
        ),
        "",
        "Invariants:",
    ]
    for inv in report.get("invariants") or []:
        tag = "PASS" if inv["passed"] else inv["severity"].upper()
        lines.append(f"  [{tag:<4}] {inv['name']}: {inv['detail']}")
    anomalies = report.get("anomalies") or []
    if anomalies:
        lines.append("")
        lines.append("Anomalies:")
        for a in anomalies:
            sample = ", ".join(
                f"{s['fullType']}=${s['price']:g}" for s in (a.get("sample") or [])[:5]
            )
            lines.append(f"  [{a['severity'].upper():<4}] {a['message']} (sample: {sample})")
    return "\n".join(lines)
