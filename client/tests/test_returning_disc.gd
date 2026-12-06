extends GutTest
## classes-2.md §3.1 (C2-G2): the returning_disc weapon (Spindle Quoit) in
## LocalSim, with the §5 cadence goldens and the §10 quoit goldens.

var _catalog: DataCatalog


func before_all() -> void:
	_catalog = DataCatalog.load_default()


func _sim(class_id: String = "spindlewright", x: float = 0.0, y: float = 0.0, cfg: SimConfig = null) -> LocalSim:
	var sim := LocalSim.new(cfg if cfg != null else SimConfig.new(), x, y, _catalog)
	sim.set_player_class(class_id)
	sim.apply_class_motion()
	return sim


func _intent(seq: int, fire: bool, aim: float = 0.0, mx: float = 0.0) -> InputIntent:
	return InputIntent.from_raw(seq, mx, 0.0, aim, fire, false, 0, 0, false)


func _issue_through(sim: LocalSim, id: int) -> void:
	while sim._next_id <= id:
		sim.alloc_player_id()


func _discs(sim: LocalSim) -> Array[SimDisc]:
	var out: Array[SimDisc] = []
	for s in sim.projectiles():
		if s is SimDisc:
			out.append(s as SimDisc)
	return out


## Throw one disc on tick 0 and release. Returns after that first step.
func _throw_once(sim: LocalSim, aim: float = 0.0) -> void:
	sim.apply_input(1, _intent(1, true, aim))
	sim.step()
	sim.apply_input(1, _intent(2, false, aim))


func _dummy(hp: int = 100000, radius: float = 0.35) -> EnemyDef:
	var def := EnemyDef.new()
	def.aggro_radius = 0.0
	def.leash = 16.0
	def.move_speed = 0.0
	def.wander_speed = 0.0
	def.hover_radius = 3.0
	def.strafe_switch_ticks = 40
	def.fire_interval_ticks = 100000
	def.pattern_id = ""
	def.base_hp = hp
	def.radius = radius
	return def


func _hp_of(sim: LocalSim, enemy_id: int) -> int:
	for e in sim.snapshot().enemies:
		if e.id == enemy_id:
			return e.hp
	return -1


# --- data -------------------------------------------------------------------

func test_the_quoit_row_loads_and_is_valid() -> void:
	var w: WeaponDef = _catalog.weapon("spindle_quoit")
	assert_not_null(w)
	assert_eq(w.type, "returning_disc")
	assert_eq(w.class_id, "spindlewright")
	assert_eq(w.base_damage, 22)
	assert_eq(w.speed, 12.0)
	assert_eq(w.out_range, 6.0)
	assert_eq(w.size, "M")
	assert_eq(w.return_catch_radius, 0.5)
	assert_eq(w.max_life_ticks, 40)
	assert_eq(w.problems().size(), 0)
	var s: WeaponDef = _catalog.weapon("cinder_scythe")
	assert_not_null(s)
	assert_eq(s.type, "arc_sweep")
	assert_eq(s.radius, 2.6)
	assert_eq(s.arc_deg, 100.0)
	assert_true(s.line_of_sight)
	assert_eq(s.problems().size(), 0)


func test_a_weapon_row_missing_its_fields_is_reported() -> void:
	var bad := WeaponDef.from_json({"id": "q", "type": "returning_disc", "base_damage": 22})
	assert_eq(bad.problems().size(), 1)
	var unknown := WeaponDef.from_json({"id": "z", "type": "boomerang", "base_damage": 5})
	assert_eq(unknown.problems().size(), 1)
	var hits := WeaponDef.from_json({
		"id": "q", "type": "returning_disc", "base_damage": 22, "speed": 12.0, "out_range": 6.0,
		"return_catch_radius": 0.5, "max_life_ticks": 40, "max_hits_per_leg": 2,
	})
	assert_eq(hits.problems().size(), 1)


# --- cadence goldens (§5) ---------------------------------------------------

func _throw_ticks(sim: LocalSim, ticks: int) -> Array:
	var out: Array = []
	var seen: Dictionary = {}
	sim.apply_input(1, _intent(1, true))
	for i in range(ticks):
		sim.step()
		for d in _discs(sim):
			if not seen.has(d.id):
				seen[d.id] = true
				out.append(d.spawn_tick)
	return out


