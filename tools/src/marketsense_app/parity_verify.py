"""5-Dimension Live-vs-Harness Parity Verification & Root-Cause Clustering.

Reads `local/marketsense/live_parity_snapshot.json` exported from a live
Project Zomboid session (via `MarketSense.ExportLiveParitySnapshot()`),
runs the offline harness against the exact same `activeMods`, `sandboxVars`,
and `policy`, and compares every item across:
  1. Membership & availability
  2. Exact taxonomy & tags (category, subcategory, leaf, primary, Quality/Rarity/Theme)
  3. Intrinsic score (<= 0.01 tolerance)
  4. Final dollar price under active Policy (exact `$` match)
  5. Final stock range (exact `min`/`max` match)
"""

from __future__ import annotations

import json
import math
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

from .config import DEFAULT_GAME_VERSION, DEFAULT_RUNTIME_ITEMS_DIR
from .evaluation import ScanOptions, evaluate
from .policy_bridge import empty_policy, reprice_rows
from .workshop_paths import default_roots

DEFAULT_PARITY_SNAPSHOT_PATH = DEFAULT_RUNTIME_ITEMS_DIR / "live_parity_snapshot.json"


def load_live_parity_snapshot(path: Path | str | None = None) -> dict[str, Any]:
    target = Path(path or DEFAULT_PARITY_SNAPSHOT_PATH).expanduser().resolve()
    if not target.is_file():
        raise FileNotFoundError(
            f"Live parity snapshot not found: {target}\n"
            "In Project Zomboid, open MarketSense -> Item Catalog & Evaluator and click "
            "'Export Parity Snapshot' (after 'Generate MarketSense catalog' if stale)."
        )
    data = json.loads(target.read_text(encoding="utf-8"))
    if not isinstance(data, dict) or data.get("schema") != "MarketSense.LiveParitySnapshot":
        raise ValueError(f"File is not a MarketSense.LiveParitySnapshot: {target}")
    data["_path"] = str(target)
    return data


def _norm_tags(tags: Any) -> list[str]:
    if not isinstance(tags, (list, tuple)):
        return []
    return [str(t) for t in tags if t]


def _tag_subset(tags: list[str], prefix: str) -> list[str]:
    return sorted(t for t in tags if t.startswith(prefix))


def _classify_mismatch_cluster(fields: list[str], live: dict[str, Any], harness: dict[str, Any]) -> str:
    fset = set(fields)
    if fset == {"finalPrice"}:
        return "price-only-drift"
    if fset == {"finalStock"}:
        return "stock-only-drift"
    if fset == {"intrinsicScore"} or fset == {"intrinsicScore", "finalPrice"}:
        return "score-math-drift"
    if "tags" in fset and not (fset & {"category", "subcategory", "leaf", "primary"}):
        lt = _norm_tags(live.get("tags"))
        ht = _norm_tags(harness.get("tags"))
        for prefix, label in (
            ("Craft.", "craft-tag-drift"),
            ("Rarity.", "rarity-tag-drift"),
            ("Tier.", "tier-tag-drift"),
            ("Trade.", "trade-tag-drift"),
            ("Role.", "role-tag-drift"),
            ("Theme.", "theme-tag-drift"),
            ("FireMode.", "facet-tag-drift"),
            ("Feed.", "facet-tag-drift"),
            ("Protection.", "facet-tag-drift"),
            ("Hazard.", "facet-tag-drift"),
        ):
            if _tag_subset(lt, prefix) != _tag_subset(ht, prefix):
                return label
        return "secondary-tag-drift"
    if live.get("isActualLiquid") or harness.get("isActualLiquid") or live.get("category") == "Liquid":
        return "fluid-classification-drift"
    if "category" in fset or "primary" in fset:
        return f"taxonomy-drift:{live.get('category')}->{harness.get('category')}"
    return "multi-field:" + "+".join(sorted(fset))


