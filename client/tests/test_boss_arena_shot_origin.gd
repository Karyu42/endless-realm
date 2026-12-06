extends GutTest
## Design rule: before the arena seal, the boss takes no damage from a shot whose
## shooter was outside the arena on the fire tick (doorway tiles count as
## outside). That shot neither damages the boss nor starts the seal.


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _sanctum(def: DungeonDef) -> Dictionary:
	for room in def.rooms:
		if String(room.get("id", "")) == "warden_sanctum":
			return room
	return {}


## West of the sanctum door, in the doorway corridor (outside the arena).
func _doorway(def: DungeonDef) -> Vector2:
	return Vector2(float(_sanctum(def)["origin"][0]) - 0.5, 6.0)


## A tile inside the arena bounds, on the door-lane row.
func _inside(def: DungeonDef) -> Vector2:
	return Vector2(float(_sanctum(def)["origin"][0]) + 3.0, 6.0)


func _place(sim: LocalSim, id: int, at: Vector2) -> void:
	var p := sim.get_player(id)
	p.x = at.x
	p.y = at.y
	p.prev_x = p.x
	p.prev_y = p.y
	p.hp = 999999


## One player in the sanctum so the Warden spawns, then the Warden is parked
## 4 tiles east of `shooter_at`, inside the arena and in shot range.
func _setup(shooter_at: Callable) -> Dictionary:
	var catalog := _catalog()
	var def := catalog.dungeon("hollowmere_vault")
	var sim := LocalSim.new(SimConfig.new(), 6.0, 6.0, catalog)
	sim.set_lobby_settings(LobbySettings.new())
	var pid: int = sim.player_ids()[0]
	sim.configure_dungeon(def, 42, 100, 1, 1, pid, 1, def.grants_persistent)
	_place(sim, pid, _inside(def))
	sim.step()
	var boss: EnemyState = null
	for e in sim._enemies:
		if e.is_boss():
			boss = e
	assert_not_null(boss)
	var at: Vector2 = shooter_at.call(def)
	_place(sim, pid, at)
	_park(boss, Vector2(float(_sanctum(def)["origin"][0]) + 3.0, 6.0) + Vector2(2.0, 0.0))
	boss.invulnerable = false
	return {"sim": sim, "pid": pid, "boss": boss, "def": def}


func _park(boss: EnemyState, at: Vector2) -> void:
	boss.x = at.x
	boss.y = at.y
	boss.prev_x = at.x
	boss.prev_y = at.y


## A second player who stays inside the arena, clear of the shot lane, so the
## seal is not lifted for an empty arena.
func _add_keeper(sim: LocalSim, def: DungeonDef) -> int:
	var id: int = sim.alloc_player_id()
	var at := _inside(def) + Vector2(0.0, 3.0)
	assert_true(sim.add_player(id, {"x": at.x, "y": at.y}))
	sim.step()
	assert_not_null(sim.get_player(id))
	sim.get_player(id).hp = 999999
	return id


func _fire(sim: LocalSim, pid: int, seq: int, held: bool) -> void:
	sim.apply_input(pid, InputIntent.from_raw(seq, 0.0, 0.0, 0.0, held))


func _hold_and_step(ctx: Dictionary, ticks: int, start_seq: int = 1) -> void:
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	var pos := Vector2(boss.x, boss.y)
	for i in range(ticks):
		_fire(sim, ctx["pid"], start_seq + i, true)
		_park(boss, pos)
		sim.step()


