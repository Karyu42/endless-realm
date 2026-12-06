extends GutTest
## The pre-seal rule for a returning disc (the Spindle Quoit), next to the
## shot rule in test_boss_arena_shot_origin.gd: before the arena seal, the boss
## takes no damage from a disc whose thrower was outside the arena on the throw
## tick (doorway tiles count as outside). That disc neither damages the boss nor
## starts the seal. The sanctum door is open in every case, so the closed door
## cannot be what stops the disc.


func _catalog() -> DataCatalog:
	var cat := DataCatalog.load_default()
	# The class stays disabled until G6; this catalog enables it for the sim.
	cat.class_def("spindlewright").enabled = true
	return cat


func _sanctum(def: DungeonDef) -> Dictionary:
	for room in def.rooms:
		if String(room.get("id", "")) == "warden_sanctum":
			return room
	return {}


func _doorway(def: DungeonDef) -> Vector2:
	return Vector2(float(_sanctum(def)["origin"][0]) - 0.5, 6.0)


func _doorway_edge(def: DungeonDef) -> Vector2:
	return Vector2(float(_sanctum(def)["origin"][0]) - 0.01, 6.0)


func _inside(def: DungeonDef) -> Vector2:
	return Vector2(float(_sanctum(def)["origin"][0]) + 3.0, 6.0)


func _place(sim: LocalSim, id: int, at: Vector2) -> void:
	var p := sim.get_player(id)
	p.x = at.x
	p.y = at.y
	p.prev_x = p.x
	p.prev_y = p.y
	p.hp = 999999


func _park(boss: EnemyState, at: Vector2) -> void:
	boss.x = at.x
	boss.y = at.y
	boss.prev_x = at.x
	boss.prev_y = at.y


## One Spindlewright in the sanctum so the Warden spawns, the sanctum door open,
## the thrower moved to `shooter_at`, and the Warden parked 5 tiles inside the
## arena on the door-lane row, in disc range from the doorway.
func _setup(shooter_at: Callable) -> Dictionary:
	var catalog := _catalog()
	var def := catalog.dungeon("hollowmere_vault")
	var sim := LocalSim.new(SimConfig.new(), 6.0, 6.0, catalog)
	sim.set_lobby_settings(LobbySettings.new())
	var pid: int = sim.player_ids()[0]
	sim.configure_dungeon(def, 42, 100, 1, 1, pid, 1, def.grants_persistent)
	sim.set_player_class_for(pid, "spindlewright")
	sim.apply_class_motion()
	for rid in LocalSim._SANCTUM_PREP_ROOMS:
		sim._room_cleared[rid] = true
	assert_true(sim._sanctum_door_open(), "the door is open")
	_place(sim, pid, _inside(def))
	sim.step()
	var boss: EnemyState = null
	for e in sim._enemies:
		if e.is_boss():
			boss = e
	assert_not_null(boss)
	var at: Vector2 = shooter_at.call(def)
	_place(sim, pid, at)
	_park(boss, _inside(def) + Vector2(2.0, 0.0))
	boss.invulnerable = false
	return {"sim": sim, "pid": pid, "boss": boss, "def": def}


## A second player who stays inside the arena, clear of the lane, so the seal is
## not lifted for an empty arena.
func _add_keeper(sim: LocalSim, def: DungeonDef) -> int:
	var id: int = sim.alloc_player_id()
	var at := _inside(def) + Vector2(0.0, 3.0)
	assert_true(sim.add_player(id, {"x": at.x, "y": at.y}))
	sim.step()
	assert_not_null(sim.get_player(id))
	_place(sim, id, at)
	assert_true(sim._count_living_in_arena() >= 1, "the keeper is inside the arena")
	return id


func _throw(sim: LocalSim, pid: int, seq: int, held: bool) -> void:
	sim.apply_input(pid, InputIntent.from_raw(seq, 0.0, 0.0, 0.0, held))


func _discs(sim: LocalSim) -> Array[SimDisc]:
	var out: Array[SimDisc] = []
	for s in sim.projectiles():
		if s is SimDisc:
			out.append(s as SimDisc)
	return out


func _flush_discs(sim: LocalSim) -> void:
	# Drop in-flight discs now so a later tick cannot credit an earlier throw.
	var kept: Array[SimProjectile] = []
	for s in sim.projectiles():
		if s is SimDisc:
			(s as SimDisc).consumed = true
		else:
			kept.append(s)
	sim._projectiles = kept


