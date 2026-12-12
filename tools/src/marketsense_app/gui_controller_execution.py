"""GUI operation lifecycle and background execution behavior."""

from __future__ import annotations

import json
import threading
import traceback
from typing import Any

from .bridge import find_lua
from .config import DEFAULT_GAME_VERSION, DEFAULT_RUNTIME_ITEMS_DIR
from .evaluation import ScanOptions, evaluate, load_cached_result
from .policy_bridge import load_pz_catalog_as_rows, reprice_rows
from .save_discovery import SaveRecord, diagnose_save, discover_saves, resolve_save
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
        selected_scope = (
            self.scan_mod_scope_var.get() if hasattr(self, "scan_mod_scope_var") else ""
        )
        terms = getattr(self, "scan_mod_scope_options", {}).get(selected_scope, ())
        if terms == ("__ACTIVE_SAVE__",) and getattr(self, "loaded_save_record", None) is not None:
            self.scan_save_mods(self.loaded_save_record)
            return
        self.loaded_save_record = None
        self.loaded_save_diagnosis = None
        self._active_source_id = "workshop-scan"
        if hasattr(self, "workspace_source_var"):
            from .gui_workspace_bar import WORKSHOP_SCAN_LABEL
            self._source_syncing = True
            self.workspace_source_var.set(WORKSHOP_SCAN_LABEL)
            self._source_syncing = False
        self._persist_preferences()
        self._start("scan", options)

    def scan_save_mods(self, record: SaveRecord) -> None:
        if self.busy:
            return
        try:
            self._refresh_mod_filter_choices()
            mod_filters = tuple(record.mods) if record.mods else ()
            options = self._options(override_filters=mod_filters)
        except ValueError as error:
            self.messagebox.showerror("Scan Save Mods", str(error))
            return
        self._pending_save_record = record
        self._active_source_id = f"save:{record.save_id}"
        self._persist_preferences()
        self._start("scan-save-mods", options)

    def load_pz_catalog(self) -> None:
        self._start("load-pz-catalog", None)

    def prompt_load_save(self) -> None:
        if self.busy:
            return
        game_ver = (
            self.version_var.get().strip()
            if hasattr(self, "version_var")
            else DEFAULT_GAME_VERSION
        ) or DEFAULT_GAME_VERSION
        saves = discover_saves(game_version=game_ver)
        if not saves:
            folder = self.filedialog.askdirectory(
                title="Select a Project Zomboid Save Folder"
            )
            if folder:
                try:
                    rec = resolve_save(folder, game_version=game_ver)
                except (OSError, ValueError) as err:
                    self.messagebox.showerror("Load Save", str(err))
                    return
                self._pending_save_record = rec
                self._start("load-save", None)
            return

        dialog = self.tk.Toplevel(self.root)
        dialog.title("Load Project Zomboid Save for Economy Diagnosis")
        dialog.geometry("760x420")
        dialog.transient(self.root)
        dialog.grab_set()

        self.ttk.Label(
            dialog,
            text=(
                "Select a save or MP server config to inspect read-only "
                "(loads map_sand.bin / _SandboxVars.lua + mods.txt + world Policy shard):"
            ),
        ).pack(anchor="w", padx=10, pady=(10, 6))

        listbox = self.tk.Listbox(dialog, height=16)
        listbox.pack(fill="both", expand=True, padx=10, pady=(0, 8))
        for rec in saves:
            listbox.insert("end", rec.label)
        if saves:
            listbox.selection_set(0)

        chosen: list[SaveRecord | None] = [None]

        def accept_selected(_event: Any = None) -> None:
            sel = listbox.curselection()
            if sel:
                chosen[0] = saves[sel[0]]
                dialog.destroy()

        def browse_folder() -> None:
            folder = self.filedialog.askdirectory(
                title="Select a Project Zomboid Save Folder",
                parent=dialog,
            )
            if folder:
                try:
                    chosen[0] = resolve_save(folder, game_version=game_ver)
                    dialog.destroy()
                except (OSError, ValueError) as err:
                    self.messagebox.showerror("Load Save", str(err), parent=dialog)

        listbox.bind("<Double-Button-1>", accept_selected)
        btn_row = self.ttk.Frame(dialog)
        btn_row.pack(fill="x", padx=10, pady=(0, 10))
        self.ttk.Button(btn_row, text="Browse Folder…", command=browse_folder).pack(side="left")
        self.ttk.Button(btn_row, text="Cancel", command=dialog.destroy).pack(side="right")
        self.ttk.Button(btn_row, text="Load Selected Save", command=accept_selected).pack(side="right", padx=(0, 6))

        self.root.wait_window(dialog)
        if chosen[0] is not None:
            self._pending_save_record = chosen[0]
            self._start("load-save", None)

    def apply_policy_reprice(self) -> None:
        if not self.master_rows:
            self.load_pz_catalog()
            return
        self._start("reprice-policy", None)

    def self_test(self) -> None:
        self._start("self-test", None)

    def _busy_buttons(self) -> tuple[Any, ...]:
        buttons = [self.scan_button, self.test_button, self.clear_button]
        for attr in ("pz_catalog_button", "load_save_button", "reload_source_button"):
            btn = getattr(self, attr, None)
            if btn is not None:
                buttons.append(btn)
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
            "load-save": "Loading PZ Save context (map_sand.bin + world Policy + catalog)…",
            "scan-save-mods": "Scanning exact active mods from save's mods.txt in load order…",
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
            elif operation == "load-save":
                rec = getattr(self, "_pending_save_record", None)
                if rec is None:
                    raise RuntimeError("No save record selected.")
                rt_dir_text = (
                    self.runtime_items_dir_var.get().strip()
                    if hasattr(self, "runtime_items_dir_var")
                    else str(DEFAULT_RUNTIME_ITEMS_DIR)
                )
                self._worker_progress(f"save: diagnosing {rec.save_id}")
                diag = diagnose_save(rec, runtime_dir=rt_dir_text)
                save_policy = rec.effective_policy()
                save_sandbox = rec.effective_sandbox()
                self._worker_progress(f"save: loading PZS1 catalog from {rt_dir_text}")
                summary, rows, reprice_res = load_pz_catalog_as_rows(
                    lua,
                    rt_dir_text,
                    policy=save_policy,
                    sandbox_options=save_sandbox,
                    world_gen_seed=rec.world_seed,
                )
                summary["saveDiagnosis"] = diag
                self.root.after(
                    0,
                    lambda: self._show_save_results(rec, diag, save_sandbox, summary, rows, reprice_res),
                )
            elif operation == "scan-save-mods":
                rec = getattr(self, "_pending_save_record", None)
                if rec is None or options is None:
                    raise RuntimeError("No save record selected for mod scan.")
                rt_dir_text = (
                    self.runtime_items_dir_var.get().strip()
                    if hasattr(self, "runtime_items_dir_var")
                    else str(DEFAULT_RUNTIME_ITEMS_DIR)
                )
                self._worker_progress(
                    f"save-scan: scanning {len(rec.mods)} mod(s) for {rec.save_id} in load order"
                )
                diag = diagnose_save(rec, runtime_dir=rt_dir_text)
                save_policy = rec.effective_policy()
                save_sandbox = rec.effective_sandbox()
                summary, rows = evaluate(lua, options, self._worker_progress)
                reprice_res = reprice_rows(
                    lua,
                    rows,
                    policy=save_policy,
                    sandbox_options=save_sandbox,
                    include_baseline=True,
                    active_mods=list(rec.mods),
                    world_gen_seed=rec.world_seed,
                )
                summary["saveDiagnosis"] = diag
                self.root.after(
                    0,
                    lambda: self._show_save_results(
                        rec, diag, save_sandbox, summary, reprice_res["rows"], reprice_res
                    ),
                )
            elif operation == "reprice-policy":
                self._worker_progress(
                    f"policy: repricing {len(self.master_rows):,} items via MS_PolicyEngine"
                )
                loaded_rec = getattr(self, "loaded_save_record", None)
                active_seed = str(getattr(loaded_rec, "world_seed", "") or "") if loaded_rec is not None else ""
                reprice_res = reprice_rows(
                    lua,
                    self.master_rows,
                    policy=active_policy,
                    sandbox_options=dict(getattr(self, "sandbox_overrides", {}) or {}),
                    include_baseline=True,
                    world_gen_seed=active_seed,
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
        if getattr(self, "loaded_save_record", None) is None and hasattr(self, "loaded_save_var"):
            pol_name = (self.active_policy.get("meta") or {}).get("name", "Default Economy")
            src_kind = "Workshop Scan" if summary.get("source") != "pzs1-catalog" else "Local PZ Catalog"
            self.loaded_save_var.set(
                f"Context: {src_kind} · {len(rows):,} items · "
                f"Policy: {pol_name} ({len(self.policy_diff_rows)} changes, fp={self.policy_fingerprint or '—'})"
            )
        self._show_results(summary, rows)
        if hasattr(self, "_refresh_policy_studio_ui"):
            self._refresh_policy_studio_ui()

    def _show_save_results(
        self,
        record: SaveRecord,
        diagnosis: dict[str, Any],
        save_sandbox: dict[str, Any],
        summary: dict[str, Any],
        rows: list[dict[str, Any]],
        reprice_res: dict[str, Any],
    ) -> None:
        self.loaded_save_record = record
        self.loaded_save_diagnosis = diagnosis
        self.sandbox_overrides = dict(save_sandbox)
        if hasattr(self, "_sync_workspace_source_choices"):
            self._sync_workspace_source_choices()
        if hasattr(self, "_render_save_diagnosis_panel"):
            self._render_save_diagnosis_panel(diagnosis)
        if hasattr(self, "loaded_save_var"):
            uuid_short = (record.world_uuid[:14] + "…") if record.world_uuid else "no-uuid"
            warn_cnt = len(diagnosis.get("warnings") or [])
            pol_name = (
                (record.policy.get("meta") or {}).get("name", "Custom")
                if isinstance(record.policy, dict)
                else "Sandbox Default"
            )
            self.loaded_save_var.set(
                f"Save: {record.save_id} ({record.kind}) · {uuid_short} · "
                f"{len(record.mods)} mods · Policy: {pol_name} · {warn_cnt} warning(s)"
            )
        self._show_policy_results(summary, rows, reprice_res)
        if hasattr(self, "_show_save_diagnosis"):
            self._show_save_diagnosis(switch_tab=False)
        target_tab = getattr(self, "_after_save_load_tab", None)
        self._after_save_load_tab = None
        if target_tab and hasattr(self, "select_workspace_tab"):
            self.select_workspace_tab(target_tab)
        self.status_var.set(
            f"Loaded save '{record.save_id}' read-only "
            f"({len(record.mods)} mods, {len(record.sandbox_legacy)} legacy opts, "
            f"policy={'yes' if record.policy else 'default'})."
        )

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
