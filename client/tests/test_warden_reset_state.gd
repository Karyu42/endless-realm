extends GutTest
## What an abandoned Warden fight clears: in-flight bullets and hazards, the
## damage and seal bookkeeping, and the fight trackers (vision §6.1 rule 6a).


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _room(def: DungeonDef, id: String) -> Dictionary:
	for room in def.rooms:
		if String(room.get("id", "")) == id:
			return room
	return {}


func _stand(def: DungeonDef) -> Vector2:
	var room: Dictionary = _room(def, "warden_sanctum")
	var o: Array = room["origin"]
	var s: Array = room["size"]
	return Vector2(float(o[0]) + float(s[0]) * 0.5 - 6.0, 6.0)


func _outside(def: DungeonDef) -> Vector2:
	var room: Dictionary = _room(def, "warden_sanctum")
	return Vector2(float(room["origin"][0]) - 3.0, 6.0)


func _move(sim: LocalSim, pid: int, at: Vector2) -> void:
	var p := sim.get_player(pid)
	p.x = at.x
	p.y = at.y
	p.prev_x = p.x
	p.prev_y = p.y


## A vault with one player in the sanctum. Returns {sim, pid, boss, def}.
func _vault() -> Dictionary:
	var catalog := _catalog()
	var def := catalog.dungeon("hollowmere_vault")
	var sim := LocalSim.new(SimConfig.new(), 6.0, 6.0, catalog)
	sim.set_lobby_settings(LobbySettings.new())
	var pid: int = sim.player_ids()[0]
	sim.configure_dungeon(def, 42, 100, 1, 1, pid, 1, def.grants_persistent)
	_move(sim, pid, _stand(def))
	sim.get_player(pid).hp = 999999
	sim.step()
	var boss: EnemyState = null
	for e in sim._enemies:
		if e.is_boss():
			boss = e
	assert_not_null(boss)
	return {"sim": sim, "pid": pid, "boss": boss, "def": def}


## A sealed fight in phase 2 with bullets and a pool in flight and every
## tracker holding something. Returns the same dictionary as _vault().
func _open_fight() -> Dictionary:
	var ctx := _vault()
	var sim: LocalSim = ctx["sim"]
	var pid: int = ctx["pid"]
	var boss: EnemyState = ctx["boss"]
	sim.hurt_enemy(boss.id, boss.hp - int(float(boss.scaled_max_hp) * 0.5), pid)
	for _i in range(300):
		sim.step()
		if boss.phase_id() == "p2" and not sim.live_hazards().is_empty() and not sim.snapshot().pattern_bullets.is_empty():
			break
	sim._boss_ally_heals[pid] = 1
	return ctx


func _assert_fight_is_open(ctx: Dictionary) -> void:
	var sim: LocalSim = ctx["sim"]
	var pid: int = ctx["pid"]
	var boss: EnemyState = ctx["boss"]
	assert_true(sim.arena_sealed(), "sealed")
	assert_gte(boss.seal_tick, 0, "seal tick set")
	assert_true(boss.damaged_by.has(pid), "damage credit recorded")
	assert_gt(sim.snapshot().pattern_bullets.size(), 0, "bullets in flight")
	assert_gt(sim.live_hazards().size(), 0, "a pool in flight")
	assert_gt(sim._boss_fight_ticks, 0, "fight ticks counted")
	assert_gte(sim._boss_fight_sampled_tick, 0, "fight sampled")
	assert_false(sim._boss_damage_by.is_empty(), "damage tracker holds an entry")
	assert_false(sim._boss_near_ticks.is_empty(), "proximity tracker holds an entry")
	assert_false(sim._boss_ally_heals.is_empty(), "ally-cast tracker holds an entry")


func _assert_fight_state_cleared(ctx: Dictionary) -> void:
	var sim: LocalSim = ctx["sim"]
	var boss: EnemyState = ctx["boss"]
	assert_false(sim.arena_sealed(), "seal lifted")
	assert_eq(boss.seal_tick, -1, "boss seal tick cleared")
	assert_true(boss.damaged_by.is_empty(), "damage credit cleared")
	assert_eq(sim.snapshot().pattern_bullets.size(), 0, "no bullets left in flight")
	assert_eq(sim.live_hazards().size(), 0, "no pools left in flight")
	assert_eq(sim.snapshot().hazards.size(), 0, "no pool state left behind")
	assert_eq(sim._boss_fight_ticks, 0, "fight ticks reset")
	assert_eq(sim._boss_fight_sampled_tick, -1, "fight sample tick reset")
	assert_true(sim._boss_damage_by.is_empty(), "damage tracker cleared")
	assert_true(sim._boss_near_ticks.is_empty(), "proximity tracker cleared")
	assert_true(sim._boss_ally_heals.is_empty(), "ally-cast tracker cleared")
	assert_eq(boss.hp, boss.scaled_max_hp, "boss restored")
	assert_eq(boss.phase_id(), "p1")


