extends GutTest
## classes-2.md §4.2 (C2-G5): the slow_pool ability (Slagpool) and the enemy
## speed multiplier, with the §10 golden values for the walking cases.

var _catalog: DataCatalog


func before_all() -> void:
	_catalog = DataCatalog.load_default()
	# The classes stay disabled until G6; this catalog enables them for the sim.
	for id in ["spindlewright", "kilnsworn"]:
		_catalog.class_def(id).enabled = true


func _sim(x: float = 0.5, y: float = 0.5) -> LocalSim:
	var sim := LocalSim.new(SimConfig.new(), x, y, _catalog)
	sim.set_player_class("kilnsworn")
	return sim


func _cast(sim: LocalSim, seq: int, aim: float = 0.0, id: int = 1) -> void:
	sim.apply_input(id, InputIntent.from_raw(seq, 0.0, 0.0, aim, false, false, 0, 0, true))


## A walking enemy def; `rank` is "normal", "elite" or "boss".
func _walker(speed: float, rank: String = "normal") -> EnemyDef:
	var def := EnemyDef.new()
	def.rank = rank
	def.aggro_radius = 40.0
	def.deaggro_radius = 60.0
	def.leash = 100.0
	def.move_speed = speed
	def.wander_speed = 0.0
	def.hover_radius = 0.0
	def.strafe_switch_ticks = 40
	def.fire_interval_ticks = 100000
	def.pattern_id = ""
	def.base_hp = 100000
	def.radius = 0.35
	return def


func _speed_of(sim: LocalSim, eid: int, ticks: int) -> float:
	var e: EnemyState = sim.get_enemy(eid)
	var x0: float = e.x
	var y0: float = e.y
	for i in range(ticks):
		sim.step()
	return Vector2(e.x - x0, e.y - y0).length() / (float(ticks) * SimConstants.TICK_DT)


func _pool(sim: LocalSim) -> SlagPool:
	var pools := sim.slag_pools()
	return pools[0] if not pools.is_empty() else null


func test_the_ability_row_is_the_spec() -> void:
	var a: AbilityDef = _catalog.ability("slagpool")
	assert_eq(a.focus_cost, 35)
	assert_eq(a.cooldown_ticks, 140, "slag.cooldown_max")
	assert_eq(a.pool_range_tiles, 6.0)
	assert_eq(a.pool_radius_tiles, 2.5)
	assert_eq(a.duration_ticks, 80)
	assert_eq(a.slow_mult_normal, 0.5)
	assert_eq(a.slow_mult_elite, 0.75)


# --- placement ---------------------------------------------------------------

func test_the_pool_is_placed_six_tiles_along_the_aim_on_open_ground() -> void:
	var sim := _sim()
	_cast(sim, 1)
	sim.step()
	var pool := _pool(sim)
	assert_not_null(pool)
	assert_almost_eq(pool.x, 6.5, 1e-9)
	assert_almost_eq(pool.y, 0.5, 1e-9)
	assert_eq(pool.radius, 2.5)
	assert_eq(pool.cast_tick, 0)


func test_the_pool_follows_the_aim() -> void:
	var sim := _sim()
	_cast(sim, 1, PI / 2.0)
	sim.step()
	var pool := _pool(sim)
	assert_almost_eq(pool.x, 0.5, 1e-9)
	assert_almost_eq(pool.y, 6.5, 1e-9)


func test_a_wall_shortens_the_placement_to_the_free_distance() -> void:
	var sim := _sim()
	sim.set_blocking_tile(3, 0)
	_cast(sim, 1)
	sim.step()
	var pool := _pool(sim)
	assert_gt(pool.x, 2.9)
	assert_lt(pool.x, 3.0, "stops at the wall, not inside it")


func test_a_wall_behind_six_tiles_does_not_shorten_it() -> void:
	var sim := _sim()
	sim.set_blocking_tile(8, 0)
	_cast(sim, 1)
	sim.step()
	assert_almost_eq(_pool(sim).x, 6.5, 1e-9)


# --- the slow ----------------------------------------------------------------