func test_a_doorway_shot_before_the_seal_deals_no_damage_and_starts_no_seal() -> void:
	var ctx := _setup(func(def): return _doorway(def))
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	# A keeper inside the arena stops the empty-arena reset from hiding a hit.
	_add_keeper(sim, ctx["def"])
	var start_hp: int = boss.hp
	assert_false(sim._is_outside_boss_arena(_inside(ctx["def"]).x, 6.0))
	assert_true(sim._is_outside_boss_arena(_doorway(ctx["def"]).x, 6.0), "the doorway is outside the arena")
	_hold_and_step(ctx, 24)
	var fired := 0
	for shot in sim._projectiles:
		fired += 1
	assert_eq(boss.hp, start_hp, "no damage from a doorway shot")
	assert_false(sim.arena_sealed(), "no seal")
	assert_eq(boss.seal_tick, -1)
	assert_true(boss.damaged_by.is_empty(), "no damage credit")
	assert_true(sim._boss_damage_by.is_empty())
	var flagged := 0
	for e in sim._projectiles:
		if e.fired_from_outside_arena:
			flagged += 1
	assert_eq(flagged, fired, "every shot in flight was recorded as fired from outside")
	assert_gt(fired, 0, "shots were in flight")


## The last doorway tile: its far edge touches the arena's west bound.
func _doorway_edge(def: DungeonDef) -> Vector2:
	return Vector2(float(_sanctum(def)["origin"][0]) - 0.01, 6.0)


func test_a_shooter_on_the_last_doorway_tile_whose_shot_flies_inside_deals_no_damage() -> void:
	# The rule is measured from the shooter's position on the fire tick, not from where
	# the shot is when it connects: this shot is inside the arena after its first tick.
	var ctx := _setup(func(def): return _doorway_edge(def))
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	var def: DungeonDef = ctx["def"]
	_add_keeper(sim, def)
	var start_hp: int = boss.hp
	assert_true(sim._is_outside_boss_arena(_doorway_edge(def).x, 6.0), "the shooter's tile is outside")
	_fire(sim, ctx["pid"], 1, true)
	sim.step()
	_fire(sim, ctx["pid"], 2, false)
	assert_gt(sim._projectiles.size(), 0)
	var pos := Vector2(boss.x, boss.y)
	var flew_inside := false
	for i in range(12):
		_park(boss, pos)
		sim.step()
		for shot in sim._projectiles:
			var travelled: float = shot.speed * float(sim.tick() - shot.spawn_tick) * SimConstants.TICK_DT
			var x: float = shot.origin_x + shot.dir_x * travelled
			var y: float = shot.origin_y + shot.dir_y * travelled
			if not sim._is_outside_boss_arena(x, y):
				flew_inside = true
	assert_true(flew_inside, "the shot was inside the arena while in flight")
	assert_eq(boss.hp, start_hp, "no damage")
	assert_false(sim.arena_sealed(), "no seal")
	assert_eq(boss.seal_tick, -1)
	assert_true(boss.damaged_by.is_empty())
	# One tick later the same shooter stands inside and fires: that shot counts.
	_place(sim, ctx["pid"], _doorway_edge(def) + Vector2(0.02, 0.0))
	assert_false(sim._is_outside_boss_arena(_doorway_edge(def).x + 0.02, 6.0))
	_hold_and_step(ctx, 12, 10)
	assert_lt(boss.hp, boss.scaled_max_hp, "a shot fired from just inside damages the boss")
	assert_true(boss.damaged_by.has(ctx["pid"]))
	assert_true(sim.arena_sealed())


func test_an_inside_shot_damages_the_boss_and_seals() -> void:
	var ctx := _setup(func(def): return _inside(def))
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	var start_hp: int = boss.hp
	_hold_and_step(ctx, 24)
	assert_lt(boss.hp, start_hp, "an inside shot damages the boss")
	assert_true(sim.arena_sealed(), "an inside shot starts the seal")
	assert_gte(boss.seal_tick, 0)
	assert_true(boss.damaged_by.has(ctx["pid"]))
	for shot in sim._projectiles:
		assert_false(shot.fired_from_outside_arena)


