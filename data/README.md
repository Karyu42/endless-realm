# Shared game data

Versioned JSON loaded by both the Godot client and the Go server. Schemas live in
`data/schema/`. Times are **ticks** (20 Hz), angles are **degrees** in these files
and converted to radians (Godot 2D convention) at load. Distances are **tiles**.

This pack has the practice-yard enemies `burrmite` (`burr_spit`) and
`driftcap_spore` (`spore_ring`), the **Tallow Warden** boss and its Waxen
Acolyte adds, class bases and the three v0.1 class abilities, vision scaling
coefficients, client feel (`data/feel.json`), lobby UI copy and touch sizes (`data/lobby_ui.json`), gear UI copy, bag colours, number format, ledger action keys and ledger result messages (`data/gear_ui.json`, validated by `gear_ui.schema.json`), v0.1 loot tables, gear tier limits and the `boss_deep` row (`data/gear_tiers.json`, validated by `gear_tiers.schema.json`), overworld Reaches, rings, rosters and elite lairs (`data/wilds.json`, validated by `wilds.schema.json`), and a first tiny
slice of **the Hollowmere Vault** (`data/dungeons/hollowmere_vault.json`,
validated by `dungeons.schema.json`). Defeating the Warden opens the vault exit. The arena seals on the tick the Warden first takes damage (vision §6.1 rule 6a); the client shows “the doors are sealed.” A placement or position restore into a sealed arena lands at a deterministic safe spot outside the doorway; a returning player never lands inside a live fight. Official runs set `grants_persistent` true; the practice-yard entrance sets it false, so a practice vault grants nothing that persists outside it.
The `fixture_gap_ring` pattern used only by golden tests (to cover PCG32
`skip.start = "rng"`) lives in `fixtures/patterns/defs.json`, not in the
shipped game pack. Names and numbers follow
[`docs/design/content-v0.1.md`](../docs/design/content-v0.1.md).

The Godot client ships a copy under [`client/data/`](../client/data/) so the
JSON is packed into exports (`res://data`). `make sync-client-data` copies
`data/*.json` and `data/dungeons/*.json` there; `make data-validate` fails if the copies drift.

The PCG32 seeding rule and fixture contract are in [`fixtures/README.md`](../fixtures/README.md).
