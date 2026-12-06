extends GutTest
## Wilds enemies, second batch (content-v0.1 §2.2, §2.3, §5): Mossback Boar, Reedling
## Slinger, Thornwing Harrier and Mirebell Matron, and the `orbit` and `summon`
## sequence steps they use.

const IDS := ["mossback_boar", "reedling_slinger", "thornwing_harrier", "mirebell_matron"]


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _pid(sim: LocalSim) -> int:
	var ids := sim.player_ids()
	assert_gt(ids.size(), 0)
	return ids[0]


func _arena_def() -> DungeonDef:
	# Test-only 60 x 60 room, not an official pack file.
	return DungeonDef.from_json({
		"id": "wilds_arena",
		"name": "Wilds Arena",
		"base_level": 20,
		"grants_persistent": false,
		"rooms": [
			{"id": "arena", "name": "Arena", "origin": [0.0, 0.0], "size": [60.0, 60.0], "arrival": [30.0, 30.0]},
		],
		"corridors": [],
	})


func _sim_with(enemy_id: String, ex: float, ey: float, px: float, py: float, level: int = 20) -> LocalSim:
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
	sim.spawn_enemy(enemy_id, ex, ey, level)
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


func _hp(id: String, level: int, n: int) -> int:
	var cat := _catalog()
	var d: EnemyDef = cat.enemy(id)
	var kind: String = d.party_scaling if d.party_scaling != "" else "normal"
	return cat.scaling.encounter_hp(d.base_hp, level, n, kind)


## Records each live pattern bullet once, keyed by spawn tick relative to t0 (a tick -> count map).
## Burst children carry no pattern id, so bullets are matched by damage key.
func _spawns_of(sim: LocalSim, damage_key: String, t0: int, seen: Dictionary, ids: Dictionary) -> void:
	for b in sim.snapshot().pattern_bullets:
		if b.damage_key == damage_key and not ids.has(b.id):
			ids[b.id] = true
			seen[b.spawn_tick - t0] = int(seen.get(b.spawn_tick - t0, 0)) + 1


# --- data rows (§2.2 table) --------------------------------------------------------

