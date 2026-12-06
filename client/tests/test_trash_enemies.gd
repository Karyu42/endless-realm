extends GutTest
## Orrery trash (dungeon-2 §2, §6.1, §9; tests 5 and 6) and the `sequence` AI and
## `line_drop` pattern those rows use.

const ROOM_COUNTS := {
	"lens_gallery": 7,
	"gear_vault": 6,
	"flooded_stacks": 8,
	"chart_room": 11,
}


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _pid(sim: LocalSim) -> int:
	var ids := sim.player_ids()
	assert_gt(ids.size(), 0)
	return ids[0]


func _arena_def() -> DungeonDef:
	# Test-only 60 x 60 room, not an official pack file.
	return DungeonDef.from_json({
		"id": "trash_arena",
		"name": "Trash Arena",
		"base_level": 20,
		"grants_persistent": false,
		"rooms": [
			{"id": "arena", "name": "Arena", "origin": [0.0, 0.0], "size": [60.0, 60.0], "arrival": [30.0, 30.0]},
		],
		"corridors": [],
	})


func _sim_with(enemy_id: String, ex: float, ey: float, px: float, py: float) -> LocalSim:
	var cat := _catalog()
	var sim := LocalSim.new(SimConfig.new(), px, py, cat)
	sim.set_lobby_settings(LobbySettings.new())
	var p := sim.get_player(_pid(sim))
	sim.configure_dungeon(_arena_def(), 42, 100, 20, 20, _pid(sim), 20, false)
	p.hp = 1000000
	p.x = px
	p.y = py
	p.prev_x = px
	p.prev_y = py
	sim.spawn_enemy(enemy_id, ex, ey, 20)
	return sim


func _hold_player(sim: LocalSim, px: float, py: float) -> void:
	var p := sim.get_player(_pid(sim))
	p.hp = 1000000
	p.x = px
	p.y = py


## Steps until the enemy is aggro'd; returns the sim tick of that step.
func _step_to_aggro(sim: LocalSim, e: EnemyState) -> int:
	for _i in range(60):
		sim.step()
		if e.aggro:
			return sim.tick() - 1
	return -1


# --- data rows ----------------------------------------------------------------

func test_trash_rows_match_the_design_table() -> void:
	var cat := _catalog()
	var want := {
		"gearclaw_crab": [200, 14, 24, 3.0, 0.5, 8.0, 12.0, "chase_hover"],
		"lumen_eel": [80, 2, 20, 5.5, 0.35, 8.0, 12.0, "sequence"],
		"spyglass_sentry": [240, 10, 0, 0.0, 0.55, 10.0, 14.0, "rooted"],
		"mirror_cantor": [150, 6, 10, 2.0, 0.45, 8.0, 12.0, "chase_hover"],
		"glasswater_seer": [1500, 16, 30, 1.5, 0.9, 12.0, 20.0, "sequence"],
	}
	for id in want:
		var d: EnemyDef = cat.enemy(id)
		assert_not_null(d, id)
		if d == null:
			continue
		var w: Array = want[id]
		assert_eq(d.base_hp, w[0], "%s hp" % id)
		assert_almost_eq(d.base_ward, float(w[1]), 1e-6, "%s ward" % id)
		assert_eq(d.contact_damage, w[2], "%s contact" % id)
		assert_almost_eq(d.move_speed, float(w[3]), 1e-6, "%s speed" % id)
		assert_almost_eq(d.radius, float(w[4]), 1e-6, "%s radius" % id)
		assert_almost_eq(d.aggro_radius, float(w[5]), 1e-6, "%s aggro" % id)
		assert_almost_eq(d.deaggro_radius, float(w[6]), 1e-6, "%s deaggro" % id)
		assert_eq(d.ai_type, w[7], "%s ai" % id)


func test_every_trash_pattern_resolves_with_its_damage_key() -> void:
	var cat := _catalog()
	for id in ["gearclaw_crab", "lumen_eel", "spyglass_sentry", "mirror_cantor", "glasswater_seer"]:
		var d: EnemyDef = cat.enemy(id)
		assert_gt(d.pattern_ids().size(), 0, id)
		for pid in d.pattern_ids():
			var pat := cat.pattern(pid)
			assert_not_null(pat, "%s -> %s" % [id, pid])
			if pat == null:
				continue
			for key in _damage_keys_of(pat):
				assert_true(d.damage.has(key), "%s has damage key %s for %s" % [id, key, pid])