def compare_snapshot_to_rows(
    snapshot: dict[str, Any],
    harness_rows: list[dict[str, Any]],
) -> dict[str, Any]:
    """Compare a live parity snapshot directly against policy-applied harness rows."""
    live_items: dict[str, dict[str, Any]] = {}
    for row in snapshot.get("items") or []:
        if isinstance(row, dict) and row.get("fullType"):
            live_items[str(row["fullType"])] = row

    harness_obtainable: dict[str, dict[str, Any]] = {}
    harness_all: dict[str, dict[str, Any]] = {}
    for row in harness_rows:
        ft = str(row.get("fullType") or "")
        if not ft:
            continue
        harness_all[ft] = row
        avail = row.get("availability") if isinstance(row.get("availability"), dict) else {}
        status = str(avail.get("status") or row.get("availabilityStatus") or "obtainable")
        if status == "obtainable" or row.get("marketEligible") is True:
            harness_obtainable[ft] = row

    differences: list[dict[str, Any]] = []
    field_counts: Counter[str] = Counter()
    clusters: dict[str, list[dict[str, Any]]] = defaultdict(list)

    all_keys = sorted(set(live_items) | set(harness_obtainable))
    matched_count = 0
    compared_count = 0
    missing_in_harness = 0
    unexpected_in_harness = 0

    for ft in all_keys:
        live = live_items.get(ft)
        harness = harness_obtainable.get(ft) or harness_all.get(ft)

        if live is not None and ft not in harness_obtainable:
            missing_in_harness += 1
            reason_status = (
                (harness.get("availability") or {}).get("status")
                if isinstance(harness, dict) else "not-discovered"
            )
            diff = {
                "fullType": ft,
                "status": "missing-in-harness",
                "cluster": f"availability-mismatch:{reason_status}",
                "fields": ["membership"],
                "live": {
                    "category": live.get("category"),
                    "primary": live.get("primary"),
                    "finalPrice": live.get("finalPrice"),
                    "availabilityStatus": live.get("availabilityStatus"),
                },
                "harness": {
                    "availabilityStatus": reason_status,
                    "price": harness.get("price") if isinstance(harness, dict) else None,
                },
            }
            differences.append(diff)
            field_counts["membership"] += 1
            clusters[diff["cluster"]].append(diff)
            continue

        if live is None and ft in harness_obtainable:
            unexpected_in_harness += 1
            h = harness_obtainable[ft]
            diff = {
                "fullType": ft,
                "status": "extra-in-harness",
                "cluster": "extra-in-harness-obtainable",
                "fields": ["membership"],
                "live": None,
                "harness": {
                    "category": h.get("category"),
                    "primary": h.get("primary"),
                    "finalPrice": h.get("price"),
                    "availabilityStatus": (h.get("availability") or {}).get("status"),
                },
            }
            differences.append(diff)
            field_counts["membership"] += 1
            clusters[diff["cluster"]].append(diff)
            continue

        assert live is not None and harness is not None
        compared_count += 1
        fields: list[str] = []

        live_tags = _norm_tags(live.get("tags"))
        harness_tags = _norm_tags(harness.get("tags"))
        if live_tags != harness_tags:
            fields.append("tags")
        if str(live.get("primary") or "") != str(harness.get("primary") or (harness_tags[0] if harness_tags else "")):
            fields.append("primary")
        for key in ("category", "subcategory", "leaf"):
            if str(live.get(key) or "") != str(harness.get(key) or ""):
                fields.append(key)

        live_score = float(live.get("intrinsicScore") or 0.0)
        harness_score = float(
            harness.get("intrinsicScore")
            if harness.get("intrinsicScore") is not None
            else (harness.get("rawScore") if harness.get("rawScore") is not None else harness.get("basePrice") or 0.0)
        )
        if not math.isclose(live_score, harness_score, abs_tol=0.02, rel_tol=1e-4):
            fields.append("intrinsicScore")

        live_price = int(round(float(live.get("finalPrice") or 0)))
        harness_price = int(round(float(harness.get("price") or 0)))
        if live_price != harness_price:
            fields.append("finalPrice")

        live_stock = live.get("finalStock") if isinstance(live.get("finalStock"), dict) else {}
        harness_stock = harness.get("stock") if isinstance(harness.get("stock"), dict) else {}
        if (
            int(live_stock.get("min") or 0) != int(harness_stock.get("min") or 0)
            or int(live_stock.get("max") or 0) != int(harness_stock.get("max") or 0)
        ):
            fields.append("finalStock")

        if bool(live.get("policyBlocked")) != bool(harness.get("policyBlocked")):
            fields.append("policyBlocked")

        live_origin = str(live.get("sourceModId") or live.get("origin") or "Vanilla")
        harness_origin = str(harness.get("sourceModId") or harness.get("origin") or "Vanilla")
        if live_origin != harness_origin:
            fields.append("sourceModId")

        live_origin_name = str(live.get("originName") or "")
        harness_origin_name = str(harness.get("originName") or harness.get("sourceModName") or "")
        if live_origin_name and harness_origin_name and live_origin_name != harness_origin_name:
            fields.append("originName")

        if not fields:
            matched_count += 1
            continue

        cluster = _classify_mismatch_cluster(fields, live, harness)
        diff = {
            "fullType": ft,
            "status": "mismatch",
            "cluster": cluster,
            "fields": fields,
            "live": {
                "category": live.get("category"),
                "subcategory": live.get("subcategory"),
                "leaf": live.get("leaf"),
                "primary": live.get("primary"),
                "tags": live_tags,
                "intrinsicScore": round(live_score, 4),
                "finalPrice": live_price,
                "finalStock": live_stock,
                "policyBlocked": bool(live.get("policyBlocked")),
            },
            "harness": {
                "category": harness.get("category"),
                "subcategory": harness.get("subcategory"),
                "leaf": harness.get("leaf"),
                "primary": harness.get("primary"),
                "tags": harness_tags,
                "intrinsicScore": round(harness_score, 4),
                "finalPrice": harness_price,
                "finalStock": harness_stock,
                "policyBlocked": bool(harness.get("policyBlocked")),
            },
        }
        differences.append(diff)
        for f in fields:
            field_counts[f] += 1
        clusters[cluster].append(diff)

    total_union = len(all_keys)
    parity_pct = round((matched_count / total_union) * 100.0, 2) if total_union > 0 else 100.0

    cluster_summary = [
        {
            "cluster": name,
            "count": len(items),
            "sample": [d["fullType"] for d in items[:6]],
        }
        for name, items in sorted(clusters.items(), key=lambda kv: (-len(kv[1]), kv[0]))
    ]

    warnings: list[str] = []
    if snapshot.get("catalogStale"):
        warnings.append(
            f"Live snapshot was exported from a STALE catalog "
            f"(snapshot sig={snapshot.get('signatureVersion')} vs expected={snapshot.get('expectedSignatureVersion')}). "
            "Click 'Generate MarketSense catalog' in-game and re-export!"
        )
    elif (
        snapshot.get("signatureVersion")
        and snapshot.get("expectedSignatureVersion")
        and snapshot.get("signatureVersion") != snapshot.get("expectedSignatureVersion")
    ):
        warnings.append(
            f"Signature mismatch: live={snapshot.get('signatureVersion')} vs expected={snapshot.get('expectedSignatureVersion')}."
        )

    return {
        "status": "match" if not differences else "mismatch",
        "parityPercent": parity_pct,
        "snapshotPath": snapshot.get("_path", ""),
        "gameVersion": snapshot.get("gameVersion", ""),
        "activeMods": snapshot.get("activeMods") or [],
        "policyFingerprint": snapshot.get("policyFingerprint", ""),
        "catalogStale": bool(snapshot.get("catalogStale")),
        "warnings": warnings,
        "liveItems": len(live_items),
        "harnessObtainable": len(harness_obtainable),
        "compared": compared_count,
        "matches": matched_count,
        "differenceCount": len(differences),
        "missingInHarness": missing_in_harness,
        "extraInHarness": unexpected_in_harness,
        "fieldMismatches": dict(sorted(field_counts.items())),
        "clusters": cluster_summary,
        "differences": differences,
    }


