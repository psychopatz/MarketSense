# MarketSense Detection, 50-Tag Taxonomy & Usage-Driven Pricing Overhaul — Progress

## Status
- **Current Wave:** `M7` (All Waves `M0`–`M7` complete)
- **Overall State:** `READY FOR USER LIVE PARITY CHECK`

## Baseline Snapshot (Wave M0 — 2026-12-26)
- **Git HEADs (all on `main`):**
  - `MarketSense`: `6117c5c` (clean)
  - `psychopatzCore`: `05a6c64d` (1 pre-existing unrelated modified file `PsychopatzLoadoutResolver.lua` — preserved)
  - `DynamicTrading`: `d42a3426` (clean)
  - `ProjectHoomans`: `cbb7b0214` (clean)
- **MarketSense Baseline Verification:**
  - `python3 tests/run_tests.py --suite all`: PASS 18/18 lua, 2/2 python-tools
  - `python3 tools/marketsense_offline.py --self-test`: PASS 35/35 checks
  - `pz-verify --kahlua --severity WARNING`: 0 errors, 0 warnings (130 files)
- **Baseline Economy Audit (old heuristic v33 / v27 sig on 7,051 cached PZ catalog items):**
  - `Base.Nails` = `$513`, `Base.NailsBox` = `$3,196`
  - `Base.Screws` = `$491`, `Base.ScrewsBox` = `$2,917`
  - `Base.RippedSheets` = `$1,405`, `Base.Bandage` = `$1,430`
  - `Base.Plank` = `$615`, `Base.Axe` = `$2,630`
  - `Base.BeerCan` = `$312`, `Base.BeerCanPack` = `$503`
  - `Rarity.Common` median = `$283.5` (n=6054), `Rarity.Rare+` median = `$383.0` (n=446)
  - `Quality.Standard` median = `$284.0` (n=6683), `Quality.Luxury` median = `$297.0` (n=115)
  - `dataset-review-ledger.json`: `0/7,051` reviewed

## Wave Log
- **M0:** Completed live `AGENTS.md` reads, git/test/lint/audit baselines, and created minimal job docs.
- **M1:** Completed dynamic Mod Origin Registry (`MS_ModOriginResolver.lua`, `MS_ModHints.lua`, `catalog.mods` PZS1 schema v7, `MarketSense.RegisterModHints`/`GetCatalogMods`), Debug Catalog + Economy Studio Tab 4 `Origin` dropdown, composable search tokens (`origin:`, `craft:`, `trade:`, `tier:`, `rarity:`, `role:`, `theme:`, `model:`, `flag:`), per-mod health strip, readable math-trail footer, `MS_ParityExport.lua`/`parity_verify.py` updates, and harness CLI (`--export-audit-slices`, `--record-ledger-batch`, `--verify-invariants`). Verified 18/18 lua, 2/2 python, 35/35 self-test, 0 pz-verify warnings.
- **M2:** Completed 50-tag, 7-axis orthogonal taxonomy (`MS_filter_Craft.lua`, `MS_filter_Trade.lua`, `MS_filter_Tier.lua`, `MS_filter_Role.lua`, `MS_filter_Facets.lua`, upgraded `MS_filter_Rarity.lua`, pruned 12-tag `MS_filter_Theme.lua` + `MS_filter_Theme_Rules.lua`), deleted `MS_filter_Quality.lua` (zero shims), scrubbed `MS_MarketModifiers_Data.lua`, added lazy per-revision inverted indexes (`byOrigin`, `byTradeClass`) and multi-axis filtering to `MS_ItemsRegistry_Query.lua`, bumped `SIGNATURE_VERSION = "market-sense-v28-50tag-7axis"`. Verified 18/18 lua, 2/2 python, 35/35 self-test, 0 pz-verify warnings.
- **M3:** Completed 4-stage usage-driven pricing math (`MS_UsageGraph.lua`, `MS_LeafCurves.lua` anchored to `K_vanilla` on the Grounded 1993 Survival Scale with smooth OP-mod tail, `MS_RecipeConservation.lua`, `weapon_melee_v3`/`weapon_ranged_v3`, `building_usage_v2`, bundle `0.88x` conservation in `MS_TransformPricing.lua`, grounded category anchors across Medical/Electronics/Tool/Resource/Liquid/Food), bumped `PRICING_HEURISTIC_VERSION = 34`. Verified 18/18 lua, 2/2 python, 35/35 self-test, 0 pz-verify warnings.
- **M4:** Completed exhaustive 1-by-1 full-catalog audit across all 5,104 Build 42.23 + local Workshop items (12 active root categories; `Beverage` has 0 standalone items as beverages resolve under `Liquid`/`Food`). Fixed all structural/generalizable anomalies with **zero hardcoded item-ID rules** (removed legacy `DB.registerItem("Base.Katana")` override in `MS_HeuristicsDB.lua`; generalized `zeddmg_` prefix; fixed short-token word boundaries across `Facets`/`Theme`/`Trade`/`Role`/`Craft`; tightened `Protection.Armored` and `isInfrastructureFixture`; zeroed double-counted flat adds in `MS_MarketModifiers_Data.lua`; added degraded-state rarity cap, non-combat utensil scale, novelty toy weapon band, and cross-category leaf collision guard). Verified `5,104/5,104 (100.0%)` approved in `dataset-review-ledger.json` (`0` flagged, `0` remaining), `12/12` invariants PASS (`0.00%` ceiling saturation, `0` craft exploits, `0` bundle inversions), `18/18` Lua + `2/2` Python + `35/35` self-test PASS, `0` `pz-verify` warnings.
- **M5:** Completed downstream consumer migration in strict order with zero legacy shims and **0 remaining retired `Quality.*` or pruned `Theme.*` references** across all 4 repositories:
  - `psychopatzCore` (`007befc1`): Updated `PsychopatzLoadoutMarketSenseBridge.lua`, `PsychopatzBarterEval.lua`, and all 6 `LoadoutPools/*.lua` (`Theme.Rain`/`Theme.Winter`, `Trade.Unsellable`/`Trade.Novelty`/`Trade.Staple`, `Hazard.Explosive`/`Hazard.Broken`, retired `Rarity.Legendary`). Verified `PASS 41/41 lua | py=19/19 | tier0=17/17`, 0 `pz-verify` warnings on touched dirs.
  - `DynamicTrading` (`2ba5e0f3`): Updated `DTCommon_StockCuration.lua`, `DTCommon_TraderAppetite.lua`, all 11 `TraderArchetypes/*.lua`, `README_MODDING.md`, and 2 DT economy tests. Verified `PASS 20/20 lua | tier0=17/17` across `--suite all`, `--profile dt_standalone`, `--profile dt_expanded`, and 0 `pz-verify` warnings.
  - `ProjectHoomans` (`acb9248c2`): Updated `PNC_StartingCompanionBudget.lua` to filter `Trade.Unsellable` items in Companion Composer. Verified `tier0=17/17`, barter/gift tests PASS, 0 `pz-verify` warnings.
