"""5-tab Workbench notebook layout and event bindings for the MarketSense GUI."""

from __future__ import annotations

from typing import Any

from .gui_view_controls import build_scan_controls


def build_notebook(view: Any, root: Any, scrolledtext: Any) -> None:
    """Build the 5 top-level Workbench tabs + nested Scanner & QA sub-notebook."""
    view.notebook = view.ttk.Notebook(root)
    view.notebook.grid(row=1, column=0, sticky="nsew", padx=8, pady=4)

    # 1. Primary Hub: Saves & Server Diagnosis
    view._build_saves_tab()
    # 2. Offline Economy Policy & Presets Studio
    view._build_sandbox()
    # 3. Item Browser, Delta View & Live Instance Simulator
    view._build_items()
    # 4. Macro Economy Overview & Invariant Audit
    view._build_overview()

    # 5. Workshop Script Scanner & Mod Developer QA
    view.scanner_qa_frame = view.ttk.Frame(view.notebook, padding=8)
    view.notebook.add(view.scanner_qa_frame, text="Workshop Scanner & QA")
    build_scan_controls(view, view.scanner_qa_frame)

    view.qa_notebook = view.ttk.Notebook(view.scanner_qa_frame)
    view.qa_notebook.pack(fill="both", expand=True)
    view._build_mods(parent_notebook=view.qa_notebook)
    view._build_availability_overview(parent_notebook=view.qa_notebook)
    view._build_review(parent_notebook=view.qa_notebook)
    view._build_runtime_verification(parent_notebook=view.qa_notebook)
    view._build_low_confidence(parent_notebook=view.qa_notebook)
    view._build_heuristic_gaps(parent_notebook=view.qa_notebook)
    view.log = scrolledtext.ScrolledText(
        view.qa_notebook, wrap="none", state="disabled"
    )
    view.qa_notebook.add(view.log, text="Diagnostics")
    view._append_log(view._sandbox_audit_log())

    view.status_var = view.tk.StringVar(
        value="Ready — loading discovered saves & catalog…"
    )
    view.ttk.Label(root, textvariable=view.status_var, anchor="w").grid(
        row=2, column=0, sticky="ew", padx=10, pady=(2, 8)
    )


def bind_view_events(view: Any, root: Any) -> None:
    """Attach preference, filtering, close, watcher, and smart startup events."""
    for variable in (
        view.workshop_var,
        view.mod_filter_var,
        view.category_scope_var,
        view.version_var,
        view.game_root_var,
        view.max_items_var,
        view.no_base_var,
        view.use_cache_var,
        view.availability_var,
    ):
        variable.trace_add(
            "write", lambda *_args: view._queue_save_preferences()
        )
    view.workshop_var.trace_add(
        "write", lambda *_args: view._queue_mod_filter_refresh()
    )
    view.version_var.trace_add(
        "write",
        lambda *_args: root.title(
            f"MarketSense Workbench — Project Zomboid "
            f"{view.version_var.get().strip() or '42.23'}"
        ),
    )
    view.game_root_var.trace_add(
        "write", lambda *_args: view._mark_game_root_explicit()
    )
    view.max_items_var.trace_add(
        "write", lambda *_args: view._queue_view_filter_refresh()
    )
    view.no_base_var.trace_add(
        "write", lambda *_args: view._apply_view_filters()
    )
    view._refresh_mod_filter_choices()
    if hasattr(view, "refresh_discovered_saves"):
        view.refresh_discovered_saves()
    root.protocol("WM_DELETE_WINDOW", view._close)
    root.after(80, view._restore_initial_workspace)
    if hasattr(view, "_start_mod_storage_watcher"):
        root.after(2500, view._start_mod_storage_watcher)
