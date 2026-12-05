extends GutTest
## Cell hazard goldens from docs/design/dungeon-2.md §8 test 17, plus
## tick, slow, and cancel coverage.


const EDGE_CELLS := [1, 3, 5, 7]
const CENTER_CELL := 4
const SEED_COUNT := 10000


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _pid(sim: LocalSim) -> int:
	var ids := sim.player_ids()
	assert_gt(ids.size(), 0)
	return ids[0]


func _arena_def() -> DungeonDef:
	return DungeonDef.from_json({
		"id": "tide_arena",
		"name": "Tide Arena",
		"base_level": 20,
		"grants_persistent": false,
		"rooms": [
			{"id": "arena", "name": "Arena", "origin": [0.0, 0.0], "size": [27.0, 27.0], "arrival": [13.5, 13.5]},
		],
		"corridors": [],
	})


func _sim_in_arena(px: float, py: float) -> LocalSim:
	var cat := _catalog()
	var sim := LocalSim.new(SimConfig.new(), px, py, cat)
	sim.set_lobby_settings(LobbySettings.new())
	var p := sim.get_player(_pid(sim))
	p.hp = maxi(p.hp, 9999)
	sim.configure_dungeon(_arena_def(), 42, 100, 20, 20, _pid(sim), 20, false)
	p.x = px
	p.y = py
	p.prev_x = p.x
	p.prev_y = p.y
	return sim


func _source(sim: LocalSim, x: float = 13.5, y: float = 13.5) -> EnemyState:
	var def := EnemyDef.from_json({
		"id": "tide_source",
		"name": "Tide Source",
		"rank": "normal",
		"base": {"hp": 150, "ward": 6, "contact": 0, "damage": {"p3_tide": 14}},
		"move_speed": 0,
		"radius": 0.45,
		"aggro_radius": 16,
		"ai": {"type": "rooted", "pattern": "regent_tide", "fire_interval_ticks": 1000},
	})
	var eid: int = sim.spawn_enemy_from_def(def, x, y, 1)
	var e: EnemyState = sim.get_enemy(eid)
	assert_not_null(e)
	return e


func _official() -> PatternDef:
	var def: PatternDef = _catalog().pattern("regent_tide")
	assert_not_null(def)
	return def


func _choose(seed: int, prev: Array = []) -> Array[int]:
	var rng := PCG32.new(seed, 1)
	if not prev.is_empty():
		# Consume the first-wave draws so wave 2 starts at the same stream point.
		HazardState.choose_cells(rng, 3, 3, 3, [4], 2, [], true)
	return HazardState.choose_cells(rng, 3, 3, 3, [4], 2, prev, true)


func _fixture() -> Dictionary:
	var path := DataCatalog.repo_root().path_join("fixtures/hazards/tide_cells.json")
	var f := FileAccess.open(path, FileAccess.READ)
	assert_not_null(f, path)
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	assert_typeof(parsed, TYPE_DICTIONARY)
	return parsed


func _cell_center(cell: int) -> Vector2:
	var col: int = cell % 3
	var row: int = int(cell / 3)
	return Vector2(4.5 + float(col) * 9.0, 4.5 + float(row) * 9.0)


func test_official_tide_pattern_loads() -> void:
	var def := _official()
	assert_eq(def.type, "hazard")
	assert_eq(def.shape, "cell")
	assert_eq(def.placement, "grid_cells")
	assert_eq(def.grid_cols, 3)
	assert_eq(def.grid_rows, 3)
	assert_eq(def.cell_size, 9.0)
	assert_eq(def.cells_per_wave, 3)
	assert_eq(def.exclude_cells.size(), 1)
	assert_eq(def.exclude_cells[0], 4)
	assert_eq(def.max_edge_cells, 2)
	assert_true(def.no_repeat_prev)
	assert_eq(def.telegraph_ticks, 30)
	assert_eq(def.duration_ticks, 90)
	assert_eq(def.tick_interval_ticks, 10)
	assert_eq(def.damage_key, "p3_tide")
	assert_eq(def.slow_pct, 25.0)


func test_tide_cell_choice_matches_the_golden() -> void:
	var fixture := _fixture()
	assert_eq(int(fixture["center_cell"]), CENTER_CELL)
	for case in fixture["cases"]:
		var seed: int = PCG32.parse_u64(String(case["seed"]))
		var wave1: Array[int] = _choose(seed, [])
		var wave2: Array[int] = _choose(seed, wave1)
		assert_eq(wave1, _ints(case["wave1"]), "wave1 seed %s" % case["seed"])
		assert_eq(wave2, _ints(case["wave2"]), "wave2 seed %s" % case["seed"])


func _ints(raw: Variant) -> Array[int]:
	var out: Array[int] = []
	for v in raw:
		out.append(int(v))
	return out


