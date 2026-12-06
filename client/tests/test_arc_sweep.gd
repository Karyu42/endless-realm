extends GutTest
## classes-2.md §4.1 (C2-G3): the arc_sweep weapon (Cinder Scythe) in LocalSim,
## with the §5 cadence goldens and the §10 arc hit goldens.

var _catalog: DataCatalog


func before_all() -> void:
	_catalog = DataCatalog.load_default()
	# The classes stay disabled until G6; this catalog enables them for the sim.
	for id in ["spindlewright", "kilnsworn"]:
		_catalog.class_def(id).enabled = true


func _sim(class_id: String = "kilnsworn", x: float = 0.0, y: float = 0.0, cfg: SimConfig = null) -> LocalSim:
	var sim := LocalSim.new(cfg if cfg != null else SimConfig.new(), x, y, _catalog)
	sim.set_player_class(class_id)
	sim.apply_class_motion()
	return sim


func _intent(seq: int, fire: bool, aim: float = 0.0) -> InputIntent:
	return InputIntent.from_raw(seq, 0.0, 0.0, aim, fire, false, 0, 0, false)


func _dummy(radius: float = 0.35, hp: int = 100000) -> EnemyDef:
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


## One swing on tick 0 at `aim`, then release. Returns the hp lost by the enemy.
func _swing_damage(x: float, y: float, aim: float, radius: float = 0.35, walls: Array = []) -> int:
	var sim := _sim()
	for w in walls:
		sim.set_blocking_tile(int(w.x), int(w.y))
	var id: int = sim.spawn_enemy_from_def(_dummy(radius), x, y)
	var before: int = _hp_of(sim, id)
	sim.apply_input(1, _intent(1, true, aim))
	sim.step()
	return before - _hp_of(sim, id)


# --- the pure hit rule (§4.1, §10) ----------------------------------------------

func test_arc_hit_goldens_from_the_doc() -> void:
	# burrmite radius 0.35, warden radius 1.2; aim 0, caster at the origin.
	assert_true(ArcSweep.hits(0, 0, 0.0, 2.6, 100.0, 2.95, 0.0, 0.35), "arc.hit.burrmite.d2.95.a0")
	assert_false(ArcSweep.hits(0, 0, 0.0, 2.6, 100.0, 2.96, 0.0, 0.35), "arc.hit.burrmite.d2.96.a0")
	var a60: float = deg_to_rad(60.0)
	var a61: float = deg_to_rad(61.0)
	assert_true(ArcSweep.hits(0, 0, 0.0, 2.6, 100.0, 2.0 * cos(a60), 2.0 * sin(a60), 0.35), "arc.hit.burrmite.d2.00.a60")
	assert_false(ArcSweep.hits(0, 0, 0.0, 2.6, 100.0, 2.0 * cos(a61), 2.0 * sin(a61), 0.35), "arc.hit.burrmite.d2.00.a61")
	assert_true(ArcSweep.hits(0, 0, 0.0, 2.6, 100.0, 3.80, 0.0, 1.2), "arc.hit.warden.d3.80.a0")
	assert_false(ArcSweep.hits(0, 0, 0.0, 2.6, 100.0, 3.81, 0.0, 1.2), "arc.hit.warden.d3.81.a0")


func test_the_sector_is_plus_or_minus_fifty_degrees_for_a_point_enemy() -> void:
	for sign in [1.0, -1.0]:
		assert_true(ArcSweep.hits(0, 0, 0.0, 2.6, 100.0, 2.0 * cos(deg_to_rad(49.9)), sign * 2.0 * sin(deg_to_rad(49.9)), 0.0))
		assert_false(ArcSweep.hits(0, 0, 0.0, 2.6, 100.0, 2.0 * cos(deg_to_rad(50.1)), sign * 2.0 * sin(deg_to_rad(50.1)), 0.0))


func test_a_big_enemy_widens_the_angle() -> void:
	# Warden (1.2) at d = 3.0: 50 + asin(0.4) = 73.58 degrees.
	assert_true(ArcSweep.hits(0, 0, 0.0, 2.6, 100.0, 3.0 * cos(deg_to_rad(73.0)), 3.0 * sin(deg_to_rad(73.0)), 1.2))
	assert_false(ArcSweep.hits(0, 0, 0.0, 2.6, 100.0, 3.0 * cos(deg_to_rad(74.0)), 3.0 * sin(deg_to_rad(74.0)), 1.2))


func test_distance_zero_is_a_hit_and_behind_is_a_miss() -> void:
	assert_true(ArcSweep.hits(1, 1, 2.0, 2.6, 100.0, 1.0, 1.0, 0.35))
	assert_false(ArcSweep.hits(0, 0, 0.0, 2.6, 100.0, -1.0, 0.0, 0.35))


func test_the_aim_angle_wraps_around_pi() -> void:
	# Aim just past pi and the enemy just before it are 0.2 rad apart.
	assert_true(ArcSweep.hits(0, 0, PI - 0.1, 2.6, 100.0, 2.0 * cos(-PI + 0.1), 2.0 * sin(-PI + 0.1), 0.0))


