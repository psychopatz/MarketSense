"""Persistent 1-by-1 Dataset Review Ledger and human-readable Price-Math Breakdown.

Supports systematic category-by-category dataset refinement inside the MarketSense
Workbench without losing progress across sessions, and exports flagged items
grouped by (verdict, category, subcategory, detector, resolver) so fixes target
classifier rules and heuristic weights rather than one-off item overrides.
"""

from __future__ import annotations

import json
import os
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from .config import DEFAULT_REVIEW_LEDGER_PATH
from .gui_item_model import category_metadata
from .review import review_row

LEDGER_SCHEMA = "MarketSense.DatasetReviewLedger"
LEDGER_VERSION = 1

VERDICT_LABELS: dict[str, str] = {
    "approved": "✓ Approved",
    "mistagged": "⚑ Mistagged",
    "overpriced": "↑ Overpriced",
    "underpriced": "↓ Underpriced",
    "needs_rule": "⚙ Needs Rule",
}

VALID_VERDICTS: tuple[str, ...] = tuple(VERDICT_LABELS.keys())

# Recommended audit order: smallest / highest-leverage root categories first.
AUDIT_CATEGORY_ORDER: tuple[str, ...] = (
    "Medical",
    "Beverage",
    "Liquid",
    "Electronics",
    "Tool",
    "Misc",
    "Building",
    "Container",
    "Resource",
    "Literature",
    "Weapon",
    "Food",
    "Clothing",
)


def empty_ledger() -> dict[str, Any]:
    return {
        "schema": LEDGER_SCHEMA,
        "version": LEDGER_VERSION,
        "updatedAt": "",
        "entries": {},
    }


def load_review_ledger(path: Path | str | None = None) -> dict[str, Any]:
    target = Path(path or DEFAULT_REVIEW_LEDGER_PATH).expanduser()
    if not target.is_file():
        return empty_ledger()
    try:
        raw = json.loads(target.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return empty_ledger()
    if not isinstance(raw, dict) or not isinstance(raw.get("entries"), dict):
        return empty_ledger()
    clean_entries: dict[str, dict[str, Any]] = {}
    for ft, entry in raw["entries"].items():
        if not isinstance(entry, dict):
            continue
        verdict = str(entry.get("verdict") or "").strip().lower()
        if verdict not in VERDICT_LABELS:
            continue
        clean_entries[str(ft)] = {
            "verdict": verdict,
            "note": str(entry.get("note") or ""),
            "updatedAt": str(entry.get("updatedAt") or ""),
            "snapshot": entry.get("snapshot") if isinstance(entry.get("snapshot"), dict) else {},
        }
    return {
        "schema": LEDGER_SCHEMA,
        "version": LEDGER_VERSION,
        "updatedAt": str(raw.get("updatedAt") or ""),
        "entries": clean_entries,
    }


def save_review_ledger(
    ledger: dict[str, Any],
    path: Path | str | None = None,
) -> Path:
    target = Path(path or DEFAULT_REVIEW_LEDGER_PATH).expanduser().resolve()
    target.parent.mkdir(parents=True, exist_ok=True)
    payload = {
        "schema": LEDGER_SCHEMA,
        "version": LEDGER_VERSION,
        "updatedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "entries": dict(ledger.get("entries") or {}),
    }
    tmp = target.with_name(f".{target.name}.{os.getpid()}.tmp")
    tmp.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    tmp.replace(target)
    return target


def set_review_verdict(
    ledger: dict[str, Any],
    row: dict[str, Any],
    verdict: str,
    note: str | None = None,
) -> dict[str, Any]:
    verdict_key = str(verdict or "").strip().lower()
    if verdict_key not in VERDICT_LABELS:
        raise ValueError(f"Unsupported review verdict: {verdict!r}")
    full_type = str(row.get("fullType") or "").strip()
    if not full_type:
        raise ValueError("Row is missing fullType")

    entries = ledger.setdefault("entries", {})
    existing = entries.get(full_type) if isinstance(entries.get(full_type), dict) else {}
    final_note = existing.get("note", "") if note is None else str(note).strip()
    entry = {
        "verdict": verdict_key,
        "note": final_note,
        "updatedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "snapshot": {
            "category": str(row.get("category") or ""),
            "subcategory": str(row.get("subcategory") or ""),
            "leaf": str(row.get("leaf") or ""),
            "primary": str(row.get("primary") or ""),
            "tags": list(row.get("tags") or []),
            "price": row.get("price"),
            "baselinePrice": row.get("baselinePrice"),
            "intrinsicScore": row.get("intrinsicScore")
            if row.get("intrinsicScore") is not None
            else row.get("rawScore", row.get("basePrice")),
            "detector": str(row.get("detector") or ""),
            "resolver": str(row.get("resolver") or ""),
        },
    }
    entries[full_type] = entry
    return entry


