"""Shared MarketSense.Policy bridge between the desktop harness and real Lua mod.

Reads and writes the exact same ModStorage paths used in-game by MS_PolicyStore:
  - Saved presets:     ~/Zomboid/mod_storage/psychopatzcore/local/marketsense/presets/*.json
  - Pre-game staging:  ~/Zomboid/mod_storage/psychopatzcore/local/marketsense/pending_policy.json
  - World policies:    ~/Zomboid/mod_storage/psychopatzcore/worlds/<uuid>/marketsense/policy.{a,b}.bin
  - Runtime catalog:   ~/Zomboid/mod_storage/psychopatzcore/local/marketsense/catalog.{a,b}.bin

All sanitization, CRC32 MS1 share-code encoding/decoding, diffing, catalog
re-pricing (~100 ms for 4,414 items), and instance simulation execute through
the real Lua `MS_PolicySchema` + `MS_PolicyEngine` via `policy_reprice.lua`.
"""

from __future__ import annotations

import json
import os
import re
import statistics
from collections import defaultdict
from pathlib import Path
from typing import Any

from .config import DEFAULT_RUNTIME_ITEMS_DIR
from .policy_worker import (
    catalog_fingerprint,
    get_policy_worker,
    shutdown_policy_workers,
)
from .reporting import build_summary
from .runtime_loading import decode_pzs1_world_policy, load_runtime_items

PZ_WORLDS_ROOT = DEFAULT_RUNTIME_ITEMS_DIR.parents[1] / "worlds"

PRESET_PROFILES: dict[int, dict[str, Any]] = {
    1: {
        "id": 1,
        "name": "Standard (Default)",
        "shortName": "Standard",
        "globalPricePercent": 100,
        "globalStockPercent": 100,
        "rareItemPremiumPercent": 100,
        "usedConditionImpactPercent": 100,
        "priceVariationPercent": 8,
    },
    2: {
        "id": 2,
        "name": "Abundant (Cheaper & More Stock)",
        "shortName": "Abundant",
        "globalPricePercent": 65,
        "globalStockPercent": 140,
        "rareItemPremiumPercent": 75,
        "usedConditionImpactPercent": 80,
        "priceVariationPercent": 8,
    },
    3: {
        "id": 3,
        "name": "Harsh (Expensive & Scarce)",
        "shortName": "Harsh",
        "globalPricePercent": 150,
        "globalStockPercent": 65,
        "rareItemPremiumPercent": 140,
        "usedConditionImpactPercent": 120,
        "priceVariationPercent": 10,
    },
    4: {
        "id": 4,
        "name": "Custom (Economy Studio)",
        "shortName": "Custom",
        "globalPricePercent": 100,
        "globalStockPercent": 100,
        "rareItemPremiumPercent": 100,
        "usedConditionImpactPercent": 100,
        "priceVariationPercent": 8,
    },
}

ROOT_CATEGORIES: tuple[str, ...] = (
    "Food", "Beverage", "Liquid", "Medical", "Weapon", "Tool",
    "Clothing", "Container", "Electronics", "Literature",
    "Resource", "Building", "Misc",
)


def empty_policy(name: str = "Default Economy") -> dict[str, Any]:
    return {
        "schema": "MarketSense.Policy",
        "schemaVersion": 1,
        "meta": {
            "name": name,
            "author": "",
            "description": "",
            "updatedAt": "",
        },
        "global": {},
        "categories": {},
        "subcategories": {},
        "tags": {},
        "mods": {},
        "items": {},
        "rules": {
            "blacklist": [],
            "blacklistPatterns": [],
            "whitelist": [],
            "whitelistPatterns": [],
        },
    }


def slugify_preset_name(name: str) -> str:
    text = re.sub(r"[^A-Za-z0-9_\-\s]+", "", str(name or "preset"))
    text = re.sub(r"\s+", "_", text)
    text = re.sub(r"_+", "_", text).strip("_-")
    if not text:
        text = "preset"
    return text[:64].lower()


def _atomic_write_json(path: Path, payload: dict[str, Any]) -> Path:
    target = path.expanduser().resolve()
    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.with_name(f".{target.name}.{os.getpid()}.tmp")
    tmp.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    tmp.replace(target)
    return target


def _run_policy_lua(lua: str, payload: dict[str, Any], timeout: int = 60) -> dict[str, Any]:
    _ = timeout
    worker = get_policy_worker(lua)
    return worker.request(payload)


