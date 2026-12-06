extends GutTest
## Wall pattern goldens from docs/design/dungeon-2.md §8 tests 13, 14 and 21.


const SOLVE_SEEDS := 12
const SOLVE_WALLS := 40
const SOLVE_PERIOD := 60
const SOLVE_CLEARANCE := 0.55
const SOLVE_MOVE_TICKS := 5


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _pid(sim: LocalSim) -> int:
	var ids := sim.player_ids()
	assert_gt(ids.size(), 0)
	return ids[0]


func _arena_def() -> DungeonDef:
	# Test-only 27×27 room so arena-local matches world coordinates.
	return DungeonDef.from_json({
		"id": "wall_arena",
		"name": "Wall Arena",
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


func _source(sim: LocalSim, x: float, y: float) -> EnemyState:
	# Test-only source. Official Regent data lands in GE-7.
	var def := EnemyDef.from_json({
		"id": "wall_source",
		"name": "Wall Source",
		"rank": "normal",
		"base": {"hp": 150, "ward": 6, "contact": 0, "damage": {"p2_wall": 24}},
		"move_speed": 0,
		"radius": 0.45,
		"aggro_radius": 16,
		"ai": {"type": "rooted", "pattern": "regent_walls", "fire_interval_ticks": 1000},
	})
	var eid: int = sim.spawn_enemy_from_def(def, x, y, 1)
	var e: EnemyState = sim.get_enemy(eid)
	assert_not_null(e)
	return e


func _fixture() -> Dictionary:
	var path := DataCatalog.repo_root().path_join("fixtures/walls/gap.json")
	var f := FileAccess.open(path, FileAccess.READ)
	assert_not_null(f, path)
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	assert_typeof(parsed, TYPE_DICTIONARY)
	return parsed


func _live_of(sim: LocalSim, pattern_id: String, spawn_tick: int) -> Array[PatternBullet]:
	var out: Array[PatternBullet] = []
	for b in sim.snapshot().pattern_bullets:
		if b.pattern_id == pattern_id and b.spawn_tick == spawn_tick:
			out.append(b)
	return out


func test_official_wall_pattern_loads() -> void:
	var def := _catalog().pattern("regent_walls")
	assert_not_null(def)
	assert_eq(def.type, "wall")
	# from_cycle is Array[String]; compare via values.
	assert_eq(def.from_cycle.size(), 2)
	assert_eq(def.from_cycle[0], "north")
	assert_eq(def.from_cycle[1], "west")
	assert_eq(def.telegraph_ticks, 20)
	assert_true(def.one_hit_per_target)
	assert_eq(PatternDef.lifetime_ticks(def.range_tiles, def.speed), 184)


func test_wall_gap_geometry_matches_the_golden() -> void:
	# Test 13: omitted bullets, kept edge, shift clamp, and r = 0 / 46.
	var fixture := _fixture()
	var start: float = float(fixture["row_start"])
	var spacing: float = float(fixture["spacing"])
	var count: int = int(fixture["count"])
	var width: float = float(fixture["gap_width"])
	var positions := WallState.row_positions(start, spacing, count)
	assert_eq(positions.size(), 54)
	for case in fixture["cases"]:
		var name: String = String(case["name"])
		if case.has("removed"):
			var c: float = float(case["c"])
			var removed: Array = []
			var kept: Array = []
			for pos in positions:
				if WallState.in_gap(pos, c, width):
					removed.append(pos)
				else:
					kept.append(pos)
			assert_eq(removed.size(), 6, name)
			assert_eq(kept.size(), int(case["emitted"]), name)
			var want: Array = case["removed"]
			assert_eq(removed.size(), want.size(), name)
			for i in range(want.size()):
				assert_almost_eq(float(removed[i]), float(want[i]), 1e-6, name)
			if case.has("kept_edge"):
				assert_almost_eq(float(kept[0]), float(case["kept_edge"]), 1e-6, name)
		elif case.has("rolled"):
			var got: float = WallState.apply_shift(float(case["rolled"]), float(case["prev"]), float(fixture["gap_shift_max"]), true)
			assert_almost_eq(got, float(case["c"]), 1e-6, name)
		elif case.has("r"):
			var c2: float = WallState.gap_from_r(float(fixture["gap_min"]), float(fixture["gap_step"]), int(case["r"]))
			assert_almost_eq(c2, float(case["c"]), 1e-6, name)
	assert_eq(WallState.roll_max(2.0, 25.0, 0.5), 46)


func test_a_wall_emits_48_bullets_after_the_telegraph() -> void:
	var sim := _sim_in_arena(13.5, 24.0)
	var e := _source(sim, 13.5, 13.5)
	var def := _catalog().pattern("regent_walls")
	sim._fire_pattern(e, def, sim.tick(), 0.0, 0)
	assert_eq(sim.live_pending_walls().size(), 1)
	assert_eq(sim.live_pending_walls()[0].k, 0)
	assert_eq(sim.live_pending_walls()[0].side, "north")
	assert_eq(sim.live_pending_walls()[0].emit_tick, 20)
	for _i in range(20):
		sim.step()
		assert_eq(_live_of(sim, "regent_walls", 20).size(), 0)
	sim.step()
	var bullets: Array[PatternBullet] = _live_of(sim, "regent_walls", 20)
	assert_eq(bullets.size(), 48)
	for b in bullets:
		assert_eq(b.lifetime_ticks, 184)
		assert_almost_eq(b.speed, 3.0, 1e-6)
		assert_almost_eq(b.origin_y, 0.25, 1e-6)
		assert_almost_eq(b.angle_rad, PI * 0.5, 1e-6)


func test_wall_k_spawns_on_the_p2_cadence() -> void:
	# Test 14: wall k is planned at tick 60k, and bullets emit at 60k + 20.
	# Official P2 loop wiring is GE-7; this covers the cadence when fires land
	# on those ticks.
	var sim := _sim_in_arena(13.5, 24.0)
	var e := _source(sim, 13.5, 13.5)
	var def := _catalog().pattern("regent_walls")
	for k in range(3):
		sim._fire_pattern(e, def, 60 * k, 0.0, k)
	assert_eq(sim.live_pending_walls().size(), 3)
	for wall in sim.live_pending_walls():
		assert_eq(wall.spawn_tick, 60 * wall.k)
		assert_eq(wall.emit_tick, 60 * wall.k + 20)
		if wall.k % 2 == 0:
			assert_eq(wall.side, "north")
		else:
			assert_eq(wall.side, "west")
	for _i in range(21):
		sim.step()
	assert_eq(_live_of(sim, "regent_walls", 20).size(), 48)
	assert_eq(_live_of(sim, "regent_walls", 80).size(), 0)
	for _j in range(60):
		sim.step()
	assert_eq(_live_of(sim, "regent_walls", 80).size(), 48)
	for b in _live_of(sim, "regent_walls", 20):
		assert_eq(b.is_alive_at(20 + 183), true)
		assert_eq(b.is_alive_at(20 + 184), false)


func test_one_wall_damages_a_target_once() -> void:
	# Test 14: a player touched by 3 bullets of one wall takes 24 once.
	var sim := _sim_in_arena(13.5, 24.0)
	var pid := _pid(sim)
	var p := sim.get_player(pid)
	p.hp = 9999
	var e := _source(sim, 13.5, 13.5)
	var def := _catalog().pattern("regent_walls")
	sim._fire_pattern(e, def, sim.tick(), 0.0, 0)
	var wall: WallState = sim.live_pending_walls()[0]
	var stand_x: float = wall.gap_c + 4.0
	if stand_x > 25.0 or WallState.in_gap(stand_x, wall.gap_c, def.gap_width):
		stand_x = wall.gap_c - 4.0
	p.x = stand_x
	p.y = 13.5
	p.prev_x = p.x
	p.prev_y = p.y
	var overlaps := 0
	for _i in range(200):
		sim.step()
		var mid: int = sim.tick() - 1
		for b in sim.snapshot().pattern_bullets:
			if b.pattern_id != "regent_walls" or b.spawn_tick != 20:
				continue
			if not b.is_alive_at(mid):
				continue
			var pos := b.position_at_time(float(mid))
			var dx: float = pos.x - p.x
			var dy: float = pos.y - p.y
			var lim: float = b.radius_tiles + sim._config.player_radius_tiles
			if dx * dx + dy * dy <= lim * lim:
				overlaps += 1
		if sim.tick() > 20 + 184:
			break
	assert_gt(overlaps, 0, "the player should be touched by the wall")
	# overlaps is a per-tick count, so one pass of 3 bullets is several ticks.
	# The damage itself must be a single 24.
	assert_eq(p.hp, 9999 - 24, "one wall deals 24 once, even if several bullets touch")


func test_a_transition_cancels_a_pending_wall() -> void:
	var sim := LocalSim.new(SimConfig.new(), 40.0, 6.0, _catalog())
	sim.set_lobby_settings(LobbySettings.new())
	var pid := _pid(sim)
	sim.get_player(pid).hp = 9999
	var eid: int = sim.spawn_enemy("tallow_warden", 42.0, 6.0, 1)
	var e: EnemyState = sim.get_enemy(eid)
	assert_not_null(e)
	sim._fire_pattern(e, _catalog().pattern("regent_walls"), sim.tick(), 0.0, 0)
	assert_eq(sim.live_pending_walls().size(), 1)
	assert_true(sim.live_pending_walls()[0].live)
	sim.hurt_enemy(eid, e.hp - 3630, pid)
	assert_eq(e.phase_id(), "t1")
	assert_false(sim.live_pending_walls()[0].live, "a transition cancels a telegraphing wall")
	for _i in range(30):
		sim.step()
	assert_eq(_live_of(sim, "regent_walls", 20).size(), 0, "a cancelled wall never emits")


func test_emitted_wall_bullets_continue_through_a_transition() -> void:
	var sim := LocalSim.new(SimConfig.new(), 40.0, 6.0, _catalog())
	sim.set_lobby_settings(LobbySettings.new())
	var pid := _pid(sim)
	sim.get_player(pid).hp = 9999
	sim.configure_dungeon(_arena_def(), 42, 100, 1, 1, pid, 1, false)
	var eid: int = sim.spawn_enemy("tallow_warden", 13.5, 13.5, 1)
	var e: EnemyState = sim.get_enemy(eid)
	assert_not_null(e)
	sim._fire_pattern(e, _catalog().pattern("regent_walls"), sim.tick(), 0.0, 0)
	for _i in range(21):
		sim.step()
	assert_eq(_live_of(sim, "regent_walls", 20).size(), 48)
	# Parked outside so the walls do not hit the shooter; a pre-seal hurt_enemy
	# only lands when the shooter is inside the arena.
	var shooter := sim.get_player(pid)
	shooter.x = 13.5
	shooter.y = 13.5
	shooter.prev_x = shooter.x
	shooter.prev_y = shooter.y
	sim.hurt_enemy(eid, e.hp - 3630, pid)
	assert_eq(e.phase_id(), "t1")
	assert_eq(_live_of(sim, "regent_walls", 20).size(), 48, "in-flight wall bullets continue")


func test_wall_solvability_keeps_a_reachable_set() -> void:
	# Test 21: 12 seeds × 40 walls, a hit-free path exists from anywhere.
	# 27×27 cells, 4-connected, one tile every 5 ticks (4.5 tiles/s can cover
	# 1.125 tiles in that time). QA's official Go run uses a 100 tiles² margin.
	var def := _catalog().pattern("regent_walls")
	var smallest: int = 729
	for seed in range(1, SOLVE_SEEDS + 1):
		var walls: Array[WallState] = _planned_walls(seed, def)
		var area := _min_reachable_tiles(walls, def)
		assert_gt(area, 0, "seed %s left no reachable tiles" % str(seed))
		if area < smallest:
			smallest = area
	assert_gte(smallest, 100, "smallest reachable area was %s of 729" % str(smallest))


func _planned_walls(world_seed: int, def: PatternDef) -> Array[WallState]:
	var sim := _sim_in_arena(13.5, 24.0)
	sim.set_world_seed(world_seed)
	var e := _source(sim, 13.5, 13.5)
	for k in range(SOLVE_WALLS):
		sim._fire_pattern(e, def, SOLVE_PERIOD * k, 0.0, k)
	var out: Array[WallState] = []
	for wall in sim.live_pending_walls():
		out.append(wall)
	assert_eq(out.size(), SOLVE_WALLS)
	return out


func _min_reachable_tiles(walls: Array[WallState], def: PatternDef) -> int:
	var total: int = 27 * 27
	var safe := PackedByteArray()
	safe.resize(total)
	var reach := PackedByteArray()
	reach.resize(total)
	var nxt := PackedByteArray()
	nxt.resize(total)
	for i in range(total):
		reach[i] = 1
	var last_tick: int = SOLVE_PERIOD * (SOLVE_WALLS - 1) + def.telegraph_ticks + 184
	var smallest: int = 729
	var speed: float = def.speed
	var lifetime: int = 184
	var range_tiles: float = def.range_tiles
	for tick in range(last_tick + 1):
		for i in range(total):
			safe[i] = 1
		for wall in walls:
			var elapsed: int = tick - wall.emit_tick
			if elapsed < 0 or elapsed >= lifetime:
				continue
			var dist: float = speed * float(elapsed) * SimConstants.TICK_DT
			if dist >= range_tiles:
				continue
			var positions := WallState.row_positions(WallState.ROW_START, def.spacing, WallState.ROW_COUNT)
			for i2 in range(positions.size()):
				var along: float = positions[i2]
				if WallState.in_gap(along, wall.gap_c, def.gap_width):
					continue
				var bx: float
				var by: float
				if wall.side == "north":
					bx = wall.origin_x + along
					by = wall.origin_y + WallState.ROW_START + dist
				else:
					bx = wall.origin_x + WallState.ROW_START + dist
					by = wall.origin_y + along
				_mark_unsafe_tile(safe, bx, by)
		var can_step: bool = tick > 0 and (tick % SOLVE_MOVE_TICKS) == 0
		for i3 in range(total):
			nxt[i3] = 0
		for i3 in range(total):
			if reach[i3] == 0 or safe[i3] == 0:
				continue
			nxt[i3] = 1
			if not can_step:
				continue
			var cx: int = i3 % 27
			var cy: int = int(i3 / 27)
			if cx > 0 and safe[i3 - 1] != 0:
				nxt[i3 - 1] = 1
			if cx + 1 < 27 and safe[i3 + 1] != 0:
				nxt[i3 + 1] = 1
			if cy > 0 and safe[i3 - 27] != 0:
				nxt[i3 - 27] = 1
			if cy + 1 < 27 and safe[i3 + 27] != 0:
				nxt[i3 + 27] = 1
		for i4 in range(total):
			reach[i4] = nxt[i4]
		var tiles: int = 0
		for i5 in range(total):
			if reach[i5] != 0:
				tiles += 1
		if tiles < smallest:
			smallest = tiles
		if tiles == 0:
			return 0
	return smallest


func _mark_unsafe_tile(safe: PackedByteArray, bx: float, by: float) -> void:
	var r: float = SOLVE_CLEARANCE
	var min_x: int = clampi(int(floor(bx - r)), 0, 26)
	var max_x: int = clampi(int(floor(bx + r)), 0, 26)
	var min_y: int = clampi(int(floor(by - r)), 0, 26)
	var max_y: int = clampi(int(floor(by + r)), 0, 26)
	var r2: float = r * r
	for ty in range(min_y, max_y + 1):
		for tx in range(min_x, max_x + 1):
			var dx: float = (float(tx) + 0.5) - bx
			var dy: float = (float(ty) + 0.5) - by
			if dx * dx + dy * dy < r2:
				safe[ty * 27 + tx] = 0