func test_cadence_golden_at_tempo_2_0() -> void:
	assert_eq(_throw_ticks(_sim(), 75), [0, 10, 20, 30, 40, 50, 60, 70])


func test_cadence_golden_at_plus_ten_percent_tempo() -> void:
	var cfg := SimConfig.new()
	cfg.tempo_bonus = 0.1
	assert_eq(_throw_ticks(_sim("spindlewright", 0.0, 0.0, cfg), 70), [0, 10, 19, 28, 37, 46, 55, 64])


# --- flight goldens (§3.1, §10) ----------------------------------------------

func test_outbound_leg_is_ten_ticks_and_turns_at_six_tiles() -> void:
	var sim := _sim()
	_throw_once(sim)
	var d: SimDisc = _discs(sim)[0]
	assert_eq(d.x, 0.0, "on the throw tick the disc is at the thrower")
	for elapsed in range(1, 11):
		sim.step()
		assert_almost_eq(d.x, 0.6 * elapsed, 1e-9, "elapsed %d" % elapsed)
		assert_eq(d.leg, SimDisc.LEG_OUT if elapsed < 10 else SimDisc.LEG_BACK, "leg at %d" % elapsed)
	assert_almost_eq(d.x, 6.0, 1e-9)
	sim.step()
	assert_almost_eq(d.x, 5.4, 1e-9, "the return starts the tick after the turn")


func test_a_stationary_thrower_catches_it_on_tick_20() -> void:
	var sim := _sim()
	_throw_once(sim)
	for elapsed in range(1, 20):
		sim.step()
		assert_eq(_discs(sim).size(), 1, "still in flight after elapsed %d" % elapsed)
	sim.step()
	assert_eq(_discs(sim).size(), 0, "caught on elapsed 20")


func test_a_disc_is_never_alive_past_tick_40() -> void:
	var sim := _sim()
	_issue_through(sim, 1)
	_throw_once(sim)
	for elapsed in range(1, 11):
		sim.step()
	# Keep the thrower out of reach so only the life cap can end it.
	for elapsed in range(11, 40):
		sim.place_player(1, 1000.0, 0.0)
		sim.step()
		assert_eq(_discs(sim).size(), 1, "alive at elapsed %d" % elapsed)
	sim.place_player(1, 1000.0, 0.0)
	sim.step()
	assert_eq(_discs(sim).size(), 0, "removed at elapsed 40")


func test_the_return_is_re_aimed_at_the_thrower_every_tick() -> void:
	var sim := _sim()
	_issue_through(sim, 1)
	_throw_once(sim)
	for elapsed in range(1, 11):
		sim.step()
	var d: SimDisc = _discs(sim)[0]
	sim.place_player(1, 0.0, 6.0)
	sim.step()
	assert_almost_eq(d.x, 6.0 - 0.6 / sqrt(2.0), 1e-6)
	assert_almost_eq(d.y, 0.6 / sqrt(2.0), 1e-6)
	sim.place_player(1, 0.0, -6.0)
	sim.step()
	assert_lt(d.y, 0.6 / sqrt(2.0), "turned toward the new position")


func test_a_wall_turns_the_disc_early() -> void:
	var sim := _sim("spindlewright", 0.5, 0.5)
	sim.set_blocking_tile(3, 0)
	_throw_once(sim)
	var d: SimDisc = _discs(sim)[0]
	var max_x: float = 0.0
	for elapsed in range(1, 9):
		sim.step()
		max_x = maxf(max_x, d.x)
		assert_eq(_discs(sim).size(), 1, "in flight at elapsed %d" % elapsed)
	assert_lt(max_x, 3.0, "never inside the wall tile")
	assert_gt(max_x, 2.9)
	sim.step()
	assert_eq(_discs(sim).size(), 0, "caught on elapsed 9, earlier than 20")


# --- hits (§3.1) ------------------------------------------------------------

