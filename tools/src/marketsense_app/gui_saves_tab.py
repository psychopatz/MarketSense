"""Primary Saves & Server Diagnosis Hub tab for the MarketSense Workbench.

Promotes Project Zomboid SP saves, MP server configs, and PsychopatzCore world
shards to Tab 1 so diagnosing and rebalancing saves requires zero script scans.
"""

from __future__ import annotations

from datetime import datetime
from typing import Any

from .config import DEFAULT_GAME_VERSION, DEFAULT_RUNTIME_ITEMS_DIR
from .gui_workspace_bar import LOCAL_CATALOG_LABEL, WORKSHOP_SCAN_LABEL
from .save_discovery import (
    SaveRecord,
    diagnose_save,
    discover_saves,
    format_save_diagnosis,
    resolve_save,
)


def _format_mtime(ts: float) -> str:
    if not ts or ts <= 0:
        return "—"
    try:
        return datetime.fromtimestamp(ts).strftime("%Y-%m-%d %H:%M")
    except (OSError, ValueError, OverflowError):
        return "—"


class SavesTabMixin:
    """First-class Saves browser, live diagnosis panel, and source switcher."""

    def _build_saves_tab(self) -> None:
        self.saves_tab_frame = self.ttk.Frame(self.notebook, padding=8)
        self.notebook.add(self.saves_tab_frame, text="Saves")

        self.discovered_saves: list[SaveRecord] = []
        self._save_record_by_iid: dict[str, SaveRecord] = {}
        self._source_label_to_record: dict[str, SaveRecord] = {}
        self._source_syncing = False

        # Top toolbar for the Saves Hub
        bar = self.ttk.Frame(self.saves_tab_frame)
        bar.pack(fill="x", pady=(0, 6))

        self.ttk.Label(bar, text="Filter").pack(side="left")
        self.saves_search_var = self.tk.StringVar(value="")
        search_entry = self.ttk.Entry(bar, textvariable=self.saves_search_var, width=20)
        search_entry.pack(side="left", padx=(6, 8))
        self.saves_search_var.trace_add("write", lambda *_: self._render_saves_tree())

        self.ttk.Button(
            bar, text="Refresh", command=self.refresh_discovered_saves
        ).pack(side="left", padx=(0, 4))
        self.ttk.Button(
            bar, text="Open Save", command=self.open_selected_save_from_tab
        ).pack(side="left", padx=(0, 4))
        self.ttk.Button(
            bar, text="Scan Mods", command=self.scan_selected_save_mods
        ).pack(side="left", padx=(0, 4))
        self.ttk.Button(
            bar, text="Browse…", command=self.browse_save_folder
        ).pack(side="left", padx=(0, 4))
        self.ttk.Button(
            bar, text="Compare…", command=self._compare_two_saves
        ).pack(side="left", padx=(0, 6))
        self.ttk.Button(
            bar, text="Global Catalog", command=self.load_pz_catalog
        ).pack(side="left")

        self.saves_count_var = self.tk.StringVar(value="0 saves")
        self.ttk.Label(bar, textvariable=self.saves_count_var).pack(side="right")

        # Main split: Left = Discovered Saves Table, Right = Live Save Diagnosis
        split = self.ttk.Panedwindow(self.saves_tab_frame, orient="horizontal")
        split.pack(fill="both", expand=True)

        left = self.ttk.LabelFrame(
            split, text="Discovered PZ Saves, MP Servers & World Shards (double-click to open)", padding=6
        )
        split.add(left, weight=3)

        self.saves_tree = self._tree(left, [
            ("save", 220),
            ("kind", 92),
            ("world_uuid", 190),
            ("mods", 52),
            ("preset", 64),
            ("legacy", 64),
            ("policy", 130),
            ("modified", 120),
        ])
        self.saves_tree.bind(
            "<<TreeviewSelect>>", lambda _e: self._preview_selected_save_diagnosis()
        )
        self.saves_tree.bind(
            "<Double-Button-1>", lambda _e: self.open_selected_save_from_tab()
        )

        right = self.ttk.LabelFrame(split, text="Save Economy Diagnosis", padding=6)
        split.add(right, weight=2)

        self.save_diag_headline_var = self.tk.StringVar(
            value="Select a save on the left to inspect its sandbox options, mods, and world policy."
        )
        self.ttk.Label(
            right, textvariable=self.save_diag_headline_var, wraplength=440, anchor="w"
        ).pack(fill="x", pady=(0, 6))

        self.save_diag_tree = self._tree(right, [
            ("status", 75), ("setting", 195), ("detail", 240),
        ])

        self.ttk.Label(right, text="Diagnostic summary").pack(anchor="w", pady=(6, 2))
        self.save_diag_text = self.scrolledtext.ScrolledText(
            right, height=8, wrap="word", state="disabled"
        )
        self.save_diag_text.pack(fill="both", expand=False)

        actions = self.ttk.Frame(right)
        actions.pack(fill="x", pady=(8, 0))
        self.ttk.Button(
            actions, text="Load Save", command=self.open_selected_save_from_tab
        ).pack(side="left", padx=(0, 4))
        self.ttk.Button(
            actions, text="Scan Save's Mods", command=self.scan_selected_save_mods
        ).pack(side="left", padx=(0, 4))
        self.ttk.Button(
            actions,
            text="Policy Studio",
            command=self._open_selected_save_in_policy_studio,
        ).pack(side="left", padx=(0, 4))
        self.ttk.Button(
            actions,
            text="Audit",
            command=self.run_economy_audit_and_show,
        ).pack(side="left")

    # ========================================================================
    # Discovery, Source Switcher Sync & Save Actions
    # ========================================================================

    def select_workspace_tab(self, tab_title: str) -> None:
        if not hasattr(self, "notebook"):
            return
        for tab_id in self.notebook.tabs():
            if self.notebook.tab(tab_id, "text") == tab_title:
                self.notebook.select(tab_id)
                return

    def refresh_discovered_saves(self) -> None:
        game_ver = (
            self.version_var.get().strip()
            if hasattr(self, "version_var")
            else DEFAULT_GAME_VERSION
        ) or DEFAULT_GAME_VERSION
        try:
            self.discovered_saves = discover_saves(game_version=game_ver)
        except OSError:
            self.discovered_saves = []
        self._sync_workspace_source_choices()
        self._render_saves_tree()

    def _sync_workspace_source_choices(self) -> None:
        mapping: dict[str, SaveRecord] = {}
        choices = [LOCAL_CATALOG_LABEL]
        for rec in self.discovered_saves:
            label = f"Save: {rec.label}"
            mapping[label] = rec
            choices.append(label)
        choices.append(WORKSHOP_SCAN_LABEL)
        self._source_label_to_record = mapping

        if hasattr(self, "workspace_source_combo"):
            self._source_syncing = True
            try:
                self.workspace_source_combo.configure(values=tuple(choices))
                loaded = getattr(self, "loaded_save_record", None)
                if loaded is not None:
                    matched = next(
                        (lbl for lbl, r in mapping.items() if r.save_id == loaded.save_id),
                        None,
                    )
                    if matched:
                        self.workspace_source_var.set(matched)
            finally:
                self._source_syncing = False

    def _render_saves_tree(self) -> None:
        if not hasattr(self, "saves_tree"):
            return
        self.saves_tree.delete(*self.saves_tree.get_children())
        self._save_record_by_iid.clear()
        query = self.saves_search_var.get().strip().casefold()
        shown = 0
        first_iid = None
        loaded_id = getattr(getattr(self, "loaded_save_record", None), "save_id", None)
        selected_iid = None

        for idx, rec in enumerate(self.discovered_saves):
            hay = " ".join((
                rec.save_id, rec.kind, rec.world_uuid or "", " ".join(rec.mods)
            )).casefold()
            if query and query not in hay:
                continue
            iid = f"save:{idx}"
            preset_val = rec.sandbox_active.get("EconomyPreset", "—")
            pol_name = (
                (rec.policy.get("meta") or {}).get("name", "Custom")
                if isinstance(rec.policy, dict)
                else "default"
            )
            self.saves_tree.insert(
                "",
                "end",
                iid=iid,
                values=(
                    rec.save_id,
                    rec.kind,
                    rec.world_uuid or "—",
                    len(rec.mods),
                    preset_val,
                    len(rec.sandbox_legacy),
                    pol_name,
                    _format_mtime(rec.last_modified),
                ),
            )
            self._save_record_by_iid[iid] = rec
            if first_iid is None:
                first_iid = iid
            if loaded_id and rec.save_id == loaded_id:
                selected_iid = iid
            shown += 1

        self.saves_count_var.set(f"{shown} / {len(self.discovered_saves)} saves")
        target = selected_iid or first_iid
        if target:
            self.saves_tree.selection_set(target)
            self._preview_selected_save_diagnosis()

    def _selected_save_record(self) -> SaveRecord | None:
        if not hasattr(self, "saves_tree"):
            return None
        sel = self.saves_tree.selection()
        if not sel:
            return None
        return self._save_record_by_iid.get(sel[0])

    def _preview_selected_save_diagnosis(self) -> None:
        rec = self._selected_save_record()
        if rec is None:
            return
        rt_dir = (
            self.runtime_items_dir_var.get().strip()
            if hasattr(self, "runtime_items_dir_var")
            and self.runtime_items_dir_var.get().strip()
            else str(DEFAULT_RUNTIME_ITEMS_DIR)
        )
        diag = diagnose_save(rec, runtime_dir=rt_dir)
        self._render_save_diagnosis_panel(diag)

    def _render_save_diagnosis_panel(self, diag: dict[str, Any]) -> None:
        if not hasattr(self, "save_diag_tree"):
            return
        self.save_diag_tree.delete(*self.save_diag_tree.get_children())
        self.save_diag_headline_var.set(
            f"{diag.get('saveId')} ({diag.get('kind')}) · "
            f"UUID: {diag.get('worldUuid') or 'none'} · "
            f"{len(diag.get('warnings') or [])} warning(s)"
        )
        for k, v in sorted((diag.get("sandboxActive") or {}).items()):
            self.save_diag_tree.insert("", "end", values=("ACTIVE", f"Sandbox.{k}", str(v)))
        pol_name = diag.get("policyName")
        self.save_diag_tree.insert(
            "", "end",
            values=("POLICY" if pol_name else "DEFAULT", "World Policy Shard", pol_name or "None (uses SandboxVars)"),
        )
        if diag.get("worldSeed"):
            self.save_diag_tree.insert(
                "", "end",
                values=("SEED", "World Seed (map_worldgen)", str(diag["worldSeed"])),
            )
        for w in diag.get("warnings") or []:
            self.save_diag_tree.insert("", "end", values=("WARN", "Diagnostic", w))
        for k, v in sorted((diag.get("sandboxLegacy") or {}).items()):
            self.save_diag_tree.insert("", "end", values=("LEGACY", f"Sandbox.{k}", f"{v} (ignored in 42.23)"))

        self.save_diag_text.configure(state="normal")
        self.save_diag_text.delete("1.0", "end")
        self.save_diag_text.insert("end", format_save_diagnosis(diag))
        self.save_diag_text.configure(state="disabled")

    def open_save_record(self, record: SaveRecord, *, switch_to_tab: str | None = None) -> None:
        if self.busy:
            return
        self._pending_save_record = record
        self._after_save_load_tab = switch_to_tab
        self._active_source_id = f"save:{record.save_id}"
        self._queue_save_preferences()
        self._start("load-save", None)

    def open_selected_save_from_tab(self) -> None:
        rec = self._selected_save_record()
        if rec is None:
            self.messagebox.showinfo("Saves", "Select a save from the list first.")
            return
        self.open_save_record(rec)

    def scan_selected_save_mods(self) -> None:
        rec = self._selected_save_record()
        if rec is None:
            self.messagebox.showinfo("Scan Save's Mods", "Select a save from the list first.")
            return
        self.scan_save_mods(rec)

    def _open_selected_save_in_policy_studio(self) -> None:
        rec = self._selected_save_record()
        if rec is None:
            self.select_workspace_tab("Policy Studio")
            return
        loaded = getattr(self, "loaded_save_record", None)
        if loaded is not None and loaded.save_id == rec.save_id:
            self.select_workspace_tab("Policy Studio")
            return
        self.open_save_record(rec, switch_to_tab="Policy Studio")

    def browse_save_folder(self) -> None:
        if self.busy:
            return
        game_ver = (
            self.version_var.get().strip()
            if hasattr(self, "version_var")
            else DEFAULT_GAME_VERSION
        ) or DEFAULT_GAME_VERSION
        folder = self.filedialog.askdirectory(title="Select a Project Zomboid Save Folder")
        if not folder:
            return
        try:
            rec = resolve_save(folder, game_version=game_ver)
        except (OSError, ValueError) as err:
            self.messagebox.showerror("Load Save Folder", str(err))
            return
        self.open_save_record(rec)

    def _on_workspace_source_selected(self) -> None:
        if getattr(self, "_source_syncing", False) or self.busy:
            return
        choice = self.workspace_source_var.get()
        if choice == LOCAL_CATALOG_LABEL:
            self.loaded_save_record = None
            self.loaded_save_diagnosis = None
            self._active_source_id = "pz-catalog"
            self._queue_save_preferences()
            self.load_pz_catalog()
            return
        if choice == WORKSHOP_SCAN_LABEL:
            self.select_workspace_tab("Workshop Scanner & QA")
            return
        rec = self._source_label_to_record.get(choice)
        if rec is not None:
            self.open_save_record(rec)

    def reload_active_source(self) -> None:
        if self.busy:
            return
        loaded = getattr(self, "loaded_save_record", None)
        if loaded is not None:
            self.refresh_discovered_saves()
            refreshed = next(
                (r for r in self.discovered_saves if r.save_id == loaded.save_id),
                loaded,
            )
            self.open_save_record(refreshed)
            return
        choice = (
            self.workspace_source_var.get()
            if hasattr(self, "workspace_source_var")
            else LOCAL_CATALOG_LABEL
        )
        if choice == WORKSHOP_SCAN_LABEL:
            self.scan()
        else:
            self.load_pz_catalog()