func test_tide_invariants_hold_across_10000_seeds() -> void:
	for seed in range(SEED_COUNT):
		var wave1: Array[int] = _choose(seed, [])
		var wave2: Array[int] = _choose(seed, wave1)
		_assert_wave(wave1, "wave1 seed %d" % seed)
		_assert_wave(wave2, "wave2 seed %d" % seed)
		for cell in wave1:
			assert_false(wave2.has(cell), "seed %d reused cell %d" % [seed, cell])
		var again: Array[int] = _choose(seed, [])
		assert_eq(again, wave1, "seed %d is deterministic" % seed)


func _assert_wave(cells: Array[int], label: String) -> void:
	assert_eq(cells.size(), 3, label)
	assert_false(cells.has(CENTER_CELL), label)
	var unique: Dictionary = {}
	var edges: int = 0
	for cell in cells:
		assert_false(unique.has(cell), label)
		unique[cell] = true
		if EDGE_CELLS.has(cell):
			edges += 1
	assert_lte(edges, 2, label)


func test_center_cell_is_never_damaged_and_a_flooded_cell_ticks() -> void:
	var sim := _sim_in_arena(13.5, 13.5)
	var pid := _pid(sim)
	var p := sim.get_player(pid)
	p.hp = 9999
	var e := _source(sim)
	var def := _official()
	var spawn_tick: int = sim.tick()
	sim._fire_pattern(e, def, spawn_tick, 0.0, 0)
	assert_eq(sim.live_hazards().size(), 1)
	var h: HazardState = sim.live_hazards()[0]
	assert_eq(h.shape, "cell")
	assert_eq(h.cells.size(), 3)
	assert_false(h.cells.has(CENTER_CELL))
	# Telegraph: no damage and no slow in the center or a flooded cell.
	assert_true(h.is_telegraph(spawn_tick))
	assert_false(h.should_damage(spawn_tick))
	sim._tick_hazards(spawn_tick)
	assert_eq(p.hp, 9999)
	assert_eq(sim._player_stride_mult(p), 1.0)
	var flooded: int = h.cells[0]
	var pos := _cell_center(flooded)
	p.x = pos.x
	p.y = pos.y
	p.prev_x = p.x
	p.prev_y = p.y
	sim._tick_hazards(spawn_tick)
	assert_eq(p.hp, 9999, "no damage during the telegraph")
	# First active tick.
	var active: int = spawn_tick + def.telegraph_ticks
	assert_true(h.is_active(active))
	assert_true(h.should_damage(active))
	sim._tick = active
	assert_eq(sim._player_stride_mult(p), 0.75)
	sim._tick_hazards(active)
	assert_eq(p.hp, 9999 - 14)
	# Interval: no hit on the next tick, then a second hit at +10.
	sim._tick_hazards(active + 1)
	assert_eq(p.hp, 9999 - 14)
	assert_true(h.should_damage(active + 10))
	sim._tick_hazards(active + 10)
	assert_eq(p.hp, 9999 - 28)
	# The arena center never takes damage.
	p.x = 13.5
	p.y = 13.5
	p.prev_x = p.x
	p.prev_y = p.y
	sim._tick = active + 20
	assert_false(h.contains(13.5, 13.5))
	assert_eq(sim._player_stride_mult(p), 1.0)
	sim._tick_hazards(active + 20)
	assert_eq(p.hp, 9999 - 28)


func test_a_transition_cancels_tide_cells() -> void:
	var sim := LocalSim.new(SimConfig.new(), 40.0, 6.0, _catalog())
	sim.set_lobby_settings(LobbySettings.new())
	var pid := _pid(sim)
	sim.get_player(pid).hp = 9999
	var eid: int = sim.spawn_enemy("tallow_warden", 42.0, 6.0, 1)
	var e: EnemyState = sim.get_enemy(eid)
	assert_not_null(e)
	sim._fire_pattern(e, _official(), sim.tick(), 0.0, 0)
	assert_eq(sim.live_hazards().size(), 1)
	assert_true(sim.live_hazards()[0].live)
	sim.hurt_enemy(eid, e.hp - 3630, pid)
	assert_eq(e.phase_id(), "t1")
	assert_eq(sim.live_hazards().size(), 0, "a transition cancels tide cells")


