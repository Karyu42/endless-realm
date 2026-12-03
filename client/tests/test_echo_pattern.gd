extends GutTest
## Echo pattern goldens from docs/design/dungeon-2.md §8 tests 15 and 16.


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _pid(sim: LocalSim) -> int:
	var ids := sim.player_ids()
	assert_gt(ids.size(), 0)
	return ids[0]


func _arena_def() -> DungeonDef:
	# Test-only 27×27 room so the center is (13.5, 13.5). Not an official pack file.
	return DungeonDef.from_json({
		"id": "echo_arena",
		"name": "Echo Arena",
		"base_level": 20,
		"grants_persistent": false,
		"rooms": [
			{"id": "arena", "name": "Arena", "origin": [0.0, 0.0], "size": [27.0, 27.0], "arrival": [13.5, 13.5]},
		],
		"corridors": [],
	})


func _sim_in_arena(sx: float, sy: float) -> LocalSim:
	var cat := _catalog()
	var sim := LocalSim.new(SimConfig.new(), sx, sy, cat)
	sim.set_lobby_settings(LobbySettings.new())
	var p := sim.get_player(_pid(sim))
	p.hp = maxi(p.hp, 9999)
	sim.configure_dungeon(_arena_def(), 42, 100, 20, 20, _pid(sim), 20, false)
	p.x = sx
	p.y = sy
	p.prev_x = p.x
	p.prev_y = p.y
	return sim


func _source(sim: LocalSim, x: float, y: float) -> EnemyState:
	# Test-only source. Official Cantor / Seer / Regent rows land in GE-6 / GE-7.
	var def := EnemyDef.from_json({
		"id": "echo_source",
		"name": "Echo Source",
		"rank": "normal",
		"base": {"hp": 150, "ward": 6, "contact": 0, "damage": {"bolt": 20, "p1_echo": 26, "p3_lens": 28}},
		"move_speed": 0,
		"radius": 0.45,
		"aggro_radius": 16,
		"ai": {"type": "rooted", "pattern": "cantor_echo", "fire_interval_ticks": 50},
	})
	var eid: int = sim.spawn_enemy_from_def(def, x, y, 1)
	var e: EnemyState = sim.get_enemy(eid)
	assert_not_null(e)
	return e


func _live_of(sim: LocalSim, pattern_id: String, spawn_tick: int) -> Array[PatternBullet]:
	var out: Array[PatternBullet] = []
	for b in sim.snapshot().pattern_bullets:
		if b.pattern_id == pattern_id and b.spawn_tick == spawn_tick:
			out.append(b)
	return out


func _angles_match(got_deg: float, want_deg: float, msg: String) -> void:
	var delta: float = fposmod(got_deg - want_deg + 180.0, 360.0) - 180.0
	assert_almost_eq(delta, 0.0, 1e-6, msg)


func test_official_echo_patterns_load() -> void:
	var cat := _catalog()
	for pid in ["cantor_echo", "seer_echo_fan", "regent_echo_fan", "regent_echo_fan_p2", "regent_lens_fan"]:
		var def := cat.pattern(pid)
		assert_not_null(def, pid)
		assert_eq(def.type, "echo", pid)
		assert_not_null(def.child, pid)