func test_the_pool_is_active_on_the_next_eighty_ticks() -> void:
	var sim := _sim()
	var eid: int = sim.spawn_enemy_from_def(_walker(2.5), 6.5, 0.5)
	var e: EnemyState = sim.get_enemy(eid)
	_cast(sim, 1)
	sim.step()
	assert_eq(sim._enemy_speed_mult(e, 0), 1.0, "not on the cast tick")
	assert_eq(sim._enemy_speed_mult(e, 1), 0.5, "first active tick")
	assert_eq(sim._enemy_speed_mult(e, 80), 0.5, "last active tick")
	assert_eq(sim._enemy_speed_mult(e, 81), 1.0, "over")


func test_the_pool_ends_after_eighty_ticks() -> void:
	var sim := _sim()
	_cast(sim, 1)
	sim.step()
	for i in range(79):
		sim.step()
	assert_not_null(_pool(sim), "still there after tick 79")
	sim.step()
	assert_null(_pool(sim), "gone after tick 80")


func test_walk_speed_goldens_boar_and_matron() -> void:
	# A Mossback Boar walks at 2.5 and a Mirebell Matron (elite) at 1.5.
	var sim := _sim()
	var boar: int = sim.spawn_enemy_from_def(_walker(2.5), 8.0, 0.5)
	var matron: int = sim.spawn_enemy_from_def(_walker(1.5, "elite"), 6.5, 1.5)
	_cast(sim, 1)
	sim.step()
	assert_almost_eq(_speed_of(sim, boar, 10), 1.25, 1e-6, "slag.boar_walk")
	assert_almost_eq(_speed_of(sim, matron, 10), 1.125, 1e-6, "slag.matron_walk")


func test_the_same_enemy_walks_at_full_speed_without_a_pool() -> void:
	var sim := _sim()
	var boar: int = sim.spawn_enemy_from_def(_walker(2.5), 8.0, 0.5)
	assert_almost_eq(_speed_of(sim, boar, 10), 2.5, 1e-6)


func test_a_boss_is_not_slowed_and_a_boss_add_is() -> void:
	var sim := _sim()
	var warden: EnemyDef = _catalog.enemy("tallow_warden")
	var boss_id: int = sim.spawn_enemy_from_def(warden, 6.5, 0.5)
	var add_id: int = sim.spawn_enemy_from_def(_walker(2.5), 6.5, 0.5)
	_cast(sim, 1)
	sim.step()
	assert_eq(sim._enemy_speed_mult(sim.get_enemy(boss_id), 1), 1.0, "slag.warden_walk_P1 stays 1.5")
	assert_eq(sim._enemy_speed_mult(sim.get_enemy(add_id), 1), 0.5, "adds are normal enemies")


func test_an_enemy_outside_the_radius_is_not_slowed_and_the_edge_is_inclusive() -> void:
	var sim := _sim()
	var inside: int = sim.spawn_enemy_from_def(_walker(2.5), 9.0, 0.5)
	var outside: int = sim.spawn_enemy_from_def(_walker(2.5), 9.01, 0.5)
	_cast(sim, 1)
	sim.step()
	# The cast tick moved both walkers; put them back on the two test points.
	sim.get_enemy(inside).x = 9.0
	sim.get_enemy(outside).x = 9.01
	assert_eq(sim._enemy_speed_mult(sim.get_enemy(inside), 1), 0.5, "2.5 from the center")
	assert_eq(sim._enemy_speed_mult(sim.get_enemy(outside), 1), 1.0, "2.51 from the center")


func test_overlapping_pools_take_the_lowest_multiplier_not_the_product() -> void:
	var sim := _sim()
	var other: int = sim.alloc_player_id()
	sim.add_player(other, {"class_id": "kilnsworn", "x": 0.5, "y": 1.5})
	sim.step()
	var eid: int = sim.spawn_enemy_from_def(_walker(2.5), 6.5, 1.0)
	var elite: int = sim.spawn_enemy_from_def(_walker(2.5, "elite"), 6.5, 1.0)
	var t0: int = sim.tick()
	_cast(sim, 1)
	_cast(sim, 1, 0.0, other)
	sim.step()
	assert_eq(sim.slag_pools().size(), 2)
	assert_eq(sim._enemy_speed_mult(sim.get_enemy(eid), t0 + 1), 0.5)
	assert_eq(sim._enemy_speed_mult(sim.get_enemy(elite), t0 + 1), 0.75)


