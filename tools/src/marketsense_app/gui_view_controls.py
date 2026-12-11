"""Workshop script-scanner controls housed inside Tab 5 (Workshop Scanner & QA)."""

from __future__ import annotations

from typing import Any

from .scan_scope import CATEGORY_SCOPE_CHOICES


def build_scan_controls(view: Any, parent: Any) -> None:
    """Build raw Workshop script-scanner settings inside the Scanner & QA tab."""
    controls = view.ttk.LabelFrame(parent, text="Workshop script scanner settings", padding=8)
    controls.pack(fill="x", pady=(0, 6))
    controls.columnconfigure(1, weight=1)
    controls.columnconfigure(4, weight=1)

    view._entry(controls, 0, 0, "Workshop root(s)", view.workshop_var, 40)
    view.ttk.Button(
        controls, text="Browse…", command=view._browse_workshop
    ).grid(row=0, column=2, padx=(6, 12), sticky="w")
    view._entry(controls, 0, 3, "Game root", view.game_root_var, 30)
    view.ttk.Button(
        controls, text="Browse…", command=view._browse_game_root
    ).grid(row=0, column=5, padx=(6, 0), sticky="w")

    view._entry(controls, 1, 0, "Game version", view.version_var, 12)
    view.ttk.Label(controls, text="Mod scan scope").grid(
        row=1, column=2, sticky="e", padx=(6, 6), pady=2
    )
    view.scan_mod_scope_combo = view.ttk.Combobox(
        controls,
        textvariable=view.scan_mod_scope_var,
        values=(
            "Local owned mods (~/Zomboid/Workshop)",
            "Active Save's Mods (load order)",
            "All detected mods",
        ),
        state="readonly",
        width=34,
    )
    view.scan_mod_scope_combo.grid(row=1, column=3, columnspan=3, sticky="ew", pady=2)

    view.ttk.Label(controls, text="Category (scan)").grid(
        row=2, column=0, sticky="w", padx=(0, 6), pady=2
    )
    category_choices = list(CATEGORY_SCOPE_CHOICES)
    selected_category = view.category_scope_var.get()
    if selected_category not in category_choices:
        category_choices.append(selected_category)
    view.category_scope_combo = view.ttk.Combobox(
        controls,
        textvariable=view.category_scope_var,
        values=tuple(category_choices),
        state="readonly",
        width=18,
    )
    view.category_scope_combo.grid(row=2, column=1, sticky="w", pady=2)
    view.category_scope_combo.bind(
        "<<ComboboxSelected>>",
        lambda _event: view._on_category_scope_selected(),
    )

    cache_options = view.ttk.Frame(controls)
    cache_options.grid(row=2, column=2, columnspan=4, sticky="w", padx=(8, 0))
    view.ttk.Checkbutton(
        cache_options, text="Use cache", variable=view.use_cache_var
    ).pack(side="left")
    view.ttk.Checkbutton(
        cache_options, text="Refresh", variable=view.refresh_cache_var
    ).pack(side="left", padx=(10, 0))
    view.ttk.Label(
        cache_options, textvariable=view.mod_filter_count_var
    ).pack(side="left", padx=(14, 0))

    buttons = view.ttk.Frame(controls)
    buttons.grid(row=3, column=0, columnspan=6, sticky="w", pady=(8, 0))
    view.scan_button = view.ttk.Button(
        buttons, text="Scan selected scope / cache", command=view.scan
    )
    view.scan_button.pack(side="left")
    view.pz_catalog_button = view.ttk.Button(
        buttons, text="Load PZ catalog.b.bin", command=view.load_pz_catalog
    )
    view.pz_catalog_button.pack(side="left", padx=(6, 0))
    view.test_button = view.ttk.Button(
        buttons, text="Run self-test", command=view.self_test
    )
    view.test_button.pack(side="left", padx=6)
    view.clear_button = view.ttk.Button(
        buttons, text="Clear cache", command=view.clear_cache
    )
    view.clear_button.pack(side="left")