func _damage_keys_of(pat: PatternDef) -> Array[String]:
	var out: Array[String] = []
	if pat.damage_key != "":
		out.append(pat.damage_key)
	if pat.child != null and pat.child.damage_key != "":
		out.append(pat.child.damage_key)
	return out


func test_seer_uses_its_final_patterns_and_the_sweep_and_fan_exist() -> void:
	var cat := _catalog()
	var seer: EnemyDef = cat.enemy("glasswater_seer")
	assert_eq(seer.pattern_ids(), PackedStringArray(["seer_sweep", "seer_echo_fan"]))
	assert_false(seer.pattern_ids().has("chase_hover"))
	assert_eq(seer.ai_type, "sequence", "the stub chase_hover is gone")
	assert_true(seer.no_leash, "§6.1: the Seer does not leash")
	assert_eq(cat.pattern("seer_sweep").type, "beam")
	assert_eq(cat.pattern("seer_echo_fan").type, "echo")


# --- HP goldens (tests 5 and 6) ------------------------------------------------

func _hp(id: String, level: int, n: int) -> int:
	var cat := _catalog()
	var d: EnemyDef = cat.enemy(id)
	var kind: String = d.party_scaling if d.party_scaling != "" else "normal"
	return cat.scaling.encounter_hp(d.base_hp, level, n, kind)


func test_trash_hp_goldens_at_e20() -> void:
	var rows := {
		"gearclaw_crab": [390, 2028, 2145, 6942],
		"lumen_eel": [156, 811, 858, 2777],
		"spyglass_sentry": [468, 2434, 2574, 8330],
		"mirror_cantor": [293, 1521, 1609, 5207],
	}
	for id in rows:
		var got: Array = [_hp(id, 20, 1), _hp(id, 20, 8), _hp(id, 20, 9), _hp(id, 20, 50)]
		assert_eq(got, rows[id], id)


func test_seer_hp_goldens() -> void:
	assert_eq(_hp("glasswater_seer", 16, 1), 2625)
	assert_eq(_hp("glasswater_seer", 18, 1), 2775)
	assert_eq(_hp("glasswater_seer", 20, 1), 2925)


# --- room spawns ----------------------------------------------------------------

func test_room_spawns_match_the_room_table() -> void:
	var cat := _catalog()
	var def: DungeonDef = cat.dungeon("sunken_orrery")
	var want := {
		"lens_gallery": {"mirror_cantor": 3, "lumen_eel": 4},
		"gear_vault": {"gearclaw_crab": 4, "spyglass_sentry": 2},
		"flooded_stacks": {"lumen_eel": 6, "mirror_cantor": 2},
		"chart_room": {"gearclaw_crab": 3, "spyglass_sentry": 2, "mirror_cantor": 2, "lumen_eel": 4},
	}
	var seen: Dictionary = {}
	for room in def.rooms:
		var rid: String = String(room.get("id", ""))
		var counts: Dictionary = {}
		var total: int = 0
		var origin: Array = room["origin"]
		var size: Array = room["size"]
		for s in room.get("spawns", []):
			var eid: String = String(s["enemy_id"])
			assert_not_null(cat.enemy(eid), "%s spawns a known enemy %s" % [rid, eid])
			if cat.enemy(eid) != null and cat.enemy(eid).is_boss():
				continue # a boss is not trash; its own tests cover its spawn
			counts[eid] = int(counts.get(eid, 0)) + 1
			total += 1
			assert_true(float(s["x"]) > float(origin[0]) and float(s["x"]) < float(origin[0]) + float(size[0]), "%s x in room" % rid)
			assert_true(float(s["y"]) > float(origin[1]) and float(s["y"]) < float(origin[1]) + float(size[1]), "%s y in room" % rid)
		if ROOM_COUNTS.has(rid):
			seen[rid] = true
			assert_eq(total, ROOM_COUNTS[rid], "%s spawn count" % rid)
			assert_eq(counts, want[rid], "%s composition" % rid)
		else:
			assert_eq(total, 0, "%s has no trash spawns here" % rid)
	assert_eq(seen.size(), ROOM_COUNTS.size())


# --- line_drop --------------------------------------------------------------------

