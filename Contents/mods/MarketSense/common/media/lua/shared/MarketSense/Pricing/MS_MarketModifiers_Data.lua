-- Typed market modifiers for the 50-tag, 7-axis orthogonal taxonomy.
-- Retired Quality.* and pruned Theme.* entries have been deleted cleanly;
-- MS_PolicySchema remains dormant-tolerant for older external user presets.
return {
    version = 2,
    tagModifiers = {
        -- Rarity axis (4 exclusive)
        ["Rarity.Common"] = { add = 0, reason = "Common scarcity baseline" },
        ["Rarity.Uncommon"] = { add = 4, reason = "Uncommon scarcity adjustment" },
        ["Rarity.Rare"] = { add = 12, reason = "Rare scarcity premium" },
        ["Rarity.UltraRare"] = { add = 25, reason = "Ultra-rare scarcity premium" },
        -- Trade axis (6 composable)
        ["Trade.Staple"] = { add = 0, reason = "Survival staple baseline" },
        ["Trade.Specialty"] = { add = 8, reason = "Specialty gear demand" },
        ["Trade.Luxury"] = { add = 25, reason = "Luxury / precious item premium" },
        ["Trade.Novelty"] = { add = -4, reason = "Novelty / decorative discount" },
        ["Trade.Perishable"] = { add = -2, reason = "Perishable shelf-life discount" },
        ["Trade.Unsellable"] = { add = -10, reason = "Unsellable / refuse floor" },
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
        ["Food.NonPerishable"] = { add = 4, reason = "Shelf-stable food branch" },
        ["Food.Perishable"] = { add = -2, reason = "Perishable food branch" },
        ["Liquid.Water"] = { add = -1, reason = "Common water supply" },
        ["Liquid.Alcohol"] = { add = 6, reason = "Alcohol scarcity and utility" },
        ["Liquid.Fuel"] = { add = 10, reason = "Fuel scarcity and utility" },
        ["Weapon.Ranged"] = { add = 0, reason = "Ranged weapon branch (handled by weapon_ranged_v3)" },
        ["Weapon.Ammo"] = { add = 0, reason = "Ammunition branch" },
        ["Container.Bag"] = { add = 5, reason = "Portable storage branch" },
        ["Tool.Mechanics"] = { add = 5, reason = "Mechanics tool branch" },
        ["Tool.Gardening"] = { add = 2, reason = "Gardening tool branch" },
        ["Medical.FirstAid"] = { add = 5, reason = "First-aid branch" },
        ["Literature.SkillBook"] = { add = 8, reason = "Skill-book branch" },
        ["Resource.Fuel"] = { add = 6, reason = "Fuel resource branch" },
        ["Resource.Material"] = { add = 0, reason = "Crafting material branch" },
        ["Building.Survival"] = { add = 10, reason = "Survival building branch" },
        ["Building.Moveable"] = { add = 0, reason = "Moveable building branch" },
    },
    categoryModifiers = {},
    itemModifiers = {},
}