func test_echo_mirror_point_matches_the_golden() -> void:
	# Test 15: source (18.5, 13.5), center (13.5, 13.5). 30 ticks later the
	# fan appears at (8.5, 13.5) with angles rotated 180°, and no further echo.
	# Stand off the echo origin so the delayed volley is not consumed on spawn.
	var sim := _sim_in_arena(13.5, 24.0)
	var e := _source(sim, 18.5, 13.5)
	var def := _catalog().pattern("regent_echo_fan")
	var aim: float = deg_to_rad(0.0)
	# A 3-bullet 24° fan aimed at a: angles a-12, a, a+12.
	var a_deg: float = 0.0
	sim._fire_pattern(e, def, sim.tick(), aim, 0)
	var first: Array[PatternBullet] = _live_of(sim, "regent_echo_fan", 0)
	assert_eq(first.size(), 3, "child fires at the spawn tick")
	var got_first: Array = []
	for b in first:
		got_first.append(rad_to_deg(b.angle_rad))
		assert_almost_eq(b.origin_x, 18.5, 1e-6)
		assert_almost_eq(b.origin_y, 13.5, 1e-6)
	for want in [a_deg - 12.0, a_deg, a_deg + 12.0]:
		var found := false
		for g in got_first:
			var delta: float = fposmod(float(g) - want + 180.0, 360.0) - 180.0
			if abs(delta) <= 1e-6:
				found = true
				break
		assert_true(found, "initial fan includes %s" % str(want))
	assert_eq(sim.live_pending_echoes().size(), 1)
	# Process ticks 0..29: still no echo bullets.
	for _i in range(30):
		sim.step()
		assert_eq(_live_of(sim, "regent_echo_fan", 30).size(), 0)
	# Tick 30 emits the echo once.
	sim.step()
	var echoed: Array[PatternBullet] = _live_of(sim, "regent_echo_fan", 30)
	assert_eq(echoed.size(), 3)
	for b in echoed:
		assert_almost_eq(b.origin_x, 8.5, 1e-6)
		assert_almost_eq(b.origin_y, 13.5, 1e-6)
	var want_echo: Array = [a_deg + 168.0, a_deg + 180.0, a_deg + 192.0]
	for want in want_echo:
		var found := false
		for b in echoed:
			var delta: float = fposmod(rad_to_deg(b.angle_rad) - want + 180.0, 360.0) - 180.0
			if abs(delta) <= 1e-6:
				found = true
				break
		assert_true(found, "echo fan includes %s" % str(want))
	# No further echo is scheduled.
	assert_eq(sim.live_pending_echoes().size(), 0)
	for _j in range(30):
		sim.step()
	assert_eq(_live_of(sim, "regent_echo_fan", 60).size(), 0, "echoes never echo again")


func test_cantor_echo_uses_the_room_center_and_a_20_tick_delay() -> void:
	# Test 15, Cantor case: same mirror rule, room center, 20-tick delay.
	var cat := _catalog()
	var room_def := DungeonDef.from_json({
		"id": "cantor_room",
		"name": "Cantor Room",
		"base_level": 20,
		"grants_persistent": false,
		"rooms": [
			{"id": "gallery", "name": "Gallery", "origin": [10.0, 10.0], "size": [10.0, 10.0]},
		],
		"corridors": [],
	})
	var sim := LocalSim.new(SimConfig.new(), 18.0, 15.0, cat)
	sim.set_lobby_settings(LobbySettings.new())
	var pid := _pid(sim)
	sim.get_player(pid).hp = 9999
	sim.configure_dungeon(room_def, 42, 100, 20, 20, pid, 20, false)
	var e := _source(sim, 18.0, 15.0)
	var def := cat.pattern("cantor_echo")
	assert_eq(def.delay_ticks, 20)
	e.aim = 0.0
	sim._fire_pattern(e, def, sim.tick(), e.aim, 0)
	assert_eq(_live_of(sim, "cantor_echo", 0).size(), 1)
	for _i in range(20):
		sim.step()
		assert_eq(_live_of(sim, "cantor_echo", 20).size(), 0)
	sim.step()
	var echoed: Array[PatternBullet] = _live_of(sim, "cantor_echo", 20)
	assert_eq(echoed.size(), 1)
	# Room center is (15, 15); source (18, 15) mirrors to (12, 15).
	assert_almost_eq(echoed[0].origin_x, 12.0, 1e-6)
	assert_almost_eq(echoed[0].origin_y, 15.0, 1e-6)
	_angles_match(rad_to_deg(echoed[0].angle_rad), 180.0, "cantor echo is rotated 180°")


