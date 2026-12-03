extends GutTest
## Beam pattern goldens from docs/design/dungeon-2.md §8 tests 12 and 22.


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _pid(sim: LocalSim) -> int:
	var ids := sim.player_ids()
	assert_gt(ids.size(), 0)
	return ids[0]


func _sim_at(x: float, y: float) -> LocalSim:
	var sim := LocalSim.new(SimConfig.new(), x, y, _catalog())
	sim.set_lobby_settings(LobbySettings.new())
	var p := sim.get_player(_pid(sim))
	p.hp = maxi(p.hp, 9999)
	return sim




func _beam_source(sim: LocalSim, x: float, y: float) -> EnemyState:
	# Test-only source. Official trash rows land in GE-6.
	var def := EnemyDef.from_json({
		"id": "beam_source",
		"name": "Beam Source",
		"rank": "normal",
		"base": {"hp": 240, "ward": 10, "contact": 0, "damage": {"beam": 22, "p1_beam": 20}},
		"move_speed": 0,
		"radius": 0.55,
		"aggro_radius": 10,
		"ai": {"type": "rooted", "pattern": "sentry_beam", "fire_interval_ticks": 60},
	})
	var eid: int = sim.spawn_enemy_from_def(def, x, y, 1)
	var e: EnemyState = sim.get_enemy(eid)
	assert_not_null(e)
	return e


func _angles_match(got_deg: float, want_deg: float, msg: String) -> void:
	var delta: float = fposmod(got_deg - want_deg + 180.0, 360.0) - 180.0
	assert_almost_eq(delta, 0.0, 1e-6, msg)


func test_official_beam_patterns_load() -> void:
	var cat := _catalog()
	for pid in ["sentry_beam", "seer_sweep", "regent_sweep", "regent_eclipse"]:
		var def := cat.pattern(pid)
		assert_not_null(def, pid)
		assert_eq(def.type, "beam", pid)


func test_regent_sweep_angles_match_the_golden_fixture() -> void:
	var cat := _catalog()
	var path := DataCatalog.repo_root().path_join("fixtures/beams/regent_sweep.json")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	assert_true(parsed is Dictionary)
	for c in parsed["cases"]:
		var def := cat.pattern(String(c["pattern_id"]))
		assert_not_null(def)
		var source: Array = c["source"]
		var target: Array = c["target"]
		var theta0: float = atan2(float(target[1]) - float(source[1]), float(target[0]) - float(source[0]))
		assert_almost_eq(rad_to_deg(theta0), float(c["theta0_deg"]), 1e-6)
		var n: int = def.beam_count if def.beam_count > 0 else 1
		for kv in c["active_k"]:
			var k: int = int(kv)
			var want: Array = c["expected_deg"][str(k)]
			assert_eq(want.size(), n, "beam count at k=%d" % k)
			for i in range(n):
				var got: float = rad_to_deg(BeamState.angle_rad(
					theta0, i, n, def.sweep_deg, def.sweep_ticks, k, def.alternate_dir
				))
				_angles_match(got, float(want[i]), "beam %d at k=%d (got %s)" % [i, k, str(got)])


func test_beam_is_silent_during_the_telegraph_then_hits_on_the_line() -> void:
	# Test 12: silent for 30 telegraph ticks; a target 5 tiles out is hit at k=0.
	var sim := _sim_at(13.5, 13.5)
	var pid := _pid(sim)
	var e: EnemyState = _beam_source(sim, 18.5, 13.5)
	# Give the Sentry the Regent sweep and the matching damage key so HP can be used.
	var p := sim.get_player(pid)
	p.x = 13.5
	p.y = 13.5
	p.prev_x = p.x
	p.prev_y = p.y
	p.hp = 9999
	e.aim = atan2(p.y - e.y, p.x - e.x)
	sim._fire_pattern(e, _catalog().pattern("regent_sweep"), sim.tick(), e.aim, 0)
	assert_eq(sim.live_beams().size(), 1)
	var beam: BeamState = sim.live_beams()[0]
	assert_true(beam.is_telegraph(sim.tick()))
	for _i in range(30):
		sim.step()
		assert_true(beam.last_hit_tick.is_empty(), "silent during the telegraph")
	assert_eq(sim.tick(), 30)
	assert_true(beam.is_active(sim.tick()))
	sim.step()
	assert_false(beam.last_hit_tick.is_empty(), "first hit on the line at active tick 0")


