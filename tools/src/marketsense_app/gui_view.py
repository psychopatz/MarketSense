"""Compatibility facade for modular MarketSense Workbench view construction."""

from __future__ import annotations

from typing import Any

from .gui_view_runtime import initialize_runtime
from .gui_view_tabs import bind_view_events, build_notebook
from .gui_workspace_bar import build_workspace_bar


def initialize_view(
    view: Any,
    root: Any,
    tk: Any,
    ttk: Any,
    scrolledtext: Any,
    filedialog: Any,
    messagebox: Any,
    simpledialog: Any,
    args: Any,
) -> None:
    """Compose runtime state, compact top source bar, 5-tab workbench, and bindings."""
    initialize_runtime(
        view,
        root,
        tk,
        ttk,
        scrolledtext,
        filedialog,
        messagebox,
        simpledialog,
        args,
    )
    build_workspace_bar(view, root)
    build_notebook(view, root, scrolledtext)
    bind_view_events(view, root)