# ============================================================================
# 1. Shared LocalStore Presets, Pending Policy & World Shards
# ============================================================================

def presets_dir(base_dir: Path | None = None) -> Path:
    return (base_dir or DEFAULT_RUNTIME_ITEMS_DIR).expanduser() / "presets"


def pending_policy_path(base_dir: Path | None = None) -> Path:
    return (base_dir or DEFAULT_RUNTIME_ITEMS_DIR).expanduser() / "pending_policy.json"


def _load_preset_index(base_dir: Path | None = None) -> dict[str, Any]:
    idx_path = presets_dir(base_dir) / "index.json"
    if not idx_path.is_file():
        return {"version": 1, "entries": {}}
    try:
        data = json.loads(idx_path.read_text(encoding="utf-8"))
        if isinstance(data, dict) and isinstance(data.get("entries"), dict):
            return data
    except (OSError, json.JSONDecodeError):
        pass
    return {"version": 1, "entries": {}}


def list_presets(base_dir: Path | None = None) -> list[dict[str, Any]]:
    pdir = presets_dir(base_dir)
    if not pdir.is_dir():
        return []
    index = _load_preset_index(base_dir)
    by_slug: dict[str, dict[str, Any]] = {}

    for slug, meta in index.get("entries", {}).items():
        if not isinstance(meta, dict):
            continue
        file_path = pdir / f"{slug}.json"
        if not file_path.is_file():
            continue
        by_slug[slug] = {
            "slug": slug,
            "name": str(meta.get("name") or slug),
            "author": str(meta.get("author") or ""),
            "description": str(meta.get("description") or ""),
            "fingerprint": str(meta.get("fingerprint") or ""),
            "ruleCount": int(meta.get("ruleCount") or 0),
            "path": str(file_path),
        }

    # Auto-discover any user-dropped .json preset files (matching MS_PolicyStore.lua).
    for path in sorted(pdir.glob("*.json")):
        if path.name == "index.json":
            continue
        slug = path.stem
        if slug in by_slug:
            continue
        try:
            loaded = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            continue
        if not isinstance(loaded, dict):
            continue
        meta = loaded.get("meta") if isinstance(loaded.get("meta"), dict) else {}
        by_slug[slug] = {
            "slug": slug,
            "name": str(meta.get("name") or slug),
            "author": str(meta.get("author") or ""),
            "description": str(meta.get("description") or ""),
            "fingerprint": "",
            "ruleCount": 0,
            "path": str(path),
        }

    return sorted(by_slug.values(), key=lambda e: (e["name"].casefold(), e["slug"]))


def load_preset(
    slug_or_path: str | Path,
    base_dir: Path | None = None,
    *,
    lua: str | None = None,
) -> dict[str, Any]:
    candidate = Path(str(slug_or_path)).expanduser()
    if candidate.is_file():
        target = candidate
    else:
        slug = slugify_preset_name(str(slug_or_path))
        target = presets_dir(base_dir) / f"{slug}.json"
        if not target.is_file():
            raise FileNotFoundError(f"MarketSense preset not found: {slug_or_path}")
    raw = json.loads(target.read_text(encoding="utf-8"))
    if not isinstance(raw, dict):
        raise ValueError(f"Preset JSON must be an object: {target}")
    if lua:
        return sanitize_policy(lua, raw)["policy"]
    return raw


def save_preset(
    lua: str,
    name: str,
    policy: dict[str, Any],
    base_dir: Path | None = None,
) -> tuple[str, Path, dict[str, Any]]:
    display_name = str(name or "").strip() or "Custom Economy"
    draft = dict(policy)
    meta = dict(draft.get("meta") or {})
    meta["name"] = display_name
    draft["meta"] = meta

    diff_res = diff_policy(lua, draft)
    clean = diff_res["policy"]
    counts = diff_res.get("diffCounts") or {}
    rule_count = sum(
        int(counts.get(k) or 0)
        for k in ("global", "categories", "subcategories", "tags", "mods", "items", "blacklist", "whitelist")
    )

    slug = slugify_preset_name(display_name)
    rel_path = f"presets/{slug}.json"
    pdir = presets_dir(base_dir)
    target = _atomic_write_json(pdir / f"{slug}.json", clean)

    index = _load_preset_index(base_dir)
    index.setdefault("entries", {})[slug] = {
        "slug": slug,
        "name": display_name,
        "author": str((clean.get("meta") or {}).get("author") or ""),
        "description": str((clean.get("meta") or {}).get("description") or ""),
        "updatedAt": str((clean.get("meta") or {}).get("updatedAt") or ""),
        "fingerprint": str(diff_res.get("fingerprint") or ""),
        "relPath": rel_path,
        "ruleCount": rule_count,
    }
    _atomic_write_json(pdir / "index.json", index)
    return slug, target, clean


