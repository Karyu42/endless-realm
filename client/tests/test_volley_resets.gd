extends GutTest
## Per-pattern volley counters go back to 0 on a pack reset (de-aggro or
## leash), on a boss's abandoned-fight reset and on a phase change, so the
## next ring starts at its first angle again (GD ruling on #155).


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _pid(sim: LocalSim) -> int:
	return sim.player_ids()[0]


func _hold(sim: LocalSim, x: float, y: float) -> void:
	var p := sim.get_player(_pid(sim))
	p.hp = 1000000
	p.x = x
	p.y = y
	p.prev_x = x
	p.prev_y = y


## Ring and fan shots (bullet index 0 of each volley) from `source_id` that
## appeared on the step that just ran, as {pattern_id, angle}.
func _new_volleys(sim: LocalSim, source_id: int, fired_tick: int) -> Array:
	var out: Array = []
	for b in sim.snapshot().pattern_bullets:
		if b.source_id == source_id and b.spawn_tick == fired_tick and b.index == 0:
			out.append({"pattern_id": b.pattern_id, "angle": b.angle_rad})
	return out


func _angle_diff(a: float, b: float) -> float:
	return absf(wrapf(a - b, -PI, PI))


# --- Sentinel: pack reset ------------------------------------------------------------------

## A wilds Sentinel with the player 8 tiles away, stepped until `count`
## volleys have fired. Returns {sim, e, volleys}.
func _sentinel_after(count: int) -> Dictionary:
	var sim := LocalSim.new(SimConfig.new(), 20.0, 20.0, _catalog())
	sim.set_lobby_settings(LobbySettings.new())
	var eid: int = sim.spawn_enemy("gloomlantern_sentinel", 28.0, 20.0, 1)
	var e: EnemyState = sim.get_enemy(eid)
	var volleys: Array = []
	var guard := 0
	while volleys.size() < count and guard < 800:
		_hold(sim, e.x - 8.0, e.y)
		var t: int = sim.tick()
		sim.step()
		volleys.append_array(_new_volleys(sim, eid, t))
		guard += 1
	assert_eq(volleys.size(), count)
	return {"sim": sim, "e": e, "volleys": volleys}


## Steps (holding the player near) until `count` more volleys have fired.
func _more_volleys(sim: LocalSim, e: EnemyState, count: int) -> Array:
	var volleys: Array = []
	var guard := 0
	while volleys.size() < count and guard < 800:
		_hold(sim, e.x - 8.0, e.y)
		var t: int = sim.tick()
		sim.step()
		volleys.append_array(_new_volleys(sim, e.id, t))
		guard += 1
	return volleys


func test_sentinel_rotation_runs_before_the_reset() -> void:
	# The control: without a reset the rings turn 0, 15, 30 degrees, fan between.
	var ctx := _sentinel_after(5)
	var v: Array = ctx["volleys"]
	assert_eq(String(v[0]["pattern_id"]), "lantern_ring")
	assert_eq(String(v[1]["pattern_id"]), "lantern_fan")
	assert_eq(String(v[2]["pattern_id"]), "lantern_ring")
	assert_eq(String(v[4]["pattern_id"]), "lantern_ring")
	assert_almost_eq(_angle_diff(float(v[0]["angle"]), 0.0), 0.0, 1e-9)
	assert_almost_eq(_angle_diff(float(v[2]["angle"]), deg_to_rad(15.0)), 0.0, 1e-9)
	assert_almost_eq(_angle_diff(float(v[4]["angle"]), deg_to_rad(30.0)), 0.0, 1e-9)


