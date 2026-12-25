-- Typed market modifiers for the 50-tag, 7-axis orthogonal taxonomy.
-- Retired Quality.* and pruned Theme.* entries have been deleted cleanly;
-- MS_PolicySchema remains dormant-tolerant for older external user presets.
return {
    version = 3,
    tagModifiers = {
        -- Rarity axis (4 exclusive — multiplicative scarcity handled by MS_LeafCurves)
        ["Rarity.Common"] = { add = 0, reason = "Common scarcity baseline" },
        ["Rarity.Uncommon"] = { add = 0, reason = "Uncommon scarcity (handled by curve multiplier)" },
        ["Rarity.Rare"] = { add = 0, reason = "Rare scarcity (handled by curve multiplier)" },
        ["Rarity.UltraRare"] = { add = 0, reason = "Ultra-rare scarcity (handled by curve multiplier)" },
        -- Trade axis (6 composable — multiplicative tradability handled by MS_LeafCurves)
        ["Trade.Staple"] = { add = 0, reason = "Survival staple baseline" },
        ["Trade.Specialty"] = { add = 0, reason = "Specialty gear (handled by curve multiplier)" },
        ["Trade.Luxury"] = { add = 0, reason = "Luxury item (handled by curve multiplier)" },
        ["Trade.Novelty"] = { add = 0, reason = "Novelty discount (handled by curve multiplier)" },
        ["Trade.Perishable"] = { add = 0, reason = "Perishable discount (handled by curve multiplier)" },
        ["Trade.Unsellable"] = { add = 0, reason = "Unsellable floor (handled by curve multiplier)" },
        -- Craft axis (5 exclusive)
        ["Craft.Improvised"] = { add = 0, reason = "Improvised provenance (handled by curve multiplier)" },
        ["Craft.Handcrafted"] = { add = 0, reason = "Handcrafted provenance" },
        ["Craft.Forged"] = { add = 0, reason = "Forged provenance" },
        ["Craft.Manufactured"] = { add = 0, reason = "Manufactured baseline" },
        ["Craft.Military"] = { add = 0, reason = "Military provenance (handled by curve multiplier)" },
        -- Lean 12-tag Theme axis (neutral by default; events can modulate via Policy)
        ["Theme.Combat"] = { add = 0, reason = "Combat domain descriptor" },
        ["Theme.Medical"] = { add = 0, reason = "Medical domain descriptor" },
        ["Theme.Survival"] = { add = 0, reason = "Survival domain descriptor" },
        ["Theme.Power"] = { add = 0, reason = "Power domain descriptor" },
        ["Theme.Fuel"] = { add = 0, reason = "Fuel domain descriptor" },
        ["Theme.Communication"] = { add = 0, reason = "Communication domain descriptor" },
        ["Theme.Toolcraft"] = { add = 0, reason = "Toolcraft domain descriptor" },
        ["Theme.Sanitation"] = { add = 0, reason = "Sanitation domain descriptor" },
        ["Theme.Winter"] = { add = 0, reason = "Winter seasonal descriptor" },
        ["Theme.Rain"] = { add = 0, reason = "Rain seasonal descriptor" },
        ["Theme.Smoking"] = { add = 0, reason = "Smoking quirk descriptor" },
        ["Theme.Alcohol"] = { add = 0, reason = "Alcohol quirk descriptor" },
    },
    subcategoryModifiers = {
        ["Food.NonPerishable"] = { add = 0, reason = "Shelf-stable food branch (handled by leaf curve)" },
        ["Food.Perishable"] = { add = 0, reason = "Perishable food branch (handled by leaf curve)" },
        ["Liquid.Water"] = { add = 0, reason = "Common water supply (handled by leaf curve)" },
        ["Liquid.Alcohol"] = { add = 0, reason = "Alcohol branch (handled by leaf curve)" },
        ["Liquid.Fuel"] = { add = 0, reason = "Fuel branch (handled by leaf curve)" },
        ["Weapon.Ranged"] = { add = 0, reason = "Ranged weapon branch (handled by weapon_ranged_v3)" },
        ["Weapon.Ammo"] = { add = 0, reason = "Ammunition branch (handled by leaf curve)" },
        ["Container.Bag"] = { add = 0, reason = "Portable storage branch (handled by leaf curve)" },
        ["Tool.Mechanics"] = { add = 0, reason = "Mechanics tool branch (handled by leaf curve)" },
        ["Tool.Gardening"] = { add = 0, reason = "Gardening tool branch (handled by leaf curve)" },
        ["Medical.FirstAid"] = { add = 0, reason = "First-aid branch (handled by leaf curve)" },
        ["Literature.SkillBook"] = { add = 0, reason = "Skill-book branch (handled by leaf curve)" },
        ["Resource.Fuel"] = { add = 0, reason = "Fuel resource branch (handled by leaf curve)" },
        ["Resource.Material"] = { add = 0, reason = "Crafting material branch (handled by leaf curve)" },
        ["Building.Survival"] = { add = 0, reason = "Survival building branch (handled by leaf curve)" },
        ["Building.Moveable"] = { add = 0, reason = "Moveable building branch (handled by leaf curve)" },
    },
    categoryModifiers = {},
    itemModifiers = {},
}