def delete_preset(slug_or_name: str, base_dir: Path | None = None) -> bool:
    slug = slugify_preset_name(slug_or_name)
    pdir = presets_dir(base_dir)
    target = pdir / f"{slug}.json"
    if target.is_file():
        target.unlink()
    index = _load_preset_index(base_dir)
    if slug in index.get("entries", {}):
        del index["entries"][slug]
        _atomic_write_json(pdir / "index.json", index)
    return True


def load_pending_policy(base_dir: Path | None = None) -> dict[str, Any] | None:
    path = pending_policy_path(base_dir)
    if not path.is_file():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else None
    except (OSError, json.JSONDecodeError):
        return None


def stage_pending_policy(
    lua: str,
    policy: dict[str, Any],
    base_dir: Path | None = None,
) -> tuple[Path, dict[str, Any]]:
    clean = sanitize_policy(lua, policy)["policy"]
    path = _atomic_write_json(pending_policy_path(base_dir), clean)
    return path, clean


def clear_pending_policy(base_dir: Path | None = None) -> bool:
    path = pending_policy_path(base_dir)
    if path.is_file():
        path.unlink()
        return True
    return False


def list_world_policies(worlds_root: Path | None = None) -> list[dict[str, Any]]:
    root = (worlds_root or PZ_WORLDS_ROOT).expanduser()
    if not root.is_dir():
        return []
    index_names: dict[str, str] = {}
    idx_file = root / "index.json"
    if idx_file.is_file():
        try:
            idx_data = json.loads(idx_file.read_text(encoding="utf-8"))
            worlds = idx_data.get("worlds") if isinstance(idx_data, dict) else {}
            if isinstance(worlds, dict):
                for uuid, meta in worlds.items():
                    if isinstance(meta, dict):
                        index_names[str(uuid)] = str(meta.get("saveName") or uuid)
        except (OSError, json.JSONDecodeError):
            pass

    found: list[dict[str, Any]] = []
    for world_dir in sorted(root.iterdir()):
        if not world_dir.is_dir():
            continue
        ms_dir = world_dir / "marketsense"
        if not (ms_dir / "policy.a.bin").is_file() and not (ms_dir / "policy.b.bin").is_file():
            continue
        policy, meta = decode_pzs1_world_policy(ms_dir)
        if policy is None:
            continue
        pmeta = policy.get("meta") if isinstance(policy.get("meta"), dict) else {}
        found.append({
            "worldUuid": world_dir.name,
            "saveName": index_names.get(world_dir.name, world_dir.name),
            "policyName": str(pmeta.get("name") or "World Policy"),
            "generation": meta.get("generation", 0),
            "path": str(ms_dir),
            "policy": policy,
        })
    return found