func test_after_a_deaggro_the_sentinels_next_ring_is_at_zero_degrees() -> void:
	# Three volleys (ring, fan, ring) leave the fire cycle odd and two rings
	# counted, so a counter that survived would give a fan, or a ring at 30.
	var ctx := _sentinel_after(3)
	var sim: LocalSim = ctx["sim"]
	var e: EnemyState = ctx["e"]
	assert_eq(int(e.pattern_volleys.get("lantern_ring", 0)), 2)
	assert_eq(e.fire_cycle, 3)
	_hold(sim, e.x + 40.0, e.y)
	sim.step()
	assert_false(e.aggro)
	assert_true(e.pattern_volleys.is_empty(), "every per-pattern counter is back to 0")
	assert_eq(e.fire_cycle, 0)
	assert_eq(e.volley_index, 0)
	var v := _more_volleys(sim, e, 3)
	assert_eq(String(v[0]["pattern_id"]), "lantern_ring", "the first volley after re-aggro is a ring")
	assert_almost_eq(_angle_diff(float(v[0]["angle"]), 0.0), 0.0, 1e-9, "at 0 degrees")
	assert_eq(String(v[1]["pattern_id"]), "lantern_fan")
	assert_almost_eq(_angle_diff(float(v[2]["angle"]), deg_to_rad(15.0)), 0.0, 1e-9, "then 15 again")


func test_after_a_leash_the_sentinels_next_ring_is_at_zero_degrees() -> void:
	var ctx := _sentinel_after(3)
	var sim: LocalSim = ctx["sim"]
	var e: EnemyState = ctx["e"]
	# Dragged past the 16-tile leash with the player still inside de-aggro range.
	e.x = e.home_x + 17.0
	e.y = e.home_y
	_hold(sim, e.x - 8.0, e.y)
	sim.step()
	assert_false(e.aggro, "leashed")
	assert_true(e.pattern_volleys.is_empty())
	assert_eq(e.fire_cycle, 0)
	# Back home, the next fight starts over.
	e.x = e.home_x
	e.y = e.home_y
	var v := _more_volleys(sim, e, 1)
	assert_eq(String(v[0]["pattern_id"]), "lantern_ring")
	assert_almost_eq(_angle_diff(float(v[0]["angle"]), 0.0), 0.0, 1e-9)


func test_a_sequence_enemys_volley_counter_restarts_too() -> void:
	# The Eel and Seer fire through the sequence step, which counts in volley_index.
	var sim := LocalSim.new(SimConfig.new(), 30.0, 30.0, _catalog())
	sim.set_lobby_settings(LobbySettings.new())
	var eid: int = sim.spawn_enemy("glasswater_seer", 36.0, 30.0, 20)
	var e: EnemyState = sim.get_enemy(eid)
	var guard := 0
	while e.volley_index < 2 and guard < 600:
		_hold(sim, e.x - 6.0, e.y)
		sim.step()
		guard += 1
	assert_gte(e.volley_index, 2)
	_hold(sim, e.x + 60.0, e.y)
	sim.step()
	assert_false(e.aggro)
	assert_eq(e.volley_index, 0)


# --- Warden: boss reset and phase change -----------------------------------------------------

func _room(def: DungeonDef, id: String) -> Dictionary:
	for room in def.rooms:
		if String(room.get("id", "")) == id:
			return room
	return {}


func _vault(cat: DataCatalog) -> Dictionary:
	var def := cat.dungeon("hollowmere_vault")
	var sim := LocalSim.new(SimConfig.new(), 6.0, 6.0, cat)
	sim.set_lobby_settings(LobbySettings.new())
	var pid: int = sim.player_ids()[0]
	sim.configure_dungeon(def, 42, 100, 1, 1, pid, 1, def.grants_persistent)
	var room := _room(def, "warden_sanctum")
	var o: Array = room["origin"]
	var s: Array = room["size"]
	var stand := Vector2(float(o[0]) + float(s[0]) * 0.5 - 6.0, 6.0)
	_hold(sim, stand.x, stand.y)
	sim.step()
	var boss: EnemyState = null
	for e in sim._enemies:
		if e.is_boss():
			boss = e
	assert_not_null(boss)
	return {"sim": sim, "pid": pid, "boss": boss, "stand": stand}


## Steps until `count` rings of `pattern_id` have appeared after `after_tick`;
## returns their first-bullet angles.
func _rings(ctx: Dictionary, pattern_id: String, count: int, after_tick: int) -> Array:
	var sim: LocalSim = ctx["sim"]
	var stand: Vector2 = ctx["stand"]
	var seen: Dictionary = {}
	var angles: Array = []
	var guard := 0
	while angles.size() < count and guard < 900:
		_hold(sim, stand.x, stand.y)
		sim.step()
		for b in sim.snapshot().pattern_bullets:
			if b.pattern_id == pattern_id and b.index == 0 and b.spawn_tick > after_tick and not seen.has(b.spawn_tick):
				seen[b.spawn_tick] = true
				angles.append(b.angle_rad)
		guard += 1
	return angles


