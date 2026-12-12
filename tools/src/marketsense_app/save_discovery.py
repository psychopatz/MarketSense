"""Save-aware discovery, binary map_sand.bin decoding, and save diagnosis for MarketSense.

Reads Project Zomboid SP saves, MP server configs, and PsychopatzCore ModStorage
world shards purely read-only by default:
  - ~/Zomboid/Saves/<Mode>/<SaveName>/map_sand.bin   (PZ SAND binary SandboxOptions)
  - ~/Zomboid/Saves/<Mode>/<SaveName>/mods.txt       (active mod IDs)
  - ~/Zomboid/Saves/<Mode>/<SaveName>/global_mod_data.bin (PsychopatzCore.WorldAnchor UUID)
  - ~/Zomboid/Server/<Name>_SandboxVars.lua & <Name>.ini (MP dedicated/coop server settings)
  - ~/Zomboid/mod_storage/psychopatzcore/worlds/<uuid>/marketsense/policy.{a,b}.bin
"""

from __future__ import annotations

import json
import re
import struct
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from .config import DEFAULT_GAME_VERSION, DEFAULT_RUNTIME_ITEMS_DIR
from .policy_bridge import (
    PZ_WORLDS_ROOT,
    compare_policies,
    empty_policy,
    load_pz_catalog_as_rows,
)
from .runtime_loading import decode_pzs1_world_policy, load_runtime_items
from .sandbox import load_sandbox_option_specs

DEFAULT_ZOMBOID_DIR = Path.home() / "Zomboid"
DEFAULT_SAVES_DIR = DEFAULT_ZOMBOID_DIR / "Saves"
DEFAULT_SERVER_DIR = DEFAULT_ZOMBOID_DIR / "Server"

_WORLD_UUID_RE = re.compile(rb"w-[0-9a-f]{8}-[0-9a-f]{8}-[0-9a-f]{8}")
_MOD_LINE_RE = re.compile(r"^\s*mod\s*=\s*([^,\s]+)", re.MULTILINE)
_INI_MODS_RE = re.compile(r"^\s*Mods\s*=\s*(.*)$", re.MULTILINE)
_LUA_MS_KEY_RE = re.compile(
    r"^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(true|false|-?\d+(?:\.\d+)?|\"[^\"]*\")\s*,?",
    re.MULTILINE,
)


@dataclass
class SaveRecord:
    """Resolved diagnostic snapshot of a single Project Zomboid save or MP server."""

    save_id: str
    label: str
    kind: str  # "singleplayer" | "multiplayer" | "server" | "world_shard"
    mode: str  # "Sandbox", "Apocalypse", "Multiplayer", "Server", "WorldShard"
    save_name: str
    save_dir: Path | None
    server_sandbox_path: Path | None = None
    server_ini_path: Path | None = None
    world_uuid: str | None = None
    world_storage_dir: Path | None = None
    world_preset: str = ""
    world_seed: str = ""
    mods: list[str] = field(default_factory=list)
    sandbox_raw: dict[str, Any] = field(default_factory=dict)
    sandbox_active: dict[str, Any] = field(default_factory=dict)
    sandbox_legacy: dict[str, Any] = field(default_factory=dict)
    policy: dict[str, Any] | None = None
    policy_meta: dict[str, Any] = field(default_factory=dict)
    last_modified: float = 0.0
    notes: list[str] = field(default_factory=list)

    def effective_policy(self) -> dict[str, Any]:
        """Return the save's active MarketSense.Policy (or empty policy if none saved)."""
        if isinstance(self.policy, dict):
            return self.policy
        return empty_policy(f"Save: {self.save_name}")

    def effective_sandbox(self) -> dict[str, Any]:
        """Return declared sandbox options applicable to MarketSense 42.23."""
        return dict(self.sandbox_active)


# ============================================================================
# 1. Binary & Text Parsers for PZ Save Files
# ============================================================================

def _parse_scalar_string(raw: str) -> bool | int | float | str:
    text = raw.strip()
    low = text.casefold()
    if low == "true":
        return True
    if low == "false":
        return False
    try:
        if "." in text:
            return float(text)
        return int(text)
    except ValueError:
        return text