func test_it_pierces_and_hits_each_enemy_once_per_leg() -> void:
	var sim := _sim()
	var ids: Array[int] = []
	for x in [2.0, 4.0, 6.0]:
		ids.append(sim.spawn_enemy_from_def(_dummy(), x, 0.0))
	var before: Array[int] = []
	for id in ids:
		before.append(_hp_of(sim, id))
	_throw_once(sim)
	for elapsed in range(1, 11):
		sim.step()
	for i in range(3):
		assert_eq(before[i] - _hp_of(sim, ids[i]), 22, "enemy %d hit once on the way out" % i)
	for elapsed in range(11, 21):
		sim.step()
	for i in range(3):
		assert_eq(before[i] - _hp_of(sim, ids[i]), 44, "enemy %d hit once on the way back, 2 hits per throw" % i)
	for elapsed in range(0, 40):
		sim.step()
	for i in range(3):
		assert_eq(before[i] - _hp_of(sim, ids[i]), 44, "a caught disc does no more damage")


func test_hit_damage_is_base_times_g_of_tier_zero() -> void:
	var sim := _sim()
	var id: int = sim.spawn_enemy_from_def(_dummy(), 3.0, 0.0)
	var before: int = _hp_of(sim, id)
	_throw_once(sim)
	for elapsed in range(1, 6):
		sim.step()
	assert_eq(before - _hp_of(sim, id), 22)


func test_hit_radius_is_the_size_m_radius() -> void:
	# disc 0.25 + enemy 0.35 = 0.60.
	var sim := _sim()
	var near: int = sim.spawn_enemy_from_def(_dummy(), 3.0, 0.59)
	var far: int = sim.spawn_enemy_from_def(_dummy(), 3.0, 0.61)
	var near_before: int = _hp_of(sim, near)
	var far_before: int = _hp_of(sim, far)
	_throw_once(sim)
	for elapsed in range(1, 8):
		sim.step()
	assert_eq(near_before - _hp_of(sim, near), 22)
	assert_eq(far_before - _hp_of(sim, far), 0)


func test_a_throw_can_hit_an_enemy_on_the_throwers_own_tile() -> void:
	var sim := _sim()
	var id: int = sim.spawn_enemy_from_def(_dummy(), 0.2, 0.0)
	var before: int = _hp_of(sim, id)
	_throw_once(sim)
	assert_eq(before - _hp_of(sim, id), 22, "hit on the throw tick")


# --- lifecycle (§3.1) -------------------------------------------------------

func test_the_disc_is_removed_when_its_thrower_leaves() -> void:
	var sim := _sim()
	_issue_through(sim, 2)
	sim.add_player(2, {"class_id": "spindlewright", "x": 0.0, "y": 5.0})
	sim.step()
	sim.apply_input(2, _intent(1, true))
	sim.step()
	assert_eq(_discs(sim).size(), 1)
	sim.remove_player(2)
	sim.step()
	assert_eq(_discs(sim).size(), 0)


func test_the_disc_is_removed_when_its_thrower_dies() -> void:
	var sim := _sim()
	_throw_once(sim)
	sim.step()
	assert_eq(_discs(sim).size(), 1)
	sim._players[1].hp = 0
	sim.step()
	assert_eq(_discs(sim).size(), 0)


func test_at_most_five_discs_are_live_at_plus_ten_percent_tempo() -> void:
	var cfg := SimConfig.new()
	cfg.tempo_bonus = 0.1
	var sim := _sim("spindlewright", 0.0, 0.0, cfg)
	# Run away from the throws so the discs stay out as long as they can.
	sim.apply_input(1, _intent(1, true, PI, 1.0))
	var most: int = 0
	for i in range(300):
		sim.step()
		most = maxi(most, _discs(sim).size())
	assert_lte(most, 5)
	assert_gte(most, 3)


func test_a_disc_survives_a_wilds_pack_reset() -> void:
	# GD ruling for #155: player-owned effects are not touched by a pack reset.
	var sim := _sim("spindlewright", 5.0, 0.0)
	_issue_through(sim, 1)
	var def := _dummy(60)
	def.aggro_radius = 8.0
	var eid: int = sim.spawn_enemy_from_def(def, 0.0, 0.0)
	sim.step()
	assert_eq(sim.enemy_target_id(eid), 1, "aggroed")
	sim.apply_input(1, _intent(1, true, PI))
	sim.step()
	sim.apply_input(1, _intent(2, false, PI))
	assert_eq(_discs(sim).size(), 1)
	sim.place_player(1, 30.0, 0.0)
	sim.step()
	assert_eq(sim.enemy_target_id(eid), 0, "the pack reset fired")
	assert_eq(_discs(sim).size(), 1, "the disc is still in flight")


# --- the other classes keep their code paths ------------------------------------