func test_rows_match_the_design_table() -> void:
	var cat := _catalog()
	# hp, ward, contact, speed, radius, aggro, deaggro, ai, rank
	var want := {
		"mossback_boar": [180, 6, 25, 2.5, 0.55, 8.0, 12.0, "sequence", "normal"],
		"reedling_slinger": [100, 3, 6, 3.0, 0.40, 8.0, 12.0, "sequence", "normal"],
		"thornwing_harrier": [160, 8, 20, 4.0, 0.45, 8.0, 12.0, "sequence", "normal"],
		"mirebell_matron": [1400, 15, 30, 1.5, 0.90, 12.0, 20.0, "sequence", "elite"],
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
		assert_eq(d.rank, w[8], "%s rank" % id)
		assert_almost_eq(d.leash, 16.0, 1e-6, "%s leash" % id)


func test_projectile_damage_matches_the_table() -> void:
	var cat := _catalog()
	assert_eq(cat.enemy("mossback_boar").damage, {"burst": 15.0})
	assert_eq(cat.enemy("reedling_slinger").damage, {"volley": 14.0})
	assert_eq(cat.enemy("thornwing_harrier").damage, {"quill": 16.0})
	assert_eq(cat.enemy("mirebell_matron").damage, {"spiral": 16.0, "fan": 22.0})


func test_hp_at_band_matches_the_table() -> void:
	# "HP at band (lo-hi)" in §2.2.
	assert_eq([_hp("mossback_boar", 6, 1), _hp("mossback_boar", 10, 1)], [225, 261])
	assert_eq([_hp("reedling_slinger", 6, 1), _hp("reedling_slinger", 10, 1)], [125, 145])
	assert_eq([_hp("thornwing_harrier", 16, 1), _hp("thornwing_harrier", 20, 1)], [280, 312])
	assert_eq([_hp("mirebell_matron", 16, 1), _hp("mirebell_matron", 20, 1)], [2450, 2730])


func test_xp_and_glint_at_band_lo_match_the_table() -> void:
	# XP in tenths at the band's lowest level, level-matched player; the elite is x5.
	var sc: SimScaling = _catalog().scaling
	assert_eq(sc.credited_kill_tenths(6, 6, "normal"), 125, "boar, slinger")
	assert_eq(sc.credited_kill_tenths(16, 16, "normal"), 175, "harrier")
	assert_eq(sc.credited_kill_tenths(16, 16, "elite"), 875, "matron")
	# Glint is ceil(m(E)) for every non-boss kill, the elite included.
	assert_eq((sc.m100_of_level(6) + 99) / 100, 2)
	assert_eq((sc.m100_of_level(16) + 99) / 100, 2)


func test_every_row_pattern_resolves_with_its_damage_key() -> void:
	var cat := _catalog()
	for id in IDS:
		var d: EnemyDef = cat.enemy(id)
		assert_gt(d.pattern_ids().size(), 0, id)
		for pid in d.pattern_ids():
			var pat := cat.pattern(pid)
			assert_not_null(pat, "%s -> %s" % [id, pid])
			if pat == null:
				continue
			var keys: Array[String] = [pat.damage_key]
			if pat.child != null:
				keys.append(pat.child.damage_key)
			for key in keys:
				if key != "":
					assert_true(d.damage.has(key), "%s has damage key %s for %s" % [id, key, pid])


# --- patterns (§5 mapping table) -----------------------------------------------------

func test_patterns_match_the_mapping_table() -> void:
	var cat := _catalog()
	var burst := cat.pattern("boar_burst")
	assert_eq(burst.type, "fan")
	assert_eq(burst.count, 3)
	assert_almost_eq(burst.spread_deg, 30.0, 1e-6)
	assert_almost_eq(burst.speed, 7.0, 1e-6)
	assert_almost_eq(burst.range_tiles, 7.0, 1e-6)
	assert_eq(burst.size, "M")
	assert_eq(burst.trigger, "ai_step")

	var volley := cat.pattern("reed_volley")
	assert_eq(volley.type, "burst")
	assert_eq(volley.repeats, 3)
	assert_eq(volley.interval_ticks, 3)
	assert_true(volley.reaim)
	assert_eq(volley.child.type, "fan")
	assert_eq(volley.child.count, 1)
	assert_almost_eq(volley.child.speed, 9.0, 1e-6)
	assert_almost_eq(volley.child.range_tiles, 9.0, 1e-6)
	assert_eq(volley.child.size, "S")

	var quills := cat.pattern("harrier_quills")
	assert_eq(quills.type, "line_drop")
	assert_eq(quills.emits, 6)
	assert_eq(quills.emit_interval_ticks, 2)
	assert_eq(quills.angles_rel_heading, [90.0, -90.0] as Array[float])
	assert_almost_eq(quills.speed, 4.0, 1e-6)
	assert_almost_eq(quills.range_tiles, 4.0, 1e-6)
	assert_eq(quills.size, "S")

	var tolling := cat.pattern("matron_tolling")
	assert_eq(tolling.type, "spiral")
	assert_eq(tolling.arms, 3)
	assert_eq(tolling.emit_interval_ticks, 3)
	assert_almost_eq(tolling.rotate_per_emit_deg, 12.0, 1e-6)
	assert_eq(tolling.duration_ticks, 60)
	assert_almost_eq(tolling.speed, 4.5, 1e-6)
	assert_almost_eq(tolling.range_tiles, 9.0, 1e-6)
	assert_eq(tolling.size, "M")

	var peal := cat.pattern("matron_peal")
	assert_eq(peal.type, "burst")
	assert_eq(peal.repeats, 2)
	assert_eq(peal.interval_ticks, 10)
	assert_true(peal.reaim)
	assert_eq(peal.child.type, "fan")
	assert_eq(peal.child.count, 7)
	assert_almost_eq(peal.child.spread_deg, 70.0, 1e-6)
	assert_almost_eq(peal.child.speed, 7.0, 1e-6)
	assert_almost_eq(peal.child.range_tiles, 10.5, 1e-6)
	assert_eq(peal.child.size, "M")


# --- Mossback Boar -------------------------------------------------------------------

func test_boar_charges_then_fires_its_burst_when_the_charge_ends() -> void:
	var sim := _sim_with("mossback_boar", 30.0, 30.0, 36.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	var t0: int = _step_to_aggro(sim, e)
	assert_gte(t0, 0, "wakes with the player 6 tiles away, inside its 5-7 band")
	var start_x: float = e.x
	var x_at: Dictionary = {0: e.x}
	var burst_ids: Dictionary = {}
	var burst_bullets: Array[PatternBullet] = []
	var index_at: Dictionary = {0: e.seq_index}
	for _i in range(100):
		var k: int = sim.tick() - t0
		# The lane locks on tick 12. After that the player steps aside so no bullet is
		# consumed by a hit on the tick it spawns.
		if k <= 12:
			_hold_player(sim, 36.0, 30.0)
		else:
			_hold_player(sim, 36.0, 40.0)
		sim.step()
		var t: int = sim.tick() - 1
		x_at[t - t0] = e.x
		index_at[t - t0] = e.seq_index
		for b in sim.snapshot().pattern_bullets:
			if b.damage_key == "burst" and not burst_ids.has(b.id):
				burst_ids[b.id] = true
				burst_bullets.append(b)
	for k in range(0, 12):
		assert_almost_eq(float(x_at[k]), start_x, 1e-6, "telegraph tick %d (0.6 s)" % k)
	# 16 ticks at 10 tiles / s along the locked +x lane: 8 tiles.
	assert_almost_eq(float(x_at[27]) - start_x, 8.0, 0.02, "dash covers 8 tiles in 0.8 s")
	var ticks: Array = []
	for b in burst_bullets:
		if not ticks.has(b.spawn_tick - t0):
			ticks.append(b.spawn_tick - t0)
	assert_eq(ticks, [28], "one burst, on the tick the charge ends, not at its start")
	var first: Array[PatternBullet] = burst_bullets.filter(func(b): return b.spawn_tick - t0 == 28)
	assert_eq(first.size(), 3, "3 bullets")
	for b in first:
		assert_almost_eq(b.origin_x, start_x + 8.0, 0.02, "from where the charge ended")
		assert_almost_eq(b.speed, 7.0, 1e-6)
	var angles: Array[float] = []
	for b in first:
		angles.append(b.angle_rad)
	angles.sort()
	assert_almost_eq(rad_to_deg(angles[2] - angles[0]), 30.0, 1e-3, "30 degrees total spread")
	# Recovery: 3.0 s (60 ticks) of the wander step, tick 28 to 87.
	assert_eq(index_at[28], 4, "wander step starts with the burst")
	assert_eq(index_at[87], 4, "still wandering at 60 ticks")
	assert_ne(index_at[88], 4, "wander ends after 60 ticks")


# --- Reedling Slinger ----------------------------------------------------------------

func test_slinger_fires_a_three_shot_volley_every_2_2_s_after_its_last_shot() -> void:
	var sim := _sim_with("reedling_slinger", 30.0, 30.0, 35.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	var t0: int = _step_to_aggro(sim, e)
	assert_gte(t0, 0)
	var seen: Dictionary = {}
	var ids: Dictionary = {}
	for _i in range(110):
		_hold_player(sim, e.x + 5.0, e.y)
		sim.step()
		_spawns_of(sim, "volley", t0, seen, ids)
	var keys: Array = seen.keys()
	keys.sort()
	# First volley 44 ticks after aggro, shots 3 ticks apart; the next starts 44 ticks
	# after the last shot (6 ticks in), so volleys are 50 ticks apart.
	assert_eq(keys, [44, 47, 50, 94, 97, 100], "volleys: %s" % str(keys))
	for k in keys:
		assert_eq(seen[k], 1, "one aimed bullet per shot")


func test_slinger_closes_to_six_and_backs_off_under_four() -> void:
	var sim := _sim_with("reedling_slinger", 30.0, 30.0, 37.5, 30.0)
	var e: EnemyState = sim._enemies[0]
	_step_to_aggro(sim, e)
	for _i in range(80):
		_hold_player(sim, 37.5, 30.0)
		sim.step()
	var d: float = Vector2(e.x - 37.5, e.y - 30.0).length()
	assert_lte(d, 6.2, "closes from 7.5 to the 6 tile edge")
	assert_gte(d, 5.5)
	var sim2 := _sim_with("reedling_slinger", 30.0, 30.0, 33.0, 30.0)
	var e2: EnemyState = sim2._enemies[0]
	_step_to_aggro(sim2, e2)
	assert_lt(Vector2(e2.x - 33.0, e2.y - 30.0).length(), 3.5, "starts well inside 4")
	var x0: float = e2.x
	for _i in range(5):
		_hold_player(sim2, 33.0, 30.0)
		sim2.step()
	# 5 ticks at 3.0 tiles / s is 0.75 tiles directly away from the player.
	assert_almost_eq(x0 - e2.x, 0.75, 0.02, "backs off at 3.0 tiles / s")
	for _i in range(60):
		_hold_player(sim2, 33.0, 30.0)
		sim2.step()
	assert_gte(Vector2(e2.x - 33.0, e2.y - 30.0).length(), 3.95, "stops backing off at 4")


# --- Thornwing Harrier ---------------------------------------------------------------

func test_harrier_circles_for_2_5_s_telegraphs_then_dives_through_the_target() -> void:
	var sim := _sim_with("thornwing_harrier", 30.0, 30.0, 36.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	var t0: int = _step_to_aggro(sim, e)
	assert_gte(t0, 0)
	var target := Vector2(36.0, 30.0)
	var a0: float = (Vector2(e.x, e.y) - target).angle()
	var pos_at: Dictionary = {0: Vector2(e.x, e.y)}
	var quill_ticks: Dictionary = {}
	var quills: Array[PatternBullet] = []
	for _i in range(90):
		var k: int = sim.tick() - t0
		if k <= 60:
			_hold_player(sim, target.x, target.y)
		else:
			# The lane locked on tick 60; step aside so quills are not consumed on spawn.
			_hold_player(sim, 44.0, 30.0)
		sim.step()
		var t: int = sim.tick() - 1
		pos_at[t - t0] = Vector2(e.x, e.y)
		for b in sim.snapshot().pattern_bullets:
			if b.pattern_id == "harrier_quills" and not quills.has(b):
				quills.append(b)
				quill_ticks[b.spawn_tick - t0] = true
	# Orbit: 50 ticks at 4 tiles / s around the target at ~6 tiles.
	for k in range(1, 50):
		var r: float = (pos_at[k] - target).length()
		assert_gte(r, 5.4, "orbit radius at tick %d" % k)
		assert_lte(r, 6.6, "orbit radius at tick %d" % k)
	var swept: float = absf(rad_to_deg(angle_difference(a0, (pos_at[49] - target).angle())))
	# 4.0 tiles/s at radius 6 is about 38°/s, so about 95° over the 2.5 s orbit.
	assert_gte(swept, 80.0)
	assert_lte(swept, 110.0)
	# Telegraph: 10 ticks without moving.
	for k in range(51, 60):
		assert_almost_eq((pos_at[k] - pos_at[50]).length(), 0.0, 1e-6, "telegraph tick %d (0.5 s)" % k)
	# Dive: 12 ticks at 12 tiles / s (7.2 tiles) along the lane to the target's position.
	var lane_start: Vector2 = pos_at[59]
	assert_almost_eq((pos_at[71] - lane_start).length(), 7.2, 0.05, "7.2 tiles in 0.6 s")
	var closest: float = 1000.0
	for k in range(60, 72):
		closest = minf(closest, (pos_at[k] - target).length())
	assert_lte(closest, 0.2, "the dive passes through the target's position")
	# Quills: 6 drops every 2 ticks from the dive start, 2 bullets each at +/-90 degrees.
	var keys: Array = quill_ticks.keys()
	keys.sort()
	assert_eq(keys, [60, 62, 64, 66, 68, 70], "quill drops: %s" % str(keys))
	assert_eq(quills.size(), 12)
	var heading: float = (target - lane_start).angle()
	for b in quills:
		var rel: float = rad_to_deg(angle_difference(heading, b.angle_rad))
		assert_almost_eq(absf(rel), 90.0, 1e-3, "perpendicular to the flight")
	# Then the circle starts again.
	assert_gt((pos_at[89] - pos_at[75]).length(), 0.5, "back to circling after the dive")


func test_harrier_closes_in_to_its_circle_from_afar() -> void:
	var sim := _sim_with("thornwing_harrier", 30.0, 30.0, 37.8, 30.0)
	var e: EnemyState = sim._enemies[0]
	_step_to_aggro(sim, e)
	for _i in range(48):
		_hold_player(sim, 37.8, 30.0)
		sim.step()
	var r: float = Vector2(e.x - 37.8, e.y - 30.0).length()
	assert_gte(r, 5.7, "settles on the 6 tile circle")
	assert_lte(r, 6.3, "settles on the 6 tile circle")


# --- Mirebell Matron -----------------------------------------------------------------

func test_matron_does_not_fire_before_tick_20() -> void:
	# Opening wait 20 (1.0 s) before the first tolling; nothing fires on the aggro tick.
	var sim := _sim_with("mirebell_matron", 30.0, 30.0, 35.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	var t0: int = _step_to_aggro(sim, e)
	assert_gte(t0, 0)
	var seen: Dictionary = {}
	var ids: Dictionary = {}
	for _i in range(19):
		_hold_player(sim, e.x + 5.0, e.y)
		sim.step()
		_spawns_of(sim, "spiral", t0, seen, ids)
		_spawns_of(sim, "fan", t0, seen, ids)
	assert_eq(seen.keys(), [], "no fire during the opening 1.0 s wait")
	# The first tolling emit is on tick 20.
	_hold_player(sim, e.x + 5.0, e.y)
	sim.step()
	_spawns_of(sim, "spiral", t0, seen, ids)
	assert_true(seen.has(20), "first tolling emit is 20 ticks after aggro")
	assert_eq(int(seen[20]), 3)


func test_matron_runs_tolling_peal_pause_on_a_130_tick_loop() -> void:
	var sim := _sim_with("mirebell_matron", 30.0, 30.0, 35.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	var t0: int = _step_to_aggro(sim, e)
	assert_gte(t0, 0)
	var tolling: Dictionary = {}
	var peal: Dictionary = {}
	var tolling_ids: Dictionary = {}
	var peal_ids: Dictionary = {}
	var first_emit: Array[PatternBullet] = []
	for _i in range(221):
		_hold_player(sim, e.x + 5.0, e.y)
		sim.step()
		_spawns_of(sim, "spiral", t0, tolling, tolling_ids)
		_spawns_of(sim, "fan", t0, peal, peal_ids)
		for b in sim.snapshot().pattern_bullets:
			if b.damage_key == "spiral" and b.spawn_tick - t0 == 20 and not first_emit.has(b):
				first_emit.append(b)
	var tk: Array = tolling.keys()
	tk.sort()
	# Opening wait 20, then 3 s spiral (emits every 3 ticks while < 60), then the
	# next cycle 130 ticks later (1.0 s wait + 3.0 s spiral + 1.0 s peal + 1.5 s pause).
	var want_tolling: Array = []
	for cycle in range(3):
		for i in range(20):
			want_tolling.append(20 + cycle * 130 + i * 3)
	want_tolling = want_tolling.filter(func(k): return k <= 221)
	assert_eq(tk, want_tolling)
	assert_false(tk.has(0), "no tolling on the aggro tick")
	for k in tk:
		assert_eq(tolling[k], 3, "3 arms per emit")
	var pk: Array = peal.keys()
	pk.sort()
	assert_eq(pk, [80, 90, 210, 220], "two volleys 0.5 s apart, 60 ticks after each tolling start")
	for k in pk:
		assert_eq(peal[k], 7, "7 bullets per volley")
	assert_eq(first_emit.size(), 3)
	var arm_angles: Array[float] = []
	for b in first_emit:
		arm_angles.append(fposmod(rad_to_deg(b.angle_rad), 360.0))
	arm_angles.sort()
	assert_almost_eq(arm_angles[1] - arm_angles[0], 120.0, 1e-3)
	assert_almost_eq(arm_angles[2] - arm_angles[1], 120.0, 1e-3)


func test_matron_leash_rule_is_no_leash_while_a_player_is_within_20() -> void:
	# Same data as the Seer (§2.3): deaggro_radius 20, no_leash, leash 16. No leash while
	# any eligible player is within 20 tiles; the 16-tile leash applies once none is.
	var def: EnemyDef = _catalog().enemy("mirebell_matron")
	assert_true(def.no_leash)
	assert_almost_eq(def.deaggro_radius, 20.0, 1e-6)
	assert_almost_eq(def.leash, 16.0, 1e-6)
	var sim := _sim_with("mirebell_matron", 20.0, 30.0, 30.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	_step_to_aggro(sim, e)
	# Pull her past 16 tiles from home with the player always 19 tiles away.
	for _i in range(900):
		_hold_player(sim, e.x + 19.0, e.y)
		sim.step()
	assert_true(e.aggro, "still aggroed past the 16-tile leash, player within 20")
	assert_gt(Vector2(e.x - e.home_x, e.y - e.home_y).length(), 16.0)
	_hold_player(sim, e.x + 21.0, e.y)
	sim.step()
	assert_false(e.aggro, "drops when no eligible player is within 20")
	var past: float = Vector2(e.x - e.home_x, e.y - e.home_y).length()
	for _i in range(40):
		_hold_player(sim, e.x + 21.0, e.y)
		sim.step()
	assert_lt(Vector2(e.x - e.home_x, e.y - e.home_y).length(), past, "returns toward home once leashed")


func _living_summons(sim: LocalSim, matron: EnemyState) -> int:
	var n: int = 0
	for other in sim._enemies:
		if other.alive and other.summoner_id == matron.id:
			n += 1
	return n


func test_matron_summons_only_below_half_hp_and_every_second_cycle() -> void:
	var healthy := _sim_with("mirebell_matron", 30.0, 30.0, 35.0, 30.0)
	var h: EnemyState = healthy._enemies[0]
	_step_to_aggro(healthy, h)
	for _i in range(130 * 3):
		_hold_player(healthy, h.x + 5.0, h.y)
		healthy.step()
	assert_eq(_living_summons(healthy, h), 0, "no summon at full HP, three cycles")
	assert_true(h.hp * 2 >= h.max_hp())
	# Just under half from the start: the first cycle calls 3 Burrmites (step reached 100 ticks
	# in), the second does not, the third does again, and so on. The summons are never killed
	# here, so the living count after each 130-tick cycle is 3, 3, 6, 6 (the cap is 6).
	var sim := _sim_with("mirebell_matron", 30.0, 30.0, 35.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	_step_to_aggro(sim, e)
	var counts: Array[int] = []
	for _cycle in range(4):
		for _i in range(130):
			_hold_player(sim, e.x + 5.0, e.y)
			e.hp = int(e.max_hp() / 2) - 1
			sim.step()
		counts.append(_living_summons(sim, e))
	assert_eq(counts, [3, 3, 6, 6], "calls on the 1st and 3rd open cycle: %s" % str(counts))
	# At exactly half HP the gate is closed ("below 50%").
	var edge := _sim_with("mirebell_matron", 30.0, 30.0, 35.0, 30.0)
	var g: EnemyState = edge._enemies[0]
	_step_to_aggro(edge, g)
	for _i in range(130):
		_hold_player(edge, g.x + 5.0, g.y)
		g.hp = g.max_hp() / 2
		edge.step()
	assert_eq(_living_summons(edge, g), 0, "exactly 50% is not below 50%")


func test_matron_summons_are_burrmites_at_her_level_without_loot_and_capped_at_six() -> void:
	var sim := _sim_with("mirebell_matron", 30.0, 30.0, 35.0, 30.0, 18)
	var e: EnemyState = sim._enemies[0]
	_step_to_aggro(sim, e)
	for _i in range(130 * 8):
		_hold_player(sim, e.x + 5.0, e.y)
		e.hp = int(e.max_hp() / 2) - 1
		sim.step()
	assert_eq(_living_summons(sim, e), 6, "cap of 6 alive at once")
	for other in sim._enemies:
		if other.summoner_id != e.id:
			continue
		assert_eq(other.def.id, "burrmite")
		assert_eq(other.content_level, 18, "at her level")
		assert_false(other.drops_loot, "no loot, XP or Glint")
		assert_true(other.summoned)
	# Kill two: the next brood refills only up to the cap.
	var killed: int = 0
	for other in sim._enemies:
		if other.summoner_id == e.id and other.alive and killed < 2:
			other.alive = false
			other.hp = 0
			killed += 1
	assert_eq(_living_summons(sim, e), 4)
	for _i in range(130 * 2):
		_hold_player(sim, e.x + 5.0, e.y)
		e.hp = int(e.max_hp() / 2) - 1
		sim.step()
	assert_eq(_living_summons(sim, e), 6, "refills to the cap, never past it")


func test_summon_resets_with_the_sequence_on_deaggro() -> void:
	var sim := _sim_with("mirebell_matron", 30.0, 30.0, 35.0, 30.0)
	var e: EnemyState = sim._enemies[0]
	_step_to_aggro(sim, e)
	e.seq_summon_seen = 5
	_hold_player(sim, e.x + 40.0, e.y)
	sim.step()
	assert_false(e.aggro)
	assert_eq(e.seq_summon_seen, 0)
	assert_eq(e.seq_index, 0)


func _bring_up_brood(sim: LocalSim, e: EnemyState) -> void:
	_step_to_aggro(sim, e)
	for _i in range(130):
		_hold_player(sim, e.x + 5.0, e.y)
		e.hp = int(e.max_hp() / 2) - 1
		sim.step()
	assert_eq(_living_summons(sim, e), 3, "first open cycle calls 3")


func test_matron_brood_despawn_on_reset_with_no_drops() -> void:
	# grants_persistent so a missed drops_loot=false would credit XP and Glint.
	var cat := _catalog()
	var def := _arena_def()
	def.grants_persistent = true
	var sim := LocalSim.new(SimConfig.new(), 35.0, 30.0, cat)
	sim.set_lobby_settings(LobbySettings.new())
	var p := sim.get_player(_pid(sim))
	sim.configure_dungeon(def, 42, 100, 20, 18, _pid(sim), 18, true)
	p.hp = 1000000
	p.level = 18
	p.x = 35.0
	p.y = 30.0
	p.prev_x = p.x
	p.prev_y = p.y
	var xp0: int = p.xp_tenths
	var glint0: int = p.pending_glint
	sim.spawn_enemy("mirebell_matron", 30.0, 30.0, 18)
	var e: EnemyState = sim._enemies[0]
	_bring_up_brood(sim, e)
	var brood: Array[EnemyState] = []
	for other in sim._enemies:
		if other.summoner_id == e.id:
			brood.append(other)
			assert_false(other.drops_loot)
	assert_eq(brood.size(), 3)
	_hold_player(sim, e.x + 40.0, e.y)
	sim.step()
	assert_false(e.aggro, "de-aggro resets the encounter")
	assert_eq(_living_summons(sim, e), 0, "brood despawn on the reset tick")
	for other in brood:
		assert_false(other.alive)
		assert_eq(other.hp, 0)
		assert_false(other.drops_loot, "despawned brood drop nothing")
	assert_eq(p.xp_tenths, xp0, "no XP from a despawn")
	assert_eq(p.pending_glint, glint0, "no Glint from a despawn")


func test_matron_brood_despawn_on_her_death_with_no_drops() -> void:
	var cat := _catalog()
	var def := _arena_def()
	def.grants_persistent = true
	var sim := LocalSim.new(SimConfig.new(), 35.0, 30.0, cat)
	sim.set_lobby_settings(LobbySettings.new())
	var p := sim.get_player(_pid(sim))
	sim.configure_dungeon(def, 42, 100, 20, 18, _pid(sim), 18, true)
	p.hp = 1000000
	p.level = 18
	p.x = 35.0
	p.y = 30.0
	p.prev_x = p.x
	p.prev_y = p.y
	var xp0: int = p.xp_tenths
	var glint0: int = p.pending_glint
	sim.spawn_enemy("mirebell_matron", 30.0, 30.0, 18)
	var e: EnemyState = sim._enemies[0]
	_bring_up_brood(sim, e)
	var brood: Array[EnemyState] = []
	for other in sim._enemies:
		if other.summoner_id == e.id:
			brood.append(other)
	_hold_player(sim, e.x + 5.0, e.y)
	sim._kill_enemy(e, sim.tick())
	assert_false(e.alive)
	assert_eq(_living_summons(sim, e), 0, "brood despawn on her death tick")
	for other in brood:
		assert_false(other.alive)
		assert_false(other.drops_loot, "despawned brood drop nothing")
	# The Matron herself is an elite kill (x5 XP, Glint); the brood add none.
	assert_eq(p.xp_tenths - xp0, cat.scaling.credited_kill_tenths(18, 18, "elite"), "her own kill still credits, brood add none")
	assert_eq(p.pending_glint - glint0, cat.loot.glint_for_kill(18, "elite", cat.scaling))
