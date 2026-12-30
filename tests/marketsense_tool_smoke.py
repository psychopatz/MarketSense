#!/usr/bin/env python3
"""Focused smoke tests for the packaged offline MarketSense application."""

from __future__ import annotations

import json
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools" / "src"))

from marketsense_app.cache import ResultCache, cache_key, clear_cache
from marketsense_app.availability import (
    availability_counts,
    build_acquisition_index,
)
from marketsense_app.bridge import find_lua, run_lua
from marketsense_app.evaluation import ScanOptions, load_cached_result, merge_scan_definitions
from marketsense_app.heuristics import heuristic_coverage, heuristic_gap
from marketsense_app.item_scope import (
    load_item_types,
    normalize_item_types,
    select_item_definitions,
)
from marketsense_app.gui_filters import filter_rows, view_summary
from marketsense_app.gui_items import ItemsMixin, category_metadata, metadata_label
from marketsense_app.gui_overview import OverviewMixin
from marketsense_app.lua_rules import (
    load_rules,
    remove_all_item_rules,
    remove_item_override,
    save_rules,
    set_item_override,
    set_membership_rule,
)
from marketsense_app.models import ItemDefinition, WorkshopMod
from marketsense_app.review import review_count, review_row, searchable_text
from marketsense_app.scan_scope import (
    CATEGORY_SCOPE_CHOICES,
    candidate_definitions,
    normalize_category_filter,
    row_matches_category,
)
from marketsense_app.scan_phases import emulate_pz_acquisition_flags
from marketsense_app.runtime_comparison import compare_harness_to_runtime
from marketsense_app.reporting import write_heuristic_gap_report, write_low_confidence_report
from marketsense_app.recipe_parser import (
    discover_tool_recipe_usage,
    discover_yield_recipes,
)
from marketsense_app.preferences import load_preferences, normalize_preferences, save_preferences
from marketsense_app.script_parser import parse_script
from marketsense_app.sandbox import (
    effective_sandbox_settings,
    load_sandbox_option_specs,
    load_sandbox_settings,
    recommended_sandbox_settings,
    sandbox_definition_audit,
    save_sandbox_settings,
)
from marketsense_app.workshop import discover_items, discover_mods, merge_definitions
from marketsense_app.workshop_paths import item_script_paths, pz_version_int
from marketsense_app.tile_parser import build_tile_property_index, parse_tile_definitions