def parse_map_worldgen_bin(path: Path) -> str:
    """Decode Project Zomboid's binary map_worldgen.bin (`WGEN` header) seed string."""
    if not path.is_file():
        return ""
    try:
        data = path.read_bytes()
        if len(data) < 10 or data[:4] != b"WGEN":
            return ""
        slen = struct.unpack_from(">H", data, 8)[0]
        if 10 + slen > len(data):
            return ""
        return data[10 : 10 + slen].decode("utf-8", errors="replace").strip()
    except OSError:
        return ""


def parse_map_sand_bin(path: Path) -> tuple[dict[str, Any], str, list[str]]:
    """Decode Project Zomboid's binary map_sand.bin (`SandboxOptions.java:470`).

    Returns `(marketsense_options, world_preset_name, warnings)`.
    """
    warnings: list[str] = []
    data = path.read_bytes()
    if len(data) < 16:
        return {}, "", ["map_sand.bin is truncated (< 16 bytes)"]
    if data[:4] != b"SAND":
        return {}, "", [f"map_sand.bin missing SAND header (got {data[:4]!r})"]

    _world_ver, _sand_ver, option_count = struct.unpack_from(">iii", data, 4)
    offset = 16
    ms_options: dict[str, Any] = {}

    def read_pz_string(buf: bytes, pos: int) -> tuple[str, int]:
        if pos + 2 > len(buf):
            raise ValueError("unexpected EOF reading string length")
        slen = struct.unpack_from(">H", buf, pos)[0]
        pos += 2
        if pos + slen > len(buf):
            raise ValueError("unexpected EOF reading string bytes")
        text = buf[pos : pos + slen].decode("utf-8", errors="replace")
        return text, pos + slen

    try:
        for _ in range(max(0, option_count)):
            name, offset = read_pz_string(data, offset)
            val_str, offset = read_pz_string(data, offset)
            if name.startswith("MarketSense."):
                key = name.split(".", 1)[1]
                ms_options[key] = _parse_scalar_string(val_str)
        preset = ""
        if offset + 2 <= len(data):
            preset, offset = read_pz_string(data, offset)
    except ValueError as err:
        warnings.append(f"Partial map_sand.bin read: {err}")
        preset = ""

    return ms_options, preset, warnings


def parse_mods_txt(path: Path) -> list[str]:
    """Extract mod IDs from a PZ save's mods.txt."""
    if not path.is_file():
        return []
    try:
        text = path.read_text(encoding="utf-8", errors="ignore")
    except OSError:
        return []
    mods_block = re.search(r"\bmods\s*\{(.*?)\}", text, re.DOTALL)
    target = mods_block.group(1) if mods_block else text
    seen: list[str] = []
    for match in _MOD_LINE_RE.findall(target):
        mod_id = match.strip().lstrip("\\").strip()
        if mod_id and mod_id not in seen:
            seen.append(mod_id)
    return seen


def parse_server_ini_mods(path: Path) -> list[str]:
    """Extract active Mods= list from a PZ Server/<Name>.ini file."""
    if not path.is_file():
        return []
    try:
        text = path.read_text(encoding="utf-8", errors="ignore")
    except OSError:
        return []
    m = _INI_MODS_RE.search(text)
    if not m:
        return []
    mods: list[str] = []
    for part in m.group(1).split(";"):
        clean = part.strip().lstrip("\\").strip()
        if clean and clean not in mods:
            mods.append(clean)
    return mods


def parse_server_sandbox_lua(path: Path) -> dict[str, Any]:
    """Extract the `MarketSense = { ... }` table from Server/<Name>_SandboxVars.lua."""
    if not path.is_file():
        return {}
    try:
        text = path.read_text(encoding="utf-8", errors="ignore")
    except OSError:
        return {}
    m = re.search(r"\bMarketSense\s*=\s*\{", text)
    if not m:
        return {}
    start = m.end()
    depth = 1
    end = start
    for idx in range(start, len(text)):
        ch = text[idx]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                end = idx
                break
    block = text[start:end]
    result: dict[str, Any] = {}
    for key, val in _LUA_MS_KEY_RE.findall(block):
        if val.startswith('"') and val.endswith('"'):
            result[key] = val[1:-1]
        else:
            result[key] = _parse_scalar_string(val)
    return result