def write_world_policy_shard(
    lua: str,
    world_uuid: str,
    policy: dict[str, Any],
    *,
    worlds_root: Path | None = None,
    backup: bool = True,
) -> dict[str, Any]:
    """Write a valid PZS1 v2 A/B world policy shard via real Lua BinaryCodec.

    Creates a `.bak` backup of the overwritten slot when `backup=True`, writes
    atomically, and registers the shard in `worlds/index.json` if present.
    Never modifies PZ native save files (`map_sand.bin`, `global_mod_data.bin`).
    """
    import shutil

    uuid = str(world_uuid or "").strip()
    if not uuid:
        raise ValueError("world_uuid is required to write a world policy shard")
    w_root = (worlds_root or PZ_WORLDS_ROOT).expanduser().resolve()
    world_dir = w_root / uuid
    ms_dir = world_dir / "marketsense"
    ms_dir.mkdir(parents=True, exist_ok=True)

    _existing_policy, existing_meta = decode_pzs1_world_policy(ms_dir)
    current_gen = int(existing_meta.get("generation") or 0) if existing_meta.get("present") else 0
    next_gen = current_gen + 1

    res = _run_policy_lua(
        lua,
        {
            "mode": "encode_world_policy",
            "policy": policy or empty_policy(),
            "generation": next_gen,
        },
    )
    if not res.get("ok") or not res.get("hex"):
        raise RuntimeError(f"Failed to encode PZS1 world policy shard: {res.get('error')}")

    raw_bytes = bytes.fromhex(str(res["hex"]))
    slot_name = str(res.get("slotName") or ("policy.a.bin" if next_gen % 2 == 0 else "policy.b.bin"))
    target = ms_dir / slot_name

    backup_path = None
    if backup and target.is_file():
        backup_path = target.with_name(f"{target.name}.bak")
        shutil.copy2(target, backup_path)

    tmp = target.with_name(f".{target.name}.{os.getpid()}.tmp")
    tmp.write_bytes(raw_bytes)
    tmp.replace(target)

    # Verify round-trip decode immediately before returning success.
    verified, verify_meta = decode_pzs1_world_policy(ms_dir)
    if verified is None or int(verify_meta.get("generation") or 0) != next_gen:
        raise RuntimeError("Post-write PZS1 verification failed for world policy shard")

    # Register shard in worlds/index.json if the world entry exists.
    idx_file = w_root / "index.json"
    if idx_file.is_file():
        try:
            idx_data = json.loads(idx_file.read_text(encoding="utf-8"))
            worlds_map = idx_data.get("worlds") if isinstance(idx_data, dict) else None
            if isinstance(worlds_map, dict) and isinstance(worlds_map.get(uuid), dict):
                entry = worlds_map[uuid]
                shard_rel = f"worlds/{uuid}/marketsense/policy"
                shards = list(entry.get("shards") or [])
                if shard_rel not in shards:
                    shards.append(shard_rel)
                    shards.sort()
                    entry["shards"] = shards
                    entry["shardCount"] = len(shards)
                    _atomic_write_json(idx_file, idx_data)
        except (OSError, json.JSONDecodeError):
            pass

    return {
        "worldUuid": uuid,
        "path": str(target),
        "slotName": slot_name,
        "generation": next_gen,
        "bytes": len(raw_bytes),
        "backupPath": str(backup_path) if backup_path else None,
        "fingerprint": str(res.get("fingerprint") or ""),
        "policy": res.get("policy") or verified,
    }


# ============================================================================
# 2. Real-Lua Schema Codec, Instant Catalog Re-Pricing & Instance Simulator
# ============================================================================

def sanitize_policy(lua: str, policy: dict[str, Any]) -> dict[str, Any]:
    return _run_policy_lua(lua, {"mode": "codec", "action": "sanitize", "policy": policy})


def encode_share_code(lua: str, policy: dict[str, Any]) -> tuple[str, str]:
    res = _run_policy_lua(lua, {"mode": "codec", "action": "encode", "policy": policy})
    if not res.get("ok") or not res.get("shareCode"):
        raise ValueError(f"Failed to encode share code: {res.get('error')}")
    return str(res["shareCode"]), str(res.get("fingerprint") or "")


def decode_share_code(lua: str, code: str) -> tuple[dict[str, Any], list[str]]:
    res = _run_policy_lua(lua, {"mode": "codec", "action": "decode", "shareCode": code})
    if not res.get("ok") or not isinstance(res.get("policy"), dict):
        raise ValueError(f"Invalid MS1 share code: {res.get('error')}")
    return res["policy"], list(res.get("warnings") or [])


def diff_policy(
    lua: str,
    policy: dict[str, Any],
    catalog_keys: list[str] | None = None,
    active_mods: list[str] | None = None,
) -> dict[str, Any]:
    return _run_policy_lua(
        lua,
        {
            "mode": "codec",
            "action": "diff",
            "policy": policy,
            "catalogKeys": list(catalog_keys or []),
            "activeMods": list(active_mods or []),
        },
    )