def clear_review_verdict(ledger: dict[str, Any], full_type: str) -> bool:
    entries = ledger.get("entries")
    if isinstance(entries, dict) and full_type in entries:
        del entries[full_type]
        return True
    return False


def record_ledger_batch(
    batch_source: Path | str | dict[str, Any] | list[dict[str, Any]],
    rows_by_ft: dict[str, dict[str, Any]] | None = None,
    ledger_path: Path | str | None = None,
) -> dict[str, Any]:
    """Apply a batch of review verdicts and persist dataset-review-ledger.json."""
    if isinstance(batch_source, (Path, str)):
        raw = json.loads(Path(batch_source).expanduser().resolve().read_text(encoding="utf-8"))
    else:
        raw = batch_source

    items: list[dict[str, Any]] = []
    if isinstance(raw, list):
        items = [x for x in raw if isinstance(x, dict)]
    elif isinstance(raw, dict):
        if isinstance(raw.get("verdicts"), list):
            items = [x for x in raw["verdicts"] if isinstance(x, dict)]
        elif isinstance(raw.get("entries"), list):
            items = [x for x in raw["entries"] if isinstance(x, dict)]
        else:
            for ft, val in raw.items():
                if isinstance(val, str):
                    items.append({"fullType": ft, "verdict": val})
                elif isinstance(val, dict):
                    items.append({"fullType": ft, **val})

    ledger = load_review_ledger(ledger_path)
    lookup = rows_by_ft or {}
    updated = 0
    cleared = 0
    for rec in items:
        ft = str(rec.get("fullType") or "").strip()
        if not ft:
            continue
        verdict = str(rec.get("verdict") or "").strip().lower()
        if verdict in ("clear", "none", ""):
            if clear_review_verdict(ledger, ft):
                cleared += 1
            continue
        row = lookup.get(ft) or {"fullType": ft}
        note = rec.get("note")
        set_review_verdict(ledger, row, verdict, note=None if note is None else str(note))
        updated += 1

    saved_path = save_review_ledger(ledger, ledger_path)
    return {
        "updated": updated,
        "cleared": cleared,
        "totalEntries": len(ledger.get("entries") or {}),
        "ledgerPath": str(saved_path),
    }


def verdict_badge(entry: dict[str, Any] | None) -> str:
    if not isinstance(entry, dict):
        return "—"
    label = VERDICT_LABELS.get(str(entry.get("verdict") or ""), "—")
    if entry.get("note"):
        return f"{label} *"
    return label