func test_the_shooter_position_is_recorded_when_the_shot_is_fired() -> void:
	# Fired from inside, then the shooter steps out before the hit lands: the
	# shot still counts. Fired from outside, then the shooter steps in: it does not.
	var ctx := _setup(func(def): return _inside(def))
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	var def: DungeonDef = ctx["def"]
	_add_keeper(sim, def)
	var hp0: int = boss.hp
	_fire(sim, ctx["pid"], 1, true)
	sim.step() # fires on this tick from inside
	_fire(sim, ctx["pid"], 2, false)
	assert_gt(sim._projectiles.size(), 0)
	_place(sim, ctx["pid"], _doorway(def))
	var pos := Vector2(boss.x, boss.y)
	for _i in range(12):
		_park(boss, pos)
		sim.step()
	assert_lt(boss.hp, hp0, "a shot fired from inside still lands after the shooter leaves")
	assert_true(sim.arena_sealed())

	var ctx2 := _setup(func(d): return _doorway(d))
	var sim2: LocalSim = ctx2["sim"]
	var boss2: EnemyState = ctx2["boss"]
	_add_keeper(sim2, ctx2["def"])
	_fire(sim2, ctx2["pid"], 1, true)
	sim2.step() # fires on this tick from the doorway
	_fire(sim2, ctx2["pid"], 2, false)
	_place(sim2, ctx2["pid"], _inside(ctx2["def"]) + Vector2(-1.0, 0.0))
	var pos2 := Vector2(boss2.x, boss2.y)
	for _i in range(12):
		_park(boss2, pos2)
		sim2.step()
	assert_eq(boss2.hp, boss2.scaled_max_hp, "a shot fired from the doorway stays harmless after the shooter steps in")
	assert_true(boss2.damaged_by.is_empty())
	assert_false(sim2.arena_sealed())


func test_after_the_seal_shots_from_either_side_behave_as_before() -> void:
	var ctx := _setup(func(def): return _inside(def))
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	var pid: int = ctx["pid"]
	_hold_and_step(ctx, 12)
	assert_true(sim.arena_sealed())
	_fire(sim, pid, 100, false)
	# A second player fires from the doorway after the seal. Nothing changes:
	# the shot damages the boss like any other and is credited to the shooter.
	var second: int = sim.alloc_player_id()
	var at: Vector2 = _doorway(ctx["def"])
	assert_true(sim.add_player(second, {"x": at.x, "y": at.y}))
	sim.step()
	assert_not_null(sim.get_player(second))
	_place(sim, second, at)
	var hp: int = boss.hp
	var pos := Vector2(boss.x, boss.y)
	for i in range(24):
		_fire(sim, second, i + 1, true)
		_park(boss, pos)
		sim.step()
	assert_true(sim.arena_sealed(), "the seal stays on")
	assert_lt(boss.hp, hp, "post-seal doorway shots are unchanged")
	assert_gt(int(sim._boss_damage_by.get(second, 0)), 0, "the doorway shooter is credited")


func test_a_direct_hurt_from_outside_the_arena_does_not_seal() -> void:
	# The test-helper path follows the same pre-seal rule as a projectile:
	# a shooter outside the arena (doorway tiles included) neither damages
	# the boss nor starts the seal, so an empty arena cannot seal-and-lift
	# in the same tick.
	var ctx := _setup(func(def): return _doorway(def))
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	# No keeper: the arena is empty, so a seal would lift on the next step.
	var start_hp: int = boss.hp
	assert_true(sim._is_outside_boss_arena(_doorway(ctx["def"]).x, 6.0))
	sim.hurt_enemy(boss.id, 50, ctx["pid"])
	assert_eq(boss.hp, start_hp, "no damage from a direct hurt outside the arena")
	assert_false(sim.arena_sealed(), "no seal")
	assert_eq(boss.seal_tick, -1)
	assert_true(boss.damaged_by.is_empty())
	sim.step()
	assert_eq(boss.hp, start_hp)
	assert_false(sim.arena_sealed())
	assert_eq(boss.seal_tick, -1)
	assert_lt(sim._boss_untouched_until, 0, "the empty-arena lift did not run")
	# The same helper from just inside still damages and seals.
	_add_keeper(sim, ctx["def"])
	_place(sim, ctx["pid"], _inside(ctx["def"]))
	sim.hurt_enemy(boss.id, 50, ctx["pid"])
	assert_lt(boss.hp, start_hp)
	assert_true(sim.arena_sealed())
	assert_gte(boss.seal_tick, 0)
	assert_true(boss.damaged_by.has(ctx["pid"]))