## Hold the throw for `ticks` ticks with the boss parked. Returns the farthest
## x any disc reached.
func _hold_and_step(ctx: Dictionary, ticks: int, start_seq: int = 1) -> float:
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	var pos := Vector2(boss.x, boss.y)
	var reach: float = -1000.0
	for i in range(ticks):
		_throw(sim, ctx["pid"], start_seq + i, true)
		_park(boss, pos)
		sim.step()
		for d in _discs(sim):
			reach = maxf(reach, d.x)
	return reach


func test_a_doorway_disc_before_the_seal_deals_no_damage_and_starts_no_seal() -> void:
	var ctx := _setup(func(def): return _doorway(def))
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	var def: DungeonDef = ctx["def"]
	_add_keeper(sim, def)
	var start_hp: int = boss.hp
	assert_true(sim._is_outside_boss_arena(_doorway(def).x, 6.0))
	var reach: float = _hold_and_step(ctx, 30)
	assert_gt(reach, float(_sanctum(def)["origin"][0]) + 4.0, "the discs flew through the boss's position")
	assert_eq(boss.hp, start_hp, "no damage")
	assert_false(sim.arena_sealed(), "no seal")
	assert_eq(boss.seal_tick, -1)
	assert_true(boss.damaged_by.is_empty(), "no damage credit")
	assert_true(sim._boss_damage_by.is_empty())
	assert_gt(_discs(sim).size(), 0)
	for d in _discs(sim):
		assert_true(d.fired_from_outside_arena)


func test_a_disc_from_the_last_doorway_tile_flying_inside_deals_no_damage() -> void:
	# Measured from the thrower's position on the throw tick, not from where the
	# disc is when it connects.
	var ctx := _setup(func(def): return _doorway_edge(def))
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	var def: DungeonDef = ctx["def"]
	_add_keeper(sim, def)
	var start_hp: int = boss.hp
	assert_true(sim._is_outside_boss_arena(_doorway_edge(def).x, 6.0))
	var reach: float = _hold_and_step(ctx, 30)
	assert_gt(reach, float(_sanctum(def)["origin"][0]) + 4.0)
	assert_eq(boss.hp, start_hp)
	assert_false(sim.arena_sealed())
	assert_eq(boss.seal_tick, -1)
	assert_true(boss.damaged_by.is_empty())
	# A throw from just inside counts.
	_place(sim, ctx["pid"], _doorway_edge(def) + Vector2(0.02, 0.0))
	_hold_and_step(ctx, 30, 100)
	assert_lt(boss.hp, boss.scaled_max_hp)
	assert_true(boss.damaged_by.has(ctx["pid"]))
	assert_true(sim.arena_sealed())


func test_an_inside_disc_damages_the_boss_and_seals() -> void:
	var ctx := _setup(func(def): return _inside(def))
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	var start_hp: int = boss.hp
	_hold_and_step(ctx, 30)
	assert_lt(boss.hp, start_hp)
	assert_true(sim.arena_sealed())
	assert_gte(boss.seal_tick, 0)
	assert_true(boss.damaged_by.has(ctx["pid"]))
	for d in _discs(sim):
		assert_false(d.fired_from_outside_arena)


func test_the_thrower_position_is_recorded_on_the_throw_tick() -> void:
	# Thrown from inside, then the thrower steps out: the disc still counts.
	var ctx := _setup(func(def): return _inside(def))
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	var def: DungeonDef = ctx["def"]
	_add_keeper(sim, def)
	var hp0: int = boss.hp
	_throw(sim, ctx["pid"], 1, true)
	sim.step()
	_throw(sim, ctx["pid"], 2, false)
	_place(sim, ctx["pid"], _doorway(def))
	var pos := Vector2(boss.x, boss.y)
	for _i in range(20):
		_park(boss, pos)
		sim.step()
	assert_lt(boss.hp, hp0, "a disc thrown from inside still lands after the thrower leaves")
	assert_true(sim.arena_sealed())

	# Thrown from the doorway, then the thrower steps in: still harmless.
	var ctx2 := _setup(func(d): return _doorway(d))
	var sim2: LocalSim = ctx2["sim"]
	var boss2: EnemyState = ctx2["boss"]
	_add_keeper(sim2, ctx2["def"])
	_throw(sim2, ctx2["pid"], 1, true)
	sim2.step()
	_throw(sim2, ctx2["pid"], 2, false)
	_place(sim2, ctx2["pid"], _inside(ctx2["def"]) + Vector2(-1.0, 0.0))
	var pos2 := Vector2(boss2.x, boss2.y)
	for _i in range(20):
		_park(boss2, pos2)
		sim2.step()
	assert_eq(boss2.hp, boss2.scaled_max_hp, "a disc thrown from the doorway stays harmless")
	assert_true(boss2.damaged_by.is_empty())
	assert_false(sim2.arena_sealed())