def review_progress(
    rows: list[dict[str, Any]],
    ledger: dict[str, Any],
) -> dict[str, Any]:
    entries = ledger.get("entries") if isinstance(ledger.get("entries"), dict) else {}
    by_cat: dict[str, dict[str, int]] = defaultdict(
        lambda: {"total": 0, "approved": 0, "flagged": 0, "remaining": 0}
    )
    total = 0
    approved = 0
    flagged = 0
    verdict_counts: dict[str, int] = defaultdict(int)

    for row in rows:
        ft = str(row.get("fullType") or "")
        if not ft:
            continue
        cat = str(row.get("category") or "Misc")
        total += 1
        bucket = by_cat[cat]
        bucket["total"] += 1
        entry = entries.get(ft)
        if isinstance(entry, dict) and entry.get("verdict") in VERDICT_LABELS:
            v = str(entry["verdict"])
            verdict_counts[v] += 1
            if v == "approved":
                approved += 1
                bucket["approved"] += 1
            else:
                flagged += 1
                bucket["flagged"] += 1
        else:
            bucket["remaining"] += 1

    ordered_cats: list[dict[str, Any]] = []
    seen: set[str] = set()
    for cat in AUDIT_CATEGORY_ORDER:
        if cat in by_cat:
            ordered_cats.append({"category": cat, **by_cat[cat]})
            seen.add(cat)
    for cat in sorted(by_cat):
        if cat not in seen:
            ordered_cats.append({"category": cat, **by_cat[cat]})

    reviewed = approved + flagged
    pct = round((reviewed / total) * 100.0, 1) if total > 0 else 0.0
    return {
        "total": total,
        "reviewed": reviewed,
        "approved": approved,
        "flagged": flagged,
        "remaining": max(0, total - reviewed),
        "percentReviewed": pct,
        "verdictCounts": dict(sorted(verdict_counts.items())),
        "categories": ordered_cats,
    }


def build_flagged_triage_report(
    rows: list[dict[str, Any]],
    ledger: dict[str, Any],
) -> dict[str, Any]:
    """Group non-approved flagged items by rule surface so Lua rules can be fixed cleanly."""
    entries = ledger.get("entries") if isinstance(ledger.get("entries"), dict) else {}
    rows_by_ft = {str(r.get("fullType") or ""): r for r in rows if r.get("fullType")}

    groups: dict[tuple[str, str, str, str, str], list[dict[str, Any]]] = defaultdict(list)
    total_flagged = 0
    for ft, entry in sorted(entries.items()):
        verdict = str(entry.get("verdict") or "")
        if verdict == "approved" or verdict not in VERDICT_LABELS:
            continue
        total_flagged += 1
        live = rows_by_ft.get(ft)
        snap = entry.get("snapshot") if isinstance(entry.get("snapshot"), dict) else {}
        src = live if isinstance(live, dict) else snap
        category = str(src.get("category") or "Misc")
        subcategory = str(src.get("subcategory") or "General")
        detector = str(src.get("detector") or "pzs1-catalog")
        resolver = str(src.get("resolver") or "—")
        key = (verdict, category, subcategory, detector, resolver)
        groups[key].append({
            "fullType": ft,
            "verdict": verdict,
            "note": str(entry.get("note") or ""),
            "category": category,
            "subcategory": subcategory,
            "primary": str(src.get("primary") or ""),
            "tags": list(src.get("tags") or []),
            "price": src.get("price"),
            "baselinePrice": src.get("baselinePrice"),
            "intrinsicScore": src.get("intrinsicScore")
            if src.get("intrinsicScore") is not None
            else src.get("rawScore", src.get("basePrice")),
            "detector": detector,
            "resolver": resolver,
            "presentInCurrentView": live is not None,
        })

    grouped_list = [
        {
            "verdict": verdict,
            "category": category,
            "subcategory": subcategory,
            "detector": detector,
            "resolver": resolver,
            "count": len(items),
            "items": items,
        }
        for (verdict, category, subcategory, detector, resolver), items in sorted(
            groups.items(), key=lambda kv: (-len(kv[1]), kv[0])
        )
    ]
    return {
        "schema": "MarketSense.FlaggedTriageReport",
        "generatedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "totalFlagged": total_flagged,
        "groupCount": len(grouped_list),
        "groups": grouped_list,
    }