def extract_world_uuid_from_global_mod_data(path: Path) -> str | None:
    """Locate PsychopatzCore.WorldAnchor's `w-xxxxxxxx-xxxxxxxx-xxxxxxxx` UUID."""
    if not path.is_file():
        return None
    try:
        raw = path.read_bytes()
    except OSError:
        return None
    anchor_pos = raw.find(b"PsychopatzCore.WorldAnchor")
    if anchor_pos != -1:
        window = raw[anchor_pos : anchor_pos + 512]
        m = _WORLD_UUID_RE.search(window)
        if m:
            return m.group(0).decode("ascii")
    m = _WORLD_UUID_RE.search(raw)
    return m.group(0).decode("ascii") if m else None


def _load_worlds_index(worlds_root: Path) -> dict[str, dict[str, Any]]:
    idx_path = worlds_root / "index.json"
    if not idx_path.is_file():
        return {}
    try:
        data = json.loads(idx_path.read_text(encoding="utf-8"))
        worlds = data.get("worlds") if isinstance(data, dict) else {}
        return worlds if isinstance(worlds, dict) else {}
    except (OSError, json.JSONDecodeError):
        return {}


def _classify_sandbox_keys(
    raw_options: dict[str, Any],
    declared_keys: set[str],
) -> tuple[dict[str, Any], dict[str, Any]]:
    active: dict[str, Any] = {}
    legacy: dict[str, Any] = {}
    for k, v in sorted(raw_options.items()):
        if k in declared_keys:
            active[k] = v
        else:
            legacy[k] = v
    return active, legacy


# ============================================================================
# 2. Unified Save & World Discovery
# ============================================================================