def _compact_row_for_reprice(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "fullType": row.get("fullType"),
        "moduleName": row.get("moduleName"),
        "typeName": row.get("typeName"),
        "sourceModId": row.get("sourceModId") or row.get("origin") or "Vanilla",
        "sourceModName": row.get("sourceModName") or row.get("origin") or "Vanilla",
        "category": row.get("category"),
        "subcategory": row.get("subcategory"),
        "leaf": row.get("leaf"),
        "primary": row.get("primary"),
        "primaryPrefix": row.get("primaryPrefix"),
        "tags": row.get("tags") or [],
        "expandedTags": row.get("expandedTags") or [],
        "intrinsicScore": row.get("intrinsicScore")
        if row.get("intrinsicScore") is not None
        else (row.get("rawScore") if row.get("rawScore") is not None else row.get("basePrice")),
        "baseStock": row.get("baseStock") or row.get("stock") or {"min": 0, "max": 0},
        "vesselPricing": row.get("vesselPricing"),
        "isActualLiquid": bool(row.get("isActualLiquid")),
        "foodState": row.get("foodState"),
        "conditionMax": row.get("conditionMax") or (row.get("context") or {}).get("conditionMax") or 0,
        "useDelta": row.get("useDelta") or (row.get("context") or {}).get("useDelta") or 0,
        "fluidCapacity": row.get("fluidCapacity") or (row.get("context") or {}).get("fluidCapacity") or 0,
        "fluidAmount": row.get("fluidAmount") or (row.get("context") or {}).get("fluidAmount") or 0,
        "fluidFilledRatio": row.get("fluidFilledRatio") if row.get("fluidFilledRatio") is not None else 1.0,
        "fluidType": row.get("fluidType") or (row.get("context") or {}).get("fluidType") or "",
    }


def reprice_rows(
    lua: str,
    rows: list[dict[str, Any]],
    policy: dict[str, Any] | None = None,
    *,
    sandbox_options: dict[str, Any] | None = None,
    include_baseline: bool = True,
    active_mods: list[str] | None = None,
    world_gen_seed: str | None = None,
) -> dict[str, Any]:
    """Instantly re-price existing scan/catalog rows through the warm Lua worker."""
    compact = [_compact_row_for_reprice(r) for r in rows if r.get("fullType")]
    cat_key = catalog_fingerprint(compact)
    worker = get_policy_worker(lua)
    worker.ensure_seeded(compact, cat_key)
    res = worker.request(
        {
            "mode": "reprice",
            "policy": policy or empty_policy(),
            "sandbox": sandbox_options or {},
            "includeBaseline": include_baseline,
            "activeMods": list(active_mods or []),
            "worldGenSeed": str(world_gen_seed or ""),
        }
    )
    results_map: dict[str, dict[str, Any]] = res.get("results") or {}
    updated_rows: list[dict[str, Any]] = []
    for row in rows:
        ft = str(row.get("fullType") or "")
        r = results_map.get(ft)
        if not r:
            updated_rows.append(dict(row))
            continue
        nxt = dict(row)
        nxt["price"] = r["price"]
        nxt["pricingSource"] = r.get("pricingSource", "intrinsic-cache")
        nxt["stock"] = r["stock"]
        nxt["policyBlocked"] = bool(r.get("blocked"))
        nxt["baselinePrice"] = r.get("baselinePrice", r["price"])
        nxt["baselineStock"] = r.get("baselineStock", r["stock"])
        nxt["deltaPrice"] = r.get("deltaPrice", 0)
        nxt["deltaPercent"] = r.get("deltaPercent", 0.0)
        if nxt["policyBlocked"]:
            nxt["marketEligible"] = False
            nxt["availabilityStatus"] = "excluded"
        elif nxt.get("availabilityStatus") == "excluded" and row.get("policyBlocked"):
            nxt["marketEligible"] = True
            nxt["availabilityStatus"] = "obtainable"
        updated_rows.append(nxt)

    res["rows"] = updated_rows
    return res