def format_review_progress_text(progress: dict[str, Any]) -> str:
    lines = [
        (
            f"Dataset Review Progress: {progress['reviewed']:,}/{progress['total']:,} "
            f"({progress['percentReviewed']:.1f}%) | "
            f"Approved: {progress['approved']:,} | Flagged: {progress['flagged']:,} | "
            f"Remaining: {progress['remaining']:,}"
        ),
        f"{'Category':<14} {'Total':>6} {'Appr':>6} {'Flag':>6} {'Left':>6} {'Done%':>7}",
        "-" * 50,
    ]
    for cat in progress.get("categories") or []:
        t = cat["total"]
        done_pct = ((cat["approved"] + cat["flagged"]) / t * 100.0) if t > 0 else 0.0
        lines.append(
            f"{cat['category']:<14} {t:>6} {cat['approved']:>6} "
            f"{cat['flagged']:>6} {cat['remaining']:>6} {done_pct:>6.1f}%"
        )
    return "\n".join(lines)


# ============================================================================
# Human-Readable Price-Math & Classification Breakdown
# ============================================================================

def _matching_policy_rules(row: dict[str, Any], policy: dict[str, Any] | None) -> list[str]:
    if not isinstance(policy, dict):
        return []
    hits: list[str] = []
    g = policy.get("global") if isinstance(policy.get("global"), dict) else {}
    if g:
        parts = [f"{k}={v}" for k, v in sorted(g.items()) if v is not None]
        if parts:
            hits.append("Global: " + ", ".join(parts))

    cat = str(row.get("category") or "")
    sub = str(row.get("subcategory") or "")
    cat_rule = (policy.get("categories") or {}).get(cat)
    if isinstance(cat_rule, dict) and cat_rule:
        hits.append(f"Category[{cat}]: " + ", ".join(f"{k}={v}" for k, v in sorted(cat_rule.items())))
    sub_key = f"{cat}.{sub}" if cat and sub else ""
    sub_rule = (policy.get("subcategories") or {}).get(sub_key)
    if isinstance(sub_rule, dict) and sub_rule:
        hits.append(f"Subcategory[{sub_key}]: " + ", ".join(f"{k}={v}" for k, v in sorted(sub_rule.items())))

    row_tags = set(str(t) for t in (row.get("expandedTags") or row.get("tags") or []) if t)
    for tag_key, rule in sorted((policy.get("tags") or {}).items()):
        if tag_key in row_tags and isinstance(rule, dict) and rule:
            hits.append(f"Tag[{tag_key}]: " + ", ".join(f"{k}={v}" for k, v in sorted(rule.items())))

    mod_candidates = {
        str(row.get("sourceModId") or ""),
        str(row.get("workshopMod") or ""),
        str(row.get("moduleName") or ""),
        str(row.get("origin") or ""),
    } - {""}
    for mod_key, rule in sorted((policy.get("mods") or {}).items()):
        if mod_key in mod_candidates and isinstance(rule, dict) and rule:
            hits.append(f"Mod[{mod_key}]: " + ", ".join(f"{k}={v}" for k, v in sorted(rule.items())))

    ft = str(row.get("fullType") or "")
    item_rule = (policy.get("items") or {}).get(ft)
    if isinstance(item_rule, dict) and item_rule:
        hits.append(f"Item[{ft}]: " + ", ".join(f"{k}={v}" for k, v in sorted(item_rule.items())))

    p_rules = policy.get("rules") if isinstance(policy.get("rules"), dict) else {}
    if ft in (p_rules.get("blacklist") or []):
        hits.append("Rule: BLACKLISTED in Active Policy")
    elif ft in (p_rules.get("whitelist") or []):
        hits.append("Rule: WHITELISTED in Active Policy")
    return hits