func test_a_recast_replaces_the_pool_and_spends_focus_again() -> void:
	var sim := _sim()
	_cast(sim, 1)
	sim.step()
	var first := _pool(sim)
	sim._ability_of(1).cooldown_ticks = 0
	var focus_before: float = sim.focus(1)
	_cast(sim, 2, PI / 2.0)
	sim.step()
	assert_eq(sim.slag_pools().size(), 1, "one pool per caster")
	assert_ne(_pool(sim), first)
	assert_almost_eq(_pool(sim).y, 6.5, 1e-9)
	assert_lt(sim.focus(1), focus_before - 30.0, "Focus spent again")


func test_the_slow_does_not_touch_attack_timers() -> void:
	var sim := _sim()
	var eid: int = sim.spawn_enemy_from_def(_walker(2.5), 6.5, 0.5)
	_cast(sim, 1)
	sim.step()
	var e: EnemyState = sim.get_enemy(eid)
	e.fire_cooldown = 50
	for i in range(5):
		sim.step()
	assert_eq(e.fire_cooldown, 45)


# --- removal -------------------------------------------------------------------

func test_the_pool_goes_when_its_caster_dies() -> void:
	var sim := _sim()
	_cast(sim, 1)
	sim.step()
	sim._players[1].hp = 0
	sim.step()
	assert_null(_pool(sim))


func test_the_pool_goes_when_its_caster_leaves() -> void:
	var sim := _sim()
	var other: int = sim.alloc_player_id()
	sim.add_player(other, {"class_id": "kilnsworn", "x": 0.5, "y": 1.5})
	sim.step()
	_cast(sim, 1, 0.0, other)
	sim.step()
	assert_eq(sim.slag_pools().size(), 1)
	sim.remove_player(other)
	sim.step()
	assert_eq(sim.slag_pools().size(), 0)


func test_the_pool_goes_when_the_instance_is_configured_again() -> void:
	var sim := _sim()
	_cast(sim, 1)
	sim.step()
	var def := _catalog.dungeon("hollowmere_vault")
	sim.set_lobby_settings(LobbySettings.new())
	sim.configure_dungeon(def, 42, 100, 1, 1, sim.player_ids()[0], 1, def.grants_persistent)
	assert_null(_pool(sim))


func test_the_pool_goes_when_a_boss_fight_resets() -> void:
	var sim := _sim()
	_cast(sim, 1)
	sim.step()
	sim._reset_abandoned_boss_fight(sim.tick())
	assert_null(_pool(sim))


func test_a_pool_in_a_reset_dungeon_room_goes() -> void:
	var def := _catalog.dungeon("hollowmere_vault")
	var room: Dictionary = def.rooms[0]
	var sim := LocalSim.new(SimConfig.new(), 6.0, 6.0, _catalog)
	sim.set_lobby_settings(LobbySettings.new())
	var pid: int = sim.player_ids()[0]
	sim.configure_dungeon(def, 42, 100, 1, 1, pid, 1, def.grants_persistent)
	sim.set_player_class_for(pid, "kilnsworn")
	var pool := SlagPool.new()
	pool.owner_id = pid
	pool.x = float(room["origin"][0]) + 1.0
	pool.y = float(room["origin"][1]) + 1.0
	pool.radius = 2.5
	pool.duration_ticks = 80
	sim._slag_pools[pid] = pool
	sim._reset_abandoned_room(room)
	assert_null(_pool(sim))


