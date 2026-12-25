# MarketSense Detection, 50-Tag Taxonomy & Usage-Driven Pricing Overhaul — Roadmap

**State:** `READY FOR USER LIVE PARITY CHECK` (All Waves `M0`–`M7` Complete)

- [x] **Wave M0 (Baseline & Docs):** Read live `AGENTS.md` across all 4 repos, capture git/test/audit baselines, initialize minimal job docs (`ARCHITECTURE.md`, `ROADMAP.md`, `PROGRESS.md`).
- [x] **Wave M1 (Mod Origin Registry & Audit CLI):** Implement `MS_ModOriginResolver.lua`, `catalog.mods`, `MarketSense.RegisterModHints`, in-game Debug/Studio & Workbench `Origin` dropdown + composable search tokens + per-mod health strip + readable math-trail footer, parity export updates, and harness CLI (`--export-audit-slices`, `--record-ledger-batch`, `--verify-invariants`).
- [x] **Wave M2 (50-Tag 7-Axis Taxonomy & Legacy Purge):** Implement all 7 orthogonal tag axes, purge retired `Quality.*` and pruned `Theme.*` namespaces, add lazy per-revision inverted indexes in `MS_ItemsRegistry_Query.lua`, bump `SIGNATURE_VERSION`, update tests & Workbench bindings.
- [x] **Wave M3 (Usage-Driven 4-Stage Pricing Math):** Implement single-pass Build 42 Usage Graph Index, leaf-inherited `K_vanilla`-anchored asymptotic curves across all 13 domain pricers, and 2-pass recipe-graph conservation; bump `PRICING_HEURISTIC_VERSION`.
- [x] **Wave M4 (Exhaustive 1-by-1 Full-Catalog Audit):** Inspect 100% of items across all 13 root categories (`5,104/5,104` items) via `--export-audit-slices`, fix only generalizable rules, verify 0 invariant failures and 100% `approved` in `dataset-review-ledger.json`.
- [x] **Wave M5 (Downstream Consumer Migration):** Migrate `psychopatzCore` -> `DynamicTrading` -> `ProjectHoomans` cleanly to the 50-tag taxonomy with zero legacy shims and verify 0 remaining references to deleted tags.
- [x] **Wave M6 (Anti-Hardcoding Proof, Synthetic Mod Stress Suite & Golden Anchors):** Add `clone_mod_symmetry_and_synthetic_mods_test.lua`, export `tests/golden_economy_anchors.json` (204 anchors), rebuild manifest, and verify O(1) `GetPrice` performance budget.
- [x] **Wave M7 (Final 4-Repo Gate & Closure):** Run full test/lint/audit gates across all 4 repos, reconcile `ROADMAP.md` and `PROGRESS.md`, commit locally in strict order, and deliver morning report.