- **M6:** Completed anti-hardcoding proof & regression lockdown (`0f68aba` on `MarketSense`):
  - Added `tests/domains/pricing/clone_mod_symmetry_and_synthetic_mods_test.lua` proving 13/13 Clone-Mod Symmetry (100% identical 7-axis tags and `$` prices between `Base.*` and `SynthMod.*`), 5-archetype synthetic Workshop mod stress suite, Mod Origin Resolver & composable `origin:<modname>` filtering, and O(1) `GetPrice` hot-path perf gate (`< 0.05 ms/call`).
  - Exported `tests/golden_economy_anchors.json` (204 anchors across all 12 active root categories) and enforced via `tests/verify_golden_anchors.py` in `tests/run_tests.py --suite all`.
  - Scrubbed residual legacy tags from `MS_HeuristicsDB.lua` and `MS_PricingConfig_Data.lua`, rebuilt `tests/test_manifest.json`. Verified `PASS 19/19 lua | tier0=17/17`, `PASS 3/3 python-tools`, 0 `pz-verify` warnings.
- **M7:** Completed final 4-repo verification gate, reconciled `ROADMAP.md` & `PROGRESS.md` (no `HANDOFF.md`), and committed locally on `main` across all 4 repositories.

## Final Verified Commit SHAs (`main`, local)
- `MarketSense`: `0f68aba` *(+ M7 docs closure commit)*
- `psychopatzCore`: `007befc1`
- `DynamicTrading`: `2ba5e0f3`
- `ProjectHoomans`: `acb9248c2`

## Per-Category Audit Results (Wave M4 — 5,104 Items, 100.0% Approved)
| Category | Items | Leaves | Min `$` | Median `$` | Max `$` | Sat % | Exploit | Approved |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Medical | 88 | 1 | \$5 | \$24.0 | \$1,014 | 0.0% | 0 | 88/88 (100%) |
| Beverage | 0 | 0 | — | — | — | — | 0 | 0/0 (in Liquid/Food) |
| Liquid | 72 | 14 | \$10 | \$23.0 | \$125 | 0.0% | 0 | 72/72 (100%) |
| Electronics | 115 | 15 | \$8 | \$80.0 | \$313 | 0.0% | 0 | 115/115 (100%) |
| Tool | 206 | 19 | \$2 | \$48.0 | \$312 | 0.0% | 0 | 206/206 (100%) |
| Misc | 426 | 14 | \$1 | \$6.0 | \$1,056 | 0.0% | 0 | 426/426 (100%) |
| Building | 464 | 40 | \$3 | \$35.0 | \$589 | 0.0% | 0 | 464/464 (100%) |
| Container | 325 | 20 | \$5 | \$50.0 | \$510 | 0.0% | 0 | 325/325 (100%) |
| Resource | 503 | 16 | \$1 | \$13.0 | \$1,859 | 0.0% | 0 | 503/503 (100%) |
| Literature | 534 | 22 | \$3 | \$9.0 | \$207 | 0.0% | 0 | 534/534 (100%) |
| Weapon | 416 | 18 | \$2 | \$96.0 | \$2,782 | 0.0% | 0 | 416/416 (100%) |
| Food | 666 | 32 | \$2 | \$12.0 | \$211 | 0.0% | 0 | 666/666 (100%) |
| Clothing | 1,289 | 17 | \$3 | \$24.0 | \$880 | 0.0% | 0 | 1,289/1,289 (100%) |
| **Total** | **5,104** | **228** | **\$1** | — | **\$2,782** | **0.0%** | **0** | **5,104/5,104 (100%)** |