func test_after_the_seal_a_doorway_disc_behaves_as_before() -> void:
	# Seal the fight with inside throws, then drop those discs so only the
	# later doorway throws can add damage (the way a post-seal doorway shot does).
	var ctx := _setup(func(def): return _inside(def))
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	var pid: int = ctx["pid"]
	_hold_and_step(ctx, 20)
	assert_true(sim.arena_sealed())
	_throw(sim, pid, 100, false)
	_flush_discs(sim)
	assert_eq(_discs(sim).size(), 0)
	_add_keeper(sim, ctx["def"])
	var before: int = int(sim._boss_damage_by.get(pid, 0))
	var hp: int = boss.hp
	var at: Vector2 = _doorway(ctx["def"])
	_place(sim, pid, at)
	var pos := Vector2(boss.x, boss.y)
	var reach: float = -1000.0
	for i in range(30):
		_throw(sim, pid, 101 + i, true)
		_park(boss, pos)
		sim.step()
		_place(sim, pid, at)
		for d in _discs(sim):
			reach = maxf(reach, d.x)
	assert_true(sim.arena_sealed())
	assert_gt(reach, float(_sanctum(ctx["def"])["origin"][0]) + 4.0, "the doorway disc entered the sealed arena")
	assert_lt(boss.hp, hp, "a post-seal doorway disc damages the boss")
	assert_gt(int(sim._boss_damage_by.get(pid, 0)), before, "the doorway thrower is credited")


func test_a_doorway_disc_before_the_seal_still_hits_an_ordinary_enemy() -> void:
	# The origin skip is the boss only: an ordinary enemy in the same lane is hit.
	var ctx := _setup(func(def): return _doorway(def))
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	var def: DungeonDef = ctx["def"]
	var pid: int = ctx["pid"]
	_add_keeper(sim, def)
	var other_at: Vector2 = _inside(def) + Vector2(1.0, 0.0)
	var eid: int = sim.spawn_enemy("burrmite", other_at.x, other_at.y)
	var other: EnemyState = sim.get_enemy(eid)
	assert_not_null(other)
	assert_false(other.is_boss())
	other.invulnerable = false
	var other_hp: int = other.hp
	var boss_hp: int = boss.hp
	var pos := Vector2(boss.x, boss.y)
	for i in range(30):
		_throw(sim, pid, 1 + i, true)
		_park(boss, pos)
		_park(other, other_at)
		sim.step()
	assert_lt(other.hp, other_hp, "an ordinary enemy is still hit")
	assert_eq(boss.hp, boss_hp, "the boss is still skipped")
	assert_false(sim.arena_sealed())
	assert_eq(boss.seal_tick, -1)


func test_a_doorway_disc_in_flight_still_hits_once_the_arena_is_sealed() -> void:
	# The origin skip applies only while the fight is unsealed. A disc already
	# thrown from the doorway can connect after an ally starts the fight.
	var ctx := _setup(func(def): return _doorway(def))
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	var pid: int = ctx["pid"]
	var keeper: int = _add_keeper(sim, ctx["def"])
	_throw(sim, pid, 1, true)
	sim.step()
	_throw(sim, pid, 2, false)
	var pos := Vector2(boss.x, boss.y)
	for _i in range(3):
		_park(boss, pos)
		sim.step()
	assert_false(sim.arena_sealed())
	assert_eq(boss.hp, boss.scaled_max_hp)
	assert_gt(_discs(sim).size(), 0)
	sim.hurt_enemy(boss.id, 50, keeper)
	assert_true(sim.arena_sealed())
	var hp: int = boss.hp
	for _i in range(20):
		_park(boss, pos)
		sim.step()
		_place(sim, pid, _doorway(ctx["def"]))
	assert_lt(boss.hp, hp, "the pre-seal doorway disc hits after the seal")
	assert_gt(int(sim._boss_damage_by.get(pid, 0)), 0, "the thrower is credited")