func test_eel_wake_geometry() -> void:
	var cat := _catalog()
	var pat := cat.pattern("eel_wake")
	assert_eq(pat.type, "line_drop")
	assert_eq(pat.emits, 5)
	assert_eq(pat.emit_interval_ticks, 2)
	assert_eq(pat.angles_rel_heading, [150.0, -150.0] as Array[float])
	var bullets := pat.emit(1, 10.0, 12.0, deg_to_rad(90.0), 0)
	assert_eq(bullets.size(), 2)
	var got: Array[float] = []
	for b in bullets:
		assert_almost_eq(b.origin_x, 10.0, 1e-6)
		assert_almost_eq(b.origin_y, 12.0, 1e-6)
		got.append(fposmod(rad_to_deg(b.angle_rad), 360.0))
	got.sort()
	# 90 + 150 = 240 and 90 - 150 = -60 = 300.
	assert_almost_eq(got[0], 240.0, 1e-4)
	assert_almost_eq(got[1], 300.0, 1e-4)


# --- the Seer's sequence --------------------------------------------------------------

func _record_seer_fires(sim: LocalSim, e: EnemyState, ticks: int) -> Dictionary:
	var fires: Dictionary = {}
	for _i in range(ticks):
		_hold_player(sim, e.x + 6.0, e.y)
		sim.step()
		var t: int = sim.tick() - 1
		for beam in sim.live_beams():
			if beam.spawn_tick == t:
				fires[t] = "seer_sweep"
		for b in sim.snapshot().pattern_bullets:
			if b.pattern_id == "seer_echo_fan" and b.spawn_tick == t:
				fires[t] = "seer_echo_fan"
	return fires


