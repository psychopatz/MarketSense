"""Item-tree construction, layout, filtering, and rendering behavior."""

from __future__ import annotations

import json
from typing import Any

from .gui_item_model import (
    _ITEM_COLUMN_NAMES,
    _ITEM_COLUMN_SPECS,
    metadata_label,
)
from .review import review_row, searchable_text


class ItemTreeMixin:
    def _build_items(self) -> None:
        frame = self.ttk.Frame(self.notebook, padding=8)
        self.notebook.add(frame, text="Items & Simulator")

        # Row 1: Search, Review filter & tree navigation
        toolbar = self.ttk.Frame(frame)
        toolbar.pack(fill="x", pady=(0, 4))
        self.item_search_var = self.tk.StringVar()
        self.ttk.Label(toolbar, text="Find item").pack(side="left")
        self.ttk.Entry(toolbar, textvariable=self.item_search_var, width=28).pack(
            side="left", padx=(6, 10)
        )
        self.item_search_var.trace_add(
            "write", lambda *_: self._refresh_item_tree()
        )
        self.ttk.Label(toolbar, text="Review").pack(side="left")
        self.item_review_var = self.tk.StringVar(value="All")
        self.item_review_combo = self.ttk.Combobox(
            toolbar,
            textvariable=self.item_review_var,
            values=("All", "Unreviewed", "Flagged", "Approved", "Review", "OK", "Error"),
            state="readonly",
            width=11,
        )
        self.item_review_combo.pack(side="left", padx=(6, 8))
        self.item_review_combo.bind(
            "<<ComboboxSelected>>",
            lambda _event: self._refresh_item_tree(),
        )
        self.hide_approved_var = self.tk.BooleanVar(value=False)
        self.ttk.Checkbutton(
            toolbar,
            text="Hide approved",
            variable=self.hide_approved_var,
            command=self._refresh_item_tree,
        ).pack(side="left", padx=(0, 8))
        self.ttk.Button(
            toolbar, text="Collapse", command=self._collapse_item_categories
        ).pack(side="left", padx=(2, 0))
        self.ttk.Button(
            toolbar, text="Expand", command=self._expand_item_categories
        ).pack(side="left", padx=(2, 0))
        self.ttk.Button(
            toolbar, text="Clear", command=self._clear_item_filters
        ).pack(side="left", padx=(2, 0))
        self.item_count_var = self.tk.StringVar(value="0 shown")
        self.ttk.Label(toolbar, textvariable=self.item_count_var).pack(side="right")

        # Row 2: View-only scope filters (Mod, Availability, Skip vanilla, Max)
        view_bar = self.ttk.Frame(frame)
        view_bar.pack(fill="x", pady=(0, 6))
        self.ttk.Label(view_bar, text="Mod").pack(side="left")
        self.mod_filter_combo = self.ttk.Combobox(
            view_bar,
            textvariable=self.mod_filter_var,
            state="readonly",
            width=26,
        )
        self.mod_filter_combo.pack(side="left", padx=(6, 10))
        self.mod_filter_combo.bind(
            "<<ComboboxSelected>>",
            lambda _event: self._on_mod_filter_selected(),
        )
        self.ttk.Label(view_bar, text="Availability").pack(side="left")
        self.availability_combo = self.ttk.Combobox(
            view_bar,
            textvariable=self.availability_var,
            values=(
                "Obtainable only",
                "All items",
                "Uncertain only",
                "Excluded only",
                "Changed only",
                "Blacklisted only",
                "Whitelisted only",
                "Overridden only",
            ),
            state="readonly",
            width=16,
        )
        self.availability_combo.pack(side="left", padx=(6, 10))
        self.availability_combo.bind(
            "<<ComboboxSelected>>",
            lambda _event: self._apply_view_filters(),
        )
        self.ttk.Checkbutton(
            view_bar, text="Skip vanilla", variable=self.no_base_var
        ).pack(side="left", padx=(0, 10))
        self.ttk.Label(view_bar, text="Max shown").pack(side="left")
        self.ttk.Entry(view_bar, textvariable=self.max_items_var, width=7).pack(
            side="left", padx=(6, 12)
        )
        self.ttk.Label(
            view_bar,
            text="Right-click row for Active Policy rules · Red=blacklist · Green=whitelist · Amber=override",
        ).pack(side="right")
        self.item_category_nodes: dict[str, str] = {}
        self.item_row_by_iid: dict[str, dict[str, Any]] = {}
        self.item_iid_by_full_type: dict[str, str] = {}
        self.item_row_number_by_full_type: dict[str, int] = {}
        self.item_columns = list(_ITEM_COLUMN_SPECS)
        self.item_column_order, visible_columns = self._load_item_column_layout()
        self.item_column_vars = {
            name: self.tk.BooleanVar(value=name in visible_columns)
            for name in _ITEM_COLUMN_NAMES
        }
        self.item_tree = self._tree(
            frame, self.item_columns, hierarchical=True
        )
        self._apply_item_column_layout(save=False)
        # Alternating row colors (zebra striping) keep long expanded lists
        # readable without hiding the hierarchy in repeated columns.
        self.item_tree.tag_configure("item-even", background="#ffffff")
        self.item_tree.tag_configure("item-odd", background="#f0f0f0")
        self.item_tree.tag_configure("item-blacklisted", foreground="#b42318")
        self.item_tree.tag_configure("item-whitelisted", foreground="#087f5b")
        self.item_tree.tag_configure("item-overridden", foreground="#8a5a00")
        self.item_tree.tag_configure("item-approved", foreground="#1b5e20")
        self.item_tree.tag_configure("item-flagged", foreground="#9c27b0")
        self.item_tree.bind(
            "<<TreeviewSelect>>", lambda _event: self._show_item_details()
        )
        self.item_tree.bind("<Button-3>", self._show_item_context_menu)
        self.item_tree.bind("<Key-a>", lambda _e: self._triage_selected("approved", advance=True))
        self.item_tree.bind("<Key-m>", lambda _e: self._triage_selected("mistagged", advance=False))
        self.item_tree.bind("<Key-h>", lambda _e: self._triage_selected("overpriced", advance=False))
        self.item_tree.bind("<Key-l>", lambda _e: self._triage_selected("underpriced", advance=False))
        self.item_tree.bind("<Key-n>", lambda _e: self._select_next_unreviewed_item())
        self.item_tree.bind(
            "<ButtonPress-1>", self._begin_item_column_drag, add="+"
        )
        self.item_tree.bind(
            "<B1-Motion>", self._track_item_column_drag, add="+"
        )
        self.item_tree.bind(
            "<ButtonRelease-1>", self._finish_item_column_drag, add="+"
        )
        sim = self.ttk.LabelFrame(
            frame, text="Live Instance Simulator (Condition / Uses / Fluid / Food State)", padding=6
        )
        sim.pack(fill="x", pady=(6, 2))
        self.sim_cond_var = self.tk.IntVar(value=100)
        self.sim_uses_var = self.tk.IntVar(value=100)
        self.sim_fluid_var = self.tk.IntVar(value=100)
        self.sim_food_var = self.tk.StringVar(value="fresh")
        self.sim_result_var = self.tk.StringVar(
            value="Select an item above to simulate condition, uses, fluid fill, or food state."
        )
        self.ttk.Label(sim, text="Cond %").pack(side="left")
        self.ttk.Scale(
            sim, from_=5, to=100, orient="horizontal", length=85,
            variable=self.sim_cond_var,
            command=lambda _v: self._schedule_instance_sim(),
        ).pack(side="left", padx=(3, 2))
        self.ttk.Label(sim, textvariable=self.sim_cond_var, width=3).pack(side="left")
        self.ttk.Label(sim, text="Uses %").pack(side="left", padx=(8, 0))
        self.ttk.Scale(
            sim, from_=5, to=100, orient="horizontal", length=85,
            variable=self.sim_uses_var,
            command=lambda _v: self._schedule_instance_sim(),
        ).pack(side="left", padx=(3, 2))
        self.ttk.Label(sim, textvariable=self.sim_uses_var, width=3).pack(side="left")
        self.ttk.Label(sim, text="Fluid %").pack(side="left", padx=(8, 0))
        self.ttk.Scale(
            sim, from_=0, to=100, orient="horizontal", length=85,
            variable=self.sim_fluid_var,
            command=lambda _v: self._schedule_instance_sim(),
        ).pack(side="left", padx=(3, 2))
        self.ttk.Label(sim, textvariable=self.sim_fluid_var, width=3).pack(side="left")
        self.ttk.Label(sim, text="Food").pack(side="left", padx=(8, 3))
        sim_food_combo = self.ttk.Combobox(
            sim, textvariable=self.sim_food_var,
            values=("fresh", "opened", "stale", "rotten"),
            state="readonly", width=8,
        )
        sim_food_combo.pack(side="left")
        sim_food_combo.bind("<<ComboboxSelected>>", lambda _e: self._schedule_instance_sim())
        self.ttk.Button(
            sim, text="Policy Studio", command=self._send_selected_item_to_policy_studio
        ).pack(side="right", padx=(6, 0))
        self.ttk.Label(sim, textvariable=self.sim_result_var).pack(side="left", padx=(8, 0))

        # 1-by-1 Dataset Review Ledger triage bar (fits cleanly inside 960px min width)
        triage = self.ttk.Frame(frame)
        triage.pack(fill="x", pady=(4, 4))
        self.ttk.Label(triage, text="Triage:").pack(side="left", padx=(0, 4))
        self.ttk.Button(
            triage, text="✓ Approve", command=lambda: self._triage_selected("approved", advance=True)
        ).pack(side="left", padx=2)
        self.ttk.Button(
            triage, text="⚑ Mistagged", command=lambda: self._triage_selected("mistagged", advance=False)
        ).pack(side="left", padx=2)
        self.ttk.Button(
            triage, text="↑ High", command=lambda: self._triage_selected("overpriced", advance=False)
        ).pack(side="left", padx=2)
        self.ttk.Button(
            triage, text="↓ Low", command=lambda: self._triage_selected("underpriced", advance=False)
        ).pack(side="left", padx=2)
        self.ttk.Button(
            triage, text="Note…", command=self._edit_selected_triage_note
        ).pack(side="left", padx=2)
        self.ttk.Button(
            triage, text="Clear", command=self._clear_selected_triage
        ).pack(side="left", padx=2)
        self.ttk.Button(
            triage, text="Next Unreviewed", command=self._select_next_unreviewed_item
        ).pack(side="left", padx=(6, 2))
        self.ttk.Button(
            triage, text="Export Flagged…", command=self._export_flagged_triage_report
        ).pack(side="left", padx=2)
        self.triage_progress_var = self.tk.StringVar(value="Reviewed: 0/0")
        self.ttk.Label(
            triage, textvariable=self.triage_progress_var
        ).pack(side="right")

        # 2-Tab Bottom Inspector: Human-readable Price-Math Breakdown + Raw Runtime JSON
        self.item_inspector_notebook = self.ttk.Notebook(frame)
        self.item_inspector_notebook.pack(fill="both", expand=False, pady=(2, 0))

        breakdown_tab = self.ttk.Frame(self.item_inspector_notebook, padding=2)
        self.item_inspector_notebook.add(breakdown_tab, text="Price-Math Breakdown")
        self.item_breakdown = self.scrolledtext.ScrolledText(
            breakdown_tab, height=8, wrap="word", state="disabled"
        )
        self.item_breakdown.pack(fill="both", expand=True)

        raw_tab = self.ttk.Frame(self.item_inspector_notebook, padding=2)
        self.item_inspector_notebook.add(raw_tab, text="Raw Runtime Evidence (JSON)")
        self.item_detail = self.scrolledtext.ScrolledText(
            raw_tab, height=8, wrap="none", state="disabled"
        )
        self.item_detail.pack(fill="both", expand=True)

    def _clear_item_filters(self) -> None:
        self.item_search_var.set("")
        self.item_review_var.set("All")
        if hasattr(self, "hide_approved_var"):
            self.hide_approved_var.set(False)
        self._refresh_item_tree()

    def _collapse_item_categories(self) -> None:
        for item_id in self.item_category_nodes.values():
            self._set_item_group_open(item_id, False)

    def _expand_item_categories(self) -> None:
        for item_id in self.item_category_nodes.values():
            self._set_item_group_open(item_id, True)

    def _expand_food_category(self) -> None:
        item_id = self.item_category_nodes.get("Food")
        if item_id is None:
            self.status_var.set(
                "Food category is not present in the current filtered results."
            )
            return
        self._set_item_group_open(item_id, True)
        self.item_tree.see(item_id)

    def _set_item_group_open(self, item_id: str, is_open: bool) -> None:
        self.item_tree.item(item_id, open=is_open)
        for child_id in self.item_tree.get_children(item_id):
            if self.item_tree.get_children(child_id):
                self._set_item_group_open(child_id, is_open)

    def _load_item_column_layout(self) -> tuple[list[str], set[str]]:
        """Load a validated order/visibility pair, retaining safe defaults."""

        preferences = getattr(self, "preferences", {})
        saved = (
            preferences.get("itemColumns")
            if isinstance(preferences, dict) else {}
        )
        saved = saved if isinstance(saved, dict) else {}
        order = [
            name for name in saved.get("order", [])
            if name in _ITEM_COLUMN_NAMES
        ]
        order.extend(name for name in _ITEM_COLUMN_NAMES if name not in order)
        visible = {
            name for name in saved.get("visible", [])
            if name in _ITEM_COLUMN_NAMES
        }
        if not visible:
            visible = set(_ITEM_COLUMN_NAMES)
        return order, visible

    def _item_column_preferences(self) -> dict[str, list[str]]:
        visible = [
            name for name in self.item_column_order
            if self.item_column_vars[name].get()
        ]
        return {"order": list(self.item_column_order), "visible": visible}

    def _apply_item_column_layout(self, save: bool = True) -> None:
        if not hasattr(self, "item_tree"):
            return
        visible = [
            name for name in self.item_column_order
            if self.item_column_vars[name].get()
        ]
        # Keep at least one data column available so the tree never collapses
        # into a hierarchy with no useful detail columns.
        if not visible:
            first = self.item_column_order[0]
            self.item_column_vars[first].set(True)
            visible = [first]
        self.item_tree.configure(displaycolumns=tuple(visible))
        if save and hasattr(self, "_queue_save_preferences"):
            self._queue_save_preferences()

    def _toggle_item_column(self, name: str) -> None:
        if name not in self.item_column_vars:
            return
        self._apply_item_column_layout()
        visible = [
            key for key in self.item_column_order
            if self.item_column_vars[key].get()
        ]
        self.status_var.set(
            f"Item columns: {len(visible)} shown / {len(_ITEM_COLUMN_NAMES)} available."
        )
    def _item_column_at_event(self, event: Any) -> str | None:
        identifier = self.item_tree.identify_column(event.x)
        if identifier == "#0":
            return None
        if identifier in _ITEM_COLUMN_NAMES:
            return identifier
        if not str(identifier).startswith("#"):
            return None
        try:
            displayed_index = int(str(identifier)[1:]) - 1
        except ValueError:
            return None
        displayed = tuple(self.item_tree["displaycolumns"])
        if 0 <= displayed_index < len(displayed):
            return str(displayed[displayed_index])
        return None

    def _show_item_column_menu(self, event: Any) -> str:
        menu = self.tk.Menu(self.root, tearoff=False)
        menu.add_command(
            label="item / category (always visible)", state="disabled"
        )
        menu.add_separator()
        for name in self.item_column_order:
            menu.add_checkbutton(
                label=name,
                variable=self.item_column_vars[name],
                command=lambda column=name: self._toggle_item_column(column),
            )
        menu.add_separator()
        menu.add_command(
            label="Reset item columns",
            command=self._reset_item_column_layout,
        )
        menu.add_command(
            label="Drag headings to reorder",
            state="disabled",
        )
        menu.tk_popup(event.x_root, event.y_root)
        menu.grab_release()
        return "break"

    def _reset_item_column_layout(self) -> None:
        self.item_column_order = list(_ITEM_COLUMN_NAMES)
        for name in _ITEM_COLUMN_NAMES:
            self.item_column_vars[name].set(True)
        self._apply_item_column_layout()
        self.status_var.set("Item columns reset to the default layout.")

    def _begin_item_column_drag(self, event: Any) -> str | None:
        if self.item_tree.identify_region(event.x, event.y) != "heading":
            self._item_drag_source = None
            return None
        self._item_drag_source = self._item_column_at_event(event)
        self._item_drag_start_x = event.x
        return "break"

    def _track_item_column_drag(self, event: Any) -> None:
        source = getattr(self, "_item_drag_source", None)
        if source and abs(
            event.x - getattr(self, "_item_drag_start_x", event.x)
        ) > 4:
            self.status_var.set(
                f"Move {source} before the column under the pointer…"
            )

    def _finish_item_column_drag(self, event: Any) -> str | None:
        source = getattr(self, "_item_drag_source", None)
        self._item_drag_source = None
        if (
            not source
            or self.item_tree.identify_region(event.x, event.y) != "heading"
        ):
            return None
        target = self._item_column_at_event(event)
        if target and target != source:
            order = [name for name in self.item_column_order if name != source]
            order.insert(order.index(target), source)
            self.item_column_order = order
            self._apply_item_column_layout()
            self.status_var.set(
                f"Item columns reordered: {source} is before {target}."
            )
        return "break"

    def _item_rule_state(self, item_id: str) -> dict[str, Any]:
        indexed = getattr(self, "item_rule_state_by_id", {})
        state = indexed.get(item_id)
        if not isinstance(state, dict):
            return {"membership": None, "override": {}}
        return {
            "membership": state.get("membership"),
            "override": dict(state.get("override") or {}),
        }

    @staticmethod
    def _has_item_override(state: dict[str, Any]) -> bool:
        return bool(state.get("override"))

    @staticmethod
    def _item_rule_label(state: dict[str, Any]) -> str:
        labels = []
        membership = state.get("membership")
        if membership:
            labels.append({
                "blacklist": "Blacklisted",
                "whitelist": "Whitelisted",
            }.get(membership, membership.title()))
        override = state.get("override") or {}
        field_labels = {
            "price": "price",
            "tags": "tags",
            "addTags": "+tags",
            "removeTags": "-tags",
            "stock": "stock",
            "stockMin": "stock min",
            "stockMax": "stock max",
            "add": "+price",
            "mult": "price mult",
            "minPrice": "price floor",
            "min": "price floor",
        }
        labels.extend(
            field_labels.get(key, key)
            for key in sorted(override)
        )
        return ", ".join(labels)

    @staticmethod
    def _item_rule_prefix(state: dict[str, Any]) -> str:
        labels = []
        membership = state.get("membership")
        if membership:
            membership_label = {
                "blacklist": "Blacklisted",
                "whitelist": "Whitelisted",
            }.get(membership, membership.title())
            labels.append(f"({membership_label})")
        if state.get("override"):
            labels.append("(Overridden)")
        return " ".join(labels)

    def _item_display_values(
        self, row: dict[str, Any], status: str, reason: str,
    ) -> tuple[Any, ...]:
        item_id = str(row.get("fullType") or "")
        state = self._item_rule_state(item_id)
        override = state.get("override") or {}
        price = override.get("price", row.get("price", ""))
        stock = override.get("stock")
        if not isinstance(stock, dict):
            stock = row.get("stock") if isinstance(row.get("stock"), dict) else {}
        else:
            stock = dict(stock)
        if "stockMin" in override:
            stock["min"] = override["stockMin"]
        if "stockMax" in override:
            stock["max"] = override["stockMax"]
        stock_min = stock.get("min", "")
        stock_max = stock.get("max", "")
        stock_label = (
            f"{stock_min}–{stock_max}"
            if stock_min != "" or stock_max != ""
            else ""
        )
        item_metadata = metadata_label(row)
        exact_tags = override.get("tags")
        if isinstance(exact_tags, list):
            override_tags = ", ".join(str(tag) for tag in exact_tags)
            item_metadata = (
                f"{item_metadata} · " if item_metadata else ""
            ) + f"Tags={override_tags}"
        delta_price = row.get("deltaPrice")
        delta_pct = row.get("deltaPercent")
        if row.get("policyBlocked"):
            delta_label = "[BLOCKED]"
        elif isinstance(delta_price, (int, float)) and delta_price != 0:
            sign = "+" if delta_price > 0 else ""
            pct_text = (
                f" ({delta_pct:+.1f}%)"
                if isinstance(delta_pct, (int, float)) else ""
            )
            delta_label = f"{sign}{int(delta_price)}{pct_text}"
        else:
            delta_label = "—"
        from .review_ledger import verdict_badge
        ledger_entries = (getattr(self, "review_ledger", None) or {}).get("entries") or {}
        triage_label = verdict_badge(ledger_entries.get(item_id))
        return (
            price,
            delta_label,
            triage_label,
            str((row.get("availability") or {}).get("status") or "uncertain"),
            status,
            self._item_rule_label(state),
            item_metadata,
            stock_label,
            reason,
            row.get("detector", ""),
            row.get("resolver", ""),
            row.get("yieldResolver", ""),
            row.get("confidence", ""),
            row.get("workshopMod", ""),
            row.get("description", ""),
        )

    def _schedule_instance_sim(self) -> None:
        prev = getattr(self, "_sim_after_id", None)
        if prev is not None:
            try:
                self.root.after_cancel(prev)
            except (RuntimeError, self.tk.TclError):
                pass
        self._sim_after_id = self.root.after(35, self._refresh_instance_sim)

    def _refresh_instance_sim(self) -> None:
        self._sim_after_id = None
        if not hasattr(self, "sim_result_var"):
            return
        selection = self.item_tree.selection() if hasattr(self, "item_tree") else ()
        row = self.item_row_by_iid.get(selection[0]) if selection else None
        if row is None:
            self.sim_result_var.set(
                "Select an item above to simulate condition, uses, or food state."
            )
            return
        try:
            from .bridge import find_lua
            from .policy_bridge import simulate_instance
            lua = find_lua(getattr(self.args, "lua", None))
            cond = max(5, min(100, int(round(float(self.sim_cond_var.get())))))
            uses = max(5, min(100, int(round(float(self.sim_uses_var.get())))))
            fluid = max(0, min(100, int(round(float(self.sim_fluid_var.get())))))
            self.sim_cond_var.set(cond)
            self.sim_uses_var.set(uses)
            self.sim_fluid_var.set(fluid)
            food_state = str(self.sim_food_var.get() or "fresh")
            loaded_rec = getattr(self, "loaded_save_record", None)
            active_seed = str(getattr(loaded_rec, "world_seed", "") or "") if loaded_rec is not None else ""
            sim = simulate_instance(
                lua,
                row,
                policy=getattr(self, "active_policy", None),
                condition_ratio=cond / 100.0,
                uses_ratio=uses / 100.0,
                fluid_ratio=fluid / 100.0,
                food_state=food_state,
                sandbox_options=dict(getattr(self, "sandbox_overrides", {}) or {}),
                world_gen_seed=active_seed,
            )
            tag = " [BLOCKED]" if sim.get("blocked") else ""
            fluid_note = (
                f" · Fluid {fluid}%"
                if sim.get("hasFluid") else ""
            )
            cond_max = int(sim.get("conditionMax") or 100)
            cur_cond = int(sim.get("currentCondition") or cond_max)
            self.sim_result_var.set(
                f"Catalog: ${sim.get('catalogPrice', 0):,} -> "
                f"Sim: ${sim.get('instancePrice', 0):,} "
                f"(Cond {cur_cond}/{cond_max}{fluid_note}, Wear {sim.get('conditionImpactPercent', 100)}%){tag}"
            )
        except Exception as error:
            self.sim_result_var.set(f"Simulator error: {error}")

    def _send_selected_item_to_policy_studio(self) -> None:
        selection = self.item_tree.selection() if hasattr(self, "item_tree") else ()
        row = self.item_row_by_iid.get(selection[0]) if selection else None
        if row is None:
            self.messagebox.showinfo("Policy Studio", "Select an item row first.")
            return
        if hasattr(self, "focus_policy_item"):
            self.focus_policy_item(str(row.get("fullType") or ""))

    def _item_tree_tags(self, row: dict[str, Any], row_number: int) -> tuple[str, ...]:
        item_id = str(row.get("fullType") or "")
        state = self._item_rule_state(item_id)
        tags = ["item-even" if row_number % 2 == 0 else "item-odd"]
        if state.get("membership") == "blacklist":
            tags.append("item-blacklisted")
        elif state.get("membership") == "whitelist":
            tags.append("item-whitelisted")
        elif self._has_item_override(state):
            tags.append("item-overridden")
        else:
            ledger_entries = (getattr(self, "review_ledger", None) or {}).get("entries") or {}
            entry = ledger_entries.get(item_id)
            if isinstance(entry, dict):
                if entry.get("verdict") == "approved":
                    tags.append("item-approved")
                elif entry.get("verdict"):
                    tags.append("item-flagged")
        return tuple(tags)

    def _update_triage_progress_label(self) -> None:
        if not hasattr(self, "triage_progress_var"):
            return
        from .review_ledger import review_progress
        prog = review_progress(self.rows, getattr(self, "review_ledger", {}) or {})
        self.triage_progress_var.set(
            f"Reviewed {prog['reviewed']:,}/{prog['total']:,} "
            f"({prog['percentReviewed']:.0f}% · {prog['approved']:,} ✓ · {prog['flagged']:,} ⚑)"
        )

    def _triage_selected(self, verdict: str, *, advance: bool = False) -> None:
        selection = self.item_tree.selection() if hasattr(self, "item_tree") else ()
        row = self.item_row_by_iid.get(selection[0]) if selection else None
        if row is None:
            self.status_var.set("Select a leaf item row to record a triage verdict.")
            return
        from .review_ledger import save_review_ledger, set_review_verdict
        ledger = getattr(self, "review_ledger", None)
        if not isinstance(ledger, dict):
            ledger = {"entries": {}}
            self.review_ledger = ledger
        ft = str(row.get("fullType") or "")
        set_review_verdict(ledger, row, verdict)
        save_review_ledger(ledger, getattr(self, "review_ledger_path", None))
        self._update_triage_progress_label()

        hide_approved = bool(getattr(self, "hide_approved_var", None) and self.hide_approved_var.get())
        rf = self.item_review_var.get().casefold()
        if (hide_approved and verdict == "approved") or rf in {"unreviewed", "flagged", "approved"}:
            self._refresh_item_tree()
            if advance:
                self._select_next_unreviewed_item()
        else:
            self._refresh_item_tree_row(ft)
            if advance:
                self._select_next_unreviewed_item(after_full_type=ft)
        self.status_var.set(f"Marked {ft} as {verdict} in dataset review ledger.")

    def _edit_selected_triage_note(self) -> None:
        selection = self.item_tree.selection() if hasattr(self, "item_tree") else ()
        row = self.item_row_by_iid.get(selection[0]) if selection else None
        if row is None:
            self.messagebox.showinfo("Review Note", "Select an item row first.")
            return
        from .review_ledger import save_review_ledger, set_review_verdict
        ft = str(row.get("fullType") or "")
        entries = (getattr(self, "review_ledger", None) or {}).get("entries") or {}
        existing = entries.get(ft) if isinstance(entries.get(ft), dict) else {}
        note = self.simpledialog.askstring(
            "Dataset Review Note",
            f"Note for {ft} (rule/tag/price observation):",
            initialvalue=str(existing.get("note") or ""),
            parent=self.root,
        )
        if note is None:
            return
        verdict = str(existing.get("verdict") or "needs_rule")
        set_review_verdict(self.review_ledger, row, verdict, note=note)
        save_review_ledger(self.review_ledger, getattr(self, "review_ledger_path", None))
        self._refresh_item_tree_row(ft)
        self._update_triage_progress_label()
        self.status_var.set(f"Saved review note for {ft}.")

    def _clear_selected_triage(self) -> None:
        selection = self.item_tree.selection() if hasattr(self, "item_tree") else ()
        row = self.item_row_by_iid.get(selection[0]) if selection else None
        if row is None:
            return
        from .review_ledger import clear_review_verdict, save_review_ledger
        ft = str(row.get("fullType") or "")
        if clear_review_verdict(self.review_ledger, ft):
            save_review_ledger(self.review_ledger, getattr(self, "review_ledger_path", None))
            self._refresh_item_tree_row(ft)
            self._update_triage_progress_label()
            self.status_var.set(f"Cleared review verdict for {ft}.")

    def _select_next_unreviewed_item(self, *, after_full_type: str | None = None) -> None:
        if not hasattr(self, "item_tree") or not self.item_iid_by_full_type:
            return
        entries = (getattr(self, "review_ledger", None) or {}).get("entries") or {}
        ordered_fts = list(self.item_iid_by_full_type.keys())
        start_idx = 0
        if after_full_type and after_full_type in self.item_iid_by_full_type:
            start_idx = ordered_fts.index(after_full_type) + 1
        elif self.item_tree.selection():
            cur_row = self.item_row_by_iid.get(self.item_tree.selection()[0])
            cur_ft = str(cur_row.get("fullType") or "") if cur_row else ""
            if cur_ft in self.item_iid_by_full_type:
                start_idx = ordered_fts.index(cur_ft) + 1

        candidates = ordered_fts[start_idx:] + ordered_fts[:start_idx]
        target_ft = next((ft for ft in candidates if ft not in entries), None)
        if target_ft is None:
            self.status_var.set("All visible items in this view have been reviewed!")
            return
        iid = self.item_iid_by_full_type[target_ft]
        parent = self.item_tree.parent(iid)
        while parent:
            self.item_tree.item(parent, open=True)
            parent = self.item_tree.parent(parent)
        self.item_tree.selection_set(iid)
        self.item_tree.focus(iid)
        self.item_tree.see(iid)
        self._show_item_details()

    def _export_flagged_triage_report(self) -> None:
        from pathlib import Path
        from .review_ledger import build_flagged_triage_report
        report = build_flagged_triage_report(
            self.master_rows or self.rows,
            getattr(self, "review_ledger", {}) or {},
        )
        if report["totalFlagged"] == 0:
            self.messagebox.showinfo(
                "Export Flagged Triage",
                "No items are flagged yet. Mark items as Mistagged / High / Low / Note first.",
            )
            return
        path = self.filedialog.asksaveasfilename(
            title="Export Grouped Flagged Dataset Triage Report",
            defaultextension=".json",
            initialfile="marketsense-flagged-triage.json",
            filetypes=[("JSON", "*.json"), ("All files", "*.*")],
        )
        if not path:
            return
        target = Path(path).expanduser().resolve()
        target.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        self.status_var.set(
            f"Exported {report['totalFlagged']} flagged items across "
            f"{report['groupCount']} rule cluster(s) to {target}."
        )

    def _refresh_item_tree(self) -> None:
        if not hasattr(self, "item_tree"):
            return
        self.item_tree.delete(*self.item_tree.get_children())
        self.item_category_nodes.clear()
        self.item_row_by_iid.clear()
        self.item_iid_by_full_type.clear()
        self.item_row_number_by_full_type.clear()
        query = self.item_search_var.get().strip().casefold()
        review_filter = self.item_review_var.get().casefold()
        hide_approved = bool(
            getattr(self, "hide_approved_var", None) and self.hide_approved_var.get()
        )
        ledger_entries = (getattr(self, "review_ledger", None) or {}).get("entries") or {}
        grouped: dict[
            str, dict[str, dict[str, list[tuple[dict[str, Any], str, str]]]]
        ] = {}
        for row in sorted(
            self.rows,
            key=lambda item: (
                float(item.get("price") or 0),
                str(item.get("fullType", "")),
            ),
            reverse=True,
        ):
            status, reason = review_row(row)
            ft_key = str(row.get("fullType") or "")
            ledger_entry = ledger_entries.get(ft_key)
            ledger_verdict = (
                str(ledger_entry.get("verdict") or "")
                if isinstance(ledger_entry, dict) else ""
            )
            if hide_approved and ledger_verdict == "approved":
                continue
            if review_filter == "unreviewed":
                if ledger_verdict:
                    continue
            elif review_filter == "flagged":
                if not ledger_verdict or ledger_verdict == "approved":
                    continue
            elif review_filter == "approved":
                if ledger_verdict != "approved":
                    continue
            elif review_filter != "all" and status.casefold() != review_filter:
                continue
            if query:
                rule_label = self._item_rule_label(
                    self._item_rule_state(ft_key)
                ).casefold()
                note_text = (
                    str(ledger_entry.get("note") or "").casefold()
                    if isinstance(ledger_entry, dict) else ""
                )
                if (
                    query not in searchable_text(row)
                    and query not in rule_label
                    and query not in ledger_verdict
                    and query not in note_text
                ):
                    continue
            hierarchy = (
                row.get("hierarchy")
                if isinstance(row.get("hierarchy"), dict)
                else {}
            )
            category = str(
                row.get("category") or hierarchy.get("root") or "Unclassified"
            )
            subcategory = str(
                row.get("subcategory")
                or hierarchy.get("subcategory")
                or "Unclassified"
            )
            primary = str(
                row.get("primary") or hierarchy.get("token") or "Unclassified"
            )
            grouped.setdefault(category, {}).setdefault(
                subcategory, {}
            ).setdefault(primary, []).append((row, status, reason))

        shown = sum(
            len(items)
            for subcategories in grouped.values()
            for primaries in subcategories.values()
            for items in primaries.values()
        )
        item_row_number = 0
        for category, subcategories in sorted(grouped.items()):
            category_count = sum(
                len(items)
                for primaries in subcategories.values()
                for items in primaries.values()
            )
            category_id = self.item_tree.insert(
                "",
                "end",
                text=f"{category} ({category_count:,})",
                open=False,
                values=(
                    "", "", "", "", f"{category_count:,} items",
                    "", "", "", "", "", "", "", "", "", "",
                ),
            )
            self.item_category_nodes[category] = category_id
            for subcategory, primaries in sorted(subcategories.items()):
                subcategory_count = sum(
                    len(items) for items in primaries.values()
                )
                subcategory_id = self.item_tree.insert(
                    category_id,
                    "end",
                    text=f"{subcategory} ({subcategory_count:,})",
                    open=False,
                    values=(
                        "", "", "", "", f"{subcategory_count:,} items",
                        "", "", "", "", "", "", "", "", "", "",
                    ),
                )
                for primary, primary_rows in sorted(primaries.items()):
                    primary_count = len(primary_rows)
                    primary_label = primary
                    first_hierarchy = primary_rows[0][0].get("hierarchy")
                    if (
                        isinstance(first_hierarchy, dict)
                        and first_hierarchy.get("leaf")
                    ):
                        leaf = str(first_hierarchy["leaf"])
                        if leaf != primary:
                            primary_label = f"{leaf} [{primary}]"
                    primary_id = self.item_tree.insert(
                        subcategory_id,
                        "end",
                        text=f"{primary_label} ({primary_count:,})",
                        open=False,
                        values=(
                            "", "", "", "", f"{primary_count:,} items",
                            "", "", "", "", "", "", "", "", "", "",
                        ),
                    )
                    for row, status, reason in primary_rows:
                        full_type = str(row.get("fullType") or "")
                        prefix = self._item_rule_prefix(
                            self._item_rule_state(full_type)
                        )
                        display_name = (
                            f"{prefix} {full_type}" if prefix else full_type
                        )
                        item_id = self.item_tree.insert(
                            primary_id,
                            "end",
                            text=display_name or "<unknown>",
                            values=self._item_display_values(row, status, reason),
                            tags=self._item_tree_tags(row, item_row_number),
                        )
                        self.item_row_by_iid[item_id] = row
                        self.item_iid_by_full_type[full_type] = item_id
                        self.item_row_number_by_full_type[full_type] = item_row_number
                        item_row_number += 1
        self.item_count_var.set(
            f"{shown:,} items in {len(grouped):,} categories / "
            f"{len(self.rows):,} listed"
        )
        self._update_triage_progress_label()
