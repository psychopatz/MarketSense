"""Offline Economy Policy Studio tab for the MarketSense desktop inspector.

Shares 100% of the in-game MarketSense Economy Studio data model & paths:
  - Presets:         ~/Zomboid/mod_storage/psychopatzcore/local/marketsense/presets/
  - Pre-game stage:  ~/Zomboid/mod_storage/psychopatzcore/local/marketsense/pending_policy.json
  - World shards:    ~/Zomboid/mod_storage/psychopatzcore/worlds/<uuid>/marketsense/policy.{a,b}.bin
  - Share codes:     MS1:<crc32>:<json> (encoded/decoded via real MS_PolicySchema.lua)
"""

from __future__ import annotations

import json
from typing import Any

from .bridge import find_lua
from .policy_bridge import (
    PRESET_PROFILES,
    ROOT_CATEGORIES,
    decode_share_code,
    delete_preset,
    diff_policy,
    empty_policy,
    encode_share_code,
    list_presets,
    list_world_policies,
    load_preset,
    save_preset,
    stage_pending_policy,
    write_world_policy_shard,
)
from .sandbox import sandbox_definition_audit


_GLOBAL_SLIDER_SPECS = (
    ("globalPricePercent", "Global Item Prices (%)", 10, 500, 100),
    ("globalStockPercent", "Global Trader Stock (%)", 10, 500, 100),
    ("rareItemPremiumPercent", "Rare & Luxury Premium (%)", 0, 300, 100),
    ("usedConditionImpactPercent", "Used & Damaged Impact (%)", 0, 200, 100),
    ("priceVariationPercent", "Per-Save Price Variation (%)", 0, 30, 8),
)

_PRESET_CHOICES = tuple(
    f"{pid} — {PRESET_PROFILES[pid]['name']}" for pid in (1, 2, 3, 4)
)


def _match_builtin_preset(global_cfg: dict[str, Any]) -> int:
    gp = int(global_cfg.get("globalPricePercent", 100))
    gs = int(global_cfg.get("globalStockPercent", 100))
    rp = int(global_cfg.get("rareItemPremiumPercent", 100))
    cp = int(global_cfg.get("usedConditionImpactPercent", 100))
    vp = int(global_cfg.get("priceVariationPercent", 8))
    for pid in (1, 2, 3):
        p = PRESET_PROFILES[pid]
        if (
            gp == p["globalPricePercent"]
            and gs == p["globalStockPercent"]
            and rp == p["rareItemPremiumPercent"]
            and cp == p["usedConditionImpactPercent"]
            and vp == p["priceVariationPercent"]
        ):
            return pid
    return 4


