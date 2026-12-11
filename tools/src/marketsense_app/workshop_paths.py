"""Filesystem layouts and PZ version selection for Workshop content."""

from __future__ import annotations

from pathlib import Path
from typing import Iterator


def _has_mod_info(mod_root: Path) -> bool:
    if (mod_root / "mod.info").is_file() or (mod_root / "common" / "mod.info").is_file():
        return True
    try:
        for child in mod_root.iterdir():
            if child.is_dir() and pz_version_int(child.name) > 0 and (child / "mod.info").is_file():
                return True
    except OSError:
        return False
    return False


def candidate_mod_roots(root: Path) -> Iterator[tuple[Path, str, str]]:
    """Yield (mod root, Workshop id, source kind) from Steam/local layouts.

    Supports:
      1. Single repo root:          <root>/Contents/mods/<Mod>
      2. Single workshop item root: <root>/mods/<Mod>
      3. Steam Workshop 108600:     <root>/<numeric_id>/mods/<Mod>
      4. Local Workshop directory:  <root>/<RepoName>/Contents/mods/<Mod>
      5. Local ~/Zomboid/mods dir:  <root>/<ModName> (with mod.info)
    """
    if (root / "Contents" / "mods").is_dir():
        for mod_root in sorted((root / "Contents" / "mods").iterdir()):
            if mod_root.is_dir():
                yield mod_root, "local", "local"
        return
    if (root / "mods").is_dir():
        for mod_root in sorted((root / "mods").iterdir()):
            if mod_root.is_dir():
                yield mod_root, root.name, "workshop"
        return
    for entry in sorted(root.iterdir() if root.is_dir() else []):
        if not entry.is_dir():
            continue
        # Steam Workshop numeric folder: 108600/<id>/mods/<Mod>
        if entry.name.isdigit():
            mods_dir = entry / "mods"
            if mods_dir.is_dir():
                for mod_root in sorted(mods_dir.iterdir()):
                    if mod_root.is_dir():
                        yield mod_root, entry.name, "workshop"
            continue
        # Local owned mod repository under ~/Zomboid/Workshop/<Repo>/Contents/mods/<Mod>
        local_contents_mods = entry / "Contents" / "mods"
        if local_contents_mods.is_dir():
            for mod_root in sorted(local_contents_mods.iterdir()):
                if mod_root.is_dir():
                    yield mod_root, f"local:{entry.name}", "local"
            continue
        # Direct local mod folder under ~/Zomboid/mods/<Mod>
        if _has_mod_info(entry):
            yield entry, "local", "local"


def pz_version_int(value: str) -> int:
    """Match ZomboidFileSystem's major*1000 + minor comparison."""
    parts = value.split(".", 1)
    try:
        major = int(parts[0])
        minor = min(int(parts[1]), 999) if len(parts) == 2 else 0
    except (TypeError, ValueError):
        return 0
    return major * 1000 + minor


def item_script_paths(mod_root: Path, game_version: str | None) -> tuple[list[Path], str]:
    """Select common plus PZ's highest compatible versioned script tree."""
    direct = mod_root / "media" / "scripts"
    if direct.is_dir():
        return sorted(path.resolve() for path in direct.rglob("*.txt")), "direct"

    common = mod_root / "common" / "media" / "scripts"
    versioned = sorted(
        (path for path in mod_root.iterdir() if path.is_dir()
         and pz_version_int(path.name) > 0
         and (path / "media" / "scripts").is_dir()),
        key=lambda path: (pz_version_int(path.name), path.name),
    ) if mod_root.is_dir() else []
    selected: list[Path] = [common] if common.is_dir() else []
    selected_version = "common" if common.is_dir() else "none"
    if versioned:
        target_version = pz_version_int(game_version) if game_version else None
        compatible = [
            path for path in versioned
            if target_version is None or pz_version_int(path.name) <= target_version
        ]
        if not compatible:
            raise RuntimeError(
                f"{mod_root.name}: no version folder is compatible with game {game_version}"
            )
        chosen = compatible[-1]
        selected.append(chosen / "media" / "scripts")
        selected_version = f"{selected_version}+{chosen.name}" if common.is_dir() else chosen.name

    paths: list[Path] = []
    seen: set[Path] = set()
    for script_root in selected:
        for path in script_root.rglob("*.txt"):
            resolved = path.resolve()
            if resolved not in seen:
                seen.add(resolved)
                paths.append(resolved)
    return sorted(paths), selected_version


def default_roots() -> list[Path]:
    home = Path.home()
    candidates = [
        home / "Zomboid" / "Workshop",
        home / "Zomboid" / "mods",
        home / ".steam" / "debian-installation" / "steamapps" / "workshop" / "content" / "108600",
        home / ".steam" / "steam" / "steamapps" / "workshop" / "content" / "108600",
        home / ".local" / "share" / "Steam" / "steamapps" / "workshop" / "content" / "108600",
        home / ".steam" / "debian-installation" / "steamapps" / "common" / "ProjectZomboid" / "projectzomboid" / "steamapps" / "workshop" / "content" / "108600",
        home / ".steam" / "steam" / "steamapps" / "common" / "ProjectZomboid" / "projectzomboid" / "steamapps" / "workshop" / "content" / "108600",
        home / ".local" / "share" / "Steam" / "steamapps" / "common" / "ProjectZomboid" / "projectzomboid" / "steamapps" / "workshop" / "content" / "108600",
    ]
    result: list[Path] = []
    seen_resolved: set[Path] = set()
    for candidate in candidates:
        if not candidate.is_dir():
            continue
        resolved = candidate.resolve()
        if resolved not in seen_resolved:
            seen_resolved.add(resolved)
            result.append(candidate)
    return result


def game_scripts_root(explicit: Path | None) -> Path | None:
    home = Path.home()
    candidates = [explicit] if explicit else []
    candidates += [
        home / ".steam" / "debian-installation" / "steamapps" / "common" / "ProjectZomboid" / "projectzomboid",
        home / ".steam" / "steam" / "steamapps" / "common" / "ProjectZomboid" / "projectzomboid",
        home / ".local" / "share" / "Steam" / "steamapps" / "common" / "ProjectZomboid" / "projectzomboid",
        home / ".steam" / "debian-installation" / "steamapps" / "common" / "ProjectZomboid",
    ]
    for candidate in candidates:
        if candidate is None:
            continue
        candidate = candidate.expanduser().resolve()
        if candidate.name == "scripts" and candidate.is_dir():
            return candidate
        if (candidate / "media" / "scripts").is_dir():
            return candidate / "media" / "scripts"
    return None
