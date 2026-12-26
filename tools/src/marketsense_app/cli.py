"""Command-line orchestration for the MarketSense offline application."""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path

from .bridge import find_lua
from .config import (
    DEFAULT_CACHE_DIR,
    DEFAULT_GAME_VERSION,
    DEFAULT_INSPECTOR_SETTINGS_PATH,
    DEFAULT_RUNTIME_ITEMS_DIR,
    DEFAULT_SANDBOX_SETTINGS_PATH,
)
from .economy_audit import audit_economy, format_economy_audit
from .audit_slices import (
    export_audit_slices,
    format_invariants_report,
    format_live_shard_report,
    inspect_live_shard,
    verify_invariants,
)
from .evaluation import ScanOptions, evaluate
from .engine_runner import EngineOptions, run_engine
from .item_scope import load_item_types, normalize_item_types
from .parity_verify import (
    DEFAULT_PARITY_SNAPSHOT_PATH,
    format_parity_report,
    verify_live_parity,
)
from .policy_bridge import (
    compare_policies,
    decode_share_code,
    empty_policy,
    load_preset,
    load_pz_catalog_as_rows,
    reprice_rows,
    stage_pending_policy,
)
from .save_discovery import (
    compare_saves,
    diagnose_save,
    discover_saves,
    format_save_diagnosis,
    resolve_save,
)
from .reporting import (
    write_csv,
    write_heuristic_gap_report,
    write_low_confidence_report,
)
from .sandbox import SandboxSettingsError, load_sandbox_settings, load_sandbox_option_specs
from .terminal import print_terminal
from .testing import print_self_test, self_test
from .workshop_paths import default_roots


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="marketsense-offline",
        description=(
            "Run MarketSense against Project Zomboid Workshop item scripts "
            "without starting the game."
        )
    )
    parser.add_argument(
        "--workshop-root",
        action="append",
        type=Path,
        help="Workshop root; repeat for multiple roots. Defaults to Steam and ~/Zomboid/Workshop.",
    )
    parser.add_argument(
        "--mod",
        action="append",
        default=[],
        help="Only scan mods whose id, name, or Workshop id contains this value.",
    )
    parser.add_argument(
        "--category",
        default="",
        help=(
            "Audit one top-level category or Theme.* descriptor (for example "
            "Food or Theme.Swimwear) instead of the complete catalog; unknown "
            "scopes fall back to a full scan."
        ),
    )
    parser.add_argument(
        "--max-items",
        type=int,
        default=0,
        help="Evaluate at most this many unique items; 0 means all discovered items.",
    )
    parser.add_argument(
        "--item",
        action="append",
        default=[],
        help="Target an exact item full type; repeat or comma-separate for a focused run.",
    )
    parser.add_argument(
        "--items-file",
        type=Path,
        help="Read exact item full types from a JSON list/object or one-per-line text file.",
    )
    parser.add_argument(
        "--engine",
        action="store_true",
        help="Run targeted cases through a headless Project Zomboid script bootstrap.",
    )
    parser.add_argument(
        "--instance",
        action="store_true",
        help="In engine mode, also price a real InventoryItem instance.",
    )
    parser.add_argument(
        "--pz-root",
        type=Path,
        help="Project Zomboid install root for --engine; auto-detected when omitted.",
    )
    parser.add_argument(
        "--engine-timeout",
        type=float,
        default=300.0,
        help="Headless engine timeout in seconds (default: 300).",
    )
    parser.add_argument("--top", type=int, default=12, help="Rows shown in top/bottom tables.")
    parser.add_argument(
        "--confidence-threshold", type=float, default=0.5,
        help="Rows below this confidence appear in the low-confidence export (default: 0.5).",
    )
    parser.add_argument(
        "--low-confidence-out", type=Path,
        help="Write all low-confidence rows to .json, .jsonl, or .csv without flooding stdout.",
    )
    parser.add_argument(
        "--heuristic-gap-out", type=Path,
        help=(
            "Write all broad/default-bucket heuristic candidates to .json, .jsonl, "
            "or .csv without flooding stdout."
        ),
    )
    parser.add_argument(
        "--chunk-size", type=int, default=25,
        help="Rows per compact terminal chunk (default: 25).",
    )
    parser.add_argument(
        "--low-confidence-chunk", type=int, default=1,
        help="1-based low-confidence chunk shown in the terminal report (default: 1).",
    )
    parser.add_argument(
        "--availability-chunk", type=int, default=1,
        help="1-based uncertain/excluded availability chunk shown in the terminal report (default: 1).",
    )
    parser.add_argument(
        "--heuristic-gap-chunk", type=int, default=1,
        help="1-based generic/default-bucket candidate chunk shown in the terminal report (default: 1).",
    )
    parser.add_argument("--chart", choices=["all", "categories", "prices", "none"], default="all")
    parser.add_argument("--format", choices=["terminal", "json", "jsonl"], default="terminal")
    parser.add_argument("--csv-out", type=Path, help="Also write evaluated rows as CSV.")
    parser.add_argument(
        "--self-test",
        action="store_true",
        help="Run deterministic fixtures through the real MarketSense Lua evaluator.",
    )
    parser.add_argument("--lua", help="Lua executable; defaults to lua5.1, lua, or luajit.")
    parser.add_argument(
        "--game-root",
        type=Path,
        help="Project Zomboid install root or media/scripts directory for vanilla item inheritance.",
    )
    parser.add_argument(
        "--game-version",
        default=DEFAULT_GAME_VERSION,
        help="Game version ceiling (default: 42.23); each mod uses its highest compatible folder.",
    )
    parser.add_argument(
        "--no-base-game",
        action="store_true",
        help="Do not load installed vanilla item scripts before Workshop patches.",
    )
    parser.add_argument(
        "--availability",
        choices=("obtainable", "all", "uncertain", "excluded"),
        default="obtainable",
        help=(
            "Item availability list: obtainable (default), all, uncertain, or excluded. "
            "Obtainable requires loot/craft/forage/farm/fishing/animal evidence."
        ),
    )
    parser.add_argument(
        "--gui",
        action="store_true",
        help="Open the desktop GUI instead of printing the terminal report.",
    )
    parser.add_argument(
        "--console",
        action="store_true",
        help="Explicitly select the terminal report (useful with run.sh).",
    )
    parser.add_argument(
        "--cache-dir",
        type=Path,
        default=DEFAULT_CACHE_DIR,
        help=f"Result cache directory (default: {DEFAULT_CACHE_DIR}).",
    )
    parser.add_argument(
        "--no-cache",
        action="store_true",
        help="Always evaluate the scan and do not read or write cached results.",
    )
    parser.add_argument(
        "--refresh-cache",
        action="store_true",
        help="Evaluate the scan even when cached results exist, then replace the cache.",
    )
    parser.add_argument(
        "--sandbox-config", type=Path, default=DEFAULT_SANDBOX_SETTINGS_PATH,
        help=f"JSON sandbox override file (default: {DEFAULT_SANDBOX_SETTINGS_PATH}).",
    )
    parser.add_argument(
        "--settings-config", type=Path, default=DEFAULT_INSPECTOR_SETTINGS_PATH,
        help=f"GUI path/settings file (default: {DEFAULT_INSPECTOR_SETTINGS_PATH}).",
    )
    parser.add_argument(
        "--from-pz-catalog",
        nargs="?",
        const=str(DEFAULT_RUNTIME_ITEMS_DIR),
        default=None,
        help=(
            "Load PZ's persisted PZS1 catalog.{a,b}.bin directly (<0.5s) instead of "
            "scanning Workshop scripts. Optional directory path."
        ),
    )
    parser.add_argument(
        "--preset",
        default=None,
        help="Apply a MarketSense Economy Studio preset (name/slug in local/marketsense/presets or .json path).",
    )
    parser.add_argument(
        "--share-code",
        default=None,
        help="Apply a MarketSense MS1:... share code directly.",
    )
    parser.add_argument(
        "--compare-policy",
        nargs=2,
        metavar=("POLICY_A", "POLICY_B"),
        default=None,
        help="Compare two Economy Studio presets, JSON files, built-in preset names (standard/abundant/harsh), or MS1 share codes.",
    )
    parser.add_argument(
        "--stage-to-pz",
        action="store_true",
        help="Validate and write the active --preset / --share-code policy to local/marketsense/pending_policy.json for the next PZ world.",
    )
    parser.add_argument(
        "--audit-economy",
        action="store_true",
        help="Run declarative monotonicity, wear, B42 regression, and outlier anomaly checks over the evaluated catalog.",
    )
    parser.add_argument(
        "--list-saves",
        action="store_true",
        help="List all discovered PZ SP saves, MP servers, and PsychopatzCore world policy shards.",
    )
    parser.add_argument(
        "--save",
        default=None,
        help="Load and diagnose a specific PZ save (folder path, Mode/SaveName, save name, or world UUID).",
    )
    parser.add_argument(
        "--compare-saves",
        nargs=2,
        metavar=("SAVE_A", "SAVE_B"),
        default=None,
        help="Compare two saves' sandbox options, active mods, world policies, and resulting category prices.",
    )
    parser.add_argument(
        "--verify-live-parity",
        nargs="?",
        const=str(DEFAULT_PARITY_SNAPSHOT_PATH),
        default=None,
        help=(
            "Compare a live in-game live_parity_snapshot.json against the offline harness "
            "(matching exact activeMods, sandboxVars, and active Policy across 5 dimensions)."
        ),
    )
    parser.add_argument(
        "--review-progress",
        action="store_true",
        help="Show per-category 1-by-1 dataset review ledger progress.",
    )
    parser.add_argument(
        "--live-scan",
        action="store_true",
        help="Force --review-progress / --audit-economy / --verify-invariants to evaluate live scripts via the offline Lua engine instead of loading persisted PZ catalog.",
    )
    parser.add_argument(
        "--export-audit-slices",
        type=Path,
        default=None,
        help="Run the offline Lua engine and export compact price-ranked leaf slices per root category into this directory.",
    )
    parser.add_argument(
        "--record-ledger-batch",
        type=Path,
        default=None,
        help="Apply a JSON batch of 1-by-1 review verdicts to tools/.config/dataset-review-ledger.json.",
    )
    parser.add_argument(
        "--verify-invariants",
        action="store_true",
        help="Run structural economy and 50-tag taxonomy invariants against the evaluated catalog.",
    )
    parser.add_argument(
        "--inspect-live-shard",
        nargs="?",
        const="",
        default=None,
        help="Decode and audit a live PZ PZS1 catalog.{a,b}.bin shard directly (auto-detects newest shard when path omitted).",
    )
    parser.add_argument(
        "--export-triage",
        nargs="?",
        const="-",
        default=None,
        help="Export grouped flagged items from the dataset review ledger as JSON (stdout or file path).",
    )
    return parser.parse_args(argv)


