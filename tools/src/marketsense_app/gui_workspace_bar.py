"""Compact 2-row top Active Source & Context Bar for the MarketSense Workbench.

Replaces the permanent 6-row Scan settings wall so Saves, Local PZ Catalog,
and Workshop Script Scans are equal first-class workspace sources.
"""

from __future__ import annotations

from typing import Any

LOCAL_CATALOG_LABEL = "Local PZ Catalog (catalog.b.bin + pending policy)"
WORKSHOP_SCAN_LABEL = "Workshop Script Scan (configure in Tab 5: Workshop Scanner & QA)"


def build_workspace_bar(view: Any, root: Any) -> None:
    """Build the compact 2-row Active Source & Context Bar at row 0 of root."""
    bar = view.ttk.Frame(root, padding=(8, 6, 8, 4))
    bar.grid(row=0, column=0, sticky="ew")
    bar.columnconfigure(1, weight=1)

    # Row 0: Active Source switcher + primary actions + exports + progress
    view.ttk.Label(
        bar, text="Active Source", font=("TkDefaultFont", 9, "bold")
    ).grid(row=0, column=0, sticky="w", padx=(0, 8))

    view.workspace_source_var = view.tk.StringVar(value=LOCAL_CATALOG_LABEL)
    view.workspace_source_combo = view.ttk.Combobox(
        bar,
        textvariable=view.workspace_source_var,
        values=(LOCAL_CATALOG_LABEL, WORKSHOP_SCAN_LABEL),
        state="readonly",
        width=48,
    )
    view.workspace_source_combo.grid(row=0, column=1, sticky="ew", padx=(0, 6))
    view.workspace_source_combo.bind(
        "<<ComboboxSelected>>",
        lambda _e: view._on_workspace_source_selected(),
    )

    actions = view.ttk.Frame(bar)
    actions.grid(row=0, column=2, sticky="e")

    view.reload_source_button = view.ttk.Button(
        actions, text="Reload", command=view.reload_active_source
    )
    view.reload_source_button.pack(side="left", padx=(0, 4))

    view.load_save_button = view.ttk.Button(
        actions, text="Browse Save…", command=view.browse_save_folder
    )
    view.load_save_button.pack(side="left", padx=(0, 4))

    view.compare_saves_top_button = view.ttk.Button(
        actions, text="Compare Saves…", command=view._compare_two_saves
    )
    view.compare_saves_top_button.pack(side="left", padx=(0, 8))

    view.save_button = view.ttk.Button(
        actions, text="Export JSON…", command=view.save_json, state="disabled"
    )
    view.save_button.pack(side="left", padx=(0, 4))

    view.csv_button = view.ttk.Button(
        actions, text="Export CSV…", command=view.save_csv, state="disabled"
    )
    view.csv_button.pack(side="left", padx=(0, 8))

    view.progress = view.ttk.Progressbar(
        actions, mode="indeterminate", length=110
    )
    view.progress.pack(side="left")

    # Row 1: Compact Live Context Strip + quick navigation shortcuts
    strip = view.ttk.Frame(bar)
    strip.grid(row=1, column=0, columnspan=3, sticky="ew", pady=(4, 0))
    strip.columnconfigure(0, weight=1)

    view.ttk.Label(
        strip, textvariable=view.loaded_save_var, anchor="w"
    ).grid(row=0, column=0, sticky="ew")

    quick = view.ttk.Frame(strip)
    quick.grid(row=0, column=1, sticky="e")
    view.ttk.Button(
        quick,
        text="Policy Studio",
        command=lambda: view.select_workspace_tab("Policy Studio"),
    ).pack(side="left", padx=(4, 0))
    view.ttk.Button(
        quick,
        text="Audit Economy",
        command=view.run_economy_audit_and_show,
    ).pack(side="left", padx=(4, 0))
    view.ttk.Button(
        quick,
        text="Workshop Scanner",
        command=lambda: view.select_workspace_tab("Workshop Scanner & QA"),
    ).pack(side="left", padx=(4, 0))