# --- cadence goldens (§5) -----------------------------------------------------

func _swing_ticks(sim: LocalSim, ticks: int) -> Array:
	var id: int = sim.spawn_enemy_from_def(_dummy(0.35, 1000000), 1.5, 0.0)
	sim.apply_input(1, _intent(1, true))
	var out: Array = []
	var last: int = _hp_of(sim, id)
	for i in range(ticks):
		sim.step()
		var now: int = _hp_of(sim, id)
		if now < last:
			out.append(i)
		last = now
	return out


func test_cadence_golden_at_tempo_3_0() -> void:
	assert_eq(_swing_ticks(_sim(), 61), [0, 7, 14, 20, 27, 34, 40, 47, 54, 60])


func test_cadence_golden_at_plus_ten_percent_tempo() -> void:
	var cfg := SimConfig.new()
	cfg.tempo_bonus = 0.1
	assert_eq(_swing_ticks(_sim("kilnsworn", 0.0, 0.0, cfg), 44), [0, 7, 13, 19, 25, 31, 37, 43])


# --- in the sim ------------------------------------------------------------------

func test_a_swing_deals_the_scythe_damage_and_fires_no_projectile() -> void:
	var sim := _sim()
	var id: int = sim.spawn_enemy_from_def(_dummy(), 2.0, 0.0)
	var before: int = _hp_of(sim, id)
	sim.apply_input(1, _intent(1, true))
	sim.step()
	assert_eq(before - _hp_of(sim, id), 28)
	assert_eq(sim.projectile_count(), 0)


func test_burrmite_goldens_through_the_sim() -> void:
	assert_eq(_swing_damage(2.95, 0.0, 0.0), 28)
	assert_eq(_swing_damage(2.96, 0.0, 0.0), 0)
	assert_eq(_swing_damage(2.0 * cos(deg_to_rad(60.0)), 2.0 * sin(deg_to_rad(60.0)), 0.0), 28)
	assert_eq(_swing_damage(2.0 * cos(deg_to_rad(61.0)), 2.0 * sin(deg_to_rad(61.0)), 0.0), 0)
	assert_eq(_swing_damage(3.80, 0.0, 0.0, 1.2), 28)
	assert_eq(_swing_damage(3.81, 0.0, 0.0, 1.2), 0)


func test_a_swing_follows_the_aim() -> void:
	assert_eq(_swing_damage(0.0, 2.0, PI / 2.0), 28, "aimed down")
	assert_eq(_swing_damage(0.0, 2.0, 0.0), 0, "aimed away")


func test_every_enemy_in_the_sector_is_hit_once_with_no_cap() -> void:
	var sim := _sim()
	var ids: Array[int] = []
	for pos in [Vector2(1.0, 0.0), Vector2(2.0, 0.5), Vector2(2.0, -0.5), Vector2(1.5, 1.0), Vector2(2.4, 0.0)]:
		ids.append(sim.spawn_enemy_from_def(_dummy(), pos.x, pos.y))
	var behind: int = sim.spawn_enemy_from_def(_dummy(), -1.0, 0.0)
	var before: Array[int] = []
	for id in ids:
		before.append(_hp_of(sim, id))
	var behind_before: int = _hp_of(sim, behind)
	sim.apply_input(1, _intent(1, true))
	sim.step()
	for i in range(ids.size()):
		assert_eq(before[i] - _hp_of(sim, ids[i]), 28, "enemy %d" % i)
	assert_eq(behind_before - _hp_of(sim, behind), 0)


func test_a_wall_between_blocks_the_swing() -> void:
	assert_eq(_swing_damage(2.5, 0.5, 0.0, 0.35, [Vector2(1, 0)]), 0, "wall tile 1,0 is on the line")
	assert_eq(_swing_damage(2.5, 0.5, 0.0, 0.35, []), 28, "control: no wall")


func test_a_wall_beside_the_line_does_not_block() -> void:
	assert_eq(_swing_damage(2.5, 0.5, 0.0, 0.35, [Vector2(1, 3)]), 28)


func test_a_wall_behind_the_enemy_does_not_block() -> void:
	assert_eq(_swing_damage(2.0, 0.5, 0.0, 0.35, [Vector2(3, 0)]), 28)


func test_caster_and_enemy_in_the_same_tile_have_a_clear_line() -> void:
	# Caster and enemy in the same tile: nothing between them.
	var sim := _sim("kilnsworn", 0.5, 0.5)
	var id: int = sim.spawn_enemy_from_def(_dummy(), 0.5, 0.5)
	var before: int = _hp_of(sim, id)
	sim.apply_input(1, _intent(1, true))
	sim.step()
	assert_eq(before - _hp_of(sim, id), 28)


func test_an_invulnerable_enemy_takes_nothing() -> void:
	var sim := _sim()
	var id: int = sim.spawn_enemy_from_def(_dummy(), 2.0, 0.0)
	sim._enemy_by_id(id).invulnerable = true
	var before: int = _hp_of(sim, id)
	sim.apply_input(1, _intent(1, true))
	sim.step()
	assert_eq(_hp_of(sim, id), before)