def discover_saves(
    *,
    saves_dir: Path | None = None,
    server_dir: Path | None = None,
    worlds_root: Path | None = None,
    game_version: str = DEFAULT_GAME_VERSION,
) -> list[SaveRecord]:
    """Discover all SP saves, MP saves/server configs, and linked ModStorage world shards."""
    s_root = (saves_dir or DEFAULT_SAVES_DIR).expanduser()
    srv_root = (server_dir or DEFAULT_SERVER_DIR).expanduser()
    w_root = (worlds_root or PZ_WORLDS_ROOT).expanduser()

    declared_keys = {spec.key for spec in load_sandbox_option_specs(game_version)}
    worlds_index = _load_worlds_index(w_root)
    by_savename_uuid: dict[str, list[str]] = {}
    for uuid, meta in worlds_index.items():
        if isinstance(meta, dict):
            sname = str(meta.get("saveName") or "").strip()
            if sname:
                by_savename_uuid.setdefault(sname, []).append(uuid)

    records: list[SaveRecord] = []
    linked_uuids: set[str] = set()
    used_servers: set[str] = set()

    if s_root.is_dir():
        for mode_dir in sorted(s_root.iterdir()):
            if not mode_dir.is_dir():
                continue
            mode_name = mode_dir.name
            for save_dir in sorted(mode_dir.iterdir()):
                if not save_dir.is_dir():
                    continue
                save_name = save_dir.name
                # Skip pure client crash/player cache dirs with no map_sand.bin or mods.txt
                map_sand = save_dir / "map_sand.bin"
                mods_txt = save_dir / "mods.txt"
                gmd_bin = save_dir / "global_mod_data.bin"
                is_mp = mode_name.casefold() == "multiplayer"

                srv_sandbox = srv_root / f"{save_name}_SandboxVars.lua" if is_mp else None
                srv_ini = srv_root / f"{save_name}.ini" if is_mp else None
                has_srv = bool(srv_sandbox and srv_sandbox.is_file())
                if not map_sand.is_file() and not mods_txt.is_file() and not has_srv:
                    continue
                if has_srv:
                    used_servers.add(save_name)

                notes: list[str] = []
                sandbox_raw: dict[str, Any] = {}
                world_preset = ""
                if map_sand.is_file():
                    sandbox_raw, world_preset, sand_warns = parse_map_sand_bin(map_sand)
                    notes.extend(sand_warns)
                if has_srv and srv_sandbox is not None:
                    srv_ms = parse_server_sandbox_lua(srv_sandbox)
                    if srv_ms and not sandbox_raw:
                        sandbox_raw = srv_ms
                    elif srv_ms:
                        notes.append(f"Paired server config: {srv_sandbox.name}")

                mods = parse_mods_txt(mods_txt)
                if not mods and srv_ini and srv_ini.is_file():
                    mods = parse_server_ini_mods(srv_ini)

                world_uuid = extract_world_uuid_from_global_mod_data(gmd_bin)
                if not world_uuid and save_name in by_savename_uuid:
                    # Prefer newest lastSavedMs match from worlds/index.json
                    candidates = by_savename_uuid[save_name]
                    world_uuid = max(
                        candidates,
                        key=lambda u: int((worlds_index.get(u) or {}).get("lastSavedMs") or 0),
                    )
                    notes.append("Linked to PsychopatzCore world via worlds/index.json saveName")

                world_dir = (w_root / world_uuid) if world_uuid and (w_root / world_uuid).is_dir() else None
                policy = None
                policy_meta: dict[str, Any] = {"present": False}
                if world_dir is not None:
                    linked_uuids.add(world_uuid or "")
                    ms_dir = world_dir / "marketsense"
                    if ms_dir.is_dir():
                        policy, policy_meta = decode_pzs1_world_policy(ms_dir)

                sandbox_active, sandbox_legacy = _classify_sandbox_keys(sandbox_raw, declared_keys)
                try:
                    mtime = max(
                        p.stat().st_mtime
                        for p in (map_sand, mods_txt, gmd_bin, save_dir)
                        if p.exists()
                    )
                except OSError:
                    mtime = 0.0

                kind = "multiplayer" if is_mp else "singleplayer"
                tag_bits = []
                if policy is not None:
                    tag_bits.append(f"Policy:{(policy.get('meta') or {}).get('name', 'Custom')}")
                if "EconomyPreset" in sandbox_active:
                    tag_bits.append(f"Preset={sandbox_active['EconomyPreset']}")
                if sandbox_legacy:
                    tag_bits.append(f"{len(sandbox_legacy)} legacy opts")
                suffix = f" [{', '.join(tag_bits)}]" if tag_bits else ""

                world_seed = parse_map_worldgen_bin(save_dir / "map_worldgen.bin")
                records.append(SaveRecord(
                    save_id=f"{mode_name}/{save_name}",
                    label=f"{mode_name}/{save_name}{suffix}",
                    kind=kind,
                    mode=mode_name,
                    save_name=save_name,
                    save_dir=save_dir,
                    server_sandbox_path=srv_sandbox if has_srv else None,
                    server_ini_path=srv_ini if (srv_ini and srv_ini.is_file()) else None,
                    world_uuid=world_uuid,
                    world_storage_dir=world_dir,
                    world_preset=world_preset,
                    world_seed=world_seed,
                    mods=mods,
                    sandbox_raw=sandbox_raw,
                    sandbox_active=sandbox_active,
                    sandbox_legacy=sandbox_legacy,
                    policy=policy,
                    policy_meta=policy_meta,
                    last_modified=mtime,
                    notes=notes,
                ))

    # Standalone Server/<Name>_SandboxVars.lua configs without a matching Multiplayer save folder
    if srv_root.is_dir():
        for sb_path in sorted(srv_root.glob("*_SandboxVars.lua")):
            srv_name = sb_path.name.removesuffix("_SandboxVars.lua")
            if srv_name in used_servers:
                continue
            if sb_path.stat().st_size == 0:
                continue
            ini_path = srv_root / f"{srv_name}.ini"
            sandbox_raw = parse_server_sandbox_lua(sb_path)
            mods = parse_server_ini_mods(ini_path)
            sandbox_active, sandbox_legacy = _classify_sandbox_keys(sandbox_raw, declared_keys)
            records.append(SaveRecord(
                save_id=f"Server/{srv_name}",
                label=f"Server/{srv_name} ({len(sandbox_raw)} MS opts)",
                kind="server",
                mode="Server",
                save_name=srv_name,
                save_dir=None,
                server_sandbox_path=sb_path,
                server_ini_path=ini_path if ini_path.is_file() else None,
                mods=mods,
                sandbox_raw=sandbox_raw,
                sandbox_active=sandbox_active,
                sandbox_legacy=sandbox_legacy,
                last_modified=sb_path.stat().st_mtime,
            ))

    # Orphan PsychopatzCore worlds/<uuid> shards whose PZ save folder was deleted/renamed
    if w_root.is_dir():
        for world_dir in sorted(w_root.iterdir()):
            if not world_dir.is_dir() or world_dir.name in linked_uuids:
                continue
            ms_dir = world_dir / "marketsense"
            if not ms_dir.is_dir():
                continue
            policy, policy_meta = decode_pzs1_world_policy(ms_dir)
            if policy is None:
                continue
            meta = worlds_index.get(world_dir.name) if isinstance(worlds_index.get(world_dir.name), dict) else {}
            sname = str((meta or {}).get("saveName") or world_dir.name)
            records.append(SaveRecord(
                save_id=f"WorldShard/{world_dir.name}",
                label=f"WorldShard/{sname} [{world_dir.name[:10]}]",
                kind="world_shard",
                mode="WorldShard",
                save_name=sname,
                save_dir=None,
                world_uuid=world_dir.name,
                world_storage_dir=world_dir,
                policy=policy,
                policy_meta=policy_meta,
                last_modified=world_dir.stat().st_mtime,
            ))

    records.sort(key=lambda r: (-r.last_modified, r.save_id.casefold()))
    return records