func test_a_pool_survives_a_wilds_pack_reset() -> void:
	# GD ruling for #155: player-owned effects are not touched by a pack reset.
	var sim := _sim()
	var def := _walker(2.5)
	def.aggro_radius = 8.0
	def.deaggro_radius = 12.0
	def.leash = 16.0
	var eid: int = sim.spawn_enemy_from_def(def, 0.0, 0.0)
	_cast(sim, 1)
	sim.step()
	assert_eq(sim.enemy_target_id(eid), 1, "aggroed")
	var pool := _pool(sim)
	assert_not_null(pool)
	var at := Vector2(pool.x, pool.y)
	var cd: int = sim.ability_cooldown_ticks(1)
	var foc: float = sim.focus(1)
	sim.place_player(1, 30.0, 0.0)
	sim.step()
	assert_eq(sim.enemy_target_id(eid), 0, "the pack reset fired")
	assert_eq(sim._slag_pools.size(), 1, "the reset leaves the pools alone")
	var after := _pool(sim)
	assert_not_null(after, "the pool is still there")
	assert_almost_eq(after.x, at.x, 1e-9)
	assert_almost_eq(after.y, at.y, 1e-9)
	assert_gt(sim.ability_cooldown_ticks(1), 100, "cooldown is still running")
	assert_lt(sim.focus(1), 90.0, "Focus stays spent")
	assert_eq(cd, sim.ability_cooldown_ticks(1) + 1)
	assert_true(after.is_active_at(sim.tick()))


# --- cast rules -----------------------------------------------------------------

func test_in_the_hearth_it_spends_focus_and_cooldown_and_places_nothing() -> void:
	var sim := _sim()
	sim.configure_zone(LocalSim.ZONE_HEARTH)
	var before: float = sim.focus(1)
	_cast(sim, 1)
	sim.step()
	assert_null(_pool(sim))
	assert_lt(sim.focus(1), before - 30.0)
	assert_gt(sim._ability_of(1).cooldown_ticks, 100)


func test_a_refused_cast_places_nothing() -> void:
	var sim := _sim()
	sim._ability_of(1).focus = 10.0
	_cast(sim, 1)
	sim.step()
	assert_null(_pool(sim))


func test_a_cast_counts_for_activity_and_not_for_boss_eligibility_rule_b() -> void:
	var sim := _sim()
	var p := sim.get_player(1)
	p.last_activity_tick = -5000
	_cast(sim, 1)
	sim.step()
	assert_eq(p.last_activity_tick, 0)
	assert_eq(sim._ability_of(1).ally_ability_heals, 0)
	assert_true(sim._boss_ally_heals.is_empty())


# --- follow-ups: sidestep, door and seal clips, room-reset containment ----------

func test_a_sidestep_is_slowed() -> void:
	# The movement multiplier also scales a sidestep (classes-2.md §4.2).
	var def := _walker(0.0)
	def.sidestep_tiles = 2.0
	def.sidestep_interval_ticks = 60
	def.sidestep_duration_ticks = 10
	var slowed := _sidestep_distance(def, true)
	var full := _sidestep_distance(def, false)
	assert_almost_eq(full, 2.0, 1e-6, "unslowed sidestep covers sidestep_tiles")
	assert_almost_eq(slowed, 1.0, 1e-6, "a normal enemy's sidestep is halved")


func _sidestep_distance(def: EnemyDef, with_pool: bool) -> float:
	var sim := _sim()
	var eid: int = sim.spawn_enemy_from_def(def, 6.5, 0.5)
	sim.step()
	var e: EnemyState = sim.get_enemy(eid)
	assert_true(e.aggro, "in aggro range of the caster")
	if with_pool:
		_cast(sim, 1)
		sim.step()
		assert_not_null(_pool(sim))
	e.x = 6.5
	e.y = 0.5
	e.sidestep_cooldown = 0
	e.sidestep_left = 0
	var x0: float = e.x
	var y0: float = e.y
	for i in range(def.sidestep_duration_ticks):
		sim.step()
	return Vector2(e.x - x0, e.y - y0).length()


func _sanctum_origin_x(def: DungeonDef) -> float:
	for room in def.rooms:
		if String(room.get("id", "")) == "warden_sanctum":
			return float(room["origin"][0])
	return -1.0