func test_a_wipe_clears_the_fight_state() -> void:
	var ctx := _open_fight()
	_assert_fight_is_open(ctx)
	var sim: LocalSim = ctx["sim"]
	sim.get_player(ctx["pid"]).hp = 0
	sim.step()
	_assert_fight_state_cleared(ctx)


func test_everyone_leaving_the_instance_clears_the_fight_state() -> void:
	var ctx := _open_fight()
	_assert_fight_is_open(ctx)
	var sim: LocalSim = ctx["sim"]
	sim.remove_player(ctx["pid"])
	sim.step()
	_assert_fight_state_cleared(ctx)


func test_a_wipe_of_one_player_is_not_a_reset_while_another_stays_inside() -> void:
	var ctx := _vault()
	var sim: LocalSim = ctx["sim"]
	var pid: int = ctx["pid"]
	var boss: EnemyState = ctx["boss"]
	var second: int = sim.alloc_player_id()
	var at: Vector2 = _stand(ctx["def"]) + Vector2(1.0, 0.0)
	assert_true(sim.add_player(second, {"x": at.x, "y": at.y}))
	sim.step()
	assert_not_null(sim.get_player(second))
	sim.get_player(second).hp = 999999
	sim.hurt_enemy(boss.id, 10, pid)
	for _i in range(20):
		sim.step()
	assert_true(sim.arena_sealed())
	sim.get_player(pid).hp = 0
	sim.step()
	assert_true(sim.arena_sealed(), "still sealed with a living player inside")
	assert_gte(boss.seal_tick, 0)
	assert_false(boss.damaged_by.is_empty())
	assert_gt(sim._boss_fight_ticks, 0)
	assert_false(sim._boss_damage_by.is_empty())


func test_leaving_before_the_first_hit_clears_the_bosses_bullets_and_pools() -> void:
	var ctx := _vault()
	var sim: LocalSim = ctx["sim"]
	var pid: int = ctx["pid"]
	var boss: EnemyState = ctx["boss"]
	for _i in range(60):
		sim.step()
	var boss_bullets := 0
	for b in sim.snapshot().pattern_bullets:
		if b.source_id == boss.id:
			boss_bullets += 1
	assert_gt(boss_bullets, 0, "the Warden is already firing before the first hit")
	# A pool of the Warden's and a bullet from some other source.
	var h := HazardState.new()
	h.id = sim._alloc_id()
	h.x = boss.x + 3.0
	h.y = boss.y
	h.duration_ticks = 400
	h.tick_interval_ticks = 10
	h.source_id = boss.id
	h.spawn_tick = sim.tick()
	sim._hazards.append(h)
	var other := PatternBullet.new()
	other.id = sim._alloc_id()
	other.source_id = 987654
	other.spawn_tick = sim.tick()
	other.lifetime_ticks = 400
	other.speed = 0.0
	other.range_tiles = 1.0
	other.origin_x = boss.x
	other.origin_y = boss.y
	sim._pattern_bullets.append(other)
	assert_gt(sim.live_hazards().size(), 0)
	assert_eq(sim.boss_n_peak(), 1)
	assert_false(sim.arena_sealed())
	_move(sim, pid, _outside(ctx["def"]))
	sim.step()
	assert_eq(sim.boss_n_peak(), 0, "n_peak cleared")
	assert_false(sim.arena_sealed())
	for b in sim.snapshot().pattern_bullets:
		assert_ne(b.source_id, boss.id, "no Warden bullets left")
	assert_true(sim.snapshot().pattern_bullets.has(other), "other sources are left alone")
	assert_eq(sim.live_hazards().size(), 0, "the Warden's pool is gone")
	assert_eq(boss.hp, boss.scaled_max_hp, "no fight reset: the boss was never hit")
	assert_eq(boss.seal_tick, -1)


func test_re_entering_after_a_pre_hit_clear_starts_fresh() -> void:
	var ctx := _vault()
	var sim: LocalSim = ctx["sim"]
	var pid: int = ctx["pid"]
	_move(sim, pid, _outside(ctx["def"]))
	sim.step()
	assert_eq(sim.boss_n_peak(), 0)
	_move(sim, pid, _stand(ctx["def"]))
	sim.step()
	assert_eq(sim.boss_n_peak(), 1, "a fresh peak on re-entry")