def resolve_save(
    selector: str | Path,
    *,
    saves_dir: Path | None = None,
    server_dir: Path | None = None,
    worlds_root: Path | None = None,
    game_version: str = DEFAULT_GAME_VERSION,
) -> SaveRecord:
    """Resolve a save by direct folder path, exact save_id, save_name, or substring."""
    as_path = Path(str(selector)).expanduser()
    if as_path.is_dir() and ((as_path / "map_sand.bin").is_file() or (as_path / "mods.txt").is_file()):
        mode = as_path.parent.name
        declared_keys = {spec.key for spec in load_sandbox_option_specs(game_version)}
        sandbox_raw: dict[str, Any] = {}
        world_preset = ""
        notes: list[str] = []
        if (as_path / "map_sand.bin").is_file():
            sandbox_raw, world_preset, notes = parse_map_sand_bin(as_path / "map_sand.bin")
        mods = parse_mods_txt(as_path / "mods.txt")
        w_root = (worlds_root or PZ_WORLDS_ROOT).expanduser()
        world_uuid = extract_world_uuid_from_global_mod_data(as_path / "global_mod_data.bin")
        world_dir = (w_root / world_uuid) if world_uuid and (w_root / world_uuid).is_dir() else None
        policy, policy_meta = (
            decode_pzs1_world_policy(world_dir / "marketsense")
            if world_dir and (world_dir / "marketsense").is_dir()
            else (None, {"present": False})
        )
        world_seed = parse_map_worldgen_bin(as_path / "map_worldgen.bin")
        active, legacy = _classify_sandbox_keys(sandbox_raw, declared_keys)
        return SaveRecord(
            save_id=f"{mode}/{as_path.name}",
            label=f"{mode}/{as_path.name}",
            kind="multiplayer" if mode.casefold() == "multiplayer" else "singleplayer",
            mode=mode,
            save_name=as_path.name,
            save_dir=as_path,
            world_uuid=world_uuid,
            world_storage_dir=world_dir,
            world_preset=world_preset,
            world_seed=world_seed,
            mods=mods,
            sandbox_raw=sandbox_raw,
            sandbox_active=active,
            sandbox_legacy=legacy,
            policy=policy,
            policy_meta=policy_meta,
            notes=notes,
        )

    all_saves = discover_saves(
        saves_dir=saves_dir, server_dir=server_dir, worlds_root=worlds_root, game_version=game_version
    )
    needle = str(selector).strip().casefold()
    for rec in all_saves:
        if rec.save_id.casefold() == needle or rec.save_name.casefold() == needle:
            return rec
        if rec.world_uuid and rec.world_uuid.casefold() == needle:
            return rec
    matches = [rec for rec in all_saves if needle in rec.save_id.casefold() or needle in rec.label.casefold()]
    if len(matches) == 1:
        return matches[0]
    if len(matches) > 1:
        names = ", ".join(m.save_id for m in matches[:6])
        raise ValueError(f"Ambiguous save selector {selector!r}; matched: {names}")
    raise FileNotFoundError(f"No Project Zomboid save matched {selector!r}")