def main() -> int:
    assert pz_version_int("42.20") == 42020
    assert pz_version_int("42") == 42000
    assert pz_version_int("42.1200") == 42999
    assert pz_version_int("not-a-version") == 0
    assert normalize_item_types(("Base.Axe, Base.Axe", " base.Berry ")) == (
        "Base.Axe", "base.Berry"
    )

    scope_mod = WorkshopMod(Path("scope-fixture"), "scope", "Scope", "Scope", "fixture")
    scope_food = ItemDefinition(
        "Base.ScopeFood", "Base", {"displayCategory": "Cooking"}, scope_mod, "food.txt"
    )
    scope_weapon = ItemDefinition(
        "Base.ScopeWeapon", "Base", {"displayCategory": "Weapon"}, scope_mod, "weapon.txt"
    )
    assert normalize_category_filter("all categories") == ""
    for theme in (
        "Theme.Swimwear", "Theme.GrowingSeason", "Theme.HuntingSeason",
        "Theme.FishingSeason", "Theme.Holiday",
    ):
        assert theme in CATEGORY_SCOPE_CHOICES
        assert normalize_category_filter(theme.lower()) == theme
    assert [item.full_type for item in candidate_definitions(
        [scope_food, scope_weapon], "Food"
    )] == ["Base.ScopeFood"]
    assert len(candidate_definitions([scope_food, scope_weapon], "Weapon")) == 2
    assert len(candidate_definitions([scope_food, scope_weapon], "Theme.Swimwear")) == 2
    assert row_matches_category(
        {"category": "Clothing", "themes": ["Summer", "Swimwear"]},
        "Theme.Swimwear",
    )
    assert row_matches_category(
        {"category": "Clothing", "expandedTags": ["Theme.Swimwear"]},
        "Theme.Swimwear",
    )
    assert row_matches_category(
        {"category": "Clothing", "descriptorEvidence": [{"tag": "Theme.Swimwear"}]},
        "Theme.Swimwear",
    )
    assert not row_matches_category(
        {"category": "Clothing", "themes": ["Summer"]}, "Theme.Swimwear"
    )
    assert len(candidate_definitions([scope_food, scope_weapon], "unknown")) == 2

    liquid_pricing_root = (
        ROOT / "Contents" / "mods" / "MarketSense" / "common" / "media"
        / "lua" / "shared" / "MarketSense" / "Pricing"
    )
    assert not (liquid_pricing_root / "MS_FluidPricing.lua").exists()
    assert not (liquid_pricing_root / "MS_LiquidPricing_Data.lua").exists()
    assert not (liquid_pricing_root / "MS_PricingConfig_Data.lua").exists()
    assert not (liquid_pricing_root / "MS_PricingConfig_Categories.lua").exists()
    versioned_pricing_root = (
        ROOT / "Contents" / "mods" / "MarketSense" / "42.23" / "media"
        / "lua" / "shared" / "MarketSense" / "Pricing"
    )
    assert not (versioned_pricing_root / "MS_RecipeConservation.lua").exists()
    sandbox_options = (
        ROOT / "Contents" / "mods" / "MarketSense" / "42.23" / "media"
        / "sandbox-options.txt"
    ).read_text(encoding="utf-8")
    assert "PriceResourceFuelValue" not in sandbox_options
    assert "PriceResourceMaterialValue" not in sandbox_options
    assert "PriceMiscValue" not in sandbox_options
    assert "option MarketSense.EconomyPreset" in sandbox_options
    assert "CategoryFoodPricePercent" not in sandbox_options

    with TemporaryDirectory(prefix="marketsense-tool-smoke-") as temp_dir:
        root = Path(temp_dir)
        direct = root / "direct" / "media" / "scripts"
        direct.mkdir(parents=True)
        (direct / "items.txt").write_text("module Test { item One { Type = Normal, } }", encoding="utf-8")
        paths, selected = item_script_paths(root / "direct", "42.20")
        assert selected == "direct" and len(paths) == 1

        versioned = root / "versioned"
        for version in ("42.15", "42.20", "42.21"):
            scripts = versioned / version / "media" / "scripts"
            scripts.mkdir(parents=True)
            (scripts / "items.txt").write_text(
                f"module Test {{ item {version.replace('.', '_')} {{ Type = Normal, }} }}",
                encoding="utf-8",
            )
        paths, selected = item_script_paths(versioned, "42.20")
        assert selected == "42.20" and len(paths) == 1

        first = versioned / "common" / "media" / "scripts"
        first.mkdir(parents=True)
        (first / "common.txt").write_text("module Test { item Common { Type = Normal, } }", encoding="utf-8")
        paths, selected = item_script_paths(versioned, "42.20")
        assert selected == "common+42.20" and len(paths) == 2

        parser_root = root / "parser" / "media" / "scripts"
        parser_root.mkdir(parents=True)
        parser_script = parser_root / "weapons.txt"
        parser_script.write_text(
            """module Base {
    item SpearCrafted {
        Type = Weapon,
        Categories = base:improvised;base:spear,
        SubCategory = Spear,
    }
}
""",
            encoding="utf-8",
        )
        parser_mod = WorkshopMod(parser_root.parent.parent, "base", "Base", "Base", "base")
        parsed_weapon = parse_script(parser_script, parser_mod)
        assert parsed_weapon[0].props["weaponCategories"] == "base:improvised;base:spear"

        item_file = root / "items.json"
        item_file.write_text(
            json.dumps({"items": ["Base.Axe", "Base.Axe", "Base.Berry"]}),
            encoding="utf-8",
        )
        assert load_item_types(item_file) == ("Base.Axe", "Base.Berry")
        selected, missing = select_item_definitions(
            [scope_food, scope_weapon], ("Base.ScopeWeapon", "Base.Missing")
        )
        assert [item.full_type for item in selected] == ["Base.ScopeWeapon"]
        assert missing == ["Base.Missing"]

        workshop = root / "workshop"
        narcotics = workshop / "123" / "mods" / "Narcotics"
        other = workshop / "456" / "mods" / "Other"
        for mod_root, mod_id in ((narcotics, "Narcotics"), (other, "Other")):
            scripts = mod_root / "media" / "scripts"
            scripts.mkdir(parents=True)
            (mod_root / "mod.info").write_text(
                f"id={mod_id}\nname={mod_id} Test\n", encoding="utf-8"
            )
            (scripts / "items.txt").write_text(
                f"module {mod_id} {{ item Sample {{ Type = Normal, }} }}",
                encoding="utf-8",
            )
        discovered_mods = discover_mods((workshop,))
        assert {mod.mod_id for mod in discovered_mods} == {"Narcotics", "Other"}
        all_mods, all_items, _all_files, _all_definitions = discover_items(
            (workshop,), [], "42.20"
        )
        selected_mods, selected_items, _selected_files, _selected_definitions = discover_items(
            (workshop,), ["Narcotics"], "42.20"
        )
        assert len(all_mods) == 2 and len(all_items) == 2
        assert [mod.mod_id for mod in selected_mods] == ["Narcotics"]
        assert set(selected_items) == {"Narcotics.Sample"}

        tile_file = root / "tile-mod" / "media" / "newtiledefinitions.tiles.txt"
        tile_file.parent.mkdir(parents=True)
        tile_file.write_text(
            """version = 1
tileset {
    file = test
    // test_0
    tile {
        CustomName = Light Round Table
        GenericCraftingSurface = true
        IsTable =
        Surface = 27
    }
}
""",
            encoding="utf-8",
        )
        parsed_tiles = parse_tile_definitions(tile_file)
        assert parsed_tiles["test_0"] == {
            "CustomName": "Light Round Table",
            "GenericCraftingSurface": True,
            "IsTable": True,
            "Surface": 27,
        }
        indexed_tiles, tile_sources = build_tile_property_index(
            None, (tile_file.parents[1],), "42.20"
        )
        assert indexed_tiles["test_0"]["IsTable"] is True and tile_sources

        media = root / "availability" / "media"
        scripts_root = media / "scripts"
        (media / "lua" / "server" / "Items").mkdir(parents=True)
        (media / "lua" / "shared" / "Foraging" / "Categories").mkdir(parents=True)
        (scripts_root / "generated" / "recipes").mkdir(parents=True)
        (media / "lua" / "server" / "Items" / "ProceduralDistributions.lua").write_text(
            'items = { "Looted", 100, "9mmClip", 10, }', encoding="utf-8"
        )
        (media / "lua" / "server" / "Items" / "Distributions.lua").write_text(
            'items = { "RareLoot", 1, "Looted", 10, "UnknownLoot", 100, }',
            encoding="utf-8",
        )
        (media / "lua" / "shared" / "Foraging" / "Categories" / "Fruit.lua").write_text(
            'type = "Base.Foraged",', encoding="utf-8"
        )
        (media / "lua" / "server" / "Traps").mkdir(parents=True)
        (media / "lua" / "server" / "Traps" / "TrapDefinition.lua").write_text(
            'rabbit.item = "Base.Trapped",', encoding="utf-8"
        )
        (scripts_root / "generated" / "recipes" / "recipes.txt").write_text(
            """module Base { craftRecipe MakeCrafted { outputs { item 1 Base.Crafted, } } }""",
            encoding="utf-8",
        )
        (scripts_root / "generated" / "recipes" / "yield.txt").write_text(
            """module Base {
    craftRecipe OpenEggCarton {
        inputs { item 1 Base.EggCarton flags[InheritFoodAge], }
        outputs { item 12 Base.Egg, }
    }
    craftRecipe OpenChanceBox {
        inputs { item 1 Base.ChanceBox, }
        outputs { item 1 Base.Egg chance:0.5, }
    }
    craftRecipe OpenVariableBox {
        inputs { item 1 Base.VariableBox, }
        outputs { item variable[1:2] Base.Egg, }
    }
}
""",
            encoding="utf-8",
        )
        (scripts_root / "generated" / "recipes" / "tool_usage.txt").write_text(
            """module Base {
    craftRecipe UseHammer {
        inputs { item 1 tags[base:hammer] mode:keep flags[MayDegradeLight], }
        outputs { item 1 Base.Crafted, }
    }
    craftRecipe ConsumeHammer {
        inputs { item 1 [Base.Hammer] mode:destroy, }
        outputs { item 1 Base.Crafted, }
    }
    craftRecipe InlineHammer { inputs { item 1 tags[base:hammer] mode:keep, } outputs { item 1 Base.Crafted, } }
}
""",
            encoding="utf-8",
        )
        availability_mod = WorkshopMod(media.parent, "base", "Base", "Base", "base")
        availability_definitions = {
            "Base.Looted": ItemDefinition("Base.Looted", "Base", {}, availability_mod, "looted.txt"),
            "Base.9mmClip": ItemDefinition("Base.9mmClip", "Base", {}, availability_mod, "ammo.txt"),
            "Base.Foraged": ItemDefinition("Base.Foraged", "Base", {}, availability_mod, "foraged.txt"),
            "Base.Trapped": ItemDefinition("Base.Trapped", "Base", {}, availability_mod, "trapped.txt"),
            "Base.Crafted": ItemDefinition("Base.Crafted", "Base", {}, availability_mod, "crafted.txt"),
            "Base.RareLoot": ItemDefinition("Base.RareLoot", "Base", {}, availability_mod, "rare_loot.txt"),
            "Base.DebugThing": ItemDefinition(
                "Base.DebugThing", "Base", {"displayCategory": "Hidden"}, availability_mod, "debug.txt"
            ),
        }
        yield_definitions = dict(availability_definitions)
        for full_type in (
            "Base.EggCarton", "Base.Egg", "Base.ChanceBox", "Base.VariableBox",
            "Base.RareLoot",
        ):
            yield_definitions[full_type] = ItemDefinition(
                full_type, "Base", {}, availability_mod, "yield.txt"
            )
        yield_definitions["Base.Hammer"] = ItemDefinition(
            "Base.Hammer", "Base", {"tags": ["base:hammer"]},
            availability_mod, "tool_usage.txt"
        )
        yield_index, yield_stats = discover_yield_recipes(
            scripts_root, (), "42.20", yield_definitions
        )
        assert yield_stats["recipeCount"] >= 1
        egg_yield = yield_index["Base.EggCarton"][0]
        assert egg_yield["recipe"] == "OpenEggCarton"
        assert egg_yield["outputs"][0] == {
            "fullType": "Base.Egg", "quantity": 12.0, "chance": 1.0,
            "maxQuantity": 12.0, "outputFlags": [], "inheritFoodAge": True,
            "resolution": "exact",
            "inputFlags": ["InheritFoodAge"],
        }
        assert yield_index["Base.ChanceBox"][0]["resolution"] == "probabilistic"
        assert yield_index["Base.VariableBox"][0]["resolution"] == "unresolved"
        tool_usage, tool_usage_stats = discover_tool_recipe_usage(
            scripts_root, (), "42.20", yield_definitions
        )
        assert tool_usage_stats["reusableInputCount"] >= 1
        hammer_usage = tool_usage["Base.Hammer"]
        reusable_record = next(
            record for record in hammer_usage if record["recipe"] == "UseHammer"
        )
        consumed_record = next(
            record for record in hammer_usage if record["recipe"] == "ConsumeHammer"
        )
        assert any(record["recipe"] == "InlineHammer" for record in hammer_usage)
        assert reusable_record["reusable"] is True
        assert reusable_record["selectorKind"] == "tags"
        assert consumed_record["reusable"] is False
        availability_index = build_acquisition_index(
            availability_definitions.values(), scripts_root, (), "42.20"
        )
        availability_records = availability_index.records(availability_definitions.values())
        assert availability_records["Base.Looted"]["status"] == "obtainable"
        assert availability_records["Base.9mmClip"]["status"] == "obtainable"
        assert availability_records["Base.Foraged"]["status"] == "obtainable"
        assert availability_records["Base.Crafted"]["status"] == "obtainable"
        assert availability_records["Base.Trapped"]["status"] == "obtainable"
        assert availability_records["Base.DebugThing"]["status"] == "excluded"
        assert availability_records["Base.9mmClip"]["rarity"] == "Rare"
        assert availability_records["Base.9mmClip"]["raritySource"] == "loot_distribution"
        assert availability_records["Base.9mmClip"]["rarityEvidence"]["weightedEntryCount"] == 1
        rare_loot = availability_records["Base.RareLoot"]
        assert rare_loot["rarity"] == "Rare"
        assert rare_loot["rarityEvidence"]["averageRelativeWeight"] < 0.02
        assert rare_loot["rarityEvidence"]["entryCount"] == 1
        projected = emulate_pz_acquisition_flags(
            list(availability_definitions.values()), availability_records,
        )
        projected_rows = run_lua(
            find_lua(None), projected, emitted_types={"Base.RareLoot"},
        )
        projected_rare = projected_rows[0]
        assert projected_rare["rarity"] == "Rare"
        assert projected_rare["rarityEvidence"]["source"] == "loot_distribution"
        assert availability_counts(availability_records.values()) == {
            "obtainable": 6, "uncertain": 0, "excluded": 1
        }
        cache_options = SimpleNamespace(
            filters=(), game_version="42.20", game_root=None, no_base_game=False,
            max_items=0, confidence_threshold=0.5, sandbox_options={},
            availability_filter="obtainable",
            item_types=(),
        )
        key_before = cache_key(
            str(root / "marketsense.lua"), cache_options,
            (media.parent,), scripts_root,
        )
        marker = media / "lua" / "server" / "Items" / "cache-marker.lua"
        marker.write_text('items = { "Looted", 11, }', encoding="utf-8")
        key_after = cache_key(
            str(root / "marketsense.lua"), cache_options,
            (media.parent,), scripts_root,
        )
        assert key_before != key_after
        targeted_options = SimpleNamespace(**vars(cache_options))
        targeted_options.item_types = ("Base.Axe",)
        assert cache_key(
            str(root / "marketsense.lua"), cache_options, (media.parent,), scripts_root,
        ) != cache_key(
            str(root / "marketsense.lua"), targeted_options, (media.parent,), scripts_root,
        )
        unscoped_options = ScanOptions(
            workshop_roots=(media.parent,), category_filter="",
        )
        scoped_options = ScanOptions(
            workshop_roots=(media.parent,), category_filter="Food",
        )
        lowercase_scoped_options = ScanOptions(
            workshop_roots=(media.parent,), category_filter="food",
        )
        assert cache_key(
            str(root / "marketsense.lua"), unscoped_options,
            (media.parent,), scripts_root,
        ) != cache_key(
            str(root / "marketsense.lua"), scoped_options,
            (media.parent,), scripts_root,
        )
        assert cache_key(
            str(root / "marketsense.lua"), scoped_options,
            (media.parent,), scripts_root,
        ) == cache_key(
            str(root / "marketsense.lua"), lowercase_scoped_options,
            (media.parent,), scripts_root,
        )
        progress_messages: list[str] = []
        no_root_options = ScanOptions(workshop_roots=(root / "missing",))
        assert load_cached_result(
            "lua", no_root_options, progress_messages.append
        ) is None
        assert progress_messages and "no exact lookup" in progress_messages[0]

    mod = WorkshopMod(Path("fixture"), "fixture", "Fixture", "Fixture", "fixture")
    base = ItemDefinition("Test.One", "Test", {"tags": ["Base"], "capacity": 1}, mod, "base.txt")
    overlay = ItemDefinition("Test.One", "Test", {"tags": ["Overlay"], "capacity": 2}, mod, "overlay.txt")
    merged = merge_definitions(base, overlay)
    assert merged.props == {"tags": ["Base", "Overlay"], "capacity": 2}
    assert merged.sources == ["base.txt", "overlay.txt"]
    vanilla_only = ItemDefinition("Test.Vanilla", "Test", {"capacity": 3}, mod, "vanilla.txt")
    scan_definitions = merge_scan_definitions(
        {base.full_type: base, vanilla_only.full_type: vanilla_only},
        {overlay.full_type: overlay},
    )
    assert set(scan_definitions) == {"Test.One", "Test.Vanilla"}
    assert scan_definitions["Test.One"].props["capacity"] == 2
    assert scan_definitions["Test.Vanilla"].props["capacity"] == 3

    assert review_row({
        "fullType": "Test.Safe", "category": "Food", "primary": "FoodStaple",
        "confidence": 0.9, "expandedTags": ["Food", "FoodStaple"],
    })[0] == "OK"
    flagged = {
        "fullType": "Test.Unknown", "category": "Misc", "primary": "Misc",
        "confidence": 0.2, "source": "root_fallback",
        "expandedTags": ["Misc"], "description": "unknown test item",
    }
    status, reason = review_row(flagged)
    assert status == "REVIEW"
    assert "fallback resolver" in reason and "low confidence" in reason
    assert review_row({
        "category": "Misc", "primary": "Memento", "confidence": 0.9,
        "expandedTags": ["Misc", "Memento"],
    })[0] == "OK"
    assert review_row({
        "category": "Misc", "primary": "Junk", "confidence": 0.9,
        "expandedTags": ["Misc", "Junk"],
    })[0] == "OK"
    assert review_count([flagged, {
        "category": "Tool", "primary": "ToolCraft", "confidence": 0.9,
        "expandedTags": ["Tool", "ToolCraft"],
    }]) == 1
    assert "unknown test item" in searchable_text(flagged)
    assert heuristic_gap({
        "fullType": "Base.Unknown", "category": "Misc", "subcategory": "General",
        "primary": "Misc", "detector": "RootArbiter", "resolver": "root_fallback",
        "confidence": 0.2,
    })["kind"] == "fallback"
    assert heuristic_gap({
        "fullType": "Base.Material", "category": "Resource", "subcategory": "Material",
        "primary": "MaterialButchering", "detector": "RootArbiter",
        "resolver": "root_fallback", "confidence": 0.9,
    }) is None
    assert heuristic_gap({
        "fullType": "Base.Bag", "category": "Container", "subcategory": "General",
        "primary": "Container", "detector": "Container", "resolver": "root_container",
        "confidence": 0.8,
    })["kind"] == "root_only"
    coverage = heuristic_coverage([
        flagged,
        {
            "fullType": "Base.Moveable", "category": "Building",
            "subcategory": "Moveable", "primary": "BuildingMoveable",
            "detector": "Building", "resolver": "root_building", "confidence": 0.78,
        },
    ], example_limit=1)
    assert coverage["candidate_count"] == 2
    assert coverage["examples"] and coverage["examples"][0]["fullType"]
    assert "loot/distribution" in searchable_text({
        "fullType": "Base.CannedLeek",
        "availability": {
            "status": "obtainable",
            "channelLabels": ["loot/distribution"],
        },
    })
    mismatch_status, mismatch_reason = review_row({
        "category": "Food", "primary": "FoodStaple", "confidence": 0.9,
        "expandedTags": ["Tool", "ToolCraft"],
    })
    assert mismatch_status == "REVIEW" and "absent from expanded tags" in mismatch_reason
    assert review_row({"error": "bridge failed"})[0] == "ERROR"
    assert review_row({
        "category": "Food", "primary": "Food", "confidence": 0.9,
        "yieldResolution": {"status": "probabilistic", "recipe": "OpenBox"},
    }) == ("REVIEW", "yield probabilistic (OpenBox)")

    descriptor_row = {
        "expandedTags": [
            "Weapon", "Quality.Standard", "Rarity.Rare",
            "Theme.Combat", "Origin.Vanilla",
        ],
    }
    assert category_metadata(descriptor_row) == {
        "quality": "Standard", "rarity": "Rare",
        "theme": "Combat", "origin": "Vanilla",
    }
    assert "Theme=Combat" in metadata_label(descriptor_row)
    assert ItemsMixin._item_rule_prefix({"membership": "blacklist", "override": {}}) == "(Blacklisted)"
    assert ItemsMixin._item_rule_prefix({"membership": "whitelist", "override": {"price": 10}}) == "(Whitelisted) (Overridden)"
    assert OverviewMixin._availability_filter_matches(
        "changed", "obtainable", {"membership": "blacklist", "override": {}}
    )
    assert OverviewMixin._availability_filter_matches(
        "overridden", "excluded", {"membership": None, "override": {"price": 99}}
    )
    assert not OverviewMixin._availability_filter_matches(
        "whitelisted", "obtainable", {"membership": "blacklist", "override": {}}
    )
    rule_state = {
        "Base.VanillaThing": {"membership": "blacklist", "override": {}},
        "Narcotics.CraftedThing": {"membership": None, "override": {"price": 99}},
    }

    cached_view_rows = [
        {
            "fullType": "Base.VanillaThing", "workshopMod": "Base",
            "availability": {"status": "obtainable"}, "price": 10,
            "category": "Tool", "primary": "ToolCraft", "confidence": 0.9,
        },
        {
            "fullType": "Narcotics.CraftedThing", "workshopMod": "Narcotics",
            "workshopName": "Narcotics Test",
            "availability": {"status": "obtainable"}, "price": 20,
            "category": "Misc", "primary": "Misc", "confidence": 0.7,
        },
        {
            "fullType": "Narcotics.UncertainThing", "workshopMod": "Narcotics",
            "workshopName": "Narcotics Test",
            "availability": {"status": "uncertain"}, "price": 30,
            "category": "Misc", "primary": "Misc", "confidence": 0.7,
        },
        {
            "fullType": "Other.ExcludedThing", "workshopMod": "Other",
            "workshopName": "Other Test",
            "availability": {"status": "excluded"}, "price": 40,
            "category": "Misc", "primary": "Misc", "confidence": 0.7,
        },
    ]
    assert len(filter_rows(cached_view_rows, "All items")) == 4
    assert len(filter_rows(cached_view_rows, "Obtainable only")) == 2
    assert len(filter_rows(cached_view_rows, "All items", ("Narcotics",))) == 2
    assert len(filter_rows(cached_view_rows, "Obtainable only", ("Narcotics",))) == 1
    assert len(filter_rows(cached_view_rows, "All items", (), True)) == 3
    assert [row["fullType"] for row in filter_rows(
        cached_view_rows, "Changed only", (), False, 0, rule_state
    )] == ["Base.VanillaThing", "Narcotics.CraftedThing"]
    assert [row["fullType"] for row in filter_rows(
        cached_view_rows, "Blacklisted only", (), False, 0, rule_state
    )] == ["Base.VanillaThing"]
    assert [row["fullType"] for row in filter_rows(
        cached_view_rows, "All items", (), False, 2
    )] == ["Base.VanillaThing", "Narcotics.CraftedThing"]
    master_summary = {
        "confidence_threshold": 0.5,
        "workshop_mods": 2,
        "mods": [],
        "cache": {"status": "hit"},
    }
    narrowed_summary = view_summary(
        master_summary, filter_rows(cached_view_rows, "Uncertain only"),
        cached_view_rows, "Uncertain only",
    )
    assert narrowed_summary["evaluated"] == 1
    assert narrowed_summary["prices"]["median"] == 30
    assert narrowed_summary["view_filtered_out"] == 3

    specs = load_sandbox_option_specs()
    assert len(specs) == 1
    assert specs[0].key == "EconomyPreset" and specs[0].default == 1
    effective = effective_sandbox_settings({"EconomyPreset": 3}, specs)
    assert effective["EconomyPreset"] == 3
    assert "PriceWeaponSpearValue" not in effective

    with TemporaryDirectory(prefix="marketsense-result-cache-") as temp_dir:
        cache = ResultCache(Path(temp_dir), "fixture-key")
        assert cache.load() is None
        cache.save({"evaluated": 1}, [{"fullType": "Test.One", "price": 2}])
        assert cache.load() == {
            "summary": {"evaluated": 1},
            "items": [{"fullType": "Test.One", "price": 2}],
        }
        assert clear_cache(Path(temp_dir)) == 1

    with TemporaryDirectory(prefix="marketsense-cache-lookup-") as temp_dir:
        root = Path(temp_dir) / "workshop"
        root.mkdir()
        lua_path = Path(temp_dir) / "lua"
        lua_path.write_text("-- fixture", encoding="utf-8")
        options = ScanOptions(
            workshop_roots=(root,), no_base_game=True,
            cache_dir=Path(temp_dir) / "cache", use_cache=True,
        )
        cache = ResultCache(
            options.cache_dir,
            cache_key(str(lua_path), options, (root,), None),
        )
        cache.save({"evaluated": 1}, [{"fullType": "Test.Cached", "price": 7}])
        cached = load_cached_result(str(lua_path), options)
        assert cached and cached[0]["cache"]["status"] == "hit"
        assert load_cached_result(
            str(lua_path), options.__class__(**{
                **options.__dict__, "refresh_cache": True,
            })
        ) is None

    with TemporaryDirectory(prefix="marketsense-preferences-") as temp_dir:
        settings_path = Path(temp_dir) / "inspector.json"
        saved = save_preferences(settings_path, {
            "workshopRoots": ["/tmp/workshop"], "gameRoot": "/tmp/game",
            "useCache": True, "maxItems": 12,
        })
        assert saved == settings_path.resolve()
        loaded = normalize_preferences(load_preferences(settings_path))
        assert loaded["workshopRoots"] == ["/tmp/workshop"]
        assert loaded["gameRoot"] == "/tmp/game" and loaded["maxItems"] == 12
        assert loaded["itemColumns"] == {"order": [], "visible": []}
        saved = save_preferences(settings_path, {
            "itemColumns": {
                "order": ["stock", "price"],
                "visible": ["stock"],
            },
        })
        loaded = normalize_preferences(load_preferences(settings_path))
        assert loaded["itemColumns"] == {
            "order": ["stock", "price"], "visible": ["stock"]
        }

    with TemporaryDirectory(prefix="marketsense-settings-") as temp_dir:
        settings_path = Path(temp_dir) / "settings.json"
        save_sandbox_settings(settings_path, {"EconomyPreset": 3}, specs)
        assert load_sandbox_settings(settings_path, specs) == {"EconomyPreset": 3}
        low_path = Path(temp_dir) / "low.jsonl"
        write_low_confidence_report(low_path, [flagged], 0.5)
        assert len(low_path.read_text(encoding="utf-8").splitlines()) == 1
        gap_path = Path(temp_dir) / "gaps.json"
        write_heuristic_gap_report(gap_path, [flagged])
        gap_report = json.loads(gap_path.read_text(encoding="utf-8"))
        assert gap_report["count"] == 1

    with TemporaryDirectory(prefix="marketsense-runtime-rules-") as temp_dir:
        rules_path = Path(temp_dir) / "MS_RuntimeRules_Data.lua"
        rules_path.write_text(
            """return {
                blacklist = { "Base.Blocked" },
                whitelist = { "Base.Allowed" },
                overrides = { { id = "Base.Tool", add = 4 } },
                overridesById = {
                    ["Base.Tool"] = { price = 99, stock = { min = 1, max = 2 } },
                },
            }
            """,
            encoding="utf-8",
        )
        rules = load_rules(rules_path, "lua")
        assert rules["blacklist"] == ["Base.Blocked"]
        assert rules["whitelist"] == ["Base.Allowed"]
        assert rules["overrides"] == [{
            "id": "Base.Tool", "add": 4, "price": 99,
            "stock": {"min": 1, "max": 2},
        }]
        set_membership_rule(rules, "Base.Blocked", "whitelist")
        set_item_override(rules, "Base.Tool", tags=["Tool", "ToolCraft"])
        save_rules(rules, rules_path)
        round_trip = load_rules(rules_path, "lua")
        assert "Base.Blocked" not in round_trip["blacklist"]
        assert "Base.Blocked" in round_trip["whitelist"]
        assert round_trip["overrides"][0]["price"] == 99
        assert round_trip["overrides"][0]["tags"] == ["Tool", "ToolCraft"]
        assert remove_item_override(round_trip, "Base.Tool") is True
        assert remove_all_item_rules(round_trip, "Base.Blocked") is True
        assert "Base.Blocked" not in round_trip["whitelist"]

    with TemporaryDirectory(prefix="marketsense-runtime-compare-") as temp_dir:
        runtime_dir = Path(temp_dir) / "MS_Items" / "Weapon" / "Ranged"
        runtime_dir.mkdir(parents=True)
        runtime_file = runtime_dir / "Ammo.txt"
        runtime_file.write_text(
            """# schema=MS_ITEMS_V1
# root=Weapon
# category=Weapon
# subcategory=Ranged
# leaf=Ammo
# primaryPrefix=Weapon.Ranged.Ammo
@origin=Vanilla
@tags=Ammo|Quality.Standard
Base.Shell|12|2|10
""",
            encoding="utf-8",
        )
        harness_rows = [{
            "fullType": "Base.Shell",
            "availability": {"status": "obtainable"},
            "tags": ["Ammo", "Quality.Standard"],
            "primary": "Ammo",
            "category": "Weapon",
            "subcategory": "Ranged",
            "leaf": "Ammo",
            "primaryPrefix": "Weapon.Ranged.Ammo",
            "basePrice": 12,
            "baseStock": {"min": 2, "max": 10},
        }]
        comparison = compare_harness_to_runtime(harness_rows, Path(temp_dir) / "MS_Items")
        assert comparison["status"] == "match"
        assert comparison["matches"] == 1 and not comparison["differences"]

        (Path(temp_dir) / "MS_Items" / "MS_ItemsIndex.txt").write_text(
            'return { files = { { path = "Weapon/Ranged/Ammo.txt" } } }\n',
            encoding="utf-8",
        )
        comparison = compare_harness_to_runtime(harness_rows, Path(temp_dir) / "MS_Items")
        assert comparison["status"] == "match"
        assert comparison["runtime"]["index"]["indexedFileCount"] == 1

        stale_file = Path(temp_dir) / "MS_Items" / "Weapon" / "Stale.txt"
        stale_file.write_text(
            "# schema=MS_ITEMS_V1\n"
            "@origin=Vanilla\n"
            "@tags=Stale\n"
            "Base.Stale|1|1|1\n",
            encoding="utf-8",
        )
        comparison = compare_harness_to_runtime(harness_rows, Path(temp_dir) / "MS_Items")
        assert comparison["status"] == "mismatch"
        assert comparison["fieldMismatches"] == {"index": 1}
        stale_file.unlink()

        runtime_file.write_text(
            runtime_file.read_text(encoding="utf-8").replace(
                "Base.Shell|12|2|10", "Base.Shell|13|2|10"
            ),
            encoding="utf-8",
        )
        comparison = compare_harness_to_runtime(harness_rows, Path(temp_dir) / "MS_Items")
        assert comparison["status"] == "mismatch"
        assert comparison["fieldMismatches"] == {"basePrice": 1}

    # Phase H1-H3: Shared Policy Bridge, MS1 share codes, presets, staging, repricing & instance simulator
    from marketsense_app.policy_bridge import (
        compare_policies,
        decode_share_code,
        delete_preset,
        empty_policy,
        encode_share_code,
        list_presets,
        load_pending_policy,
        load_preset,
        reprice_rows,
        save_preset,
        simulate_instance,
        stage_pending_policy,
    )

    lua_bin = find_lua(None)
    with TemporaryDirectory(prefix="marketsense-policy-parity-") as temp_dir:
        ms_dir = Path(temp_dir)
        sample_rows = [
            {
                "fullType": "Base.Apple", "moduleName": "Base", "typeName": "Apple",
                "sourceModId": "Vanilla", "category": "Food", "subcategory": "Perishable",
                "leaf": "Fruits", "primary": "FoodPerishableFruits",
                "tags": ["FoodPerishableFruits", "Quality.Standard", "Origin.Vanilla", "Rarity.Common"],
                "intrinsicScore": 21.2896, "baseStock": {"min": 4, "max": 18}, "foodState": "fresh",
            },
            {
                "fullType": "Base.RareSword", "moduleName": "Base", "typeName": "RareSword",
                "sourceModId": "Vanilla", "category": "Weapon", "subcategory": "Melee",
                "leaf": "LongBlade", "primary": "WeaponLongBlade",
                "tags": ["WeaponLongBlade", "Quality.Standard", "Origin.Vanilla", "Rarity.Rare"],
                "intrinsicScore": 50.0, "baseStock": {"min": 1, "max": 2},
            },
            {
                "fullType": "Base.TinnedBeans", "moduleName": "Base", "typeName": "TinnedBeans",
                "sourceModId": "Vanilla", "category": "Food", "subcategory": "NonPerishable",
                "leaf": "Canned", "primary": "FoodNonPerishableCanned",
                "tags": ["FoodNonPerishableCanned", "Quality.Standard", "Origin.Vanilla", "Rarity.Common"],
                "intrinsicScore": 10.6957, "baseStock": {"min": 3, "max": 14}, "foodState": "sealed",
            },
        ]
        pol = empty_policy("Harness Parity Test")
        pol["global"]["economyPreset"] = 3  # Harsh (150% price, 65% stock, 120% wear)
        pol["global"]["priceVariationPercent"] = 0
        pol["tags"]["Rarity.Rare"] = {"pricePercent": 200}
        pol["items"]["Base.Apple"] = {"price": 500, "stockMin": 1, "stockMax": 2}
        pol["rules"]["blacklist"] = ["Base.TinnedBeans"]

        # 1. Preset Save / List / Load / Delete in shared LocalStore format
        slug, saved_path, _clean = save_preset(lua_bin, "Harness Parity Test", pol, base_dir=ms_dir)
        assert slug == "harness_parity_test" and saved_path.is_file()
        assert len(list_presets(base_dir=ms_dir)) == 1
        reloaded = load_preset(slug, base_dir=ms_dir, lua=lua_bin)
        assert reloaded["items"]["Base.Apple"]["price"] == 500

        # 2. MS1 Share Code round-trip & CRC32 tamper detection
        code, fp = encode_share_code(lua_bin, reloaded)
        assert code.startswith("MS1:") and len(fp) == 8
        decoded, warnings = decode_share_code(lua_bin, code)
        assert decoded["items"]["Base.Apple"]["price"] == 500 and not warnings
        try:
            decode_share_code(lua_bin, code.replace("500", "501", 1))
            raise AssertionError("tampered MS1 code should fail")
        except ValueError:
            pass

        # 3. Stage pending_policy.json for next PZ world
        staged_path, _ = stage_pending_policy(lua_bin, decoded, base_dir=ms_dir)
        assert staged_path.is_file()
        assert load_pending_policy(base_dir=ms_dir)["items"]["Base.Apple"]["price"] == 500

        # 4. Instant re-pricing via real MS_PolicyEngine + baseline delta & live blacklist
        repriced = reprice_rows(lua_bin, sample_rows, policy=decoded, include_baseline=True)
        by_ft = {r["fullType"]: r for r in repriced["rows"]}
        assert by_ft["Base.Apple"]["price"] == 500
        assert by_ft["Base.Apple"]["stock"] == {"min": 1, "max": 2}
        assert by_ft["Base.Apple"]["deltaPrice"] == 500 - by_ft["Base.Apple"]["baselinePrice"]
        assert by_ft["Base.RareSword"]["price"] > by_ft["Base.RareSword"]["baselinePrice"] * 2.5
        assert by_ft["Base.TinnedBeans"]["policyBlocked"] is True

        # 5. Live Instance Simulator (condition scaling under Harsh wear impact = 120%)
        sim_full = simulate_instance(lua_bin, by_ft["Base.RareSword"], policy=decoded, condition_ratio=1.0)
        sim_half = simulate_instance(lua_bin, by_ft["Base.RareSword"], policy=decoded, condition_ratio=0.5)
        assert sim_half["instancePrice"] < sim_full["instancePrice"]
        assert sim_half["conditionImpactPercent"] == 120

        # 6. Policy A vs Policy B comparison
        comp = compare_policies(lua_bin, sample_rows, empty_policy("Standard"), decoded)
        assert comp["changedItems"] == 3 and comp["blockedB"] == 1

        # 7. Economy Invariant Audit (monotonicity + wear + B42 classification guards)
        from marketsense_app.economy_audit import audit_economy, format_economy_audit
        audit_report = audit_economy(list(by_ft.values()), lua=lua_bin, policy=decoded)
        assert audit_report["status"] in {"pass", "warn"}
        assert audit_report["failedInvariants"] == 0
        assert "MarketSense Economy Audit" in format_economy_audit(audit_report)

        # 8. Save-Aware Discovery, Binary map_sand.bin Decoder, WorldAnchor UUID & Safe PZS1 Policy Patching
        import struct as _struct
        from marketsense_app.policy_bridge import write_world_policy_shard
        from marketsense_app.save_discovery import (
            diagnose_save,
            discover_saves,
            extract_world_uuid_from_global_mod_data,
            format_save_diagnosis,
            parse_map_sand_bin,
            resolve_save,
        )

        def _write_sand_bin(target: Path, entries: list[tuple[str, str]], preset: str) -> None:
            buf = bytearray(b"SAND")
            buf.extend(_struct.pack(">iii", 253, 6, len(entries)))
            for name, value in entries:
                nb = name.encode("utf-8")
                vb = value.encode("utf-8")
                buf.extend(_struct.pack(">H", len(nb)) + nb)
                buf.extend(_struct.pack(">H", len(vb)) + vb)
            pb = preset.encode("utf-8")
            buf.extend(_struct.pack(">H", len(pb)) + pb)
            target.write_bytes(bytes(buf))

        saves_root = ms_dir / "Saves"
        worlds_root = ms_dir / "worlds"
        save_a_dir = saves_root / "Sandbox" / "TestSaveA"
        save_a_dir.mkdir(parents=True, exist_ok=True)
        uuid_a = "w-11223344-55667788-99aabbcc"
        _write_sand_bin(
            save_a_dir / "map_sand.bin",
            [
                ("Zombies", "4"),
                ("MarketSense.EconomyPreset", "3"),
                ("MarketSense.GlobalPricePercent", "175"),
                ("MarketSense.CategoryFoodPricePercent", "120"),
            ],
            "HarshSavePreset",
        )
        (save_a_dir / "mods.txt").write_text(
            "VERSION = 1,\nmods {\n    mod = PsychopatzCore,\n    mod = MarketSense,\n}\n",
            encoding="utf-8",
        )
        (save_a_dir / "global_mod_data.bin").write_bytes(
            b"\x00\x01PsychopatzCore.WorldAnchor\x00worldUuid\x00" + uuid_a.encode("ascii") + b"\x00"
        )
        seed_bytes = b"UnitTestSeed2026"
        (save_a_dir / "map_worldgen.bin").write_bytes(
            b"WGEN" + _struct.pack(">iH", 253, len(seed_bytes)) + seed_bytes
        )

        from marketsense_app.save_discovery import parse_map_worldgen_bin
        assert parse_map_worldgen_bin(save_a_dir / "map_worldgen.bin") == "UnitTestSeed2026"

        parsed_opts, parsed_preset, sand_warns = parse_map_sand_bin(save_a_dir / "map_sand.bin")
        assert not sand_warns and parsed_preset == "HarshSavePreset"
        assert parsed_opts["EconomyPreset"] == 3 and parsed_opts["GlobalPricePercent"] == 175
        assert extract_world_uuid_from_global_mod_data(save_a_dir / "global_mod_data.bin") == uuid_a

        # Write a PZS1 v2 world policy shard (gen 1 -> policy.b.bin) and verify backup on gen 2 -> gen 3
        w1 = write_world_policy_shard(lua_bin, uuid_a, decoded, worlds_root=worlds_root, backup=True)
        assert w1["generation"] == 1 and w1["slotName"] == "policy.b.bin" and w1["backupPath"] is None
        w2 = write_world_policy_shard(lua_bin, uuid_a, decoded, worlds_root=worlds_root, backup=True)
        assert w2["generation"] == 2 and w2["slotName"] == "policy.a.bin"
        w3 = write_world_policy_shard(lua_bin, uuid_a, decoded, worlds_root=worlds_root, backup=True)
        assert w3["generation"] == 3 and w3["slotName"] == "policy.b.bin"
        assert w3["backupPath"] is not None and Path(w3["backupPath"]).is_file()

        found_saves = discover_saves(
            saves_dir=saves_root, server_dir=ms_dir / "Server", worlds_root=worlds_root
        )
        assert len(found_saves) == 1
        rec_a = resolve_save("TestSaveA", saves_dir=saves_root, server_dir=ms_dir / "Server", worlds_root=worlds_root)
        assert rec_a.world_uuid == uuid_a
        assert rec_a.world_seed == "UnitTestSeed2026"
        assert rec_a.sandbox_active == {"EconomyPreset": 3}
        assert "GlobalPricePercent" in rec_a.sandbox_legacy
        assert rec_a.policy is not None and rec_a.policy["items"]["Base.Apple"]["price"] == 500
        diag_a = diagnose_save(rec_a, runtime_dir=ms_dir)
        assert diag_a["worldSeed"] == "UnitTestSeed2026"
        assert "Save Diagnosis: Sandbox/TestSaveA" in format_save_diagnosis(diag_a)
        assert "UnitTestSeed2026" in format_save_diagnosis(diag_a)
        assert any("legacy/retired" in w for w in diag_a["warnings"])

        # Verify world_gen_seed alters variation deterministically in PolicyWorker
        var_pol = empty_policy("Seeded Variation")
        var_pol["global"]["priceVariationPercent"] = 20
        r_seed_a = reprice_rows(lua_bin, sample_rows, policy=var_pol, include_baseline=False, world_gen_seed="SeedAlpha")
        r_seed_b = reprice_rows(lua_bin, sample_rows, policy=var_pol, include_baseline=False, world_gen_seed="SeedBeta")
        r_seed_a2 = reprice_rows(lua_bin, sample_rows, policy=var_pol, include_baseline=False, world_gen_seed="SeedAlpha")
        prices_a = [r["price"] for r in r_seed_a["rows"]]
        prices_b = [r["price"] for r in r_seed_b["rows"]]
        prices_a2 = [r["price"] for r in r_seed_a2["rows"]]
        assert prices_a == prices_a2 and prices_a != prices_b, (prices_a, prices_b)

        # 9. Owned local ~/Zomboid/Workshop/<Repo>/Contents/mods/<Mod> discovery, load-order preservation & fluid simulation
        from marketsense_app.workshop_paths import candidate_mod_roots
        from marketsense_app.gui_filters import is_vanilla_row, row_mod_id

        local_ws = ms_dir / "LocalWorkshop"
        repo_a = local_ws / "OwnedRepoA" / "Contents" / "mods" / "OwnedModA"
        repo_b = local_ws / "OwnedRepoB" / "Contents" / "mods" / "OwnedModB"
        for mdir, mid in ((repo_a, "OwnedModA"), (repo_b, "OwnedModB")):
            (mdir / "42.23" / "media" / "scripts").mkdir(parents=True, exist_ok=True)
            (mdir / "42.23" / "mod.info").write_text(f"id={mid}\nname={mid}\n", encoding="utf-8")
            (mdir / "42.23" / "media" / "scripts" / "items.txt").write_text(
                f"module {mid} {{\n  item TestItem {{ DisplayCategory = Food, ItemType = base:food, Weight = 0.2, HungerChange = -10 }}\n}}\n",
                encoding="utf-8",
            )
        discovered_local = list(candidate_mod_roots(local_ws))
        assert len(discovered_local) == 2
        assert all(src == "local" for _p, _wid, src in discovered_local)

        # Verify load-order preservation when filters specify [OwnedModB, OwnedModA]
        ordered_mods, ordered_defs, _, _ = discover_items([local_ws], ["OwnedModB", "OwnedModA"], "42.23")
        assert [m.mod_id for m in ordered_mods] == ["OwnedModB", "OwnedModA"]
        assert "OwnedModA.TestItem" in ordered_defs and "OwnedModB.TestItem" in ordered_defs

        # Verify fluid fill % & real conditionMax in simulate_instance
        fluid_row = {
            "fullType": "Base.WaterBottle", "moduleName": "Base", "typeName": "WaterBottle",
            "workshopMod": "Base", "sourceModId": "Vanilla", "origin": "Vanilla",
            "category": "Liquid", "subcategory": "Water", "leaf": "Water",
            "primary": "LiquidWater",
            "tags": ["LiquidWater", "Quality.Standard", "Origin.Vanilla", "Rarity.Common"],
            "intrinsicScore": 25.0, "baseStock": {"min": 5, "max": 25},
            "isActualLiquid": True, "fluidCapacity": 1.0, "fluidType": "Water",
            "conditionMax": 15,
        }
        assert row_mod_id(fluid_row) == "Base" and is_vanilla_row(fluid_row)
        repriced_fluid = reprice_rows(lua_bin, [fluid_row], policy=empty_policy(), include_baseline=True)["rows"][0]
        sim_wet = simulate_instance(lua_bin, repriced_fluid, policy=empty_policy(), fluid_ratio=1.0)
        sim_dry = simulate_instance(lua_bin, repriced_fluid, policy=empty_policy(), fluid_ratio=0.0)
        assert sim_wet["hasFluid"] is True and sim_wet["conditionMax"] == 15
        assert sim_dry["instancePrice"] < sim_wet["instancePrice"] and sim_dry["instancePrice"] >= 1

        # 10. 5-Dimension Live-vs-Harness Parity Verifier & Root-Cause Clustering
        from marketsense_app.parity_verify import (
            compare_snapshot_to_rows,
            format_parity_report,
            load_live_parity_snapshot,
        )

        snap_file = ms_dir / "live_parity_snapshot.json"
        snap_payload = {
            "schema": "MarketSense.LiveParitySnapshot",
            "schemaVersion": 1,
            "gameVersion": "42.23.0-RC4",
            "activeMods": ["MarketSense", "PsychopatzCore"],
            "signatureVersion": "market-sense-v26-b42-23-parity",
            "expectedSignatureVersion": "market-sense-v26-b42-23-parity",
            "catalogStale": False,
            "policyFingerprint": "abcd1234",
            "itemCount": 2,
            "items": [
                {
                    "fullType": "Base.Apple",
                    "tags": ["FoodPerishableFruits", "Quality.Standard", "Origin.Vanilla", "Rarity.Common"],
                    "primary": "FoodPerishableFruits",
                    "category": "Food", "subcategory": "Perishable", "leaf": "Fruits",
                    "intrinsicScore": 21.2896, "finalPrice": 500,
                    "finalStock": {"min": 1, "max": 2}, "availabilityStatus": "obtainable",
                    "policyBlocked": False,
                },
                {
                    "fullType": "Base.RareSword",
                    "tags": ["WeaponLongBlade", "Quality.Standard", "Origin.Vanilla", "Rarity.Rare"],
                    "primary": "WeaponLongBlade",
                    "category": "Weapon", "subcategory": "Melee", "leaf": "LongBlade",
                    "intrinsicScore": 50.0, "finalPrice": by_ft["Base.RareSword"]["price"],
                    "finalStock": by_ft["Base.RareSword"]["stock"], "availabilityStatus": "obtainable",
                    "policyBlocked": False,
                },
            ],
        }
        snap_file.write_text(json.dumps(snap_payload), encoding="utf-8")
        loaded_snap = load_live_parity_snapshot(snap_file)
        perfect = compare_snapshot_to_rows(loaded_snap, [by_ft["Base.Apple"], by_ft["Base.RareSword"]])
        assert perfect["status"] == "match" and perfect["parityPercent"] == 100.0
        assert "100.00%" in format_parity_report(perfect)

        # Inject a price drift + rarity drift and confirm root-cause clustering
        drifted_apple = dict(by_ft["Base.Apple"], price=501)
        drifted_sword = dict(by_ft["Base.RareSword"], tags=["WeaponLongBlade", "Quality.Standard", "Origin.Vanilla", "Rarity.Common"])
        drifted = compare_snapshot_to_rows(loaded_snap, [drifted_apple, drifted_sword])
        assert drifted["status"] == "mismatch" and drifted["differenceCount"] == 2
        cluster_names = {c["cluster"] for c in drifted["clusters"]}
        assert "price-only-drift" in cluster_names and "rarity-tag-drift" in cluster_names

        # 11. Persistent 1-by-1 Dataset Review Ledger & Readable Price-Math Breakdown
        from marketsense_app.review_ledger import (
            build_flagged_triage_report,
            clear_review_verdict,
            format_price_math_breakdown,
            format_review_progress_text,
            load_review_ledger,
            review_progress,
            save_review_ledger,
            set_review_verdict,
        )

        ledger_path = ms_dir / "dataset-review-ledger.json"
        ledger = load_review_ledger(ledger_path)
        assert ledger["entries"] == {}
        set_review_verdict(ledger, by_ft["Base.Apple"], "approved", note="Good fruit price")
        set_review_verdict(ledger, by_ft["Base.RareSword"], "overpriced", note="Rare mult stacks too high")
        save_review_ledger(ledger, ledger_path)

        reloaded_ledger = load_review_ledger(ledger_path)
        assert reloaded_ledger["entries"]["Base.Apple"]["verdict"] == "approved"
        assert reloaded_ledger["entries"]["Base.RareSword"]["verdict"] == "overpriced"

        prog = review_progress(list(by_ft.values()), reloaded_ledger)
        assert prog["approved"] == 1 and prog["flagged"] == 1 and prog["remaining"] == 1
        assert "Dataset Review Progress" in format_review_progress_text(prog)

        triage_rep = build_flagged_triage_report(list(by_ft.values()), reloaded_ledger)
        assert triage_rep["totalFlagged"] == 1 and triage_rep["groupCount"] == 1
        assert triage_rep["groups"][0]["verdict"] == "overpriced"

        sample_with_audit = dict(by_ft["Base.Apple"])
        sample_with_audit["priceAudit"] = [
            {"step": "food_v2", "value": 21.29, "reason": "nutrition baseline"},
            {"step": "band_scale", "multiplier": 1.0, "value": 251, "reason": "Food $50-$500"},
        ]
        breakdown_text = format_price_math_breakdown(
            sample_with_audit,
            active_policy=decoded,
            ledger_entry=reloaded_ledger["entries"]["Base.Apple"],
        )
        assert "PRICE MATH PIPELINE" in breakdown_text
        assert "food_v2" in breakdown_text and "FINAL PRICE" in breakdown_text
        assert clear_review_verdict(reloaded_ledger, "Base.Apple") is True

        assert delete_preset(slug, base_dir=ms_dir) is True
        assert list_presets(base_dir=ms_dir) == []

    print("marketsense_tool_smoke: ok")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