func test_a_boss_reset_restarts_the_wickring_at_its_first_angle() -> void:
	var ctx := _vault(_catalog())
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	# The fight has started (first damage seals the arena): only then is a wipe an abandoned fight.
	sim.hurt_enemy(boss.id, 1, ctx["pid"])
	var before := _rings(ctx, "warden_wickring", 4, -1)
	assert_eq(before.size(), 4)
	assert_almost_eq(_angle_diff(float(before[3]), deg_to_rad(33.75)), 0.0, 1e-6, "four rings in: 3 steps of 11.25")
	assert_gt(int(boss.pattern_volleys.get("warden_wickring", 0)), 0)
	# An abandoned fight: the only player dies.
	var wipe_tick: int = sim.tick()
	sim.get_player(ctx["pid"]).hp = 0
	sim.step()
	assert_eq(boss.phase_id(), "p1")
	# The first ring of the restarted P1 can come on the reset step itself.
	var after := _rings(ctx, "warden_wickring", 2, wipe_tick - 1)
	assert_eq(after.size(), 2)
	assert_almost_eq(_angle_diff(float(after[0]), float(before[0])), 0.0, 1e-6, "the first ring is at the first angle again")
	assert_almost_eq(_angle_diff(float(after[1]), deg_to_rad(11.25)), 0.0, 1e-6)


func test_a_boss_reset_clears_every_counter_not_only_the_current_phases() -> void:
	var ctx := _vault(_catalog())
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	sim.hurt_enemy(boss.id, 1, ctx["pid"])
	boss.pattern_volleys["warden_gapring"] = 5
	boss.pattern_volleys["warden_spiral"] = 3
	sim.get_player(ctx["pid"]).hp = 0
	sim.step()
	assert_false(boss.pattern_volleys.has("warden_gapring"))
	assert_false(boss.pattern_volleys.has("warden_spiral"))


func test_a_phase_change_restarts_a_pattern_the_new_phase_reuses() -> void:
	# warden_wickring runs in P1; here P2 reuses it. Entering P2 starts its
	# counter at 0 again, so the first P2 ring is back at the first angle.
	var cat := _catalog()
	var warden := cat.enemy("tallow_warden")
	var p2: Dictionary = warden.phases[2]
	(p2["loops"] as Array).append({"pattern": "warden_wickring", "every_ticks": 32, "offset_ticks": 0})
	var ctx := _vault(cat)
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	var p1 := _rings(ctx, "warden_wickring", 4, -1)
	assert_almost_eq(_angle_diff(float(p1[3]), deg_to_rad(33.75)), 0.0, 1e-6)
	var drip_before: int = int(boss.pattern_volleys.get("warden_drip", 0))
	assert_gt(drip_before, 0)
	sim.hurt_enemy(boss.id, boss.hp - 3630, ctx["pid"])
	assert_eq(boss.phase_id(), "t1")
	assert_eq(int(boss.pattern_volleys.get("warden_wickring", 0)), 4, "Melt runs no loops, so P1's count is still there")
	var guard := 0
	while boss.phase_id() != "p2" and guard < 100:
		_hold(sim, ctx["stand"].x, ctx["stand"].y)
		sim.step()
		guard += 1
	assert_eq(boss.phase_id(), "p2")
	assert_false(boss.pattern_volleys.has("warden_wickring"), "reset for the pattern the phase runs")
	assert_eq(int(boss.pattern_volleys.get("warden_drip", 0)), drip_before, "a pattern P2 does not run is left alone")
	var p2_rings := _rings(ctx, "warden_wickring", 2, sim.tick() - 1)
	assert_almost_eq(_angle_diff(float(p2_rings[0]), 0.0), 0.0, 1e-6, "first P2 ring at the first angle")
	assert_almost_eq(_angle_diff(float(p2_rings[1]), deg_to_rad(11.25)), 0.0, 1e-6)