class SandboxMixin:
    def _build_sandbox(self) -> None:
        self._policy_syncing = False
        self.policy_tab_frame = self.ttk.Frame(self.notebook, padding=8)
        self.notebook.add(self.policy_tab_frame, text="Policy Studio")

        # 1. Clean Top Preset & Share Bar (zero right-edge clipping)
        bar = self.ttk.Frame(self.policy_tab_frame)
        bar.pack(fill="x", pady=(0, 6))

        self.ttk.Label(bar, text="Saved PZ Preset").pack(side="left")
        self.policy_preset_var = self.tk.StringVar(value="")
        self.policy_preset_combo = self.ttk.Combobox(
            bar, textvariable=self.policy_preset_var, state="readonly", width=22
        )
        self.policy_preset_combo.pack(side="left", padx=(6, 4))
        self.ttk.Button(bar, text="Load", command=self._policy_load_selected_preset).pack(side="left", padx=2)
        self.ttk.Button(bar, text="Save…", command=self._policy_save_preset).pack(side="left", padx=2)
        self.ttk.Button(bar, text="Delete", command=self._policy_delete_preset).pack(side="left", padx=2)
        self.ttk.Button(bar, text="Copy MS1", command=self._policy_copy_share_code).pack(side="left", padx=(10, 2))
        self.ttk.Button(bar, text="Import MS1…", command=self._policy_import_share_code).pack(side="left", padx=2)
        self.ttk.Button(bar, text="Reset Defaults", command=self._policy_reset_defaults).pack(side="right")

        # 2. Split body: Left = Cascading Global Sliders + Sample Preview, Right = Granular Sub-Tabs
        body = self.ttk.Panedwindow(self.policy_tab_frame, orient="horizontal")
        body.pack(fill="both", expand=True)

        left = self.ttk.LabelFrame(body, text="Economy Preset & Global Sliders", padding=8)
        body.add(left, weight=2)
        left.columnconfigure(1, weight=1)

        self.ttk.Label(left, text="Economy Preset").grid(row=0, column=0, sticky="w", pady=4)
        self.builtin_preset_var = self.tk.StringVar(value=_PRESET_CHOICES[0])
        self.builtin_preset_combo = self.ttk.Combobox(
            left, textvariable=self.builtin_preset_var, values=_PRESET_CHOICES,
            state="readonly", width=28,
        )
        self.builtin_preset_combo.grid(row=0, column=1, columnspan=2, sticky="ew", padx=(6, 0), pady=4)
        self.builtin_preset_combo.bind(
            "<<ComboboxSelected>>", lambda _e: self._on_builtin_preset_selected()
        )

        self.policy_global_vars: dict[str, Any] = {}
        for row_idx, (key, label, lo, hi, default) in enumerate(_GLOBAL_SLIDER_SPECS, start=1):
            var = self.tk.IntVar(value=default)
            self.policy_global_vars[key] = var
            self.ttk.Label(left, text=label).grid(row=row_idx, column=0, sticky="w", pady=4)
            scale = self.ttk.Scale(
                left, from_=lo, to=hi, orient="horizontal", variable=var,
                command=lambda _v, k=key: self._on_global_slider_changed(k),
            )
            scale.grid(row=row_idx, column=1, sticky="ew", padx=(6, 6), pady=4)
            spin = self.ttk.Spinbox(
                left, from_=lo, to=hi, textvariable=var, width=6,
                command=lambda k=key: self._on_global_slider_changed(k),
            )
            spin.grid(row=row_idx, column=2, sticky="e", pady=4)
            spin.bind("<Return>", lambda _e, k=key: self._on_global_slider_changed(k))

        seed_row = len(_GLOBAL_SLIDER_SPECS) + 1
        self.ttk.Label(left, text="Variation Seed (1–9999)").grid(row=seed_row, column=0, sticky="w", pady=4)
        self.policy_seed_var = self.tk.IntVar(value=1)
        seed_spin = self.ttk.Spinbox(
            left, from_=1, to=9999, textvariable=self.policy_seed_var, width=8,
            command=lambda: self._on_seed_changed(),
        )
        seed_spin.grid(row=seed_row, column=1, sticky="w", padx=(6, 0), pady=4)
        seed_spin.bind("<Return>", lambda _e: self._on_seed_changed())

        meta_row = seed_row + 1
        self.ttk.Label(left, text="Policy Name").grid(row=meta_row, column=0, sticky="w", pady=(8, 4))
        self.policy_name_var = self.tk.StringVar(value="Default Economy")
        name_entry = self.ttk.Entry(left, textvariable=self.policy_name_var)
        name_entry.grid(row=meta_row, column=1, columnspan=2, sticky="ew", padx=(6, 0), pady=(8, 4))
        name_entry.bind("<FocusOut>", lambda _e: self._on_policy_meta_changed())

        preview_row = meta_row + 1
        left.rowconfigure(preview_row, weight=1)
        preview_box = self.ttk.LabelFrame(left, text="Live Sample Price Preview", padding=6)
        preview_box.grid(row=preview_row, column=0, columnspan=3, sticky="nsew", pady=(10, 0))
        self.policy_sample_preview_var = self.tk.StringVar(
            value="Load a save or PZ catalog to see live sample prices."
        )
        self.ttk.Label(
            preview_box,
            textvariable=self.policy_sample_preview_var,
            justify="left",
            anchor="nw",
        ).pack(fill="both", expand=True)

        # Right: Granular Rules Sub-Notebook
        right = self.ttk.Frame(body)
        body.add(right, weight=3)
        self.policy_sub_notebook = self.ttk.Notebook(right)
        self.policy_sub_notebook.pack(fill="both", expand=True)

        self._build_policy_categories_subtab()
        self._build_policy_tags_mods_subtab()
        self._build_policy_items_rules_subtab()
        self._build_policy_diff_subtab()

        # 3. Dedicated Bottom Action Footer (never clips!)
        footer = self.ttk.Frame(self.policy_tab_frame)
        footer.pack(fill="x", pady=(8, 0))

        self.policy_auto_reprice_var = self.tk.BooleanVar(value=True)
        self.ttk.Checkbutton(
            footer, text="Auto-reprice", variable=self.policy_auto_reprice_var
        ).pack(side="left", padx=(0, 10))

        self.policy_banner_var = self.tk.StringVar(
            value="Shared with in-game Economy Studio (local/marketsense/presets)."
        )
        self.ttk.Label(
            footer, textvariable=self.policy_banner_var, anchor="w"
        ).pack(side="left", fill="x", expand=True)

        self.policy_write_save_btn = self.ttk.Button(
            footer, text="Write to Save…", command=self._policy_write_to_save, state="disabled"
        )
        self.policy_write_save_btn.pack(side="right", padx=(6, 0))
        self.ttk.Button(
            footer, text="Stage for New World", command=self._policy_stage_to_pz
        ).pack(side="right", padx=(6, 0))
        self.ttk.Button(
            footer, text="Apply Policy", command=self.apply_policy_reprice
        ).pack(side="right", padx=(6, 0))

        self._refresh_policy_studio_ui()

    def _build_policy_categories_subtab(self) -> None:
        tab = self.ttk.Frame(self.policy_sub_notebook, padding=8)
        self.policy_sub_notebook.add(tab, text="Categories / Subcategories")
        tab.columnconfigure(1, weight=1)
        self.pcat_target_var = self.tk.StringVar(value="Food")
        self.pcat_price_var = self.tk.StringVar(value="100")
        self.pcat_stock_var = self.tk.StringVar(value="100")
        self.pcat_add_var = self.tk.StringVar(value="0")
        self.pcat_min_var = self.tk.StringVar(value="")

        self.ttk.Label(tab, text="Category or Cat.Subcategory").grid(row=0, column=0, sticky="w", pady=3)
        self.pcat_combo = self.ttk.Combobox(
            tab, textvariable=self.pcat_target_var, values=ROOT_CATEGORIES, width=30
        )
        self.pcat_combo.grid(row=0, column=1, sticky="ew", padx=(6, 0), pady=3)
        for idx, (lbl, var) in enumerate((
            ("Price % (100=default)", self.pcat_price_var),
            ("Stock % (100=default)", self.pcat_stock_var),
            ("Flat Offset (+/- $)", self.pcat_add_var),
            ("Min Price Floor ($)", self.pcat_min_var),
        ), start=1):
            self.ttk.Label(tab, text=lbl).grid(row=idx, column=0, sticky="w", pady=3)
            self.ttk.Entry(tab, textvariable=var, width=16).grid(row=idx, column=1, sticky="w", padx=(6, 0), pady=3)
        btns = self.ttk.Frame(tab)
        btns.grid(row=5, column=0, columnspan=2, sticky="w", pady=(8, 0))
        self.ttk.Button(btns, text="Set Category Rule", command=self._policy_set_category).pack(side="left")
        self.ttk.Button(btns, text="Remove Rule", command=self._policy_remove_category).pack(side="left", padx=(6, 0))

    def _build_policy_tags_mods_subtab(self) -> None:
        tab = self.ttk.Frame(self.policy_sub_notebook, padding=8)
        self.policy_sub_notebook.add(tab, text="Tags, Rarity & Mods")
        tab.columnconfigure(1, weight=1)
        self.ptm_kind_var = self.tk.StringVar(value="Tag / Rarity")
        self.ptm_key_var = self.tk.StringVar(value="Rarity.Rare")
        self.ptm_price_var = self.tk.StringVar(value="100")
        self.ptm_stock_var = self.tk.StringVar(value="100")
        self.ptm_add_var = self.tk.StringVar(value="0")
        self.ptm_min_var = self.tk.StringVar(value="")
        self.ptm_disabled_var = self.tk.BooleanVar(value=False)

        self.ttk.Label(tab, text="Target Type").grid(row=0, column=0, sticky="w", pady=3)
        self.ptm_kind_combo = self.ttk.Combobox(
            tab, textvariable=self.ptm_kind_var,
            values=("Tag / Rarity", "Mod ID"), state="readonly", width=18,
        )
        self.ptm_kind_combo.grid(row=0, column=1, sticky="w", padx=(6, 0), pady=3)
        self.ptm_kind_combo.bind(
            "<<ComboboxSelected>>", lambda _e: self._refresh_policy_catalog_choices()
        )
        self.ttk.Label(tab, text="Tag or Mod Key").grid(row=1, column=0, sticky="w", pady=3)
        self.ptm_key_combo = self.ttk.Combobox(
            tab, textvariable=self.ptm_key_var,
            values=(
                "Rarity.Common", "Rarity.Uncommon", "Rarity.Rare", "Rarity.UltraRare",
                "Rarity.Legendary", "Quality.Luxury", "Quality.Sterile", "Quality.Waste",
                "Theme.Combat", "Theme.Survival", "Theme.Police", "Theme.Militia",
                "Vanilla",
            ),
            width=30,
        )
        self.ptm_key_combo.grid(row=1, column=1, sticky="ew", padx=(6, 0), pady=3)
        for idx, (lbl, var) in enumerate((
            ("Price % (100=default)", self.ptm_price_var),
            ("Stock % (Mod only)", self.ptm_stock_var),
            ("Flat Offset (+/- $)", self.ptm_add_var),
            ("Min Price Floor ($)", self.ptm_min_var),
        ), start=2):
            self.ttk.Label(tab, text=lbl).grid(row=idx, column=0, sticky="w", pady=3)
            self.ttk.Entry(tab, textvariable=var, width=16).grid(row=idx, column=1, sticky="w", padx=(6, 0), pady=3)
        self.ttk.Checkbutton(
            tab, text="Disable entire mod in MarketSense / Traders", variable=self.ptm_disabled_var
        ).grid(row=6, column=0, columnspan=2, sticky="w", pady=4)
        btns = self.ttk.Frame(tab)
        btns.grid(row=7, column=0, columnspan=2, sticky="w", pady=(6, 0))
        self.ttk.Button(btns, text="Set Tag / Mod Rule", command=self._policy_set_tag_or_mod).pack(side="left")
        self.ttk.Button(btns, text="Remove Rule", command=self._policy_remove_tag_or_mod).pack(side="left", padx=(6, 0))

    def _build_policy_items_rules_subtab(self) -> None:
        tab = self.ttk.Frame(self.policy_sub_notebook, padding=8)
        self.policy_sub_notebook.add(tab, text="Items & Blacklist/Whitelist")
        tab.columnconfigure(1, weight=1)
        self.pitem_id_var = self.tk.StringVar(value="Base.Apple")
        self.pitem_exact_var = self.tk.StringVar(value="")
        self.pitem_pct_var = self.tk.StringVar(value="100")
        self.pitem_add_var = self.tk.StringVar(value="0")
        self.pitem_min_var = self.tk.StringVar(value="")
        self.pitem_smin_var = self.tk.StringVar(value="")
        self.pitem_smax_var = self.tk.StringVar(value="")
        self.pitem_pat_var = self.tk.StringVar(value="")

        for idx, (lbl, var) in enumerate((
            ("Item fullType (e.g. Base.Apple)", self.pitem_id_var),
            ("Exact Price Override ($)", self.pitem_exact_var),
            ("Price Multiplier (%)", self.pitem_pct_var),
            ("Flat Offset (+/- $)", self.pitem_add_var),
            ("Min Price Floor ($)", self.pitem_min_var),
            ("Stock Min / Max", None),
        )):
            self.ttk.Label(tab, text=lbl).grid(row=idx, column=0, sticky="w", pady=2)
            if idx == 0:
                self.pitem_id_combo = self.ttk.Combobox(tab, textvariable=var, width=26)
                self.pitem_id_combo.grid(row=idx, column=1, sticky="ew", padx=(6, 0), pady=2)
            elif var is not None:
                self.ttk.Entry(tab, textvariable=var, width=26).grid(row=idx, column=1, sticky="ew", padx=(6, 0), pady=2)
            else:
                sf = self.ttk.Frame(tab)
                sf.grid(row=idx, column=1, sticky="w", padx=(6, 0), pady=2)
                self.ttk.Entry(sf, textvariable=self.pitem_smin_var, width=8).pack(side="left")
                self.ttk.Label(sf, text=" to ").pack(side="left")
                self.ttk.Entry(sf, textvariable=self.pitem_smax_var, width=8).pack(side="left")

        btns = self.ttk.Frame(tab)
        btns.grid(row=6, column=0, columnspan=2, sticky="w", pady=(6, 4))
        self.ttk.Button(btns, text="Set Item Override", command=self._policy_set_item).pack(side="left")
        self.ttk.Button(btns, text="Clear Override", command=self._policy_clear_item).pack(side="left", padx=4)
        self.ttk.Button(btns, text="Toggle Blacklist", command=lambda: self._policy_toggle_list("blacklist")).pack(side="left", padx=4)
        self.ttk.Button(btns, text="Toggle Whitelist", command=lambda: self._policy_toggle_list("whitelist")).pack(side="left", padx=4)

        pat_frame = self.ttk.Frame(tab)
        pat_frame.grid(row=7, column=0, columnspan=2, sticky="ew", pady=(8, 0))
        self.ttk.Label(pat_frame, text="Lua Pattern:").pack(side="left")
        self.ttk.Entry(pat_frame, textvariable=self.pitem_pat_var, width=22).pack(side="left", padx=6)
        self.ttk.Button(pat_frame, text="+ Blacklist Pat", command=lambda: self._policy_add_pattern("blacklistPatterns")).pack(side="left", padx=2)
        self.ttk.Button(pat_frame, text="+ Whitelist Pat", command=lambda: self._policy_add_pattern("whitelistPatterns")).pack(side="left", padx=2)

    def _build_policy_diff_subtab(self) -> None:
        tab = self.ttk.Frame(self.policy_sub_notebook, padding=8)
        self.policy_sub_notebook.add(tab, text="Active Changes (Diff)")
        self.policy_diff_tree = self._tree(tab, [
            ("section", 110), ("rule", 240), ("summary", 360), ("status", 95),
        ])
        self.policy_diff_by_iid: dict[str, dict[str, Any]] = {}
        btns = self.ttk.Frame(tab)
        btns.pack(fill="x", pady=(6, 0))
        self.ttk.Button(btns, text="Revert Selected Change", command=self._policy_revert_diff_row).pack(side="left")
        self.ttk.Button(btns, text="Refresh Diff", command=self._refresh_policy_diff_from_lua).pack(side="left", padx=6)

    # ========================================================================
    # Interactive Policy Mutations & Sync
    # ========================================================================

    def focus_policy_item(self, full_type: str) -> None:
        if not full_type:
            return
        self.pitem_id_var.set(full_type)
        rule = (self.active_policy.get("items") or {}).get(full_type) or {}
        self.pitem_exact_var.set("" if rule.get("price") is None else str(rule["price"]))
        self.pitem_pct_var.set(str(int(round(float(rule["mult"]) * 100))) if rule.get("mult") is not None else "100")
        self.pitem_add_var.set(str(rule.get("add", 0)))
        self.pitem_min_var.set("" if rule.get("minPrice") is None else str(rule["minPrice"]))
        self.pitem_smin_var.set("" if rule.get("stockMin") is None else str(rule["stockMin"]))
        self.pitem_smax_var.set("" if rule.get("stockMax") is None else str(rule["stockMax"]))
        self.notebook.select(self.policy_tab_frame)
        self.policy_sub_notebook.select(2)

    def _sync_sandbox_preset_from_policy(self) -> None:
        pid = int((self.active_policy.get("global") or {}).get("economyPreset") or 1)
        if pid != 1:
            self.sandbox_overrides["EconomyPreset"] = pid
        else:
            self.sandbox_overrides.pop("EconomyPreset", None)

    def _on_builtin_preset_selected(self) -> None:
        if self._policy_syncing:
            return
        choice = self.builtin_preset_var.get()
        try:
            pid = int(choice.split("—", 1)[0].strip())
        except ValueError:
            pid = 1
        g = self.active_policy.setdefault("global", {})
        if pid == 4:
            g["economyPreset"] = 4
        else:
            prof = PRESET_PROFILES.get(pid, PRESET_PROFILES[1])
            g["economyPreset"] = pid
            for k in (
                "globalPricePercent", "globalStockPercent", "rareItemPremiumPercent",
                "usedConditionImpactPercent", "priceVariationPercent",
            ):
                g[k] = prof[k]
        self._sync_sandbox_preset_from_policy()
        self._refresh_policy_studio_ui()
        self._refresh_policy_diff_from_lua()
        self._schedule_auto_reprice()

    def _on_global_slider_changed(self, key: str) -> None:
        if self._policy_syncing:
            return
        val = int(round(float(self.policy_global_vars[key].get())))
        self._policy_syncing = True
        self.policy_global_vars[key].set(val)
        self._policy_syncing = False
        g = self.active_policy.setdefault("global", {})
        g[key] = val
        g["economyPreset"] = _match_builtin_preset(g)
        self._sync_sandbox_preset_from_policy()
        self._policy_syncing = True
        self.builtin_preset_var.set(_PRESET_CHOICES[g["economyPreset"] - 1])
        self._policy_syncing = False
        self._schedule_auto_reprice()

    def _schedule_auto_reprice(self) -> None:
        if not getattr(self, "master_rows", None):
            return
        auto_var = getattr(self, "policy_auto_reprice_var", None)
        if auto_var is None or not auto_var.get():
            return
        prev = getattr(self, "_policy_auto_reprice_id", None)
        if prev is not None:
            try:
                self.root.after_cancel(prev)
            except (RuntimeError, self.tk.TclError):
                pass
        self._policy_auto_reprice_id = self.root.after(350, self._run_scheduled_auto_reprice)

    def _run_scheduled_auto_reprice(self) -> None:
        self._policy_auto_reprice_id = None
        if not self.busy and getattr(self, "master_rows", None):
            self.apply_policy_reprice()

    def _on_seed_changed(self) -> None:
        if self._policy_syncing:
            return
        try:
            seed = max(1, min(9999, int(self.policy_seed_var.get())))
        except (ValueError, self.tk.TclError):
            return
        self.active_policy.setdefault("global", {})["priceVariationSeed"] = seed
        self._schedule_auto_reprice()

    def _on_policy_meta_changed(self) -> None:
        self.active_policy.setdefault("meta", {})["name"] = self.policy_name_var.get().strip() or "Default Economy"

    def _parse_opt_int(self, text: str) -> int | None:
        raw = str(text or "").strip()
        if not raw:
            return None
        return int(round(float(raw)))

    def _policy_set_category(self) -> None:
        target = self.pcat_target_var.get().strip()
        if not target:
            return
        try:
            rule = {
                "pricePercent": self._parse_opt_int(self.pcat_price_var.get()),
                "stockPercent": self._parse_opt_int(self.pcat_stock_var.get()),
                "add": self._parse_opt_int(self.pcat_add_var.get()),
                "minPrice": self._parse_opt_int(self.pcat_min_var.get()),
            }
        except ValueError as err:
            self.messagebox.showerror("Category Rule", f"Invalid number: {err}")
            return
        bucket = "subcategories" if "." in target else "categories"
        self.active_policy.setdefault(bucket, {})[target] = {k: v for k, v in rule.items() if v is not None}
        self._refresh_policy_diff_from_lua()

    def _policy_remove_category(self) -> None:
        target = self.pcat_target_var.get().strip()
        bucket = "subcategories" if "." in target else "categories"
        (self.active_policy.get(bucket) or {}).pop(target, None)
        self._refresh_policy_diff_from_lua()

    def _policy_set_tag_or_mod(self) -> None:
        key = self.ptm_key_var.get().strip()
        if not key:
            return
        try:
            rule: dict[str, Any] = {
                "pricePercent": self._parse_opt_int(self.ptm_price_var.get()),
                "add": self._parse_opt_int(self.ptm_add_var.get()),
                "minPrice": self._parse_opt_int(self.ptm_min_var.get()),
            }
            if self.ptm_kind_var.get() == "Mod ID":
                rule["stockPercent"] = self._parse_opt_int(self.ptm_stock_var.get())
                if self.ptm_disabled_var.get():
                    rule["disabled"] = True
                self.active_policy.setdefault("mods", {})[key] = {k: v for k, v in rule.items() if v is not None}
            else:
                self.active_policy.setdefault("tags", {})[key] = {k: v for k, v in rule.items() if v is not None}
        except ValueError as err:
            self.messagebox.showerror("Tag/Mod Rule", f"Invalid number: {err}")
            return
        self._refresh_policy_diff_from_lua()

    def _policy_remove_tag_or_mod(self) -> None:
        key = self.ptm_key_var.get().strip()
        bucket = "mods" if self.ptm_kind_var.get() == "Mod ID" else "tags"
        (self.active_policy.get(bucket) or {}).pop(key, None)
        self._refresh_policy_diff_from_lua()

    def _policy_set_item(self) -> None:
        ft = self.pitem_id_var.get().strip()
        if not ft:
            return
        try:
            pct = self._parse_opt_int(self.pitem_pct_var.get())
            rule = {
                "price": self._parse_opt_int(self.pitem_exact_var.get()),
                "mult": (pct / 100.0) if pct is not None and pct != 100 else None,
                "add": self._parse_opt_int(self.pitem_add_var.get()),
                "minPrice": self._parse_opt_int(self.pitem_min_var.get()),
                "stockMin": self._parse_opt_int(self.pitem_smin_var.get()),
                "stockMax": self._parse_opt_int(self.pitem_smax_var.get()),
            }
        except ValueError as err:
            self.messagebox.showerror("Item Override", f"Invalid number: {err}")
            return
        self.active_policy.setdefault("items", {})[ft] = {k: v for k, v in rule.items() if v is not None}
        self._refresh_policy_diff_from_lua()

    def _policy_clear_item(self) -> None:
        ft = self.pitem_id_var.get().strip()
        (self.active_policy.get("items") or {}).pop(ft, None)
        self._refresh_policy_diff_from_lua()

    def _policy_toggle_list(self, kind: str) -> None:
        ft = self.pitem_id_var.get().strip()
        if not ft:
            return
        rules = self.active_policy.setdefault("rules", {"blacklist": [], "blacklistPatterns": [], "whitelist": [], "whitelistPatterns": []})
        lst = list(rules.get(kind) or [])
        other = "whitelist" if kind == "blacklist" else "blacklist"
        other_lst = list(rules.get(other) or [])
        if ft in lst:
            lst.remove(ft)
        else:
            lst.append(ft)
            if ft in other_lst:
                other_lst.remove(ft)
        rules[kind] = lst
        rules[other] = other_lst
        self._refresh_policy_diff_from_lua()

    def _policy_add_pattern(self, kind: str) -> None:
        pat = self.pitem_pat_var.get().strip()
        if not pat:
            return
        rules = self.active_policy.setdefault("rules", {"blacklist": [], "blacklistPatterns": [], "whitelist": [], "whitelistPatterns": []})
        lst = list(rules.get(kind) or [])
        if pat not in lst:
            lst.append(pat)
        rules[kind] = lst
        self.pitem_pat_var.set("")
        self._refresh_policy_diff_from_lua()

    def _policy_revert_diff_row(self) -> None:
        sel = self.policy_diff_tree.selection()
        if not sel:
            return
        row = self.policy_diff_by_iid.get(sel[0])
        if not row:
            return
        sec, key = row.get("section"), row.get("key")
        if sec == "global":
            if key == "economyPreset":
                self.active_policy["global"] = {}
            else:
                (self.active_policy.get("global") or {}).pop(key, None)
        elif sec in ("categories", "subcategories", "tags", "mods", "items"):
            (self.active_policy.get(sec) or {}).pop(key, None)
        elif sec in ("blacklist", "whitelist", "blacklistPatterns", "whitelistPatterns"):
            rules = self.active_policy.get("rules") or {}
            lst = list(rules.get(sec) or [])
            if key in lst:
                lst.remove(key)
            rules[sec] = lst
        self._refresh_policy_studio_ui()
        self._refresh_policy_diff_from_lua()

    def _policy_load_selected_preset(self) -> None:
        selected = self.policy_preset_var.get().strip()
        if not selected:
            return
        try:
            lua = find_lua(getattr(self.args, "lua", None))
            self.active_policy = load_preset(selected, lua=lua)
            self._sync_sandbox_preset_from_policy()
            self._refresh_policy_studio_ui()
            self._refresh_policy_diff_from_lua()
            if self.master_rows:
                self.apply_policy_reprice()
        except Exception as error:
            self.messagebox.showerror("Load PZ Preset", str(error))

    def _policy_save_preset(self) -> None:
        default_name = self.policy_name_var.get().strip() or "Custom Economy"
        name = self.simpledialog.askstring("Save PZ Preset", "Preset name:", initialvalue=default_name)
        if not name:
            return
        try:
            lua = find_lua(getattr(self.args, "lua", None))
            slug, path, clean = save_preset(lua, name, self.active_policy)
            self.active_policy = clean
            self._refresh_policy_studio_ui()
            self.status_var.set(f"Saved shared PZ preset '{name}' ({slug}) to {path}")
        except Exception as error:
            self.messagebox.showerror("Save PZ Preset", str(error))

    def _policy_delete_preset(self) -> None:
        selected = self.policy_preset_var.get().strip()
        if not selected:
            return
        if not self.messagebox.askyesno("Delete PZ Preset", f"Delete saved preset '{selected}'?"):
            return
        delete_preset(selected)
        self._refresh_policy_studio_ui()
        self.status_var.set(f"Deleted preset '{selected}'.")

    def _policy_load_world_shard(self) -> None:
        worlds = list_world_policies()
        if not worlds:
            self.messagebox.showinfo("World Policies", "No saved PZS1 MarketSense world policies found under Zomboid/mod_storage/psychopatzcore/worlds/.")
            return
        choices = "\n".join(f"{i+1}. {w['saveName']} — {w['policyName']} (gen {w['generation']})" for i, w in enumerate(worlds))
        pick = self.simpledialog.askinteger(
            "Load World Policy Shard",
            f"Enter world number to load:\n\n{choices}",
            minvalue=1, maxvalue=len(worlds),
        )
        if not pick:
            return
        chosen = worlds[pick - 1]
        self.active_policy = chosen["policy"]
        self._sync_sandbox_preset_from_policy()
        self._refresh_policy_studio_ui()
        self._refresh_policy_diff_from_lua()
        if self.master_rows:
            self.apply_policy_reprice()

    def _policy_copy_share_code(self) -> None:
        try:
            lua = find_lua(getattr(self.args, "lua", None))
            code, fp = encode_share_code(lua, self.active_policy)
            self.policy_share_code = code
            self.policy_fingerprint = fp
            self.root.clipboard_clear()
            self.root.clipboard_append(code)
            self.status_var.set(f"Copied MS1 share code ({len(code)} chars, fp={fp}) to clipboard.")
        except Exception as error:
            self.messagebox.showerror("Copy MS1 Share Code", str(error))

    def _policy_import_share_code(self) -> None:
        initial = ""
        try:
            clip = str(self.root.clipboard_get() or "").strip()
            if clip.startswith("MS1:"):
                initial = clip
        except Exception:
            pass
        code = self.simpledialog.askstring("Import MS1 Share Code", "Paste MS1:... share code:", initialvalue=initial)
        if not code:
            return
        try:
            lua = find_lua(getattr(self.args, "lua", None))
            decoded, warnings = decode_share_code(lua, code)
            self.active_policy = decoded
            self._sync_sandbox_preset_from_policy()
            self._refresh_policy_studio_ui()
            self._refresh_policy_diff_from_lua()
            if self.master_rows:
                self.apply_policy_reprice()
            warn_note = f" ({len(warnings)} warnings)" if warnings else ""
            self.status_var.set(f"Imported MS1 policy '{(decoded.get('meta') or {}).get('name', 'Preset')}'{warn_note}.")
        except Exception as error:
            self.messagebox.showerror("Import MS1 Share Code", str(error))

    def _policy_stage_to_pz(self) -> None:
        try:
            lua = find_lua(getattr(self.args, "lua", None))
            path, clean = stage_pending_policy(lua, self.active_policy)
            self.active_policy = clean
            self.status_var.set(f"Staged active policy to {path} — will activate on next new PZ world!")
        except Exception as error:
            self.messagebox.showerror("Stage Policy to PZ", str(error))

    def _policy_write_to_save(self) -> None:
        rec = getattr(self, "loaded_save_record", None)
        if rec is None or not getattr(rec, "world_uuid", None):
            self.messagebox.showinfo(
                "Write Policy to Save",
                "Load a save with a PsychopatzCore World UUID first via 'Load Save…' in the top toolbar.\n\n"
                "(Saves without a World UUID have not been mounted with PsychopatzCore yet.)",
            )
            return
        policy_name = (self.active_policy.get("meta") or {}).get("name") or "Custom Policy"
        confirmed = self.messagebox.askyesno(
            "Write MarketSense Policy to Save",
            f"Write Active Policy '{policy_name}' directly into:\n\n"
            f"  Save: {rec.save_id}\n"
            f"  World UUID: {rec.world_uuid}\n"
            f"  Target: worlds/{rec.world_uuid}/marketsense/policy.{{a,b}}.bin\n\n"
            "• Native PZ files (map_sand.bin, global_mod_data.bin) are NEVER touched.\n"
            "• Any existing shard slot is backed up to .bak before writing.\n\n"
            "Proceed?",
        )
        if not confirmed:
            return
        try:
            lua = find_lua(getattr(self.args, "lua", None))
            res = write_world_policy_shard(lua, rec.world_uuid, self.active_policy, backup=True)
            self.active_policy = res["policy"]
            rec.policy = res["policy"]
            rec.policy_meta = {"present": True, "path": res["path"], "generation": res["generation"]}
            self._refresh_policy_studio_ui()
            bak_note = f" (backup: {res['backupPath']})" if res.get("backupPath") else ""
            self.status_var.set(
                f"Wrote PZS1 world policy gen {res['generation']} ({res['bytes']} B) "
                f"to {res['slotName']} for {rec.save_id}{bak_note}."
            )
        except Exception as error:
            self.messagebox.showerror("Write Policy to Save", str(error))

    def _policy_reset_defaults(self) -> None:
        self.active_policy = empty_policy()
        self._sync_sandbox_preset_from_policy()
        self._refresh_policy_studio_ui()
        self._refresh_policy_diff_from_lua()
        if self.master_rows:
            self.apply_policy_reprice()

    def _refresh_policy_diff_from_lua(self) -> None:
        try:
            lua = find_lua(getattr(self.args, "lua", None))
            keys = [str(r.get("fullType") or "") for r in self.master_rows if r.get("fullType")]
            res = diff_policy(lua, self.active_policy, catalog_keys=keys)
            if isinstance(res.get("policy"), dict):
                self.active_policy = res["policy"]
            self.policy_diff_rows = list(res.get("diffRows") or [])
            self.policy_fingerprint = str(res.get("fingerprint") or "")
            self._refresh_policy_diff_tree()
        except Exception as error:
            self.policy_banner_var.set(f"Policy validation note: {error}")

    def _refresh_policy_diff_tree(self) -> None:
        if not hasattr(self, "policy_diff_tree"):
            return
        self.policy_diff_tree.delete(*self.policy_diff_tree.get_children())
        self.policy_diff_by_iid.clear()
        for idx, row in enumerate(self.policy_diff_rows):
            iid = f"diff:{idx}"
            status = "NOT LOADED" if row.get("dormant") else "active"
            self.policy_diff_tree.insert(
                "", "end", iid=iid,
                values=(
                    row.get("sectionLabel") or row.get("section") or "",
                    row.get("displayTitle") or row.get("key") or "",
                    row.get("summary") or "",
                    status,
                ),
            )
            self.policy_diff_by_iid[iid] = row
        self.policy_banner_var.set(
            f"{(self.active_policy.get('meta') or {}).get('name', 'Default Economy')} "
            f"· {len(self.policy_diff_rows)} changes · fp={self.policy_fingerprint or '—'}"
        )

    def _refresh_policy_sample_preview(self) -> None:
        if not hasattr(self, "policy_sample_preview_var"):
            return
        rows = getattr(self, "master_rows", None) or []
        if not rows:
            self.policy_sample_preview_var.set(
                "Load a save or PZ catalog to see live sample prices."
            )
            return
        by_ft = {str(r.get("fullType") or ""): r for r in rows}
        anchors = (
            "Base.Apple",
            "Base.TinnedBeans",
            "Base.Bandage",
            "Base.Axe",
            "Base.WalkieTalkie1",
            "Base.NailsBox",
        )
        lines: list[str] = []
        for ft in anchors:
            row = by_ft.get(ft)
            if not row:
                continue
            base_p = int(row.get("baselinePrice") or row.get("price") or 0)
            cur_p = int(row.get("price") or 0)
            if row.get("policyBlocked"):
                lines.append(f"{ft:<22} ${base_p:>4} -> [BLOCKED]")
            else:
                delta = cur_p - base_p
                suffix = f" ({delta:+d})" if delta != 0 else ""
                lines.append(f"{ft:<22} ${base_p:>4} -> ${cur_p:>4}{suffix}")
        if not lines:
            for row in rows[:5]:
                ft = str(row.get("fullType") or "")
                lines.append(f"{ft:<22} ${int(row.get('price') or 0):>4}")
        self.policy_sample_preview_var.set("\n".join(lines))

    def _update_write_to_save_button(self) -> None:
        btn = getattr(self, "policy_write_save_btn", None)
        if btn is None:
            return
        rec = getattr(self, "loaded_save_record", None)
        if rec is not None and getattr(rec, "world_uuid", None):
            short_name = rec.save_name[:18] + ("…" if len(rec.save_name) > 18 else "")
            btn.configure(text=f"Write to {short_name}…", state="normal")
        else:
            btn.configure(text="Write to Save…", state="disabled")

    def _refresh_policy_catalog_choices(self) -> None:
        rows = getattr(self, "master_rows", None) or []
        cats = list(ROOT_CATEGORIES)
        subs: set[str] = set()
        tags: set[str] = {
            "Rarity.Common", "Rarity.Uncommon", "Rarity.Rare", "Rarity.UltraRare",
            "Rarity.Legendary", "Quality.Luxury", "Quality.Sterile", "Quality.Waste",
            "Theme.Combat", "Theme.Survival", "Theme.Police", "Theme.Militia",
        }
        mods: set[str] = {"Vanilla"}
        item_ids: list[str] = []

        for row in rows:
            cat = str(row.get("category") or "").strip()
            sub = str(row.get("subcategory") or "").strip()
            if cat and cat not in cats:
                cats.append(cat)
            if cat and sub:
                subs.add(f"{cat}.{sub}")
            for t in (row.get("expandedTags") or row.get("tags") or []):
                ts = str(t or "").strip()
                if ts:
                    tags.add(ts)
            mod_id = str(row.get("sourceModId") or row.get("workshopMod") or row.get("origin") or "").strip()
            if mod_id:
                mods.add(mod_id)
            ft = str(row.get("fullType") or "").strip()
            if ft:
                item_ids.append(ft)

        if hasattr(self, "pcat_combo"):
            self.pcat_combo.configure(values=tuple(cats + sorted(subs)))
        if hasattr(self, "ptm_key_combo"):
            if self.ptm_kind_var.get() == "Mod ID":
                mod_values = tuple(sorted(mods))
                self.ptm_key_combo.configure(values=mod_values)
                if self.ptm_key_var.get() not in mod_values and mod_values:
                    self.ptm_key_var.set(mod_values[0])
            else:
                tag_values = tuple(sorted(tags))
                self.ptm_key_combo.configure(values=tag_values)
        if hasattr(self, "pitem_id_combo") and item_ids:
            self.pitem_id_combo.configure(values=tuple(sorted(set(item_ids))[:500]))

    def _refresh_policy_studio_ui(self) -> None:
        self._policy_syncing = True
        try:
            g = self.active_policy.get("global") or {}
            pid = int(g.get("economyPreset") or 1)
            prof = PRESET_PROFILES.get(pid, PRESET_PROFILES[1])
            self.builtin_preset_var.set(_PRESET_CHOICES[max(0, min(3, pid - 1))])
            for key, _lbl, _lo, _hi, default in _GLOBAL_SLIDER_SPECS:
                val = int(g.get(key) if g.get(key) is not None else prof.get(key, default))
                self.policy_global_vars[key].set(val)
            self.policy_seed_var.set(int(g.get("priceVariationSeed") or 1))
            self.policy_name_var.set(str((self.active_policy.get("meta") or {}).get("name") or "Default Economy"))

            presets = list_presets()
            names = [p["slug"] for p in presets]
            self.policy_preset_combo.configure(values=tuple(names))
            if names and self.policy_preset_var.get() not in names:
                self.policy_preset_var.set(names[0])
            self._refresh_policy_catalog_choices()
            self._refresh_policy_diff_tree()
            self._refresh_policy_sample_preview()
            self._update_write_to_save_button()
        finally:
            self._policy_syncing = False

    def _sandbox_audit_log(self) -> str:
        audit = self.sandbox_audit or sandbox_definition_audit(self.version_var.get())
        return json.dumps({
            "event": "sandbox_definition_audit",
            "status": "WARNING" if audit.get("status") == "warning" else "OK",
            "declared": audit.get("declaredCount", 0),
            "warnings": len(audit.get("warnings") or []),
        }, sort_keys=True)