def format_price_math_breakdown(
    row: dict[str, Any],
    *,
    active_policy: dict[str, Any] | None = None,
    rule_state: dict[str, Any] | None = None,
    ledger_entry: dict[str, Any] | None = None,
) -> str:
    """Format a clear, scannable price-math and tagging breakdown for 1-by-1 auditing."""
    ft = str(row.get("fullType") or "<unknown>")
    display_name = str(row.get("displayName") or ft)
    hierarchy = row.get("hierarchy") if isinstance(row.get("hierarchy"), dict) else {}
    cat = str(row.get("category") or hierarchy.get("root") or "Misc")
    sub = str(row.get("subcategory") or hierarchy.get("subcategory") or "General")
    leaf = str(row.get("leaf") or hierarchy.get("leaf") or row.get("primary") or "")
    primary = str(row.get("primary") or "")
    mod_id = str(row.get("workshopMod") or row.get("sourceModId") or row.get("origin") or "Vanilla")

    avail = row.get("availability") if isinstance(row.get("availability"), dict) else {}
    avail_status = str(avail.get("status") or row.get("availabilityStatus") or "uncertain")
    avail_reason = str(avail.get("reason") or "")
    rev_status, rev_reason = review_row(row)

    meta = category_metadata(row)
    desc_parts = [f"{k.title()}={v}" for k, v in meta.items() if v]
    tags_list = [str(t) for t in (row.get("tags") or []) if t]

    score = row.get("intrinsicScore")
    if score is None:
        score = row.get("rawScore", row.get("basePrice"))
    price = row.get("price")
    base_price = row.get("baselinePrice", price)
    delta = row.get("deltaPrice")
    delta_pct = row.get("deltaPercent")
    base_stock = row.get("baseStock") if isinstance(row.get("baseStock"), dict) else {}
    stock = row.get("stock") if isinstance(row.get("stock"), dict) else {}

    verdict_str = verdict_badge(ledger_entry)
    note_str = str(ledger_entry.get("note") or "") if isinstance(ledger_entry, dict) else ""

    lines = [
        f"ITEM: {display_name} ({ft})   |   Mod: {mod_id}   |   Triage: {verdict_str}"
        + (f"  —  \"{note_str}\"" if note_str else ""),
        f"TAXONOMY: {cat} > {sub} > {leaf}   |   Primary: {primary or '—'}",
        f"DESCRIPTORS: {' · '.join(desc_parts) or 'none'}",
        f"TAGS: {', '.join(tags_list) or 'none'}",
        f"AVAILABILITY: {avail_status}" + (f" ({avail_reason})" if avail_reason else "")
        + f"   |   Auto-Check: {rev_status}" + (f" ({rev_reason})" if rev_reason else ""),
        "",
        "── PRICE MATH PIPELINE ───────────────────────────────────────────────────",
    ]

    heuristic = row.get("priceHeuristic") if isinstance(row.get("priceHeuristic"), dict) else {}
    model = heuristic.get("model") or row.get("source") or "pzs1-catalog"
    detector = row.get("detector") or "—"
    resolver = row.get("resolver") or "—"
    conf = row.get("confidence")
    conf_str = f"{float(conf):.2f}" if isinstance(conf, (int, float)) else "—"
    score_str = f"{float(score):.4f}" if isinstance(score, (int, float)) else "—"

    lines.append(
        f"  1. Intrinsic Score:  {score_str}   (model={model}, detector={detector}, resolver={resolver}, conf={conf_str})"
    )

    # Heuristic details / signals when available from full scan
    if heuristic:
        extra_bits = []
        for k in ("role", "state", "family", "form", "band", "min", "max", "ration", "hunger", "thirst"):
            if heuristic.get(k) not in (None, "", []):
                extra_bits.append(f"{k}={heuristic[k]}")
        if extra_bits:
            lines.append("     Heuristic vars:   " + ", ".join(extra_bits))

    vessel = row.get("vesselPricing") if isinstance(row.get("vesselPricing"), dict) else None
    if vessel:
        lines.append(
            f"     Vessel/Container: {vessel.get('vesselName') or vessel.get('vesselFullType') or '?'} "
            f"(state={vessel.get('vesselState') or '?'}, cap={vessel.get('capacity', 0)}, "
            f"wt={vessel.get('weight', 0)}, model={vessel.get('model') or '?'})"
        )
    if row.get("isActualLiquid") or row.get("fluidType"):
        lines.append(
            f"     Liquid/Fluid:     type={row.get('fluidType') or 'Liquid'} "
            f"cap={row.get('fluidCapacity', '?')} ratio={row.get('fluidFilledRatio', '?')}"
        )
    if row.get("foodState"):
        lines.append(f"     Food State:       {row.get('foodState')}")

    yield_res = row.get("yieldResolution") if isinstance(row.get("yieldResolution"), dict) else None
    if yield_res and yield_res.get("status") not in (None, "", "not_detected"):
        lines.append(
            f"     Bundle/Yield:     status={yield_res.get('status')} "
            f"method={yield_res.get('candidateMethod') or '—'} "
            f"recipe={yield_res.get('recipeName') or '—'} qty={yield_res.get('quantity') or '—'}"
        )

    # Step-by-step Lua priceAudit trace if present (emitted by full Workshop scans)
    audit_steps = row.get("priceAudit")
    if isinstance(audit_steps, list) and audit_steps:
        lines.append("  2. Lua Price Audit Steps:")
        for step in audit_steps[:16]:
            if isinstance(step, dict):
                sname = step.get("step") or step.get("name") or step.get("stage") or "step"
                val = step.get("value") if "value" in step else step.get("after", step.get("price", ""))
                note = step.get("reason") or step.get("detail") or step.get("note") or ""
                mult = step.get("multiplier") or step.get("factor")
                extras = []
                if mult is not None:
                    extras.append(f"×{mult}")
                if val != "":
                    extras.append(f"-> {val}")
                if note:
                    extras.append(f"({note})")
                lines.append(f"       • {sname}: {' '.join(extras)}")
            else:
                lines.append(f"       • {step}")
    else:
        lines.append(
            "  2. Lua Price Audit:  (Catalog-mode snapshot; run Workshop Scan in Tab 5 for per-step heuristic trace)"
        )

    base_s = f"{base_stock.get('min', '?')}–{base_stock.get('max', '?')}" if base_stock else "—"
    cur_s = f"{stock.get('min', '?')}–{stock.get('max', '?')}" if stock else "—"
    lines.append(f"  3. Standard Baseline: ${base_price}   |   Base Stock: {base_s}")

    policy_hits = _matching_policy_rules(row, active_policy)
    if policy_hits:
        lines.append("  4. Active Policy Modifiers:")
        for hit in policy_hits:
            lines.append(f"       • {hit}")
    else:
        lines.append("  4. Active Policy:     Default (no policy modifiers match this item)")

    delta_str = ""
    if row.get("policyBlocked"):
        delta_str = " [BLOCKED BY POLICY]"
    elif isinstance(delta, (int, float)) and delta != 0:
        pct_s = f" ({delta_pct:+.1f}%)" if isinstance(delta_pct, (int, float)) else ""
        delta_str = f"  ({int(delta):+d}{pct_s} vs Standard)"
    lines.append(
        f"  5. FINAL PRICE:       ${price}{delta_str}   |   Final Stock: {cur_s}   "
        f"(source={row.get('pricingSource') or 'intrinsic-cache'})"
    )

    if isinstance(rule_state, dict) and (rule_state.get("membership") or rule_state.get("override")):
        lines.append(
            f"  6. Rule Overlay:      membership={rule_state.get('membership') or 'none'} "
            f"override={json.dumps(rule_state.get('override') or {}, sort_keys=True)}"
        )

    return "\n".join(lines)
