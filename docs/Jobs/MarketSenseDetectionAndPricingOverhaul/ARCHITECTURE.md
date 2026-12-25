# MarketSense Detection, 50-Tag Taxonomy & Usage-Driven Pricing Overhaul — Architecture

## Core Design Principles
1. **Zero Hardcoding / Pure Structural Generalization:** Never match `fullType == "Base.X"`, hardcoded item-name whitelists/blacklists, or mod-name special cases inside detectors, taggers, or pricing formulas. Every rule operates on Build 42 `ScriptItem` properties, `CraftRecipe`/buildable usage signals, loot distribution tables, and within-leaf statistical distributions.
2. **Mod-Agnostic Dynamic Origin Discovery:** Resolve every item's origin at catalog build time from Build 42 `ScriptItem:getModID()` (normalized to `"Vanilla"` for base game scripts, falling back to `getModuleName()` only when `getModID()` is absent) with display names via `getModInfoByID(modId)`. Persist compact `catalog.mods` metadata inside the catalog shard. Optional extension hook `MarketSense.RegisterModHints(modId, hints)`.
3. **50-Tag, 7-Axis Orthogonal Taxonomy (Zero Legacy Shims):**
   - `Craft.*` (5, exclusive): `Craft.Improvised`, `Craft.Handcrafted`, `Craft.Forged`, `Craft.Manufactured`, `Craft.Military`
   - `Rarity.*` (4, exclusive): `Rarity.Common`, `Rarity.Uncommon`, `Rarity.Rare`, `Rarity.UltraRare` (blended normalized loot-table room exclusivity + within-leaf capability percentile fallback)
   - `Trade.*` (6, composable): `Trade.Staple`, `Trade.Specialty`, `Trade.Luxury`, `Trade.Novelty`, `Trade.Perishable`, `Trade.Unsellable`
   - `Tier.*` (5, exclusive): `Tier.1` (`<0.55x`), `Tier.2` (`0.55-0.95x`), `Tier.3` (`0.95-1.45x`), `Tier.4` (`1.45-2.20x`), `Tier.5` (`>2.20x`) anchored strictly to each leaf's vanilla baseline median `K_vanilla`
   - `Role.*` (8, multi-label): `Role.WeaponCapable`, `Role.ToolCapable`, `Role.CookingVessel`, `Role.WaterCarrier`, `Role.LightSource`, `Role.RepairMaterial`, `Role.Salvageable`, `Role.Storage`
   - `Theme.*` (12, multi-label): `Theme.Combat`, `Theme.Medical`, `Theme.Survival`, `Theme.Power`, `Theme.Fuel`, `Theme.Communication`, `Theme.Toolcraft`, `Theme.Sanitation`, `Theme.Winter`, `Theme.Rain`, `Theme.Smoking`, `Theme.Alcohol`
   - Mechanical & Safety Facets (10): `FireMode.Single`, `FireMode.Manual`, `FireMode.SemiAuto`, `FireMode.Auto`, `Feed.Internal`, `Feed.DetachableMag`, `Protection.Light`, `Protection.Armored`, `Hazard.Explosive`, `Hazard.Broken`
   - Retired & deleted cleanly: all `Quality.*`, fabric/textile `Theme.*`, macro/diet `Theme.*`, redundant season/activity/appearance `Theme.*`.
4. **Usage-Driven 4-Stage Pricing Math (Grounded 1993 Kentucky Survival Scale):**
   - **Stage 1 (Build-Time Usage Graph Index):** Single-pass Build 42 recipe/buildable scan producing `toolReach`, `buildUsage`, `craftDemand`, `unlockValue`, `charges`, `bundleYield`, and `M_source` renewability factor.
   - **Stage 2 (Leaf-Inherited Asymptotic Curves):** `BasePrice = Floor + (Ceiling - Floor) * (S / (S + K_vanilla))^gamma`, then `IntrinsicPrice = BasePrice * M_craft * M_rarity`, with smooth asymptotic tail beyond vanilla ceiling for OP modded gear.
   - **Stage 3 (2-Pass Recipe-Graph Conservation):**
     1. Bundle <-> Unit conservation (`Price(Bundle) = round(Price(Unit) * Yield * 0.88)`)
     2. `Craft.Improvised` input soft cap (`Price(Output) <= MinInputCost * (1.25 + 0.15 * ReqSkill) + 12`)
     3. `Craft.Forged` / skilled craft floor (`Price(Output) >= MinInputCost * (1.15 + 0.08 * ReqSkill)`)
     4. Disassembly salvage floor (`Price(Item) >= 0.90 * DisassemblySalvageValue`) + `flag:craft_exploit` diagnostic
   - **Stage 4 (Live Instance Valuation):** O(1) catalog hot-path (`~0.0014 ms/call`, 0 B alloc) + smooth condition/uses/fluid/freshness scaling modulated by `UsedConditionImpactPercent`.

## Cross-Repo Ownership & Strict Commit Order
1. `MarketSense`: taxonomy, detectors, usage graph, 4-stage pricing math, mod-origin registry, Debug UI/Studio, offline Workbench harness & audit CLI.
2. `psychopatzCore`: `PsychopatzLoadoutMarketSenseBridge.lua`, `PsychopatzWeatherDressing.lua`, `PsychopatzBarterEval.lua`, Core domain tests.
3. `DynamicTrading`: `DTCommon_StockGenerator.lua`, `DTCommon_TraderAppetite.lua`, `DTCommon_MarketEvent*`, `DTCommon_CoreWorldEventProjection.lua`, `Definitions/TraderArchetypes/*.lua`, `DTCommon_TraderPresets.lua`, standalone + expanded tests.
4. `ProjectHoomans`: Companion Composer / item explorer / loadout consumers and Hoomans tests.

## Kahlua2 & Performance Budgets
- Zero bare `table.sort`, zero inline sort closures (use `PsychopatzCore.Util.sort` / static comparators), zero hot-path allocations/closures.
- Cooperative rebuild budgets preserved (`REBUILD_ITEMS_PER_TICK = 24`, `REBUILD_BUDGET_MS = 3`; Main Menu `128 / 16`).
- `pz-verify --kahlua --severity WARNING`: 0 errors, 0 warnings across all 4 repos.
