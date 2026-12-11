"""GUI operation lifecycle and background execution behavior."""

from __future__ import annotations

import json
import threading
import traceback
from typing import Any

from .bridge import find_lua
from .config import DEFAULT_RUNTIME_ITEMS_DIR
from .evaluation import ScanOptions, evaluate, load_cached_result
from .policy_bridge import load_pz_catalog_as_rows, reprice_rows
from .testing import self_test as run_self_test

class ExecutionControllerMixin:
    """Own one GUI controller concern behind the stable composite mixin."""

    def scan(self) -> None:
        try:
            self._refresh_mod_filter_choices()
            options = self._options()
        except ValueError as error:
            self.messagebox.showerror("Invalid settings", str(error))
            return
        self._persist_preferences()
        self._start("scan", options)

    def load_pz_catalog(self) -> None:
        self._start("load-pz-catalog", None)

    def apply_policy_reprice(self) -> None:
        if not self.master_rows:
            self.load_pz_catalog()
            return
        self._start("reprice-policy", None)

    def self_test(self) -> None:
        self._start("self-test", None)

    def _busy_buttons(self) -> tuple[Any, ...]:
        buttons = [self.scan_button, self.test_button, self.clear_button]
        if hasattr(self, "pz_catalog_button"):
            buttons.append(self.pz_catalog_button)
        return tuple(buttons)

    def _start(self, operation: str, options: ScanOptions | None) -> None:
        if self.busy:
            return
        self.busy = True
        for button in self._busy_buttons():
            button.configure(state="disabled")
        self.progress.start(12)
        self._write_log(
            f"MarketSense {operation} started.\n"
            "Progress messages will appear here; large item data is only written "
            "through Save JSON/CSV."
        )
        status_map = {
            "load-cache": "Loading exact cached result…",
            "load-pz-catalog": "Loading PZ PZS1 catalog.b.bin and applying active Policy…",
            "reprice-policy": "Re-pricing loaded catalog with active MarketSense Policy…",
        }
        self.status_var.set(
            status_map.get(
                operation,
                "Running real MarketSense Lua evaluator for the selected scope…",
            )
        )
        threading.Thread(
            target=self._worker,
            args=(operation, options),
            daemon=True,
        ).start()

    def _worker_progress(self, message: str) -> None:
        """Forward worker-thread phase messages to Tk's main thread."""

        self.root.after(
            0,
            lambda message=message: self._append_log(message),
        )

    def _worker(self, operation: str, options: ScanOptions | None) -> None:
        try:
            self._worker_progress("runtime: locating Lua interpreter")
            lua = find_lua(self.args.lua)
            self._worker_progress(f"runtime: using {lua}")
            active_policy = getattr(self, "active_policy", None)
            if operation == "self-test":
                passed, checks = run_self_test(lua)
                self.root.after(
                    0, lambda: self._show_self_test(passed, checks)
                )
            elif operation == "load-pz-catalog":
                rt_dir_text = (
                    self.runtime_items_dir_var.get().strip()
                    if hasattr(self, "runtime_items_dir_var")
                    else str(DEFAULT_RUNTIME_ITEMS_DIR)
                )
                self._worker_progress(f"pzs1: loading catalog from {rt_dir_text}")
                summary, rows, reprice_res = load_pz_catalog_as_rows(
                    lua,
                    rt_dir_text,
                    policy=active_policy,
                    sandbox_options=dict(getattr(self, "sandbox_overrides", {}) or {}),
                )
                self.root.after(
                    0,
                    lambda: self._show_policy_results(summary, rows, reprice_res),
                )
            elif operation == "reprice-policy":
                self._worker_progress(
                    f"policy: repricing {len(self.master_rows):,} items via MS_PolicyEngine"
                )
                reprice_res = reprice_rows(
                    lua,
                    self.master_rows,
                    policy=active_policy,
                    sandbox_options=dict(getattr(self, "sandbox_overrides", {}) or {}),
                    include_baseline=True,
                )
                rows = reprice_res["rows"]
                summary = dict(self.master_summary or {})
                summary["policy"] = {
                    "fingerprint": reprice_res.get("fingerprint"),
                    "name": (reprice_res.get("policy") or {}).get("meta", {}).get("name", "Custom"),
                    "diffCounts": reprice_res.get("diffCounts") or {},
                    "shareCode": reprice_res.get("shareCode") or "",
                }
                self.root.after(
                    0,
                    lambda: self._show_policy_results(summary, rows, reprice_res),
                )
            elif operation == "load-cache":
                cached = (
                    load_cached_result(lua, options, self._worker_progress)
                    if options else None
                )
                if cached is None:
                    self.root.after(0, self._show_no_cached_result)
                else:
                    summary, rows = cached
                    reprice_res = reprice_rows(
                        lua,
                        rows,
                        policy=active_policy,
                        sandbox_options=dict(getattr(self, "sandbox_overrides", {}) or {}),
                        include_baseline=True,
                    )
                    self.root.after(
                        0,
                        lambda: self._show_policy_results(
                            summary, reprice_res["rows"], reprice_res
                        ),
                    )
            else:
                summary, rows = evaluate(lua, options, self._worker_progress)
                reprice_res = reprice_rows(
                    lua,
                    rows,
                    policy=active_policy,
                    sandbox_options=dict(getattr(self, "sandbox_overrides", {}) or {}),
                    include_baseline=True,
                )
                self.root.after(
                    0,
                    lambda: self._show_policy_results(
                        summary, reprice_res["rows"], reprice_res
                    ),
                )
        except Exception as error:  # surface diagnostics in the GUI, not stderr only
            details = f"{type(error).__name__}: {error}\n\n{traceback.format_exc()}"
            self.root.after(0, lambda: self._show_error(details))

    def _finish(self) -> None:
        self.busy = False
        self.progress.stop()
        for button in self._busy_buttons():
            button.configure(state="normal")

    def _show_policy_results(
        self,
        summary: dict[str, Any],
        rows: list[dict[str, Any]],
        reprice_res: dict[str, Any],
    ) -> None:
        if isinstance(reprice_res.get("policy"), dict):
            self.active_policy = reprice_res["policy"]
        self.policy_diff_rows = list(reprice_res.get("diffRows") or [])
        self.policy_share_code = str(reprice_res.get("shareCode") or "")
        self.policy_fingerprint = str(reprice_res.get("fingerprint") or "")
        self._show_results(summary, rows)
        if hasattr(self, "_refresh_policy_studio_ui"):
            self._refresh_policy_studio_ui()

    def _show_self_test(self, passed: bool, checks: list[dict[str, Any]]) -> None:
        self._finish()
        self._write_log("MarketSense self-test\n" + "\n".join(
            f"{'PASS' if check['passed'] else 'FAIL'}: "
            f"{check['name']} — {check['detail']}"
            for check in checks
        ))
        self.status_var.set(
            f"Self-test {'passed' if passed else 'failed'} "
            f"({sum(c['passed'] for c in checks)}/{len(checks)} checks)."
        )

    def _show_no_cached_result(self) -> None:
        self._finish()
        self.status_var.set(
            "No exact cached result for this scope/settings — choose "
            "Scan selected scope / cache to create one."
        )
        self._append_log(
            "No exact cached result was found. Scan selected scope / cache will "
            "create an entry; future scans reuse it until inputs or settings change."
        )

    def _show_results(
        self, summary: dict[str, Any], rows: list[dict[str, Any]]
    ) -> None:
        self._finish()
        self.master_summary, self.master_rows = summary, rows
        self._sync_runtime_rules()
        self._clear_runtime_verification()
        self._apply_view_filters()
        self.save_button.configure(state="normal")
        self.csv_button.configure(state="normal")
        self._append_log(self._diagnostic_result_summary())