func test_echo_points_fire_from_each_offset_with_the_same_angles() -> void:
	# Test 16: four fans at t+40 from the packed offsets, same absolute angles.
	var sim := _sim_in_arena(13.5, 13.5)
	var e := _source(sim, 13.5, 13.5)
	var def := _catalog().pattern("regent_lens_fan")
	var aim: float = deg_to_rad(30.0)
	sim._fire_pattern(e, def, sim.tick(), aim, 0)
	var first: Array[PatternBullet] = _live_of(sim, "regent_lens_fan", 0)
	assert_eq(first.size(), 3)
	var first_angles: Array = []
	for b in first:
		first_angles.append(b.angle_rad)
	for _i in range(40):
		sim.step()
		assert_eq(_live_of(sim, "regent_lens_fan", 40).size(), 0)
	sim.step()
	var echoed: Array[PatternBullet] = _live_of(sim, "regent_lens_fan", 40)
	assert_eq(echoed.size(), 12, "4 copies of the 3-bullet fan")
	var want_origins := {
		"2.5,2.5": 0,
		"24.5,2.5": 0,
		"2.5,24.5": 0,
		"24.5,24.5": 0,
	}
	for b in echoed:
		var key := "%s,%s" % [str(snapped(b.origin_x, 0.1)), str(snapped(b.origin_y, 0.1))]
		assert_true(want_origins.has(key), "unexpected origin %s" % key)
		want_origins[key] = int(want_origins[key]) + 1
		var matched := false
		for ang in first_angles:
			var delta: float = fposmod(rad_to_deg(b.angle_rad) - rad_to_deg(float(ang)) + 180.0, 360.0) - 180.0
			if abs(delta) <= 1e-6:
				matched = true
				break
		assert_true(matched, "point-mode echo keeps the original angle")
	for key in want_origins:
		assert_eq(int(want_origins[key]), 3, key)


func test_a_transition_cancels_pending_echoes() -> void:
	# Test 16: a transition at t+20 cancels the four pending point copies.
	var sim := LocalSim.new(SimConfig.new(), 40.0, 6.0, _catalog())
	sim.set_lobby_settings(LobbySettings.new())
	var pid := _pid(sim)
	sim.get_player(pid).hp = 9999
	var eid: int = sim.spawn_enemy("tallow_warden", 42.0, 6.0, 1)
	var e: EnemyState = sim.get_enemy(eid)
	assert_not_null(e)
	sim._fire_pattern(e, _catalog().pattern("regent_lens_fan"), sim.tick(), 0.0, 0)
	assert_eq(sim.live_pending_echoes().size(), 1)
	assert_true(sim.live_pending_echoes()[0].live)
	# Child bullets already in flight must continue.
	assert_eq(_live_of(sim, "regent_lens_fan", 0).size(), 3)
	for _i in range(20):
		sim.step()
	sim.hurt_enemy(eid, e.hp - 3630, pid)
	assert_eq(e.phase_id(), "t1")
	assert_false(sim.live_pending_echoes()[0].live, "a transition cancels pending echoes")
	# Already-fired child bullets continue.
	assert_gt(_live_of(sim, "regent_lens_fan", 0).size(), 0)
	for _j in range(25):
		sim.step()
	assert_eq(_live_of(sim, "regent_lens_fan", 40).size(), 0, "cancelled copies never appear")


func test_pending_echoes_cancel_when_the_source_dies() -> void:
	var sim := _sim_in_arena(13.5, 24.0)
	var pid := _pid(sim)
	sim.get_player(pid).hp = 9999
	var e := _source(sim, 13.5, 13.5)
	sim._fire_pattern(e, _catalog().pattern("regent_lens_fan"), sim.tick(), 0.0, 0)
	assert_eq(sim.live_pending_echoes().size(), 1)
	assert_true(sim.live_pending_echoes()[0].live)
	# Child bullets already in flight must continue.
	assert_eq(_live_of(sim, "regent_lens_fan", 0).size(), 3)
	sim.hurt_enemy(e.id, e.hp, pid)
	assert_false(e.alive)
	assert_gt(_live_of(sim, "regent_lens_fan", 0).size(), 0, "already-fired child bullets continue")
	for _i in range(45):
		sim.step()
	for pending in sim.live_pending_echoes():
		assert_false(pending.live, "source death cancels pending echoes")
	assert_eq(_live_of(sim, "regent_lens_fan", 40).size(), 0, "cancelled copies never appear")