def load_pz_catalog_as_rows(
    lua: str,
    runtime_dir: Path | str | None = None,
    *,
    policy: dict[str, Any] | None = None,
    sandbox_options: dict[str, Any] | None = None,
    confidence_threshold: float = 0.5,
    world_gen_seed: str | None = None,
) -> tuple[dict[str, Any], list[dict[str, Any]], dict[str, Any]]:
    """Load PZ's persisted PZS1 catalog.{a,b}.bin directly (< 0.5s) and apply active Policy."""
    rt_dir = Path(runtime_dir or DEFAULT_RUNTIME_ITEMS_DIR).expanduser().resolve()
    rt_items, rt_meta = load_runtime_items(rt_dir)
    shard_meta = ((rt_meta.get("index") or {}).get("shard")) or {}
    active_mods = list(shard_meta.get("activeMods") or [])

    raw_rows: list[dict[str, Any]] = []
    discovered_origins: set[str] = set()
    for ft, entry in sorted(rt_items.items()):
        mod_name, type_name = ft.split(".", 1) if "." in ft else ("Unknown", ft)
        tags = list(entry.get("tags") or [])
        primary = tags[0] if tags else str(entry.get("category") or "Misc")
        category = str(entry.get("category") or entry.get("root") or "Misc")
        sub = str(entry.get("subcategory") or "General")
        leaf = str(entry.get("leaf") or primary)
        origin = str(entry.get("origin") or "Vanilla")
        is_vanilla = origin.casefold() in {"vanilla", "base", "project zomboid"}
        workshop_mod_id = "Base" if is_vanilla else origin
        workshop_mod_name = "Project Zomboid" if is_vanilla else origin
        if not is_vanilla:
            discovered_origins.add(origin)
        score = float(entry.get("intrinsicScore", entry.get("basePrice", 1.0)) or 1.0)
        stock = entry.get("stock") or {"min": 0, "max": 0}
        raw_rows.append({
            "fullType": ft,
            "moduleName": mod_name,
            "typeName": type_name,
            "displayName": type_name,
            "workshopMod": workshop_mod_id,
            "workshopName": workshop_mod_name,
            "sourceModId": origin,
            "sourceModName": "Project Zomboid (Vanilla)" if is_vanilla else origin,
            "origin": origin,
            "category": category,
            "subcategory": sub,
            "leaf": leaf,
            "primary": primary,
            "primaryPrefix": str(entry.get("primaryPrefix") or f"{category}.{sub}.{leaf}"),
            "categoryPath": f"{category} > {sub} > {leaf}",
            "tags": tags,
            "expandedTags": tags,
            "rawScore": score,
            "intrinsicScore": score,
            "basePrice": score,
            "price": 1,
            "baseStock": {"min": int(stock.get("min", 0)), "max": int(stock.get("max", 0))},
            "stock": {"min": int(stock.get("min", 0)), "max": int(stock.get("max", 0))},
            "vesselPricing": entry.get("vesselPricing"),
            "isActualLiquid": bool(entry.get("isActualLiquid")),
            "foodState": entry.get("foodState"),
            "confidence": 1.0,
            "source": "pzs1-catalog",
            "marketEligible": True,
            "availabilityStatus": "obtainable",
            "availability": {"status": "obtainable", "obtainable": True, "source": "pzs1-catalog"},
            "metadata": {
                "quality": next((t.split(".", 1)[1] for t in tags if t.startswith("Quality.")), ""),
                "rarity": next((t.split(".", 1)[1] for t in tags if t.startswith("Rarity.")), ""),
                "theme": next((t.split(".", 1)[1] for t in tags if t.startswith("Theme.")), ""),
                "themes": [t.split(".", 1)[1] for t in tags if t.startswith("Theme.")],
                "origin": origin,
            },
        })

    reprice_res = reprice_rows(
        lua,
        raw_rows,
        policy=policy,
        sandbox_options=sandbox_options,
        include_baseline=True,
        active_mods=active_mods,
        world_gen_seed=world_gen_seed,
    )
    rows = reprice_res["rows"]
    from .models import WorkshopMod
    catalog_mods = [
        WorkshopMod(
            root=rt_dir,
            workshop_id="pzs1",
            mod_id=mod_id,
            name=mod_id,
            source_kind="pzs1-catalog",
            script_version=str(shard_meta.get("gameVersion") or "42.23"),
        )
        for mod_id in sorted(set(active_mods) | discovered_origins)
        if mod_id and mod_id.casefold() not in {"vanilla", "base"}
    ]
    summary = build_summary(
        rows,
        mods=catalog_mods,
        definition_count=len(rows),
        source_files=1,
        duplicate_count=0,
        base_definition_count=sum(1 for r in rows if r.get("workshopMod") == "Base"),
        base_source_files=1,
        game_scripts_root=None,
        game_version=str(shard_meta.get("gameVersion") or "42.23"),
        confidence_threshold=confidence_threshold,
        runtime_evaluated=len(rows),
        availability_filter="obtainable",
        availability_candidates=len(rows),
        availability_eligible=sum(1 for r in rows if not r.get("policyBlocked")),
    )
    summary["source"] = "pzs1-catalog"
    summary["runtimeCatalog"] = shard_meta
    summary["policy"] = {
        "fingerprint": reprice_res.get("fingerprint"),
        "name": (reprice_res.get("policy") or {}).get("meta", {}).get("name", "Default Economy"),
        "diffCounts": reprice_res.get("diffCounts") or {},
        "shareCode": reprice_res.get("shareCode") or "",
    }
    return summary, rows, reprice_res