func test_other_classes_still_fire_the_generic_shot() -> void:
	for class_id in ["thornguard", "kilnsworn"]:
		var sim := _sim(class_id)
		sim.apply_input(1, _intent(1, true))
		sim.step()
		assert_eq(sim.projectile_count(), 1, class_id)
		assert_false(sim.projectiles()[0] is SimDisc, class_id)


# --- pre-seal boss rule (#163) ------------------------------------------------

func _sanctum_origin_x(def: DungeonDef) -> float:
	for room in def.rooms:
		if String(room.get("id", "")) == "warden_sanctum":
			return float(room["origin"][0])
	return -1.0


## A spindlewright thrower at `shooter_x`, the Warden parked at `boss_x`, on
## the door-lane row. A keeper stays inside the arena so it is not lifted empty.
func _arena_ctx(shooter_x: float, boss_x: float) -> Dictionary:
	var def := _catalog.dungeon("hollowmere_vault")
	var ox: float = _sanctum_origin_x(def)
	var sim := LocalSim.new(SimConfig.new(), 6.0, 6.0, _catalog)
	sim.set_lobby_settings(LobbySettings.new())
	var pid: int = sim.player_ids()[0]
	sim.configure_dungeon(def, 42, 100, 1, 1, pid, 1, def.grants_persistent)
	sim.set_player_class_for(pid, "spindlewright")
	sim.apply_class_motion()
	var p := sim.get_player(pid)
	p.x = ox + 3.0
	p.y = 6.0
	sim.step()
	var boss: EnemyState = null
	for e in sim._enemies:
		if e.is_boss():
			boss = e
	var keeper: int = sim.alloc_player_id()
	sim.add_player(keeper, {"x": ox + 3.0, "y": 9.0})
	sim.step()
	sim.get_player(keeper).hp = 999999
	p.x = shooter_x
	p.prev_x = shooter_x
	p.y = 6.0
	p.prev_y = 6.0
	p.hp = 999999
	boss.x = boss_x
	boss.y = 6.0
	boss.prev_x = boss_x
	boss.prev_y = 6.0
	boss.invulnerable = false
	return {"sim": sim, "pid": pid, "boss": boss, "boss_x": boss_x}


func _throw_at_boss(ctx: Dictionary, ticks: int) -> float:
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	var reach: float = -1000.0
	sim.apply_input(ctx["pid"], _intent(1, true))
	for i in range(ticks):
		boss.x = float(ctx["boss_x"])
		boss.prev_x = boss.x
		sim.step()
		for d in _discs(sim):
			reach = maxf(reach, d.x)
	return reach


func test_a_disc_thrown_from_the_doorway_before_the_seal_does_not_hurt_the_boss() -> void:
	var def := _catalog.dungeon("hollowmere_vault")
	var ox: float = _sanctum_origin_x(def)
	# The boss overlaps the disc on the throw tick, so the rule is the only thing
	# that can stop the hit (the closed sanctum door would turn the disc around).
	var ctx := _arena_ctx(ox - 0.5, ox + 0.5)
	var boss: EnemyState = ctx["boss"]
	var sim: LocalSim = ctx["sim"]
	var start_hp: int = boss.hp
	_throw_at_boss(ctx, 3)
	assert_eq(boss.hp, start_hp, "no damage")
	assert_eq(boss.seal_tick, -1, "no seal")
	assert_false(sim.arena_sealed())
	assert_true(boss.damaged_by.is_empty())
	var discs := _discs(sim)
	assert_gt(discs.size(), 0)
	for d in discs:
		assert_true(d.fired_from_outside_arena)
	# Control: the same disc without the flag hurts the boss.
	for d in discs:
		d.fired_from_outside_arena = false
	boss.x = discs[0].x
	boss.prev_x = boss.x
	sim.step()
	assert_lt(boss.hp, start_hp)


func test_a_disc_thrown_from_inside_the_arena_hurts_the_boss_and_seals() -> void:
	var def := _catalog.dungeon("hollowmere_vault")
	var ox: float = _sanctum_origin_x(def)
	var ctx := _arena_ctx(ox + 3.0, ox + 5.0)
	var boss: EnemyState = ctx["boss"]
	var start_hp: int = boss.hp
	_throw_at_boss(ctx, 6)
	assert_lt(boss.hp, start_hp)
	assert_gte(boss.seal_tick, 0)
