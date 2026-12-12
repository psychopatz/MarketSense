"""Application paths and stable defaults."""

from pathlib import Path


TOOLS_ROOT = Path(__file__).resolve().parents[2]
REPO_ROOT = TOOLS_ROOT.parent
MOD_ROOT = REPO_ROOT / "Contents" / "mods" / "MarketSense"
DEFAULT_GAME_VERSION = "42.23"
DEFAULT_CACHE_DIR = TOOLS_ROOT / ".cache" / "results"
DEFAULT_SANDBOX_SETTINGS_PATH = TOOLS_ROOT / ".config" / "sandbox-settings.json"
DEFAULT_INSPECTOR_SETTINGS_PATH = TOOLS_ROOT / ".config" / "inspector-settings.json"
DEFAULT_REVIEW_LEDGER_PATH = TOOLS_ROOT / ".config" / "dataset-review-ledger.json"
DEFAULT_RUNTIME_ITEMS_DIR = (
    Path.home() / "Zomboid" / "mod_storage" / "psychopatzcore" / "local" / "marketsense"
)