func test_configure_and_defeat_clear_tide_cells() -> void:
	var sim := _sim_in_arena(13.5, 13.5)
	var pid := _pid(sim)
	var e := _source(sim)
	sim._fire_pattern(e, _official(), sim.tick(), 0.0, 0)
	assert_eq(sim.live_hazards().size(), 1)
	sim.configure_dungeon(_arena_def(), 42, 100, 20, 20, pid, 20, false)
	assert_eq(sim.live_hazards().size(), 0, "configure clears tide cells")
	e = _source(sim)
	sim._fire_pattern(e, _official(), sim.tick(), 0.0, 0)
	assert_eq(sim.live_hazards().size(), 1)
	# A Warden used as a stand-in boss so defeat takes the official clear path.
	var bid: int = sim.spawn_enemy("tallow_warden", 13.5, 13.5, 1)
	var boss: EnemyState = sim.get_enemy(bid)
	assert_not_null(boss)
	sim._fire_pattern(boss, _official(), sim.tick(), 0.0, 0)
	assert_gt(sim.live_hazards().size(), 0)
	sim.hurt_enemy(bid, boss.hp, pid)
	assert_eq(sim.live_hazards().size(), 0, "boss defeat clears tide cells")


func _grid_hazard(cells: Array, ox: float = 0.0, oy: float = 0.0) -> HazardState:
	var h := HazardState.new()
	h.shape = "cell"
	h.grid_cols = 3
	h.grid_rows = 3
	h.cell_size = 9.0
	h.origin_x = ox
	h.origin_y = oy
	var typed: Array[int] = []
	for c in cells:
		typed.append(int(c))
	h.cells = typed
	return h


## The owner's cell index, or -1 if the point is outside the 27x27 square.
## The point is the player centre.
func _cell_owner(px: float, py: float, ox: float = 0.0, oy: float = 0.0) -> int:
	var found: Array[int] = []
	for cell in range(9):
		if _grid_hazard([cell], ox, oy).contains(px, py):
			found.append(cell)
	assert_lte(found.size(), 1, "point (%.6f, %.6f) hit more than one cell" % [px, py])
	return found[0] if found.size() == 1 else -1


func test_shared_cell_edges_have_one_owner() -> void:
	# Interior edges belong to the higher-index cell. The last row and column
	# include their far edges. A point is tested at the player centre.
	assert_eq(_cell_owner(9.0, 4.5), 1)
	assert_eq(_cell_owner(4.5, 9.0), 3)
	assert_eq(_cell_owner(9.0, 9.0), 4)
	assert_eq(_cell_owner(18.0, 4.5), 2)
	assert_eq(_cell_owner(4.5, 18.0), 6)
	assert_eq(_cell_owner(18.0, 18.0), 8)
	assert_eq(_cell_owner(27.0, 0.0), 2)
	assert_eq(_cell_owner(0.0, 27.0), 6)
	assert_eq(_cell_owner(27.0, 13.5), 5)
	assert_eq(_cell_owner(13.5, 27.0), 7)
	assert_eq(_cell_owner(27.0, 27.0), 8)
	assert_eq(_cell_owner(0.0, 0.0), 0)
	assert_eq(_cell_owner(-0.000001, 0.0), -1)
	assert_eq(_cell_owner(0.0, -0.000001), -1)
	assert_eq(_cell_owner(27.000001, 13.5), -1)
	assert_eq(_cell_owner(13.5, 27.000001), -1)
	assert_eq(_cell_owner(27.000001, 27.000001), -1)
	# On the grid lines a point inside the square has exactly one owner.
	for x in [0.0, 4.5, 9.0, 13.5, 18.0, 22.5, 27.0]:
		for y in [0.0, 4.5, 9.0, 13.5, 18.0, 22.5, 27.0]:
			assert_gte(_cell_owner(x, y), 0, "inside (%.1f, %.1f)" % [x, y])


func test_a_player_on_a_shared_edge_is_hit_only_by_the_owner_cell() -> void:
	var def := _official()
	# Interior vertical edge at x=9, mid cell 0 / 1. The owner is cell 1.
	var sim := _sim_in_arena(9.0, 4.5)
	var p := sim.get_player(_pid(sim))
	p.hp = 9999
	var e := _source(sim)
	var spawn_tick: int = sim.tick()
	sim._fire_pattern(e, def, spawn_tick, 0.0, 0)
	var h: HazardState = sim.live_hazards()[0]
	# Force a known set: flood only cell 0, then only cell 1.
	h.cells = [0] as Array[int]
	var active: int = spawn_tick + def.telegraph_ticks
	sim._tick = active
	sim._tick_hazards(active)
	assert_eq(p.hp, 9999, "the lower-index neighbour does not own the edge")
	h.cells = [1] as Array[int]
	sim._tick_hazards(active + 10)
	assert_eq(p.hp, 9999 - 14, "the higher-index cell owns the shared edge")
	# Far corner belongs to the last cell.
	p.hp = 9999
	p.x = 27.0
	p.y = 27.0
	p.prev_x = p.x
	p.prev_y = p.y
	h.cells = [8] as Array[int]
	sim._tick_hazards(active + 20)
	assert_eq(p.hp, 9999 - 14, "the far corner is inside the last cell")
	p.hp = 9999
	p.x = 27.000001
	p.y = 27.0
	sim._tick_hazards(active + 30)
	assert_eq(p.hp, 9999, "just outside the grid is not hit")