def _resolve_cli_policy(lua: str, spec: str) -> dict:
    token = str(spec or "").strip()
    lower = token.casefold()
    builtin_map = {"standard": 1, "default": 1, "abundant": 2, "harsh": 3, "custom": 4}
    if lower in builtin_map:
        p = empty_policy(token.capitalize())
        p["global"]["economyPreset"] = builtin_map[lower]
        return p
    if token.startswith("MS1:"):
        decoded, _warnings = decode_share_code(lua, token)
        return decoded
    return load_preset(token, lua=lua)


def _print_policy_comparison(comparison: dict) -> None:
    print(
        f"Policy Comparison: {comparison['policyA']} ({comparison['fingerprintA']}) "
        f"vs {comparison['policyB']} ({comparison['fingerprintB']})"
    )
    print(
        f"Items: {comparison['totalItems']:,} total | {comparison['changedItems']:,} changed | "
        f"Blocked: {comparison['blockedA']} -> {comparison['blockedB']}"
    )
    print(f"{'Category':<14} {'Count':>6} {'Med A':>8} {'Med B':>8} {'Delta%':>8} {'Min B':>7} {'Max B':>7}")
    print("-" * 64)
    for row in comparison.get("categories") or []:
        print(
            f"{row['category']:<14} {row['count']:>6} {row['medianA']:>8.1f} "
            f"{row['medianB']:>8.1f} {row['medianDeltaPercent']:>+7.1f}% "
            f"{row['minB']:>7} {row['maxB']:>7}"
        )
    movers = comparison.get("topMovers") or []
    if movers:
        print("\nTop movers:")
        for m in movers[:15]:
            tag = " [BLOCKED]" if m["blockedB"] else (" [UNBLOCKED]" if m["blockedA"] else "")
            print(
                f"  {m['fullType']:<34} ${m['priceA']:>5} -> ${m['priceB']:>5} "
                f"({m['deltaPercent']:+.1f}%){tag}"
            )