func _vault_pool(open_door: bool, sealed: bool) -> SlagPool:
	# Cast from just outside the sanctum doorway, aimed east, so a 6-tile
	# placement would land inside the arena if nothing clips it.
	var def := _catalog.dungeon("hollowmere_vault")
	var sim := LocalSim.new(SimConfig.new(), 6.0, 6.0, _catalog)
	sim.set_lobby_settings(LobbySettings.new())
	var pid: int = sim.player_ids()[0]
	sim.configure_dungeon(def, 42, 100, 1, 1, pid, 1, def.grants_persistent)
	sim.set_player_class_for(pid, "kilnsworn")
	if open_door:
		for rid in LocalSim._SANCTUM_PREP_ROOMS:
			sim._room_cleared[rid] = true
	var ox: float = _sanctum_origin_x(def)
	var p := sim.get_player(pid)
	p.x = ox - 0.5
	p.prev_x = ox - 0.5
	p.y = 6.0
	p.prev_y = 6.0
	p.aim = 0.0
	p.hp = 999999
	if sealed:
		sim._set_arena_sealed(true)
	var st := sim._ability_of(pid)
	st.focus = 100.0
	st.ability_def = _catalog.ability("slagpool")
	sim._apply_slagpool(pid, st, 0)
	return _pool(sim)


func test_a_closed_sanctum_door_clips_the_pool() -> void:
	var closed := _vault_pool(false, false)
	assert_not_null(closed)
	assert_gt(closed.x, 98.9)
	assert_lt(closed.x, 99.0, "stops at the closed door, not inside the sanctum")
	var opened := _vault_pool(true, false)
	assert_almost_eq(opened.x, 98.5 + 6.0, 1e-6, "control: the door is open")


func test_a_sealed_arena_bound_clips_the_pool() -> void:
	# A sealed arena bound counts as a closed door for the pool's free distance.
	# The door is open so only the sealed bound can be what stops the placement.
	var sealed := _vault_pool(true, true)
	assert_not_null(sealed)
	assert_gt(sealed.x, 98.9)
	assert_lt(sealed.x, 99.0, "stops at the sealed bound, not inside the arena")
	var open := _vault_pool(true, false)
	assert_almost_eq(open.x, 98.5 + 6.0, 1e-6, "control: unsealed")


func test_a_room_reset_leaves_pools_in_other_rooms() -> void:
	var def := _catalog.dungeon("hollowmere_vault")
	var ante: Dictionary = def.rooms[0]
	var other: Dictionary = def.rooms[1]
	var sim := LocalSim.new(SimConfig.new(), 6.0, 6.0, _catalog)
	sim.set_lobby_settings(LobbySettings.new())
	var pid: int = sim.player_ids()[0]
	sim.configure_dungeon(def, 42, 100, 1, 1, pid, 1, def.grants_persistent)
	var other_id: int = sim.alloc_player_id()
	sim.add_player(other_id, {"class_id": "kilnsworn", "x": 6.0, "y": 6.0})
	var in_ante := SlagPool.new()
	in_ante.owner_id = pid
	in_ante.x = float(ante["origin"][0]) + 1.0
	in_ante.y = float(ante["origin"][1]) + 1.0
	in_ante.radius = 2.5
	in_ante.duration_ticks = 80
	var in_other := SlagPool.new()
	in_other.owner_id = other_id
	in_other.x = float(other["origin"][0]) + 1.0
	in_other.y = float(other["origin"][1]) + 1.0
	in_other.radius = 2.5
	in_other.duration_ticks = 80
	sim._slag_pools[pid] = in_ante
	sim._slag_pools[other_id] = in_other
	sim._reset_abandoned_room(ante)
	assert_false(sim._slag_pools.has(pid), "the pool in the reset room goes")
	assert_true(sim._slag_pools.has(other_id), "a pool in another room stays")
	assert_almost_eq(sim._slag_pools[other_id].x, in_other.x, 1e-9)
	assert_almost_eq(sim._slag_pools[other_id].y, in_other.y, 1e-9)

