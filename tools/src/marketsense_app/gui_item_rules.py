"""Runtime-rule state and item rule-editing behavior for the GUI."""

from __future__ import annotations

import json
from typing import Any

from .gui_filters import normalize_view_availability
from .lua_rules import (
    RUNTIME_RULES_PATH,
    RuntimeRuleError,
    load_rules,
    remove_all_item_rules,
    remove_item_override,
    save_rules,
    set_item_override,
    set_membership_rule,
)
from .review import review_row


class ItemRulesMixin:
    def _sync_runtime_rules(self, rules: dict[str, Any] | None = None) -> None:
        """Load exact rule state once so markers do not invoke the evaluator."""

        if rules is None:
            try:
                rules = load_rules()
            except RuntimeError as error:
                rules = {}
                if hasattr(self, "log"):
                    self._append_log(
                        f"Could not load runtime-rule markers: {error}"
                    )
        self.runtime_rules = rules
        indexed: dict[str, dict[str, Any]] = {}
        for item_id in rules.get("blacklist", []):
            indexed.setdefault(
                str(item_id), {"membership": "blacklist", "override": {}}
            )["membership"] = "blacklist"
        for item_id in rules.get("whitelist", []):
            state = indexed.setdefault(
                str(item_id), {"membership": None, "override": {}}
            )
            if state.get("membership") != "blacklist":
                state["membership"] = "whitelist"
        for entry in rules.get("overrides", []):
            if not isinstance(entry, dict) or not entry.get("id"):
                continue
            item_id = str(entry["id"])
            state = indexed.setdefault(
                item_id, {"membership": None, "override": {}}
            )
            state["override"] = {
                key: value for key, value in entry.items() if key != "id"
            }

        # Overlay Active Policy rules & overrides so every tree badge, color,
        # and availability filter reflects the live Economy Studio policy.
        policy = getattr(self, "active_policy", None)
        if isinstance(policy, dict):
            p_rules = policy.get("rules") or {}
            for item_id in p_rules.get("blacklist") or []:
                state = indexed.setdefault(
                    str(item_id), {"membership": None, "override": {}}
                )
                state["membership"] = "blacklist"
            for item_id in p_rules.get("whitelist") or []:
                state = indexed.setdefault(
                    str(item_id), {"membership": None, "override": {}}
                )
                state["membership"] = "whitelist"
            for item_id, override in (policy.get("items") or {}).items():
                if not isinstance(override, dict) or not override:
                    continue
                state = indexed.setdefault(
                    str(item_id), {"membership": None, "override": {}}
                )
                merged = dict(state.get("override") or {})
                merged.update(override)
                state["override"] = merged

        self.item_rule_state_by_id = indexed

    def _refresh_item_tree_row(self, item_id: str) -> None:
        """Update one visible leaf row after a rule edit."""

        iid = self.item_iid_by_full_type.get(item_id)
        if iid is None:
            return
        row = self.item_row_by_iid.get(iid)
        if row is None:
            return
        status, reason = review_row(row)
        state = self._item_rule_state(item_id)
        prefix = self._item_rule_prefix(state)
        label = f"{prefix} {item_id}" if prefix else item_id
        row_number = self.item_row_number_by_full_type.get(item_id, 0)
        self.item_tree.item(
            iid,
            text=label or "<unknown>",
            values=self._item_display_values(row, status, reason),
            tags=self._item_tree_tags(row, row_number),
        )
        if iid in self.item_tree.selection():
            self._show_item_details()

    def _show_item_details(self) -> None:
        selection = self.item_tree.selection()
        row = self.item_row_by_iid.get(selection[0]) if selection else None
        if row is None:
            breakdown = (
                "Select an item row (the deepest level) to inspect its price-math "
                "breakdown, taxonomy, and active policy offsets.\n\n"
                "Hotkeys when item list is focused:  [a] Approve & Next  ·  "
                "[m] Mistagged  ·  [h] Overpriced  ·  [l] Underpriced  ·  [n] Next Unreviewed"
            )
            detail = (
                "Select an item row (the deepest level) to inspect its runtime "
                "evidence."
            )
        else:
            from .review_ledger import format_price_math_breakdown

            status, reason = review_row(row)
            detail_data = dict(row)
            detail_data["review"] = {"status": status, "reason": reason}
            item_id = str(row.get("fullType") or "")
            state = self._item_rule_state(item_id)
            override = state.get("override") or {}
            ledger_entries = (getattr(self, "review_ledger", None) or {}).get("entries") or {}
            ledger_entry = ledger_entries.get(item_id)
            detail_data["runtimeRules"] = {
                "membership": state.get("membership"),
                "override": override,
            }
            detail_data["reviewLedger"] = ledger_entry or {}
            detail_data["guiDisplay"] = {
                "price": override.get("price", row.get("price", "")),
                "tags": override.get("tags", row.get("tags", [])),
                "stock": override.get(
                    "stock", row.get("stock") if isinstance(row.get("stock"), dict) else {}
                ),
            }
            breakdown = format_price_math_breakdown(
                row,
                active_policy=getattr(self, "active_policy", None),
                rule_state=state,
                ledger_entry=ledger_entry,
            )
            detail = json.dumps(detail_data, indent=2, sort_keys=True)
        if hasattr(self, "item_breakdown"):
            self.item_breakdown.configure(state="normal")
            self.item_breakdown.delete("1.0", "end")
            self.item_breakdown.insert("end", breakdown)
            self.item_breakdown.configure(state="disabled")
        self.item_detail.configure(state="normal")
        self.item_detail.delete("1.0", "end")
        self.item_detail.insert("end", detail)
        self.item_detail.configure(state="disabled")
        if hasattr(self, "_refresh_instance_sim"):
            self._refresh_instance_sim()

    def _show_item_context_menu(self, event: Any) -> str:
        """Open the MarketSense rule editor for a leaf item row."""

        if self.item_tree.identify_region(event.x, event.y) == "heading":
            return self._show_item_column_menu(event)

        item_iid = self.item_tree.identify_row(event.y)
        row = self.item_row_by_iid.get(item_iid)
        if row is None:
            return "break"
        if self.busy:
            self.status_var.set("Finish the current scan before editing runtime rules.")
            return "break"

        self.item_tree.selection_set(item_iid)
        self.item_tree.focus(item_iid)
        item_id = str(row.get("fullType") or "").strip()
        if not item_id:
            return "break"

        menu = self.tk.Menu(self.root, tearoff=False)
        menu.add_command(
            label="Blacklist in Active Policy",
            command=lambda: self._policy_ctx_membership(item_id, "blacklist"),
        )
        menu.add_command(
            label="Whitelist in Active Policy",
            command=lambda: self._policy_ctx_membership(item_id, "whitelist"),
        )
        menu.add_command(
            label="Clear Policy Blacklist / Whitelist",
            command=lambda: self._policy_ctx_membership(item_id, None),
        )
        menu.add_separator()
        menu.add_command(
            label="Set Exact Price in Active Policy…",
            command=lambda: self._policy_ctx_price(item_id, row),
        )
        menu.add_command(
            label="Set Stock Range in Active Policy…",
            command=lambda: self._policy_ctx_stock(item_id, row),
        )
        menu.add_command(
            label="Remove Policy Item Override",
            command=lambda: self._policy_ctx_clear_override(item_id),
        )
        menu.add_command(
            label="Open in Policy Studio…",
            command=lambda: self.focus_policy_item(item_id),
        )
        menu.add_separator()
        shipped_menu = self.tk.Menu(menu, tearoff=False)
        shipped_menu.add_command(
            label="Promote Policy Override to Shipped Defaults",
            command=lambda: self._promote_policy_item_to_shipped(item_id),
        )
        shipped_menu.add_command(
            label="Blacklist in Shipped Defaults (MS_RuntimeRules_Data.lua)",
            command=lambda: self._edit_item_membership(item_id, "blacklist"),
        )
        shipped_menu.add_command(
            label="Set Shipped Exact Tags…",
            command=lambda: self._edit_item_tags(item_id, row),
        )
        shipped_menu.add_command(
            label="Clear All Shipped Rules for Item",
            command=lambda: self._clear_item_rules(item_id),
        )
        shipped_menu.add_separator()
        shipped_menu.add_command(
            label=f"Show path: {RUNTIME_RULES_PATH.name}",
            command=lambda: self._show_rule_file_location(),
        )
        menu.add_cascade(
            label="Shipped Mod Defaults (Developer)",
            menu=shipped_menu,
        )
        menu.tk_popup(event.x_root, event.y_root)
        menu.grab_release()
        return "break"

    def _apply_policy_ctx_change(self, item_id: str, action: str) -> None:
        self._sync_runtime_rules(getattr(self, "runtime_rules", None))
        if hasattr(self, "_refresh_policy_studio_ui"):
            self._refresh_policy_studio_ui()
        if hasattr(self, "apply_policy_reprice") and getattr(self, "master_rows", None):
            self.apply_policy_reprice()
        self.status_var.set(
            f"{action} updated in Active Policy for {item_id} (shipped mod files untouched)."
        )

    def _policy_ctx_membership(self, item_id: str, membership: str | None) -> None:
        rules = self.active_policy.setdefault(
            "rules",
            {"blacklist": [], "blacklistPatterns": [], "whitelist": [], "whitelistPatterns": []},
        )
        bl = [x for x in (rules.get("blacklist") or []) if x != item_id]
        wl = [x for x in (rules.get("whitelist") or []) if x != item_id]
        if membership == "blacklist":
            bl.append(item_id)
        elif membership == "whitelist":
            wl.append(item_id)
        rules["blacklist"] = bl
        rules["whitelist"] = wl
        label = {
            "blacklist": "Blacklist",
            "whitelist": "Whitelist",
            None: "Blacklist/Whitelist cleared",
        }[membership]
        self._apply_policy_ctx_change(item_id, label)

    def _policy_ctx_price(self, item_id: str, row: dict[str, Any]) -> None:
        existing = (self.active_policy.get("items") or {}).get(item_id) or {}
        current = existing.get("price", row.get("price"))
        try:
            current_value = int(float(current)) if current not in (None, "") else 0
        except (TypeError, ValueError):
            current_value = 0
        value = self.simpledialog.askinteger(
            "Active Policy — Exact Price",
            f"Exact price override for {item_id} in Active Policy:",
            initialvalue=max(1, current_value),
            minvalue=1,
            parent=self.root,
        )
        if value is None:
            return
        entry = dict(existing)
        entry["price"] = value
        self.active_policy.setdefault("items", {})[item_id] = entry
        self._apply_policy_ctx_change(item_id, f"Exact price (${value})")

    def _policy_ctx_stock(self, item_id: str, row: dict[str, Any]) -> None:
        existing = (self.active_policy.get("items") or {}).get(item_id) or {}
        row_stock = row.get("stock") if isinstance(row.get("stock"), dict) else {}
        current_min = int(existing.get("stockMin", row_stock.get("min", 0)) or 0)
        current_max = int(existing.get("stockMax", row_stock.get("max", 1)) or 1)
        minimum = self.simpledialog.askinteger(
            "Active Policy — Stock Minimum",
            f"Minimum stock for {item_id} in Active Policy:",
            initialvalue=max(0, current_min),
            minvalue=0,
            parent=self.root,
        )
        if minimum is None:
            return
        maximum = self.simpledialog.askinteger(
            "Active Policy — Stock Maximum",
            f"Maximum stock for {item_id} in Active Policy:",
            initialvalue=max(minimum, current_max),
            minvalue=minimum,
            parent=self.root,
        )
        if maximum is None:
            return
        entry = dict(existing)
        entry["stockMin"] = minimum
        entry["stockMax"] = maximum
        self.active_policy.setdefault("items", {})[item_id] = entry
        self._apply_policy_ctx_change(item_id, f"Stock range ({minimum}–{maximum})")

    def _policy_ctx_clear_override(self, item_id: str) -> None:
        items = self.active_policy.get("items") or {}
        if item_id not in items:
            self.status_var.set(f"No Active Policy override exists for {item_id}.")
            return
        del items[item_id]
        self._apply_policy_ctx_change(item_id, "Item override removed")

    def _promote_policy_item_to_shipped(self, item_id: str) -> None:
        policy_item = (self.active_policy.get("items") or {}).get(item_id)
        p_rules = self.active_policy.get("rules") or {}
        in_bl = item_id in (p_rules.get("blacklist") or [])
        in_wl = item_id in (p_rules.get("whitelist") or [])
        if not policy_item and not in_bl and not in_wl:
            self.messagebox.showinfo(
                "Promote to Shipped Defaults",
                f"No Active Policy rules exist for {item_id} to promote.",
            )
            return
        if not self.messagebox.askyesno(
            "Promote to Shipped Defaults",
            f"Write Active Policy rules for {item_id} into tracked mod file "
            f"{RUNTIME_RULES_PATH.name}?",
        ):
            return
        rules = self._load_rules_for_edit()
        if rules is None:
            return
        if in_bl:
            set_membership_rule(rules, item_id, "blacklist")
        elif in_wl:
            set_membership_rule(rules, item_id, "whitelist")
        if isinstance(policy_item, dict):
            kwargs: dict[str, Any] = {}
            if policy_item.get("price") is not None:
                kwargs["price"] = policy_item["price"]
            if policy_item.get("stockMin") is not None or policy_item.get("stockMax") is not None:
                kwargs["stock"] = {
                    "min": int(policy_item.get("stockMin", 0) or 0),
                    "max": int(policy_item.get("stockMax", policy_item.get("stockMin", 1)) or 1),
                }
            if kwargs:
                set_item_override(rules, item_id, **kwargs)
        self._save_rules_after_edit(rules, item_id, "Promoted policy rules to shipped defaults")

    def _show_rule_file_location(self) -> None:
        self.status_var.set(f"MarketSense runtime rules: {RUNTIME_RULES_PATH}")
        self._append_log(
            f"Runtime-rule file: {RUNTIME_RULES_PATH}\n"
            "GUI edits are written as standalone MarketSense Lua data."
        )

    def _load_rules_for_edit(self) -> dict[str, Any] | None:
        try:
            return load_rules()
        except RuntimeError as error:
            self.messagebox.showerror("Read MarketSense runtime rules", str(error))
            return None

    def _save_rules_after_edit(
        self,
        rules: dict[str, Any],
        item_id: str,
        action: str,
    ) -> None:
        try:
            path = save_rules(rules)
        except (OSError, RuntimeRuleError) as error:
            self.messagebox.showerror("Save MarketSense runtime rules", str(error))
            return
        self._sync_runtime_rules(rules)
        selected_view = normalize_view_availability(
            self.availability_var.get()
            if hasattr(self, "availability_var") else "all"
        )
        if (
            selected_view in {"changed", "blacklisted", "whitelisted", "overridden"}
            and hasattr(self, "_apply_view_filters")
        ):
            # A rule-state view may need to add/remove the edited row.  This
            # is still only an in-memory GUI rebuild; it never invokes Lua or
            # Workshop discovery.
            self._apply_view_filters()
        else:
            self._refresh_item_tree_row(item_id)
            self._refresh_availability_overview()
        self.status_var.set(
            f"{action} saved; GUI updated locally. "
            "The game will consume the rule on its next runtime load."
        )
        self._append_log(
            json.dumps(
                {
                    "event": "runtime_rule_saved",
                    "action": action,
                    "item": item_id,
                    "path": str(path),
                    "note": "local row updated; no catalog rescan was started",
                },
                indent=2,
            )
        )

    def _edit_item_membership(
        self, item_id: str, membership: str | None
    ) -> None:
        rules = self._load_rules_for_edit()
        if rules is None:
            return
        set_membership_rule(rules, item_id, membership)
        action = {
            "blacklist": "Blacklist",
            "whitelist": "Whitelist",
            None: "Membership cleared",
        }[membership]
        self._save_rules_after_edit(rules, item_id, action)

    def _item_override(self, rules: dict[str, Any], item_id: str) -> dict[str, Any]:
        return next(
            (
                entry for entry in rules.get("overrides", [])
                if entry.get("id") == item_id
            ),
            {},
        )

    def _edit_item_price(self, item_id: str, row: dict[str, Any]) -> None:
        rules = self._load_rules_for_edit()
        if rules is None:
            return
        existing = self._item_override(rules, item_id)
        current = existing.get("price", row.get("price"))
        try:
            current_value = int(float(current)) if current not in (None, "") else 0
        except (TypeError, ValueError):
            current_value = 0
        value = self.simpledialog.askinteger(
            "MarketSense exact price",
            f"Exact price for {item_id}:\n(blank/cancel leaves the file unchanged)",
            initialvalue=max(0, current_value),
            minvalue=0,
            parent=self.root,
        )
        if value is None:
            return
        set_item_override(rules, item_id, price=value)
        self._save_rules_after_edit(rules, item_id, "Exact price")

    def _edit_item_tags(self, item_id: str, row: dict[str, Any]) -> None:
        rules = self._load_rules_for_edit()
        if rules is None:
            return
        existing = self._item_override(rules, item_id)
        current_tags = (
            existing.get("tags")
            or row.get("tags")
            or row.get("expandedTags")
            or []
        )
        value = self.simpledialog.askstring(
            "MarketSense exact tags",
            "Comma-separated tags (blank removes exact tags):",
            initialvalue=", ".join(str(tag) for tag in current_tags),
            parent=self.root,
        )
        if value is None:
            return
        tags = [tag.strip() for tag in value.split(",") if tag.strip()]
        set_item_override(rules, item_id, tags=tags)
        self._save_rules_after_edit(rules, item_id, "Exact tags")

    def _edit_item_stock(self, item_id: str, row: dict[str, Any]) -> None:
        rules = self._load_rules_for_edit()
        if rules is None:
            return
        existing = self._item_override(rules, item_id)
        stock = (
            existing.get("stock")
            if isinstance(existing.get("stock"), dict)
            else {}
        )
        row_stock = (
            row.get("stock") if isinstance(row.get("stock"), dict) else {}
        )
        current_min = stock.get("min", row_stock.get("min", 0))
        current_max = stock.get("max", row_stock.get("max", 1))
        try:
            current_min, current_max = int(current_min), int(current_max)
        except (TypeError, ValueError):
            current_min, current_max = 0, 1
        minimum = self.simpledialog.askinteger(
            "MarketSense stock minimum",
            f"Minimum stock for {item_id}:",
            initialvalue=max(0, current_min),
            minvalue=0,
            parent=self.root,
        )
        if minimum is None:
            return
        maximum = self.simpledialog.askinteger(
            "MarketSense stock maximum",
            f"Maximum stock for {item_id}:",
            initialvalue=max(minimum, current_max),
            minvalue=minimum,
            parent=self.root,
        )
        if maximum is None:
            return
        set_item_override(rules, item_id, stock={"min": minimum, "max": maximum})
        self._save_rules_after_edit(rules, item_id, "Stock range")

    def _remove_item_override(self, item_id: str) -> None:
        rules = self._load_rules_for_edit()
        if rules is None or not remove_item_override(rules, item_id):
            if rules is not None:
                self.status_var.set(f"No item override exists for {item_id}.")
            return
        self._save_rules_after_edit(rules, item_id, "Item override removal")

    def _clear_item_rules(self, item_id: str) -> None:
        rules = self._load_rules_for_edit()
        if rules is None or not remove_all_item_rules(rules, item_id):
            if rules is not None:
                self.status_var.set(f"No MarketSense rules exist for {item_id}.")
            return
        self._save_rules_after_edit(rules, item_id, "All item rules cleared")