# ============================================================================
# 3. Save Diagnosis & Save-to-Save Diff
# ============================================================================

def diagnose_save(
    record: SaveRecord,
    runtime_dir: Path | str | None = None,
) -> dict[str, Any]:
    """Produce a structured diagnostic report for a save's economy configuration."""
    rt_dir = Path(runtime_dir or DEFAULT_RUNTIME_ITEMS_DIR).expanduser().resolve()
    catalog_mods: list[str] = []
    catalog_info: dict[str, Any] = {}
    try:
        _items, rt_meta = load_runtime_items(rt_dir)
        shard = ((rt_meta.get("index") or {}).get("shard")) or {}
        catalog_mods = list(shard.get("activeMods") or [])
        catalog_info = {
            "present": True,
            "itemCount": rt_meta.get("itemCount", 0),
            "gameVersion": shard.get("gameVersion"),
            "signatureVersion": shard.get("signatureVersion"),
            "activeMods": catalog_mods,
        }
    except (OSError, ValueError):
        catalog_info = {"present": False, "activeMods": []}

    save_mod_set = {m.casefold() for m in record.mods}
    cat_mod_set = {m.casefold() for m in catalog_mods}
    mods_missing_from_catalog = sorted(
        m for m in record.mods if m.casefold() not in cat_mod_set
    ) if catalog_mods else []
    mods_extra_in_catalog = sorted(
        m for m in catalog_mods if m.casefold() not in save_mod_set
    ) if record.mods and catalog_mods else []

    warnings: list[str] = []
    if record.mods and "marketsense" not in save_mod_set:
        warnings.append("MarketSense is NOT listed in this save's active mods.")
    if record.sandbox_legacy:
        warnings.append(
            f"{len(record.sandbox_legacy)} legacy/retired MarketSense sandbox option(s) "
            "still stored in map_sand.bin / _SandboxVars.lua (ignored by current 42.23 runtime)."
        )
    if record.world_uuid is None and record.save_dir is not None:
        warnings.append(
            "No PsychopatzCore.WorldAnchor UUID found in global_mod_data.bin "
            "(save predates Core PZS1 world storage or has not been loaded with PsychopatzCore)."
        )
    elif record.world_uuid and record.policy is None:
        warnings.append(
            f"World UUID {record.world_uuid} has no custom marketsense/policy.{{a,b}}.bin shard yet "
            "(running pure SandboxVars EconomyPreset defaults)."
        )
    if mods_missing_from_catalog:
        warnings.append(
            "Save has mods absent from local catalog.b.bin: "
            + ", ".join(mods_missing_from_catalog[:8])
        )

    return {
        "saveId": record.save_id,
        "kind": record.kind,
        "saveName": record.save_name,
        "saveDir": str(record.save_dir) if record.save_dir else None,
        "worldUuid": record.world_uuid,
        "worldStorageDir": str(record.world_storage_dir) if record.world_storage_dir else None,
        "worldPreset": record.world_preset,
        "worldSeed": record.world_seed,
        "mods": record.mods,
        "sandboxActive": record.sandbox_active,
        "sandboxLegacy": record.sandbox_legacy,
        "hasWorldPolicy": record.policy is not None,
        "policyName": (record.policy.get("meta") or {}).get("name") if record.policy else None,
        "policyMeta": record.policy_meta,
        "catalogParity": {
            "catalog": catalog_info,
            "modsMissingFromCatalog": mods_missing_from_catalog,
            "modsExtraInCatalog": mods_extra_in_catalog,
        },
        "warnings": warnings,
        "notes": record.notes,
    }


