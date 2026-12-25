#!/usr/bin/env python3
"""Canonical MarketSense test runner delegating to psychopatzCore/tools/test_kernel.

Supports all unified test_kernel flags (--tier 0/1/2/default/all, --suite lua/python/all,
--affected, --rebuild-manifest, --format agent/json, substring filters) and runs
MarketSense's Python tool smoke + offline harness --self-test when --suite python or all.
"""

from __future__ import annotations

import os
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MOD_ROOT = ROOT / "Contents" / "mods" / "MarketSense"
CORE = Path(
    os.environ.get("PZ_TEST_CORE_REPOSITORY", ROOT.parent / "psychopatzCore")
).expanduser().resolve()

os.environ.setdefault("MARKET_SENSE_TEST_MOD", str(MOD_ROOT))

if str(CORE) not in sys.path:
    sys.path.insert(0, str(CORE))

from tools.test_kernel.py.unified_runner import run_repo_tests


def _wants_python_tools(argv: list[str]) -> bool:
    for idx, tok in enumerate(argv):
        if tok in ("--suite=python", "--suite=all"):
            return True
        if tok == "--suite" and idx + 1 < len(argv) and argv[idx + 1] in ("python", "all"):
            return True
    return False


def _run_marketsense_python_checks() -> int:
    checks = (
        ("marketsense_tool_smoke", [sys.executable, str(ROOT / "tests" / "marketsense_tool_smoke.py")]),
        ("marketsense_offline --self-test", [sys.executable, str(ROOT / "tools" / "marketsense_offline.py"), "--self-test"]),
        ("golden_economy_anchors", [sys.executable, str(ROOT / "tests" / "verify_golden_anchors.py")]),
    )
    t0 = time.monotonic()
    for label, cmd in checks:
        proc = subprocess.run(cmd, cwd=str(ROOT), capture_output=True, text=True, check=False)
        if proc.returncode != 0:
            print(f"FAIL {label} (rc={proc.returncode})")
            out = (proc.stdout + "\n" + proc.stderr).strip()
            if out:
                print(out)
            return 1
    elapsed = time.monotonic() - t0
    print(f"PASS {len(checks)}/{len(checks)} python-tools | repo=MarketSense | {elapsed:.2f}s")
    return 0


def main(argv: list[str] | None = None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)
    rc = run_repo_tests(ROOT, args)
    if rc != 0:
        return rc
    if _wants_python_tools(args):
        return _run_marketsense_python_checks()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