func test_the_other_classes_keep_their_weapon_paths() -> void:
	for class_id in ["thornguard", "gleamwright", "driftrunner", "spindlewright"]:
		var sim := _sim(class_id)
		var id: int = sim.spawn_enemy_from_def(_dummy(), 1.0, 0.0)
		var before: int = _hp_of(sim, id)
		sim.apply_input(1, _intent(1, true))
		sim.step()
		assert_eq(_hp_of(sim, id), before, "%s deals nothing on the fire tick" % class_id)
		assert_eq(sim.projectile_count(), 1, class_id)


# --- pre-seal boss rule (#163) ----------------------------------------------------

func _sanctum_origin_x(def: DungeonDef) -> float:
	for room in def.rooms:
		if String(room.get("id", "")) == "warden_sanctum":
			return float(room["origin"][0])
	return -1.0


func _boss_swing(shooter_x: float, boss_x: float) -> Dictionary:
	var def := _catalog.dungeon("hollowmere_vault")
	var sim := LocalSim.new(SimConfig.new(), 6.0, 6.0, _catalog)
	sim.set_lobby_settings(LobbySettings.new())
	var pid: int = sim.player_ids()[0]
	sim.configure_dungeon(def, 42, 100, 1, 1, pid, 1, def.grants_persistent)
	sim.set_player_class_for(pid, "kilnsworn")
	sim.apply_class_motion()
	var ox: float = _sanctum_origin_x(def)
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
	# Open the sanctum door so line of sight cannot be what stops the doorway swing.
	for rid in LocalSim._SANCTUM_PREP_ROOMS:
		sim._room_cleared[rid] = true
	var start_hp: int = boss.hp
	sim.apply_input(pid, _intent(1, true))
	sim.step()
	return {"sim": sim, "boss": boss, "lost": start_hp - boss.hp}


func test_a_swing_from_the_doorway_before_the_seal_does_not_hurt_the_boss() -> void:
	var ox: float = _sanctum_origin_x(_catalog.dungeon("hollowmere_vault"))
	var r := _boss_swing(ox - 0.5, ox + 2.5)
	assert_eq(r["lost"], 0)
	assert_eq(r["boss"].seal_tick, -1)
	assert_false(r["sim"].arena_sealed())


func test_a_swing_from_inside_the_arena_hurts_the_boss_and_seals() -> void:
	var ox: float = _sanctum_origin_x(_catalog.dungeon("hollowmere_vault"))
	var r := _boss_swing(ox + 3.0, ox + 5.0)
	assert_eq(r["lost"], 28)
	assert_gte(r["boss"].seal_tick, 0)


func test_the_same_swing_from_just_inside_the_arena_does_hurt_the_boss() -> void:
	# Control for the doorway case: same reach, shooter 0.7 tiles further in.
	var ox: float = _sanctum_origin_x(_catalog.dungeon("hollowmere_vault"))
	var r := _boss_swing(ox + 0.2, ox + 2.5)
	assert_eq(r["lost"], 28)


# --- line of sight through a door or sealed bound --------------------------------

func _vault_line_swing(open_door: bool, sealed: bool) -> int:
	# One east-facing swing across the sanctum doorway (caster just outside,
	# a dummy just inside). Reach is 2.6; the gap is 1.0 tile.
	var def := _catalog.dungeon("hollowmere_vault")
	var sim := LocalSim.new(SimConfig.new(), 6.0, 6.0, _catalog)
	sim.set_lobby_settings(LobbySettings.new())
	var pid: int = sim.player_ids()[0]
	sim.configure_dungeon(def, 42, 100, 1, 1, pid, 1, def.grants_persistent)
	sim.set_player_class_for(pid, "kilnsworn")
	sim.apply_class_motion()
	var ox: float = _sanctum_origin_x(def)
	if open_door:
		for rid in LocalSim._SANCTUM_PREP_ROOMS:
			sim._room_cleared[rid] = true
	var p := sim.get_player(pid)
	p.x = ox - 0.5
	p.prev_x = ox - 0.5
	p.y = 6.0
	p.prev_y = 6.0
	p.hp = 999999
	var id: int = sim.spawn_enemy_from_def(_dummy(), ox + 0.5, 6.0)
	if sealed:
		sim._set_arena_sealed(true)
	var before: int = _hp_of(sim, id)
	sim.apply_input(pid, _intent(1, true, 0.0))
	sim.step()
	return before - _hp_of(sim, id)


func test_a_closed_sanctum_door_blocks_the_swing() -> void:
	assert_eq(_vault_line_swing(false, false), 0, "closed door")
	assert_eq(_vault_line_swing(true, false), 28, "control: the door is open")


func test_a_sealed_arena_bound_blocks_the_swing() -> void:
	# The door is open so only the sealed bound can be what stops the line.
	assert_eq(_vault_line_swing(true, true), 0, "sealed")
	assert_eq(_vault_line_swing(true, false), 28, "control: unsealed")

