"""Persistent Lua 5.1 worker daemon client for sub-second MarketSense policy ops.

Keeps one warm `lua5.1 policy_worker.lua` process per Lua binary, holding the
loaded 4,414-item catalog and Standard baseline in Lua RAM so:
  - Policy re-pricing runs in ~100-200 ms instead of 1,150+ ms
  - Live Instance Simulator sliders & MS1 codec ops run in < 1 ms
"""

from __future__ import annotations

import atexit
import hashlib
import json
import subprocess
import threading
from pathlib import Path
from typing import Any

from .config import MOD_ROOT, REPO_ROOT

WORKER_SCRIPT = Path(__file__).with_name("policy_worker.lua")


class PolicyWorker:
    """Thread-safe stdio JSON client for one warm `policy_worker.lua` process."""

    def __init__(self, lua: str) -> None:
        self.lua = lua
        self._lock = threading.Lock()
        self._proc: subprocess.Popen[str] | None = None
        self._seeded_key: str | None = None

    def _start_locked(self) -> None:
        if self._proc is not None and self._proc.poll() is None:
            return
        self._seeded_key = None
        self._proc = subprocess.Popen(
            [self.lua, str(WORKER_SCRIPT), str(MOD_ROOT)],
            cwd=REPO_ROOT,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            encoding="utf-8",
            bufsize=1,
        )
        assert self._proc.stdout is not None
        ready = self._proc.stdout.readline()
        if ready.strip() != "MSW_READY":
            self.close_locked()
            raise RuntimeError(
                f"PolicyWorker failed to initialize (got {ready!r})"
            )

    def _send_locked(self, payload: dict[str, Any]) -> dict[str, Any]:
        self._start_locked()
        assert self._proc is not None
        assert self._proc.stdin is not None
        assert self._proc.stdout is not None
        line = json.dumps(payload, separators=(",", ":"), ensure_ascii=False)
        try:
            self._proc.stdin.write(line + "\n")
            self._proc.stdin.flush()
            while True:
                raw = self._proc.stdout.readline()
                if not raw:
                    raise RuntimeError("PolicyWorker exited unexpectedly")
                if raw.startswith("MSW\t"):
                    return json.loads(raw[4:])
        except Exception:
            self.close_locked()
            raise

    def request(self, payload: dict[str, Any]) -> dict[str, Any]:
        with self._lock:
            try:
                return self._send_locked(payload)
            except Exception:
                # One transparent restart retry if the worker process died.
                self.close_locked()
                return self._send_locked(payload)

    def ensure_seeded(self, compact_items: list[dict[str, Any]], catalog_key: str) -> None:
        with self._lock:
            if (
                self._proc is not None
                and self._proc.poll() is None
                and self._seeded_key == catalog_key
            ):
                return
            res = self._send_locked({
                "mode": "load_items",
                "catalogKey": catalog_key,
                "items": compact_items,
            })
            if not res.get("ok"):
                raise RuntimeError(f"PolicyWorker load_items failed: {res.get('error')}")
            self._seeded_key = catalog_key

    def is_seeded(self, catalog_key: str | None = None) -> bool:
        with self._lock:
            if self._proc is None or self._proc.poll() is not None:
                return False
            if catalog_key is None:
                return self._seeded_key is not None
            return self._seeded_key == catalog_key

    def close_locked(self) -> None:
        proc = self._proc
        self._proc = None
        self._seeded_key = None
        if proc is None:
            return
        try:
            if proc.poll() is None and proc.stdin is not None:
                proc.stdin.write('{"mode":"quit"}\n')
                proc.stdin.flush()
        except OSError:
            pass
        try:
            proc.wait(timeout=1.0)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=1.0)

    def close(self) -> None:
        with self._lock:
            self.close_locked()


_WORKERS_LOCK = threading.Lock()
_WORKERS: dict[str, PolicyWorker] = {}


def get_policy_worker(lua: str) -> PolicyWorker:
    with _WORKERS_LOCK:
        worker = _WORKERS.get(lua)
        if worker is None:
            worker = PolicyWorker(lua)
            _WORKERS[lua] = worker
        return worker


def shutdown_policy_workers() -> None:
    with _WORKERS_LOCK:
        workers = list(_WORKERS.values())
        _WORKERS.clear()
    for worker in workers:
        worker.close()


def catalog_fingerprint(compact_items: list[dict[str, Any]]) -> str:
    """Fast deterministic key identifying a loaded catalog snapshot."""
    h = hashlib.sha256()
    h.update(str(len(compact_items)).encode("ascii"))
    if compact_items:
        sample_indices = (
            0,
            len(compact_items) // 4,
            len(compact_items) // 2,
            (3 * len(compact_items)) // 4,
            len(compact_items) - 1,
        )
        for idx in sample_indices:
            row = compact_items[idx]
            h.update(
                f"|{row.get('fullType')}:{row.get('intrinsicScore')}:{row.get('primary')}".encode(
                    "utf-8", "replace"
                )
            )
    return h.hexdigest()[:16]


atexit.register(shutdown_policy_workers)