func test_a_phase_change_cancels_cells_and_leaves_a_pool() -> void:
	var sim := LocalSim.new(SimConfig.new(), 40.0, 6.0, _catalog())
	sim.set_lobby_settings(LobbySettings.new())
	var pid := _pid(sim)
	var p := sim.get_player(pid)
	p.hp = 9999
	var eid: int = sim.spawn_enemy("tallow_warden", 42.0, 6.0, 1)
	var e: EnemyState = sim.get_enemy(eid)
	assert_not_null(e)
	var pools: PatternDef = _catalog().pattern("warden_pools")
	assert_not_null(pools)
	sim._fire_pattern(e, pools, sim.tick(), 0.0, 0)
	sim._fire_pattern(e, _official(), sim.tick(), 0.0, 0)
	var pool_n := 0
	var cell_n := 0
	for h in sim.live_hazards():
		if h.shape == "cell":
			cell_n += 1
		else:
			pool_n += 1
	assert_eq(pool_n, 1, "a pool is in flight")
	assert_eq(cell_n, 1, "a cell wave is in flight")
	sim.hurt_enemy(eid, e.hp - 3630, pid)
	assert_eq(e.phase_id(), "t1")
	pool_n = 0
	cell_n = 0
	for h in sim.live_hazards():
		if h.shape == "cell":
			cell_n += 1
		else:
			pool_n += 1
	assert_eq(cell_n, 0, "the phase change cancels the cell wave")
	assert_eq(pool_n, 1, "the in-flight pool keeps running")


func test_a_cancelled_wave_can_reuse_its_cells() -> void:
	var sim := _sim_in_arena(13.5, 13.5)
	var e := _source(sim)
	var def := _official()
	var t: int = sim.tick()
	sim._fire_pattern(e, def, t, 0.0, 0)
	var first: Array[int] = sim.live_hazards()[0].cells.duplicate()
	assert_eq(first.size(), 3)
	sim._cancel_hazards_from(e.id)
	assert_eq(sim.live_hazards().size(), 0)
	sim._fire_pattern(e, def, t, 0.0, 0)
	assert_eq(sim.live_hazards()[0].cells, first, "cancel clears previous-wave memory")


func test_a_phase_change_clears_cell_wave_memory() -> void:
	var sim := LocalSim.new(SimConfig.new(), 40.0, 6.0, _catalog())
	sim.set_lobby_settings(LobbySettings.new())
	var pid := _pid(sim)
	sim.get_player(pid).hp = 9999
	var eid: int = sim.spawn_enemy("tallow_warden", 42.0, 6.0, 1)
	var e: EnemyState = sim.get_enemy(eid)
	var def := _official()
	var t: int = sim.tick()
	sim._fire_pattern(e, def, t, 0.0, 0)
	var first: Array[int] = sim.live_hazards()[0].cells.duplicate()
	sim.hurt_enemy(eid, e.hp - 3630, pid)
	assert_eq(e.phase_id(), "t1")
	assert_eq(sim.live_hazards().size(), 0)
	sim._fire_pattern(e, def, t, 0.0, 0)
	assert_eq(sim.live_hazards()[0].cells, first, "a phase change clears previous-wave memory")


func test_configure_dungeon_clears_cell_wave_memory() -> void:
	var sim := _sim_in_arena(13.5, 13.5)
	var pid := _pid(sim)
	var e := _source(sim)
	sim._fire_pattern(e, _official(), sim.tick(), 0.0, 0)
	assert_false(sim._hazard_prev_cells.is_empty())
	sim.configure_dungeon(_arena_def(), 42, 100, 20, 20, pid, 20, false)
	assert_eq(sim.live_hazards().size(), 0)
	assert_true(sim._hazard_prev_cells.is_empty(), "configure_dungeon clears previous-wave memory")


func test_a_dead_source_stops_a_cell_wave() -> void:
	var sim := _sim_in_arena(13.5, 13.5)
	var p := sim.get_player(_pid(sim))
	p.hp = 9999
	var e := _source(sim)
	var def := _official()
	var spawn_tick: int = sim.tick()
	sim._fire_pattern(e, def, spawn_tick, 0.0, 0)
	var h: HazardState = sim.live_hazards()[0]
	var pos := _cell_center(h.cells[0])
	p.x = pos.x
	p.y = pos.y
	p.prev_x = p.x
	p.prev_y = p.y
	sim.hurt_enemy(e.id, e.hp, 0)
	assert_false(e.alive)
	var active: int = spawn_tick + def.telegraph_ticks
	sim._tick = active
	sim._tick_hazards(active)
	assert_eq(p.hp, 9999, "a wave does not tick after its source dies")
	assert_eq(sim.live_hazards().size(), 0)