def main(argv: list[str] | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)
    item_types = list(args.item)
    if args.items_file:
        try:
            item_types.extend(load_item_types(args.items_file))
        except (OSError, ValueError) as error:
            print(f"Invalid --items-file: {error}", file=sys.stderr)
            return 2
    item_types = list(normalize_item_types(item_types))
    if args.engine:
        if not item_types:
            print("--engine requires --item or --items-file.", file=sys.stderr)
            return 2
        if args.engine_timeout <= 0:
            print("--engine-timeout must be positive.", file=sys.stderr)
            return 2
        try:
            result = run_engine(
                EngineOptions(
                    item_types=tuple(item_types),
                    pz_root=args.pz_root,
                    instance=args.instance,
                    timeout_seconds=args.engine_timeout,
                )
            )
        except (OSError, RuntimeError, subprocess.TimeoutExpired) as error:
            print(f"MarketSense engine harness failed: {error}", file=sys.stderr)
            return 1
        if args.format == "jsonl":
            for row in result.rows:
                print(json.dumps(row, sort_keys=True))
        else:
            print(json.dumps({"metadata": result.metadata, "items": result.rows}, indent=2, sort_keys=True))
        return 0
    if not 0.0 <= args.confidence_threshold <= 1.0:
        print("--confidence-threshold must be between 0 and 1.", file=sys.stderr)
        return 2
    if (
        args.chunk_size < 1 or args.low_confidence_chunk < 1
        or args.availability_chunk < 1 or args.heuristic_gap_chunk < 1
    ):
        print(
            "--chunk-size, --low-confidence-chunk, --availability-chunk, "
            "and --heuristic-gap-chunk must be positive.",
            file=sys.stderr,
        )
        return 2
    if args.gui:
        from .gui import launch

        return launch(args)
    try:
        lua = find_lua(args.lua)
        if args.self_test:
            passed, checks = self_test(lua)
            if args.format == "json":
                print(json.dumps({"passed": passed, "checks": checks}, indent=2, sort_keys=True))
            elif args.format == "jsonl":
                for check in checks:
                    print(json.dumps(check, sort_keys=True))
            else:
                print_self_test(checks)
            return 0 if passed else 1
    except (OSError, RuntimeError, subprocess.TimeoutExpired) as error:
        print(f"MarketSense offline harness failed: {error}", file=sys.stderr)
        return 1

    try:
        sandbox_specs = load_sandbox_option_specs(args.game_version)
        sandbox_options = load_sandbox_settings(args.sandbox_config, sandbox_specs)
    except SandboxSettingsError as error:
        print(f"Invalid sandbox settings: {error}", file=sys.stderr)
        return 2

    active_policy = None
    try:
        if args.share_code:
            active_policy, _ = decode_share_code(lua, args.share_code)
        elif args.preset:
            active_policy = _resolve_cli_policy(lua, args.preset)
    except (OSError, ValueError, RuntimeError) as error:
        print(f"Invalid policy input: {error}", file=sys.stderr)
        return 2

    if args.verify_live_parity is not None:
        try:
            roots = tuple(
                root.expanduser().resolve()
                for root in (args.workshop_root or default_roots())
                if root.expanduser().is_dir()
            )
            report = verify_live_parity(
                lua,
                args.verify_live_parity,
                workshop_roots=roots,
                game_root=args.game_root,
                use_cache=not args.no_cache and not args.refresh_cache,
            )
            if args.format == "json":
                print(json.dumps(report, indent=2, sort_keys=True))
            else:
                print(format_parity_report(report))
            return 0 if report.get("status") == "match" else 1
        except (OSError, ValueError, RuntimeError) as error:
            print(f"Live parity verification failed: {error}", file=sys.stderr)
            return 2

    if args.record_ledger_batch is not None:
        from .review_ledger import record_ledger_batch

        try:
            rows_by_ft: dict[str, dict] = {}
            if args.from_pz_catalog is not None:
                catalog_dir = Path(args.from_pz_catalog)
                _, cat_rows, _ = load_pz_catalog_as_rows(
                    lua, catalog_dir, policy=active_policy, sandbox_options=sandbox_options,
                )
                rows_by_ft = {str(r.get("fullType") or ""): r for r in cat_rows if r.get("fullType")}
            result = record_ledger_batch(args.record_ledger_batch, rows_by_ft)
            if args.format == "json":
                print(json.dumps(result, indent=2, sort_keys=True))
            else:
                print(
                    f"Recorded ledger batch: updated={result['updated']}, cleared={result['cleared']}, "
                    f"totalEntries={result['totalEntries']} -> {result['ledgerPath']}"
                )
            return 0
        except (OSError, ValueError, RuntimeError) as error:
            print(f"Record ledger batch failed: {error}", file=sys.stderr)
            return 1

    if args.export_audit_slices is not None or args.verify_invariants:
        try:
            if args.from_pz_catalog is not None and not args.live_scan:
                catalog_dir = Path(args.from_pz_catalog)
                _, rows, _ = load_pz_catalog_as_rows(
                    lua,
                    catalog_dir,
                    policy=active_policy,
                    sandbox_options=sandbox_options,
                    confidence_threshold=args.confidence_threshold,
                )
            else:
                roots = [root.expanduser().resolve() for root in (args.workshop_root or default_roots())]
                roots = [root for root in roots if root.is_dir()]
                avail_filter = args.availability
                if args.export_audit_slices is not None and "--availability" not in (sys.argv[1:] if argv is None else argv):
                    avail_filter = "all"
                _, rows = evaluate(
                    lua,
                    ScanOptions(
                        workshop_roots=tuple(roots),
                        filters=tuple(args.mod),
                        game_version=args.game_version,
                        game_root=args.game_root,
                        no_base_game=args.no_base_game,
                        max_items=args.max_items,
                        cache_dir=args.cache_dir,
                        use_cache=not args.no_cache,
                        refresh_cache=args.refresh_cache,
                        confidence_threshold=args.confidence_threshold,
                        sandbox_options=sandbox_options,
                        availability_filter=avail_filter,
                        category_filter=args.category,
                        item_types=tuple(item_types),
                    ),
                )
            exit_code = 0
            if args.export_audit_slices is not None:
                slice_summary = export_audit_slices(rows, args.export_audit_slices)
                if args.format == "json":
                    print(json.dumps(slice_summary, indent=2, sort_keys=True))
                else:
                    print(
                        f"Exported {slice_summary['totalItems']:,} items across "
                        f"{slice_summary['categoryCount']} categories -> {slice_summary['outputDir']}"
                    )
                    for c in slice_summary["categories"]:
                        print(
                            f"  {c['category']:<14} n={c['count']:>5} leaves={c['leafCount']:>3} "
                            f"${c['minPrice']:>4} / med=${c['medianPrice']:>6.1f} / ${c['maxPrice']:>5} "
                            f"sat={c['saturatedPercent']:>5.1f}% exp={c['craftExploitCount']}"
                        )
            if args.verify_invariants:
                inv_report = verify_invariants(rows)
                if args.format == "json":
                    print(json.dumps(inv_report, indent=2, sort_keys=True))
                else:
                    print(format_invariants_report(inv_report))
                if inv_report["status"] != "pass":
                    exit_code = 1
            return exit_code
        except (OSError, ValueError, RuntimeError) as error:
            print(f"MarketSense audit/invariants failed: {error}", file=sys.stderr)
            return 1

    if args.review_progress or args.export_triage is not None:
        from .review_ledger import (
            build_flagged_triage_report,
            format_review_progress_text,
            load_review_ledger,
            review_progress,
        )

        try:
            if args.live_scan:
                roots = [root.expanduser().resolve() for root in (args.workshop_root or default_roots())]
                roots = [root for root in roots if root.is_dir()]
                _, rows = evaluate(
                    lua,
                    ScanOptions(
                        workshop_roots=tuple(roots),
                        filters=tuple(args.mod),
                        game_version=args.game_version,
                        game_root=args.game_root,
                        no_base_game=args.no_base_game,
                        max_items=args.max_items,
                        cache_dir=args.cache_dir,
                        use_cache=not args.no_cache,
                        refresh_cache=args.refresh_cache,
                        confidence_threshold=args.confidence_threshold,
                        sandbox_options=sandbox_options,
                        availability_filter=args.availability,
                        category_filter=args.category,
                        item_types=tuple(item_types),
                    ),
                )
            else:
                catalog_dir = Path(args.from_pz_catalog or str(DEFAULT_RUNTIME_ITEMS_DIR))
                _summary, rows, _ = load_pz_catalog_as_rows(
                    lua,
                    catalog_dir,
                    policy=active_policy,
                    sandbox_options=sandbox_options,
                    confidence_threshold=args.confidence_threshold,
                )
            ledger = load_review_ledger()
            if args.export_triage is not None:
                report = build_flagged_triage_report(rows, ledger)
                encoded = json.dumps(report, indent=2, sort_keys=True)
                if args.export_triage == "-":
                    print(encoded)
                else:
                    out_p = Path(args.export_triage).expanduser().resolve()
                    out_p.write_text(encoded + "\n", encoding="utf-8")
                    print(
                        f"Wrote {report['totalFlagged']} flagged items ({report['groupCount']} groups) to {out_p}",
                        file=sys.stderr,
                    )
            if args.review_progress:
                prog = review_progress(rows, ledger)
                if args.format == "json":
                    print(json.dumps(prog, indent=2, sort_keys=True))
                else:
                    print(format_review_progress_text(prog))
            return 0
        except (OSError, ValueError, RuntimeError) as error:
            print(f"Dataset review ledger failed: {error}", file=sys.stderr)
            return 1

    if args.inspect_live_shard is not None:
        try:
            shard_arg = args.inspect_live_shard if args.inspect_live_shard != "" else None
            report = inspect_live_shard(lua, shard_arg, top_n=max(1, args.top))
            if args.format == "json":
                print(json.dumps(report, indent=2, sort_keys=True))
            else:
                print(format_live_shard_report(report))
            return 0
        except (OSError, RuntimeError, FileNotFoundError) as error:
            print(f"Live shard inspection failed: {error}", file=sys.stderr)
            return 1

    if args.list_saves:
        saves = discover_saves(game_version=args.game_version)
        if args.format == "json":
            payload = [diagnose_save(rec) for rec in saves]
            print(json.dumps(payload, indent=2, sort_keys=True))
        else:
            print(f"Discovered {len(saves)} Project Zomboid save(s) / server config(s):")
            for rec in saves:
                uuid_str = rec.world_uuid or "no-world-uuid"
                pol_str = (
                    (rec.policy.get("meta") or {}).get("name", "Custom")
                    if isinstance(rec.policy, dict)
                    else "none"
                )
                print(
                    f"  {rec.save_id:<36} kind={rec.kind:<12} uuid={uuid_str:<29} "
                    f"mods={len(rec.mods):<3} active_sb={len(rec.sandbox_active)} "
                    f"legacy_sb={len(rec.sandbox_legacy):<3} policy={pol_str}"
                )
        return 0

    if args.compare_saves:
        try:
            save_a = resolve_save(args.compare_saves[0], game_version=args.game_version)
            save_b = resolve_save(args.compare_saves[1], game_version=args.game_version)
            catalog_dir = Path(args.from_pz_catalog or str(DEFAULT_RUNTIME_ITEMS_DIR))
            comparison = compare_saves(lua, save_a, save_b, runtime_dir=catalog_dir)
            if args.format == "json":
                print(json.dumps(comparison, indent=2, sort_keys=True))
            else:
                print(format_save_diagnosis(comparison["saveA"]))
                print()
                print(format_save_diagnosis(comparison["saveB"]))
                print()
                if comparison["modsOnlyInA"] or comparison["modsOnlyInB"]:
                    print(f"Mods only in A: {', '.join(comparison['modsOnlyInA']) or 'none'}")
                    print(f"Mods only in B: {', '.join(comparison['modsOnlyInB']) or 'none'}")
                print(f"Sandbox differences: {len(comparison['sandboxDiffs'])} key(s)")
                for k, v in list(comparison["sandboxDiffs"].items())[:15]:
                    print(f"  {k}: A={v['saveA']!r}  vs  B={v['saveB']!r}")
                print()
                _print_policy_comparison(comparison["priceComparison"])
            return 0
        except (OSError, ValueError, RuntimeError) as error:
            print(f"Save comparison failed: {error}", file=sys.stderr)
            return 1

    save_record = None
    save_diagnosis = None
    if args.save:
        try:
            save_record = resolve_save(args.save, game_version=args.game_version)
            catalog_dir = Path(args.from_pz_catalog or str(DEFAULT_RUNTIME_ITEMS_DIR))
            save_diagnosis = diagnose_save(save_record, runtime_dir=catalog_dir)
            if save_record.sandbox_active:
                sandbox_options = dict(sandbox_options)
                sandbox_options.update(save_record.sandbox_active)
            if active_policy is None:
                active_policy = save_record.effective_policy()
        except (OSError, ValueError, RuntimeError) as error:
            print(f"Failed to load save {args.save!r}: {error}", file=sys.stderr)
            return 2

    if args.stage_to_pz:
        if active_policy is None:
            print("--stage-to-pz requires --preset, --share-code, or --save.", file=sys.stderr)
            return 2
        staged_path, clean = stage_pending_policy(lua, active_policy)
        print(
            f"Staged policy '{(clean.get('meta') or {}).get('name', 'Custom')}' to {staged_path}",
            file=sys.stderr,
        )
        if not args.from_pz_catalog and not args.compare_policy and not args.workshop_root and not args.save:
            return 0

    if (
        args.from_pz_catalog is not None
        or args.compare_policy is not None
        or args.audit_economy
        or save_record is not None
    ):
        try:
            catalog_dir = Path(args.from_pz_catalog or str(DEFAULT_RUNTIME_ITEMS_DIR))
            summary, rows, _ = load_pz_catalog_as_rows(
                lua,
                catalog_dir,
                policy=active_policy,
                sandbox_options=sandbox_options,
                confidence_threshold=args.confidence_threshold,
                world_gen_seed=save_record.world_seed if save_record is not None else None,
            )
            if save_diagnosis is not None:
                summary["saveDiagnosis"] = save_diagnosis
            if args.compare_policy:
                policy_a = _resolve_cli_policy(lua, args.compare_policy[0])
                policy_b = _resolve_cli_policy(lua, args.compare_policy[1])
                comparison = compare_policies(lua, rows, policy_a, policy_b)
                if args.format == "json":
                    print(json.dumps(comparison, indent=2, sort_keys=True))
                else:
                    _print_policy_comparison(comparison)
                return 0
            if args.audit_economy:
                report = audit_economy(
                    rows,
                    lua=lua,
                    policy=active_policy,
                    sandbox_options=sandbox_options,
                )
                if save_diagnosis is not None:
                    report["saveDiagnosis"] = save_diagnosis
                if args.format == "json":
                    print(json.dumps(report, indent=2, sort_keys=True))
                else:
                    if save_diagnosis is not None:
                        print(format_save_diagnosis(save_diagnosis))
                        print()
                    print(format_economy_audit(report))
                return 1 if report["status"] == "fail" else 0
            if save_diagnosis is not None and args.format not in ("json", "jsonl") and not args.csv_out:
                print(format_save_diagnosis(save_diagnosis))
                print()
                prices = summary.get("prices") or {}
                print(
                    f"Effective Catalog Summary: {len(rows):,} items | "
                    f"min=${prices.get('min', 0):g} median=${prices.get('median', 0):g} "
                    f"max=${prices.get('max', 0):g}"
                )
                return 0
        except (OSError, ValueError, RuntimeError) as error:
            print(f"MarketSense PZS1 catalog evaluation failed: {error}", file=sys.stderr)
            return 1
    else:
        roots = [root.expanduser().resolve() for root in (args.workshop_root or default_roots())]
        roots = [root for root in roots if root.is_dir()]
        if not roots:
            print("No Workshop roots found. Use --workshop-root PATH.", file=sys.stderr)
            return 2
        try:
            summary, rows = evaluate(
                lua,
                ScanOptions(
                    workshop_roots=tuple(roots),
                    filters=tuple(args.mod),
                    game_version=args.game_version,
                    game_root=args.game_root,
                    no_base_game=args.no_base_game,
                    max_items=args.max_items,
                    cache_dir=args.cache_dir,
                    use_cache=not args.no_cache,
                    refresh_cache=args.refresh_cache,
                    confidence_threshold=args.confidence_threshold,
                    sandbox_options=sandbox_options,
                    availability_filter=args.availability,
                    category_filter=args.category,
                    item_types=tuple(item_types),
                ),
            )
            if active_policy is not None:
                repriced = reprice_rows(
                    lua,
                    rows,
                    policy=active_policy,
                    sandbox_options=sandbox_options,
                    include_baseline=True,
                )
                rows = repriced["rows"]
                summary["policy"] = {
                    "fingerprint": repriced.get("fingerprint"),
                    "name": (repriced.get("policy") or {}).get("meta", {}).get("name", "Custom"),
                    "diffCounts": repriced.get("diffCounts") or {},
                    "shareCode": repriced.get("shareCode") or "",
                }
        except (OSError, RuntimeError, subprocess.TimeoutExpired) as error:
            print(f"MarketSense offline harness failed: {error}", file=sys.stderr)
            return 1

    if args.csv_out:
        write_csv(args.csv_out.expanduser().resolve(), rows)
    if args.low_confidence_out:
        output_path = write_low_confidence_report(
            args.low_confidence_out, rows, args.confidence_threshold
        )
        print(
            f"Wrote {summary.get('low_confidence_count', 0)} low-confidence rows to {output_path}",
            file=sys.stderr,
        )
    if args.heuristic_gap_out:
        output_path = write_heuristic_gap_report(args.heuristic_gap_out, rows)
        print(
            f"Wrote {summary.get('heuristic_coverage', {}).get('candidate_count', 0)} "
            f"heuristic-gap candidates to {output_path}",
            file=sys.stderr,
        )
    if args.format == "json":
        print(json.dumps({"summary": summary, "items": rows}, indent=2, sort_keys=True))
    elif args.format == "jsonl":
        for row in rows:
            print(json.dumps(row, sort_keys=True))
    else:
        print_terminal(
            summary,
            rows,
            max(1, args.top),
            args.chart,
            args.confidence_threshold,
            args.chunk_size,
            args.low_confidence_chunk,
            args.availability_chunk,
            args.heuristic_gap_chunk,
        )
    return 0