def format_save_diagnosis(diag: dict[str, Any]) -> str:
    lines = [
        f"Save Diagnosis: {diag['saveId']} ({diag['kind']})",
        f"  World UUID:     {diag.get('worldUuid') or 'none'}",
        f"  World Preset:   {diag.get('worldPreset') or '—'}",
        f"  World Seed:     {diag.get('worldSeed') or 'auto / unavailable'}",
        f"  Active Mods:    {len(diag.get('mods') or [])} ({', '.join((diag.get('mods') or [])[:10]) or 'none'})",
        f"  Sandbox Active: {json.dumps(diag.get('sandboxActive') or {}, sort_keys=True)}",
        f"  Sandbox Legacy: {len(diag.get('sandboxLegacy') or {})} retired key(s)",
        f"  World Policy:   {diag.get('policyName') or 'None (default SandboxVars)'}",
    ]
    if diag.get("warnings"):
        lines.append("  Warnings:")
        for w in diag["warnings"]:
            lines.append(f"    - {w}")
    if diag.get("sandboxLegacy"):
        sample = list((diag.get("sandboxLegacy") or {}).items())[:8]
        sample_str = ", ".join(f"{k}={v}" for k, v in sample)
        lines.append(f"  Legacy Sandbox Sample: {sample_str}")
    return "\n".join(lines)


def compare_saves(
    lua: str,
    save_a: SaveRecord,
    save_b: SaveRecord,
    *,
    runtime_dir: Path | None = None,
) -> dict[str, Any]:
    """Compare two saves' sandbox configs, policies, mod lists, and resulting item prices."""
    _summary, rows, _ = load_pz_catalog_as_rows(lua, runtime_dir=runtime_dir)

    pol_a = dict(save_a.effective_policy())
    if "EconomyPreset" in save_a.sandbox_active and "economyPreset" not in (pol_a.get("global") or {}):
        pol_a = json.loads(json.dumps(pol_a))
        pol_a.setdefault("global", {})["economyPreset"] = int(save_a.sandbox_active["EconomyPreset"])

    pol_b = dict(save_b.effective_policy())
    if "EconomyPreset" in save_b.sandbox_active and "economyPreset" not in (pol_b.get("global") or {}):
        pol_b = json.loads(json.dumps(pol_b))
        pol_b.setdefault("global", {})["economyPreset"] = int(save_b.sandbox_active["EconomyPreset"])

    price_diff = compare_policies(
        lua,
        rows,
        pol_a,
        pol_b,
        world_gen_seed_a=save_a.world_seed,
        world_gen_seed_b=save_b.world_seed,
    )

    mods_a = set(save_a.mods)
    mods_b = set(save_b.mods)
    all_sand_keys = sorted(set(save_a.sandbox_raw) | set(save_b.sandbox_raw))
    sandbox_diffs = {
        k: {"saveA": save_a.sandbox_raw.get(k), "saveB": save_b.sandbox_raw.get(k)}
        for k in all_sand_keys
        if save_a.sandbox_raw.get(k) != save_b.sandbox_raw.get(k)
    }
    return {
        "saveA": diagnose_save(save_a, runtime_dir=runtime_dir),
        "saveB": diagnose_save(save_b, runtime_dir=runtime_dir),
        "modsOnlyInA": sorted(mods_a - mods_b),
        "modsOnlyInB": sorted(mods_b - mods_a),
        "sandboxDiffs": sandbox_diffs,
        "priceComparison": price_diff,
    }