def simulate_instance(
    lua: str,
    row: dict[str, Any],
    policy: dict[str, Any] | None = None,
    *,
    condition_ratio: float = 1.0,
    uses_ratio: float = 1.0,
    fluid_ratio: float = 1.0,
    food_state: str = "fresh",
    sandbox_options: dict[str, Any] | None = None,
    world_gen_seed: str | None = None,
) -> dict[str, Any]:
    worker = get_policy_worker(lua)
    payload: dict[str, Any] = {
        "mode": "instance",
        "fullType": str(row.get("fullType") or ""),
        "policy": policy or empty_policy(),
        "sandbox": sandbox_options or {},
        "conditionRatio": condition_ratio,
        "usesRatio": uses_ratio,
        "fluidRatio": fluid_ratio,
        "foodState": food_state,
        "worldGenSeed": str(world_gen_seed or ""),
    }
    if not worker.is_seeded():
        payload["item"] = _compact_row_for_reprice(row)
    return worker.request(payload)


def compare_policies(
    lua: str,
    rows: list[dict[str, Any]],
    policy_a: dict[str, Any],
    policy_b: dict[str, Any],
    *,
    world_gen_seed_a: str | None = None,
    world_gen_seed_b: str | None = None,
) -> dict[str, Any]:
    """Compare two policies across all rows, returning per-category & top-mover deltas."""
    res_a = reprice_rows(lua, rows, policy=policy_a, include_baseline=False, world_gen_seed=world_gen_seed_a)
    res_b = reprice_rows(lua, rows, policy=policy_b, include_baseline=False, world_gen_seed=world_gen_seed_b)
    map_a = res_a["results"]
    map_b = res_b["results"]

    by_cat_a: dict[str, list[float]] = defaultdict(list)
    by_cat_b: dict[str, list[float]] = defaultdict(list)
    blocked_a = 0
    blocked_b = 0
    movers: list[dict[str, Any]] = []

    for row in rows:
        ft = str(row.get("fullType") or "")
        cat = str(row.get("category") or "Misc")
        ra = map_a.get(ft)
        rb = map_b.get(ft)
        if not ra or not rb:
            continue
        if ra.get("blocked"):
            blocked_a += 1
        if rb.get("blocked"):
            blocked_b += 1
        pa = float(ra.get("price") or 0)
        pb = float(rb.get("price") or 0)
        by_cat_a[cat].append(pa)
        by_cat_b[cat].append(pb)
        if pa != pb or ra.get("blocked") != rb.get("blocked"):
            delta = pb - pa
            pct = round((delta / pa) * 100.0, 1) if pa > 0 else 0.0
            movers.append({
                "fullType": ft,
                "category": cat,
                "priceA": int(pa),
                "priceB": int(pb),
                "delta": int(delta),
                "deltaPercent": pct,
                "blockedA": bool(ra.get("blocked")),
                "blockedB": bool(rb.get("blocked")),
            })

    categories: list[dict[str, Any]] = []
    for cat in sorted(set(by_cat_a) | set(by_cat_b)):
        vals_a = by_cat_a.get(cat) or [0.0]
        vals_b = by_cat_b.get(cat) or [0.0]
        med_a = statistics.median(vals_a)
        med_b = statistics.median(vals_b)
        pct = round(((med_b - med_a) / med_a) * 100.0, 1) if med_a > 0 else 0.0
        categories.append({
            "category": cat,
            "count": len(vals_b),
            "medianA": round(med_a, 1),
            "medianB": round(med_b, 1),
            "medianDeltaPercent": pct,
            "minB": int(min(vals_b)),
            "maxB": int(max(vals_b)),
        })

    movers.sort(key=lambda m: (-abs(m["deltaPercent"]), -abs(m["delta"]), m["fullType"]))
    return {
        "policyA": (res_a.get("policy") or {}).get("meta", {}).get("name", "Policy A"),
        "policyB": (res_b.get("policy") or {}).get("meta", {}).get("name", "Policy B"),
        "fingerprintA": res_a.get("fingerprint"),
        "fingerprintB": res_b.get("fingerprint"),
        "totalItems": len(rows),
        "changedItems": len(movers),
        "blockedA": blocked_a,
        "blockedB": blocked_b,
        "categories": categories,
        "topMovers": movers[:25],
    }