func test_beam_hit_interval_allows_the_first_hit_at_once() -> void:
	# Test 12: a target on the line is hit once, and not again for 10 ticks.
	var sim := _sim_at(13.5, 13.5)
	var pid := _pid(sim)
	var e: EnemyState = _beam_source(sim, 18.5, 13.5)
	var p := sim.get_player(pid)
	p.x = 13.5
	p.y = 13.5
	p.prev_x = p.x
	p.prev_y = p.y
	p.hp = 9999
	e.aim = atan2(p.y - e.y, p.x - e.x)
	# Official sentry_beam is only active for 10 ticks, so the second hit
	# would fall after it ends. A longer fixed beam isolates the interval rule.
	var probe := PatternDef.from_json({
		"id": "interval_probe",
		"type": "beam",
		"beams": 1,
		"aim": "aimed",
		"sweep_deg": 0,
		"sweep_ticks": 40,
		"telegraph_ticks": 20,
		"length": 10.0,
		"width": 0.5,
		"tick_interval_ticks": 10,
		"damage_key": "beam",
		"trigger": "timer",
	})
	sim._fire_pattern(e, probe, sim.tick(), e.aim, 0)
	# Telegraph is 20 ticks (s … s+19). Active starts at tick 20.
	for _t in range(20):
		var hp: int = p.hp
		sim.step()
		assert_eq(p.hp, hp, "silent during the sentry telegraph")
	assert_true(sim.live_beams()[0].is_active(sim.tick()))
	var hp_before: int = p.hp
	sim.step()
	assert_eq(p.hp, hp_before - 22, "first hit at once")
	var hp_hit: int = p.hp
	for _k in range(9):
		sim.step()
		assert_eq(p.hp, hp_hit, "no second hit for 9 more ticks")
	sim.step()
	assert_eq(p.hp, hp_hit - 22, "the next hit is allowed 10 ticks later")


func test_a_target_outside_the_telegraphed_wedge_is_never_hit() -> void:
	# Test 22: standing outside the swept wedge is never hit, for any seed.
	var cat := _catalog()
	var def := cat.pattern("regent_sweep")
	assert_not_null(def)
	# Several locked aims (seed does not change an aimed beam).
	var aims_deg: Array = [0.0, 45.0, 90.0, 180.0, 270.0]
	for aim_v in aims_deg:
		var theta0: float = deg_to_rad(float(aim_v))
		var sim := _sim_at(0.0, 0.0)
		var pid := _pid(sim)
		var e: EnemyState = _beam_source(sim, 18.5, 13.5)
		# A point 8 tiles from the source, 90° opposite the clockwise sweep.
		var safe_ang: float = theta0 - deg_to_rad(90.0)
		var p := sim.get_player(pid)
		p.x = e.x + cos(safe_ang) * 8.0
		p.y = e.y + sin(safe_ang) * 8.0
		p.prev_x = p.x
		p.prev_y = p.y
		p.hp = 9999
		var probe := BeamState.new()
		probe.def = def
		probe.theta0 = theta0
		assert_true(probe.point_outside_wedge(e.x, e.y, p.x, p.y), "point is outside the wedge at aim %s" % str(aim_v))
		sim._fire_pattern(e, def, sim.tick(), theta0, 0)
		var beam: BeamState = sim.live_beams()[0]
		beam.theta0 = theta0
		for _i in range(def.telegraph_ticks + def.sweep_ticks + 2):
			sim.step()
		assert_true(beam.last_hit_tick.is_empty(), "never hit outside the wedge at aim %s" % str(aim_v))


func test_beam_cancels_when_its_source_dies() -> void:
	var sim := _sim_at(13.5, 13.5)
	var pid := _pid(sim)
	var e: EnemyState = _beam_source(sim, 18.5, 13.5)
	var p := sim.get_player(pid)
	p.x = 13.5
	p.y = 13.5
	p.hp = 9999
	e.aim = atan2(p.y - e.y, p.x - e.x)
	sim._fire_pattern(e, _catalog().pattern("sentry_beam"), sim.tick(), e.aim, 0)
	sim.hurt_enemy(e.id, e.hp, pid)
	assert_false(e.alive)
	var hp0: int = p.hp
	for _i in range(40):
		sim.step()
	assert_eq(p.hp, hp0, "a cancelled beam deals no damage")
	for beam in sim.live_beams():
		assert_false(beam.live)


func test_beam_cancels_when_a_boss_starts_a_transition() -> void:
	var sim := _sim_at(40.0, 6.0)
	var pid := _pid(sim)
	var eid: int = sim.spawn_enemy("tallow_warden", 42.0, 6.0, 1)
	var e: EnemyState = sim.get_enemy(eid)
	assert_not_null(e)
	var p := sim.get_player(pid)
	p.hp = 9999
	sim._fire_pattern(e, _catalog().pattern("regent_sweep"), sim.tick(), 0.0, 0)
	assert_eq(sim.live_beams().size(), 1)
	assert_true(sim.live_beams()[0].live)
	# Cross the 66% threshold to start the packed Melt transition.
	sim.hurt_enemy(eid, e.hp - 3630, pid)
	assert_eq(e.phase_id(), "t1")
	assert_false(sim.live_beams()[0].live, "a transition cancels live beams")
