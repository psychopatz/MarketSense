"""Discover and merge Workshop/vanilla item definitions."""

from __future__ import annotations

from pathlib import Path
from typing import Iterable

from .models import ItemDefinition, WorkshopMod
from .script_parser import mod_from_root, parse_script
from .workshop_paths import candidate_mod_roots, item_script_paths


def discover_mods(roots: Iterable[Path]) -> list[WorkshopMod]:
    """Discover Workshop metadata without parsing item scripts.

    The GUI uses this cheap pass to populate its mod selector before a scan.
    Keep the same root and identity de-duplication rules as ``discover_items``
    so a selected label corresponds to the same mod the evaluator would scan.
    """

    mods: list[WorkshopMod] = []
    seen_mod_roots: set[Path] = set()
    seen_mod_keys: set[tuple[str, str]] = set()
    for root in roots:
        for mod_root, workshop_id, source_kind in candidate_mod_roots(root):
            mod_root = mod_root.resolve()
            if mod_root in seen_mod_roots:
                continue
            seen_mod_roots.add(mod_root)
            mod = mod_from_root(mod_root, workshop_id, source_kind)
            mod_key = (mod.workshop_id, mod.mod_id)
            if mod_key in seen_mod_keys:
                continue
            seen_mod_keys.add(mod_key)
            mods.append(mod)
    return mods


def _match_filter_rank(mod: WorkshopMod, filters: list[str]) -> int | None:
    """Return the first matching filter index (exact mod_id first, then substring).

    Preserves PZ save `mods.txt` load order when scanning a save's active modlist.
    """
    mod_id_cf = str(mod.mod_id or "").casefold()
    searchable = " ".join((mod.mod_id, mod.name, mod.workshop_id, mod.root.name)).casefold()
    for idx, term in enumerate(filters):
        t = str(term or "").strip().casefold()
        if t and mod_id_cf == t:
            return idx
    for idx, term in enumerate(filters):
        t = str(term or "").strip().casefold()
        if t and t in searchable:
            return idx
    return None


def discover_items(
    roots: Iterable[Path], filters: list[str], game_version: str | None,
) -> tuple[list[WorkshopMod], dict[str, ItemDefinition], int, int]:
    all_mods = discover_mods(roots)
    if filters:
        ranked: list[tuple[int, int, WorkshopMod]] = []
        for pos, mod in enumerate(all_mods):
            rank = _match_filter_rank(mod, filters)
            if rank is not None:
                ranked.append((rank, pos, mod))
        ranked.sort(key=lambda entry: (entry[0], entry[1]))
        selected_mods = [entry[2] for entry in ranked]
    else:
        selected_mods = all_mods

    mods: list[WorkshopMod] = []
    definitions: dict[str, ItemDefinition] = {}
    source_files = 0
    definition_count = 0
    for mod in selected_mods:
        mods.append(mod)
        script_paths, selected_version = item_script_paths(mod.root, game_version)
        mod.script_version = selected_version
        source_files += len(script_paths)
        for script_path in script_paths:
            parsed = parse_script(script_path, mod)
            definition_count += len(parsed)
            for definition in parsed:
                previous = definitions.get(definition.full_type)
                if previous is not None:
                    definition = merge_definitions(previous, definition)
                definitions[definition.full_type] = definition
    return mods, definitions, source_files, definition_count


def merge_definitions(previous: ItemDefinition | None, overlay: ItemDefinition) -> ItemDefinition:
    """Merge a later script block over an earlier one like a PZ item patch."""
    if previous is None:
        overlay.sources = list(overlay.sources or [overlay.script_path])
        return overlay
    props = dict(previous.props)
    for key, value in overlay.props.items():
        if key == "tags":
            existing = list(props.get("tags") or [])
            for tag in value if isinstance(value, list) else []:
                if tag not in existing:
                    existing.append(tag)
            props[key] = existing
        else:
            props[key] = value
    sources = list(previous.sources or [previous.script_path])
    sources.extend(overlay.sources or [overlay.script_path])
    return ItemDefinition(
        full_type=overlay.full_type,
        module=overlay.module,
        props=props,
        mod=overlay.mod,
        script_path=overlay.script_path,
        sources=sources,
    )


def discover_base_items(scripts_root: Path | None) -> tuple[dict[str, ItemDefinition], int, int]:
    if scripts_root is None:
        return {}, 0, 0
    base_mod = WorkshopMod(
        root=scripts_root.parent.parent,
        workshop_id="base",
        mod_id="Base",
        name="Project Zomboid",
        source_kind="base",
        script_version="base",
    )
    definitions: dict[str, ItemDefinition] = {}
    source_files = 0
    definition_count = 0
    script_paths = sorted(path.resolve() for path in scripts_root.rglob("*.txt"))
    for script_path in script_paths:
        parsed = parse_script(script_path, base_mod)
        if not parsed:
            continue
        source_files += 1
        definition_count += len(parsed)
        for definition in parsed:
            definitions[definition.full_type] = merge_definitions(
                definitions.get(definition.full_type), definition
            )
    return definitions, source_files, definition_count