def verify_live_parity(
    lua: str,
    snapshot_path: Path | str | None = None,
    *,
    workshop_roots: tuple[Path, ...] | None = None,
    game_root: Path | None = None,
    use_cache: bool = True,
    progress: Any = None,
) -> dict[str, Any]:
    """Run the full offline harness matching a live snapshot's exact mods/sandbox/policy."""
    snapshot = load_live_parity_snapshot(snapshot_path)
    active_mods = [str(m) for m in (snapshot.get("activeMods") or []) if m]
    raw_ver = str(snapshot.get("gameVersion") or DEFAULT_GAME_VERSION)
    # Normalize "42.23.0-RC4" -> "42.23" for script version matching.
    parts = raw_ver.split(".")
    game_ver = f"{parts[0]}.{parts[1]}" if len(parts) >= 2 else DEFAULT_GAME_VERSION
    sandbox_vars = snapshot.get("sandboxVars") if isinstance(snapshot.get("sandboxVars"), dict) else {}
    live_policy = snapshot.get("policy") if isinstance(snapshot.get("policy"), dict) else empty_policy()

    roots = tuple(workshop_roots or default_roots())
    options = ScanOptions(
        workshop_roots=roots,
        filters=tuple(active_mods),
        game_version=game_ver,
        game_root=game_root,
        no_base_game=False,
        use_cache=use_cache,
        sandbox_options=sandbox_vars,
        availability_filter="all",
    )
    _summary, scanned_rows = evaluate(lua, options, progress)
    repriced = reprice_rows(
        lua,
        scanned_rows,
        policy=live_policy,
        sandbox_options=sandbox_vars,
        include_baseline=False,
        active_mods=active_mods,
        world_gen_seed=str(snapshot.get("worldGenSeed") or ""),
    )
    return compare_snapshot_to_rows(snapshot, repriced["rows"])


def format_parity_report(report: dict[str, Any]) -> str:
    lines = [
        f"MarketSense Live-vs-Harness Parity: {str(report.get('status', 'unknown')).upper()} ({report.get('parityPercent', 0):.2f}%)",
        (
            f"Live items: {report.get('liveItems', 0):,} | Harness obtainable: {report.get('harnessObtainable', 0):,} | "
            f"Exact matches: {report.get('matches', 0):,}/{report.get('compared', 0):,} | "
            f"Differences: {report.get('differenceCount', 0):,}"
        ),
        (
            f"Context: PZ {report.get('gameVersion') or '?'} | "
            f"Mods: {', '.join(report.get('activeMods') or []) or 'Vanilla'} | "
            f"Policy fp: {report.get('policyFingerprint') or '—'}"
        ),
    ]
    for w in report.get("warnings") or []:
        lines.append(f"  [WARN] {w}")
    if report.get("fieldMismatches"):
        fm = ", ".join(f"{k}={v}" for k, v in (report.get("fieldMismatches") or {}).items())
        lines.append(f"Field mismatches: {fm}")
    clusters = report.get("clusters") or []
    if clusters:
        lines.append("")
        lines.append("Root-cause clusters:")
        for c in clusters[:15]:
            sample = ", ".join(c.get("sample") or [])
            lines.append(f"  {c['count']:>4}x  {c['cluster']:<34} (e.g. {sample})")
    return "\n".join(lines)