func test_seer_fires_on_a_fixed_260_tick_loop() -> void:
	var sim := _sim_with("glasswater_seer", 30.0, 30.0, 36.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	var t0: int = _step_to_aggro(sim, e)
	assert_gte(t0, 0, "the Seer wakes with the player 6 tiles away")
	var fires := _record_seer_fires(sim, e, 330)
	# Fire ticks are measured from the tick the Seer wakes: 40 / 140 / 190, then the loop restarts.
	var rel: Dictionary = {}
	for t in fires:
		rel[int(t) - t0] = fires[t]
	assert_eq(rel.get(40, ""), "seer_sweep")
	assert_eq(rel.get(140, ""), "seer_echo_fan")
	assert_eq(rel.get(190, ""), "seer_echo_fan")
	assert_eq(rel.get(300, ""), "seer_sweep", "260 ticks (13 s) after the first sweep")
	# The 140 and 190 fans each echo once, 30 ticks later; nothing else fires.
	assert_eq(rel.get(170, ""), "seer_echo_fan", "echo of the 140 fan")
	assert_eq(rel.get(220, ""), "seer_echo_fan", "echo of the 190 fan")
	assert_eq(rel.size(), 6, "nothing else fires in that window: %s" % str(rel))


func test_seer_holds_five_to_seven_tiles() -> void:
	var sim := _sim_with("glasswater_seer", 30.0, 30.0, 33.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	_step_to_aggro(sim, e)
	for _i in range(60):
		_hold_player(sim, 33.0, 30.0)
		sim.step()
	var d: float = Vector2(e.x - 33.0, e.y - 30.0).length()
	assert_gte(d, 4.9, "backs off to the 5 tile edge")


func test_seer_uses_the_matron_leash_rule() -> void:
	# Same field as the Matron: no_leash + deaggro_radius 20 + leash 16.
	# No leash while any eligible player is within 20; the 16-tile leash
	# applies once none is.
	var cat := _catalog()
	var def: EnemyDef = cat.enemy("glasswater_seer")
	assert_true(def.no_leash)
	assert_almost_eq(def.deaggro_radius, 20.0, 1e-6)
	assert_almost_eq(def.leash, 16.0, 1e-6)
	var sim := _sim_with("glasswater_seer", 20.0, 30.0, 30.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	_step_to_aggro(sim, e)
	# Walk the Seer past 16 from home with the player still inside 20.
	for _i in range(400):
		_hold_player(sim, e.x + 19.0, e.y)
		sim.step()
	assert_true(e.aggro, "still aggroed past the 16-tile leash, player within 20")
	assert_gt(Vector2(e.x - e.home_x, e.y - e.home_y).length(), 16.0)
	# 21 tiles from the Seer, not from home: aggro drops and the 16-tile leash applies.
	_hold_player(sim, e.x + 21.0, e.y)
	sim.step()
	assert_false(e.aggro, "drops when no eligible player is within 20")
	var past: float = Vector2(e.x - e.home_x, e.y - e.home_y).length()
	assert_gt(past, 16.0)
	for _i in range(40):
		_hold_player(sim, e.x + 21.0, e.y)
		sim.step()
	assert_lt(Vector2(e.x - e.home_x, e.y - e.home_y).length(), past, "returns toward home once leashed")


# --- the Eel's lane --------------------------------------------------------------------

func test_eel_telegraphs_dashes_drops_a_wake_and_wanders() -> void:
	var sim := _sim_with("lumen_eel", 30.0, 30.0, 35.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	var t0: int = _step_to_aggro(sim, e)
	assert_gte(t0, 0)
	var start_x: float = e.x
	var wake_ticks: Dictionary = {}
	var x_at: Dictionary = {0: e.x}
	for _i in range(60):
		var k: int = sim.tick() - t0
		# The lane locks on tick 10. After that the player steps aside so no wake
		# bullet is consumed by a hit on the tick it spawns.
		if k <= 10:
			_hold_player(sim, 35.0, 30.0)
		else:
			_hold_player(sim, 30.0, 39.0)
		sim.step()
		var t: int = sim.tick() - 1
		x_at[t - t0] = e.x
		for b in sim.snapshot().pattern_bullets:
			if b.pattern_id == "eel_wake":
				wake_ticks[b.spawn_tick - t0] = true
	# 10 tick telegraph: no movement, no wake.
	for k in range(0, 10):
		assert_almost_eq(float(x_at[k]), start_x, 1e-6, "telegraph tick %d" % k)
	assert_false(wake_ticks.keys().any(func(k): return k < 10), "no wake during the telegraph")
	# 10 ticks of 11 tiles / s along the locked +x lane.
	assert_almost_eq(float(x_at[19]) - start_x, 5.5, 0.02, "dash covers 5.5 tiles")
	var wake_keys: Array = wake_ticks.keys()
	wake_keys.sort()
	assert_eq(wake_keys, [10, 12, 14, 16, 18], "5 drops, every 2 ticks, from the dash start")
	assert_gt(absf(float(x_at[20]) - float(x_at[19])) + absf(e.y - 30.0), 0.0, "wander starts after the dash")


# --- the other three use the existing AI -------------------------------------------------

func _first_fire(sim: LocalSim, px: float, py: float, wanted: String) -> int:
	for _i in range(80):
		_hold_player(sim, px, py)
		sim.step()
		var t: int = sim.tick() - 1
		for b in sim.snapshot().pattern_bullets:
			if b.pattern_id == wanted and b.spawn_tick == t:
				return t
		for beam in sim.live_beams():
			if beam.spawn_tick == t and beam.def.id == wanted:
				return t
	return -1


func test_crab_fires_a_three_bullet_clack_fan() -> void:
	var sim := _sim_with("gearclaw_crab", 30.0, 30.0, 36.0, 30.0)
	var t: int = _first_fire(sim, 36.0, 30.0, "crab_clack")
	assert_gte(t, 0, "the crab fires its fan")
	var shots := 0
	for b in sim.snapshot().pattern_bullets:
		if b.pattern_id == "crab_clack" and b.spawn_tick == t:
			shots += 1
	assert_eq(shots, 3)


func test_sentry_is_rooted_and_fires_its_beam() -> void:
	var sim := _sim_with("spyglass_sentry", 30.0, 30.0, 38.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	var t: int = _first_fire(sim, 38.0, 30.0, "sentry_beam")
	assert_gte(t, 0, "the sentry fires its beam")
	assert_almost_eq(e.x, 30.0, 1e-6, "rooted")
	assert_almost_eq(e.y, 30.0, 1e-6, "rooted")


func test_cantor_fires_its_echo_fan() -> void:
	var sim := _sim_with("mirror_cantor", 30.0, 30.0, 36.0, 30.0)
	assert_gte(_first_fire(sim, 36.0, 30.0, "cantor_echo"), 0)


func test_eel_dash_stops_at_a_wall_and_the_wake_keeps_to_schedule() -> void:
	var sim := _sim_with("lumen_eel", 30.0, 30.0, 35.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	# A wall two tiles into the locked +x lane. The unblocked dash would cover 5.5.
	sim.set_blocking_tile(32, 29, true)
	sim.set_blocking_tile(32, 30, true)
	sim.set_blocking_tile(32, 31, true)
	var t0: int = _step_to_aggro(sim, e)
	assert_gte(t0, 0)
	var start_x: float = e.x
	var x_at: Dictionary = {0: e.x}
	var wake_ticks: Dictionary = {}
	for _i in range(60):
		var k: int = sim.tick() - t0
		if k <= 10:
			_hold_player(sim, 35.0, 30.0)
		else:
			_hold_player(sim, 30.0, 39.0)
		sim.step()
		var t: int = sim.tick() - 1
		x_at[t - t0] = e.x
		for b in sim.snapshot().pattern_bullets:
			if b.pattern_id == "eel_wake":
				wake_ticks[b.spawn_tick - t0] = true
	assert_almost_eq(start_x, 30.0, 1e-6)
	assert_lt(float(x_at[19]) - start_x, 2.05, "the wall stops the dash short of 5.5 tiles")
	assert_gt(float(x_at[19]) - start_x, 1.5, "the dash still reaches the wall")
	assert_almost_eq(float(x_at[19]), float(x_at[14]), 1e-6, "parked at the wall for the rest of the dash")
	var wake_keys: Array = wake_ticks.keys()
	wake_keys.sort()
	assert_eq(wake_keys, [10, 12, 14, 16, 18], "wake keeps to schedule after the stop")


func test_eel_wander_uses_the_shared_pcg32_stream() -> void:
	var sim := _sim_with("lumen_eel", 30.0, 30.0, 35.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	var t0: int = _step_to_aggro(sim, e)
	assert_gte(t0, 0)
	# Wander starts on the first tick after the 10-tick telegraph and 10-tick dash.
	var wander_tick: int = -1
	var angle_before := 0.0
	for _i in range(30):
		var k: int = sim.tick() - t0
		if k <= 10:
			_hold_player(sim, 35.0, 30.0)
		else:
			_hold_player(sim, 30.0, 39.0)
		if k == 20:
			angle_before = e.wander_angle
			wander_tick = sim.tick()
		sim.step()
		if k == 20:
			break
	assert_eq(wander_tick, t0 + 20)
	var rng := PCG32.new(sim._mix_seed(sim._world_seed, e.id, wander_tick), 1)
	var want: float = (float(rng.uint32()) / 4294967296.0) * TAU
	assert_almost_eq(e.wander_angle, want, 1e-12, "sequence wander uses PCG32.new(mix, 1).uint32()")
	assert_ne(e.wander_angle, angle_before)


# --- de-aggro clears outstanding patterns (vision §3.5) --------------------------------

func _open_world_sim(enemy_id: String, ex: float, ey: float, px: float, py: float) -> LocalSim:
	var sim := LocalSim.new(SimConfig.new(), px, py, _catalog())
	sim.set_lobby_settings(LobbySettings.new())
	var p := sim.get_player(_pid(sim))
	p.hp = 1000000
	sim.spawn_enemy(enemy_id, ex, ey, 20)
	return sim


func _bullets_of(sim: LocalSim, pattern_id: String) -> Array[PatternBullet]:
	var out: Array[PatternBullet] = []
	for b in sim.snapshot().pattern_bullets:
		if b.pattern_id == pattern_id:
			out.append(b)
	return out


## Runs the Eel until `drops` wake bullets exist, then returns the tick it stopped on.
func _step_eel_into_its_wake(sim: LocalSim, e: EnemyState, drops: int) -> void:
	_step_to_aggro(sim, e)
	for _i in range(60):
		_hold_player(sim, e.x + 5.0, e.y)
		sim.step()
		if _bullets_of(sim, "eel_wake").size() >= drops:
			return


func _check_eel_wake_stops_after_deaggro(sim: LocalSim) -> void:
	var e: EnemyState = sim._enemies[0]
	_step_eel_into_its_wake(sim, e, 2)
	assert_eq(_bullets_of(sim, "eel_wake").size(), 2, "mid-dash: two drops so far")
	assert_gt(sim._pattern_jobs.size(), 0, "the drop is still running")
	# Nobody within the 12-tile de-aggro range.
	_hold_player(sim, e.x + 40.0, e.y)
	sim.step()
	assert_false(e.aggro)
	assert_eq(sim._pattern_jobs.size(), 0, "the drop job is cancelled")
	assert_eq(_bullets_of(sim, "eel_wake").size(), 0, "in-flight wake bullets are cleared")
	var drop_tick: int = sim.tick()
	for _i in range(30):
		_hold_player(sim, e.x + 40.0, e.y)
		sim.step()
		assert_eq(_bullets_of(sim, "eel_wake").size(), 0, "no wake emits after the drop")
	assert_gte(sim.tick(), drop_tick + 30)


func test_eel_wake_does_not_keep_emitting_after_a_wilds_deaggro() -> void:
	_check_eel_wake_stops_after_deaggro(_open_world_sim("lumen_eel", 30.0, 30.0, 35.0, 30.0))


func test_eel_wake_does_not_keep_emitting_after_a_dungeon_deaggro() -> void:
	_check_eel_wake_stops_after_deaggro(_sim_with("lumen_eel", 30.0, 30.0, 35.0, 30.0))



func test_a_dungeon_deaggro_leaves_hp_and_n_peak_untouched() -> void:
	# The HP and n_peak reset is a Wilds rule only; a dungeon de-aggro keeps both.
	var sim := _sim_with("gearclaw_crab", 30.0, 30.0, 35.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	_step_to_aggro(sim, e)
	assert_eq(e.n_peak, 1)
	var start_max: int = e.max_hp()
	sim.hurt_enemy(e.id, 40, _pid(sim))
	assert_lt(e.hp, start_max)
	# Raise n_peak the same way a second in-room player would (the manually
	# spawned crab is not on a room wave, so the room sampler would miss it).
	sim._apply_n_peak(e, 2)
	assert_eq(e.n_peak, 2)
	assert_gt(e.max_hp(), start_max)
	var after_scale: int = e.hp
	_drop_aggro(sim, e)
	assert_eq(e.n_peak, 2, "a dungeon de-aggro does not reset n_peak")
	assert_eq(e.hp, after_scale, "a dungeon de-aggro does not restore HP")


func test_deaggro_resets_the_eel_sequence() -> void:
	var sim := _open_world_sim("lumen_eel", 30.0, 30.0, 35.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	_step_eel_into_its_wake(sim, e, 2)
	assert_gt(e.seq_index, 0)
	_hold_player(sim, e.x + 40.0, e.y)
	sim.step()
	assert_false(e.aggro)
	assert_eq(e.seq_index, 0)
	assert_eq(e.seq_age, 0)
	assert_false(e.seq_fire_done)
	assert_almost_eq(e.seq_dash_dx, 0.0, 1e-9)


## Steps the Seer until its sweep is live; leaves the player in range.
func _step_seer_into_its_sweep(sim: LocalSim, e: EnemyState) -> void:
	_step_to_aggro(sim, e)
	for _i in range(120):
		_hold_player(sim, e.x + 6.0, e.y)
		sim.step()
		if sim.live_beams().size() > 0:
			return


func test_seer_sweep_is_gone_after_deaggro_and_not_live_on_reaggro() -> void:
	var sim := _open_world_sim("glasswater_seer", 30.0, 30.0, 36.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	_step_seer_into_its_sweep(sim, e)
	assert_eq(sim.live_beams().size(), 1, "the sweep is live while it fires")
	# Nobody within the 20-tile de-aggro range.
	_hold_player(sim, e.x + 40.0, e.y)
	sim.step()
	assert_false(e.aggro)
	assert_eq(sim.live_beams().size(), 0, "the sweep does not outlive the aggro")
	for _i in range(20):
		_hold_player(sim, e.x + 40.0, e.y)
		sim.step()
	assert_eq(sim.live_beams().size(), 0)
	# Aggro starts again: no leftover sweep, and the sequence starts from its first step.
	_hold_player(sim, e.x + 6.0, e.y)
	for _i in range(5):
		sim.step()
		if e.aggro:
			break
	assert_true(e.aggro)
	assert_eq(sim.live_beams().size(), 0, "no leftover sweep when aggro starts again")
	assert_lte(e.seq_age, 1, "the sequence starts over: still inside the first wait")


func test_pending_seer_echo_is_cleared_by_deaggro() -> void:
	var sim := _open_world_sim("glasswater_seer", 30.0, 30.0, 36.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	var t0: int = _step_to_aggro(sim, e)
	# The first fan fires at +140; its echo comes 30 ticks later.
	for _i in range(160):
		_hold_player(sim, e.x + 6.0, e.y)
		sim.step()
		if sim.live_pending_echoes().size() > 0:
			break
	assert_eq(sim.live_pending_echoes().size(), 1)
	assert_lt(sim.tick() - t0, 170)
	_hold_player(sim, e.x + 40.0, e.y)
	sim.step()
	assert_eq(sim.live_pending_echoes().size(), 0)
	for _i in range(60):
		_hold_player(sim, e.x + 40.0, e.y)
		sim.step()
		assert_eq(_bullets_of(sim, "seer_echo_fan").size(), 0, "neither the fan nor its echo is left")


func test_wall_clip_applies_only_to_the_eel_dash() -> void:
	# Before the dash the Eel closes to its band with plain movement; a blocked
	# tile in the way does not stop it (as on main).
	var sim := _sim_with("lumen_eel", 30.0, 30.0, 38.0, 30.0)
	sim.set_blocking_tile(31, 29, true)
	sim.set_blocking_tile(31, 30, true)
	sim.set_blocking_tile(31, 31, true)
	var e: EnemyState = sim._enemies[0]
	for _i in range(40):
		_hold_player(sim, 38.0, 30.0)
		sim.step()
		if e.seq_index > 0:
			break
	assert_gt(e.x, 31.9, "closing in is not wall-clipped")


func test_deaggro_ends_a_tether_the_enemy_started() -> void:
	var sim := _open_world_sim("lumen_eel", 30.0, 30.0, 35.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	_step_to_aggro(sim, e)
	var other: int = sim.alloc_player_id()
	assert_true(sim.add_player(other, {"x": 36.0, "y": 30.0}))
	sim._apply_pending_roster()
	sim.get_player(other).hp = 1000000
	sim._fire_pattern(e, _catalog().pattern("regent_tether"), sim.tick(), 0.0, 0)
	assert_eq(sim.live_tethers().size(), 1)
	for id in sim.player_ids():
		var p := sim.get_player(id)
		p.x = e.x + 40.0
		p.y = e.y
	sim.step()
	assert_false(e.aggro)
	assert_eq(sim.live_tethers().size(), 0)


# --- the pack reset, item by item (GD ruling) ------------------------------------------------

func _drop_aggro(sim: LocalSim, e: EnemyState) -> void:
	_hold_player(sim, e.x + 40.0, e.y)
	sim.step()
	assert_false(e.aggro)


func test_pack_reset_keeps_player_owned_effects() -> void:
	var sim := _open_world_sim("lumen_eel", 30.0, 30.0, 35.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	_step_eel_into_its_wake(sim, e, 2)
	# Another enemy's bullets are not this encounter's.
	sim.spawn_enemy("gearclaw_crab", 80.0, 80.0, 20)
	var crab: EnemyState = sim._enemies[1]
	sim._fire_pattern(crab, _catalog().pattern("crab_clack"), sim.tick(), 0.0, 0)
	var crab_bullets: int = _bullets_of(sim, "crab_clack").size()
	assert_gt(crab_bullets, 0)
	# Player-owned: a shot in flight and ability state.
	var pid: int = _pid(sim)
	var player := sim.get_player(pid)
	player.aim = PI
	sim._spawn_projectile(player, sim.tick())
	var shot: SimProjectile = sim.projectiles()[0]
	var ability := sim._ability_of(pid)
	ability.invuln_ticks = 30
	ability.cooldown_ticks = 100
	# Reset the Eel (nobody within its 12-tile range of the encounter).
	player.x = e.x + 40.0
	player.y = e.y
	sim.step()
	assert_false(e.aggro)
	assert_eq(_bullets_of(sim, "eel_wake").size(), 0, "the encounter's own bullets are gone")
	assert_true(sim.projectiles().has(shot), "the player's shot is untouched")
	assert_false(shot.consumed)
	assert_eq(ability.invuln_ticks, 29, "player ability state just keeps counting")
	assert_eq(ability.cooldown_ticks, 99)
	assert_eq(_bullets_of(sim, "crab_clack").size(), crab_bullets, "other enemies' bullets are untouched")


func test_eel_stops_dashing_on_the_reset_tick() -> void:
	var sim := _open_world_sim("lumen_eel", 30.0, 30.0, 35.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	_step_eel_into_its_wake(sim, e, 1)
	var before := Vector2(e.x, e.y)
	_hold_player(sim, e.x + 40.0, e.y)
	sim.step()
	assert_false(e.aggro)
	var moved: float = before.distance_to(Vector2(e.x, e.y))
	# A dash tick moves 0.55 tiles; the walk home is at most 5.5 t/s = 0.275.
	assert_lte(moved, 5.5 * SimConstants.TICK_DT + 1e-6, "no dash movement on the reset tick")
	assert_almost_eq(e.seq_dash_dx, 0.0, 1e-9)
	assert_almost_eq(e.seq_dash_dy, 0.0, 1e-9)


func test_telegraph_is_cancelled_and_restarts_from_the_first_step() -> void:
	var sim := _open_world_sim("lumen_eel", 30.0, 30.0, 35.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	_step_to_aggro(sim, e)
	for _i in range(60):
		_hold_player(sim, e.x + 5.0, e.y)
		sim.step()
		if e.seq_index == 1 and e.seq_age >= 4:
			break
	assert_eq(e.seq_index, 1, "inside the telegraph")
	_drop_aggro(sim, e)
	assert_eq(e.seq_index, 0)
	assert_eq(e.seq_age, 0)
	# Re-aggro: the sequence starts over, so the telegraph takes its full 10 ticks again.
	var guard := 0
	while not e.aggro and guard < 10:
		_hold_player(sim, e.x + 5.0, e.y)
		sim.step()
		guard += 1
	assert_true(e.aggro)
	# The aggro tick itself already ran the first telegraph tick.
	var telegraph_ticks := 1 if e.seq_index == 1 else 0
	for _i in range(30):
		_hold_player(sim, e.x + 5.0, e.y)
		sim.step()
		if e.seq_index == 1:
			telegraph_ticks += 1
		elif telegraph_ticks > 0:
			break
	assert_eq(telegraph_ticks, 10, "a full telegraph after the reset, not the remainder of the old one")


func test_pending_walls_and_cell_telegraphs_are_cancelled_by_the_reset() -> void:
	var sim := _open_world_sim("lumen_eel", 30.0, 30.0, 35.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	_step_to_aggro(sim, e)
	sim._fire_pattern(e, _catalog().pattern("regent_walls"), sim.tick(), 0.0, 0)
	sim._fire_pattern(e, _catalog().pattern("regent_tide"), sim.tick(), 0.0, 0)
	assert_eq(sim.live_pending_walls().size(), 1)
	assert_gt(sim.snapshot().hazards.size(), 0)
	_drop_aggro(sim, e)
	assert_eq(sim.live_pending_walls().size(), 0)
	assert_eq(sim.snapshot().hazards.size(), 0)


func test_leash_reset_clears_the_wake_too() -> void:
	var sim := _open_world_sim("lumen_eel", 30.0, 30.0, 35.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	_step_eel_into_its_wake(sim, e, 2)
	# Pulled past the 16-tile leash with a player still inside the 12-tile de-aggro range.
	e.x = e.home_x + 17.0
	e.y = e.home_y
	_hold_player(sim, e.x + 5.0, e.y)
	sim.step()
	assert_false(e.aggro, "leashed")
	assert_eq(sim._pattern_jobs.size(), 0)
	assert_eq(_bullets_of(sim, "eel_wake").size(), 0)
	assert_eq(e.seq_index, 0)


## First fire after aggro, in ticks counted from the tick aggro started.
func _crab_first_fire_offset(sim: LocalSim, e: EnemyState) -> int:
	var t0: int = -1
	for _i in range(10):
		_hold_player(sim, e.x + 6.0, e.y)
		sim.step()
		if e.aggro:
			t0 = sim.tick() - 1
			break
	assert_gte(t0, 0)
	for _i in range(100):
		_hold_player(sim, e.x + 6.0, e.y)
		sim.step()
		if _bullets_of(sim, "crab_clack").size() > 0:
			return sim.tick() - 1 - t0
	return -1


func test_timer_pattern_waits_a_full_interval_after_reaggro() -> void:
	var sim := _open_world_sim("gearclaw_crab", 30.0, 30.0, 36.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	var interval: int = e.def.fire_interval_ticks
	var first: int = _crab_first_fire_offset(sim, e)
	assert_gte(first, interval - 1, "the first aggro waits an interval")
	assert_lte(first, interval + 1)
	_drop_aggro(sim, e)
	for _i in range(5):
		_hold_player(sim, e.x + 40.0, e.y)
		sim.step()
	var again: int = _crab_first_fire_offset(sim, e)
	assert_eq(again, first, "after re-aggro the timer waits the same full interval, with no instant fire")
